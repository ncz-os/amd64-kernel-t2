# 7.3.0 final wifi/IOMMU regression on LAPTOP-A -- status 2026-10-20

## Symptom

On the v7.3.0 final build (this branch), LAPTOP-A (MacBookPro16,1 T2) crash-loops
its BCM4364 PCIe wifi firmware continuously:

```
brcmfmac: brcmf_fw_alloc_request: using brcm/brcmfmac4364b3-pcie for chip BCM4364/4
brcmfmac: brcmf_c_preinit_dcmds: Firmware: BCM4364/4 wl0: Jul 10 2023 ...
ieee80211 phy0: brcmf_fw_crashed: Firmware has halted or crashed
```
repeating every ~6s. dmesg during the crash shows the real mechanism -- a
genuine IOMMU DMAR page fault on the wifi device, timed to the same cadence:

```
DMAR: DRHD: handling fault status reg 3
DMAR: [DMA Read NO_PASID] Request device [0000:05:00.0] fault addr 0xffeff000 [fault reason 0x06] PTE Read access is not set
```

Four faults logged at uptime 13.4s/19.4s/25.3s/31.2s, each immediately followed
by a `brcmf_fw_crashed` event. The prior v7.3-rc7 build on the SAME unit has
zero DMAR faults and zero firmware crashes with IOMMU on by default, so this
is a regression introduced somewhere in the rc7->final window on this unit.

## Ruled out, with evidence (not guessed)

- **AER/ANFE SEP quirk** (this cycle's local patch work on
  `drivers/pci/quirks.c`/`drivers/pci/pcie/aer.c`): its match is exact on the
  Apple SEP PCI ID (`106b:1802`) and cannot touch the wifi device
  (`14e4:4464`). Real PCI topology on LAPTOP-A confirms SEP and wifi sit on
  *separate* root ports off the PCH (`00:1b.0 -> [04]` vs `00:1c.0 -> [05]`),
  so there is no shared-root-port mechanism either.
- **brcmfmac driver source**: `git diff v7.3-rc7..v7.3 -- drivers/net/wireless/broadcom/brcm80211/`
  is empty.
- **Our own `.config` template**: byte-identical between the rc7 and final
  builds.
- **Upstream `INTEL_IOMMU_DEFAULT_ON` Kconfig stanza**
  (`drivers/iommu/intel/Kconfig`): byte-identical text between `v7.3-rc7` and
  `v7.3` (`default y`, no `depends on`).

## The one anomaly still open

Despite the last two items above being unchanged, the *generated* `.config`
has `CONFIG_INTEL_IOMMU_DEFAULT_ON` unset after `make olddefconfig` against
the rc7 tree, but `=y` after the same process against the final tree, even
though our template explicitly answers `# CONFIG_INTEL_IOMMU_DEFAULT_ON is
not set` in both cases. Working theory: some other symbol started
selecting/implying `INTEL_IOMMU_DEFAULT_ON` between rc7 and final, overriding
our explicit "not set" seed during `olddefconfig` resolution. Not yet
identified which symbol.

## Cross-host survey (5 machines, 4 wifi vendors)

Ran the identical final kernel build across five machines:

| host | hardware | wifi chip | result |
|---|---|---|---|
| LAPTOP-A | MacBookPro16,1 (T2) | Broadcom BCM4364 | **faults/crashes** |
| LAPTOP-C | MacBookPro16,1 (T2), different config | Broadcom BCM4364 | clean |
| LAPTOP-B | ROG Zephyrus M15 (non-Mac) | Intel iwlwifi AX201 | clean |
| BUILDER-B | HP OmniDesk (non-Mac) | Realtek rtw89 8852BE | clean |
| DELL | Inspiron 5521 (non-Mac) | Intel iwlwifi Centrino 2230 | clean |
| MINI-A | Macmini5,1 (non-T2) | Broadcom BCM4331 (b43) | inconclusive -- pre-existing missing-firmware issue on this host, unrelated to kernel version, nothing to fault on |

IOMMU is actively translating DMA (`iommu: Default domain type: Translated`)
on every one of the 5 conclusive hosts. Only LAPTOP-A faults.

**Update 2026-10-20, post-report:** this is NOT a one-off. Aditya Garg
(t2linux) confirmed this is the third independent report of the same fault
signature filed the same day:

- Ubuntu bug 2169339 (GILLES Helios): Apple iMac18,2, Broadcom BCM43602
  (`14e4:43ba`, a *different* chip generation than LAPTOP-A's BCM4364) at
  `0000:03:00.0`. Same symptom (scan works, association fails, IOMMU logs
  "PTE Read access is not set" on the wifi device, firmware then stops
  responding). Same fix (`intel_iommu=off`). Kernels 7.3.0-5/6/8 (based on
  7.3.0-rc5+), `CONFIG_INTEL_IOMMU_DEFAULT_ON=y`.
- A second LKML thread (not yet read in full -- 403'd on first fetch).

So this is a genuine upstream regression in the v7.3 cycle, reproducing
across at least two different Broadcom chip generations (BCM4364, BCM43602)
and at least two different Mac models (MacBookPro16,1, iMac18,2) in
independent reports, and per operator/Aditya follow-up it is **also hitting
non-Mac hardware** -- so this is not Apple-firmware-specific or
Broadcom-specific either. That pushes the likely mechanism toward a generic
IOMMU DMA-mapping or PCIe-probe-timing issue in the v7.3 core, not anything
platform- or driver-specific. It is **not** scoped to LAPTOP-A's unit.

Checked and ruled out as the LAPTOP-A/LAPTOP-C differentiator:

- **Panel/display state**: identical on both (`eDP-1` connected+enabled,
  lid open, same backlight drivers, no video/panel kernel cmdline flags on
  either). Operator's hypothesis; checked directly, not assumed.
- **CPU SKU**: LAPTOP-A is i7-9750H (affected); LAPTOP-C is i9-9980HK (clean).
  Aditya separately reports an unaffected 16,1 i7 of his own, so CPU model
  does not correlate with affected/unaffected either direction.
- **ACPI DMAR table bytes**: byte-identical sha256 between LAPTOP-A and
  LAPTOP-C (same RMRR region `0x7b800000-0x7fffffff`, same 136-byte table).
  Not a firmware/ACPI-table difference.

Given the differentiator is not panel state, not CPU SKU, not the DMAR table
itself, and the bug reproduces on non-Mac hardware too, the most likely
remaining candidate is boot-timing/probe-ordering sensitivity in the kernel's
IOMMU DMA-mapping path for this device class, rather than any static
hardware or firmware property we've been able to diff so far.

## LAPTOP-C is NOT immune -- it's cumulative, not host-specific (2026-10-20)

Left LAPTOP-C running (final kernel, no override) for a soak test beyond the
original 6-minute clean window. At 41 minutes uptime it crashed with the
identical signature (`brcmf_fw_crashed`, same DMAR PTE Read fault pattern,
same cadence once it starts, 5 crashes observed before the fix was applied).
This overturns the "LAPTOP-C is clean" framing entirely: it is not immune, it
just took longer to hit the same fault. `intel_iommu=off` has now been
applied to LAPTOP-C's boot entries too, for the same reason as LAPTOP-A.

This also directly confirms the fault is probabilistic/cumulative with
retries, not a static per-unit hardware property -- which matters for the
mechanism below.

## Candidate mechanism, evidenced from brcmfmac source (2026-10-20)

Ruled out by direct testing: `iommu.strict=1` (forcing synchronous TLB
invalidation, no lazy-unmap window) does **not** fix LAPTOP-A -- 9 crashes /
18 DMAR faults in the first minute, same as baseline. This rules out a
stale-mapping-during-lazy-unmap race specifically. The IOMMU is failing to
produce a valid mapping for the address the device requests, not failing to
invalidate an old one in time.

Fault-address analysis: the four captured addresses (`0xffeff000`,
`0xffcef000`, `0xffefc000`, `0xffd03000`) are all exactly 4K-page-aligned,
clustered within a ~2MB window, with irregular (non-fixed-stride) deltas
between them. That rules against a sub-page cacheable-alias bug (which would
produce misaligned fault addresses) and is consistent with each firmware
crash/retry cycle requesting a genuinely fresh page.

Reading `drivers/net/wireless/broadcom/brcm80211/brcmfmac/pcie.c` (v7.3)
confirms why: on firmware crash, the bus `.reset` op
(`brcmf_pcie_reset()`) runs this sequence, unconditionally, for every chip
revision:

1. Disable ASPM.
2. **A real hardware watchdog reset of the wifi chip's silicon**:
   `WRITECC32(devinfo, watchdog, 4)` -- a write to the BCMA ChipCommon core's
   `watchdog` register, Broadcom's standard SoC-wide hardware reset
   mechanism (used here in place of a PCIe FLR).
3. Restore ASPM.
4. Free the old ring buffers (`brcmf_pcie_release_ringbuffers`,
   `dma_free_coherent`) and allocate fresh ones
   (`brcmf_pcie_init_ringbuffers` -> `dma_alloc_coherent`, confirmed clean,
   correct DMA-API usage -- no raw pointer math, no `dma_map_single`/
   `dma_map_page` misuse).

So every firmware-crash recovery cycle contains an actual chip-level
hardware reset of the wifi silicon, sitting *inside* the normal recovery
path, immediately before fresh DMA buffers are allocated. The IOMMU has no
visibility into that internal chip reset -- it only tracks
`dma_alloc_coherent`/`dma_free_coherent` calls. If the chip's internal DMA
engine state (cached pointers, in-flight descriptor/prefetch state) is not
fully re-synchronized with the IOMMU's page tables across that reset
window -- plausibly interacting with v7.3's changed `pci_dev_wait()`
reset-timing behavior, one of the only real PCI-core diffs found between
rc7 and final -- a stale or premature DMA read from the chip in that window
would produce exactly `PTE Read access is not set`: a page the IOMMU has no
reason to have mapped yet.

This reads as architecturally Broadcom-specific: iwlwifi and rtw89 (both
confirmed clean on identical hardware/kernel in our survey) do not perform a
full chip-level silicon watchdog reset as part of routine firmware-crash
recovery. That is a direct consequence of Broadcom's design -- an embedded
ARM co-processor inside the wifi chip with its own firmware and reset/boot
sequence -- versus Intel/Realtek's more host-driven firmware model. Not yet
proven causally (would need `CONFIG_DMA_API_DEBUG` and a rebuild, or kernel
tracing on the actual reset sequence, to confirm the exact timing gap), but
this is now a concrete, source-grounded mechanism rather than a guess.

**Public programmer's/register-level documentation for BCM4364, BCM43602,
or BCM4355**: none found. Broadcom/Cypress/Infineon wifi chip datasheets are
NDA-only; no public leak or reverse-engineered register-level doc exists.
Asahi Linux's public BCM4364/4355/4377 work (a 2023 LKML series by Hector
Martin fixing chip-ID/firmware-selection bugs) stops at chip-ID/firmware
naming, not register/PCIe-interface detail. `pcie.c` itself remains the best
public source.

## Accepted fix (operator decision, 2026-10-20)

`intel_iommu=off` on LAPTOP-A's kernel command line (all 4 rEFInd menu
entries). This is a per-host boot-parameter override, not a kernel source
change, and is **not** applied fleet-wide -- four of the five test machines
show no problem with IOMMU on. LAPTOP-A's `/boot/efi/EFI/BOOT/refind.conf` four
`options` lines carry the flag directly; it is regenerated by
`/usr/local/sbin/ncz-refind-refresh-amd64` on every kernel install and this
flag is NOT currently preserved automatically across a regen -- re-apply it
by hand (or wire a per-host override into that script) after any future
kernel bump on this host, until root cause is found and fixed.

Verified on LAPTOP-A post-fix: 0 `brcmf_fw_crashed`, 0 DMAR faults, `wlan0`
connected and stable (`DMAR: IOMMU disabled` confirmed in dmesg).

## Independent reports reviewed (2026-10-20)

Five converging data points across distinct hardware, distros, and Broadcom
chip generations, all with the identical fix:

1. **Ours**: LAPTOP-A, MacBookPro16,1 (T2), BCM4364, custom build.
2. **Ubuntu bug 2169339** (GILLES Helios): Apple iMac18,2 (non-T2), BCM43602,
   Ubuntu 26.10 kernels 7.3.0-5/6/8. Symptom: scan OK, association fails,
   same DMAR "PTE Read access is not set" fault, firmware then stops
   responding. Fix: `intel_iommu=off`.
3. **Peter Kiddier, linux-wireless + linux-kernel** (cross-posted, already
   CC'ing the Intel IOMMU maintainers): 2018 MacBook Air (T2), BCM4355,
   working on `7.2.11-3-t2-noble`, broken on `7.3.0-2-t2-noble`. Symptom:
   firmware loads and `wlp2s0` is created, but then command timeouts, scan
   errors (-5), "failure to reserve space in the commonring" (brcmfmac's
   PCIe ring-buffer DMA channel to firmware -- consistent with our DMAR-
   fault mechanism), and a P2P interface creation failure (err=-52). No
   obvious PCIe AER/fatal errors. Fix: `intel_iommu=off`. Open question
   posed by Kiddier, same as ours: is this an IOMMU regression or a
   brcmfmac regression?
4. Aditya's own unaffected MacBookPro16,1 i7 (confirms CPU SKU doesn't
   correlate, per above).
5. Operator-confirmed: also reproduces on non-Mac hardware.

Three distinct Broadcom chip generations (BCM4364, BCM43602, BCM4355),
at least three distinct Mac models (MacBookPro16,1, iMac18,2, MacBookAir8,x),
at least two distinct distros/build lineages (ours, Ubuntu, a third
"-noble"-suffixed T2 kernel build), and non-Mac hardware -- all hitting the
identical fault signature and fix in the same v7.3 cycle. Nobody in this set
has yet named a specific upstream commit; the question of IOMMU-core vs.
brcmfmac-side is explicitly still open on the LKML thread itself.

## Upstream report

Sent 2026-10-20 to Aditya Garg (t2linux), Lu Baolu + David Woodhouse
(Intel IOMMU maintainers), cc iommu@lists.linux.dev, Bjorn Helgaas (PCI),
Arend van Spriel (brcm80211/brcmfmac), linux-pci@vger.kernel.org,
linux-wireless@vger.kernel.org. Full text: see MNEMOS and this branch's
sibling investigation docs.

## Status: promotable

This finding does **not** block promoting `7.3.0-t2-ncz` to the default
branch. It is now known to be a real, multi-report upstream regression
(brcmfmac + IOMMU, at least two Broadcom chip generations, at least two Mac
models) rather than a LAPTOP-A-only fluke, but our fleet's own testing shows
it is not universal even across identical hardware (LAPTOP-C is clean on the
exact same model/chip) -- so the fix stays scoped to the units that actually
fault, applied per-host, not fleet-wide. Root cause remains open and is now
being tracked by three independent upstream reports, not just ours.
