# Upgrading Asimov

## To v0.14.0

If you do not use `[fixed_dirs] enabled = true` or `[app_caches] enabled = true`, nothing changes.
Update the way you installed Asimov:

```sh
brew update && brew upgrade asimov   # Homebrew
curl -fsSL https://raw.githubusercontent.com/AsimovMac/asimov/main/scripts/install-remote.sh | bash   # curl
git pull && make install             # source, from the clone
```

### If you use `[fixed_dirs] enabled = true`

The next run leaves out more folders. See them first with `asimov --dry-run`. Most are pure
downloads, but these hold something you set up yourself:

| Folder | What you do again after you restore a backup |
| --- | --- |
| iPhone simulators, Android emulators | Create them, and put your test apps and data back |
| VS Code and Cursor extensions | Install them, or let Settings Sync do it |
| nvm, pyenv and mise versions | Install the versions and your global packages |

To keep one of these in your backups, remove `enabled = true` and list the folders you do want to
leave out with `extra`. Did a run already exclude it? Then undo that too:

```sh
tmutil removeexclusion ~/.vscode/extensions
```

### If you use `[app_caches] enabled = true`

The next run also leaves out aerial wallpaper videos, the speech models of dictation apps, and
the downloads of Zed and Adobe video apps. Your recordings and transcripts stay in your backups.

## To v0.13.0

There is nothing to migrate: your config, cache and schedule keep working. Update, then let
`doctor` check the result:

```sh
brew update && brew upgrade asimov   # Homebrew
curl -fsSL https://raw.githubusercontent.com/AsimovMac/asimov/main/scripts/install-remote.sh | bash   # curl
git pull && make install             # source, from the clone; repairs the schedule too

asimov doctor
```

### What changes by itself

- **The first run can take a few minutes longer.** Asimov now notices folders that were
  deleted and recreated, for example by `npm install`, and excludes them again.
- **More global caches, if you use `[fixed_dirs] enabled = true`.** The next run also excludes
  the caches of rustup, Cargo, Dart, pnpm and Bun, and the Android SDK. To choose for
  yourself, remove `enabled = true` and list the folders you want with `extra`.
- **A `[fixed_dirs] extra` path can be a pattern.** If it contains `*`, `?` or `[` and does not
  exist exactly as written, Asimov reads it as a glob.
- **A run as root works as you.** `sudo asimov`, or a schedule that runs as root, restarts itself
  as your own user. Folders that only root can write to are no longer excluded. Use
  `sudo tmutil addexclusion <folder>` for those.
- **`asimov ~/Code` does not write the cache any more.** If that is the only way you run Asimov,
  every run is a full scan of that folder. Set `dirs = ~/Code` under `[scan]` in your config and
  run plain `asimov` to keep it fast.
- **Errors start with `✗` and warnings with `⚠`.** Only relevant if a script reads them. The
  text after the marker is the same.

### What `doctor` may tell you now

It lists folders that the last run found but could not exclude. Most are in `~/Desktop`,
`~/Documents` or `~/Downloads`, which macOS closes off for a scheduled run. Run `asimov` once
from a terminal with Full Disk Access.

It finds a schedule that runs as root, for example from `sudo brew services start asimov`, and
prints the commands to move it to your own user.

### New, if you want it

- **Marker files (recommended).** Asimov can leave out every folder with a valid `CACHEDIR.TAG`,
  which many tools write into their caches, or with a `.nobackup` file that you create. New
  installs have this on. Yours stays as it was until you add this to `~/.config/asimov/config`:

  ```ini
  [markers]
  enabled = true
  ```

  Then run `asimov --full-scan` once. `asimov --dry-run --full-scan` shows first what would change.
- `[app_caches] enabled = true` leaves the caches of Electron apps, Chromium browsers and
  Spotify out of your backups.
- `[scan] dirs` scans only the folders you list, instead of all of home.
- `[cache] read = false` makes every run a full scan.
- `asimov list` shows which folders are kept out of your backups.
- `sudo asimov spotlight` hides dependency folders from Spotlight. `--remove` undoes it. Run
  that before you uninstall Asimov, because the Spotlight list stays when Asimov is gone.

An exclusion stays until you remove it, also after you switch an option off. `asimov prune`
prints the commands for app caches. For any other folder, use `tmutil removeexclusion <folder>`.

## To v0.10.0 from v0.3.0 (the original `stevegrunwell/asimov`)

Most people upgrading are coming from `0.3.0`, the version Homebrew shipped for years.
It upgrades cleanly, but three leftovers can outlive it. Work through this in order.

**Before you start: don't run `asimov` to check your version.** v0.3.0 parses no
arguments at all — it ignores `--version`, `--help`, and every subcommand, and goes
straight to scanning and writing Time Machine exclusions. Read the version out of the
file instead:

```sh
grep -m1 -E '@version|ASIMOV_VERSION=' "$(command -v asimov)"
```

### 1. Stop the schedule before you uninstall

Uninstalling first leaves the LaunchAgent behind with nothing to run:

```sh
brew services stop asimov
launchctl bootout gui/$(id -u)/homebrew.mxcl.asimov 2>/dev/null
rm -f ~/Library/LaunchAgents/homebrew.mxcl.asimov.plist
```

### 2. Replace the binary

```sh
brew uninstall asimov
brew install asimov
```

If `brew uninstall` reports `Permission denied @ apply2files`, the old cellar files are
owned by another user — Homebrew prints the `sudo` command to force it, and that is safe
here.

### 3. Clear the old cache

v0.10.0 keeps state in `~/.cache/asimov/`. If anything ever ran Asimov as root, those
files are root-owned and unreadable by you:

```sh
rm -rf ~/.cache/asimov
```

v0.10.0 and earlier crashed outright on this with a bare `Permission denied`. Current
versions warn and carry on, but clearing it is still the fix.

### 4. Check the result

`doctor` exists only in current versions, so it comes last — there is nothing to run
before the new binary is in place:

```sh
asimov doctor
```

It reports a shadowed binary, a leftover schedule, an unreadable cache, and a bad config,
and exits non-zero if it finds any. If it prints usage errors or starts a scan instead,
an old binary is still first on your `PATH` — `doctor` names the one it found.

### One thing that isn't broken

Asimov is a one-shot scan, not a daemon. After `brew services start asimov`, `ps aux |
grep asimov` finding nothing is expected: it scans, excludes, and exits. To confirm it is
actually scheduled, use `asimov doctor`.

## To v0.10.0 (from the `django23/asimov` fork)

`0.10.0` folds the fork's work (v0.4.0–v0.8.0, plus a `v0.9.0-beta` round) back into
the original project, now homed at [`AsimovMac/asimov`](https://github.com/AsimovMac/asimov)
(transferred from `stevegrunwell/asimov`, which now redirects there). It also **reverts
the LaunchAgent label** from `com.django23.asimov` back to the original `com.stevegrunwell.asimov`.

The installers remove the old `com.django23.asimov` agent for you. If you want to
migrate by hand, unload the fork's agent first so you don't end up with two daily jobs:

```sh
launchctl bootout gui/$(id -u)/com.django23.asimov 2>/dev/null
rm ~/Library/LaunchAgents/com.django23.asimov.plist 2>/dev/null
```

Then install v0.10.0:

```sh
curl -fsSL https://raw.githubusercontent.com/AsimovMac/asimov/main/scripts/install-remote.sh | bash
```

Your `~/.config/asimov/config` and `~/.cache/asimov/` are unaffected.

## To v0.5.0 from v0.4.x

v0.5.0 is a breaking release. Here's what changed:

### 1. Fixed directories are now opt-in

Global cache directories (`~/.cache`, `~/.gradle/caches`, etc.) are no longer excluded by default. To restore the previous behavior, create a config file:

```sh
mkdir -p ~/.config/asimov
cat > ~/.config/asimov/config << 'EOF'
[fixed_dirs]
enabled = true
EOF
```

### 2. LaunchAgent label changed

The plist label changed from `com.stevegrunwell.asimov` to `com.django23.asimov`. If upgrading a manual install, unload the old agent first:

```sh
launchctl unload ~/Library/LaunchAgents/com.stevegrunwell.asimov.plist 2>/dev/null
make install
```

Homebrew users: `brew upgrade` handles this automatically.

### 3. Output changes

- "Already excluded, skipping" messages are now hidden by default (use `--verbose` to see them).
- New `--quiet` flag suppresses all output except errors.
- ANSI colors are disabled when stdout is not a terminal (e.g. launchd logs).
