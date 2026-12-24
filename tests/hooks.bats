#!/usr/bin/env bats
#
# Tests for `asimov hooks`: the code it prints for each shell, and the check of one
# project that this code starts.

load test_helper

# Leave the temp home before it is deleted: many tests here cd into it.
teardown() {
  cd "$BATS_TEST_DIRNAME" || return 1
  rm -rf "$TEST_TEMP_DIR"
}

# Command lines that must start a check, and ones that must not.
HOOK_MATCHES=(
  'npm i'
  'npm'
  'cd app && npm ci'
  '(cd app; pnpm add x)'
  'NODE_ENV=dev FOO= npm install'
  'sudo -- npm i;npm i'
  'time env A=1 yarn'
  './gradlew build'
  '/opt/homebrew/bin/uv sync'
  'if true; then make; fi'
  'python3 -m venv .venv'
  $'echo a\nnpm i'
  'npm i>log'
  'x=$(npm ls)'
)
HOOK_MISSES=(
  'ls'
  'echo npm'
  'git commit -m npm'
  'npmx i'
  'cat npm/readme'
  'python3 script.py'
  'cd go'
  'make-believe'
  ''
)

# Put a fake `asimov` on PATH that records the folder and arguments of each call.
stub_asimov() {
  mkdir -p "${HOME}/stub"
  printf '#!/bin/bash\nprintf "%%s|%%s\\n" "$PWD" "$*" >> "%s/calls"\n' "$HOME" > "${HOME}/stub/asimov"
  chmod +x "${HOME}/stub/asimov"
  export PATH="${HOME}/stub:$PATH"
}

# The check runs in the background, so wait for its trace.
wait_for_calls() {
  local i
  for (( i = 0; i < 100; i++ )); do
    [[ -s "${HOME}/calls" ]] && return 0
    sleep 0.05
  done
  echo "the hook never called asimov" >&2
  return 1
}

hook_code() {
  "${ASIMOV_CMD[@]}" hooks init "$1" > "${HOME}/hook.$1"
}

git_project() {
  create_project "$1" "$2" "$3"
  mkdir -p "${HOME}/$1/.git"
}

# =============================================================================
# hooks init
# =============================================================================

@test "hooks: without an action, -h and --help all show how to turn it on" {
  local args
  for args in 'hooks' 'hooks -h' 'hooks --help' 'hooks init --help' 'hooks run --help'; do
    # shellcheck disable=SC2086
    run_asimov $args
    [[ "$status" -eq 0 ]]
    [[ "$output" == *'eval "$(asimov hooks init zsh)"'* ]]
    [[ "$output" == *'asimov hooks init fish | source'* ]]
  done
}

@test "hooks: a wrong action, shell or argument is an error" {
  local args
  for args in 'hooks nope' 'hooks init' 'hooks init tcsh' 'hooks init zsh extra' 'hooks run dir'; do
    # shellcheck disable=SC2086
    run_asimov $args
    [[ "$status" -eq 1 ]]
    [[ "$output" == *'asimov hooks'* ]]
  done
}

@test "hooks init: changes no file" {
  touch "${HOME}/.zshrc"
  run_asimov hooks init zsh
  [[ "$status" -eq 0 ]]
  [[ ! -s "${HOME}/.zshrc" ]]
  [[ ! -e "${HOME}/.config" && ! -e "${HOME}/.cache" ]]
}

@test "hooks init zsh: matches the right command lines" {
  hook_code zsh
  local line
  for line in "${HOOK_MATCHES[@]}"; do
    run zsh -fc 'source "$HOME/hook.zsh"; _asimov_preexec "" "" "$1"; print -rn -- "$_asimov_pending"' _ "$line"
    [[ "$output" == 1 ]] || { echo "should match: $line ($output)" >&2; return 1; }
  done
  for line in "${HOOK_MISSES[@]}"; do
    run zsh -fc 'source "$HOME/hook.zsh"; _asimov_preexec "" "" "$1"; print -rn -- "$_asimov_pending"' _ "$line"
    [[ -z "$output" ]] || { echo "should not match: $line ($output)" >&2; return 1; }
  done
}

@test "hooks init zsh: checks the folder the command ended in, once" {
  hook_code zsh
  stub_asimov
  mkdir -p "${HOME}/app"
  zsh -fc 'source "$HOME/hook.zsh"; _asimov_preexec "" "" "cd app && npm i"
    cd "$HOME/app"; _asimov_precmd; _asimov_precmd'
  wait_for_calls
  sleep 0.2
  [[ "$(cat "${HOME}/calls")" == "${HOME}/app|hooks run" ]]
}

@test "hooks init bash: checks after a matching command, not after an empty prompt" {
  hook_code bash
  stub_asimov
  local bash_bin line
  for bash_bin in /bin/bash "$BASH"; do
    for line in "${HOOK_MATCHES[@]}"; do
      rm -f "${HOME}/calls"
      "$bash_bin" --norc -c 'set -o history; history -s "npm old"; source "$HOME/hook.bash"
        _asimov_prompt; history -s "$1"; _asimov_prompt; _asimov_prompt' _ "$line"
      wait_for_calls || { echo "should match: $line" >&2; return 1; }
    done
    sleep 0.2
    [[ "$(wc -l < "${HOME}/calls")" -eq 1 ]]

    rm -f "${HOME}/calls"
    "$bash_bin" --norc -c 'set -o history; history -s "npm old"; source "$HOME/hook.bash"
      _asimov_prompt; for line; do history -s "$line"; _asimov_prompt; done' _ "${HOOK_MISSES[@]}"
    sleep 0.3
    [[ ! -e "${HOME}/calls" ]] || { cat "${HOME}/calls" >&2; return 1; }
  done
}

@test "hooks init bash: keeps the prompt command and the exit status" {
  hook_code bash
  run /bin/bash --norc -c 'PROMPT_COMMAND="echo mine"; source "$HOME/hook.bash"; source "$HOME/hook.bash"
    echo "$PROMPT_COMMAND"; (exit 7); _asimov_prompt; echo $?'
  [[ "$output" == $'_asimov_prompt; echo mine\n7' ]]
}

@test "hooks init fish: matches the right command lines" {
  command -v fish >/dev/null || skip "fish is not installed"
  hook_code fish
  stub_asimov
  local line
  for line in "${HOOK_MATCHES[@]}"; do
    rm -f "${HOME}/calls"
    fish --no-config -c 'source $HOME/hook.fish; _asimov_postexec $argv[1]' -- "$line"
    wait_for_calls || { echo "should match: $line" >&2; return 1; }
  done
  rm -f "${HOME}/calls"
  fish --no-config -c 'source $HOME/hook.fish; for l in $argv; _asimov_postexec $l; end' -- "${HOOK_MISSES[@]}"
  sleep 0.3
  [[ ! -e "${HOME}/calls" ]] || { cat "${HOME}/calls" >&2; return 1; }
}

@test "hooks init: [hooks] extra and disabled change the list" {
  write_config "[hooks]
extra = my.tool
disabled = npm
disabled = python -m"
  run_asimov hooks init zsh
  [[ "$output" == *'|my[.]tool)'* ]]
  [[ "$output" != *'|npm|'* ]]
  [[ "$output" == *'|pnpm|'* ]]
  [[ "$output" != *'|python[['* ]]
}

@test "hooks init: a value that is not a command name never reaches the shell code" {
  write_config "[hooks]
extra = x'; touch pwned; '
extra = \$(id)
extra = a|b"
  run_asimov hooks init zsh
  [[ "$status" -eq 0 ]]
  [[ "$output" != *pwned* && "$output" != *'$(id)'* && "$output" != *'a|b'* ]]

  run_asimov doctor
  [[ "$output" == *"[hooks] extra needs one command name"* ]]
}

# =============================================================================
# hooks run
# =============================================================================

@test "hooks run: checks the whole repository from a folder inside it, and nothing else" {
  git_project "Code/app" "package.json" "node_modules"
  create_project "Code/app/api" "pyproject.toml" ".venv"
  create_project "Code/other" "package.json" "node_modules"
  mkdir -p "${HOME}/Code/app/src/deep" "${HOME}/.npm/_cacache"
  write_config "[fixed_dirs]
enabled = true"

  cd "${HOME}/Code/app/src/deep"
  run_asimov hooks run
  [[ "$status" -eq 0 ]]
  assert_only_excluded "${HOME}/Code/app/node_modules" "${HOME}/Code/app/api/.venv"
}

@test "hooks run: checks the project of every folder it is given" {
  local name
  for name in app api other; do git_project "Code/${name}" "package.json" "node_modules"; done
  mkdir -p "${HOME}/Code/app/src"
  cd "${HOME}/Code"
  run_asimov hooks run app/src "${HOME}/Code/api" app
  [[ "$status" -eq 0 ]] || return 1
  assert_only_excluded "${HOME}/Code/app/node_modules" "${HOME}/Code/api/node_modules"
}

@test "hooks run: a folder that does not exist is an error" {
  git_project "Code/app" "package.json" "node_modules"
  run_asimov hooks run "${HOME}/Code/app" "${HOME}/Code/gone"
  [[ "$status" -eq 1 ]] || return 1
  [[ "$output" == *"not a folder"*"/Code/gone"* ]] || return 1
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "hooks run: outside a repository it checks the current folder" {
  create_project "Code/app" "package.json" "node_modules"
  create_project "Code/other" "package.json" "node_modules"
  cd "${HOME}/Code/app"
  run_asimov hooks run
  assert_only_excluded "${HOME}/Code/app/node_modules"
}

@test "hooks run: a worktree is a project of its own" {
  git_project "Code/app" "package.json" "node_modules"
  create_project "Code/app/.worktrees/x" "package.json" "node_modules"
  echo "gitdir: elsewhere" > "${HOME}/Code/app/.worktrees/x/.git"
  cd "${HOME}/Code/app/.worktrees/x"
  run_asimov hooks run
  assert_only_excluded "${HOME}/Code/app/.worktrees/x/node_modules"
}

@test "hooks run: never scans the home folder, also when it is a repository" {
  mkdir -p "${HOME}/.git"
  create_project "Code/app" "package.json" "node_modules"
  create_project "Code/other" "package.json" "node_modules"

  cd "$HOME"
  run_asimov hooks run
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"No project to check here"* ]]
  cd /
  run_asimov hooks run
  [[ "$output" == *"No project to check here"* ]]
  [[ "$(count_exclusions)" -eq 0 ]]

  cd "${HOME}/Code/app"
  run_asimov hooks run
  assert_only_excluded "${HOME}/Code/app/node_modules"
}

@test "hooks run: keeps to [scan] dirs and [skip_paths]" {
  git_project "Code/app" "package.json" "node_modules"
  create_project "Code/app/skipped" "package.json" "node_modules"
  git_project "Elsewhere/app" "package.json" "node_modules"
  git_project "Code/private/app" "package.json" "node_modules"
  write_config "[scan]
dirs = ~/Code
[skip_paths]
extra = ~/Code/private
extra = ~/Code/app/skipped"

  local dir
  for dir in Elsewhere/app Code/private/app Code/app; do
    cd "${HOME}/${dir}"
    run_asimov hooks run
    [[ "$status" -eq 0 ]]
  done
  assert_only_excluded "${HOME}/Code/app/node_modules"
}

@test "hooks run: a project reached through a symlink still counts as inside home" {
  git_project "Code/app" "package.json" "node_modules"
  ln -s "$HOME" "${TEST_TEMP_DIR}.link"
  cd "${TEST_TEMP_DIR}.link/Code/app"
  run_asimov hooks run
  rm -f "${TEST_TEMP_DIR}.link"
  assert_only_excluded "${HOME}/Code/app/node_modules"
}

@test "hooks run: excludes a folder again after it was deleted and recreated" {
  git_project "Code/app" "package.json" "node_modules"
  cd "${HOME}/Code/app"
  run_asimov hooks run
  recreate_dir "${HOME}/Code/app/node_modules"
  run_asimov hooks run
  assert_only_excluded "${HOME}/Code/app/node_modules"
}

@test "hooks run: repeated runs do not grow the state files" {
  git_project "Code/app" "package.json" "node_modules"
  write_path_cache "${HOME}/Code/known/node_modules"
  cd "${HOME}/Code/app"
  run_asimov hooks run
  cat "${HOME}/.cache/asimov/excluded" "${HOME}/.cache/asimov/paths" > "${HOME}/before"
  assert_cached "${HOME}/Code/app/node_modules"
  assert_cached "${HOME}/Code/known/node_modules"
  run_asimov hooks run
  run_asimov hooks run
  diff "${HOME}/before" <(cat "${HOME}/.cache/asimov/excluded" "${HOME}/.cache/asimov/paths")
}

@test "hooks run: never creates the path cache, so the next normal run is a full scan" {
  git_project "Code/app" "package.json" "node_modules"
  create_project "Code/other" "package.json" "node_modules"
  cd "${HOME}/Code/app"
  run_asimov hooks run
  [[ ! -e "${HOME}/.cache/asimov/paths" ]]
  run_asimov
  assert_only_excluded "${HOME}/Code/app/node_modules" "${HOME}/Code/other/node_modules"
}

@test "hooks run: --dry-run and --no-write-cache" {
  git_project "Code/app" "package.json" "node_modules"
  write_config ""
  cd "${HOME}/Code/app"
  run_asimov hooks run --dry-run
  [[ "$output" == *"Would exclude: ${HOME}/Code/app/node_modules"* ]]
  [[ "$(count_exclusions)" -eq 0 ]]
  run_asimov hooks run --no-write-cache --quiet
  [[ -z "$output" ]]
  assert_only_excluded "${HOME}/Code/app/node_modules"
  [[ ! -e "${HOME}/.cache/asimov" ]]
}

@test "hooks run: a new install still gets marker files turned on" {
  git_project "Code/app" "package.json" "node_modules"
  cd "${HOME}/Code/app"
  run_asimov hooks run
  grep -A1 '\[markers\]' "${HOME}/.config/asimov/config" | grep -q 'enabled = true'
}

@test "hooks run: leaves a note for a run that is busy, and ignores a dead one" {
  git_project "Code/app" "package.json" "node_modules"
  cd "${HOME}/Code/app"
  mkdir -p "${HOME}/.cache/asimov"
  local lock
  lock="${HOME}/.cache/asimov/hook-$(printf '%s' "${HOME}/Code/app" | cksum | tr ' ' '-')"

  echo "$$" > "$lock"
  run_asimov hooks run
  [[ "$status" -eq 0 ]]
  [[ -e "${lock}.again" ]]
  [[ "$(count_exclusions)" -eq 0 ]]

  # A process id that no longer runs.
  bash -c 'echo $$' > "$lock"
  run_asimov hooks run
  assert_only_excluded "${HOME}/Code/app/node_modules"
  [[ ! -e "$lock" && ! -e "${lock}.again" ]]
}

@test "hooks run: looks again when asked to during a check" {
  git_project "Code/app" "package.json" "node_modules"
  cd "${HOME}/Code/app"
  # The first addexclusion plays a second command that ends during the check.
  mkdir -p "${HOME}/slow"
  cat > "${HOME}/slow/tmutil" <<STUB
#!/bin/bash
if [[ "\$1" == addexclusion && ! -e "\$HOME/late" ]]; then
  touch "\$HOME/late"
  mkdir -p "\$HOME/Code/app/web/node_modules"; touch "\$HOME/Code/app/web/package.json"
  ( cd "\$HOME/Code/app/web" && "${BATS_TEST_DIRNAME}/../bin/asimov" hooks run )
fi
exec "${BATS_TEST_DIRNAME}/bin/tmutil" "\$@"
STUB
  chmod +x "${HOME}/slow/tmutil"
  PATH="${HOME}/slow:$PATH" run_asimov hooks run
  [[ "$status" -eq 0 ]]
  assert_only_excluded "${HOME}/Code/app/node_modules" "${HOME}/Code/app/web/node_modules"
}

# =============================================================================
# hooks agent-run, and the plugin that calls it
# =============================================================================

# Write a hook event with folder $1 and shell command $2 to ~/event. Shaped like the
# events of Codex, with a null that a strict reader could trip over.
agent_event() {
  local command="${2//\\/\\\\}"
  command="${command//\"/\\\"}"
  printf '{"transcript_path":null,"cwd":"%s","tool_name":"Bash","tool_input":{"command":"%s"},"tool_response":"ok\\n"}' \
    "$1" "${command//$'\n'/\\n}" > "${HOME}/event"
}

# Run the check in the foreground, as the background run does it.
agent_run() {
  ASIMOV_HOOKS_DETACHED=1 run_asimov hooks agent-run "$@" < "${HOME}/event"
  [[ "$status" -eq 0 ]] || { echo "$output" >&2; return 1; }
}

# Add worktree $2 to repository $1, with the files that git writes.
add_worktree() {
  local meta
  meta="${HOME}/$1/.git/worktrees/$(basename "$2")"
  mkdir -p "$meta" "${HOME}/$2"
  echo "gitdir: ${meta}" > "${HOME}/$2/.git"
  echo "${HOME}/$2/.git" > "${meta}/gitdir"
  echo '../..' > "${meta}/commondir"
}

@test "hooks agent-run: checks the project of the agent's folder, and nothing else" {
  git_project "Code/app" "package.json" "node_modules"
  git_project "Code/other" "package.json" "node_modules"
  mkdir -p "${HOME}/Code/app/src"
  agent_event "${HOME}/Code/app/src" 'bash scripts/setup.sh'
  agent_run
  assert_only_excluded "${HOME}/Code/app/node_modules"
}

@test "hooks agent-run: checks every worktree of the repository, from any of them" {
  git_project "Code/app" "package.json" "node_modules"
  git_project "Code/other" "package.json" "node_modules"
  add_worktree "Code/app" "Code/app-x"
  create_project "Code/app-x" "package.json" "node_modules"
  add_worktree "Code/app" "Code/app-y"
  create_project "Code/app-y" "pyproject.toml" ".venv"
  # Removed without telling git.
  add_worktree "Code/app" "Code/gone"
  rm -r "${HOME}/Code/gone"

  local dir
  for dir in app app-x; do
    agent_event "${HOME}/Code/${dir}" 'make'
    agent_run --dry-run
    [[ "$output" == *"/Code/app/node_modules"* ]]
    [[ "$output" == *"/Code/app-x/node_modules"* ]]
    [[ "$output" == *"/Code/app-y/.venv"* ]]
    [[ "$output" != *"/Code/other/"* ]]
  done
}

@test "hooks agent-run: checks a project that the command names" {
  local name
  for name in app one two three four; do
    git_project "Code/${name}" "package.json" "node_modules"
  done
  touch "${HOME}/Code/three/setup.sh"
  agent_event "${HOME}/Code/app" "cd ../one && npm i; (cd \"${HOME}/Code/two\";npm i)
bash ~/Code/three/setup.sh --x=\$(id) 'no/such/file'"
  agent_run
  assert_only_excluded "${HOME}/Code/app/node_modules" "${HOME}/Code/one/node_modules" \
    "${HOME}/Code/two/node_modules" "${HOME}/Code/three/node_modules"
}

@test "hooks agent-run: uses the open folders when cwd is empty, as in Cursor" {
  git_project "Code/app" "package.json" "node_modules"
  git_project "Code/lib" "package.json" "node_modules"
  git_project "Code/other" "package.json" "node_modules"
  git_project "Code/third" "package.json" "node_modules"
  printf '{"cwd":"","workspace_roots":["%s","%s"],"tool_input":{"command":"cd ../third"}}' \
    "${HOME}/Code/app" "${HOME}/Code/lib" > "${HOME}/event"
  # Cursor starts the hook in the folder of the plugin.
  cd "${HOME}/Code/other"
  agent_run
  assert_only_excluded "${HOME}/Code/app/node_modules" "${HOME}/Code/lib/node_modules" \
    "${HOME}/Code/third/node_modules"
}

@test "hooks agent-run: outside git it looks two levels deep, and only in the agent's folder" {
  create_project "Code" "package.json" "node_modules"
  create_project "Code/app" "package.json" "node_modules"
  create_project "Code/app/deep" "package.json" "node_modules"
  create_project "Else" "package.json" "node_modules"
  agent_event "${HOME}/Code" "ls ${HOME}/Else"
  agent_run
  assert_only_excluded "${HOME}/Code/node_modules" "${HOME}/Code/app/node_modules"
}

@test "hooks agent-run: does nothing in the home folder, or with input it cannot read" {
  create_project "Code/app" "package.json" "node_modules"
  cd "${HOME}/Code/app"
  agent_event "$HOME" 'npm i'
  agent_run
  local input
  for input in '' 'not json' '[]' '{"cwd":5}' '{"workspace_roots":"x"}' '{"tool_input":{"command":"cd ."}}'; do
    printf '%s' "$input" > "${HOME}/event"
    agent_run
  done
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "hooks agent-run: returns before the check is done, in a process group of its own" {
  git_project "Code/app" "package.json" "node_modules"
  mkdir -p "${HOME}/slow"
  cat > "${HOME}/slow/tmutil" <<STUB
#!/bin/bash
ps -o pgid= -p \$\$ > "\$HOME/group"
while [[ ! -e "\$HOME/go" ]]; do sleep 0.05; done
exec "${BATS_TEST_DIRNAME}/bin/tmutil" "\$@"
STUB
  chmod +x "${HOME}/slow/tmutil"
  agent_event "${HOME}/Code/app" 'npm i'
  PATH="${HOME}/slow:$PATH" run_asimov hooks agent-run --quiet < "${HOME}/event"
  [[ "$status" -eq 0 && -z "$output" ]]
  [[ "$(count_exclusions)" -eq 0 ]]

  touch "${HOME}/go"
  local i
  for (( i = 0; i < 200; i++ )); do
    [[ "$(count_exclusions)" -eq 0 ]] || break
    sleep 0.05
  done
  assert_only_excluded "${HOME}/Code/app/node_modules"
  [[ "$(cat "${HOME}/group")" -ne "$(ps -o pgid= -p $$)" ]]
}

@test "plugin: its hooks pass the event to asimov, and stay silent without it" {
  local root="${BATS_TEST_DIRNAME}/.." event command
  [[ "$(plutil -extract plugins.0.source raw -o - "${root}/.claude-plugin/marketplace.json")" == ./plugins/asimov ]]
  plutil -convert xml1 -o /dev/null "${root}/plugins/asimov/.claude-plugin/plugin.json"

  stub_asimov
  for event in PostToolUse PostToolUseFailure; do
    command="$(plutil -extract "hooks.${event}.0.hooks.0.command" raw -o - "${root}/plugins/asimov/hooks/hooks.json")"
    rm -f "${HOME}/calls"
    run sh -c "$command" < /dev/null
    [[ "$status" -eq 0 && -z "$output" ]]
    [[ "$(cat "${HOME}/calls")" == *'|hooks agent-run --quiet' ]]
  done

  printf '#!/bin/sh\necho out; echo err >&2; exit 1\n' > "${HOME}/stub/asimov"
  run sh -c "$command" < /dev/null
  [[ "$status" -eq 0 && -z "$output" ]]
}

@test "plugin: the README shows the same command for a setup by hand" {
  local root="${BATS_TEST_DIRNAME}/.." command
  command="$(grep -m1 -o '"command": "PATH.*:"' "${root}/plugins/asimov/hooks/hooks.json")"
  [[ -n "$command" ]]
  # Claude Code and Codex share one block with two events, Cursor has two, Gemini one.
  [[ "$(grep -cF "$command" "${root}/README.md")" -eq 5 ]]
  [[ "$(grep -c '"command": ' "${root}/README.md")" -eq 5 ]]
}
