# Web build, PWA, and argutus.party/play hosting

Tyler's rulings (2026-12-18): browser version for people who don't want to
download; **argutus.party/play is the game's home**; iOS via installable PWA;
platform parity 1:1 (see `docs/PARITY.md`); each app self-updates (see
`docs/UPDATES.md`).

**Status, honestly:** the landing page + PWA shell in `web/` are built. The
Godot web export of the game itself is **not built yet** — there is no Web
export preset in `godot/export_presets.cfg` today (only Windows/Linux/macOS),
and nothing has been deployed anywhere. This document is the hosting design
and a deploy **proposal**. Nothing live was investigated or changed to write
it.

## Layout under /craft/

```
argutus.party/play/            web/index.html  (landing page)
  style.css  app.js             landing assets (original CSS/JS only)
  manifest.json  sw.js          PWA manifest + offline-shell service worker
  icons/                        generated PNG icons (original pine/ember art)
  version.json                  update manifest (single source, see below)
  play/                         Godot web export (index.html + .wasm/.pck/.js)
  downloads/                    Argutara-{windows,linux,macos}.zip
                                Argutara-android.apk
                                Argutara-android-previous.apk  (rollback)
```

Everything in the landing page uses **relative URLs**, so the same `web/`
folder works under `/craft/`, a mirror, or a local static server. One
consequence: `/craft` without the trailing slash must redirect to `/craft/`,
or relative links resolve against the site root and break.

## Godot web export settings

- **Single-threaded preferred** (Tyler/DESIGN ruling): export preset with
  `variant/thread_support=false`. A threaded build needs `SharedArrayBuffer`,
  which browsers only expose on cross-origin-isolated pages — that means
  serving **COOP** (`Cross-Origin-Opener-Policy: same-origin`) and **COEP**
  (`Cross-Origin-Embedder-Policy: require-corp`) headers on the game page.
  COEP then blocks any cross-origin subresource that doesn't send CORP/CORS
  headers, which is a standing foot-gun for embeds and third-party assets,
  and iOS Safari's support has historically lagged. Single-threaded avoids
  all of it: no special headers, works in iframes, works on iOS.
  - If threads are ever turned on for performance, the headers above go on
    `play/` **only**, never site-wide — Argutus Social must not inherit them.
    WebSocket connections to game servers/relays are not blocked by COEP;
    cross-origin images/fonts/scripts are the things that break.
- **Renderer: GL Compatibility** (already the project setting) → WebGL 2.
  This is the only renderer Godot offers on web, and it caps the graphics
  ceiling there (see `docs/SHADERS.md` — graphics is the one sanctioned
  parity exception, features are not).
- **Extensions off** (`variant/extensions_support=false`): the Rust gdext
  bridge does not load in the browser. The GDScript mirror of the core must
  therefore stay complete — it already is the fallback path on desktop, and
  on web it becomes the only path. Anything that exists only in Rust is a
  parity bug on web/Android/iOS until mirrored.
- **Godot's own PWA option: leave off for now.** The landing shell already
  ships a manifest + service worker at `/craft/` scope. Godot's
  `progressive_web_app/enabled` would register a second worker at
  `/craft/play/` scope; nested scopes are legal (the more specific one wins
  for `play/` pages) and our worker explicitly bypasses `play/`, but two
  update mechanisms is exactly how stale-build bugs are born. Decision:
  one shell, one update banner. Revisit only if offline play of the game
  itself (caching the .wasm/.pck) is wanted — that's a deliberate product
  call, not a default.
- **Identity handoff:** the landing page stores only the public npub in
  `localStorage["argutus_npub"]` (same origin as `play/`, so the game can
  read it). The game-side consumer — reading it via `JavaScriptBridge` on
  web, then running the normal kind-22242 challenge flow — is **not wired
  yet**; this slice did not touch `godot/scripts/main.gd`. Until it is, the
  page saves the identity and the game still asks on its own login screen.
  An nsec is never stored or sent by the page; pasting one derives the npub
  locally in-tab and the field is cleared immediately.

## PWA behaviour (landing shell)

- `web/manifest.json`: installable (`standalone`, 192/512 + maskable icons,
  theme/background `#0d0b12`), `start_url`/`scope` relative (`./`) so it is
  correct under any mount path.
- `web/sw.js`: caches **only the shell** (page, CSS, JS, manifest, icons)
  so the installed app opens offline. It never caches `play/`,
  `downloads/`, or `version.json`, and ignores anything outside its scope —
  it cannot interfere with Argutus Social or other argutus.party paths.
- **Update prompt:** a new worker installs and waits; `app.js` shows a
  refresh banner; tapping it posts `SKIP_WAITING`, the new worker activates,
  and the page reloads once on `controllerchange`. Bump `SHELL_VERSION` in
  `sw.js` on any shell change or browsers may keep serving the old cache.
  The installed app also re-checks for a new shell hourly.
- **iOS:** no install prompt exists; the page carries Add to Home Screen
  steps (Safari → Share → Add to Home Screen) plus the Apple touch icon and
  `apple-mobile-web-app-*` meta tags. Honest limits, stated on the page:
  iOS web apps get less storage/background freedom than native apps, and
  Safari's WebGL performance sets the frame rate.

## Deploy route — PROPOSAL, needs Gord/Tyler confirmation

**Argutus Social lives at argutus.party root and must not break.** No live
host was inspected for this document, so the following is a proposal to
confirm against the real setup, not a description of it:

1. **Confirm the serving stack first** (Gord/Tyler): what serves
   argutus.party today, where its config lives, and whether a static
   `/craft/` location can be added without touching Social's routes,
   websocket endpoints, or headers. If the root app owns a catch-all route,
   `/craft/` must be carved out **before** it.
2. Serve `web/` as static files at `/craft/`; `play/` and `downloads/`
   are build outputs copied in at release time, not committed artifacts.
3. Headers:
   - `index.html`, `sw.js`, `version.json`: `Cache-Control: no-cache`
     (update checks and the service worker must never be stale).
   - Godot `play/` files and `downloads/`: long cache is fine **only**
     with versioned filenames or a versioned folder per release; otherwise
     `no-cache` there too. A stale `.wasm` against a fresh `.pck` is a
     broken game.
   - Correct MIME for `.wasm` (`application/wasm`) — required for
     streaming compilation; gzip/brotli on `.wasm`/`.pck`/`.js` strongly
     recommended (the export is tens of MB uncompressed).
   - No COOP/COEP (single-threaded build, above).
4. `/craft` → 301 → `/craft/`.
5. Verify after deploy, in this order: Social root loads and its realtime
   features work; `/craft/` loads; Play reaches the game; a download's
   SHA-256 matches `version.json`; PWA installs and the update banner
   appears on the next shell change. Rollback is removing the `/craft/`
   location — Social never depended on it.
6. **Only after Tyler confirms the route** does any of this go live.
   Until then `web/` is files in the repo, nothing more.

## Update manifest format (single source of truth)

One `version.json`, read by the landing page, the desktop auto-updater, the
Android update prompt, and (for its version label) the web build. Canonical
home proposed: `https://argutus.party/play/version.json`. Note the desktop
client's current default is `https://argutus.party/argutus-craft/version.json`
(see `docs/UPDATES.md`) — reconcile by pointing the client default at
`/craft/version.json` in a future slice and/or serving a redirect from the
old path; do not maintain two manifests.

```json
{
  "version": "0.11.0",
  "notes": "Human-readable release notes shown on the site and in-game.",
  "released": "2026-12-18",
  "builds": {
    "windows": {"url": "downloads/Argutara-windows.zip", "sha256": "<hex>", "size": 0},
    "linux":   {"url": "downloads/Argutara-linux.zip",   "sha256": "<hex>", "size": 0},
    "macos":   {"url": "downloads/Argutara-macos.zip",   "sha256": "<hex>", "size": 0},
    "android": {"url": "downloads/Argutara-android.apk", "sha256": "<hex>", "size": 0},
    "web":     {"url": "play/",                              "sha256": "<hex of play/index.wasm or a build stamp>", "size": 0}
  },
  "previous": {
    "android": {"version": "0.10.0", "url": "downloads/Argutara-android-previous.apk", "sha256": "<hex>"}
  }
}
```

Rules:

- `version` is the same on every platform (parity ruling). A platform that
  can't ship a release blocks the version bump or is explicitly absent from
  `builds` — never silently stale.
- URLs may be relative to the manifest (as above) or absolute; clients
  resolve relative to the manifest URL.
- `sha256` is mandatory for anything a client downloads and installs
  (desktop zips, APK). The landing page displays it; the game verifies it
  before staging an update.
- `previous.android` keeps exactly one rollback APK linked, per Tyler's
  previous-APK ruling. Desktop rollback is the same idea via the staged
  zip the updater already keeps.
- The manifest is generated at release time from the actual build outputs
  (hashes computed, not hand-typed) and published **last**, after the files
  it points at are in place.
