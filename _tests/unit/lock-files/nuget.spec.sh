#!/usr/bin/env shellspec
# NuGet lock files in csharp-build, csharp-lint-check and csharp-publish. Check NuGet Lock File
# reports the hash of the repository's lock files, packages.lock.json or, where projects share a
# directory, packages.<project>.lock.json, and warns when there are none. The cache steps run
# only when there is a hash, and key the cache on it. The harness skips the cache steps, which
# are `uses:` steps, and cannot evaluate hashFiles, so their conditions are read from action.yml
# and the check's script runs with the hash it is given. The restore command runs in each
# action's behavior spec, whose exact mocks require --locked-mode.

# run_lock_check ACTION HASH: Check NuGet Lock File's script, given HASH as the lock files' hash.
run_lock_check() {
  LOCK_HASH="$2" sh -c "$(step_value "${PROJECT_ROOT}/$1" nuget-lock run)"
}

# lock_steps_order ACTION: the ids of Check NuGet Lock File and Locate NuGet Packages, in order.
lock_steps_order() {
  yq -r '.runs.steps[] | select(.id == "nuget-lock" or .id == "nuget-folder") | .id' "${PROJECT_ROOT}/$1/action.yml"
}

Describe "NuGet lock files"
WARNING="::warning::No NuGet lock file: NuGet resolves package versions at each restore. Set RestorePackagesWithLockFile and commit the lock files restore writes to pin them."

before() {
  shellspec_setup_test_env "lock-files-nuget-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "lock-files-nuget-$$"
  harness_reset
}
AfterEach 'after'

Parameters
csharp-build
csharp-lint-check
csharp-publish
End

It "$1 hashes both lock file names, on every run"
When call step_value "${PROJECT_ROOT}/$1" "nuget-lock" "env.LOCK_HASH"
The output should equal "\${{ hashFiles('**/packages.lock.json', '**/packages.*.lock.json') }}"
The value "$(step_value "${PROJECT_ROOT}/$1" "nuget-lock" "if")" should equal ""
End

It "$1 checks for a lock file before the step that locates the packages reads the result"
When call lock_steps_order "$1"
The line 1 of output should equal "nuget-lock"
The line 2 of output should equal "nuget-folder"
The lines of output should equal 2
End

# The folder is the one NuGet reports, NUGET_PACKAGES when the caller sets it.
It "$1 caches packages only when a lock file exists, under a key that holds its hash, from NuGet's folder"
When call nuget_cache_steps "${PROJECT_ROOT}/$1/action.yml"
The lines of output should equal 5
The line 1 of output should equal "steps.nuget-lock.outputs.hash != ''"
The line 2 of output should include "steps.nuget-lock.outputs.hash != ''"
The line 3 of output should end with "-nuget-\${{ steps.nuget-lock.outputs.hash }}"
The line 4 of output should equal "\${{ steps.nuget-folder.outputs.path }}"
The line 5 of output should equal "\${{ steps.nuget-folder.outputs.path }}"
End

It "$1 locates the packages only when a lock file exists"
When call step_value "${PROJECT_ROOT}/$1" "nuget-folder" "if"
The output should equal "steps.nuget-lock.outputs.hash != ''"
End

It "$1 warns that NuGet resolves package versions at each restore when there is no lock file"
When call run_lock_check "$1" ""
The status should be success
The output should equal "$WARNING"
Assert expect_output hash ""
End

It "$1 reports the hash and does not warn when there is a lock file"
When call run_lock_check "$1" "0123abcd"
The status should be success
The output should equal ""
Assert expect_output hash "0123abcd"
End

It "$1 says so in the project input's description"
When call yq -r '.inputs.project.description' "${PROJECT_ROOT}/$1/action.yml"
The output should include "Without a NuGet lock file in the repository, packages.lock.json or, where projects share a directory, "
The output should include " packages.ProjectName.lock.json, NuGet resolves package versions at each restore, and the action warns."
End
End
