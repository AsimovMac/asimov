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
# home folder nor anything above it. XDG_CACHE_HOME="$HOME" must not take the
# whole home folder out of the backups. Compared with -ef, not as text: a symlink,
# "//" or another letter case can name the same folder.
is_safe_env_dir() {
    local dir="$1" above="${ASIMOV_ROOT%/}"
    [[ "$dir" == /* && "$dir" != *$'\n'* ]] || return 1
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

# Print the NAME=value records to use, the winning one first.
env_records() {
    current_env_records
    # A run from a terminal replaces what is saved, so a variable you removed is
    # forgotten. Other runs add the saved ones behind their own.
    env_is_interactive && return 0
    read_state "$ASIMOV_ENV_STATE" || true
}

# Write down this terminal's variables for the runs that can't see them. Only a
# scan does that: doctor and list change nothing.
save_env() {
    [[ "$ASIMOV_COMMAND" == scan ]] || return 0
    [[ -z "$ASIMOV_DRY_RUN" && -z "$ASIMOV_NO_WRITE_CACHE" ]] || return 0
    env_is_interactive || return 0
    ensure_cache_dir
    cache_writable "$ASIMOV_ENV_STATE" || return 0
    current_env_records | write_state "$ASIMOV_ENV_STATE" || true
}

# Append to ASIMOV_FIXED_DIRS the folders of data/fixed-dirs.tsv that a variable
# moved. Sets ASIMOV_ENV_DIRS_COUNT.
load_env_dirs() {
    ASIMOV_ENV_DIRS_COUNT=0
    [[ "$ASIMOV_CONFIG_FIXED_DIRS_ENABLED" == "true" ]] || return 0
    save_env

    # Looked up as text, not read from a here-string, which can hang (#138).
    local path vars var value dir known records key nl=$'\n'
    records="${nl}$(env_records)${nl}"
    while IFS=$'\t' read -r path _ _ vars || [[ -n "$path" ]]; do
        [[ -z "$path" || "$path" == '#'* ]] && continue
        for var in $vars; do
            key="${nl}${var%%/*}="
            [[ "$records" == *"$key"* ]] || continue
            value="${records#*"$key"}"
            value="${value%%"$nl"*}"
            # GOPATH, CONDA_PKGS_DIRS and JULIA_DEPOT_PATH can list several folders; take the first.
            value="${value%%:*}"
            value="${value/#\~/$ASIMOV_ROOT}"
            [[ -n "$value" ]] || continue
            dir="${value%/}"
            [[ "$var" != */* ]] || dir="${dir}/${var#*/}"
            [[ -d "$dir" ]] && is_safe_env_dir "$dir" || continue
            for known in "${ASIMOV_FIXED_DIRS[@]}"; do
                [[ "$known" == "$dir" ]] && continue 2
            done
            ASIMOV_FIXED_DIRS+=("$dir")
            ASIMOV_ENV_DIRS_COUNT=$((ASIMOV_ENV_DIRS_COUNT + 1))
        done
    done < "${ASIMOV_DATA}/fixed-dirs.tsv"
    return 0
}
