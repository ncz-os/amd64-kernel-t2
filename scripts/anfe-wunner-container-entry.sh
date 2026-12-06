#!/bin/bash
#
# anfe-wunner-container-entry.sh -- in-container entry point for the
# T2_ANFE_WUNNER_TEST build (docs/ANFE-WUNNER-TEST-BUILD.md).
#
# Run this INSIDE a stock Debian forky image.  It:
#   1. pins apt to the frozen snapshot T2_FORKY_SNAPSHOT,
#   2. runs apt from a TMPDIR on the mounted /work, never the container rootfs,
#   3. proves the dependency install would remove 0 packages and records the
#      pinned candidate versions and InRelease file IDs to /artifacts,
#   4. execs build.sh.
#
# The wrapper bind-mounts a host project directory at /work (build.sh's
# work tree) and another at /artifacts (outputs), so nothing depends on the
# --rm container rootfs.
#
#   T2_FORKY_SNAPSHOT  snapshot.debian.org timestamp (default 20261007T202437Z)
#   T2_WORKING_PATH    build.sh work dir        (default /work)
#   T2_ARTIFACTS_DIR   build.sh artifact dir    (default /artifacts)
#   T2_JOBS            parallel make jobs passed through to build.sh
#
set -eu -o pipefail

SNAP="${T2_FORKY_SNAPSHOT:-20261007T202437Z}"
WORK="${T2_WORKING_PATH:-/work}"
ART="${T2_ARTIFACTS_DIR:-/artifacts}"

[ -d "$WORK" ] || { echo "ERROR: work dir $WORK is not mounted" >&2; exit 1; }
[ -d "$ART" ] || { echo "ERROR: artifact dir $ART is not mounted" >&2; exit 1; }
mkdir -p "$WORK/tmp"
export TMPDIR="$WORK/tmp"
export T2_WORKING_PATH="$WORK"
export T2_ARTIFACTS_DIR="$ART"

KEYRING=
for k in /usr/share/keyrings/debian-archive-keyring.pgp \
         /usr/share/keyrings/debian-archive-keyring.gpg; do
  [ -f "$k" ] && KEYRING=$k && break
done
[ -n "$KEYRING" ] || { echo "ERROR: no Debian archive keyring found" >&2; exit 1; }

echo "anfe-wunner entry: Debian forky, apt pinned to snapshot ${SNAP}, keyring ${KEYRING}" >&2

cat >/etc/apt/sources.list.d/debian.sources <<EOF
Types: deb
URIs: http://snapshot.debian.org/archive/debian/${SNAP}
Suites: forky
Components: main
Signed-By: ${KEYRING}

Types: deb
URIs: http://snapshot.debian.org/archive/debian-security/${SNAP}
Suites: forky-security
Components: main
Signed-By: ${KEYRING}
EOF

# snapshot.debian.org serves Release files with their original Valid-Until
# dates, which are in the past; tell apt not to reject them (signature checks
# are unchanged).
echo 'Acquire::Check-Valid-Until "false";' >/etc/apt/apt.conf.d/99-anfe-wunner-snapshot

# The dependency set must match build.sh's install lists.
DEPS="lsb-release build-essential fakeroot libncurses-dev bison flex \
libssl-dev libelf-dev openssl dkms libudev-dev libpci-dev libiberty-dev \
autoconf wget xz-utils git libcap-dev bc rsync cpio debhelper kernel-wedge \
curl gawk dwarves zstd python3 libdw-dev"

echo "anfe-wunner entry: apt-get update (pinned)" >&2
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
  echo "# anfe-wunner toolchain probe (apt simulation; nothing installed yet)"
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

echo "anfe-wunner entry: apt simulation clean (${inst} install, ${remv} remove); starting build" >&2
cd /repo
exec ./build.sh
