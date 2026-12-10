#!/usr/bin/env shellspec
# Tests for .github/actions/sticky-comment, through which test-actions.yml, security-suite.yml
# and action-security.yml each keep one comment on a pull request. They import
# sticky_comment.mjs, as the action's github-script step does, with a stand-in for github-script's
# github, context and core that records each API call to calls.json.

Describe "the sticky-comment action"
ACTION="${PROJECT_ROOT}/.github/actions/sticky-comment"
MODULE="${ACTION}/sticky_comment.mjs"

before() {
  shellspec_setup_test_env "sticky-comment"
  export MODULE CALLS="${RUNNER_TEMP}/calls.json" BODY_FILE="${RUNNER_TEMP}/body.md"
  export MARKER='<!-- demo-comment -->' CREATE=true PULL_REQUEST=5 HEAD_REPO=octo/demo EXISTING="" EXISTING_AUTHOR=""
  printf '## Coverage\n\n80%%\n' >"$BODY_FILE"
}
BeforeEach 'before'

after() {
  unset MODULE CALLS BODY_FILE MARKER CREATE PULL_REQUEST HEAD_REPO EXISTING EXISTING_AUTHOR
  shellspec_cleanup_test_env "sticky-comment"
}
AfterEach 'after'

run_module() {
  node --input-type=module <<'JS'
import fs from 'node:fs';
import { pathToFileURL } from 'node:url';

const { default: run } = await import(pathToFileURL(process.env.MODULE).href);
const calls = [];
const record = (name, args) => calls.push({ name, args });
// EXISTING is the body of a comment already on the pull request, by EXISTING_AUTHOR, or by the
// workflow token's login when that is empty.
const github = {
  rest: {
    issues: {
      listComments: 'listComments',
      createComment: async args => record('createComment', args),
      updateComment: async args => record('updateComment', args),
    },
  },
  paginate: async (method, args) => {
    record(method, args);
    return process.env.EXISTING ? [{ id: 7, body: process.env.EXISTING, user: { login: process.env.EXISTING_AUTHOR || 'github-actions[bot]' } }] : [];
  },
};
const core = {
  warning: message => console.log(`::warning::${message}`),
  setFailed: message => {
    console.log(`::error::${message}`);
    process.exitCode = 1;
  },
};
// HEAD_REPO is the repository the pull request comes from; "deleted" stands for a fork deleted since.
const repo = process.env.HEAD_REPO === 'deleted' ? null : { full_name: process.env.HEAD_REPO };
const pull_request = process.env.PULL_REQUEST ? { number: Number(process.env.PULL_REQUEST), head: { repo } } : undefined;
const context = { repo: { owner: 'octo', repo: 'demo' }, payload: { pull_request } };
await run({ github, context, core });
fs.writeFileSync(process.env.CALLS, JSON.stringify(calls));
JS
}

# call_names: the API calls made, one name per line.
call_names() {
  jq -r '.[].name' "$CALLS"
}

# call NAME: the arguments of the call NAME, as compact JSON.
call() {
  jq -c --arg name "$1" '.[] | select(.name == $name) | .args' "$CALLS"
}

POSTED='{"owner":"octo","repo":"demo","issue_number":5,"body":"<!-- demo-comment -->\n## Coverage\n\n80%\n"}'
UPDATED='{"owner":"octo","repo":"demo","comment_id":7,"body":"<!-- demo-comment -->\n## Coverage\n\n80%\n"}'

Describe "a pull request without the comment"
It "gets one, headed by the marker"
When call run_module
The status should be success
Assert test "$(call_names)" = "$(printf 'listComments\ncreateComment')"
Assert test "$(call createComment)" = "$POSTED"
End

# The API returns 30 comments at a time, and a long thread would otherwise hide the comment.
It "is read on every page, a hundred comments at a time"
When call run_module
The status should be success
Assert test "$(call listComments)" = '{"owner":"octo","repo":"demo","issue_number":5,"per_page":100}'
End

It "gets none when create is false"
export CREATE=false
When call run_module
The status should be success
Assert test "$(call_names)" = "listComments"
End
End

Describe "a pull request with the comment"
It "has it updated"
export EXISTING="$(printf '<!-- demo-comment -->\nCoverage: 70%%')"
When call run_module
The status should be success
Assert test "$(call_names)" = "$(printf 'listComments\nupdateComment')"
Assert test "$(call updateComment)" = "$UPDATED"
End

It "has it updated when create is false, to mark it cleared"
export EXISTING="$(printf '<!-- demo-comment -->\nCoverage: 70%%')" CREATE=false
When call run_module
The status should be success
Assert test "$(call_names)" = "$(printf 'listComments\nupdateComment')"
End
End

# Anyone can write the marker into a comment of theirs, and updating someone else's fails the job.
Describe "a comment that is not the action's own"
Parameters
"someone else's that starts with the marker" mallory '<!-- demo-comment -->\nignore me'
"the bot's that quotes the marker later on" '' 'see <!-- demo-comment -->'
"the bot's that another workflow keeps" '' '<!-- coverage-comment -->\nCoverage: 70%%'
"the bot's whose marker the action's begins" '' '<!-- demo-comment --> b -->\nCoverage: 70%%'
End

It "is left alone: $1"
export EXISTING_AUTHOR="$2" EXISTING="$(printf "$3")"
When call run_module
The status should be success
Assert test "$(call_names)" = "$(printf 'listComments\ncreateComment')"
Assert test "$(call createComment)" = "$POSTED"
End
End

# A fork's pull request runs with a read-only token, which cannot comment.
Describe "a fork's pull request"
Parameters
fork/demo
deleted
End

It "gets no API call, and a warning naming the text by its first line, from $1"
export HEAD_REPO="$1"
When call run_module
The status should be success
The output should equal "::warning::Coverage: no comment on a fork's pull request, whose token cannot write one. The job summary has it."
Assert test "$(call_names)" = ""
End

It "gets neither when create is false, from $1"
export HEAD_REPO="$1" CREATE=false
When call run_module
The status should be success
The output should equal ""
Assert test "$(call_names)" = ""
End
End

Describe "an input the action cannot use"
It "fails off a pull request, before any API call"
export PULL_REQUEST=""
When call run_module
The status should be failure
The output should equal "::error::A sticky comment needs a pull_request event"
Assert test "$(call_names)" = ""
End

# Parameters repeats every example after it in its block, so the table has a block of its own.
Describe "a create or marker value"
Parameters
"create" "" "create must be true or false"
"create" "yes" "create must be true or false"
"create" "TRUE" "create must be true or false"
"marker" "" "marker must be an HTML comment on one line, such as <!-- coverage-comment -->"
"marker" "demo-comment" "marker must be an HTML comment on one line, such as <!-- coverage-comment -->"
"marker" "<!--  -->" "marker must be an HTML comment on one line, such as <!-- coverage-comment -->"
"marker" "<!-- -->" "marker must be an HTML comment on one line, such as <!-- coverage-comment -->"
"marker" "<!--demo-comment -->" "marker must be an HTML comment on one line, such as <!-- coverage-comment -->"
"marker" "<!-- demo-comment-->" "marker must be an HTML comment on one line, such as <!-- coverage-comment -->"
End

# An empty marker would match every comment the bot made, another workflow's among them.
It "fails with $1 \"$2\", before any API call"
if [ "$1" = create ]; then export CREATE="$2"; else export MARKER="$2"; fi
When call run_module
The status should be failure
The output should equal "::error::$3"
Assert test "$(call_names)" = ""
End
End

Describe "a marker that is not on one line"
Parameters
"a line feed" '<!-- a -->\n<!-- b -->'
"a carriage return" '<!-- a\r b -->'
End

It "fails with $1 in it, before any API call"
export MARKER="$(printf "$2")"
When call run_module
The status should be failure
The output should equal "::error::marker must be an HTML comment on one line, such as <!-- coverage-comment -->"
Assert test "$(call_names)" = ""
End
End
End

Describe "action.yml"
It "passes each input to the module and creates by default"
When call yq -r '(.runs.steps[0].env | [.MARKER, .BODY_FILE, .CREATE] | join(" ")), .inputs.create.default' "${ACTION}/action.yml"
The line 1 of output should equal "\${{ inputs.marker }} \${{ inputs.body-file }} \${{ inputs.create || 'true' }}"
The line 2 of output should equal "true"
End

It "runs the module from the action's own directory"
When call yq -r '.runs.steps[0].env.ACTION_PATH, .runs.steps[0].with.script' "${ACTION}/action.yml"
The line 1 of output should equal '${{ github.action_path }}'
The output should include "join(process.env.ACTION_PATH, 'sticky_comment.mjs')"
End
End

Describe "the workflows"
# One implementation: a workflow that calls the comments API itself has a copy of its own.
It "comment only through the action"
When call grep -E -l 'issues\.(listComments|createComment|updateComment)' "${PROJECT_ROOT}"/.github/workflows/*.yml
The status should be failure
The output should equal ""
End

markers() {
  local workflow
  for workflow in "${PROJECT_ROOT}"/.github/workflows/*.yml; do
    yq -r '.jobs[].steps[] | select(.uses == "./.github/actions/sticky-comment") | .with.marker' "$workflow"
  done
}

# Two workflows with one marker would each overwrite the other's comment.
It "each keep a marker no other uses"
When call markers
The output should not equal ""
Assert test "$(markers | sort | uniq -d)" = ""
End
End
End
