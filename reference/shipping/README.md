# reference/shipping

Kernel configs of the kernels that actually ship (taken from `/boot/config-*`
of a running host).  The config gate in `build.sh` compares every new build
with the newest file here and aborts the build on any unexpected difference.

This guard exists because `7.2.9-1` shipped with `CONFIG_SENSORS_APPLESMC=m`
by mistake — the in-kernel driver binds `APP0001:00` next to the `t2smc` DKMS
module — and nothing in the build caught it.  `7.2.8-3` had it off, and it was
the only `.config` difference.

## How the gate behaves

`build.sh` runs `scripts/config-gate.sh .config <newest reference> \
reference/shipping/allowed-deltas` right after `make olddefconfig`.  The gate
normalizes both configs (`CONFIG_X=v` and `# CONFIG_X is not set` → `CONFIG_X=n`),
ignores comments and build-host toolchain symbols (`CONFIG_CC_*`, `GCC_*`,
`LD_*`, `AS_*`, `RUSTC_*`, `CLANG_*`, `PAHOLE_*`, `BINDGEN_*`), and prints every
difference as `CONFIG_X: ref=<v> new=<v>`.  It exits `0` only when every
difference is matched by an allowed-deltas rule, `1` otherwise.

The *newest* reference is the `config-*` file whose version sorts highest under
`sort -V` (not by mtime, which is unreliable after a fresh checkout).

A release build always runs this comparison: the release container entry stops
with an error when `T2_CONFIG_GATE=skip` is set.

## Refreshing the reference when a new kernel ships

When a new kernel (say `7.3.0-1`) has been built, tested, and is running on the
target Mac, capture its final config and add it here:

1. Copy the running kernel's config into the reference directory:
   `cp /boot/config-$(uname -r) reference/shipping/config-7.3.0-1-t2-edge-aer9010`
2. Review the diff against the previous reference so the promotion is a
   deliberate decision, not an accident:
   `scripts/config-gate.sh reference/shipping/config-<new> \
      reference/shipping/config-<previous>` (keep the previous file until the new kernel ships)
   Any difference you did not intend is a bug to fix before shipping.  If the
   difference is intended, record it (see below).
3. Commit the new reference.  Until it exists, every build keeps being checked
   against the previous shipping config — which is the safe default.

Prefer promoting a config that has already shipped and booted, so the reference
is always a known-good state rather than a build artifact.

## When to allow a delta

Add a rule to `reference/shipping/allowed-deltas` only when a `.config`
difference from the reference is intended and reviewed.  For example, if a new
kernel legitimately gains an unrelated option:

1. Confirm the diff is genuinely harmless and explain *why* in the rule's
   comment.
2. Add the narrowest regex that covers it, anchored to the exact symbol, e.g.
   `^CONFIG_EXAMPLE_DRIVER$`.  Avoid broad patterns like `^CONFIG_SENSORS_` —
   they would mask the next AppleSMC regression too.
3. Re-run the gate until it exits `0`, and note the reason in the commit
   message / PR.

Never allow a delta to hide a driver that conflicts with a T2 DKMS module
(`CONFIG_SENSORS_APPLESMC`, the `MACSMC` family, …).  Fix the config instead.

## Current reference (unified 7.3, release name decision 2026-10-08)

`config-7.3.0-rc6-t2-ncz` (the gate uses it; it sorts highest under `sort -V`).
It is **byte-identical** (sha256
`7725fec798f6108b267ed3add0a19c5d294e86c9450a64beb8afe7b24d043522`) to
`reference/testing/config-7.3.0-rc6-5-t2-edge-anfe-wunner-test`: the actual
generated config from the pinned Debian **forky** snapshot `20261007T202437Z`
(gcc 16.2.0-3, binutils 2.47-6, pahole 1.32), derived on WORKER-A from the
clean baseline `3ceb99c9ce1c312de34b593bbdcc7bb3d07399a9` with the unchanged
`build.sh T2_CONFIG_ONLY=1`, `KERNEL_REF=v7.3-rc6`
(`a90ee4305c4a5df72c11b31dacfdc76e00fcf78a`), the full normal 21-patch series
and apt pinned to the snapshot; no flag was toggled and no gate skipped.

This is the shipping reference for the clean release build
(`scripts/release-build.sh`) so the gate compares like-for-like: that build
runs on the same Forky/gcc-16 toolchain, not the old trixie/gcc-14 line.

The requested kernel release is the exact `7.3.0-rc6-t2-ncz`
(`T2_LOCALVERSION=-t2-ncz`, empty `CONFIG_LOCALVERSION`, `LOCALVERSION_AUTO`
off); the Debian package revision is a **separate** `PKGREL` field and never
appears in the kernel-release name.

### Documented diff vs the previous shipping reference

Against `config-7.3.0-rc6-4-t2-edge-aer9010` the only differences are the
**exact, enumerated 8 toolchain-metadata symbols** listed in
`reference/testing/README.md` (`CONFIG_CC_VERSION_TEXT`, `CONFIG_GCC_VERSION`,
`CONFIG_AS_VERSION`, `CONFIG_LD_VERSION`, `CONFIG_PAHOLE_VERSION`,
`CONFIG_CC_HAS_COUNTED_BY`, `CONFIG_CC_HAS_COUNTED_BY_PTR`,
`CONFIG_CC_HAS_MULTIDIMENSIONAL_NONSTRING`). No functional Kconfig symbol
changed: `scripts/config-gate.sh` compares 9891 functional symbols between the
two with zero differences. The three `CONFIG_CC_HAS_*` entries are
compiler-capability flags gcc 16 sets; they enable code paths/annotations that
the gcc-14 build omits, so this is **not** a claim of an identical binary or
runtime versus the old trixie release. `T2_CONFIG_GATE=skip` remains a
non-starter here; the release route refuses it in `build.sh` and in the
container entry.

The previous file `config-7.3.0-rc6-4-t2-edge-aer9010` stays until the new
release ships, and `config-7.3.0-rc6-3-t2-edge-aer9011` stays until rc6-4
ships.

History: `config-7.3.0-rc6-4-t2-edge-aer9010` (the previous gate reference)
was the rc6-3 reference with one change, `# CONFIG_CGROUP_DMEM is not set`,
derived the same way (`T2_CONFIG_ONLY=1 PKGREL=4`; the derived file differs
from rc6-3 only on that line). `CGROUP_DMEM=y` broke the NVIDIA open module
615.71.09 (see `docs/SHIPPING.md`). It was first committed as
`config-7.3.0-rc6-4-t2-edge-aer9011`; the AER change from the 9011 quirk to
the 9010 revert (2026-10-06) touches no Kconfig symbol, so only the file
name changed. The full build of `7.3.0-rc6-4-t2-edge-aer9010` (BUILDER-B,
2026-10-06, repo `e6df9b2`) reproduced it byte for byte. The rc6-3 file stays
until rc6-4 ships.

Previous: `config-7.3.0-rc6-3-t2-edge-aer9011`. The 7.2.9-2 reference is retired with
the 7.2 line (git history keeps it). 37 Kconfig symbols were removed or
renamed between v7.2 and v7.3 (for example `PROC_SYSCTL` folded into
`SYSCTL`, `HAVE_GENERIC_VDSO` renamed `VDSO_DATASTORE`, `CRYPTO_LIB_AESGCM`
replaced by `CRYPTO_LIB_AES_GCM`, the Xen PVHVM, EFS/VxFS and OVS tunnel
symbols removed), so a 7.3 build could never pass against the 7.2.9 file.

This reference was not copied from a running host: no 7.3 kernel had been
accepted on T2 hardware yet. It was derived from exactly the series and
template the build uses (`T2_CONFIG_ONLY=1 ./build.sh`, which stops after
`make olddefconfig` and the config checks), and the full build of
`7.3.0-rc6-3-t2-edge-aer9011` reproduced it (its `kernel_config_*` passes the
gate with zero differences). Against the previously staged
`7.3.0-rc6-2-t2-edge-aerfix` config it differs only by the reviewed K2
choices: `DPM_WATCHDOG=y` (`DPM_WATCHDOG_ENABLED=n`, timeouts 120 s),
`EFI_VARS_PSTORE=y`, `DRM_PANIC_SCREEN="kmsg"`, `RTW89_8922DE=m`,
`NTFS_FS_WOF_COMPRESSION=y`, `CGROUP_DMEM=y`, `MODVERSIONS=y` (`GENKSYMS`,
`BASIC_MODVERSIONS`, `ASM_MODVERSIONS`). Replace it with `/boot/config-*` of
the kernel once it has been accepted on LAPTOP-A, and again at 7.3.0 final.
