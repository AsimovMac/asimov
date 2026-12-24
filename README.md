# asimov

**Stop backing up files you'll never restore.**

[![Tests](https://github.com/AsimovMac/asimov/actions/workflows/tests.yml/badge.svg)](https://github.com/AsimovMac/asimov/actions/workflows/tests.yml)
[![Latest release](https://img.shields.io/github/v/release/AsimovMac/asimov?include_prereleases&sort=semver&color=blue)](https://github.com/AsimovMac/asimov/releases)
[![Stars](https://img.shields.io/github/stars/AsimovMac/asimov?style=flat)](https://github.com/AsimovMac/asimov/stargazers)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue?logo=apple&logoColor=white)](https://support.apple.com/en-us/HT201250)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE.txt)
[![Shell: Bash](https://img.shields.io/badge/shell-bash-4EAA25?logo=gnubash&logoColor=white)](bin/asimov)

Every Time Machine snapshot copies your `node_modules`, `.venv`, `target`, `DerivedData`; gigabytes of files you can rebuild with one command. With git worktrees and AI coding agents spinning up parallel copies of every project, that waste compounds fast.

Asimov scans your home directory, finds dependency folders next to their config files, and tells Time Machine to skip them. Install once, run daily, forget it exists.

## Install

### Homebrew

```sh
brew install asimov
brew services start asimov
```

> The homebrew-core formula is updated automatically, usually within a few hours of a release. For the newest version the moment it ships, use the curl installer below.

### curl (latest, no Homebrew)

```sh
curl -fsSL https://raw.githubusercontent.com/AsimovMac/asimov/main/scripts/install-remote.sh | bash
```

Installs to `~/.local` (`bin/asimov`, plus its library and data files under `libexec/` and `share/`). Found a bug? [Open an issue](https://github.com/AsimovMac/asimov/issues).

### Quick start

```sh
asimov --dry-run    # preview what would be excluded — changes nothing
asimov              # apply
```

That's it. Asimov then runs itself once a day, every day. Add `--stats` to either command to see sizes and how much space you're saving.

See [other install methods](#other-install-methods) to build from source.

## What you'll see

```
$ asimov --dry-run --stats

⏳ Scanning for dependency directories…
📦 Processing matches…
- Would exclude: ~/Code/myapp/node_modules (412M).
- Would exclude: ~/Code/myapp/.next (89M).
- Would exclude: ~/Code/api/.venv (1.2G).
- Would exclude: ~/Code/rust-cli/target (2.4G).
- Would exclude: ~/Code/worktrees/feature-auth/node_modules (1.6G).
- Would exclude: ~/Code/worktrees/feature-auth/.next (492M).
- Would exclude: ~/Code/worktrees/refactor-billing/node_modules (1.6G).
…

Would exclude 27 directories, totalling 18.4G.
```

`--dry-run` previews without changing anything. Drop the flag — and the `--stats` if you want it fast — to apply.

## How it works

Asimov pairs each dependency directory with a **sentinel** config file. A folder is only excluded if its sentinel exists alongside it:

- `node_modules/` → requires `package.json`
- `vendor/` → requires `composer.json` or `go.mod`
- `target/` → requires `Cargo.toml` or `pom.xml`

This means Asimov never touches a folder that just happens to share a common name. Safe to run anywhere in your home directory.

A folder can also ask to be left out itself, with a [marker file](#marker-files) inside it (on for new installs): a `CACHEDIR.TAG` that tools such as mypy, ruff, pytest, uv and Cargo write into their caches, or a `.nobackup` you create.

**Supported ecosystems (30+ patterns)**


| Ecosystem                   | Directories excluded                                                                                                             |
| --------------------------- | -------------------------------------------------------------------------------------------------------------------------------- |
| **JavaScript / TypeScript** | `node_modules`, `.next`, `.nuxt`, `.angular`, `.svelte-kit`, `.turbo`, `.yarn`, `.parcel-cache`, `bower_components`, `elm-stuff` |
| **Monorepo**                | `.moon/cache`                                                                                                                    |
| **Python**                  | `.venv`, `venv`, `.tox`, `.nox`, `__pypackages__`, `build`, `dist`                                                               |
| **Rust**                    | `target`                                                                                                                         |
| **Go**                      | `vendor`                                                                                                                         |
| **PHP**                     | `vendor`                                                                                                                         |
| **Ruby**                    | `vendor`                                                                                                                         |
| **Java / Kotlin / Scala**   | `.gradle`, `build`, `target`                                                                                                     |
| **.NET (C# / F#)**          | `bin`, `obj`                                                                                                                     |
| **Swift / Apple**           | `.build`, `Carthage`, `Pods`, `DerivedData`                                                                                      |
| **Dart / Flutter**          | `.dart_tool`, `.packages`, `build`                                                                                               |
| **Elixir**                  | `deps`, `_build`, `.build`                                                                                                       |
| **Clojure**                 | `target`, `.cpcache`, `.shadow-cljs`                                                                                             |
| **Haskell**                 | `.stack-work`                                                                                                                    |
| **OCaml**                   | `_build`                                                                                                                         |
| **Zig**                     | `.zig-cache`, `zig-out`                                                                                                          |
| **R**                       | `renv`                                                                                                                           |
| **DevOps / IaC**            | `.terraform`, `.terragrunt-cache`, `.vagrant`, `.direnv`, `cdk.out`                                                              |
| **Game dev**                | `.godot`                                                                                                                         |
| **Global caches** (opt-in)  | `~/.cache`, `~/.gradle/caches`, `~/.m2/repository`, `~/.npm/_cacache`, `~/.nuget/packages`, `~/.kube/cache`, `~/go/pkg/mod`, `~/.vagrant.d/boxes`, `~/.rustup/toolchains`, `~/.cargo/registry`, `~/.cargo/git`, `~/.pub-cache/hosted`, `~/.pub-cache/git`, `~/Library/pnpm/store`, `~/.bun/install/cache`, `~/Library/Android/sdk`, `~/.ollama/models`, `~/.cocoapods/repos`, `~/.conda/pkgs`, `~/.docker/scout/sbom`, `~/.gradle/jdks`, `~/.gradle/wrapper`, `~/.julia/artifacts`, `~/.julia/compiled`, `~/.julia/packages`, `~/.konan`, `~/.kube/http-cache`, `~/.local/share/claude/versions`, `~/.local/share/cursor-agent/versions`, `~/.minikube/cache`, `~/.npm/_npx`, `~/.sbt/boot`, `~/.terraform.d/plugin-cache`, `~/.yarn/berry/cache`, `~/Library/Arduino15/packages`, `~/Library/Developer/Xcode/DerivedData`, `~/Library/Developer/Xcode/iOS DeviceSupport`, `~/Library/Developer/Xcode/tvOS DeviceSupport`, `~/Library/Developer/Xcode/visionOS DeviceSupport`, `~/Library/Developer/Xcode/watchOS DeviceSupport`, `~/Library/Unity/cache`, `~/anaconda3/pkgs`, `~/fvm/versions`, `~/miniconda3/pkgs`, `~/miniforge3/pkgs`, `~/.android/avd`, `~/.cursor/extensions`, `~/.local/share/mise/installs`, `~/.local/share/uv/python`, `~/.nvm/versions`, `~/.pyenv/versions`, `~/.vscode/extensions`, `~/Library/Developer/CoreSimulator/Devices`, `~/Library/Developer/Xcode/DocumentationCache` |

**Don't see your tool?** You can teach Asimov your own directory + sentinel pairs in a couple of lines — no need to wait for a release. See [Add your own patterns](#add-your-own-patterns).


## What Asimov doesn't do

A scan sets **Time Machine exclusions** and nothing else. Three things it's often expected to do, and doesn't:

| | |
| --- | --- |
| **Hide folders from Spotlight** | Spotlight indexing is a separate mechanism. Excluding `node_modules` from Time Machine does not stop it appearing in Spotlight results. [`asimov spotlight`](#asimov-spotlight) does that, when you ask for it |
| **Shrink existing backups** | An exclusion stops a directory being backed up *from now on*. Copies already on the backup disk stay until you delete them or Time Machine ages them out |
| **Delete anything** | Asimov never removes a file from your Mac. It only sets an attribute on the directory |

Nothing is lost by excluding a dependency directory: it isn't backed up, and after a restore you run `npm install` (or your equivalent) to get it back.

### Verifying it worked

```sh
asimov --dry-run                                                   # what Asimov would exclude
asimov list                                                        # what Asimov has excluded
sudo mdfind "com_apple_backup_excludeItem = 'com.apple.backupd'"   # every exclusion on this Mac
```

If `mdfind` doesn't list your projects, the run isn't reaching them. The two usual causes:

- **Projects live outside your home directory.** Add them with [`[scan] extra`](#scan-more-than-your-home-directory).
- **The schedule isn't loaded.** `asimov doctor` tells you, and [Schedule](#schedule) has the command to start it.


## Usage

```
asimov [--dry-run] [--verbose] [--quiet] [--stats] [--no-read-cache] [--no-write-cache] [--help] [--version] [directory]
asimov list   [--quiet]
asimov prune  [--quiet]
asimov doctor [--quiet]
sudo asimov spotlight [--dry-run] [--remove]
asimov hooks [init <shell> | run [<folder>...] | agent-run]
```


| Option              | Description                                                       |
| ------------------- | ---------------------------------------------------------------- |
| `--dry-run`         | Print what would be excluded without changing Time Machine       |
| `--verbose`         | Show all directories including already-excluded ones             |
| `--quiet`           | Suppress all output except errors                                |
| `--stats`           | Show per-directory sizes and a total-space summary               |
| `--no-read-cache`   | Ignore cached state; re-discover and re-verify everything, then rebuild the cache |
| `--no-write-cache`  | Run normally but don't persist any cache updates                 |

### `asimov list`

Shows the directories Asimov keeps out of your backups. It asks Time Machine about each one, so a directory that is no longer excluded is not in the list.

```
$ asimov list
/Users/you/Code/api/node_modules
/Users/you/Code/web/node_modules
/Users/you/.gradle/caches
```

The output is only paths, one per line, so you can use it in a script. It needs no `sudo` and scans nothing: run `asimov` first. To see every exclusion on your Mac, Asimov's or not, use the `mdfind` command under [Verifying it worked](#verifying-it-worked).

### `asimov prune`

Reports Time Machine exclusions that point at a directory which no longer exists, and compacts Asimov's own cache.

```
$ asimov prune

Stale Time Machine exclusions (1):
  ~/Downloads/old-client  path no longer exists

These are sticky exclusions (tmutil addexclusion -p), which Asimov never sets.
They persist after the directory is deleted. To remove one:

  sudo tmutil removeexclusion -p ~/Downloads/old-client

Asimov cache: 3 stale entries dropped.
```

With [`[app_caches]`](#application-caches-opt-in) off, `prune` also lists the app-cache folders that are still excluded from an earlier run, with a `tmutil removeexclusion` command for each.

`prune` is **read-only** with respect to Time Machine — it prints the removal command rather than running it, since these entries are system-wide and Asimov didn't create them. The only file it writes is its own cache.

Worth knowing why the distinction exists: Time Machine has two kinds of exclusion.

| | Where it's stored | Survives deleting the directory? |
| --- | --- | --- |
| `tmutil addexclusion PATH` — what Asimov uses | An attribute on the directory itself | **No** — removed with it |
| `tmutil addexclusion -p PATH` — "sticky" | Time Machine's system preferences | **Yes** — forever |

So Asimov's own exclusions clean themselves up. Only sticky entries, set by other tools or by hand, can outlive their directory — and nothing else surfaces them.

Asimov keeps a cache under `~/.cache/asimov/` so repeat runs take seconds instead of a full scan. The two flags above control it on independent axes — reading and writing:

- `--no-read-cache` — *"rebuild."* Ignores everything cached, re-scans the filesystem, and re-verifies every directory against Time Machine, then writes a fresh cache. **`--full-scan` is an alias.** With a directory (`asimov --full-scan ~/Code`) it scans only that directory and leaves the cached list for the rest as it is.
- `--no-write-cache` — *"don't touch state."* Uses the fast cache to read, but persists nothing. Handy with `--dry-run`.
- Both together = a fully stateless run that reads and writes nothing. **`--no-cache` is an alias for this.**

A cached run finds new projects through Spotlight, which can miss some, such as dot-named directories like `.venv` ([#147](https://github.com/AsimovMac/asimov/issues/147)).

A folder that Spotlight does not index, for example because you added `~/Code` to its privacy list, is searched directly instead, so new projects there are found too. Asimov looks at the folders directly inside your home folder (or scan root) and checks again every week; `--verbose` names the ones it searches. An unindexed folder deeper down still needs a full scan.

To make every run a full scan, including the scheduled one, turn cache reads off in the [config file](#configuration). Each run then takes as long as a first run: about half a minute for a typical home folder, against a few seconds for a cached run. The cache is still written, so you can switch back at any time:

```ini
[cache]
read = false                     # every run behaves as if --no-read-cache were passed
```


### `asimov doctor`

Checks the install itself rather than your projects. Run it when something seems off, or straight after an upgrade.

```
$ asimov doctor

Asimov doctor

Install
  ✓ asimov 0.10.0 (/opt/homebrew/bin/asimov)
  ✗ typing 'asimov' runs a different binary — this one is shadowed
      /usr/local/bin/asimov  (version 0.3.0)
      Remove the one you don't want, or fix the order of PATH.

Schedule
  ✗ homebrew.mxcl.asimov: its program /opt/homebrew/Cellar/asimov/0.3.0/bin/asimov no longer exists
      launchctl bootout gui/$(id -u)/homebrew.mxcl.asimov
      rm ~/Library/LaunchAgents/homebrew.mxcl.asimov.plist

Cache
  ✗ ~/.cache/asimov/excluded is not readable and writable by you (owner: root)
      A run as root left these behind. Clear them:
      rm -rf ~/.cache/asimov

Config
  ✓ ~/.config/asimov/config looks valid

Time Machine
  ✓ tmutil can read exclusions

3 problems found.
```

It covers six things: which `asimov` your shell actually runs, whether a schedule is installed and loaded, whether the cache is readable by you and what the last run could not exclude, whether the config parses, whether the data files are complete, and whether `tmutil` can read exclusions at all (it can't without Full Disk Access).

`doctor` is **read-only** — it prints the fix rather than applying it — and it never executes another `asimov` binary it finds, reading versions out of the file instead. It exits `1` if it finds anything, so it's safe to use in a script.

### `asimov spotlight`

Excludes the dependency directories in Asimov's cache from Spotlight indexing, so `mdfind` and Spotlight search stop returning `node_modules` noise. It is independent of Time Machine exclusion: a directory can be excluded from either, both, or neither.

```sh
sudo asimov spotlight            # read the cache, update the Privacy list
sudo asimov spotlight --dry-run  # preview; needs no sudo
sudo asimov spotlight --remove   # undo only what Asimov added
```

Spotlight's Privacy list is a system plist that only root can read or write, which is why this is its own command: a scan never needs `sudo`, and the schedule never runs it. Run a scan first so the cache is current (plain `asimov`: a run on one directory does not fill the cache), then run `sudo asimov spotlight` whenever you want new directories picked up.

Root rights are used for that system plist only. Asimov reads and writes its own files in `~/.cache/asimov` as you, not as root.

Before writing, Asimov copies `VolumeConfiguration.plist` to `~/.cache/asimov/spotlight-VolumeConfiguration.plist.bak`, skips paths already in the list, and restarts Spotlight's metadata server (`mds`) only when something changed. Every path it adds is recorded, and `--remove` deletes exactly those entries and nothing you added yourself.

### `asimov hooks`

Checks a project right after a command that can create dependency folders, such as `npm install`, instead of waiting for the next scheduled run. It is off until you add the line for your shell and open a new terminal:

| Shell | File | Line |
| --- | --- | --- |
| zsh | `~/.zshrc` | `eval "$(asimov hooks init zsh)"` |
| bash | `~/.bashrc`, or `~/.bash_profile` for Terminal on macOS | `eval "$(asimov hooks init bash)"` |
| fish | `~/.config/fish/config.fish` | `asimov hooks init fish \| source` |

Asimov never edits these files. To turn the hook off, remove the line.

After a matching command the shell starts `asimov hooks run` in the background and gives you the prompt at once. That checks one project: the git repository or worktree you are in, or the current folder outside git. It does not go through your home folder or the global caches, it finds folders such as `.venv` that Spotlight misses, and it keeps to your [`[scan]`](#scan-more-than-your-home-directory) and [`[skip_paths]`](#skip-parts-of-your-home-directory) settings. In your home folder itself it does nothing.

Any other tool, such as an editor or a script, can start the same check with one or more folders:

```sh
asimov hooks run ~/Code/api ~/Code/web
```

The shell hook goes by the name of the command, so `npm i`, `npm ci` and `npm run build` all count, also after `&&` or `sudo`. The list is [`data/hook-tools.tsv`](data/hook-tools.tsv). Change it in the [config file](#configuration), then open a new terminal:

```ini
[hooks]
extra    = mytool                # one "extra =" line per command
disabled = make
```

- An alias counts in zsh. In bash and fish, add its name as `extra`.
- With `HISTCONTROL=ignorespace` or `ignoredups`, bash does not show the hook a command that it leaves out of the history.
- The hook sees only what you type in a terminal, not what an editor or IDE runs. Keep the [schedule](#schedule) for the rest. For coding agents there is a [plugin](#coding-agents).

### Coding agents

Claude Code, Codex and Cursor run commands in shells of their own, which the hook above does not see. A plugin in this repository covers them. It needs `asimov` itself, installed as usual.

| Agent | Install |
| --- | --- |
| Claude Code | `claude plugin marketplace add AsimovMac/asimov`, then `claude plugin install asimov@asimov` |
| Codex | `codex plugin marketplace add AsimovMac/asimov`, then `codex plugin add asimov@asimov`. Then open `/hooks` in Codex and approve the hooks: until you do, Codex skips them without a word |
| Cursor | `npx plugins add AsimovMac/asimov --target cursor` |

Or install it into every agent you have at once with `npx plugins add AsimovMac/asimov` ([`plugins`](https://www.npmjs.com/package/plugins) on npm). For Codex it always writes to `~/.codex`, so use Codex's own commands if you set `CODEX_HOME`.

After each shell command of the agent, the plugin calls `asimov hooks agent-run`, which goes on in the background so the agent does not wait. It does not try to recognise installs, because an agent often runs a script that does the installing. Instead it checks:

- the project the agent is in, and every git worktree of that repository
- the project of each existing file or folder that the command names, as in `cd ../api && npm ci`

Outside git it looks only two levels deep into the agent's folder. `[scan]` and `[skip_paths]` apply here too; `[hooks]` does not. What a command changes elsewhere without naming it waits for the next scheduled run.

#### By hand, without the plugin

Add the hook to the user settings of the agent yourself. If the file exists, merge the events into its `hooks` instead of replacing it. Do not use this together with the plugin, or every check runs twice.

<details>
<summary>Claude Code (<code>~/.claude/settings.json</code>) and Codex (<code>~/.codex/hooks.json</code>)</summary>

```json
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          { "type": "command", "command": "PATH=\"$PATH:/opt/homebrew/bin:/usr/local/bin\" asimov hooks agent-run --quiet >/dev/null 2>&1 || :", "async": true }
        ]
      }
    ],
    "PostToolUseFailure": [
      {
        "matcher": "Bash",
        "hooks": [
          { "type": "command", "command": "PATH=\"$PATH:/opt/homebrew/bin:/usr/local/bin\" asimov hooks agent-run --quiet >/dev/null 2>&1 || :", "async": true }
        ]
      }
    ]
  }
}
```

If you set `CLAUDE_CONFIG_DIR` or `CODEX_HOME`, the file is in that folder. In Codex, approve the hooks in `/hooks` afterwards.

</details>

<details>
<summary>Cursor (<code>~/.cursor/hooks.json</code>)</summary>

```json
{
  "version": 1,
  "hooks": {
    "postToolUse": [
      { "matcher": "Shell", "command": "PATH=\"$PATH:/opt/homebrew/bin:/usr/local/bin\" asimov hooks agent-run --quiet >/dev/null 2>&1 || :" }
    ],
    "postToolUseFailure": [
      { "matcher": "Shell", "command": "PATH=\"$PATH:/opt/homebrew/bin:/usr/local/bin\" asimov hooks agent-run --quiet >/dev/null 2>&1 || :" }
    ]
  }
}
```

</details>

<details>
<summary>Gemini CLI (<code>~/.gemini/settings.json</code>)</summary>

Written from its documentation and not tried yet. Please [open an issue](https://github.com/AsimovMac/asimov/issues) if it does not work.

```json
{
  "hooks": {
    "AfterTool": [
      {
        "matcher": "run_shell_command",
        "hooks": [
          { "type": "command", "command": "PATH=\"$PATH:/opt/homebrew/bin:/usr/local/bin\" asimov hooks agent-run --quiet >/dev/null 2>&1 || :" }
        ]
      }
    ]
  }
}
```

</details>

Any other agent works too if it can run a command after each shell command and pass it JSON on stdin with the folder in `cwd` and, if possible, the command in `tool_input.command`. If it cannot pass JSON, let it run `asimov hooks run <folder>`.

## Schedule

Asimov can run once a day as a launchd job. The commands depend on how you installed it. With any install method, `asimov` runs it once right now and `asimov doctor` tells you whether it is scheduled.

### Homebrew

```sh
brew services start asimov   # start schedule
brew services stop asimov    # stop schedule
brew services info asimov    # scheduled if it says "Loaded: true"
```

`Running: false` is normal between runs.

### curl and source

The curl and source installers set up the schedule automatically.

```sh
launchctl bootout   gui/$(id -u)/com.stevegrunwell.asimov   # stop schedule
launchctl kickstart gui/$(id -u)/com.stevegrunwell.asimov   # run the scheduled job now
launchctl print     gui/$(id -u)/com.stevegrunwell.asimov   # "Could not find service" means not scheduled
```

To start a stopped schedule again:

```sh
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.stevegrunwell.asimov.plist   # curl or source install
make install                                                                             # source install, from the clone
```

### Running as root

Asimov does not need root. `sudo asimov`, or a schedule in `/Library/LaunchDaemons`, restarts itself as you: the user who ran `sudo`, or else the user who is logged in. Its files stay yours, and it can only exclude folders that you can write to. For a folder that only root can write to, run `sudo tmutil addexclusion <folder>` yourself. When nobody is logged in, a root schedule scans root's own home. `asimov doctor` shows how to move a root schedule to your user.

### Folders a scheduled run cannot reach

macOS privacy protection blocks a launchd job from `~/Desktop`, `~/Documents`, `~/Downloads` and the media libraries in `~/Music`, `~/Pictures` and `~/Movies`. A scheduled run cannot exclude projects there by itself. Run Asimov once from a terminal that has Full Disk Access (System Settings → Privacy & Security → Full Disk Access):

```sh
asimov
```

An exclusion sticks to the folder, so later scheduled runs do not need access to it. Run `asimov` again after you add a project there, or delete and recreate a dependency folder. `asimov doctor` lists the directories that the last run found but could not exclude. It cannot list projects that a scheduled run never found.

## Configuration

Asimov works out of the box. To customize it, drop a config file at `~/.config/asimov/config`. The most useful thing you can do here is **teach it dependency directories of your own.**

### Scan more than your home directory

By default Asimov scans your home directory. Keep projects elsewhere too — say under `/private/var/www`? Add each extra root under a `[scan]` section and it's scanned on every run, alongside home:

```ini
[scan]
extra = /private/var/www         # one "extra =" line per directory
extra = /Volumes/Work/clients    # ~ is expanded, e.g. extra = ~/Sites
```

Your home directory is always scanned; these are added to it. Configured directories that don't exist (an unmounted volume, say) are skipped with a warning instead of failing the run. Passing a directory on the command line (`asimov /some/path`) still overrides everything and scans only that path. Such a run does not write the [path cache](#asimov-prune), so if you have never run plain `asimov`, every `asimov /some/path` is a full scan of that path.

Only keep projects under a subset of home — say `~/Code` — and don't want the rest of home scanned at all? Use `dirs` instead of `extra`. It's an exhaustive list: home is scanned only if you list it.

```ini
[scan]
dirs = ~/Code                    # one "dirs =" line per directory; home is NOT implied
dirs = /Volumes/Work/clients      # add as many roots as you need
```

`dirs` and `extra` answer different questions, so don't mix them — if both are set, `dirs` wins and `extra` is ignored with a warning. If every listed directory turns out to be missing, Asimov exits with an error rather than silently scanning nothing.

### Add your own patterns

Using a tool Asimov doesn't know about yet? Add it yourself. Each pattern is a `directory sentinel` pair — exactly the same mechanism the [built-ins](#how-it-works) use: the directory is excluded **only** when the sentinel file sits right beside it, so it's safe even for common folder names.

```ini
[sentinels]
extra = .cache my-tool.toml      # exclude .cache only when my-tool.toml is its sibling
extra = generated codegen.yml    # one "extra =" line per pattern
extra = dist *.podspec           # glob sentinels work too
```

Want to turn a built-in off? List its exact pair under `disabled`:

```ini
[sentinels]
disabled = vendor Gemfile        # stop excluding Ruby's vendor/ directories
```

This stops new exclusions. To back up a directory that is excluded already, also run `tmutil removeexclusion <directory>`. The same goes for `[skip_paths]`.

### Marker files

With marker files on, Asimov excludes any folder that contains one of these files, whatever the folder is called:

- **`CACHEDIR.TAG`**: written by the tool that owns the cache. It counts only when it starts with the signature from the [Cache Directory Tagging Specification](https://bford.info/cachedir/).
- **`.nobackup`**: created by you, for one-off folders such as exports or VM images. Its content does not matter.

```sh
touch ~/exports/.nobackup && asimov --full-scan
```

A cached run finds a new `CACHEDIR.TAG` through Spotlight, but only a full scan finds `.nobackup` files and anything under a hidden folder such as `.mypy_cache`. A marker directly in your home folder or in a scan root is ignored, because it would exclude everything.

The first run of a new install turns this on, by creating `~/.config/asimov/config` with the lines below. If you upgraded from an older version, or wrote your own config file first, it is off until you add them. Set it to `false` to ignore marker files:

```ini
[markers]
enabled = true
```

To back a folder up again, delete the marker and run `tmutil removeexclusion <folder>`.

### AI agent worktrees

Coding agents such as Claude Code, Cursor, Codex and Conductor create git worktrees, and every worktree is another full checkout in your backups. To leave them out:

```ini
[sentinels]
extra = worktrees settings*.json          # <repo>/.claude/worktrees (Claude Code)

[fixed_dirs]
extra = ~/.cursor/worktrees
extra = ~/.codex/worktrees
extra = ~/conductor/workspaces
```

**Warning:** a worktree can hold uncommitted and untracked work, and excluding it leaves that work with no backup. Committed work is safe in the main repository's `.git`. That is why this is not a default.

A cached run finds new folders through Spotlight, which does not return those under hidden ones such as `.claude`: run `asimov --full-scan` when a repository gets its first `.claude/worktrees`.

### Global caches (opt-in)

Global tool caches in your home directory (`~/.cache`, `~/.gradle/caches`, …) are left alone by default. Opt in, and add paths of your own:

```ini
[fixed_dirs]
enabled = true                   # exclude the built-in global caches
extra   = ~/my-build-cache       # plus any paths you name (always excluded when they exist)
extra   = ~/golang/pkg/mod       # e.g. a Go module cache under a custom GOPATH
extra   = ~/Library/Application Support/Google/Chrome/*/Service Worker/CacheStorage
```

Some folders in the built-in list can be downloaded again, but not exactly as you left them. After you restore a backup, simulators and emulators start empty, and you install your editor extensions and the global packages of nvm, pyenv and mise again. To keep those in your backups, leave out `enabled = true` and name only the folders you want with `extra`.

Models that Ollama and Hugging Face download are part of the built-in list (`~/.ollama/models` and `~/.cache`). LM Studio and oMLX are not, because you can also keep models you made yourself in their folders. If you can download everything in there again, add them:

```ini
[fixed_dirs]
extra = ~/.lmstudio/models
extra = ~/.omlx/models
```

An `extra` path may contain `*`, `?` or `[...]`, so one line covers every Chrome profile. A glob does not cross a `/`. A path that exists exactly as written is always used as is, so a folder whose name contains `[` keeps working.

### Application caches (opt-in)

Electron apps (Slack, Discord, VS Code, Notion), Chromium browsers (Chrome, Edge, Brave, Arc) and Spotify keep large, re-downloadable caches in `~/Library/Application Support`. Time Machine backs that folder up. macOS excludes `~/Library/Caches`, but these apps do not use it. Opt in to exclude them:

```ini
[app_caches]
enabled = true                   # off by default
```

The list is [`data/app-caches.tsv`](data/app-caches.tsv): HTTP, compiled-JS, GPU and shader caches, service-worker `CacheStorage` and `ScriptCache`, extension and component downloads, on-device browser models, crash dumps, the speech models of VoiceInk and MacWhisper, aerial wallpaper videos, the language servers of Zed, the media cache of Adobe video apps, and a few vendor caches such as `Spotify/PersistentCache`. It leaves out folders that hold data with no other copy: service-worker `Database` holds your web-app logins and stays backed up, and so do your recordings and transcripts. A generic `Cache` folder is only matched directly inside an app folder.

To back these folders up again, set `enabled = false` (or remove the section), then run `asimov prune`. Turning the setting off stops new exclusions but leaves the existing ones in place. `prune` lists every app-cache folder that is still excluded, with the command to undo each:

```
$ asimov prune

App caches still excluded (1):
  /Users/you/Library/Application Support/Spotify/PersistentCache

[app_caches] is off, but a run with it on excluded these. To back them up again:

  tmutil removeexclusion /Users/you/Library/Application\ Support/Spotify/PersistentCache
```

### Skip parts of your home directory

Asimov never descends into `~/.Trash` or `~/Library`. Add directories of your own under `[skip_paths]` and they're left alone too - not searched, never excluded:

```ini
[skip_paths]
extra = ~/Music                  # one "extra =" line per directory
extra = ~/Pictures
```

This only narrows the *search*. Global caches you opted into under `[fixed_dirs]` are still excluded, even inside a skipped path.

If all your code lives in one folder, scanning just that folder is usually simpler than skipping everything else. Set [`dirs = ~/Code`](#scan-more-than-your-home-directory) under `[scan]`: the schedule then uses it too, and runs after the first one are cached. `asimov ~/Code` does the same for a single run, without the cache.

## Other install methods

**From source:**

```sh
git clone https://github.com/AsimovMac/asimov.git --depth 1
cd asimov && make install
```

## Uninstall

```sh
# Homebrew
brew services stop asimov
brew uninstall asimov

# curl install
launchctl bootout gui/$(id -u)/com.stevegrunwell.asimov
rm -rf ~/.local/bin/asimov ~/.local/libexec/asimov ~/.local/share/asimov ~/Library/LaunchAgents/com.stevegrunwell.asimov.plist

# source install, from the clone
make uninstall
```

## Upgrading

Run `asimov doctor` after every upgrade. [UPGRADING.md](UPGRADING.md) lists what changes in v0.13.0, and how to come from the original `stevegrunwell/asimov` (v0.3.0) or the `django23/asimov` fork.

## Credits

Asimov was created by **[Steve Grunwell](https://github.com/stevegrunwell)**, who built and maintained it at `stevegrunwell/asimov` from 2018 through v0.3.0 — the version most people know it by. Thank you, Steve, for the years of work and for [handing it on](https://github.com/AsimovMac/asimov/issues/99) so carefully.

The project now lives at [`AsimovMac/asimov`](https://github.com/AsimovMac/asimov) (the original repo, transferred — the old URL still redirects here), maintained by [@django23](https://github.com/django23). Releases from `v0.4.0` onward add expanded ecosystem coverage, a config file, and the caching that took typical runs from over a minute to a few seconds.

Built on the contributions of everyone who filed issues and PRs over the years. Asimov is, and stays, MIT-licensed and community-driven.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup and guidelines. Security issues: see [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE.txt)
