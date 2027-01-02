#!/usr/bin/env bash
# shellcheck shell=bash
#
# Tools let you move their caches with environment variables (CARGO_HOME,
# OLLAMA_MODELS, XDG_DATA_HOME, …). Those are usually set in a shell startup file,
# which a scheduled run never sees. So a run from a terminal writes them down for
# the other runs. Only the variables named in data/fixed-dirs.tsv are read or saved.

# True when a person started this run, so its environment is the one to remember.
# Never under sudo, which starts with the variables stripped.
# ASIMOV_INTERACTIVE=0 or 1 overrides the terminal check, for the tests.
env_is_interactive() {
    [[ -z "${SUDO_USER:-}" ]] || return 1
    if [[ -n "${ASIMOV_INTERACTIVE:-}" ]]; then
        [[ "$ASIMOV_INTERACTIVE" == 1 ]]
        return
    fi
    [[ -t 1 ]]
}

# Print the distinct variable names of data/fixed-dirs.tsv.
env_dir_variables() {
    awk -F'\t' '!/^#/ && $4 != "" {
        n = split($4, vars, " ")
        for (i = 1; i <= n; i++) { sub(/\/.*/, "", vars[i]); if (!seen[vars[i]]++) print vars[i] }
    }' "${ASIMOV_DATA}/fixed-dirs.tsv"
}

# True when $1 is safe to exclude as a whole: an absolute path that is neither the
# home folder, nor anything above it, nor one of the personal folders macOS makes in
# it. XDG_CACHE_HOME="$HOME" must not take the whole home folder out of the backups.
# Compared with -ef, not as text: a symlink, "//" or another letter case can name the
# same folder.
is_safe_env_dir() {
    local dir="$1" above="${ASIMOV_ROOT%/}" name
    [[ "$dir" == /* && "$dir" != *$'\n'* ]] || return 1
    for name in Desktop Documents Downloads Library "Library/Application Support" Movies Music Pictures Public; do
        [[ "$dir" -ef "${ASIMOV_ROOT}/${name}" ]] && return 1
    done
    while [[ -n "$above" ]]; do
        [[ "$dir" -ef "$above" ]] && return 1
        above="${above%/*}"
    done
    [[ ! "$dir" -ef / ]]
}

# Print "NAME=value" for each listed variable set in this process.
current_env_records() {
    local var
    while IFS= read -r var; do
        [[ -n "${!var:-}" && "${!var}" != *$'\n'* ]] && printf '%s=%s\n' "$var" "${!var}"
    done < <(env_dir_variables)
    return 0
}

# Make the variables known to add_moved_dir. A scan from a terminal saves the ones it
# sees, which also forgets a variable you removed. Any other run reads the saved ones
# into ASIMOV_SAVED_<name>. doctor, list and --dry-run save nothing.
load_moved_vars() {
    if ! env_is_interactive; then
        local line
        while IFS= read -r line; do
            [[ "$line" =~ ^([A-Za-z_]+)=(.+)$ ]] || continue
            printf -v "ASIMOV_SAVED_${BASH_REMATCH[1]}" '%s' "${BASH_REMATCH[2]}"
        done < <(read_state "$ASIMOV_ENV_STATE" || true)
        return 0
    fi
    [[ "$ASIMOV_COMMAND" == scan && -z "$ASIMOV_DRY_RUN" && -z "$ASIMOV_NO_WRITE_CACHE" ]] || return 0
    ensure_cache_dir
    cache_writable "$ASIMOV_ENV_STATE" || return 0
    current_env_records | write_state "$ASIMOV_ENV_STATE" || true
}

# Add the folder that $1, VAR or VAR/sub/folder, points at to ASIMOV_FIXED_DIRS. This
# run's own variable wins from a saved one.
add_moved_dir() {
    local name="${1%%/*}" saved dir
    saved="ASIMOV_SAVED_${name}"
    dir="${!name:-${!saved:-}}"
    # GOPATH, CONDA_PKGS_DIRS and JULIA_DEPOT_PATH can list several folders; take the first.
    dir="${dir%%:*}"
    [[ -n "$dir" ]] || return 0
    dir="${dir/#\~/$ASIMOV_ROOT}"
    dir="${dir%/}"
    [[ "$1" != */* ]] || dir="${dir}/${1#*/}"
    # It must exist, because a path that does not is taken for a glob.
    if [[ -d "$dir" ]] && is_safe_env_dir "$dir"; then
        ASIMOV_FIXED_DIRS+=("$dir")
    fi
    return 0
}
