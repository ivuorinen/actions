#!/usr/bin/env bash
# GitHub Actions Testing Framework - Main Test Runner
# Executes tests across all levels: unit, integration, and e2e

set -euo pipefail

# cd looks a relative directory up in a CDPATH the caller exports and prints the one it finds,
# which each $(cd ... && pwd) here would take in with the path pwd prints. Unset, it is not
# passed to the tests either.
unset CDPATH

# Script directory and test root
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEST_ROOT="$SCRIPT_DIR"

# Source framework utilities. setup.sh makes the framework's TEMP_DIR when the caller set none;
# the run removes the one it made when it exits, and never a TEMP_DIR the caller gave. Wherever
# the run stops, it also removes the directory run_integration_tests makes there for act, which
# holds the snapshot act runs over and the workflows' artifacts.
_run_tests_made_temp_dir=
_integration_work=
[ -n "${TEMP_DIR:-}" ] || _run_tests_made_temp_dir=1
# shellcheck source=_tests/framework/setup.sh
source "${TEST_ROOT}/framework/setup.sh"
run_tests_cleanup() {
  [ -z "$_integration_work" ] || rm -rf "$_integration_work"
  [ -z "$_run_tests_made_temp_dir" ] || cleanup_framework_temp
}
trap run_tests_cleanup EXIT

# Configuration
DEFAULT_TEST_TYPE="all"
DEFAULT_ACTION_FILTER=""
PARALLEL_JOBS=4
COVERAGE_ENABLED=true
REPORT_FORMAT="console"
# Overridable so a spec can run the runner without touching the outer run's reports
REPORTS_DIR="${TEST_REPORTS_DIR:-${TEST_ROOT}/reports}"
# The act binary to run integration workflows with. A spec sets this to a missing
# name or a stub, so the runner's reporting is tested with and without act.
ACT_BIN="${ACT_BIN:-act}"
# The image act runs the integration workflows in, pinned by digest: the act-latest tag is
# pushed again with other contents. .github/renovate.json's regex manager reads the pin, and a
# packageRule there enables the digest updates that move it.
# renovate: datasource=docker depName=catthehacker/ubuntu
ACT_IMAGE_TAG='act-latest@sha256:a885eaefeb10d9db35910b6932bdb3d9d03137956d24460974df78d753a9c5f8'
# Integration outcome counters, set by run_integration_tests. A workflow that was
# skipped (no act, no workflow file) is counted separately and never as a run.
INTEGRATION_ATTEMPTED=false
INTEGRATION_RUN=0
INTEGRATION_SKIPPED=0

# Usage information
usage() {
  cat <<EOF
GitHub Actions Testing Framework

Usage: $0 [OPTIONS] [ACTION_NAME...]

OPTIONS:
    -t, --type TYPE         Test type: unit, integration, e2e, all (default: all)
    -a, --action ACTION     Filter by specific action name
    -j, --jobs JOBS         Number of parallel jobs (default: 4)
    -c, --coverage          Enable coverage reporting (default: true)
    --no-coverage           Disable coverage reporting
    -f, --format FORMAT     Report format: console, json, junit, sarif (default: console)
    -v, --verbose           Enable verbose output
    -h, --help              Show this help message

EXAMPLES:
    $0                                  # Run all tests for all actions
    $0 -t unit                          # Run only unit tests
    $0 -a node-setup                    # Test only node-setup action
    $0 -t integration docker-build      # Integration tests for docker-build
    $0 --format json --coverage         # Full tests with JSON output and coverage
    $0 --format sarif                   # Generate SARIF report for security scanning

TEST TYPES:
    unit         - Fast unit tests for action validation and logic
    integration  - Integration tests using nektos/act or workflows
    e2e          - End-to-end tests with complete workflows
    all          - All test types (default)

EOF
}

# Parse command line arguments
parse_args() {
  local test_type="$DEFAULT_TEST_TYPE"
  local action_filter="$DEFAULT_ACTION_FILTER"
  local actions=()

  while [[ $# -gt 0 ]]; do
    case $1 in
    -t | --type)
      if [[ $# -lt 2 ]]; then
        echo "Error: $1 requires an argument" >&2
        usage
        exit 1
      fi
      test_type="$2"
      shift 2
      ;;
    -a | --action)
      if [[ $# -lt 2 ]]; then
        echo "Error: $1 requires an argument" >&2
        usage
        exit 1
      fi
      action_filter="$2"
      shift 2
      ;;
    -j | --jobs)
      if [[ $# -lt 2 ]]; then
        echo "Error: $1 requires an argument" >&2
        usage
        exit 1
      fi
      PARALLEL_JOBS="$2"
      shift 2
      ;;
    -c | --coverage)
      COVERAGE_ENABLED=true
      shift
      ;;
    --no-coverage)
      COVERAGE_ENABLED=false
      shift
      ;;
    -f | --format)
      if [[ $# -lt 2 ]]; then
        echo "Error: $1 requires an argument" >&2
        usage
        exit 1
      fi
      REPORT_FORMAT="$2"
      shift 2
      ;;
    -v | --verbose)
      set -x
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    --)
      shift
      actions+=("$@")
      break
      ;;
    -*)
      log_error "Unknown option: $1"
      usage
      exit 1
      ;;
    *)
      actions+=("$1")
      shift
      ;;
    esac
  done

  # Export for use in other functions
  export TEST_TYPE="$test_type"
  export ACTION_FILTER="$action_filter"
  TARGET_ACTIONS=("${actions[@]+"${actions[@]}"}")
}

# Discover available actions
discover_actions() {
  local actions=()

  if [[ ${#TARGET_ACTIONS[@]} -gt 0 ]]; then
    # Use provided actions
    actions=("${TARGET_ACTIONS[@]}")
  elif [[ -n $ACTION_FILTER ]]; then
    # Filter by pattern
    while IFS= read -r action_dir; do
      local action_name
      action_name=$(basename "$action_dir")
      if [[ $action_name == *"$ACTION_FILTER"* ]]; then
        actions+=("$action_name")
      fi
    done < <(find "${TEST_ROOT}/.." -mindepth 2 -maxdepth 2 -type f -name "action.yml" -exec dirname {} \; | sort)
  else
    # All actions
    while IFS= read -r action_dir; do
      local action_name
      action_name=$(basename "$action_dir")
      actions+=("$action_name")
    done < <(find "${TEST_ROOT}/.." -mindepth 2 -maxdepth 2 -type f -name "action.yml" -exec dirname {} \; | sort)
  fi

  # N-121: also include non-action component spec dirs under _tests/unit/ that have
  # specs but no top-level action.yml (e.g. claude-hooks, _harness,
  # fix-local-action-refs). Without this they were never executed by run-tests.sh
  # (CI uses default discovery), so their specs were dark. Skipped when explicit
  # TARGET_ACTIONS were passed; honors --action filtering and dedups.
  if [[ ${#TARGET_ACTIONS[@]} -eq 0 ]]; then
    local _existing=" ${actions[*]+${actions[*]}} "
    while IFS= read -r spec_dir; do
      ls "${spec_dir}"/*.spec.sh >/dev/null 2>&1 || continue
      local comp
      comp=$(basename "$spec_dir")
      [[ -n $ACTION_FILTER && $comp != *"$ACTION_FILTER"* ]] && continue
      [[ $_existing == *" $comp "* ]] && continue
      actions+=("$comp")
      _existing="${_existing}${comp} "
    done < <(find "${TEST_ROOT}/unit" -mindepth 1 -maxdepth 1 -type d | sort)
  fi

  log_info "Discovered ${#actions[@]} actions to test: ${actions[*]}"
  printf '%s\n' "${actions[@]}"
}

# Check if required tools are available
check_dependencies() {
  # Check for ShellSpec
  if ! command -v shellspec >/dev/null 2>&1; then
    log_warning "ShellSpec not found, attempting to install..."
    install_shellspec
  fi

  # Check for act (if running integration tests)
  if [[ $TEST_TYPE == "integration" || $TEST_TYPE == "all" ]]; then
    if ! command -v "$ACT_BIN" >/dev/null 2>&1; then
      log_warning "nektos/act not found, integration tests will be limited"
    fi
  fi

  # Unit specs call `uv run`; on a fresh clone or stale .venv uv prints its
  # "creating/rebuilding .venv" progress to stderr, which ShellSpec counts as a
  # warning and fails the first spec. Sync once here, quietly, before any spec runs.
  # --inexact keeps the dev extra install-tools synced, whose pre-commit the git hook runs.
  if [[ $TEST_TYPE == "unit" || $TEST_TYPE == "all" ]] && command -v uv >/dev/null 2>&1; then
    if ! (cd "${TEST_ROOT}/.." && uv sync --locked --inexact --quiet); then
      log_error "uv sync failed"
      exit 1
    fi
  fi

  # Check for coverage tools (if enabled)
  if [[ $COVERAGE_ENABLED == "true" ]]; then
    if ! command -v kcov >/dev/null 2>&1; then
      log_warning "kcov not found - coverage will use alternative methods"
    fi
  fi

  log_success "Dependency check completed"
}

# Install ShellSpec if not available
install_shellspec() {
  log_info "Installing ShellSpec testing framework..."

  local install_dir="${HOME}/.local"

  # The version and SHA-256 that CI's setup-test-environment pins, read from there, so a ShellSpec
  # bump moves one place and a local install takes the same archive as CI.
  local setup="${TEST_ROOT}/../.github/actions/setup-test-environment/action.yml"
  local shellspec_version checksum
  shellspec_version="$(sed -n -E "s/^[[:space:]]*SHELLSPEC_VERSION: '([^']+)'\$/\\1/p" "$setup")"
  checksum="$(sed -n -E "s/^[[:space:]]*SHELLSPEC_SHA256: '([0-9a-f]{64})'\$/\\1/p" "$setup")"
  if [[ -z "$shellspec_version" || -z "$checksum" ]]; then
    log_error "No ShellSpec version and SHA-256 pinned in ${setup}"
    exit 1
  fi

  # Download and install ShellSpec (download -> verify SHA256 -> extract -> install), all in
  # a new directory of this run's own: at a fixed path in /tmp another user of the machine
  # could swap the files between the checksum and the install.
  # _shellspec_work is intentionally non-local so the EXIT trap can still remove it.
  local tool
  for tool in mktemp curl tar make; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      log_error "$tool is required to install ShellSpec"
      exit 1
    fi
  done
  _shellspec_work="$(mktemp -d "${TMPDIR:-/tmp}/shellspec.XXXXXX")"
  local tarball="${_shellspec_work}/shellspec.tar.gz"

  # Ensure cleanup of the work directory
  # Use ${_shellspec_work:-} to handle an unset variable when the trap fires
  # T-H1: chain the outer EXIT trap: extract its command string (not the trap statement)
  # so eval executes the commands rather than re-registering the handler.
  # _old_trap_cmd is intentionally non-local so it survives function return.
  eval "set -- $(trap -p EXIT 2>/dev/null)"
  _old_trap_cmd="${3:-:}"
  trap 'rm -rf "${_shellspec_work:-}"; eval "${_old_trap_cmd:-:}"' EXIT

  log_info "Downloading ShellSpec ${shellspec_version} to ${tarball}..."
  if ! curl --proto '=https' --tlsv1.2 -fsSL -o "$tarball" "https://github.com/shellspec/shellspec/archive/refs/tags/${shellspec_version}.tar.gz"; then
    log_error "Failed to download ShellSpec ${shellspec_version}"
    exit 1
  fi

  # Compute SHA256 in a portable way
  local actual_sha
  if command -v sha256sum >/dev/null 2>&1; then
    actual_sha="$(sha256sum "$tarball" | awk '{print $1}')"
  elif command -v shasum >/dev/null 2>&1; then
    actual_sha="$(shasum -a 256 "$tarball" | awk '{print $1}')"
  else
    log_error "No SHA256 utility available (sha256sum or shasum required) to verify download"
    exit 1
  fi

  if [[ "$actual_sha" != "$checksum" ]]; then
    log_error "Checksum mismatch for ShellSpec ${shellspec_version} (expected ${checksum}, got ${actual_sha})"
    exit 1
  fi

  log_info "Checksum verified for ShellSpec ${shellspec_version}, extracting..."
  if ! tar -xzf "$tarball" -C "$_shellspec_work"; then
    log_error "Failed to extract ShellSpec archive"
    exit 1
  fi

  if ! (cd "${_shellspec_work}/shellspec-${shellspec_version}" && make install PREFIX="$install_dir"); then
    log_error "ShellSpec make install failed"
    exit 1
  fi

  # Add to PATH for this process only. A test runner must never mutate
  # the user's shell profile — print a suggestion instead.
  if [[ ":$PATH:" != *":${install_dir}/bin:"* ]]; then
    export PATH="${install_dir}/bin:$PATH"
    log_warning "ShellSpec installed to ${install_dir}/bin"
    log_warning "To persist, add to your shell profile: export PATH=\"${install_dir}/bin:\$PATH\""
  fi

  if command -v shellspec >/dev/null 2>&1; then
    log_success "ShellSpec installed successfully"
  else
    log_error "Failed to install ShellSpec"
    exit 1
  fi
}

# Run unit tests
run_unit_tests() {
  local actions=("$@")
  local failed_tests=()
  local passed_tests=()

  log_info "Running unit tests for ${#actions[@]} actions..."

  # Create test results directory
  mkdir -p "${REPORTS_DIR}/unit"

  for action in "${actions[@]}"; do
    local unit_test_dir="${TEST_ROOT}/unit/${action}"

    if [[ -d $unit_test_dir ]]; then
      log_info "Running unit tests for: $action"

      # Run ShellSpec tests
      local test_result=0
      local output_file="${REPORTS_DIR}/unit/${action}.txt"

      # Run shellspec and capture both exit code and output.
      # Pass the full relative path _tests/unit/$action so ShellSpec resolves the
      # spec directory correctly from the repo root. Passing just "$action" causes
      # ShellSpec to resolve it against CWD (repo root) and find the action source
      # directory instead — which contains no spec files → 0 examples reported.
      # --no-color: CI runners (GitHub Actions) force-enable ANSI codes via env vars
      # even when stdout is redirected to a file; without this flag the summary line
      # is wrapped in escape sequences and the grep below fails to match it.
      # T-C2: capture exit code separately so a crash doesn't silently pass.
      if (cd "$TEST_ROOT/.." && shellspec \
        --no-banner --no-warning-as-failure \
        --no-color \
        --format documentation \
        "_tests/unit/$action") >"$output_file" 2>&1; then
        shellspec_exit=0
      else
        shellspec_exit=$?
      fi

      # Parse the output to determine if tests passed.
      # col -b strips backspace overstrikes; grep matches the plain-text summary.
      # Missing summary line (spec crash / empty output) → FAIL (shellspec_exit non-zero).
      # "0 examples, 0 failures" → WARNING (no tests written yet, not a failure).
      # "N examples, 0 failures" (N≥1) → PASS.
      # T-C2: non-zero shellspec exit always fails regardless of summary content.
      # N-117: require the literal ", 0 failures" tail (kept in lockstep with
      # framework/test_runner_summary.sh classify_new). The old `.*0 failures?$`
      # also matched "N examples, 10 failures" (any count ending in 0).
      _summary_line=$(col -b <"$output_file" | grep -E '^[0-9][0-9]* examples?, 0 failures?$' || true)
      if [ "$shellspec_exit" -eq 0 ] && [ -n "$_summary_line" ]; then
        if echo "$_summary_line" | grep -q '^0 examples'; then
          log_warning "No examples in spec for: $action (0 examples, 0 failures)"
          passed_tests+=("$action")
        else
          log_success "Unit tests passed: $action"
          passed_tests+=("$action")
        fi
      else
        log_error "Unit tests failed: $action"
        failed_tests+=("$action")
        test_result=1
      fi

      # Show summary if verbose or on failure
      if [[ $test_result -ne 0 || ${BASHOPTS:-} == *"xtrace"* || $- == *x* ]]; then
        echo "--- Test output for $action ---"
        cat "$output_file"
        echo "--- End test output ---"
      fi
    else
      log_warning "No unit tests found for: $action"
    fi
  done

  # Report results
  log_info "Unit test results:"
  log_success "  Passed: ${#passed_tests[@]} actions"
  if [[ ${#failed_tests[@]} -gt 0 ]]; then
    log_error "  Failed: ${#failed_tests[@]} actions (${failed_tests[*]})"
    return 1
  fi

  return 0
}

# tracked_in_working_tree REPO: the paths REPO's index tracks that its working tree still holds
# as a file or a symbolic link, each NUL-terminated. A missing path has nothing to add, and
# update-index refuses one a directory has replaced, whose new files are untracked, and one under
# what is now a symbolic link. The working tree is tested, not git's view of it: diff-files skips
# an entry the index marks assume-unchanged or skip-worktree, so it does not name such an entry
# deleted. A submodule fails the snapshot, named: its files are in a repository of its own, which
# the snapshot would hold only as a link to its commit, so they would reach no job.
tracked_in_working_tree() (
  local entry path parent
  cd "$1" || return 1
  # Each entry reads "<mode> <object> <stage><TAB><path>".
  git ls-files -z --stage | while IFS= read -r -d '' entry; do
    path=${entry#*$'\t'}
    if [[ $entry == 160000\ * ]]; then
      log_error "The integration tests take no submodules, and ${path} is one"
      return 1
    fi
    [[ -L $path || -f $path ]] || continue
    parent=$path
    while [[ $parent == */* ]]; do
      parent=${parent%/*}
      [[ -L $parent ]] && continue 2
    done
    printf '%s\0' "$path"
  done
)

# act copies the directory it runs over into each job, uncommitted edits and all, and a fix mode's
# commit step commits every changed tracked file it finds there, then pushes. So the workflows run
# over a snapshot in the new directory $1 instead: a repository of its own whose one commit, with no
# parent, holds the working tree as git sees it, as CI's shallow checkout holds one commit. The
# snapshot has nothing to commit, and the repository the tests run from is left as it was, index
# and edits too. Its history, git config, stashes and other branches stay out of the jobs, so a file
# the working tree no longer has reaches no job in any form. --template= leaves out the hooks a
# template directory would add. The body is a subshell, so the GIT_* variables that place a
# repository, its index or its objects, which a git hook sets, are cleared for these commands
# alone: an inherited GIT_INDEX_FILE would point them at the repository's own index.
snapshot_working_tree() (
  local snapshot="$1" repo_root tree commit origin name
  while IFS= read -r name; do unset "$name"; done < <(git rev-parse --local-env-vars)
  repo_root="$(cd "${TEST_ROOT}/.." && pwd)" || return 1
  git init --quiet --template= "$snapshot" || return 1
  # The commit holds the working tree: every file the repository's index tracks that the working
  # tree still holds, with its edits, ignored or not, and every untracked file none of its ignore
  # rules hides, those of its .git/info/exclude and its own config included. The repository
  # applies its rules itself, so none of them is copied into the snapshot. An untracked
  # repository inside it stays out, which git would add only as a link to that repository's
  # commit. act copies a tracked file into a job even where an ignore rule matches it.
  { git -C "$repo_root" ls-files -z --others --exclude-standard && tracked_in_working_tree "$repo_root"; } |
    git -C "$snapshot" --work-tree="$repo_root" update-index --add --remove -z --stdin || return 1
  tree="$(git -C "$snapshot" write-tree)" || return 1
  # commit-tree runs no hooks, and the commit, which nobody keeps, is not signed.
  commit="$(git -C "$snapshot" -c user.name=run-tests.sh -c user.email=run-tests@localhost \
    commit-tree --no-gpg-sign -m "The working tree" "$tree")" || return 1
  # The commit goes on a branch, whose ref file is what the job's refs directory holds: act copies
  # only files and links into a job, never an empty directory, and git does not take a .git
  # without a refs directory for a repository. --force, since no files are checked out yet.
  git -C "$snapshot" checkout --quiet --force -B working-tree "$commit" || return 1
  # act names the repository from the origin remote's URL. The URL goes in as git resolves it, an
  # insteadOf rule applied, without the user or password it can carry after its ://, a remote
  # helper's name before it included, which a rule can add too: a job can read the snapshot's
  # config. An scp-style address, user@host:path, keeps its user: that form has no place for a
  # password, and SSH signs in with a key. A repository without an origin gives the snapshot none.
  # --verbose traces each command with the values it expands, so the trace stops before the URL
  # is read; the subshell leaves the rest of the run traced.
  set +x
  if origin="$(git -C "$repo_root" remote get-url origin 2>/dev/null)"; then
    if [[ $origin =~ ^([^/]*://)[^/]*@(.*)$ ]]; then
      origin="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
    fi
    git -C "$snapshot" remote add origin "$origin" || return 1
  fi
)

# Run integration tests using nektos/act
run_integration_tests() {
  local actions=("$@")
  local failed_tests=()
  local passed_tests=()

  log_info "Running integration tests for ${#actions[@]} actions..."

  # Create test results directory
  mkdir -p "${REPORTS_DIR}/integration"
  INTEGRATION_ATTEMPTED=true
  INTEGRATION_RUN=0
  INTEGRATION_SKIPPED=0

  # The snapshot and the artifacts' directories go in a directory of the run's own. Not local:
  # run_tests_cleanup removes it should the run stop before the end below. Its path is absolute
  # where TEMP_DIR is not, since act resolves a relative -W against -C.
  local snapshot="" work_parent
  if command -v "$ACT_BIN" >/dev/null 2>&1; then
    work_parent="$(cd "$TEMP_DIR" && pwd)" || return 1
    _integration_work="$(mktemp -d "${work_parent}/integration.XXXXXX")" || return 1
    snapshot="${_integration_work}/snapshot"
    if ! snapshot_working_tree "$snapshot"; then
      log_error "Cannot snapshot the working tree for act to run over"
      return 1
    fi
  fi

  for action in "${actions[@]}"; do
    local workflow_file="${TEST_ROOT}/integration/workflows/${action}-test.yml"

    if [[ -f $workflow_file ]]; then
      log_info "Running integration test workflow for: $action"

      # Run with act if available, otherwise skip
      if command -v "$ACT_BIN" >/dev/null 2>&1; then
        local output_file="${REPORTS_DIR}/integration/${action}.txt"

        # Create temp directory for artifacts
        local artifacts_dir
        artifacts_dir=$(mktemp -d "${_integration_work}/artifacts.XXXXXX") || exit 1

        # A workflow here runs fix modes that commit and push, and code from outside this
        # repository: the actions it calls, their dependencies and the tools they download. So
        # act runs over the snapshot snapshot_working_tree made, and what it would otherwise hand
        # the workflow from the developer's machine is held back:
        # - GITHUB_TOKEN is named empty. act fills it from `gh auth token` when no secret names
        #   it, the token gh uses, so a fix mode has no token to push with.
        # - The env, secret, variable and input files are empty. act reads .env, .secrets, .vars
        #   and .input from the directory it runs over into every job's environment, the
        #   secrets, the vars and the workflow's inputs. .gitignore hides all four, so the
        #   snapshot holds one only when it is tracked, and these flags keep act from reading it
        #   even then.
        # - No Docker socket is mounted. act mounts the host's into each job container, and a
        #   job could start a container that mounts the host's home directory.
        # act still applies the developer's own actrc, though these flags override its values.
        # The new action cache fetches only the pinned commit of each action; the old one clones
        # the whole repository, about 1.5 GB for codeql-action, whose upload step eslint-lint
        # has. act leaves a failed workflow's containers running, with their volumes, unless
        # told to remove them; the output file keeps the log.
        if "$ACT_BIN" workflow_dispatch \
          -C "$snapshot" \
          -W "${snapshot}/_tests/integration/workflows/${action}-test.yml" \
          --container-architecture linux/amd64 \
          --artifact-server-path "$artifacts_dir" \
          --use-new-action-cache \
          --rm \
          -s GITHUB_TOKEN= \
          --env-file /dev/null \
          --secret-file /dev/null \
          --var-file /dev/null \
          --input-file /dev/null \
          --container-daemon-socket - \
          -P "ubuntu-latest=catthehacker/ubuntu:${ACT_IMAGE_TAG}" \
          >"$output_file" 2>&1; then

          log_success "Integration tests passed: $action"
          passed_tests+=("$action")
        else
          log_error "Integration tests failed: $action"
          failed_tests+=("$action")

          # Show output on failure
          echo "--- Integration test output for $action ---"
          cat "$output_file"
          echo "--- End integration test output ---"
        fi

        # Clean up artifacts directory
        rm -rf "$artifacts_dir"
      else
        log_warning "Skipping integration test for $action (act not available)"
        INTEGRATION_SKIPPED=$((INTEGRATION_SKIPPED + 1))
      fi
    else
      log_warning "No integration test workflow found for: $action"
      INTEGRATION_SKIPPED=$((INTEGRATION_SKIPPED + 1))
    fi
  done

  [[ -z $_integration_work ]] || rm -rf "$_integration_work"
  _integration_work=

  INTEGRATION_RUN=$((${#passed_tests[@]} + ${#failed_tests[@]}))

  # Report results
  log_info "Integration test results:"
  log_success "  Passed: ${#passed_tests[@]} actions"
  if [[ $INTEGRATION_SKIPPED -gt 0 ]]; then
    log_warning "  Skipped: ${INTEGRATION_SKIPPED} actions"
  fi
  if [[ ${#failed_tests[@]} -gt 0 ]]; then
    log_error "  Failed: ${#failed_tests[@]} actions (${failed_tests[*]})"
    return 1
  fi

  return 0
}

# Generate test coverage report
generate_coverage_report() {
  if [[ $COVERAGE_ENABLED != "true" ]]; then
    return 0
  fi

  log_info "Generating spec-presence report..."

  local coverage_dir="${TEST_ROOT}/coverage"
  mkdir -p "$coverage_dir"

  # This metric measures PRESENCE of a validation.spec.sh per action, not
  # executed line coverage. For real coverage, integrate kcov (out of scope).

  # Count tested vs total actions (count directories with action.yml files, excluding hidden/internal dirs and node_modules)
  local project_root
  project_root="$(cd "${TEST_ROOT}/.." && pwd)"
  local total_actions
  total_actions=$(find "$project_root" -mindepth 2 -maxdepth 2 -type f -name "action.yml" 2>/dev/null | wc -l | tr -d ' ')

  # Count actions that have unit tests (by checking if validation.spec.sh exists)
  local tested_actions
  tested_actions=$(find "${TEST_ROOT}/unit" -mindepth 2 -maxdepth 2 -type f -name "validation.spec.sh" 2>/dev/null | wc -l | tr -d ' ')

  # T-H3: renamed from spec_presence_percent to coverage_percent (workflow reads .coverage_percent)
  local coverage_percent
  if [[ $total_actions -gt 0 ]]; then
    coverage_percent=$(((tested_actions * 100) / total_actions))
  else
    coverage_percent=0
  fi

  cat >"${coverage_dir}/summary.json" <<EOF
{
  "total_actions": $total_actions,
  "tested_actions": $tested_actions,
  "coverage_percent": $coverage_percent,
  "generated_at": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
}
EOF

  log_success "Spec-presence report generated: ${coverage_percent}% ($tested_actions/$total_actions actions)"
}

# Generate test report
generate_test_report() {
  log_info "Generating test report in format: $REPORT_FORMAT"

  local report_dir="${REPORTS_DIR}"
  mkdir -p "$report_dir"

  case "$REPORT_FORMAT" in
  "json")
    generate_json_report
    ;;
  "junit")
    log_warning "JUnit report format not yet implemented, using JSON instead"
    generate_json_report
    ;;
  "sarif")
    generate_sarif_report
    ;;
  "console" | *)
    generate_console_report
    ;;
  esac
}

# Generate JSON test report
generate_json_report() {
  local report_file="${REPORTS_DIR}/test-results.json"

  cat >"$report_file" <<EOF
{
  "test_run": {
    "timestamp": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")",
    "type": "$TEST_TYPE",
    "action_filter": "$ACTION_FILTER",
    "parallel_jobs": $PARALLEL_JOBS,
    "coverage_enabled": $COVERAGE_ENABLED
  },
  "results": {
    "unit_tests": $(find "${REPORTS_DIR}/unit" -name "*.txt" 2>/dev/null | wc -l | tr -d ' '),
    "integration_tests": $INTEGRATION_RUN,
    "integration_skipped": $INTEGRATION_SKIPPED
  }
}
EOF

  log_success "JSON report generated: $report_file"
}

# Generate SARIF test report
generate_sarif_report() {
  # Check for jq availability
  if ! command -v jq >/dev/null 2>&1; then
    log_warning "jq not found, skipping SARIF report generation"
    return 0
  fi

  local report_file="${REPORTS_DIR}/test-results.sarif"
  local run_id
  run_id="github-actions-test-$(date +%s)"
  local timestamp
  timestamp="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

  # Initialize SARIF structure using jq to ensure proper escaping
  jq -n \
    --arg run_id "$run_id" \
    --arg timestamp "$timestamp" \
    --arg test_type "$TEST_TYPE" \
    '{
      "$schema": "https://json.schemastore.org/sarif-2.1.0.json",
      "version": "2.1.0",
      "runs": [
        {
          "automationDetails": {
            "id": $run_id
          },
          "tool": {
            "driver": {
              "name": "GitHub Actions Testing Framework",
              "version": "1.0.0",
              "informationUri": "https://github.com/ivuorinen/actions",
              "rules": []
            }
          },
          "results": [],
          "invocations": [
            {
              "executionSuccessful": true,
              "startTimeUtc": $timestamp,
              "arguments": ["--type", $test_type, "--format", "sarif"]
            }
          ]
        }
      ]
    }' >"$report_file"

  # T-M4: accumulate results/rules into temp files; single jq pass at end avoids O(n^2).
  local _sarif_dir _sarif_results_file _sarif_rules_file _sarif_need_unit_rule _sarif_need_int_rule
  # N-046: every temp file, the .tmp ones jq writes before each mv included, is in one directory,
  # removed on every return, a failed jq's too. mktemp returns on failure rather than leave it to
  # set -e, whose exit runs no RETURN trap. The trap resets itself as it runs, so it does not
  # fire again at the caller's return, where set -u would fail on this function's locals.
  _sarif_dir=$(mktemp -d) || return 1
  trap 'rm -rf "$_sarif_dir"; trap - RETURN' RETURN
  _sarif_results_file="${_sarif_dir}/results.json"
  _sarif_rules_file="${_sarif_dir}/rules.json"
  printf '[]' >"$_sarif_results_file"
  printf '[]' >"$_sarif_rules_file"
  _sarif_need_unit_rule=1
  _sarif_need_int_rule=1

  # Process unit test failures
  if [[ -d "${REPORTS_DIR}/unit" ]]; then
    for test_file in "${REPORTS_DIR}/unit"/*.txt; do
      if [[ -f "$test_file" ]]; then
        local action_name
        action_name=$(basename "$test_file" .txt)

        # Check if test failed by looking for actual failures in the summary line
        if grep -qE "[0-9]+ examples?, [1-9][0-9]* failures?" "$test_file" || grep -q "Fatal error occurred" "$test_file"; then
          local failure_message
          failure_message=$(grep -E "(Fatal error|failure|FAILED)" "$test_file" | head -1 || echo "Test failed")

          # T-M4: append to temp file; single jq pass at end
          if [ "$_sarif_need_unit_rule" -eq 1 ]; then
            if ! jq '. + [{"id":"test-failure","name":"TestFailure",
              "shortDescription":{"text":"Test execution failed"},
              "fullDescription":{"text":"A unit or integration test failed during execution"},
              "defaultConfiguration":{"level":"error"}}]' \
              "$_sarif_rules_file" >"${_sarif_rules_file}.tmp"; then
              log_error "Failed to update SARIF rules file for unit test failure"
              return 1
            fi
            mv "${_sarif_rules_file}.tmp" "$_sarif_rules_file"
            _sarif_need_unit_rule=0
          fi
          if ! jq --arg msg "$failure_message" --arg act "$action_name" \
            '. + [{"ruleId":"test-failure","level":"error","message":{"text":$msg},
              "locations":[{"physicalLocation":{"artifactLocation":{"uri":($act+"/action.yml")},
              "region":{"startLine":1,"startColumn":1}}}]}]' \
            "$_sarif_results_file" >"${_sarif_results_file}.tmp"; then
            log_error "Failed to append unit test failure to SARIF results"
            return 1
          fi
          mv "${_sarif_results_file}.tmp" "$_sarif_results_file"
        fi
      fi
    done
  fi

  # Process integration test failures similarly
  if [[ -d "${REPORTS_DIR}/integration" ]]; then
    for test_file in "${REPORTS_DIR}/integration"/*.txt; do
      if [[ -f "$test_file" ]]; then
        local action_name
        action_name=$(basename "$test_file" .txt)

        if grep -qE "FAILED|ERROR|error:" "$test_file"; then
          local failure_message
          failure_message=$(grep -E "(FAILED|ERROR|error:)" "$test_file" | head -1 || echo "Integration test failed")

          # T-M4: append to temp file; single jq pass at end
          if [ "$_sarif_need_int_rule" -eq 1 ]; then
            if ! jq '. + [{"id":"integration-failure","name":"IntegrationFailure",
              "shortDescription":{"text":"Integration test failed"},
              "fullDescription":{"text":"An integration test failed during workflow execution"},
              "defaultConfiguration":{"level":"warning"}}]' \
              "$_sarif_rules_file" >"${_sarif_rules_file}.tmp"; then
              log_error "Failed to update SARIF rules file for integration test failure"
              return 1
            fi
            mv "${_sarif_rules_file}.tmp" "$_sarif_rules_file"
            _sarif_need_int_rule=0
          fi
          if ! jq --arg msg "$failure_message" --arg act "$action_name" \
            '. + [{"ruleId":"integration-failure","level":"warning","message":{"text":$msg},
              "locations":[{"physicalLocation":{"artifactLocation":{"uri":($act+"/action.yml")},
              "region":{"startLine":1,"startColumn":1}}}]}]' \
            "$_sarif_results_file" >"${_sarif_results_file}.tmp"; then
            log_error "Failed to append integration test failure to SARIF results"
            return 1
          fi
          mv "${_sarif_results_file}.tmp" "$_sarif_results_file"
        fi
      fi
    done
  fi

  # T-M4: single jq pass merges accumulated results and rules into SARIF file
  local temp_file="${_sarif_dir}/report.sarif"
  if ! jq --slurpfile rules "$_sarif_rules_file" --slurpfile results "$_sarif_results_file" \
    '.runs[0].tool.driver.rules = $rules[0] | .runs[0].results = $results[0]' \
    "$report_file" >"$temp_file"; then
    log_error "Failed to merge results into SARIF report"
    return 1
  fi
  mv "$temp_file" "$report_file"

  log_success "SARIF report generated: $report_file"
}

# Generate console test report
generate_console_report() {
  echo ""
  echo "========================================"
  echo "  GitHub Actions Test Framework Report"
  echo "========================================"
  echo "Test Type: $TEST_TYPE"
  echo "Timestamp: $(date)"
  echo "Coverage Enabled: $COVERAGE_ENABLED"
  echo ""

  if [[ -d "${REPORTS_DIR}/unit" ]]; then
    local unit_tests
    unit_tests=$(find "${REPORTS_DIR}/unit" -name "*.txt" 2>/dev/null | wc -l | tr -d ' ')
    printf "%-25s %4s\n" "Unit Tests Run:" "$unit_tests"
  fi

  if [[ $INTEGRATION_ATTEMPTED == "true" ]]; then
    printf "%-25s %4s\n" "Integration Tests Run:" "$INTEGRATION_RUN"
    printf "%-25s %4s\n" "Integration Skipped:" "$INTEGRATION_SKIPPED"
  fi

  if [[ -f "${TEST_ROOT}/coverage/summary.json" ]]; then
    local spec_presence
    spec_presence=$(jq -r '.coverage_percent' "${TEST_ROOT}/coverage/summary.json" 2>/dev/null || echo "N/A")
    if [[ "$spec_presence" =~ ^[0-9]+$ ]]; then
      printf "%-25s %4s%%\n" "Action Spec Presence:" "$spec_presence"
    else
      printf "%-25s %s\n" "Action Spec Presence:" "$spec_presence"
    fi
  fi

  echo "========================================"
}

# Main test execution function
main() {
  log_info "Starting GitHub Actions Testing Framework"

  # Parse arguments
  parse_args "$@"

  # Initialize framework
  init_testing_framework

  # Check dependencies
  check_dependencies

  # Discover actions to test
  local actions=()
  while IFS= read -r action; do
    actions+=("$action")
  done < <(discover_actions)

  if [[ ${#actions[@]} -eq 0 ]]; then
    log_error "No actions found to test"
    exit 1
  fi

  # A TEST_REPORTS_DIR override must never point the cleanup below at the test
  # sources, directly or through a symlink.
  local target resolved source_dir
  for target in unit integration; do
    # Only a directory, or a link to one, can lead to the sources; rm -rf just removes a file.
    [[ -d "${REPORTS_DIR}/${target}" ]] || continue
    if ! resolved="$(cd "${REPORTS_DIR}/${target}" 2>/dev/null && pwd -P)"; then
      log_error "Cannot resolve reports directory ${REPORTS_DIR}/${target}; refusing to clean it"
      exit 1
    fi
    for source_dir in "${TEST_ROOT}/unit" "${TEST_ROOT}/integration"; do
      source_dir="$(cd "$source_dir" && pwd -P)"
      # Overlap either way: the target holds the sources, or sits inside them.
      if [[ "${source_dir}/" == "${resolved}/"* || "${resolved}/" == "${source_dir}/"* ]]; then
        log_error "Reports directory ${REPORTS_DIR}/${target} overlaps the test sources in ${source_dir}; refusing to clean it"
        exit 1
      fi
    done
  done

  # Drop reports left by earlier runs so the summary only counts this run
  rm -rf "${REPORTS_DIR}/unit" "${REPORTS_DIR}/integration"

  # Run tests based on type
  local test_failed=false

  case "$TEST_TYPE" in
  "unit")
    if ! run_unit_tests "${actions[@]}"; then
      test_failed=true
    fi
    ;;
  "integration")
    if ! run_integration_tests "${actions[@]}"; then
      test_failed=true
    fi
    ;;
  "e2e")
    log_warning "E2E tests not yet implemented"
    ;;
  "all")
    if ! run_unit_tests "${actions[@]}"; then
      test_failed=true
    fi
    if ! run_integration_tests "${actions[@]}"; then
      test_failed=true
    fi
    ;;
  *)
    log_error "Unknown test type: $TEST_TYPE"
    exit 1
    ;;
  esac

  # Generate coverage report
  generate_coverage_report

  # Generate test report
  generate_test_report

  # Final status
  if [[ $test_failed == "true" ]]; then
    log_error "Some tests failed"
    exit 1
  else
    log_success "All tests passed!"
    exit 0
  fi
}

# Run main function if script is executed directly
if [[ ${BASH_SOURCE[0]} == "${0}" ]]; then
  main "$@"
fi
