#!/bin/bash

set -eu -o pipefail

BUILD_PATH=/tmp/build-kernel

# Patches
T2_PATCHES_GIT_URL=https://github.com/t2linux/linux-t2-patches.git
T2_PATCHES_BRANCH_NAME=main
T2_PATCHES_COMMIT_HASH=HEAD

# Repo commit whose 6002 carries the stable-line preimage (the local tip carries
# the later rc4 rebase, which does not apply to a 7.2.x tree).
STABLE_6002_REPO_COMMIT=16ce6145ac6e603e0bf64fdda57adcdbeb36c1c5

rm -rf "${BUILD_PATH}"
mkdir -p "${BUILD_PATH}"
cd "${BUILD_PATH}" || exit

### AppleSMC and BT aunali fixes
git clone --single-branch --branch ${T2_PATCHES_BRANCH_NAME} ${T2_PATCHES_GIT_URL} \
  "${BUILD_PATH}/linux-mbp-arch"
cd "${BUILD_PATH}/linux-mbp-arch" || exit
git checkout ${T2_PATCHES_COMMIT_HASH}

# Two different patch sources exist, and they must never be confused:
#
#   UPSTREAM_PATCHES_DIR - the t2linux/linux-t2-patches clone made above.  This
#                          is the loop input, i.e. the "upstream" series.
#   ${WORKING_PATH}/patches - this repo's own patches/, copied in by build.sh
#                          before this script runs.  This is the "local
#                          overlay" and holds the 7.3-rc4/rc5 line's variants.
#
# `${file}` below is always a path under UPSTREAM_PATCHES_DIR, so copying it into
# WORKING_PATH genuinely replaces a local overlay with the upstream version.  It
# is not a self-copy.
UPSTREAM_PATCHES_DIR="${BUILD_PATH}/linux-mbp-arch"

# True for the whole 7.2 stable series, so the two rules below keep applying as
# the line advances (7.2.10, 7.2.11, ...) instead of silently reverting to the
# local rc4/rc5 overlays the moment the point release changes.
case "${KERNEL_VERSION}" in
  7.2 | 7.2.*) STABLE_SERIES=1 ;;
  *) STABLE_SERIES=0 ;;
esac

# 6002 was rebased for rc4 after the stable version was committed.  Restore
# the stable preimage when building the 7.2.x stable line; the change itself is
# still needed there.
if [[ "${STABLE_SERIES}" == 1 ]]; then
  git -C "${REPO_PATH}" show \
    "${STABLE_6002_REPO_COMMIT}:patches/6002-drm-amd-pm-defer-UCLK-DPM-on-Apple-0218.patch" \
    >"${WORKING_PATH}/patches/6002-drm-amd-pm-defer-UCLK-DPM-on-Apple-0218.patch"
  echo '==> Selected stable v7.2.x overlay for 6002'
fi

while IFS= read -r file; do
  case "${file##*/}" in
    7002-drm-amdgpu-reset-VI-ASIC-on-MacBookPro15-1.patch)
      echo "==> Skipping ${file##*/} (upstream since a5be7ad8f5f0)"
      continue
      ;;
    3[0-9][0-9][0-9]-applesmc-*.patch)
      # Retired 2026-09-28: applesmc is superseded by the t2smc DKMS module
      # (github.com/kaiT2en/KaiT2en-Fedora, modules/t2smc), a from-scratch SMC
      # driver that explicitly "requires no other SMC driver".
      #
      # applesmc never actually bound on our hardware: there was no
      # applesmc.768 platform device even on a healthy 7.2.8 boot, so we had no
      # fan, temperature, power or battery telemetry at all. Measured on build-host
      # 2026-09-28, t2smc initialises with keys=1164 fans=2 temps=50 power=62,
      # attaches charge control to BAT0 and registers an RTC.
      #
      # BOTH halves are required. Deleting only our local patches/ overlay would
      # make the loop below fall back to t2linux's own 3001-3009, so applesmc
      # would still be built. This skip suppresses the upstream copies too.
      echo "==> Skipping ${file##*/} (retired; superseded by the t2smc module)"
      continue
      ;;
  esac
  # The 7.2.x stable line needs upstream's coherent AppleSMC series, including
  # the refreshed 3001 preimage with the stable backlight-workqueue cleanup.
  # The local 3001-3009 overlays are the separate rc4/rc5 port and must stay
  # together, so they are NOT usable on a stable tree.  Copy the upstream file
  # (from UPSTREAM_PATCHES_DIR) over whatever the local overlay put in place.
  if [[ "${STABLE_SERIES}" == 1 && \
    ("${file##*/}" == 300*.patch || "${file##*/}" == 7001-*.patch) ]]; then
    echo "==> Refreshing ${file##*/} from upstream for ${KERNEL_VERSION}"
    cp -fv "${UPSTREAM_PATCHES_DIR}/${file##*/}" \
      "${WORKING_PATH}/patches/${file##*/}"
    continue
  fi
  if [[ -e "${WORKING_PATH}/patches/${file##*/}" ]]; then
    echo "==> Keeping local overlay ${file##*/}"
    continue
  fi
  echo "==> Adding ${file}"
  cp -rfv "${file}" "${WORKING_PATH}"/patches/"${file##*/}"
done < <(find "${UPSTREAM_PATCHES_DIR}" -type f -name "*.patch")
