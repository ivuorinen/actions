"""Tests for the generator: no drift, determinism, self-containment, and standalone runs.

These lock the core guarantee of the design — that each committed ``validate.py`` is
exactly what the generator produces, depends on nothing outside the Python standard
library, and behaves correctly when executed on its own.
"""

from __future__ import annotations

import ast
import inspect
import os
from pathlib import Path
import subprocess
import sys

import generate
import kit
from kit.common import input_variable
import pytest
from spec import SPECS

REPO_ROOT = Path(__file__).resolve().parents[2]
ACTIONS = sorted(SPECS)
STDLIB_IMPORTS = {
    "__future__",
    "os",
    "re",
    "sys",
    "json",
    "pathlib",
    "stat",
    "urllib",
    "urllib.parse",
}
MASK_COMMAND = "::add-mask::"
VALID_TOKEN = "ghp_" + "a" * 36


# The helpers come from kit itself, so a helper a new check calls reaches the validators: a
# hand-kept list once left a new brace helper out, and the validators failed with a NameError.
def test_a_check_gets_every_helper_it_calls_directly_or_through_another():
    needed = generate._needed_helpers([inspect.getsource(kit.paths.check_path_list)])
    # _brace_group only through _brace_expansions, and _first_brace_pair through _brace_group
    assert {
        "_skip",
        "_shell_meta_error",
        "_split_items",
        "_brace_expansions",
        "_brace_group",
        "_first_brace_pair",
    } <= set(needed)


# A list, not a set: the generator keys helpers by name, so of two modules defining one helper
# name it would keep only one, and a validator could get the wrong function.
def test_every_private_kit_function_is_a_helper_candidate_once():
    private = [
        name
        for module in kit.MODULES
        for name, obj in vars(module).items()
        if name.startswith("_")
        and not name.startswith("__")
        and inspect.isfunction(obj)
        and obj.__module__ == module.__name__
    ]
    assert sorted(generate._HELPERS) == sorted(private)


# The Check Build Paths steps of docker-build and docker-publish run after checkout and import
# _build_paths_error from the validator; that helper calls _buildx_directory_error, which no
# check calls.
def test_a_validator_gets_each_helper_a_step_imports_and_those_it_calls():
    for action in ("docker-build", "docker-publish"):
        assert generate._step_imports(action) == ["_build_paths_error"]
        source = generate.render(action)
        assert "def _build_paths_error(" in source
        assert "def _buildx_directory_error(" in source


def test_a_step_import_that_is_no_kit_helper_fails_the_render(tmp_path, monkeypatch):
    (tmp_path / "some-action").mkdir()
    (tmp_path / "some-action" / "action.yml").write_text(
        "      run: |\n        from validate import _build_paths_error, _no_such_helper\n",
        encoding="utf-8",
    )
    monkeypatch.setattr(generate, "ROOT", tmp_path)
    with pytest.raises(ValueError, match=r"no kit helper: _no_such_helper$"):
        generate._step_imports("some-action")


# The helper scan reads the detected-version rule as well as the checks, so a rule that calls a
# helper gets it: without it, the validator's --detected-version mode would fail with a NameError.
def test_a_detected_version_rule_gets_the_helpers_it_calls(monkeypatch):
    action = next(
        a
        for a in ACTIONS
        if "detected_version" in SPECS[a] and "def _strip_v(" not in generate.render(a)
    )

    def calls_a_helper(value):
        return kit.common._strip_v(value) == value

    monkeypatch.setattr(kit.versions, SPECS[action].get("detected_version", ""), calls_a_helper)
    assert "def _strip_v(" in generate.render(action)


# CodeRabbit skips every top-level validate.py, in any case (.coderabbit.yaml), so --check fails
# on one the spec does not produce: it would otherwise go unreviewed.
def test_check_names_a_validator_the_spec_does_not_generate(tmp_path, monkeypatch):
    for name in ("docker-build/validate.py", "docs/validate.py", "go-lint/Validate.py"):
        (tmp_path / name).parent.mkdir(parents=True, exist_ok=True)
        (tmp_path / name).write_text("", encoding="utf-8")
    monkeypatch.setattr(generate, "ROOT", tmp_path)
    assert generate.stray_validators() == ["docs/validate.py", "go-lint/Validate.py"]


def test_repository_has_no_validator_the_spec_does_not_generate():
    assert generate.stray_validators() == []


@pytest.mark.parametrize("action", ACTIONS)
def test_committed_validator_matches_generator(action):
    committed = (REPO_ROOT / action / "validate.py").read_text(encoding="utf-8")
    assert committed == generate.render(action), (
        f"{action}/validate.py is stale — run make update-validators"
    )


@pytest.mark.parametrize("action", ACTIONS)
def test_render_is_deterministic(action):
    assert generate.render(action) == generate.render(action)


@pytest.mark.parametrize("action", ACTIONS)
def test_validator_is_self_contained(action):
    source = (REPO_ROOT / action / "validate.py").read_text(encoding="utf-8")
    tree = ast.parse(source)
    imported: set[str] = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            imported.update(alias.name for alias in node.names)
        elif isinstance(node, ast.ImportFrom) and node.module:
            imported.add(node.module)
    extra = imported - STDLIB_IMPORTS
    assert not extra, f"{action}/validate.py imports non-stdlib modules: {extra}"
    assert "kit" not in imported
    assert "spec" not in imported

    functions = {n.name for n in ast.walk(tree) if isinstance(n, ast.FunctionDef)}
    assert "main" in functions
    assert "ACTION =" in source
    assert "CHECKS =" in source
    assert "REQUIRED" in source
    assert "MASKED_INPUTS" in source


def _valid_value(check: str) -> str:
    # A token's documented example is a `${{ }}` reference, which is not a value.
    tokens = {"github_token": "ghp_" + "a" * 36, "opaque_token": NPM_TOKEN}
    return tokens.get(check, kit.EXAMPLES[check])


def _run(action: str, extra_env: dict[str, str]) -> subprocess.CompletedProcess[str]:
    env = {k: v for k, v in os.environ.items() if not k.startswith("INPUT_")}
    env.update(extra_env)
    return subprocess.run(
        [sys.executable, "validate.py"],
        cwd=REPO_ROOT / action,
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


@pytest.mark.parametrize("action", ACTIONS)
def test_runs_standalone_with_no_inputs(action):
    result = _run(action, {})
    if SPECS[action]["required"]:
        assert result.returncode == 1
        # with empty inputs, the ONLY failures may be the required-input ones
        for line in result.stdout.splitlines():
            assert "required input is missing" in line
    else:
        assert result.returncode == 0, result.stdout


def _satisfying_required(action: str) -> dict[str, str]:
    """Return the env that clears the action's required inputs, so only the test's input fails."""
    checks = SPECS[action]["checks"]
    return {input_variable(n): _valid_value(checks[n]) for n in SPECS[action]["required"]}


@pytest.mark.parametrize("action", [a for a in ACTIONS if SPECS[a]["required"]])
def test_required_inputs_satisfied_by_a_valid_value(action):
    assert _run(action, _satisfying_required(action)).returncode == 0


@pytest.mark.parametrize("action", ACTIONS)
def test_literal_expression_is_rejected_for_every_input(action):
    # The runner expands an input before validate.py reads it, so a `${{` still present is
    # data. codeql_config is free-form YAML, where such text is ordinary content.
    checks = [n for n, t in SPECS[action]["checks"].items() if t != "codeql_config"]
    result = _run(action, {input_variable(n): "${{ inputs.x }}\nkey=value" for n in checks})
    assert result.returncode == 1
    for name in checks:
        assert f"::error::{action}: {name}: " in result.stdout


@pytest.mark.parametrize("separator", ["\n", "\r", "\r\n"])
def test_rejected_value_cannot_start_a_workflow_command(separator):
    value = f"a{separator}::notice::injected"
    result = _run("go-lint", {"INPUT_ENABLE_LINTERS": value})
    assert result.returncode == 1
    assert all(line.startswith("::error::") for line in result.stdout.splitlines())


# Fabricated, shaped like the real thing. The generated validators are what callers run, so
# these go through them rather than through kit.CHECKS.
NPM_TOKEN = "npm_" + "aB3dE6gH9j" * 3 + "k1M2n3"
DOCKERHUB_PAT = "dckr_pat_" + "aB3-dE6_gH9" * 2 + "k1M2n"


@pytest.mark.parametrize(
    ("action", "env"),
    [
        ("npm-publish", {"INPUT_NPM_TOKEN": NPM_TOKEN}),
        ("npm-semantic-release", {"INPUT_NPM_TOKEN": NPM_TOKEN}),
        ("docker-publish", {"INPUT_DOCKERHUB_TOKEN": DOCKERHUB_PAT}),
        ("docker-publish", {"INPUT_TAGS": "latest,v1.0.0"}),
        ("docker-publish", {"INPUT_TAGS": "v2025.04.05-rc.1,latest"}),
        ("npm-publish", {"INPUT_NPM_TOKEN": NPM_TOKEN, "INPUT_PACKAGE_VERSION": "v1.0.0"}),
        ("npm-publish", {"INPUT_NPM_TOKEN": NPM_TOKEN, "INPUT_PACKAGE_VERSION": "v1.0.0-rc.1"}),
        ("npm-publish", {"INPUT_NPM_TOKEN": NPM_TOKEN, "INPUT_PACKAGE_VERSION": "v1.0.0+build"}),
    ],
)
def test_real_world_values_pass_the_generated_validator(action, env):
    result = _run(action, env)
    assert result.returncode == 0, result.stdout


@pytest.mark.parametrize(
    ("action", "env", "input_name"),
    [
        ("npm-publish", {"INPUT_NPM_TOKEN": NPM_TOKEN + "\nsecond-line"}, "npm_token"),
        ("npm-publish", {"INPUT_NPM_TOKEN": NPM_TOKEN + " x"}, "npm_token"),
        ("npm-semantic-release", {"INPUT_NPM_TOKEN": NPM_TOKEN + "\n"}, "npm_token"),
        ("docker-publish", {"INPUT_DOCKERHUB_TOKEN": DOCKERHUB_PAT + "\n"}, "dockerhub-token"),
        ("docker-publish", {"INPUT_TAGS": "latest, v1.0.0"}, "tags"),
        ("docker-publish", {"INPUT_TAGS": "1.0.0+build"}, "tags"),
        (
            "npm-publish",
            {"INPUT_NPM_TOKEN": NPM_TOKEN, "INPUT_PACKAGE_VERSION": "v1.0"},
            "package-version",
        ),
    ],
)
def test_unsafe_values_fail_the_generated_validator(action, env, input_name):
    result = _run(action, env)
    assert result.returncode == 1
    assert f"::error::{action}: " in result.stdout
    assert input_name in result.stdout


@pytest.mark.parametrize("action", ["npm-publish", "npm-semantic-release"])
def test_blank_required_token_is_reported_as_missing(action):
    result = _run(action, {"INPUT_NPM_TOKEN": " \n"})
    assert result.returncode == 1
    assert "npm_token: required input is missing" in result.stdout


# The runner and the checks share _skip, so a value of only Unicode spaces is not blank in
# either: a required input holding one is checked, not reported missing.
def test_required_input_of_unicode_spaces_is_checked_not_missing():
    result = _run("npm-publish", {"INPUT_NPM_TOKEN": "\N{NO-BREAK SPACE}"})
    assert result.returncode == 1
    assert "npm_token: required input is missing" not in result.stdout
    assert "npm_token: " in result.stdout


def _optional_inputs(action: str) -> list[str]:
    return sorted(set(SPECS[action]["checks"]) - set(SPECS[action]["required"]))


# `${{ inputs.x || default }}` takes a non-empty string as set, and the runner applies a default
# only when the caller leaves the input out, so a value of only whitespace would reach the step.
@pytest.mark.parametrize("action", [a for a in ACTIONS if _optional_inputs(a)])
def test_whitespace_only_optional_input_is_refused(action):
    name = _optional_inputs(action)[0]
    result = _run(action, {**_satisfying_required(action), input_variable(name): " \t\n"})
    assert result.returncode == 1
    assert f"::error::{action}: {name}: is only whitespace" in result.stdout


# Empty is what an explicit `token: ''` passes, and `inputs.token || github.token` then takes
# the job token.
def test_empty_token_is_unset():
    assert _run("go-lint", {"INPUT_TOKEN": ""}).returncode == 0


def test_invalid_input_is_rejected_with_annotation():
    result = _run("docker-build", {"INPUT_TAG": "bad tag", "INPUT_MAX_RETRIES": "999"})
    assert result.returncode == 1
    assert "::error::docker-build:" in result.stdout
    assert "max-retries" in result.stdout


def _masked_inputs(action: str) -> list[str]:
    checks = SPECS[action]["checks"]
    return sorted(name for name, check in checks.items() if check in kit.MASKED_CHECKS)


def _masks(stdout: str) -> list[str]:
    return [
        line.removeprefix(MASK_COMMAND)
        for line in stdout.splitlines()
        if line.startswith(MASK_COMMAND)
    ]


@pytest.mark.parametrize("action", ACTIONS)
def test_secret_inputs_are_masked_before_any_check_reports(action):
    # "bad value" fails every secret check, so each run also prints ::error:: lines
    values = {name: f"bad value {name}" for name in _masked_inputs(action)}
    result = _run(action, {input_variable(name): value for name, value in values.items()})
    assert result.returncode == 1
    lines = result.stdout.splitlines()
    assert lines[: len(values)] == [MASK_COMMAND + value for value in values.values()]
    assert any(line.startswith("::error::") for line in lines[len(values) :])


@pytest.mark.parametrize("action", ACTIONS)
def test_non_secret_inputs_are_not_masked(action):
    masked = _masked_inputs(action)
    env = {
        input_variable(name): "visible" for name in SPECS[action]["checks"] if name not in masked
    }
    assert _masks(_run(action, env).stdout) == []


def test_valid_secret_is_masked_and_still_passes():
    result = _run("stale", {"INPUT_TOKEN": VALID_TOKEN})
    assert result.returncode == 0
    assert result.stdout.splitlines() == [MASK_COMMAND + VALID_TOKEN]


@pytest.mark.parametrize("value", ["", "   ", "\n", " \r\n\t\n"])
def test_blank_secret_emits_no_mask_command(value):
    # the runner answers an empty ::add-mask:: with a warning on every run
    assert MASK_COMMAND not in _run("stale", {"INPUT_TOKEN": value}).stdout


def test_multiline_secret_is_masked_one_line_at_a_time():
    result = _run("stale", {"INPUT_TOKEN": "  first \n\n second\r\nthird\n"})
    assert _masks(result.stdout) == ["first", "second", "third"]


def test_secret_line_cannot_start_a_workflow_command():
    result = _run("stale", {"INPUT_TOKEN": "first\n::notice::second"})
    assert _masks(result.stdout) == ["first", "::notice::second"]
    assert not any(line.startswith("::notice::") for line in result.stdout.splitlines())


def test_percent_in_secret_survives_the_runner_unescaping_command_data():
    # the runner decodes %25, %0A and %0D in command data, so the mask would otherwise
    # register a different string from the one the tools print
    result = _run("stale", {"INPUT_TOKEN": "a%25b%0Ac"})
    assert _masks(result.stdout) == ["a%2525b%250Ac"]


@pytest.mark.parametrize(
    ("action", "name", "value"),
    [
        ("docker-publish", "context", "https://example.com/repo.git"),
        ("docker-publish", "context", "git@example.com:org/repo.git"),
        ("docker-publish", "context", "github.com/org/repo"),
        ("docker-publish", "dockerfile", "https://example.com/Dockerfile"),
        ("docker-build", "context", "https://example.com/repo.git"),
        ("docker-build", "context", "git@example.com:org/repo.git"),
        ("docker-build", "dockerfile", "https://example.com/Dockerfile"),
        ("docker-build", "build-contexts", "shared=/etc"),
        ("docker-build", "build-contexts", "layout=oci-layout:///etc/layout"),
        ("docker-build", "secrets", "npmrc=/etc/passwd"),
        ("docker-build", "secrets", "npmrc=../.npmrc"),
        ("docker-build", "build-contexts", "a=./a\nb=./b"),
        ("docker-build", "secrets", "a=.a\nb=.b"),
    ],
)
def test_docker_sources_outside_the_workspace_are_rejected(action, name, value):
    env = {input_variable(name): value, "INPUT_TAG": "v1.0.0"}
    result = _run(action, env)
    assert result.returncode == 1
    assert f"::error::{action}:" in result.stdout
    assert name in result.stdout


def test_docker_sources_inside_the_workspace_are_accepted():
    # runs the generated validators, so a helper the generator failed to inline shows up here
    assert (
        _run("docker-publish", {"INPUT_CONTEXT": "./app", "INPUT_DOCKERFILE": "app/Dockerfile"})
    ).returncode == 0
    result = _run(
        "docker-build",
        {
            "INPUT_TAG": "v1.0.0",
            "INPUT_CONTEXT": "./app",
            "INPUT_DOCKERFILE": "app/Dockerfile",
            "INPUT_BUILD_CONTEXTS": (
                "shared=./shared,base=docker-image://alpine:3.20,layout=oci-layout://layout:1.3"
            ),
            "INPUT_SECRETS": "npmrc=.npmrc,token=env=API_KEY\n",
        },
    )
    assert result.returncode == 0, result.stdout


@pytest.mark.parametrize("action", [a for a in ACTIONS if "max-retries" in SPECS[a]["checks"]])
def test_blank_retry_count_fails_every_action_that_takes_one(action):
    # A step reads a blank input as "" (the runner only applies a default when the caller left
    # the input out), and `[ 1 -le ]` then ends a retry loop without running its body.
    result = _run(action, {**_satisfying_required(action), "INPUT_MAX_RETRIES": ""})
    assert result.returncode == 1
    assert f"::error::{action}: max-retries:" in result.stdout


@pytest.mark.parametrize(
    "action,variable",
    [
        (action, input_variable(name))
        for action in ACTIONS
        for name, check in SPECS[action]["checks"].items()
        if check == "boolean"
    ],
)
@pytest.mark.parametrize("value", ["", "True", "FALSE", " true"])
def test_boolean_that_a_shell_test_would_misread_fails(action, variable, value):
    result = _run(action, {**_satisfying_required(action), variable: value})
    assert result.returncode == 1, result.stdout
    assert "::error::" in result.stdout


DETECTING = [a for a in ACTIONS if "detected_version" in SPECS[a]]


def _run_detected_version(action: str, *values: str) -> subprocess.CompletedProcess[str]:
    """Run ``<action>/validate.py --detected-version`` with ``values`` and no INPUT_* set."""
    return subprocess.run(
        [sys.executable, "validate.py", "--detected-version", *values],
        cwd=REPO_ROOT / action,
        env={k: v for k, v in os.environ.items() if not k.startswith("INPUT_")},
        capture_output=True,
        text=True,
        check=False,
    )


@pytest.mark.parametrize("value", ["8.0", "1.22.3", "1.0.0-rc.1", "1.0.0+build"])
@pytest.mark.parametrize("action", DETECTING)
def test_detected_version_mode_accepts(action, value):
    """A valid version exits 0 silently, without validating any input.

    Required inputs are unset here: csharp-publish and language-version-detect would fail
    main(), so a zero exit also proves this mode answers without validating inputs.
    """
    result = _run_detected_version(action, value)
    assert (result.returncode, result.stdout, result.stderr) == (0, "", "")


@pytest.mark.parametrize("value", ["", "latest", "8.4;evil", "8.4$(evil)", "8.0\ninjected=1"])
@pytest.mark.parametrize("action", DETECTING)
def test_detected_version_mode_rejects_quietly(action, value):
    """A rejected file value exits 1 with no output: the step moves on to its next source."""
    result = _run_detected_version(action, value)
    assert (result.returncode, result.stdout, result.stderr) == (1, "", "")


@pytest.mark.parametrize("action", DETECTING)
def test_detected_version_mode_without_a_value_rejects_quietly(action):
    """A missing value is a rejection too, not a traceback."""
    result = _run_detected_version(action)
    assert (result.returncode, result.stdout, result.stderr) == (1, "", "")


@pytest.mark.parametrize("action", [a for a in ACTIONS if a not in DETECTING])
def test_detected_version_mode_is_only_generated_where_used(action):
    """Actions without ``detected_version`` in spec.py get no --detected-version entry point."""
    assert "--detected-version" not in (REPO_ROOT / action / "validate.py").read_text("utf-8")
