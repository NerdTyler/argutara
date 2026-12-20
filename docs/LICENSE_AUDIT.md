# License audit — MIT-only ruling

Audit date: 2026-12-19. Scope: everything Argutara ships or builds with —
Godot engine + export templates, Rust crates (`rust/Cargo.lock`), gdext,
opus/libopus, fonts, audio, textures/art, JS/web, Android/Quest libraries,
Python tooling. Method: read-only inspection of manifests, lockfile, export
presets, and asset trees in this repo, plus upstream license pages.
`cargo metadata`/`cargo tree` were **not** run in this pass, so per-target
shipped-vs-build-only splits below are from the dependency graph in
`Cargo.lock` and must be confirmed mechanically before any removal work.
This is an engineering audit, not legal advice.

## The ruling, as applied here

Tyler's ruling: **MIT only** — copy/adapt only MIT code, with attribution.
Apache/BSD/LGPL/GPL/proprietary are study/clean-room reference only.

How that is applied in the tables:

- **Dual-licensed `MIT OR Apache-2.0` (or `MIT OR Unlicense`)**: we elect
  **MIT**. Ship. The election must be recorded (see §7) — right now it
  isn't, anywhere.
- **Pure non-MIT shipped in a binary/APK/web build**: **NO-SHIP** under a
  literal reading, with a replacement plan in §8.
- **Build-host-only** (proc-macros, codegen, build scripts — never in a
  shipped artifact): flagged separately. The ruling says copy/adapt;
  build tools are neither copied into Argutara nor shipped, but a strict
  "no non-MIT anywhere in the pipeline" reading would still catch two of
  them. Tyler's call.
- **CC0 / public domain assets**: not MIT, but *more* permissive than MIT
  (no attribution even required). Flagged as **DECISION**, not silently
  passed and not silently condemned.

## Verdict up front

1. **Argutara's own code is clean MIT** (`LICENSE`, Tyler Berberian 2026;
   `argutus-core`/`argutus-server` declare `license = "MIT"`;
   `argutus-gdext` is missing the field — metadata gap, §7).
2. **A literal MIT-only shipped binary is impossible on the current
   stack.** Official Godot export templates bundle Apache/BSD/OFL/MPL/
   Zlib/Unicode-licensed components (§2); Android/Quest add Apache-2.0
   platform libraries (§6); the Rust bridge is MPL-2.0 (§3); desktop
   voice links BSD-3 libopus (§4); the dedicated server's crypto chain
   contains one BSD-3 crate (§3). None of this is GPL/LGPL/proprietary
   contamination — it is all permissive open source — but it is not MIT.
3. **No GPL/LGPL code or assets found anywhere** in the shipped tree.
   Luanti/VoxeLibre/Veloren/Vintage Story/Minecraft remain study-only /
   user-supplied-only, consistent with `docs/CLEANROOM.md`.
4. **`THIRD_PARTY_LICENSES.md` is accurate for what it covers and
   incomplete as a whole** (§7): it covers audio + opus, and omits Godot,
   gdext, every Rust crate, Android/Quest libraries, and engine fonts.
5. `docs/CLEANROOM.md` §0/§6 **contradicts the new ruling** (it permits
   adapting Apache-2.0 with attribution, calls MPL-2.0 gdext "fine",
   and proposes a CI allowlist including Apache/BSD/MPL/OFL). It needs
   rewriting to the MIT-only rule; this audit does not edit it.

The real decision for Tyler is in §9: literal MIT-only (large replacement
program, §8) vs MIT-only for everything Argutara authors/copies, with a
named exception list for platform/engine-bundled permissive components
and CC0/PD assets.

## 1. Argutara's own code and content

| Component | License | Source | Ship? | Notes |
|---|---|---|---|---|
| Game/server/mod-API code (GDScript, Rust, Python tools/agent, web JS/CSS/HTML) | MIT | `LICENSE`; repo-authored | **SHIP** | `argutus-gdext/Cargo.toml` lacks `license = "MIT"` — add for consistency |
| Built-in textures/icons | MIT (original, painted/generated in code) | README, `godot/icon.svg`, `web/icons/` | **SHIP** | "In the spirit of DokuCraft Dark" is style reference; no DokuCraft/Mojang assets shipped. User-imported MC/Luanti packs are user-supplied, never redistributed — keep that line |
| Lua mod runtime | MIT (clean-room interpreter in GDScript) | `godot/scripts/lua_mods.gd` | **SHIP** | No Lua/LuaJIT binary (Lua itself is MIT anyway); no Luanti code |
| Example mods / example texture pack | MIT (repo-authored) | `mods/`, `texturepacks/` | **SHIP** | Example pack folder ships no third-party PNGs |
| Docs/screenshots | MIT (repo-authored) | `docs/` | **SHIP** | — |
| Python tooling (`agent/`, `tools/`, `scripts/`) | MIT; stdlib only | file headers ("Stdlib only") | **SHIP** (tools) | Python itself is PSF-licensed, build/host only, not bundled into game builds |
| Mod converter output | n/a | `tools/mod_converter.py` | **SHIP** | Converts data tier only; explicitly does not copy jar code/textures ("art is not copied: licence") — consistent with ruling. Converted third-party *data* keeps its authors' licenses; that burden is the porter's, and the report says so |

## 2. Godot engine and export templates

Godot itself is MIT. The problem is what official export templates bundle
inside every shipped binary (Windows/Linux/macOS/Web/Android/Quest).
Godot's own license-compliance doc requires attribution for FreeType,
ENet, and mbed TLS in official-template builds, and the engine's full
component list (`Engine.get_copyright_info()` / upstream `COPYRIGHT.txt`)
runs to ~100 components under ~19 licenses. The non-MIT families present
in a standard template include:

| Component (in template) | License | Source | Ship? | Replacement plan |
|---|---|---|---|---|
| Godot Engine 4.8 core | MIT | godotengine.org; `godot/project.godot` (`4.8`) | **SHIP** | Include Godot MIT text in credits/notices (currently missing, §7) |
| ENet | MIT | Godot thirdparty | **SHIP** | Attribution only |
| Jolt Physics (if enabled in template) | MIT | Godot thirdparty | **SHIP** | Attribution only |
| mbed TLS | Apache-2.0 | Godot thirdparty (HTTPS/WebSocket TLS) | **NO-SHIP (literal)** | Custom template without mbed TLS breaks `wss://`/HTTPS update+relay paths; replacement = own TLS (not realistic) or exception |
| FreeType | FreeType License (FTL, BSD-like) | Godot thirdparty (font rendering) | **NO-SHIP (literal)** | Custom template with FreeType disabled = no dynamic font rendering; needs bitmap-font-only UI |
| HarfBuzz | HarfBuzz license (MIT-like, "Old MIT") | Godot thirdparty (text shaping) | **NO-SHIP (literal)** | Same custom-template route; shaping loss hits es/zh localization |
| ICU | Unicode license | Godot thirdparty | **NO-SHIP (literal)** | Disable in custom template; lose locale collation/breaks |
| Graphite | MPL-2.0 | Godot thirdparty (shaping) | **NO-SHIP (literal)** | Disable in custom template |
| CA certificates bundle | MPL-2.0 | Godot thirdparty | **NO-SHIP (literal)** | Ship no bundle / rely on OS store where platform allows |
| Basis Universal, Etc2Comp, Embree, Manifold, OpenXR headers/loader pieces, Android AOSP Java bits | Apache-2.0 | Godot thirdparty + `platform/android` | **NO-SHIP (literal)** | Disable modules in custom template where optional; Android Java layer is not optional for APKs |
| Bundled fonts: Open Sans, Noto Sans, Inter, JetBrains Mono, Vazirmatn | OFL-1.1 | Godot thirdparty fonts (default/fallback UI font) | **NO-SHIP (literal)** | Custom template without bundled fonts + ship an MIT/CC0 bitmap font of our own; see §5 |
| DroidSans font | Apache-2.0 | Godot thirdparty | **NO-SHIP (literal)** | As above |
| zlib, libpng, libwebp, zstd, Vorbis/Opus-file, PCRE2, glslang, SPIRV, etc. | Zlib / BSD-3 / BSD-2 / dual BSD+GPL (PCRE2 exception) / Khronos licenses | Godot thirdparty | **NO-SHIP (literal)** | Each needs disable/replace in a custom template; several (zlib/png/vorbis) are load-bearing for `.pck`/audio. Full per-component list must be generated from the actual 4.8 template via `Engine.get_copyright_info()` before scoping this |
| dr_libs | Unlicense OR MIT-0 | Godot thirdparty | **SHIP** (elect MIT-0 ≈ MIT family; record election) | — |

Honest summary: purging non-MIT from the engine means maintaining a
custom Godot fork/template build with modules disabled and features
replaced (TLS, fonts, shaping, image/audio codecs). That is a permanent
fork-maintenance tax on every Godot upgrade, and some pieces (Android
Java layer) have no MIT substitute at all. This is the single largest
item in §8 and the strongest argument for the §9 exception route.

## 3. Rust crates (`rust/Cargo.lock`)

Direct dependencies: `godot` 0.4.5 (gdext bridge), `opus` 0.4.0 (optional,
default-on), `serde_json` 1.0.157, `k256` 0.13.4, `sha2` 0.10.9.
Everything below is the full lockfile, grouped by license. "Shipped"
means compiled into the gdext cdylib (desktop) or the dedicated server
binary; proc-macro/codegen/build crates run on the build host only.

| Crates (version in lock) | License | Source | Ship? | Replacement plan |
|---|---|---|---|---|
| `godot`, `godot-core`, `godot-ffi`, `godot-macros`, `godot-cell`, `godot-bindings`, `godot-codegen` 0.4.5; `gdextension-api` 0.3.3 (**gdext**) | **MPL-2.0** | crates.io; godot-rust/gdext | **NO-SHIP (literal)** — desktop bridge only; web/Android/Quest exclude `*.gdextension` (export presets) and run the GDScript mirror | §8.1: hand-written GDExtension C-ABI shim in Rust against Godot's MIT interface header, or drop the bridge. MPL is file-level copyleft: unmodified use never touches Argutara code, which is why this is a ruling conflict, not a contamination risk |
| `opusic-sys` 0.7.9 (+ bundled libopus) | **BSD-3-Clause** | crates.io; DoumanAsh/opusic-sys | **NO-SHIP (literal)** — desktop only, see §4 | §8.2: drop opus, ship existing ADPCM everywhere |
| `subtle` 2.6.1 | **BSD-3-Clause** | crates.io; dalek-cryptography (transitive via k256/ecdsa/elliptic-curve/ff/group/digest/sec1/rfc6979) | **NO-SHIP (literal)** — dedicated server binary | §8.3: replace k256 stack with in-repo BIP340 (GDScript + Python implementations already exist in-repo as proof) or an MIT-only secp256k1 crate if one passes audit. Crypto replacement needs test vectors + constant-time review; do not rush |
| `unicode-ident` 1.0.27 | (MIT OR Apache-2.0) **AND Unicode-3.0** (data tables) | crates.io; dtolnay (via proc-macro2/syn) | **BUILD-ONLY** — proc-macro host binary; not in shipped artifacts | None needed for shipping. Strict pipeline reading: unavoidable while using syn/proc-macro2; note and move on |
| `zmij` 1.0.23 | MIT | crates.io; dtolnay (via serde_json; float→string) | **SHIP** | Resolves the "unverified crate" flag in CLEANROOM.md §6: MIT, line-by-line Rust port of vitaut/zmij (also MIT). Attribution in notices |
| `nanoserde`, `nanoserde-derive` 0.2.1; `venial` 0.6.1; `generic-array` 0.14.9 | MIT | crates.io (gdext codegen / crypto chain) | **SHIP / BUILD-ONLY** (nanoserde+venial are codegen-time; generic-array ships in server) | Attribution in notices |
| `aho-corasick` 1.1.5, `memchr` 2.8.4 | Unlicense **OR MIT** → elect MIT | crates.io; BurntSushi | **SHIP** (memchr via serde_json; aho-corasick build-only via regex) | Record MIT election |
| `wasi` 0.11.1+wasi-snapshot-preview1 | Apache-2.0 WITH LLVM-exception OR Apache-2.0 **OR MIT** → elect MIT | crates.io (via getrandom, wasm-target cfg) | **NOT SHIPPED** on current targets (cfg-gated); elect MIT if ever targeted | Record MIT election |
| All remaining crates: `base16ct`, `base64ct`, `block-buffer`, `cc`, `cfg-if`, `cmake`, `const-oid`, `cpufeatures`, `crypto-bigint`, `crypto-common`, `der`, `digest`, `ecdsa`, `elliptic-curve`, `ff`, `find-msvc-tools`, `getrandom`, `glam`, `group`, `heck`, `hmac`, `itoa`, `k256`, `libc`, `once_cell`, `opus`, `pkcs8`, `pkg-config`, `proc-macro2`, `quote`, `rand_core`, `regex`, `regex-automata`, `regex-syntax`, `rfc6979`, `sec1`, `serde`, `serde_core`, `serde_derive`, `serde_json`, `sha2`, `shlex`, `signature`, `spki`, `syn`, `typenum`, `version_check`, `zeroize` | MIT **OR** Apache-2.0 → elect MIT | crates.io (RustCrypto, serde, regex, dtolnay, etc.) | **SHIP** (runtime subset) / **BUILD-ONLY** (`cc`, `cmake`, `pkg-config`, `find-msvc-tools`, `shlex`, `proc-macro2`, `quote`, `syn`, `serde_derive`, `heck`, `regex*` via godot-codegen) | Record MIT election per crate in generated notices; add CI license gate (§8.5) so a future pure-Apache/BSD/GPL crate fails loudly |

Notes:

- `opus` crate itself is MIT OR Apache-2.0 (elect MIT); the BSD problem
  is entirely `opusic-sys`/libopus beneath it (§4).
- `getrandom`/`rand_core`/`wasi` are target-conditional; confirm with
  `cargo tree --target …` per shipped target before claiming absence.
- No GPL/LGPL/AGPL crate in the lockfile. The only pure non-MIT runtime
  crates are gdext (MPL-2.0), `opusic-sys` (BSD-3), and `subtle` (BSD-3).

## 4. Opus / libopus (voice)

| Component | License | Source | Ship? | Replacement plan |
|---|---|---|---|---|
| `opus` crate 0.4.0 | MIT OR Apache-2.0 → elect MIT | crates.io | SHIP (election) | — |
| `opusic-sys` 0.7.9 bindings | BSD-3-Clause | crates.io | **NO-SHIP (literal)** | Drop with libopus |
| Bundled libopus (CELT+SILK) | BSD-3-Clause (Xiph.Org et al.) | Built via cmake by opusic-sys; `rust/crates/argutus-gdext/Cargo.toml` | **NO-SHIP (literal)** — desktop gdext builds with default `opus` feature; cross builds (macOS/Windows via zig) already skip it; web/Android/Quest never had it | **Easy:** make ADPCM (`godot/scripts/voice_audio.gd`, already the fallback on 4 of 6 platforms) the only codec; remove the `opus` feature/dep. Cost: voice quality/bitrate on desktop. No protocol break if codec negotiation already probes `opus_available()` |
| Godot's own bundled Opus/Vorbis (engine audio) | BSD-3-Clause | Godot template | **NO-SHIP (literal)** | Engine-level; §2 custom-template problem, separate from voice codec |

## 5. Fonts, audio, textures

| Asset | License | Source | Ship? | Replacement plan |
|---|---|---|---|---|
| Repo font files | — none found in `godot/`, `web/`, top-level trees | directory inspection | n/a | UI currently renders in Godot's bundled default font (OFL, §2). MIT-only route: generate an original bitmap/pixel font in code (fits the aesthetic) and disable engine fallback fonts in a custom template |
| Animal sounds, 56 files (14 species × 4) | **CC0 1.0** | Freesound, per-file table in THIRD_PARTY_LICENSES.md | **DECISION** | CC0 is a public-domain dedication — strictly freer than MIT. Literal MIT-only replacement: synthesize originals in code (proven pattern: block/combat/bone-archer sounds) or record our own. Note goat/rabbit/horse/cat/dog sounds ship in the `.pck` (export = all resources) even though those mobs aren't in `MOB_DEFS` yet |
| Background music, 6 tracks | **CC0 1.0 / public domain** (performer-released; compositions PD) | Wikimedia Commons / Musopen / Open Goldberg, per-file table in THIRD_PARTY_LICENSES.md | **DECISION** | Same as above. Replacement: procedural/original composition (README already claims "procedural music" elsewhere) — quality drop is real; CC0 exception recommended |
| Synthesized sounds (block, combat, bone archer) | MIT (original code) | `main.gd`, `combat_sounds.gd` | **SHIP** | — |
| Textures/icons/screenshots | MIT (original) | §1 | **SHIP** | — |
| Imported MC/Luanti texture packs, skins, schematics | Authors'/Mojang terms | User-supplied at runtime | **NOT SHIPPED** by us | Keep never-redistribute rule; converter already refuses to copy art |

## 6. JS/web, Android, Quest

| Component | License | Source | Ship? | Replacement plan |
|---|---|---|---|---|
| Landing page + PWA shell (`web/app.js`, `style.css`, `sw.js`, `index.html`) | MIT (original; bech32/secp256k1 implemented from BIP-173/340 specs, no third-party script) | `web/`; no `package.json`, no npm deps, no CDN scripts/fonts | **SHIP** | — |
| Godot web export (`build/web/index.js/.wasm`, audio worklets, service worker) | MIT engine + §2 bundled components | Godot template | **NO-SHIP (literal)** for bundled parts | §2 |
| Android phone APK (non-Gradle export) | Godot MIT + §2 + Godot Android Java layer (Apache-2.0 AOSP-derived pieces) + `libc++_shared` (Apache-2.0 WITH LLVM-exception / NCSA) | `godot/export_presets.cfg` preset 4 (`use_gradle_build=false`) | **NO-SHIP (literal)** for platform pieces | No MIT Android runtime exists; APK route inherently carries Apache platform code. Exception or drop Android |
| Android Gradle route (preset 5 / Quest preset as configured) | Above **plus** AndroidX `fragment` 1.8.6, `core-splashscreen` 1.0.1, `documentfile` 1.1.0 (Apache-2.0), Kotlin stdlib 2.1.21 (Apache-2.0), AGP/Gradle (Apache-2.0, build-only) | `godot/android/build/build.gradle`, `config.gradle` | **NO-SHIP (literal)**; currently **not the shipping route** (manual splice, `scripts/quest_manual_apk.py`) | Stay on non-Gradle/manual route to avoid AndroidX/Kotlin in the APK; test-only deps (JUnit/Espresso, EPL/Apache) never ship |
| Godot OpenXR Vendors plugin 5.2.1-stable (Meta AAR: `libgodotopenxrvendors.so`, plugin classes) | MIT, **but** "some vendor-specific components are licensed under separate license terms" per upstream | `build/quest/vendor/` (pinned + SHA-256 in `scripts/quest_manual_apk.py`) | **SHIP with flag** | Verify the Meta AAR's vendor-specific terms folder before any public Quest release; the MIT headline may not cover every byte in the AAR |
| Khronos OpenXR loader for Android 1.1.63 (`libopenxr_loader.so`) | Apache-2.0 | Maven Central AAR, pinned in `scripts/quest_manual_apk.py` | **NO-SHIP (literal)** | No MIT loader exists; writing one against the runtime-broker protocol is a research project. Exception or drop Quest |
| Meta Quest runtime / Horizon OS | Proprietary (platform, not bundled by us) | On-device | Not shipped by us | Sideload-only today; store distribution would add Meta terms — out of scope until Tyler rules |
| Android SDK build-tools, JDK, Gradle, cmake, ffmpeg (asset conversion), Godot editor | Various (Apache/GPL-with-exceptions/etc.), **build-host only** | `scripts/publish.sh`, `scripts/quest_manual_apk.py`, THIRD_PARTY notes | Not shipped | Build-tool licensing doesn't contaminate output under normal readings; ffmpeg-converted CC0 audio carries no ffmpeg license. Flag only under the strictest pipeline reading |

## 7. `THIRD_PARTY_LICENSES.md` accuracy check

Accurate, as far as it goes:

- Animal sounds: 56 files on disk = 56 rows; CC0 claims, authors, source
  URLs, and edit notes are specific and internally consistent, including
  honest gaps (rabbit thumps, pitch-shifted eat/death).
- Music: 6 files on disk = 6 rows; CC0/PD claims with rejected-candidate
  notes. Good provenance practice.
- Opus: correctly identifies libopus as BSD-3-Clause and desktop-only.
- Synthesized sounds correctly claimed as original/MIT.

Gaps and inaccuracies:

1. **Incomplete as a third-party inventory.** No Godot engine notice, no
   FreeType/ENet/mbed TLS attribution (Godot's compliance doc requires
   these in official-template builds), no gdext MPL-2.0 notice, no Rust
   crate notices at all, no Android/Quest library notices, no engine
   font (OFL) notice. If this file ships in builds as *the* notices
   file, current builds are under-attributed even ignoring the MIT-only
   ruling.
2. **Opus section understates:** `opusic-sys` itself is BSD-3-Clause
   (not just libopus), and the `opus` crate's MIT election is unstated.
3. **`subtle` (BSD-3, server) is absent** — as is every other crate.
4. **CC0/PD is presented as settled** ("open-source audio only") without
   noting it is not MIT — under the new ruling that needs Tyler's
   explicit CC0/PD exception or replacement (§5).
5. Staged animal sounds (goat/rabbit/horse/cat/dog) **do ship** in
   exports (`export_filter="all_resources"`), which the "not yet mob
   types" note could be misread as denying.
6. No MIT-election record for dual-licensed crates; no generated notices
   (cargo-about/cargo-license) — hand-maintained files drift from
   `Cargo.lock` exactly as this one has.

Also stale: `docs/CLEANROOM.md` §0 permits adapting Apache-2.0 and
treats MPL-2.0 gdext as fine; §6 proposes a license allowlist including
Apache/BSD/ISC/Zlib/Unicode/OFL/MPL and flags `zmij` as unverified
(it is MIT, §3). Both contradict the MIT-only ruling and should be
rewritten in the same pass that acts on this audit. (Not edited here —
this audit creates only this file.)

## 8. Replacement plan for non-MIT (literal MIT-only route)

Ordered by cost/benefit. Items 1–4 are Argutara-controlled; item 6 is
the wall.

1. **Drop opus/libopus (BSD-3) — small.** Remove `opus` dep/feature from
   `argutus-gdext`; ADPCM everywhere (already shipping on web/Android/
   Quest/macOS/Windows cross builds). Verify voice negotiation degrades
   cleanly desktop↔desktop.
2. **Replace gdext (MPL-2.0) — large.** Hand-write a minimal
   GDExtension shim in Rust over Godot's MIT C interface header,
   exposing only the functions the client actually calls (chunk
   generation/meshing, seed, tax, voice probe…), preserving
   `experimental-threads` worker-thread safety that threaded meshing
   depends on. Fallback if shim stalls: drop the bridge, GDScript
   mirror only (web/Android already prove it works; desktop perf/hitch
   regresses — PERF_AUDIT numbers decide). Do not vendor-patch gdext.
3. **Replace `subtle`/k256 chain (BSD-3) — medium, high care.**
   In-repo BIP340 verify (port the proven GDScript/Python logic to
   Rust, constant-time where secret-adjacent — server only verifies
   public signatures, which lowers the bar) + MIT-elected `sha2`.
   Gate on official BIP340 test vectors + existing nettest. Alternative:
   audit an MIT-only secp256k1 crate if one exists at implementation
   time; do not assume.
4. **CC0/PD audio — decision, then medium if replacing.** Synthesize
   animal/music replacements in code or record originals. Recommend
   exception instead (§9): CC0 asks less than MIT, not more.
5. **Notices + CI gate — small, do regardless of route.** Generate
   notices from `Cargo.lock` (record MIT elections), add Godot +
   FreeType/ENet/mbed TLS + gdext + Android/Quest notices, ship in every
   build + credits screen; CI `cargo deny`-style check with allowlist =
   MIT (+ recorded elections) so new non-MIT deps fail the build;
   add `license = "MIT"` to `argutus-gdext/Cargo.toml`; rewrite
   CLEANROOM.md §0/§6 to the ruling.
6. **Engine/platform purge — very large, possibly impossible.**
   Custom Godot template: disable/replace mbed TLS, FreeType, HarfBuzz,
   ICU, Graphite, CA bundle, bundled OFL/Apache fonts, Basis/Etc2/
   Embree/Manifold, codec libraries; original bitmap font; TLS
   replacement for relay/update. Android APK still contains Apache
   AOSP-derived Java + libc++; Quest still needs the Apache Khronos
   loader. Literal compliance likely means **dropping Android and
   Quest** and maintaining a Godot fork. Price that honestly before
   starting.

## 9. Decision needed from Tyler

Pick one; everything else follows:

- **A. Literal MIT-only shipped artifacts.** Execute §8.1–8.6. Accept:
  no Android/Quest (or a research-grade loader/runtime replacement),
  custom Godot fork maintenance, ADPCM-only voice, synthesized audio,
  bridge rewrite. Long program; game features stall behind it.
- **B. MIT-only for what Argutara authors, copies, or adapts; named
  exceptions for platform/engine-bundled permissive components and
  CC0/PD assets.** Exceptions would be exactly: Godot template bundled
  libraries (§2), Android/Quest platform libraries (§6), CC0/PD audio
  (§5) — each still attributed in notices. Still execute §8.1/8.2/8.3
  or explicitly except gdext/libopus/`subtle` too; still do §8.5.
  This keeps every platform and the current velocity, and the
  "everything open source, even the algorithm" promise stays true —
  nothing proprietary, nothing copyleft touching Argutara code.
- **C. Hybrid:** B now, with §8.1–8.3 (opus, gdext, subtle) scheduled
  as debt paydown so the only non-MIT left is engine/platform/CC0.

Auditor's recommendation: **C** — the three Argutara-chosen non-MIT deps
are replaceable at sane cost and removing them makes the MIT claim
nearly literal; the engine/platform layer is where literalism costs
platforms and a fork, and CC0 is freer than the license we're
protecting. But it is Tyler's ruling and Tyler's call — no code was
changed by this audit.
