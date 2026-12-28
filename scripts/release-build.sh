#!/bin/bash
#
# release-build.sh -- drive the clean RELEASE build of the exact kernel
# release 7.3.0-rc6-t2-ncz on a Linux build host (selected host: HYDRA).
#
# This is the release counterpart of scripts/anfe-wunner-test-build.sh and is
# deliberately minimal: it reuses the proven container-wrapper safety model
# (clean reviewed SHA only, non-blocking single-build lock, no-tmpfs work root,
# fresh owned scratch, read-only kernel source, owned ".partial" publish with a
# parent lock and atomic rename) and the generic helpers in
# scripts/anfe-wunner-lib.sh, and adds only the release content: the full,
# unchanged 21-patch series with the plain 9010 ANFE revert (9012 included), no
# SKIP_PATCHES, no 9013, no test mode, the release name 7.3.0-rc6-t2-ncz, and a
# separate Debian package revision.
#
# Runs ON THE LINUX HOST: uses podman, installs nothing on the host, writes no
# scratch under /tmp.  The full compile is deliberately deferred:
# prepare/review/commit/push first (the orchestrator owns git), then run this
# script.  See docs/AMD64-RELEASE-NCZ-BUILD.md for the complete runbook.
#
# Usage:
#   scripts/release-build.sh [REPO_DIR] [LINUX_GIT_DIR] [WORK_ROOT]
#
# Defaults (build host):
#   REPO_DIR      $HOME/Projects/amd64-kernel-t2-release-ncz-20261008/amd64-kernel-t2
#   LINUX_GIT_DIR $HOME/.cache/kernelwatch-impact/repos/linux.git  (read-only native cache)
#   WORK_ROOT     $HOME/Projects/amd64-kernel-t2-release-ncz-20261008/work
#
# Required env:
#   T2_EXPECT_SHA       reviewed/pushed packaging commit to build (40-hex)
# Optional env:
#   T2_BUILD_IMAGE      container base image (default docker.io/library/debian:forky)
#   T2_FORKY_SNAPSHOT   snapshot.debian.org timestamp (must be 20261007T202437Z)
#   T2_PUBLISH_DEST     staging dir; unset => do not publish
#   T2_KVER             expected release (must be 7.3.0-rc6-t2-ncz)
#   T2_PKGREL           Debian package revision (default 6; never in T2_KVER)
#   T2_JOBS             podman --cpus and make -j (default 16; host has ~23 GiB)
#   T2_MEMORY           podman --memory/--memory-swap (default 23g; "" disables)
#
set -eu -o pipefail

REPO_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="${REPO_SELF}/anfe-wunner-lib.sh"
RELLIB="${REPO_SELF}/release-lib.sh"
# shellcheck source=anfe-wunner-lib.sh
# shellcheck disable=SC1091  # resolved at runtime
. "${LIB}"
# shellcheck source=release-lib.sh
# shellcheck disable=SC1091  # resolved at runtime
. "${RELLIB}"

REPO_DIR="${1:-$HOME/Projects/amd64-kernel-t2-release-ncz-20261008/amd64-kernel-t2}"
LINUX_GIT_DIR="${2:-$HOME/.cache/kernelwatch-impact/repos/linux.git}"
WORK_ROOT="${3:-$HOME/Projects/amd64-kernel-t2-release-ncz-20261008/work}"
T2_BUILD_IMAGE="${T2_BUILD_IMAGE:-docker.io/library/debian:forky}"
T2_FORKY_SNAPSHOT="${T2_FORKY_SNAPSHOT:-20261007T202437Z}"
T2_KVER="${T2_KVER:-7.3.0-rc6-t2-ncz}"
T2_PKGREL="${T2_PKGREL:-6}"
T2_JOBS="${T2_JOBS:-16}"
T2_MEMORY="${T2_MEMORY:-23g}"
T2_EXPECT_SHA="${T2_EXPECT_SHA:-}"
T2_LOCALVERSION='-t2-ncz'

RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)-$$"

die() { echo "ERROR: $*" >&2; exit 1; }

# --- release route is not the test route -----------------------------------
[ "${T2_ANFE_WUNNER_TEST:-0}" = 0 ] \
  || die "this is the release wrapper; T2_ANFE_WUNNER_TEST must be unset/0"
[ -z "${SKIP_PATCHES:-}" ] \
  || die "this is the release wrapper; SKIP_PATCHES must be empty (full series applies)"
[ "${T2_FORKY_SNAPSHOT}" = "${RELEASE_FORKY_SNAPSHOT}" ] \
  || die "release route is pinned to Forky snapshot ${RELEASE_FORKY_SNAPSHOT}, got ${T2_FORKY_SNAPSHOT}"
[ "${T2_KVER}" = "${RELEASE_KVER}" ] \
  || die "release route builds exactly ${RELEASE_KVER}, got ${T2_KVER}"
case "${T2_PKGREL}" in
  ''|*[!0-9]*) die "T2_PKGREL must be a non-empty integer (got '${T2_PKGREL}')" ;;
esac

# --- preconditions ---------------------------------------------------------
[ -n "${T2_EXPECT_SHA}" ] || die "set T2_EXPECT_SHA to the reviewed/pushed packaging commit"
for d in "$REPO_DIR" "$LINUX_GIT_DIR"; do
  [ -e "$d" ] || die "missing $d"
done
[ -f "$REPO_DIR/scripts/release-container-entry.sh" ] || die "$REPO_DIR is not the amd64-kernel-t2 release repo"
[ -f "$REPO_DIR/patches/${RELEASE_PATCH_9010}" ] || die "missing 9010 patch"
[ -f "$REPO_DIR/patches/${RELEASE_PATCH_9012}" ] || die "missing 9012 patch"
[ -f "$REPO_DIR/${RELEASE_SHIPPING_CONFIG_REL}" ] || die "missing release shipping reference ${RELEASE_SHIPPING_CONFIG_REL}"
[ ! -e "$REPO_DIR/patches/9013-PCI-AER-Skip-error-recovery-on-false-alarms.patch" ] \
  || die "9013 is present in patches/; the false-alarm guard must stay test-only"

# Clean reviewed/pushed SHA only: no tracked, no untracked changes.
anfe_require_clean_repo "$REPO_DIR" || die "$REPO_DIR is not clean (tracked or untracked changes present)"
REPO_SHA=$(git -C "$REPO_DIR" rev-parse HEAD)
[ "$REPO_SHA" = "$T2_EXPECT_SHA" ] || die "HEAD $REPO_SHA != T2_EXPECT_SHA $T2_EXPECT_SHA"

KERNEL_SHA=$(git -C "$LINUX_GIT_DIR" rev-parse "${RELEASE_KERNEL_REF}^{commit}")
[ "$KERNEL_SHA" = "$RELEASE_KERNEL_SHA" ] \
  || die "${RELEASE_KERNEL_REF} is $KERNEL_SHA, expected $RELEASE_KERNEL_SHA"
P9010_SHA=$(sha256sum "$REPO_DIR/patches/${RELEASE_PATCH_9010}" | cut -d' ' -f1)
P9012_SHA=$(sha256sum "$REPO_DIR/patches/${RELEASE_PATCH_9012}" | cut -d' ' -f1)
[ "$P9010_SHA" = "$RELEASE_PATCH_9010_SHA256" ] || die "9010 sha256 $P9010_SHA != pinned $RELEASE_PATCH_9010_SHA256"
[ "$P9012_SHA" = "$RELEASE_PATCH_9012_SHA256" ] || die "9012 sha256 $P9012_SHA != pinned $RELEASE_PATCH_9012_SHA256"
REF_SHA=$(sha256sum "$REPO_DIR/${RELEASE_SHIPPING_CONFIG_REL}" | cut -d' ' -f1)
[ "$REF_SHA" = "$RELEASE_SHIPPING_CONFIG_SHA256" ] \
  || die "release shipping reference sha256 $REF_SHA != pinned $RELEASE_SHIPPING_CONFIG_SHA256"

# Work root must exist and not be tmpfs; never stage onto tmpfs.
mkdir -p "$WORK_ROOT"
if ! anfe_check_work_fs "$WORK_ROOT"; then
  die "WORK_ROOT $WORK_ROOT is not on a suitable filesystem (tmpfs/ramfs refused)"
fi

# One heavy compile at a time.
anfe_acquire_lock "$WORK_ROOT/.ncz-release.lock" \
  || die "another release build holds $WORK_ROOT/.ncz-release.lock"

# Fresh, owned scratch -- never delete or reuse an existing directory.
WORK="$WORK_ROOT/ncz-release-$RUN_ID"
anfe_make_owned_scratch "$WORK" "$RUN_ID" \
  || die "scratch $WORK already exists or cannot be created; refusing"
mkdir -p "$WORK/kernel-work" "$WORK/artifacts"

RC="$WORK/repo"
git clone -q --no-hardlinks "$REPO_DIR" "$RC"
git -C "$RC" checkout -q "$REPO_SHA"
[ "$(git -C "$RC" rev-parse HEAD)" = "$REPO_SHA" ] || die "clone is not at $REPO_SHA"

ART="$WORK/artifacts"
PROV="$ART/PROVENANCE-${T2_KVER}"
CFG="$ART/kernel_config_${T2_KVER}"
CODE="$ART/RELEASE-CODE-${T2_KVER}.txt"

cat <<INFO
== ncz clean RELEASE build ==
release          : $T2_KVER
package revision : $T2_PKGREL (Debian field; not in the release name)
image            : $T2_BUILD_IMAGE
apt snapshot     : $T2_FORKY_SNAPSHOT
kernel ref       : $RELEASE_KERNEL_REF = $KERNEL_SHA
packaging commit : $REPO_SHA
9010 patch sha256: $P9010_SHA
9012 patch sha256: $P9012_SHA
series           : full 21-patch series, no SKIP_PATCHES, no 9013
jobs / memory    : $T2_JOBS / ${T2_MEMORY:-unlimited}
scratch          : $WORK
artifacts        : $ART
publish dest     : ${T2_PUBLISH_DEST:-<none>}
INFO

memargs=()
if [ -n "$T2_MEMORY" ]; then memargs=(--memory "$T2_MEMORY" --memory-swap "$T2_MEMORY"); fi

set +e
nice -n 19 podman run --rm \
  -v "$RC":/repo -w /repo \
  -v "$LINUX_GIT_DIR":/src:ro \
  -v "$WORK/kernel-work":/work \
  -v "$ART":/artifacts \
  --cpus "$T2_JOBS" "${memargs[@]+"${memargs[@]}"}" \
  -e T2_FORKY_SNAPSHOT="$T2_FORKY_SNAPSHOT" \
  -e KERNEL_VERSION=7.3-rc6 \
  -e KERNEL_REF="$RELEASE_KERNEL_REF" \
  -e KERNEL_REPOSITORY=file:///src \
  -e PKGREL="$T2_PKGREL" \
  -e T2_FLAVOUR=ncz \
  -e T2_LOCALVERSION="$T2_LOCALVERSION" \
  -e REQUIRE_PRERELEASE=1 \
  -e T2_KVER="$T2_KVER" \
  -e T2_JOBS="$T2_JOBS" \
  -e T2_WORKING_PATH=/work \
  -e T2_ARTIFACTS_DIR=/artifacts \
  "$T2_BUILD_IMAGE" /bin/bash /repo/scripts/release-container-entry.sh
rc=$?
set -e
echo "== container exit $rc =="

# --- verify (even on failure, so partial results stay diagnosable) ---------
fail=0
if ! release_verify_provenance "$PROV" "$T2_KVER" "$KERNEL_SHA" "$REPO_SHA" "$P9010_SHA" "$P9012_SHA"; then
  echo "ERROR: RELEASE PROVENANCE failed exact-whole-line validation" >&2
  fail=1
fi
if ! release_verify_code_blobs "$CODE" "$RELEASE_AER_BLOB_PREFIX" "$RELEASE_PCIH_BLOB_PREFIX"; then
  echo "ERROR: applied AER code hashes are not the 9010 post-image (aer.c ${RELEASE_AER_BLOB_PREFIX}…, pci.h ${RELEASE_PCIH_BLOB_PREFIX}…)" >&2
  fail=1
fi
if ! release_verify_static "$ART" "$CODE" "$T2_KVER"; then
  echo "ERROR: static build proofs missing or their recorded sha256 do not match the files" >&2
  fail=1
fi
if [ -f "$CFG" ]; then
  if ! release_verify_config "$CFG" "$RC/${RELEASE_SHIPPING_CONFIG_REL}" "$RC/reference/shipping/allowed-deltas" "$RC" >"$ART/config-gate.out" 2>&1; then
    echo "ERROR: release config gate failed (see $ART/config-gate.out)" >&2
    fail=1
  fi
  # The gate ignores build-host toolchain symbols; the release route additionally
  # requires the built .config to be byte-identical to the bound shipping
  # reference (the Forky fixture, sha256 pinned), not merely gate-equivalent.
  if ! release_verify_config_bytes "$CFG" "$RC/${RELEASE_SHIPPING_CONFIG_REL}" "$RELEASE_SHIPPING_CONFIG_SHA256"; then
    echo "ERROR: built .config is not byte-identical to ${RELEASE_SHIPPING_CONFIG_REL} (bound sha256 ${RELEASE_SHIPPING_CONFIG_SHA256})" >&2
    fail=1
  fi
else
  echo "ERROR: built config $CFG is missing" >&2
  fail=1
fi
[ "$rc" = 0 ] || fail=1

# --- publish (.partial then atomic rename; never overwrite) ----------------
if [ "$fail" = 0 ] && [ -n "${T2_PUBLISH_DEST:-}" ]; then
  FINAL="$T2_PUBLISH_DEST/$T2_KVER"
  PARTIAL="$T2_PUBLISH_DEST/.$T2_KVER.partial-$RUN_ID"
  [ ! -e "$FINAL" ] || die "refusing to overwrite existing $FINAL"
  [ ! -e "$PARTIAL" ] || die "partial $PARTIAL already exists"
  mkdir -p "$PARTIAL"
  cp "$ART"/*.deb "$CFG" "$PROV" "$CODE" "$PARTIAL/"
  for f in toolchain-probe.txt config-gate.out; do
    [ -f "$ART/$f" ] && cp "$ART/$f" "$PARTIAL/"
  done
  cp -r "$ART/static" "$PARTIAL/static"
  (
    cd "$PARTIAL"
    sha256sum ./*.deb ./kernel_config_* ./PROVENANCE-* ./RELEASE-CODE-* ./static/* \
      ./toolchain-probe.txt ./config-gate.out 2>/dev/null >SHA256SUMS
    sha256sum -c --quiet --strict SHA256SUMS
  ) || fail=1
  {
    echo "kver=$T2_KVER"
    echo "package_revision=$T2_PKGREL"
    echo "run_id=$RUN_ID"
    echo "kernel_ref=$RELEASE_KERNEL_REF"
    echo "kernel_source_sha=$KERNEL_SHA"
    echo "packaging_sha=$REPO_SHA"
    echo "patch_9010_sha256=$P9010_SHA"
    echo "patch_9012_sha256=$P9012_SHA"
    echo "aer_blob_prefix=$RELEASE_AER_BLOB_PREFIX"
    echo "pcih_blob_prefix=$RELEASE_PCIH_BLOB_PREFIX"
    echo "config_sha256=$(sha256sum "$CFG" | cut -d' ' -f1)"
    echo "config_reference_sha256=$REF_SHA"
    echo "config_byte_identical=yes"
    echo "snapshot=$T2_FORKY_SNAPSHOT"
  } >"$PARTIAL/PUBLISH-RECEIPT"
  [ "$fail" = 0 ] || die "artifact verification failed before publish"
  if ! anfe_publish "$PARTIAL" "$FINAL" "$T2_PUBLISH_DEST" "$RUN_ID"; then
    die "publish failed (existing final, contended publish lock, or bad SHA256SUMS); $PARTIAL left in place"
  fi
  echo "published $FINAL"
fi

[ "$fail" = 0 ] || { echo "BUILD/VERIFY FAILED; scratch kept at $WORK" >&2; exit 1; }
echo "OK: verified release build ${T2_KVER}; scratch at $WORK (remove when done)"
