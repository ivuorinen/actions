"""Run _tools/update-tool-digests.py against releases served from a directory, never the network.

offline.py run WEB [--refuse-replace FILE FROM | --interrupt-replace FILE
    | --interrupt-after-replace FILE | --interrupt-staged FILE | --refuse-unlink
    | --change-on-fetch FILE]... ARGS...
    Run the script's command line ARGS with fetch() answered from WEB: WEB/urls.json maps
    each URL to the file under WEB that answers it, and a URL it does not name fails as a
    404 would. Each URL fetched is appended to WEB/requests.log. --refuse-replace FILE FROM
    fails each replacement of FILE with EPERM, as a filesystem can, from the FROM-th on: 1 for
    every one, 2 for each after the first. --interrupt-replace FILE interrupts the replacement
    of FILE as Ctrl-C does, before it, --interrupt-after-replace FILE the moment after it, and
    --interrupt-staged FILE the moment the new text of FILE is written beside it.
    --refuse-unlink fails every removal of a file with EPERM, and --change-on-fetch FILE adds
    a line to FILE at the first fetch, as another run could.

offline.py github WEB REPO TAG [--checksums NAME] [--no-digest] [--tamper NAME]
    [--misrecord NAME] [--conflict NAME] [--copy NEW OLD] ASSET...
    Serve a GitHub release: its API record, each ASSET, whose contents are its name and the
    tag, and a checksums file NAME listing them. --no-digest leaves GitHub's record of each
    asset without a digest, --tamper NAME serves an archive that no longer hashes to its
    digest, --misrecord NAME has GitHub record a digest the checksums file does not give,
    --conflict NAME has the checksums file list NAME twice, a digest of zeros before its own,
    and --copy NEW OLD adds the asset NEW, a copy of the ASSET OLD. Prints each asset's digest
    in sha256sum format.

offline.py url WEB SUMS_URL DOWNLOAD_URL ASSET...
    Serve a release from elsewhere: a checksums file at SUMS_URL and each ASSET at
    DOWNLOAD_URL, a template naming it {asset}. Prints each ASSET's digest.

offline.py served WEB URL
    Print the path of the file under WEB that answers URL, to serve something else there.

offline.py recheck
    Have the script's Updater check one archive against two release records of its URL that
    disagree on its digest, as two tools' records can; prints the error it raises.

offline.py headers URL
    Print the headers the script sends with a request for URL, one per line.

offline.py fetch URL [ROUTES]
    Run the script's own fetch() for URL, printing the body or the error it raises. Its HTTPS
    connections are stood in for: ROUTES, a JSON file, maps each URL to [status, Location or
    null, body], a body of null failing to be read as one cut short does, and any other URL
    answers 404. Each request prints the host and port it went to and whether it carried a
    token.

offline.py unnamed TOOL
    Run --list for TOOL with the table's Named pins of TOOL taken out, as an edit to the table
    could leave it.
"""

from __future__ import annotations

import argparse
from dataclasses import replace
import errno
import hashlib
import http.client
import importlib.util
import json
import os
from pathlib import Path
import sys
from typing import TYPE_CHECKING, TypeAlias
from unittest import mock

if TYPE_CHECKING:
    from collections.abc import Callable
    from types import FrameType

TOOL = Path(__file__).resolve().parents[3] / "_tools" / "update-tool-digests.py"
# The switches of offline.py run that come before the script's own arguments.
RUN_OPTIONS = (
    "--refuse-replace",
    "--interrupt-replace",
    "--interrupt-after-replace",
    "--interrupt-staged",
    "--refuse-unlink",
    "--change-on-fetch",
)
# A function sys.settrace calls, which names the one to call within the frame, if any.
Trace: TypeAlias = "Callable[[FrameType, str, object], Trace | None]"


def load():
    # The script's name has hyphens, so it loads from its path. It is registered first, as the
    # import system registers a module it imports, for code that looks itself up while it
    # runs: a dataclass with postponed annotations on Python 3.11 reads sys.modules.
    spec = importlib.util.spec_from_file_location("update_tool_digests", TOOL)
    if spec is None or spec.loader is None:
        msg = f"cannot load {TOOL}"
        raise ImportError(msg)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def serve(web: Path, url: str, data: bytes) -> None:
    """Answer URL with DATA, from a file of its own: serving URL again replaces its answer."""
    urls_file = web / "urls.json"
    urls = json.loads(urls_file.read_text()) if urls_file.exists() else {}
    name = urls.setdefault(url, f"response-{len(urls)}")
    (web / name).write_bytes(data)
    urls_file.write_text(json.dumps(urls, indent=2))


def archives(tag: str, assets: list[str]) -> dict[str, tuple[str, bytes]]:
    made = {}
    for asset in assets:
        data = f"{asset} at {tag}\n".encode()
        made[asset] = (hashlib.sha256(data).hexdigest(), data)
        print(f"{made[asset][0]}  {asset}")
    return made


def github(args: argparse.Namespace) -> None:
    web, base = args.web, f"https://github.com/{args.repo}/releases/download/{args.tag}"
    made = archives(args.tag, args.assets)
    if args.copy:
        new, old = args.copy
        made[new] = made[old]
        print(f"{made[new][0]}  {new}")
    records = []
    for asset, (digest, data) in made.items():
        served = data + b"tampered\n" if asset == args.tamper else data
        serve(web, f"{base}/{asset}", served)
        recorded = "0" * 64 if asset == args.misrecord else digest
        records.append(
            {
                "name": asset,
                "digest": None if args.no_digest else f"sha256:{recorded}",
                "browser_download_url": f"{base}/{asset}",
            },
        )
    if args.checksums:
        listing = "".join(
            ("0" * 64 + f"  {asset}\n" if asset == args.conflict else "") + f"{digest}  {asset}\n"
            for asset, (digest, _) in made.items()
        )
        serve(web, f"{base}/{args.checksums}", listing.encode())
        records.append(
            {
                "name": args.checksums,
                "digest": None,
                "browser_download_url": f"{base}/{args.checksums}",
            }
        )
    api = f"https://api.github.com/repos/{args.repo}/releases/tags/{args.tag}"
    serve(web, api, json.dumps({"assets": records}).encode())


def url(args: argparse.Namespace) -> None:
    made = archives("url", args.assets)
    for asset, (_, data) in made.items():
        serve(args.web, args.download_url.format(asset=asset), data)
    listing = "".join(f"{digest}  {asset}\n" for asset, (digest, _) in made.items())
    serve(args.web, args.sums_url, listing.encode())


def refusing_replace(refused: dict[Path, int], interrupted: dict[Path, str]):
    """Return os.replace, failing with EPERM each replacement of a file REFUSED names, from the
    one its number gives on, and interrupting each of a file INTERRUPTED names, "before" or
    "after" it."""
    real = os.replace
    count: dict[Path, int] = {}

    def replace_file(source: str | Path, target: str | Path) -> None:
        path = Path(target).resolve()
        count[path] = count.get(path, 0) + 1
        if interrupted.get(path) == "before":
            raise KeyboardInterrupt
        if path in refused and count[path] >= refused[path]:
            raise PermissionError(errno.EPERM, os.strerror(errno.EPERM), str(target))
        real(source, target)
        if interrupted.get(path) == "after":
            raise KeyboardInterrupt

    return replace_file


def interrupting_return(function: str, target: Path) -> Trace:
    """Return a trace function that interrupts as FUNCTION returns for the file TARGET, as Ctrl-C
    can the moment after it finished, before its caller has kept what it returned."""

    def local(frame: FrameType, event: str, _arg: object) -> Trace | None:
        if event == "return" and Path(frame.f_locals["target"]).resolve() == target:
            raise KeyboardInterrupt
        return local

    def trace(frame: FrameType, event: str, _arg: object) -> Trace | None:
        return local if event == "call" and frame.f_code.co_name == function else None

    return trace


def refused_unlink(path: Path, *, missing_ok: bool = False) -> None:
    """Stand in for Path.unlink: fail with EPERM, as a directory one cannot write does."""
    del missing_ok
    raise PermissionError(errno.EPERM, os.strerror(errno.EPERM), str(path))


def run(web: Path, argv: list[str]) -> int:
    module = load()
    urls = json.loads((web / "urls.json").read_text()) if (web / "urls.json").exists() else {}
    refused: dict[Path, int] = {}
    interrupted: dict[Path, str] = {}
    changed: list[Path] = []
    unlink = Path.unlink
    trace = None
    while argv and argv[0] in RUN_OPTIONS:
        option, argv = argv[0], argv[1:]
        if option == "--refuse-replace":
            refused[Path(argv[0]).resolve()], argv = int(argv[1]), argv[2:]
        elif option in {"--interrupt-replace", "--interrupt-after-replace"}:
            interrupted[Path(argv[0]).resolve()] = "after" if "after" in option else "before"
            argv = argv[1:]
        elif option == "--interrupt-staged":
            trace, argv = interrupting_return("write_beside", Path(argv[0]).resolve()), argv[1:]
        elif option == "--change-on-fetch":
            changed.append(Path(argv[0]))
            argv = argv[1:]
        else:
            unlink = refused_unlink

    def fetch(requested: str) -> bytes:
        with (web / "requests.log").open("a") as log:
            log.write(requested + "\n")
        for path in changed:
            with path.open("a", encoding="utf-8") as file:
                file.write("# changed by another run\n")
        changed.clear()
        if requested not in urls:
            msg = f"could not fetch {requested}: HTTP 404 Not Found"
            raise module.UpdateError(msg)
        return (web / urls[requested]).read_bytes()

    vars(module)["fetch"] = fetch
    with (
        mock.patch.object(os, "replace", refusing_replace(refused, interrupted)),
        mock.patch.object(Path, "unlink", unlink),
    ):
        sys.settrace(trace)
        try:
            return module.main(argv)
        finally:
            sys.settrace(None)


def recheck() -> int:
    module = load()
    archive, name = b"archive\n", "archive.tar.gz"
    vars(module)["fetch"] = lambda _url: archive
    updater = module.Updater({})
    updater.version, updater.urls = "2", {name: f"https://example.test/{name}"}
    try:
        for digest in (hashlib.sha256(archive).hexdigest(), "0" * 64):
            updater.digests = {name: digest}
            updater.digest(name, set(), "1")
    except module.UpdateError as error:
        print(error)
        return 1
    return 0


class Response:
    """Stands in for an HTTPResponse: a status, a Location header and a body."""

    def __init__(self, status: int, location: str | None, body: str | None) -> None:
        """Hold the response ROUTES gives."""
        self.status, self.reason, self.location, self.body = status, "Stand-in", location, body

    def getheader(self, name: str) -> str | None:
        """Return the Location header, the only one fetch() reads."""
        return self.location if name == "Location" else None

    def read(self) -> bytes:
        """Return the body, or fail as a body cut short does when it is None."""
        if self.body is None:
            partial = b""
            raise http.client.IncompleteRead(partial, 4)
        return self.body.encode()


def stand_in_connections(routes: dict[str, list]) -> None:
    """Replace HTTPSConnection with one that answers from ROUTES, so fetch() reaches no network.

    fetch() follows redirects itself, so its redirect handling, the token it sends to each host
    included, is tested only through its own code; serving whole URLs, as run does, skips it.
    """
    # HTTPSConnection takes its checks of a host and port from HTTPConnection, whose own
    # constructor, unlike HTTPSConnection's, does not look up the name this replaces.
    real = http.client.HTTPConnection

    class Connection:
        """Stands in for HTTPSConnection: prints each request, answers it from ROUTES."""

        def __init__(
            self, host: str, port: int | None = None, timeout: float | None = None
        ) -> None:
            """Note the host and port fetch() connects to.

            They are as a real connection reads them, which opens nothing until a request, so
            one HTTPSConnection refuses fails the same way, and one it misreads shows.
            """
            connection = real(host, port, timeout=timeout)
            self.host, self.port, self.url, self.sent = connection.host, connection.port, "", b""

        def request(self, method: str, target: str, headers: dict[str, str]) -> None:
            """Print the request, with whether it carries a token.

            The request line is encoded as http.client encodes it, so one it cannot send fails
            the same way.
            """
            self.sent = f"{method} {target} HTTP/1.1".encode("ascii")
            token = "with" if "Authorization" in headers else "without"
            print(f"{method} {self.host} port {self.port} {token} a token")
            host = f"[{self.host}]" if ":" in self.host else self.host
            netloc = host if self.port == http.client.HTTPS_PORT else f"{host}:{self.port}"
            self.url = f"https://{netloc}{target}"

        def getresponse(self) -> Response:
            """Answer from ROUTES, or 404."""
            return Response(*routes.get(self.url, [404, None, ""]))

        def close(self) -> None:
            """Close nothing: no connection was opened."""

    http.client.__dict__["HTTPSConnection"] = Connection


def main() -> int:
    if sys.argv[1] == "run":
        return run(Path(sys.argv[2]), sys.argv[3:])
    if sys.argv[1] == "served":
        web = Path(sys.argv[2])
        print(web / json.loads((web / "urls.json").read_text())[sys.argv[3]])
        return 0
    if sys.argv[1] == "recheck":
        return recheck()
    if sys.argv[1] == "headers":
        for name, value in load().headers(sys.argv[2]).items():
            print(f"{name}: {value}")
        return 0
    if sys.argv[1] == "fetch":
        module = load()
        stand_in_connections(json.loads(Path(sys.argv[3]).read_text()) if len(sys.argv) > 3 else {})
        try:
            body = module.fetch(sys.argv[2])
        except module.UpdateError as error:
            print(error)
            return 1
        print(body.decode())
        return 0
    if sys.argv[1] == "unnamed":
        module = load()
        name = sys.argv[2]
        vars(module)["TOOLS"] = tuple(
            replace(tool, pins=tuple(p for p in tool.pins if not isinstance(p, module.Named)))
            if tool.name == name
            else tool
            for tool in module.TOOLS
        )
        return module.main(["--list", name])
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    release = commands.add_parser("github")
    release.add_argument("web", type=Path)
    release.add_argument("repo")
    release.add_argument("tag")
    release.add_argument("--checksums")
    release.add_argument("--no-digest", action="store_true")
    release.add_argument("--tamper")
    release.add_argument("--misrecord")
    release.add_argument("--conflict")
    release.add_argument("--copy", nargs=2, metavar=("NEW", "OLD"))
    release.add_argument("assets", nargs="+")
    elsewhere = commands.add_parser("url")
    elsewhere.add_argument("web", type=Path)
    elsewhere.add_argument("sums_url")
    elsewhere.add_argument("download_url")
    elsewhere.add_argument("assets", nargs="+")
    args = parser.parse_args()
    (github if args.command == "github" else url)(args)
    return 0


if __name__ == "__main__":
    sys.exit(main())
