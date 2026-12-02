#!/usr/bin/env shellspec
# Directories whose ShellSpec tests run in test-actions.yml must be in its push
# trigger's paths filter. Otherwise a change there skips its own tests on main. The
# pull_request trigger has none: the branch ruleset requires the workflow's Test
# Summary check, which a filtered-out pull request would never get.

Describe "test-actions.yml paths filter"
WORKFLOW="${PROJECT_ROOT}/.github/workflows/test-actions.yml"

# Succeeds when the trigger's own `paths` list holds the entry. The workflow is parsed,
# so quoting style does not matter and entries under other keys, such as branches, do
# not count.
trigger_lists_path() {
  uv run --locked python - "$WORKFLOW" "$1" "$2" <<'PY'
import sys

import yaml

path, trigger, entry = sys.argv[1:]
with open(path, encoding="utf-8") as handle:
    workflow = yaml.safe_load(handle)
# PyYAML reads the bare key `on` as the boolean True.
triggers = workflow.get("on", workflow.get(True)) or {}
paths = (triggers.get(trigger) or {}).get("paths") or []
# Only a list counts: `in` on a string would match a substring of a scalar value.
sys.exit(0 if isinstance(paths, list) and entry in paths else 1)
PY
}

Describe "the push trigger"
Parameters
"_tools/**"
".claude/hooks/**"
End

It "lists $1"
When call trigger_lists_path push "$1"
The status should be success
End
End

# Only branches: a paths or paths-ignore key would skip some pull requests, and those
# could never merge.
It "runs on every pull request to main, with no paths filter"
When call yq -r '.on.pull_request | keys | join(" ")' "$WORKFLOW"
The output should equal "branches"
End

Describe "the check itself"
# A fixed workflow whose push trigger lists the entry in double quotes.
double_quote_workflow() {
  cat >"${SHELLSPEC_TMPBASE}/test-actions.yml" <<'YAML'
on:
  push:
    paths:
      - "_tools/**"
YAML
  WORKFLOW="${SHELLSPEC_TMPBASE}/test-actions.yml"
}

# A fixed workflow whose push trigger lists the entry under branches, not paths.
branches_only_workflow() {
  cat >"${SHELLSPEC_TMPBASE}/test-actions.yml" <<'YAML'
on:
  push:
    branches:
      - main
      - '_tools/**'
    paths:
      - '*/action.yml'
YAML
  WORKFLOW="${SHELLSPEC_TMPBASE}/test-actions.yml"
}

It "accepts an entry written with double quotes"
double_quote_workflow
When call trigger_lists_path push "_tools/**"
The status should be success
End

It "does not count an entry listed under branches"
branches_only_workflow
When call trigger_lists_path push "_tools/**"
The status should be failure
End

# The positive half of the fixture: a check that rejects every workflow would pass the
# negative example above, but not this one.
It "finds the entry the same fixture lists under paths"
branches_only_workflow
When call trigger_lists_path push "*/action.yml"
The status should be success
End

It "does not accept a scalar paths value that contains the entry"
cat >"${SHELLSPEC_TMPBASE}/test-actions.yml" <<'YAML'
on:
  push:
    paths: "_tools/** .claude/hooks/**"
YAML
WORKFLOW="${SHELLSPEC_TMPBASE}/test-actions.yml"
When call trigger_lists_path push "_tools/**"
The status should be failure
End
End

# Each trigger lists a different entry, so a check that always read push would fail here.
Describe "trigger selection"
split_triggers_workflow() {
  cat >"${SHELLSPEC_TMPBASE}/test-actions.yml" <<'YAML'
on:
  push:
    paths:
      - 'push-only/**'
  pull_request:
    paths:
      - 'pr-only/**'
YAML
  WORKFLOW="${SHELLSPEC_TMPBASE}/test-actions.yml"
}

Parameters
"push" "push-only/**" success
"push" "pr-only/**" failure
"pull_request" "pr-only/**" success
"pull_request" "push-only/**" failure
End

It "answers $3 for $2 under $1"
split_triggers_workflow
When call trigger_lists_path "$1" "$2"
The status should be "$3"
End
End
End
