# T2 boot-log noise: kernel-side triage (7.3.0-rc6)

Date: 2026-10-11. Companion to `cix-installer` branch
`fix/t2-console-noise-20261011`. Full per-message table:
`~/Projects/oc-mission-20261010/t2noise/REPORT.md`.

Only one observed boot-log line is a genuine kernel defect that this repo
should carry a patch for; the rest are mainline/t2linux incidents or benign
firmware quirks. None are fatal, and none are console-visible on a
`quiet loglevel=3` boot (all are `KERN_ERR`; the console shows level < 3).

## Fixed here

### `dpc …: probe with driver dpc failed with error -524` (patch 9013)

*Source:* `drivers/pci/pcie/portdrv.c` `get_port_device_capability()`.

97ca178c899d ("PCI/DPC: Allow DPC on all Downstream Ports when OS controls
AER") advertised `PCIE_PORT_SERVICE_DPC` for any port with a DPC capability
once the host bridge has native AER, dropping the per-port AER test.
`dpc_probe()` still declines such a port with `-ENOTSUPP` when
`pcie_aer_is_native()` is false, which is always the case for a port with no
AER *capability*. On Apple T2 Macs (Intel Cannon Lake PCH) the chipset root
ports expose DPC but are not AER-capable, so both boot log:

```
dpc 0000:00:1b.0:pcie008: probe with driver dpc failed with error -524
dpc 0000:00:1c.0:pcie008: probe with driver dpc failed with error -524
```

Patch 9013 gates the DPC service on `dev->aer_cap` (unless `pcie_ports=
dpc-native` deliberately forces DPC without AER ownership). DPC is not enabled
on these ports either way, so nothing is lost. Measured on LAPTOP-A and LAPTOP-C
(running 7.3.0-rc6-4-t2-edge-aer9010): present on both, absent on the non-T2
LAPTOP-B control.

On the 7.4 line 9013 is replaced by Lukas Wunner's v2 series (patches/7.4
7101-7107, see docs/PATCHES-7.4.md): `dpc_probe()` stops requiring an AER
capability, so DPC binds on these ports instead of the service being hidden.

## Mainline / t2linux candidates (not carried here)

* **`integrity: Reading UEFI Secure Boot Certs is not supported on T2 Macs.`**
  `security/integrity/platform_certs/load_uefi.c` `load_uefi_certs()`, from the
  t2linux/KaiT2en T2-detect series. It is a `pr_err` for a permanent T2
  limitation (reading `db`/`dbx` faults Apple firmware). A one-line demote to
  `pr_info` is appropriate; it belongs in the t2linux series, not as a local
  override of a file t2linux already edits.
* **`x86/cpu: SGX disabled or unsupported by BIOS.`**
  `arch/x86/kernel/cpu/feat_ctl.c:192`, `pr_err_once`, only reaches here because
  `enable_sgx_kvm || enable_sgx_driver`. Benign on hardware with SGX off;
  candidate demote.
* **`hid_sensor_rotation HID-SENSOR-20008a.2.auto: probe … -22`**
  `drivers/iio/orientation/hid-sensor-rotation.c`: probe fails when
  `hid_sensor_parse_common_attributes()` finds no matching report in the Apple
  HID descriptor. The rotation sensor is unusable; nothing depends on it. A
  descriptor-driven quirk (skip rather than fail probe) is a kernel candidate,
  not obviously correct enough to carry yet.
* **`Bluetooth: hci0: BCM: firmware Patch file not found … 'brcm/BCM.hcd'`**
  `drivers/bluetooth/btbcm.c`: no `bcm_uart_subver_table[]` entry for LMP
  subver `0x3032` (BCM4364B3) and no OF board name on x86/ACPI, so the only
  candidate is the generic fallback. Adding a `0x3032 -> "BCM4364B3"` entry
  only changes the requested filename; it does not conjure the (non-
  redistributable) patchram. Cosmetic.

## Benign firmware quirks (no action)

`ACPI Error: AE_ALREADY_EXISTS` duplicate SSDTs, `Unable to locate IOAPIC for
GSI 34` (device uses MSI), `intel-lpss INT34BA:00 … -22` (no IRQ in `_CRS`),
`intel_pch_thermal … INT A` (MSI-only), `thunderbolt … device links … missing`,
`amdgpu Fence fallback timer`, `CG_TACH_STATUS` — all present identically on the
stable control and on the non-T2 control; documented in
`docs/T2-DMESG-TRIAGE.md` and the mission report.
