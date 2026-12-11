#!/usr/bin/env shellspec
# _tools/update-tool-digests.py: the pins it finds in this repository, and how it rewrites them
# for a new version. offline.py serves each release from a directory, so no example reaches the
# network; each one runs the script on copies of the repository's own pinned files.

Describe "update-tool-digests.py"
TOOL="${PROJECT_ROOT}/_tools/update-tool-digests.py"
OFFLINE="${PROJECT_ROOT}/_tests/unit/update-tool-digests/offline.py"
SETUP=".github/actions/setup-test-environment/action.yml"

setup() {
  ROOT=$(mktemp -d)
  WEB=$(mktemp -d)
}
cleanup() { rm -rf "$ROOT" "$WEB"; }
BeforeEach 'setup'
AfterEach 'cleanup'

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

offline() { python3 -I "$OFFLINE" "$@"; }
update() { python3 -I "$OFFLINE" run "$WEB" --root "$ROOT" "$@"; }
# downloads URL: how many times the last runs fetched URL.
downloads() { grep -cxF -- "$1" "${WEB}/requests.log" || true; }
# tflint_release ARG...: serve TFLint v9.9.9 with each ARG, a zip or a switch of offline github,
# then the zip of each platform terraform-lint-fix/tools.sha256 pins Terraform for, which a
# release has to list.
tflint_release() {
  offline github "$WEB" terraform-linters/tflint v9.9.9 --checksums checksums.txt "$@" tflint_linux_amd64.zip \
    tflint_linux_arm64.zip tflint_darwin_amd64.zip tflint_darwin_arm64.zip tflint_windows_amd64.zip
}

Describe "--list"
It "finds every version and pin in this repository without the network"
When call python3 -I "$TOOL" --list
The status should be success
The output should match pattern "trivy *: * digests in docker-build/tools.sha256, security-scan/tools.sha256*"
The output should match pattern "*trufflehog *: 1 digest in .github/actions/install-trufflehog/action.yml*"
The output should not include ": 0 digests"
End

It "fails when two copies of a version disagree"
copy php-tests/action.yml pr-lint/action.yml
version=$(pinned_version pr-lint COMPOSER_TOOL_VERSION)
set_version COMPOSER_TOOL_VERSION 9.9.9 php-tests/action.yml
When call python3 -I "$TOOL" --list --root "$ROOT" composer
The status should equal 1
The stderr should equal "error: composer: the versions disagree: php-tests/action.yml 9.9.9, pr-lint/action.yml ${version}"
End

It "fails when a pin is no longer where the table finds it"
copy "$SETUP"
sed -E '/ACT_ARCH="arm64"/d' "${ROOT}/${SETUP}" >"${ROOT}/setup.new"
mv "${ROOT}/setup.new" "${ROOT}/${SETUP}"
When call python3 -I "$TOOL" --list --root "$ROOT" act
The status should equal 1
The stderr should include "error: ${SETUP}: expected one match of"
The stderr should include "found 0"
End

It "names the tools it knows when asked for another"
When call python3 -I "$TOOL" --list nosuchtool
The status should equal 1
The stderr should include "error: unknown tool nosuchtool; the tools are trivy, gitleaks"
End

# Without the version its digests are of, a replaced archive would read as an update.
It "fails when the comment naming the version of a file's digests is gone"
copy "$SETUP"
sed -E '/The SHA-256 values below are of the act /d' "${ROOT}/${SETUP}" >"${ROOT}/setup.new"
mv "${ROOT}/setup.new" "${ROOT}/${SETUP}"
When call python3 -I "$TOOL" --list --root "$ROOT" act
The status should equal 1
The stderr should include "error: ${SETUP}: expected one match of 'The SHA-256 values below are of the act"
End

It "fails when the table names no version for a file's digests"
When call offline unnamed shfmt
The status should equal 1
The stderr should equal "error: shfmt: ${SETUP} names no version its digests are of"
End

# Digests moved by hand under a comment left naming the old version would read as that
# version's to the next update, which would then take a replaced archive for an update.
It "fails when a comment names a version other than the one pinned"
copy "$SETUP"
version=$(pinned_version .github/actions/setup-test-environment ACT_VERSION)
sed -E 's/(The SHA-256 values below are of the act )[^ ]+ /\10.0.1 /' "${ROOT}/${SETUP}" >"${ROOT}/setup.new"
mv "${ROOT}/setup.new" "${ROOT}/${SETUP}"
When call python3 -I "$TOOL" --list --root "$ROOT" act
The status should equal 1
The stderr should equal "error: act ${version}: pins record another version: ${SETUP} 0.0.1"
End

It "fails when a sums file's lines name another version, as a bump leaves them until the update"
copy docker-build/action.yml docker-build/tools.sha256 security-scan/action.yml security-scan/tools.sha256
version=$(pinned_version docker-build TRIVY_VERSION)
set_version TRIVY_VERSION 9.9.9 docker-build/action.yml security-scan/action.yml
When call python3 -I "$TOOL" --list --root "$ROOT" trivy
The status should equal 1
The stderr should equal "error: trivy 9.9.9: pins record another version: docker-build/tools.sha256 ${version}, security-scan/tools.sha256 ${version}"
End

# The block is the YAML block scalar, every line indented deeper than its key and the blank lines
# between them, so a line that is not a digest fails rather than ending the block, and leaving
# the lines after it unchecked, and unwritten by an update.
It "fails on a line of a block of digests that is not a digest"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
awk '/DEFAULT_TFLINT_SHA256: \|/ { at = NR } at && NR == at + 2 { sub(/[0-9a-f]+/, "not-a-digest") } { print }' \
  "${ROOT}/terraform-lint-fix/action.yml" >"${ROOT}/action.new"
mv "${ROOT}/action.new" "${ROOT}/terraform-lint-fix/action.yml"
When call python3 -I "$TOOL" --list --root "$ROOT" tflint
The status should equal 1
The stderr should equal "error: terraform-lint-fix/action.yml: not-a-digest in a block of digests is not a lowercase SHA-256"
End

It "fails on a blank line between the digests of a block"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
awk '/DEFAULT_TFLINT_SHA256: \|/ { at = NR } { print } at && NR == at + 1 { print "" }' \
  "${ROOT}/terraform-lint-fix/action.yml" >"${ROOT}/action.new"
mv "${ROOT}/action.new" "${ROOT}/terraform-lint-fix/action.yml"
When call python3 -I "$TOOL" --list --root "$ROOT" tflint
The status should equal 1
The stderr should equal "error: terraform-lint-fix/action.yml: a blank line in a block of digests is not a lowercase SHA-256"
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
The contents of file "${ROOT}/${SETUP}" should equal "$(cat "${WEB}/before")"
Assert test "$(downloads "https://github.com/nektos/act/releases/download/v${version}/act_Linux_x86_64.tar.gz")" -eq 0
End

It "is refused for the lines of a sums file"
copy security-scan/action.yml security-scan/tools.sha256
cp "${ROOT}/security-scan/tools.sha256" "${WEB}/before"
version=$(pinned_version security-scan GITLEAKS_VERSION)
mapfile -t assets < <(awk '$2 ~ /^gitleaks_/ {print $2}' "${ROOT}/security-scan/tools.sha256")
offline github "$WEB" gitleaks/gitleaks "v${version}" --checksums "gitleaks_${version}_checksums.txt" "${assets[@]}" >/dev/null
When call update gitleaks
The status should equal 1
The stderr should match pattern "error: the release now gives gitleaks_${version}_* ${version} the SHA-256 *, which its pin for ${version} ${REFUSED}"
The contents of file "${ROOT}/security-scan/tools.sha256" should equal "$(cat "${WEB}/before")"
End

It "is refused for a zip a block of digests gains under the same version"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
tflint_release >/dev/null
update tflint >/dev/null
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
tflint_release tflint_linux_386.zip >/dev/null
When call update tflint
The status should equal 1
The stderr should match pattern "error: the release now gives tflint_linux_386.zip v9.9.9 the SHA-256 *, which its pin for v9.9.9 ${REFUSED}"
The contents of file "${ROOT}/terraform-lint-fix/action.yml" should equal "$(cat "${WEB}/before")"
End

# The block names no archive, so a zip that copies a pinned one would read as that one again.
It "is refused for a zip a block of digests gains under the same version, a copy of one it pins"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
tflint_release >/dev/null
update tflint >/dev/null
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
tflint_release --copy tflint_linux_386.zip tflint_linux_amd64.zip >/dev/null
When call update tflint
The status should equal 1
The stderr should equal "error: the release lists 6 archives for the 5 digests of terraform-lint-fix/action.yml pinned for v9.9.9: an archive added under the same version is not pinned"
The contents of file "${ROOT}/terraform-lint-fix/action.yml" should equal "$(cat "${WEB}/before")"
End
End

Describe "an update"
# A checksums file on GitHub, and digests inline in a script.
It "writes each new digest once the download hashes to it, and fetches no archive again"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >"${WEB}/digests"
x86=$(awk '$2 == "act_Linux_x86_64.tar.gz" {print $1}' "${WEB}/digests")
arm=$(awk '$2 == "act_Linux_arm64.tar.gz" {print $1}' "${WEB}/digests")
update act >/dev/null
rm "${WEB}/requests.log"
When call update act
The status should be success
The output should equal "act 9.9.9: up to date"
The contents of file "${ROOT}/${SETUP}" should include "ACT_ARCH=\"x86_64\"; EXPECTED_CHECKSUM=\"${x86}\""
The contents of file "${ROOT}/${SETUP}" should include "ACT_ARCH=\"arm64\"; EXPECTED_CHECKSUM=\"${arm}\""
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_arm64.tar.gz)" -eq 0
End

It "counts the digests it pins and removes"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should be success
The output should equal "act 9.9.9: 2 digests pinned, 2 removed"
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_x86_64.tar.gz)" -eq 1
End

It "downloads the archive of a digest already pinned again with --verify"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
update act >/dev/null
rm "${WEB}/requests.log"
When call update --verify act
The status should be success
The output should equal "act 9.9.9: up to date"
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_arm64.tar.gz)" -eq 1
End

# The release still gives the digest pinned, but the archive it serves has changed since.
It "fails with --verify when an archive no longer hashes to the digest pinned"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
url=https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_arm64.tar.gz
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
update act >/dev/null
printf 'replaced\n' >"$(offline served "$WEB" "$url")"
cp "${ROOT}/${SETUP}" "${WEB}/before"
When call update --verify act
The status should equal 1
The stderr should match pattern "error: ${url} hashes to $(printf 'replaced\n' | sha256sum | cut -d' ' -f1), but the release gives *"
The contents of file "${ROOT}/${SETUP}" should equal "$(cat "${WEB}/before")"
End

It "fails with --verify on a digest pinned that GitHub records no SHA-256 for"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
update act >/dev/null
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --no-digest act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update --verify act
The status should equal 1
The stderr should match pattern "error: GitHub records no SHA-256 for act_Linux_*.tar.gz, so nothing confirms the * given"
End

# Only a digest that changes needs GitHub's record of the asset to agree, unless verifying.
It "keeps a digest already pinned that GitHub records no SHA-256 for"
copy "$SETUP"
set_version ACT_VERSION 9.9.9 "$SETUP"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
update act >/dev/null
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --no-digest act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should be success
The output should equal "act 9.9.9: up to date"
End

# Bun's archive names carry no version: each action's tools.sha256 names them with it.
It "renames the lines of a sums file for the version, and downloads an archive five files pin once"
actions="eslint-lint npm-publish npm-semantic-release pr-lint prettier-lint"
pinned=$(pinned_version pr-lint BUN_VERSION)
for action in $actions; do
  copy "${action}/action.yml" "${action}/tools.sha256"
  set_version BUN_VERSION 9.9.9 "${action}/action.yml"
done
offline github "$WEB" oven-sh/bun bun-v9.9.9 --checksums SHASUMS256.txt \
  bun-linux-x64-baseline.zip bun-linux-aarch64.zip bun-darwin-x64-baseline.zip \
  bun-darwin-aarch64.zip bun-windows-x64-baseline.zip bun-windows-aarch64.zip >"${WEB}/digests"
expected=$(sed -E 's/  bun-/  bun-v9.9.9-/' "${WEB}/digests")
When call update bun
The status should be success
The output should equal "bun 9.9.9: 30 digests pinned, 30 removed"
The contents of file "${ROOT}/pr-lint/tools.sha256" should include "$expected"
The contents of file "${ROOT}/eslint-lint/tools.sha256" should include "$expected"
The contents of file "${ROOT}/pr-lint/tools.sha256" should not include "bun-v${pinned}-"
Assert test "$(downloads https://github.com/oven-sh/bun/releases/download/bun-v9.9.9/bun-linux-aarch64.zip)" -eq 1
End

# The digests of every zip, in the order of the release's checksums file, and the comment that
# names their version.
It "rewrites a block of digests and the version its comment names"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
pinned=$(python3 -I "$TOOL" --list --root "$ROOT" tflint | sed -E 's/^.*: ([0-9]+) digests? in .*$/\1/')
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
tflint_release tflint_linux_amd64.tar.gz >"${WEB}/digests"
block=$(awk '$2 ~ /\.zip$/ {print "          " $1}' "${WEB}/digests")
When call update tflint
The status should be success
The output should equal "tflint v9.9.9: 5 digests pinned, ${pinned} removed"
The contents of file "${ROOT}/terraform-lint-fix/action.yml" should include "DEFAULT_TFLINT_SHA256: |
${block}
      with:"
The contents of file "${ROOT}/terraform-lint-fix/action.yml" should include "The SHA-256 of every v9.9.9 release zip"
End

# Pruned, the digest could not come back with its archive, which would then read as one added.
It "keeps the digest of a zip the release drops under the same version, and fails"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
set_version DEFAULT_TFLINT_VERSION v9.9.9 terraform-lint-fix/action.yml
tflint_release tflint_linux_386.zip >/dev/null
update tflint >/dev/null
cp "${ROOT}/terraform-lint-fix/action.yml" "${WEB}/before"
tflint_release >/dev/null
When call update tflint
The status should equal 1
The stderr should equal "error: the release lists no archive for 1 digest of terraform-lint-fix/action.yml pinned for v9.9.9: an archive removed under the same version is not unpinned"
The contents of file "${ROOT}/terraform-lint-fix/action.yml" should equal "$(cat "${WEB}/before")"
End

# No checksums file: GitHub's record of the asset.
It "takes a digest GitHub records when the release has no checksums file"
copy php-tests/action.yml pr-lint/action.yml
set_version COMPOSER_TOOL_VERSION 9.9.9 php-tests/action.yml pr-lint/action.yml
lts=$(grep -E 'COMPOSER_LTS_SHA256:' "${ROOT}/pr-lint/action.yml")
digest=$(offline github "$WEB" composer/composer 9.9.9 composer.phar | cut -d' ' -f1)
When call update composer
The status should be success
The output should equal "composer 9.9.9: 2 digests pinned, 2 removed"
The contents of file "${ROOT}/php-tests/action.yml" should include "COMPOSER_TOOL_SHA256: '${digest}'"
The contents of file "${ROOT}/pr-lint/action.yml" should include "The SHA-256 of composer.phar 9.9.9, as its GitHub release"
The contents of file "${ROOT}/pr-lint/action.yml" should include "$lts"
End

# Composer 2.x and its LTS are two tools, which name the same archive when their versions meet.
It "downloads an archive once for two tools that pin it"
copy php-tests/action.yml pr-lint/action.yml
set_version COMPOSER_TOOL_VERSION 9.9.9 php-tests/action.yml pr-lint/action.yml
set_version COMPOSER_LTS_VERSION 9.9.9 php-tests/action.yml pr-lint/action.yml
digest=$(offline github "$WEB" composer/composer 9.9.9 composer.phar | cut -d' ' -f1)
When call update composer composer-lts
The status should be success
The line 1 of output should equal "composer 9.9.9: 2 digests pinned, 2 removed"
The line 2 of output should equal "composer-lts 9.9.9: 2 digests pinned, 2 removed"
The contents of file "${ROOT}/pr-lint/action.yml" should include "COMPOSER_LTS_SHA256: '${digest}'"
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
The contents of file "${ROOT}/terraform-lint-fix/tools.sha256" should include "$(grep -v windows_arm64 "${WEB}/digests")"
The contents of file "${ROOT}/terraform-lint-fix/tools.sha256" should not include "windows_arm64"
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
The contents of file "${ROOT}/${SETUP}" should equal "$(cat "${WEB}/before")"
End

It "writes nothing when GitHub's record of an asset disagrees with the checksums file"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --misrecord act_Linux_x86_64.tar.gz \
  act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should equal 1
The stderr should match pattern "error: nektos/act v9.9.9: checksums.txt gives act_Linux_x86_64.tar.gz *, GitHub records 0000*"
The contents of file "${ROOT}/${SETUP}" should equal "$(cat "${WEB}/before")"
End

# Reading the last row alone would take GitHub's digest, and pass, whatever the row before it.
It "writes nothing when the checksums file gives an asset two digests"
digest=$(offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --conflict act_Linux_x86_64.tar.gz \
  act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz | awk '$2 == "act_Linux_x86_64.tar.gz" { print $1 }')
When call update act
The status should equal 1
The stderr should equal "error: nektos/act v9.9.9 checksums.txt gives act_Linux_x86_64.tar.gz two digests: $(printf '%064d' 0) and ${digest}"
The contents of file "${ROOT}/${SETUP}" should equal "$(cat "${WEB}/before")"
End

It "writes nothing when GitHub records no SHA-256 for an asset the checksums file names"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt --no-digest act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should equal 1
The stderr should match pattern "error: GitHub records no SHA-256 for act_Linux_*.tar.gz, so nothing confirms the * given"
The contents of file "${ROOT}/${SETUP}" should equal "$(cat "${WEB}/before")"
Assert test "$(downloads https://github.com/nektos/act/releases/download/v9.9.9/act_Linux_x86_64.tar.gz)" -eq 0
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
The contents of file "${ROOT}/terraform-lint-fix/action.yml" should equal "$(cat "${WEB}/tflint.before")"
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
The contents of file "${ROOT}/terraform-lint-fix/action.yml" should equal "$(cat "${WEB}/tflint.before")"
Assert test "$(downloads https://github.com/terraform-linters/tflint/releases/download/v9.9.9/tflint_linux_arm64.zip)" -eq 0
End

It "writes nothing when the release has no checksums file of the name the table gives"
offline github "$WEB" nektos/act v9.9.9 act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act
The status should equal 1
The stderr should equal "error: nektos/act v9.9.9 has no checksums.txt"
The contents of file "${ROOT}/${SETUP}" should equal "$(cat "${WEB}/before")"
End

It "writes nothing when the release record is not in the shape of GitHub's API"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
printf '[]' >"$(offline served "$WEB" https://api.github.com/repos/nektos/act/releases/tags/v9.9.9)"
When call update act
The status should equal 1
The stderr should match pattern "error: https://api.github.com/repos/nektos/act/releases/tags/v9.9.9 is not a GitHub release record: TypeError(*)"
The contents of file "${ROOT}/${SETUP}" should equal "$(cat "${WEB}/before")"
End

It "writes nothing when the release record gives a download URL that is not a string"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
record=https://api.github.com/repos/nektos/act/releases/tags/v9.9.9
printf '{"assets": [{"name": "checksums.txt", "digest": null, "browser_download_url": 12345}]}' >"$(offline served "$WEB" "$record")"
When call update act
The status should equal 1
The stderr should equal "error: ${record} is not a GitHub release record: an asset's name or URL is not a string"
The contents of file "${ROOT}/${SETUP}" should equal "$(cat "${WEB}/before")"
End

It "writes nothing when the checksums file is not UTF-8 text"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
printf '\377\n' >"$(offline served "$WEB" https://github.com/nektos/act/releases/download/v9.9.9/checksums.txt)"
When call update act
The status should equal 1
The stderr should match pattern "error: nektos/act v9.9.9 checksums.txt is not UTF-8 text: *"
The contents of file "${ROOT}/${SETUP}" should equal "$(cat "${WEB}/before")"
End

It "writes nothing for one tool when another tool fails"
offline github "$WEB" nektos/act v9.9.9 --checksums checksums.txt act_Linux_x86_64.tar.gz act_Linux_arm64.tar.gz >/dev/null
When call update act trufflehog
The status should equal 1
The stderr should match pattern "error: could not fetch https://api.github.com/repos/trufflesecurity/trufflehog/releases/tags/v*: HTTP 404 Not Found"
The contents of file "${ROOT}/${SETUP}" should equal "$(cat "${WEB}/before")"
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
The contents of file "${ROOT}/.github/workflows/security-suite.yml" should equal "$(cat "${WEB}/before")"
End

# Two tools' records of one URL, fetched apart, can disagree when the release changes between them.
It "checks an archive it downloaded once against each release record that gives its digest"
digest=$(printf 'archive\n' | sha256sum | cut -d ' ' -f 1)
When call offline recheck
The status should equal 1
The output should equal "https://example.test/archive.tar.gz hashes to ${digest}, but the release gives $(printf '%064d' 0)"
End

# Trivy's lines are in two files, which the update writes in turn: docker-build's, then
# security-scan's.
Describe "writing the files"
before_writing() {
  copy docker-build/action.yml docker-build/tools.sha256 security-scan/action.yml security-scan/tools.sha256
  set_version TRIVY_VERSION 9.9.9 docker-build/action.yml security-scan/action.yml
  offline github "$WEB" aquasecurity/trivy v9.9.9 --checksums trivy_9.9.9_checksums.txt \
    trivy_9.9.9_Linux-64bit.tar.gz trivy_9.9.9_Linux-ARM64.tar.gz trivy_9.9.9_macOS-64bit.tar.gz \
    trivy_9.9.9_macOS-ARM64.tar.gz trivy_9.9.9_windows-64bit.zip >/dev/null
}
BeforeEach 'before_writing'
# keep_copies: keep each of the two files as it is before the update.
keep_copies() {
  cp "${ROOT}/docker-build/tools.sha256" "${WEB}/docker-build.before"
  cp "${ROOT}/security-scan/tools.sha256" "${WEB}/security-scan.before"
}
# Files the update wrote beside the two, and left.
left_beside() { find "${ROOT}/docker-build" "${ROOT}/security-scan" -name '.tools.sha256.*'; }
# The update, with each file it writes limited to 8 blocks.
update_limited() { (ulimit -f 8 && update "$@"); }

It "keeps the mode of each file it rewrites"
chmod 640 "${ROOT}/docker-build/tools.sha256"
When call update trivy
The status should be success
The output should match pattern "trivy 9.9.9: * pinned, * removed"
Assert test -n "$(find "${ROOT}/docker-build/tools.sha256" -perm 640)"
Assert test -z "$(left_beside)"
End

# A file past the size limit fails its write, as a full disk does. security-scan's file is
# grown well past the limit; docker-build's, written first, stays under it.
It "changes no file when one cannot be written"
for line in $(seq 200); do printf '#%0100d\n' "$line"; done >>"${ROOT}/security-scan/tools.sha256"
keep_copies
When call update_limited trivy
The status should equal 1
The stderr should match pattern "error: could not write security-scan/tools.sha256, so no file changed: *"
The contents of file "${ROOT}/docker-build/tools.sha256" should equal "$(cat "${WEB}/docker-build.before")"
The contents of file "${ROOT}/security-scan/tools.sha256" should equal "$(cat "${WEB}/security-scan.before")"
Assert test -z "$(left_beside)"
End

# The version file is one the run does not write: its version is the one the new pins are for.
It "changes no file when a file it took the version from changed since the run read it"
keep_copies
When call python3 -I "$OFFLINE" run "$WEB" --change-on-fetch "${ROOT}/docker-build/action.yml" --root "$ROOT" trivy
The status should equal 1
The stderr should equal "error: docker-build/action.yml changed since the run read it, so no file changed: run it again"
The contents of file "${ROOT}/docker-build/tools.sha256" should equal "$(cat "${WEB}/docker-build.before")"
The contents of file "${ROOT}/security-scan/tools.sha256" should equal "$(cat "${WEB}/security-scan.before")"
Assert test -z "$(left_beside)"
End

It "changes no file when one changed since the run read it"
keep_copies
When call python3 -I "$OFFLINE" run "$WEB" --change-on-fetch "${ROOT}/security-scan/tools.sha256" --root "$ROOT" trivy
The status should equal 1
The stderr should equal "error: security-scan/tools.sha256 changed since the run read it, so no file changed: run it again"
The contents of file "${ROOT}/docker-build/tools.sha256" should equal "$(cat "${WEB}/docker-build.before")"
The contents of file "${ROOT}/security-scan/tools.sha256" should equal "$(cat "${WEB}/security-scan.before")
# changed by another run"
Assert test -z "$(left_beside)"
End

# The update with security-scan's file refused its replacement, and the switches ARGS add.
update_refused() {
  python3 -I "$OFFLINE" run "$WEB" --refuse-replace "${ROOT}/security-scan/tools.sha256" 1 "$@" --root "$ROOT" trivy
}
refused="error: could not write security-scan/tools.sha256 after writing docker-build/tools.sha256: * Operation not permitted: */security-scan/tools.sha256'"
# The file replaced before the one that failed holds every new line of its own: none is cut short.
It "names the file it wrote before one it could not replace"
keep_copies
When call update_refused
The status should equal 1
The stderr should match pattern "$refused"
Assert test "$(grep -c '  trivy_9.9.9_' "${ROOT}/docker-build/tools.sha256")" -eq "$(grep -c '  trivy_' "${WEB}/docker-build.before")"
The contents of file "${ROOT}/security-scan/tools.sha256" should equal "$(cat "${WEB}/security-scan.before")"
Assert test -z "$(left_beside)"
End

trivy_listed() { python3 -I "$TOOL" --list --root "$ROOT" trivy >/dev/null 2>&1; }

It "finishes the update when run again after one it could not finish"
update_refused 2>/dev/null || true
When call update trivy
The status should be success
The output should equal "trivy 9.9.9: 5 digests pinned, 5 removed"
Assert trivy_listed
End

It "leaves each file whole when interrupted between two, and names the file written before"
keep_copies
When call python3 -I "$OFFLINE" run "$WEB" --interrupt-replace "${ROOT}/security-scan/tools.sha256" --root "$ROOT" trivy
The status should equal 130
The line 1 of stderr should equal "interrupted after writing docker-build/tools.sha256"
The stderr should include "KeyboardInterrupt"
Assert test "$(grep -c '  trivy_9.9.9_' "${ROOT}/docker-build/tools.sha256")" -eq "$(grep -c '  trivy_' "${WEB}/docker-build.before")"
The contents of file "${ROOT}/security-scan/tools.sha256" should equal "$(cat "${WEB}/security-scan.before")"
Assert test -z "$(left_beside)"
End

# The rename has finished when the interrupt comes, before the script has noted it.
It "names a file whose replacement finished as the interrupt came"
When call python3 -I "$OFFLINE" run "$WEB" --interrupt-after-replace "${ROOT}/security-scan/tools.sha256" --root "$ROOT" trivy
The status should equal 130
The line 1 of stderr should equal "interrupted after writing docker-build/tools.sha256, security-scan/tools.sha256"
Assert trivy_listed
Assert test -z "$(left_beside)"
End

# The file beside is written when the interrupt comes, before the script has kept its name.
It "removes a file it wrote beside its own when interrupted the moment it is written"
keep_copies
When call python3 -I "$OFFLINE" run "$WEB" --interrupt-staged "${ROOT}/docker-build/tools.sha256" --root "$ROOT" trivy
The status should equal 130
The stderr should include "KeyboardInterrupt"
The stderr should not include "interrupted after writing"
The contents of file "${ROOT}/docker-build/tools.sha256" should equal "$(cat "${WEB}/docker-build.before")"
The contents of file "${ROOT}/security-scan/tools.sha256" should equal "$(cat "${WEB}/security-scan.before")"
Assert test -z "$(left_beside)"
End

# A file that cannot be removed stays beside its own, where git shows it.
It "reports the replacement that failed when it cannot remove the file it wrote beside"
When call update_refused --refuse-unlink
The status should equal 1
The stderr should match pattern "$refused"
Assert test -n "$(find "${ROOT}/security-scan" -name '.tools.sha256.*')"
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
cp "${ROOT}/docker-build/tools.sha256" "${WEB}/before"
When call update trivy
The status should equal 1
The stderr should equal "error: trivy $1: not a release version, digits and dots without a v"
The contents of file "${ROOT}/docker-build/tools.sha256" should equal "$(cat "${WEB}/before")"
Assert test ! -e "${WEB}/requests.log"
End
End

# TFLint's tag is the version as written, v and all.
It "refuses a version that is not a release where the tag is the version as written"
copy terraform-lint-fix/action.yml terraform-lint-fix/tools.sha256
set_version DEFAULT_TFLINT_VERSION v9.9.9-rc.1 terraform-lint-fix/action.yml
When call update tflint
The status should equal 1
The stderr should equal "error: tflint v9.9.9-rc.1: not a release version, digits and dots after an optional v"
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
When call python3 -I "$TOOL" --list --root "$ROOT" trivy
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
When call python3 -I "$TOOL" --list --root "$ROOT" bun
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
When call python3 -I "$TOOL" --list --root "$ROOT" trivy
The status should equal 1
The stderr should match pattern "error: docker-build/tools.sha256: ${digest} for trivy_*_Linux-64bit.tar.gz is not a lowercase SHA-256"
End
End

Describe "requests"
It "sends the token to api.github.com"
export GH_TOKEN=fixture-token
When call offline headers https://api.github.com/repos/nektos/act/releases/tags/v1.0.0
The output should include "Authorization: Bearer fixture-token"
End

It "sends the token to no other host"
export GH_TOKEN=fixture-token
When call offline headers https://github.com/nektos/act/releases/download/v1.0.0/checksums.txt
The output should not include "fixture-token"
The output should include "User-Agent: update-tool-digests"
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
The line 1 of output should equal "GET api.github.com port 443 with a token"
The line 2 of output should equal "GET objects.example port 443 without a token"
The line 3 of output should equal "the release"
End

# Given no port, http.client would read the end of an IPv6 address as one.
It "connects to an IPv6 address on HTTPS's port"
printf '{"%s": [302, "https://[::1]/act", ""], "https://[::1]/act": [200, null, "the release"]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should be success
The line 2 of output should equal "GET ::1 port 443 without a token"
The line 3 of output should equal "the release"
End

# The body of a redirect or an error is never read, so one cut short does not fail the fetch.
It "follows a redirect without reading its body"
printf '{"%s": [302, "https://objects.example/act", null], "https://objects.example/act": [200, null, "the release"]}' \
  "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should be success
The line 3 of output should equal "the release"
End

It "reports an error's status without reading its body"
printf '{"%s": [404, null, null]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The line 2 of output should equal "could not fetch ${API_URL}: HTTP 404 Stand-in"
End

It "requests / for a URL whose path is empty"
printf '{"%s": [302, "https://objects.example?signed=1", ""], "https://objects.example/?signed=1": [200, null, "the release"]}' \
  "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should be success
The line 3 of output should equal "the release"
End

# JSON's é is the é of the path, which the request line, in ASCII, cannot carry.
It "reports a request it cannot encode as a fetch error"
printf '{"%s": [302, "%s", ""]}' "$API_URL" 'https://objects.example/café' >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The line 2 of output should start with "could not fetch https://objects.example/caf"
The line 2 of output should include "'ascii' codec can't encode character"
End

It "refuses a redirect to a host http.client cannot connect to"
printf '{"%s": [302, "https://objects .example/asset", ""]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The line 2 of output should start with "refusing to fetch https://objects .example/asset: "
End

It "refuses a redirect to a URL it cannot read"
printf '{"%s": [302, "https://[", ""]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The line 2 of output should equal "refusing to fetch 'https://[', the redirect from ${API_URL}: Invalid IPv6 URL"
End

It "refuses a redirect to plain HTTP"
printf '{"%s": [302, "http://objects.example/act", ""]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The line 2 of output should equal "refusing to fetch anything but an HTTPS URL: http://objects.example/act"
End

It "refuses a redirect to a port that is not a number"
printf '{"%s": [302, "https://objects.example:x/act", ""]}' "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The line 2 of output should start with "refusing to fetch https://objects.example:x/act: "
End

It "stops after five redirects"
printf '{"%s": [302, "%s", ""]}' "$API_URL" "$API_URL" >"${WEB}/routes.json"
When call offline fetch "$API_URL" "${WEB}/routes.json"
The status should equal 1
The lines of output should equal 7
The line 7 of output should equal "more than 5 redirects from ${API_URL}"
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
The output should not include "fixture-token"
End
End
End
End
