#!/bin/bash
#
# release-lib.sh -- sourceable verification helpers for the clean RELEASE
# wrapper (scripts/release-build.sh) and its tests.  Source it; do not execute
# it.  It deliberately reuses the generic, route-independent helpers from
# scripts/anfe-wunner-lib.sh (clean-repo, work-fs, lock, owned scratch,
# publish); only the release-route checks live here.
#
# Release route identities (passed explicitly by the wrapper, never inherited
# from build.sh defaults):
#   * kernel release : 7.3.0-rc6-t2-ncz
#     (= `make kernelversion` 7.3.0-rc6 + T2_LOCALVERSION -t2-ncz)
#   * package revision is a SEPARATE Debian package-version field (PKGREL) and
#     never appears in the requested kernel-release name.
#   * the full, unchanged 21-patch series is applied (9010 + 9012 included):
#     SKIP_PATCHES is empty, 9013 is never applied, T2_ANFE_WUNNER_TEST=0.
#   * AER change = 9010, the plain revert of eddba19b8b5f (ANFE); the applied
#     drivers/pci/pcie/aer.c must therefore be the patch's post-image blob
#     c196c94f43d7 and drivers/pci/pci.h 027f49e489c3 (both 12-hex prefixes
#     from the 9010 diff header; recorded full 40-hex by the release entry).
#
# Return convention (same as anfe-wunner-lib.sh): 0 ok, 1 a definite negative,
# 2 could not evaluate the check.  Callers treat anything non-zero as failure.
#
# shellcheck disable=SC2034  # constants are consumed by the sourcing wrapper/tests
set -u

# --- constants --------------------------------------------------------------
# The exact release name, the pinned v7.3-rc6 source, and the 9010 patch
# sha256 are the release identity; keep them here so wrapper and test agree.
RELEASE_KVER='7.3.0-rc6-t2-ncz'
RELEASE_KERNEL_REF='v7.3-rc6'
RELEASE_KERNEL_SHA='a90ee4305c4a5df72c11b31dacfdc76e00fcf78a'
RELEASE_PATCH_9010='9010-Revert-PCI-AER-Support-Advisory-Non-Fatal-Errors.patch'
RELEASE_PATCH_9010_SHA256='62da50a2206e24c2c0e812ff2e72873ffd0c7070a0a83aef3a8af908024a780d'
RELEASE_PATCH_9012='9012-nouveau-check-gsp-rm-as-well-as-gsp-pointer-before-gcx-ready.patch'
RELEASE_PATCH_9012_SHA256='99a85841d8670c4c6706f873248e2d8cc0e21dd80f98ba27dbafe489ef8f7ec5'
RELEASE_AER_BLOB_PREFIX='c196c94f43d7'
RELEASE_PCIH_BLOB_PREFIX='027f49e489c3'
RELEASE_FORKY_SNAPSHOT='20261007T202437Z'
RELEASE_SHIPPING_CONFIG_REL='reference/shipping/config-7.3.0-rc6-t2-ncz'
RELEASE_SHIPPING_CONFIG_SHA256='7725fec798f6108b267ed3add0a19c5d294e86c9450a64beb8afe7b24d043522'
RELEASE_OLD_SHIPPING_CONFIG_REL='reference/shipping/config-7.3.0-rc6-4-t2-edge-aer9010'

# --- PROVENANCE readers -----------------------------------------------------
# build.sh writes an "applied_sha256:" section followed by two-space-indented
# "path=sha256" lines, and a "patches:" section of sha256sum(1) output.  Match
# only the exact whole lines, never a substring.

# release_prov_aer_sha <prov> -> the recorded drivers/pci/pcie/aer.c sha256
release_prov_aer_sha() {
  sed -n 's#^  drivers/pci/pcie/aer\.c=\([0-9a-f]\{64\}\)$#\1#p' "$1" | head -n1
}

# release_prov_has_patch <prov> <sha256> <patch-basename> -- exact sha256sum line
release_prov_has_patch() {
  grep -qxF "$2  ./$3" "$1"
}

# --- kernel release exact identity -----------------------------------------
# release_verify_kernel_release <kernel.release-file> <expected>
release_verify_kernel_release() {
  [ -f "$1" ] || return 2
  [ "$(cat "$1")" = "$2" ] || return 1
  return 0
}

# --- PROVENANCE release identity -------------------------------------------
# release_verify_provenance <prov> <kver> <kernel-sha> <pkg-sha> \
#                           <patch-9010-sha256> <patch-9012-sha256>
# Checks the release route's exact whole lines: the requested release name, the
# test route explicitly OFF, the pinned source and packaging commits, no skipped
# patches, the applied aer.c code hash PRESENT, and both 9010 and 9012 in the
# applied patch set with their pinned hashes.
release_verify_provenance() {
  local prov=$1 kver=$2 ksha=$3 psha=$4 s9010=$5 s9012=$6
  [ -f "$prov" ] || return 2
  anfe_prov_has "$prov" kernel_release "$kver"    || return 1
  anfe_prov_has "$prov" anfe_wunner_test 0        || return 1
  anfe_prov_has "$prov" kernel_ref "$RELEASE_KERNEL_REF" || return 1
  anfe_prov_has "$prov" source_commit "$ksha"     || return 1
  anfe_prov_has "$prov" t2_repo_commit "$psha"    || return 1
  anfe_prov_has "$prov" skipped_patches '<none>'  || return 1
  release_prov_has_patch "$prov" "$s9010" "$RELEASE_PATCH_9010" || return 1
  release_prov_has_patch "$prov" "$s9012" "$RELEASE_PATCH_9012" || return 1
  [ -n "$(release_prov_aer_sha "$prov")" ]        || return 1
  return 0
}

# --- applied AER code hashes ------------------------------------------------
# release_verify_code_blobs <code-file> <aer-prefix> <pcih-prefix>
# The release entry records the full `git hash-object` of the applied AER
# sources; compare their 12-hex prefixes against the 9010 post-image.
release_verify_code_blobs() {
  local f=$1 ap=$2 hp=$3 aer pcih
  [ -f "$f" ] || return 2
  aer=$(sed -n 's/^aer_blob=\([0-9a-f]\{40\}\)$/\1/p' "$f" | head -n1)
  pcih=$(sed -n 's/^pcih_blob=\([0-9a-f]\{40\}\)$/\1/p' "$f" | head -n1)
  [ -n "$aer" ] || return 1
  [ -n "$pcih" ] || return 1
  case "$aer" in "$ap"*) ;; *) return 1 ;; esac
  case "$pcih" in "$hp"*) ;; *) return 1 ;; esac
  return 0
}

# --- static build proofs, bound to the recorded sha256 ---------------------
# release_verify_static <artdir> <code-file> <kver>
# Requires vmlinux/System.map/Module.symvers/kernel.release, an exact
# kernel.release identity, and each static proof's ACTUAL sha256 to equal the
# value the release entry recorded (binding, not mere existence).
release_verify_static() {
  local art=$1 code=$2 kver=$3 f key actual expected
  for f in vmlinux System.map Module.symvers kernel.release; do
    [ -s "$art/static/$f" ] || return 1
  done
  [ "$(cat "$art/static/kernel.release")" = "$kver" ] || return 1
  for f in vmlinux System.map Module.symvers; do
    key="static_${f}_sha256"
    actual=$(sha256sum "$art/static/$f" | cut -d' ' -f1)
    expected=$(sed -n "s/^${key}=\([0-9a-f]\{64\}\)$/\1/p" "$code" | head -n1)
    [ -n "$expected" ] || return 1
    [ "$actual" = "$expected" ] || return 1
  done
  return 0
}

# --- shipping-config gate ---------------------------------------------------
# release_verify_config <built-config> <shipping-ref> <allowed-deltas> <repo>
# Thin wrapper so the wrapper and the test invoke the same gate.
release_verify_config() {
  bash "$4/scripts/config-gate.sh" "$1" "$2" "$3"
}

# release_verify_config_bytes <built-config> <shipping-ref> <expected-sha256>
# STRICT: the built .config must be byte-identical to the shipping reference and
# hash to the bound sha256.  The config gate above ignores build-host toolchain
# symbols, so on its own it cannot prove the requested full byte-equality; this
# is the binding check the release route requires.
release_verify_config_bytes() {
  local built=$1 ref=$2 want=$3 actual
  [ -f "$built" ] || return 2
  [ -f "$ref" ] || return 2
  cmp -s "$built" "$ref" || return 1
  actual=$(sha256sum "$built" | cut -d' ' -f1)
  [ "$actual" = "$want" ] || return 1
  return 0
}
