#!/bin/bash
#
# Tests for the clean RELEASE route (scripts/release-lib.sh,
# scripts/release-build.sh, scripts/release-container-entry.sh) with SYNTHETIC
# artifacts: no kernel tree, no container and no compile.
#
# Covers the release identity checks the wrapper relies on:
#   * kernel.release exact identity;
#   * PROVENANCE exact-whole-line validation (release name, test route OFF,
#     pinned source/packaging commits, skipped_patches=<none>, applied aer.c
#     code hash present, 9010 and 9012 in the applied patch set with pinned
#     hashes);
#   * applied AER code blobs equal the 9010 post-image prefixes;
#   * static proofs bound to the recorded sha256;
#   * the release shipping reference is the pinned, byte-identical Forky config
#     and is the newest under sort -V;
# plus static assertions that the wrapper/entry keep the release route minimal:
# full series, no SKIP_PATCHES, never 9013, T2_ANFE_WUNNER_TEST=0, fixed
# snapshot, zero apt removals, mem/jobs caps.
#
# Scratch uses T2_TEST_WORKDIR or ${TMPDIR:-/var/tmp}; /tmp, /dev/shm and /run
# are never used.
#
# Run:  bash tests/release_wrapper_test.sh

# shellcheck disable=SC2016,SC2012  # literal ${...} greps against script text; sorted config listing
set -u -o pipefail

for t in sha256sum sort; do
  command -v "$t" >/dev/null 2>&1 || { echo "SKIP: $t not available"; exit 77; }
done

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LIB="${REPO_ROOT}/scripts/anfe-wunner-lib.sh"
RELLIB="${REPO_ROOT}/scripts/release-lib.sh"
WRAP="${REPO_ROOT}/scripts/release-build.sh"
ENTRY="${REPO_ROOT}/scripts/release-container-entry.sh"
WORKROOT="${T2_TEST_WORKDIR:-${TMPDIR:-/var/tmp}}"
mkdir -p "${WORKROOT}"
WORK=$(mktemp -d "${WORKROOT}/ncz-release-test.XXXXXX") || exit 1
trap 'rm -rf "${WORK}"' EXIT

# shellcheck source=../scripts/anfe-wunner-lib.sh
# shellcheck disable=SC1091  # resolved at runtime
. "${LIB}"
# shellcheck source=../scripts/release-lib.sh
# shellcheck disable=SC1091  # resolved at runtime
. "${RELLIB}"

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

KVER="${RELEASE_KVER}"
KSHA="${RELEASE_KERNEL_SHA}"
PSHA='0123456789abcdef0123456789abcdef01234567'
AERSHA='a1b2c3d4e5f60718293a4b5c6d7e8f9012345678abcdef0123456789abcdef01'
P9010="${RELEASE_PATCH_9010_SHA256}"
P9012="${RELEASE_PATCH_9012_SHA256}"

echo "# kernel.release exact identity"
printf '%s\n' "${KVER}" >"${WORK}/kernel.release"
check "exact kernel.release accepted" "0" "$(rc release_verify_kernel_release "${WORK}/kernel.release" "${KVER}")"
printf '%s\n' '7.3.0-rc6-4-t2-edge-aer9010' >"${WORK}/kernel.release.bad"
check "wrong kernel.release rejected" "1" "$(rc release_verify_kernel_release "${WORK}/kernel.release.bad" "${KVER}")"
check "missing kernel.release is inconclusive (2)" "2" "$(rc release_verify_kernel_release "${WORK}/nope" "${KVER}")"

echo "# PROVENANCE release identity (exact whole line)"
good_prov() {
  cat >"${WORK}/PROVENANCE" <<EOF
kernel_release=${KVER}
kernel_ref=v7.3-rc6
kernel_repository=file:///src
source_commit=${KSHA}
t2_repo_commit=${PSHA}
skipped_patches=<none>
anfe_wunner_test=0
applied_sha256:
  drivers/acpi/x86/apple.c=1111111111111111111111111111111111111111111111111111111111111111
  sound/hda/controllers/intel.c=2222222222222222222222222222222222222222222222222222222222222222
  drivers/pci/pcie/aer.c=${AERSHA}
patches:
${P9010}  ./9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch
${P9012}  ./9012-nouveau-check-gsp-rm-as-well-as-gsp-pointer-before-gcx-ready.patch
EOF
}
good_prov
check "good release PROVENANCE accepted" "0" \
  "$(rc release_verify_provenance "${WORK}/PROVENANCE" "${KVER}" "${KSHA}" "${PSHA}" "${P9010}" "${P9012}")"
sed 's/^kernel_release=.*/kernel_release=7.3.0-rc6-4-t2-edge-aer9010/' "${WORK}/PROVENANCE" >"${WORK}/p_kver"
check "wrong release name rejected" "1" \
  "$(rc release_verify_provenance "${WORK}/p_kver" "${KVER}" "${KSHA}" "${PSHA}" "${P9010}" "${P9012}")"
sed 's/^anfe_wunner_test=0/anfe_wunner_test=1/' "${WORK}/PROVENANCE" >"${WORK}/p_mode1"
check "test mode on rejected" "1" \
  "$(rc release_verify_provenance "${WORK}/p_mode1" "${KVER}" "${KSHA}" "${PSHA}" "${P9010}" "${P9012}")"
sed 's/^skipped_patches=<none>/skipped_patches=9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch/' \
  "${WORK}/PROVENANCE" >"${WORK}/p_skip"
check "a skipped patch rejected (full series required)" "1" \
  "$(rc release_verify_provenance "${WORK}/p_skip" "${KVER}" "${KSHA}" "${PSHA}" "${P9010}" "${P9012}")"
sed 's/^source_commit=.*/source_commit=deadbeef/' "${WORK}/PROVENANCE" >"${WORK}/p_ksha"
check "wrong kernel source commit rejected" "1" \
  "$(rc release_verify_provenance "${WORK}/p_ksha" "${KVER}" "${KSHA}" "${PSHA}" "${P9010}" "${P9012}")"
sed 's/^t2_repo_commit=.*/t2_repo_commit=deadbeef/' "${WORK}/PROVENANCE" >"${WORK}/p_psha"
check "wrong packaging commit rejected" "1" \
  "$(rc release_verify_provenance "${WORK}/p_psha" "${KVER}" "${KSHA}" "${PSHA}" "${P9010}" "${P9012}")"
grep -v '^  drivers/pci/pcie/aer\.c=' "${WORK}/PROVENANCE" >"${WORK}/p_noaer"
check "missing applied aer.c code hash rejected" "1" \
  "$(rc release_verify_provenance "${WORK}/p_noaer" "${KVER}" "${KSHA}" "${PSHA}" "${P9010}" "${P9012}")"
grep -v "^${P9010}  ./9010" "${WORK}/PROVENANCE" >"${WORK}/p_no9010"
check "9010 missing from applied patch set rejected" "1" \
  "$(rc release_verify_provenance "${WORK}/p_no9010" "${KVER}" "${KSHA}" "${PSHA}" "${P9010}" "${P9012}")"
grep -v "^${P9012}  ./9012" "${WORK}/PROVENANCE" >"${WORK}/p_no9012"
check "9012 missing from applied patch set rejected" "1" \
  "$(rc release_verify_provenance "${WORK}/p_no9012" "${KVER}" "${KSHA}" "${PSHA}" "${P9010}" "${P9012}")"
# Substring trick: a longer value must NOT satisfy the exact whole line.
sed "s#^  drivers/pci/pcie/aer.c=.*#  drivers/pci/pcie/aer.c=${AERSHA}EXTRA#" \
  "${WORK}/PROVENANCE" >"${WORK}/p_junk"
check "aer.c line with trailing junk rejected (not substring)" "1" \
  "$(rc release_verify_provenance "${WORK}/p_junk" "${KVER}" "${KSHA}" "${PSHA}" "${P9010}" "${P9012}")"

echo "# applied AER code blobs equal the 9010 post-image"
BLOB_SUFFIX='00112233445566778899aabbccdd'   # 28 hex; 12-char prefix + this = 40
cat >"${WORK}/RELEASE-CODE" <<EOF
kernel_release=${KVER}
aer_blob=${RELEASE_AER_BLOB_PREFIX}${BLOB_SUFFIX}
pcih_blob=${RELEASE_PCIH_BLOB_PREFIX}${BLOB_SUFFIX}
EOF
check "9010 post-image blobs accepted" "0" \
  "$(rc release_verify_code_blobs "${WORK}/RELEASE-CODE" "${RELEASE_AER_BLOB_PREFIX}" "${RELEASE_PCIH_BLOB_PREFIX}")"
sed 's/^aer_blob=.*/aer_blob=deadbeef00112233445566778899aabbccddeeff001122/' \
  "${WORK}/RELEASE-CODE" >"${WORK}/code_bad_aer"
check "wrong aer.c blob rejected" "1" \
  "$(rc release_verify_code_blobs "${WORK}/code_bad_aer" "${RELEASE_AER_BLOB_PREFIX}" "${RELEASE_PCIH_BLOB_PREFIX}")"
sed 's/^pcih_blob=.*/pcih_blob=deadbeef00112233445566778899aabbccddeeff001122/' \
  "${WORK}/RELEASE-CODE" >"${WORK}/code_bad_pcih"
check "wrong pci.h blob rejected" "1" \
  "$(rc release_verify_code_blobs "${WORK}/code_bad_pcih" "${RELEASE_AER_BLOB_PREFIX}" "${RELEASE_PCIH_BLOB_PREFIX}")"
grep -v '^aer_blob=' "${WORK}/RELEASE-CODE" >"${WORK}/code_no_aer"
check "missing aer.c blob rejected" "1" \
  "$(rc release_verify_code_blobs "${WORK}/code_no_aer" "${RELEASE_AER_BLOB_PREFIX}" "${RELEASE_PCIH_BLOB_PREFIX}")"

echo "# static proofs bound to the recorded sha256"
mkdir -p "${WORK}/art/static"
for f in vmlinux System.map Module.symvers; do printf '%s\n' "$f" >"${WORK}/art/static/$f"; done
printf '%s\n' "${KVER}" >"${WORK}/art/static/kernel.release"
cat >"${WORK}/code_static" <<EOF
kernel_release=${KVER}
aer_blob=${RELEASE_AER_BLOB_PREFIX}00112233445566778899aabbccddeeff001122
pcih_blob=${RELEASE_PCIH_BLOB_PREFIX}00112233445566778899aabbccddeeff001122
static_vmlinux_sha256=$(sha256sum "${WORK}/art/static/vmlinux" | cut -d' ' -f1)
static_System.map_sha256=$(sha256sum "${WORK}/art/static/System.map" | cut -d' ' -f1)
static_Module.symvers_sha256=$(sha256sum "${WORK}/art/static/Module.symvers" | cut -d' ' -f1)
EOF
check "static proofs bound to recorded sha accepted" "0" \
  "$(rc release_verify_static "${WORK}/art" "${WORK}/code_static" "${KVER}")"
check "code file without static sha rejected" "1" \
  "$(rc release_verify_static "${WORK}/art" "${WORK}/RELEASE-CODE" "${KVER}")"
printf 'tampered\n' >>"${WORK}/art/static/vmlinux"
check "tampered static proof rejected" "1" \
  "$(rc release_verify_static "${WORK}/art" "${WORK}/code_static" "${KVER}")"
printf 'vmlinux\n' >"${WORK}/art/static/vmlinux"
printf 'wrong\n' >"${WORK}/art/static/kernel.release"
check "wrong static kernel.release rejected" "1" \
  "$(rc release_verify_static "${WORK}/art" "${WORK}/code_static" "${KVER}")"
printf '%s\n' "${KVER}" >"${WORK}/art/static/kernel.release"
rm -f "${WORK}/art/static/Module.symvers"
check "missing static proof rejected" "1" \
  "$(rc release_verify_static "${WORK}/art" "${WORK}/code_static" "${KVER}")"

echo "# release shipping reference"
REF="${REPO_ROOT}/${RELEASE_SHIPPING_CONFIG_REL}"
check "release reference exists" "yes" "$([ -f "${REF}" ] && echo yes || echo no)"
check "release reference sha256 is pinned" "${RELEASE_SHIPPING_CONFIG_SHA256}" \
  "$(sha256sum "${REF}" | cut -d' ' -f1)"
TESTFIX="${REPO_ROOT}/reference/testing/config-7.3.0-rc6-5-t2-edge-anfe-wunner-test"
check "release reference is byte-identical to the Forky fixture" "0" "$(rc cmp -s "${REF}" "${TESTFIX}")"
newest=$(ls -1 "${REPO_ROOT}"/reference/shipping/config-* | LC_ALL=C sort -V | tail -n 1)
check "release reference is the newest (sort -V) so the gate uses it" "${REF}" "${newest}"

echo "# strict byte-equality to the bound shipping reference (beyond the gate)"
check "reference byte-identical to itself accepted" "0" \
  "$(rc release_verify_config_bytes "${REF}" "${REF}" "${RELEASE_SHIPPING_CONFIG_SHA256}")"
cp "${REF}" "${WORK}/built.config"
check "byte-identical build accepted" "0" \
  "$(rc release_verify_config_bytes "${WORK}/built.config" "${REF}" "${RELEASE_SHIPPING_CONFIG_SHA256}")"
printf '\n' >>"${WORK}/built.config"
check "one extra byte rejected (not merely gate-equivalent)" "1" \
  "$(rc release_verify_config_bytes "${WORK}/built.config" "${REF}" "${RELEASE_SHIPPING_CONFIG_SHA256}")"
check "wrong bound sha256 rejected" "1" \
  "$(rc release_verify_config_bytes "${REF}" "${REF}" "0000000000000000000000000000000000000000000000000000000000000000")"

echo "# wrapper/entry keep the release route minimal (text)"
has() { grep -qF -- "$2" "$1"; }
hase() { grep -qE -- "$2" "$1"; }
check "wrapper default KVER is the release name" "yes" "$(has "${WRAP}" "T2_KVER=\"\${T2_KVER:-7.3.0-rc6-t2-ncz}\"" && echo yes || echo no)"
check "wrapper default localversion is -t2-ncz" "yes" "$(has "${WRAP}" "T2_LOCALVERSION='-t2-ncz'" && echo yes || echo no)"
check "wrapper sets a separate package revision default" "yes" "$(has "${WRAP}" "T2_PKGREL=\"\${T2_PKGREL:-6}\"" && echo yes || echo no)"
check "wrapper refuses T2_ANFE_WUNNER_TEST" "yes" "$(hase "${WRAP}" 'T2_ANFE_WUNNER_TEST must be unset/0' && echo yes || echo no)"
check "wrapper refuses SKIP_PATCHES" "yes" "$(hase "${WRAP}" 'SKIP_PATCHES must be empty' && echo yes || echo no)"
check "wrapper pins the Forky snapshot" "yes" "$(has "${WRAP}" "RELEASE_FORKY_SNAPSHOT" && echo yes || echo no)"
check "wrapper verifies provenance by exact lines" "yes" "$(has "${WRAP}" 'release_verify_provenance' && echo yes || echo no)"
check "wrapper verifies applied AER code hashes" "yes" "$(has "${WRAP}" 'release_verify_code_blobs' && echo yes || echo no)"
check "wrapper binds static proofs" "yes" "$(has "${WRAP}" 'release_verify_static' && echo yes || echo no)"
check "wrapper runs the config gate against the release reference" "yes" "$(has "${WRAP}" 'release_verify_config' && echo yes || echo no)"
check "wrapper asserts byte-equality to the bound reference" "yes" "$(has "${WRAP}" 'release_verify_config_bytes' && echo yes || echo no)"
check "wrapper passes T2_LOCALVERSION to the container" "yes" "$(has "${WRAP}" '-e T2_LOCALVERSION="$T2_LOCALVERSION"' && echo yes || echo no)"
check "wrapper passes PKGREL separately" "yes" "$(has "${WRAP}" '-e PKGREL="$T2_PKGREL"' && echo yes || echo no)"
check "wrapper caps cpus" "yes" "$(has "${WRAP}" '--cpus "$T2_JOBS"' && echo yes || echo no)"
check "wrapper caps memory" "yes" "$(has "${WRAP}" '--memory "$T2_MEMORY"' && echo yes || echo no)"
check "wrapper publishes through the owned atomic path" "yes" "$(has "${WRAP}" 'anfe_publish "$PARTIAL"' && echo yes || echo no)"
check "wrapper never sets SKIP_PATCHES in the container env" "no" "$(hase "${WRAP}" '^[[:space:]]*-e SKIP_PATCHES=' && echo yes || echo no)"
check "wrapper never sets T2_ANFE_WUNNER_TEST=1 in the container env" "no" "$(hase "${WRAP}" '-e T2_ANFE_WUNNER_TEST=1' && echo yes || echo no)"
check "wrapper runs the release entry (not the test entry)" "yes" "$(has "${WRAP}" 'scripts/release-container-entry.sh' && echo yes || echo no)"

check "entry refuses a non-pinned snapshot" "yes" "$(has "${ENTRY}" 'pinned to the Forky snapshot 20261007T202437Z' && echo yes || echo no)"
check "entry refuses T2_ANFE_WUNNER_TEST" "yes" "$(has "${ENTRY}" 'release route forbids T2_ANFE_WUNNER_TEST' && echo yes || echo no)"
check "entry refuses SKIP_PATCHES" "yes" "$(has "${ENTRY}" 'release route forbids SKIP_PATCHES' && echo yes || echo no)"
check "entry refuses T2_CONFIG_GATE=skip" "yes" "$(has "${ENTRY}" 'release route forbids T2_CONFIG_GATE=skip' && echo yes || echo no)"
check "entry forces zero apt removals" "yes" "$(has "${ENTRY}" 'would REMOVE' && echo yes || echo no)"
check "entry runs the unchanged build.sh" "yes" "$(has "${ENTRY}" './build.sh' && echo yes || echo no)"
check "entry records RELEASE-CODE with static sha" "yes" "$(has "${ENTRY}" 'RELEASE-CODE-' && echo yes || echo no)"
check "entry records the aer.c/pci.h git blobs" "yes" "$(hase "${ENTRY}" 'hash-object drivers/pci/pcie/aer\.c' && echo yes || echo no)"
check "entry asserts 9010 removed ANFE from aer.c" "yes" "$(has "${ENTRY}" 'PCI_ERR_COR_ADV_NFAT' && echo yes || echo no)"
check "entry declares no forky-security apt suite (operator rule)" "no" "$(hase "${ENTRY}" '^Suites: forky-security$' && echo yes || echo no)"
check "entry declares no forky-updates apt suite (operator rule)" "no" "$(hase "${ENTRY}" '^Suites: forky-updates$' && echo yes || echo no)"
check "entry allows only the single pinned forky suite" "yes" "$(has "${ENTRY}" 'Suites: forky' && echo yes || echo no)"
check "entry uses an exact safe.directory for git reads" "yes" "$(has "${ENTRY}" 'safe.directory="${KROOT}"' && echo yes || echo no)"
check "entry uses no wildcard safe.directory" "no" "$(hase "${ENTRY}" "safe.directory='\\*'" && echo yes || echo no)"

echo "# repo-wide release invariants"
check "9013 is not in patches/" "no" "$([ -e "${REPO_ROOT}/patches/9013-PCI-AER-Skip-error-recovery-on-false-alarms.patch" ] && echo yes || echo no)"
check "9010 is in patches/" "yes" "$([ -f "${REPO_ROOT}/patches/${RELEASE_PATCH_9010}" ] && echo yes || echo no)"
check "9012 is in patches/" "yes" "$([ -f "${REPO_ROOT}/patches/${RELEASE_PATCH_9012}" ] && echo yes || echo no)"
check "patches/ holds the 21 reviewed patches" "21" "$(ls -1 "${REPO_ROOT}"/patches/*.patch | wc -l | tr -d ' ')"

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
