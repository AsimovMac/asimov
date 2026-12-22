#!/usr/bin/env bats
#
# Tests for `asimov spotlight`: excluding cached dependency directories from Spotlight.
#
# Writing the Spotlight Privacy list needs root, and Bats never runs as root. So the
# root-only write path is exercised by calling its helpers directly against a fixture
# plist (plutil has no such restriction on ordinary files). The command-level tests
# cover what is reachable unprivileged: the sudo requirement, the --dry-run preview,
# and the --remove guard.

load test_helper

# Write a Spotlight-style plist fixture with the given Exclusions entries and point
# the command at it via ASIMOV_SPOTLIGHT_PLIST. Prints the fixture path.
write_spotlight_fixture() {
  local plist="${TEST_TEMP_DIR}/VolumeConfiguration.plist" path
  plutil -create xml1 "$plist"
  plutil -insert Exclusions -array "$plist"
  local i=0
  for path in "$@"; do
    plutil -insert "Exclusions.${i}" -string "$path" "$plist"
    i=$((i + 1))
  done
  export ASIMOV_SPOTLIGHT_PLIST="$plist"
  printf '%s\n' "$plist"
}

# Load the plist helpers without running the rest of asimov.
load_spotlight_functions() {
  local lib="${BATS_TEST_DIRNAME}/../lib/asimov/spotlight.sh"
  msg_warn() { :; }
  # Read by the sourced library.
  # shellcheck disable=SC2034
  ASIMOV_RUN_AS=
  eval "$(awk '/^as_target_user\(\)/,/^}/' "${lib%/*}/bootstrap.sh")"
  eval "$(awk '/^read_state\(\)/,/^}/; /^write_state\(\)/,/^}/' "${lib%/*}/cache.sh")"
  eval "$(awk '/^spotlight_count\(\)/,/^}/; /^spotlight_has\(\)/,/^}/; /^spotlight_plist_entries\(\)/,/^}/; /^spotlight_add_paths\(\)/,/^}/; /^spotlight_remove_paths\(\)/,/^}/' "$lib")"
}

@test "spotlight without root refuses, names sudo, and leaves the plist alone" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov --quiet
  plist="$(write_spotlight_fixture)"
  before="$(cat "$plist")"

  run_asimov spotlight
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"root-only"* ]]
  [[ "$output" == *"sudo asimov spotlight"* ]]
  [[ "$(cat "$plist")" == "$before" ]]
}

@test "spotlight --remove without root refuses and names the sudo command" {
  plist="$(write_spotlight_fixture)"
  run_asimov spotlight --remove
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"sudo asimov spotlight --remove"* ]]
}

@test "spotlight --dry-run previews cached directories without requiring root" {
  create_project "Code/Project-A" "package.json" "node_modules"
  create_project "Code/Project-B" "composer.json" "vendor"
  run_asimov --quiet
  plist="$(write_spotlight_fixture)"

  run_asimov spotlight --dry-run
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"2 directories would be excluded from Spotlight"* ]]
  [[ "$output" == *"${HOME}/Code/Project-A/node_modules"* ]]
  [[ "$output" == *"${HOME}/Code/Project-B/vendor"* ]]
}

@test "spotlight --dry-run writes no state" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov --quiet
  write_spotlight_fixture >/dev/null
  run_asimov spotlight --dry-run
  [[ ! -s "${HOME}/.cache/asimov/spotlight_applied" ]]
}

@test "spotlight with no cache says to run asimov first" {
  write_spotlight_fixture >/dev/null
  run_asimov spotlight --dry-run
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Run asimov first"* ]]
}

@test "spotlight --dry-run skips directories that no longer exist" {
  create_project "Code/Gone" "package.json" "node_modules"
  run_asimov --quiet
  rm -rf "${HOME}/Code/Gone"
  write_spotlight_fixture >/dev/null
  run_asimov spotlight --dry-run
  [[ "$output" != *"Gone"* ]]
}

@test "spotlight --dry-run --remove with nothing recorded says so" {
  write_spotlight_fixture >/dev/null
  run_asimov spotlight --dry-run --remove
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Nothing to undo"* ]]
}

@test "spotlight --dry-run --remove lists what Asimov recorded" {
  write_spotlight_fixture >/dev/null
  mkdir -p "${HOME}/.cache/asimov"
  printf '%s\n' "/Users/example/Code/A/node_modules" > "${HOME}/.cache/asimov/spotlight_applied"
  run_asimov spotlight --dry-run --remove
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"1 Spotlight exclusions added by Asimov would be removed"* ]]
  [[ "$output" == *"/Users/example/Code/A/node_modules"* ]]
}

@test "--remove is rejected outside the spotlight command" {
  run_asimov --remove
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"--remove applies to 'asimov spotlight' only"* ]]
}

@test "spotlight adds missing paths, creates the array, and records each insert" {
  load_spotlight_functions
  local dir="${TEST_TEMP_DIR}/fixture"
  mkdir -p "$dir"
  plist="${dir}/VolumeConfiguration.plist"
  plutil -create xml1 "$plist"
  state="${dir}/spotlight_applied"
  : > "$state"

  spotlight_add_paths "$plist" "/Users/x/A/node_modules
/Users/x/B/vendor" "$state"
  [[ "$SPOTLIGHT_ADDED" -eq 2 ]]
  [[ "$SPOTLIGHT_FAILED" -eq 0 ]]
  [[ "$(plutil -extract Exclusions raw -o - "$plist")" -eq 2 ]]
  [[ "$(cat "$state")" == *"/Users/x/A/node_modules"* ]]
  [[ "$(cat "$state")" == *"/Users/x/B/vendor"* ]]
}

@test "spotlight skips paths already in the Spotlight list and does not record them" {
  load_spotlight_functions
  local dir="${TEST_TEMP_DIR}/fixture"
  mkdir -p "$dir"
  plist="$(write_spotlight_fixture "/Users/x/Existing/node_modules")"
  state="${dir}/spotlight_applied"
  : > "$state"

  spotlight_add_paths "$plist" "/Users/x/Existing/node_modules
/Users/x/New/vendor" "$state"
  [[ "$SPOTLIGHT_ADDED" -eq 1 ]]
  [[ "$(plutil -extract Exclusions raw -o - "$plist")" -eq 2 ]]
  if grep -Fxq "/Users/x/Existing/node_modules" "$state"; then return 1; fi
  grep -Fxq "/Users/x/New/vendor" "$state"
}

@test "spotlight --remove deletes only recorded entries and keeps the rest" {
  load_spotlight_functions
  local dir="${TEST_TEMP_DIR}/fixture"
  mkdir -p "$dir"
  plist="$(write_spotlight_fixture "/Users/x/Mine/node_modules" "/Users/x/Theirs" "/Users/x/Also/vendor")"
  state="${dir}/spotlight_applied"
  printf '%s\n' "/Users/x/Mine/node_modules" "/Users/x/Also/vendor" > "$state"

  spotlight_remove_paths "$plist" "$state"
  [[ "$SPOTLIGHT_REMOVED" -eq 2 ]]
  [[ "$SPOTLIGHT_FAILED" -eq 0 ]]
  entries="$(spotlight_plist_entries "$plist")"
  [[ "$entries" == "/Users/x/Theirs" ]]
  [[ ! -s "$state" ]]
}

@test "spotlight --dry-run survives a cache whose last path no longer exists" {
  create_project "Code/Live" "package.json" "node_modules"
  run_asimov --quiet
  printf '%s\n' "${HOME}/zzz-gone/node_modules" >> "${HOME}/.cache/asimov/paths"
  write_spotlight_fixture >/dev/null
  run_asimov spotlight --dry-run
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Live/node_modules"* ]]
}

@test "spotlight_has finds an entry in a very long list" {
  load_spotlight_functions
  list="$(seq 1 20000 | sed 's|^|/Users/x/Code/project-|')"
  spotlight_has "$list" "/Users/x/Code/project-2"
  ! spotlight_has "$list" "/Users/x/Code/project-"
}

@test "spotlight --remove leaves the record alone when the plist is unreadable" {
  load_spotlight_functions
  msg_error() { :; }
  local dir="${TEST_TEMP_DIR}/fixture"
  mkdir -p "$dir"
  plist="${dir}/bad.plist"
  echo "not a plist" > "$plist"
  state="${dir}/spotlight_applied"
  printf '%s\n' "/Users/x/A/node_modules" > "$state"
  spotlight_remove_paths "$plist" "$state"
  [[ "$SPOTLIGHT_FAILED" -eq 1 ]]
  [[ "$(cat "$state")" == "/Users/x/A/node_modules" ]]
}

@test "spotlight --dry-run without root says the preview is an approximation" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov --quiet
  plist="$(write_spotlight_fixture)"
  chmod 000 "$plist"
  run_asimov spotlight --dry-run
  chmod 600 "$plist"
  [[ "$output" == *"only an approximation"* ]]
  [[ "$output" == *"sudo asimov spotlight --dry-run"* ]]
}

@test "spotlight rejects a directory argument" {
  mkdir -p "${HOME}/Code"
  run_asimov spotlight --dry-run "${HOME}/Code"
  [[ "$status" -eq 1 ]] || return 1
  [[ "$output" == *"takes no directory"* ]]
}

@test "a root run works for the sudo user, not the console user" {
  eval "$(awk '/^asimov_target_user\(\)/,/^}/' "${BATS_TEST_DIRNAME}/../lib/asimov/bootstrap.sh")"
  [[ "$(SUDO_USER=someone-else asimov_target_user)" == "someone-else" ]] || return 1
  # sudo from a root shell names nobody useful, so it falls back to the console user.
  [[ "$(SUDO_USER=root asimov_target_user)" == "$(SUDO_USER='' asimov_target_user)" ]]
}

@test "a failed backup changes nothing and mentions Full Disk Access" {
  local lib="${BATS_TEST_DIRNAME}/../lib/asimov"
  eval "$(awk '/^spotlight_backup_plist\(\)/,/^}/' "${lib}/spotlight.sh")"
  ensure_cache_dir() { :; }
  write_state() { cat; }
  msg_error() { echo "$*"; }
  msg_hint() { echo "$*"; }
  ASIMOV_CACHE_DIR="$TEST_TEMP_DIR" run spotlight_backup_plist "${TEST_TEMP_DIR}/missing.plist"
  [[ "$status" -eq 1 ]] || return 1
  [[ "$output" == *"Nothing was changed"* ]] || return 1
  [[ "$output" == *"Full Disk Access"* ]]
}
