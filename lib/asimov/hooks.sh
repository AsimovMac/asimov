#!/usr/bin/env bash
# shellcheck shell=bash
#
# `asimov hooks`: check a project right after a command that can create dependency
# folders, instead of waiting for the next scheduled run.
#
#   hooks init SHELL     print the shell code. Asimov never edits a shell's own files.
#   hooks run [FOLDER…] check the project around each folder, or around the current one.
#                        The shell code calls it, and any other tool can.

ASIMOV_HOOK_TOOLS=()
ASIMOV_HOOK_PROJECTS=()

# True when $1 can be a hook tool: a command name, optionally with one option. It
# ends up in code that a shell evaluates, so nothing else is let through.
is_hook_tool() {
    [[ "$1" =~ ^[A-Za-z0-9_][A-Za-z0-9_.+-]*(\ -[A-Za-z]+)?$ ]]
}

# Load data/hook-tools.tsv into ASIMOV_HOOK_TOOLS, minus [hooks] disabled, plus
# [hooks] extra.
load_hook_tools() {
    local file="${ASIMOV_DATA}/hook-tools.tsv"
    require_data_file "$file"

    local tool off
    while IFS=$'\t' read -r tool _ || [[ -n "$tool" ]]; do
        [[ -z "$tool" || "$tool" == '#'* ]] && continue
        for off in ${ASIMOV_CONFIG_DISABLED_HOOK_TOOLS[@]+"${ASIMOV_CONFIG_DISABLED_HOOK_TOOLS[@]}"}; do
            [[ "$tool" == "$off" ]] && continue 2
        done
        ASIMOV_HOOK_TOOLS+=("$tool")
    done < "$file"
    ASIMOV_HOOK_TOOLS+=(${ASIMOV_CONFIG_EXTRA_HOOK_TOOLS[@]+"${ASIMOV_CONFIG_EXTRA_HOOK_TOOLS[@]}"})
}

# Print an extended regex that matches a command line which runs one of the tools,
# also after `&&`, behind `sudo` or `VAR=value`, or with a path as in ./gradlew.
#
# One regex for every shell, so they all agree. It has no quotes and no
# backslashes, because each shell reads those differently. Newlines in the command
# line must be turned into `;` first.
hook_regex() {
    local tools space='[[:space:]]' before
    tools="$(IFS='|'; printf '%s' "${ASIMOV_HOOK_TOOLS[*]}")"
    tools="${tools//./[.]}"
    tools="${tools//+/[+]}"
    tools="${tools// /${space}+}"
    before="sudo|env|command|exec|time|nohup|noglob|if|then|do|else|[{]|!|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*"
    printf '(^|[;&|(])%s*((%s)%s+)*([^[:space:];&|()]*/)?(%s)($|[[:space:];&|()<>])' \
        "$space" "$before" "$space" "$tools"
}

# Print the code for shell $1. The check runs in the background with no output, so
# the prompt never waits for it. `asimov` is looked up on PATH each time: the full
# path of a Homebrew install changes with every upgrade.
print_hook_code() {
    local regex
    regex="$(hook_regex)"
    case "$1" in
        zsh)
            printf "typeset -g _asimov_regex='%s'\n" "$regex"
            cat <<'CODE'
typeset -g _asimov_pending=
_asimov_preexec() {
  emulate -L zsh
  local MATCH MBEGIN MEND
  local -a match mbegin mend
  # $3 is the command line with its aliases expanded.
  [[ "${3//$'\n'/;}" =~ $_asimov_regex ]] && _asimov_pending=1
  return 0
}
_asimov_precmd() {
  emulate -L zsh
  [[ -n "$_asimov_pending" ]] || return 0
  _asimov_pending=
  command asimov hooks run </dev/null >/dev/null 2>&1 &!
}
autoload -Uz add-zsh-hook
add-zsh-hook preexec _asimov_preexec
add-zsh-hook precmd _asimov_precmd
CODE
            ;;
        bash)
            printf "_asimov_regex='%s'\n" "$regex"
            # The first prompt only remembers where the history stands: its last
            # line can be from an earlier shell.
            cat <<'CODE'
_asimov_prompt() {
  local status=$? line
  line="$(HISTTIMEFORMAT='' builtin history 1)"
  if [[ -n "${_asimov_last+set}" && "$line" != "$_asimov_last" ]]; then
    _asimov_last="$line"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line#*[[:space:]]}"
    if [[ "${line//$'\n'/;}" =~ $_asimov_regex ]]; then
      (command asimov hooks run </dev/null >/dev/null 2>&1 &)
    fi
  fi
  _asimov_last="${_asimov_last-$line}"
  return "$status"
}
if [[ "${PROMPT_COMMAND[*]-}" != *_asimov_prompt* ]]; then
  PROMPT_COMMAND="_asimov_prompt${PROMPT_COMMAND:+; $PROMPT_COMMAND}"
fi
CODE
            ;;
        fish)
            printf "set -g _asimov_regex '%s'\n" "$regex"
            cat <<'CODE'
function _asimov_postexec --on-event fish_postexec
    if string match -rq -- $_asimov_regex (string replace -a \n ';' -- "$argv[1]")
        command asimov hooks run </dev/null >/dev/null 2>&1 &
        disown $last_pid 2>/dev/null
    end
end
CODE
            ;;
    esac
}

cmd_hooks_init() {
    case "$ASIMOV_HOOKS_SHELL" in
        zsh|bash|fish) ;;
        '')
            msg_error "asimov hooks init: name the shell: zsh, bash or fish"
            return 1
            ;;
        *)
            msg_error "asimov hooks init: unknown shell '${ASIMOV_HOOKS_SHELL}', use zsh, bash or fish"
            return 1
            ;;
    esac
    load_hook_tools
    print_hook_code "$ASIMOV_HOOKS_SHELL"
}

# Print the project around folder $1: the git repository or worktree it is in, else
# the folder itself. Prints nothing when that is outside every scan dir, or holds the
# whole home folder: checking that is the job of a normal run.
#
# Folders are compared with -ef and the result is spelled the way the scan dir is,
# so it matches the skip paths and the cache.
hook_project() {
    local dir="$1" project="" scan_dir
    while :; do
        # The home folder can be a repository of dotfiles, but it is not a project.
        if [[ -z "$project" && -e "${dir}/.git" && ! "$dir" -ef "$ASIMOV_ROOT" ]]; then
            project="$dir"
        fi
        for scan_dir in "${ASIMOV_SCAN_DIRS[@]}"; do
            [[ "$dir" -ef "$scan_dir" ]] && break 2
        done
        [[ "$dir" != / ]] || return 0
        dir="${dir%/*}"
        dir="${dir:-/}"
    done
    project="${project:-$1}"
    project="${scan_dir%/}${project#"${dir%/}"}"

    [[ "$project" != *$'\n'* && "${ASIMOV_ROOT}/" != "${project}"/* ]] || return 0
    local skip
    for skip in "${ASIMOV_SKIP_PATHS[@]}"; do
        # Unquoted: a skip path can be a glob, as it is for find.
        # shellcheck disable=SC2053
        [[ "${project}/" == ${skip}/* ]] && return 0
    done
    printf '%s\n' "$project"
}

# Find and exclude the dependency folders of project $1. Always with find: Spotlight
# is behind right after an install, and never returns folders such as .venv.
#
# State files are only appended to, so this can run next to a scheduled scan.
check_hook_project() {
    local found statuses
    found="$({ find -H "$1" \( "${find_parameters_skip[@]}" \) \( -false "${find_parameters_vendor[@]}" \) \
        || true; } | sort -u | dedup_nested_paths)"
    [[ -n "$found" ]] || return 0

    # What is excluded already goes into the list that exclude_paths_from_stdin
    # skips. Without it, every command would add the same lines to the state again.
    if statuses="$(tmutil_statuses "$found")"; then
        paste -d '\t' <(printf '%s\n' "$statuses") <(printf '%s\n' "$found") \
            | awk -F '\t' '$1 == "[Excluded" { sub(/^[^\t]*\t/, ""); print }' > "$ASIMOV_EXCLUDED_CACHE"
    fi
    exclude_paths_from_stdin < <(printf '%s\n' "$found")

    # A cached run cannot find .venv by itself, so tell it. Never create the file: a
    # normal run takes it as proof that the whole home folder was scanned.
    [[ -z "$ASIMOV_DRY_RUN" && -z "$ASIMOV_NO_WRITE_CACHE" ]] || return 0
    if cache_readable "$ASIMOV_PATH_CACHE" && cache_writable "$ASIMOV_PATH_CACHE"; then
        local new
        new="$(printf '%s\n' "$found" | LC_ALL=C awk '
            list == "known" { known[$0]; next }
            !($0 in known)' list=known "$ASIMOV_PATH_CACHE" list=found -)"
        [[ -z "$new" ]] || append_state "$new" "$ASIMOV_PATH_CACHE"
    fi
    return 0
}

# Create lock file $1 with our process id. Fails while another live run holds it, and
# takes over the lock of a run that was killed. Two runs that take over at the same
# moment can both win; then the project is checked twice, which does no harm.
take_hook_lock() {
    ( set -C; printf '%s\n' "$$" > "$1" ) 2>/dev/null && return 0
    kill -0 "$(cat "$1" 2>/dev/null)" 2>/dev/null && return 1
    rm -f "$1"
    ( set -C; printf '%s\n' "$$" > "$1" ) 2>/dev/null
}

# check_hook_project, with one check per project at a time. A second one asks the
# first to look again and leaves.
check_hook_project_once() {
    if [[ -n "$ASIMOV_DRY_RUN" || -n "$ASIMOV_NO_WRITE_CACHE" ]]; then
        check_hook_project "$@"
        return
    fi

    ensure_cache_dir
    local lock
    lock="${ASIMOV_CACHE_DIR}/hook-$(printf '%s' "$1" | cksum | tr ' ' '-')"
    if [[ -w "$ASIMOV_CACHE_DIR" ]]; then
        if ! take_hook_lock "$lock"; then
            : > "${lock}.again"
            [[ -n "$ASIMOV_QUIET" ]] || msg_hint "Another run is checking this project. It will look again."
            return 0
        fi
        # The EXIT trap removes it when this run is stopped halfway.
        ASIMOV_HOOK_LOCK="$lock"
    fi
    while :; do
        rm -f "${lock}.again"
        check_hook_project "$@"
        [[ -e "${lock}.again" ]] || break
    done
    rm -f "$ASIMOV_HOOK_LOCK"
    ASIMOV_HOOK_LOCK=""
}

# Add project $1 to ASIMOV_HOOK_PROJECTS, unless one that is already there covers it.
add_hook_project() {
    local known
    for known in ${ASIMOV_HOOK_PROJECTS[@]+"${ASIMOV_HOOK_PROJECTS[@]}"}; do
        [[ "${1}/" == "${known}"/* ]] && return 0
    done
    ASIMOV_HOOK_PROJECTS+=("$1")
}

# Check every project in ASIMOV_HOOK_PROJECTS. Every hook ends up here.
check_hook_projects() {
    apply_new_install_defaults
    build_find_skip_params
    build_find_vendor_params
    local project
    for project in "${ASIMOV_HOOK_PROJECTS[@]}"; do
        check_hook_project_once "$project"
    done
    [[ -n "$ASIMOV_QUIET" ]] || print_exclusion_summary
    return 0
}

cmd_hooks_run() {
    load_data
    resolve_scan_dirs

    [[ ${#ASIMOV_HOOKS_FOLDERS[@]} -gt 0 ]] || ASIMOV_HOOKS_FOLDERS=("$PWD")
    local folder project
    for folder in "${ASIMOV_HOOKS_FOLDERS[@]}"; do
        if [[ ! -d "$folder" ]]; then
            msg_error "asimov hooks run: not a folder: '${folder}'"
            return 1
        fi
        project="$(hook_project "$(absolute_dir "$folder")")"
        [[ -z "$project" ]] || add_hook_project "$project"
    done
    if [[ ${#ASIMOV_HOOK_PROJECTS[@]} -eq 0 ]]; then
        [[ -n "$ASIMOV_QUIET" ]] || msg_hint "No project to check here. To check everything, run 'asimov'."
        return 0
    fi
    check_hook_projects
}

cmd_hooks() {
    case "$ASIMOV_HOOKS_ACTION" in
        init) cmd_hooks_init ;;
        run)  cmd_hooks_run ;;
    esac
}
