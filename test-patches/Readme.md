# test-patches — TEST-ONLY patches, never applied by a default build

This directory is deliberately **outside `patches/`**. The default build
(`build.sh` with no special environment) applies every `*.patch` under
`patches/` and nothing else, so nothing here can leak into a shipping
build, and `tests/patch_set_test.sh` (which pins `patches/` to exactly the
reviewed 21-file series) does not see these files.

A file here is applied **only** by the explicit, test-only route:
`T2_ANFE_WUNNER_TEST=1 ./build.sh`. That route:

- refuses to run unless `SKIP_PATCHES` names exactly the 9010 revert (so the
  build keeps `eddba19b8b5f`, "PCI/AER: Support Advisory Non-Fatal Errors"),
- requires **exactly one** file here and it must be named
  `9013-PCI-AER-Skip-error-recovery-on-false-alarms.patch`; extra or misnamed
  files are refused even if they would not touch AER,
- applies it with `patch -p1 -F0` (no fuzz) after the normal `patches/` series,
- refuses `T2_CONFIG_GATE=skip`,
- verifies the final source still carries ANFE *and* the false-alarm guard,
- verifies the final `.config` is byte-for-byte the shipping reference
  `reference/shipping/config-7.3.0-rc6-4-t2-edge-aer9010`.

See `docs/ANFE-WUNNER-TEST-BUILD.md` for the full rationale and the exact
container command, and `scripts/anfe-wunner-test-build.sh` for the wrapper.

## Contents

| Patch | Origin | Purpose |
|---|---|---|
| `9013-PCI-AER-Skip-error-recovery-on-false-alarms.patch` | Lukas Wunner, LKML "PCI/AER: Skip error recovery on false alarms" (Patch Message-Id `<0552ed277e40a288e0157af799257ee6ec722534.1791460615.git.lukas@wunner.de>`), reconstructed from the operator-provided authoritative PDF (sha256 `7a125f9357c970fa50158c1d610c8af25aaa396ec4aa1203471654d949d91259`) | Keep `eddba19b8b5f` (ANFE) and skip `pcie_do_recovery()` when no **unmasked** error was actually signaled, in `aer_recover_work_func()`. This is the upstream fix Bjorn applied to `pci/for-linus` for v7.3; the test build exists to measure it on the T2 hardware that motivated the revert. |

The patch is byte-equivalent to the upstream change by content address: it
is authored against blob `d8dcd238fda1` (pristine v7.3-rc6 `aer.c`) and
produces blob `922a726a52a5` (both named in its `index` line), verified with
`patch -p1 -F0` and `git hash-object`. No upstream commit SHA is invented;
the for-linus tip the operator saw via `git ls-remote`
(`79c168e2aa957ed0054c93db17caba653b95e377`) could not be bound because HTTP
was blocked from this host.

**Static unit cases are not real AER hardware.** The false-alarm logic is
exercised only as a host-side model in `tests/anfe_wunner_test.sh`; no AER
capability registers are touched.
