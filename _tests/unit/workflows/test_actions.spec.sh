#!/usr/bin/env shellspec
# test-actions.yml's Test Summary job is the check the branch ruleset requires, so it must wait
# for every other job and fail unless each passed. Its summary step runs here as the workflow
# writes it, as does the secret scan, which must pass TruffleHog each event's own commits.
# The coverage comment must skip a fork's pull request, whose read-only token cannot comment.

Describe "test-actions.yml"
WORKFLOW="${PROJECT_ROOT}/.github/workflows/test-actions.yml"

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
It "skips a fork's pull request"
When call yq -r '.jobs.coverage.steps[] | select(.name == "Post coverage comment") | .["if"]' "$WORKFLOW"
The output should include "github.event.pull_request.head.repo.full_name == github.repository"
End

# Anyone can write the marker into a comment, and updating someone else's fails the job.
It "updates only its own comment, read from every page"
When call yq -r '.jobs.coverage.steps[] | select(.name == "Post coverage comment") | .with.script' "$WORKFLOW"
The output should include "github.paginate(github.rest.issues.listComments"
The output should include "c.user?.login === 'github-actions[bot]'"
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
