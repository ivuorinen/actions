"""What a release says about its archives: their digests, their URLs and their signatures.

_tools/update-tool-digests.py reads each release through these functions, passing its own
fetch(), so nothing here reaches the network but cosign.

A repository whose releases publish no checksums file but sign their assets, such as Opengrep's,
is in digest_pins.py's SIGNERS: a digest of its release changes only once cosign verify-blob
accepts the downloaded asset with the release's ASSET.sig and ASSET.cert, a certificate GitHub
Actions issued to the workflow SIGNERS names for the version, in a run of the release's own
repository: a reusable workflow's certificate names the workflow called, whichever repository
called it. cosign has to be on PATH for those tools, and it checks the signature against the
Sigstore transparency log, on the network. It runs without GH_TOKEN and GITHUB_TOKEN, which go to
api.github.com alone.
"""

from __future__ import annotations

from collections.abc import Callable
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from typing import NoReturn

from digest_pins import HEX64, SIGNERS, GitHubRelease, UrlRelease

API = "https://api.github.com"
# The OIDC issuer of GitHub Actions, whose certificate names the workflow that signed an asset.
ACTIONS_ISSUER = "https://token.actions.githubusercontent.com"
# cosign fetches Sigstore's trust root on its first run, then searches the transparency log.
COSIGN_TIMEOUT_SECONDS = 300
# The script's fetch(): a URL's body, or an UpdateError.
Fetch = Callable[[str], bytes]
# A signed release's repository, whose run has to have signed each asset, and the identity, the
# workflow at a ref, its certificate has to name.
Signer = tuple[str, str]


class UpdateError(Exception):
    """A pin, version or release that is not as the script needs it."""


def fail(msg: str) -> NoReturn:
    """Stop the run with an UpdateError, MSG saying what is not as the script needs it."""
    raise UpdateError(msg)


def parse_sums(data: bytes, source: str) -> dict[str, str]:
    """Return each file name's digest from the sha256sum-format file DATA, in its order.

    A digest in capitals is read as the same digest in lowercase. A name the file gives two
    different digests fails: which one the release means is unknown.
    """
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as error:
        msg = f"{source} is not UTF-8 text: {error}"
        raise UpdateError(msg) from error
    digests: dict[str, str] = {}
    for line in text.splitlines():
        if entry := re.fullmatch(rf"({HEX64})\s+\*?(?:\./)?(\S+)", line.strip(), re.IGNORECASE):
            name, digest = entry[2], entry[1].lower()
            if digests.setdefault(name, digest) != digest:
                fail(f"{source} gives {name} two digests: {digests[name]} and {digest}")
    if not digests:
        fail(f"{source} lists no SHA-256 digests")
    return digests


def github_assets(fetch: Fetch, repo: str, tag: str) -> tuple[dict[str, str], dict[str, str]]:
    """Return the SHA-256 GitHub records for each asset of REPO's release TAG, and their URLs.

    A record not in the shape of GitHub's release API fails as an UpdateError, not a traceback,
    as does one listing an asset twice, whose digest and URL could then come from two rows.
    """
    record = f"{API}/repos/{repo}/releases/tags/{tag}"
    try:
        assets = json.loads(fetch(record))["assets"]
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
        fail(f"{record} is not a GitHub release record: an asset's name or URL is not a string")
    if len(urls) != len(assets):
        fail(f"{record} is not a GitHub release record: it lists an asset more than once")
    return recorded, urls


def release_digests(
    fetch: Fetch, release: GitHubRelease | UrlRelease, version: str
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
    recorded, urls = github_assets(fetch, release.repo, tag)
    if release.checksums is None:
        return recorded, urls, set()
    name, at = release.checksums.format(version=version), f"{release.repo} {tag}"
    if name not in urls:
        fail(f"{at} has no {name}")
    digests = parse_sums(fetch(urls[name]), f"{at} {name}")
    for asset, digest in digests.items():
        if asset in recorded and recorded[asset] != digest:
            fail(f"{at}: {name} gives {asset} {digest}, GitHub records {recorded[asset]}")
    return digests, urls, {asset for asset in digests if asset not in recorded}


def signer_of(release: GitHubRelease | UrlRelease, version: str) -> Signer | None:
    """Return the Signer of RELEASE's assets at VERSION, or None for a release that signs none."""
    if isinstance(release, GitHubRelease) and release.repo in SIGNERS:
        return release.repo, SIGNERS[release.repo].format(version=version)
    return None


def check_signature(
    fetch: Fetch, urls: dict[str, str], signer: Signer | None, asset: str, data: bytes
) -> None:
    """Fail unless cosign accepts DATA, ASSET's download, as signed by SIGNER, if there is one.

    The signature and its certificate are the release's ASSET.sig and ASSET.cert, at their URLS.
    """
    if signer is None:
        return
    files = {"blob": data}
    for kind in ("sig", "cert"):
        if f"{asset}.{kind}" not in urls:
            fail(f"the release has no {asset}.{kind} to check {asset} with")
        files[kind] = fetch(urls[f"{asset}.{kind}"])
    run_cosign(files, signer, asset)


def run_cosign(files: dict[str, bytes], signer: Signer, asset: str) -> None:
    """Fail unless cosign verify-blob accepts FILES, ASSET's blob, sig and cert, as SIGNER's.

    cosign reads the three from a directory of their own, removed after the check.
    """
    repo, identity = signer
    cosign = shutil.which("cosign")
    if cosign is None:
        fail(f"cosign is required to check the signature of {asset}, and none is on PATH")
    with tempfile.TemporaryDirectory() as work:
        for kind, content in files.items():
            Path(work, kind).write_bytes(content)
        argv = [
            cosign,
            "verify-blob",
            "--signature",
            Path(work, "sig"),
            "--certificate",
            Path(work, "cert"),
        ]
        argv += [
            "--certificate-identity",
            identity,
            "--certificate-github-workflow-repository",
            repo,
        ]
        argv += ["--certificate-oidc-issuer", ACTIONS_ISSUER, Path(work, "blob")]
        tokenless = {
            name: value
            for name, value in os.environ.items()
            if name not in ("GH_TOKEN", "GITHUB_TOKEN")
        }
        try:
            checked = subprocess.run(
                argv,
                capture_output=True,
                text=True,
                errors="replace",
                env=tokenless,
                timeout=COSIGN_TIMEOUT_SECONDS,
                check=False,
            )
        except (OSError, subprocess.TimeoutExpired) as error:
            fail(f"cosign could not check the signature of {asset}: {error}")
    if checked.returncode != 0:
        said = checked.stderr.strip().splitlines() or [f"exit status {checked.returncode}"]
        fail(
            f"cosign does not accept {asset} as signed by {identity} in a run of {repo}: {said[-1]}"
        )
