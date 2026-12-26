#!/bin/sh
# Delete the most recent release tag while origin does not have it. A tag on origin is
# published: callers may pin it, and a published release tag is never moved or deleted, so
# this refuses one, and fixing a published release takes a new release.
set -eu

SKIP_CONFIRM=false
for arg in "$@"; do
  case "$arg" in
  --yes) SKIP_CONFIRM=true ;;
  *)
    printf 'Usage: %s [--yes]\n' "$0" >&2
    exit 1
    ;;
  esac
done

# make runs this as sh _tools/release-undo.sh, and cd looks such a relative directory up in a
# CDPATH the caller exports and prints the one it finds, which $(...) would take in.
unset CDPATH
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=_tools/shared.sh
. "$SCRIPT_DIR/shared.sh"

require_git

# The release tags are vYYYY.MM.DD, fixed-width, so git's version sort orders them by date. The
# list is read before head takes its first line, so a git failure stops the script.
release_tags=$(git tag -l --sort=-version:refname 'v[0-9][0-9][0-9][0-9].[0-9][0-9].[0-9][0-9]')
latest_tag=$(printf '%s\n' "$release_tags" | head -n 1)

if [ -z "$latest_tag" ]; then
  msg_warn "No release tag found"
  exit 0
fi

tag_sha=$(git rev-list -n 1 "$latest_tag" | cut -c1-7)
msg_info "Most recent release tag: $latest_tag (points to $tag_sha)"

origin_state=0
tag_on_origin "$latest_tag" || origin_state=$?
case "$origin_state" in
0)
  msg_error "$latest_tag is on origin: a published release tag is never moved or deleted"
  printf 'Fix the release with a new one instead.\n' >&2
  exit 1
  ;;
2)
  msg_error "Could not ask origin whether $latest_tag is published; nothing was deleted"
  exit 1
  ;;
esac

msg_warn "$latest_tag is not on origin. This deletes it from this clone."
if [ "$SKIP_CONFIRM" = "false" ] && ! prompt_confirmation "Delete tag $latest_tag?"; then
  msg_error "Nothing was deleted"
  exit 1
fi

git tag -d "$latest_tag" >/dev/null
msg_done "Deleted tag $latest_tag"
