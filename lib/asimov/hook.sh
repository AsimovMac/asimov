#!/usr/bin/env bash
# shellcheck shell=bash
#
# `asimov hook`: check one project right after an install, instead of waiting for
# the next scheduled run.

# Commands that can create a dependency folder. They count anywhere in a command
# line, so behind `&&`, `sudo` or a path too. A match too many costs one short
# background check. cargo is not here: it excludes `target` from Time Machine itself.
readonly ASIMOV_HOOK_REGEX='(^|[[:space:];&|(/])(npm|npx|pnpm|yarn|bun|bunx|composer|pip3?|uv|poetry|pdm|venv|virtualenv|tox|nox|bundle|go|gradlew?|mvnw?|sbt|clj|lein|stack|mix|elm|dune|dotnet|dart|flutter|swift|xcodebuild|pod|carthage|terraform|terragrunt|tofu|cdk|vagrant|zig|direnv|mise|make|just)($|[[:space:];&|)])'

# Print the code that runs the check after such a command in shell $1. It runs in
# the background without output, so the prompt does not wait for it.
print_hook_code() {
    case "$1" in
        zsh)
            printf "_asimov_regex='%s'\n" "$ASIMOV_HOOK_REGEX"
            cat <<'CODE'
_asimov_preexec() {
  emulate -L zsh
  local MATCH MBEGIN MEND match mbegin mend
  # $3 has the aliases expanded.
  [[ "$3" =~ $_asimov_regex ]] && _asimov_pending=1
}
_asimov_precmd() {
  [[ -n "${_asimov_pending-}" ]] || return 0
  _asimov_pending=
  command asimov hook --quiet </dev/null >/dev/null 2>&1 &!
}
autoload -Uz add-zsh-hook
add-zsh-hook preexec _asimov_preexec
add-zsh-hook precmd _asimov_precmd
CODE
            ;;
        bash)
            printf "_asimov_regex='%s'\n" "$ASIMOV_HOOK_REGEX"
            # The first prompt only remembers the last line: an earlier shell ran it.
            cat <<'CODE'
_asimov_prompt() {
  local status=$? line
  line="$(HISTTIMEFORMAT='' builtin history 1)"
  if [[ "$line" != "${_asimov_last-$line}" && "$line" =~ $_asimov_regex ]]; then
    (command asimov hook --quiet </dev/null >/dev/null 2>&1 &)
  fi
  _asimov_last="$line"
  return "$status"
}
PROMPT_COMMAND="_asimov_prompt${PROMPT_COMMAND:+; $PROMPT_COMMAND}"
CODE
            ;;
        fish)
            printf "set -g _asimov_regex '%s'\n" "$ASIMOV_HOOK_REGEX"
            cat <<'CODE'
function _asimov_postexec --on-event fish_postexec
    if string match -rq -- $_asimov_regex "$argv[1]"
        command asimov hook --quiet </dev/null >/dev/null 2>&1 &
        disown $last_pid 2>/dev/null
    end
end
CODE
            ;;
        *)
            msg_error "asimov hook: unknown shell '$1', use zsh, bash or fish"
            return 1
            ;;
    esac
}

# Print the project around the current folder: the git repository it is in, else the
# folder itself. Prints nothing for a folder that a normal run does not scan, and for
# the home folder, which would take a full scan.
#
# No `git` command: on a Mac without the developer tools it opens an install window.
hook_project() {
    local root skip dir project="$PWD"
    for root in "${ASIMOV_SCAN_DIRS[@]}" ''; do
        [[ -n "$root" && "${PWD%/}/" == "${root%/}"/* ]] && break
    done
    [[ -n "$root" ]] || return 0

    dir="$PWD"
    while [[ "${dir}/" == "${root%/}"/* && "$dir" != "$ASIMOV_ROOT" && -n "$dir" ]]; do
        [[ -e "${dir}/.git" ]] && { project="$dir"; break; }
        dir="${dir%/*}"
    done

    [[ "${ASIMOV_ROOT}/" != "${project%/}"/* ]] || return 0
    for skip in "${ASIMOV_SKIP_PATHS[@]}"; do
        # Unquoted: a skip path can be a glob, as in the find expression.
        # shellcheck disable=SC2053
        [[ "${project}/" == ${skip}/* ]] && return 0
    done
    printf '%s\n' "$project"
}

# `asimov hook SHELL` prints shell code, `asimov hook` checks the current project.
cmd_hook() {
    if [[ -n "$ASIMOV_SCAN_DIR" ]]; then
        print_hook_code "$ASIMOV_SCAN_DIR"
        return
    fi
    load_data
    resolve_scan_dirs
    ASIMOV_SCAN_DIR="$(hook_project)"
    if [[ -z "$ASIMOV_SCAN_DIR" ]]; then
        [[ -n "$ASIMOV_QUIET" ]] || msg_hint "No project to check here. To check everything, run 'asimov'."
        return 0
    fi
    # Always with find: right after an install, Spotlight does not know the folder yet.
    ASIMOV_NO_READ_CACHE=1
    cmd_scan
}
