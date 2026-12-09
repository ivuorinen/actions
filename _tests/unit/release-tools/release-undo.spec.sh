#!/usr/bin/env shellspec
# _tools/release-undo.sh deletes the most recent vYYYY.MM.DD tag only while origin does not
# have it: a published release tag is never moved or deleted. Each example runs it in a
# throwaway clone of a throwaway origin, with stdin from /dev/null, so no terminal answers.

Describe "release-undo.sh"
TOOL="${PROJECT_ROOT}/_tools/release-undo.sh"

setup() {
  T="$(mktemp -d)"
  git init -q --bare "$T/origin.git"
  fixture_repo "$T/work"
  git -C "$T/work" commit -q --allow-empty -m one
  git -C "$T/work" branch -M main
  git -C "$T/work" remote add origin "$T/origin.git"
  git -C "$T/work" push -q origin main
}
cleanup() { rm -rf "$T"; }
BeforeEach 'setup'
AfterEach 'cleanup'

# tag NAME [push]: an annotated tag on HEAD, pushed to origin when the second word is push.
tag() {
  git -C "$T/work" tag -a "$1" -m "Release $1"
  if [ "${2:-}" = push ]; then
    git -C "$T/work" push -q origin "$1"
  fi
}

undo() { (cd "$T/work" && sh "$TOOL" "$@" </dev/null); }
tags() { git -C "$T/work" tag -l | tr '\n' ' '; }

It "deletes the latest release tag when origin does not have it, and keeps the rest"
tag v2026.11.30 push
tag v2026.12.08
tag v2026
When call undo --yes
The status should be success
The output should include "Most recent release tag: v2026.12.08"
The output should include "Deleted tag v2026.12.08"
The result of function tags should equal "v2026 v2026.11.30 "
End

It "refuses the latest tag when origin has it, and deletes nothing"
tag v2026.11.30
tag v2026.12.08 push
When call undo --yes
The status should be failure
The output should include "Most recent release tag: v2026.12.08"
The stderr should include "v2026.12.08 is on origin: a published release tag is never moved or deleted"
The result of function tags should equal "v2026.11.30 v2026.12.08 "
End

It "refuses when origin cannot be asked, and deletes nothing"
tag v2026.12.08
git -C "$T/work" remote set-url origin "$T/missing.git"
When call undo --yes
The status should be failure
The output should include "Most recent release tag: v2026.12.08"
The stderr should include "Could not ask origin whether v2026.12.08 is published; nothing was deleted"
The result of function tags should equal "v2026.12.08 "
End

It "deletes nothing without --yes when no terminal can confirm"
tag v2026.12.08
When call undo
The status should be failure
The output should include "v2026.12.08 is not on origin"
The stderr should include "Non-interactive session detected"
The stderr should include "Nothing was deleted"
The result of function tags should equal "v2026.12.08 "
End

It "reports that there is no release tag when no tag is vYYYY.MM.DD"
tag v2026
When call undo --yes
The status should be success
The output should include "No release tag found"
The result of function tags should equal "v2026 "
End

It "refuses an argument it does not know"
When call undo --force
The status should be failure
The stderr should include "Usage:"
End

# A git failure stops the script; it is not read as an empty tag list.
It "fails, without reporting that there is no release tag, when git cannot list the tags"
mkdir "$T/plain"
When call sh -c 'cd "$1" && GIT_CEILING_DIRECTORIES="$2" sh "$3" --yes </dev/null' sh "$T/plain" "$T" "$TOOL"
The status should be failure
The stderr should include "not a git repository"
The output should not include "No release tag found"
End
End
