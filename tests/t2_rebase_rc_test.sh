#!/bin/bash
#
# tools/t2-rebase-rc.sh on a synthetic kernel + packaging repo (no network,
# no kernel source): a clean, an offset, an upstreamed and a failing patch
# must get the matching status; the upstreamed one is dropped from the series,
# the failing one stops the run (exit 1), and a verify against the unchanged
# base reports IDENTICAL when nothing moved.
#
# Run:  bash tests/t2_rebase_rc_test.sh
set -u -o pipefail
REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
passed=0 failed=0
check() {
  if [[ "$2" == "$3" ]]; then printf 'ok   %s\n' "$1"; passed=$((passed + 1))
  else printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' "$1" "$2" "$3"; failed=$((failed + 1)); fi
}
T=$(mktemp -d "${TMPDIR:-/var/tmp}/t2-rebase-test.XXXXXX") || exit 1
trap 'rm -rf "${T}"' EXIT
G() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main "$@"; }

# kernel: v9.8-rc1 has a.c b.c c.c; v9.8-rc2 also carries the change of 0003
K="${T}/linux"; mkdir -p "${K}"; G -C "${K}" init -q
printf 'VERSION = 9\nPATCHLEVEL = 8\n' >"${K}/Makefile"
seq 1 20 >"${K}/a.c"; seq 1 20 >"${K}/b.c"; seq 1 20 >"${K}/c.c"; seq 1 20 >"${K}/d.c"
G -C "${K}" add -A; G -C "${K}" commit -qm base; G -C "${K}" tag v9.8-rc1

# packaging repo with the tool, the resolver and a 9.8 series
P="${T}/pkg"; mkdir -p "${P}/tools" "${P}/scripts" "${P}/patches/9.8"
cp "${REPO_ROOT}/tools/t2-rebase-rc.sh" "${REPO_ROOT}/tools/t2-kvm-gate.sh" "${P}/tools/"
cp "${REPO_ROOT}/scripts/t2-series.sh" "${P}/scripts/"
mk() { # mk <file> <name> <line> <new>  -> a one-file patch that changes line N
  local f=$1 name=$2 ln=$3 new=$4 w="${T}/mk"; rm -rf "${w}"; mkdir -p "${w}/a" "${w}/b"
  cp "${K}/${f}" "${w}/a/${f}"; sed "${ln}s/.*/${new}/" "${K}/${f}" >"${w}/b/${f}"
  { printf 'From 0000000000000000000000000000000000000000 Mon Sep 17 00:00:00 2001\nSubject: [PATCH] %s\n\n---\n' "${name}"
    (cd "${w}" && diff -u "a/${f}" "b/${f}") | sed '1s#^--- a/#--- a/#'; } >"${P}/patches/${name}.patch"
  sed -i.bak "s#^diff -u .*##" "${P}/patches/${name}.patch"; rm -f "${P}/patches/${name}.patch.bak"
}
mk a.c 0001-clean 5 A5; mk b.c 0002-offset 10 B10; mk c.c 0003-upstreamed 15 C15; mk d.c 0004-fails 8 D8
printf '# amd64 T2 patch series for Linux 9.8 (base v9.8-rc1 = %s).\n# test series\n0001-clean.patch\n0002-offset.patch\n0003-upstreamed.patch\n' \
  "$(G -C "${K}" rev-parse --short=12 v9.8-rc1)" >"${P}/patches/9.8/series"
G -C "${P}" init -q; G -C "${P}" add -A; G -C "${P}" commit -qm pkg

# rc2: 0003 is upstream, b.c gains 3 lines on top (offset for 0002)
sed -i.bak '15s/.*/C15/' "${K}/c.c"; { printf 'x\ny\nz\n'; cat "${K}/b.c"; } >"${K}/b.new"; mv "${K}/b.new" "${K}/b.c"; rm -f "${K}"/*.bak
G -C "${K}" commit -qam "upstreamed"; G -C "${K}" tag v9.8-rc2

run() { (cd "${P}" && bash tools/t2-rebase-rc.sh --kernel-git "${K}" --base-ref HEAD --work "${T}/w" "$@" 2>&1); }

out=$(run --tag v9.8-rc1 --verify-against HEAD); rc=$?
check "rc1 dry run against its own base exits 0" "0" "${rc}"
check "rc1 dry run reports IDENTICAL" "1" "$(grep -c '^VERIFY IDENTICAL' <<<"${out}")"

out=$(run --tag v9.8-rc2 --verify-against HEAD); rc=$?
check "rc2 verify against the old base differs (exit 3)" "3" "${rc}"
check "0001 clean" "1" "$(grep -c '^| 0001 | 0001-clean.patch | clean |' <<<"${out}")"
check "0002 offset" "1" "$(grep -c '^| 0002 | 0002-offset.patch | offset | offsets 3 |' <<<"${out}")"
check "0003 upstreamed" "1" "$(grep -c '^| 0003 | 0003-upstreamed.patch | upstreamed |' <<<"${out}")"
s=$(ls -d "${T}"/w/run-v9.8-rc2-*/pkg | tail -n 1)/patches/9.8/series
check "0003 dropped from the produced series" "0" "$(grep -c '^0003-' "${s}")"
check "dropped line recorded" "1" "$(grep -c '^# Dropped (already upstream in v9.8-rc2): 0003.' "${s}")"
check "base line names rc2" "1" "$(grep -c "^# amd64 T2 patch series for Linux 9.8 (base v9.8-rc2 = $(G -C "${K}" rev-parse --short=12 v9.8-rc2))." "${s}")"

# a failing patch stops the run before tests/commit
printf '0004-fails.patch\n' >>"${P}/patches/9.8/series"
sed -i.bak 's/^8$/eight/' "${K}/d.c"; rm -f "${K}"/*.bak; G -C "${K}" commit -qam "conflict"; G -C "${K}" tag v9.8-rc3
G -C "${P}" commit -qam "add 0004"
out=$(run --tag v9.8-rc3); rc=$?
check "a failing patch exits 1" "1" "${rc}"
check "0004 FAIL" "1" "$(grep -c '^| 0004 | 0004-fails.patch | FAIL |' <<<"${out}")"
check "nothing committed after FAIL" "1" "$(grep -c 'needs a hand port; stopping' <<<"${out}")"
check "a tag that is not vX.Y[-rcN] is a usage error (exit 2)" "2" "$(run --tag 9.8 >/dev/null; echo $?)"

G -C "${P}" worktree prune 2>/dev/null
printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
