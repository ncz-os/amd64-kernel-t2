#!/bin/bash

set -eu -o pipefail

### Environment variable
export DEBIAN_FRONTEND=noninteractive

### Dependencies in docker
apt-get update
apt-get install -y lsb-release

# Every knob below can be overridden from the environment so one tree can
# produce the port build and its bisect variants without editing this file.
#   KERNEL_VERSION     label used for messages and the saved config name
#   KERNEL_REF         tag or branch to clone (default v${KERNEL_VERSION})
#   KERNEL_REPOSITORY  where to clone from; a file:// URL of a prepared local
#                      tree lets a variant carry reverts or sit on a
#                      mid-merge-window commit
#   PKGREL             package revision (default 1 on this final-pin branch:
#                      the first 7.3.0-final build is <version>-1, exactly as
#                      the first rc7 build was <version>-1; apt orders it
#                      above every 7.3.0-rc7-* package)
#   DEB_VERSION        full Debian package version. From the 7.4.0 final on it
#                      must be <kernel release>+rN, e.g. 7.4.0-t2-ncz+r1: dpkg
#                      splits the revision at the last hyphen, so the legacy
#                      7.4.0-1 sorts below the published 7.4.0-rc7-1. Unset keeps
#                      the legacy <version>-${PKGREL} form for 7.3.x and rc builds.
#   T2_LOCALVERSION    full LOCALVERSION (default -t2-ncz: a fixed, host-independent
#                      name so the release is <kernel version>-t2-ncz, e.g.
#                      7.3.0-t2-ncz or 7.3.0-rc6-t2-ncz; the revision lives in the
#                      package version <version>-${PKGREL}, not in the release
#                      string; operator 2026-10-11)
#   REQUIRE_PRERELEASE 1 = refuse to build unless the kernel release carries
#                      an -rcN marker. The installed rEFInd hook classifies
#                      any *-t2-ncz* kernel WITHOUT -rcN as "stable" and makes
#                      the newest one the default boot entry, so a test variant
#                      must never lose that marker. The 7.3.0-final build has
#                      no -rcN, so build it with REQUIRE_PRERELEASE=0:
#                      KERNEL_VERSION=7.3 KERNEL_REF=v7.3 REQUIRE_PRERELEASE=0 PKGREL=1
#                      (the version pin is read live via `make kernelversion`;
#                      nothing is hardcoded here).
#   SKIP_PATCHES       space-separated patch basenames to leave out. Each must
#                      exist in patches/; every skip is logged and recorded in
#                      PROVENANCE. Used for merge-window bisect builds, where
#                      the Makefile still says 7.2.0 but VFS APIs are already
#                      7.3, so APFS (8001/8002) picks its pre-7.3 code path and
#                      cannot compile.
#   T2_WORKING_PATH    directory build.sh stages patches, templates and the
#                      kernel clone into (default /root/work). Set this to a
#                      path under ~/Projects/ on the build host so the build
#                      stays off tmpfs and never lands on /tmp (CLAUDE.md
#                      scratch-and-cleanup rule).
#   T2_ARTIFACTS_DIR   directory the .deb packages, the saved .config and
#                      PROVENANCE are written to (default /tmp/artifacts).
#                      Override to a path under ~/Projects/ on the build host.
#   T2_SERIES          which patch line to apply (scripts/t2-series.sh). Default:
#                      follow the cloned kernel, i.e. <major.minor> when
#                      patches/<major.minor>/series exists (7.4), otherwise
#                      "flat" = patches/*.patch, the 7.3.x line.
#                      7.4-rc1 build: KERNEL_VERSION=7.4-rc1 KERNEL_REF=v7.4-rc1
#                      REQUIRE_PRERELEASE=1 and the torvalds tree (or a
#                      file:// mirror carrying the tag) as KERNEL_REPOSITORY.
KERNEL_VERSION="${KERNEL_VERSION:-7.3.1}"
SKIP_PATCHES="${SKIP_PATCHES:-}"
KERNEL_REF="${KERNEL_REF:-v${KERNEL_VERSION}}"
PKGREL="${PKGREL:-r295}"
DEB_VERSION="${DEB_VERSION:-}"
REQUIRE_PRERELEASE="${REQUIRE_PRERELEASE:-0}"
DISTRO=$(lsb_release -i | cut -d ":" -f 2 | xargs)
CODENAME=$(lsb_release -c | cut -d ":" -f 2 | xargs)
T2_LOCALVERSION="${T2_LOCALVERSION:--t2-ncz}"

# CONFIG picks which templates/default-config-* seeds the build (debian vs
# ubuntu differ on real Kconfig defaults -- e.g. the ubuntu template carries
# CONFIG_INTEL_IOMMU_DEFAULT_ON=y, the debian one does not). This USED to be
# auto-detected from the build host's own `lsb_release -i`, which silently
# changes the effective Kconfig baseline depending on which host/container a
# given Hive job happens to schedule to, with no record of which branch fired
# (root-caused 2026-10-20: a real final build landed on a non-Debian-reporting
# host, picked the ubuntu template, and produced CONFIG_INTEL_IOMMU_DEFAULT_ON=y
# -- misread for hours as an upstream rc7->final Kconfig regression). Pin it
# explicitly; every T2 amd64 build target is Debian, so default to that
# regardless of the host the job lands on. Override with CONFIG=ubuntu only
# for an intentional Ubuntu-target build.
CONFIG="${CONFIG:-debian}"

#KERNEL_REPOSITORY=git://kernel.ubuntu.com/virgin/linux-stable.git
KERNEL_REPOSITORY="${KERNEL_REPOSITORY:-https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git}"
KERNEL_REPOSITORY_ALT="${KERNEL_REPOSITORY_ALT:-https://github.com/gregkh/linux.git}"

REPO_PATH=$(pwd)
WORKING_PATH="${T2_WORKING_PATH:-/root/work}"
ARTIFACTS_DIR="${T2_ARTIFACTS_DIR:-/tmp/artifacts}"
KERNEL_PATH="${WORKING_PATH}/linux-kernel"

### Debug commands
echo "Kernel version: ${KERNEL_VERSION}"
echo "Config distro: ${CONFIG}"
echo "Working path: ${WORKING_PATH}"
echo "Kernel repository: ${KERNEL_REPOSITORY}"
echo "Current path: ${REPO_PATH}"
echo "CPU threads: $(nproc --all)"
grep 'model name' /proc/cpuinfo | uniq

get_next_version () {
  echo $PKGREL
}

### Clean up
rm -rfv ./*.deb

mkdir -p "${WORKING_PATH}" && cd "${WORKING_PATH}"
cp -rf "${REPO_PATH}"/{patches,templates} "${WORKING_PATH}"
rm -rf "${KERNEL_PATH}"

### Dependencies
apt-get install -y build-essential fakeroot libncurses-dev bison flex libssl-dev libelf-dev \
  openssl libudev-dev libpci-dev libiberty-dev autoconf wget xz-utils git \
  libcap-dev bc rsync cpio debhelper kernel-wedge curl gawk dwarves zstd python3 libdw-dev kmod

### get Kernel and Drivers
if [[ ${KERNEL_REPOSITORY} = file://* ]]; then
  # A prepared local tree is authoritative: never fall back to the network,
  # which would silently build a different source than the one prepared.
  git clone --depth 1 --single-branch --branch "${KERNEL_REF}" \
    "${KERNEL_REPOSITORY}" "${KERNEL_PATH}"
else
  git clone --depth 1 --single-branch --branch "${KERNEL_REF}" \
    "${KERNEL_REPOSITORY}" "${KERNEL_PATH}" || \
  git clone --depth 1 --single-branch --branch "${KERNEL_REF}" \
    "${KERNEL_REPOSITORY_ALT}" "${KERNEL_PATH}"
fi

cd "${KERNEL_PATH}" || exit
SOURCE_COMMIT=$(git rev-parse HEAD)
echo "Kernel source: ${KERNEL_REF} = ${SOURCE_COMMIT}"

#### Patches are vendored in patches/ (run patch_driver.sh out of band to
#### refresh them from t2linux); nothing is fetched at build time.

#### Apply patches
cd "${KERNEL_PATH}" || exit

echo >&2 "===]> Info: Applying patches... "
[ ! -d "${WORKING_PATH}/patches" ] && {
  echo 'Patches directory not found!'
  exit 1
}

# Manifest gate (AER): 9011 (the SEP ANFE quirk that replaced the dropped 9010
# revert) is HELD in held/ on this line: its exact text is in the v7.3-final
# base as upstream 7209846a16, so the final build gets the quirk in-tree and
# the canonical copy lives in held/ (the rc7 line keeps it in patches/).
# Wunner's 79c168e2aa95 ("PCI/AER: Skip error recovery on false alarms") is
# already in the base, and the 9010 revert would conflict with the Wunner
# false-alarm guard now in upstream aer.c. The stale-9011 guard below is what
# enforces the 9011 absence from patches/ on this line; a held/ copy must
# exist for provenance. Drop the guard (and re-add 9011 to patches/) on a
# branch whose base predates 7209846a16, e.g. the rc7 line.
[[ -e "${REPO_PATH}/held/9011-PCI-AER-skip-ANFE-unmask-on-Apple-T2-SEP.patch" ]] || {
  echo 'ERROR: 9011 (Apple T2 SEP ANFE quirk) is missing from held/ on this line (upstream 7209846a16 is in the v7.3-final base; the patch must not be in patches/)' >&2
  exit 1
}
if compgen -G "${REPO_PATH}/patches/9010-*.patch" >/dev/null || compgen -G "${REPO_PATH}/held/9010-*.patch" >/dev/null; then
  echo 'ERROR: 9010 (plain revert of eddba19b8b5f) is present; the rc7 release carries the SEP ANFE quirk (9011) + Wunner 79c168e2aa95 (already in rc7). Keep 9010 in the rescue line release/aer9010-t2-ncz-20261008, not here.' >&2
  exit 1
fi
# 2010 (the r2 cyclops fix) must be in the series: it restores the upstream
# boot-GPU guard that 2009 dropped, scoped to non-T2 Apple (the T2 Macs keep
# the patch-2009 relaxation). Without it a Mac whose APP000B is present but
# whose gmux never registers (Macmini5,1) defers the sole GPU forever.
[[ -e "${REPO_PATH}/patches/2010-vga-switcheroo-keep-boot-gpu-guard-on-non-t2-apple.patch" ]] || {
  echo 'ERROR: 2010 (vga_switcheroo boot-GPU guard / cyclops fix) is missing from patches/' >&2
  exit 1
}
grep -qF 'apple_t2_present' "${REPO_PATH}"/patches/2010-*.patch || {
  echo 'ERROR: 2010 does not carry the apple_t2_present() T2 scoping' >&2
  exit 1
}
# 9001 must still carry the local zalloc_cpumask_var fix.
grep -qF 'zalloc_cpumask_var' "${REPO_PATH}"/patches/9001-*.patch || {
  echo 'ERROR: 9001 does not carry the local zalloc_cpumask_var fix' >&2
  exit 1
}

# Resolve the patch line for the cloned kernel (flat = 7.3.x, 7.4 = series).
# shellcheck source=scripts/t2-series.sh
. "${REPO_PATH}/scripts/t2-series.sh"
KERNEL_SOURCE_VERSION=$(make -s kernelversion)
T2_SERIES="${T2_SERIES:-$(t2_series_for_kernel "${WORKING_PATH}/patches" "${KERNEL_SOURCE_VERSION}")}"
series_list=$(t2_resolve_series "${WORKING_PATH}/patches" "${T2_SERIES}") || exit 1
mapfile -t SERIES_FILES <<<"${series_list}"
echo "Patch series: ${T2_SERIES} (${#SERIES_FILES[@]} patches) for kernel ${KERNEL_SOURCE_VERSION}"
if [ "${T2_SERIES}" != flat ]; then
  case "${KERNEL_SOURCE_VERSION}" in
    "${T2_SERIES}" | "${T2_SERIES}".* | "${T2_SERIES}"-*) ;;
    *) echo "ERROR: patch series ${T2_SERIES} does not match kernel ${KERNEL_SOURCE_VERSION}" >&2
       exit 1 ;;
  esac
fi
# The same manifest rules hold on every line: 2010 with its T2 scoping and
# 9001 with the zalloc fix are in the series; 9010 and 9011 are not.
series_has() { printf '%s\n' "${SERIES_FILES[@]}" | grep -q "/$1-[^/]*\.patch\$"; }
series_file() { printf '%s\n' "${SERIES_FILES[@]}" | grep "/$1-[^/]*\.patch\$" | head -n 1; }
series_has 2010 && grep -qF 'apple_t2_present' "$(series_file 2010)" || {
  echo "ERROR: series ${T2_SERIES} lacks 2010 with the apple_t2_present() T2 scoping" >&2
  exit 1
}
series_has 9001 && grep -qF 'zalloc_cpumask_var' "$(series_file 9001)" || {
  echo "ERROR: series ${T2_SERIES} lacks 9001 with the zalloc_cpumask_var fix" >&2
  exit 1
}
for n in 9010 9011; do
  if series_has "${n}"; then
    echo "ERROR: series ${T2_SERIES} contains ${n}; it must not be applied on this line" >&2
    exit 1
  fi
done

for skip in ${SKIP_PATCHES}; do
  printf '%s\n' "${SERIES_FILES[@]##*/}" | grep -qxF "${skip}" || {
    echo "ERROR: SKIP_PATCHES names ${skip}, which is not in patch series ${T2_SERIES}" >&2
    exit 1
  }
done

# 9011 rebase onto v7.3 final (2026-10-19): the SEP ANFE quirk was accepted
# upstream as 7209846a16 ("PCI/AER: Keep ANFE masked on Apple T2 Secure
# Enclave"), byte-identical to the local patch, and merged in the
# v7.3-rc7..v7.3 window (v7.3 tag c03c1a14507d, 2026-10-18). Rebased onto
# final, 9011 is empty, so it is dropped from patches/ in the final line
# exactly like 9012 was dropped for 4d0e27041185. A stale 9011 file left in
# patches/ would make the apply loop below hit "Reversed (or previously
# applied) patch detected" and abort, so refuse to build with one present.
if compgen -G "${WORKING_PATH}/patches/9011-*.patch" >/dev/null; then
  echo 'ERROR: 9011 is already in the v7.3-final base (upstream 7209846a16) and must not be in patches/ on this line; it was dropped, not force-applied. Keep 9011 only on the rc7 line (feat/t2-7.3-rc7-r2-20261012) and the rescue line.' >&2
  exit 1
fi

# Apply with zero fuzz: a hunk that only applies with fuzz is a port to
# redo, not something to accept silently.
APPLIED_FILES=()
for file in "${SERIES_FILES[@]}"; do
  if [[ " ${SKIP_PATCHES} " == *" ${file##*/} "* ]]; then
    echo "==> Skipping ${file##*/} (SKIP_PATCHES)"
    continue
  fi
  echo "==> Adding $file"
  patch -p1 -F0 --no-backup-if-mismatch <"$file"
  APPLIED_FILES+=("${file}")
done

# Android binder for Waydroid: which driver this kernel has decides whether the
# build needs a Rust toolchain (7.4 and later).
# shellcheck source=scripts/t2-binder.sh
. "${REPO_PATH}/scripts/t2-binder.sh"
BINDER_SYM=$(t2_binder_symbol "${KERNEL_PATH}")
if [ "${BINDER_SYM}" = ANDROID_BINDER_IPC_RUST ]; then
  apt-get install -y rustc rust-src bindgen
fi

#chmod a+x "${KERNEL_PATH}"/debian/rules
#chmod a+x "${KERNEL_PATH}"/debian/scripts/*
#chmod a+x "${KERNEL_PATH}"/debian/scripts/misc/*

echo >&2 "===]> Info: Bulding src... "

cd "${KERNEL_PATH}"
make clean

# Make config friendly with vanilla kernel
sed -i 's/CONFIG_VERSION_SIGNATURE=.*/CONFIG_VERSION_SIGNATURE=""/g' "${WORKING_PATH}/templates/default-config-${CONFIG}"
sed -i 's/CONFIG_SYSTEM_TRUSTED_KEYS=.*/CONFIG_SYSTEM_TRUSTED_KEYS=""/g' "${WORKING_PATH}/templates/default-config-${CONFIG}"
sed -i 's/CONFIG_SYSTEM_REVOCATION_KEYS=.*/CONFIG_SYSTEM_REVOCATION_KEYS=""/g' "${WORKING_PATH}/templates/default-config-${CONFIG}"

# I want silent boot
sed -i 's/CONFIG_CONSOLE_LOGLEVEL_DEFAULT=.*/CONFIG_CONSOLE_LOGLEVEL_DEFAULT=4/g' "${WORKING_PATH}/templates/default-config-${CONFIG}"
sed -i 's/CONFIG_CONSOLE_LOGLEVEL_QUIET=.*/CONFIG_CONSOLE_LOGLEVEL_QUIET=1/g' "${WORKING_PATH}/templates/default-config-${CONFIG}"
sed -i 's/CONFIG_MESSAGE_LOGLEVEL_DEFAULT=.*/CONFIG_MESSAGE_LOGLEVEL_DEFAULT=4/g' "${WORKING_PATH}/templates/default-config-${CONFIG}"

# Copy the modified config
cp -v "${WORKING_PATH}/templates/default-config-${CONFIG}" "${KERNEL_PATH}/.config"

# Disable debug info
./scripts/config --undefine GDB_SCRIPTS
./scripts/config --undefine DEBUG_INFO
./scripts/config --undefine DEBUG_INFO_SPLIT
./scripts/config --undefine DEBUG_INFO_REDUCED
./scripts/config --undefine DEBUG_INFO_COMPRESSED
./scripts/config --set-val  DEBUG_INFO_NONE       y
./scripts/config --set-val  DEBUG_INFO_DWARF5     n
if [ "${BINDER_SYM}" = ANDROID_BINDER_IPC_RUST ]; then
  make rustavailable
  ./scripts/config --enable CONFIG_RUST
else
  ./scripts/config --enable CONFIG_ANDROID_BINDERFS
fi
./scripts/config --enable   "CONFIG_${BINDER_SYM}"
./scripts/config --set-str  CONFIG_ANDROID_BINDER_DEVICES "binder,hwbinder,vndbinder"

# Enable T2 drivers
./scripts/config --module CONFIG_HID_APPLETB_BL
./scripts/config --module CONFIG_HID_APPLETB_KBD
./scripts/config --module CONFIG_DRM_APPLETBDRM
./scripts/config --module CONFIG_BT_HCIBCM4377
./scripts/config --module CONFIG_APFS_FS
./scripts/config --enable CONFIG_MODULE_FORCE_UNLOAD
./scripts/config --module CONFIG_T2BCE_CORE
./scripts/config --module CONFIG_T2BCE_VHCI
./scripts/config --module CONFIG_T2BCE_AUDIO
./scripts/config --module CONFIG_T2BCE_DMA
./scripts/config --module CONFIG_T2BCE_AVE
./scripts/config --module CONFIG_T2SMC
./scripts/config --module CONFIG_T2GMUX
./scripts/config --module CONFIG_USB4
# T2 Macs use t2smc; older Macs use applesmc. Patch 9604 keeps them apart.
./scripts/config --module CONFIG_SENSORS_APPLESMC
./scripts/config --disable CONFIG_APPLE_GMUX
# brcmfmac: with BRCM_TRACING=y, brcmf_info() is compiled as brcmf_err(), so
# routine lines ("using brcm/... for chip", "TxCap blob found", "Firmware:
# BCM4364/4 ...") land at KERN_ERR every boot. The ubuntu template turns it
# on; the shipped 7.3.0 configs (reference/shipping) had it off.
./scripts/config --disable CONFIG_BRCM_TRACING
# drm_panic: the qr_code screen needs DRM_PANIC_SCREEN_QR_CODE (Rust), which
# this build does not enable; the kernel then warns at boot and falls back to
# "user". Set "user" directly.
./scripts/config --set-str DRM_PANIC_SCREEN user
#./scripts/config --module CONFIG_MFD_MACSMC
#./scripts/config --module CONFIG_MFD_MACSMC_CORE
#./scripts/config --module CONFIG_MACSMC_RTKIT
#./scripts/config --module CONFIG_MACSMC_ACPI
#./scripts/config --module CONFIG_MACSMC_LIGHT
#./scripts/config --module CONFIG_BACKLIGHT_MACSMC
#./scripts/config --module CONFIG_MACSMC_BATTERY
#./scripts/config --module CONFIG_MACSMC_ACCEL
#./scripts/config --module CONFIG_INPUT_MACSMC_CHAMSHELL
#./scripts/config --module CONFIG_SENSORS_MACSMC_HWMON
#./scripts/config --module CONFIG_RTC_DRV_MACSMC
#./scripts/config --module CONFIG_MACSMC_POWER
#./scripts/config --enable CONFIG_APPLE_BRIGHTNESS

make olddefconfig

# The T2 modules own the SMC and gmux device IDs. Check for competing drivers
# and confirm the T2 stacks survived dependency resolution as modules.
config_fail=0
for sym in APPLE_GMUX; do
  if grep -Eq "^CONFIG_${sym}=[ym]$" .config; then
    echo "ERROR: final .config must disable CONFIG_${sym}" >&2
    config_fail=1
  fi
done
grep -qx '# CONFIG_BRCM_TRACING is not set' .config || {
  echo 'ERROR: final .config must not enable CONFIG_BRCM_TRACING (brcmfmac info lines become errors)' >&2
  config_fail=1
}
for sym in T2BCE_CORE T2BCE_VHCI T2BCE_AUDIO T2BCE_DMA T2BCE_AVE T2SMC T2GMUX USB4 SENSORS_APPLESMC; do
  grep -qx "CONFIG_${sym}=m" .config || {
    echo "ERROR: final .config lacks CONFIG_${sym}=m" >&2
    config_fail=1
  }
done
if grep -qx 'CONFIG_DRM_PANIC=y' .config && ! grep -qx 'CONFIG_DRM_PANIC_SCREEN="user"' .config; then
  echo 'ERROR: final .config must set CONFIG_DRM_PANIC_SCREEN="user"' >&2
  config_fail=1
fi
t2_binder_check .config "${BINDER_SYM}" || config_fail=1
[ "${config_fail}" = 0 ] || exit 1

KERNEL_RELEASE="$(make -s kernelversion)${T2_LOCALVERSION}"
if [ "${REQUIRE_PRERELEASE}" = 1 ]; then
  case "${KERNEL_RELEASE}" in
    *-rc[0-9]*) ;;
    *) echo "ERROR: ${KERNEL_RELEASE} has no -rcN marker; the rEFInd hook would make it the default stable kernel" >&2
       exit 1 ;;
  esac
fi
echo "Kernel release: ${KERNEL_RELEASE}"
if [ -n "${DEB_VERSION}" ]; then
  if ! [[ "${DEB_VERSION}" =~ ^${KERNEL_RELEASE//./\\.}\+r[1-9][0-9]*$ ]]; then
    echo "ERROR: DEB_VERSION ${DEB_VERSION} must be ${KERNEL_RELEASE}+rN" >&2
    exit 1
  fi
  PKG_VERSION="${DEB_VERSION}"
else
  PKG_VERSION="$(make -s kernelversion)-$(get_next_version)"
fi
echo "Package version: ${PKG_VERSION}"

# Get rid of the dirty tag
echo "" >"${KERNEL_PATH}"/.scmversion

# Build Deb packages
make -j "$(getconf _NPROCESSORS_ONLN)" deb-pkg LOCALVERSION="${T2_LOCALVERSION}" KDEB_PKGVERSION="${PKG_VERSION}"

# The release the build actually produced must be the one checked above.
BUILT_RELEASE=$(cat include/config/kernel.release)
[ "${BUILT_RELEASE}" = "${KERNEL_RELEASE}" ] || {
  echo "ERROR: built ${BUILT_RELEASE}, expected ${KERNEL_RELEASE}" >&2
  exit 1
}

# Make the image package own /usr/lib/modules/<release>/{vmlinuz,config}.
# linux-base's 00-legacy-boot hook copies that vmlinuz over /boot on configure,
# so a stale unowned copy from an earlier package revision of the same release
# would silently put the old kernel back (see scripts/ship-modules-vmlinuz.sh).
image_debs=(../linux-image-"${KERNEL_RELEASE}"_*.deb)
[[ -e "${image_debs[0]}" && "${#image_debs[@]}" = 1 ]] || {
  echo "ERROR: expected exactly one ../linux-image-${KERNEL_RELEASE}_*.deb, found ${#image_debs[@]}" >&2
  exit 1
}
"${REPO_PATH}/scripts/ship-modules-vmlinuz.sh" "${image_debs[0]}" "${KERNEL_RELEASE}" --with-t2-modules

#### Copy artifacts to shared volume
echo >&2 "===]> Info: Copying debs and calculating SHA256 ... "
mkdir -p "${ARTIFACTS_DIR}"
cp -rfv "${KERNEL_PATH}/.config" "${ARTIFACTS_DIR}/kernel_config_${KERNEL_RELEASE}"
cp -rfv ../*.deb "${ARTIFACTS_DIR}/"

libc_debs=("${ARTIFACTS_DIR}"/linux-libc-dev_*_amd64.deb)
if [[ -e "${libc_debs[0]}" ]]; then
  libc_name=$(basename "${libc_debs[0]}" _amd64.deb)
  mv "${libc_debs[0]}" "${ARTIFACTS_DIR}/${libc_name}-${CODENAME}_amd64.deb"
fi
{
  echo "kernel_release=${KERNEL_RELEASE}"
  echo "package_version=${PKG_VERSION}"
  echo "kernel_ref=${KERNEL_REF}"
  echo "kernel_repository=${KERNEL_REPOSITORY}"
  echo "source_commit=${SOURCE_COMMIT}"
  echo "config_template=${CONFIG}"
  echo "binder=CONFIG_${BINDER_SYM}"
  if [ "${BINDER_SYM}" = ANDROID_BINDER_IPC_RUST ]; then
    echo "rustc=$(rustc --version)"
    echo "bindgen=$(bindgen --version)"
  fi
  echo "build_host_distro=${DISTRO} ${CODENAME}"
  echo "t2_repo_commit=$(git -c safe.directory="*" -C "${REPO_PATH}" rev-parse HEAD 2>/dev/null || echo unknown)"
  echo "skipped_patches=${SKIP_PATCHES:-<none>}"
  echo "patch_series=${T2_SERIES}"
  echo "patch_list_sha256=$(cd "${WORKING_PATH}/patches" && for f in "${APPLIED_FILES[@]}"; do sha256sum "./${f#"${WORKING_PATH}"/patches/}"; done | sha256sum | cut -d' ' -f1)"
  echo "patches:"
  (cd "${WORKING_PATH}/patches" && for f in "${APPLIED_FILES[@]}"; do sha256sum "./${f#"${WORKING_PATH}"/patches/}"; done)
} >"${ARTIFACTS_DIR}/PROVENANCE-${KERNEL_RELEASE}"
sha256sum ../*.deb >"${ARTIFACTS_DIR}/sha256-${CODENAME}"
