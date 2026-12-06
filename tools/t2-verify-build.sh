#!/bin/bash
#
# t2-verify-build.sh <out-dir> <kernel-git> <tag> <work-dir>
#
# Acceptance checks for a build made by tools/t2-rebase-rc.sh (the "out" dir:
# the three debs, PROVENANCE-*, vmlinux, System.map, Module.symvers). Needs
# dpkg-deb, readelf, depmod, python3 on the host (no root, nothing installed).
# Writes <work-dir>/VERIFY.txt, BUILD-IDS.txt and MODULES-FORMAT.txt, prints
# VERIFY-VERDICT PASS|FAIL.
#
#  1 PROVENANCE: kernel_release, source_commit (== the tag), the three debs'
#    versions all say the same release/pkgrel; SHA256SUMS matches the files
#  2 module format: no compressed .ko in the image deb (never hand-xz a .ko)
#  3 vermagic of every shipped .ko == the kernel release
#  4 modversions: every CRC in every module's __versions equals the CRC in
#    the built Module.symvers; headers deb Module.symvers == built one
#  5 depmod -e -E Module.symvers: no unresolved symbol in any shipped module
#  6 build IDs: vmlinux's build ID must be inside the image deb's vmlinuz
#    (the KVM gate boots that very file); BUILD-IDS.txt lists the T2 modules
#  7 patch gates fire on real data: marker strings added by patches are
#    absent from the pristine tag source and present in the built modules
set -u -o pipefail
[ $# -ge 4 ] || { echo "usage: $0 <out-dir> <kernel-git> <tag> <work-dir>" >&2; exit 2; }
OUT=$(readlink -f "$1")
KGIT=$2; TAG=$3; WORK=$4
mkdir -p "${WORK}"; WORK=$(readlink -f "${WORK}")
case "$(findmnt -no FSTYPE -T "${WORK}" 2>/dev/null)" in tmpfs|ramfs) echo "ERROR: ${WORK} is tmpfs"; exit 2 ;; esac
V="${WORK}/VERIFY.txt"; : >"${V}"
fail=0
say()  { echo "$*" | tee -a "${V}"; }
ok()   { say "PASS $*"; }
bad()  { say "FAIL $*"; fail=1; }

P=$(ls "${OUT}"/PROVENANCE-* | head -n 1)
KREL=$(sed -n 's/^kernel_release=//p' "${P}")
KSHA=$(git -C "${KGIT}" rev-parse "refs/tags/${TAG}^{commit}")
IMG=$(ls "${OUT}"/linux-image-*_amd64.deb | grep -v -- -dbg_); HDR=$(ls "${OUT}"/linux-headers-*_amd64.deb); LIBC=$(ls "${OUT}"/linux-libc-dev_*_amd64.deb)
say "# ${KREL} from ${TAG} = ${KSHA}"

# 1
[ "$(sed -n 's/^source_commit=//p' "${P}")" = "${KSHA}" ] && ok "1 PROVENANCE source_commit == ${TAG}" || bad "1 PROVENANCE source_commit != ${KSHA}"
iv=$(dpkg-deb -f "${IMG}" Version); hv=$(dpkg-deb -f "${HDR}" Version)
[ "${iv}" = "${hv}" ] && [ "$(dpkg-deb -f "${IMG}" Package)" = "linux-image-${KREL}" ] && [ "$(dpkg-deb -f "${HDR}" Package)" = "linux-headers-${KREL}" ] \
  && ok "1 image/headers debs are ${KREL} ${iv}" || bad "1 deb names/versions disagree (image ${iv}, headers ${hv})"
(cd "${OUT}" && sha256sum -c SHA256SUMS >/dev/null 2>&1) && ok "1 SHA256SUMS matches the debs" || bad "1 SHA256SUMS does not match"
n_debs=$(ls "${OUT}"/*.deb | wc -l); [ "${n_debs}" = 3 ] && ok "1 exactly 3 debs (no stale packages)" || bad "1 ${n_debs} debs in ${OUT}"

# 2-5
R="${WORK}/img"; rm -rf "${R}"; mkdir -p "${R}"
dpkg-deb -x "${IMG}" "${R}"
M="${R}/lib/modules/${KREL}"
comp=$(find "${M}" -name '*.ko.*' | wc -l); plain=$(find "${M}" -name '*.ko' | wc -l)
printf 'compressed .ko count: %s  plain .ko: %s\n' "${comp}" "${plain}" >"${WORK}/MODULES-FORMAT.txt"
[ "${comp}" = 0 ] && [ "${plain}" -gt 1000 ] && ok "2 ${plain} plain .ko, 0 compressed" || bad "2 module format (${comp} compressed, ${plain} plain)"

python3 -I - "${M}" "${OUT}/Module.symvers" "${KREL}" "${WORK}" >"${WORK}/modcheck.out" 2>&1 <<'PY'
import os, struct, sys
mdir, symvers, krel, work = sys.argv[1:5]
crc = {}
for line in open(symvers, errors="replace"):
    f = line.split("\t")
    if len(f) >= 2: crc[f[1]] = int(f[0], 16)
def sections(b):
    shoff = struct.unpack_from("<Q", b, 0x28)[0]
    shentsize, shnum, shstrndx = struct.unpack_from("<HHH", b, 0x3A)
    sh = [struct.unpack_from("<IIQQQQIIQQ", b, shoff + i * shentsize) for i in range(shnum)]
    stroff = sh[shstrndx][4]
    out = {}
    for s in sh:
        n = b[stroff + s[0]: b.index(b"\0", stroff + s[0])].decode()
        out[n] = (s[4], s[5])
    return out
nmod = nmis = nmiss = nvm = 0
bad_vm = []
for root, _, files in os.walk(mdir):
    for fn in files:
        if not fn.endswith(".ko"): continue
        p = os.path.join(root, fn)
        b = open(p, "rb").read()
        nmod += 1
        sec = sections(b)
        if ".modinfo" in sec:
            off, size = sec[".modinfo"]
            mi = b[off:off + size].split(b"\0")
            vm = [x[9:].decode() for x in mi if x.startswith(b"vermagic=")]
            if not vm or not vm[0].startswith(krel + " "): bad_vm.append((fn, vm))
        if "__versions" in sec:
            off, size = sec["__versions"]
            for i in range(0, size, 64):
                c = struct.unpack_from("<Q", b, off + i)[0] & 0xffffffff
                name = b[off + i + 8: off + i + 64].split(b"\0")[0].decode()
                nvm += 1
                if name not in crc: nmiss += 1; print("  not in Module.symvers:", fn, name)
                elif crc[name] != c: nmis += 1; print("  CRC mismatch:", fn, name, hex(c), hex(crc[name]))
print(("PASS" if not bad_vm else "FAIL"), "3 vermagic starts with %s for all %d modules%s" % (krel, nmod, "" if not bad_vm else " (bad: %r)" % bad_vm[:3]))
print(("PASS" if not (nmis or nmiss) else "FAIL"), "4 modversions: %d entries in %d modules, %d CRC mismatches, %d symbols not in Module.symvers" % (nvm, nmod, nmis, nmiss))
open(os.path.join(work, "MODULES-FORMAT.txt"), "a").write("in-tree modversions checked=%d entries in %d modules, mismatch=%d, missing=%d\n" % (nvm, nmod, nmis, nmiss))
PY
pyrc=$?
tee -a "${V}" <"${WORK}/modcheck.out"
# a crashed checker must fail the run, and checks 3 and 4 must both have reported
{ [ "${pyrc}" = 0 ] && grep -q '^PASS 3 ' "${WORK}/modcheck.out" && grep -q '^PASS 4 modversions' "${WORK}/modcheck.out"; } || bad "3/4 module checker did not complete (exit ${pyrc})"
grep -q '^FAIL' "${V}" && fail=1
H="${WORK}/hdr"; rm -rf "${H}"; mkdir -p "${H}"; dpkg-deb -x "${HDR}" "${H}"
cmp -s "${H}/usr/src/linux-headers-${KREL}/Module.symvers" "${OUT}/Module.symvers" && ok "4 headers deb Module.symvers == built Module.symvers" || bad "4 headers deb Module.symvers differs from the build's"
dep=$(depmod -b "${R}" -e -E "${OUT}/Module.symvers" -n "${KREL}" 2>&1 >/dev/null | grep -c 'needs unknown symbol\|disagrees')
[ "${dep}" = 0 ] && ok "5 depmod -e -E Module.symvers: 0 unresolved symbols" || bad "5 depmod found ${dep} unresolved/mismatched symbols"

# 6
bid() { readelf -n "$1" 2>/dev/null | sed -n 's/.*Build ID: //p' | head -n 1; }
{
  echo "vmlinux $(bid "${OUT}/vmlinux")"
  for m in t2bce_core t2bce_dma t2bce_vhci t2bce_audio t2bce_ave hid-appletb-kbd hid-appletb-bl appletbdrm hid-apple hid-magicmouse apple-gmux apfs brcmfmac btbcm hci_uart i915 amdgpu; do
    f=$(find "${M}" -name "${m}.ko" | head -n 1); [ -n "${f}" ] && echo "${m} $(bid "${f}") ${f#"${R}"}"
  done
} >"${WORK}/BUILD-IDS.txt"
VB=$(bid "${OUT}/vmlinux")
[ -n "${VB}" ] && ok "6 vmlinux build id ${VB}" || bad "6 no vmlinux build id"
# the booted file is the image deb's vmlinuz: it must contain vmlinux's build id
XV="${H}/usr/src/linux-headers-${KREL}/scripts/extract-vmlinux"
if [ -x "${XV}" ] && "${XV}" "${R}/boot/vmlinuz-${KREL}" >"${WORK}/vmlinux.bin" 2>/dev/null; then
  if python3 -I -c 'import sys; d=open(sys.argv[1],"rb").read(); sys.exit(0 if d.count(bytes.fromhex("474e5500"+sys.argv[2]))==1 else 1)' "${WORK}/vmlinux.bin" "${VB}"; then
    ok "6 the image deb's vmlinuz contains vmlinux build id ${VB} (the KVM gate boots exactly this vmlinuz)"
  else bad "6 vmlinuz does not contain the vmlinux build id ${VB}"; fi
  rm -f "${WORK}/vmlinux.bin"
else bad "6 cannot extract vmlinux from vmlinuz"; fi
for m in apfs t2bce_core t2bce_vhci hid-apple hid-magicmouse apple-gmux brcmfmac; do
  [ -n "$(find "${M}" -name "${m}.ko" | head -n 1)" ] && ok "6 ${m}.ko shipped" || bad "6 ${m}.ko missing from the image deb"
done

# 7: patch gates must fire on real data: <patch>|<module glob>|<source path in the tree>|<absent string>|<present string>
say "# 7 patch markers: absent from pristine ${TAG} (in the patch's own source path), present in the built kernel"
while IFS='|' read -r pn glob path absent present; do
  [ -n "${pn}" ] || continue
  present=${present:-${absent}}
  if git -C "${KGIT}" grep -qF -e "${absent}" "${TAG}" -- "${path}" 2>/dev/null; then bad "7 ${pn}: '${absent}' already in pristine ${TAG}:${path} (useless gate)"; continue; fi
  if [ "${glob}" = vmlinux ]; then f="${OUT}/vmlinux"; else f=$(find "${M}" -name "${glob}" | head -n 1); fi
  if [ -n "${f}" ] && grep -qaF -e "${present}" "${f}"; then ok "7 ${pn}: '${present}' absent in ${TAG}:${path}, present in ${f##*/}"; else bad "7 ${pn}: '${present}' not found in ${glob}"; fi
done <<'MARK'
2008|i915.ko|drivers/gpu/drm/i915|Applying DDI A Forced 4 Lanes quirk
2009|apple-gmux.ko|drivers/platform/x86/apple-gmux.c|Switching to IGD
4004|hid-magicmouse.ko|drivers/hid/hid-magicmouse.c|WELLSPRINGT2_J140K|hid:b0003g*v000005ACp0000027A
6002|amdgpu.ko|drivers/gpu/drm/amd|Failed to enable late UCLK DPM
6003|amdgpu.ko|drivers/gpu/drm/amd|CG_TACH_STATUS=0 on Apple T2 panel GPU
7001|i915.ko|drivers/gpu/drm/i915|BIOS fb dimensions invalid
9014|vmlinux|drivers/acpi|_SB_.PCI0.URT2
9503|brcmfmac.ko|drivers/net/wireless/broadcom|MacBookAir9,1
MARK
if [ "${fail}" = 0 ]; then say "VERIFY-VERDICT PASS (${KREL})"; exit 0; fi
say "VERIFY-VERDICT FAIL (${KREL})"; exit 1
