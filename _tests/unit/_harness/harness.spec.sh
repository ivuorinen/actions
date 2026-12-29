#!/usr/bin/env shellspec
# End-to-end ShellSpec tests for the composite-step harness.

Describe "harness"
FIXTURES="${PROJECT_ROOT}/_tests/fixtures/harness"

before() {
  shellspec_setup_test_env "harness-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "harness-$$"
  harness_reset
}
AfterEach 'after'

Describe "echo-inputs fixture"
It "passes INPUT_FOO through to the step and writes the output"
export INPUT_FOO="hello"
When call run_step "${FIXTURES}/echo-inputs" "emit"
The status should be success
The file "$GITHUB_OUTPUT" should be exist
Assert expect_output echoed hello
End

It "takes an input's value from HARNESS_INPUTS over INPUT_FOO"
export INPUT_FOO="hello"
export HARNESS_INPUTS='{"foo":"exact"}'
When call run_step "${FIXTURES}/echo-inputs" "emit"
The status should be success
Assert expect_output echoed exact
End

It "forgets HARNESS_INPUTS on harness_reset"
export HARNESS_INPUTS='{"foo":"exact"}'
When call harness_reset
The variable HARNESS_INPUTS should be undefined
End
End

Describe "expect_output"
It "checks the last value written for a key, as GitHub keeps it"
printf '%s\n' 'flag=false' 'other=1' 'flag=true' >"$GITHUB_OUTPUT"
When call expect_output flag false
The status should be failure
The stderr should include "flag is 'true', expected 'false'"
End

It "reads a heredoc body as the value, not as keys"
printf '%s\n' 'flag=true' 'details<<EOF' 'flag=false' 'EOF' >"$GITHUB_OUTPUT"
When call expect_output flag true
The status should be success
End

# A value ending in a newline: $(...) would strip it, so the harness compares instead.
It "keeps a heredoc value's trailing newline"
printf '%s\n' 'details<<EOF' 'value' '' 'EOF' >"$GITHUB_OUTPUT"
expected=$(printf 'value\n.')
When call expect_output details "${expected%.}"
The status should be success
End

It "does not match a heredoc value without its trailing newline"
printf '%s\n' 'details<<EOF' 'value' '' 'EOF' >"$GITHUB_OUTPUT"
When call expect_output details value
The status should be failure
The stderr should include "details is 'value\\n', expected 'value'"
End

It "passes when the last value written matches"
printf '%s\n' 'flag=false' 'flag=true' >"$GITHUB_OUTPUT"
When call expect_output flag true
The status should be success
End

It "does not take a longer key for the one asked"
printf '%s\n' 'flag=true' 'flag_extra=false' >"$GITHUB_OUTPUT"
When call expect_output flag true
The status should be success
End

# Values that look like options are data, not arguments to the harness.
It "fails on a mismatched value that looks like --help"
printf '%s\n' 'flag=wrong' >"$GITHUB_OUTPUT"
When call expect_output flag --help
The status should be failure
The stderr should include "flag is 'wrong', expected '--help'"
End

It "passes on a matching value that looks like an option"
printf '%s\n' 'flag=--verbose' 'count=-1' >"$GITHUB_OUTPUT"
When call expect_output flag --verbose
The status should be success
End

It "passes on a matching negative number"
printf '%s\n' 'count=-1' >"$GITHUB_OUTPUT"
When call expect_output count -1
The status should be success
End

It "fails when the key was never written"
printf '%s\n' 'other=1' >"$GITHUB_OUTPUT"
When call expect_output flag ""
The status should be failure
The stderr should include "flag was never written"
End
End

Describe "uses-gh fixture"
It "fails not-found when gh is not mocked"
# The harness shadows unmocked external commands with a not-found stub, so an
# unmocked gh fails as "not found" even on runners where gh ships in /usr/bin.
When call run_step "${FIXTURES}/uses-gh" "fetch"
The status should not be success
The stderr should include "not found"
End

It "runs when gh is mocked"
mock_command gh "release list *" "v2026.4.0"
When call run_step "${FIXTURES}/uses-gh" "fetch"
The status should be success
Assert expect_output tag "v2026.4.0"
End

It "records each argv entry of a mocked call separately"
argv_entries_are_not_joined() { ! expect_argv gh "release list" 2>/dev/null; }
mock_command gh "release list *" "v2026.4.0"
When call run_step "${FIXTURES}/uses-gh" "fetch"
The status should be success
Assert expect_argv gh release list
Assert argv_entries_are_not_joined
End
End

Describe "uses-curl fixture (external CLI present in /usr/bin)"
It "blocks an unmocked external command even when it exists on the system PATH"
# curl ships in /usr/bin on CI runners (and macOS), so this guards the
# regression where gh in /usr/bin slipped past the old system-dir PATH
# restriction: the harness must shadow it regardless of where it is installed.
When call run_step "${FIXTURES}/uses-curl" "fetch"
The status should not be success
The stderr should include "not found"
End
End

Describe "if-conditional fixture"
It "runs the gated step when prior step outputs match"
When call run_all_owned_steps "${FIXTURES}/if-conditional"
The status should be success
Assert expect_output flag yes
Assert expect_output ran true
End
End

Describe "env-export fixture (issue #559)"
It "makes GITHUB_ENV exports visible to subsequent steps"
When call run_all_owned_steps "${FIXTURES}/env-export"
The status should be success
The output should include "hello_world"
End
End

Describe "retry-step fixture"
It "reports success when only an earlier line of an unguarded command fails"
When call run_retry_step "${FIXTURES}/retry-step" "Unguarded"
The status should be success
End

It "stops at the first failure when the command begins with set -eu"
When call run_retry_step "${FIXTURES}/retry-step" "Guarded"
The status should be failure
End

It "fails when a single-line command fails"
When call run_retry_step "${FIXTURES}/retry-step" "Single line"
The status should be failure
End

It "fails loudly when the named retry step does not exist"
When call run_retry_step "${FIXTURES}/retry-step" "Missing"
The status should be failure
The stderr should include "retry step 'Missing' not found"
End

# Run literally, the command would test a non-empty string and pass for the wrong reason.
It "refuses a command that holds an expression instead of running it literally"
When call run_retry_step "${FIXTURES}/retry-step" "Expression"
The status should be failure
The stderr should include "pass the value through env:"
End

It "refuses a run step that holds an expression instead of running it literally"
mkdir -p expression-fixture
cat >expression-fixture/action.yml <<'YAML'
runs:
  using: composite
  steps:
    - id: expr
      shell: sh
      run: test -n "${{ github.sha }}"
YAML
When call run_step "${PWD}/expression-fixture" "expr"
The status should be failure
The stderr should include "pass the value through env:"
End

It "names only the multi-line command that does not begin with set -eu"
When call list_unguarded_retry_commands "${FIXTURES}"
The status should be success
The output should equal "retry-step: Unguarded"
End

It "names every retry step that does not run bash"
When call list_retry_steps_without_bash "${FIXTURES}"
The status should be success
The lines of output should equal 4
The line 1 of output should equal "retry-step: Unguarded"
The line 4 of output should equal "retry-step: Expression"
The output should not include "retry-step: Bash"
End

It "names the unguarded commands of every action under the root"
mkdir -p scan-root/a scan-root/b
cp "${FIXTURES}/retry-step/action.yml" scan-root/a/
cp "${FIXTURES}/retry-step/action.yml" scan-root/b/
When call list_unguarded_retry_commands "${PWD}/scan-root"
The status should be success
The lines of output should equal 2
The line 1 of output should equal "a: Unguarded"
The line 2 of output should equal "b: Unguarded"
End
End

Describe "writes-file fixture"
It "has a mocked command write the content at an OPTION=PATH argument"
export HARNESS_MOCK_WRITES_OPTION="--out" HARNESS_MOCK_WRITES_CONTENT="written"
mock_command gh "report *" ""
When call run_step "${FIXTURES}/writes-file" "write"
The status should be success
Assert expect_output content written
End

It "writes a mock's own content in place of the shared one"
export HARNESS_MOCK_WRITES_OPTION="--out" HARNESS_MOCK_WRITES_CONTENT="written"
mock_command gh "report *" "" 0 "own"
When call run_step "${FIXTURES}/writes-file" "write"
The status should be success
Assert expect_output content own
End

It "writes a mock's own empty content"
export HARNESS_MOCK_WRITES_OPTION="--out" HARNESS_MOCK_WRITES_CONTENT="written"
mock_command gh "report *" "" 0 ""
When call run_step "${FIXTURES}/writes-file" "write"
The status should be success
Assert expect_output content ""
End

It "writes nothing without HARNESS_MOCK_WRITES_OPTION"
mock_command gh "report *" ""
When call run_step "${FIXTURES}/writes-file" "write"
The status should be success
Assert expect_output content none
End

# A tool that fails has written nothing to read.
It "writes nothing when the mocked call fails"
export HARNESS_MOCK_WRITES_OPTION="--out" HARNESS_MOCK_WRITES_CONTENT="written"
mock_command gh "report *" "" 1
When call run_step "${FIXTURES}/writes-file" "write"
The status should be success
Assert expect_output content none
Assert expect_output status 1
End
End

Describe "step-outputs fixture"
It "resolves an earlier step's output from HARNESS_STEP_OUTPUTS in run_step"
export HARNESS_STEP_OUTPUTS='{"first":{"outputs":{"flag":"seeded"}}}'
When call run_step "${FIXTURES}/step-outputs" "reader"
The status should be success
Assert expect_output seen seeded
End

It "resolves an earlier step's output to empty without HARNESS_STEP_OUTPUTS"
When call run_step "${FIXTURES}/step-outputs" "reader"
The status should be success
Assert expect_output seen ""
End
End

Describe "event-payload fixture"
It "resolves github.event fields from the file at GITHUB_EVENT_PATH"
printf '%s' '{"repository":{"default_branch":"trunk"}}' >event.json
export GITHUB_EVENT_PATH="${PWD}/event.json"
When call run_step "${FIXTURES}/event-payload" "emit"
The status should be success
Assert expect_output default-branch trunk
End

It "resolves github.event fields to empty without a payload file"
export GITHUB_EVENT_PATH="${PWD}/absent.json"
When call run_step "${FIXTURES}/event-payload" "emit"
The status should be success
Assert expect_output default-branch ""
End

It "renders a true github.event field as GitHub does and runs a step gated on it"
printf '%s' '{"deleted":true}' >event.json
export GITHUB_EVENT_PATH="${PWD}/event.json"
When call run_all_owned_steps "${FIXTURES}/event-payload"
The status should be success
The output should include "ran-gated"
Assert expect_output deleted true
Assert expect_output deleted-or-fallback true
End

It "renders a false github.event field as GitHub does and skips a step gated on it"
printf '%s' '{"deleted":false}' >event.json
export GITHUB_EVENT_PATH="${PWD}/event.json"
When call run_all_owned_steps "${FIXTURES}/event-payload"
The status should be success
The output should not include "ran-gated"
The output should not include "ran-on-action"
Assert expect_output deleted false
End

# GitHub's || returns its first truthy operand, and boolean false is falsy.
It "takes the || fallback past a false github.event field"
printf '%s' '{"deleted":false}' >event.json
export GITHUB_EVENT_PATH="${PWD}/event.json"
When call run_step "${FIXTURES}/event-payload" "emit"
The status should be success
Assert expect_output deleted-or-fallback fallback
End

# Any nonempty string is truthy, not only "true".
It "runs a step gated on a nonempty string github.event field"
printf '%s' '{"action":"opened"}' >event.json
export GITHUB_EVENT_PATH="${PWD}/event.json"
When call run_all_owned_steps "${FIXTURES}/event-payload"
The status should be success
The output should include "ran-on-action"
The output should not include "ran-gated"
End
End

# validation_core.py --validate answers as a generated validate.py does.
Describe "validation_core.py --validate"
validate_core() {
  uv run --locked "${PROJECT_ROOT}/_tests/shared/validation_core.py" --validate "${PROJECT_ROOT}/go-lint" "${2:-token}" "$1"
}

It "refuses a value of only whitespace, as the generated runner does"
When call validate_core " "
The status should be failure
The stderr should include "is only whitespace: leave the input out for its default"
End

It "takes an empty value as unset"
When call validate_core ""
The status should be success
End

It "refuses an input the spec has no check for"
When call validate_core "v1" no-such-input
The status should be failure
The stderr should equal "_validation/spec.py has no check for go-lint's no-such-input"
End
End

Describe "validate_input_python"
# Going on would let an example that expects a failure pass, so the helper ends the example.
validate_then_report() {
  validate_input_python "$@" || echo "went on after status $?"
}

It "ends the example for an input the validator has no check for"
When run validate_then_report go-lint no-such-input "v1"
The status should be failure
The stdout should equal ""
The stderr should equal "validate_input_python: go-lint/validate.py checks no input named no-such-input"
End

It "leaves no input set for the next call"
When call validate_input_python npm-publish scope "@acme"
The status should be success
The variable INPUT_SCOPE should be undefined
The variable INPUT_NPM_TOKEN should be undefined
End
End

# A version manager's shim reads the version files of the directory it starts in, and mise's
# refuses a .tool-versions naming a version it does not accept, as detected-version's fixtures
# do. These stand-ins for uv and python3 refuse a .tool-versions that holds "evil" the same way,
# and otherwise run the tool they stand in for.
Describe "the harness's Python"
setup_shims() {
  WORK=$(mktemp -d "${TEMP_DIR}/harness-python.XXXXXX")
  mkdir "${WORK}/shims" "${WORK}/workspace"
  local tool real
  for tool in uv python3; do
    real=$(command -v "$tool") || continue
    printf '#!/bin/sh\nif grep -q evil .tool-versions 2>/dev/null; then\n  echo "shim: invalid version in .tool-versions" >&2\n  exit 1\nfi\nexec %s "$@"\n' \
      "'${real}'" >"${WORK}/shims/${tool}"
    chmod +x "${WORK}/shims/${tool}"
  done
  printf 'python 3.13$(evil)\n' >"${WORK}/workspace/.tool-versions"
}
BeforeEach 'setup_shims'
AfterEach 'rm -rf "$WORK"'

# in_workspace COMMAND...: COMMAND in the workspace, with the stand-ins first on PATH and no
# interpreter looked up yet.
in_workspace() (
  unset HARNESS_PYTHON
  cd "${WORK}/workspace" || exit 1
  PATH="${WORK}/shims:${PATH}"
  "$@"
)

workspace_dir() { (cd "${WORK}/workspace" && pwd -P); }

It "looks the interpreter up from the project root, and runs it in the caller's directory"
When call in_workspace _harness_python -c 'import os, yaml; print(os.path.realpath(os.getcwd()))'
The status should be success
The output should equal "$(workspace_dir)"
End

mock_from_workspace() {
  mock_command tool '*' out
  cat "${HARNESS_SESSION}/mocks.json"
  harness_reset
}

It "records a mock from such a workspace"
When call in_workspace mock_from_workspace
The status should be success
The output should include '"command": "tool"'
End

It "reads a spec's own checks from such a workspace"
When call in_workspace sha256_hex .tool-versions
The status should be success
The output should match pattern '????????????????????????????????????????????????????????????????'
End

# An interpreter named before the run started, here one that only fails, is not the harness's.
source_with_outside_python() (
  HARNESS_PYTHON=/bin/false
  export HARNESS_PYTHON
  # shellcheck source=_tests/framework/harness_wrapper.sh
  source "${FRAMEWORK_DIR}/harness_wrapper.sh"
  _harness_python -c 'print("ran")'
)

It "takes no interpreter from outside the run"
When call source_with_outside_python
The status should be success
The output should equal "ran"
End
End
End
