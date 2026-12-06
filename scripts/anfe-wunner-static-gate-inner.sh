#!/usr/bin/env bash
#
# anfe-wunner-static-gate-inner.sh -- in-container static verification for the
# TEST-ONLY 7.3.0-rc6-5-t2-edge-anfe-wunner-test build.
#
# Run INSIDE a pinned Debian forky image by anfe-wunner-static-gate.sh.
# Pins apt to the frozen snapshot, proves 0 removals, installs the tools
# (container-only, never the host), extracts the candidate image + headers into
# an owned /work dir (never "/"), and proves: actual KVER, kernel banner, module
# vermagic, depmod dependency CRC + negative self-test, the shipped config
# equals the published config and passes the config gate, and PROVENANCE exact
# lines.
#
# It also builds the DKMS companion addons (exactly t2gmux-0.8 and t2smc-0.1)
# against the NEW headers: it applies the dkms.conf PATCH[] entries in order
# with DKMS semantics (`patch -p1`), records input/patched source hashes and
# per-patch hashes, and emits /work/addons/{t2gmux.ko,t2smc.ko,ADDON-MANIFEST}.
# Final symbol check runs on the COMBINED tree (image modules + addons) with a
# negative self-test.  It NEVER touches /tmp, /boot, /usr, the host or the
# network.
#
# Env: T2_KVER, T2_FORKY_SNAPSHOT, T2_IMG_DEB, T2_HDR_DEB,
#      ART=/artifacts WORK=/work REPO=/repo  (/dkms optional)
#
# Output: STATIC-* lines and STATIC-VERDICT PASS|FAIL|INCOMPLETE.
# Exit: 0 PASS, 1 FAIL, 3 INCOMPLETE (DKMS sources not supplied; DKMS is then
#       explicitly NOT claimed verified).
set -u -o pipefail

: "${T2_KVER:?T2_KVER required}"
: "${T2_FORKY_SNAPSHOT:?T2_FORKY_SNAPSHOT required}"
: "${T2_IMG_DEB:?T2_IMG_DEB required}"
: "${T2_HDR_DEB:?T2_HDR_DEB required}"
ART="${ART:-/artifacts}"
WORK="${WORK:-/work}"
REPO="${REPO:-/repo}"
SNAP="$T2_FORKY_SNAPSHOT"
K="$T2_KVER"

EXPECTED_ADDONS="t2gmux-0.8 t2smc-0.1"

fail=0
incomplete=0
bad()  { echo "STATIC-FAIL $*"; fail=1; }
ok()   { echo "STATIC-PASS $*"; }
info() { echo "STATIC-INFO $*"; }

mkdir -p "$WORK/tmp" "$WORK/addons"
export TMPDIR="$WORK/tmp"

# --- pinned apt, zero removals ---------------------------------------------
KEYRING=
for k in /usr/share/keyrings/debian-archive-keyring.pgp \
         /usr/share/keyrings/debian-archive-keyring.gpg; do
  [ -f "$k" ] && KEYRING=$k && break
done
[ -n "$KEYRING" ] || { echo "STATIC-FAIL no-debian-keyring"; exit 1; }

cat >/etc/apt/sources.list.d/debian.sources <<EOF
Types: deb
URIs: http://snapshot.debian.org/archive/debian/${SNAP}
Suites: forky
Components: main
Signed-By: ${KEYRING}

Types: deb
URIs: http://snapshot.debian.org/archive/debian-security/${SNAP}
Suites: forky-security
Components: main
Signed-By: ${KEYRING}
EOF
echo 'Acquire::Check-Valid-Until "false";' >/etc/apt/apt.conf.d/99-anfe-verify

apt-get update -qq || { echo "STATIC-FAIL apt-update"; exit 1; }
# Full pinned-Forky native build toolchain + header-build deps.  The apt
# simulation is computed over this FULL set (zero removals required) BEFORE
# anything is installed, so the DKMS addon compile can actually run.
DEPS="build-essential bc libelf-dev libssl-dev kmod xz-utils zstd binutils cpio file patch"
# shellcheck disable=SC2086
sim=$(apt-get install -s -y ${DEPS} 2>&1) || { echo "STATIC-FAIL apt-sim"; exit 1; }
remv=$(printf '%s\n' "$sim" | grep -c '^Remv' || true)
inst=$(printf '%s\n' "$sim" | grep -c '^Inst' || true)
info "apt_snapshot=$SNAP apt_installs=$inst apt_removals=$remv"
[ "$remv" = 0 ] || { echo "STATIC-FAIL apt-would-remove=$remv"; exit 1; }
# shellcheck disable=SC2086
apt-get install -y -qq ${DEPS} >/dev/null 2>&1 || { echo "STATIC-FAIL apt-install"; exit 1; }
# Record the ACTUAL installed toolchain (not apt candidates).
info "tool_gcc=$(gcc --version 2>/dev/null | head -1)"
info "tool_ld=$(ld --version 2>/dev/null | head -1)"
info "tool_as=$(as --version 2>/dev/null | head -1)"
info "tool_make=$(make --version 2>/dev/null | head -1)"
info "tool_file=$(file --version 2>/dev/null | head -1)"
for p in build-essential gcc make binutils bc libelf-dev libssl-dev file; do
  info "pkg_${p}=$(dpkg-query -W -f='${Version}' "$p" 2>/dev/null || echo n/a)"
done

# shellcheck source=/dev/null
. "$REPO/scripts/anfe-wunner-medusa-lib.sh"

# --- extract image + headers into an owned dir (never "/") ------------------
R="$WORK/root"
rm -rf "$R"; mkdir -p "$R"
dpkg-deb -x "$T2_IMG_DEB" "$R" || bad "extract-image"
dpkg-deb -x "$T2_HDR_DEB" "$R" || bad "extract-headers"

k=$(ls "$R/lib/modules" 2>/dev/null | head -1)
[ "$k" = "$K" ] || bad "extracted-kver=${k:-none} expected=$K"
ok "extracted-kver=${k:-none}"

VZ="$R/boot/vmlinuz-$K"
if [ -s "$VZ" ]; then
  # Actual compressed bzImage identity from its setup-header version via `file`
  # (strings cannot see inside a compressed bzImage).  Require the EXACT KVER.
  fk=$(aw_bzimage_kver "$VZ" 2>/dev/null || true)
  if [ "$fk" = "$K" ]; then
    ok "bzimage-version=$fk"
  else
    bad "bzimage-version=${fk:-none} expected=$K"
  fi
  info "vmlinuz-sha256=$(sha256sum "$VZ" | cut -d' ' -f1)"
else
  bad "missing-vmlinuz-$K"
fi

MOD=$(find "$R/lib/modules/$K" -name 't2bce_core.ko*' 2>/dev/null | head -1)
if [ -n "$MOD" ]; then
  mmv=$(modinfo -F vermagic "$MOD" 2>/dev/null | awk '{print $1}')
  [ "$mmv" = "$K" ] || bad "t2bce_core-vermagic=${mmv:-none}"
  ok "t2bce_core-vermagic=${mmv:-none}"
else
  bad "t2bce_core-missing"
fi

SM="$R/boot/System.map-$K"
CIMG="$R/boot/config-$K"
CPUB="$ART/kernel_config_$K"

# --- depmod dependency CRC (with negative self-test) -----------------------
# Negative-control module: a real in-tree dependency WITH consumers (prefer
# usbcore: the USB core consumed by every HCD; fall back to t2bce_dma).
# Removing it must make depmod report unresolved symbols.  The combined-tree
# control below removes the SAME module, so the two can never diverge.
NEG_CONSUMER_KO='usbcore.ko*'
if ! find "$R/lib/modules/$K" -name "$NEG_CONSUMER_KO" 2>/dev/null | grep -q .; then
  NEG_CONSUMER_KO='t2bce_dma.ko*'
fi
if [ -s "$SM" ]; then
  unk=$(depmod -b "$R" -e -F "$SM" "$K" 2>&1 | grep -ci 'unknown symbol' || true)
  [ "$unk" = 0 ] || bad "depmod-unknown-symbols=$unk"
  ok "depmod-unknown-symbols=$unk"
  cp -a "$R" "$WORK/neg"
  find "$WORK/neg/lib/modules/$K" -name "$NEG_CONSUMER_KO" -delete 2>/dev/null || true
  neg=$(depmod -b "$WORK/neg" -e -F "$WORK/neg/boot/System.map-$K" "$K" 2>&1 | grep -ci 'unknown symbol' || true)
  rm -rf "$WORK/neg"
  [ "$neg" -gt 0 ] || bad "depmod-self-test-did-not-fire"
  ok "depmod-self-test-fired=$neg"
else
  bad "missing-System.map-$K"
fi

# --- config actual + config gate -------------------------------------------
if [ -s "$CIMG" ] && [ -s "$CPUB" ]; then
  a=$(sha256sum "$CIMG" | cut -d' ' -f1)
  b=$(sha256sum "$CPUB" | cut -d' ' -f1)
  [ "$a" = "$b" ] || bad "config-mismatch image=$a published=$b"
  ok "config-sha256=$a"
  if bash "$REPO/scripts/anfe-wunner-config-gate.sh" "$CIMG" \
       "$REPO/reference/testing/config-7.3.0-rc6-5-t2-edge-anfe-wunner-test" \
       "$REPO/reference/shipping/config-7.3.0-rc6-4-t2-edge-aer9010"; then
    ok "config-gate"
  else
    bad "config-gate"
  fi
else
  bad "config-missing"
fi

# --- PROVENANCE exact lines ------------------------------------------------
if grep -qxF "kernel_release=$K" "$ART/PROVENANCE-$K" &&
   grep -qxF "anfe_wunner_test=1" "$ART/PROVENANCE-$K" &&
   grep -qxF "source_commit=a90ee4305c4a5df72c11b31dacfdc76e00fcf78a" "$ART/PROVENANCE-$K" &&
   grep -qxF "anfe_aer_blob=922a726a52a5064255e2d62b920622a99d8fedd3" "$ART/PROVENANCE-$K" &&
   grep -qxF "anfe_packaging_commit=c693718621e12708e511bbec77b95f9643690fd2" "$ART/PROVENANCE-$K" &&
   grep -qx 'anfe_config_gate=ok' "$ART/PROVENANCE-$K"; then
  ok "provenance-exact-lines"
else
  bad "provenance-exact-lines"
fi

# --- DKMS companion addons --------------------------------------------------
# Build exactly the expected versions against the NEW headers, applying the
# dkms.conf PATCH[] set in order.  Absent /dkms => INCOMPLETE (no claim);
# present-but-malformed/wrong/tampered => FAIL.
build_addon() { # <pkg>-<ver>
  local want=$1 pkg ver src d ko man
  src=$(aw_find_dkms_src /dkms "$want") || { bad "dkms-source-missing:$want"; return 1; }
  pkg=$(aw_dkms_pkg "$src/dkms.conf"); ver=$(aw_dkms_ver "$src/dkms.conf")
  case "$want" in
    "$pkg-$ver") ;;
    *) bad "dkms-conf-mismatch:$want -> $pkg-$ver"; return 1 ;;
  esac
  d="$WORK/dkms/$pkg"
  rm -rf "$d"; mkdir -p "$d"
  cp -a "$src/." "$d/"
  local input_sha post_sha patchlines
  input_sha=$(aw_dkms_tree_sha "$d")
  patchlines=$(aw_dkms_patches "$d/dkms.conf" "$d") || { bad "dkms-patches-malformed:$pkg"; return 1; }
  if ! aw_apply_dkms_patches "$d/dkms.conf" "$d"; then
    bad "dkms-patch-apply-failed:$pkg"; return 1
  fi
  post_sha=$(aw_dkms_tree_sha "$d")
  if ! make -C "$R/usr/src/linux-headers-$K" M="$d" modules >"$d/build.log" 2>&1; then
    bad "dkms-build-failed:$pkg"; tail -20 "$d/build.log"; return 1
  fi
  ko=$(ls "$d/$pkg.ko" 2>/dev/null || true)
  [ -n "$ko" ] || { bad "dkms-no-ko:$pkg"; return 1; }
  local vm
  vm=$(modinfo -F vermagic "$ko" 2>/dev/null | awk '{print $1}')
  [ "$vm" = "$K" ] || { bad "dkms-$pkg-vermagic=${vm:-none}"; return 1; }
  # NOTE: .modinfo has no standard module-version CRC field; `modinfo -F crc`
  # is not a CRC proof.  The real check is the combined `depmod -E` version gate
  # below; `modinfo_crc` is recorded for information only.
  local mc; mc=$(modinfo -F crc "$ko" 2>/dev/null | awk '{print $1}')
  cp -f "$ko" "$WORK/addons/$pkg.ko"
  man="$WORK/addons/ADDON-MANIFEST"
  {
    echo "addon=$pkg"
    echo "package_name=$pkg"
    echo "package_version=$ver"
    echo "expected_kver=$K"
    echo "source_input_sha256=$input_sha"
    echo "source_post_patch_sha256=$post_sha"
    while read -r idx p sha; do echo "patch[$idx]=$(basename "$p"):$sha"; done <<<"$patchlines"
    echo "ko_sha256=$(sha256sum "$WORK/addons/$pkg.ko" | cut -d' ' -f1)"
    echo "vermagic=$vm"
    echo "modinfo_crc=${mc:-none}"
  } >>"$man"
  ok "dkms-$pkg-vermagic=$vm"
}

if [ -d /dkms ]; then
  : >"$WORK/addons/ADDON-MANIFEST"
  for want in $EXPECTED_ADDONS; do build_addon "$want" || true; done
  # combined depmod + negative self-test (image modules + addons)
  for pkg in t2gmux t2smc; do
    [ -f "$WORK/addons/$pkg.ko" ] || continue
    mkdir -p "$R/lib/modules/$K/updates/dkms"
    cp -f "$WORK/addons/$pkg.ko" "$R/lib/modules/$K/updates/dkms/"
  done
  cok=0
  if [ -s "$SM" ]; then
    cunk=$(depmod -b "$R" -e -F "$SM" "$K" 2>&1 | grep -ci 'unknown symbol' || true)
    [ "$cunk" = 0 ] || bad "combined-depmod-unknown-symbols=$cunk"
    [ "$cunk" = 0 ] && cok=1
    ok "combined-depmod-unknown-symbols=$cunk"
    # negative self-test on the COMBINED tree: remove the SAME real dependency
    # (with consumers) the image control removes -- never an addon leaf such as
    # t2gmux.ko, which has no consumers (removing it yields 0 unknown symbols).
    cp -a "$R" "$WORK/cneg"
    cneg_ko=$(find "$WORK/cneg/lib/modules/$K" -name "$NEG_CONSUMER_KO" 2>/dev/null | head -1)
    [ -n "$cneg_ko" ] || bad "combined-negcontrol-module-missing:$NEG_CONSUMER_KO"
    [ -n "$cneg_ko" ] && rm -f "$cneg_ko"
    cneg=$(depmod -b "$WORK/cneg" -e -F "$WORK/cneg/boot/System.map-$K" "$K" 2>&1 | grep -ci 'unknown symbol' || true)
    rm -rf "$WORK/cneg"
    [ "$cneg" -gt 0 ] || bad "combined-depmod-self-test-did-not-fire"
    ok "combined-depmod-self-test-fired=$cneg"
    for pkg in t2gmux t2smc; do
      if [ -f "$R/lib/modules/$K/updates/dkms/$pkg.ko" ] &&
         modprobe -d "$R" -S "$K" --show-depends "$pkg" >/dev/null 2>&1; then
        ok "combined-modprobe-resolves:$pkg"
      else
        [ -f "$R/lib/modules/$K/updates/dkms/$pkg.ko" ] && bad "combined-modprobe-unresolved:$pkg"
      fi
    done
  fi

  # (b) REAL imported-symbol version/CRC gate: `-E` references the artifact's
  # own static/Module.symvers and is run SEPARATELY from the `-F` check above
  # (never combined -F+-E).  The negative self-test flips module_layout's CRC.
  REF=/artifacts/static/Module.symvers
  symvers_sha=""; checked_ref_sha=""; combined_modversions_ok=0
  if [ -s "$REF" ]; then
    symvers_sha=$(sha256sum "$REF" | cut -d' ' -f1)
    vout=$(depmod -e -E "$REF" -b "$R" "$K" 2>&1); vrc=$?
    vbad=$(printf '%s\n' "$vout" | grep -ciE 'disagrees about version|unknown symbol|not found' || true)
    if [ "$vrc" -eq 0 ] && [ "$vbad" -eq 0 ]; then
      combined_modversions_ok=1
      ok "combined-modversions-ok reference_symvers_sha256=$symvers_sha"
    else
      bad "combined-modversions-failed rc=$vrc disagreements=$vbad"
      printf '%s\n' "$vout" | head -20
    fi
    if grep -qE '^0x[0-9a-fA-F]+[[:space:]]+module_layout([[:space:]]|$)' "$REF"; then
      cp "$REF" "$WORK/ref-bad.symvers"
      awk 'BEGIN{done=0} $2=="module_layout" && done==0 { $1="0xdeadc0de"; done=1 } {print}' \
        "$WORK/ref-bad.symvers" >"$WORK/ref-bad.symvers.new"
      mv "$WORK/ref-bad.symvers.new" "$WORK/ref-bad.symvers"
      if cmp -s "$REF" "$WORK/ref-bad.symvers"; then
        bad "combined-modversions-self-test-did-not-modify-reference"
      else
        checked_ref_sha=$(sha256sum "$WORK/ref-bad.symvers" | cut -d' ' -f1)
        nout=$(depmod -e -E "$WORK/ref-bad.symvers" -b "$R" "$K" 2>&1); nrc=$?
        nbad=$(printf '%s\n' "$nout" | grep -ciE 'disagrees about version' || true)
        if [ "$nrc" -ne 0 ] || [ "$nbad" -gt 0 ]; then
          ok "combined-modversions-self-test-fired rc=$nrc disagreements=$nbad"
        else
          bad "combined-modversions-self-test-did-not-fire"
        fi
        rm -f "$WORK/ref-bad.symvers"
      fi
    else
      bad "reference Module.symvers has no module_layout symbol"
    fi
  else
    bad "missing artifact static/Module.symvers ($REF)"
  fi

  {
    echo "combined_depmod_ok=$cok"
    echo "combined_depmod_unknown=${cunk:-1}"
    echo "combined_modversions_ok=$combined_modversions_ok"
    echo "symvers_sha256=$symvers_sha"
    echo "checked_reference_sha256=$checked_ref_sha"
    for pkg in t2gmux t2smc; do
      [ -f "$WORK/addons/$pkg.ko" ] && echo "validated_imported_symbol_crcs[$pkg]=$combined_modversions_ok"
    done
  } >>"$WORK/addons/ADDON-MANIFEST"
else
  info "dkms=NOT-RUN (no collected sources; t2gmux-0.8 and t2smc-0.1 NOT verified)"
  incomplete=1
fi

# --- verdict ---------------------------------------------------------------
if [ "$fail" -ne 0 ]; then
  echo "STATIC-VERDICT FAIL kver=$K"
  exit 1
fi
if [ "$incomplete" -ne 0 ]; then
  echo "STATIC-VERDICT INCOMPLETE kver=$K reason=dkms-not-run"
  exit 3
fi
echo "STATIC-VERDICT PASS kver=$K"
exit 0
