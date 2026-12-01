"""Name each symlink under the current directory that could lead out of it, and fail if one does.

biome-lint runs this before Biome, which follows symlinks: a link the repository commits could
hand it a file elsewhere on the runner, which check mode would quote in its diagnostics and in
the report it uploads, and fix mode would rewrite. A link is refused when its target is absolute
or holds a .. segment. Biome resolves a .. against the link's own path, the names before it
unresolved, where the kernel resolves each name first, so the two can disagree on where such a
link leads; a target that is relative and never climbs stays under the link's own directory
either way, as does every link it leads through.

Each link refused is named in an ::error:: command, its name JSON-quoted and its % escaped, so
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


def outside_links(top: Path) -> list[str]:
    """The symlinks under TOP that could lead out of it, as paths relative to TOP."""
    found = []
    for directory, dirnames, filenames in os.walk(top):
        for name in dirnames + filenames:
            path = Path(directory) / name
            if path.is_symlink() and climbs(path):
                found.append(str(path))
    return sorted(found)


def main() -> int:
    """Print an error for each symlink that could leave the current directory; 1 if one did."""
    found = outside_links(Path())
    reason = "its target is absolute or climbs with .."
    for path in found:
        name = json.dumps(path).replace("%", "%25")
        print(f"::error::Biome could follow the symlink {name} out of the checkout: {reason}")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
