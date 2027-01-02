#!/usr/bin/env bash
# shellcheck shell=bash
#
# Incremental discovery, used on a cached run instead of a full `find` traversal:
# via Spotlight, plus `find` in the folders Spotlight does not index.

# Split the active sentinel pairs once into ASIMOV_ACTIVE_DIRS and ASIMOV_ACTIVE_FILES,
# not once per path in filter_by_rules.
load_active_pairs() {
    ASIMOV_ACTIVE_DIRS=()
    ASIMOV_ACTIVE_FILES=()
    local pair parts
    while IFS= read -r pair; do
        [[ -n "$pair" ]] || continue
        read -ra parts <<< "$pair"
        ASIMOV_ACTIVE_DIRS+=("${parts[0]}")
        ASIMOV_ACTIVE_FILES+=("${parts[1]}")
    done < <(sentinel_active_pairs)
}

# Read paths from stdin and print the directories a full scan would exclude right now:
# outside the skip paths, and next to a sentinel or around a marker file. A path can
# be a directory, or a marker file that stands for the directory it is in. Call
# load_active_pairs and build_find_marker_params first.
filter_by_rules() {
    local candidate checked=0 matched=0
    local -a markers=()
    while IFS= read -r candidate; do
        # The tail of a path with a newline in it.
        [[ "$candidate" == /* ]] || continue

        # Skip paths under ASIMOV_SKIP_PATHS
        local skip=false
        local skip_dir
        for skip_dir in "${ASIMOV_SKIP_PATHS[@]}"; do
            # Unquoted: a skip path can be a glob, as in the find expression.
            # shellcheck disable=SC2053
            if [[ "$candidate" == ${skip_dir}/* || "$candidate" == ${skip_dir} ]]; then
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
        for (( i = 0; i < ${#ASIMOV_ACTIVE_DIRS[@]}; i++ )); do
            # Unquoted: a directory name can be a glob, as in the find expression.
            # shellcheck disable=SC2053
            [[ "$candidate_basename" == ${ASIMOV_ACTIVE_DIRS[$i]} ]] || continue
            sentinel_name="${ASIMOV_ACTIVE_FILES[$i]}"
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

        checked=$((checked + 1))
        if [[ "$sentinel_found" == true ]]; then
            matched=$((matched + 1))
            printf '%s\n' "$candidate"
        fi
        if [[ $((checked % 100)) -eq 0 ]]; then
            verbose_timing "  …checked ${checked} candidates (${matched} matched)"
        fi
    done

    # Check the marker files with the same find clause as a full scan.
    if [[ ${#markers[@]} -gt 0 ]]; then
        find "${markers[@]}" \( -false ${find_parameters_marker[@]+"${find_parameters_marker[@]}"} \) || true
    fi

    verbose_timing "Checked ${checked} paths against the rules, ${matched} matched"
}

# Discover new dependency paths via Spotlight (mdfind) that aren't in the current
# cache. For each candidate, validate that the sentinel exists in the parent
# directory. Outputs newly discovered paths to stdout.
discover_new_paths_via_mdfind() {
    local cached_paths_file="$1"

    # The distinct directory names the active pairs match on, for the Spotlight query.
    load_active_pairs
    local -a dir_names=()
    local dir_name seen=""
    for dir_name in ${ASIMOV_ACTIVE_DIRS[@]+"${ASIMOV_ACTIVE_DIRS[@]}"}; do
        if [[ " $seen " != *" $dir_name "* ]]; then
            dir_names+=("$dir_name")
            seen="$seen $dir_name"
        fi
    done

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
    local candidates_file="${ASIMOV_TMP}/candidates" uncached_file="${ASIMOV_TMP}/uncached"
    local scan_dir
    for scan_dir in "${ASIMOV_SCAN_DIRS[@]}"; do
        mdfind -onlyin "$scan_dir" "$query" 2>/dev/null >> "$candidates_file" || true
    done
    [[ -s "$candidates_file" ]] || return 0

    local total_mdfind
    total_mdfind="$(wc -l < "$candidates_file" | tr -d ' ')"
    verbose_timing "Spotlight returned ${total_mdfind} candidates"

    # Skip candidates that are cached, or nested under a cached path: TM exclusions are
    # recursive, so descendants are already covered. awk looks up the candidate and every
    # ancestor of it; `grep -Fvf` compares every pair and took ~4s on 15K lines.
    if [[ -n "$cached_paths_file" && -s "$cached_paths_file" ]]; then
        LC_ALL=C awk '
            list == "cached" { cached[$0]; next }
            {
                path = $0
                do if (path in cached) next; while (sub(/\/[^\/]*$/, "", path))
                print
            }' list=cached "$cached_paths_file" list=candidates "$candidates_file" > "$uncached_file"
    else
        cp "$candidates_file" "$uncached_file"
    fi

    if [[ ! -s "$uncached_file" ]]; then
        verbose_timing "All ${total_mdfind} candidates are already cached"
        return 0
    fi
    local uncached_count
    uncached_count="$(wc -l < "$uncached_file" | tr -d ' ')"
    verbose_timing "After cache filter: ${uncached_count} candidates to check (skipped $((total_mdfind - uncached_count)) cached)"

    # A candidate without its sentinel is not remembered: the sentinel can appear later.
    filter_by_rules < "$uncached_file"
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
    local root="${1%/}" child sub skip_dir name query="" count=0 clauses=0 blind statuses
    local samples="${ASIMOV_TMP}/samples" results="${ASIMOV_TMP}/results"
    # Emptied first: this runs once per scan root.
    : > "$samples"
    : > "$results"

    for child in "$root"/*/; do
        child="${child%/}"
        # Every list here is line-based, so a name with a newline cannot go in.
        [[ -L "$child" || "$child" == *$'\n'* ]] && continue
        for skip_dir in "${ASIMOV_SKIP_PATHS[@]}"; do
            # shellcheck disable=SC2053
            [[ "$child" == $skip_dir || "$child" == $skip_dir/* ]] && continue 2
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

# True when this run may take the time to go through folders with find. A run without a
# terminal does that once a day, so the schedule can start Asimov far more often. A
# change to the config file, which can add folders or patterns, makes it due again.
#
# 20 hours, not 24: a daily schedule that starts a second early must not skip a day.
deep_search_due() {
    [[ -z "$ASIMOV_SCAN_DIR" ]] || return 0
    env_is_interactive && return 0
    cache_readable "$ASIMOV_DEEP_SEARCH" || return 0
    # Written in the same second counts as changed: macOS bash compares whole seconds.
    [[ "$ASIMOV_DEEP_SEARCH" -nt "$ASIMOV_CONFIG_FILE" ]] || return 0
    local last age
    last="$(cat "$ASIMOV_DEEP_SEARCH")"
    [[ "$last" =~ ^[1-9][0-9]*$ ]] || return 0
    age=$(( $(date +%s) - last ))
    [[ "$age" -lt 0 || "$age" -ge 72000 ]]
}

# Remember when this run started, once its search is complete.
remember_deep_search() {
    [[ -z "$ASIMOV_SCAN_DIR" && -z "$ASIMOV_DRY_RUN" && -z "$ASIMOV_NO_WRITE_CACHE" ]] || return 0
    ensure_cache_dir
    cache_writable "$ASIMOV_DEEP_SEARCH" || return 0
    printf '%s\n' "$(( $(date +%s) - SECONDS ))" > "$ASIMOV_DEEP_SEARCH"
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
