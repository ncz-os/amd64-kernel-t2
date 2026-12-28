# Android binder (Waydroid): porting note

Every NCZ kernel must have binder, binderfs and the devices
`binder,hwbinder,vndbinder`.

| Kernel | Driver | Options |
|---|---|---|
| up to 7.3 | C | `ANDROID_BINDER_IPC`, `ANDROID_BINDERFS` |
| 7.4 and later | Rust only | `RUST`, `ANDROID_BINDER_IPC_RUST` (binderfs is part of the driver; there is no separate symbol) |

`build.sh` picks the driver from the source tree (`scripts/t2-binder.sh`), so a
new release such as 7.4.1 needs no edit here. The build fails if the final
`.config` lacks any of the options (`t2_binder_check`), or if the Rust driver
stops building binderfs.

## Toolchain (Rust driver)

- `rustc`, `rust-src`, `bindgen` (installed by `build.sh`); `make rustavailable`
  must pass.
- `dwarves` (pahole 1.24 or later) to keep BTF together with Rust.
- With `MODVERSIONS`, also `GENDWARFKSYMS`.

## When porting

1. Run `bash tests/binder_gate_test.sh`.
2. After the build, check `binder=` in the PROVENANCE file.

The Sky1 kernel carries the same options in its line config fragment
(`arch/arm64/configs/sky1-ncz-r316.config` in linux-cix); cix-installer's
`build/kvm-kernel-gate.sh` rejects any kernel config without them.
