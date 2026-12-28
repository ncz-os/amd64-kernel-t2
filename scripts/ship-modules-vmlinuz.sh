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
# usage: ship-modules-vmlinuz.sh <linux-image.deb> <kernel-release> [--with-t2-modules]
# With --with-t2-modules, require t2smc, t2gmux, and thunderbolt and give
# them priority over same-name DKMS copies for this release. Keep DKMS
# from rebuilding the in-tree T2 modules and autoinstalling retired t2thunderbolt.
# Rewrites the deb in place and preserves maintainer scripts.
#
# Scratch is created next to the deb (never /tmp, /dev/shm or /run).

set -eu -o pipefail

if [[ $# -lt 2 || $# -gt 3 || ($# = 3 && $3 != --with-t2-modules) ]]; then
  echo "usage: $0 <linux-image.deb> <kernel-release> [--with-t2-modules]" >&2
  exit 2
fi
deb=$1
release=$2
t2_modules=${3:-}

[[ -f "${deb}" ]] || { echo "ERROR: ${deb}: no such file" >&2; exit 1; }
[[ "${release}" =~ ^[0-9A-Za-z.+_-]+$ ]] || { echo "ERROR: bad kernel release '${release}'" >&2; exit 1; }

release_re=${release//./\\.}
release_re=${release_re//+/\\+}
boot_copy_dir="usr/lib/modules/${release}"
depmod_conf="usr/lib/depmod.d/ncz-t2-${release}.conf"
module_names=(t2smc t2gmux thunderbolt)
declare -A module_dirs=(
  [t2smc]=kernel/drivers/staging/t2-apple
  [t2gmux]=kernel/drivers/staging/t2-apple
  [thunderbolt]=kernel/drivers/thunderbolt
)
preinst_marker='# NCZ T2 DKMS exclusions'

check_t2_modules() {
  local listing=$1 module module_dir
  for module in "${module_names[@]}"; do
    module_dir=${module_dirs[$module]}
    if ! grep -Eq "^-.* \\./(usr/)?lib/modules/${release_re}/${module_dir}/${module}\\.ko(\\.(gz|xz|zst))?$" <<<"${listing}"; then
      echo "ERROR: ${deb} is missing ${module}.ko under ${module_dir} for ${release}" >&2
      return 1
    fi
  done
}

listing=$(dpkg-deb -c "${deb}")
have_boot=$(grep -c -E " \./boot/vmlinuz-${release_re}\$" <<<"${listing}" || true)
[[ "${have_boot}" = 1 ]] || {
  echo "ERROR: ${deb} does not ship exactly one /boot/vmlinuz-${release} (found ${have_boot})" >&2
  exit 1
}
missing_boot=()
for file in vmlinuz config; do
  if ! grep -Eq " \\./usr/lib/modules/${release_re}/${file}$" <<<"${listing}"; then
    missing_boot+=("${file}")
  fi
done
if [[ -n "${t2_modules}" ]]; then
  check_t2_modules "${listing}"
fi
if [[ ${#missing_boot[@]} = 0 && -z "${t2_modules}" ]]; then
  echo "ship-modules-vmlinuz: ${deb##*/} already ships the requested payload"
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
preinst="${work}/root/DEBIAN/preinst"
if [[ ${#missing_boot[@]} = 0 && -e "${work}/root/${depmod_conf}" ]] &&
   grep -Fqx "${preinst_marker}" "${preinst}"; then
  echo "ship-modules-vmlinuz: ${deb##*/} already ships the requested payload and preinst"
  exit 0
fi
added_files=()
for file in "${missing_boot[@]}"; do
  src="${work}/root/boot/${file}-${release}"
  dest="${boot_copy_dir}/${file}"
  [[ -f "${src}" ]] || { echo "ERROR: ${src} missing after extract" >&2; exit 1; }
  install -D -m 0644 "${src}" "${work}/root/${dest}"
  cmp -s "${src}" "${work}/root/${dest}" || { echo "ERROR: ${file} copy differs" >&2; exit 1; }
  added_files+=("${dest}")
done
if [[ -n "${t2_modules}" && ! -e "${work}/root/${depmod_conf}" ]]; then
  # depmod normally prefers updates/. Scope the overrides to this package's
  # release so kernels that still need DKMS keep their existing resolution.
  mkdir -p "${work}/root/usr/lib/depmod.d"
  for module in "${module_names[@]}"; do
    printf 'override %s ^%s$ %s\n' "${module}" "${release_re}" "${module_dirs[$module]}"
  done >"${work}/root/${depmod_conf}"
  added_files+=("${depmod_conf}")
fi

if [[ -n "${t2_modules}" ]] && ! grep -Fqx "${preinst_marker}" "${preinst}" 2>/dev/null; then
  # The block below is shell; never splice it into another interpreter's script.
  if [[ -f "${preinst}" ]] &&
     ! head -n 1 "${preinst}" | grep -Eq '^#![[:space:]]*/(usr/)?bin/(sh|dash|bash)([[:space:]]|$)'; then
    echo "ERROR: ${deb} preinst is not a shell script" >&2
    exit 1
  fi
  {
    if [[ -f "${preinst}" ]]; then
      head -n 1 "${preinst}"
    else
      printf '#!/bin/sh\n'
    fi
    printf '\n%s\n' "${preinst_marker}"
    cat <<'PREINST'
case "${1-}" in
  install|upgrade)
    (
      dkms_dir="${DPKG_ROOT:-}/etc/dkms"
      mkdir -p "$dkms_dir" || exit 1
      umask 022
PREINST
    # The retired DKMS package has no matching Kconfig symbol. Skip its
    # automatic build for this release while leaving fallback kernels alone.
    printf '      for module in t2smc t2gmux t2thunderbolt--%s; do\n' "${release}"
    cat <<'PREINST'
        case "$module" in
          t2smc) setting='BUILD_EXCLUSIVE_CONFIG="!CONFIG_T2SMC"' ;;
          t2gmux) setting='BUILD_EXCLUSIVE_CONFIG="!CONFIG_T2GMUX"' ;;
          t2thunderbolt--*) setting='AUTOINSTALL=""' ;;
        esac
        override="$dkms_dir/$module.conf"
        if [ -e "$override" ] || [ -L "$override" ]; then
          continue
        fi
        # Protect an override created between the check and the write.
        (set -C; printf '%s\n' "$setting" >"$override") ||
          [ -e "$override" ] || [ -L "$override" ] || exit 1
      done
    ) || exit 1
    ;;
esac

PREINST
    if [[ -f "${preinst}" ]]; then
      tail -n +2 "${preinst}"
    fi
  } >"${work}/preinst"
  install -m 0755 "${work}/preinst" "${preinst}"
fi

if [[ ${#added_files[@]} -gt 0 && -f "${work}/root/DEBIAN/md5sums" ]]; then
  (cd "${work}/root" && md5sum "${added_files[@]}") \
    >>"${work}/root/DEBIAN/md5sums"
fi

dpkg-deb --root-owner-group -Z"${comp}" -b "${work}/root" "${work}/new.deb" >/dev/null
# Sanity: the repack must preserve package identity.
[[ "$(dpkg-deb -f "${deb}" Package Version Architecture)" = "$(dpkg-deb -f "${work}/new.deb" Package Version Architecture)" ]] ||
  { echo "ERROR: package identity changed during repack" >&2; exit 1; }
if [[ -n "${t2_modules}" ]]; then
  listing=$(dpkg-deb -c "${work}/new.deb")
  check_t2_modules "${listing}"
fi
mv -f "${work}/new.deb" "${deb}"
echo "ship-modules-vmlinuz: repacked ${deb##*/}${added_files[*]:+ with ${added_files[*]}}${t2_modules:+ and T2 DKMS exclusions}"
