#!/usr/bin/env bash
# shellcheck shell=bash
#
# Incremental discovery, used on a cached run instead of a full `find` traversal:
# via Spotlight, plus `find` in the folders Spotlight does not index.

# Discover new dependency paths via Spotlight (mdfind) that aren't in the current
# cache. For each candidate, validate that the sentinel exists in the parent
# directory. Outputs newly discovered paths to stdout.
discover_new_paths_via_mdfind() {
    local cached_paths_file="$1"

    # Resolve the active sentinel pairs once, not per candidate, and collect the
    # distinct directory names they match on for the Spotlight query.
    # Split each pair once here, not once per candidate in the loop below.
    local -a active_dirs=() active_files=() dir_names=()
    local pair parts dir_name seen=""
    while IFS= read -r pair; do
        [[ -n "$pair" ]] || continue
        read -ra parts <<< "$pair"
        dir_name="${parts[0]}"
        active_dirs+=("$dir_name")
        active_files+=("${parts[1]}")
        if [[ " $seen " != *" $dir_name "* ]]; then
            dir_names+=("$dir_name")
            seen="$seen $dir_name"
        fi
    done < <(sentinel_active_pairs)

    [[ ${#dir_names[@]} -eq 0 ]] && return 0

    # Build mdfind query: kMDItemContentType == "public.folder" && (name == "x" || ...)
    local name_clauses=""
    for dir_name in "${dir_names[@]}"; do
        [[ -n "$name_clauses" ]] && name_clauses="${name_clauses} || "
        name_clauses="${name_clauses}kMDItemFSName == \"${dir_name}\""
    done
    local query="kMDItemContentType == \"public.folder\" && (${name_clauses})"
    build_find_marker_params
    if [[ ${#find_parameters_marker[@]} -gt 0 ]]; then
        query="(${query})"
        for dir_name in "${ASIMOV_MARKER_NAMES[@]}"; do
            query="kMDItemFSName == \"${dir_name}\" || ${query}"
        done
    fi

    # Run mdfind, write results to temp file (avoids slow printf on 15K-line strings).
    verbose_timing "Running Spotlight query for ${#dir_names[@]} directory names…"
    local candidates_file uncached_file
    candidates_file="$(mktemp)"
    uncached_file="$(mktemp)"
    local scan_dir
    for scan_dir in "${ASIMOV_SCAN_DIRS[@]}"; do
        mdfind -onlyin "$scan_dir" "$query" 2>/dev/null >> "$candidates_file" || true
    done
    if [[ ! -s "$candidates_file" ]]; then
        rm -f "$candidates_file" "$uncached_file"
        return 0
    fi

    local total_mdfind
    total_mdfind="$(wc -l < "$candidates_file" | tr -d ' ')"
    verbose_timing "Spotlight returned ${total_mdfind} candidates"

    # Descendant filter first: skip candidates nested under cached paths. TM exclusions
    # are recursive so descendants are already covered. Run this BEFORE the exact-match
    # filter because it eliminates ~90% of candidates. awk looks up every ancestor of a
    # candidate; `grep -Fvf` compares every pair and took ~4s on 15K lines.
    if [[ -n "$cached_paths_file" && -s "$cached_paths_file" ]]; then
        LC_ALL=C awk '
            list == "cached" { cached[$0]; next }
            {
                parent = $0
                while (sub(/\/[^\/]*$/, "", parent)) if (parent in cached) next
                print
            }' list=cached "$cached_paths_file" list=candidates "$candidates_file" > "$uncached_file"
    else
        cp "$candidates_file" "$uncached_file"
    fi
    rm -f "$candidates_file"

    if [[ ! -s "$uncached_file" ]]; then
        verbose_timing "All ${total_mdfind} candidates were nested under cached paths"
        rm -f "$uncached_file"
        return 0
    fi
    local uncached_count
    uncached_count="$(wc -l < "$uncached_file" | tr -d ' ')"
    verbose_timing "After descendant filter: ${uncached_count} remain (skipped $((total_mdfind - uncached_count)) nested)"

    # Exact-match filter: remove candidates already in the path cache or previously
    # checked by mdfind (no-sentinel directories that would just be rechecked for nothing).
    # Uses sort+comm for set difference — BSD grep -Fxvf is O(n×m) and takes 35s on 15K
    # lines; sort+comm is O(n log n) and handles the same in <1s.
    local combined_filter
    combined_filter="$(mktemp)"
    {
        if [[ -n "$cached_paths_file" && -s "$cached_paths_file" ]]; then cat "$cached_paths_file"; fi
        if cache_readable "$ASIMOV_MDFIND_SEEN"; then cat "$ASIMOV_MDFIND_SEEN"; fi
    } > "$combined_filter"
    if [[ -s "$combined_filter" ]]; then
        local sorted_candidates sorted_filter filtered_file
        sorted_candidates="$(mktemp)"
        sorted_filter="$(mktemp)"
        filtered_file="$(mktemp)"
        sort "$uncached_file" > "$sorted_candidates"
        sort -u "$combined_filter" > "$sorted_filter"
        comm -23 "$sorted_candidates" "$sorted_filter" > "$filtered_file"
        rm -f "$sorted_candidates" "$sorted_filter"
        mv -f "$filtered_file" "$uncached_file"
    fi
    rm -f "$combined_filter"

    if [[ ! -s "$uncached_file" ]]; then
        verbose_timing "All candidates already checked"
        rm -f "$uncached_file"
        return 0
    fi
    local filtered_count
    filtered_count="$(wc -l < "$uncached_file" | tr -d ' ')"
    verbose_timing "After cache filter: ${filtered_count} new candidates to check (skipped $((uncached_count - filtered_count)) seen)"

    local candidate mdfind_checked=0 mdfind_matched=0
    local -a markers=()
    while IFS= read -r candidate; do
        # The tail of a path with a newline in it.
        [[ "$candidate" == /* ]] || continue

        # Skip paths under ASIMOV_SKIP_PATHS
        local skip=false
        local skip_dir
        for skip_dir in "${ASIMOV_SKIP_PATHS[@]}"; do
            if [[ "$candidate" == "${skip_dir}"/* || "$candidate" == "${skip_dir}" ]]; then
                skip=true
                break
            fi
        done
        [[ "$skip" == true ]] && continue

        case "${candidate##*/}" in
            CACHEDIR.TAG|.nobackup) [[ -f "$candidate" ]] && markers+=("$candidate"); continue ;;
        esac
        [[ -d "$candidate" ]] || continue

        # Bash builtins instead of dirname/basename subprocesses
        local parent_dir="${candidate%/*}"
        local candidate_basename="${candidate##*/}"
        local sentinel_found=false

        local i sentinel_name
        local -a matches
        for (( i = 0; i < ${#active_dirs[@]}; i++ )); do
            [[ "${active_dirs[$i]}" == "$candidate_basename" ]] || continue
            sentinel_name="${active_files[$i]}"
            if [[ "$sentinel_name" == *'*'* ]]; then
                # In-process glob instead of a subshell + ls per candidate. The
                # quoted parent is literal; an unmatched glob stays as the pattern,
                # which then fails -e, the same as `ls -d` failing. -L keeps a
                # dangling symlink as a match, as `ls -d` did.
                # shellcheck disable=SC2206
                matches=( "$parent_dir"/$sentinel_name )
                if [[ -e "${matches[0]}" || -L "${matches[0]}" ]]; then
                    sentinel_found=true
                    break
                fi
            else
                if [[ -e "${parent_dir}/${sentinel_name}" ]]; then
                    sentinel_found=true
                    break
                fi
            fi
        done

        mdfind_checked=$((mdfind_checked + 1))
        if [[ "$sentinel_found" == true ]]; then
            mdfind_matched=$((mdfind_matched + 1))
            printf '%s\n' "$candidate"
        fi
        if [[ $((mdfind_checked % 100)) -eq 0 ]]; then
            verbose_timing "  …checked ${mdfind_checked} candidates (${mdfind_matched} matched)"
        fi
    done < "$uncached_file"

    # Check the marker files with the same find clause as a full scan.
    if [[ ${#markers[@]} -gt 0 ]]; then
        find "${markers[@]}" \( -false ${find_parameters_marker[@]+"${find_parameters_marker[@]}"} \) || true
    fi

    # Persist all checked candidates so they're skipped on the next cached run.
    # Prevents re-checking 1000+ no-sentinel candidates every time.
    # No-op for dry-run/no-cache (no persistent state should be written), and with a
    # directory argument: its matches are not cached, so they must not count as seen.
    if [[ -z "$ASIMOV_SCAN_DIR" && -z "$ASIMOV_DRY_RUN" && -z "$ASIMOV_NO_WRITE_CACHE" ]]; then
        ensure_cache_dir
        if cache_writable "$ASIMOV_MDFIND_SEEN"; then
            # Markers are left out: a file whose content can change must be read again.
            grep -Ev '/(CACHEDIR\.TAG|\.nobackup)$' "$uncached_file" >> "$ASIMOV_MDFIND_SEEN" || true
        fi
    fi
    rm -f "$uncached_file"
    verbose_timing "Spotlight: checked ${mdfind_checked} candidates, ${mdfind_matched} new matches"
}

# Print the immediate children of scan root $1 that Spotlight does not index, such
# as a code folder on the Spotlight privacy list.
#
# Up to three subfolders of each child are looked up in Spotlight. A child with none
# of them in the index is a blind spot. The child itself is no evidence: it can be
# indexed while its contents are not. One query covers up to 100 names, because each
# mdfind call can take a second or more on a large index, whatever it returns.
# No content type in it: macOS does not see `whisper.cpp` or `Foo.app` as a folder.
#
# Hidden children are left to the full scan: Spotlight never indexes them. The body
# is a subshell, so nullglob does not leak.
find_unindexed_children() (
    shopt -s nullglob
    local root="${1%/}" child sub skip_dir name query="" count=0 clauses=0 samples results blind statuses
    samples="$(mktemp)"
    results="$(mktemp)"
    trap 'rm -f "$samples" "$results"' EXIT

    for child in "$root"/*/; do
        child="${child%/}"
        # Every list here is line-based, so a name with a newline cannot go in.
        [[ -L "$child" || "$child" == *$'\n'* ]] && continue
        for skip_dir in "${ASIMOV_SKIP_PATHS[@]}"; do
            [[ "$child" == "$skip_dir" || "$child" == "$skip_dir"/* ]] && continue 2
        done
        count=0
        for sub in "$child"/*/; do
            sub="${sub%/}"
            [[ -L "$sub" || "$sub" == *$'\n'* ]] && continue
            printf '%s\n' "$sub" >> "$samples"
            count=$((count + 1))
            [[ "$count" -eq 3 ]] && break
        done
    done
    [[ -s "$samples" ]] || return 0

    while IFS= read -r name; do
        name="${name//\\/\\\\}"
        name="${name//\"/\\\"}"
        query="${query:+${query} || }kMDItemFSName == \"${name}\""
        clauses=$((clauses + 1))
        if [[ "$clauses" -eq 100 ]]; then
            mdfind -onlyin "$root" "(${query})" >> "$results" 2>/dev/null || true
            query=""
            clauses=0
        fi
    done < <(sed 's|.*/||' "$samples" | sort -u)
    if [[ -n "$query" ]]; then
        mdfind -onlyin "$root" "(${query})" >> "$results" 2>/dev/null || true
    fi

    blind="$(awk '
        list == "results" { indexed[$0]; next }
        { child = $0; sub(/\/[^\/]*$/, "", child); seen[child]; if ($0 in indexed) visible[child] }
        END { for (child in seen) if (!(child in visible)) print child }
    ' list=results "$results" list=samples "$samples" | sort)"
    [[ -n "$blind" ]] || return 0

    # A child that Time Machine already skips needs no search.
    if statuses="$(tmutil_statuses "$blind")"; then
        paste -d '\t' <(printf '%s\n' "$statuses") <(printf '%s\n' "$blind") \
            | awk -F '\t' '$1 != "[Excluded" { sub(/^[^\t]*\t/, ""); print }'
    else
        printf '%s\n' "$blind"
    fi
)

# Print the Spotlight blind spots inside the current scan dirs, one per line.
#
# Looking them up costs seconds, so the answer is remembered in ASIMOV_BLIND_SPOTS
# for a week: a "#checked <epoch>" line, a "#root <dir>" line per scan root looked at,
# and the blind spots. A root that is not in there yet is looked up right away.
list_blind_spots() {
    local now checked known="" root added="" line
    now="$(date +%s)"
    if [[ -z "$ASIMOV_NO_READ_CACHE" ]] && cache_readable "$ASIMOV_BLIND_SPOTS"; then
        known="$(cat "$ASIMOV_BLIND_SPOTS")"
        checked="${known%%$'\n'*}"
        checked="${checked#\#checked }"
        if ! [[ "$checked" =~ ^[0-9]+$ ]] || [[ $((now - checked)) -ge 604800 ]]; then
            known=""
        fi
    fi
    [[ -n "$known" ]] || known="#checked ${now}"

    for root in "${ASIMOV_SCAN_DIRS[@]}"; do
        [[ $'\n'"$known"$'\n' == *$'\n'"#root ${root}"$'\n'* ]] && continue
        verbose_timing "Checking which folders in ${root} Spotlight does not index…"
        line="$(find_unindexed_children "$root")"
        known="${known}"$'\n'"#root ${root}${line:+$'\n'${line}}"
        added=1
    done

    if [[ -n "$added" && -z "$ASIMOV_DRY_RUN" && -z "$ASIMOV_NO_WRITE_CACHE" ]]; then
        ensure_cache_dir
        if cache_writable "$ASIMOV_BLIND_SPOTS"; then
            printf '%s\n' "$known" > "$ASIMOV_BLIND_SPOTS"
        fi
    fi

    while IFS= read -r line; do
        [[ "$line" == /* && -d "$line" ]] || continue
        for root in "${ASIMOV_SCAN_DIRS[@]}"; do
            [[ "$line" == "${root%/}"/* ]] || continue
            verbose_timing "Spotlight blind spot: ${line}"
            printf '%s\n' "$line"
            break
        done
    done < <(printf '%s\n' "$known") | sort -u | dedup_nested_paths
}

# Search the folders listed in file $2 with the same rules as a full scan, and print
# the matches that are not in the cached paths of file $1 yet. A folder find may not
# read is skipped, as in a full scan: a scheduled run meets those every time (#140).
discover_new_paths_in_blind_spots() {
    local cached_paths_file="$1" dir
    local -a dirs=()
    while IFS= read -r dir; do
        dirs+=("$dir")
    done < "$2"

    build_find_skip_params
    build_find_vendor_params
    # The one-level pass covers a match directly inside a scan root: -execdir cannot
    # check the sentinel of a folder that find starts from.
    {
        find -H "${ASIMOV_SCAN_DIRS[@]}" -maxdepth 1 \( "${find_parameters_skip[@]}" \) \( -false "${find_parameters_vendor[@]}" \) || true
        find "${dirs[@]}" \( "${find_parameters_skip[@]}" \) \( -false "${find_parameters_vendor[@]}" \) || true
    } | sort -u | dedup_nested_paths | comm -23 - <(sort -u "$cached_paths_file")
}
