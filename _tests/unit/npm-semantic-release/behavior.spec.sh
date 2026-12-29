#!/usr/bin/env shellspec
# Behavior-level tests for npm-semantic-release's shell steps: which package manager installs
# the repository's dependencies, whether a .nvmrc pins the Node version, how semantic-release and
# the plugins extra-plugins names install, and how the release step runs semantic_release.mjs,
# which semantic-release-script.spec.sh tests.
#
# The detection steps read the filesystem, so the workspace is the fixture; the install and
# release steps run against mocks. $PWD is the test workspace.

Describe "npm-semantic-release (behavior)"
ACTION_DIR="${PROJECT_ROOT}/npm-semantic-release"
TOOLS_DIR_NAME="npm-semantic-release-tools.fixed"

before() {
  shellspec_setup_test_env "npm-semantic-release-behavior-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "npm-semantic-release-behavior-$$"
  harness_reset
}
AfterEach 'after'

no_tools_left() {
  [ -z "$(find "$RUNNER_TEMP" -maxdepth 1 -name 'npm-semantic-release-tools.*' -print)" ]
}

# A fixed prefix for the install step's mktemp, and its npm ci there.
mock_locked_install() {
  mkdir -p "${RUNNER_TEMP}/${TOOLS_DIR_NAME}"
  mock_command mktemp "-d ${RUNNER_TEMP}/npm-semantic-release-tools.XXXXXX" "${RUNNER_TEMP}/${TOOLS_DIR_NAME}"
  mock_command npm "ci --prefix ${RUNNER_TEMP}/${TOOLS_DIR_NAME} --ignore-scripts --no-audit --no-fund" "" "${1:-0}"
}

Describe "Install semantic-release"
# mock_command matches a space-joined argv; expect_argv checks each argument stands alone. npm
# is a stub that exits 127 for any call no mock matches, so a plugin install nothing expected
# fails the example.
It "installs the action's lock without scripts into a new prefix, beside the release script, installs no plugin when none is named, and names the prefix"
mock_locked_install
When call run_step "${ACTION_DIR}" "install-semantic-release"
The status should be success
Assert expect_argv npm ci --prefix "${RUNNER_TEMP}/${TOOLS_DIR_NAME}" --ignore-scripts --no-audit --no-fund
Assert expect_output tools "${RUNNER_TEMP}/${TOOLS_DIR_NAME}"
The contents of file "${RUNNER_TEMP}/${TOOLS_DIR_NAME}/package-lock.json" should equal "$(cat "${ACTION_DIR}/package-lock.json")"
The contents of file "${RUNNER_TEMP}/${TOOLS_DIR_NAME}/package.json" should equal "$(cat "${ACTION_DIR}/package.json")"
The contents of file "${RUNNER_TEMP}/${TOOLS_DIR_NAME}/semantic_release.mjs" should equal "$(cat "${ACTION_DIR}/semantic_release.mjs")"
End

# The validator splits the list at spaces, tabs, carriage returns and line feeds. A spec can
# hold *, which here must not match the file foo@x.
It "installs each plugin extra-plugins names after the lock, unlocked and without scripts, split where the validator splits"
mock_locked_install
mock_command npm "install --prefix ${RUNNER_TEMP}/${TOOLS_DIR_NAME} --no-save --ignore-scripts --no-audit --no-fund -- *" ""
: >"foo@x"
export INPUT_EXTRA_PLUGINS=$'@semantic-release/exec@^7.1.0\t semantic-release-slack-bot\r\nfoo@*\n'
When call run_step "${ACTION_DIR}" "install-semantic-release"
The status should be success
Assert expect_argv npm install --prefix "${RUNNER_TEMP}/${TOOLS_DIR_NAME}" --no-save --ignore-scripts --no-audit --no-fund -- @semantic-release/exec@^7.1.0 semantic-release-slack-bot "foo@*"
Assert expect_output tools "${RUNNER_TEMP}/${TOOLS_DIR_NAME}"
End

# The validator takes a value of only the white space it trims, a vertical tab and a form feed
# among it, for no plugins.
It "installs no plugin for a value of only the white space the validator trims"
mock_locked_install
export INPUT_EXTRA_PLUGINS=$' \t\r\n\v\f '
When call run_step "${ACTION_DIR}" "install-semantic-release"
The status should be success
Assert expect_output tools "${RUNNER_TEMP}/${TOOLS_DIR_NAME}"
End

It "fails when the locked install fails, without installing a plugin or naming a prefix, and removes the prefix"
mock_locked_install 1
mock_command npm "install *" "plugins installed"
export INPUT_EXTRA_PLUGINS="semantic-release-slack-bot"
When call run_step "${ACTION_DIR}" "install-semantic-release"
The status should be failure
The stdout should not include "plugins installed"
The contents of file "$GITHUB_OUTPUT" should not include "tools="
Assert no_tools_left
End

It "fails when a plugin install fails, without naming a prefix, and removes the prefix"
mock_locked_install
mock_command npm "install --prefix ${RUNNER_TEMP}/${TOOLS_DIR_NAME} --no-save --ignore-scripts --no-audit --no-fund -- *" "" 1
export INPUT_EXTRA_PLUGINS="semantic-release-slack-bot"
When call run_step "${ACTION_DIR}" "install-semantic-release"
The status should be failure
The contents of file "$GITHUB_OUTPUT" should not include "tools="
Assert no_tools_left
End

It "holds neither the GitHub nor the npm token"
When call yq -r '.runs.steps[] | select(.id == "install-semantic-release") | .env | keys | join(" ")' "${ACTION_DIR}/action.yml"
The output should equal "ACTION_PATH EXTRA_PLUGINS"
End
End

Describe "Run Semantic Release"
before_release() {
  mkdir -p "${RUNNER_TEMP}/${TOOLS_DIR_NAME}"
  export HARNESS_STEP_OUTPUTS="{\"install-semantic-release\":{\"outputs\":{\"tools\":\"${RUNNER_TEMP}/${TOOLS_DIR_NAME}\"}}}"
}
BeforeEach 'before_release'

# semantic-release-script.spec.sh runs the script itself, which sets the outputs.
It "runs semantic_release.mjs from the prefix, and removes the prefix"
mock_command node "${RUNNER_TEMP}/${TOOLS_DIR_NAME}/semantic_release.mjs" "released"
When call run_step "${ACTION_DIR}" "semantic-release"
The status should be success
The stdout should include "released"
Assert no_tools_left
End

It "fails when the release fails, and removes the prefix"
mock_command node "${RUNNER_TEMP}/${TOOLS_DIR_NAME}/semantic_release.mjs" "" 1
When call run_step "${ACTION_DIR}" "semantic-release"
The status should be failure
Assert no_tools_left
End

# semantic-release loads a plugin that a local file named in extends lists from that file's
# directory and the checkout, with require's resolution, which also reads NODE_PATH. The step's
# script runs as the action writes it, with this spec's PATH rather than the harness's, which
# holds no node, so the real node runs a stand-in script that prints the NODE_PATH it was given.
node_path_seen() {
  printf 'console.log(process.env.NODE_PATH);\n' >"${RUNNER_TEMP}/${TOOLS_DIR_NAME}/semantic_release.mjs"
  TOOLS="${RUNNER_TEMP}/${TOOLS_DIR_NAME}" \
    sh -c "$(yq -r '.runs.steps[] | select(.id == "semantic-release") | .run' "${ACTION_DIR}/action.yml")"
}

It "puts the prefix's packages on NODE_PATH, for the plugins a configuration's extends lists"
unset NODE_PATH
export RUNNER_OS=Linux
When call node_path_seen
The status should be success
The output should equal "${RUNNER_TEMP}/${TOOLS_DIR_NAME}/node_modules"
Assert no_tools_left
End

It "keeps a NODE_PATH the job sets, ahead of the prefix's packages"
export NODE_PATH=/opt/modules RUNNER_OS=Linux
When call node_path_seen
The status should be success
The output should equal "/opt/modules:${RUNNER_TEMP}/${TOOLS_DIR_NAME}/node_modules"
End

It "separates the NODE_PATH entries with ; on Windows, where Node.js splits it on ;"
export NODE_PATH='C:\modules' RUNNER_OS=Windows
When call node_path_seen
The status should be success
The output should equal "C:\\modules;${RUNNER_TEMP}/${TOOLS_DIR_NAME}/node_modules"
End

It "gives the script both tokens and the prefix the install step named"
When call yq -r '.runs.steps[] | select(.id == "semantic-release") | .env | (.GITHUB_TOKEN, .NPM_TOKEN, .TOOLS)' "${ACTION_DIR}/action.yml"
The line 1 of output should equal "\${{ inputs.github-token || inputs.github_token || github.token }}"
The line 2 of output should equal "\${{ inputs.npm-token || inputs.npm_token }}"
The line 3 of output should equal "\${{ steps.install-semantic-release.outputs.tools }}"
End

It "runs no third-party action to release"
When call yq -r '.runs.steps[] | select(has("uses")) | .uses' "${ACTION_DIR}/action.yml"
The output should not include "semantic-release"
End

It "reads its outputs from this step"
When call yq -r '.outputs | (.["new-release-published"].value, .["new-release-version"].value)' "${ACTION_DIR}/action.yml"
The line 1 of output should equal "\${{ steps.semantic-release.outputs.new_release_published }}"
The line 2 of output should equal "\${{ steps.semantic-release.outputs.new_release_version }}"
End
End

Describe "package-manager detection"
# Lockfile -> package manager. The order in the action is bun, pnpm, yarn,
# else npm, so the parameters below also pin the precedence between them:
# a repo carrying two lockfiles must resolve to the earlier branch, not to
# whichever `[ -f ]` happens to run last.
Parameters
# lockfiles to create              expected manager   what it pins
"bun.lockb" "bun" "bun branch (binary lockfile)"
"bun.lock" "bun" "bun branch (text lockfile, Bun 1.2+)"
"bun.lock pnpm-lock.yaml" "bun" "bun text lockfile outranks pnpm"
"pnpm-lock.yaml" "pnpm" "pnpm branch"
"yarn.lock" "yarn" "yarn branch"
"" "npm" "default when no lockfile"
"bun.lockb pnpm-lock.yaml" "bun" "bun outranks pnpm"
"pnpm-lock.yaml yarn.lock" "pnpm" "pnpm outranks yarn"
"bun.lockb yarn.lock" "bun" "bun outranks yarn"
End

It "resolves to $2 — $3"
for _f in $1; do : >"$_f"; done

When call run_step "${ACTION_DIR}" "detect-pm"
The status should be success
The stdout should include "Detected package manager: $2"
Assert expect_output package-manager "$2"
End
End

Describe ".nvmrc detection"
It "reports has-nvmrc=true when .nvmrc is present"
printf '20.11.0\n' >.nvmrc

When call run_step "${ACTION_DIR}" "detect-nvmrc"
The status should be success
Assert expect_output has-nvmrc true
End

It "reports has-nvmrc=false when .nvmrc is absent"
When call run_step "${ACTION_DIR}" "detect-nvmrc"
The status should be success
Assert expect_output has-nvmrc false
End

# With no .nvmrc, the node-version input applies, and the pin when the input is empty.
It "sets up the input's Node.js, or else the pinned one, when .nvmrc is absent"
When call step_value "${ACTION_DIR}" "Setup Node.js (fallback)" with.node-version
The output should equal '${{ inputs.node-version || env.DEFAULT_NODE_VERSION }}'
End

It "pins the fallback Node.js exactly, in a form Renovate updates"
When call step_value "${ACTION_DIR}" "Setup Node.js (fallback)" env.DEFAULT_NODE_VERSION
The output should match pattern "*.*.*"
The contents of file "${ACTION_DIR}/action.yml" should include "# renovate: datasource=node-version depName=node"
End
End

Describe "package.json guard"
It "fails with a structured error when package.json is missing"
When call run_step "${ACTION_DIR}" "verify-package-json"
The status should be failure
The stdout should include "::error::package.json not found"
End

It "succeeds when package.json is present"
printf '{"name":"pkg","version":"1.0.0"}\n' >package.json

When call run_step "${ACTION_DIR}" "verify-package-json"
The status should be success
End
End

# Mirrored in npm-publish/behavior.spec.sh: both release actions must hold to
# this, and the fixtures differ because only that one publishes.
Describe "dependency install"
ACTION_FILE="${ACTION_DIR}/action.yml"

It "neither restores dependencies from a cache nor skips the install"
When call grep -nE 'actions/cache|cache-hit|path:[[:space:]]*node_modules' "$ACTION_FILE"
The status should be failure
End

# dependency-cache/caches.spec.sh checks that no setup-node step keeps a cache; Bun comes from its
# release zip, which nothing caches.

Describe "lockfile-strict install"
Parameters
# files to create   command   arguments that must reach it   yarn --version
"package-lock.json" "npm" "ci" "-"
"pnpm-lock.yaml" "pnpm" "install --frozen-lockfile" "-"
"yarn.lock" "yarn" "install --frozen-lockfile" "1.22.22"
"yarn.lock" "yarn" "install --immutable" "4.18.1"
"bun.lockb" "bun" "install --frozen-lockfile" "-"
End

# The running Yarn picks the flag; a Yarn 4 project needs no .yarnrc.yml.
It "runs $2 $3 for $1 (yarn --version: $4)"
# The harness ignores working-directory, so validate.py is looked up in the
# workspace. validation.spec.sh covers the real validator.
: >validate.py
printf '{"name":"pkg","version":"1.0.0"}\n' >package.json
for _f in $1; do : >"$_f"; done

mock_command corepack "*" ""
[ "$4" = "-" ] || mock_command yarn "--version" "$4"
mock_command "$2" "$3" "ran: $2 $3"
# python3 runs the empty validate.py and, for Bun, install_tool.py, which bun-install's spec tests,
# on the platform a runner names.
mock_command python3 "validate.py" ""
mock_command python3 "*/install_tool.py *" ""
# The steps after it install semantic-release and run the release script, which the examples
# above test. mktemp runs for real, as Install Bun calls it too.
mock_command npm "ci --prefix ${RUNNER_TEMP}/npm-semantic-release-tools.* --ignore-scripts --no-audit --no-fund" ""
mock_command node "${RUNNER_TEMP}/npm-semantic-release-tools.*/semantic_release.mjs" ""
export RUNNER_OS=Linux RUNNER_ARCH=X64

When call run_all_owned_steps "${ACTION_DIR}"
The status should be success
The stdout should include "ran: $2 $3"
End
End
End
End
