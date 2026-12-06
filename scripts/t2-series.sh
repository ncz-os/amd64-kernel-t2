#!/bin/bash
# Patch series resolution for build.sh and the tests (sourced, not run).
#
# Two kinds of line share patches/:
#   flat          patches/*.patch (top level only), applied in C-locale name
#                 order. This is the 7.3.x line and is unchanged from r295.
#   <major.minor> patches/<major.minor>/series lists the entries in apply
#                 order, as paths relative to patches/. A bare name reuses the
#                 shared top-level file; <major.minor>/<name> is a port.
#
# The line follows the kernel being built: t2_series_for_kernel picks
# <major.minor> when patches/<major.minor>/series exists, else flat.
# T2_SERIES=<name> in build.sh overrides that choice.

# t2_series_for_kernel <patches-dir> <kernelversion>  -> prints the line name
t2_series_for_kernel() {
  local dir=$1 kv=$2 mm
  mm=$(printf '%s\n' "${kv}" | sed -n 's/^\([0-9]\{1,\}\.[0-9]\{1,\}\).*/\1/p')
  if [ -n "${mm}" ] && [ -f "${dir}/${mm}/series" ]; then
    printf '%s\n' "${mm}"
  else
    printf 'flat\n'
  fi
}

# t2_resolve_series <patches-dir> <line>  -> prints one absolute path per line,
# in apply order. Fails (non-zero, message on stderr) on an unknown line, a
# missing entry, an entry outside patches/, or a duplicate entry.
t2_resolve_series() {
  local dir=$1 line=$2 entry n=0 seen=" "
  dir=$(cd "${dir}" && pwd) || return 1
  if [ "${line}" = flat ]; then
    find "${dir}" -maxdepth 1 -type f -name '*.patch' | LC_ALL=C sort
    return 0
  fi
  [ -f "${dir}/${line}/series" ] || {
    echo "ERROR: no patch series ${line} (${dir}/${line}/series missing)" >&2
    return 1
  }
  while IFS= read -r entry || [ -n "${entry}" ]; do
    entry=${entry%%#*}
    entry=$(printf '%s' "${entry}" | tr -d '[:space:]')
    [ -n "${entry}" ] || continue
    case "${entry}" in
      /* | *..*) echo "ERROR: series ${line}: entry ${entry} leaves patches/" >&2; return 1 ;;
    esac
    [ -f "${dir}/${entry}" ] || {
      echo "ERROR: series ${line}: ${entry} does not exist" >&2
      return 1
    }
    case "${seen}" in
      *" ${entry##*/} "*) echo "ERROR: series ${line}: ${entry##*/} listed twice" >&2; return 1 ;;
    esac
    seen="${seen}${entry##*/} "
    printf '%s/%s\n' "${dir}" "${entry}"
    n=$((n + 1))
  done <"${dir}/${line}/series"
  [ "${n}" -gt 0 ] || { echo "ERROR: series ${line} is empty" >&2; return 1; }
}
