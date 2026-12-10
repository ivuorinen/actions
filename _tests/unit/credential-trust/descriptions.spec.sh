#!/usr/bin/env shellspec
# A credential input of an action that runs the repository's code in the same job says so, and
# that the action, or the mode that uses the credential, such as fix mode, should run only on refs
# whose code the caller trusts: that code can read the credential from the step that holds it, or
# from a process it leaves running. Two actions say it their own way and are not listed: pr-lint's
# token, which MegaLinter holds while it runs the repository's PRE_COMMANDS, says to give it no
# more access than that code may have, and compress-images' token, which reaches the hooks an
# earlier step set up, says to run the action only after steps whose git setup you trust.

Describe "credential inputs of actions that run the repository's code"
Parameters
ansible-lint-fix token
biome-lint token
eslint-lint token
pre-commit token
prettier-lint token
python-lint-fix token
terraform-lint-fix token
csharp-publish token
npm-publish npm_token
npm-semantic-release npm_token
npm-semantic-release github_token
End

It "$1 $2 says to run it only on refs whose code you trust"
When call yq -r ".inputs.$2.description" "${PROJECT_ROOT}/$1/action.yml"
The output should include "The repository's code"
The output should include " only on refs whose code you trust."
End
End
