# Publish to NPM

![package](https://img.shields.io/badge/icon-package-green) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Publishes the package to the NPM registry with configurable scope and registry URL.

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
      - name: Publish to NPM
        uses: ivuorinen/actions/npm-publish@<40-char-sha> # vYYYY.MM.DD
        with:
          npm-token: '${{ secrets.NPM_TOKEN }}'
          package-version: '${{ github.event.release.tag_name }}'
          registry-url: 'https://registry.npmjs.org/'
          scope: '@ivuorinen'
          token: '${{ github.token }}'
```

## 📥 Inputs

| Parameter         | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | Required | Default                                |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------- | -------------------------------------- |
| `npm-token`       | NPM token, in any format the registry issues. Must not contain whitespace or control characters. Publish commands read it from NODE_AUTH_TOKEN; it is not written to disk or left for later steps. A committed .npmrc gets it from ${NODE_AUTH_TOKEN}, not ${NPM_TOKEN}. The repository's code, such as the scripts its package.json runs on install and publish, runs in the same job, and its publish scripts in the step that holds the token, so run the action only on refs whose code you trust. | ✅       | -                                      |
| `npm_token`       | Deprecated: the old name of npm-token. It applies when npm-token is left out or empty.                                                                                                                                                                                                                                                                                                                                                                                                                 | ❌       | -                                      |
| `package-version` | The version to publish: X.Y.Z or vX.Y.Z, optionally with -prerelease and +build. Must match package.json. A prerelease publishes under the dist-tag its first identifier names, such as beta for 1.0.0-beta.1, which cannot be latest or start with a hyphen. Any other version publishes under latest.                                                                                                                                                                                                | ❌       | `${{ github.event.release.tag_name }}` |
| `registry-url`    | Registry URL for publishing. Must be https:// (http:// only for localhost or 127.0.0.1), with no credentials, query, or fragment.                                                                                                                                                                                                                                                                                                                                                                      | ❌       | `https://registry.npmjs.org/`          |
| `scope`           | Package scope to use.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | ❌       | `@ivuorinen`                           |
| `token`           | GitHub token for authentication. Defaults to the workflow token.                                                                                                                                                                                                                                                                                                                                                                                                                                       | ❌       | -                                      |

## 📤 Outputs

| Parameter         | Description                  |
| ----------------- | ---------------------------- |
| `package-version` | The version to publish.      |
| `registry-url`    | Registry URL for publishing. |
| `scope`           | Package scope to use.        |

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
- name: Publish to NPM
  uses: ivuorinen/actions/npm-publish@<40-char-sha> # vYYYY.MM.DD
  with:
    npm-token: '${{ secrets.NPM_TOKEN }}'
    package-version: '${{ github.event.release.tag_name }}'
    registry-url: 'https://registry.npmjs.org/'
    scope: '@ivuorinen'
    token: '${{ github.token }}'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: Publish to NPM with custom settings
  uses: ivuorinen/actions/npm-publish@<40-char-sha> # vYYYY.MM.DD
  with:
    npm-token: '${{ secrets.NPM_TOKEN }}'
    package-version: '${{ github.event.release.tag_name }}'
    registry-url: 'https://registry.npmjs.org/'
    scope: '@ivuorinen'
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
