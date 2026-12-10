# Go Build

![package](https://img.shields.io/badge/icon-package-blue) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Builds the Go project.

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
      - name: Go Build
        uses: ivuorinen/actions/go-build@<40-char-sha> # vYYYY.MM.DD
        with:
          destination: './bin'
          go-version: '1.27'
          max-retries: '3'
          token: '${{ github.token }}'
```

## 📥 Inputs

| Parameter     | Description                                                                                                | Required | Default |
| ------------- | ---------------------------------------------------------------------------------------------------------- | -------- | ------- |
| `destination` | Build destination directory                                                                                | ❌       | `./bin` |
| `go-version`  | Go version to use when the repository states none, such as 1.27 (empty: the version pinned in this action) | ❌       | -       |
| `max-retries` | Maximum number of retry attempts for each of go mod download and go mod verify (1-10, must not be empty)   | ❌       | `3`     |
| `token`       | GitHub token for authentication. Defaults to the workflow token.                                           | ❌       | -       |

## 📤 Outputs

| Parameter       | Description                                                                        |
| --------------- | ---------------------------------------------------------------------------------- |
| `binary_path`   | Path to built binaries                                                             |
| `build_status`  | Build completion status (success/failure)                                          |
| `coverage_path` | Path to coverage report                                                            |
| `go_version`    | Version of Go used, as go version names it, e.g. 1.27.3 or the pre-release 1.24rc1 |
| `test_status`   | Test execution status (success/failure/skipped)                                    |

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
- name: Go Build
  uses: ivuorinen/actions/go-build@<40-char-sha> # vYYYY.MM.DD
  with:
    destination: './bin'
    go-version: '1.27'
    max-retries: '3'
    token: '${{ github.token }}'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: Go Build with custom settings
  uses: ivuorinen/actions/go-build@<40-char-sha> # vYYYY.MM.DD
  with:
    destination: './bin'
    go-version: '1.27'
    max-retries: '3'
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
