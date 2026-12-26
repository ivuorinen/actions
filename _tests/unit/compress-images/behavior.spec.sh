#!/usr/bin/env shellspec
# Behavior tests for compress-images/action.yml: the Compress Images step installs sharp from
# the action's own lock and runs compress_images.mjs, whose own spec tests the compression.

Describe "compress-images action"
ACTION_DIR="${PROJECT_ROOT}/compress-images"

before() {
  shellspec_setup_test_env "compress-images-behavior-$$"
  harness_reset
  export INPUT_WORKING_DIRECTORY="." INPUT_IMAGE_QUALITY="85" INPUT_PNG_QUALITY="95"
  export INPUT_IGNORE_PATHS="node_modules/**,dist/**,build/**"
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "compress-images-behavior-$$"
  harness_reset
}
AfterEach 'after'

no_tools_left() {
  [ -z "$(find "$RUNNER_TEMP" -maxdepth 1 -name 'compress-images-tools.*' -print)" ]
}

Describe "Compress Images"
# The step runs the compressor by path, from the prefix npm ci filled. sharp's platform
# binaries are optional dependencies, so the install includes them whatever the caller's npm
# config omits. mock_command matches a space-joined argv; expect_argv checks each argument
# stands alone.
It "installs sharp and its optional binaries from the action's lock without scripts into a new prefix, runs the compressor, and removes the prefix"
mkdir -p "${RUNNER_TEMP}/compress-images-tools.fixed"
mock_command mktemp "-d ${RUNNER_TEMP}/compress-images-tools.XXXXXX" "${RUNNER_TEMP}/compress-images-tools.fixed"
mock_command npm "ci --prefix ${RUNNER_TEMP}/compress-images-tools.fixed --include=optional --ignore-scripts --no-audit --no-fund" ""
mock_command node "${ACTION_DIR}/compress_images.mjs" "1 compressed, 0 unchanged, 0 unreadable"
When call run_step "${ACTION_DIR}" "compress"
The status should be success
The stdout should include "1 compressed, 0 unchanged, 0 unreadable"
Assert expect_argv npm ci --prefix "${RUNNER_TEMP}/compress-images-tools.fixed" --include=optional --ignore-scripts --no-audit --no-fund
Assert no_tools_left
End

It "fails when the locked install fails, without running the compressor"
mock_command npm "ci *" "" 1
mock_command node "*" "compressor ran"
When call run_step "${ACTION_DIR}" "compress"
The status should be failure
The stdout should not include "compressor ran"
Assert no_tools_left
End

# The validator takes an empty value as unset, so each means its default here too.
It "gives the compressor the default for each empty input"
When call yq -r '.runs.steps[] | select(.id == "compress") | .env | (.WORKING_DIRECTORY, .IMAGE_QUALITY, .PNG_QUALITY, .IGNORE_PATHS)' "${ACTION_DIR}/action.yml"
The line 1 of output should equal "\${{ inputs.working-directory || '.' }}"
The line 2 of output should equal "\${{ inputs.image-quality || '85' }}"
The line 3 of output should equal "\${{ inputs.png-quality || '95' }}"
The line 4 of output should equal "\${{ inputs.ignore-paths || 'node_modules/**,dist/**,build/**' }}"
End
End

Describe "Verify Working Directory"
# site leads outside the workspace, and a CDPATH names a directory that holds a site of its own,
# inside the workspace, which cd would look in first.
It "checks the working-directory in the workspace, not one a CDPATH names"
mkdir -p decoy/site "${SHELLSPEC_TEST_TEMP_DIR}/outside"
ln -s "${SHELLSPEC_TEST_TEMP_DIR}/outside" site
export INPUT_WORKING_DIRECTORY=site CDPATH="${SHELLSPEC_TEST_WORKSPACE}/decoy"
When call run_step "${ACTION_DIR}" "verify-working-directory"
The status should be failure
The stdout should include "Invalid working-directory: 'site'. Resolved path is outside the workspace"
End

It "takes a working-directory inside the workspace with a CDPATH set"
mkdir -p site
export INPUT_WORKING_DIRECTORY=site CDPATH=.
When call run_step "${ACTION_DIR}" "verify-working-directory"
The status should be success
The stdout should equal ""
End
End

Describe "action.yml"
# calibreapp/image-actions ran a container started from a floating node:lts-alpine image
# with the job token, and ignored the working-directory it was given.
It "compresses with its own step, not calibreapp/image-actions"
The contents of file "${ACTION_DIR}/action.yml" should not include "calibreapp"
End

It "sets up the pinned Node.js for the compressor"
When call yq -r '.runs.steps[] | select(.name == "Setup Node.js") | [.with["node-version"], .env.NODE_VERSION] | join(" ")' "${ACTION_DIR}/action.yml"
The output should equal "\${{ env.NODE_VERSION }} $(pinned_version compress-images NODE_VERSION)"
End

It "reads its outputs from the Compress Images step"
When call yq -r '.outputs | [.images_compressed.value, .compression_report.value] | join(" ")' "${ACTION_DIR}/action.yml"
The output should equal "\${{ steps.compress.outputs.images_compressed || 'false' }} \${{ steps.compress.outputs.compression_report }}"
End

# The runner applies a problem matcher to every later line that is not a workflow command, and
# setup-node adds three; a line naming an image could match one.
It "removes setup-node's problem matchers in the step right after setting up Node.js"
matchers_step() {
  yq -r '.runs.steps[].name' "${ACTION_DIR}/action.yml" | grep -x -A1 'Setup Node.js' | tail -n 1
  sh -c "$(step_value "$ACTION_DIR" "Remove setup-node's Problem Matchers" run)"
}
When call matchers_step
The output should equal "$(printf '%s\n' "Remove setup-node's Problem Matchers" '::remove-matcher owner=tsc::' \
  '::remove-matcher owner=eslint-stylish::' '::remove-matcher owner=eslint-compact::')"
End

It "opens a pull request only when an image got smaller, with the report as its body"
When call yq -r '.runs.steps[] | select(.name == "Create New Pull Request If Needed") | [.if, .env.REPORT] | join(" ")' "${ACTION_DIR}/action.yml"
The output should equal "steps.compress.outputs.images_compressed == 'true' \${{ steps.compress.outputs.compression_report }}"
End

# The username and email inputs name who commits the compressed images.
It "commits as the username and email the caller gives"
identities() {
  yq -r '.runs.steps[] | select(.name == "Create New Pull Request If Needed") | .env |
    (.GIT_AUTHOR_NAME, .GIT_AUTHOR_EMAIL, .GIT_COMMITTER_NAME, .GIT_COMMITTER_EMAIL)' "${ACTION_DIR}/action.yml"
}
When call identities
The line 1 of output should equal "\${{ inputs.username || 'github-actions' }}"
The line 2 of output should equal "\${{ inputs.email || 'github-actions@github.com' }}"
The line 3 of output should equal "\${{ inputs.username || 'github-actions' }}"
The line 4 of output should equal "\${{ inputs.email || 'github-actions@github.com' }}"
End

# The checkout keeps no token; the step answers git's credential request from its own environment.
It "pushes with the credential helper the lint actions' push steps use, never git config"
step_helpers() {
  yq -r '.runs.steps[] | select(.name == "Create New Pull Request If Needed") | .env |
    (.GIT_CONFIG_KEY_0, .GIT_CONFIG_VALUE_0, .GIT_CONFIG_KEY_1, .GIT_CONFIG_VALUE_1)' "${ACTION_DIR}/action.yml"
}
push_helpers() {
  yq -r '.runs.steps[] | select((.uses // "") | test("^stefanzweifel/git-auto-commit-action@")) | .env |
    (.GIT_CONFIG_KEY_0, .GIT_CONFIG_VALUE_0, .GIT_CONFIG_KEY_1, .GIT_CONFIG_VALUE_1)' "${PROJECT_ROOT}/ansible-lint-fix/action.yml"
}
When call step_helpers
The output should equal "$(push_helpers)"
End

# git add warns of each file whose line endings it will change, which the step would print as a
# warning, and under a caller's core.safecrlf=true refuses the file and fails the step.
It "turns core.safecrlf off in the step that commits, over the caller's own setting"
safecrlf() {
  yq -r '.runs.steps[] | select(.name == "Create New Pull Request If Needed") | .env |
    (.GIT_CONFIG_COUNT, .GIT_CONFIG_KEY_2, .GIT_CONFIG_VALUE_2)' "${ACTION_DIR}/action.yml"
}
When call safecrlf
The output should equal "$(printf '%s\n' 3 core.safecrlf false)"
End

Describe "running it"
# Stand-ins for git and gh record each call to CALLS, one per line, git's -c options included.
# git says main is checked out unless STUB_SYMBOLIC names another exit status, reports staged
# changes unless STUB_STAGED names another, writes STUB_<SUBCOMMAND>_STDERR to stderr and then
# STUB_<SUBCOMMAND>_STDOUT to stdout, and fails with STUB_<SUBCOMMAND>_EXIT; the switch back to
# main takes STUB_BACK_STDERR and STUB_BACK_EXIT instead. gh copies its --body-file to BODY.
before_run() {
  stubs="${SHELLSPEC_TEST_TEMP_DIR}/stubs"
  mkdir -p "$stubs"
  printf '%s\n' '#!/bin/sh' 'printf "%s\n" "$*" >>"$CALLS"' 'while [ "$1" = -c ]; do shift 2; done' \
    'if [ "$1" = switch ] && [ "$3" != -c ]; then' \
    '  [ -z "${STUB_BACK_STDERR:-}" ] || printf "%s\n" "$STUB_BACK_STDERR" >&2' \
    '  exit "${STUB_BACK_EXIT:-0}"' \
    'fi' \
    'sub=$(printf "%s" "$1" | tr "a-z-" "A-Z_")' \
    'eval "stderr=\${STUB_${sub}_STDERR:-}; stdout=\${STUB_${sub}_STDOUT:-}; status=\${STUB_${sub}_EXIT:-0}"' \
    '[ -z "$stderr" ] || printf "%s\n" "$stderr" >&2' \
    '[ -z "$stdout" ] || printf "%s\n" "$stdout"' \
    'case "$1" in' \
    '  symbolic-ref) [ "${STUB_SYMBOLIC:-0}" = 0 ] || exit "$STUB_SYMBOLIC"; echo main ;;' \
    '  diff) exit "${STUB_STAGED:-1}" ;;' \
    'esac' 'exit "$status"' >"$stubs/git"
  printf '%s\n' '#!/bin/sh' 'printf "%s\n" "$*" >>"$CALLS"' \
    'while [ $# -gt 0 ]; do [ "$1" != --body-file ] || cp "$2" "$BODY"; shift; done' \
    '[ "${STUB_GH_EXIT:-0}" = 0 ] || exit "$STUB_GH_EXIT"' \
    'echo "https://github.com/acme/widget/pull/1"' >"$stubs/gh"
  chmod +x "$stubs/git" "$stubs/gh"
  export CALLS="${SHELLSPEC_TEST_TEMP_DIR}/calls" BODY="${SHELLSPEC_TEST_TEMP_DIR}/body"
  export SERVER="https://github.com" REPORT="$(printf '## Compressed\n- `a.png`: 2 KB -> 1 KB')"
  : >"$CALLS"
}
BeforeEach 'before_run'

run_pr_step() {
  PATH="${stubs}:${PATH}" GITHUB_SERVER_URL="$SERVER" GITHUB_REPOSITORY="acme/widget" GITHUB_RUN_ID="4242" \
    sh -c "$(step_value "$ACTION_DIR" 'Create New Pull Request If Needed' run)"
}

# The option every git call starts with: the workspace as safe.
G='-c safe\.directory=[^ ]+ '
BRANCH='compress-images/[0-9]{14}-4242'

# called ERE: true when a recorded call matches ERE whole; not_called ERE: when none does.
called() {
  grep -Eqx -e "$1" "$CALLS"
}
not_called() {
  ! called "$1"
}

# back_on_main: true when the last git call switched the checkout back to main, as the step does
# on every exit after making its branch.
back_on_main() {
  grep -v '^pr create ' "$CALLS" | tail -n 1 | grep -Eqx -e "${G}switch -q main"
}

It "commits the images to a new branch, pushes it and opens a pull request against the checked-out branch"
When call run_pr_step
The status should be success
The output should equal "https://github.com/acme/widget/pull/1"
Assert called "${G}symbolic-ref --quiet --short HEAD"
Assert called "${G}switch -q -c ${BRANCH}"
Assert called "${G}add -A"
Assert called "${G}commit -q -m chore: compress images"
Assert called "${G}push -q origin HEAD:refs/heads/${BRANCH}"
Assert called "pr create --repo github.com/acme/widget --base main --head ${BRANCH} --title chore: compress images --body-file .*"
The contents of file "$BODY" should equal "$REPORT"
Assert back_on_main
End

It "names the GitHub Enterprise Server host to gh"
export SERVER="https://ghe.example.com"
When call run_pr_step
The status should be success
The output should be present
Assert called "pr create --repo ghe\.example\.com/acme/widget --base main .*"
End

It "fails on a checkout of a commit, which names no branch to open the pull request against"
export STUB_SYMBOLIC=1
When call run_pr_step
The status should be failure
The output should include "::error::The checkout is on a commit, not a branch"
Assert test "$(wc -l <"$CALLS" | tr -d ' ')" = "1"
End

# git exits 128 for a repository it refuses, as one it does not count as safe.
It "tells a repository git cannot read from a checkout of a commit"
export STUB_SYMBOLIC=128 STUB_SYMBOLIC_REF_STDERR="fatal: detected dubious ownership in repository"
When call run_pr_step
The status should be failure
The output should equal "::error::git symbolic-ref failed: fatal: detected dubious ownership in repository "
End

# A pull request opened is no excuse to leave later steps on the compression branch.
It "fails when it cannot switch back to the workflow's branch, after opening the pull request"
export STUB_BACK_EXIT=1 STUB_BACK_STDERR="fatal: Unable to create index.lock"
When call run_pr_step
The status should be failure
The line 1 of output should equal "https://github.com/acme/widget/pull/1"
The line 2 of output should equal "::error::git switch back failed: fatal: Unable to create index.lock "
End

# gh's own exit status, 4 here, is the step's when the switch back fails after it.
It "keeps an earlier failure's status when the switch back fails too"
export STUB_GH_EXIT=4 STUB_BACK_EXIT=1 STUB_BACK_STDERR="fatal: locked"
When call run_pr_step
The status should equal 4
The output should equal "::error::git switch back failed: fatal: locked "
End

# The exit trap is set before the temporary files are made, so the first goes too when the
# second cannot be made. The stand-in mktemp writes each file it makes to MADE.
It "removes the file for git's messages when the one for the body cannot be made"
export MADE="${SHELLSPEC_TEST_TEMP_DIR}/made"
printf '%s\n' '#!/bin/sh' 'case "$1" in *body*) exit 1 ;; esac' \
  "made=\$($(command -v mktemp) \"\$@\") || exit" 'printf "%s\n" "$made" >>"$MADE"' 'printf "%s\n" "$made"' >"$stubs/mktemp"
chmod +x "$stubs/mktemp"
When call run_pr_step
The status should be failure
The contents of file "$MADE" should include "/compress-images-git."
Assert test ! -e "$(cat "$MADE")"
End

# A post-checkout hook runs after git moves HEAD, and its status is the switch's own, so a
# switch that fails can leave the checkout on the new branch.
It "switches back to the workflow's branch when the switch to the new branch fails"
export STUB_SWITCH_EXIT=1 STUB_SWITCH_STDERR="error: post-checkout hook failed"
When call run_pr_step
The status should be failure
The output should equal "::error::git switch failed: error: post-checkout hook failed "
Assert not_called "${G}add .*"
Assert back_on_main
End

It "stops with git's own error when it cannot stage the images"
export STUB_ADD_EXIT=1 STUB_ADD_STDERR="fatal: pathspec failed"
When call run_pr_step
The status should be failure
The output should equal "::error::git add failed: fatal: pathspec failed "
Assert not_called "${G}commit .*"
Assert back_on_main
End

It "stops when git cannot tell whether anything is staged"
export STUB_STAGED=2 STUB_DIFF_STDERR="fatal: bad index"
When call run_pr_step
The status should be failure
The output should equal "::error::git diff failed: fatal: bad index "
Assert not_called "${G}commit .*"
End

# The server's own messages come with a push even with -q, and a successful one needs none.
It "prints nothing of a push that worked, and the push's error when it fails"
export STUB_PUSH_STDERR="remote: Create a pull request for the branch on GitHub"
When call run_pr_step
The status should be success
The output should equal "https://github.com/acme/widget/pull/1"
End

It "fails with the push's error when the push fails, opening no pull request"
export STUB_PUSH_EXIT=1 STUB_PUSH_STDERR="fatal: unable to access the remote"
When call run_pr_step
The status should be failure
The output should equal "::error::git push failed: fatal: unable to access the remote "
Assert not_called "pr create .*"
End

# git hands a pre-push hook the push's stdout, so a hook that prints a tracked file's name, one
# that holds a workflow command here, writes it there.
It "keeps what a pre-push hook prints out of the log when the push works"
export STUB_PUSH_STDOUT="##[warning]forged.png"
When call run_pr_step
The status should be success
The output should equal "https://github.com/acme/widget/pull/1"
End

It "prints what a pre-push hook printed only inside the push's one error when the push fails"
export STUB_PUSH_EXIT=1 STUB_PUSH_STDERR="error: failed to push some refs" STUB_PUSH_STDOUT="##[warning]forged.png"
When call run_pr_step
The status should be failure
The output should equal "::error::git push failed: error: failed to push some refs ##[warning]forged.png "
End

# A pull request body holds 65536 characters at most; the cut keeps a surrogate pair whole.
It "cuts a report longer than a pull request body allows, with a note, splitting no surrogate pair"
REPORT="$(head -c 65400 /dev/zero | tr '\0' 'a')$(printf '\360\237\226\274%.0s' $(seq 1 200))"
export REPORT
When call run_pr_step
The status should be success
The output should be present
Assert node -e 'const t = require("fs").readFileSync(process.argv[1], "utf8");
  process.exit(t.length <= 65536 && t.endsWith("the Compress Images step log lists every image.") && !t.includes("�") ? 0 : 1)' "$BODY"
End

It "stops without a commit, a push or a pull request when nothing is staged"
export STUB_STAGED=0
When call run_pr_step
The status should be success
The output should equal "No compressed image is left to commit"
Assert not_called "${G}commit .*"
Assert not_called "${G}push .*"
Assert not_called "pr create .*"
Assert back_on_main
End

# git names a file as it is in its warnings, and a name can hold a workflow command.
It "prints git's warnings as one escaped line, where a file name starts no workflow command"
export STUB_ADD_STDERR="$(printf 'warning: in the working copy of %s\n::warning::forged ##[warning]x 100%%.png%s' "'a" "'")"
When call run_pr_step
The status should be success
The line 1 of output should equal "::warning::git add: warning: in the working copy of 'a ::warning::forged ##[warning]x 100%25.png' "
The output should satisfy no_workflow_command '^::warning::git add: '
End
End
End

Describe "lock"
It "pins sharp exactly"
When call jq -r '.dependencies.sharp' "${ACTION_DIR}/package.json"
The output should match pattern "[0-9]*.[0-9]*.[0-9]*"
The output should not include "^"
The output should not include "~"
End

It "is complete, with integrity hashes and no install scripts"
When call package_lock_problems "${ACTION_DIR}"
The status should be success
The output should equal ""
End
End
End
