#!/bin/bash
#
# Patch-line resolution (scripts/t2-series.sh), no kernel source needed.
#
#  * The flat line contains the Apple T2 platform module patch, the Apple T2
#    Thunderbolt patches (9601-9603, also last in the 7.3 series) and the 26
#    patches from PROVENANCE-7.3.1-t2-ncz of 7.3.1-r295 (HYDRA 2026-11-02)
#    in the same order and with the same SHA-256 hashes.
#  * 7.4: patches/7.4/series resolves, every entry exists once, the four
#    patches already upstream in v7.4-rc1 are absent, the ports come from
#    patches/7.4/ (plus 8003, the 7.4 APFS build fix), and the manifest rules build.sh enforces (2010 with
#    apple_t2_present, 9001 with zalloc_cpumask_var, no 9010/9011) hold.
#  * the resolver rejects a broken series (missing entry, path escape, duplicate).
#
# Run:  bash tests/series_lines_test.sh

set -u -o pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PATCHES="${REPO_ROOT}/patches"
# shellcheck source=../scripts/t2-series.sh
. "${REPO_ROOT}/scripts/t2-series.sh"

passed=0
failed=0
check() {
  local desc=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then
    printf 'ok   %s\n' "${desc}"; passed=$((passed + 1))
  else
    printf 'FAIL %s\n       expected: %s\n       actual:   %s\n' "${desc}" "${expected}" "${actual}"
    failed=$((failed + 1))
  fi
}
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
# sha256sum lines "<sha>  ./<path relative to patches/>" in apply order
listing() { local f; while IFS= read -r f; do (cd "${PATCHES}" && sha256 "./${f#"${PATCHES}"/}"); done; }

echo "# Flat line: r295 patches plus the T2 platform modules"
R295_SERIES=$(cat <<'R295'
41e01f7cc0a5cc6b067470b941c7bbe385f6594731e8f234089e4143cb71c50f  ./1001-Add-t2bce-driver-stack.patch
9cf00f195f4844ecb1490cd2cedc0d4b57d8d33886409edebca06cd59487c221  ./1002-Integrate-t2bce-driver-stack.patch
06a46817309ef8e34cc1b57d0ab389589c2c65cda68b384826334e67dd74e257  ./1003-t2bce-ave-handle-ERR_PTR-core-device.patch
81360fed61d5fd0ba5a1b762d6735d62cbf509682433ca46bec08543eaef86bc  ./2008-i915-4-lane-quirk-for-mbp15-1.patch
39ccdf7184af930da5059433663095e0b1d27ba0a7689d49f060648046e23979  ./2009-apple-gmux-allow-switching-to-igpu-at-probe.patch
74e6742a962bbac0e62fa8737770a8095da3bc00d11c98c1289e149912662f0b  ./2010-vga-switcheroo-keep-boot-gpu-guard-on-non-t2-apple.patch
46e608d2dfab32edbdc129154f8b2e609806cd2d59aee37f1c165690b8af943c  ./4001-asahi-trackpad.patch
2cb673732b0b4ee42b4975976ddabb0004b17cc227428aa95b344d6402b0b3d9  ./4003-HID-apple-ignore-the-trackpad-on-T2-Macs.patch
9149dbb65ff9e1c8a1b1c8ab97d90fd06b28b7b6dd3f4ad82a58fa810d74864d  ./4004-HID-magicmouse-Add-support-for-trackpads-found-on-T2.patch
295e434e300bccdba0b3dd89ba6e9552dd3081b94affa3c6d4aa2ba2f1dc217d  ./5001-HID-appletb-kbd-add-option-to-switch-default-layer-o.patch
3456b9669360b940bd10b7e986f0ab547121e7db4dfd903dbd097a603d5abdb2  ./5002-drm-appletbdrm-Add-suspend-and-resume-support.patch
97aa72564a6e994460a10fdfd6419fc38ed884cbae323a621e08cfe9037c74d1  ./6001-drm-amd-pm-Fix-boot-problems-in-5300.patch
ea9daa4d22462c0b130af7430741472597274d843913d3abe540c821235beccc  ./6002-drm-amd-pm-defer-UCLK-DPM-on-Apple-0218.patch
4fa07bf5154320c9b121f956992a702a102fc042506f887fb5b3c396bfdd2583  ./6003-drm-amd-pm-suppress-CG_TACH-on-Apple-T2-panel-Navi14.patch
061e6c3a56a3e5b868d6466f1b7d6dff600ac209e9aff17fdb78a84b5da2f2d8  ./7001-drm-i915-fbdev-Discard-BIOS-framebuffers-exceeding-h.patch
0d4fe35fcc2e33a63fe62673b60d391a35a5cd5968f037d5a422770711684c9a  ./8001-Add-APFS-driver.patch
2d41253fed716d86f06dde1c66b85c8dd4ec8c450c6b6d6f3cad09685dddf2c1  ./8002-Necessary-modifications-to-build-APFS-with-the-kerne.patch
9afa59adadaf8bb24d28aa1810c248c410e1b8c2903c805a009f8e4edd5fd49a  ./9001-ACPI-x86-Apple-T2-systems-need-early-CPU-offlining.patch
a2290c0630f8832a93b37e75abb9d3cfa948eab26a39ed7f2dfc691c089e10eb  ./9002-Bluetooth-hci_event-strip-Broadcom-vendor-bits-from-adv-type.patch
6b24f6ab7815ae3ae6e36e40a9eb615947efe15b81ff9cc615107ea44d97d9bb  ./9013-PCI-DPC-only-enumerate-DPC-on-AER-capable-ports.patch
56642faeea57ba2777ec43a109b5bc2d4790d9e3ddeb8c9cfe434ea4ad985ed7  ./9101-integrity-T2-cert-skip-is-info-not-error.patch
4c1344f50feca82c343c9afeb4e8100eea39096f940a8d333b6025f950d17c72  ./9102-bluetooth-btbcm-identify-BCM4364B3-and-quiet-T2-rom-patchram.patch
288c8ba508ae554d40ba993edd747966f5b80e6b672e53cb8ef80580dd0468ed  ./9503-wifi-brcmfmac-handle-missing-D3-ACK-on-BCM4377-T2-Macs.patch
dddce91f2e9fa2a0122ce20aa0be21e56bb38ada9568ed6e35caea9eada545a3  ./9504-HID-apple-touchbar-avoid-nested-runtime-PM-in-PM-callbacks.patch
86fad982510813a92ec6e562b35a12a6c2c09c4959759cb665996aa1ab67a3ff  ./9506-wifi-brcmfmac-map-RX-packet-IDs-bidirectional.patch
88a535b80bc0aca6174ed6d7cba65b8b41a4cad2a085fa5af67db6df4dad6498  ./9508-platform-x86-asus-wmi-narrow-ENODEV-fan_curve.patch
R295
)
# Since the 7.3.5 line (operator 2026-11-20) every 7.3.x kernel builds from
# patches/7.3/series; only trees older than 7.3 (7.2.x and below) select the
# flat patches/*.patch line.
check "a 7.3.1 kernel selects the 7.3 series" "7.3" "$(t2_series_for_kernel "${PATCHES}" 7.3.1)"
check "a 7.2.0 kernel selects the flat line" "flat" "$(t2_series_for_kernel "${PATCHES}" 7.2.0)"
flat=$(t2_resolve_series "${PATCHES}" flat)
platform_patch=1004-Add-Apple-T2-platform-modules.patch
check "the flat line includes the T2 platform modules" "${PATCHES}/${platform_patch}" \
  "$(grep '/1004-' <<<"${flat}")"
check "the r295 patches retain their names, order and SHA-256 hashes" "${R295_SERIES}" \
  "$(grep -vE "/(1004|9510|9601|9602|9603|9604)-" <<<"${flat}" | listing)"
check "the flat line never reads a subdirectory" "0" "$(grep -c '/7\.4/' <<<"${flat}")"
check "the 7.3 line ends with the Thunderbolt port, hardening and takeover patches" "9601 9602 9603 9604" \
  "$(t2_resolve_series "${PATCHES}" 7.3 | tail -n 4 | sed 's#.*/##' | cut -c1-4 | paste -sd ' ' -)"
# 4003 is upstream only from v7.4-rc1; the 7.3 line must carry it, between the
# two patches it was written against, or hid-apple keeps the T2 trackpad.
check "the 7.3 line carries 4003 between 4001 and 4004" "4001 4003 4004" \
  "$(t2_resolve_series "${PATCHES}" 7.3 | sed 's#.*/##' | cut -c1-4 | grep -E '^400[0-9]$' | paste -sd ' ' -)"
# 5001 and 9504 are upstream only from v7.4-rc1; 9510 is not upstream. The 7.3
# stable tree has none of them, so the 7.3 line must carry them.
s73=$(t2_resolve_series "${PATCHES}" 7.3)
for n in 5001 9504 9510; do
  check "the 7.3 line carries the shared ${n}" "1" "$(grep -c "^${PATCHES}/${n}-" <<<"${s73}")"
done
check "5001 comes before 9504 (both change hid-appletb-kbd.c)" "5001 9504" \
  "$(sed 's#.*/##' <<<"${s73}" | cut -c1-4 | grep -E '^(5001|9504)$' | paste -sd ' ' -)"
check "the 7.3 line does not carry 5002 (in v7.3.10)" "0" "$(grep -c '/5002-' <<<"${s73}")"
ids='^\+.*\{ 0x(3032|305b), "BCM4364B3"'
check "the 7.3 line names both BCM4364B3 subversions, like 7.4" "2/2" \
  "$(grep -cE "${ids}" "$(grep '/9102-' <<<"${s73}")")/$(grep -cE "${ids}" "${PATCHES}"/7.4/9102-*.patch)"
check "the 7.3 line shares the T2 platform module patch" "${PATCHES}/${platform_patch}" \
  "$(t2_resolve_series "${PATCHES}" 7.3 | grep '/1004-')"

echo "# 7.4 line"
check "a 7.4.0-rc1 kernel selects the 7.4 series" "7.4" "$(t2_series_for_kernel "${PATCHES}" 7.4.0-rc1)"
check "a 7.4.2 kernel selects the 7.4 series" "7.4" "$(t2_series_for_kernel "${PATCHES}" 7.4.2)"
if s74=$(t2_resolve_series "${PATCHES}" 7.4); then r=ok; else r=fail; fi
check "the 7.4 series resolves" "ok" "${r}"
nums=$(sed 's#.*/##' <<<"${s74}" | cut -c1-4 | tr '\n' ' ' | sed 's/ $//')
# Per-rc expectations. tools/t2-rebase-rc.sh stops here when an rc drops or
# ports a patch; update these three lists from docs/PATCHES-7.4-<tag>-STATUS.md.
# (docs/RC-REBASE-RUNBOOK.md, step "after the tool".)
EXPECT_74_ORDER="1001 1002 1003 1004 2008 2009 2010 4001 4004 6001 6002 6003 7001 7002 7101 7102 7103 7104 7105 7106 7107 8001 8002 8003 9001 9002 9014 9101 9102 9103 9503 9006 9508 9601 9602"
EXPECT_74_ABSENT="4003 5001 5002 9504 9506 9010 9011 9013"
EXPECT_74_PORTS="2008 4001 4004 7002 7101 7102 7103 7104 7105 7106 7107 8002 8003 9014 9102 9103 9503 9006"
check "7.4 series order" "${EXPECT_74_ORDER}" "${nums}"
check "the 7.4 line shares the T2 platform module patch" "${PATCHES}/${platform_patch}" \
  "$(grep '/1004-' <<<"${s74}")"
for n in ${EXPECT_74_ABSENT}; do
  check "${n} is not in the 7.4 series" "0" "$(grep -c "/${n}-" <<<"${s74}")"
done
for n in ${EXPECT_74_PORTS}; do
  check "${n} is the 7.4 port" "1" "$(grep -c "/7\.4/${n}-" <<<"${s74}")"
done
n_ports=$(wc -w <<<"${EXPECT_74_PORTS}")
n_all=$(wc -w <<<"${EXPECT_74_ORDER}")
n_sinty=2   # 9601/9602 live in patches/7.4/ but are local additions, not 7.3 shared files
check "the other $((n_all - n_ports - n_sinty)) entries are the shared 7.3 files" "$((n_all - n_ports - n_sinty))" "$(grep -vc '/7\.4/' <<<"${s74}")"
check "every 7.4 port file is listed in the series" \
  "$(cd "${PATCHES}/7.4" && ls -1 -- *.patch | LC_ALL=C sort | tr '\n' ' ')" \
  "$(grep '/7\.4/' <<<"${s74}" | sed 's#.*/##' | LC_ALL=C sort | tr '\n' ' ')"
w71=$(cat "${PATCHES}"/7.4/710[1-7]-*.patch)
check "7.4: 7101-7107 keep the posted v2 subjects and sign-offs" "7/7/8" \
  "$(grep -c '^Subject: \[PATCH v2 [1-7]/7\]' <<<"${w71}")/$(grep -c '^Signed-off-by: Lukas Wunner <lukas@wunner.de>$' <<<"${w71}")/$(grep -c '^Signed-off-by: ' <<<"${w71}")"
check "7.4: 9006 gates the ARP/ND offload skip on the BCM4364 chip id" "yes" \
  "$(grep -qF 'if (enable && ifp->drvr->bus_if->chip == BRCM_CC_4364_CHIP_ID) {' "${PATCHES}/7.4/9006-"*.patch && echo yes || echo no)"
f2010=$(grep '/2010-' <<<"${s74}")
f9001=$(grep '/9001-' <<<"${s74}")
check "7.4: 2010 carries apple_t2_present" "yes" "$(grep -qF apple_t2_present "${f2010}" && echo yes || echo no)"
check "7.4: 9001 carries zalloc_cpumask_var" "yes" "$(grep -qF zalloc_cpumask_var "${f9001}" && echo yes || echo no)"
check "7.4: 9503 keeps the T2 quirk ahead of the upstream WoWL check" "yes" \
  "$(grep -qF 'if (devinfo->wowl_enabled) {' "${PATCHES}/7.4/9503-"*.patch && grep -qF 'brcmf_pcie_quirk_no_d3_ack(devinfo->pdev)' "${PATCHES}/7.4/9503-"*.patch && echo yes || echo no)"
check "7.4: 4001 is rebased on the upstream 4003 check (context, not added)" "yes/0" \
  "$(grep -qF "$(printf ' \tif (quirks & APPLE_IGNORE_MOUSE && hdev->type == HID_TYPE_USBMOUSE)')" "${PATCHES}/7.4/4001-"*.patch && echo yes || echo no)/$(grep -c '^+.*APPLE_IGNORE_MOUSE' "${PATCHES}/7.4/4001-"*.patch)"

echo "# resolver rejects broken series"
T=$(mktemp -d "${TMPDIR:-/var/tmp}/series-lines.XXXXXX") || exit 1
trap 'rm -rf "${T}"' EXIT
mkdir -p "${T}/p/9.9"
: >"${T}/p/0001-a.patch"
printf '0001-a.patch\n0002-missing.patch\n' >"${T}/p/9.9/series"
check "missing entry fails" "fail" "$(t2_resolve_series "${T}/p" 9.9 >/dev/null 2>&1 && echo ok || echo fail)"
printf '../0001-a.patch\n' >"${T}/p/9.9/series"
check "entry outside patches/ fails" "fail" "$(t2_resolve_series "${T}/p" 9.9 >/dev/null 2>&1 && echo ok || echo fail)"
printf '0001-a.patch\n0001-a.patch\n' >"${T}/p/9.9/series"
check "duplicate entry fails" "fail" "$(t2_resolve_series "${T}/p" 9.9 >/dev/null 2>&1 && echo ok || echo fail)"
printf '# only a comment\n\n' >"${T}/p/9.9/series"
check "empty series fails" "fail" "$(t2_resolve_series "${T}/p" 9.9 >/dev/null 2>&1 && echo ok || echo fail)"
check "unknown line fails" "fail" "$(t2_resolve_series "${T}/p" 8.8 >/dev/null 2>&1 && echo ok || echo fail)"
printf '0001-a.patch # trailing comment\n' >"${T}/p/9.9/series"
check "comment after an entry is ignored" "$(cd "${T}/p" && pwd)/0001-a.patch" "$(t2_resolve_series "${T}/p" 9.9 2>/dev/null)"

printf '\n%s passed, %s failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
