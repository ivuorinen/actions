"""GENERATED — DO NOT EDIT. Input validation for the codeql-analysis action.

Produced by _validation/generate.py from the _validation/kit package + _validation/spec.py.
Run `make update-validators` to regenerate. Pure stdlib, no third-party deps — the action
runs it with `python3 validate.py`.

Each check returns None when the value is acceptable or a short reason otherwise. Empty
values pass (inputs are optional unless listed in REQUIRED), except where a check says it
refuses them. The runner has already expanded every expression in INPUT_*, so all other values
are checked as literal data. Inputs named in MASKED_INPUTS are masked in the job's logs before
any check runs.
"""

from __future__ import annotations

import os
import re
import sys


def _trim(value: str) -> str:
    """Remove the whitespace a step's shell trim removes: ASCII whitespace, and nothing more.

    str.strip() alone also removes U+00A0 and other Unicode spaces, the C0 separators
    U+001C to U+001F and U+0085, so a check would pass a value whose ends the step keeps.
    """
    return value.strip(" \t\n\v\f\r")


def _skip(value: str) -> bool:
    """Empty values bypass format checks (see the module contract).

    Blank means ASCII whitespace only, what a step's `tr -d '[:space:]'` removes in the C
    locale, so a value of only other whitespace does not skip its check.
    """
    return _trim(value) == ""


def _variable(name: str) -> str:
    """Return the name of the INPUT_* env var that carries an input."""
    return "INPUT_" + name.upper().replace("-", "_")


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


def _codeql_list_items(value: str) -> list[str]:
    """Return the items of a CodeQL ``queries`` or ``packs`` value.

    codeql-action reads a ``+`` at the start of the trimmed value as running the items with
    those of the config file, and splits the rest on commas. Only spaces and tabs may come
    before the ``+``, as around any item, so a line break stays refused.
    """
    stripped = value.lstrip(" \t")
    return _split_items(stripped[1:] if stripped.startswith("+") else value)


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


def _int_in_range(value: str, low: int, high: int) -> str | None:
    """Accept ``value`` iff it is plain digits within ``[low, high]``.

    ``int()`` alone is too lenient: it takes ``1_0`` and non-ASCII digits, on which a shell
    integer test errors, and inside a ``while`` condition that error just ends the loop.
    """
    if _skip(value):
        return None
    if re.fullmatch(r"[0-9]{1,18}", value) and low <= int(value) <= high:
        return None
    return f"must be an integer between {low} and {high}"


def check_boolean(value: str) -> str | None:
    """Boolean flag — exactly ``true`` or ``false``.

    Shell steps test ``[ "$FLAG" = "true" ]``, which is case-sensitive, while ``if:`` expressions
    are not, so ``True`` or a blank would have the two halves of an action disagree. A blank is
    refused for the reason in the module contract.
    """
    if value in ("true", "false"):
        return None
    return 'must be "true" or "false" (lowercase)'


def check_branch_name(value: str) -> str | None:
    """Git branch/ref name — conservative subset that rejects ref-injection characters."""
    if _skip(value):
        return None
    if any(token in value for token in ("..", "~", "^", ":")):
        return "must not contain .. ~ ^ or :"
    if value.startswith((".", "-", "/")) or value.endswith((".", "/")):
        return "must not start with . - / or end with . /"
    if re.fullmatch(r"[a-zA-Z0-9/_.\-]+", value):
        return None
    return "may only contain letters, digits, and / _ . -"


def check_category_format(value: str) -> str | None:
    """SARIF analysis category — letters, digits and ``_./:-`` only."""
    if _skip(value):
        return None
    if re.fullmatch(r"[A-Za-z0-9_./:-]+", value):
        return None
    return "must contain only letters, digits, and _./:- characters"


def check_codeql_build_mode(value: str) -> str | None:
    """CodeQL build mode."""
    return _enum(value, "none", "manual", "autobuild")


def check_codeql_config(value: str) -> str | None:
    """Inline CodeQL YAML config — rejects unsafe YAML deserialization tags."""
    if _skip(value):
        return None
    for tag in ("!!python/", "!!ruby/", "!!perl/", "!!js/"):
        if tag in value:
            return f"must not contain unsafe YAML tag {tag}"
    return None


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


def check_file_path(value: str) -> str | None:
    """Relative file path — rejects a leading ``-``, absolute paths, ``..`` and ``~`` expansion."""
    if _skip(value):
        return None
    return _file_path_error(value)


def check_github_token(value: str) -> str | None:
    """GitHub/registry token in a known token format.

    Accepts every GitHub token shape (classic, OAuth, user-to-server, installation,
    refresh, enterprise, and fine-grained PATs). Installation tokens cover both the
    legacy 40-char ``ghs_`` form and the stateless ``ghs_<app-id>_<JWT>`` form rolled
    out 2026-04-27: the JWT is base64url (so it may contain ``-`` and ``_``) joined by
    ``.`` and has no fixed length, so that pattern allows ``-`` and sets no upper bound
    (GitHub warns against relying on token length).
    """
    if _skip(value):
        return None
    patterns = (
        r"ghp_[A-Za-z0-9]{36}",  # classic personal access token
        r"gho_[A-Za-z0-9]{36}",  # OAuth token
        r"ghu_[A-Za-z0-9]{36}",  # user-to-server token
        r"ghs_[A-Za-z0-9._-]{36,}",  # installation token (stateful ghs_+36 or stateless JWT)
        r"ghr_[A-Za-z0-9]{36}",  # refresh token
        r"ghe_[A-Za-z0-9]{36}",  # enterprise token
        r"github_pat_[A-Za-z0-9_]{50,255}",  # fine-grained PAT
    )
    if any(re.fullmatch(pattern, value) for pattern in patterns):
        return None
    return "must be a GitHub token (ghp_/gho_/ghu_/ghs_/ghr_/ghe_/github_pat_)"


def check_numeric_range_1_128(value: str) -> str | None:
    """Integer in [1, 128] (e.g. CodeQL threads)."""
    return _int_in_range(value, 1, 128)


def check_numeric_range_256_32768(value: str) -> str | None:
    """Integer in [256, 32768] (e.g. CodeQL RAM in MB)."""
    return _int_in_range(value, 256, 32768)


def check_output_path(value: str) -> str | None:
    """Output directory below the workspace — no absolute path, ``..``, ``~`` or the workspace.

    ``github/codeql-action/analyze`` deletes this directory before writing to it, so a value
    that leaves the workspace, or names the workspace itself, deletes that instead.
    """
    if _skip(value):
        return None
    import urllib.parse

    decoded = urllib.parse.unquote(value)
    if decoded.startswith("/") or (len(decoded) > 1 and decoded[1] == ":"):
        return "absolute paths are not allowed"
    if ".." in decoded:
        return "path traversal (..) is not allowed"
    if value.startswith("~"):
        return "home directory expansion (~) is not allowed"
    if not re.fullmatch(r"[a-zA-Z0-9._/\-@+]+", value):
        return "contains invalid path characters"
    if not value.strip("./"):
        return "must name a directory below the workspace, not the workspace itself"
    return None


ACTION = "codeql-analysis"

CHECKS = {
    "build-mode": check_codeql_build_mode,
    "category": check_category_format,
    "checkout-ref": check_branch_name,
    "config": check_codeql_config,
    "config-file": check_file_path,
    "language": check_codeql_language,
    "output": check_output_path,
    "packs": check_codeql_packs,
    "queries": check_codeql_queries,
    "ram": check_numeric_range_256_32768,
    "skip-queries": check_boolean,
    "source-root": check_file_path,
    "threads": check_numeric_range_1_128,
    "token": check_github_token,
    "upload-results": check_boolean,
    "working-directory": check_file_path,
}


REQUIRED = {"language"}


MASKED_INPUTS: list[str] = ["token"]


def _input(name: str) -> str:
    """Return an input's raw value from its INPUT_* env var."""
    return os.environ.get(_variable(name), "")


def _mask_secrets() -> None:
    """Register every line of each secret input with the runner's log masker."""
    # The runner decodes %25 in command data, so a literal % has to be encoded to register the
    # real value.
    for input_name in MASKED_INPUTS:
        for line in _input(input_name).splitlines():
            if line.strip():
                sys.stdout.write("::add-mask::" + line.strip().replace("%", "%25") + "\n")


def _input_error(input_name: str) -> str | None:
    """Return why an input's value is refused, or None when it passes."""
    value = _input(input_name)
    if input_name in REQUIRED and _skip(value):
        return "required input is missing"
    # The runner applies a default only when the caller leaves the input out, and `||` in an
    # expression takes any non-empty string as set, so `${{ inputs.x || default }}` and
    # with: would pass a value of only whitespace on as it is. Empty means unset.
    if value and _skip(value):
        return "is only whitespace: leave the input out for its default"
    # action.yml forwards every input, so only a standalone run leaves a variable unset.
    if _variable(input_name) not in os.environ:
        return None
    return CHECKS[input_name](value)


def main() -> None:
    """Mask secret inputs, then validate every declared input; fail with all reasons."""
    # Masks come first so nothing printed below can reveal a secret.
    _mask_secrets()
    errors = [
        f"{input_name}: {reason}"
        for input_name in CHECKS
        if (reason := _input_error(input_name)) is not None
    ]
    if errors:
        for error in errors:
            # Encode as workflow-command data: a rejected value must not start a new command.
            data = error.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
            sys.stdout.write(f"::error::{ACTION}: {data}\n")
        sys.exit(1)


if __name__ == "__main__":
    main()
