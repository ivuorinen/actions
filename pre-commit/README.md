# pre-commit

![check-square](https://img.shields.io/badge/icon-check-square-green) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Runs pre-commit on the repository and pushes the fixes back to the repository

## 🚀 Quick Start

```yaml
name: My Workflow
on: [push, pull_request]

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - name: pre-commit
        uses: ivuorinen/actions/pre-commit@<40-char-sha> # vYYYY.MM.DD
        with:
          base-branch: 'main'
          commit-email: 'github-actions@users.noreply.github.com'
          commit-user: 'github-actions[bot]'
          pre-commit-config: '.pre-commit-config.yaml'
          token: '${{ github.token }}'
```

## 📥 Inputs

| Parameter           | Description                                                                                                                                                                                                                                                                                       | Required | Default                   |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | ------------------------- |
| `base-branch`       | Base branch name (for example main); only files changed since it diverged from HEAD are checked, and the full history is fetched                                                                                                                                                                  | ❌       | -                         |
| `commit-email`      | Commit email. Defaults to `github-actions@github.com`.                                                                                                                                                                                                                                            | ❌       | -                         |
| `commit-user`       | Commit user. Defaults to `GitHub Actions`.                                                                                                                                                                                                                                                        | ❌       | -                         |
| `commit_email`      | Deprecated: the old name of commit-email. It applies when commit-email is left out or empty.                                                                                                                                                                                                      | ❌       | -                         |
| `commit_user`       | Deprecated: the old name of commit-user. It applies when commit-user is left out or empty.                                                                                                                                                                                                        | ❌       | -                         |
| `pre-commit-config` | pre-commit configuration file                                                                                                                                                                                                                                                                     | ❌       | `.pre-commit-config.yaml` |
| `token`             | GitHub token for the checkout and the step that pushes fixes, not left in git config after the checkout. The repository's code, such as the hooks its pre-commit config names, runs earlier in the same job, so run the action only on refs whose code you trust. Defaults to the workflow token. | ❌       | -                         |

## 📤 Outputs

| Parameter       | Description                                        |
| --------------- | -------------------------------------------------- |
| `files_changed` | Whether any files were changed by pre-commit hooks |
| `hooks_passed`  | Whether all pre-commit hooks passed (true/false)   |

## 🔐 Permissions

This action requires the following permissions:

| Permission | Access Level |
| ---------- | ------------ |
| `contents` | `write`      |

**Usage in workflow:**

```yaml
permissions:
  contents: write
```

## 💡 Examples

<details>
<summary>Basic Usage</summary>

```yaml
- name: pre-commit
  uses: ivuorinen/actions/pre-commit@<40-char-sha> # vYYYY.MM.DD
  with:
    base-branch: 'main'
    commit-email: 'github-actions@users.noreply.github.com'
    commit-user: 'github-actions[bot]'
    pre-commit-config: '.pre-commit-config.yaml'
    token: '${{ github.token }}'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: pre-commit with custom settings
  uses: ivuorinen/actions/pre-commit@<40-char-sha> # vYYYY.MM.DD
  with:
    base-branch: 'main'
    commit-email: 'github-actions@users.noreply.github.com'
    commit-user: 'github-actions[bot]'
    pre-commit-config: '.pre-commit-config.yaml'
    token: '${{ github.token }}'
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
