#!/usr/bin/env shellspec
# Behavior-level tests for release-monthly using the composite-step harness.
#
# The clock is mocked, never read. The create-release step calls `date` exactly
# twice (`-u +%Y` and `-u +%m`), so both are registered as mocks and the harness
# shadows the real binary on the child PATH. Reading the real clock here made the
# suite's result depend on the calendar month and hid a production defect that only
# fires in August and September (see docs/audit/findings, tests-c1051f2d).
#
# Every example outside "release creation target" runs with INPUT_DRY_RUN=true, and
# the action creates a tag through `gh api` and calls `gh release create` only when
# DRY_RUN is "false". So those examples register no `api` or `release create`
# mock, deliberately: an unregistered call exits 127 via the harness dispatcher, which
# turns "the dry-run gate regressed and we published for real" into a test failure.
# Registering the mocks there would satisfy that erroneous call and leave the suite
# green. Only the "release creation target" examples, which run with DRY_RUN=false,
# register them.

Describe "release-monthly create-release (behavior)"
ACTION_DIR="${PROJECT_ROOT}/release-monthly"

before() {
  shellspec_setup_test_env "release-monthly-behavior-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "release-monthly-behavior-$$"
  harness_reset
}
AfterEach 'after'

# Registers the two `date` calls the create-release step makes.
mock_clock() {
  mock_command date "-u +%Y" "$1"
  mock_command date "-u +%m" "$2"
}

It "increments patch when a release already exists for the current month and prefix=v"
# With prefix=v and an existing release for the current month, the
# action should bump the patch rather than reset to 0 or fail.
export INPUT_TOKEN="ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
export INPUT_PREFIX="v"
export INPUT_DRY_RUN="true"
mock_clock "2026" "04"
# gh --json tagName --jq '.[0].tagName' returns just the tag string.
mock_command gh "release list --limit 1*" "v2026.4.0"

When call run_step "${ACTION_DIR}" "create-release"
The status should be success
The stdout should include "v2026.4.1"
Assert expect_output release_tag "v2026.4.1"
# The list is the only gh call in a dry run. It names the repository the release is
# made in, so a caller's GH_REPO cannot point it at another.
Assert expect_argv gh "--repo=${GITHUB_REPOSITORY}"
End

It "resets patch to 0 when the latest release is from an earlier month"
export INPUT_TOKEN="ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
export INPUT_PREFIX=""
export INPUT_DRY_RUN="true"
mock_clock "2026" "04"
mock_command gh "release list --limit 1*" "2026.3.7"

When call run_step "${ACTION_DIR}" "create-release"
The status should be success
The stdout should include "2026.4.0"
Assert expect_output release_tag "2026.4.0"
Assert expect_output previous_tag "2026.3.7"
Assert expect_argv gh "--repo=${GITHUB_REPOSITORY}"
End

It "uses gh's structured JSON output (not awk on a TITLE column)"
# Discriminating regression for the old awk '{print $1}' bug.
# TWO gh mocks: the specific `--json*` glob matches the NEW call and
# returns a clean tag; the broader glob matches the OLD awk-style
# invocation and returns a TSV row whose TITLE column contains
# whitespace. First match wins, so:
# - after the fix: specific glob matches, action gets "2026.4.0" → passes
# - if the fix is reverted: old invocation has no --json → matches
#   the broader glob → gets tab-separated stdout → awk returns
#   "April" → validate_version rejects → step exits 1 → test fails.
export INPUT_TOKEN="ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
export INPUT_PREFIX=""
export INPUT_DRY_RUN="true"
mock_clock "2026" "04"
mock_command gh "release list --limit 1 --json*" "2026.4.0"
mock_command gh "release list --limit 1" \
  "$(printf 'April 2026 Release\tLatest\t2026.4.0\t2026-04-15')"

When call run_step "${ACTION_DIR}" "create-release"
The status should be success
The stdout should include "2026.4.1"
Assert expect_output release_tag "2026.4.1"
End

It "strips the prefix as literal text, not as a pattern"
# run_step skips the input validator, which is the only thing keeping pattern
# characters out of the prefix. Read as a pattern, `v*` strips only the `v`, so
# the version check sees `*2026.4.0` and rejects the tag.
export INPUT_PREFIX="v*"
export INPUT_DRY_RUN="true"
mock_clock "2026" "04"
mock_command gh "release list --limit 100*" ""

When call run_step "${ACTION_DIR}" "create-release"
The status should be success
The stdout should include "2026.4.0"
Assert expect_output release_tag "v*2026.4.0"
End

Describe "a hand-made previous tag with leading zeros"
# $((...)) reads 08 as invalid octal, which failed the step, and 010 as 8, which named the
# next release 2026.4.9. A month of 04 never matched the current month's 4, so the patch
# started over at 0. 2026.4.00 is a control that the old arithmetic got right too.
Parameters
"2026.4.08" "2026.4.9"
"2026.4.010" "2026.4.11"
"2026.04.5" "2026.4.6"
"2026.4.00" "2026.4.1"
End

It "reads $1 as decimal and continues with $2"
export INPUT_PREFIX=""
export INPUT_DRY_RUN="true"
mock_clock "2026" "04"
mock_command gh "release list --limit 1*" "$1"

When call run_step "${ACTION_DIR}" "create-release"
The status should be success
The stdout should include "Dry run mode - would create release: $2"
Assert expect_output release_tag "$2"
End
End

Describe "release creation target"
# A release made for a tag that already exists keeps that tag's commit, so the release
# must sit on a tag at the commit the workflow ran on (GITHUB_SHA). The step refuses a
# fetched tag that points elsewhere. A missing tag is created at GITHUB_SHA through the
# refs API, which fails if one of that name was pushed after the checkout, before
# `gh release create --verify-tag` attaches the release to it. --target names GITHUB_SHA
# too, for a tag deleted before the release is made. The create mock matches only with
# both flags, and no example where the tag exists registers the refs call: an
# unregistered call exits 127, and the step fails.
# The action runs after a full checkout, so each example runs in a repository, where both
# a commit and an annotated tag need the identity fixture_repo sets.
setup_release() {
  fixture_repo
  git commit -q --allow-empty -m one
  export INPUT_TOKEN="ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  export INPUT_PREFIX=""
  export INPUT_DRY_RUN="false"
  mock_clock "2026" "04"
  mock_command gh "release list --limit 1*" "2026.3.7"
}

# Prints each gh call's first three arguments, in the order the step made them.
gh_calls() {
  python3 - "${HARNESS_SESSION:?HARNESS_SESSION not set}/calls.jsonl" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    for call in map(json.loads, f):
        if call[0] == "gh":
            print(" ".join(call[1:4]))
PY
}

expect_gh_calls() {
  local want actual
  want="$(printf '%s\n' "$@")"
  actual="$(gh_calls)"
  [ "$actual" = "$want" ] && return 0
  printf 'gh calls:\n%s\nwanted:\n%s\n' "$actual" "$want" >&2
  return 1
}

It "creates the tag at GITHUB_SHA before the release"
setup_release
export GITHUB_SHA="$(git rev-parse HEAD)"
mock_command gh "api --method POST repos/${GITHUB_REPOSITORY}/git/refs *" ""
mock_command gh "release create 2026.4.0*--target=${GITHUB_SHA}*--verify-tag*" "https://example.test/release/2026.4.0"

When call run_step "${ACTION_DIR}" "create-release"
The status should be success
The stdout should include "Release created successfully"
Assert expect_output release_url "https://example.test/release/2026.4.0"
Assert expect_argv gh api --method POST "repos/${GITHUB_REPOSITORY}/git/refs" -f "ref=refs/tags/2026.4.0" -f "sha=${GITHUB_SHA}"
Assert expect_gh_calls "release list --limit" "api --method POST" "release create 2026.4.0"
End

# The refs API answers 422 for a tag pushed after the checkout. The release must not
# follow, since it would take that tag's commit.
It "creates no release when the tag cannot be created"
setup_release
export GITHUB_SHA="$(git rev-parse HEAD)"
mock_command gh "api --method POST repos/${GITHUB_REPOSITORY}/git/refs *" "" 1

When call run_step "${ACTION_DIR}" "create-release"
The status should be failure
The stdout should include "::error::Failed to create tag 2026.4.0 at ${GITHUB_SHA}"
Assert expect_gh_calls "release list --limit" "api --method POST"
End

# A failed create may still have made the release, and gh release view reports an API
# error the same way as a missing release, so the step deletes nothing. It names the tag
# it leaves.
It "keeps the tag and names it when the release create fails"
setup_release
export GITHUB_SHA="$(git rev-parse HEAD)"
mock_command gh "api --method POST repos/${GITHUB_REPOSITORY}/git/refs *" ""
mock_command gh "release create 2026.4.0*" "" 1

When call run_step "${ACTION_DIR}" "create-release"
The status should be failure
The stdout should include "::error::Failed to create release 2026.4.0. Its tag stays at ${GITHUB_SHA}: a rerun of this job uses it"
Assert expect_gh_calls "release list --limit" "api --method POST" "release create 2026.4.0"
End

It "refuses a tag that already exists at another commit"
setup_release
git tag 2026.4.0
tagged="$(git rev-parse HEAD)"
git commit -q --allow-empty -m two
export GITHUB_SHA="$(git rev-parse HEAD)"

When call run_step "${ACTION_DIR}" "create-release"
The status should be failure
The stdout should include "::error::Tag 2026.4.0 already exists at ${tagged}, not at ${GITHUB_SHA}"
End

It "creates the release on a tag that already points at GITHUB_SHA"
setup_release
git tag 2026.4.0
export GITHUB_SHA="$(git rev-parse HEAD)"
mock_command gh "release create 2026.4.0*--target=${GITHUB_SHA}*--verify-tag*" "https://example.test/release/2026.4.0"

When call run_step "${ACTION_DIR}" "create-release"
The status should be success
The stdout should include "Release created successfully"
Assert expect_gh_calls "release list --limit" "release create 2026.4.0"
End

# An annotated tag's ref names a tag object, not the commit, so these two only pass
# when the step dereferences the tag to its commit.
It "refuses an annotated tag that already exists at another commit"
setup_release
git tag -a -m test 2026.4.0
tagged="$(git rev-parse HEAD)"
git commit -q --allow-empty -m two
export GITHUB_SHA="$(git rev-parse HEAD)"

When call run_step "${ACTION_DIR}" "create-release"
The status should be failure
The stdout should include "::error::Tag 2026.4.0 already exists at ${tagged}, not at ${GITHUB_SHA}"
End

It "creates the release on an annotated tag that already points at GITHUB_SHA"
setup_release
git tag -a -m test 2026.4.0
export GITHUB_SHA="$(git rev-parse HEAD)"
mock_command gh "release create 2026.4.0*--target=${GITHUB_SHA}*--verify-tag*" "https://example.test/release/2026.4.0"

When call run_step "${ACTION_DIR}" "create-release"
The status should be success
The stdout should include "Release created successfully"
Assert expect_gh_calls "release list --limit" "release create 2026.4.0"
End
End

Describe "month normalization"
# The step must strip the leading zero from `date -u +%m` without POSIX printf,
# which parses a leading-zero argument as octal. 08 and 09 are the discriminating
# cases (invalid octal digits → printf exits 1 → set -e kills the step); 01, 07
# and 10 are controls that catch a normalization that over-strips or stops
# stripping. Every month is pinned, so this is calendar-independent.
Parameters
"01" "2026.1.0" "2026.1.1"
"07" "2026.7.0" "2026.7.1"
"08" "2026.8.0" "2026.8.1"
"09" "2026.9.0" "2026.9.1"
"10" "2026.10.0" "2026.10.1"
"12" "2026.12.0" "2026.12.1"
End

It "normalizes month $1 without treating it as octal"
export INPUT_TOKEN="ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
export INPUT_PREFIX=""
export INPUT_DRY_RUN="true"
mock_clock "2026" "$1"
mock_command gh "release list --limit 1*" "$2"

When call run_step "${ACTION_DIR}" "create-release"
The status should be success
The stdout should include "$3"
The stderr should not include "not completely converted"
Assert expect_output release_tag "$3"
End
End

Describe "verify-release"
# The mock matches only the exact argv, so a view that does not name the repository
# the release was made in is unregistered, exits 127, and fails the step.
setup_verify() {
  export INPUT_TOKEN="ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  export INPUT_DRY_RUN="false"
  export HARNESS_STEP_OUTPUTS='{"create-release": {"outputs": {"release_tag": "2026.4.0"}}}'
}

It "finds the release in the repository the step made it in"
setup_verify
mock_command gh "release view 2026.4.0 --repo=${GITHUB_REPOSITORY}" ""

When call run_step "${ACTION_DIR}" "verify-release"
The status should be success
The stdout should include "Release verification successful"
End

It "fails when the release is not there"
setup_verify
mock_command gh "release view 2026.4.0 --repo=${GITHUB_REPOSITORY}" "" 1

When call run_step "${ACTION_DIR}" "verify-release"
The status should be failure
The stdout should include "::error::Failed to verify release creation"
End
End
End
