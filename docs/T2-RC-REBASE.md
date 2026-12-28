# Carrying the 7.4 line onto the next rc (tools/t2-rebase-rc.sh)

One command per new mainline tag, run on a build host (not a workstation), from a
clone of this branch, with a local linux repo that has (or can fetch) the tag:

    tools/t2-rebase-rc.sh --tag v7.4-rc2 --kernel-git ~/Projects/<dir>/linux.git --fetch \
        --base-ref origin/feat/amd64-7.4-rc1-20261102 --build --kvm --push

What it does: applies every `patches/7.4/series` entry to a pristine tree of the
tag in series order with `patch -p1 -F0` (as build.sh does), writes a per-patch
status table (clean, offset, upstreamed, refreshed, FAIL), drops an entry only
when it fails forward and reverse-applies cleanly, keeps every other file
byte-identical, rewrites the series base line, runs series_lines_test,
patch_set_test and series_apply_test, then commits on
`feat/amd64-7.4-<rcN>-<date>`, builds build.sh in debian:forky (CONFIG=ubuntu,
REQUIRE_PRERELEASE=1), checks PROVENANCE `source_commit` and
`patch_list_sha256` against what it produced, KVM-boots the image deb with
`tools/t2-kvm-gate.sh` and pushes the new branch (it refuses an existing one).
A FAIL stops it before anything is committed; hand-port that patch into
`patches/7.4/` and rerun. Expect series_lines_test to need its order/dropped
lists updated when an rc drops a patch.

Dry run 2026-11-07 (WORKER-C): `--tag v7.4-rc1 --verify-against
origin/feat/amd64-7.4-rc1-20261102` reproduced the series exactly: series file
byte-identical, all 25 entries identical, patch_list_sha256
`cf1ecf419153e278aa49e92460051de1e0632fe6446386b2c72753d5fcddbdc6`; the three
tests passed. `tests/t2_rebase_rc_test.sh` covers the clean, offset,
upstreamed and FAIL paths on a synthetic repo.

v7.4-rc2 run 2026-11-15 (BUILDER-B): see the internal rebase runbook for the full
sequence (tool, `tools/t2-verify-build.sh`, `tools/t2-dkms-check.sh`, review,
staging, cleanup) and `docs/PATCHES-7.4.md` for what was ported. Rootless podman
needs no `--cpus` (the tool detects this) and writes sub-uid-owned files; the KVM
gate only chowns under docker.
