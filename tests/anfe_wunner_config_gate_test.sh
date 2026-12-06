#!/bin/bash
#
# Tests for scripts/anfe-wunner-config-gate.sh (the TEST-only config gate):
# set / "# CONFIG_X is not set" / absent normalization, exact 8-symbol allow-list
# vs the old shipping reference, and equality with the Forky TEST profile.
# Synthetic configs plus the real fixtures.  No kernel tree, no compile.
# Scratch uses T2_TEST_WORKDIR or ${TMPDIR:-/var/tmp}; /tmp, /dev/shm and /run
# are never used.
#
# Run:  bash tests/anfe_wunner_config_gate_test.sh

set -u -o pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
GATE="${REPO_ROOT}/scripts/anfe-wunner-config-gate.sh"
WORKROOT="${T2_TEST_WORKDIR:-${TMPDIR:-/var/tmp}}"
mkdir -p "${WORKROOT}"
WORK=$(mktemp -d "${WORKROOT}/cfggate.XXXXXX") || exit 1
trap 'rm -rf "${WORK}"' EXIT

passed=0
failed=0
check() {
  local desc=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then
    printf 'ok   %s\n' "${desc}"; passed=$((passed + 1))
  else
    printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' \
      "${desc}" "${expected}" "${actual}"; failed=$((failed + 1))
  fi
}
rc() { "$@" >/dev/null 2>&1 && echo 0 || echo $?; }

# Synthetic: testref differs from oldref by exactly the enumerated 8 symbols.
testref="${WORK}/testref"
cat >"${testref}" <<'EOF'
# synthetic TEST reference (Forky/gcc16)
CONFIG_A=y
# CONFIG_DRIVERX is not set
CONFIG_CC_VERSION_TEXT="gcc (Debian 16.2.0-3) 16.2.0"
CONFIG_GCC_VERSION=160200
CONFIG_AS_VERSION=24700
CONFIG_LD_VERSION=24700
CONFIG_PAHOLE_VERSION=132
CONFIG_CC_HAS_COUNTED_BY=y
CONFIG_CC_HAS_COUNTED_BY_PTR=y
CONFIG_CC_HAS_MULTIDIMENSIONAL_NONSTRING=y
EOF
oldref="${WORK}/oldref"
cat >"${oldref}" <<'EOF'
# synthetic old shipping reference (trixie/gcc14)
CONFIG_A=y
# CONFIG_DRIVERX is not set
CONFIG_CC_VERSION_TEXT="gcc (Debian 14.2.0-19) 14.2.0"
CONFIG_GCC_VERSION=140200
CONFIG_AS_VERSION=24400
CONFIG_LD_VERSION=24400
CONFIG_PAHOLE_VERSION=130
EOF

echo "# synthetic: exact allow-list + normalization"
check "functional-identical + exact-8 delta accepted" "0" \
  "$(rc bash "${GATE}" "${testref}" "${testref}" "${oldref}")"

sed 's/^# CONFIG_DRIVERX is not set$/CONFIG_DRIVERX=m/' "${testref}" >"${WORK}/wrongdriver"
check "wrong driver selection rejected" "1" \
  "$(rc bash "${GATE}" "${WORK}/wrongdriver" "${testref}" "${oldref}")"

cp "${testref}" "${WORK}/extra"; printf 'CONFIG_NEW_FEATURE=y\n' >>"${WORK}/extra"
check "extra functional symbol rejected" "1" \
  "$(rc bash "${GATE}" "${WORK}/extra" "${testref}" "${oldref}")"

cp "${testref}" "${WORK}/extracc"; printf 'CONFIG_CC_HAS_FOO=y\n' >>"${WORK}/extracc"
check "extra CONFIG_CC_HAS_* rejected (no broad prefix allow)" "1" \
  "$(rc bash "${GATE}" "${WORK}/extracc" "${testref}" "${oldref}")"

sed 's/^CONFIG_GCC_VERSION=.*/CONFIG_GCC_VERSION=150000/' "${testref}" >"${WORK}/badgcc"
check "mismatched toolchain field rejected" "1" \
  "$(rc bash "${GATE}" "${WORK}/badgcc" "${testref}" "${oldref}")"

check "old shipping reference as built rejected" "1" \
  "$(rc bash "${GATE}" "${oldref}" "${testref}" "${oldref}")"

# set -> unset flip of a functional symbol (unset form) must be rejected.
sed 's/^CONFIG_A=y$/# CONFIG_A is not set/' "${testref}" >"${WORK}/flip_unset"
check "functional set->unset flip rejected" "1" \
  "$(rc bash "${GATE}" "${WORK}/flip_unset" "${testref}" "${oldref}")"

# old has a set symbol the built config simply drops (absent) -> value n -> reject.
cp "${oldref}" "${WORK}/old_extra_set"; printf 'CONFIG_DROPPED=y\n' >>"${WORK}/old_extra_set"
check "old set symbol absent in built rejected" "1" \
  "$(rc bash "${GATE}" "${testref}" "${testref}" "${WORK}/old_extra_set")"

# old UNSET entry dropped (absent in built/test) is NOT a value change: accepted.
cp "${oldref}" "${WORK}/old_extra_unset"; printf '# CONFIG_DROPPED is not set\n' >>"${WORK}/old_extra_unset"
check "old unset entry dropped (absent) tolerated" "0" \
  "$(rc bash "${GATE}" "${testref}" "${testref}" "${WORK}/old_extra_unset")"

echo "# real fixtures: Forky TEST profile vs trixie shipping reference"
T="${REPO_ROOT}/reference/testing/config-7.3.0-rc6-5-t2-edge-anfe-wunner-test"
S="${REPO_ROOT}/reference/shipping/config-7.3.0-rc6-4-t2-edge-aer9010"
check "real Forky TEST profile accepted" "0" "$(rc bash "${GATE}" "${T}" "${T}" "${S}")"
check "real shipping reference rejected as built" "1" "$(rc bash "${GATE}" "${S}" "${T}" "${S}")"
sed 's/^# CONFIG_SENSORS_APPLESMC is not set$/CONFIG_SENSORS_APPLESMC=m/' "${T}" >"${WORK}/real_wrongdriver"
check "real wrong driver (APPLESMC=m) rejected" "1" \
  "$(rc bash "${GATE}" "${WORK}/real_wrongdriver" "${T}" "${S}")"
sed 's/^CONFIG_PAHOLE_VERSION=.*/CONFIG_PAHOLE_VERSION=999/' "${T}" >"${WORK}/real_badpahole"
check "real mismatched pahole version rejected" "1" \
  "$(rc bash "${GATE}" "${WORK}/real_badpahole" "${T}" "${S}")"

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
