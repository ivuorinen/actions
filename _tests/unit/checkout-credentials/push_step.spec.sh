#!/usr/bin/env shellspec
# The push token never stays in git config. Each checkout persists none (workflow_safety.spec.sh
# checks every checkout), and the one step that pushes, git-auto-commit-action, gets the token in
# its own environment through a git credential helper, so code that runs before it finds no token
# in .git/config. Every action that pushes fixes gives its push step the same environment.

# push_env ACTION: the push step's environment, as one line of JSON.
push_env() {
  yq -o=json -I=0 '.runs.steps[] | select((.uses // "") | test("^stefanzweifel/git-auto-commit-action@")) | .env' \
    "${PROJECT_ROOT}/$1/action.yml"
}

Describe "push credentials"
Parameters
biome-lint
eslint-lint
pre-commit
prettier-lint
python-lint-fix
terraform-lint-fix
End

It "$1 gives its push step the environment ansible-lint-fix does"
When call push_env "$1"
The output should equal "$(push_env ansible-lint-fix)"
End
End

It "takes the token from the action's input, or the workflow's"
When call push_env ansible-lint-fix
The output should include '"GH_TOKEN":"${{ inputs.token || github.token }}"'
End

# A suppression would leave the finding standing: zizmor reports a persisted checkout token.
It "suppresses no zizmor finding in an action"
When call grep -l 'zizmor: ignore' "${PROJECT_ROOT}"/*/action.yml
The status should be failure
End

Describe "the push step's git config"
# with_push_config ACTION COMMAND...: run COMMAND with ACTION's push step's GIT_CONFIG_* entries
# and a GH_TOKEN.
with_push_config() {
  local -a config=()
  local entry
  # A loop, not mapfile, which the Bash 3.2 macOS ships lacks.
  while IFS= read -r entry; do config+=("$entry"); done < <(push_env "$1" |
    jq -r 'to_entries[] | select(.key | startswith("GIT_CONFIG_")) | "\(.key)=\(.value)"' |
    sed -e 's|\${{ github.server_url }}|https://github.com|')
  shift
  env GH_TOKEN=step-token GIT_TERMINAL_PROMPT=0 "${config[@]}" "$@"
}

# fill_credential [HOST]: git's answer to a credential request for HOST, github.com by default, in
# a repository whose own config names another helper. The step's ${{ github.server_url }} stands
# for https://github.com, as the runner expands it there.
fill_credential() {
  local repo
  repo=$(mktemp -d "${SHELLSPEC_TMPBASE}/credential.XXXXXX")
  git -C "$repo" init -q
  git -C "$repo" config credential.helper '!f() { echo username=other; echo password=other-token; }; f'
  printf 'protocol=https\nhost=%s\n\n' "${1:-github.com}" |
    (cd "$repo" && GIT_ASKPASS=/bin/false SSH_ASKPASS=/bin/false with_push_config ansible-lint-fix git credential fill 2>/dev/null)
}

It "answers with the step's token, not a helper the repository configures"
When call fill_credential
The status should be success
The output should include "username=x-access-token"
The output should include "password=step-token"
The output should not include "other-token"
End

# A URL the repository names for another host, as an LFS server in .lfsconfig, gets no token.
Describe "for another host"
Parameters
attacker.example
github.com.attacker.example
End

It "answers $1 with no token"
When call fill_credential "$1"
The status should be failure
The output should not include "step-token"
End
End
End
