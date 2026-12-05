#!/bin/bash
# Installs MacPorts, Gcenx's macports-wine overlay and the dependencies of wine-staging +gstreamer
# (pinned in build/pins.env), as build/build.sh needs them. For CI: run once on a clean macOS 15
# Intel machine; needs sudo. The libraries that end up in the engine are rebuilt from source for
# macOS 14.0, Ferry's minimum. (On a Mac, build/local.sh does the same without root.)
set -euo pipefail
. "$(dirname "$0")/common.sh"
AS=sudo
MP=/opt/local

echo "==> MacPorts $MACPORTS_VERSION"
pkg=$(mktemp -d)/MacPorts.pkg
curl -fsSL --retry 3 -o "$pkg" \
    "https://github.com/macports/macports-base/releases/download/v$MACPORTS_VERSION/MacPorts-$MACPORTS_VERSION-15-Sequoia.pkg"
sudo installer -pkg "$pkg" -target /

echo "==> Gcenx's macports-wine at $MACPORTS_WINE_COMMIT"
macports_add_overlay "$MP" /opt/macports-wine

echo "==> Dependencies"
macports_install_deps "$MP"
