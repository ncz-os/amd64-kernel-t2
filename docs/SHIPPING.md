# Shipping line — unified 7.3 (2026-10-06)

## Current operator ship plan (2026-10-08)

Ship **aer9010 content with the full ANFE revert** in the amd64 image under
the exact kernel release **`7.3.0-rc6-t2-ncz`**. The standalone Wunner test
powered off on LAPTOP-A. See the current ship plan (kept internally)
for the required clean rebuild, hardware re-test and image gates. This naming
decision supersedes the older release-name convention below; the `build.sh`
defaults are deliberately unchanged, and the clean release is prepared by the
dedicated wrapper `scripts/release-build.sh`
([runbook](AMD64-RELEASE-NCZ-BUILD.md)) with the new same-toolchain shipping
reference `reference/shipping/config-7.3.0-rc6-t2-ncz`. No newly named artifact
has been built yet.

Operator decision 2026-10-05: one unified kernel on every arch, no 7.2.9
anywhere (the rescue entry boots the same kernel with accelerator drivers
blacklisted on the command line). On amd64 (T2 Macs and generic PCs) this is
the 7.3 series built from the torvalds tree, packaged as
`<ver>-<rel>-t2-edge-<flavour>`. It is rebuilt on 7.3.0 final and re-gated.

## Shipped kernel

**`7.3.0-rc6-3-t2-edge-aer9011`** (`KERNEL_REF=v7.3-rc6` =
`a90ee4305c4a5df72c11b31dacfdc76e00fcf78a`, `PKGREL=3`, `T2_FLAVOUR=aer9011`).
The build.sh default is now `PKGREL=4`, `T2_FLAVOUR=aer9010`: the next
respin, **`7.3.0-rc6-4-t2-edge-aer9010`**, turns `CGROUP_DMEM` back off (see
Config), adds 9012, and replaces the 9011 quirk with the plain 9010 revert
(see "AER: plain revert" below).

| Release | AER change | Status |
|---|---|---|
| `7.3.0-rc6-1-t2-edge-aerfix` | 9010, broad revert of `eddba19b8b5f` | superseded; not shipped |
| `7.3.0-rc6-2-t2-edge-aerfix` | 9011 (K1 rebuild, misleading name) | superseded; not shipped |
| `7.3.0-rc6-3-t2-edge-aer9011` | 9011, Apple T2 Secure Enclave quirk | **shipped default**; `CGROUP_DMEM=y` breaks the NVIDIA open module |
| `7.3.0-rc6-4-t2-edge-aer9010` | 9010, plain revert of `eddba19b8b5f`; no quirk | next respin (build.sh default); `CGROUP_DMEM` off; 9012. Built 2026-10-06 (BUILDER-B, repo `e6df9b2`), static/initramfs/KVM gates and NVIDIA 615.71.09 DKMS pass, staged in `kernel-staging/amd64-t2-rc6-20261004/`; not yet booted on hardware |

The `aerfix` name meant the 9010 revert in rc6-1 and the 9011 quirk in rc6-2,
so it is retired: build.sh refuses a `T2_LOCALVERSION` containing it. The
flavour names the AER change it carries, so with 9011 gone build.sh also
refuses `aer9011`. (A first rc6-4 plan kept the name
`7.3.0-rc6-4-t2-edge-aer9011`; it was never built.)

## AER: plain revert (operator decision 2026-10-06)

Alex Deucher reported on LKML (2026-10-06) that `eddba19b8b5f` ("PCI/AER:
Support Advisory Non-Fatal Errors", v7.3-rc1) breaks other, non-Apple boards
too and that reverting it fixes them. The operator's decision: "the correct
move is to revert the patch. Anything else we added in the last two days to
try to mitigate it on T2 should be removed." So:

- `patches/9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch` (the
  same revert as t2linux linux-t2-patches PR 70, first carried in `6d04bdc`)
  is the whole AER change. **Drop 9010 once the base tree contains an
  upstream fix for, or revert of, `eddba19b8b5f`**; `series_apply_test.sh`
  fails on the already-reverted hunks when that happens.
- The narrow quirk `9011` (`892cf12`, ANFE kept masked on the Apple T2
  Secure Enclave 106b:1802 only) is removed, not held. build.sh fails if it
  is found in `patches/` or `held/`.
- LKML thread: link to be recorded here by the operator (this repo's agent
  could not reach lore.kernel.org).

Audit of the 2026-10-04..06 changes in this repo against that decision
(class A = power-cut mitigation or experiment, removed; class B = unrelated,
kept; flagged = ambiguous, kept and left to the operator):

| Commit | Change | Class | Action |
|---|---|---|---|
| `892cf12` | 9011 narrow Apple 106b:1802 ANFE quirk ("replace 9010 ... with narrow 9011") | A | removed |
| `3882b01` (part) | 9010 moved to `held/` as a fallback | A | undone: 9010 back in `patches/` |
| `dd56f66`, `23e85e5` (parts) | 9011 manifest gate, `aer9011` flavour, 9011 tests/docs | A | gate, flavour, tests and docs now enforce 9010 / no quirk |
| `6d04bdc` | 9010 revert of `eddba19b8b5f` | kept (the decision) | in `patches/` |
| `2b693f2` | `reports/t2-port-v7.3-rc6/`: four APIC-revert test flavours (rc6-plain, rev7920, revcdb4, revapicboth); no patch in `patches/`, nothing built from it here | A (experiment record) | flagged: kept as evidence; no APIC revert is in the series |
| `dd56f66` (part) | `DPM_WATCHDOG=y` / `_ENABLED=n`, `EFI_VARS_PSTORE=y` (K2 / U2 "7.3 opportunities" review: suspend-resume hang capture and early-boot pstore) | ambiguous | flagged: kept; the commit gives a general diagnostics reason, not the power cut |
| `dd56f66` (part) | `DRM_PANIC_SCREEN="kmsg"`, `RTW89_8922DE=m`, `NTFS_FS_WOF_COMPRESSION=y`, `MODVERSIONS=y`, `CGROUP_DMEM` (now off, `5795c22`) | B | kept |
| `aaf5c6c`, `2bdb328`, `aadd7c6` | 9001 correction (CPU-offline ownership), 9507 held for soundness (Astra audit) | B | kept |
| `3882b01` (part) | 1003 t2bce_ave ERR_PTR, 5002 appletbdrm suspend/resume | B | kept |
| `613d897` | 9012 nouveau gcx_ready fix | B | kept |
| `ebac159`, `f9c9fe3`, `e6e1629`, `0f0357f`, `7c65e0f`, `2979015` | retire 7.2 carry, config gate, PROVENANCE hashes, test hardening, T2_CONFIG_ONLY | B | kept |

9503/9504 (2026-09-28, KaiT2en) and the `t2-debug/` boot-test tooling
(2026-09-29..10-03) predate the window and are not power-cut patches.

## AER: the upstream false-alarm fix is carried test-only (2026-10-08)

Upstream's follow-up to `eddba19b8b5f`, "PCI/AER: Skip error recovery on
false alarms" (Lukas Wunner, applied to `pci/for-linus` for v7.3), is carried
**test-only** in `test-patches/9013-…`, never in `patches/`.
`docs/ANFE-WUNNER-TEST-BUILD.md` and `scripts/anfe-wunner-test-build.sh` build
`7.3.0-rc6-5-t2-edge-anfe-wunner-test` (ANFE kept + false-alarm guard) with
`T2_ANFE_WUNNER_TEST=1`, which skips exactly `9010` and applies nothing else.
**The shipping choice is unchanged:** the default release is still `aer9010`
(`PKGREL=4`) with the plain `9010` revert applied and no `9011`; the test route
changes no operator-selected Kconfig and no file in `patches/`. It is built
with the pinned Forky gcc-16 toolchain, which rewrites 8 enumerated metadata
symbols (including 3 `CONFIG_CC_HAS_*` compiler-capability flags), so it is
**not** binary/runtime-equivalent to the trixie gcc-14 shipping reference; the
`reference/shipping` gate and `allowed-deltas` are unchanged.

## Series (`patches/`, 21 files; table in `patches/Readme.md`)

The t2linux T2 patches that apply on 7.3 (1001, 1002, 2008, 2009, 4001,
4003, 4004, 5001, 5002, 6001, 8001, 8002, 9002), our 7.3 ports of 6002 and
7001 (ec7085b), 1003 (t2bce_ave ERR_PTR fix), 9001 (Apple T2 early CPU
offlining, locally corrected; owns CPU offline, the t2smp DKMS module is
dropped), **9010** (revert of `eddba19b8b5f`, PCI/AER ANFE support), **9012**
(nouveau: upstream drm-misc-fixes 4d0e27041185, no runtime-suspend oops on
Turing/Ampere without GSP-RM; added 2026-10-06, not in the shipped
`7.3.0-rc6-3-t2-edge-aer9011`, first in the next respin), 9503 and 9504. All
21 apply to v7.3-rc6 with zero fuzz.

- **Held (`held/`, never applied):** 9507 (HDA direct-complete). build.sh
  does not read `held/`.
- **Removed 2026-10-06:** 9011 (narrow Apple AER quirk), see above.
- **Not carried:** 7002 (upstream in v7.3-rc1), applesmc 3001-3009 (t2smc
  owns the SMC), 7003 (iMac 5K, not ported; Linux 7.3 has no
  `imac5k_table[]`, the table and its missing sentinel exist only inside
  t2linux's patch), 9003 (Titan Ridge, not joining).
- **SMC: `t2smc` (DKMS), not the in-kernel `applesmc`.** build.sh fails if
  the final `.config` enables `CONFIG_SENSORS_APPLESMC`.
- **DKMS modules on T2:** t2smc and t2gmux on legacy kernels. The post-Christmas candidate provides Thunderbolt ordering through the kernel driver. They build
  against this kernel's headers with `W=1` and no warnings, and load on it.

## Config (`templates/default-config-debian` + the build.sh `scripts/config` block)

7.3 review (K2) on top of the rc6 config:

- `DPM_WATCHDOG=y`, `DPM_WATCHDOG_ENABLED=n`: compiled in, off. Test boot
  entries add `pm.dpm_watchdog_enabled=1` (installer job, not this repo); a
  device stuck in suspend/resume for 120 s then panics into pstore.
- `EFI_VARS_PSTORE=y` (was `m`), `DRM_PANIC_SCREEN="kmsg"` (the `qr_code`
  screen needs Rust, which is off, and silently fell back to `user`).
- `RTW89_8922DE=m`, `NTFS_FS_WOF_COMPRESSION=y`.
- `CGROUP_DMEM` **off** (was `y` in rc6-3, reverted for rc6-4). With it on
  the NVIDIA open module 615.71.09 (`nvidia-kernel-open-dkms`) fails to
  build: its conftest finds `dmem_cgrp_id`, and `os-interface.c:3031` still
  calls `dmem_cgroup_register_region(size, name)`, which takes a
  `const struct dmem_cgroup_init *` since 7.3 (`e11640b9cea4`). Every
  NVIDIA machine fell back to nouveau. Revisit when the pinned NVIDIA driver
  carries the fix (open-gpu-kernel-modules PR #1330).
- `MODVERSIONS=y` (genksyms): a DKMS module built against the wrong headers
  is refused instead of loading with the wrong layouts.
- **Unchanged on purpose:** `DRM_EFIDRM=n`/`FB_EFI=y` (and `DRM_VESADRM`/
  `FB_VESA`) — the early console on T2 Macs and PCs, the gmux handover and
  the rescue entry's fbdev path were not hardware-tested with efidrm.
  Revisit once rc6-4 has booted on T2 and PC hardware. Module signing stays `MODULE_SIG=y`,
  `MODULE_SIG_FORCE=n`, `LOCK_DOWN_KERNEL_FORCE_NONE=y`: in-tree modules are
  signed with the build's throwaway key, DKMS modules (unsigned or signed
  with dkms's own MOK key) load with a taint, never refused. Do not set
  `MODULE_SIG_FORCE` or a lockdown mode without a MOK enrolment flow.

## Gates on every build (`build.sh`)

- Manifest: 9010 and 9012 in `patches/`; 9011 in neither `patches/` nor
  `held/`; 9507 not in `patches/` and present in `held/`; 9001 carries
  `zalloc_cpumask_var`.
- Config: applesmc off, `T2BCE_{CORE,VHCI,AUDIO,DMA,AVE}=m`, every K2 choice
  above present in the final `.config`, then the shipping-config gate
  (`scripts/config-gate.sh` against the newest `reference/shipping/config-*`,
  now `config-7.3.0-rc6-4-t2-edge-aer9010`).
- Release string keeps its `-rcN` marker and never says `aerfix` or `aer9011`.
- PROVENANCE records source commit, repo commit, patch hashes and the applied
  `apple.c`, `intel.c` and `aer.c` hashes.

Static tests without a build: `tests/patch_set_test.sh`,
`tests/config_gate_test.sh`, `tests/patch_driver_test.sh`; with a kernel
source: `tests/series_apply_test.sh`.

## Boot-testing a kernel on a T2 Mac
1. `t2-debug/ncz-t2-debug-stage install <dir-with-image-and-headers-debs>`
   (hook suppressed, DKMS verified, ESP unchanged).
2. A spec line `TEST <title><TAB><kver><TAB>same` and
   `ncz-t2-debug-stage entries <spec>` (default stays "Stable (Default)").
3. One boot: set `default_selection` to the TEST entry, reboot, run
   `t2-debug/ncz-t2-bootcheck --expect-kernel <kver>` as root, restore the
   default.
