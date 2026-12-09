#!/usr/bin/env shellspec
# Unit tests for the checkout fixup in _tools/fix-generated-readme.py.
#
# The examples take the checkout pin the actions themselves use, so the tool runs in a
# throwaway tree: a copy of the script, the real _validation package it imports, and fixture
# actions whose action.yml files hold the pins under test.

Describe "fix-generated-readme.py checkout pin"
SHA_A=1111111111111111111111111111111111111111
SHA_B=2222222222222222222222222222222222222222

setup_tree() {
  TREE="$(mktemp -d)"
  mkdir -p "$TREE/_tools"
  cp "${PROJECT_ROOT}/_tools/fix-generated-readme.py" "$TREE/_tools/"
  ln -s "${PROJECT_ROOT}/_validation" "$TREE/_validation"
}
cleanup_tree() { rm -rf "$TREE"; }
BeforeEach 'setup_tree'
AfterEach 'cleanup_tree'

# action NAME STEP: an action.yml whose one step is STEP.
action() {
  mkdir -p "$TREE/$1"
  printf 'runs:\n  using: composite\n  steps:\n    - %s\n' "$2" >"$TREE/$1/action.yml"
}

# readme NAME [REF]: a quick start that opens with the checkout step the themes emit, at REF
# (v4, the themes' tag, by default).
readme() {
  printf '# %s\n\n## Quick Start\n\n```yaml\nsteps:\n  - uses: actions/checkout@%s\n```\n' "$1" "${2:-v4}" >"$TREE/$1/README.md"
}

fix() {
  python3 "$TREE/_tools/fix-generated-readme.py" "$TREE/$1/README.md"
}

It "pins the example's checkout to the commit and version the actions share"
action go-build "uses: actions/checkout@${SHA_A} # v7.0.1"
action go-lint "uses: actions/checkout@${SHA_A} # v7.0.1"
readme go-build
When call fix go-build
The status should be success
The contents of file "$TREE/go-build/README.md" should include "  - uses: actions/checkout@${SHA_A} # v7.0.1"
The contents of file "$TREE/go-build/README.md" should not include "actions/checkout@v4"
End

It "pins a checkout at any other mutable reference a theme emits"
action go-build "uses: actions/checkout@${SHA_A} # v7.0.1"
readme go-build main
When call fix go-build
The status should be success
The contents of file "$TREE/go-build/README.md" should include "  - uses: actions/checkout@${SHA_A} # v7.0.1"
The contents of file "$TREE/go-build/README.md" should not include "actions/checkout@main"
End

It "leaves an example checkout that is pinned to a commit already"
action go-build "uses: actions/checkout@${SHA_A} # v7.0.1"
readme go-build "${SHA_B}"
When call fix go-build
The status should be success
The contents of file "$TREE/go-build/README.md" should include "  - uses: actions/checkout@${SHA_B}"
End

It "refuses, and leaves the README as it was, when a checkout it does not rewrite stays unpinned"
action go-build "uses: actions/checkout@${SHA_A} # v7.0.1"
printf '# go-build\n\n```yaml\nsteps:\n  - uses: %s\n```\n' "'actions/checkout@v4'" >"$TREE/go-build/README.md"
When call fix go-build
The status should be failure
The stderr should equal "::error::fix-generated-readme: $TREE/go-build/README.md still has an unpinned checkout: actions/checkout@v4'"
The contents of file "$TREE/go-build/README.md" should include "  - uses: 'actions/checkout@v4'"
End

It "refuses a quoted checkout whose reference only starts with a full commit SHA"
action go-build "uses: actions/checkout@${SHA_A} # v7.0.1"
printf '# go-build\n\n```yaml\nsteps:\n  - uses: %s\n```\n' "'actions/checkout@${SHA_B}-branch'" >"$TREE/go-build/README.md"
When call fix go-build
The status should be failure
The stderr should equal "::error::fix-generated-readme: $TREE/go-build/README.md still has an unpinned checkout: actions/checkout@${SHA_B}-branch'"
The contents of file "$TREE/go-build/README.md" should include "  - uses: 'actions/checkout@${SHA_B}-branch'"
End

It "leaves a quoted checkout that is pinned to a full commit SHA, in either quote"
action go-build "uses: actions/checkout@${SHA_A} # v7.0.1"
printf '# go-build\n\n```yaml\nsteps:\n  - uses: %s\n  - uses: %s\n```\n' "'actions/checkout@${SHA_B}'" "\"actions/checkout@${SHA_B}\"" >"$TREE/go-build/README.md"
When call fix go-build
The status should be success
The contents of file "$TREE/go-build/README.md" should include "  - uses: 'actions/checkout@${SHA_B}'"
The contents of file "$TREE/go-build/README.md" should include "  - uses: \"actions/checkout@${SHA_B}\""
End

It "fails, and leaves the README as it was, when the actions pin checkout differently"
action go-build "uses: actions/checkout@${SHA_A} # v7.0.1"
action go-lint "uses: actions/checkout@${SHA_B} # v7.0.2"
readme go-build
When call fix go-build
The status should be failure
The stderr should equal "::error::fix-generated-readme: the actions must pin actions/checkout to one full commit SHA with a version comment; found ${SHA_A} # v7.0.1, ${SHA_B} # v7.0.2"
The contents of file "$TREE/go-build/README.md" should include "  - uses: actions/checkout@v4"
End

It "fails when the actions' pin is a tag rather than a commit"
action go-build "uses: actions/checkout@v7 # v7"
readme go-build
When call fix go-build
The status should be failure
The stderr should end with "found v7 # v7"
End

It "fails when the actions' pin has no version comment"
action go-build "uses: actions/checkout@${SHA_A}"
readme go-build
When call fix go-build
The status should be failure
The stderr should end with "found ${SHA_A}"
End

It "fails when no action has a checkout step to take the pin from"
action go-build "run: true"
readme go-build
When call fix go-build
The status should be failure
The stderr should end with "found none"
End
End
