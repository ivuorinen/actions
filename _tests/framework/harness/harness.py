#!/usr/bin/env python3
"""Composite-action step harness.

See docs/superpowers/specs/2026-04-20-batch-a-test-harness-design.md.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass, field
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

import yaml

RETRY_ACTION = "nick-fields/retry@"


@dataclass
class Step:
    id: str
    shell: str | None
    run: str | None
    env: dict[str, str] = field(default_factory=dict)
    if_expr: str | None = None
    uses: str | None = None


class ActionParser:
    @staticmethod
    def _load(action_dir: Path) -> dict:
        with (Path(action_dir) / "action.yml").open(encoding="utf-8") as f:
            return yaml.safe_load(f)

    @staticmethod
    def steps(action_dir: Path) -> list[dict]:
        data = ActionParser._load(action_dir)
        runs = data.get("runs") or {}
        return list(runs.get("steps") or [])

    @staticmethod
    def list_run_steps(action_dir: Path) -> list[str]:
        return [
            raw["id"] for raw in ActionParser.steps(action_dir) if "run" in raw and raw.get("id")
        ]

    @staticmethod
    def get_step(action_dir: Path, step_id: str) -> Step:
        for raw in ActionParser.steps(action_dir):
            if raw.get("id") == step_id:
                return Step(
                    id=raw["id"],
                    shell=raw.get("shell"),
                    run=raw.get("run"),
                    env=dict(raw.get("env") or {}),
                    if_expr=raw.get("if"),
                    uses=raw.get("uses"),
                )
        raise KeyError(f"step '{step_id}' not found in {action_dir}/action.yml")

    @staticmethod
    def _retry_steps(action_dir: Path) -> list[dict]:
        return [
            raw
            for raw in ActionParser.steps(action_dir)
            if str(raw.get("uses", "")).startswith(RETRY_ACTION)
        ]

    @staticmethod
    def get_retry_step(action_dir: Path, name: str) -> Step:
        """Return the retry step called `name`, with its `command:` as the script to run.

        Without a `shell` input the action spawns `command` through `bash -c` on Linux and
        macOS, and through `powershell -c` on Windows, which the harness cannot run.
        """
        for raw in ActionParser._retry_steps(action_dir):
            if raw.get("name") == name:
                inputs = raw.get("with") or {}
                return Step(
                    id=name,
                    shell=inputs.get("shell") or "bash",
                    run=inputs.get("command"),
                    env=dict(raw.get("env") or {}),
                    if_expr=raw.get("if"),
                    uses=raw["uses"],
                )
        raise KeyError(f"retry step '{name}' not found in {action_dir}/action.yml")

    @staticmethod
    def list_unguarded_retry_commands(root: Path) -> list[str]:
        """Name each multi-line retry `command:` under `root` not beginning with `set -eu`."""
        unguarded = []
        for action_file in sorted(Path(root).glob("*/action.yml")):
            for raw in ActionParser._retry_steps(action_file.parent):
                command = str((raw.get("with") or {}).get("command", ""))
                lines = command.strip().splitlines()
                if len(lines) > 1 and lines[0].strip() != "set -eu":
                    unguarded.append(f"{action_file.parent.name}: {raw.get('name')}")
        return unguarded

    @staticmethod
    def list_retry_steps_without_bash(root: Path) -> list[str]:
        """Name each retry step under `root` whose `with: shell` is not bash.

        The commands are POSIX sh scripts. nick-fields/retry runs PowerShell on Windows unless
        told otherwise, and refuses sh there, so bash is the one shell that runs them
        on every runner.
        """
        return [
            f"{action_file.parent.name}: {raw.get('name')}"
            for action_file in sorted(Path(root).glob("*/action.yml"))
            for raw in ActionParser._retry_steps(action_file.parent)
            if str((raw.get("with") or {}).get("shell", "")) != "bash"
        ]


class UnsupportedExpressionError(ValueError):
    """Raised when an expression uses a construct the harness does not implement."""


class ExpressionResolver:
    """Resolves the subset of ${{ }} expressions used in this repo.

    Supported: inputs.X, steps.X.outputs.Y, github.X, env.X, string literals,
    the || (default) operator, == and != equality. Unsupported constructs
    raise UnsupportedExpressionError — no silent fallback.

    Values keep their JSON type while an expression is reduced, so || and an if:
    condition apply GitHub's truthiness (false, 0, null and "" are falsy, any other
    string is truthy). == and != compare the rendered text, a simplification of
    GitHub's type coercion. A value becomes text only when the result is rendered.
    """

    _TOKEN_RE = re.compile(
        r"""
        \s+                              # whitespace (skipped)
        | '([^']*)'                      # string literal  (group 1)
        | (==|!=|\|\|)                   # operator        (group 2)
        | ([A-Za-z_][A-Za-z0-9_.-]*)     # identifier/path (group 3)
        """,
        re.VERBOSE,
    )

    def __init__(self, context: dict) -> None:
        self.context = context

    # ---------- public ----------

    def resolve(self, text: str) -> str:
        out: list[str] = []
        i = 0
        while i < len(text):
            if text.startswith("${{", i):
                end = text.find("}}", i + 3)
                if end == -1:
                    raise UnsupportedExpressionError(f"unterminated expression: {text!r}")
                expr = text[i + 3 : end]
                out.append(self._render(self._reduce_expression(expr)))
                i = end + 2
            else:
                out.append(text[i])
                i += 1
        return "".join(out)

    def is_truthy(self, text: str) -> bool:
        stripped = text.strip()
        if stripped.startswith("${{") and stripped.endswith("}}") and stripped.count("${{") == 1:
            return self._truthy(self._reduce_expression(stripped[3:-2]))
        # Text around an expression makes the condition a string, which is truthy unless empty.
        return self.resolve(text).strip() != ""

    # ---------- values ----------

    @staticmethod
    def _truthy(value: object) -> bool:
        if value is None:
            return False
        if isinstance(value, (bool, int, float)):
            return bool(value)
        return value != ""

    @staticmethod
    def _render(value: object) -> str:
        if value is None:
            return ""
        # Python renders JSON's true as "True"; GitHub's expressions render it as "true".
        if isinstance(value, bool):
            return str(value).lower()
        return str(value)

    # ---------- parser ----------

    def _tokenize(self, expr: str) -> list[tuple[str, str]]:
        tokens: list[tuple[str, str]] = []
        for match in self._TOKEN_RE.finditer(expr):
            s_lit, op, ident = match.group(1), match.group(2), match.group(3)
            if s_lit is not None:
                tokens.append(("str", s_lit))
            elif op:
                tokens.append(("op", op))
            elif ident:
                tokens.append(("id", ident))
        return tokens

    def _reduce_expression(self, expr: str) -> object:
        tokens = self._tokenize(expr)
        if not tokens:
            raise UnsupportedExpressionError(f"empty expression: {expr!r}")
        if len(tokens) % 2 == 0:
            raise UnsupportedExpressionError(f"malformed expression (even token count): {expr!r}")
        result = self._reduce_value(tokens[0])
        i = 1
        while i < len(tokens):
            if i + 1 >= len(tokens):
                raise UnsupportedExpressionError(
                    f"malformed expression (trailing operator): {expr!r}"
                )
            op_kind, op = tokens[i]
            if op_kind != "op":
                raise UnsupportedExpressionError(f"expected operator, got {tokens[i]}")
            rhs = self._reduce_value(tokens[i + 1])
            if op == "||":
                result = result if self._truthy(result) else rhs
            elif op == "==":
                result = self._render(result) == self._render(rhs)
            elif op == "!=":
                result = self._render(result) != self._render(rhs)
            else:
                raise UnsupportedExpressionError(f"unknown operator: {op}")
            i += 2
        return result

    def _reduce_value(self, token: tuple[str, str]) -> object:
        kind, text = token
        if kind == "str":
            return text
        if kind == "id":
            return self._resolve_identifier(text)
        raise UnsupportedExpressionError(f"expected value, got {token}")

    def _resolve_identifier(self, path: str) -> object:
        parts = path.split(".")
        head = parts[0]
        allowed = {"inputs", "steps", "github", "env"}
        if head not in allowed:
            raise UnsupportedExpressionError(
                f"unsupported context '{head}' (allowed: {sorted(allowed)})"
            )
        node: object = self.context.get(head, {})
        for part in parts[1:]:
            if not isinstance(node, dict):
                return ""
            node = node.get(part, "")
        return node


def _resolve_python_exe() -> str:
    """T-C1: Return the Python executable that harness stubs should invoke.

    Uses sys.executable — the absolute path to the currently-running interpreter.
    This is always correct whether invoked via ``uv run``, a plain venv, or a
    system Python, and avoids PATH lookups that fail under the harness's
    restricted child-process PATH.
    """
    return sys.executable


class MockRegistry:
    """Materializes mocked external commands as executable stubs on $PATH."""

    # T-C1: shebang uses harness-resolved Python so uv-managed envs work on CI
    STUB_TEMPLATE = """#!/bin/sh
# generated by harness MockRegistry
{python_exe} '{dispatcher}' '{cmd}' '{mocks_json}' "$@"
"""

    DISPATCHER_TEMPLATE = '''#!/usr/bin/env python3
"""Runtime stub dispatcher. Records the call, matches argv glob, emits output."""
import fnmatch, json, os, sys
cmd = sys.argv[1]
mocks_path = sys.argv[2]
with open(os.path.join(os.path.dirname(mocks_path), "calls.jsonl"), "a", encoding="utf-8") as f:
    f.write(json.dumps([cmd, *sys.argv[3:]]) + "\\n")
argv_joined = " ".join(sys.argv[3:])
with open(mocks_path, encoding="utf-8") as f:
    mocks = json.load(f)
for m in mocks:
    if m["command"] != cmd:
        continue
    if fnmatch.fnmatchcase(argv_joined, m["argv_glob"]):
        # A successful call writes the file a tool would at an OPTION=PATH argument, such as
        # buildx's --metadata-file, which the step may have named with mktemp. A mock's own
        # content stands in for the shared one.
        option = os.environ.get("HARNESS_MOCK_WRITES_OPTION", "")
        if option and int(m.get("exit", 0)) == 0:
            content = m.get("writes", os.environ.get("HARNESS_MOCK_WRITES_CONTENT", ""))
            for arg in sys.argv[3:]:
                if arg.startswith(option + "="):
                    with open(arg[len(option) + 1:], "w", encoding="utf-8") as out:
                        out.write(content)
        sys.stdout.write(m.get("stdout", ""))
        if m.get("stdout") and not m["stdout"].endswith("\\n"):
            sys.stdout.write("\\n")
        sys.exit(int(m.get("exit", 0)))
sys.stderr.write(f"::error::unregistered call to {cmd} {argv_joined}\\n")
sys.exit(127)
'''

    # External service / network CLIs that must be mocked in hermetic tests.
    # GitHub-hosted runners install some of these (notably gh) into /usr/bin, so a
    # PATH that keeps the standard system dirs cannot exclude them. Each is shadowed
    # by a not-found stub in bin_dir (first on PATH) unless the test mocks it, so an
    # unmocked external command fails deterministically instead of reaching the real
    # binary on the runner — regardless of where that binary is installed.
    BLOCKED_COMMANDS = (
        "gh",
        "curl",
        "wget",
        "docker",
        "kubectl",
        "terraform",
        "tflint",
        "aws",
        "gcloud",
        "az",
        "npm",
        "npx",
        "pnpm",
        "yarn",
        "bun",
        "bunx",
        "rsync",
        # dotnet reaches the network via `dotnet nuget push` (csharp-publish) and
        # `dotnet restore`. It ships in /usr/bin on .NET-equipped runners, which is
        # on the child PATH, so without this entry an unmocked call runs the real
        # toolchain against a live feed instead of failing.
        "dotnet",
    )

    NOT_FOUND_TEMPLATE = """#!/bin/sh
# generated by harness MockRegistry: unmocked external command blocked for hermeticity
printf '%s: not found (unmocked external command; mock it with mock_command)\\n' '{cmd}' >&2
exit 127
"""

    @staticmethod
    def materialize(session_dir: Path) -> Path:
        session_dir = Path(session_dir)
        mocks_path = session_dir / "mocks.json"
        if not mocks_path.exists():
            mocks_path.write_text("[]", encoding="utf-8")
        # T-M5: use explicit utf-8 encoding for mocks.json reads
        mocks = json.loads(mocks_path.read_text(encoding="utf-8"))

        bin_dir = session_dir / "bin"
        bin_dir.mkdir(exist_ok=True)

        dispatcher = session_dir / "_dispatcher.py"
        dispatcher.write_text(MockRegistry.DISPATCHER_TEMPLATE, encoding="utf-8")
        dispatcher.chmod(dispatcher.stat().st_mode | stat.S_IXUSR)

        # T-C1: resolve the same Python executable that _harness_python() would use
        python_exe = _resolve_python_exe()

        commands = {m["command"] for m in mocks}
        for cmd in commands:
            stub = bin_dir / cmd
            stub.write_text(
                MockRegistry.STUB_TEMPLATE.format(
                    python_exe=python_exe,
                    dispatcher=dispatcher,
                    cmd=cmd,
                    mocks_json=mocks_path,
                ),
                encoding="utf-8",
            )
            stub.chmod(stub.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)

        # Shadow unmocked external CLIs with a not-found stub so they fail
        # deterministically regardless of where they are installed on the runner.
        for cmd in MockRegistry.BLOCKED_COMMANDS:
            if cmd in commands:
                continue  # explicitly mocked -> real mock stub written above
            stub = bin_dir / cmd
            stub.write_text(MockRegistry.NOT_FOUND_TEMPLATE.format(cmd=cmd), encoding="utf-8")
            stub.chmod(stub.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)

        return bin_dir


def _inputs_from_env() -> dict[str, str]:
    out: dict[str, str] = {}
    for key, value in os.environ.items():
        if not key.startswith("INPUT_"):
            continue
        name = key[len("INPUT_") :].lower()
        out[name] = value
        if "_" in name:
            out[name.replace("_", "-")] = value
    # INPUT_NPM_TOKEN sets both npm-token and npm_token. A spec that needs one without the other,
    # as for an input and its deprecated name, sets them by their exact names here.
    return out | json.loads(os.environ.get("HARNESS_INPUTS") or "{}")


def _event_payload() -> dict:
    """Return the payload behind github.event, as the runner does from GITHUB_EVENT_PATH."""
    path = Path(os.environ.get("GITHUB_EVENT_PATH", ""))
    if not path.is_file():
        return {}
    with path.open(encoding="utf-8") as f:
        return json.load(f)


def _build_context(action_dir: Path | None = None) -> dict:
    return {
        "inputs": _inputs_from_env(),
        "github": {
            "event": _event_payload(),
            "token": os.environ.get("GITHUB_TOKEN", "ghp_fixture_token_0000000000000000000000"),
            "actor": os.environ.get("GITHUB_ACTOR", "test-actor"),
            "repository": os.environ.get("GITHUB_REPOSITORY", "ivuorinen/actions"),
            "workspace": os.environ.get("GITHUB_WORKSPACE", str(Path.cwd())),
            "run_id": os.environ.get("GITHUB_RUN_ID", "1"),
            "event_name": os.environ.get("GITHUB_EVENT_NAME", "push"),
            "action_path": str(action_dir.resolve()) if action_dir else "",
        },
        "env": dict(os.environ),
        # run_step executes one step without its predecessors, so a spec supplies their outputs.
        "steps": json.loads(os.environ.get("HARNESS_STEP_OUTPUTS") or "{}"),
    }


def _parse_kv_content(content: str) -> dict[str, str]:
    """Parse KEY=VALUE and heredoc KEY<<DELIMITER\\nvalue\\nDELIMITER entries.

    T-M1: shared parser used by both $GITHUB_OUTPUT and $GITHUB_ENV readers.
    Heredoc format is handled before the simple = split so multi-line values
    are captured correctly.
    """
    out: dict[str, str] = {}
    lines = content.splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        if line.startswith("#") or not line.strip():
            i += 1
            continue
        # Multi-line value: line has "KEY<<DELIM" form with no = before the opener
        if "<<" in line and "=" not in line[: line.index("<<")]:
            key, _, delimiter = line.partition("<<")
            key = key.strip()
            delimiter = delimiter.strip()
            value_lines: list[str] = []
            i += 1
            while i < len(lines) and lines[i] != delimiter:
                value_lines.append(lines[i])
                i += 1
            out[key] = "\n".join(value_lines)
            i += 1  # skip closing delimiter line
            continue
        # Simple KEY=VALUE
        if "=" in line:
            k, _, v = line.partition("=")
            out[k.strip()] = v
        i += 1
    return out


def _parse_github_output(github_output: Path) -> dict[str, str]:
    """Parse $GITHUB_OUTPUT content for use in later if: expressions."""
    if not github_output.exists():
        return {}
    return _parse_kv_content(github_output.read_text(encoding="utf-8"))


def _read_appended_bytes(path: Path, offset: int) -> bytes:
    """Return bytes written to path since offset, guarding against TOCTOU races."""
    if not path.exists():
        return b""
    with path.open("rb") as handle:
        current_size = os.fstat(handle.fileno()).st_size
        handle.seek(0 if current_size < offset else offset)
        return handle.read()


def _run_owned(
    action_dir: Path,
    session: Path,
    github_output: Path,
    github_env: Path,
) -> int:
    context = _build_context(action_dir=action_dir)
    steps_ctx: dict = context["steps"]
    step_output_index = 0

    for raw in ActionParser.steps(action_dir):
        step_output_index += 1
        if "uses" in raw:
            continue
        step_id = raw.get("id") or f"_anon_{len(steps_ctx)}"
        step = Step(
            id=step_id,
            shell=raw.get("shell"),
            run=raw.get("run"),
            env=dict(raw.get("env") or {}),
            if_expr=raw.get("if"),
            uses=None,
        )
        if step.if_expr is not None:
            if_text = step.if_expr
            if not if_text.strip().startswith("${{"):
                if_text = "${{ " + if_text + " }}"
            if not ExpressionResolver(context).is_truthy(if_text):
                continue

        github_output_offset = github_output.stat().st_size if github_output.exists() else 0
        # Issue #559: track GITHUB_ENV writes so subsequent steps see exports
        github_env_offset = github_env.stat().st_size if github_env.exists() else 0

        rc = _execute_step(step, context, session, github_output, github_env)
        if rc != 0:
            return rc

        appended_output = _read_appended_bytes(github_output, github_output_offset)
        step_output_path = session / f".github_output_{step_output_index}"
        step_output_path.write_bytes(appended_output)
        outputs = _parse_github_output(step_output_path)
        steps_ctx[step_id] = {"outputs": outputs}

        appended_env = _read_appended_bytes(github_env, github_env_offset)
        if appended_env:
            env_entries = _parse_kv_content(appended_env.decode("utf-8", errors="replace"))
            context["env"].update(env_entries)

    return 0


def _execute_step(
    step: Step,
    context: dict,
    session: Path,
    github_output: Path,
    github_env: Path,
) -> int:
    if step.run is None:
        raise ValueError(f"step {step.id} has no run: block")
    shell = step.shell or "sh"
    if shell not in ("sh", "bash"):
        raise UnsupportedExpressionError(f"unsupported shell: {shell}")
    # GitHub interpolates ${{ }} into the script text before the shell runs it. The harness does
    # not, so such a script would run here as literal text and pass or fail for the wrong reason.
    # This repository passes every value through env: instead.
    if "${{" in step.run:
        raise UnsupportedExpressionError(
            f"step {step.id}: the script contains a ${{{{ }}}} expression; "
            "pass the value through env:"
        )

    resolver = ExpressionResolver(context)
    resolved_env = {k: resolver.resolve(v) for k, v in step.env.items()}

    bin_dir = MockRegistry.materialize(session)

    child_env = os.environ.copy()
    # Issue #559: propagate env vars exported by previous steps via $GITHUB_ENV
    child_env.update(context.get("env", {}))
    child_env.update(resolved_env)
    # bin_dir is first so mock stubs and the not-found stubs for unmocked external
    # CLIs (see MockRegistry.BLOCKED_COMMANDS) shadow anything below. Standard
    # coreutils dirs stay available so the shell can find sh/printf/grep/awk etc.
    # We can't exclude external CLIs by omitting dirs here — runners ship e.g. gh
    # in /usr/bin alongside coreutils — so hermeticity comes from the bin_dir stubs.
    child_env["PATH"] = f"{bin_dir}:/usr/bin:/bin:/usr/sbin:/sbin"
    child_env["GITHUB_OUTPUT"] = str(github_output)
    child_env["GITHUB_ENV"] = str(github_env)

    proc = subprocess.run(
        [shell, "-c", step.run],
        env=child_env,
        check=False,
    )
    return proc.returncode


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="harness")
    sub = parser.add_subparsers(dest="command", required=True)

    def add_execution_arguments(subparser: argparse.ArgumentParser) -> None:
        subparser.add_argument("action_dir")
        subparser.add_argument("--session", required=True)
        subparser.add_argument("--github-output", required=True)
        subparser.add_argument("--github-env", required=True)

    p_run = sub.add_parser("run-step")
    add_execution_arguments(p_run)
    p_run.add_argument("step")

    p_retry = sub.add_parser("run-retry-step")
    add_execution_arguments(p_retry)
    p_retry.add_argument("step")

    add_execution_arguments(sub.add_parser("run-owned"))

    p_resolve = sub.add_parser("resolve-expr")
    p_resolve.add_argument("expr")
    p_resolve.add_argument("--session", required=True)

    p_list = sub.add_parser("list-run-steps")
    p_list.add_argument("action_dir")

    # The static checks over every action's retry steps, each printing one entry per line.
    retry_checks = {
        "list-unguarded-retry-commands": ActionParser.list_unguarded_retry_commands,
        "list-retry-steps-without-bash": ActionParser.list_retry_steps_without_bash,
    }
    for name in retry_checks:
        sub.add_parser(name).add_argument("root")

    p_output = sub.add_parser("expect-output")
    p_output.add_argument("file")
    p_output.add_argument("key")
    p_output.add_argument("expected")

    args = parser.parse_args(argv)

    if args.command == "expect-output":
        # The value GitHub stores for a key: the last one written, heredoc bodies parsed as values.
        # Compared here because shell command substitution would strip its trailing newlines.
        outputs = _parse_github_output(Path(args.file))
        expected = f"expected {args.expected!r} in {args.file}"
        if args.key not in outputs:
            print(f"expect_output: {args.key} was never written, {expected}", file=sys.stderr)
            return 1
        if outputs[args.key] != args.expected:
            print(
                f"expect_output: {args.key} is {outputs[args.key]!r}, {expected}", file=sys.stderr
            )
            return 1
        return 0

    if args.command == "list-run-steps":
        for step_id in ActionParser.list_run_steps(Path(args.action_dir)):
            print(step_id)
        return 0

    if args.command in retry_checks:
        for entry in retry_checks[args.command](Path(args.root)):
            print(entry)
        return 0

    if args.command == "resolve-expr":
        ctx: dict = {}
        ctx_path = Path(args.session) / "context.json"
        if ctx_path.exists():
            with ctx_path.open(encoding="utf-8") as f:
                ctx = json.load(f)
        print(ExpressionResolver(ctx).resolve(args.expr))
        return 0

    if args.command in ("run-step", "run-retry-step"):
        context = _build_context(action_dir=Path(args.action_dir))
        get_step = (
            ActionParser.get_step if args.command == "run-step" else ActionParser.get_retry_step
        )
        step = get_step(Path(args.action_dir), args.step)
        return _execute_step(
            step,
            context,
            Path(args.session),
            Path(args.github_output),
            Path(args.github_env),
        )

    if args.command == "run-owned":
        return _run_owned(
            Path(args.action_dir),
            Path(args.session),
            Path(args.github_output),
            Path(args.github_env),
        )

    print(f"unimplemented: {args.command}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
