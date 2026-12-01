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

# --- forbid_hint: the -r list suggested in place of a mount holding F ---
# It must not name a dir that is already read-write (the workdir, say): an -r
# of that is refused, so the suggestion could not be followed as printed.
# shellcheck disable=SC2034  # read by forbid_hint
function fh() {   # fh WANT_LINE "RW..." "FORBID..." MOUNT
    read -ra RW_DIRS <<<"$2"; read -ra FORBID <<<"$3"
    [[ "$(forbid_hint "$4" 2>&1)" == "$1" ]]
}
t 0 fh "  instead of $R, mount:  -r $R/derivatives" "$R/sub-01" "$R/sourcedata" "$R"
t 0 fh "  instead of $R, mount:  -r $R/derivatives $R/sub-01" "" "$R/sourcedata" "$R"

# --- detect_ants: the ANTs bin dir to mount ("" = none) ---
mkdir -p "$D/ants/bin" "$D/noants"
printf '#!/bin/sh\n' > "$D/ants/bin/antsRegistration"
chmod +x "$D/ants/bin/antsRegistration"
ln -s "$D/ants/bin" "$D/antslink"
function da() {   # da WANT ANTSPATH [PATH [SYSTEM_PATH [HOME]]]
    local want="$1"
    ANTS_DIR=""
    ANTSPATH="$2" PATH="${3:-$PATH}" SYSTEM_PATH="${4:-$SYSTEM_PATH}" HOME="${5:-$HOME}" detect_ants
    [[ "$ANTS_DIR" == "$want" ]]
}
t 0 da "$D/ants/bin" "$D/ants/bin/"
t 0 da "$D/ants/bin" "$D/antslink"                                  # resolved
t 0 da "$D/ants/bin" "" "$D/ants/bin:/usr/bin:/bin"                 # from PATH
t 0 da "$D/ants/bin" "$D/missing/bin" "$D/ants/bin:/usr/bin:/bin"   # stale ANTSPATH
t 0 da "" "" "/usr/bin:/bin"                                        # not found
B="/usr/bin:/bin"   # a PATH without antsRegistration, so rejections stay empty
t 0 da "" "$D/noants" "$B"                                          # no antsRegistration
t 0 da "" "$D/ants/bin" "$B" "/usr/bin:$D/ants/bin"                 # a system dir
t 0 da "" "$D/ants/bin" "$B" "" "$D/ants/bin/home"                  # holds $HOME
t 0 da "" "$D/ants/bin" "$B" "" "$D/ants/bin"                       # is $HOME
t 0 da "" "" "$D/ants/bin:$B" "" "$D/ants/bin/home"                 # PATH fallback guarded too
t 0 da "$D/ants/bin" "$D/ants/bin" "$B" "" "$D/ants"                # inside $HOME is fine (~/bin/ants-*)

# --- validate: one path asked for read-write (-w/-d) and read-only (-r) ---
# add_mount keeps the first registration (rw), so such a launch would silently
# leave the "protected" dir writable. Paths arrive resolved (parse_args).
: > "$D/global.json"
# shellcheck disable=SC2034  # read by validate
function vm() {   # vm "RW..." "RO..."
    read -ra RW_DIRS <<<"$1"; read -ra RO_DIRS <<<"$2"
    FORBID=(); CONDA_ENV=""; WORKDIR="${RW_DIRS[0]}"
    CONFIG_DIR="$D"; GLOBAL_JSON="$D/global.json"; STORE="$D/store"
    validate
}
t 1 vm "$R" "$R"                                  # same dir both ways: refused
t 1 vm "$R/sub-01 $R/derivatives" "$R/derivatives" # one overlap among several
t 0 vm "$R" "$R/sub-01"                           # ro nested in rw: the intended pattern
t 0 vm "$R/sub-01" "$R"                           # rw nested in ro: deeper wins
t 0 vm "$R/sub-01" "$R/derivatives"               # disjoint

# --- build_env: where the ANTs dir lands on the cage PATH ---
# shellcheck disable=SC2034  # read by build_env
function be() {   # be WANT_PATH ANTS_DIR MOUNT_MODE("" = not mounted)
    local want="$1" e got=""
    ANTS_DIR="$2"; FSL_DIR=""; CONDA_BASE=""; SCRATCH_ROOT=""; SYSTEM_PATH="/usr/bin:/bin"
    ENV_ARGS=(); M_SRC=(); M_DST=(); M_MODE=(); M_KIND=()
    [[ -n "$3" ]] && { M_SRC=("$2"); M_DST=("$2"); M_MODE=("$3"); M_KIND=(other); }
    PATH="/usr/bin:/bin" build_env
    for e in "${ENV_ARGS[@]}"; do [[ "$e" == PATH=* ]] && got="${e#PATH=}"; done
    [[ "$got" == "$want" ]]
}
t 0 be "/usr/bin:/bin:$D/ants/bin" "$D/ants/bin" ro  # after the system dirs: cannot shadow python3, cmake, ...
t 0 be "/usr/bin:/bin" "$D/ants/bin" rw              # writable (e.g. also -d): kept off PATH
t 0 be "/usr/bin:/bin" "" ""                         # no ANTs

# --- cage_context: what the agent is told about the image ---
# The library/Python lines describe claude-cage.Dockerfile, so they hold only
# for an image built from it (label matches), not for any :latest.
# shellcheck disable=SC2034  # read by cage_context
function cc() {   # cc 0=has|1=lacks TEXT IMAGE IMAGE_CURRENT [CONDA_ENV]
    M_SRC=(); M_DST=(); M_MODE=(); M_KIND=(); GPU_ARGS=(); FORBID=()
    FSL_DIR=""; ANTS_DIR=""; MANIFEST_MODE=off; WORKDIR="$R"
    CONFIG_DIR="$D"; HOME_STORE="$D/store"; SCRATCH_ROOT="$D/scratch"
    IMAGE="$3"; IMAGE_CURRENT="$4"; CONDA_ENV="${5:-}"
    local out
    out="$(cage_context)"
    if [[ "$1" == 0 ]]; then grep -qF -- "$2" <<<"$out"; else ! grep -qF -- "$2" <<<"$out"; fi
}
L="claude-code-dev:latest"
t 0 cc 0 "ITK 5.4" "$L" true                                 # built from this Dockerfile
t 0 cc 0 "teem-unu" "$L" true                                # Debian prefixes Teem's tools
t 0 cc 1 "teem-unu" "$L" false
t 0 cc 0 "link -lteem" "$L" true                             # Ubuntu's TeemConfig.cmake names a missing .so
t 0 cc 1 "(find_package(Teem))" "$L" true                    # ...so the agent is not pointed at it
t 0 cc 0 "pdftotext" "$L" true                               # poppler-utils
t 0 cc 0 "PDFExporter.latex_command" "$L" true               # no xelatex: nbconvert --to pdf via lualatex
t 0 cc 1 "PDFExporter.latex_command" "$L" false
t 0 cc 1 "ITK 5.4" "$L" false                                # stale :latest: not claimed
t 0 cc 0 "older claude-cage.Dockerfile" "$L" false           # ...and told to check
t 0 cc 1 "ITK 5.4" "claude-code-dev:pre-itk-20261116" false  # other tags: not claimed
t 0 cc 1 "pip install --user is blocked" "$L" false          # verified on the current image only
t 0 cc 0 "CMAKE_IGNORE_PREFIX_PATH" "$L" true analysis_14    # -e: CMake searches the env too
t 0 cc 1 "CMAKE_IGNORE_PREFIX_PATH" "$L" true                # no -e: no hint

command -v trash-put >/dev/null && trash-put -- "$D"

if (( fails )); then
    echo "$fails test(s) failed"
    exit 1
fi
echo "all tests passed"
