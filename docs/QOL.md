# QoL sweep — honest checklist

Tyler's ruling (2026-12-18): a QoL sweep, checklist kept honest
(done / not-done). "Done" here means the README or shipped docs evidence it
(through v0.18.0, Slice 16; inventory sort + minimap + mod browser + templates shipped Slice 16, many items below still not done). Items that are only *specified* in
`docs/CONTROLS.md` (the defaults table) are marked **specified** — a control
binding on paper is not proof the feature works, and this list does not
pretend otherwise. Everything else is **not done**, however standard it is
in Minecraft modpacks.

## Done

### HUD & overlays (v0.9.1 UI pass)
- [x] Hotbar bottom-center, 9 slots; hearts/hunger/XP above it
- [x] Crosshair center; target-block highlight; hold-to-break crack highlight
- [x] Chat bottom-left (T), `/` opens commands
- [x] Commands: `/tp /give /gamemode /time /weather /say /seed /party /home /help`
      (per `docs/CONTROLS.md`; Argutus plugin command names carry over)
- [x] Boss bar top; toasts top-right; recipe-unlock toasts
- [x] **Jade-style look-at panel** (J) — what am I looking at, in-world
- [x] F3 / Dev-HUD debug overlay (coords/chunk/facing/biome/FPS/seed/
      entities/blight), off by default
- [x] Pause menu (Esc); player list (Tab); perspective toggle (F5)
- [x] Biome shown in HUD (Slice 4)

### Crafting & inventory
- [x] **Shaped crafting** 2x2/3x3 grid, Minecraft recipe shapes/counts
- [x] **List crafting** (Bedrock-style): searchable recipe list,
      craftable-only filter, shift-click craft-all, unlock toasts
- [x] Crafting-style preference remembered
- [x] Inventory + 9-slot hotbar, empty-handed survival start
- [x] Drop entities with pickup; block hardness + tool speeds

### Controls & input
- [x] Controller + keyboard/mouse parity as first-class schemes
- [x] Minecraft/Thaumcraft/Argutus default bindings; Tyler override
      **G = drop (give)**, Q = cast
- [x] Fly toggle; menu-driven singleplayer / Host LAN / Join Server;
      LAN discovery broadcast; join by address

### World & systems QoL already shipped as features
- [x] Save/load of edits, player position, inventory, vitals, time
- [x] Texture-pack switching in menu; partial packs fall back per-texture;
      Minecraft pack import by dropping the zip on the window
- [x] Nostr login without passwords (local identity or linked npub +
      external signer; nsec paste signs locally, session-only by default)
- [x] Opt-in auto-update with SHA-256 verification (host not publishing yet)
- [x] Death/respawn, fall damage, eating, dawn/dusk in a 10-minute day

## Specified in CONTROLS.md, not evidenced as working

Treat these as design intent until a slice verifies them:

- [ ] Pick-block (MMB), swap offhand (F), eat key (R), interact/feed (H),
      research/book (B), texture-pack key (P — note: TEXTURE_PACKS.md says
      T; the two docs disagree, settle it in the remapping slice)
- [ ] Controller combos for F3/perspective/chat/Jade (table has gaps marked
      "finalize in the remapping slice")
- [ ] Touch control scheme (virtual stick, buttons) — designed, not shipped
- [ ] VR control scheme — designed, not shipped

## Not done

### Inventory & containers
- [x] Inventory sorting (sort by type/name/count), stack merging tidy-up — UI button + M key + controller Y + /sort (v0.22.3)
- [x] Chest/container sorting and search — chest panel sort/search/deposit/take (v0.22.3)
- [ ] Mouse-tweaks style drag-distribute, shift-click transfer between
      inventories (shift-click *craft-all* is done; transfer is not evidenced)
- [ ] Quick-stack / deposit-all / withdraw-all to nearby chests
- [ ] Item browser with uses/recipes lookup (JEI/REI-style) — the recipe
      list covers crafting, not "what is this for / what drops it"
- [ ] Shulker-style portable storage, backpacks, ender-chest equivalent
- [ ] Trash slot / void unwanted items safely

### Navigation & world info
- [ ] Minimap (and full-screen map)
- [ ] Waypoints / markers, death-point marker, coordinate sharing in chat
- [ ] Compass/clock items or HUD equivalents; in-game calendar/season display
- [ ] Light-level overlay, chunk-border overlay, spawn-proofing indicator
- [ ] Structure/biome finder or explorer maps

### Building
- [ ] Undo/redo for creative edits; copy/paste schematics in-game
- [ ] Placement preview / ghost block; precise-placement (slab/stair
      orientation control) — note variant blocks still render as cubes
      (Slice 11 honest limit), so this waits on true variant geometry
- [ ] Reach extension in creative; no-clip spectator flight polish
- [ ] Fill/clone commands evidenced end-to-end (command list above is the
      evidenced set)

### Combat, mobs & survival
- [ ] Damage indicators / health bars over mobs (Jade panel is look-at only)
- [ ] Mob spawn/despawn info, breeding cooldown timers in Jade panel
- [ ] Keep-inventory / keep-XP toggles per world; sleep-vote to skip night
- [ ] Auto-eat, auto-tool-swap (best tool for block), tool-break warning
- [ ] Armor HUD, status-effect timers HUD, saturation display

### Graphics & performance QoL
- [ ] Zoom key (OptiFine-style) — see `docs/SHADERS.md`
- [ ] Dynamic lights (held torch lights the way) — see `docs/SHADERS.md`
- [ ] Connected textures, emissive textures, custom sky — `docs/SHADERS.md`
- [ ] Render-distance / performance presets with auto-tune benchmark
      (designed in DESIGN.md extras, not shipped)
- [ ] FOV slider, view-bobbing toggle, screen-shake toggle, gamma/brightness
      slider — none evidenced in settings yet

### Accessibility & settings
- [ ] Full key/controller remapping (planned, accessibility slice)
- [ ] Text scaling, colorblind palettes, reduced motion (planned)
- [ ] Subtitles/captions for game sounds; mono audio; per-category volume
- [ ] Toggle-sprint / toggle-sneak options; mouse sensitivity + invert-Y
      evidenced in a settings screen

### Social & multiplayer
- [ ] Friends list / presence, party invites UI (party *modes* exist;
      social layer is design-only)
- [ ] Server browser (relay-published, design-only); recent/favorite servers
- [ ] Proximity voice chat (design-only; push-to-talk, mute/block, no recording)
- [ ] Skins/capes/emotes tied to npub (design-only)
- [ ] Chat history scrollback, tab-complete for commands/names, clickable
      links — none evidenced

### Meta
- [ ] Achievements/advancements tree (design-only)
- [ ] Tutorial world / first-run guidance (design-only)
- [ ] Screenshot/photo mode, replay mode (design-only)
- [ ] World list with rename/delete-confirm, per-world settings screen
      (design-only; single save + migration is the current state)
- [ ] Settings persistence beyond update opt-in + crafting preference
      (a real settings screen is the unlock for half this list)

## How to use this list

When a slice ships a QoL item, check it here in the same commit and cite
the evidence (version/screenshot/self-test). When CONTROLS.md and reality
disagree, reality wins and the doc gets fixed. No item gets checked for
"the code is shared" or "the binding exists" — only for working, verified
behaviour a player can use.
