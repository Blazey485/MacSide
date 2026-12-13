# Updates and releases

[← README](../README.md) · [All docs](README.md)

MacSide can update itself, or you can update it from a terminal. Both paths are
safe to run offline.

---

## Contents

| | Contents |
|---|---|
| 🔄 | [Updating from the app (recommended for App users)](#updating-from-the-app-recommended-for-app-users) |
| 🖥️ | [Updating from a terminal (Developers / ZIP workflow)](#updating-from-a-terminal-developers--zip-workflow) |
| ⚙️ | [Environment overrides (advanced)](#environment-overrides-advanced) |
| 📦 | [What a release contains (current)](#what-a-release-contains-current) |
| 🏗️ | [Building a release (CI)](#building-a-release-ci) |
| ✍️ | [Signed distribution](#signed-distribution) |

---

## Updating from the app (recommended for App users)

The **Updates** tab checks GitHub for a newer release and can install updates.

- **Check for updates** fetches release info only (no download) and shows the installed and latest versions, a status line (up to date / update available / checking / installing / error), and a release-notes summary. **Install update** downloads `MacSide.zip` from that exact release and applies it.
- Verification is checksum-based and fail-closed: the release's `SHA256SUMS` manifest is required, and the downloaded ZIP must match its manifest hash before anything is extracted or installed. A mismatch (or a missing manifest) refuses the update and leaves the current install untouched. Releases are unsigned community builds, so there is no Developer ID / Team ID check.
- Turn on **Update automatically when MacSide opens** and MacSide does the same thing on its own at launch: it checks GitHub and, if a new version exists, downloads and installs it automatically after the checksum check, then prompts you to restart to finish updating the app shell.
- Offline machines, GitHub rate limits, and API errors are reported as readable messages in the Updates tab (and the update log); nothing is downloaded or applied in those cases.
- State lives outside the app bundle (`~/Library/Application Support/MacSide/state`), so tokens and device approvals survive updates.

---

## Updating from a terminal (Developers / ZIP workflow)

Manual update script:

```bash
zsh scripts/update.sh
```

Or double-click `update.command`.

Behavior (high level):

- A clean Git checkout fast-forwards with `git pull --ff-only`.
- A ZIP install checks the ETag and downloads `MacSide.zip`.
- ZIP entries that are symlinks or try path traversal are rejected.
- The ZIP install is fail-closed on checksums: the `SHA256SUMS` manifest next to the ZIP is required, the ZIP's own hash must match its manifest entry before extraction, and every file the manifest lists must match the extracted copy. A mismatch refuses the update before anything is replaced.
- `.state/` and app state (`~/Library/Application Support/MacSide/state`) are preserved.
- Runtime files, scripts, and docs are replaced as appropriate.

An offline/network failure during check should not crash your setup; the updater reports errors and avoids replacing files on failure.

---

## Environment overrides (advanced)

- `MACSIDE_UPDATE_API`
- `MACSIDE_RELEASE_URL`
- `MACSIDE_MANIFEST_URL` — HTTPS SHA-256 manifest (defaults to the release's `SHA256SUMS` asset; required for installs)
- `MACSIDE_TOKEN`, `MACSIDE_PORT`, `MACSIDE_STATE_DIR`
- `MACSIDE_SKIP_APP_BUILD` (also accepts `MACSIDE_SKIP_LAUNCHER_BUILD`)

---

## What a release contains (current)

Tagged releases typically publish:

- **MacSide.dmg** — drag-to-Applications app (recommended for most users).
- **MacSide.zip** — app bundle plus full runtime/scripts/docs layout (scriptable/advanced).
- **SHA256SUMS** — checksums for verifying downloads (when provided).

Verify downloads with `SHA256SUMS` when available. `curl` downloads help avoid some browser quarantine behavior; if macOS blocks a browser download, use **Open** via right-click or remove quarantine once as described in Quick start.

---

## Building a release (CI)

The `Release` workflow runs on `v*` tags (`release.yml`, `macos-latest`):
`scripts/build-app.sh`, then `scripts/make-release.sh MacSide.zip` +
`scripts/make-dmg.sh MacSide.dmg`, appends DMG to `SHA256SUMS`, refuses to
publish if `MacSide.zip`, `MacSide.dmg`, or `SHA256SUMS` are missing, then
`gh release` uploads the three artifacts. No signing gate: releases are
unsigned and updaters verify the `SHA256SUMS` checksums instead.

- **Fresh clone builds work.** `MacSide.app/` is git-ignored; `build-app.sh`
  creates `MacSide.app/Contents/Info.plist` before editing keys. A release that
  failed with `Info.plist couldn't be opened because there is no such file`
  was fixed by this; re-push the tag or re-run the workflow. (ObjC
  `performSelector` `-Warc-performSelector-leaks` warnings — currently in
  `macos/app/tabs/permissions.m`, in `requestLocationPermission` — are
  non-fatal.)
- This community release is **unsigned**; no Apple Developer account is
  required. Signed/notarized distribution uses `sign-and-notarize.sh`
  instead (below).
- `Security checks` is a separate workflow on `main`; it does not gate Release.

---

## Signed distribution

Signed/notarized distribution requires Apple credentials and the repo’s signing scripts (see repo tooling). It is optional maintainer tooling only: GitHub releases are unsigned, and in-app/terminal updates verify the release `SHA256SUMS` checksums rather than any signing identity, so they work for the published community builds as-is.
