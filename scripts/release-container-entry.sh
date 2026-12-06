#!/bin/bash
#
# release-container-entry.sh -- in-container entry point for the clean RELEASE
# build of 7.3.0-rc6-t2-ncz (see docs/AMD64-RELEASE-NCZ-BUILD.md).
#
# Run this INSIDE a stock Debian forky image.  It is the release adaptation of
# scripts/anfe-wunner-container-entry.sh and keeps that proven sequence:
#   1. pins apt to the fixed frozen snapshot (only 20261007T202437Z is allowed),
#   2. runs apt from a TMPDIR on the mounted /work, never the container rootfs,
#   3. proves the dependency install would remove 0 packages and records the
#      pinned candidate versions and InRelease file IDs to /artifacts,
#   4. execs the UNCHANGED build.sh in its default release mode: the full
#      21-patch series (9010 and 9012 included), no SKIP_PATCHES, no test
#      patches, T2_ANFE_WUNNER_TEST=0,
#   5. preserves the static build proofs (vmlinux/System.map/Module.symvers/
#      kernel.release) and records the APPLIED AER code hashes (git blob of
#      drivers/pci/pcie/aer.c and drivers/pci/pci.h) to RELEASE-CODE-<kver>.txt
#      so the host wrapper can verify KVER, static proofs and the 9010 revert
#      by content, not by claim.
#
#   T2_FORKY_SNAPSHOT  snapshot.debian.org timestamp (must be 20261007T202437Z)
#   T2_WORKING_PATH    build.sh work dir        (default /work)
#   T2_ARTIFACTS_DIR   build.sh artifact dir    (default /artifacts)
#   T2_JOBS            parallel make jobs passed through to build.sh
#   T2_KVER            expected release         (default 7.3.0-rc6-t2-ncz)
#   PKGREL             Debian package revision  (separate from T2_KVER)
#
set -eu -o pipefail

SNAP="${T2_FORKY_SNAPSHOT:-20261007T202437Z}"
if [ "${SNAP}" != "20261007T202437Z" ]; then
  echo "ERROR: release route is pinned to the Forky snapshot 20261007T202437Z, got ${SNAP}" >&2
  exit 1
fi
WORK="${T2_WORKING_PATH:-/work}"
ART="${T2_ARTIFACTS_DIR:-/artifacts}"
T2_KVER="${T2_KVER:-7.3.0-rc6-t2-ncz}"
: "${PKGREL:?PKGREL (Debian package revision) must be set}"

[ -d "$WORK" ] || { echo "ERROR: work dir $WORK is not mounted" >&2; exit 1; }
[ -d "$ART" ] || { echo "ERROR: artifact dir $ART is not mounted" >&2; exit 1; }
mkdir -p "$WORK/tmp"
export TMPDIR="$WORK/tmp"
export T2_WORKING_PATH="$WORK"
export T2_ARTIFACTS_DIR="$ART"

# The release route is the default build route: never the test route, never a
# skipped patch, never the config-gate bypass.  Fail loudly if the caller left
# any of them set.
if [ "${T2_ANFE_WUNNER_TEST:-0}" != 0 ]; then
  echo "ERROR: release route forbids T2_ANFE_WUNNER_TEST (got '${T2_ANFE_WUNNER_TEST}')" >&2
  exit 1
fi
if [ -n "${SKIP_PATCHES:-}" ]; then
  echo "ERROR: release route forbids SKIP_PATCHES (got '${SKIP_PATCHES}'); the full series must apply" >&2
  exit 1
fi
if [ "${T2_CONFIG_GATE:-}" = skip ]; then
  echo "ERROR: release route forbids T2_CONFIG_GATE=skip; the shipping-config gate must run" >&2
  exit 1
fi
export T2_ANFE_WUNNER_TEST=0
unset SKIP_PATCHES || true

KEYRING=
for k in /usr/share/keyrings/debian-archive-keyring.pgp \
         /usr/share/keyrings/debian-archive-keyring.gpg; do
  [ -f "$k" ] && KEYRING=$k && break
done
[ -n "$KEYRING" ] || { echo "ERROR: no Debian archive keyring found" >&2; exit 1; }

echo "release entry: Debian forky, apt pinned to snapshot ${SNAP}, keyring ${KEYRING}" >&2

# Only the single pinned forky snapshot suite is allowed.  The operator rules
# prohibit forky-updates/forky-security (and any other suite); do not add a
# debian-security stanza or a *-updates suite here.
cat >/etc/apt/sources.list.d/debian.sources <<EOF
Types: deb
URIs: http://snapshot.debian.org/archive/debian/${SNAP}
Suites: forky
Components: main
Signed-By: ${KEYRING}
EOF

# snapshot.debian.org serves Release files with their original Valid-Until
# dates, which are in the past; tell apt not to reject them (signature checks
# are unchanged).
echo 'Acquire::Check-Valid-Until "false";' >/etc/apt/apt.conf.d/99-ncz-release-snapshot

# The dependency set must match build.sh's install lists.
DEPS="lsb-release build-essential fakeroot libncurses-dev bison flex \
libssl-dev libelf-dev openssl dkms libudev-dev libpci-dev libiberty-dev \
autoconf wget xz-utils git libcap-dev bc rsync cpio debhelper kernel-wedge \
curl gawk dwarves zstd python3 libdw-dev"

echo "release entry: apt-get update (pinned)" >&2
apt-get update -qq

# shellcheck disable=SC2086  # DEPS is an intentional word-split package list
sim=$(apt-get install -s -y ${DEPS} 2>&1) || {
  printf '%s\n' "$sim" >&2
  echo "ERROR: apt dependency simulation failed" >&2
  exit 1
}
remv=$(printf '%s\n' "$sim" | grep -c '^Remv' || true)
inst=$(printf '%s\n' "$sim" | grep -c '^Inst' || true)
if [ "${remv}" -ne 0 ]; then
  echo "ERROR: dependency simulation would REMOVE ${remv} package(s); refusing" >&2
  printf '%s\n' "$sim" | grep '^Remv' >&2
  exit 1
fi

{
  echo "# ncz release toolchain probe (apt simulation; nothing installed yet)"
  echo "snapshot=${SNAP}"
  echo "keyring=${KEYRING}"
  echo "apt_simulation_installs=${inst}"
  echo "apt_simulation_removals=${remv}"
  echo
  echo "## pinned candidate versions (compiler + toolchain)"
  for p in gcc gcc-16 binutils make dpkg libc6-dev libssl-dev python3; do
    echo "--- ${p}"
    apt-cache policy "${p}" 2>/dev/null | sed -n '1,3p'
  done
  echo
  echo "## pinned InRelease file IDs after apt-get update"
  for f in /var/lib/apt/lists/*InRelease*; do
    [ -e "$f" ] && sha256sum "$f"
  done
} >"${ART}/toolchain-probe.txt"
cat "${ART}/toolchain-probe.txt" >&2

echo "release entry: apt simulation clean (${inst} install, ${remv} remove); starting build" >&2
cd /repo

set +e
./build.sh
rc=$?
set -e
if [ "$rc" -ne 0 ]; then
  echo "ERROR: build.sh exited ${rc}; no static proofs recorded" >&2
  exit "$rc"
fi

# --- post-build: exact identity + static proofs + applied AER code hashes ---
KROOT="${T2_WORKING_PATH:-/work}/linux-kernel"
[ -f "${KROOT}/include/config/kernel.release" ] \
  || { echo "ERROR: ${KROOT}/include/config/kernel.release missing after build" >&2; exit 1; }
built=$(cat "${KROOT}/include/config/kernel.release")
[ "${built}" = "${T2_KVER}" ] \
  || { echo "ERROR: built kernel release '${built}' != expected '${T2_KVER}'" >&2; exit 1; }

mkdir -p "${ART}/static"
for f in vmlinux System.map Module.symvers; do
  [ -s "${KROOT}/${f}" ] \
    || { echo "ERROR: static proof missing after build: ${f}" >&2; exit 1; }
  cp -v "${KROOT}/${f}" "${ART}/static/${f}"
done
cp -v "${KROOT}/include/config/kernel.release" "${ART}/static/kernel.release"

# The 9010 revert must be the applied AER content: no ANFE handling left, and
# nothing from the test-only false-alarm route.
if grep -q 'PCI_ERR_COR_ADV_NFAT' "${KROOT}/drivers/pci/pcie/aer.c"; then
  echo "ERROR: aer.c still mentions PCI_ERR_COR_ADV_NFAT; 9010 (ANFE revert) is not applied" >&2
  exit 1
fi
if grep -qF 'err = regs->cor_status & ~regs->cor_mask;' "${KROOT}/drivers/pci/pcie/aer.c"; then
  echo "ERROR: aer.c carries the Wunner false-alarm guard; test route must not run" >&2
  exit 1
fi
if grep -q 'anfe_' "${KROOT}/drivers/pci/pci.h"; then
  echo "ERROR: pci.h still has anfe_ fields; 9010 (ANFE revert) is not applied" >&2
  exit 1
fi

aer_blob=$(git -c safe.directory="${KROOT}" -C "${KROOT}" hash-object drivers/pci/pcie/aer.c 2>/dev/null || echo unknown)
pcih_blob=$(git -c safe.directory="${KROOT}" -C "${KROOT}" hash-object drivers/pci/pci.h 2>/dev/null || echo unknown)
[ "${aer_blob}" != unknown ] && [ "${pcih_blob}" != unknown ] \
  || { echo "ERROR: could not hash the applied AER sources" >&2; exit 1; }

{
  echo "kernel_release=${built}"
  echo "aer_blob=${aer_blob}"
  echo "pcih_blob=${pcih_blob}"
  for f in vmlinux System.map Module.symvers; do
    echo "static_${f}_sha256=$(sha256sum "${ART}/static/${f}" | cut -d' ' -f1)"
  done
} >"${ART}/RELEASE-CODE-${built}.txt"
cat "${ART}/RELEASE-CODE-${built}.txt" >&2

echo "release entry: OK: ${built}; static proofs and applied AER code hashes recorded"
