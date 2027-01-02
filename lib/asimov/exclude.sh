#!/usr/bin/env bash
# shellcheck shell=bash
#
# Turning a list of paths into Time Machine exclusions.

# Record an excluded path: log for counting, compute size only with --stats.
record_excluded_path() {
    local path="$1"
    local message="$2"
    if [[ -n "$ASIMOV_STATS" ]]; then
        local rawsize size_human
        # du prints a size and still fails when it cannot read a subfolder.
        rawsize="$(du -sk "${path}" 2>/dev/null | cut -f1 || true)"
        rawsize="${rawsize:-0}"
        echo "$rawsize" >> "$ASIMOV_SIZE_LOG"
        if [[ -z "$ASIMOV_QUIET" ]]; then
            size_human="$(format_size_kb "$rawsize")"
            printf '%s\n' "- ${message} (${size_human})."
        fi
    else
        echo "0" >> "$ASIMOV_SIZE_LOG"
        if [[ -z "$ASIMOV_QUIET" ]]; then
            printf '%s\n' "- ${message}."
        fi
    fi
}

# Process newline-separated paths from stdin: check the excluded-path cache,
# call tmutil addexclusion (unless dry-run), and log sizes.
#
# Performance notes (learned the hard way):
# - tmutil addexclusion takes ~11s per call (IPC with TM daemon). This dominates runtime.
# - Batching (tmutil addexclusion path1 path2 ...) provides NO speed benefit — tmutil
#   processes paths sequentially at ~11s each. Worse: one bad path (e.g. a read-only
#   dir in Go's module cache) fails the entire batch, wasting all accumulated time.
# - Spotlight (mdfind) can be stale: recently excluded paths may not appear in the index.
#   Without a guard, this causes re-excluding already-done paths (~11s each, wasted).
# - Three-layer defense against wasted tmutil calls:
#   1. Bulk lookup in Spotlight + persistent state (instant, catches ~90%;
#      the state is re-checked with one batched tmutil isexcluded call per run)
#   2. Filter descendants of fixed dirs (instant, catches ~5%)
#   3. batched tmutil isexcluded guard (catches remaining stale entries)
exclude_paths_from_stdin() {
    local path
    local -a all_paths=()

    # Read all paths from stdin, filtering non-directories
    while IFS=$'\n' read -r path; do
        [[ -d "$path" ]] || continue
        all_paths+=("$path")
    done
    [[ ${#all_paths[@]} -eq 0 ]] && return 0

    # Layer 1: Bulk filter against excluded-path cache (1 awk vs N subprocess spawns).
    # NEVER use per-path grep in a loop — spawning a subprocess per candidate is O(N)
    # process creation overhead that dominated runtime with ~15k mdfind candidates.
    # The lists are told apart by name: with the usual NR==FNR, an empty cache would
    # make every path look excluded.
    verbose_timing "Filtering ${#all_paths[@]} paths against excluded-path cache…"
    local -a to_exclude=()
    # Process substitution, not a here-string: bash 5.1+ writes a here-string
    # into a pipe that this same process reads only afterwards, which hangs
    # forever when macOS hands out small pipe buffers (#138).
    while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        to_exclude+=("$path")
    done < <(printf '%s\n' "${all_paths[@]}" | LC_ALL=C awk '
        list == "excluded" { excluded[$0]; next }
        !($0 in excluded)' list=excluded "$ASIMOV_EXCLUDED_CACHE" list=paths -)
    local already_excluded=$(( ${#all_paths[@]} - ${#to_exclude[@]} ))
    if [[ -n "$ASIMOV_VERBOSE" && $already_excluded -gt 0 ]]; then
        echo "- ${already_excluded} paths already excluded, skipping."
    fi
    verbose_timing "Filtered: ${#to_exclude[@]} new, ${already_excluded} already excluded"

    # Layer 2: Filter descendants of enabled built-in fixed dirs and configured
    # extra fixed dirs — they'll be excluded unconditionally later, so calling
    # tmutil on them individually is wasted (~11s each). The extra dirs are the
    # resolved list from cmd_scan: a prefix compare against an unexpanded glob
    # would never match.
    local -a effective_fixed_dirs=()
    if [[ "$ASIMOV_CONFIG_FIXED_DIRS_ENABLED" == "true" ]]; then
        effective_fixed_dirs=("${ASIMOV_FIXED_DIRS[@]}")
    fi
    local configured_fixed_dir
    for configured_fixed_dir in ${ASIMOV_RESOLVED_EXTRA_FIXED_DIRS[@]+"${ASIMOV_RESOLVED_EXTRA_FIXED_DIRS[@]}"}; do
        effective_fixed_dirs+=("$configured_fixed_dir")
    done

    if [[ ${#effective_fixed_dirs[@]} -gt 0 && ${#to_exclude[@]} -gt 0 ]]; then
        local -a filtered_exclude=()
        for path in "${to_exclude[@]}"; do
            local under_fixed=false
            local fixed_dir
            for fixed_dir in "${effective_fixed_dirs[@]}"; do
                if [[ "$path" == "${fixed_dir}/"* ]]; then
                    under_fixed=true
                    break
                fi
            done
            if [[ "$under_fixed" == false ]]; then
                filtered_exclude+=("$path")
            fi
        done
        if [[ ${#filtered_exclude[@]} -lt ${#to_exclude[@]} ]]; then
            verbose_timing "Skipped $((${#to_exclude[@]} - ${#filtered_exclude[@]})) paths inside fixed dirs"
            to_exclude=("${filtered_exclude[@]+"${filtered_exclude[@]}"}")
        fi
    fi

    [[ ${#to_exclude[@]} -eq 0 ]] && {
        verbose_timing "Nothing to exclude (${already_excluded} already excluded)"
        return 0
    }
    verbose_timing "${#to_exclude[@]} to exclude, ${already_excluded} already excluded"

    # Layer 3: tmutil isexcluded guard before the expensive addexclusion (~11s each).
    # This is the ground truth — catches paths the Spotlight cache missed (stale index,
    # interrupted previous runs, or exclusions added outside Asimov — e.g. a manually
    # excluded parent like ~/.nvm). v0.5.0 removed this check; re-adding it cut runtime
    # from 73 min to 79s on a real system with ~460 dependency paths.
    #
    # --dry-run takes this exact same path so the preview matches a real run: it still
    # runs the read-only `tmutil isexcluded` guard, but prints "Would exclude" instead
    # of calling addexclusion and never persists state.
    verbose_timing "Excluding ${#to_exclude[@]} paths via tmutil…"
    [[ -z "$ASIMOV_DRY_RUN" && -z "$ASIMOV_NO_WRITE_CACHE" ]] && ensure_cache_dir
    # Batch the read-only checks: starting tmutil once per path dominated a warm
    # scan. Writes stay per path. If the batch output can't be trusted, fall back
    # to one check per path, as before, never straight to addexclusion.
    local -a statuses=()
    local status_lines status
    if status_lines="$(tmutil_statuses "$(printf '%s\n' "${to_exclude[@]}")")"; then
        while IFS= read -r status; do statuses+=("$status"); done < <(printf '%s\n' "$status_lines")
    fi
    local tmutil_i=0 skipped_already=0
    for path in "${to_exclude[@]}"; do
        tmutil_i=$((tmutil_i + 1))
        if [[ ${#statuses[@]} -gt 0 ]]; then
            status="${statuses[tmutil_i - 1]:-}"
        elif tmutil isexcluded "$path" 2>/dev/null | grep -Fq '[Excluded]'; then
            status='[Excluded'
        else
            status=''
        fi
        # Ground-truth check: is this path actually already excluded?
        if [[ "$status" == '[Excluded' ]]; then
            skipped_already=$((skipped_already + 1))
            # Persist so we skip it via the fast cache next time (not in dry-run / no-write)
            [[ -z "$ASIMOV_DRY_RUN" && -z "$ASIMOV_NO_WRITE_CACHE" ]] && append_state "$path" "$ASIMOV_EXCLUDED_STATE"
            if [[ -n "$ASIMOV_VERBOSE" ]]; then
                echo "- ${path} is already excluded, skipping."
            fi
            continue
        fi
        # Time Machine will not say, but an earlier run excluded it: keep that, as a
        # cached run does, instead of reporting a failure (#180).
        if [[ "$status" == '[UNKNOWN' || "$status" == '[UNREADABLE' ]] \
            && [[ $'\n'"${ASIMOV_KNOWN_EXCLUDED:-}"$'\n' == *$'\n'"$path"$'\n'* ]]; then
            [[ -z "$ASIMOV_DRY_RUN" && -z "$ASIMOV_NO_WRITE_CACHE" ]] && append_state "$path" "$ASIMOV_EXCLUDED_STATE"
            if [[ -n "$ASIMOV_VERBOSE" ]]; then
                echo "- ${path} was excluded by an earlier run and cannot be checked now, skipping."
            fi
            continue
        fi
        if [[ -n "$ASIMOV_DRY_RUN" ]]; then
            record_excluded_path "$path" "Would exclude: ${path}"
            continue
        fi
        local path_start=$SECONDS
        # Time Machine stores an exclusion as an xattr on the item itself, so a
        # read-only directory can never be excluded — tmutil fails with
        # "Error (-20)" / EINVAL. The common case is Go's module cache, which is
        # deliberately 0555. Check first: addexclusion costs ~11s even when it fails.
        if [[ ! -w "$path" && -r "$path" ]]; then
            msg_warn "${path}: read-only, cannot be excluded — skipping."
            [[ -z "$ASIMOV_NO_WRITE_CACHE" ]] && append_state "$path" "$ASIMOV_FAILED_STATE"
            continue
        fi
        # The path exists, so [UNKNOWN] means macOS privacy protection hides it from
        # this run, and addexclusion fails too: skip the slow call. The same holds for
        # [UNREADABLE] and a directory that can be neither read nor written. Each failure is
        # recorded for `asimov doctor`, and the next run tries again.
        # tmutil prints its POSIXError dump to stdout, not stderr — silence both.
        if [[ "$status" == '[UNKNOWN' || "$status" == '[UNREADABLE' ]] || [[ ! -r "$path" && ! -w "$path" ]] \
            || ! tmutil addexclusion "${path}" >/dev/null 2>&1; then
            msg_warn "${path}: failed to exclude (tmutil error), skipping."
            [[ -z "$ASIMOV_NO_WRITE_CACHE" ]] && append_state "$path" "$ASIMOV_FAILED_STATE"
            continue
        fi
        # Persist immediately — survives Ctrl+C so the next run doesn't redo this path
        [[ -z "$ASIMOV_NO_WRITE_CACHE" ]] && append_state "$path" "$ASIMOV_EXCLUDED_STATE"
        record_excluded_path "$path" "${path} has been excluded from Time Machine backups"
        verbose_timing "  [${tmutil_i}/${#to_exclude[@]}] excluded in $((SECONDS - path_start))s: ${path}"
    done
    if [[ $skipped_already -gt 0 ]]; then
        verbose_timing "Skipped ${skipped_already} already-excluded paths (Spotlight cache was stale)"
    fi
}

# Print the directories one fixed-dir entry stands for, one per line.
#
# An entry that exists exactly as written is used as is and never globbed, so a
# path that happens to contain `[` keeps working. Only otherwise is an entry with
# *, ? or [ read as a glob. A glob does not cross a slash.
#
# IFS is cleared for the expansion so a match containing a space ("Application
# Support") is not split. bash 3.2 joins the elements of an unquoted array
# expansion while IFS is empty, so IFS is restored before the matches are read.
expand_fixed_dir() {
    local pattern="$1"

    if [[ -e "$pattern" ]]; then
        [[ -d "$pattern" ]] && printf '%s\n' "$pattern"
        return 0
    fi
    [[ "$pattern" == *[*?[]* ]] || return 0

    local nullglob_was_set=false saved_ifs="$IFS" match
    local -a matches=()
    shopt -q nullglob && nullglob_was_set=true
    shopt -s nullglob
    IFS=''
    # shellcheck disable=SC2206  # deliberate: globbing with splitting disabled
    matches=($pattern)
    IFS="$saved_ifs"
    [[ "$nullglob_was_set" == false ]] && shopt -u nullglob

    for match in ${matches[@]+"${matches[@]}"}; do
        # The output is line-based, so a name with a newline cannot go in.
        [[ -d "$match" && "$match" != *$'\n'* ]] && printf '%s\n' "$match"
    done
    return 0
}

# Feed the directories a list of fixed-dir entries stands for to
# exclude_paths_from_stdin, under a heading. Used for the fixed-directory passes
# at the end of a scan. Globs at several depths can match a directory and
# something inside it, so nested paths are dropped first: an exclusion is
# recursive, and each redundant tmutil call costs ~11s.
exclude_existing_dirs() {
    local heading="$1"
    shift
    [[ $# -gt 0 ]] || return 0

    [[ -z "$ASIMOV_QUIET" ]] && printf '\n%s%s%s\n' \
        "$ASIMOV_COLOR_INFO" "$heading" "$ASIMOV_COLOR_RESET"

    local entry
    for entry in "$@"; do
        expand_fixed_dir "$entry"
    done | sort -u | dedup_nested_paths | exclude_paths_from_stdin
}
