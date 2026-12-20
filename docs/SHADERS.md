# Shader packs & graphics — Iris/OptiFine-equivalent, original code

Tyler's ruling (2026-12-18): Iris/OptiFine-equivalent graphics, **original
code only**, plus a Minecraft shader-pack converter with an honest per-pack
report. This document is the design. **Status: nothing here is implemented
yet** — the client renders with Godot's GL Compatibility renderer, vertex
colors, and the built-in texture pack. No shader-pack loader, no zoom, no
dynamic lights exist in the repo today.

## License hygiene (the hard rules)

- **Iris is LGPL; OptiFine is proprietary.** Their source, assets, and
  internal implementations are never copied, ported line-by-line, or
  vendored. This project is MIT; importing LGPL code would change that,
  and OptiFine code isn't ours to touch at all.
- What *is* fair game: the **capability list** (what players expect a
  shader system to do), public format documentation, and behaviour
  observed from using the tools. Clean-room from spec and behaviour,
  original implementation in Godot shaders/GDScript/Rust.
- Names "Iris" and "OptiFine" are used nominatively (to say what this is
  equivalent to / compatible-with-ish), never as branding. No Mojang art,
  fonts, or assets anywhere in the pipeline.
- **User shader packs belong to their authors.** The converter (below)
  transforms a pack the user already has, on the user's device, for the
  user's use — the same posture as Minecraft texture-pack import. Converted
  packs are never redistributed by the game or the site, and a pack's own
  license still governs what the user may do with it.
- Built-in shader presets ship MIT with original code, like the built-in
  texture pack.

## The renderer reality (why this is tiered)

Godot 4.8, project currently on **GL Compatibility** everywhere:

- Compatibility = OpenGL ES 3.0 / WebGL 2 class. It is the *only* renderer
  on web, and the safe one on Android/Quest-class GPUs. It has **no compute
  shaders, no deferred G-buffer pass, no custom shadow-map passes**, and
  limited post-processing (screen-texture reads in canvas/spatial shaders,
  glow, fog, sky shaders — but no Compositor effects).
- **Forward+** (desktop/SteamVR-class GPUs) adds the Compositor (custom
  post passes), SSAO/SSR/volumetric fog class effects, and clustered
  lighting headroom. It does not run on web and is a poor fit for Quest.
- **Mobile** renderer sits between; relevant if Android performance needs it.

Graphics fidelity is the one sanctioned parity exception (`docs/PARITY.md`):
features identical everywhere, pixels scale with the GPU. So the design is
three tiers, and a shader pack declares which tiers it supports:

| Tier | Renderer / platforms | What it can do |
|---|---|---|
| 0 — Built-in enhanced | Compatibility, everywhere | Better sky/fog/water, emissive, dynamic-light approximation, zoom, connected textures. No pack needed. |
| 1 — Shader packs | Compatibility + Mobile (web, Android, iOS, Quest, desktop) | Pack-defined material/sky/water/particle shaders + screen-space post via screen texture. |
| 2 — Full post | Forward+ (Windows/Linux/macOS, SteamVR) | Compositor passes: SSAO, SSR, bloom quality, volumetric light/fog, depth-based effects with real depth/normal access. |

A pack that needs Tier 2 says so and is simply unavailable (with a clear
message) on web/phone — never a silent half-render.

## Native shader-pack format (proposed)

A pack is a folder or `.zip`, same loader posture as texture packs
(partial packs fall back per-piece to built-in):

```
mypack/
  pack.json            name, author, version, license, tiers: [1,2],
                       settings schema (below), preset definitions
  shaders/
    terrain.gdshader   opaque + cutout terrain (vertex color, biome tint)
    water.gdshader     translucent surface, reflections faked or SSR (T2)
    sky.gdshader       sky, sun/moon, stars, aurora if the pack wants it
    entities.gdshader  mobs/players/items
    particles.gdshader
    post.gdshader      screen-space grade/vignette/etc. (T1 via screen tex)
    compositor/        Tier-2 passes (Forward+ only)
  textures/            optional noise/normal/specular maps, LUTs
```

Design points:

- **Godot shader language** (`.gdshader`) is the authoring surface — it's
  GLSL-like, documented, and compiles on every target we ship. Inventing a
  custom language would be vanity; the value is the pipeline and settings
  system around it.
- **Settings schema in `pack.json`**: typed options (bool, float range,
  enum) with labels, defaults, and named presets (Potato / Balanced /
  Cinematic class). The game generates the settings UI from the schema —
  this is the Iris "shader settings screen" capability, originally
  implemented. Settings persist per pack; changing one recompiles only
  affected shaders, with a progress indicator instead of a frozen frame.
- **Uniform contract**: the engine feeds every pack the same documented
  uniforms — time of day, sun/moon direction, weather, biome, camera
  position, player eye height/underwater flag, Blight level of the current
  chunk (Argutus-specific, and a genuinely fun one: packs can make
  corruption *look* wrong), Hollowing level. Documented in the mod API
  docs when built; versioned so packs don't break silently.
- **Safety**: packs are data + shaders, no code execution beyond the GPU.
  Compile errors fall back to built-in rendering with the error shown —
  a broken pack must never black-screen the game. A watchdog reverts to
  Tier 0 if frame time explodes after enabling a pack (with a toast, not
  a silent change).

## Iris-equivalent capabilities, mapped honestly

| Iris capability | Argutara equivalent | Tier | Honest limit |
|---|---|---|---|
| Shader pack loading, profiles/presets | Native pack loader + generated settings UI | 1 | Format is ours; Iris packs need the converter |
| `gbuffers_*` deferred pipeline | Forward material shaders; Tier-2 Compositor for post | 1/2 | **No true deferred G-buffer on Compatibility.** Effects that fundamentally need it (proper deferred volumetrics, PBR light accumulation) are Tier-2 approximations or unavailable |
| Shadow mapping (custom shadow passes) | Godot's built-in shadow maps, pack-tunable bias/softness via material + project settings | 1/2 | Pack cannot inject a custom shadow vertex program; waving-foliage shadows etc. are approximated |
| PBR materials (normal/specular maps, labPBR) | Normal/roughness/metallic maps in terrain/entity shaders | 1 | Texture packs would need to ship the maps; built-in pack doesn't (yet) |
| Water reflections/refraction | Screen-texture refraction + fake sky reflection (T1); SSR (T2) | 1/2 | T1 reflections are screen-space/faked, not planar |
| Volumetric light/fog | Fog + god-ray fake (T1); volumetric fog (T2) | 1/2 | T1 is a fake and looks like one up close |
| Bloom, tonemapping, color grading | Glow + post shader / LUT (T1); Compositor (T2) | 1/2 | Compatibility glow quality is limited |
| Motion blur, DoF, TAA-style AA | Post approximations (T1); Compositor (T2) | 1/2 | No temporal accumulation buffer on Compatibility — quality ceiling is real |
| Custom sky, weather effects | Sky shader + weather uniforms | 1 | Full parity of *effect*, original code |
| Entity/block-entity shaders | Entities shader slot | 1 | — |
| Compute shaders (some modern packs) | Not available | — | **Unsupported.** Compatibility has no compute; converter reports it |

## OptiFine feature set, implemented originally

OptiFine is two products in one: a shader loader (covered above) and a
QoL/performance mod. The second half, as original features:

- **Zoom** (hold key, smooth FOV transition, sensitivity scaling) — Tier 0,
  no pack needed. Also listed in `docs/QOL.md` as not done.
- **Dynamic lights**: held/dropped emissive items light surroundings.
  Honest implementation: a small pool of real point lights following the
  nearest emissive sources (Compatibility light count is limited), not a
  per-block lightmap rewrite. Looks right, costs bounded.
- **Connected textures (CTM)**: atlas rules for glass/bookshelves/etc.
  driven by neighbour state at mesh time. Our mesher is ours — this is
  very doable, and texture packs declare CTM tiles in pack metadata.
- **Random/natural textures**: per-position texture variants from a hash of
  block position (no save data needed), rotation variants for grass/stone.
- **Emissive textures**: emissive map slot per texture, bloom picks it up.
- **Custom sky / colors / fog control**: sky shader slot + pack-defined
  fog color/density, water color, lightmap curve — as data, not code.
- **Details & animation toggles**: clouds style, rain splash, animated
  textures on/off, entity shadows — settings, generated UI.
- **Performance options**: render distance, chunk-build budget, entity
  culling distance, particle caps, "fast render" style quality switches —
  folded into the performance presets/auto-tune (DESIGN.md extras), with
  the parity rule that these scale cost, never features.
- **Antialiasing options**: MSAA levels where the renderer supports them,
  FXAA post as the cheap option; labelled with their real costs.

## Minecraft shader-pack converter — honest limits

Goal: a player with a favourite Iris/OptiFine shader pack can bring it.
Reality: full automatic conversion is **not possible**, and the converter
must say so per pack instead of producing a broken mess.

How it works (proposed):

1. User drops the pack zip (same gesture as texture packs). Nothing is
   uploaded; conversion is local.
2. The converter parses the pack structure (`shaders.properties`, program
   files, settings definitions) — format-level reading of a user-supplied
   file, no Iris/OptiFine code involved.
3. It translates what has a real equivalent:
   - Settings/presets → our `pack.json` schema (usually clean).
   - Simple material/sky/water fragment logic → `.gdshader` with a uniform
     mapping table (`gbufferModelViewInverse`-class uniforms → Godot
     built-ins or our contract uniforms).
   - Noise/LUT textures → copied into the converted pack.
4. It **reports, per pack**, what it could not convert and what that means
   visually: deferred passes, custom shadow programs, compute, geometry
   shaders, TAA history buffers, labPBR specifics. The report is the
   product as much as the conversion — Tyler's ruling was "honest per-pack
   report," and a pack that converts at 40% fidelity says 40%.
5. The converted pack is marked as converted (original author/license
   carried over in `pack.json`), stored locally, never redistributed.

Expectation setting, plainly: simple "vanilla-plus" packs (color grading,
better water/sky, waving leaves) should convert well. Flagship deferred
packs (the SEUS/BSL class) will convert partially at Tier 1 and better at
Tier 2, and some effects will simply be absent. Anyone promising 1:1
automatic conversion of arbitrary GLSL deferred pipelines into Godot
Compatibility is lying; we won't.

## Build order

1. Tier 0 built-ins first (zoom, dynamic lights, emissive, sky/fog/water
   pass) — every platform benefits, no pack format needed.
2. Pack loader + settings schema + terrain/sky/water/entity slots (Tier 1).
3. CTM/random/emissive texture-pack metadata (with the texture-pack docs).
4. Tier 2 Compositor passes for desktop/SteamVR.
5. Converter last, against the finished native format, with the report.
