#!/usr/bin/env shellspec
# Behavior-level tests for csharp-publish's `extract-version` and
# `publish-package` steps.
#
# csharp-publish had validation specs only, so the shell that selects which
# package to publish and gates `dotnet nuget push` never ran in the suite
# (see docs/audit/findings, tests-94a13648).
#
# `dotnet` is in the harness's BLOCKED_COMMANDS, so it is shadowed by a
# not-found stub and an unmocked call fails deterministically. It was added
# there for these tests: the child PATH keeps /usr/bin, where .NET-equipped
# runners install dotnet, so before that change an unmocked call would have run
# the real toolchain against a live NuGet feed rather than failing.
# `sleep` is mocked in the retry test so the action's 5-second backoff does not
# make the suite wait.

Describe "csharp-publish (behavior)"
ACTION_DIR="${PROJECT_ROOT}/csharp-publish"

before() {
  shellspec_setup_test_env "csharp-publish-behavior-$$"
  harness_reset
  # The directory the pack step names for the packages it wrote, which the later steps read.
  mkdir -p artifacts
  packed_in "${PWD}/artifacts"
}
BeforeEach 'before'

after() {
  unset HARNESS_STEP_OUTPUTS
  shellspec_cleanup_test_env "csharp-publish-behavior-$$"
  harness_reset
}
AfterEach 'after'

# packed_in DIR: seed the pack step's dir output, as the step would set it.
packed_in() {
  export HARNESS_STEP_OUTPUTS="{\"pack\":{\"outputs\":{\"dir\":\"$1\"}}}"
}

# pack_dir: the directory the pack step named in its dir output.
pack_dir() {
  sed -n 's/^dir=//p' "$GITHUB_OUTPUT"
}

Describe "Restore Dependencies"
It "fails when dotnet restore fails"
mock_command dotnet "restore --locked-mode --verbosity normal" "" 1

When call run_retry_step "${ACTION_DIR}" "Restore Dependencies"
The status should be failure
End

It "restores the given project"
export INPUT_PROJECT="src/App.csproj"
mock_command dotnet "restore src/App.csproj --locked-mode --verbosity normal" ""

When call run_retry_step "${ACTION_DIR}" "Restore Dependencies"
The status should be success
End

It "restores the repository root when no project is given"
mock_command dotnet "restore --locked-mode --verbosity normal" ""

When call run_retry_step "${ACTION_DIR}" "Restore Dependencies"
The status should be success
End

# The harness runs the command in the shell the step names. On Windows, retry's default
# is PowerShell, which cannot read the expansion, so the step has to name bash.
It "runs the restore in bash with the project in its environment"
When call step_value "$ACTION_DIR" "Restore Dependencies" with.shell
The stdout should equal 'bash'
Assert test "$(step_value "$ACTION_DIR" "Restore Dependencies" env.PROJECT)" = '${{ inputs.project }}'
End
End

Describe "project selection"
It "builds the given project"
export INPUT_PROJECT="src/App.csproj"
mock_command dotnet "build src/App.csproj --configuration Release --no-restore" ""

When call run_step "${ACTION_DIR}" "build"
The status should be success
End

It "builds the repository root when no project is given"
mock_command dotnet "build --configuration Release --no-restore" ""

When call run_step "${ACTION_DIR}" "build"
The status should be success
End

It "packs the given project"
export INPUT_PROJECT="src/App.csproj"
mock_command dotnet "pack src/App.csproj --configuration Release --no-build --no-restore --output ${RUNNER_TEMP}/csharp-publish-packages.*" ""

When call run_step "${ACTION_DIR}" "pack"
The status should be success
End

It "packs the repository root when no project is given"
mock_command dotnet "pack --configuration Release --no-build --no-restore --output ${RUNNER_TEMP}/csharp-publish-packages.*" ""

When call run_step "${ACTION_DIR}" "pack"
The status should be success
End

# A .nupkg the repository commits, as under ./artifacts, is not one this run packed.
It "packs into a new directory outside the checkout, and names it"
mock_command dotnet "pack --configuration Release --no-build --no-restore --output *" ""

When call run_step "${ACTION_DIR}" "pack"
The status should be success
Assert test -d "$(pack_dir)"
Assert test -z "$(ls -A "$(pack_dir)")"
The value "$(pack_dir)" should start with "${RUNNER_TEMP}/csharp-publish-packages."
End
End

Describe "namespace input"
namespace_block() {
  awk '/^  namespace:/ {p=1; print; next} p && /^  [a-z]/ {exit} p {print}' "${ACTION_DIR}/action.yml"
}

It "is required and has no default"
# A default would publish to the wrong namespace when a caller forgets it.
When call namespace_block
The status should be success
The stdout should include "required: true"
The stdout should not include "default:"
End
End

Describe "extract-version"
It "extracts the version from a single .nupkg filename"
: >artifacts/Acme.Widgets.1.2.3.nupkg

When call run_step "${ACTION_DIR}" "extract-version"
The status should be success
Assert expect_output version "1.2.3"
Assert expect_output package_file "${PWD}/artifacts/Acme.Widgets.1.2.3.nupkg"
End

It "keeps the prerelease suffix in the extracted version"
: >artifacts/Acme.Widgets.2.0.0-rc.1.nupkg

When call run_step "${ACTION_DIR}" "extract-version"
The status should be success
Assert expect_output version "2.0.0-rc.1"
End

It "keeps the build metadata in the extracted version"
: >artifacts/Acme.Widgets.2025.4.5+sha.abc1234.nupkg

When call run_step "${ACTION_DIR}" "extract-version"
The status should be success
Assert expect_output version "2025.4.5+sha.abc1234"
End

It "selects the newest package by mtime when several are present"
# The step uses the POSIX `-nt` test rather than GNU `find -printf`. Ordering
# is established explicitly with touch so the assertion does not depend on
# readdir order, which is not guaranteed.
: >artifacts/Acme.Widgets.1.0.0.nupkg
: >artifacts/Acme.Widgets.3.0.0.nupkg
: >artifacts/Acme.Widgets.2.0.0.nupkg
touch -t 202001010000 artifacts/Acme.Widgets.1.0.0.nupkg
touch -t 202001020000 artifacts/Acme.Widgets.3.0.0.nupkg
touch -t 202001030000 artifacts/Acme.Widgets.2.0.0.nupkg

When call run_step "${ACTION_DIR}" "extract-version"
The status should be success
# newest by mtime is the 2.0.0 file, NOT the highest version number
Assert expect_output version "2.0.0"
Assert expect_output package_file "${PWD}/artifacts/Acme.Widgets.2.0.0.nupkg"
End

It "reports version=unknown when no package exists"
When call run_step "${ACTION_DIR}" "extract-version"
The status should be success
Assert expect_output version "unknown"
Assert expect_output package_file ""
End

It "reads the version only from the pack step's directory, never from the checkout"
mkdir -p "${RUNNER_TEMP}/packed"
: >"${RUNNER_TEMP}/packed/Acme.Widgets.1.2.3.nupkg"
: >artifacts/Acme.Widgets.9.9.9.nupkg
touch -t 203001010000 artifacts/Acme.Widgets.9.9.9.nupkg
packed_in "${RUNNER_TEMP}/packed"

When call run_step "${ACTION_DIR}" "extract-version"
The status should be success
Assert expect_output version "1.2.3"
End

It "fails when the pack step named no directory"
packed_in ""

When call run_step "${ACTION_DIR}" "extract-version"
The status should be failure
The stdout should include "::error::the pack step named no package directory"
End
End

Describe "publish-package"
setup_inputs() {
  export INPUT_NAMESPACE="acme"
  export INPUT_TOKEN="ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
}

It "fails with a structured error when the pack step produced nothing"
# Guards against publishing a green build that shipped no artifact at all.
setup_inputs

When call run_step "${ACTION_DIR}" "publish-package"
The status should be failure
The stdout should include "::error::No .nupkg files found"
End

It "fails when the pack step named no directory"
setup_inputs
packed_in ""

When call run_step "${ACTION_DIR}" "publish-package"
The status should be failure
The stdout should include "::error::the pack step named no package directory"
End

It "pushes only what the pack step packed, never a package the checkout holds"
setup_inputs
mkdir -p "${RUNNER_TEMP}/packed"
: >"${RUNNER_TEMP}/packed/Acme.Widgets.1.2.3.nupkg"
: >artifacts/Committed.9.9.9.nupkg
packed_in "${RUNNER_TEMP}/packed"
mock_command dotnet "nuget push */packed/Acme.Widgets.1.2.3.nupkg *" "pushed Acme.Widgets"
mock_command dotnet "nuget push */artifacts/Committed.9.9.9.nupkg *" "pushed Committed"

When call run_step "${ACTION_DIR}" "publish-package"
The status should be success
The stdout should include "pushed Acme.Widgets"
The stdout should not include "pushed Committed"
End

It "pushes each package to the namespace feed and records the package URL"
setup_inputs
: >artifacts/Acme.Widgets.1.2.3.nupkg
# The glob names the exact argv shape: the source is the config entry "github",
# and no --api-key is passed, so the token never appears on the command line.
# A regression that adds --api-key or another source matches no glob and the
# dispatcher exits 127.
mock_command dotnet "nuget push */artifacts/Acme.Widgets.1.2.3.nupkg --source github --skip-duplicate --no-symbols" ""

When call run_step "${ACTION_DIR}" "publish-package"
The status should be success
Assert expect_output package_url "https://github.com/acme/packages/nuget"
End

It "keeps the token out of the push command line"
setup_inputs
: >artifacts/Acme.Widgets.1.2.3.nupkg
# Any argv containing the token or --api-key hits this mock, which fails the push.
mock_command dotnet "*--api-key*" "" 1
mock_command dotnet "*ghp_aaaa*" "" 1
mock_command dotnet "nuget push * --source github *" "pushed"

When call run_step "${ACTION_DIR}" "publish-package"
The status should be success
The stdout should include "pushed"
End

It "gives dotnet the credentials through its environment"
# The harness mock sees argv only, so this runs the step's script with a stand-in
# dotnet that records the variable NuGet reads.
credentials_seen_by_dotnet() {
  fake_dir="${SHELLSPEC_TMPBASE}/fake-bin"
  mkdir -p "$fake_dir"
  printf '#!/bin/sh\nprintf "%%s\\n" "$NuGetPackageSourceCredentials_github" >"$CREDENTIALS_LOG"\n' >"$fake_dir/dotnet"
  chmod +x "$fake_dir/dotnet"
  script=$(step_value "$ACTION_DIR" publish-package run)
  CREDENTIALS_LOG="$CREDENTIALS_LOG" PATH="$fake_dir:$PATH" API_KEY="the-token" NAMESPACE="acme" ACTOR="octocat" \
    PACKAGES_DIR="${PWD}/artifacts" sh -c "$script"
}
CREDENTIALS_LOG="${SHELLSPEC_TMPBASE}/credentials"
: >artifacts/Acme.Widgets.1.2.3.nupkg

When call credentials_seen_by_dotnet
The status should be success
The contents of file "$CREDENTIALS_LOG" should equal "Username=octocat;Password=the-token"
End

It "pushes every package when the pack step's directory holds several"
# The action loops over every .nupkg in that directory. A single-package test
# cannot tell that loop apart from one that pushes only the first match, so
# each package gets its own exact-filename mock: if any one is not pushed, its
# mock goes unused and the *other* files still succeed — which is why the
# assertion is on the per-file stdout the mocks emit, not just on status.
setup_inputs
: >artifacts/Acme.Widgets.1.2.3.nupkg
: >artifacts/Acme.Tools.4.5.6.nupkg
mock_command dotnet "nuget push */artifacts/Acme.Widgets.1.2.3.nupkg *" "pushed Acme.Widgets"
mock_command dotnet "nuget push */artifacts/Acme.Tools.4.5.6.nupkg *" "pushed Acme.Tools"

When call run_step "${ACTION_DIR}" "publish-package"
The status should be success
The stdout should include "pushed Acme.Widgets"
The stdout should include "pushed Acme.Tools"
End

It "fails when the push fails on both the first attempt and the retry"
# The action retries once after a warning. A persistent failure must still
# surface — swallowing it would report a successful publish that never landed.
setup_inputs
: >artifacts/Acme.Widgets.1.2.3.nupkg
mock_command dotnet "nuget push*" "" 1
mock_command sleep "*" ""

When call run_step "${ACTION_DIR}" "publish-package"
The status should be failure
The stdout should include "::warning::First publish attempt failed"
End
End
End
