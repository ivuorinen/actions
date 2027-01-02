"""Check every SHA-256 pinned for a release asset: python3 check_digests.py ROOT [--published].

Renovate moves a digest only when a manager in .github/renovate.json reads it and its release's tag
is a version to Renovate, and the comment or file name beside it has to name the release its file
pins the version of. All of it is checked in the files alone.

With --published it also asks GitHub, through gh, whether an asset of that release has the digest:
the asset the line names, in a tools.sha256, and any of them where the line names none.
Renovate keeps the old digest beside the new version when it cannot find that digest in the old
release, as after an asset there was replaced, and it copies a digest out of a release's checksums
file without hashing the asset. GitHub hashes each asset as it is uploaded, so neither gets past it.

An image digest follows its image's tag. ShellSpec's digest is of an archive GitHub generates, which
is no release's asset. terraform-lint-fix pins its tools in mise.lock, which this does not read.
"""

from __future__ import annotations

import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
from typing import NamedTuple

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "shared"))
from renovate_managers import managers_of, patterns_of, takes_for_version

DIGEST = re.compile(r"(?<![0-9a-f])(?<!@sha256:)[0-9a-f]{64}(?![0-9a-f])", re.IGNORECASE)
VERSION = re.compile(
    r"# renovate: datasource=github-releases depName=(\S+)(?: versioning=(\S+))?.*\n"
    r"\s*\w+_VERSION\s*:?[:=]\s*[\"']?([^\"'\s]+)"
)
FILES = (
    "*/action.y*ml",
    ".github/actions/*/action.y*ml",
    ".github/workflows/*.y*ml",
    "Makefile",
    "*/tools.sha256",
)


class Pin(NamedTuple):
    """A digest Renovate reads: the release it is of, and the release its file pins.

    ASSET is the release asset a tools.sha256 names, or empty where the pin's line names none.
    """

    where: str
    digest: str
    asset: str
    repo: str
    tag: str
    pinned: set[str]


def release_number(tag: str) -> str:
    """Return the version in a release's tag, as v1.2.3 or bun-v1.2.3 has it."""
    return re.sub(r"^(?:[a-z]+-)?v?", "", tag)


def asset_name(line: str, tag: str) -> str:
    """Return the release asset a tools.sha256 line names.

    The names there carry the version. Bun's zips do not, so theirs have it added after "bun-".
    """
    return line.split("  ", 1)[1].replace(tag, tag.partition("-v")[0])


def managed_digests(config: Path, name: str, text: str) -> dict[int, tuple[str, str, str]]:
    """Return the repository, versioning and tag of each digest a manager reads, by position."""
    found: dict[int, tuple[str, str, str]] = {}
    for manager in managers_of(config, name):
        for pattern in patterns_of(manager):
            if "currentDigest" not in pattern.groupindex:
                continue
            for match in pattern.finditer(text):
                groups = match.groupdict()
                tag = groups.get("currentValue") or manager["currentValueTemplate"].replace(
                    "{{{version}}}", groups["version"]
                )
                repo = groups.get("depName") or manager["depNameTemplate"]
                versioning = groups.get("versioning") or ""
                if takes_for_version(manager.get("versioningTemplate", versioning), tag):
                    found[match.start("currentDigest")] = (repo, versioning, tag)
    return found


def read_pins(root: Path) -> tuple[list[Pin], list[str]]:
    """Return the digests Renovate reads in ROOT's files, and a problem for each it does not."""
    pins: list[Pin] = []
    problems: list[str] = []
    for path in sorted(p for pattern in FILES for p in root.glob(pattern)):
        name = path.relative_to(root).as_posix()
        text = path.read_text(encoding="utf-8")
        source = next(path.parent.glob("action.y*ml")) if path.name == "tools.sha256" else path
        versions: dict[tuple[str, str], set[str]] = {}
        for repo, versioning, version in VERSION.findall(source.read_text(encoding="utf-8")):
            versions.setdefault((repo, versioning), set()).add(release_number(version))
        managed = managed_digests(root / ".github" / "renovate.json", name, text)
        for found in DIGEST.finditer(text):
            line = text[text.rfind("\n", 0, found.start()) + 1 :].split("\n", 1)[0].strip()
            if line.startswith("SHELLSPEC_SHA256:"):
                continue
            if found.start() not in managed:
                problems.append(f"{name}: Renovate does not read: {line}")
                continue
            repo, versioning, tag = managed[found.start()]
            pinned = versions.get((repo, versioning), set())
            asset = asset_name(line, tag) if path.name == "tools.sha256" else ""
            pins.append(Pin(f"{name}: {line}", found.group(0), asset, repo, tag, pinned))
        if path.name == "tools.sha256":
            listed = [line for line in text.splitlines() if line and not line.startswith("#")]
            problems += [f"{name}: no SHA-256: {x}" for x in listed if not DIGEST.search(x)]
    return pins, problems


def published_digests(gh: str, repo: str, tag: str) -> dict[str, str]:
    """Return the SHA-256 GitHub records for each asset of a release, by its name."""
    answer = subprocess.run(
        [gh, "api", f"repos/{repo}/releases/tags/{tag}"],
        check=True,
        stdout=subprocess.PIPE,
    )
    assets = json.loads(answer.stdout)["assets"]
    return {a["name"]: str(a.get("digest")).removeprefix("sha256:") for a in assets}


def main() -> int:
    """Print each problem, then the number of digests read; fail when there is a problem."""
    pins, problems = read_pins(Path(sys.argv[1]))
    for pin in pins:
        if release_number(pin.tag) not in pin.pinned:
            pinned = ", ".join(sorted(pin.pinned)) or "not pinned"
            problems.append(f"of {pin.repo} {pin.tag}, but the version is {pinned}: {pin.where}")
    if "--published" in sys.argv[2:]:
        gh = shutil.which("gh")
        if gh is None:
            sys.exit("gh is required to read the releases")
        releases = sorted({(pin.repo, pin.tag) for pin in pins})
        published = {release: published_digests(gh, *release) for release in releases}
        for pin in pins:
            assets = published[pin.repo, pin.tag]
            release = f"{pin.repo} {pin.tag}"
            if pin.asset and assets.get(pin.asset) != pin.digest:
                problems.append(f"not the digest of {pin.asset} in {release}: {pin.where}")
            elif pin.digest not in assets.values():
                problems.append(f"no asset of {release} has this digest: {pin.where}")
    print("\n".join([*problems, f"digests: {len(pins)}"]))
    return 1 if problems or not pins else 0


if __name__ == "__main__":
    sys.exit(main())
