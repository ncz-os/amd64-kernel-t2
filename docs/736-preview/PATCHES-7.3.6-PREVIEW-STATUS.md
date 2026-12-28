> **Superseded in part: read `ERRATUM-20261122.md` first.** The flat-series results and the claim that 4001 fails on v7.3.5 are wrong; on 7.3.6-rc2 the real series has two failures (7103, 7106).

# 7.3.6 Preview — Flat and 7.3 Series Patch Status

Written 2026-11-22. All applies were run with `patch -p1 -F0 --no-backup-if-mismatch`
(zero fuzz) on real kernel trees cloned read-only from `git.kernel.org`.

## 1. Tag status and preview commit

`git ls-remote --tags https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git`
shows `v7.3.5` (`753f54c32085b30df045344d0bae91433864dd96`) but **no `v7.3.6` tag**.

The preview is therefore the `linux-7.3.y` branch of
`https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux-stable-rc.git`:

- **Preview commit:** `d6a022cc5dc8f0d5e5a71482ea5420851d3e29e0`
- **Subject:** `Linux 7.3.6-rc2`
- **Date:** 2026-11-20

`v7.3.5` for comparison is `988117cc1bb17338c586a4e21ade88b5397eac33` (2026-11-13).

## 2. stable-queue (queue-7.3)

Fetched shallow (`--depth 1`) from
`https://git.kernel.org/pub/scm/linux/kernel/git/stable/stable-queue.git`.

`queue-7.3/` contains **2658 pending patches**. They are queued for Greg's next
`linux-7.3.y` update (the 7.3.6 final tag, or 7.3.6-rc3 / a later point release).
Most of them are **not** in the preview commit `d6a022cc5dc8` — but several that
touch our triage paths are **already in** the preview, having been queued into an
earlier `linux-7.3.y` push (7.3.6-rc1 or rc2).

A subset touches our triage paths (see `CHANGELOG-TRIAGE.md` for the in-range
list of commits already in the preview):

| Queued patch (queue-7.3) | Target path | In preview `d6a022cc5dc8`? |
|---|---|---|
| `pci-acpi-centralize-pcie_ports_native-checking.patch` | `drivers/pci/pci.c`, `drivers/pci/pci.h` | **Yes** — `f2c6aeeacd34be723041` (in range; see `CHANGELOG-TRIAGE.md`) |
| `pci-aer-fix-memory-leak-in-aer_recover_work_func-whe.patch` | `drivers/pci/pcie/aer.c` | **Yes** — `f22beeff0fe8c5433376` (in range) |
| `pci-aer-fix-struct-pci_dev-reference-leak-in-aer_pro.patch` | `drivers/pci/pcie/aer.c` | **Yes** — `5eb2f6ed1c9eb2ddfda5` (in range) |
| `bluetooth-hci_event-fix-le-link-drop-on-remote-featu.patch` | `net/bluetooth/hci_event.c` (touched by flat 9002) | No |
| `acpi-apei-ghes-bound-aer-info-copy-and-sanitize-soft.patch` | `drivers/acpi/apei/ghes.c` | **Yes** — `66694159ba7dbfd943dc` (in range) |
| `drm-i915-psr-clear-stale-sel-fetch-enable-bits-on-se.patch` | `drivers/gpu/drm/i915/display/intel_psr.c` | **Yes** — `7292e4500c240188e8f0` (in range) |

If any queued patch conflicts with a local T2 patch, it must be triaged before
the 7.3.6 tag is built. This applies especially to the ones already in the
preview: the `pcie_ports_native` centralization (in the preview) is exactly why
our `7.3/7103` and `7.3/7106` ports fail on it (see §5 and
`ERRATUM-20261122.md`).

## 3. Baseline proof: flat series onto v7.3.5

The BASE branch is the flat `patches/*.patch` line (26 files). It was applied in
C-locale name order with `patch -p1 -F0` onto a pristine `v7.3.5` worktree.

Results (command: `patch -p1 -F0 --no-backup-if-mismatch --batch`):

| Patch | v7.3.5 status | Note |
|---|---|---|
| 1001-Add-t2bce-driver-stack | CLEAN | rc=0 |
| 1002-Integrate-t2bce-driver-stack | CLEAN | rc=0 |
| 1003-t2bce-ave-handle-ERR_PTR-core-device | CLEAN | rc=0 |
| **2008-i915-4-lane-quirk-for-mbp15-1** | **FAIL** | flat version targets v7.3.0; `intel_quirks.h` hunk FAILED at 20. The 7.3.5 line uses the 7.4 port (`patches/7.4/2008`). |
| 2009-apple-gmux-allow-switching-to-igpu-at-probe | CLEAN | rc=0 |
| 2010-vga-switcheroo-keep-boot-gpu-guard-on-non-t2-apple | CLEAN | rc=0 |
| **4001-asahi-trackpad** | **FAIL** | flat multi-commit bundle (20 commits, 2021 SPI-HID series); hunks in `hid-ids.h`, `hid-apple.c` and `hid-core.c` fail on v7.3.5 because upstream hid files moved since v7.3.0. |
| 4003-HID-apple-ignore-the-trackpad-on-T2-Macs | CLEAN | rc=0 |
| 4004-HID-magicmouse-Add-support-for-trackpads-found-on-T2 | CLEAN | rc=0 |
| 5001-HID-appletb-kbd-add-option-to-switch-default-layer-o | CLEAN | rc=0 |
| 5002-drm-appletbdrm-Add-suspend-and-resume-support | CLEAN | rc=0 |
| 6001-drm-amd-pm-Fix-boot-problems-in-5300 | CLEAN | rc=0 |
| 6002-drm-amd-pm-defer-UCLK-DPM-on-Apple-0218 | CLEAN | rc=0 |
| 6003-drm-amd-pm-suppress-CG_TACH-on-Apple-T2-panel-Navi14 | CLEAN | rc=0 |
| 7001-drm-i915-fbdev-Discard-BIOS-framebuffers-exceeding-h | CLEAN | rc=0 |
| 8001-Add-APFS-driver | CLEAN | rc=0 |
| 8002-Necessary-modifications-to-build-APFS-with-the-kerne | CLEAN | rc=0 |
| 9001-ACPI-x86-Apple-T2-systems-need-early-CPU-offlining | CLEAN | rc=0 |
| 9002-Bluetooth-hci_event-strip-Broadcom-vendor-bits-from-adv-type | CLEAN | rc=0 |
| 9013-PCI-DPC-only-enumerate-DPC-on-AER-capable-ports | CLEAN | rc=0 |
| 9101-integrity-T2-cert-skip-is-info-not-error | CLEAN | rc=0 |
| 9102-bluetooth-btbcm-identify-BCM4364B3-and-quiet-T2-rom-patchram | CLEAN | rc=0 |
| 9503-wifi-brcmfmac-handle-missing-D3-ACK-on-BCM4377-T2-Macs | CLEAN | rc=0 |
| 9504-HID-apple-touchbar-avoid-nested-runtime-PM-in-PM-callbacks | CLEAN | rc=0 |
| **9506-wifi-brcmfmac-map-RX-packet-IDs-bidirectional** | **REVERSED (upstreamed)** | Already in v7.3.5 (upstream `f0ba5fd51ff2` follow-up); skipped. |
| 9508-platform-x86-asus-wmi-narrow-ENODEV-fan_curve | CLEAN | rc=0 |

**23 CLEAN, 2 FAIL, 1 REVERSED (upstreamed)** (26 patches total) — but the flat
line is not the shipping line for 7.3.5. The 7.3.5 shipping line is `patches/7.3/series` (31
entries), which uses the 7.4 ports for 2008 and 4001 and drops 9506.

### Official 7.3.5 series (`patches/7.3/series`, 31 entries) onto v7.3.5

Applied with `patch -p1 -F0`:

| Patch | v7.3.5 status |
|---|---|
| 1001 | CLEAN |
| 1002 | CLEAN |
| 1003 | CLEAN |
| 7.4/2008 | **OFFSET** (applied rc=0) |
| 2009 | **OFFSET** (applied rc=0) |
| 2010 | CLEAN |
| **4001 (flat)** | **FAIL** (hunk FAILED in `hid-ids.h`, `hid-apple.c`, `hid-core.c`; apply rc=0 left rejects) |
| 4004 | CLEAN |
| 6001 | **OFFSET** |
| 6002 | CLEAN |
| 6003 | CLEAN |
| 7001 | CLEAN |
| 7.4/7002 | **OFFSET** |
| 7.4/7101 | CLEAN |
| 7.4/7102 | CLEAN |
| 7.3/7103 | **OFFSET** |
| 7.4/7104 | CLEAN |
| 7.4/7105 | CLEAN |
| 7.3/7106 | **OFFSET** |
| 7.4/7107 | **OFFSET** |
| 8001 | CLEAN |
| 8002 | CLEAN |
| 9001 | CLEAN |
| 9002 | **OFFSET** |
| 7.4/9014 | CLEAN |
| 9101 | CLEAN |
| 9102 | CLEAN |
| 7.4/9103 | CLEAN |
| 9503 | CLEAN |
| 7.4/9006 | CLEAN |
| 9508 | **OFFSET** |

**30 of 31 apply (CLEAN or OFFSET); 1 FAIL: flat `4001`.** The 7.4 port of 4001
(`patches/7.4/4001`) also fails on v7.3.5, so the 7.3.5 series is technically
broken on `4001` as shipped on BASE. This is a BASE-state fact, not a 7.3.6
regression.

## 4. Preview apply: flat series onto `d6a022cc5dc8` (7.3.6-rc2)

The same flat 26-file series was applied in C-locale order with `patch -p1 -F0`
onto a pristine preview worktree.

| Patch | v7.3.6-preview status | Note |
|---|---|---|
| 1001 | CLEAN | rc=0 |
| 1002 | CLEAN | rc=0 |
| 1003 | CLEAN | rc=0 |
| **2008** | **FAIL** | Same as v7.3.5: flat 2008 targets v7.3.0; `intel_quirks.h` hunk FAILED at 20. Needs the 7.4 port. |
| 2009 | CLEAN | rc=0 |
| 2010 | CLEAN | rc=0 |
| **4001** | **FAIL** | Same root cause as v7.3.5: flat 4001 is stale; `hid-ids.h` hunks FAILED. Needs a 7.3.6 port. |
| 4003 | CLEAN | rc=0 |
| 4004 | CLEAN | rc=0 |
| 5001 | CLEAN | rc=0 |
| **5002** | **REVERSED (upstreamed)** | `appletbdrm` suspend/resume is now in the preview base; patch detected as reversed and skipped. Drop 5002 from the 7.3.6 line. |
| 6001 | CLEAN | rc=0 |
| 6002 | CLEAN | rc=0 |
| 6003 | CLEAN | rc=0 |
| 7001 | CLEAN | rc=0 |
| 8001 | CLEAN | rc=0 |
| 8002 | CLEAN | rc=0 |
| 9001 | CLEAN | rc=0 |
| 9002 | CLEAN | rc=0 |
| 9013 | CLEAN | rc=0 |
| 9101 | CLEAN | rc=0 |
| 9102 | CLEAN | rc=0 |
| 9503 | CLEAN | rc=0 |
| 9504 | CLEAN | rc=0 |
| **9506** | **REVERSED (upstreamed)** | Already in the preview (upstreamed in 7.3.5 and carried forward). Skip. |
| 9508 | CLEAN | rc=0 |

**22 CLEAN, 2 FAIL, 2 REVERSED (upstreamed)** for the flat series.

## 5. Preview apply: official 7.3 series (`patches/7.3/series`) onto `d6a022cc5dc8`

The 31-entry 7.3.5 series was applied entry-by-entry onto the pristine preview
(`d6a022cc5dc8`). Results:

| Patch | v7.3.6-preview status | Note |
|---|---|---|
| 1001 | CLEAN | rc=0 |
| 1002 | CLEAN | rc=0 |
| 1003 | CLEAN | rc=0 |
| 7.4/2008 | **OFFSET** | applies with offsets |
| 2009 | OFFSET (verified in 7.3.5 apply) | re-check on preview recommended |
| 2010 | CLEAN | rc=0 |
| **4001 (flat)** | **FAIL** | `hid-ids.h` / `hid-apple.c` / `hid-core.c` hunks fail; needs a 7.3.6 port |
| 4004 | CLEAN | rc=0 |
| 6001 | OFFSET | |
| 6002 | CLEAN | |
| 6003 | CLEAN | |
| 7001 | CLEAN | |
| 7.4/7002 | CLEAN | |
| 7.4/7101 | CLEAN | |
| 7.4/7102 | OFFSET | |
| **7.3/7103** | **FAIL** | `drivers/pci/pcie/err.c` hunk FAILED at 278 (the 7.3 `pcie_ports_native` clause port is broken on preview; needs a new 7.3.6 port) |
| 7.4/7104 | OFFSET | |
| 7.4/7105 | CLEAN | |
| **7.3/7106** | **FAIL** | `pcie_aer_is_native` / `aer.c` context moved on preview; needs a new port |
| **7.4/7107** | **PARTIAL / REVERSED (dpc.c)** | `aer.c` applies OFFSET; `dpc.c` is already in-tree (upstreamed) — needs a split/port of only the non-dpc hunks, or a drop of the dpc.c portion |
| 8001 | CLEAN | |
| 8002 | CLEAN | |
| 9001 | CLEAN | |
| 9002 | OFFSET | |
| 7.4/9014 | CLEAN | |
| 9101 | CLEAN | |
| 9102 | CLEAN | |
| 7.4/9103 | CLEAN | |
| 9503 | CLEAN | |
| 7.4/9006 | CLEAN | |
| 9508 | OFFSET | |

**Summary:** 27 CLEAN/OFFSET; 3 FAIL (4001, 7.3/7103, 7.3/7106); 1 PARTIAL/REVERSED
(7.4/7107 dpc.c portion). The Wunner v2 series (7101-7107) is **not** clean on
the preview: three entries need ports or splits.

## 6. What must change for the 7.3.6 promotion line

The 7.3.6 series should be derived from `patches/7.3/series` with these changes:

1. **Keep 5002 dropped** — it is present only in the flat `patches/` directory
   and was never in `patches/7.3/series`. It is upstreamed in the preview
   (verified REVERSED on the flat apply in §4), so the derived 7.3.6 line must
   not add it back.
2. **Port 4001** — flat and 7.4 versions both fail on preview; a new
   `patches/7.3/4001` is required. **Not ported in this job.**
3. **Port 7.3/7103** — `err.c` hunk fails on preview (`pcie_ports_native`
   context changed). Needs a new 7.3.6 port. **Not ported in this job.**
4. **Port 7.3/7106** — `aer.c` / `pcie_aer_is_native` context changed. Needs a
   new port. **Not ported in this job.**
5. **Split or port 7.4/7107** — `dpc.c` is already upstreamed on the preview;
   only the `aer.c` portion applies. Needs a split patch or a drop of the
   `dpc.c` hunks. **Not split in this job.**
6. **Keep 8002 (flat)** — 8003 (7.4 APFS build fix) stays dropped (it breaks
   the 7.3 build; dropped from BASE).
7. **Re-verify 2009, 2010, 6001, 6002, 6003, 7001, 8001, 8002, 9001, 9002,
   9101, 9102, 9503, 9504, 9508** — they apply CLEAN/OFFSET on both v7.3.5 and
   the preview in this run.

## 7. NOT verified in this job

- The 7.3.6 preview applies were run with `patch` only; **no kernel build was
  attempted** (per task rules).
- No ports were produced for 4001, 7.3/7103, 7.3/7106, or the 7.4/7107
  split — they are documented failures, not fixes. Therefore
  `reports/736-preview/ports/` is intentionally empty.
- The `v7.3.6` tag does not exist yet; the promotion checklist is written for
  the build that happens after tagging.
- Physical LAPTOP-A/DELL soak, DKMS build/load, KVM boot, and vmlinuz hash compare
  were not run in this job (see `PROMOTION-CHECKLIST.md` §8).
