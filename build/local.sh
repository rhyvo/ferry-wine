#!/bin/bash
# Builds the engine on a Mac, to try patches in minutes instead of waiting on CI. Same pins,
# configure options, Gcenx base patches and patches/series as CI (shared in build/common.sh),
# x86_64 with macOS 14.0 as the deployment target. Nothing here publishes anything.
#
#   build/local.sh deps            Once: MacPorts (no root, no password) and the dependencies, all
#                                  built from source for x86_64 and macOS 14.0. Takes hours.
#   build/local.sh build           Fetches and patches Wine the first time, then configures, builds
#                                  and installs. After that it is the same as rebuild.
#   build/local.sh rebuild         Applies patches/series again and rebuilds only what changed.
#   build/local.sh package [tag]   Packages like CI: $FERRY_WINE_BUILD/out/ferry-wine-<tag>-macos-x64.tar.xz
#                                  (tag defaults to "local"), for tests/smoke.sh and the like.
#   build/local.sh conformance     Builds the Wine tests tests/conformance.sh runs into
#                                  $FERRY_WINE_BUILD/out/conformance (after build).
#
# Everything lives in $FERRY_WINE_BUILD (default ~/ferry-wine-build): MacPorts in macports/,
# Wine's source in wine/ (a git repo: tag "base" is Wine + Staging + Gcenx's patches), the build in
# wine-build/, the install in install/. Homebrew (/opt/homebrew) is kept out of the environment.
# At most $JOBS (default 4) build jobs. Every step stops cleanly if free disk space falls below
# 8 GB; free space and the folder's size at each step go to space.log.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
. "$(dirname "$0")/common.sh"

LB=${FERRY_WINE_BUILD:-$HOME/ferry-wine-build}
MP=$LB/macports
SRC=$LB/wine
STAGING=$LB/wine-staging
BUILD=$LB/wine-build
INSTALL=$LB/install
JOBS=${JOBS:-4}; (( JOBS <= 4 )) || JOBS=4   # at most 4 build jobs (8 GB of memory)
MIN_FREE_GB=8
SPACE_LOG=$LB/space.log
# MacPorts here is the user's own: no sudo. On Apple silicon it is universal and every port
# command runs through Rosetta (arch -x86_64), so each build sees an x86_64 Mac: configure scripts
# that pick assembly by host CPU (nettle, gmp…) would otherwise choose arm64 code. With build_arch
# x86_64, MacPorts stays under Rosetta instead of re-running itself natively.
AS=
BASE_ARCHS=()
if [[ "$(uname -m)" == arm64 ]]; then AS="arch -x86_64"; BASE_ARCHS=(-arch arm64 -arch x86_64); fi
export GIT_CEILING_DIRECTORIES=$LB   # git must never see a parent folder as the Wine tree
git_local() { git -C "$SRC" -c user.name=ferry-wine-local -c user.email=local@ferry-wine.invalid "$@"; }

die() { echo "local.sh: $*" >&2; exit 1; }
free_gb() { df -g "$LB" | awk 'NR == 2 {print $4}'; }

# need_space <step>: logs free space and the folder's size; stops if free space is too low.
need_space() {
    local free
    free=$(free_gb)
    echo "$(date '+%F %T') $1: ${free} GB free, $(du -sg "$LB" | cut -f1) GB in $LB" >> "$SPACE_LOG"
    (( free >= MIN_FREE_GB )) || { echo "Stopping before $1: ${free} GB free, need $MIN_FREE_GB." >&2; exit 3; }
}

kill_tree() { local c; for c in $(pgrep -P "$1"); do kill_tree "$c"; done; kill -TERM "$1" 2>/dev/null || true; }

# guarded <step> <command…>: runs a long step, checking free space every 20 s; stops it cleanly
# if free space falls below the limit, and logs the lowest free space seen.
guarded() {
    local step=$1 pid free low status=0; shift
    need_space "$step"
    low=$(free_gb)
    "$@" & pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        sleep 20
        free=$(free_gb); (( free < low )) && low=$free
        if (( free < MIN_FREE_GB )); then
            echo "Stopping $step: ${free} GB free, need $MIN_FREE_GB." >&2
            kill_tree "$pid"; wait "$pid" 2>/dev/null || true
            echo "$(date '+%F %T') $step: stopped, ${free} GB free" >> "$SPACE_LOG"
            exit 3
        fi
    done
    wait "$pid" || status=$?
    echo "$(date '+%F %T') $step: done (exit $status), lowest free ${low} GB, $(du -sg "$LB" | cut -f1) GB in $LB" >> "$SPACE_LOG"
    return "$status"
}

cmd_deps() {
    local conf=$MP/etc/macports/macports.conf base=$LB/macports-base-src
    mkdir -p "$LB"
    if [[ ! -x "$MP/bin/port" ]]; then
        need_space "MacPorts $MACPORTS_VERSION"
        rm -rf "$base"; mkdir -p "$base"
        curl -fsSL --retry 3 "https://github.com/macports/macports-base/releases/download/v$MACPORTS_VERSION/MacPorts-$MACPORTS_VERSION.tar.bz2" \
            | tar -xj -C "$base" --strip-components 1
        # Universal on Apple silicon (see AS above).
        (cd "$base" && ./configure --prefix="$MP" --with-no-root-privileges \
            --with-applications-dir="$MP/Applications" --with-frameworks-dir="$MP/Library/Frameworks" \
            --without-startupitems CFLAGS="-O2 ${BASE_ARCHS[*]:-}" LDFLAGS="${BASE_ARCHS[*]:-}" \
            && make -j"$JOBS" && make install)
        rm -rf "$base"
        # x86_64 everywhere (Gcenx's setup for Apple silicon), all from source for macOS 14.0
        # (MacPorts' ready-made packages are for /opt/local), and the job limit.
        printf '%s\n' "build_arch x86_64" "macosx_deployment_target 14.0" \
            "buildfromsource always" "buildmakejobs $JOBS" >> "$conf"
    fi
    local archs; archs=" $(lipo -archs "$MP/libexec/macports/bin/tclsh8.6") "
    if [[ -n "$AS" && ( "$archs" != *" arm64 "* || "$archs" != *" x86_64 "* ) ]]; then
        die "$MP isn't universal (${archs# }): remove it and run deps again"
    fi
    # MacPorts refuses to build anything when the Command Line Tools are older than the macOS
    # release (e.g. CLT 26 on macOS 27), though they build these ports fine. In this private
    # MacPorts that check only warns; updating the Command Line Tools (Software Update) is better.
    perl -0pi -e 's/ui_error( "The installed version of the Command Line Tools for Xcode[^\n]*\n)\s*return 1\n/ui_warn$1/' \
        "$MP/libexec/macports/lib/port1.0/portutil.tcl"
    grep -q macports-wine "$MP/etc/macports/sources.conf" || macports_add_overlay "$MP" "$LB/macports-wine"
    # Gcenx's libinotify port stops it using fdclosedir (macOS 26.4+, newer than the 14.0 target)
    # only on macOS 26 (Darwin 25); newer macOS needs the same.
    sed -i '' 's/if {\${os.major} == 25}/if {${os.major} >= 25}/' "$LB/macports-wine/devel/libinotify/Portfile"
    guarded "dependencies" macports_install_deps "$MP"
}

# apply_series: moves the Wine tree to base + patches/series. The new tree is built in a scratch
# index, then checked out from the current one, so only files whose contents change are rewritten
# and make rebuilds only what they affect. When the series is fully in place, generated files
# included, refs/ferry/series records its patches-only commit and refs/ferry/head the commit HEAD
# ends on. Both move only after every step below has succeeded, and nothing is skipped unless HEAD
# is still on refs/ferry/head with a clean worktree. So a failed or interrupted run is redone (or
# undone, if its patch was removed) by the next one. The Wine tree is managed by this script:
# uncommitted changes in it are leftovers of an unfinished run and are discarded. A needed
# configure is remembered in $NEEDS_CONFIGURE until configure has run.
apply_series() {
    local index=$LB/.series-index tree new old done_head changed patch
    rm -f "$index"
    GIT_INDEX_FILE=$index git_local read-tree base
    while IFS= read -r patch; do
        echo "    $(basename "$patch")"
        GIT_INDEX_FILE=$index git_local apply --cached --whitespace=nowarn "$patch" ||
            { rm -f "$index"; die "$(basename "$patch") doesn't apply"; }
    done < <(series_patches)
    tree=$(GIT_INDEX_FILE=$index git_local write-tree)
    rm -f "$index"
    old=$(git_local rev-parse -q --verify refs/ferry/series || git_local rev-parse base)
    done_head=$(git_local rev-parse -q --verify refs/ferry/head || git_local rev-parse base)
    if [[ "$tree" == "$(git_local rev-parse "$old^{tree}")" && "$(git_local rev-parse HEAD)" == "$done_head" &&
          -z "$(git_local status --porcelain)" ]]; then
        echo "    (patches/series unchanged)"; return 0
    fi
    if [[ -n "$(git_local status --porcelain)" ]]; then
        echo "    (discarding the leftovers of an unfinished run)"
        git_local reset -q --hard
        git_local clean -fdq
    fi
    new=$(git_local commit-tree "$tree" -p base -m "patches/series")
    changed=$(git_local diff --name-only HEAD "$new")
    git_local checkout -q --detach "$new"
    [[ -z "$changed" ]] || echo "$changed" | sed 's/^/    changed: /'
    # configure changed (a patch to it added or removed, or generated files reverted): rerun it.
    if grep -qxE 'configure|configure\.ac|aclocal\.m4|include/config\.h\.in' <<<"$changed"; then
        touch "$NEEDS_CONFIGURE"
    fi
    # The generated files Wine Staging's patchinstall also regenerates. Any failure stops here.
    if ! git_local diff --quiet base HEAD -- configure.ac aclocal.m4; then
        echo "    autoreconf -f"
        (cd "$SRC" && autoreconf -f) || die "autoreconf failed; fix it and run rebuild again"
        touch "$NEEDS_CONFIGURE"
    fi
    if ! git_local diff --quiet base HEAD -- server/protocol.def; then
        echo "    tools/make_requests"
        (cd "$SRC" && ./tools/make_requests) || die "tools/make_requests failed; fix it and run rebuild again"
    fi
    if [[ -n "$(git_local status --porcelain)" ]]; then
        git_local add -A
        git_local commit -q -m "generated files"
    fi
    git_local update-ref refs/ferry/series "$new"
    git_local update-ref refs/ferry/head HEAD
}

cmd_build() {
    [[ -x "$MP/bin/port" ]] || die "run build/local.sh deps first"
    wine_env "$MP"
    # x86_64 on any Mac: the compiler targets x86_64 and --build says so, as MacPorts' muniversal
    # does for this port when building x86_64 on Apple silicon (triplet.add_build cross).
    export CC="clang -arch x86_64" CXX="clang++ -arch x86_64"
    NEEDS_CONFIGURE=$LB/.needs-configure
    if [[ -d "$SRC/.git" ]] && ! git_local rev-parse -q --verify base >/dev/null; then
        die "$SRC has no 'base' tag (its first fetch was interrupted): remove $SRC and run build again"
    fi
    if [[ ! -d "$SRC/.git" ]]; then
        need_space "fetch and patch Wine"
        wine_fetch "$SRC" "$STAGING"
        wine_apply_base "$SRC" "$STAGING"
        rm -rf "$STAGING"
        git_local init -q
        git_local add -A
        git_local commit -q -m "Wine $FERRY_VERSION + Wine Staging + build/upstream-patches"
        git_local tag base
    fi
    echo "==> Applying patches/series"
    apply_series
    if [[ ! -f "$BUILD/Makefile" || -f "$NEEDS_CONFIGURE" ]]; then
        need_space "configure"
        mkdir -p "$BUILD"
        (cd "$BUILD" && wine_configure "$MP" "$SRC" "$INSTALL" --build=x86_64-apple-darwin)
        rm -f "$NEEDS_CONFIGURE"
    fi
    echo "==> Building with $JOBS jobs"
    guarded "make" make -C "$BUILD" -j"$JOBS"
    need_space "install"
    make -C "$BUILD" install-lib >/dev/null
    echo "==> Installed into $INSTALL"
}

cmd_package() {
    [[ -x "$INSTALL/bin/wine" ]] || die "run build/local.sh build first"
    need_space "package"
    WORK=$LB BUILD=$BUILD MACPORTS_PREFIX=$MP OUT=$LB/out "$FERRY_ROOT/build/package.sh" "${1:-local}"
    rm -rf "$LB/pkg"
}

cmd_conformance() {
    [[ -f "$BUILD/Makefile" ]] || die "run build/local.sh build first"
    wine_env "$MP"
    need_space "conformance tests"
    JOBS=$JOBS "$FERRY_ROOT/build/conformance-tests.sh" "$BUILD" "$LB/out/conformance"
}

case "${1:-}" in
    deps) cmd_deps ;;
    build|rebuild) cmd_build ;;
    package) cmd_package "${2:-}" ;;
    conformance) cmd_conformance ;;
    *) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
