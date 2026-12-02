#!/usr/bin/env shellspec
# terraform-lint-fix sets up pinned Terraform and TFLint. tflint mocks match exact arguments, so a
# flag TFLint no longer accepts exits 127 and fails the example.

Describe "terraform-lint-fix tool pins"
ACTION_DIR="${PROJECT_ROOT}/terraform-lint-fix"

before() {
  shellspec_setup_test_env "terraform-lint-fix-pins-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "terraform-lint-fix-pins-$$"
  harness_reset
}
AfterEach 'after'

It "sets up the pinned Terraform unless the caller names one"
The contents of file "${ACTION_DIR}/action.yml" should include \
  'terraform_version: ${{ inputs.terraform-version || env.DEFAULT_TERRAFORM_VERSION }}'
End

It "sets up the pinned TFLint unless the caller names one"
The contents of file "${ACTION_DIR}/action.yml" should include \
  'tflint_version: ${{ inputs.tflint-version || env.DEFAULT_TFLINT_VERSION }}'
End

# setup-tflint refuses a zip whose SHA-256 is none of the checksums it gets. Only the pinned
# version has digests here, spelled with or without its v; a version the caller names gets none,
# and installs unverified.
It "checks the pinned TFLint's zip against the digests it pins, and only that version"
pinned="inputs.tflint-version == '' || inputs.tflint-version == env.DEFAULT_TFLINT_VERSION"
pinned="$pinned || format('v{0}', inputs.tflint-version) == env.DEFAULT_TFLINT_VERSION"
When call step_value "$ACTION_DIR" "Setup TFLint" with.checksums
The output should equal "\${{ ($pinned) && env.DEFAULT_TFLINT_SHA256 || '' }}"
End

# TFLint v0.65.0 publishes eight zips: macOS on x64 and arm64, Linux on x86, x64, arm and
# arm64, Windows on x86 and x64. A runner whose zip has no digest here could not install TFLint.
It "pins a different SHA-256 for each of the release's zips"
digests() {
  step_value "$ACTION_DIR" "Setup TFLint" env.DEFAULT_TFLINT_SHA256 | grep -E -x '[0-9a-f]{64}' | sort -u | wc -l | tr -d ' '
}
When call digests
The output should equal "8"
End

It "pins the digests of the version it sets up"
When call digest_pin_version terraform-lint-fix DEFAULT_TFLINT_SHA256
The output should equal "$(pinned_version terraform-lint-fix DEFAULT_TFLINT_VERSION)"
End

Describe "Run TFLint"
before_lint() {
  export INPUT_WORKING_DIRECTORY="." INPUT_CONFIG_FILE=".tflint.hcl" INPUT_FORMAT="sarif" INPUT_FAIL_ON_ERROR="true"
}
BeforeEach 'before_lint'

# GitHub rejects $GITHUB_OUTPUT as a whole when any line in it is not key=value.
only_key_value_lines() {
  ! grep -qv '=' "$GITHUB_OUTPUT"
}

Describe "when TFLint reports findings and fail-on-error is off"
before_findings() {
  export INPUT_FAIL_ON_ERROR="false"
}
BeforeEach 'before_findings'

Parameters
"none at error level" sarif '{"level": "warning"}' "0"
"two at error level" sarif '{"level": "error"},{"level":"error"},{"level": "warning"}' "2"
"errors in json" json '{"rule":{"severity":"error"}},{"rule":{"severity":"warning"}}' "1"
"errors in checkstyle" checkstyle '<error severity="error"/><error severity="warning"/>' "1"
"issues and configuration errors in junit" junit '<failure type="Error"/><failure type="error"/><failure type="Warning"/>' "2"
"issues and configuration errors in compact" compact 'a.tf:1:1: Error - x (r) b.tf:2:1: error - y. z c.tf:3:1: Warning - w (r)' "2"
End

It "counts $1"
export INPUT_FORMAT="$2"
mock_command tflint "--format $2 --no-color" "$3" 2
When call run_step "${ACTION_DIR}" "lint"
The status should be success
Assert expect_output error_count "$4"
Assert only_key_value_lines
End
End
End
End
