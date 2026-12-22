#!/usr/bin/env bats
#
# Behavioral tests: negative cases, multi-match, idempotency, skip paths, nesting.

load test_helper

# =============================================================================
# Negative tests: directory without sentinel should NOT be excluded
# =============================================================================

@test "does not exclude node_modules without package.json" {
  mkdir -p "${HOME}/Code/My-Project/node_modules"
  run_asimov
  refute_excluded "${HOME}/Code/My-Project/node_modules"
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "does not exclude vendor without any sentinel" {
  mkdir -p "${HOME}/Code/My-Project/vendor"
  run_asimov
  refute_excluded "${HOME}/Code/My-Project/vendor"
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "does not exclude target without any sentinel" {
  mkdir -p "${HOME}/Code/My-Project/target"
  run_asimov
  refute_excluded "${HOME}/Code/My-Project/target"
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "does not exclude .venv without any sentinel" {
  mkdir -p "${HOME}/Code/My-Project/.venv"
  run_asimov
  refute_excluded "${HOME}/Code/My-Project/.venv"
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "does not exclude DerivedData without *.xcodeproj" {
  mkdir -p "${HOME}/Code/My-Project/DerivedData"
  run_asimov
  refute_excluded "${HOME}/Code/My-Project/DerivedData"
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "does not exclude bin without any .NET project file" {
  mkdir -p "${HOME}/Code/My-Project/bin"
  run_asimov
  refute_excluded "${HOME}/Code/My-Project/bin"
  [[ "$(count_exclusions)" -eq 0 ]]
}

# =============================================================================
# Multi-match and deduplication
# =============================================================================

@test "finds multiple matches in a single run" {
  create_project "Code/First-Project" "composer.json" "vendor"
  create_project "Code/Second-Project" "composer.json" "vendor"
  run_asimov
  assert_excluded "${HOME}/Code/First-Project/vendor"
  assert_excluded "${HOME}/Code/Second-Project/vendor"
  [[ "$(count_exclusions)" -eq 2 ]]
}

@test "finds multiple different dependency types in a single run" {
  create_project "Code/Node-Project" "package.json" "node_modules"
  create_project "Code/Rust-Project" "Cargo.toml" "target"
  create_project "Code/Python-Project" "requirements.txt" ".venv"
  run_asimov
  assert_excluded "${HOME}/Code/Node-Project/node_modules"
  assert_excluded "${HOME}/Code/Rust-Project/target"
  assert_excluded "${HOME}/Code/Python-Project/.venv"
  [[ "$(count_exclusions)" -eq 3 ]]
}

@test "excludes same directory when multiple sentinels match" {
  # A project with both build.gradle and build.gradle.kts should still
  # only exclude .gradle once (deduplication by find -prune).
  create_project "Code/My-Project" "build.gradle" ".gradle"
  echo "sentinel" > "${HOME}/Code/My-Project/build.gradle.kts"
  run_asimov
  assert_excluded "${HOME}/Code/My-Project/.gradle"
}

# =============================================================================
# Idempotency
# =============================================================================

@test "does not re-exclude already excluded paths" {
  create_project "Code/My-Project" "composer.json" "vendor"
  run_asimov

  local first_count
  first_count="$(count_exclusions)"
  [[ "$first_count" -eq 1 ]]

  run_asimov

  local second_count
  second_count="$(count_exclusions)"
  [[ "$second_count" -eq 1 ]]
}

# =============================================================================
# Skip paths
# =============================================================================

@test "does not check paths inside .Trash" {
  mkdir -p "${HOME}/.Trash/My-Project/vendor"
  echo "sentinel" > "${HOME}/.Trash/My-Project/composer.json"
  run_asimov
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "does not check paths inside ~/Library" {
  mkdir -p "${HOME}/Library/My-Project/node_modules"
  echo "sentinel" > "${HOME}/Library/My-Project/package.json"
  run_asimov
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "skips directories given in [skip_paths] config" {
  write_config "[skip_paths]
extra = ~/Music"
  create_project "Music/Code/First-Project" "composer.json" "vendor"
  run_asimov
  refute_excluded "${HOME}/Music/Code/First-Project/vendor"
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "excludes the same project when [skip_paths] is absent" {
  create_project "Music/Code/First-Project" "composer.json" "vendor"
  run_asimov
  assert_excluded "${HOME}/Music/Code/First-Project/vendor"
}

@test "[skip_paths] accepts several entries" {
  write_config "[skip_paths]
extra = ~/Music
extra = ~/Pictures"
  create_project "Music/First-Project" "composer.json" "vendor"
  create_project "Pictures/Second-Project" "package.json" "node_modules"
  create_project "Code/Third-Project" "package.json" "node_modules"
  run_asimov
  refute_excluded "${HOME}/Music/First-Project/vendor"
  refute_excluded "${HOME}/Pictures/Second-Project/node_modules"
  assert_excluded "${HOME}/Code/Third-Project/node_modules"
}

@test "[skip_paths] does not suppress fixed directories inside it" {
  write_config "[fixed_dirs]
enabled = true
extra = ~/Music/build-cache

[skip_paths]
extra = ~/Music"
  mkdir -p "${HOME}/Music/build-cache"
  run_asimov
  assert_excluded "${HOME}/Music/build-cache"
}

# =============================================================================
# Nested project handling
# =============================================================================

@test "excludes dependency directory in nested project structure" {
  create_project "Code/Parent/Child" "package.json" "node_modules"
  run_asimov
  assert_excluded "${HOME}/Code/Parent/Child/node_modules"
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "excludes directory when project path contains spaces" {
  create_project "Code/My Project" "package.json" "node_modules"
  run_asimov
  assert_excluded "${HOME}/Code/My Project/node_modules"
  [[ "$(count_exclusions)" -eq 1 ]]
}

# =============================================================================
# ASIMOV_ROOT detection
# =============================================================================
# When not root, ASIMOV_ROOT equals HOME (verified below). When running as root
# (e.g. launchd/sudo), ASIMOV_ROOT is the console user's home — that path is
# tested manually or via integration; full simulation would require mocked stat/dscl.

@test "uses HOME as root directory when not running as root" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov
  assert_excluded "${HOME}/Code/My-Project/node_modules"
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "exits with error when root directory does not exist" {
  run env HOME=/nonexistent-asimov-root "${ASIMOV_CMD[@]}"
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"root directory"* ]]
  [[ "$output" == *"does not exist"* ]]
}

@test "does not descend into excluded dependency directories" {
  # A node_modules inside another node_modules should not be separately excluded
  create_project "Code/My-Project" "package.json" "node_modules"
  mkdir -p "${HOME}/Code/My-Project/node_modules/dep/node_modules"
  echo "sentinel" > "${HOME}/Code/My-Project/node_modules/dep/package.json"
  run_asimov
  assert_excluded "${HOME}/Code/My-Project/node_modules"
  refute_excluded "${HOME}/Code/My-Project/node_modules/dep/node_modules"
  [[ "$(count_exclusions)" -eq 1 ]]
}

# =============================================================================
# Skip already-excluded directories (mdfind optimization)
# =============================================================================

@test "skips directories already excluded from Time Machine" {
  create_project "Code/Already-Excluded" "package.json" "node_modules"
  create_project "Code/New-Project" "package.json" "node_modules"

  # Pre-exclude the first project manually
  echo "${HOME}/Code/Already-Excluded/node_modules" > "$ASIMOV_TEST_EXCLUSIONS"

  # Tell mock mdfind to report the exact path as already excluded
  ASIMOV_TEST_MDFIND_RESULTS="${TEST_TEMP_DIR}/.mdfind_results"
  export ASIMOV_TEST_MDFIND_RESULTS
  echo "${HOME}/Code/Already-Excluded/node_modules" > "$ASIMOV_TEST_MDFIND_RESULTS"

  run_asimov

  # The new project should be excluded
  assert_excluded "${HOME}/Code/New-Project/node_modules"
  # Total exclusions: 1 pre-existing + 1 newly added = 2
  [[ "$(count_exclusions)" -eq 2 ]]
}

# =============================================================================
# Fixed directories (global caches)
# =============================================================================

@test "does not exclude fixed directories by default (no config)" {
  mkdir -p "${HOME}/.cache"
  run_asimov
  refute_excluded "${HOME}/.cache"
}

@test "excludes fixed directory when config enables them" {
  mkdir -p "${HOME}/.cache"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/.cache"
}

@test "does not fail when fixed directory does not exist" {
  write_config "[fixed_dirs]
enabled = true"
  run_asimov --no-cache
  [[ "$status" -eq 0 ]]
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "excludes multiple fixed directories when config enables them" {
  mkdir -p "${HOME}/.cache"
  mkdir -p "${HOME}/.gradle/caches"
  mkdir -p "${HOME}/.npm/_cacache"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/.cache"
  assert_excluded "${HOME}/.gradle/caches"
  assert_excluded "${HOME}/.npm/_cacache"
  [[ "$(count_exclusions)" -eq 3 ]]
}

@test "excludes the Go module cache when fixed dirs are enabled" {
  mkdir -p "${HOME}/go/pkg/mod"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/go/pkg/mod"
}

@test "excludes the Go module cache as a whole, not each vendor dir inside it" {
  # Real-world shape: the module cache holds many read-only vendor/ dirs behind
  # @-versioned paths. Excluding the cache root covers all of them in one call;
  # excluding each individually would be ~11s apiece and fail on the 0555 perms.
  create_project "go/pkg/mod/github.com/foo/bar@v1.2.3" "go.mod" "vendor"
  write_config "[fixed_dirs]
enabled = true"

  run_asimov

  assert_excluded "${HOME}/go/pkg/mod"
  refute_excluded "${HOME}/go/pkg/mod/github.com/foo/bar@v1.2.3/vendor"
}

@test "excludes the Vagrant boxes directory when fixed dirs are enabled" {
  mkdir -p "${HOME}/.vagrant.d/boxes"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/.vagrant.d/boxes"
}

@test "excludes the rustup toolchains when fixed dirs are enabled" {
  mkdir -p "${HOME}/.rustup/toolchains"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/.rustup/toolchains"
}

@test "excludes the Cargo registry but not installed binaries when fixed dirs are enabled" {
  mkdir -p "${HOME}/.cargo/registry" "${HOME}/.cargo/bin"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/.cargo/registry"
  refute_excluded "${HOME}/.cargo/bin"
}

@test "excludes the Cargo git dependencies when fixed dirs are enabled" {
  mkdir -p "${HOME}/.cargo/git"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/.cargo/git"
}

@test "excludes the Dart pub hosted packages but not activated executables when fixed dirs are enabled" {
  mkdir -p "${HOME}/.pub-cache/hosted" "${HOME}/.pub-cache/bin"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/.pub-cache/hosted"
  refute_excluded "${HOME}/.pub-cache/bin"
}

@test "excludes the Dart pub git dependencies when fixed dirs are enabled" {
  mkdir -p "${HOME}/.pub-cache/git"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/.pub-cache/git"
}

@test "excludes the pnpm store when fixed dirs are enabled" {
  # Library is a skip path for the scan; fixed dirs inside it still apply.
  mkdir -p "${HOME}/Library/pnpm/store"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/Library/pnpm/store"
}

@test "excludes the Bun install cache when fixed dirs are enabled" {
  mkdir -p "${HOME}/.bun/install/cache"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/.bun/install/cache"
}

@test "excludes the Android SDK when fixed dirs are enabled" {
  # Library is a skip path for the scan; fixed dirs inside it still apply.
  mkdir -p "${HOME}/Library/Android/sdk"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/Library/Android/sdk"
}

@test "does not re-exclude already excluded fixed directory" {
  mkdir -p "${HOME}/.cache"
  write_config "[fixed_dirs]
enabled = true"
  run_asimov
  assert_excluded "${HOME}/.cache"
  local first_count
  first_count="$(count_exclusions)"
  [[ "$first_count" -eq 1 ]]

  run_asimov
  local second_count
  second_count="$(count_exclusions)"
  [[ "$second_count" -eq 1 ]]
}

# =============================================================================
# Config file
# =============================================================================

@test "config: missing config file is silently ignored" {
  run_asimov
  [[ "$status" -eq 0 ]]
}

@test "config: unknown section is silently ignored" {
  write_config "[unknown_section]
foo = bar"
  run_asimov
  [[ "$status" -eq 0 ]]
}

@test "config: unknown key is silently ignored" {
  write_config "[fixed_dirs]
unknown_key = value"
  run_asimov
  [[ "$status" -eq 0 ]]
}

@test "config: extra fixed dir is excluded" {
  mkdir -p "${HOME}/.custom-cache"
  write_config "[fixed_dirs]
extra = ~/.custom-cache"
  run_asimov
  assert_excluded "${HOME}/.custom-cache"
}

@test "config: extra fixed dir is excluded even when fixed_dirs disabled" {
  mkdir -p "${HOME}/.custom-cache"
  write_config "[fixed_dirs]
enabled = false
extra = ~/.custom-cache"
  run_asimov
  assert_excluded "${HOME}/.custom-cache"
}

@test "config: multiple extra fixed dirs" {
  mkdir -p "${HOME}/.cache-a"
  mkdir -p "${HOME}/.cache-b"
  write_config "[fixed_dirs]
extra = ~/.cache-a
extra = ~/.cache-b"
  run_asimov
  assert_excluded "${HOME}/.cache-a"
  assert_excluded "${HOME}/.cache-b"
}

@test "config: extra fixed dir suppresses nested sentinel exclusions when fixed dirs enabled" {
  create_project ".custom-cache/My-Project" "package.json" "node_modules"
  write_config "[fixed_dirs]
enabled = true
extra = ~/.custom-cache"

  run_asimov --no-cache

  assert_excluded "${HOME}/.custom-cache"
  refute_excluded "${HOME}/.custom-cache/My-Project/node_modules"
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "config: extra fixed dir suppresses nested sentinel exclusions when fixed dirs disabled" {
  create_project ".custom-cache/My-Project" "package.json" "node_modules"
  write_config "[fixed_dirs]
enabled = false
extra = ~/.custom-cache"

  run_asimov --no-cache

  assert_excluded "${HOME}/.custom-cache"
  refute_excluded "${HOME}/.custom-cache/My-Project/node_modules"
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "config: extra fixed dir expands a glob" {
  mkdir -p "${HOME}/builds/alpha/dist" "${HOME}/builds/beta/dist"
  write_config "[fixed_dirs]
extra = ~/builds/*/dist"
  run_asimov
  assert_excluded "${HOME}/builds/alpha/dist"
  assert_excluded "${HOME}/builds/beta/dist"
}

@test "config: extra fixed dir glob keeps paths containing spaces intact" {
  mkdir -p "${HOME}/Application Support/My App/Code Cache"
  write_config "[fixed_dirs]
extra = ~/Application Support/*/Code Cache"
  run_asimov
  assert_excluded "${HOME}/Application Support/My App/Code Cache"
}

@test "config: extra fixed dir glob matching nothing is not an error" {
  write_config "[fixed_dirs]
extra = ~/nowhere/*/dist"
  run_asimov
  [[ "$status" -eq 0 ]]
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "config: extra fixed dir glob only matches directories, not files" {
  mkdir -p "${HOME}/builds/alpha"
  touch "${HOME}/builds/alpha/dist"
  write_config "[fixed_dirs]
extra = ~/builds/*/dist"
  run_asimov
  [[ "$status" -eq 0 ]]
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "config: extra fixed dir that exists as written is never globbed" {
  # Backwards compatibility: [a] would match a directory named "a" as a glob.
  mkdir -p "${HOME}/odd/[a]" "${HOME}/odd/a"
  write_config "[fixed_dirs]
extra = ~/odd/[a]"
  run_asimov
  assert_excluded "${HOME}/odd/[a]"
  refute_excluded "${HOME}/odd/a"
}

@test "config: extra fixed dir glob suppresses nested sentinel exclusions" {
  create_project "builds/alpha/My-Project" "package.json" "node_modules"
  write_config "[fixed_dirs]
extra = ~/builds/*"
  run_asimov --no-cache
  assert_excluded "${HOME}/builds/alpha"
  refute_excluded "${HOME}/builds/alpha/My-Project/node_modules"
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "config: extra sentinel pair triggers exclusion" {
  create_project "Code/My-Project" "custom.config" ".custom-deps"
  write_config "[sentinels]
extra = .custom-deps custom.config"
  run_asimov
  assert_excluded "${HOME}/Code/My-Project/.custom-deps"
}

@test "config: extra glob sentinel matches a sibling inside a dot-directory" {
  write_config "[sentinels]
extra = worktrees settings*.json"
  create_project "Code/Repo/.claude" "settings.local.json" "worktrees"
  mkdir -p "${HOME}/Code/Other/worktrees"

  run_asimov
  assert_excluded "${HOME}/Code/Repo/.claude/worktrees"
  refute_excluded "${HOME}/Code/Other/worktrees"
}

@test "config: disabled sentinel pair is skipped" {
  create_project "Code/My-Project" "package.json" "node_modules"
  write_config "[sentinels]
disabled = node_modules package.json"
  run_asimov
  refute_excluded "${HOME}/Code/My-Project/node_modules"
}

@test "config: extra sentinel sharing a built-in directory name is matched" {
  # One find clause per directory name: the extra sentinel joins the built-in
  # `target` sentinels instead of getting its own clause.
  create_project "Code/Custom" "custom.marker" "target"
  create_project "Code/Rust" "Cargo.toml" "target"
  mkdir -p "${HOME}/Code/Plain/target"
  write_config "[sentinels]
extra = target custom.marker"
  run_asimov --full-scan
  assert_excluded "${HOME}/Code/Custom/target"
  assert_excluded "${HOME}/Code/Rust/target"
  refute_excluded "${HOME}/Code/Plain/target"
}

@test "config: glob sentinel from config does not allow shell injection" {
  # A malicious glob sentinel must not be able to run arbitrary commands when
  # interpolated into the find -execdir sh -c check (S1 regression test).
  local pwned="${BATS_TEST_TMPDIR:-$HOME}/pwned"
  rm -f "$pwned"
  create_project "Code/My-Project" "trigger.x" ".custom-deps"
  write_config "[sentinels]
extra = .custom-deps *.x'; touch ${pwned}; '"
  run_asimov --full-scan
  [[ ! -e "$pwned" ]]
}

# =============================================================================
# Summary output
# =============================================================================

@test "prints summary with count when directories are excluded" {
  create_project "Code/Project-A" "package.json" "node_modules"
  create_project "Code/Project-B" "composer.json" "vendor"
  run_asimov
  [[ "$output" == *"Excluded 2 directories"* ]]
  [[ "$output" != *"totalling"* ]]
}

@test "prints summary with count and total size when --stats is set" {
  create_project "Code/Project-A" "package.json" "node_modules"
  create_project "Code/Project-B" "composer.json" "vendor"
  run_asimov --stats
  [[ "$output" == *"Excluded 2 directories"* ]]
  [[ "$output" == *"totalling"* ]]
  [[ "$output" =~ totalling\ .*[KMG]\. ]]
}

@test "prints no-exclusion message when nothing to exclude" {
  run_asimov
  [[ "$output" == *"No new directories to exclude"* ]]
}

@test "prints no-exclusion message when all directories already excluded" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov
  assert_excluded "${HOME}/Code/My-Project/node_modules"

  # Simulate mdfind reporting the already-excluded path (as real macOS would)
  ASIMOV_TEST_MDFIND_RESULTS="${TEST_TEMP_DIR}/.mdfind_results"
  export ASIMOV_TEST_MDFIND_RESULTS
  echo "${HOME}/Code/My-Project/node_modules" > "$ASIMOV_TEST_MDFIND_RESULTS"

  # Run again — everything is already excluded and filtered by cache lookup
  run_asimov
  [[ "$output" == *"No new directories to exclude"* ]]
}

# =============================================================================
# Error handling
# =============================================================================

@test "continues when tmutil fails for a path" {
  create_project "Code/Good-Project" "package.json" "node_modules"
  create_project "Code/Bad-Project" "Cargo.toml" "target"

  # Mark the bad project as one that will cause tmutil to fail
  ASIMOV_TEST_TMUTIL_FAIL_PATHS="${TEST_TEMP_DIR}/.tmutil_fail_paths"
  export ASIMOV_TEST_TMUTIL_FAIL_PATHS
  echo "${HOME}/Code/Bad-Project/target" > "$ASIMOV_TEST_TMUTIL_FAIL_PATHS"

  run_asimov

  # The good project should still be excluded
  assert_excluded "${HOME}/Code/Good-Project/node_modules"
  # The bad project should NOT be in the exclusions list
  refute_excluded "${HOME}/Code/Bad-Project/target"
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "prints warning when tmutil fails" {
  create_project "Code/Bad-Project" "package.json" "node_modules"

  ASIMOV_TEST_TMUTIL_FAIL_PATHS="${TEST_TEMP_DIR}/.tmutil_fail_paths"
  export ASIMOV_TEST_TMUTIL_FAIL_PATHS
  echo "${HOME}/Code/Bad-Project/node_modules" > "$ASIMOV_TEST_TMUTIL_FAIL_PATHS"

  run_asimov

  # Script should succeed (exit 0) even though tmutil failed
  [[ "$status" -eq 0 ]]
  # Output should contain the warning
  [[ "$output" == *"failed to exclude"* ]]
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "does not leak tmutil's POSIXError dump into output" {
  create_project "Code/Bad-Project" "package.json" "node_modules"

  ASIMOV_TEST_TMUTIL_FAIL_PATHS="${TEST_TEMP_DIR}/.tmutil_fail_paths"
  export ASIMOV_TEST_TMUTIL_FAIL_PATHS
  echo "${HOME}/Code/Bad-Project/node_modules" > "$ASIMOV_TEST_TMUTIL_FAIL_PATHS"

  run_asimov

  [[ "$status" -eq 0 ]]
  # tmutil dumps POSIXError(...) to stdout — not stderr — so a bare 2>/dev/null
  # lets it leak. Asimov must swallow it and print its own warning instead.
  [[ "$output" != *"POSIXError"* ]]
  [[ "$output" == *"failed to exclude"* ]]
}

# =============================================================================
# Read-only directories (e.g. Go's module cache, which is 0555)
# =============================================================================

@test "skips read-only directory without attempting tmutil" {
  create_project "Code/Go-Project" "go.mod" "vendor"
  chmod 555 "${HOME}/Code/Go-Project/vendor"

  run_asimov
  local status_copy="$status" output_copy="$output"
  chmod 755 "${HOME}/Code/Go-Project/vendor"

  [[ "$status_copy" -eq 0 ]]
  refute_excluded "${HOME}/Code/Go-Project/vendor"
  # The read-only pre-check should fire — NOT the tmutil-failure path. A Time
  # Machine exclusion is an xattr on the item, so a 0555 dir can never take one.
  [[ "$output_copy" == *"read-only"* ]]
  [[ "$output_copy" != *"tmutil error"* ]]
}

@test "read-only directory is recorded in failed state" {
  create_project "Code/Go-Project" "go.mod" "vendor"
  chmod 555 "${HOME}/Code/Go-Project/vendor"

  run_asimov
  chmod 755 "${HOME}/Code/Go-Project/vendor"

  assert_failed "${HOME}/Code/Go-Project/vendor"
}

@test "writable directory containing @ is excluded (@ is not the blocker)" {
  # Regression guard: the failure on Go module paths was long attributed to the
  # '@' in the version syntax. It is not — read-only permissions are the cause.
  create_project "Code/cheat@v0.0.0-20211009161301" "go.mod" "vendor"

  run_asimov

  assert_excluded "${HOME}/Code/cheat@v0.0.0-20211009161301/vendor"
}

# =============================================================================
# --help, --version, unknown option
# =============================================================================

@test "help option prints usage and exits 0" {
  run_asimov --help
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Usage:"* ]]
  [[ "$output" == *"asimov"* ]]
  [[ "$output" == *"--dry-run"* ]]
  [[ "$output" == *"--verbose"* ]]
  [[ "$output" == *"--quiet"* ]]
}

@test "version option prints version and exits 0" {
  expected_version="$(grep '^readonly ASIMOV_VERSION=' "${BATS_TEST_DIRNAME}/../bin/asimov" | cut -d"'" -f2)"
  [[ -n "$expected_version" ]] || return 1
  run_asimov --version
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == "$expected_version" ]]
}

@test "unknown option exits 1 and prints error" {
  run_asimov --unknown
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"unknown option"* ]]
  [[ "$output" == *"Usage:"* ]]
}

@test "scans a specified directory instead of home" {
  create_project "Code/My-Project" "package.json" "node_modules"
  mkdir -p "${HOME}/Other-Project"
  run_asimov "${HOME}/Code"
  assert_excluded "${HOME}/Code/My-Project/node_modules"
}

@test "a trailing slash or a relative directory argument still uses the cache" {
  create_project "Code/app" "package.json" "node_modules"
  write_path_cache "${HOME}/Code/app/node_modules"
  run_asimov "${HOME}/Code/"
  assert_excluded "${HOME}/Code/app/node_modules" || return 1

  : > "$ASIMOV_TEST_EXCLUSIONS"
  cd "${HOME}/Code"
  CDPATH="$HOME" run_asimov .
  assert_excluded "${HOME}/Code/app/node_modules" || return 1
  run_asimov --no-cache app/
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "a symlinked scan root is entered, and keeps the path it was given" {
  create_project "Real/app" "package.json" "node_modules"
  touch "${HOME}/Real/.nobackup"
  ln -s "${HOME}/Real" "${HOME}/link"
  local spelling
  for spelling in "${HOME}/link" "${HOME}/link/"; do
    : > "$ASIMOV_TEST_EXCLUSIONS"
    run_asimov --no-cache "$spelling"
    [[ "$status" -eq 0 ]] || return 1
    [[ "$(cat "$ASIMOV_TEST_EXCLUSIONS")" == "${HOME}/link/app/node_modules" ]] || return 1
  done
}

@test "a [scan] entry with a trailing slash still uses the cache" {
  create_project "Code/app" "package.json" "node_modules"
  write_path_cache "${HOME}/Code/app/node_modules"
  write_config "[scan]
dirs = ~/Code/"
  run_asimov
  [[ "$output" == *"Using cached paths"* ]] || return 1
  assert_excluded "${HOME}/Code/app/node_modules"
}

@test "a home folder with a space is read whole from the account" {
  mkdir "${TEST_TEMP_DIR}/dscl-bin"
  local dscl="${TEST_TEMP_DIR}/dscl-bin/dscl"
  : > "$dscl"
  chmod +x "$dscl"
  local script='. "$1/lib/asimov/bootstrap.sh"; user_home someone'
  export PATH="${TEST_TEMP_DIR}/dscl-bin:$PATH"

  # Real dscl puts a value with a space on the next line.
  printf '#!/bin/sh\nprintf "NFSHomeDirectory:\\n /Users/my home\\n"\n' > "$dscl"
  run "${ASIMOV_TEST_BASH:-bash}" -c "$script" _ "${BATS_TEST_DIRNAME}/.."
  [[ "$output" == "/Users/my home" ]] || return 1

  printf '#!/bin/sh\nprintf "NFSHomeDirectory: /Users/me\\n"\n' > "$dscl"
  run "${ASIMOV_TEST_BASH:-bash}" -c "$script" _ "${BATS_TEST_DIRNAME}/.."
  [[ "$output" == "/Users/me" ]]
}

@test "~ in the config is the scan root when HOME is not set" {
  # A root schedule has no HOME. The config module only needs ASIMOV_ROOT.
  write_config "[skip_paths]
extra = ~/Music"
  run env -u HOME "${ASIMOV_TEST_BASH:-bash}" -c '
    set -eu
    ASIMOV_CONFIG_FILE="$1/.config/asimov/config" ASIMOV_ROOT="$1"
    . "$2/lib/asimov/config.sh"
    load_config
    printf "%s\n" "${ASIMOV_CONFIG_EXTRA_SKIP_PATHS[@]}"
  ' _ "$HOME" "${BATS_TEST_DIRNAME}/.."
  [[ "$output" == "${HOME}/Music" ]]
}

@test "exits with error for non-existent directory argument" {
  run_asimov /does/not/exist
  [[ "$status" -eq 1 ]]
  [[ "$output" =~ "not a directory" ]]
}

@test "a [sentinels] value that is not a pair is skipped with a warning" {
  create_project "Code/app" "package.json" "node_modules"
  create_project "Code/own" "my.toml" "generated"
  write_config "[sentinels]
extra = node_modules
extra = generated my.toml too
extra = generated my.toml
disabled = vendor"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == *"extra needs a directory and a sentinel, skipping: 'node_modules'"* ]] || return 1
  [[ "$output" == *"skipping: 'generated my.toml too'"* ]] || return 1
  [[ "$output" == *"disabled needs a directory and a sentinel, skipping: 'vendor'"* ]] || return 1
  assert_excluded "${HOME}/Code/app/node_modules" || return 1
  assert_excluded "${HOME}/Code/own/generated" || return 1

  # The cached run reads the same list.
  run_asimov
  [[ "$status" -eq 0 ]]
}

@test "a run that dies on an unbound variable does not exit 0" {
  # A library whose scan command dies halfway, as a bug would.
  cp -R "${BATS_TEST_DIRNAME}/../lib/asimov" "${TEST_TEMP_DIR}/lib"
  echo 'cmd_scan() { echo "$no_such_variable"; }' >> "${TEST_TEMP_DIR}/lib/main.sh"
  ASIMOV_LIB="${TEST_TEMP_DIR}/lib" ASIMOV_DATA="${BATS_TEST_DIRNAME}/../data" run_asimov
  [[ "$output" == *"unbound variable"* ]] || return 1
  [[ "$status" -ne 0 ]]
}

# =============================================================================
# Newlines in folder names: they must never name another folder
# =============================================================================

@test "a newline in a folder name cannot exclude another folder" {
  local evil="Code/x"$'\n'"${HOME}/Documents"$'\n'"y"
  mkdir -p "${HOME}/Documents"
  create_project "$evil" "package.json" "node_modules"
  create_project "Code/app" "package.json" "node_modules"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  refute_excluded "${HOME}/Documents" || return 1
  refute_cached "${HOME}/Documents" || return 1
  assert_excluded "${HOME}/Code/app/node_modules" || return 1
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "a newline above a marker file cannot exclude another folder" {
  local evil="${HOME}/Code/x"$'\n'"${HOME}/Documents"$'\n'"y"
  mkdir -p "${HOME}/Documents" "${evil}/export"
  touch "${evil}/export/.nobackup" "${evil}/.nobackup"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "a newline in a folder matched by a fixed-dir glob cannot exclude another folder" {
  # ~/caches/*/* matches "caches/x<newline>/tmp": its second line is /tmp.
  mkdir -p "${HOME}/caches/x"$'\n'"/tmp"
  write_config "[fixed_dirs]
extra = ~/caches/*/*"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "a directory argument with a newline is refused" {
  mkdir -p "${HOME}/x"$'\n'"y"
  run_asimov "${HOME}/x"$'\n'"y"
  [[ "$status" -eq 1 ]] || return 1
  [[ "$output" == *"newline"* ]]
}

# =============================================================================
# [scan] extra — scan directories beyond home
# =============================================================================

@test "config [scan] extra scans an additional directory alongside home" {
  local external
  external="$(mktemp -d)"
  mkdir -p "${external}/Site/node_modules"
  echo "sentinel" > "${external}/Site/package.json"
  create_project "Code/Home-Project" "package.json" "node_modules"

  write_config "[scan]
extra = ${external}"

  run_asimov
  assert_excluded "${HOME}/Code/Home-Project/node_modules"
  assert_excluded "${external}/Site/node_modules"

  rm -rf "$external"
}

@test "config [scan] extra with a missing directory warns and keeps scanning home" {
  create_project "Code/Home-Project" "package.json" "node_modules"

  write_config "[scan]
extra = /does/not/exist"

  run_asimov
  [[ "$status" -eq 0 ]]
  [[ "$output" =~ "does not exist" ]]
  assert_excluded "${HOME}/Code/Home-Project/node_modules"
}

@test "directory argument overrides config [scan] extra" {
  local external
  external="$(mktemp -d)"
  mkdir -p "${external}/Site/node_modules"
  echo "sentinel" > "${external}/Site/package.json"
  create_project "Code/Home-Project" "package.json" "node_modules"

  write_config "[scan]
extra = ${external}"

  # Explicit path scans only that path; the configured extra dir is ignored.
  run_asimov "${HOME}/Code"
  assert_excluded "${HOME}/Code/Home-Project/node_modules"
  refute_excluded "${external}/Site/node_modules"

  rm -rf "$external"
}

@test "config [scan] extra nested under home is pruned, not scanned twice" {
  create_project "Code/Home-Project" "package.json" "node_modules"

  # ~/Code is already covered by the home scan; listing it must not cause a
  # duplicate exclusion of the same directory.
  write_config "[scan]
extra = ${HOME}/Code"

  run_asimov
  assert_excluded "${HOME}/Code/Home-Project/node_modules"
  [[ "$(count_exclusions)" -eq 1 ]]
}

# =============================================================================
# [scan] dirs — scan only these directories, home not implied
# =============================================================================

@test "config [scan] dirs scans only the listed directory, not home" {
  local external
  external="$(mktemp -d)"
  mkdir -p "${external}/Site/node_modules"
  echo "sentinel" > "${external}/Site/package.json"
  create_project "Code/Home-Project" "package.json" "node_modules"

  write_config "[scan]
dirs = ${external}"

  run_asimov
  assert_excluded "${external}/Site/node_modules"
  refute_excluded "${HOME}/Code/Home-Project/node_modules"
  [[ "$(count_exclusions)" -eq 1 ]]

  rm -rf "$external"
}

@test "config [scan] dirs with multiple entries scans each, home still excluded" {
  local a b
  a="$(mktemp -d)"
  b="$(mktemp -d)"
  mkdir -p "${a}/Site/node_modules"
  echo "sentinel" > "${a}/Site/package.json"
  mkdir -p "${b}/App/node_modules"
  echo "sentinel" > "${b}/App/package.json"
  create_project "Code/Home-Project" "package.json" "node_modules"

  write_config "[scan]
dirs = ${a}
dirs = ${b}"

  run_asimov
  assert_excluded "${a}/Site/node_modules"
  assert_excluded "${b}/App/node_modules"
  refute_excluded "${HOME}/Code/Home-Project/node_modules"
  [[ "$(count_exclusions)" -eq 2 ]]

  rm -rf "$a" "$b"
}

@test "config [scan] dirs includes home only when listed explicitly" {
  create_project "Code/Home-Project" "package.json" "node_modules"

  write_config "[scan]
dirs = ${HOME}"

  run_asimov
  assert_excluded "${HOME}/Code/Home-Project/node_modules"
}

@test "config [scan] dirs with a missing directory warns and scans the rest" {
  local external
  external="$(mktemp -d)"
  mkdir -p "${external}/Site/node_modules"
  echo "sentinel" > "${external}/Site/package.json"

  write_config "[scan]
dirs = /does/not/exist
dirs = ${external}"

  run_asimov
  [[ "$status" -eq 0 ]]
  [[ "$output" =~ "does not exist" ]]
  assert_excluded "${external}/Site/node_modules"

  rm -rf "$external"
}

@test "config [scan] dirs all missing exits with an error" {
  write_config "[scan]
dirs = /does/not/exist"

  run_asimov
  [[ "$status" -eq 1 ]]
  [[ "$output" =~ "none of the" ]]
}

@test "config [scan] dirs takes precedence over [scan] extra, with a warning" {
  local only
  only="$(mktemp -d)"
  mkdir -p "${only}/Site/node_modules"
  echo "sentinel" > "${only}/Site/package.json"

  local extra
  extra="$(mktemp -d)"
  mkdir -p "${extra}/Other/node_modules"
  echo "sentinel" > "${extra}/Other/package.json"

  write_config "[scan]
dirs = ${only}
extra = ${extra}"

  run_asimov
  [[ "$output" == *"ignoring [scan] extra"* ]]
  assert_excluded "${only}/Site/node_modules"
  refute_excluded "${extra}/Other/node_modules"

  rm -rf "$only" "$extra"
}

@test "config [scan] dirs narrows a cache built from a wider scan" {
  create_project "Code/Home-Project" "package.json" "node_modules"
  create_project "Other/Side-Project" "package.json" "node_modules"

  # A cache left over from an earlier full-home run holds both paths. Narrowing
  # the scan roots must drop the out-of-scope one on read rather than re-exclude it.
  write_path_cache "${HOME}/Code/Home-Project/node_modules" \
                   "${HOME}/Other/Side-Project/node_modules"

  write_config "[scan]
dirs = ${HOME}/Code"

  run_asimov
  assert_excluded "${HOME}/Code/Home-Project/node_modules"
  refute_excluded "${HOME}/Other/Side-Project/node_modules"
}

@test "directory argument overrides config [scan] dirs" {
  local external
  external="$(mktemp -d)"
  mkdir -p "${external}/Site/node_modules"
  echo "sentinel" > "${external}/Site/package.json"
  create_project "Code/Home-Project" "package.json" "node_modules"

  write_config "[scan]
dirs = ${external}"

  run_asimov "${HOME}/Code"
  assert_excluded "${HOME}/Code/Home-Project/node_modules"
  refute_excluded "${external}/Site/node_modules"

  rm -rf "$external"
}

# =============================================================================
# --verbose
# =============================================================================

@test "default output hides already-excluded messages" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov
  assert_excluded "${HOME}/Code/My-Project/node_modules"

  # Simulate mdfind reporting the already-excluded path
  ASIMOV_TEST_MDFIND_RESULTS="${TEST_TEMP_DIR}/.mdfind_results"
  export ASIMOV_TEST_MDFIND_RESULTS
  echo "${HOME}/Code/My-Project/node_modules" > "$ASIMOV_TEST_MDFIND_RESULTS"

  # Run again — directory is already excluded but message is hidden without --verbose
  run_asimov
  [[ "$output" != *"already excluded"* ]]
}

@test "verbose shows already-excluded messages" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov
  assert_excluded "${HOME}/Code/My-Project/node_modules"

  # Simulate mdfind reporting the already-excluded path
  ASIMOV_TEST_MDFIND_RESULTS="${TEST_TEMP_DIR}/.mdfind_results"
  export ASIMOV_TEST_MDFIND_RESULTS
  echo "${HOME}/Code/My-Project/node_modules" > "$ASIMOV_TEST_MDFIND_RESULTS"

  # Run again with --verbose
  run_asimov --verbose
  [[ "$output" == *"already excluded"* ]]
}

# =============================================================================
# --quiet
# =============================================================================

@test "quiet mode suppresses all non-error output" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov --quiet
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
  assert_excluded "${HOME}/Code/My-Project/node_modules"
}

@test "quiet mode still shows errors on stderr" {
  create_project "Code/Bad-Project" "package.json" "node_modules"

  ASIMOV_TEST_TMUTIL_FAIL_PATHS="${TEST_TEMP_DIR}/.tmutil_fail_paths"
  export ASIMOV_TEST_TMUTIL_FAIL_PATHS
  echo "${HOME}/Code/Bad-Project/node_modules" > "$ASIMOV_TEST_TMUTIL_FAIL_PATHS"

  run_asimov --quiet
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"failed to exclude"* ]]
}

@test "quiet and verbose together exits with error" {
  run_asimov --quiet --verbose
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"mutually exclusive"* ]]
}

# =============================================================================
# Flag combinations
# =============================================================================

@test "dry-run with verbose shows would-exclude messages" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov --dry-run --verbose
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Would exclude"* ]]
  [[ "$output" == *"node_modules"* ]]
}

@test "dry-run with quiet suppresses output" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov --dry-run --quiet
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
}

# =============================================================================
# --dry-run
# =============================================================================

@test "dry-run prints would-exclude but does not call tmutil" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov --dry-run
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Would exclude"* ]]
  [[ "$output" == *"node_modules"* ]]
  [[ "$output" == *"Would exclude"*"directories"* ]]
  [[ "$output" != *"totalling"* ]]
  # Mock tmutil should not have recorded any exclusion
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "--stats survives a subfolder that cannot be read" {
  [[ "$(id -u)" -ne 0 ]] || skip "chmod-based tests are meaningless as root"
  create_project "Code/app" "package.json" "node_modules"
  mkdir "${HOME}/Code/app/node_modules/locked"
  chmod 000 "${HOME}/Code/app/node_modules/locked"
  run_asimov --dry-run --stats
  chmod 700 "${HOME}/Code/app/node_modules/locked"
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" != *"syntax error"* ]] || return 1
  [[ "$output" == *"Would exclude 1 directories"* ]]
}

@test "dry-run with --stats shows size in per-path output and total" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov --dry-run --stats
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Would exclude"* ]]
  [[ "$output" == *"totalling"* ]]
  [[ "$output" =~ totalling\ [0-9]+[KMG]\. ]]
  [[ "$(count_exclusions)" -eq 0 ]]
}

# Issue #19: --dry-run must run the same tmutil isexcluded ground-truth guard as
# a real run, so its preview never claims it would exclude a path that Time
# Machine already covers via an excluded ancestor (e.g. a manually excluded
# ~/.nvm). Such exclusions are often path-based and NOT reported by Spotlight,
# so the Layer-1 cache misses them and only the Layer-3 guard catches them.

@test "dry-run does not list a dependency dir already covered by an excluded ancestor (issue #19)" {
  create_project "Projects/app" "package.json" "node_modules"
  # Manual Time Machine exclusion of the parent that Spotlight does not report.
  echo "${HOME}/Projects/app" > "$ASIMOV_TEST_EXCLUSIONS"

  run_asimov --dry-run
  [[ "$status" -eq 0 ]]
  [[ "$output" != *"Would exclude: ${HOME}/Projects/app/node_modules"* ]]
  [[ "$output" == *"No directories would be excluded."* ]]
}

@test "dry-run lists a not-yet-excluded dependency dir without excluding it" {
  create_project "Projects/app" "package.json" "node_modules"
  run_asimov --dry-run
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Would exclude: ${HOME}/Projects/app/node_modules"* ]]
  refute_excluded "${HOME}/Projects/app/node_modules"
}

@test "real run skips a dependency dir already covered by an excluded ancestor (dry-run parity)" {
  create_project "Projects/app" "package.json" "node_modules"
  echo "${HOME}/Projects/app" > "$ASIMOV_TEST_EXCLUSIONS"

  run_asimov
  [[ "$status" -eq 0 ]]
  # Only the pre-existing parent exclusion remains; node_modules is not re-added.
  [[ "$(count_exclusions)" -eq 1 ]]
  refute_excluded "${HOME}/Projects/app/node_modules"
}

# --- prune ---

@test "prune reports a sticky exclusion whose directory no longer exists" {
  mkdir -p "${HOME}/Keep"
  write_sticky_exclusions "${HOME}/Keep" "${HOME}/Deleted"

  run_asimov prune
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Stale Time Machine exclusions (1)"* ]]
  [[ "$output" == *"${HOME}/Deleted"* ]]
  [[ "$output" != *"${HOME}/Keep "* ]]
}

@test "prune prints the removal command rather than running it" {
  write_sticky_exclusions "${HOME}/Deleted"

  run_asimov prune
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"sudo tmutil removeexclusion -p ${HOME}/Deleted"* ]]
  # Read-only: the mock tmutil database is untouched.
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "prune knows a sticky path with non-ASCII letters exists" {
  mkdir -p "${HOME}/Café"
  write_sticky_exclusions "${HOME}/Café"
  run_asimov prune
  [[ "$output" == *"No stale exclusions"* ]]
}

@test "prune prints a removal command that is safe to paste" {
  write_sticky_exclusions "${HOME}/Old stuff; x"
  run_asimov prune
  [[ "$output" == *"sudo tmutil removeexclusion -p ${HOME}/Old\\ stuff\\;\\ x"* ]]
}

@test "prune reports a clean bill of health when every sticky entry exists" {
  mkdir -p "${HOME}/Keep"
  write_sticky_exclusions "${HOME}/Keep"

  run_asimov prune
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"No stale exclusions"* ]]
  [[ "$output" == *"1 sticky entries"* ]]
}

@test "prune handles a Mac with no sticky exclusions at all" {
  export ASIMOV_TM_PLIST="${TEST_TEMP_DIR}/missing.plist"

  run_asimov prune
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"No sticky Time Machine exclusions"* ]]
}

@test "prune drops cache entries whose directory is gone and keeps the rest" {
  mkdir -p "${HOME}/Projects/app/node_modules"
  write_path_cache "${HOME}/Projects/app/node_modules" "${HOME}/Projects/gone/node_modules"

  run_asimov prune
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Asimov cache: 1 stale entry dropped."* ]]
  assert_cached "${HOME}/Projects/app/node_modules"
  refute_cached "${HOME}/Projects/gone/node_modules"
}

@test "prune says so when the cache has nothing to drop" {
  mkdir -p "${HOME}/Projects/app/node_modules"
  write_path_cache "${HOME}/Projects/app/node_modules"

  run_asimov prune
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Asimov cache: nothing to prune."* ]]
}

@test "prune --quiet prints nothing but still compacts the cache" {
  write_sticky_exclusions "${HOME}/Deleted"
  mkdir -p "${HOME}/Projects/app/node_modules"
  write_path_cache "${HOME}/Projects/app/node_modules" "${HOME}/Projects/gone/node_modules"

  run_asimov prune --quiet
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
  refute_cached "${HOME}/Projects/gone/node_modules"
  assert_cached "${HOME}/Projects/app/node_modules"
}

@test "prune is listed in the help output" {
  run_asimov --help
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"asimov prune"* ]]
}

@test "a directory named prune is still scannable as a path" {
  mkdir -p "${HOME}/prune/app/node_modules"
  echo "sentinel" > "${HOME}/prune/app/package.json"

  run_asimov --dry-run "${HOME}/prune"
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Would exclude: ${HOME}/prune/app/node_modules"* ]]
}

@test "checks uncached candidates together and preserves mixed exclusion status" {
  create_project "Code/already excluded" "package.json" "node_modules"
  create_project "Code/new project" "package.json" "node_modules"
  echo "${HOME}/Code/already excluded/node_modules" > "$ASIMOV_TEST_EXCLUSIONS"
  log_tmutil_calls
  run_asimov --no-cache --dry-run
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == *"Would exclude: ${HOME}/Code/new project/node_modules"* ]] || return 1
  [[ "$output" != *"Would exclude: ${HOME}/Code/already excluded/node_modules"* ]] || return 1
  [[ "$(tmutil_calls isexcluded | wc -l | tr -d ' ')" -eq 1 ]] || return 1
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "falls back to one check per path when the batched check fails" {
  create_project "Code/already excluded" "package.json" "node_modules"
  create_project "Code/new project" "package.json" "node_modules"
  echo "${HOME}/Code/already excluded/node_modules" > "$ASIMOV_TEST_EXCLUSIONS"
  # The batch answers for one path, then crashes; per-path checks still work.
  ASIMOV_TEST_TMUTIL_ISEXCLUDED_LIMIT=1 run_asimov --no-cache --dry-run
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == *"Would exclude: ${HOME}/Code/new project/node_modules"* ]] || return 1
  [[ "$output" != *"Would exclude: ${HOME}/Code/already excluded/node_modules"* ]]
}

# =============================================================================
# Application caches ([app_caches], data/app-caches.tsv)
# =============================================================================

# Create a directory under ~/Library/Application Support.
create_app_support_dir() {
  mkdir -p "${HOME}/Library/Application Support/$1"
}

enable_app_caches() {
  write_config "[app_caches]
enabled = true"
}

@test "app caches: not excluded by default" {
  create_app_support_dir "Spotify/PersistentCache"
  run_asimov
  [[ "$status" -eq 0 ]]
  refute_excluded "${HOME}/Library/Application Support/Spotify/PersistentCache"
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "app caches: not excluded when explicitly disabled" {
  create_app_support_dir "Spotify/PersistentCache"
  write_config "[app_caches]
enabled = false"
  run_asimov
  refute_excluded "${HOME}/Library/Application Support/Spotify/PersistentCache"
}

@test "app caches: excluded when enabled" {
  create_app_support_dir "Spotify/PersistentCache"
  enable_app_caches
  run_asimov
  assert_excluded "${HOME}/Library/Application Support/Spotify/PersistentCache"
}

@test "app caches: matches a named cache one level below Application Support" {
  create_app_support_dir "discord/Cache"
  create_app_support_dir "Code/CachedExtensionVSIXs"
  enable_app_caches
  run_asimov
  assert_excluded "${HOME}/Library/Application Support/discord/Cache"
  assert_excluded "${HOME}/Library/Application Support/Code/CachedExtensionVSIXs"
}

@test "app caches: matches Chromium caches two and three levels down" {
  create_app_support_dir "Arc/User Data/Code Cache"
  create_app_support_dir "Google/Chrome/component_crx_cache"
  create_app_support_dir "Figma/DesktopProfile/v20/Code Cache"
  enable_app_caches
  run_asimov
  assert_excluded "${HOME}/Library/Application Support/Arc/User Data/Code Cache"
  assert_excluded "${HOME}/Library/Application Support/Google/Chrome/component_crx_cache"
  assert_excluded "${HOME}/Library/Application Support/Figma/DesktopProfile/v20/Code Cache"
}

@test "app caches: a generic Cache deeper than one level is left alone" {
  # Too generic a name to trust below the app folder itself.
  create_app_support_dir "Notion/Partitions/notion/Cache"
  create_app_support_dir "SomeApp/data/Cache"
  enable_app_caches
  run_asimov
  refute_excluded "${HOME}/Library/Application Support/Notion/Partitions/notion/Cache"
  refute_excluded "${HOME}/Library/Application Support/SomeApp/data/Cache"
}

@test "app caches: leaves non-cache directories alone" {
  create_app_support_dir "Code/User"
  create_app_support_dir "Google/Chrome/Default"
  enable_app_caches
  run_asimov
  refute_excluded "${HOME}/Library/Application Support/Code/User"
  refute_excluded "${HOME}/Library/Application Support/Google/Chrome/Default"
}

@test "app caches: matches all four Chromium shader caches" {
  create_app_support_dir "Chromium/GraphiteDawnCache"
  create_app_support_dir "Chromium/GrShaderCache"
  create_app_support_dir "Chromium/ShaderCache"
  create_app_support_dir "Chromium/DawnWebGPUCache"
  enable_app_caches
  run_asimov
  assert_excluded "${HOME}/Library/Application Support/Chromium/GraphiteDawnCache"
  assert_excluded "${HOME}/Library/Application Support/Chromium/GrShaderCache"
  assert_excluded "${HOME}/Library/Application Support/Chromium/ShaderCache"
  assert_excluded "${HOME}/Library/Application Support/Chromium/DawnWebGPUCache"
}

@test "app caches: matches on-device model stores for any Chromium browser" {
  create_app_support_dir "Microsoft Edge/OptGuideOnDeviceModel"
  create_app_support_dir "BraveSoftware/Brave-Browser/optimization_guide_model_store"
  enable_app_caches
  run_asimov
  assert_excluded "${HOME}/Library/Application Support/Microsoft Edge/OptGuideOnDeviceModel"
  assert_excluded "${HOME}/Library/Application Support/BraveSoftware/Brave-Browser/optimization_guide_model_store"
}

@test "app caches: excludes the service-worker CacheStorage and ScriptCache" {
  create_app_support_dir "Asana/Service Worker/CacheStorage"
  create_app_support_dir "Google/Chrome/Default/Service Worker/ScriptCache"
  create_app_support_dir "Arc/User Data/Profile 3/Service Worker/CacheStorage"
  enable_app_caches
  run_asimov
  assert_excluded "${HOME}/Library/Application Support/Asana/Service Worker/CacheStorage"
  assert_excluded "${HOME}/Library/Application Support/Google/Chrome/Default/Service Worker/ScriptCache"
  assert_excluded "${HOME}/Library/Application Support/Arc/User Data/Profile 3/Service Worker/CacheStorage"
}

@test "app caches: leaves the service-worker Database and its parent alone" {
  # Database/ holds the worker registrations: losing it logs you out of web apps.
  create_app_support_dir "Asana/Service Worker/CacheStorage"
  create_app_support_dir "Asana/Service Worker/Database"
  enable_app_caches
  run_asimov
  refute_excluded "${HOME}/Library/Application Support/Asana/Service Worker"
  refute_excluded "${HOME}/Library/Application Support/Asana/Service Worker/Database"
}

@test "app caches: a cache matched at two depths is excluded once" {
  create_app_support_dir "Foo/Caches/Code Cache"
  enable_app_caches
  run_asimov
  assert_excluded "${HOME}/Library/Application Support/Foo/Caches"
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "app caches: dry run excludes nothing" {
  create_app_support_dir "Spotify/PersistentCache"
  enable_app_caches
  run_asimov --dry-run
  [[ "$output" == *"Would exclude: ${HOME}/Library/Application Support/Spotify/PersistentCache"* ]]
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "prune lists app caches still excluded once [app_caches] is off" {
  create_app_support_dir "Spotify/PersistentCache"
  create_app_support_dir "discord/Cache"
  enable_app_caches
  run_asimov
  assert_excluded "${HOME}/Library/Application Support/Spotify/PersistentCache"

  write_config "[app_caches]
enabled = false"
  run_asimov prune

  [[ "$status" -eq 0 ]]
  [[ "$output" == *"App caches still excluded (2)"* ]]
  [[ "$output" == *"tmutil removeexclusion ${HOME}/Library/Application\\ Support/Spotify/PersistentCache"* ]]
  # Read-only: the exclusions are still there.
  assert_excluded "${HOME}/Library/Application Support/Spotify/PersistentCache"
}

@test "prune does not list app caches while [app_caches] is on" {
  create_app_support_dir "Spotify/PersistentCache"
  enable_app_caches
  run_asimov
  run_asimov prune
  [[ "$status" -eq 0 ]]
  [[ "$output" != *"App caches still excluded"* ]]
}

@test "prune does not list app-cache folders that were never excluded" {
  create_app_support_dir "Spotify/PersistentCache"
  run_asimov prune
  [[ "$status" -eq 0 ]]
  [[ "$output" != *"App caches still excluded"* ]]
}

# =============================================================================
# Marker files (CACHEDIR.TAG and .nobackup, [markers])
# =============================================================================

# Create a folder with a valid CACHEDIR.TAG in it.
#
# Usage: create_tagged_dir <path>
create_tagged_dir() {
  mkdir -p "$1"
  printf 'Signature: 8a477f597d28d172789f06886806bc55\n# comment\n' > "${1}/CACHEDIR.TAG"
}

@test "excludes a folder with a CACHEDIR.TAG, also hidden or oddly named" {
  create_tagged_dir "${HOME}/Code/app/.mypy_cache"
  create_tagged_dir "${HOME}/Code/it's \$(odd) [x]"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Code/app/.mypy_cache" || return 1
  assert_excluded "${HOME}/Code/it's \$(odd) [x]" || return 1
  [[ "$(count_exclusions)" -eq 2 ]]
}

@test "accepts a CACHEDIR.TAG without a trailing newline" {
  mkdir -p "${HOME}/Code/cache"
  printf 'Signature: 8a477f597d28d172789f06886806bc55' > "${HOME}/Code/cache/CACHEDIR.TAG"
  run_asimov
  assert_excluded "${HOME}/Code/cache"
}

@test "ignores a CACHEDIR.TAG with a wrong or missing signature" {
  mkdir -p "${HOME}/Code/wrong" "${HOME}/Code/empty" "${HOME}/Code/late"
  echo "Signature: 00000000000000000000000000000000" > "${HOME}/Code/wrong/CACHEDIR.TAG"
  : > "${HOME}/Code/empty/CACHEDIR.TAG"
  printf '\nSignature: 8a477f597d28d172789f06886806bc55\n' > "${HOME}/Code/late/CACHEDIR.TAG"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "excludes a folder with a .nobackup file, whatever it contains" {
  mkdir -p "${HOME}/exports"
  : > "${HOME}/exports/.nobackup"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/exports" || return 1
  assert_cached "${HOME}/exports"
}

@test "ignores marker files when [markers] is off" {
  write_config "[markers]
enabled = false"
  create_tagged_dir "${HOME}/Code/cache"
  mkdir -p "${HOME}/exports"
  : > "${HOME}/exports/.nobackup"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "a marker in the home folder does not exclude home" {
  export HOME="${TEST_TEMP_DIR}/users/me"
  mkdir -p "$HOME"
  : > "${HOME}/.nobackup"
  create_tagged_dir "$HOME"
  create_project "Code/app" "package.json" "node_modules"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  refute_excluded "$HOME" || return 1
  refute_cached "$HOME" || return 1
  assert_excluded "${HOME}/Code/app/node_modules" || return 1

  # A scan that starts above home must not exclude it either.
  run_asimov --no-cache "${HOME%/*}"
  refute_excluded "$HOME"
}

@test "a marker in a scan root does not exclude the root, however it is spelled" {
  mkdir -p "${HOME}/Work [x]/export"
  : > "${HOME}/Work [x]/.nobackup"
  : > "${HOME}/Work [x]/export/.nobackup"
  run_asimov --no-cache "${HOME}/Work [x]/"
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(count_exclusions)" -eq 1 ]] || return 1
  grep -q 'export$' "$ASIMOV_TEST_EXCLUSIONS"
}

@test "matches nested in a marked folder cost no tmutil call of their own" {
  create_tagged_dir "${HOME}/Code/cache"
  create_tagged_dir "${HOME}/Code/cache/a/b"
  create_project "Code/cache/app" "package.json" "node_modules"
  # Sorts between Code/cache and Code/cache/a.
  create_tagged_dir "${HOME}/Code/cache-2"
  log_tmutil_calls
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Code/cache" || return 1
  assert_excluded "${HOME}/Code/cache-2" || return 1
  [[ "$(tmutil_calls addexclusion | wc -l)" -eq 2 ]]
}

@test "a marked folder that is already excluded is not excluded again" {
  create_tagged_dir "${HOME}/Code/cache"
  run_asimov
  log_tmutil_calls
  run_asimov --full-scan
  [[ "$status" -eq 0 ]] || return 1
  [[ -z "$(tmutil_calls addexclusion)" ]]
}

@test "marker files respect skip paths and are not followed through symlinks" {
  write_config "[markers]
enabled = true
[skip_paths]
extra = ~/Music"
  create_tagged_dir "${HOME}/Library/cache"
  create_tagged_dir "${HOME}/Music/cache"
  mkdir -p "${HOME}/Code/linked-marker"
  ln -s "${HOME}/Library" "${HOME}/Code/link"
  ln -s "${HOME}/Library/cache/CACHEDIR.TAG" "${HOME}/Code/linked-marker/CACHEDIR.TAG"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "--dry-run previews marked folders without excluding them" {
  create_tagged_dir "${HOME}/Code/cache"
  mkdir -p "${HOME}/exports"
  : > "${HOME}/exports/.nobackup"
  run_asimov --dry-run
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == *"Would exclude: ${HOME}/Code/cache"* ]] || return 1
  [[ "$output" == *"Would exclude: ${HOME}/exports"* ]] || return 1
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "a new install uses marker files, and keeps doing so" {
  mkdir -p "${HOME}/Code/export" "${HOME}/Code/later"
  touch "${HOME}/Code/export/.nobackup"

  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Code/export" || return 1
  grep -q '^enabled = true' "${HOME}/.config/asimov/config" || return 1

  touch "${HOME}/Code/later/.nobackup"
  run_asimov --full-scan
  assert_excluded "${HOME}/Code/later"
}

@test "an upgrade without a config file does not start using marker files" {
  mkdir -p "${HOME}/.cache/asimov" "${HOME}/Code/export"
  touch "${HOME}/Code/export/.nobackup"

  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  refute_excluded "${HOME}/Code/export" || return 1
  [[ ! -e "${HOME}/.config/asimov/config" ]]
}

@test "an existing config file is not changed and marker files stay off" {
  write_config "[scan]
extra = ${HOME}/Code"
  mkdir -p "${HOME}/Code/export"
  touch "${HOME}/Code/export/.nobackup"
  local before
  before="$(cat "${HOME}/.config/asimov/config")"

  run_asimov
  refute_excluded "${HOME}/Code/export" || return 1
  [[ "$(cat "${HOME}/.config/asimov/config")" == "$before" ]]
}

@test "a dry run on a new install shows marked folders but writes no config" {
  mkdir -p "${HOME}/Code/export"
  touch "${HOME}/Code/export/.nobackup"

  run_asimov --dry-run
  [[ "$output" == *"Would exclude: ${HOME}/Code/export"* ]] || return 1
  [[ ! -e "${HOME}/.config" ]]
}

@test "a dry run with --full-scan keeps the saved state" {
  create_project "Code/app" "package.json" "node_modules"
  run_asimov
  local before
  before="$(cat "${HOME}/.cache/asimov/excluded")"
  [[ -n "$before" ]] || return 1

  run_asimov --dry-run --full-scan
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(cat "${HOME}/.cache/asimov/excluded")" == "$before" ]]
}
