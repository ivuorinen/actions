# Docker Publish

![upload-cloud](https://img.shields.io/badge/icon-upload-cloud-blue) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Simple wrapper to publish Docker images to GitHub Packages and/or Docker Hub. Uses the runner's Docker Buildx, which GitHub's Ubuntu runners have, and fails on a runner without it rather than
> download one unverified.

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
      - name: Docker Publish
        uses: ivuorinen/actions/docker-publish@<40-char-sha> # vYYYY.MM.DD
        with:
          build-args: 'NODE_ENV=production'
          context: '.'
          dockerfile: 'Dockerfile'
          dockerhub-token: '${{ secrets.DOCKERHUB_TOKEN }}'
          dockerhub-username: 'github-actions'
          image-name: 'myapp'
          platforms: 'linux/amd64,linux/arm64'
          push: 'true'
          registry: 'both'
          tags: 'latest'
          token: '${{ github.token }}'
```

## 📥 Inputs

| Parameter            | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           | Required | Default                   |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | ------------------------- |
| `build-args`         | Build arguments (newline-separated KEY=VALUE pairs). Pass no credential here: a value can stay in the history of the image, which a push publishes, in the build log, and in a file any stage writes, since the Actions cache keeps every stage's layers; docker-build takes credentials through its secrets input. The image's provenance attestation is min-level, which records no build argument's value, and the build summary, its record artifact and the provenance in the metadata output, which would record them, are off. | ❌       | -                         |
| `context`            | Build context path, relative to the workspace. Remote sources are rejected.                                                                                                                                                                                                                                                                                                                                                                                                                                                           | ❌       | `.`                       |
| `dockerfile`         | Path to Dockerfile, relative to the workspace. Remote sources are rejected.                                                                                                                                                                                                                                                                                                                                                                                                                                                           | ❌       | `Dockerfile`              |
| `dockerhub-token`    | Docker Hub token (required if publishing to Docker Hub). Must not contain whitespace or control characters.                                                                                                                                                                                                                                                                                                                                                                                                                           | ❌       | -                         |
| `dockerhub-username` | Docker Hub username (required if publishing to Docker Hub)                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | ❌       | -                         |
| `image-name`         | Docker image name (defaults to repository name)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       | ❌       | -                         |
| `platforms`          | Platforms to build for (comma-separated)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | ❌       | `linux/amd64,linux/arm64` |
| `push`               | Whether to push the image (lowercase true or false)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | ❌       | `true`                    |
| `registry`           | Registry to publish to (dockerhub, github, or both)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | ❌       | `both`                    |
| `tags`               | Comma-separated list of tags with no spaces (e.g., latest,v1.0.0)                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | ❌       | `latest`                  |
| `token`              | GitHub token for authentication (for GitHub registry). Defaults to the workflow token.                                                                                                                                                                                                                                                                                                                                                                                                                                                | ❌       | -                         |

## 📤 Outputs

| Parameter    | Description                                                   |
| ------------ | ------------------------------------------------------------- |
| `digest`     | Image digest                                                  |
| `image-name` | Full image name with registry                                 |
| `metadata`   | Build metadata in JSON format, without the build's provenance |
| `tags`       | Tags that were published                                      |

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
- name: Docker Publish
  uses: ivuorinen/actions/docker-publish@<40-char-sha> # vYYYY.MM.DD
  with:
    build-args: 'NODE_ENV=production'
    context: '.'
    dockerfile: 'Dockerfile'
    dockerhub-token: '${{ secrets.DOCKERHUB_TOKEN }}'
    dockerhub-username: 'github-actions'
    image-name: 'myapp'
    platforms: 'linux/amd64,linux/arm64'
    push: 'true'
    registry: 'both'
    tags: 'latest'
    token: '${{ github.token }}'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: Docker Publish with custom settings
  uses: ivuorinen/actions/docker-publish@<40-char-sha> # vYYYY.MM.DD
  with:
    build-args: 'NODE_ENV=production'
    context: '.'
    dockerfile: 'Dockerfile'
    dockerhub-token: '${{ secrets.DOCKERHUB_TOKEN }}'
    dockerhub-username: 'github-actions'
    image-name: 'myapp'
    platforms: 'linux/amd64,linux/arm64'
    push: 'true'
    registry: 'both'
    tags: 'latest'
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
