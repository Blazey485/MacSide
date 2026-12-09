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

- **Check for updates** fetches release info only (no download). **Install update** downloads the release assets and applies them.
- State lives outside the app bundle (`~/Library/Application Support/MacSide/state`), so tokens and device approvals survive updates.
- If you use unsigned/community builds (no Apple Developer account), enable **Allow unverified updates** in the **Updates** tab to allow installing when no Team ID verification is possible. With unverified installs, runtime files are updated in place; the app bundle swap may be skipped depending on your MacSide version (recent releases handle this safely). After a major app-shell change you may need to reinstall from the latest DMG/ZIP manually.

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
- For verified installs, the expected Team ID (`MACSIDE_TEAM_ID`) is used when configured; release assets may include `SHA256SUMS` for manifest verification in supported flows.
- `.state/` and app state (`~/Library/Application Support/MacSide/state`) are preserved.
- Runtime files, scripts, and docs are replaced as appropriate.

An offline/network failure during check should not crash your setup; the updater reports errors and avoids replacing files on failure.

---

## Environment overrides (advanced)

- `MACSIDE_UPDATE_API`
- `MACSIDE_RELEASE_URL`
- `MACSIDE_TEAM_ID`
- `MACSIDE_MANIFEST_URL` — HTTPS SHA-256 manifest (if used)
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
`gh release` uploads with `MACSIDE_ALLOW_UNSIGNED:1`.

- **Fresh clone builds work.** `MacSide.app/` is git-ignored; `build-app.sh`
  creates `MacSide.app/Contents/Info.plist` before editing keys. A release that
  failed with `Info.plist couldn't be opened because there is no such file`
  was fixed by this; re-push the tag or re-run the workflow. (ObjC
  `performSelector` `-Warc-performSelector-leaks` warnings are non-fatal.)
- This community release is **unsigned** (`MACSIDE_ALLOW_UNSIGNED:1`); no Apple
  Developer account is required. Signed/notarized distribution uses
  `sign-and-notarize.sh` and `MACSIDE_TEAM_ID` (below).
- `Security checks` is a separate workflow on `main`; it does not gate Release.

---

## Signed distribution

Signed/notarized distribution requires Apple credentials and the repo’s signing scripts (see repo tooling). In-app verified updates require `MACSIDE_TEAM_ID` to be set/configured for strict checks.
