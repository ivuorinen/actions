"""GENERATED — DO NOT EDIT. Input validation for the docker-build action.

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


def _is_docker_tag(tag: str) -> bool:
    """Return True if ``tag`` follows the tag rule of the Distribution reference grammar.

    A letter, digit or ``_``, then up to 127 of those, ``.`` or ``-``.
    """
    return re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}", tag) is not None


def _is_docker_remote_source(value: str) -> bool:
    """Return True for a value buildx fetches instead of reading from the runner.

    Matches buildx ``urlutil.IsRemoteURL`` exactly, because a match skips the path checks: an
    http(s), git or ssh URL, scp-style ``user@host:path``, or a bare ``github.com/...``.
    """
    remote = r"(https?|git|ssh)://|github\.com/|[A-Za-z0-9_-]+@[A-Za-z0-9.-]+:"
    return re.match(remote, value) is not None


def _docker_local_path_error(value: str, *, spaces: bool = False) -> str | None:
    """Return why buildx would not read ``value`` as a path inside the workspace, or None.

    ``://`` and ``@host:`` cover more than buildx fetches today, any scheme and any user part.
    """
    if "://" in value or re.search(r"@[^/]*:", value) or _is_docker_remote_source(value):
        return "remote sources are not allowed, use a path relative to the workspace"
    return _file_path_error(value, spaces=spaces)


def _docker_context_runner_path(source: str) -> str | None:
    """Return the path buildx reads from the runner for a ``--build-context`` value, or None.

    Only a local directory and the path in ``oci-layout://<path>[:tag][@digest]`` are read
    from the runner. buildx hands remote sources, ``docker-image://`` and ``target:`` to the
    builder, so those hold no runner path. _named_build_paths reads each build context's path
    with this.
    """
    if source.startswith("oci-layout://"):
        # The tag and digest in the ASCII grammar of the reference package buildx parses them
        # with: Python's \w would also take letters Go's does not.
        tag = r"(:[A-Za-z0-9_][A-Za-z0-9_.-]*)?"
        digest = r"(@[A-Za-z][A-Za-z0-9]*(?:[-_+.][A-Za-z][A-Za-z0-9]*)*:[0-9a-fA-F]{32,})?"
        return re.sub(tag + digest + "$", "", source[len("oci-layout://") :])
    if source.startswith(("docker-image://", "target:")) or _is_docker_remote_source(source):
        return None
    return source


def _docker_context_source_error(source: str) -> str | None:
    """Return why ``source`` is not acceptable as a ``--build-context`` value, or None."""
    path = _docker_context_runner_path(source)
    if path is None:
        # An image reference, build target or URL never holds whitespace.
        return "must not contain whitespace" if re.search(r"\s", source) else None
    # buildx cuts an oci-layout path at its last @ and its last : on rules of its own, looser
    # than the grammar the strip above removes, and older buildx at an earlier @. With neither
    # left in the path, buildx reads the directory checked here.
    if source.startswith("oci-layout://") and re.search("[:@]", path):
        return "an oci-layout path must not contain : or @ before its tag and digest"
    return _docker_local_path_error(path, spaces=True)


def _docker_entry_error(entry: str, *, contexts: bool) -> str | None:
    """Return why one ``name=source`` entry is invalid, or None.

    Names are image references for build contexts (``alpine:3.20``) and free-form ids for
    secrets. The action always passes a secret's source as ``src=``, which buildx reads as
    a file even for a value such as ``env=NAME``, so every secret source is a path.
    """
    name, separator, source = entry.partition("=")
    if not separator or not source:
        return f"invalid entry (expected NAME=SOURCE): {entry}"
    if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.+/:@-]*", name):
        return f"invalid name: {name}"
    if contexts:
        error = _docker_context_source_error(source)
    else:
        error = _file_path_error(source, spaces=True)
    return f"{name}: {error}" if error else None


def _docker_named_sources_error(value: str, *, contexts: bool) -> str | None:
    """Return why a one-line, comma-separated ``name=source`` list is invalid, or None.

    Mirrors the action, which splits on commas only and trims each entry: whitespace around
    the value (a YAML block scalar's trailing newline) and around entries is ignored, and a
    line break anywhere else is rejected.
    """
    if _skip(value):
        return None
    if meta := _shell_meta_error(value):
        return meta
    if _has_control(_trim(value)):
        return "must be a single line without control characters"
    # Only what the action's shell trim removes, so the entry checked is the entry used.
    for entry in (_trim(part) for part in value.split(",")):
        if entry and (error := _docker_entry_error(entry, contexts=contexts)):
            return error
    return None


def _docker_platforms() -> tuple[str, ...]:
    """The build platforms that architectures and platform-build-args accept.

    A function rather than a constant: the generator copies functions, not constants, into
    each validate.py.
    """
    return (
        "linux/amd64",
        "linux/arm64",
        "linux/arm/v7",
        "linux/arm/v6",
        "linux/386",
        "linux/ppc64le",
        "linux/s390x",
    )


def _cache_backends() -> dict[str, tuple[str, ...]]:
    """Return the keys each buildx cache backend accepts, by backend name.

    The keys are the ones each backend documents at https://docs.docker.com/build/cache/backends/
    and in the BuildKit README.
    """
    common = ("mode", "ignore-error")
    compression = ("compression", "compression-level", "force-compression")
    image = ("oci-mediatypes", "image-manifest")
    storage = ("prefix", "blobs_prefix", "manifests_prefix", "name", "secret_access_key")
    return {
        "registry": (*common, *compression, *image, "ref", "registry.insecure"),
        "local": (*common, *compression, *image, "src", "dest", "digest", "tag", "reset"),
        "gha": (
            *common,
            *compression,
            "url",
            "url_v2",
            "token",
            "scope",
            "timeout",
            "repository",
            "ghtoken",
            "version",
        ),
        "inline": common,
        "s3": (
            *common,
            *compression,
            *storage,
            "region",
            "bucket",
            "endpoint_url",
            "use_path_style",
            "access_key_id",
            "session_token",
            "touch_refresh",
            "upload_parallelism",
            "disable_accept_encoding",
            "retry_mode",
            "retry_max_attempts",
        ),
        "azblob": (*common, *compression, *storage, "account_url", "account_name", "container"),
    }


def _cache_local_paths(spec: str) -> list[str]:
    """Return the runner paths a ``type=local`` cache spec reads or writes: its src and dest.

    Every other backend reads and writes no runner path. _build_paths_error calls this after
    validate.py accepted the spec, and takes each path only where it resolves inside the
    workspace or RUNNER_TEMP.
    """
    fields = _trim(spec).split(",")
    if fields[0] != "type=local":
        return []
    pairs = (field.partition("=") for field in fields[1:])
    return [path for key, _, path in pairs if key in ("src", "dest")]


def _local_cache_path_error(path: str) -> str | None:
    """Return why a local cache ``src`` or ``dest`` is refused, or None.

    A relative path is checked as a path in the workspace, and an absolute one the same way
    below ``/``. Which absolute paths are taken depends on where the runner keeps the workspace
    and RUNNER_TEMP, so only _build_paths_error, on the runner, can decide that.
    """
    return _file_path_error("./" + path.lstrip("/") if path.startswith("/") else path, spaces=True)


def _resolves_inside(path: str, roots: list[str]) -> bool:
    """Return whether ``path``, its symlinks followed, lies inside one of ``roots``.

    Each root is a real path, as ``os.path.realpath`` gives it.
    """
    real = os.path.realpath(path)
    return any(os.path.commonpath([root, real]) == root for root in roots)


def _buildx_directory_error(label: str, path: str) -> str | None:
    """Return why buildx may not read the directory at ``path``, named by ``label``, or None.

    Buildx opens fixed names, such as ``index.json``, inside an OCI layout and a local cache,
    and follows a symlink there; neither ever needs one. A path that does not exist yet, such
    as a new cache-export dest, holds nothing. A directory that cannot be listed, or searched
    to tell what each name in it is, could hide a symlink buildx opens by name: ``lstat``
    fails there, where ``os.path.islink`` answers False. ``os.walk`` lists a symlinked
    directory without entering it.
    """
    from pathlib import Path
    import stat

    try:
        directory = stat.S_ISDIR(Path(path).stat().st_mode)
    except OSError:
        directory = False
    if os.path.lexists(path) and not directory:
        return f"{label} is not a directory"

    def unlistable(error: OSError) -> None:
        # Only the path itself may be missing.
        if error.filename != path or not isinstance(error, FileNotFoundError):
            raise error

    try:
        for top, dirs, files in os.walk(path, onerror=unlistable):
            if any(stat.S_ISLNK((Path(top) / name).lstat().st_mode) for name in dirs + files):
                return f"{label} holds a symlink"
    except OSError:
        return f"{label} could not be read to check it for symlinks"
    return None


def _named_build_paths() -> tuple[list[tuple[str, str | None]], list[tuple[str, str]]]:
    """Return the runner paths the context, Dockerfile, secrets and build contexts name.

    Each path comes with the label an error names it by; a remote build context holds no runner
    path, so its path is None. The second list holds the OCI layouts among the build contexts,
    which _build_paths_error checks as it checks a local cache.
    """
    paths: list[tuple[str, str | None]] = [
        ("Context", os.environ[_variable("context")]),
        ("Dockerfile", os.environ[_variable("dockerfile")]),
    ]
    layouts: list[tuple[str, str]] = []
    for entry in os.environ[_variable("secrets")].split(","):
        name, _, path = _trim(entry).partition("=")
        paths.append((f"Secret {name}", path))
    for entry in os.environ[_variable("build-contexts")].split(","):
        name, _, value = _trim(entry).partition("=")
        path = _docker_context_runner_path(value)
        paths.append((f"Build context {name}", path))
        if path is not None and value.startswith("oci-layout://"):
            layouts.append((f"Build context {name}", path))
    return paths, layouts


def _build_paths_error() -> str | None:
    """Return why a build may not read a path its inputs name, or None.

    The Check Build Paths steps of docker-build and docker-publish call this through their
    generated validate.py after checkout, as validate.py runs before it: buildx reads through a
    symlink that leaves the workspace, which the text of a path cannot show. Each input is read
    from its INPUT_* variable, which the step sets in its env, empty for an input the action does
    not have: a variable the step left unset could come from the job's environment.

    Every path _named_build_paths gives must resolve inside the workspace, the working
    directory. A local cache may also resolve inside RUNNER_TEMP, the job's scratch directory,
    which keeps it out of the build context; a workflow cannot set RUNNER_TEMP, the runner
    keeps it. Each local cache and OCI layout must then pass _buildx_directory_error.
    """
    workspace = os.path.realpath(".")
    paths, layouts = _named_build_paths()
    for label, path in paths:
        if path and not _resolves_inside(path, [workspace]):
            return f"{label} resolves outside the workspace"
    roots = [workspace]
    if os.environ.get("RUNNER_TEMP"):
        roots.append(os.path.realpath(os.environ["RUNNER_TEMP"]))
    for name in ("cache-from", "cache-import", "cache-export"):
        label = f"The local cache path in {name}"
        for path in _cache_local_paths(os.environ[_variable(name)]):
            if not _resolves_inside(path, roots):
                return f"{label} resolves outside the workspace and RUNNER_TEMP"
            layouts.append((label, path))
    for label, path in layouts:
        if error := _buildx_directory_error(label, path):
            return error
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


def check_cache_config(value: str) -> str | None:
    """One buildx cache spec: ``type=<backend>[,key=value...]`` (e.g. ``type=gha,mode=max``).

    The spec reaches buildx as one argument, which parses it as one CSV record, so a value
    holds no comma or quote, and only a local ``src`` or ``dest`` path may hold spaces. Such a
    path holds no ``..``, and may be absolute.
    """
    if _skip(value):
        return None
    match = re.fullmatch(
        r"type=([a-z0-9-]+)((?:,[a-z0-9._-]+=[A-Za-z0-9._~:;/@+=%#?&\[\] -]+)*)", _trim(value)
    )
    if not match:
        return "must be one spec, type=<backend>[,key=value...], on one line"
    backends = _cache_backends()
    backend = match.group(1)
    if backend not in backends:
        return "cache backend must be one of: " + ", ".join(backends)
    for field in match.group(2).split(",")[1:]:
        key, field_value = field.split("=", 1)
        if key not in backends[backend]:
            return f"type={backend} does not accept the key {key}"
        if " " in field_value and key not in ("src", "dest"):
            return f"the value of {key} must not contain spaces"
    for path in _cache_local_paths(value):
        if error := _local_cache_path_error(path):
            return f"local cache path: {error}"
    return None


def check_cache_mode(value: str) -> str | None:
    """Docker buildx cache mode."""
    return _enum(value, "max", "min", "inline")


def check_comma_key_value_list(value: str) -> str | None:
    """One line of comma-separated ``KEY=VALUE`` items; a VALUE may be empty or hold spaces."""
    return _comma_key_value_error(value, ".*")


def check_docker_architectures(value: str) -> str | None:
    """Comma-separated Docker build platforms (e.g. ``linux/amd64,linux/arm64``)."""
    if _skip(value):
        return None
    allowed = _docker_platforms()
    bad = _enum_list(value, allowed)
    if bad:
        return "unsupported platform(s): " + ", ".join(bad) + "; allowed: " + ", ".join(allowed)
    return None


def check_docker_build_contexts(value: str) -> str | None:
    """``name=source`` build contexts — paths stay in the workspace, references pass through."""
    return _docker_named_sources_error(value, contexts=True)


def check_docker_image_name(value: str) -> str | None:
    """Docker image reference: lowercase name with optional registry/namespace path."""
    if _skip(value):
        return None
    if re.fullmatch(
        r"[a-z0-9]+((\.|_|__|-+)[a-z0-9]+)*(/[a-z0-9]+((\.|_|__|-+)[a-z0-9]+)*)*", value
    ):
        return None
    return "must be a lowercase Docker image name (e.g. myapp, registry.example.com/ns/app)"


def check_docker_image_version(value: str) -> str | None:
    """Image tag in SemVer form or ``latest``, optionally pinned ``@sha256:<64 hex>``.

    The tag goes into an ``image:tag`` reference, so it also follows the Docker tag rule, which
    has no room for SemVer ``+build`` metadata.
    """
    if _skip(value):
        return None
    tag, at, digest = value.partition("@")
    if at and not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
        return "digest must be sha256: followed by 64 lowercase hex characters"
    if _is_docker_tag(tag) and (tag.lower() == "latest" or _is_semver(_strip_v(tag))):
        return None
    return (
        "must be a semantic version without +build metadata, with an optional @sha256 digest"
        " (e.g. v1.2.3@sha256:abc...)"
    )


def check_docker_local_path(value: str) -> str | None:
    """Docker ``context`` / ``dockerfile`` — a path in the workspace, never a remote source."""
    if _skip(value):
        return None
    return _docker_local_path_error(value)


def check_docker_platform_build_args(value: str) -> str | None:
    """A JSON object from a build platform to that platform's own build arguments.

    Each value is a string of comma-separated ``KEY=VALUE`` items in build-args' format, which
    the action splits the same way (e.g. ``{"linux/arm64": "ARCH=arm64,LIB=aarch64"}``). A
    platform named twice is refused, as the action would read only one of its values. A bad
    key or item is named by its position, so neither it nor a build argument's value reaches
    the log.
    """
    if _skip(value):
        return None
    import json

    # The pairs as written, so an object is told from an array and a repeated key is seen.
    def _pairs(pairs: list[tuple[str, object]]) -> tuple[str, list[tuple[str, object]]]:
        return ("object", pairs)

    try:
        parsed = json.loads(value, object_pairs_hook=_pairs)
    except ValueError:
        return "must be a JSON object"
    if not (isinstance(parsed, tuple) and parsed[0] == "object"):
        return "must be a JSON object"
    allowed = _docker_platforms()
    seen: set[str] = set()
    for position, (platform, items) in enumerate(parsed[1], start=1):
        if platform not in allowed:
            return f"key {position} is not a supported platform; allowed: " + ", ".join(allowed)
        if platform in seen:
            return f"key {position} names {platform} again"
        seen.add(platform)
        if not isinstance(items, str):
            return f"the value for {platform} must be a string of KEY=VALUE items"
        if error := _comma_key_value_error(items, ".*"):
            return f"the value for {platform}: {error}"
    return None


def check_docker_secrets(value: str) -> str | None:
    """``id=path`` build secrets — each path is a file in the workspace."""
    return _docker_named_sources_error(value, contexts=False)


def check_docker_tag(value: str) -> str | None:
    """Docker tag, per the Distribution reference grammar (e.g. ``v1.0.0``, ``latest``).

    A letter, digit or ``_``, then up to 127 of those, ``.`` or ``-``. So no registry or path
    part, and no SemVer ``+build`` metadata.
    """
    if _skip(value) or _is_docker_tag(value):
        return None
    return "must be a valid Docker tag (e.g. v1.0.0, latest, sha-1234567)"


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


def check_network_mode(value: str) -> str | None:
    """Docker build network mode."""
    return _enum(value, "host", "none", "default")


def check_numeric_range_1_10(value: str) -> str | None:
    """Integer in [1, 10] (retry counts); blank is refused, see the module contract."""
    if _skip(value):
        return "must be an integer between 1 and 10"
    return _int_in_range(value, 1, 10)


def check_sbom_format(value: str) -> str | None:
    """SBOM format: BuildKit attestations are SPDX JSON only, so no other value can be honored."""
    return _enum(value, "spdx-json")


def check_semantic_version(value: str) -> str | None:
    """SemVer with optional v prefix: X.Y.Z[-pre][+build], partial X.Y / X, or latest."""
    if _skip(value) or value.lower() == "latest":
        return None
    if _is_semver(_strip_v(value)):
        return None
    return 'must be a semantic version (e.g. 1.2.3, 1.2.3-rc.1, 1.2, 1, or "latest")'


ACTION = "docker-build"

CHECKS = {
    "architectures": check_docker_architectures,
    "auto-detect-platforms": check_boolean,
    "build-args": check_comma_key_value_list,
    "build-contexts": check_docker_build_contexts,
    "buildkit-version": check_docker_image_version,
    "buildx-version": check_semantic_version,
    "cache-export": check_cache_config,
    "cache-from": check_cache_config,
    "cache-import": check_cache_config,
    "cache-mode": check_cache_mode,
    "context": check_docker_local_path,
    "dockerfile": check_docker_local_path,
    "dry-run": check_boolean,
    "image-name": check_docker_image_name,
    "max-retries": check_numeric_range_1_10,
    "network": check_network_mode,
    "platform-build-args": check_docker_platform_build_args,
    "push": check_boolean,
    "sbom-format": check_sbom_format,
    "scan-image": check_boolean,
    "secrets": check_docker_secrets,
    "sign-image": check_boolean,
    "tag": check_docker_tag,
    "token": check_github_token,
    "verbose": check_boolean,
}


REQUIRED = {"tag"}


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
