#!/usr/bin/env bats
#
# `asimov hook`: check the current project, and the shell code that starts the check.

load test_helper

# These tests cd into the temp folder, which the shared teardown removes.
teardown() {
  cd /
  rm -rf "$TEST_TEMP_DIR"
}

@test "hook checks the whole git repository around the current folder, and nothing else" {
  create_project "Code/app" "package.json" "node_modules"
  create_project "Code/app/api" "pyproject.toml" ".venv"
  create_project "Code/other" "package.json" "node_modules"
  mkdir -p "${HOME}/Code/app/.git" "${HOME}/Code/app/src"

  cd "${HOME}/Code/app/src"
  run_asimov hook
  [[ "$status" -eq 0 ]] || return 1
  assert_only_excluded "${HOME}/Code/app/node_modules" "${HOME}/Code/app/api/.venv" || return 1
  # A normal run takes the path cache as proof that the whole home folder was scanned.
  [[ ! -e "${HOME}/.cache/asimov/paths" ]]
}

@test "hook checks only the current folder outside git, also when the home folder is a repository" {
  create_project "Code/app" "package.json" "node_modules"
  create_project "Code/other" "package.json" "node_modules"
  mkdir "${HOME}/.git"

  cd "${HOME}/Code/app"
  run_asimov hook --quiet
  [[ "$status" -eq 0 && -z "$output" ]] || return 1
  assert_only_excluded "${HOME}/Code/app/node_modules"
}

@test "hook does nothing in the home folder, above it, in a skip path and outside the scan dirs" {
  create_project "Code/app" "package.json" "node_modules"
  create_project "Work/app" "package.json" "node_modules"
  create_project "Other/app" "package.json" "node_modules"
  write_config "[scan]
dirs = ~/Code
dirs = ~/Work
[skip_paths]
extra = ~/Work"

  local dir
  for dir in "$HOME" / "${HOME}/Work/app" "${HOME}/Other/app"; do
    cd "$dir"
    run_asimov hook
    [[ "$status" -eq 0 && "$output" == *"No project to check here"* ]] || return 1
  done
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "hook rejects an unknown shell" {
  run_asimov hook tcsh
  [[ "$status" -eq 1 && "$output" == *"unknown shell 'tcsh'"* ]]
}

# Type lines in an interactive shell with the hook on, and a fake asimov that logs
# the folder it runs in. Usage: type_in <log> <shell command...>, lines on stdin.
type_in() {
  local log="$1" shell="$2"
  shift 2
  mkdir -p "${HOME}/stub" "${HOME}/app"
  printf '#!/bin/sh\necho "$* $PWD" >> "%s"\n' "$log" > "${HOME}/stub/asimov"
  printf '#!/bin/sh\nexit 3\n' > "${HOME}/stub/npm"
  chmod +x "${HOME}/stub/asimov" "${HOME}/stub/npm"
  { "${ASIMOV_CMD[@]}" hook "$shell"; cat; echo 'sleep 1'; } \
    | PATH="${HOME}/stub:$PATH" HISTFILE='' "$@" > "${HOME}/out" 2>&1
}

@test "the zsh and bash code runs the check once after an install, and keeps its exit status" {
  local shell
  for shell in "zsh -f -i" "/bin/bash --norc --noprofile -i"; do
    rm -f "${HOME}/log"
    # shellcheck disable=SC2086
    type_in "${HOME}/log" "$(basename "${shell%% *}")" $shell <<'LINES'
true
cd "$HOME/app" && npm install
echo "status=$?"
echo done
LINES
    grep -q 'status=3' "${HOME}/out" || { cat "${HOME}/out"; return 1; }
    [[ "$(cat "${HOME}/log")" == "hook --quiet ${HOME}/app" ]] || { cat "${HOME}/log" "${HOME}/out"; return 1; }
  done
}

@test "the fish code runs the check after an install" {
  # setup() can drop Homebrew's bin from PATH, because asimov is in it too.
  local fish
  fish="$(PATH="$PATH:/opt/homebrew/bin:/usr/local/bin" command -v fish)" || skip "fish is not installed"
  "${ASIMOV_CMD[@]}" hook fish > "${HOME}/hook.fish"
  mkdir -p "${HOME}/stub"
  printf '#!/bin/sh\necho "$*" >> "%s"\n' "${HOME}/log" > "${HOME}/stub/asimov"
  chmod +x "${HOME}/stub/asimov"
  PATH="${HOME}/stub:$PATH" "$fish" --no-config -c "source ${HOME}/hook.fish
    emit fish_postexec 'git status'
    emit fish_postexec 'cd app && npm install'
    sleep 1"
  [[ "$(cat "${HOME}/log")" == "hook --quiet" ]]
}
