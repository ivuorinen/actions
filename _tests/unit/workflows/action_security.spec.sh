#!/usr/bin/env shellspec
# action-security.yml reports the security scan without opening issues. After the scan, whatever
# its result, the analyze job writes the result to the job summary on every event and, on a pull
# request, keeps it in one comment through the sticky-comment action: posted when the scan does not
# pass, and marked cleared when it does. The action handles a fork's pull request, which
# sticky_comment.spec.sh tests. The report step runs here as the workflow writes it.

Describe "action-security.yml"
WORKFLOW="${PROJECT_ROOT}/.github/workflows/action-security.yml"

It "opens no issue and asks for no issues scope"
When call grep -E -n 'issues: *write|issues\.create\(|gh issue create|create-issue' "$WORKFLOW"
The status should be failure
The output should equal ""
End

Describe "the analyze job"
It "is the only job, and holds no scope the scan and its comments do not use"
When call yq -r -o=json -I=0 '(.jobs | keys), .jobs.analyze.permissions' "$WORKFLOW"
The line 1 of output should equal '["analyze"]'
The line 2 of output should equal '{"contents":"read","actions":"read","security-events":"write","pull-requests":"write"}'
End

It "reports after the scan on every outcome but a cancelled run, from the scan step's outputs"
When call yq -r '.jobs.analyze.steps[] | select(.id == "report") | (.["if"], .env.RESULT, .env.CRITICAL_ISSUES)' "$WORKFLOW"
The line 1 of output should equal '${{ !cancelled() }}'
The line 2 of output should equal '${{ steps.security-scan.outcome }}'
The line 3 of output should equal '${{ steps.security-scan.outputs.critical_issues }}'
End

# A job that times out is cancelled, and a cancelled job runs no report; a step that times out fails.
It "limits the scan inside the job's limit, so a scan that times out is reported"
When call yq -r '.jobs.analyze["timeout-minutes"], (.jobs.analyze.steps[] | select(.id == "security-scan") | .["timeout-minutes"])' "$WORKFLOW"
The line 1 of output should equal 30
The line 2 of output should equal 25
End

It "comments through the sticky-comment action, creating only when the report says so"
When call yq -r '.jobs.analyze.steps[] | select(.name == "Comment on the pull request") | (.["if"], .uses, .with.marker, .with["body-file"], .with.create)' "$WORKFLOW"
The line 1 of output should equal "\${{ !cancelled() && (steps.report.outputs.comment == 'create' || steps.report.outputs.comment == 'update') }}"
The line 2 of output should equal "./.github/actions/sticky-comment"
The line 3 of output should equal "<!-- action-security-comment -->"
The line 4 of output should equal '${{ steps.report.outputs.body-file }}'
The line 5 of output should equal "\${{ steps.report.outputs.comment == 'create' }}"
End
End

Describe "the report step"
before() {
  shellspec_setup_test_env "action-security-report"
  export TRIVY=true GITLEAKS=true HEAD_SHA=abc1234
}
BeforeEach 'before'

after() {
  unset TRIVY GITLEAKS HEAD_SHA
  shellspec_cleanup_test_env "action-security-report"
}
AfterEach 'after'

report_step() {
  yq -r '.jobs.analyze.steps[] | select(.id == "report") | .run' "$WORKFLOW"
}

# run_report RESULT CRITICAL TOTAL EVENT: the step, with the scan step's result and counts, on EVENT.
run_report() {
  RESULT=$1 CRITICAL_ISSUES=$2 TOTAL_ISSUES=$3 GITHUB_EVENT_NAME=$4 PR_HEAD_SHA=$HEAD_SHA \
    HAS_TRIVY_RESULTS=$TRIVY HAS_GITLEAKS_RESULTS=$GITLEAKS GITHUB_SHA=def5678 GITHUB_REPOSITORY=octo/demo \
    GITHUB_SERVER_URL=https://github.com GITHUB_RUN_ID=42 sh -c "$(report_step)"
}

body() {
  cat "${RUNNER_TEMP}/action-security.md"
}

body_has() {
  body | grep -F -q -- "$1"
}

Describe "on a pull request"
Parameters
success 0 4 update "## ✅ Action Security: cleared" "The scan of this pull request at abc1234 found no critical findings, out of 4 in all."
success 00 0 update "## ✅ Action Security: cleared" "found no critical findings, out of 0 in all."
failure 3 7 create "## 🚨 Action Security: critical findings" "The scan of this pull request at abc1234 found 3 critical findings, out of 7 in all."
failure 2 "" create "## 🚨 Action Security: critical findings" "found at least 2 critical findings. Not every scanner left a report, so there is no total."
failure 0 5 create "## ❌ Action Security: the scan failed" "found no critical findings, out of 5 in all, but failed on another check, such as a jactionlint finding."
failure 0 0 create "## ❌ Action Security: the scan failed" "found no critical findings, out of 0 in all, but failed on another check"
failure "" "" create "## ⚠️ Action Security: the scan did not finish" "The scan step's result: failure."
success "" "" create "## ⚠️ Action Security: the scan did not finish" "The scan step's result: success."
failure 0 "" create "## ⚠️ Action Security: the scan did not finish" "did not finish, so it counted no findings."
skipped "" "" create "## ⚠️ Action Security: the scan did not finish" "The scan step's result: skipped."
End

It "reports $1 with critical \"$2\" and total \"$3\" in a comment to $4"
When call run_report "$1" "$2" "$3" pull_request
The status should be success
The output should equal ""
The contents of file "$GITHUB_OUTPUT" should equal "$(printf 'comment=%s\nbody-file=%s' "$4" "${RUNNER_TEMP}/action-security.md")"
Assert test "$(body | head -1)" = "$5"
Assert body_has "$6"
End
End

# On a pull request the counts come from the pull request's own copy of security-scan.
It "reads a count with anything but digits as no count"
When call run_report failure '3<img src=x>' 7 pull_request
The status should be success
Assert test "$(body | head -1)" = "## ⚠️ Action Security: the scan did not finish"
Assert test "$(grep -c -F '<img' "${RUNNER_TEMP}/action-security.md")" = 0
End

It "writes the report, with each scanner and the run, to the job summary"
export TRIVY=false
When call run_report failure 3 7 pull_request
The status should be success
The contents of file "$GITHUB_STEP_SUMMARY" should equal "$(body)"
The contents of file "$GITHUB_STEP_SUMMARY" should include "- Trivy: no report, skipped or not finished"
The contents of file "$GITHUB_STEP_SUMMARY" should include "- Gitleaks: report counted"
The contents of file "$GITHUB_STEP_SUMMARY" should include "[The workflow run](https://github.com/octo/demo/actions/runs/42) has the details."
End

Describe "on another event"
Parameters
push
merge_group
End

It "writes only the job summary on $1, naming the commit the run scanned"
export HEAD_SHA=""
When call run_report failure 3 7 "$1"
The status should be success
The output should equal ""
The contents of file "$GITHUB_OUTPUT" should include "comment=skip"
The contents of file "$GITHUB_STEP_SUMMARY" should include "The scan of def5678 found 3 critical findings, out of 7 in all."
End
End
End
End
