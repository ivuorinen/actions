"""Declarative GitHub label sync — a Docker-free reimplementation of action-label-syncer.

Reads a YAML (or JSON) manifest of desired labels and reconciles one or more
repositories to match it, using the GitHub CLI (``gh``) for every API call.

Design notes
------------
*   **No Docker, no PyYAML.** GitHub-hosted runners ship ``yq`` and ``gh`` but not
    PyYAML in the system ``python3``; we shell out to ``yq -o=json`` (a real YAML
    parser) and parse the JSON with the standard library. JSON manifests are read
    directly when ``yq`` is unavailable.
*   **Batch by diff.** Label operations are inherently per-label (there is no bulk
    label endpoint), so the only way to "batch" is to issue the fewest requests
    possible: list each repo's labels once (``gh label list -L 9999``), then
    create/edit/delete *only* what actually differs. Unchanged labels cost zero
    requests.

Inputs (read from ``INPUT_*`` env vars, set by action.yml)::

    INPUT_LABELS        manifest path (default .github/labels.yml); a missing
                        manifest is a warning + successful no-op, not an error
    INPUT_REPOSITORY    newline-separated owner/repo list (default: current repo)
    INPUT_PRUNE         true/false — delete labels not in the manifest (default true)

``GH_TOKEN`` (set by action.yml from the ``token`` input) authenticates ``gh``.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from typing import NoReturn
from urllib.parse import quote

from validate import check_repository_list  # the generated validator beside this file

# The programs this script runs, by name: each is found on PATH.
GH = "gh"
YQ = "yq"
DEFAULT_MANIFEST = ".github/labels.yml"
DEFAULT_COLOR = "ededed"  # GitHub's own default label color
LIST_LIMIT = "9999"  # fetch every label in one paginated call (avoid silent truncation)
# _HEX6 validates manifest *content* (label colors), which has no canonical home in kit.
# See .claude/rules/code-quality.md.
_HEX6 = re.compile(r"[0-9a-f]{6}")
# C0/C1 control characters plus the Unicode line/paragraph separators.
_CONTROL = re.compile(r"[\x00-\x1f\x7f-\x9f\N{LINE SEPARATOR}\N{PARAGRAPH SEPARATOR}]")
# What cannot be passed to gh as UTF-8 text: a NUL, and half of a surrogate pair.
_NOT_ARGUMENT = re.compile(r"[\x00\ud800-\udfff]")
# GitHub finds no label at labels/. or labels/.., even with the dots encoded, so no request can
# edit or delete a label with one of these names.
_NO_PATH = {".", ".."}


def _clean(text: str) -> str:
    """Keep a manifest/repo-derived value on one log line, holding no workflow command.

    The runner parses stdout and stderr for ``::command::`` lines, so a newline or
    escape character inside a label name could otherwise start a workflow command.
    On a line it does not read as a ``::`` command it also reads the older
    ``##[command]`` form wherever it starts, so that loses its bracket too.
    """
    return _CONTROL.sub("?", text).replace("##[", "##?")


def fail(message: str) -> NoReturn:
    """Emit a GitHub Actions error annotation and exit non-zero."""
    sys.stderr.write(f"::error::sync-labels: {_clean(message)}\n")
    sys.exit(1)


def _bool(value: str, *, default: bool) -> bool:
    """Parse a ``true``/``false`` string, falling back to ``default`` when empty."""
    value = (value or "").strip().lower()
    if value == "":
        return default
    return value == "true"


def _stdout(result: subprocess.CompletedProcess[str], command: str) -> str:
    """Return a finished command's stdout; fail loudly on non-zero exit."""
    if result.returncode != 0:
        detail = (result.stderr or result.stdout or "").strip()
        fail(f"command failed ({command}): {detail}")
    return result.stdout


def _gh(*args: str) -> str:
    """Run ``gh`` with ``args``, returning stdout."""
    try:
        result = subprocess.run([GH, *args], capture_output=True, text=True, check=False)
    except FileNotFoundError:
        fail(f"required command not found: {GH}")
    return _stdout(result, f"{GH} {args[0]}")


def _label_request(method: str, repo: str, name: str, *fields: str) -> None:
    """Send a request for one existing label, its name percent-encoded in the path.

    ``gh label edit`` and ``delete`` encode it only since gh 2.97.0. An older gh sends the
    request for ``bug#2`` to the label ``bug``, and one for ``../../../owner/repo`` to that
    repository (GHSA-4fjg-2h4q-fwg3), and anyone who can create a label picks its name.
    """
    path = f"repos/{repo}/labels/{quote(name, safe='')}"
    _gh("api", "--silent", "-X", method, path, *fields)


def _yq_json(path: str) -> str:
    """Return the YAML or JSON file at ``path`` as JSON, converted by ``yq``."""
    try:
        result = subprocess.run(
            [YQ, "-o=json", "-I=0", ".", "--", path], capture_output=True, text=True, check=False
        )
    except FileNotFoundError:
        fail(f"required command not found: {YQ}")
    return _stdout(result, "yq -o=json")


def load_manifest(path: str) -> list[dict]:
    """Load the manifest as a list of dicts. YAML via ``yq``, JSON via stdlib."""
    if not Path(path).is_file():
        # main() already skips a missing manifest with a warning; this guards the
        # TOCTOU window and direct callers with a clear error instead of yq noise.
        fail(f'manifest not found: "{path}"')
    if shutil.which(YQ):
        raw = _yq_json(path)
    elif path.endswith(".json"):
        raw = Path(path).read_text(encoding="utf-8")
    else:
        fail("yq is required to parse YAML manifests (install yq or use a .json manifest)")
    try:
        data = json.loads(raw)
    except json.JSONDecodeError as exc:
        fail(f"could not parse manifest as JSON: {exc}")
    if not isinstance(data, list):
        fail("manifest must be a list of label entries")
    return data


def _label_name(entry: dict, where: str) -> str:
    """Return a manifest entry's label name; fail unless ``gh`` can take it as a label."""
    if not isinstance(entry, dict):
        fail(f"{where}: each label must be a mapping with a 'name'")
    name = entry.get("name")
    if not isinstance(name, str) or name.strip() == "":
        fail(f"{where}: 'name' is required and must be a non-empty string")
    if name.startswith("-"):
        # gh parses a leading-dash positional as a flag, so the label would never
        # be created — reject it up front rather than silently miscounting.
        fail(f"{where}: label name '{name}' must not start with '-'")
    if name in _NO_PATH:
        fail(f"{where}: label name must not be '{name}', which no request can edit or delete")
    if _NOT_ARGUMENT.search(name):
        fail(f"{where}: 'name' must not hold a NUL or half of a surrogate pair")
    return name


def _label_color(entry: dict, where: str) -> str:
    """Return a manifest entry's color as six lowercase hex digits."""
    color = str(entry.get("color", DEFAULT_COLOR)).lstrip("#").lower()
    if color.isdigit():
        # YAML coerces all-digit colors (e.g. 000000) to ints, dropping leading
        # zeros; restore the 6-digit hex form before validating. This is best-effort:
        # a too-short numeric color (e.g. 010) is also zero-padded to 000010 rather
        # than rejected, because the original width is unrecoverable from the int.
        # Quote colors in the manifest (color: "000000") to pass them verbatim.
        color = color.zfill(6)
    if not _HEX6.fullmatch(color):
        fail(f"{where}: color must be a 6-digit hex value, got '{color}'")
    return color


def _label_description(entry: dict, where: str) -> str:
    """Return a manifest entry's description, empty when it has none."""
    description = entry.get("description", "")
    if description is None:
        return ""  # YAML "description:" with no value parses to None
    if not isinstance(description, str):
        # Reject falsy non-strings (0, False, []) instead of silently coercing
        # them to "" — that would mask a malformed manifest and could clear a
        # label's existing description.
        fail(f"{where}: description must be a string")
    if _NOT_ARGUMENT.search(description):
        fail(f"{where}: description must not hold a NUL or half of a surrogate pair")
    return description


def normalize(entries: list[dict]) -> list[dict]:
    """Validate and normalize manifest entries into {name, color, description}."""
    labels: list[dict] = []
    seen: set[str] = set()
    for number, entry in enumerate(entries, start=1):
        name = _label_name(entry, f"entry #{number}")
        if name.lower() in seen:
            fail(f"entry #{number}: duplicate label name '{name}'")
        seen.add(name.lower())
        where = f"entry #{number} ('{name}')"
        labels.append(
            {
                "name": name,
                "color": _label_color(entry, where),
                "description": _label_description(entry, where),
            }
        )
    if not labels:
        fail("manifest contains no labels — refusing to run (would prune every label)")
    return labels


def list_labels(repo: str) -> list[dict]:
    """Return the repository's current labels via the GitHub CLI."""
    fields = "name,color,description"
    out = _gh("label", "list", "-R", repo, "--json", fields, "-L", LIST_LIMIT)
    return json.loads(out) if out.strip() else []


def _sync_label(repo: str, label: dict, existing: dict | None) -> str:
    """Create or edit one label where it differs; return the count it belongs to."""
    name, color, description = label["name"], label["color"], label["description"]
    if existing is None:
        # "--" terminates flag parsing so a label name is never misread as an
        # option (e.g. a leading-dash name); the name is the trailing positional.
        style = ("--color", color, "--description", description)
        _gh("label", "create", "-R", repo, *style, "--", name)
        print(f"  + created '{_clean(name)}' in {repo}")
        return "created"
    current = {
        "name": existing["name"],
        "color": (existing.get("color") or "").lstrip("#").lower(),
        "description": existing.get("description") or "",
    }
    if current == label:
        return "unchanged"
    # new_name handles case-only renames (GitHub treats names case-insensitively). gh api's -f
    # takes a value as it is; -F would read one that starts with @ as a file.
    fields = ("-f", f"new_name={name}", "-f", f"color={color}", "-f", f"description={description}")
    _label_request("PATCH", repo, existing["name"], *fields)
    print(f"  ~ updated '{_clean(name)}' in {repo}")
    return "updated"


def sync_repo(repo: str, desired: list[dict], *, prune: bool) -> dict[str, int]:
    """Reconcile a single repository to ``desired``; return per-action counts."""
    current = list_labels(repo)
    by_key = {label["name"].lower(): label for label in current}
    desired_keys = {label["name"].lower() for label in desired}
    counts = {"created": 0, "updated": 0, "deleted": 0, "unchanged": 0}

    for label in desired:
        counts[_sync_label(repo, label, by_key.get(label["name"].lower()))] += 1

    if prune:
        for name in (label["name"] for label in current):
            if name in _NO_PATH:
                # A warning, not an error, so that it does not keep other labels from syncing.
                print(f"::warning::sync-labels: kept '{name}' in {repo}: no request can delete it")
            elif name.lower() not in desired_keys:
                _label_request("DELETE", repo, name)
                counts["deleted"] += 1
                print(f"  - deleted '{_clean(name)}' from {repo}")

    return counts


def resolve_repos() -> list[str]:
    """Return the target repositories: the repository input, else the current repo."""
    raw = os.environ.get("INPUT_REPOSITORY", "").strip()
    if not raw:
        current = os.environ.get("GITHUB_REPOSITORY", "").strip()
        if not current:
            fail("could not determine the current repository (GITHUB_REPOSITORY unset)")
        return [current]
    seen: set[str] = set()
    repos: list[str] = []
    for line in raw.splitlines():
        repo = line.strip()
        if not repo or repo in seen:
            continue  # skip blanks and duplicate targets (avoid double-syncing)
        if check_repository_list(repo) is not None:
            fail(f"invalid repository '{repo}' — expected 'owner/repo'")
        seen.add(repo)
        repos.append(repo)
    return repos


def write_outputs(totals: dict[str, int], repo_count: int) -> None:
    """Append the action's outputs to GITHUB_OUTPUT (no-op outside Actions)."""
    output = os.environ.get("GITHUB_OUTPUT")
    if not output:
        return
    with Path(output).open("a", encoding="utf-8") as handle:
        handle.write(f"created={totals['created']}\n")
        handle.write(f"updated={totals['updated']}\n")
        handle.write(f"deleted={totals['deleted']}\n")
        handle.write(f"unchanged={totals['unchanged']}\n")
        handle.write(f"repositories={repo_count}\n")


def main() -> int:
    """Entry point: load the manifest and reconcile every target repository."""
    manifest = os.environ.get("INPUT_LABELS", "").strip() or DEFAULT_MANIFEST
    totals = {"created": 0, "updated": 0, "deleted": 0, "unchanged": 0}
    if not Path(manifest).is_file():
        # A repo without a manifest has nothing to sync — warn and succeed so the
        # action can run unconditionally across repos that opt in by adding one.
        print(f'::warning::sync-labels: manifest not found: "{_clean(manifest)}" — nothing to sync')
        write_outputs(totals, 0)
        return 0
    prune = _bool(os.environ.get("INPUT_PRUNE", ""), default=True)
    desired = normalize(load_manifest(manifest))
    repos = resolve_repos()

    for repo in repos:
        print(f"Syncing {len(desired)} labels to {repo} (prune={'true' if prune else 'false'})")
        for key, value in sync_repo(repo, desired, prune=prune).items():
            totals[key] += value

    summary = (
        f"{totals['created']} created, {totals['updated']} updated, "
        f"{totals['deleted']} deleted, {totals['unchanged']} unchanged "
        f"across {len(repos)} repo(s)"
    )
    print(f"::notice::sync-labels: {summary}")

    write_outputs(totals, len(repos))
    return 0


if __name__ == "__main__":
    sys.exit(main())
