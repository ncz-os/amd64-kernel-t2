# patches/7.4 on v7.4-rc2 (2026-11-15T02:07:20Z)

- kernel: v7.4-rc2 = 7475ea8b58616b33c04afb976cf0fbaad9dd63fb
- packaging base: hv/lane-a-t2-74-rc2-ports-20261115 = 9b85cf1c7a7606f9947da105ed6d5f7d1aa3ec7f
- apply: series order, patch -p1 -F0 (as build.sh)
- produced series: 25 entries (26 evaluated, 1 dropped as upstreamed), patch_list_sha256 b49d7388f5f94e46e289e996be20de2c83432acd0c2db91c2de90174f68ac0f6

| # | entry | status | detail |
|---|---|---|---|
| 1001 | 1001-Add-t2bce-driver-stack.patch | clean |  |
| 1002 | 1002-Integrate-t2bce-driver-stack.patch | offset | offsets -2,-1 |
| 1003 | 1003-t2bce-ave-handle-ERR_PTR-core-device.patch | clean |  |
| 2008 | 7.4/2008-i915-4-lane-quirk-for-mbp15-1.patch | clean |  |
| 2009 | 2009-apple-gmux-allow-switching-to-igpu-at-probe.patch | offset | offsets 386,-4,1 |
| 2010 | 2010-vga-switcheroo-keep-boot-gpu-guard-on-non-t2-apple.patch | offset | offsets -2,-2 |
| 4001 | 7.4/4001-asahi-trackpad.patch | clean |  |
| 4004 | 7.4/4004-HID-magicmouse-Add-support-for-trackpads-found-on-T2.patch | offset | offsets 4,4,4,4,4,4,4,4,4 |
| 6001 | 6001-drm-amd-pm-Fix-boot-problems-in-5300.patch | offset | offsets -61 |
| 6002 | 6002-drm-amd-pm-defer-UCLK-DPM-on-Apple-0218.patch | clean |  |
| 6003 | 6003-drm-amd-pm-suppress-CG_TACH-on-Apple-T2-panel-Navi14.patch | offset | offsets -2 |
| 7001 | 7001-drm-i915-fbdev-Discard-BIOS-framebuffers-exceeding-h.patch | clean |  |
| 8001 | 8001-Add-APFS-driver.patch | clean |  |
| 8002 | 7.4/8002-Necessary-modifications-to-build-APFS-with-the-kerne.patch | clean |  |
| 8003 | 7.4/8003-apfs-fix-the-build-for-Linux-7.4.patch | clean |  |
| 9001 | 9001-ACPI-x86-Apple-T2-systems-need-early-CPU-offlining.patch | clean |  |
| 9002 | 9002-Bluetooth-hci_event-strip-Broadcom-vendor-bits-from-adv-type.patch | offset | offsets 237 |
| 9013 | 9013-PCI-DPC-only-enumerate-DPC-on-AER-capable-ports.patch | clean |  |
| 9014 | 7.4/9014-ACPI-x86-utils-treat-unused-URT2-on-MacBookPro16-1-as-not-present.patch | clean |  |
| 9101 | 9101-integrity-T2-cert-skip-is-info-not-error.patch | clean |  |
| 9102 | 7.4/9102-bluetooth-btbcm-identify-BCM4364B3-and-quiet-T2-rom-patchram.patch | clean |  |
| 9103 | 7.4/9103-Bluetooth-hci_bcm-skip-no-op-early-baudrate-change.patch | clean |  |
| 9503 | 7.4/9503-wifi-brcmfmac-handle-missing-D3-ACK-on-BCM4377-T2-Macs.patch | clean |  |
| 9506 | 9506-wifi-brcmfmac-map-RX-packet-IDs-bidirectional.patch | upstreamed | reverse-applies on v7.4-rc2; upstream 7ed5dce55fa8 |
| 9006 | 7.4/9006-wifi-brcmfmac-keep-ARP-and-ND-offload-off-on-the-BCM4364.patch | clean |  |
| 9508 | 9508-platform-x86-asus-wmi-narrow-ENODEV-fan_curve.patch | offset | offsets 23 |
- tests/series_lines_test.sh: PASS (38 passed, 0 failed)
- tests/patch_set_test.sh: PASS (59 passed, 0 failed)
- tests/series_apply_test.sh on v7.4-rc2: PASS (12 passed, 0 failed)
