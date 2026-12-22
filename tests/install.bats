#!/usr/bin/env bats
#
# The installers and the uninstaller, against a throwaway HOME and PREFIX.
# launchctl is the mock in tests/bin; curl is the fake below.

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

@test "an installed asimov finds its library and data through symlinks" {
  # As Homebrew does it: a relative link on PATH, here to a second, absolute one.
  run_script install.sh
  mkdir "${TEST_TEMP_DIR}/linked"
  ln -s "${PREFIX}/bin/asimov" "${TEST_TEMP_DIR}/second"
  ln -s ../second "${TEST_TEMP_DIR}/linked/asimov"
  export PATH="${TEST_TEMP_DIR}/linked:$PATH"
  # shellcheck disable=SC2034 # read by run_asimov
  ASIMOV_CMD=("${ASIMOV_TEST_BASH:-bash}" "${TEST_TEMP_DIR}/linked/asimov")

  create_project "Code/app" "package.json" "node_modules"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_only_excluded "${HOME}/Code/app/node_modules" || return 1

  run_asimov doctor
  [[ "$output" == *"/prefix/share/asimov)"* ]] || return 1
  [[ "$output" == *"'asimov' on PATH is this one"* ]]
}

@test "an install with missing modules names each of them" {
  run_script install.sh
  rm "${PREFIX}/libexec/asimov/cache.sh" "${PREFIX}/libexec/asimov/main.sh"
  run "${ASIMOV_TEST_BASH:-bash}" "${PREFIX}/bin/asimov" --version
  [[ "$status" -eq 1 ]] || return 1
  [[ "$output" == *"missing module: "*"/prefix/libexec/asimov/cache.sh"* ]] || return 1
  [[ "$output" == *"missing module: "*"/prefix/libexec/asimov/main.sh"* ]] || return 1
  [[ "$output" == *"Reinstall asimov"* ]]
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

# Put a fake curl on PATH. It logs the URL, answers the latest-release lookup
# with v9.9.9, and serves $TARBALL as the download.
fake_curl() {
  export TARBALL="${TEST_TEMP_DIR}/asimov.tar.gz"
  export CURL_LOG="${TEST_TEMP_DIR}/curl.log"
  mkdir "${TEST_TEMP_DIR}/curl"
  cat > "${TEST_TEMP_DIR}/curl/curl" <<'STUB'
#!/bin/bash
out=""
while [[ $# -gt 1 ]]; do
  if [[ "$1" == "-o" ]]; then out="$2"; shift; fi
  shift
done
echo "$1" >> "$CURL_LOG"
case "$1" in
  */releases/latest) [[ -z "${OFFLINE:-}" ]] || exit 6
    printf '%s' "${LATEST_URL-https://github.com/AsimovMac/asimov/releases/tag/v9.9.9}" ;;
  *) cp "$TARBALL" "$out" ;;
esac
STUB
  chmod +x "${TEST_TEMP_DIR}/curl/curl"
  export PATH="${TEST_TEMP_DIR}/curl:${PATH}"
  mkdir "${TEST_TEMP_DIR}/asimov-9.9.9"
  cp -R "${SCRIPTS}/../bin" "${SCRIPTS}/../lib" "${SCRIPTS}/../data" \
    "${SCRIPTS}/../${LABEL}.plist" "${TEST_TEMP_DIR}/asimov-9.9.9/"
  pack_release
}

pack_release() {
  tar -czf "$TARBALL" -C "$TEST_TEMP_DIR" asimov-9.9.9
}

# Pipe the installer into bash, as the documented command does.
run_remote() {
  PLIST_FILE="${HOME}/Library/LaunchAgents/${LABEL}.plist"
  export ASIMOV_TEST_LAUNCHCTL_LOG="${TEST_TEMP_DIR}/launchctl.log"
  run "${ASIMOV_TEST_BASH:-bash}" < "${1:-${SCRIPTS}/install-remote.sh}"
}

refute_installed() {
  [[ "$status" -ne 0 ]] || return 1
  [[ "$output" == *"Nothing was installed"* ]] || return 1
  [[ ! -e "${HOME}/.local" && ! -e "$PLIST_FILE" && ! -e "$ASIMOV_TEST_LAUNCHCTL_LOG" ]]
}

@test "remote install installs and schedules the latest release" {
  fake_curl
  run_remote
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(tail -1 "$CURL_LOG")" == "https://codeload.github.com/AsimovMac/asimov/tar.gz/v9.9.9" ]] || return 1
  "${HOME}/.local/bin/asimov" --version || return 1
  [[ "$(plutil -extract Program raw "$PLIST_FILE")" == "${HOME}/.local/bin/asimov" ]] || return 1
  grep -Fxq "load ${PLIST_FILE}" "$ASIMOV_TEST_LAUNCHCTL_LOG"
}

@test "remote install with ASIMOV_REF skips the release lookup" {
  fake_curl
  export ASIMOV_REF=main
  run_remote
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(< "$CURL_LOG")" == "https://codeload.github.com/AsimovMac/asimov/tar.gz/main" ]]
}

@test "remote install stops when GitHub is not reachable or has no release" {
  fake_curl
  OFFLINE=1 run_remote
  refute_installed || return 1
  [[ "$output" == *"cannot reach GitHub"* ]] || return 1
  LATEST_URL="https://github.com/AsimovMac/asimov/releases" run_remote
  refute_installed || return 1
  [[ "$output" == *"did not name a latest release"* ]]
}

@test "remote install stops on a cut-off archive" {
  fake_curl
  head -c 20000 "$TARBALL" > "${TARBALL}.part"
  mv "${TARBALL}.part" "$TARBALL"
  run_remote
  refute_installed || return 1
  [[ "$output" == *"not a complete archive"* ]]
}

@test "remote install stops when the archive misses an expected file" {
  fake_curl
  rm "${TEST_TEMP_DIR}/asimov-9.9.9/${LABEL}.plist"
  pack_release
  run_remote
  refute_installed || return 1
  [[ "$output" == *"has no ${LABEL}.plist"* ]]
}

@test "a cut-off remote installer runs nothing" {
  fake_curl
  sed '$d' "${SCRIPTS}/install-remote.sh" > "${TEST_TEMP_DIR}/cut.sh"
  run_remote "${TEST_TEMP_DIR}/cut.sh"
  [[ ! -e "$CURL_LOG" && ! -e "${HOME}/.local" ]]
}
