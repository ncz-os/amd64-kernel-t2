# Linux v7.2.9 mechanical port — amd64 T2 kernel

Date: 2026-10-03
Branch: `feat/kernel-7.2.9-port-2026-10-03`
Repo: `amd64-kernel-t2`

## Which branch held the live stable 7.2.8 configuration

The repo **can** answer this. The stable 7.2.8 line lives on
`wip/build-host/t2-port-7.2.8-2026-09-27`, commit
`338739b588e6a3b4b3ef0a1350ff24ee769c37db` ("stable: build T2 kernel v7.2.8-1"),
which set `KERNEL_VERSION=7.2.8` / `PKGREL=1` in `build.sh` and added the
stable-line overlay selection to `patch_driver.sh`.

The two other candidates were ruled out by evidence, not assumption:

- `master` (via `origin/master`, tip `73575c4`) still pins `KERNEL_VERSION=7.2.7`
  / `PKGREL=2`. It is the rc4/rc5 edge line, not the shipping stable line.
- `wip/728r2-t2smc-2026-09-28` is the applesmc-retired t2smc experiment
  (`1915e86` drops `CONFIG_SENSORS_APPLESMC` entirely, `888641c` targets
  `7.2.8-2`). It is a divergence, not the live stable configuration.

So the 7.2.8 stable state was brought forward from `338739b` and advanced
mechanically to 7.2.9. The 7.3.0-rc5 edge state (`b426a41`, a descendant of
`338739b` on the same branch) was **not** carried over and was not touched.

## SRCREV

Operator-supplied dereferenced commit for `refs/tags/v7.2.9^{}` was
re-checked against kernel.org on 2026-10-03 and confirmed:

```
$ git ls-remote https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git \
    'refs/tags/v7.2.9' 'refs/tags/v7.2.9^{}'
bd50482a9c7a6eb91468f1064a346a75e677e692	refs/tags/v7.2.9
5fce161649b4d779d1b76d9fcd52dc77779774b8	refs/tags/v7.2.9^{}
```

`bd50482a...` is the annotated tag object; the commit actually checked out and
patched was `5fce161649b4d779d1b76d9fcd52dc77779774b8`.

## Method

Clean clone, no in-place editing of any kernel tree:

```
git clone --depth 1 --single-branch --branch v7.2.9 \
  https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux-stable.git /tmp/l729
```

The patch set was assembled with the repo's own tooling semantics
(`patch_driver.sh` on the stable line): local `patches/` first, then the
`github.com/t2linux/linux-t2-patches` `main` series overlaid, with

- `7002-drm-amdgpu-reset-VI-ASIC...` skipped (upstream since `a5be7ad8f5f0`),
- `6002` restored from its stable preimage at repo commit
  `16ce6145ac6e603e0bf64fdda57adcdbeb36c1c5`,
- `3001`-`3009` and `7001` refreshed from upstream (the local copies are the
  separate rc4/rc5 port and are not the stable preimages).

Application then used the exact mechanism `build.sh` uses:
`patch -p1 <file>` over `find "${WORKING_PATH}/patches" -name '*.patch' | sort`.
This is not `git am`; the series is not commit-shaped upstream, so `patch` is
the repo's own port tooling and was preserved rather than replaced.

**No kernel was built, no image was built, nothing was flashed, no machine was
rebooted.** Only `patch` was run against a throwaway clone.

## Port result for this tag: 25/25 applied, 0 failed

Every patch in the sorted series applied. No patch needed adaptation, so there
are no adapted hunks to report.

Resulting tree after the series: 35 files changed, 2151 insertions(+),
373 deletions(-).

Several patches applied with pure line-number offsets and no conflict
(`patch` reported "Hunk #N succeeded ... (offset ... lines)"), which is the
expected shape of a stable bump and required no action:

| Patch | Note |
|---|---|
| `9001-ACPI-x86-Apple-T2...` | hunk 1 offset +247 lines |
| `2009-apple-gmux-...` | hunk 1 offset +2 |
| `6001-drm-amd-pm-Fix-boot-problems-in-5300.patch` | hunks 1-2 offsets +33 |
| `4003-HID-apple-...` | hunk 1 offset +3 |
| `4004-HID-magicmouse-...` | hunk 1 offset +332 |
| `3001-applesmc-convert-static-structures-to-drvdata.patch` | hunk 1 offset -2; hunks 48/49/50 offsets +5 (the accelerometer/light/keyboard-backlight region that also needed a refresh for 7.2.8 — upstream's refreshed `3001` preimage already carries the stable `led_classdev_register()` cleanup, so it applies as-is) |
| `5001-HID-appletb-kbd-...` | hunk 12 offset +1 |

Notably, the 7.2.8 measurement report
(`reports/t2-port-v7.2.8/REPORT.md`, one rejected `applesmc.c` hunk at
v7.2.8) needed no follow-up here: that hunk's preimage was already refreshed
in the upstream `3001` patch that the stable line selects, so 7.2.9 sees
zero failures rather than a repeat of the 7.2.8 one-hunk problem.

## Changes committed on this branch

- `build.sh`: `KERNEL_VERSION=7.2.8` → `7.2.9` (`PKGREL=1` unchanged).
  Package version produced is `7.2.9-1-t2-trixie` on codename `trixie`.
- `patch_driver.sh`: the two stable-line version guards `7.2.8` → `7.2.9`
  (the 6002 stable-preimage restore and the 3001-3009/7001 upstream refresh),
  plus their comments.
- `docs/kernel-7.2.9-port.md`: this report.

No patch file contents changed. No `patches/` directory change was needed
because the stable line resolves its preimages from upstream at build time.

## Not done here (out of scope by policy)

- No kernel build, no image build, no flash, no reboot, nothing on O6N or .66.
- No build or KVM boot gate. `7.2.9` becoming the amd64 default is a later
  orchestrator step, once the gates pass.
- The 7.3.0-rc5 edge line was not touched. amd64 still has no validated 7.3
  kernel, so there is no 7.3 default and no 7.3 edge entry for amd64.
- `cix-installer` was not touched.

## Reviewer follow-up: overlay refresh logic and version guarding

Two findings were raised against `patch_driver.sh`. Addressing each:

### 1. "Ineffectual Patch Refresh Logic" — not reproducible

The review claims `cp -fv "${file}" ...` copies the file onto itself and therefore
leaves the local rc4/rc5 overlays in place. That reading is incorrect: the loop is

    done < <(find "${BUILD_PATH}/linux-mbp-arch" -type f -name "*.patch")

so `${file}` is always a path under the `linux-t2-patches` clone
(`${BUILD_PATH}/linux-mbp-arch`), never a file in `${WORKING_PATH}/patches`. The
local overlay is what the `cp` overwrites. There are two distinct sources:

- `${BUILD_PATH}/linux-mbp-arch` — the upstream series (the loop input)
- `${WORKING_PATH}/patches` — this repo's overlays, copied in by `build.sh`
  before this script runs

Evidence: the test run's own log shows the resolved source and destination for the
stable case, e.g.

    ==> Refreshing 3001-applesmc-...patch from upstream for 7.2.9
    '/tmp/build-kernel/linux-mbp-arch/3001-applesmc-...patch'
      -> '/tmp/.../work/patches/3001-applesmc-...patch'

and the resulting file content is `UPSTREAM-3001`, not `LOCAL-3001`. Against the
7.3 edge line the same fixture keeps `LOCAL-3001`. The refresh is effective.

That said, the confusion is a fair readability criticism, and the wording "copying
the file it is currently iterating over" is easy to believe. The script now names
the two sources explicitly (`UPSTREAM_PATCHES_DIR` vs `${WORKING_PATH}/patches`),
copies from `${UPSTREAM_PATCHES_DIR}/${file##*/}` so the origin is visible at the
call site, and the pinned 6002 repo commit became the named
`STABLE_6002_REPO_COMMIT` variable.

### 2. "Brittle Version Guarding" — fixed

`[[ "${KERNEL_VERSION}" == 7.2.9 ]]` matched a single point release, so the 6002
restore and the SMC refresh would silently disappear at 7.2.10. Both guards now
compute a series flag once:

    case "${KERNEL_VERSION}" in
      7.2 | 7.2.*) STABLE_SERIES=1 ;;
      *) STABLE_SERIES=0 ;;
    esac

The 7.3 edge line is unaffected (`7.3-rc5` yields `STABLE_SERIES=0`).

### Tests

`tests/patch_driver_test.sh` (10 checks, no network, no build) stubs the
`linux-t2-patches` clone with fixtures and runs the real script body, asserting:

- on 7.2.9, 3001/7001 resolve to upstream content, not the local overlay
- 6002's stable preimage is restored on 7.2.9
- patches with no local overlay (3002, 6001) are still added from upstream
- 7002 is skipped as upstream
- 7.2.10 also refreshes 3001 and restores 6002 (the guard persists)
- 7.3-rc5 retains the local 3001/7001 overlays

Result: `10 passed, 0 failed`.
