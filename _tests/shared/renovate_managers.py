"""The match strings of the repository's own Renovate regex managers, for one file.

Renovate runs a custom regex manager only on a file one of its managerFilePatterns names, so a
check of whether Renovate reads a pin asks for the managers of the pin's file, never for every
manager. The repository writes each pattern as a regular expression between slashes; a glob,
which Renovate also accepts, is not read here, so one fails the check instead of matching
nothing. Python names a group ?P<x> where JavaScript writes ?<x>.
"""

from __future__ import annotations

import json
import re
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from pathlib import Path


def managers_of(config: Path, path: str, index: int | None = None) -> list[dict[str, Any]]:
    """Return the managers in CONFIG that read PATH.

    PATH is relative to the repository root, as Renovate matches it. INDEX limits the answer
    to the manager at that position in customManagers. A repository without CONFIG has none.
    """
    if not config.is_file():
        return []
    managers = json.loads(config.read_text(encoding="utf-8")).get("customManagers", [])
    if index is not None:
        managers = [managers[index]]
    found: list[dict[str, Any]] = []
    for manager in managers:
        files = manager.get("managerFilePatterns", [])
        if not files or not all(len(p) > 2 and p[0] == "/" and p[-1] == "/" for p in files):
            msg = f"{config}: managerFilePatterns must be /regex/ patterns, not {files}"
            raise ValueError(msg)
        if any(re.search(p[1:-1], path) for p in files):
            found.append(manager)
    return found


def compiled(regex: str) -> re.Pattern[str]:
    """Return a regular expression of Renovate's, compiled."""
    return re.compile(regex.replace("(?<", "(?P<"))


def patterns_of(manager: dict[str, Any]) -> list[re.Pattern[str]]:
    """Return a manager's compiled matchStrings."""
    return [compiled(s) for s in manager.get("matchStrings", [])]


def takes_for_version(versioning: str, value: str) -> bool:
    """Say whether Renovate takes VALUE for one version, under a regex VERSIONING or its default.

    The default, semver-coerced, takes a value that starts with v or a digit. Renovate takes any
    other, such as bun-v1.2.3, for a range, and offers no update for it.
    """
    kind, _, regex = versioning.partition(":")
    return bool(compiled(regex if kind == "regex" else r"^v?\d").search(value))


def match_strings(config: Path, path: str, index: int | None = None) -> list[re.Pattern[str]]:
    """Return the compiled matchStrings of the managers in CONFIG that read PATH."""
    return [p for manager in managers_of(config, path, index) for p in patterns_of(manager)]
