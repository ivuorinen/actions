# GitHub Actions Monorepo - AI Coding Instructions

## Project Architecture

This is a **flat-structure GitHub Actions monorepo** of self-contained actions. Each action directory contains:

- `action.yml` - Action definition with inputs/outputs/branding
- `README.md` - Auto-generated documentation
- `validate.py` - Auto-generated, self-contained pure-stdlib input validator (do not edit manually; run via `python3 validate.py`)

**Core principle**: Actions are designed for external consumption, pinned to a commit SHA with the release tag in a
comment, `ivuorinen/actions/action-name@<40-char-sha> # vYYYY.MM.DD`, or to the release tag `@vYYYY.MM.DD` alone, which
GitHub does not lock.

## Essential Workflows

### Development Commands

```bash
make all           # Tools, validators, docs, catalog, format, lint and pre-commit (no tests)
make dev           # Quick dev cycle: format + lint only
make test          # Run all tests (ShellSpec + pytest)
make test-action ACTION=docker-build  # Test specific action
```

### Documentation Generation

- `make docs` auto-generates all README.md files from action.yml using gh-action-readme
- `npm run update-catalog` rebuilds the main README.md action listing
- **Never manually edit** generated sections marked with `<!--LISTING-->`

### Validation System

- Each action with inputs has an auto-generated, self-contained `validate.py` (pure stdlib, no third-party deps) that validates `INPUT_*` env vars and fails with `::error::` + exit 1
- `_validation/` holds the generator sources: `kit/` (canonical check functions, one module per domain — every regex/enum/range),
  `spec.py` (per-action input → check mapping + required inputs), and `generate.py` (inlines checks into each `<action>/validate.py`)
- `make update-validators` regenerates all `validate.py` files; `python3 _validation/generate.py --check` verifies the committed validators are current
- Validator tests live in `_validation/tests/` (pytest)

## Critical Patterns

### Action Structure

```yaml
# All actions follow this schema pattern:
name: Action Name
description: 'Brief description with key features'
branding:
  icon: server # Choose appropriate icon
  color: green # Choose appropriate color

inputs:
  # Required inputs first, then optional with defaults. Names are kebab-case
  some-input:
    description: 'Clear description'
    required: false
    default: 'sensible-default'

outputs:
  # Always include relevant outputs for chaining
  result:
    description: 'What this output contains'
```

### Testing Framework

- **ShellSpec** for action testing in `_tests/unit/`
- **pytest** for Python validation testing
- Use `_tests/shared/` for common test utilities
- Integration tests use `nektos/act` for local GitHub Actions simulation

### Language Version Detection

csharp-build, csharp-lint-check and csharp-publish (.NET), go-build (Go), php-tests (PHP) and python-lint-fix
(Python) detect the language version inline and validate it before use. They read project files such as
`.tool-versions`, `.go-version`, `.php-version`, `.python-version`, `go.mod`, `global.json`, `composer.json`,
`pyproject.toml` and the devcontainer config, and each also takes the version as an input, which its README lists.
pr-lint detects the PHP version the same way but has no version input, and sets up Node 24 when the repository has
a `package.json`. `language-version-detect` detects a version as a separate action and is deprecated.

### Error Handling

- All actions use structured error messages
- Input validators are generated `validate.py` scripts built from `_validation/kit/` checks; each check returns `None` on success or a short reason string on failure
- Shell scripts use POSIX `sh` with `set -eu` (not bash; `set -euo pipefail` is bash-only and forbidden)
- Always provide actionable error messages with context

## Development Standards

### Code Quality (Zero Tolerance)

- All linting must pass: markdownlint, yaml-lint, shellcheck, ruff, pyright, action-validator, editorconfig-checker
  (`make lint`); arbitre runs in the pre-commit hook
- All tests must pass: unit + integration
- No warnings allowed in production
- Use `make all` before committing

### Documentation

- Action descriptions must be concise and feature-focused
- Include examples in README.md (auto-generated from action.yml)
- Update CLAUDE.md for significant architectural changes
- Never edit auto-generated content manually

### Security

- Validate all user-provided input via the action's generated `validate.py` (run it as the first real step); define the rules in `_validation/spec.py` + `_validation/kit/`
- Pin action versions in workflows with commit SHAs
- Follow least-privilege token permissions
- Implement proper secret handling patterns

## Key Files to Reference

- `CLAUDE.md` - Current architectural decisions and action inventory
- `Makefile` - Complete build system with all targets
- `_validation/kit/` - Canonical validation check functions (regex/enum/range patterns)
- `_validation/spec.py` - Per-action input → check mapping and required inputs
- `_tests/shared/` - Testing utilities and patterns
- `_tools/fix-local-action-refs.py` - Reference resolution tooling

## Anti-Patterns to Avoid

- **Don't** manually edit generated `validate.py` files (edit `_validation/spec.py`/`_validation/kit/`, then run `make update-validators`)
- **Don't** edit README.md between `<!--LISTING-->` markers
- **Don't** create actions without proper input validation
- **Don't** skip the `make all` verification step
- **Don't** reference an internal action in an `action.yml` other than as `ivuorinen/actions/<name>@<40-char-sha>`;
  workflows use `./<name>`, never `../<name>`

## Integration Points

Actions are designed for composition:

1. **Linting actions** (eslint-lint, biome-lint) validate code quality
2. **Build actions** (docker-build, go-build) create artifacts
3. **Publishing actions** (npm-publish, docker-publish) deploy results

Pass one action's outputs to the next action as inputs.
