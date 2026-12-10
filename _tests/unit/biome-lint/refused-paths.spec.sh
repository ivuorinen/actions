#!/usr/bin/env shellspec
# Tests for biome-lint's Refuse Unsafe Paths in the Checkout step and the refused_paths.py it runs.
# Biome follows symlinks, so a link that leads out of the checkout would hand it a file elsewhere
# on the runner: the step refuses every link whose target is absolute or climbs with .., which
# Biome and the kernel can resolve to different places. git names a file as it is in some of its
# messages, so the step also refuses a name that could start a workflow command there. And Biome
# loads the files a configuration names, quoting one it cannot parse, so the step refuses a
# configuration that could name one outside the checkout. A directory the step cannot read could
# hide any of these, so it refuses that too. Each stops the run before Biome starts.

Describe "biome-lint paths refused in the checkout"
ACTION_DIR="${PROJECT_ROOT}/biome-lint"

before() {
  shellspec_setup_test_env "biome-lint-paths-$$"
  harness_reset
  outside=$(mktemp -d "${SHELLSPEC_TMPBASE}/outside.XXXXXX")
  printf '{"auth": "x"}\n' >"${outside}/config.json"
  printf 'one\n' >a.js
}
BeforeEach 'before'

after() {
  rm -rf "$outside"
  shellspec_cleanup_test_env "biome-lint-paths-$$"
  harness_reset
}
AfterEach 'after'

run_paths() {
  run_step "${ACTION_DIR}" "paths"
}

# link_refusal NAME: the error the step prints for the link NAME, already JSON-quoted.
link_refusal() {
  printf '::error::Biome could follow the symlink %s out of the checkout: its target is absolute or climbs with ..' "$1"
}

# name_refusal NAME: the error the step prints for the path NAME, already JSON-quoted.
name_refusal() {
  printf '::error::git could print the path %s as it is, where its name could start a workflow command' "$1"
}

Describe "symlinks"
# A link loop leads nowhere, so not out of the checkout either.
It "lets links whose targets stay under their own directory through, printing nothing"
mkdir -p dir/deeper
ln -s a.js same.js
ln -s dir dirlink
ln -s dirlink/. into.d
ln -s deeper dir/down
ln -s loop-b loop-a
ln -s loop-a loop-b
When call run_paths
The status should be success
The output should equal ""
End

It "refuses a link to a file outside the checkout, naming it"
ln -s "${outside}/config.json" leak.json
When call run_paths
The status should be failure
The output should equal "$(link_refusal '"leak.json"')"
Assert expect_output status failure
End

# The name of the file outside would be refused too, were the step to walk into the link.
It "refuses a link to a directory outside the checkout, without walking into it"
printf 'x\n' >"${outside}/a##[group]b.js"
ln -s "$outside" elsewhere
When call run_paths
The status should be failure
The output should equal "$(link_refusal '"elsewhere"')"
End

# Biome cancels a .. against the link's own path without resolving the names before it, so this
# link reads the outside directory although the kernel resolves it to one inside.
It "refuses a link that climbs with .., where Biome and the kernel disagree on where it leads"
mkdir -p a/b
ln -s a/b d
ln -s d/../../out vendor
When call run_paths
The status should be failure
The output should equal "$(link_refusal '"vendor"')"
End

It "refuses a link that climbs with .., even one that stays in the checkout"
mkdir -p docs
ln -s ../a.js docs/a.js
When call run_paths
The status should be failure
The output should equal "$(link_refusal '"docs/a.js"')"
End

It "refuses a link outside the checkout whose target does not exist yet"
ln -s "${outside}/missing.json" later.json
When call run_paths
The status should be failure
The output should equal "$(link_refusal '"later.json"')"
End

# The name is the error command's data, JSON-quoted and with its % escaped, whatever it holds. This
# link's name could also start a workflow command, so it is refused for that too.
It "keeps a link's name on each error's one line, where it starts no workflow command"
ln -s "${outside}/config.json" "$(printf 'a\n::warning::x ##[warning]y%%.json')"
When call run_paths
The status should be failure
The output should equal "$(lines "$(link_refusal '"a\n::warning::x ##[warning]y%25.json"')" \
  "$(name_refusal '"a\n::warning::x ##[warning]y%25.json"')")"
The output should satisfy no_workflow_command '^::error::(Biome could follow the symlink|git could print the path) '
End
End

# git prints a file's name as it is in some of its messages, such as a warning that its line endings
# will change, or the error for a file it cannot convert to the working-tree-encoding .gitattributes
# asks for.
Describe "file names"
Describe "that could start a workflow command"
Parameters
# what the name holds, the name as printf %b writes it, the name JSON-quoted as the error gives it
"##[" 'a##[group]b.js' '"a##[group]b.js"'
"a line feed" 'a\n::warning::x.js' '"a\n::warning::x.js"'
"a carriage return" 'a\r::warning::x.js' '"a\r::warning::x.js"'
"a :: start, at the top" '::warning::x.js' '"::warning::x.js"'
"a :: start after white space, at the top" ' \t::warning::x.js' '" \t::warning::x.js"'
"##[ and a %" 'a##[warning]50%.js' '"a##[warning]50%25.js"'
End

It "refuses a file whose name holds $1, naming it on its error's one line"
printf 'x\n' >"$(printf '%b' "$2")"
When call run_paths
The status should be failure
The output should equal "$(name_refusal "$3")"
The output should satisfy no_workflow_command '^::error::git could print the path '
Assert expect_output status failure
End
End

It "refuses a directory whose name holds ##[ once, not each file in it"
mkdir -p 'src##[group]'
printf 'x\n' >'src##[group]/a.js'
printf 'x\n' >'src##[group]/b.js'
When call run_paths
The status should be failure
The output should equal "$(name_refusal '"src##[group]"')"
End

# Biome opens a configuration by its name in a directory it can search but not list, so a
# directory the walk cannot list could hold one it never checked.
It "refuses a directory it cannot list"
Skip if "root lists any directory" running_as_root
mkdir hidden
chmod 0311 hidden
When call run_paths
The status should be failure
The output should equal '::error::biome-lint could not read the directory "hidden" to check the paths in it'
End

# A directory that can be listed but not searched hides what each name in it is, such as a link
# that climbs.
It "refuses a directory it can list but not search, on every Python"
Skip if "root searches any directory" running_as_root
mkdir opaque
ln -s ../.. opaque/up
When call with_mode 0644 opaque run_paths
The status should be failure
The output should equal '::error::biome-lint could not read the directory "opaque" to check the paths in it'
End

# A configuration name linked into a directory the runner cannot search, such as /root, is
# refused as a link out of the checkout; asking whether it names a directory must not fail the
# step, as Path.is_dir does on Python 3.12, printing the path outside the quoting.
It "refuses a configuration linked into a directory it cannot search, as a link"
Skip if "root searches any directory" running_as_root
mkdir "${outside}/locked"
ln -s "${outside}/locked/biome.json" biome.json
When call with_mode 0000 "${outside}/locked" run_paths
The status should be failure
The output should equal "$(link_refusal '"biome.json"')"
End

# The runner reads the log as UTF-8 whatever the locale. Under the C locale, python3 -X utf8=0
# gives file names ASCII's encoding, as a locale whose encoding is not UTF-8 gives them its own,
# in which the bytes of this no-break space are no white space.
It "reads a name as UTF-8, as the runner does, whatever encoding the locale gives file names"
printf 'x\n' >"$(printf '\302\240::warning::x.js')"
When run env LC_ALL=C python3 -I -X utf8=0 "${ACTION_DIR}/refused_paths.py"
The status should be failure
The output should equal "$(name_refusal '"\udcc2\udca0::warning::x.js"')"
End

# allowed_names: a file for each name the step lets through: :: below the top or inside a name,
# # and [ without ##[, a leading space, a %.
allowed_names() {
  local name
  mkdir -p dir
  for name in 'dir/::warning::x.js' 'a::b.js' 'a#[b].js' 'a##b.js' 'a[##].js' ' leading space.js' '%.js'; do
    printf 'x\n' >"$name"
  done
}

# git prints a path alone at the start of a line, so only a name at the top of the checkout can
# start one with ::; a name holding # or [ but not ##[ starts nothing.
It "lets names through that could start no workflow command, printing nothing"
allowed_names
When call run_paths
The status should be success
The output should equal ""
End

# rewrite TEXT: put TEXT, as printf %b writes it, in each file git tracks.
rewrite() {
  local name
  while IFS= read -r -d '' name; do printf '%b' "$1" >"$name"; done < <(git ls-files -z)
}

# git_messages: what git prints of each file in a repository of the checkout, in three messages
# that name a file as it is: the files a checkout would overwrite, each on a line of its own after
# a tab; a warning that a file's line endings will change; and the error for a file git cannot
# convert to the working-tree-encoding .gitattributes asks for.
git_messages() {
  fixture_repo
  git add -A && git commit -q -m base
  git checkout -q -b other && rewrite 'y\n' && git commit -q -am other && git checkout -q -
  rewrite '\377\n'
  git checkout other 2>&1 || true
  printf '* text eol=crlf\n' >.gitattributes
  git add -u . 2>&1
  printf '* working-tree-encoding=UTF-16\n' >.gitattributes
  git ls-files -z | xargs -0 rm -f --
  git checkout -- . 2>&1
}

# This checks the step's reading of git against the git that runs the tests.
It "lets through only names that start no workflow command where git prints them"
allowed_names
When call git_messages
The output should include "$(printf '\tdir/::warning::x.js')"
The output should include "in the working copy of ' leading space.js', LF will be replaced by CRLF"
The output should include "failed to encode 'a##b.js' from UTF-8 to UTF-16"
The output should satisfy no_workflow_command
End
End

# Biome loads the files a configuration's extends, plugins and overrides' plugins name, and reads
# the ignore files of the directory its vcs.root names; its diagnostics quote a file it cannot
# parse. It loads the file an extends entry names as a configuration too, whatever its name.
Describe "Biome configurations"
# config_refusal FILE ENTRY: the error the step prints for the entry ENTRY of the configuration
# FILE, both as the error gives them.
config_refusal() {
  printf '::error::The Biome configuration %s could load a file outside the checkout: %s' "$1" "$2"
}

# unchecked_refusal FILE: the error the step prints for the configuration FILE, as the error gives
# it, when it cannot check it.
unchecked_refusal() {
  printf '::error::The Biome configuration %s cannot be checked: %s' "$1" \
    'it cannot be read, does not parse as JSON with each key once, holds a \u escape, or has extends, plugins, overrides or vcs in a shape Biome rejects'
}

Describe "that could load a file outside the checkout"
Parameters
# the configuration file, its text, the entry refused as the error gives it
biome.json '{"extends": ["../config.json"]}' 'extends "../config.json"'
biome.json '{"extends": ["/proc/self/environ"]}' 'extends "/proc/self/environ"'
biome.json '{"extends": ["zzpkg"]}' 'extends "zzpkg"'
biome.json '{"extends": ["./a/../../config.json"]}' 'extends "./a/../../config.json"'
biome.json '{"plugins": ["../p.grit"]}' 'plugins "../p.grit"'
biome.json '{"plugins": ["rules/p.grit"]}' 'plugins "rules/p.grit"'
biome.json '{"plugins": [{"path": "/tmp/p.js", "includes": ["**"]}]}' 'plugins "/tmp/p.js"'
biome.json '{"overrides": [{"includes": ["**"], "plugins": ["../p.js"]}]}' 'overrides.plugins "../p.js"'
biome.json '{"vcs": {"root": "../out"}}' 'vcs.root "../out"'
biome.json '{"vcs": {"root": "/etc"}}' 'vcs.root "/etc"'
biome.json '{"vcs": {"root": "C:\\out"}}' 'vcs.root "C:\\out"'
biome.json '{"vcs": {"root": "C:out"}}' 'vcs.root "C:out"'
biome.json '{"vcs": {"root": "\\\\srv\\share"}}' 'vcs.root "\\\\srv\\share"'
biome.json '{"vcs": {"root": "..\\out"}}' 'vcs.root "..\\out"'
.biome.json '{"extends": ["../config.json"]}' 'extends "../config.json"'
biome.jsonc '{"extends": ["../config.json"],} // ./' 'extends "../config.json"'
.biome.jsonc '{/* ./ */ "plugins": ["./..\\p.grit"]}' 'plugins "./..\\p.grit"'
sub/biome.json '{"root": false, "extends": ["../../config.json"]}' 'extends "../../config.json"'
.hidden/biome.json '{"root": false, "vcs": {"root": "../.."}}' 'vcs.root "../.."'
node_modules/pkg/biome.json '{"root": false, "extends": ["zzpkg"]}' 'extends "zzpkg"'
sub/biome.json '{"root": false, "extends": ["//"]}' 'extends "//"'
End

It "refuses $1 holding $3, naming both on its error's one line"
mkdir -p "$(dirname "$1")"
printf '%s\n' "$2" >"$1"
When call run_paths
The status should be failure
The output should equal "$(config_refusal "\"$1\"" "$3")"
End
End

It "names each entry it refuses in a configuration, on an error of its own"
printf '%s\n' '{"extends": ["./base.json", "../a.json"], "plugins": ["./p.grit", "../b.grit"], "vcs": {"root": "../c"}}' \
  >biome.json
printf '%s\n' '{}' >base.json
When call run_paths
The status should be failure
The output should equal "$(lines "$(config_refusal '"biome.json"' 'extends "../a.json"')" \
  "$(config_refusal '"biome.json"' 'plugins "../b.grit"')" "$(config_refusal '"biome.json"' 'vcs.root "../c"')")"
Assert expect_output status failure
End

# The entry's value is the error command's data, JSON-quoted and with its % escaped, whatever it
# holds.
It "keeps an entry on its error's one line, where it starts no workflow command"
printf '%s\n' '{"extends": ["../\n::warning::x ##[warning]y%"]}' >biome.json
When call run_paths
The status should be failure
The output should equal "$(config_refusal '"biome.json"' 'extends "../\n::warning::x ##[warning]y%25"')"
The output should satisfy no_workflow_command '^::error::The Biome configuration '
End

Describe "that cannot be checked"
Parameters
# the text of biome.json, what keeps the step from checking it
'{"extends": ["./a.json"], "extends": ["../b.json"]}' "a repeated key"
'{"vcs": {"root": "../out", "root": "."}}' "a repeated key in an object inside it"
'{"extends": ["./a.json"]} // a comment' "a comment, which only a .jsonc may hold"
'{"extends": ' "JSON that does not parse"
'["./a.json"]' "JSON that is no object"
'{"extends": "./a.json"}' "an extends that is neither // nor a list"
'{"plugins": "./p.grit"}' "plugins that are no list"
'{"overrides": [["./p.grit"]]}' "an override that is no object"
'{"vcs": "../out"}' "a vcs that is no object"
'{"extends": [5]}' "an extends entry that is no string"
'{"plugins": [5]}' "a plugin that is neither a string nor an object"
'{"plugins": [{"includes": ["**"]}]}' "a plugin object with no path"
'{"vcs": {"root": 5}}' "a vcs.root that is no string"
'{"extends": ["./a\u0000b.json"]}' "a \u escape, here of a NUL"
'{"vcs": {"root": "\\\u0000"}}' "a \u escape after an escaped backslash"
'{"ext\udcffends": ["../config.json"]}' "a lone surrogate escape in a key, which Biome drops and Python keeps"
'{"vcs": {"root": ".\ud800."}}' "a lone surrogate escape in a value, which Biome drops and Python keeps"
End

It "refuses a configuration holding $2, as what it loads cannot be checked"
printf '%s\n' "$1" >biome.json
When call run_paths
The status should be failure
The output should equal "$(unchecked_refusal '"biome.json"')"
End
End

# Biome drops both escapes of a surrogate pair, so this extends names ./../x.json, where Python reads
# the pair as one character in a name inside the checkout.
It "refuses a configuration holding an escaped surrogate pair, as what it loads cannot be checked"
mkdir -p '.😀.'
printf '%s\n' '{}' >'.😀./x.json'
printf '{"extends": ["./.\\ud83d\\ude00./x.json"]}\n' >biome.json
When call run_paths
The status should be failure
The output should equal "$(unchecked_refusal '"biome.json"')"
End

# Each string or comment that never ends runs to the end of the text, where trying each again from
# every later position would take minutes for these files and grow with the square of a length.
Describe "whose strings or comments never end"
Parameters
# what never ends, a Python expression for the text of biome.jsonc
comments '"{" + "/* " * 50000'
strings '"{" + (chr(34) + chr(92)) * 30000'
End

It "reads a .jsonc whose $1 never end in time that grows with its length alone"
python3 -c "open('biome.jsonc', 'w').write($2)"
When run command timeout 20 python3 -I "${ACTION_DIR}/refused_paths.py"
The status should be failure
The output should equal "$(unchecked_refusal '"biome.jsonc"')"
End
End

It "refuses a configuration that is not UTF-8"
printf '{"extends": ["./a\377.json"]}\n' >biome.json
When call run_paths
The status should be failure
The output should equal "$(unchecked_refusal '"biome.json"')"
End

It "refuses a configuration nested too deep to read"
python3 -c 'print("[" * 100000 + "]" * 100000)' >biome.json
When call run_paths
The status should be failure
The output should equal "$(unchecked_refusal '"biome.json"')"
End

It "refuses a configuration that is a link to nothing"
ln -s missing.json biome.json
When call run_paths
The status should be failure
The output should equal "$(unchecked_refusal '"biome.json"')"
Assert expect_output status failure
End

# A configuration that is a link the step refuses is not read: the link could lead anywhere.
It "refuses a configuration that is a link out of the checkout as a link, without reading it"
printf '%s\n' '{"extends": ["../config.json"]}' >"${outside}/biome.json"
ln -s "${outside}/biome.json" biome.json
When call run_paths
The status should be failure
The output should equal "$(link_refusal '"biome.json"')"
End

It "reads a configuration through a link that stays inside the checkout"
mkdir -p conf
printf '%s\n' '{"extends": ["../config.json"]}' >conf/settings.txt
ln -s conf/settings.txt biome.json
When call run_paths
The status should be failure
The output should equal "$(config_refusal '"biome.json"' 'extends "../config.json"')"
End

Describe "that an extends entry names"
Parameters
# the file biome.json extends, its text, the entry refused as the error gives it
shared.json '{"extends": ["../config.json"]}' 'extends "../config.json"'
shared.json '{"extends": ["zzpkg"]}' 'extends "zzpkg"'
cfg/base.jsonc '{"plugins": ["../../p.grit"],} // a comment' 'plugins "../../p.grit"'
base '/* a name with no extension reads as .jsonc */ {"vcs": {"root": "../out"}}' 'vcs.root "../out"'
End

It "checks $1, whatever its name, as a configuration, naming it on the error for $3"
mkdir -p "$(dirname "$1")"
printf '%s\n' "{\"extends\": [\"./$1\"]}" >biome.json
printf '%s\n' "$2" >"$1"
When call run_paths
The status should be failure
The output should equal "$(config_refusal "\"$1\"" "$3")"
End
End

# Biome resolves an extended file's ./ entries from that file's own directory.
It "follows a chain of extends, resolving each file's entries from its own directory"
mkdir -p sub
printf '%s\n' '{"extends": ["./a.json"]}' >biome.json
printf '%s\n' '{"extends": ["./sub/b.json"]}' >a.json
printf '%s\n' '{"extends": ["./c.json"]}' >sub/b.json
printf '%s\n' '{"extends": ["../../config.json"]}' >sub/c.json
printf '%s\n' '{}' >c.json
When call run_paths
The status should be failure
The output should equal "$(config_refusal '"sub/c.json"' 'extends "../../config.json"')"
End

# Biome resolves an extended file that is a link to its target, and that file's entries from the
# target's directory.
It "resolves the entries of an extended file that is a link from its target's directory"
mkdir -p sub/deeper
printf '%s\n' '{"extends": ["./sub/link.cfg"]}' >biome.json
printf '%s\n' '{"extends": ["./y.cfg"]}' >sub/deeper/real.cfg
ln -s deeper/real.cfg sub/link.cfg
printf '%s\n' '{}' >sub/y.cfg
printf '%s\n' '{"extends": ["../config.json"]}' >sub/deeper/y.cfg
When call run_paths
The status should be failure
The output should equal "$(config_refusal '"sub/deeper/y.cfg"' 'extends "../config.json"')"
End

# Biome resolves the entries of a configuration it finds from the directory it finds it in, a link
# or not.
It "resolves the entries of a configuration that is a link from the link's own directory"
mkdir -p conf
printf '%s\n' '{"extends": ["./x.cfg"]}' >conf/settings.txt
ln -s conf/settings.txt biome.json
printf '%s\n' '{"extends": ["../config.json"]}' >x.cfg
printf '%s\n' '{}' >conf/x.cfg
When call run_paths
The status should be failure
The output should equal "$(config_refusal '"x.cfg"' 'extends "../config.json"')"
End

# What the link leads to would be refused too, were the step to read it.
It "refuses an extends entry naming a link out of the checkout, without reading what it leads to"
printf '%s\n' '{"extends": ["../zz"]}' >"${outside}/x.json"
ln -s "${outside}/x.json" leak.json
printf '%s\n' '{"extends": ["./leak.json"]}' >biome.json
When call run_paths
The status should be failure
The output should equal "$(lines "$(link_refusal '"leak.json"')" "$(config_refusal '"biome.json"' 'extends "./leak.json"')")"
End

It "refuses an extended file that is missing, as what it loads cannot be checked"
printf '%s\n' '{"extends": ["./missing.json"]}' >biome.json
When call run_paths
The status should be failure
The output should equal "$(unchecked_refusal '"missing.json"')"
End

# Biome reads a file whose name ends in .json as JSON, which holds no comment.
It "refuses an extended file whose name ends in .json and that holds a comment"
printf '%s\n' '{"extends": ["./shared.json"]}' >biome.json
printf '%s\n' '{} // a comment' >shared.json
When call run_paths
The status should be failure
The output should equal "$(unchecked_refusal '"shared.json"')"
End

It "follows an extends loop once, naming each entry it refuses once"
printf '%s\n' '{"extends": ["./shared.json", "./shared.json", "../a", "../a"]}' >biome.json
printf '%s\n' '{"extends": ["./biome.json"], "plugins": ["../b.grit"]}' >shared.json
When call run_paths
The status should be failure
The output should equal "$(lines "$(config_refusal '"biome.json"' 'extends "../a"')" \
  "$(config_refusal '"shared.json"' 'plugins "../b.grit"')")"
End

# "//" is the root configuration when it is extends' whole value, as a nested configuration names
# it; in a list, Biome resolves it as a path from the root of the file system, which the refusals
# above cover. A byte order mark, and, unless a file's name ends in .json, comments and trailing
# commas, are read as Biome reads them, and a // or a ../ inside a string or a comment is neither.
# A colon in a name is no drive, a key whose value is null is as if it were absent, a character
# written as it is is no \u escape, nor is a u after an escaped backslash, and a directory named
# biome.json is no configuration.
It "lets configurations through whose entries stay inside the checkout, printing nothing"
mkdir -p sub/deeper/a .hidden node_modules/pkg dir/biome.json cfg
printf '%s%s\n' '{"extends": ["./base.json", "./a:b.json"], "plugins": ["./rules/a.grit", {"path": "./rules/b.js", "includes": ["src/**"]}], ' \
  '"overrides": [{"includes": ["**"], "plugins": ["./rules/c.grit"]}], "vcs": {"root": "."}}' >biome.json
printf '\357\273\277%s\n' '{"extends": ["./cfg/more"]}' >base.json
printf '%s\n' '{"plugins": ["./rules/d.grit",], /* ../ */ "vcs": {"root": "src"}} // ../' >cfg/more
printf '%s\n' '{"extends": "//", "$schema": "./\\u😀.json"}' >a:b.json
printf '%s\n' '{"root": false, "extends": "//"}' >sub/biome.json
printf '%s\n' '{"root": false, "extends": ["./local.json"], "vcs": {"root": "deeper"}}' >.hidden/.biome.json
printf '%s\n' '{}' >.hidden/local.json
printf '\357\273\277%s\n' '{"extends": null, "plugins": null, "overrides": null, "vcs": null}' >node_modules/pkg/biome.json
printf '%b' '// "extends": ["../x"]\n{\n  /* ../ */ "extends": ["./a//b.json",], // ../\n  "vcs": {"root": "sub",},\n}\n' \
  >sub/deeper/.biome.jsonc
printf '%s\n' '{}' >sub/deeper/a/b.json
When call run_paths
The status should be success
The output should equal ""
End
End

# The runner applies a problem matcher to every later line that is not a workflow command, fenced
# ones included, and setup-node adds three; a diagnostic naming a file could match one.
It "removes setup-node's problem matchers in the step right after setting up Node.js"
matchers_step() {
  yq -r '.runs.steps[].name' "${ACTION_DIR}/action.yml" | grep -x -A1 'Setup Node.js' | tail -n 1
  sh -c "$(step_value "$ACTION_DIR" "Remove setup-node's Problem Matchers" run)"
}
When call matchers_step
The output should equal "$(printf '%s\n' "Remove setup-node's Problem Matchers" '::remove-matcher owner=tsc::' \
  '::remove-matcher owner=eslint-stylish::' '::remove-matcher owner=eslint-compact::')"
End

It "runs before Biome is installed, and gives the action's status when it stops the run"
When call yq -r '.runs.steps[] | select(.id == "paths" or .id == "install-biome") | .id' "${ACTION_DIR}/action.yml"
The output should equal "$(printf 'paths\ninstall-biome')"
The contents of file "${ACTION_DIR}/action.yml" should include '|| steps.paths.outputs.status }}'
End
End
