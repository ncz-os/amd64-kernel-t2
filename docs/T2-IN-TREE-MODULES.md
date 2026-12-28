# Apple T2 modules in the NCZ kernel image

Linux 7.3.10 (the flat patch line) and 7.4.0 (the 7.4 series) share
`1004-Add-Apple-T2-platform-modules.patch`. The build checks the final
Kconfig and requires `t2smc` and `t2gmux` under
`kernel/drivers/staging/t2-apple/` and `thunderbolt` under
`kernel/drivers/thunderbolt/` in the finished `linux-image`. The kernel's
Thunderbolt driver provides the ordering links previously supplied by
`t2thunderbolt`. The existing kernel series handles T2 CPU offlining.

The NCZ config disables `APPLE_GMUX` so `t2gmux` has exclusive ownership of
the gmux device ID; its Kconfig entry enforces the same exclusion.
`SENSORS_APPLESMC` is built as a module for Macs without a T2: patch 9604
lets `t2smc` bind only when the T2 bridge (106b:1801) is present and
`applesmc` only when it is not. The shared gmux detection
helpers are enabled by either gmux driver, so ACPI backlight selection and
VGA switcheroo can still detect the hardware with `T2GMUX=m`. The old
`apple-gmux` module's `force_igd` parameter goes away with that driver.
`t2gmux` retains its own `boot_gpu` parameter.

## Source provenance

The inputs came from the installer repo's `assets/kernel/` vendor snapshot
supplied as `cix-t2/`. The upstream project is
[KaiT2en-Fedora](https://github.com/kaiT2en/KaiT2en-Fedora). The source
copyright notices, SPDX tags and module license declarations are preserved.
The Kconfig and Kbuild files are GPL-2.0-only.

| Module | Upstream path and commit | Installer DKMS version | License |
| --- | --- | --- | --- |
| `t2smc` | `modules/t2smc` at `8c7f72585d1aa3df8c115721cbfe3d35673481ff` | 0.2 | GPL-2.0-only |
| `t2gmux` | `modules/t2gmux` at `8c7f72585d1aa3df8c115721cbfe3d35673481ff` | 0.9 | GPL-2.0-only |

For each module, copy its `src/` into a work directory and use GNU
`patch -p1 -F0` from that directory, following `dkms.conf`:

- `t2smc`: `0001-t2smc-range-checks.patch`, `0003-t2smc-cache-init.patch`,
  `0005-t2smc-telemetry-robust.patch`. Upstream already incorporated the
  changes corresponding to the retired patches 0002 and 0004.
- `t2gmux`: `0001-t2gmux-bounded-drain.patch`, `0002-t2gmux-pm-quiesce.patch`,
  `0003-t2gmux-error-recording.patch`.

Those patched snapshots are the starting point for patch 1004. The shared
patch also carries the in-tree follow-up fixes. The original installer
`PROVENANCE` files record upstream source hashes and the vendor patch history.

## Upgrade machines that have the DKMS copies

Kmod normally gives copies in `updates/` (including `updates/dkms/`)
priority over the same names in `kernel/`. The NCZ image installs
`/usr/lib/depmod.d/ncz-t2-<release>.conf` with three exact-release
`override` rules. When `depmod` regenerates the indexes, their preferred
paths point into the kernel module directories above, even if a duplicate
exists. Check for overriding local `depmod.d` rules, explicit
`insmod` paths, and stale modules in the initramfs. DKMS can archive the
packaged original during a later explicit installation of a duplicate.

Run the following migration on the target host from a known-good fallback
kernel. Keep its boot entry and its DKMS copies available for rollback.
Leave any live SMC, gmux, or Thunderbolt driver loaded until reboot.

1. Run `dkms status`. Select the target release (e.g.
   `k=7.3.10-t2-ncz` or `k=7.4.0-t2-ncz`) and use the actual module versions
   shown. The image preinst creates DKMS config exclusions for `t2smc`
   and `t2gmux` when their in-tree Kconfig symbols are enabled. It sets
   `AUTOINSTALL=""` in `/etc/dkms/t2thunderbolt--<release>.conf` so DKMS
   3.2.2 skips automatic builds of the retired driver for the target
   release. The preinst preserves existing override files. If you already
   maintain local overrides, check that their effective settings skip
   these automatic builds before installing the image and headers.
2. Remove only entries for the target release. For the vendor versions
   documented above, run these commands for the entries shown by
   `dkms status`, substituting the actual version where it differs:

   ```bash
   dkms remove -m t2smc -v 0.2 -k "$k"
   dkms remove -m t2gmux -v 0.9 -k "$k"
   dkms remove -m t2thunderbolt -v 0.6 -k "$k"
   ```

   If an unregistered duplicate survives, locate its exact file in
   `/lib/modules/$k/updates/` or `extra/`, check package ownership, and
   quarantine the confirmed stale copy outside the module tree. If DKMS had
   archived or restored an original module, verify the installed image with
   `dpkg -V "linux-image-$k"` and reinstall the new image if its files are
   missing or changed.
3. With the new image installed, regenerate the indexes and check all three
   paths before booting it:

   ```bash
   depmod -a "$k"
   for m in t2smc t2gmux thunderbolt; do
       modinfo -k "$k" -F filename "$m"
   done
   ```

   Check the three paths against the directories above. They may end in a
   compression suffix. Remove any explicit `t2thunderbolt` load directives
   for the candidate boot, including those in the initramfs. Rebuild the target initramfs with the host's generator
   (`update-initramfs -u -k "$k"` or `dracut --force --kver "$k"`). Inspect it
   for old `updates/` copies if these drivers were included, and refresh any
   rEFInd/ESP copy of the initramfs using the normal NCZ boot workflow.
4. Reboot into the target release and check the bound drivers for that Mac.
   Once all kernels that need these DKMS entries have been retired, use
   `dkms remove -m <module> -v <version> --all` to remove the unused
   registrations. Leave other DKMS modules in place.

Set `thunderbolt.apple_t2_rtd3=1` on the candidate boot entry to test
runtime D3 on supported hardware. Set it to `0` for the default policy.
See the hardware test plan (`tb-test-plan.md`, kept internally) for measurement and
rollback.
