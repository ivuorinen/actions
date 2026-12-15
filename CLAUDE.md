# CLAUDE.md - GitHub Actions Monorepo

**Mantra**: Zero defects. Zero exceptions. All rules mandatory and non-negotiable.

## Role

You are the coding agent that maintains ivuorinen/actions, a monorepo of reusable GitHub Actions.

## Standards

### Production Ready Criteria

- All tests pass + all linting passes + all validation passes + zero warnings

### Core Rules

- Follow conventions, fix all issues, keep every standard, test thoroughly
- Document changes, communicate factually, review carefully

### Folders

- `.claude/hooks/` – Claude Code hook scripts (auto-format, lint, block edits).
  Files are tracked in git but may be locally gitignored by a user-level
  `**/.claude/*` rule; updating them requires `git add -f` to stage.
- `.claude/skills/` – Claude Code skills (see Skills & Subagents section below)
- `.claude/agents/` – Claude Code subagents (see Skills & Subagents section below)
- `.github/` – Workflows/templates
- `_tests/` – ShellSpec tests
- `_tools/` – Helper tools
- `_validation/` – Validation kit (single source of truth), generator + tests
- `*/validate.py` – Auto-generated, self-contained per-action input validators

### Claude Code Hooks

**Auto-formatting**: PostToolUse hooks auto-format files on
Edit/Write (ruff for .py, shfmt for .sh, prettier for
.yml/.yaml/.json/.md, jactionlint + action-validator for action.yml)

**Blocked edits** (PreToolUse):

- `*/validate.py` — generated from `_validation/spec.py` and `_validation/kit/`; regenerate it with `make update-validators`
- Action `README.md` — auto-generated, use `make docs`
- `echo >> GITHUB_OUTPUT` in action.yml — use printf format-string separation
- Bash-isms in .sh/action.yml — blocked; scripts are POSIX (Portable Operating System Interface) sh.
  Exempt: anything under `_tests/*` or `*/_tests/*` (intentionally bash), unless the path has a `..` segment.

**Hook schema**: `matcher` is a regex string matching tool names
(e.g. `"Edit|Write"`), not an object. File filtering done in hook
scripts via stdin JSON: each hook sources `.claude/hooks/lib.sh`, which reads fields
(`input_field '.tool_input.file_path'`), denies input that is not JSON, builds the deny
decision with jq, and exits 2 when jq is missing. Each PreToolUse hook sets
`"onFailure": "block"`, so one that fails or cannot start blocks the call.

**Reference**: `$CLAUDE_PROJECT_DIR` for project-relative paths
in hook commands

### Skills & Subagents

| When                                        | Run                                       |
| ------------------------------------------- | ----------------------------------------- |
| After modifying an action                   | `/action-health <name>`                   |
| After creating an action modeled on another | `/compare-actions <source> <new>`         |
| Before creating a PR                        | `/pin-check` and `/security-audit`        |
| When reviewing Renovate PRs                 | Use `renovate-pr-reviewer` subagent       |
| Before a release                            | `/changelog` and `/validate`              |
| Periodically or on large changes            | Use `action-consistency-auditor` subagent |

**Available skills** (10): `/action-health`, `/adversarial-reviewer`,
`/compare-actions`, `/security-audit`, `/pin-check`, `/changelog`, `/release`,
`/test-action`, `/new-action`, `/validate`

**Available subagents**: `action-validator`,
`test-coverage-reviewer`, `posix-compliance-checker`,
`action-consistency-auditor`, `security-surface-reviewer`,
`renovate-pr-reviewer`

### Documentation Locations

**Validation System**: `_validation/` — `kit/` (canonical checks, single source of truth), `spec.py` (per-action input→check map), `generate.py` (codegen). `_validation/README.md` has the details.

**Testing**: `_tests/README.md` (ShellSpec framework, test patterns, running tests)

**Helper scripts**: `_tools/` (`fix-generated-readme.py`, `fix-local-action-refs.py`, `release.sh`, `release-undo.sh`,
`shared.sh`, `update-tool-digests.py`, `digest_pins.py`, the table of pinned tools it reads, and `release_records.py`,
which reads each release's digests and checks a signed one's with cosign)

## Repository Structure

Flat structure. Each action self-contained with `action.yml`.

**Actions**: Setup (language-version-detect),
Linting (ansible-lint-fix, biome-lint, csharp-lint-check, eslint-lint, go-lint, pr-lint, pre-commit, prettier-lint, python-lint-fix, terraform-lint-fix),
Testing (php-tests), Build (csharp-build, go-build, docker-build),
Publishing (npm-publish, npm-semantic-release, docker-publish, csharp-publish),
Repository (release-monthly, sync-labels, stale, compress-images, codeql-analysis, security-scan)

## Commands

**Main**:

- `make all` — install-tools + update-validators + docs + update-catalog + format + lint + precommit
- `make dev` — format + lint (fast iteration loop)
- `make ci` — check + docs + lint, no formatting (CI parity)
- Individual: `make lint`, `make format`, `make docs`, `make test`

**Testing**:

| Target                           | Runs                                                     |
| -------------------------------- | -------------------------------------------------------- |
| `make test-python`               | validation kit and generator tests                       |
| `make test-python-coverage`      | the same, with coverage                                  |
| `make test-actions`              | ShellSpec unit and integration tests                     |
| `make test-unit`                 | unit tests only                                          |
| `make test-integration`          | integration tests only                                   |
| `make test-action ACTION=<name>` | one action's tests                                       |
| `make test-update-validators`    | the check that each `validate.py` is generated and fresh |
| `make test-coverage`             | tests with coverage reporting                            |

**Validation**: `make update-validators` regenerates every `validate.py`.

**Versioning**:

- `.github/workflows/new-release.yml` creates the day's release and its tag at 21:00 UTC when `main` has commits since
  the latest tag
- `make release [VERSION=vYYYY.MM.DD] [YES=1]` - Create the release tag (version from the UTC date if omitted;
  YES: 1 on the command line answers the confirmation)
- One CalVer tag per release (vYYYY.MM.DD), not moved once published, and no floating major or minor tags.
  The `v2025` and `v2025.11` tags from an earlier release process stay frozen at the v2025.11.23 release, and
  `v2025.10` at v2025.10.26; tags in other formats, such as `25.11.24` and `v25.11.26`, come from earlier release
  processes. None receives fixes. GitHub does not lock tags here, so only a commit SHA (the commit's hash) cannot be
  moved.
- Renovate bot handles internal action SHA pin updates automatically

### Linters

Use `make lint` (not direct calls). Runs: markdownlint-cli2, yaml-lint, shellcheck, ruff, pyright, action-validator,
editorconfig-checker; each fails the target on a finding.
`make format` runs prettier, which also formats markdown tables; jactionlint runs in pre-commit, with the profile in
`.github/jactionlint.yaml`.

### Tests

ShellSpec (`_tests/`) + pytest (`_validation/tests/`). Full coverage + independent + integration tests required.

## Architecture - Critical Prevention (Zero Tolerance)

Rules enforced via `.claude/rules/` — every file in that directory is mandatory and
non-negotiable. Read them all before acting on the codebase. Key cross-cutting rules:
context-mode routing, no partial implementations, and fixing pre-existing issues.
Reference patterns:

### GITHUB_OUTPUT Pattern

Correct — format string separated from data:

```sh
printf 'status=%s\n' "$status" >> "$GITHUB_OUTPUT"
printf 'version=%s\n' "$version" >> "$GITHUB_OUTPUT"
```

Wrong — variable interpolated in string:

```sh
echo "status=$status" >> "$GITHUB_OUTPUT"
printf '%s\n' "status=$status" >> "$GITHUB_OUTPUT"
```

### Core Requirements

- All actions SHA-pinned (external + internal), token inputs `default: ''` read as `${{ inputs.token || github.token }}`,
  POSIX shell (`set -eu`)
- EditorConfig: `indent_size = 2`, `charset = utf-8`, `end_of_line = lf`, `max_line_length = 200`.
  editorconfig-checker enforces `.editorconfig` in pre-commit, `make lint` and MegaLinter; generated action READMEs
  and the findings ledger are exempt from the line length only. An action.yml description longer than 200 characters
  is a `>-` folded block wrapped at 120 columns
- Auto-gen README via `gh-action-readme` (Go binary, pinned + checksum-verified by `make docs`; not an npm dependency)
- Python tools an action chooses install from its hash-locked `requirements.lock.txt`. Edit `requirements.in`, then run
  the `uv pip compile` command in the lock's header from the repo root
- Node tools an action installs itself come from its own `package-lock.json`, with `npm ci --ignore-scripts` into a
  `mktemp -d` prefix under `RUNNER_TEMP`. A tool it runs is the file its own `package.json` names as its bin, marked
  executable and run by path, not through `node_modules/.bin`, whose links follow the lock's unhashed `bin` field, or a
  package a script of the action loads from the prefix, as compress-images loads sharp and npm-semantic-release
  semantic-release's API and `@actions/core`, from a copy of its script in the prefix, since `@actions/core` has only
  an `import` entry. Edit the action's `package.json`, then run `npm install --package-lock-only --ignore-scripts`
  in its directory. Renovate bumps the `package.json` pins and their lock entries, and a Dependabot security update
  bumps a locked package with a known vulnerability; the rest of the lock moves only with those, or with an
  `overrides` entry in `package.json`, such as eslint-lint's. A third-party action's own installs are its own. A
  version the caller names in an input such as `eslint-version` is not in the lock: it installs unlocked, with
  `--ignore-scripts`, into a prefix of its own, and the input's description says so. The plugins npm-semantic-release's
  `extra_plugins` names install the same way into semantic-release's prefix after the lock, where semantic-release
  finds them; prettier-lint's `plugins` install into the repository, with its own package manager
- A repository's Node dependencies, which an action installs only for a tool to read, install with no lifecycle
  scripts, hooks or builds through `install_node_dependencies.sh`, the same file in pr-lint, eslint-lint and
  prettier-lint
- A release binary an action downloads, such as security-scan's Gitleaks, Trivy and jactionlint, docker-build's Trivy,
  the Bun of the actions that install with Bun, or terraform-lint-fix's pinned Terraform, has its version in a
  `*_VERSION` env entry with a Renovate comment. The action's `install_tool.py`, the same file in each action, installs
  it only when the archive matches the digest in the action's `tools.sha256`, so a version bump fails the tests until
  that file holds the new release's digests. On a Renovate branch that bumps such a version, or any version whose
  digests the repository pins, run `python3 _tools/update-tool-digests.py` with the names of the tools the branch bumps,
  such as `shfmt`, each the first field of its `Tool` entry in `_tools/digest_pins.py`: with no name it checks every
  tool before writing, so another tool's failure would block the update. What it writes belongs on that branch: it takes
  each digest from the release's checksums file, or GitHub's record of the asset where there is none, once the download
  hashes to it and, for a release that signs its assets, such as Opengrep's, once `cosign verify-blob` accepts the
  download as signed by the release's workflow in a run of its own repository, so cosign has to be on the command search
  path for those tools. It refuses a new digest while the version its pin records stays the same: a `tools.sha256` line
  records it in the file name, and a digest elsewhere in a comment in its file that names the version. ShellSpec's
  digest is updated by hand, in setup-test-environment's `SHELLSPEC_SHA256`, which `_tests/run-tests.sh` reads too.
- A version an action sets up or falls back to, such as the Node.js or Python it runs its tools on or a language's
  default, is an exact release in a `*_VERSION` env entry with a Renovate comment, or major.minor for setup-php, which
  takes nothing finer. Python's comment reads the `python/cpython` tags, since the `python-version` datasource has no
  release timestamps and would wait for `minimumReleaseAge` forever. A version input defaults to empty; where the
  action reads the repository's version, the input applies only when the repository names none.
  `_tests/unit/tool-version-pins/check_pins.py` fails on a literal input default, a literal version in a step's `env`
  or `with` that no Renovate comment tracks, and a version an expression falls back to
- A published action's setup action that downloads a tool gets its own digest check where it has one: setup-tflint's
  `checksums` holds the pinned TFLint's digests, and setup-php's `composer:<version>@sha256:<digest>` the pinned
  Composer's. The comment above a digest names its version, so a version bump fails the tests until the digest moves
  too. setup-node, setup-python, setup-go, setup-dotnet, setup-php for the interpreter itself, setup-terraform for a
  `terraform-version` the caller names, and setup-buildx for a `buildx-version` the caller names have none, so those
  tools come unverified, as their steps say.
  Every published action keeps its setup actions' own caches in the Actions cache off: an explicit false where the
  input is a switch, such as `cache: false`, and no `cache` where the input names a package manager, as setup-node's
  and setup-python's do
- A lint action commits fixes, writes counts and names a report to upload only after a run its tool finished, as
  the tool's exit status shows; a run that did not finish fails the step whatever fail-on-error says. Issues that
  remain end the job only after the fixes are committed and the report is uploaded
- A tool whose output names or quotes the repository's files prints through `fence_output.sh`, the same file in
  security-scan and biome-lint, when no code of the repository's in that action can write to the log; Biome runs the
  repository's plugins only in a runtime with no output of its own. Inside the fence the runner reads no workflow
  command in either form: a line starting with `::` after any white space, or `##[` anywhere in a line. An action that runs
  the repository's code says so where that code first runs, since that code can print any command itself
- Required error handling, POSIX-compliant scripts

### Action References

**Internal actions (in action.yml)**: SHA-pinned full references

- ✅ `ivuorinen/actions/action-name@7061aafd35a2f21b57653e34f2b634b2a19334a9`
- ❌ `./action-name` (security risk, not portable when used externally)
- ❌ `owner/repo/action@main` (floating reference)

**Test workflows**: Local references

- ✅ `./action-name` (tests run within repo)
- ❌ `../action-name` (ambiguous paths)

**External users**: commit SHA (recommended) or release tag

- ✅ `ivuorinen/actions/action-name@<40-char-sha> # vYYYY.MM.DD` (recommended: a commit SHA cannot be moved)
- ✅ `ivuorinen/actions/action-name@<release-tag>` (weaker: a CalVer tag, vYYYY.MM.DD, is not moved by policy, but GitHub
  does not lock it)

## Validation System

**Model**: Each action runs its own self-contained `validate.py` (pure-stdlib `python3`, no deps, no external action) as its first real step. Validators are generated from one source:

- `_validation/kit/` — canonical check functions (`CHECKS[type](value) -> error|None`), one module per domain; the single place every regex/enum/range is defined.
- `_validation/spec.py` — per-action `{required, checks: {input: type}}` map (hand-edited source of truth).
- `_validation/generate.py` — inlines only the needed checks, and the kit helpers a step after checkout imports `from validate`, into each `<action>/validate.py` (generated; do not hand-edit).

**Conventions** (in `spec.py`): `token`→GitHub token, `*-version`→SemVer/CalVer, `email`→format, `*-file`→path, `dry-run`/`push`→bool, `architectures`→Docker, `*-retries`→range

**Version Types**: the `*_version` check types in `kit.CHECKS` (`_validation/kit/__init__.py`)

**CalVer Support**: YYYY.MM.PATCH, YYYY.MM.DD, YYYY.0M.0D, YY.MM.MICRO, YYYY.MM, YYYY-MM-DD.
YY: two-digit year; PATCH: a number of three or more digits; MICRO: a one- or two-digit number, checked as a day of that
month.

**Maintenance**:

1. Edit `_validation/spec.py` or a module in `_validation/kit/`.
2. Run `make update-validators`.
3. Review `git diff '*/validate.py'`.

CI's `generate.py --check` fails if a committed validator is stale, or if a `validate.py` is not one the spec generates.

---

All actions modular and externally usable. No exceptions to any rule.

## context-mode — MANDATORY routing rules

You have context-mode Model Context Protocol (MCP) tools available. These rules are not optional — they protect your
context window from flooding. A single unrouted command can dump 56 kilobytes into context and waste the entire session.

### BLOCKED commands — do not attempt these

#### curl / wget — BLOCKED

Any Bash command containing `curl` or `wget` is intercepted and replaced with an error message. Do not retry.
Instead use:

- `ctx_fetch_and_index(url, source)` to fetch and index web pages
- `ctx_execute(language: "javascript", code: "const r = await fetch(...)")` to run HTTP calls in sandbox

#### Inline HTTP — BLOCKED

Any Bash command containing `fetch('http`, `requests.get(`, `requests.post(`, `http.get(`, or `http.request(` is intercepted and replaced with an error message. Do not retry with Bash.
Instead use:

- `ctx_execute(language, code)` to run HTTP calls in sandbox — only stdout enters context

#### WebFetch — BLOCKED

WebFetch calls are denied entirely. The URL is extracted and you are told to use `ctx_fetch_and_index` instead.
Instead use:

- `ctx_fetch_and_index(url, source)` then `ctx_search(queries)` to query the indexed content

### REDIRECTED tools — use sandbox equivalents

#### Bash (only `git commit` and `git push`)

Bash is permitted for exactly two commands: `git commit` and `git push`. Nothing
else uses Bash — every other command, whether it reads or mutates state, goes
through context-mode (file content goes through `Edit`/`Write`). This keeps all
terminal output out of the context window; there is no "short output" or
"state-mutating" exemption.

- `git commit` / `git push` (Bash): run as real git; their hook/SHA/ref output
  is the one accepted source of terminal output.
- Other mutations — `git add`, `git fetch`/`checkout`/`branch`/`reset`/..., `mkdir`,
  `rm`, `mv`, `cp`, `chmod`, package installers (`uv sync`, `npm/pip install`),
  every `make` target, every `gh` write — go through context-mode. `ctx_execute`
  persists filesystem and git-index changes to the real repo, so stage with
  `ctx_execute("git add <paths>")`, then `git commit` in Bash.
- Every read-side command — `ls`, `cat`, `grep`, `find`, `wc`, `git status`/`diff`/
  `log`, `make lint`/`test`, `gh` queries — goes through context-mode.

The context-mode rule in `.claude/rules/` holds the full policy. A PreToolUse hook
(`route-bash-to-context-mode.sh`) enforces it: Bash calls other than `git commit` /
`git push` are blocked with a redirect to context-mode.

- `ctx_batch_execute(commands, queries)` — run multiple commands + search in one call
- `ctx_execute(language: "shell", code: "...")` — run in sandbox, only stdout enters context

#### Read (for analysis)

If you are reading a file to **Edit** it → Read is correct (Edit needs content in context).
If you are reading to **analyze, explore, or summarize** → use
`ctx_execute_file(path, language, code)` instead. Only your printed summary enters
context. The raw file content stays in the sandbox. Output size of the file is
irrelevant.

#### Grep (every search)

All grep/search operations go through context-mode: `ctx_execute(language: "shell", code: "grep ...")`. Output size is irrelevant — a one-match grep today becomes a flood after one followup.

### Tool selection hierarchy

1. **Gather**: `ctx_batch_execute(commands, queries)` — Primary tool. Runs all commands, auto-indexes output, returns search results. One call replaces 30+ individual calls.
2. **Follow-up**: `ctx_search(queries: ["q1", "q2", ...])` — Query indexed content. Pass all questions as an array in one call.
3. **Processing**: `ctx_execute(language, code)` | `ctx_execute_file(path, language, code)` — Sandbox execution. Only stdout enters context.
4. **Web**: `ctx_fetch_and_index(url, source)` then `ctx_search(queries)` — Fetch, chunk, index, query. Raw HTML stays out of context.
5. **Index**: `ctx_index(content, source)` — Store content in FTS5 knowledge base for later search.

### Subagent routing

When spawning subagents (Agent/Task tool), the routing block is automatically injected into their prompt.
Bash-type subagents are upgraded to general-purpose so they have access to MCP tools.
You do not need to manually instruct subagents about context-mode.

### Output constraints

- When replying, keep responses under 500 words.
- Write artifacts (code, configs, PRDs) to files, not as inline text. Return only: file path + 1-line description.
- When indexing content, use descriptive source labels so others can `ctx_search(source: "label")` later.

### ctx commands

| Command       | Action                                                                                |
| ------------- | ------------------------------------------------------------------------------------- |
| `ctx stats`   | Call the `ctx_stats` MCP tool and display the full output verbatim                    |
| `ctx doctor`  | Call the `ctx_doctor` MCP tool, run the returned shell command, display as checklist  |
| `ctx upgrade` | Call the `ctx_upgrade` MCP tool, run the returned shell command, display as checklist |
