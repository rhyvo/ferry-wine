#!/bin/bash
# Builds Wine Staging at VERSION, plus patches/series, for macOS x86_64 with both 32- and
# 64-bit Windows parts (Wine's WoW64 mode), then installs it into $WORK/install.
#
# The configure options and environment are those of Gcenx's MacPorts recipe: emulators/wine-devel
# at the macports-wine commit pinned in build/pins.env, subport wine-staging, default variant
# +gstreamer. The few deliberate differences (outside MacPorts) are listed in README.md.
# Needs MacPorts at $MACPORTS_PREFIX with the ports installed by build/macports.sh.
#
# Usage: build/build.sh            (then build/package.sh <tag>)
# Env:   WORK (default $RUNNER_TEMP/ferry-wine-work), MACPORTS_PREFIX (default /opt/local), JOBS
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
WORK=${WORK:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ferry-wine-work}
MP=${MACPORTS_PREFIX:-/opt/local}
JOBS=${JOBS:-$(sysctl -n hw.ncpu)}
SRC=$WORK/wine
STAGING=$WORK/wine-staging
INSTALL=$WORK/install

# MacPorts first; nothing from Homebrew (/usr/local) may leak into the build.
export PATH="$MP/bin:$MP/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
# Keep git (used by patch tools) from treating a parent folder as the Wine tree.
export GIT_CEILING_DIRECTORIES=$WORK

rm -rf "$SRC" "$STAGING" "$INSTALL"
mkdir -p "$SRC" "$STAGING"

echo "==> Fetching Wine $VERSION and Wine Staging $VERSION"
curl -fsSL --retry 3 "https://github.com/wine-mirror/wine/archive/refs/tags/wine-$VERSION.tar.gz" \
    | tar -xz -C "$SRC" --strip-components 1
curl -fsSL --retry 3 "https://github.com/wine-staging/wine-staging/archive/refs/tags/v$VERSION.tar.gz" \
    | tar -xz -C "$STAGING" --strip-components 1

echo "==> Applying Wine Staging"
python3 "$STAGING/staging/patchinstall.py" DESTDIR="$SRC" --all

echo "==> Applying build/upstream-patches (the macOS fixes Gcenx's recipe carries)"
for patch in "$ROOT"/build/upstream-patches/*.diff "$ROOT"/build/upstream-patches/*.patch; do
    [[ -e "$patch" ]] || continue
    echo "    $(basename "$patch")"
    # patch(1) -p1, as MacPorts applies them: Gcenx's files can be short a trailing context line.
    patch -p1 --forward --batch -d "$SRC" -i "$patch"
done

echo "==> Applying patches/series"
while IFS= read -r patch || [[ -n "$patch" ]]; do
    [[ -z "$patch" || "$patch" == \#* ]] && continue
    echo "    $patch"
    (cd "$SRC" && git apply --whitespace=nowarn "$ROOT/patches/$patch")
done < "$ROOT/patches/series"

echo "==> Configuring"
GST_PKGCONFIG=$MP/Library/Frameworks/GStreamer.framework/Commands/pkg-config
[[ -x "$GST_PKGCONFIG" ]] || { echo "No $GST_PKGCONFIG (MacPorts port gstreamer.framework)" >&2; exit 1; }
cd "$SRC"
# As the Portfile: deployment target 14.0 on macOS 15+ (also Ferry's minimum), -O2 for both
# sides, MacPorts' header padding. MacPorts passes its include and library folders to the compiler
# itself; here they go in CPPFLAGS/LDFLAGS, which Wine uses for the Mac side only (not mingw).
export MACOSX_DEPLOYMENT_TARGET=14.0
export CC=clang CXX=clang++
export CFLAGS="-O2" CROSSCFLAGS="-O2"
export CPPFLAGS="-I$MP/include"
export LDFLAGS="-L$MP/lib -Wl,-headerpad_max_install_names"
# Option list: configure.args.x86_64, configure.args, configure.args-append, then +gstreamer's
# replacements (--with-ffmpeg, --with-gstreamer), in the Portfile's order.
./configure \
    --prefix="$INSTALL" \
    --enable-archs=i386,x86_64 \
    --enable-win64 \
    --without-alsa \
    --without-capi \
    --with-coreaudio \
    --with-cups \
    --without-dbus \
    --with-ffmpeg \
    --without-fontconfig \
    --with-freetype \
    --with-gettext \
    --without-gettextpo \
    --without-gphoto \
    --with-gnutls \
    --without-gssapi \
    --with-gstreamer \
    --with-inotify \
    --without-krb5 \
    --with-mingw="$MP/libexec/llvm-mingw/bin/clang" \
    --without-netapi \
    --with-opencl \
    --without-opengl \
    --without-oss \
    --with-pcap \
    --with-pcsclite \
    --with-pthread \
    --without-pulse \
    --without-sane \
    --with-sdl \
    --without-udev \
    --without-usb \
    --without-v4l2 \
    --with-vulkan \
    --without-wayland \
    --without-x \
    --disable-tests \
    --disable-winebth_sys \
    INSTALL="$SRC/tools/install-sh -c" \
    FFMPEG_CFLAGS="$("$GST_PKGCONFIG" --cflags libavutil libavformat libavcodec)" \
    FFMPEG_LIBS="$("$GST_PKGCONFIG" --libs libavutil libavformat libavcodec)" \
    GSTREAMER_CFLAGS="$("$GST_PKGCONFIG" --cflags gstreamer-1.0 gstreamer-video-1.0 gstreamer-audio-1.0 gstreamer-tag-1.0)" \
    GSTREAMER_LIBS="$("$GST_PKGCONFIG" --libs gstreamer-1.0 gstreamer-video-1.0 gstreamer-audio-1.0 gstreamer-tag-1.0)"

# As the Portfile's post-configure: link GStreamer through the framework's Libraries folder.
sed -i '' 's|Versions/1.0/lib/pkgconfig/../../lib|Libraries|g' config.status
./config.status

echo "==> Building with $JOBS jobs"
make -j"$JOBS"

echo "==> Installing into $INSTALL"
make install-lib
echo "==> Done: $INSTALL"
