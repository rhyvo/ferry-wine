#!/bin/bash
# Installs MacPorts, Gcenx's macports-wine overlay and the dependencies of wine-staging +gstreamer,
# as build/build.sh needs them. Run once on a clean macOS 15 Intel machine (CI); needs sudo.
# The libraries that end up in the engine are rebuilt from source for macOS 14.0, Ferry's minimum.
#
# Env: MACPORTS_VERSION (e.g. 2.12.7), MACPORTS_WINE_COMMIT (macports-wine commit to use)
set -euo pipefail

: "${MACPORTS_VERSION:?}" "${MACPORTS_WINE_COMMIT:?}"
MP=/opt/local
OVERLAY=/opt/macports-wine
port="sudo $MP/bin/port -N"

echo "==> MacPorts $MACPORTS_VERSION"
pkg=$(mktemp -d)/MacPorts.pkg
curl -fsSL --retry 3 -o "$pkg" \
    "https://github.com/macports/macports-base/releases/download/v$MACPORTS_VERSION/MacPorts-$MACPORTS_VERSION-15-Sequoia.pkg"
sudo installer -pkg "$pkg" -target /

echo "==> Gcenx's macports-wine at $MACPORTS_WINE_COMMIT"
sudo mkdir -p "$OVERLAY"
sudo /usr/bin/git -C "$OVERLAY" init -q
sudo /usr/bin/git -C "$OVERLAY" fetch -q --depth 1 https://github.com/Gcenx/macports-wine "$MACPORTS_WINE_COMMIT"
sudo /usr/bin/git -C "$OVERLAY" checkout -q FETCH_HEAD
# Pinned on purpose: without .git, `port selfupdate` leaves the overlay as it is instead of pulling.
sudo rm -rf "$OVERLAY/.git"
conf=$MP/etc/macports/sources.conf
{ echo "file://$OVERLAY"; cat "$conf"; } | sudo tee "$conf.new" >/dev/null
sudo mv "$conf.new" "$conf"
$port selfupdate
(cd "$OVERLAY" && sudo "$MP/bin/portindex")

echo "==> Dependencies"
runtime="gnutls freetype gettext-runtime libinotify libpcap libsdl2 vulkan-loader MoltenVK"
$port install bison gettext pkgconfig autoconf xz llvm-mingw gstreamer.framework $runtime

# MacPorts' ready-made packages for macOS 15 need 15.0, so rebuild the libraries Wine uses, and
# what they need at run time, from source for 14.0. Build-only tools stay as packages.
echo "macosx_deployment_target 14.0" | sudo tee -a "$MP/etc/macports/macports.conf" >/dev/null
# rdeps also lists test-only dependencies; keep the ones that are actually installed.
active=$("$MP/bin/port" -q echo active | awk '{print $1}')
libs=$("$MP/bin/port" -q rdeps --no-build $runtime | tr -d ' ' | grep -xF "$active" || true)
echo "==> Rebuilding from source for macOS 14.0:" $runtime $libs
$port -s -n upgrade --force $(printf '%s\n' $runtime $libs | sort -u)
