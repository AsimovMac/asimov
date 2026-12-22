#!/usr/bin/env bats
#
# The dependency patterns in data/sentinels.tsv. A new row needs no test of its own.

load test_helper

@test "every row in sentinels.tsv excludes its directory, and only next to its sentinel" {
  # One project per row, named after the row, in a nested and hidden folder.
  local root="${HOME}/Code/Parent/.hidden" dir sentinel project
  local -a expected=()
  while IFS=$'\t' read -r dir sentinel _ || [[ -n "$dir" ]]; do
    [[ -z "$dir" || "$dir" == '#'* ]] && continue
    dir="${dir//\*/App}"
    sentinel="${sentinel//\*/App}"
    project="${root}/${dir}+${sentinel}"
    mkdir -p "${project}/${dir}" "${root}/${dir} alone/${dir}"
    # An Xcode project is a folder, every other sentinel is a file.
    if [[ "$sentinel" == *.xcodeproj ]]; then mkdir "${project}/${sentinel}"; else touch "${project}/${sentinel}"; fi
    expected+=("${project}/${dir}")
  done < "${BATS_TEST_DIRNAME}/../data/sentinels.tsv"

  run_asimov
  [[ "$status" -eq 0 ]] || return 1
  assert_only_excluded "${expected[@]}"
}
