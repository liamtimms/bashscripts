#!/usr/bin/env bash
# Table-driven tests for claude-cage's path-containment and --forbid checks.
# Sources claude-cage (which then defines its functions and launches nothing).
# Usage: bash tests/claude-cage-paths.sh
set -uo pipefail

CAGE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/claude-cage"
# shellcheck source=/dev/null
source "$CAGE"
set +e

fails=0
# t EXPECTED_RC CMD ARGS... : run CMD in a subshell (die exits it), compare rc.
function t() {
    local want="$1" got
    shift
    ( "$@" ) >/dev/null 2>&1
    got=$?
    (( got != 0 )) && got=1
    if [[ "$got" != "$want" ]]; then
        printf 'FAIL want=%s got=%s: %s\n' "$want" "$got" "$(printf '%q ' "$@")"
        fails=$((fails + 1))
    fi
}

# --- path_within: $1 is $2 or lies below it ---
t 0 path_within /a/b /
t 0 path_within / /
t 0 path_within /a/b /a
t 0 path_within /a /a
t 1 path_within /a/bc /a/b
t 1 path_within /a /a/b
t 1 path_within / /a
t 0 path_within /a/b/ /a/b
t 0 path_within /a/b /a/b/
t 1 path_within "" /a
t 1 path_within /a ""
t 1 path_within rel /a
t 0 path_within '/a/[x]/b' '/a/[x]'
t 1 path_within /a/x/b '/a/[x]'

# --- holds by device:inode (spellings path_within cannot match) ---
D="$(mktemp -d "${TMPDIR:-/tmp}/claude-cage-test.XXXXXX")"
mkdir -p "$D/root/sourcedata/s1" "$D/root/sub-01" "$D/root/derivatives" "$D/other"
ln -s "$D/root" "$D/link"
t 0 holds "$D/link" "$D/root/sourcedata"          # symlink spelling of the holder
t 0 holds "$D/root/sub-01/../sourcedata" "$D/root/sourcedata/s1"   # .. spelling
t 1 holds "$D/root/sub-01" "$D/root/sourcedata"
t 1 holds "$D/other" "$D/root/sourcedata"
t 0 holds "$D/root" "$D/root/tmp_missing"         # missing leaf: nearest ancestor
t 1 holds "$D/root/sub-01" "$D/root/tmp_missing"

# --- apply_forbids: 1 = launch refused ---
R="$D/root"
# shellcheck disable=SC2034  # read by apply_forbids
function af() {   # af "RO..." "RW..." "FORBID..."
    read -ra RO_DIRS <<<"$1"; read -ra RW_DIRS <<<"$2"; read -ra FORBID <<<"$3"
    apply_forbids
}
t 1 af "/" "" "$R/sourcedata"                     # the hole the code review found
t 1 af "$R" "" "$R/sourcedata"                    # ro mount holds F
t 1 af "" "$R" "$R/sourcedata"                    # rw mount holds F
t 1 af "$R/sourcedata" "" "$R/sourcedata"         # mount is F
t 1 af "$R/sourcedata/s1" "" "$R/sourcedata"      # mount inside F
t 1 af "$D/link" "" "$R/sourcedata"               # unresolved symlink holder
t 0 af "$R/sub-01 $R/derivatives" "" "$R/sourcedata"
t 0 af "$R/sub-01" "$R/derivatives" "$R/sourcedata $R/tmp_missing"
t 1 af "$R" "" "$R/tmp_missing"                   # F need not exist to be refused
t 1 af "$R/sub-01" "" "/"                         # forbidding / refuses everything
t 0 af "$R/sub-01" "" ""                          # no forbids

# --- check_forbidden_sources: the script's own binds, by host source ---
# shellcheck disable=SC2034  # read by check_forbidden_sources
function cs() {   # cs "SRC..." "KIND..." "FORBID..."
    read -ra M_SRC <<<"$1"; read -ra M_KIND <<<"$2"; read -ra FORBID <<<"$3"
    M_DST=("${M_SRC[@]}")
    check_forbidden_sources
}
t 1 cs "$R" "other" "$R/sourcedata"               # e.g. FSL/conda under the root
t 1 cs "$R/sourcedata/s1" "scratch" "$R/sourcedata"
t 1 cs "$D/link" "other" "$R/sourcedata"          # symlinked source
t 0 cs "$R" "user" "$R/sourcedata"                # user mounts: apply_forbids' job
t 0 cs "$R/sub-01 $D/other" "home other" "$R/sourcedata"

command -v trash-put >/dev/null && trash-put -- "$D"

if (( fails )); then
    echo "$fails test(s) failed"
    exit 1
fi
echo "all tests passed"
