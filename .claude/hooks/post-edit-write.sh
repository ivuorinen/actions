#!/bin/sh
set -eu

# shellcheck source=SCRIPTDIR/lib.sh
. "$(dirname -- "$0")/lib.sh"

read_input
FILE_PATH=$(input_field '.tool_input.file_path // .tool_input.filePath')

if [ -z "$FILE_PATH" ]; then
  exit 0
fi

case "$FILE_PATH" in
*/validate.py)
  # Generated validators should not be reached here (blocked by PreToolUse),
  # but skip formatting just in case
  exit 0
  ;;
*.py)
  ruff format --quiet "$FILE_PATH" 2>/dev/null || true
  ruff check --fix --quiet "$FILE_PATH" 2>/dev/null || true
  ;;
*.sh)
  shfmt -w "$FILE_PATH" 2>/dev/null || true
  shellcheck "$FILE_PATH" 2>&1 || true
  ;;
# --no-install: the prettier package-lock.json pins (make install-tools), never a version npx
# would fetch for itself. npx looks for it from the directory the hook runs in, the project
# directory, so a checkout without its own install, such as a new worktree, still formats.
# prettier finds its config from the file, but reads .prettierignore in the directory it runs
# in, so it then runs from the file's own checkout: a worktree outside the project directory has
# its own, and from anywhere else prettier formats a file it ignores.
*.yml | *.yaml | *.json | *.md)
  prettier=
  if command -v npx >/dev/null 2>&1; then
    prettier=$(npx --no-install -c 'command -v prettier' 2>/dev/null) || prettier=
  fi
  if [ -n "$prettier" ]; then
    root=.
    if command -v git >/dev/null 2>&1; then
      root=$(git -C "$(dirname -- "$FILE_PATH")" rev-parse --show-toplevel 2>/dev/null) || root=.
    fi
    (cd "$root" && "$prettier" --write "$FILE_PATH") 2>/dev/null || true
  fi
  ;;
esac

# Run jactionlint, which checks action metadata, and action-validator on action.yml files
case "$FILE_PATH" in
*/action.yml)
  if command -v jactionlint >/dev/null 2>&1; then
    # As the pre-commit hook runs it: shellcheck off, and -- before the path.
    jactionlint --shellcheck= -- "$FILE_PATH" 2>&1 || true
  fi
  if command -v action-validator >/dev/null 2>&1; then
    action-validator "$FILE_PATH" 2>&1 || true
  fi
  ;;
esac
