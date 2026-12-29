"""Per-action validation spec — the single source of the input -> check mapping.

This is hand-maintained (BUILD-TIME ONLY). ``generate.py`` reads it together with the
``kit`` package and emits a self-contained ``<action>/validate.py`` for each action.

Shape::

    SPECS[action] = {
        "required": [<input names that must be non-empty>],
        "checks":   {<input name>: "<kit check type>"},
        # only for actions that read a tool version from a repository file:
        "detected_version": "<kit.versions is_detected_* rule>",
    }

Rules for editing:

*   ``checks`` keys are the action's input names *exactly* as declared in its
    ``action.yml`` (the runner derives the ``INPUT_<UPPER_SNAKE>`` env var from them).
    Input names are kebab-case. A deprecated snake_case name is left out: it shares its
    successor's env var, which ``action.yml`` sets from whichever of the two the caller gave.
*   each check value must be a type defined in the ``kit`` package (``kit.CHECKS``);
    ``tests/test_spec.py`` fails if a value is unknown or an action's inputs and its
    spec drift apart.
*   a credential input must use a check type in ``kit.MASKED_CHECKS``: that type is what
    makes its validator mask the value in the job's logs. Write it as ``GITHUB_CREDENTIAL`` or
    ``OPAQUE_CREDENTIAL``, defined below, not as a string.
*   ``detected_version`` adds a ``--detected-version VALUE`` mode to the generated
    validator; ``tests/test_spec.py`` fails unless the action calls it exactly when set.
*   after editing, run ``make update-validators`` to regenerate every ``validate.py``.
"""

from __future__ import annotations

from typing import TypedDict


class _InputSpec(TypedDict):
    """Which inputs are required and how each is checked."""

    required: list[str]
    checks: dict[str, str]


class ActionSpec(_InputSpec, total=False):
    """Validation spec for one action."""

    detected_version: str


# The credential check types, as names: Codacy's Bandit reads a string literal under a token-named
# key as a hardcoded password.
GITHUB_CREDENTIAL = "github_token"
OPAQUE_CREDENTIAL = "opaque_token"

SPECS: dict[str, ActionSpec] = {
    "ansible-lint-fix": {
        "required": [],
        "checks": {
            "email": "email",
            "max-retries": "numeric_range_1_10",
            "token": GITHUB_CREDENTIAL,
            "username": "username",
        },
    },
    "biome-lint": {
        "required": [],
        "checks": {
            "email": "email",
            "fail-on-error": "boolean",
            "max-retries": "numeric_range_1_10",
            "mode": "mode_enum",
            "token": GITHUB_CREDENTIAL,
            "username": "username",
        },
    },
    "codeql-analysis": {
        "required": ["language"],
        "checks": {
            "build-mode": "codeql_build_mode",
            "category": "category_format",
            "checkout-ref": "branch_name",
            "config": "codeql_config",
            "config-file": "file_path",
            "language": "codeql_language",
            "output": "output_path",
            "packs": "codeql_packs",
            "queries": "codeql_queries",
            "ram": "numeric_range_256_32768",
            "skip-queries": "boolean",
            "source-root": "file_path",
            "threads": "numeric_range_1_128",
            "token": GITHUB_CREDENTIAL,
            "upload-results": "boolean",
            "working-directory": "file_path",
        },
    },
    "compress-images": {
        "required": [],
        "checks": {
            "email": "email",
            "ignore-paths": "path_list",
            "image-quality": "numeric_range_1_100",
            "png-quality": "numeric_range_1_100",
            "token": GITHUB_CREDENTIAL,
            "username": "username",
            "working-directory": "file_path",
        },
    },
    "csharp-build": {
        "required": [],
        "checks": {
            "dotnet-version": "dotnet_version",
            "max-retries": "numeric_range_1_10",
            "project": "dotnet_project",
            "token": GITHUB_CREDENTIAL,
        },
        "detected_version": "is_detected_dotnet_version",
    },
    "csharp-lint-check": {
        "required": [],
        "checks": {
            "dotnet-version": "dotnet_version",
            "project": "dotnet_project",
            "token": GITHUB_CREDENTIAL,
        },
        "detected_version": "is_detected_dotnet_version",
    },
    "csharp-publish": {
        "required": ["namespace"],
        "checks": {
            "dotnet-version": "dotnet_version",
            "max-retries": "numeric_range_1_10",
            "namespace": "namespace_with_lookahead",
            "project": "dotnet_project",
            "token": GITHUB_CREDENTIAL,
        },
        "detected_version": "is_detected_dotnet_version",
    },
    "docker-build": {
        "required": ["tag"],
        "checks": {
            "architectures": "docker_architectures",
            "auto-detect-platforms": "boolean",
            "build-args": "comma_key_value_list",
            "build-contexts": "docker_build_contexts",
            "buildkit-version": "docker_image_version",
            "buildx-version": "semantic_version",
            "cache-export": "cache_config",
            "cache-from": "cache_config",
            "cache-import": "cache_config",
            "cache-mode": "cache_mode",
            "context": "docker_local_path",
            "dockerfile": "docker_local_path",
            "dry-run": "boolean",
            "image-name": "docker_image_name",
            "max-retries": "numeric_range_1_10",
            "network": "network_mode",
            "platform-build-args": "docker_platform_build_args",
            "push": "boolean",
            "sbom-format": "sbom_format",
            "scan-image": "boolean",
            "secrets": "docker_secrets",
            "sign-image": "boolean",
            "tag": "docker_tag",
            "token": GITHUB_CREDENTIAL,
            "verbose": "boolean",
        },
    },
    "docker-publish": {
        "required": [],
        "checks": {
            "build-args": "key_value_list",
            "context": "docker_local_path",
            "dockerfile": "docker_local_path",
            "dockerhub-token": OPAQUE_CREDENTIAL,
            "dockerhub-username": "username",
            "image-name": "docker_image_name",
            "platforms": "docker_architectures",
            "push": "boolean",
            "registry": "registry_enum",
            "tags": "docker_tag_list",
            "token": GITHUB_CREDENTIAL,
        },
    },
    "eslint-lint": {
        "required": [],
        "checks": {
            "cache": "boolean",
            "config-file": "file_path",
            "email": "email",
            "eslint-version": "semantic_version",
            "fail-on-error": "boolean",
            "file-extensions": "file_extensions",
            "max-retries": "numeric_range_1_10",
            "max-warnings": "numeric_range_0_10000",
            "mode": "mode_enum",
            "report-format": "report_format",
            "token": GITHUB_CREDENTIAL,
            "username": "username",
            "working-directory": "file_path",
        },
    },
    "go-build": {
        "required": [],
        "checks": {
            "destination": "file_path",
            "go-version": "go_version",
            "max-retries": "numeric_range_1_10",
            "token": GITHUB_CREDENTIAL,
        },
        "detected_version": "is_detected_version",
    },
    "go-lint": {
        "required": [],
        "checks": {
            "cache": "boolean",
            "config-file": "file_path",
            "disable-all": "boolean",
            "disable-linters": "linter_list",
            "enable-linters": "linter_list",
            "fail-on-error": "boolean",
            "go-version": "go_version",
            "golangci-lint-version": "golangci_lint_version",
            "max-retries": "numeric_range_1_10",
            "only-new-issues": "boolean",
            "report-format": "golangci_report_format",
            "timeout": "timeout_with_unit",
            "token": GITHUB_CREDENTIAL,
            "working-directory": "file_path",
        },
    },
    "language-version-detect": {
        "required": ["language"],
        "checks": {
            "default-version": "no_prefix_version",
            "language": "language_enum",
            "token": GITHUB_CREDENTIAL,
        },
        "detected_version": "is_detected_version",
    },
    "npm-publish": {
        "required": ["npm-token"],
        "checks": {
            "npm-token": OPAQUE_CREDENTIAL,
            "package-version": "strict_semantic_version",
            "registry-url": "registry_url",
            "scope": "scope",
            "token": GITHUB_CREDENTIAL,
        },
    },
    "npm-semantic-release": {
        "required": ["npm-token"],
        "checks": {
            "extra-plugins": "npm_spec_list",
            "github-token": GITHUB_CREDENTIAL,
            "node-version": "node_version",
            "npm-token": OPAQUE_CREDENTIAL,
            "registry-url": "registry_url",
            "scope": "scope",
        },
    },
    "php-tests": {
        "required": [],
        "checks": {
            "composer-args": "composer_args",
            "coverage": "coverage_driver",
            "email": "email",
            "extensions": "php_extensions",
            "framework": "framework_mode",
            "max-retries": "numeric_range_1_10",
            "php-version": "semantic_version",
            "token": GITHUB_CREDENTIAL,
            "username": "username",
        },
        "detected_version": "is_detected_version",
    },
    "pr-lint": {
        "required": [],
        "checks": {
            "token": GITHUB_CREDENTIAL,
        },
        "detected_version": "is_detected_version",
    },
    "pre-commit": {
        "required": [],
        "checks": {
            "base-branch": "branch_name",
            "commit-email": "email",
            "commit-user": "git_author_name",
            "pre-commit-config": "file_path",
            "token": GITHUB_CREDENTIAL,
        },
    },
    "prettier-lint": {
        "required": [],
        "checks": {
            "cache": "boolean",
            "config-file": "file_path",
            "email": "email",
            "fail-on-error": "boolean",
            "file-pattern": "path_list",
            "ignore-file": "file_path",
            "max-retries": "numeric_range_1_10",
            "mode": "mode_enum",
            "plugins": "plugin_list",
            "prettier-version": "semantic_version",
            "token": GITHUB_CREDENTIAL,
            "username": "username",
            "working-directory": "file_path",
        },
    },
    "python-lint-fix": {
        "required": [],
        "checks": {
            "autopep8-version": "semantic_version",
            "email": "email",
            "fail-on-error": "boolean",
            "flake8-version": "semantic_version",
            "max-retries": "numeric_range_1_10",
            "python-version": "python_version",
            "token": GITHUB_CREDENTIAL,
            "username": "username",
            "working-directory": "file_path",
        },
        "detected_version": "is_detected_version",
    },
    "release-monthly": {
        "required": [],
        "checks": {
            "dry-run": "boolean",
            "prefix": "prefix",
            "token": GITHUB_CREDENTIAL,
        },
    },
    "security-scan": {
        "required": [],
        "checks": {
            "actionlint-enabled": "boolean",
            "arbitre-profile": "arbitre_profile",
            "gitleaks-config": "file_path",
            "gitleaks-license": OPAQUE_CREDENTIAL,
            "jactionlint-profile": "arbitre_profile",
            "token": GITHUB_CREDENTIAL,
            "trivy-scanners": "scanner_list",
            "trivy-severity": "severity_enum",
            "trivy-timeout": "timeout_with_unit",
        },
    },
    "stale": {
        "required": [],
        "checks": {
            "days-before-close": "positive_integer",
            "days-before-stale": "positive_integer",
            "token": GITHUB_CREDENTIAL,
        },
    },
    "sync-labels": {
        "required": [],
        "checks": {
            "labels": "file_path",
            "prune": "boolean",
            "repository": "repository_list",
            "token": GITHUB_CREDENTIAL,
        },
    },
    "terraform-lint-fix": {
        "required": [],
        "checks": {
            "auto-fix": "boolean",
            "config-file": "file_path",
            "email": "email",
            "fail-on-error": "boolean",
            "format": "report_format",
            "max-retries": "numeric_range_1_10",
            "terraform-version": "terraform_version",
            "tflint-version": "tflint_version",
            "token": GITHUB_CREDENTIAL,
            "username": "username",
            "working-directory": "file_path",
        },
    },
}
