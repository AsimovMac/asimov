#!/usr/bin/env bats
#
# scripts/install.sh and scripts/uninstall.sh, against a throwaway HOME and
# PREFIX. launchctl is the mock in tests/bin.

load test_helper

SCRIPTS="${BATS_TEST_DIRNAME}/../scripts"
LABEL='com.stevegrunwell.asimov'

run_script() {
  PLIST_FILE="${HOME}/Library/LaunchAgents/${LABEL}.plist"
  export PREFIX="${TEST_TEMP_DIR}/prefix"
  export ASIMOV_TEST_LAUNCHCTL_LOG="${TEST_TEMP_DIR}/launchctl.log"
  run "${SCRIPTS}/$1"
}

@test "install puts the plist in LaunchAgents, pointing at the installed binary" {
  run_script install.sh
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(plutil -extract Program raw "$PLIST_FILE")" == "${PREFIX}/bin/asimov" ]] || return 1
  grep -Fxq "load ${PLIST_FILE}" "$ASIMOV_TEST_LAUNCHCTL_LOG"
}

@test "install over a loaded schedule unloads it before loading" {
  run_script install.sh
  rm "$ASIMOV_TEST_LAUNCHCTL_LOG"
  export ASIMOV_TEST_LAUNCHCTL_LOADED="$LABEL"
  run_script install.sh
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(grep -E '^(un)?load ' "$ASIMOV_TEST_LAUNCHCTL_LOG")" == "unload ${PLIST_FILE}"$'\n'"load ${PLIST_FILE}" ]]
}

@test "PREFIX= install leaves the schedule of another install alone" {
  write_launch_agent "$LABEL"
  run_script install.sh
  [[ "$status" -eq 0 ]] || return 1
  [[ -x "${PREFIX}/bin/asimov" ]] || return 1
  [[ "$(plutil -extract Program raw "$PLIST_FILE")" == "/usr/local/bin/asimov" ]] || return 1
  [[ "$output" == *"NOT scheduled"* ]] || return 1
  [[ ! -e "$ASIMOV_TEST_LAUNCHCTL_LOG" ]]
}

@test "PREFIX= install leaves a schedule loaded from a clone alone" {
  export ASIMOV_TEST_LAUNCHCTL_LOADED="$LABEL"
  run_script install.sh
  [[ "$status" -eq 0 ]] || return 1
  [[ ! -e "$PLIST_FILE" ]] || return 1
  [[ "$(< "$ASIMOV_TEST_LAUNCHCTL_LOG")" == "list" ]]
}

@test "install as root writes no plist and says how to schedule" {
  mkdir "${TEST_TEMP_DIR}/root"
  printf '#!/bin/sh\necho 0\n' > "${TEST_TEMP_DIR}/root/id"
  chmod +x "${TEST_TEMP_DIR}/root/id"
  PATH="${TEST_TEMP_DIR}/root:${PATH}" run_script install.sh
  [[ "$status" -eq 0 ]] || return 1
  [[ ! -e "$PLIST_FILE" ]] || return 1
  [[ "$output" == *"NOT scheduled"* ]]
}

@test "uninstall removes the plist and the schedule by label" {
  run_script install.sh
  export ASIMOV_TEST_LAUNCHCTL_LOADED="$LABEL"
  run_script uninstall.sh
  [[ "$status" -eq 0 ]] || return 1
  [[ ! -e "$PLIST_FILE" ]] || return 1
  grep -Fxq "remove ${LABEL}" "$ASIMOV_TEST_LAUNCHCTL_LOG"
}

@test "PREFIX= uninstall leaves the schedule of another install alone" {
  write_launch_agent "$LABEL"
  export ASIMOV_TEST_LAUNCHCTL_LOADED="$LABEL"
  run_script install.sh
  run_script uninstall.sh
  [[ "$status" -eq 0 ]] || return 1
  [[ ! -e "${PREFIX}/bin/asimov" ]] || return 1
  [[ -f "$PLIST_FILE" ]] || return 1
  [[ ! -e "$ASIMOV_TEST_LAUNCHCTL_LOG" ]]
}

@test "make refuses the removed NAME= option" {
  run make -C "${SCRIPTS}/.." uninstall NAME=asimov2 PREFIX="${TEST_TEMP_DIR}/prefix"
  [[ "$status" -ne 0 ]] || return 1
  [[ "$output" == *"use PREFIX="* ]]
}
