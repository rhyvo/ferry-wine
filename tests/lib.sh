# Shared helpers for engine tests. Source it, then call use_engine before run_wine.
#
# Every Wine run goes through run_wine, which applies the test-safety rules:
#   - WINEDLLOVERRIDES always includes winedbg.exe=d, so a crash can't start a winedbg crash loop;
#   - the run is wrapped in a timeout (WINE_TIMEOUT seconds, default 300);
#   - the prefix is a throwaway one made by new_prefix (removed on exit);
#   - wine is started directly, never through `arch -x86_64` (it strips DYLD_* variables),
#     and with DYLD_LIBRARY_PATH / DYLD_FALLBACK_LIBRARY_PATH removed, so the engine must
#     find its own libraries.

TEST_TMP=${FERRY_WINE_TMP:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}}
_cleanup_dirs=()
_prefixes=()

_cleanup() {
    local p
    for p in "${_prefixes[@]+"${_prefixes[@]}"}"; do
        [[ -n "${WINESERVER:-}" ]] || continue
        WINEPREFIX="$p" with_timeout 60 "$WINESERVER" -k >/dev/null 2>&1 || true
        WINEPREFIX="$p" with_timeout 60 "$WINESERVER" -w >/dev/null 2>&1 || true
    done
    for p in "${_cleanup_dirs[@]+"${_cleanup_dirs[@]}"}"; do rm -rf "$p"; done
}
trap _cleanup EXIT

# with_timeout <seconds> <command…>: stock macOS has no `timeout`, so fall back to perl's alarm.
with_timeout() {
    local secs=$1; shift
    if command -v timeout >/dev/null 2>&1; then
        timeout "$secs" "$@"
    else
        perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$secs" "$@"
    fi
}

# use_engine <ferry-wine-*.tar.xz | folder>: unpacks an archive if needed and sets WINE, WINESERVER
# and ENGINE_DIR (the Resources/wine folder).
use_engine() {
    local src=$1 root
    if [[ -f "$src" ]]; then
        root=$(mktemp -d "$TEST_TMP/ferry-wine-engine.XXXXXX")
        _cleanup_dirs+=("$root")
        tar -xJf "$src" -C "$root"
    else
        root=$src
    fi
    WINE=$(find "$root" -path '*/Contents/Resources/wine/bin/wine' -type f | head -n 1)
    WINESERVER=${WINE%/wine}/wineserver
    ENGINE_DIR=${WINE%/bin/wine}
    if [[ -z "$WINE" || ! -x "$WINE" || ! -x "$WINESERVER" ]]; then
        echo "No */Contents/Resources/wine/bin/wine and wineserver in $src" >&2
        exit 1
    fi
}

# macho_too_new <folder> <max>: lists each Mach-O file under <folder> whose minimum macOS
# (LC_BUILD_VERSION minos or LC_VERSION_MIN_MACOSX) is above <max>, or unknown, as "<minos> <path>".
macho_too_new() {
    local dir=$1 max=$2 f minos
    find "$dir" -type f -exec file -F $'\t' {} + | awk -F '\t' '/Mach-O/ && $1 !~ / \(for architecture /{print $1}' |
    while IFS= read -r f; do
        minos=$(otool -arch x86_64 -l "$f" 2>/dev/null | awk '
            /cmd LC_BUILD_VERSION/ {b = 1} b && $1 == "minos" {print $2; exit}
            /cmd LC_VERSION_MIN_MACOSX/ {v = 1} v && $1 == "version" {print $2; exit}')
        if awk -v a="${minos:-unknown}" -v b="$max" 'BEGIN {
            if (a == "unknown") exit 0
            split(a, x, "."); split(b, y, ".")
            for (i = 1; i <= 3; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 }
            exit 1 }'; then
            echo "${minos:-unknown} $f"
        fi
    done
}

# new_prefix <variable>: makes a new, empty, throwaway WINEPREFIX (removed on exit) and stores its
# path in <variable>. Not `$(new_prefix)`: a subshell would lose the cleanup registration.
# The path is resolved (pwd -P: no symlinks such as /tmp -> /private/tmp, no "//"), so it matches
# the paths lsof and Wine report.
new_prefix() {
    local p
    p=$(mktemp -d "$TEST_TMP/ferry-wine-prefix.XXXXXX")
    p=$(cd "$p" && pwd -P)
    _cleanup_dirs+=("$p")
    _prefixes+=("$p")
    printf -v "$1" '%s' "$p"
}

# pids_of_prefix <prefix>: the processes of that prefix only, one pid per line; other Wine programs
# (games started by Ferry) are left out. Windows processes rename themselves (ps then no longer
# shows their environment), so a process is also the prefix's if it has a file (its working
# folder, its .exe…) inside the prefix.
pids_of_prefix() {
    local prefix=$1
    {
        ps -axwwE -o pid=,command= | grep -E " WINEPREFIX=$prefix( |\$)" | awk '{print $1}'
        lsof -nP -w -u "$(id -u)" -F pn 2>/dev/null |
            awk -v p="$prefix" '/^p/ {pid = substr($0, 2)} /^n/ && (substr($0, 2) == p || index(substr($0, 2), p "/") == 1) {print pid}'
    } | sort -un || true
}

# stop_prefix_processes <prefix>: stops that prefix's wineserver, then kills what is left of it.
stop_prefix_processes() {
    local prefix=$1 left
    WINEPREFIX="$prefix" with_timeout 60 "$WINESERVER" -k >/dev/null 2>&1 || true
    sleep 3
    left=$(pids_of_prefix "$prefix")
    [[ -z "$left" ]] || { echo "killing leftover processes: $left"; kill -9 $left 2>/dev/null || true; sleep 1; }
    left=$(pids_of_prefix "$prefix")
    [[ -z "$left" ]] && echo "no processes of the test prefix left" || echo "WARNING: still running: $left"
}

# no_usable_metal: if this machine has no Metal GPU that MoltenVK can use, prints why and returns 0.
# Every Mac that runs macOS 14 has one, but CI's virtual machines don't: GitHub's Apple-silicon
# runner shows no GPU, its Intel runner only Apple's paravirtualized one, and on both Wine hangs
# at startup once MoltenVK loads (branch ci-diag-vulkan, run 47574721935).
no_usable_metal() {
    local gpu
    gpu=$(system_profiler SPDisplaysDataType 2>/dev/null || true)
    grep -q "Metal Support" <<<"$gpu" && ! grep -q "Paravirtual" <<<"$gpu" && return 1
    echo "no usable Metal GPU here ($(sed -n 's/^ *Chipset Model: //p' <<<"$gpu" | head -n 1 | grep . || echo none))"
}

# vulkan_off: turns Vulkan off for the Wine processes this test starts (no driver to find).
vulkan_off() { export VK_DRIVER_FILES=/nonexistent/vulkan-off.json VK_ICD_FILENAMES=/nonexistent/vulkan-off.json; }

# run_wine <prefix> <args…>: runs `wine <args…>` in that prefix under the safety rules above.
run_wine() {
    local prefix=$1; shift
    (
        unset DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH
        export WINEPREFIX="$prefix"
        export WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}"
        export WINEDEBUG="${WINEDEBUG:--all}"
        with_timeout "${WINE_TIMEOUT:-300}" "$WINE" "$@"
    )
}

# wait_wineserver <prefix>: waits (with a timeout) until that prefix's wineserver has exited.
wait_wineserver() {
    WINEPREFIX="$1" with_timeout "${WINE_TIMEOUT:-300}" "$WINESERVER" -w
}

# run_wine_watched <seconds> <log> <prefix> <args…>: run_wine with its output in <log>. If it hasn't
# ended after <seconds>, every thread of the prefix's processes is sampled (macOS `sample`) into the
# log and printed, the prefix's processes are stopped, and it returns 124.
run_wine_watched() {
    local secs=$1 log=$2 prefix=$3 pid waited=0 code=0 p; shift 3
    WINE_TIMEOUT=$((secs + 120)) run_wine "$prefix" "$@" >"$log" 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null && (( waited < secs )); do sleep 2; waited=$((waited + 2)); done
    if kill -0 "$pid" 2>/dev/null; then
        echo "  $*: no end after $secs s; where the prefix's threads are:"
        for p in $(pids_of_prefix "$prefix"); do
            echo "  == $p $(ps -o command= -p "$p" | cut -c1-100)"
            sample "$p" 1 -mayDie 2>/dev/null | grep -E '^ +[0-9]+ ' | grep -vE ' \?\?\? |libsystem_|libdyld' | sed 's/  */ /g' | head -n 80
        done | tee -a "$log"
        stop_prefix_processes "$prefix"
        wait "$pid" 2>/dev/null || true
        return 124
    fi
    wait "$pid" || code=$?
    return "$code"
}
