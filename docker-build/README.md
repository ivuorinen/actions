# Docker Build

![package](https://img.shields.io/badge/icon-package-blue) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Builds a Docker image for multiple architectures with enhanced security and reliability. Uses the runner's Docker Buildx, which GitHub's Ubuntu runners have, unless buildx-version names a release to
> download.

## 🚀 Quick Start

```yaml
name: My Workflow
on: [push, pull_request]

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      id-token: write
      packages: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - name: Docker Build
        uses: ivuorinen/actions/docker-build@<40-char-sha> # vYYYY.MM.DD
        with:
          architectures: 'linux/amd64,linux/arm64,linux/arm/v7,linux/arm/v6'
          auto-detect-platforms: 'false'
          build-args: 'NODE_ENV=production,VERSION=1.0.0'
          build-contexts: 'shared=./shared,base=docker-image://alpine:3.20'
          buildkit-version: 'v0.34.2'
          buildx-version: 'v0.38.2'
          cache-export: 'type=gha,mode=max'
          cache-from: 'type=gha,mode=max'
          cache-import: 'type=gha,mode=max'
          cache-mode: 'max'
          context: '.'
          dockerfile: 'Dockerfile'
          dry-run: 'false'
          image-name: 'myapp'
          max-retries: '3'
          network: 'default'
          platform-build-args: '{"linux/amd64": "ARCH=amd64", "linux/arm64": "ARCH=arm64,LIB=aarch64"}'
          push: 'true'
          scan-image: 'false'
          secrets: 'npmrc=.npmrc'
          sign-image: 'false'
          tag: 'v1.0.0'
          token: '${{ github.token }}'
          verbose: 'false'
```

## 📥 Inputs

| Parameter               | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | Required | Default                                             |
| ----------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | --------------------------------------------------- |
| `architectures`         | Comma-separated list of architectures to build for.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          | ❌       | `linux/amd64,linux/arm64,linux/arm/v7,linux/arm/v6` |
| `auto-detect-platforms` | Build for every Linux platform the builder supports, as docker buildx inspect lists them, instead of architectures, which is used when it lists none (lowercase true or false)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               | ❌       | `false`                                             |
| `build-args`            | Build arguments in format KEY=VALUE,KEY2=VALUE2, on one line. A VALUE may contain spaces, but no comma or newline. A value can stay in the history of the image, which a push publishes, and in the build log, so pass credentials with secrets instead.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | ❌       | -                                                   |
| `build-contexts`        | Additional build contexts as name=value,name2=value2, on one line. Each value is a workspace-relative path (spaces allowed, no comma or newline), oci-layout://relative-path, docker-image://, target:, or a Git/HTTP URL. An oci-layout path holds no : or @ before its tag and digest, and names a directory the action can read in full, holding no symlink.                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | ❌       | -                                                   |
| `buildkit-version`      | BuildKit image tag (e.g., v0.34.2), optionally followed by @sha256: and the image digest. Empty uses the digest this action pins. Buildx runs the image privileged, and a tag without a digest can be pushed again with other contents.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | ❌       | -                                                   |
| `buildx-version`        | Docker Buildx version to install (e.g., v0.38.2), or "latest" for the newest release. It is downloaded from GitHub with no digest or signature check, and never restored from the Actions cache, though a self-hosted runner's tool cache can keep an earlier download. Empty uses the runner's Buildx and fails when the runner has none.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | ❌       | -                                                   |
| `cache-export`          | Export cache destination, one spec on one line (e.g., type=gha,mode=max). Replaces the per-image, per-ref registry cache export, and unlike it is written on every event: a pull_request_target, issue_comment or workflow_run run shares the default branch's cache scope, so set it only where later builds may import what such a run writes. When platform-build-args has each platform built on its own, every one of those builds writes this spec as given, so a spec naming one location keeps only the last platform's cache. A type=local dest must resolve inside the workspace or RUNNER_TEMP, and if it exists be a directory the action can read in full, holding no symlink. One inside the build context is part of the context of each later build, such as the next platform's or a retry, so RUNNER_TEMP suits it better. | ❌       | -                                                   |
| `cache-from`            | External cache source, one spec on one line (e.g., type=registry,ref=user/app:cache). A type=local src must resolve inside the workspace or RUNNER_TEMP, and if it exists be a directory the action can read in full, holding no symlink.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    | ❌       | -                                                   |
| `cache-import`          | Import cache source, one spec on one line (e.g., type=gha). A type=local src must resolve inside the workspace or RUNNER_TEMP, and if it exists be a directory the action can read in full, holding no symlink.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | ❌       | -                                                   |
| `cache-mode`            | Cache mode for build layers (min, max, or inline). max also exports the layers of every intermediate stage, and the cache package of a public repository is public, so pass credentials with secrets, never in a stage.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | ❌       | `max`                                               |
| `context`               | Docker build context path, relative to the workspace. Remote sources are rejected.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           | ❌       | `.`                                                 |
| `dockerfile`            | Path to the Dockerfile, relative to the workspace. Remote sources are rejected.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | ❌       | `Dockerfile`                                        |
| `dry-run`               | Perform a dry run without actually building (lowercase true or false)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | ❌       | `false`                                             |
| `image-name`            | The name of the Docker image to build. Defaults to ghcr.io/OWNER/REPO, lower-cased, the registry the action logs in to; set it when the repository name is not a valid image name (for example .github).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | ❌       | -                                                   |
| `max-retries`           | Maximum number of retry attempts for build and push operations (1-10, must not be empty)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | ❌       | `3`                                                 |
| `network`               | Network mode for build (host, none, or default)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | ❌       | `default`                                           |
| `platform-build-args`   | JSON object giving platforms build arguments of their own, each value in build-args' format, e.g. {"linux/arm64": "ARCH=arm64,LIB=aarch64"}. They follow build-args, so a key in both takes the platform's value. A value can stay in the history of the image, which a push publishes, and in the build log, so pass credentials with secrets instead. Each key is one of the platforms architectures accepts, and must be requested in architectures or, with auto-detect-platforms, detected, or the step fails; push false builds only the first platform. When push is true and there are several platforms, each is built and pushed on its own, with registry cache tags of its own, and docker buildx imagetools create, from Buildx v0.32.0, joins them under the tag.                                                              | ❌       | -                                                   |
| `push`                  | Whether to push the image after building (lowercase true or false). Also enables the per-image registry build cache at ghcr.io/OWNER/REPO/cache/IMAGE: every build reads the default branch's tag, and only push, schedule and workflow_dispatch runs write their ref's tag. The first push of each image creates its cache package, so an organization should limit who can create packages in its namespace.                                                                                                                                                                                                                                                                                                                                                                                                                               | ❌       | `true`                                              |
| `sbom-format`           | Deprecated: has no effect, because BuildKit SBOM attestations are always SPDX JSON. A value set here must still be spdx-json. The SBOM and provenance attestations are attached only when push is true.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | ❌       | `spdx-json`                                         |
| `scan-image`            | Scan built image for vulnerabilities (lowercase true or false), with a Trivy release binary checked against a SHA-256 digest this action pins                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | ❌       | `false`                                             |
| `secrets`               | Build secrets in format id=path,id2=path2, on one line. Each path is a file relative to the workspace (spaces allowed, no comma or newline).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | ❌       | -                                                   |
| `sign-image`            | Sign the built image with cosign (lowercase true or false)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | ❌       | `false`                                             |
| `tag`                   | Docker image tag: letters, digits, _ . and -, up to 128 characters, not starting with . or -                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | ✅       | -                                                   |
| `token`                 | GitHub token for authentication. Defaults to the workflow token.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             | ❌       | -                                                   |
| `verbose`               | Enable plain build progress and print BuildKit daemon debug logs in the job log (lowercase true or false)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    | ❌       | `false`                                             |

## 📤 Outputs

| Parameter         | Description                                                                                                                                                                                                                                                                                    |
| ----------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `build-time`      | Total build time in seconds                                                                                                                                                                                                                                                                    |
| `image-digest`    | When push is true, the digest of the pushed manifest. Attestations make that an OCI index even for one platform, so it is the digest the tag points at, not a per-platform image. When push is false, the local image ID.                                                                      |
| `metadata`        | Build metadata in JSON format, without the build's provenance. When platform-build-args has each platform built on its own, the metadata docker buildx imagetools create writes for the image that joins them.                                                                                 |
| `platform-matrix` | Build status per platform in JSON format                                                                                                                                                                                                                                                       |
| `platforms`       | Comma-separated platforms in the built image, e.g. linux/amd64,linux/arm/v7. Attestation manifests are not listed.                                                                                                                                                                             |
| `sbom-location`   | Deprecated: always empty, because buildx reports no SBOM location. The SBOM is an attestation on the pushed image; read it with docker buildx imagetools inspect IMAGE --format "{{ json .SBOM.SPDX }}", or for a multi-platform image --format '{{ json (index .SBOM "linux/amd64").SPDX }}'. |
| `scan-results`    | Vulnerability scan results if scanning enabled                                                                                                                                                                                                                                                 |
| `signature`       | Digest reference (image@sha256:...) of the signed image if signing enabled                                                                                                                                                                                                                     |

## 🔐 Permissions

This action requires the following permissions:

| Permission | Access Level |
| ---------- | ------------ |
| `contents` | `read`       |
| `id-token` | `write`      |
| `packages` | `write`      |

**Usage in workflow:**

```yaml
permissions:
  contents: read
  id-token: write
  packages: write
```

## 💡 Examples

<details>
<summary>Basic Usage</summary>

```yaml
- name: Docker Build
  uses: ivuorinen/actions/docker-build@<40-char-sha> # vYYYY.MM.DD
  with:
    architectures: 'linux/amd64,linux/arm64,linux/arm/v7,linux/arm/v6'
    auto-detect-platforms: 'false'
    build-args: 'NODE_ENV=production,VERSION=1.0.0'
    build-contexts: 'shared=./shared,base=docker-image://alpine:3.20'
    buildkit-version: 'v0.34.2'
    buildx-version: 'v0.38.2'
    cache-export: 'type=gha,mode=max'
    cache-from: 'type=gha,mode=max'
    cache-import: 'type=gha,mode=max'
    cache-mode: 'max'
    context: '.'
    dockerfile: 'Dockerfile'
    dry-run: 'false'
    image-name: 'myapp'
    max-retries: '3'
    network: 'default'
    platform-build-args: '{"linux/amd64": "ARCH=amd64", "linux/arm64": "ARCH=arm64,LIB=aarch64"}'
    push: 'true'
    scan-image: 'false'
    secrets: 'npmrc=.npmrc'
    sign-image: 'false'
    tag: 'v1.0.0'
    token: '${{ github.token }}'
    verbose: 'false'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: Docker Build with custom settings
  uses: ivuorinen/actions/docker-build@<40-char-sha> # vYYYY.MM.DD
  with:
    architectures: 'linux/amd64,linux/arm64,linux/arm/v7,linux/arm/v6'
    auto-detect-platforms: 'false'
    build-args: 'NODE_ENV=production,VERSION=1.0.0'
    build-contexts: 'shared=./shared,base=docker-image://alpine:3.20'
    buildkit-version: 'v0.34.2'
    buildx-version: 'v0.38.2'
    cache-export: 'type=gha,mode=max'
    cache-from: 'type=gha,mode=max'
    cache-import: 'type=gha,mode=max'
    cache-mode: 'max'
    context: '.'
    dockerfile: 'Dockerfile'
    dry-run: 'false'
    image-name: 'myapp'
    max-retries: '3'
    network: 'default'
    platform-build-args: '{"linux/amd64": "ARCH=amd64", "linux/arm64": "ARCH=arm64,LIB=aarch64"}'
    push: 'true'
    scan-image: 'false'
    secrets: 'npmrc=.npmrc'
    sign-image: 'false'
    tag: 'v1.0.0'
    token: '${{ github.token }}'
    verbose: 'false'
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
