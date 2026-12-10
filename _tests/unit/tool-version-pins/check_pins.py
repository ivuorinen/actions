"""Check how each action pins the tools it installs and the versions it sets up.

The actions are ``<root>/*/action.yml`` and the repository's own ``.github/actions/*/action.yml``,
which Renovate's managers read as well.

Prints one line per violation and exits 1. A clean tree prints the number of Renovate comments
it checked, and a tree with none of them fails, so the check cannot pass by finding nothing.
"""

from __future__ import annotations

import importlib.util
from pathlib import Path
import re
import sys

import yaml

SHARED = Path(__file__).resolve().parents[2] / "shared"


def load_shared(name: str):
    """Import _tests/shared/<name>.py, which is not on sys.path."""
    path = SHARED / f"{name}.py"
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        sys.exit(f"{path}: cannot be loaded")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


sh = load_shared("shell_scripts")
renovate = load_shared("renovate_managers")

# customManagers:githubActionsVersions, from renovatebot/renovate's
# lib/config/presets/internal/custom-managers.preset.ts. A comment outside this shape is never
# seen by Renovate, so its pin goes stale silently. Copied here because the contract lives
# upstream; only the named-group syntax differs (JavaScript's ?<x> is Python's ?P<x>).
RENOVATE_PRESET = re.compile(
    r"# renovate: datasource=(?P<datasource>[a-zA-Z0-9-._]+?) depName=(?P<depName>[^\s]+?)"
    r"(?: (?:lookupName|packageName)=(?P<packageName>[^\s]+?))?"
    r"(?: versioning=(?P<versioning>[^\s]+?))?"
    r"(?: extractVersion=(?P<extractVersion>[^\s]+?))?"
    r"(?: registryUrl=(?P<registryUrl>[^\s]+?))?"
    r"\s+[A-Za-z0-9_]+?_VERSION\s*:\s*[\"']?(?P<currentValue>.+?)[\"']?\s"
)

# An exact version: three components, or qemu-vX.Y.Z as tonistiigi/binfmt publishes it.
EXACT_VERSION = re.compile(r"^(qemu-)?v?\d+\.\d+\.\d+$")

# setup-php takes major.minor and installs that line's newest patch, so a PHP pin can be no finer.
# For every other tool a two-component value is a range: npm reads 1.2 as 1.2.x.
MAJOR_MINOR_DEPS = {"php/php-src"}
MAJOR_MINOR = re.compile(r"^\d+\.\d+$")

# A reference to whatever upstream published last, anywhere in the file.
FLOATING_LINE = re.compile(r"@(latest|stable|main|master)\b|\bbun-version:\s*latest\b")


# For each package runner, the global options before its subcommand that take an argument.
GLOBAL_OPTIONS = {
    "npm": {
        "--prefix",
        "--workspace",
        "-w",
        "--registry",
        "--userconfig",
        "--globalconfig",
        "--cache",
        "--loglevel",
        "--include",
        "--omit",
    },
    "pnpm": {"-C", "--dir", "--filter", "-F"},
    "yarn": {"--cwd"},
    "bun": {"--cwd", "--config", "-c"},
    # The ones `uv --help` lists with a <VALUE>, and the hidden ones uv 0.13.6 reads a value for
    # before a subcommand: probed with `uv <option> x help`.
    "uv": {
        "--allow-insecure-host",
        "--cache-dir",
        "--color",
        "--config-file",
        "--directory",
        "--preview-feature",
        "--preview-features",
        "--project",
        "--python-fetch",
        "--python-preference",
        "--trusted-host",
    },
    "pipx": set(),
}

# uv run and uv sync options that take a value, so the word after one is not the command uv run
# runs: each one `uv run --help` and `uv sync --help` list with a <VALUE> (uv 0.13.6), and the
# hidden ones it reads a value for, probed with `uv run <option> x --help`. An option a later uv
# adds reads as the command, which reports a locked call or a fetch that is not there, never
# hides one.
UV_OPTIONS = GLOBAL_OPTIONS["uv"] | {
    "-C",
    "--config-setting",
    "--config-settings-package",
    "--default-index",
    "--env-file",
    "--exclude-newer",
    "--exclude-newer-package",
    "--extra",
    "--extra-index-url",
    "-f",
    "--find-links",
    "--fork-strategy",
    "--group",
    "-i",
    "--index",
    "--index-strategy",
    "--index-url",
    "--keyring-provider",
    "--link-mode",
    "--max-recursion-depth",
    "--no-binary-package",
    "--no-build-isolation-package",
    "--no-build-package",
    "--no-editable-package",
    "--no-extra",
    "--no-group",
    "--no-install-package",
    "--no-sources-package",
    "--only-group",
    "--only-install-package",
    "--output-format",
    "-p",
    "-P",
    "--package",
    "--prerelease",
    "--prerelease-package",
    "--python",
    "--python-platform",
    "--refresh-package",
    "--reinstall-package",
    "--resolution",
    "--script",
    "--upgrade-group",
    "--upgrade-package",
    "-w",
    "--with",
    "--with-editable",
    "--with-requirements",
}


def own_options(args: list[str], options: set[str]) -> list[str]:
    """Return, in order, the options a command reads before its first operand, each by name:
    --name for --name=value, and -x for each letter of a short cluster up to the one that takes
    an argument. options names the ones that take an argument."""
    names = []
    index = 0
    while index < len(args) and args[index] != "--":
        word = args[index]
        is_option, needs_next = sh.takes_argument(word, options)
        if not is_option:
            break
        if word.startswith("--"):
            names.append(word.split("=", 1)[0])
        else:
            for letter in word[1:]:
                names.append("-" + letter)
                if "-" + letter in options:
                    break
        index += 2 if needs_next else 1
    return names


def subcommand(name: str, args: list[str]) -> tuple[str, list[str]]:
    """Return a runner's subcommand and the words after it, past its global options."""
    options = GLOBAL_OPTIONS.get(name, set())
    index = 0
    while index < len(args):
        is_option, needs_next = sh.takes_argument(args[index], options)
        if not is_option:
            break
        index += 2 if needs_next else 1
    return (args[index], args[index + 1 :]) if index < len(args) else ("", [])


def leading_options(args: list[str]) -> set[str]:
    """Return the options before the first operand: npx and bunx pass the rest to the package."""
    options = set()
    for arg in args:
        if not arg.startswith("-"):
            break
        options.add(arg)
    return options


def fetches_floating(name: str, args: list[str]) -> bool:
    """Whether a command fetches a package from the registry at run time and runs it.

    Such a fetch floats with or without an exact version on the package (prettier@3.6.2): no
    lockfile holds its dependencies, so they resolve to whatever their ranges allow on the day,
    with no integrity hash to check them against. A tool comes from a lockfile instead.

    npx and bunx (bun x) fetch a package they do not find unless --no-install (npx: --no) comes
    before its name; npm exec reads its own options up to --. pnpm dlx, yarn dlx, pnpx, uvx,
    pipx run and uv tool run always fetch, as do create with a template and npm init with an
    initializer, and uv run --with (-w) among its own options fetches what it names.
    """
    if name == "npx":
        return not leading_options(args) & {"--no-install", "--no"}
    if name == "bunx":
        return "--no-install" not in leading_options(args)
    command, rest = subcommand(name, args)
    operand = any(not arg.startswith("-") for arg in rest)
    if name == "npm" and command in ("exec", "x"):
        own = set(rest[: rest.index("--")]) if "--" in rest else leading_options(rest)
        return not own & {"--no-install", "--no"}
    if name == "bun" and command == "x":
        return "--no-install" not in leading_options(rest)
    if (name in ("pnpm", "yarn") and command == "dlx") or (name == "pipx" and command == "run"):
        return True
    if (name in ("npm", "pnpm", "yarn", "bun") and command == "create") or (
        name == "npm" and command == "init"
    ):
        return operand
    if name == "uv":
        return (command == "tool" and rest[:1] == ["run"]) or (
            command == "run" and bool({"--with", "-w"} & set(own_options(rest, UV_OPTIONS)))
        )
    return name in ("pnpx", "uvx")


def find_commands(script: str, language: str, line_of, matches) -> list[tuple[int, str]]:
    """Return (line, command) for each command in a script, and in the scripts it runs (with
    -c, eval, trap, env -S, or a here-document fed to a shell), for which matches(name, args)
    holds, such as fetches_floating."""
    found = []
    tree = sh.parse(script, language)
    for cmd in sh.simple_commands(tree):
        words = [sh.shape(word) for word in cmd.get("Args") or []]
        calls, scripts = sh.command_names(words)
        line = line_of(cmd["Pos"]["Line"])
        text = " ".join(words).replace(sh.EXPANSION, "$...")
        found += [(line, text) for index, name in calls if matches(name, words[index + 1 :])]
        for inner, inner_language in scripts:
            found += find_commands(inner, inner_language, lambda _line, at=line: at, matches)
    for body, language_read, line in sh.heredoc_scripts(tree, script.encode("utf-8")):
        outer = line_of(line)
        found += find_commands(body, language_read, lambda _line, at=outer: at, matches)
    return found


# A key naming a version: node-version, NODE_VERSION, version. Not node-version-file, a file.
VERSION_KEY = re.compile(r"version$", re.IGNORECASE)
# An expression's literal fallback, such as `|| '1.24'`, `|| 'lts/*'` or `|| 24`.
VERSION_FALLBACK = re.compile(r"\|\|\s*(?:['\"][^'\"]|\d)")
# A scalar that is one expression and nothing else.
WHOLE_EXPRESSION = re.compile(r"\$\{\{(?:(?!\}\}).)*\}\}", re.DOTALL)
NULL_TAG = "tag:yaml.org,2002:null"

# The env context, not a script's process.env.
ENV_REFERENCE = re.compile(r"(?<![\w.])env\.([A-Z][A-Z0-9_]*)")
STEP_START = re.compile(r"^    - ", re.MULTILINE)


def pinned_value(text: str, comment_end: int) -> str:
    """Return the whole value on the line after a renovate comment, without its quotes.

    Renovate's match captures only a prefix of a value it cannot parse, so `1.2.3 - 2.0.0`
    would pass a check of that capture; the exact-version check reads the whole scalar.
    """
    start = text.find("\n", comment_end) + 1
    end = text.find("\n", start)
    line = text[start : end if end != -1 else len(text)]
    value = line.split(":", 1)[1].strip() if ":" in line else ""
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
        value = value[1:-1]
    return value


def mapping_value(node: yaml.Node | None, key: str) -> yaml.Node | None:
    """Return the value node under ``key`` in a mapping node, or None."""
    if isinstance(node, yaml.MappingNode):
        for key_node, value_node in node.value:
            if key_node.value == key:
                return value_node
    return None


def fixed_version(node: yaml.Node | None) -> str | None:
    """Return how a version value is fixed in the file: "literal", "fallback", or None.

    A literal is a release or a selector such as latest, stable or lts/*, which floats. A value
    that is one whole expression gives the caller's version or a tracked env entry's, unless it
    falls back to a literal. Text around an expression, as in `24.${{ inputs.minor }}`, fixes
    part of the version, so the value counts as a literal. An empty or null value names none.
    """
    if not isinstance(node, yaml.ScalarNode) or node.tag == NULL_TAG or not node.value.strip():
        return None
    value = node.value.strip()
    if not WHOLE_EXPRESSION.fullmatch(value):
        return "literal"
    return "fallback" if VERSION_FALLBACK.search(value) else None


def untracked_versions(text: str) -> list[str]:
    """Name each version an input default or a step's env: or with: fixes where Renovate cannot.

    Only a renovate comment on the line above a *_VERSION env entry lets Renovate move the
    version in it. A literal one anywhere else, or one an expression falls back to, as in
    `${{ inputs.go-version || '1.24' }}`, goes stale, as the .NET 7.0 and Go 1.24 defaults did.
    What a version input defaults to is the version a caller gets, so the input stays empty and
    the pin goes in a tracked env entry. The node tree keeps each key's line, reads a value
    whatever its quoting or a comment after it, and keeps a here-document inside its scalar.
    """
    lines = text.splitlines()
    found: list[str] = []
    root = yaml.compose(text)
    fallback = "falls back to a version no renovate comment tracks"

    inputs = mapping_value(root, "inputs")
    for key, spec in inputs.value if isinstance(inputs, yaml.MappingNode) else []:
        default = mapping_value(spec, "default")
        kind = fixed_version(default) if VERSION_KEY.search(key.value) else None
        if default is not None and kind is not None:
            number = default.start_mark.line + 1
            reason = f"defaults to {default.value}" if kind == "literal" else fallback
            found.append(f"{number}: input {key.value} {reason}")

    steps = mapping_value(mapping_value(root, "runs"), "steps")
    for step in steps.value if isinstance(steps, yaml.SequenceNode) else []:
        for section in ("env", "with"):
            entries = mapping_value(step, section)
            for key, value in entries.value if isinstance(entries, yaml.MappingNode) else []:
                kind = fixed_version(value) if VERSION_KEY.search(key.value) else None
                number = key.start_mark.line + 1
                if kind == "fallback":
                    found.append(f"{number}: {key.value} {fallback}")
                elif kind == "literal" and (
                    section == "with" or "# renovate:" not in lines[number - 2]
                ):
                    found.append(
                        f"{number}: {key.value} pins {value.value} with no renovate comment"
                    )
    return found


def check_action(action: Path, managers: list[re.Pattern[str]]) -> tuple[list[str], int]:
    """Return the violations in one action.yml and the number of Renovate comments in it."""
    text = action.read_text(encoding="utf-8")
    label = action.parent.name
    problems: list[str] = []

    problems += [
        f"{label}:{number}: floating tool reference: {line.strip()}"
        for number, line in enumerate(text.splitlines(), 1)
        if FLOATING_LINE.search(line)
    ]

    try:
        for script, language, line_of in sh.step_scripts(text):
            problems += [
                f"{label}:{number}: floating tool reference: {command}"
                for number, command in find_commands(script, language, line_of, fetches_floating)
            ]
        problems += [f"{label}:{entry}" for entry in untracked_versions(text)]
    except (yaml.YAMLError, sh.ParseError) as error:
        problems.append(f"{label}: cannot read its scripts: {error}")

    comments = list(re.finditer(r"^[ \t]*# renovate:.*$", text, re.MULTILINE))
    for comment in comments:
        start = comment.group(0).index("#") + comment.start()
        found = RENOVATE_PRESET.match(text, start) or next(
            (match for match in (manager.match(text, start) for manager in managers) if match),
            None,
        )
        if found is None:
            problems.append(f"{label}: outside the preset's shape: {comment.group(0).strip()}")
            continue
        value = pinned_value(text, comment.end())
        if found.groupdict().get("currentDigest"):
            value = value.split("@", 1)[0]
        major_minor = found.group("depName") in MAJOR_MINOR_DEPS and MAJOR_MINOR.match(value)
        if not (EXACT_VERSION.match(value) or major_minor):
            problems.append(f"{label}: not an exact version: {value}")

    # A misspelt env reference is empty at run time, and an empty version input means upstream's
    # default: the floating version again, with nothing failing to say so.
    for block in STEP_START.split(text)[1:]:
        problems += [
            f"{label}: env.{name} is not defined on the step that reads it"
            for name in ENV_REFERENCE.findall(block)
            if not re.search(rf"^\s+{name}\s*:", block, re.MULTILINE)
        ]

    return problems, len(comments)


def main() -> int:
    root = Path(sys.argv[1])
    problems: list[str] = []
    comments = 0
    for action in sorted([*root.glob("*/action.yml"), *root.glob(".github/actions/*/action.yml")]):
        # Renovate reads the repository's own regex managers as well as the preset, so a comment
        # one of them matches is tracked, when its managerFilePatterns name the action.yml.
        managers = renovate.match_strings(
            root / ".github" / "renovate.json", action.relative_to(root).as_posix()
        )
        action_problems, action_comments = check_action(action, managers)
        problems += action_problems
        comments += action_comments

    if comments == 0:
        problems.append("no renovate comments found")
    for problem in problems:
        print(problem)
    if problems:
        return 1
    print(f"checked {comments} renovate comments")
    return 0


if __name__ == "__main__":
    sys.exit(main())
