#!/usr/bin/env bash

# Uninstall Asimov.
#
# @author  Steve Grunwell
# @license MIT

# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/vars"

printf '\n\033[0;36mRemoving command %s\033[0m\n' "${BIN}"
[[ -f ${BIN} ]] && rm "${BIN}"

# The library and data files installed alongside it.
[[ -d ${LIBEXEC} ]] && rm -rf "${LIBEXEC}"
[[ -d ${SHARE} ]] && rm -rf "${SHARE}"

if other_schedule; then
  printf '\n\033[0;32m%s has been uninstalled.\033[0m The schedule runs another asimov and stays.\n' "${BIN}"
  exit 0
fi

# Remove the legacy fork agent too (label renamed django23 -> stevegrunwell in v0.10.0).
if launchctl list | grep -q com.django23.asimov; then
  launchctl remove com.django23.asimov 2>/dev/null || true
fi

# By label, so it also stops a schedule that an older install loaded from a clone.
if launchctl list | grep -q "${PLIST%.plist}"; then
  printf '\n\033[0;36mUnloading current instance of %s\033[0m\n' "${PLIST}"
  launchctl remove "${PLIST%.plist}" 2>/dev/null || true
fi
rm -f "${PLIST_FILE}"

# Under sudo, launchctl above only saw root's jobs.
# shellcheck disable=SC2016 # the printed commands are for the user to expand
if [[ "$(id -u)" -eq 0 ]]; then
  printf '\n\033[0;33mIf your schedule is still loaded, run without sudo:\033[0m\n'
  printf '  launchctl bootout gui/$(id -u)/%s\n' "${PLIST%.plist}"
  printf '  rm -f ~/Library/LaunchAgents/%s\n' "${PLIST}"
fi

printf '\n\033[0;32mAsimov has been successfully uninstalled.\033[0m\n'
