#!/bin/bash
#
# Tests for scripts/ship-modules-vmlinuz.sh.
#
# Proves the trap in both directions on synthetic debs installed into a scratch
# dpkg root:
#   - a boot-only package (what `make deb-pkg` produces) leaves a stale,
#     unowned /usr/lib/modules/<rel>/vmlinuz in place after an upgrade, so
#     linux-base's 00-legacy-boot would copy the old kernel over /boot;
#   - the same package passed through the helper owns the file, and dpkg
#     replaces the stale copy with the new kernel.
# Also checks the repack keeps package identity, control files, maintainer
# scripts and a valid md5sums, is idempotent, and refuses bad input.
# Needs dpkg-deb and dpkg (Linux).  Scratch uses T2_TEST_WORKDIR or
# ${TMPDIR:-/var/tmp}; /tmp, /dev/shm and /run are never used.
#
# Run:  bash tests/ship_modules_vmlinuz_test.sh

set -u -o pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
HELPER="${REPO_ROOT}/scripts/ship-modules-vmlinuz.sh"
WORKROOT="${T2_TEST_WORKDIR:-${TMPDIR:-/var/tmp}}"
mkdir -p "${WORKROOT}"
WORK=$(mktemp -d "${WORKROOT}/shipvmlinuz.XXXXXX") || exit 1
trap 'rm -rf "${WORK}"' EXIT

passed=0
failed=0
check() {
  local desc=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then
    passed=$((passed + 1)); echo "ok   - ${desc}"
  else
    failed=$((failed + 1)); echo "FAIL - ${desc}: expected '${expected}', got '${actual}'"
  fi
}

REL=7.4.0-rc3-t2-ncz

# make_deb <dir> <pkgrel> <payload-text> [comp]: boot-only linux-image deb.
make_deb() {
  local dir=$1 rev=$2 payload=$3 comp=${4:-xz} root
  root="${dir}/root"
  mkdir -p "${root}/DEBIAN" "${root}/boot"
  printf 'KERNEL %s rev %s\n' "${payload}" "${rev}" >"${root}/boot/vmlinuz-${REL}"
  printf 'CONFIG %s rev %s\n' "${payload}" "${rev}" >"${root}/boot/config-${REL}"
  printf 'MAP %s\n' "${payload}" >"${root}/boot/System.map-${REL}"
  cat >"${root}/DEBIAN/control" <<EOF
Package: linux-image-${REL}
Version: 7.4.0-rc3-${rev}
Architecture: amd64
Maintainer: test <test@example.invalid>
Description: synthetic kernel image
EOF
  printf '#!/bin/sh\nexit 0\n' >"${root}/DEBIAN/postinst"
  printf '#!/bin/sh\n# prerm marker %s\nexit 0\n' "${rev}" >"${root}/DEBIAN/prerm"
  chmod 755 "${root}/DEBIAN/postinst" "${root}/DEBIAN/prerm"
  (cd "${root}" && find boot -type f -exec md5sum {} + >DEBIAN/md5sums)
  dpkg-deb --root-owner-group -Z"${comp}" -b "${root}" "${dir}/linux-image-${REL}_7.4.0-rc3-${rev}_amd64.deb" >/dev/null
  echo "${dir}/linux-image-${REL}_7.4.0-rc3-${rev}_amd64.deb"
}

# dpkg_root <root> <deb>: install into a scratch dpkg root without scripts.
dpkg_root() {
  local root=$1 deb=$2
  mkdir -p "${root}/var/lib/dpkg"
  [[ -f "${root}/var/lib/dpkg/status" ]] || : >"${root}/var/lib/dpkg/status"
  dpkg --root="${root}" --admindir="${root}/var/lib/dpkg" --force-not-root \
       --force-script-chrootless --no-triggers --force-bad-path -i "${deb}" >/dev/null 2>&1
}

# ---- 1. repack content ------------------------------------------------------
d1="${WORK}/t1"; mkdir -p "${d1}"
deb1=$(make_deb "${d1}" 4 new)
orig_ctrl=$(dpkg-deb -f "${deb1}" Package Version Architecture)
dpkg-deb -e "${deb1}" "${d1}/ctl.before"
"${HELPER}" "${deb1}" "${REL}" >/dev/null; rc=$?
check "helper exits 0 on a boot-only deb" 0 "${rc}"
listing=$(dpkg-deb -c "${deb1}")
check "repacked deb ships usr/lib/modules/REL/vmlinuz" 1 "$(grep -c " ./usr/lib/modules/${REL}/vmlinuz\$" <<<"${listing}")"
check "repacked deb ships usr/lib/modules/REL/config" 1 "$(grep -c " ./usr/lib/modules/${REL}/config\$" <<<"${listing}")"
check "repacked deb still ships boot/vmlinuz-REL" 1 "$(grep -c " ./boot/vmlinuz-${REL}\$" <<<"${listing}")"
check "package/version/arch unchanged" "${orig_ctrl}" "$(dpkg-deb -f "${deb1}" Package Version Architecture)"
dpkg-deb -e "${deb1}" "${d1}/ctl.after"
check "postinst byte-identical" "$(sha256sum <"${d1}/ctl.before/postinst")" "$(sha256sum <"${d1}/ctl.after/postinst")"
check "prerm byte-identical" "$(sha256sum <"${d1}/ctl.before/prerm")" "$(sha256sum <"${d1}/ctl.after/prerm")"
dpkg-deb -x "${deb1}" "${d1}/x"
check "modules vmlinuz bytes == boot vmlinuz" "$(sha256sum <"${d1}/x/boot/vmlinuz-${REL}")" "$(sha256sum <"${d1}/x/usr/lib/modules/${REL}/vmlinuz")"
check "modules config bytes == boot config" "$(sha256sum <"${d1}/x/boot/config-${REL}")" "$(sha256sum <"${d1}/x/usr/lib/modules/${REL}/config")"
(cd "${d1}/x" && md5sum -c "${d1}/ctl.after/md5sums" >/dev/null 2>&1); check "md5sums verifies against the payload" 0 "$?"
check "md5sums lists the new vmlinuz" 1 "$(grep -c "usr/lib/modules/${REL}/vmlinuz\$" "${d1}/ctl.after/md5sums")"

# ---- 2. idempotent ----------------------------------------------------------
before=$(sha256sum <"${deb1}")
"${HELPER}" "${deb1}" "${REL}" >/dev/null; rc=$?
check "second run exits 0" 0 "${rc}"
check "second run leaves the deb byte-identical" "${before}" "$(sha256sum <"${deb1}")"

# ---- 3. compression preserved ------------------------------------------------
d3="${WORK}/t3"; mkdir -p "${d3}"
deb3=$(make_deb "${d3}" 4 new gzip)
"${HELPER}" "${deb3}" "${REL}" >/dev/null
check "gzip data member stays gzip" "data.tar.gz" "$(ar t "${deb3}" | grep '^data\.tar')"

# ---- 4. the trap, both directions -------------------------------------------
# Old behaviour: boot-only packages, stale unowned file already on disk.
d4="${WORK}/t4"; mkdir -p "${d4}/old" "${d4}/new"
oldrev=$(make_deb "${d4}/old" 2 old)    # pkgrel -2, boot-only
newboot=$(make_deb "${d4}/new" 4 new)   # pkgrel -4, boot-only (what deb-pkg builds)
R_bad="${d4}/root-bad"; mkdir -p "${R_bad}/usr/lib/modules/${REL}"
printf 'STALE OLD KERNEL\n' >"${R_bad}/usr/lib/modules/${REL}/vmlinuz"   # unowned, left by an earlier install
dpkg_root "${R_bad}" "${newboot}"
check "boot-only upgrade LEAVES the stale file (the trap)" "STALE OLD KERNEL" "$(cat "${R_bad}/usr/lib/modules/${REL}/vmlinuz")"
check "...and the new kernel is in /boot" "KERNEL new rev 4" "$(cat "${R_bad}/boot/vmlinuz-${REL}")"

# Fixed behaviour: helper-processed package over the same stale file.
"${HELPER}" "${newboot}" "${REL}" >/dev/null
R_ok="${d4}/root-ok"; mkdir -p "${R_ok}/usr/lib/modules/${REL}"
printf 'STALE OLD KERNEL\n' >"${R_ok}/usr/lib/modules/${REL}/vmlinuz"
dpkg_root "${R_ok}" "${newboot}"
check "helper package REPLACES the stale file with the new kernel" "KERNEL new rev 4" "$(cat "${R_ok}/usr/lib/modules/${REL}/vmlinuz")"
owner=$(dpkg --admindir="${R_ok}/var/lib/dpkg" -S "/usr/lib/modules/${REL}/vmlinuz" 2>/dev/null | cut -d: -f1)
check "the file is now owned by the linux-image package" "linux-image-${REL}" "${owner}"

# Upgrade chain: old package first, then the new one, both with the helper.
R_up="${d4}/root-up"
mkdir -p "${d4}/old2"; oldfix=$(make_deb "${d4}/old2" 2 old)
"${HELPER}" "${oldfix}" "${REL}" >/dev/null
dpkg_root "${R_up}" "${oldfix}"
check "chain: first package installs its kernel" "KERNEL old rev 2" "$(cat "${R_up}/usr/lib/modules/${REL}/vmlinuz")"
dpkg_root "${R_up}" "${newboot}"
check "chain: upgrade replaces it with the new kernel" "KERNEL new rev 4" "$(cat "${R_up}/usr/lib/modules/${REL}/vmlinuz")"

# ---- 5. refusals -------------------------------------------------------------
d5="${WORK}/t5"; mkdir -p "${d5}/root/DEBIAN" "${d5}/root/usr/share/doc"
printf 'Package: not-a-kernel\nVersion: 1\nArchitecture: amd64\nMaintainer: t <t@example.invalid>\nDescription: x\n' >"${d5}/root/DEBIAN/control"
dpkg-deb --root-owner-group -b "${d5}/root" "${d5}/x.deb" >/dev/null
"${HELPER}" "${d5}/x.deb" "${REL}" >/dev/null 2>&1; check "refuses a deb without /boot/vmlinuz-REL" 1 "$?"
"${HELPER}" "${d5}/none.deb" "${REL}" >/dev/null 2>&1; check "refuses a missing file" 1 "$?"
"${HELPER}" "${deb1}" '7.4/../x' >/dev/null 2>&1; check "refuses a release with a slash" 1 "$?"

echo
echo "passed=${passed} failed=${failed}"
[[ "${failed}" = 0 ]]
