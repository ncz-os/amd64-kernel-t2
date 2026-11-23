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

Set `T2_CONFIG_GATE=skip` to bypass the gate.  This prints a loud warning and
is intended only for throwaway/local experiments — never for a shipping build.

## Refreshing the reference when a new kernel ships

When a new kernel (say `7.2.9-2`) has been built, tested, and is running on the
target Mac, capture its final config and add it here:

1. Copy the running kernel's config into the reference directory:
   `cp /boot/config-$(uname -r) reference/shipping/config-7.2.9-2-t2-trixie`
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

Current reference: `config-7.2.9-2-t2-trixie` (7.2.8-3 retired 2026-10-04; its only difference from 7.2.9-1 was `CONFIG_SENSORS_APPLESMC`, which is off in both 7.2.8-3 and 7.2.9-2).
