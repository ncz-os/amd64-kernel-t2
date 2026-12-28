# amd64 T2 patch series for Linux 7.4 (base v7.4-rc1)

Base: torvalds tag v7.4-rc1 = 6628e7d4c6b25c8d18f1345e3a20d21829aae7e4.
Series: `patches/7.4/series`, 23 patches, applied in that order with
`patch -p1 -F0`. 18 entries are the shared 7.3.1 files, byte-identical. Four are
ports and one (8003) is a new 7.4-only build fix. All five live in
`patches/7.4/`. The 7.3.x line is unchanged: a 7.3 kernel
still gets the flat `patches/*.patch` set, the same 26 files with the same
sha256 sums as 7.3.1-r295 (`tests/series_lines_test.sh` checks this).

`build.sh` picks the line from the cloned kernel (`make kernelversion`) through
`scripts/t2-series.sh`. `T2_SERIES` overrides that. The 7.4-rc1 build:

    KERNEL_VERSION=7.4-rc1 KERNEL_REF=v7.4-rc1 REQUIRE_PRERELEASE=1 PKGREL=1 \
    CONFIG=ubuntu KERNEL_REPOSITORY=<torvalds tree or a file:// mirror with the tag> ./build.sh

## How each decision was made

Every patch was applied in series order to a pristine v7.4-rc1 tree with
`-F0`. Every patch that failed, or that touches a file upstream changed between
v7.3.1 and v7.4-rc1, was checked against the upstream commit itself. The
earlier analysis applied each patch on its own. Run that way, 1003, 2010 and
4004 fail only because they depend on 1001/1002, 2009 and 4001. In series order
they apply cleanly.

## Dropped: upstream in v7.4-rc1

| Patch | Upstream | Evidence |
|---|---|---|
| 4003 HID: apple: ignore the trackpad on T2 Macs | 87d9c42eccfe | Same +/- lines as our patch. |
| 5001 HID: appletb-kbd: switch default layer on Fn double press | efd9e785c8e2 | Same feature, same `double_press_switch_time` parameter, same `appletb_switch_mode()`. Upstream adds a `> 0` test, so a negative value now disables the feature instead of acting as a huge interval. Nothing is left as a delta. |
| 5002 drm/appletbdrm: suspend and resume | 6f6a6b9ae0b4 | Upstream is a superset: our hunks plus `reset_resume`. |
| 9504 HID: apple-touchbar: avoid nested runtime PM | 2dc4e4317684 | Same +/- lines; reverse-applies cleanly. |

## Ported (rebased onto v7.4-rc1 sources)

| Patch | What changed upstream | Port |
|---|---|---|
| 4001 asahi-trackpad (20 sub-commits) | 87d9c42eccfe (upstream 4003) put an `APPLE_IGNORE_MOUSE` early return in `apple_probe()`, where sub-commits 0005 and 0007 add code. | Only 0005 and 0007 change. The SPI/HOST bus check stays first, then the upstream IGNORE_MOUSE check, then the fnmode-ignore block: the same order 7.3 had with 4001 + 4003 applied. The other 18 sub-commits apply unchanged (line offsets only). The upstream magicmouse NULL check (5b66b65cfd6f) survives the magicmouse rework intact in `magicmouse_event()`. |
| 8002 APFS build integration | e36781a626b2 removed bfs, which was in the fs/Kconfig context. | `source "fs/apfs/Kconfig"` stays right after hfsplus. The fs/Makefile and fs/apfs hunks are unchanged. |
| 9102 btbcm BCM4364B3 | c5b9532d041b added BCM4384A0/B0 to `bcm_uart_subver_table`, which was the hunk context. | Entry 0x3032 is appended after the new entries; no subver collision. The DMI rename and the ROM-patchram message hunks are unchanged. |
| 8001 APFS driver (applies unchanged), new 8003 | 8001 applies cleanly but does not compile on 7.4. Three upstream changes break it: the const `struct mnt_idmap` port of every inode/xattr/fileattr op (merge 0f30047dc8), the removal of `page_buffers()` (effd0cf5f5), and the removal of `bh->b_page` (1aeacc2cbf). linux-apfs-rw upstream (cb9c0a0, 2026-10-30) has no 7.4 fix. | 8003 (7.4 only, applied after 8002) makes the idmap argument const in every APFS op and prototype. It uses `folio_buffers(page_folio(page))`, the same replacement md got, and `bh->b_folio`, which was a union with `b_page` on 7.3. 8001 stays byte-identical to the 7.3 file. The first full build stopped in fs/apfs/file.c with no compile error anywhere else. With 8003, `make fs/apfs/` builds with 0 warnings. |
| 9503 brcmfmac missing D3 ACK on BCM4377 | 6f88e6ebdc1a: on a missing D3 ACK, suspend now continues when WoWL is off and fails with -EIO only when WoWL is armed. | Our quirk is still needed, now as a delta. Upstream does not mask the mailbox interrupt, and `brcmf_pcie_pm_leave_D3()` chooses hot resume when `intmask != 0`. If the BCM4377 keeps power across suspend, that means a D0 handshake with a chip that never acked D3. The quirk masks the interrupt, which forces the cold reprobe path. It also keeps the 7.3 behaviour of continuing with WoWL armed. So the quirk branch runs before the new WoWL test, and other hardware gets the upstream behaviour. |
| 6002 defer UCLK DPM on Apple Navi 14 (v7.4 final) | ecdd53ec5011 (stable, in v7.4 after rc7) adds `navi14_use_trained_uclk_levels()` for 106b:020f and 106b:0210: their pptable lists UCLK levels the VBIOS did not train, and the SMU hangs on the switch to level 2. That is the same hang 6002 works around, and its new function sits in the hunk context of 6002. | 6002 now matches only 106b:0218 rev 0x41 (iMac); 0x0210 rev 0x43 (MacBookPro16,1 5300M) is left to the upstream fix, so no board runs both. The check helper moved after the upstream function. Hardware test on LAPTOP-C (0x0210 rev 0x43): boot, UCLK levels in `pp_dpm_mclk`, dGPU load. 0x0218 is untested: no 0x0218 machine in the fleet; whether the upstream fix alone covers it is open. |

## Kept unchanged (the shared 7.3.1 file applies with -F0)

1001, 1002, 1003, 2008, 2009, 2010, 4004, 6001, 6003, 7001, 8001 (with
8003, see above), 9001, 9002, 9013, 9101, 9506, 9508. These were read against the upstream changes to
the files they touch:

- 2009/2010: the v7.4 vga_switcheroo changes (bd33ce60cf1c, 649e96efe2ca,
  2350f42c2f46: pre/post_switch client ops, fbdev interfaces removed) do not
  touch `vga_switcheroo_client_probe_defer()`. The amdgpu defer still sits at
  the top of `amdgpu_pci_probe()`, and `force_igd` is still in `gmux_probe()`
  after `gmux_read_switch_state()`. The analysis listed 2010 as needing a port,
  but it applies cleanly on top of 2009.
- 4004: applies cleanly on top of the ported 4001. On its own it fails because
  of its 4001 dependency, which is why the old `patches/7.4/*.dropped` marker
  was wrong.
- 9013: 4fe37866b0d9 folds `pcie_ports_native` into `host->native_*`. The DPC
  condition we narrow (`host->native_aer && dev->aer_cap`) is unchanged.

## Added for the 2026-11-02 boot-log pass (7.4 only, not in a build yet)

Errors seen on LAPTOP-C (MacBookPro16,1) running 7.4.0-rc1-t2-ncz. Proven by
-F0 apply of the full series on v7.4-rc1 and by compiling the touched objects
with the running 7.4 config; no rebuilt kernel has booted with them yet.

| Change | Log lines removed | Evidence |
|---|---|---|
| 9014 ACPI x86 utils: URT2 not present on MacBookPro16,1 | `Unable to locate IOAPIC for GSI 34`, `intel-lpss INT34BA:00 ... IRQ index 0 not found`, `probe ... failed with error -22` | DSDT `\_SB.PCI0.URT2` (INT34BA) has `_STA` fixed at 0x0F, no children and no references; its `_CRS` takes the base from NVS `SB0B` and the IRQ from `SIRB`. It is the only ACPI device whose IRQ comes from NVS. The IOAPIC covers GSI 0-23. Uses the upstream `override_status_ids` mechanism, gated on Apple DMI + `MacBookPro16,1` + family 6 model 0x9E. |
| 9103 hci_bcm: skip the no-op early baudrate change | `BCM: failed to write update baudrate (-16)`, `Failed to set baudrate` | Apple ACPI gives `baud` = 3000000 and no shutdown GPIO, so probe sets `oper_speed = init_speed`. `hci_uart_setup()` then sends 0xfc18 for the speed already in use, and the ROM answers Command Disallowed (0x0c, which maps to -EBUSY). Bluetooth works at 3 Mbaud: `hci0` UP RUNNING, 0 errors, an LE/BR scan found 21 devices. `bcm_setup()` after a firmware download is unchanged. |
| build.sh: `--disable CONFIG_BRCM_TRACING` (with a post-olddefconfig check) | brcmfmac `using brcm/... for chip`, `TxCap blob found`, `Firmware: BCM4364/4 ...` at KERN_ERR | With BRCM_TRACING=y, `debug.h` defines `brcmf_info` as `brcmf_err`. The ubuntu template sets it; every `reference/shipping` 7.3.0 config has it off. Only the brcm80211 ftrace events are lost. |

## Known, not changed here

- `fs/apfs/Kconfig` selects `LIBCRC32C`, which does not exist in v7.3.1 or in
  v7.4-rc1. The select is a silent no-op on both. CONFIG_CRC32=y in the built
  config. This is pre-existing and not a 7.4 regression.
- Android binder: v7.4-rc1 deleted the C binder (fd2bc059ed) and kept only
  ANDROID_BINDER_IPC_RUST. build.sh now installs rustc, rust-src and bindgen
  for such a tree, enables CONFIG_RUST and the Rust driver, and refuses a
  final .config without it (scripts/t2-binder.sh, tests/binder_gate_test.sh).
  binderfs is built into the Rust driver. 7.4 builds made before this change
  (up to +r3) have no binder.
- No hardware validation. The ports are proven by apply, compile and source
  reading only.

## Optional: 9006 (branch hv/t2-74-opt-9006-20261107 only)

t2linux `9006-PATCH-wifi-brcmfmac-keep-ARP-and-ND-offload-off-on-the-BCM4364`
(Andre Eikmeyer, posted to linux-wireless 2026-11-04, t2linux main 7e24fb1,
not in v7.4-rc1 or wireless-next as of 2026-11-07). In
`brcmf_configure_arp_nd_offload()` it turns an enable into a disable when
`bus_if->chip == BRCM_CC_4364_CHIP_ID`, so firmware ARP/ND offload stays off
while awake on the BCM4364 (LAPTOP-A's 14e4:4464); the BCM4377 and every other
chip keep upstream behaviour. Reported effect: IPv6 downloads capped near
55 Mbit/s with ndoe on. Cost: the host answers ARP/NS itself, which only
matters in suspend, and suspend is not used on these hosts. The diff is
byte-identical to t2linux's (mail headers dropped). Applies with -F0 after
9506; `core.c` is touched by no other patch in the series. Not hardware-tested
here; test IPv6 throughput on LAPTOP-A before merging this branch.

## Other t2linux candidates (checked 2026-11-07, t2linux main 7e24fb1), not taken

- 7003 amdgpu 5K (Atharva Tiwari, 2026-10-02): applies with -F0 on v7.4-rc1
  with this series, but it only matters on 5K iMacs; no test hardware, and
  nothing here builds or runs its table. Skip until an iMac20,x can test it.
- 9003 brcmfmac D3 substate timeout (Sebastian Reichel, Collabora,
  `[PATCH wireless-next v2]`, 2026-09-15): does not apply on v7.4-rc1 + this
  series (pcie.c hunk at 2652 fails). It rewrites the same D3-entry path that
  upstream 6f88e6ebdc1a changed in v7.4-rc1 and that our 9503 deltas; not
  merged upstream yet, and these hosts do not suspend. Skip; re-check if v3
  lands in wireless-next.
- macsmc 3001-3014: not ported (being redesigned upstream; the t2smc DKMS
  module owns the SMC here). Upstream state: t2linux main last touched the
  series on 2026-10-19 (50694c6 "fix names in hwmon", ebe89d9 "backend fixes
  + ioctl support", Atharva Tiwari; 6799893 2026-10-18 macsmc-light
  regression fix); the `smc` branch head is 700c4bd (2026-10-11).

## v7.4-rc2 (2026-11-15)

Base: torvalds tag v7.4-rc2 (tag object fd9230005e85, commit
7475ea8b58616b33c04afb976cf0fbaad9dd63fb); rc1 was commit
6628e7d4c6b25c8d18f1345e3a20d21829aae7e4 (tag object bc71431221f5). Branch
`feat/amd64-7.4-rc2-20261115`, carried with `tools/t2-rebase-rc.sh`
(internal rebase runbook). Per-patch table:
`docs/PATCHES-7.4-7.4-rc2-STATUS.md` (26 entries in: 17 clean, 8 offset,
1 upstreamed, 0 FAIL, 0 refreshed; 25 out after dropping the upstreamed one). The optional 9006 stays in the series, as on
`hv/t2-74-opt-9006-20261107`.

Before the ports, the tool run on the rc1 series reported FAIL for 2008, 4001
and 4004 and `upstreamed` for 9506. The ports are in `patches/7.4/` and listed in
the series, so the committed table shows them as clean/offset.

### Dropped: upstream in v7.4-rc2

| Patch | Upstream | Evidence |
|---|---|---|
| 9506 brcmfmac: map msgbuf RX packet IDs bidirectional | 7ed5dce55fa8 (Jason Perlow, merged through wireless-2026-11-02, c4328134f3f7) | One-line change `DMA_FROM_DEVICE` -> `DMA_BIDIRECTIONAL` in `brcmf_proto_msgbuf_attach()`, same hunk as our patch; the patch reverse-applies cleanly on rc2. The tool first named the pull merge (it matched the subject in the merge body); it now searches with `--no-merges`. |

### Hand ports (context only, the added code is unchanged)

| Patch | What changed upstream | Port |
|---|---|---|
| 2008 i915 4-lane quirk for MacBookPro15,1 | 88d804cd1be9 (TUXEDO backlight quirk) appended `QUIRK_ENABLE_DPCD_BACKLIGHT` as the last `enum intel_quirk_id` value, which was the `intel_quirks.h` hunk context. | `QUIRK_DDI_A_FORCE_4_LANES` is added after it. The `intel_ddi.c` and `intel_quirks.c` hunks apply with offsets only. New file `patches/7.4/2008-...`; the 7.3 file is unchanged. Proof the quirk is built: the string "Applying DDI A Forced 4 Lanes quirk" is absent from rc2's i915 sources and present in the built `i915.ko`. |
| 4001 asahi trackpad (20 sub-commits) | Kees Cook 4dd10fbbeb9c converted `devm_kzalloc(&hdev->dev, sizeof(*asc), GFP_KERNEL)` to `devm_kzalloc_obj(&hdev->dev, *asc)` in `apple_probe()`, and the same for `msc` in `magicmouse_probe()`. These lines are context of the hunks that insert the SPI/HOST bus check (one hunk in `apple_probe()` of hid-apple.c and one in `magicmouse_probe()` of hid-magicmouse.c). | The two context lines are rewritten to the new form (lines 426 and 1013 of the port). Nothing else changes. The old `devm_kzalloc()` family still exists (528 files still use it), so the code 4001 adds does not need conversion. The Apple Silicon parts of 4001 (dockchannel, spi-hid, rtkit-helper) are not configured on amd64 and are not compiled in this build. |
| 4004 magicmouse T2 trackpads | Same upstream change: `msc = devm_kzalloc_obj(&hdev->dev, *msc)` is the trailing context of the `magicmouse_probe()` hunk (hunk 10 failed). | Shared 7.3 file copied to `patches/7.4/` with that one context line changed. Proof it is built: `WELLSPRINGT2_J140K` is absent from rc2's hid-magicmouse.c, and the built `hid-magicmouse.ko` carries the alias for product 0x027A. |

4001 and 4004 in `patches/7.4/` now apply to rc2 and later, not to rc1 (whose
`devm_kzalloc` lines they no longer match). The rc1 line stays on
`feat/amd64-7.4-rc1-20261107`.

### Other upstream changes between rc1 and rc2 that touch patched files

`git log --no-merges v7.4-rc1..v7.4-rc2` over all 42 files the series patches
lists these, besides the three handled above (4dd10fbbeb9c, 88d804cd1be9, 7ed5dce55fa8):

- 0af298e62e5c Kees Cook, refresh kmalloc_obj(): touches drivers/hid, no patch affected.
- a26ec1909257 Mario Limonciello, SMU v11 ArmD3 BACO state: `smu_v11_0_baco_set_armd3_sequence()`
  (line 1419); 6001 patches `smu_v11_0_set_allowed_mask()` (674) and 6003
  `smu_v11_0_get_fan_speed_pwm()` area (1168). Different functions, offsets only.
- b32ecac779bb Mario Limonciello, iommu/amd PerfOpt for integrated GPUs: removes amdgpu
  options in amdgpu_device.c/amdgpu_drv.c that no patch of ours touches.
- 285300ef89aa i915 port sync on PTL (intel_ddi.c, one line); 7001 patches intel_fbdev.c.
- Six Bluetooth commits in net/bluetooth/hci_event.c (60b10121db60, ed4d302af778,
  1eb52f35fc8f, 5d005ded2cb1, 1eebde8ecede, f5cd268af1c6). 9002 patches
  `hci_le_adv_report_evt()`; none of them touches that function (offset 237, was 187).

### Build and checks

7.4.0-rc2-t2-ncz, packages `7.4.0-rc2-1`, built in debian:forky (gcc 16.2.0-4)
with CONFIG=ubuntu, REQUIRE_PRERELEASE=1, from commit 874ccd2 of the packaging
line (patch_list_sha256 b49d7388f5f94e46e289e996be20de2c83432acd0c2db91c2de90174f68ac0f6).
Evidence and the staged artifacts are listed in the handover for this branch;
the checks are `tools/t2-rebase-rc.sh` (apply, tests, PROVENANCE), `tools/t2-kvm-gate.sh`
(KVM + OVMF boot, module load), `tools/t2-verify-build.sh` (vermagic, modversions,
depmod, build ids, patch markers) and `tools/t2-dkms-check.sh` (out-of-tree T2
modules). No hardware validation: nothing was installed or booted on a Mac.

## 7101-7107: Wunner AER/DPC v2 series replaces 9013 (2026-11-18, not in a build yet)

Source: Lukas Wunner, "[PATCH v2 0/7] Error reporting for AER-incapable
devices", linux-pci 2026-11-18, `<cover.1794997749.git.lukas@wunner.de>`,
base pci.git `aer` 6d69eeae8966. Not upstream yet. The seven files are the
posted mails with only From/Date/Subject/Message-ID kept; the body (commit
message, sign-offs, diff) is byte for byte the posted text. Proof: applied to
6d69eeae8966, every one of the eleven `index` lines in the series reproduces
its post-image blob exactly. Patches 1, 3 and 4 also match the copies Jason
received by mail.

| Patch | What it does |
|---|---|
| 7101 PCI/DPC: Avoid access to non-existent AER capability | DPC infers severity from Device Status when the port has no AER capability; surprise-removal detection returns false without AER. |
| 7102 PCI/DPC: Reinstate support for AER-incapable ports | Drops the `pcie_aer_is_native()` test from `dpc_probe()`. |
| 7103 PCI/ERR: Clear error status bits more selectively | Clears only the Device Status bits of the severity being handled. |
| 7104 PCI/ERR: Avoid stale error status bits on recovery failure | (Yury Murashka) also clears status, fatal included, when recovery fails. |
| 7105 PCI/AER: Drop AER native check from handles_cxl_errors() | Removes a redundant check. |
| 7106 PCI/AER: Move AER capability check out of pcie_aer_is_native() | Callers check `dev->aer_cap` themselves. |
| 7107 PCI/AER: Enable baseline capability error reporting | Error reporting (Device Control/Status bits) is now enabled on every PCIe device, AER-capable or not, when the OS owns AER. |

Why 9013 goes: Lukas answered the posted 9013 (2026-11-16) that the portdrv
condition is correct and `dpc_probe()` is wrong; 7102 is that fix. With 9013
kept, the DPC service would never be created on the Cannon Lake PCH root ports
(00:1b.0, 00:1c.0), so 7101/7102 would be dead code on T2 Macs. With 7101-7107
and no 9013 the `-524` probe errors go away because DPC now binds, which also
means DPC is enabled on those ports for the first time. 9013 stays in
`patches/` for the 7.3 flat line. 9011 (SEP ANFE quirk, upstream 7209846a16
since v7.3) is unaffected: the ANFE unmask in `pci_aer_init()` is still only
reached with an AER capability.

Apply: clean on pristine v7.4-rc3 and on the full series (aer.c hunks at
offsets -1/-15, because rc3 lacks the two pci/aer commits 6163a98dfe37 and
6d69eeae8966; no patch depends on them). No other patch in the series touches
dpc.c, aer.c, err.c or aer_cxl_rch.c. Not built, not booted.

Hardware test on MacBookPro16,1: `dmesg | grep -i -e dpc -e aer -e 'Bus Error'`
from cold boot, then suspend/resume, Thunderbolt plug/unplug, and amdgpu/brcmfmac
load; `lspci -vvv -s 00:1b.0` / `00:1c.0` (the DPC control register should now
show the trigger enabled), and the
`aer_dev_*` counters under /sys/bus/pci/devices/*/ (they now exist on
AER-incapable devices too). Watch for new containment events or link resets
behind those root ports.
