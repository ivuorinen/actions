#!/usr/bin/env shellspec
# Inputs once named in snake_case have a kebab-case name, and the old one still works when the new
# one is left out. Each example gives a value the validator, the action's first step, refuses, so
# the run ends there and its message shows which value arrived. _validation/tests/test_spec.py
# checks that every later step reads the two names the same way.

Describe "an input with a deprecated snake_case name"
before() {
  shellspec_setup_test_env "old-names-$$"
  harness_reset
  # Required by both npm actions. The rows for the token itself replace it by its exact names.
  export INPUT_NPM_TOKEN="npm_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
}
BeforeEach 'before'

after() {
  unset INPUT_NPM_TOKEN
  harness_reset
  shellspec_cleanup_test_env "old-names-$$"
}
AfterEach 'after'

# The harness leaves working-directory out, and the validator runs from its action's directory.
run_action() {
  cd "${PROJECT_ROOT}/$1" && run_all_owned_steps "${PROJECT_ROOT}/$1"
}

Parameters
npm-publish npm_token npm-token "npm_abc" "npm abc"
npm-semantic-release npm_token npm-token "npm_abc" "npm abc"
npm-semantic-release github_token github-token "ghp_123456789012345678901234567890123456" "not-a-github-token"
npm-semantic-release extra_plugins extra-plugins "semver@7" "semver;ms"
pre-commit commit_user commit-user "github-actions" "user; rm -rf /"
pre-commit commit_email commit-email "test@example.com" "not-an-email"
End

It "$1 takes $2 when $3 is left out"
export HARNESS_INPUTS="{\"$3\":\"\",\"$2\":\"$5\"}"
When run run_action "$1"
The status should be failure
The stdout should include "::error::$1: $3: "
# The message when neither name has a value, which would start the same way.
The stdout should not include "required input is missing"
End

It "$1 takes $3 over $2"
export HARNESS_INPUTS="{\"$3\":\"$5\",\"$2\":\"$4\"}"
When run run_action "$1"
The status should be failure
The stdout should include "::error::$1: $3: "
End

It "$1 warns callers of $2, naming $3"
When call yq -r ".inputs.$2.deprecationMessage" "${PROJECT_ROOT}/$1/action.yml"
The output should start with "Use $3."
End
End
