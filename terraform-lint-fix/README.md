# Terraform Lint and Fix

![server](https://img.shields.io/badge/icon-server-green) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Lints and fixes Terraform files with advanced validation and security checks.

## 🚀 Quick Start

```yaml
name: My Workflow
on: [push, pull_request]

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      actions: read
      contents: write
      security-events: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - name: Terraform Lint and Fix
        uses: ivuorinen/actions/terraform-lint-fix@<40-char-sha> # vYYYY.MM.DD
        with:
          auto-fix: 'true'
          config-file: '.tflint.hcl'
          email: 'github-actions@github.com'
          fail-on-error: 'true'
          format: 'sarif'
          terraform-version: '1.5.7'
          tflint-version: 'v0.65.0'
          token: '${{ github.token }}'
          username: 'github-actions'
          working-directory: '.'
```

## 📥 Inputs

| Parameter           | Description                                                                                                                                                                                                                                                                                   | Required | Default                     |
| ------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | --------------------------- |
| `auto-fix`          | Automatically fix issues when possible (lowercase true or false)                                                                                                                                                                                                                              | ❌       | `true`                      |
| `config-file`       | Path to TFLint config file, relative to working-directory. Without the default file, TFLint's own config lookup and built-in rules apply; a path other than the default must exist                                                                                                            | ❌       | `.tflint.hcl`               |
| `email`             | GitHub email for commits (auto-fix only)                                                                                                                                                                                                                                                      | ❌       | `github-actions@github.com` |
| `fail-on-error`     | Fail the workflow when issues are found; a run that could not lint fails either way (lowercase true or false)                                                                                                                                                                                 | ❌       | `true`                      |
| `format`            | Output format (compact, json, checkstyle, junit, sarif)                                                                                                                                                                                                                                       | ❌       | `sarif`                     |
| `max-retries`       | Deprecated: has no effect, because the action does not retry its installs. A value set here must still be a number from 1 to 10.                                                                                                                                                              | ❌       | `3`                         |
| `terraform-version` | Terraform version to use (empty: the version pinned in this action, "latest": the newest release). Only the pinned version is checked against SHA-256 digests; another one installs unverified                                                                                                | ❌       | -                           |
| `tflint-version`    | TFLint version to use (empty: the version pinned in this action, "latest": the newest release). Only the pinned version is checked against SHA-256 digests; another one installs unverified                                                                                                   | ❌       | -                           |
| `token`             | GitHub token for the checkout and the step that pushes fixes, not left in git config after the checkout. The repository's code, such as the plugins its TFLint config names, runs earlier in the same job, so run auto-fix only on refs whose code you trust. Defaults to the workflow token. | ❌       | -                           |
| `username`          | GitHub username for commits (auto-fix only)                                                                                                                                                                                                                                                   | ❌       | `github-actions`            |
| `working-directory` | Directory containing Terraform files                                                                                                                                                                                                                                                          | ❌       | `.`                         |

## 📤 Outputs

| Parameter     | Description               |
| ------------- | ------------------------- |
| `error-count` | Number of errors found    |
| `fixed-count` | Number of issues fixed    |
| `sarif-file`  | Path to SARIF report file |

## 🔐 Permissions

This action requires the following permissions:

| Permission        | Access Level |
| ----------------- | ------------ |
| `actions`         | `read`       |
| `contents`        | `write`      |
| `security-events` | `write`      |

**Usage in workflow:**

```yaml
permissions:
  actions: read
  contents: write
  security-events: write
```

## 💡 Examples

<details>
<summary>Basic Usage</summary>

```yaml
- name: Terraform Lint and Fix
  uses: ivuorinen/actions/terraform-lint-fix@<40-char-sha> # vYYYY.MM.DD
  with:
    auto-fix: 'true'
    config-file: '.tflint.hcl'
    email: 'github-actions@github.com'
    fail-on-error: 'true'
    format: 'sarif'
    terraform-version: '1.5.7'
    tflint-version: 'v0.65.0'
    token: '${{ github.token }}'
    username: 'github-actions'
    working-directory: '.'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: Terraform Lint and Fix with custom settings
  uses: ivuorinen/actions/terraform-lint-fix@<40-char-sha> # vYYYY.MM.DD
  with:
    auto-fix: 'true'
    config-file: '.tflint.hcl'
    email: 'github-actions@github.com'
    fail-on-error: 'true'
    format: 'sarif'
    terraform-version: '1.5.7'
    tflint-version: 'v0.65.0'
    token: '${{ github.token }}'
    username: 'github-actions'
    working-directory: '.'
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
