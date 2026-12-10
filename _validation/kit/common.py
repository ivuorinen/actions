"""Preamble helpers that checks in more than one kit module call.

The generator emits only the helpers a given action's checks reference, so a boolean-only
validator never carries the list splitter, etc. A helper that one module's checks alone call
lives in that module instead. The module contract a docstring names is the kit's, in
``__init__.py``, and each generated validator restates it in its own docstring.
"""

from __future__ import annotations

import re


def _trim(value: str) -> str:
    """Remove the whitespace a step's shell trim removes: ASCII whitespace, and nothing more.

    str.strip() alone also removes U+00A0 and other Unicode spaces, the C0 separators
    U+001C to U+001F and U+0085, so a check would pass a value whose ends the step keeps.
    """
    return value.strip(" \t\n\v\f\r")


def _has_control(value: str) -> bool:
    """Whether a value holds a C0 or C1 control character other than a tab.

    A line break counts, so a check that allows several lines tests each line on its own.
    """
    return re.search(r"[\x00-\x08\x0a-\x1f\x7f-\x9f]", value) is not None


def _skip(value: str) -> bool:
    """Empty values bypass format checks (see the module contract).

    Blank means ASCII whitespace only, what a step's `tr -d '[:space:]'` removes in the C
    locale, so a value of only other whitespace does not skip its check.
    """
    return _trim(value) == ""


# The blank rule under a public name, for code that imports the kit rather than a generated
# validator, such as the test harness's validation_core.py.
is_blank = _skip

# Why a non-empty value of only whitespace is refused (see the kit's contract in __init__.py).
# generate.py writes it into each validator's runner, and validation_core.py gives the same
# reason.
WHITESPACE_ONLY_REASON = "is only whitespace: leave the input out for its default"


def _variable(name: str) -> str:
    """Return the name of the INPUT_* env var that carries an input."""
    return "INPUT_" + name.upper().replace("-", "_")


# The variable name under a public name, for code that imports the kit rather than a generated
# validator, such as the empty-inputs scanner.
input_variable = _variable


def _split_items(value: str, separators: str = ",", *, globs: bool = False) -> list[str]:
    """Split a list input, allowing spaces or tabs around items but not newlines.

    With ``globs``, a separator inside braces, nested or not, belongs to the glob
    (``src/{a,-b{c,d}}.js``) and does not split. An unclosed brace groups nothing.
    """
    parts, depth, start = [], 0, 0
    for index, char in enumerate(value):
        if globs and char in "{}":
            depth = depth + 1 if char == "{" else max(depth - 1, 0)
        elif depth == 0 and char in separators:
            parts.append(value[start:index])
            start = index + 1
    if depth:
        return _split_items(value, separators)
    parts.append(value[start:])
    return [part.strip(" \t") for part in parts]


def _enum(value: str, *allowed: str) -> str | None:
    """Accept ``value`` iff it is exactly one of ``allowed`` (case-sensitive)."""
    if _skip(value) or value in allowed:
        return None
    return "must be one of: " + ", ".join(allowed)


def _strip_v(version: str) -> str:
    """Return version without one leading ``v`` or ``V``."""
    return version[1:] if version[:1] in ("v", "V") else version


def _is_semver(core: str) -> bool:
    """Return True if core is a semantic version: X.Y.Z[-pre][+build], or partial X.Y / X."""
    full = (
        r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"
        r"(?:-(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)"
        r"(?:\.(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*)?"
        r"(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?"
    )
    return bool(
        re.fullmatch(full, core)
        or re.fullmatch(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", core)
        or re.fullmatch(r"(0|[1-9][0-9]*)", core)
    )


def _enum_list(value: str, allowed: tuple[str, ...], *, fold: bool = False) -> list[str]:
    """Return the comma-split items of value not in allowed (optionally case-folded)."""
    items = _split_items(value)
    if fold:
        items = [item.lower() for item in items]
    return [item for item in items if item and item not in allowed]


def _empty_entry_error(items: list[str], noun: str) -> str | None:
    """Refuse a list with an empty entry, such as ``a,,b``, which its consumer would not skip."""
    if "" in items:
        return f"{noun} list must not contain empty entries"
    return None


def _shell_meta_error(value: str) -> str | None:
    """Reject shell metacharacters ; & | ` $ ( ) (returns an error message or None)."""
    if re.search(r"[;&|`$()]", value):
        return "must not contain shell metacharacters ; & | ` $ ( )"
    return None


def _comma_key_value_error(value: str, value_pattern: str) -> str | None:
    """Check a one-line list of comma-separated ``KEY=VALUE`` items.

    Mirrors the consumer, which splits on commas only and trims each item: a VALUE may hold
    spaces but no comma, and whitespace around items (``A=1, B=2``, a YAML block scalar's
    trailing newline) is ignored. A line break anywhere else is rejected. Bad items are named
    by position, so a build argument's value never reaches the log.
    """
    if _skip(value):
        return None
    if meta := _shell_meta_error(value):
        return meta
    if _has_control(_trim(value)):
        return "must be a single line without control characters"
    for position, item in enumerate(value.split(","), start=1):
        # Only what the action's shell trim removes, so the name checked is the name used.
        item = _trim(item)
        if item and not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=" + value_pattern, item):
            return f"item {position} is not a valid KEY=VALUE pair"
    return None


def _file_path_error(value: str, *, spaces: bool = False) -> str | None:
    """Return why ``value`` is not a relative path below the working directory, or None.

    A leading ``-`` is refused because a command would read it as an option, and buildx reads
    ``-`` alone as stdin; ``./-name`` names the same file.

    With ``spaces``, runs of spaces may separate path characters. A leading or trailing space
    stays invalid, so the absolute-path check always sees the path's real first character.
    """
    if value.startswith("-"):
        return "must not start with -"
    import urllib.parse

    decoded = urllib.parse.unquote(value)
    if decoded.startswith("/") or (len(decoded) > 1 and decoded[1] == ":"):
        return "absolute paths are not allowed"
    if ".." in decoded:
        return "path traversal (..) is not allowed"
    if value.startswith("~"):
        return "home directory expansion (~) is not allowed"
    chars = r"[a-zA-Z0-9._/\-@+~!#=:]+"
    if re.fullmatch(f"{chars}( +{chars})*" if spaces else chars, value):
        return None
    return "contains invalid path characters"
