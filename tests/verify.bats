#!/usr/bin/env bats
# scripts/verify.sh, in a throwaway repository with stubbed tests, make, brew and gh.

load test_helper

setup_verify_repo() {
  REPO="${HOME}/repo"
  STUBS="${HOME}/stubs"
  export GH_LOG="${HOME}/gh.log"
  mkdir -p "$REPO/scripts" "$REPO/tests" "$STUBS"
  cp "${BATS_TEST_DIRNAME}/../scripts/verify.sh" "$REPO/scripts/"
  touch "$REPO"/tests/{behavior,cache,other}.bats "$GH_LOG"
  printf '#!/bin/sh\necho "not ok 1 stub"\nexit "${STUB_TEST_EXIT:-0}"\n' > "$REPO/scripts/test.sh"
  printf '#!/bin/sh\nexit 0\n' > "$STUBS/make"
  printf '#!/bin/sh\necho /opt/homebrew\n' > "$STUBS/brew"
  printf '#!/bin/sh\necho "$*" >> "$GH_LOG"\n' > "$STUBS/gh"
  chmod +x "$REPO"/scripts/*.sh "$STUBS"/*
  PATH="${STUBS}:${PATH}"
  git -C "$REPO" init -q
  git -C "$REPO" add .
  git -C "$REPO" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm init
}

@test "verify reports success for the current commit" {
  setup_verify_repo
  run "$REPO/scripts/verify.sh"
  [ "$status" -eq 0 ]
  grep -q "statuses/$(git -C "$REPO" rev-parse HEAD) .*state=success.*context=mac tests" "$GH_LOG"
}

@test "verify reports failure and fails when a test fails" {
  setup_verify_repo
  STUB_TEST_EXIT=1 run "$REPO/scripts/verify.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not ok 1 stub"* ]]
  grep -q "state=failure" "$GH_LOG"
  ! grep -q "state=success" "$GH_LOG"
}

@test "verify reports nothing when the working tree is not clean" {
  setup_verify_repo
  touch "$REPO/stray"
  run "$REPO/scripts/verify.sh"
  [ "$status" -eq 1 ]
  [ ! -s "$GH_LOG" ]
}
