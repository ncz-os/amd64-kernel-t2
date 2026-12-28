# patches/7.3 on v7.3.11 (2026-12-27)

- kernel: v7.3.11 = 5e357b17c0c27529e0b1b9f1cf9abac3050b4d6f
- kernel.org tarball linux-7.3.11.tar.xz sha256
  8113b22d40f3b971283e134e5c666b3ad7f3874d9c1e9bbc0356ca3ff6cfc65e: PGP
  signature good, contents identical to the v7.3.11 tag.
- packaging base: the 2026-12-23 7.3 queue audit plus the
  earlier 7.3.11 refresh of 6002 (791b509). The 2026-12-23 7.3.11-1 build was
  made on an older base and with the ubuntu config template; this revision
  replaces it.
- apply: patches/7.3/series order, patch -p1 -F0

40 entries: 40 apply without fuzz, 0 dropped, 0 changed against the 7.3.10-3
queue except the items below. Each entry is absent from pristine v7.3.11
(reverse apply fails) and present after the series (forward apply fails).

Changes against the 7.3.10-3 package queue:

| entry | change | why |
|---|---|---|
| 7.3/6002 | context refresh | the shared file applies only with fuzz on 7.3.11 |
| 4003 | added back | not in the 7.3 stable tree (upstream from v7.4-rc1) |
| 5001, 9504 | added | upstream from v7.4-rc1 only |
| 9510 | added | optional antenna SKU, BCM4364/3 iMacs, not upstream |
| 7.3/9102 | replaces flat 9102 | adds the 0x305b ID |

Offsets only: 2008, 2009, 4001, 4003, 4004, 6001, 7001, 7002, 7103, 7106,
7107, 9002, 9504, 9508, 9601.

Known stale tests, failing the same way before this change:
config_gate_test (CGROUP_DMEM, 2), release_wrapper_test (9010/9012, 3),
drivers_followup_test (checks the flat 2008, which the 7.3 series does not use).
