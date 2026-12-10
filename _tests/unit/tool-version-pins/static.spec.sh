#!/usr/bin/env shellspec
# Static checks across every action.yml: nothing fetches a tool at a floating version, and every
# pin is written in a shape Renovate tracks: the githubActionsVersions preset, or one of the
# repository's own managers in .github/renovate.json. The per-action tool-pins.spec.sh files test
# what each action does with its pins.

Describe "tool version pins"
CHECK_PINS="${PROJECT_ROOT}/_tests/unit/tool-version-pins/check_pins.py"

Describe "every action in this repository"
It "fetches nothing at a floating version and keeps its pins trackable"
When call _harness_python "${CHECK_PINS}" "${PROJECT_ROOT}"
The status should be success
The stdout should match pattern "checked * renovate comments"
End
End

Describe "the check itself"
before() {
  TREE=$(mktemp -d)
  mkdir -p "${TREE}/sample"
}
BeforeEach 'before'

after() {
  rm -rf "${TREE}"
}
AfterEach 'after'

# A tree holding one action, with one valid pin so the only violation is the one under test.
write_action() {
  printf '%s\n' \
    "inputs:" \
    "  sample-version:" \
    "    description: 'Sample'" \
    "    default: '${2:-}'" \
    "runs:" \
    "  steps:" \
    "    - name: Pin" \
    "      env:" \
    "        # renovate: datasource=npm depName=sample" \
    "        SAMPLE_VERSION: '1.2.3'" \
    "      run: ${1}" >"${TREE}/sample/action.yml"
}

# A run-time fetch floats with an exact version on the package too: no lockfile pins its
# dependencies, so prettier@3.6.2 through dlx or npx is reported like bare prettier.
Describe "on an action.yml with a floating reference"
Parameters
"corepack prepare pnpm@latest --activate"
"corepack prepare yarn@stable --activate"
"npx --yes prettier --check ."
"npx -y prettier --check ."
"npx prettier --check ."
"npx >out.txt prettier --check ."
"npx>out.txt prettier --check ."
"npx -p prettier prettier --check ."
"npx --package=prettier prettier --check ."
"npx -- prettier --check ."
"bunx prettier --check ."
"bunx --no prettier --check ."
"npx --no-audit prettier --check ."
"CI=1 'npx' prettier --check ."
"sh -c 'npx prettier --check .'"
"env --split-string='sh -c' 'npx prettier --check .'"
"env -S'-i npx prettier --check .'"
"bun x prettier --check ."
"bun x --no prettier --check ."
"bun x prettier --no-install --check ."
"npm exec prettier -- --check ."
"npm x prettier -- --check ."
"npm init vite"
"pnpx prettier --check ."
"uvx ruff check ."
"pipx run ruff check ."
"pnpm dlx prettier --check ."
"pnpm dlx prettier@3.6.2 --check ."
"npx prettier@3.6.2 --check ."
"yarn dlx prettier --check ."
"npx prettier --no --check ."
"bunx prettier --no-install --check ."
"corepack pnpm dlx prettier --check ."
"sh -c \"npx prettier \$files\""
"npm --prefix . exec prettier -- --check ."
"npm --loglevel error --yes exec -- prettier --check ."
"npm --loglevel=error exec prettier -- --check ."
"pnpm -C . dlx prettier --check ."
"yarn --cwd . dlx prettier --check ."
"pnpm create vite"
"bun create vite"
"uv tool run ruff check ."
"uv run --with ruff ruff check ."
"sudo -uroot npx prettier --check ."
"git clone https://example.com/repo@main"
"bun-version: latest"
End

It "fails on: $1"
write_action "$1"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "floating tool reference"
End
End

Describe "on an action.yml that fetches nothing"
Parameters
"npx --no-install prettier --check ."
"npx --no prettier --check ."
"bunx --no-install prettier --check ."
"bun x --no-install prettier --check ."
"command -v npx >/dev/null 2>&1 || exit 1"
"command -v bunx >/dev/null 2>&1 || exit 1"
'echo "::error::running Prettier requires npx"'
'echo "npx is required"'
"npm exec --no -- prettier --check ."
"npm init -y"
"pnpm init"
"uv run ruff check ."
End

It "accepts: $1"
write_action "$1"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be success
The stdout should match pattern "checked * renovate comments"
End
End

It "reads a here-document fed to a shell"
printf '%s\n' "runs:" "  steps:" "    - name: Pin" "      env:" \
  "        # renovate: datasource=npm depName=sample" "        SAMPLE_VERSION: '1.2.3'" \
  "      run: |" "        sh <<'EOF'" "        npx prettier --check ." "        EOF" >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "sample:9: floating tool reference: npx prettier --check ."
End

Describe "on a version input defaulting to a floating keyword"
Parameters
"latest"
"stable"
"lts/*"
End

It "fails on: $1"
write_action "true" "$1"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "defaults to $1"
End
End

Describe "on a renovate comment the preset cannot match"
Parameters
"        SAMPLE: '1.2.3'"
"        sample_version: '1.2.3'"
"        OTHER: 'x'"
End

It "fails on the variable line: $1"
printf '%s\n' "runs:" "  steps:" "    - run: true" "      env:" \
  "        # renovate: datasource=npm depName=sample" "$1" >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "outside the preset's shape"
End
End

Describe "on a renovate comment over a range"
Parameters
"^1.2.3"
"latest"
"1"
"1.2"
"1.2.3 - 2.0.0"
End

It "fails on the value: $1"
printf '%s\n' "runs:" "  steps:" "    - run: true" "      env:" \
  "        # renovate: datasource=npm depName=sample" "        SAMPLE_VERSION: '$1'" >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "not an exact version: $1"
End
End

# setup-php installs the newest patch of the major.minor it is given.
It "accepts major.minor for the PHP pin only"
printf '%s\n' "runs:" "  steps:" "    - run: true" "      env:" \
  "        # renovate: datasource=github-tags depName=php/php-src" "        DEFAULT_VERSION: '8.5'" >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be success
The stdout should match pattern "checked * renovate comments"
End

# A version pinned where no renovate comment reaches it goes stale, as the .NET 7.0 and Go 1.24
# defaults did.
Describe "on a version input defaulting to a literal version"
Parameters
"3.11"
"v1.2.3"
"24"
End

It "fails on: $1"
write_action "true" "$1"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "input sample-version defaults to $1"
End
End

# The default is read from the YAML value, so a comment after it changes nothing.
It "fails on a literal version default with a comment after it"
printf '%s\n' "inputs:" "  sample-version:" "    default: '3.11' # Python fallback" "runs:" "  steps:" \
  "    - run: true" "      env:" "        # renovate: datasource=npm depName=sample" "        SAMPLE_VERSION: '1.2.3'" \
  >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "sample:3: input sample-version defaults to 3.11"
End

It "accepts a version file, an expression default, and an empty or null default"
printf '%s\n' "inputs:" "  package-version:" "    default: \${{ github.event.release.tag_name }}" \
  "  go-version:" "    default: ''" "  node-version:" "    default:" "runs:" "  steps:" "    - uses: a/b@1" \
  "      env:" "        # renovate: datasource=npm depName=sample" "        SAMPLE_VERSION: '1.2.3'" \
  "      with:" "        node-version-file: '.nvmrc'" "        version: \${{ env.SAMPLE_VERSION }}" \
  >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be success
The stdout should match pattern "checked * renovate comments"
End

Describe "on a *_VERSION env entry with no renovate comment"
Parameters
"'2.0.0'"
"2.0.0"
"\"v2.0.0\""
"latest"
"'lts/*'"
"24.\${{ inputs.minor }}"
End

It "fails on: $1"
printf '%s\n' "runs:" "  steps:" "    - run: true" "      env:" \
  "        # renovate: datasource=npm depName=sample" "        SAMPLE_VERSION: '1.2.3'" \
  "        DEFAULT_VERSION: $1" >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "sample:7: DEFAULT_VERSION pins"
The stdout should include "with no renovate comment"
End
End

Describe "on a version an expression falls back to"
Parameters
"        go-version: \${{ inputs.go-version || '1.24' }}"
"        DEFAULT_VERSION: \${{ inputs.dotnet-version || \"7.0\" }}"
"        node-version: \${{ inputs.node-version || 'lts/*' }}"
"        node-version: \${{ inputs.node-version || 24 }}"
End

It "fails on: $1"
printf '%s\n' "runs:" "  steps:" "    - uses: a/b@1" "      env:" \
  "        # renovate: datasource=npm depName=sample" "        SAMPLE_VERSION: '1.2.3'" \
  "      with:" "$1" >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "sample:8:"
The stdout should include "falls back to a version no renovate comment tracks"
End
End

# The preset matches only a *_VERSION env line, so a version in a with: input is never tracked.
Describe "on a literal version or selector given to a step's input"
Parameters
"'24'"
"3.14"
"\"v1.2.3\""
"latest"
"stable"
"24.\${{ inputs.node-minor }}"
End

It "fails on: $1"
printf '%s\n' "runs:" "  steps:" "    - uses: a/b@1" "      env:" \
  "        # renovate: datasource=npm depName=sample" "        SAMPLE_VERSION: '1.2.3'" \
  "      with:" "        node-version: $1" >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "sample:8: node-version pins"
The stdout should include "with no renovate comment"
End
End

It "accepts a step input that reads its version from a tracked env entry"
printf '%s\n' "runs:" "  steps:" "    - uses: a/b@1" "      env:" \
  "        # renovate: datasource=npm depName=sample" "        SAMPLE_VERSION: '1.2.3'" \
  "      with:" "        node-version: \${{ env.SAMPLE_VERSION }}" >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be success
The stdout should match pattern "checked * renovate comments"
End

It "does not read a version line inside a here-document as a pin"
printf '%s\n' "runs:" "  steps:" "    - shell: sh" "      env:" \
  "        # renovate: datasource=npm depName=sample" "        SAMPLE_VERSION: '1.2.3'" \
  "      run: |" "        cat >config.yml <<EOF" "        version: \"2\"" "        OTHER_VERSION: 9.9.9" "        EOF" \
  >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be success
The stdout should match pattern "checked * renovate comments"
End

# Renovate's managers read the repository's own composite actions too.
It "checks an action under .github/actions"
write_action "true"
mkdir -p "${TREE}/.github/actions/ci"
printf '%s\n' "runs:" "  steps:" "    - uses: a/b@1" "      with:" "        node-version: '24'" \
  >"${TREE}/.github/actions/ci/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "ci:5: node-version pins 24 with no renovate comment"
End

It "accepts a count an expression falls back to"
printf '%s\n' "outputs:" "  errors:" "    value: \${{ steps.check.outputs.errors || '0' }}" "runs:" "  steps:" \
  "    - run: true" "      env:" "        # renovate: datasource=npm depName=sample" "        SAMPLE_VERSION: '1.2.3'" \
  >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be success
The stdout should match pattern "checked * renovate comments"
End

It "fails on an env reference its own step does not define"
printf '%s\n' "runs:" "  steps:" "    - uses: a/b@1" "      env:" \
  "        # renovate: datasource=npm depName=sample" "        SAMPLE_VERSION: '1.2.3'" \
  "      with:" "        version: \${{ env.SAMPL_VERSION }}" >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "env.SAMPL_VERSION is not defined"
End

Describe "on a pin only the repository's own manager reads"
# write_manager [FILE_PATTERN]: a manager that matches a digest-pinned image tag, as
# .github/renovate.json's manager does, in the files FILE_PATTERN (a JSON string, the action.yml
# files by default) names.
write_manager() {
  mkdir -p "${TREE}/.github"
  printf '%s\n' '{"customManagers": [{"customType": "regex",' \
    "\"managerFilePatterns\": [${1:-\"/(^|/)action\\\\.yml$/\"}], \"matchStrings\": [" \
    "\"# renovate: datasource=(?<datasource>\\\\S+) depName=(?<depName>\\\\S+)\\\\s+[A-Z0-9_]+_IMAGE_TAG:\\\\s*'(?<currentValue>[^'@]+)@(?<currentDigest>sha256:[a-f0-9]{64})'\"" \
    ']}]}' >"${TREE}/.github/renovate.json"
}
write_image_pin() {
  printf '%s\n' "runs:" "  steps:" "    - run: true" "      env:" \
    "        # renovate: datasource=docker depName=moby/buildkit" \
    "        DEFAULT_BUILDKIT_IMAGE_TAG: '$1@sha256:$(printf 'a%.0s' $(seq 1 64))'" >"${TREE}/sample/action.yml"
}

It "accepts an exact version the manager matches"
write_manager
write_image_pin "v0.34.2"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be success
The stdout should match pattern "checked * renovate comments"
End

It "still fails on a range the manager matches"
write_manager
write_image_pin "^0.34.2"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "not an exact version: ^0.34.2"
End

It "fails on it when the repository has no such manager"
write_image_pin "v0.34.2"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "outside the preset's shape"
End

It "fails on it when the manager reads other files only, as Renovate would not read the pin"
write_manager '"/^[^/]+/README\\.md$/"'
write_image_pin "v0.34.2"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "outside the preset's shape"
End

It "fails on a manager file pattern that is a glob, which the check does not read"
write_manager '"**/action.yml"'
write_image_pin "v0.34.2"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stderr should include "managerFilePatterns must be /regex/ patterns, not ['**/action.yml']"
End
End

It "fails on a tree with no renovate comments"
printf '%s\n' "runs:" "  steps:" "    - run: true" >"${TREE}/sample/action.yml"
When call _harness_python "${CHECK_PINS}" "${TREE}"
The status should be failure
The stdout should include "no renovate comments found"
End
End
End
