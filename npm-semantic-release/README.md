# NPM Semantic Release

![package](https://img.shields.io/badge/icon-package-blue) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Runs semantic-release for automated npm versioning and publishing with OIDC provenance support.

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
      contents: write
      id-token: write
      issues: write
      pull-requests: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - name: NPM Semantic Release
        uses: ivuorinen/actions/npm-semantic-release@<40-char-sha> # vYYYY.MM.DD
        with:
          extra-plugins: '@semantic-release/git@10.0.1'
          github-token: '${{ github.token }}'
          node-version: '24'
          npm-token: '${{ secrets.NPM_TOKEN }}'
          registry-url: 'https://registry.npmjs.org/'
          scope: '@ivuorinen'
```

## 📥 Inputs

| Parameter       | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | Required | Default                       |
| --------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | ----------------------------- |
| `extra-plugins` | Extra semantic-release plugins: npm package specs (name or name@version) separated by whitespace or newlines. Version ranges can use ^ or ~, but not > or <. semantic-release, its default plugins, @semantic-release/changelog, @semantic-release/git, conventional-changelog-conventionalcommits and @actions/core, which sets the outputs, install from this action's package-lock.json, at their locked versions and integrity hashes, with no install scripts. These plugins install after them into the same directory, in a step that holds neither the GitHub nor the npm token: from the registry unlocked, also with no install scripts, and a version one needs, or a spec naming a locked package, can replace a locked package's. semantic-release loads plugins from that directory before the repository's own, in the step that holds both tokens. With id-token: write, any step of the job can request an OIDC token, these two included. | ❌       | -                             |
| `extra_plugins` | Deprecated: the old name of extra-plugins. It applies when extra-plugins is left out or empty.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | ❌       | -                             |
| `github-token`  | GitHub token for the checkout and for creating releases, tags, and PR comments. The repository's code, such as the plugins and config semantic-release loads, runs in the step that holds the token, so run the action only on refs whose code you trust. Defaults to the workflow token.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | ❌       | -                             |
| `github_token`  | Deprecated: the old name of github-token. It applies when github-token is left out or empty.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | ❌       | -                             |
| `node-version`  | Node.js version to use when .nvmrc is not present, such as 24 (empty: the version pinned in this action). semantic-release runs on the Node.js the action sets up, from .nvmrc, this input or the pin, and the step fails before any release on a version outside semantic-release's engines range.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | ❌       | -                             |
| `npm-token`     | NPM token for publishing, in any format the registry issues. Must not contain whitespace or control characters. The repository's code, such as the plugins and config semantic-release loads, runs in the step that holds the token, so run the action only on refs whose code you trust.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | ✅       | -                             |
| `npm_token`     | Deprecated: the old name of npm-token. It applies when npm-token is left out or empty.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | ❌       | -                             |
| `registry-url`  | Registry URL for publishing. Must be https:// (http:// only for localhost or 127.0.0.1), with no credentials, query, or fragment.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           | ❌       | `https://registry.npmjs.org/` |
| `scope`         | Package scope to use.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       | ❌       | `@ivuorinen`                  |

## 📤 Outputs

| Parameter               | Description                            |
| ----------------------- | -------------------------------------- |
| `new-release-published` | Whether a new release was published.   |
| `new-release-version`   | The new release version, if published. |

## 🔐 Permissions

This action requires the following permissions:

| Permission      | Access Level |
| --------------- | ------------ |
| `contents`      | `write`      |
| `id-token`      | `write`      |
| `issues`        | `write`      |
| `pull-requests` | `write`      |

**Usage in workflow:**

```yaml
permissions:
  contents: write
  id-token: write
  issues: write
  pull-requests: write
```

## 💡 Examples

<details>
<summary>Basic Usage</summary>

```yaml
- name: NPM Semantic Release
  uses: ivuorinen/actions/npm-semantic-release@<40-char-sha> # vYYYY.MM.DD
  with:
    extra-plugins: '@semantic-release/git@10.0.1'
    github-token: '${{ github.token }}'
    node-version: '24'
    npm-token: '${{ secrets.NPM_TOKEN }}'
    registry-url: 'https://registry.npmjs.org/'
    scope: '@ivuorinen'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: NPM Semantic Release with custom settings
  uses: ivuorinen/actions/npm-semantic-release@<40-char-sha> # vYYYY.MM.DD
  with:
    extra-plugins: '@semantic-release/git@10.0.1'
    github-token: '${{ github.token }}'
    node-version: '24'
    npm-token: '${{ secrets.NPM_TOKEN }}'
    registry-url: 'https://registry.npmjs.org/'
    scope: '@ivuorinen'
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
