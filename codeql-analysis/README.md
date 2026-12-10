# CodeQL Analysis

![shield](https://img.shields.io/badge/icon-shield-blue) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Run CodeQL security analysis for a single language with configurable query suites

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
      security-events: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - name: CodeQL Analysis
        uses: ivuorinen/actions/codeql-analysis@<40-char-sha> # vYYYY.MM.DD
        with:
          build-mode: 'none'
          category: 'my-analysis'
          checkout-ref: 'main'
          config: 'name: my-config'
          config-file: 'config/settings.yml'
          language: 'javascript,python'
          output: 'codeql-results'
          packs: 'my-org/my-queries@1.0.0'
          queries: 'security-and-quality'
          ram: '4096'
          skip-queries: 'false'
          source-root: 'config/settings.yml'
          threads: '2'
          token: '${{ github.token }}'
          upload-results: 'true'
          working-directory: '.'
```

## 📥 Inputs

| Parameter           | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                             | Required | Default          |
| ------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | ---------------- |
| `build-mode`        | The build mode for compiled languages (none, manual, autobuild)                                                                                                                                                                                                                                                                                                                                                                                                                         | ❌       | -                |
| `category`          | Analysis category. Empty uses /language: followed by the language input, such as /language:python.                                                                                                                                                                                                                                                                                                                                                                                      | ❌       | -                |
| `checkout-ref`      | Git reference to check out (default: github.sha). Allowed only on pull_request, push, merge_group, schedule and workflow_dispatch. Any value fails on every other event, such as issue_comment, issues, pull_request_target and workflow_run, where anyone can start a run that holds base repository privileges. Autobuild, and the Java and C# dependency resolution in build mode none, can run the checked-out code with the job's token and secrets, so pass only a ref you trust. | ❌       | -                |
| `config`            | Configuration passed as a YAML string                                                                                                                                                                                                                                                                                                                                                                                                                                                   | ❌       | -                |
| `config-file`       | Path to CodeQL configuration file                                                                                                                                                                                                                                                                                                                                                                                                                                                       | ❌       | -                |
| `language`          | Language to analyze (javascript, python, actions, java, csharp, cpp, ruby, go, etc.)                                                                                                                                                                                                                                                                                                                                                                                                    | ✅       | -                |
| `output`            | Workspace-relative directory for the SARIF results. Absolute paths, .. and paths through a symlink, committed or made by the build, are rejected. The analysis deletes and recreates this directory, so it must not hold tracked files.                                                                                                                                                                                                                                                 | ❌       | `codeql-results` |
| `packs`             | Comma-separated list of CodeQL query packs to run                                                                                                                                                                                                                                                                                                                                                                                                                                       | ❌       | -                |
| `queries`           | Comma-separated list of additional queries to run                                                                                                                                                                                                                                                                                                                                                                                                                                       | ❌       | -                |
| `ram`               | Amount of memory in MB that can be used by CodeQL                                                                                                                                                                                                                                                                                                                                                                                                                                       | ❌       | -                |
| `skip-queries`      | Build database but skip running queries (lowercase true or false)                                                                                                                                                                                                                                                                                                                                                                                                                       | ❌       | `false`          |
| `source-root`       | Path of the root source code directory                                                                                                                                                                                                                                                                                                                                                                                                                                                  | ❌       | -                |
| `threads`           | Number of threads that can be used by CodeQL                                                                                                                                                                                                                                                                                                                                                                                                                                            | ❌       | -                |
| `token`             | GitHub token for checking out the repository. Defaults to the workflow token.                                                                                                                                                                                                                                                                                                                                                                                                           | ❌       | -                |
| `upload-results`    | Upload results to GitHub Security tab (lowercase true or false). 'false' disables the upload entirely, including on failure.                                                                                                                                                                                                                                                                                                                                                            | ❌       | `true`           |
| `working-directory` | Working directory for the analysis                                                                                                                                                                                                                                                                                                                                                                                                                                                      | ❌       | `.`              |

## 📤 Outputs

| Parameter           | Description                                                        |
| ------------------- | ------------------------------------------------------------------ |
| `analysis-category` | Category used for the analysis                                     |
| `language-analyzed` | Language that was analyzed                                         |
| `sarif-file`        | Absolute path to the directory containing the generated SARIF file |

## 🔐 Permissions

This action requires the following permissions:

| Permission        | Access Level |
| ----------------- | ------------ |
| `actions`         | `read`       |
| `contents`        | `read`       |
| `security-events` | `write`      |

**Usage in workflow:**

```yaml
permissions:
  actions: read
  contents: read
  security-events: write
```

## 💡 Examples

<details>
<summary>Basic Usage</summary>

```yaml
- name: CodeQL Analysis
  uses: ivuorinen/actions/codeql-analysis@<40-char-sha> # vYYYY.MM.DD
  with:
    build-mode: 'none'
    category: 'my-analysis'
    checkout-ref: 'main'
    config: 'name: my-config'
    config-file: 'config/settings.yml'
    language: 'javascript,python'
    output: 'codeql-results'
    packs: 'my-org/my-queries@1.0.0'
    queries: 'security-and-quality'
    ram: '4096'
    skip-queries: 'false'
    source-root: 'config/settings.yml'
    threads: '2'
    token: '${{ github.token }}'
    upload-results: 'true'
    working-directory: '.'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: CodeQL Analysis with custom settings
  uses: ivuorinen/actions/codeql-analysis@<40-char-sha> # vYYYY.MM.DD
  with:
    build-mode: 'none'
    category: 'my-analysis'
    checkout-ref: 'main'
    config: 'name: my-config'
    config-file: 'config/settings.yml'
    language: 'javascript,python'
    output: 'codeql-results'
    packs: 'my-org/my-queries@1.0.0'
    queries: 'security-and-quality'
    ram: '4096'
    skip-queries: 'false'
    source-root: 'config/settings.yml'
    threads: '2'
    token: '${{ github.token }}'
    upload-results: 'true'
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
