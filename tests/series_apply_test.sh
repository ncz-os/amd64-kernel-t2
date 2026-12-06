#!/bin/bash
#
# Applies patches/*.patch, in build.sh order, to a pristine kernel source
# tree with zero fuzz and fails on any reject or fuzzed hunk.  It also checks
# that the applied source carries the SEP ANFE quirk (9011) on top of
# Wunner's 79c168e2aa95 (already in v7.3-rc7 base), 9012 and 9013 (DPC
# enumeration), 9001's correction, 9101 (T2 cert-skip info) and 9102
# (btbcm BCM4364B3) and the dropped 9010 revert.  When the base tree grows a
# per-device ANFE disable in pci_aer_init() (the cleaner upstream fix), 9011
# stops applying: that is the signal to drop it.
#
# Needs a kernel source; nothing is built.  Either:
#   KERNEL_GIT=<repo> KERNEL_REF=<ref>   (default ref t2base/rc7 is the
#                                         build hosts' name for v7.3-rc7)
#   KERNEL_TREE=<dir>                    (a pristine tree; it is copied)
# Without either, the test reports SKIP and exits 77.
#
# The patch line follows the tree like build.sh does (scripts/t2-series.sh):
# flat patches/*.patch for 7.3.x, patches/7.4/series for 7.4. T2_SERIES=<line>
# forces one.
#
# Run:  KERNEL_GIT=~/linux KERNEL_REF=v7.3-rc7 bash tests/series_apply_test.sh
#       KERNEL_TREE=<pristine v7.4-rc1> bash tests/series_apply_test.sh

set -u -o pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PATCHES="${REPO_ROOT}/patches"
KERNEL_REF="${KERNEL_REF:-t2base/rc7}"

if [[ -z "${KERNEL_GIT:-}" && -z "${KERNEL_TREE:-}" ]]; then
  echo "SKIP: set KERNEL_GIT (+KERNEL_REF) or KERNEL_TREE to a pristine kernel source"
  exit 77
fi

WORK=$(mktemp -d "${TMPDIR:-/var/tmp}/series-apply.XXXXXX") || exit 1
trap 'rm -rf "${WORK}"' EXIT
TREE="${WORK}/tree"
mkdir -p "${TREE}"
if [[ -n "${KERNEL_GIT:-}" ]]; then
  git -C "${KERNEL_GIT}" archive "${KERNEL_REF}" | tar -x -C "${TREE}" || {
    echo "FAIL: cannot export ${KERNEL_REF} from ${KERNEL_GIT}"; exit 1; }
  echo "kernel source: ${KERNEL_REF} = $(git -C "${KERNEL_GIT}" rev-parse "${KERNEL_REF}^{commit}")"
else
  cp -a "${KERNEL_TREE}/." "${TREE}/"
  echo "kernel source: ${KERNEL_TREE}"
fi

# shellcheck source=../scripts/t2-series.sh
. "${REPO_ROOT}/scripts/t2-series.sh"
tree_kv=$(sed -n 's/^VERSION = //p;s/^PATCHLEVEL = //p' "${TREE}/Makefile" | head -n 2 | paste -sd. -)
SERIES="${T2_SERIES:-$(t2_series_for_kernel "${PATCHES}" "${tree_kv}")}"
series_list=$(t2_resolve_series "${PATCHES}" "${SERIES}") || { echo "FAIL: cannot resolve series ${SERIES}"; exit 1; }
echo "patch series: ${SERIES} for kernel ${tree_kv}"

passed=0
failed=0
check() {
  local desc=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then
    printf 'ok   %s\n' "${desc}"; passed=$((passed + 1))
  else
    printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' "${desc}" "${expected}" "${actual}"
    failed=$((failed + 1))
  fi
}

applied=0
while IFS= read -r f; do
  name=${f##*/}
  if out=$(cd "${TREE}" && patch -p1 -F0 --no-backup-if-mismatch <"${f}" 2>&1); then
    # -F0 makes a fuzzed hunk fail outright; this branch only guards against
    # someone relaxing -F0 later.
    if grep -q 'with fuzz' <<<"${out}"; then
      check "${name} applies without fuzz" "no-fuzz" "fuzz"
    else
      applied=$((applied + 1))
    fi
  else
    check "${name} applies" "applied" "rejected: $(grep -iE 'failed|rej|can.t find' <<<"${out}" | head -n 3 | tr '\n' ' ')"
  fi
done <<<"${series_list}"

total=$(wc -l <<<"${series_list}" | tr -d ' ')
check "every patch applies with zero fuzz" "${total}" "${applied}"

# Always prints a number: grep -c prints 0 on no match; a missing file is 0.
cnt() {
  local n
  n=$(grep -c -- "$1" "${TREE}/$2" 2>/dev/null) || true
  printf '%s\n' "${n:-0}"
}

# 9011 SEP ANFE quirk (replaces the dropped 9010 revert). On the final line
# the same text is already in the v7.3-final base (upstream 7209846a16) and
# 9011 is held, so the checks below verify the final SOURCE carries the quirk
# regardless of which line the tree came from.
# the new bit must be declared once in pci.h and referenced three times
# (one check in aer.c, one declaration + one set in quirks.c).
check "9011: no_aer_anfe bit declared in pci.h" "yes" \
  "$([ "$(cnt 'unsigned int	no_aer_anfe:1' include/linux/pci.h)" -ge 1 ] && echo yes || echo no)"
check "9011: no_aer_anfe guarded in aer.c" "yes" \
  "$([ "$(cnt '!dev->no_aer_anfe' drivers/pci/pcie/aer.c)" -ge 1 ] && echo yes || echo no)"
check "9011: quirk_no_aer_anfe set in quirks.c for 106b:1802" "yes" \
  "$([ "$(cnt 'PCI_VENDOR_ID_APPLE, 0x1802' drivers/pci/quirks.c)" -ge 1 ] && echo yes || echo no)"
# rc7+9011 keeps upstream aer.c intact (only the no_aer_anfe check is added);
# Wunner 79c168e2aa95 is already present, eddba19b8b5f is NOT reverted.
check "ANFE handling preserved (rc7+Wunner+9011 keep upstream aer.c)" \
  "5" "$(cnt PCI_ERR_COR_ADV_NFAT drivers/pci/pcie/aer.c)"
check "Wunner 79c168e2aa95 false-alarm guard present (rc7 base)" "yes" \
  "$([ "$(cnt 'regs->cor_status & ~regs->cor_mask' drivers/pci/pcie/aer.c)" -ge 1 ] && echo yes || echo no)"
check "Wunner 79c168e2aa95 err gate in recursion path" "yes" \
  "$([ "$(cnt 'if (err)' drivers/pci/pcie/aer.c)" -ge 1 ] || [ "$(cnt 'if (pdev && err)' drivers/pci/pcie/aer.c)" -ge 1 ] && echo yes || echo no)"

if [[ "${SERIES}" == flat ]]; then
# 9013 DPC: stop advertising the DPC service on ports without an AER capability.
# The patched portdrv.c has the condition split across two lines.
check "9013 DPC: portdrv enumerates DPC only when dev->aer_cap" "yes" \
  "$([ "$(grep -c 'host->native_aer && dev->aer_cap' "${TREE}/drivers/pci/pcie/portdrv.c" 2>/dev/null || echo 0)" -ge 1 ] && echo yes || echo no)"
else
# 7.4: 9013 is superseded by Wunner's v2 series (7101-7107): portdrv stays
# upstream and dpc_probe() no longer requires an AER capability.
check "7.4: the 9013 portdrv gate is gone" "0" "$(cnt 'host->native_aer && dev->aer_cap' drivers/pci/pcie/portdrv.c)"
check "7102: dpc_probe() has no pcie_aer_is_native() gate" "0" "$(cnt 'pcie_aer_is_native(pdev) && !pcie_ports_dpc_native' drivers/pci/pcie/dpc.c)"
check "7101: dpc_is_surprise_removal() checks aer_cap" "1" "$(cnt 'if (!pdev->aer_cap)' drivers/pci/pcie/dpc.c)"
check "7107: pci_aer_init() enables error reporting without an AER capability" "1" "$(cnt 'goto enable;' drivers/pci/pcie/aer.c)"
fi

# 9001 must still carry the local zalloc_cpumask_var fix.
check "9001 correction is in apple.c" "yes" \
  "$([ "$(cnt zalloc_cpumask_var drivers/acpi/x86/apple.c)" -ge 1 ] && echo yes || echo no)"

# 9101 integrity T2 cert-skip is info, not error.
check "9101 integrity cert-skip is pr_info" "yes" \
  "$([ "$(cnt 'pr_info(\"Reading UEFI Secure Boot Certs is not supported on T2 Macs' security/integrity/platform_certs/load_uefi.c)" -ge 1 ] && echo yes || echo no)"

# 9102 btbcm BCM4364B3 + ROM firmware info-level message.
check "9102 btbcm BCM4364B3 subver entry" "yes" \
  "$([ "$(cnt '0x3032' drivers/bluetooth/btbcm.c)" -ge 1 ] && echo yes || echo no)"

# 9012 (nouveau gcx_ready NULL gsp->rm fix) is dropped: commit 4d0e27041185
# is already in v7.3-rc7. The check below asserts the upstream fix is present
# so a re-introduction is caught at test time.
check "nouveau gcx_ready guards gsp->rm (4d0e27041185, in rc7)" "1" \
  "$(cnt 'if (!gsp || !gsp->rm) {' drivers/gpu/drm/nouveau/nvkm/engine/device/user.c)"

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]] || exit 1
exit 0