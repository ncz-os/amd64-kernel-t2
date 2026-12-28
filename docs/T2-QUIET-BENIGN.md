# T2 boot log — remaining benign/quiet items, fixed at the source

Follow-on to `docs/T2-BOOT-NOISE.md` (branch `fix/t2-dpc-spurious-probe-20261011`).
This branch carries the two kernel-side changes that a 2026-10-11 all-level
live pass on LAPTOP-A (MacBookPro16,1), LAPTOP-C (MacBookPro16,1) and LAPTOP-B
(non-T2 control) showed were still fixable *in the kernel*.

Everything here is a demotion or an accurate identification of a condition
that is **not an error**. No MCE/AER/EDAC/panic/oops path is touched, and the
console loglevel floor of 3 is untouched (all of these lines are `KERN_ERR`,
i.e. already off the console at `loglevel=3`; they live only in `dmesg`).

## Patches

Applied by `build.sh` with `patch -p1`, in filename sort order.

| file | what | before → after |
|---|---|---|
| `patches/9101-integrity-T2-cert-skip-is-info-not-error.patch` | `security/integrity/platform_certs/load_uefi.c` | `integrity: Reading UEFI Secure Boot Certs is not supported on T2 Macs.` `pr_err` → `pr_info` |
| `patches/9102-bluetooth-btbcm-identify-BCM4364B3-and-quiet-T2-rom-patchram.patch` | `drivers/bluetooth/btbcm.c` | add LMP subver `0x3032 → BCM4364B3`; on the Apple-T2 DMI set, `Bluetooth: hci0: BCM: firmware Patch file not found, tried:` / `BCM: 'brcm/BCM.hcd'` `bt_dev_err` → `bt_dev_info` |

Both are against vanilla `v7.3-rc6` and apply cleanly (`patch -p1 --dry-run`
OK). Neither file is touched by any other patch in `patches/`, so order is
immaterial beyond the filename sort.

## Rationale (why each is proven benign)

### 9101 — integrity cert skip

`load_uefi_certs()` has a mainline DMI quirk (`uefi_skip_cert`) that skips
reading the UEFI `db`/`dbx` variables on Apple T2 Macs because doing so page
faults Apple's firmware and disables EFI runtime services. Taking the quirk is
the *designed* behaviour; the message is informational. It is not a
signature-verification failure and nothing consumes the level.

### 9102 — Bluetooth BCM4364B3

The T2 combo Bluetooth is a UART chip (`hci_uart` + `btbcm`). On
MacBookPro16,1 it is a **BCM4364B3**:

```
Bluetooth: hci0: BCM4364B3 Trinidad Olympic GEN (MFG)
Bluetooth: hci0: BCM (001.016.050) build 0082      # subver 0x3032, no table entry
Bluetooth: hci0: BCM: firmware Patch file not found, tried:
Bluetooth: hci0: BCM: 'brcm/BCM.hcd'
```

* `bcm_uart_subver_table[]` had no entry for subver `0x3032`, so the chip is
  logged anonymously and the driver falls back to the generic `brcm/BCM.hcd`.
  9102 adds the entry; the chip is named and the chip-specific name
  `brcm/BCM4364B3.hcd` is tried first.
* **No board-specific `.hcd` exists** to load. Checked the real firmware set on
  the running hosts (`/lib/firmware/brcm`): the only `.hcd` present is
  `BCM-0a5c-6410.hcd → BCM-0bb4-0306.hcd`, a USB-attached (`<vid>-<pid>.hcd`)
  file for a different controller that the UART path never requests. The
  `brcmbt4377b3-apple,formosa.{bin,ptb}` files are for the **BCM4377** PCIe
  controller driven by `hci_bcm4377`, not this UART chip. Apple's UART patchram
  is not redistributable, and the controller is fully functional on ROM
  firmware (Bluetooth comes up and pairs). So the honest fix is the accurate
  identification plus not reporting the expected miss as an error.
* The Apple-T2 DMI table already existed (as
  `disable_broken_read_transmit_power`); it is renamed to `apple_t2_dmi`
  because a second quirk is now keyed off it. The "Read LE Min/Max Tx Power"
  quirk it drives is unchanged. Machines not in the table (any non-T2 UART
  Broadcom) keep the error-level message.

## Considered and deliberately NOT patched

* **`x86/cpu: SGX disabled or unsupported by BIOS.`** — `pr_err_once()` in
  `arch/x86/kernel/cpu/feat_ctl.c`. Mainline has no clean level change; it also
  appears on the non-T2 control (LAPTOP-B), so it is not T2-specific. Left as
  is.
* **`amdgpu ... Fence fallback timer expired on ring sdma0`** — `dev_warn()` in
  `amdgpu_fence_fallback()`: the SDMA IRQ was missed and the fallback timer
  recovered the fence. It is a *recovery* diagnostic, not a failure, and it is
  WARN (off-console). Upstream has no fix; left as is.
* **`amdgpu ... Got zero output on CG_TACH_STATUS reading!`** —
  `dev_warn_once()` in `smu_v11_0_get_fan_speed_rpm()`: the Navi14 dGPU exposes
  no fan tachometer (the Mac chassis fans are driven by the SMC/`t2smc`), so
  the tach reads zero and RPM is reported as 0. Expected; left as is.
* **BT `failed to write update baudrate (-16)` / `Failed to set baudrate`** —
  the Apple ACPI describes no reset GPIO for the UART controller
  (`hci_uart_bcm: No reset resource, using default baud rate`), so the HCI runs
  at the ROM default baud and the baud-change command is refused. Benign; left.
* **`hci_uart_bcm ... Unexpected ACPI gpio_int_idx: -1` /
  `Unexpected number of ACPI GPIOs: 0`** — same ACPI description limitation;
  WARN; left.

## Companion userspace fix (not in this repo)

`hid_sensor_rotation` probe failure (`HID-SENSOR-20008a`, device 05AC:8104) —
Apple's HID sensor descriptor omits the standard sensor common-attribute
report, so `hid_sensor_parse_common_attributes()` fails and the driver logs
`failed to setup common attributes` / `No report with id 0xffffffff found`.
The device is unusable and nothing depends on it, so it is fixed on the
installer side by not binding the driver (modprobe blacklist), which removes
all three lines at once — see `cix-installer`
`post-install/55-t2-firmware.sh` on branch `fix/t2-fixall-20261011`.
