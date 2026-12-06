#!/bin/bash
#
# t2-rebase-rc.sh -- carry a versioned patch line (patches/<major.minor>/series)
# onto a new mainline tag, record a per-patch status table, then optionally
# commit, build, KVM-gate and push the result.
#
# Usage:
#   tools/t2-rebase-rc.sh --tag v7.4-rc2 --kernel-git <linux repo with the tag> [options]
#
# Options:
#   --tag TAG            new kernel tag (required), e.g. v7.4-rc2
#   --kernel-git DIR     local linux git repo that holds TAG (bare or not, may be
#                        shallow). Default $T2_KERNEL_GIT.
#   --fetch              fetch TAG from $T2_UPSTREAM (default torvalds on
#                        git.kernel.org) into --kernel-git first
#   --base-ref REF       packaging ref to start from (default: the newest
#                        origin/feat/amd64-<mm>-rc*-* branch for the tag's line)
#   --line MM            patch line (default: <major.minor> of TAG)
#   --work DIR           scratch root; must not be tmpfs/ramfs
#                        (default ~/Projects/t2-rc-rebase-<UTC date>)
#   --branch NAME        output branch (default feat/amd64-<mm>-<rcN>-<YYYYMMDD>)
#   --verify-against REF compare the produced series with REF patch for patch
#                        (series file + sha256 of every resolved entry); exit
#                        non-zero unless identical. Used for the dry run.
#   --refresh-fuzz       a single-commit patch that only applies with fuzz is
#                        regenerated (as a port under patches/<mm>/) instead of
#                        failing; multi-commit files always fail
#   --commit             commit the result on --branch (in a worktree)
#   --build              run build.sh in a debian:forky container from the
#                        committed result (implies --commit)
#   --kvm                KVM-boot the built kernel with tools/t2-kvm-gate.sh
#   --push               push --branch to origin; refuses an existing branch
#   --pkgrel N           package revision for --build (default 1)
#   --jobs N / --memory M  container limits for --build (default nproc / 40g)
#
# Per-patch status (every entry applied in series order, patch -p1 -F0, the
# same way build.sh applies it):
#   clean       applies at the recorded lines           -> file kept byte-identical
#   offset      applies with line offsets only          -> file kept byte-identical
#   upstreamed  does not apply, reverse-applies cleanly -> dropped from the series
#               (the upstream commit is looked up by subject when history allows)
#   refreshed   applied only with fuzz, regenerated     -> new port file (--refresh-fuzz)
#   FAIL        needs a hand port; nothing after the tool's apply step runs
#
# Exit: 0 success, 1 a patch FAILs or a gate fails, 2 usage/preflight error,
#       3 --verify-against found a difference.
set -u -o pipefail

die() { echo "ERROR: $*" >&2; exit 2; }
log() { echo "== $*"; }

TOOL_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(git -C "${TOOL_DIR}/.." rev-parse --show-toplevel) || die "not inside the packaging repo"

TAG="" KGIT="${T2_KERNEL_GIT:-}" FETCH=0 BASE_REF="" LINE="" WORK="" BRANCH=""
VERIFY="" REFRESH=0 COMMIT=0 BUILD=0 KVM=0 PUSH=0 PKGREL=1
JOBS=$(nproc 2>/dev/null || echo 8) MEMORY=40g
UPSTREAM="${T2_UPSTREAM:-https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git}"
while [ $# -gt 0 ]; do
  case "$1" in
    --tag) TAG=${2:?}; shift 2 ;;
    --kernel-git) KGIT=${2:?}; shift 2 ;;
    --fetch) FETCH=1; shift ;;
    --base-ref) BASE_REF=${2:?}; shift 2 ;;
    --line) LINE=${2:?}; shift 2 ;;
    --work) WORK=${2:?}; shift 2 ;;
    --branch) BRANCH=${2:?}; shift 2 ;;
    --verify-against) VERIFY=${2:?}; shift 2 ;;
    --refresh-fuzz) REFRESH=1; shift ;;
    --commit) COMMIT=1; shift ;;
    --build) BUILD=1; COMMIT=1; shift ;;
    --kvm) KVM=1; shift ;;
    --push) PUSH=1; COMMIT=1; shift ;;
    --pkgrel) PKGREL=${2:?}; shift 2 ;;
    --jobs) JOBS=${2:?}; shift 2 ;;
    --memory) MEMORY=${2:?}; shift 2 ;;
    -h|--help) sed -n '2,46p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument $1 (see --help)" ;;
  esac
done
[ -n "${TAG}" ] || die "--tag is required"
[ -n "${KGIT}" ] || die "--kernel-git (or T2_KERNEL_GIT) is required"
case "${TAG}" in v[0-9]*.[0-9]*) ;; *) die "tag ${TAG} is not a vX.Y[-rcN] tag" ;; esac
[ "${KVM}" = 0 ] || [ "${BUILD}" = 1 ] || die "--kvm needs --build"
[ -z "${VERIFY}" ] || [ "${COMMIT}" = 0 ] || die "--verify-against is a dry run; do not combine it with --commit/--build/--push"

MM=$(sed -n 's/^v\([0-9]\{1,\}\.[0-9]\{1,\}\).*/\1/p' <<<"${TAG}")
LINE=${LINE:-${MM}}
RC=$(sed -n 's/.*-\(rc[0-9]\{1,\}\)$/\1/p' <<<"${TAG}")
STAMP=$(date -u +%Y%m%d)
WORK=${WORK:-${HOME}/Projects/t2-rc-rebase-${STAMP}}
BRANCH=${BRANCH:-feat/amd64-${MM}-${RC:-final}-${STAMP}}

# --- preflight -------------------------------------------------------------
mkdir -p "${WORK}" || die "cannot create ${WORK}"
WORK=$(cd "${WORK}" && pwd)
fstype=$(findmnt -no FSTYPE -T "${WORK}" 2>/dev/null || stat -f -c %T "${WORK}" 2>/dev/null || echo unknown)
case "${fstype}" in tmpfs|ramfs|overlay*) die "work dir ${WORK} is on ${fstype}; use a disk path under ~/Projects" ;; esac
RUN="${WORK}/run-${TAG}-$(date -u +%H%M%S)"
mkdir -p "${RUN}"
export TMPDIR="${RUN}/tmp"; mkdir -p "${TMPDIR}"
STATUS_MD="${RUN}/STATUS.md"

if [ "${FETCH}" = 1 ]; then
  log "fetching ${TAG} from ${UPSTREAM}"
  git -C "${KGIT}" fetch -q --no-tags "${UPSTREAM}" "refs/tags/${TAG}:refs/tags/${TAG}" \
    || die "fetch of ${TAG} failed (not tagged yet?)"
fi
KSHA=$(git -C "${KGIT}" rev-parse -q --verify "refs/tags/${TAG}^{commit}") \
  || die "${TAG} is not in ${KGIT} (use --fetch)"
log "kernel ${TAG} = ${KSHA}"

if [ -z "${BASE_REF}" ]; then
  BASE_REF=$(git -C "${REPO_ROOT}" for-each-ref --format='%(refname:short)' \
      "refs/remotes/origin/feat/amd64-${MM}-rc*" | sort -V | tail -n 1)
  [ -n "${BASE_REF}" ] || die "no origin/feat/amd64-${MM}-rc* branch; pass --base-ref"
fi
BASE_SHA=$(git -C "${REPO_ROOT}" rev-parse -q --verify "${BASE_REF}^{commit}") || die "bad --base-ref ${BASE_REF}"
log "packaging base ${BASE_REF} = ${BASE_SHA}"
if [ "${PUSH}" = 1 ] && git -C "${REPO_ROOT}" ls-remote --exit-code --heads origin "${BRANCH}" >/dev/null 2>&1; then
  die "origin already has ${BRANCH}; never overwrite a pushed branch (pick --branch)"
fi

PKG="${RUN}/pkg"
if [ "${COMMIT}" = 1 ]; then
  git -C "${REPO_ROOT}" worktree add -q -b "${BRANCH}" "${PKG}" "${BASE_SHA}" || die "cannot create worktree for ${BRANCH}"
else
  git -C "${REPO_ROOT}" worktree add -q --detach "${PKG}" "${BASE_SHA}" || die "cannot create worktree"
fi
PATCHES="${PKG}/patches"
SERIES="${PATCHES}/${LINE}/series"
[ -f "${SERIES}" ] || die "${BASE_REF} has no patches/${LINE}/series"
# shellcheck source=../scripts/t2-series.sh
. "${PKG}/scripts/t2-series.sh"
entries=$(t2_resolve_series "${PATCHES}" "${LINE}") || die "series ${LINE} does not resolve on ${BASE_REF}"

# --- apply -----------------------------------------------------------------
TREE="${RUN}/tree"
mkdir -p "${TREE}"
git -C "${KGIT}" archive "${KSHA}" | tar -x -C "${TREE}" || die "cannot export ${TAG}"
g() { git -C "${TREE}" -c user.name=t2-rebase -c user.email=t2-rebase@localhost "$@"; }
g init -q && g add -A && g commit -qm "${TAG}" || die "cannot snapshot the pristine tree"

n_subcommits() { local c; c=$(grep -c '^From [0-9a-f]\{40\} ' "$1"); [ "${c}" -gt 0 ] || c=1; echo "${c}"; }
upstream_commit() {   # best effort: subject of the (single) patch in TAG's history
  local subj
  subj=$(sed -n 's/^Subject: \(\[PATCH[^]]*\] \)\{0,1\}//p' "$1" | head -n 1)
  [ -n "${subj}" ] || return 0
  git -C "${KGIT}" log -1 --no-merges --format=%h --fixed-strings --grep="${subj}" "${KSHA}" 2>/dev/null || true
}

declare -a NEW_ENTRIES=() ROWS=() DROPPED=()
fail=0
while IFS= read -r f; do
  rel=${f#"${PATCHES}"/}; name=${rel##*/}; num=${name%%-*}
  out=$(cd "${TREE}" && patch -p1 -F0 --no-backup-if-mismatch <"${f}" 2>&1); r=$?
  if [ ${r} -eq 0 ]; then
    offs=$(grep -oE 'offset -?[0-9]+' <<<"${out}" | awk '{print $2}' | paste -sd, -)
    st=clean; [ -z "${offs}" ] || st=offset
    ROWS+=("| ${num} | ${rel} | ${st} | ${offs:+offsets ${offs}} |")
    NEW_ENTRIES+=("${rel}")
    g add -A && g commit -qm "${name}"
    continue
  fi
  g reset -q --hard; g clean -qfd
  if (cd "${TREE}" && patch -p1 -R -F0 --dry-run <"${f}" >/dev/null 2>&1); then
    up=$(upstream_commit "${f}")
    ROWS+=("| ${num} | ${rel} | upstreamed | reverse-applies on ${TAG}${up:+; upstream ${up}} |")
    DROPPED+=("${num}")
    continue
  fi
  if [ "${REFRESH}" = 1 ] && [ "$(n_subcommits "${f}")" = 1 ] \
     && (cd "${TREE}" && patch -p1 -F2 --no-backup-if-mismatch <"${f}" >/dev/null 2>&1); then
    port="${PATCHES}/${LINE}/${name}"
    { sed -n '1,/^diff --git /p' "${f}" | sed '$d'; g add -A >/dev/null; g diff --cached; } >"${port}.new"
    mv "${port}.new" "${port}"
    g commit -qm "${name} (refreshed)"
    ROWS+=("| ${num} | ${LINE}/${name} | refreshed | applied only with fuzz; regenerated from the applied tree, review before use |")
    NEW_ENTRIES+=("${LINE}/${name}")
    continue
  fi
  g reset -q --hard; g clean -qfd
  why=$(grep -E 'FAILED|can.t find|Reversed' <<<"${out}" | head -n 3 | paste -sd';' -)
  ROWS+=("| ${num} | ${rel} | FAIL | ${why:-patch rc=${r}} |")
  NEW_ENTRIES+=("${rel}")
  fail=1
done <<<"${entries}"

# --- write the series ------------------------------------------------------
{
  printf '# amd64 T2 patch series for Linux %s (base %s = %s).\n' "${LINE}" "${TAG}" "${KSHA:0:12}"
  sed -n '2,$p' "${SERIES}" | grep '^#'
  [ ${#DROPPED[@]} -eq 0 ] || printf '# Dropped (already upstream in %s): %s.\n' "${TAG}" "$(IFS=,; echo "${DROPPED[*]}" | sed 's/,/, /g')"
  printf '%s\n' "${NEW_ENTRIES[@]}"
} >"${SERIES}.new"
mv "${SERIES}.new" "${SERIES}"
# A refreshed shared file is now a port; drop the port files nothing lists.
for p in "${PATCHES}/${LINE}"/*.patch; do
  [ -e "${p}" ] || continue
  grep -qxF "${LINE}/${p##*/}" "${SERIES}" || git -C "${PKG}" rm -q "${p}"
done

new=$(t2_resolve_series "${PATCHES}" "${LINE}") || die "the produced series does not resolve"
listing() { local e; while IFS= read -r e; do (cd "${PATCHES}" && sha256sum "./${e#"${PATCHES}"/}"); done; }
listing <<<"${new}" >"${RUN}/series.sha256"
SERIES_SHA=$(sha256sum <"${RUN}/series.sha256" | cut -d' ' -f1)

{
  echo "# patches/${LINE} on ${TAG} ($(date -u +%FT%TZ))"
  echo
  echo "- kernel: ${TAG} = ${KSHA}"
  echo "- packaging base: ${BASE_REF} = ${BASE_SHA}"
  echo "- apply: series order, patch -p1 -F0 (as build.sh)"
  echo "- produced series: $(wc -l <"${RUN}/series.sha256" | tr -d ' ') entries (${#ROWS[@]} evaluated, ${#DROPPED[@]} dropped as upstreamed), patch_list_sha256 ${SERIES_SHA}"
  echo
  echo "| # | entry | status | detail |"
  echo "|---|---|---|---|"
  printf '%s\n' "${ROWS[@]}"
} >"${STATUS_MD}"
cat "${STATUS_MD}"

if [ -n "${VERIFY}" ]; then
  vdir="${RUN}/verify"; mkdir -p "${vdir}"
  git -C "${REPO_ROOT}" archive "${VERIFY}" patches scripts/t2-series.sh | tar -x -C "${vdir}" || die "cannot export ${VERIFY}"
  # shellcheck source=../scripts/t2-series.sh
  . "${vdir}/scripts/t2-series.sh"
  ref=$(t2_resolve_series "${vdir}/patches" "${LINE}") || die "${VERIFY} series does not resolve"
  (while IFS= read -r e; do (cd "${vdir}/patches" && sha256sum "./${e#"${vdir}"/patches/}"); done <<<"${ref}") >"${RUN}/verify.sha256"
  . "${PKG}/scripts/t2-series.sh"
  if cmp -s "${SERIES}" "${vdir}/patches/${LINE}/series" && cmp -s "${RUN}/series.sha256" "${RUN}/verify.sha256"; then
    echo "VERIFY IDENTICAL: series file and all $(wc -l <"${RUN}/verify.sha256" | tr -d ' ') entries match ${VERIFY} (patch_list_sha256 ${SERIES_SHA})" | tee -a "${STATUS_MD}"
  else
    echo "VERIFY DIFFERS from ${VERIFY}:" | tee -a "${STATUS_MD}"
    diff "${vdir}/patches/${LINE}/series" "${SERIES}" | tee -a "${STATUS_MD}"
    diff "${RUN}/verify.sha256" "${RUN}/series.sha256" | tee -a "${STATUS_MD}"
    [ "${fail}" = 0 ] || exit 1
    exit 3
  fi
fi

[ "${fail}" = 0 ] || { echo "RESULT: at least one patch needs a hand port; stopping before tests/commit/build (scratch kept in ${RUN})"; exit 1; }

# --- tests (no kernel build needed) ----------------------------------------
tests_rc=0
for t in series_lines_test patch_set_test; do
  [ -f "${PKG}/tests/${t}.sh" ] || continue
  if out=$(bash "${PKG}/tests/${t}.sh" 2>&1); then r=PASS; else r=FAIL; tests_rc=1; fi
  echo "- tests/${t}.sh: ${r} ($(tail -n 1 <<<"${out}"))" | tee -a "${STATUS_MD}"
  [ "${r}" = PASS ] || grep '^FAIL' <<<"${out}" | sed 's/^/    /' | tee -a "${STATUS_MD}"
done
if [ -f "${PKG}/tests/series_apply_test.sh" ]; then
  if out=$(KERNEL_GIT="${KGIT}" KERNEL_REF="${KSHA}" bash "${PKG}/tests/series_apply_test.sh" 2>&1); then r=PASS; else r=FAIL; tests_rc=1; fi
  echo "- tests/series_apply_test.sh on ${TAG}: ${r} ($(tail -n 1 <<<"${out}"))" | tee -a "${STATUS_MD}"
fi
[ "${tests_rc}" = 0 ] || echo "NOTE: test expectations that name the previous base (series order, dropped list) must be updated by hand" | tee -a "${STATUS_MD}"

if [ "${COMMIT}" = 0 ]; then
  echo "RESULT: dry run done; worktree ${PKG} (detached), status ${STATUS_MD}"
  exit "${tests_rc}"
fi
[ "${tests_rc}" = 0 ] || { echo "RESULT: tests fail; fix them in ${PKG} and rerun the build by hand"; exit 1; }

# --- commit ----------------------------------------------------------------
mkdir -p "${PKG}/docs"
cp "${STATUS_MD}" "${PKG}/docs/PATCHES-${LINE}-${TAG#v}-STATUS.md"
git -C "${PKG}" add -A patches docs
if git -C "${PKG}" diff --cached --quiet; then
  echo "nothing changed against ${BASE_REF}"
else
  git -C "${PKG}" commit -qm "patches/${LINE}: carry the series onto ${TAG}

Base ${TAG} = ${KSHA:0:12}; status table in docs/PATCHES-${LINE}-${TAG#v}-STATUS.md." || die "commit failed"
fi
HEAD_SHA=$(git -C "${PKG}" rev-parse HEAD)
log "branch ${BRANCH} = ${HEAD_SHA}"

# --- build -----------------------------------------------------------------
if [ "${BUILD}" = 1 ]; then
  ENGINE=""; for e in docker podman; do command -v "${e}" >/dev/null 2>&1 && ENGINE=${e} && break; done
  [ -n "${ENGINE}" ] || { echo "RESULT: no docker/podman for --build"; exit 1; }
  OUT="${RUN}/out"; BW="${RUN}/build-work"; mkdir -p "${OUT}" "${BW}"
  # A worktree's .git points outside the container mount (build.sh would
  # record t2_repo_commit=unknown); build from a self-contained clone.
  SRC="${RUN}/src"
  git clone -q --no-hardlinks -b "${BRANCH}" "${REPO_ROOT}" "${SRC}" || { echo "RESULT: cannot clone ${BRANCH} for the build"; exit 1; }
  [ "$(git -C "${SRC}" rev-parse HEAD)" = "${HEAD_SHA}" ] || { echo "RESULT: build clone is not ${HEAD_SHA}"; exit 1; }
  REQ=1; [ -n "${RC}" ] || REQ=0
  # The container sees only this mount. A --kernel-git that borrows objects
  # (objects/info/alternates, e.g. a mirror on NFS) would not clone in there,
  # so hand the build a self-contained depth-1 repo that holds just the tag.
  KSRC="${RUN}/ksrc.git"
  git init -q --bare "${KSRC}" \
    && git -C "${KSRC}" fetch -q --depth 1 --no-tags "file://$(cd "${KGIT}" && pwd)" "refs/tags/${TAG}:refs/tags/${TAG}" \
    || { echo "RESULT: cannot make a self-contained ${TAG} source repo from ${KGIT}"; exit 1; }
  [ "$(git -C "${KSRC}" rev-parse "refs/tags/${TAG}^{commit}")" = "${KSHA}" ] || { echo "RESULT: build source repo is not ${KSHA}"; exit 1; }
  log "building ${TAG} (PKGREL ${PKGREL}) in debian:forky, -j${JOBS}, ${MEMORY}"
  # Rootless podman without the cpu cgroup controller delegated refuses --cpus
  # (crun: controller `cpu` is not available). build.sh uses every CPU anyway.
  LIMITS=(-m "${MEMORY}")
  if [ "${ENGINE}" = docker ] || [ "$(id -u)" = 0 ] \
     || grep -qw cpu "/sys/fs/cgroup/user.slice/user-$(id -u).slice/user@$(id -u).service/cgroup.controllers" 2>/dev/null; then
    LIMITS+=(--cpus "${JOBS}")
  else
    log "cpu cgroup controller not delegated to ${ENGINE}: no --cpus limit (memory limit ${MEMORY} stays)"
  fi
  "${ENGINE}" run --rm --name "t2-rebase-$$" "${LIMITS[@]}" \
    -v "${SRC}":/repo:ro -v "${BW}":/work -v "${OUT}":/artifacts -v "${KSRC}":/src:ro \
    -e KERNEL_VERSION="${TAG#v}" -e KERNEL_REF="${TAG}" -e PKGREL="${PKGREL}" -e CONFIG=ubuntu \
    -e REQUIRE_PRERELEASE="${REQ}" -e KERNEL_REPOSITORY=file:///src \
    -e T2_WORKING_PATH=/work -e T2_ARTIFACTS_DIR=/artifacts -e TMPDIR=/work/tmp \
    docker.io/library/debian:forky bash -c '
      set -eu; mkdir -p /work/tmp; trap "chown -R '"$(id -u):$(id -g)"' /work /artifacts" EXIT
      apt-get update -qq && apt-get install -y -qq git lsb-release >/dev/null
      git config --global --add safe.directory "*"
      cd /repo && ./build.sh
      cp /work/linux-kernel/vmlinux /work/linux-kernel/System.map /work/linux-kernel/Module.symvers /artifacts/
      cd /artifacts && sha256sum ./*.deb > SHA256SUMS' >"${RUN}/build.log" 2>&1 \
    || { echo "RESULT: build failed, see ${RUN}/build.log"; tail -n 30 "${RUN}/build.log"; exit 1; }
  grep -E '^(kernel_release|source_commit|t2_repo_commit|patch_series|patch_list_sha256)=' "${OUT}"/PROVENANCE-* | tee -a "${STATUS_MD}"
  grep -qx "source_commit=${KSHA}" "${OUT}"/PROVENANCE-* || { echo "RESULT: PROVENANCE source_commit is not ${KSHA}"; exit 1; }
  grep -qx "patch_list_sha256=${SERIES_SHA}" "${OUT}"/PROVENANCE-* || { echo "RESULT: built series differs from the produced series"; exit 1; }
  grep -qx "t2_repo_commit=${HEAD_SHA}" "${OUT}"/PROVENANCE-* || { echo "RESULT: PROVENANCE t2_repo_commit is not ${HEAD_SHA}"; exit 1; }
  echo "- vmlinux build id: $(readelf -n "${OUT}/vmlinux" | sed -n 's/.*Build ID: //p')" | tee -a "${STATUS_MD}"
  if [ "${KVM}" = 1 ]; then
    if bash "${TOOL_DIR}/t2-kvm-gate.sh" "${OUT}" "${RUN}/kvm" "$(sed -n 's/^kernel_release=//p' "${OUT}"/PROVENANCE-*)" >"${RUN}/kvm-gate.out" 2>&1; then r=PASS; else r=FAIL; fi
    grep -E 'GATE-VERDICT' "${RUN}/kvm-gate.out" | tee -a "${STATUS_MD}"
    [ "${r}" = PASS ] || { echo "RESULT: KVM gate failed, see ${RUN}/kvm-gate.out"; exit 1; }
  fi
fi

# --- push ------------------------------------------------------------------
if [ "${PUSH}" = 1 ]; then
  git -C "${PKG}" push -q origin "refs/heads/${BRANCH}:refs/heads/${BRANCH}" || { echo "RESULT: push failed"; exit 1; }
  echo "pushed ${BRANCH} = ${HEAD_SHA}" | tee -a "${STATUS_MD}"
fi
echo "RESULT: done; status ${STATUS_MD}"
