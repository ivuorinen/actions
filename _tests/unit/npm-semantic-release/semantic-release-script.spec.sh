#!/usr/bin/env shellspec
# Tests for npm-semantic-release/semantic_release.mjs, which runs semantic-release through its
# JavaScript API and sets the action's outputs. They run the script as the Run Semantic Release
# step does, from the prefix the install step copies it into, with stand-ins there: a
# semantic-release that logs how it was called to STUB_LOG, then throws STUB_THROW when it is
# set or returns STUB_RESULT, with the engines range engines() writes; the semver beside it,
# which logs what it was asked to STUB_LOG and takes every range but "unsupported"; a semver at
# the prefix's top level that throws when it is loaded, since the script reads the range with
# the semver semantic-release itself loads; and an @actions/core with only an import entry, as
# the real one has, whose setOutput writes NAME=VALUE lines to the output file.

Describe "npm-semantic-release semantic_release.mjs"
SCRIPT="${PROJECT_ROOT}/npm-semantic-release/semantic_release.mjs"

before() {
  shellspec_setup_test_env "npm-semantic-release-script-$$"
  TOOLS="${SHELLSPEC_TEST_TEMP_DIR}/tools"
  release="${TOOLS}/node_modules/semantic-release"
  core="${TOOLS}/node_modules/@actions/core"
  mkdir -p "${release}/node_modules/semver" "${TOOLS}/node_modules/semver" "$core"
  printf '%s\n' '{"name": "tools", "private": true}' >"${TOOLS}/package.json"
  cp "$SCRIPT" "${TOOLS}/semantic_release.mjs"
  cat >"${release}/index.js" <<'JS'
import { appendFileSync } from 'node:fs';
export default async (...args) => {
  appendFileSync(process.env.STUB_LOG, `${JSON.stringify({ called: args })}\n`);
  if (process.env.STUB_THROW) {
    throw new Error(process.env.STUB_THROW);
  }
  return JSON.parse(process.env.STUB_RESULT);
};
JS
  printf '%s\n' '{"name": "semver", "version": "7.0.0"}' >"${release}/node_modules/semver/package.json"
  cat >"${release}/node_modules/semver/index.js" <<'JS'
const { appendFileSync } = require('node:fs');
exports.satisfies = (version, range) => {
  appendFileSync(process.env.STUB_LOG, `${JSON.stringify({ version, range })}\n`);
  return range !== 'unsupported';
};
JS
  printf '%s\n' '{"name": "semver", "version": "6.0.0"}' >"${TOOLS}/node_modules/semver/package.json"
  printf '%s\n' "throw new Error('loaded the semver at the top of the prefix');" >"${TOOLS}/node_modules/semver/index.js"
  printf '%s\n' '{"name": "@actions/core", "version": "3.0.1", "type": "module", "exports": {".": {"import": "./core.js"}}}' \
    >"${core}/package.json"
  cat >"${core}/core.js" <<'JS'
import { appendFileSync } from 'node:fs';
export function setOutput(name, value) {
  appendFileSync(process.env.GITHUB_OUTPUT, `${name}=${value}\n`);
}
JS
  export TOOLS STUB_LOG="${SHELLSPEC_TEST_TEMP_DIR}/semantic-release.log" STUB_RESULT='false' STUB_THROW=""
  : >"$STUB_LOG"
  : >"$GITHUB_OUTPUT"
  engines '^22.14.0 || >= 24.10.0'
}
BeforeEach 'before'

after() {
  unset TOOLS STUB_LOG STUB_RESULT STUB_THROW
  shellspec_cleanup_test_env "npm-semantic-release-script-$$"
}
AfterEach 'after'

# engines RANGE: the stand-in semantic-release's package.json, with RANGE as its engines range.
engines() {
  jq -n --arg range "$1" '{name: "semantic-release", version: "25.0.9", type: "module", main: "index.js", engines: {node: $range}}' \
    >"${TOOLS}/node_modules/semantic-release/package.json"
}

run_script() {
  node "${TOOLS}/semantic_release.mjs"
}

# output NAME: the value the script set for NAME.
output() {
  awk -v name="$1" 'index($0, name "=") == 1 { print substr($0, length(name) + 2); exit }' "$GITHUB_OUTPUT"
}

published() {
  output new_release_published
}

released_version() {
  output new_release_version
}

Describe "a release semantic-release made"
# A pre-release and a build version pass through as semantic-release gives them.
Parameters
"1.2.0"
"2.0.0-rc.1"
"1.2.0+build.5"
End

It "is published, with its version $1"
STUB_RESULT="{\"lastRelease\": {\"version\": \"1.1.0\"}, \"nextRelease\": {\"version\": \"$1\"}}"
When call run_script
The status should be success
The result of function published should equal "true"
The result of function released_version should equal "$1"
End
End

It "sets no release when semantic-release returns false"
When call run_script
The status should be success
The contents of file "$GITHUB_OUTPUT" should equal "$(printf 'new_release_published=false\nnew_release_version=')"
End

It "sets no release for a result with no next release"
STUB_RESULT='{"lastRelease": {"version": "1.1.0"}, "commits": []}'
When call run_script
The status should be success
The contents of file "$GITHUB_OUTPUT" should equal "$(printf 'new_release_published=false\nnew_release_version=')"
End

# With no options, the repository's configuration and the environment decide everything.
It "calls semantic-release with no options"
When call run_script
The status should be success
The contents of file "$STUB_LOG" should include '{"called":[]}'
End

It "checks the running Node.js against semantic-release's engines range with the semver semantic-release loads"
When call run_script
The status should be success
The contents of file "$STUB_LOG" should include "{\"version\":\"$(node -p process.version)\",\"range\":\"^22.14.0 || >= 24.10.0\"}"
End

It "fails before releasing on a Node.js outside semantic-release's engines range"
engines 'unsupported'
When call run_script
The status should be failure
The stdout should equal "::error::semantic-release needs Node.js unsupported, and this is $(node -p process.version)"
The contents of file "$STUB_LOG" should not include "called"
The contents of file "$GITHUB_OUTPUT" should equal ""
End

# semantic-release logs the error with its secrets hidden, and stops hiding them before it
# throws, so a message that could hold one, or a workflow command, is not printed again.
It "fails without repeating the message of an error semantic-release throws"
STUB_THROW=$'release failed with the value of RELEASE_VALUE\n::warning::injected'
When call run_script
The status should be failure
The stdout should equal "::error::semantic-release failed: its log above gives the reason"
The contents of file "$GITHUB_OUTPUT" should equal ""
End

# Node's error for a missing module runs over several lines, and the script's error is one
# workflow command.
It "fails with one escaped workflow command when semantic-release cannot load"
rm -rf "${TOOLS}/node_modules/semantic-release"
When call run_script
The status should be failure
The lines of stdout should equal 1
The stdout should start with "::error::Cannot find module 'semantic-release/package.json'"
The stdout should include "%0A"
The contents of file "$GITHUB_OUTPUT" should equal ""
End

# A release the outputs could not report would leave the caller's workflow reading none.
It "fails before releasing when @actions/core cannot load"
rm -rf "${TOOLS}/node_modules/@actions/core"
When call run_script
The status should be failure
The stdout should start with "::error::Cannot find package '@actions/core'"
The contents of file "$STUB_LOG" should not include "called"
The contents of file "$GITHUB_OUTPUT" should equal ""
End

# semantic-release's own log goes to stdout; the script sets the outputs through @actions/core
# and prints nothing of its own on success.
It "sets the outputs through @actions/core alone"
STUB_RESULT='{"nextRelease": {"version": "1.2.0"}}'
When call run_script
The status should be success
The stdout should equal ""
The result of function published should equal "true"
The result of function released_version should equal "1.2.0"
End
End
