"""Tests that the spec, the actions, and the generated validators stay in lockstep.

If someone adds an input to an action.yml but forgets the spec (or vice versa), or forgets
to forward an INPUT_* env var, these fail loudly — there is no silent "unvalidated input".
"""

from __future__ import annotations

from pathlib import Path
import re

import kit
import pytest
from spec import SPECS
import yaml

REPO_ROOT = Path(__file__).resolve().parents[2]
ACTIONS = sorted(SPECS)


def declared_inputs(action: str) -> dict[str, dict]:
    return yaml.safe_load((REPO_ROOT / action / "action.yml").read_text(encoding="utf-8"))["inputs"]


def old_names(action: str) -> dict[str, str]:
    """Map each snake_case input to the kebab-case one whose deprecated name it is.

    Both names make one INPUT_* variable, which carries the value of the new name, or else of the
    old one. So the spec and the validator know the input by its new name alone.
    """
    return {name: name.replace("_", "-") for name in declared_inputs(action) if "_" in name}


def reading(action: str, name: str) -> str:
    """Return the expression that reads an input: its own value, or else its old name's."""
    old = [old for old, new in old_names(action).items() if new == name]
    return " || ".join(f"inputs.{each}" for each in [name, *old])


def required_inputs(action: str) -> set[str]:
    return {
        name
        for name, declared in declared_inputs(action).items()
        if str(declared.get("required")).lower() == "true"
    }


def env_keys(action: str) -> set[str]:
    text = (REPO_ROOT / action / "action.yml").read_text(encoding="utf-8")
    step = re.search(r"- name: Validate Inputs.*?\n      run:", text, re.DOTALL)
    if not step:
        return set()
    return set(re.findall(r"^        (INPUT_[A-Z0-9_]+):", step.group(0), re.MULTILINE))


def test_every_input_action_has_a_spec():
    discovered = {
        p.parent.name
        for p in REPO_ROOT.glob("*/action.yml")
        if p.parent.name != "validate-inputs" and "inputs:" in p.read_text(encoding="utf-8")
    }
    assert discovered == set(SPECS)


@pytest.mark.parametrize("action", ACTIONS)
def test_validator_file_exists(action):
    assert (REPO_ROOT / action / "validate.py").is_file()


@pytest.mark.parametrize("action", ACTIONS)
def test_all_check_types_exist_in_kit(action):
    for input_name, check_type in SPECS[action]["checks"].items():
        assert check_type in kit.CHECKS, f"{action}.{input_name} -> unknown check {check_type!r}"


@pytest.mark.parametrize("action", ACTIONS)
def test_github_token_check_is_only_used_for_github_tokens(action):
    """The check knows GitHub's token prefixes, so any other issuer's real token fails it."""
    inputs = declared_inputs(action)
    wrong = [
        name
        for name, check_type in SPECS[action]["checks"].items()
        if check_type == "github_token" and "GitHub token" not in inputs[name]["description"]
    ]
    assert not wrong, f"{action}: not described as GitHub tokens, use opaque_token: {wrong}"


@pytest.mark.parametrize("action", ACTIONS)
def test_github_token_inputs_fall_back_to_the_workflow_token(action):
    """An empty token takes the job token, so `token: ''` works and the description says so."""
    text = (REPO_ROOT / action / "action.yml").read_text(encoding="utf-8")
    inputs = declared_inputs(action)
    for name, check_type in SPECS[action]["checks"].items():
        if check_type != "github_token":
            continue
        assert inputs[name].get("default", "") == "", f"{action}.{name}: default must be ''"
        assert inputs[name]["description"].rstrip().endswith("Defaults to the workflow token."), (
            f"{action}.{name}: the description must end with 'Defaults to the workflow token.'"
        )
        # The validator reads the raw value; every other use falls back to the job token.
        direct = [
            line.strip()
            for line in text.splitlines()
            if f"inputs.{name}" in line
            and not line.strip().startswith("INPUT_")
            and f"{reading(action, name)} || github.token" not in line
        ]
        assert not direct, f"{action}.{name}: read without `|| github.token`: {direct}"


@pytest.mark.parametrize("action", ACTIONS)
def test_spec_covers_exactly_the_declared_inputs(action):
    assert set(SPECS[action]["checks"]) == set(declared_inputs(action)) - set(old_names(action))


@pytest.mark.parametrize("action", [action for action in ACTIONS if old_names(action)])
def test_snake_case_input_is_a_deprecated_name(action):
    """Input names are kebab-case. An older snake_case one still works and names its successor."""
    text = (REPO_ROOT / action / "action.yml").read_text(encoding="utf-8")
    inputs = declared_inputs(action)
    for old, new in old_names(action).items():
        assert new in inputs, f"{action}.{old}: input names are kebab-case, so name it {new}"
        assert inputs[old]["description"].startswith("Deprecated: "), f"{action}.{old}"
        assert f"Use {new}." in inputs[old].get("deprecationMessage", ""), f"{action}.{old}"
        # A default of the new name would hide a value given under the old one, and a default of
        # the old name would hide the fallback after both.
        assert not inputs[new].get("default"), f"{action}.{new}: declares a default"
        assert not inputs[old].get("default"), f"{action}.{old}: declares a default"
        both = reading(action, new)
        apart = [
            line.strip()
            for line in text.splitlines()
            if re.search(rf"inputs(?:\.|\[')(?:{new}|{old})(?![\w-])", line.replace(both, ""))
        ]
        assert not apart, f"{action}: read {both} together: {apart}"


@pytest.mark.parametrize("action", ACTIONS)
def test_required_matches_action_yml(action):
    assert set(SPECS[action]["required"]) == required_inputs(action)


def test_masked_checks_exist_in_kit():
    assert set(kit.CHECKS) >= kit.MASKED_CHECKS


_CREDENTIAL_NAME = re.compile(
    r"token|secret|password|passphrase|credential|license|api.?key", re.IGNORECASE
)
# docker-build's `secrets` holds `id=path` pairs pointing at secret files, never a secret value.
_NOT_A_CREDENTIAL = {("docker-build", "secrets")}


@pytest.mark.parametrize("action", ACTIONS)
def test_credential_named_inputs_use_a_masked_check(action):
    unmasked = [
        name
        for name, check in SPECS[action]["checks"].items()
        if _CREDENTIAL_NAME.search(name)
        and check not in kit.MASKED_CHECKS
        and (action, name) not in _NOT_A_CREDENTIAL
    ]
    assert not unmasked, f"{action}: give these a check in kit.MASKED_CHECKS: {unmasked}"


@pytest.mark.parametrize("action", ACTIONS)
def test_masking_lives_only_in_the_generated_validator(action):
    assert "add-mask" not in (REPO_ROOT / action / "action.yml").read_text(encoding="utf-8")


@pytest.mark.parametrize("action", ACTIONS)
def test_env_forwarding_matches_spec(action):
    expected = {kit.common.input_variable(n) for n in SPECS[action]["checks"]}
    assert env_keys(action) == expected


@pytest.mark.parametrize("action", ACTIONS)
def test_input_whose_check_refuses_blank_declares_a_default(action):
    # Without a default, a caller leaving the input out reaches the validator as blank and fails.
    inputs = declared_inputs(action)
    refusing = [n for n, check in SPECS[action]["checks"].items() if kit.CHECKS[check]("")]
    assert [n for n in refusing if not inputs[n].get("default")] == []


def _local_action_steps():
    """Yield (workflow name, step, action.yml path) for each step running an in-repo action."""
    for pattern in ("_tests/integration/workflows/*.yml", ".github/workflows/*.yml"):
        for workflow in sorted(REPO_ROOT.glob(pattern)):
            jobs = yaml.safe_load(workflow.read_text(encoding="utf-8"))["jobs"]
            for job in jobs.values():
                for step in job.get("steps", []):
                    action_yml = REPO_ROOT / step.get("uses", "") / "action.yml"
                    if step.get("uses", "").startswith("./") and action_yml.is_file():
                        yield workflow.name, step, action_yml


def test_workflows_pass_only_declared_inputs_to_local_actions():
    # The runner only warns about an undeclared input and drops its value, so a misnamed one
    # leaves the step testing something other than what it says.
    undeclared = []
    for workflow, step, action_yml in _local_action_steps():
        metadata = yaml.safe_load(action_yml.read_text(encoding="utf-8"))
        extra = set(step.get("with", {})) - set(metadata.get("inputs") or {})
        undeclared += [f"{workflow}: {step['uses']} {name}" for name in sorted(extra)]
    assert undeclared == []


@pytest.mark.parametrize("action", ACTIONS)
def test_detected_version_mode_matches_action_yml(action):
    """An action that calls the mode must have it generated, and vice versa.

    A validator generated without the mode ignores the argument, runs main() and exits 0,
    so a missing spec entry would make the step accept every version it reads.
    """
    text = (REPO_ROOT / action / "action.yml").read_text(encoding="utf-8")
    assert ("validate.py --detected-version" in text) == ("detected_version" in SPECS[action])


@pytest.mark.parametrize("action", [a for a in ACTIONS if "detected_version" in SPECS[a]])
def test_detected_version_rule_exists_in_kit(action):
    """The rule spec.py names is a function in kit.versions, so the generator can inline it."""
    assert callable(getattr(kit.versions, SPECS[action].get("detected_version", ""), None))


_SINGLE = re.compile(r"^\s*([a-zA-Z0-9_.-]+): '((?:[^']|'')*)'\s*$")
_DOUBLE = re.compile(r'^\s*([a-zA-Z0-9_.-]+): "((?:[^"\\]|\\.)*)"\s*$')


def _scalar(line: str) -> tuple[str, str] | None:
    """Parse `key: <quoted scalar>` into (key, value), or None if the line is not one.

    Quoted values are unescaped rather than skipped. The first version of this test
    matched `['\"]([^'\"]*)['\"]`, which silently ignored any value containing a
    quote — exactly the values most likely to be mis-serialised. It skipped the JSON
    example for `platform-build-args` and so missed that it had been emitted as
    `"{"linux/amd64": ...}"`, producing three unparseable YAML blocks.
    """
    m = _SINGLE.match(line)
    if m:
        return m.group(1), m.group(2).replace("''", "'")
    m = _DOUBLE.match(line)
    if m:
        return m.group(1), m.group(2).replace('\\"', '"').replace("\\\\", "\\")
    return None


@pytest.mark.parametrize("action", ACTIONS)
def test_documented_input_values_pass_their_own_validator(action):
    """Every input value shown in a generated README must be one the action accepts.

    `make docs` substitutes kit.EXAMPLES into the generated examples so a reader can
    copy a quick start and have it run. This asserts the result: if a substitution
    silently fails, or a check is tightened without updating its example, the README
    ends up publishing a value the action's own validate.py rejects.
    """
    readme = REPO_ROOT / action / "README.md"
    if not readme.is_file():
        return
    checks = SPECS[action]["checks"]
    invalid = []
    for line in readme.read_text(encoding="utf-8").splitlines():
        parsed = _scalar(line)
        if parsed is None:
            continue
        name, value = parsed
        check = checks.get(name)
        # The runner expands a `${{ }}` value before validate.py reads it, so a README
        # showing one documents a reference: there is no literal value here to check.
        if not check or (value.startswith("${{") and value.endswith("}}")):
            continue
        error = kit.CHECKS[check](value)
        if error:
            invalid.append(f"{name}={value!r}: {error}")
    assert not invalid, f"{action}/README.md documents invalid input values: {invalid}"


_YAML_BLOCK = re.compile(r"```yaml\n(.*?)\n```", re.DOTALL)


def _yaml_error(block: str) -> str | None:
    """Return the parse error for one YAML block, or None if it parses.

    Kept out of the caller's loop so the try/except is not re-entered per block
    (ruff PERF203); it also keeps the failure message to a single line.
    """
    try:
        yaml.safe_load(block)
    except yaml.YAMLError as exc:
        return str(exc).replace("\n", " ")
    return None


@pytest.mark.parametrize("action", ACTIONS)
def test_documented_yaml_blocks_parse(action):
    """Every fenced YAML block in a generated README must actually parse.

    The value-level test above cannot catch this on its own: it asserts that each
    documented *value* is one the action accepts, so a line that fails to parse as
    YAML at all slips past it. That was the real defect behind 2d899a9 — reusing the
    generator's quote character emitted `platform-build-args: "{"linux/amd64": ...}"`
    and broke three blocks in docker-build/README.md while the value test reported
    clean. Emission is correct by construction now; this is the guard that keeps it
    that way, and it covers every block, not just the lines carrying a known input.
    """
    readme = REPO_ROOT / action / "README.md"
    if not readme.is_file():
        return
    blocks = _YAML_BLOCK.findall(readme.read_text(encoding="utf-8"))
    assert blocks, f"{action}/README.md has no YAML examples — the generator emits at least one"
    unparseable = [
        f"block {i}: {error}"
        for i, block in enumerate(blocks, 1)
        if (error := _yaml_error(block)) is not None
    ]
    assert not unparseable, f"{action}/README.md has unparseable YAML: {unparseable}"


def test_no_action_uses_the_old_validate_inputs_action():
    offenders = [
        p.parent.name
        for p in REPO_ROOT.glob("*/action.yml")
        if "uses: ivuorinen/actions/validate-inputs@" in p.read_text(encoding="utf-8")
    ]
    assert offenders == []


def test_review_filters_are_the_ones_the_required_checks_cover():
    """.coderabbit.yaml keeps each action's validator and README out of CodeRabbit's review.

    The Generated Files workflow's required checks cover exactly these patterns: generate.py
    --check fails on a top-level validate.py the spec does not generate, and the README job on a
    skipped README that is not an action's generated one. A new pattern needs its own check there.
    """
    config = yaml.safe_load((REPO_ROOT / ".coderabbit.yaml").read_text(encoding="utf-8"))
    assert config["reviews"]["path_filters"] == ["!*/validate.py", "![!_.]*/README.md"]
