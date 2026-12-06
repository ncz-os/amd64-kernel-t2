#!/bin/bash
#
# Tests for patch_driver.sh's overlay selection and the retired applesmc
# series.  NCZ-OS ships one kernel series (7.3); the 7.2.x stable-series
# special cases are retired and must stay gone.
#
# These are pure-logic tests: they stub out the t2linux clone with a fixture
# directory so the real script body can be executed without network or a kernel
# tree.  Nothing here builds, flashes, or boots anything.
#
# Run:  bash tests/patch_driver_test.sh

set -eu -o pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT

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

# The nine upstream appleSMC patches this branch retired in favour of the t2smc
# DKMS module.  patch_driver.sh skips every `3[0-9][0-9][0-9]-applesmc-*.patch`
# before the local-overlay/refresh logic, so none may reach WORKING_PATH/patches.
APPLESMC_PATCHES=(
  3001-applesmc-convert-static-structures-to-drvdata.patch
  3002-applesmc-make-io-port-base-addr-dynamic.patch
  3003-applesmc-switch-to-acpi_device-from-platform.patch
  3004-applesmc-key-interface-wrappers.patch
  3005-applesmc-basic-mmio-interface-implementation.patch
  3006-applesmc-fan-support-on-T2-Macs.patch
  3007-applesmc-Add-iMacPro-to-applesmc_whitelist.patch
  3008-applesmc-make-applesmc_remove-void.patch
  3009-applesmc-battery-charge-limiter.patch
)

# Build a fixture repo + upstream tree, run the real script against them.
# $1 = KERNEL_VERSION
# $2 = fixture root
# $3 = "edge" to plant the pre-retirement local 3001 overlay, so the generic
#      "keep local overlay" branch is exercised for it.  The default (empty)
#      models this branch, whose patches/ has no 3001-3009.
# $4 = "no-local-7003" to omit the local 7003 overlay (add-from-upstream path).
setup_fixtures() {
  local kver=$1 root=$2 applesmc=${3:-} local7003=${4:-local}
  rm -rf "${root}"
  mkdir -p "${root}/repo" "${root}/upstream" "${root}/work"

  # Local repo: local overlays for 7001 (and 7003 unless suppressed).  The
  # 3001-3009 overlays are absent on this branch (retired with the applesmc
  # series); the optional edge fixture restores 3001.
  mkdir -p "${root}/repo/patches"
  if [[ "${applesmc}" == edge ]]; then
    echo 'LOCAL-3001' >"${root}/repo/patches/3001-applesmc-convert-static-structures-to-drvdata.patch"
  fi
  echo 'LOCAL-7001' >"${root}/repo/patches/7001-drm-i915-fbdev-Discard-BIOS-framebuffers-exceeding-h.patch"
  if [[ "${local7003}" == local ]]; then
    echo 'LOCAL-7003' >"${root}/repo/patches/7003-amdgpu-add-support-for-5K.patch"
  fi
  git -C "${root}/repo" init -q
  git -C "${root}/repo" -c user.name=t -c user.email=t@t add -A
  git -C "${root}/repo" -c user.name=t -c user.email=t@t commit -qm init

  # Upstream fixture, same filenames, different content.
  local f
  for f in "${APPLESMC_PATCHES[@]}"; do
    printf 'UPSTREAM-%s\n' "${f%%-*}" >"${root}/upstream/${f}"
  done
  echo 'UPSTREAM-7001' >"${root}/upstream/7001-drm-i915-fbdev-Discard-BIOS-framebuffers-exceeding-h.patch"
  echo 'UPSTREAM-7003' >"${root}/upstream/7003-amdgpu-add-support-for-5K.patch"
  echo 'UPSTREAM-6001' >"${root}/upstream/6001-drm-amd-pm-Fix-boot-problems-in-5300.patch"
  echo 'UPSTREAM-7002' >"${root}/upstream/7002-drm-amdgpu-reset-VI-ASIC-on-MacBookPro15-1.patch"
  printf 'UPSTREAM-6002\n' >"${root}/upstream/6002-drm-amd-pm-defer-UCLK-DPM-on-Apple-0218.patch"

  # Emulate build.sh copying the local patches/ into WORKING_PATH.
  cp -r "${root}/repo/patches" "${root}/work/patches"

  # Run the real script with git/clone stubbed out.
  cat >"${root}/git-stub" <<'STUB'
#!/bin/bash
# Any `git -C <repo> show` would mean a retired stable-series preimage restore
# came back: fail loudly instead of emulating it.
if [[ "${1:-}" == "-C" ]]; then
  if [[ "${3:-}" == "show" ]]; then
    echo "unexpected git show: $*" >&2
    exit 97
  fi
  shift 2
  exec git "$@"
fi
case "${1:-}" in
  # `git clone --single-branch --branch <name> <url> <dir>`: dir is the last arg.
  clone)
    for last; do :; done
    mkdir -p "${last}"
    cp -r "${STUB_FIXTURE}/upstream/." "${last}/"
    exit 0
    ;;
  checkout) exit 0 ;;
esac
exec git "$@"
STUB
  chmod +x "${root}/git-stub"

  mkdir -p "${root}/bin"
  cp "${root}/git-stub" "${root}/bin/git"

  # Record the exit status instead of aborting, so the caller can assert it.
  local status=0
  env -i PATH="${root}/bin:/usr/bin:/bin" \
    HOME="${root}" \
    STUB_FIXTURE="${root}" \
    KERNEL_VERSION="${kver}" \
    REPO_PATH="${root}/repo" \
    WORKING_PATH="${root}/work" \
    bash "${REPO_ROOT}/patch_driver.sh" >"${root}/log" 2>&1 || status=$?
  printf '%s\n' "${status}" >"${root}/exit_status"
}

# The script hardcodes BUILD_PATH=/tmp/build-kernel, so run the fixtures under
# that path to exercise the real file locations.
run_case() {
  local kver=$1
  shift
  rm -rf /tmp/build-kernel
  setup_fixtures "${kver}" "${WORK}" "$@"
  cat "${WORK}/log"
}

# Assert that every retired applesmc patch was skipped, not copied, and that the
# run succeeded.
check_retired_applesmc() {
  local kver=$1 p f n
  p="${WORK}/work/patches"
  for f in "${APPLESMC_PATCHES[@]}"; do
    n=${f%%-*}
    check "${kver}: ${n} is not in patches/ afterwards" "no" \
      "$([ -e "${p}/${f}" ] && echo yes || echo no)"
    check "${kver}: ${n} logged as retired" "yes" \
      "$(grep -qF "Skipping ${f} (retired; superseded by the t2smc module)" "${WORK}/log" && echo yes || echo no)"
  done
  check "${kver}: patch_driver.sh exited 0" "0" "$(cat "${WORK}/exit_status")"
}

P="${WORK}/work/patches"

# Assert the retired 7.2.x stable-series rules stay gone for kernel $1: the
# local 7001 overlay wins, 6002 comes from upstream (no preimage restore) and
# nothing is logged as a stable refresh.
check_no_stable_series() {
  local kver=$1
  check "${kver}: 7001 stays the local overlay" \
    "LOCAL-7001" "$(cat "${P}/7001-drm-i915-fbdev-Discard-BIOS-framebuffers-exceeding-h.patch")"
  check "${kver}: 6002 is the upstream file (no stable preimage restore)" \
    "UPSTREAM-6002" "$(cat "${P}/6002-drm-amd-pm-defer-UCLK-DPM-on-Apple-0218.patch")"
  check "${kver}: no stable-series refresh logged" "no" \
    "$(grep -qE 'Refreshing .* from upstream|Selected stable' "${WORK}/log" && echo yes || echo no)"
}

echo "# 7.3: the retired applesmc series is skipped, never copied"
run_case 7.3.0-rc6
check_retired_applesmc 7.3.0-rc6
check_no_stable_series 7.3.0-rc6
check "6001 (no local overlay) is added from upstream" \
  "UPSTREAM-6001" "$(cat "${P}/6001-drm-amd-pm-Fix-boot-problems-in-5300.patch")"
check "7002 is skipped as upstream" \
  "no" "$([ -e "${P}/7002-drm-amdgpu-reset-VI-ASIC-on-MacBookPro15-1.patch" ] && echo yes || echo no)"
check "7003 (local overlay present) is kept" \
  "LOCAL-7003" "$(cat "${P}/7003-amdgpu-add-support-for-5K.patch")"

echo "# the 7.2.x stable-series special cases are retired: a 7.2 version string gets no special treatment"
run_case 7.2.9
check_retired_applesmc 7.2.9
check_no_stable_series 7.2.9

echo "# a local 3001 overlay is kept as-is (the upstream copy is still skipped)"
run_case 7.3.0-rc6 edge
check "3001 stays local" \
  "LOCAL-3001" "$(cat "${P}/3001-applesmc-convert-static-structures-to-drvdata.patch")"
check "7001 stays local" \
  "LOCAL-7001" "$(cat "${P}/7001-drm-i915-fbdev-Discard-BIOS-framebuffers-exceeding-h.patch")"
check "7003 stays local" \
  "LOCAL-7003" "$(cat "${P}/7003-amdgpu-add-support-for-5K.patch")"

echo "# a non-applesmc upstream patch with no local overlay is still added"
run_case 7.3.0-rc6 "" no-local-7003
check "7003 (no local overlay) is added from upstream" \
  "UPSTREAM-7003" "$(cat "${P}/7003-amdgpu-add-support-for-5K.patch")"

rm -rf /tmp/build-kernel
printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
