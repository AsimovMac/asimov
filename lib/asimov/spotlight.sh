#!/usr/bin/env bash
# shellcheck shell=bash
#
# The `spotlight` subcommand: exclude dependency directories from Spotlight indexing.
#
# Spotlight's Privacy list lives in a system plist that only root can read or write,
# so this command needs sudo. Scans never do: the scheduled run stays unprivileged and
# only fills the path cache, and `sudo asimov spotlight` is the step you run yourself.
#
# Asimov only ever removes what it added. Each path it inserts is recorded in
# ASIMOV_SPOTLIGHT_STATE, and `--remove` deletes exactly those entries. Spotlight
# exclusion is independent of Time Machine exclusion: neither gates the other.
#
# Root rights are for the system plist only. Everything under ~/.cache/asimov is read
# and written as the user, through read_state and write_state.

# Print the candidate directories, one per line: the path cache, filtered to
# directories that still exist, with nested paths folded into their outermost
# ancestor (a Spotlight exclusion covers everything beneath it). Any process of the
# user can edit the cache, so a line that would hide the whole home is dropped.
spotlight_candidates() {
    local line
    { read_state "$ASIMOV_PATH_CACHE" || true; } | while IFS= read -r line; do
        [[ -z "$line" || "$line" == \#* ]] && continue
        [[ "$line" == /* && "${ASIMOV_ROOT}/" != "${line%/}/"* ]] || continue
        [[ -d "$line" ]] || continue
        printf '%s\n' "$line"
    done | sort -u | dedup_nested_paths
}

# Print the number of non-empty lines in the text $1.
spotlight_count() {
    printf '%s\n' "$1" | grep -c . || true
}

# True when the line $2 appears whole in the newline-separated text $1. Pure bash,
# not a grep pipe: grep -q exits early, and on a long list the writer then dies of
# SIGPIPE and pipefail reports "not found" for a path that is there.
spotlight_has() {
    [[ -n "$1" && $'\n'"$1"$'\n' == *$'\n'"$2"$'\n'* ]]
}

# Print the Exclusions entries of a Spotlight plist, one per line. Reading the real
# plist needs root; callers check readability first.
spotlight_plist_entries() {
    local plist="$1" count i
    count="$(plutil -extract Exclusions raw -o - "$plist" 2>/dev/null)" || return 0
    for ((i = 0; i < ${count:-0}; i++)); do
        plutil -extract "Exclusions.${i}" raw -o - "$plist" 2>/dev/null || true
    done
    return 0
}

# Copy the plist aside before writing to it. One copy is kept, overwritten on each
# write, so it always holds the list as it was before the most recent change.
# Prints the backup path. Reports the error and returns 1 when the copy fails.
spotlight_backup_plist() {
    local plist="$1" backup="${ASIMOV_CACHE_DIR}/spotlight-VolumeConfiguration.plist.bak"
    ensure_cache_dir
    # This shell opens the plist, as root; the copy is written as the user.
    if ! write_state "$backup" 2>/dev/null < "$plist"; then
        msg_error "asimov spotlight: could not back up ${plist}. Nothing was changed."
        msg_hint "If you already used sudo, give your terminal Full Disk Access in System Settings and try again."
        return 1
    fi
    printf '%s\n' "$backup"
}

# Insert each path in the newline-separated text $2 into the Exclusions array of the
# plist $1, skipping any already present, and record the inserts in the state file $3.
# Sets SPOTLIGHT_ADDED and SPOTLIGHT_FAILED. The function does not check for root, so
# the tests can run it against a fixture plist.
spotlight_add_paths() {
    local plist="$1" paths="$2" state_file="$3" path present recorded new="" added=""
    SPOTLIGHT_ADDED=0
    SPOTLIGHT_FAILED=0
    present="$(spotlight_plist_entries "$plist")"
    while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        spotlight_has "$present" "$path" || new="${new}${path}"$'\n'
    done < <(printf '%s\n' "$paths")
    [[ -n "$new" ]] || return 0

    # Record before inserting, so an interrupted run leaves nothing in the list that
    # --remove does not know about.
    if ! recorded="$(read_state "$state_file")" \
        || ! printf '%s\n%s' "$recorded" "$new" | grep . | sort -u | write_state "$state_file"; then
        msg_error "asimov spotlight: could not update ${state_file}. Nothing was changed."
        SPOTLIGHT_FAILED="$(spotlight_count "$new")"
        return 0
    fi

    # plutil -insert Exclusions.0 fails unless the array exists, so create it first.
    # Failure here means it already exists, which is the usual case.
    plutil -insert Exclusions -array "$plist" >/dev/null 2>&1 || true

    while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        if plutil -insert "Exclusions.0" -string "$path" "$plist" >/dev/null 2>&1; then
            added="${added}${path}"$'\n'
            SPOTLIGHT_ADDED=$((SPOTLIGHT_ADDED + 1))
        else
            msg_warn "${path}: could not be added to the Spotlight Privacy list (plutil error), skipping."
            SPOTLIGHT_FAILED=$((SPOTLIGHT_FAILED + 1))
        fi
    done < <(printf '%s\n' "$new")

    if [[ "$SPOTLIGHT_FAILED" -gt 0 ]]; then
        { printf '%s\n%s' "$recorded" "$added" | grep . || true; } | sort -u | write_state "$state_file" \
            || msg_warn "${state_file} could not be updated and still lists the skipped directories."
    fi
    return 0
}

# Delete from the plist $1 each Exclusions entry listed in the state file $2, then
# rewrite the state file to keep only the entries that could not be removed. Walks
# the array from the end, so removing one entry never shifts an index still to visit.
# Sets SPOTLIGHT_REMOVED and SPOTLIGHT_FAILED.
spotlight_remove_paths() {
    local plist="$1" state_file="$2" recorded keep="" count i value
    SPOTLIGHT_REMOVED=0
    SPOTLIGHT_FAILED=0

    # An unreadable plist must not look like an empty list: that would drop every
    # recorded entry from the state file while they all remain in the plist.
    if ! plutil -lint "$plist" >/dev/null 2>&1; then
        msg_error "asimov spotlight: ${plist} is not a readable plist. Nothing was changed."
        SPOTLIGHT_FAILED=1
        return 0
    fi
    if ! recorded="$(read_state "$state_file")"; then
        SPOTLIGHT_FAILED=1
        return 0
    fi

    count="$(plutil -extract Exclusions raw -o - "$plist" 2>/dev/null || echo 0)"
    for ((i = ${count:-0} - 1; i >= 0; i--)); do
        if ! value="$(plutil -extract "Exclusions.${i}" raw -o - "$plist" 2>/dev/null)"; then
            continue
        fi
        [[ -n "$value" ]] || continue
        spotlight_has "$recorded" "$value" || continue
        if plutil -remove "Exclusions.${i}" "$plist" >/dev/null 2>&1; then
            SPOTLIGHT_REMOVED=$((SPOTLIGHT_REMOVED + 1))
        else
            keep="${keep}${value}"$'\n'
            msg_warn "${value}: could not be removed from the Spotlight Privacy list (plutil error)."
            SPOTLIGHT_FAILED=$((SPOTLIGHT_FAILED + 1))
        fi
    done
    printf '%s' "$keep" | write_state "$state_file" \
        || msg_warn "${state_file} could not be updated and still lists the removed directories."
    return 0
}

# Print a list of paths, indented, one per line. Reads newline-separated text.
spotlight_print_list() {
    local path
    while IFS= read -r path; do
        [[ -n "$path" ]] && printf '  %s\n' "$path"
    done < <(printf '%s\n' "$1")
    return 0
}

# Add the cached candidates that Spotlight doesn't already exclude.
spotlight_add() {
    local plist="$ASIMOV_SPOTLIGHT_PLIST" candidates existing="" pending="" path count backup approximate=
    candidates="$(spotlight_candidates)"
    if [[ -z "$candidates" ]]; then
        printf 'No dependency directories in the cache. Run asimov first, then try again.\n'
        return 0
    fi

    # The real list is readable only by root. A dry run without root falls back to
    # Asimov's own record of what it added.
    if [[ -r "$plist" ]]; then
        existing="$(spotlight_plist_entries "$plist")"
    else
        existing="$(read_state "$ASIMOV_SPOTLIGHT_STATE" || true)"
        approximate=1
    fi
    while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        spotlight_has "$existing" "$path" && continue
        pending="${pending}${path}"$'\n'
    done < <(printf '%s\n' "$candidates")

    count="$(spotlight_count "$pending")"
    if [[ "$count" -eq 0 ]]; then
        printf 'Spotlight already excludes all %s cached directories.\n' \
            "$(spotlight_count "$candidates")"
        return 0
    fi

    if [[ -n "$ASIMOV_DRY_RUN" ]]; then
        printf '%s directories would be excluded from Spotlight:\n' "$count"
        spotlight_print_list "$pending"
        if [[ -n "$approximate" ]]; then
            printf '\nWithout sudo this is only an approximation: Asimov cannot read the Spotlight list,\n'
            printf 'so it only knows what it added itself and may list directories that are already\n'
            printf 'excluded. Run `sudo asimov spotlight --dry-run` for the exact list.\n'
        fi
        printf '\nRun `sudo asimov spotlight` to apply.\n'
        return 0
    fi

    backup="$(spotlight_backup_plist "$plist")" || return 1
    spotlight_add_paths "$plist" "$pending" "$ASIMOV_SPOTLIGHT_STATE"
    if [[ "$SPOTLIGHT_ADDED" -gt 0 ]]; then
        # Spotlight only re-reads the Privacy list after its metadata server restarts.
        killall mds >/dev/null 2>&1 || true
    fi

    printf 'Excluded %s directories from Spotlight.\n' "$SPOTLIGHT_ADDED"
    printf 'Backup of the previous list: %s\n' "$backup"
    if [[ "$SPOTLIGHT_FAILED" -gt 0 ]]; then
        msg_error "${SPOTLIGHT_FAILED} directories could not be added. See the warnings above."
        return 1
    fi
    return 0
}

# Undo the exclusions Asimov added, and nothing else.
spotlight_remove() {
    local plist="$ASIMOV_SPOTLIGHT_PLIST" recorded backup
    recorded="$(read_state "$ASIMOV_SPOTLIGHT_STATE")" || return 1
    if [[ -z "$recorded" ]]; then
        printf 'Nothing to undo: Asimov has not added any Spotlight exclusions.\n'
        return 0
    fi

    if [[ -n "$ASIMOV_DRY_RUN" ]]; then
        printf '%s Spotlight exclusions added by Asimov would be removed:\n' \
            "$(spotlight_count "$recorded")"
        spotlight_print_list "$recorded"
        printf '\nRun `sudo asimov spotlight --remove` to apply.\n'
        return 0
    fi

    backup="$(spotlight_backup_plist "$plist")" || return 1
    spotlight_remove_paths "$plist" "$ASIMOV_SPOTLIGHT_STATE"
    if [[ "$SPOTLIGHT_REMOVED" -gt 0 ]]; then
        killall mds >/dev/null 2>&1 || true
    fi

    printf 'Removed %s Spotlight exclusions added by Asimov.\n' "$SPOTLIGHT_REMOVED"
    printf 'Backup of the previous list: %s\n' "$backup"
    if [[ "$SPOTLIGHT_FAILED" -gt 0 ]]; then
        msg_error "${SPOTLIGHT_FAILED} exclusions could not be removed. See the warnings above."
        return 1
    fi
    return 0
}

# `asimov spotlight [--remove] [--dry-run]`. Changing the Privacy list needs root;
# a dry run does not.
cmd_spotlight() {
    local command="spotlight"
    [[ -n "$ASIMOV_REMOVE" ]] && command="spotlight --remove"

    if [[ -n "$ASIMOV_SCAN_DIR" ]]; then
        msg_error "asimov spotlight: takes no directory, it works from the last scan: ${ASIMOV_SCAN_DIR}"
        msg_hint "Run: sudo asimov ${command}"
        exit 1
    fi

    if [[ -z "$ASIMOV_DRY_RUN" ]] && ! asimov_is_root; then
        msg_error "asimov spotlight: the Spotlight Privacy list is root-only, so this needs sudo."
        msg_hint "Run: sudo asimov ${command}"
        exit 1
    fi

    if [[ -n "$ASIMOV_REMOVE" ]]; then
        spotlight_remove
    else
        spotlight_add
    fi
}
