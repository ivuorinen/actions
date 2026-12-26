# Security Policy

## Supported Versions

All actions in this repository are actively maintained. A security fix ships in the next release, and only the latest
release receives fixes.

| Version | Supported          |
| ------- | ------------------ |
| Latest  | :white_check_mark: |

## Security Features

This repository implements multiple layers of security controls to protect against common vulnerabilities:

### 1. Script Injection Prevention

**Status**: ✅ Implemented across all actions

All shell scripts use environment variables instead of direct `${{ inputs.* }}` interpolation to prevent command
injection attacks.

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

All third-party actions are pinned to a commit SHA (the commit's full 40-character hash), and a `docker://` image, such
as pr-lint's MegaLinter, to its digest, to prevent supply chain attacks:

```yaml
uses: actions/checkout@<40-character commit SHA> # <the release tag that commit carries>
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
- Tokens: a GitHub token's format is checked; any other token is refused only for white space or control characters,
  and reaches a shell only through an environment variable
- Boolean values: Strict true/false validation
- URLs: Protocol validation, basic structure checks

docker-build and docker-publish also follow the symlinks in each path the build reads, once the files exist, and refuse
one that resolves outside the workspace. A local cache path in docker-build's `cache-from`, `cache-import` or
`cache-export` may also resolve in `RUNNER_TEMP`, the job's scratch directory, which keeps it out of the build context.
Buildx opens fixed file names inside a local cache and an `oci-layout://` build context, so docker-build refuses either
when it exists but is not a directory, when a symlink is anywhere inside it, or when it, or a directory inside it,
cannot be read to check: listed, or searched to tell what each name in it is.

**Limit**: codeql-analysis checks only the text of `queries`, `packs`, `config-file`, `source-root` and
`working-directory`, not the files they name; only `output` is also checked on disk, for a symlink on its path. CodeQL
follows a symlink in a `queries` path, in `config-file` and in the source root, and resolves the query and pack paths
inside `config` and inside the configuration file itself.

### 5. Permissions Documentation

**Status**: ✅ All actions documented

Every action's `action.yml` has a `# permissions:` comment at the top that lists each GitHub token permission the
action needs and why, one line per permission, such as `#   - contents: write  # Required for creating releases`.

### 6. Third-Party Tools

- Third-party actions, such as `hashicorp/setup-terraform`, are pinned to a full commit SHA, and pr-lint's MegaLinter
  image to its digest.
- security-scan runs Gitleaks, Trivy and arbitre from their release archives.
- docker-build's image scan runs Trivy from its release archive.
- eslint-lint, npm-publish, npm-semantic-release, pr-lint and prettier-lint run Bun from its release archive, for a
  repository that uses Bun.
- eslint-lint, prettier-lint, biome-lint, compress-images and npm-semantic-release install their Node tools from their
  own `package-lock.json` with `npm ci --ignore-scripts`, which checks each package against the integrity hash its lock
  entry gives. A bundled package, such as those the npm CLI that `@semantic-release/npm` needs ships in its tarball,
  has no entry hash of its own: npm takes it from that tarball, which the bundling package's hash covers. No hash
  covers the rest of an entry, such as the dependencies it names, their ranges and its `bin` field, and npm ci takes
  those from the lock as they are. The tests check each lock's form, a bundled package's bundling package included,
  and run `npm ls` against the action's `package.json`, but a hand-edited entry can pass both, so a change to a lock,
  Renovate's and Dependabot's included, is reviewed as a change to the action's code. eslint-lint, prettier-lint and
  biome-lint run their tool from the file the tool's own `package.json` names, not from the link npm makes from the
  lock's `bin` field, and compress-images and npm-semantic-release load sharp, and semantic-release and `@actions/core`,
  from their install directory with a script of their own. eslint-lint and prettier-lint run the repository's own copy
  of their tool when it has one, and a version named in their `eslint-version` or `prettier-version` input installs
  from the registry without the lock, as the inputs' descriptions say. The plugins named in npm-semantic-release's
  `extra_plugins` install from the registry without the lock or their install scripts, into its install directory, as
  that input's description says.
- terraform-lint-fix checks the archives of its pinned Terraform and TFLint against the digests in its `mise.lock`. Any
  other version named in its `terraform-version` or `tflint-version` input is checked against no digest, as the inputs'
  descriptions say, and neither is a TFLint already in the runner's tool cache, which only a self-hosted runner keeps
  from an earlier job.
- An archive pinned in an action's `tools.sha256` is installed only when its SHA-256 matches the digest there. A
  checksums file from the same release would be replaced along with the archive, so no run reads it. Renovate takes a
  new digest from the release when it updates the version, and leaves the digest as it is while the version stays the
  same, so an archive replaced after its version was pinned fails to install.
- `make check-digests` asks GitHub for the SHA-256 it recorded when each release asset was uploaded, and fails when a
  pinned one is not among them, or not that of the asset `tools.sha256` names. It runs on every pull request, in a job
  the required Test Summary check depends on. It does not cover `mise.lock` or ShellSpec's digest.
- Opengrep, which the security suite runs, signs its release assets. The suite checks that signature on each run, with
  `cosign verify-blob`: it accepts only a binary signed by Opengrep's release workflow in a run of its own repository.
- docker-build and docker-publish use the runner's Docker Buildx and fail when it has none, because setup-buildx would
  otherwise download a release with no digest or signature check. A Buildx version named in docker-build's
  `buildx-version` input is downloaded that way, as its description says. Both run BuildKit from an image pinned by
  digest, unless docker-build's `buildkit-version` input names a tag without one, as its description says.

### 7. Workflow Commands in Logs

The runner reads a workflow command in a log line that starts with `::` after any white space, or that holds `##[`
anywhere, so a file name printed as it is could start one. biome-lint and security-scan run no code of the repository's
that can write to the log, as Biome runs the repository's plugins only in a runtime with no output of its own.
compress-images runs none either, apart from the git hooks an earlier step of the job sets up, such as husky's, which
its pull request step's git calls run, as its `token` input says. All three keep the repository's file names from
starting one:

- biome-lint and security-scan print the output that names or quotes the repository's files through
  `fence_output.sh`, inside which the runner reads no workflow command.
- compress-images escapes each file name it prints, an error's message included. What git and the hooks it runs say, it
  prints only as the data of one workflow command: an error's when a git call fails, and a warning's when its switch to
  the new branch, its staging or its commit works and says something. What a push says, a pre-push hook's stdout
  included, is printed only when the push fails.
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

### 8. Files Outside the Checkout

A linter quotes a file it reads and cannot parse in its output, and the fence in
[section 7](#7-workflow-commands-in-logs) stops workflow commands, not text. These keep a repository from pointing
biome-lint's and security-scan's tools at a file elsewhere on the runner, such as a registry login or
`/proc/self/environ`, within the limit below:

- biome-lint fails the run, before Biome starts, when the repository holds a symlink whose target is absolute or climbs
  with `..`, which Biome could follow out of the checkout.
- biome-lint fails the run, before Biome starts, when the repository holds a Biome configuration, at any depth or named
  in an `extends` entry, whose `extends` is neither `"//"` nor a list of `./` paths without `..`, whose `plugins` or
  `overrides`' `plugins` entry is other than a `./` path without `..`, or whose `vcs.root` is absolute or climbs with
  `..`, each path read as Windows reads one too. Biome resolves any other `extends` or `plugins` name as a package too,
  whose `package.json` can point anywhere, and a `"//"` in an `extends` list as a path from the root of the file
  system. It also fails the run when the repository holds a configuration that cannot be read, does not parse as JSON
  with each key once, holds a `\u` escape, or has `extends`, `plugins`, `overrides` or `vcs` in a shape Biome rejects,
  since what that loads cannot be checked, or a directory biome-lint cannot read, as one it cannot list could still
  hold a configuration Biome opens by its name. Biome has no setting that keeps what a configuration loads inside the
  project, so biome-lint checks it. Biome also reads a configuration, `.editorconfig` or `package.json` in a directory
  above the checkout, which the repository cannot write.
- security-scan runs arbitre on a copy of the repository's workflows outside any repository, so arbitre reads
  none of the local actions and reusable workflows a workflow names, which it would follow out of the repository, and
  the configuration it starts from is a regular file, not a symlink. On a pull request or merge group, that
  configuration comes from the base branch, as Gitleaks' and Trivy's do.

**Limit**: on any other event, such as a push, security-scan's configurations come from the checkout, and arbitre
reads the files its configuration's `extends` names wherever they are; a repository that can push can change its
workflows too. A JavaScript plugin is the repository's own code, and can read any file the runner can and put it in a
diagnostic, which biome-lint prints inside the fence; biome-lint does not confine it. In an action that runs the
repository's code in other ways, such as its build, that code can read any file the runner can and print it.

## Security Best Practices

When using these actions in your workflows:

### 1. Use Least Privilege

Only grant the minimum required permissions:

```yaml
permissions:
  contents: write # Only if creating commits/releases
  packages: write # Only if publishing packages
  security-events: write # Only if uploading SARIF (Static Analysis Results Interchange Format) reports
  actions: read # Only if uploading SARIF from a private repository
```

### 2. Protect Secrets

- Keep sensitive values out of logs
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

### 3. Restrict Workflow Inputs

Each action checks its own inputs before it runs anything (see [Input Validation](#4-input-validation)). Limit a
`workflow_dispatch` input that your workflow passes to an action or a shell command to known values with
`type: choice`:

```yaml
on:
  workflow_dispatch:
    inputs:
      environment:
        type: choice
        options:
          - staging
          - production
```

### 4. Pin Action Versions

Pin each action to a full commit SHA and keep its version in a comment. Check that the commit belongs to the action's
own repository, since a SHA can also name a commit in a fork of it:

```yaml
- uses: owner/action@<40-char-sha> # v1.2.3 -- good: a commit SHA cannot move
- uses: owner/action@v1.2.3 # weaker: unless its release is immutable, the repository's owner can move a tag
- uses: owner/action@main # bad: a branch moves with every push
```

This repository does not use immutable releases, so its CalVer release tags (`vYYYY.MM.DD`) stay put by policy alone.
The older `v2025` and `v2025.11` tags are frozen at the v2025.11.23 release, and `v2025.10` at v2025.10.26; they
receive no fixes. Neither do tags in other formats, such as `25.11.24` and `v25.11.26`, from earlier release processes.

### 5. Review Action Code

Before using any action:

- Review the source code
- Check permissions requirements
- Verify input validation
- Examine shell script patterns
- Look for secret handling

### 6. Configure the Scanners

security-scan applies Gitleaks' default rules unless the repository has a `.gitleaks.toml`, or the file its
`gitleaks-config` input names. On a pull request or merge group, that file comes from the base branch.

### 7. Set Timeouts

Set `timeout-minutes` on each job that runs these actions, so a tool that hangs stops before GitHub's default of 360
minutes.

## Reporting a Vulnerability

We take security vulnerabilities seriously. If you discover a security issue:

### Reporting Process

1. **Do not** open a public issue
2. **Do** report via GitHub Security Advisories (preferred):
   - Go to the repository's Security tab
   - Click "Report a vulnerability"
   - Create a private security advisory
3. **Alternatively**, if GitHub Security Advisories are unavailable, email the repository owner at the address on their
   GitHub profile
4. **Do** include:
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

- **48 hours**: Initial response acknowledging receipt
- **7 days**: Assessment and severity classification
- **30 days**: Fix developed and tested (for confirmed vulnerabilities)
- **Public disclosure**: Coordinated after fix is released

### Security Updates

When security issues are fixed:

1. The fix ships in the next release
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

## Repository Security

How this repository checks its own changes.

### Security Workflows

1. **PR Security Analysis** (`security-suite.yml`)
   - Runs OWASP (Open Worldwide Application Security Project) Dependency Check, Opengrep static analysis and a
     TruffleHog secret scan on pull requests that change a `package.json`, `package-lock.json`, or a `.py`, `.js`,
     `.mjs`, `.yml` or `.yaml` file; a pull request that changes only other files, such as shell scripts, gets none of
     them
   - Writes a summary to the job summary, and on a pull request from this repository posts it as one comment that each
     run updates; a fork's pull request gets a warning instead, since its token cannot comment
   - Fails on a critical finding, or when a scanner did not finish

2. **Action Security** (`action-security.yml`)
   - Runs security-scan on this repository: on pushes to `main` and pull requests that change an `action.yml`,
     security-scan's files, a workflow, a scanner config, an npm manifest or lock, or a Python lock, and on merge groups
   - arbitre checks the workflow files
   - Gitleaks scans the commits for secrets
   - Trivy scans the files for vulnerabilities, misconfigurations and secrets. It leaves out the findings
     `.trivyignore.yaml` lists, the file `trivy.yaml` names. Each exception covers named files and, for a
     vulnerability, one package version, gives its reason, and has an expiry date, from which the scan reports the
     finding again. On a pull request both files come from the base commit, so an exception merges before the change
     it covers; a pull request that changes `action-security.yml` or security-scan still runs the scan as it has them
   - Fails on a critical finding, on another failed check such as an arbitre finding, or when the scan did not
     finish, and writes the result to the job summary
   - On a pull request from this repository, keeps the result in one comment that each run updates, marked cleared
     once a scan passes; on a fork's pull request, a scan that does not pass gets a warning instead, since its token
     cannot comment

3. **CodeQL Analysis** (`codeql-new.yml`)
   - Runs this repository's `codeql-analysis` action for Actions workflows, JavaScript and Python
   - On pushes to `main`, pull requests, merge groups and weekly on Sundays
   - Uploads SARIF reports to code scanning

4. **MegaLinter and Dependency Review** (the `pr-lint` action, run by `pr-lint.yml`)
   - MegaLinter applies no fixes, and uploads its SARIF report to code scanning
   - Reviews the dependency changes of a pull request in this public repository and comments a summary
   - Fails the pull request on a dependency with a critical vulnerability

5. **OpenSSF Scorecard** (`scorecard.yml`)
   - Runs on pushes to `main` and weekly on Saturdays
   - Uploads its SARIF report to code scanning

6. **Security Scan** (a job of `test-actions.yml`)
   - Runs TruffleHog on every pull request to `main`, over the commits it brings; on every push to `main`, over the
     pushed commits; and on manual runs, over the whole history
   - Fails on a verified secret, and fails the workflow's Test Summary check with it
   - Runs shellcheck on the repository's shell scripts

### Security Reports

Security scan results are available as:

1. SARIF reports in the GitHub Security tab: security-scan's Trivy and Gitleaks reports, CodeQL, MegaLinter and
   Scorecard
2. Artifacts in workflow runs: security-scan's reports and Scorecard's results
3. The job summaries of PR Security Analysis and Action Security
4. Comments on pull requests from this repository by PR Security Analysis and Action Security, and comments from
   Dependency Review

### Dependency Updates

Renovate opens pull requests for dependency and pin updates, and labels the ones that fix a known vulnerability
`security`. Dependabot security updates also open a pull request for a locked package with a known vulnerability.

### Regular Reviews

1. Scans of every pull request and push to `main`
2. Weekly scheduled scans: CodeQL on Sundays, Scorecard on Saturdays
3. Dependency updates from Renovate, and Dependabot security updates

### Required Secrets

| Secret Name     | Description                                                                                                   | Requirement |
| --------------- | ------------------------------------------------------------------------------------------------------------- | ----------- |
| `GITHUB_TOKEN`  | GitHub token for workflow authentication, provided by GitHub Actions                                          | Auto        |
| `FIXIMUS_TOKEN` | Gives MegaLinter's comments and statuses in `pr-lint.yml` a bot's identity; `github.token` is used without it | Optional    |

## Security Testing

The test suite has:

- **Unit tests**: ShellSpec tests for action logic
- **Integration tests**: End-to-end workflows under `_tests/integration/workflows/` for some of the actions, which
  act runs over a snapshot, a repository holding the working tree as one commit with no parent, with an empty
  `GITHUB_TOKEN`, empty env, secret, variable and input files, and no Docker socket in the job containers. The
  snapshot's origin URL has no user or password where it has a `://`; an scp-style address, `user@host:path`, keeps
  its user, a form with no place for a password. act would otherwise copy the repository itself, its history, git
  config and uncommitted edits included, into each job, fill the token from `gh auth token`, read the `.env`,
  `.secrets`, `.vars` and `.input` of the repository's root, and give each job the host's Docker daemon, while the fix
  modes these workflows call commit and push
- **Validation tests**: pytest tests for the validation kit and the validator generator
- **Security tests**: Command injection prevention tests

Run security tests:

```bash
make test
```

## Additional Resources

- [GitHub Actions Security Hardening](https://docs.github.com/en/actions/security-guides/security-hardening-for-github-actions)
- [OWASP Command Injection](https://owasp.org/www-community/attacks/Command_Injection), from the Open Worldwide
  Application Security Project (OWASP)
- [CWE-78: OS Command Injection](https://cwe.mitre.org/data/definitions/78.html), in the Common Weakness Enumeration
  (CWE)
- [Supply Chain Security](https://slsa.dev/)

## License

This security policy is part of the repository and follows the same license.

## Contact

**For security vulnerabilities:**

- **Primary**: Create a private security advisory in the repository's Security tab
- **Fallback**: If Security Advisories are unavailable, email the repository owner at the address on their GitHub
  profile
