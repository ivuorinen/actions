#!/usr/bin/env bash
# ShellSpec spec helper for GitHub Actions Testing Framework
# This file is automatically loaded by ShellSpec for all tests

set -euo pipefail

# cd looks a relative directory up in a CDPATH the caller exports and prints the one it finds,
# which $(cd ... && pwd) would take in. ShellSpec loads this file by a relative path.
unset CDPATH

# Get the project root directory (where .shellspec is located)
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# Test framework directories
TEST_ROOT="${PROJECT_ROOT}/_tests"
FRAMEWORK_DIR="${TEST_ROOT}/framework"
FIXTURES_DIR="${FRAMEWORK_DIR}/fixtures"
MOCKS_DIR="${FRAMEWORK_DIR}/mocks"

# Export directories for use by test cases and harness_wrapper functions
export PROJECT_ROOT TEST_ROOT FRAMEWORK_DIR FIXTURES_DIR MOCKS_DIR
# Only create TEMP_DIR if not already set (framework setup.sh will create it).
# Track ownership so the EXIT trap only deletes what this script created.
# A caller-provided TEMP_DIR (e.g. an inherited env var pointing to scratch
# space) MUST NOT be rm -rf'd.
if [ -z "${TEMP_DIR:-}" ]; then
  TEMP_DIR=$(mktemp -d) || exit 1
  _SPEC_HELPER_OWNS_TEMP_DIR=1
fi

# Clean TEMP_DIR on shell exit ONLY if we created it ourselves.
_spec_helper_cleanup_tempdir() {
  if [[ "${_SPEC_HELPER_OWNS_TEMP_DIR:-}" == "1" && -n "${TEMP_DIR:-}" && -d "${TEMP_DIR}" ]]; then
    rm -rf "${TEMP_DIR}"
  fi
}
# ShellSpec calls spec_helper_loaded in each process that runs specs, right after it sources this
# file. Its prechecker sources this file too, in a process of its own, and calls only
# spec_helper_precheck: an EXIT trap set there would replace the prechecker's own, which is how a
# precheck that fails stops the run, so the precheck removes the TEMP_DIR made there itself.
# It also looks up the harness's Python once, which every example inherits; when the lookup
# fails, each call to the harness tries it again and fails with the error.
spec_helper_loaded() {
  trap _spec_helper_cleanup_tempdir EXIT
  _harness_find_python || :
}
# The specs put stand-ins for tools first on PATH, in directories mktemp makes. Where a file made
# there cannot be run, as on a filesystem mounted noexec, a command lookup passes each stand-in
# over for the real tool of its name, which can reach the network, so no spec runs.
spec_helper_precheck() {
  local probe status=0
  _spec_helper_cleanup_tempdir
  probe=$(mktemp) || abort "mktemp could not make a file to run"
  { printf '#!/bin/sh\n' >"$probe" && chmod +x "$probe" && "$probe"; } 2>/dev/null || status=$?
  rm -f "$probe"
  [ "$status" -eq 0 ] ||
    abort "a file mktemp makes in ${TMPDIR:-/tmp} cannot be run, as on a filesystem mounted noexec: the specs' stand-ins for tools would be passed over for the real ones"
}

# Load framework utilities
# shellcheck source=_tests/framework/setup.sh
source "${FRAMEWORK_DIR}/setup.sh"
# shellcheck source=_tests/framework/utils.sh
source "${FRAMEWORK_DIR}/utils.sh"
# shellcheck source=_tests/framework/harness_wrapper.sh
source "${FRAMEWORK_DIR}/harness_wrapper.sh"

# Initialize testing framework
init_testing_framework

# ShellSpec specific setup
spec_helper_configure() {
  # Configure ShellSpec behavior

  # Set up environment variables for tests
  export GITHUB_ACTIONS=true
  export GITHUB_WORKSPACE="${PROJECT_ROOT}"
  export GITHUB_REPOSITORY="ivuorinen/actions"
  export GITHUB_SHA="test-sha"
  export GITHUB_REF="refs/heads/main"
  export GITHUB_TOKEN="test-token"

  # Temporary directory already created by mktemp above

  # Set up default GITHUB_OUTPUT if not already set
  if [[ -z ${GITHUB_OUTPUT:-} ]]; then
    export GITHUB_OUTPUT="${TEMP_DIR}/default-github-output"
    touch "$GITHUB_OUTPUT"
  fi

  # Quiet logging during ShellSpec runs to avoid output interference
  if [[ -z ${SHELLSPEC_VERSION:-} ]]; then
    log_info "ShellSpec helper configured - framework loaded"
  fi
}

# Run configuration
spec_helper_configure

# Helper functions specifically for ShellSpec tests

# Set up default input values for testing a single input
# This prevents validation failures when testing one input at a time
setup_default_inputs() {
  local action_name="$1"
  local input_name="$2"

  case "$action_name" in
  "docker-build" | "docker-publish")
    [[ "$input_name" != "image-name" ]] && export INPUT_IMAGE_NAME="test-image"
    [[ "$input_name" != "tag" ]] && export INPUT_TAG="latest"
    [[ "$action_name" == "docker-publish" && "$input_name" != "registry" ]] && export INPUT_REGISTRY="dockerhub"
    ;;
  "npm-publish" | "npm-semantic-release")
    [[ "$input_name" != "npm_token" ]] && export INPUT_NPM_TOKEN="ghp_123456789012345678901234567890123456"
    ;;
  "csharp-publish")
    [[ "$input_name" != "token" ]] && export INPUT_TOKEN="ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    [[ "$input_name" != "version" ]] && export INPUT_VERSION="1.0.0"
    [[ "$input_name" != "namespace" ]] && export INPUT_NAMESPACE="test-namespace"
    ;;
  "php-tests")
    [[ "$input_name" != "php-version" ]] && export INPUT_PHP_VERSION="8.1"
    ;;
  "go-build" | "go-lint")
    [[ "$input_name" != "go-version" ]] && export INPUT_GO_VERSION="1.21"
    ;;
  "codeql-analysis")
    [[ "$input_name" != "language" ]] && export INPUT_LANGUAGE="javascript"
    [[ "$input_name" != "token" ]] && export INPUT_TOKEN="ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    ;;
  "release-monthly")
    [[ "$input_name" != "token" ]] && export INPUT_TOKEN="ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    ;;
  "language-version-detect")
    [ "$input_name" != "language" ] && export INPUT_LANGUAGE="php"
    ;;
  esac
}

# Clean up default input values after testing
cleanup_default_inputs() {
  local action_name="$1"
  local input_name="$2"

  case "$action_name" in
  "docker-build" | "docker-publish")
    [[ "$input_name" != "image-name" ]] && unset INPUT_IMAGE_NAME
    [[ "$input_name" != "tag" ]] && unset INPUT_TAG
    [[ "$action_name" == "docker-publish" && "$input_name" != "registry" ]] && unset INPUT_REGISTRY
    ;;
  "npm-publish" | "npm-semantic-release")
    [[ "$input_name" != "npm_token" ]] && unset INPUT_NPM_TOKEN
    ;;
  "csharp-publish")
    [[ "$input_name" != "token" ]] && unset INPUT_TOKEN
    [[ "$input_name" != "version" ]] && unset INPUT_VERSION
    [[ "$input_name" != "namespace" ]] && unset INPUT_NAMESPACE
    ;;
  "php-tests")
    [[ "$input_name" != "php-version" ]] && unset INPUT_PHP_VERSION
    ;;
  "go-build" | "go-lint")
    [[ "$input_name" != "go-version" ]] && unset INPUT_GO_VERSION
    ;;
  "codeql-analysis")
    [[ "$input_name" != "language" ]] && unset INPUT_LANGUAGE
    [[ "$input_name" != "token" ]] && unset INPUT_TOKEN
    ;;
  "release-monthly")
    [[ "$input_name" != "token" ]] && unset INPUT_TOKEN
    ;;
  "language-version-detect")
    [ "$input_name" != "language" ] && unset INPUT_LANGUAGE
    ;;
  esac
}

# Enhanced test validation for ShellSpec
shellspec_validate_action_output() {
  local expected_key="$1"
  local expected_value="$2"
  local output_file="${3:-$GITHUB_OUTPUT}"

  if [[ ! -f $output_file ]]; then
    echo "Output file not found: $output_file" >&2
    return 1
  fi

  # Whole-line match (-x) so a prefix like "status=success" doesn't
  # falsely match "status=successfully-failed".
  if grep -Fxq "${expected_key}=${expected_value}" "$output_file"; then
    return 0
  else
    echo "Expected output not found: $expected_key=$expected_value" >&2
    echo "Actual outputs:" >&2
    cat "$output_file" >&2
    return 1
  fi
}

# Test environment setup that works with ShellSpec
shellspec_setup_test_env() {
  local test_name="${1:-shellspec-test}"

  # Create unique temporary directory for this test
  export SHELLSPEC_TEST_TEMP_DIR="${TEMP_DIR}/${test_name}-$$"
  mkdir -p "$SHELLSPEC_TEST_TEMP_DIR"

  # Create fake GitHub workspace
  export SHELLSPEC_TEST_WORKSPACE="${SHELLSPEC_TEST_TEMP_DIR}/workspace"
  mkdir -p "$SHELLSPEC_TEST_WORKSPACE"

  # Setup fake GitHub outputs
  export GITHUB_OUTPUT="${SHELLSPEC_TEST_TEMP_DIR}/github-output"
  export GITHUB_ENV="${SHELLSPEC_TEST_TEMP_DIR}/github-env"
  export GITHUB_PATH="${SHELLSPEC_TEST_TEMP_DIR}/github-path"
  export GITHUB_STEP_SUMMARY="${SHELLSPEC_TEST_TEMP_DIR}/github-step-summary"

  # The runner sets RUNNER_TEMP for every job, and steps write job-private files there
  export RUNNER_TEMP="${SHELLSPEC_TEST_TEMP_DIR}/runner-temp"
  mkdir -p "$RUNNER_TEMP"

  # Initialize output files
  touch "$GITHUB_OUTPUT" "$GITHUB_ENV" "$GITHUB_PATH" "$GITHUB_STEP_SUMMARY"

  # Change to test workspace
  cd "$SHELLSPEC_TEST_WORKSPACE"
}

# docker-build's build step reads the digest of a push from the metadata file buildx
# writes at its --metadata-file, a new path under RUNNER_TEMP. A spec that runs a push
# has the mocked docker write this stand-in there, for the one key the step reads.
write_docker_build_metadata() {
  export HARNESS_MOCK_WRITES_OPTION="--metadata-file"
  export HARNESS_MOCK_WRITES_CONTENT='{"containerimage.digest":"sha256:fixture"}'
}

# Test environment cleanup for ShellSpec
shellspec_cleanup_test_env() {
  local test_name="${1:-shellspec-test}"

  if [[ -n ${SHELLSPEC_TEST_TEMP_DIR:-} && -d $SHELLSPEC_TEST_TEMP_DIR ]]; then
    rm -rf "$SHELLSPEC_TEST_TEMP_DIR"
  fi

  # Return to project root
  cd "$PROJECT_ROOT"
}

# Export functions for use in specs
export -f shellspec_validate_action_output
export -f shellspec_setup_test_env shellspec_cleanup_test_env

# Export all framework functions for backward compatibility
export -f setup_test_env cleanup_test_env create_mock_repo
export -f create_mock_node_repo
export -f validate_action_output check_required_tools
export -f log_info log_success log_warning log_error
export -f validate_action_yml get_action_inputs get_action_outputs get_action_name
export -f test_action_outputs

# Quiet wrapper for validate_action_yml in tests
validate_action_yml_quiet() {
  validate_action_yml "$1" "true"
}

# =============================================================================
# VALIDATION TEST HELPERS
# =============================================================================
# Note: These helpers return validation results but cannot use ShellSpec commands
# They must be called from within ShellSpec It blocks

# Modern Python-based validation function for direct testing
validate_input_python() {
  local action_type="$1"
  local input_name="$2"
  local input_value="$3"

  # Save INPUT_ACTION_TYPE set-vs-unset state so we can restore it exactly.
  local _saved_action_type_set=false
  local _saved_action_type=""
  if [ -n "${INPUT_ACTION_TYPE+x}" ]; then
    _saved_action_type_set=true
    _saved_action_type="$INPUT_ACTION_TYPE"
  fi

  # When the `action` input itself is being tested, don't pre-set
  # INPUT_ACTION_TYPE — the test simulates a caller that passes only `action:`
  # and expects its value to be validated on its own.
  if [[ "$input_name" != "action" ]]; then
    export INPUT_ACTION_TYPE="$action_type"
  fi
  export VALIDATOR_QUIET="1" # Suppress success messages for tests

  # Set default values for commonly required inputs to avoid validation failures
  # when testing only one input at a time
  setup_default_inputs "$action_type" "$input_name"

  # When testing the `action` input with a value that names a real action,
  # also apply that action's default inputs so downstream validation has
  # the required fields populated (e.g. INPUT_IMAGE_NAME for docker-build).
  # Normalize underscores → dashes so e.g. npm_publish resolves to the
  # npm-publish case branch in setup_default_inputs.
  if [[ "$input_name" == "action" && -n "$input_value" ]]; then
    local normalized_action="${input_value//_/-}"
    setup_default_inputs "$normalized_action" "_action_test_sentinel"
  fi

  # Set the target input
  local input_var_name="INPUT_${input_name//-/_}"
  input_var_name="$(echo "$input_var_name" | tr '[:lower:]' '[:upper:]')"
  export "$input_var_name"="$input_value"

  # T-M3: save caller's GITHUB_OUTPUT (set vs unset) so we can restore it exactly.
  local _saved_github_output_set=false
  local _saved_github_output=""
  if [ -n "${GITHUB_OUTPUT+x}" ]; then
    _saved_github_output_set=true
    _saved_github_output="$GITHUB_OUTPUT"
  fi

  # Set up GitHub output file
  local temp_output
  temp_output=$(mktemp)
  export GITHUB_OUTPUT="$temp_output"

  # Call Python validator directly

  if [[ "${SHELLSPEC_DEBUG:-}" == "1" ]]; then
    echo "DEBUG: Testing $action_type $input_name=$input_value"
    echo "DEBUG: Environment variables:"
    env | grep "^INPUT_" | sort
  fi

  # Run the action's own self-contained validator (generated from the
  # canonical _validation/ kit). It is pure stdlib, and runs on the harness's
  # Python, as every helper here does. Only the exit code matters here (no spec asserts the
  # validator's text), and the generated validate.py prints ::error:: lines on
  # failure, so its output is discarded to keep ShellSpec from warning about
  # unexpected stdout. Use || to capture non-zero exit without tripping set -e.
  local exit_code=0
  _harness_python "${PROJECT_ROOT}/${action_type}/validate.py" >/dev/null 2>&1 || exit_code=$?

  # Clean up target input
  unset "$input_var_name" VALIDATOR_QUIET
  rm -f "$temp_output" 2>/dev/null || true

  # T-M3: restore GITHUB_OUTPUT exactly (handles set-to-empty vs unset)
  if [ "$_saved_github_output_set" = "true" ]; then
    export GITHUB_OUTPUT="$_saved_github_output"
  else
    unset GITHUB_OUTPUT
  fi

  # Restore INPUT_ACTION_TYPE exactly (handles set-to-empty vs unset)
  if [ "$_saved_action_type_set" = "true" ]; then
    export INPUT_ACTION_TYPE="$_saved_action_type"
  else
    unset INPUT_ACTION_TYPE
  fi

  # Clean up default inputs
  cleanup_default_inputs "$action_type" "$input_name"
  if [ "$input_name" = "action" ] && [ -n "$input_value" ]; then
    local normalized_action
    normalized_action=$(echo "$input_value" | tr '_' '-')
    cleanup_default_inputs "$normalized_action" "_action_test_sentinel"
  fi

  # Return the exit code for ShellSpec to check
  return $exit_code
}

# Version pinned as `NAME: 'x.y.z'` in an action's action.yml. Specs read the pin
# instead of repeating it, so a Renovate bump does not touch them.
pinned_version() {
  sed -n -E "s/^[[:space:]]+${2}:[[:space:]]+'([^']+)'.*/\1/p" "${PROJECT_ROOT}/${1}/action.yml" | head -n 1
}

# Each argument on its own line: the text a spec compares a multi-line output with.
lines() {
  printf '%s\n' "$@"
}

# Whether the tests run as root, whom no file mode stops: a spec that needs a directory it cannot
# list or search skips there.
running_as_root() {
  [ "$(id -u)" -eq 0 ]
}

# with_mode MODE DIR COMMAND...: run COMMAND with DIR at MODE, such as a directory it cannot
# search, and give DIR mode 0700 back after, so the test's directories can still be removed.
# COMMAND's status is the status.
with_mode() {
  local dir="$2" status=0
  chmod "$1" "$dir"
  shift 2
  # || captures a failing status without tripping set -e, so the mode is always given back.
  "$@" || status=$?
  chmod 0700 "$dir"
  return "$status"
}

# The paths filters (paths, paths-ignore) on one trigger of a workflow, as a sorted list,
# "[]" when it has none. A required check that a filter skips never reports, so the pull
# request it skipped could never merge. PyYAML reads the `on:` key as True.
trigger_path_filters() {
  _harness_python - "$1" "$2" <<'PY'
import sys

import yaml

path, name = sys.argv[1:]
with open(path, encoding="utf-8") as handle:
    doc = yaml.safe_load(handle)
trigger = (doc.get("on", doc.get(True)) or {}).get(name) or {}
print(sorted(key for key in trigger if key.startswith("paths")))
PY
}

# Give a step run by run_step the package manager its detect-pm step would report.
use_package_manager() {
  export HARNESS_STEP_OUTPUTS="{\"detect-pm\":{\"outputs\":{\"package-manager\":\"$1\"}}}"
}

# Write a stand-in install_tool.py to STUB_DIR, ${RUNNER_TEMP}/stub, which a spec passes to an
# install step as ACTION_PATH, so nothing is downloaded. It appends each call's arguments, as one
# line, to the file CALLS names, and fails the subcommand FAIL names for an archive whose name
# starts with FAIL_ARCHIVE, or any archive while that is empty. A download it lets through leaves
# an empty file where the archive would be, and an install an empty executable where the binary
# would be. security-scan's install-tool.spec.sh tests the real install_tool.py.
stand_in_install_tool() {
  STUB_DIR="${RUNNER_TEMP}/stub"
  mkdir -p "$STUB_DIR"
  export CALLS="${RUNNER_TEMP}/calls" FAIL="" FAIL_ARCHIVE=""
  : >"$CALLS"
  cat >"${STUB_DIR}/install_tool.py" <<'PY'
import os
import sys

with open(os.environ["CALLS"], "a", encoding="utf-8") as calls:
    calls.write(" ".join(sys.argv[1:]) + "\n")
if sys.argv[1] == os.environ["FAIL"] and os.path.basename(sys.argv[3]).startswith(os.environ["FAIL_ARCHIVE"]):
    print("::error::" + sys.argv[1] + " failed")
    sys.exit(1)
if sys.argv[1] == "download":
    open(sys.argv[3], "w", encoding="utf-8").close()
if sys.argv[1] == "install":
    binary = os.path.join(sys.argv[5], sys.argv[4].split("/")[-1])
    open(binary, "w", encoding="utf-8").close()
    os.chmod(binary, 0o755)
PY
}

# The calls the stand-in install_tool.py recorded, with the directory the step put on PATH shown
# as TOOLS.
recorded_calls() {
  sed "s|$(cat "$GITHUB_PATH")|TOOLS|g" "$CALLS"
}

# What the directory the step put on PATH holds, one name per line, sorted.
path_dir_listing() {
  find "$(cat "$GITHUB_PATH")" -mindepth 1 -maxdepth 1 -printf '%f\n' | LC_ALL=C sort
}

# The archive names an action's tools.sha256 pins, sorted.
pinned_archives() {
  awk '!/^#/ && NF { print $2 }' "${PROJECT_ROOT}/${1}/tools.sha256" | sort -u
}

# Each line of an action's tools.sha256 that is neither a comment, a blank line, nor a 64-character
# SHA-256 and an archive name in sha256sum format, then each digest or name it pins twice: nothing,
# for a file install_tool.py reads as meant.
malformed_pins() {
  awk '/^#/ || !NF { next }
    !(NF == 2 && $1 ~ /^[0-9a-f]+$/ && length($1) == 64) { print; next }
    digests[$1]++ { print "digest pinned twice: " $1 }
    names[$2]++ { print "archive pinned twice: " $2 }' "${PROJECT_ROOT}/${1}/tools.sha256"
}

# sha256_hex [FILE]: the SHA-256 of FILE, or of the standard input, in lowercase hex. Python's,
# since macOS has shasum but not sha256sum.
sha256_hex() {
  _harness_python -I -c 'import hashlib, pathlib, sys
data = pathlib.Path(sys.argv[1]).read_bytes() if sys.argv[1:] else sys.stdin.buffer.read()
print(hashlib.sha256(data).hexdigest())' "$@"
}

# Export the helpers above, so a bash an example starts can call them too.
export -f validate_action_yml_quiet validate_input_python pinned_version lines use_package_manager \
  stand_in_install_tool recorded_calls path_dir_listing pinned_archives malformed_pins sha256_hex

# Quiet logging during ShellSpec runs
if [[ -z ${SHELLSPEC_VERSION:-} ]]; then
  log_success "ShellSpec spec helper loaded successfully"
fi
