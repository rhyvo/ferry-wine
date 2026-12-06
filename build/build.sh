#!/bin/bash
# Builds Wine Staging at VERSION, plus patches/series, for macOS x86_64 with both 32- and
# 64-bit Windows parts (Wine's WoW64 mode), then installs it into $WORK/install.
#
# The configure options and environment are those of Gcenx's MacPorts recipe: emulators/wine-devel
# at the macports-wine commit pinned in build/pins.env, subport wine-staging, default variant
# +gstreamer. The few deliberate differences (outside MacPorts) are listed in README.md.
# Needs MacPorts at $MACPORTS_PREFIX with the ports installed by build/macports.sh. The shared
# steps live in build/common.sh (also used by build/local.sh).
#
# Also builds the Wine conformance tests tests/conformance.sh runs, into $WORK/conformance.
#
# Usage: build/build.sh            (then build/package.sh <tag>)
# Env:   WORK (default $RUNNER_TEMP/ferry-wine-work), MACPORTS_PREFIX (default /opt/local), JOBS
set -euo pipefail
. "$(dirname "$0")/common.sh"

WORK=${WORK:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ferry-wine-work}
MP=${MACPORTS_PREFIX:-/opt/local}
JOBS=${JOBS:-$(sysctl -n hw.ncpu)}
SRC=$WORK/wine
STAGING=$WORK/wine-staging
INSTALL=$WORK/install

wine_env "$MP"
# Keep git (used by patch tools) from treating a parent folder as the Wine tree.
export GIT_CEILING_DIRECTORIES=$WORK

rm -rf "$INSTALL"
wine_fetch "$SRC" "$STAGING"
wine_apply_base "$SRC" "$STAGING"

echo "==> Applying patches/series"
while IFS= read -r patch; do
    echo "    $(basename "$patch")"
    (cd "$SRC" && git apply --whitespace=nowarn "$patch")
done < <(series_patches)

cd "$SRC"
# Patches change server/protocol.def, not the files generated from it (as Wine Staging's do).
./tools/make_requests
wine_configure "$MP" "$SRC" "$INSTALL"

echo "==> Building with $JOBS jobs"
make -j"$JOBS"

echo "==> Installing into $INSTALL"
make install-lib
JOBS=$JOBS "$FERRY_ROOT/build/conformance-tests.sh" "$SRC" "$WORK/conformance"
echo "==> Done: $INSTALL"
