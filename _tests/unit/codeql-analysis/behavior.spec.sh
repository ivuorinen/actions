#!/usr/bin/env shellspec
# Behavior-level tests for codeql-analysis's `checkout-safety` and `output-path` steps.
#
# Autobuild, and the Java and C# dependency resolution in build mode none, run the
# checked-out code with the job's token and secrets. Outside an allowlist of events
# those can belong to the base repository in a run anyone can start, so a
# caller-chosen ref has to fail there before anything is checked out. The
# checkout and CodeQL steps are `uses:` steps the harness does not run, so their order
# and the sarif-file mapping are asserted against action.yml.

Describe "codeql-analysis (behavior)"
ACTION_DIR="${PROJECT_ROOT}/codeql-analysis"

before() {
  shellspec_setup_test_env "codeql-analysis-behavior-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "codeql-analysis-behavior-$$"
  harness_reset
}
AfterEach 'after'

Describe "checkout-safety"
# issue_comment, issues and discussion_comment are the events the old denylist
# missed, and release stands for every event the allowlist does not name.
Describe "on an event outside the allowlist"
Parameters
"pull_request_target"
"workflow_run"
"issue_comment"
"issues"
"discussion_comment"
"release"
End

It "refuses a custom checkout-ref on $1"
export GITHUB_EVENT_NAME="$1"
export INPUT_CHECKOUT_REF="feature/x"

When call run_step "${ACTION_DIR}" "checkout-safety"
The status should be failure
The stdout should include "::error::checkout-ref is not allowed on $1."
End

It "allows the default checkout on $1"
export GITHUB_EVENT_NAME="$1"
export INPUT_CHECKOUT_REF=""

When call run_step "${ACTION_DIR}" "checkout-safety"
The status should be success
End
End

Describe "on an allowlisted event"
Parameters
"pull_request"
"push"
"merge_group"
"schedule"
"workflow_dispatch"
End

It "allows a custom checkout-ref on $1"
export GITHUB_EVENT_NAME="$1"
export INPUT_CHECKOUT_REF="feature/x"

When call run_step "${ACTION_DIR}" "checkout-safety"
The status should be success
End
End

# run_step looks up steps by id regardless of position, so the harness cannot
# see a guard that moved below the code it protects.
It "runs before the repository is checked out"
guard_line=$(grep -n '^    - name: Validate checkout safety' "${ACTION_DIR}/action.yml" | cut -d: -f1)
checkout_line=$(grep -n '^    - name: Checkout repository' "${ACTION_DIR}/action.yml" | cut -d: -f1)
When call test "$guard_line" -lt "$checkout_line"
The status should be success
End

It "runs on every trigger, because no condition can skip it"
When call yq -r '.runs.steps[] | select(.id == "checkout-safety") | has("if")' "${ACTION_DIR}/action.yml"
The stdout should equal "false"
End
End

Describe "sarif-file output"
It "reads the output github/codeql-action/analyze sets"
When call grep -qF 'value: ${{ steps.analysis.outputs.sarif-output }}' "${ACTION_DIR}/action.yml"
The status should be success
End
End

# The analysis deletes the output directory, so a symlink on that path, committed or made by the
# build, would redirect the deletion. The directory "shared" stands in for a path outside the
# workspace.
Describe "output-path"
before_output() {
  export GITHUB_WORKSPACE="$PWD"
  mkdir shared
}
BeforeEach 'before_output'

It "refuses an output path through a symlinked directory"
ln -s "$PWD/shared" reports
export INPUT_OUTPUT="reports/sarif"
When call run_step "${ACTION_DIR}" "output-path"
The status should be failure
The stdout should include "::error::"
The stdout should include "reports is one"
End

It "refuses it after a leading ./"
ln -s "$PWD/shared" reports
export INPUT_OUTPUT="./reports/sarif"
When call run_step "${ACTION_DIR}" "output-path"
The status should be failure
The stdout should include "reports is one"
End

It "refuses an output directory that is itself a symlink"
ln -s "$PWD/shared" codeql-results
export INPUT_OUTPUT="codeql-results"
When call run_step "${ACTION_DIR}" "output-path"
The status should be failure
The stdout should include "codeql-results is one"
End

It "accepts a nested path of real directories"
mkdir -p reports/sarif
export INPUT_OUTPUT="reports/sarif"
When call run_step "${ACTION_DIR}" "output-path"
The status should be success
End

It "accepts a path that does not exist yet"
export INPUT_OUTPUT="codeql-results"
When call run_step "${ACTION_DIR}" "output-path"
The status should be success
End

# codeql-action's analyze fails on an empty output, so an empty input is the default.
It "checks the default directory for an empty output"
ln -s "$PWD/shared" codeql-results
export INPUT_OUTPUT=""
When call run_step "${ACTION_DIR}" "output-path"
The status should be failure
The stdout should include "codeql-results is one"
End

step_names() {
  yq -r '.runs.steps[].name' "${ACTION_DIR}/action.yml"
}

step_after_check() {
  step_names | grep -A1 -x 'Check output path' | tail -n 1
}

It "runs after the checkout and the build that could make the symlink"
autobuild_line=$(step_names | grep -n -x 'Autobuild' | cut -d: -f1)
check_line=$(step_names | grep -n -x 'Check output path' | cut -d: -f1)
When call test "$autobuild_line" -lt "$check_line"
The status should be success
End

It "is the last step before the analysis that deletes the directory"
When call step_after_check
The stdout should equal "Perform CodeQL Analysis"
End

It "runs on every trigger, because no condition can skip it"
When call yq -r '.runs.steps[] | select(.id == "output-path") | has("if")' "${ACTION_DIR}/action.yml"
The stdout should equal "false"
End
End
End
