# `_validation/` — per-action input validation

Each action validates its own inputs with a **self-contained `validate.py`** — pure-stdlib
Python, no third-party packages, no `uv`, and no dependency on any other action. Those
validators are **generated** from a single source of truth that lives here.

## Why

Previously every action called a shared `validate-inputs` action. That coupled each action
to a separately-pinned dependency (so a stale pin could silently skip new validation), and
it pulled in `astral-sh/setup-uv` + a network install + PyYAML on every run. The
self-contained model removes all of that: validation ships _atomically_ with each action.

## Layout

| File          | Role                                                                                                          |
| ------------- | ------------------------------------------------------------------------------------------------------------- |
| `kit/`        | Canonical check functions — `CHECKS[type](value) -> error \| None`. Every regex/enum/range is here, **once**. |
| `spec.py`     | Hand-edited map: `SPECS[action] = {"required": [...], "checks": {input: type}}`.                              |
| `generate.py` | Inlines the exact source of the checks each action needs into `<action>/validate.py`.                         |
| `tests/`      | pytest: kit unit tests, a drift test, and spec/coverage tests.                                                |

The kit is a package with one module per domain: `tokens.py`, `versions.py`, `docker.py`,
`codeql.py`, `paths.py`, `network.py` and `formats.py`. `common.py` holds the helpers that checks
in more than one module call, and `__init__.py` gathers every check of the modules in `MODULES`
into `CHECKS`. A new module is added to `MODULES`; `tests/test_kit.py` fails until it is.

A generated `<action>/validate.py` contains: a small preamble (`_skip`, `_enum`, …),
only the checks that action uses (copied verbatim from the kit), the kit helpers a later step
of the action imports from it (see [A check after checkout](#a-check-after-checkout)), a `CHECKS` map, a
`REQUIRED` set, a `MASKED_INPUTS` list of input names, and a `main()` that reads `INPUT_*`
env vars, masks those inputs, and exits non-zero with `::error::` annotations on any failure.

## Contract every check follows

- **Empty** value → accepted (inputs are optional unless listed in `REQUIRED`). `boolean`,
  `numeric_range_1_10`, `report_format` and `golangci_report_format` refuse it: those inputs all
  declare a default, so blank means the caller passed it, and the steps reading them would
  otherwise quietly skip their work. An `INPUT_*` variable that is unset is not checked;
  `action.yml` forwards every input, so that only happens when a validator runs standalone.
- **Whitespace-only, non-empty** value → refused by the runner before any check. GitHub applies
  an input's default only when the caller leaves it out, and `${{ inputs.x || default }}` takes
  any non-empty string as set, so the value would reach a step or `with:` unchanged. The checks
  themselves (`_skip`) still treat it as blank; the test harness's `validate_input`
  (`_tests/shared/validation_core.py`) refuses it as the runner does.
- **Everything else** → checked as literal data, exactly as the action will use it. The runner
  expands `${{ … }}` before `validate.py` reads `INPUT_*` and never expands `$VAR` in an input,
  so no check skips either as a reference. A value that still contains one passes only where
  that text fits the check's format: `url` accepts `https://example.com/$VAR`, while
  `file_path` rejects `src/$VAR`. Surrounding whitespace and newlines are rejected, except in
  the inputs that are multi-line by design.

These checks look at less than the whole value, so callers must not rely on them to reject
everything else:

- **List checks** split the value on their separators and allow spaces or tabs around each item.
  They reject a newline, except `repository_list` and `key_value_list`, which take one entry per
  line. `path_list` does not split on a comma inside braces, which belongs to a glob.
- **`codeql_config`** holds inline YAML and rejects only unsafe YAML tags (`!!python/` and the
  like). Any other text passes, `${{ … }}` included.

Validation is **fail-closed**: an invalid value prints `::error::` and exits 1 before the
action does any work.

## Masking credentials

An input whose check type is in `kit.MASKED_CHECKS` is a credential. Its validator prints
`::add-mask::` for it before running any check, one command per non-blank line, with `%`
encoded because the runner decodes command data. This is the only masking mechanism: an
`action.yml` never masks an input itself, and `tests/test_spec.py` fails if one does, or if
an input named like a credential uses another check type.

## Input names

Input names are kebab-case. An input once named in snake_case keeps that name as a deprecated
input, which applies when the new one is left out or empty. The two names make one `INPUT_*`
variable, so `action.yml` sets it to `${{ inputs.npm-token || inputs.npm_token }}` and reads
them that way everywhere else, and `spec.py` lists the new name alone. Neither may declare a
default, which would hide a value given under the other name or the fallback after both.
`tests/test_spec.py` fails on any other snake_case input.

## Changing what an action validates

1. Edit `spec.py` (to change an input→check mapping or required list) or the check's module
   in `kit/` (to change a check's logic — affects every action that uses it).
2. Run `make update-validators` (regenerates every `<action>/validate.py`).
3. Review `git diff '*/validate.py'`.

Never hand-edit a generated `<action>/validate.py` — a PreToolUse hook blocks it, and
`python3 _validation/generate.py --check` fails CI if any committed validator is stale. It
also fails on a top-level `validate.py`, in any case, that the spec does not generate:
CodeRabbit skips every such file as generated, so that check stands in for its review.

## How an action runs it

```yaml
- name: Validate Inputs
  shell: sh
  working-directory: ${{ github.action_path }}
  env:
    INPUT_TOKEN: ${{ inputs.token }}
    # … one INPUT_<UPPER_SNAKE> per input in spec.py …
  run: |
    set -eu
    if ! command -v python3 >/dev/null 2>&1; then
      echo "::error::python3 is required to validate inputs"
      exit 1
    fi
    python3 validate.py
```

## A check after checkout

`validate.py` runs before an action checks out the repository, so it sees only the text of each
input. A check that needs the files lives in the kit too, as a helper a later step imports from
the action's `validate.py`. docker-build's and docker-publish's Check Build Paths steps call
`_build_paths_error`, which refuses a path that resolves outside the workspace (for a local cache,
outside the workspace and `RUNNER_TEMP`), and a local cache or OCI layout that is not a directory,
holds a symlink or cannot be read. Each step sets every `INPUT_*` variable the helper reads, empty
for an input the action does not have, so none comes from the job's environment:

```sh
python3 -I -B - <<'PY'
import os
import sys

sys.path.insert(0, os.environ["ACTION_PATH"])
from validate import _build_paths_error

if error := _build_paths_error():
    print(f"::error::{error}")
    sys.exit(1)
PY
```

The `from validate import` line, on one line, is the only place that names those helpers:
`generate.py` includes each name it imports, and the helpers each of them calls, and fails on a
name that is no kit helper.

## Versions read from repository files

Some actions also read a tool version from a file in the checked-out repository
(`.tool-versions`, `global.json`, `go.mod`, ...). That value is untrusted and is not an
input, so it has its own rule: `is_detected_version` or `is_detected_dotnet_version` in
`kit/versions.py`, named by `detected_version` in `spec.py`. Neither has the `_skip` gate, and a
rejected value is not an error: the step moves on to its next source.

`validate.py` and `python3` are the only things a step can rely on at runtime, so the rule
ships there and a step asks it by exit status:

```yaml
- name: Detect Version
  shell: sh
  env:
    ACTION_PATH: ${{ github.action_path }}
  run: |
    set -eu
    command -v python3 >/dev/null 2>&1 || { echo "::error::python3 is required to validate detected versions"; exit 1; }
    validate_version() {
      (cd "$ACTION_PATH" && python3 validate.py --detected-version "$1")
    }
```

Run it from the action directory, not the checkout: a checkout's `.python-version` or
`.tool-versions` would otherwise steer a `python3` version-manager shim.

## Tests

```sh
make test-python              # pytest _validation/tests (kit + drift + coverage)
make update-validators        # regenerate all validators
python3 _validation/generate.py --check   # fail if a validator is stale or not generated
```
