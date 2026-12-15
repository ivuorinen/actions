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
digest its pin already holds for the version pinned is trusted, and its archive not downloaded,
unless --verify is given, which checks every digest pinned the same way; for a new version, it
is checked as a changed one is.

Nothing is written unless every changed digest passes, and no file is ever left half-written: a
run that fails or is interrupted while writing names the files it wrote, and running it again
finishes the update.
A file the run read that changed while it fetched, as another run can leave it, fails the run
before any file is replaced. An edit in the moment before the replacements is not seen, so the
checkout is not to be edited while the script runs.
A version is a release, digits and dots, after a "v" only where the release's tag is the version
as written: a prerelease or build-metadata version is refused, since its archives' names could
not be read back.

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
letting the next update take a replaced archive for a new version's. It checks the version each
pin records, not its digests: a digest replaced by hand under the same version passes it, and
only a comparison with the base branch shows that change.

ShellSpec is pinned by hand, in .github/actions/setup-test-environment, which _tests/run-tests.sh
reads: its digest is of the archive GitHub generates from a tag's source, which neither the
project nor GitHub publishes a digest of.

A release that signs its assets, such as Opengrep's, needs cosign on PATH, which has to accept
each new digest's download too: _tools/release_records.py, which reads each release, says how.

GH_TOKEN or GITHUB_TOKEN, when set, raises the GitHub API's rate limit; it is sent to
api.github.com alone. Standard library only, like the actions' install_tool.py, apart from cosign.
"""

from __future__ import annotations

import argparse
import contextlib
import hashlib
import http.client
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
)
from release_records import (
    API,
    Signer,
    UpdateError,
    check_signature,
    fail,
    release_digests,
    signer_of,
)

# The repository this script is in, which it updates unless --root names another.
ROOT = Path(__file__).resolve().parent.parent
TIMEOUT_SECONDS = 60
MAX_REDIRECTS = 5
REDIRECTS = (301, 302, 303, 307, 308)
# A line of a sums file as install_tool.py reads a pin in it: a digest, two spaces and a name.
PIN_ROW = re.compile(r"(?P<digest>\S+)  (?P<name>\S+)")


def headers(url: str) -> dict[str, str]:
    """Return the headers of a request for URL: the token goes to api.github.com alone.

    fetch() asks for each URL a redirect names afresh, so the token never follows a redirect
    to another host. A token holding anything but printable ASCII fails, naming its variable
    alone: http.client's error for a header it cannot send, as one with a newline, would quote
    the header, token and all.
    """
    sent = {"User-Agent": "update-tool-digests"}
    name = "GH_TOKEN" if os.environ.get("GH_TOKEN") else "GITHUB_TOKEN"
    token = os.environ.get(name)
    if url.startswith(API + "/"):
        sent["Accept"] = "application/vnd.github+json"
        if token and not re.fullmatch(r"[!-~]+", token):
            fail(f"{name} is not a token: it holds white space or a character not printable ASCII")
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
        fail(f"refusing to fetch anything but an HTTPS URL: {url}")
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
            fail(f"could not fetch {url}: HTTP {response.status} {response.reason}")
        return body
    msg = f"more than {MAX_REDIRECTS} redirects from {url}"
    raise UpdateError(msg)


def match_once(pattern: str, text: str, path: str) -> re.Match[str]:
    """Return PATTERN's one match in TEXT, the contents of PATH."""
    matches = list(re.finditer(pattern, text, re.MULTILINE))
    if len(matches) != 1:
        fail(f"{path}: expected one match of {pattern!r}, found {len(matches)}")
    return matches[0]


def digest_count(count: int) -> str:
    """Return COUNT with the noun it counts, in the singular for one."""
    return f"{count} digest" if count == 1 else f"{count} digests"


def read_version(tool: Tool, texts: dict[str, str]) -> str:
    """Return the version every one of TOOL's version entries sets, in a release's form."""
    found = {v.path: match_once(v.pattern, texts[v.path], v.path)["version"] for v in tool.versions}
    if len(set(found.values())) != 1:
        listed = ", ".join(f"{path} {version}" for path, version in found.items())
        fail(f"{tool.name}: the versions disagree: {listed}")
    return check_form(tool, next(iter(found.values())), tool.name)


def check_form(tool: Tool, version: str, where: str) -> str:
    """Return VERSION, which WHERE gives, failing unless it is TOOL's in a release's form.

    It may start with a v only where the release's tag is the version as written: a tag such as
    v{version} adds its own, and the files the release names carry none.
    """
    as_tagged = isinstance(tool.release, GitHubRelease) and tool.release.tag == "{version}"
    if not re.fullmatch(RELEASE if as_tagged else FILE_VERSION, version):
        form = "after an optional v" if as_tagged else "without a v"
        fail(f"{where} {version}: not a release version, digits and dots {form}")
    return version


def same_release(recorded: str, version: str) -> bool:
    """Return whether RECORDED, the version a pin records, names VERSION's release.

    Where the tag is the version as written, a v is how one tag spells it and not another
    release, so the two compare without it.
    """
    return recorded.removeprefix("v") == version.removeprefix("v")


def sums_lines(pin: SumsFile, text: str) -> list[tuple[re.Match[str], re.Match[str]]]:
    """Return each of PIN's lines in TEXT, with the match of its name: its version and key.

    PIN's lines are those holding the start of its names that are not comments, starting with #,
    which install_tool.py skips. One that is not a digest, two spaces and the name, the only line
    install_tool.py reads a pin in, fails, and so does one whose name PIN's LINE does not read, as
    one naming a prerelease version, or whose digest is not a SHA-256 in lowercase hex: skipped,
    it would keep a digest no update moves. So does a line repeating an earlier one's key, which
    an update would give the same name, and lines recording more than one version.
    """
    prefix = pin.local.partition("{version}")[0]
    lines = []
    for row in re.finditer(r"^(?!#).*$", text, re.MULTILINE):
        if prefix not in row[0]:
            continue
        line = PIN_ROW.fullmatch(text, row.start(), row.end())
        if not line:
            fail(f"{pin.path}: {row[0]!r} is not 'digest  name', the line install_tool.py reads")
        named = re.fullmatch(pin.line, line["name"])
        if not named:
            fail(f"{pin.path}: {line['name']} does not name a release version and a key")
        if not re.fullmatch(HEX64, line["digest"]):
            fail(f"{pin.path}: {line['digest']} for {line['name']} is not a lowercase SHA-256")
        if named["key"] in {earlier["key"] for _, earlier in lines}:
            fail(f"{pin.path}: {line['name']} repeats the key {named['key']} of an earlier line")
        lines.append((line, named))
    if not lines:
        fail(f"{pin.path}: no line matches {pin.line!r}")
    one_version(pin, lines)
    return lines


def one_version(pin: SumsFile, lines: list[tuple[re.Match[str], re.Match[str]]]) -> None:
    """Fail when PIN's LINES record more than one version.

    An update writes the file whole, so its lines move together. A line recording an older
    version, edited by hand, would let a replaced archive of the current one through as an
    update.
    """
    if len(versions := sorted({named["version"] for _, named in lines})) > 1:
        fail(f"{pin.path}: its lines record {', '.join(versions)}, where an update writes one")


def pin_match(pin: Inline | Named | Block, text: str) -> re.Match[str]:
    """Return PIN's one match in TEXT, failing for an Inline digest not a lowercase SHA-256."""
    match = match_once(pin.pattern, text, pin.path)
    if isinstance(pin, Inline) and not re.fullmatch(HEX64, match["digest"]):
        fail(f"{pin.path}: {match['digest']!r} is not a lowercase SHA-256")
    return match


def block_digests(pin: Block, match: re.Match[str]) -> list[str]:
    """Return the digests in MATCH, PIN's block, which fails on a line that is not one.

    The block names no archive, so a digest deleted from it, or one copied over another, is
    seen only against the count of archives its comment records: it fails on any other number
    of digests, and on one digest held twice. The count is compared as written, as the run
    writes it, so one of any length fails as any other count does. A line is read without the
    spaces and tabs around it, YAML's white space, and lines are split at LF alone, YAML's line
    break here, so a line holding another space or break character fails as not a digest,
    shown as repr() shows it.
    """
    digests = [line.strip(" \t") for line in match["digests"].removesuffix("\n").split("\n")]
    for digest in digests:
        if not re.fullmatch(HEX64, digest):
            shown = repr(digest) if digest else "a blank line"
            fail(f"{pin.path}: {shown} in a block of digests is not a lowercase SHA-256")
    if len(set(digests)) != len(digests) or str(len(digests)) != match["count"]:
        fail(
            f"{pin.path}: the block holds {len(set(digests))} different digests in "
            f"{len(digests)} lines, where its comment records {match['count']} archives"
        )
    return digests


def pinned_count(pin: Pin, text: str) -> int:
    """Return the number of digests PIN holds in TEXT, which fails if it finds none."""
    if isinstance(pin, SumsFile):
        return len(sums_lines(pin, text))
    match = pin_match(pin, text)
    if isinstance(pin, Block):
        return len(block_digests(pin, match))
    return 1 if isinstance(pin, Inline) else 0


def named_versions(tool: Tool, texts: dict[str, str]) -> dict[str, str]:
    """Return the version each of TOOL's Named comments gives, by the path of its file.

    It fails when a file holding an Inline or Block pin of TOOL names none: nothing else there
    records the version a digest was pinned for, and without it a replaced archive would read as
    an update. So does a comment naming a version not in a release's form, which would read as
    another release's.
    """
    named: dict[str, str] = {}
    for pin in tool.pins:
        if isinstance(pin, Named):
            recorded = match_once(pin.pattern, texts[pin.path], pin.path)["version"]
            named[pin.path] = check_form(tool, recorded, f"{tool.name}: {pin.path} records")
    for pin in tool.pins:
        if isinstance(pin, Inline | Block) and pin.path not in named:
            fail(f"{tool.name}: {pin.path} names no version its digests are of")
    return named


def check_recorded(tool: Tool, texts: dict[str, str], version: str) -> None:
    """Fail when one of TOOL's pins records a version other than VERSION, the current one.

    The refusal of a replaced archive trusts the version a pin records: digests moved by hand
    while their record stayed would read as another version's, and the next update would take
    a replaced archive for an update. On a branch that bumps VERSION this fails until the
    update has run, as the digests themselves do.
    """
    recorded = list(named_versions(tool, texts).items())
    for pin in (p for p in tool.pins if isinstance(p, SumsFile)):
        recorded += [(pin.path, name["version"]) for _, name in sums_lines(pin, texts[pin.path])]
    if other := sorted({f"{path} {named}" for path, named in recorded if named != version}):
        fail(f"{tool.name} {version}: pins record another version: {', '.join(other)}")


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
        # Who has to have signed each asset, for cosign to accept, if the release signs.
        self.signer: Signer | None = None

    def trusted(self, pinned_for: str) -> bool:
        """Whether a digest a pin recording PINNED_FOR holds is taken without a download.

        Only without --verify, and only while PINNED_FOR is the version being pinned: a new
        version's record moves only once its archive is checked, though the release gives a
        digest the pin already holds, as one publishing an archive unchanged does, and so is
        the release's signature of it, which names the new version.
        """
        return not self.verify and same_release(pinned_for, self.version)

    def digest(self, asset: str, pinned: set[str], pinned_for: str) -> str:
        """Return ASSET's digest from the release.

        One that PINNED, the digests the pin holds, lacks is returned only once the download
        hashes to it, and never while PINNED_FOR, the version the pin records, is the version
        being pinned: the release then has an archive under that version, replaced or added,
        that the pin does not hold, which is not an update. Nor is it when GitHub records no
        SHA-256 of an asset a checksums file on GitHub names, since nothing but that file then
        gives the digest. One PINNED holds is checked the same way unless trusted().
        """
        if asset not in self.digests or asset not in self.urls:
            fail(f"the release has no SHA-256 for {asset}")
        new = self.digests[asset]
        if new in pinned:
            if self.trusted(pinned_for):
                return new
        elif same_release(pinned_for, self.version):
            fail(
                f"the release now gives {asset} {self.version} the SHA-256 {new}, which its pin "
                f"for {self.version} does not hold: an archive replaced or added under the same "
                "version is not pinned"
            )
        if asset in self.unconfirmed:
            fail(f"GitHub records no SHA-256 for {asset}, so nothing confirms the {new} given")
        url = self.urls[asset]
        # An archive is downloaded once, and its hash checked against every release record
        # that gives its digest: two tools' records of one URL need not agree. A signed release's
        # archive that hashes to its digest is checked against its signature too.
        if url not in self.verified:
            data = fetch(url)
            self.verified[url] = hashlib.sha256(data).hexdigest()
            if self.verified[url] == new:
                check_signature(fetch, self.urls, self.signer, asset, data)
        if self.verified[url] != new:
            fail(f"{url} hashes to {self.verified[url]}, but the release gives {new}")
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
        self.signer = signer_of(tool.release, version)
        self.digests, self.urls, self.unconfirmed = release_digests(fetch, tool.release, version)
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
        match = pin_match(pin, text)
        if isinstance(pin, Inline):
            asset = pin.asset.format(version=self.version)
            new = self.digest(asset, {match["digest"]}, pinned_for)
            return [(match.start("digest"), match.end("digest"), new)]
        if isinstance(pin, Named):
            return [(match.start("version"), match.end("version"), self.version)]
        return self.block(pin, match, pinned_for)

    def block(
        self, pin: Block, match: re.Match[str], pinned_for: str
    ) -> list[tuple[int, int, str]]:
        """Return the edits of PIN's block: a digest for each archive it selects, and their count.

        An archive is selected when the release's digests or its assets name it, so one that
        only the assets name fails, as one without a digest, instead of dropping out. A release
        that lists no archive the action fetches on a platform it runs on fails before anything
        is downloaded. Under the version PINNED_FOR records, a digest whose archive the release
        no longer lists fails too: pruned, it could not come back, since its archive would then
        read as one added. So does an archive added there whose digest a pinned one shares,
        which the block, naming no archive, would otherwise take as one more line, and, for any
        version, two archives with one digest, which it would hold as two lines.
        """
        indent = match["indent"] + match["content"]
        pinned = block_digests(pin, match)
        names = dict.fromkeys([*self.digests, *self.urls])
        selected = [asset for asset in names if re.search(pin.select, asset)]
        self.require_fetched(pin, selected)
        digests = [self.digest(asset, set(pinned), pinned_for) for asset in selected]
        if same_release(pinned_for, self.version):
            if gone := set(pinned) - set(digests):
                fail(
                    f"the release lists no archive for {digest_count(len(gone))} of {pin.path} "
                    f"pinned for {self.version}: an archive removed under the same version is "
                    "not unpinned"
                )
            if len(digests) != len(pinned):
                fail(
                    f"the release lists {len(digests)} archives for the "
                    f"{digest_count(len(pinned))} of {pin.path} pinned for {self.version}: an "
                    "archive added under the same version is not pinned"
                )
        if len(set(digests)) != len(digests):
            fail(f"{pin.path}: two archives of the release {self.version} share a digest")
        new = "".join(f"{indent}{digest}\n" for digest in digests)
        return [
            (match.start("count"), match.end("count"), str(len(digests))),
            (match.start("digests"), match.end("digests"), new),
        ]

    def require_fetched(self, pin: Block, selected: list[str]) -> None:
        """Fail unless SELECTED holds the archive PIN's action fetches on each platform.

        The platforms are those PIN's PLATFORMS pins another tool for; sums_lines() fails when it
        finds none.
        """
        lines = sums_lines(pin.platforms, self.texts[pin.platforms.path])
        fetched = [pin.fetched.format(key=name["key"]) for _, name in lines]
        if unlisted := [asset for asset in fetched if asset not in selected]:
            fail(f"the release lists no {', '.join(unlisted)}, which {pin.path} fetches")


def selected_tools(names: list[str]) -> list[Tool]:
    """Return the tools NAMES names, or all of them for none."""
    known = {tool.name: tool for tool in TOOLS}
    unknown = [name for name in names if name not in known]
    if unknown:
        fail(f"unknown tool {', '.join(unknown)}; the tools are {', '.join(known)}")
    return [known[name] for name in names] if names else list(TOOLS)


def list_pins(tools: list[Tool], texts: dict[str, str]) -> None:
    """Print each of TOOLS's version and digests in TEXTS, failing where a pin is not current."""
    for tool in tools:
        version = read_version(tool, texts)
        count = sum(pinned_count(pin, texts[pin.path]) for pin in tool.pins)
        check_recorded(tool, texts, version)
        files = ", ".join(dict.fromkeys(pin.path for pin in tool.pins))
        print(f"{tool.name} {version}: {digest_count(count)} in {files}")


def beside(target: Path) -> Path:
    """Return the path this run writes TARGET's new text to, beside it."""
    return target.with_name(f".{target.name}.{os.getpid()}.new")


def write_beside(target: Path, new: Path, text: str) -> None:
    """Write TEXT to NEW, beside TARGET, with TARGET's mode; NEW must not exist yet.

    Its lines end in LF on every platform, as the repository's do: text mode would write CRLF
    on Windows.
    """
    with new.open("x", encoding="utf-8", newline="\n") as file:
        file.write(text)
    shutil.copymode(target, new)


def write_all(root: Path, texts: dict[str, str], before: dict[str, bytes]) -> None:
    """Write each of TEXTS that differs from its file's text under ROOT, whose bytes BEFORE holds.

    Every new text is written beside its file before any file is replaced, so a write that
    fails, as on a full disk, changes no file. Every file the run read is then read again, and
    one whose bytes changed, as when another run wrote it while this one fetched or an editor
    changed its line endings, changes no file either; an edit after that check is not seen, so
    the checkout is not to be edited while the script runs. Each file is replaced in one rename,
    so none is left half-written. A replacement that fails, or is interrupted, names the files
    replaced before it, which hold their new pins whole: running the script again finishes the
    update, and git restores them. Each file beside its own is named in STAGED before it is
    made, so it is removed whatever stops the run; a file already at that name is not this
    run's, fails the run, and is left as it was. Once every file is replaced none is left beside
    its own, so nothing runs after the last replacement that an interrupt could stop unnamed.
    """
    staged: dict[Path, Path] = {}
    try:
        stage(root, texts, before, staged)
        replace_staged(root, staged)
    except BaseException:
        # A file left by a failed removal is beside its own, where git shows it; the error that
        # stopped the run stays the one reported.
        for new in staged.values():
            with contextlib.suppress(OSError):
                new.unlink(missing_ok=True)
        raise


def stage(
    root: Path, texts: dict[str, str], before: dict[str, bytes], staged: dict[Path, Path]
) -> None:
    """Write each of TEXTS that differs from its file's text beside it under ROOT, into STAGED.

    BEFORE holds each file's bytes as the run read them. Then every file is read again, and
    one whose bytes changed fails. Nothing is replaced.
    """
    current = root
    try:
        for path, text in texts.items():
            current = root / path
            if text != decoded(path, before[path]):
                staged[current] = beside(current)
                try:
                    write_beside(current, staged[current], text)
                except FileExistsError:
                    # Another's file: the removal of the files this run wrote leaves it alone.
                    del staged[current]
                    raise
        for path, data in before.items():
            current = root / path
            if current.read_bytes() != data:
                fail(f"{path} changed since the run read it, so no file changed: run it again")
    except OSError as error:
        msg = f"could not write {current.relative_to(root).as_posix()}, so no file changed: {error}"
        raise UpdateError(msg) from error


def replace_staged(root: Path, staged: dict[Path, Path]) -> None:
    """Replace each file under ROOT with the one STAGED wrote beside it, in one rename each.

    A failure names the files replaced before it, as each rename is noted once it returns: a
    rename that fails replaces nothing. An interrupt names them too, and the file whose rename
    was under way, which may have finished before it was noted, if its file beside is gone.
    """
    done: list[Path] = []
    current = root
    try:
        for current, new in staged.items():
            new.replace(current)
            done.append(current)
    except OSError as error:
        names = ", ".join(path.relative_to(root).as_posix() for path in done)
        note = f" after writing {names}" if done else ", so no file changed"
        msg = f"could not write {current.relative_to(root).as_posix()}{note}: {error}"
        raise UpdateError(msg) from error
    except KeyboardInterrupt:
        if note := interrupt_note(root, staged, done):
            print(note, file=sys.stderr)
        raise


def interrupt_note(root: Path, staged: dict[Path, Path], done: list[Path]) -> str:
    """Return what an interrupt left written of STAGED's files under ROOT, DONE those noted.

    The rename under way finished if lstat() finds no file beside it, which exists() on Python
    3.14 does not tell from a look that failed; a look that failed is named as one.
    """
    names = [path.relative_to(root).as_posix() for path in done]
    unknown = ""
    if pending := [target for target in staged if target not in done]:
        name = pending[0].relative_to(root).as_posix()
        try:
            staged[pending[0]].lstat()
        except FileNotFoundError:
            names.append(name)
        except OSError as error:
            unknown = f"; whether {name} was written could not be checked: {error}"
    written = f" after writing {', '.join(names)}" if names else ""
    return f"interrupted{written}{unknown}" if written or unknown else ""


def update_pins(root: Path, tools: list[Tool], before: dict[str, bytes], *, verify: bool) -> None:
    """Rewrite TOOLS's pins under ROOT, whose files' bytes BEFORE holds, once all passed.

    VERIFY checks every digest as one that changes is checked.
    """
    updater = Updater({path: decoded(path, data) for path, data in before.items()}, verify=verify)
    results = [(tool, *updater.update(tool)) for tool in tools]
    write_all(root, updater.texts, before)
    for tool, version, done in results:
        print(f"{tool.name} {version}: {done}")


def decoded(path: str, data: bytes) -> str:
    """Return DATA, PATH's bytes, as read_text() reads them; bytes not UTF-8 fail, naming PATH."""
    try:
        return data.decode("utf-8").replace("\r\n", "\n").replace("\r", "\n")
    except UnicodeDecodeError as error:
        msg = f"{path} is not UTF-8 text: {error}"
        raise UpdateError(msg) from error


def run(root: Path, names: list[str], *, list_only: bool, verify: bool = False) -> None:
    """List or update the pins of the tools NAMES names under ROOT.

    Every file a tool's entry names is read, a block's file of platforms too, once: its bytes
    are what the run checks again before it writes, and its text what it reads.
    """
    tools = selected_tools(names)
    specs = [spec for tool in tools for spec in (*tool.versions, *tool.pins)]
    specs += [spec.platforms for spec in specs if isinstance(spec, Block)]
    before = {path: (root / path).read_bytes() for path in sorted({s.path for s in specs})}
    if list_only:
        list_pins(tools, {path: decoded(path, data) for path, data in before.items()})
    else:
        update_pins(root, tools, before, verify=verify)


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
        "--verify", action="store_true", help="check each pinned digest's download and record too"
    )
    parser.add_argument("--root", type=Path, default=ROOT, help="the repository root")
    args = parser.parse_args(argv)
    try:
        run(args.root, args.tools, list_only=args.list, verify=args.verify)
    except (UpdateError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
