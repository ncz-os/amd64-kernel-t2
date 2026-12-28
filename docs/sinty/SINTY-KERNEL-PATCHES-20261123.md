# Sinty OS Kernel Patches — 2026-11-23

## 1. Upstream provenance

| Component | Repo | main HEAD | kmod files taken |
|---|---|---|---|
| sinty-compute | `https://github.com/singularityos-lab/sinty-compute` | `f0bd1e91f8c994c7544b92ac0f2dfed6797534bc` | `kmod/sinty_compute.c`, `kmod/sinty_compute.h`, `kmod/Kbuild` (build info only) |
| sinty-scheduler | `https://github.com/singularityos-lab/sinty-scheduler` | `f94210b3d2f01b91d85fab571e4cf81323550e80` | `kmod/sinty_scheduler.c`, `kmod/Kbuild` (build info only) |

Both were cloned read-only (`--depth 1 --branch main`); no push, no PR, no issue.
The C sources in our tree are **byte-identical** to the upstream `kmod/` files
(verified by `diff` after cloning). The only local files are the in-tree
`Kconfig` and `Makefile` integration.

## 2. Operator decision

Apply them as **kernel patches** to our **7.4 kernels only** (the 7.4-rc4 line;
tag `v7.4-rc4` = `b6a9fa34ce4187cb69d3c588a4bbffc31ce5db8f`, peeled from
`a4d7daea71be591034445c17d4d81132a1785a12`). The **7.3.x lines stay completely
unaltered**: `patches/7.3/` carries no Sinty file, no Kconfig/Makefile hunk, no
config change.

The modules build as in-tree modules (`tristate`, `default n`; our shipping
configs set `=m`), not as out-of-tree DKMS. Module names stay `sinty_compute`
and `sinty_scheduler` so the upstream `sinty-computed` / `sinty-schedd` daemons
work unchanged.

## 3. Patch numbers and rationale

The repo uses numbered ranges (1xxx drivers, 2xxx GPU, 4xxx HID, 6xxx AMD,
7xxx PCI/DPC, 8xxx APFS, 9xxx ACPI/Bluetooth/platform). The 95xx/96xx range is
used for driver/misc additions.

| Patch | Number | Reason |
|---|---|---|
| sinty_compute | **9601** | First Sinty addition; 9601 is unused in the 9xxx driver range. |
| sinty_scheduler | **9602** | Second Sinty addition; paired with 9601. |

Both live in `patches/7.4/` (the 7.4-only ports directory) and are listed in
`patches/7.4/series` **after** `9508` (the last entry before the Sinty additions).

## 4. Kernel API dependencies (quoted from the module sources)

### sinty_compute (`drivers/misc/sinty_compute/sinty_compute.c`)

Relies on:
- `linux/miscdevice.h` → `misc_register()`, `MISC_DYNAMIC_MINOR`
- `linux/mmu_notifier.h` → `struct mmu_notifier`, `mmu_notifier_register()`,
  `mmu_notifier_unregister()`, `MMU_NOTIFY_PROTECTION_VMA`,
  `MMU_NOTIFY_PROTECTION_PAGE`, `MMU_NOTIFY_SOFT_DIRTY`, `MMU_NOTIFY_MIGRATE`,
  `MMU_NOTIFY_EXCLUSIVE`
- `linux/kobject.h` → `kobject_create_and_add()`, `kernel_kobj`
- `linux/sysfs.h` → `sysfs_create_group()`, `sysfs_emit()`, `sysfs_match_string()`
- `linux/sched/mm.h` → `mmgrab()`, `mmdrop()`
- `linux/uaccess.h` → `copy_from_user()`, `copy_to_user()`, `get_user()`, `put_user()`
- `linux/slab.h` → `kzalloc()`, `kfree()`
- `linux/spinlock.h` → `spin_lock_irqsave()` / `spin_unlock_irqrestore()`
- `linux/atomic.h` → `atomic64_inc()`, `atomic64_set()`, `atomic64_add()`,
  `atomic_inc()`, `atomic_dec()`
- `linux/fs.h` → `struct file_operations`, `noop_llseek`, `compat_ptr_ioctl`

### sinty_scheduler (`drivers/misc/sinty_scheduler/sinty_scheduler.c`)

Relies on:
- `block/elevator.h` → `struct elevator_type`, `elv_register()`,
  `elv_unregister()`, `struct elv_fs_entry`, `__ATTR_NULL`
- `block/blk.h` → `blk_opf_t`, `req_op()`, `REQ_OP_READ`, `blk_rq_bytes()`
- `block/blk-mq.h` → `struct blk_mq_hw_ctx`, `queue_for_each_hw_ctx()`,
  `blk_mq_run_hw_queues()`, `blk_mq_delay_run_hw_queues()`, `blk_mq_is_sync_read()`,
  `blk_queue_flag_set()`, `QUEUE_FLAG_SQ_SCHED`, `blk_mq_set_min_shallow_depth()`
- `block/blk-mq-sched.h` → `blk_bio_list_merge()`
- `linux/blk-cgroup.h` → `bio_blkcg_css()`
- `linux/cgroup.h` → `cgroup_parent()`, `cgroup_id()`, `cgroup_get_from_path()`,
  `cgroup_get_from_id()`, `task_css()`
- `linux/hashtable.h` → `DEFINE_HASHTABLE()`, `hash_for_each_possible_rcu()`,
  `hash_add_rcu()`, `hash_del_rcu()`
- `linux/ioprio.h` → `IOPRIO_PRIO_CLASS()`, `IOPRIO_CLASS_IDLE`, `IOPRIO_CLASS_RT`
- `linux/bio.h` → `op_is_discard()`, `op_is_write()`, `op_is_sync()`
- `linux/sched/clock.h` → `blk_time_get_ns()` (via `block/blk-mq.h`)

The scheduler Makefile adds `ccflags-y += -I$(srctree)/block` so the module can
`#include "elevator.h"`, `"blk.h"`, `"blk-mq.h"` and `"blk-mq-sched.h"`.

## 5. API changes made

**None.** Both C files compile **byte-identical** against v7.4-rc4 with zero
warnings and zero errors. No kernel API changes were required.

## 6. Per-tree apply and build table

### 6.1 v7.3.6 tree (`1a0388846138`) — 7.3 series only (NO Sinty, NO module build)

Applied with `patch -p1 -F0` in `patches/7.3/series` order (31 entries):

| Patch | v7.3.6 status |
|---|---|
| 1001 | CLEAN |
| 1002 | CLEAN |
| 1003 | CLEAN |
| 7.4/2008 | OFFSET |
| 2009 | OFFSET |
| 2010 | CLEAN |
| 4001 (flat) | OFFSET |
| 4004 | CLEAN |
| 6001 | OFFSET |
| 6002 | CLEAN |
| 6003 | CLEAN |
| 7001 | CLEAN |
| 7.4/7002 | CLEAN |
| 7.4/7101 | CLEAN |
| 7.4/7102 | OFFSET |
| **7.3/7103** | **OFFSET (ported: dropped dead `pcie_ports_native \|\|`)** |
| 7.4/7104 | OFFSET |
| 7.4/7105 | CLEAN |
| **7.3/7106** | **OFFSET (ported: dropped dead `pcie_ports_native \|\|`)** |
| 7.4/7107 | OFFSET |
| 8001 | CLEAN |
| 8002 | CLEAN |
| 9001 | CLEAN |
| 9002 | OFFSET |
| 7.4/9014 | CLEAN |
| 9101 | CLEAN |
| 9102 | CLEAN |
| 7.4/9103 | CLEAN |
| 9503 | CLEAN |
| 7.4/9006 | CLEAN |
| 9508 | OFFSET |

**31 of 31 apply** (CLEAN or OFFSET only). `tests/series_apply_test.sh` with
`T2_SERIES=7.3` reports **15 passed, 0 failed**.

### 6.2 v7.4-rc4 tree (`b6a9fa34ce41`) — full 7.4 series including Sinty

Applied with `patch -p1 -F0` in `patches/7.4/series` order (34 entries):

| Patch | v7.4-rc4 status |
|---|---|
| 1001 | CLEAN |
| 1002 | CLEAN |
| 1003 | CLEAN |
| 7.4/2008 | CLEAN |
| 2009 | CLEAN |
| 2010 | CLEAN |
| 7.4/4001 | CLEAN |
| 7.4/4004 | CLEAN |
| 6001 | CLEAN |
| 6002 | CLEAN |
| 6003 | CLEAN |
| 7001 | CLEAN |
| 7.4/7002 | CLEAN |
| 7.4/7101 | CLEAN |
| 7.4/7102 | CLEAN |
| 7.4/7103 | CLEAN |
| 7.4/7104 | CLEAN |
| 7.4/7105 | CLEAN |
| 7.4/7106 | CLEAN |
| 7.4/7107 | CLEAN |
| 8001 | CLEAN |
| 7.4/8002 | CLEAN |
| 7.4/8003 | CLEAN |
| 9001 | CLEAN |
| 9002 | CLEAN |
| 7.4/9014 | CLEAN |
| 9101 | CLEAN |
| 7.4/9102 | CLEAN |
| 7.4/9103 | CLEAN |
| 7.4/9503 | CLEAN |
| 7.4/9006 | CLEAN |
| 9508 | CLEAN |
| **7.4/9601** | **CLEAN** |
| **7.4/9602** | **CLEAN** |

**34 of 34 apply.** `tests/series_apply_test.sh` with `T2_SERIES=7.4` reports
**15 passed, 0 failed**.

### 6.3 Module build (v7.4-rc4, shipping 7.4 config)

Steps run on the v7.4-rc4 worktree with `templates/default-config-debian` →
`olddefconfig` → `CONFIG_SINTY_COMPUTE=m` / `CONFIG_SINTY_SCHEDULER=m`:

```
make modules_prepare          # OK
make M=drivers/misc/sinty_compute modules KBUILD_MODPOST_WARN=1
make M=drivers/misc/sinty_scheduler modules KBUILD_MODPOST_WARN=1
```

Both `.ko` files link successfully. **Compilation warnings: none** (the only
warnings are modpost symbol-resolution warnings expected when no full vmlinux
`Module.symvers` exists — the NCZ lieutenant does the full build).

`modinfo` equivalent (extracted from `.ko` module info section):

| Field | sinty_compute.ko | sinty_scheduler.ko |
|---|---|---|
| **vermagic** | `7.4.0-rc4 SMP preempt mod_unload` | `7.4.0-rc4 SMP preempt mod_unload` |
| **depends** | *(none — pure kernel module, no other module deps)* | *(none — pure kernel module, no other module deps)* |
| **license** | `GPL` | `GPL` |
| **name** | `sinty_compute` | `sinty_scheduler` |
| **description** | `Sinty Compute: versioned memory ranges and reuse statistics` | `Sinty latency-target I/O scheduler` |

## 7. What was NOT verified

- **Full kernel build / KVM boot:** Not run. The NCZ lieutenant runs
  `build.sh` with `KERNEL_VERSION=7.3.6 KERNEL_REF=v7.3.6` (plain) and
  `KERNEL_VERSION=7.4-rc4 KERNEL_REF=v7.4-rc4 REQUIRE_PRERELEASE=1` (with Sinty)
  on WORKER-C.
- **DKMS build / load on T2 hardware:** Not run (no ssh to test hosts, no reboot).
- **sinty-computed / sinty-schedd daemon integration:** Not tested; the modules
  are present but no userspace daemon was run.
- **v7.3.6 changelog triage range:** The shallow clone could not fetch the full
  `v7.3.5..v7.3.6` commit range for an exhaustive diff; the triage table in
  `docs/736-preview/CHANGELOG-TRIAGE.md` was written against the preview commit
  `d6a022cc5dc8` (which Greg tagged as v7.3.6).
- **Physical LAPTOP-A/DELL soak:** Not run.
- **vmlinuz hash comparison:** Not run (no full build).

## 8. Exact commands for the lieutenant

### Plain 7.3.6 build (no Sinty)

```bash
cd <t2-repo>
KERNEL_VERSION=7.3.6 KERNEL_REF=v7.3.6 CONFIG=debian PKGREL=r300 \
  bash build.sh
```

This applies `patches/7.3/series` (31 entries, no Sinty) and builds the 7.3.6
kernel with the debian shipping config.

### 7.4-rc4 build with Sinty modules

```bash
cd <t2-repo>
KERNEL_VERSION=7.4-rc4 KERNEL_REF=v7.4-rc4 REQUIRE_PRERELEASE=1 \
  KERNEL_REPOSITORY=https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git \
  CONFIG=debian PKGREL=1 \
  bash build.sh
```

This applies `patches/7.4/series` (34 entries, including 9601/9602) and builds
the 7.4-rc4 kernel. The `CONFIG_SINTY_COMPUTE=m` and `CONFIG_SINTY_SCHEDULER=m`
entries are in the shipping `templates/default-config-debian` (and ubuntu)
config fragments; `olddefconfig` picks them up.

If the lieutenant wants to build **only** the two Sinty modules against an
already-prepared 7.4-rc4 tree:

```bash
make modules_prepare
make M=drivers/misc/sinty_compute modules KBUILD_MODPOST_WARN=1
make M=drivers/misc/sinty_scheduler modules KBUILD_MODPOST_WARN=1
modinfo drivers/misc/sinty_compute/sinty_compute.ko
modinfo drivers/misc/sinty_scheduler/sinty_scheduler.ko
```

## 9. Config fragment

The following is added to `templates/default-config-debian` and
`templates/default-config-ubuntu` (under the Misc devices section):

```
CONFIG_SINTY_COMPUTE=m
CONFIG_SINTY_SCHEDULER=m
```

Nothing else in the config changes.
