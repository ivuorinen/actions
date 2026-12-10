# Language Version Detect

![code](https://img.shields.io/badge/icon-code-blue) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> DEPRECATED: This action is deprecated. Inline version detection directly in your actions instead. Detects language version from project configuration files with support for PHP, Python, Go, and
> .NET.

## 🚀 Quick Start

```yaml
name: My Workflow
on: [push, pull_request]

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - name: Language Version Detect
        uses: ivuorinen/actions/language-version-detect@<40-char-sha> # vYYYY.MM.DD
        with:
          default-version: '3.13'
          language: 'python'
          token: '${{ github.token }}'
```

## 📥 Inputs

| Parameter         | Description                                                                                                              | Required | Default |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------ | -------- | ------- |
| `default-version` | Version to use when the repository states none, such as 3.13 (empty: the version pinned in this action for the language) | ❌       | -       |
| `language`        | Language to detect version for (php, python, go, dotnet)                                                                 | ✅       | -       |
| `token`           | GitHub token for authentication. Defaults to the workflow token.                                                         | ❌       | -       |

## 📤 Outputs

| Parameter          | Description                                                         |
| ------------------ | ------------------------------------------------------------------- |
| `detected-version` | Detected or default language version                                |
| `package-manager`  | Detected package manager (python: pip/poetry/pipenv, php: composer) |

## 🔐 Permissions

This action requires the following permissions:

| Permission | Access Level |
| ---------- | ------------ |
| `contents` | `read`       |

**Usage in workflow:**

```yaml
permissions:
  contents: read
```

## 💡 Examples

<details>
<summary>Basic Usage</summary>

```yaml
- name: Language Version Detect
  uses: ivuorinen/actions/language-version-detect@<40-char-sha> # vYYYY.MM.DD
  with:
    default-version: '3.13'
    language: 'python'
    token: '${{ github.token }}'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: Language Version Detect with custom settings
  uses: ivuorinen/actions/language-version-detect@<40-char-sha> # vYYYY.MM.DD
  with:
    default-version: '3.13'
    language: 'python'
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
