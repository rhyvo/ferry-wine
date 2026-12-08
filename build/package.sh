#!/bin/bash
# Packages the build from build/build.sh as $OUT/ferry-wine-<tag>-macos-x64.tar.xz, laid out like
# Gcenx's wine-staging-*-macos-x64.tar.xz:
#   Ferry Wine.app/Contents/Resources/wine/{bin,lib,share}
# The archive is self-contained: the MacPorts libraries Wine links or loads, MoltenVK and
# GStreamer.framework are copied into wine/lib and found through rpaths, never DYLD_* variables.
#
# Usage: build/package.sh <tag>
# Env:   WORK, MACPORTS_PREFIX (as build/build.sh), OUT (default <repo>/out)
set -euo pipefail

[[ $# -eq 1 ]] || { echo "Usage: $0 <tag>" >&2; exit 2; }
TAG=$1
ROOT=$(cd "$(dirname "$0")/.." && pwd)
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
WORK=${WORK:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ferry-wine-work}
MP=${MACPORTS_PREFIX:-/opt/local}
OUT=${OUT:-$ROOT/out}
SRC=$WORK/wine
BUILD=${BUILD:-$SRC}   # Wine's build folder (build/local.sh builds out of the source tree)
INSTALL=$WORK/install
# MacPorts installed as root (CI) needs sudo to extract sources; build/local.sh's own doesn't.
SUDO=; [[ -O "$MP" ]] || SUDO=sudo
GST=$MP/Library/Frameworks/GStreamer.framework
export PATH="$MP/bin:$MP/sbin:/usr/bin:/bin:/usr/sbin:/sbin"

PKG=$WORK/pkg
APP="$PKG/Ferry Wine.app"
DEST="$APP/Contents/Resources/wine"
LIB="$DEST/lib"
ARCHIVE="$OUT/ferry-wine-$TAG-macos-x64.tar.xz"

die() { echo "package.sh: $*" >&2; exit 1; }

rm -rf "$PKG"
mkdir -p "$DEST/share/vulkan/icd.d" "$DEST/share/doc/wine" "$OUT"

echo "==> Wine"
ditto "$INSTALL/bin" "$DEST/bin"
ditto "$INSTALL/lib/wine" "$LIB/wine"
ditto "$INSTALL/share/wine" "$DEST/share/wine"
for f in COPYING.LIB LICENSE AUTHORS README.md; do cp "$SRC/$f" "$DEST/share/doc/wine/"; done
ls "$DEST/share/wine/fonts/"*.ttf >/dev/null 2>&1 || die "no fonts in share/wine/fonts"

echo "==> Wine Gecko and Wine Mono (shared copies, as Gcenx ships them)"
addons=$SRC/dlls/appwiz.cpl/addons.c
gecko=$(sed -n 's/^#define GECKO_VERSION "\(.*\)"$/\1/p' "$addons")
mono=$(sed -n 's/^#define MONO_VERSION "\(.*\)"$/\1/p' "$addons")
[[ -n "$gecko" && -n "$mono" ]] || die "can't read Gecko/Mono versions from $addons"
mkdir -p "$DEST/share/wine/gecko" "$DEST/share/wine/mono"
for arch in x86 x86_64; do
    curl -fsSL --retry 3 "https://dl.winehq.org/wine/wine-gecko/$gecko/wine-gecko-$gecko-$arch.tar.xz" \
        | tar -xJ -C "$DEST/share/wine/gecko"
done
curl -fsSL --retry 3 "https://dl.winehq.org/wine/wine-mono/$mono/wine-mono-$mono-x86.tar.xz" \
    | tar -xJ -C "$DEST/share/wine/mono"

# --- Libraries -------------------------------------------------------------------------------

is_macho() { file -b "$1" | grep -q 'Mach-O'; }
# deps_of <file>: the libraries a Mach-O file links, without its own install name.
deps_of() {
    local id
    id=$(otool -arch x86_64 -D "$1" | tail -n +2)
    otool -arch x86_64 -L "$1" | tail -n +2 | awk '{print $1}' | grep -vxF -- "${id:-/no/id}" || true
}

# bundle <path in $MP/lib>: copies a MacPorts dylib into wine/lib (once), keeping the name it was
# referenced by as a symlink, and bundles what it links in turn.
bundle() {
    local ref=$1 name real realname dep
    name=$(basename "$ref")
    [[ -e "$LIB/$name" ]] && return 0
    real=$(realpath "$ref")
    realname=$(basename "$real")
    if [[ ! -e "$LIB/$realname" ]]; then
        cp "$real" "$LIB/$realname"
        chmod u+w "$LIB/$realname"
        bundled_src+=("$real")
        if [[ "$(lipo -archs "$LIB/$realname")" != x86_64 ]]; then
            lipo -thin x86_64 "$LIB/$realname" -output "$LIB/$realname"
        fi
        install_name_tool -id "@rpath/$realname" "$LIB/$realname" 2>/dev/null
        for dep in $(deps_of "$LIB/$realname"); do
            [[ "$dep" == "$MP"/* ]] || continue
            bundle "$dep"
            install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$LIB/$realname" 2>/dev/null
        done
    fi
    [[ "$name" == "$realname" ]] || ln -s "$realname" "$LIB/$name"
}

bundled_src=()

echo "==> Libraries Wine links"
wine_bins=()
while IFS= read -r f; do is_macho "$f" && wine_bins+=("$f"); done \
    < <(find "$DEST/bin" "$LIB/wine/x86_64-unix" -type f)
for f in "${wine_bins[@]}"; do
    for dep in $(deps_of "$f"); do
        [[ "$dep" == "$MP"/* ]] || continue
        bundle "$dep"
        install_name_tool -change "$dep" "@rpath/$(basename "$dep")" "$f" 2>/dev/null
    done
done

echo "==> Libraries Wine loads by name (SONAME_* in config.h)"
while IFS= read -r soname; do
    if [[ -e "$MP/lib/$soname" ]]; then
        bundle "$MP/lib/$soname"; echo "    bundled $soname"
    else
        echo "    system/absent $soname"
    fi
done < <(sed -n 's/^#define SONAME_[A-Z0-9_]* "\(.*\)"$/\1/p' "$BUILD/include/config.h")

echo "==> MoltenVK"
bundle "$MP/lib/libMoltenVK.dylib"
icd=$(find "$MP/etc" "$MP/share" -name MoltenVK_icd.json 2>/dev/null | head -n 1)
[[ -n "$icd" ]] || die "MoltenVK_icd.json not found under $MP"
sed -E 's|"library_path"[[:space:]]*:[[:space:]]*"[^"]*"|"library_path" : "../../../lib/libMoltenVK.dylib"|' \
    "$icd" > "$DEST/share/vulkan/icd.d/MoltenVK_icd.json"

echo "==> GStreamer.framework"
ditto "$GST" "$LIB/GStreamer.framework"
rm -rf "$LIB/GStreamer.framework/Headers" "$LIB/GStreamer.framework/Versions/1.0/Headers" \
    "$LIB/GStreamer.framework/Versions/1.0/include" "$LIB/GStreamer.framework/Versions/1.0/lib/pkgconfig"
find "$LIB/GStreamer.framework/" \( -name '*.a' -o -name '*.la' \) -delete

echo "==> Third-party licences (share/doc/third-party)"
# Each MacPorts port a bundled library comes from gets its source's licence files, taken from
# the port's own distfile at the installed version; the build fails if a port has none.
TP="$DEST/share/doc/third-party"
mkdir -p "$TP"
index="$TP/README.txt"
cat > "$index" <<EOF
Third-party software in Ferry Wine $TAG, besides Wine and Wine Staging (share/doc/wine).
Each folder holds the licence files from that project's source. MacPorts ports are at the
versions of the MacPorts ports tree used for this build (macports-base $(port version | awk '{print $2}'),
Gcenx's macports-wine overlay $(sed -n 's/^MACPORTS_WINE_COMMIT=//p' "$ROOT/build/pins.env")); their sources are the
ports' distfiles, available from the projects below or from distfiles.macports.org.

EOF
licence_files() {  # licence_files <folder>: licence-like files near the top of a source tree
    find "$1" -maxdepth 3 -type f \( -iname 'COPYING*' -o -iname 'LICENSE*' -o -iname 'LICENCE*' \
        -o -iname 'COPYRIGHT*' -o -iname 'NOTICE*' -o -name 'FTL.TXT' -o -name 'GPLv2.TXT' \) -size -512k
}
ports=$(for f in "${bundled_src[@]}"; do
    owner=$(port provides "$f" | sed -n 's/.* is provided by: //p')
    [[ -n "$owner" ]] || die "no MacPorts port provides $f"
    echo "$owner"
done | sort -u)
for p in $ports; do
    $SUDO port -q extract "$p" >/dev/null
    work=$(port work "$p")
    n=0
    while IFS= read -r f; do
        rel=${f#"$work"/}
        mkdir -p "$TP/$p/$(dirname "$rel")"
        cp "$f" "$TP/$p/$rel"
        n=$((n + 1))
    done < <(licence_files "$work")
    $SUDO port -q clean --work "$p" >/dev/null
    [[ $n -gt 0 ]] || die "no licence files found in the source of MacPorts port $p"
    port info --line --version --revision --license --homepage "$p" \
        | awk -F'\t' -v p="$p" '{printf "%s %s_%s\n  licence: %s\n  source: MacPorts port %s; %s\n\n", p, $1, $2, $3, p, $4}' >> "$index"
    echo "    $p ($n files)"
done

gst_version=$(port info --line --version gstreamer.framework)
mkdir -p "$TP/GStreamer.framework" "$TP/wine-mono" "$TP/wine-gecko"
curl -fsSL --retry 3 -o "$TP/GStreamer.framework/LICENSE" \
    "https://raw.githubusercontent.com/Sikarugir-App/gstreamer/$gst_version/LICENSE"
curl -fsSL --retry 3 -o "$TP/wine-mono/COPYING" \
    "https://raw.githubusercontent.com/madewokherd/wine-mono/wine-mono-$mono/COPYING"
curl -fsSL --retry 3 -o "$TP/wine-gecko/LICENSE" \
    "https://gitlab.winehq.org/wine/wine-gecko/-/raw/wine-gecko-$gecko/LICENSE"
curl -fsSL --retry 3 -o "$TP/wine-gecko/license.html" \
    "https://gitlab.winehq.org/wine/wine-gecko/-/raw/wine-gecko-$gecko/toolkit/content/license.html"
cat >> "$index" <<EOF
GStreamer.framework $gst_version (lib/GStreamer.framework)
  licence: GStreamer is LGPL-2.1-or-later. The framework also carries GStreamer plugins and the
  libraries they use (GLib, FFmpeg's libav*, and others), each under its own licence (LGPL, MIT,
  BSD, and GPL for some plugins).
  source: github.com/Sikarugir-App/gstreamer, tag $gst_version (the GStreamer monorepo; built with
  GStreamer's cerbero recipes), as packaged by Gcenx's MacPorts port gstreamer.framework.

Wine Mono $mono (share/wine/mono)
  licence: see wine-mono/COPYING (MIT, LGPL, GPL with exceptions, MS-PL, zlib by component).
  source: dl.winehq.org/wine/wine-mono/$mono/ and github.com/madewokherd/wine-mono, tag wine-mono-$mono.

Wine Gecko $gecko (share/wine/gecko)
  licence: MPL-2.0 and others; see wine-gecko/license.html.
  source: dl.winehq.org/wine/wine-gecko/$gecko/ and gitlab.winehq.org/wine/wine-gecko, tag wine-gecko-$gecko.
EOF
cat "$index"

echo "==> Rpaths"
rpaths_of() { otool -arch x86_64 -l "$1" | awk '/cmd LC_RPATH/{getline; getline; print $2}'; }
for f in "${wine_bins[@]}"; do
    # Drop build-machine paths, then point at wine/lib (and the bundled GStreamer for its users).
    for r in $(rpaths_of "$f"); do
        [[ "$r" == @* ]] || install_name_tool -delete_rpath "$r" "$f" 2>/dev/null
    done
    case "$f" in
        "$DEST"/bin/*) install_name_tool -add_rpath "@loader_path/../lib" "$f" 2>/dev/null ;;
        */winegstreamer.so|*/winedmo.so)
            install_name_tool -add_rpath "@loader_path/../../GStreamer.framework/Libraries" "$f" 2>/dev/null
            install_name_tool -add_rpath "@loader_path/../../" "$f" 2>/dev/null ;;
        *) install_name_tool -add_rpath "@loader_path/../../" "$f" 2>/dev/null ;;
    esac
done

echo "==> Checking every binary only uses the system or the bundle"
bad=0
while IFS= read -r f; do
    is_macho "$f" || continue
    for dep in $(deps_of "$f"); do
        case "$dep" in /usr/lib/*|/System/*|@rpath/*|@loader_path/*|@executable_path/*) ;;
            *) echo "    $f -> $dep"; bad=1 ;; esac
    done
done < <(find "$DEST" -type f \( -perm -u+x -o -name '*.dylib' -o -name '*.so' \))
[[ $bad -eq 0 ]] || die "binaries above reference libraries outside the bundle"

echo "==> Signing (ad hoc)"
for f in "${wine_bins[@]}" "$LIB"/*.dylib; do
    [[ -L "$f" ]] || codesign --force --sign - "$f"
done
codesign --force --deep --sign - "$LIB/GStreamer.framework"

echo "==> Notifier app (Mac notifications, patch 0023; notifier/notifier.m)"
# Wine's processes can't post Mac notifications (macOS allows only app bundles), so the Mac driver
# has this app post them; macOS shows them, and asks for permission, as "Ferry Notifications" (not
# "Ferry Wine", the engine bundle's own name: two apps of one name confuse its settings). Universal:
# macOS 27 warns that an Intel-only app "will not open in macOS 28".
NOTIFIER="$APP/Contents/Helpers/Ferry Notifications.app"
mkdir -p "$NOTIFIER/Contents/MacOS"
xcrun clang -arch x86_64 -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -O2 -Wall \
    -framework Cocoa -framework UserNotifications \
    -o "$NOTIFIER/Contents/MacOS/Ferry Notifications" "$ROOT/notifier/notifier.m"
cat > "$NOTIFIER/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>Ferry Notifications</string>
	<key>CFBundleExecutable</key>
	<string>Ferry Notifications</string>
	<key>CFBundleIdentifier</key>
	<string>com.rhyvo.ferry-wine.notifications</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>$TAG</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>LSUIElement</key>
	<true/>
</dict>
</plist>
EOF
codesign --force --sign - "$NOTIFIER"

echo "==> Bundle"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>Ferry Wine</string>
	<key>CFBundleIdentifier</key>
	<string>com.rhyvo.ferry-wine</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>$TAG</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
</dict>
</plist>
EOF

echo "==> $ARCHIVE"
rm -f "$ARCHIVE"
COPYFILE_DISABLE=1 tar -C "$PKG" -cf - "Ferry Wine.app" | xz -T0 -9 > "$ARCHIVE"
ls -lh "$ARCHIVE"
