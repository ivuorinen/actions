#!/usr/bin/env python3
"""Update the SHA-256 digests the repository pins with each release binary's version.

Renovate moves a tool's version, the entry its ``# renovate:`` comment tracks, but not the
digests pinned with it, so the tests fail on its pull request until they match. Run this from
the repository root on that pull request's branch; what it writes belongs on that branch:

    python3 _tools/update-tool-digests.py [--verify] [TOOL ...]
    python3 _tools/update-tool-digests.py --list [TOOL ...]

For each tool in the TOOLS of _tools/digest_pins.py, or each one named, it reads the version from
the repository and takes the digest of each archive the repository pins from that release's
checksums file, or from the SHA-256 GitHub records for each release asset when the release
publishes no checksums file; a checksums file that gives one name two digests fails. A digest
that differs from its pin is written only once the archive downloaded from the release hashes to
it and, for a checksums file on GitHub, once GitHub records the same SHA-256 for the asset. A
digest its pin already holds is trusted, and its archive not downloaded, unless --verify is
given, which checks every digest pinned the same way.

Nothing is written unless every changed digest passes, and no file is ever left half-written: a
run that fails or is interrupted while writing names the files it wrote, and running it again
finishes the update.
A file the run read that changed while it fetched, as another run can leave it, fails the run
before any file is replaced. An edit in the moment before the replacements is not seen, so the
checkout is not to be edited while the script runs.
A version is a release, digits and dots after an optional "v": a prerelease or build-metadata
version is refused, since its archives' names could not be read back.

Each pin records the version its digests are of: a sums file in the names of its lines, a digest
inline or in a block in a comment of its file that names the version (Named). A digest its pin
does not hold, while that version is the current one, is refused, not written: a release does not
replace or add an archive under a version already pinned, so the pin keeps the digests the
release had when the pins last moved to that version, and an archive replaced later fails its
download.

``--list`` reads every version and pin without the network, and fails when one is missing, when a
file names no version for its digests, when two copies of a version disagree, or when a pin
records a version other than the current one, so an edit that moves a pin out of the table's
reach, or moves digests by hand and leaves the version they record, fails the tests instead of
letting the next update take a replaced archive for a new version's.

ShellSpec is pinned by hand, in .github/actions/setup-test-environment, which _tests/run-tests.sh
reads: its digest is of the archive GitHub generates from a tag's source, which neither the
project nor GitHub publishes a digest of.

GH_TOKEN or GITHUB_TOKEN, when set, raises the GitHub API's rate limit; it is sent to
api.github.com alone. Standard library only, like the actions' install_tool.py.
"""

from __future__ import annotations

import argparse
import contextlib
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import shutil
import sys
import urllib.parse

# The table of tools and their pins is digest_pins.py, beside this script, whose directory
# python3 -I or -P leaves off the import path.
sys.path.insert(0, str(Path(__file__).resolve().parent))

from digest_pins import (
    FILE_VERSION,
    HEX64,
    RELEASE,
    TOOLS,
    Block,
    GitHubRelease,
    Inline,
    Named,
    Pin,
    SumsFile,
    Tool,
    UrlRelease,
)

API = "https://api.github.com"
TIMEOUT_SECONDS = 60
MAX_REDIRECTS = 5
REDIRECTS = (301, 302, 303, 307, 308)


class UpdateError(Exception):
    """A pin, version or release that is not as this script needs it."""


def headers(url: str) -> dict[str, str]:
    """Return the headers of a request for URL: the token goes to api.github.com alone.

    fetch() asks for each URL a redirect names afresh, so the token never follows a redirect
    to another host.
    """
    sent = {"User-Agent": "update-tool-digests"}
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if url.startswith(API + "/"):
        sent["Accept"] = "application/vnd.github+json"
        if token:
            sent["Authorization"] = f"Bearer {token}"
    return sent


def connect(url: str) -> tuple[http.client.HTTPSConnection, str]:
    """Return a connection for URL, which has to be an HTTPS URL, and its request target.

    A redirect names any URL it likes: one urllib or http.client cannot read, such as a port
    that is not a number or a host with a space, fails here as an UpdateError rather than as a
    traceback. The connection opens with its first request. HTTPS's port is passed when the URL
    names none, as http.client would otherwise read the end of an IPv6 address as one.
    """
    try:
        parts = urllib.parse.urlsplit(url)
        port = http.client.HTTPS_PORT if parts.port is None else parts.port
    except ValueError as error:
        msg = f"refusing to fetch {url}: {error}"
        raise UpdateError(msg) from error
    if parts.scheme != "https" or not parts.hostname:
        msg = f"refusing to fetch anything but an HTTPS URL: {url}"
        raise UpdateError(msg)
    try:
        connection = http.client.HTTPSConnection(parts.hostname, port, timeout=TIMEOUT_SECONDS)
    except http.client.InvalidURL as error:
        msg = f"refusing to fetch {url}: {error}"
        raise UpdateError(msg) from error
    return connection, (parts.path or "/") + (f"?{parts.query}" if parts.query else "")


def redirect(url: str, location: str) -> str:
    """Return the URL LOCATION, a redirect from URL, names; one urllib cannot join fails."""
    try:
        return urllib.parse.urljoin(url, location)
    except ValueError as error:
        msg = f"refusing to fetch {location!r}, the redirect from {url}: {error}"
        raise UpdateError(msg) from error


def fetch(url: str) -> bytes:
    """Return URL's body, following redirects over HTTPS alone.

    Only the body of a 200 response is read: a redirect's or an error's is never needed. A
    request http.client cannot encode, as for a path that is not ASCII, fails as a fetch does.
    """
    for _ in range(MAX_REDIRECTS + 1):
        connection, target = connect(url)
        try:
            connection.request("GET", target, headers=headers(url))
            response = connection.getresponse()
            location = response.getheader("Location")
            body = response.read() if response.status == http.client.OK else b""
        except (OSError, http.client.HTTPException, UnicodeError) as error:
            msg = f"could not fetch {url}: {error}"
            raise UpdateError(msg) from error
        finally:
            connection.close()
        if response.status in REDIRECTS and location:
            url = redirect(url, location)
            continue
        if response.status != http.client.OK:
            msg = f"could not fetch {url}: HTTP {response.status} {response.reason}"
            raise UpdateError(msg)
        return body
    msg = f"more than {MAX_REDIRECTS} redirects from {url}"
    raise UpdateError(msg)


def match_once(pattern: str, text: str, path: str) -> re.Match[str]:
    """Return PATTERN's one match in TEXT, the contents of PATH."""
    matches = list(re.finditer(pattern, text, re.MULTILINE))
    if len(matches) != 1:
        msg = f"{path}: expected one match of {pattern!r}, found {len(matches)}"
        raise UpdateError(msg)
    return matches[0]


def digest_count(count: int) -> str:
    """Return COUNT with the noun it counts, in the singular for one."""
    return f"{count} digest" if count == 1 else f"{count} digests"


def read_version(tool: Tool, texts: dict[str, str]) -> str:
    """Return the version every one of TOOL's version entries sets.

    It may start with a v only where the release's tag is the version as written: a tag such as
    v{version} adds its own, and the files the release names carry none.
    """
    found = {v.path: match_once(v.pattern, texts[v.path], v.path)["version"] for v in tool.versions}
    if len(set(found.values())) != 1:
        listed = ", ".join(f"{path} {version}" for path, version in found.items())
        msg = f"{tool.name}: the versions disagree: {listed}"
        raise UpdateError(msg)
    version = next(iter(found.values()))
    as_tagged = isinstance(tool.release, GitHubRelease) and tool.release.tag == "{version}"
    if not re.fullmatch(RELEASE if as_tagged else FILE_VERSION, version):
        form = "after an optional v" if as_tagged else "without a v"
        msg = f"{tool.name} {version}: not a release version, digits and dots {form}"
        raise UpdateError(msg)
    return version


def sums_lines(pin: SumsFile, text: str) -> list[tuple[re.Match[str], re.Match[str]]]:
    """Return each of PIN's lines in TEXT, with the match of its name: its version and key.

    A line named as PIN's lines start, which PIN's LINE does not read, as one naming a prerelease
    version, or whose digest is not a SHA-256 in lowercase hex, fails: skipped, it would keep a
    digest no update moves.
    """
    prefix = pin.local.partition("{version}")[0]
    lines = []
    for line in re.finditer(r"^(?P<digest>\S+)  (?P<name>\S+)$", text, re.MULTILINE):
        if not line["name"].startswith(prefix):
            continue
        named = re.fullmatch(pin.line, line["name"])
        if not named:
            msg = f"{pin.path}: {line['name']} does not name a release version and a key"
            raise UpdateError(msg)
        if not re.fullmatch(HEX64, line["digest"]):
            msg = f"{pin.path}: {line['digest']} for {line['name']} is not a lowercase SHA-256"
            raise UpdateError(msg)
        lines.append((line, named))
    if not lines:
        msg = f"{pin.path}: no line matches {pin.line!r}"
        raise UpdateError(msg)
    return lines


def block_digests(pin: Block, match: re.Match[str]) -> list[str]:
    """Return the digests in MATCH, PIN's block, which fails on a line that is not one."""
    digests = [line.strip() for line in match["digests"].splitlines()]
    for digest in digests:
        if not re.fullmatch(HEX64, digest):
            shown = digest or "a blank line"
            msg = f"{pin.path}: {shown} in a block of digests is not a lowercase SHA-256"
            raise UpdateError(msg)
    return digests


def pinned_count(pin: Pin, text: str) -> int:
    """Return the number of digests PIN holds in TEXT, which fails if it finds none."""
    if isinstance(pin, SumsFile):
        return len(sums_lines(pin, text))
    match = match_once(pin.pattern, text, pin.path)
    if isinstance(pin, Block):
        return len(block_digests(pin, match))
    return 1 if isinstance(pin, Inline) else 0


def named_versions(tool: Tool, texts: dict[str, str]) -> dict[str, str]:
    """Return the version each of TOOL's Named comments gives, by the path of its file.

    It fails when a file holding an Inline or Block pin of TOOL names none: nothing else there
    records the version a digest was pinned for, and without it a replaced archive would read as
    an update.
    """
    named = {
        pin.path: match_once(pin.pattern, texts[pin.path], pin.path)["version"]
        for pin in tool.pins
        if isinstance(pin, Named)
    }
    for pin in tool.pins:
        if isinstance(pin, Inline | Block) and pin.path not in named:
            msg = f"{tool.name}: {pin.path} names no version its digests are of"
            raise UpdateError(msg)
    return named


def check_recorded(tool: Tool, texts: dict[str, str], version: str) -> None:
    """Fail when one of TOOL's pins records a version other than VERSION, the current one.

    The refusal of a replaced archive trusts the version a pin records: digests moved by hand
    while their record stayed would read as another version's, and the next update would take
    a replaced archive for an update. On a branch that bumps VERSION this fails until the
    update has run, as the digests themselves do.
    """
    recorded = list(named_versions(tool, texts).items())
    for pin in tool.pins:
        if isinstance(pin, SumsFile):
            recorded += [
                (pin.path, name["version"]) for _, name in sums_lines(pin, texts[pin.path])
            ]
    other = sorted({f"{path} {named}" for path, named in recorded if named != version})
    if other:
        msg = f"{tool.name} {version}: pins record another version: {', '.join(other)}"
        raise UpdateError(msg)


def parse_sums(data: bytes, source: str) -> dict[str, str]:
    """Return each file name's digest from the sha256sum-format file DATA, in its order.

    A name the file gives two different digests fails: which one the release means is unknown.
    """
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as error:
        msg = f"{source} is not UTF-8 text: {error}"
        raise UpdateError(msg) from error
    digests: dict[str, str] = {}
    for line in text.splitlines():
        entry = re.fullmatch(rf"({HEX64})\s+\*?(?:\./)?(\S+)", line.strip())
        if entry and digests.setdefault(entry[2], entry[1]) != entry[1]:
            msg = f"{source} gives {entry[2]} two digests: {digests[entry[2]]} and {entry[1]}"
            raise UpdateError(msg)
    if not digests:
        msg = f"{source} lists no SHA-256 digests"
        raise UpdateError(msg)
    return digests


def github_assets(repo: str, tag: str) -> tuple[dict[str, str], dict[str, str]]:
    """Return the SHA-256 GitHub records for each asset of REPO's release TAG, and their URLs.

    A record not in the shape of GitHub's release API fails as an UpdateError, not a traceback.
    """
    record = f"{API}/repos/{repo}/releases/tags/{tag}"
    data = fetch(record)
    try:
        assets = json.loads(data)["assets"]
        recorded = {
            asset["name"]: asset["digest"].removeprefix("sha256:")
            for asset in assets
            if (asset.get("digest") or "").startswith("sha256:")
        }
        urls = {asset["name"]: asset["browser_download_url"] for asset in assets}
    except (ValueError, KeyError, TypeError, AttributeError) as error:
        msg = f"{record} is not a GitHub release record: {error!r}"
        raise UpdateError(msg) from error
    if not all(isinstance(text, str) for pair in urls.items() for text in pair):
        msg = f"{record} is not a GitHub release record: an asset's name or URL is not a string"
        raise UpdateError(msg)
    return recorded, urls


def release_digests(
    release: GitHubRelease | UrlRelease, version: str
) -> tuple[dict[str, str], dict[str, str], set[str]]:
    """Return each archive's digest in the release, its URL, and the archives left unconfirmed.

    A checksums file on GitHub has to agree with GitHub's record of each asset it names. An asset
    it names that GitHub records no SHA-256 for is unconfirmed, and a pin of it cannot change.
    """
    if isinstance(release, UrlRelease):
        url = release.checksums.format(version=version)
        digests = parse_sums(fetch(url), url)
        urls = {name: release.download.format(version=version, asset=name) for name in digests}
        return digests, urls, set()
    tag = release.tag.format(version=version)
    recorded, urls = github_assets(release.repo, tag)
    if release.checksums is None:
        return recorded, urls, set()
    name = release.checksums.format(version=version)
    if name not in urls:
        msg = f"{release.repo} {tag} has no {name}"
        raise UpdateError(msg)
    digests = parse_sums(fetch(urls[name]), f"{release.repo} {tag} {name}")
    for asset, digest in digests.items():
        if asset in recorded and recorded[asset] != digest:
            msg = (
                f"{release.repo} {tag}: {name} gives {asset} {digest}, "
                f"GitHub records {recorded[asset]}"
            )
            raise UpdateError(msg)
    return digests, urls, {asset for asset in digests if asset not in recorded}


class Updater:
    """Rewrites the pins of tools in TEXTS, checking each new digest against its download."""

    def __init__(self, texts: dict[str, str], *, verify: bool = False) -> None:
        """Hold TEXTS, each file's contents by path, which update() rewrites in place.

        VERIFY checks every digest as one that changes is checked.
        """
        self.texts = texts
        self.verify = verify
        self.verified: dict[str, str] = {}
        # The tool update() is rewriting: its version, and its release's digests and URLs, with
        # the archives whose digest nothing confirms.
        self.version = ""
        self.digests: dict[str, str] = {}
        self.urls: dict[str, str] = {}
        self.unconfirmed: set[str] = set()

    def digest(self, asset: str, pinned: set[str], pinned_for: str) -> str:
        """Return ASSET's digest from the release.

        One that PINNED, the digests the pin holds, lacks is returned only once the download
        hashes to it, and never while PINNED_FOR, the version the pin records, is the version
        being pinned: the release then has an archive under that version, replaced or added,
        that the pin does not hold, which is not an update. Nor is it when GitHub records no
        SHA-256 of an asset a checksums file on GitHub names, since nothing but that file then
        gives the digest. When verifying, one PINNED holds is checked against both too.
        """
        if asset not in self.digests or asset not in self.urls:
            msg = f"the release has no SHA-256 for {asset}"
            raise UpdateError(msg)
        new = self.digests[asset]
        if new in pinned:
            if not self.verify:
                return new
        elif pinned_for == self.version:
            msg = (
                f"the release now gives {asset} {self.version} the SHA-256 {new}, which its pin "
                f"for {self.version} does not hold: an archive replaced or added under the same "
                "version is not pinned"
            )
            raise UpdateError(msg)
        if asset in self.unconfirmed:
            msg = f"GitHub records no SHA-256 for {asset}, so nothing confirms the {new} given"
            raise UpdateError(msg)
        url = self.urls[asset]
        # An archive is downloaded once, and its hash checked against every release record
        # that gives its digest: two tools' records of one URL need not agree.
        if url not in self.verified:
            self.verified[url] = hashlib.sha256(fetch(url)).hexdigest()
        if self.verified[url] != new:
            msg = f"{url} hashes to {self.verified[url]}, but the release gives {new}"
            raise UpdateError(msg)
        return new

    def update(self, tool: Tool) -> tuple[str, str]:
        """Rewrite TOOL's pins for its version; return the version and what the rewrite did.

        It is up to date only when no pin changed. For a new version, a block of digests loses
        the digest of an archive the release no longer lists, which is a change as much as a
        digest pinned. Under the version a block records, and for a digest inline or in a sums
        file, an archive the release no longer lists fails instead.
        """
        version = read_version(tool, self.texts)
        # Every pin, and the version each records, is found before anything is fetched.
        for pin in tool.pins:
            pinned_count(pin, self.texts[pin.path])
        named = named_versions(tool, self.texts)
        self.version = version
        self.digests, self.urls, self.unconfirmed = release_digests(tool.release, version)
        rewritten, pinned, removed = False, 0, 0
        for pin in tool.pins:
            text = self.texts[pin.path]
            for start, end, new in sorted(self.edits(pin, named.get(pin.path, "")), reverse=True):
                old = text[start:end]
                before, after = set(re.findall(HEX64, old)), set(re.findall(HEX64, new))
                rewritten = rewritten or new != old
                pinned += len(after - before)
                removed += len(before - after)
                text = text[:start] + new + text[end:]
            self.texts[pin.path] = text
        return (
            version,
            f"{digest_count(pinned)} pinned, {removed} removed" if rewritten else "up to date",
        )

    def edits(self, pin: Pin, pinned_for: str) -> list[tuple[int, int, str]]:
        """Return the spans of PIN to replace, and what replaces each.

        PINNED_FOR is the version the Named comment in PIN's file gives, which a SumsFile's
        lines give for themselves instead.
        """
        text = self.texts[pin.path]
        if isinstance(pin, SumsFile):
            edits = []
            for line, name in sums_lines(pin, text):
                local = pin.local.format(version=self.version, key=name["key"])
                asset = pin.asset.format(version=self.version, key=name["key"], local=local)
                new = self.digest(asset, {line["digest"]}, name["version"])
                edits.append((line.start(), line.end(), f"{new}  {local}"))
            return edits
        match = match_once(pin.pattern, text, pin.path)
        if isinstance(pin, Inline):
            asset = pin.asset.format(version=self.version)
            new = self.digest(asset, {match["digest"]}, pinned_for)
            return [(match.start("digest"), match.end("digest"), new)]
        if isinstance(pin, Named):
            return [(match.start("version"), match.end("version"), self.version)]
        return [self.block(pin, match, pinned_for)]

    def block(self, pin: Block, match: re.Match[str], pinned_for: str) -> tuple[int, int, str]:
        """Return the span of PIN's block and its new digests, one for each archive it selects.

        An archive is selected when the release's digests or its assets name it, so one that
        only the assets name fails, as one without a digest, instead of dropping out. A release
        that lists no archive the action fetches on a platform it runs on fails before anything
        is downloaded. Under the version PINNED_FOR records, a digest whose archive the release
        no longer lists fails too: pruned, it could not come back, since its archive would then
        read as one added. So does an archive added there whose digest a pinned one shares,
        which the block, naming no archive, would otherwise take as one more line.
        """
        old = match["digests"].splitlines()
        indent = old[0][: len(old[0]) - len(old[0].lstrip())]
        pinned = block_digests(pin, match)
        names = dict.fromkeys([*self.digests, *self.urls])
        selected = [asset for asset in names if re.search(pin.select, asset)]
        self.require_fetched(pin, selected)
        digests = [self.digest(asset, set(pinned), pinned_for) for asset in selected]
        if pinned_for == self.version:
            if gone := set(pinned) - set(digests):
                msg = (
                    f"the release lists no archive for {digest_count(len(gone))} of {pin.path} "
                    f"pinned for {self.version}: an archive removed under the same version is "
                    "not unpinned"
                )
                raise UpdateError(msg)
            if len(digests) != len(pinned):
                msg = (
                    f"the release lists {len(digests)} archives for the "
                    f"{digest_count(len(pinned))} of {pin.path} pinned for {self.version}: an "
                    "archive added under the same version is not pinned"
                )
                raise UpdateError(msg)
        new = "".join(f"{indent}{digest}\n" for digest in digests)
        return (match.start("digests"), match.end("digests"), new)

    def require_fetched(self, pin: Block, selected: list[str]) -> None:
        """Fail unless SELECTED holds the archive PIN's action fetches on each platform.

        The platforms are those PIN's PLATFORMS pins another tool for.
        """
        lines = sums_lines(pin.platforms, self.texts[pin.platforms.path])
        if not lines:
            msg = f"{pin.platforms.path} pins no platform for {pin.path} to fetch on"
            raise UpdateError(msg)
        fetched = [pin.fetched.format(key=name["key"]) for _, name in lines]
        if unlisted := [asset for asset in fetched if asset not in selected]:
            msg = f"the release lists no {', '.join(unlisted)}, which {pin.path} fetches"
            raise UpdateError(msg)


def selected_tools(names: list[str]) -> list[Tool]:
    """Return the tools NAMES names, or all of them for none."""
    known = {tool.name: tool for tool in TOOLS}
    unknown = [name for name in names if name not in known]
    if unknown:
        msg = f"unknown tool {', '.join(unknown)}; the tools are {', '.join(known)}"
        raise UpdateError(msg)
    return [known[name] for name in names] if names else list(TOOLS)


def list_pins(tools: list[Tool], texts: dict[str, str]) -> None:
    """Print each of TOOLS's version and digests in TEXTS, failing where a pin is not current."""
    for tool in tools:
        version = read_version(tool, texts)
        count = sum(pinned_count(pin, texts[pin.path]) for pin in tool.pins)
        check_recorded(tool, texts, version)
        files = ", ".join(dict.fromkeys(pin.path for pin in tool.pins))
        print(f"{tool.name} {version}: {digest_count(count)} in {files}")


def write_beside(target: Path, new: Path, text: str) -> None:
    """Write TEXT to NEW, beside TARGET, with TARGET's mode; NEW must not exist yet."""
    with new.open("x", encoding="utf-8") as file:
        file.write(text)
    shutil.copymode(target, new)


def write_all(root: Path, texts: dict[str, str], before: dict[str, str]) -> None:
    """Write each of TEXTS that differs from BEFORE, its file's contents, under ROOT.

    Every new text is written to a file beside its own before any file is replaced, so a write
    that fails, as on a full disk, changes no file. Every file the run read, those it took a
    version from included, is then read again, and one that no longer holds what the run read,
    as when another run wrote it while this one fetched, changes no file either. An edit in the
    moment between that check and the renames is not seen: the checkout is not to be edited
    while the script runs. Each file is replaced in one rename, so none is ever left
    half-written. A replacement that fails, or is interrupted, names the files replaced before
    it, which hold their new pins whole: running the script again finishes the update, since
    those files are up to date, and git restores them. Each file beside its own is named in
    STAGED before it is made, so it is removed whatever stops the run.
    """
    staged: dict[Path, Path] = {}
    try:
        stage(root, texts, before, staged)
        replace_staged(root, staged)
    finally:
        # A file left by a failed removal is beside its own, where git shows it; the error that
        # stopped the run stays the one reported.
        for new in staged.values():
            with contextlib.suppress(OSError):
                new.unlink(missing_ok=True)


def stage(
    root: Path, texts: dict[str, str], before: dict[str, str], staged: dict[Path, Path]
) -> None:
    """Write each of TEXTS that differs from BEFORE beside its file under ROOT, into STAGED.

    Then every file BEFORE holds is read again, and one that changed fails. Nothing is replaced.
    """
    current = root
    try:
        for path, text in texts.items():
            current = root / path
            if text != before[path]:
                staged[current] = current.with_name(f".{current.name}.{os.getpid()}.new")
                write_beside(current, staged[current], text)
        for path, text in before.items():
            current = root / path
            if current.read_text(encoding="utf-8") != text:
                msg = f"{path} changed since the run read it, so no file changed: run it again"
                raise UpdateError(msg)
    except OSError as error:
        msg = f"could not write {current.relative_to(root).as_posix()}, so no file changed: {error}"
        raise UpdateError(msg) from error


def replace_staged(root: Path, staged: dict[Path, Path]) -> None:
    """Replace each file under ROOT with the one STAGED wrote beside it, in one rename each.

    A failure or an interrupt names the files already replaced, read from the files beside
    them that are gone: a rename under way when an interrupt comes may have finished.
    """
    current = root
    try:
        for current, new in staged.items():
            new.replace(current)
    except OSError as error:
        done = written(root, staged)
        note = f" after writing {', '.join(done)}" if done else ", so no file changed"
        msg = f"could not write {current.relative_to(root).as_posix()}{note}: {error}"
        raise UpdateError(msg) from error
    except KeyboardInterrupt:
        if done := written(root, staged):
            print(f"interrupted after writing {', '.join(done)}", file=sys.stderr)
        raise


def written(root: Path, staged: dict[Path, Path]) -> list[str]:
    """Return the files under ROOT that STAGED's renames replaced, whose file beside is gone."""
    return [path.relative_to(root).as_posix() for path, new in staged.items() if not new.exists()]


def update_pins(root: Path, tools: list[Tool], texts: dict[str, str], *, verify: bool) -> None:
    """Rewrite each of TOOLS's pins under ROOT, whose files TEXTS holds, once every tool passed.

    VERIFY checks every digest as one that changes is checked.
    """
    updater = Updater(dict(texts), verify=verify)
    results = [(tool, *updater.update(tool)) for tool in tools]
    write_all(root, updater.texts, texts)
    for tool, version, done in results:
        print(f"{tool.name} {version}: {done}")


def run(root: Path, names: list[str], *, list_only: bool, verify: bool = False) -> None:
    """List or update the pins of the tools NAMES names under ROOT.

    Every file a tool's entry names is read, a block's file of platforms too.
    """
    tools = selected_tools(names)
    specs = [spec for tool in tools for spec in (*tool.versions, *tool.pins)]
    specs += [spec.platforms for spec in specs if isinstance(spec, Block)]
    texts = {
        path: (root / path).read_text(encoding="utf-8") for path in sorted({s.path for s in specs})
    }
    if list_only:
        list_pins(tools, texts)
    else:
        update_pins(root, tools, texts, verify=verify)


def main(argv: list[str] | None = None) -> int:
    """Run the command line ARGV; return the exit status."""
    parser = argparse.ArgumentParser(
        description="Update the SHA-256 digests pinned with each release binary's version.",
    )
    parser.add_argument(
        "tools", nargs="*", metavar="TOOL", help="a tool to update; all of them when none is named"
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--list", action="store_true", help="read each version and pin without the network"
    )
    mode.add_argument(
        "--verify",
        action="store_true",
        help="check every digest pinned as a changed one is checked: its download and record",
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="the repository root",
    )
    args = parser.parse_args(argv)
    try:
        run(args.root, args.tools, list_only=args.list, verify=args.verify)
    except (UpdateError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
