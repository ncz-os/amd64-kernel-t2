#!/bin/bash
#
# Tests for scripts/anfe-wunner-lib.sh (used by the anfe-wunner wrapper) with
# SYNTHETIC artifacts: no kernel tree, no container and no compile.  Covers the
# publisher's exact-whole-line PROVENANCE validation (accept/reject), the
# config-sha and static-proof SHA binding, the tmpfs/refuse-existing/lock
# guards, clean-repo enforcement, and the locked atomic publish that never
# overwrites (or moves into) a preexisting final directory.
#
# Scratch uses T2_TEST_WORKDIR or ${TMPDIR:-/var/tmp}; /tmp, /dev/shm and /run
# are never used.
#
# Run:  bash tests/anfe_wunner_wrapper_test.sh

set -u -o pipefail

# This test exercises Linux utilities (findmnt, flock, sha256sum) that the
# build wrapper itself requires.  Skip cleanly on hosts without them rather
# than pretending a non-Linux run covers it.
for t in findmnt flock sha256sum; do
  command -v "$t" >/dev/null 2>&1 || { echo "SKIP: $t not available (Linux host required)"; exit 77; }
done

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LIB="${REPO_ROOT}/scripts/anfe-wunner-lib.sh"
WORKROOT="${T2_TEST_WORKDIR:-${TMPDIR:-/var/tmp}}"
mkdir -p "${WORKROOT}"
WORK=$(mktemp -d "${WORKROOT}/anfe-wrapper.XXXXXX") || exit 1
trap 'rm -rf "${WORK}"' EXIT

# shellcheck source=../scripts/anfe-wunner-lib.sh
# shellcheck disable=SC1091  # resolved at runtime
. "${LIB}"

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
rc() { "$@" && echo 0 || echo $?; }

KVER='7.3.0-rc6-5-t2-edge-anfe-wunner-test'
KSHA='a90ee4305c4a5df72c11b31dacfdc76e00fcf78a'
PSHA='3ceb99c9ce1c312de34b593bbdcc7bb3d07399a9'
TSHA='6010a3f0086fff9679c06c4db6cdc77c62078308b404b56c3dace079dd7a3360'
SSHA='62da50a2206e24c2c0e812ff2e72873ffd0c7070a0a83aef3a8af908024a780d'
BLOB='922a726a52a5064255e2d62b920622a99d8fedd3'
ASHA='6cd5b9ac0afe867de30757531432a60278c6654d6c1ee89275fdb1e95d1c9391'
REFSHA='7725fec798f6108b267ed3add0a19c5d294e86c9450a64beb8afe7b24d043522'

# A real config file (so anfe_verify_provenance_config can compare real hashes).
printf 'CONFIG_A=y\n' >"$WORK/cfg"
CFGSHA=$(sha256sum "$WORK/cfg" | cut -d' ' -f1)

good_prov() {
  cat >"$WORK/PROVENANCE" <<EOF
kernel_release=${KVER}
kernel_ref=v7.3-rc6
source_commit=${KSHA}
t2_repo_commit=${PSHA}
skipped_patches=9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch
anfe_wunner_test=1
anfe_kernel_ref=v7.3-rc6
anfe_kernel_source_commit=${KSHA}
anfe_packaging_commit=${PSHA}
anfe_test_patch=9013-PCI-AER-Skip-error-recovery-on-false-alarms.patch
anfe_test_patch_sha256=${TSHA}
anfe_skipped_patch=9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch
anfe_skipped_patch_sha256=${SSHA}
anfe_aer_blob=${BLOB}
anfe_aer_sha256=${ASHA}
anfe_config_gate=ok
anfe_config_test_reference_sha256=${REFSHA}
anfe_config_sha256=${CFGSHA}
anfe_cc_actual=gcc (Debian 16.2.0-3) 16.2.0
anfe_binutils_actual=2.47-6
EOF
}

echo "# provenance: exact whole-line validation"
good_prov
check "good synthetic PROVENANCE accepted" "0" \
  "$(rc anfe_verify_provenance "$WORK/PROVENANCE" "$KVER" "$KSHA" "$PSHA" "$TSHA" "$SSHA" "$BLOB" "$ASHA")"
sed 's/^anfe_aer_blob=.*/anfe_aer_blob=deadbeef/' "$WORK/PROVENANCE" >"$WORK/p_bad_blob"
check "wrong AER blob rejected" "1" \
  "$(rc anfe_verify_provenance "$WORK/p_bad_blob" "$KVER" "$KSHA" "$PSHA" "$TSHA" "$SSHA" "$BLOB" "$ASHA")"
sed 's/^anfe_wunner_test=1/anfe_wunner_test=0/' "$WORK/PROVENANCE" >"$WORK/p_mode0"
check "mode=0 rejected" "1" \
  "$(rc anfe_verify_provenance "$WORK/p_mode0" "$KVER" "$KSHA" "$PSHA" "$TSHA" "$SSHA" "$BLOB" "$ASHA")"
sed 's/^anfe_kernel_source_commit=.*/anfe_kernel_source_commit=deadbeef/' "$WORK/PROVENANCE" >"$WORK/p_bad_ksha"
check "wrong kernel source commit rejected" "1" \
  "$(rc anfe_verify_provenance "$WORK/p_bad_ksha" "$KVER" "$KSHA" "$PSHA" "$TSHA" "$SSHA" "$BLOB" "$ASHA")"
# Substring trick: a longer value must NOT satisfy the exact whole line.
sed 's/^anfe_aer_blob=.*/anfe_aer_blob='"$BLOB"'EXTRA/' "$WORK/PROVENANCE" >"$WORK/p_blob_junk"
check "blob line with trailing junk rejected (not substring)" "1" \
  "$(rc anfe_verify_provenance "$WORK/p_blob_junk" "$KVER" "$KSHA" "$PSHA" "$TSHA" "$SSHA" "$BLOB" "$ASHA")"
grep -v '^anfe_aer_blob=' "$WORK/PROVENANCE" >"$WORK/p_missing_blob"
check "missing field rejected" "1" \
  "$(rc anfe_verify_provenance "$WORK/p_missing_blob" "$KVER" "$KSHA" "$PSHA" "$TSHA" "$SSHA" "$BLOB" "$ASHA")"

echo "# config provenance block (gate ok + TEST profile sha + ACTUAL config sha + tools)"
good_prov
check "config provenance accepted (sha equals actual cfg)" "0" \
  "$(rc anfe_verify_provenance_config "$WORK/PROVENANCE" "$WORK/cfg" "$REFSHA")"
sed 's/^anfe_config_gate=ok/anfe_config_gate=no/' "$WORK/PROVENANCE" >"$WORK/p_cfgbad"
check "config gate != ok rejected" "1" \
  "$(rc anfe_verify_provenance_config "$WORK/p_cfgbad" "$WORK/cfg" "$REFSHA")"
sed 's/^anfe_config_test_reference_sha256=.*/anfe_config_test_reference_sha256=deadbeef/' "$WORK/PROVENANCE" >"$WORK/p_refbad"
check "wrong TEST profile sha rejected" "1" \
  "$(rc anfe_verify_provenance_config "$WORK/p_refbad" "$WORK/cfg" "$REFSHA")"
sed 's/^anfe_config_sha256=.*/anfe_config_sha256=0000000000000000000000000000000000000000000000000000000000000000/' "$WORK/PROVENANCE" >"$WORK/p_cfgwrong"
check "recorded config sha != actual cfg rejected" "1" \
  "$(rc anfe_verify_provenance_config "$WORK/p_cfgwrong" "$WORK/cfg" "$REFSHA")"
grep -v '^anfe_cc_actual=' "$WORK/PROVENANCE" >"$WORK/p_nocc"
check "missing actual compiler rejected" "1" \
  "$(rc anfe_verify_provenance_config "$WORK/p_nocc" "$WORK/cfg" "$REFSHA")"

echo "# config byte-compare + static proofs bound to PROVENANCE sha"
cp "$WORK/cfg" "$WORK/ref"
check "identical config accepted" "0" "$(rc anfe_verify_config "$WORK/cfg" "$WORK/ref")"
printf 'A=2\n' >"$WORK/cfg2"
check "different config rejected" "1" "$(rc anfe_verify_config "$WORK/cfg2" "$WORK/ref")"
mkdir -p "$WORK/art/static"
for f in vmlinux System.map Module.symvers kernel.release; do printf '%s\n' "$f" >"$WORK/art/static/$f"; done
{
  echo "anfe_static_vmlinux_sha256=$(sha256sum "$WORK/art/static/vmlinux" | cut -d' ' -f1)"
  echo "anfe_static_System.map_sha256=$(sha256sum "$WORK/art/static/System.map" | cut -d' ' -f1)"
  echo "anfe_static_Module.symvers_sha256=$(sha256sum "$WORK/art/static/Module.symvers" | cut -d' ' -f1)"
} >"$WORK/static_prov"
check "static proofs bound to PROVENANCE accepted" "0" \
  "$(rc anfe_verify_static "$WORK/art" "$WORK/static_prov")"
printf 'tampered\n' >>"$WORK/art/static/vmlinux"
check "static proof sha mismatch rejected" "1" \
  "$(rc anfe_verify_static "$WORK/art" "$WORK/static_prov")"
printf 'vmlinux\n' >"$WORK/art/static/vmlinux"
rm -f "$WORK/art/static/Module.symvers"
check "missing static proof rejected" "1" "$(rc anfe_verify_static "$WORK/art" "$WORK/static_prov")"

echo "# work-root filesystem guard (tmpfs refused)"
mkdir -p "$WORK/fs"
check "real dir accepted when findmnt agrees" "0" "$(rc anfe_check_work_fs "$WORK/fs")"
mkdir -p "$WORK/fakebin"
cat >"$WORK/fakebin/findmnt" <<'EOF'
#!/bin/bash
echo tmpfs
EOF
chmod +x "$WORK/fakebin/findmnt"
fake_rc=$(PATH="$WORK/fakebin:$PATH" bash -c '. "$1"; anfe_check_work_fs "$2"' _ "$LIB" "$WORK/fs" && echo 0 || echo $?)
check "tmpfs work dir rejected" "1" "$fake_rc"

echo "# clean-repo guard (tracked and untracked)"
git -C "$WORK" init -q repo
git -C "$WORK/repo" config user.name t; git -C "$WORK/repo" config user.email t@t
echo a >"$WORK/repo/tracked"; git -C "$WORK/repo" add -A; git -C "$WORK/repo" commit -qm init
check "clean repo accepted" "0" "$(rc anfe_require_clean_repo "$WORK/repo")"
echo b >"$WORK/repo/untracked"
check "untracked file rejected" "1" "$(rc anfe_require_clean_repo "$WORK/repo")"
rm -f "$WORK/repo/untracked"; echo c >"$WORK/repo/tracked"
check "modified tracked file rejected" "1" "$(rc anfe_require_clean_repo "$WORK/repo")"

echo "# scratch: fresh owned dir created; an existing dir is refused"
S="$WORK/scratch/newscr"
check "fresh scratch created" "0" "$(rc anfe_make_owned_scratch "$S" run1)"
check "owned marker written" "yes" "$([ -s "$S/.anfe-owned" ] && echo yes || echo no)"
check "existing scratch refused (never reused/deleted)" "1" "$(rc anfe_make_owned_scratch "$S" run2)"

echo "# lock: a second concurrent compile is refused"
LOCK="$WORK/anfe.lock"
# Acquire in THIS shell (not in $(), which would release on exit) so the lock
# is genuinely held while the second attempt runs.
anfe_acquire_lock "$LOCK"; lock_rc=$?
check "first lock acquired" "0" "$lock_rc"
# shellcheck disable=SC1090  # LIB is runtime-determined
( . "$LIB"; anfe_acquire_lock "$LOCK" ) >/dev/null 2>&1 && second=ok || second=refused
check "second lock refused" "refused" "$second"

echo "# publish: locked atomic rename, SHA receipt, never overwrite"
STAGE="$WORK/stage"
P="$STAGE/.k.partial-x"; F="$STAGE/k"
mkdir -p "$P"; printf 'deb\n' >"$P/a.deb"
( cd "$P" && sha256sum ./*.deb >SHA256SUMS )
check "publish succeeds" "0" "$(rc anfe_publish "$P" "$F" "$STAGE" run-a)"
check "final directory exists" "yes" "$([ -e "$F/a.deb" ] && echo yes || echo no)"

# A well-formed but WRONG hash must fail (64 zeros).
P3="$STAGE/.k.partial-z"; mkdir -p "$P3"; printf 'deb\n' >"$P3/a.deb"
( cd "$P3" && { sha256sum ./*.deb; printf '%064d  a.deb\n' 0; } >SHA256SUMS )
check "publish rejects wrong SHA256SUMS" "3" "$(rc anfe_publish "$P3" "$STAGE/k2" "$STAGE" run-z)"
# An improperly formatted line must also fail (sha256sum -c --strict).
P4="$STAGE/.k.partial-w"; mkdir -p "$P4"; printf 'deb\n' >"$P4/a.deb"
( cd "$P4" && { sha256sum ./*.deb; printf 'not-a-hash  a.deb\n'; } >SHA256SUMS )
check "publish rejects malformed SHA256SUMS (strict)" "3" "$(rc anfe_publish "$P4" "$STAGE/k3" "$STAGE" run-w)"

echo "# publish race: preexisting final untouched; contended lock refuses"
# preexisting EMPTY final
FE="$STAGE/fe"; mkdir -p "$FE"
PE="$STAGE/.fe.partial-1"; mkdir -p "$PE"; printf 'deb\n' >"$PE/a.deb"; ( cd "$PE" && sha256sum ./*.deb >SHA256SUMS )
check "publish refuses preexisting empty final" "1" "$(rc anfe_publish "$PE" "$FE" "$STAGE" run-e)"
check "empty final still empty (unchanged)" "yes" "$([ -z "$(ls -A "$FE")" ] && echo yes || echo no)"
# preexisting NONEMPTY final: must not be overwritten and must not gain a nested partial dir
FN="$STAGE/fn"; mkdir -p "$FN"; printf 'keep\n' >"$FN/keep"
PN="$STAGE/.fn.partial-1"; mkdir -p "$PN"; printf 'deb\n' >"$PN/a.deb"; ( cd "$PN" && sha256sum ./*.deb >SHA256SUMS )
check "publish refuses preexisting nonempty final" "1" "$(rc anfe_publish "$PN" "$FN" "$STAGE" run-f)"
check "nonempty final unchanged (no nested partial)" "yes" "$([ "$(ls -A "$FN")" = "keep" ] && echo yes || echo no)"
check "partial of refused publish still present" "yes" "$([ -e "$PN/a.deb" ] && echo yes || echo no)"
# contended publish lock: a concurrent writer holds it -> refuse without moving
FC="$STAGE/fc"; PC="$STAGE/.fc.partial-1"; mkdir -p "$PC"; printf 'deb\n' >"$PC/a.deb"; ( cd "$PC" && sha256sum ./*.deb >SHA256SUMS )
mkdir -p "$STAGE/.anfe-wunner-publish.lock.d"
printf 'run_id=other\n' >"$STAGE/.anfe-wunner-publish.lock.d/owner"
check "publish refused while publish lock held" "5" "$(rc anfe_publish "$PC" "$FC" "$STAGE" run-g)"
check "contended publish did not move partial, final absent" "yes" \
  "$([ -e "$PC/a.deb" ] && [ ! -e "$FC" ] && echo yes || echo no)"
# we did not create that lock dir, so our release must NOT remove it (safe cleanup)
check "foreign lock dir not removed by our release" "yes" \
  "$([ -d "$STAGE/.anfe-wunner-publish.lock.d" ] && echo yes || echo no)"
rm -rf "$STAGE/.anfe-wunner-publish.lock.d"

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
