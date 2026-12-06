# reference/testing — TEST-ONLY configs (not used by the shipping gate)

Files here are **not** globbed by `build.sh`'s shipping gate, which reads only
`reference/shipping/config-*`. They exist for the explicit
`T2_ANFE_WUNNER_TEST=1` route (docs/ANFE-WUNNER-TEST-BUILD.md), whose toolchain
is the pinned Debian **forky** snapshot `20261007T202437Z` (gcc 16.2.0-3,
binutils 2.47-6, pahole 1.32), not the older **trixie** line (gcc 14.2.0-19,
binutils 2.44, pahole 1.30) the shipping reference was derived with.

## `config-7.3.0-rc6-5-t2-edge-anfe-wunner-test`

Generated, not hand-edited, on **ACHILLES** from the **clean** baseline
`3ceb99c9ce1c312de34b593bbdcc7bb3d07399a9` (`git archive`, committed tree only,
no dirty packaging) with the unchanged baseline `build.sh T2_CONFIG_ONLY=1`
inside an owned pinned-Forky container, `KERNEL_REF=v7.3-rc6`
(`a90ee4305c4a5df72c11b31dacfdc76e00fcf78a`), the full normal 21-patch series,
apt pinned to the snapshot, no full compile and no host installs. This is a
configuration fixture, not a release binary.

- sha256: `7725fec798f6108b267ed3add0a19c5d294e86c9450a64beb8afe7b24d043522`

## Honest disclosure — what this delta does and does not claim

The **operator-selected** kernel configuration is unchanged: no driver,
filesystem, networking or other functional Kconfig choice was toggled by hand,
and `config-gate.sh` compares 9891 functional symbols between this fixture and
`reference/shipping/config-7.3.0-rc6-4-t2-edge-aer9010` with zero differences.

However, this is **not** a claim that the two kernels are functionally
identical, nor that they produce equivalent object code or runtime behaviour.
The three `CONFIG_CC_HAS_*` symbols below are y in this fork/gcc-16 profile and
absent in the trixie/gcc-14 shipping profile. They are compiler-capability
Kconfig symbols that the kernel consults to enable capabilities and annotations
in code that is actually built (`#ifdef CONFIG_CC_HAS_*` style), so with
gcc 16 those code paths/annotations are present where the gcc-14 build omits
them. In short: **a different compiler is used, the generated code and
annotations may differ, and the toolchain is not identical.** No stronger
claim (e.g. "no functional effect", "same binary", "same runtime") is made
here.

The AER change under test is a pure source-level addition in
`drivers/pci/pcie/aer.c` (`d8dcd238fda1` -> `922a726a52a5`, the same on either
toolchain) and does not depend on the `CONFIG_CC_HAS_*` symbols; that is why a
gcc-16 test kernel is still a valid vehicle for measuring it.

## Exact delta vs the shipping reference — 8 symbols (13 raw diff lines)

| symbol | shipping (trixie/gcc14) | this fixture (forky/gcc16) | note |
|---|---|---|---|
| `CONFIG_CC_VERSION_TEXT` | `"gcc (Debian 14.2.0-19) 14.2.0"` | `"gcc (Debian 16.2.0-3) 16.2.0"` | compiler identity string |
| `CONFIG_GCC_VERSION` | `140200` | `160200` | compiler version number |
| `CONFIG_AS_VERSION` | `24400` | `24700` | binutils assembler version (2.44 -> 2.47) |
| `CONFIG_LD_VERSION` | `24400` | `24700` | binutils linker version (2.44 -> 2.47) |
| `CONFIG_PAHOLE_VERSION` | `130` | `132` | pahole (dwarves) version (1.30 -> 1.32) |
| `CONFIG_CC_HAS_COUNTED_BY` | *(absent)* | `y` | gcc 16 capability flag; enables a kernel code path/annotation |
| `CONFIG_CC_HAS_COUNTED_BY_PTR` | *(absent)* | `y` | gcc 16 capability flag; enables a kernel code path/annotation |
| `CONFIG_CC_HAS_MULTIDIMENSIONAL_NONSTRING` | *(absent)* | `y` | gcc 16 capability flag; enables a kernel code path/annotation |

This is the **exact and complete** set of differences. The TEST-only gate
`scripts/anfe-wunner-config-gate.sh` uses this explicit 8-symbol allow-list —
never a broad `CC_|GCC_|LD_|AS_|RUSTC_|CLANG_|PAHOLE_|BINDGEN_` prefix, which
would silently admit any new toolchain delta. It normalizes set, `# CONFIG_X is
not set` and absent forms on all three configs, requires the built config to
equal this profile byte-for-byte after that normalization, requires the delta
versus the shipping reference to be exactly these 8 symbols, and fails on any
extra `CC_HAS_*`/unexpected symbol or any unset/absent-form change. The normal
`reference/shipping` gate and its empty `allowed-deltas` are unchanged.
