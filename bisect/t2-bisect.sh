#!/bin/bash
# t2-bisect.sh — one gated, T2-patched kernel per git-bisect step between a
# known-good and a known-bad upstream point, for operator-supervised boots.
#
#   t2-bisect.sh init <good> <bad>   start the bisect (default v7.2 v7.3-rc1)
#   t2-bisect.sh build [<n>]         build the current bisect commit as step n
#   t2-bisect.sh peek <good|bad>     print the midpoint that would follow
#   t2-bisect.sh mark <n> good|bad   record the operator result and advance
#   t2-bisect.sh entry <n>           print the ncz-t2-debug-stage spec line
#
# Run from the directory that holds linux/ (full clone), amd64-kernel-t2/
# and the harness scripts (run-build.sh, static-gate.sh, kvm-gate.sh,
# stage.sh). The bisect runs in its own worktree (bisect-wt), never in
# linux/ itself. Each step is built from branch t2bisect/B<n> with the full
# T2 series; APFS 8001/8002 are skipped because merge-window Makefiles say
# 7.2.0 while the VFS API is already 7.3. The release is
# 7.2.0-rc0-b<n>-t2-trixie: the -rc marker keeps the NCZ rEFInd hook from
# ever treating a step as the default Stable kernel. RECORD.tsv is the
# pass/fail sheet: step, commit, subject, built kernel, verdict, note.
set -euo pipefail
D=$(pwd)
L=$D/linux
W=$D/bisect-wt
REC=$D/bisect-RECORD.tsv
SKIP="8001-Add-APFS-driver.patch 8002-Necessary-modifications-to-build-APFS-with-the-kerne.patch"
BASE_OPTS="modprobe.blacklist=sbs,sbshc systemd.wants=ncz-netlog.service"
die() { echo "t2-bisect: $*" >&2; exit 1; }
[ -d "$L/.git" ] || die "run from the directory that holds linux/"
nextn() { [ -f "$REC" ] && awk -F'\t' 'NR>1{n=$1} END{sub(/^B/,"",n); print n+1}' "$REC" || echo 1; }
case "${1:-}" in
init)
    good=${2:-v7.2}; bad=${3:-v7.3-rc1}
    [ -d "$W" ] && die "$W exists; remove it to restart"
    git -C "$L" worktree add -q --detach "$W" "$bad"
    git -C "$W" bisect start "$bad" "$good" | tail -2
    printf 'step\tcommit\tsubject\tkernel\tverdict\tnote\n' > "$REC"
    ;;
build)
    n=${2:-$(nextn)}
    c=$(git -C "$W" rev-parse HEAD)
    git -C "$L" branch -f "t2bisect/B$n" "$c"
    kver="7.2.0-rc0-b$n-t2-trixie"
    grep -q "^B$n	" "$REC" || printf 'B%s\t%s\t%s\t%s\tpending\t\n' "$n" "${c:0:12}" \
        "$(git -C "$W" log -1 --format=%s "$c" | tr '\t' ' ')" "$kver" >> "$REC"
    SKIP_PATCHES="$SKIP" ./run-build.sh "b$n" "t2bisect/B$n" "$((200 + n))" "-rc0-b$n-t2-trixie" \
        "$L" "$D/amd64-kernel-t2" "$D/out" > "build-b$n.log" 2>&1
    grep -q "rc=0" <(grep '^END' "build-b$n.log") || die "build B$n failed; see build-b$n.log"
    podman run --rm -v "$D/out/b$n":/out:ro -v "$D/dkms-src":/dkms:ro -v "$D/static-gate.sh":/g.sh:ro \
        docker.io/library/debian:trixie bash /g.sh 2>&1 | grep -E '^GATE' > "gate-b$n.txt"
    ./kvm-gate.sh "$D/out/b$n" "kvm-gate-b$n.log" > "kvm-summary-b$n.txt" || true
    ./stage.sh "$D/out/b$n" "gate-b$n.txt" "kvm-summary-b$n.txt"
    echo "B$n built and staged: $kver ($c)"
    ;;
peek)
    # Midpoint git would pick next if the current step were marked good/bad:
    # replay the bisect so far in a --no-checkout bisect (BISECT_HEAD only,
    # no second copy of the tree), then apply the hypothetical verdict.
    v=${2:-}; case "$v" in good|bad) ;; *) die "peek good|bad" ;; esac
    P=$D/bisect-peek
    git -C "$L" worktree remove --force "$P" 2>/dev/null || true
    git -C "$L" worktree add -q --no-checkout --detach "$P" HEAD
    git -C "$P" bisect start --no-checkout \
        "$(git -C "$W" rev-parse refs/bisect/bad)" \
        $(git -C "$W" for-each-ref --format='%(objectname)' 'refs/bisect/good-*') >/dev/null
    for r in $(git -C "$W" for-each-ref --format='%(objectname)' 'refs/bisect/skip-*'); do
        git -C "$P" bisect skip "$r" >/dev/null
    done
    git -C "$P" bisect "$v" "$(git -C "$W" rev-parse HEAD)" | head -2
    git -C "$P" bisect reset >/dev/null 2>&1 || true
    git -C "$L" worktree remove --force "$P"
    ;;
mark)
    n=${2:-}; v=${3:-}
    case "$v" in good|bad) ;; *) die "mark <n> good|bad" ;; esac
    c=$(awk -F'\t' -v s="B$n" '$1==s{print $2}' "$REC"); [ -n "$c" ] || die "no step B$n in $REC"
    [ "$(git -C "$W" rev-parse --short=12 HEAD)" = "$c" ] || die "bisect HEAD is not B$n ($c)"
    awk -F'\t' -v OFS='\t' -v s="B$n" -v v="$v" -v note="${4:-}" '$1==s{$5=v; $6=note} {print}' "$REC" > "$REC.tmp" && mv "$REC.tmp" "$REC"
    git -C "$W" bisect "$v" | head -3
    ;;
entry)
    n=${2:-}; c=$(awk -F'\t' -v s="B$n" '$1==s{print $2}' "$REC")
    printf 'DEBUG B%s  -  bisect step %s\t7.2.0-rc0-b%s-t2-trixie\ttty\t%s\n' "$n" "$c" "$n" "$BASE_OPTS"
    ;;
*) die "usage: init [good bad] | build [n] | peek good|bad | mark <n> good|bad [note] | entry <n>" ;;
esac
