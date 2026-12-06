#!/usr/bin/env shellspec
# biome-lint installs the action's package-lock.json with npm ci and runs that Biome by its path.
# Mocks match exact arguments, so anything else exits 127 and fails the example.

Describe "biome-lint tool pins"
ACTION_DIR="${PROJECT_ROOT}/biome-lint"

before() {
  shellspec_setup_test_env "biome-lint-pins-$$"
  harness_reset
  export INPUT_MAX_RETRIES="1"
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "biome-lint-pins-$$"
  harness_reset
}
AfterEach 'after'

Describe "Install Biome"
# mktemp names the prefix at random; the mock names it, so the layout below is where npm
# installed. npm itself is mocked, so what it would leave is laid out by hand: Biome's
# package.json, whose bin names the launcher at _bin, as Biome's does.
before_install() {
  _pkg="${RUNNER_TEMP}/biome-lint-tools/node_modules/@biomejs/biome"
  _bin="$_pkg/bin/biome"
  mkdir -p "$_pkg/bin"
  printf '%s\n' '{"name": "@biomejs/biome", "bin": {"biome": "bin/biome"}}' >"$_pkg/package.json"
  mock_command mktemp "-d ${RUNNER_TEMP}/biome-lint-tools.XXXXXX" "${RUNNER_TEMP}/biome-lint-tools"
}
BeforeEach 'before_install'

# The stand-in reports BIOME_BINARY too, which the step must clear: the real launcher would run
# whatever binary it names. npm marks the launcher executable only when the lock names it as a
# bin, so it is left unmarked here, and the step marks it.
installed_biome() {
  printf '%s\n' '#!/bin/sh' 'echo "Version: 2.6.6 ${BIOME_BINARY:-(no BIOME_BINARY)}"' >"$_bin"
  printf '%s' "$_bin"
}

locked_install_args() {
  printf 'ci --prefix %s --include=optional --ignore-scripts --no-audit --no-fund' "${RUNNER_TEMP}/biome-lint-tools"
}

# Succeed when the mocked npm ran `npm ci` exactly $1 times.
npm_ci_calls() {
  python3 - "${HARNESS_SESSION:?}/calls.jsonl" "$1" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as calls:
    count = sum(1 for call in map(json.loads, calls) if call[:2] == ["npm", "ci"])
if count != int(sys.argv[2]):
    sys.exit(f"npm ci ran {count} times, not {sys.argv[2]}")
PY
}

# mock_command matches a space-joined argv; expect_argv checks each argument stands alone.
It "installs the action's lockfile with npm ci and runs that Biome by path"
bin=$(installed_biome)
mock_command npm "$(locked_install_args)" ""
When call run_step "${ACTION_DIR}" "install-biome"
The status should be success
The stdout should include "Running Biome Version: 2.6.6 (no BIOME_BINARY) from $bin"
Assert expect_output bin "$bin"
Assert expect_argv npm ci --prefix "${RUNNER_TEMP}/biome-lint-tools" --include=optional --ignore-scripts --no-audit --no-fund
End

It "clears BIOME_BINARY, which would make the launcher run another binary"
bin=$(installed_biome)
mock_command npm "$(locked_install_args)" ""
export BIOME_BINARY="/elsewhere/biome"
When call run_step "${ACTION_DIR}" "install-biome"
The status should be success
The stdout should include "Version: 2.6.6 (no BIOME_BINARY)"
End

It "installs the lockfile the action ships"
installed_biome >/dev/null
mock_command npm "$(locked_install_args)" ""
run_install() {
  run_step "${ACTION_DIR}" "install-biome" >/dev/null &&
    cmp "${ACTION_DIR}/package-lock.json" "${RUNNER_TEMP}/biome-lint-tools/package-lock.json" &&
    cmp "${ACTION_DIR}/package.json" "${RUNNER_TEMP}/biome-lint-tools/package.json"
}
When call run_install
The status should be success
End

# An older Biome on PATH plays no part: the steps after run the locked one by its path, and
# nothing goes on PATH for the rest of the job.
It "leaves PATH alone when another Biome is on it"
mock_command biome "--version" "Version: 1.9.4"
bin=$(installed_biome)
mock_command npm "$(locked_install_args)" ""
When call run_step "${ACTION_DIR}" "install-biome"
The status should be success
The stdout should include "from $bin"
The contents of file "$GITHUB_PATH" should equal ""
End

# npm links .bin/biome to the file a lock's "bin" field names, which no hash covers, so the
# step runs the launcher Biome's own package.json names, whatever .bin holds.
It "runs the launcher Biome's package.json names, not the one in .bin"
bin=$(installed_biome)
mkdir -p "${RUNNER_TEMP}/biome-lint-tools/node_modules/.bin"
printf '%s\n' '#!/bin/sh' 'echo another' >"${RUNNER_TEMP}/biome-lint-tools/node_modules/.bin/biome"
chmod +x "${RUNNER_TEMP}/biome-lint-tools/node_modules/.bin/biome"
mock_command npm "$(locked_install_args)" ""
When call run_step "${ACTION_DIR}" "install-biome"
The status should be success
The stdout should include "Running Biome Version: 2.6.6 (no BIOME_BINARY) from $bin"
The stdout should not include "another"
Assert expect_output bin "$bin"
End

It "fails when npm ci leaves no launcher at the bin Biome's package.json names"
mock_command npm "$(locked_install_args)" ""
When call run_step "${ACTION_DIR}" "install-biome"
The status should be failure
The stdout should include "biome is not at $_bin after npm ci"
The stdout should include "::error::Failed to install Biome after 1 attempts"
End

It "fails when npm ci leaves no package.json for Biome"
installed_biome >/dev/null
rm "$_pkg/package.json"
mock_command npm "$(locked_install_args)" ""
When call run_step "${ACTION_DIR}" "install-biome"
The status should be failure
The stdout should include "no biome bin in $_pkg/package.json after npm ci"
The stdout should include "::error::Failed to install Biome after 1 attempts"
The stderr should include "package.json"
End

It "fails when it cannot mark the launcher executable"
installed_biome >/dev/null
mock_command npm "$(locked_install_args)" ""
mock_command chmod "+x $_bin" "" 1
When call run_step "${ACTION_DIR}" "install-biome"
The status should be failure
The stdout should include "cannot mark $_bin executable"
The stdout should include "::error::Failed to install Biome after 1 attempts"
End

# Parameters apply to every example after them in a block, so these have their own.
Describe "a package.json that names no biome bin"
Parameters
"a bin of another name" '{"name": "@biomejs/biome", "bin": {"other": "bin/biome"}}'
"no bin" '{"name": "@biomejs/biome"}'
End

It "fails when Biome's package.json has $1"
installed_biome >/dev/null
printf '%s\n' "$2" >"$_pkg/package.json"
mock_command npm "$(locked_install_args)" ""
When call run_step "${ACTION_DIR}" "install-biome"
The status should be failure
The stdout should include "no biome bin in $_pkg/package.json after npm ci"
The stdout should include "::error::Failed to install Biome after 1 attempts"
End
End

# A probe that fails sends the step to the next attempt, which can still succeed.
It "retries an install whose Biome does not run yet"
export INPUT_MAX_RETRIES="2"
printf '%s\n' '#!/bin/sh' \
  'marker="$(dirname "$0")/probed"' \
  'if [ -f "$marker" ]; then echo "Version: 2.6.6"; else : >"$marker"; exit 1; fi' >"$_bin"
mock_command npm "$(locked_install_args)" ""
mock_command sleep "5" ""
When call run_step "${ACTION_DIR}" "install-biome"
The status should be success
The stdout should include "Attempt 2 of 2"
The stdout should include "Running Biome Version: 2.6.6 from $_bin"
Assert expect_output bin "$_bin"
# The retry installs again rather than only probing again.
Assert npm_ci_calls 2
End

# npm can leave the launcher without the platform binary it starts; that is no install.
It "names no Biome whose version probe fails"
printf '%s\n' '#!/bin/sh' 'echo "no platform binary" >&2' 'exit 1' >"$_bin"
mock_command npm "$(locked_install_args)" ""
When call run_step "${ACTION_DIR}" "install-biome"
The status should be failure
The stderr should include "no platform binary"
The stdout should include "biome at $_bin does not run"
The stdout should include "::error::Failed to install Biome after 1 attempts"
The contents of file "$GITHUB_OUTPUT" should not include "bin="
End

It "fails with an error when npm cannot install it"
mock_command npm "ci *" "" 1
When call run_step "${ACTION_DIR}" "install-biome"
The status should be failure
The stdout should include "::error::Failed to install Biome"
End
End

Describe "running the installed Biome"
# A copy the action installed runs by its path, kept whole however many spaces it holds. The
# stand-in records each argument on its own line, and whether BIOME_BINARY reached it.
before_run() {
  dir="${SHELLSPEC_TEST_TEMP_DIR}/runner temp/biome-lint-tools/node_modules/@biomejs/biome/bin"
  mkdir -p "$dir"
  printf '%s\n' '#!/bin/sh' \
    '{ printf "%s\n" "$@"; echo "${BIOME_BINARY:-(no BIOME_BINARY)}"; } >"$(dirname "$0")/argv"' \
    'printf "%s\n" "{\"version\":\"2.1.0\",\"runs\":[{\"tool\":{\"driver\":{\"name\":\"Biome\"}},\"results\":[]}]}"' >"$dir/biome"
  chmod +x "$dir/biome"
  export HARNESS_STEP_OUTPUTS="{\"install-biome\":{\"outputs\":{\"bin\":\"$dir/biome\"}}}"
  export INPUT_FAIL_ON_ERROR="true" BIOME_BINARY="/elsewhere/biome"
}
BeforeEach 'before_run'

It "checks with the Biome the install step named"
run_check() { run_step "${ACTION_DIR}" "check" >/dev/null && cat "$dir/argv"; }
When call run_check
The status should be success
The line 1 of output should equal "check"
The line 2 of output should equal "."
The line 3 of output should equal "--reporter=sarif"
The line 4 of output should equal "(no BIOME_BINARY)"
End

It "fixes with the Biome the install step named"
mock_command git "diff --name-only" ""
run_fix() { run_step "${ACTION_DIR}" "fix" >/dev/null && cat "$dir/argv"; }
When call run_fix
The status should be success
The line 1 of output should equal "check"
The line 2 of output should equal "--write"
The line 3 of output should equal "."
The line 4 of output should equal "(no BIOME_BINARY)"
End

# Biome exits 1 for problems it could not fix and for a run that failed alike, so fix mode
# cannot keep what it changed, as eslint-lint does on its exit status 1.
It "fails the fix step on Biome's exit status 1, whatever it changed"
printf '%s\n' '#!/bin/sh' 'exit 1' >"$dir/biome"
mock_command git "diff --name-only" "a.js"
When call run_step "${ACTION_DIR}" "fix"
The status should equal 1
The stdout should include "::error::Biome fix failed with exit status 1"
Assert expect_output status "failure"
End

# A report already in the checkout is not this run's result; the upload takes only the report
# the check step names in sarif_file.
It "replaces a report left in the checkout and names the one it wrote"
printf '%s\n' "stale" >biome-report.sarif
When call run_step "${ACTION_DIR}" "check"
The status should be success
The stdout should include "Biome check completed"
The contents of file "biome-report.sarif" should equal '{"version":"2.1.0","runs":[{"tool":{"driver":{"name":"Biome"}},"results":[]}]}'
Assert expect_output sarif_file "biome-report.sarif"
End

# Biome exits 1 both for findings and for a configuration it rejects; only findings come
# with a SARIF report.
It "fails when Biome writes no report, even with fail-on-error off"
printf '%s\n' '#!/bin/sh' 'echo "biome.json: String values must be double quoted." >&2' 'exit 1' >"$dir/biome"
export INPUT_FAIL_ON_ERROR="false"
When call run_step "${ACTION_DIR}" "check"
The status should equal 1
The stdout should include "String values must be double quoted"
The stdout should include "::error::Biome did not scan the code (exit status 1); see its diagnostics above"
The stdout should satisfy no_workflow_command '^::error::Biome did not scan the code '
The path "biome-report.sarif" should not be exist
The contents of file "$GITHUB_OUTPUT" should not include "sarif_file="
Assert expect_output status failure
End

# A report shaped like Biome's, with the version and tool metadata the uploader requires.
findings_report() {
  printf '%s' '{"$schema":"https://json.schemastore.org/sarif-2.1.0.json","version":"2.1.0","runs":[{"tool":{"driver":{"name":"Biome"}},"results":['
  printf '%s' "$1"
  printf '%s\n' ']}]}'
}

It "leaves findings to fail-on-error and names their report for upload"
report=$(findings_report '{"ruleId":"lint/a","level":"error","message":{"text":"a"}},{"ruleId":"lint/b","level":"warning","message":{"text":"b"}}')
printf '%s\n' '#!/bin/sh' "cat <<'EOF'" "$report" 'EOF' 'exit 1' >"$dir/biome"
export INPUT_FAIL_ON_ERROR="false"
When call run_step "${ACTION_DIR}" "check"
The status should be success
The stdout should include "::error::Biome check found 1 errors and 1 warnings"
Assert expect_output sarif_file "biome-report.sarif"
Assert expect_output status failure
Assert expect_output errors 1
Assert expect_output warnings 1
End

# codeql-action's upload logs a URI it finds invalid as it is. Biome writes paths raw, so a % in
# one is the file name's own, and a colon in the first segment would read as a scheme.
It "makes each report URI a valid URI reference, encoding the raw paths Biome writes"
result_at() {
  printf '{"ruleId":"lint/a","level":"error","message":{"text":"a"},"locations":[{"physicalLocation":'
  printf '{"artifactLocation":{"uri":"%s"}}}]}' "$1"
}
uris="$(result_at 'x\n::warning::f ##[warning]l.js'),$(result_at 'a%20b c.js'),$(result_at 'c:d.js')"
report=$(findings_report "${uris},$(result_at 'file:x.js'),$(result_at 'file:///w/a b.js')")
printf '%s\n' '#!/bin/sh' "cat <<'EOF'" "$report" 'EOF' 'exit 1' >"$dir/biome"
export INPUT_FAIL_ON_ERROR="false"
When call run_step "${ACTION_DIR}" "check"
The status should be success
The stdout should include "::error::Biome check found 5 errors and 0 warnings"
The value "$(jq -r '[.runs[].results[].locations[].physicalLocation.artifactLocation.uri] | join(" ")' biome-report.sarif)" \
  should equal 'x%0A%3A%3Awarning%3A%3Af%20%23%23%5Bwarning%5Dl.js a%2520b%20c.js c%3Ad.js file%3Ax.js file:///w/a%20b.js'
Assert expect_output sarif_file "biome-report.sarif"
End

# Biome writes a report of no results when it processed no files, and exits 1 as for findings.
It "fails when Biome processed no files, uploading nothing"
printf '%s\n' '#!/bin/sh' "cat <<'EOF'" "$(findings_report '')" 'EOF' \
  'echo "  × No files were processed in the specified paths." >&2' 'exit 1' >"$dir/biome"
export INPUT_FAIL_ON_ERROR="false"
When call run_step "${ACTION_DIR}" "check"
The status should equal 1
The stdout should include "No files were processed"
The stdout should include "::error::Biome did not scan the code (exit status 1)"
The path "biome-report.sarif" should not be exist
The contents of file "$GITHUB_OUTPUT" should not include "sarif_file="
Assert expect_output status failure
End

# A file Biome skips as too large leaves a warning in the report, but Biome still processed no
# files: the diagnostic on stderr says so.
It "fails when Biome processed no files, even with a skipped-file warning in its report"
report=$(findings_report '{"ruleId":"check","level":"warning","message":{"text":"The size of the file is 1.5 MiB, which exceeds the configured maximum of 1.0 MiB"}}')
printf '%s\n' '#!/bin/sh' "cat <<'EOF'" "$report" 'EOF' \
  'echo "  × No files were processed in the specified paths." >&2' 'exit 1' >"$dir/biome"
export INPUT_FAIL_ON_ERROR="false"
When call run_step "${ACTION_DIR}" "check"
The status should equal 1
The stdout should include "No files were processed"
The stdout should include "::error::Biome did not scan the code (exit status 1)"
The path "biome-report.sarif" should not be exist
The contents of file "$GITHUB_OUTPUT" should not include "sarif_file="
Assert expect_output status failure
End

# Only Biome's own diagnostic counts: the launcher's stderr can carry other lines that happen to
# share its words.
It "keeps a clean scan whose stderr mentions processing in an unrelated line"
printf '%s\n' '#!/bin/sh' "cat <<'EOF'" "$(findings_report '')" 'EOF' \
  'echo "Fixture note: No files were processed by the fixture generator" >&2' >"$dir/biome"
When call run_step "${ACTION_DIR}" "check"
The status should be success
The stdout should include "Fixture note"
The stdout should include "Biome check completed: 0 errors, 0 warnings"
Assert expect_output sarif_file "biome-report.sarif"
Assert expect_output status success
End

# The words of the diagnostic in another line do not count either, on a run with findings.
It "keeps a scan with findings whose stderr has the diagnostic's words in another line"
report=$(findings_report '{"ruleId":"lint/a","level":"error","message":{"text":"a"}}')
printf '%s\n' '#!/bin/sh' "cat <<'EOF'" "$report" 'EOF' \
  'echo "Fixture note: No files were processed in the specified paths. Using cached inputs." >&2' 'exit 1' >"$dir/biome"
export INPUT_FAIL_ON_ERROR="false"
When call run_step "${ACTION_DIR}" "check"
The status should be success
The stdout should include "Fixture note"
The stdout should include "::error::Biome check found 1 errors and 0 warnings"
Assert expect_output sarif_file "biome-report.sarif"
End

# Biome's diagnostics name the repository's files, and a name can hold a newline followed by a
# workflow command.
It "prints the check's diagnostics inside a fence, so a line of them starts no workflow command"
printf '%s\n' '#!/bin/sh' "cat <<'EOF'" "$(findings_report '')" 'EOF' \
  "printf 'x\n::warning::forged' >&2" >"$dir/biome"
When call run_step "${ACTION_DIR}" "check"
The status should be success
The stdout should include "::warning::forged"
The stdout should satisfy no_workflow_command
Assert expect_output status success
End

It "prints the fix's output inside a fence, so a line of it starts no workflow command"
printf '%s\n' '#!/bin/sh' "printf 'Fixed x\n::warning::forged\n'" >"$dir/biome"
mock_command git "diff --name-only" "a.js"
When call run_step "${ACTION_DIR}" "fix"
The status should be success
The stdout should include "::warning::forged"
The stdout should satisfy no_workflow_command
Assert expect_output files_changed 1
End

# git warns with a file's name as it is when the file's line endings or encoding will change. The
# harness mocks print stdout only, so the step's script runs with a stand-in git on PATH.
It "prints git's warnings inside a fence, so a line of them starts no workflow command"
warning_git="${SHELLSPEC_TEST_TEMP_DIR}/warning-git"
mkdir -p "$warning_git"
printf '%s\n' '#!/bin/sh' 'echo a.js' \
  "printf '%s\\n' \"failed to encode 'x\" \"::warning::forged ##[warning]y.js' from UTF-8 to UTF-16\" >&2" >"$warning_git/git"
chmod +x "$warning_git/git"
run_fix_script() {
  PATH="${warning_git}:${PATH}" ACTION_PATH="$ACTION_DIR" BIOME_BIN="$dir/biome" \
    sh -c "$(step_value "$ACTION_DIR" fix run)"
}
When call run_fix_script
The status should be success
The stdout should include "::warning::forged"
The stdout should satisfy no_workflow_command
The stderr should equal ""
Assert expect_output files_changed 1
End

# security-scan's fence-output.spec.sh tests the script; this keeps biome-lint's copy that script.
It "ships security-scan's fence_output.sh unchanged"
When call cmp "${ACTION_DIR}/fence_output.sh" "${PROJECT_ROOT}/security-scan/fence_output.sh"
The status should be success
End

# The report must be the one SARIF document Biome writes: other output on stdout, or a JSON
# document that is not SARIF, is no report the uploader takes.
Describe "a report that is not one SARIF document"
Parameters
"another JSON document before it" '{"log":"preload"}'
"an empty JSON object instead" ''
End

It "fails on a report with $1"
if [ -n "$2" ]; then
  printf '%s\n' '#!/bin/sh' "echo '$2'" "cat <<'EOF'" "$(findings_report '')" 'EOF' >"$dir/biome"
else
  printf '%s\n' '#!/bin/sh' "echo '{}'" >"$dir/biome"
fi
export INPUT_FAIL_ON_ERROR="false"
When call run_step "${ACTION_DIR}" "check"
The status should be failure
The stdout should include "::error::Biome did not scan the code (exit status 0)"
The contents of file "$GITHUB_OUTPUT" should not include "sarif_file="
End
End

# A status above 1, as for a Biome killed after it wrote its report, is no completed run.
It "fails when Biome exits above 1, even with findings in its report"
report=$(findings_report '{"ruleId":"lint/a","level":"error","message":{"text":"a"}}')
printf '%s\n' '#!/bin/sh' "cat <<'EOF'" "$report" 'EOF' 'exit 143' >"$dir/biome"
export INPUT_FAIL_ON_ERROR="false"
When call run_step "${ACTION_DIR}" "check"
The status should equal 143
The stdout should include "::error::Biome did not scan the code (exit status 143)"
The contents of file "$GITHUB_OUTPUT" should not include "sarif_file="
Assert expect_output status failure
End

It "counts warnings apart from errors on a run that passes"
report=$(findings_report '{"ruleId":"lint/b","level":"warning","message":{"text":"b"}}')
printf '%s\n' '#!/bin/sh' "cat <<'EOF'" "$report" 'EOF' >"$dir/biome"
When call run_step "${ACTION_DIR}" "check"
The status should be success
The stdout should include "Biome check completed: 0 errors, 1 warnings"
Assert expect_output status success
Assert expect_output errors 0
Assert expect_output warnings 1
End

It "removes a report left in the checkout when no Biome runs"
printf '%s\n' "stale" >biome-report.sarif
export HARNESS_STEP_OUTPUTS='{"install-biome":{"outputs":{"bin":""}}}'
When call run_step "${ACTION_DIR}" "check"
The status should be failure
The stdout should include "::error::the install step named no Biome to run"
The path "biome-report.sarif" should not be exist
The contents of file "$GITHUB_OUTPUT" should not include "sarif_file="
End

Parameters
"check"
"fix"
End

It "fails $1 mode when the install step named no Biome"
export HARNESS_STEP_OUTPUTS='{"install-biome":{"outputs":{"bin":""}}}'
export INPUT_FAIL_ON_ERROR="true"
mock_command git "diff --name-only" ""
When call run_step "${ACTION_DIR}" "$1"
The status should be failure
The stdout should include "::error::the install step named no Biome to run"
Assert expect_output status failure
End
End

It "ships a complete npm lock for its Biome"
When call package_lock_problems "${ACTION_DIR}"
The status should be success
The stdout should equal ""
End

# npm ls takes a missing optional dependency for one this platform skips, so the check looks
# for every platform binary the launcher names.
It "reports a lock without one of Biome's platform binaries"
mkdir -p partial
cp "${ACTION_DIR}/package.json" partial/package.json
python3 - "${ACTION_DIR}/package-lock.json" partial/package-lock.json <<'PY'
import json
import sys

lock = json.load(open(sys.argv[1], encoding="utf-8"))
del lock["packages"]["node_modules/@biomejs/cli-linux-x64"]
json.dump(lock, open(sys.argv[2], "w", encoding="utf-8"), indent=2)
PY
When call package_lock_problems partial
The stdout should include "node_modules/@biomejs/biome needs @biomejs/cli-linux-x64, which the lock does not hold"
End

# pnpm and Yarn are not involved: npm installs the action's own lockfile, whatever the
# repository uses. oven-sh/ names both setup-bun and Bun's own release, so neither way of
# getting Bun is in the action.
It "does not set up a package manager just to install its own tool"
The contents of file "${ACTION_DIR}/action.yml" should not include "corepack"
The contents of file "${ACTION_DIR}/action.yml" should not include "oven-sh/"
The contents of file "${ACTION_DIR}/action.yml" should not include "detect-pm"
End
End
