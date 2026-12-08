#!/usr/bin/env shellspec
# Behavior tests for the remaining steps that post-process text with sed, run through the
# real steps. See detection.spec.sh for why they run on GNU tools at all: they pin what a
# pattern matches, so a rewrite that turns a literal into an operator fails here.

Describe "steps that post-process text with sed"
before() {
  shellspec_setup_test_env "posix-shell-sed-steps-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "posix-shell-sed-steps-$$"
  harness_reset
}
AfterEach 'after'

Describe "docker-build"
ACTION_DIR="${PROJECT_ROOT}/docker-build"

# docker buildx inspect, as Buildx v0.39.1 prints it: a Platforms line per node, items
# separated by ", ", and * on a platform the builder was created for.
INSPECT_OUTPUT="Name:          builder
Driver:        docker-container

Nodes:
Name:             builder0
Endpoint:         unix:///var/run/docker.sock
Status:           running
BuildKit version: v0.34.2
Platforms:        linux/arm64*, linux/amd64*, linux/amd64/v2, linux/386

Name:             builder1
Endpoint:         unix:///var/run/docker.sock
Status:           running
Platforms:        linux/arm/v7, linux/arm64, windows/amd64"

It "lists each Linux platform of every node once, without its * or the separators"
export INPUT_AUTO_DETECT_PLATFORMS="true"
mock_command docker "buildx inspect" "$INSPECT_OUTPUT"

When call run_step "${ACTION_DIR}" "detect-platforms"
The status should be success
The stdout should include "Detected platforms"
Assert expect_output platforms "linux/386,linux/amd64,linux/amd64/v2,linux/arm/v7,linux/arm64"
End

# The list reaches the log and the build step, so a name of any other form is left out: dash's
# echo would turn the \n below into a line break, and the line after it into a command.
It "keeps only names of the form linux/arch or linux/arch/variant"
export INPUT_AUTO_DETECT_PLATFORMS="true"
mock_command docker "buildx inspect" 'Name:          builder
Platforms:        linux/amd64*, linux/x\n::warning::y, linux/a:b, linux/a/b/c, linux/arm64#x, linux/Arm64'

When call run_step "${ACTION_DIR}" "detect-platforms"
The status should be success
The stdout should include "Detected platforms"
The stdout should not include "::warning::"
Assert expect_output platforms "linux/amd64"
End

no_utf8_locale() {
  ! locale -a 2>/dev/null | grep -qiE '^en_US\.utf-?8$'
}

# POSIX leaves a range such as a-z unspecified outside the C locale, and in en_US.UTF-8 GNU
# sed's [a-z] also matches letters such as é, which a self-hosted runner's locale would let in.
It "keeps the names to ASCII in a UTF-8 locale too"
Skip if "en_US.UTF-8 is not installed" no_utf8_locale
export LC_ALL="en_US.UTF-8"
export INPUT_AUTO_DETECT_PLATFORMS="true"
mock_command docker "buildx inspect" 'Name:          builder
Platforms:        linux/amd64, linux/aé, linux/ａrm64'

When call run_step "${ACTION_DIR}" "detect-platforms"
The status should be success
The stdout should include "Detected platforms"
Assert expect_output platforms "linux/amd64"
End

It "uses architectures when the builder lists no platform"
export INPUT_AUTO_DETECT_PLATFORMS="true"
export INPUT_ARCHITECTURES="linux/amd64,linux/arm64"
mock_command docker "buildx inspect" "Name:          builder
Driver:        docker-container"

When call run_step "${ACTION_DIR}" "detect-platforms"
The status should be success
The stdout should include "Using default platforms (detection failed)"
Assert expect_output platforms "linux/amd64,linux/arm64"
End

# The registry cache reference is normalized inside the build step, so its cases live in
# _tests/unit/docker-build/behavior.spec.sh, which sets up that step's inputs and mocks.
End

Describe "php-tests composer version"
detect_with() {
  mock_command composer "--no-plugins --version" "$1"
  run_step "${PROJECT_ROOT}/php-tests" "composer-version"
}

# Parameters applies to every later example in this block, so the single example comes first.
It "fails on a version it cannot read"
When call detect_with "Composer 2.8"
The status should be failure
The stdout should include "Failed to detect Composer version"
End

Parameters
"Composer version 2.8.1 2024-10-04 11:31:01" "2.8.1"
"Composer version 2.9.0-RC1 2025-01-01 00:00:00" "2.9.0"
"Composer version 2.8.1+build" "2.8.1"
"PHP Composer version 12.34.56" "12.34.56"
End

It "reads $2 from: $1"
When call detect_with "$1"
The status should be success
The stdout should include "Detected Composer version: $2"
Assert expect_output version "$2"
End
End

Describe "prettier-lint files_checked"
check_pattern() {
  mkdir -p src
  : >a.js
  : >b.ts
  : >src/c.md
  export INPUT_FILE_PATTERN="$1"
  export INPUT_FAIL_ON_ERROR="false"
  export INPUT_CACHE="false"
  export INPUT_CONFIG_FILE=".prettierrc"
  export HARNESS_STEP_OUTPUTS='{"ensure-prettier":{"outputs":{"command":"npx --no-install prettier","bin":""}}}'
  mock_command npx "--no-install prettier --check *" ""
  run_step "${PROJECT_ROOT}/prettier-lint" "check"
}

# files_checked counts the files whose extension the pattern names, anywhere in the tree.
# Prettier lists the files it checks only in its debug log, so the count does not apply the
# pattern's directories: {a,b}/*.{js} counts the a.js at the root. These rows pin which
# extensions the sed reads from each pattern.
Parameters
"**/*.{js,ts}" 2
"**/*.{js,ts,md}" 3
"src/**/*.{md}" 1
"{a,b}/*.{js}" 1
"**/*.js" 1
"src/**/*.md" 1
"*.py" 0
End

It "counts $2 files by extension for $1"
When call check_pattern "$1"
The status should be success
The stdout should include "Prettier check completed"
Assert expect_output files_checked "$2"
End
End
End
