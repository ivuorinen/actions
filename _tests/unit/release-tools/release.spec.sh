#!/usr/bin/env shellspec
# _tools/release.sh creates one annotated vYYYY.MM.DD tag on HEAD, and the Makefile's release
# targets run it. Each example runs in a throwaway clone of a throwaway origin, on main, with
# stdin from /dev/null, so no terminal answers a confirmation. The make examples run copies of
# the Makefile and the release scripts, committed in that clone.

Describe "release tooling"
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

tags() { git -C "$T/work" tag -l | tr '\n' ' '; }
head_sha() { git -C "$T/work" rev-parse HEAD; }

# v2026.12.08's object type when it points at HEAD: "tag" for an annotated tag.
tag_on_head() {
  [ "$(git -C "$T/work" rev-parse 'v2026.12.08^{commit}')" = "$(head_sha)" ] &&
    git -C "$T/work" cat-file -t v2026.12.08
}

Describe "release.sh"
TOOL="${PROJECT_ROOT}/_tools/release.sh"
release() { (cd "$T/work" && sh "$TOOL" "$@" </dev/null); }
prep() { release --prep-only v2026.12.08 >/dev/null; }

It "creates an annotated tag on HEAD with --yes"
When call release --yes v2026.12.08
The status should be success
The output should include "Tag v2026.12.08 is not on origin"
The output should include "Created tag: v2026.12.08"
The output should include "it names v2026.12.08. A pushed tag stays"
The result of function tag_on_head should equal "tag"
End

It "fails, and creates no tag, without --yes when no terminal can confirm"
When call release v2026.12.08
The status should be failure
The output should include "Current HEAD:"
The stderr should include "Non-interactive session detected"
The stderr should include "Release cancelled; no tag was created"
The result of function tags should equal ""
End

It "prepares without asking, records HEAD and creates no tag"
When call release --prep-only v2026.12.08
The status should be success
The output should include "Preparation complete"
The contents of file "$T/work/.release-prepared-sha" should equal "$(head_sha)"
The result of function tags should equal ""
End

It "tags the prepared HEAD with --tag-only, and removes the record of it"
prep
When call release --tag-only --yes v2026.12.08
The status should be success
The output should include "SHA verified: HEAD matches prepared SHA"
The result of function tag_on_head should equal "tag"
The path "$T/work/.release-prepared-sha" should not be exist
End

It "refuses --tag-only, and creates no tag, when HEAD has moved since the preparation"
prep
git -C "$T/work" commit -q --allow-empty -m two
When call release --tag-only --yes v2026.12.08
The status should be failure
The output should include "Skipping preparation (--tag-only mode)"
The stderr should include "HEAD has moved since --prep-only. Aborting."
The result of function tags should equal ""
End

It "refuses --tag-only, and creates no tag, when origin has tagged the version since the preparation"
prep
git -C "$T/work" tag -a v2026.12.08 -m "Release v2026.12.08"
git -C "$T/work" push -q origin v2026.12.08
git -C "$T/work" tag -d v2026.12.08 >/dev/null
When call release --tag-only --yes v2026.12.08
The status should be failure
The output should include "Tag v2026.12.08 does not exist"
The stderr should include "Tag v2026.12.08 is already on origin"
The result of function tags should equal ""
End

It "shows the tag a dry run would create, and creates none"
When call release --dry-run v2026.12.08
The status should be success
The output should include "[DRY RUN] Would create tag: v2026.12.08"
The result of function tags should equal ""
End

It "refuses a version that is already tagged in the clone"
git -C "$T/work" tag -a v2026.12.08 -m "Release v2026.12.08"
When call release --yes v2026.12.08
The status should be failure
The output should include "Working directory is clean"
The stderr should include "Tag v2026.12.08 already exists"
The stderr should include "Use another version: a published release tag is never moved."
End

It "refuses a version origin has tagged, though the clone has not fetched it"
git -C "$T/work" tag -a v2026.12.08 -m "Release v2026.12.08"
git -C "$T/work" push -q origin v2026.12.08
git -C "$T/work" tag -d v2026.12.08 >/dev/null
When call release --yes v2026.12.08
The status should be failure
The output should include "Tag v2026.12.08 does not exist"
The stderr should include "Tag v2026.12.08 is already on origin"
The result of function tags should equal ""
End

It "refuses, and creates no tag, when origin cannot be asked"
git -C "$T/work" remote set-url origin "$T/missing.git"
When call release --yes v2026.12.08
The status should be failure
The output should include "Tag v2026.12.08 does not exist"
The stderr should include "Could not ask origin whether it has tag v2026.12.08"
The result of function tags should equal ""
End

It "refuses a version that is not vYYYY.MM.DD"
When call release --yes v2026.1.5
The status should be failure
The stderr should include "Invalid version format: v2026.1.5"
The stderr should include "Expected: vYYYY.MM.DD"
The result of function tags should equal ""
End
End

Describe "make release targets"
setup_make() {
  cp "${PROJECT_ROOT}/Makefile" "$T/work/"
  mkdir "$T/work/_tools"
  cp "${PROJECT_ROOT}"/_tools/release.sh "${PROJECT_ROOT}"/_tools/release-undo.sh \
    "${PROJECT_ROOT}"/_tools/shared.sh "$T/work/_tools/"
  git -C "$T/work" add Makefile _tools
  git -C "$T/work" commit -q -m tools
}
BeforeEach 'setup_make'

# run_make ARG...: make in the clone, without a VERSION or YES of the caller's environment, nor
# the variables an outer make, such as make test's, hands its sub-makes.
run_make() { (cd "$T/work" && env -u VERSION -u YES -u MAKEFLAGS -u MFLAGS -u MAKELEVEL make -s "$@" </dev/null); }

# A zone whose date differs from the UTC date now: UTC+14 from noon UTC, UTC-12 before it.
other_zone() {
  if [ "$(date -u +%H)" -ge 12 ]; then echo Etc/GMT-14; else echo Etc/GMT+12; fi
}
release_in_other_zone() { TZ="$(other_zone)" run_make release YES=1; }
local_date() { TZ="$(other_zone)" date +v%Y.%m.%d; }

It "tags today's UTC date when VERSION names none, in a zone whose date is another"
When call release_in_other_zone
The status should be success
The output should include "Created tag: $(date -u +v%Y.%m.%d)"
The result of function tags should equal "$(date -u +v%Y.%m.%d) "
The result of function local_date should not equal "$(date -u +v%Y.%m.%d)"
End

prep_and_tag() {
  run_make release-prep VERSION=v2026.12.08 >/dev/null && run_make release-tag VERSION=v2026.12.08 YES=1
}

It "prepares and tags with YES=1 on the command line, as the release skill does"
When call prep_and_tag
The status should be success
The output should include "Created tag: v2026.12.08"
The result of function tag_on_head should equal "tag"
The path "$T/work/.release-prepared-sha" should not be exist
End

yes_from_environment() {
  (cd "$T/work" && env -u VERSION -u MAKEFLAGS -u MFLAGS -u MAKELEVEL YES=1 make -s release-tag VERSION=v2026.12.08 </dev/null)
}

It "takes no YES from the environment"
When call yes_from_environment
The status should be failure
The output should include "Creating the tag for release v2026.12.08"
The stderr should include "Non-interactive session detected"
The result of function tags should equal ""
End

# A value that holds the word 1 among others is not 1 either.
Parameters
"yes"
"0 1"
"1 1"
"1 "
End

It "takes no YES but 1, such as YES='$1'"
When call run_make release-tag VERSION=v2026.12.08 "YES=$1"
The status should be failure
The output should include "Creating the tag for release v2026.12.08"
The stderr should include "Non-interactive session detected"
The result of function tags should equal ""
End

It "deletes an unpublished tag with release-undo YES=1"
git -C "$T/work" tag -a v2026.12.08 -m "Release v2026.12.08"
When call run_make release-undo YES=1
The status should be success
The output should include "Deleted tag v2026.12.08"
The result of function tags should equal ""
End

# make runs each script as sh _tools/<name>.sh, a relative path cd looks up in a CDPATH the
# caller exports, printing the directory it finds into the script's SCRIPT_DIR. The scripts
# unset it, as when run directly, and make passes its recipes none.
with_cdpath() { (cd "$T/work" && CDPATH=. sh "_tools/$1" "${@:2}" </dev/null); }

It "releases when run as sh _tools/release.sh with a CDPATH in the environment"
When call with_cdpath release.sh --yes v2026.12.08
The status should be success
The output should include "Created tag: v2026.12.08"
The result of function tags should equal "v2026.12.08 "
End

It "deletes an unpublished tag when run as sh _tools/release-undo.sh with a CDPATH in the environment"
git -C "$T/work" tag -a v2026.12.08 -m "Release v2026.12.08"
When call with_cdpath release-undo.sh --yes
The status should be success
The output should include "Deleted tag v2026.12.08"
The result of function tags should equal ""
End

recipe_cdpath() {
  (cd "$T/work" && CDPATH=. make -s --eval 'cdpath-probe: ; @printf "%s\n" "$${CDPATH-unset}"' cdpath-probe </dev/null)
}

It "passes its recipes no CDPATH"
When call recipe_cdpath
The status should be success
The output should equal "unset"
End

It "fails release-tag without a VERSION"
When call run_make release-tag YES=1
The status should be failure
The output should include "Usage: make release-tag VERSION=v2025.11.01 [YES=1]"
The stderr should include "Error 1"
End

# The Makefile runs recipes with -e, so a failing release.sh ends the recipe.
It "fails release-prep when release.sh fails, without reporting the preparation complete"
When call run_make release-prep VERSION=v2026.13.40
The status should be failure
The stderr should include "Invalid version format: v2026.13.40"
The output should not include "Preparation complete"
The path "$T/work/.release-prepared-sha" should not be exist
End

It "passes a VERSION with shell syntax to release.sh as data"
When call run_make release-dry VERSION='v1"; touch pwned; "'
The status should be failure
The output should include 'Previewing release v1"; touch pwned; " (dry run)'
The stderr should include 'Invalid version format: v1"; touch pwned; "'
The path "$T/work/pwned" should not be exist
End
End
End
