#!/usr/bin/env bats
#
# Errors and warnings on stderr: a marker in front, the text unchanged, and no
# colour codes when stderr is not a terminal.

load test_helper

@test "an unknown option prints a marked error and the usage" {
  run_asimov --bogus-option
  [[ "$status" -eq 1 ]] || return 1
  [[ "$output" == *"✗ asimov: unknown option '--bogus-option'"* ]] || return 1
  [[ "$output" == *"Usage:"* ]]
}

@test "conflicting flags produce a marked error" {
  run_asimov --quiet --verbose
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"✗ asimov: --quiet and --verbose are mutually exclusive"* ]]
}

@test "a missing scan directory produces a marked error" {
  run_asimov "${HOME}/does-not-exist"
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"✗ asimov: not a directory:"* ]]
}

@test "a missing configured scan directory produces a marked warning" {
  write_config "[scan]
extra = ~/does-not-exist"
  run_asimov --dry-run
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"⚠ asimov: configured scan directory does not exist, skipping:"* ]]
}

@test "diagnostics carry no ANSI codes when stderr is not a terminal" {
  run_asimov --bogus-option
  [[ "$output" != *$'\033['* ]]
}
