#!/usr/bin/env bash
# shellcheck shell=bash
#
# `asimov hooks`: check a project right after a command that can create dependency
# folders, instead of waiting for the next scheduled run.
#
#   hooks init SHELL     print the shell code. Asimov never edits a shell's own files.
#   hooks run [FOLDER…] check the project around each folder, or around the current one.
#                        The shell code calls it, and any other tool can.
#   hooks agent-run      check the projects a coding agent works in. The plugin in
#                        plugins/asimov calls it after every shell command of the agent.

ASIMOV_HOOK_TOOLS=()
ASIMOV_HOOK_PROJECTS=()
ASIMOV_HOOK_SHALLOW=()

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

# Find and exclude the dependency folders of project $1, at most $2 levels deep when
# that is given. Always with find: Spotlight is behind right after an install, and
# never returns folders such as .venv.
#
# State files are only appended to, so this can run next to a scheduled scan.
check_hook_project() {
    local found statuses depth=()
    [[ -z "${2:-}" ]] || depth=(-maxdepth "$2")
    found="$({ find -H "$1" ${depth[@]+"${depth[@]}"} \( "${find_parameters_skip[@]}" \) \( -false "${find_parameters_vendor[@]}" \) \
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

# Check every project in ASIMOV_HOOK_PROJECTS, and every folder in ASIMOV_HOOK_SHALLOW
# only two levels deep. Every hook ends up here.
check_hook_projects() {
    apply_new_install_defaults
    build_find_skip_params
    build_find_vendor_params
    local project
    for project in ${ASIMOV_HOOK_PROJECTS[@]+"${ASIMOV_HOOK_PROJECTS[@]}"}; do
        check_hook_project_once "$project"
    done
    # An agent hook runs after every command, and a folder that is no repository can
    # hold all of your projects.
    for project in ${ASIMOV_HOOK_SHALLOW[@]+"${ASIMOV_HOOK_SHALLOW[@]}"}; do
        check_hook_project_once "$project" 2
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

# Print the folders of every worktree of the git repository at $1, the main one first.
# Reads git's own files: git may be missing, or refuse a folder of another owner.
git_worktrees() {
    local git_dir="$1/.git" common file dir
    if [[ -f "$git_dir" ]]; then
        IFS= read -r git_dir < "$git_dir" || [[ -n "$git_dir" ]] || return 0
        git_dir="${git_dir#gitdir: }"
        [[ "$git_dir" == /* ]] || git_dir="$1/${git_dir}"
    fi
    common="$git_dir"
    if [[ -f "${git_dir}/commondir" ]]; then
        IFS= read -r common < "${git_dir}/commondir" || true
        [[ "$common" == /* ]] || common="${git_dir}/${common}"
    fi
    common="$(absolute_dir "$common")"

    [[ "$common" != */.git ]] || printf '%s\n' "${common%/.git}"
    for file in "$common"/worktrees/*/gitdir; do
        [[ -f "$file" ]] || continue
        IFS= read -r dir < "$file" || true
        [[ "$dir" == /* ]] || dir="${file%/*}/${dir}"
        printf '%s\n' "${dir%/.git}"
    done
}

# Add the project around folder $1 to ASIMOV_HOOK_PROJECTS, with every worktree of
# its repository: an agent often works in one that it does not tell us about.
#
# Outside git a folder counts only when $2 is set, and goes to ASIMOV_HOOK_SHALLOW.
add_agent_projects() {
    local dir project worktree
    dir="$(absolute_dir "$1")"
    project="$(hook_project "$dir")"
    [[ -n "$project" ]] || return 0
    if [[ ! -e "${project}/.git" ]]; then
        [[ -z "${2:-}" ]] || ASIMOV_HOOK_SHALLOW+=("$project")
        return 0
    fi

    while IFS= read -r worktree; do
        if [[ "$worktree" != "$project" ]]; then
            [[ -d "$worktree" ]] || continue
            worktree="$(absolute_dir "$worktree")"
            worktree="$(hook_project "$worktree")"
            # Without .git it is a stale entry, whose folder now is something else.
            [[ -n "$worktree" && -e "${worktree}/.git" ]] || continue
        fi
        add_hook_project "$worktree"
    done < <(git_worktrees "$project"; printf '%s\n' "$project")
}

# Print the value at key path $2 of the JSON file $1, or nothing. Of an array it is
# the number of items.
json_value() {
    /usr/bin/plutil -extract "$2" raw -o - "$1" 2>/dev/null || true
}

# Work out from hook event $1, a JSON file, which projects to check.
#
# The command itself is not judged: an agent runs scripts that install things, and
# long command lines that no regex can follow. It is only searched for names of
# existing files and folders, because `cd ../other && npm i` works in a project
# that the agent does not report.
find_agent_projects() {
    # Cursor leaves cwd empty and names the open folders instead.
    local cwds=() dir count i
    dir="$(json_value "$1" cwd)"
    if [[ "$dir" == /* ]]; then
        cwds=("$dir")
    else
        count="$(json_value "$1" workspace_roots)"
        [[ "$count" =~ ^[0-9]+$ ]] || count=0
        for (( i = 0; i < count && i < 20; i++ )); do
            dir="$(json_value "$1" "workspace_roots.${i}")"
            [[ "$dir" != /* ]] || cwds+=("$dir")
        done
    fi
    for dir in ${cwds[@]+"${cwds[@]}"}; do
        add_agent_projects "$dir" cwd
    done

    # At most 500 words: a command can carry a whole file in a heredoc.
    local word path base seen=$'\n'
    while IFS= read -r word; do
        # shellcheck disable=SC2088  # the text of the command, nothing to expand
        case "$word" in
            '') continue ;;
            /*) set -- "$word" ;;
            '~'|'~/'*) set -- "${ASIMOV_ROOT}${word#\~}" ;;
            *)
                set --
                for base in ${cwds[@]+"${cwds[@]}"}; do set -- "$@" "${base}/${word}"; done
                ;;
        esac
        for path in "$@"; do
            [[ -e "$path" ]] || continue
            [[ -d "$path" ]] || path="${path%/*}"
            [[ "$seen" != *$'\n'"$path"$'\n'* ]] || continue
            seen="${seen}${path}"$'\n'
            add_agent_projects "${path:-/}"
        done
    done < <(json_value "$1" tool_input.command \
        | LC_ALL=C tr -s '[:space:]"'"'"'\\;&|()<>=:$,`' '\n' | LC_ALL=C awk '!seen[$0]++ && ++n <= 500')
}

# Start agent-run again in the background with event $1, and return at once. Codex
# and Cursor wait for a hook, and Codex kills its hooks when it exits, so the check
# gets a process group of its own.
detach_agent_run() {
    (
        set -m
        # Opened here, because this run deletes the file when it exits.
        exec 3< "$1"
        ASIMOV_HOOKS_DETACHED=1 "$BASH" "$ASIMOV_SELF" hooks agent-run --quiet \
            ${ASIMOV_NO_WRITE_CACHE:+--no-write-cache} <&3 3<&- >/dev/null 2>&1 &
    )
}

cmd_hooks_agent_run() {
    if [[ -t 0 ]]; then
        msg_error "asimov hooks agent-run: reads a hook event from a coding agent on stdin"
        msg_hint "To check the current project yourself, run 'asimov hooks run'."
        return 1
    fi
    local event="${ASIMOV_TMP}/event"
    cat > "$event"
    if [[ -z "$ASIMOV_DRY_RUN" && -z "${ASIMOV_HOOKS_DETACHED:-}" ]]; then
        detach_agent_run "$event"
        return 0
    fi

    load_data
    resolve_scan_dirs
    find_agent_projects "$event"
    [[ $(( ${#ASIMOV_HOOK_PROJECTS[@]} + ${#ASIMOV_HOOK_SHALLOW[@]} )) -gt 0 ]] || return 0
    check_hook_projects
}

cmd_hooks() {
    case "$ASIMOV_HOOKS_ACTION" in
        init) cmd_hooks_init ;;
        run)  cmd_hooks_run ;;
        agent-run) cmd_hooks_agent_run ;;
    esac
}
