#!/usr/bin/env bash
# shellcheck shell=bash
#
# What to scan, and the `find` expression used to scan it.

# Print directory $1 as an absolute path without a trailing slash, so it compares
# equal to the absolute paths in the cache. A symlink is kept as the user wrote it.
# A directory that cannot be entered is printed unchanged.
absolute_dir() {
    (CDPATH='' cd -- "$1" 2>/dev/null && pwd) || printf '%s\n' "$1"
}

# Resolve the set of directories to scan into ASIMOV_SCAN_DIRS.
#   - A positional CLI argument overrides everything: scan only that directory.
#   - Otherwise, [scan] dirs in config (if set) is the exhaustive list of roots to
#     scan; home is included only if listed explicitly.
#   - Otherwise scan the home directory plus any [scan] extra dirs from config.
# Configured dirs that don't exist are warned about and skipped rather than
# aborting the run (e.g. an unmounted external volume).
resolve_scan_dirs() {
    ASIMOV_SCAN_DIRS=()

    if [[ -n "$ASIMOV_SCAN_DIR" ]]; then
        if [[ ! -d "$ASIMOV_SCAN_DIR" ]]; then
            msg_error "asimov: not a directory: ${ASIMOV_SCAN_DIR}"
            exit 1
        fi
        local absolute
        absolute="$(absolute_dir "$ASIMOV_SCAN_DIR")"
        if [[ "${ASIMOV_SCAN_DIR}${absolute}" == *$'\n'* ]]; then
            msg_error "asimov: a directory with a newline in its path is not supported"
            exit 1
        fi
        ASIMOV_SCAN_DIRS=("$absolute")
        return 0
    fi

    local scan_dir
    if [[ ${#ASIMOV_CONFIG_SCAN_DIRS_ONLY[@]} -gt 0 ]]; then
        if [[ ${#ASIMOV_CONFIG_SCAN_DIRS[@]} -gt 0 && -z "$ASIMOV_QUIET" ]]; then
            msg_warn "asimov: [scan] dirs is set, ignoring [scan] extra"
        fi
        for scan_dir in "${ASIMOV_CONFIG_SCAN_DIRS_ONLY[@]}"; do
            if [[ ! -d "$scan_dir" ]]; then
                [[ -z "$ASIMOV_QUIET" ]] && \
                    msg_warn "asimov: configured scan directory does not exist, skipping: ${scan_dir}"
                continue
            fi
            ASIMOV_SCAN_DIRS+=("$(absolute_dir "$scan_dir")")
        done

        if [[ ${#ASIMOV_SCAN_DIRS[@]} -eq 0 ]]; then
            msg_error "asimov: none of the [scan] dirs in ${ASIMOV_CONFIG_FILE} exist"
            exit 1
        fi
    else
        ASIMOV_SCAN_DIRS=("$ASIMOV_ROOT")
        for scan_dir in ${ASIMOV_CONFIG_SCAN_DIRS[@]+"${ASIMOV_CONFIG_SCAN_DIRS[@]}"}; do
            if [[ ! -d "$scan_dir" ]]; then
                [[ -z "$ASIMOV_QUIET" ]] && \
                    msg_warn "asimov: configured scan directory does not exist, skipping: ${scan_dir}"
                continue
            fi
            ASIMOV_SCAN_DIRS+=("$(absolute_dir "$scan_dir")")
        done
    fi

    prune_nested_scan_dirs
}

# Drop any scan dir that equals or nests inside another (Time Machine exclusions
# and find traversal are both recursive, so the parent already covers it). This
# also collapses exact duplicates, e.g. a configured ~/Projects under $HOME.
prune_nested_scan_dirs() {
    local -a kept=()
    local dir other nested dup k
    for dir in "${ASIMOV_SCAN_DIRS[@]}"; do
        nested=false
        for other in "${ASIMOV_SCAN_DIRS[@]}"; do
            [[ "$dir" == "$other" ]] && continue
            if [[ "$dir" == "$other"/* ]]; then nested=true; break; fi
        done
        [[ "$nested" == true ]] && continue
        dup=false
        for k in ${kept[@]+"${kept[@]}"}; do
            [[ "$k" == "$dir" ]] && { dup=true; break; }
        done
        [[ "$dup" == true ]] && continue
        kept+=("$dir")
    done
    ASIMOV_SCAN_DIRS=("${kept[@]}")
}

# Build find parameters to skip ASIMOV_SKIP_PATHS (.Trash, Library).
# Already-excluded paths are NOT pruned here — they are filtered cheaply via grep in
# exclude_paths_from_stdin instead, avoiding the O(dirs × prune_count) performance trap.
# Result is stored in global find_parameters_skip.
#
# A name with a newline is pruned first: the output of find is read one path per
# line, so `x<newline>/Users/me/Documents<newline>y` would name another folder.
build_find_skip_params() {
    find_parameters_skip=( -not \( -name $'*\n*' -prune \) )
    local skip_dir
    for skip_dir in "${ASIMOV_SKIP_PATHS[@]}"; do
        find_parameters_skip+=( -not \( -path "${skip_dir}" -prune \) )
    done
}

# Build the find clause matching one directory name, appending it to
# find_parameters_vendor. The remaining args are every active sentinel for that
# name. All of them are checked by one -execdir, so a directory named `target`
# (six sentinels) costs one process instead of six.
#
# /bin/bash, not sh: on macOS /bin/sh starts a second shell, which makes it slower.
#
# A sentinel is handed to it as a positional arg, never interpolated into the
# script body, so a crafted sentinel (from the data file or from user config)
# cannot inject shell commands. Only a sentinel containing `*` is glob-expanded
# (unquoted $s); its value is never re-parsed as shell code.
append_find_vendor_clause() {
    local dir_name="$1"
    shift
    local -a sentinel_check

    if [[ $# -eq 1 && "$1" != *'*'* ]]; then
        sentinel_check=( -execdir test -e "$1" \; )
    else
        # shellcheck disable=SC2016
        sentinel_check=( -execdir /bin/bash -c '
            for s; do
                case $s in
                    *"*"*) for m in $s; do [ -e "$m" ] && exit 0; done ;;
                    *) [ -e "$s" ] && exit 0 ;;
                esac
            done
            exit 1' _ "$@" \; )
    fi

    find_parameters_vendor+=( -or \( \
        -name "${dir_name}" \
        "${sentinel_check[@]}" \
        -prune \
        -print \
    \) )
}

# Files that mark the folder they are in as not worth a backup.
ASIMOV_MARKER_NAMES=(CACHEDIR.TAG .nobackup)

# Build the find clause that prints the folder around each marker file. Result is
# stored in global find_parameters_marker, empty when [markers] is off.
#
# Files are matched by name first and handed to one `sh` in batches (`{} +`), so a
# scan starts no process per folder. A CACHEDIR.TAG counts only with the signature
# from https://bford.info/cachedir/. A marker directly in the home folder or in a
# scan root is ignored: it would exclude everything.
build_find_marker_params() {
    find_parameters_marker=()
    [[ "$ASIMOV_CONFIG_MARKERS_ENABLED" == "true" ]] || return 0

    local name root
    local -a names=() not_in_root=()
    for name in "${ASIMOV_MARKER_NAMES[@]}"; do
        names+=( -or -name "$name" )
        for root in "$ASIMOV_ROOT" "${ASIMOV_SCAN_DIRS[@]}"; do
            [[ -f "${root}/${name}" ]] && not_in_root+=( -not -samefile "${root}/${name}" )
        done
    done

    # shellcheck disable=SC2016
    find_parameters_marker=( -or \( \
        \( -false "${names[@]}" \) \
        -type f \
        ${not_in_root[@]+"${not_in_root[@]}"} \
        -exec sh -c '
            for f; do
                case $f in
                    */CACHEDIR.TAG)
                        line=
                        IFS= read -r line 2>/dev/null < "$f"
                        case $line in
                            "Signature: 8a477f597d28d172789f06886806bc55"*) ;;
                            *) continue ;;
                        esac ;;
                esac
                printf "%s\n" "${f%/*}"
            done' _ {} + \
    \) )
}

# Build find parameters for every active directory/sentinel pair, one clause per
# distinct directory name (first-seen order), plus the marker files. Result is
# stored in global find_parameters_vendor.
build_find_vendor_params() {
    find_parameters_vendor=()
    local -a names=() sentinels=()
    local pair parts i
    while IFS= read -r pair; do
        [[ -n "$pair" ]] || continue
        read -ra parts <<< "$pair"
        for (( i = 0; i < ${#names[@]}; i++ )); do
            [[ "${names[$i]}" == "${parts[0]}" ]] && break
        done
        names[i]="${parts[0]}"
        # Sentinels never contain spaces (pairs are space-split), so a
        # space-joined list round-trips through word splitting below.
        sentinels[i]="${sentinels[i]:+${sentinels[i]} }${parts[1]}"
    done < <(sentinel_active_pairs)

    local -a group
    for (( i = 0; i < ${#names[@]}; i++ )); do
        read -ra group <<< "${sentinels[$i]}"
        append_find_vendor_clause "${names[$i]}" "${group[@]}"
    done

    # One -type d for all names. It must not cover the markers, which are files.
    find_parameters_vendor=( -or \( -type d \( -false \
        ${find_parameters_vendor[@]+"${find_parameters_vendor[@]}"} \) \) )

    build_find_marker_params
    find_parameters_vendor+=( ${find_parameters_marker[@]+"${find_parameters_marker[@]}"} )
}
