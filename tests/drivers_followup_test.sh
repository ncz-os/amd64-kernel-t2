#!/bin/bash
#
# Driver-warning followup kernel: apply patches/ in build.sh order to a
# pristine kernel tree, then assert the warning-suppression guards from
# 6003 (CG_TACH_STATUS on Apple T2 panel Navi 14) and 9508 (asus-wmi
# -ENODEV in fan_curve_get_factory_default) are present in the post-applied
# source. Also enforces the negative contract: real diagnostic warnings
# (TSC ADJUST FW_BUG, NVMe NGUID fallback, asus_armoury no-DMI) are NOT
# silently nuked by these followup patches.
#
# Pure shell: no kernel compile, no module load, no host mutation.
# Uses TMPDIR under the user's project tree (never /tmp, /dev/shm, /run).
#
# Run:
#   bash tests/drivers_followup_test.sh
# Override (use only the project tree the user owns):
#   KERNEL_TREE=<dir>/linux-kernel       # default: $REPO_ROOT/../amd64-kernel-t2-release-ncz-20261008/work/.../linux-kernel
#                                       # (read-only consumer)
# Override to a different pristine source:
#   KERNEL_GIT=<repo> KERNEL_REF=<ref>
#
# A pristine source must be a working-tree copy whose git status is clean
# for asus-wmi.c and smu_v11_0.c — the script checks.
set -u -o pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PATCHES="${REPO_ROOT}/patches"

# Owned scratch under the user tree (scratch-and-cleanup rule).
WORK_PARENT="${REPO_ROOT}/.drivers-followup-test"
mkdir -p "${WORK_PARENT}"
WORK=$(mktemp -d "${WORK_PARENT}/run.XXXXXX") || exit 1
trap 'rm -rf "${WORK}"' EXIT

passed=0
failed=0
check() {
  local desc=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then
    printf 'ok   %s\n' "${desc}"
    passed=$((passed + 1))
  else
    printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' "${desc}" "${expected}" "${actual}"
    failed=$((failed + 1))
  fi
}

# Resolve KERNEL_TREE.
if [[ -z "${KERNEL_TREE:-}" ]]; then
  if [[ -z "${KERNEL_GIT:-}" ]]; then
    echo "SKIP: set KERNEL_TREE or KERNEL_GIT (+KERNEL_REF) to a pristine kernel source"
    exit 77
  fi
  KERNEL_REF="${KERNEL_REF:-v7.3}"
fi

# Make a fresh working copy so we don't mutate KERNEL_TREE.
TREE="${WORK}/tree"
mkdir -p "${TREE}"

if [[ -n "${KERNEL_GIT:-}" ]]; then
  git -C "${KERNEL_GIT}" archive "${KERNEL_REF}" | tar -x -C "${TREE}" || {
    echo "FAIL: cannot export ${KERNEL_REF} from ${KERNEL_GIT}"; exit 1; }
  echo "kernel source: ${KERNEL_REF} = $(git -C "${KERNEL_GIT}" rev-parse "${KERNEL_REF}^{commit}")"
else
  cp -a "${KERNEL_TREE}/." "${TREE}/" || { echo "FAIL: cp from ${KERNEL_TREE}"; exit 1; }
  echo "kernel source: ${KERNEL_TREE}"
fi

# Verify pristine state for the two files we are about to patch.
# (`grep -c` exits 0 when there's a match; assert positively.)
pristine_asus=$(grep -c 'fan_curve_get_factory_default\|0x%08x) failed' "${TREE}/drivers/platform/x86/asus-wmi.c" || true)
pristine_smu=$(grep -c 'Got zero output on CG_TACH_STATUS' "${TREE}/drivers/gpu/drm/amd/pm/swsmu/smu11/smu_v11_0.c" || true)
if [[ "${pristine_asus}" -lt 1 ]]; then
  printf 'FAIL %s\n       expected: at least one match\n       actual:   %s\n' \
    "pristine asus-wmi.c carries the upstream pr_warn pattern" "0"
  failed=$((failed + 1))
fi
if [[ "${pristine_smu}" -lt 1 ]]; then
  printf 'FAIL %s\n       expected: at least one match\n       actual:   %s\n' \
    "pristine smu_v11_0.c carries the upstream dev_warn_once pattern" "0"
  failed=$((failed + 1))
fi

# Apply every patch in build.sh lex order with zero-fuzz.
# Abort on the FIRST reject or fuzz event: a partially-applied series
# would silently corrupt the post-applied source tree even if a later
# grep would happen to find the expected patterns; refusing to continue
# keeps the diagnostic unambiguous.
applied=0
total=$(find "${PATCHES}" -maxdepth 1 -type f -name '*.patch' | wc -l | tr -d ' ')
while IFS= read -r f; do
  name=${f##*/}
  if ! out=$(cd "${TREE}" && patch -p1 -F0 --no-backup-if-mismatch <"${f}" 2>&1); then
    printf 'FAIL %s\n%s\n' "followup series: ${name} rejected by patch(1)" "${out}" >&2
    printf '\naborting: followup series did not apply cleanly to %s\n' \
      "${KERNEL_TREE:-${KERNEL_GIT}:${KERNEL_REF}}"
    exit 1
  fi
  if grep -q 'with fuzz' <<<"${out}"; then
    # -F0 should already have turned fuzz into a non-zero exit, but defend
    # against the unlikely case of an exit-0 fuzz message and refuse to
    # continue on any malformed input.
    printf 'FAIL %s\n%s\n' "followup series: ${name} applied with fuzz" "${out}" >&2
    printf '\naborting: followup series did not apply cleanly to %s\n' \
      "${KERNEL_TREE:-${KERNEL_GIT}:${KERNEL_REF}}"
    exit 1
  fi
  applied=$((applied + 1))
done < <(find "${PATCHES}" -maxdepth 1 -type f -name '*.patch' | LC_ALL=C sort)

check "every patch in followup series applies with zero fuzz" "${total}" "${applied}"
[[ "${applied}" -eq "${total}" ]] || { echo "aborting: applied count mismatch"; exit 1; }

# --- Positive contract: each followup guard is present in the post-apply source ---
has_asus_guard=$(grep -c 'err == -ENODEV' "${TREE}/drivers/platform/x86/asus-wmi.c" || true)
has_asus_dbg=$(grep -c 'pr_debug("%s (0x%08x) not supported on this firmware' "${TREE}/drivers/platform/x86/asus-wmi.c" || true)
has_smu_guard=$(grep -c 'CG_TACH_STATUS=0 on Apple T2 panel GPU' "${TREE}/drivers/gpu/drm/amd/pm/swsmu/smu11/smu_v11_0.c" || true)
has_smu_apple=$(grep -c 'subsystem_vendor == PCI_VENDOR_ID_APPLE' "${TREE}/drivers/gpu/drm/amd/pm/swsmu/smu11/smu_v11_0.c" || true)
has_smu_ids=$(grep -c 'subsystem_device == 0x0210' "${TREE}/drivers/gpu/drm/amd/pm/swsmu/smu11/smu_v11_0.c" || true)

# 9508: -ENODEV-only demotion in fan_curve_get_factory_default.
# (There are two unrelated `if (err == -ENODEV) return 0;` lines elsewhere
# in asus-wmi.c; count within fan_curve_get_factory_default's scope only.)
check "9508: -ENODEV guard present inside fan_curve_get_factory_default" "1" \
  "$(awk '/^static int fan_curve_get_factory_default/,/^}/' "${TREE}/drivers/platform/x86/asus-wmi.c" | grep -c 'err == -ENODEV')"
check "9508: pr_debug \"not supported\" message present" "1" "${has_asus_dbg}"

# 6003: T2 panel guard keeps upstream dev_warn_once for everyone else.
check "6003: CG_TACH_STATUS Apple T2 dev_dbg message present" "1" "${has_smu_guard}"
check "6003: PCI_VENDOR_ID_APPLE subsystem_vendor check present" "1" "${has_smu_apple}"
check "6003: 106b:0210 subsystem_device ID present (LAPTOP-C/LAPTOP-A T2 panel)" "1" "${has_smu_ids}"

# dev_warn_once preserved for non-T2 hardware (negative contract).
keep_warn=$(grep -c 'Got zero output on CG_TACH_STATUS reading!' "${TREE}/drivers/gpu/drm/amd/pm/swsmu/smu11/smu_v11_0.c" || true)
check "6003: upstream dev_warn_once preserved for non-T2 hardware" "1" "${keep_warn}"

# Negative contract: real firmware error paths must remain visible.
# TSC ADJUST FW_BUG (LAPTOP-B) — untouched by these patches.
# (`TSC ADJUST differs` appears twice upstream: the pr_warn FW_BUG and the
# companion pr_info; both must still be there.)
fw_bug_tsc=$(grep -c 'TSC ADJUST differs' "${TREE}/arch/x86/kernel/tsc_sync.c" || true)
check "real-firmware-error contract: TSC ADJUST FW_BUG and notification lines both present" "2" "${fw_bug_tsc}"

# ACPI duplicate SSDT AE_ALREADY_EXISTS — already handled in upstream property.c.
ae_dup=$(grep -c 'AE_ALREADY_EXISTS' "${TREE}/drivers/acpi/property.c" || true)
check "real-firmware-error contract: ACPI AE_ALREADY_EXISTS still handled" "1" "${ae_dup}"

# NVMe NGUID fallback (Apple T2 Panel + ASUS) — already dev_warn_once.
nguid=$(grep -c 'No UUID available providing old NGUID' "${TREE}/drivers/nvme/host/sysfs.c" || true)
check "real-firmware-error contract: NVMe NGUID fallback still informational" "1" "${nguid}"

# SDMA0 fence fallback — upstream watchdog, must NOT be silently downgraded.
fence=$(grep -c 'Fence fallback timer expired' "${TREE}/drivers/gpu/drm/amd/amdgpu/amdgpu_fence.c" || true)
check "real-firmware-error contract: SDMA fence-fallback warning still surfaces" "1" "${fence}"

# Confirm we did not suppress asus-armoury's "No matching power limits" warning
# (blanket suppression is out of scope).
armoury=$(grep -c 'No matching power limits found' "${TREE}/drivers/platform/x86/asus-armoury.c" || true)
check "real-firmware-error contract: asus_armoury no-match warning kept visible" "1" "${armoury}"

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
