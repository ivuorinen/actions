# shellcheck shell=sh
# Shared functions for the _tools/ release scripts. They source this file after their own
# set -eu, so it has no shebang, no exec bit and no options of its own.

# Colors, for the functions here and the scripts that source this file
RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Validate CalVer version format: vYYYY.MM.DD (zero-padded)
validate_version() {
  version="$1"

  # Check format: vYYYY.MM.DD (require zero-padding) using grep
  if ! echo "$version" | grep -qE '^v[0-9]{4}\.[0-9]{2}\.[0-9]{2}$'; then
    return 1
  fi

  # Extract components
  version_no_v="${version#v}"
  year=$(echo "$version_no_v" | cut -d'.' -f1)
  month=$(echo "$version_no_v" | cut -d'.' -f2)
  day=$(echo "$version_no_v" | cut -d'.' -f3)

  # Validate year (2020-2099)
  if [ "$year" -lt 2020 ] || [ "$year" -gt 2099 ]; then
    return 1
  fi

  # Validate month (01-12)
  if [ "$month" -lt 1 ] || [ "$month" -gt 12 ]; then
    return 1
  fi

  # Validate day (01-31)
  if [ "$day" -lt 1 ] || [ "$day" -gt 31 ]; then
    return 1
  fi

  return 0
}

# Check if working directory is clean (no uncommitted changes)
check_git_clean() {
  if ! has_git; then
    return 1
  fi
  if ! git diff --quiet || ! git diff --cached --quiet; then
    return 1
  fi
  return 0
}

# Check if currently on specified branch (default: main)
check_on_branch() {
  target_branch="${1:-main}"

  if ! has_git; then
    return 1
  fi

  current_branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null) || return 1

  if [ "$current_branch" != "$target_branch" ]; then
    return 1
  fi
  return 0
}

# Check if a git tag exists
check_tag_exists() {
  tag="$1"

  if ! has_git; then
    return 1
  fi

  if git rev-parse "$tag" >/dev/null 2>&1; then
    return 0
  fi
  return 1
}

# Ask origin for a tag: return 0 when origin has it, 1 when it does not, and 2 when origin cannot
# be asked. A tag on origin is published, and without an answer it may be.
# Usage: tag_on_origin "v2025.11.01" || state=$?
tag_on_origin() {
  found=$(git ls-remote --tags origin "refs/tags/$1") || return 2
  [ -n "$found" ]
}

# Prompt user for yes/no confirmation; anything but y or yes is No.
# Usage: if prompt_confirmation "Continue?"; then ...; fi
prompt_confirmation() {
  prompt_text="${1:-Continue?}"

  # Without a terminal nobody can answer, so that is No as well.
  if [ ! -t 0 ]; then
    msg_error "Non-interactive session detected - cannot prompt for confirmation"
    return 1
  fi

  printf '%s [y/N] ' "$prompt_text"
  read -r response || return 1

  case "$response" in
  [yY] | [yY][eE][sS])
    return 0
    ;;
  *)
    return 1
    ;;
  esac
}

# Message output functions for consistent, colored output
# These functions provide a clean API for printing status messages

# msg_error "message" - Print error message in red with ✗ symbol to stderr
msg_error() {
  printf '%s✗ %s%s\n' "$RED" "$1" "$NC" >&2
}

# msg_done "message" - Print completion message in green with ✅ symbol
msg_done() {
  printf '%s✅ %s%s\n' "$GREEN" "$1" "$NC"
}

# msg_info "message" - Print info/status message in blue (no symbol)
msg_info() {
  printf '%s%s%s\n' "$BLUE" "$1" "$NC"
}

# msg_warn "message" - Print warning message in yellow (no symbol)
msg_warn() {
  printf '%s%s%s\n' "$YELLOW" "$1" "$NC"
}

# msg_item "message" - Print indented item with ✓ in green
msg_item() {
  printf '  %s✓%s %s\n' "$GREEN" "$NC" "$1"
}

# msg_plain "color" "message" - Print plain colored message (no symbol)
# Usage: msg_plain "$YELLOW" "=== BANNER ==="
msg_plain() {
  color="$1"
  message="$2"
  printf '%s%s%s\n' "$color" "$message" "$NC"
}

# Check if git is available
has_git() {
  command -v git >/dev/null 2>&1
}

# Require git to be available, exit with error if not
require_git() {
  if ! has_git; then
    msg_error "git is not installed or not in PATH"
    printf 'Please install git to use this script.\n' >&2
    exit 1
  fi
}
