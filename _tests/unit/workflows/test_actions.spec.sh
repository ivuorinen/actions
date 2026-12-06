#!/usr/bin/env shellspec
# test-actions.yml's Test Summary job is the check the branch ruleset requires, so it must wait
# for every other job and fail unless each passed. Its summary step runs here as the workflow
# writes it, as does the secret scan, which must pass TruffleHog each event's own commits.
# The coverage comment goes through the sticky-comment action, which skips a fork's pull request,
# and its text under RUNNER_TEMP, where no file the pull request commits can stand in for it.
# Neither trigger has a paths filter: the specs read files all over the repository, so a push
# filter that missed one would skip the tests and the secret scan of a push that changed it.

Describe "test-actions.yml"
WORKFLOW="${PROJECT_ROOT}/.github/workflows/test-actions.yml"

Describe "triggers"
Parameters
push
pull_request
End

It "has no paths filter on $1"
When call trigger_path_filters "$WORKFLOW" "$1"
The status should be success
The output should equal "[]"
End
End

# The positive half: each trigger of this fixture answers differently, so a check that
# reported no filter for every workflow, or always read one trigger, would fail here.
Describe "the paths filter check"
split_filters_workflow() {
  cat >"${SHELLSPEC_TMPBASE}/test-actions.yml" <<'YAML'
on:
  push:
    branches:
      - main
    paths:
      - '_tools/**'
  pull_request:
    branches:
      - main
YAML
}

Parameters
push "['paths']"
pull_request "[]"
End

It "reports $2 for $1"
split_filters_workflow
When call trigger_path_filters "${SHELLSPEC_TMPBASE}/test-actions.yml" "$1"
The status should be success
The output should equal "$2"
End
End

# Two runs of one pull request would each find no coverage comment and each post one.
It "runs once per pull request, a newer push cancelling the run before it"
When call yq -r '.concurrency.group, .concurrency["cancel-in-progress"]' "$WORKFLOW"
The line 1 of output should equal '${{ github.workflow }}-${{ github.event.pull_request.number || github.sha }}'
The line 2 of output should equal "true"
End

Describe "Test Summary"
It "is the job named Test Summary, and runs whatever the jobs it waits for did"
When call yq -r '.jobs["test-summary"].name, .jobs["test-summary"]["if"]' "$WORKFLOW"
The line 1 of output should equal "Test Summary"
The line 2 of output should equal "always()"
End

# A job added later is covered only if it is listed here too.
It "waits for every other job in the workflow"
When call yq -r '(.jobs | keys | map(select(. != "test-summary")) | sort | join(" ")), (.jobs["test-summary"].needs | sort | join(" "))' "$WORKFLOW"
The line 1 of output should equal "coverage integration-tests security-scan unit-tests validation-tests"
The line 2 of output should equal "coverage integration-tests security-scan unit-tests validation-tests"
End
End

Describe "the summary step"
summary_step() {
  yq -r '.jobs["test-summary"].steps[] | select(.name == "Generate test summary") | .run' "$WORKFLOW"
}

# Runs the step with the results given for unit, validation, integration, security scan and
# coverage, in a scratch directory holding the downloaded results directory.
run_summary() {
  local dir
  dir=$(mktemp -d "${SHELLSPEC_TMPBASE}/test-summary.XXXXXX")
  mkdir -p "$dir/test-results/unit"
  : >"$dir/test-results/unit/act.txt"
  summary_file="$dir/summary.md"
  # Last, so the function returns the step's own status.
  (cd "$dir" &&
    UNIT_RESULT=$1 VALIDATION_RESULT=$2 INTEGRATION_RESULT=$3 SECURITY_RESULT=$4 \
      COVERAGE_RESULT=$5 GITHUB_STEP_SUMMARY="$summary_file" sh -c "$(summary_step)")
}

Describe "passing runs"
Parameters
success success success success success
success success success success skipped
End

It "passes with coverage $5 and every other job passed"
When call run_summary "$1" "$2" "$3" "$4" "$5"
The status should be success
The output should equal ""
End
End

Describe "failing runs"
Parameters
skipped success success success success "Unit Tests (skipped)"
success failure success success success "Validation Tests (failure)"
success success cancelled success success "Integration Tests (cancelled)"
success success success failure success "Security Scan (failure)"
success success success skipped success "Security Scan (skipped)"
success success success success failure "Test Coverage (failure)"
success success success success cancelled "Test Coverage (cancelled)"
End

It "fails naming $6"
When call run_summary "$1" "$2" "$3" "$4" "$5"
The status should be failure
The output should equal "::error::Test jobs that did not pass: $6"
End
End

It "names every job that did not pass"
When call run_summary failure success success failure skipped
The status should be failure
The output should equal "::error::Test jobs that did not pass: Unit Tests (failure), Security Scan (failure)"
End

It "writes each job's result to the job summary"
run_summary success success success failure skipped >/dev/null || true
When call cat "$summary_file"
The output should include "- **Unit Tests**: 1 action(s) tested"
The output should include "**Status**: ❌ Did not pass: Security Scan (failure)"
The output should include "- Security Scan: failure"
The output should include "- Test Coverage: skipped"
End
End

Describe "the coverage comment"
# sticky_comment.spec.sh tests the action, which updates only its own comment, read from every page,
# and posts nothing on a fork's pull request.
It "is posted through the sticky-comment action, with its own marker, from the text the summary step wrote"
When call yq -r '.jobs.coverage.steps[] | select(.name == "Post coverage comment") | (.["if"], .uses, .with.marker, .with["body-file"])' "$WORKFLOW"
The line 1 of output should equal "steps.coverage-summary.outputs.body-file != ''"
The line 2 of output should equal "./.github/actions/sticky-comment"
The line 3 of output should equal "<!-- coverage-comment -->"
The line 4 of output should equal '${{ steps.coverage-summary.outputs.body-file }}'
End

Describe "its summary step"
before() {
  shellspec_setup_test_env "test-actions-coverage"
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "test-actions-coverage"
}
AfterEach 'after'

coverage_step() {
  yq -r '.jobs.coverage.steps[] | select(.id == "coverage-summary") | .run' "$WORKFLOW"
}

# Runs the step in a scratch checkout that holds a coverage_comment.md of the pull request's own.
run_coverage_step() {
  local dir
  dir=$(mktemp -d "${SHELLSPEC_TMPBASE}/coverage.XXXXXX")
  printf 'committed by the pull request\n' >"$dir/coverage_comment.md"
  if [ "$1" = with-summary ]; then
    mkdir -p "$dir/_tests/coverage"
    printf '{"coverage_percent": 80, "tested_actions": 20, "total_actions": 25}\n' >"$dir/_tests/coverage/summary.json"
  fi
  (cd "$dir" && sh -c "$(coverage_step)")
}

It "writes the text under RUNNER_TEMP, to the job summary too, and names the file"
When call run_coverage_step with-summary
The status should be success
The output should equal "Coverage: 80%"
The contents of file "$GITHUB_OUTPUT" should equal "body-file=${RUNNER_TEMP}/coverage_comment.md"
The contents of file "${RUNNER_TEMP}/coverage_comment.md" should include "- **Action Coverage**: 80% (20/25 actions)"
The contents of file "$GITHUB_STEP_SUMMARY" should include "- **Action Coverage**: 80% (20/25 actions)"
End

It "names no file without a coverage summary, so a committed coverage_comment.md is never posted"
When call run_coverage_step without-summary
The status should be success
The output should equal ""
The contents of file "$GITHUB_OUTPUT" should equal ""
End
End
End

Describe "the secret scan"
It "scans with the TruffleHog the local action installs"
When call yq -r '.jobs["security-scan"].steps[] | select(.name == "Install TruffleHog" or .name == "Scan for secrets") | .uses // .env.TRUFFLEHOG' "$WORKFLOW"
The line 1 of output should equal "./.github/actions/install-trufflehog"
The line 2 of output should equal '${{ steps.install-trufflehog.outputs.path }}'
End

scan_step() {
  yq -r '.jobs["security-scan"].steps[] | select(.name == "Scan for secrets") | .run' "$WORKFLOW"
}

# Runs the step for event $1, with the pull request's base and head $2 and $3 and the push's
# before and after $4 and $5. The TruffleHog it runs prints its arguments and exits with
# FAKE_STATUS.
run_scan() {
  local fake="${SHELLSPEC_TMPBASE}/trufflehog"
  printf '%s\n' '#!/bin/sh' 'echo "$*"' 'exit "${FAKE_STATUS:-0}"' >"$fake"
  chmod +x "$fake"
  (cd "$SHELLSPEC_TMPBASE" &&
    TRUFFLEHOG="$fake" FAKE_STATUS="${FAKE_STATUS:-0}" EVENT_NAME=$1 PR_BASE=$2 PR_HEAD=$3 PUSH_BEFORE=$4 \
      PUSH_AFTER=$5 sh -c "$(scan_step)")
}

FLAGS="--only-verified --fail --fail-on-scan-errors --no-update --github-actions"
ZERO=0000000000000000000000000000000000000000

Describe "its range"
Parameters
pull_request base1 head1 "" "" "--branch head1 $FLAGS --since-commit base1" "a pull request scans its own commits"
push "" "" before1 after1 "--branch after1 $FLAGS --since-commit before1" "a push scans its own commits"
push "" "" "$ZERO" after1 "--branch after1 $FLAGS" "a push with no commit before it scans the whole history"
workflow_dispatch "" "" "" "" "--branch HEAD $FLAGS" "a manual run scans the whole history"
End

It "is right when $7"
When call run_scan "$1" "$2" "$3" "$4" "$5"
The output should equal "git file://${SHELLSPEC_TMPBASE} $6"
End
End

# 183 is TruffleHog's status for a finding under --fail.
It "fails with TruffleHog's status"
FAKE_STATUS=183
When call run_scan pull_request base1 head1 "" ""
The status should equal 183
The output should equal "git file://${SHELLSPEC_TMPBASE} --branch head1 $FLAGS --since-commit base1"
End
End
End
