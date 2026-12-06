#!/usr/bin/env bash
#
# anfe-wunner-kvm-initramfs.sh -- in-container initramfs builder for the
# generic KVM boot gate (anfe-wunner-kvm-gate.sh).
#
# Run INSIDE a pinned Debian forky image.  Pins apt to the frozen snapshot,
# proves the install would remove 0 packages, installs busybox/kmod/cpio
# (container-only), extracts the ACTUAL candidate image deb into /work/root,
# and builds a minimal EFI-capable initramfs at /work/boot/ containing the T2
# in-tree module stack EXCEPT the optional no-device t2bce_ave probe (which is
# never loaded here, so an AVE oops can never be silently accepted).
#
# Env: T2_KVER, T2_FORKY_SNAPSHOT, T2_IMG_DEB, ART=/artifacts, WORK=/work
# Produces: /work/boot/vmlinuz-$K, /work/boot/initrd.gz, /work/boot/kver
set -u -o pipefail

: "${T2_KVER:?T2_KVER required}"
: "${T2_FORKY_SNAPSHOT:?T2_FORKY_SNAPSHOT required}"
: "${T2_IMG_DEB:?T2_IMG_DEB required}"
ART="${ART:-/artifacts}"
WORK="${WORK:-/work}"
SNAP="$T2_FORKY_SNAPSHOT"
K="$T2_KVER"

mkdir -p "$WORK/tmp"
export TMPDIR="$WORK/tmp"

KEYRING=
for k in /usr/share/keyrings/debian-archive-keyring.pgp \
         /usr/share/keyrings/debian-archive-keyring.gpg; do
  [ -f "$k" ] && KEYRING=$k && break
done
[ -n "$KEYRING" ] || { echo "KVM-BUILD-FAIL no-debian-keyring"; exit 1; }

# Only the single pinned forky snapshot suite is allowed.  The operator rules
# prohibit forky-updates/forky-security (and any other suite); do not add a
# debian-security stanza or a *-updates suite here.  The Forky security suite
# does not exist at the snapshot, so such a stanza makes apt-get update fail.
cat >/etc/apt/sources.list.d/debian.sources <<EOF
Types: deb
URIs: http://snapshot.debian.org/archive/debian/${SNAP}
Suites: forky
Components: main
Signed-By: ${KEYRING}
EOF
echo 'Acquire::Check-Valid-Until "false";' >/etc/apt/apt.conf.d/99-anfe-kvm

# Fail closed on ANY index fetch failure: default apt returns 0 on a partial
# fetch (warnings, "old ones used instead"), which would let a broken/unpinned
# update pass.  APT::Update::Error-Mode=any makes any failure non-zero.
apt-get -o APT::Update::Error-Mode=any update -qq || { echo "KVM-BUILD-FAIL apt-update"; exit 1; }
DEPS="busybox-static kmod cpio gzip xz-utils"
# shellcheck disable=SC2086
sim=$(apt-get install -s -y ${DEPS} 2>&1) || { echo "KVM-BUILD-FAIL apt-sim"; exit 1; }
remv=$(printf '%s\n' "$sim" | grep -c '^Remv' || true)
echo "KVM-BUILD-INFO apt_snapshot=$SNAP apt_removals=$remv"
[ "$remv" = 0 ] || { echo "KVM-BUILD-FAIL apt-would-remove=$remv"; exit 1; }
# shellcheck disable=SC2086
apt-get install -y -qq ${DEPS} >/dev/null 2>&1 || { echo "KVM-BUILD-FAIL apt-install"; exit 1; }

R="$WORK/root"
rm -rf "$R"; mkdir -p "$R"
dpkg-deb -x "$T2_IMG_DEB" "$R" || { echo "KVM-BUILD-FAIL extract-image"; exit 1; }
k=$(ls "$R/lib/modules" 2>/dev/null | head -1)
[ "$k" = "$K" ] || { echo "KVM-BUILD-FAIL kver=${k:-none} expected=$K"; exit 1; }
M="$R/lib/modules/$K"

I="$WORK/i"
rm -rf "$I"
mkdir -p "$I/bin" "$I/sbin" "$I/proc" "$I/sys" "$I/dev" "$I/tmp" "$I/lib/modules/$K"

cp /bin/busybox "$I/bin/busybox" || { echo "KVM-BUILD-FAIL busybox"; exit 1; }
cp /usr/bin/kmod "$I/sbin/kmod"
for l in modprobe insmod lsmod; do ln -sf kmod "$I/sbin/$l"; done
for lib in $(ldd /usr/bin/kmod | grep -oE '/[^ ]+\.so[^ ]*'); do
  mkdir -p "$I$(dirname "$lib")"
  cp -L "$lib" "$I$lib"
done

# The T2 stack.  t2bce_vhci and t2bce_ave are collected for presence/loading
# but are NOT auto-loaded: qemu has no T2 PCI device (106b:1801), so the init
# script SKIPs vhci when the actual PCI trace shows no BCE (and AVE is always
# left unloaded).  This is a VM-only skip, never a T2 hardware claim.
want_load="efivarfs t2bce_core t2bce_dma t2bce_audio apple-gmux hid-apple hid-appletb-kbd hid-appletb-bl hid-magicmouse efi_pstore"
want_optional="t2bce_vhci t2bce_ave"
want="$want_load $want_optional"
depmod -b "$R" "$K"
list=$(for m in $want; do
         modprobe -d "$R" -S "$K" --show-depends "$m" 2>/dev/null | awk '$1=="insmod"{print $2}'
       done | LC_ALL=C sort -u)
for f in $list; do
  rel=${f#"$R"}
  mkdir -p "$I$(dirname "$rel")"
  cp "$f" "$I$rel"
done
cp "$M/modules.order" "$M/modules.builtin" "$M/modules.builtin.modinfo" \
   "$I/lib/modules/$K/" 2>/dev/null || true
depmod -b "$I" "$K"
echo "$want_load" >"$I/want_load"
echo "$want_optional" >"$I/want_optional"

# Record whether the optional AVE module exists in the image (informational).
if find "$M" -name 't2bce_ave.ko*' 2>/dev/null | grep -q .; then
  echo present >"$I/ave"
else
  echo absent >"$I/ave"
fi

cat >"$I/init" <<'IEOF'
#!/bin/busybox sh
/bin/busybox --install -s /bin
export PATH=/sbin:/bin
mount -t proc proc /proc
mount -t sysfs sys /sys
mount -t devtmpfs dev /dev
echo "GATE-INIT-START $(uname -r)"
echo "GATE-BOOT-KVER=$(uname -r)"
if [ -d /sys/firmware/efi ]; then echo GATE-EFI-BOOT-YES; else echo GATE-EFI-BOOT-NO; fi
modprobe efivarfs && echo GATE-MODPROBE-OK efivarfs || echo GATE-MODPROBE-FAIL efivarfs
mount -t efivarfs efivarfs /sys/firmware/efi/efivars && echo GATE-EFIVARFS-MOUNTED || echo GATE-EFIVARFS-MOUNT-FAIL
n=$(ls /sys/firmware/efi/efivars 2>/dev/null | wc -l)
r=0
for f in /sys/firmware/efi/efivars/*; do cat "$f" >/dev/null 2>&1 && r=$((r+1)); done
echo "GATE-EFIVARS-COUNT=$n"
echo "GATE-EFIVARS-READ=$r"
# Actual PCI trace; BCE = Apple T2 Bridge Controller 106b:1801.
bce=0
for d in /sys/bus/pci/devices/*; do
  [ -f "$d/vendor" ] || continue
  v=$(cat "$d/vendor" 2>/dev/null)
  dv=$(cat "$d/device" 2>/dev/null)
  echo "GATE-PCI $(basename "$d") vendor=$v device=$dv"
  if [ "$v" = "0x106b" ] && [ "$dv" = "0x1801" ]; then bce=1; fi
done
echo "GATE-BCE-PRESENT=$bce"
for m in $(cat /want_load); do
  modprobe "$m" >/tmp/e 2>&1 && echo "GATE-MODPROBE-OK $m" || echo "GATE-MODPROBE-FAIL $m $(cat /tmp/e)"
done
# t2bce_vhci: never attempt without a BCE device; otherwise load and FAIL on error.
if grep -qx t2bce_vhci /want_optional; then
  if [ "$bce" = 1 ]; then
    modprobe t2bce_vhci >/tmp/e 2>&1 && echo "GATE-MODPROBE-OK t2bce_vhci" || echo "GATE-MODPROBE-FAIL t2bce_vhci $(cat /tmp/e)"
  else
    echo "GATE-MODPROBE-SKIP t2bce_vhci no-BCE(no 106b:1801)"
  fi
fi
# Optional no-device AVE probe: deliberately NOT loaded (no T2 device under qemu).
echo "GATE-AVE-PROBE=SKIP optional_no_device_ave_not_loaded module=$(cat /ave 2>/dev/null || echo unknown)"
echo "GATE-LSMOD-COUNT=$(lsmod | tail -n +2 | wc -l)"
dmesg | grep -iE "BUG:|WARNING:|Oops|Call Trace|unknown symbol|taint" | head -20 | sed 's/^/GATE-DMESG /'
echo GATE-DONE
poweroff -f
IEOF
chmod +x "$I/init"

mkdir -p "$WORK/boot"
(cd "$I" && find . | cpio -o -H newc 2>/dev/null | gzip -1) >"$WORK/boot/initrd.gz" \
  || { echo "KVM-BUILD-FAIL initramfs"; exit 1; }
cp "$R/boot/vmlinuz-$K" "$WORK/boot/vmlinuz-$K"
printf '%s\n' "$K" >"$WORK/boot/kver"
echo "KVM-BUILD-INFO vmlinuz-sha256=$(sha256sum "$WORK/boot/vmlinuz-$K" | cut -d' ' -f1)"
echo "KVM-BUILD-INFO initrd-sha256=$(sha256sum "$WORK/boot/initrd.gz" | cut -d' ' -f1)"
echo "KVM-BUILD-OK kver=$K"
