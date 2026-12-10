#!/usr/bin/env shellspec
# Behavior-level tests for docker-publish's `meta` step.
#
# The push itself is docker/build-push-action (a `uses:` step) which the
# harness cannot execute — but `meta` is what decides *what* gets pushed:
# the registry host, the base image name, and the full image:tag list that
# build-push-action consumes. A defect here publishes to the wrong registry or
# under the wrong tag, and it was entirely untested; docker-publish had
# validation specs only (see docs/audit/findings, tests-94a13648).
#
# `meta` reads only env and writes only GITHUB_OUTPUT, so no command mocks are
# needed. `tags` is emitted as a heredoc-delimited multi-line value, so the
# assertions below check the rendered stdout as well as individual output lines.

Describe "docker-publish meta (behavior)"
ACTION_DIR="${PROJECT_ROOT}/docker-publish"

before() {
  shellspec_setup_test_env "docker-publish-behavior-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "docker-publish-behavior-$$"
  harness_reset
}
AfterEach 'after'

Describe "paths on disk"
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

It "accepts a context and Dockerfile that stay in the workspace"
mkdir real
: >real/Dockerfile
ln -s real inside
export INPUT_CONTEXT="inside"
export INPUT_DOCKERFILE="inside/Dockerfile"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be success
The output should equal ""
End

# An empty dockerfile is the input's default, Dockerfile in the workspace, whatever the context.
It "checks the Dockerfile in the workspace when dockerfile is empty"
mkdir app
ln -s /etc/hostname Dockerfile
export INPUT_CONTEXT="app"
export INPUT_DOCKERFILE=""

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::Dockerfile resolves outside the workspace"
End

It "checks the Dockerfile in the workspace when context and dockerfile are empty"
ln -s /etc/hostname Dockerfile
export INPUT_CONTEXT=""
export INPUT_DOCKERFILE=""

When call run_step "${ACTION_DIR}" "build-paths"
The status should be failure
The output should equal "::error::Dockerfile resolves outside the workspace"
End

# The step shares its check with docker-build, which also reads secrets, build contexts and
# caches. docker-publish has none of those inputs, so a value the job's environment gives one
# of their variables must not reach the check.
It "ignores the variables of inputs it does not have"
ln -s /etc/hostname link
export INPUT_SECRETS="a=link"
export INPUT_BUILD_CONTEXTS="b=link"
export INPUT_CACHE_FROM="type=local,src=link"

When call run_step "${ACTION_DIR}" "build-paths"
The status should be success
The output should equal ""
End
End

Describe "registry routing"
# The registry input selects the host prefix. `both` must emit the image twice,
# once per host — inverting or dropping a branch here silently publishes to the
# wrong registry, which no validation spec can catch.
Parameters
"dockerhub" "docker.io/acme/app:1.0.0" "ghcr.io"
"github" "ghcr.io/acme/app:1.0.0" "docker.io"
End

It "routes registry=$1 to $2"
export INPUT_REGISTRY="$1"
export INPUT_IMAGE_NAME="acme/app"
export INPUT_TAGS="1.0.0"

When call run_step "${ACTION_DIR}" "meta"
The status should be success
The stdout should include "$2"
# the other registry must NOT appear
The stdout should not include "$3"
Assert expect_output image-name "acme/app"
End
End

It "emits both registries when registry=both"
export INPUT_REGISTRY="both"
export INPUT_IMAGE_NAME="acme/app"
export INPUT_TAGS="1.0.0"

When call run_step "${ACTION_DIR}" "meta"
The status should be success
The stdout should include "docker.io/acme/app:1.0.0"
The stdout should include "ghcr.io/acme/app:1.0.0"
End

It "produces the full image x tag cross product"
# 2 registries x 3 tags = 6 entries. A nesting bug that iterates only the
# outer loop would still emit a plausible-looking subset, so every one of the
# six is asserted rather than just the count.
export INPUT_REGISTRY="both"
export INPUT_IMAGE_NAME="acme/app"
export INPUT_TAGS="1.0.0,latest,sha-abc1234"

When call run_step "${ACTION_DIR}" "meta"
The status should be success
The stdout should include "docker.io/acme/app:1.0.0"
The stdout should include "docker.io/acme/app:latest"
The stdout should include "docker.io/acme/app:sha-abc1234"
The stdout should include "ghcr.io/acme/app:1.0.0"
The stdout should include "ghcr.io/acme/app:latest"
The stdout should include "ghcr.io/acme/app:sha-abc1234"
End

It "falls back to the lowercased repository when image-name is empty"
# GitHub repository names are case-preserving but Docker image names must be
# lowercase, so the fallback has to fold case or the push fails on a repo with
# capitals.
export INPUT_REGISTRY="github"
export INPUT_IMAGE_NAME=""
export INPUT_TAGS="1.0.0"
export GITHUB_REPOSITORY="Acme/MixedCase-App"

When call run_step "${ACTION_DIR}" "meta"
The status should be success
The stdout should include "ghcr.io/acme/mixedcase-app:1.0.0"
Assert expect_output image-name "acme/mixedcase-app"
End

It "rejects a tag containing whitespace"
# A tag with a space would be split by the consumer into two bogus refs.
export INPUT_REGISTRY="dockerhub"
export INPUT_IMAGE_NAME="acme/app"
export INPUT_TAGS="1.0.0,bad tag"

When call run_step "${ACTION_DIR}" "meta"
The status should be failure
The stdout should include "::error::Invalid tag"
End

It "does not glob-expand a tag against the working directory"
# The tag loop runs under `set -f`. Reverting that would let a tag like `*`
# expand against $PWD, so files are planted here that WOULD match.
: >1.0.0
: >latest
export INPUT_REGISTRY="dockerhub"
export INPUT_IMAGE_NAME="acme/app"
export INPUT_TAGS="*"

When call run_step "${ACTION_DIR}" "meta"
The status should be success
The stdout should include "docker.io/acme/app:*"
The stdout should not include "docker.io/acme/app:1.0.0"
End

# Reads GITHUB_OUTPUT the way the runner does: a `tags<<delim` line opens a block
# that only a line equal to delim closes. Prints `unexpected:<line>` for a line outside
# the block that is not `key=value`, each value line as `value:<line>`, then
# `closed=yes|no`, then `extra=` with any `key=value` keys after the block.
parse_tags_output() {
  awk '
    !seen && /^tags<</ { seen = 1; open = 1; delim = substr($0, 7); next }
    seen && open { if ($0 == delim) open = 0; else print "value:" $0; next }
    $0 != "" && $0 !~ /^[^=]+=/ { print "unexpected:" $0; next }
    seen && /^[^=]+=/ { split($0, a, "="); keys = keys sep a[1]; sep = " " }
    END { print "closed=" (seen && !open ? "yes" : "no"); print "extra=" keys }
  ' "$GITHUB_OUTPUT"
}

tags_delimiter() { sed -En 's/^tags<<//p' "$GITHUB_OUTPUT"; }

# Two runs of the step, compared; a fixed delimiter of any spelling fails this.
delimiters_differ() {
  run_step "${ACTION_DIR}" "meta" >/dev/null
  first=$(tags_delimiter)
  : >"$GITHUB_OUTPUT"
  run_step "${ACTION_DIR}" "meta" >/dev/null
  second=$(tags_delimiter)
  [ -n "$first" ] && [ -n "$second" ] && [ "$first" != "$second" ]
}

It "writes only lines the runner accepts for ordinary input"
export INPUT_REGISTRY="dockerhub"
export INPUT_IMAGE_NAME="acme/app"
export INPUT_TAGS="1.0.0"

When call run_step "${ACTION_DIR}" "meta"
The status should be success
The line 1 of result of function parse_tags_output should equal "value:docker.io/acme/app:1.0.0"
The line 2 of result of function parse_tags_output should equal "closed=yes"
The lines of result of function parse_tags_output should equal 3
End

It "uses a different delimiter on every run"
export INPUT_REGISTRY="dockerhub"
export INPUT_IMAGE_NAME="acme/app"
export INPUT_TAGS="1.0.0"

When call delimiters_differ
The status should be success
End

It "keeps a line equal to the old fixed delimiter inside the tags value"
# With a fixed `EOF` delimiter, a value line that says EOF closes the block
# early and the lines after it parse as extra output keys. The image name carries
# such a line here. validate.py rejects it in a real run; run alone, the step still
# has to write a well-formed block. The image-name output ahead of the block is not
# protected, which is the `unexpected:` line.
export INPUT_REGISTRY="dockerhub"
export INPUT_IMAGE_NAME="acme/app
EOF
injected=1"
export INPUT_TAGS="1.0.0"

When call run_step "${ACTION_DIR}" "meta"
The status should be success
The line 1 of result of function parse_tags_output should equal "unexpected:EOF"
The line 2 of result of function parse_tags_output should equal "value:docker.io/acme/app"
The line 3 of result of function parse_tags_output should equal "value:EOF"
The line 4 of result of function parse_tags_output should equal "value:injected=1:1.0.0"
The line 5 of result of function parse_tags_output should equal "closed=yes"
The line 6 of result of function parse_tags_output should equal "extra="
The lines of result of function parse_tags_output should equal 6
End
End
