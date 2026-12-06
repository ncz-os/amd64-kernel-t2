#!/bin/bash
#
# anfe-wunner-lib.sh -- sourceable helpers for the TEST-ONLY anfe-wunner build
# wrapper (scripts/anfe-wunner-test-build.sh) and its tests.  Source it; do not
# execute it.  Functions are side-effect free except anfe_acquire_lock (takes a
# file descriptor) and anfe_publish (renames a directory).
#
# Return convention: 0 = ok/yes, 1 = a definite negative (bad input, would
# remove packages, dirty tree, tmpfs work dir, ...), 2 = could not evaluate the
# check (missing tool/file).  Callers treat anything non-zero as failure.
#
set -u

# Exact whole line "key=value" in a PROVENANCE file (never a substring match).
anfe_prov_has() { # <prov-file> <key> <value>
  grep -qxF "$2=$3" "$1"
}

# anfe_check_work_fs <dir> -- refuse tmpfs/ramfs/overlay work roots.
anfe_check_work_fs() {
  local dir=$1 fstype
  [ -d "$dir" ] || return 2
  command -v findmnt >/dev/null 2>&1 || return 2
  fstype=$(findmnt -n -o FSTYPE -T "$dir" 2>/dev/null) || return 2
  [ -n "$fstype" ] || return 2
  case "$fstype" in
    tmpfs|ramfs|devtmpfs|overlay) return 1 ;;
  esac
  return 0
}

# anfe_require_clean_repo <dir> -- no tracked AND no untracked changes.
anfe_require_clean_repo() {
  local dir=$1 out
  git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 2
  out=$(git -C "$dir" status --porcelain 2>/dev/null) || return 2
  [ -z "$out" ] || return 1
  return 0
}

# anfe_verify_provenance <prov> <kver> <kernel-sha> <pkg-sha> <patch-sha> <skip-sha> <aer-blob> <aer-sha>
anfe_verify_provenance() {
  local prov=$1 kver=$2 ksha=$3 psha=$4 tsha=$5 ssha=$6 blob=$7 asha=$8
  [ -f "$prov" ] || return 2
  local tpatch='9013-PCI-AER-Skip-error-recovery-on-false-alarms.patch'
  local spatch='9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch'
  anfe_prov_has "$prov" kernel_release "$kver"                || return 1
  anfe_prov_has "$prov" anfe_wunner_test 1                    || return 1
  anfe_prov_has "$prov" anfe_kernel_ref v7.3-rc6              || return 1
  anfe_prov_has "$prov" source_commit "$ksha"                 || return 1
  anfe_prov_has "$prov" anfe_kernel_source_commit "$ksha"     || return 1
  anfe_prov_has "$prov" anfe_packaging_commit "$psha"         || return 1
  anfe_prov_has "$prov" t2_repo_commit "$psha"                || return 1
  anfe_prov_has "$prov" anfe_test_patch "$tpatch"             || return 1
  anfe_prov_has "$prov" anfe_test_patch_sha256 "$tsha"        || return 1
  anfe_prov_has "$prov" anfe_skipped_patch "$spatch"          || return 1
  anfe_prov_has "$prov" anfe_skipped_patch_sha256 "$ssha"     || return 1
  anfe_prov_has "$prov" anfe_aer_blob "$blob"                 || return 1
  anfe_prov_has "$prov" anfe_aer_sha256 "$asha"               || return 1
  return 0
}

# anfe_verify_static <artdir> <prov> -- the static build proofs exist AND their
# actual sha256 match the values the build recorded in PROVENANCE (binding, not
# mere existence).
anfe_verify_static() {
  local art=$1 prov=$2 f key actual expected
  for f in vmlinux System.map Module.symvers kernel.release; do
    [ -s "$art/static/$f" ] || return 1
  done
  [ -f "$prov" ] || return 2
  for f in vmlinux System.map Module.symvers; do
    key="anfe_static_${f}_sha256"
    actual=$(sha256sum "$art/static/$f" | cut -d' ' -f1)
    expected=$(grep -m1 "^${key}=" "$prov" | cut -d= -f2-)
    [ -n "$expected" ] || return 1
    [ "$actual" = "$expected" ] || return 1
  done
  return 0
}

# anfe_verify_config <built-config> <reference-config> -- byte-for-byte.
anfe_verify_config() { cmp -s "$1" "$2"; }

# anfe_verify_config_test <built> <test-ref> <old-ref> <repo-root> -- run the
# TEST-only config gate (functional equality + toolchain metadata match).
anfe_verify_config_test() { # <built> <test-ref> <old-ref> <repo>
  bash "$4/scripts/anfe-wunner-config-gate.sh" "$1" "$2" "$3"
}

# anfe_verify_provenance_config <prov> <cfg> <test-ref-sha256> -- the TEST
# route's config block: gate recorded ok, TEST profile sha matches, and the
# recorded anfe_config_sha256 EQUALS the actual built config's sha256 (not just
# a 64-hex pattern), plus real compiler/binutils values.
anfe_verify_provenance_config() {
  local prov=$1 cfg=$2 refsha=$3 actual
  [ -f "$prov" ] || return 2
  [ -f "$cfg" ] || return 2
  actual=$(sha256sum "$cfg" | cut -d' ' -f1)
  anfe_prov_has "$prov" anfe_config_gate ok || return 1
  anfe_prov_has "$prov" anfe_config_test_reference_sha256 "$refsha" || return 1
  anfe_prov_has "$prov" anfe_config_sha256 "$actual" || return 1
  grep -q '^anfe_cc_actual=.*gcc' "$prov" || return 1
  grep -q '^anfe_binutils_actual=' "$prov" || return 1
  return 0
}

# anfe_make_owned_scratch <dir> <run_id> -- create a fresh owned scratch dir;
# refuse (never delete/reuse) if <dir> already exists. Marks it ".anfe-owned".
anfe_make_owned_scratch() {
  local dir=$1 id=$2
  [ ! -e "$dir" ] || return 1
  mkdir -p "$dir" || return 2
  printf 'anfe-wunner owned scratch run_id=%s user=%s host=%s\n' \
    "$id" "$(id -un)" "$(hostname)" >"$dir/.anfe-owned" || return 2
  return 0
}

# anfe_acquire_lock <lockfile> -- non-blocking exclusive lock on fd 9; refuses a
# second concurrent compile.
anfe_acquire_lock() {
  exec 9>"$1" || return 2
  flock -n 9 || return 1
  return 0
}

# --- publish-parent lock ----------------------------------------------------
# A shared/NFS-safe atomic lock for the publish step, so two builders writing
# to the same T2_PUBLISH_DEST cannot interleave a check-and-rename.
# `mkdir` is atomic on NFS; an owner marker makes cleanup safe (we only remove
# a lock directory we created). No `ln`/`ln -sfn` is used.
anfe_publish_begin() { # <destdir> <run_id>
  local dest=$1 run=$2 ldir="$1/.anfe-wunner-publish.lock.d"
  [ -d "$dest" ] || return 2
  mkdir "$ldir" 2>/dev/null || return 1
  printf 'run_id=%s\npid=%s\nhost=%s\n' "$run" "$$" "$(hostname)" >"$ldir/owner" 2>/dev/null || true
  ANFE_PUBLISH_LOCK_DIR="$ldir"
  ANFE_PUBLISH_LOCK_RUN="$run"
  return 0
}

anfe_publish_end() { # <destdir>
  local dest=$1 ldir="$1/.anfe-wunner-publish.lock.d"
  if [ "${ANFE_PUBLISH_LOCK_DIR:-}" = "$ldir" ] && \
     [ "${ANFE_PUBLISH_LOCK_RUN:-}" != "" ] && \
     grep -qxF "run_id=${ANFE_PUBLISH_LOCK_RUN}" "$ldir/owner" 2>/dev/null; then
    rm -rf "$ldir"
  fi
  ANFE_PUBLISH_LOCK_DIR=
  ANFE_PUBLISH_LOCK_RUN=
  return 0
}

# anfe_publish <partial-dir> <final-dir> <destdir> <run_id>
# Lock the publish parent, RE-CHECK the final under the lock, verify
# SHA256SUMS, then atomically rename with `mv -T`. There is deliberately NO
# fallback to a plain `mv` (which could move PARTIAL *inside* an existing
# FINAL); if the rename fails, nothing moves and the caller fails.
anfe_publish() {
  local partial=$1 final=$2 dest=$3 run=$4 rc=0
  [ -d "$partial" ] || return 2
  [ -f "$partial/SHA256SUMS" ] || return 2
  anfe_publish_begin "$dest" "$run" || return 5
  if [ -e "$final" ]; then
    rc=1
  elif ! ( cd "$partial" && sha256sum -c --quiet --strict SHA256SUMS >/dev/null 2>&1 ); then
    rc=3
  elif ! mv -T "$partial" "$final" 2>/dev/null; then
    rc=4
  fi
  anfe_publish_end "$dest"
  return "$rc"
}
