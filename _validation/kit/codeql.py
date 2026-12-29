"""Checks for CodeQL analysis settings."""

from __future__ import annotations

import re

from .common import _empty_entry_error, _enum, _enum_list, _file_path_error, _skip, _split_items


def check_codeql_language(value: str) -> str | None:
    """Comma-separated CodeQL language(s)."""
    if _skip(value):
        return None
    allowed = (
        "actions",
        "c",
        "cpp",
        "csharp",
        "go",
        "java",
        "javascript",
        "kotlin",
        "python",
        "ruby",
        "swift",
        "typescript",
    )
    bad = _enum_list(value, allowed, fold=True)
    if bad:
        return "unsupported language(s): " + ", ".join(bad)
    return None


def check_codeql_build_mode(value: str) -> str | None:
    """CodeQL build mode."""
    return _enum(value, "none", "manual", "autobuild")


def _codeql_list_items(value: str) -> list[str]:
    """Return the items of a CodeQL ``queries`` or ``packs`` value.

    codeql-action reads a ``+`` at the start of the trimmed value as running the items with
    those of the config file, and splits the rest on commas. Only spaces and tabs may come
    before the ``+``, as around any item, so a line break stays refused.
    """
    stripped = value.lstrip(" \t")
    return _split_items(stripped[1:] if stripped.startswith("+") else value)


def check_codeql_queries(value: str) -> str | None:
    """Comma-separated CodeQL query suites, local paths or ``owner/repo/path@ref`` references.

    A leading ``+`` adds them to the config file's queries; an item never starts with one. An
    item is a relative path below the workspace, without ``..``. Only its text is checked:
    CodeQL follows a symlink in it.
    """
    if _skip(value):
        return None
    suites = {"security-extended", "security-and-quality", "code-scanning", "default"}
    items = _codeql_list_items(value)
    if error := _empty_entry_error(items, "query"):
        return error
    for item in items:
        if item in suites:
            continue
        if not re.fullmatch(r"[A-Za-z0-9._/@-][A-Za-z0-9._/@+-]*", item):
            return f"invalid query reference: {item}"
        if error := _file_path_error(item):
            return f"invalid query path, {error}: {item}"
    return None


def _codeql_pack_error(item: str) -> str | None:
    """Return why ``check_codeql_packs`` refuses one pack reference, or None."""
    part = "[a-z0-9](?:[a-z0-9-]*[a-z0-9])?"
    match = re.fullmatch(f"{part}/{part}" + r"(?:@[~^]?[a-zA-Z0-9._+-]+)?(?::(.+))?", item)
    if not match:
        return f"invalid pack reference: {item}"
    path = match.group(1)
    if not path:
        return None
    if error := _file_path_error(path):
        return f"invalid pack path, {error}: {item}"
    segments = path.removesuffix("/").split("/")
    if "" in segments or ("." in segments and path not in (".", "./")):
        return f"invalid pack path, a . segment or doubled / codeql-action refuses: {item}"
    return None


def check_codeql_packs(value: str) -> str | None:
    """Comma-separated CodeQL packs: ``scope/name``, an optional ``@`` version and ``:`` path.

    The scope and name follow codeql-action's pattern: lowercase letters, digits and inner
    dashes. The version may start with ``~`` or ``^``. The path, inside the pack, is relative
    and holds no ``..``; codeql-action refuses an absolute one, but not a leading ``..``. As
    codeql-action requires, the path is the one Node's ``path.normalize`` gives back: no doubled
    ``/``, and no ``.`` segment unless the path is ``.`` or ``./``. A leading ``+`` adds the
    packs to the config file's packs.
    """
    if _skip(value):
        return None
    items = _codeql_list_items(value)
    if error := _empty_entry_error(items, "pack"):
        return error
    for item in items:
        if error := _codeql_pack_error(item):
            return error
    return None


def check_codeql_config(value: str) -> str | None:
    """Inline CodeQL YAML config — rejects unsafe YAML deserialization tags."""
    if _skip(value):
        return None
    for tag in ("!!python/", "!!ruby/", "!!perl/", "!!js/"):
        if tag in value:
            return f"must not contain unsafe YAML tag {tag}"
    return None


def check_category_format(value: str) -> str | None:
    """SARIF analysis category — letters, digits and ``_./:-`` only."""
    if _skip(value):
        return None
    if re.fullmatch(r"[A-Za-z0-9_./:-]+", value):
        return None
    return "must contain only letters, digits, and _./:- characters"
