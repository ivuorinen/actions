#!/bin/sh
# Release script: creates one CalVer release tag (Renovate updates action references)
set -eu

# Parse arguments
VERSION=""
DRY_RUN=false
SKIP_CONFIRM=false
PREP_ONLY=false
TAG_ONLY=false

while [ $# -gt 0 ]; do
  case "$1" in
  --dry-run)
    DRY_RUN=true
    shift
    ;;
  --yes | --no-confirm)
    SKIP_CONFIRM=true
    shift
    ;;
  --prep-only)
    PREP_ONLY=true
    shift
    ;;
  --tag-only)
    TAG_ONLY=true
    shift
    ;;
  --help | -h)
    printf 'Usage: %s [OPTIONS] VERSION\n' "$0"
    printf '\n'
    printf 'Options:\n'
    printf '  --dry-run        Show what would happen without making changes\n'
    printf '  --yes            Skip confirmation prompt\n'
    printf '  --no-confirm     Alias for --yes\n'
    printf '  --prep-only      Pre-flight prep only (no tag)\n'
    printf '  --tag-only       Only create the tag (assumes prep done)\n'
    printf '  --help, -h       Show this help message\n'
    printf '\n'
    printf 'Examples:\n'
    printf '  %s v2025.11.01\n' "$0"
    printf '  %s --dry-run v2025.11.01\n' "$0"
    printf '  %s --yes v2025.11.01\n' "$0"
    exit 0
    ;;
  -*)
    printf 'Unknown option: %s\n' "$1" >&2
    printf 'Use --help for usage information\n' >&2
    exit 1
    ;;
  *)
    VERSION="$1"
    shift
    ;;
  esac
done

# Source shared utilities. make runs this as sh _tools/release.sh, and cd looks such a relative
# directory up in a CDPATH the caller exports and prints the one it finds, which $(...) would
# take in.
unset CDPATH
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=_tools/shared.sh
. "$SCRIPT_DIR/shared.sh"

if [ -z "$VERSION" ]; then
  msg_error "VERSION argument required"
  printf 'Usage: %s [OPTIONS] VERSION\n' "$0" >&2
  printf 'Use --help for more information\n' >&2
  exit 1
fi

# Validate version format
if ! validate_version "$VERSION"; then
  msg_error "Invalid version format: $VERSION"
  printf 'Expected: vYYYY.MM.DD with zero-padded month/day (e.g., v2025.10.18, v2025.01.05)\n' >&2
  printf 'Invalid: v2025.1.5 (must be zero-padded)\n' >&2
  exit 1
fi

# Show dry-run banner if applicable
if [ "$DRY_RUN" = "true" ]; then
  msg_plain "$YELLOW" "=== DRY RUN MODE ==="
  printf 'No changes will be made to git repository\n'
  printf '\n'
fi

require_git

# Pre-flight checks. --tag-only skips the branch and clean-tree checks, which the preparation
# ran on the HEAD it recorded, but not the tag checks: origin may have tagged the version since,
# and the preparation records no version.
msg_info "Running pre-flight checks..."
msg_item "git is available"
if [ "$TAG_ONLY" = "false" ]; then
  # Check if on main branch
  if ! check_on_branch "main"; then
    current_branch=$(git rev-parse --abbrev-ref HEAD)
    msg_error "Not on main branch (currently on: $current_branch)"
    if [ "$DRY_RUN" = "false" ]; then
      exit 1
    fi
  else
    msg_item "On main branch"
  fi

  # Check if working directory is clean
  if ! check_git_clean; then
    msg_error "Working directory has uncommitted changes"
    if [ "$DRY_RUN" = "false" ]; then
      printf 'Please commit or stash changes before creating a release\n' >&2
      exit 1
    fi
  else
    msg_item "Working directory is clean"
  fi
fi

# A release takes a version no tag has yet, in this clone
if check_tag_exists "$VERSION"; then
  msg_error "Tag $VERSION already exists"
  if [ "$DRY_RUN" = "false" ]; then
    printf 'Use another version: a published release tag is never moved. While it is the newest\n' >&2
    printf 'release tag and not on origin, make release-undo deletes it.\n' >&2
    exit 1
  fi
else
  msg_item "Tag $VERSION does not exist"
fi

# nor on origin, where new-release.yml tags too: a clone may not have fetched that tag yet
origin_state=0
tag_on_origin "$VERSION" || origin_state=$?
case "$origin_state" in
0)
  msg_error "Tag $VERSION is already on origin"
  if [ "$DRY_RUN" = "false" ]; then
    printf 'Use another version: a published release tag is never moved.\n' >&2
    exit 1
  fi
  ;;
1)
  msg_item "Tag $VERSION is not on origin"
  ;;
*)
  msg_error "Could not ask origin whether it has tag $VERSION"
  if [ "$DRY_RUN" = "false" ]; then
    exit 1
  fi
  ;;
esac
printf '\n'

# Get current commit SHA
current_sha=$(git rev-parse HEAD)
printf 'Current HEAD: %s%s%s\n' "$GREEN" "$current_sha" "$NC"
printf '\n'

# Confirm before a run that creates the tag, unless --yes says it was confirmed. Any answer but
# yes, and a run without a terminal, fails the run, so no caller reads a cancelled release as made.
if [ "$DRY_RUN" = "false" ] && [ "$PREP_ONLY" = "false" ] && [ "$SKIP_CONFIRM" = "false" ]; then
  if ! prompt_confirmation "Proceed with release $VERSION?"; then
    msg_error "Release cancelled; no tag was created"
    exit 1
  fi
  printf '\n'
fi

# Skip prep if --tag-only
if [ "$TAG_ONLY" = "true" ]; then
  msg_info "Skipping preparation (--tag-only mode)"
  # Verify HEAD matches the SHA from prep phase
  sha_file=".release-prepared-sha"
  if [ -f "$sha_file" ]; then
    prepared_sha=$(cat "$sha_file")
    if [ "$current_sha" != "$prepared_sha" ]; then
      msg_error "HEAD ($current_sha) does not match prepared SHA ($prepared_sha)"
      printf 'HEAD has moved since --prep-only. Aborting.\n' >&2
      exit 1
    fi
    msg_item "SHA verified: HEAD matches prepared SHA"
  else
    msg_warn "No $sha_file found - cannot verify HEAD matches prep phase"
  fi
  printf '\n'
else
  msg_info "Skipping SHA reference updates (handled by Renovate)"
fi

# Exit early if --prep-only
if [ "$PREP_ONLY" = "true" ]; then
  # Write current SHA so --tag-only can verify it later
  printf '%s\n' "$current_sha" >".release-prepared-sha"
  msg_item "Wrote prepared SHA to .release-prepared-sha"
  printf '\n'
  msg_done "Preparation complete (--prep-only mode)"
  msg_warn "Run with --tag-only to create the tag"
  exit 0
fi

# Create the release tag
printf '\n'
msg_info "Creating tag..."

# Create the release tag only, with no floating minor/major tags. GitHub does not lock it,
# so it stays put by policy alone.
if [ "$DRY_RUN" = "true" ]; then
  msg_warn "[DRY RUN] Would create tag: $VERSION"
else
  # On the commit the checks and the output name, which HEAD may have left during the prompt
  git tag -a "$VERSION" -m "Release $VERSION" "$current_sha"
  msg_item "Created tag: $VERSION"
  # Clean up prepared SHA file if it exists
  rm -f ".release-prepared-sha"
fi

printf '\n'
if [ "$DRY_RUN" = "true" ]; then
  msg_done "Dry run complete - no changes made"
  printf '\n'
  msg_info "Would have created release $VERSION"
else
  msg_done "Release $VERSION created successfully"
fi
printf '\n'
msg_plain "$YELLOW" "Tag points to: $current_sha"
printf '\n'

# Next steps
if [ "$DRY_RUN" = "false" ]; then
  msg_warn "Next steps:"
  printf '  1. Review the commit the tag points to: git show %s\n' "$VERSION"
  printf '  2. Verify CI status: gh run list --limit 5\n'
  printf '  3. Push tag: git push origin %s\n' "$VERSION"
  printf '  4. GitHub release is created automatically by release.yml workflow\n'
  printf '\n'
  msg_info "If something went wrong:"
  printf '  Before the push, make release-undo deletes the newest release tag: confirm it only when\n'
  printf '  it names %s. A pushed tag stays: a new release fixes it.\n' "$VERSION"
else
  msg_warn "To execute this release:"
  printf '  Run without --dry-run flag\n'
fi
