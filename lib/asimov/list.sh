#!/usr/bin/env bash
# shellcheck shell=bash
#
# `asimov list`: show which directories Asimov keeps out of Time Machine backups.
#
# The state files alone are not the answer: a full scan starts them over and skips
# what Spotlight already reports as excluded. So every directory Asimov knows is a
# candidate, and Time Machine has the last word.

# Print every existing directory Asimov would exclude, from its state and the config.
list_candidates() {
    if cache_readable "$ASIMOV_PATH_CACHE"; then existing_cached_paths; fi
    if cache_readable "$ASIMOV_EXCLUDED_STATE"; then
        local line
        while IFS= read -r line; do
            [[ -d "$line" ]] && printf '%s\n' "$line"
        done < "$ASIMOV_EXCLUDED_STATE"
    fi

    local entry
    local -a entries=(${ASIMOV_CONFIG_EXTRA_FIXED_DIRS[@]+"${ASIMOV_CONFIG_EXTRA_FIXED_DIRS[@]}"})
    [[ "$ASIMOV_CONFIG_FIXED_DIRS_ENABLED" == "true" ]] && entries+=("${ASIMOV_FIXED_DIRS[@]}")
    [[ "$ASIMOV_CONFIG_APP_CACHES_ENABLED" == "true" ]] && entries+=("${ASIMOV_APP_CACHE_DIRS[@]}")
    for entry in ${entries[@]+"${entries[@]}"}; do
        expand_fixed_dir "$entry"
    done
}

# One path per line on stdout and nothing else, so the output can go into a script.
cmd_list() {
    load_data
    local paths statuses listed
    # LC_ALL=C: the same order on every Mac, whatever its language.
    paths="$(list_candidates | LC_ALL=C sort -u)"
    if [[ -z "$paths" ]]; then
        [[ -n "$ASIMOV_QUIET" ]] || msg_hint "Nothing to list yet. Run 'asimov' first."
        return 0
    fi
    if ! statuses="$(tmutil_statuses "$paths")"; then
        msg_error "asimov list: tmutil could not read the exclusions. Run 'asimov doctor'."
        return 1
    fi
    local unreadable
    unreadable="$(printf '%s\n' "$statuses" | grep -c '^\[UNREADABLE' || true)"
    if [[ "$unreadable" -gt 0 ]]; then
        msg_warn "Left out ${unreadable} directories that Time Machine would not report on."
        msg_hint "Run from a terminal with Full Disk Access to include them."
    fi
    listed="$(paste -d '\t' <(printf '%s\n' "$statuses") <(printf '%s\n' "$paths") \
        | awk -F '\t' '$1 == "[Excluded" { sub(/^[^\t]*\t/, ""); print }' | dedup_nested_paths)"
    if [[ -z "$listed" ]]; then
        [[ -n "$ASIMOV_QUIET" ]] || msg_hint "Time Machine excludes none of the directories Asimov knows. Run 'asimov' to exclude them."
        return 0
    fi
    printf '%s\n' "$listed"
}
