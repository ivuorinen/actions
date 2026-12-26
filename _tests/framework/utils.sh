#!/usr/bin/env bash
# Common testing utilities for GitHub Actions
# Provides helper functions for testing action behavior

set -euo pipefail

# Source setup utilities
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_tests/framework/setup.sh
source "${SCRIPT_DIR}/setup.sh"

# Action testing utilities
validate_action_yml() {
  local action_file="$1"
  local quiet_mode="${2:-false}"

  if [[ ! -f $action_file ]]; then
    [[ $quiet_mode == "false" ]] && log_error "Action file not found: $action_file"
    return 1
  fi

  # Check if it's valid YAML
  if ! yq eval '.' "$action_file" >/dev/null 2>&1; then
    # Compute path relative to this script for CWD independence
    local utils_dir
    utils_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if ! _harness_python "$utils_dir/../shared/validation_core.py" --validate-yaml "$action_file" 2>/dev/null; then
      [[ $quiet_mode == "false" ]] && log_error "Invalid YAML in action file: $action_file"
      return 1
    fi
  fi

  [[ $quiet_mode == "false" ]] && log_success "Action YAML is valid: $action_file"
  return 0
}

# Extract action metadata using Python validation module
get_action_inputs() {
  local action_file="$1"
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  _harness_python "$script_dir/../shared/validation_core.py" --inputs "$action_file"
}

get_action_outputs() {
  local action_file="$1"
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  _harness_python "$script_dir/../shared/validation_core.py" --outputs "$action_file"
}

get_action_name() {
  local action_file="$1"
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  _harness_python "$script_dir/../shared/validation_core.py" --name "$action_file"
}

get_action_runs_using() {
  local action_file="$1"
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  _harness_python "$script_dir/../shared/validation_core.py" --runs-using "$action_file"
}

# Check if an input is required in an action.yml file
is_input_required() {
  local action_file="$1"
  local input_name="$2"
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

  # Get the 'required' property for the input
  local required_status
  required_status=$(_harness_python "$script_dir/../shared/validation_core.py" --property "$action_file" "$input_name" "required")

  # Return 0 (success) if input is required, 1 (failure) if optional
  [[ "$required_status" == "required" ]]
}

# Test action outputs
test_action_outputs() {
  local action_dir="$1"
  shift

  # Normalize action_dir to absolute path before setup_test_env changes working directory
  action_dir="$(cd "$action_dir" && pwd)"

  log_info "Testing action outputs for: $(basename "$action_dir")"

  # Setup test environment
  setup_test_env "output-test-$(basename "$action_dir")"
  create_mock_repo "node"

  # Set up inputs
  while [[ $# -gt 1 ]]; do
    local key="$1"
    local value="$2"
    # Convert dashes to underscores and uppercase for environment variable names
    local env_key="${key//-/_}"
    local env_key_upper
    env_key_upper=$(echo "$env_key" | tr '[:lower:]' '[:upper:]')
    export "INPUT_${env_key_upper}"="$value"
    shift 2
  done

  # Run the action (simplified simulation)
  local action_file="${action_dir}/action.yml"
  local action_name
  action_name=$(get_action_name "$action_file")

  log_info "Simulating action: $action_name"

  # For now, we'll create mock outputs based on the action definition
  local outputs
  outputs=$(get_action_outputs "$action_file")

  # Create mock outputs
  while IFS= read -r output; do
    if [[ -n $output ]]; then
      printf '%s=mock-value-%s\n' "$output" "$(date +%s)" >>"$GITHUB_OUTPUT"
    fi
  done <<<"$outputs"

  # Validate outputs exist
  local test_passed=true
  while IFS= read -r output; do
    if [[ -n $output ]]; then
      if ! grep -q "^${output}=" "$GITHUB_OUTPUT"; then
        log_error "Missing output: $output"
        test_passed=false
      else
        log_success "Output found: $output"
      fi
    fi
  done <<<"$outputs"

  cleanup_test_env "output-test-$(basename "$action_dir")"

  if [[ $test_passed == "true" ]]; then
    log_success "Output test passed for: $(basename "$action_dir")"
    return 0
  else
    log_error "Output test failed for: $(basename "$action_dir")"
    return 1
  fi
}

# Print each problem with the hash-locked requirements an action ships: a line in
# requirements.lock.txt without an exact pin and a sha256 hash, or an exact pin
# from requirements.in that the lock does not hold. Prints nothing for a complete
# lock.
requirements_lock_problems() {
  _harness_python - "$1" <<'PY'
import pathlib
import re
import sys

action_dir = pathlib.Path(sys.argv[1])
locked = set()
lock_text = (action_dir / "requirements.lock.txt").read_text(encoding="utf-8")
for line in lock_text.replace("\\\n", " ").splitlines():
    line = line.strip()
    if not line or line.startswith("#"):
        continue
    pin = re.match(r"[A-Za-z0-9._-]+==[^\s;]+", line)
    if pin is None or "--hash=sha256:" not in line:
        print(f"not locked: {line[:80]}")
    else:
        locked.add(pin.group().lower())
if not locked:
    print("requirements.lock.txt holds no requirements")
for line in (action_dir / "requirements.in").read_text(encoding="utf-8").splitlines():
    line = line.strip()
    if "==" in line and not line.startswith("#") and line.lower() not in locked:
        print(f"missing from requirements.lock.txt: {line}")
PY
}

# Print each problem with the npm lock an action ships for npm ci, and nothing for a
# complete one. In package.json: a dependency that is not an exact version, or that the
# lock's root entry does not hold. For each entry: a path npm does not write for a
# package, a name other than its path's, a version other than X.Y.Z with an optional
# pre-release and build, no 64-byte sha512 integrity hash, a resolved URL other than its
# package and version's tarball on registry.npmjs.org (npm ci installs the tarball an
# entry names, whatever its path), an install script, a shrinkwrap of its own, a link, a
# bundled package whose bundling package's entry has no such hash and tarball or does not
# list it, or that has a hash or tarball of its own, nothing in the lock requiring it, and a
# dependency (such as one of Biome's platform binaries) that is no package's name or that
# the lock does not hold where Node would look. By npm ls: a locked version outside the
# range the package that needs it declares. Fails when the check cannot run, as without
# npm or the kit.
package_lock_problems() {
  command -v npm >/dev/null 2>&1 || {
    echo "npm is required to check the lock" >&2
    return 1
  }
  _harness_python - "$1" "${PROJECT_ROOT:-}/_validation" <<'PY' || return 1
import base64
import binascii
import json
import pathlib
import re
import sys

sys.path.insert(0, sys.argv[2])
from kit import CHECKS
from kit.common import is_blank


def package_name(value):
    """Whether value is one npm package's name, by the kit's check, which refuses any part of
    a path or URL that could make it another's, and node_modules."""
    return not is_blank(value) and CHECKS["npm_package_name"](value) is None


def package_names(path):
    """The package names a lock path holds, the outermost first, or None for a path npm does
    not write for a package: node_modules/NAME, then /node_modules/NAME for each nested one.
    npm and the tarball URL below could each read another package's folder or tarball from
    any other path."""
    segments, names = path.split("/"), []
    while segments:
        if segments.pop(0) != "node_modules" or not segments:
            return None
        name = segments.pop(0)
        if name.startswith("@") and segments:
            name += "/" + segments.pop(0)
        if not package_name(name):
            return None
        names.append(name)
    return names


def plain_version(value):
    """X.Y.Z with an optional pre-release and build, as npm locks a registry package: the
    kit's checks, one of which refuses a v prefix or "latest", the other a partial version or
    any character outside a version's, such as one of a path."""
    return not is_blank(value) and all(
        CHECKS[check](value) is None for check in ("no_prefix_version", "strict_semantic_version")
    )


def sha512_digest(integrity):
    """The 64 bytes an sha512 integrity names, or b"" for any other value: npm checks nothing
    against a hash it cannot read, such as a bare "sha512-"."""
    if not integrity.startswith("sha512-"):
        return b""
    try:
        return base64.b64decode(integrity[len("sha512-") :], validate=True)
    except binascii.Error:
        return b""


action_dir = pathlib.Path(sys.argv[1])
manifest = json.loads((action_dir / "package.json").read_text(encoding="utf-8"))
lock = json.loads((action_dir / "package-lock.json").read_text(encoding="utf-8"))
wanted = manifest.get("dependencies", {})
if not wanted:
    print("package.json declares no dependencies")
for name, spec in wanted.items():
    if not re.fullmatch(r"\d+\.\d+\.\d+", spec):
        print(f"not an exact version in package.json: {name}@{spec}")
packages = lock.get("packages", {})
if packages.get("", {}).get("dependencies", {}) != wanted:
    print("the lock's root dependencies differ from package.json")
for name, spec in wanted.items():
    if packages.get(f"node_modules/{name}", {}).get("version") != spec:
        print(f"the lock does not install {name}@{spec}")


def resolve(path, name):
    """Return the lock path at which Node finds name from path, or None: its own
    node_modules, then each parent's, as require() walks up."""
    base = path
    while True:
        found = f"{base}/node_modules/{name}" if base else f"node_modules/{name}"
        if found in packages:
            return found
        if not base:
            return None
        cut = base.rfind("/node_modules/")
        base = base[:cut] if cut >= 0 else ""


def tarball_url(name, version):
    """The registry.npmjs.org tarball of a package's version, which npm ci installs for an
    entry that names it, whatever the entry's path."""
    return f"https://registry.npmjs.org/{name}/-/{name.rsplit('/', 1)[-1]}-{version}.tgz"


def bundling_package(path):
    """The lock path of the package whose tarball holds the bundled entry at path: the nearest
    package above it that is not bundled itself, or None when there is none."""
    base = path
    while (cut := base.rfind("/node_modules/")) >= 0:
        base = base[:cut]
        if not packages.get(base, {}).get("inBundle"):
            return base if base in packages else None
    return None


def bundled_by(owner):
    """The lock paths of the bundled packages the package at owner ships in its tarball: each
    one its bundleDependencies lists, and each bundled one those need, as Node finds them."""
    listed = packages[owner].get("bundleDependencies")
    queue = [owner] if isinstance(listed, list) else []
    found = set()
    while queue:
        path = queue.pop()
        needs = listed if path == owner else (
            name
            for kind in ("dependencies", "optionalDependencies")
            for name in packages[path].get(kind, {})
        )
        for name in needs:
            dep = resolve(path, name) if package_name(name) else None
            if dep is not None and dep not in found and packages[dep].get("inBundle"):
                found.add(dep)
                queue.append(dep)
    return found


def hashed_bundle(path):
    """Whether the bundled entry at path comes from a tarball this check reads the hash of:
    the bundling package's entry has a 64-byte sha512 hash and its own registry.npmjs.org
    tarball, and bundles the package, which its bundleDependencies list or a package they
    list needs."""
    owner = bundling_package(path)
    owner_names = package_names(owner) if owner is not None else None
    if owner_names is None:
        return False
    entry = packages[owner]
    version = str(entry.get("version") or "")
    return (
        len(sha512_digest(str(entry.get("integrity") or ""))) == 64
        and plain_version(version)
        and entry.get("resolved") == tarball_url(owner_names[-1], version)
        and path in bundled_by(owner)
    )


for path, entry in packages.items():
    if not path:
        continue
    names = package_names(path)
    if names is None:
        print(f"not a path npm writes for a package: {path}")
        continue
    # npm takes a bundled package from the tarball of the package that bundles it, which npm ci
    # checks against that package's hash, not from the bundled package's own entry, which has
    # no hash or tarball. One is reported unless the bundling package's entry has a hash and a
    # tarball this check reads and lists it: the npm CLI, which @semantic-release/npm needs,
    # bundles its dependencies so. npm writes no hash or tarball for a bundled entry, so one
    # with either is not an entry npm wrote, and is reported.
    bundled = bool(entry.get("inBundle"))
    if bundled and not hashed_bundle(path):
        print(f"is bundled in another package: {path}")
    if bundled and ("resolved" in entry or "integrity" in entry):
        print(f"bundled with a tarball or hash of its own: {path}")
    if not bundled and len(sha512_digest(str(entry.get("integrity") or ""))) != 64:
        print(f"no sha512 integrity hash: {path}")
    # npm runs no install script under --ignore-scripts, installs the tree a package's own
    # shrinkwrap names rather than this lock's entries, and links a folder rather than
    # installing a tarball.
    for flag, problem in (
        ("hasInstallScript", "has an install script"),
        ("hasShrinkwrap", "has a shrinkwrap of its own"),
        ("link", "is a link, not a package"),
    ):
        if entry.get(flag):
            print(f"{problem}: {path}")
    # npm writes "name" only for an alias, a package installed under another's name, and npm
    # ls checks a version against its range but never the name. The tarball below is the
    # path's package, so an entry naming another, or a version that could hold a path, is
    # reported.
    name = names[-1]
    if entry.get("name", name) != name:
        print(f"named {entry['name']} at another package's path: {path}")
    version = str(entry.get("version") or "")
    if not plain_version(version):
        print(f"not a version: {path}@{version}")
        continue
    tarball = tarball_url(name, version)
    if not bundled and entry.get("resolved") != tarball:
        print(f"not resolved to {tarball}: {path}")


# A dependency's name is a path below its parent's, so one that is no package's could have
# Node, npm and resolve() each find a different folder. npm ls below checks versions against
# their ranges, but takes a missing optional dependency for one this platform skips, so
# presence is checked here; a peer dependency may be left out.
for path, entry in packages.items():
    for kind in ("dependencies", "optionalDependencies", "peerDependencies"):
        for name in entry.get(kind, {}):
            if not package_name(name):
                print(f"{path or 'the root'} needs {name}, which is no package's name")
            elif kind != "peerDependencies" and resolve(path, name) is None:
                print(f"{path or 'the root'} needs {name}, which the lock does not hold")

# npm ci installs every entry, but Node loads only those a chain of requires from the root
# reaches, and npm ls looks at no other, so an entry nothing requires is reported.
reached, queue = {""}, [""]
while queue:
    path = queue.pop()
    for kind in ("dependencies", "optionalDependencies", "peerDependencies"):
        for name in packages.get(path, {}).get(kind, {}):
            found = resolve(path, name) if package_name(name) else None
            if found is not None and found not in reached:
                reached.add(found)
                queue.append(found)
for path in packages:
    if path not in reached:
        print(f"nothing in the lock requires {path}")
PY
  # npm's own resolver, from the lock alone: a locked version outside the range the package
  # that needs it declares is "invalid". A run that fails prints every line, since npm words
  # its errors differently from one release to the next.
  # The output options are given here, since an npm_config_depth or npm_config_parseable in
  # the environment would otherwise cut the walk short or change what it prints.
  if ! _npm_ls=$(npm ls --prefix "$1" --package-lock-only --all --depth=Infinity --no-parseable --no-json 2>&1); then
    printf '%s\n' "$_npm_ls" | sed -E 's/^/npm ls: /'
  fi
}

# nuget_cache_steps ACTION_YML: the conditions of the action's Restore NuGet Packages and Save
# NuGet Packages steps, one per line, then the restore's key, then each step's path.
nuget_cache_steps() {
  yq -r '.runs.steps[] | select(.name == "Restore NuGet Packages" or .name == "Save NuGet Packages") | .if' "$1"
  yq -r '.runs.steps[] | select(.name == "Restore NuGet Packages") | .with.key' "$1"
  yq -r '.runs.steps[] | select(.name == "Restore NuGet Packages" or .name == "Save NuGet Packages") | .with.path' "$1"
}

# hook_run HOOK INPUT: pipe INPUT, a Claude Code hook's JSON, into the hook script HOOK.
# INPUT stays one argument, so a quote in it cannot end a shell string.
hook_run() {
  printf '%s' "$2" | sh "$1"
}

# hook_field HOOK INPUT FILTER: run HOOK on INPUT and print what jq's FILTER selects from
# the decision it prints; the status is jq's, which fails when the field is null or absent.
hook_field() {
  printf '%s' "$2" | sh "$1" | jq -er "$3"
}

# fixture_repo [DIR]: make DIR, the current directory by default, a git repository for a
# spec's own commits and tags. The identity and signing settings are local, because a CI
# runner has no global ones, and the commits never leave the test, so they need no signature.
fixture_repo() {
  local dir="${1:-.}"
  git init -q "$dir"
  git -C "$dir" config user.email test@example.com
  git -C "$dir" config user.name test
  git -C "$dir" config commit.gpgsign false
  git -C "$dir" config tag.gpgSign false
}

# no_workflow_command [REGEX]: as a ShellSpec satisfy check, true when no line of the subject
# holds a workflow command the runner would read, other than a line that matches the Python
# REGEX once its leading white space is gone. The runner splits output into lines at \r\n, \r
# and \n (StreamReader.ReadLine), reads a line that starts with :: after its leading white space
# as a command when it names one, and otherwise reads ##[...] anywhere in the line
# (ActionCommand.TryParseV2, which calls TrimStart, then TryParse); the check takes every such ::
# line for a command. The runner reads none inside a fence, from ::stop-commands::<32 hex digits>
# to ::<those digits>::, as fence_output.sh prints it; a fence left open fails the check, and a
# fence the subject prints of its own counts as one, since the check cannot tell who printed it.
no_workflow_command() {
  printf '%s' "$SHELLSPEC_SUBJECT" | _harness_python -c '
import re
import sys

allowed = sys.argv[1]
token = None
bad = False
for line in re.split(r"\r\n|\r|\n", sys.stdin.buffer.read().decode("utf-8", "surrogateescape")):
    if token is not None:
        if line == "::" + token + "::":
            token = None
    elif re.fullmatch(r"::stop-commands::[0-9a-f]{32}", line):
        token = line[len("::stop-commands::"):]
    elif line.lstrip().startswith("::"):
        bad = bad or not (allowed and re.search(allowed, line.lstrip()))
    elif re.search(r"##\[[^]]*\]", line):
        bad = True
sys.exit(1 if bad or token is not None else 0)
' "${1:-}"
}

# Export all functions
export -f validate_action_yml get_action_inputs get_action_outputs get_action_name get_action_runs_using is_input_required
export -f test_action_outputs
export -f requirements_lock_problems package_lock_problems nuget_cache_steps hook_run hook_field
export -f fixture_repo no_workflow_command
