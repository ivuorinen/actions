#!/usr/bin/env shellspec
# Unit tests for docker-publish action validation and logic

# Framework is automatically loaded via spec_helper.sh

Describe "docker-publish action"
ACTION_DIR="docker-publish"
ACTION_FILE="$ACTION_DIR/action.yml"

Context "when validating inputs"
It "accepts valid registry"
When call validate_input_python "docker-publish" "registry" "dockerhub"
The status should be success
End
It "accepts github registry"
When call validate_input_python "docker-publish" "registry" "github"
The status should be success
End
It "accepts both registry"
When call validate_input_python "docker-publish" "registry" "both"
The status should be success
End
It "accepts empty registry input (optional)"
# registry is optional and not required; the kit's enum check skips empty values.
When call validate_input_python "docker-publish" "registry" ""
The status should be success
End
It "accepts boolean values for nightly"
When call validate_input_python "docker-publish" "nightly" "true"
The status should be success
End
It "accepts valid platforms format"
When call validate_input_python "docker-publish" "platforms" "linux/amd64,linux/arm64"
The status should be success
End
End

Context "when validating dockerhub-token input"
# Fabricated. Assembled at runtime so secret scanners don't read the fixture as a real token.
TOKEN_BODY="aaaaaaaaaaaaaaaaaaaaaaaaaaa"

It "accepts a personal access token"
When call validate_input_python "docker-publish" "dockerhub-token" "dckr_pat_${TOKEN_BODY}"
The status should be success
End
It "accepts an organization access token"
When call validate_input_python "docker-publish" "dockerhub-token" "dckr_oat_${TOKEN_BODY}"
The status should be success
End
It "accepts an empty token (publishing to GitHub only)"
When call validate_input_python "docker-publish" "dockerhub-token" ""
The status should be success
End
It "rejects a token containing whitespace"
When call validate_input_python "docker-publish" "dockerhub-token" "dckr_pat_aaaa bbbb"
The status should be failure
End
It "rejects a token containing a line break"
When call validate_input_python "docker-publish" "dockerhub-token" "$(printf 'dckr_pat_aaaa\nsecond-line')"
The status should be failure
End
End

Context "when validating tags input"
It "accepts a single tag"
When call validate_input_python "docker-publish" "tags" "latest"
The status should be success
End
It "accepts a comma-separated list"
When call validate_input_python "docker-publish" "tags" "latest,v1.0.0"
The status should be success
End
It "accepts a pre-release tag"
When call validate_input_python "docker-publish" "tags" "latest,v2025.04.05-rc.1"
The status should be success
End
It "rejects build metadata, which a Docker tag cannot carry"
When call validate_input_python "docker-publish" "tags" "1.0.0+build"
The status should be failure
End
It "rejects whitespace around a comma, which the action would refuse later"
When call validate_input_python "docker-publish" "tags" "latest, v1.0.0"
The status should be failure
End
It "rejects an empty entry"
When call validate_input_python "docker-publish" "tags" "latest,,v1.0.0"
The status should be failure
End
It "rejects an entry that is not a bare tag"
When call validate_input_python "docker-publish" "tags" "latest,registry/image:v1"
The status should be failure
End
End

Context "when validating context input"
It "accepts the default context"
When call validate_input_python "docker-publish" "context" "."
The status should be success
End
It "accepts a relative context"
When call validate_input_python "docker-publish" "context" "./app"
The status should be success
End
It "rejects an absolute context"
When call validate_input_python "docker-publish" "context" "/etc"
The status should be failure
End
It "rejects a remote URL context"
When call validate_input_python "docker-publish" "context" "https://example.com/repo.git"
The status should be failure
End
It "rejects an scp-style Git context"
When call validate_input_python "docker-publish" "context" "git@example.com:org/repo.git"
The status should be failure
End
It "rejects a bare github.com Git context"
When call validate_input_python "docker-publish" "context" "github.com/org/repo"
The status should be failure
End
End

Context "when validating dockerfile input"
It "accepts a relative dockerfile"
When call validate_input_python "docker-publish" "dockerfile" "docker/Dockerfile.prod"
The status should be success
End
It "rejects path traversal"
When call validate_input_python "docker-publish" "dockerfile" "../Dockerfile"
The status should be failure
End
It "rejects a remote dockerfile"
When call validate_input_python "docker-publish" "dockerfile" "https://example.com/Dockerfile"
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
The output should match pattern "*Docker*"
End
End

# build-push-action's default provenance in a public repository is mode=max, which records each
# build argument's value in the attestation pushed with the image. Its job summary and the
# build record it uploads as an artifact hold the values too, as does the provenance Buildx adds
# to the metadata that build-push-action prints and returns.
Context "when checking the build step"
It "attaches min-level provenance, which records no build argument's value"
When call step_value "$ACTION_DIR" build with.provenance
The output should equal "mode=min"
End

It "turns off the build summary, and with it the build record artifact"
When call step_value "$ACTION_DIR" build env.DOCKER_BUILD_SUMMARY
The output should equal "false"
End

It "leaves the build's provenance out of the metadata"
When call step_value "$ACTION_DIR" build env.BUILDX_METADATA_PROVENANCE
The output should equal "disabled"
End

# setup-buildx makes its builder the current one, which another job sharing the runner's
# Docker configuration can change before the build starts.
It "builds on the builder setup-buildx made, whichever builder is current"
When call step_value "$ACTION_DIR" build with.builder
The output should equal '${{ steps.buildx.outputs.name }}'
End
End
End
