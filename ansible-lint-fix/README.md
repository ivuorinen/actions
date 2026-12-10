# Ansible Lint and Fix

![play](https://img.shields.io/badge/icon-play-green) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Lints and fixes Ansible playbooks, commits changes, and uploads SARIF report. ansible-lint installs the roles and collections the repository's requirements.yml files and galaxy.yml name, and the
> repository itself when it is a role or collection, into the workspace, or into the Ansible home (ANSIBLE_HOME, else ~/.ansible) when the job sets ANSIBLE_HOME, ANSIBLE_LIBRARY, ANSIBLE_ROLES_PATH or
> ANSIBLE_COLLECTIONS_PATH, where a self-hosted runner keeps them for later jobs.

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
      - name: Ansible Lint and Fix
        uses: ivuorinen/actions/ansible-lint-fix@<40-char-sha> # vYYYY.MM.DD
        with:
          email: 'github-actions@github.com'
          max-retries: '3'
          token: '${{ github.token }}'
          username: 'github-actions'
```

## 📥 Inputs

| Parameter     | Description                                                                                                                                                                                                                                                                                                | Required | Default                     |
| ------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | --------------------------- |
| `email`       | GitHub email for commits                                                                                                                                                                                                                                                                                   | ❌       | `github-actions@github.com` |
| `max-retries` | Maximum number of retry attempts for pip install operations (1-10, must not be empty)                                                                                                                                                                                                                      | ❌       | `3`                         |
| `token`       | GitHub token for the checkout and the step that pushes fixes, not left in git config after the checkout. The repository's code, such as the custom rules its ansible-lint config names, runs earlier in the same job, so run the action only on refs whose code you trust. Defaults to the workflow token. | ❌       | -                           |
| `username`    | GitHub username for commits                                                                                                                                                                                                                                                                                | ❌       | `github-actions`            |

## 📤 Outputs

| Parameter       | Description                                                                                       |
| --------------- | ------------------------------------------------------------------------------------------------- |
| `files_changed` | Number of files changed by linting                                                                |
| `lint_status`   | Linting status (success/failure)                                                                  |
| `sarif_path`    | Path to SARIF report file (empty when there were no Ansible files or ansible-lint did not finish) |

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
- name: Ansible Lint and Fix
  uses: ivuorinen/actions/ansible-lint-fix@<40-char-sha> # vYYYY.MM.DD
  with:
    email: 'github-actions@github.com'
    max-retries: '3'
    token: '${{ github.token }}'
    username: 'github-actions'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: Ansible Lint and Fix with custom settings
  uses: ivuorinen/actions/ansible-lint-fix@<40-char-sha> # vYYYY.MM.DD
  with:
    email: 'github-actions@github.com'
    max-retries: '3'
    token: '${{ github.token }}'
    username: 'github-actions'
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
