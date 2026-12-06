#!/bin/bash
#
# Apply the full T2 series to a real pristine kernel source and prove the two
# AER routes:
#
#   default : all patches/*.patch (9010 applied) -> ANFE reverted,
#             aer.c blob c196c94f43d7;
#   test    : all patches/*.patch except 9010, then test-patches/*.patch
#             -> ANFE kept + false-alarm guard, aer.c blob 922a726a52a5.
#
# Both routes must apply with zero fuzz (patch -p1 -F0).  Nothing is built.
# This is the only test that needs real kernel source:
#   KERNEL_GIT=<repo> KERNEL_REF=<ref>   (default ref v7.3-rc6)
#   KERNEL_TREE=<dir>                    (a pristine tree; it is copied)
# Without either, the test reports SKIP and exits 77.
#
# Scratch is placed in T2_TEST_WORKDIR (default ${TMPDIR:-/var/tmp}).  Point
# that at a project-disk directory when running on a shared build host; /tmp,
# /dev/shm and /run are never used.
#
# Run:  KERNEL_GIT=~/linux KERNEL_REF=v7.3-rc6 bash tests/anfe_wunner_series_apply_test.sh

set -u -o pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PATCHES="${REPO_ROOT}/patches"
TESTPATCHES="${REPO_ROOT}/test-patches"
KERNEL_REF="${KERNEL_REF:-v7.3-rc6}"
SKIP_9010="9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch"
BLOB_9010="c196c94f43d7b5f5db8b89e149f5e3c5d53a8fa6"
BLOB_TEST="922a726a52a5064255e2d62b920622a99d8fedd3"

if [[ -z "${KERNEL_GIT:-}" && -z "${KERNEL_TREE:-}" ]]; then
  echo "SKIP: set KERNEL_GIT (+KERNEL_REF) or KERNEL_TREE to a pristine kernel source"
  exit 77
fi

WORKROOT="${T2_TEST_WORKDIR:-${TMPDIR:-/var/tmp}}"
mkdir -p "${WORKROOT}"
WORK=$(mktemp -d "${WORKROOT}/anfe-series.XXXXXX") || exit 1
trap 'rm -rf "${WORK}"' EXIT

export_tree() {
  local tree=$1
  mkdir -p "${tree}"
  if [[ -n "${KERNEL_GIT:-}" ]]; then
    git -C "${KERNEL_GIT}" archive "${KERNEL_REF}" | tar -x -C "${tree}" || return 1
    echo "kernel source: ${KERNEL_REF} = $(git -C "${KERNEL_GIT}" rev-parse "${KERNEL_REF}^{commit}")"
  else
    cp -a "${KERNEL_TREE}/." "${tree}/"
    echo "kernel source: ${KERNEL_TREE}"
  fi
}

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
blob() { git hash-object "$1"; }
cnt() { local n; n=$(grep -c -- "$1" "$2" 2>/dev/null) || true; printf '%s\n' "${n:-0}"; }
apply_route() { # <tree> <patches...>
  local tree=$1; shift
  local f out n_apply=0 n_total=0
  for f in "$@"; do
    n_total=$((n_total + 1))
    if out=$(cd "${tree}" && patch -p1 -F0 --no-backup-if-mismatch <"${f}" 2>&1); then
      if grep -q 'with fuzz' <<<"${out}"; then
        check "${f##*/} applies without fuzz" "no-fuzz" "fuzz"
      else
        n_apply=$((n_apply + 1))
      fi
    else
      check "${f##*/} applies" "applied" \
        "rejected: $(grep -iE 'failed|rej|can.t find' <<<"${out}" | head -n 1)"
    fi
  done
  check "all ${n_total} patches in this route apply with zero fuzz" "${n_total}" "${n_apply}"
}

full_series=()
while IFS= read -r f; do full_series+=("$f"); done < <(find "${PATCHES}" -type f -name '*.patch' | LC_ALL=C sort)
test_series=()
for f in "${full_series[@]}"; do [[ "${f##*/}" == "${SKIP_9010}" ]] || test_series+=("$f"); done
test_patches=()
while IFS= read -r f; do test_patches+=("$f"); done < <(find "${TESTPATCHES}" -type f -name '*.patch' | LC_ALL=C sort)

echo "# default route: full series, 9010 applied (ANFE reverted)"
DEFAULT_TREE="${WORK}/default"
export_tree "${DEFAULT_TREE}" >/dev/null || { echo "FAIL: cannot export kernel source"; exit 1; }
apply_route "${DEFAULT_TREE}" "${full_series[@]}"
check "default: aer.c is the 9010 post-image blob" "${BLOB_9010}" \
  "$(blob "${DEFAULT_TREE}/drivers/pci/pcie/aer.c")"
check "default: no ANFE handling left in aer.c" "0" \
  "$(cnt PCI_ERR_COR_ADV_NFAT "${DEFAULT_TREE}/drivers/pci/pcie/aer.c")"
check "default: no anfe_ fields left in pci.h" "0" \
  "$(cnt anfe_ "${DEFAULT_TREE}/drivers/pci/pci.h")"
check "default: no false-alarm guard" "0" \
  "$(cnt 'err = regs->cor_status' "${DEFAULT_TREE}/drivers/pci/pcie/aer.c")"

echo "# test route: series minus 9010, then test-patches (ANFE kept + guard)"
TEST_TREE="${WORK}/test"
export_tree "${TEST_TREE}" >/dev/null || { echo "FAIL: cannot export kernel source"; exit 1; }
apply_route "${TEST_TREE}" "${test_series[@]}" "${test_patches[@]}"
check "test: aer.c is the upstream post-image blob" "${BLOB_TEST}" \
  "$(blob "${TEST_TREE}/drivers/pci/pcie/aer.c")"
check "test: ANFE handling is present in aer.c" "yes" \
  "$([ "$(cnt PCI_ERR_COR_ADV_NFAT "${TEST_TREE}/drivers/pci/pcie/aer.c")" -gt 0 ] && echo yes || echo no)"
check "test: anfe_ fields are present in pci.h" "yes" \
  "$([ "$(cnt anfe_ "${TEST_TREE}/drivers/pci/pci.h")" -gt 0 ] && echo yes || echo no)"
check "test: correctable false-alarm guard present" "1" \
  "$(cnt 'err = regs->cor_status & ~regs->cor_mask;' "${TEST_TREE}/drivers/pci/pcie/aer.c")"
check "test: uncorrectable false-alarm guard present" "1" \
  "$(cnt 'err = regs->uncor_status & ~regs->uncor_mask;' "${TEST_TREE}/drivers/pci/pcie/aer.c")"
check "test: recovery gated on err" "1" \
  "$(cnt 'if (err) {' "${TEST_TREE}/drivers/pci/pcie/aer.c")"
read_ln=$(grep -nF 'regs = entry.regs;' "${TEST_TREE}/drivers/pci/pcie/aer.c" | head -n1 | cut -d: -f1)
free_ln=$(grep -nF 'ghes_estatus_pool_region_free' "${TEST_TREE}/drivers/pci/pcie/aer.c" | head -n1 | cut -d: -f1)
check "test: regs read before GHES free" "yes" \
  "$([ -n "${read_ln}" ] && [ -n "${free_ln}" ] && [ "${read_ln}" -lt "${free_ln}" ] && echo yes || echo no)"
check "test: pci_dev_put(pdev) kept" "1" "$(cnt 'pci_dev_put(pdev);' "${TEST_TREE}/drivers/pci/pcie/aer.c")"

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
