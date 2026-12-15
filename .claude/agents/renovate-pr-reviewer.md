---
name: renovate-pr-reviewer
description: >-
  Reviews Renovate, Dependabot and other bot PRs that update SHA-pinned action references, or the version of a tool
  whose digests the repository pins, and runs _tools/update-tool-digests.py on such a PR. Use when reviewing such a
  PR.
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

Renovate moves a tool's version but not the digests pinned for it, so the tests fail
until they move too. Renovate never changes a digest, or the version a pin records, so
first diff the PR against the base branch in the files `_tools/digest_pins.py` names.
A changed digest, or a changed record of a pin's version, for a tool whose version the
PR does not move is a REJECT: a release has no new archive to pin under a version
already pinned, and the script, which compares a pin with the release as it is now,
would pass an archive replaced since if the PR pinned it.

Then, on the PR's branch, run the script for each tool whose version the PR moves. A
tool's name is the first field of its `Tool` entry in
`_tools/digest_pins.py`, the entry whose versions name the one the PR moves; `--list`
stops at the first tool whose pins a bump left behind, so on such a branch it does not
list them all:

```bash
python3 _tools/update-tool-digests.py --verify TOOL...
```

`--verify` checks every digest the tools pin as it checks one that changes: the
downloaded archive has to hash to it, for a checksums file on GitHub, GitHub has to
record the same SHA-256 for the asset, and for a release that signs its assets, such as
Opengrep's, `cosign verify-blob` has to accept the archive as signed by the release's
workflow in a run of its own repository, so cosign has to be on `PATH`. Without
`--verify`, a digest the pin already holds for the version pinned is trusted, so one the
PR's branch already carries, with that version, would pass unchecked; for a new version it
is checked as a changed one is. It writes each new digest only after those checks pass.
Report what it wrote: it belongs on the PR's branch, in a commit the user asks for. A run that fails before writing writes nothing
for any tool it was given, so naming only the PR's tools keeps a problem with another
tool from blocking this PR; report such a problem separately. A run that fails while
writing names the files it wrote, each whole, and running it again finishes the
update.

The script checks the pins it finds, not which platforms an action fetches. Where an
action pins its archives in a `tools.sha256`, its tests check that it pins exactly the
archives its supported platforms fetch, each a SHA-256. Run them for each such action
whose pins the PR changes or the script rewrote: `make test-action ACTION=<suite>`,
where the suite is `docker-build`, `security-scan` or `terraform-lint-fix`, or
`bun-install` for the five actions that install Bun. The TFLint block names no
archive, so the script itself fails when the release lists no TFLint zip for a
platform terraform-lint-fix pins Terraform for, and its `--list`, which the
update-tool-digests suite runs, fails when the block repeats a digest or holds a number
of digests other than its `# Zips in the release:` comment records. Every other pin,
such as those of setup-test-environment, is one digest `_tools/digest_pins.py` names on
its own, and the script fails when it is missing.

It refuses a new digest while the version its pin records stays the same, since that
is an archive the release replaced or added after the version was pinned. Before
taking that error as the release's, compare the pin with the base branch's: when the
PR itself changed the pin, its digest or the version it records, the wrong digest is
the PR's. Set that pin back to the base branch's and run the script again, which then
checks the release.

An error showing the release is not one the pins may take is a REJECT: an archive that
does not hash to the release's digest, a digest GitHub records that the checksums file
does not give, an asset the checksums file names that GitHub records no digest for, an
archive replaced or added under a version the base branch pins, a version that is not
a release (a prerelease or build metadata), a signed release with no `.sig` or `.cert`
for the asset, or a signature cosign does not accept for a reason about the signature or
its certificate: an invalid signature, or an identity, issuer or workflow repository
that does not match. An error that it could not fetch a URL, or refused one (a redirect
to plain HTTP, more redirects than it follows), or that cosign is not on `PATH`, could
not start or did not answer in time, checked nothing, and so does one where cosign does
not accept the asset for a reason about reaching Sigstore, the reason the error ends
with: its TUF metadata or the Rekor log could not be fetched, as in
`getting rekor public keys` or `connection refused`. Run it again, and if it fails the
same way, the PR is REVIEW-NEEDED, with the error.

ShellSpec's digest is the one it does not update: a ShellSpec bump needs
`SHELLSPEC_SHA256` in `.github/actions/setup-test-environment/action.yml` updated by
hand, which `_tests/run-tests.sh` reads too. It is the SHA-256 of the archive that
setup step downloads from `SHELLSPEC_URL` for the new version: hash that download, and
report the value, which belongs on the PR's branch like the script's.

## Recommendation categories

### PASS

- Update corresponds to a tagged release
- No breaking changes
- All occurrences updated consistently
- jactionlint passes
- No permission changes
- Once what `_tools/update-tool-digests.py` wrote is committed, a second run with
  `--verify` for the PR's tools reports each one up to date, and the tool-pins suite
  of each action whose pins changed passes; for ShellSpec, which it does not cover,
  `SHELLSPEC_SHA256` is the SHA-256 of the new version's archive (section 8)

### REVIEW-NEEDED

- Major version bump (may require input/output changes)
- Release notes mention behavior changes
- Only some occurrences updated (inconsistent)
- New permissions required
- `_tools/update-tool-digests.py` could not fetch a release twice (section 8)

### REJECT

- SHA does not correspond to any tagged release
- Action has been archived or deprecated
- Known security vulnerability in the new version
- Breaking changes that would require code modifications not included in the PR
- `_tools/update-tool-digests.py` fails for one of the PR's tools with an error that
  shows the release is not one the pins may take (section 8), as when a downloaded
  archive does not hash to the digest the release publishes, a release replaces or
  adds an archive under a version the base branch pins, or cosign does not accept a
  signed release's archive for a reason about its signature or certificate
- The PR changes a digest, or the version a pin records, for a tool whose version it
  does not move (section 8)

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
