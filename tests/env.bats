#!/usr/bin/env bats
#
# Caches moved with environment variables.

load test_helper

# Turn the built-in folders on, with [env] source = $1 when one is given.
fixed_dirs_on() {
  mkdir -p "${HOME}/.config/asimov"
  printf '[fixed_dirs]\nenabled = true\n' > "${HOME}/.config/asimov/config"
  [[ -z "${1:-}" ]] || printf '[env]\nsource = %s\n' "$1" >> "${HOME}/.config/asimov/config"
}

# Export the given assignments in the login shell.
shell_exports() {
  printf 'export %s\n' "$@" > "$ASIMOV_TEST_SHELL_ENV"
}

@test "a run from a terminal remembers the variables for the scheduled run" {
  fixed_dirs_on
  ASIMOV_INTERACTIVE=1 OLLAMA_MODELS="${HOME}/my models" run_asimov
  mkdir -p "${HOME}/my models"

  run_asimov
  assert_excluded "${HOME}/my models"
}

@test "a run uses its own variables before the saved ones" {
  mkdir -p "${HOME}/saved" "${HOME}/current"
  fixed_dirs_on
  ASIMOV_INTERACTIVE=1 OLLAMA_MODELS="${HOME}/saved" run_asimov --dry-run
  OLLAMA_MODELS="${HOME}/current" run_asimov

  assert_excluded "${HOME}/current" || return 1
  refute_excluded "${HOME}/saved"
}

@test "only a run from a terminal replaces what is saved" {
  fixed_dirs_on
  ASIMOV_INTERACTIVE=1 OLLAMA_MODELS="${HOME}/models" run_asimov
  OLLAMA_MODELS="${HOME}/other" run_asimov
  [[ "$(cat "${HOME}/.cache/asimov/env")" == "OLLAMA_MODELS=${HOME}/models" ]] || return 1

  # The variable is gone from the terminal, so it is forgotten.
  ASIMOV_INTERACTIVE=1 run_asimov
  [[ -z "$(cat "${HOME}/.cache/asimov/env")" ]]
}

@test "--dry-run and doctor save nothing" {
  fixed_dirs_on
  ASIMOV_INTERACTIVE=1 OLLAMA_MODELS="${HOME}/models" run_asimov --dry-run
  [[ ! -e "${HOME}/.cache/asimov/env" ]] || return 1
  ASIMOV_INTERACTIVE=1 OLLAMA_MODELS="${HOME}/models" run "${ASIMOV_CMD[@]}" doctor
  [[ ! -e "${HOME}/.cache/asimov/env" ]] || return 1
  [[ "$output" == *"has not seen your variables yet"* ]]
}

@test "the shell is not asked unless [env] source = shell" {
  mkdir -p "${HOME}/models"
  fixed_dirs_on
  shell_exports "OLLAMA_MODELS=${HOME}/models"

  run_asimov
  refute_excluded "${HOME}/models"
}

@test "source = shell reads the login shell on every run" {
  mkdir -p "${HOME}/elsewhere/cargo/registry" "${HOME}/second"
  fixed_dirs_on shell
  shell_exports "CARGO_HOME=${HOME}/elsewhere/cargo"
  run_asimov
  assert_excluded "${HOME}/elsewhere/cargo/registry" || return 1

  shell_exports "OLLAMA_MODELS=${HOME}/second"
  echo 'echo "welcome back"' >> "$ASIMOV_TEST_SHELL_ENV"
  run_asimov
  assert_excluded "${HOME}/second"
}

@test "source = off ignores the variables" {
  mkdir -p "${HOME}/models"
  fixed_dirs_on off

  OLLAMA_MODELS="${HOME}/models" run_asimov
  refute_excluded "${HOME}/models"
}

@test "a variable that points at the home folder or above it is ignored" {
  fixed_dirs_on

  OLLAMA_MODELS="${HOME}/" XDG_CACHE_HOME=/ UV_CACHE_DIR=relative/path run_asimov
  refute_excluded "${HOME}" || return 1
  refute_excluded "${HOME}/" || return 1
  refute_excluded "/" || return 1

  # The same folder under another name.
  ln -s "$HOME" "${TEST_TEMP_DIR}/home-link"
  OLLAMA_MODELS="${HOME}/." XDG_CACHE_HOME="/${HOME}" UV_CACHE_DIR="${TEST_TEMP_DIR}/home-link" run_asimov
  refute_excluded "${HOME}/." || return 1
  refute_excluded "/${HOME}" || return 1
  refute_excluded "${TEST_TEMP_DIR}/home-link"
}

@test "variables are ignored without [fixed_dirs] enabled" {
  mkdir -p "${HOME}/models"

  OLLAMA_MODELS="${HOME}/models" run_asimov
  refute_excluded "${HOME}/models"
}

@test "a shell that cannot be read does not stop the run, and doctor says so" {
  create_project "Code/api" "composer.json" "vendor"
  fixed_dirs_on shell
  export SHELL="${HOME}/no-such-shell"

  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Code/api/vendor" || return 1
  run "${ASIMOV_CMD[@]}" doctor
  [[ "$output" == *"could not read the variables of your login shell"* ]]
}

@test "a process left behind by a startup file does not hold up the run" {
  mkdir -p "${HOME}/models"
  fixed_dirs_on shell
  shell_exports "OLLAMA_MODELS=${HOME}/models"
  # Without 3>&-, Bats itself waits for it.
  echo 'sleep 20 3>&- &' >> "$ASIMOV_TEST_SHELL_ENV"

  local start=$SECONDS
  run_asimov
  assert_excluded "${HOME}/models" || return 1
  [[ $((SECONDS - start)) -lt 15 ]]
}

@test "a startup file that hangs is stopped after the timeout" {
  fixed_dirs_on shell
  echo 'sleep 20' > "$ASIMOV_TEST_SHELL_ENV"

  local start=$SECONDS
  ASIMOV_SHELL_TIMEOUT=1 run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ $((SECONDS - start)) -lt 15 ]]
}

@test "env-dirs.tsv: every row names a variable, a relative path and a tool" {
  run awk -F'\t' '!/^#/ && NF && ($1 !~ /^[A-Za-z_]+$/ || $2 == "" || $2 ~ /^[\/~]/ || $3 == "")' \
    "${BATS_TEST_DIRNAME}/../data/env-dirs.tsv"
  [[ -z "$output" ]]
}
