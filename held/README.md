# Held patches

Patches here are intentionally NOT applied. `build.sh` applies every
`*.patch` found under `patches/` (and nothing else), so anything in this
directory is inert. Hold a patch by moving it here, not by deleting it; the
numbering gap is deliberate and documented below.

- `9507-ALSA-hda-allow-direct-complete-with-a-powered-off-GPU.patch` —
  **held 2026-10-05.** No Apple/DMI/T2 gate: the change affects the HDA
  prepare path of any controller with a switcheroo-bound GPU. A positive
  `azx_prepare()` return only *permits* direct complete; if the PM core
  declines it and takes the ordinary suspend path, the early return has
  already skipped `chip->pm_prepared = 1` and the
  `SNDRV_CTL_POWER_D3hot` transition, so the fallback path is inconsistent.
  Static audit (Astra, 2026-10-05) found this unsound and recommended
  omitting the patch from the unified image. Re-qualify with a narrow
  Apple/T2 gate and correct handling of a declined direct complete before
  reinstating it.

- `9011-PCI-AER-skip-ANFE-unmask-on-Apple-T2-SEP.patch` —
  **held 2026-10-19 on the 7.3.0-final line** (branch
  `fix/t2-7.3.0-final-pin-20261019`), not deleted. The patch text is
  byte-identical to upstream `7209846a16` ("PCI/AER: Keep ANFE masked on
  Apple T2 Secure Enclave"), which merged in the v7.3-rc7..v7.3 window
  (v7.3 tag `c03c1a14507d`, 2026-10-18). Rebased onto the final base the
  patch is empty, so it is dropped from `patches/` — the same treatment as
  9012 (already upstream as `4d0e27041185`). The final build gets the quirk
  in-tree; the file is kept here for provenance and for the rc7 line, where
  it is still applied. `build.sh` refuses a stale copy in `patches/` on the
  final line.

Removed rather than held (2026-10-06):
`9011-PCI-AER-keep-ANFE-masked-on-Apple-T2-Secure-Enclave.patch`, the narrow
Apple-only AER quirk. Alex Deucher
reported on LKML that `eddba19b8b5f` ("PCI/AER: Support Advisory Non-Fatal
Errors") breaks non-Apple boards too and that a revert fixes them, so the
series now carries the plain revert `9010` in `patches/` and no quirk
(operator decision 2026-10-06; see `docs/SHIPPING.md`). 9011 stays in git
history only; build.sh fails if it reappears here or in `patches/`.
