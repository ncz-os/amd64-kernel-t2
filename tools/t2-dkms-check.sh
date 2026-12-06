#!/bin/bash
#
# t2-dkms-check.sh <deb-dir> <assets-kernel-dir> <out-dir> [module ...]
#
# Proves the out-of-tree T2 DKMS modules build against a built kernel without
# installing anything on a test host. In a debian:forky container it installs
# the linux-headers deb from <deb-dir>, lays each module out the way
# cix-installer post-install/56-t2-dkms.sh does (dkms.conf + src/. +
# patches/ in /usr/src/<name>-<version>), runs `dkms add` / `dkms build`, and
# records per module:
#   - the .ko, the dkms build log, modinfo
#   - vermagic == the kernel release (also compared with the vermagic of a
#     module taken from the linux-image deb in <deb-dir>)
#   - every undefined symbol of the .ko is exported by the headers'
#     Module.symvers (vmlinux and every in-tree module; the T2 DKMS modules import from nothing else)
#   - every imported CRC equals the one in the kernel's Module.symvers
#   - compiler/modpost warnings in make.log (listed, not fatal)
#
# <assets-kernel-dir> is assets/kernel of a cix-installer checkout (holds
# t2gmux/, t2smc/, ...). Default modules: t2smc t2gmux.
# Engine: docker, else podman ($T2_DKMS_ENGINE overrides). Image
# $T2_DKMS_IMAGE (default docker.io/library/debian:forky).
#
# Exit 0 every module built and verified, 1 a build or check failed, 2 usage.
set -u -o pipefail
[ $# -ge 3 ] || { echo "usage: $0 <deb-dir> <assets-kernel-dir> <out-dir> [module ...]" >&2; exit 2; }
DEBS=$(readlink -f "$1")
ASSETS=$(readlink -f "$2")
OUT=$3
shift 3
MODS=${*:-t2smc t2gmux}
IMAGE=${T2_DKMS_IMAGE:-docker.io/library/debian:forky}
ENGINE=""; for e in ${T2_DKMS_ENGINE:-docker podman}; do command -v "$e" >/dev/null 2>&1 && ENGINE=$e && break; done
[ -n "${ENGINE}" ] || { echo "ERROR: no docker/podman"; exit 2; }
HDEB=$(ls "${DEBS}"/linux-headers-*_amd64.deb 2>/dev/null | head -n 1)
IDEB=$(ls "${DEBS}"/linux-image-*_amd64.deb 2>/dev/null | grep -v -- -dbg_ | head -n 1)
[ "$(ls "${DEBS}"/linux-headers-*_amd64.deb | wc -l)" = 1 ] || { echo "ERROR: ${DEBS} must hold exactly one linux-headers deb"; exit 2; }
[ -n "${HDEB}" ] && [ -n "${IDEB}" ] || { echo "ERROR: ${DEBS} needs a linux-headers and a linux-image amd64 deb"; exit 2; }
for m in ${MODS}; do [ -f "${ASSETS}/${m}/dkms.conf" ] || { echo "ERROR: ${ASSETS}/${m}/dkms.conf missing"; exit 2; }; done
case "$(findmnt -no FSTYPE -T "$(dirname "${OUT}")" 2>/dev/null)" in tmpfs|ramfs) echo "ERROR: ${OUT} is on tmpfs"; exit 2 ;; esac
mkdir -p "${OUT}" || exit 2
OUT=$(readlink -f "${OUT}")
KREL=$(dpkg-deb -f "${HDEB}" Package | sed 's/^linux-headers-//')
echo "== headers $(basename "${HDEB}") release ${KREL}; modules: ${MODS}"

cat >"${OUT}/inner.sh" <<'IEOF'
set -u
KREL=$1; HDEB_NAME=$2; IDEB_NAME=$3; shift 3
apt-get update -qq >/dev/null
apt-get install -y -qq --no-install-recommends dkms build-essential kmod openssl libelf-dev bc flex bison binutils xz-utils zstd dwarves >/dev/null 2>&1 \
  || { echo "INNER-FAIL apt install"; exit 1; }
dpkg -i "/debs/${HDEB_NAME}" >/out/headers-install.log 2>&1 || { echo "INNER-FAIL headers install"; tail -n 5 /out/headers-install.log; exit 1; }
[ -d "/lib/modules/${KREL}/build" ] || { echo "INNER-FAIL no /lib/modules/${KREL}/build"; exit 1; }
echo "compiler: $(gcc --version | head -n 1)"
# a reference module from the image deb for the vermagic comparison
dpkg-deb -x "/debs/${IDEB_NAME}" /root/img
ref=$(find /root/img/lib/modules -name 'hid-apple.ko*' -o -name 'apfs.ko*' | head -n 1)
refmagic=""
if [ -n "${ref}" ]; then refmagic=$(modinfo -F vermagic "${ref}" 2>/dev/null); fi
# struct module layout: a DKMS module built without pahole/BTF gets a different
# .gnu.linkonce.this_module size and is refused at load (Exec format error)
tm_size() { readelf -SW "$1" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i==".gnu.linkonce.this_module") print $(i+4)}'; }
refsize=""; [ -n "${ref}" ] && refsize=$(tm_size "${ref}")
echo "REF-THIS_MODULE-SIZE ${refsize:-unknown} ($(pahole --version))"
echo "REF-VERMAGIC ${refmagic:-unreadable (${ref:-no module found})}"
rc=0
for m in "$@"; do
  src=/assets/$m
  ver=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' "$src/dkms.conf" | head -n 1)
  d=/usr/src/$m-$ver
  rm -rf "$d"; mkdir -p "$d"
  cp -a "$src/dkms.conf" "$d/"
  [ -d "$src/src" ] && cp -a "$src/src/." "$d/"
  [ -d "$src/patches" ] && { mkdir -p "$d/patches"; cp -a "$src/patches/." "$d/patches/"; }
  mkdir -p /out/$m
  if ! dkms add -m "$m" -v "$ver" >/out/$m/dkms-add.log 2>&1; then
    echo "RESULT $m $ver BUILD-FAILED (dkms add)"; sed "s/^/ERR $m /" /out/$m/dkms-add.log | head -n 10; rc=1; continue
  fi
  if dkms build -m "$m" -v "$ver" -k "$KREL" >/out/$m/dkms-build.log 2>&1; then
    ko=$(find /var/lib/dkms/$m/$ver/$KREL -name "$m.ko*" | head -n 1)
    if [ -z "$ko" ] || [ ! -f "$ko" ]; then echo "RESULT $m $ver BUILD-FAILED (dkms build exited 0 but produced no $m.ko)"; rc=1; continue; fi
    cp -a "$ko" /out/$m/
    kof=/out/$m/$(basename "$ko")
    modinfo "$kof" >/out/$m/modinfo.txt 2>&1
    vm=$(modinfo -F vermagic "$kof")
    nm -u "$kof" 2>/dev/null | awk '{print $2}' | sort -u >/out/$m/undefined-symbols.txt
    # exported symbols: the kernel's Module.symvers (field 2 is the name)
    awk '{print $2}' /lib/modules/${KREL}/build/Module.symvers | sort -u >/tmp/exported
    # _GLOBAL_OFFSET_TABLE_ is the one linker-generated symbol in nm -u that is not a module import
    missing=$(comm -23 /out/$m/undefined-symbols.txt /tmp/exported | grep -v '^_GLOBAL_OFFSET_TABLE_$' | tr '\n' ' ')
    cp -a "$(find /var/lib/dkms/$m/$ver -name make.log | head -n 1)" /out/$m/make.log 2>/dev/null || echo "WARN $m: no make.log found"
    warns=$(grep -ciE 'warning:|WARNING:' /out/$m/make.log /out/$m/dkms-build.log | awk -F: '{n+=$2} END {print n+0}')
    # modversions: every CRC the module imports must equal the one in the kernel's Module.symvers
    modprobe --dump-modversions "$kof" 2>/dev/null | awk '{print $2, $1}' | sort >/tmp/mv
    awk -F'\t' '{print $2, $1}' /lib/modules/${KREL}/build/Module.symvers | sort >/tmp/sv
    crcbad=$(join /tmp/mv /tmp/sv | awk 'tolower($2)!=tolower($3)' | wc -l); crcmiss=$(join -v1 /tmp/mv /tmp/sv | wc -l)
    echo "CHECK $m modversions: $(wc -l </tmp/mv) imports, ${crcbad} CRC mismatches, ${crcmiss} not in Module.symvers: $([ "${crcbad}" = 0 ] && [ "${crcmiss}" = 0 ] && [ -s /tmp/mv ] && echo PASS || echo FAIL)"
    [ "${crcbad}" = 0 ] && [ "${crcmiss}" = 0 ] && [ -s /tmp/mv ] || rc=1
    echo "RESULT $m $ver BUILT vermagic='${vm}' undefined=$(wc -l </out/$m/undefined-symbols.txt) not-in-Module.symvers='${missing}' warnings=${warns}"
    case "$vm" in "${KREL} "*) echo "CHECK $m vermagic release == ${KREL}: PASS" ;; *) echo "CHECK $m vermagic release == ${KREL}: FAIL (${vm})"; rc=1 ;; esac
    if [ -n "${refmagic}" ]; then
      [ "${vm}" = "${refmagic}" ] && echo "CHECK $m vermagic == image deb module vermagic: PASS" || { echo "CHECK $m vermagic == image deb module vermagic: FAIL (${refmagic})"; rc=1; }
    fi
    msize=$(tm_size "$kof")
    if [ -n "${refsize}" ]; then [ "${msize}" = "${refsize}" ] && echo "CHECK $m struct module size ${msize} == in-tree module: PASS" || { echo "CHECK $m struct module size ${msize} != in-tree ${refsize}: FAIL"; rc=1; }; fi
    [ -z "${missing}" ] && echo "CHECK $m undefined symbols all exported: PASS" || { echo "CHECK $m undefined symbols all exported: FAIL ${missing}"; rc=1; }
    grep -hiE 'warning:|WARNING:' /out/$m/make.log /out/$m/dkms-build.log 2>/dev/null | head -n 10 | sed "s/^/WARN $m /"
  else
    echo "RESULT $m $ver BUILD-FAILED"; grep -E 'error|Error' /out/$m/dkms-build.log | head -n 20 | sed "s/^/ERR $m /"
    # dkms puts the real compiler output in make.log
    cp -a "$(find /var/lib/dkms/$m/$ver -name make.log | head -n 1)" /out/$m/make.log 2>/dev/null || true
    grep -E 'error:|undefined' /out/$m/make.log 2>/dev/null | head -n 20 | sed "s/^/ERR $m /"
    rc=1
  fi
done
# rootless podman already maps container root to the invoking user; only a root docker needs the chown
[ "${DO_CHOWN:-0}" = 1 ] && chown -R HOSTUID /out
exit $rc
IEOF
sed -i "s/HOSTUID/$(id -u):$(id -g)/" "${OUT}/inner.sh"
CHOWN_ENV=(); [ "${ENGINE}" = docker ] && CHOWN_ENV=(-e DO_CHOWN=1)
"${ENGINE}" run --rm "${CHOWN_ENV[@]}" -v "${DEBS}":/debs:ro -v "${ASSETS}":/assets:ro -v "${OUT}":/out "${IMAGE}" bash /out/inner.sh "${KREL}" "$(basename "${HDEB}")" "$(basename "${IDEB}")" ${MODS} 2>&1 | tee "${OUT}/dkms-check.log"
rc=${PIPESTATUS[0]}
grep -E '^(RESULT|CHECK|INNER-FAIL)' "${OUT}/dkms-check.log" | sed 's/^/SUMMARY /' >"${OUT}/SUMMARY.txt"
if [ "${rc}" = 0 ] && grep -q '^RESULT .* BUILT' "${OUT}/dkms-check.log" && ! grep -q 'BUILD-FAILED\|: FAIL' "${OUT}/dkms-check.log"; then
  echo "DKMS-VERDICT PASS (${KREL}: ${MODS})"; exit 0
fi
echo "DKMS-VERDICT FAIL (${KREL}: ${MODS})"; exit 1
