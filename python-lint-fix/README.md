# Python Lint and Fix

![code](https://img.shields.io/badge/icon-code-yellow) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Lints and fixes Python files, commits changes, and uploads SARIF report. The linters run on the repository's Python version, or on the oldest one the action's lock supports when that is older.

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
      - name: Python Lint and Fix
        uses: ivuorinen/actions/python-lint-fix@<40-char-sha> # vYYYY.MM.DD
        with:
          email: 'github-actions@github.com'
          fail-on-error: 'true'
          max-retries: '3'
          python-version: '3.14'
          token: '${{ github.token }}'
          username: 'github-actions'
          working-directory: '.'
```

## 📥 Inputs

| Parameter           | Description                                                                                                                                                                                                                                                                                           | Required | Default                     |
| ------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | --------------------------- |
| `autopep8-version`  | Deprecated: has no effect, because the action installs the autopep8 version locked in its requirements.lock.txt. A value set here must still be a version number.                                                                                                                                     | ❌       | -                           |
| `email`             | GitHub email for commits                                                                                                                                                                                                                                                                              | ❌       | `github-actions@github.com` |
| `fail-on-error`     | Fail the workflow when issues are found; a run that could not lint fails either way (lowercase true or false)                                                                                                                                                                                         | ❌       | `true`                      |
| `flake8-version`    | Deprecated: has no effect, because the action installs the flake8 version locked in its requirements.lock.txt. A value set here must still be a version number.                                                                                                                                       | ❌       | -                           |
| `max-retries`       | Maximum number of retries for the connections pip makes while installing the lint tools (1-10, must not be empty)                                                                                                                                                                                     | ❌       | `3`                         |
| `python-version`    | Python version to use when the repository states none, such as 3.14 (empty: the version pinned in this action). A version older than the oldest one the action's lock supports is lifted to that one.                                                                                                 | ❌       | -                           |
| `token`             | GitHub token for the checkout and the step that pushes fixes, not left in git config after the checkout. The repository's code, such as the local plugins its flake8 config names, runs earlier in the same job, so run the action only on refs whose code you trust. Defaults to the workflow token. | ❌       | -                           |
| `username`          | GitHub username for commits                                                                                                                                                                                                                                                                           | ❌       | `github-actions`            |
| `working-directory` | Directory containing Python files to lint                                                                                                                                                                                                                                                             | ❌       | `.`                         |

## 📤 Outputs

| Parameter     | Description                                     |
| ------------- | ----------------------------------------------- |
| `error-count` | Number of errors found                          |
| `fixed-files` | Number of files that were fixed                 |
| `lint-result` | Result of the linting process (success/failure) |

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
- name: Python Lint and Fix
  uses: ivuorinen/actions/python-lint-fix@<40-char-sha> # vYYYY.MM.DD
  with:
    email: 'github-actions@github.com'
    fail-on-error: 'true'
    max-retries: '3'
    python-version: '3.14'
    token: '${{ github.token }}'
    username: 'github-actions'
    working-directory: '.'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: Python Lint and Fix with custom settings
  uses: ivuorinen/actions/python-lint-fix@<40-char-sha> # vYYYY.MM.DD
  with:
    email: 'github-actions@github.com'
    fail-on-error: 'true'
    max-retries: '3'
    python-version: '3.14'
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
