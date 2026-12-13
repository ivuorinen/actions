#!/usr/bin/env shellspec
# requirements.lock.txt holds flake8 and autopep8 for the Python version its header's
# --python-version names and later ones. The step after detection lifts an older version
# to that one, so setup-python never sets up a Python the lock cannot install on. The
# versions below are taken from the header, so they keep their meaning when it moves.

Describe "python-lint-fix Python floor"
ACTION_DIR="${PROJECT_ROOT}/python-lint-fix"
FLOOR=$(grep -oE -- '--python-version=[0-9]+\.[0-9]+' "${ACTION_DIR}/requirements.lock.txt" | cut -d= -f2)
FLOOR_MINOR=${FLOOR#*.}

before() {
  shellspec_setup_test_env "python-floor-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "python-floor-$$"
  harness_reset
}
AfterEach 'after'

# run_floor <detected version> [action directory]
run_floor() {
  export HARNESS_STEP_OUTPUTS="{\"python-version\":{\"outputs\":{\"detected-version\":\"$1\"}}}"
  run_step "${2:-$ACTION_DIR}" python-floor
}

It "reads a Python 3 floor from the lock's header"
The value "$FLOOR" should match pattern '3.[0-9]*'
End

Describe "a version older than the floor"
It "lifts the minor below it, with a notice"
When call run_floor "3.$((FLOOR_MINOR - 1))"
The status should be success
The stdout should include "::notice::Python 3.$((FLOOR_MINOR - 1)) is older than ${FLOOR}"
Assert expect_output version "$FLOOR"
End

It "lifts a patch release of an older minor"
When call run_floor "3.$((FLOOR_MINOR - 1)).4"
The status should be success
The stdout should include "::notice::Python 3.$((FLOOR_MINOR - 1)).4 is older than ${FLOOR}"
Assert expect_output version "$FLOOR"
End

It "lifts an older free-threaded dev build"
When call run_floor "3.$((FLOOR_MINOR - 2))t-dev"
The status should be success
The stdout should include "::notice::Python 3.$((FLOOR_MINOR - 2))t-dev is older than ${FLOOR}"
Assert expect_output version "$FLOOR"
End

It "lifts an older major"
When call run_floor "2.7.18"
The status should be success
The stdout should include "::notice::Python 2.7.18 is older than ${FLOOR}"
Assert expect_output version "$FLOOR"
End
End

Describe "a version at or above the floor"
It "keeps the floor itself, without a notice"
When call run_floor "$FLOOR"
The status should be success
The stdout should not include "::notice::"
Assert expect_output version "$FLOOR"
End

It "keeps a newer dev build"
When call run_floor "3.$((FLOOR_MINOR + 2))-dev"
The status should be success
The stdout should not include "::notice::"
Assert expect_output version "3.$((FLOOR_MINOR + 2))-dev"
End

It "keeps an x-range, which resolves to the newest release"
When call run_floor "3.x"
The status should be success
The stdout should not include "::notice::"
Assert expect_output version "3.x"
End

It "keeps a newer major"
When call run_floor "4.0"
The status should be success
Assert expect_output version "4.0"
End
End

It "fails when the lock's header names no Python version"
copy="${SHELLSPEC_TEST_TEMP_DIR}/python-lint-fix"
mkdir -p "$copy"
cp "${ACTION_DIR}/action.yml" "$copy/action.yml"
grep -v -- '--python-version' "${ACTION_DIR}/requirements.lock.txt" >"$copy/requirements.lock.txt"
When call run_floor "3.9" "$copy"
The status should be failure
The stdout should include "::error::requirements.lock.txt names no --python-version in its header"
End

It "sets Python up with the version the floor step gives"
When call grep -F 'python-version: ${{ steps.python-floor.outputs.version }}' "${ACTION_DIR}/action.yml"
The status should be success
The stdout should include "steps.python-floor.outputs.version"
End
End
