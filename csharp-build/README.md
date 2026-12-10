# C# Build

![code](https://img.shields.io/badge/icon-code-blue) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Builds and tests C# projects.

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
      - name: C# Build
        uses: ivuorinen/actions/csharp-build@<40-char-sha> # vYYYY.MM.DD
        with:
          dotnet-version: '10.0.x'
          max-retries: '3'
          project: 'src/App/App.csproj'
          token: '${{ github.token }}'
```

## 📥 Inputs

| Parameter        | Description                                                                                                                                                                                                                                                                                                  | Required | Default |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------- | ------- |
| `dotnet-version` | .NET SDK version to use when the repository states none, such as 10.0.x (empty: the version pinned in this action)                                                                                                                                                                                           | ❌       | -       |
| `max-retries`    | Maximum number of retry attempts for dotnet restore operations (1-10, must not be empty)                                                                                                                                                                                                                     | ❌       | `3`     |
| `project`        | Project or solution file, relative to the workspace. Empty uses the one in the repository root. Without a NuGet lock file in the repository, packages.lock.json or, where projects share a directory, packages.ProjectName.lock.json, NuGet resolves package versions at each restore, and the action warns. | ❌       | -       |
| `token`          | GitHub token for authentication. Defaults to the workflow token.                                                                                                                                                                                                                                             | ❌       | -       |

## 📤 Outputs

| Parameter           | Description                                     |
| ------------------- | ----------------------------------------------- |
| `artifacts_path`    | Path to build artifacts                         |
| `build_status`      | Build completion status (success/failure)       |
| `dotnet_version`    | Version of .NET SDK used                        |
| `test_results_path` | Path to test results                            |
| `test_status`       | Test execution status (success/failure/skipped) |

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
- name: C# Build
  uses: ivuorinen/actions/csharp-build@<40-char-sha> # vYYYY.MM.DD
  with:
    dotnet-version: '10.0.x'
    max-retries: '3'
    project: 'src/App/App.csproj'
    token: '${{ github.token }}'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: C# Build with custom settings
  uses: ivuorinen/actions/csharp-build@<40-char-sha> # vYYYY.MM.DD
  with:
    dotnet-version: '10.0.x'
    max-retries: '3'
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
