#!/usr/bin/env bash
# shellcheck shell=bash
#
# The optional config file at ~/.config/asimov/config.
#
# Grammar: [section] headers, key = value lines, # comments, blank lines.
# Unrecognised sections and keys are ignored here and reported by `asimov doctor`,
# so a typo is visible without breaking a run.

# True when the value $1 is a "directory sentinel" pair: exactly two words.
is_sentinel_pair() {
    local -a words=()
    read -ra words <<< "$1"
    [[ ${#words[@]} -eq 2 ]]
}

# Populate ASIMOV_CONFIG_* from the config file. A missing file is not an error.
load_config() {
    ASIMOV_CONFIG_FIXED_DIRS_ENABLED=false
    ASIMOV_CONFIG_APP_CACHES_ENABLED=false
    ASIMOV_CONFIG_CACHE_READ=true
    ASIMOV_CONFIG_MARKERS_ENABLED=false
    ASIMOV_CONFIG_EXTRA_FIXED_DIRS=()
    ASIMOV_CONFIG_EXTRA_SENTINELS=()
    ASIMOV_CONFIG_DISABLED_SENTINELS=()
    ASIMOV_CONFIG_SCAN_DIRS=()
    ASIMOV_CONFIG_SCAN_DIRS_ONLY=()
    ASIMOV_CONFIG_EXTRA_SKIP_PATHS=()

    [[ -f "$ASIMOV_CONFIG_FILE" ]] || return 0

    local section="" line key value
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%%#*}"
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        [[ -z "$line" ]] && continue

        if [[ "$line" =~ ^\[([a-z_]+)\]$ ]]; then
            section="${BASH_REMATCH[1]}"
            continue
        fi

        if [[ "$line" =~ ^([a-z_]+)[[:space:]]*=[[:space:]]*(.*)$ ]]; then
            key="${BASH_REMATCH[1]}"
            value="${BASH_REMATCH[2]}"
            value="${value%"${value##*[![:space:]]}"}"

            case "${section}:${key}" in
                sentinels:extra|sentinels:disabled)
                    if ! is_sentinel_pair "$value"; then
                        # doctor reports it as a problem of its own.
                        [[ -n "$ASIMOV_QUIET" || "$ASIMOV_COMMAND" == doctor ]] || \
                            msg_warn "asimov: [sentinels] ${key} needs a directory and a sentinel, skipping: '${value}'"
                        continue
                    fi
                    ;;
            esac

            case "${section}:${key}" in
                app_caches:enabled)
                    ASIMOV_CONFIG_APP_CACHES_ENABLED="$value"
                    ;;
                cache:read)
                    ASIMOV_CONFIG_CACHE_READ="$value"
                    ;;
                fixed_dirs:enabled)
                    ASIMOV_CONFIG_FIXED_DIRS_ENABLED="$value"
                    ;;
                fixed_dirs:extra)
                    value="${value/#\~/$ASIMOV_ROOT}"
                    ASIMOV_CONFIG_EXTRA_FIXED_DIRS+=("$value")
                    ;;
                markers:enabled)
                    ASIMOV_CONFIG_MARKERS_ENABLED="$value"
                    ;;
                scan:extra)
                    value="${value/#\~/$ASIMOV_ROOT}"
                    ASIMOV_CONFIG_SCAN_DIRS+=("$value")
                    ;;
                scan:dirs)
                    value="${value/#\~/$ASIMOV_ROOT}"
                    ASIMOV_CONFIG_SCAN_DIRS_ONLY+=("$value")
                    ;;
                sentinels:extra)
                    ASIMOV_CONFIG_EXTRA_SENTINELS+=("$value")
                    ;;
                sentinels:disabled)
                    ASIMOV_CONFIG_DISABLED_SENTINELS+=("$value")
                    ;;
                skip_paths:extra)
                    value="${value/#\~/$ASIMOV_ROOT}"
                    ASIMOV_CONFIG_EXTRA_SKIP_PATHS+=("$value")
                    ;;
            esac
        fi
    done < "$ASIMOV_CONFIG_FILE"
}

# Turn marker files on for a new install, and write that to a config file so later
# runs keep it. Someone upgrading has a config file or a cache folder and keeps the
# backups they had: for them markers stay off until they ask for them.
apply_new_install_defaults() {
    [[ -e "$ASIMOV_CONFIG_FILE" || -L "$ASIMOV_CONFIG_FILE" || -d "$ASIMOV_CACHE_DIR" ]] && return 0
    # Root would leave a config file behind that the user cannot edit.
    [[ "${EUID:-$(id -u)}" -eq 0 ]] && return 0

    ASIMOV_CONFIG_MARKERS_ENABLED=true
    [[ -n "$ASIMOV_DRY_RUN" || -n "$ASIMOV_NO_WRITE_CACHE" ]] && return 0

    if ! { mkdir -p "${ASIMOV_CONFIG_FILE%/*}" && cat > "$ASIMOV_CONFIG_FILE"; } 2>/dev/null <<'CONFIG'
# Asimov settings. All options: https://github.com/AsimovMac/asimov#configuration

[markers]
enabled = true                   # leave out folders with a CACHEDIR.TAG or .nobackup file
CONFIG
    then
        msg_warn "asimov: could not write ${ASIMOV_CONFIG_FILE}, so marker files are only used in this run."
    fi
    return 0
}
