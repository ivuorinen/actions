#!/usr/bin/env shellspec
# _tools/update-tool-digests.py: the pins it finds in this repository, and how it rewrites them
# for a new version. offline.py serves each release from a directory, so no example reaches the
# network; each one runs the script on copies of the repository's own pinned files.

Describe "update-tool-digests.py"
OFFLINE="${PROJECT_ROOT}/_tests/unit/update-tool-digests/offline.py"
SETUP=".github/actions/setup-test-environment/action.yml"

# No token is inherited: the script checks one before any request, so one in the environment
# could fail an example that is not about tokens. The examples about tokens set their own.
# A failed hook skips AfterEach, so the hook removes the directory it made before one it could not.
# The cosign first on PATH is offline.py's stand-in, so no example runs one that reaches the network.
# It takes its paths from the environment, so no character in them is read as shell. PATH
# separates its directories with colons, so WEB, whose bin goes first on it, is made under /tmp
# when TMPDIR holds one. The hook fails unless the script's own lookup, shutil.which, finds the
# stand-in: it passes over a file it cannot run, as on a filesystem mounted noexec, for the next
# cosign on PATH.
setup() {
  local web_tmp
  ROOT=$(mktemp -d) || return 1
  case ${TMPDIR:-} in
  *:*) web_tmp=/tmp ;;
  *) web_tmp=${TMPDIR:-/tmp} ;;
  esac
  WEB=$(TMPDIR=$web_tmp mktemp -d) || {
    rm -rf "$ROOT"
    return 1
  }
  unset GH_TOKEN GITHUB_TOKEN
  export STAND_IN_OFFLINE="$OFFLINE" STAND_IN_WEB="$WEB"
  mkdir "${WEB}/bin" &&
    printf '%s\n' '#!/bin/sh' 'exec python3 -I "$STAND_IN_OFFLINE" cosign "$STAND_IN_WEB" "$@"' >"${WEB}/bin/cosign" &&
    chmod +x "${WEB}/bin/cosign" || {
    cleanup
    return 1
  }
  PATH="${WEB}/bin:${PATH}"
  [ "$(python3 -I -c 'import shutil; print(shutil.which("cosign"))')" = "${WEB}/bin/cosign" ] || {
    printf 'the cosign the script finds is not the stand-in in %s/bin\n' "$WEB" >&2
    cleanup
    return 1
  }
}
cleanup() { rm -rf "$ROOT" "$WEB"; }
BeforeEach 'setup'
AfterEach 'cleanup'

# unchanged FILE COPY: whether FILE is still a regular file holding COPY's bytes, the trailing
# newlines included, which The contents of file trims.
unchanged() { [ -f "$1" ] && [ ! -L "$1" ] && cmp -s "$2" "$1"; }

# pins_rows FILE PREFIX ROWS: whether the lines of FILE naming an archive whose name starts with
# PREFIX are ROWS, one per line, in any order: none missing, none more, and none naming more than
# the archive, which install_tool.py would not find. The last byte of FILE is a newline too, which
# the lines compared cannot show: grep ends its last line with one, and a command substitution
# drops it.
pins_rows() {
  [ "$(grep -F "  $2" "$1" | sort)" = "$(printf '%s\n' "$3" | sort)" ] &&
    [ "$(tail -c 1 "$1" | od -A n -t x1 | tr -d ' ')" = 0a ]
}

# copy FILE...: copy each of the repository's FILE to the same path under ROOT.
copy() {
  local file
  for file in "$@"; do
    mkdir -p "${ROOT}/$(dirname "$file")"
    cp "${PROJECT_ROOT}/${file}" "${ROOT}/${file}"
  done
}

# set_version NAME VERSION FILE...: set the env entry NAME to VERSION in each FILE under ROOT.
set_version() {
  local name=$1 value=$2 file
  shift 2
  for file in "$@"; do
    sed -E "s/^([[:space:]]*${name}: )'?[^'[:space:]]+'?\$/\\1'${value}'/" "${ROOT}/${file}" >"${ROOT}/${file}.new"
    mv "${ROOT}/${file}.new" "${ROOT}/${file}"
  done
}

# edit_makefile SED: edit the Makefile under ROOT with the sed -E program SED.
edit_makefile() {
  sed -E "$1" "${ROOT}/Makefile" >"${ROOT}/Makefile.new"
  mv "${ROOT}/Makefile.new" "${ROOT}/Makefile"
}

offline() { python3 -I "$OFFLINE" "$@"; }
update() { python3 -I "$OFFLINE" run "$WEB" --root "$ROOT" "$@"; }
# list_pins ARG...: the script's --list with each ARG, under offline.py too, so a fetch fails.
list_pins() { python3 -I "$OFFLINE" run "$WEB" --list "$@"; }
# listed TOOL...: whether --list reads each TOOL's pins under ROOT, the versions their comments
# and names record included, as its version's.
listed() { list_pins --root "$ROOT" "$@" >/dev/null 2>&1; }
# downloads URL: how many times the last runs fetched URL.
downloads() { grep -cxF -- "$1" "${WEB}/requests.log" || true; }
# request_line URL: the line of the request log URL is on, printed only when it is on exactly one.
request_line() {
  local found
  found=$(grep -n -x -F -- "$1" "${WEB}/requests.log" | cut -d: -f1)
  [ "$(printf '%s\n' "$found" | wc -l)" -eq 1 ] && printf '%s\n' "$found"
}
# archive_requests: how many requests the last runs made for a .tar.gz or a .zip, any archive's;
# nothing, which no count compares equal to, when they made no request at all.
archive_requests() { grep -c -E '\.(tar\.gz|zip)$' "${WEB}/requests.log" 2>/dev/null; }
# act_arms_pinned: whether the setup action's case arms pin each Act archive to the digest
# WEB/digests, the release's served sums, gives it: the x86_64 arm the x86_64 tarball's, and the
# arm64 arm the arm64 tarball's, so digests swapped between the arms fail.
act_arms_pinned() {
  local arch digest
  for arch in x86_64 arm64; do
    digest=$(awk -v asset="act_Linux_${arch}.tar.gz" '$2 == asset { print $1 }' "${WEB}/digests")
    [ -n "$digest" ] || return 1
    grep -q -F "ACT_ARCH=\"${arch}\"; EXPECTED_CHECKSUM=\"${digest}\"" "${ROOT}/${SETUP}" || return 1
  done
}
# ran COMMAND ARG...: run COMMAND as a step before an example's own run, printing its exit status
# and then all it printed, errors included, so one comparison checks the step whole.
ran() {
  local out status
  out=$("$@" 2>&1) && status=0 || status=$?
  printf '%s\n%s\n' "$status" "$out"
}
# tflint_pinned: how many digests the block of the action under ROOT pins, before its version moves.
tflint_pinned() { list_pins --root "$ROOT" tflint | sed -E 's/^.*: ([0-9]+) digests? in .*$/\1/'; }
# tflint_release ARG...: serve TFLint v9.9.9 with each ARG, a zip or a switch of offline github,
# then the zip of each platform terraform-lint-fix/tools.sha256 pins Terraform for, which a
# release has to list.
tflint_release() {
  offline github "$WEB" terraform-linters/tflint v9.9.9 --checksums checksums.txt "$@" tflint_linux_amd64.zip \
    tflint_linux_arm64.zip tflint_darwin_amd64.zip tflint_darwin_arm64.zip tflint_windows_amd64.zip
}

Describe "--list"
# offline.py notes each fetch, and each connection that would leave the machine, in
# requests.log, and fails it: a URL no example serves fails as a 404 would.
It "finds every version and pin in this repository without the network"
When call list_pins
The status should be success
The output should match pattern "trivy *: * digests in docker-build/tools.sha256, security-scan/tools.sha256*"
The output should match pattern "*trufflehog *: 1 digest in .github/actions/install-trufflehog/action.yml*"
The output should not include ": 0 digests"
Assert test ! -e "${WEB}/requests.log"
End

# Each tool named, which the other examples name one at a time, fetches nothing either.
It "lists each tool named, every one, as with none named and without the network"
read -r -a names <<<"$(list_pins | cut -d ' ' -f 1 | tr '\n' ' ')"
When call list_pins "${names[@]}"
The status should be success
The output should equal "$(list_pins)"
Assert test ! -e "${WEB}/requests.log"
End

# Named here rather than read from the table, so a tool dropped from it shows: the other tools
# would still print, and a tool not listed prints no ": 0 digests".
It "lists every tool whose release binary this repository pins"
listed_tools() { list_pins | cut -d ' ' -f 1; }
When call listed_tools
The status should be success
The output should equal "$(lines trivy gitleaks jactionlint bun terraform tflint composer composer-lts trufflehog shfmt act opengrep gh-action-readme)"
End

It "fails, naming the file, when a pinned file is not UTF-8 text"
copy docker-build/action.yml docker-build/tools.sha256 security-scan/action.yml security-scan/tools.sha256
printf '\377\n' >>"${ROOT}/docker-build/tools.sha256"
When call list_pins --root "$ROOT" trivy
The status should equal 1
The stderr should start with "error: docker-build/tools.sha256 is not UTF-8 text: 'utf-8' codec can't decode byte 0xff"
End

It "fails when two copies of a version disagree, without the network"
copy php-tests/action.yml pr-lint/action.yml
version=$(pinned_version pr-lint COMPOSER_TOOL_VERSION)
set_version COMPOSER_TOOL_VERSION 9.9.9 php-tests/action.yml
When call list_pins --root "$ROOT" composer
The status should equal 1
The stderr should equal "error: composer: the versions disagree: php-tests/action.yml 9.9.9, pr-lint/action.yml ${version}"
Assert test ! -e "${WEB}/requests.log"
End

It "fails when a pin is no longer where the table finds it"
copy "$SETUP"
sed -E '/ACT_ARCH="arm64"/d' "${ROOT}/${SETUP}" >"${ROOT}/setup.new"
mv "${ROOT}/setup.new" "${ROOT}/${SETUP}"
When call list_pins --root "$ROOT" act
The status should equal 1
The stderr should include "error: ${SETUP}: expected one match of"
The stderr should include "found 0"
End

# The shell assigns all of an arm up to its ;;, so anything after the digest's closing quote
# would be compared with the archive's hash too.
It "fails when a case arm assigns more than the digest it pins"
copy "$SETUP"
sed -E 's/(ACT_ARCH="arm64"; EXPECTED_CHECKSUM="[0-9a-f]{64}")/\1extra/' "${ROOT}/${SETUP}" >"${ROOT}/setup.new"
mv "${ROOT}/setup.new" "${ROOT}/${SETUP}"
When call list_pins --root "$ROOT" act
The status should equal 1
The stderr should include "error: ${SETUP}: expected one match of"
The stderr should include "found 0"
End

# An arm commented out is no pin: on x86_64 the action would take the unsupported-architecture
# arm instead.
It "fails when the case arm of a pin is commented out"
copy "$SETUP"
sed -E 's/^( *)(x86_64\) ACT_ARCH=)/\1# \2/' "${ROOT}/${SETUP}" >"${ROOT}/setup.new"
mv "${ROOT}/setup.new" "${ROOT}/${SETUP}"
When call list_pins --root "$ROOT" act
The status should equal 1
The stderr should include "error: ${SETUP}: expected one match of"
The stderr should include "found 0"
End

# The version make docs fetches, as the repository's Makefile sets it.
makefile_version() { sed -n -E 's/^GAR_VERSION := //p' "${PROJECT_ROOT}/Makefile"; }

# Make keeps a quote, and white space before the end of the line or a comment, as part of a
# variable's value, so the tag make docs fetches would hold them. ?= sets it only when the
# environment does not, and the run reads such a line whole.
Describe "a Makefile version Make reads with more than the release"
# The value the run reads as the version: the version between $3 and $4.
Parameters
"s/^(GAR_VERSION := )([^ ]+)\$/\\1'\\2'/" "quoted" "'" "'"
"s/^(GAR_VERSION := [^ ]+)\$/\\1  /" "followed by spaces" "" "  "
"s/^(GAR_VERSION := [^ ]+)\$/\\1 # the release/" "followed by a space and a comment" "" " "
"s/^GAR_VERSION := /GAR_VERSION ?= /" "assigned with ?=" "GAR_VERSION ?= " ""
End

It "fails on a version $2"
copy Makefile
edit_makefile "$1"
When call list_pins --root "$ROOT" gh-action-readme
The status should equal 1
The stderr should equal "error: gh-action-readme ${3}$(makefile_version)${4}: not a release version, digits and dots after an optional v"
End
End

# Make drops the white space between := and the value, and reads one assignment however it is
# spaced or marked. Each parameter is the start of the line before the version, printf %b's
# escapes read in it.
Describe "a Makefile version Make reads as the release"
Parameters
"GAR_VERSION :=  " "after two spaces"
"GAR_VERSION :=\t" "after a tab"
"GAR_VERSION:=" "with no space around :="
"override GAR_VERSION := " "assigned with override"
End

It "reads the version $2"
copy Makefile
listed=$(list_pins --root "$ROOT" gh-action-readme)
edit_makefile "s/^GAR_VERSION := /$(printf '%b' "$1")/"
When call list_pins --root "$ROOT" gh-action-readme
The status should be success
The output should equal "$listed"
End
End

# Make uses the last assignment, so the value the first sets is not the one make docs uses. A
# define sets the lines up to endef, an undefine none, after any of export, override and private
# in any order, a private one leaving the variable empty in every recipe, and a target-specific
# assignment, or an assignment or undefine in $(eval ...), sets it too, a comment after it or
# not, as does one Make joins from lines ending in a backslash, before the name or after it. An
# even run of backslashes joins nothing, so the line after a comment ending in two sets it too.
# The run reads NAME and an operator, or a define or undefine of NAME, anywhere in a line as
# setting it, so it refuses them in another variable's value as well, a line joined to that
# value included, though Make would set nothing. Each parameter is the lines added, printf %b's
# escapes read in it.
Describe "a second assignment of a Makefile variable the run reads"
Parameters
"GAR_VERSION = 0.0.1"
"override GAR_VERSION := 0.0.1"
"  GAR_VERSION += -rc"
"define GAR_VERSION\n0.0.1\nendef"
"override define GAR_VERSION :=\n0.0.1\nendef"
"undefine GAR_VERSION"
"export define GAR_VERSION\n0.0.1\nendef"
"override export define GAR_VERSION\n0.0.1\nendef"
"export override define GAR_VERSION\n0.0.1\nendef"
"private define GAR_VERSION\n0.0.1\nendef"
"export undefine GAR_VERSION"
"private undefine GAR_VERSION"
"export \\\\\ndefine GAR_VERSION\n0.0.1\nendef"
"docs: GAR_VERSION := 0.0.1"
"\$(eval GAR_VERSION := 0.0.1)"
"\$(eval GAR_VERSION := 0.0.1) # a comment after it"
"\$(eval undefine GAR_VERSION)"
"OTHER := \$(eval export undefine GAR_VERSION)"
"GAR_VERSION \\\\\n:= 0.0.1"
"override \\\\\nGAR_VERSION := 0.0.1"
"export \\\\\n  GAR_VERSION \\\\\n  := 0.0.1"
"override \\\\\ndefine \\\\\nGAR_VERSION\n0.0.1\nendef"
"# note \\\\\\\\\nGAR_VERSION := 0.0.1"
"OTHER := a GAR_VERSION := 0.0.1"
"OTHER := a \\\\\nGAR_VERSION := 0.0.1"
"override GAR_SHA256_Linux_x86_64 := 0000000000000000000000000000000000000000000000000000000000000000"
"GAR_SHA256_Darwin_arm64 = 0000000000000000000000000000000000000000000000000000000000000000"
"define GAR_SHA256_Linux_arm64\n0000000000000000000000000000000000000000000000000000000000000000\nendef"
"export define GAR_SHA256_Linux_arm64\n0000000000000000000000000000000000000000000000000000000000000000\nendef"
"\$(eval undefine GAR_SHA256_Linux_x86_64)"
"GAR_SHA256_Linux_x86_64 \\\\\n  \\\\\n= 0000000000000000000000000000000000000000000000000000000000000000"
End

It "fails for '$1'"
copy Makefile
printf '%b\n' "$1" >>"${ROOT}/Makefile"
When call list_pins --root "$ROOT" gh-action-readme
The status should equal 1
The stderr should include "error: Makefile: expected one match of"
The stderr should end with "found 2"
End
End

# A comment sets nothing, a comment line or the rest of a line after a #, and neither does a line
# Make joins to a comment, after an odd run of backslashes ending it. Each parameter is the lines
# added, printf %b's escapes read in it.
Describe "a Makefile line naming a pin that sets nothing"
Parameters
"# GAR_VERSION := 0.0.1"
"OTHER := 1 # GAR_VERSION := 0.0.1"
"OTHER := 1 # GAR_SHA256_Linux_x86_64 := 0000000000000000000000000000000000000000000000000000000000000000"
"OTHER := 1 # note \\\\\nGAR_VERSION := 0.0.1"
"# Old example: \\\\\nGAR_VERSION := 0.0.1"
"# Older example: \\\\\\\\\\\\\nGAR_VERSION := 0.0.1"
End

It "skips '$1'"
copy Makefile
listed=$(list_pins --root "$ROOT" gh-action-readme)
printf '%b\n' "$1" >>"${ROOT}/Makefile"
When call list_pins --root "$ROOT" gh-action-readme
The status should be success
The output should equal "$listed"
End
End

# after_pin NAME COMMENT LINE: end the Makefile's NAME := value line with COMMENT and add LINE
# after it, each as it is.
after_pin() {
  NAME=$1 COMMENT=$2 LINE=$3 awk '
    index($0, ENVIRON["NAME"] " := ") == 1 { print $0 ENVIRON["COMMENT"]; print ENVIRON["LINE"]; next }
    { print }' "${ROOT}/Makefile" >"${ROOT}/Makefile.new"
  mv "${ROOT}/Makefile.new" "${ROOT}/Makefile"
}

# A comment right after a pin's own value ends as any other line does: an even run of backslashes
# ending it joins nothing, so a second assignment on the line after it sets the pin, and an odd
# run joins that line to the comment, where it sets nothing.
Describe "a second assignment after a comment a pin's own line ends with an even run of backslashes"
Parameters
GAR_VERSION '# the release \\' 'GAR_VERSION := 0.0.1'
GAR_VERSION '# the release \\\\' 'GAR_VERSION := 0.0.1'
GAR_SHA256_Linux_x86_64 '# its archive \\' 'GAR_SHA256_Linux_x86_64 := 0000000000000000000000000000000000000000000000000000000000000000'
End

It "fails for '$3' after '$1 := ...$2'"
copy Makefile
after_pin "$1" "$2" "$3"
When call list_pins --root "$ROOT" gh-action-readme
The status should equal 1
The stderr should include "error: Makefile: expected one match of"
The stderr should end with "found 2"
End
End

Describe "an assignment Make joins to a comment a pin's own line ends with"
Parameters
GAR_VERSION '# the release \' 'GAR_VERSION := 0.0.1'
GAR_VERSION '# the release \\\' 'GAR_VERSION := 0.0.1'
GAR_SHA256_Linux_x86_64 '# its archive \' 'GAR_SHA256_Linux_x86_64 := 0000000000000000000000000000000000000000000000000000000000000000'
End

It "skips '$3' after '$1 := ...$2'"
copy Makefile
listed=$(list_pins --root "$ROOT" gh-action-readme)
after_pin "$1" "$2" "$3"
When call list_pins --root "$ROOT" gh-action-readme
The status should be success
The output should equal "$listed"
End
End

# The digest make docs checks, as the repository's Makefile sets it for x86-64 Linux.
makefile_digest() { sed -n -E 's/^GAR_SHA256_Linux_x86_64 := //p' "${PROJECT_ROOT}/Makefile"; }

# As with the version, only := and the white space after it are no part of the digest.
Describe "a Makefile digest Make reads with more than the digest"
# The value the run reads as the digest: the digest between $3 and $4.
Parameters
"s/^GAR_SHA256_Linux_x86_64 := /GAR_SHA256_Linux_x86_64 ?= /" "assigned with ?=" "GAR_SHA256_Linux_x86_64 ?= " ""
"s/^(GAR_SHA256_Linux_x86_64 := [0-9a-f]+)\$/\\1 /" "followed by a space" "" " "
"s/^(GAR_SHA256_Linux_x86_64 := [0-9a-f]+)\$/\\1 # its archive/" "followed by a space and a comment" "" " "
End

It "fails on a digest $2"
copy Makefile
edit_makefile "$1"
When call list_pins --root "$ROOT" gh-action-readme
The status should equal 1
The stderr should equal "error: Makefile: '${3}$(makefile_digest)${4}' is not a lowercase SHA-256"
End
End

It "reads a Makefile digest after other white space Make drops"
copy Makefile
listed=$(list_pins --root "$ROOT" gh-action-readme)
edit_makefile "s/^GAR_SHA256_Linux_x86_64 := /GAR_SHA256_Linux_x86_64:=$(printf '\t') /"
When call list_pins --root "$ROOT" gh-action-readme
The status should be success
The output should equal "$listed"
End

# install_tool.py reads a pin only in a digest, two spaces and the archive's name: in any other
# form the line pins nothing, and the install fails on the platform of that archive.
Describe "a line of a sums file in a form install_tool.py reads no pin in"
Parameters
"%s %s" "one space"
"%s\t%s" "a tab"
"%s   %s" "three spaces"
" %s  %s" "a space before it"
"%s  %s " "a space after it"
"%s *%s" "sha256sum's binary mark"
End

It "fails with $2"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
pins="${ROOT}/terraform-lint-fix/tools.sha256"
awk -v format="$1\n" '/_windows_amd64\.zip$/ { printf format, $1, $2; next } { print }' "$pins" >"${pins}.new"
mv "${pins}.new" "$pins"
line=$(grep -F '_windows_amd64.zip' "$pins")
shown=$(python3 -I -c 'import sys; print(repr(sys.argv[1]))' "$line")
When call list_pins --root "$ROOT" terraform
The status should equal 1
The stderr should equal "error: terraform-lint-fix/tools.sha256: ${shown} is not 'digest  name', the line install_tool.py reads"
End
End

# install_tool.py skips a line starting with #, so a comment naming an archive is no pin either.
It "skips a comment line of a sums file"
copy docker-build/action.yml docker-build/tools.sha256 security-scan/action.yml security-scan/tools.sha256
listed=$(list_pins --root "$ROOT" trivy)
printf '#  trivy_%s_Linux-64bit.tar.gz\n' "$(pinned_version docker-build TRIVY_VERSION)" >>"${ROOT}/docker-build/tools.sha256"
When call list_pins --root "$ROOT" trivy
The status should be success
The output should equal "$listed"
End

# YAML reads a quote that does not pair as part of the value, which no release's tag is.
Describe "a version whose quote does not pair"
Parameters
"s/(ACT_VERSION: )'([^']+)'/\1\2'/" after
"s/(ACT_VERSION: )'([^']+)'/\1'\2/" before
End

It "fails with the quote only $2 it"
copy "$SETUP"
sed -E "$1" "${ROOT}/${SETUP}" >"${ROOT}/setup.new"
mv "${ROOT}/setup.new" "${ROOT}/${SETUP}"
When call list_pins --root "$ROOT" act
The status should equal 1
The stderr should include "error: ${SETUP}: expected one match of"
The stderr should include "found 0"
End
End

It "names the tools it knows when asked for another"
When call list_pins nosuchtool
The status should equal 1
The stderr should include "error: unknown tool nosuchtool; the tools are trivy, gitleaks"
End

# Without the version its digests are of, a replaced archive would read as an update.
It "fails when the comment naming the version of a file's digests is gone"
copy "$SETUP"
sed -E '/The SHA-256 values below are of the act /d' "${ROOT}/${SETUP}" >"${ROOT}/setup.new"
mv "${ROOT}/setup.new" "${ROOT}/${SETUP}"
When call list_pins --root "$ROOT" act
The status should equal 1
The stderr should include "error: ${SETUP}: expected one match of 'The SHA-256 values below are of the act"
End

It "fails when the table names no version for a file's digests"
When call offline unnamed "$WEB" shfmt
The status should equal 1
The stderr should equal "error: shfmt: ${SETUP} names no version its digests are of"
Assert test ! -e "${WEB}/requests.log"
End

# Digests moved by hand under a comment left naming the old version would read as that
# version's to the next update, which would then take a replaced archive for an update.
It "fails when a comment names a version other than the one pinned"
copy "$SETUP"
version=$(pinned_version .github/actions/setup-test-environment ACT_VERSION)
sed -E 's/(The SHA-256 values below are of the act )[^ ]+ /\10.0.1 /' "${ROOT}/${SETUP}" >"${ROOT}/setup.new"
mv "${ROOT}/setup.new" "${ROOT}/${SETUP}"
When call list_pins --root "$ROOT" act
The status should equal 1
The stderr should equal "error: act ${version}: pins record another version: ${SETUP} 0.0.1"
End

It "fails when a sums file's lines name another version, as a bump leaves them until the update"
copy docker-build/action.yml docker-build/tools.sha256 security-scan/action.yml security-scan/tools.sha256
version=$(pinned_version docker-build TRIVY_VERSION)
set_version TRIVY_VERSION 9.9.9 docker-build/action.yml security-scan/action.yml
When call list_pins --root "$ROOT" trivy
The status should equal 1
The stderr should equal "error: trivy 9.9.9: pins record another version: docker-build/tools.sha256 ${version}, security-scan/tools.sha256 ${version}"
End

# An update writes a file whole, so one line recording an older version was edited by hand, and
# would let a replaced archive of the current version through as an update.
It "fails, fetching nothing, when a sums file's lines of a tool record two versions"
copy docker-build/action.yml docker-build/tools.sha256 security-scan/action.yml security-scan/tools.sha256
version=$(pinned_version docker-build TRIVY_VERSION)
awk -v v="$version" '!done && index($0, "  trivy_" v "_") { sub("trivy_" v "_", "trivy_0.0.1_"); done = 1 } { print }' \
  "${ROOT}/docker-build/tools.sha256" >"${ROOT}/sums.new"
mv "${ROOT}/sums.new" "${ROOT}/docker-build/tools.sha256"
cp "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
cp "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
When call update trivy
The status should equal 1
The stderr should equal "error: docker-build/tools.sha256: its lines record 0.0.1, ${version}, where an update writes one"
Assert unchanged "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
Assert test ! -e "${WEB}/requests.log"
End

# The block is the YAML block scalar, every line indented deeper than its key and the blank lines
# between them, so a line that is not a digest fails rather than ending the block, and leaving
# the lines after it unchecked, and unwritten by an update.
It "fails on a line of a block of digests that is not a digest"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
awk '/DEFAULT_TFLINT_SHA256: \|/ { at = NR } at && NR == at + 2 { sub(/[0-9a-f]+/, "not-a-digest") } { print }' \
  "${ROOT}/terraform-lint-fix/action.yml" >"${ROOT}/action.new"
mv "${ROOT}/action.new" "${ROOT}/terraform-lint-fix/action.yml"
When call list_pins --root "$ROOT" tflint
The status should equal 1
The stderr should equal "error: terraform-lint-fix/action.yml: 'not-a-digest' in a block of digests is not a lowercase SHA-256"
End

# YAML's white space is the space and the tab alone, so a line holding a no-break space is in the
# scalar, and so is the digest after it, which the action would accept.
It "fails on a line of a block holding only a no-break space, before one more digest"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
awk -v nbsp="$(printf '\302\240')" -v extra="$(printf '%064d' 0)" '
  /DEFAULT_TFLINT_SHA256: \|/ { at = NR }
  at && NR == at + 1 { match($0, /^ */); pad = substr($0, 1, RLENGTH) }
  at && !done && NR > at && $0 !~ /^ *[0-9a-f]+$/ { print pad nbsp; print pad extra; done = 1 }
  { print }' "${ROOT}/terraform-lint-fix/action.yml" >"${ROOT}/action.new"
mv "${ROOT}/action.new" "${ROOT}/terraform-lint-fix/action.yml"
When call list_pins --root "$ROOT" tflint
The status should equal 1
The stderr should equal "error: terraform-lint-fix/action.yml: '\xa0' in a block of digests is not a lowercase SHA-256"
End

# YAML breaks lines at LF here, so two digests joined by a vertical tab are one line of the block,
# which is not a digest, though Python's splitlines() would read two.
It "fails on two digests of a block joined by a vertical tab"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
pair=$(awk '/DEFAULT_TFLINT_SHA256: \|/ { getline a; getline b; split(a, x, " "); split(b, y, " "); print x[1], y[1]; exit }' \
  "${ROOT}/terraform-lint-fix/action.yml")
awk -v vt="$(printf '\v')" '/DEFAULT_TFLINT_SHA256: \|/ { at = NR }
  at && NR == at + 1 { first = $0; next }
  at && NR == at + 2 { sub(/^ */, ""); print first vt $0; next }
  { print }' "${ROOT}/terraform-lint-fix/action.yml" >"${ROOT}/action.new"
mv "${ROOT}/action.new" "${ROOT}/terraform-lint-fix/action.yml"
When call list_pins --root "$ROOT" tflint
The status should equal 1
The stderr should equal "error: terraform-lint-fix/action.yml: '${pair% *}\x0b${pair#* }' in a block of digests is not a lowercase SHA-256"
End

It "fails on a blank line between the digests of a block"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
awk '/DEFAULT_TFLINT_SHA256: \|/ { at = NR } { print } at && NR == at + 1 { print "" }' \
  "${ROOT}/terraform-lint-fix/action.yml" >"${ROOT}/action.new"
mv "${ROOT}/action.new" "${ROOT}/terraform-lint-fix/action.yml"
When call list_pins --root "$ROOT" tflint
The status should equal 1
The stderr should equal "error: terraform-lint-fix/action.yml: a blank line in a block of digests is not a lowercase SHA-256"
End

# YAML ends a block scalar at a comment indented less deep than its first line, so the block does.
It "ends a block of digests at a comment indented less deep than its digests"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
awk '/DEFAULT_TFLINT_SHA256: \|/ { at = NR; match($0, /^ */); pad = substr($0, 1, RLENGTH) " " }
  at && !done && NR > at && $0 !~ /^ *[0-9a-f]+$/ { print pad "# a comment after the block"; done = 1 }
  { print }' "${ROOT}/terraform-lint-fix/action.yml" >"${ROOT}/action.new"
mv "${ROOT}/action.new" "${ROOT}/terraform-lint-fix/action.yml"
count=$(sed -n -E 's/^ *# Zips in the release: ([0-9]+)$/\1/p' "${ROOT}/terraform-lint-fix/action.yml")
version=$(sed -n -E "s/^ *DEFAULT_TFLINT_VERSION: '([^']+)'$/\1/p" "${ROOT}/terraform-lint-fix/action.yml")
When call list_pins --root "$ROOT" tflint
The status should be success
The output should equal "tflint ${version}: ${count} digests in terraform-lint-fix/action.yml"
The contents of file "${ROOT}/terraform-lint-fix/action.yml" should include "# a comment after the block"
End

# The block names no zip, so only the count of zips its comment records shows a digest deleted
# from it, or one copied over another: a runner whose zip lost its digest could not install TFLint.
Describe "a block of digests that does not hold one of each zip its comment counts"
Parameters
"!(at && NR == at + 2) { print }" "1" "1" "a digest deleted"
"at && NR == at + 1 { first = \$0 } at && NR == at + 2 { \$0 = first } { print }" "1" "0" "a digest copied over another"
End

It "fails on $4"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
count=$(sed -n -E 's/^ *# Zips in the release: ([0-9]+)$/\1/p' "${ROOT}/terraform-lint-fix/action.yml")
awk "/DEFAULT_TFLINT_SHA256: \\|/ { at = NR } $1" "${ROOT}/terraform-lint-fix/action.yml" >"${ROOT}/action.new"
mv "${ROOT}/action.new" "${ROOT}/terraform-lint-fix/action.yml"
When call list_pins --root "$ROOT" tflint
The status should equal 1
The stderr should equal "error: terraform-lint-fix/action.yml: the block holds $((count - $2)) different digests in $((count - $3)) lines, where its comment records ${count} archives"
End
End

# The count is compared as written, so one longer than Python reads as an int fails as any other
# count does, not with a traceback.
It "fails on a count of zips longer than Python reads as an int"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
count=$(sed -n -E 's/^ *# Zips in the release: ([0-9]+)$/\1/p' "${ROOT}/terraform-lint-fix/action.yml")
long=$(python3 -I -c 'print("1" + "0" * 4400)')
sed -E "s/^( *# Zips in the release: )[0-9]+\$/\\1${long}/" "${ROOT}/terraform-lint-fix/action.yml" >"${ROOT}/action.new"
mv "${ROOT}/action.new" "${ROOT}/terraform-lint-fix/action.yml"
When call list_pins --root "$ROOT" tflint
The status should equal 1
The stderr should equal "error: terraform-lint-fix/action.yml: the block holds ${count} different digests in ${count} lines, where its comment records ${long} archives"
End
End

# A release does not replace or add an archive under a version already pinned: a digest its pin
# does not hold, while the version the pin records stays, is refused, so no run re-pins a
# replaced archive.
Describe "a replaced or added archive"
REFUSED="does not hold: an archive replaced or added under the same version is not pinned"
It "is refused for a digest inline, and nothing is downloaded or written"
copy "$SETUP"
cp "${ROOT}/${SETUP}" "${WEB}/before"
version=$(pinned_version .github/actions/setup-test-environment ACT_VERSION)
offline github "$WEB" nektos/act "v${version}" --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should equal 1
The stderr should match pattern "error: the release now gives act_Linux_*.tar.gz ${version} the SHA-256 *, which its pin for ${version} ${REFUSED}"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
Assert test "$(downloads "https://github.com/nektos/act/releases/download/v${version}/act_Linux_x86_64.tar.gz")" -eq 0
Assert test "$(downloads "https://github.com/nektos/act/releases/download/v${version}/act_Linux_arm64.tar.gz")" -eq 0
End

It "is refused for the lines of a sums file"
copy security-scan/action.yml security-scan/tools.sha256
cp "${ROOT}/security-scan/tools.sha256" "${WEB}/before"
version=$(pinned_version security-scan GITLEAKS_VERSION)
# A loop, not mapfile, which the Bash 3.2 macOS ships lacks.
assets=()
while IFS= read -r asset; do assets+=("$asset"); done < <(awk '$2 ~ /^gitleaks_/ {print $2}' "${ROOT}/security-scan/tools.sha256")
offline github "$WEB" gitleaks/gitleaks "v${version}" --checksums "gitleaks_${version}_checksums.txt" "${assets[@]}" >/dev/null
When call update gitleaks
The status should equal 1
The stderr should match pattern "error: the release now gives gitleaks_${version}_* ${version} the SHA-256 *, which its pin for ${version} ${REFUSED}"
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/before"
End

# Read as another release's, a version written with a v its tag adds would let the release's
# replaced archive through as an update.
It "is refused under a comment naming the version with the v its tag adds, before anything is fetched"
copy "$SETUP"
version=$(pinned_version .github/actions/setup-test-environment ACT_VERSION)
sed -E 's/(The SHA-256 values below are of the act )([^ ]+) /\1v\2 /' "${ROOT}/${SETUP}" >"${ROOT}/setup.new"
mv "${ROOT}/setup.new" "${ROOT}/${SETUP}"
cp "${ROOT}/${SETUP}" "${WEB}/before"
offline github "$WEB" nektos/act "v${version}" --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should equal 1
The stderr should equal "error: act: ${SETUP} records v${version}: not a release version, digits and dots without a v"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
Assert test ! -e "${WEB}/requests.log"
End

# Where the tag is the version as written, a v is a spelling of the same release.
It "is refused under a comment naming the version without the v the pin writes"
copy .github/workflows/security-suite.yml
version=$(sed -n -E 's/^[[:space:]]*OPENGREP_VERSION: (.+)$/\1/p' "${ROOT}/.github/workflows/security-suite.yml")
sed -E 's/(the opengrep )v([^ ]+) /\1\2 /' "${ROOT}/.github/workflows/security-suite.yml" >"${ROOT}/suite.new"
mv "${ROOT}/suite.new" "${ROOT}/.github/workflows/security-suite.yml"
cp "${ROOT}/.github/workflows/security-suite.yml" "${WEB}/before"
offline github "$WEB" opengrep/opengrep "$version" opengrep_manylinux_x86 >/dev/null
When call update opengrep
The status should equal 1
The stderr should match pattern "error: the release now gives opengrep_manylinux_x86 ${version} the SHA-256 *, which its pin for ${version} ${REFUSED}"
Assert unchanged "${ROOT}/.github/workflows/security-suite.yml" "${WEB}/before"
End

It "is refused for a zip a block of digests gains under the same version"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
pinned=$(tflint_pinned)
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
tflint_release >/dev/null
first=$(ran update tflint)
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
tflint_release tflint_linux_386.zip >/dev/null
When call update tflint
The status should equal 1
The stderr should match pattern "error: the release now gives tflint_linux_386.zip v9.9.9 the SHA-256 *, which its pin for v9.9.9 ${REFUSED}"
Assert unchanged "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
Assert test "$first" = "$(lines 0 "tflint v9.9.9: 5 digests pinned, ${pinned} removed")"
End

# The block names no archive, so a zip that copies a pinned one would read as that one again.
It "is refused for a zip a block of digests gains under the same version, a copy of one it pins"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
pinned=$(tflint_pinned)
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
tflint_release >/dev/null
first=$(ran update tflint)
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
tflint_release --copy tflint_linux_386.zip tflint_linux_amd64.zip >/dev/null
When call update tflint
The status should equal 1
The stderr should equal "error: the release lists 6 archives for the 5 digests of terraform-lint-fix/action.yml pinned for v9.9.9: an archive added under the same version is not pinned"
Assert unchanged "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
Assert test "$first" = "$(lines 0 "tflint v9.9.9: 5 digests pinned, ${pinned} removed")"
End
End

Describe "an update"
# A checksums file on GitHub, and digests inline in a script.
It "writes each new digest once the download hashes to it, and fetches no archive again"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >"${WEB}/digests"
first=$(ran update act)
cp "${ROOT}/${SETUP}" "${WEB}/before"
rm "${WEB}/requests.log"
When call update act
The status should be success
The output should equal "act 9.9.9: up to date"
Assert test "$first" = "$(lines 0 'act 9.9.9: 2 digests pinned, 2 removed')"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
Assert listed act
Assert act_arms_pinned
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_x86_64.tar.gz)" -eq 0
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_arm64.tar.gz)" -eq 0
End

It "counts the digests it pins and removes"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should be success
The output should equal "act 9.9.9: 2 digests pinned, 2 removed"
Assert listed act
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_x86_64.tar.gz)" -eq 1
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_arm64.tar.gz)" -eq 1
End

It "pins a digest the checksums file gives in capitals in lowercase"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --capitals act_Linux_x86_64.tar.gz \
  act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >"${WEB}/digests"
When call update act
The status should be success
The output should equal "act 9.9.9: 2 digests pinned, 2 removed"
Assert listed act
Assert act_arms_pinned
End

It "downloads the archive of a digest already pinned again with --verify"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
first=$(ran update act)
cp "${ROOT}/${SETUP}" "${WEB}/before"
rm "${WEB}/requests.log"
When call update --verify act
The status should be success
The output should equal "act 9.9.9: up to date"
Assert test "$first" = "$(lines 0 'act 9.9.9: 2 digests pinned, 2 removed')"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
Assert listed act
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_x86_64.tar.gz)" -eq 1
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_arm64.tar.gz)" -eq 1
End

# Only the HTTPS connections are stood in for here: the script's own fetch() follows GitHub's
# redirect to the host that holds the file, and hashes the bytes it reads there, which are not
# UTF-8 text, as an archive's are not.
It "pins the digest of the bytes an archive holds, served through a redirect"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --binary --redirect act_Linux_x86_64.tar.gz \
  act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >"${WEB}/digests"
When call env GH_TOKEN=fixture-token python3 -I "$OFFLINE" run "$WEB" --connections --root "$ROOT" --verify act
The status should be success
The output should equal "$(lines 'GET api.github.com port 443 with a token' 'GET github.com port 443 without a token' \
  'GET github.com port 443 without a token' 'GET release-assets.githubusercontent.com port 443 without a token' \
  'GET github.com port 443 without a token' 'act 9.9.9: 2 digests pinned, 2 removed')"
The stderr should be blank
Assert listed act
Assert act_arms_pinned
Assert test ! -e "${WEB}/requests.log"
End

# Two releases' archives of one name are two files on the host that holds them.
It "pins the digest of the release asked for when another redirects an archive of the same name"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --redirect act_Linux_x86_64.tar.gz \
  act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >"${WEB}/digests"
offline github "$WEB" nektos/act v9.9.8 --checksums checksums.txt --redirect act_Linux_x86_64.tar.gz \
  act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call python3 -I "$OFFLINE" run "$WEB" --connections --root "$ROOT" act
The status should be success
The output should equal "$(lines 'GET api.github.com port 443 without a token' 'GET github.com port 443 without a token' \
  'GET github.com port 443 without a token' 'GET release-assets.githubusercontent.com port 443 without a token' \
  'GET github.com port 443 without a token' 'act 9.9.9: 2 digests pinned, 2 removed')"
The stderr should be blank
Assert act_arms_pinned
Assert listed act
End

# Served again without its redirect, an archive's URL answers with the new archive itself.
It "pins the digests of a release served again without the redirect it had"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --binary --redirect act_Linux_x86_64.tar.gz \
  act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >"${WEB}/digests"
When call python3 -I "$OFFLINE" run "$WEB" --connections --root "$ROOT" act
The status should be success
The output should equal "$(lines 'GET api.github.com port 443 without a token' 'GET github.com port 443 without a token' 'GET github.com port 443 without a token' \
  'GET github.com port 443 without a token' 'act 9.9.9: 2 digests pinned, 2 removed')"
The stderr should be blank
Assert act_arms_pinned
Assert listed act
End

# The block names no archive, so two archives with one digest would be two lines of it.
It "fails on two zips of a new TFLint release that share a digest"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
tflint_release --copy tflint_linux_386.zip tflint_linux_amd64.zip >/dev/null
When call update tflint
The status should equal 1
The stderr should equal "error: terraform-lint-fix/action.yml: two archives of the release v9.9.9 share a digest"
Assert unchanged "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
End

# The release still gives the digest pinned, but the archive it serves has changed since.
It "fails with --verify when an archive no longer hashes to the digest pinned"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
url=https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_arm64.tar.gz
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
first=$(ran update act)
printf 'replaced\n' >"$(offline served "$WEB" "$url")"
cp "${ROOT}/${SETUP}" "${WEB}/before"
When call update --verify act
The status should equal 1
The stderr should match pattern "error: ${url} hashes to $(printf 'replaced\n' | sha256_hex), but the release gives *"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
Assert test "$first" = "$(lines 0 'act 9.9.9: 2 digests pinned, 2 removed')"
End

It "fails with --verify on a digest pinned that GitHub records no SHA-256 for"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
first=$(ran update act)
cp "${ROOT}/${SETUP}" "${WEB}/before"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --no-digest act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update --verify act
The status should equal 1
The stderr should match pattern "error: GitHub records no SHA-256 for act_Linux_*.tar.gz, so nothing confirms the * given"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
Assert test "$first" = "$(lines 0 'act 9.9.9: 2 digests pinned, 2 removed')"
End

# Only a digest that changes needs GitHub's record of the asset to agree, unless verifying.
It "keeps a digest already pinned that GitHub records no SHA-256 for"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
first=$(ran update act)
cp "${ROOT}/${SETUP}" "${WEB}/before"
rm "${WEB}/requests.log"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --no-digest act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should be success
The output should equal "act 9.9.9: up to date"
Assert test "$first" = "$(lines 0 'act 9.9.9: 2 digests pinned, 2 removed')"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_x86_64.tar.gz)" -eq 0
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_arm64.tar.gz)" -eq 0
Assert listed act
End

# Bun's archive names carry no version: each action's tools.sha256 names them with it.
It "renames the lines of a sums file for the version, and downloads each archive five files pin once"
actions="eslint-lint npm-publish npm-semantic-release pr-lint prettier-lint"
for action in $actions; do
  copy "${action}/action.yml" "${action}/tools.sha256"
  set_version BUN_VERSION 9.9.9 "${action}/action.yml"
done
zips=(bun-linux-x64-baseline.zip bun-linux-aarch64.zip bun-darwin-x64-baseline.zip
  bun-darwin-aarch64.zip bun-windows-x64-baseline.zip bun-windows-aarch64.zip)
offline github "$WEB" oven-sh/bun bun-v9.9.9 --checksums SHASUMS256.txt "${zips[@]}" >"${WEB}/digests"
expected=$(sed -E 's/  bun-/  bun-v9.9.9-/' "${WEB}/digests")
# each_downloaded_once: whether the run asked for each of the release's archives once, though
# five files pin it.
each_downloaded_once() {
  local zip
  for zip in "${zips[@]}"; do
    [ "$(downloads "https://github.com/oven-sh/bun/releases/download/bun-v9.9.9/${zip}")" -eq 1 ] || return 1
  done
}
# each_sums_file_pins: whether Bun's lines in every action's sums file are exactly the release's
# digests beside the names of their own archives, none of the version it pinned before left.
each_sums_file_pins() {
  local action
  for action in $actions; do
    pins_rows "${ROOT}/${action}/tools.sha256" bun- "$expected" || return 1
  done
}
When call update bun
The status should be success
The output should equal "bun 9.9.9: 30 digests pinned, 30 removed"
Assert each_sums_file_pins
Assert listed bun
Assert each_downloaded_once
End

# Make ends a value at a # no backslash escapes, so a comment right after the Makefile's version
# or a digest is no part of it, and an update rewrites each digest and keeps its comment.
It "reads the Makefile's version and digests before a comment, and keeps each comment"
copy Makefile
edit_makefile 's/^(GAR_VERSION := )v[0-9.]+$/\1v9.9.9#the release/; s/^(GAR_SHA256_[A-Za-z0-9_]+ := [0-9a-f]+)$/\1#its archive/'
offline github "$WEB" ivuorinen/gh-action-readme v9.9.9 --checksums checksums.txt gh-action-readme_Linux_x86_64.tar.gz \
  gh-action-readme_Linux_arm64.tar.gz gh-action-readme_Darwin_x86_64.tar.gz gh-action-readme_Darwin_arm64.tar.gz >"${WEB}/digests"
expected=$(sed -E 's/^([0-9a-f]+)  gh-action-readme_(.+)\.tar\.gz$/GAR_SHA256_\2 := \1#its archive/' "${WEB}/digests" | sort)
When call update gh-action-readme
The status should be success
The output should equal "gh-action-readme v9.9.9: 4 digests pinned, 4 removed"
Assert test "$(grep -E '^GAR_SHA256_[A-Za-z0-9_]+ := ' "${ROOT}/Makefile" | sort)" = "$expected"
Assert test "$(grep -c -x -F 'GAR_VERSION := v9.9.9#the release' "${ROOT}/Makefile")" -eq 1
Assert listed gh-action-readme
End

# The digests of every zip, in the order of the release's checksums file, and the comment that
# names their version and counts the zips.
It "rewrites a block of digests, and the version and count of zips its comment names"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
pinned=$(tflint_pinned)
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
tflint_release tflint_linux_amd64.tar.gz >"${WEB}/digests"
block=$(awk '$2 ~ /\.zip$/ {print "          " $1}' "${WEB}/digests")
When call update tflint
The status should be success
The output should equal "tflint v9.9.9: 5 digests pinned, ${pinned} removed"
The contents of file "${ROOT}/terraform-lint-fix/action.yml" should include "# Zips in the release: 5
        DEFAULT_TFLINT_SHA256: |
${block}
      with:"
The contents of file "${ROOT}/terraform-lint-fix/action.yml" should include "The SHA-256 of every v9.9.9 release zip"
Assert listed tflint
End

# Pruned, the digest could not come back with its archive, which would then read as one added.
It "keeps the digest of a zip the release drops under the same version, and fails"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
pinned=$(tflint_pinned)
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
tflint_release tflint_linux_386.zip >/dev/null
first=$(ran update tflint)
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
tflint_release >/dev/null
When call update tflint
The status should equal 1
The stderr should equal "error: the release lists no archive for 1 digest of terraform-lint-fix/action.yml pinned for v9.9.9: an archive removed under the same version is not unpinned"
Assert unchanged "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
Assert test "$first" = "$(lines 0 "tflint v9.9.9: 6 digests pinned, ${pinned} removed")"
End

It "keeps the digest of a zip the release drops under the same version, recorded without its v, and fails"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
pinned=$(tflint_pinned)
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
tflint_release tflint_linux_386.zip >/dev/null
first=$(ran update tflint)
sed -E 's/(The SHA-256 of every )v9\.9\.9 /\19.9.9 /' "${ROOT}/terraform-lint-fix/action.yml" >"${ROOT}/action.new"
mv "${ROOT}/action.new" "${ROOT}/terraform-lint-fix/action.yml"
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
tflint_release >/dev/null
When call update tflint
The status should equal 1
The stderr should equal "error: the release lists no archive for 1 digest of terraform-lint-fix/action.yml pinned for v9.9.9: an archive removed under the same version is not unpinned"
Assert unchanged "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
Assert test "$first" = "$(lines 0 "tflint v9.9.9: 6 digests pinned, ${pinned} removed")"
End

# No checksums file: GitHub's record of the asset.
It "takes a digest GitHub records when the release has no checksums file"
copy php-tests/action.yml pr-lint/action.yml
set_version COMPOSER_TOOL_VERSION 9.9.9 php-tests/action.yml pr-lint/action.yml
lts=$(pinned_version pr-lint COMPOSER_LTS_VERSION)
# lts_lines: the LTS's version, the comment naming the version of its digest, and its digest, in
# both files.
lts_lines() {
  grep -h -F -e 'COMPOSER_LTS_VERSION:' -e "composer.phar ${lts}, found" -e 'COMPOSER_LTS_SHA256:' \
    "${ROOT}/php-tests/action.yml" "${ROOT}/pr-lint/action.yml"
}
lts_lines >"${WEB}/lts.before"
lts_kept() { lts_lines | cmp -s - "${WEB}/lts.before"; }
digest=$(offline github "$WEB" composer/composer 9.9.9 composer.phar | cut -d' ' -f1)
When call update composer
The status should be success
The output should equal "composer 9.9.9: 2 digests pinned, 2 removed"
The contents of file "${ROOT}/php-tests/action.yml" should include "COMPOSER_TOOL_SHA256: '${digest}'"
The contents of file "${ROOT}/pr-lint/action.yml" should include "COMPOSER_TOOL_SHA256: '${digest}'"
The contents of file "${ROOT}/pr-lint/action.yml" should include "The SHA-256 of composer.phar 9.9.9, as its GitHub release"
Assert test "$(wc -l <"${WEB}/lts.before")" -eq 6
Assert lts_kept
Assert listed composer
End

# Composer 2.x and its LTS are two tools, which name the same archive when their versions meet.
It "downloads an archive once for two tools that pin it"
copy php-tests/action.yml pr-lint/action.yml
set_version COMPOSER_TOOL_VERSION 9.9.9 php-tests/action.yml pr-lint/action.yml
set_version COMPOSER_LTS_VERSION 9.9.9 php-tests/action.yml pr-lint/action.yml
digest=$(offline github "$WEB" composer/composer 9.9.9 composer.phar | cut -d' ' -f1)
When call update composer composer-lts
The status should be success
The output should equal "$(lines 'composer 9.9.9: 2 digests pinned, 2 removed' 'composer-lts 9.9.9: 2 digests pinned, 2 removed')"
The contents of file "${ROOT}/php-tests/action.yml" should include "COMPOSER_TOOL_SHA256: '${digest}'"
The contents of file "${ROOT}/pr-lint/action.yml" should include "COMPOSER_TOOL_SHA256: '${digest}'"
The contents of file "${ROOT}/php-tests/action.yml" should include "COMPOSER_LTS_SHA256: '${digest}'"
The contents of file "${ROOT}/pr-lint/action.yml" should include "COMPOSER_LTS_SHA256: '${digest}'"
Assert listed composer composer-lts
Assert test "$(downloads https://github.com/composer/composer/releases/download/9.9.9/composer.phar)" -eq 1
End

It "takes a checksums file served from elsewhere"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
set_version DEFAULT_TERRAFORM_VERSION 9.9.9 terraform-lint-fix/action.yml
base=https://releases.hashicorp.com/terraform/9.9.9
offline url "$WEB" "${base}/terraform_9.9.9_SHA256SUMS" "${base}/{asset}" \
  terraform_9.9.9_linux_amd64.zip terraform_9.9.9_linux_arm64.zip terraform_9.9.9_darwin_amd64.zip \
  terraform_9.9.9_darwin_arm64.zip terraform_9.9.9_windows_amd64.zip terraform_9.9.9_windows_arm64.zip >"${WEB}/digests"
When call update terraform
The status should be success
The output should equal "terraform 9.9.9: 5 digests pinned, 5 removed"
Assert pins_rows "${ROOT}/terraform-lint-fix/tools.sha256" terraform_ "$(grep -v windows_arm64 "${WEB}/digests")"
The contents of file "${ROOT}/terraform-lint-fix/tools.sha256" should not include "windows_arm64"
Assert listed terraform
End
End

Describe "a failed update"
before_failure() {
  copy "$SETUP" .github/actions/install-trufflehog/action.yml
  set_version ACT_VERSION 9.9.9 "$SETUP"
  cp "${ROOT}/${SETUP}" "${WEB}/before"
}
BeforeEach 'before_failure'

It "writes nothing when a download does not hash to the release's digest"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --tamper act_Linux_arm64.tar.gz \
  act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should equal 1
The stderr should match pattern "error: https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_arm64.tar.gz hashes to *, but the release gives *"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
End

# The same holds for a digest a block pins, for one GitHub's record of a release with no checksums
# file gives alone, and for a row a sums file pins from a checksums file served from elsewhere.
It "writes nothing when a zip a block pins does not hash to the release's digest"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/tflint.before"
tflint_release --tamper tflint_linux_amd64.zip >/dev/null
When call update tflint
The status should equal 1
The stderr should match pattern "error: https://github.com/terraform-linters/tflint/releases/download/v9.9.9/tflint_linux_amd64.zip hashes to *, but the release gives *"
Assert unchanged "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/tflint.before"
End

It "writes nothing when an archive does not hash to the digest GitHub's record alone gives"
copy php-tests/action.yml pr-lint/action.yml
set_version COMPOSER_TOOL_VERSION 9.9.9 php-tests/action.yml pr-lint/action.yml
cp "${ROOT}/php-tests/action.yml" "${WEB}/php-tests.before"
cp "${ROOT}/pr-lint/action.yml" "${WEB}/pr-lint.before"
offline github "$WEB" composer/composer 9.9.9 --tamper composer.phar composer.phar >/dev/null
When call update composer
The status should equal 1
The stderr should match pattern "error: https://github.com/composer/composer/releases/download/9.9.9/composer.phar hashes to *, but the release gives *"
Assert unchanged "${ROOT}/php-tests/action.yml" "${WEB}/php-tests.before"
Assert unchanged "${ROOT}/pr-lint/action.yml" "${WEB}/pr-lint.before"
End

It "writes nothing when an archive does not hash to the digest a checksums file served from elsewhere gives"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
set_version DEFAULT_TERRAFORM_VERSION 9.9.9 terraform-lint-fix/action.yml
cp "${ROOT}/terraform-lint-fix/tools.sha256" "${WEB}/terraform.before"
base=https://releases.hashicorp.com/terraform/9.9.9
offline url "$WEB" "${base}/terraform_9.9.9_SHA256SUMS" "${base}/{asset}" \
  terraform_9.9.9_linux_amd64.zip terraform_9.9.9_linux_arm64.zip terraform_9.9.9_darwin_amd64.zip \
  terraform_9.9.9_darwin_arm64.zip terraform_9.9.9_windows_amd64.zip terraform_9.9.9_windows_arm64.zip >/dev/null
printf 'tampered\n' >>"$(offline served "$WEB" "${base}/terraform_9.9.9_linux_amd64.zip")"
When call update terraform
The status should equal 1
The stderr should match pattern "error: ${base}/terraform_9.9.9_linux_amd64.zip hashes to *, but the release gives *"
Assert unchanged "${ROOT}/terraform-lint-fix/tools.sha256" "${WEB}/terraform.before"
End

It "writes nothing when GitHub's record of an asset disagrees with the checksums file"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --misrecord act_Linux_x86_64.tar.gz \
  act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should equal 1
The stderr should match pattern "error: nektos/act v9.9.9: checksums.txt gives act_Linux_x86_64.tar.gz *, GitHub records 0000*"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
End

# Reading the last row alone would take GitHub's digest, and pass, whatever the row before it.
# The row before gives its digest in capitals, which is read as the same digest in lowercase.
It "writes nothing when the checksums file gives an asset two digests, one of them in capitals"
digest=$(offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --conflict act_Linux_x86_64.tar.gz \
  act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz | awk '$2 == "act_Linux_x86_64.tar.gz" { print $1 }')
When call update act
The status should equal 1
The stderr should equal "error: nektos/act v9.9.9 checksums.txt gives act_Linux_x86_64.tar.gz two digests: $(printf '%064d' 0 | tr 0 a) and ${digest}"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
End

It "writes nothing when GitHub records no SHA-256 for an asset the checksums file names"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --no-digest act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should equal 1
The stderr should match pattern "error: GitHub records no SHA-256 for act_Linux_*.tar.gz, so nothing confirms the * given"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
Assert test "$(archive_requests)" = 0
End

It "writes nothing when the checksums file leaves out a zip the release lists for a block"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/tflint.before"
tflint_release >"${WEB}/digests"
grep -v linux_amd64 "${WEB}/digests" >"$(offline served "$WEB" https://github.com/terraform-linters/tflint/releases/download/v9.9.9/checksums.txt)"
When call update tflint
The status should equal 1
The stderr should equal "error: the release has no SHA-256 for tflint_linux_amd64.zip"
Assert unchanged "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/tflint.before"
End

# Its digests name no archive, so without this a release that swapped the zip of a platform the
# action runs on for another would pin as many digests, and the action fail on that platform.
It "writes nothing when a release lists no zip for a platform the action runs on"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/tflint.before"
offline github "$WEB" terraform-linters/tflint v9.9.9 --checksums checksums.txt tflint_linux_riscv64.zip \
  tflint_linux_arm64.zip tflint_darwin_amd64.zip tflint_darwin_arm64.zip tflint_windows_amd64.zip >/dev/null
When call update tflint
The status should equal 1
The stderr should equal "error: the release lists no tflint_linux_amd64.zip, which terraform-lint-fix/action.yml fetches"
Assert unchanged "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/tflint.before"
Assert test "$(archive_requests)" = 0
End

It "writes nothing when the release has no checksums file of the name the table gives"
offline github "$WEB" nektos/act v9.9.9 act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should equal 1
The stderr should equal "error: nektos/act v9.9.9 has no checksums.txt"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
End

It "writes nothing when the release record is not in the shape of GitHub's API"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
printf '[]' >"$(offline served "$WEB" https://api.github.com/repos/nektos/act/releases/tags/v9.9.9)"
When call update act
The status should equal 1
The stderr should match pattern "error: https://api.github.com/repos/nektos/act/releases/tags/v9.9.9 is not a GitHub release record: TypeError(*)"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
End

# Listed twice, an asset's digest could come from one row and its URL from the other.
It "writes nothing when the release record lists an asset twice"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --twice act_Linux_x86_64.tar.gz \
  act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should equal 1
The stderr should equal "error: https://api.github.com/repos/nektos/act/releases/tags/v9.9.9 is not a GitHub release record: it lists an asset more than once"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
End

It "writes nothing when the release record gives a download URL that is not a string"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
record=https://api.github.com/repos/nektos/act/releases/tags/v9.9.9
printf '{"assets": [{"name": "checksums.txt", "digest": null, "browser_download_url": 12345}]}' >"$(offline served "$WEB" "$record")"
When call update act
The status should equal 1
The stderr should equal "error: ${record} is not a GitHub release record: an asset's name or URL is not a string"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
End

It "writes nothing when the checksums file is not UTF-8 text"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
printf '\377\n' >"$(offline served "$WEB" https://github.com/nektos/act/releases/download/v9.9.9/checksums.txt)"
When call update act
The status should equal 1
The stderr should match pattern "error: nektos/act v9.9.9 checksums.txt is not UTF-8 text: *"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
End

# Act's archives are checked before TruffleHog's release is asked for, so the update of the one
# tool is ready when the other fails, and still nothing is written.
It "writes nothing for one tool when another tool fails"
cp "${ROOT}/.github/actions/install-trufflehog/action.yml" "${WEB}/trufflehog.before"
release="https://api.github.com/repos/trufflesecurity/trufflehog/releases/tags/v$(pinned_version .github/actions/install-trufflehog TRUFFLEHOG_VERSION)"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act trufflehog
The status should equal 1
The stderr should equal "error: could not fetch ${release}: HTTP 404 Not Found"
Assert unchanged "${ROOT}/${SETUP}" "${WEB}/before"
Assert unchanged "${ROOT}/.github/actions/install-trufflehog/action.yml" "${WEB}/trufflehog.before"
Assert test "$(request_line https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_x86_64.tar.gz)" -lt "$(request_line "$release")"
Assert test "$(request_line https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_arm64.tar.gz)" -lt "$(request_line "$release")"
End
End

It "writes nothing when a release without a checksums file records no digest"
copy .github/workflows/security-suite.yml
cp "${ROOT}/.github/workflows/security-suite.yml" "${WEB}/before"
version=$(sed -n -E 's/^[[:space:]]*OPENGREP_VERSION: (.+)$/\1/p' "${ROOT}/.github/workflows/security-suite.yml")
offline github "$WEB" opengrep/opengrep "$version" --no-digest opengrep_manylinux_x86 >/dev/null
When call update opengrep
The status should equal 1
The stderr should equal "error: the release has no SHA-256 for opengrep_manylinux_x86"
Assert unchanged "${ROOT}/.github/workflows/security-suite.yml" "${WEB}/before"
End

# Opengrep's release has no checksums file; cosign has to accept each asset it signs.
Describe "a release signed with cosign"
SUITE=".github/workflows/security-suite.yml"
SIGNER="https://github.com/opengrep/opengrep/.github/workflows/rolling-release.yml@refs/heads/release-v9.9.9"
REPO="opengrep/opengrep"
ISSUER="https://token.actions.githubusercontent.com"
REFUSED="error: cosign does not accept opengrep_manylinux_x86 as signed by ${SIGNER} in a run of ${REPO}"
# signed_release ARG...: move the pin to Opengrep v9.9.9 and serve that release with each ARG.
signed_release() {
  copy "$SUITE"
  set_version OPENGREP_VERSION v9.9.9 "$SUITE"
  cp "${ROOT}/${SUITE}" "${WEB}/before"
  offline github "$WEB" opengrep/opengrep v9.9.9 "$@" opengrep_manylinux_x86 | cut -d ' ' -f 1 >"${WEB}/digest"
}
cosign_calls() { cat "${WEB}/cosign.log"; }

It "writes a new digest once cosign accepts the asset as signed by the release's workflow"
signed_release --signed "$SIGNER"
When call update opengrep
The status should be success
The output should equal "opengrep v9.9.9: 1 digest pinned, 1 removed"
The contents of file "${ROOT}/${SUITE}" should include "OPENGREP_SHA256: $(cat "${WEB}/digest")"
The contents of file "${ROOT}/${SUITE}" should include "the SHA-256 of the opengrep v9.9.9 binary."
The result of function cosign_calls should equal "${SIGNER} ${REPO} ${ISSUER}"
Assert listed opengrep
End

It "writes nothing when the certificate names another release's workflow"
signed_release --signed "${SIGNER%v9.9.9}v9.9.8"
When call update opengrep
The status should equal 1
The stderr should equal "${REFUSED}: Error: none of the expected identities matched what was in the certificate"
Assert unchanged "${ROOT}/${SUITE}" "${WEB}/before"
End

# A reusable workflow's certificate names the workflow called, whichever repository called it.
It "writes nothing when the workflow named signed in a run of another repository"
signed_release --signed "$SIGNER" --run-of fork/opengrep
When call update opengrep
The status should equal 1
The stderr should equal "${REFUSED}: Error: expected GitHub Workflow Repository not found in certificate"
Assert unchanged "${ROOT}/${SUITE}" "${WEB}/before"
End

It "writes nothing when the signature is of other bytes"
signed_release --signed "$SIGNER" --forged opengrep_manylinux_x86
When call update opengrep
The status should equal 1
The stderr should equal "${REFUSED}: Error: invalid signature when validating ASN.1 encoded signature"
Assert unchanged "${ROOT}/${SUITE}" "${WEB}/before"
End

# The stand-in cosign fails when it is given either token.
It "runs cosign without the GitHub tokens the run was given"
signed_release --signed "$SIGNER"
When call env GH_TOKEN=offline-token GITHUB_TOKEN=offline-token python3 -I "$OFFLINE" run "$WEB" --root "$ROOT" opengrep
The status should be success
The output should equal "opengrep v9.9.9: 1 digest pinned, 1 removed"
The stderr should be blank
The result of function cosign_calls should equal "${SIGNER} ${REPO} ${ISSUER}"
End

It "writes nothing when the release has no signature of the asset"
signed_release
When call update opengrep
The status should equal 1
The stderr should equal "error: the release has no opengrep_manylinux_x86.sig to check opengrep_manylinux_x86 with"
Assert unchanged "${ROOT}/${SUITE}" "${WEB}/before"
The path "${WEB}/cosign.log" should not be exist
End

# The PATH holds nothing, and Python runs by the path of its own executable: a version manager's
# python3 on PATH can be a shell script, which a PATH without a shell would stop before Python.
It "writes nothing when no cosign is on PATH"
signed_release --signed "$SIGNER"
mkdir "${WEB}/empty"
python=$(python3 -I -c 'import sys; print(sys.executable)')
When call env PATH="${WEB}/empty" "$python" -I "$OFFLINE" run "$WEB" --root "$ROOT" opengrep
The status should equal 1
The stderr should equal "error: cosign is required to check the signature of opengrep_manylinux_x86, and none is on PATH"
Assert unchanged "${ROOT}/${SUITE}" "${WEB}/before"
End

# An executable file that is not a program fails to start, as a broken cosign install can. The
# error quotes the path as Python's repr() does, and is compared as text, not as a pattern, so a
# temporary directory whose name holds [ or * is read as itself.
It "writes nothing when cosign cannot start"
signed_release --signed "$SIGNER"
printf '\0\1\2\3' >"${WEB}/bin/cosign"
shown=$(python3 -I -c 'import sys; print(repr(sys.argv[1]))' "${WEB}/bin/cosign")
When call update opengrep
The status should equal 1
The stderr should equal "error: cosign could not check the signature of opengrep_manylinux_x86: [Errno 8] Exec format error: ${shown}"
Assert unchanged "${ROOT}/${SUITE}" "${WEB}/before"
End

It "writes nothing when cosign does not answer in time"
signed_release --signed "$SIGNER"
printf '#!/bin/sh\nexec sleep 5\n' >"${WEB}/bin/cosign"
When call offline run "$WEB" --cosign-timeout 0.5 --root "$ROOT" opengrep
The status should equal 1
The stderr should match pattern "error: cosign could not check the signature of opengrep_manylinux_x86: Command * timed out after 0.5 seconds"
Assert unchanged "${ROOT}/${SUITE}" "${WEB}/before"
End

# A digest the pin holds for the version pinned is trusted, and its asset not downloaded, unless
# --verify is given. cosign's calls and the archive's downloads are counted after each run: one
# of each for the update, none for the run after it, and one more of each for --verify.
It "checks a pinned digest's signature again under --verify alone"
signed_release --signed "$SIGNER"
archive=https://github.com/opengrep/opengrep/releases/download/v9.9.9/opengrep_manylinux_x86
first=$(ran update opengrep)
cp "${ROOT}/${SUITE}" "${WEB}/before"
after_update=$(grep -c '' "${WEB}/cosign.log")
fetched_by_update=$(downloads "$archive")
again=$(ran update opengrep)
after_rerun=$(grep -c '' "${WEB}/cosign.log")
fetched_by_rerun=$(downloads "$archive")
When call update --verify opengrep
The status should be success
The output should equal "opengrep v9.9.9: up to date"
Assert test "$first" = "$(lines 0 'opengrep v9.9.9: 1 digest pinned, 1 removed')"
Assert test "$again" = "$(lines 0 'opengrep v9.9.9: up to date')"
Assert test "$after_update" -eq 1
Assert test "$after_rerun" -eq 1
The lines of contents of file "${WEB}/cosign.log" should equal 2
Assert test "$fetched_by_update" -eq 1
Assert test "$fetched_by_rerun" -eq 1
Assert test "$(downloads "$archive")" -eq 2
Assert unchanged "${ROOT}/${SUITE}" "${WEB}/before"
End

# A new version's record moves only once its archive is checked, though the release gives the
# digest pinned, as one publishing an archive unchanged does. --bytes-of serves v9.9.9's archive
# under v9.9.10, signed as SIGNED_BY says.
Describe "a new version whose archive the pin already holds"
NEW_SIGNER="${SIGNER%v9.9.9}v9.9.10"
NEW_REFUSED="error: cosign does not accept opengrep_manylinux_x86 as signed by ${NEW_SIGNER} in a run of ${REPO}"
# republished SIGNED_BY: pin v9.9.9's archive, then serve it as v9.9.10's, signed by SIGNED_BY.
republished() {
  signed_release --signed "$SIGNER"
  update opengrep >/dev/null
  set_version OPENGREP_VERSION v9.9.10 "$SUITE"
  cp "${ROOT}/${SUITE}" "${WEB}/before"
  offline github "$WEB" opengrep/opengrep v9.9.10 --bytes-of v9.9.9 --signed "$1" opengrep_manylinux_x86 >/dev/null
}

It "downloads it and checks the new release's signature before moving the version"
republished "$NEW_SIGNER"
When call update opengrep
The status should be success
The output should equal "opengrep v9.9.10: 0 digests pinned, 0 removed"
The contents of file "${ROOT}/${SUITE}" should include "OPENGREP_SHA256: $(cat "${WEB}/digest")"
The contents of file "${ROOT}/${SUITE}" should include "the SHA-256 of the opengrep v9.9.10 binary."
Assert listed opengrep
Assert test "$(downloads "https://github.com/opengrep/opengrep/releases/download/v9.9.10/opengrep_manylinux_x86")" -eq 1
The lines of contents of file "${WEB}/cosign.log" should equal 2
Assert test "$(tail -n 1 "${WEB}/cosign.log")" = "${NEW_SIGNER} ${REPO} ${ISSUER}"
End

It "writes nothing when the new release's signature names the release before"
republished "$SIGNER"
When call update opengrep
The status should equal 1
The stderr should equal "${NEW_REFUSED}: Error: none of the expected identities matched what was in the certificate"
Assert unchanged "${ROOT}/${SUITE}" "${WEB}/before"
End
End
End

# Two tools' records of one URL, fetched apart, can disagree when the release changes between them.
It "checks an archive it downloaded once against each release record that gives its digest"
digest=$(printf 'archive\n' | sha256_hex)
When call offline recheck
The status should equal 1
The output should equal "$(lines "https://example.test/archive.tar.gz hashes to ${digest}, but the release gives $(printf '%064d' 0)" 'downloads: 1')"
End

# Trivy's lines are in two files, which the update writes in turn: docker-build's, then
# security-scan's.
Describe "writing the files"
before_writing() {
  copy docker-build/action.yml docker-build/tools.sha256 security-scan/action.yml security-scan/tools.sha256
  set_version TRIVY_VERSION 9.9.9 docker-build/action.yml security-scan/action.yml
  offline github "$WEB" aquasecurity/trivy v9.9.9 --checksums trivy_9.9.9_checksums.txt \
    trivy_9.9.9_Linux-64bit.tar.gz trivy_9.9.9_Linux-ARM64.tar.gz trivy_9.9.9_macOS-64bit.tar.gz \
    trivy_9.9.9_macOS-ARM64.tar.gz trivy_9.9.9_windows-64bit.zip >"${WEB}/trivy.sums"
  # Each file's lines that are not Trivy's, the other tools' pins among them.
  grep -v '  trivy_' "${ROOT}/docker-build/tools.sha256" >"${WEB}/docker-build.others"
  grep -v '  trivy_' "${ROOT}/security-scan/tools.sha256" >"${WEB}/security-scan.others"
}
BeforeEach 'before_writing'
# keep_copies: keep each of the two files as it is before the update.
keep_copies() {
  cp "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
  cp "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
}
# left_beside [ACTION...]: the files the update wrote beside the two, and left, printed, or each
# given find's ACTION, such as -exec, in place of printing.
left_beside() { find "${ROOT}/docker-build" "${ROOT}/security-scan" -name '.tools.sha256.*' "$@"; }
# How many files left_beside finds: one line each, which a newline in a path cannot split.
left_count() { left_beside -exec printf '.\n' \; | wc -l; }
# trivy_rows_as_served FILE ACTION: whether FILE pins each archive to the digest the release
# serves for it, no other: Trivy's lines in it are the served archives' sums, in any order, and
# every other line, Gitleaks' and jactionlint's pins included, is as ACTION's file had it.
trivy_rows_as_served() {
  pins_rows "$1" trivy_ "$(cat "${WEB}/trivy.sums")" &&
    grep -v '  trivy_' "$1" | cmp -s - "${WEB}/${2}.others"
}
# trivy_pinned_as_served [ACTION...]: whether the tools.sha256 of each ACTION, of both by default,
# has its rows as served.
trivy_pinned_as_served() {
  local action
  [ "$#" -gt 0 ] || set -- docker-build security-scan
  for action in "$@"; do
    trivy_rows_as_served "${ROOT}/${action}/tools.sha256" "$action" || return 1
  done
}
# The update, with each file it writes limited to 8 blocks.
update_limited() { (ulimit -f 8 && update "$@"); }

# Each file gets a mode of its own, neither the 644 a new file is given under umask 022.
It "keeps the mode of each file it rewrites"
umask 022
chmod 640 "${ROOT}/docker-build/tools.sha256"
chmod 600 "${ROOT}/security-scan/tools.sha256"
When call update trivy
The status should be success
The output should equal "trivy 9.9.9: 10 digests pinned, 10 removed"
Assert test -n "$(find "${ROOT}/docker-build/tools.sha256" -perm 640)"
Assert test -n "$(find "${ROOT}/security-scan/tools.sha256" -perm 600)"
Assert test -z "$(left_beside)"
Assert listed trivy
Assert trivy_pinned_as_served
End

# Every file written beside its own is gone once the last is replaced, so the run removes
# nothing after the replacements, where an interrupt would leave the files it wrote unnamed.
It "removes nothing after the last replacement"
When call python3 -I "$OFFLINE" run "$WEB" --interrupt-unlink --root "$ROOT" trivy
The status should be success
The output should equal "trivy 9.9.9: 10 digests pinned, 10 removed"
Assert test -z "$(left_beside)"
Assert trivy_pinned_as_served
End

# A file past the size limit fails its write, as a full disk does. security-scan's file is
# grown well past the limit; docker-build's, written first, stays under it.
It "changes no file when one cannot be written"
for line in $(seq 200); do printf '#%0100d\n' "$line"; done >>"${ROOT}/security-scan/tools.sha256"
keep_copies
When call update_limited trivy
The status should equal 1
The stderr should match pattern "error: could not write security-scan/tools.sha256, so no file changed: *"
Assert unchanged "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
Assert test -z "$(left_beside)"
End

# The version file is one the run does not write: its version is the one the new pins are for.
It "changes no file when a file it took the version from changed since the run read it"
keep_copies
When call python3 -I "$OFFLINE" run "$WEB" --change-on-fetch "${ROOT}/docker-build/action.yml" --root "$ROOT" trivy
The status should equal 1
The stderr should equal "error: docker-build/action.yml changed since the run read it, so no file changed: run it again"
Assert unchanged "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
Assert test -z "$(left_beside)"
End

It "changes no file when one changed while it fetched through its own connections"
keep_copies
When call python3 -I "$OFFLINE" run "$WEB" --connections --change-on-fetch "${ROOT}/docker-build/action.yml" --root "$ROOT" trivy
The status should equal 1
The output should include "GET api.github.com port 443"
The stderr should equal "error: docker-build/action.yml changed since the run read it, so no file changed: run it again"
Assert unchanged "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
Assert test -z "$(left_beside)"
End

# An update would give both lines the new version's name for the same platform.
It "writes nothing when a sums file pins one platform twice"
grep -m1 '_Linux-64bit' "${ROOT}/docker-build/tools.sha256" | sed -E 's/trivy_[0-9.]+_/trivy_0.1.0_/' >>"${ROOT}/docker-build/tools.sha256"
keep_copies
When call update trivy
The status should equal 1
The stderr should equal "error: docker-build/tools.sha256: trivy_0.1.0_Linux-64bit.tar.gz repeats the key Linux-64bit.tar.gz of an earlier line"
Assert unchanged "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
End

# Its text reads the same with either line ending; its bytes do not.
It "changes no file when one's line endings changed since the run read it"
keep_copies
awk '{ printf "%s\r\n", $0 }' "${WEB}/security-scan.before" >"${WEB}/security-scan.crlf"
When call python3 -I "$OFFLINE" run "$WEB" --crlf-on-fetch "${ROOT}/security-scan/tools.sha256" --root "$ROOT" trivy
The status should equal 1
The stderr should equal "error: security-scan/tools.sha256 changed since the run read it, so no file changed: run it again"
Assert unchanged "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
Assert cmp -s "${WEB}/security-scan.crlf" "${ROOT}/security-scan/tools.sha256"
Assert test -z "$(left_beside)"
End

It "updates a file whose lines end in CRLF, read as the same text"
awk '{ printf "%s\r\n", $0 }' "${ROOT}/security-scan/tools.sha256" >"${WEB}/security-scan.crlf"
cp "${WEB}/security-scan.crlf" "${ROOT}/security-scan/tools.sha256"
When call update trivy
The status should be success
The output should equal "trivy 9.9.9: 10 digests pinned, 10 removed"
Assert listed trivy
Assert trivy_pinned_as_served
End

# Python on Windows writes a text file's lines in CRLF unless it is opened with a newline
# argument: the files it rewrites keep LF there too, as the repository's do.
It "writes LF line endings where text is written in CRLF by default, as on Windows"
When call python3 -I "$OFFLINE" run "$WEB" --windows-newlines --root "$ROOT" trivy
The status should be success
The output should equal "trivy 9.9.9: 10 digests pinned, 10 removed"
Assert listed trivy
Assert trivy_pinned_as_served
Assert test -z "$(grep -l $'\r' "${ROOT}/docker-build/tools.sha256" "${ROOT}/security-scan/tools.sha256")"
End

It "changes no file when one changed since the run read it"
keep_copies
# The file as the other run leaves it, with the line offline.py adds.
{ cat "${WEB}/security-scan.before" && printf '# changed by another run\n'; } >"${WEB}/security-scan.edited"
When call python3 -I "$OFFLINE" run "$WEB" --change-on-fetch "${ROOT}/security-scan/tools.sha256" --root "$ROOT" trivy
The status should equal 1
The stderr should equal "error: security-scan/tools.sha256 changed since the run read it, so no file changed: run it again"
Assert unchanged "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.edited"
Assert test -z "$(left_beside)"
End

# The update with security-scan's file refused its replacement, and the switches ARGS add.
update_refused() {
  python3 -I "$OFFLINE" run "$WEB" --refuse-replace "${ROOT}/security-scan/tools.sha256" 1 "$@" --root "$ROOT" trivy
}
# The error quotes the path as Python's repr() does: in double quotes when it holds a single one.
refused="error: could not write security-scan/tools.sha256 after writing docker-build/tools.sha256: * Operation not permitted: */security-scan/tools.sha256?"
# The file replaced before the one that failed holds every new line of its own: none is cut short.
It "names the file it wrote before one it could not replace"
keep_copies
When call update_refused
The status should equal 1
The stderr should match pattern "$refused"
Assert trivy_pinned_as_served docker-build
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
Assert test -z "$(left_beside)"
End

It "finishes the update when run again after one it could not finish"
first=$(ran update_refused)
When call update trivy
The status should be success
The output should equal "trivy 9.9.9: 5 digests pinned, 5 removed"
Assert listed trivy
Assert trivy_pinned_as_served
The value "$first" should match pattern "$(lines 1 "$refused")"
End

It "leaves each file whole when interrupted between two, and names the file written before"
keep_copies
When call python3 -I "$OFFLINE" run "$WEB" --interrupt-replace "${ROOT}/security-scan/tools.sha256" --root "$ROOT" trivy
The status should equal 130
The line 1 of stderr should equal "interrupted after writing docker-build/tools.sha256"
The stderr should include "KeyboardInterrupt"
Assert trivy_pinned_as_served docker-build
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
Assert test -z "$(left_beside)"
End

# The rename has finished when the interrupt comes, before the script has noted it.
It "names a file whose replacement finished as the interrupt came"
When call python3 -I "$OFFLINE" run "$WEB" --interrupt-after-replace "${ROOT}/security-scan/tools.sha256" --root "$ROOT" trivy
The status should equal 130
The line 1 of stderr should equal "interrupted after writing docker-build/tools.sha256, security-scan/tools.sha256"
Assert listed trivy
Assert trivy_pinned_as_served
Assert test -z "$(left_beside)"
End

# The file beside is written when the interrupt comes, before the script has kept its name.
It "removes a file it wrote beside its own when interrupted the moment it is written"
keep_copies
When call python3 -I "$OFFLINE" run "$WEB" --interrupt-staged "${ROOT}/docker-build/tools.sha256" --root "$ROOT" trivy
The status should equal 130
The stderr should include "KeyboardInterrupt"
The stderr should not include "interrupted after writing"
Assert unchanged "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
Assert test -z "$(left_beside)"
End

# A file that cannot be removed stays beside its own, where git shows it, whole: the text the
# run would have written there. docker-build's file holds what the run wrote, and
# security-scan's what it held.
It "reports the replacement that failed when it cannot remove the file it wrote beside"
keep_copies
When call update_refused --refuse-unlink
The status should equal 1
The stderr should match pattern "$refused"
Assert trivy_pinned_as_served docker-build
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
Assert test "$(left_count)" -eq 1
Assert trivy_rows_as_served "$(find "${ROOT}/security-scan" -name '.tools.sha256.*')" security-scan
End

# The run writes the new text of security-scan's file beside it under a name another file
# already has: that file is not the run's, and stays as it was.
It "changes no file and leaves another's file where it would write one beside its own"
keep_copies
# The other file as offline.py puts it there.
printf "not this run's\n" >"${WEB}/occupant"
When call python3 -I "$OFFLINE" run "$WEB" --occupied "${ROOT}/security-scan/tools.sha256" --root "$ROOT" trivy
The status should equal 1
The stderr should match pattern "error: could not write security-scan/tools.sha256, so no file changed: * File exists: *"
Assert unchanged "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
Assert test "$(left_count)" -eq 1
Assert unchanged "$(left_beside)" "${WEB}/occupant"
End

# The directory whose replacement failed can no longer be searched: the files written are those
# the run noted, which needs no look at it.
It "names the file it wrote before one it could not replace, in a directory it cannot search"
keep_copies
When call update_refused --unsearchable "${ROOT}/security-scan/tools.sha256"
The status should equal 1
The stderr should match pattern "$refused"
Assert trivy_pinned_as_served docker-build
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
Assert test -z "$(left_beside)"
End

It "says so when it cannot check whether the file renamed as the interrupt came was written"
When call python3 -I "$OFFLINE" run "$WEB" --interrupt-after-replace "${ROOT}/security-scan/tools.sha256" \
  --unsearchable "${ROOT}/security-scan/tools.sha256" --root "$ROOT" trivy
The status should equal 130
The line 1 of stderr should start with "interrupted after writing docker-build/tools.sha256; whether security-scan/tools.sha256 was written could not be checked: [Errno 13] Permission denied: "
The stderr should include "KeyboardInterrupt"
Assert listed trivy
Assert trivy_pinned_as_served
Assert test -z "$(left_beside)"
End
End

# A version is a release, digits and dots, after a v only where the release's tag is the version
# as written: Trivy's tag, v{version}, adds its own. A prerelease or build-metadata version is
# refused before anything is fetched: the names of its archives could not be read back, as
# Bun's hyphen would join a prerelease to the platform after it.
Describe "a version that is not a release"
Parameters
1.0.0-rc.1
v2025.04.05-rc.1
1.0.0+build
2025.4.5+sha.abc1234
v9.9.9
End

It "is refused: $1"
copy docker-build/action.yml docker-build/tools.sha256 security-scan/action.yml security-scan/tools.sha256
set_version TRIVY_VERSION "$1" docker-build/action.yml security-scan/action.yml
cp "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
cp "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
When call update trivy
The status should equal 1
The stderr should equal "error: trivy $1: not a release version, digits and dots without a v"
Assert unchanged "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
Assert unchanged "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
Assert test ! -e "${WEB}/requests.log"
End
End

# TFLint's tag is the version as written, v and all.
It "refuses a version that is not a release where the tag is the version as written"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
set_version DEFAULT_TFLINT_VERSION v9.9.9-rc.1 terraform-lint-fix/action.yml
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/tflint.before"
When call update tflint
The status should equal 1
The stderr should equal "error: tflint v9.9.9-rc.1: not a release version, digits and dots after an optional v"
Assert unchanged "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/tflint.before"
Assert test ! -e "${WEB}/requests.log"
End

# The version in a sums file's line is digits and dots too. A line of the tool's whose name
# carries a prerelease or build-metadata version fails, even beside lines that are read, since
# no update would move its digest.
Describe "a sums file's line naming a version that is not a release"
Parameters
1.0.0-rc.1
1.0.0+build
End

It "fails: $1"
copy docker-build/action.yml docker-build/tools.sha256 security-scan/action.yml security-scan/tools.sha256
sed -E "s/  trivy_[^_]+_Linux-64bit/  trivy_$1_Linux-64bit/" "${ROOT}/docker-build/tools.sha256" >"${ROOT}/sums.new"
mv "${ROOT}/sums.new" "${ROOT}/docker-build/tools.sha256"
When call list_pins --root "$ROOT" trivy
The status should equal 1
The stderr should equal "error: docker-build/tools.sha256: trivy_$1_Linux-64bit.tar.gz does not name a release version and a key"
End
End

# A key names the platform, starting with its operating system, so Bun's hyphen does not join a
# prerelease to the key after it.
It "fails for a line of Bun's naming a prerelease"
for action in eslint-lint npm-publish npm-semantic-release pr-lint prettier-lint; do
  copy "${action}/action.yml" "${action}/tools.sha256"
done
pinned=$(pinned_version pr-lint BUN_VERSION)
sed -E "s/  bun-v${pinned}-linux-x64-baseline/  bun-v${pinned}-rc.1-linux-x64-baseline/" "${ROOT}/pr-lint/tools.sha256" >"${ROOT}/sums.new"
mv "${ROOT}/sums.new" "${ROOT}/pr-lint/tools.sha256"
When call list_pins --root "$ROOT" bun
The status should equal 1
The stderr should equal "error: pr-lint/tools.sha256: bun-v${pinned}-rc.1-linux-x64-baseline.zip does not name a release version and a key"
End

# A line of the tool's whose digest the script could not rewrite fails rather than being skipped.
Describe "a sums file's line whose digest is not a lowercase SHA-256"
Parameters
uppercase
short
End

It "fails: $1"
copy docker-build/action.yml docker-build/tools.sha256 security-scan/action.yml security-scan/tools.sha256
case $1 in
uppercase) digest=$(printf '%064d' 0 | tr 0 A) ;;
*) digest=$(printf '%063d' 0) ;;
esac
sed -E "s/^[0-9a-f]{64}(  trivy_[^_]+_Linux-64bit)/${digest}\\1/" "${ROOT}/docker-build/tools.sha256" >"${ROOT}/sums.new"
mv "${ROOT}/sums.new" "${ROOT}/docker-build/tools.sha256"
When call list_pins --root "$ROOT" trivy
The status should equal 1
The stderr should match pattern "error: docker-build/tools.sha256: ${digest} for trivy_*_Linux-64bit.tar.gz is not a lowercase SHA-256"
End
End

Describe "requests"
# Each example compares every header sent, so a failed or empty run, which prints none, fails it.
# One given a token checks that nothing goes to stderr either, which the runner would not fail on,
# so the token can show nowhere else.
It "sends the token to api.github.com"
export GH_TOKEN=fixture-token
When call offline headers https://api.github.com/repos/nektos/act/releases/tags/v1.0.0
The status should be success
The output should equal "$(printf '%s\n' 'User-Agent: update-tool-digests' 'Accept: application/vnd.github+json' 'Authorization: Bearer fixture-token')"
The stderr should be blank
End

It "sends the token to no other host"
export GH_TOKEN=fixture-token
When call offline headers https://github.com/nektos/act/releases/download/v1.0.0/checksums.txt
The status should be success
The output should equal "User-Agent: update-tool-digests"
The stderr should be blank
End

# http.client's error for a header it cannot send would quote the header, token and all.
Describe "a token holding a newline"
Parameters
GH_TOKEN
GITHUB_TOKEN
End

It "fails in $1, naming the variable and not its value"
token=$'fixture-token\nnext-line'
When call env -u GH_TOKEN -u GITHUB_TOKEN "$1=$token" python3 -I "$OFFLINE" fetch https://api.github.com/repos/nektos/act/releases/tags/v1.0.0
The status should equal 1
The output should equal "$1 is not a token: it holds white space or a character not printable ASCII"
The stderr should be blank
End
End

It "fetches nothing over plain HTTP"
When call offline fetch http://github.com/nektos/act/releases/download/v1.0.0/checksums.txt
The status should equal 1
The output should equal "refusing to fetch anything but an HTTPS URL: http://github.com/nektos/act/releases/download/v1.0.0/checksums.txt"
End

# fetch() follows each redirect itself: these run its own code, with only the connection
# stood in for.
API_URL=https://api.github.com/repos/nektos/act/releases/tags/v1.0.0
It "follows a redirect to another host without the token"
export GH_TOKEN=fixture-token
printf '{"%s": [302, "https://objects.example/act?signed=1", ""], "https://objects.example/act?signed=1": [200, null, "the release"]}' \
  "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should be success
The output should equal "$(lines 'GET api.github.com port 443 with a token' 'GET objects.example port 443 without a token' 'the release')"
The stderr should be blank
End

# Given no port, http.client would read the end of an IPv6 address as one.
It "connects to an IPv6 address on HTTPS's port"
printf '{"%s": [302, "https://[::1]/act", ""], "https://[::1]/act": [200, null, "the release"]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should be success
The output should equal "$(lines 'GET api.github.com port 443 without a token' 'GET ::1 port 443 without a token' 'the release')"
The stderr should be blank
End

# The body of a redirect or an error is never read, so one cut short does not fail the fetch.
It "follows a redirect without reading its body"
printf '{"%s": [302, "https://objects.example/act", null], "https://objects.example/act": [200, null, "the release"]}' \
  "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should be success
The output should equal "$(lines 'GET api.github.com port 443 without a token' 'GET objects.example port 443 without a token' 'the release')"
The stderr should be blank
End

It "reports an error's status without reading its body"
printf '{"%s": [404, null, null]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The output should equal "$(lines 'GET api.github.com port 443 without a token' "could not fetch ${API_URL}: HTTP 404 Stand-in")"
The stderr should be blank
End

# A 200's body is read, so one cut short fails the fetch, as an error and not a traceback.
It "reports a body cut short as a fetch error"
printf '{"%s": [200, null, null]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The output should equal "$(lines 'GET api.github.com port 443 without a token' "could not fetch ${API_URL}: IncompleteRead(0 bytes read, 4 more expected)")"
The stderr should be blank
End

It "requests / for a URL whose path is empty"
printf '{"%s": [302, "https://objects.example?signed=1", ""], "https://objects.example/?signed=1": [200, null, "the release"]}' \
  "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should be success
The output should equal "$(lines 'GET api.github.com port 443 without a token' 'GET objects.example port 443 without a token' 'the release')"
The stderr should be blank
End

# JSON's é is the é of the path, which the request line, in ASCII, cannot carry.
It "reports a request it cannot encode as a fetch error"
printf '{"%s": [302, "%s", ""]}' "$API_URL" 'https://objects.example/café' >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The lines of output should equal 2
The line 1 of output should equal "GET api.github.com port 443 without a token"
The line 2 of output should start with "could not fetch https://objects.example/caf"
The line 2 of output should include "'ascii' codec can't encode character"
The stderr should be blank
End

It "refuses a redirect to a host http.client cannot connect to"
printf '{"%s": [302, "https://objects .example/asset", ""]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The lines of output should equal 2
The line 1 of output should equal "GET api.github.com port 443 without a token"
The line 2 of output should start with "refusing to fetch https://objects .example/asset: "
The stderr should be blank
End

It "refuses a redirect to a URL it cannot read"
printf '{"%s": [302, "https://[", ""]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The output should equal "$(lines 'GET api.github.com port 443 without a token' "refusing to fetch 'https://[', the redirect from ${API_URL}: Invalid IPv6 URL")"
The stderr should be blank
End

It "refuses a redirect to plain HTTP"
printf '{"%s": [302, "http://objects.example/act", ""]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The output should equal "$(lines 'GET api.github.com port 443 without a token' 'refusing to fetch anything but an HTTPS URL: http://objects.example/act')"
The stderr should be blank
End

It "refuses a redirect to a port that is not a number"
printf '{"%s": [302, "https://objects.example:x/act", ""]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The lines of output should equal 2
The line 1 of output should equal "GET api.github.com port 443 without a token"
The line 2 of output should start with "refusing to fetch https://objects.example:x/act: "
The stderr should be blank
End

It "stops after five redirects"
printf '{"%s": [302, "%s", ""]}' "$API_URL" "$API_URL" >"${WEB}/routes.json"
get='GET api.github.com port 443 without a token'
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The output should equal "$(lines "$get" "$get" "$get" "$get" "$get" "$get" "more than 5 redirects from ${API_URL}")"
The stderr should be blank
End

# A route answers a request for the host, port and path its URL names, however the URL writes them;
# a port of 0 is a port the URL names, not HTTPS's.
Describe "answers a route at the URL it was given"
Parameters
"https://objects.example:443/act" 443
"https://OBJECTS.example/act" 443
"https://objects.example:0/act" 0
End
It "$1"
printf '{"%s": [200, null, "the release"]}' "$1" >"${WEB}/routes.json"
When call offline fetch "$1" "${WEB}/routes.json"
The status should be success
The output should equal "$(lines "GET objects.example port $2 without a token" 'the release')"
The stderr should be blank
End
End

Describe "sends no token to a URL that only starts like api.github.com's"
Parameters
"https://api.github.com@objects.example/repos/nektos/act"
"https://api.github.com.objects.example/repos/nektos/act"
"https://api.github.com:8443/repos/nektos/act"
End
It "$1"
export GH_TOKEN=fixture-token
When call offline headers "$1"
The status should be success
The output should equal "User-Agent: update-tool-digests"
The stderr should be blank
End
End
End
End
