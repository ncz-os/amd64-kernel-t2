# Clean RELEASE build: `7.3.0-rc6-t2-ncz`

Status: **prepared, not built.** This document and its scripts are the
build-preparation deliverable. The full compile runs only after the
orchestrator has reviewed, committed and pushed the branch; the orchestrator
owns all git actions. No compile, config derivation, live write, commit or push
was performed here.

## What this build is

The clean release counterpart of the test-only `anfe-wunner` route. It ships
the known-good **aer9010** content — the full plain revert of `eddba19b8b5f`
("PCI/AER: Support Advisory Non-Fatal Errors") — under the exact kernel release
**`7.3.0-rc6-t2-ncz`**, with the full unchanged 21-patch series and no test
patch. It is the builder for the operator ship plan
(the internal ship plan).

| | |
|---|---|
| Kernel base | `v7.3-rc6` = `a90ee4305c4a5df72c11b31dacfdc76e00fcf78a` |
| Release / KVER | `7.3.0-rc6-t2-ncz` |
| Localversion | `-t2-ncz` |
| Package revision | separate `PKGREL` (default `6`), never in KVER |
| AER change | `9010` plain revert of `eddba19b8b5f` applied; no `9011`; no `9013` |
| Series | full, unchanged 21 patches (`9010` + `9012` included) |
| `SKIP_PATCHES` | **never** set |
| `T2_ANFE_WUNNER_TEST` | `0` (forced) |
| `aer.c` blob | `c196c94f43d7…` (9010 post-image) |
| `pci.h` blob | `027f49e489c3…` (9010 post-image) |
| Shipping reference | `reference/shipping/config-7.3.0-rc6-t2-ncz` (sha256 `7725fec798f6108b267ed3add0a19c5d294e86c9450a64beb8afe7b24d043522`) |
| Snapshot | fixed `20261007T202437Z` (Debian forky) |

Why the new name: the operator decision of 2026-10-08 is to ship aer9010
content under `7.3.0-rc6-t2-ncz` without `-4`, `-edge`, `-aer9010`, `-test`,
`+`, or a dirty suffix. The naming supersedes the older
`<ver>-<rel>-t2-edge-<flavour>` convention; this wrapper passes the full
`T2_LOCALVERSION` explicitly, so the requested name and `build.sh`'s defaults
do not have to be changed.

## The explicit route

The wrapper is minimal and reuses the proven safety model. It does **not**
change `build.sh`, the existing test helpers, or any running build script.

1. `scripts/release-build.sh` refuses to start unless the packaging checkout is
   clean (no tracked or untracked changes) and its `HEAD` matches
   `T2_EXPECT_SHA`; it pins the kernel source, the `9010`/`9012` patch hashes
   and the release shipping-reference hash.
2. It refuses the test route (`T2_ANFE_WUNNER_TEST` must be unset/0), any
   `SKIP_PATCHES`, any other snapshot, any other KVER, and a `9013` file in
   `patches/`.
3. It takes a non-blocking single-build lock, refuses a tmpfs/ramfs work root,
   and creates a fresh owned scratch directory (never deleting unknown data).
4. It runs `scripts/release-container-entry.sh` in the pinned Forky image. The
   entry pins apt to the snapshot, refuses any apt simulation that would remove
   packages, records the pinned toolchain probe, then runs the unchanged
   `build.sh` in its default release mode (no test patches, no skips).
5. After `build.sh`, the entry asserts the built `kernel.release` is exactly
   the requested KVER, preserves the static proofs
   (`vmlinux`/`System.map`/`Module.symvers`/`kernel.release`) and records the
   applied AER code hashes to `RELEASE-CODE-<kver>.txt`.
6. The host wrapper verifies, by exact whole line and by content:
   - PROVENANCE: `kernel_release`, `anfe_wunner_test=0`, `kernel_ref`,
     `source_commit`, `t2_repo_commit`, `skipped_patches=<none>`, the applied
     `aer.c` sha256 present, and both `9010` and `9012` in the applied patch set
     with their pinned sha256;
   - the applied AER blobs are the `9010` post-image;
   - the static proofs are present, `kernel.release` is exact, and each
     proof's actual sha256 equals the recorded value (binding, not existence);
   - the built `.config` passes `scripts/config-gate.sh` against
     `reference/shipping/config-7.3.0-rc6-t2-ncz` with the unchanged empty
     `allowed-deltas`, **and** is byte-identical to that reference (bound
     sha256 `7725fec…`). The byte-equality check is required because the gate
     ignores build-host toolchain symbols; the release route does not accept a
     merely gate-equivalent config.
7. Only on full success and only when `T2_PUBLISH_DEST` is set does it publish
   into an owned `.<kver>.partial` directory under a shared publish-parent lock
   and atomically rename it (never overwriting an existing final directory).

## Config profile (same toolchain, so the gate compares like-for-like)

The release build runs the same pinned Forky/gcc-16 toolchain that generated
`reference/shipping/config-7.3.0-rc6-t2-ncz`. That reference is byte-identical
to `reference/testing/config-7.3.0-rc6-5-t2-edge-anfe-wunner-test`, so the only
differences versus the old trixie/gcc-14 shipping reference are the exact,
enumerated 8 toolchain-metadata symbols (documented in
`reference/shipping/README.md` and `reference/testing/README.md`). Functional
Kconfigs are unchanged. `T2_CONFIG_GATE=skip` is refused by the
release container entry; the gate always runs. The
release route additionally asserts the built `.config` is **byte-identical** to
`reference/shipping/config-7.3.0-rc6-t2-ncz` (bound sha256), not merely
gate-equivalent — the gate ignores build-host toolchain symbols, so only the
byte comparison proves the requested full equality.

## Container / work model

The wrapper bind-mounts the reviewed repo clone at `/repo`, BUILDER-A's native
read-only kernel cache at `/src:ro`, a work dir at `/work` and an artifact dir
at `/artifacts`, so nothing depends on the `--rm` container rootfs. `TMPDIR` is
`/work/tmp`, on the project disk, never tmpfs. Only the packaging checkout is
copied; the kernel cache is never copied, modified or deleted.

The container's apt sources are pinned to the **single** forky snapshot suite
`20261007T202437Z` from `snapshot.debian.org/archive/debian/` only. Operator
rules prohibit `forky-updates`/`forky-security` (and any other suite), so no
`debian-security` stanza and no `*-updates` suite is written; the release test
fails if either appears.

Host is **BUILDER-A** (`192.0.2.78`): it holds the native read-only linux.git
cache and no heavy C process. Do **not** build on
a workstation. One heavy kernel build at a time, capped at `-j16` and ~23 GiB.

## Exact single build command (builder host: BUILDER-A)

Run **after** the orchestrator has reviewed, committed and pushed, replacing
`<PUSHED_CLEAN_SHA>` with that reviewed/pushed clean SHA:

```
T2_EXPECT_SHA=<PUSHED_CLEAN_SHA> \
T2_JOBS=16 T2_MEMORY=23g \
T2_BUILD_IMAGE=docker.io/library/debian:forky \
T2_FORKY_SNAPSHOT=20261007T202437Z \
T2_PKGREL=6 \
T2_PUBLISH_DEST=/mnt/nas-a/datapool/yocto-shared/kernel-staging/amd64-t2-ncz-20261008 \
/home/user/Projects/amd64-kernel-t2-release-ncz-20261008/amd64-kernel-t2/scripts/release-build.sh \
  /home/user/Projects/amd64-kernel-t2-release-ncz-20261008/amd64-kernel-t2 \
  /home/user/.cache/kernelwatch-impact/repos/linux.git \
  /home/user/Projects/amd64-kernel-t2-release-ncz-20261008/work
```

Host prep (no host apt; no duplicate kernel cache — only the packaging checkout
is new):

```
mkdir -p /home/user/Projects/amd64-kernel-t2-release-ncz-20261008/work
git clone <reviewed-push-of-amd64-kernel-t2> \
  /home/user/Projects/amd64-kernel-t2-release-ncz-20261008/amd64-kernel-t2
# kernel source: BUILDER-A's native read-only cache is used directly (mounted :ro);
# do not copy, modify or delete it.
```

The wrapper's podman invocation sets, explicitly: `KERNEL_VERSION=7.3-rc6`,
`KERNEL_REF=v7.3-rc6`, `KERNEL_REPOSITORY=file:///src`, `PKGREL=$T2_PKGREL`,
`T2_FLAVOUR=ncz`, `T2_LOCALVERSION=-t2-ncz`, `REQUIRE_PRERELEASE=1`; it never
sets `T2_ANFE_WUNNER_TEST` and never sets `SKIP_PATCHES`.

## Artifacts

On success the wrapper stages into
`…/kernel-staging/amd64-t2-ncz-20261008/7.3.0-rc6-t2-ncz/`: all `*.deb` from
the build (image, headers, libc), `kernel_config_<KVER>`,
`PROVENANCE-<KVER>`, `RELEASE-CODE-<KVER>.txt` (applied AER git blobs + static
proof sha256), `static/` (`vmlinux`, `System.map`, `Module.symvers`,
`kernel.release`), `toolchain-probe.txt`, `config-gate.out`, `PUBLISH-RECEIPT`
and a verified `SHA256SUMS`. The initrd is generated downstream from the same
build's image+headers.

Recorded source identities:

| identity | value |
|---|---|
| kernel ref SHA | `a90ee4305c4a5df72c11b31dacfdc76e00fcf78a` |
| packaging repo SHA | the reviewed/pushed commit (`T2_EXPECT_SHA`) |
| `9010` patch SHA256 | `62da50a2206e24c2c0e812ff2e72873ffd0c7070a0a83aef3a8af908024a780d` |
| `9012` patch SHA256 | `99a85841d8670c4c6706f873248e2d8cc0e21dd80f98ba27dbafe489ef8f7ec5` |
| shipping config SHA256 | `7725fec798f6108b267ed3add0a19c5d294e86c9450a64beb8afe7b24d043522` |
| built `.config` SHA256 | recorded in PROVENANCE / receipt (Forky gcc 16 profile) |
| `aer.c` / `pci.h` blob | `c196c94f43d7…` / `027f49e489c3…` |

## Validation performed (no compile)

Only static shell tests were run while preparing this route; nothing was
compiled, no config was derived and no live system was written. A full Linux
re-run of the shell suite is expected with the reviewed commit.

| test | note |
|---|---|
| `tests/release_wrapper_test.sh` | release route: synthetic provenance/code/static/config checks + static text assertions |
| `tests/anfe_wunner_test.sh`, `tests/anfe_wunner_wrapper_test.sh`, `tests/anfe_wunner_config_gate_test.sh` | existing test route; untouched, expected to still pass |
| `tests/patch_set_test.sh`, `tests/config_gate_test.sh`, `tests/patch_driver_test.sh` | existing static tests |

## Cleanup list

No host installs, no boot/reboot/flash, no default-boot change, no BUILDER-B, no
live APT/upstream changes, no MR/email, no git actions. Container image used
read-only: `docker.io/library/debian:forky`. Scratch at run time on BUILDER-A:
`~/Projects/amd64-kernel-t2-release-ncz-20261008/{work,kernel-work}`; the
native kernel cache is never modified.
