#!/bin/bash
# The binder config gate must pass a good config and fail each way binder can be lost.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/t2-binder.sh disable=SC1091
. "$D/scripts/t2-binder.sh"
T=$(mktemp -d "$D/.binder-test.XXXXXX"); trap 'rm -rf "$T"' EXIT
fail=0
ok() { if "$@" >/dev/null 2>&1; then echo "PASS ${*: -2}"; else echo "FAIL (expected success) $*"; fail=1; fi; }
no() { if "$@" >/dev/null 2>&1; then echo "FAIL (expected failure) $*"; fail=1; else echo "PASS refused ${*: -2}"; fi; }
mkdir -p "$T/c/drivers/android" "$T/r/drivers/android" "$T/n/drivers/android"
printf 'config ANDROID_BINDER_IPC\nconfig ANDROID_BINDER_IPC_RUST\n' >"$T/c/drivers/android/Kconfig"
printf 'config ANDROID_BINDER_IPC_RUST\n' >"$T/r/drivers/android/Kconfig"
: >"$T/n/drivers/android/Kconfig"
mkdir -p "$T/r/drivers/android/binder" "$T/nofs/drivers/android/binder"
printf 'binder-y := rust_binder_main.o rust_binderfs.o\n' >"$T/r/drivers/android/binder/Makefile"
printf 'config ANDROID_BINDER_IPC_RUST\n' >"$T/nofs/drivers/android/Kconfig"
printf 'binder-y := rust_binder_main.o\n' >"$T/nofs/drivers/android/binder/Makefile"
no t2_binder_symbol "$T/nofs"
[ "$(t2_binder_symbol "$T/c")" = ANDROID_BINDER_IPC ] || { echo "FAIL C tree"; fail=1; }
[ "$(t2_binder_symbol "$T/r")" = ANDROID_BINDER_IPC_RUST ] || { echo "FAIL Rust tree"; fail=1; }
no t2_binder_symbol "$T/n"
good=('CONFIG_ANDROID_BINDER_IPC_RUST=y' 'CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"' 'CONFIG_MEMFD_CREATE=y' 'CONFIG_PSI=y')
printf '%s\n' "${good[@]}" >"$T/good"
ok t2_binder_check "$T/good" ANDROID_BINDER_IPC_RUST
for i in 0 1 2 3; do
  printf '%s\n' "${good[@]}" | sed "$((i + 1))d" >"$T/bad$i"
  no t2_binder_check "$T/bad$i" ANDROID_BINDER_IPC_RUST
done
# the C driver also needs binderfs
printf '%s\n' 'CONFIG_ANDROID_BINDER_IPC=y' "${good[@]:1}" >"$T/cbad"
no t2_binder_check "$T/cbad" ANDROID_BINDER_IPC
exit "$fail"
