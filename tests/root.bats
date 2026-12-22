#!/usr/bin/env bats
#
# Tests for runs as root (drop_root, as_target_user): root rights are never used on
# anything in the user's home. Nothing here runs as root. become_root loads a copy of
# the library that answers "yes" to asimov_is_root, and tests/bin/sudo stands in for
# the switch back to the user.

load test_helper

# Make asimov believe it runs as root, started by the current user through sudo.
become_root() {
  local repo="${BATS_TEST_DIRNAME}/.." module
  export ASIMOV_LIB="${TEST_TEMP_DIR}/root lib" ASIMOV_DATA="${repo}/data"
  mkdir "$ASIMOV_LIB" "${TEST_TEMP_DIR}/root-bin"
  for module in "$repo"/lib/asimov/*.sh; do ln -s "$module" "$ASIMOV_LIB/"; done
  rm "${ASIMOV_LIB}/bootstrap.sh"
  cat > "${ASIMOV_LIB}/bootstrap.sh" <<SH
source "${repo}/lib/asimov/bootstrap.sh"
asimov_is_root() { [[ -z "\${ASIMOV_TEST_NOT_ROOT:-}" ]]; }
SH

  # The home of the sudo user, and a killall that leaves the real mds alone.
  printf '#!/bin/sh\necho "NFSHomeDirectory: %s"\n' "$HOME" > "${TEST_TEMP_DIR}/root-bin/dscl"
  printf '#!/bin/sh\n' > "${TEST_TEMP_DIR}/root-bin/killall"
  chmod +x "${TEST_TEMP_DIR}/root-bin/"*
  export PATH="${TEST_TEMP_DIR}/root-bin:${PATH}"

  SUDO_USER="$(id -un)"
  export SUDO_USER
  export ASIMOV_TEST_SUDO_LOG="${TEST_TEMP_DIR}/.sudo_log"
  : > "$ASIMOV_TEST_SUDO_LOG"
}

# A Spotlight plist and a cached project, with the cache folder closed to "root".
prepare_spotlight() {
  export ASIMOV_SPOTLIGHT_PLIST="${TEST_TEMP_DIR}/VolumeConfiguration.plist"
  plutil -create xml1 "$ASIMOV_SPOTLIGHT_PLIST"
  plutil -insert Exclusions -array "$ASIMOV_SPOTLIGHT_PLIST"
  mkdir -p "${HOME}/Code/App/node_modules"
  write_path_cache "${HOME}/Code/App/node_modules"
  CACHE="${HOME}/.cache/asimov"
  export ASIMOV_TEST_USER_DIR="$CACHE"
  chmod u-w "$CACHE"
}

# A file that only "root" can read and write.
prepare_root_only_file() {
  export ASIMOV_TEST_ROOT_ONLY="${TEST_TEMP_DIR}/root-only"
  echo "/secret" > "$ASIMOV_TEST_ROOT_ONLY"
}

# Usage: link_state <name>   (a symlink to the root-only file)
link_state() {
  chmod u+w "$CACHE"
  ln -sf "$ASIMOV_TEST_ROOT_ONLY" "${CACHE}/$1"
  chmod u-w "$CACHE"
}

exclusions() {
  plutil -extract Exclusions raw -o - "$ASIMOV_SPOTLIGHT_PLIST"
}

@test "a scan as root runs once as the user, with the arguments intact" {
  become_root
  mkdir -p "${HOME}/.cache"
  create_project "My Code/App" "package.json" "node_modules"
  create_project "Other/App" "package.json" "node_modules"

  run_asimov --full-scan "${HOME}/My Code"
  [[ "$status" -eq 0 ]] || { echo "$output"; return 1; }
  assert_excluded "${HOME}/My Code/App/node_modules" || return 1
  refute_excluded "${HOME}/Other/App/node_modules" || return 1
  [[ "$(wc -l < "$ASIMOV_TEST_SUDO_LOG" | tr -d ' ')" -eq 1 ]] || return 1
  [[ "$(cat "$ASIMOV_TEST_SUDO_LOG")" == "-n -H -u ${SUDO_USER} -- "* ]]
}

@test "a scan as root writes nothing in the home before it becomes the user" {
  become_root
  create_project "Code/App" "package.json" "node_modules"
  mkdir -p "${HOME}/.cache/asimov"
  export ASIMOV_TEST_USER_DIR="${HOME}/.cache/asimov"
  chmod u-w "$ASIMOV_TEST_USER_DIR"

  run_asimov
  chmod u+w "$ASIMOV_TEST_USER_DIR"
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" != *"not writable"* ]] || return 1
  assert_cached "${HOME}/Code/App/node_modules"
}

@test "a relative directory survives the switch to the user" {
  become_root
  create_project "Code/App" "package.json" "node_modules"
  cd "$HOME"
  run_asimov Code
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Code/App/node_modules"
}

@test "a run as root keeps the exit status" {
  become_root
  run_asimov "${HOME}/missing"
  [[ "$status" -eq 1 ]] || return 1

  printf '#!/bin/sh\nexit 42\n' > "${TEST_TEMP_DIR}/root-bin/sudo"
  chmod +x "${TEST_TEMP_DIR}/root-bin/sudo"
  run_asimov
  [[ "$status" -eq 42 ]]
}

@test "a run as root for a user with uid 0 does not restart, and leaves HOME alone" {
  become_root
  printf '#!/bin/sh\necho 0\n' > "${TEST_TEMP_DIR}/root-bin/id"
  chmod +x "${TEST_TEMP_DIR}/root-bin/id"
  create_project "Code/App" "package.json" "node_modules"

  run_asimov --dry-run --no-cache
  [[ ! -s "$ASIMOV_TEST_SUDO_LOG" ]] || return 1
  [[ "$output" != *"${HOME}/Code"* ]] || return 1
  [[ ! -e "${HOME}/.cache" && ! -e "${HOME}/.config" ]]
}

@test "a normal run never calls sudo" {
  export ASIMOV_TEST_SUDO_LOG="${TEST_TEMP_DIR}/.sudo_log"
  create_project "Code/App" "package.json" "node_modules"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ ! -e "$ASIMOV_TEST_SUDO_LOG" ]]
}

@test "spotlight as root adds and removes, and touches the cache only as the user" {
  become_root
  prepare_spotlight

  run_asimov spotlight
  [[ "$status" -eq 0 ]] || { echo "$output"; return 1; }
  [[ "$(exclusions)" -eq 1 ]] || return 1
  [[ "$(cat "${CACHE}/spotlight_applied")" == "${HOME}/Code/App/node_modules" ]] || return 1
  plutil -lint "${CACHE}/spotlight-VolumeConfiguration.plist.bak" || return 1

  run_asimov spotlight --remove
  chmod u+w "$CACHE"
  [[ "$status" -eq 0 ]] || { echo "$output"; return 1; }
  [[ "$(exclusions)" -eq 0 ]] || return 1
  [[ ! -s "${CACHE}/spotlight_applied" ]]
}

@test "spotlight as root replaces a symlinked backup file and leaves its target alone" {
  become_root
  prepare_spotlight
  prepare_root_only_file
  link_state spotlight-VolumeConfiguration.plist.bak

  run_asimov spotlight
  chmod u+w "$CACHE"
  [[ "$status" -eq 0 ]] || { echo "$output"; return 1; }
  [[ "$(cat "$ASIMOV_TEST_ROOT_ONLY")" == "/secret" ]] || return 1
  [[ ! -L "${CACHE}/spotlight-VolumeConfiguration.plist.bak" ]]
}

@test "spotlight as root does not read or write through a symlinked state file" {
  become_root
  prepare_spotlight
  prepare_root_only_file
  link_state spotlight_applied

  run_asimov spotlight
  [[ "$status" -eq 1 ]] || return 1
  [[ "$output" != *"/secret"* ]] || return 1
  [[ "$(exclusions)" -eq 0 ]] || return 1

  run_asimov spotlight --remove
  [[ "$status" -eq 1 ]] || return 1
  run_asimov spotlight --remove --dry-run
  chmod u+w "$CACHE"
  [[ "$output" != *"/secret"* ]] || return 1
  [[ "$(cat "$ASIMOV_TEST_ROOT_ONLY")" == "/secret" ]]
}

@test "spotlight as root does not read through a symlinked path cache" {
  become_root
  prepare_spotlight
  prepare_root_only_file
  mkdir "${TEST_TEMP_DIR}/secret-dir"
  echo "${TEST_TEMP_DIR}/secret-dir" > "$ASIMOV_TEST_ROOT_ONLY"
  link_state paths

  run_asimov spotlight --dry-run
  chmod u+w "$CACHE"
  [[ "$output" == *"not readable"* ]] || return 1
  [[ "$output" != *"secret-dir"* ]]
}

@test "spotlight ignores cache lines that would hide the home folder" {
  become_root
  prepare_spotlight
  chmod u+w "$CACHE"
  printf '%s\n' "/" "$HOME" "$(dirname "$HOME")" "relative" >> "${CACHE}/paths"
  run_asimov spotlight --dry-run
  chmod u+w "$CACHE"
  [[ "$output" == *"1 directories would be excluded"* ]] || return 1
  [[ "$output" == *"${HOME}/Code/App/node_modules"* ]]
}
