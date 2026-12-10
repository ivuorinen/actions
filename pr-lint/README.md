# PR Lint

![check-circle](https://img.shields.io/badge/icon-check-circle-green) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Runs MegaLinter against pull requests. Refuses pull_request_target and workflow_run. In a PHP repository without a composer.lock, Composer resolves package versions at each install, and the action
> warns.

## 🚀 Quick Start

```yaml
name: My Workflow
on: [pull_request]

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - name: PR Lint
        uses: ivuorinen/actions/pr-lint@<40-char-sha> # vYYYY.MM.DD
        with:
          token: '${{ github.token }}'
```

## 📥 Inputs

| Parameter | Description                                                                                                                                                                                                                                                                               | Required | Default |
| --------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | ------- |
| `token`   | GitHub token for authentication. The repository's own code can read it: MegaLinter, which holds the token, runs the PRE_COMMANDS the checkout's config names, and that config can pass the token to them. Give it no more access than that code may have. Defaults to the workflow token. | ❌       | -       |

## 📤 Outputs

| Parameter           | Description                                 |
| ------------------- | ------------------------------------------- |
| `errors_found`      | Number of linting errors found              |
| `validation_status` | Overall validation status (success/failure) |

## 🔐 Permissions

This action requires the following permissions:

| Permission      | Access Level |
| --------------- | ------------ |
| `contents`      | `read`       |
| `pull-requests` | `write`      |

**Usage in workflow:**

```yaml
permissions:
  contents: read
  pull-requests: write
```

## 💡 Examples

<details>
<summary>Basic Usage</summary>

```yaml
- name: PR Lint
  uses: ivuorinen/actions/pr-lint@<40-char-sha> # vYYYY.MM.DD
  with:
    token: '${{ github.token }}'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: PR Lint with custom settings
  uses: ivuorinen/actions/pr-lint@<40-char-sha> # vYYYY.MM.DD
  with:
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
