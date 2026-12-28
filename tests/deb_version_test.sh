#!/bin/bash
# DEB_VERSION in build.sh: accepted only as <kernel release>+rN and used for the
# deb version and PROVENANCE; unset keeps the legacy <version>-PKGREL form.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
B="${REPO_ROOT}/build.sh"
pass=0; fail=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 (want $2, got $3)"; fi; }
# Run the validation block from build.sh against sample values.
block=$(awk "/^if \\[ -n \"\\\$\\{DEB_VERSION\\}\" \\]; then/{f=1} f{print} f&&/^fi\$/{exit}" "$B")
check "validation block found" "yes" "$([ -n "$block" ] && echo yes || echo no)"
try() {
  ( KERNEL_RELEASE=$1 DEB_VERSION=$2; make() { echo 7.4.0; }; get_next_version() { echo 1; }
    eval "$block" >/dev/null 2>&1 && echo "$PKG_VERSION" ) 2>/dev/null || echo REJECT
}
check "+r1 accepted" "7.4.0-t2-ncz+r1" "$(try 7.4.0-t2-ncz 7.4.0-t2-ncz+r1)"
check "+r12 accepted" "7.4.0-t2-ncz+r12" "$(try 7.4.0-t2-ncz 7.4.0-t2-ncz+r12)"
check "legacy form refused as DEB_VERSION" "REJECT" "$(try 7.4.0-t2-ncz 7.4.0-1)"
check "+r0 refused" "REJECT" "$(try 7.4.0-t2-ncz 7.4.0-t2-ncz+r0)"
check "other release refused" "REJECT" "$(try 7.4.0-t2-ncz 7.4.1-t2-ncz+r1)"
check "dots are literal" "REJECT" "$(try 7.4.0-t2-ncz 7x4x0-t2-ncz+r1)"
check "unset keeps legacy form" "7.4.0-1" "$(try 7.4.0-t2-ncz "")"
check "deb-pkg uses PKG_VERSION" "1" "$(grep -c "KDEB_PKGVERSION=\"\${PKG_VERSION}\"" "$B")"
check "PROVENANCE records package_version" "1" "$(grep -c "echo \"package_version=\${PKG_VERSION}\"" "$B")"
echo "deb_version_test: ${pass} passed, ${fail} failed"
[ "$fail" = 0 ]
