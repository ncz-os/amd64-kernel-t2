#!/usr/bin/env bash
#
# anfe-wunner-config-gate.sh -- TEST-ONLY configuration gate for the
# T2_ANFE_WUNNER_TEST route.
#
# The shipping reference was built with the old trixie toolchain (gcc 14,
# binutils 2.44, pahole 1.30); the TEST route uses the pinned Forky snapshot
# (gcc 16, binutils 2.47, pahole 1.32).  make olddefconfig therefore rewrites
# the compiler metadata, so a literal byte comparison can never pass and must
# never be faked.  This gate instead normalizes and proves:
#
#   1. the built config is identical to the TEST reference after normalization
#      (set, "# CONFIG_X is not set" and absent all collapse to a value, with
#      absent == n), so any set/unset/absent-form change or extra symbol fails;
#   2. the built config differs from the OLD shipping reference by EXACTLY the
#      enumerated 8-symbol allow-list below -- not a broad CC_/GCC_/... prefix,
#      which would silently admit any new toolchain delta.  Any other changed
#      symbol, an extra CC_HAS_*, or an unset/absent-form change fails;
#   3. the TEST reference itself differs from the old shipping reference by
#      exactly the same 8 symbols (the fixture is what it claims to be).
#
# The normal reference/shipping gate and its empty allowed-deltas are untouched.
#
# Usage:
#   anfe-wunner-config-gate.sh <built.config> <test-reference.config> <old-shipping-reference.config>
#
# Exit: 0 pass, 1 fail, 2 usage/missing file.

set -u -o pipefail

if [[ $# -ne 3 ]]; then
  echo "usage: ${0##*/} <built.config> <test-reference.config> <old-shipping-reference.config>" >&2
  exit 2
fi

built=$1
testref=$2
oldref=$3

for f in "$built" "$testref" "$oldref"; do
  [[ -f "$f" ]] || { echo "anfe-wunner-config-gate: missing $f" >&2; exit 2; }
done

work=$(mktemp -d) || { echo "anfe-wunner-config-gate: cannot create temp dir" >&2; exit 2; }
trap 'rm -rf "$work"' EXIT

# The complete, explicit allow-list of old(trixie) -> Forky differences.  This
# is intentionally a fixed list, never a prefix pattern.
expected=$(cat <<'EOF'
CONFIG_AS_VERSION
CONFIG_CC_HAS_COUNTED_BY
CONFIG_CC_HAS_COUNTED_BY_PTR
CONFIG_CC_HAS_MULTIDIMENSIONAL_NONSTRING
CONFIG_CC_VERSION_TEXT
CONFIG_GCC_VERSION
CONFIG_LD_VERSION
CONFIG_PAHOLE_VERSION
EOF
)

# Normalize a .config to "SYMBOL<TAB>value"; unset lines become "n".
normalize() {
  sed -n \
    -e 's/^\(CONFIG_[A-Za-z0-9_]*\)=\(.*\)$/\1\t\2/p' \
    -e 's/^# \(CONFIG_[A-Za-z0-9_]*\) is not set$/\1\tn/p' \
    "$1" | LC_ALL=C sort
}

# Fill in every symbol of the union with its value, treating absent as "n".
fill_absent() { # <normalized-file> <union-file>
  awk -F'\t' 'NR==FNR{v[$1]=$2;next}{print $1 "\t" ($1 in v ? v[$1] : "n")}' "$1" "$2"
}

changed_syms() { # <fullA> <fullB>
  diff "$1" "$2" | sed -n 's/^[<>] //p' | cut -f1 | LC_ALL=C sort -u
}

normalize "$built"  >"$work/built.norm"
normalize "$testref" >"$work/test.norm"
normalize "$oldref"  >"$work/old.norm"
cat "$work/built.norm" "$work/test.norm" "$work/old.norm" | cut -f1 | LC_ALL=C sort -u >"$work/union"
fill_absent "$work/built.norm" "$work/union" >"$work/built.full"
fill_absent "$work/test.norm"  "$work/union" >"$work/test.full"
fill_absent "$work/old.norm"   "$work/union" >"$work/old.full"

fail=0
# 1) built == TEST reference after normalization.
if ! diff -q "$work/test.full" "$work/built.full" >/dev/null; then
  echo "anfe-wunner-config-gate: FAIL: built config != TEST reference after set/unset/absent normalization" >&2
  diff "$work/test.full" "$work/built.full" | grep -E '^[<>]' | head -40 >&2
  fail=1
fi

# 2) built vs OLD shipping reference must be exactly the allow-list.
built_delta=$(changed_syms "$work/old.full" "$work/built.full")
if [[ "$built_delta" != "$expected" ]]; then
  echo "anfe-wunner-config-gate: FAIL: built-vs-old delta is not exactly the enumerated 8 symbols" >&2
  echo "--- expected ---" >&2; printf '%s\n' "$expected" >&2
  echo "--- actual ---" >&2; printf '%s\n' "$built_delta" >&2
  fail=1
fi

# 3) TEST reference vs OLD shipping reference must be exactly the allow-list.
ref_delta=$(changed_syms "$work/old.full" "$work/test.full")
if [[ "$ref_delta" != "$expected" ]]; then
  echo "anfe-wunner-config-gate: FAIL: TEST reference != old shipping reference by the enumerated 8 symbols" >&2
  echo "--- expected ---" >&2; printf '%s\n' "$expected" >&2
  echo "--- actual ---" >&2; printf '%s\n' "$ref_delta" >&2
  fail=1
fi

[[ "$fail" -eq 0 ]] || exit 1

echo "anfe-wunner-config-gate: OK: operator Kconfigs unchanged; delta vs old shipping reference is exactly the enumerated 8 toolchain symbols"
echo "anfe-wunner-config-gate: built-vs-old delta (8 symbols):"
printf '%s\n' "$built_delta" | sed 's/^/  /'
echo "anfe-wunner-config-gate: NOTE: the 3 CONFIG_CC_HAS_* entries are compiler-capability Kconfig toggles (gcc 16 enables code paths/annotations that gcc 14 omits); this is a toolchain difference, not a claim of identical generated code, binary or runtime."
echo "anfe-wunner-config-gate: built config sha256: $(sha256sum "$built" | cut -d' ' -f1)"
echo "anfe-wunner-config-gate: test reference sha256: $(sha256sum "$testref" | cut -d' ' -f1)"
exit 0
