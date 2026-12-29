#!/usr/bin/env shellspec
# Unit tests for npm-publish action validation and logic
# Framework is automatically loaded via spec_helper.sh

Describe "npm-publish action"
ACTION_DIR="npm-publish"
ACTION_FILE="$ACTION_DIR/action.yml"

Context "when validating registry-url input"
It "accepts valid https registry URL"
When call validate_input_python "npm-publish" "registry-url" "https://registry.npmjs.org/"
The status should be success
End

It "accepts https registry URL without trailing slash"
When call validate_input_python "npm-publish" "registry-url" "https://registry.npmjs.org"
The status should be success
End

It "accepts http registry URL on localhost"
When call validate_input_python "npm-publish" "registry-url" "http://localhost:4873"
The status should be success
End

It "accepts http registry URL on 127.0.0.1"
When call validate_input_python "npm-publish" "registry-url" "http://127.0.0.1:4873/"
The status should be success
End

It "accepts registry URL with path"
When call validate_input_python "npm-publish" "registry-url" "https://npm.example.com/registry/"
The status should be success
End

It "rejects http registry URL on a remote host"
When call validate_input_python "npm-publish" "registry-url" "http://registry.example.com/"
The status should be failure
End

It "rejects http registry URL on a host that starts with localhost"
When call validate_input_python "npm-publish" "registry-url" "http://localhost.evil.example"
The status should be failure
End

It "rejects http registry URL on a host that starts with 127.0.0.1"
When call validate_input_python "npm-publish" "registry-url" "http://127.0.0.1.evil.example"
The status should be failure
End

It "rejects registry URL with credentials"
When call validate_input_python "npm-publish" "registry-url" "https://user:pass@registry.example.com/"
The status should be failure
End

It "rejects registry URL with localhost as userinfo"
When call validate_input_python "npm-publish" "registry-url" "http://localhost@evil.example"
The status should be failure
End

It "rejects non-http(s) URL"
When call validate_input_python "npm-publish" "registry-url" "ftp://registry.example.com"
The status should be failure
End

It "rejects invalid URL format"
When call validate_input_python "npm-publish" "registry-url" "not-a-url"
The status should be failure
End
End

Context "when validating npm-token input"
It "accepts valid GitHub token format (exact length)"
When call validate_input_python "npm-publish" "npm-token" "ghp_123456789012345678901234567890123456"
The status should be success
End

It "accepts an npm_ token"
When call validate_input_python "npm-publish" "npm-token" "npm_1234567890123456789012345678901234567890"
The status should be success
End

It "accepts GitHub fine-grained token (exact length)"
When call validate_input_python "npm-publish" "npm-token" "github_pat_1234567890123456789012345678901234567890123456789012345678901234567890a"
The status should be success
End

It "accepts a token format it does not recognise"
# The registry owns its token format, so the check only refuses what breaks a sink.
When call validate_input_python "npm-publish" "npm-token" "some-registry-token-format"
The status should be success
End

It "rejects empty token"
When call validate_input_python "npm-publish" "npm-token" ""
The status should be failure
End

It "rejects token with command injection"
When call validate_input_python "npm-publish" "npm-token" "ghp_123456789012345678901234567890123456; rm -rf /"
The status should be failure
End

It "rejects a token containing a line break"
When call validate_input_python "npm-publish" "npm-token" "$(printf 'npm_abc\nsecond-line')"
The status should be failure
End
End

Context "when validating package-version input"
It "accepts a plain version"
When call validate_input_python "npm-publish" "package-version" "1.0.0"
The status should be success
End

It "accepts a v-prefixed release tag"
# The default is the release tag name, and the publish step strips the prefix.
When call validate_input_python "npm-publish" "package-version" "v1.0.0"
The status should be success
End

It "accepts a v-prefixed pre-release"
When call validate_input_python "npm-publish" "package-version" "v1.0.0-rc.1"
The status should be success
End

It "accepts a v-prefixed version with build metadata"
When call validate_input_python "npm-publish" "package-version" "v1.0.0+build"
The status should be success
End

It "rejects a partial version"
When call validate_input_python "npm-publish" "package-version" "v1.0"
The status should be failure
End

It "rejects a value that is not a version"
When call validate_input_python "npm-publish" "package-version" "not.a.version"
The status should be failure
End

# The publish step passes the prerelease's first identifier to npm as the dist-tag. npm reads
# --dry-run and -beta as options and then fails, but publishes under - and latest.
Describe "a prerelease that cannot name a dist-tag"
Parameters
"1.0.0---dry-run"
"1.0.0--beta.1"
"1.0.0--"
"v1.0.0-latest"
"1.0.0-latest.1+build"
End

It "rejects $1"
When call validate_input_python "npm-publish" "package-version" "$1"
The status should be failure
End
End
End

Context "when validating scope input"
It "accepts valid npm scope"
When call validate_input_python "npm-publish" "scope" "@myorg"
The status should be success
End

It "accepts scope with hyphens"
When call validate_input_python "npm-publish" "scope" "@my-organization"
The status should be success
End

It "accepts scope with numbers"
When call validate_input_python "npm-publish" "scope" "@myorg123"
The status should be success
End

It "rejects scope without @ prefix"
When call validate_input_python "npm-publish" "scope" "myorg"
The status should be failure
End

It "rejects scope with invalid characters"
When call validate_input_python "npm-publish" "scope" "@my_org!"
The status should be failure
End

It "rejects scope with command injection"
When call validate_input_python "npm-publish" "scope" "@myorg; rm -rf /"
The status should be failure
End
End

Context "when checking action.yml structure"
It "has valid YAML syntax"
When call validate_action_yml_quiet "$ACTION_FILE"
The status should be success
End

It "has correct action name"
name=$(get_action_name "$ACTION_FILE")
When call echo "$name"
The output should equal "Publish to NPM"
End

It "defines expected inputs"
When call get_action_inputs "$ACTION_FILE"
The output should include "npm-token"
The output should include "registry-url"
End

It "defines expected outputs"
When call get_action_outputs "$ACTION_FILE"
The output should include "registry-url"
The output should include "scope"
The output should include "package-version"
End
End

Context "when testing input requirements"
It "requires npm-token input"
inputs=$(get_action_inputs "$ACTION_FILE")
When call echo "$inputs"
The output should include "npm-token"
End

It "has registry-url as optional with default"
When call uv run --locked "_tests/shared/validation_core.py" --property "$ACTION_FILE" "registry-url" "default"
The output should include "registry.npmjs.org"
End
End

Context "when testing security validations"
It "validates against path traversal in all inputs"
When call validate_input_python "npm-publish" "scope" "@../../../etc"
The status should be failure
End

It "validates against shell metacharacters"
When call validate_input_python "npm-publish" "registry-url" "https://registry.npmjs.org|echo"
The status should be failure
End

It "validates against command substitution"
When call validate_input_python "npm-publish" "scope" "@\$(whoami)"
The status should be failure
End
End
End
