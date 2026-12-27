#!/usr/bin/env bats
#
# Caches moved with environment variables.

load test_helper

fixed_dirs_on() {
  mkdir -p "${HOME}/.config/asimov"
  printf '[fixed_dirs]\nenabled = true\n' > "${HOME}/.config/asimov/config"
}

@test "a run from a terminal remembers the variables for the scheduled run" {
  fixed_dirs_on
  ASIMOV_INTERACTIVE=1 OLLAMA_MODELS="${HOME}/my models" run_asimov
  mkdir -p "${HOME}/my models"

  run_asimov
  assert_excluded "${HOME}/my models"
}

@test "a run uses its own variables before the saved ones" {
  fixed_dirs_on
  ASIMOV_INTERACTIVE=1 OLLAMA_MODELS="${HOME}/saved" run_asimov
  mkdir -p "${HOME}/saved" "${HOME}/current"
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

@test "a variable that points at a personal folder is ignored, a folder inside it is not" {
  mkdir -p "${HOME}/Documents/models" "${HOME}/Pictures"
  fixed_dirs_on
  XDG_CACHE_HOME="${HOME}/Documents" HF_HUB_CACHE="${HOME}/Pictures/" OLLAMA_MODELS="${HOME}/Documents/models" run_asimov
  refute_excluded "${HOME}/Documents" || return 1
  refute_excluded "${HOME}/Pictures" || return 1
  assert_excluded "${HOME}/Documents/models"
}

@test "variables are ignored without [fixed_dirs] enabled" {
  mkdir -p "${HOME}/models"

  OLLAMA_MODELS="${HOME}/models" run_asimov
  refute_excluded "${HOME}/models"
}

@test "a variable can name the folder above the cache" {
  mkdir -p "${HOME}/elsewhere/cargo/registry" "${HOME}/elsewhere/cargo/bin"
  fixed_dirs_on
  CARGO_HOME="${HOME}/elsewhere/cargo" run_asimov
  assert_excluded "${HOME}/elsewhere/cargo/registry" || return 1
  refute_excluded "${HOME}/elsewhere/cargo" || return 1
  refute_excluded "${HOME}/elsewhere/cargo/bin"
}

@test "every variable in fixed-dirs.tsv finds the folder it moved" {
  # A new variable needs no test of its own. One run per variable would be slow, so
  # each gets a value of its own in a single run.
  local path vars var
  local -a expected=("${HOME}/.cache") assignments=()  # Asimov makes ~/.cache itself
  while IFS=$'\t' read -r path _ _ vars || [[ -n "$path" ]]; do
    [[ -z "$path" || "$path" == '#'* ]] && continue
    for var in $vars; do
      assignments+=("${var%%/*}=${HOME}/moved/${var%%/*}")
      mkdir -p "${HOME}/moved/${var}"
      expected+=("${HOME}/moved/${var}")
    done
  done < "${BATS_TEST_DIRNAME}/../data/fixed-dirs.tsv"
  [[ ${#assignments[@]} -gt 0 ]] || return 1
  fixed_dirs_on

  export "${assignments[@]}"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_only_excluded "${expected[@]}"
}

@test "fixed-dirs.tsv: a row with variables has a note, and only variable names" {
  # Without a note the variables end up in the wrong field.
  run awk -F'\t' '!/^#/ && NF > 3 && ($3 == "" || $4 !~ /^[A-Za-z_]+(\/[^ ]+)?( [A-Za-z_]+(\/[^ ]+)?)*$/)' \
    "${BATS_TEST_DIRNAME}/../data/fixed-dirs.tsv"
  [[ -z "$output" ]]
}
