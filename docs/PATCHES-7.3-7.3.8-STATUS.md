# patches/7.3 on v7.3.8 (2026-12-06T16:15:28Z)

- kernel: v7.3.8 = 5c986616994475d0e5f56f22dfddd2fadcd2c07b
- packaging base: origin/hv/lane-a-t2-737-port-20261130 = 0e725fe34c3ca883ef4c75c06f6781dfffc1bd60
- apply: series order, patch -p1 -F0 (as build.sh)
- produced series: 31 entries (31 evaluated, 0 dropped as upstreamed), patch_list_sha256 28d3a5836702fac73555b5ad21ce1d57d2b1e7b79202d565b1ccc6857973e019

| # | entry | status | detail |
|---|---|---|---|
| 1001 | 1001-Add-t2bce-driver-stack.patch | clean |  |
| 1002 | 1002-Integrate-t2bce-driver-stack.patch | clean |  |
| 1003 | 1003-t2bce-ave-handle-ERR_PTR-core-device.patch | clean |  |
| 2008 | 7.4/2008-i915-4-lane-quirk-for-mbp15-1.patch | offset | offsets -35 |
| 2009 | 2009-apple-gmux-allow-switching-to-igpu-at-probe.patch | offset | offsets 341,-2 |
| 2010 | 2010-vga-switcheroo-keep-boot-gpu-guard-on-non-t2-apple.patch | clean |  |
| 4001 | 4001-asahi-trackpad.patch | offset | offsets -4,-4,5,5,13,16,5,13,16,3,5,5,5,13,16,16,4,4,4,26,4,4,4,4,4,4,4,4,4,4,4,4,4,4,4,4,4,4,4,4,4,46,2,46,2,10,2 |
| 4004 | 4004-HID-magicmouse-Add-support-for-trackpads-found-on-T2.patch | offset | offsets 4,4,4,4,4,4,4,4,4 |
| 6001 | 6001-drm-amd-pm-Fix-boot-problems-in-5300.patch | offset | offsets -59 |
| 6002 | 6002-drm-amd-pm-defer-UCLK-DPM-on-Apple-0218.patch | clean |  |
| 6003 | 6003-drm-amd-pm-suppress-CG_TACH-on-Apple-T2-panel-Navi14.patch | clean |  |
| 7001 | 7001-drm-i915-fbdev-Discard-BIOS-framebuffers-exceeding-h.patch | offset | offsets 1 |
| 7002 | 7.4/7002-SMU-Add-Lower-power-limits-to-NAVI14-Apple-macs.patch | offset | offsets 45,45 |
| 7101 | 7.4/7101-PCI-DPC-Avoid-access-to-non-existent-AER-capability.patch | clean |  |
| 7102 | 7.4/7102-PCI-DPC-Reinstate-support-for-AER-incapable-ports.patch | clean |  |
| 7103 | 7.3/7103-PCI-ERR-Clear-error-status-bits-more-selectively.patch | offset | offsets -15,-15 |
| 7104 | 7.4/7104-PCI-ERR-Avoid-stale-error-status-bits-on-recovery-failure.patch | clean |  |
| 7105 | 7.4/7105-PCI-AER-Drop-AER-native-check-from-handles_cxl_errors.patch | clean |  |
| 7106 | 7.3/7106-PCI-AER-Move-AER-capability-check-out-of-pcie_aer_is_native.patch | offset | offsets -15 |
| 7107 | 7.4/7107-PCI-AER-Enable-baseline-capability-error-reporting.patch | offset | offsets -1,-15,-36,-36 |
| 8001 | 8001-Add-APFS-driver.patch | clean |  |
| 8002 | 8002-Necessary-modifications-to-build-APFS-with-the-kerne.patch | clean |  |
| 9001 | 9001-ACPI-x86-Apple-T2-systems-need-early-CPU-offlining.patch | clean |  |
| 9002 | 9002-Bluetooth-hci_event-strip-Broadcom-vendor-bits-from-adv-type.patch | offset | offsets 233 |
| 9014 | 7.4/9014-ACPI-x86-utils-treat-unused-URT2-on-MacBookPro16-1-as-not-present.patch | clean |  |
| 9101 | 9101-integrity-T2-cert-skip-is-info-not-error.patch | clean |  |
| 9102 | 9102-bluetooth-btbcm-identify-BCM4364B3-and-quiet-T2-rom-patchram.patch | clean |  |
| 9103 | 7.4/9103-Bluetooth-hci_bcm-skip-no-op-early-baudrate-change.patch | clean |  |
| 9503 | 9503-wifi-brcmfmac-handle-missing-D3-ACK-on-BCM4377-T2-Macs.patch | clean |  |
| 9006 | 7.4/9006-wifi-brcmfmac-keep-ARP-and-ND-offload-off-on-the-BCM4364.patch | clean |  |
| 9508 | 9508-platform-x86-asus-wmi-narrow-ENODEV-fan_curve.patch | offset | offsets 25 |
- tests/series_lines_test.sh: PASS (48 passed, 0 failed)
- tests/patch_set_test.sh: PASS (59 passed, 0 failed)
- tests/series_apply_test.sh on v7.3.8: PASS (15 passed, 0 failed)
