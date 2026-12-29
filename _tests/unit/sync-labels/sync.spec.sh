#!/usr/bin/env shellspec
# Unit tests for sync-labels/sync.py — the Docker-free label reconciler.
#
# sync.py shells out to `gh` (mocked here) for every API call and to `yq` (real,
# present on runners and dev) to parse YAML. The mock `gh` returns a configurable
# current-label set for `label list` and logs every create/edit/delete call, so we
# assert the exact reconciliation behaviour without touching GitHub.

Describe "sync-labels sync.py"
SYNC="${PROJECT_ROOT}/sync-labels/sync.py"

before() {
  shellspec_setup_test_env "sync-labels-sync-$$"
  BIN="${SHELLSPEC_TEST_WORKSPACE}/bin"
  mkdir -p "$BIN" .github
  GH_CALL_LOG="${SHELLSPEC_TEST_WORKSPACE}/gh-calls.log"
  : >"$GH_CALL_LOG"
  # Mock gh: `label list` echoes $GH_LIST_JSON; everything else is logged verbatim.
  {
    echo '#!/bin/sh'
    echo 'if [ "$1" = "label" ] && [ "$2" = "list" ]; then printf "%s" "${GH_LIST_JSON:-[]}"; exit 0; fi'
    echo 'printf "%s\n" "$*" >> "$GH_CALL_LOG"'
    echo 'exit 0'
  } >"$BIN/gh"
  chmod +x "$BIN/gh"
  export PATH="${BIN}:${PATH}"
  export GH_CALL_LOG
  export GITHUB_REPOSITORY="acme/widget"
  export INPUT_LABELS=".github/labels.yml"
  export INPUT_PRUNE="true"
  unset INPUT_REPOSITORY 2>/dev/null || true
}
BeforeEach 'before'

after() {
  unset GH_LIST_JSON INPUT_LABELS INPUT_PRUNE INPUT_REPOSITORY GITHUB_REPOSITORY 2>/dev/null || true
  shellspec_cleanup_test_env "sync-labels-sync-$$"
}
AfterEach 'after'

run_sync() { python3 "$SYNC"; }

Context "reconciling against existing labels"
It "creates new, updates changed, prunes missing, and skips unchanged labels"
%text >".github/labels.yml"
#|- name: bug
#|  color: d73a4a
#|  description: Something
#|- name: docs
#|  color: 0075ca
#|  description: Documentation
#|- name: feature
#|  color: aabbcc
#|  description: New
export GH_LIST_JSON='[{"name":"bug","color":"d73a4a","description":"Something"},{"name":"old","color":"cccccc","description":"x"},{"name":"docs","color":"000000","description":"old"}]'
When call run_sync
The status should be success
The output should include "1 created, 1 updated, 1 deleted, 1 unchanged"
The contents of file "$GITHUB_OUTPUT" should include "created=1"
The contents of file "$GITHUB_OUTPUT" should include "updated=1"
The contents of file "$GITHUB_OUTPUT" should include "deleted=1"
The contents of file "$GITHUB_OUTPUT" should include "unchanged=1"
# A new label's name is the trailing "-- <name>" positional (flag-injection guard); an existing
# one's is in the request's path.
The contents of file "$GH_CALL_LOG" should include "label create"
The contents of file "$GH_CALL_LOG" should include "-- feature"
The contents of file "$GH_CALL_LOG" should include "PATCH repos/acme/widget/labels/docs"
The contents of file "$GH_CALL_LOG" should include "DELETE repos/acme/widget/labels/old"
End
End

Context "with prune disabled"
It "keeps labels not present in the manifest"
%text >".github/labels.yml"
#|- name: bug
#|  color: d73a4a
#|  description: Something
export GH_LIST_JSON='[{"name":"bug","color":"d73a4a","description":"Something"},{"name":"old","color":"cccccc","description":"x"}]'
export INPUT_PRUNE="false"
When call run_sync
The status should be success
The output should include "0 deleted"
The contents of file "$GITHUB_OUTPUT" should include "deleted=0"
The contents of file "$GH_CALL_LOG" should be blank
End
End

Context "syncing multiple repositories"
It "iterates every repository in the repository input"
%text >".github/labels.yml"
#|- name: bug
#|  color: d73a4a
#|  description: Something
export GH_LIST_JSON='[]'
export INPUT_REPOSITORY="acme/one
acme/two"
When call run_sync
The status should be success
The output should include "across 2 repo(s)"
The contents of file "$GITHUB_OUTPUT" should include "repositories=2"
The contents of file "$GITHUB_OUTPUT" should include "created=2"
The contents of file "$GH_CALL_LOG" should include "-R acme/one"
The contents of file "$GH_CALL_LOG" should include "-R acme/two"
End

It "de-duplicates repeated repository targets"
%text >".github/labels.yml"
#|- name: bug
#|  color: d73a4a
#|  description: Something
export GH_LIST_JSON='[]'
export INPUT_REPOSITORY="acme/one
acme/one"
When call run_sync
The status should be success
The output should include "across 1 repo(s)"
The contents of file "$GITHUB_OUTPUT" should include "repositories=1"
End
End

Context "with a JSON manifest"
It "parses JSON directly without requiring YAML"
%text >".github/labels.json"
#|[{"name": "bug", "color": "#D73A4A", "description": "Something"}]
export INPUT_LABELS=".github/labels.json"
export GH_LIST_JSON='[]'
When call run_sync
The status should be success
The output should include "1 created"
The contents of file "$GITHUB_OUTPUT" should include "created=1"
# Color is normalized (lowercased, leading # stripped) before the API call.
The contents of file "$GH_CALL_LOG" should include "--color d73a4a"
End
End

Context "with an all-digit color that YAML coerces to an integer"
It "restores the zero-padded hex form (e.g. 000000)"
%text >".github/labels.yml"
#|- name: black
#|  color: 000000
#|  description: dark
export GH_LIST_JSON='[]'
When call run_sync
The status should be success
The output should include "1 created"
The contents of file "$GH_CALL_LOG" should include "--color 000000"
End

# Documented best-effort limitation: an unquoted too-short numeric color is
# zero-padded rather than rejected (its original width is unrecoverable).
It "zero-pads a too-short numeric color (best-effort)"
%text >".github/labels.yml"
#|- name: short
#|  color: 010
export GH_LIST_JSON='[]'
When call run_sync
The status should be success
The output should include "1 created"
The contents of file "$GH_CALL_LOG" should include "--color 000010"
End
End

Context "guarding against destructive or malformed input"
It "refuses an empty manifest that would prune everything"
%text >".github/labels.yml"
#|[]
export GH_LIST_JSON='[]'
When call run_sync
The status should be failure
The error should include "no labels"
End

It "rejects an invalid label color"
%text >".github/labels.yml"
#|- name: bug
#|  color: nothex
export GH_LIST_JSON='[]'
When call run_sync
The status should be failure
The error should include "color must be a 6-digit hex"
End

It "rejects a malformed repository target"
%text >".github/labels.yml"
#|- name: bug
#|  color: d73a4a
export GH_LIST_JSON='[]'
export INPUT_REPOSITORY="not-a-repo"
When call run_sync
The status should be failure
The error should include "invalid repository"
End

It "rejects a repository target whose owner starts with a dash"
%text >".github/labels.yml"
#|- name: bug
#|  color: d73a4a
export GH_LIST_JSON='[]'
export INPUT_REPOSITORY="-owner/repo"
When call run_sync
The status should be failure
The error should include "invalid repository"
The contents of file "$GH_CALL_LOG" should be blank
End

It "rejects a repository target whose owner ends with a dash"
%text >".github/labels.yml"
#|- name: bug
#|  color: d73a4a
export GH_LIST_JSON='[]'
export INPUT_REPOSITORY="owner-/repo"
When call run_sync
The status should be failure
The error should include "invalid repository"
The contents of file "$GH_CALL_LOG" should be blank
End

It "rejects an invalid repository target that follows a valid one"
%text >".github/labels.yml"
#|- name: bug
#|  color: d73a4a
export GH_LIST_JSON='[]'
export INPUT_REPOSITORY="owner/repo
-owner/repo"
When call run_sync
The status should be failure
The error should include "invalid repository"
The contents of file "$GH_CALL_LOG" should be blank
End

It "reads a manifest whose path starts with a dash"
%text >"./-labels.yml"
#|- name: bug
#|  color: d73a4a
export GH_LIST_JSON='[]'
export INPUT_LABELS="-labels.yml"
When call run_sync
The status should be success
The output should include "1 created"
End

It "warns and succeeds as a no-op when the manifest is missing"
export INPUT_LABELS=".github/missing.yml"
When call run_sync
The status should be success
The output should include '::warning::sync-labels: manifest not found: ".github/missing.yml"'
The contents of file "$GITHUB_OUTPUT" should include "created=0"
The contents of file "$GITHUB_OUTPUT" should include "updated=0"
The contents of file "$GITHUB_OUTPUT" should include "deleted=0"
The contents of file "$GITHUB_OUTPUT" should include "unchanged=0"
The contents of file "$GITHUB_OUTPUT" should include "repositories=0"
The contents of file "$GH_CALL_LOG" should be blank
End

# main() short-circuits before load_manifest; this covers the function's own
# guard (TOCTOU window / direct callers) which is otherwise unreachable.
It "load_manifest itself still rejects a missing path"
When call python3 -c "import sys; sys.path.insert(0, '${PROJECT_ROOT}/sync-labels'); import sync; sync.load_manifest('.github/nope.yml')"
The status should be failure
The error should include "manifest not found"
End

It "rejects a label name starting with a dash"
%text >".github/labels.yml"
#|- name: -bug
#|  color: d73a4a
export GH_LIST_JSON='[]'
When call run_sync
The status should be failure
The error should include "must not start with"
End

# A label name holding a newline plus a workflow command and an ANSI escape must
# not split the log line or reach the runner as a raw control sequence.
# err_shape prints: <stderr line count> <raw ESC count> <lines starting with ::error::x>
err_shape() {
  python3 "$SYNC" 2>&1 >/dev/null | python3 -c "
import sys
data = sys.stdin.read()
lines = data.splitlines()
print(len(lines), data.count(chr(27)), sum(1 for l in lines if l.startswith('::error::x')))"
}
out_shape() {
  python3 "$SYNC" 2>/dev/null | python3 -c "
import sys
data = sys.stdin.read()
lines = data.splitlines()
print(len(lines), data.count(chr(27)), sum(1 for l in lines if l.startswith('::error::x')))"
}

It "keeps a control-character label name on one line in error output"
printf '%s' '[{"name":"a\n::error::x\u001b[31m","color":"nothex"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
export GH_LIST_JSON='[]'
When call err_shape
The status should be failure
The output should eq "1 0 0"
End

It "keeps a control-character label name on one line in progress output"
printf '%s' '[{"name":"a\n::error::x\u001b[31m","color":"d73a4a"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
export GH_LIST_JSON='[]'
When call out_shape
The output should eq "3 0 0"
End

It "keeps a control-character label name on one line when updating"
printf '%s' '[{"name":"a\n::error::x\u001b[31m","color":"d73a4a"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
export GH_LIST_JSON='[{"name":"a\n::error::x\u001b[31m","color":"cccccc","description":""}]'
When call out_shape
The output should eq "3 0 0"
End

It "keeps a control-character manifest path on one line in the missing-manifest warning"
export INPUT_LABELS=$'missing\n::error::x\033[31m.yml'
When call out_shape
The output should eq "1 0 0"
End

# A progress line does not start with ::, so the runner would read ##[name]data anywhere in it.
It "keeps a label name from holding the older command form when creating, updating and pruning"
printf '%s' '[{"name":"new##[error]x","color":"d73a4a"},{"name":"upd##[error]x","color":"d73a4a"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
export GH_LIST_JSON='[{"name":"upd##[error]x","color":"cccccc","description":""},{"name":"old##[error]x","color":"cccccc","description":""}]'
When call run_sync
The status should be success
The output should include "+ created 'new##?error]x'"
The output should include "~ updated 'upd##?error]x'"
The output should include "- deleted 'old##?error]x'"
The output should satisfy no_workflow_command '^::notice::sync-labels: '
End

It "says there is nothing to sync when the manifest is missing"
export INPUT_LABELS="absent.yml"
When call run_sync
The status should be success
The output should include '" — nothing to sync'
End

It "keeps a control-character existing label name on one line when pruning"
printf '%s' '[{"name":"keep","color":"d73a4a"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
export GH_LIST_JSON='[{"name":"old\n::error::x\u001b[31m","color":"cccccc","description":""}]'
When call out_shape
The output should eq "4 0 0"
End

It "rejects a non-string description instead of coercing it"
%text >".github/labels.yml"
#|- name: bug
#|  color: d73a4a
#|  description: false
export GH_LIST_JSON='[]'
When call run_sync
The status should be failure
The error should include "description must be a string"
End

It "prunes a pre-existing label whose name starts with a dash"
%text >".github/labels.yml"
#|- name: bug
#|  color: d73a4a
export GH_LIST_JSON='[{"name":"-legacy","color":"cccccc","description":"x"}]'
When call run_sync
The status should be success
The output should include "1 deleted"
The line 2 of contents of file "$GH_CALL_LOG" should equal "api --silent -X DELETE repos/acme/widget/labels/-legacy"
End
End

Context "calling gh"
# GitHub takes label names without regard to case, so "Bug" is edited into "bug", not created.
It "passes each label's repository, name, color and description"
printf '%s' '[{"name":"bug","color":"d73a4a","description":"Broken"},{"name":"new","color":"0075ca","description":"Fresh"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
export GH_LIST_JSON='[{"name":"Bug","color":"d73a4a","description":"Broken"},{"name":"old","color":"cccccc","description":""}]'
When call run_sync
The status should be success
The output should include "1 created, 1 updated, 1 deleted, 0 unchanged"
The line 1 of contents of file "$GH_CALL_LOG" should equal "api --silent -X PATCH repos/acme/widget/labels/Bug -f new_name=bug -f color=d73a4a -f description=Broken"
The line 2 of contents of file "$GH_CALL_LOG" should equal "label create -R acme/widget --color 0075ca --description Fresh -- new"
The line 3 of contents of file "$GH_CALL_LOG" should equal "api --silent -X DELETE repos/acme/widget/labels/old"
The lines of contents of file "$GH_CALL_LOG" should equal 3
End

# gh label edit and delete put the name in the path as it is before gh 2.97.0, so these would reach
# the label "bug" and the repository acme/other.
It "encodes an existing label's name, so that it names no other label or repository"
printf '%s' '[{"name":"bug","color":"d73a4a"},{"name":"what?","color":"d73a4a"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
export GH_LIST_JSON='[{"name":"bug","color":"d73a4a"},{"name":"What?","color":"d73a4a"},{"name":"bug#2"},{"name":"../../../acme/other"},{"name":"50% {owner}"}]'
When call run_sync
The status should be success
The output should include "0 created, 1 updated, 3 deleted, 1 unchanged"
The line 1 of contents of file "$GH_CALL_LOG" should equal "api --silent -X PATCH repos/acme/widget/labels/What%3F -f new_name=what? -f color=d73a4a -f description="
The line 2 of contents of file "$GH_CALL_LOG" should equal "api --silent -X DELETE repos/acme/widget/labels/bug%232"
The line 3 of contents of file "$GH_CALL_LOG" should equal "api --silent -X DELETE repos/acme/widget/labels/..%2F..%2F..%2Facme%2Fother"
The line 4 of contents of file "$GH_CALL_LOG" should equal "api --silent -X DELETE repos/acme/widget/labels/50%25%20%7Bowner%7D"
End

# gh label edit leaves an empty description out of its request, so the label would keep the old one
# and be updated again on every run.
It "clears a description the manifest does not have"
printf '%s' '[{"name":"bug","color":"d73a4a"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
export GH_LIST_JSON='[{"name":"bug","color":"d73a4a","description":"Old"}]'
When call run_sync
The status should be success
The output should include "0 created, 1 updated, 0 deleted, 0 unchanged"
The contents of file "$GH_CALL_LOG" should equal "api --silent -X PATCH repos/acme/widget/labels/bug -f new_name=bug -f color=d73a4a -f description="
End

# GitHub finds no label at labels/. or labels/.., so a stray one must not stop the labels and
# repositories after it.
It "keeps existing labels named . and .. with a warning, and goes on"
printf '%s' '[{"name":"bug","color":"d73a4a"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
export INPUT_REPOSITORY="acme/one
acme/two"
export GH_LIST_JSON='[{"name":"bug","color":"d73a4a"},{"name":"."},{"name":".."},{"name":"old"}]'
When call run_sync
The status should be success
The output should include "::warning::sync-labels: kept '.' in acme/one: no request can delete it"
The output should include "::warning::sync-labels: kept '..' in acme/two: no request can delete it"
The output should include "0 created, 0 updated, 2 deleted, 2 unchanged across 2 repo(s)"
The line 1 of contents of file "$GH_CALL_LOG" should equal "api --silent -X DELETE repos/acme/one/labels/old"
The line 2 of contents of file "$GH_CALL_LOG" should equal "api --silent -X DELETE repos/acme/two/labels/old"
The lines of contents of file "$GH_CALL_LOG" should equal 2
End

# Python 3.15 uses UTF-8 whatever the locale; an older one follows it unless the step's PYTHONUTF8
# says otherwise, and 0 stands in for a step that does not set it.
ascii_locale_sync() {
  local utf8
  utf8="$(yq -r '.runs.steps[] | select(.id == "sync") | .env.PYTHONUTF8 // "0"' "${PROJECT_ROOT}/sync-labels/action.yml")"
  LC_ALL=C PYTHONCOERCECLOCALE=0 PYTHONUTF8="$utf8" python3 "$SYNC"
}

It "reads and prints labels as UTF-8 in a locale that is not"
printf '%s\n' '- name: café 😀' >".github/labels.yml"
export GH_LIST_JSON='[{"name":"naïve","color":"d73a4a"}]'
When call ascii_locale_sync
The status should be success
The output should include "+ created 'café 😀' in acme/widget"
The output should include "- deleted 'naïve' from acme/widget"
The line 1 of contents of file "$GH_CALL_LOG" should end with "-- café 😀"
The line 2 of contents of file "$GH_CALL_LOG" should end with "/labels/na%C3%AFve"
End

It "stops at the first label gh refuses, with gh's message and no outputs"
printf '%s' '[{"name":"bug"},{"name":"docs"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
{
  echo '#!/bin/sh'
  echo 'if [ "$2" = "list" ]; then echo "[]"; exit 0; fi'
  echo 'printf "%s\n" "$*" >> "$GH_CALL_LOG"'
  echo 'echo "HTTP 403: Resource not accessible by integration" >&2'
  echo 'exit 1'
} >"$BIN/gh"
When call run_sync
The status should be failure
The output should not include "created"
The error should equal "::error::sync-labels: command failed (gh label): HTTP 403: Resource not accessible by integration"
The lines of contents of file "$GH_CALL_LOG" should equal 1
The contents of file "$GITHUB_OUTPUT" should not include "created="
End
End

Context "when gh or yq cannot run"
# PATH holds only what the example puts in $BIN, so Python is called by its own path.
only_bin() {
  local python
  python="$(python3 -c 'import sys; print(sys.executable)')"
  PATH="$BIN" "$python" "$SYNC"
}

It "reads a JSON manifest without yq, and names gh when it is not on PATH"
rm "$BIN/gh"
printf '%s' '[{"name":"bug"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
When call only_bin
The status should be failure
The output should include "Syncing 1 labels to acme/widget"
The error should equal "::error::sync-labels: required command not found: gh"
End

It "refuses a YAML manifest without yq, calling no gh"
echo '- name: bug' >".github/labels.yml"
When call only_bin
The status should be failure
The error should equal "::error::sync-labels: yq is required to parse YAML manifests (install yq or use a .json manifest)"
The contents of file "$GH_CALL_LOG" should be blank
End

# yq replaces half of a surrogate pair; Python's JSON parser keeps it.
It "refuses half of a surrogate pair in a JSON manifest read without yq, calling no gh"
printf '%s' '[{"name":"ok"},{"name":"a\ud800"}]' >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
When call only_bin
The status should be failure
The error should equal "::error::sync-labels: entry #2: 'name' must not hold a NUL or half of a surrogate pair"
The contents of file "$GH_CALL_LOG" should be blank
End

# A script whose interpreter is missing is on PATH, yet cannot start.
It "names yq when the one on PATH cannot start, calling no gh"
echo '- name: bug' >".github/labels.yml"
echo '#!/no/such/interpreter' >"$BIN/yq"
chmod +x "$BIN/yq"
When call only_bin
The status should be failure
The error should equal "::error::sync-labels: required command not found: yq"
The contents of file "$GH_CALL_LOG" should be blank
End

It "stops with yq's message when the manifest is not YAML, calling no gh"
echo '- name: [bug' >".github/labels.yml"
When call run_sync
The status should be failure
The error should start with "::error::sync-labels: command failed (yq -o=json): "
The contents of file "$GH_CALL_LOG" should be blank
End
End

Context "refusing a malformed manifest before calling gh"
Parameters
'{"name":"bug"}' "manifest must be a list of label entries"
'["bug"]' "entry #1: each label must be a mapping with a 'name'"
'[{"color":"d73a4a"}]' "entry #1: 'name' is required and must be a non-empty string"
'[{"name":" "}]' "entry #1: 'name' is required and must be a non-empty string"
'[{"name":"bug"},{"name":"BUG"}]' "entry #2: duplicate label name 'BUG'"
'[{"name":"bug","color":"red"}]' "entry #1 ('bug'): color must be a 6-digit hex value, got 'red'"
'[{"name":"bug","description":0}]' "entry #1 ('bug'): description must be a string"
'[{"name":"ok"},{"name":"."}]' "entry #2: label name must not be '.', which no request can edit or delete"
'[{"name":"ok"},{"name":".."}]' "entry #2: label name must not be '..', which no request can edit or delete"
'[{"name":"ok"},{"name":"a\u0000x"}]' "entry #2: 'name' must not hold a NUL or half of a surrogate pair"
'[{"name":"ok"},{"name":"bug","description":"a\u0000x"}]' "entry #2 ('bug'): description must not hold a NUL or half of a surrogate pair"
End

It "says what is wrong with $1"
printf '%s' "$1" >".github/labels.json"
export INPUT_LABELS=".github/labels.json"
When call run_sync
The status should be failure
The error should equal "::error::sync-labels: $2"
The contents of file "$GH_CALL_LOG" should be blank
End
End
End
