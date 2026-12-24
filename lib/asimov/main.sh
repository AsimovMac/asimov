#!/usr/bin/env bash
# shellcheck shell=bash
#
# Argument parsing, the scan command, and the top-level dispatch.

# Parse options into ASIMOV_*. Handles --help and --version by exiting directly.
# Unknown options exit 1.
parse_args() {
    ASIMOV_DRY_RUN=
    ASIMOV_VERBOSE=
    ASIMOV_QUIET=
    ASIMOV_STATS=
    ASIMOV_NO_READ_CACHE=
    ASIMOV_NO_WRITE_CACHE=
    ASIMOV_SCAN_DIR=
    ASIMOV_REMOVE=
    ASIMOV_HOOKS_ACTION=
    ASIMOV_HOOKS_SHELL=
    ASIMOV_HOOKS_FOLDERS=()
    ASIMOV_COMMAND=scan

    # Subcommands are recognised only as the first argument, so that a directory
    # sharing the name stays reachable as `asimov ./prune`.
    case "${1:-}" in
        prune)  ASIMOV_COMMAND=prune;  shift ;;
        doctor) ASIMOV_COMMAND=doctor; shift ;;
        list)   ASIMOV_COMMAND=list;   shift ;;
        spotlight) ASIMOV_COMMAND=spotlight; shift ;;
        hooks)
            ASIMOV_COMMAND=hooks
            shift
            case "${1:-}" in
                init)
                    ASIMOV_HOOKS_ACTION=init
                    shift
                    if [[ $# -gt 0 && "$1" != -* ]]; then
                        ASIMOV_HOOKS_SHELL="$1"
                        shift
                    fi
                    ;;
                run|agent-run) ASIMOV_HOOKS_ACTION="$1"; shift ;;
                ''|-h|--help) print_hooks_usage; exit 0 ;;
                *)
                    msg_error "asimov hooks: unknown action '$1'"
                    print_hooks_usage >&2
                    exit 1
                    ;;
            esac
            ;;
    esac

    local arg
    for arg in "$@"; do
        case "$arg" in
            --dry-run)    ASIMOV_DRY_RUN=1 ;;
            --verbose)    ASIMOV_VERBOSE=1 ;;
            --quiet)      ASIMOV_QUIET=1 ;;
            --stats)      ASIMOV_STATS=1 ;;
            # Cache controls along two axes. --full-scan and --no-cache are kept as
            # back-compat aliases: --full-scan = --no-read-cache; --no-cache = both.
            --no-read-cache)  ASIMOV_NO_READ_CACHE=1 ;;
            --no-write-cache) ASIMOV_NO_WRITE_CACHE=1 ;;
            --remove)         ASIMOV_REMOVE=1 ;;
            --full-scan)  ASIMOV_NO_READ_CACHE=1 ;;
            --no-cache)   ASIMOV_NO_READ_CACHE=1; ASIMOV_NO_WRITE_CACHE=1 ;;
            --help)
                if [[ "$ASIMOV_COMMAND" == hooks ]]; then print_hooks_usage; else print_usage; fi
                exit 0
                ;;
            --version)    printf '%s\n' "$ASIMOV_VERSION"; exit 0 ;;
            -*)
                msg_error "asimov: unknown option '$arg'"
                print_usage >&2
                exit 1
                ;;
            *)
                if [[ "$ASIMOV_HOOKS_ACTION" == run ]]; then
                    ASIMOV_HOOKS_FOLDERS+=("$arg")
                    continue
                elif [[ "$ASIMOV_COMMAND" == hooks ]]; then
                    msg_error "asimov hooks ${ASIMOV_HOOKS_ACTION}: unexpected argument '$arg'"
                    exit 1
                fi
                ASIMOV_SCAN_DIR="$arg"
                ;;
        esac
    done

    if [[ -n "$ASIMOV_QUIET" && -n "$ASIMOV_VERBOSE" ]]; then
        msg_error "asimov: --quiet and --verbose are mutually exclusive"
        exit 1
    fi
}

# Drop directory $1 and everything in it from the excluded and failed state, so a
# full scan of only that directory checks it again and leaves the rest known.
forget_state_under() {
    local state kept
    for state in "$ASIMOV_EXCLUDED_STATE" "$ASIMOV_FAILED_STATE"; do
        [[ -f "$state" ]] && cache_readable "$state" && cache_writable "$state" || continue
        kept="$(dir="${1%/}/" LC_ALL=C awk 'index($0 "/", ENVIRON["dir"]) != 1' "$state")"
        printf '%s\n' "$kept" > "$state"
    done
}

# The default command: find dependency directories and exclude them.
cmd_scan() {
    if [[ ! -d "$ASIMOV_ROOT" ]]; then
        msg_error "asimov: root directory does not exist or is not a directory: $ASIMOV_ROOT"
        exit 1
    fi

    apply_new_install_defaults
    load_data
    resolve_scan_dirs

    # When ignoring cached reads but still writing (e.g. --full-scan / --no-read-cache),
    # clear the append-only state so the rebuilt cache reflects only this run's results.
    # When not writing (--no-cache / --no-write-cache), leave every cache file untouched.
    # (The paths cache is truncated separately by init_path_cache before the full scan.)
    # With a directory argument, only what is known about that directory is cleared.
    if [[ -n "$ASIMOV_NO_READ_CACHE" && -z "$ASIMOV_NO_WRITE_CACHE" && -n "$ASIMOV_SCAN_DIR" ]]; then
        [[ -n "$ASIMOV_DRY_RUN" ]] || forget_state_under "${ASIMOV_SCAN_DIRS[0]}"
    elif [[ -n "$ASIMOV_NO_READ_CACHE" && -z "$ASIMOV_NO_WRITE_CACHE" && -z "$ASIMOV_DRY_RUN" ]]; then
        # mdfind_seen: written by v0.12.0 and older, no longer read.
        rm -f "$ASIMOV_EXCLUDED_STATE" "$ASIMOV_FAILED_STATE" "$ASIMOV_BLIND_SPOTS" \
              "${ASIMOV_CACHE_DIR}/mdfind_seen" 2>/dev/null || true
    fi

    build_excluded_cache

    # Resolve the configured extra fixed dirs once, before the scan: layer 2 of
    # exclude_paths_from_stdin compares candidates against real directories.
    ASIMOV_RESOLVED_EXTRA_FIXED_DIRS=()
    local entry dir
    for entry in ${ASIMOV_CONFIG_EXTRA_FIXED_DIRS[@]+"${ASIMOV_CONFIG_EXTRA_FIXED_DIRS[@]}"}; do
        while IFS= read -r dir; do
            ASIMOV_RESOLVED_EXTRA_FIXED_DIRS+=("$dir")
        done < <(expand_fixed_dir "$entry")
    done

    # Cache is read when the cache file exists and reads aren't disabled
    # (--no-read-cache / --full-scan / --no-cache force a full scan).
    if [[ -z "$ASIMOV_NO_READ_CACHE" ]] && cache_readable "$ASIMOV_PATH_CACHE"; then
        scan_from_cache
    else
        scan_full
    fi

    # Built-in fixed dirs are opt-in via config; extra fixed dirs are always
    # processed, because the user asked for them by name.
    if [[ "$ASIMOV_CONFIG_FIXED_DIRS_ENABLED" == "true" ]]; then
        exclude_existing_dirs '💾 Excluding known cache directories…' "${ASIMOV_FIXED_DIRS[@]}"
    fi
    # App caches are opt-in via config. They live under ~/Library, which find and
    # Spotlight skip, so they need no place in layer 2 of exclude_paths_from_stdin.
    if [[ "$ASIMOV_CONFIG_APP_CACHES_ENABLED" == "true" ]]; then
        exclude_existing_dirs '🧹 Excluding application caches…' "${ASIMOV_APP_CACHE_DIRS[@]}"
    fi
    if [[ ${#ASIMOV_RESOLVED_EXTRA_FIXED_DIRS[@]} -gt 0 ]]; then
        exclude_existing_dirs '⚙️  Excluding user-configured directories…' \
            "${ASIMOV_RESOLVED_EXTRA_FIXED_DIRS[@]}"
    fi

    verbose_timing "All exclusions processed"
    [[ -z "$ASIMOV_QUIET" ]] && print_exclusion_summary
    return 0
}

# Cached run: exclude everything already known, then top up via Spotlight, and with
# find in the folders Spotlight does not index.
scan_from_cache() {
    [[ -z "$ASIMOV_QUIET" ]] && printf '\n%s⏳ Using cached paths…%s\n' \
        "$ASIMOV_COLOR_INFO" "$ASIMOV_COLOR_RESET"

    # Read cache, filter stale/out-of-scope paths, collect valid ones
    local cached_valid="${ASIMOV_TMP}/cached" new_paths="${ASIMOV_TMP}/new"
    local blind_spots="${ASIMOV_TMP}/blind" deduped="${ASIMOV_TMP}/deduped"
    local total_before total_after path
    read_path_cache > "$cached_valid"
    verbose_timing "Cache read: $(wc -l < "$cached_valid" | tr -d ' ') valid paths"

    [[ -z "$ASIMOV_QUIET" ]] && printf '%s🔍 Checking for new projects via Spotlight…%s\n' \
        "$ASIMOV_COLOR_INFO" "$ASIMOV_COLOR_RESET"
    discover_new_paths_via_mdfind "$cached_valid" > "$new_paths"
    verbose_timing "Spotlight discovery: $(wc -l < "$new_paths" | tr -d ' ') new paths"

    list_blind_spots > "$blind_spots"
    if [[ -s "$blind_spots" ]]; then
        [[ -z "$ASIMOV_QUIET" ]] && printf '%s🔦 Searching %s folder(s) that Spotlight does not index…%s\n' \
            "$ASIMOV_COLOR_INFO" "$(wc -l < "$blind_spots" | tr -d ' ')" "$ASIMOV_COLOR_RESET"
        discover_new_paths_in_blind_spots "$cached_valid" "$blind_spots" >> "$new_paths"
    fi

    # Exclude all paths (cached + new), deduped to remove nested redundancies.
    # Time Machine exclusions are recursive, so excluding a parent covers descendants.
    [[ -z "$ASIMOV_QUIET" ]] && printf '%s📦 Processing matches…%s\n' \
        "$ASIMOV_COLOR_INFO" "$ASIMOV_COLOR_RESET"
    { cat "$cached_valid"; cat "$new_paths"; } | sort -u | dedup_nested_paths > "$deduped"
    total_before=$(( $(wc -l < "$cached_valid" | tr -d ' ') + $(wc -l < "$new_paths" | tr -d ' ') ))
    total_after=$(wc -l < "$deduped" | tr -d ' ')
    verbose_timing "Dedup: ${total_before} paths → ${total_after} (removed $((total_before - total_after)) nested)"
    exclude_paths_from_stdin < "$deduped"

    # Update cache: append new discoveries to existing cache, then sort/dedup/prune.
    # Not with a directory argument, see scan_full.
    if [[ -z "$ASIMOV_SCAN_DIR" ]]; then
        while IFS= read -r path; do
            append_path_to_cache "$path"
        done < "$new_paths"
        finalize_path_cache
        verbose_timing "Cache finalized"
    fi
}

# Full run: traverse the scan dirs with find.
scan_full() {
    [[ -z "$ASIMOV_QUIET" ]] && printf '\n%s⏳ Scanning for dependency directories…%s\n' \
        "$ASIMOV_COLOR_INFO" "$ASIMOV_COLOR_RESET"

    build_find_skip_params
    build_find_vendor_params
    # find -H: a scan root can be a symlink, and find does not enter one by itself.
    verbose_timing "Find parameters built"

    [[ -z "$ASIMOV_QUIET" ]] && printf '%s📦 Processing matches…%s\n' \
        "$ASIMOV_COLOR_INFO" "$ASIMOV_COLOR_RESET"

    # Stream find output: tee writes to cache incrementally, pipe feeds exclusion.
    # On interrupt, tee has already appended every path find emitted, so the
    # next run can use the partial cache. find cannot prune a folder once it has
    # reached the marker file inside it, so nested matches are dropped here, before
    # each one costs a slow tmutil call.
    verbose_timing "Starting find traversal of ${ASIMOV_SCAN_DIRS[*]}…"
    # The tee'd branch is only safe when the cache is actually writable: a failing
    # tee takes the whole pipeline down under pipefail. Fall back to the plain
    # pipeline otherwise, so an unusable cache costs speed, not the run (#122).
    # A run with a directory argument leaves the path cache alone: a plain run takes
    # that file as proof that the whole home folder was scanned.
    if [[ -z "$ASIMOV_SCAN_DIR" && -z "$ASIMOV_DRY_RUN" && -z "$ASIMOV_NO_WRITE_CACHE" ]] \
        && { ensure_cache_dir; cache_writable "$ASIMOV_PATH_CACHE"; }; then
        init_path_cache
        { find -H "${ASIMOV_SCAN_DIRS[@]}" \( "${find_parameters_skip[@]}" \) \( -false "${find_parameters_vendor[@]}" \) \
            || true; } | tee -a "$ASIMOV_PATH_CACHE" | sort -u | dedup_nested_paths | exclude_paths_from_stdin
        verbose_timing "Find + exclude complete"
        finalize_path_cache
        verbose_timing "Cache finalized"
    else
        { find -H "${ASIMOV_SCAN_DIRS[@]}" \( "${find_parameters_skip[@]}" \) \( -false "${find_parameters_vendor[@]}" \) \
            || true; } | sort -u | dedup_nested_paths | exclude_paths_from_stdin
        verbose_timing "Find + exclude complete"
    fi
}

# Entry point. bin/asimov calls this with the full argument list.
asimov_main() {
    parse_args "$@"
    drop_root "$@"
    init_temp_files
    init_root_paths
    # Before load_config: this can still run as root, and needs nothing from the
    # user's config file.
    if [[ "$ASIMOV_COMMAND" == spotlight ]]; then
        cmd_spotlight
        ASIMOV_FINISHED=1
        return 0
    fi
    load_config

    # [cache] read = false makes every run behave as if --no-read-cache were
    # passed, so a scheduled run can do a full scan without editing its plist.
    if [[ "$ASIMOV_CONFIG_CACHE_READ" == "false" ]]; then
        ASIMOV_NO_READ_CACHE=1
    fi

    if [[ -n "$ASIMOV_REMOVE" ]]; then
        msg_error "asimov: --remove applies to 'asimov spotlight' only"
        exit 1
    fi

    case "$ASIMOV_COMMAND" in
        prune)  cmd_prune ;;
        doctor) cmd_doctor ;;
        list)   cmd_list ;;
        hooks)  cmd_hooks ;;
        scan)   cmd_scan ;;
    esac

    # Read by the EXIT trap in init_temp_files.
    # shellcheck disable=SC2034
    ASIMOV_FINISHED=1
}
