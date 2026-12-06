#!/bin/bash
#
# t2-kvm-gate.sh <dir-with-debs> <work-dir> [expected-kernel-release]
#
# KVM boot gate for a built amd64 T2 kernel (the reports/t2-port-v7.3-rc6
# harness gate, made engine-neutral and kept off /var/tmp). Boots the image
# deb's vmlinuz under KVM + OVMF (EFI stub, EFI runtime services live) with a
# small busybox initramfs that mounts efivarfs, reads every variable, modprobes
# the T2 module stack and powers off.
#
# PASS needs: GATE-DONE, EFI boot, efivarfs mounted and every variable read,
# the booted release equal to the deb's (and to the 3rd argument when given),
# no panic, no oops other than the known t2bce_ave_init one (ERR_PTR parent
# with no T2 bound; 1003 fixes it, so it should not appear), and no failed
# modprobe except t2bce_vhci/t2bce_ave deferring (-517) with no T2 bridge.
# qemu has no T2 hardware: this proves generic bootability, the EFI runtime
# path and module link/init. It makes no T2 hardware claim.
#
# Exit 0 PASS, 1 FAIL, 3 INCOMPLETE (no engine, qemu, /dev/kvm or OVMF).
set -u -o pipefail
OUT=$(readlink -f "${1:?usage: $0 <dir-with-debs> <work-dir> [kver]}")
WROOT=${2:?usage: $0 <dir-with-debs> <work-dir> [kver]}
WANT_KVER=${3:-}
OVMF_CODE=${T2_OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}
OVMF_VARS=${T2_OVMF_VARS:-/usr/share/OVMF/OVMF_VARS_4M.fd}
IMAGE=${T2_GATE_IMAGE:-docker.io/library/debian:forky}
TIMEOUT=${T2_QEMU_TIMEOUT:-300}

ENGINE=""; for e in ${T2_GATE_ENGINE:-docker podman}; do command -v "$e" >/dev/null 2>&1 && ENGINE=$e && break; done
[ -n "$ENGINE" ] || { echo "GATE-VERDICT INCOMPLETE (no podman/docker)"; exit 3; }
command -v qemu-system-x86_64 >/dev/null || { echo "GATE-VERDICT INCOMPLETE (no qemu-system-x86_64)"; exit 3; }
[ -w /dev/kvm ] || { echo "GATE-VERDICT INCOMPLETE (/dev/kvm not writable)"; exit 3; }
[ -f "$OVMF_CODE" ] && [ -f "$OVMF_VARS" ] || { echo "GATE-VERDICT INCOMPLETE (no OVMF)"; exit 3; }
mkdir -p "$WROOT" || exit 1
case "$(findmnt -no FSTYPE -T "$WROOT" 2>/dev/null)" in tmpfs|ramfs) echo "ERROR: $WROOT is tmpfs"; exit 1 ;; esac
W=$(mktemp -d "$(readlink -f "$WROOT")/kvmgate.XXXXXX") || exit 1
LOG="$W/console.log"

cat >"$W/mk.sh" <<'MEOF'
set -eu
apt-get update -qq >/dev/null; apt-get install -y -qq busybox-static kmod xz-utils cpio >/dev/null 2>&1
IMG=$(ls /out/linux-image-*_amd64.deb | grep -v -- -dbg_)
dpkg-deb -x "$IMG" /root/r; K=$(ls /root/r/lib/modules); M=/root/r/lib/modules/$K
I=/w/i; mkdir -p $I/bin $I/sbin $I/proc $I/sys $I/dev $I/tmp $I/lib/modules/$K
cp /bin/busybox $I/bin/busybox
cp /usr/bin/kmod $I/sbin/kmod; for l in modprobe insmod lsmod; do ln -sf kmod $I/sbin/$l; done
for lib in $(ldd /usr/bin/kmod | grep -oE '/[^ ]+\.so[^ ]*'); do mkdir -p $I$(dirname $lib); cp -L $lib $I$lib; done
want="efivarfs t2bce_core t2bce_dma t2bce_vhci t2bce_audio t2bce_ave apple-gmux hid-apple hid-appletb-kbd hid-appletb-bl hid-magicmouse apfs brcmfmac efi_pstore"
depmod -b /root/r $K
list=$(for m in $want; do modprobe -d /root/r -S $K --show-depends $m 2>/dev/null | awk '$1=="insmod"{print $2}'; done | sort -u)
for f in $list; do rel=${f#/root/r}; mkdir -p $I$(dirname $rel); cp $f $I$rel; done
cp $M/modules.order $M/modules.builtin* $I/lib/modules/$K/ 2>/dev/null || true
depmod -b $I $K
echo "$want" > $I/want
cat > $I/init <<'IEOF'
#!/bin/busybox sh
/bin/busybox --install -s /bin
export PATH=/sbin:/bin
mount -t proc proc /proc; mount -t sysfs sys /sys; mount -t devtmpfs dev /dev
echo GATE-INIT-START $(uname -r)
echo GATE-BOOT-KVER=$(uname -r)
[ -d /sys/firmware/efi ] && echo GATE-EFI-BOOT-YES || echo GATE-EFI-BOOT-NO
t2=no; for d in /sys/bus/pci/devices/*; do [ "$(cat $d/vendor)$(cat $d/device)" = 0x106b0x1801 ] && t2=yes; done; echo GATE-T2-BRIDGE=$t2
modprobe efivarfs 2>/dev/null; mount -t efivarfs efivarfs /sys/firmware/efi/efivars && echo GATE-EFIVARFS-MOUNTED || echo GATE-EFIVARFS-MOUNT-FAIL
echo GATE-EFIVARS-COUNT=$(ls /sys/firmware/efi/efivars | wc -l)
r=0; for f in /sys/firmware/efi/efivars/*; do cat "$f" >/dev/null 2>&1 && r=$((r+1)); done; echo GATE-EFIVARS-READ=$r
for m in $(cat /want); do modprobe $m >/tmp/e 2>&1 && echo GATE-MODPROBE-OK $m || echo GATE-MODPROBE-FAIL $m $(cat /tmp/e); done
echo GATE-LSMOD-COUNT=$(lsmod | tail -n +2 | wc -l)
echo GATE-TAINT=$(cat /proc/sys/kernel/tainted)
dmesg | grep -iE "BUG:|WARNING:|Oops|Call Trace|unknown symbol|disagrees about version" | head -20 | sed 's/^/GATE-DMESG /'
echo GATE-DONE
poweroff -f
IEOF
chmod +x $I/init
(cd $I && find . | cpio -o -H newc 2>/dev/null | gzip -1) > /w/initrd.gz
cp /root/r/boot/vmlinuz-$K /w/vmlinuz; echo $K > /w/kver
if [ "${DO_CHOWN:-0}" = 1 ]; then chown -R HOSTUID /w; fi
MEOF
sed -i "s/HOSTUID/$(id -u):$(id -g)/" "$W/mk.sh"
# Only a root docker needs the chown: under rootless podman container root already is
# the invoking user, and chown to the host uid would hand the files to a subuid.
CHOWN_ENV=(); [ "$ENGINE" = docker ] && CHOWN_ENV=(-e DO_CHOWN=1)
"$ENGINE" run --rm "${CHOWN_ENV[@]}" -v "$OUT":/out:ro -v "$W":/w "$IMAGE" bash /w/mk.sh >"$W/mk.log" 2>&1 \
  || { echo "GATE-VERDICT INCOMPLETE (initramfs build failed, $W/mk.log)"; exit 3; }
K=$(cat "$W/kver")
cp "$OVMF_VARS" "$W/vars.fd"
timeout "$TIMEOUT" qemu-system-x86_64 -enable-kvm -cpu host -m 2048 -smp 4 -machine q35 \
  -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE" \
  -drive if=pflash,format=raw,file="$W/vars.fd" \
  -kernel "$W/vmlinuz" -initrd "$W/initrd.gz" \
  -append "console=ttyS0,115200 panic=-1" -nographic -no-reboot >"$LOG" 2>&1
echo "qemu rc=$? kver=$K log=$LOG"
grep -a -E "GATE-|Kernel panic" "$LOG" | tr -d '\r' | head -60
L=$(tr -d '\r' <"$LOG")
cnt=$(grep -ao 'GATE-EFIVARS-COUNT=[0-9]*' <<<"$L" | head -1 | cut -d= -f2)
rd=$(grep -ao 'GATE-EFIVARS-READ=[0-9]*' <<<"$L" | head -1 | cut -d= -f2)
boot=$(grep -ao 'GATE-BOOT-KVER=[^[:space:]]*' <<<"$L" | head -1 | cut -d= -f2)
oops=$(grep -aoE 'Oops: [0-9a-f]{4} \[#[0-9]+\]' <<<"$L" | grep -oE '#[0-9]+' | sort -u | wc -l)
known=$(grep -aq 't2bce_ave_init+' <<<"$L" && echo 1 || echo 0)
why=""
grep -aq 'GATE-DONE' <<<"$L" || why="$why no-GATE-DONE"
grep -aq 'GATE-EFI-BOOT-YES' <<<"$L" || why="$why no-EFI-boot"
grep -aq 'GATE-EFIVARFS-MOUNTED' <<<"$L" || why="$why efivarfs-not-mounted"
{ [ -n "$cnt" ] && [ "$cnt" -gt 0 ] && [ "$rd" = "$cnt" ]; } || why="$why efivars-read=$rd/$cnt"
[ "$boot" = "$K" ] || why="$why booted=$boot!=deb=$K"
[ -z "$WANT_KVER" ] || [ "$K" = "$WANT_KVER" ] || why="$why deb=$K!=expected=$WANT_KVER"
# Without the T2 bridge (106b:1801, never present in qemu) t2bce_vhci and
# t2bce_ave defer (-517, EPROBE_DEFER) by design; any other failure counts.
t2b=$(grep -ao 'GATE-T2-BRIDGE=[a-z]*' <<<"$L" | head -1 | cut -d= -f2)
mf=$(grep -a 'GATE-MODPROBE-FAIL' <<<"$L")
[ "$t2b" = yes ] || mf=$(grep -avE 'GATE-MODPROBE-FAIL t2bce_(vhci|ave) .*Unknown error 517' <<<"$mf")
[ -z "$mf" ] || why="$why modprobe-fail"
grep -aqiE 'unknown symbol|disagrees about version' <<<"$L" && why="$why symbol-errors"
grep -aq 'Kernel panic' <<<"$L" && why="$why panic"
[ "$oops" -le "$known" ] || why="$why unexplained-oops($oops,known=$known)"
if [ -z "$why" ]; then echo "GATE-VERDICT PASS kver=$K (known t2bce_ave oops: $known) log=$LOG"; exit 0; fi
echo "GATE-VERDICT FAIL kver=$K:$why log=$LOG"; exit 1
