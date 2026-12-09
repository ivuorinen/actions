---
name: release
description: Create a new CalVer release with validation checks
disable-model-invocation: true
---

# Release Workflow

Follow these steps to create a new CalVer release:

## 1. Pre-flight checks

Run the full validation pipeline:

```bash
make all
```

If any step fails, fix the issues before proceeding.

## 2. Check version references

Verify all action references are properly pinned: run `/pin-check`, then

```bash
make check-local-refs
```

## 3. Changelog and validation

Run `/changelog` and `/validate`, which every release needs, and fix what `/validate` reports before proceeding.

## 4. Confirm with user

Ask the user to confirm:

- The version number (defaults to `vYYYY.MM.DD` from today's date in UTC, the clock `new-release.yml` tags by)
- That HEAD is the commit to release
- That the tag is pushed once it is created: a pushed release tag is published and never moved or deleted

## 5. Prepare the release

```bash
make release-prep VERSION=vYYYY.MM.DD
```

Replace `vYYYY.MM.DD` with the confirmed version here and in the steps below. The preparation checks that HEAD is on
`main`, that the working tree is clean and that no tag has the version yet, then records HEAD in
`.release-prepared-sha`.

## 6. Create the release tag

```bash
make release-tag VERSION=vYYYY.MM.DD YES=1
```

`YES=1` passes on the confirmation from step 4; without a terminal the script refuses to run unconfirmed and creates
no tag. It also refuses when HEAD has moved since step 5, and when the clone or origin has a tag of the version.

## 7. Push the tag

```bash
git push origin vYYYY.MM.DD
```

Pushing the tag starts `release.yml`, which creates the GitHub release with generated notes and uploads the source
archive, its SHA-256 checksum and a software bill of materials (SBOM). If something is wrong before the push,
`make release-undo` deletes the newest local release tag; it refuses a tag that is on origin. That tag is this one only
while the clone has no later version tagged, so run it without `YES=1` and confirm only when the tag it names is
vYYYY.MM.DD; otherwise delete this tag with `git tag -d vYYYY.MM.DD`.

## 8. Verify

Show the user the pushed tag and the `release.yml` run (`gh run list --workflow release.yml --limit 1`).
