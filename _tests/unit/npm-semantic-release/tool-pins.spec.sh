#!/usr/bin/env shellspec
# npm-semantic-release activates pinned package managers and installs semantic-release, its
# plugins and @actions/core from its own lock. The corepack mock matches only the exact spec,
# so a floating one exits 127 and fails the example.

Describe "npm-semantic-release tool pins"
ACTION_DIR="${PROJECT_ROOT}/npm-semantic-release"

before() {
  shellspec_setup_test_env "npm-semantic-release-pins-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "npm-semantic-release-pins-$$"
  harness_reset
}
AfterEach 'after'

It "prepares the pinned pnpm"
use_package_manager pnpm
mock_command corepack "prepare pnpm@$(pinned_version npm-semantic-release PNPM_VERSION) --activate" ""
When call run_step "${ACTION_DIR}" "install-pm"
The status should be success
End

It "prepares the pinned Yarn"
use_package_manager yarn
mock_command corepack "prepare yarn@$(pinned_version npm-semantic-release YARN_VERSION) --activate" ""
When call run_step "${ACTION_DIR}" "install-pm"
The status should be success
End

# bun-install/install.spec.sh tests the Install Bun step.

Describe "lock"
It "pins semantic-release, each plugin and @actions/core exactly"
When call jq -r '.dependencies | to_entries[] | "\(.key)@\(.value)"' "${ACTION_DIR}/package.json"
The line 1 of output should match pattern "@actions/core@[0-9]*.[0-9]*.[0-9]*"
The line 2 of output should match pattern "@semantic-release/changelog@[0-9]*.[0-9]*.[0-9]*"
The line 3 of output should match pattern "@semantic-release/git@[0-9]*.[0-9]*.[0-9]*"
The line 4 of output should match pattern "conventional-changelog-conventionalcommits@[0-9]*.[0-9]*.[0-9]*"
The line 5 of output should match pattern "semantic-release@[0-9]*.[0-9]*.[0-9]*"
The lines of output should equal 5
The output should not include "^"
The output should not include "~"
End

# The npm CLI, which @semantic-release/npm needs, bundles its dependencies in its tarball;
# eslint-lint/lockfile.spec.sh shows how the check takes a bundled package.
It "is complete, with integrity hashes and no install scripts"
When call package_lock_problems "${ACTION_DIR}"
The status should be success
The output should equal ""
End

# .trivyignore.yaml leaves the scan's findings for tar 7.5.22 in this lock out, since that tar is
# the copy the npm CLI bundles, which npm-semantic-release never runs. Trivy matches the package by
# name and version, not by where the lock puts it, so a tar 7.5.22 anywhere else in the lock would
# be left out too and fails here. So does a bump that moves the bundled tar off 7.5.22, after which
# the exceptions cover nothing and come out of .trivyignore.yaml.
bundled_tar() {
  jq -r '.packages | to_entries[]
    | select((.key | test("(^|/)node_modules/tar$")) and .value.version == "7.5.22")
    | "\(.key) inBundle=\(.value.inBundle // false)"' "${ACTION_DIR}/package-lock.json"
}

It "holds tar 7.5.22 only inside the npm CLI, as the Trivy exceptions for this lock assume"
When call bundled_tar
The output should equal "node_modules/npm/node_modules/tar inBundle=true"
End

# conventional-changelog-conventionalcommits 10 needs conventional-changelog-writer 9, and the
# notes generator semantic-release locks reads with writer 8, which the preset's 9 is for.
# Neither package names the other, so npm ls cannot see a mismatch: a bump of either fails here
# until a person moves both.
locked_majors() {
  jq -r '.packages | [.["node_modules/conventional-changelog-writer"], .["node_modules/conventional-changelog-conventionalcommits"]]
    | map(.version | split(".")[0]) | join(" ")' "${ACTION_DIR}/package-lock.json"
}

It "keeps the conventionalcommits preset on the major the locked changelog writer reads"
When call locked_majors
The output should equal "8 9"
End
End
End
