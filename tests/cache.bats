#!/usr/bin/env bats
#
# Cache tests: path cache creation, cached runs, incremental discovery, flags.

load test_helper

# =============================================================================
# First run — cache creation
# =============================================================================

@test "first run creates cache file" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov
  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/My-Project/node_modules"
  [[ -f "${HOME}/.cache/asimov/paths" ]]
  assert_cached "${HOME}/Code/My-Project/node_modules"
}

@test "first run with no matches creates cache with only header" {
  run_asimov
  [[ "$status" -eq 0 ]]
  [[ -f "${HOME}/.cache/asimov/paths" ]]
  # Cache should exist but contain no paths (just the header comment)
  local path_count
  path_count="$(read_path_cache | wc -l | tr -d ' ')"
  [[ "$path_count" -eq 0 ]]
}

# =============================================================================
# Cached run — uses cache, skips find
# =============================================================================

@test "cached run uses cache and excludes paths" {
  create_project "Code/My-Project" "package.json" "node_modules"
  # First run: full scan, creates cache
  run_asimov
  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/My-Project/node_modules"
  assert_cached "${HOME}/Code/My-Project/node_modules"

  # Second run: should use cache (output says "Using cached paths")
  run_asimov
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Using cached paths"* ]]
}

@test "stale paths are removed from cache" {
  create_project "Code/My-Project" "package.json" "node_modules"
  create_project "Code/Stale-Project" "Cargo.toml" "target"

  # First run: both projects get cached
  run_asimov
  assert_cached "${HOME}/Code/My-Project/node_modules"
  assert_cached "${HOME}/Code/Stale-Project/target"

  # Remove the stale project directory
  rm -rf "${HOME}/Code/Stale-Project"

  # Second run: stale path should be removed from cache
  run_asimov
  assert_cached "${HOME}/Code/My-Project/node_modules"
  refute_cached "${HOME}/Code/Stale-Project/target"
}

# =============================================================================
# Incremental discovery via mdfind
# =============================================================================

@test "incremental discovery finds new projects via mdfind" {
  create_project "Code/Existing-Project" "package.json" "node_modules"

  # First run: creates cache with existing project
  run_asimov
  assert_excluded "${HOME}/Code/Existing-Project/node_modules"
  assert_cached "${HOME}/Code/Existing-Project/node_modules"

  # Create a new project that wasn't there during the first scan
  create_project "Code/New-Project" "Cargo.toml" "target"

  # Set up mdfind to report the new project's directory
  ASIMOV_TEST_MDFIND_SENTINEL_RESULTS="${TEST_TEMP_DIR}/.mdfind_sentinel_results"
  export ASIMOV_TEST_MDFIND_SENTINEL_RESULTS
  echo "${HOME}/Code/New-Project/target" > "$ASIMOV_TEST_MDFIND_SENTINEL_RESULTS"

  # Second run: should discover the new project via mdfind
  run_asimov
  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/New-Project/target"
  assert_cached "${HOME}/Code/New-Project/target"
}

@test "incremental discovery matches glob sentinels, also under a glob-like parent" {
  create_project "Code/Existing-Project" "package.json" "node_modules"
  run_asimov
  assert_cached "${HOME}/Code/Existing-Project/node_modules"

  create_project "Code/App" "App.xcodeproj" "DerivedData"
  create_project "Code/[x]*Odd" "Odd.csproj" "obj"
  mkdir -p "${HOME}/Code/NoProj/DerivedData"

  ASIMOV_TEST_MDFIND_SENTINEL_RESULTS="${TEST_TEMP_DIR}/.mdfind_sentinel_results"
  export ASIMOV_TEST_MDFIND_SENTINEL_RESULTS
  printf '%s\n' "${HOME}/Code/App/DerivedData" "${HOME}/Code/[x]*Odd/obj" \
    "${HOME}/Code/NoProj/DerivedData" > "$ASIMOV_TEST_MDFIND_SENTINEL_RESULTS"

  run_asimov
  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/App/DerivedData"
  assert_excluded "${HOME}/Code/[x]*Odd/obj"
  refute_excluded "${HOME}/Code/NoProj/DerivedData"
}

@test "candidates are compared with cached paths literally, not as patterns" {
  local d
  # A cached path covers what is inside it, not a sibling whose name starts the same.
  for d in "Code/a.b*[x] é/node_modules" "Code/a.b*[x] é/node_modules/dep/node_modules" \
           "Code/aXbb x é/node_modules" "Code/a.b*[x] é-2/node_modules"; do
    create_project "${d%/node_modules}" "package.json" "node_modules"
  done
  write_path_cache "${HOME}/Code/a.b*[x] é/node_modules"
  export ASIMOV_TEST_MDFIND_SENTINEL_RESULTS="${TEST_TEMP_DIR}/.mdfind_sentinel_results"
  find "${HOME}/Code" -name node_modules > "$ASIMOV_TEST_MDFIND_SENTINEL_RESULTS"
  # Nothing is excluded yet, so this also covers the empty excluded list.
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Code/a.b*[x] é/node_modules" || return 1
  assert_excluded "${HOME}/Code/aXbb x é/node_modules" || return 1
  assert_excluded "${HOME}/Code/a.b*[x] é-2/node_modules" || return 1
  [[ "$(count_exclusions)" -eq 3 ]]
}

@test "paths Spotlight reports as excluded are matched whole and literally" {
  create_project "Code/a.b [x] é" "package.json" "node_modules"
  create_project "Code/aXb x é" "package.json" "node_modules"
  export ASIMOV_TEST_MDFIND_RESULTS="${TEST_TEMP_DIR}/.mdfind_results"
  printf '%s\n' "${HOME}/Code/a.b [x] é/node_modules" "${HOME}/Code/aXb x é" > "$ASIMOV_TEST_MDFIND_RESULTS"
  run_asimov --no-cache
  [[ "$status" -eq 0 ]] || return 1
  refute_excluded "${HOME}/Code/a.b [x] é/node_modules" || return 1
  assert_excluded "${HOME}/Code/aXb x é/node_modules"
}

@test "a folder seen without its sentinel is found once the sentinel exists" {
  write_path_cache
  mkdir -p "${HOME}/Code/Late/target"
  export ASIMOV_TEST_MDFIND_SENTINEL_RESULTS="${TEST_TEMP_DIR}/.mdfind_sentinel_results"
  echo "${HOME}/Code/Late/target" > "$ASIMOV_TEST_MDFIND_SENTINEL_RESULTS"
  # A list of misses left by an older version must not hide it either.
  echo "${HOME}/Code/Late/target" > "${HOME}/.cache/asimov/mdfind_seen"
  run_asimov
  refute_excluded "${HOME}/Code/Late/target" || return 1
  refute_cached "${HOME}/Code/Late/target" || return 1

  touch "${HOME}/Code/Late/Cargo.toml"
  run_asimov
  assert_excluded "${HOME}/Code/Late/target" || return 1
  assert_cached "${HOME}/Code/Late/target"
}

@test "glob folder names and glob skip paths work the same in a full and a cached run" {
  create_project "Code/cpp" "CMakeLists.txt" "cmake-build-debug"
  create_project "Code/cpp-2" "CMakeLists.txt" "cmake-build-a b"
  create_project "Old-1/app" "package.json" "node_modules"
  write_config "[sentinels]
extra = cmake-build-* CMakeLists.txt
[skip_paths]
extra = ~/Old-*"
  run_asimov --no-cache
  local full
  full="$(sort "$ASIMOV_TEST_EXCLUSIONS")"
  [[ "$(count_exclusions)" -eq 2 ]] || return 1

  : > "$ASIMOV_TEST_EXCLUSIONS"
  write_path_cache
  export ASIMOV_TEST_MDFIND_SENTINEL_RESULTS="${TEST_TEMP_DIR}/.mdfind_sentinel_results"
  printf '%s\n' "${HOME}/Code/cpp/cmake-build-debug" "${HOME}/Code/cpp-2/cmake-build-a b" \
    "${HOME}/Old-1/app/node_modules" > "$ASIMOV_TEST_MDFIND_SENTINEL_RESULTS"
  run_asimov
  [[ "$output" == *"Using cached paths"* ]] || return 1
  [[ "$(sort "$ASIMOV_TEST_EXCLUSIONS")" == "$full" ]]
}

# =============================================================================
# Spotlight blind spots
# =============================================================================

# Mark children of $HOME as not indexed by Spotlight, and log every lookup.
blind_spots() {
  # As from a terminal: a scheduled run does not search them every time.
  export ASIMOV_INTERACTIVE=1
  export ASIMOV_TEST_MDFIND_BLIND_SPOTS="${TEST_TEMP_DIR}/blind-spots"
  export ASIMOV_TEST_MDFIND_PROBES="${TEST_TEMP_DIR}/probes"
  : > "$ASIMOV_TEST_MDFIND_PROBES"
  local name
  for name in "$@"; do printf '%s\n' "${HOME}/${name}"; done > "$ASIMOV_TEST_MDFIND_BLIND_SPOTS"
}

@test "blind spot: a cached run finds a new project there" {
  write_path_cache
  create_project "Private Code/New Project" "package.json" "node_modules"
  blind_spots "Private Code"

  run_asimov --verbose
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == *"Using cached paths"* ]] || return 1
  [[ "$output" == *"Searching 1 folder(s) that Spotlight does not index"* ]] || return 1
  [[ "$output" == *"Spotlight blind spot: ${HOME}/Private Code"* ]] || return 1
  assert_excluded "${HOME}/Private Code/New Project/node_modules"
  assert_cached "${HOME}/Private Code/New Project/node_modules"
}

# Add project $1, do a scheduled run, and tell if that run found it.
scheduled_run_finds() {
  create_project "$1" "package.json" "node_modules"
  ASIMOV_INTERACTIVE=0 run_asimov
  [[ "$status" -eq 0 ]] && grep -Fxq "${HOME}/$1/node_modules" "$ASIMOV_TEST_EXCLUSIONS"
}

@test "blind spot: a scheduled run searches once a day, and after a config change" {
  mkdir -p "${HOME}/Private/Old/src"
  blind_spots "Private"
  local stamp="${HOME}/.cache/asimov/deep_search"
  write_path_cache
  scheduled_run_finds "Private/A" || return 1
  ! scheduled_run_finds "Private/B" || return 1

  # A daily schedule that starts a little early still searches.
  printf '%s\n' "$(( $(date +%s) - 86390 ))" > "$stamp"
  scheduled_run_finds "Private/C" || return 1
  ! scheduled_run_finds "Private/D" || return 1

  write_config "# changed"
  touch -t 203001010000 "${HOME}/.config/asimov/config"
  scheduled_run_finds "Private/E" || return 1
  touch -t 200001010000 "${HOME}/.config/asimov/config"
  ! scheduled_run_finds "Private/F" || return 1

  echo broken > "$stamp"
  scheduled_run_finds "Private/G" || return 1

  # A run from a terminal always searches.
  create_project "Private/H" "package.json" "node_modules"
  run_asimov
  assert_excluded "${HOME}/Private/H/node_modules"
}

@test "[cache] read = false: a scheduled run does the full scan once a day" {
  write_config "[cache]
read = false"
  touch -t 200001010000 "${HOME}/.config/asimov/config"
  scheduled_run_finds "Code/a" || return 1
  ! scheduled_run_finds "Code/b" || return 1
  printf '%s\n' "$(( $(date +%s) - 86390 ))" > "${HOME}/.cache/asimov/deep_search"
  scheduled_run_finds "Code/c" || return 1
  assert_excluded "${HOME}/Code/b/node_modules"
}

@test "blind spot: remembered, so the next run does not ask Spotlight again" {
  write_path_cache
  create_project "Private/Old" "package.json" "node_modules"
  blind_spots "Private"
  run_asimov --quiet
  [[ "$(wc -l < "$ASIMOV_TEST_MDFIND_PROBES")" -eq 1 ]] || return 1

  create_project "Private/New" "package.json" "node_modules"
  run_asimov --quiet
  [[ "$(wc -l < "$ASIMOV_TEST_MDFIND_PROBES")" -eq 1 ]] || return 1
  assert_excluded "${HOME}/Private/New/node_modules"
}

@test "blind spot: looked up again after a week, and after a full scan" {
  write_path_cache
  create_project "Private/New" "package.json" "node_modules"
  blind_spots "Private"
  printf '#checked %s\n#root %s\n' "$(( $(date +%s) - 604801 ))" "$HOME" > "${HOME}/.cache/asimov/blind_spots"
  run_asimov --quiet
  [[ "$(wc -l < "$ASIMOV_TEST_MDFIND_PROBES")" -eq 1 ]] || return 1
  assert_excluded "${HOME}/Private/New/node_modules"

  run_asimov --quiet --no-read-cache
  [[ ! -e "${HOME}/.cache/asimov/blind_spots" ]]
}

@test "blind spot: a new scan root is looked up right away" {
  write_path_cache
  create_project "Private/New" "package.json" "node_modules"
  blind_spots
  run_asimov --quiet
  refute_excluded "${HOME}/Private/New/node_modules"

  create_project "Private/New/src" "package.json" "node_modules"
  printf '%s\n' "${HOME}/Private/New/src" > "$ASIMOV_TEST_MDFIND_BLIND_SPOTS"
  run_asimov --quiet "${HOME}/Private/New"
  assert_excluded "${HOME}/Private/New/src/node_modules"
}

@test "blind spot: a project given as the scan root itself is found" {
  write_path_cache
  create_project "App" "package.json" "node_modules"
  mkdir -p "${HOME}/App/node_modules/dep"
  blind_spots "App/node_modules"
  run_asimov --quiet "${HOME}/App"
  assert_excluded "${HOME}/App/node_modules"
}

@test "blind spot: an indexed folder is not searched" {
  write_path_cache
  create_project "Indexed/Unreported" "Cargo.toml" "target"
  blind_spots
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" != *"does not index"* ]] || return 1
  refute_excluded "${HOME}/Indexed/Unreported/target"
}

@test "blind spot: hidden, skipped, excluded and linked folders are left alone" {
  write_path_cache
  local name
  for name in .Hidden Skipped Excluded; do
    create_project "${name}/New" "package.json" "node_modules"
  done
  mkdir -p "${TEST_TEMP_DIR}/elsewhere/New/node_modules"
  touch "${TEST_TEMP_DIR}/elsewhere/New/package.json"
  ln -s "${TEST_TEMP_DIR}/elsewhere" "${HOME}/Linked"
  write_config "[skip_paths]
extra = ~/Skipped"
  printf '%s\n' "${HOME}/Excluded" > "$ASIMOV_TEST_EXCLUSIONS"
  blind_spots .Hidden Skipped Excluded Linked

  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" != *"does not index"* ]] || return 1
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "blind spot: skip paths inside one are respected" {
  write_path_cache
  create_project "Private/Skip/New" "package.json" "node_modules"
  create_project "Private/New" "Cargo.toml" "target"
  write_config "[skip_paths]
extra = ~/Private/Skip"
  blind_spots "Private"
  run_asimov --quiet
  assert_excluded "${HOME}/Private/New/target"
  refute_cached "${HOME}/Private/Skip/New/node_modules"
}

@test "blind spot: a folder that cannot be read does not stop the run" {
  [[ "${EUID:-$(id -u)}" -eq 0 ]] && skip "root can read everything"
  write_path_cache
  create_project "Private/New" "package.json" "node_modules"
  mkdir -p "${HOME}/Private/Locked"
  chmod 000 "${HOME}/Private/Locked"
  blind_spots "Private"
  run_asimov
  chmod 755 "${HOME}/Private/Locked"
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Private/New/node_modules"
}

@test "blind spot: a dry run finds projects but remembers nothing" {
  write_path_cache
  create_project "Private/New" "package.json" "node_modules"
  blind_spots "Private"
  run_asimov --dry-run
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == *"Would exclude: ${HOME}/Private/New/node_modules"* ]] || return 1
  [[ ! -e "${HOME}/.cache/asimov/blind_spots" ]] || return 1
  [[ "$(count_exclusions)" -eq 0 ]]
}

@test "blind spot: a newline in a folder name cannot leave the scan root" {
  write_path_cache
  mkdir -p "${HOME}/Scan/Private"$'\n'"./sub"
  create_project "Outside/New" "package.json" "node_modules"
  blind_spots
  run_asimov --dry-run "${HOME}/Scan"
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" != *"Would exclude:"* ]]
}

@test "blind spot: a newline deeper inside one cannot exclude another folder" {
  write_path_cache
  mkdir -p "${HOME}/Documents/sub"
  create_project "Private/x"$'\n'"${HOME}/Documents"$'\n'"y" "package.json" "node_modules"
  create_project "Private/app" "package.json" "node_modules"
  blind_spots "Private"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Private/app/node_modules" || return 1
  [[ "$(count_exclusions)" -eq 1 ]]
}

@test "blind spot: more than 100 subfolder names, with quotes in them" {
  write_path_cache
  local i
  for ((i = 0; i < 40; i++)); do
    mkdir -p "${HOME}/Many-${i}/a\"${i}" "${HOME}/Many-${i}/b\\${i}" "${HOME}/Many-${i}/c ${i}"
  done
  create_project "Private/New" "package.json" "node_modules"
  blind_spots "Private"
  run_asimov
  [[ "$output" == *"Searching 1 folder(s) that"* ]] || return 1
  [[ "$(wc -l < "$ASIMOV_TEST_MDFIND_PROBES")" -eq 2 ]] || return 1
  assert_excluded "${HOME}/Private/New/node_modules"
}

# =============================================================================
# Nested path deduplication
# =============================================================================

@test "nested paths in cache are deduped (only outermost excluded and kept)" {
  create_project "Code/My-Project" "package.json" "node_modules"
  create_project "Code/My-Project/node_modules/dep" "package.json" "node_modules"

  # Seed the cache with a nested node_modules (as mdfind might discover)
  write_path_cache \
    "${HOME}/Code/My-Project/node_modules" \
    "${HOME}/Code/My-Project/node_modules/dep/node_modules"

  # Cached run: only the outermost should be excluded (TM exclusions are recursive)
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_only_excluded "${HOME}/Code/My-Project/node_modules" || return 1
  [[ "$(read_path_cache)" == "${HOME}/Code/My-Project/node_modules" ]]
}

# =============================================================================
# --full-scan
# =============================================================================

@test "--full-scan ignores cache and rebuilds it" {
  create_project "Code/My-Project" "package.json" "node_modules"

  # First run: creates cache
  run_asimov
  assert_cached "${HOME}/Code/My-Project/node_modules"

  # Add a new project
  create_project "Code/New-Project" "Cargo.toml" "target"

  # Run with --full-scan: should find the new project via find (not mdfind)
  run_asimov --full-scan
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Scanning for dependency"* ]]
  [[ "$output" != *"Using cached paths"* ]]
  assert_excluded "${HOME}/Code/New-Project/target"
  assert_cached "${HOME}/Code/New-Project/target"
}

# =============================================================================
# --no-cache
# =============================================================================

@test "--no-cache does full scan and does not write cache" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov --no-cache
  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/My-Project/node_modules"
  [[ "$output" == *"Scanning for dependency"* ]]
  # Cache file should not exist
  [[ ! -f "${HOME}/.cache/asimov/paths" ]]
}

# =============================================================================
# --dry-run with cache
# =============================================================================

@test "--dry-run reads cache but does not write it" {
  create_project "Code/My-Project" "package.json" "node_modules"

  # First run: creates cache (non-dry-run)
  run_asimov
  assert_cached "${HOME}/Code/My-Project/node_modules"
  local original_cache
  original_cache="$(cat "${HOME}/.cache/asimov/paths")"

  # Create a new project
  create_project "Code/New-Project" "Cargo.toml" "target"

  ASIMOV_TEST_MDFIND_SENTINEL_RESULTS="${TEST_TEMP_DIR}/.mdfind_sentinel_results"
  export ASIMOV_TEST_MDFIND_SENTINEL_RESULTS
  echo "${HOME}/Code/New-Project/target" > "$ASIMOV_TEST_MDFIND_SENTINEL_RESULTS"

  # Dry run: should read cache but not update it
  run_asimov --dry-run
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Using cached paths"* ]]
  # Cache should not have been updated (new project not added)
  refute_cached "${HOME}/Code/New-Project/target"
}

@test "--dry-run without cache does full scan and does not create cache" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov --dry-run
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Would exclude"* ]]
  # Cache file should not exist
  [[ ! -f "${HOME}/.cache/asimov/paths" ]]
}

# =============================================================================
# Cache read/write axis flags (--no-read-cache / --no-write-cache)
# --full-scan and --no-cache are back-compat aliases.
# =============================================================================

@test "--full-scan and --no-cache together is allowed (both resolve to no read + no write)" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov --full-scan --no-cache
  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/My-Project/node_modules"
  [[ "$output" == *"Scanning for dependency"* ]]
  [[ ! -f "${HOME}/.cache/asimov/paths" ]]
}

@test "--full-scan is an alias for --no-read-cache (ignores cache, rebuilds it)" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov
  assert_cached "${HOME}/Code/My-Project/node_modules"

  run_asimov --no-read-cache
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Scanning for dependency"* ]]
  [[ "$output" != *"Using cached paths"* ]]
  # Rebuilds the cache (write still enabled)
  assert_cached "${HOME}/Code/My-Project/node_modules"
}

@test "--no-write-cache reads the cache but does not update it" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov
  assert_cached "${HOME}/Code/My-Project/node_modules"
  local original_cache
  original_cache="$(cat "${HOME}/.cache/asimov/paths")"

  # A new project discovered via Spotlight on the cached run
  create_project "Code/New-Project" "Cargo.toml" "target"
  ASIMOV_TEST_MDFIND_SENTINEL_RESULTS="${TEST_TEMP_DIR}/.mdfind_sentinel_results"
  export ASIMOV_TEST_MDFIND_SENTINEL_RESULTS
  echo "${HOME}/Code/New-Project/target" > "$ASIMOV_TEST_MDFIND_SENTINEL_RESULTS"

  run_asimov --no-write-cache
  [[ "$status" -eq 0 ]]
  # Reads the cache (fast path), so it is NOT a full scan
  [[ "$output" == *"Using cached paths"* ]]
  # But persists nothing: the newly found project is not added to the cache
  refute_cached "${HOME}/Code/New-Project/target"
  [[ "$(cat "${HOME}/.cache/asimov/paths")" == "$original_cache" ]]
}

@test "--no-cache equals --no-read-cache + --no-write-cache" {
  create_project "Code/My-Project" "package.json" "node_modules"
  # A cache that a read would use, and a write would change
  write_path_cache "${HOME}/gone"
  local flags
  for flags in "--no-cache" "--no-read-cache --no-write-cache"; do
    : > "$ASIMOV_TEST_EXCLUSIONS"
    # shellcheck disable=SC2086 # one or two flags
    run_asimov $flags
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" == *"Scanning for dependency"* ]] || return 1   # reads ignored → full scan
    [[ "$output" != *"Using cached paths"* ]] || return 1
    assert_excluded "${HOME}/Code/My-Project/node_modules" || return 1
    [[ "$(read_path_cache)" == "${HOME}/gone" ]] || return 1
  done
}

@test "[cache] read = false forces a full scan and still rebuilds the cache" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov
  assert_cached "${HOME}/Code/My-Project/node_modules"

  write_config "[cache]
read = false"
  run_asimov
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Scanning for dependency"* ]]
  [[ "$output" != *"Using cached paths"* ]]
  assert_cached "${HOME}/Code/My-Project/node_modules"
}

@test "[cache] read = false finds a project a cached run misses" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov

  # Spotlight (the mock mdfind) reports nothing new, as for a dot-named directory.
  create_project "Code/New-Project" "pyproject.toml" ".venv"
  run_asimov
  refute_excluded "${HOME}/Code/New-Project/.venv"

  write_config "[cache]
read = false"
  run_asimov
  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/New-Project/.venv"
}

@test "[cache] read = true keeps using the cache" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov

  write_config "[cache]
read = true"
  run_asimov
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Using cached paths"* ]]
}

# =============================================================================
# Failed-path persistence
# =============================================================================

@test "tmutil failure is recorded in failed state" {
  create_project "Code/My-Project" "go.mod" "vendor"

  # Configure mock tmutil to fail on this path
  ASIMOV_TEST_TMUTIL_FAIL_PATHS="$(mktemp)"
  export ASIMOV_TEST_TMUTIL_FAIL_PATHS
  echo "${HOME}/Code/My-Project/vendor" > "$ASIMOV_TEST_TMUTIL_FAIL_PATHS"

  run_asimov
  [[ "$status" -eq 0 ]]
  refute_excluded "${HOME}/Code/My-Project/vendor"
  assert_failed "${HOME}/Code/My-Project/vendor"
}

@test "a path that failed with a tmutil error is retried on the next run" {
  create_project "Code/Good-Project" "package.json" "node_modules"
  create_project "Code/Bad-Project" "go.mod" "vendor"

  # First run: Bad-Project fails
  ASIMOV_TEST_TMUTIL_FAIL_PATHS="${TEST_TEMP_DIR}/.tmutil_fail_paths"
  export ASIMOV_TEST_TMUTIL_FAIL_PATHS
  echo "${HOME}/Code/Bad-Project/vendor" > "$ASIMOV_TEST_TMUTIL_FAIL_PATHS"

  run_asimov
  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/Good-Project/node_modules"
  refute_excluded "${HOME}/Code/Bad-Project/vendor"
  assert_failed "${HOME}/Code/Bad-Project/vendor"

  # A preview leaves the record alone
  run_asimov --dry-run
  assert_failed "${HOME}/Code/Bad-Project/vendor" || return 1

  # Second run, now with access: a plain run excludes it and forgets the failure
  unset ASIMOV_TEST_TMUTIL_FAIL_PATHS
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Code/Bad-Project/vendor" || return 1
  refute_failed "${HOME}/Code/Bad-Project/vendor"
}

@test "read-only paths stay remembered and are skipped on subsequent runs" {
  [[ "$(id -u)" -ne 0 ]] || skip "chmod-based tests are meaningless as root"
  create_project "Code/Go-Project" "go.mod" "vendor"
  chmod 555 "${HOME}/Code/Go-Project/vendor"

  run_asimov
  [[ "$output" == *"read-only"* ]] || return 1
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" != *"read-only"* ]] || return 1
  assert_failed "${HOME}/Code/Go-Project/vendor"
}

@test "failed state from an older version is cleaned up and its writable paths retried" {
  create_project "Documents/My-Project" "package.json" "node_modules"
  write_path_cache "${HOME}/Documents/My-Project/node_modules"
  write_failed_state "${HOME}/Documents/My-Project/node_modules" "${HOME}/Code/deleted/vendor"

  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Documents/My-Project/node_modules" || return 1
  refute_failed "${HOME}/Documents/My-Project/node_modules" || return 1
  refute_failed "${HOME}/Code/deleted/vendor"
}

@test "a path hidden by privacy protection is recorded without the slow tmutil call" {
  create_project "Documents/My-Project" "package.json" "node_modules"
  ASIMOV_TEST_TMUTIL_UNKNOWN_PATHS="${TEST_TEMP_DIR}/.tmutil_unknown_paths"
  export ASIMOV_TEST_TMUTIL_UNKNOWN_PATHS
  echo "${HOME}/Documents/My-Project/node_modules" > "$ASIMOV_TEST_TMUTIL_UNKNOWN_PATHS"

  log_tmutil_calls
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == *"failed to exclude"* ]] || return 1
  [[ -z "$(tmutil_calls addexclusion)" ]] || return 1
  assert_failed "${HOME}/Documents/My-Project/node_modules" || return 1

  unset ASIMOV_TEST_TMUTIL_UNKNOWN_PATHS
  run_asimov
  assert_excluded "${HOME}/Documents/My-Project/node_modules"
}

# A full scan re-checks every exclusion with Time Machine, but a scheduled one may
# not be allowed to: then what an earlier run excluded is all there is to go by (#180).
@test "--full-scan does not report an exclusion it cannot check as failed" {
  create_project "Documents/hidden" "package.json" "node_modules"
  create_project "Documents/protected" "package.json" "node_modules"
  run_asimov
  local hidden="${HOME}/Documents/hidden/node_modules" protected="${HOME}/Documents/protected/node_modules"
  assert_excluded "$hidden" || return 1
  assert_excluded "$protected" || return 1

  export ASIMOV_TEST_TMUTIL_UNKNOWN_PATHS="${TEST_TEMP_DIR}/.tmutil_unknown_paths"
  export ASIMOV_TEST_TMUTIL_PROTECTED_PATHS="${TEST_TEMP_DIR}/.tmutil_protected_paths"
  echo "$hidden" > "$ASIMOV_TEST_TMUTIL_UNKNOWN_PATHS"
  echo "$protected" > "$ASIMOV_TEST_TMUTIL_PROTECTED_PATHS"

  # Twice: the first full scan has to pass on what it knew to the second. The
  # others take the same path without the whole state being cleared.
  local args
  for args in --full-scan --full-scan "--full-scan ${HOME}/Documents" --no-cache "--dry-run --full-scan" ""; do
    # shellcheck disable=SC2086  # deliberate: one or two arguments
    run_asimov $args
    [[ "$status" -eq 0 ]] || return 1
    [[ "$output" != *"failed to exclude"* && "$output" != *"Would exclude"* ]] || return 1
    refute_failed "$hidden" || return 1
    refute_failed "$protected" || return 1
  done
}

@test "--full-scan still reports a new directory it cannot check as failed" {
  create_project "Documents/known" "package.json" "node_modules"
  run_asimov
  create_project "Documents/new" "package.json" "node_modules"
  export ASIMOV_TEST_TMUTIL_UNKNOWN_PATHS="${TEST_TEMP_DIR}/.tmutil_unknown_paths"
  printf '%s\n' "${HOME}/Documents/known/node_modules" "${HOME}/Documents/new/node_modules" \
    > "$ASIMOV_TEST_TMUTIL_UNKNOWN_PATHS"

  run_asimov --full-scan
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == *"Documents/new/node_modules: failed to exclude"* ]] || return 1
  refute_failed "${HOME}/Documents/known/node_modules" || return 1
  assert_failed "${HOME}/Documents/new/node_modules"
}

@test "--full-scan excludes a recreated directory again" {
  create_project "Code/app" "package.json" "node_modules"
  run_asimov
  recreate_dir "${HOME}/Code/app/node_modules"

  log_tmutil_calls
  run_asimov --full-scan
  [[ "$status" -eq 0 ]] || return 1
  [[ -n "$(tmutil_calls addexclusion)" ]] || return 1
  assert_excluded "${HOME}/Code/app/node_modules"
}

@test "--full-scan clears failed state and retries" {
  create_project "Code/My-Project" "go.mod" "vendor"

  # First run: fails
  ASIMOV_TEST_TMUTIL_FAIL_PATHS="$(mktemp)"
  export ASIMOV_TEST_TMUTIL_FAIL_PATHS
  echo "${HOME}/Code/My-Project/vendor" > "$ASIMOV_TEST_TMUTIL_FAIL_PATHS"

  run_asimov
  assert_failed "${HOME}/Code/My-Project/vendor"

  # Remove the failure condition
  rm -f "$ASIMOV_TEST_TMUTIL_FAIL_PATHS"
  unset ASIMOV_TEST_TMUTIL_FAIL_PATHS

  # Full scan should clear failed state and retry successfully
  run_asimov --full-scan
  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/My-Project/vendor"
  refute_failed "${HOME}/Code/My-Project/vendor"
}

# =============================================================================
# Scoped runs
# =============================================================================

@test "cached run with directory argument filters to scoped paths" {
  create_project "Code/My-Project" "package.json" "node_modules"
  create_project "Other/My-Project" "Cargo.toml" "target"
  write_path_cache "${HOME}/Code/My-Project/node_modules" "${HOME}/Other/My-Project/target"

  run_asimov "${HOME}/Code"
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == *"Using cached paths"* ]] || return 1
  assert_only_excluded "${HOME}/Code/My-Project/node_modules"
}

@test "--full-scan of one directory leaves the home cache and other state alone" {
  create_project "Code/app" "package.json" "node_modules"
  create_project "Other/app" "Cargo.toml" "target"
  run_asimov
  local cache="${HOME}/.cache/asimov"
  printf '%s\n' "${HOME}/Code/app/node_modules" "${HOME}/Other/app/target" > "${cache}/failed"
  printf '#checked %s\n' "$(date +%s)" > "${cache}/blind_spots"
  local before
  before="$(cat "${cache}/paths" "${cache}/blind_spots")"
  recreate_dir "${HOME}/Code/app/node_modules"
  create_project "Code/new" "package.json" "node_modules"

  run_asimov --full-scan "${HOME}/Code"
  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Code/app/node_modules" || return 1
  assert_excluded "${HOME}/Code/new/node_modules" || return 1
  [[ "$(cat "${cache}/paths" "${cache}/blind_spots")" == "$before" ]] || return 1

  # What is known about the scanned directory is renewed, the rest is kept.
  refute_failed "${HOME}/Code/app/node_modules" || return 1
  assert_failed "${HOME}/Other/app/target" || return 1
  [[ "$(sort "${cache}/excluded" | grep .)" == "$(sort "$ASIMOV_TEST_EXCLUSIONS")" ]]
}

@test "a first run on one directory does not pass for a scan of home" {
  create_project "Code/app" "package.json" "node_modules"
  create_project "Other/app" "Cargo.toml" "target"
  run_asimov "${HOME}/Code"
  assert_excluded "${HOME}/Code/app/node_modules" || return 1
  refute_excluded "${HOME}/Other/app/target" || return 1
  [[ ! -e "${HOME}/.cache/asimov/paths" ]] || return 1
  # The exclusion itself is remembered.
  grep -Fxq "${HOME}/Code/app/node_modules" "${HOME}/.cache/asimov/excluded" || return 1

  run_asimov
  [[ "$output" == *"Scanning for dependency"* ]] || return 1
  assert_excluded "${HOME}/Other/app/target"
}

@test "a cached run on one directory does not change the home cache" {
  write_path_cache
  create_project "Code/new" "package.json" "node_modules"
  export ASIMOV_TEST_MDFIND_SENTINEL_RESULTS="${TEST_TEMP_DIR}/.mdfind_sentinel_results"
  echo "${HOME}/Code/new/node_modules" > "$ASIMOV_TEST_MDFIND_SENTINEL_RESULTS"
  run_asimov "${HOME}/Code"
  assert_excluded "${HOME}/Code/new/node_modules" || return 1
  refute_cached "${HOME}/Code/new/node_modules" || return 1

  run_asimov
  assert_cached "${HOME}/Code/new/node_modules"
}

# =============================================================================
# Excluded state (issue #139)
#
# ~/.cache/asimov/excluded lets a run skip paths it excluded before, even when
# Spotlight doesn't report them. Each run re-checks it with one batched
# `tmutil isexcluded` call, so a directory that lost its exclusion is excluded
# again.
# =============================================================================

@test "recreated dependency directory is excluded again" {
  create_project "Code/My-Project" "package.json" "node_modules"
  run_asimov
  assert_excluded "${HOME}/Code/My-Project/node_modules"

  recreate_dir "${HOME}/Code/My-Project/node_modules"

  run_asimov
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Using cached paths"* ]]
  [[ "$output" == *"node_modules has been excluded"* ]]
  assert_excluded "${HOME}/Code/My-Project/node_modules"
}

@test "recreated extra fixed directory is excluded again" {
  mkdir -p "${HOME}/.custom-cache"
  write_config "[fixed_dirs]
extra = ~/.custom-cache"
  run_asimov
  assert_excluded "${HOME}/.custom-cache"

  recreate_dir "${HOME}/.custom-cache"

  run_asimov
  [[ "$status" -eq 0 ]]
  [[ "$output" == *".custom-cache has been excluded"* ]]
  assert_excluded "${HOME}/.custom-cache"
}

@test "exclusion removed without recreating the directory is applied again" {
  mkdir -p "${HOME}/.custom-cache"
  write_config "[fixed_dirs]
extra = ~/.custom-cache"
  run_asimov

  # tmutil removeexclusion: the directory stays, its exclusion goes
  : > "$ASIMOV_TEST_EXCLUSIONS"

  run_asimov
  [[ "$status" -eq 0 ]]
  [[ "$output" == *".custom-cache has been excluded"* ]]
  assert_excluded "${HOME}/.custom-cache"
}

@test "unchanged excluded state is checked in one isexcluded call, without re-excluding" {
  mkdir -p "${HOME}/.cache-a" "${HOME}/.cache-b"
  write_config "[fixed_dirs]
extra = ~/.cache-a
extra = ~/.cache-b"
  run_asimov
  [[ "$(count_exclusions)" -eq 2 ]]

  log_tmutil_calls
  run_asimov --verbose
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"2 paths already excluded, skipping."* ]]
  [[ "$(tmutil_calls isexcluded | wc -l | tr -d ' ')" -eq 1 ]]
  [[ "$(tmutil_calls isexcluded)" == *"${HOME}/.cache-a"*"${HOME}/.cache-b"* ]]
  [[ -z "$(tmutil_calls addexclusion)" ]]
}

# A scheduled run can't read exclusions inside privacy-protected folders such as
# ~/Documents: tmutil says [UNKNOWN] and addexclusion fails. What a terminal run
# excluded there must not be retried by every scheduled run.
@test "excluded-state entry tmutil reports as unknown is still skipped" {
  create_project "Documents/My-Project" "package.json" "node_modules"
  run_asimov
  assert_excluded "${HOME}/Documents/My-Project/node_modules"

  ASIMOV_TEST_TMUTIL_UNKNOWN_PATHS="${TEST_TEMP_DIR}/.tmutil_unknown_paths"
  export ASIMOV_TEST_TMUTIL_UNKNOWN_PATHS
  echo "${HOME}/Documents/My-Project/node_modules" > "$ASIMOV_TEST_TMUTIL_UNKNOWN_PATHS"

  log_tmutil_calls
  run_asimov
  [[ "$status" -eq 0 ]]
  [[ -z "$(tmutil_calls addexclusion)" ]]
}

@test "excluded state is trusted, with a warning, when tmutil can't read exclusions" {
  mkdir -p "${HOME}/.custom-cache"
  write_config "[fixed_dirs]
extra = ~/.custom-cache"
  run_asimov

  log_tmutil_calls
  ASIMOV_TEST_TMUTIL_ISEXCLUDED_FAIL=1 run_asimov --quiet
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Could not check ${HOME}/.cache/asimov/excluded"*"trusting it as is"* ]]
  [[ "$output" == *"asimov --no-read-cache"* ]]
  [[ -z "$(tmutil_calls addexclusion)" ]]
}

@test "excluded state is trusted when tmutil stops partway through the batch" {
  mkdir -p "${HOME}/.cache-a" "${HOME}/.cache-b"
  write_config "[fixed_dirs]
extra = ~/.cache-a
extra = ~/.cache-b"
  run_asimov
  recreate_dir "${HOME}/.cache-b"

  # Answers for .cache-a only, then crashes: .cache-b's status is unknown, so
  # nothing may be read from the partial output.
  log_tmutil_calls
  ASIMOV_TEST_TMUTIL_ISEXCLUDED_LIMIT=1 run_asimov
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"trusting it as is"* ]]
  [[ -z "$(tmutil_calls addexclusion)" ]]
}

@test "recreated directory with spaces in its path is excluded again" {
  create_project "Code/My Project" "package.json" "node_modules"
  run_asimov

  log_tmutil_calls
  run_asimov
  [[ -z "$(tmutil_calls addexclusion)" ]]

  recreate_dir "${HOME}/Code/My Project/node_modules"
  run_asimov
  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/My Project/node_modules"
}

@test "--dry-run lists a recreated directory without excluding it" {
  mkdir -p "${HOME}/.custom-cache"
  write_config "[fixed_dirs]
extra = ~/.custom-cache"
  run_asimov
  recreate_dir "${HOME}/.custom-cache"

  run_asimov --dry-run
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Would exclude: ${HOME}/.custom-cache"* ]]
  refute_excluded "${HOME}/.custom-cache"
}

# =============================================================================
# Unusable cache files (issue #122)
#
# A cache is an optimisation. An unreadable or unwritable state file — the state
# a run as root leaves behind — must degrade the run, never abort it.
# =============================================================================

# These tests make files unreadable/unwritable, which has no effect as root.
require_non_root() {
  if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    skip "chmod-based tests are meaningless as root"
  fi
}

@test "run survives an unreadable excluded-state file, and names the reset command" {
  require_non_root
  create_project "Code/My-Project" "package.json" "node_modules"
  mkdir -p "${HOME}/.cache/asimov"
  echo "/some/old/path" > "${HOME}/.cache/asimov/excluded"
  chmod 000 "${HOME}/.cache/asimov/excluded"

  run_asimov
  chmod 644 "${HOME}/.cache/asimov/excluded"

  [[ "$status" -eq 0 ]] || return 1
  assert_excluded "${HOME}/Code/My-Project/node_modules" || return 1
  [[ "$output" == *"is not readable"* ]] || return 1
  [[ "$output" == *"rm -rf ${HOME}/.cache/asimov"* ]]
}

@test "unreadable cache warns once, not once per file" {
  require_non_root
  create_project "Code/My-Project" "package.json" "node_modules"
  mkdir -p "${HOME}/.cache/asimov"
  echo "/some/old/path" > "${HOME}/.cache/asimov/excluded"
  echo "/some/old/path" > "${HOME}/.cache/asimov/failed"
  chmod 000 "${HOME}/.cache/asimov/excluded" "${HOME}/.cache/asimov/failed"

  run_asimov
  chmod 644 "${HOME}/.cache/asimov/excluded" "${HOME}/.cache/asimov/failed"

  local warnings
  warnings="$(printf '%s\n' "$output" | grep -c "continuing without the cache" || true)"
  [[ "$warnings" -eq 1 ]]
}

@test "run survives an unwritable cache directory" {
  require_non_root
  create_project "Code/My-Project" "package.json" "node_modules"
  mkdir -p "${HOME}/.cache/asimov"
  chmod 500 "${HOME}/.cache/asimov"

  run_asimov
  chmod 700 "${HOME}/.cache/asimov"

  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/My-Project/node_modules"
}

@test "full scan survives an unwritable path cache file" {
  require_non_root
  create_project "Code/My-Project" "package.json" "node_modules"
  write_path_cache
  chmod 400 "${HOME}/.cache/asimov/paths"

  # --full-scan has to rewrite the cache, so this exercises the tee'd pipeline
  # that a read-only run never reaches.
  run_asimov --full-scan
  chmod 644 "${HOME}/.cache/asimov/paths"

  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/My-Project/node_modules"
}

@test "cached run with an unwritable path cache still excludes what it cached" {
  require_non_root
  create_project "Code/My-Project" "package.json" "node_modules"
  write_path_cache "${HOME}/Code/My-Project/node_modules"
  chmod 400 "${HOME}/.cache/asimov/paths"

  run_asimov
  chmod 644 "${HOME}/.cache/asimov/paths"

  [[ "$status" -eq 0 ]]
  assert_excluded "${HOME}/Code/My-Project/node_modules"
}

@test "prune survives an unreadable path cache" {
  require_non_root
  write_path_cache "${HOME}/gone"
  chmod 000 "${HOME}/.cache/asimov/paths"

  run_asimov prune
  chmod 644 "${HOME}/.cache/asimov/paths"

  [[ "$status" -eq 0 ]]
}

# =============================================================================
# Marker files on a cached run
# =============================================================================

@test "cached run excludes marked folders that Spotlight reports" {
  write_config "[markers]
enabled = true"
  write_path_cache
  ASIMOV_TEST_MDFIND_SENTINEL_RESULTS="${TEST_TEMP_DIR}/.mdfind_sentinel_results"
  export ASIMOV_TEST_MDFIND_SENTINEL_RESULTS
  mkdir -p "${HOME}/Code/cache/sub" "${HOME}/Code/wrong" "${HOME}/exports" "${HOME}/Library/cache"
  local tag="Signature: 8a477f597d28d172789f06886806bc55"
  echo "$tag" | tee "${HOME}/CACHEDIR.TAG" "${HOME}/Code/cache/CACHEDIR.TAG" \
    "${HOME}/Code/cache/sub/CACHEDIR.TAG" "${HOME}/Library/cache/CACHEDIR.TAG" >/dev/null
  echo "wrong" > "${HOME}/Code/wrong/CACHEDIR.TAG"
  : > "${HOME}/exports/.nobackup"
  find "$HOME" \( -name CACHEDIR.TAG -o -name .nobackup \) > "$ASIMOV_TEST_MDFIND_SENTINEL_RESULTS"

  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$output" == *"Using cached paths"* ]] || return 1
  assert_excluded "${HOME}/Code/cache" || return 1
  assert_excluded "${HOME}/exports" || return 1
  [[ "$(count_exclusions)" -eq 2 ]] || return 1
  assert_cached "${HOME}/Code/cache" || return 1
  refute_cached "$HOME" || return 1

  # A tag that was invalid is read again on the next run.
  echo "$tag" > "${HOME}/Code/wrong/CACHEDIR.TAG"
  run_asimov
  assert_excluded "${HOME}/Code/wrong"
}

@test "cached run ignores marker files when [markers] is off" {
  write_config "[markers]
enabled = false"
  write_path_cache
  ASIMOV_TEST_MDFIND_SENTINEL_RESULTS="${TEST_TEMP_DIR}/.mdfind_sentinel_results"
  export ASIMOV_TEST_MDFIND_SENTINEL_RESULTS
  mkdir -p "${HOME}/exports"
  : > "${HOME}/exports/.nobackup"
  echo "${HOME}/exports/.nobackup" > "$ASIMOV_TEST_MDFIND_SENTINEL_RESULTS"
  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  [[ "$(count_exclusions)" -eq 0 ]]
}

# A cached run must not exclude what the user has opted out of. Each case caches
# ~/Code/app/vendor, changes the rules, takes the exclusion away and runs again.
@test "cached run respects rules that changed since the last scan" {
  local case
  for case in disabled skip skip-glob sentinel-gone marker-gone markers-off; do
    export HOME="${TEST_TEMP_DIR}/${case}"
    mkdir -p "$HOME"
    : > "$ASIMOV_TEST_EXCLUSIONS"
    case "$case" in
      marker*)
        write_config $'[markers]\nenabled = true'
        mkdir -p "${HOME}/Code/app/vendor"
        : > "${HOME}/Code/app/vendor/.nobackup" ;;
      *) create_project "Code/app" "Gemfile" "vendor" ;;
    esac
    create_project "Code/other" "package.json" "node_modules"
    run_asimov
    assert_excluded "${HOME}/Code/app/vendor" || { echo "case: $case"; return 1; }

    case "$case" in
      disabled)      write_config $'[sentinels]\ndisabled = vendor Gemfile' ;;
      skip)          write_config $'[skip_paths]\nextra = ~/Code/app' ;;
      skip-glob)     write_config $'[skip_paths]\nextra = ~/Code/a*' ;;
      sentinel-gone) rm "${HOME}/Code/app/Gemfile" ;;
      marker-gone)   rm "${HOME}/Code/app/vendor/.nobackup" ;;
      markers-off)   write_config $'[markers]\nenabled = false' ;;
    esac
    : > "$ASIMOV_TEST_EXCLUSIONS"
    run_asimov
    [[ "$status" -eq 0 ]] || return 1
    refute_excluded "${HOME}/Code/app/vendor" || { echo "case: $case"; return 1; }
    assert_excluded "${HOME}/Code/other/node_modules" || { echo "case: $case"; return 1; }
  done
}

@test "a cached path counts again when its sentinel comes back" {
  create_project "Code/app" "Gemfile" "vendor"
  run_asimov
  rm "${HOME}/Code/app/Gemfile"
  : > "$ASIMOV_TEST_EXCLUSIONS"
  run_asimov
  refute_excluded "${HOME}/Code/app/vendor" || return 1
  touch "${HOME}/Code/app/Gemfile"
  run_asimov
  assert_excluded "${HOME}/Code/app/vendor"
}
