# C# Publish

![package](https://img.shields.io/badge/icon-package-blue) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Publishes a C# project to GitHub Packages.

## 🚀 Quick Start

```yaml
name: My Workflow
on:
  release:
    types: [published]

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - name: C# Publish
        uses: ivuorinen/actions/csharp-publish@<40-char-sha> # vYYYY.MM.DD
        with:
          dotnet-version: '10.0.x'
          max-retries: '3'
          namespace: 'my-org'
          project: 'src/App/App.csproj'
          token: '${{ github.token }}'
```

## 📥 Inputs

| Parameter        | Description                                                                                                        | Required | Default |
| ---------------- | ------------------------------------------------------------------------------------------------------------------ | -------- | ------- |
| `dotnet-version` | .NET SDK version to use when the repository states none, such as 10.0.x (empty: the version pinned in this action) | ❌       | -       |
| `max-retries`    | Maximum number of retry attempts for dependency restoration (1-10, must not be empty)                              | ❌       | `3`     |
| `namespace`      | GitHub namespace for the package (user or organization). Required, no default.                                     | ✅       | -       |
| `project`        | Project or solution file, relative to the workspace. Empty uses the one in the repository root.                    | ❌       | -       |
| `token`          | GitHub token with package write permissions. Defaults to the workflow token.                                       | ❌       | -       |

## 📤 Outputs

| Parameter         | Description                              |
| ----------------- | ---------------------------------------- |
| `package_url`     | URL of the published package             |
| `package_version` | Version of the published package         |
| `publish_status`  | Overall publish status (success/failure) |

## 🔐 Permissions

This action requires the following permissions:

| Permission | Access Level |
| ---------- | ------------ |
| `contents` | `read`       |
| `packages` | `write`      |

**Usage in workflow:**

```yaml
permissions:
  contents: read
  packages: write
```

## 💡 Examples

<details>
<summary>Basic Usage</summary>

```yaml
- name: C# Publish
  uses: ivuorinen/actions/csharp-publish@<40-char-sha> # vYYYY.MM.DD
  with:
    dotnet-version: '10.0.x'
    max-retries: '3'
    namespace: 'my-org'
    project: 'src/App/App.csproj'
    token: '${{ github.token }}'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: C# Publish with custom settings
  uses: ivuorinen/actions/csharp-publish@<40-char-sha> # vYYYY.MM.DD
  with:
    dotnet-version: '10.0.x'
    max-retries: '3'
    namespace: 'my-org'
    project: 'src/App/App.csproj'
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
