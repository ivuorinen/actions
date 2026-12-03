"""Name each path under the current directory that biome-lint refuses, and fail if there is one.

biome-lint runs this before Biome, and refuses two kinds of path.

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

Each path refused is named in an ::error:: command, its name JSON-quoted and its % escaped, so
the name stays that command's data whatever it holds. Run with python3 -I from the directory Biome
reads, which this walks without following any link.
"""

import json
import os
from pathlib import Path, PurePath
import sys


def climbs(link: Path) -> bool:
    """True when LINK's target is absolute or holds a .. segment."""
    target = PurePath(link.readlink())
    return bool(target.anchor) or ".." in target.parts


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


def refused_paths(top: Path) -> tuple[list[str], list[str]]:
    """The paths under TOP that biome-lint refuses, as paths relative to TOP.

    The first list holds the symlinks that could lead out of TOP, the second the paths whose names
    could start a workflow command.
    """
    links = []
    names = []
    for directory, dirnames, filenames in os.walk(top):
        for name in dirnames + filenames:
            path = Path(directory) / name
            if path.is_symlink() and climbs(path):
                links.append(str(path))
            if could_start_command(name, at_top=Path(directory) == top):
                names.append(str(path))
    return sorted(links), sorted(names)


def quoted(path: str) -> str:
    """PATH as an ::error:: command's data: JSON-quoted, its % escaped."""
    return json.dumps(path).replace("%", "%25")


def main() -> int:
    """Print an error for each path refused under the current directory; 1 if there was one."""
    links, names = refused_paths(Path())
    errors = [
        f"Biome could follow the symlink {quoted(path)} out of the checkout: "
        "its target is absolute or climbs with .."
        for path in links
    ] + [
        f"git could print the path {quoted(path)} as it is, "
        "where its name could start a workflow command"
        for path in names
    ]
    for error in errors:
        print(f"::error::{error}")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
