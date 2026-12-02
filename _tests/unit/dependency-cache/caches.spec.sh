#!/usr/bin/env shellspec
# No action saves a cache from an event that can run pull-request code under the default
# branch's cache scope, such as pull_request_target, issue_comment or workflow_run: a later run
# there would restore and execute what it saved. A cache is restored with actions/cache/restore
# and saved with actions/cache/save only from a push, a schedule or a manual dispatch, and the
# setup actions' own caches, which save from any event, are off. node_modules is never cached:
# the dependencies install on every run.

TRUSTED_EVENTS="contains(fromJSON('[\"push\", \"schedule\", \"workflow_dispatch\"]'), github.event_name)"

# steps_using PATTERN: "<action>: <step name>|<if>" for each step of every action whose uses:
# matches PATTERN.
steps_using() {
  for action_file in "${PROJECT_ROOT}"/*/action.yml; do
    action=${action_file#"${PROJECT_ROOT}"/}
    action=${action%/action.yml}
    yq -r ".runs.steps[] | select((.uses // \"\") | test(\"$1\")) | (.name // \"?\") + \"|\" + (.if // \"\")" \
      "$action_file" | sed "s|^|$action: |"
  done
}

# restored_node_modules: each action whose cache step names node_modules, one per line.
restored_node_modules() {
  for action_file in "${PROJECT_ROOT}"/*/action.yml; do
    yq -r '.runs.steps[] | select((.uses // "") | test("^actions/cache(/restore)?@")) | .with.path // ""' "$action_file" |
      grep -q 'node_modules' && printf '%s\n' "${action_file#"${PROJECT_ROOT}"/}"
  done
  return 0
}

# untrusted_saves: each save step whose condition lets another event through.
untrusted_saves() {
  steps_using '^actions/cache/save@' | grep -v -F "$TRUSTED_EVENTS"
  return 0
}

# setup_caches_on [ROOT]: each setup step, in the actions under ROOT (the repository by default),
# whose own cache is not turned off in so many words. setup-go, setup-node, setup-bun,
# setup-buildx and setup-qemu keep a cache when the input is left out; setup-dotnet and
# setup-tflint keep none unless asked, and are held to an explicit false all the same.
# setup-node's and setup-python's cache input names a package manager to cache for, so it must be
# left out, whatever setup-node's package-manager-cache says. (yq's // would read an explicit
# false as missing, so the value is compared as text.)
setup_caches_on() {
  root=${1:-$PROJECT_ROOT}
  for action_file in "$root"/*/action.yml; do
    action=${action_file#"$root"/}
    yq -r '.runs.steps[]
      | select(
          (((.uses // "") | test("^(actions/setup-(go|dotnet)|terraform-linters/setup-tflint)@"))
            and ((.with.cache | tostring) != "false"))
          or (((.uses // "") | test("^actions/setup-node@"))
            and (((.with."package-manager-cache" | tostring) != "false") or ((.with.cache // "") | tostring) != ""))
          or (((.uses // "") | test("^actions/setup-python@")) and ((.with.cache // "") | tostring) != "")
          or (((.uses // "") | test("^oven-sh/setup-bun@")) and ((.with."no-cache" | tostring) != "true"))
          or (((.uses // "") | test("^docker/setup-buildx-action@")) and ((.with."cache-binary" | tostring) != "false"))
          or (((.uses // "") | test("^docker/setup-qemu-action@")) and ((.with."cache-image" | tostring) != "false")))
      | .uses' "$action_file" | sed "s|^|${action%/action.yml}: |"
  done
}

# setup_fixture ACTION WITH...: a root holding one action whose step uses ACTION, such as
# actions/setup-node, with the given `with:` lines, one per argument.
setup_fixture() {
  root="${SHELLSPEC_TMPBASE}/setup-fixture"
  rm -rf "$root"
  mkdir -p "$root/sample"
  {
    printf 'runs:\n  using: composite\n  steps:\n    - uses: %s@0000000000000000000000000000000000000000\n      with:\n' "$1"
    shift
    for line in "$@"; do
      printf '        %s\n' "$line"
    done
  } >"$root/sample/action.yml"
  printf '%s' "$root"
}

Describe "Actions caches"
It "never hold node_modules"
When call restored_node_modules
The output should equal ""
End

# actions/cache saves in its post step whatever the event; the save is the action's to guard.
It "are never written by actions/cache, which saves on any event"
When call steps_using '^actions/cache@'
The output should equal ""
End

It "are saved only from a push, a schedule or a manual dispatch"
When call untrusted_saves
The output should equal ""
End

It "are saved by every action that restores one"
When call steps_using '^actions/cache/save@'
The lines of output should equal "$(steps_using '^actions/cache/restore@' | wc -l)"
End

It "are not kept by any setup action of its own accord"
When call setup_caches_on
The output should equal ""
End

Describe "a setup-node step"
It "keeps a cache when its cache input names a package manager, package-manager-cache aside"
When call setup_caches_on "$(setup_fixture actions/setup-node 'package-manager-cache: false' 'cache: npm')"
The output should equal "sample: actions/setup-node@0000000000000000000000000000000000000000"
End

It "keeps a cache when package-manager-cache is left out"
When call setup_caches_on "$(setup_fixture actions/setup-node "node-version: '24'")"
The output should equal "sample: actions/setup-node@0000000000000000000000000000000000000000"
End

It "keeps none with package-manager-cache false and no cache input"
When call setup_caches_on "$(setup_fixture actions/setup-node 'package-manager-cache: false')"
The output should equal ""
End
End

# Each of these restores its tool from the Actions cache and saves it there unless the input
# given turns that off.
Describe "a setup step whose cache is on by default"
Parameters
actions/setup-go "cache: false"
oven-sh/setup-bun "no-cache: true"
docker/setup-buildx-action "cache-binary: false"
docker/setup-qemu-action "cache-image: false"
End

It "keeps a cache in $1 when the input is left out"
When call setup_caches_on "$(setup_fixture "$1" "platforms: linux/amd64")"
The output should equal "sample: $1@0000000000000000000000000000000000000000"
End

It "keeps none in $1 with $2"
When call setup_caches_on "$(setup_fixture "$1" "$2")"
The output should equal ""
End
End

# These keep a cache only when asked, and are listed unless cache is false in so many words, so
# a change of default upstream cannot turn one on unseen.
Describe "a setup step whose cache is off by default"
Parameters
actions/setup-dotnet
terraform-linters/setup-tflint
End

It "is listed in $1 with cache true"
When call setup_caches_on "$(setup_fixture "$1" 'cache: true')"
The output should equal "sample: $1@0000000000000000000000000000000000000000"
End

It "is listed in $1 when cache is left out"
When call setup_caches_on "$(setup_fixture "$1" "platforms: linux/amd64")"
The output should equal "sample: $1@0000000000000000000000000000000000000000"
End

It "is not listed in $1 with cache false"
When call setup_caches_on "$(setup_fixture "$1" 'cache: false')"
The output should equal ""
End
End

# setup-python caches for the package manager its cache input names, and keeps none without one.
Describe "a setup-python step"
It "keeps a cache when its cache input names a package manager"
When call setup_caches_on "$(setup_fixture actions/setup-python 'cache: pip')"
The output should equal "sample: actions/setup-python@0000000000000000000000000000000000000000"
End

It "keeps none when cache is left out"
When call setup_caches_on "$(setup_fixture actions/setup-python "python-version: '3.14'")"
The output should equal ""
End
End

Describe "the dependency install"
Parameters
eslint-lint install-deps
prettier-lint install-deps
pr-lint install-node
End

# pr-lint installs only for a Node project; nothing about a cache may decide it.
It "runs in $1 whatever a cache holds"
When call yq -r ".runs.steps[] | select(.id == \"$2\") | .if // \"\"" "${PROJECT_ROOT}/$1/action.yml"
The output should not include "cache"
End
End
End
