#!/usr/bin/env bash
#
# Run lint and the whole suite under both bashes on this Mac, then report the
# result to GitHub as the "mac tests" status of the current commit. The `main`
# ruleset requires that status. Needs a clean tree, a pushed commit, and gh with
# write access to the repository.

set -Eeu -o pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

sha="$(git rev-parse HEAD)"

# The status is about the commit, so what is tested must be exactly the commit.
require_commit_unchanged() {
    if [[ -n "$(git status --porcelain)" || "$(git rev-parse HEAD)" != "$sha" ]]; then
        echo "verify.sh: $1" >&2
        exit 1
    fi
}

require_commit_unchanged "working tree not clean, commit first"
if ! gh api "repos/{owner}/{repo}/commits/${sha}" --silent; then
    echo "verify.sh: cannot find ${sha} on GitHub, push it first" >&2
    exit 1
fi

logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT

rest=()
for file in tests/*.bats; do
    case "$file" in
        tests/behavior.bats | tests/cache.bats) ;;
        *) rest+=("$file") ;;
    esac
done

names=()
pids=()
start() {
    names+=("$1")
    "${@:2}" >"${logs}/$1" 2>&1 &
    pids+=("$!")
}

echo "Testing ${sha} (about a minute)..."
start lint make --no-print-directory lint
# The two slowest files get a process of their own.
for kind in system homebrew; do
    bin=/bin/bash
    [[ "$kind" == system ]] || bin="$(brew --prefix)/bin/bash"
    start "${kind}-behavior" env BASH_BIN="$bin" scripts/test.sh tests/behavior.bats
    start "${kind}-cache" env BASH_BIN="$bin" scripts/test.sh tests/cache.bats
    start "${kind}-rest" env BASH_BIN="$bin" scripts/test.sh "${rest[@]}"
done

state=success
for i in "${!pids[@]}"; do
    if wait "${pids[$i]}"; then
        echo "✓ ${names[$i]}"
    else
        state=failure
        echo "✗ ${names[$i]}"
        grep -v '^ok ' "${logs}/${names[$i]}" || true
    fi
done

require_commit_unchanged "files changed during the tests, nothing reported"
gh api "repos/{owner}/{repo}/statuses/${sha}" --silent \
    -f state="$state" -f context="mac tests" \
    -f description="macOS $(sw_vers -productVersion), system and Homebrew bash"
echo "Reported to GitHub: ${state}"
[[ "$state" == success ]]
