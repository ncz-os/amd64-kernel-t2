#!/bin/bash
# shellcheck disable=SC2016,SC2034  # literal ${...} PROVENANCE greps; guard vars are eval'd
#
# Static tests for the TEST-ONLY AER false-alarm route (ANFE kept + Lukas
# Wunner's "PCI/AER: Skip error recovery on false alarms").  Nothing here
# builds, flashes or boots; no AER hardware or capability registers are
# touched.  The "unit cases" below are a host-side MODEL of the guard logic
# (zeros / all-ones / masked vs unmasked fatal/nonfatal) -- they are static
# fake cases, not real AER hardware.
#
# What is asserted:
#   * isolation: the default build is unchanged (aer9010, PKGREL 4, the
#     reviewed 21-patch series, no 9011) and test-patches/ lives outside
#     patches/ so the default apply loop cannot see it;
#   * the explicit route is reachable only via T2_ANFE_WUNNER_TEST=1, which
#     requires exactly the 9010 skip, the -anfe-wunner-test flavour, and no
#     T2_CONFIG_GATE=skip;
#   * ANFE survives (the patch does not revert eddba19b8b5f; 9010 is skipped,
#     not applied);
#   * the false-alarm guard is present and recovery is gated on err;
#   * regs is read before the GHES region is freed;
#   * pci_dev_put(pdev) is kept.
#
# Run:  bash tests/anfe_wunner_test.sh
# Override the tree under test with REPO_ROOT=<dir>.

set -u -o pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PATCHES="${REPO_ROOT}/patches"
TESTPATCHES="${REPO_ROOT}/test-patches"
BUILD="${REPO_ROOT}/build.sh"
ANFE_PATCH="${TESTPATCHES}/9013-PCI-AER-Skip-error-recovery-on-false-alarms.patch"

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
yesno() { "$@" >/dev/null 2>&1 && echo yes || echo no; }
present() { [[ -e "$1" ]] && echo yes || echo no; }

echo "# isolation: the default release is unchanged"
check "default flavour is aer9010" "yes" \
  "$(grep -qF 'T2_FLAVOUR="${T2_FLAVOUR:-aer9010}"' "${BUILD}" && echo yes || echo no)"
check "default PKGREL is still 4" "yes" \
  "$(grep -qF 'PKGREL="${PKGREL:-4}"' "${BUILD}" && echo yes || echo no)"
check "9010 is still applied by default (in patches/)" "yes" \
  "$(present "${PATCHES}/9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch")"
check "no 9011 in patches/" "no" \
  "$(ls "${PATCHES}"/9011-*.patch >/dev/null 2>&1 && echo yes || echo no)"
check "patches/ still holds the 21 reviewed patches" "21" \
  "$(find "${PATCHES}" -type f -name '*.patch' | wc -l | tr -d ' ')"

echo "# isolation: the test route is opt-in and outside patches/"
check "T2_ANFE_WUNNER_TEST defaults off" "yes" \
  "$(grep -qF 'T2_ANFE_WUNNER_TEST="${T2_ANFE_WUNNER_TEST:-0}"' "${BUILD}" && echo yes || echo no)"
check "test patch lives outside patches/ (not in the series)" "no" \
  "$(present "${PATCHES}/9013-PCI-AER-Skip-error-recovery-on-false-alarms.patch")"
check "test patch exists in test-patches/" "yes" "$(present "${ANFE_PATCH}")"
check "default apply loop still only scans patches/" "yes" \
  "$(grep -qF 't2_resolve_series "${WORKING_PATH}/patches" "${T2_SERIES}"' "${BUILD}" && echo yes || echo no)"
check "build.sh never recursive-finds test-patches" "no" \
  "$(grep -qE 'find .*test-patches.*-name' "${BUILD}" && echo yes || echo no)"
check "test-patches apply is inside an explicit mode guard" "yes" \
  "$(grep -B3 -F 'anfe_test_patches=(' "${BUILD}" | grep -qF 'if [ "${T2_ANFE_WUNNER_TEST}" = 1 ]; then' && echo yes || echo no)"

echo "# the explicit route refuses ambiguity, mislabels and bypasses"
check "requires exactly the 9010 skip name" "yes" \
  "$(grep -qF "ANFE_SKIP_9010='9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch'" "${BUILD}" && echo yes || echo no)"
check "rejects extra/unknown/mislabelled skips" "yes" \
  "$(grep -qF 'requires SKIP_PATCHES to name exactly' "${BUILD}" && echo yes || echo no)"
check "requires the -anfe-wunner-test flavour" "yes" \
  "$(grep -qF '*-anfe-wunner-test)' "${BUILD}" && echo yes || echo no)"
check "refuses T2_CONFIG_GATE=skip in this route" "yes" \
  "$(grep -qF 'refuses T2_CONFIG_GATE=skip' "${BUILD}" && echo yes || echo no)"
check "requires the Forky TEST config profile" "yes" \
  "$(grep -qF 'reference/testing/config-7.3.0-rc6-5-t2-edge-anfe-wunner-test' "${BUILD}" && echo yes || echo no)"
check "uses the TEST-only config gate (not a literal cmp)" "yes" \
  "$(grep -qF 'scripts/anfe-wunner-config-gate.sh' "${BUILD}" && echo yes || echo no)"
check "does not byte-compare against the trixie shipping reference" "no" \
  "$(grep -qF 'cmp -s .config' "${BUILD}" && echo yes || echo no)"
check "enumerates the old shipping reference as the delta baseline" "yes" \
  "$(grep -qF 'reference/shipping/config-7.3.0-rc6-4-t2-edge-aer9010' "${BUILD}" && echo yes || echo no)"
check "PROVENANCE records config sha + actual toolchain" "yes" \
  "$(grep -qF 'anfe_config_sha256=' "${BUILD}" && grep -qF 'anfe_cc_actual=' "${BUILD}" && grep -qF 'anfe_binutils_actual=' "${BUILD}" && echo yes || echo no)"
check "requires exactly one named test patch" "yes" \
  "$(grep -qF 'requires exactly one test patch' "${BUILD}" && echo yes || echo no)"
check "applies the test patch with -F0 (no fuzz)" "yes" \
  "$(grep -qF 'patch -p1 -F0 <"${ANFE_TEST_PATCH}"' "${BUILD}" && echo yes || echo no)"
check "asserts the pinned kernel source SHA in mode" "yes" \
  "$(grep -qF "anfe_expected_source='a90ee4305c4a5df72c11b31dacfdc76e00fcf78a'" "${BUILD}" && echo yes || echo no)"
check "PROVENANCE records the validated AER git blob" "yes" \
  "$(grep -qF 'anfe_aer_blob=' "${BUILD}" && echo yes || echo no)"
check "PROVENANCE records kernel source + packaging SHAs" "yes" \
  "$(grep -qF 'anfe_kernel_source_commit=${SOURCE_COMMIT}' "${BUILD}" && grep -qF 'anfe_packaging_commit=${ANFE_PKG_COMMIT}' "${BUILD}" && echo yes || echo no)"
check "PROVENANCE records test + skipped patch hashes" "yes" \
  "$(grep -qF 'anfe_test_patch_sha256=' "${BUILD}" && grep -qF 'anfe_skipped_patch_sha256=' "${BUILD}" && echo yes || echo no)"
check "caps make jobs via T2_JOBS" "yes" \
  "$(grep -qF 'make -j "${T2_JOBS}" deb-pkg' "${BUILD}" && echo yes || echo no)"
check "preserves static build proofs in mode" "yes" \
  "$(grep -qF 'static proof missing after build' "${BUILD}" && echo yes || echo no)"

echo "# the test patch is the upstream false-alarm guard, byte-addressed"
check "9013 carries the author's Subject" "yes" \
  "$(grep -qF 'Subject: [PATCH] PCI/AER: Skip error recovery on false alarms' "${ANFE_PATCH}" && echo yes || echo no)"
check "9013 names the pre/post blobs" "yes" \
  "$(grep -qF 'index d8dcd238fda1..922a726a52a5 100644' "${ANFE_PATCH}" && echo yes || echo no)"
check "9013 is 16 insertions / 6 deletions (22 changed lines)" "yes" \
  "$(grep -qF '1 file changed, 16 insertions(+), 6 deletions(-)' "${ANFE_PATCH}" && echo yes || echo no)"
check "9013 does not revert eddba19b8b5f" "no" \
  "$(grep -qF 'This reverts commit eddba19b8b5f' "${ANFE_PATCH}" && echo yes || echo no)"
check "9013 removes no ANFE token" "no" \
  "$(grep -qE '^-.*PCI_ERR_COR_ADV_NFAT' "${ANFE_PATCH}" && echo yes || echo no)"
check "9013 touches only drivers/pci/pcie/aer.c" "1" \
  "$(grep -c '^diff --git' "${ANFE_PATCH}")"

echo "# ANFE source presence: the guard must keep the ANFE fields"
check "9013 does not delete anfe_ fields" "no" \
  "$(grep -qE '^-.*anfe_' "${ANFE_PATCH}" && echo yes || echo no)"
check "build.sh asserts ANFE is retained" "yes" \
  "$(grep -qF 'PCI_ERR_COR_ADV_NFAT' "${BUILD}" && grep -qF 'anfe_' "${BUILD}" && echo yes || echo no)"

echo "# guard present: err computed from status & ~mask, recovery gated on err"
check "correctable guard line present" "yes" \
  "$(grep -qF 'err = regs->cor_status & ~regs->cor_mask;' "${ANFE_PATCH}" && echo yes || echo no)"
check "uncorrectable guard line present" "yes" \
  "$(grep -qF 'err = regs->uncor_status & ~regs->uncor_mask;' "${ANFE_PATCH}" && echo yes || echo no)"
check "recovery is wrapped in if (err)" "yes" \
  "$(grep -qF '+		if (err) {' "${ANFE_PATCH}" && echo yes || echo no)"

echo "# ordering: regs is read before the GHES pool region is freed"
read_ln=$(grep -nF 'regs = entry.regs;' "${ANFE_PATCH}" | head -n1 | cut -d: -f1)
free_ln=$(grep -nF 'ghes_estatus_pool_region_free' "${ANFE_PATCH}" | head -n1 | cut -d: -f1)
check "regs read line precedes GHES free line" "yes" \
  "$([ -n "${read_ln}" ] && [ -n "${free_ln}" ] && [ "${read_ln}" -lt "${free_ln}" ] && echo yes || echo no)"

echo "# pci_dev_put(pdev) is kept (not removed by the guard)"
check "9013 does not delete pci_dev_put(pdev)" "no" \
  "$(grep -qE '^-.*pci_dev_put\(pdev\)' "${ANFE_PATCH}" && echo yes || echo no)"
check "9013 keeps pci_dev_put(pdev) as context" "yes" \
  "$(grep -qE '^[[:space:]]+pci_dev_put\(pdev\);' "${ANFE_PATCH}" && echo yes || echo no)"

# ---------------------------------------------------------------------------
echo "# explicit route guard: functional check of build.sh's OWN guard block"
# Extract the real guard text from build.sh and run it with crafted inputs, so
# the accept/reject behaviour is exercised, not just grepped.
GUARD_BLOCK=$(sed -n '/^ANFE_SKIP_9010=/,/^fi$/p' "${BUILD}")
guard_rc() { # <skip> <localversion> <config_gate>
  ( set -eu
    REPO_PATH="${REPO_ROOT}"
    T2_ANFE_WUNNER_TEST=1
    SKIP_PATCHES="$1"
    T2_LOCALVERSION="$2"
    T2_CONFIG_GATE="${3:-}"
    eval "${GUARD_BLOCK}" ) >/dev/null 2>&1 && echo 0 || echo 1
}
check "build.sh guard block extracted" "yes" "$([ -n "${GUARD_BLOCK}" ] && echo yes || echo no)"
check "guard accepts exactly the 9010 skip" "0" \
  "$(guard_rc '9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch' '-5-t2-edge-anfe-wunner-test' '')"
check "guard rejects an extra skip" "1" \
  "$(guard_rc '9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch 9012-x.patch' '-5-t2-edge-anfe-wunner-test' '')"
check "guard rejects a wrong/mislabelled skip" "1" \
  "$(guard_rc '9012-nouveau-check-gsp-rm-as-well-as-gsp-pointer-before-gcx-ready.patch' '-5-t2-edge-anfe-wunner-test' '')"
check "guard rejects an empty skip" "1" "$(guard_rc '' '-5-t2-edge-anfe-wunner-test' '')"
check "guard rejects a non-test flavour" "1" \
  "$(guard_rc '9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch' '-4-t2-edge-aer9010' '')"
check "guard rejects T2_CONFIG_GATE=skip" "1" \
  "$(guard_rc '9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch' '-5-t2-edge-anfe-wunner-test' 'skip')"

# ---------------------------------------------------------------------------
echo "# fake unit cases (host-side model of the guard; NOT real AER hardware)"
# Model of aer_recover_work_func()'s post-patch decision:
#   err = (sev==CORRECTABLE) ? cor_status & ~cor_mask : uncor_status & ~uncor_mask
#   if (!err) skip recovery
#   else if (sev==NONFATAL) recover-normal; else if (sev==FATAL) recover-frozen
guard_decision() {
  local sev=$1 cor=$2 cmask=$3 unc=$4 umask=$5 err
  if [ "${sev}" = CORRECTABLE ]; then
    err=$(( cor & ~cmask & 0xffffffff ))
  else
    err=$(( unc & ~umask & 0xffffffff ))
  fi
  if [ "${err}" -eq 0 ]; then echo skip; return; fi
  case "${sev}" in
    NONFATAL) echo recover-normal ;;
    FATAL)    echo recover-frozen ;;
    *)        echo no-recovery ;;
  esac
}
check "zeros: no error signaled -> skip"        "skip"           "$(guard_decision FATAL 0 0 0 0)"
check "all ones status+mask -> skip"            "skip"           "$(guard_decision FATAL 0 0 0xffffffff 0xffffffff)"
check "masked uncorrectable -> skip"            "skip"           "$(guard_decision NONFATAL 0 0 0x1 0x1)"
check "masked correctable -> skip"              "skip"           "$(guard_decision CORRECTABLE 0x1 0x1 0 0)"
check "unmasked fatal -> recover (frozen)"      "recover-frozen" "$(guard_decision FATAL 0 0 0x1 0)"
check "unmasked nonfatal -> recover (normal)"   "recover-normal" "$(guard_decision NONFATAL 0 0 0x1 0)"
check "all-ones status, clear mask -> recover"  "recover-frozen" "$(guard_decision FATAL 0 0 0xffffffff 0)"
check "unmasked correctable -> no pcie_do_recovery" "no-recovery" "$(guard_decision CORRECTABLE 0x1 0 0 0)"

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
