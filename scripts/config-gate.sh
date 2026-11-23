#!/usr/bin/env bash
#
# config-gate.sh - fail a kernel build when its final .config drifts from the
# shipping reference config beyond the reviewed, allowed deltas.
#
# Usage:
#   scripts/config-gate.sh <new .config> <reference config> [allowed-deltas file]
#
# This exists because 7.2.9-1 shipped with CONFIG_SENSORS_APPLESMC=m by mistake
# (the in-kernel driver fights the t2smc DKMS module) and nothing in the build
# noticed.  The gate normalises both configs and refuses to proceed if any
# symbol differs from the newest known-good shipping config, unless the symbol
# is explicitly allowed in the allowed-deltas file.
#
# Normalization:
#   * "CONFIG_X=value"          -> CONFIG_X=value
#   * "# CONFIG_X is not set"   -> CONFIG_X=n
#   * blank lines, "# ..." comments and any other text are ignored
#   * build-host toolchain symbols are ignored: CONFIG_CC_*, GCC_*, LD_*,
#     AS_*, RUSTC_*, CLANG_*, PAHOLE_*, BINDGEN_*.  They depend on the machine
#     that ran the build and never describe kernel functionality.
#
# Every difference is printed to stdout as:
#   SYMBOL: ref=<value> new=<value>
# where <value> is the literal string "absent" when the symbol is missing on
# that side.
#
# The allowed-deltas file holds one extended regular expression per line,
# matched (unanchored) against the CONFIG_ symbol name.  Lines starting with
# "#" and blank lines are ignored.
#
# Exit status:
#   0  identical, or every difference is covered by the allowed-deltas file
#   1  at least one unexpected difference
#   2  usage error (bad arguments, missing/unreadable input files)
#
set -u -o pipefail

prog=${0##*/}

usage() {
  printf 'usage: %s <new .config> <reference config> [allowed-deltas file]\n' "${prog}" >&2
}

die_usage() {
  printf '%s: error: %s\n' "${prog}" "$1" >&2
  usage
  exit 2
}

if [[ $# -lt 2 || $# -gt 3 ]]; then
  usage
  exit 2
fi

new_config=$1
ref_config=$2
allowed_file=${3:-}

[[ -f "${new_config}" ]] || die_usage "new config not found: ${new_config}"
[[ -f "${ref_config}" ]] || die_usage "reference config not found: ${ref_config}"
if [[ -n "${allowed_file}" && ! -f "${allowed_file}" ]]; then
  die_usage "allowed-deltas file not found: ${allowed_file}"
fi

# Emit the normalized form of a kernel config as "SYMBOL<TAB>value" lines,
# sorted, with comments, blank lines and toolchain symbols removed.
normalize() {
  local file=$1 line sym val
  local re_set='^(CONFIG_[A-Za-z0-9_]+)=(.*)$'
  local re_unset='^# (CONFIG_[A-Za-z0-9_]+) is not set$'

  while IFS= read -r line || [[ -n "${line}" ]]; do
    line=${line%$'\r'}
    if [[ "${line}" =~ ${re_set} ]]; then
      sym=${BASH_REMATCH[1]}
      val=${BASH_REMATCH[2]}
    elif [[ "${line}" =~ ${re_unset} ]]; then
      sym=${BASH_REMATCH[1]}
      val=n
    else
      continue
    fi
    case "${sym#CONFIG_}" in
      CC_*|GCC_*|LD_*|AS_*|RUSTC_*|CLANG_*|PAHOLE_*|BINDGEN_*) continue ;;
    esac
    printf '%s\t%s\n' "${sym}" "${val}"
  done <"${file}" | LC_ALL=C sort
}

tmpdir=$(mktemp -d) || {
  printf '%s: error: cannot create temporary directory\n' "${prog}" >&2
  exit 1
}
trap 'rm -rf "${tmpdir}"' EXIT

normalize "${ref_config}" >"${tmpdir}/ref"
normalize "${new_config}" >"${tmpdir}/new"

# Union of symbols, one "SYMBOL<TAB>refval<TAB>newval" per difference.
LC_ALL=C awk -F'\t' '
  FNR == NR { ref[$1] = $2; next }
  { new[$1] = $2 }
  END {
    for (s in ref) {
      if (!(s in new))           { print s "\t" ref[s] "\tabsent" }
      else if (ref[s] != new[s]) { print s "\t" ref[s] "\t" new[s] }
    }
    for (s in new) {
      if (!(s in ref)) { print s "\tabsent" "\t" new[s] }
    }
  }
' "${tmpdir}/ref" "${tmpdir}/new" | LC_ALL=C sort >"${tmpdir}/diff"

n_ref=$(wc -l <"${tmpdir}/ref" | tr -d '[:space:]')
n_diff=$(wc -l <"${tmpdir}/diff" | tr -d '[:space:]')

# Collect the allowed regexes up front (skip comments and blank lines).
allow_re=()
re_comment='^[[:space:]]*(#|$)'
if [[ -n "${allowed_file}" ]]; then
  while IFS= read -r aline || [[ -n "${aline}" ]]; do
    aline=${aline%$'\r'}
    if [[ "${aline}" =~ ${re_comment} ]]; then
      continue
    fi
    allow_re+=("${aline}")
  done <"${allowed_file}"
fi

unexpected=0
allowed=0
while IFS=$'\t' read -r sym rval nval; do
  printf '%s: ref=%s new=%s\n' "${sym}" "${rval}" "${nval}"
  matched=0
  if [[ ${#allow_re[@]} -gt 0 ]]; then
    for re in "${allow_re[@]}"; do
      if [[ "${sym}" =~ ${re} ]]; then
        matched=1
        break
      fi
    done
  fi
  if [[ ${matched} -eq 1 ]]; then
    allowed=$((allowed + 1))
  else
    unexpected=$((unexpected + 1))
  fi
done <"${tmpdir}/diff"

if [[ ${n_diff} -eq 0 ]]; then
  printf '%s: OK: %s matches %s (%s config symbols compared)\n' \
    "${prog}" "${new_config}" "${ref_config}" "${n_ref}" >&2
  exit 0
fi

if [[ ${unexpected} -eq 0 ]]; then
  printf '%s: OK: %s difference(s) from %s, all allowed by %s\n' \
    "${prog}" "${n_diff}" "${ref_config}" "${allowed_file}" >&2
  exit 0
fi

printf '%s: FAIL: %s unexpected difference(s) from %s (%s allowed)\n' \
  "${prog}" "${unexpected}" "${ref_config}" "${allowed}" >&2
printf '%s: add a reviewed regex to %s, or refresh the reference config\n' \
  "${prog}" "${allowed_file:-an allowed-deltas file}" >&2
exit 1
