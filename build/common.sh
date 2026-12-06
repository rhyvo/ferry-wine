# Shared by build/macports.sh, build/build.sh (CI) and build/local.sh (a Mac). Source it; it only
# defines variables and functions. Commands that change MacPorts run through $AS ("sudo" for the
# root install in CI, empty for the no-root install of build/local.sh).

FERRY_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
FERRY_VERSION=$(tr -d '[:space:]' < "$FERRY_ROOT/VERSION")
. "$FERRY_ROOT/build/pins.env"

# The dependencies of Gcenx's wine-staging +gstreamer port: build tools, then what Wine uses.
MP_BUILD_PORTS="bison gettext pkgconfig autoconf xz llvm-mingw gstreamer.framework"
MP_RUNTIME_PORTS="gnutls freetype gettext-runtime libinotify libpcap libsdl2 vulkan-loader MoltenVK"

# macports_add_overlay <prefix> <folder>: Gcenx's macports-wine at the pinned commit, searched
# before the main ports tree. Without .git, syncing leaves it as it is instead of pulling.
macports_add_overlay() {
    local mp=$1 dir=$2 conf=$1/etc/macports/sources.conf
    $AS mkdir -p "$dir"
    $AS /usr/bin/git -C "$dir" init -q
    $AS /usr/bin/git -C "$dir" fetch -q --depth 1 https://github.com/Gcenx/macports-wine "$MACPORTS_WINE_COMMIT"
    $AS /usr/bin/git -C "$dir" checkout -q FETCH_HEAD
    $AS rm -rf "$dir/.git"
    grep -qxF "file://$dir" "$conf" || { echo "file://$dir"; cat "$conf"; } | $AS tee "$conf.new" >/dev/null
    [[ -e "$conf.new" ]] && $AS mv "$conf.new" "$conf"
    # sync, not selfupdate: selfupdate would also move MacPorts itself past the pinned release.
    $AS "$mp/bin/port" -N sync
    (cd "$dir" && $AS "$mp/bin/portindex")
}

# macports_install_deps <prefix>: installs the dependencies. If MacPorts builds everything from
# source (build/local.sh sets the 14.0 target first), that's all. Otherwise the ready-made packages
# for macOS 15 need 15.0, so the libraries Wine uses (and what they need at run time) are then
# rebuilt from source for macOS 14.0.
macports_install_deps() {
    local mp=$1 port="$AS $1/bin/port -N" conf=$1/etc/macports/macports.conf active libs
    # Gcenx's macports-wine README: on macOS 27, cmake needs installing ahead of time.
    if (( $(uname -r | cut -d. -f1) >= 27 )); then $port install cmake-bootstrap cmake; fi
    $port install $MP_BUILD_PORTS $MP_RUNTIME_PORTS
    grep -q '^buildfromsource[[:space:]]*always' "$conf" && return 0
    grep -q '^macosx_deployment_target' "$conf" ||
        echo "macosx_deployment_target 14.0" | $AS tee -a "$conf" >/dev/null
    # rdeps also lists test-only dependencies; keep the ones that are actually installed.
    active=$("$mp/bin/port" -q echo active | awk '{print $1}')
    libs=$("$mp/bin/port" -q rdeps --no-build $MP_RUNTIME_PORTS | tr -d ' ' | grep -xF "$active" || true)
    echo "==> Rebuilding from source for macOS 14.0:" $MP_RUNTIME_PORTS $libs
    $port -s -n upgrade --force $(printf '%s\n' $MP_RUNTIME_PORTS $libs | sort -u)
}

# wine_fetch <src> <staging>: Wine and Wine Staging at VERSION, into new folders. Returns 1 if
# either download fails, also when the caller doesn't use set -e.
wine_fetch() {
    rm -rf "$1" "$2"; mkdir -p "$1" "$2"
    echo "==> Fetching Wine $FERRY_VERSION and Wine Staging $FERRY_VERSION"
    curl -fsSL --retry 3 "https://github.com/wine-mirror/wine/archive/refs/tags/wine-$FERRY_VERSION.tar.gz" \
        | tar -xz -C "$1" --strip-components 1 || return 1
    curl -fsSL --retry 3 "https://github.com/wine-staging/wine-staging/archive/refs/tags/v$FERRY_VERSION.tar.gz" \
        | tar -xz -C "$2" --strip-components 1 || return 1
}

# wine_apply_base <src> <staging>: Wine Staging, then Gcenx's macOS fixes (build/upstream-patches),
# in the Portfile's order. patch(1) -p1, as MacPorts applies them: Gcenx's files can be short a
# trailing context line.
wine_apply_base() {
    local patch
    echo "==> Applying Wine Staging"
    python3 "$2/staging/patchinstall.py" DESTDIR="$1" --all
    echo "==> Applying build/upstream-patches (the macOS fixes Gcenx's recipe carries)"
    for patch in "$FERRY_ROOT"/build/upstream-patches/*.diff "$FERRY_ROOT"/build/upstream-patches/*.patch; do
        [[ -e "$patch" ]] || continue
        echo "    $(basename "$patch")"
        patch -p1 --forward --batch -d "$1" -i "$patch"
    done
}

# series_patches: the paths of patches/series' patches, in order.
series_patches() {
    local patch
    while IFS= read -r patch || [[ -n "$patch" ]]; do
        [[ -z "$patch" || "$patch" == \#* ]] && continue
        echo "$FERRY_ROOT/patches/$patch"
    done < "$FERRY_ROOT/patches/series"
}

# wine_env <prefix>: the build environment of the Portfile. Deployment target 14.0 on macOS 15+
# (also Ferry's minimum), -O2 for both sides, MacPorts' header padding. MacPorts passes its include
# and library folders to the compiler itself; here they go in CPPFLAGS/LDFLAGS, which Wine uses
# for the Mac side only (not mingw). MacPorts first; nothing from Homebrew may leak in.
wine_env() {
    export PATH="$1/bin:$1/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
    unset PKG_CONFIG_PATH PKG_CONFIG_LIBDIR CPATH C_INCLUDE_PATH LIBRARY_PATH
    export MACOSX_DEPLOYMENT_TARGET=14.0
    export CC=clang CXX=clang++
    export CFLAGS="-O2" CROSSCFLAGS="-O2"
    export CPPFLAGS="-I$1/include"
    export LDFLAGS="-L$1/lib -Wl,-headerpad_max_install_names"
}

# wine_configure <prefix> <src> <install> [extra configure options…]: runs <src>/configure in the
# current folder with the Portfile's options (configure.args.x86_64, configure.args,
# configure.args-append, then +gstreamer's --with-ffmpeg and --with-gstreamer), in its order.
wine_configure() {
    local mp=$1 src=$2 install=$3; shift 3
    local gst=$mp/Library/Frameworks/GStreamer.framework/Commands/pkg-config
    [[ -x "$gst" ]] || { echo "No $gst (MacPorts port gstreamer.framework)" >&2; return 1; }
    echo "==> Configuring"
    "$src/configure" \
        --prefix="$install" \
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
        --with-mingw="$mp/libexec/llvm-mingw/bin/clang" \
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
        "$@" \
        INSTALL="$src/tools/install-sh -c" \
        FFMPEG_CFLAGS="$("$gst" --cflags libavutil libavformat libavcodec)" \
        FFMPEG_LIBS="$("$gst" --libs libavutil libavformat libavcodec)" \
        GSTREAMER_CFLAGS="$("$gst" --cflags gstreamer-1.0 gstreamer-video-1.0 gstreamer-audio-1.0 gstreamer-tag-1.0)" \
        GSTREAMER_LIBS="$("$gst" --libs gstreamer-1.0 gstreamer-video-1.0 gstreamer-audio-1.0 gstreamer-tag-1.0)"
    # As the Portfile's post-configure: link GStreamer through the framework's Libraries folder.
    sed -i '' 's|Versions/1.0/lib/pkgconfig/../../lib|Libraries|g' config.status
    ./config.status
}
