# shellcheck shell=bash
# Android binder (Waydroid) support, sourced by build.sh.
# Up to 7.3 binder is the C driver (ANDROID_BINDER_IPC + ANDROID_BINDERFS).
# 7.4 removed it and ships only the Rust driver (ANDROID_BINDER_IPC_RUST,
# binderfs built in), which needs CONFIG_RUST and rustc/rust-src/bindgen.

# t2_binder_symbol <kernel-source-dir>: print the binder symbol this tree has.
t2_binder_symbol() {
  local k="$1/drivers/android/Kconfig"
  if grep -qx 'config ANDROID_BINDER_IPC' "$k"; then
    echo ANDROID_BINDER_IPC
  elif grep -qx 'config ANDROID_BINDER_IPC_RUST' "$k"; then
    # The Rust driver has no binderfs symbol: binderfs must be part of it.
    if ! grep -q 'rust_binderfs\.o' "$1/drivers/android/binder/Makefile" 2>/dev/null; then
      echo "ERROR: the Rust binder driver in $1 does not build binderfs" >&2
      return 1
    fi
    echo ANDROID_BINDER_IPC_RUST
  else
    echo "ERROR: no binder driver in $k" >&2
    return 1
  fi
}

# t2_binder_check <final .config> <binder symbol>: fail unless binder is built
# in and the other options Waydroid cannot run without survived olddefconfig.
t2_binder_check() {
  local cfg="$1" sym="$2" rc=0 line
  local want=("CONFIG_${sym}=y"
    'CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"'
    'CONFIG_MEMFD_CREATE=y' 'CONFIG_PSI=y')
  if [ "${sym}" = ANDROID_BINDER_IPC ]; then
    want+=('CONFIG_ANDROID_BINDERFS=y')
  fi
  for line in "${want[@]}"; do
    grep -qxF "${line}" "${cfg}" || {
      echo "ERROR: final .config lacks ${line} (needed for Waydroid)" >&2
      rc=1
    }
  done
  return "${rc}"
}
