#!/usr/bin/env shellspec
# The test runner and the spec helper remove each temporary directory they make, and none a
# caller gave them, and the spec helper stops a run where a file made there cannot be run.

Describe "temporary directories"
# Each example's TMPDIR is its own, so whatever is left there was left by the code it runs.
before() {
  PRIVATE_TMP="$(mktemp -d)"
  export TMPDIR="${PRIVATE_TMP}/tmp" TEST_REPORTS_DIR="${PRIVATE_TMP}/reports"
  mkdir -p "$TMPDIR"
}
BeforeEach 'before'
after() { rm -rf "$PRIVATE_TMP"; }
AfterEach 'after'

left_in_tmp() { find "$TMPDIR" -mindepth 1; }
# ShellSpec's runner removes its own work directory in the background as it exits (cleanup in
# libexec/shellspec-runner.sh), so a run of shellspec can return before that directory is gone.
# This waits up to five seconds for it, then prints what is still there.
left_after_shellspec() {
  local tries=50
  while [ -n "$(left_in_tmp)" ] && [ "$tries" -gt 0 ]; do
    sleep 0.1
    tries=$((tries - 1))
  done
  left_in_tmp
}
run_runner() { bash "${PROJECT_ROOT}/_tests/run-tests.sh" -t integration docker-build 2>&1; }

It "the runner removes the TEMP_DIR it made"
unset TEMP_DIR
When call run_runner
The status should be success
The output should include "Integration Skipped:         1"
Assert test -z "$(left_in_tmp)"
End

It "the runner keeps a TEMP_DIR its caller gave"
mkdir -p "${PRIVATE_TMP}/given"
export TEMP_DIR="${PRIVATE_TMP}/given"
When call run_runner
The status should be success
The output should include "Integration Skipped:         1"
The path "${PRIVATE_TMP}/given" should be directory
End

# ShellSpec's prechecker sources the helper in a process of its own, as here, and calls
# spec_helper_precheck alone, no other hook.
It "the spec helper removes, in ShellSpec's precheck, the TEMP_DIR it made"
precheck_alone() {
  env -u TEMP_DIR bash -c 'source "$1/_tests/unit/spec_helper.sh" && spec_helper_precheck' \
    _ "$PROJECT_ROOT" >/dev/null 2>&1
}
When call precheck_alone
The status should be success
Assert test -z "$(left_in_tmp)"
End

# Where a file mktemp makes cannot be run, the precheck stops a real run before any spec runs, and
# leaves nothing behind. A chmod first on PATH that changes nothing stands in for a filesystem
# mounted noexec. The run is a dry run, which would list this spec's examples, not run them, if
# the precheck let it go on, and it starts from an environment of its own: this run's SHELLSPEC_
# variables would steer it.
It "the spec helper's precheck stops the run where a file mktemp makes cannot be run"
precheck_unrunnable() {
  mkdir "${PRIVATE_TMP}/bin"
  printf '#!/bin/sh\n' >"${PRIVATE_TMP}/bin/chmod"
  /bin/chmod +x "${PRIVATE_TMP}/bin/chmod"
  (cd "$PROJECT_ROOT" && env -i HOME="$HOME" TMPDIR="$TMPDIR" PATH="${PRIVATE_TMP}/bin:${PATH}" \
    shellspec --no-banner --dry-run "$SHELLSPEC_SPECFILE")
}
When call precheck_unrunnable
The status should be failure
The stderr should include "a file mktemp makes in ${TMPDIR} cannot be run, as on a filesystem mounted noexec"
The output should not include "examples"
Assert test -z "$(left_after_shellspec)"
End

# ShellSpec loads the spec helper by a relative path, which cd looks up in a CDPATH the caller
# exports, printing the directory it finds into the helper's PROJECT_ROOT. The runner started by a
# relative path does the same with its SCRIPT_DIR.
It "the spec helper finds the project root with a CDPATH in the environment"
helper_with_cdpath() {
  (cd "$PROJECT_ROOT" && env -i HOME="$HOME" TMPDIR="$TMPDIR" PATH="$PATH" CDPATH=. \
    shellspec --no-banner --dry-run "$SHELLSPEC_SPECFILE")
}
When call helper_with_cdpath
The status should be success
The output should include "examples, 0 failures"
End

It "the runner started by a relative path finds its directory with a CDPATH in the environment"
relative_runner_with_cdpath() {
  (cd "$PROJECT_ROOT" && CDPATH=. bash _tests/run-tests.sh -t integration docker-build 2>&1)
}
When call relative_runner_with_cdpath
The status should be success
The output should include "Integration Skipped:         1"
Assert test -z "$(left_in_tmp)"
End
End
