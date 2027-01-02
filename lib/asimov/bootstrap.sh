#!/usr/bin/env bash
# shellcheck shell=bash
#
# Runtime setup shared by every command: colours, size constants, temp files,
# and resolution of the root directory and the state-file paths hanging off it.
#
# Sourced by bin/asimov before any other module. Defines functions and scalar
# constants only; nothing here runs work.

# Named constants for size formatting.
readonly ASIMOV_KB_PER_MB=1024
readonly ASIMOV_KB_PER_GB=1048576

# Disable colours when stdout is not a terminal (e.g. launchd, pipes, redirects).
if [[ -t 1 ]]; then
    readonly ASIMOV_COLOR_INFO=$'\033[0;36m'
    readonly ASIMOV_COLOR_SUCCESS=$'\033[0;32m'
    readonly ASIMOV_COLOR_DIM=$'\033[0;90m'
    readonly ASIMOV_COLOR_RESET=$'\033[0m'
else
    readonly ASIMOV_COLOR_INFO=''
    readonly ASIMOV_COLOR_SUCCESS=''
    readonly ASIMOV_COLOR_DIM=''
    readonly ASIMOV_COLOR_RESET=''
fi

# Diagnostics go to stderr, which is redirected apart from stdout, so they get
# their own colours, gated on stderr's own terminal check.
if [[ -t 2 ]]; then
    readonly ASIMOV_ERR_ERROR=$'\033[0;31m'
    readonly ASIMOV_ERR_WARN=$'\033[0;33m'
    readonly ASIMOV_ERR_DIM=$'\033[0;90m'
    readonly ASIMOV_ERR_RESET=$'\033[0m'
else
    readonly ASIMOV_ERR_ERROR=''
    readonly ASIMOV_ERR_WARN=''
    readonly ASIMOV_ERR_DIM=''
    readonly ASIMOV_ERR_RESET=''
fi

# Red error line on stderr. The caller's text is printed as is, after the marker.
msg_error() {
    printf '%s✗ %s%s\n' "$ASIMOV_ERR_ERROR" "$1" "$ASIMOV_ERR_RESET" >&2
}

# Yellow warning line on stderr. Not silenced by --quiet here: callers decide.
msg_warn() {
    printf '%s⚠ %s%s\n' "$ASIMOV_ERR_WARN" "$1" "$ASIMOV_ERR_RESET" >&2
}

# Dim, indented continuation line for the error or warning above it.
msg_hint() {
    printf '%s  %s%s\n' "$ASIMOV_ERR_DIM" "$1" "$ASIMOV_ERR_RESET" >&2
}

# Time Machine's system preferences, home of the "sticky" path exclusion list
# (tmutil addexclusion -p). Overridable so tests can point at a fixture.
readonly ASIMOV_TM_PLIST="${ASIMOV_TM_PLIST:-/Library/Preferences/com.apple.TimeMachine.plist}"

# Spotlight's Privacy list (`asimov spotlight`). Root-only. Overridable for tests.
readonly ASIMOV_SPOTLIGHT_PLIST="${ASIMOV_SPOTLIGHT_PLIST:-/System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist}"

# Print a dim timestamped debug line when --verbose is set.
# Uses bash's built-in $SECONDS variable (auto-increments from 0 at script start).
# Output goes to stderr so it stays visible even when stdout is redirected
# (e.g. inside discover_new_paths_via_mdfind whose stdout is captured to a file).
verbose_timing() {
    [[ -n "$ASIMOV_VERBOSE" ]] || return 0
    printf '%s  [%ds] %s%s\n' "$ASIMOV_ERR_DIM" "$SECONDS" "$1" "$ASIMOV_ERR_RESET" >&2
}

# Print the user a root run works for: whoever ran sudo, else the console user.
# Prints nothing when unknown.
# /usr/bin/stat because a Homebrew GNU stat on PATH takes different flags.
asimov_target_user() {
    if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
        printf '%s\n' "$SUDO_USER"
        return 0
    fi
    /usr/bin/stat -f '%Su' /dev/console 2>/dev/null || true
}

# Print the home folder of user $1, or nothing when the account cannot be read.
# dscl prints a value that contains a space on a line of its own, indented by one.
user_home() {
    dscl . -read "/Users/$1" NFSHomeDirectory 2>/dev/null \
        | sed -n -e 's/^NFSHomeDirectory: //p' -e 's/^ //p' || true
}

asimov_is_root() {
    [[ "$EUID" -eq 0 ]]
}

# Give up root rights for everything in the target user's home. A process of that
# user can put a symlink or hard link at any path there, so root must not write to
# it, and no check before the write closes that race. Called with the command line,
# before anything is read or created.
#
# Every command except `spotlight` restarts as the user and never returns here.
# `spotlight` needs root for the system plist, so it goes on as root, with
# ASIMOV_RUN_AS set for as_target_user. ASIMOV_RUN_AS is empty when not root, and
# when there is no user to work for: root then works in its own home.
drop_root() {
    ASIMOV_RUN_AS=
    asimov_is_root || return 0

    # Root's TMPDIR can point into the user's folders, and the user cannot use root's.
    unset TMPDIR

    local user uid=0
    user="$(asimov_target_user)"
    [[ -n "$user" ]] && uid="$(id -u "$user" 2>/dev/null || echo 0)"
    # Uid 0 under any name is root itself. Restarting as that would never end.
    if [[ "$uid" -eq 0 ]]; then
        # sudo on macOS keeps the caller's HOME.
        export HOME=~root
        return 0
    fi
    ASIMOV_RUN_AS="$user"

    # The user may not be able to read root's working directory, and find then
    # finds nothing. Only a relative directory argument needs it.
    [[ -n "$ASIMOV_SCAN_DIR" && "$ASIMOV_SCAN_DIR" != /* ]] || cd /

    [[ "$ASIMOV_COMMAND" == spotlight ]] && return 0
    # $BASH, not the shebang: keep the interpreter this run already has. sudo clears
    # the environment, so the two overrides go along by name.
    exec sudo -n -H -u "$user" -- /usr/bin/env \
        "ASIMOV_LIB=${ASIMOV_LIB}" "ASIMOV_DATA=${ASIMOV_DATA}" "$BASH" "$ASIMOV_SELF" "$@"
}

# Run a command with the rights of the user a root run works for (see drop_root).
as_target_user() {
    if [[ -n "$ASIMOV_RUN_AS" ]]; then
        sudo -n -u "$ASIMOV_RUN_AS" -- "$@"
    else
        "$@"
    fi
}

# Resolve the root directory to scan: the home of the user this run works for.
resolve_asimov_root() {
    local root_dir=""
    if [[ -n "$ASIMOV_RUN_AS" ]]; then
        root_dir="$(user_home "$ASIMOV_RUN_AS")"
    fi
    echo "${root_dir:-$HOME}"
}

# Create the temp folder of this run, with the files that track excluded sizes and
# pre-existing exclusions, and remove it on exit. Called once, before any command
# runs. Every other temp file goes in the same folder and needs no cleanup.
#
# Temp files hold the full home-directory layout, so the umask in bin/asimov keeps
# them private (0600/0700).
#
# bash 3.2 runs the EXIT trap with status 0 after an unbound variable, so a run
# counts as a success only when asimov_main got to the end.
init_temp_files() {
    ASIMOV_TMP="$(mktemp -d)"
    ASIMOV_SIZE_LOG="${ASIMOV_TMP}/sizes"
    ASIMOV_EXCLUDED_CACHE="${ASIMOV_TMP}/excluded"
    ASIMOV_PATH_CACHE_TMP=""
    trap 'asimov_status=$?
        [[ -n "${ASIMOV_FINISHED:-}" || $asimov_status -ne 0 ]] || asimov_status=1
        rm -rf "$ASIMOV_TMP" "$ASIMOV_PATH_CACHE_TMP"
        exit $asimov_status' EXIT
    : > "$ASIMOV_SIZE_LOG"
    : > "$ASIMOV_EXCLUDED_CACHE"
}

# Resolve ASIMOV_ROOT and every path derived from it.
#
# Scalars only: `readonly ARRAY=(...)` inside a function is *local* under bash 3.2
# (the version macOS ships) and global under bash 5, so arrays are assigned by the
# data loaders at file scope instead.
init_root_paths() {
    ASIMOV_ROOT="$(resolve_asimov_root)"
    readonly ASIMOV_ROOT
    readonly ASIMOV_CACHE_DIR="${ASIMOV_ROOT}/.cache/asimov"
    readonly ASIMOV_EXCLUDED_STATE="${ASIMOV_CACHE_DIR}/excluded"
    readonly ASIMOV_ENV_STATE="${ASIMOV_CACHE_DIR}/env"
    readonly ASIMOV_FAILED_STATE="${ASIMOV_CACHE_DIR}/failed"
    readonly ASIMOV_DEEP_SEARCH="${ASIMOV_CACHE_DIR}/deep_search"
    readonly ASIMOV_BLIND_SPOTS="${ASIMOV_CACHE_DIR}/blind_spots"
    readonly ASIMOV_PATH_CACHE="${ASIMOV_CACHE_DIR}/paths"
    readonly ASIMOV_SPOTLIGHT_STATE="${ASIMOV_CACHE_DIR}/spotlight_applied"
    readonly ASIMOV_CONFIG_FILE="${ASIMOV_ROOT}/.config/asimov/config"
}
