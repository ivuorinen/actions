# Composite-Step Harness

Test harness for composite GitHub Action `run:` steps. Lets ShellSpec specs
execute real action code against a real `$GITHUB_OUTPUT` with mocked external
commands.

## Spec-author API (bash)

Sourced automatically by `_tests/unit/spec_helper.sh`.

- `run_step <action-dir> <step-id>` — execute one `run:` step.
- `run_all_owned_steps <action-dir>` — execute every `run:` step in order,
  honoring `if:`. Skips `uses:` steps.
- `run_retry_step <action-dir> <step-name>` — execute the `command:` of a
  `nick-fields/retry` step once, the way that action runs it on Linux and macOS
  (`bash -c`, unless the step sets `shell`). Retries are not simulated.
- `list_unguarded_retry_commands <root>` — print `<action>: <step-name>` for each
  multi-line retry `command:` in `<root>/*/action.yml` not beginning with `set -eu`.
- `list_retry_steps_without_bash <root>` — print `<action>: <step-name>` for each
  retry step in `<root>/*/action.yml` whose `with: shell` is not `bash`.
- `mock_command <cmd> <argv-glob> <stdout> [exit=0] [writes]` — register a shell
  stub for an external command. Glob is `fnmatch` against the joined argv. First
  registered glob that matches wins. `writes`, when given, is the content this
  mock writes in place of `HARNESS_MOCK_WRITES_CONTENT` (see below).
- `expect_output <key> <value>` — assert the value GitHub would store for the key
  from `$GITHUB_OUTPUT`: the last one written, in either form.
- `expect_argv <cmd> <arg>...` — assert a mocked `<cmd>` received these exact
  argv entries next to each other in one call. Use it where word splitting
  matters: `mock_command` globs match the space-joined argv and cannot see it.
- `step_value <action-dir> <step> <path>` — print one field of a step, found by its
  name or else its id, as `action.yml` has it: `step_value "$ACTION_DIR" push with.token`.
- `harness_reset` — clear per-test session state. Call this from `BeforeEach`
  and `AfterEach`.
- `HARNESS_INPUTS` — environment variable holding inputs as JSON, by their exact
  names: `export HARNESS_INPUTS='{"npm-token":"","npm_token":"abc"}'`. Each one
  replaces the value an `INPUT_*` variable sets for that name. A specification needs
  it only for an input and its deprecated name, because `INPUT_NPM_TOKEN` sets both
  `npm-token` and `npm_token`. `harness_reset` clears it.
- `HARNESS_STEP_OUTPUTS` — environment variable holding earlier steps' outputs as
  JSON, for `run_step`, which runs one step without its predecessors:
  `export HARNESS_STEP_OUTPUTS='{"build":{"outputs":{"digest":"sha256:abc"}}}'`.
  `harness_reset` clears it.
- `HARNESS_MOCK_WRITES_OPTION` and `HARNESS_MOCK_WRITES_CONTENT` — with both set, a
  mocked command that matches and exits 0 writes the content to the path of each
  `OPTION=PATH` argument, as a tool writes a file a step named with `mktemp`:
  `export HARNESS_MOCK_WRITES_OPTION=--metadata-file HARNESS_MOCK_WRITES_CONTENT='{}'`.
  `harness_reset` clears both.

## Example

    Describe "release-monthly"
      It "bumps the patch when a release exists for the current month"
        shellspec_setup_test_env "release-monthly"
        harness_reset
        export INPUT_TOKEN="ghp_fixture_0000000000000000000000000000"
        export INPUT_PREFIX="v"
        export INPUT_DRY_RUN="true"

        # The step reads the year and month from date. Mocked, the result does not
        # depend on the day the suite runs.
        mock_command date "-u +%Y" "2026"
        mock_command date "-u +%m" "04"
        mock_command gh "release list --limit 1*" "v2026.4.0"
        # No `release create` or `api` mock: a dry run makes neither call, and an
        # unregistered call exits 127, so a broken dry-run gate fails the example.

        When call run_step "${PROJECT_ROOT}/release-monthly" "create-release"
        The status should be success
        Assert expect_output release_tag "v2026.4.1"
      End
    End

## Supported expression subset

`${{ inputs.X }}`, `${{ steps.X.outputs.Y }}`, `${{ github.X }}`,
`${{ env.X }}`, string literals, `||` (default fallback), `==`, `!=`.

`${{ github.event.X }}` reads the JSON file at `$GITHUB_EVENT_PATH`, and resolves
to empty when no such file exists.

Anything else raises `UnsupportedExpressionError` and fails the test loudly.

The harness resolves expressions in `env:` values and `if:` conditions only. A `run:` script
or retry `command:` that contains `${{` raises `UnsupportedExpressionError`: GitHub would
interpolate it into the script text, and this repository passes values through `env:` instead.

## PATH restriction

When the harness executes a step, it restricts `$PATH` to
`<mock-dir>:/usr/bin:/bin:/usr/sbin:/sbin`. Each command registered via
`mock_command` is a stub in the mock directory, which comes first. The CLIs in
`MockRegistry.BLOCKED_COMMANDS` (`harness.py`), which reach the network or a
toolchain, such as `gh`, `curl`, `docker`, `npm` and `dotnet`, get a stub there
too when unregistered: a step that calls one fails with a "not found" error, not
silently. Any other binary in those directories runs for real: coreutils (`sh`,
`printf`, `grep`, `awk`), and tools such as `git` and `date` unless a spec mocks
them.

## Fixture tests

`_tests/fixtures/harness/` contains toy actions used by
`_tests/unit/_harness/harness.spec.sh` as the harness's regression bed. If
those stay green, `run_step` on real actions is trustworthy.
