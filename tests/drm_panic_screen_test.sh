#!/bin/bash
# build.sh must request the "user" drm_panic screen before olddefconfig and
# refuse a final config that resolved to anything else.
# Run:  bash tests/drm_panic_screen_test.sh
set -u -o pipefail
B="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/build.sh"
fail=0
bad() { echo "FAIL $*"; fail=1; }
set_line=$(grep -n '^./scripts/config --set-str DRM_PANIC_SCREEN user$' "$B" | cut -d: -f1)
old_line=$(grep -n '^make olddefconfig$' "$B" | cut -d: -f1)
[ -n "${set_line}" ] && [ -n "${old_line}" ] && [ "${set_line}" -lt "${old_line}" ] || bad "screen is not set before olddefconfig"

gate=$(sed -n "/^if grep -qx 'CONFIG_DRM_PANIC=y'/,/^fi$/p" "$B")
[ -n "${gate}" ] || bad "final config gate is missing"
work=$(mktemp -d); trap 'rm -rf "${work}"' EXIT
run() { printf '%s\n' "$@" >"${work}/.config"; (cd "${work}" && config_fail=0 && eval "${gate}" 2>/dev/null; echo "${config_fail}"); }
[ "$(run 'CONFIG_DRM_PANIC=y' 'CONFIG_DRM_PANIC_SCREEN="user"')" = 0 ] || bad "user screen rejected"
[ "$(run 'CONFIG_DRM_PANIC=y' 'CONFIG_DRM_PANIC_SCREEN="qr_code"')" = 1 ] || bad "qr_code screen accepted"
[ "$(run '# CONFIG_DRM_PANIC is not set')" = 0 ] || bad "config without drm_panic rejected"
[ "${fail}" = 0 ] && echo "ok   drm_panic screen"
exit "${fail}"
