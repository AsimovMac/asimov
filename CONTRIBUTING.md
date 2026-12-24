# Contributing to Asimov

Thanks for your interest in contributing! Asimov is a small, focused project and contributions of all sizes are welcome.

## Getting started

**Prerequisites:** macOS with [Homebrew](https://brew.sh) installed.

```sh
git clone https://github.com/AsimovMac/asimov.git
cd asimov
brew install bash bats-core shellcheck
```

Verify everything works:

```sh
make check
```

## Development workflow

| Command | What it does |
|---|---|
| `make help` | List available make targets with descriptions |
| `make test` | Run the [Bats](https://github.com/bats-core/bats-core) test suite |
| `make test-system-bash` | Run the suite under the macOS system bash (3.2) |
| `make lint` | Run [ShellCheck](https://www.shellcheck.net/) on all shell scripts |
| `make check` | Run both tests and linting |
| `make verify` | Maintainers: test the pushed commit under both bashes and report it to GitHub |
| `make version` | Print asimov version |
| `make exclusions` | List all paths excluded from Time Machine (requires sudo) |

To run a single test by name: `bats tests/behavior.bats --filter "substring of test name"` or `bats tests/cache.bats --filter "blind spot"`.

### Which bash your tests run under

`asimov` starts with `#!/usr/bin/env bash`, so it runs under whichever `bash` comes first on `PATH`. On macOS that is one of two very different things:

- `/bin/bash`, the system bash, still **3.2** because Apple froze it at the last GPLv2 release. This is what most users get.
- A **5.x** build from Homebrew, which is probably what *you* get.

They disagree on array and IFS semantics, so a change can pass locally and fail for users. Before opening a PR touching shell logic, run:

```sh
make test-system-bash        # or: make test BASH_BIN=/bin/bash
```

Bats itself always needs a newer bash (`brew install bash`): under 3.2 a failing `[[ ]]` that is not the last line of a test is ignored. `make test` stops if it finds only 3.2.

CI runs the full matrix (both macOS versions × both bash versions) on PRs from forks, so it will catch this either way, but the local target is faster than a round trip.

Tests can also run concurrently, which needs GNU parallel:

```sh
brew install parallel
make test BATS_JOBS=4
```

The main script supports `--help`, `--version`, `--dry-run`, `--verbose`, and `--quiet`; unknown options exit with an error.

## Adding a new dependency pattern

This is the most common type of contribution, and it needs no bash: sentinels live in a data file.

1. **Add a row** to [`data/sentinels.tsv`](data/sentinels.tsv) — one per pattern, fields separated by a **tab**.
2. **Run `make check`**. You do not write a test: one test reads the file and tries every row, with and without its sentinel. When a row fails, the output names it.
3. **New ecosystem?** Add the command that creates the folder to [`data/hook-tools.tsv`](data/hook-tools.tsv). A test fails when an ecosystem has none.
4. **Add a changelog entry** under the `[Unreleased]` section in [`CHANGELOG.md`](CHANGELOG.md).

**Example sentinel row** (`dir`, `sentinel`, `ecosystem`, `note`):

```tsv
.zig-cache	build.zig	zig	build cache
```

This means: exclude `.zig-cache/` only when `build.zig` exists in the same directory. Glob metacharacters are allowed in the sentinel, e.g. `DerivedData	*.xcodeproj`.

The same applies to global caches ([`data/fixed-dirs.tsv`](data/fixed-dirs.tsv)) and skipped directories ([`data/skip-paths.tsv`](data/skip-paths.tsv)). Paths in those two are **relative to the home directory** — write `.npm/_cacache`, not `~/.npm/_cacache`. One test also tries every row of `fixed-dirs.tsv`.

## Build it for everyone

If only your setup needs it, use the [config file](README.md#configuration). If a tool needs special code, first look for one general way that covers the others too.

## Commit conventions

This project uses [Conventional Commits](https://www.conventionalcommits.org/). Format your commits as:

```
type(scope): short description
```

**Types:** `feat`, `fix`, `docs`, `test`, `refactor`, `chore`, `build`, `ci`

**Examples:**

- `feat(sentinels): add Zig build cache exclusion`
- `fix: prevent duplicate exclusions on re-run`
- `test: add coverage for Go modules`
- `docs: update installation instructions`

## Pull requests

- Branch from `main` (the default branch).
- Keep PRs focused — one feature or fix per PR.
- Ensure `make check` passes before submitting.
- Update `CHANGELOG.md` for user-facing changes.

## Code style

- Bash/shell: **2-space indentation**, LF line endings, UTF-8.
- Enforced via [EditorConfig](.editorconfig) — most editors pick this up automatically.

## Project structure

```
bin/asimov              # Launcher: finds the library and data, then runs it
lib/asimov/
  bootstrap.sh          # Colours, constants, root and state-path resolution
  config.sh             # ~/.config/asimov/config
  data.sh               # Loaders for the data/ entities
  cache.sh              # ~/.cache/asimov state and the path cache
  scan.sh               # Which dirs to scan, and the find expression
  discover.sh           # Spotlight top-up on a cached run
  exclude.sh            # tmutil addexclusion, with its filters
  report.sh             # Usage, size formatting, run summary
  prune.sh              # The prune subcommand
  doctor.sh             # The doctor subcommand
  hooks.sh              # The hooks subcommand and its shell code
  main.sh               # Argument parsing and dispatch
data/
  sentinels.tsv         # Directory + sentinel pairs
  fixed-dirs.tsv        # Global tool caches, always excluded
  skip-paths.tsv        # Directories never descended into
  hook-tools.tsv        # Commands after which the shell hook checks a project
plugins/asimov/         # Plugin for coding agents. Raise its version when you change its hooks
.claude-plugin/         # Lists the plugin, so agents can install it from this repository
tests/
  sentinels.bats        # One test that tries every row of sentinels.tsv
  behavior.bats         # Tests for edge cases and general behavior
  cache.bats            # Tests for the path cache
  doctor.bats           # Tests for the doctor subcommand
  format.bats           # Unit tests for format_size_kb()
  hooks.bats            # Tests for the hooks subcommand (fish tests need fish)
  install.bats          # Tests for the installers and the uninstaller
  list.bats             # Tests for the list subcommand
  plist.bats            # Tests for the LaunchAgent plist
  root.bats             # Tests for runs as root, with a mock sudo
  verify.bats           # Tests for scripts/verify.sh
  test_helper.bash      # Shared setup/teardown and assertions
  bin/tmutil            # Mock tmutil for testing
  bin/mdfind            # Mock mdfind for testing
scripts/
  install.sh            # Local installation script
  install-remote.sh     # Curl-based remote installer
  uninstall.sh          # Uninstallation script
  verify.sh             # Tests a commit on your Mac and reports it to GitHub
Makefile                # Build targets (test, lint, check, install, uninstall)
```

Installed, the three top-level pieces land under one prefix: `<prefix>/bin/asimov`,
`<prefix>/libexec/asimov/` and `<prefix>/share/asimov/`. The launcher resolves its
own physical path (through symlinks, as Homebrew creates) and probes for both that
layout and the repo layout, so `./bin/asimov` works straight from a checkout.
`ASIMOV_LIB` and `ASIMOV_DATA` override the probe.

**Linting is whole-program.** `make lint` runs `shellcheck -x --source-path=. bin/asimov`,
which follows the `source` lines into every module. Running shellcheck on a module by
itself reports false "unused variable" and "referenced but not assigned" warnings,
because no single module is a complete program.

## Releasing (maintainers)

**The pipeline, end to end:**

1. **Develop** on a branch → **PR into `main`**. CI must pass. Contributors do not need to sign their commits.
2. **Merge** to `main`.
3. **`make release`** tags `vX.Y.Z` (signed) → GitHub Actions publishes the release + the `asimov-X.Y.Z.tar.gz` asset. The tests run on your Mac before the tag is made (`make release` runs `make verify`), not again on GitHub.
4. **Homebrew** autobumps `brew install asimov` on its own (~3h later). Nothing to do.

Version = SemVer: new feature → **minor**, bug fix → **patch**. Pre-releases: `make release-beta` (GitHub pre-release; Homebrew ignores it). Details below.

`main` is protected: PR required (squash merge, which GitHub signs), and two checks must pass:

- `shellcheck` runs on GitHub.
- `mac tests` comes from your Mac: push the branch, then run `make verify`. For a contributor's PR, read the code first, then `gh pr checkout <PR#> && make verify`. A new commit needs a new run.

GitHub's own Macs test macOS 15 and 26 every week and on PRs from forks. They do not block a merge, because GitHub often has no Mac free. The `Retry` workflow restarts jobs that never got a Mac, up to 5 attempts. To start a run by hand: `gh workflow run Tests`. The flow below respects all of that.

### One-time setup

Install signing keys (see [SSH-signed commits](#ssh-signed-commits-one-time-per-clone) below) in this clone: `make prep-release` and `make release` sign the release commit and the tag.

### Per-release flow

```sh
make prep-release VERSION=X.Y.Z              # branch, bump version, promote CHANGELOG, run check, commit
git push -u origin release/X.Y.Z
gh pr create --base main --fill --title "docs: release X.Y.Z"
make verify                                  # tests on your Mac, reports to GitHub
gh pr checks <PR#> --watch --fail-fast

gh pr merge <PR#> --squash --delete-branch
git checkout main && git pull --ff-only

make release                                 # signed tag + push (Actions publishes the GitHub release)
```

**Homebrew is homebrew-core, and it updates itself.** `asimov` is on Homebrew's autobump list, so BrewTestBot opens the version-bump PR automatically (~3h after a GitHub release) — there is **nothing to do** for a normal version release. Attempting `brew bump-formula-pr` for a version will fail with an autobump-exclusion error.

Only *metadata* changes (homepage, url org, license) and changes to the **install stanza**
need a manual PR against [homebrew-core](https://github.com/Homebrew/homebrew-core/blob/HEAD/Formula/a/asimov.rb) — edit the formula, `brew style Formula/a/asimov.rb`, then open the PR. The old `django23/homebrew-tap` is archived and no longer used.

**v0.12.0 needs a manual formula PR.** Up to v0.11.0 the repo had a single top-level
`asimov` script and the formula was `bin.install buildpath/"asimov"`. That file no longer
exists, so the autobump PR would fail to build. The install stanza has to move to the
three-piece layout in the same PR as the version bump:

```ruby
def install
  bin.install "bin/asimov"
  libexec.install "lib/asimov"
  pkgshare.install Dir["data/*"]
end
```

`libexec/asimov` and `share/asimov` land next to `bin/asimov` inside the cellar, and the
launcher resolves the `bin` symlink to its physical path before probing, so it finds both.
Open this PR yourself as soon as the GitHub release exists rather than waiting for
BrewTestBot; if the bot gets there first, push the install-stanza fix onto its PR.

If `gh pr create` fails with `Head sha can't be blank` (GraphQL indexing lag), retry once or fall back to the REST API:

```sh
gh api repos/AsimovMac/asimov/pulls -X POST \
  -f title="docs: release X.Y.Z" \
  -f head="release/X.Y.Z" -f base="main" \
  -f body="See CHANGELOG.md"
```

### Beta releases

Skip `prep-release` (no CHANGELOG promotion needed). Run `make release-beta` from any branch — it auto-increments the `-beta.N` suffix and marks the GitHub release as pre-release. Homebrew ignores pre-releases, so there's nothing else to do.

### If something goes wrong

**Tag already exists (duplicate from an earlier attempt).** Delete remote tag + release, prune locally, re-run:

```sh
gh release delete vX.Y.Z --yes --cleanup-tag
git fetch --prune --prune-tags origin
git tag -d vX.Y.Z 2>/dev/null || true
make release                                  # re-tags from current main
```

**CI fails on the release PR.** Fix locally, push to the PR branch, re-run `gh pr checks <PR#> --watch`. Don't merge until green.

**You merged the PR but `make release` aborts with "working tree not clean".** Run `git status` — you likely have a stray local file. `git stash` it and retry.

**`make prep-release` fails with "working tree not clean" but the dirty files ARE the release.** `prep-release` assumes the version bump comes first and the substantive changes follow. If your work is already uncommitted, do it manually: branch (`git checkout -b release/X.Y.Z`), commit your changes, then bump `ASIMOV_VERSION` in `asimov` and run the awk block from `scripts/prep-release.sh` against `CHANGELOG.md` to promote `[Unreleased]` and add the compare links. Run `make check`, commit, push, open the PR.

### SSH-signed commits (one-time per clone)

```sh
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_signing -N ""
gh auth refresh -s admin:ssh_signing_key
gh ssh-key add ~/.ssh/id_ed25519_signing.pub --type signing --title "$(hostname)"

git config user.email "$(gh api user --jq '.id')+$(gh api user --jq '.login')@users.noreply.github.com"
git config gpg.format ssh
git config user.signingkey ~/.ssh/id_ed25519_signing.pub
git config commit.gpgsign true
git config tag.gpgsign true

mkdir -p ~/.config/git
echo "$(git config user.email) $(awk '{print $1, $2}' ~/.ssh/id_ed25519_signing.pub)" >> ~/.config/git/allowed_signers
git config gpg.ssh.allowedSignersFile ~/.config/git/allowed_signers
```

## Questions?

Open an [issue](https://github.com/AsimovMac/asimov/issues) — happy to help.
