#!/bin/bash
#
# Tests for scripts/config-gate.sh.
#
# Pure-logic tests against tiny fixture configs: no network, no kernel tree and
# no build.  The final case is a regression test that proves the 7.2.9-1
# mistake (CONFIG_SENSORS_APPLESMC=m) would have been caught by the real
# shipping reference.
#
# Run:  bash tests/config_gate_test.sh

set -u -o pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
GATE="${REPO_ROOT}/scripts/config-gate.sh"
SHIPPING_REF="${REPO_ROOT}/reference/shipping/config-7.2.9-2-t2-trixie"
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

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
