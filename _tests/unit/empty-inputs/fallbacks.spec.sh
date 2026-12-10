#!/usr/bin/env shellspec
# Static guard: an empty input means its default.
#
# The runner applies a default only when the caller leaves the input out; a caller that passes
# an empty string, as a reusable workflow does with an unset input of its own, gets the empty
# string, and validate.py takes it as unset. find_missing_fallbacks.py reports each reference
# to an input with a default that does not fall back to that default, unless validate.py
# refuses an empty value for the input.

Describe "empty inputs"
SCANNER="${PROJECT_ROOT}/_tests/unit/empty-inputs/find_missing_fallbacks.py"

before() {
  FIXTURE=$(mktemp -d)
}
BeforeEach 'before'

after() {
  rm -rf "${FIXTURE}"
}
AfterEach 'after'

# Scans an action file made of the given lines, with no validate.py beside it.
scan_file() {
  printf '%s\n' "$@" >"${FIXTURE}/action.yml"
  _harness_python "$SCANNER" "${FIXTURE}/action.yml"
}

# An action with one input, mode, defaulting to check, and one step reading it as given.
MODE_INPUT=('inputs:' '  mode:' '    default: check' 'runs:' '  steps:')

It "fall back to their default wherever an action reads them"
When call _harness_python "$SCANNER" "$PROJECT_ROOT"/*/action.yml "$PROJECT_ROOT"/.github/actions/*/action.yml
The status should be success
The output should equal ""
End

Describe "the scanner"
It "reports a reference with no fallback, at the line of its value"
When call scan_file "${MODE_INPUT[@]}" '    - shell: sh' '      env:' '        MODE: ${{ inputs.mode }}'
The status should be failure
The output should equal "${FIXTURE}/action.yml:8: inputs.mode has no fallback to its default 'check'"
End

It "reports a comparison that reads an empty value as another value"
When call scan_file "${MODE_INPUT[@]}" "    - if: inputs.mode == 'fix'" '      shell: sh' '      run: echo fix'
The status should be failure
The output should include "inputs.mode has no fallback"
End

It "reports a fallback to another value than the default"
When call scan_file "${MODE_INPUT[@]}" '    - shell: sh' '      env:' "        MODE: \${{ inputs.mode || 'fix' }}"
The status should be failure
The output should include "inputs.mode has no fallback to its default 'check'"
End

It "reports a reference in an output's value"
When call scan_file "${MODE_INPUT[@]}" '    - shell: sh' '      run: "true"' 'outputs:' '  mode:' '    value: ${{ inputs.mode }}'
The status should be failure
The output should include "action.yml:10: inputs.mode"
End

It "accepts a fallback to the default, in any expression"
When call scan_file "${MODE_INPUT[@]}" '    - shell: sh' '      env:' "        MODE: \${{ inputs.mode || 'check' }}" \
  "    - if: (inputs.mode || 'check') == 'fix'" '      shell: sh' '      run: echo fix'
The status should be success
The output should equal ""
End

It "takes a default that is a whole expression as the expression"
When call scan_file 'inputs:' '  version:' '    default: ${{ github.event.release.tag_name }}' 'runs:' '  steps:' \
  '    - shell: sh' '      env:' '        VERSION: ${{ inputs.version || github.event.release.tag_name }}' \
  '        RAW: ${{ inputs.version }}'
The status should be failure
The output should equal "${FIXTURE}/action.yml:9: inputs.version has no fallback to its default '\${{ github.event.release.tag_name }}'"
End

It "lets the step that runs validate.py pass a literal default's input as given, which validate.py takes as unset"
When call scan_file "${MODE_INPUT[@]}" '    - shell: sh' '      env:' '        INPUT_MODE: ${{ inputs.mode }}' '      run: |' \
  '        python3 validate.py'
The status should be success
The output should equal ""
End

It "checks every other value in the step that runs validate.py"
When call scan_file "${MODE_INPUT[@]}" '    - shell: sh' '      env:' '        INPUT_MODE: ${{ inputs.mode }}' \
  '        MODE: ${{ inputs.mode }}' '        INPUT_OTHER: ${{ inputs.mode }}' '      run: |' '        python3 validate.py'
The status should be failure
The output should equal "${FIXTURE}/action.yml:9: inputs.mode has no fallback to its default 'check'
${FIXTURE}/action.yml:10: inputs.mode has no fallback to its default 'check'"
End

It "checks the step that runs validate.py for a default that is an expression, which validate.py must check"
When call scan_file 'inputs:' '  version:' '    default: ${{ github.event.release.tag_name }}' 'runs:' '  steps:' \
  '    - shell: sh' '      env:' '        INPUT_VERSION: ${{ inputs.version }}' '      run: |' '        python3 validate.py'
The status should be failure
The output should equal "${FIXTURE}/action.yml:8: inputs.version has no fallback to its default '\${{ github.event.release.tag_name }}'"
End

It "takes a quote in a default as the doubled quote of an expression's string"
When call scan_file 'inputs:' '  mode:' "    default: \"it's\"" 'runs:' '  steps:' '    - shell: sh' '      env:' \
  "        MODE: \${{ inputs.mode || 'it''s' }}" "        UNDOUBLED: \${{ inputs.mode || 'it's' }}"
The status should be failure
The output should equal "${FIXTURE}/action.yml:9: inputs.mode has no fallback to its default \"it's\""
End

It "does not check an input with no default, or an empty one"
When call scan_file 'inputs:' '  token:' "    default: ''" '  name:' '    required: false' 'runs:' '  steps:' \
  '    - shell: sh' '      env:' '        TOKEN: ${{ inputs.token }}' '        NAME: ${{ inputs.name }}'
The status should be success
The output should equal ""
End

It "does not mistake a longer input name for the one with a default"
When call scan_file "${MODE_INPUT[@]}" '    - shell: sh' '      env:' '        MODE: ${{ inputs.mode-extra }}'
The status should be success
The output should equal ""
End

# validate.py beside the action, writing what a generated one writes: mode refuses an empty
# value, name lets it through, and the required token is missing.
write_validator() {
  cat >"${FIXTURE}/validate.py" <<'PY'
import os
import sys

print("::error::fixture: token: required input is missing")
if os.environ.get("INPUT_MODE") == "":
    print("::error::fixture: mode: must not be empty")
sys.exit(1)
PY
}

It "does not check an input whose validate.py refuses an empty value"
write_validator
When call scan_file 'inputs:' '  mode:' '    default: check' '  name:' '    default: app' 'runs:' '  steps:' \
  '    - shell: sh' '      env:' '        MODE: ${{ inputs.mode }}' '        NAME: ${{ inputs.name }}'
The status should be failure
The output should equal "${FIXTURE}/action.yml:11: inputs.name has no fallback to its default 'app'"
End
End
End
