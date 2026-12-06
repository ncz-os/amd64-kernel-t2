#!/bin/bash
#
# Static tests for the shipped T2 patch set.  They do not build anything; they
# assert the invariants of the 7.3.0-final line (branch
# fix/t2-7.3.0-final-pin-20261019):
#
#   * 9507 is held, not applied (no Apple/DMI gate, unsound direct-complete
#     fallback -- see held/README.md);
#   * 9001 carries the local correction (zero-initialized ownership mask,
#     device_hotplug_lock serialization, rollback-safe restore);
#   * the SEP ANFE quirk 9011 is HELD on the final line: its exact text
#     landed upstream as 7209846a16 in the v7.3-rc7..v7.3 window (v7.3 tag
#     c03c1a14507d), so rebased onto v7.3 final it is empty and is dropped
#     from patches/ (like 9012 was for 4d0e27041185); build.sh refuses a
#     stale 9011 in patches/; 9010 is gone from both patches/ and held/;
#   * 2010 restores the upstream boot-GPU guard that 2009 dropped, scoped to
#     T2 via apple_t2_present() (the cyclops/Macmini5,1 fix);
#   * 9013 (DPC AER-capability gate), 9101 (integrity T2 cert-skip info) and
#     9102 (btbcm BCM4364B3) are applied;
#   * 9012 is dropped (upstream 4d0e27041185 is in v7.3-rc7);
#   * patches/ is exactly the reviewed 24-patch final series plus 6003 and
#     9508 (no 7002, 7003,
#     9003, 9010, 9011, 9012, 9505, 9507 or applesmc);
#   * build.sh gates the AER choice, the r2 2010 fix and the 9011 drop;
#     PKGREL defaults to r295 (the amd64 7.3.1 build is <version>-r295).
#
# A kernel with 9507 applied, with 9011 back in patches/ (it would not apply
# to the final base), without 2010, with 9010/9012, or with the unmodified
# 9001, fails this test.  tests/series_apply_test.sh checks that the series
# applies to the real source with zero fuzz.
#
# Run:  bash tests/patch_set_test.sh
# Override the tree under test with REPO_ROOT=<dir> (used to prove fail-before
# against the pre-fix patch set).

set -u -o pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PATCHES="${REPO_ROOT}/patches"
HELD="${REPO_ROOT}/held"

passed=0
failed=0

check() {
  local desc=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then
    printf 'ok   %s\n' "${desc}"
    passed=$((passed + 1))
  else
    printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' \
      "${desc}" "${expected}" "${actual}"
    failed=$((failed + 1))
  fi
}

present() { [[ -e "$1" ]] && echo yes || echo no; }

# A patch file contains a pattern (fixed string).
patch_has() { grep -qF -- "$2" "$1" && echo yes || echo no; }
# A patch file matches an extended regex.
patch_re() { grep -qE -- "$2" "$1" && echo yes || echo no; }

P9507="${PATCHES}/9507-ALSA-hda-allow-direct-complete-with-a-powered-off-GPU.patch"
H9507="${HELD}/9507-ALSA-hda-allow-direct-complete-with-a-powered-off-GPU.patch"
P9001=$(ls "${PATCHES}"/9001-*.patch 2>/dev/null | head -n 1 || true)

echo "# 9507 must be held, never applied"
check "9507 is not in patches/ (not applied by build.sh)" "no" "$(present "${P9507}")"
check "9507 is preserved in held/" "yes" "$(present "${H9507}")"
check "held/README.md explains the hold" "yes" "$(present "${HELD}/README.md")"
check "held/README.md names the missing gate" "yes" \
  "$(grep -qiF 'no Apple/DMI/T2 gate' "${HELD}/README.md" && echo yes || echo no)"

echo "# 9001 must carry the local correction"
check "9001 is present in patches/" "yes" \
  "$([ -n "${P9001}" ] && echo yes || echo no)"

if [[ -n "${P9001}" ]]; then
  check "9001 zero-initializes the ownership mask" "yes" \
    "$(patch_has "${P9001}" 'zalloc_cpumask_var')"
  # The bare alloc_cpumask_var must be gone; allow the 'z'-prefixed spelling.
  # Require a non-identifier character before it (line start, space, '(' ...),
  # so 'zalloc_cpumask_var' cannot match via its trailing substring.
  check "9001 has no uninitialized alloc_cpumask_var" "no" \
    "$(patch_re "${P9001}" '(^|[^[:alnum:]_])alloc_cpumask_var')"

  echo "# 9001 must serialize the sequence with the existing hotplug lock"
  check "9001 uses device_hotplug_lock" "yes" \
    "$(patch_has "${P9001}" 'lock_device_hotplug')"
  check "9001 offlines via device_offline (under the lock)" "yes" \
    "$(patch_has "${P9001}" 'device_offline(')"
  # A cpus_read_lock() wrapped around remove_cpu()/add_cpu() would deadlock
  # against _cpu_down()'s cpus_write_lock(); the fix must not do that.
  check "9001 does not call remove_cpu(cpu)/add_cpu(cpu)" "no" \
    "$(patch_re "${P9001}" '(remove_cpu|add_cpu)\(cpu\)')"

  echo "# 9001 must restore on the PM_SUSPEND_PREPARE rollback path"
  check "9001 handles PM_POST_SUSPEND in the prepare notifier" "yes" \
    "$(patch_re "${P9001}" 'apple_t2_cpu_prepare')"
  check "9001's prepare notifier arms the restore on PM_POST_SUSPEND" "yes" \
    "$(grep -qF 'PM_POST_SUSPEND' "${P9001}" && grep -qF 'schedule_delayed_work' "${P9001}" && echo yes || echo no)"
  check "9001 arms a deferred restore work item" "yes" \
    "$(patch_has "${P9001}" 'schedule_delayed_work')"
  check "9001 notes the rollback/notifier unwind reason" "yes" \
    "$(patch_re "${P9001}" 'rollback|rolls back|unwind')"
fi

P9010="${PATCHES}/9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch"
P9011=$(ls "${PATCHES}"/9011-*.patch 2>/dev/null | head -n 1 || true)
H9011=$(ls "${HELD}"/9011-*.patch 2>/dev/null | head -n 1 || true)

echo "# AER on the final line: 9011 is held (upstream 7209846a16 is in v7.3 final), 9010 is gone"
check "9011 is not in patches/ (already upstream in v7.3 final as 7209846a16)" "no" \
  "$([ -n "${P9011}" ] && echo yes || echo no)"
check "9011 is preserved in held/ for the rc7-line provenance" "yes" \
  "$([ -n "${H9011}" ] && echo yes || echo no)"
if [[ -n "${H9011}" ]]; then
  check "held 9011 still adds the no_aer_anfe bit to pci.h" "yes" \
    "$(patch_has "${H9011}" 'no_aer_anfe:1')"
  check "held 9011 still gates the ANFE unmask in aer.c" "yes" \
    "$(patch_has "${H9011}" '!dev->no_aer_anfe')"
  check "held 9011 still sets the quirk for 106b:1802" "yes" \
    "$(patch_re "${H9011}" 'PCI_VENDOR_ID_APPLE, 0x1802')"
fi
check "9010 is not in patches/ (dropped on rc7)" "no" "$(present "${P9010}")"
check "9010 is not left in held/" "no" \
  "$(compgen -G "${HELD}/9010-*.patch" >/dev/null && echo yes || echo no)"
check "no applied patch adds the 106b:1802 ANFE quirk on the final line" "0" \
  "$(grep -lF 'PCI_VENDOR_ID_APPLE, 0x1802, quirk_no_aer_anfe' "${PATCHES}"/*.patch 2>/dev/null | wc -l | tr -d ' ')"

P2010=$(ls "${PATCHES}"/2010-*.patch 2>/dev/null | head -n 1 || true)
echo "# 2010 keeps the boot-GPU guard off-T2 (cyclops fix)"
check "2010 is in patches/ (applied)" "yes" \
  "$([ -n "${P2010}" ] && echo yes || echo no)"
if [[ -n "${P2010}" ]]; then
  check "2010 defines apple_t2_present()" "yes" \
    "$(patch_has "${P2010}" 'apple_t2_present')"
  check "2010 scopes to the T2 bridge 106b:1801" "yes" \
    "$(patch_re "${P2010}" 'PCI_VENDOR_ID_APPLE, 0x1801')"
  check "2010 restores the upstream boot-GPU guard" "yes" \
    "$(patch_has "${P2010}" 'pdev != vga_default_device()')"
  check "2010 touches only vga_switcheroo.c" "1" \
    "$(grep -c '^--- a/' "${P2010}")"
fi

P9013=$(ls "${PATCHES}"/9013-*.patch 2>/dev/null | head -n 1 || true)
echo "# 9013 gates DPC enumeration on the AER capability"
check "9013 is in patches/ (applied)" "yes" \
  "$([ -n "${P9013}" ] && echo yes || echo no)"
[ -n "${P9013}" ] && check "9013 keys on dev->aer_cap" "yes" \
  "$(patch_has "${P9013}" 'dev->aer_cap')"

P9101=$(ls "${PATCHES}"/9101-*.patch 2>/dev/null | head -n 1 || true)
P9102=$(ls "${PATCHES}"/9102-*.patch 2>/dev/null | head -n 1 || true)
echo "# 9101/9102 quiet the two benign T2 boot-log lines"
check "9101 is in patches/ (applied)" "yes" \
  "$([ -n "${P9101}" ] && echo yes || echo no)"
check "9102 is in patches/ (applied)" "yes" \
  "$([ -n "${P9102}" ] && echo yes || echo no)"

echo "# the unified 7.3.0-final series is exactly the reviewed set (24 final + 6003 + 9508)"
expected_series="1001 1002 1003 2008 2009 2010 4001 4003 4004 5001 5002 6001 6002 6003 7001 8001 8002 9001 9002 9013 9101 9102 9503 9504 9506 9508"
actual_series=$(cd "${PATCHES}" 2>/dev/null && ls -1 -- *.patch 2>/dev/null | cut -c1-4 | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')
check "patches/ holds exactly the 26 reviewed patches (final 24 + 6003 + 9508)" "${expected_series}" "${actual_series}"
for n in 7002 7003 9003 9010 9011 9012 9505 9507 3001; do
  check "${n} is not applied" "no" \
    "$(compgen -G "${PATCHES}/${n}-*.patch" >/dev/null && echo yes || echo no)"
done
check "9506 maps the brcmfmac RX packet IDs DMA_BIDIRECTIONAL" "yes" \
  "$(grep -qE '^\+[[:space:]]+DMA_BIDIRECTIONAL\);' "${PATCHES}"/9506-*.patch 2>/dev/null && echo yes || echo no)"
check "5002 keeps its t2linux authorship" "yes" \
  "$(grep -qF 'From: Vasilij Markin' "${PATCHES}"/5002-*.patch 2>/dev/null && echo yes || echo no)"
check "9001 keeps Andre Eikmeyer's authorship" "yes" \
  "$(grep -qE '^From: .*Eikmeyer' "${PATCHES}"/9001-*.patch 2>/dev/null && echo yes || echo no)"

echo "# build.sh gates and names the AER choice + the 9011 final rebase + the r2 2010 fix"
# The rc7-era manifest gate required 9011 in patches/; on this line that
# deadlocks with the stale-9011 guard (which refuses 9011 in patches/), so
# the gate must instead require the canonical copy in held/. Both greps
# assert a specific positive fact about build.sh.
check "build.sh requires the canonical 9011 copy in held/ (provenance gate)" "yes" \
  "$(grep -qF 'held/9011-PCI-AER-skip-ANFE-unmask-on-Apple-T2-SEP.patch' "${REPO_ROOT}/build.sh" && echo yes || echo no)"
# Absence check: emit 'gone' when the old gate string is not present,
# 'still-there' when it is; expect 'gone'.
check "build.sh no longer greps for 9011 in patches/ in its manifest gate" "gone" \
  "$(grep -qF 'patches/9011-PCI-AER-skip-ANFE-unmask-on-Apple-T2-SEP.patch' "${REPO_ROOT}/build.sh" && echo still-there || echo gone)"
check "build.sh refuses 9010 in patches/ and held/" "yes" \
  "$(grep -qF 'patches/9010-*.patch' "${REPO_ROOT}/build.sh" && grep -qF 'held/9010-*.patch' "${REPO_ROOT}/build.sh" && echo yes || echo no)"
check "build.sh refuses a stale 9011 in patches/ (in-base on final)" "yes" \
  "$(grep -qF 'patches/9011-*.patch' "${REPO_ROOT}/build.sh" && echo yes || echo no)"
check "build.sh documents 9011's upstream commit 7209846a16" "yes" \
  "$(grep -qF '7209846a16' "${REPO_ROOT}/build.sh" && echo yes || echo no)"
check "build.sh requires 2010" "yes" \
  "$(grep -qF 'patches/2010-vga-switcheroo-keep-boot-gpu-guard-on-non-t2-apple.patch' "${REPO_ROOT}/build.sh" && echo yes || echo no)"
check "build.sh checks 2010 carries apple_t2_present" "yes" \
  "$(grep -qF 'apple_t2_present' "${REPO_ROOT}/build.sh" && echo yes || echo no)"
check "build.sh requires 9001 zalloc fix" "yes" \
  "$(grep -qF 'zalloc_cpumask_var' "${REPO_ROOT}/build.sh" && echo yes || echo no)"
check "build.sh default PKGREL is r295 (the amd64 7.3.1 build)" "yes" \
  "$(grep -qF 'PKGREL="${PKGREL:-r295}"' "${REPO_ROOT}/build.sh" && echo yes || echo no)"

echo "# boot-errors 2026-11-02"
check "build.sh disables BRCM_TRACING (brcmf_info would log at KERN_ERR)" "yes" \
  "$(grep -qxF './scripts/config --disable CONFIG_BRCM_TRACING' "${REPO_ROOT}/build.sh" && echo yes || echo no)"
check "build.sh's post-olddefconfig check expects BRCM_TRACING off" "yes" \
  "$(grep -qF "'# CONFIG_BRCM_TRACING is not set'" "${REPO_ROOT}/build.sh" && echo yes || echo no)"
check "9014 overrides only \\_SB_.PCI0.URT2 on MacBookPro16,1" "yes" \
  "$(P="${REPO_ROOT}/patches/7.4/9014-ACPI-x86-utils-treat-unused-URT2-on-MacBookPro16-1-as-not-present.patch"; grep -qF 'NOT_PRESENT_ENTRY_PATH("\\_SB_.PCI0.URT2", INTEL_KABYLAKE' "$P" && grep -qF 'DMI_MATCH(DMI_PRODUCT_NAME, "MacBookPro16,1")' "$P" && echo yes || echo no)"
check "9103 skips only the no-op early baudrate change" "yes" \
  "$(grep -qF 'bcm->dev->oper_speed != hu->init_speed)' "${REPO_ROOT}/patches/7.4/9103-Bluetooth-hci_bcm-skip-no-op-early-baudrate-change.patch" && echo yes || echo no)"

echo "# build.sh must not read held/"
check "build.sh applies only the resolved series (flat = patches/*.patch)" "yes" \
  "$(grep -qF 't2_resolve_series "${WORKING_PATH}/patches" "${T2_SERIES}"' "${REPO_ROOT}/build.sh" && grep -qF "find \"\${dir}\" -maxdepth 1 -type f -name '*.patch'" "${REPO_ROOT}/scripts/t2-series.sh" && echo yes || echo no)"
check "build.sh does not reference held/ in its apply loop" "no" \
  "$(grep -qE 'find .*held.*\.patch' "${REPO_ROOT}/build.sh" && echo yes || echo no)"

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
