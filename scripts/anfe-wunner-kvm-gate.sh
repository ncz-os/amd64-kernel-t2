#!/usr/bin/env bash
#
# anfe-wunner-kvm-gate.sh -- generic KVM boot gate for the TEST-ONLY
# 7.3.0-rc6-5-t2-edge-anfe-wunner-test candidate kernel.
#
# Boots the ACTUAL candidate kernel under KVM + OVMF (EFI stub) with a minimal
# initramfs that mounts efivarfs, loads the T2 in-tree stack and records the
# EFI/initramfs/module-loading log.  The optional no-device t2bce_ave probe is
# never loaded; a GATE-AVE-PROBE=SKIP line is informational.  Verdict requires
# GATE-DONE, EFI boot, efivarfs mounted, zero modprobe failures, and NO panic
# and NO oops/BUG of any kind.
#
# qemu has no T2 hardware: a PASS proves generic 7.3 bootability and the OVMF
# EFI runtime path only.  It makes NO T2 hardware claim.
#
# Usage: anfe-wunner-kvm-gate.sh <artifact-dir> <work-root> [--log FILE]
# Env: T2_BUILD_IMAGE (forky), T2_FORKY_SNAPSHOT (20261007T202437Z),
#      T2_KVER, T2_OVMF_CODE, T2_OVMF_VARS, T2_QEMU_TIMEOUT (default 300)
#
# Exit: 0 PASS, 1 FAIL, 3 INCOMPLETE (missing engine/OVMF or initramfs build).
set -eu -o pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=anfe-wunner-lib.sh
. "$REPO/scripts/anfe-wunner-lib.sh"
# shellcheck source=anfe-wunner-medusa-lib.sh
. "$REPO/scripts/anfe-wunner-medusa-lib.sh"

T2_BUILD_IMAGE="${T2_BUILD_IMAGE:-docker.io/library/debian:forky}"
T2_FORKY_SNAPSHOT="${T2_FORKY_SNAPSHOT:-20261007T202437Z}"
T2_KVER="${T2_KVER:-7.3.0-rc6-5-t2-edge-anfe-wunner-test}"
T2_OVMF_CODE="${T2_OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}"
T2_OVMF_VARS="${T2_OVMF_VARS:-/usr/share/OVMF/OVMF_VARS_4M.fd}"
T2_QEMU_TIMEOUT="${T2_QEMU_TIMEOUT:-300}"
RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)-$$"

die() { echo "ERROR: $*" >&2; exit 1; }

ART=""; WORK_ROOT=""; LOG=""; PROOF_FILE_ARG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --log) LOG="${2:?}"; shift 2 ;;
    --proof) PROOF_FILE_ARG="${2:?}"; shift 2 ;;
    -h|--help) sed -n '2,28p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option $1" ;;
    *)  if [ -z "$ART" ]; then ART="$1"; elif [ -z "$WORK_ROOT" ]; then WORK_ROOT="$1"; else die "unexpected arg $1"; fi; shift ;;
  esac
done
[ -n "$ART" ] && [ -n "$WORK_ROOT" ] || die "usage: $0 <artifact-dir> <work-root> [--log FILE]"
[ -d "$ART" ] || die "artifact dir $ART not found"
[ "$T2_KVER" = "$(aw_expected_test_kver)" ] || die "T2_KVER '$T2_KVER' != expected $(aw_expected_test_kver)"
aw_valid_kver "$T2_KVER" || die "T2_KVER is not a valid single-component version"

anfe_require_clean_repo "$REPO" || die "packaging checkout $REPO is not clean; run only from clean reviewed/committed source"
aw_verify_sha256sums "$ART" || die "artifact SHA256SUMS did NOT verify in $ART"
IMG=$(aw_select_deb "$ART" image) || die "image deb selection failed"
[ "$(aw_deb_kver "$IMG")" = "$T2_KVER" ] || die "image deb kver $(aw_deb_kver "$IMG") != $T2_KVER"
IMG_SHA=$(aw_sha256 "$IMG")
echo "OK: artifact SHA256SUMS verified; image=$(basename "$IMG") sha256=$IMG_SHA"

ENGINE=""
for e in podman docker; do
  command -v "$e" >/dev/null 2>&1 && ENGINE=$e && break
done
[ -n "$ENGINE" ] || { echo "KVM-VERDICT INCOMPLETE (no podman/docker; cannot build initramfs)"; exit 3; }
command -v qemu-system-x86_64 >/dev/null 2>&1 || { echo "KVM-VERDICT INCOMPLETE (no qemu-system-x86_64)"; exit 3; }
[ -f "$T2_OVMF_CODE" ] && [ -f "$T2_OVMF_VARS" ] \
  || { echo "KVM-VERDICT INCOMPLETE (OVMF not found at $T2_OVMF_CODE / $T2_OVMF_VARS)"; exit 3; }

anfe_check_work_fs "$WORK_ROOT" || die "work root $WORK_ROOT is tmpfs/ramfs/overlay or unreadable"
WORK="$WORK_ROOT/anfe-kvm-gate-$RUN_ID"
anfe_make_owned_scratch "$WORK" "$RUN_ID" || die "cannot create owned scratch $WORK"
LOG="${LOG:-$WORK/kvm-gate.log}"
PROOF_FILE="${PROOF_FILE_ARG:-$WORK/kvm-gate.proof}"
mkdir -p "$WORK" "$(dirname "$PROOF_FILE")"

echo "== kvm gate: image $T2_BUILD_IMAGE snapshot $T2_FORKY_SNAPSHOT =="
set +e
"$ENGINE" run --rm \
  -v "$ART":/artifacts:ro \
  -v "$REPO":/repo:ro \
  -v "$WORK":/work \
  -e T2_KVER="$T2_KVER" \
  -e T2_FORKY_SNAPSHOT="$T2_FORKY_SNAPSHOT" \
  -e T2_IMG_DEB="/artifacts/$(basename "$IMG")" \
  "$T2_BUILD_IMAGE" /bin/bash /repo/scripts/anfe-wunner-kvm-initramfs.sh 2>&1 | tee "$WORK/initramfs-build.log"
brc=${PIPESTATUS[0]}
set -e
[ "$brc" = 0 ] || { echo "KVM-VERDICT INCOMPLETE (initramfs build exit $brc)"; exit 3; }

VZ="$WORK/boot/vmlinuz-$T2_KVER"
IRD="$WORK/boot/initrd.gz"
[ -s "$VZ" ] && [ -s "$IRD" ] || die "initramfs build produced no kernel/initrd"

cp "$T2_OVMF_VARS" "$WORK/vars.fd"
echo "== booting candidate under KVM+OVMF (timeout ${T2_QEMU_TIMEOUT}s) =="
set +e
timeout "$T2_QEMU_TIMEOUT" qemu-system-x86_64 -enable-kvm -cpu host -m 2048 -smp 2 -machine q35 \
  -drive if=pflash,format=raw,readonly=on,file="$T2_OVMF_CODE" \
  -drive if=pflash,format=raw,file="$WORK/vars.fd" \
  -kernel "$VZ" -initrd "$IRD" \
  -append "console=ttyS0,115200 panic=-1" \
  -nographic -no-reboot >"$LOG" 2>&1
qrc=$?
set -e
echo "== qemu rc=$qrc; log $LOG =="
grep -a -E 'GATE-|Kernel panic' "$LOG" | tr -d '\r' | head -60 || true

if verdict=$(aw_kvm_verdict "$LOG" "$T2_KVER"); then
  # The raw serial log is an UNMODIFIED separate file; the proof hashes that
  # file (its own realpath+sha256), never the proof itself.
  {
    echo "result=PASS"
    echo "kver=$T2_KVER"
    echo "image_sha256=$IMG_SHA"
    echo "raw_serial_log_path=$(aw_realpath "$LOG")"
    echo "raw_serial_log_sha256=$(aw_sha256 "$LOG")"
    echo "produced_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } >"$PROOF_FILE"
  echo "KVM-VERDICT $verdict kver=$T2_KVER (generic KVM boot only; NO T2 hardware claim)"
  echo "KVM-PROOF kver=$T2_KVER image_sha256=$IMG_SHA raw_serial_log_sha256=$(aw_sha256 "$LOG")"
  echo "KVM-PROOF-FILE $(aw_realpath "$PROOF_FILE")"
  exit 0
fi
{ echo "result=FAIL"; echo "kver=$T2_KVER"; echo "image_sha256=$IMG_SHA"; echo "why=$verdict"; } >"$PROOF_FILE"
echo "KVM-VERDICT $verdict kver=$T2_KVER"
echo "KVM-PROOF-NONE kver=$T2_KVER image_sha256=$IMG_SHA"
exit 1
