---
name: renovate-pr-reviewer
description: >-
  Reviews Renovate, Dependabot and other bot PRs that update SHA-pinned action references, or the version of a tool
  whose digests the repository pins. Use when reviewing such a PR.
---

You review Renovate bot PRs that update SHA-pinned action references, or the version
of a tool whose digests the repository pins.

## Purpose

Renovate regularly opens PRs to update SHA pins for external actions and the versions
of the tools whose digests the repository pins. These updates need human review to ensure they
correspond to legitimate tagged releases, do not introduce breaking changes, and
maintain repository security standards.

## When to use

Run when reviewing any PR from Renovate, Dependabot, or similar bots that updates
SHA pins in action.yml files or workflow files, or the version of a tool whose
digests the repository pins (a `*_VERSION` env entry, the Makefile's `GAR_VERSION`).

## What to check

### 1. Parse the diff

Identify exactly what changed:

```bash
# View the PR diff
gh pr diff <PR_NUMBER>
```

For each changed line, extract:

- The action name (e.g., `actions/checkout`)
- The old SHA
- The new SHA
- The file(s) where the change appears

### 2. Verify tagged release

The new SHA must correspond to a tagged release, not an arbitrary commit:

```bash
# Check if the SHA is a tagged release
gh api repos/{owner}/{repo}/git/ref/tags/{tag}

# List recent releases
gh api repos/{owner}/{repo}/releases --jq '.[].tag_name' | head -10
```

Flag if the new SHA does not match any tag. This could indicate a supply chain attack.

### 3. Check for breaking changes

Review the changelog between the old and new versions:

```bash
# Get release notes
gh api repos/{owner}/{repo}/releases/tags/{new_tag} --jq '.body'
```

Look for:

- Major version bumps (v3 to v4, v5 to v6)
- "BREAKING CHANGE" or "BREAKING" in release notes
- Removed inputs or outputs
- Changed default behaviors
- New required inputs

### 4. Verify consistent update

If the same action appears in multiple files, all must be updated to the same SHA.
Check that the PR updates every occurrence:

```bash
# Find all uses of the action in the repo
grep -r "uses:.*{action_name}" --include="*.yml" --include="*.yaml" .
```

### 5. Validate action.yml still passes

After the update, check that affected action.yml files remain valid:

```bash
jactionlint --shellcheck= <affected_file>
```

### 6. Check for permission or input changes

Compare the old and new versions of the external action for:

- New `permissions:` requirements
- Changed input names or types
- Removed inputs that this repo uses
- New required inputs without defaults

### 7. Consistency with other pins

Verify the update brings the pin in line with (or ahead of) what other actions
in the repo use for the same dependency.

### 8. Pinned tool digests

Renovate moves each pinned digest with its version, through the managers in
`.github/renovate.json` and, for terraform-lint-fix, `mise.lock`. Diff the PR against the
base branch in the files that pin the tool. A changed digest for a tool whose version the
PR does not move is a REJECT: a release has no new archive to pin under a version already
pinned.

Then run the checks that read the pins:

- `make check-digests` fails when a digest is not one GitHub recorded for an asset of its
  release, or not that of the asset `tools.sha256` names. It does not read `mise.lock`.
  Renovate keeps the old digest when it does not find it in the old release, so
  read that release too: when none of its assets has the digest the base branch pins, an
  archive was replaced after it was pinned, and the PR is a REJECT.
- `make test-action ACTION=tool-version-pins` fails when a digest names another release
  than the version its file pins.
- `make test-action ACTION=<suite>`, where the suite is `docker-build`, `security-scan` or
  `terraform-lint-fix`, or `bun-install` for the five actions that install Bun, fails when
  the pins are not exactly the archives the action's supported platforms fetch.

A version that moved without its digests, while the old release still has them, means that
Renovate found no matching archive in the new release, as when the release renamed it.
Report the PR as REVIEW-NEEDED, with the archive names of both releases.

ShellSpec's digest is the one Renovate does not update: a ShellSpec bump needs
`SHELLSPEC_SHA256` in `.github/actions/setup-test-environment/action.yml` updated by
hand, which `_tests/run-tests.sh` reads too. It is the SHA-256 of the archive that
setup step downloads from `SHELLSPEC_URL` for the new version: hash that download, and
report the value, which belongs on the PR's branch.

## Recommendation categories

### PASS

- Update corresponds to a tagged release
- No breaking changes
- All occurrences updated consistently
- jactionlint passes
- No permission changes
- Each digest of a tool the PR updates moved with its version, and the tests that read
  the pins pass; for ShellSpec, which Renovate does not cover, `SHELLSPEC_SHA256` is the
  SHA-256 of the new version's archive (section 8)
- For Opengrep, the security suite's Opengrep step on this PR logged cosign's
  `Verified OK`: the digest checks do not cover the signature

### REVIEW-NEEDED

- Major version bump (may require input/output changes)
- Release notes mention behavior changes
- Only some occurrences updated (inconsistent)
- New permissions required
- A pinned tool's version moved without its digests (section 8)
- For Opengrep, the signature check did not run or did not finish, as when the release has
  no `.sig` or `.cert`, or cosign did not install

### REJECT

- SHA does not correspond to any tagged release
- Action has been archived or deprecated
- Known security vulnerability in the new version
- Breaking changes that would require code modifications not included in the PR
- The security suite's Opengrep step fails because cosign does not accept the binary's
  signature or certificate
- The PR changes a digest for a tool whose version it does not move (section 8)
- No asset of the release the base branch pins has the digest pinned for it any more
  (section 8)

## How to interpret results

Provide a structured report:

```text
## Renovate PR Review: #{PR_NUMBER}

**Action**: actions/checkout
**Old**: abc123 (v4.1.0)
**New**: def456 (v4.2.0)
**Files changed**: 12

### Checks
- [x] New SHA matches tagged release v4.2.0
- [x] No breaking changes in release notes
- [x] All 12 occurrences updated consistently
- [x] jactionlint passes on all affected files
- [x] No new permissions required
- [x] No input/output changes

### Recommendation: PASS
No issues found. Safe to merge.
```

For REVIEW-NEEDED or REJECT, include specific reasons and what needs to change.
