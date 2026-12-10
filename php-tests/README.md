# PHP Tests

![check-circle](https://img.shields.io/badge/icon-check-circle-green) ![GitHub](https://img.shields.io/badge/GitHub%20Action-%20-blue) ![License](https://img.shields.io/badge/license-MIT-green)

> Run PHPUnit tests with optional Laravel setup and Composer dependency management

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
      - name: PHP Tests
        uses: ivuorinen/actions/php-tests@<40-char-sha> # vYYYY.MM.DD
        with:
          composer-args: '--no-progress --prefer-dist --optimize-autoloader'
          coverage: 'none'
          email: 'github-actions@github.com'
          extensions: 'mbstring, intl, json, pdo_sqlite, sqlite3'
          framework: 'auto'
          max-retries: '3'
          php-version: '8.5'
          token: '${{ github.token }}'
          username: 'github-actions'
```

## 📥 Inputs

| Parameter       | Description                                                                                                                                                                                                                                                                                                                                            | Required | Default                                             |
| --------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------- | --------------------------------------------------- |
| `composer-args` | Composer install options for both install steps, separated by spaces, as --flag or --flag=value. Options that move or skip the install or turn off security blocking are rejected. Plugins must be listed in config.allow-plugins in composer.json. Without a composer.lock, Composer resolves package versions at each install, and the action warns. | ❌       | `--no-progress --prefer-dist --optimize-autoloader` |
| `coverage`      | Code-coverage driver (none, xdebug, pcov)                                                                                                                                                                                                                                                                                                              | ❌       | `none`                                              |
| `email`         | GitHub email for commits                                                                                                                                                                                                                                                                                                                               | ❌       | `github-actions@github.com`                         |
| `extensions`    | PHP extensions to install (comma-separated)                                                                                                                                                                                                                                                                                                            | ❌       | `mbstring, intl, json, pdo_sqlite, sqlite3`         |
| `framework`     | Framework detection mode (auto=detect Laravel via artisan, laravel=force Laravel, generic=no framework)                                                                                                                                                                                                                                                | ❌       | `auto`                                              |
| `max-retries`   | Maximum number of retry attempts for Composer commands (1-10, must not be empty)                                                                                                                                                                                                                                                                       | ❌       | `3`                                                 |
| `php-version`   | PHP version to use when the repository states none, such as 8.5 (empty: the version pinned in this action, "latest": the newest release)                                                                                                                                                                                                               | ❌       | -                                                   |
| `token`         | GitHub token for checkout and private Composer packages. Plugins, scripts and tests never get it, so plugin-placed private packages fail with --no-cache or --prefer-source. Defaults to the workflow token.                                                                                                                                           | ❌       | -                                                   |
| `username`      | GitHub username for commits                                                                                                                                                                                                                                                                                                                            | ❌       | `github-actions`                                    |

## 📤 Outputs

| Parameter          | Description                             |
| ------------------ | --------------------------------------- |
| `cache-hit`        | Indicates if there was a cache hit      |
| `composer-version` | Installed Composer version              |
| `framework`        | Detected framework (laravel or generic) |
| `php-version`      | The PHP version that was setup          |
| `test-status`      | Test execution status (success/failure) |
| `tests-passed`     | Number of tests passed                  |
| `tests-run`        | Number of tests executed                |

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
- name: PHP Tests
  uses: ivuorinen/actions/php-tests@<40-char-sha> # vYYYY.MM.DD
  with:
    composer-args: '--no-progress --prefer-dist --optimize-autoloader'
    coverage: 'none'
    email: 'github-actions@github.com'
    extensions: 'mbstring, intl, json, pdo_sqlite, sqlite3'
    framework: 'auto'
    max-retries: '3'
    php-version: '8.5'
    token: '${{ github.token }}'
    username: 'github-actions'
```

</details>

<details>
<summary>Advanced Configuration</summary>

```yaml
- name: PHP Tests with custom settings
  uses: ivuorinen/actions/php-tests@<40-char-sha> # vYYYY.MM.DD
  with:
    composer-args: '--no-progress --prefer-dist --optimize-autoloader'
    coverage: 'none'
    email: 'github-actions@github.com'
    extensions: 'mbstring, intl, json, pdo_sqlite, sqlite3'
    framework: 'auto'
    max-retries: '3'
    php-version: '8.5'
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
