#!/bin/bash
# Test harness for ncz-t2-bootcheck. Builds a scratch root from the fixtures,
# points the script at stub commands, and asserts the expected PASS/FAIL/WARN.
#
# Run on Linux (HYDRA); uses cp -a, symlinks and python3.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$HERE/../ncz-t2-bootcheck
FIX=$HERE/bootcheck-fixtures
T=$(mktemp -d "${TMPDIR:-/var/tmp}/ncz-bootcheck-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

pass=0
failc=0
RC=0
ok()  { echo "PASS: $*"; pass=$((pass + 1)); }
bad() { echo "FAIL: $*"; failc=$((failc + 1)); }

# expect <desc> <cmd...>      -> ok when the command succeeds
# expect_not <desc> <cmd...>  -> ok when the command fails (desc names the bad outcome)
expect() {
    local desc=$1; shift
    if "$@"; then ok "$desc"; else bad "$desc"; fi
}
expect_not() {
    local desc=$1; shift
    if "$@"; then bad "$desc"; else ok "$desc"; fi
}
json_ok() { python3 -m json.tool "$1" >/dev/null 2>&1; }

chmod +x "$FIX"/cmd/* 2>/dev/null

expect "bash -n clean" bash -n "$SCRIPT"

# run_case <scenario> [script args...] — base root/data + scenario overlay, then
# run the checker; leaves the exit code in $RC and output in $T/out / $T/err.
run_case() {
    local scen=$1; shift
    RC=0
    rm -rf "$T/root" "$T/data" "$T/out" "$T/err" "$T/cmd"
    cp -a "$FIX/base/root" "$T/root"
    cp -a "$FIX/base/data" "$T/data"
    if [ -d "$FIX/$scen/data" ]; then cp -a "$FIX/$scen/data/." "$T/data/"; fi
    if [ -d "$FIX/$scen/root" ]; then cp -a "$FIX/$scen/root/." "$T/root/"; fi
    # A scenario may override individual command stubs without losing the rest.
    local cmd_dir=$FIX/cmd
    if [ -d "$FIX/$scen/cmd" ]; then
        mkdir -p "$T/cmd"
        cp -a "$FIX/cmd/." "$T/cmd/"
        cp -a "$FIX/$scen/cmd/." "$T/cmd/"
        chmod +x "$T/cmd"/* 2>/dev/null
        cmd_dir=$T/cmd
    fi
    unset NCZ_BOOTCHECK_DMESG NCZ_BOOTCHECK_KERNEL
    NCZ_TEST_DATA="$T/data" \
    NCZ_BOOTCHECK_ROOT="$T/root" \
    NCZ_BOOTCHECK_JOURNAL="$T/data/kernel.log" \
    NCZ_BOOTCHECK_CMD_DIR="$cmd_dir" \
    bash "$SCRIPT" "$@" >"$T/out" 2>"$T/err"
    RC=$?
}

# --- healthy boot passes ------------------------------------------------------
run_case healthy
if [ "$RC" -eq 0 ]; then
    ok "healthy: exit 0"
else
    bad "healthy: exit $RC"
    sed 's/^/    out: /' "$T/out"
    sed 's/^/    err: /' "$T/err"
fi
if grep -q '^FAIL' "$T/out"; then bad "healthy: unexpected FAIL: $(grep '^FAIL' "$T/out")"; else ok "healthy: no FAIL"; fi
if grep -q '^WARN' "$T/out"; then bad "healthy: unexpected WARN: $(grep '^WARN' "$T/out")"; else ok "healthy: no WARN"; fi
for want in \
    '^PASS kernel' \
    '^PASS systemd' \
    '^PASS smc-module' \
    '^PASS smc-applesmc' \
    '^PASS smc-ready' \
    '^PASS smc-hwmon' \
    '^PASS smc-errors' \
    '^PASS dkms-install' \
    '^PASS dkms-loaded' \
    '^PASS oops' \
    '^PASS errors' \
    '^PASS input' \
    '^PASS gpu' \
    '^PASS wifi' \
    '^PASS bluetooth' \
    '^PASS battery' \
    '^PASS taint'; do
    expect "healthy: $want present" grep -Eq "$want" "$T/out"
done

# --- applesmc + t2smc both loaded must fail -----------------------------------
run_case both-smc
expect "both-smc: non-zero exit" test "$RC" -ne 0
expect "both-smc: applesmc/t2smc failure reported" grep -q '^FAIL smc-applesmc' "$T/out"

# --- a failed unit must fail --------------------------------------------------
run_case failed-unit
expect "failed-unit: non-zero exit" test "$RC" -ne 0
expect "failed-unit: systemd failure reported" grep -q '^FAIL systemd' "$T/out"

# --- UBSAN counted separately: warn, do not fail; old false positives skipped --
run_case ubsan
expect "ubsan: exit 0 (WARN only)" test "$RC" -eq 0
expect "ubsan: oops WARN" grep -q '^WARN oops' "$T/out"
expect_not "ubsan: oops not FAIL" grep -q '^FAIL oops' "$T/out"
expect "ubsan: 2 UBSAN lines counted separately" grep -q '2 UBSAN' "$T/out"
expect_not "ubsan: printk false positive skipped" grep -q 'printk: debug' "$T/out"
expect_not "ubsan: initcall false positive skipped" grep -q 'initcall' "$T/out"

# --- error-count regression versus the baseline warns -------------------------
run_case regression
expect "regression: exit 0 (WARN only)" test "$RC" -eq 0
expect "regression: errors WARN" grep -q '^WARN errors' "$T/out"
expect "regression: new-in-this-boot messages printed" grep -q 'amdgpu 0000:01:00.0: GPU reset begin' "$T/out"
expect_not "regression: errors not FAIL" grep -q '^FAIL errors' "$T/out"

# --- unreadable kernel log: log checks SKIP, never PASS/FAIL ------------------
# dmesg is denied (Operation not permitted) and journalctl prints only the
# "not seeing messages from other users" hint, as on CHIMERA for a non-root user.
run_case log-unreadable
expect "unreadable: exit 0 (SKIP only)" test "$RC" -eq 0
expect "unreadable: smc-ready SKIP" grep -q '^SKIP smc-ready: kernel log unreadable' "$T/out"
expect "unreadable: smc-errors SKIP" grep -q '^SKIP smc-errors: kernel log unreadable' "$T/out"
expect "unreadable: oops SKIP" grep -q '^SKIP oops: kernel log unreadable' "$T/out"
expect "unreadable: errors SKIP" grep -q '^SKIP errors: kernel log unreadable' "$T/out"
expect_not "unreadable: smc-ready not PASS" grep -q '^PASS smc-ready' "$T/out"
expect_not "unreadable: smc-errors not PASS" grep -q '^PASS smc-errors' "$T/out"
expect_not "unreadable: oops not PASS" grep -q '^PASS oops' "$T/out"
expect_not "unreadable: errors not PASS" grep -q '^PASS errors' "$T/out"
expect_not "unreadable: smc-ready not FAIL" grep -q '^FAIL smc-ready' "$T/out"
expect_not "unreadable: smc-errors not FAIL" grep -q '^FAIL smc-errors' "$T/out"
expect_not "unreadable: oops not FAIL" grep -q '^FAIL oops' "$T/out"
expect_not "unreadable: errors not FAIL" grep -q '^FAIL errors' "$T/out"
expect "unreadable: banner printed" grep -q 'kernel log unreadable' "$T/out"
expect "unreadable: nothing else FAILs" bash -c "! grep -q '^FAIL' '$T/out'"
for want in \
    '^PASS kernel' \
    '^PASS systemd' \
    '^PASS smc-module' \
    '^PASS smc-applesmc' \
    '^PASS smc-hwmon' \
    '^PASS dkms-install' \
    '^PASS dkms-loaded' \
    '^PASS input' \
    '^PASS gpu' \
    '^PASS wifi' \
    '^PASS bluetooth' \
    '^PASS battery'; do
    expect "unreadable: $want unchanged" grep -Eq "$want" "$T/out"
done

# --- --require-log promotes an unreadable log to a FAIL -----------------------
run_case log-unreadable --require-log
expect "require-log: non-zero exit" test "$RC" -ne 0
expect "require-log: smc-ready FAIL" grep -q '^FAIL smc-ready: kernel log unreadable' "$T/out"
expect "require-log: smc-errors FAIL" grep -q '^FAIL smc-errors: kernel log unreadable' "$T/out"
expect "require-log: oops FAIL" grep -q '^FAIL oops: kernel log unreadable' "$T/out"
expect "require-log: errors FAIL" grep -q '^FAIL errors: kernel log unreadable' "$T/out"
expect_not "require-log: smc-ready no longer SKIP" grep -q '^SKIP smc-ready' "$T/out"
expect "require-log: RESULT FAIL" grep -q '^RESULT: FAIL' "$T/out"

# --- a readable log with SMC errors still WARNs -------------------------------
run_case smc-errors
expect "smc-errors: exit 0 (WARN only)" test "$RC" -eq 0
expect "smc-errors: smc-ready PASS" grep -q '^PASS smc-ready' "$T/out"
expect "smc-errors: smc-errors WARN" grep -q '^WARN smc-errors' "$T/out"
expect "smc-errors: 2 mismatch lines counted" grep -q '2 SMC len/length mismatch' "$T/out"
expect_not "smc-errors: smc-errors not FAIL" grep -q '^FAIL smc-errors' "$T/out"
expect_not "smc-errors: log not declared unreadable" grep -q 'kernel log unreadable' "$T/out"

# --- --expect-kernel ----------------------------------------------------------
run_case healthy --expect-kernel 9.9.9-nope
expect "expect-kernel mismatch: non-zero exit" test "$RC" -ne 0
expect "expect-kernel mismatch: kernel FAIL" grep -q '^FAIL kernel' "$T/out"

run_case healthy --expect-kernel 7.3.0-1-t2-trixie
expect "expect-kernel match: exit 0" test "$RC" -eq 0

# --- --json parses and covers every check -------------------------------------
run_case healthy --json
expect "json: exit 0" test "$RC" -eq 0
expect "json: python3 -m json.tool parses" json_ok "$T/out"
expect_not "json: text output suppressed" grep -q '^PASS ' "$T/out"
if python3 - "$T/out" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["result"] == "PASS", d["result"]
assert len(d["checks"]) >= 15, len(d["checks"])
names = {c["name"] for c in d["checks"]}
for n in ["kernel", "systemd", "smc-module", "smc-applesmc", "smc-ready", "smc-hwmon",
          "smc-errors", "dkms-install", "dkms-loaded", "oops", "errors", "input",
          "gpu", "wifi", "bluetooth", "battery", "taint"]:
    assert n in names, "missing check " + n
PY
then
    ok "json: every check present"
else
    bad "json: a check is missing"
fi

echo "RESULT pass=$pass fail=$failc"
[ "$failc" -eq 0 ]
