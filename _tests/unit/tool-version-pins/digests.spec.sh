#!/usr/bin/env shellspec
# Renovate moves each pinned SHA-256 with its version. A digest it does not read stays behind on the
# next update, and the install then refuses the download, so both are checked here.

Describe "pinned digests"
before() {
  shellspec_setup_test_env "tool-version-pins-digests-$$"
  TREE="${RUNNER_TEMP}/tree"
  mkdir -p "${TREE}/.github" "${TREE}/sample"
  cp "${PROJECT_ROOT}/.github/renovate.json" "${TREE}/.github/renovate.json"
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "tool-version-pins-digests-$$"
}
AfterEach 'after'

check_digests() {
  _harness_python "${PROJECT_ROOT}/_tests/unit/tool-version-pins/check_digests.py" "$@"
}

It "has Renovate move each one, and names the release its version pins"
When call check_digests "$PROJECT_ROOT"
The status should be success
The lines of output should equal 1
The output should match pattern "digests: [1-9]*"
End

Describe "in a file"
digest="$(printf 'a%.0s' $(seq 64))"

# write_action RELEASE [COMMENT]: an action that pins shfmt 3.0.0 and a digest of RELEASE.
write_action() {
  printf '%s\n' \
    "        # renovate: datasource=github-releases depName=mvdan/sh extractVersion=^v(?<version>.+)\$" \
    "        SHFMT_VERSION: '3.0.0'" \
    "        ${2:-# renovate: datasource=github-release-attachments depName=mvdan/sh digestVersion=v$1}" \
    "        SHFMT_SHA256: '${digest}'" >"${TREE}/sample/action.yml"
}

It "accepts a digest of the version pinned"
write_action 3.0.0
When call check_digests "$TREE"
The output should equal "digests: 1"
End

It "finds a digest of another release than the version pinned"
write_action 2.9.0
When call check_digests "$TREE"
The status should be failure
The line 1 of output should equal \
  "of mvdan/sh v2.9.0, but the version is 3.0.0: sample/action.yml: SHFMT_SHA256: '${digest}'"
The line 2 of output should equal "digests: 1"
End

It "finds a digest without the comment Renovate reads"
write_action 3.0.0 "# The SHA-256 of shfmt 3.0.0."
When call check_digests "$TREE"
The status should be failure
The line 1 of output should equal "sample/action.yml: Renovate does not read: SHFMT_SHA256: '${digest}'"
The line 2 of output should equal "digests: 0"
End

It "finds a tool in a tools.sha256 that no manager names"
write_action 3.0.0
printf '%s\n' "${digest}  othertool_3.0.0_linux.tar.gz" >"${TREE}/sample/tools.sha256"
When call check_digests "$TREE"
The status should be failure
The output should include "sample/tools.sha256: Renovate does not read: ${digest}  othertool_3.0.0_linux.tar.gz"
End

It "finds a tools.sha256 line of another release than the version pinned"
printf '%s\n' \
  "        # renovate: datasource=github-releases depName=aquasecurity/trivy extractVersion=^v(?<version>.+)\$" \
  "        TRIVY_VERSION: '0.77.0'" >"${TREE}/sample/action.yml"
printf '%s\n' "${digest}  trivy_0.76.0_Linux-64bit.tar.gz" >"${TREE}/sample/tools.sha256"
When call check_digests "$TREE"
The status should be failure
The line 1 of output should start with "of aquasecurity/trivy v0.76.0, but the version is 0.77.0: sample/tools.sha256: "
The line 2 of output should equal "digests: 1"
End

# stand_in_gh DIGEST: a gh that knows one release, with one asset of that digest, so nothing is fetched.
Describe "with --published"
stand_in_gh() {
  mkdir -p "${RUNNER_TEMP}/bin"
  printf '%s\n' '#!/bin/sh' \
    '[ "$*" = "api repos/mvdan/sh/releases/tags/v3.0.0" ] || exit 1' \
    "printf '{\"assets\": [{\"digest\": \"sha256:%s\"}]}' '$1'" >"${RUNNER_TEMP}/bin/gh"
  chmod +x "${RUNNER_TEMP}/bin/gh"
}

check_published() {
  PATH="${RUNNER_TEMP}/bin:${PATH}" check_digests "$TREE" --published
}

It "accepts the digest of an asset of that release"
write_action 3.0.0
stand_in_gh "$digest"
When call check_published
The status should be success
The output should equal "digests: 1"
End

# What Renovate writes when an asset of the old release was replaced: the new version and comment
# beside the old digest, which reads as up to date in the files alone.
It "finds a digest no asset of that release has"
write_action 3.0.0
stand_in_gh "$(printf 'b%.0s' $(seq 64))"
When call check_published
The status should be failure
The line 1 of output should equal \
  "no asset of mvdan/sh v3.0.0 has this digest: sample/action.yml: SHFMT_SHA256: '${digest}'"
End

It "fails when gh cannot read the release"
write_action 3.0.0
mkdir -p "${RUNNER_TEMP}/bin"
printf '%s\n' '#!/bin/sh' 'exit 1' >"${RUNNER_TEMP}/bin/gh"
chmod +x "${RUNNER_TEMP}/bin/gh"
When call check_published
The status should be failure
The stderr should include "returned non-zero exit status 1"
End
End
End
End
