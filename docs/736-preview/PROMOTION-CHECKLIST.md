# 7.3.6 Promotion Checklist — Magnetar 7.3.x line (SERVER default / rescue; DESKTOP Stable / rescue)

Written 2026-11-22 against the 7.3.6 preview (`linux-7.3.y`, commit recorded in
[PATCHES-7.3.6-PREVIEW-STATUS.md](PATCHES-7.3.6-PREVIEW-STATUS.md)) while
`v7.3.6` is still **not tagged** on `git.kernel.org/.../stable/linux.git`.

## 1. The matrix being protected

| Edition / role | Kernel | Meaning for 7.3.6 |
|---|---|---|
| **Magnetar SERVER — default** | 7.3.x | The server default kernel line moves to 7.3.6. |
| **Magnetar SERVER — rescue** | 7.3.x | The recovery entry is also 7.3.x; rescue must still boot after the default is bumped. |
| **Magnetar — Edge** | 7.4 | Unaffected by this bump; do not confuse its artifacts with 7.3.6 ones. |
| **DESKTOP — default** | 7.4 | 7.4 remains the desktop default; 7.3.6 is not the desktop default. |
| **DESKTOP — Stable** | 7.3.x | The desktop "Stable" slot is this line. |
| **DESKTOP — rescue** | 7.3.x | Same rescue pairing as SERVER. |

Because 7.3.5 is currently the server default **and** the recovery kernel on both
editions, 7.3.6 is a higher-stakes bump than a normal point release: every
edition uses the line, and the rescue entry depends on it not being broken.

## 2. Pre-promotion gates

| Step | What to run / check | Evidence it must produce |
|---|---|---|
| **Tag verification** | `git ls-remote --tags https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git` must show `v7.3.6`. Until then, the preview commit (`linux-7.3.y`) is only a preview. | The tag SHA; `v7.3.6` matching the preview commit (Greg tags the tip of `linux-7.3.y`). |
| **Patch status** | Every patch in `patches/7.3/series` (the official 7.3 shipping series — 31 entries, the 7.4 ports included) applies with `patch -p1 -F0` (clean or offset only); no FAIL, no reversed-application (that would mean upstreamed — drop the patch then). The flat `patches/*.patch` series is **not** the shipping line for 7.3.x. | Updated `PATCHES-7.3.6-PREVIEW-STATUS.md` table with real `patch` output per entry. |
| **Changelog triage** | Every v7.3.5..preview commit touching our patch paths or the listed subsystem directories is listed and quoted in `CHANGELOG-TRIAGE.md`. | The triage table; any commit that conflicts with a local patch is resolved (drop or port) before build. |
| **Static repo tests** | `bash tests/patch_set_test.sh` (and `tests/series_apply_test.sh` if a kernel tree is available). | Test counts do not grow failures vs. the 7.3.5 baseline (baseline: 59 passed, 0 failed). |
| **No kernel build in prep job** | This job does not build; the promotion build happens on the build host with `build.sh` (`T2_WORKING_PATH` on real disk, not tmpfs). | Build log and PROVENANCE from the build host, not this job. |

## 3. Build and comparison gates

| Step | Action | Evidence required |
|---|---|---|
| **Build 7.3.6 default** | `build.sh` with `KERNEL_VERSION=7.3.6 KERNEL_REF=v7.3.6` (or the preview commit before tagging, with `KERNEL_REF=<commit>`), using the official `patches/7.3/series` (not the flat `patches/*.patch` line — see `PATCHES-7.3.6-PREVIEW-STATUS.md` §5–6), `CONFIG=debian` pinned. | PROVENANCE file (`source_commit`, `patch_list_sha256`, applied file hashes); the package `.deb` list and SHA256s. |
| **Build-id compare** | Compare the 7.3.6 `.config` and build-id against the 7.3.5 shipping reference (`reference/shipping/`). | `build-id` (from `file` / `readelf -n` on vmlinuz) and config diff output; only expected differences allowed. |
| **Same-release vmlinuz hash trap** | Confirm the vmlinuz hash of the **7.3.5** release (`kernel-staging` / apt artifact) is **not** identical to the new 7.3.6 vmlinuz. If both editions package a kernel with the same release string but different base commits, the hashes must differ; identical hashes mean the wrong source was used or the build did not actually change. | `sha256sum` of both vmlinuz images; explicit "hash differs" note with both digests recorded. |
| **Package manifest** | `dpkg-deb -c` on image and headers debs. | File lists match 7.3.5 except version strings. |

## 4. Boot gates (both editions)

| Step | Action | Evidence required |
|---|---|---|
| **KVM boot — SERVER default** | Boot the 7.3.6 image in KVM/OVMF on the SERVER image layout. | Boot log reaching root mount; `uname -r` = `7.3.6-t2-ncz` (or correct localversion); no panic/oops; `dmesg` clean. |
| **KVM boot — SERVER rescue** | Boot the rescue entry (same kernel, accelerator drivers blacklisted on cmdline per the unified-kernel design in `docs/SHIPPING.md`). | Same boot log; rescue cmdline visible; root mount OK; blacklisted modules not loaded. |
| **KVM boot — DESKTOP default (7.4)** | Not changed, but run the existing 7.4 default boot to confirm no cross-contamination. | 7.4 boot log unchanged. |
| **KVM boot — DESKTOP Stable/rescue (7.3.6)** | Boot the 7.3.6 image in the DESKTOP layout with the Stable/rescue entries. | Boot log for both entries; `uname -r` correct. |

## 5. T2 DKMS gate (t2smc, t2gmux, t2thunderbolt)

All three DKMS modules must build against the **7.3.6 headers** (`linux-headers-7.3.6-t2-ncz`) with
`W=1` and produce zero warnings, then load on T2 hardware.

| Module | Check | Evidence |
|---|---|---|
| **t2smc** | `dkms build` / `dkms add` against 7.3.6 headers; `dkms status` shows built; `modprobe t2smc` loads. | `dkms status` output; build log (`W=1`, no warnings); `lsmod | grep t2smc`. |
| **t2gmux** | Same build/load check. | Same evidence pattern. |
| **t2thunderbolt** | Same build/load check (opt-in on T2; verify it builds even if not loaded by default). | Same evidence pattern. |

If any module fails to build, the headers have diverged from what the DKMS source
expects; fix the DKMS source (out of band) before promotion, not by weakening the
build gate.

## 6. The 8-hour LAPTOP-A / DELL soak (one-shot EFI entry, no BootOrder change)

This is the physical hardware soak for the server default and rescue pairing.

| Step | Action | Evidence required |
|---|---|---|
| **One-shot EFI entry** | Stage the 7.3.6 kernel + initramfs on the ESP under a unique test directory (e.g. `/EFI/NCZ-tests/736-soak-<date>/`); add a **one-shot** EFI entry (rEFInd `TEST` entry or `BootNext` one-shot pointer) that boots the candidate **without** changing `BootOrder` or the default entry. | `efibootmgr` / rEFInd config showing the one-shot entry; proof that `BootOrder` and the default entry are byte-identical before and after staging. |
| **No BootOrder change without authorization** | Do not run any command that rewrites `BootOrder` or `default_selection`. If a one-shot mechanism requires an operator to flip a physical selector, record that the operator did it explicitly. | Operator sign-off / log line confirming the BootOrder was not modified by automation. |
| **LAPTOP-A soak (8 h)** | Boot LAPTOP-A (MacBookPro16,1) into the 7.3.6 candidate via the one-shot entry; let it run 8 hours of idle + light load; collect journal, DMAR faults, brcmf_fw_crashed, oops, suspend/resume cycles. | Timestamped start/end; journal slice; `dmesg` grep for `DMA-FQ`, `brcmf_fw_crashed`, `Oops`; suspend/resume log. |
| **DELL soak (8 h)** | Repeat on DELL (Inspiron 5521) — the non-Apple reference in the 7.3.0-2 rollout matrix — with the same one-shot mechanism. | Same evidence pattern. |
| **Recovery verification** | After the soak, reboot back to the **unchanged** 7.3.5 default/rescue entry to confirm the rescue path still works. | Boot log showing the original 7.3.5 entry is intact and boots; `uname -r` = 7.3.5. |

If the soak fails on either host, do not promote; retain the failed candidate
journal and boot ID exactly as done for the ANFE/Wunner LAPTOP-A failure
(internal test report).

## 7. Promotion gate summary

Promote 7.3.6 only when all of the following are true and documented:

1. `v7.3.6` is tagged upstream and matches the preview commit tested here.
2. Every patch in `patches/7.3/series` is clean/offset (or dropped if upstreamed);
   no FAIL. (The flat series is not the 7.3.6 shipping line.)
3. The changelog triage shows no conflict between upstream fixes and local patches
   (resolved by drop or port, not by force-apply).
4. Build-id and config diff vs. 7.3.5 are accounted for.
5. The vmlinuz hash of 7.3.6 differs from 7.3.5 (same-release hash trap passed).
6. KVM boots pass for SERVER default, SERVER rescue, DESKTOP Stable, and DESKTOP rescue.
7. t2smc, t2gmux, and t2thunderbolt build (`W=1`, no warnings) and load against
   7.3.6 headers.
8. The 8-hour LAPTOP-A and DELL soaks pass via one-shot EFI entry with
   `BootOrder` unchanged; recovery to 7.3.5 confirmed.
9. `docs/SHIPPING.md` is updated with the new default/rescue pairing and the
   retired 7.3.5 references.

## 8. NOT verified in this job

- Physical LAPTOP-A/DELL boot and soak: not run (no ssh to test hosts, no reboot,
  no ESP write from this job).
- Actual 7.3.6 kernel build: not run (this job is read-only toward build hosts
  and does not invoke `build.sh`).
- DKMS build/load: not run against 7.3.6 headers in this job.
- The `v7.3.6` tag: not present at the time of writing (recorded in the patch
  status doc); this checklist is written for the promotion that happens after
  tagging.
