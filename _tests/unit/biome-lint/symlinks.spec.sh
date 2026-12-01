#!/usr/bin/env shellspec
# Tests for biome-lint's Refuse Symlinks Out of the Checkout step and the outside_links.py it
# runs. Biome follows symlinks, so a link that leads out of the checkout would hand it a file
# elsewhere on the runner. The step refuses every link whose target is absolute or climbs with
# .., which Biome and the kernel can resolve to different places, and stops the run before Biome
# starts.

Describe "biome-lint symlinks out of the checkout"
ACTION_DIR="${PROJECT_ROOT}/biome-lint"

before() {
  shellspec_setup_test_env "biome-lint-symlinks-$$"
  harness_reset
  outside=$(mktemp -d "${SHELLSPEC_TMPBASE}/outside.XXXXXX")
  printf '{"auth": "x"}\n' >"${outside}/config.json"
  printf 'one\n' >a.js
}
BeforeEach 'before'

after() {
  rm -rf "$outside"
  shellspec_cleanup_test_env "biome-lint-symlinks-$$"
  harness_reset
}
AfterEach 'after'

run_links() {
  run_step "${ACTION_DIR}" "links"
}

# refusal NAME: the error the step prints for the link NAME, already JSON-quoted.
refusal() {
  printf '::error::Biome could follow the symlink %s out of the checkout: its target is absolute or climbs with ..' "$1"
}

# A link loop leads nowhere, so not out of the checkout either.
It "lets links whose targets stay under their own directory through, printing nothing"
mkdir -p dir/deeper
ln -s a.js same.js
ln -s dir dirlink
ln -s dirlink/. into.d
ln -s deeper dir/down
ln -s loop-b loop-a
ln -s loop-a loop-b
When call run_links
The status should be success
The output should equal ""
End

It "refuses a link to a file outside the checkout, naming it"
ln -s "${outside}/config.json" leak.json
When call run_links
The status should be failure
The output should equal "$(refusal '"leak.json"')"
Assert expect_output status failure
End

It "refuses a link to a directory outside the checkout, without walking into it"
ln -s "$outside" elsewhere
When call run_links
The status should be failure
The output should equal "$(refusal '"elsewhere"')"
End

# Biome cancels a .. against the link's own path without resolving the names before it, so this
# link reads the outside directory although the kernel resolves it to one inside.
It "refuses a link that climbs with .., where Biome and the kernel disagree on where it leads"
mkdir -p a/b
ln -s a/b d
ln -s d/../../out vendor
When call run_links
The status should be failure
The output should equal "$(refusal '"vendor"')"
End

It "refuses a link that climbs with .., even one that stays in the checkout"
mkdir -p docs
ln -s ../a.js docs/a.js
When call run_links
The status should be failure
The output should equal "$(refusal '"docs/a.js"')"
End

It "refuses a link outside the checkout whose target does not exist yet"
ln -s "${outside}/missing.json" later.json
When call run_links
The status should be failure
The output should equal "$(refusal '"later.json"')"
End

# The name is the error command's data, JSON-quoted and with its % escaped, whatever it holds.
It "keeps a link's name on its error's one line, where it starts no workflow command"
ln -s "${outside}/config.json" "$(printf 'a\n::warning::x ##[warning]y%%.json')"
When call run_links
The status should be failure
The output should equal "$(refusal '"a\n::warning::x ##[warning]y%25.json"')"
The output should satisfy no_workflow_command '^::error::Biome could follow the symlink '
End

# The runner applies a problem matcher to every later line that is not a workflow command, fenced
# ones included, and setup-node adds three; a diagnostic naming a file could match one.
It "removes setup-node's problem matchers in the step right after setting up Node.js"
matchers_step() {
  yq -r '.runs.steps[].name' "${ACTION_DIR}/action.yml" | grep -x -A1 'Setup Node.js' | tail -n 1
  sh -c "$(step_value "$ACTION_DIR" "Remove setup-node's Problem Matchers" run)"
}
When call matchers_step
The output should equal "$(printf '%s\n' "Remove setup-node's Problem Matchers" '::remove-matcher owner=tsc::' \
  '::remove-matcher owner=eslint-stylish::' '::remove-matcher owner=eslint-compact::')"
End

It "runs before Biome is installed, and gives the action's status when it stops the run"
When call yq -r '.runs.steps[] | select(.id == "links" or .id == "install-biome") | .id' "${ACTION_DIR}/action.yml"
The output should equal "$(printf 'links\ninstall-biome')"
The contents of file "${ACTION_DIR}/action.yml" should include '|| steps.links.outputs.status }}'
End
End
