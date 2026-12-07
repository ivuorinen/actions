"""GENERATED — DO NOT EDIT. Input validation for the csharp-publish action.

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


def check_dotnet_project(value: str) -> str | None:
    """``dotnet`` project or solution path — a relative file path that may hold spaces.

    The csharp actions pass it to dotnet as one quoted argument, so a space never splits it.
    """
    if _skip(value):
        return None
    return _file_path_error(value, spaces=True)


def check_dotnet_version(value: str) -> str | None:
    """.NET version: 8, 8.0, 8.0.100, or 8.0.x feature band, with optional -preview suffix."""
    if _skip(value):
        return None
    if re.fullmatch(r"[0-9]+(\.[0-9]+)?(\.([0-9]+|x))?(-[0-9A-Za-z.-]+)?", value):
        return None
    return "must be a .NET version (e.g. 8.0, 8.0.100, 8.0.x)"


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


def check_namespace_with_lookahead(value: str) -> str | None:
    """Lowercase, dash-separated namespace (e.g. ``my-org``), at most 255 characters."""
    if _skip(value):
        return None
    if len(value) > 255:
        return "must be at most 255 characters"
    if re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", value):
        return None
    return "must be lowercase alphanumeric segments separated by single dashes (e.g. my-org)"


def check_numeric_range_1_10(value: str) -> str | None:
    """Integer in [1, 10] (retry counts); blank is refused, see the module contract."""
    if _skip(value):
        return "must be an integer between 1 and 10"
    return _int_in_range(value, 1, 10)


def is_detected_dotnet_version(value: str) -> bool:
    """The dotted forms, plus the bare majors setup-dotnet documents: 8 and 8.x."""
    pattern = r"[0-9]+(\.[0-9A-Za-z]+)*([-+][0-9A-Za-z.+-]+)?"
    return re.fullmatch(pattern, value) is not None


ACTION = "csharp-publish"

CHECKS = {
    "dotnet-version": check_dotnet_version,
    "max-retries": check_numeric_range_1_10,
    "namespace": check_namespace_with_lookahead,
    "project": check_dotnet_project,
    "token": check_github_token,
}


REQUIRED = {"namespace"}


MASKED_INPUTS: list[str] = ["token"]


def _variable(name: str) -> str:
    """Return the name of the INPUT_* env var that carries an input."""
    return "INPUT_" + name.upper().replace("-", "_")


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
    if sys.argv[1:2] == ["--detected-version"]:
        sys.exit(0 if len(sys.argv) > 2 and is_detected_dotnet_version(sys.argv[2]) else 1)
    main()
