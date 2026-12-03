# Security Policy

## Supported Versions

All actions in this repository are actively maintained. Security updates are applied to all actions as needed.

| Version | Supported          |
| ------- | ------------------ |
| Latest  | :white_check_mark: |

## Security Features

This repository implements multiple layers of security controls to protect against common vulnerabilities:

### 1. Script Injection Prevention

**Status**: ✅ Implemented across all actions

All shell scripts use environment variables instead of direct `${{ inputs.* }}` interpolation to prevent command injection attacks.

**Before** (vulnerable):

```yaml
run: |
  version="${{ inputs.version }}"
  echo "Version: $version"
```

**After** (secure):

```yaml
env:
  VERSION: ${{ inputs.version }}
run: |
  version="$VERSION"
  echo "Version: $version"
```

### 2. Secret Masking

Every action masks its credential inputs. Each action's generated `validate.py` registers those values with
`::add-mask::` before it runs any check, so log output from that point on shows `***` instead of the value. An input
counts as a credential when its check type in `_validation/spec.py` is listed in `MASKED_CHECKS` in
`_validation/kit/__init__.py`.

**Limit**: the runner prints an action's `with:` values, and each step's `with:` and `env:` values, before that step
starts. A value the runner does not already treat as a secret is visible in those lines, and an action cannot prevent
that. The runner masks `secrets.*` and `github.token` from the start. Mask any other credential in your own workflow,
in the step that creates it (see [Protect Secrets](#2-protect-secrets)).

### 3. SHA Pinning

All third-party actions are pinned to specific commit SHAs to prevent supply chain attacks:

```yaml
uses: actions/checkout@11bd71901bbe5b1630ceea73d27597364c9af683 # v4.2.2
```

### 4. Input Validation

**Status**: ✅ Centralized validation system

All actions use comprehensive input validation to prevent:

- Path traversal attacks
- Command injection patterns
- ReDoS (Regular Expression Denial of Service)
- Malformed version strings
- Invalid URLs and file paths

**Key validation patterns**:

- Version strings: Semantic versioning, CalVer, flexible formats
- File paths: Path traversal prevention, absolute path validation
- Tokens: Format validation, injection pattern detection
- Boolean values: Strict true/false validation
- URLs: Protocol validation, basic structure checks

### 5. Permissions Documentation

**Status**: ✅ All actions documented

Every action includes explicit permissions comments documenting required GitHub token permissions:

```yaml
# permissions:
#   - contents: write  # Required for creating releases
#   - packages: write  # Required for publishing packages
```

### 6. Third-Party Tools

- Third-party actions, such as `hashicorp/setup-terraform`, are pinned to a full commit SHA.
- security-scan runs Gitleaks, Trivy and jactionlint from their release archives.
- docker-build's image scan runs Trivy from its release archive.
- eslint-lint, npm-publish, npm-semantic-release, pr-lint and prettier-lint run Bun from its release archive, for a
  repository that uses Bun.
- terraform-lint-fix runs its pinned Terraform from the release archive. A version named in its `terraform-version`
  input comes through setup-terraform, which checks it against no digest, as the input's description says.
- An archive is installed only when its SHA-256 matches the digest pinned in the action's `tools.sha256`. A checksums
  file from the same release would be replaced along with the archive, so it is not used.
- docker-build and docker-publish use the runner's Docker Buildx and fail when it has none, because setup-buildx would
  otherwise download a release with no digest or signature check. A Buildx version named in docker-build's
  `buildx-version` input is downloaded that way, as its description says. Both run BuildKit from an image pinned by
  digest.

### 7. Workflow Commands in Logs

The runner reads a workflow command in a log line that starts with `::` after any white space, or that holds `##[`
anywhere, so a file name printed as it is could start one. biome-lint, compress-images and security-scan run no code
of the repository's that can write to the log, as Biome runs the repository's plugins only in a runtime with no output
of its own, and keep the repository's file names from starting one:

- biome-lint and security-scan print the output that names or quotes the repository's files through
  `fence_output.sh`, inside which the runner reads no workflow command.
- compress-images escapes each file name it prints, an error's message included, and prints what git says as the data
  of one workflow command.
- biome-lint fails the run, before Biome starts, when the repository holds a file or directory whose name could start
  a workflow command where git prints it: a name with `##[` or a line break, or one at the top of the repository
  starting with `::` after any white space.

**Limit**: each of these actions checks the repository out with actions/checkout, and git prints the repository's file
names and `.gitattributes` text as they are in some of its messages: a file it cannot convert to the
`working-tree-encoding` `.gitattributes` asks for, with the encoding's name, or an attribute name in a `.gitattributes`
that it does not take, with that file's path. No step runs before the checkout to stop that. biome-lint's fix mode
prints that `.gitattributes` text again, after the checkout has, when git-auto-commit-action looks for and stages the
fixed files, and, on a pull request, when it checks the pull request's branch out again. In an action that runs the
repository's code, such as its linter configuration or its build, that code can print any workflow command itself.

## Security Best Practices

When using these actions in your workflows:

### 1. Use Least Privilege

Only grant the minimum required permissions:

```yaml
permissions:
  contents: write # Only if creating commits/releases
  packages: write # Only if publishing packages
  security-events: write # Only if uploading SARIF reports
```

### 2. Protect Secrets

- Never log sensitive values
- Use GitHub Secrets for all credentials
- Avoid exposing secrets in error messages
- Mask any credential that does not come from GitHub Secrets in the step that creates it

```yaml
- name: Use Generated Credential
  run: |
    generated="$(fetch-credential)"
    # One mask per line, and the runner decodes % in command data, so encode it.
    printf '%s\n' "$generated" | tr '\r' '\n' | sed -E -e '/^[[:space:]]*$/d' -e 's/%/%25/g' -e 's/^/::add-mask::/'
    # Use the masked value in later commands
```

### 3. Validate Inputs

When calling actions, validate inputs match expected patterns:

```yaml
- uses: ./version-validator
  with:
    version: ${{ github.event.inputs.version }}
    validation-regex: '^[0-9]+\.[0-9]+\.[0-9]+$'
```

### 4. Pin Action Versions

Always use specific versions or commit SHAs:

```yaml
# Good: SHA-pinned
- uses: owner/action@abc123def456...

# Good: Specific version
- uses: owner/action@v1.2.3

# Bad: Mutable reference
- uses: owner/action@main
```

### 5. Review Action Code

Before using any action:

- Review the source code
- Check permissions requirements
- Verify input validation
- Examine shell script patterns
- Look for secret handling

## Reporting a Vulnerability

We take security vulnerabilities seriously. If you discover a security issue:

### Reporting Process

1. **DO NOT** open a public issue
2. **DO** report via GitHub Security Advisories (preferred):
   - Go to the repository's Security tab
   - Click "Report a vulnerability"
   - Create a private security advisory
3. **Alternatively**, email security concerns to the repository owner if GitHub Security Advisories are unavailable
4. **DO** include:
   - Description of the vulnerability
   - Steps to reproduce
   - Potential impact
   - Suggested fix (if available)

### What to Report

Report any security concerns including:

- Command injection vulnerabilities
- Path traversal issues
- Secret exposure in logs
- ReDoS vulnerabilities
- Unsafe input handling
- Supply chain security issues
- Privilege escalation risks

### Response Timeline

- **24 hours**: Initial response acknowledging receipt
- **7 days**: Assessment and severity classification
- **30 days**: Fix developed and tested (for confirmed vulnerabilities)
- **Public disclosure**: Coordinated after fix is released

### Security Updates

When security issues are fixed:

1. A patch is released
2. Affected actions are updated
3. Security advisory is published
4. Users are notified via GitHub Security Advisories

## Audit History

### Phase 1: Script Injection Prevention (2024)

- Converted every action to use environment variables
- Eliminated all direct `${{ inputs.* }}` usage in shell scripts
- Added comprehensive input validation
- Status: ✅ Complete

### Phase 2: Enhanced Security (2024-2025)

- Replaced custom Bun installation with official action
- Replaced custom Trivy installation with official action
- Added secret masking to the actions that handle credentials (including docker-publish)
- Migrated from custom common-cache to official actions/cache
- Status: ✅ Complete

### Phase 3: Documentation & Policy (2024)

- Added permissions comments to every action
- Created security policy (this document)
- Documented best practices
- Status: ✅ Complete

### Phase 4: Pinned Scanner Binaries (2026)

- security-scan replaced gitleaks-action, trivy-action and raven-actions/actionlint with release binaries checked
  against SHA-256 digests pinned in the repository
- On a pull request or merge group, the scanners read their configuration from the base branch
- docker-build's image scan replaced trivy-action with the same pinned Trivy release binary
- docker-build and docker-publish stopped downloading Buildx unverified, and docker-publish pins its BuildKit image by
  digest
- The actions that install with Bun replaced setup-bun, which Phase 2 adopted, with Bun's release zip checked against
  pinned digests, and terraform-lint-fix installs its pinned Terraform the same way
- Status: ✅ Complete

## Security Testing

All actions include:

- **Unit tests**: ShellSpec tests for action logic
- **Integration tests**: End-to-end workflow validation
- **Validation tests**: pytest tests for input validation
- **Security tests**: Command injection prevention tests

Run security tests:

```bash
make test
```

## Additional Resources

- [GitHub Actions Security Hardening](https://docs.github.com/en/actions/security-guides/security-hardening-for-github-actions)
- [OWASP Command Injection](https://owasp.org/www-community/attacks/Command_Injection)
- [CWE-78: OS Command Injection](https://cwe.mitre.org/data/definitions/78.html)
- [Supply Chain Security](https://slsa.dev/)

## License

This security policy is part of the repository and follows the same license.

## Contact

**For security vulnerabilities:**

- **Primary**: Create a private security advisory in the repository's Security tab
- **Fallback**: Email the repository owner if Security Advisories are unavailable

---

**Last Updated**: 2025-09-29
**Policy Version**: 1.0.0
