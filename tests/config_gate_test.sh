#!/bin/bash
#
# Tests for scripts/config-gate.sh.
#
# Pure-logic tests against tiny fixture configs: no network, no kernel tree and
# no build.  The final cases run against the real shipping reference: the
# 7.2.9-1 mistake (CONFIG_SENSORS_APPLESMC=m) must still be caught, the
# reference must be the 7.3 one (no 7.2.x reference left), it must carry the
# K2 7.3 config choices, and a 7.2-era config with the symbols 7.3 removed or
# renamed must be reported as drift.
#
# Run:  bash tests/config_gate_test.sh

set -u -o pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
GATE="${REPO_ROOT}/scripts/config-gate.sh"
SHIPPING_DIR="${REPO_ROOT}/reference/shipping"
SHIPPING_REF="${SHIPPING_DIR}/config-7.3.0-rc6-4-t2-edge-aer9010"
# rc6-3 shipped with CONFIG_CGROUP_DMEM=y; kept as the previous reference.
PREV_REF="${SHIPPING_DIR}/config-7.3.0-rc6-3-t2-edge-aer9011"
WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT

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

# run_gate <args...>; sets LAST_RC and LAST_OUT (stdout+stderr).
LAST_RC=0
LAST_OUT=
run_gate() {
  LAST_OUT=$(bash "${GATE}" "$@" 2>&1) && LAST_RC=0 || LAST_RC=$?
}

contains() {
  grep -qF -- "$1" <<<"${LAST_OUT}" && echo yes || echo no
}

# A small but realistic reference config: comments, toolchain symbols, set
# values, a "not set" option and a quoted string value.
cat >"${WORK}/ref.conf" <<'EOF'
#
# Automatically generated file; DO NOT EDIT.
# Linux/x86 7.2.8 Kernel Configuration
#
CONFIG_CC_VERSION_TEXT="gcc (Debian 14.2.0-19) 14.2.0"
CONFIG_GCC_VERSION=140200
CONFIG_LD_VERSION=24400
CONFIG_AS_VERSION=24400
CONFIG_A=y
CONFIG_B=n
# CONFIG_C is not set
CONFIG_STRING="hello world"
EOF

echo "# identical configs pass"
cp "${WORK}/ref.conf" "${WORK}/same.conf"
run_gate "${WORK}/same.conf" "${WORK}/ref.conf"
check "identical => exit 0" "0" "${LAST_RC}"

echo "# a flipped symbol fails and is named"
sed 's/^CONFIG_A=y$/CONFIG_A=m/' "${WORK}/ref.conf" >"${WORK}/flip.conf"
run_gate "${WORK}/flip.conf" "${WORK}/ref.conf"
check "flip => exit 1" "1" "${LAST_RC}"
check "flip names the symbol" "yes" "$(contains 'CONFIG_A: ref=y new=m')"

echo "# an allowed regex covers the flip"
printf '# reviewed: CONFIG_A toggled for this test\n^CONFIG_A$\n' >"${WORK}/allow"
run_gate "${WORK}/flip.conf" "${WORK}/ref.conf" "${WORK}/allow"
check "allowed delta => exit 0" "0" "${LAST_RC}"
check "allowed delta is still printed" "yes" "$(contains 'CONFIG_A: ref=y new=m')"

echo "# a symbol present on only one side is reported as absent"
grep -v '^# CONFIG_C is not set$' "${WORK}/ref.conf" >"${WORK}/absent.conf"
printf 'CONFIG_D=y\n' >>"${WORK}/absent.conf"
run_gate "${WORK}/absent.conf" "${WORK}/ref.conf"
check "absent => exit 1" "1" "${LAST_RC}"
check "removed symbol is absent in new" "yes" "$(contains 'CONFIG_C: ref=n new=absent')"
check "added symbol is absent in ref" "yes" "$(contains 'CONFIG_D: ref=absent new=y')"

echo "# toolchain symbols are ignored"
cat >"${WORK}/toolchain.conf" <<'EOF'
CONFIG_CC_VERSION_TEXT="gcc (Debian 15.1.0-1) 15.1.0"
CONFIG_GCC_VERSION=150100
CONFIG_LD_VERSION=24500
CONFIG_AS_VERSION=24500
CONFIG_RUSTC_VERSION=99999
CONFIG_CLANG_VERSION=12345
CONFIG_PAHOLE_VERSION=999
CONFIG_BINDGEN_VERSION=888
CONFIG_A=y
CONFIG_B=n
# CONFIG_C is not set
CONFIG_STRING="hello world"
EOF
run_gate "${WORK}/toolchain.conf" "${WORK}/ref.conf"
check "toolchain-only diff => exit 0" "0" "${LAST_RC}"

echo "# usage errors exit 2"
run_gate
check "no args => exit 2" "2" "${LAST_RC}"
run_gate "${WORK}/same.conf"
check "one arg => exit 2" "2" "${LAST_RC}"
run_gate "${WORK}/does-not-exist" "${WORK}/ref.conf"
check "missing new config => exit 2" "2" "${LAST_RC}"
run_gate "${WORK}/same.conf" "${WORK}/ref.conf" "${WORK}/no-such-allow"
check "missing allowed file => exit 2" "2" "${LAST_RC}"

echo "# regression: the 7.2.9-1 AppleSMC mistake is caught"
grep -v '^# CONFIG_SENSORS_APPLESMC is not set$' "${SHIPPING_REF}" >"${WORK}/buggy.config"
printf 'CONFIG_SENSORS_APPLESMC=m\n' >>"${WORK}/buggy.config"
run_gate "${WORK}/buggy.config" "${SHIPPING_REF}" "${REPO_ROOT}/reference/shipping/allowed-deltas"
check "buggy applesmc => exit 1" "1" "${LAST_RC}"
check "buggy applesmc is named" "yes" "$(contains 'CONFIG_SENSORS_APPLESMC: ref=n new=m')"

echo "# the shipping reference is the unified 7.3 kernel (no 7.2.x reference left)"
newest=$(ls -1 "${SHIPPING_DIR}"/config-* 2>/dev/null | LC_ALL=C sort -V | tail -n 1)
check "build.sh's newest reference is the 7.3 t2-ncz release config" \
  "config-7.3.0-rc6-t2-ncz" "${newest##*/}"
check "no 7.2.x reference config remains" "no" \
  "$(compgen -G "${SHIPPING_DIR}/config-7.2*" >/dev/null && echo yes || echo no)"

# ref_has <exact .config line>
ref_has() { grep -qxF -- "$1" "${SHIPPING_REF}" 2>/dev/null && echo yes || echo no; }
echo "# the 7.3 reference carries the K2 config choices and the T2 invariants"
for line in 'CONFIG_DPM_WATCHDOG=y' '# CONFIG_DPM_WATCHDOG_ENABLED is not set' \
            'CONFIG_EFI_VARS_PSTORE=y' 'CONFIG_DRM_PANIC_SCREEN="kmsg"' \
            'CONFIG_RTW89_8922DE=m' 'CONFIG_NTFS_FS_WOF_COMPRESSION=y' \
            '# CONFIG_CGROUP_DMEM is not set' 'CONFIG_MODVERSIONS=y' 'CONFIG_GENKSYMS=y' \
            '# CONFIG_MODULE_SIG_FORCE is not set' 'CONFIG_LOCK_DOWN_KERNEL_FORCE_NONE=y' \
            '# CONFIG_SENSORS_APPLESMC is not set' 'CONFIG_T2BCE_CORE=m' 'CONFIG_T2BCE_AVE=m' \
            'CONFIG_FB_EFI=y' '# CONFIG_DRM_EFIDRM is not set' 'CONFIG_PM_SLEEP_SMP=y'; do
  check "reference has: ${line}" "yes" "$(ref_has "${line}")"
done

echo "# a 7.2-era config is drift against the 7.3 reference (removed/renamed symbols)"
grep -vE '^CONFIG_(SYSCTL|VDSO_DATASTORE|CRYPTO_LIB_AES_GCM)=' "${SHIPPING_REF}" >"${WORK}/old72.config"
printf 'CONFIG_PROC_SYSCTL=y\nCONFIG_HAVE_GENERIC_VDSO=y\nCONFIG_CRYPTO_LIB_AESGCM=y\n' >>"${WORK}/old72.config"
run_gate "${WORK}/old72.config" "${SHIPPING_REF}" "${SHIPPING_DIR}/allowed-deltas"
check "7.2-era symbols => exit 1" "1" "${LAST_RC}"
check "PROC_SYSCTL (folded into SYSCTL in 7.3) is named" "yes" "$(contains 'CONFIG_PROC_SYSCTL: ref=absent new=y')"
check "SYSCTL missing is named" "yes" "$(contains 'CONFIG_SYSCTL: ref=y new=absent')"
check "HAVE_GENERIC_VDSO (renamed VDSO_DATASTORE) is named" "yes" "$(contains 'CONFIG_HAVE_GENERIC_VDSO: ref=absent new=y')"

echo "# losing MODVERSIONS (the DKMS ABI backstop) is caught"
sed 's/^CONFIG_MODVERSIONS=y$/# CONFIG_MODVERSIONS is not set/' "${SHIPPING_REF}" >"${WORK}/nomodv.config"
run_gate "${WORK}/nomodv.config" "${SHIPPING_REF}" "${SHIPPING_DIR}/allowed-deltas"
check "MODVERSIONS off => exit 1" "1" "${LAST_RC}"
check "MODVERSIONS off is named" "yes" "$(contains 'CONFIG_MODVERSIONS: ref=y new=n')"

# CGROUP_DMEM must stay off: with it on, the NVIDIA open module 615.71.09
# (nvidia-kernel-open-dkms) takes its dmem path and fails at
# os-interface.c:3031 (dmem_cgroup_register_region() takes a
# const struct dmem_cgroup_init * since 7.3, e11640b9cea4). rc6-3 shipped
# with it on and every NVIDIA machine fell back to nouveau. Revisit when the
# pinned NVIDIA driver carries the fix (open-gpu-kernel-modules PR #1330).
echo "# CGROUP_DMEM stays off (NVIDIA open 615.x does not build against the 7.3 dmem API)"
check "build.sh disables CGROUP_DMEM" "yes" \
  "$(grep -qxF './scripts/config --disable CONFIG_CGROUP_DMEM' "${REPO_ROOT}/build.sh" && echo yes || echo no)"
check "build.sh never enables CGROUP_DMEM" "no" \
  "$(grep -qE '^[^#]*--enable +CONFIG_CGROUP_DMEM' "${REPO_ROOT}/build.sh" && echo yes || echo no)"
check "build.sh's post-olddefconfig check expects CGROUP_DMEM off" "yes" \
  "$(grep -qF "'# CONFIG_CGROUP_DMEM is not set'" "${REPO_ROOT}/build.sh" && echo yes || echo no)"
run_gate "${PREV_REF}" "${SHIPPING_REF}" "${SHIPPING_DIR}/allowed-deltas"
check "the rc6-3 config (CGROUP_DMEM=y) fails the rc6-4 gate" "1" "${LAST_RC}"
check "CGROUP_DMEM=y is named" "yes" "$(contains 'CONFIG_CGROUP_DMEM: ref=n new=y')"
check "CGROUP_DMEM is the only rc6-3 -> rc6-4 difference" "1" \
  "$(diff "${PREV_REF}" "${SHIPPING_REF}" | grep -c '^<')"
check "no allowed-deltas rule can hide CGROUP_DMEM" "no" \
  "$(grep -v '^#' "${SHIPPING_DIR}/allowed-deltas" | grep -q 'DMEM' && echo yes || echo no)"

echo "# the reference passes its own gate with the shipped allowed-deltas"
run_gate "${SHIPPING_REF}" "${SHIPPING_REF}" "${SHIPPING_DIR}/allowed-deltas"
check "reference vs itself => exit 0" "0" "${LAST_RC}"

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
