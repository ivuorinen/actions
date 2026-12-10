#!/usr/bin/env shellspec
# Composer lock files in php-tests and pr-lint. Composer installs the versions composer.lock
# records, and with none resolves composer.json's constraints at each install, so each action
# warns when the repository root has no composer.lock: php-tests always, and pr-lint when it
# finds composer.json, the file it installs PHP dependencies for.

Describe "Composer lock files"
WARNING="::warning::No composer.lock: Composer resolves package versions at each install. Commit composer.lock to pin them."

before() {
  shellspec_setup_test_env "lock-files-composer-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "lock-files-composer-$$"
  harness_reset
}
AfterEach 'after'

Describe "php-tests"
It "warns when composer.lock is missing"
When call run_step "${PROJECT_ROOT}/php-tests" "composer-lock"
The status should be success
The output should equal "$WARNING"
End

It "does not warn when composer.lock exists"
touch composer.lock
When call run_step "${PROJECT_ROOT}/php-tests" "composer-lock"
The status should be success
The output should equal ""
End

It "says so in the composer-args description"
When call yq -r '.inputs["composer-args"].description' "${PROJECT_ROOT}/php-tests/action.yml"
The output should include "Without a composer.lock, Composer resolves package versions at each install, and the action warns."
End
End

Describe "pr-lint"
It "finds composer.json and warns when composer.lock is missing"
printf '{}\n' >composer.json
When call run_step "${PROJECT_ROOT}/pr-lint" "detect-php"
The status should be success
The output should equal "$WARNING"
Assert expect_output found true
End

It "finds composer.json and does not warn when composer.lock exists"
printf '{}\n' >composer.json
touch composer.lock
When call run_step "${PROJECT_ROOT}/pr-lint" "detect-php"
The status should be success
The output should equal ""
Assert expect_output found true
End

It "neither finds PHP nor warns without composer.json"
When call run_step "${PROJECT_ROOT}/pr-lint" "detect-php"
The status should be success
The output should equal ""
The contents of file "$GITHUB_OUTPUT" should equal ""
End

It "says so in the action's description"
When call yq -r '.description' "${PROJECT_ROOT}/pr-lint/action.yml"
The output should include "In a PHP repository without a composer.lock, Composer resolves package versions at each install, and the action warns."
End
End
End
