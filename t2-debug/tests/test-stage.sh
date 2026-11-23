#!/bin/bash
# Test harness for ncz-t2-debug-stage against a scratch loop-mounted vfat ESP.
set -u
T=$(mktemp -d /var/tmp/ncz-t2-dbg-test.XXXXXX)
D=$1   # dir containing ncz-t2-debug-stage, entries.tsv, refind.conf fixture
pass=0; failc=0
ok() { echo "PASS: $*"; pass=$((pass+1)); }
bad() { echo "FAIL: $*"; failc=$((failc+1)); }
truncate -s 256M $T/esp.img && mkfs.vfat $T/esp.img && mkdir $T/esp $T/boot && mount -o loop $T/esp.img $T/esp || { echo setup failed; exit 2; }
trap 'umount $T/esp; rm -rf $T' EXIT
mkdir -p $T/esp/EFI/BOOT
cp $D/tests/fixture-refind.conf $T/esp/EFI/BOOT/refind.conf
for k in 7.2.8-3-t2-trixie 7.3.0-rc5-1-t2-trixie; do head -c 1000 /dev/urandom > $T/esp/vmlinuz-$k; head -c 1000 /dev/urandom > $T/esp/initrd.img-$k; done
for k in $(grep -v '^#' $D/entries.tsv | cut -f2 | sort -u); do head -c 2000 /dev/urandom > $T/boot/vmlinuz-$k; head -c 3000 /dev/urandom > $T/boot/initrd.img-$k; done
# the stable-class kver used by the profile-`same` tests (not in entries.tsv)
for k in 7.2.8-3-t2-trixie; do head -c 2000 /dev/urandom > $T/boot/vmlinuz-$k; head -c 3000 /dev/urandom > $T/boot/initrd.img-$k; done
export NCZ_T2_DEBUG_ESP=$T/esp NCZ_T2_DEBUG_BOOT=$T/boot
X="bash $D/ncz-t2-debug-stage"
orig=$(sha256sum $T/esp/EFI/BOOT/refind.conf | cut -d' ' -f1)

$X entries $D/entries.tsv > $T/o1 2>&1 && ok "entries run" || { bad "entries run"; cat $T/o1; }
head -n $(wc -l < $D/tests/fixture-refind.conf) $T/esp/EFI/BOOT/refind.conf | cmp -s - $D/tests/fixture-refind.conf && ok "generated part byte-identical prefix" || bad "prefix changed"
blk=$(awk '/^# BEGIN ncz-t2-debug/{f=1} f; /^# END ncz-t2-debug/{f=0}' $T/esp/EFI/BOOT/refind.conf)
[ $(grep -c '^menuentry ' <<<"$blk") = 27 ] && [ $(grep -c '^menuentry "DEBUG [0-9]' <<<"$blk") = 27 ] && ok "exactly 27 DEBUG entries inside the block" || bad "entry count"
[ $(grep -c '^menuentry ' $T/esp/EFI/BOOT/refind.conf) = $(( $(grep -c '^menuentry ' $D/tests/fixture-refind.conf) + 27 )) ] && ok "no menuentry added outside the block" || bad "menuentry outside block"
grep -q 'default_selection "Stable (Default)"' $T/esp/EFI/BOOT/refind.conf && ok "default kept" || bad "default"
grep -A3 'DEBUG 2 ' $T/esp/EFI/BOOT/refind.conf | grep options | grep -q ttyS0 && bad "tty profile has ttyS0" || ok "tty profile has no ttyS0"
grep -A3 'DEBUG 7 ' $T/esp/EFI/BOOT/refind.conf | grep options | grep -q 'modprobe.blacklist=efivarfs,efi_pstore' && ok "noefivars profile blocks efivarfs" || bad "noefivars profile"
grep -A3 'DEBUG 1 ' $T/esp/EFI/BOOT/refind.conf | grep options | grep -q 'root=PARTUUID=fe00b9ef-21df-4447-9ce7-1d2cf7fc2c6f rootwait rootfstype=btrfs rw rootflags=subvol=@rootfs console=ttyS0' && ok "root opts carried" || bad "root opts"
$X entries $D/entries.tsv > $T/o2 2>&1 && [ $(grep -c 'BEGIN ncz-t2-debug' $T/esp/EFI/BOOT/refind.conf) = 1 ] && ok "idempotent re-run" || { bad "re-run"; cat $T/o2; }
$X verify $D/entries.tsv > $T/o3 2>&1 && ok "verify passes" || { bad "verify"; cat $T/o3; }
# stable-class TEST entry with profile `same`: accepted, boots with the
# Stable (Default) entry's options and no console/debug profile tokens.
printf 'TEST 7.2.8-3 (same options as default)\t7.2.8-3-t2-trixie\tsame\n' > $T/same.tsv
$X entries $T/same.tsv > $T/os1 2>&1 && ok "accepts stable-class TEST entry with same profile" || { bad "stable TEST entry with same profile"; cat $T/os1; }
blk2=$(awk '/^# BEGIN ncz-t2-debug/{f=1} f; /^# END ncz-t2-debug/{f=0}' $T/esp/EFI/BOOT/refind.conf)
grep -A3 'menuentry "TEST 7.2.8-3 ' <<<"$blk2" | grep options | grep -q 'systemd.condition_first_boot=false audit_backlog_limit=8192 quiet loglevel=3 vt.global_cursor_default=0 systemd.show_status=false' && ok "same profile carries the Stable (Default) options" || bad "same profile does not carry Stable options"
grep -A3 'menuentry "TEST 7.2.8-3 ' <<<"$blk2" | grep options | grep -q 'initcall_debug' && bad "same profile leaked console/debug tokens" || ok "same profile has no console/debug tokens"
grep -q 'default_selection "Stable (Default)"' $T/esp/EFI/BOOT/refind.conf && ok "same entry keeps default selection" || bad "default changed by same entry"
# negative: stable kver with a title that does not start with TEST
printf 'X\t7.2.8-3-t2-trixie\tsame\n' > $T/badstable1.tsv
before=$(sha256sum $T/esp/EFI/BOOT/refind.conf)
$X entries $T/badstable1.tsv > $T/os2 2>&1 && bad "accepted stable kver with non-TEST title" || { [ "$before" = "$(sha256sum $T/esp/EFI/BOOT/refind.conf)" ] && ok "rejects stable kver with non-TEST title, conf untouched" || bad "conf changed on reject"; }
# negative: stable kver with a console profile (serial / tty)
printf 'TEST - stable with serial\t7.2.8-3-t2-trixie\tserial\n' > $T/badstable2.tsv
$X entries $T/badstable2.tsv > $T/os3 2>&1 && bad "accepted stable kver with serial profile" || ok "rejects stable kver with serial profile"
printf 'TEST - stable with tty\t7.2.8-3-t2-trixie\ttty\n' > $T/badstable3.tsv
$X entries $T/badstable3.tsv > $T/os4 2>&1 && bad "accepted stable kver with tty profile" || ok "rejects stable kver with tty profile"
# restore the entries.tsv block that the remaining checks read
$X entries $D/entries.tsv > $T/os5 2>&1 && ok "restored entries.tsv block" || { bad "restore entries.tsv block"; cat $T/os5; }
# negative: stable-class kver in spec
printf 'X\t7.2.8-3-t2-trixie\tserial\n' > $T/bad.tsv
before=$(sha256sum $T/esp/EFI/BOOT/refind.conf)
$X entries $T/bad.tsv > $T/o4 2>&1 && bad "accepted non-rc kver" || { [ "$before" = "$(sha256sum $T/esp/EFI/BOOT/refind.conf)" ] && ok "rejects non-rc kver, conf untouched" || bad "conf changed on reject"; }
# negative: bad profile
printf 'X\t7.3.0-rc5-2-t2-trixie\tfoo\n' > $T/bad2.tsv
$X entries $T/bad2.tsv > $T/o5 2>&1 && bad "accepted bad profile" || ok "rejects bad profile"
# negative: generated loader missing -> verify must fail
mv $T/esp/vmlinuz-7.3.0-rc5-1-t2-trixie $T/esp/moved
$X verify $D/entries.tsv > $T/o6 2>&1 && bad "verify passed with missing generated loader" || ok "verify fails on missing generated loader"
before=$(sha256sum $T/esp/EFI/BOOT/refind.conf)
$X entries $D/entries.tsv > $T/o7 2>&1 && bad "entries accepted with missing loader" || { [ "$before" = "$(sha256sum $T/esp/EFI/BOOT/refind.conf)" ] && ok "entries refuses, conf untouched" || bad "conf changed on refusal"; }
mv $T/esp/moved $T/esp/vmlinuz-7.3.0-rc5-1-t2-trixie
# negative: default changed by someone -> verify fails
sed -i 's/default_selection "Stable (Default)"/default_selection "DEBUG 1"/' $T/esp/EFI/BOOT/refind.conf
$X verify $D/entries.tsv > $T/o8 2>&1 && bad "verify passed with changed default" || ok "verify fails on changed default"
# negative: title containing Stable (Default)
printf 'Stable (Default) x\t7.3.0-rc5-2-t2-trixie\tserial\n' > $T/bad3.tsv
$X entries $T/bad3.tsv > $T/o9 2>&1 && bad "accepted colliding title" || ok "rejects colliding title"
grep -A3 'DEBUG 8 ' $T/esp/EFI/BOOT/refind.conf | grep options | grep -q 'fbcon=font:TER16x32 systemd.unit=multi-user.target systemd.show_status=1 nomodeset modprobe.blacklist=amdgpu,i915,t2gmux,apple_gmux,sbs,sbshc' && ok "extra tokens appended" || bad "extra tokens"
printf 'X\t7.3.0-rc5-2-t2-trixie\ttty\tinit=/bin/sh\n' > $T/bad4.tsv
$X entries $T/bad4.tsv > $T/o10 2>&1 && bad "accepted init= extra" || ok "rejects init= extra"
printf 'X\t7.3.0-rc5-2-t2-trixie\ttty\tfoo;reboot\n' > $T/bad5.tsv
$X entries $T/bad5.tsv > $T/o11 2>&1 && bad "accepted shell metachar extra" || ok "rejects metachar extra"
# install: DKMS verification. Stub apt-get/dpkg-deb/dkms so no packages are
# really installed; the tool's own refind.conf/ESP guarantees still run.
mkdir -p $T/bin $T/debs
: > $T/debs/linux-image-7.2.8-3-t2-trixie_amd64.deb
: > $T/debs/linux-headers-7.2.8-3-t2-trixie_amd64.deb
cat > $T/bin/apt-get <<'EOF'
#!/bin/bash
echo "Inst ncz-stub"
echo "Conf ncz-stub"
exit 0
EOF
cat > $T/bin/dpkg-deb <<'EOF'
#!/bin/bash
f=$2; b=$(basename "$f"); b=${b%.deb}; b=${b#linux-image-}; b=${b%%_*}
echo "linux-image-$b"
EOF
cat > $T/bin/dkms <<'EOF'
#!/bin/bash
k=
while [ $# -gt 0 ]; do case "$1" in -k) k=$2; shift 2;; *) shift;; esac; done
mods=${NCZ_T2_DKMS_MODULES:-t2smc t2gmux t2smp t2thunderbolt}
missing=" ${NCZ_T2_STUB_DKMS_MISSING:-} "
for m in $mods; do
    case "$missing" in
        *" $m "*) echo "$m/1.0, $k, x86_64: error: build failed" ;;
        *)        echo "$m/1.0, $k, x86_64: installed" ;;
    esac
done
exit 0
EOF
chmod +x $T/bin/apt-get $T/bin/dpkg-deb $T/bin/dkms
export NCZ_T2_DKMS_MODULES="t2smc t2gmux t2smp t2thunderbolt"
PATH="$T/bin:$PATH" NCZ_T2_STUB_DKMS_MISSING="" $X install $T/debs > $T/oi1 2>&1 && ok "install passes when all four DKMS modules are installed" || { bad "install with all DKMS modules installed"; cat $T/oi1; }
PATH="$T/bin:$PATH" NCZ_T2_STUB_DKMS_MISSING="t2smp" $X install $T/debs > $T/oi2 2>&1 && bad "install passed with a missing DKMS module" || ok "install fails when a DKMS module is not installed"
grep -q 't2smp' $T/oi2 && ok "failing install names the missing module" || bad "failing install did not name the missing module"
echo "RESULT pass=$pass fail=$failc"
