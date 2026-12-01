#!/usr/bin/env shellspec
# Tests for security-scan/fence_output.sh, which runs a command with its output between
# ::stop-commands::<token> and ::<token>::, where the runner reads no workflow command.
# biome-lint ships the same file, and its tool-pins spec checks that it is unchanged.

Describe "security-scan fence_output.sh"
FENCE="${PROJECT_ROOT}/security-scan/fence_output.sh"

before() {
  shellspec_setup_test_env "security-scan-fence-output-$$"
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "security-scan-fence-output-$$"
}
AfterEach 'after'

fence() {
  sh "$FENCE" "$@"
}

# fence_with_od OD_OUTPUT COMMAND...: run the script with an od that prints OD_OUTPUT.
fence_with_od() {
  mkdir -p bin
  printf '%s\n' "$1" >od-output
  printf '#!/bin/sh\ncat "%s"\n' "${PWD}/od-output" >bin/od
  chmod +x bin/od
  shift
  PATH="${PWD}/bin:${PATH}" sh "$FENCE" "$@"
}

# True when the subject opens its fences with as many tokens as it has fences.
distinct_tokens() {
  [ "$(printf '%s\n' "$SHELLSPEC_SUBJECT" | grep '^::stop-commands::' | sort -u | wc -l)" -eq "$1" ]
}

It "prints the command's stdout and stderr, in order, on stdout inside one fence"
When call fence sh -c 'echo one; echo two >&2; echo three'
The status should be success
The line 1 of stdout should start with "::stop-commands::"
The line 2 of stdout should equal "one"
The line 3 of stdout should equal "two"
The line 4 of stdout should equal "three"
The stderr should equal ""
The stdout should satisfy no_workflow_command
End

It "keeps a workflow command in the output inside the fence"
When call fence printf '%s\n' 'a' '::error::forged'
The status should be success
The stdout should include "::error::forged"
The stdout should satisfy no_workflow_command
End

# The closing line would otherwise end the output's last line, and leave the fence open.
It "closes the fence on a line of its own after output with no line ending"
When call fence printf 'a\n::warning::forged'
The status should be success
The stdout should include "::warning::forged"
The stdout should satisfy no_workflow_command
End

It "closes the fence on a line of its own after output that ends with a carriage return"
When call fence printf 'a\r::warning::forged\r'
The status should be success
The stdout should include "::warning::forged"
The stdout should satisfy no_workflow_command
End

It "exits with the command's exit status"
When call fence sh -c 'echo failed; exit 3'
The status should equal 3
The stdout should include "failed"
The stdout should satisfy no_workflow_command
End

It "fences each run with a token of its own"
fence_twice() {
  fence true
  fence true
}
When call fence_twice
The status should be success
The stdout should satisfy distinct_tokens 2
The stdout should satisfy no_workflow_command
End

# A token that is short, or not hex digits, is one the output could guess.
Parameters
"nothing" ""
"too few digits" " 0a 1b"
"other characters" " zz zz zz zz zz zz zz zz zz zz zz zz zz zz zz zz"
End

It "runs nothing when od prints $1 for the random token"
When call fence_with_od "$2" touch ran
The status should be failure
The stdout should equal ""
The stderr should equal "::error::could not read a random token to fence the output with"
The path ran should not be exist
End
End
