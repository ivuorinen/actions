r"""Name each path under the current directory that biome-lint refuses, and fail if there is one.

biome-lint runs this before Biome, and refuses the paths below.

A symlink that could lead out of the checkout. Biome follows symlinks: a link the repository
commits could hand it a file elsewhere on the runner, which check mode would quote in its
diagnostics and in the report it uploads, and fix mode would rewrite. A link is refused when its
target is absolute or holds a .. segment. Biome resolves a .. against the link's own path, the
names before it unresolved, where the kernel resolves each name first, so the two can disagree on
where such a link leads; a target that is relative and never climbs stays under the link's own
directory either way, as does every link it leads through.

A path whose name could start a workflow command where git prints it as it is: a name holding
##[ or a line break, or a name at the top of the checkout that starts with :: after any white
space, each read as UTF-8, as the runner reads the log. The runner reads a workflow command in a
line that starts with :: after any white space, or that holds ##[ anywhere. Git names a file as
it is in some of its messages, such as a warning that the file's line endings will change, and
fix mode's commit step runs git on the files Biome fixed.

A Biome configuration that could have Biome load a file outside the checkout: a biome.json,
biome.jsonc, .biome.json or .biome.jsonc at any depth, as Biome reads nested configurations too,
each found as Biome finds one, by opening the name, so on a volume that ignores case Biome.json is
one too, and any file a configuration's extends names, as Biome loads that file as a
configuration too.
Biome loads the files a configuration's extends, plugins and overrides' plugins name, and reads
the ignore files of the directory its vcs.root names, and its diagnostics quote a file it cannot
parse, so a runner file such as /proc/self/environ would reach the log. extends is let through as
"//", the root configuration, when that is its whole value, and otherwise as a list of ./ paths;
a plugins entry is let through as a ./ path; neither with a .. segment, since Biome resolves any
other name as a package too, whose package.json can point anywhere, and a "//" in a list as a
path from the root of the file system. vcs.root is let through when it is relative with no ..
segment. Each path is read as Windows reads one too, where a backslash is a separator and a drive
makes it absolute. The file a ./ extends entry names is checked in turn, from the directory Biome
resolves its entries from: its target's, when it is a link. A configuration is refused too when
it cannot be read, does not parse as JSON with each key once, holds a \u escape, which Biome
reads differently from Python for a surrogate, or has extends, plugins, overrides or vcs in a
shape Biome rejects, since what it loads cannot be checked; it is read as Biome reads it,
with comments and trailing commas unless its name ends in .json. Biome has no setting that
keeps what a configuration loads inside the project, so biome-lint checks it. A JavaScript plugin
is the repository's own code, and can read any file the runner can and put it in a diagnostic;
this check does not confine it.

A directory the walk cannot read: one it cannot list, or one it can list but not search, which
hides what each name in it is. Biome opens a configuration by its name in each directory it
visits, which needs only the right to search the directory, so one the walk could not list could
hold a configuration it never checked.

Each path refused is named in an ::error:: command, its name, and the value of any entry of its
own, JSON-quoted with % escaped, so they stay that command's data whatever they hold. Run with
python3 -I from the directory Biome reads, which this walks without following any link; it reads
no file whose real path lies outside that directory.
"""

from __future__ import annotations

import json
import os
from pathlib import Path, PurePath, PureWindowsPath
import re
import stat
import sys
from typing import TypeGuard

CONFIGURATION_NAMES = {"biome.json", "biome.jsonc", ".biome.json", ".biome.jsonc"}
# A string or comment that never ends runs to the end of the text, so no match is tried again from
# each later position, which would take time growing with the square of the text's length.
STRING = r'"(?:\\.|[^"\\])*(?:"|\\?\Z)'
# Each match is a JSON string, kept as it is, or what Biome takes in a .jsonc that JSON does not.
COMMENTS = re.compile(STRING + r"|//[^\n]*|/\*.*?(?:\*/|\Z)", re.DOTALL)
TRAILING_COMMAS = re.compile(STRING + r"|,(?=\s*[\]}])")
# A \u escape: a u after an odd run of backslashes, as an even run is escaped backslashes.
UNICODE_ESCAPE = re.compile(r"(?<!\\)(?:\\\\)*\\u")


def climbs(path: PurePath) -> bool:
    """True when PATH is absolute or holds a .. segment."""
    return bool(path.anchor) or ".." in path.parts


def could_start_command(name: str, *, at_top: bool) -> bool:
    """True when the file name NAME could start a workflow command where git prints it.

    The runner reads the log as UTF-8, so NAME's bytes are read that way too, whatever encoding
    the locale gives file names: in another, the bytes of a no-break space are no white space.
    AT_TOP says the name is at the top of the checkout, where git prints it at the start of a
    line when it prints a path alone.
    """
    text = os.fsencode(name).decode("utf-8", "replace")
    return (
        "##[" in text or "\n" in text or "\r" in text or (at_top and text.lstrip().startswith("::"))
    )


def quoted(value: object) -> str:
    """VALUE as an ::error:: command's data: JSON-quoted, its % escaped."""
    return json.dumps(value).replace("%", "%25")


class UncheckedError(Exception):
    """A configuration this check cannot read as Biome would, so what it loads goes unchecked."""


def each_key_once(pairs: list[tuple[str, object]]) -> dict[str, object]:
    """A JSON object as a dict; UncheckedError when it repeats a key.

    This check and Biome must read the same value, whichever of a repeated key's values a reader
    takes.
    """
    keys = [key for key, _ in pairs]
    if len(set(keys)) != len(keys):
        raise UncheckedError
    return dict(pairs)


def configuration(path: Path) -> object:
    r"""The configuration at PATH, read as Biome reads it.

    That is past a byte order mark, and with comments and trailing commas unless PATH's name ends
    in .json. ValueError when it does not parse, UncheckedError when it repeats a key or holds a
    \u escape: Biome drops the escape of a surrogate from a string, paired or not, where Python
    keeps a lone one and reads a pair as one character, so the two would read a different key or
    path, and a configuration has no need of one, as every character but a control character can
    be written as it is.
    """
    text = path.read_text(encoding="utf-8-sig")
    if path.suffix != ".json":
        text = COMMENTS.sub(lambda match: match[0] if match[0].startswith('"') else " ", text)
        text = TRAILING_COMMAS.sub(lambda match: match[0] if match[0].startswith('"') else "", text)
    if UNICODE_ESCAPE.search(text):
        raise UncheckedError
    return json.loads(text, object_pairs_hook=each_key_once)


def inside(path: str) -> bool:
    """True when PATH stays under the directory it is resolved from.

    That is a relative path with no .. segment, read as Windows reads one too, where a backslash
    is a separator and a drive makes it absolute.
    """
    return not climbs(PureWindowsPath(path))


def local(entry: object) -> TypeGuard[str]:
    """True when ENTRY is a ./ path that stays inside, which Biome takes for no package.

    UncheckedError when ENTRY is no string.
    """
    if not isinstance(entry, str):
        raise UncheckedError
    return entry.startswith("./") and inside(entry)


def listed(value: object) -> list[object]:
    """VALUE as a list, empty when it is absent; UncheckedError when it is no list."""
    if value is None:
        return []
    if not isinstance(value, list):
        raise UncheckedError
    return list(value)


def plugin_entries(config: dict[str, object]) -> list[tuple[str, object]]:
    """Each plugin path CONFIG names, a string or an object's path, with the key it is listed under.

    UncheckedError when plugins, overrides or an override has a shape Biome rejects.
    """
    plugins = [("plugins", plugin) for plugin in listed(config.get("plugins"))]
    for override in listed(config.get("overrides")):
        if not isinstance(override, dict):
            raise UncheckedError
        plugins += [("overrides.plugins", plugin) for plugin in listed(override.get("plugins"))]
    return [
        (key, plugin.get("path") if isinstance(plugin, dict) else plugin) for key, plugin in plugins
    ]


def outside_root(config: dict[str, object]) -> list[str]:
    """CONFIG's vcs.root as the entry refused, when it is absolute or climbs with .., else none.

    UncheckedError when vcs or its root has a shape Biome rejects.
    """
    vcs = config.get("vcs")
    if vcs is not None and not isinstance(vcs, dict):
        raise UncheckedError
    root = (vcs or {}).get("root")
    if root is not None and not isinstance(root, str):
        raise UncheckedError
    return [] if root is None or inside(root) else [f"vcs.root {quoted(root)}"]


def outside_entries(config: object) -> tuple[list[str], list[str]]:
    """The entries of CONFIG that could load a file outside the checkout, then its ./ extends.

    Each entry refused is the key it is listed under and its value, quoted. UncheckedError when
    CONFIG has a shape Biome rejects.
    """
    if not isinstance(config, dict):
        raise UncheckedError
    extends = config.get("extends")
    extended = [] if extends == "//" else listed(extends)
    entries = [("extends", entry) for entry in extended] + plugin_entries(config)
    found = [f"{key} {quoted(entry)}" for key, entry in entries if not local(entry)]
    return found + outside_root(config), [entry for entry in extended if local(entry)]


def within(top: str, path: Path) -> bool:
    """True when PATH, its links resolved, lies under the resolved directory TOP.

    On Windows a path on another drive is not under TOP, where os.path.commonpath would raise.
    """
    return Path(os.path.realpath(path)).is_relative_to(top)


def is_directory(path: Path) -> bool:
    """True when PATH, its links followed, is a directory; False when that cannot be told.

    On some Pythons, such as 3.12, Path.is_dir raises for a link into a directory that cannot be
    searched, which would end the run with the path printed outside the quoting.
    """
    try:
        return stat.S_ISDIR(path.stat().st_mode)
    except OSError:
        return False


def refused_configurations(top: Path, found: list[Path]) -> list[tuple[str, str | None]]:
    """Each configuration refused, with each entry refused, or None when it cannot be checked.

    FOUND holds the configurations under TOP by their names, as paths relative to TOP, each
    resolving its ./ entries from its own directory, as Biome resolves those of a configuration it
    finds. The file a ./ extends entry names is checked in turn, resolving its entries from its
    real directory, as Biome resolves those of an extended file that is a link from its target's.
    An extends entry naming a file whose real path lies outside TOP is refused, as the declaring
    configuration's entry, and that file is not read. A file inside TOP that an extends entry
    names and that cannot be checked is named by its own path, as a configuration found is.
    """
    real_top = os.path.realpath(top)
    pending = [(path, path.parent) for path in found]
    seen: set[tuple[str, Path]] = set()
    refused: list[tuple[str, str | None]] = []
    while pending:
        path, base = pending.pop()
        if (os.path.realpath(path), base) in seen:
            continue
        seen.add((os.path.realpath(path), base))
        try:
            entries, extended = outside_entries(configuration(path))
        except (OSError, ValueError, RecursionError, UncheckedError):
            refused.append((str(path), None))
            continue
        refused += [(str(path), entry) for entry in entries]
        for entry in extended:
            target = Path(os.path.normpath(base / entry))
            if within(real_top, target):
                real = Path(os.path.relpath(os.path.realpath(target), real_top))
                pending.append((target, real.parent))
            else:
                refused.append((str(path), f"extends {quoted(entry)}"))
    return sorted(dict.fromkeys(refused), key=lambda refusal: refusal[0])


def configurations_in(directory: Path, real_top: str) -> list[Path]:
    """The configurations Biome would open in DIRECTORY, those whose real paths lie under REAL_TOP.

    Biome opens each of these names in a directory, so the file system decides which file it gets:
    on a volume that ignores case, Biome.json is biome.json.
    """
    paths = (directory / name for name in sorted(CONFIGURATION_NAMES))
    return [
        path
        for path in paths
        if os.path.lexists(path) and not is_directory(path) and within(real_top, path)
    ]


def refused_paths(
    top: Path,
) -> tuple[list[str], list[str], list[tuple[str, str | None]], list[str]]:
    """The paths under TOP that biome-lint refuses, as paths relative to TOP.

    The first list holds the symlinks that could lead out of TOP, the second the paths whose names
    could start a workflow command, the third each configuration that biome-lint refuses with
    each of its entries refused, or with None when it cannot be checked, and the fourth each
    directory the walk could not read.
    """
    real_top = os.path.realpath(top)
    links = []
    names = []
    configurations = []
    unread: set[str] = set()
    walk = os.walk(top, onerror=lambda error: unread.add(str(Path(error.filename))))
    for directory, dirnames, filenames in walk:
        for name in dirnames + filenames:
            path = Path(directory) / name
            if could_start_command(name, at_top=Path(directory) == top):
                names.append(str(path))
            # In a directory that can be listed but not searched, lstat fails on every Python,
            # where Path.is_symlink fails on some and answers False on others.
            try:
                link = stat.S_ISLNK(path.lstat().st_mode) and climbs(PurePath(path.readlink()))
            except OSError:
                unread.add(str(Path(directory)))
                continue
            if link:
                links.append(str(path))
        configurations += configurations_in(Path(directory), real_top)
    refused = refused_configurations(top, configurations)
    return sorted(links), sorted(names), refused, sorted(unread)


def main() -> int:
    """Print an error for each path refused under the current directory; 1 if there was one."""
    links, names, configurations, unread = refused_paths(Path())
    errors = (
        [
            f"Biome could follow the symlink {quoted(path)} out of the checkout: "
            "its target is absolute or climbs with .."
            for path in links
        ]
        + [
            f"git could print the path {quoted(path)} as it is, "
            "where its name could start a workflow command"
            for path in names
        ]
        + [
            f"The Biome configuration {quoted(path)} cannot be checked: it cannot be read, does "
            "not parse as JSON with each key once, holds a \\u escape, or has extends, plugins, "
            "overrides or vcs in a shape Biome rejects"
            if entry is None
            else f"The Biome configuration {quoted(path)} could load a file outside the checkout: "
            f"{entry}"
            for path, entry in configurations
        ]
        + [
            f"biome-lint could not read the directory {quoted(path)} to check the paths in it"
            for path in unread
        ]
    )
    for error in errors:
        print(f"::error::{error}")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
