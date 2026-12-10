"""Checks for Docker images, tags, build sources and buildx settings."""

from __future__ import annotations

import os
import re

from .common import (
    _comma_key_value_error,
    _enum,
    _enum_list,
    _file_path_error,
    _has_control,
    _is_semver,
    _shell_meta_error,
    _skip,
    _strip_v,
    _trim,
    _variable,
)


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


def check_docker_architectures(value: str) -> str | None:
    """Comma-separated Docker build platforms (e.g. ``linux/amd64,linux/arm64``)."""
    if _skip(value):
        return None
    allowed = _docker_platforms()
    bad = _enum_list(value, allowed)
    if bad:
        return "unsupported platform(s): " + ", ".join(bad) + "; allowed: " + ", ".join(allowed)
    return None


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


def check_docker_image_name(value: str) -> str | None:
    """Docker image reference: lowercase name with optional registry/namespace path."""
    if _skip(value):
        return None
    if re.fullmatch(
        r"[a-z0-9]+((\.|_|__|-+)[a-z0-9]+)*(/[a-z0-9]+((\.|_|__|-+)[a-z0-9]+)*)*", value
    ):
        return None
    return "must be a lowercase Docker image name (e.g. myapp, registry.example.com/ns/app)"


def check_docker_tag(value: str) -> str | None:
    """Docker tag, per the Distribution reference grammar (e.g. ``v1.0.0``, ``latest``).

    A letter, digit or ``_``, then up to 127 of those, ``.`` or ``-``. So no registry or path
    part, and no SemVer ``+build`` metadata.
    """
    if _skip(value) or _is_docker_tag(value):
        return None
    return "must be a valid Docker tag (e.g. v1.0.0, latest, sha-1234567)"


def check_docker_tag_list(value: str) -> str | None:
    """Comma-separated Docker tags (e.g. ``latest,v1.0.0``), with no spaces around the commas.

    Each entry becomes the tag of an ``image:tag`` reference, so it follows the tag rule of the
    Distribution reference grammar: a letter, digit or ``_``, then up to 127 of those, ``.`` or
    ``-``.
    """
    if _skip(value):
        return None
    for tag in value.split(","):
        if not _is_docker_tag(tag):
            return f"invalid Docker tag: {tag!r} (letters, digits, _ . -, at most 128 characters)"
    return None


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


def check_cache_mode(value: str) -> str | None:
    """Docker buildx cache mode."""
    return _enum(value, "max", "min", "inline")


def check_network_mode(value: str) -> str | None:
    """Docker build network mode."""
    return _enum(value, "host", "none", "default")


def check_sbom_format(value: str) -> str | None:
    """SBOM format: BuildKit attestations are SPDX JSON only, so no other value can be honored."""
    return _enum(value, "spdx-json")


def check_registry_enum(value: str) -> str | None:
    """Container registry selector."""
    return _enum(value, "dockerhub", "github", "both")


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


def check_namespace_with_lookahead(value: str) -> str | None:
    """Lowercase, dash-separated namespace (e.g. ``my-org``), at most 255 characters."""
    if _skip(value):
        return None
    if len(value) > 255:
        return "must be at most 255 characters"
    if re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", value):
        return None
    return "must be lowercase alphanumeric segments separated by single dashes (e.g. my-org)"


def check_docker_local_path(value: str) -> str | None:
    """Docker ``context`` / ``dockerfile`` — a path in the workspace, never a remote source."""
    if _skip(value):
        return None
    return _docker_local_path_error(value)


def check_docker_build_contexts(value: str) -> str | None:
    """``name=source`` build contexts — paths stay in the workspace, references pass through."""
    return _docker_named_sources_error(value, contexts=True)


def check_docker_secrets(value: str) -> str | None:
    """``id=path`` build secrets — each path is a file in the workspace."""
    return _docker_named_sources_error(value, contexts=False)
