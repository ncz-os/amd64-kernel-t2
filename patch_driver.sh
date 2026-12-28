#!/bin/bash

set -eu -o pipefail

BUILD_PATH=/tmp/build-kernel

# Patches
T2_PATCHES_GIT_URL=https://github.com/t2linux/linux-t2-patches.git
T2_PATCHES_BRANCH_NAME=main
T2_PATCHES_COMMIT_HASH=HEAD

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
#                          overlay"; a local file always wins over upstream.
#
# `${file}` below is always a path under UPSTREAM_PATCHES_DIR, so copying it into
# WORKING_PATH genuinely replaces a local overlay with the upstream version.  It
# is not a self-copy.
UPSTREAM_PATCHES_DIR="${BUILD_PATH}/linux-mbp-arch"

# NCZ-OS ships one kernel series (7.3, operator decision 2026-10-05).  The
# former 7.2.x stable-series rules (6002 preimage restore, 300x/7001 refresh
# from upstream) were retired with the 7.2 line; this file's git history has
# them if a 7.2 tree ever has to be rebuilt.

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
      # fan, temperature, power or battery telemetry at all. Measured on LAPTOP-A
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
  if [[ -e "${WORKING_PATH}/patches/${file##*/}" ]]; then
    echo "==> Keeping local overlay ${file##*/}"
    continue
  fi
  echo "==> Adding ${file}"
  cp -rfv "${file}" "${WORKING_PATH}"/patches/"${file##*/}"
done < <(find "${UPSTREAM_PATCHES_DIR}" -type f -name "*.patch")
