#!/usr/bin/env shellspec
# Lockfiles for eslint-lint. The repository's lockfile picks the package manager: Bun
# writes bun.lock (text, Bun 1.2+) or bun.lockb (binary, older); both must select bun, not
# fall through to npm ci. The repository's dependencies install without install scripts,
# and the action's own npm lock for ESLint is complete; examples show what the lock check
# reports.

Describe "eslint-lint (lockfiles)"
ACTION_DIR="${PROJECT_ROOT}/eslint-lint"

before() {
  shellspec_setup_test_env "eslint-lint-lockfile-$$"
  harness_reset
}
BeforeEach 'before'

after() {
  shellspec_cleanup_test_env "eslint-lint-lockfile-$$"
  harness_reset
}
AfterEach 'after'

# Parameters apply to every example after them in a block, so the matrix has its own.
Describe "detect-pm"
Parameters
"bun.lockb" "bun"
"bun.lock" "bun"
"bun.lock pnpm-lock.yaml" "bun"
"pnpm-lock.yaml" "pnpm"
"yarn.lock" "yarn"
"" "npm"
End

It "resolves $1 to $2"
for _f in $1; do : >"$_f"; done

When call run_step "${ACTION_DIR}" "detect-pm"
The status should be success
The stdout should include "Detected package manager: $2"
Assert expect_output package-manager "$2"
End
End

It "ships a complete npm lock for its own ESLint"
When call package_lock_problems "${ACTION_DIR}"
The status should be success
The stdout should equal ""
End

# The check itself: a package.json the lock was not made from is reported.
It "reports a lock that does not match package.json"
mkdir -p stale
sed -E 's/"eslint": "[0-9.]+"/"eslint": "1.0.0"/' "${ACTION_DIR}/package.json" >stale/package.json
cp "${ACTION_DIR}/package-lock.json" stale/package-lock.json
When call package_lock_problems stale
The stdout should include "the lock's root dependencies differ from package.json"
The stdout should include "the lock does not install eslint@1.0.0"
End

# npm ci installs the tarball an entry names, whatever its path, so another package's
# tarball under ESLint's path, or a hash weaker than sha512, is reported, as are a null
# hash, a bare "sha512-" and a hash with a character base64 has not, which npm cannot read
# and so checks nothing against.
It "reports an entry that names another package's tarball, or no sha512 hash"
eslint_version=$(jq -r '.dependencies.eslint' "${ACTION_DIR}/package.json")
mkdir -p swapped
cp "${ACTION_DIR}/package.json" swapped/package.json
python3 - "${ACTION_DIR}/package-lock.json" swapped/package-lock.json <<'PY'
import json
import sys

lock = json.load(open(sys.argv[1], encoding="utf-8"))
packages = lock["packages"]
formatter = packages["node_modules/@microsoft/eslint-formatter-sarif"]
packages["node_modules/eslint"]["resolved"] = formatter["resolved"]
formatter["integrity"] = "sha1-" + "A" * 27 + "="
packages["node_modules/levn"]["integrity"] = None
packages["node_modules/utf8"]["integrity"] = "sha512-"
# A digest of 64 bytes once the "!" is left out, as a decoder that skips such characters does.
digest = packages["node_modules/acorn"]["integrity"]
packages["node_modules/acorn"]["integrity"] = digest[:20] + "!" + digest[20:]
json.dump(lock, open(sys.argv[2], "w", encoding="utf-8"), indent=2)
PY
When call package_lock_problems swapped
The status should be success
The stdout should include "not resolved to https://registry.npmjs.org/eslint/-/eslint-${eslint_version}.tgz: node_modules/eslint"
The stdout should include "no sha512 integrity hash: node_modules/@microsoft/eslint-formatter-sarif"
The stdout should include "no sha512 integrity hash: node_modules/levn"
The stdout should include "no sha512 integrity hash: node_modules/utf8"
The stdout should include "no sha512 integrity hash: node_modules/acorn"
End

# npm installs the tree a package's own shrinkwrap names rather than this lock's entries,
# links a folder rather than installing a tarball, and takes a bundled package from
# another's tarball, so none of them is held to the checks above. levn, marked bundled at
# the top level, is in no package's tarball.
It "reports an entry with a shrinkwrap of its own, a link, or a bundled package"
mkdir -p flagged
cp "${ACTION_DIR}/package.json" flagged/package.json
python3 - "${ACTION_DIR}/package-lock.json" flagged/package-lock.json <<'PY'
import json
import sys

lock = json.load(open(sys.argv[1], encoding="utf-8"))
packages = lock["packages"]
packages["node_modules/lodash"]["hasShrinkwrap"] = True
packages["node_modules/utf8"]["link"] = True
packages["node_modules/levn"]["inBundle"] = True
json.dump(lock, open(sys.argv[2], "w", encoding="utf-8"), indent=2)
PY
When call package_lock_problems flagged
The status should be success
The stdout should include "has a shrinkwrap of its own: node_modules/lodash"
The stdout should include "is a link, not a package: node_modules/utf8"
The stdout should include "is bundled in another package: node_modules/levn"
End

# bundle MODE: a copy of the lock in bundled/, in which levn ships prelude-ls and type-check,
# which needs prelude-ls too, in its tarball, as npm writes a bundled package: no hash or
# tarball of its own. levn's bundleDependencies list both ("listed") or type-check alone
# ("needed"); or levn's entry has no hash ("unhashed"), names a tarball elsewhere
# ("elsewhere"), or lists neither ("unlisted"); or the bundled prelude-ls names a tarball
# ("own-tarball") or keeps a hash ("own-hash") of its own.
bundle() {
  mkdir -p bundled
  cp "${ACTION_DIR}/package.json" bundled/package.json
  python3 - "${ACTION_DIR}/package-lock.json" bundled/package-lock.json "$1" <<'PY'
import json
import sys

lock = json.load(open(sys.argv[1], encoding="utf-8"))
packages = lock["packages"]
mode = sys.argv[3]
levn = packages["node_modules/levn"]
for name in ("prelude-ls", "type-check"):
    entry = {k: v for k, v in packages[f"node_modules/{name}"].items() if k not in ("integrity", "resolved")}
    packages[f"node_modules/levn/node_modules/{name}"] = dict(entry, inBundle=True)
levn["bundleDependencies"] = {"needed": ["type-check"], "unlisted": []}.get(mode, ["prelude-ls", "type-check"])
if mode == "unhashed":
    del levn["integrity"]
if mode == "elsewhere":
    levn["resolved"] = "https://example.com/levn.tgz"
if mode == "own-tarball":
    packages["node_modules/levn/node_modules/prelude-ls"]["resolved"] = "https://example.com/prelude-ls.tgz"
if mode == "own-hash":
    packages["node_modules/levn/node_modules/prelude-ls"]["integrity"] = packages["node_modules/prelude-ls"]["integrity"]
json.dump(lock, open(sys.argv[2], "w", encoding="utf-8"), indent=2)
PY
  package_lock_problems bundled
}

# npm ci checks a bundled package's files against the hash of the tarball that holds them, so
# one is held to no check of its own when the bundling package's entry has a hash and a
# registry tarball this check reads, and bundles it: its bundleDependencies list it, or a
# package they list needs it. The npm CLI, which @semantic-release/npm needs, bundles its
# dependencies so, theirs included.
Describe "a package bundled in a hashed registry tarball"
Parameters
"listed"
"needed"
End

It "is complete when levn's bundleDependencies hold it or what needs it ($1)"
When call bundle "$1"
The status should be success
The stdout should equal ""
End
End

# Otherwise npm installs files no hash this check reads covers, or a package the tarball's
# own manifest does not bundle.
Describe "a package bundled in a tarball the check cannot vouch for"
Parameters
"unhashed" "no sha512 integrity hash: node_modules/levn"
"elsewhere" "not resolved to https://registry.npmjs.org/levn/-/levn-"
"unlisted" "is bundled in another package: node_modules/levn/node_modules/type-check"
End

It "is reported when levn's entry is $1"
When call bundle "$1"
The status should be success
The stdout should include "$2"
The stdout should include "is bundled in another package: node_modules/levn/node_modules/prelude-ls"
End
End

# npm writes no tarball or hash for a bundled entry, so one with either is not an entry npm
# wrote.
Describe "a bundled package with a tarball or hash of its own"
Parameters
"own-tarball"
"own-hash"
End

It "is reported though levn's entry vouches for it ($1)"
When call bundle "$1"
The status should be success
The stdout should equal "bundled with a tarball or hash of its own: node_modules/levn/node_modules/prelude-ls"
End
End

# The tarball is built from the entry's path and version, so an entry naming another package
# is reported, as is a version other than X.Y.Z with an optional pre-release and build: one
# holding a path, a v prefix, "latest", a partial one, or none. A pre-release or build
# version passes.
It "reports an entry named for another package, or with a version that could hold a path"
mkdir -p renamed
cp "${ACTION_DIR}/package.json" renamed/package.json
python3 - "${ACTION_DIR}/package-lock.json" renamed/package-lock.json <<'PY'
import json
import sys

lock = json.load(open(sys.argv[1], encoding="utf-8"))
packages = lock["packages"]
packages["node_modules/lodash"]["name"] = "other"
for path, version in (
    ("node_modules/jschardet", "4.1.0/../../other/-/other-1.0.0"),
    ("node_modules/optionator", "v0.9.4"),
    ("node_modules/esquery", "latest"),
    ("node_modules/esutils", "2.0"),
    ("node_modules/utf8", "3.0.0-rc.1"),
    ("node_modules/levn", "0.4.1+build.1"),
):
    name = path.rsplit("/", 1)[-1]
    packages[path]["version"] = version
    packages[path]["resolved"] = f"https://registry.npmjs.org/{name}/-/{name}-{version}.tgz"
del packages["node_modules/@microsoft/eslint-formatter-sarif"]["version"]
json.dump(lock, open(sys.argv[2], "w", encoding="utf-8"), indent=2)
PY
When call package_lock_problems renamed
The status should be success
The stdout should include "named other at another package's path: node_modules/lodash"
The stdout should include "not a version: node_modules/jschardet@4.1.0/../../other/-/other-1.0.0"
The stdout should include "not a version: node_modules/optionator@v0.9.4"
The stdout should include "not a version: node_modules/esquery@latest"
The stdout should include "not a version: node_modules/esutils@2.0"
The stdout should include "not a version: node_modules/@microsoft/eslint-formatter-sarif@"
The stdout should not include "not a version: node_modules/utf8"
The stdout should not include "not resolved to https://registry.npmjs.org/utf8/"
The stdout should not include "not a version: node_modules/levn"
The stdout should not include "not resolved to https://registry.npmjs.org/levn/"
End

# npm ci installs every entry, but Node loads only those a chain of requires from the root
# reaches, so an entry nothing requires is reported. A peer dependency is required too, by
# the package that declares it, so one only a peer dependency reaches is not.
It "reports an entry nothing requires, and not one that only a peer dependency reaches"
mkdir -p unreached
cp "${ACTION_DIR}/package.json" unreached/package.json
python3 - "${ACTION_DIR}/package-lock.json" unreached/package-lock.json <<'PY'
import json
import sys

lock = json.load(open(sys.argv[1], encoding="utf-8"))
packages = lock["packages"]
copy = packages["node_modules/lodash"]
for name in ("unused", "peer-only"):
    packages[f"node_modules/{name}"] = dict(
        copy, version="1.0.0", resolved=f"https://registry.npmjs.org/{name}/-/{name}-1.0.0.tgz"
    )
packages["node_modules/levn"]["peerDependencies"] = {"peer-only": "1.0.0"}
json.dump(lock, open(sys.argv[2], "w", encoding="utf-8"), indent=2)
PY
When call package_lock_problems unreached
The status should be success
The stdout should include "nothing in the lock requires node_modules/unused"
The stdout should not include "node_modules/peer-only"
End

# A lock path and a dependency's name are each a path, which npm resolves on disk and the
# tarball URL resolves as a URL: a ".." or an empty part climbs out of the name differently
# in each, a "?" ends a URL's path, and node_modules is a folder Node searches rather than a
# package. So each path other than node_modules/NAME, nested as npm nests it, is reported,
# one with another folder before a name included, as is a dependency's name that is no
# package's, an optional one and a peer one npm ls leaves alone included.
# A scope that ends in node_modules is a package's, so its tarball is that package's.
It "reports a path npm does not write for a package, and a dependency no package can be"
levn_version=$(jq -r '.packages["node_modules/levn"].version' "${ACTION_DIR}/package-lock.json")
mkdir -p paths
cp "${ACTION_DIR}/package.json" paths/package.json
python3 - "${ACTION_DIR}/package-lock.json" paths/package-lock.json <<'PY'
import json
import sys

lock = json.load(open(sys.argv[1], encoding="utf-8"))
packages = lock["packages"]
copy = packages["node_modules/levn"]
for path in (
    "node_modules/@someone/../levn",
    "node_modules//../levn",
    "node_modules/levn/",
    "node_modules/@scope/node_modules",
    "node_modules/lodash?x",
    "node_modules/@scopenode_modules/levn",
    "node_modules/eslint/lib/levn",
    "lib/levn",
):
    packages[path] = dict(copy)
levn = packages["node_modules/levn"]
levn["dependencies"] = dict(levn["dependencies"], **{"lodash?x": "1.0.0"})
levn["optionalDependencies"] = {"lodash#x": "1.0.0"}
levn["peerDependencies"] = {"@someone/../levn": "*"}
levn["peerDependenciesMeta"] = {"@someone/../levn": {"optional": True}}
json.dump(lock, open(sys.argv[2], "w", encoding="utf-8"), indent=2)
PY
When call package_lock_problems paths
The status should be success
The stdout should include "not a path npm writes for a package: node_modules/@someone/../levn"
The stdout should include "not a path npm writes for a package: node_modules//../levn"
The stdout should include "not a path npm writes for a package: node_modules/levn/"
The stdout should include "not a path npm writes for a package: node_modules/@scope/node_modules"
The stdout should include "not a path npm writes for a package: node_modules/lodash?x"
The stdout should include "not a path npm writes for a package: node_modules/eslint/lib/levn"
The stdout should include "not a path npm writes for a package: lib/levn"
The stdout should include "not resolved to https://registry.npmjs.org/@scopenode_modules/levn/-/levn-${levn_version}.tgz: node_modules/@scopenode_modules/levn"
The stdout should include "node_modules/levn needs lodash?x, which is no package's name"
The stdout should include "node_modules/levn needs lodash#x, which is no package's name"
The stdout should include "node_modules/levn needs @someone/../levn, which is no package's name"
End

# The check fails, rather than printing nothing, when it cannot run, here without the kit.
without_kit() {
  local PROJECT_ROOT="${SHELLSPEC_TMPBASE}/no-project"
  package_lock_problems "$1"
}
It "fails when it cannot load the kit's checks"
When call without_kit "${ACTION_DIR}"
The status should be failure
The stderr should include "ModuleNotFoundError"
End

# ...and without npm, whose resolver checks the versions.
without_npm() {
  local PATH="${SHELLSPEC_TMPBASE}/no-npm"
  package_lock_problems "$1"
}
It "fails when npm is not installed"
When call without_npm "${ACTION_DIR}"
The status should be failure
The stderr should include "npm is required to check the lock"
End

# npm words its errors differently from one release to the next, such as npm 11's
# "npm error code EMISSINGTARGET" for a link with no target, so a run that fails prints
# every line. The stand-in npm fails with a line no earlier release printed.
with_failing_npm() {
  local stubs="${SHELLSPEC_TEST_TEMP_DIR}/stubs"
  mkdir -p "$stubs"
  printf '%s\n' '#!/bin/sh' 'echo "npm error code ENEWCODE"' 'exit 1' >"$stubs/npm"
  chmod +x "$stubs/npm"
  local PATH="$stubs:$PATH"
  package_lock_problems "$1"
}
It "prints every line of an npm ls that fails, whatever its wording"
When call with_failing_npm "${ACTION_DIR}"
The status should be success
The stdout should equal "npm ls: npm error code ENEWCODE"
End

# The SARIF formatter declares ESLint ^8.9.0, but it loads the ESLint that runs it, so
# package.json overrides that range with the root ESLint and the lock holds no copy of its own.
# Without the override, npm ls reports the root ESLint 10 as outside the range. A lock that
# held the formatter's own ESLint 8 again would satisfy the range, so npm ls would report
# nothing and this example would fail; so would a formatter release that accepts ESLint 10,
# which also makes the override unnecessary.
It "reports a locked version outside the range the package that needs it declares"
mkdir -p unoverridden
python3 - "${ACTION_DIR}/package.json" unoverridden/package.json <<'PY'
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
del manifest["overrides"]
json.dump(manifest, open(sys.argv[2], "w", encoding="utf-8"), indent=2)
PY
cp "${ACTION_DIR}/package-lock.json" unoverridden/package-lock.json
When call package_lock_problems unoverridden
The stdout should include 'invalid: "^8.9.0" from node_modules/@microsoft/eslint-formatter-sarif'
End

# The SARIF formatter declares jschardet as "latest", a dist-tag that npm takes any release of,
# so package.json overrides it with one version, and a lock that holds another is outside it.
# Without the override, npm ls would report nothing and this example would fail.
It "reports a locked jschardet other than the version package.json's overrides name"
mkdir -p retagged
cp "${ACTION_DIR}/package.json" retagged/package.json
python3 - "${ACTION_DIR}/package-lock.json" retagged/package-lock.json <<'PY'
import json
import sys

lock = json.load(open(sys.argv[1], encoding="utf-8"))
entry = lock["packages"]["node_modules/jschardet"]
entry["version"] = "3.1.4"
entry["resolved"] = "https://registry.npmjs.org/jschardet/-/jschardet-3.1.4.tgz"
json.dump(lock, open(sys.argv[2], "w", encoding="utf-8"), indent=2)
PY
When call package_lock_problems retagged
The stdout should include 'jschardet@3.1.4 invalid: "4.1.0" from node_modules/@microsoft/eslint-formatter-sarif'
End

Describe "Install Dependencies"
before_install() {
  export HARNESS_STEP_OUTPUTS='{"detect-pm":{"outputs":{"package-manager":"npm"}}}'
}
BeforeEach 'before_install'

# npm ci fails without a lockfile, and a repository with no package.json has nothing to
# install: ESLint then comes from the action's own lockfile. npm is not mocked, so a call fails.
It "installs nothing for a repository with no package.json"
When call run_step "${ACTION_DIR}" "install-deps"
The status should be success
The stdout should include "No package.json: no dependencies to install"
End

# Installed for ESLint to read, so the repository's install scripts never run.
It "installs a repository's npm dependencies with npm ci, without install scripts"
printf '%s\n' '{"name": "app"}' >package.json
mock_command npm "ci --ignore-scripts" ""
When call run_step "${ACTION_DIR}" "install-deps"
The status should be success
The stdout should include "Dependencies installed successfully"
End

# The running Yarn picks the flags; only the expected install call is mocked, so another fails.
It "installs with --frozen-lockfile under Yarn 1, without install scripts"
printf '%s\n' '{"name": "app"}' >package.json
export HARNESS_STEP_OUTPUTS='{"detect-pm":{"outputs":{"package-manager":"yarn"}}}'
mock_command yarn "--version" "1.22.22"
mock_command yarn "install --frozen-lockfile --ignore-scripts" ""
When call run_step "${ACTION_DIR}" "install-deps"
The status should be success
The stdout should include "Dependencies installed successfully"
End

# No .yarnrc.yml: a Yarn 4 project can pin Yarn through packageManager alone.
It "installs with --immutable under Yarn 2+, without a .yarnrc.yml or builds"
printf '%s\n' '{"name": "app"}' >package.json
export HARNESS_STEP_OUTPUTS='{"detect-pm":{"outputs":{"package-manager":"yarn"}}}'
mock_command yarn "--version" "4.18.1"
mock_command yarn "install --immutable --mode=skip-build" ""
When call run_step "${ACTION_DIR}" "install-deps"
The status should be success
The stdout should include "Dependencies installed successfully"
End

It "installs with bun without install scripts"
printf '%s\n' '{"name": "app"}' >package.json
export HARNESS_STEP_OUTPUTS='{"detect-pm":{"outputs":{"package-manager":"bun"}}}'
mock_command bun "install --frozen-lockfile --ignore-scripts" ""
When call run_step "${ACTION_DIR}" "install-deps"
The status should be success
The stdout should include "Dependencies installed successfully"
End

# pr-lint's spec tests every branch of the shared script.
It "ships pr-lint's install_node_dependencies.sh unchanged"
When call cmp "${ACTION_DIR}/install_node_dependencies.sh" "${PROJECT_ROOT}/pr-lint/install_node_dependencies.sh"
The status should be success
End

End

# corepack/settings.spec.sh checks each step in which the action runs corepack or a pnpm or yarn shim.
End
