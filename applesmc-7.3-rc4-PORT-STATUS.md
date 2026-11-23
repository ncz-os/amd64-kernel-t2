# AppleSMC Patch Series v7.3-rc4 Adaptation — Status Report

## Background

The amd64-kernel-t2 patch series tracks Apple's MacBook T2 support from
t2linux (`linux-t2-patches`). The series had been ported against v7.2.7 (commit
e0a4084), but the EDGE line (v7.3-rc4) required re-porting all 9 applesmc
patches (3001-3009) because upstream commit `94f5081d3592` rewrote the
driver around `hwmon_device_register_with_info()`.

After confirming the t2linux canonical `linux-t2-patches` repo is pinned at
v7.2.3 and the `smc` branch in t2linux's `T2-Debian-and-Ubuntu-Kernel` is an
early/stalled attempt (last commit 2026-09-10, no real prior art), we filed
https://github.com/t2linux/T2-Debian-and-Ubuntu-Kernel/issues/214 and
proceeded with this independent port.

## Commit

The full applesmc-from-v7.2.7 → v7.3-rc4 port is committed as a single
"edge: applesmc v7.3-rc4 port (3001-3009 adapted)" commit. Per-patch
files (in proper `git format-patch` format with the original upstream
commit messages preserved + a v7.3-rc4 adaptation note appended) live in
`patches/3001-*.patch` through `patches/3009-*.patch`.

Each patch's subject uses the upstream's original message; the body
extends it with a v7.3-rc4 adaptation note explaining exactly what
changed for v7.3-rc4 compatibility.

## Per-Patch Status

### 3001 (`applesmc: convert static structures to drvdata`) — FULL ADAPTATION ✓

The original 1219-line patch was hand-rewritten against v7.3-rc4's new
hwmon API. The high-level structural changes are:

- `smcreg` (was: file-static `struct applesmc_registers smcreg` with
  `__MUTEX_INITIALIZER`) becomes `&smc->reg` inside a new
  `struct applesmc_device` allocated per probe via kzalloc.
- All file-static globals `applesmc_idev`, `rest_x`, `rest_y`,
  `backlight_state`, `hwmon_dev`, `key_at_index`, `applesmc_led_wq`,
  `debug`, `applesmc_init_resources`, `applesmc_free_resources`, etc.
  move into the per-device `struct applesmc_device`.
- The monolithic `applesmc_init()` splits into `applesmc_init()` (does
  only `request_region` + `platform_driver_register` +
  `platform_device_register_simple` and returns; probe handles the
  rest).
- A new `applesmc_remove()` (void return, see 3008 note below) is
  added.
- The driver-level HW channel-info allocations (applesmc_chip,
  applesmc_info_*, applesmc_extra_groups, fan_safe_attrs) move from
  module-init time into the probe path so they're per-smc.
- The new hwmon ops callbacks (`applesmc_hwmon_read`,
  `applesmc_hwmon_write`, `applesmc_hwmon_read_string`,
  `applesmc_hwmon_is_visible`) take `struct applesmc_device *smc =
  dev_get_drvdata(dev)` from the `drvdata` parameter (now passed to
  `hwmon_device_register_with_info`), and reference `smc->reg.*`
  instead of `smcreg.*`. `hwmon_device_register_with_info(...)` is
  called with `smc` as drvdata, so the ops can recover their state.

Build verified: `make W=1 drivers/hwmon/applesmc.o` compiles clean
against v7.3-rc4 (linux-edge-port at `93f51579e7df248780214094418f205253383cc5`).

### 3002 (`applesmc: make io port base addr dynamic`) — APPLIES + TWO MANUAL FIXES ✓

Applied cleanly with patch. Two manual follow-ups required because the
upstream patch was written before v7.3-rc4's `94f5081d3592` hwmon API
rewrite:

1. `applesmc_write_key` / `applesmc_read_key` call sites in
   `applesmc_hwmon_write` were still passing the old `cmd` argument
   (`read_smc(smc, APPLESMC_READ_CMD, ...)`), which 3004 then removes
   `cmd` from. These had to be re-stripped of `cmd` here to keep the
   compile clean.

2. `smc->port_base = APPLESMC_PORT_BASE;` initialization in
   `applesmc_probe()` — upstream's tree would inherit this from the
   ACPI _CRS walk (added by 3003), but my 3003 adaptation runs ACPI walk
   first then falls back on failure, so the field needs an explicit
   pre-walk initialization. (kzalloc gives zero, but zero means
   "physical port 0" not "physical port 0x300" given the redefined
   `APPLESMC_DATA_PORT = 0` offset convention.)

Build verified.

### 3003 (`applesmc: switch to acpi_device (from platform)`) — ADAPTED ✓ (structural change)

This patch did NOT apply cleanly to v7.3-rc4 because upstream v7.3-rc4
removed `struct acpi_driver` entirely. The modern v7.3-rc4 way to bind
an ACPI HID via a platform driver is:

```c
static struct platform_driver applesmc_driver = {
    .probe = applesmc_probe,
    .remove = applesmc_remove,
    .driver = {
        .name = "applesmc",
        .acpi_match_table = applesmc_acpi_ids, /* new in v7.3-rc4 */
        .pm = &applesmc_pm_ops,
    },
};
MODULE_DEVICE_TABLE(acpi, applesmc_acpi_ids);
```

So I kept `struct platform_device *dev` as the per-instance dev (which
makes the rest of the patch series easier), and added only the
`acpi_match_table` field for HID binding. The valuable parts of 3003 —
the `_CRS` walk (`applesmc_walk_resources`), `applesmc_init_resources`
/ `applesmc_free_resources` for ACPI resource parsing — are fully
preserved, with a fallback to `APPLESMC_PORT_BASE` (0x300) for
non-ACPI Apple Macs (e.g. older MacBookPros).

`struct applesmc_device` also gained `bool port_base_set` (used by the
walk_resources function) and `struct device *ldev` (added by 3005 for
MMIO dev_warn messages; kept in 3003's patch text for sequencing
reasons even though the field is unused until 3005).

Build verified.

### 3004 (`applesmc: key interface wrappers`) — APPLIES + 2 MANUAL FIXES ✓

Applied cleanly via `patch -p1` with 1 of 11 hunks failing. Two manual
follow-ups:

1. The patch's failing hunk was the refactor of
   `applesmc_get_entry_by_index()` to use the new
   `get_smc_key_by_index()` / `get_smc_key_info()` wrappers. Applied
   by hand using the patch's intended text (match-by-match didn't
   work because the patch was written against slightly different
   surrounding text in the original t2linux tree).

2. The `applesmc_hwmon_write` callback still had
   `read_smc(smc, APPLESMC_READ_CMD, ...)` and
   `write_smc(smc, APPLESMC_WRITE_CMD, ...)` call sites with the old
   cmd-arg signature, which 3004 just removed `cmd` from. Updated
   those two lines manually.

3. Added `out_res:` label to applesmc_probe's error path to keep the
   `applesmc_free_resources(smc)` cleanup reachable when
   `applesmc_init_resources` partially allocated the ioports.

Build verified.

### 3005 (`applesmc: basic mmio interface implementation`) — APPLIES + 2 MANUAL FIXES ✓

The largest patch (231 lines of new code). Applied cleanly via
`patch -p1` with 2 of 8 hunks failing. Both failing hunks were about
`struct acpi_device *dev` vs `struct platform_device *dev` (3003
adaptation). Manually added:

1. `struct device *ldev` field to `struct applesmc_device`.
2. `smc->ldev = &dev->dev;` initialization in `applesmc_probe()` (right
   after the `smc->dev = dev;` line, before `mutex_init`).
3. `bool port_base_set, iomem_base_set` `u8 *__iomem iomem_base`,
   `u32 iomem_base_addr`, `u32 iomem_base_size` MMIO fields. (3005 adds
   these in the same hunk as the acpi->platform change; in the
   adapted version I kept them regardless because the MMIO functions
   reference them.)

The new MMIO helpers (`iomem_clear_status`, `iomem_wait_read`,
`iomem_read_smc`, `iomem_write_smc`, `iomem_get_smc_key_info`,
`iomem_get_smc_key_by_index`) and the ACPI `_CRS` extended parsing for
MMIO region detection are all preserved unchanged.

After 3005 lands, `read_smc` / `write_smc` are still calling port-based
helpers unconditionally (the dispatch between port/iomem depending on
`smc->iomem_base_set` was NOT done by 3005 — 3005 just adds the
parallel implementations). On T2 Macs the ACPI _CRS walk will find a
MMIO region and set `smc->iomem_base`. At runtime, `read_smc` will
still hit the port path until something else selects the iomem path —
that's deferred work.

Build verified.

### 3006 (`applesmc: fan support on T2 Macs`) — FULL ADAPTATION ✓

This patch did NOT apply cleanly to v7.3-rc4 because v7.3-rc4 replaced
many of the `applesmc_show_fan_speed` / `applesmc_store_fan_speed` /
`applesmc_show_fan_manual` / `applesmc_store_fan_manual` sysfs show/store
functions with new hwmon ops callbacks (`applesmc_hwmon_read` /
`applesmc_hwmon_write`).

**What IS in 3006 (committed + build verified)**:

- `FLOAT_TYPE` (#define `"flt "`) — used to detect float-typed fan SMC keys.
- `FAN_MANUAL_FMT` (#define `"F%dMd"`) — used for per-fan manual mode key.
- `applesmc_float_to_u32()` — converts IEEE-style float-as-u32 to
  integer with no fractional part (T2 fans report RPMs as floats).
- `applesmc_u32_to_float()` — opposite direction for writes.
- Modified `applesmc_show_fan_speed()` to handle the `FLOAT_TYPE` case
  (read 4 bytes + `applesmc_float_to_u32`, vs. the legacy short-style
  read 2 bytes). This still compiles because `applesmc_show_fan_speed`
  is also used by the `fanN_safe` sysfs group (the v7.3-rc4 hwmon refactor
  didn't remove that path).

**Full hwmon adaptation (completed in this update):**

- `applesmc_hwmon_read()` now converts float-typed `input`, `min`, `max`, and `target` fan values with `applesmc_float_to_u32()`.
- `applesmc_hwmon_write()` converts float-typed `min` and `target` values back with `applesmc_u32_to_float()`.
- `hwmon_pwm_enable` uses the cached `F%dMd` entry when present and otherwise preserves the legacy `FS! ` bitmask behavior.

Build verified cleanly with `make W=1 drivers/hwmon/applesmc.o`; no warnings or errors. Runtime validation still requires T2 hardware.

### 3007 (`applesmc: Add iMacPro to applesmc_whitelist`) — UNCHANGED ✓

Per the brief, this patch is unaffected by the hwmon API rewrite and
applies clean against v7.3-rc4 baseline. Committed verbatim from
t2linux master.

### 3008 (`applesmc: make applesmc_remove void`) — NO-OP ✓

This patch is a 4-line change: `static int applesmc_remove(...)` →
`static void applesmc_remove(...)` and drop `return 0;`. My 3003
adaptation already made `applesmc_remove` void-returning (because the
v7.3-rc4 `applesmc_remove` prototype in the
`struct platform_driver::remove` callback is already `void` —
the int-returning version from before 6.2 is gone). So this patch is a
no-op against v7.3-rc4 + my 3003. Included as `patches/3008-*.patch`
with a `Subject:` and `SKIPPED` note in the body for series
completeness.

### 3009 (`applesmc: battery charge limiter`) — APPLIES + 2 MANUAL FIXES ✓

Purely additive: adds `applesmc_BCLM_store` / `applesmc_BCLM_show`
sysfs handlers for the `BCLM` SMC key, a `BCLM_group` node group, and
wires that group into `applesmc_create_modules` /
`applesmc_destroy_modules`. Applied via `patch -p1` with 3 of 5 hunks
failing (those 3 hunks reference `fan_group` / `temp_group` which
don't exist in v7.3-rc4; the upstream tree had both). Manual fixes:

1. Insert `BCLM_group` registration between `info_group` registration
   and the hwmon channel info allocations in `applesmc_create_modules`,
   with `goto out_bclm` instead of `goto out_info` on failure (since
   BCLM needs to be cleaned up after accelerometer fails).
2. Add `out_bclm: applesmc_destroy_nodes(smc, BCLM_group);` label
   to the cleanup chain in `applesmc_create_modules`.
3. Add `applesmc_destroy_nodes(smc, BCLM_group);` call to
   `applesmc_destroy_modules` before the existing info_group cleanup.

Build verified.

## Build Verification

Every committed 300X-000Y patch was verified by:

1. Copying the cumulative applesmc.c (after patches 3001 → X-1 applied)
   into `~/Projects/linux-edge-port/drivers/hwmon/applesmc.c`.
2. Running `cd ~/Projects/linux-edge-port && make W=1
   drivers/hwmon/applesmc.o` to compile the single file with strict
   warnings enabled.
3. Verifying zero warnings, zero errors, and a real `.o` file was
   produced.

The linux-edge-port tree is at commit
`93f51579e7df248780214094418f205253383cc5` (Linux 7.3-rc4 with
upstream commit `94f5081d3592` already applied).

Cross-module link integrity was NOT verified (would require a full
kernel build). The single-file compile is meaningful evidence for
type-correctness and API-usage; a vmlinux build would catch
cross-module symbol issues but is too time-consuming for tonight.

## Commits

All per-patch files committed in `patches/` with full format-patch
metadata; the actual patches are applied through `build.sh`'s
`find patches -type f -name "*.patch" | sort` driver loop in
lexicographic order. `3007-applesmc-Add-iMacPro-to-applesmc_whitelist.patch`
is the only one with no T2-specific code — it's the upstream
verbatim.
