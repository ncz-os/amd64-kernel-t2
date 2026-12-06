#!/bin/bash
#
# Smoke test for the build-side helpers (no kernel, no container needed):
# every tool parses, and refuses to run without its arguments (exit 2).
#
# Run:  bash tests/t2_build_tools_test.sh
set -u -o pipefail
REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
passed=0 failed=0
check() {
  if [[ "$2" == "$3" ]]; then printf 'ok   %s\n' "$1"; passed=$((passed + 1))
  else printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' "$1" "$2" "$3"; failed=$((failed + 1)); fi
}
for t in t2-rebase-rc t2-kvm-gate t2-verify-build t2-dkms-check; do
  f="${REPO_ROOT}/tools/${t}.sh"
  check "${t}.sh exists and is executable" "yes" "$([[ -x "${f}" ]] && echo yes || echo no)"
  bash -n "${f}" 2>/dev/null; check "${t}.sh parses" "0" "$?"
done
for t in t2-verify-build t2-dkms-check; do
  bash "${REPO_ROOT}/tools/${t}.sh" >/dev/null 2>&1; check "${t}.sh without arguments exits 2" "2" "$?"
done
bash "${REPO_ROOT}/tools/t2-kvm-gate.sh" >/dev/null 2>&1; check "t2-kvm-gate.sh without arguments exits non-zero" "yes" "$([[ $? -ne 0 ]] && echo yes || echo no)"
check "t2-verify-build.sh marker table lists at least six patch markers" "yes" \
  "$(awk '/^done <<.MARK.$/{f=1;next} /^MARK$/{f=0} f{n++} END{print (n>=6)?"yes":"no"}' "${REPO_ROOT}/tools/t2-verify-build.sh")"
# the gate must not chown to a host uid under rootless podman (it hands files to a sub-uid)
check "kvm gate chowns only when docker asks for it" "yes" \
  "$(grep -q 'DO_CHOWN:-0}" = 1 \]; then chown' "${REPO_ROOT}/tools/t2-kvm-gate.sh" && echo yes || echo no)"
printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
