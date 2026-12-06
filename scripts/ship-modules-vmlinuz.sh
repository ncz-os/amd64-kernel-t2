#!/bin/bash
#
# Make a linux-image .deb own /usr/lib/modules/<release>/vmlinuz (and config).
#
# Why: linux-base's /usr/share/kernel/postinst.d/00-legacy-boot runs on every
# kernel configure and, if /usr/lib/modules/<release>/vmlinuz exists, copies it
# over /boot/vmlinuz-<release>.  `make deb-pkg` ships the kernel only in /boot,
# so nothing replaces a stale, unowned copy of that file left by an earlier
# kernel with the SAME release string (our releases keep the name across package
# revisions: 7.4.0-rc3-t2-ncz is -2, -3 and -4).  apt then installs the new
# deb, the hook copies the old kernel back over it, and the host boots the old
# kernel while dpkg says the new one is installed.  Shipping the file in the
# package makes dpkg own it and replace it on upgrade, and the hook becomes a
# harmless copy of the same bytes.
#
# usage: ship-modules-vmlinuz.sh <linux-image.deb> <kernel-release>
# Rewrites the deb in place.  Idempotent: a deb that already ships both files
# is left untouched.  Control files and maintainer scripts are preserved.
#
# Scratch is created next to the deb (never /tmp, /dev/shm or /run).

set -eu -o pipefail

deb=${1:?usage: $0 <linux-image.deb> <kernel-release>}
release=${2:?usage: $0 <linux-image.deb> <kernel-release>}

[[ -f "${deb}" ]] || { echo "ERROR: ${deb}: no such file" >&2; exit 1; }
[[ "${release}" =~ ^[0-9A-Za-z.+_-]+$ ]] || { echo "ERROR: bad kernel release '${release}'" >&2; exit 1; }

want_vmlinuz="./usr/lib/modules/${release}/vmlinuz"
want_config="./usr/lib/modules/${release}/config"

listing=$(dpkg-deb -c "${deb}")
have_boot=$(grep -c -E " \./boot/vmlinuz-${release//./\\.}\$" <<<"${listing}" || true)
[[ "${have_boot}" = 1 ]] || {
  echo "ERROR: ${deb} does not ship exactly one /boot/vmlinuz-${release} (found ${have_boot})" >&2
  exit 1
}
if grep -q -E " ${want_vmlinuz//./\\.}\$" <<<"${listing}" &&
   grep -q -E " ${want_config//./\\.}\$" <<<"${listing}"; then
  echo "ship-modules-vmlinuz: ${deb##*/} already ships /usr/lib/modules/${release}/{vmlinuz,config}"
  exit 0
fi

work=$(mktemp -d "$(dirname "$(readlink -f "${deb}")")/.ship-vmlinuz.XXXXXX")
trap 'rm -rf "${work}"' EXIT

# Keep the member compression the original used (xz, zstd or gzip) so the deb
# stays readable by every dpkg that read the original.
comp=$(ar t "${deb}" | sed -n 's/^data\.tar\.//p' | head -n 1)
case "${comp}" in
  xz|zst|gz) ;;
  *) echo "ERROR: unexpected data member compression '${comp}' in ${deb}" >&2; exit 1 ;;
esac
[[ "${comp}" = zst ]] && comp=zstd
[[ "${comp}" = gz ]] && comp=gzip

dpkg-deb -R "${deb}" "${work}/root"
boot_img="${work}/root/boot/vmlinuz-${release}"
boot_cfg="${work}/root/boot/config-${release}"
[[ -f "${boot_img}" ]] || { echo "ERROR: ${boot_img} missing after extract" >&2; exit 1; }
[[ -f "${boot_cfg}" ]] || { echo "ERROR: ${boot_cfg} missing after extract" >&2; exit 1; }

mods="${work}/root/usr/lib/modules/${release}"
mkdir -p "${mods}"
install -m 0644 "${boot_img}" "${mods}/vmlinuz"
install -m 0644 "${boot_cfg}" "${mods}/config"
cmp -s "${boot_img}" "${mods}/vmlinuz" || { echo "ERROR: vmlinuz copy differs" >&2; exit 1; }

# md5sums covers every regular data file; add the two new ones.
if [[ -f "${work}/root/DEBIAN/md5sums" ]]; then
  (cd "${work}/root" && md5sum "usr/lib/modules/${release}/vmlinuz" "usr/lib/modules/${release}/config") \
    >>"${work}/root/DEBIAN/md5sums"
fi

dpkg-deb --root-owner-group -Z"${comp}" -b "${work}/root" "${work}/new.deb" >/dev/null
# Sanity: same package identity, only the two files added.
[[ "$(dpkg-deb -f "${deb}" Package Version Architecture)" = "$(dpkg-deb -f "${work}/new.deb" Package Version Architecture)" ]] ||
  { echo "ERROR: package identity changed during repack" >&2; exit 1; }
mv -f "${work}/new.deb" "${deb}"
echo "ship-modules-vmlinuz: ${deb##*/} now ships /usr/lib/modules/${release}/{vmlinuz,config}"
