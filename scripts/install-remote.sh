#!/usr/bin/env bash
#
# Install the latest asimov release from GitHub without cloning the repo.
# Installs to ~/.local and sets up a launchd schedule.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/AsimovMac/asimov/main/scripts/install-remote.sh | bash
#
# Install a specific ref (a beta tag, or main) — fetch the installer AND the files
# it downloads from the same ref:
#   curl -fsSL https://raw.githubusercontent.com/AsimovMac/asimov/v0.9.0-beta.1/scripts/install-remote.sh \
#     | ASIMOV_REF=v0.9.0-beta.1 bash

set -euo pipefail

REPO="${ASIMOV_REPO:-AsimovMac/asimov}"
PREFIX="${HOME}/.local"
BIN_DIR="${PREFIX}/bin"
LIBEXEC_DIR="${PREFIX}/libexec/asimov"
SHARE_DIR="${PREFIX}/share/asimov"
PLIST_LABEL="com.stevegrunwell.asimov"
PLIST_DIR="${HOME}/Library/LaunchAgents"
PLIST_FILE="${PLIST_DIR}/${PLIST_LABEL}.plist"

fail() {
    echo "asimov: $1 Nothing was installed." >&2
    exit 1
}

# Called on the last line, so a cut-off download of this script runs nothing.
main() {
    ref="${ASIMOV_REF:-}"
    if [[ -z "$ref" ]]; then
        # GitHub redirects this page to the newest stable release: no API, token or jq.
        latest="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/${REPO}/releases/latest")" ||
            fail "cannot reach GitHub to find the latest release. Check your connection and try again."
        ref="${latest##*/releases/tag/}"
        [[ "$ref" != "$latest" && -n "$ref" ]] || fail "GitHub did not name a latest release for ${REPO}."
    fi

    printf '\033[0;36mInstalling asimov (%s)...\033[0m\n' "$ref"

    # Asimov is a launcher plus a library and data files, so this fetches the whole
    # tree rather than a single script. All three land under one prefix: the launcher
    # locates the other two by walking up from its own physical path.
    workdir="$(mktemp -d)"
    trap 'rm -rf "$workdir"' EXIT

    curl -fsSL -o "${workdir}/asimov.tar.gz" "https://codeload.github.com/${REPO}/tar.gz/${ref}" ||
        fail "download of ${ref} failed."
    tar -xzf "${workdir}/asimov.tar.gz" -C "$workdir" ||
        fail "the download is not a complete archive. Try again."
    src="$(find "$workdir" -mindepth 1 -maxdepth 1 -type d | head -1)"
    for file in bin/asimov lib/asimov/main.sh data/sentinels.tsv "${PLIST_LABEL}.plist"; do
        [[ -s "${src}/${file}" ]] || fail "the download of ${ref} has no ${file}."
    done

    mkdir -p "$BIN_DIR" "$LIBEXEC_DIR" "$SHARE_DIR" "$PLIST_DIR"
    install -m 0755 "${src}/bin/asimov" "${BIN_DIR}/asimov"
    # Clear the old library and data first: a module or data file dropped in a later
    # release must not survive as a stale leftover.
    rm -rf "${LIBEXEC_DIR:?}" "${SHARE_DIR:?}"
    mkdir -p "$LIBEXEC_DIR" "$SHARE_DIR"
    cp -a "${src}/lib/asimov/." "${LIBEXEC_DIR}/"
    cp -a "${src}/data/." "${SHARE_DIR}/"

    # Rewrite the Program path
    sed "s|/usr/local/bin/asimov|${BIN_DIR}/asimov|" "${src}/${PLIST_LABEL}.plist" > "$PLIST_FILE"

    # Migrate: remove the legacy fork agent (label renamed django23 -> stevegrunwell in v0.10.0)
    if grep -q com.django23.asimov < <(launchctl list 2>/dev/null); then
        launchctl remove com.django23.asimov 2>/dev/null || true
    fi

    # Unload existing daemon if present
    if grep -q "$PLIST_LABEL" < <(launchctl list 2>/dev/null); then
        launchctl unload "$PLIST_FILE" 2>/dev/null || true
    fi

    # Load the daemon
    launchctl load "$PLIST_FILE"

    printf '\n\033[0;32mInstalled!\033[0m\n'
    printf '  Binary: %s/asimov\n' "$BIN_DIR"
    printf '  Library: %s\n' "$LIBEXEC_DIR"
    printf '  Data: %s\n' "$SHARE_DIR"
    printf '  Schedule: every 15 minutes (launchd)\n'
    printf '\n'

    # Check if ~/.local/bin is in PATH
    if ! grep -Fxq "$BIN_DIR" < <(tr ':' '\n' <<< "$PATH"); then
        printf '\033[0;33mNote:\033[0m %s is not in your PATH.\n' "$BIN_DIR"
        printf 'Add this to your shell profile (~/.zshrc or ~/.bashrc):\n'
        # shellcheck disable=SC2016
        printf '\n  export PATH="%s:$PATH"\n\n' "$BIN_DIR"
    fi

    printf 'Run now: %s/asimov\n' "$BIN_DIR"
    printf 'Uninstall:\n'
    printf '  rm "%s/asimov"\n' "$BIN_DIR"
    printf '  rm -rf "%s" "%s"\n' "$LIBEXEC_DIR" "$SHARE_DIR"
    printf '  launchctl unload "%s"\n' "$PLIST_FILE"
    printf '  rm "%s"\n' "$PLIST_FILE"
}

main
