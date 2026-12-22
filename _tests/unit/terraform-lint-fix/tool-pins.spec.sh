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

# read_pins [LOCK]: run the Read Pinned Tools step on the action's mise.lock, or on the file LOCK.
read_pins() {
  mkdir -p "${RUNNER_TEMP}/lock"
  cp "${1:-${ACTION_DIR}/mise.lock}" "${RUNNER_TEMP}/lock/mise.lock"
  ACTION_PATH="${RUNNER_TEMP}/lock" sh -c "$(step_value "$ACTION_DIR" "Read Pinned Tools" run)"
}

# pins_output KEY: the step's output KEY for the action's mise.lock, each line of it.
pins_output() {
  (
    GITHUB_OUTPUT="${RUNNER_TEMP}/pins-output"
    export GITHUB_OUTPUT
    : >"$GITHUB_OUTPUT"
    read_pins || exit 1
    awk -v key="$1" '
      index($0, key "=") == 1 { print substr($0, length(key) + 2) }
      $0 == key "<<PINS" { block = 1; next }
      $0 == "PINS" { block = 0 }
      block' "$GITHUB_OUTPUT"
  )
}

Describe "Read Pinned Tools"
# mise.toml is what Renovate reads the versions from, and mise writes mise.lock from it.
Describe "reads the version mise.toml names"
Parameters
terraform
tflint
End

It "for $1"
When call pins_output "$1-version"
The status should be success
The output should equal "$(sed -n -E "s/^$1 = \"(.*)\"\$/\1/p" "${ACTION_DIR}/mise.toml")"
End
End

It "gives setup-tflint a SHA-256 of its own for each platform the action runs on"
digests() {
  pins_output tflint-digests | grep -E -x '[0-9a-f]{64}' | sort -u | wc -l
}
When call digests
The output should equal 5
End

# setup-tflint takes the zip for the runner from the release, so each one has to be in mise.lock.
It "pins the TFLint zip of each platform the action runs on"
tflint_zips() {
  sed -n -E 's|^url = ".*/(tflint_.*)"$|\1|p' "${ACTION_DIR}/mise.lock" | sort
}
When call tflint_zips
The output should equal "tflint_darwin_amd64.zip
tflint_darwin_arm64.zip
tflint_linux_amd64.zip
tflint_linux_arm64.zip
tflint_windows_amd64.zip"
End

# setup-tflint installs unverified when it gets no digest, so a file without one has to end the job.
# Each change below names a table or a field, never a value: Renovate updates the values.
Describe "fails before writing an output"
Parameters
"a tool's table is missing" 's/^\[\[tools\.tflint\]\]$/[[tools.other]]/' tflint
"a zip has no checksum" '/^\[tools\.terraform\."platforms\.linux-x64"\]$/,/^url/{/^checksum/d;}' terraform
"a checksum is not a SHA-256" '/^\[tools\.terraform\."platforms\.linux-x64"\]$/,/^url/s/"sha256:/"blake3:/' terraform
"a version is not a release" 's/^version = ".*"$/version = "latest"/' terraform
End

It "when $1"
sed -E "$2" "${ACTION_DIR}/mise.lock" >"${RUNNER_TEMP}/changed.lock"
When call read_pins "${RUNNER_TEMP}/changed.lock"
The status should be failure
The output should equal "::error::mise.lock does not pin a version and a SHA-256 for each $3 zip"
The contents of file "$GITHUB_OUTPUT" should equal ""
End
End
End

# The Install Terraform step is shell, run here with spec_helper.sh's stand-in install_tool.py, so
# nothing is downloaded.
Describe "Install Terraform"
STEP="Install Terraform"
PLATFORMS="Linux/X64 Linux/ARM64 macOS/X64 macOS/ARM64 Windows/X64"
BeforeEach 'stand_in_install_tool'

pinned_terraform() {
  pins_output terraform-version
}

# run_install OS ARCH [REQUESTED]: run the step as a runner with RUNNER_OS OS and RUNNER_ARCH
# ARCH would, for the terraform-version REQUESTED, empty by default.
run_install() {
  RUNNER_OS="$1" RUNNER_ARCH="$2" ACTION_PATH="$STUB_DIR" REQUESTED_VERSION="${3:-}" \
    PINNED_VERSION="$(pinned_terraform)" PINNED_SUMS="$(pins_output terraform-sums)" \
    sh -c "$(step_value "$ACTION_DIR" "$STEP" run)"
}

# Each zip name the step fetches on some supported platform, sorted.
fetched_on_every_platform() {
  for platform in $PLATFORMS; do
    run_install "${platform%/*}" "${platform#*/}" || return 1
  done
  sed -n 's|^download https://releases\.hashicorp\.com/[^ ]*/\([^/ ]*\) .*|\1|p' "$CALLS" | sort -u
}

# calls_on OS ARCH [REQUESTED]: the step's calls.
calls_on() {
  run_install "$@" >/dev/null || return 1
  recorded_calls
}

# The zips mise.lock pins, sorted.
pinned_zips() {
  pins_output terraform-sums | awk '{ print $2 }' | sort -u
}

It "pins in mise.lock exactly the zips the supported platforms fetch"
When call fetched_on_every_platform
The status should be success
The output should equal "$(pinned_zips)"
End

Describe "for the pinned version"
Parameters
# terraform-version, runner OS, runner architecture, the release's name for that platform, the binary
"" Linux X64 linux_amd64 terraform
"" Linux ARM64 linux_arm64 terraform
"" macOS X64 darwin_amd64 terraform
"" macOS ARM64 darwin_arm64 terraform
"" Windows X64 windows_amd64 terraform.exe
"pinned" Linux X64 linux_amd64 terraform
"v-pinned" Linux X64 linux_amd64 terraform
End

It "installs the $4 zip, asked for as '$1', from the pinned release, without the zip, in a new directory it puts on PATH"
version=$(pinned_terraform)
case "$1" in pinned) requested="$version" ;; v-pinned) requested="v${version}" ;; *) requested="" ;; esac
zip="terraform_${version}_$4.zip"
download="download https://releases.hashicorp.com/terraform/${version}/${zip} TOOLS/${zip}"
install="install TOOLS/tools.sha256 TOOLS/${zip} $5 TOOLS"
When call calls_on "$2" "$3" "$requested"
The status should be success
The output should equal "$(printf '%s\n' "$download" "$install")"
Assert test "$(path_dir_listing)" = "$5"
The contents of file "$GITHUB_OUTPUT" should equal ""
End
End

Describe "for a version the caller names"
Parameters
latest
1.9.0
v1.9.0
1.18.0-rc1
End

It "downloads nothing for $1, and names it for setup-terraform"
When call run_install Linux X64 "$1"
The status should be success
The output should equal ""
Assert test ! -s "$CALLS"
Assert test ! -s "$GITHUB_PATH"
The contents of file "$GITHUB_OUTPUT" should equal "unpinned=$1"
End
End

It "fails on a platform it pins no Terraform for, before downloading anything"
When call run_install Linux ARM
The status should be failure
The output should equal "::error::terraform-lint-fix pins no Terraform binary for ARM on Linux"
Assert test ! -s "$CALLS"
Assert test ! -s "$GITHUB_PATH"
End

# setup-tflint would fetch tflint_windows_arm64.zip, which no TFLint release publishes.
Describe "on ARM64 Windows"
Parameters
""
1.9.0
End

It "fails for the terraform-version '$1' before installing anything, as TFLint has no build there"
When call run_install Windows ARM64 "$1"
The status should be failure
The output should equal "::error::terraform-lint-fix does not run on ARM64 Windows, which TFLint publishes no build for"
Assert test ! -s "$CALLS"
Assert test ! -s "$GITHUB_PATH"
The contents of file "$GITHUB_OUTPUT" should equal ""
End
End

Describe "when install_tool.py fails"
Parameters
download
install
End

It "fails at the $1, and puts nothing on PATH"
FAIL="$1"
When call run_install Linux X64
The status should be failure
The output should include "::error::$1 failed"
Assert test ! -s "$GITHUB_PATH"
End
End
End

# setup-terraform runs only for the version Install Terraform left to it, and installs that one.
It "sets up only a version the caller names, through setup-terraform"
When call step_value "$ACTION_DIR" "Setup Terraform" if
The output should equal "steps.install-terraform.outputs.unpinned != ''"
The contents of file "${ACTION_DIR}/action.yml" should include \
  'terraform_version: ${{ steps.install-terraform.outputs.unpinned }}'
End

It "sets up the pinned TFLint unless the caller names one"
The contents of file "${ACTION_DIR}/action.yml" should include \
  "tflint_version: \${{ inputs.tflint-version || format('v{0}', steps.pins.outputs.tflint-version) }}"
End

# setup-tflint refuses a zip whose SHA-256 is none of the checksums it gets. Only the pinned
# version has digests here, spelled with or without its v; a version the caller names gets none,
# and installs unverified.
It "checks the pinned TFLint's zip against the digests it pins, and only that version"
version="steps.pins.outputs.tflint-version"
pinned="inputs.tflint-version == '' || inputs.tflint-version == $version"
pinned="$pinned || inputs.tflint-version == format('v{0}', $version)"
When call step_value "$ACTION_DIR" "Setup TFLint" with.checksums
The output should equal "\${{ ($pinned) && steps.pins.outputs.tflint-digests || '' }}"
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
