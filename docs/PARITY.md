# Platform parity — 1:1 features, honest status

Tyler's ruling (2026-12-18): **platform parity 1:1** — same version, same
features everywhere; only input, performance scaling, and graphics fidelity
may adapt. Each app self-updates (`docs/UPDATES.md`). This file is the
checklist that ruling is measured against. It is deliberately unflattering:
a cell is only "done" when there is evidence in the repo (README slice
notes, export presets, shipped files), not because the code is shared and
"should" work.

Legend: **● done** · **◐ partial / built-but-unverified** · **○ not yet** ·
**— not applicable**

Platforms: Win / Linux / macOS / Web (browser) / Android (APK sideload) /
iOS (PWA) / Quest (sideload APK, OpenXR) / SteamVR (OpenXR desktop).

## Where each platform actually stands today

| Platform | Build exists? | Evidence |
|---|---|---|
| Windows | ● | Export preset + verified build (`build/windows/`, README Slice 1–3) |
| Linux | ◐ | Export preset exists; README claims Linux build in Slice 3; not re-verified in this pass |
| macOS | ◐ | Export preset exists (universal, unsigned); README claims macOS build in Slice 3; not re-verified, no signing/notarization |
| Web | ○ game / ● landing+PWA shell | `web/` landing page + PWA shell built this slice; **no Web export preset, game not exported** |
| Android | ○ | No Android export preset, no APK. Direct sideload is the ruling (no Play Store) |
| iOS PWA | ○ game / ● shell | Same shell as Web; game depends on the web export + touch controls |
| Quest | ○ | Design ruling only (OpenXR rig, sideload APK). No VR code in repo |
| SteamVR | ○ | Design ruling only (OpenXR). No VR code in repo |

## Feature matrix

Gameplay rows are "done" on desktop because the slices shipped there
(README v0.4.0–v0.11.0). Shared GDScript does **not** make them done on a
platform with no build — those cells stay ○ until that platform runs.

| Feature | Win | Linux | macOS | Web | Android | iOS PWA | Quest | SteamVR |
|---|---|---|---|---|---|---|---|---|
| Voxel world, chunk streaming, break/place | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| Survival: inventory, crafting (list + shaped), tools, drops | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| Health/hunger, day/night, mobs (Slices 2/6) | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| Biomes, caves, chasms, ores (Slice 4) | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| Farming, breeding, sorcery, Blight (Slice 5) | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| Villages/factions, dungeons (Slice 7) | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| Machines (Slice 8) | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| Party modes, all 14 (Slice 9) | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| HUD/chat/commands/Jade/F3 (v0.9.1) | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| Hydrology, boats, swimming (Slice 10) | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| Block variants, 145 blocks (Slice 11) | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| Multiplayer: LAN host/join, dedicated server | ● | ◐ | ◐ | ○ | ○ | ○ | ○ | ○ |
| Rust dedicated server | ● | ◐ | ◐ | — | — | — | — | — |
| Nostr login (local identity, linked npub, kind-22242) | ● | ◐ | ◐ | ◐ page saves npub; game-side handoff not wired | ○ | ◐ same as Web | ○ | ○ |
| Texture packs + Minecraft pack import | ● | ◐ | ◐ | ○ (drag-drop/file access differs; needs design) | ○ | ○ | ○ | ○ |
| Keyboard/mouse controls | ● | ◐ | ◐ | ○ | — | — | — | — |
| Controller controls | ● | ◐ | ◐ | ○ | ○ | ○ | — | — |
| Touch controls (third scheme) | — | — | — | ○ | ○ designed in CONTROLS.md, not shipped | ○ | — | — |
| VR: OpenXR rig, motion controllers, comfort options | — | — | — | — | — | — | ○ | ○ |
| Landing page / downloads / changelog | ● `web/` built, not deployed | ● | ● | ● | ● | ● | ● | ● |
| Installable app shell (PWA) | ◐ desktop browsers | ◐ | ◐ | ● shell | ◐ shell (APK is the real route) | ● shell | — | — |
| Self-update | ● client done, host not publishing | ● same | ● same | ◐ shell refresh banner; game update = refresh once exported | ○ prompt-install design only | ◐ refresh banner | ○ | ○ |
| gdext Rust bridge in client | ◐ present, GDScript fallback; Windows preset excludes extension | ◐ | ◐ | — never (GDScript mirror is the path) | ○ | — never | ○ | ○ |
| Shader packs / Iris-equivalent graphics | ○ design only (`docs/SHADERS.md`) | ○ | ○ | ○ | ○ | ○ | ○ | ○ |
| Multiple worlds, relay world sync, permissions | ○ design only (DESIGN.md) | ○ | ○ | ○ | ○ | ○ | ○ | ○ |
| Proximity voice, server browser, achievements | ○ design only | ○ | ○ | ○ | ○ | ○ | ○ | ○ |
| Remapping + accessibility options | ○ design only | ○ | ○ | ○ | ○ | ○ | ○ | ○ |

## Rules that keep this honest

1. **Same version everywhere.** The update manifest carries one version
   (`docs/WEB.md`). If a platform can't ship, the release waits or the
   manifest explicitly omits that platform — a silently stale platform is
   a parity breach, not a scheduling detail.
2. **Adaptations allowed:** input scheme (KBM / controller / touch / motion
   controllers), performance scaling (render distance, chunk budget, mob
   caps under load), graphics fidelity (renderer tiers, shader packs).
   **Not allowed:** missing systems, missing content, platform-exclusive
   features. A phone that can't hold 81 chunks streams fewer chunks; it
   does not lose sorcery.
3. **GDScript mirror completeness is a parity requirement**, because web
   and iOS can never load the Rust gdext bridge. Rust-only logic = missing
   feature on two platforms.
4. **A cell flips to ● only with evidence**: a build that ran, a self-test,
   a screenshot, Tyler's playtest. "Same code" earns ◐ at best.
5. Known platform ceilings to design around, not discover later:
   - **Web/iOS:** single-threaded export preferred (no COOP/COEP), WebGL 2
     via GL Compatibility, browser storage quotas for worlds/texture packs,
     no raw UDP (WebSocket transport already fits), iOS PWA storage and
     background limits.
   - **Android/Quest:** sideload only; APK updates are prompt-install,
     never silent (OS rule, not a choice); Quest GPU budget drives the
     performance presets; hardware test is Tyler's headset.
   - **macOS:** unsigned/unnotarized today — Gatekeeper friction is real
     until signing is sorted; the landing page says so.
   - **SteamVR:** desktop GPU headroom, but OpenXR runtime differences
     (SteamVR vs Quest Link vs native Quest) need testing on real hardware.

## Build order implied by the matrix

Web export preset + touch controls unlock Web, iOS PWA, and most of
Android's input work in one move. Android preset + APK signing unlocks
Android and is the on-ramp to Quest. VR is its own slice (OpenXR rig,
comfort, performance presets) and should not block the rest.
