#!/usr/bin/env shellspec
# Tests for the Install Bun step each action that installs a repository's dependencies with Bun
# runs. The step is shell, run here with spec_helper.sh's stand-in install_tool.py, so nothing is
# downloaded.

Describe "Install Bun"
STEP="Install Bun"
PLATFORMS="Linux/X64 Linux/ARM64 macOS/X64 macOS/ARM64 Windows/X64 Windows/ARM64"

before() {
  shellspec_setup_test_env "bun-install-$$"
  stand_in_install_tool
}
BeforeEach 'before'

after() {
  unset CALLS STUB_DIR FAIL FAIL_ARCHIVE
  shellspec_cleanup_test_env "bun-install-$$"
}
AfterEach 'after'

# run_install ACTION OS ARCH: run ACTION's step as a runner with RUNNER_OS OS and RUNNER_ARCH ARCH
# would, at the version the step pins.
run_install() {
  RUNNER_OS="$2" RUNNER_ARCH="$3" ACTION_PATH="$STUB_DIR" BUN_VERSION="$(pinned_version "$1" BUN_VERSION)" \
    sh -c "$(step_value "${PROJECT_ROOT}/$1" "$STEP" run)"
}

# The name each zip was saved under, one per line: the name tools.sha256 pins it under.
saved() {
  awk '$1 == "download" { n = split($3, part, "/"); print part[n] }' "$CALLS"
}

# saved_on_every_platform ACTION: each name ACTION's step saves a zip under on some supported
# platform, sorted.
saved_on_every_platform() {
  for platform in $PLATFORMS; do
    run_install "$1" "${platform%/*}" "${platform#*/}" || return 1
  done
  saved | sort -u
}

# calls_on OS ARCH: eslint-lint's step's calls on that platform.
calls_on() {
  run_install eslint-lint "$1" "$2" >/dev/null || return 1
  recorded_calls
}

# The actions that install a repository's dependencies with Bun. eslint-lint is the one the others
# are compared with.
Describe "in each action"
Parameters
eslint-lint
npm-publish
npm-semantic-release
pr-lint
prettier-lint
End

It "runs in $1 only when the repository uses Bun"
When call step_value "${PROJECT_ROOT}/$1" "$STEP" if
The output should include "steps.detect-pm.outputs.package-manager == 'bun'"
End

It "is in $1 the same step as in eslint-lint, at the same version"
When call step_value "${PROJECT_ROOT}/$1" "$STEP" run
The output should equal "$(step_value "${PROJECT_ROOT}/eslint-lint" "$STEP" run)"
Assert test "$(step_value "${PROJECT_ROOT}/$1" "$STEP" env)" = "$(step_value "${PROJECT_ROOT}/eslint-lint" "$STEP" env)"
End

It "pins in $1's tools.sha256 the digests eslint-lint's does"
When call cmp "${PROJECT_ROOT}/$1/tools.sha256" "${PROJECT_ROOT}/eslint-lint/tools.sha256"
The status should be success
End

It "pins in $1's tools.sha256 exactly the zips the supported platforms fetch"
When call saved_on_every_platform "$1"
The status should be success
The output should equal "$(pinned_archives "$1")"
End

It "pins each zip in $1's tools.sha256 once, with its own 64-character SHA-256, in sha256sum format"
When call malformed_pins "$1"
The output should equal ""
End

# Renovate bumps the version through its comment; the tools.sha256 example above then fails
# until the new release's digests are pinned.
It "lets Renovate bump $1's Bun version"
When call pinned_version "$1" BUN_VERSION
The output should match pattern "[0-9]*.[0-9]*.[0-9]*"
The contents of file "${PROJECT_ROOT}/$1/action.yml" should include "# renovate: datasource=github-releases depName=oven-sh/bun"
End
End

It "leaves setup-bun out of every action"
When call grep -l -F "oven-sh/setup-bun" "${PROJECT_ROOT}"/*/action.yml
The status should be failure
End

Describe "on each platform"
Parameters
# runner OS, runner architecture, the release's name for that platform, the binary's name
Linux X64 linux-x64-baseline bun
Linux ARM64 linux-aarch64 bun
macOS X64 darwin-x64-baseline bun
macOS ARM64 darwin-aarch64 bun
Windows X64 windows-x64-baseline bun.exe
Windows ARM64 windows-aarch64 bun.exe
End

It "installs Bun's $3 build on $1 $2 from the pinned release, with bunx and no zip, in a new directory it puts on PATH"
version=$(pinned_version eslint-lint BUN_VERSION)
download="download https://github.com/oven-sh/bun/releases/download/bun-v${version}/bun-$3.zip TOOLS/bun-v${version}-$3.zip"
install="install ${STUB_DIR}/tools.sha256 TOOLS/bun-v${version}-$3.zip bun-$3/$4 TOOLS"
bunx="bunx${4#bun}"
When call calls_on "$1" "$2"
The status should be success
The output should equal "$(printf '%s\n' "$download" "$install")"
Assert test "$(path_dir_listing)" = "$(lines "$4" "$bunx")"
Assert test "$(readlink "$(cat "$GITHUB_PATH")/$bunx")" = "$(cat "$GITHUB_PATH")/$4"
End
End

It "fails on a platform it pins no Bun for, before downloading anything"
When call run_install eslint-lint Linux ARM
The status should be failure
The output should equal "::error::This action pins no Bun binary for ARM on Linux"
Assert test ! -s "$CALLS"
Assert test ! -s "$GITHUB_PATH"
End

Describe "when install_tool.py fails"
Parameters
download
install
End

It "fails at the $1, and puts nothing on PATH"
FAIL="$1"
When call run_install eslint-lint Linux X64
The status should be failure
The output should include "::error::$1 failed"
Assert test ! -s "$GITHUB_PATH"
End
End
End
