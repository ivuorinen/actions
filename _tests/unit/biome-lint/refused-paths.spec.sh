#!/usr/bin/env shellspec
# Tests for biome-lint's Refuse Unsafe Paths in the Checkout step and the refused_paths.py it runs.
# Biome follows symlinks, so a link that leads out of the checkout would hand it a file elsewhere
# on the runner: the step refuses every link whose target is absolute or climbs with .., which
# Biome and the kernel can resolve to different places. git names a file as it is in some of its
# messages, so the step also refuses a name that could start a workflow command there. Either
# stops the run before Biome starts.

Describe "biome-lint paths refused in the checkout"
ACTION_DIR="${PROJECT_ROOT}/biome-lint"

before() {
  shellspec_setup_test_env "biome-lint-paths-$$"
  harness_reset
  outside=$(mktemp -d "${SHELLSPEC_TMPBASE}/outside.XXXXXX")
  printf '{"auth": "x"}\n' >"${outside}/config.json"
  printf 'one\n' >a.js
}
BeforeEach 'before'

after() {
  rm -rf "$outside"
  shellspec_cleanup_test_env "biome-lint-paths-$$"
  harness_reset
}
AfterEach 'after'

run_paths() {
  run_step "${ACTION_DIR}" "paths"
}

# link_refusal NAME: the error the step prints for the link NAME, already JSON-quoted.
link_refusal() {
  printf '::error::Biome could follow the symlink %s out of the checkout: its target is absolute or climbs with ..' "$1"
}

# name_refusal NAME: the error the step prints for the path NAME, already JSON-quoted.
name_refusal() {
  printf '::error::git could print the path %s as it is, where its name could start a workflow command' "$1"
}

Describe "symlinks"
# A link loop leads nowhere, so not out of the checkout either.
It "lets links whose targets stay under their own directory through, printing nothing"
mkdir -p dir/deeper
ln -s a.js same.js
ln -s dir dirlink
ln -s dirlink/. into.d
ln -s deeper dir/down
ln -s loop-b loop-a
ln -s loop-a loop-b
When call run_paths
The status should be success
The output should equal ""
End

It "refuses a link to a file outside the checkout, naming it"
ln -s "${outside}/config.json" leak.json
When call run_paths
The status should be failure
The output should equal "$(link_refusal '"leak.json"')"
Assert expect_output status failure
End

# The name of the file outside would be refused too, were the step to walk into the link.
It "refuses a link to a directory outside the checkout, without walking into it"
printf 'x\n' >"${outside}/a##[group]b.js"
ln -s "$outside" elsewhere
When call run_paths
The status should be failure
The output should equal "$(link_refusal '"elsewhere"')"
End

# Biome cancels a .. against the link's own path without resolving the names before it, so this
# link reads the outside directory although the kernel resolves it to one inside.
It "refuses a link that climbs with .., where Biome and the kernel disagree on where it leads"
mkdir -p a/b
ln -s a/b d
ln -s d/../../out vendor
When call run_paths
The status should be failure
The output should equal "$(link_refusal '"vendor"')"
End

It "refuses a link that climbs with .., even one that stays in the checkout"
mkdir -p docs
ln -s ../a.js docs/a.js
When call run_paths
The status should be failure
The output should equal "$(link_refusal '"docs/a.js"')"
End

It "refuses a link outside the checkout whose target does not exist yet"
ln -s "${outside}/missing.json" later.json
When call run_paths
The status should be failure
The output should equal "$(link_refusal '"later.json"')"
End

# The name is the error command's data, JSON-quoted and with its % escaped, whatever it holds. This
# link's name could also start a workflow command, so it is refused for that too.
It "keeps a link's name on each error's one line, where it starts no workflow command"
ln -s "${outside}/config.json" "$(printf 'a\n::warning::x ##[warning]y%%.json')"
When call run_paths
The status should be failure
The output should equal "$(lines "$(link_refusal '"a\n::warning::x ##[warning]y%25.json"')" \
  "$(name_refusal '"a\n::warning::x ##[warning]y%25.json"')")"
The output should satisfy no_workflow_command '^::error::(Biome could follow the symlink|git could print the path) '
End
End

# git prints a file's name as it is in some of its messages, such as a warning that its line endings
# will change, or the error for a file it cannot convert to the working-tree-encoding .gitattributes
# asks for.
Describe "file names"
Describe "that could start a workflow command"
Parameters
# what the name holds, the name as printf %b writes it, the name JSON-quoted as the error gives it
"##[" 'a##[group]b.js' '"a##[group]b.js"'
"a line feed" 'a\n::warning::x.js' '"a\n::warning::x.js"'
"a carriage return" 'a\r::warning::x.js' '"a\r::warning::x.js"'
"a :: start, at the top" '::warning::x.js' '"::warning::x.js"'
"a :: start after white space, at the top" ' \t::warning::x.js' '" \t::warning::x.js"'
"##[ and a %" 'a##[warning]50%.js' '"a##[warning]50%25.js"'
End

It "refuses a file whose name holds $1, naming it on its error's one line"
printf 'x\n' >"$(printf '%b' "$2")"
When call run_paths
The status should be failure
The output should equal "$(name_refusal "$3")"
The output should satisfy no_workflow_command '^::error::git could print the path '
Assert expect_output status failure
End
End

It "refuses a directory whose name holds ##[ once, not each file in it"
mkdir -p 'src##[group]'
printf 'x\n' >'src##[group]/a.js'
printf 'x\n' >'src##[group]/b.js'
When call run_paths
The status should be failure
The output should equal "$(name_refusal '"src##[group]"')"
End

# The runner reads the log as UTF-8 whatever the locale. Under the C locale, python3 -X utf8=0
# gives file names ASCII's encoding, as a locale whose encoding is not UTF-8 gives them its own,
# in which the bytes of this no-break space are no white space.
It "reads a name as UTF-8, as the runner does, whatever encoding the locale gives file names"
printf 'x\n' >"$(printf '\302\240::warning::x.js')"
When run env LC_ALL=C python3 -I -X utf8=0 "${ACTION_DIR}/refused_paths.py"
The status should be failure
The output should equal "$(name_refusal '"\udcc2\udca0::warning::x.js"')"
End

# allowed_names: a file for each name the step lets through: :: below the top or inside a name,
# # and [ without ##[, a leading space, a %.
allowed_names() {
  local name
  mkdir -p dir
  for name in 'dir/::warning::x.js' 'a::b.js' 'a#[b].js' 'a##b.js' 'a[##].js' ' leading space.js' '%.js'; do
    printf 'x\n' >"$name"
  done
}

# git prints a path alone at the start of a line, so only a name at the top of the checkout can
# start one with ::; a name holding # or [ but not ##[ starts nothing.
It "lets names through that could start no workflow command, printing nothing"
allowed_names
When call run_paths
The status should be success
The output should equal ""
End

# rewrite TEXT: put TEXT, as printf %b writes it, in each file git tracks.
rewrite() {
  local name
  while IFS= read -r -d '' name; do printf '%b' "$1" >"$name"; done < <(git ls-files -z)
}

# git_messages: what git prints of each file in a repository of the checkout, in three messages
# that name a file as it is: the files a checkout would overwrite, each on a line of its own after
# a tab; a warning that a file's line endings will change; and the error for a file git cannot
# convert to the working-tree-encoding .gitattributes asks for.
git_messages() {
  fixture_repo
  git add -A && git commit -q -m base
  git checkout -q -b other && rewrite 'y\n' && git commit -q -am other && git checkout -q -
  rewrite '\377\n'
  git checkout other 2>&1 || true
  printf '* text eol=crlf\n' >.gitattributes
  git add -u . 2>&1
  printf '* working-tree-encoding=UTF-16\n' >.gitattributes
  git ls-files -z | xargs -0 rm -f --
  git checkout -- . 2>&1
}

# This checks the step's reading of git against the git that runs the tests.
It "lets through only names that start no workflow command where git prints them"
allowed_names
When call git_messages
The output should include "$(printf '\tdir/::warning::x.js')"
The output should include "in the working copy of ' leading space.js', LF will be replaced by CRLF"
The output should include "failed to encode 'a##b.js' from UTF-8 to UTF-16"
The output should satisfy no_workflow_command
End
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
When call yq -r '.runs.steps[] | select(.id == "paths" or .id == "install-biome") | .id' "${ACTION_DIR}/action.yml"
The output should equal "$(printf 'paths\ninstall-biome')"
The contents of file "${ACTION_DIR}/action.yml" should include '|| steps.paths.outputs.status }}'
End
End
