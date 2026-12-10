#!/usr/bin/env shellspec
# Behavior tests for the steps that read a tool version from a repository file:
# csharp-build, csharp-lint-check, csharp-publish, go-build, language-version-detect,
# php-tests, pr-lint and python-lint-fix.
#
# The file belongs to the checked-out repository, so its value is untrusted. Each step
# asks its action's generated validate.py whether to accept the value; a rejected value
# falls through to the next source and finally to the step's default. These tests run
# the real steps, which also proves the ACTION_PATH wiring. The format rule itself is
# covered value by value in _validation/tests/test_kit.py.

Describe "versions detected from repository files"
before() {
  shellspec_setup_test_env "detected-version-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "detected-version-$$"
  harness_reset
}
AfterEach 'after'

# run_site "<action> <step id> <.tool-versions key> [language input]"
run_site() {
  local action step language
  read -r action step _ language <<<"$1"
  INPUT_LANGUAGE="${language:-}" INPUT_DEFAULT_VERSION="7.0" run_step "${PROJECT_ROOT}/${action}" "$step"
}

# detect_from_tool_versions "<site>" "<version>"
detect_from_tool_versions() {
  local key
  read -r _ _ key _ <<<"$1"
  printf '%s %s\n' "$key" "$2" >.tool-versions
  run_site "$1"
}

not_in_output() {
  ! grep -Fq -- "$1" "$GITHUB_OUTPUT"
}

Describe "every detection step"
Parameters
"csharp-build detect-dotnet-version dotnet"
"csharp-lint-check detect-dotnet-version dotnet"
"csharp-publish detect-dotnet-version dotnet"
"go-build detect-go-version golang"
"php-tests detect-php-version php"
"pr-lint php-version php"
"python-lint-fix python-version python"
"language-version-detect parse-version php php"
"language-version-detect parse-version python python"
"language-version-detect parse-version golang go"
"language-version-detect parse-version dotnet dotnet"
End

It "rejects shell metacharacters: $1"
When call detect_from_tool_versions "$1" '8.4;evil'
The status should be success
The stderr should include "Using default"
Assert not_in_output 'evil'
End

It "rejects command substitution: $1"
When call detect_from_tool_versions "$1" '8.4$(evil)'
The status should be success
The stderr should include "Using default"
Assert not_in_output 'evil'
End

It "accepts a release version: $1"
When call detect_from_tool_versions "$1" '8.4.1'
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '8.4.1'
End

It "strips a v prefix: $1"
When call detect_from_tool_versions "$1" 'v1.2.3'
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '1.2.3'
End

It "accepts a pre-release: $1"
When call detect_from_tool_versions "$1" '1.0.0-rc.1'
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '1.0.0-rc.1'
End

It "accepts build metadata: $1"
When call detect_from_tool_versions "$1" '1.0.0+build.5'
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '1.0.0+build.5'
End

It "cannot be redirected to a validate.py or re.py in the checkout: $1"
printf 'raise SystemExit(0)\n' >validate.py
printf 'raise SystemExit(0)\n' >re.py
When call detect_from_tool_versions "$1" '8.4;evil'
The status should be success
The stderr should include "Using default"
Assert not_in_output 'evil'
End
End

Describe "language-version-detect repository files"
It "does not turn a multi-line sdk.version into extra step outputs"
printf '%s\n' '{"sdk": {"version": "8.0\npackage-manager=evil\ninjected=1"}}' >global.json
When call run_site "language-version-detect parse-version dotnet dotnet"
The status should be success
The stderr should include "Using default"
Assert expect_output detected-version '7.0'
Assert expect_output package-manager 'dotnet'
Assert not_in_output 'evil'
Assert not_in_output 'injected'
End

It "strips a v prefix from sdk.version"
printf '%s\n' '{"sdk": {"version": "v8.0.100"}}' >global.json
When call run_site "language-version-detect parse-version dotnet dotnet"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '8.0.100'
End

It "keeps a .NET preview SDK from global.json"
printf '%s\n' '{"sdk": {"version": "10.0.100-preview.1.25120.13"}}' >global.json
When call run_site "language-version-detect parse-version dotnet dotnet"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '10.0.100-preview.1.25120.13'
End

It "reads a Go release candidate from go.mod"
printf 'module example.com/m\n\ngo 1.23rc1\n' >go.mod
When call run_site "language-version-detect parse-version golang go"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '1.23rc1'
End

It "rejects a go.mod version with shell metacharacters"
printf 'module example.com/m\n\ngo 1.22;evil\n' >go.mod
When call run_site "language-version-detect parse-version golang go"
The status should be success
The stderr should include "Using default"
Assert not_in_output 'evil'
End

It "reads the lowest PHP version from a composer.json constraint"
printf '%s\n' '{"require": {"php": "^8.2 || ^8.3"}}' >composer.json
When call run_site "language-version-detect parse-version php php"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '8.2'
End

It "reads one PHP version from a constraint that spans lines"
printf '%s\n' '{"require": {"php": "^8.2 ||\n^8.3"}}' >composer.json
When call run_site "language-version-detect parse-version php php"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '8.2'
End

It "keeps a release candidate from a Dockerfile image"
printf 'FROM golang:1.24rc1-bookworm\n' >Dockerfile
When call run_site "language-version-detect parse-version golang go"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '1.24rc1'
End

It "keeps a release candidate from a devcontainer image"
mkdir -p .devcontainer
printf '{"image": "golang:1.25beta2"}\n' >.devcontainer/devcontainer.json
When call run_site "language-version-detect parse-version golang go"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '1.25beta2'
End

It "gives setup-go a Dockerfile release candidate in semver form in go-build"
printf 'FROM golang:1.24rc1-bookworm\n' >Dockerfile
When call run_site "go-build detect-go-version golang"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '1.24.0-rc.1'
End

It "gives setup-go a go.mod release candidate in semver form in go-build"
printf 'module example.com/m\n\ngo 1.23rc1\n' >go.mod
When call run_site "go-build detect-go-version golang"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '1.23.0-rc.1'
End

It "reads the Python version from requires-python"
printf '[project]\nrequires-python = ">=3.11"\n' >pyproject.toml
When call run_site "language-version-detect parse-version python python"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '3.11'
End

It "still rejects a bare .NET major, as it did before"
When call detect_from_tool_versions "language-version-detect parse-version dotnet dotnet" '8'
The status should be success
The stderr should include "Using default"
Assert expect_output detected-version '7.0'
End
End

Describe ".NET version forms accepted by the csharp actions"
Parameters:matrix
csharp-build csharp-lint-check csharp-publish
8 8.x 8.0 8.0.x 8.0.4xx 8.0.416 10.0.100-preview.1.25120.13
End

It "accepts $2 in $1"
When call detect_from_tool_versions "$1 detect-dotnet-version dotnet" "$2"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version "$2"
End
End

Describe ".NET wildcards and non-versions in the csharp actions"
Parameters:matrix
csharp-build csharp-lint-check csharp-publish
'8.0.*' 8. latest
End

It "rejects $2 in $1"
When call detect_from_tool_versions "$1 detect-dotnet-version dotnet" "$2"
The status should be success
The stderr should include "Using default"
End
End

Describe "versions the non-.NET steps already rejected"
It "keeps rejecting a bare major in .python-version"
printf '3\n' >.python-version
When call run_site "python-lint-fix python-version python"
The status should be success
The stderr should include "Using default"
End

It "keeps rejecting latest in .tool-versions"
When call detect_from_tool_versions "php-tests detect-php-version php" 'latest'
The status should be success
The stderr should include "Using default"
Assert not_in_output 'latest'
End
End

Describe "values that are not read from repository files"
It "still passes a documented php-version of latest through unchanged"
INPUT_PHP_VERSION="latest"
export INPUT_PHP_VERSION
When call run_site "php-tests detect-php-version php"
The status should be success
The stderr should include "Using default"
Assert expect_output detected-version 'latest'
End
End

Describe "per-language version files"
It "accepts a Python dev build from .python-version"
printf '3.13-dev\n' >.python-version
When call run_site "python-lint-fix python-version python"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '3.13-dev'
End

It "accepts a free-threaded Python build from .python-version"
printf '3.14t-dev\n' >.python-version
When call run_site "language-version-detect parse-version python python"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '3.14t-dev'
End

It "accepts a Go wildcard from .go-version"
printf '1.25.x\n' >.go-version
When call run_site "go-build detect-go-version golang"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version '1.25.x'
End

It "rejects shell metacharacters in the first line of .php-version"
printf '8.4;evil\n' >.php-version
When call run_site "php-tests detect-php-version php"
The status should be success
The stderr should include "Using default"
Assert not_in_output 'evil'
End
End

Describe "go-build devcontainer image"
Parameters
"golang:1.22" "1.22"
"golang:1.22.3" "1.22.3"
"golang:1.22-bookworm" "1.22"
"golang:1.24rc1" "1.24.0-rc.1"
"golang:1.24rc1-bookworm" "1.24.0-rc.1"
"golang:1.25beta2" "1.25.0-beta.2"
End

It "reads $2 from $1"
mkdir -p .devcontainer
printf '{"image": "%s"}\n' "$1" >.devcontainer/devcontainer.json
When call run_site "go-build detect-go-version golang"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version "$2"
End
End

# A version the repository states comes first, as the tool itself would take it; the caller's
# version input applies only when the repository states none, and the pin when neither does.
Describe "precedence of the repository, the version input and the pin"
Parameters
"csharp-build detect-dotnet-version dotnet" INPUT_DOTNET_VERSION 10.0.100 9.0.300
"csharp-lint-check detect-dotnet-version dotnet" INPUT_DOTNET_VERSION 10.0.100 9.0.300
"csharp-publish detect-dotnet-version dotnet" INPUT_DOTNET_VERSION 10.0.100 9.0.300
"go-build detect-go-version golang" INPUT_GO_VERSION 1.26.1 1.25.4
"php-tests detect-php-version php" INPUT_PHP_VERSION 8.4 8.3
"python-lint-fix python-version python" INPUT_PYTHON_VERSION 3.14.1 3.13.2
End

It "uses the pin when neither names a version: $1"
When call run_site "$1"
The status should be success
The stderr should include "Using default"
Assert expect_output detected-version "$(pinned_version "${1%% *}" DEFAULT_VERSION)"
End

It "uses $2 when the repository names no version: $1"
export "$2=$3"
When call run_site "$1"
The status should be success
The stderr should include "Using default"
Assert expect_output detected-version "$3"
End

It "uses the repository's version over $2: $1"
export "$2=$3"
When call detect_from_tool_versions "$1" "$4"
The status should be success
The stderr should not include "Using default"
Assert expect_output detected-version "$4"
End
End

Describe "language-version-detect defaults"
Parameters
php DEFAULT_PHP_VERSION
python DEFAULT_PYTHON_VERSION
go DEFAULT_GO_VERSION
dotnet DEFAULT_DOTNET_VERSION
End

It "uses the pin for $1 when default-version is empty"
export INPUT_LANGUAGE="$1" INPUT_DEFAULT_VERSION=""
When call run_step "${PROJECT_ROOT}/language-version-detect" validate
The status should be success
Assert expect_output default_version "$(pinned_version language-version-detect "$2")"
End

It "uses default-version over the $1 pin"
export INPUT_LANGUAGE="$1" INPUT_DEFAULT_VERSION="1.2.3"
When call run_step "${PROJECT_ROOT}/language-version-detect" validate
The status should be success
Assert expect_output default_version "1.2.3"
End
End
End
