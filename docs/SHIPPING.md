# Shipping line (2026-10-04)

`master` is the shipping T2 kernel line: stable kernel.org v7.2.x plus the t2linux series, built as `<ver>-<rel>-t2-trixie`.

- **Shipping kernel: 7.2.9-2-t2-trixie.** 7.2.8 is retired (last shipped 7.2.8-3).
- **SMC: `t2smc` (DKMS), not the in-kernel `applesmc`.** patch_driver.sh skips t2linux's `3[0-9][0-9][0-9]-applesmc-*` patches and
  build.sh fails the build if `CONFIG_SENSORS_APPLESMC` is enabled. Booting a kernel with both loads two drivers on `APP0001:00`
  (read length mismatches); this happened with 7.2.9-1 and is why 7.2.9-2 exists.
- **DKMS modules:** t2smc, t2gmux, t2smp, t2thunderbolt (sources live in cix-installer `assets/kernel/<name>/`).
- **Overlays (`patches/`)** shadow t2linux files of the same name: 6002 (UCLK DPM defer), 9503 (brcmfmac BCM4377 D3 ACK), 9504 (touchbar PM),
  9507 (HDA direct-complete), and a 7003 copy that adds the missing `{ }` sentinel to `imac5k_table[]` (upstream bug, drop it when t2linux fixes it).
- **Gate:** build.sh compares the final `.config` with the newest `reference/shipping/config-*`; any unexpected symbol change fails the build.
- **No 7.3 on amd64** until the build-host power-cut on 7.3.0-rc4/rc5 is explained (see applesmc-7.3-rc4-PORT-STATUS.md and the t2-debug entries).

## Boot-testing a kernel on a T2 Mac
1. `t2-debug/ncz-t2-debug-stage install <dir-with-image-and-headers-debs>` (hook suppressed, DKMS verified, ESP unchanged).
2. A spec line `TEST <title><TAB><kver><TAB>same` and `ncz-t2-debug-stage entries <spec>` (default stays "Stable (Default)").
3. One boot: set `default_selection` to the TEST entry, reboot, run `t2-debug/ncz-t2-bootcheck --expect-kernel <kver>` as root, restore the default.
