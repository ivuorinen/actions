#!/usr/bin/env shellspec
# pr-lint activates pinned package managers for repositories that declare none. The corepack
# mock matches only the exact spec, so a floating one exits 127 and fails the example.

Describe "pr-lint tool pins"
ACTION_DIR="${PROJECT_ROOT}/pr-lint"

before() {
  shellspec_setup_test_env "pr-lint-pins-$$"
  harness_reset
  mock_command corepack "enable" ""
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "pr-lint-pins-$$"
  harness_reset
}
AfterEach 'after'

It "prepares the pinned pnpm"
use_package_manager pnpm
mock_command corepack "prepare pnpm@$(pinned_version pr-lint PNPM_VERSION) --activate" ""
When call run_step "${ACTION_DIR}" "install-pm"
The status should be success
The stdout should include "using detected package manager: pnpm"
End

It "prepares the pinned Yarn"
use_package_manager yarn
mock_command corepack "prepare yarn@$(pinned_version pr-lint YARN_VERSION) --activate" ""
When call run_step "${ACTION_DIR}" "install-pm"
The status should be success
The stdout should include "using detected package manager: yarn"
End

It "sets up the pinned Bun"
The contents of file "${ACTION_DIR}/action.yml" should include 'bun-version: ${{ env.BUN_VERSION }}'
End

# Composer 2.3 and later need PHP 7.2.5; the 2.2 LTS line still runs on older PHP.
Describe "choosing Composer for the PHP version"
Parameters
"5.6" "COMPOSER_LTS_VERSION"
"7.1" "COMPOSER_LTS_VERSION"
"7.2" "COMPOSER_TOOL_VERSION"
"8.4" "COMPOSER_TOOL_VERSION"
End

It "picks $2 for PHP $1"
printf '%s\n' "$1" >.php-version
When call run_step "${ACTION_DIR}" "php-version"
The status should be success
The stderr should include "Found PHP version in .php-version: $1"
Assert expect_output composer-version "$(pinned_version pr-lint "$2")"
Assert expect_output composer-sha256 "$(pinned_version pr-lint "${2%_VERSION}_SHA256")"
End
End

# The Composer choice sees only validated versions, so it needs no case for a bare major.
It "takes no bare major, so PHP 5 falls back to the default version and its Composer"
printf '%s\n' "5" >.php-version
When call run_step "${ACTION_DIR}" "php-version"
The status should be success
The stderr should not include "Found PHP version in .php-version"
Assert expect_output detected-version "$(pinned_version pr-lint DEFAULT_VERSION)"
Assert expect_output composer-version "$(pinned_version pr-lint COMPOSER_TOOL_VERSION)"
End

It "sets up the Composer the detect step chose, checked against its digest"
The contents of file "${ACTION_DIR}/action.yml" should include \
  'tools: composer:${{ steps.php-version.outputs.composer-version }}@sha256:${{ steps.php-version.outputs.composer-sha256 }}'
End

# setup-php refuses a composer.phar whose SHA-256 is not the one pinned with its version.
Describe "the Composer digest pinned with"
Parameters
COMPOSER_TOOL_VERSION
COMPOSER_LTS_VERSION
End

It "$1 is a SHA-256"
sha256_of() {
  pinned_version pr-lint "${1%_VERSION}_SHA256" | grep -E -x '[0-9a-f]{64}'
}
When call sha256_of "$1"
The status should be success
The output should be present
End

It "$1 belongs to that version"
When call digest_pin_version pr-lint "${1%_VERSION}_SHA256"
The output should equal "$(pinned_version pr-lint "$1")"
End
End
End
