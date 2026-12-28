#!/bin/bash
# ncz-netlog takes its receiver from the config file and stops without one.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAIL: $1 (want $2, got $3)"; fail=1; fi; }
run() { env NETLOG_HOST=192.0.2.99 NETLOG_CONF="$1" timeout 3 bash "$here/ncz-netlog" >/dev/null 2>"$tmp/err"; echo $?; }

# A host in the environment does not count: only the file sets the receiver.
check "no config file: exit 78" 78 "$(run "$tmp/none")"
check "no config file: says what to set" 1 "$(grep -c "NETLOG_HOST is not set" "$tmp/err")"
echo 'NETLOG_PORT=6667' >"$tmp/porthost"
check "config without a host: exit 78" 78 "$(run "$tmp/porthost")"
# Port 1 on loopback refuses at once; the script must keep retrying (timeout = 124).
printf 'NETLOG_HOST=127.0.0.1\nNETLOG_PORT=1\n' >"$tmp/good"
check "configured host: keeps trying" 124 "$(run "$tmp/good")"
check "the unit does not restart on exit 78" 1 "$(grep -c '^RestartPreventExitStatus=78$' "$here/ncz-netlog.service")"
exit "$fail"
