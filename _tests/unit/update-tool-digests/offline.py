"""Run _tools/update-tool-digests.py against releases served from a directory, never the network.

offline.py run WEB [--refuse-replace FILE FROM | --interrupt-replace FILE
    | --interrupt-after-replace FILE | --interrupt-staged FILE | --refuse-unlink
    | --interrupt-unlink | --change-on-fetch FILE | --crlf-on-fetch FILE | --occupied FILE
    | --unsearchable FILE | --windows-newlines | --connections | --cosign-timeout SECONDS]...
    ARGS...
    Run the script's command line ARGS with fetch() answered from WEB: WEB/urls.json maps
    each URL to the file under WEB that answers it, and a URL it does not name fails as a
    404 would. Each URL fetched is appended to WEB/requests.log, and so is each connection
    that would leave the machine and each name looked up, which fail. --refuse-replace FILE
    FROM fails each replacement of FILE with EPERM, as a filesystem can, from the FROM-th on: 1
    for every one, 2 for each after the first. --interrupt-replace FILE interrupts the
    replacement of FILE as Ctrl-C does, before it, --interrupt-after-replace FILE the moment
    after it, and --interrupt-staged FILE the moment the new text of FILE is written beside it,
    once the write returned.
    --refuse-unlink fails every removal of a file with EPERM, and --interrupt-unlink interrupts
    the run as Ctrl-C does at every removal. --change-on-fetch FILE adds a
    line to FILE at the first fetch, as another run could, and --crlf-on-fetch FILE ends each
    of its lines in CRLF then, as an editor could, under --connections too. --occupied FILE
    puts a file that is not the run's where it writes the new text of FILE beside it, and
    --unsearchable FILE fails each look at that file with EACCES, as in a directory one can
    no longer search. --windows-newlines writes a text file opened with no newline argument
    with its lines in CRLF, as Python does on Windows. --connections
    runs the script's own fetch(), standing in for its HTTPS connections alone: each URL WEB
    serves answers 200, one a release redirects answers 302, and each request prints as the
    fetch command's do. --cosign-timeout SECONDS is how long the script waits for cosign.

offline.py github WEB REPO TAG [--checksums NAME] [--no-digest] [--tamper NAME]
    [--misrecord NAME] [--conflict NAME] [--capitals NAME] [--binary] [--redirect NAME]
    [--twice NAME] [--copy NEW OLD] [--signed IDENTITY [--forged NAME] [--run-of OTHER]]
    [--bytes-of OLD_TAG] ASSET...
    Serve a GitHub release: its API record, each ASSET, whose contents are its name and the
    tag, or OLD_TAG under --bytes-of, as a release republishing an archive unchanged serves it,
    and a checksums file NAME listing them. --no-digest leaves GitHub's record of each
    asset without a digest, --tamper NAME serves an archive that no longer hashes to its
    digest, --misrecord NAME has GitHub record a digest the checksums file does not give,
    --conflict NAME has the checksums file list NAME twice, another digest in capitals before
    its own, --capitals NAME has it give NAME's digest in capitals, --binary starts each
    asset with bytes no UTF-8 text holds, --redirect NAME has the download of NAME redirect to
    the host that holds the file, as GitHub's does, under --connections, --twice NAME has
    GitHub's record list NAME a second time, with no digest and another URL, and --copy NEW
    OLD adds the asset NEW, a copy of the ASSET OLD. --signed IDENTITY serves each asset's
    signature, ASSET.sig, and the certificate beside it, ASSET.cert, naming IDENTITY in a run
    of REPO, as the stand-in cosign reads them, --forged NAME a signature of NAME that is of
    other bytes, and --run-of OTHER certificates of a run of the repository OTHER instead.
    Prints each archive's digest in sha256sum format, and no signature's or certificate's.

offline.py cosign WEB verify-blob --signature SIG --certificate CERT --certificate-identity ID
    --certificate-github-workflow-repository REPO --certificate-oidc-issuer ISSUER BLOB
    Stand in for cosign: the examples put it first on PATH, so no example runs one that
    reaches the network. Appends ID, REPO and ISSUER to WEB/cosign.log, and accepts BLOB only
    when SIG and CERT are as --signed serves them for ID in a run of REPO, ISSUER is GitHub
    Actions', and neither GH_TOKEN nor GITHUB_TOKEN is in its environment.

offline.py url WEB SUMS_URL DOWNLOAD_URL ASSET...
    Serve a release from elsewhere: a checksums file at SUMS_URL and each ASSET at
    DOWNLOAD_URL, a template naming it {asset}. Prints each ASSET's digest.

offline.py served WEB URL
    Print the path of the file under WEB that answers URL, to serve something else there.

offline.py recheck
    Have the script's Updater check one archive against two release records of its URL that
    disagree on its digest, as two tools' records can; prints the error it raises, then how many
    times it downloaded the archive.

offline.py headers URL
    Print the headers the script sends with a request for URL, one per line.

offline.py fetch URL [ROUTES]
    Run the script's own fetch() for URL, printing the body or the error it raises. Its HTTPS
    connections are stood in for: ROUTES, a JSON file, maps each URL to [status, Location or
    null, body], a body of null failing to be read as one cut short does. A route answers each
    request for the host, port and target its URL names, however the URL writes them, and any
    other request answers 404. Each request prints the host and port it went to and whether it
    carried a token. Any other connection, and any name lookup, fails, as under run.

offline.py unnamed WEB TOOL
    Run --list for TOOL with the table's Named pins of TOOL taken out, as an edit to the table
    could leave it. Each connection and name lookup it tries fails and is noted in
    WEB/requests.log, as under run.

No command lets a connection or a name lookup leave the machine.
"""

from __future__ import annotations

import argparse
import contextlib
from dataclasses import dataclass, field, replace
import errno
import hashlib
import http.client
import importlib.util
import json
import os
from pathlib import Path
import socket
import sys
from typing import TYPE_CHECKING, NoReturn, TypeAlias
from unittest import mock
import urllib.parse

if TYPE_CHECKING:
    from collections.abc import Callable, Generator

    # A stand-in connection's answer: a status, a Location header or None, and a body, or None
    # for one cut short.
    Route: TypeAlias = tuple[int, str | None, bytes | None]
    # A path as os.stat takes one.
    PathArg: TypeAlias = str | bytes | os.PathLike[str] | os.PathLike[bytes]

TOOL = Path(__file__).resolve().parents[3] / "_tools" / "update-tool-digests.py"
# The switches of offline.py run that come before the script's own arguments.
RUN_OPTIONS = (
    "--refuse-replace",
    "--interrupt-replace",
    "--interrupt-after-replace",
    "--interrupt-staged",
    "--refuse-unlink",
    "--interrupt-unlink",
    "--change-on-fetch",
    "--crlf-on-fetch",
    "--occupied",
    "--unsearchable",
    "--windows-newlines",
    "--connections",
    "--cosign-timeout",
)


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
    """Answer URL with DATA, from a file of its own: serving URL again replaces its answer.

    A redirect of URL served before goes with it, so a connection reads DATA too.
    """
    urls_file = web / "urls.json"
    urls = json.loads(urls_file.read_text()) if urls_file.exists() else {}
    name = urls.setdefault(url, f"response-{len(urls)}")
    (web / name).write_bytes(data)
    urls_file.write_text(json.dumps(urls, indent=2))
    redirect(web, url, None)


def archives(tag: str, assets: list[str], *, binary: bool = False) -> dict[str, tuple[str, bytes]]:
    """Make each of ASSETS, whose contents are its name and TAG, after bytes that no UTF-8 text
    holds when BINARY is set, as an archive's do. Print each one's digest."""
    made = {}
    for asset in assets:
        data = (b"\x1f\x8b\xff" if binary else b"") + f"{asset} at {tag}\n".encode()
        made[asset] = (hashlib.sha256(data).hexdigest(), data)
        print(f"{made[asset][0]}  {asset}")
    return made


def github(args: argparse.Namespace) -> None:
    web, base = args.web, f"https://github.com/{args.repo}/releases/download/{args.tag}"
    # --bytes-of TAG serves the archives release TAG holds, as a release republishing them does.
    made = archives(args.bytes_of or args.tag, args.assets, binary=args.binary)
    if args.copy:
        new, old = args.copy
        made[new] = made[old]
        print(f"{made[new][0]}  {new}")
    if args.signed:
        # Each archive's signature and certificate, as the stand-in cosign reads them: the
        # SHA-256 of the archive signed, or of other bytes for --forged, and the signer's identity
        # with the repository whose run it signed in.
        cert = f"{args.signed}\n{args.run_of or args.repo}\n".encode()
        for asset, (digest, _) in list(made.items()):
            signed = (
                hashlib.sha256(b"other bytes\n").hexdigest() if asset == args.forged else digest
            )
            for kind, data in ((".sig", signed.encode()), (".cert", cert)):
                made[asset + kind] = (hashlib.sha256(data).hexdigest(), data)
    records = [release_asset(args, f"{base}/{asset}", asset, *made[asset]) for asset in made]
    if args.twice:
        other = f"{base}/other/{args.twice}"
        records.append({"name": args.twice, "digest": None, "browser_download_url": other})
    if args.checksums:
        serve(web, f"{base}/{args.checksums}", checksums(args, made))
        records.append(
            {
                "name": args.checksums,
                "digest": None,
                "browser_download_url": f"{base}/{args.checksums}",
            }
        )
    api = f"https://api.github.com/repos/{args.repo}/releases/tags/{args.tag}"
    serve(web, api, json.dumps({"assets": records}).encode())


def release_asset(
    args: argparse.Namespace, url: str, asset: str, digest: str, data: bytes
) -> dict[str, str | None]:
    """Serve ASSET, whose contents are DATA, at URL, and return GitHub's record of it."""
    served = data + b"tampered\n" if asset == args.tamper else data
    serve(args.web, url, served)
    if asset == args.redirect:
        # GitHub answers a release download with a redirect to the host that holds the file.
        target = f"https://release-assets.githubusercontent.com/{args.repo}/{args.tag}/{asset}"
        serve(args.web, target, served)
        redirect(args.web, url, target)
    recorded = "0" * 64 if asset == args.misrecord else digest
    return {
        "name": asset,
        "digest": None if args.no_digest else f"sha256:{recorded}",
        "browser_download_url": url,
    }


def checksums(args: argparse.Namespace, made: dict[str, tuple[str, bytes]]) -> bytes:
    """Return the checksums file that lists each of MADE, as ARGS change it."""
    rows = []
    for asset, (digest, _) in made.items():
        if asset == args.conflict:
            rows.append(f"{'A' * 64}  {asset}\n")
        rows.append(f"{digest.upper() if asset == args.capitals else digest}  {asset}\n")
    return "".join(rows).encode()


def redirect(web: Path, url: str, target: str | None) -> None:
    """Have URL redirect to TARGET in a run whose connections alone are stood in for.

    A TARGET of None leaves URL redirecting nowhere.
    """
    redirects_file = web / "redirects.json"
    redirects = json.loads(redirects_file.read_text()) if redirects_file.exists() else {}
    if target is None:
        redirects.pop(url, None)
    else:
        redirects[url] = target
    redirects_file.write_text(json.dumps(redirects, indent=2))


def served_routes(web: Path, urls: dict[str, str]) -> dict[str, Route]:
    """Return the routes that answer each URL WEB serves, its redirects included."""
    routes: dict[str, Route] = {
        served: (200, None, (web / name).read_bytes()) for served, name in urls.items()
    }
    redirects_file = web / "redirects.json"
    if redirects_file.exists():
        for source, target in json.loads(redirects_file.read_text()).items():
            routes[source] = (302, target, b"")
    return routes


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


def interrupted_write(write: Callable[[Path, Path, str], None], target: Path | None):
    """Return WRITE, the script's write_beside(), interrupting as Ctrl-C can the moment after it
    wrote the new text of the file TARGET beside it, before its caller goes on. Only a write that
    returned is interrupted: one that failed raises its own error. A TARGET of None is WRITE."""
    if target is None:
        return write

    def write_then_interrupt(current: Path, new: Path, text: str) -> None:
        write(current, new, text)
        if current.resolve() == target:
            raise KeyboardInterrupt

    return write_then_interrupt


def refused_unlink(path: Path, *, missing_ok: bool = False) -> None:
    """Stand in for Path.unlink: fail with EPERM, as a directory one cannot write does."""
    del missing_ok
    raise PermissionError(errno.EPERM, os.strerror(errno.EPERM), str(path))


def interrupted_unlink(path: Path, *, missing_ok: bool = False) -> None:
    """Stand in for Path.unlink: interrupt the run as Ctrl-C does, during any removal."""
    del path, missing_ok
    raise KeyboardInterrupt


def refusing_stat(refused: set[str]):
    """Return os.stat and os.lstat, failing with EACCES for each path REFUSED names, as in a
    directory one can no longer search. Every look at such a path fails, whichever of the two
    the script's pathlib calls, and its own handling of the error is what the script sees."""
    real_stat, real_lstat = os.stat, os.lstat

    def refuse(path: int | PathArg) -> None:
        if not isinstance(path, int) and os.fspath(path) in refused:
            raise PermissionError(errno.EACCES, os.strerror(errno.EACCES), os.fspath(path))

    def stat(
        path: int | PathArg, *, dir_fd: int | None = None, follow_symlinks: bool = True
    ) -> os.stat_result:
        refuse(path)
        return real_stat(path, dir_fd=dir_fd, follow_symlinks=follow_symlinks)

    def lstat(path: PathArg, *, dir_fd: int | None = None) -> os.stat_result:
        refuse(path)
        return real_lstat(path, dir_fd=dir_fd)

    return stat, lstat


@contextlib.contextmanager
def no_network(web: Path | None) -> Generator[None, None, None]:
    """Let nothing leave the machine: each connection and each name lookup fails.

    Each is noted in WEB/requests.log when WEB is given, so an example sees any that would
    leave. A lookup fails before the connection it is for, so it is noted too.
    """

    def note(line: str) -> None:
        if web is not None:
            with (web / "requests.log").open("a") as log:
                log.write(line + "\n")

    def connect(_socket: socket.socket, address: object) -> None:
        note(f"connect {address}")
        raise OSError(errno.ENETUNREACH, "offline.py lets no connection leave the machine")

    def getaddrinfo(host: object, *_args: object, **_options: object) -> NoReturn:
        note(f"lookup {host}")
        raise socket.gaierror(socket.EAI_NONAME, "offline.py looks up no name")

    with (
        mock.patch.object(socket.socket, "connect", connect),
        mock.patch.object(socket, "getaddrinfo", getaddrinfo),
    ):
        yield


def change(path: Path, how: str) -> None:
    """Change PATH as another run or an editor could: --crlf-on-fetch ends each of its lines in
    CRLF, leaving one that ends so already as it is, and --change-on-fetch adds a line."""
    if how == "--crlf-on-fetch":
        path.write_bytes(path.read_bytes().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n"))
        return
    with path.open("a", encoding="utf-8") as file:
        file.write("# changed by another run\n")


@dataclass
class Switches:
    """What the switches of offline.py run change in the run."""

    refused: dict[Path, int] = field(default_factory=dict)
    interrupted: dict[Path, str] = field(default_factory=dict)
    changed: dict[Path, str] = field(default_factory=dict)
    occupied: list[Path] = field(default_factory=list)
    unsearchable: list[Path] = field(default_factory=list)
    refuse_unlink: bool = False
    interrupt_unlink: bool = False
    windows_newlines: bool = False
    connections: bool = False
    interrupt_staged: Path | None = None
    cosign_timeout: float | None = None


def parse_switches(argv: list[str]) -> tuple[Switches, list[str]]:
    """Return the switches of offline.py run ARGV starts with, and the arguments after them."""
    found = Switches()
    while argv and argv[0] in RUN_OPTIONS:
        option, argv = argv[0], argv[1:]
        if option in {
            "--refuse-unlink",
            "--interrupt-unlink",
            "--windows-newlines",
            "--connections",
        }:
            setattr(found, option.removeprefix("--").replace("-", "_"), True)
            continue
        if option == "--cosign-timeout":
            found.cosign_timeout, argv = float(argv[0]), argv[1:]
            continue
        given, argv = Path(argv[0]), argv[1:]
        path = given.resolve()
        if option == "--refuse-replace":
            found.refused[path], argv = int(argv[0]), argv[1:]
        elif option in {"--interrupt-replace", "--interrupt-after-replace"}:
            found.interrupted[path] = "after" if "after" in option else "before"
        elif option == "--interrupt-staged":
            found.interrupt_staged = path
        elif option in {"--occupied", "--unsearchable"}:
            getattr(found, option.removeprefix("--")).append(given)
        else:
            found.changed[path] = option
    return found, argv


def windows_newlines(original: Callable[..., object]) -> Callable[..., object]:
    """Return ORIGINAL, Path.open, as Python has it on Windows.

    A file opened for writing in text mode with no newline argument has each LF written as CRLF.
    The arguments after BUFFERING are passed by keyword, as pathlib and the script pass them.
    """

    def opened(self: Path, mode: str = "r", buffering: int = -1, **options: object) -> object:
        """Open SELF as ORIGINAL does, but write a text file's LF as CRLF given no newline."""
        if "b" not in mode and options.get("newline") is None and set(mode) & set("wxa+"):
            options["newline"] = "\r\n"
        return original(self, mode, buffering, **options)

    return opened


def run(web: Path, argv: list[str]) -> int:
    module = load()
    urls = json.loads((web / "urls.json").read_text()) if (web / "urls.json").exists() else {}
    switches, argv = parse_switches(argv)
    for path in switches.occupied:
        module.beside(path).write_text("not this run's\n", encoding="utf-8")
    # The script's paths are as --root gives them: each file beside is refused in either form.
    hidden = {
        os.fspath(module.beside(form))
        for path in switches.unsearchable
        for form in (path, path.resolve())
    }

    def first_fetch() -> None:
        for path, how in switches.changed.items():
            change(path, how)
        switches.changed.clear()

    def fetch(requested: str) -> bytes:
        with (web / "requests.log").open("a") as log:
            log.write(requested + "\n")
        first_fetch()
        if requested not in urls:
            msg = f"could not fetch {requested}: HTTP 404 Not Found"
            raise module.UpdateError(msg)
        return (web / urls[requested]).read_bytes()

    if switches.connections:
        stand_in_connections(served_routes(web, urls), first_fetch)
    else:
        vars(module)["fetch"] = fetch
    if switches.cosign_timeout is not None:
        # The script runs cosign through release_records, which it imports beside it.
        vars(sys.modules["release_records"])["COSIGN_TIMEOUT_SECONDS"] = switches.cosign_timeout
    unlink = refused_unlink if switches.refuse_unlink else Path.unlink
    if switches.interrupt_unlink:
        unlink = interrupted_unlink
    stat, lstat = refusing_stat(hidden)
    with (
        mock.patch.object(os, "replace", refusing_replace(switches.refused, switches.interrupted)),
        mock.patch.object(Path, "unlink", unlink),
        mock.patch.object(
            Path, "open", windows_newlines(Path.open) if switches.windows_newlines else Path.open
        ),
        mock.patch.object(os, "stat", stat),
        mock.patch.object(os, "lstat", lstat),
        mock.patch.object(
            module,
            "write_beside",
            interrupted_write(module.write_beside, switches.interrupt_staged),
        ),
        no_network(web),
    ):
        return module.main(argv)


def recheck() -> int:
    module = load()
    archive, name = b"archive\n", "archive.tar.gz"
    fetched: list[str] = []

    def fetch(requested: str) -> bytes:
        fetched.append(requested)
        return archive

    vars(module)["fetch"] = fetch
    updater = module.Updater({})
    updater.version, updater.urls = "2", {name: f"https://example.test/{name}"}
    status = 0
    try:
        for digest in (hashlib.sha256(archive).hexdigest(), "0" * 64):
            updater.digests = {name: digest}
            updater.digest(name, set(), "1")
    except module.UpdateError as error:
        print(error)
        status = 1
    print(f"downloads: {len(fetched)}")
    return status


class Response:
    """Stands in for an HTTPResponse: a status, a Location header and a body."""

    def __init__(self, status: int, location: str | None, body: bytes | None) -> None:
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
        return self.body


def route_key(url: str) -> tuple[str, int, str]:
    """Return the host, port and request target a request for URL goes to: the host in lowercase,
    HTTPS's port where URL names none, as the script's connect() reads it, and the path, or /,
    with the query."""
    parts = urllib.parse.urlsplit(url)
    port = http.client.HTTPS_PORT if parts.port is None else parts.port
    target = (parts.path or "/") + (f"?{parts.query}" if parts.query else "")
    return parts.hostname or "", port, target


def stand_in_connections(
    routes: dict[str, Route], on_request: Callable[[], None] = lambda: None
) -> None:
    """Replace HTTPSConnection with one that answers from ROUTES, so fetch() reaches no network.

    fetch() follows redirects itself, so its redirect handling, the token it sends to each host
    included, is tested only through its own code; serving whole URLs, as run does, skips it.
    A route answers each request that goes to the host, port and target its URL names, however
    the URL writes them. Each request calls ON_REQUEST first.
    """
    keyed = {route_key(url): route for url, route in routes.items()}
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
            self.host, self.port, self.target, self.sent = connection.host, connection.port, "", b""

        def request(self, method: str, target: str, headers: dict[str, str]) -> None:
            """Print the request, with whether it carries a token.

            The request line is encoded as http.client encodes it, so one it cannot send fails
            the same way.
            """
            on_request()
            self.sent = f"{method} {target} HTTP/1.1".encode("ascii")
            token = "with" if "Authorization" in headers else "without"
            print(f"{method} {self.host} port {self.port} {token} a token")
            self.target = target

        def getresponse(self) -> Response:
            """Answer from ROUTES, or 404."""
            return Response(*keyed.get((self.host, self.port, self.target), (404, None, b"")))

        def close(self) -> None:
            """Close nothing: no connection was opened."""

    http.client.__dict__["HTTPSConnection"] = Connection


def served(argv: list[str]) -> int:
    """offline.py served WEB URL."""
    web = Path(argv[0])
    print(web / json.loads((web / "urls.json").read_text())[argv[1]])
    return 0


def headers(argv: list[str]) -> int:
    """offline.py headers URL."""
    for name, value in load().headers(argv[0]).items():
        print(f"{name}: {value}")
    return 0


def fetch_url(argv: list[str]) -> int:
    """offline.py fetch URL [ROUTES]."""
    module = load()
    routes = json.loads(Path(argv[1]).read_text()) if len(argv) > 1 else {}
    stand_in_connections(
        {
            url: (status, location, None if body is None else body.encode())
            for url, (status, location, body) in routes.items()
        }
    )
    try:
        body = module.fetch(argv[0])
    except module.UpdateError as error:
        print(error)
        return 1
    print(body.decode())
    return 0


def unnamed(argv: list[str]) -> int:
    """offline.py unnamed WEB TOOL."""
    module = load()
    web, name = Path(argv[0]), argv[1]
    vars(module)["TOOLS"] = tuple(
        replace(tool, pins=tuple(p for p in tool.pins if not isinstance(p, module.Named)))
        if tool.name == name
        else tool
        for tool in module.TOOLS
    )
    with no_network(web):
        return module.main(["--list", name])


def cosign(argv: list[str]) -> int:
    """offline.py cosign WEB verify-blob ...: stand in for cosign, as the examples' PATH has it.

    Each call appends the identity, repository and issuer it is asked for to WEB/cosign.log. It
    accepts the blob when the signature is its SHA-256 and the certificate names that identity in
    a run of that repository, issued by GitHub Actions, as offline.py github --signed serves them,
    and otherwise fails as cosign does. A GitHub token in its environment fails it too: the
    script is to keep its tokens for api.github.com.
    """
    web, parser = Path(argv[0]), argparse.ArgumentParser(prog="cosign")
    parser.add_argument("command", choices=["verify-blob"])
    for option in (
        "--signature",
        "--certificate",
        "--certificate-identity",
        "--certificate-github-workflow-repository",
        "--certificate-oidc-issuer",
    ):
        parser.add_argument(option, required=True)
    parser.add_argument("blob", type=Path)
    args = parser.parse_args(argv[1:])
    identity, repo = args.certificate_identity, args.certificate_github_workflow_repository
    with (web / "cosign.log").open("a") as log:
        log.write(f"{identity} {repo} {args.certificate_oidc_issuer}\n")
    if tokens := sorted({"GH_TOKEN", "GITHUB_TOKEN"} & os.environ.keys()):
        print(f"Error: the stand-in cosign was given {' and '.join(tokens)}", file=sys.stderr)
        return 1
    if Path(args.signature).read_text() != hashlib.sha256(args.blob.read_bytes()).hexdigest():
        print("Error: invalid signature when validating ASN.1 encoded signature", file=sys.stderr)
        return 1
    certified, run_of = Path(args.certificate).read_text().splitlines()
    issuer = "https://token.actions.githubusercontent.com"
    if (certified, args.certificate_oidc_issuer) != (identity, issuer):
        print(
            "Error: none of the expected identities matched what was in the certificate",
            file=sys.stderr,
        )
        return 1
    if run_of != repo:
        print(
            "Error: expected GitHub Workflow Repository not found in certificate", file=sys.stderr
        )
        return 1
    print("Verified OK", file=sys.stderr)
    return 0


def main() -> int:
    commands = {
        "run": lambda argv: run(Path(argv[0]), argv[1:]),
        "served": served,
        "recheck": lambda _argv: recheck(),
        "headers": headers,
        "fetch": fetch_url,
        "unnamed": unnamed,
        "cosign": cosign,
    }
    # No command lets a connection or a name lookup leave the machine; run and unnamed also note
    # each one in WEB/requests.log.
    with no_network(None):
        if sys.argv[1] in commands:
            return commands[sys.argv[1]](sys.argv[2:])
        return serve_release()


def serve_release() -> int:
    """offline.py github ... and offline.py url ...: serve a release under WEB."""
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
    release.add_argument("--capitals")
    release.add_argument("--binary", action="store_true")
    release.add_argument("--redirect")
    release.add_argument("--twice")
    release.add_argument("--copy", nargs=2, metavar=("NEW", "OLD"))
    release.add_argument("--signed")
    release.add_argument("--forged")
    release.add_argument("--run-of")
    release.add_argument("--bytes-of")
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
