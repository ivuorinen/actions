#!/usr/bin/env shellspec
# Behavior tests for how docker-build's build step turns inputs into the
# `docker buildx build` command line: one input item is exactly one argv entry,
# and input values never reach $GITHUB_OUTPUT.
#
# Each step runs on its own here, so validate.py is not in the way. The odd values
# below prove the second layer holds even if a value got past validation.

Describe "docker-build build step (behavior)"
ACTION_DIR="${PROJECT_ROOT}/docker-build"
CACHE_IMAGE="type=registry,ref=ghcr.io/acme/app/cache/app"

# The name the Determine Image Name step gives the build step.
image_name() {
  export HARNESS_STEP_OUTPUTS="{\"image-name\":{\"outputs\":{\"name\":\"$1\"}}}"
}

before() {
  shellspec_setup_test_env "docker-build-behavior-$$"
  harness_reset
  # A local, single-attempt build. `docker` is mocked, so nothing is built.
  export INPUT_TAG="v1.0.0"
  export INPUT_PUSH="false"
  export INPUT_MAX_RETRIES="1"
  export INPUT_ARCHITECTURES="linux/amd64"
  export INPUT_DOCKERFILE="Dockerfile"
  export INPUT_CONTEXT="."
  export INPUT_CACHE_MODE="max"
  export GITHUB_REPOSITORY="Acme/App"
  # A CI runner sets these; the registry cache tag depends on them.
  export GITHUB_REF="refs/heads/main"
  export GITHUB_EVENT_NAME="push"
  printf '%s' '{"repository":{"default_branch":"main"}}' >event.json
  export GITHUB_EVENT_PATH="${PWD}/event.json"
  unset GITHUB_TOKEN
  image_name app
  mock_command docker "buildx build *" ""
  mock_command docker "inspect *" "sha256:fixture"
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "docker-build-behavior-$$"
  harness_reset
}
AfterEach 'after'

argv_lacks() { ! expect_argv docker "$@" 2>/dev/null; }

Describe "comma-separated list inputs"
It "keeps a build-arg value with spaces in one argv entry"
export INPUT_BUILD_ARGS="FOO=hello world,BAR=x"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --build-arg "FOO=hello world"
Assert expect_argv docker --build-arg "BAR=x"
End

It "keeps flag-like text inside a build-arg value"
export INPUT_BUILD_ARGS="OPTS=--enable-foo  --disable-bar"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --build-arg "OPTS=--enable-foo  --disable-bar"
End

It "ignores whitespace around items, a trailing newline and empty items"
export INPUT_BUILD_ARGS=" A=1, B=2,,C=3
"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --build-arg "A=1" --build-arg "B=2" --build-arg "C=3"
End

It "does not glob-expand values against \$PWD"
# Pre-populate workspace with files that WILL be globbed if noglob is not
# set: reverting `set -f` produces `--build-arg a.go` / `--build-arg b.go`.
: >a.go
: >b.go
export INPUT_BUILD_ARGS="*.go,NAME=app"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --build-arg "*.go" --build-arg "NAME=app"
Assert argv_lacks --build-arg "a.go"
End

It "keeps a build-context path with spaces in one argv entry"
export INPUT_BUILD_CONTEXTS="base=./my dir,img=docker-image://alpine:3.18"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --build-context "base=./my dir"
Assert expect_argv docker --build-context "img=docker-image://alpine:3.18"
End

It "maps secrets to id and src, with spaces kept in one argv entry"
export INPUT_SECRETS="npm=.npmrc, aws=config/aws  credentials"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --secret "id=npm,src=.npmrc"
Assert expect_argv docker --secret "id=aws,src=config/aws  credentials"
End

It "keeps a multi-line value in one argv entry"
export INPUT_BUILD_ARGS="A=1
B=2"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --build-arg "A=1
B=2"
End
End

Describe "paths on disk"
It "rejects a secret that a symlink takes out of the workspace"
: >plain
ln -s /etc/hostname link
export INPUT_SECRETS="ok=plain, bad=link"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::Secret bad resolves outside the workspace"
End

It "rejects a secret below a symlinked directory that leaves the workspace"
ln -s /etc linked
export INPUT_SECRETS="bad=linked/hostname"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::Secret bad resolves outside the workspace"
End

It "accepts plain files and symlinks that stay in the workspace"
mkdir real
: >real/file
ln -s real/file inside
export INPUT_SECRETS="a=real/file,b=inside,c=not-created-yet"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be success
The output should equal ""
End

It "rejects a context that a symlink takes out of the workspace"
ln -s /etc outside
export INPUT_CONTEXT="outside"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::Context resolves outside the workspace"
End

It "rejects a Dockerfile below a symlinked directory that leaves the workspace"
ln -s /etc linked
export INPUT_DOCKERFILE="linked/Dockerfile"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::Dockerfile resolves outside the workspace"
End

It "rejects a local build context that a symlink takes out of the workspace"
ln -s /etc linked
export INPUT_BUILD_CONTEXTS="ok=.,bad=linked"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::Build context bad resolves outside the workspace"
End

It "follows a symlink whose name holds a space"
ln -s /etc "out side"
export INPUT_SECRETS="bad=out side"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::Secret bad resolves outside the workspace"
End

It "checks the path of an oci-layout build context without its tag and digest"
ln -s /etc linked
digest="sha256:$(printf '%064d' 0)"
export INPUT_BUILD_CONTEXTS="bad=oci-layout://linked:v1@${digest}"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::Build context bad resolves outside the workspace"
End

It "does not read remote or reference build contexts as paths"
# As a path, the last value would resolve through this link and leave the workspace.
ln -s /etc github.com
export INPUT_BUILD_CONTEXTS="a=docker-image://alpine:3.20,b=target:build,c=https://example.com/a.git,d=github.com/a/b"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be success
The output should equal ""
End

It "accepts a context, Dockerfile and build context that stay in the workspace"
mkdir real
: >real/Dockerfile
ln -s real inside
export INPUT_CONTEXT="inside"
export INPUT_DOCKERFILE="inside/Dockerfile"
export INPUT_BUILD_CONTEXTS="shared=inside"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be success
The output should equal ""
End

# The workspace is ${SHELLSPEC_TEST_TEMP_DIR}/workspace, so a sibling directory is outside it.
It "rejects a local cache path outside the workspace and RUNNER_TEMP"
export INPUT_CACHE_EXPORT="type=local,dest=${SHELLSPEC_TEST_TEMP_DIR}/buildx-cache,mode=max"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::The local cache path in cache-export resolves outside the workspace and RUNNER_TEMP"
End

It "accepts local cache paths in the workspace and in RUNNER_TEMP before they exist"
export INPUT_CACHE_FROM="type=local,src=cache"
export INPUT_CACHE_IMPORT="type=local,src=${RUNNER_TEMP}/buildx cache"
export INPUT_CACHE_EXPORT="type=local,dest=${RUNNER_TEMP}/buildx cache-new,mode=max"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be success
The output should equal ""
End

It "rejects a cache-import path that a symlink takes out of RUNNER_TEMP"
ln -s /etc "${RUNNER_TEMP}/linked"
export INPUT_CACHE_IMPORT="type=local,src=${RUNNER_TEMP}/linked/cache"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::The local cache path in cache-import resolves outside the workspace and RUNNER_TEMP"
End

# A path in the RUNNER_TEMP spec_helper.sh sets, which is outside the workspace.
It "takes a cache-from path only in the workspace when RUNNER_TEMP is unset"
export INPUT_CACHE_FROM="type=local,src=${RUNNER_TEMP}/cache"
unset RUNNER_TEMP

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::The local cache path in cache-from resolves outside the workspace and RUNNER_TEMP"
End

It "reads no path from a cache spec of another backend"
ln -s /etc linked
export INPUT_CACHE_FROM="type=registry,ref=linked/app:cache"
export INPUT_CACHE_EXPORT="type=gha,scope=linked,mode=max"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be success
The output should equal ""
End

# Buildx opens index.json, oci-layout and blobs/ inside a local cache and follows a symlink there.
It "rejects a local cache that holds a symlink"
mkdir cache
ln -s /etc/hostname cache/index.json
export INPUT_CACHE_EXPORT="type=local,dest=cache,mode=max"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::The local cache path in cache-export holds a symlink"
End

It "rejects a symlinked directory deep inside a local cache in RUNNER_TEMP"
mkdir -p "${RUNNER_TEMP}/cache/blobs"
ln -s /etc "${RUNNER_TEMP}/cache/blobs/sha256"
export INPUT_CACHE_FROM="type=local,src=${RUNNER_TEMP}/cache"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::The local cache path in cache-from holds a symlink"
End

It "accepts a local cache of plain files and directories"
mkdir -p cache/blobs/sha256
: >cache/index.json
: >cache/blobs/sha256/0123
export INPUT_CACHE_IMPORT="type=local,src=cache"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be success
The output should equal ""
End

It "rejects an oci-layout build context that holds a symlink"
mkdir layout
ln -s /etc/hostname layout/index.json
export INPUT_BUILD_CONTEXTS="base=oci-layout://layout:v1"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::Build context base holds a symlink"
End

# os.walk skips a directory it cannot list, which could hide a symlink buildx opens by name.
It "rejects a local cache holding a directory it cannot list"
Skip if "root lists any directory" running_as_root
mkdir -p cache/blobs
chmod 0311 cache/blobs
export INPUT_CACHE_IMPORT="type=local,src=cache"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::The local cache path in cache-import could not be read to check it for symlinks"
End

# A directory that cannot be searched hides whether a path below it exists.
It "rejects a local cache below a directory it cannot search"
Skip if "root searches any directory" running_as_root
mkdir -p blocked/cache
export INPUT_CACHE_IMPORT="type=local,src=blocked/cache"

When call with_mode 0600 blocked run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::The local cache path in cache-import could not be read to check it for symlinks"
End

# A directory that can be listed but not searched hides what each name in it is, where
# os.path.islink answers False for a symlink buildx opens by name, such as index.json.
It "rejects a local cache it can list but not search"
Skip if "root searches any directory" running_as_root
mkdir cache
ln -s /etc/passwd cache/index.json
export INPUT_CACHE_IMPORT="type=local,src=cache"

When call with_mode 0400 cache run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::The local cache path in cache-import could not be read to check it for symlinks"
End

It "rejects a local cache path that is a file"
: >cache
export INPUT_CACHE_FROM="type=local,src=cache"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::The local cache path in cache-from is not a directory"
End

It "rejects an oci-layout build context that is a symlink to a file"
: >layout-file
ln -s layout-file layout
export INPUT_BUILD_CONTEXTS="base=oci-layout://layout"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::Build context base is not a directory"
End

It "accepts a cache-export dest that does not exist yet"
export INPUT_CACHE_EXPORT="type=local,dest=new-cache,mode=max"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be success
The output should equal ""
End

It "does not walk a local directory build context, which buildx sends without following links"
mkdir shared
ln -s /etc/hostname shared/link
export INPUT_BUILD_CONTEXTS="shared=shared"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be success
The output should equal ""
End
End

Describe "cache inputs"
It "never splits a cache-import spec on whitespace"
export INPUT_CACHE_IMPORT="type=gha --push"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "type=gha --push"
Assert argv_lacks --push
End

It "never splits a cache-from spec on whitespace"
export INPUT_CACHE_FROM="type=gha --push"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "type=gha --push"
Assert argv_lacks --push
End

It "never splits a cache-export spec on whitespace"
export INPUT_CACHE_EXPORT="type=gha --push"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-to "type=gha --push"
Assert argv_lacks --push
End

It "prefers cache-import over cache-from"
export INPUT_CACHE_IMPORT="type=local,src=cache"
export INPUT_CACHE_FROM="type=gha"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "type=local,src=cache"
Assert argv_lacks --cache-from "type=gha"
End

It "strips the trailing newline of a block scalar"
export INPUT_CACHE_FROM="type=gha
"
export INPUT_CACHE_EXPORT="type=gha,mode=max
"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "type=gha"
Assert expect_argv docker --cache-to "type=gha,mode=max"
End

It "adds no local cache, because no later run restores it"
When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert argv_lacks --cache-from
Assert argv_lacks --cache-to
End

It "keeps a local cache path with spaces in one argv entry"
export INPUT_CACHE_EXPORT="type=local,dest=${RUNNER_TEMP}/my cache"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-to "type=local,dest=${RUNNER_TEMP}/my cache"
End
End

Describe "registry cache scope"
# The registry cache needs the login step, which runs only on a push.
push_build() {
  export INPUT_PUSH="true"
  write_docker_build_metadata
}
Before 'push_build'

It "reads and writes the reserved tag on the default branch"
When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "${CACHE_IMAGE}:default-branch" --cache-to "${CACHE_IMAGE}:default-branch,mode=max"
End

It "lets a branch read the default branch's tag but write only its own"
export GITHUB_REF="refs/heads/feature/x"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "${CACHE_IMAGE}:default-branch" \
  --cache-from "${CACHE_IMAGE}:refs-heads-feature-x-2816295230" --cache-to "${CACHE_IMAGE}:refs-heads-feature-x-2816295230,mode=max"
End

# The number after the ref is the ref's POSIX cksum.
It "lets a push to a tag write the tag's own cache tag"
export GITHUB_REF="refs/tags/v1.0.0"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-to "${CACHE_IMAGE}:refs-tags-v1.0.0-4041513032,mode=max"
End

It "does not let a branch named after the reserved tag write it"
export GITHUB_REF="refs/heads/default-branch"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-to "${CACHE_IMAGE}:refs-heads-default-branch-4053517042,mode=max"
End

It "never writes the reserved tag when the event does not name the default branch"
printf '%s' '{}' >event.json

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-to "${CACHE_IMAGE}:refs-heads-main-4103533966,mode=max"
End

# Other events run with a branch's ref but can build code from elsewhere, so they read the
# default branch's tag and write no tag a later build reads.
It "lets pull_request_target on the default branch read the cache but write none"
export GITHUB_EVENT_NAME="pull_request_target"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "${CACHE_IMAGE}:default-branch"
Assert argv_lacks --cache-to
End

It "does not let pull_request_target into a release branch write that branch's tag"
export GITHUB_EVENT_NAME="pull_request_target"
export GITHUB_REF="refs/heads/release"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "${CACHE_IMAGE}:default-branch"
Assert argv_lacks --cache-from "${CACHE_IMAGE}:refs-heads-release-1545520920"
Assert argv_lacks --cache-to
End

It "does not let workflow_run write the cache"
export GITHUB_EVENT_NAME="workflow_run"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert argv_lacks --cache-to
End

It "does not let a pull request write the cache"
export GITHUB_EVENT_NAME="pull_request"
export GITHUB_REF="refs/pull/7/merge"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "${CACHE_IMAGE}:default-branch"
Assert argv_lacks --cache-to
End

It "reads the default branch's cache and writes none when the event name is unset"
unset GITHUB_EVENT_NAME

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert argv_lacks --cache-to
End

It "lets a scheduled run on the default branch write the reserved tag"
export GITHUB_EVENT_NAME="schedule"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-to "${CACHE_IMAGE}:default-branch,mode=max"
End

It "reduces a ref to tag characters, so it cannot add cache attributes"
export GITHUB_REF="refs/heads/fix,mode=min/#1"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-to "${CACHE_IMAGE}:refs-heads-fix-mode-min--1-4287747635,mode=max"
End

# a/b and a-b reduce to the same characters; the checksum keeps their tags apart.
It "gives refs/heads/a/b its own tag"
export GITHUB_REF="refs/heads/a/b"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-to "${CACHE_IMAGE}:refs-heads-a-b-3830432123,mode=max"
End

It "gives refs/heads/a-b its own tag"
export GITHUB_REF="refs/heads/a-b"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-to "${CACHE_IMAGE}:refs-heads-a-b-3892222069,mode=max"
End

# This ref's cksum has ten digits, so its tag is exactly 128 characters.
It "keeps a long ref within the registry's 128-character tag limit"
long_name=$(printf 'c%.0s' $(seq 1 200))
export GITHUB_REF="refs/heads/${long_name}"
tag="refs-heads-$(printf 'c%.0s' $(seq 1 106))-3679364568"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-to "${CACHE_IMAGE}:${tag},mode=max"
End

It "skips the registry cache when no ref is available"
unset GITHUB_REF

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert argv_lacks --cache-from
Assert argv_lacks --cache-to
End

It "skips the registry cache without a push, even with a token, because the login step has not run"
export INPUT_PUSH="false"
export INPUT_TOKEN="ghp_fixture_0000000000000000000000000000"
export GITHUB_TOKEN="ghp_fixture_0000000000000000000000000000"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert argv_lacks --cache-from
Assert argv_lacks --cache-to
End

It "lets cache-export replace the registry cache export"
export INPUT_CACHE_EXPORT="type=gha,mode=max"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "${CACHE_IMAGE}:default-branch" --cache-to "type=gha,mode=max"
Assert argv_lacks --cache-to "${CACHE_IMAGE}:default-branch,mode=max"
End
End

Describe "registry cache reference"
# The repository is lower-cased, and each character outside [a-z0-9._/-] becomes "-".
Parameters
"Owner/Repo" "owner/repo"
"my.org_x/Repo-1" "my.org_x/repo-1"
"Owner/Repo+Name@1" "owner/repo-name-1"
"Owner/Repo(x)|y" "owner/repo-x--y"
End

It "normalizes $1 to $2"
export INPUT_PUSH="true"
write_docker_build_metadata
export GITHUB_REPOSITORY="$1"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "type=registry,ref=ghcr.io/$2/cache/app:default-branch"
End
End

Describe "registry cache per image"
# Each image has its own cache repository, so two images built on one ref keep their caches
# apart. The image name is normalized the same way as the repository. An image in the
# repository owner's ghcr.io namespace, such as the default one, is cached under its name there,
# so it shares a path with the bare name; the action comments on why that is accepted.
Parameters
"worker" "worker"
"registry.example.com/ns/app" "registry.example.com/ns/app"
"App,mode=min" "app-mode-min"
"ghcr.io/acme/app" "app"
"app" "app"
"ghcr.io/acme/tools/lint" "tools/lint"
"ghcr.io/other/app" "ghcr.io/other/app"
End

It "reads and writes the cache of image $1 at cache/$2"
export INPUT_PUSH="true"
write_docker_build_metadata
image_name "$1"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "type=registry,ref=ghcr.io/acme/app/cache/$2:default-branch" \
  --cache-to "type=registry,ref=ghcr.io/acme/app/cache/$2:default-branch,mode=max"
End
End

Describe "registry cache reference length"
# A reference name is at most 255 characters. ghcr.io/acme/app/cache/ is 23 of them, so an
# image path of 232 characters still fits and one of 233 is replaced by its cksum.
long_path() { printf 'a%.0s' $(seq 1 "$1"); }
push_build() {
  export INPUT_PUSH="true"
  write_docker_build_metadata
}
Before 'push_build'

It "keeps an image path that fits in 255 characters"
image_name "ghcr.io/acme/$(long_path 232)"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "type=registry,ref=ghcr.io/acme/app/cache/$(long_path 232):default-branch" \
  --cache-to "type=registry,ref=ghcr.io/acme/app/cache/$(long_path 232):default-branch,mode=max"
End

It "reads and writes a longer image's cache under its checksum"
image_name "ghcr.io/acme/$(long_path 233)"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --cache-from "type=registry,ref=ghcr.io/acme/app/cache/2363063642:default-branch" \
  --cache-to "type=registry,ref=ghcr.io/acme/app/cache/2363063642:default-branch,mode=max"
End
End

Describe "platform lists"
It "reads spaces and empty items out of architectures"
export INPUT_PUSH="true"
export INPUT_ARCHITECTURES=" linux/amd64 , ,linux/arm64 ,"
write_docker_build_metadata

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker build --platform=linux/amd64,linux/arm64 --tag app:v1.0.0
End

It "builds the first platform alone without a push, empty items aside"
export INPUT_ARCHITECTURES=",linux/arm64,linux/amd64"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Local build mode: restricting to single platform: linux/arm64"
Assert expect_argv docker build --platform=linux/arm64 --tag app:v1.0.0
End

# validate.py accepts a platform named twice, which would put two images of one platform in
# the image index.
It "builds a platform named twice once, where it first appears"
export INPUT_PUSH="true"
export INPUT_ARCHITECTURES="linux/arm64,linux/amd64, linux/arm64,linux/amd64"
write_docker_build_metadata

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker build --platform=linux/arm64,linux/amd64 --tag app:v1.0.0
End
End

Describe "platform-build-args"
IMAGETOOLS_HELP="      --metadata-file string   Write create result metadata to a file"

# A fresh session, so these mocks come before the file's catch-all `buildx build *`. Each
# platform's build writes its own digest and imagetools the joined image's, so an example can
# tell which reference went where. $1 is what imagetools create --help prints, $2 what the
# linux/arm64 build writes, and $3 how imagetools create exits.
per_platform_mocks() {
  harness_reset
  image_name app
  export HARNESS_MOCK_WRITES_OPTION="--metadata-file"
  export HARNESS_MOCK_WRITES_CONTENT='{"containerimage.digest":"sha256:fixture"}'
  local arm64_metadata='{"containerimage.digest":"sha256:arm64"}'
  [ "$#" -lt 2 ] || arm64_metadata="$2"
  mock_command docker "buildx imagetools create --help" "${1-$IMAGETOOLS_HELP}"
  mock_command docker "buildx imagetools create --metadata-file=*" "" "${3:-0}" \
    '{"containerimage.descriptor":{"digest":"sha256:joined"},"image.name":"app:v1.0.0"}'
  mock_command docker "buildx build --platform=linux/amd64 *" "" 0 '{"containerimage.digest":"sha256:amd64"}'
  mock_command docker "buildx build --platform=linux/arm64 *" "" 0 "$arm64_metadata"
  mock_command docker "buildx build *" ""
  mock_command docker "inspect *" "sha256:fixture"
}

two_platform_push() {
  export INPUT_PUSH="true"
  export INPUT_ARCHITECTURES="linux/amd64,linux/arm64"
  export INPUT_PLATFORM_BUILD_ARGS='{"linux/amd64": "ARCH=amd64", "linux/arm64": "ARCH=arm64,LIB=aarch64"}'
  per_platform_mocks
}
Before 'two_platform_push'

# Succeeds when the one buildx build call for platform $1 received the entries after it next
# to each other, as expect_argv checks any call.
platform_argv() {
  python3 - "${HARNESS_SESSION:?HARNESS_SESSION not set}/calls.jsonl" "$@" <<'PY'
import json, sys
path, platform, *want = sys.argv[1:]
with open(path, encoding="utf-8") as f:
    argvs = [
        call[1:]
        for call in map(json.loads, f)
        if call[0] == "docker" and call[1:3] == ["buildx", "build"] and f"--platform={platform}" in call
    ]
if len(argvs) == 1 and any(argvs[0][i : i + len(want)] == want for i in range(len(argvs[0]))):
    sys.exit(0)
sys.stderr.write(f"platform_argv: {want} not found in the one build for {platform}: {argvs}\n")
sys.exit(1)
PY
}

It "pushes each platform by digest, with its own arguments after build-args', then joins them under the tag"
export INPUT_BUILD_ARGS="COMMON=1,ARCH=generic"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build for linux/amd64 attempt 1 of 1"
The output should include "Build for linux/arm64 attempt 1 of 1"
The output should include "Index push attempt 1 of 1"
Assert platform_argv linux/amd64 --build-arg COMMON=1 --build-arg ARCH=generic --build-arg ARCH=amd64 --cache-from
Assert platform_argv linux/arm64 --build-arg COMMON=1 --build-arg ARCH=generic --build-arg ARCH=arm64 --build-arg LIB=aarch64 --cache-from
Assert platform_argv linux/amd64 --output 'type=image,"name=app",push-by-digest=true,name-canonical=true,push=true' \
  --provenance=mode=min --sbom=true
Assert platform_argv linux/arm64 --output 'type=image,"name=app",push-by-digest=true,name-canonical=true,push=true' \
  --provenance=mode=min --sbom=true
Assert expect_argv docker --tag app:v1.0.0 app@sha256:amd64 app@sha256:arm64
Assert argv_lacks --push
Assert argv_lacks --tag app:v1.0.0 --build-arg
Assert expect_output digest "sha256:joined"
Assert expect_output image-ref "app@sha256:joined"
The contents of file "${GITHUB_OUTPUT}" should include '"containerimage.descriptor"'
End

It "reads and writes registry cache tags of each platform's own on the default branch"
When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Index push attempt 1 of 1"
Assert platform_argv linux/amd64 --cache-from "${CACHE_IMAGE}:default-branch-linux-amd64" \
  --cache-to "${CACHE_IMAGE}:default-branch-linux-amd64,mode=max"
Assert platform_argv linux/arm64 --cache-from "${CACHE_IMAGE}:default-branch-linux-arm64" \
  --cache-to "${CACHE_IMAGE}:default-branch-linux-arm64,mode=max"
Assert argv_lacks --cache-from "${CACHE_IMAGE}:default-branch"
End

It "lets a branch read each platform's default-branch tag and write its own"
export GITHUB_REF="refs/heads/feature/x"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Index push attempt 1 of 1"
Assert platform_argv linux/arm64 --cache-from "${CACHE_IMAGE}:default-branch-linux-arm64" \
  --cache-from "${CACHE_IMAGE}:refs-heads-feature-x-linux-arm64-2816295230" \
  --cache-to "${CACHE_IMAGE}:refs-heads-feature-x-linux-arm64-2816295230,mode=max"
End

# The checksum ends every ref's tag, so a suffix ending in digits cannot stand in for it: the
# ref refs/heads/x-386 with no suffix, and refs/heads/x with -linux-386, get different tags.
It "ends each platform's ref tag in the ref's checksum, after the platform"
export GITHUB_REF="refs/heads/x"
export INPUT_ARCHITECTURES="linux/amd64,linux/386"
export INPUT_PLATFORM_BUILD_ARGS='{"linux/386": "ARCH=386"}'
sum=$(printf '%s' "refs/heads/x" | cksum | cut -d' ' -f1)

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Index push attempt 1 of 1"
Assert platform_argv linux/386 --cache-to "${CACHE_IMAGE}:refs-heads-x-linux-386-${sum},mode=max"
End

# The ref is cut shorter by the platform's suffix, so the tag is still exactly 128 characters.
It "keeps a long ref's tag of each platform within 128 characters"
long_name=$(printf 'c%.0s' $(seq 1 200))
export GITHUB_REF="refs/heads/${long_name}"
export INPUT_ARCHITECTURES="linux/amd64,linux/arm/v7"
export INPUT_PLATFORM_BUILD_ARGS='{"linux/arm/v7": "ARCH=arm"}'
tag="refs-heads-$(printf 'c%.0s' $(seq 1 93))-linux-arm-v7-3679364568"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Index push attempt 1 of 1"
Assert test "${#tag}" -eq 128
Assert platform_argv linux/arm/v7 --cache-to "${CACHE_IMAGE}:${tag},mode=max"
End

# As with one build, these events can build code from elsewhere: each platform reads its
# default-branch tag, and --file follows it, so no ref's tag is read and none is written.
Context "on an event that writes no cache"
Parameters
"pull_request_target" "refs/heads/main"
"pull_request_target" "refs/heads/release"
"workflow_run" "refs/heads/main"
End

It "lets $1 on $2 read each platform's default-branch tag but write none"
export GITHUB_EVENT_NAME="$1"
export GITHUB_REF="$2"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Index push attempt 1 of 1"
Assert platform_argv linux/amd64 --cache-from "${CACHE_IMAGE}:default-branch-linux-amd64" --file
Assert platform_argv linux/arm64 --cache-from "${CACHE_IMAGE}:default-branch-linux-arm64" --file
Assert argv_lacks --cache-to
End
End

It "gives every platform's build cache-import and cache-export as given, in place of the registry cache export"
export INPUT_CACHE_IMPORT="type=gha"
export INPUT_CACHE_EXPORT="type=gha,mode=max"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Index push attempt 1 of 1"
Assert platform_argv linux/amd64 --cache-from "type=gha"
Assert platform_argv linux/arm64 --cache-from "type=gha"
Assert platform_argv linux/amd64 --cache-to "type=gha,mode=max"
Assert platform_argv linux/arm64 --cache-to "type=gha,mode=max"
Assert argv_lacks --cache-to "${CACHE_IMAGE}:default-branch-linux-amd64,mode=max"
End

It "keeps a quote in the image name inside the name field of the output"
export HARNESS_STEP_OUTPUTS='{"image-name":{"outputs":{"name":"app\",push=false"}}}'

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Index push attempt 1 of 1"
Assert platform_argv linux/amd64 --output 'type=image,"name=app"",push=false",push-by-digest=true,name-canonical=true,push=true'
Assert expect_argv docker --tag 'app",push=false:v1.0.0' 'app",push=false@sha256:amd64'
End

It "builds one pushed platform in one call, with its own arguments and the shared cache tags"
export INPUT_ARCHITECTURES="linux/arm64"
export INPUT_PLATFORM_BUILD_ARGS='{"linux/arm64": "ARCH=arm64,LIB=aarch64"}'

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker build --platform=linux/arm64 --tag app:v1.0.0 --build-arg ARCH=arm64 --build-arg LIB=aarch64
Assert expect_argv docker --cache-from "${CACHE_IMAGE}:default-branch"
Assert expect_argv docker --push
Assert argv_lacks --tag app:v1.0.0 app@sha256:arm64
Assert expect_output image-ref "app@sha256:arm64"
End

# push false builds only the first platform; the second is still requested, so its key stands.
It "builds the first platform with its own arguments without a push"
export INPUT_PUSH="false"
export INPUT_ARCHITECTURES="linux/arm64,linux/amd64"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker build --platform=linux/arm64 --tag app:v1.0.0 --build-arg ARCH=arm64 --build-arg LIB=aarch64
Assert argv_lacks --build-arg ARCH=amd64
Assert expect_argv docker --load
End

Context "with no platform named"
Parameters
"an empty object" "{}"
"a blank value" "  "
End

It "keeps one call for every platform with $1"
export INPUT_PLATFORM_BUILD_ARGS="$2"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker build --platform=linux/amd64,linux/arm64 --tag app:v1.0.0
Assert argv_lacks --tag app:v1.0.0 app@sha256:amd64
End
End

It "says in a dry run that each platform is built on its own, and builds nothing"
export INPUT_DRY_RUN="true"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "[DRY RUN] Would build each platform on its own and join them under the tag: linux/amd64,linux/arm64"
Assert argv_lacks buildx build
End

Context "with a key for a platform not requested"
Parameters
"a push" "true" "false"
"a dry run" "true" "true"
"a local build" "false" "false"
End

It "fails before $1"
export INPUT_PUSH="$2"
export INPUT_DRY_RUN="$3"
export INPUT_PLATFORM_BUILD_ARGS='{"linux/amd64": "A=1", "linux/arm/v7": "A=2"}'

When call run_step "${ACTION_DIR}" "build"
The status should be failure
The output should include "::error::platform-build-args names linux/arm/v7, which is not among the platforms requested: linux/amd64,linux/arm64"
Assert argv_lacks buildx build
End
End

It "checks keys against the detected platforms when auto-detect-platforms is on"
export INPUT_AUTO_DETECT_PLATFORMS="true"
export HARNESS_STEP_OUTPUTS='{"image-name":{"outputs":{"name":"app"}},"detect-platforms":{"outputs":{"platforms":"linux/amd64"}}}'

When call run_step "${ACTION_DIR}" "build"
The status should be failure
The output should include "::error::platform-build-args names linux/arm64, which is not among the platforms requested: linux/amd64"
Assert argv_lacks buildx build
End

Context "with a value that is not a JSON object"
Parameters
"an array" '["linux/amd64"]'
"a string" '"linux/amd64"'
"malformed JSON" '{bad'
End

It "fails on $1, should one get past validation"
export INPUT_PLATFORM_BUILD_ARGS="$2"

When call run_step "${ACTION_DIR}" "build"
The status should be failure
The output should include "::error::platform-build-args must be a JSON object"
Assert argv_lacks buildx build
End
End

# validate.py refuses both keys. The step names a stray key with each character outside
# [a-z0-9/] replaced, so neither form of workflow command reaches the log through it.
Context "with a key that got past validation"
NEW_LINE_COMMAND="
::warning::"
Parameters
"a line break" '{"linux/amd64\n::warning::injected": "A=1"}' "linux/amd64???warning??injected"
"##[" '{"linux/amd64##[warning]injected": "A=1"}' "linux/amd64???warning?injected"
End

It "keeps one with $1 from writing a workflow command"
export INPUT_PLATFORM_BUILD_ARGS="$2"

When call run_step "${ACTION_DIR}" "build"
The status should be failure
The output should include "::error::platform-build-args names $3, which is not among the platforms requested"
The output should not include "##["
The output should not include "$NEW_LINE_COMMAND"
End
End

It "stops before pushing anything when Buildx's imagetools create cannot write metadata"
per_platform_mocks "Usage:  docker buildx imagetools create [OPTIONS] [SOURCE...]"

When call run_step "${ACTION_DIR}" "build"
The status should be failure
The output should include "::error::platform-build-args with several platforms to push needs Buildx v0.32.0 or later;"
The output should include "update the runner's Buildx, or set buildx-version, whose download is not verified"
Assert argv_lacks buildx build
End

It "stops before joining when a platform's build reports no digest"
per_platform_mocks "$IMAGETOOLS_HELP" '{}'

When call run_step "${ACTION_DIR}" "build"
The status should be failure
The output should include "::error::buildx reported no digest for the linux/arm64 image"
Assert argv_lacks --tag app:v1.0.0
The contents of file "${GITHUB_OUTPUT}" should not include "image-ref="
End

It "fails when imagetools cannot join the platforms"
per_platform_mocks "$IMAGETOOLS_HELP" '{"containerimage.digest":"sha256:arm64"}' 1

When call run_step "${ACTION_DIR}" "build"
The status should be failure
The output should include "Index push attempt 1 of 1"
The output should not include "Index push attempt 2"
The output should include "::error::Index push failed after 1 attempts"
The contents of file "${GITHUB_OUTPUT}" should not include "image-ref="
End
End

Describe "other arguments"
It "keeps a dash-leading context from being read as a flag"
export INPUT_CONTEXT="--no-cache"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker -- "--no-cache"
End

It "passes the verbose option as its own entry"
export INPUT_VERBOSE="true"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --load --progress=plain
End
End

Describe "attestations"
# Buildx sends --provenance=true with no mode, which BuildKit takes as max: that provenance
# records each build argument's value.
It "attaches min-level provenance and an SBOM when pushing, without a format flag"
export INPUT_PUSH="true"
export INPUT_SBOM_FORMAT="spdx-json"
write_docker_build_metadata

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --push --provenance=mode=min --sbom=true
Assert argv_lacks --provenance=true
Assert argv_lacks --sbom-format=spdx-json
End

It "omits attestations from a local load, which the docker exporter rejects"
export INPUT_SBOM_FORMAT="spdx-json"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker --load
Assert argv_lacks --provenance=mode=min
Assert argv_lacks --sbom=true
Assert argv_lacks --sbom-format=spdx-json
End

# The metadata file becomes the metadata output, and the provenance Buildx would add to it
# records each build argument's value.
It "leaves the build's provenance out of the metadata file"
When call step_value "$ACTION_DIR" build env.BUILDX_METADATA_PROVENANCE
The output should equal "disabled"
End

# setup-buildx makes its builder the current one, which another job sharing the runner's
# Docker configuration can change; every step that calls buildx names the builder instead.
Context "with the builder named"
Parameters
"detect-platforms"
"build"
"verify"
End

It "runs the $1 step's buildx calls on the builder setup-buildx made"
When call step_value "$ACTION_DIR" "$1" env.BUILDX_BUILDER
The output should equal '${{ steps.buildx.outputs.name }}'
End
End

Context "with build metadata written"
Before 'write_docker_build_metadata'

It "emits no SBOM location, because buildx metadata has none to read"
When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
The contents of file "${GITHUB_OUTPUT}" should include "containerimage.digest"
The contents of file "${GITHUB_OUTPUT}" should not include "sbom-location"
End
End
End

It "writes no input value to GITHUB_OUTPUT"
export INPUT_BUILD_ARGS="A=1
injected_args=1"
export INPUT_BUILD_CONTEXTS="a=b
injected_contexts=1"
export INPUT_SECRETS="a=b
injected_secrets=1"
export INPUT_CACHE_IMPORT="type=gha
injected_from=1"
export INPUT_CACHE_EXPORT="type=gha
injected_to=1"

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
The contents of file "${GITHUB_OUTPUT}" should not include "injected"
End

# Buildx refuses an empty context, so an empty one is the input's default. That every step
# reading an input falls back to its default is _tests/unit/empty-inputs's check.
It "builds the workspace for an empty context"
export INPUT_CONTEXT=""

When call run_step "${ACTION_DIR}" "build"
The status should be success
The output should include "Build attempt 1 of 1"
Assert expect_argv docker -- .
End
End
