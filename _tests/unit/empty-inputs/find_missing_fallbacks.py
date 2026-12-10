"""Report each reference to an input that an empty value would turn away from its default.

The runner applies an input's default only when the caller leaves the input out. A caller that
passes an empty string, as a reusable workflow does with an input of its own that is unset,
gets the empty string, and the generated validate.py takes it as unset. So every reference to
an input whose default is not empty must fall back to that default: ``inputs.name || 'default'``,
or, for a default that is a whole expression such as ``${{ github.event.release.tag_name }}``,
``inputs.name || github.event.release.tag_name``. The fallback is compared with the input's own
default, so the two cannot drift apart.

An input is exempt when the action's validate.py refuses an empty value for it, as it does for a
boolean: the action never runs with one. The step that runs validate.py may pass the value as
given in the input's own INPUT_* variable where the default is literal text, since validate.py
takes an empty value as unset; a default that is an expression varies with the run, so
validate.py must see it through the same fallback. Every other value in that step is checked. An
action file with no validate.py beside it, as in the scanner's own tests, has every input with a
default checked.
"""

import os
from pathlib import Path
import re
import subprocess
import sys

import yaml

# The variable a step passes an input in to validate.py is named by the kit, which generate.py
# writes into each validator. Specs run in parallel, so the kit is imported without writing its
# bytecode, as validation_core.py imports it.
sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "_validation"))
sys.dont_write_bytecode = True
from kit.common import input_variable

VALIDATOR_LINE = re.compile(r"^\s*python3 validate\.py\s*$", re.MULTILINE)
WHOLE_EXPRESSION = re.compile(r"\$\{\{\s*(.*?)\s*\}\}")


def mapping_get(node, key):
    """Return the value node under ``key`` in a mapping node, or None."""
    if isinstance(node, yaml.MappingNode):
        for key_node, value in node.value:
            if key_node.value == key:
                return value
    return None


def scalars(node, *, forwarding=False, key=None):
    """Yield (scalar node, the variable it sets for validate.py, or None) below ``node``.

    A scalar sets one when it is a value in the ``env`` of a step that runs validate.py.
    """
    if isinstance(node, yaml.MappingNode):
        run = mapping_get(node, "run")
        validator = isinstance(run, yaml.ScalarNode) and VALIDATOR_LINE.search(run.value)
        for key_node, value in node.value:
            env = bool(validator) and key_node.value == "env"
            yield from scalars(value, forwarding=forwarding or env, key=key_node.value)
    elif isinstance(node, yaml.SequenceNode):
        for item in node.value:
            yield from scalars(item)
    elif isinstance(node, yaml.ScalarNode):
        yield node, key if forwarding else None


def accepts_empty(validator, names):
    """Return the names, of ``names``, whose empty value ``validator`` lets through.

    validate.py runs once, with the INPUT_* variable of each name set to the empty string, named
    as the step that runs it names it. It prints ``::error::<action>: <input>: <reason>`` for
    each input it refuses, a required input it was not given among them.
    """
    if not validator.exists():
        return set(names)
    env = {"PATH": os.environ.get("PATH", "")}
    env.update({input_variable(name): "" for name in names})
    command = [sys.executable, "-I", "-B", str(validator)]
    result = subprocess.run(command, env=env, capture_output=True, text=True, check=False)
    errors = [
        line.split(": ") for line in result.stdout.splitlines() if line.startswith("::error::")
    ]
    if result.returncode != 0 and not errors:
        sys.exit(f"{validator}: failed without naming an input: {result.stderr}")
    return set(names) - {fields[1] for fields in errors if len(fields) > 2}


def fallback_pattern(default):
    """Return the regex the text after ``inputs.name`` must start with."""
    whole = WHOLE_EXPRESSION.fullmatch(default)
    if whole:
        return re.compile(r"\s*\|\|\s*" + re.escape(whole.group(1)) + r"(?![\w.-])")
    return re.compile(r"\s*\|\|\s*'" + re.escape(default.replace("'", "''")) + "'")


def missing_fallbacks(path):
    """Yield (line, input name, default) for each reference in ``path`` with no fallback.

    The line is where the value holding the reference starts.
    """
    root = yaml.compose(Path(path).read_text(encoding="utf-8"))
    inputs = mapping_get(root, "inputs")
    defaults = {}
    for key_node, spec in inputs.value if isinstance(inputs, yaml.MappingNode) else []:
        default = mapping_get(spec, "default")
        if isinstance(default, yaml.ScalarNode) and default.value != "":
            defaults[key_node.value] = default.value
    names = accepts_empty(Path(path).parent / "validate.py", defaults)
    checks = {name: fallback_pattern(defaults[name]) for name in names}
    for key_node, value in root.value:
        if key_node.value == "inputs":
            continue
        for node, variable in scalars(value):
            for name, pattern in checks.items():
                literal = not WHOLE_EXPRESSION.fullmatch(defaults[name])
                if literal and variable == input_variable(name):
                    continue
                for match in re.finditer(r"inputs\." + re.escape(name) + r"(?![\w-])", node.value):
                    if not pattern.match(node.value, match.end()):
                        yield node.start_mark.line + 1, name, defaults[name]


def main(paths):
    status = 0
    for path in paths:
        try:
            found = list(missing_fallbacks(path))
        except yaml.YAMLError as error:
            print(f"{path}: cannot be read as YAML: {error}")
            status = 1
            continue
        for line, name, default in found:
            print(f"{path}:{line}: inputs.{name} has no fallback to its default {default!r}")
            status = 1
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
