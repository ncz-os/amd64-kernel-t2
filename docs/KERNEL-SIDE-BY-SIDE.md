# Kernel side-by-side on the amd64 T2 rEFInd ESP

Operator plan 2026-11-01. Applies to the amd64 T2 hosts **LAPTOP-C** and
**LAPTOP-A**. Companion of the meta-cix job
`mc-sidebyside-kernel-refind-addonly` (per-version packages, add-only refresh,
`--promote`).

Goal: installing a new kernel on these hosts must never make it the default
boot. The new kernel gets its own menuentry; the operator switches to it with
an explicit command once it has earned it.

## 1. What the old install hook did (and why it had to go)

`/etc/kernel/postinst.d/zz1-ncz-refind-refresh-amd64` picked the newest
`/boot/vmlinuz-*` on every kernel install and **wiped and regenerated the whole
ESP menu**: Default, Console, Rescue/No-Accelerators and Rescue Partition were
all repointed at the NEW kernel and the outgoing one was relabelled
`RESCUE - <kver> known-good`. After `apt install`, the next reboot — including
the plain `timeout 10` countdown — booted a kernel nobody had tested. This is
how 7.3.0-1 was promoted on LAPTOP-C/LAPTOP-A before it was gated, and it is why
`t2-debug/ncz-t2-debug-stage` suppresses the hook during staging
(internal validation notes, §2.1).

## 2. Side-by-side: what ships

| file | installed as | purpose |
|---|---|---|
| `scripts/ncz-refind-refresh-amd64` | `/usr/local/sbin/ncz-refind-refresh-amd64` | the only thing that writes `refind.conf` |
| `installer/amd64-kernel-t2/etc/kernel/postinst.d/zz1-ncz-refind-refresh-amd64` | same path | kernel postinst → `--stage "$1"` then `--add "$1"`, never `--promote` `--restage` |
| `installer/amd64-kernel-t2/etc/kernel/postinst.d/zz2-ncz-refind-promote-guard` | same path | unrelated-apt no-op; ensures the entry, never promotes |

`installer/amd64-kernel-t2/` is the packaging staging tree for the
`amd64-kernel-t2` package: the tool plus the hook drop-ins at the paths dpkg
expects, so the package's install step can copy them verbatim. No `Depends` or
`Conflicts` is added or changed by this work — nothing here forces a
per-version package name, and 7.3.0 stays installed next to r295.

This repo builds the kernel source, not the `.deb` postinst script; the
installer package that consumes `installer/amd64-kernel-t2/` must (a) install
the two hook files as `/etc/kernel/postinst.d/zz1-*` and `zz2-*` with mode
0755 and (b) install the tool as `/usr/local/sbin/ncz-refind-refresh-amd64`
0755. No `trigger`/`Depends` on a host path is needed.

### The three verbs

```
sudo ncz-refind-refresh-amd64 --stage KVER     # what the hook runs FIRST
sudo ncz-refind-refresh-amd64 --add KVER       # what the hook runs second
sudo ncz-refind-refresh-amd64 --promote KVER   # operator only
sudo ncz-refind-refresh-amd64 --stage --restage KVER   # operator only (dracut resync)
```

**`--stage KVER`** (run by the hook before `--add`)

* the kernel packages put `vmlinuz`/`initrd.img` in `/boot`; nothing in dpkg
  copies them to the ESP, and the side-by-side boot loads them FROM the ESP —
  this is exactly what the old wiped-and-regenerated hook used to do, and why
  the first r295 install on this host refused (`.../vmlinuz-7.3.1-t2-ncz is
  not on the ESP; nothing written`) with dpkg leaving the package
  half-configured;
* copies `$NCZ_BOOT/vmlinuz-KVER` and `initrd.img-KVER` to `$NCZ_BOOTDIR`,
  creating a target only when it does not already exist;
* a target that exists and is IDENTICAL is a no-op (idempotent, nothing
  written); a target that exists and DIFFERS is refused, exit 1, nothing
  written — an existing ESP kernel file is never overwritten or deleted;
* the `/boot` source is only required when its ESP target is missing: a host
  that this package's earlier dpkg passes already staged passes `--stage` as
  a no-op (exit 0, nothing copied) instead of failing closed a boot state
  that is already correct;
* every refusal is decided before the first copy, so a refusal leaves the
  ESP byte-identical (all-or-nothing);
* refuses when the ESP is not a real mounted vfat ESP at the mountpoint, when
  the `/boot` source files are missing or empty, or the release is not a
  valid kernel release. It does NOT require `refind.conf` to exist (a first
  install may stage before any menu file is present) and never touches it;
* stages before `--add`, which is what makes the documented §4 flow work on
  LAPTOP-C/LAPTOP-A (kernels staged at the ESP root) without a manual copy.

**`--stage --restage KVER`** (explicit, operator-run, never automatic)

* dracut regenerates `/boot/initrd.img-*` WITHOUT updating the ESP copy; the
  ESP initrd then differs from `/boot` and plain `--stage` refuses it;
* `--restage` replaces ONLY `$NCZ_BOOTDIR/initrd.img-KVER`, and only when a
  menuentry already loads `/vmlinuz-KVER` (the boot choice must exist before
  its initrd is replaced); it refuses when the ESP has no such initrd at all
  (`--restage` creates nothing — stage first) or when `/boot`'s initrd is
  missing or empty (nothing to re-sync from);
* the kernel image is still never overwritten, `refind.conf` is untouched,
  and `efibootmgr` is still never called.

**`--add KVER`** (also the default when the bare `KVER` is given)

* appends **exactly one** `menuentry`, copied from the Default entry's options
  string byte for byte;
* never changes `default_selection`, any existing entry, the Rescue Partition
  entry, the kernel files already on the ESP, or the firmware boot entry
  (rEFInd is not reinstalled and `efibootmgr` is never called);
* idempotent: if an entry already loads `/vmlinuz-KVER` it writes nothing.

**`--promote KVER`** (explicit, separate, never automatic)

* accepts either the kernel release (`7.3.1-t2-ncz`) or the exact rEFInd menu
  title to promote (`"NCZ-OS amd64 - 7.3.1-t2-ncz (side-by-side)"`); the
  argument is validated **before** it is turned into a loader path, so a value
  containing `..`, `/`, whitespace, shell metacharacters or a leading `-` is
  rejected outright;
* rewrites **only** the `default_selection` line, to the title of the entry
  that loads `KVER`;
* every other byte of `refind.conf`, every kernel file and the firmware boot
  entry stay untouched;
* refuses (non-zero, nothing written) if no entry loads `KVER` — add first.

**Both `--add` and `--promote` refuse and write nothing** when the ESP is not
a mounted vfat ESP at the expected mountpoint, when the new kernel's
`vmlinuz`/`initrd.img` are not on the ESP, and **always** when the old
known-good kernel files are missing. **`--stage` refuses and writes nothing**
on the same ESP conditions and whenever a `/boot` source file is missing or
empty while its ESP target is absent, or an ESP target it would overwrite
differs (see above) — the hook then fails closed and dpkg reports the
package half-configured, exactly as with a refused `--add`.

The known-good *entry* is required at promotion time, not at add time: on a
host whose running kernel has no menu entry yet, the add must still succeed —
it is what creates a way back. Promotion is the irreversible step, so it
refuses unless a menuentry already loads the running kernel. On LAPTOP-C/LAPTOP-A
the known-good is `7.3.0-t2-ncz` (`7.3.0-2`), the running kernel.

**Unrelated apt runs.** No argument, a non-`*-t2-ncz*` release, or
`NCZ_REFIND_HOOK=skip` in the environment → exit 0, ESP untouched. A
`*-t2-ncz*` argument whose kernel image is not on disk (dpkg's `$2` missing or
gone: a dependents-only or metadata-only pass) is also treated as unrelated and
writes nothing — including the staging call, which never runs for a pass with
no image. The hooks never move or delete a kernel file; only `--stage` creates
one on the ESP, from the `/boot` file the package just installed, under the
add-only target rules above.

`NCZ_ESCAPE_RE=<token>` drops one token from the copied options string. Use it
for a host-specific escape that must stay on the Default entry only; do not set
it for ordinary installs, so the new entry's command line matches Default.

`NCZ_BOOTDIR=<dir>` tells the tool where the packaged `vmlinuz-*` and
`initrd.img-*` files are staged on the ESP. It defaults to `$NCZ_ESP/boot`, and
the tool refuses (exit 1, "not on the ESP; nothing written") when the kernel
files it is told about are not there. **This host stores kernels and initrds at
the ESP root** (see the baseline below), so the documented LAPTOP-C/LAPTOP-A
procedure sets it on the `apt-get` command line:

```sh
NCZ_BOOTDIR=/boot/efi    # kernels staged at the ESP root; see steps 1-2
```

The postinst hooks run from the `apt-get` process, so the variable must be in
*that* environment: run the install with `sudo NCZ_BOOTDIR=/boot/efi apt-get
install ...` (step 2 below does this), or put `NCZ_BOOTDIR=/boot/efi` in
`/etc/environment` if you would rather not repeat it. Leaving it unset is
correct only on a host whose package really stages kernels in
`/boot/efi/boot`.

## 3. Baseline (SURVEY.md, 2026-11-01)

| fact | LAPTOP-C | LAPTOP-A |
|---|---|---|
| model | MacBookPro16,1 | MacBookPro16,1 |
| ESP | 1.9 G, `vfat`, `/boot/efi` | same |
| rEFInd entries | Default, Console, Rescue / No-Accelerators, Rescue Partition | same |
| known-good kernel | `7.3.0-t2-ncz` (`7.3.0-2`) | same |
| default boot | `Stable (Default)` on 7.3.0 | same |

`refind.conf` lives at `/boot/efi/EFI/BOOT/refind.conf`; kernels and initrds
at the ESP root (`/boot/efi/vmlinuz-*`, `/boot/efi/initrd.img-*`). The tool
defaults `NCZ_BOOTDIR` to `$NCZ_ESP/boot`, so every install step below exports
`NCZ_BOOTDIR=/boot/efi` to match this layout; without it the tool correctly
refuses with "not on the ESP; nothing written".

## 4. Install (one host at a time, LAPTOP-C first)

```sh
# 0. record the baseline (read-only)
sudo cp -p /boot/efi/EFI/BOOT/refind.conf /root/refind.conf.before-7.3.1
sha256sum /boot/efi/EFI/BOOT/refind.conf /boot/efi/vmlinuz-* /boot/efi/initrd.img-* \
  | tee /root/esp-before-7.3.1.sha256
ls -l /boot/efi/vmlinuz-7.3.0-t2-ncz /boot/efi/initrd.img-7.3.0-t2-ncz   # known-good present
findmnt /boot/efi                                                          # mounted, vfat

# 1. simulation must show 0 removals (7.3.0 stays installed)
sudo NCZ_BOOTDIR=/boot/efi apt-get install -s ./linux-image-7.3.1-t2-ncz-r295*.deb \
                          ./linux-headers-7.3.1-t2-ncz-r295*.deb | grep -E '^[0-9]+ (upgraded|newly installed|to remove)'

# 2. install; the hook runs --stage then --add (no manual ESP copy needed)
sudo NCZ_BOOTDIR=/boot/efi apt-get install ./linux-image-7.3.1-t2-ncz-r295*.deb \
                       ./linux-headers-7.3.1-t2-ncz-r295*.deb

# 2b. prove the staging happened (both new ESP files, both kernels present)
ls -l /boot/efi/vmlinuz-7.3.1-t2-ncz /boot/efi/initrd.img-7.3.1-t2-ncz
ls -l /boot/efi/vmlinuz-7.3.0-t2-ncz /boot/efi/initrd.img-7.3.0-t2-ncz   # known-good intact

# 3. prove add-only: the new entry exists, nothing else moved
grep -n 'menuentry\|default_selection' /boot/efi/EFI/BOOT/refind.conf
diff /root/refind.conf.before-7.3.1 /boot/efi/EFI/BOOT/refind.conf     # only added lines
ls -l /boot/efi/vmlinuz-7.3.0-t2-ncz /boot/efi/vmlinuz-7.3.1-t2-ncz     # both present
uname -r                                                               # still 7.3.0-t2-ncz

# 4. reboot and pick the new entry BY HAND from the rEFInd menu
sudo reboot
```

Step 3's `diff` must show one added `menuentry "NCZ-OS amd64 - 7.3.1-t2-ncz
(side-by-side)"` block whose `options` line is identical to the Default
entry's, and no changed lines. `default_selection` must still be
`"Stable (Default)"`. If the hook refused (ESP not mounted, known-good files
missing, an existing ESP kernel file differing from the `/boot` one) dpkg
reports the package half-configured and **nothing** was written; fix the
cause and re-run `sudo apt-get install -f`. No manual copy from `/boot` to
the ESP is ever needed; if an earlier attempt left a half-configured dpkg
database with the kernel files NOT on the ESP, `sudo apt-get install -f`
after fixing the ESP disposes of it — the hook stages and adds on the same
re-configure pass.

**When dracut runs later.** Any regeneration of `/boot/initrd.img-7.3.1-t2-ncz`
leaves the ESP copy behind. Do NOT re-run the install; re-sync the ONE file
explicitly:

```sh
sudo ncz-refind-refresh-amd64 --stage --restage 7.3.1-t2-ncz
sha256sum /boot/initrd.img-7.3.1-t2-ncz /boot/efi/initrd.img-7.3.1-t2-ncz   # equal
```

It replaces only the ESP initrd, refuses while no menuentry loads that kernel,
and still never touches `refind.conf`, the kernel image or the firmware boot
entry. A differing ESP initrd without the flag is a clean refusal (nothing
written), which is the signal you are running dracut-regenerated content.

**The same gap exists in the meta-cix Sky1 variant.** The Sky1 variant ships
the same kind of packaging (kernel packages that unpack into `/boot` only,
add-only hooks that refuse until the kernel files are on the ESP), so the
same refusal can be expected on a Sky1 first install. The same
`--stage`/`--restage` flow is needed there; it is NOT changed or fixed in this
repo — meta-cix owns it. Recorded 2026-11-02, UNVERIFIED against the meta-cix
tree (it is not part of this work).

## 5. Verify the new kernel, then promote explicitly

```sh
uname -r                     # 7.3.1-t2-ncz, after selecting it in rEFInd
# normal bring-up checks: t2 drivers (t2smc, t2gmux), wlan0, no DMAR faults
dmesg | grep -iE 'DMAR|brcmf_fw_crashed|Oops|BUG:'   # expect nothing

# promote it as the default boot entry (only on a host that passed)
sudo ncz-refind-refresh-amd64 --promote 7.3.1-t2-ncz
grep -n default_selection /boot/efi/EFI/BOOT/refind.conf
sudo reboot
```

`--promote` changes exactly one line. On LAPTOP-A, keep the IOMMU workaround in
mind: if the new options string needs a host-specific token, add it to the
entry (or set `NCZ_ESCAPE_RE` before the next `--add`) and record it in
`/root/refind.conf.before-7.3.1`'s successor, because nothing rewrites the
existing entries any more
(`docs/T2-73-FINAL-WIFI-IOMMU-REGRESSION-20261020.md`).

## 6. Rollback

Any of these returns the host to 7.3.0 without touching the ESP:

```sh
# a) at the rEFInd menu: choose "Stable (Default)" (still 7.3.0) — nothing to undo
# b) undo a promotion that is not working, from 7.3.1:
sudo ncz-refind-refresh-amd64 --promote 7.3.0-t2-ncz
#    or restore the recorded file (byte-identical to before):
sudo cp -p /root/refind.conf.before-7.3.1 /boot/efi/EFI/BOOT/refind.conf.bak
# c) remove the r295 packages, 7.3.0 is still installed:
sudo apt-get remove linux-image-7.3.1-t2-ncz linux-headers-7.3.1-t2-ncz
```

Removing the r295 packages leaves the side-by-side entry in `refind.conf`
pointing at `vmlinuz-7.3.1-t2-ncz`. rEFInd skips an entry whose loader file is
absent, so a missing loader is inert (this is also why the entry must be added
only after the package put the file on the ESP, which is exactly when the hook
runs). Delete the block by hand only if you want the menu tidy — never
regenerate the whole file. Verify with
`diff /root/refind.conf.before-7.3.1 /boot/efi/EFI/BOOT/refind.conf`: it must
show no changes if you did not promote, or the `default_selection` line only if
you did.

## 7. Tests

`tests/ncz_refind_addonly_test.sh` (check count printed at the end of the
run) drives the real tool and both hooks against a **fake ESP and fake
`/boot`** under `$HOME` (never `/tmp`), with shims for `findmnt`, `uname` and
an `efibootmgr` recorder. It proves:

* add-only leaves every pre-existing byte (`diff` before/after) and every other
  ESP file (sha256 inventory) identical, adds exactly one entry, copies the
  Default options verbatim — even when another menuentry is listed first —
  and the old kernel files survive;
* promote removes one line and adds one line — the `default_selection` line —
  and touches no file;
* the hook is add-only, idempotent, does nothing on unrelated apt runs (with
  `NCZ_REFIND_HOOK=skip` and without), and never calls `efibootmgr`;
* every refusal (ESP not mounted / not vfat, known-good files missing, unknown
  `KVER`, traversal, no entry to promote) exits non-zero and writes nothing —
  including the real `findmnt` guard, without the shim, and both hooks failing
  closed when the ESP is not mounted;
* a first side-by-side install on a host whose running kernel has no entry
  yet still adds (and only promotion then refuses without that entry);
* a dpkg pass that ships no kernel image is a no-op for both hooks;
* `--stage` copies the `/boot` kernel image and initrd onto the ESP only
  where the target is missing, is a no-op on an identical target, refuses a
  differing one (image or initrd) without writing anything, refuses a missing
  or empty `/boot` source when the ESP target is absent too (a target already
  on the ESP makes the `/boot` source optional — nothing to copy), does not
  require `refind.conf`, never writes the
  conf and never calls `efibootmgr`; `--stage --restage` replaces only the
  ESP initrd of a kernel that a menuentry actually loads, refuses when the
  ESP has no such initrd to replace, and refuses
  otherwise; and the zz1 hook stages-and-adds in one dpkg call, still failing
  closed when either step refuses.

```
bash tests/ncz_refind_addonly_test.sh
```

No root, no real ESP, no firmware write, no reboot: nothing in this document
has been run against LAPTOP-C or LAPTOP-A.
