# Biome Lint

![check-circle](https://img.shields.io/badge/icon-check-circle-green) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Run Biome linter in check or fix mode. A repository holding a symlink whose target is absolute or climbs with .. fails the run, since Biome could follow it out of the checkout, and so does one
> holding a file or directory whose name could start a workflow command where git prints it: a name with ##[ or a line break, or one at its top starting with :: after any white space. So does one
> holding a Biome configuration, at any depth or named in an extends entry, whose extends is neither "//" nor a list of ./ paths without .., whose plugins or overrides' plugins entry is other than a
> ./ path without .., or whose vcs.root is absolute or climbs with .., each path read as Windows reads one too, since Biome could load a file outside the checkout and quote it in the log; and so does
> one holding a configuration that cannot be read, does not parse as JSON with each key once, holds a \u escape, or has extends, plugins, overrides or vcs in a shape Biome rejects, or a directory
> biome-lint cannot read. A JavaScript plugin is the repository's own code, and can read any file the runner can and put it in a diagnostic.

## 🚀 Quick Start

```yaml
name: My Workflow
on: [push, pull_request]

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      actions: read
      contents: read # `mode: 'fix'` needs write to push
      security-events: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - name: Biome Lint
        uses: ivuorinen/actions/biome-lint@<40-char-sha> # vYYYY.MM.DD
        with:
          email: 'github-actions@github.com'
          fail-on-error: 'true'
          max-retries: '3'
          mode: 'check'
          token: '${{ github.token }}'
          username: 'github-actions'
```

## 📥 Inputs

| Parameter       | Description                                                                                                                                                                                                                                                                                  | Required | Default                     |
| --------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | --------------------------- |
| `email`         | GitHub email for commits (fix mode only)                                                                                                                                                                                                                                                     | ❌       | `github-actions@github.com` |
| `fail-on-error` | Fail the workflow when issues are found; a run that could not lint fails either way (check mode only; lowercase true or false)                                                                                                                                                               | ❌       | `true`                      |
| `max-retries`   | Maximum number of retry attempts for npm install operations (1-10, must not be empty)                                                                                                                                                                                                        | ❌       | `3`                         |
| `mode`          | Mode to run: check or fix                                                                                                                                                                                                                                                                    | ❌       | `check`                     |
| `token`         | GitHub token for the checkout and the step that pushes fixes, not left in git config after the checkout. The repository's code, such as the plugins its Biome config names, runs earlier in the same job, so run fix mode only on refs whose code you trust. Defaults to the workflow token. | ❌       | -                           |
| `username`      | GitHub username for commits (fix mode only)                                                                                                                                                                                                                                                  | ❌       | `github-actions`            |

## 📤 Outputs

| Parameter        | Description                                |
| ---------------- | ------------------------------------------ |
| `errors_count`   | Number of errors found (check mode only)   |
| `files_changed`  | Number of files changed (fix mode only)    |
| `status`         | Overall status (success/failure)           |
| `warnings_count` | Number of warnings found (check mode only) |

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
- name: Biome Lint
  uses: ivuorinen/actions/biome-lint@<40-char-sha> # vYYYY.MM.DD
  with:
    email: 'github-actions@github.com'
    fail-on-error: 'true'
    max-retries: '3'
    mode: 'check'
    token: '${{ github.token }}'
    username: 'github-actions'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: Biome Lint with custom settings
  uses: ivuorinen/actions/biome-lint@<40-char-sha> # vYYYY.MM.DD
  with:
    email: 'github-actions@github.com'
    fail-on-error: 'true'
    max-retries: '3'
    mode: 'check'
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
