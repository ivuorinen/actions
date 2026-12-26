# Security Scan

![shield](https://img.shields.io/badge/icon-shield-red) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Security scanning for repositories with GitHub Actions: arbitre, Gitleaks and Trivy, with the results uploaded to code scanning. Requires 'contents: read' and 'security-events: write', and on a pull
> request 'pull-requests: write' for its comment. All three scanners run from release binaries checked against SHA-256 digests pinned in this action, on Linux and macOS (x64 and ARM64) and Windows
> x64. Gitleaks scans the commits a pull request, merge group or push adds, two-parent merge commits included, and the whole history on other events and on a push whose earlier commit the clone lacks,
> such as the push that creates a branch, where an older commit can fail the scan. On a pull request, its review events or a merge group, Gitleaks and Trivy run from an export of the base commit, so
> their configs, ignore files and git attributes come from the base branch, and arbitre reads the base branch's config. Inline gitleaks:allow comments, and Trivy's trivy:ignore comments, in the
> changed files still apply; a pull request's scan lists the gitleaks:allow comments it adds in a comment when the base branch keeps a Gitleaks config or ignore file.

## 🚀 Quick Start

```yaml
name: My Workflow
on: [push, pull_request]

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      actions: read
      contents: read
      pull-requests: write
      security-events: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - name: Security Scan
        uses: ivuorinen/actions/security-scan@<40-char-sha> # vYYYY.MM.DD
        with:
          actionlint-enabled: 'true'
          arbitre-profile: 'correctness'
          gitleaks-config: '.gitleaks.toml'
          token: '${{ github.token }}'
          trivy-scanners: 'vuln,misconfig,secret'
          trivy-severity: 'CRITICAL,HIGH'
          trivy-timeout: '10m'
```

## 📥 Inputs

| Parameter             | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    | Required | Default                 |
| --------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | ----------------------- |
| `actionlint-enabled`  | Lint the workflows with arbitre, a fork of actionlint (lowercase true or false). arbitre fails on a key its config file does not know, where actionlint ignored one. It applies no baseline the config names; the config's ignores, and arbitre ignore= comments in the workflows, still apply, as do the jactionlint ignore= comments of its name before v3, which arbitre reads until v4                                                                                                                     | ❌       | `true`                  |
| `arbitre-profile`     | arbitre rule profile: correctness runs the checks of actionlint, default adds arbitre's other rules, most of them security and policy rules. Leave it out for correctness. Overrides a profile in the config file, the first of .github/arbitre.yaml, arbitre.yml, jactionlint.yaml, jactionlint.yml, actionlint.yaml and actionlint.yml, as arbitre looks for them. Either way, arbitre runs without its shellcheck and pyflakes integrations, so it does not check the shell or Python scripts of run: steps | ❌       | -                       |
| `gitleaks-config`     | Path to the Gitleaks config file. Without the default file, Gitleaks uses its default rules; a path other than the default must exist. On a pull request, its review events or a merge group the file is read from the base commit: a config under another name must be on the base branch, or the scan of a pull request fails.                                                                                                                                                                               | ❌       | `.gitleaks.toml`        |
| `gitleaks-license`    | Deprecated: has no effect, because Gitleaks runs from its own release binary, which needs no license. A value set here must still contain no whitespace or control characters, and is masked in the log.                                                                                                                                                                                                                                                                                                       | ❌       | -                       |
| `jactionlint-profile` | Deprecated: the name of arbitre-profile from when security-scan ran jactionlint, arbitre's name before v3. It takes the same values and applies when arbitre-profile is left out.                                                                                                                                                                                                                                                                                                                              | ❌       | -                       |
| `token`               | GitHub token for checking out the repository and, on a pull request, for the inline gitleaks:allow comment. Defaults to the workflow token.                                                                                                                                                                                                                                                                                                                                                                    | ❌       | -                       |
| `trivy-scanners`      | Trivy scanners to run (comma-separated): vuln, misconfig, secret, license. config is Trivy's older, deprecated name for misconfig                                                                                                                                                                                                                                                                                                                                                                              | ❌       | `vuln,misconfig,secret` |
| `trivy-severity`      | Severity levels to scan for (comma-separated). Also limits the SARIF report                                                                                                                                                                                                                                                                                                                                                                                                                                    | ❌       | `CRITICAL,HIGH`         |
| `trivy-timeout`       | Timeout for Trivy scan                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | ❌       | `10m`                   |

## 📤 Outputs

| Parameter              | Description                                                                                                         |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------- |
| `critical_issues`      | Number of critical security issues found; empty instead of 0 when a scanner that was to run left no report to count |
| `has_gitleaks_results` | Whether Gitleaks scan produced valid results                                                                        |
| `has_trivy_results`    | Whether Trivy scan produced valid results                                                                           |
| `total_issues`         | Total number of security issues found; empty when a scanner that was to run left no report to count                 |

## 🔐 Permissions

This action requires the following permissions:

| Permission        | Access Level |
| ----------------- | ------------ |
| `actions`         | `read`       |
| `contents`        | `read`       |
| `pull-requests`   | `write`      |
| `security-events` | `write`      |

**Usage in workflow:**

```yaml
permissions:
  actions: read
  contents: read
  pull-requests: write
  security-events: write
```

## 💡 Examples

<details>
<summary>Basic Usage</summary>

```yaml
- name: Security Scan
  uses: ivuorinen/actions/security-scan@<40-char-sha> # vYYYY.MM.DD
  with:
    actionlint-enabled: 'true'
    arbitre-profile: 'correctness'
    gitleaks-config: '.gitleaks.toml'
    token: '${{ github.token }}'
    trivy-scanners: 'vuln,misconfig,secret'
    trivy-severity: 'CRITICAL,HIGH'
    trivy-timeout: '10m'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: Security Scan with custom settings
  uses: ivuorinen/actions/security-scan@<40-char-sha> # vYYYY.MM.DD
  with:
    actionlint-enabled: 'true'
    arbitre-profile: 'correctness'
    gitleaks-config: '.gitleaks.toml'
    token: '${{ github.token }}'
    trivy-scanners: 'vuln,misconfig,secret'
    trivy-severity: 'CRITICAL,HIGH'
    trivy-timeout: '10m'
```

</details>

## 🔧 Development

See the [action.yml](./action.yml) for the complete action specification.

## 📄 License

This action is distributed under the MIT License. See [LICENSE](../LICENSE.md) for more information.

## 🤝 Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

---

<div align="center">
  <sub>🚀 Generated with <a href="https://github.com/ivuorinen/gh-action-readme">gh-action-readme</a></sub>
</div>
