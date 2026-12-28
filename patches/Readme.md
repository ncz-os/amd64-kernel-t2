Patches in this directory are applied, in filename order, by `build.sh`
against the kernel tree (`patch -p1`). The unified 7.3.0-final series is
exactly these 26 files (the reviewed 24-patch final series plus the
driver-warning patches 6003 and 9508); `tests/patch_set_test.sh` fails on any addition or
removal and `tests/series_apply_test.sh` checks that they apply to the real
source with zero fuzz.

This is the 7.3.0-final line (branch `fix/t2-7.3.0-final-pin-20261019`),
branched from the r2 rc7 series: 7.3.0 final (tag `v7.3`, commit
`c03c1a14507d`) was released upstream 2026-10-18. Every patch was verified
against the final tree first: 23/24 apply with zero fuzz, and **9011** is
empty on final because its exact text landed upstream as `7209846a16`
("PCI/AER: Keep ANFE masked on Apple T2 Secure Enclave") in the
v7.3-rc7..v7.3 window. Rebased, 9011 is dropped into `../held/` (like 9012
was dropped for `4d0e27041185`) and `build.sh` refuses a stale 9011 in
patches/ instead of force-applying it.

| Patch | Origin | Purpose |
|---|---|---|
| 1001, 1002 | t2linux | t2bce driver stack (keyboard, trackpad, touch bar, audio over the T2) |
| 1003 | local (upstream-ready for t2linux) | t2bce_ave: handle the ERR_PTR from `t2bce_core_device_get()` (was 9505 on a fix branch; renumbered, 9505 is the held PSR patch) |
| 2008 | t2linux | i915 4-lane quirk, MacBookPro15,1 |
| 2009 | t2linux | apple-gmux: switch to the iGPU at probe (drops the boot-GPU guard so both GPUs wait for the gmux on T2) |
| 2010 | local (r2, cyclops fix 2026-10-12) | vga_switcheroo: keep the boot-GPU guard where no gmux handler really arrives. Scopes the 2009 relaxation to T2 (Apple T2 bridge `106b:1801`, `apple_t2_present()`) and restores the upstream `pdev != vga_default_device()` guard elsewhere. Fixes Macmini5,1 (APP000B present, gmux non-functional) where i915 deferred forever: no `/dev/dri`, greetd skipped, headless with no error. |
| 4001, 4003, 4004 | t2linux | Apple trackpad (asahi) and T2 trackpad support |
| 5001 | t2linux | appletb-kbd: Fn double-press switches the default layer |
| 5002 | t2linux (verbatim) | appletbdrm suspend/resume (touch bar stays alive across suspend) |
| 6001 | t2linux | amd/pm: Navi14 0x0219 (5300M) boot fix |
| 6002, 7001 | local, 7.3 ports (ec7085b) | amd/pm UCLK DPM defer on Apple 0218; i915 fbdev discards mismatched BIOS framebuffers |
| 6003 | local (followup/driver-warning-fixes-20261008) | amd/pm: narrow `dev_warn_once` in `smu_v11_0_get_fan_speed_rpm()` for the Apple T2 panel Navi 14 IDs already handled by 6001 (106b:0219) and 6002 (106b:0218 rev 0x41 and 106b:0210 rev 0x43). CG_TACH_STATUS reads 0 by design on these IDs (no on-board fan PWM/tach; SMC owns chassis cooling). Other Navi 14 / non-Apple hardware keeps the upstream warning. Not in 7.3.0-2 or earlier builds. |
| 8001, 8002 | t2linux | APFS |
| 9001 | t2linux, locally corrected | Apple T2 early CPU offlining for suspend (owns CPU offline; the t2smp DKMS module is dropped). Zero-initialized ownership mask, `device_hotplug_lock`, restore on the `PM_SUSPEND_PREPARE` rollback path. Andre Eikmeyer's authorship and sign-off kept. |
| 9002 | t2linux | Bluetooth: strip Broadcom vendor bits from the advertising type |
| ~~9011~~ | local (same text as t2linux linux-t2-patches PR 70) | **Held on the final line.** PCI/AER: do not unmask ANFE on the Apple T2 SEP (106b:1802) — the `no_aer_anfe` bit + `quirk_no_aer_anfe` via `DECLARE_PCI_FIXUP_EARLY`. Its exact text is upstream `7209846a16`, already in the v7.3-final base, so rebased it is empty: it moves to `../held/` and the final build relies on the in-tree quirk. On the rc7 line it is still applied (kept **in place of** the plain 9010 revert, whose Wunner `79c168e2aa95` base is already in v7.3-rc7). |
| 9013 | local (cherry-picked from `fix/t2-dpc-spurious-probe-20261011`) | PCI/DPC: enumerate DPC only on ports with an AER capability, silencing the spurious `dpc ... -524` probe error on T2 Cannon Lake PCH root ports that have DPC but no AER. |
| 9101 | local (cherry-picked from `fix/t2-quiet-benign-20261011`) | integrity: demote the T2 Secure Boot Cert-skip `pr_err` to `pr_info` (the skip is the designed path on T2 firmware). |
| 9102 | local (cherry-picked from `fix/t2-quiet-benign-20261011`) | Bluetooth btbcm: identify BCM4364B3 (subver `0x3032`) and demote the `brcm/BCM.hcd` ROM-patchram miss to `pr_info` on the Apple-T2 DMI set. |
| 9503 | local | brcmfmac: missing D3 ACK on BCM4377 T2 Macs |
| 9504 | local | appletb-kbd: no nested runtime PM in PM callbacks |
| 9506 | local (upstream fix pending) | brcmfmac: map the msgbuf RX packet IDs `DMA_BIDIRECTIONAL` again. Upstream `f0ba5fd51ff2` (v7.3-rc1) mapped them `DMA_FROM_DEVICE`; the BCM4364 firmware reads posted RX buffers, so with VT-d translation every read faulted ("PTE Read access is not set") and the firmware crash-looped. Verified on MacBookPro16,1 with `intel_iommu=on`: 0 faults in 15 min / 7.25 GB. Drop once upstream carries a fix. |
| 9508 | local (followup/driver-warning-fixes-20261008) | platform/x86: asus-wmi: narrow `pr_warn` to `pr_debug` only on `-ENODEV` in `fan_curve_get_factory_default()`. Follows the spirit of upstream commit `9af7fddef448d649fa1332d86a14465a1d1fafe3` (Armandas Kvietkus, for-next) while keeping `pr_warn` for every non-ENODEV error so real WMI faults and the user-requested case 3 path remain visible. Resolves LAPTOP-B `asus_wmi: fan_curve_get_factory_default (0x00110032) failed: -19` boot noise. Not in 7.3.0-2 or earlier builds. |
| 9601 | KaiT2en | Apple T2 Thunderbolt runtime power and tunnel ordering links |
| 9602 | local | Gate runtime D3 and harden PCI config access, firmware sequencing and teardown |
| 9603 | local | Take over Titan Ridge root ports whose only PCIe port service is bandwidth control, and log why a matching port is left with pcieport |
| 9604 | local | Bind t2smc only when the T2 bridge (106b:1801) is present and applesmc only when it is not, so both can be built and older Macs get fan control |

Not applied:

- Held in `../held/` (reasons in `../held/README.md`): **9507** (HDA
  direct-complete, no Apple gate, unsound fallback).
- Dropped on the rc7 line: **9010** (plain revert of `eddba19b8b5f`), no
  longer needed because Wunner `79c168e2aa95` is in the v7.3-rc7 base; the
  narrow quirk **9011** replaces it. 9010 stays only in the rescue line
  `release/aer9010-t2-ncz-20261008` (`build.sh` refuses it here).
- Dropped on the rc7 line: **9012** (nouveau `gsp->rm`), already upstream as
  `4d0e27041185` in v7.3-rc7.
- Dropped on the final line (held, not deleted): **9011** (SEP ANFE quirk),
  already upstream as `7209846a16` in v7.3 final (merged in the
  v7.3-rc7..v7.3 window, v7.3 tag `c03c1a14507d`). Rebased onto final the
  patch is empty; the quirk is in-tree. `build.sh` refuses a stale 9011 in
  patches/ on this line.
- Upstream in 7.3: 7002 (`a5be7ad8f5f0`, v7.3-rc1).
- Retired: applesmc 3001-3009 (the t2smc DKMS module owns the SMC; build.sh
  fails if `CONFIG_SENSORS_APPLESMC` is enabled).
- Not ported: 7003 (iMac 5K; no test hardware). Linux 7.3 has no
  `imac5k_table[]` of its own; the table, and its missing `{ }` sentinel,
  exist only inside t2linux's 7003 patch, so nothing of it is built here.
- Not joining: 9003 (Titan Ridge xhci PME; Thunderbolt is off by default on
  T2).

Held patches do not appear here, so the applied numbering is allowed to
skip. Do not renumber around a gap.
