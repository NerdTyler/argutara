# Auto-update — every app updates itself, per platform

Tyler's ruling (2026-12-18): **each app self-updates**, opt-in, same version
on every platform (parity, `docs/PARITY.md`). One update manifest is the
single source of truth for all of them (format in `docs/WEB.md`).

**Status, honestly:** the desktop client side is implemented and
version-compare tested. The manifest/builds host is **not publishing yet** —
until it does, checks report "no manifest reachable" and nothing downloads.
Android, web-game, and VR update flows below are designs matching their
platforms; the landing-page PWA refresh flow is built (`web/sw.js` +
`web/app.js`). Code is hosted in Forgejo for now; release builds will
publish from there to the update host.

## The manifest (single source)

Every platform polls the same `version.json` (canonical home proposed:
`https://argutus.party/play/version.json`; the desktop client's current
default is `https://argutus.party/argutus-craft/version.json`, overridable
in `settings.txt` with `update_url=` — reconcile to one URL when hosting
lands, see `docs/WEB.md`). It carries one `version`, release `notes`, and a
`builds` entry per platform with `url` + `sha256` (+ `size`), plus
`previous.android` for the rollback APK. The landing page reads the same
file for its version label, changelog, download links, and displayed
hashes — there is no second list to drift.

Rules: same version everywhere; SHA-256 mandatory for anything downloaded
and installed; manifest published **last**, after the files it points at;
a platform missing from `builds` is an explicit statement, never a silent
stale build.

## Desktop — Windows / Linux / macOS (implemented)

Opt-in only. In the menu: **"Keep game updated automatically"** (off by
default) or **Check for Updates** manually. The choice is saved in
`user://settings.txt`.

1. The game fetches the manifest.
2. If the manifest version is newer, it downloads the build for the
   player's platform and verifies its SHA-256.
3. The verified zip is staged in `user://updates/`; on next launch it is
   extracted and a small platform script swaps it over the install after
   the game exits, then relaunches.

Notes: macOS builds are unsigned/unnotarized today, so a swapped `.app`
may re-trigger Gatekeeper — signing is its own task, and the landing page
already warns about right-click → Open. A failed hash check discards the
download and keeps the running version; an update never bricks an install.

## Android — prompt-install (design; no APK exists yet)

Android sideloading has an OS-level rule we cannot and should not dodge:
**an app cannot silently install its own update.** The honest flow:

1. Opt-in check (same setting, same manifest) on launch / manually.
2. Newer version → download the APK, verify SHA-256 against the manifest.
3. Prompt the user; on accept, hand the verified APK to the system
   installer. The user confirms in Android's UI. Same signing key across
   releases is mandatory or Android refuses the upgrade — the release
   keystore is therefore a crown-jewel file, backed up accordingly.
4. Decline → nothing installs, no nag loop; the prompt returns next launch
   or on manual check, and the setting can turn checks off entirely.

Rollback: the previous APK stays linked on the landing page
(`previous.android` in the manifest) — installing it over a newer version
may require uninstall-first depending on Android version, and saves are
the player's to back up; the page does not promise otherwise.

## Web / iOS PWA — refresh (shell built; game export pending)

There is nothing to download-install: the server copy *is* the update.

- **Landing/PWA shell:** the service worker caches only the shell; a new
  shell installs, waits, and `app.js` shows a refresh banner. Tap →
  `SKIP_WAITING` → activate → one reload. Installed apps re-check hourly.
  `version.json` is never cached, so the version label is never stale.
- **Game build (`play/`):** once the Godot web export exists, updating is
  a page refresh against correctly cache-headed files (`no-cache` on the
  loader HTML, versioned or `no-cache` game files — see `docs/WEB.md`).
  The game can compare its baked-in version against the manifest and show
  "a new version is ready — refresh" instead of letting a long-lived tab
  drift. Saves live in browser storage and survive refresh; iOS PWA
  storage limits are the honest ceiling there.
- No silent swap under a playing user, on any platform: the banner waits
  for a tap, exactly like the desktop staged-zip waits for next launch.

## Quest / SteamVR (design only)

- **Quest** is an Android sideload APK: same prompt-install flow as
  Android, same signing-key discipline. No store, no silent updates.
- **SteamVR** builds are desktop builds: same staged-zip flow as
  Windows/Linux. If the game ever ships *through* Steam, Steam's own
  updater takes over that channel and the in-game check disables itself
  there — two updaters fighting is worse than either.

## What "opt-in" means everywhere

Off by default, one clear setting, manual check always available, no
update ever applied mid-session, hash-verified before anything installs,
and a failed or declined update leaves the current version fully playable.
Multiplayer servers may *warn* on version mismatch; whether they refuse
old clients is a server-operator decision, not an update mechanism.
