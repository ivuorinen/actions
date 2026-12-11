"""The release binaries whose SHA-256 digests the repository pins, and where it pins each.

_tools/update-tool-digests.py reads TOOLS to update each tool's digests with its version. A pin
that moves, or a new one, is an edit to TOOLS: --list, which the tests run, fails while a pin
is not where its entry finds it.
"""

from __future__ import annotations

from dataclasses import dataclass
import re

HEX64 = "[0-9a-f]{64}"
# A release version in a file name: digits and dots, so the separator after it, a hyphen in
# Bun's names, is never read as part of it. A prerelease or build-metadata version (1.0.0-rc.1,
# 1.0.0+build) could not be told from its key, so a version entry is a release, or the script
# refuses it: this, after a "v" (RELEASE) only where the release's tag is the version as
# written, since a tag such as v{version} adds its own.
FILE_VERSION = r"[0-9]+(?:\.[0-9]+)*"
RELEASE = rf"v?{FILE_VERSION}"


@dataclass(frozen=True)
class Version:
    """Where a tool's version is set: PATTERN's ``version`` group, matched once in PATH."""

    path: str
    pattern: str


@dataclass(frozen=True)
class GitHubRelease:
    """A release on GitHub, at the tag TAG names, and its checksums file, if it has one."""

    repo: str
    tag: str
    checksums: str | None


@dataclass(frozen=True)
class UrlRelease:
    """A release served elsewhere: its checksums file and each archive's URL."""

    checksums: str
    download: str


@dataclass(frozen=True)
class SumsFile:
    """The tool's lines in a sha256sum-format file of pins, such as an action's tools.sha256.

    LINE matches the file name on each of the tool's lines, its ``version`` group the version
    the line's digest is of and its ``key`` group the part the version does not change; LOCAL
    makes the name the line gives a key at a version, and ASSET the name of that archive in the
    release.
    """

    path: str
    line: str
    local: str
    asset: str


@dataclass(frozen=True)
class Inline:
    """One digest PATTERN's ``digest`` group finds in PATH, of the archive ASSET names."""

    path: str
    pattern: str
    asset: str


@dataclass(frozen=True)
class Block:
    """Digests on lines of their own, PATTERN's ``digests`` group, one per line.

    They are those of the release archives whose names SELECT matches, in the order of the
    release's checksums file. The group holds every line of the block, blank lines between them
    too, so a line that is not a digest fails rather than ending the block before it. The
    digests name no archive, so the release has to list FETCHED for each key of PLATFORMS,
    the archive the action fetches on each platform PLATFORMS pins another tool for.
    """

    path: str
    pattern: str
    select: str
    platforms: SumsFile
    fetched: str


@dataclass(frozen=True)
class Named:
    """A comment naming the version the digests in PATH are of: PATTERN's ``version`` group.

    Every file that pins an Inline or Block digest has one, since nothing else there records
    the version the digest was pinned for.
    """

    path: str
    pattern: str


Pin = SumsFile | Inline | Block | Named


@dataclass(frozen=True)
class Tool:
    """A release binary: where its version is set, where it is released and its pins."""

    name: str
    versions: tuple[Version, ...]
    release: GitHubRelease | UrlRelease
    pins: tuple[Pin, ...]


def env(path: str, name: str) -> Version:
    """Return the Version an env entry or Makefile variable NAME sets in PATH."""
    return Version(path, rf"^[ \t]*{name}(?:: | := )'?(?P<version>[^'\s]+)'?[ \t]*$")


def sums(path: str, prefix: str, separator: str, asset_prefix: str | None = None) -> SumsFile:
    """Return the SumsFile pins named PREFIX, the version, SEPARATOR and a key in PATH.

    The release names the archive the same, or ASSET_PREFIX and the key when given. A key is the
    platform the archive is for, starting with its operating system, so a prerelease after the
    version, as in bun-v1.0.0-rc.1-linux-x64.zip, is never read as part of the key.
    """
    p, s = re.escape(prefix), re.escape(separator)
    asset = "{local}" if asset_prefix is None else asset_prefix + "{key}"
    return SumsFile(
        path,
        rf"{p}(?P<version>{FILE_VERSION}){s}(?P<key>(?i:darwin|linux|macos|windows)[-_]\S+)",
        prefix + "{version}" + separator + "{key}",
        asset,
    )


BUN_ACTIONS = ("eslint-lint", "npm-publish", "npm-semantic-release", "pr-lint", "prettier-lint")
COMPOSER_ACTIONS = ("php-tests", "pr-lint")
SETUP_TEST_ENVIRONMENT = ".github/actions/setup-test-environment/action.yml"
# terraform-lint-fix runs on the platforms it pins Terraform for, and fetches TFLint on each.
TERRAFORM_PINS = sums("terraform-lint-fix/tools.sha256", "terraform_", "_")

TOOLS: tuple[Tool, ...] = (
    Tool(
        "trivy",
        (
            env("docker-build/action.yml", "TRIVY_VERSION"),
            env("security-scan/action.yml", "TRIVY_VERSION"),
        ),
        GitHubRelease("aquasecurity/trivy", "v{version}", "trivy_{version}_checksums.txt"),
        (
            sums("docker-build/tools.sha256", "trivy_", "_"),
            sums("security-scan/tools.sha256", "trivy_", "_"),
        ),
    ),
    Tool(
        "gitleaks",
        (env("security-scan/action.yml", "GITLEAKS_VERSION"),),
        GitHubRelease("gitleaks/gitleaks", "v{version}", "gitleaks_{version}_checksums.txt"),
        (sums("security-scan/tools.sha256", "gitleaks_", "_"),),
    ),
    Tool(
        "jactionlint",
        (env("security-scan/action.yml", "JACTIONLINT_VERSION"),),
        GitHubRelease("jdx/jactionlint", "v{version}", "jactionlint_{version}_checksums.txt"),
        (sums("security-scan/tools.sha256", "jactionlint_", "_"),),
    ),
    # Bun's archive names carry no version, so each action's name for one adds it.
    Tool(
        "bun",
        tuple(env(f"{action}/action.yml", "BUN_VERSION") for action in BUN_ACTIONS),
        GitHubRelease("oven-sh/bun", "bun-v{version}", "SHASUMS256.txt"),
        tuple(sums(f"{action}/tools.sha256", "bun-v", "-", "bun-") for action in BUN_ACTIONS),
    ),
    Tool(
        "terraform",
        (env("terraform-lint-fix/action.yml", "DEFAULT_TERRAFORM_VERSION"),),
        UrlRelease(
            "https://releases.hashicorp.com/terraform/{version}/terraform_{version}_SHA256SUMS",
            "https://releases.hashicorp.com/terraform/{version}/{asset}",
        ),
        (TERRAFORM_PINS,),
    ),
    Tool(
        "tflint",
        (env("terraform-lint-fix/action.yml", "DEFAULT_TFLINT_VERSION"),),
        GitHubRelease("terraform-linters/tflint", "{version}", "checksums.txt"),
        (
            Block(
                "terraform-lint-fix/action.yml",
                # A YAML block scalar: each line indented deeper than its key, and the blank
                # lines between them.
                r"^(?P<indent>[ \t]*)DEFAULT_TFLINT_SHA256: \|\n"
                r"(?P<digests>(?P=indent)[ \t]+\S.*\n(?:(?:[ \t]*\n)*(?P=indent)[ \t]+\S.*\n)*)",
                r"\.zip$",
                # setup-tflint fetches tflint_<os>_<arch>.zip, as Terraform's zips name them.
                TERRAFORM_PINS,
                "tflint_{key}",
            ),
            Named(
                "terraform-lint-fix/action.yml",
                r"The SHA-256 of every (?P<version>\S+) release zip",
            ),
        ),
    ),
    Tool(
        "composer",
        tuple(env(f"{action}/action.yml", "COMPOSER_TOOL_VERSION") for action in COMPOSER_ACTIONS),
        GitHubRelease("composer/composer", "{version}", None),
        tuple(
            pin
            for action in COMPOSER_ACTIONS
            for pin in (
                Inline(
                    f"{action}/action.yml",
                    rf"^[ \t]*COMPOSER_TOOL_SHA256: '(?P<digest>{HEX64})'$",
                    "composer.phar",
                ),
                Named(
                    f"{action}/action.yml",
                    r"The SHA-256 of composer\.phar (?P<version>\S+), as its GitHub release",
                ),
            )
        ),
    ),
    Tool(
        "composer-lts",
        tuple(env(f"{action}/action.yml", "COMPOSER_LTS_VERSION") for action in COMPOSER_ACTIONS),
        GitHubRelease("composer/composer", "{version}", None),
        tuple(
            pin
            for action in COMPOSER_ACTIONS
            for pin in (
                Inline(
                    f"{action}/action.yml",
                    rf"^[ \t]*COMPOSER_LTS_SHA256: '(?P<digest>{HEX64})'$",
                    "composer.phar",
                ),
                Named(
                    f"{action}/action.yml",
                    r"The SHA-256 of composer\.phar (?P<version>\S+), found and checked",
                ),
            )
        ),
    ),
    Tool(
        "trufflehog",
        (env(".github/actions/install-trufflehog/action.yml", "TRUFFLEHOG_VERSION"),),
        GitHubRelease(
            "trufflesecurity/trufflehog", "v{version}", "trufflehog_{version}_checksums.txt"
        ),
        (
            Inline(
                ".github/actions/install-trufflehog/action.yml",
                rf'x86_64\) EXPECTED_CHECKSUM="(?P<digest>{HEX64})"',
                "trufflehog_{version}_linux_amd64.tar.gz",
            ),
            Named(
                ".github/actions/install-trufflehog/action.yml",
                r"The SHA-256 below is of the TruffleHog (?P<version>\S+) archive\.",
            ),
        ),
    ),
    Tool(
        "shfmt",
        (env(SETUP_TEST_ENVIRONMENT, "SHFMT_VERSION"),),
        GitHubRelease("mvdan/sh", "v{version}", None),
        (
            *(
                Inline(
                    SETUP_TEST_ENVIRONMENT,
                    rf'SHFMT_ARCH="{arch}"; EXPECTED_CHECKSUM="(?P<digest>{HEX64})"',
                    "shfmt_v{version}_linux_" + arch,
                )
                for arch in ("amd64", "arm64")
            ),
            Named(
                SETUP_TEST_ENVIRONMENT,
                r"The SHA-256 values below are of the shfmt (?P<version>\S+) binaries\.",
            ),
        ),
    ),
    Tool(
        "act",
        (env(SETUP_TEST_ENVIRONMENT, "ACT_VERSION"),),
        GitHubRelease("nektos/act", "v{version}", "checksums.txt"),
        (
            *(
                Inline(
                    SETUP_TEST_ENVIRONMENT,
                    rf'ACT_ARCH="{arch}"; EXPECTED_CHECKSUM="(?P<digest>{HEX64})"',
                    f"act_Linux_{arch}.tar.gz",
                )
                for arch in ("x86_64", "arm64")
            ),
            Named(
                SETUP_TEST_ENVIRONMENT,
                r"The SHA-256 values below are of the act (?P<version>\S+) archives\.",
            ),
        ),
    ),
    Tool(
        "opengrep",
        (env(".github/workflows/security-suite.yml", "OPENGREP_VERSION"),),
        GitHubRelease("opengrep/opengrep", "{version}", None),
        (
            Inline(
                ".github/workflows/security-suite.yml",
                rf"^[ \t]*OPENGREP_SHA256: (?P<digest>{HEX64})$",
                "opengrep_manylinux_x86",
            ),
            Named(
                ".github/workflows/security-suite.yml",
                r"OPENGREP_SHA256 is the SHA-256 of the opengrep (?P<version>\S+) binary\.",
            ),
        ),
    ),
    Tool(
        "gh-action-readme",
        (env("Makefile", "GAR_VERSION"),),
        GitHubRelease("ivuorinen/gh-action-readme", "{version}", "checksums.txt"),
        (
            *(
                Inline(
                    "Makefile",
                    rf"^GAR_SHA256_{platform} := (?P<digest>{HEX64})$",
                    f"gh-action-readme_{platform}.tar.gz",
                )
                for platform in ("Linux_x86_64", "Linux_arm64", "Darwin_x86_64", "Darwin_arm64")
            ),
            Named(
                "Makefile",
                r"The digests below are of the gh-action-readme (?P<version>\S+) archives\.",
            ),
        ),
    ),
)
