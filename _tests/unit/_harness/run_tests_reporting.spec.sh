#!/usr/bin/env shellspec
# The runner's integration summary must not report a skipped workflow as a run.

Describe "run-tests.sh integration reporting"

# Reports go to a private directory so the nested runner never touches the
# reports of the run that is executing this spec.
before() {
  REPORTS_TMP="$(mktemp -d)"
  export TEST_REPORTS_DIR="$REPORTS_TMP"
}
BeforeEach 'before'

after() {
  rm -rf "$REPORTS_TMP"
  unset TEST_REPORTS_DIR
}
AfterEach 'after'

run_integration() {
  bash "${PROJECT_ROOT}/_tests/run-tests.sh" -t integration "$@" 2>&1
}

It "counts an action without a workflow as skipped, not run"
When call run_integration docker-build
The status should be success
The output should include "Integration Tests Run:       0"
The output should include "Integration Skipped:         1"
The output should include "Skipped: 1 actions"
End

# ACT_BIN names a command that does not exist, so this runs where act is installed too.
It "counts a workflow as skipped, not run, when act is not installed"
export ACT_BIN="no-such-act-binary"
When call run_integration npm-publish
The status should be success
The output should include "Skipping integration test for npm-publish (act not available)"
The output should include "Integration Tests Run:       0"
The output should include "Integration Skipped:         1"
End

# A stub act exits with the given status, standing in for a workflow that passes or fails.
stub_act() {
  mkdir -p "${REPORTS_TMP}/bin"
  printf '#!/bin/sh\nexit %s\n' "$1" >"${REPORTS_TMP}/bin/act"
  chmod +x "${REPORTS_TMP}/bin/act"
  export ACT_BIN="${REPORTS_TMP}/bin/act"
}

Describe "a workflow act runs"
Parameters
"passes" 0 success
"fails" 1 failure
End

It "counts a workflow that $1 as one run"
stub_act "$2"
When call run_integration npm-publish
The status should be "$3"
The output should include "Integration Tests Run:       1"
The output should include "Integration Skipped:         0"
End
End

# The act-latest tag is pushed again with other contents, so the runner names the image by digest.
It "runs a workflow in the act image pinned by digest"
mkdir -p "${REPORTS_TMP}/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s/act-args"\n' "$REPORTS_TMP" >"${REPORTS_TMP}/bin/act"
chmod +x "${REPORTS_TMP}/bin/act"
export ACT_BIN="${REPORTS_TMP}/bin/act"
When call run_integration npm-publish
The status should be success
The output should include "Integration Tests Run:       1"
The contents of file "${REPORTS_TMP}/act-args" should match pattern "*ubuntu-latest=catthehacker/ubuntu:act-latest@sha256:????????????????????????????????????????????????????????????????*"
End

# act fills GITHUB_TOKEN from `gh auth token` when no secret names it, reads .env, .secrets,
# .vars and .input from the directory it runs over, and mounts the host's Docker socket into each
# job container, so the runner names the token empty, each of those files /dev/null and the
# socket -. Each argument is checked with the value after it, one per line. Without --rm, a
# failed workflow leaves its containers running.
It "passes act an empty token, env, secret, variable and input files, no Docker socket, the action cache that fetches only the pinned commit, and --rm"
mkdir -p "${REPORTS_TMP}/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s/act-args"\n' "$REPORTS_TMP" >"${REPORTS_TMP}/bin/act"
chmod +x "${REPORTS_TMP}/bin/act"
export ACT_BIN="${REPORTS_TMP}/bin/act" GITHUB_TOKEN="ghp_not-a-real-token"
empty_secret=$(printf '%s\n' -s GITHUB_TOKEN= end)
empty_env_file=$(printf '%s\n' --env-file /dev/null end)
empty_secret_file=$(printf '%s\n' --secret-file /dev/null end)
empty_var_file=$(printf '%s\n' --var-file /dev/null end)
empty_input_file=$(printf '%s\n' --input-file /dev/null end)
no_socket=$(printf '%s\n' --container-daemon-socket - end)
When call run_integration npm-publish
The status should be success
The output should include "Integration Tests Run:       1"
The contents of file "${REPORTS_TMP}/act-args" should include "${empty_secret%end}"
The contents of file "${REPORTS_TMP}/act-args" should include "${empty_env_file%end}"
The contents of file "${REPORTS_TMP}/act-args" should include "${empty_secret_file%end}"
The contents of file "${REPORTS_TMP}/act-args" should include "${empty_var_file%end}"
The contents of file "${REPORTS_TMP}/act-args" should include "${empty_input_file%end}"
The contents of file "${REPORTS_TMP}/act-args" should include "${no_socket%end}"
The contents of file "${REPORTS_TMP}/act-args" should include "--use-new-action-cache"
The contents of file "${REPORTS_TMP}/act-args" should include "--rm"
The contents of file "${REPORTS_TMP}/act-args" should not include "ghp_not-a-real-token"
End

# act copies the directory it runs over into each job, and a fix mode commits every changed
# tracked file it finds there, so act runs over a snapshot: a repository of its own holding the
# working tree as one commit.
# The repository here is the example's own, with the runner and its framework copied in from this
# working tree, so the edits it makes never touch this repository. Its stub act copies the
# directory it is given the way act copies one into a job, only files and links and never an
# empty directory, then records what a workflow would find in that copy.
Describe "the snapshot act runs over"
# The fixture's git commands, like the runner's, take no repository a git hook names.
clear_git_env() {
  local name
  while IFS= read -r name; do unset "$name"; done < <(git rev-parse --local-env-vars)
}

# The repository has a tracked file an ignore rule matches, a file added past one, excludes of its
# own that the snapshot has no copy of, and a rule that puts a token in the origin URL git resolves.
# s3cr3t stands for anything none of them may let into a job. A directory has replaced one of its
# tracked files, and a symbolic link one of its tracked directories. No file of the working tree
# holds "committed", the content of each file its one commit has.
setup_repo() {
  clear_git_env
  REPO="${REPORTS_TMP}/repo"
  mkdir -p "${REPO}/_tests/unit" "${REPO}/_tests/integration/workflows" "${REPORTS_TMP}/bin" "${REPO}/linked"
  cp "${PROJECT_ROOT}/_tests/run-tests.sh" "${REPO}/_tests/"
  cp -R "${PROJECT_ROOT}/_tests/framework" "${REPO}/_tests/"
  printf 'on: workflow_dispatch\n' >"${REPO}/_tests/integration/workflows/demo-test.yml"
  printf 'ignored.txt\nkept.txt\nstaged.txt\n' >"${REPO}/.gitignore"
  printf 'committed\n' >"${REPO}/edited.txt"
  printf 'committed\n' >"${REPO}/deleted.txt"
  printf 'committed\n' >"${REPO}/kept.txt"
  printf 'committed\n' >"${REPO}/moved.txt"
  printf 'committed\n' >"${REPO}/linked/a.txt"
  git -C "$REPO" init -q
  git -C "$REPO" add .gitignore _tests edited.txt deleted.txt moved.txt linked
  git -C "$REPO" add -f kept.txt
  git -C "$REPO" -c user.email=test@example.com -c user.name=test -c commit.gpgsign=false commit -q -m base
  git -C "$REPO" remote add origin https://github.com/example/demo.git
  git -C "$REPO" config url.https://ci:s3cr3t@github.com/example/.insteadOf https://github.com/example/
  mkdir -p "${REPO}/.git/info"
  printf 'excluded.txt\n' >>"${REPO}/.git/info/exclude"
  printf 'local.txt\n' >"${REPORTS_TMP}/local-excludes"
  git -C "$REPO" config core.excludesFile "${REPORTS_TMP}/local-excludes"
  printf 'edited\n' >"${REPO}/edited.txt"
  printf 'edited\n' >"${REPO}/kept.txt"
  rm "${REPO}/deleted.txt" "${REPO}/moved.txt"
  mkdir "${REPO}/moved.txt"
  printf 'moved\n' >"${REPO}/moved.txt/child.txt"
  rm -r "${REPO}/linked"
  ln -s elsewhere "${REPO}/linked"
  printf 'untracked\n' >"${REPO}/untracked.txt"
  printf 'ignored\n' >"${REPO}/ignored.txt"
  printf 's3cr3t\n' >"${REPO}/excluded.txt"
  printf 's3cr3t\n' >"${REPO}/local.txt"
  printf 'staged\n' >"${REPO}/staged.txt"
  git -C "$REPO" add -f staged.txt
  # ACT_STOP has the stub stop the run while act runs, as an interrupt would.
  cat >"${REPORTS_TMP}/bin/act" <<'STUB'
#!/bin/sh
# A job's container has none of the host's git variables.
for name in $(git rev-parse --local-env-vars); do unset "$name"; done
while [ $# -gt 0 ]; do
  case $1 in -C) dir=$2 ;; -W) workflow=$2 ;; --artifact-server-path) artifacts=$2 ;; esac
  shift
done
printf '%s\n' "$dir" >"${ACT_SEEN}.dir"
printf '%s\n' "$artifacts" >"${ACT_SEEN}.artifacts"
if [ -n "${ACT_STOP:-}" ]; then
  kill -TERM "$PPID"
  exit 1
fi
# act resolves a relative -W against -C.
case $workflow in /*) ;; *) workflow="$(cd "$dir" && pwd)/$workflow" ;; esac
case $workflow in "$dir"/*) where=snapshot ;; *) where=elsewhere ;; esac
[ -f "$workflow" ] || where=missing
job="${ACT_SEEN}.job"
mkdir -p "$job"
(cd "$dir" && find . \( -type f -o -type l \) -print | tar -cf - -T -) | (cd "$job" && tar -xf -)
{
  printf 'workflow=%s\n' "$where"
  printf 'branch=%s\n' "$(git -C "$job" symbolic-ref --short HEAD 2>&1)"
  printf 'status=%s\n' "$(git -C "$job" status --porcelain 2>&1)"
  printf 'log=%s\n' "$(git -C "$job" log --format=%s 2>&1 | paste -s -d , -)"
  printf 'origin=%s\n' "$(git -C "$job" remote get-url origin 2>&1)"
  printf 'files=%s\n' "$(cd "$job" && LC_ALL=C ls -A | paste -s -d ' ' -)"
  printf 'edited=%s\n' "$(cat "$job/edited.txt")"
  printf 'kept=%s\n' "$(cat "$job/kept.txt")"
  printf 'moved=%s\n' "$(cat "$job/moved.txt/child.txt")"
  printf 'linked=%s\n' "$(readlink "$job/linked")"
  printf 'token=%s\n' "$(cd "$job" && grep -rl s3cr3t . | LC_ALL=C sort | paste -s -d ' ' -)"
  # The blob of the repository's commit, which a parent commit would bring along.
  printf 'committed=%s\n' "$(git -C "$job" cat-file -t "$(printf 'committed\n' | git hash-object --stdin)" 2>/dev/null)"
} >"$ACT_SEEN"
STUB
  chmod +x "${REPORTS_TMP}/bin/act"
  # A TEMP_DIR the caller gives is not removed when the run exits, so the snapshot must be.
  export ACT_BIN="${REPORTS_TMP}/bin/act" ACT_SEEN="${REPORTS_TMP}/seen" TEMP_DIR="${REPORTS_TMP}/tmp"
  mkdir -p "$TEMP_DIR"
}
BeforeEach 'setup_repo'

# --no-coverage: the spec-presence report goes into _tests/coverage, which only this repository's
# .gitignore hides.
run_in_repo() { bash "${REPO}/_tests/run-tests.sh" -t integration --no-coverage demo 2>&1; }
# What the runner must leave as it was: the edits, the index and the refs, a stash's included.
repo_state() {
  git -C "$REPO" status --porcelain
  git -C "$REPO" ls-files --stage
  git -C "$REPO" for-each-ref --format='%(refname) %(objectname)'
}

# CI checks a pull request out as a detached HEAD with no branch.
detach_repo() {
  local branch
  branch=$(git -C "$REPO" symbolic-ref --short HEAD)
  git -C "$REPO" checkout -q --detach
  git -C "$REPO" branch -q -D "$branch"
}

# A git hook that runs the tests hands them the index git is writing.
hook_index() { export GIT_INDEX_FILE="${REPO}/.git/index"; }

# An index that marks the paths the working tree lost assume-unchanged or skip-worktree, which
# diff-files then does not name deleted. In the last, the link leads to a directory that holds a
# file of the same name, which update-index still refuses to reach through the link.
assume_unchanged() { git -C "$REPO" update-index --assume-unchanged linked/a.txt moved.txt; }
skip_worktree() { git -C "$REPO" update-index --skip-worktree linked/a.txt moved.txt; }
linked_to_copy() {
  mkdir -p "${REPORTS_TMP}/copy"
  printf 'copy\n' >"${REPORTS_TMP}/copy/a.txt"
  rm "${REPO}/linked"
  ln -s ../copy "${REPO}/linked"
  assume_unchanged
}

# seen ORIGIN [LINK]: what the stub records when the job's origin line reads ORIGIN and its link
# leads to LINK, elsewhere if not given.
seen() {
  printf '%s\n' workflow=snapshot branch=working-tree status= log='The working tree' "origin=$1" \
    'files=.git .gitignore _tests edited.txt kept.txt linked moved.txt staged.txt untracked.txt' \
    edited=edited kept=edited moved=moved "linked=${2:-elsewhere}" token= committed=
}

Describe "from each checkout"
Parameters
"a branch" : elsewhere
"a detached HEAD with no branch" detach_repo elsewhere
"a git hook that names the index" hook_index elsewhere
"an index marking the lost paths assume-unchanged" assume_unchanged elsewhere
"an index marking the lost paths skip-worktree" skip_worktree elsewhere
"an assume-unchanged path under a link to a copy of its directory" linked_to_copy ../copy
End

It "holds the working tree as one commit on a branch, from $1, and leaves the repository as it was"
"$2"
state_before=$(repo_state)
When call run_in_repo
The status should be success
The output should include "Integration tests passed: demo"
The contents of file "$ACT_SEEN" should equal "$(seen https://github.com/example/demo.git "$3")"
The result of function repo_state should equal "$state_before"
The path "$(cat "${ACT_SEEN}.dir")" should not be exist
The path "$(cat "${ACT_SEEN}.artifacts")" should not be exist
The path "$TEMP_DIR" should be directory
End
End

# The subshell's stderr takes bash's report of the run's end by the signal; the run's own output
# goes to stdout.
stopped_run() { (ACT_STOP=1 run_in_repo) 2>/dev/null; }

It "removes the snapshot and the artifacts when the run is stopped while act runs"
When call stopped_run
The status should equal 143
The output should include "Running integration test workflow for: demo"
The path "$(cat "${ACT_SEEN}.dir")" should not be exist
The path "$(cat "${ACT_SEEN}.artifacts")" should not be exist
The path "$TEMP_DIR" should be directory
End

# A TEMP_DIR the caller gives can be relative to the directory the run starts in, which cd looks
# up in a CDPATH the caller exports, printing the directory it finds.
relative_run() { (cd "$REPORTS_TMP" && CDPATH=. TEMP_DIR=tmp run_in_repo); }

It "gives act the snapshot's workflow when TEMP_DIR is relative, with a CDPATH in the environment"
When call relative_run
The status should be success
The output should include "Integration tests passed: demo"
The contents of file "$ACT_SEEN" should equal "$(seen https://github.com/example/demo.git)"
The contents of file "${ACT_SEEN}.dir" should start with "${REPORTS_TMP}/tmp/integration."
The path "$(cat "${ACT_SEEN}.dir")" should not be exist
End

# The index tracks a submodule, a link to another repository's commit.
add_submodule() {
  git -C "$REPO" update-index --add --cacheinfo "160000,$(git -C "$REPO" rev-parse HEAD),vendored"
}
# The framework's marker is all a run leaves in a TEMP_DIR the caller gave.
left_in_temp() { ls -A "$TEMP_DIR"; }

It "refuses a repository with a submodule, naming it, before act runs"
add_submodule
When call run_in_repo
The status should be failure
The output should include "The integration tests take no submodules, and vendored is one"
The output should include "Cannot snapshot the working tree for act to run over"
The path "$ACT_SEEN" should not be exist
The result of function left_in_temp should equal ".framework_initialized"
End

# --verbose traces the run, the snapshot's commands among them, but not the origin URL git resolves.
verbose_run() { bash "${REPO}/_tests/run-tests.sh" -v -t integration --no-coverage demo 2>&1; }

It "traces no password of the origin URL with --verbose"
When call verbose_run
The status should be success
The output should include "Integration tests passed: demo"
The output should include "git init --quiet --template="
The output should not include "s3cr3t"
End

# A remote helper's name goes before the URL it is given, as in https::https://host/path. The
# runner leaves an scp-style address, user@host:path, as it is, and a repository without an
# origin gives the snapshot none.
helper_origin() {
  git -C "$REPO" config --unset-all url.https://ci:s3cr3t@github.com/example/.insteadOf
  git -C "$REPO" config url.https::https://ci:s3cr3t@github.com/example/.insteadOf https://github.com/example/
}
scp_origin() { git -C "$REPO" remote set-url origin git@github.com:example/demo.git; }
no_origin() { git -C "$REPO" remote remove origin; }

Describe "with an origin of each form"
Parameters
"a remote helper's URL" helper_origin "https::https://github.com/example/demo.git"
"an scp-style address" scp_origin "git@github.com:example/demo.git"
"no origin" no_origin "error: No such remote 'origin'"
End

It "gives the snapshot $1 with no password"
"$2"
When call run_in_repo
The status should be success
The output should include "Integration tests passed: demo"
The contents of file "$ACT_SEEN" should equal "$(seen "$3")"
End
End
End

Describe "the JSON report"
json_integration_tests() { jq -r '.results.integration_tests' "${REPORTS_TMP}/test-results.json"; }
json_integration_skipped() { jq -r '.results.integration_skipped' "${REPORTS_TMP}/test-results.json"; }

# The JSON format prints no console summary, so these read the counts from the report.
It "counts a failed workflow as a run"
stub_act 1
When call run_integration npm-publish --format json
The status should be failure
The output should include "JSON report generated"
The result of function json_integration_tests should equal "1"
End

It "counts an action without a workflow as skipped"
When call run_integration docker-build --format json
The status should be success
The output should include "JSON report generated"
The result of function json_integration_skipped should equal "1"
The result of function json_integration_tests should equal "0"
End
End

# The runner's temporary files go to a TMPDIR of the example's own, so whatever it leaves there
# is the runner's.
Describe "the SARIF report"
sarif_tmp() {
  export TMPDIR="${REPORTS_TMP}/tmp"
  mkdir -p "$TMPDIR"
}
BeforeEach 'sarif_tmp'
left_in_tmp() { find "$TMPDIR" -mindepth 1; }

It "is written, and leaves no temporary file"
When call run_integration docker-build --format sarif
The status should be success
The output should include "SARIF report generated"
The path "${REPORTS_TMP}/test-results.sarif" should be file
Assert test -z "$(left_in_tmp)"
End

# A jq that fails the merge, the last step, after every temporary file is made.
It "fails when the merge fails, and leaves no temporary file"
mkdir -p "${REPORTS_TMP}/bin"
printf '#!/bin/sh\ncase " $* " in *" --slurpfile "*) exit 5 ;; esac\nexec "%s" "$@"\n' "$(command -v jq)" >"${REPORTS_TMP}/bin/jq"
chmod +x "${REPORTS_TMP}/bin/jq"
export PATH="${REPORTS_TMP}/bin:${PATH}"
When call run_integration docker-build --format sarif
The status should be failure
The output should include "Failed to merge results into SARIF report"
The output should not include "unbound variable"
Assert test -z "$(left_in_tmp)"
End
End

# The link stands in for TEST_REPORTS_DIR=_tests. Should the guard ever fail, rm -rf
# removes only the link, never the specs it points at.
It "refuses to clean a reports directory that leads to the test sources"
ln -s "${PROJECT_ROOT}/_tests/unit" "${REPORTS_TMP}/unit"
When call run_integration docker-build
The status should be failure
The output should include "refusing to clean it"
The path "${REPORTS_TMP}/unit" should be symlink
The path "${PROJECT_ROOT}/_tests/unit/_harness/run_tests_reporting.spec.sh" should be exist
End

# Here the link leads into the sources rather than to their root, as a reports directory
# placed inside _tests/unit would.
It "refuses to clean a reports directory that sits inside the test sources"
ln -s "${PROJECT_ROOT}/_tests/unit/_harness" "${REPORTS_TMP}/integration"
When call run_integration docker-build
The status should be failure
The output should include "refusing to clean it"
The path "${REPORTS_TMP}/integration" should be symlink
The path "${PROJECT_ROOT}/_tests/unit/_harness/run_tests_reporting.spec.sh" should be exist
End

# Links that lead away from the sources must still work.
It "accepts a reports directory reached through a symlink"
ln -s "$REPORTS_TMP" "${SHELLSPEC_TMPBASE}/reports-link"
export TEST_REPORTS_DIR="${SHELLSPEC_TMPBASE}/reports-link"
When call run_integration docker-build --format json
The status should be success
The output should include "JSON report generated"
The path "${REPORTS_TMP}/test-results.json" should be file
End

# The cleanup removes the link; the directory it points at, and its contents, must survive.
It "cleans a reports subdirectory that links somewhere safe"
mkdir -p "${SHELLSPEC_TMPBASE}/elsewhere"
printf 'keep\n' >"${SHELLSPEC_TMPBASE}/elsewhere/keep.txt"
ln -s "${SHELLSPEC_TMPBASE}/elsewhere" "${REPORTS_TMP}/integration"
When call run_integration docker-build --format json
The status should be success
The output should include "JSON report generated"
The path "${REPORTS_TMP}/test-results.json" should be file
The path "${SHELLSPEC_TMPBASE}/elsewhere/keep.txt" should be file
End

It "removes a plain file where a reports directory belongs, instead of stopping"
printf 'not a directory\n' >"${REPORTS_TMP}/integration"
When call run_integration docker-build
The status should be success
The output should include "Integration Skipped:         1"
The path "${REPORTS_TMP}/integration" should be directory
End

It "ignores reports left behind by an earlier run"
mkdir -p "${REPORTS_TMP}/integration"
printf 'stale\n' >"${REPORTS_TMP}/integration/stale-a.txt"
printf 'stale\n' >"${REPORTS_TMP}/integration/stale-b.txt"
When call run_integration docker-build
The status should be success
The output should include "Integration Tests Run:       0"
The output should not include "Integration Tests Run:       2"
The path "${REPORTS_TMP}/integration/stale-a.txt" should not be exist
The path "${REPORTS_TMP}/integration/stale-b.txt" should not be exist
End
End
