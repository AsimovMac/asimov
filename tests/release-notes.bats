#!/usr/bin/env bats

load test_helper

@test "release notes join wrapped lines and leave everything else alone" {
  cat > "${HOME}/CHANGELOG.md" <<'MD'
## [Unreleased]

- Not this one.

## [1.2.0] — 2026-01-02

A paragraph that is
wrapped.

- **First** item that is
  wrapped twice
  ([#1](https://example.com)).
- Second item.
  - Nested item,
    wrapped.

1. Step one,
   wrapped.
2. Step two.

```bash
# keep
## this
  as is
```

### Fixed

- Last
  item.

## [1.1.0] — 2026-01-01

- Not this one either.
MD

  run "${BATS_TEST_DIRNAME}/../scripts/release-notes.sh" 1.2.0 "${HOME}/CHANGELOG.md"

  [ "$status" -eq 0 ]
  diff -u - <(printf '%s\n' "$output") <<'MD'

A paragraph that is wrapped.

- **First** item that is wrapped twice ([#1](https://example.com)).
- Second item.
  - Nested item, wrapped.

1. Step one, wrapped.
2. Step two.

```bash
# keep
## this
  as is
```

### Fixed

- Last item.
MD
}
