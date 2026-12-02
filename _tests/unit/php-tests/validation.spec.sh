#!/usr/bin/env shellspec
# Unit tests for php-tests action validation and logic

# Framework is automatically loaded via spec_helper.sh

Describe "php-tests action"
ACTION_DIR="php-tests"
ACTION_FILE="$ACTION_DIR/action.yml"

Context "when validating token input"
It "rejects an unexpanded expression as a token"
When call validate_input_python "php-tests" "token" "\${{ github.token }}"
The status should be failure
End

It "accepts GitHub fine-grained token"
When call validate_input_python "php-tests" "token" "ghp_abcdefghijklmnopqrstuvwxyz1234567890"
The status should be success
End

It "accepts GitHub app token"
When call validate_input_python "php-tests" "token" "ghs_abcdefghijklmnopqrstuvwxyz1234567890"
The status should be success
End

It "accepts GitHub enterprise token"
When call validate_input_python "php-tests" "token" "ghe_abcdefghijklmnopqrstuvwxyz1234567890"
The status should be success
End

It "rejects invalid token format"
When call validate_input_python "php-tests" "token" "invalid-token"
The status should be failure
End

It "rejects token with command injection"
When call validate_input_python "php-tests" "token" "ghp_token; rm -rf /"
The status should be failure
End

It "accepts empty token (uses default)"
When call validate_input_python "php-tests" "token" ""
The status should be success
End
End

Context "when validating username input"
It "accepts valid GitHub username"
When call validate_input_python "php-tests" "username" "github-actions"
The status should be success
End

It "accepts username with hyphens"
When call validate_input_python "php-tests" "username" "user-name"
The status should be success
End

It "accepts username with numbers"
When call validate_input_python "php-tests" "username" "user123"
The status should be success
End

It "accepts single character username"
When call validate_input_python "php-tests" "username" "a"
The status should be success
End

It "accepts maximum length username"
When call validate_input_python "php-tests" "username" "abcdefghijklmnopqrstuvwxyz0123456789abc"
The status should be success
End

It "rejects username too long"
When call validate_input_python "php-tests" "username" "abcdefghijklmnopqrstuvwxyz0123456789abcd"
The status should be failure
End

It "rejects username with command injection semicolon"
When call validate_input_python "php-tests" "username" "user; rm -rf /"
The status should be failure
End

It "rejects username with command injection ampersand"
When call validate_input_python "php-tests" "username" "user && rm -rf /"
The status should be failure
End

It "rejects username with command injection pipe"
When call validate_input_python "php-tests" "username" "user | rm -rf /"
The status should be failure
End

It "accepts empty username (uses default)"
When call validate_input_python "php-tests" "username" ""
The status should be success
End
End

Context "when validating email input"
It "accepts valid email"
When call validate_input_python "php-tests" "email" "user@example.com"
The status should be success
End

It "accepts email with subdomain"
When call validate_input_python "php-tests" "email" "user@mail.example.com"
The status should be success
End

It "accepts email with plus sign"
When call validate_input_python "php-tests" "email" "user+tag@example.com"
The status should be success
End

It "accepts email with numbers"
When call validate_input_python "php-tests" "email" "user123@example123.com"
The status should be success
End

It "accepts email with hyphens"
When call validate_input_python "php-tests" "email" "user-name@example-domain.com"
The status should be success
End

It "rejects email without at symbol"
When call validate_input_python "php-tests" "email" "userexample.com"
The status should be failure
End

It "rejects email without domain"
When call validate_input_python "php-tests" "email" "user@"
The status should be failure
End

It "rejects email without username"
When call validate_input_python "php-tests" "email" "@example.com"
The status should be failure
End

It "rejects email without dot in domain"
When call validate_input_python "php-tests" "email" "user@example"
The status should be failure
End

It "rejects email with spaces"
When call validate_input_python "php-tests" "email" "user @example.com"
The status should be failure
End

It "accepts empty email (uses default)"
When call validate_input_python "php-tests" "email" ""
The status should be success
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
The output should equal "PHP Tests"
End

It "defines expected inputs"
When call get_action_inputs "$ACTION_FILE"
The output should include "token"
The output should include "username"
The output should include "email"
End

It "defines expected outputs"
When call get_action_outputs "$ACTION_FILE"
The output should include "test-status"
The output should include "tests-run"
The output should include "tests-passed"
The output should include "framework"
End

# setup-php reads fail-fast from the environment; under with: it is not an input and does nothing.
It "gives setup-php fail-fast through the environment"
When call step_value "${PROJECT_ROOT}/php-tests" "Setup PHP" "env.fail-fast"
The output should equal "true"
Assert test -z "$(step_value "${PROJECT_ROOT}/php-tests" "Setup PHP" "with.fail-fast")"
End
End

Context "when testing input requirements"
It "has all inputs as optional"
When call uv run --locked "_tests/shared/validation_core.py" --property "$ACTION_FILE" "" "all_optional"
The output should equal "none"
End

It "has empty default token (runtime fallback)"
When call uv run --locked "_tests/shared/validation_core.py" --property "$ACTION_FILE" "token" "default"
The output should equal "no-default"
End

It "has correct default username"
When call uv run --locked "_tests/shared/validation_core.py" --property "$ACTION_FILE" "username" "default"
The output should equal "github-actions"
End

It "has correct default email"
When call uv run --locked "_tests/shared/validation_core.py" --property "$ACTION_FILE" "email" "default"
The output should equal "github-actions@github.com"
End
End

Context "when testing security validations"
It "validates against command injection in username"
When call validate_input_python "php-tests" "username" "user\`whoami\`"
The status should be failure
End

It "validates against shell metacharacters in email"
When call validate_input_python "php-tests" "email" "user@example.com; rm -rf /"
The status should be failure
End

It "rejects a token passed as an env-var reference"
# The runner does not expand $VAR in a with: value, so the action would use this text
# as the token. Pass the secret as an expression, which the runner does expand.
When call validate_input_python "php-tests" "token" "\${SOME_TOKEN_VAR}"
The status should be failure
End

It "validates against backtick injection in username"
When call validate_input_python "php-tests" "username" "user\`echo malicious\`"
The status should be failure
End
End

Context "when validating composer-args input"
It "accepts the documented default"
When call validate_input_python "php-tests" "composer-args" "--no-progress --prefer-dist --optimize-autoloader"
The status should be success
End

It "accepts a wildcard platform requirement"
When call validate_input_python "php-tests" "composer-args" "--ignore-platform-req=ext-*"
The status should be success
End

It "rejects an option that moves the install"
When call validate_input_python "php-tests" "composer-args" "--no-dev --working-dir=/tmp"
The status should be failure
End

It "rejects the short form of that option"
When call validate_input_python "php-tests" "composer-args" "-d/tmp"
The status should be failure
End

It "rejects an abbreviated spelling of that option"
When call validate_input_python "php-tests" "composer-args" "--work=/tmp"
The status should be failure
End

It "rejects a package name"
When call validate_input_python "php-tests" "composer-args" "vendor/package"
The status should be failure
End

It "rejects the option inside an expression"
When call validate_input_python "php-tests" "composer-args" "\${{ --working-dir=/tmp }}"
The status should be failure
End
End

Context "when installing and caching Composer dependencies"
# Answers questions about the step list. Parsing the YAML keeps these assertions on
# step structure rather than on line positions.
composer_step_fact() {
  uv run --locked python - "$ACTION_FILE" "$@" <<'PY'
import sys

import yaml

action_file, fact, *args = sys.argv[1:]
with open(action_file, encoding="utf-8") as handle:
    steps = yaml.safe_load(handle)["runs"]["steps"]


def find(name):
    return next(step for step in steps if step.get("name") == name)


if fact == "cache-path":
    for name in ("Restore Composer packages", "Save Composer packages"):
        print(find(name)["with"]["path"])
elif fact == "run":
    print(find(args[0])["run"])
elif fact == "install-shell":
    print(find("Install Composer Dependencies")["with"].get("shell", "bash"))
elif fact == "install-command":
    print(find("Install Composer Dependencies")["with"]["command"])
elif fact == "step-after":
    print(steps[steps.index(find(args[0])) + 1]["name"])
elif fact == "steps-splitting-args-unsafely":
    for step in steps:
        if "COMPOSER_ARGS" in step.get("env", {}):
            options = step["with"]
            words = ("set -f", "set -- $COMPOSER_ARGS", '"$@"')
            if options.get("shell") != "bash" or not all(word in options["command"] for word in words):
                print(step["name"])
PY
}

# Runs the install step's own command under its declared shell. The Composer stub prints
# its arguments one per line and exits with COMPOSER_STUB_STATUS. The file in the working
# directory matches the wildcard the tests pass, so pathname expansion would replace it.
run_install_step() {
  local fixture step_shell step_command status=0
  fixture=$(mktemp -d)
  mkdir "$fixture/bin" "$fixture/repo"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@"\nexit "${COMPOSER_STUB_STATUS:-0}"\n' >"$fixture/bin/composer"
  chmod +x "$fixture/bin/composer"
  : >"$fixture/repo/--ignore-platform-req=ext-gd"
  step_shell=$(composer_step_fact install-shell)
  step_command=$(composer_step_fact install-command)
  (cd "$fixture/repo" && PATH="$fixture/bin:$PATH" COMPOSER_ARGS="$1" "$step_shell" -c "$step_command") || status=$?
  rm -rf "$fixture"
  return "$status"
}

# bash, the shell retry runs on every runner, splits an unquoted expansion as sh does.
It "splits the options under bash, without globbing, in every step that receives them"
When call composer_step_fact steps-splitting-args-unsafely
The output should equal ""
End

It "passes each option as its own argument"
When call run_install_step "--no-progress --prefer-dist"
The lines of output should equal 3
The line 1 of output should equal "install"
The line 2 of output should equal "--no-progress"
The line 3 of output should equal "--prefer-dist"
End

It "does not expand a wildcard against the working directory"
When call run_install_step "--ignore-platform-req=ext-*"
The line 2 of output should equal "--ignore-platform-req=ext-*"
End

It "passes no options for an empty input"
When call run_install_step ""
The output should equal "install"
End

It "reports a Composer failure, which the retry depends on"
BeforeCall "export COMPOSER_STUB_STATUS=3"
AfterCall "unset COMPOSER_STUB_STATUS"
When call run_install_step "--no-dev"
The line 1 of output should equal "install"
The status should equal 3
End

It "restores and saves only the directory Composer reports, never vendor"
When call composer_step_fact cache-path
The line 1 of output should equal '${{ steps.composer-cache-dir.outputs.dir }}'
The line 2 of output should equal '${{ steps.composer-cache-dir.outputs.dir }}'
The lines of output should equal 2
End

It "takes that directory from global configuration, not from composer.json"
When call composer_step_fact run "Locate Composer Cache"
The output should include 'cache_dir=$(composer config --global --no-plugins --absolute cache-dir)'
The output should include "printf 'dir=%s\n' \"\$cache_dir\" >> \"\$GITHUB_OUTPUT\""
End

It "locates the directory right before the cache is restored"
When call composer_step_fact step-after "Locate Composer Cache"
The output should equal "Restore Composer packages"
End

# Saved before a plugin or script of the repository can change the archives.
It "saves the cache right after the download without plugins or scripts"
When call composer_step_fact step-after "Download Composer Dependencies"
The output should equal "Save Composer packages"
End

It "keeps the restored download cache"
When call cat "$ACTION_FILE"
The output should not include "clear-cache"
End

It "leaves file modes alone"
When call cat "$ACTION_FILE"
The output should not include "chmod"
End
End

Context "when testing PHP-specific validations"
It "validates username length boundaries"
When call validate_input_python "php-tests" "username" "$(awk 'BEGIN{for(i=1;i<=40;i++)printf "a"}')"
The status should be failure
End

It "validates email format for Git commits"
When call validate_input_python "php-tests" "email" "noreply@github.com"
The status should be success
End

It "validates default values are secure"
When call validate_input_python "php-tests" "username" "github-actions"
The status should be success
End

It "validates default email is secure"
When call validate_input_python "php-tests" "email" "github-actions@github.com"
The status should be success
End

# Runs the action's real test step against a fake PHPUnit that prints the given output
# and exits with the given code, then prints the outputs the step wrote.
parse_phpunit_output() {
  printf '%s\n' "$1" >phpunit-output.txt
  printf '#!/bin/sh\ncat phpunit-output.txt\nexit %s\n' "$2" >vendor/bin/phpunit
  chmod +x vendor/bin/phpunit
  run_step "${PROJECT_ROOT}/php-tests" test >/dev/null 2>&1 || true
  cat "$GITHUB_OUTPUT"
}

Context "when parsing PHPUnit output"
before_parse() {
  shellspec_setup_test_env "php-tests-parse-$$"
  harness_reset
  mkdir -p vendor/bin
}
BeforeEach 'before_parse'

after_parse() {
  shellspec_cleanup_test_env "php-tests-parse-$$"
  harness_reset
}
AfterEach 'after_parse'

# Success cases
It "parses single successful test"
output="OK (1 test, 2 assertions)"
When call parse_phpunit_output "$output" 0
The line 1 of output should equal "tests_run=1"
The line 2 of output should equal "tests_passed=1"
The line 3 of output should equal "status=success"
End

It "parses multiple successful tests"
output="OK (5 tests, 10 assertions)"
When call parse_phpunit_output "$output" 0
The line 1 of output should equal "tests_run=5"
The line 2 of output should equal "tests_passed=5"
The line 3 of output should equal "status=success"
End

It "parses successful tests with plural form"
output="OK (25 tests, 50 assertions)"
When call parse_phpunit_output "$output" 0
The line 1 of output should equal "tests_run=25"
The line 2 of output should equal "tests_passed=25"
The line 3 of output should equal "status=success"
End

# Failure cases
It "parses test failures"
output="FAILURES!
Tests: 5, Assertions: 10, Failures: 2."
When call parse_phpunit_output "$output" 1
The line 1 of output should equal "tests_run=5"
The line 2 of output should equal "tests_passed=3"
The line 3 of output should equal "status=failure"
End

It "parses test errors"
output="ERRORS!
Tests: 5, Assertions: 10, Errors: 1."
When call parse_phpunit_output "$output" 2
The line 1 of output should equal "tests_run=5"
The line 2 of output should equal "tests_passed=4"
The line 3 of output should equal "status=failure"
End

It "parses mixed failures and errors"
output="FAILURES!
Tests: 10, Assertions: 20, Failures: 2, Errors: 1."
When call parse_phpunit_output "$output" 1
The line 1 of output should equal "tests_run=10"
The line 2 of output should equal "tests_passed=7"
The line 3 of output should equal "status=failure"
End

It "handles all tests failing"
output="FAILURES!
Tests: 5, Assertions: 10, Failures: 5."
When call parse_phpunit_output "$output" 1
The line 1 of output should equal "tests_run=5"
The line 2 of output should equal "tests_passed=0"
The line 3 of output should equal "status=failure"
End

It "prevents negative passed count"
output="ERRORS!
Tests: 2, Assertions: 4, Failures: 1, Errors: 2."
When call parse_phpunit_output "$output" 2
The line 1 of output should equal "tests_run=2"
The line 2 of output should equal "tests_passed=0"
The line 3 of output should equal "status=failure"
End

# Skipped tests
It "parses skipped tests with success"
output="OK, but some tests were skipped!
Tests: 5, Assertions: 8, Skipped: 2."
When call parse_phpunit_output "$output" 0
The line 1 of output should equal "tests_run=5"
The line 2 of output should equal "tests_passed=5"
The line 3 of output should equal "status=success"
End

# Edge cases
It "handles no parseable output (fallback)"
output="Some random output without test info"
When call parse_phpunit_output "$output" 1
The line 1 of output should equal "tests_run=0"
The line 2 of output should equal "tests_passed=0"
The line 3 of output should equal "status=failure"
End

It "handles empty output"
output=""
When call parse_phpunit_output "$output" 0
The line 1 of output should equal "tests_run=0"
The line 2 of output should equal "tests_passed=0"
The line 3 of output should equal "status=success"
End

It "handles PHPUnit 10+ format with singular test"
output="OK (1 test, 3 assertions)"
When call parse_phpunit_output "$output" 0
The line 1 of output should equal "tests_run=1"
The line 2 of output should equal "tests_passed=1"
The line 3 of output should equal "status=success"
End

It "handles verbose output with noise"
output="PHPUnit 10.5.0 by Sebastian Bergmann and contributors.
Runtime:       PHP 8.3.0

.....                                                               5 / 5 (100%)

Time: 00:00.123, Memory: 10.00 MB

OK (5 tests, 10 assertions)"
When call parse_phpunit_output "$output" 0
The line 1 of output should equal "tests_run=5"
The line 2 of output should equal "tests_passed=5"
The line 3 of output should equal "status=success"
End

It "handles failure output with full details"
output="PHPUnit 10.5.0 by Sebastian Bergmann and contributors.

..F..                                                               5 / 5 (100%)

Time: 00:00.234, Memory: 12.00 MB

FAILURES!
Tests: 5, Assertions: 10, Failures: 1."
When call parse_phpunit_output "$output" 1
The line 1 of output should equal "tests_run=5"
The line 2 of output should equal "tests_passed=4"
The line 3 of output should equal "status=failure"
End

It "counts results printed after a namespace holding a backslash sequence"
# dash's echo stops at \c, which a lower-case namespace such as app\controllers contains.
output='1) app\controllers\FooTest::test

FAILURES!
Tests: 5, Assertions: 10, Failures: 1.'
When call parse_phpunit_output "$output" 1
The line 1 of output should equal "tests_run=5"
The line 2 of output should equal "tests_passed=4"
The line 3 of output should equal "status=failure"
End

# Status determination tests
It "marks as success when exit code is 0"
output="OK (3 tests, 6 assertions)"
When call parse_phpunit_output "$output" 0
The line 3 of output should equal "status=success"
End

It "marks as failure when exit code is non-zero"
output="OK (3 tests, 6 assertions)"
When call parse_phpunit_output "$output" 1
The line 3 of output should equal "status=failure"
End

It "handles skipped tests without OK prefix"
output="Tests: 5, Assertions: 8, Skipped: 2."
When call parse_phpunit_output "$output" 0
The line 1 of output should equal "tests_run=5"
The line 2 of output should equal "tests_passed=5"
The line 3 of output should equal "status=success"
End

It "handles risky tests output"
output="FAILURES!
Tests: 8, Assertions: 15, Failures: 1, Risky: 2."
When call parse_phpunit_output "$output" 1
The line 1 of output should equal "tests_run=8"
The line 2 of output should equal "tests_passed=7"
The line 3 of output should equal "status=failure"
End
End
End

Context "when scoping the Composer token"
# Answers questions about the step list. Parsing the YAML keeps these assertions on
# step structure, where a token can reach, rather than on line positions.
composer_token_fact() {
  uv run --locked python - "$ACTION_FILE" "$@" <<'PY'
import importlib.util
import json
from pathlib import Path
import re
import sys

import yaml

action_file, fact, *args = sys.argv[1:]
with open(action_file, encoding="utf-8") as handle:
    steps = yaml.safe_load(handle)["runs"]["steps"]

# The shared shell reader finds the commands a script runs, in sh -c, eval and here-documents too.
shared_path = Path(action_file).resolve().parents[1] / "_tests" / "shared" / "shell_scripts.py"
shared_spec = importlib.util.spec_from_file_location("shell_scripts", shared_path)
sh = importlib.util.module_from_spec(shared_spec)
shared_spec.loader.exec_module(sh)


def find(name):
    return next(step for step in steps if step.get("name") == name)


def composer_commands(text, language):
    """Return each Composer command a script runs, as its words; `command -v composer` only
    looks Composer up and runs nothing."""
    found = []
    tree = sh.parse(text, language)
    for cmd in sh.simple_commands(tree):
        words = [sh.shape(word) for word in cmd.get("Args") or []]
        calls, scripts = sh.command_names(words)
        found += [" ".join(words[i:]).replace(sh.EXPANSION, "$...") for i, name in calls if name == "composer"]
        for inner, inner_language in scripts:
            found += composer_commands(inner, inner_language)
    for body, body_language, _ in sh.heredoc_scripts(tree, text.encode("utf-8")):
        found += composer_commands(body, body_language)
    return found


def invocations(step):
    source = step.get("run") or step.get("with", {}).get("command") or ""
    shell = step.get("shell") or step.get("with", {}).get("shell") or ("bash" if "uses" in step else "sh")
    return composer_commands(source, sh.SHELLS.get(shell.split()[0], "posix")) if source else []


if fact == "composer-commands":
    for step in steps:
        print("\n".join(invocations(step)))
elif fact == "plugins-enabled-before-credentials":
    for step in steps:
        for line in invocations(step):
            if "--no-plugins" not in line:
                print(f"{step.get('name')}: {line}")
        if "COMPOSER_AUTH" in step.get("env", {}):
            break
elif fact in ("token-steps", "token-steps-probe"):
    if fact == "token-steps-probe":
        # Plants a value in one step's env, to show the scan catches that form of token reference.
        target, value = args
        find(target).setdefault("env", {})["PROBE"] = value

    def strings(node):
        """Every key and scalar in a step, raw: a YAML dump would rewrite the quotes in inputs['token']."""
        if isinstance(node, dict):
            for key, value in node.items():
                yield str(key)
                yield from strings(value)
        elif isinstance(node, list):
            for value in node:
                yield from strings(value)
        else:
            yield str(node)

    # Dotted and indexed token references, and the whole inputs or github object, which carries the token.
    pattern = (
        r"(inputs|github)(\.token|\[\s*['\"]token['\"]\s*\])|toJSON\(\s*(inputs|github)\s*\)"
        r"|secrets\.|COMPOSER_AUTH|GITHUB_TOKEN|GH_TOKEN"
    )
    for step in steps:
        # An env entry set to '' blanks a variable the caller's job may set, and holds no token.
        holding = {**step, "env": {k: v for k, v in step.get("env", {}).items() if v != ""}}
        if re.search(pattern, "\n".join(strings(holding))):
            print(step["name"])
elif fact == "composer-auth":
    env_value = find("Download Composer Dependencies")["env"]["COMPOSER_AUTH"]
    template, token = re.fullmatch(r"\$\{\{ format\('(.*)', (.*)\) \}\}", env_value).groups()
    # str.format and the workflow format() share {0}, {{ and }} semantics. json.dumps stands in for
    # toJSON(), which returns the token as a quoted, escaped JSON string.
    print(json.dumps(json.loads(template.format(json.dumps("TOKEN")))))
    print(token)
    awkward = 'to"ken\n'
    parsed = json.loads(template.format(json.dumps(awkward)))
    print("escaped" if parsed["github-oauth"]["github.com"] == awkward else "broken")
elif fact == "command":
    print(find(args[0])["with"]["command"])
elif fact == "env-keys":
    print("\n".join(sorted(find(args[0]).get("env", {}))))
elif fact == "step-after":
    print(steps[steps.index(find(args[0])) + 1]["name"])
PY
}

It "never prints the Composer configuration, which includes tokens"
When call composer_token_fact composer-commands
The output should not include "config --list"
The output should not include "config -l"
End

It "stores no credentials or blanket plugin permission in Composer config"
When call composer_token_fact composer-commands
The output should not include "github-oauth"
The output should not include "allow-plugins"
End

# The runner hands an action each input, defaults included, as an INPUT_ variable, and
# github-token defaults to the workflow token, which would then reach setup-php's install scripts.
# (step_value prints an empty line for a missing key too, so the whole mapping is read.)
It "keeps the workflow token, github-token's default, out of setup-php's environment"
When call step_value "${PROJECT_ROOT}/${ACTION_DIR}" "Setup PHP" with
The output should include '"github-token": ""'
End

# setup-php writes GITHUB_TOKEN to auth.json, or, when that is unset, its github-token input. An
# empty GITHUB_TOKEN counts as set, so one the caller's job sets is not written.
It "stops setup-php writing a GITHUB_TOKEN the caller's job sets to auth.json"
When call step_value "${PROJECT_ROOT}/${ACTION_DIR}" "Setup PHP" env
The output should include '"GITHUB_TOKEN": ""'
End

It "limits the token to steps that run no repository code"
When call composer_token_fact token-steps
The lines of output should equal 3
The line 1 of output should equal "Validate Inputs"
The line 2 of output should equal "Checkout Repository"
The line 3 of output should equal "Download Composer Dependencies"
End

Describe "token references in a step that runs repository code"
Parameters
"an indexed inputs reference" "\${{ inputs['token'] }}"
"an indexed github reference" "\${{ github[\"token\"] }}"
"the whole inputs object" "\${{ toJSON(inputs) }}"
"the whole github object" "\${{ toJSON(github) }}"
End

It "catches $1"
When call composer_token_fact token-steps-probe "Run PHPUnit Tests" "$2"
The output should include "Run PHPUnit Tests"
End
End

It "builds COMPOSER_AUTH in the shape Composer documents"
When call composer_token_fact composer-auth
The line 1 of output should equal '{"github-oauth": {"github.com": "TOKEN"}}'
The line 2 of output should equal "toJSON(inputs.token || github.token)"
End

It "keeps COMPOSER_AUTH valid JSON when the token holds a quote or a newline"
When call composer_token_fact composer-auth
The line 3 of output should equal "escaped"
End

It "disables plugins and scripts while the token is in the environment"
When call composer_token_fact command "Download Composer Dependencies"
The output should include "--no-plugins"
The output should include "--no-scripts"
End

It "keeps plugins disabled in every Composer command up to that step"
When call composer_token_fact plugins-enabled-before-credentials
The output should equal ""
End

# The cache save sits between, and runs no Composer.
It "runs plugins and scripts in the step after the cache save"
When call composer_token_fact step-after "Save Composer packages"
The output should equal "Install Composer Dependencies"
End

It "leaves plugins and scripts enabled in that step"
When call composer_token_fact command "Install Composer Dependencies"
The output should include "composer install"
The output should not include "--no-plugins"
The output should not include "--no-scripts"
End

It "gives the plugins and scripts step no token"
When call composer_token_fact env-keys "Install Composer Dependencies"
The output should equal "COMPOSER_ARGS"
End

It "gives the test step no token"
When call composer_token_fact env-keys "Run PHPUnit Tests"
The output should not include "TOKEN"
The output should not include "AUTH"
End
End
End
