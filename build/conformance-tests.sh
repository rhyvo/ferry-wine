#!/bin/bash
# Builds the Wine conformance tests that tests/conformance.sh runs (ntdll, kernel32 and user32,
# 32- and 64-bit) from a configured and built Wine tree, without touching its Makefile: the build
# is configured with --disable-tests, so makedep writes a second Makefile with only these three
# test folders enabled, and make builds just their test programs from it.
#
# Usage: build/conformance-tests.sh <wine build folder> <output folder>
# Output: <output folder>/{x86_64,i386}/{ntdll,kernel32,user32}_test.exe
# Env:    JOBS (default 4); the build environment (PATH with MacPorts' tools) as for the Wine build.
set -euo pipefail

[[ $# -eq 2 ]] || { echo "Usage: $0 <wine build folder> <output folder>" >&2; exit 2; }
BUILD=$(cd "$1" && pwd)
OUT=$2
JOBS=${JOBS:-4}
MODULES="ntdll kernel32 user32"

[[ -f "$BUILD/Makefile" && -x "$BUILD/tools/makedep" ]] || { echo "No built Wine in $BUILD" >&2; exit 1; }

keep=$(printf 'dlls/%s/tests|' $MODULES); keep=${keep%|}
disabled=$(sed -n 's/^DISABLED_SUBDIRS = *//p' "$BUILD/Makefile" | tr ' ' '\n' | grep -vxE "$keep" | tr '\n' ' ')
(cd "$BUILD" && tools/makedep -iMakefile -fMakefile.conformance "DISABLED_SUBDIRS=$disabled")

targets=()
for arch in x86_64 i386; do
    for m in $MODULES; do targets+=("dlls/$m/tests/$arch-windows/${m}_test.exe"); done
done
make -C "$BUILD" -f Makefile.conformance -j"$JOBS" "${targets[@]}"
rm -f "$BUILD/Makefile.conformance"

for arch in x86_64 i386; do
    mkdir -p "$OUT/$arch"
    for m in $MODULES; do cp "$BUILD/dlls/$m/tests/$arch-windows/${m}_test.exe" "$OUT/$arch/"; done
done
echo "==> Conformance tests in $OUT"
