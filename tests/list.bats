#!/usr/bin/env bats
#
# `asimov list`: the directories Asimov keeps out of Time Machine backups.

load test_helper
bats_require_minimum_version 1.5.0

# Run list with stdout and stderr apart: stdout must hold paths only.
run_list() {
  run --separate-stderr "${ASIMOV_CMD[@]}" list
}

@test "list prints what a run excluded, one path per line, and changes nothing" {
  create_project "Code/web app" "package.json" "node_modules"
  create_project "Code/api" "composer.json" "vendor"
  run_asimov
  local before
  before="$(cat "$ASIMOV_TEST_EXCLUSIONS" "${HOME}"/.cache/asimov/*)"

  run_list
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == "${HOME}/Code/api/vendor"$'\n'"${HOME}/Code/web app/node_modules" ]] || return 1
  [[ -z "$stderr" ]] || return 1
  [[ "$(cat "$ASIMOV_TEST_EXCLUSIONS" "${HOME}"/.cache/asimov/*)" == "$before" ]]
}

@test "list still knows everything after a full scan that found it all excluded" {
  create_project "Code/api" "composer.json" "vendor"
  mkdir -p "${HOME}/build-cache"
  write_config "[fixed_dirs]
extra = ~/build-cache"
  run_asimov
  # Spotlight reports both, so the full scan writes neither to the state again.
  export ASIMOV_TEST_MDFIND_RESULTS="$ASIMOV_TEST_EXCLUSIONS"
  run_asimov --full-scan

  run_list
  [[ "$output" == "${HOME}/Code/api/vendor"$'\n'"${HOME}/build-cache" ]]
}

@test "list leaves out a directory Time Machine backs up again" {
  create_project "Code/api" "composer.json" "vendor"
  create_project "Code/web" "package.json" "node_modules"
  run_asimov
  tmutil removeexclusion "${HOME}/Code/api/vendor" 2>/dev/null \
    || sed -i '' '\|Code/api/vendor$|d' "$ASIMOV_TEST_EXCLUSIONS"

  run_list
  [[ "$output" == "${HOME}/Code/web/node_modules" ]]
}

@test "list names an outer directory once, and an excluded one inside a directory that is not" {
  mkdir -p "${HOME}/Code/a/vendor/x/node_modules" "${HOME}/Code/b/vendor/x/node_modules"
  write_path_cache "${HOME}/Code/a/vendor" "${HOME}/Code/a/vendor/x/node_modules" \
    "${HOME}/Code/b/vendor" "${HOME}/Code/b/vendor/x/node_modules"
  printf '%s\n' "${HOME}/Code/a/vendor" "${HOME}/Code/b/vendor/x/node_modules" > "$ASIMOV_TEST_EXCLUSIONS"

  run_list
  [[ "$output" == "${HOME}/Code/a/vendor"$'\n'"${HOME}/Code/b/vendor/x/node_modules" ]]
}

@test "list before the first run prints a hint on stderr and writes no files" {
  run_list
  [[ "$status" -eq 0 && -z "$output" ]] || return 1
  [[ "$stderr" == *"Run 'asimov' first"* ]] || return 1
  [[ ! -e "${HOME}/.cache" && ! -e "${HOME}/.config" ]]
}

@test "list fails when tmutil cannot read exclusions" {
  create_project "Code/api" "composer.json" "vendor"
  run_asimov
  export ASIMOV_TEST_TMUTIL_ISEXCLUDED_FAIL=1
  run_list
  [[ "$status" -eq 1 && -z "$output" ]] || return 1
  [[ "$stderr" == *"asimov doctor"* ]]
}

@test "list skips directories tmutil will not report on, and says so" {
  create_project "Code/aaa" "package.json" "node_modules"
  create_project "Code/api" "composer.json" "vendor"
  create_project "Code/mid" "package.json" "node_modules"
  create_project "Code/web" "package.json" "node_modules"
  run_asimov
  export ASIMOV_TEST_TMUTIL_PROTECTED_PATHS="${TEST_TEMP_DIR}/.tmutil_protected_paths"
  # The first one too: tmutil then prints no status at all.
  printf '%s\n' "${HOME}/Code/aaa/node_modules" "${HOME}/Code/mid/node_modules" \
    > "$ASIMOV_TEST_TMUTIL_PROTECTED_PATHS"

  run_list
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == "${HOME}/Code/api/vendor"$'\n'"${HOME}/Code/web/node_modules" ]] || return 1
  [[ "$stderr" == *"Left out 2 directories"* ]]
}

@test "a directory that can be neither read nor written is reported, not called read-only" {
  create_project "Code/api" "composer.json" "vendor"
  export ASIMOV_TEST_TMUTIL_PROTECTED_PATHS="${TEST_TEMP_DIR}/.tmutil_protected_paths"
  printf '%s\n' "${HOME}/Code/api/vendor" > "$ASIMOV_TEST_TMUTIL_PROTECTED_PATHS"
  chmod 000 "${HOME}/Code/api/vendor"

  run_asimov
  local scan_output="$output"
  run "${ASIMOV_CMD[@]}" doctor
  chmod 755 "${HOME}/Code/api/vendor"

  [[ "$scan_output" == *"failed to exclude"* ]] || return 1
  [[ "$scan_output" != *"read-only"* ]] || return 1
  [[ "$output" == *"could not exclude these directories"* ]]
}
