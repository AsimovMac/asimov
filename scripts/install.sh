#!/usr/bin/env bash

# Install Asimov as a launchd daemon.
#
# @author  Steve Grunwell
# @license MIT

# Stop on a failed copy, so a schedule is never pointed at a missing binary.
set -e

# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/vars"

# Verify that the launcher is executable.
chmod +x "${DIR}/bin/asimov"

# Copy the launcher, the library, and the data files under the prefix.
printf '\033[0;36mInstalling to %s\033[0m\n' "${BIN}"
mkdir -p "$(dirname "${BIN}")" "${LIBEXEC}" "${SHARE}"
cp -a "${DIR}/bin/asimov" "${BIN}"
cp -a "${DIR}/lib/asimov/." "${LIBEXEC}/"
cp -a "${DIR}/data/." "${SHARE}/"

# The default prefix takes the schedule over; any other prefix leaves an existing one alone.
if [[ "${PREFIX}" != "/usr/local" ]] && other_schedule; then
  printf '\n\033[0;32mInstalled %s.\033[0m\n' "${BIN}"
  printf 'NOT scheduled: the existing schedule runs another asimov. Uninstall that one first to schedule this one.\n'
  exit 0
fi

# Migrate: remove the legacy fork agent (label renamed django23 -> stevegrunwell in v0.10.0).
if launchctl list | grep -q com.django23.asimov; then
  printf '\n\033[0;36mRemoving legacy com.django23.asimov agent\033[0m\n'
  launchctl remove com.django23.asimov 2>/dev/null || true
fi

# Under sudo, launchctl talks to root, but the schedule belongs to the user.
# shellcheck disable=SC2016 # the printed commands are for the user to expand
if [[ "$(id -u)" -eq 0 ]]; then
  # Drop a root schedule that an older `sudo make install` loaded.
  launchctl remove "${PLIST%.plist}" 2>/dev/null || true
  printf '\n\033[0;33mFiles installed, but NOT scheduled: the schedule cannot be set up with sudo.\033[0m\n'
  printf 'To schedule it, run these as yourself (without sudo), from the clone:\n\n'
  printf '  mkdir -p ~/Library/LaunchAgents\n'
  printf '  sed "s|/usr/local/bin/asimov|%s|" %s > ~/Library/LaunchAgents/%s\n' "${BIN}" "${PLIST}" "${PLIST}"
  printf '  launchctl bootout gui/$(id -u)/%s 2>/dev/null\n' "${PLIST%.plist}"
  printf '  launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/%s\n' "${PLIST}"
  exit 0
fi

# launchd only reloads agents from ~/Library/LaunchAgents at login.
mkdir -p "$(dirname "${PLIST_FILE}")"
sed "s|/usr/local/bin/asimov|${BIN}|" "${DIR}/${PLIST}" > "${PLIST_FILE}"

# Ensure daemon is not already loaded (older installs loaded it from the clone).
if launchctl list | grep -q "${PLIST%.plist}"; then
  printf '\n\033[0;36mUnloading current instance of %s\033[0m\n' "${PLIST}"
  launchctl unload "${PLIST_FILE}" 2>/dev/null || true
fi

# Load the .plist file.
launchctl load "${PLIST_FILE}"
printf '\n\033[0;32mAsimov daemon has been loaded!\033[0m\n'

# Run Asimov for the first time.
printf '\nRun Asimov immediately with \033[0;35m%s\033[0m\n' "${BIN}"
