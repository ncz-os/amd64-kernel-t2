# patches/7.4 on v7.4-rc5 (2026-11-29T22:48:43Z)

- kernel: v7.4-rc5 = fe6ff8d5d675c01793b9f051d16055dd4aa75244
- packaging base: origin/hv/lane-a-t2-rc5-ports-20261129 = d5a81df47cb9b05f3f0bafb47d2c33f79db91a54
- apply: series order, patch -p1 -F0 (as build.sh)
- produced series: 32 entries (32 evaluated, 0 dropped as upstreamed), patch_list_sha256 c97238184b44ad56767f4311f1438808b2cc1af0e7e9733ab5c4b1236268cbb1

| # | entry | status | detail |
|---|---|---|---|
| 1001 | 1001-Add-t2bce-driver-stack.patch | clean |  |
| 1002 | 7.4/1002-Integrate-t2bce-driver-stack.patch | clean |  |
| 1003 | 1003-t2bce-ave-handle-ERR_PTR-core-device.patch | clean |  |
| 2008 | 7.4/2008-i915-4-lane-quirk-for-mbp15-1.patch | clean |  |
| 2009 | 2009-apple-gmux-allow-switching-to-igpu-at-probe.patch | offset | offsets 386,-4,1 |
| 2010 | 2010-vga-switcheroo-keep-boot-gpu-guard-on-non-t2-apple.patch | offset | offsets -2,-2 |
| 4001 | 7.4/4001-asahi-trackpad.patch | offset | offsets 2,2,1,1,1,1,1,1,1,1,1,1,1,1,1 |
| 4004 | 7.4/4004-HID-magicmouse-Add-support-for-trackpads-found-on-T2.patch | offset | offsets 4,4,4,4,4,4,4,4,4 |
| 6001 | 6001-drm-amd-pm-Fix-boot-problems-in-5300.patch | offset | offsets -61 |
| 6002 | 6002-drm-amd-pm-defer-UCLK-DPM-on-Apple-0218.patch | clean |  |
| 6003 | 6003-drm-amd-pm-suppress-CG_TACH-on-Apple-T2-panel-Navi14.patch | offset | offsets -2 |
| 7001 | 7001-drm-i915-fbdev-Discard-BIOS-framebuffers-exceeding-h.patch | offset | offsets 1 |
| 7002 | 7.4/7002-SMU-Add-Lower-power-limits-to-NAVI14-Apple-macs.patch | offset | offsets 45,45 |
| 7101 | 7.4/7101-PCI-DPC-Avoid-access-to-non-existent-AER-capability.patch | clean |  |
| 7102 | 7.4/7102-PCI-DPC-Reinstate-support-for-AER-incapable-ports.patch | clean |  |
| 7103 | 7.4/7103-PCI-ERR-Clear-error-status-bits-more-selectively.patch | offset | offsets -15,-15 |
| 7104 | 7.4/7104-PCI-ERR-Avoid-stale-error-status-bits-on-recovery-failure.patch | clean |  |
| 7105 | 7.4/7105-PCI-AER-Drop-AER-native-check-from-handles_cxl_errors.patch | clean |  |
| 7106 | 7.4/7106-PCI-AER-Move-AER-capability-check-out-of-pcie_aer_is_native.patch | offset | offsets -15 |
| 7107 | 7.4/7107-PCI-AER-Enable-baseline-capability-error-reporting.patch | offset | offsets -1,-15,-15,-15 |
| 8001 | 8001-Add-APFS-driver.patch | clean |  |
| 8002 | 7.4/8002-Necessary-modifications-to-build-APFS-with-the-kerne.patch | clean |  |
| 8003 | 7.4/8003-apfs-fix-the-build-for-Linux-7.4.patch | clean |  |
| 9001 | 9001-ACPI-x86-Apple-T2-systems-need-early-CPU-offlining.patch | clean |  |
| 9002 | 9002-Bluetooth-hci_event-strip-Broadcom-vendor-bits-from-adv-type.patch | offset | offsets 256 |
| 9014 | 7.4/9014-ACPI-x86-utils-treat-unused-URT2-on-MacBookPro16-1-as-not-present.patch | clean |  |
| 9101 | 9101-integrity-T2-cert-skip-is-info-not-error.patch | clean |  |
| 9102 | 7.4/9102-bluetooth-btbcm-identify-BCM4364B3-and-quiet-T2-rom-patchram.patch | clean |  |
| 9103 | 7.4/9103-Bluetooth-hci_bcm-skip-no-op-early-baudrate-change.patch | clean |  |
| 9503 | 7.4/9503-wifi-brcmfmac-handle-missing-D3-ACK-on-BCM4377-T2-Macs.patch | clean |  |
| 9006 | 7.4/9006-wifi-brcmfmac-keep-ARP-and-ND-offload-off-on-the-BCM4364.patch | clean |  |
| 9508 | 9508-platform-x86-asus-wmi-narrow-ENODEV-fan_curve.patch | offset | offsets 23 |
- tests/series_lines_test.sh: PASS (49 passed, 0 failed)
- tests/patch_set_test.sh: PASS (59 passed, 0 failed)
- tests/series_apply_test.sh on v7.4-rc5: PASS (15 passed, 0 failed)
