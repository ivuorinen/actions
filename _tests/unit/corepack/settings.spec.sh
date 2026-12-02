#!/usr/bin/env shellspec
# Corepack loads a .corepack.env from the checkout in every step that runs corepack or a pnpm or
# yarn shim, and the file can name the registry Corepack fetches a package manager from and turn
# off its signature check. Each step in which an action runs corepack or a shim itself sets
# COREPACK_ENV_FILE to 0, so Corepack reads no such file. The table lists those steps of the five
# actions that enable Corepack, one action's steps after another. A shim the repository's own
# code runs reads settings the repository chose, so steps that only run that code are not here.

Describe "Corepack settings from the checkout"
Parameters
eslint-lint "Enable Corepack"
eslint-lint "Install Package Manager"
eslint-lint "Install Dependencies"
eslint-lint "Ensure ESLint"
eslint-lint "Run ESLint Check"
eslint-lint "Run ESLint Fix"
npm-publish "Enable Corepack"
npm-publish "Install Package Manager"
npm-publish "Install Dependencies"
npm-semantic-release "Enable Corepack"
npm-semantic-release "Install Package Manager"
npm-semantic-release "Install Dependencies"
pr-lint "Enable Corepack"
pr-lint "Install Package Manager (Fallback)"
pr-lint "Install Node Dependencies"
prettier-lint "Enable Corepack"
prettier-lint "Install Package Manager"
prettier-lint "Install Dependencies"
prettier-lint "Install Prettier Plugins"
prettier-lint "Ensure Prettier"
prettier-lint "Run Prettier Check"
prettier-lint "Run Prettier Fix"
End

It "are ignored in $1's $2 step"
When call step_value "${PROJECT_ROOT}/$1" "$2" env.COREPACK_ENV_FILE
The output should equal "0"
End
End
