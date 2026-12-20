# Argutara UX pass — map claim overlay + menu/controller audit

Lane C, 2026-12-19, base `main` @ `8e94a59` (v0.23.19), branch
`contrib/gord/ux-pass`. Companion to `docs/UI_PARITY.md` (layout
audit, still accurate — re-verified below, not repeated in full).
Clean-room: observed Minecraft menu layout/behavior only, original
art, no Mojang assets/code/names in-game.

What this lane changed: `godot/scripts/map_ui.gd` only, plus this
doc and `docs/qa/ux-map-claims.png`. `main.gd` untouched — §2 is
the exact wiring for Gord. Everything in §3–§5 is audit: ranked,
with the function/line to patch. Line numbers are `main.gd` @
`8e94a59`; parallel lanes were editing this checkout during the
audit, so re-anchor by function name before patching.

## 1. Landed: claim overlay drawing (`map_ui.gd`)

`claim_protection.build_map_overlay()` data now draws. API:

```gdscript
map_ui.set_claim_overlay(overlay)   # build_map_overlay() Dictionary
map_ui.clear_claim_overlay()
map_ui.set_claims_visible(on)       # also the side-panel toggle
map_ui.overlay_query_center()       # Vector2: map centre / player
map_ui.overlay_query_span()         # int: visible blocks, clamped
map_ui.claim_shape_count()          # int, for tests/status
```

Drawing rules (original palette, `CLAIM_COLORS`):

- **Player claims**: solid outline, translucent fill. **Site
  claims**: dashed outline (phase carried across polygon segments —
  per-segment dashes rendered solid, caught in the staging shot).
  **Contested sites**: red, thicker dash.
- **Colour is stable**: FNV-1a hash of faction (else owner/id) into
  an 8-colour palette, so a faction keeps its colour across maps
  and sessions. Same faction player+rect claims match.
- **Circles and rects**: entries with `radius`/`claim_radius` draw
  circles; entries carrying `rect` (Rect2 or `[x,z,w,h]`), `min`+
  `max`, or `half_extents` draw rects. Today's
  `build_map_overlay` only emits circles; rect support is for
  future plot-style claims and is selftested. Radius-less junk
  entries are dropped, never drawn as a dot at origin.
- **Clipped** to the map rect (Sutherland–Hodgman,
  `clip_polygon_to_rect`), so a huge claim never paints over the
  side panel/HUD. Sites draw first, player claims on top, then
  markers, then the player arrow.
- **World map labels**: name, plus `faction · government · tax N%`
  (+ `contested`) when the claim is ≥52 px on screen; name-only at
  ≥34 px; smaller/off-centre claims get no label (legend count +
  `/claim info` cover them). Minimap: fill+outline only, no labels.
- **Side panel**: `Claims: ON/OFF` toggle button + legend line
  with live counts (`2 player · 2 site claim(s)`), in the focus
  chain like every other side-panel control.
- **Map controller parity** (was mouse-only): right stick pans,
  LT/RT zoom while the world map is open; opening the map grabs
  focus on "Add marker here" (previously no focus owner, so D-pad
  did nothing on first open). B-close already worked via main
  `back_action()` → `close_top_panel()`.

Evidence:

- `MapUi.selftest()` extended (normalize player circle/rect/site/
  contested, junk drop, colour determinism, centred/edge-clipped/
  far/rect screen polygons with exact coordinates, set/toggle/
  clear). Isolated run: `MAP_UI SELFTEST PASS`. It is already
  registered in `sys_selftest()` (`main.gd:16066`), no new wiring.
- Screenshot `docs/qa/ux-map-claims.png` (1280×720, Xvfb staging
  script driving `MapUi` directly with sample claims — synthetic
  terrain, labelled sample data; focus ring visible on
  "Add marker here"). The in-game `--shot=map` staging cannot show
  claims until §2 wiring lands; that is the honest cut, see §6.
- Full `--selftest` gate: **not clean, and not from this lane.**
  Baseline stash run: 1 failure (`threaded-mesh: frame budget
  blown`, timing). With this lane + two parallel lanes' uncommitted
  edits in the same checkout: craft/threaded-mesh failures, zero
  map/claim failures. Re-run the full gate on a clean tree after
  integrating all lanes before publishing.

## 2. Exact `main.gd` wiring points (Gord)

One refresh helper + three call sites. Nothing else.

```gdscript
# Near sys_tick (main.gd:16396). Refresh at the existing 0.25 s
# tick; build_map_overlay iterates claims + cached sites, cheap.
func refresh_claim_overlay() -> void:
	if map_ui == null or claim_protection == null:
		return
	var c: Vector2 = map_ui.overlay_query_center()
	map_ui.set_claim_overlay(claim_protection.build_map_overlay(
		Vector2i(floori(c.x), floori(c.y)),
		map_ui.overlay_query_span(),
		sites_near(floori(c.x), floori(c.y))))
```

1. `sys_tick()` beside the existing map update (`main.gd:16421`):
   after `map_ui.set_player(player_pos, yaw)` add
   `refresh_claim_overlay()`. This covers minimap, world map,
   panning (query centre follows the map), and claim changes
   within 0.25 s.
2. `run_claim_command()` (`main.gd:11157`): after successful
   `create`/`release` + `save_world()`, call
   `refresh_claim_overlay()` for instant feedback; fix the stale
   `"overlay on M map data"` list text (`:11180`) to
   `"Claims: %d (see M map)"`.
3. Screenshot staging `stage_screenshot()` `cli_shot == "map"`
   (`main.gd:13957`): after `set_world_open(true)` add a sample
   claim + `refresh_claim_overlay()` (staging-only, labelled like
   the mods sample), so `--shot=map` proves the overlay in-game.

Caveat to state in the commit: `sites_near()` covers 3×3 regions
(512-block regions) around the query centre, so site claims more
than ~768 blocks from the map centre are absent when panned far
at low zoom. Player claims have no such limit. Widening
`sites_near` for the overlay query is a perf call, not a UX one.

## 3. Controller audit — every menu

How input actually routes today (verified in code + two empirical
probes): `controller_menu_input()` (`main.gd:13056`, from `_input`)
handles A/B/LB/RB/D-pad when `menu_context()` (`:13051`: not
started, pause, craft, or world map) and chat is closed. Child
`_input` runs before the root's and `set_input_as_handled()` stops
propagation (probed) — so `inventory_mouse`'s cursor view wins
A/X/Y/LB/RB inside the craft panel, and main wins everywhere else.
Outside `menu_context`, Godot's built-in `ui_*` actions are the
only controller path, and only if something has focus.

| Menu | Open by pad | Initial focus | A activates | B back | Focus order | Verdict |
|---|---|---|---|---|---|---|
| Title main | — (boot) | Singleplayer ✓ | ✓ | n/a (correct no-op, but see P0-2) | linear tree order | ◐ |
| Select World | A on Singleplayer | **Back** ✗ | ✓ (rows select; double-click play is mouse-only, Play button covers it) | **dead** ✗ | linear; grid row-major | ✗ |
| Create/Edit world (inline) | A on Create/Edit | stays on Create/Edit, section opens below | ✓ | **dead**; no Cancel | tabs→fields after grid buttons | ✗ |
| Multiplayer | A | **Host LAN** ✗ | ✓, but Join uses address field, not selected row (P0-5) | **dead** ✗ | linear | ✗ |
| Party Modes | A | mode cycle ✓ | ✓ | **dead** ✗ | linear | ◐ |
| Identity (login) | A on @ Login | Log In (skips npub field) | ✓ button; **field A = dead** (no keyboard) | **dead** ✗ | field reachable via D-pad Up wrap | ✗ |
| Options root | A | **Difficulty** ✗ (FOV/render sliders + checkbox above it) | ✓ | **dead** ✗ | linear through 2-col grid | ✗ |
| Options subpages ×10 | A on grid | tone/clouds/lang/pack/colorblind ✓; **Back** on Music/Controls/Chat/Credits/Privacy ✗ | ✓ buttons; slider A = handled no-op; checkbox A double-emits (P0-4) | **dead** ✗ | linear | ✗ |
| Pause main | Start | Back to Game ✓ | ✓ (Adv/Stats/icon row = toast stubs) | ✓ resume | linear; half-rows read as sequence | ◐ |
| Pause Settings / World Options | A on Options/World Options | **none grabbed** ✗ | unreachable until focus recovered | **closes whole pause** ✗ (should return to pause main) | — | ✗ |
| Exit-without-saving confirm | A | dialog default | ✓ likely (focus = dialog button) | **closes pause behind dialog** ✗ | — | ✗ |
| Inventory / crafting / chest / trade / study | Y or X | **none on first open** ✗ (LB/RB slot-cycle is the only way in) | ✓ slot pick/place once focused (cursor view); ✓ buttons | ✓ close | D-pad linear (Down = one slot right); LB/RB linear cycle | ✗ |
| Recipe book (in inventory) | D-pad to button + A | — | ✓ | ✓ (whole panel) | search field A dead | ◐ |
| JEI item index | opens with inventory | none | ✓ item buttons if reached | ✓ (whole panel) | linear; search rebuilds panel per keystroke, focus lost (P1-6) | ✗ |
| World map | **no pad binding** (M/N keys, `/map`) | Add marker here ✓ (this lane) | ✓ side-panel buttons; rename field A dead | ✓ close | linear side list; right-stick pan + LT/RT zoom (this lane) | ◐ |
| Chat | D-pad Right in gameplay | field ✓ | send = keyboard Enter only; no pad send/VK | ✓ close (B/Start) | n/a | ◐ |
| Relay mod browser | **no pad binding** (`/mods` chat command) | **none** ✗ | Godot `ui_accept` only if focus exists — it doesn't | **dead** (not in `menu_context`/`close_top_panel` B path… Esc works via `close_top_panel`) | — | ✗ |
| Mod creator wizard | **no pad binding** (`/mod` command) | first control ✓ (own focus chain, the model to copy) | Godot defaults (not in `menu_context`) | **dead** ✗ | chained top-to-bottom ✓ | ◐ |
| Nostr auth panel (multiplayer) | server challenge | **none** ✗ | ✗ pad-dead; paste field needs keyboard anyway | **dead, no close button at all** | — | ✗ |
| Loading / death | — | n/a (no controls; death = toast + grave, auto-respawn) | — | — | — | ✓ |
| Touch layer | touch | buttons are focusable — can steal pad focus on hybrid devices | — | pause btn ✓ | — | ◐ |

## 4. Ranked gaps — controller (patch in this order)

**P0-1. D-pad is linear, not spatial** (`controller_menu_input`,
`main.gd:13097`): computes `side`, then ignores it — Left/Up =
previous, Right/Down = next in tree order. In the 2-column options
grid Down moves right; in inventory Down moves one slot right, not
one row down; half-button rows (Options|Quit, Adv|Stats) traverse
as a sequence. This is the core "controller can move but not
select" failure Tyler ruled on. Fix: spatial pick (nearest
focusable centre in the pressed direction, dot-product cone) over
visible focusables in the active panel, or set `focus_neighbor_*`
at build time (mod_creator's `_chain_focus` is the in-repo
pattern, but spatial beats chained for grids). Selftest: options
grid Down from Skin → Video, Right from Skin → Music; inventory
Down from slot 0 → slot 9. (= UI_PARITY UI-09.)

**P0-2. B is dead before a world starts** (`main.gd:13084`:
`if started: back_action()`), and there is no menu back stack:
`show_menu_page()` (`:12049`) doesn't record history, `back_action`
(`:7582`) doesn't know menu pages. Every title subpage (worlds,
multiplayer, party, identity, options + 10 subpages) is B-dead;
Esc pre-game likewise (`_unhandled_input` returns at
`not started`, `:13141`). Fix: page history stack in
`show_menu_page`, B/Esc pops it, focus restored to the opener;
B on main = no-op. (= UI-10.)

**P0-3. Initial focus wrong/absent** — `show_menu_page` grabs the
first *direct* Button child (`:12054`), so nested lists/grids/
sliders are skipped: worlds→Back, multiplayer→Host LAN,
options→Difficulty, Music/Controls/Chat/Credits/Privacy→Back.
Worse: `toggle_craft_panel` (`:5879`) same pattern over
`craft_list`, whose direct children are containers/labels — **no
focus at all on first controller open**; A/D-pad do nothing, only
LB/RB slot-cycle (cursor view) recovers. `pause_action`
settings/world_options/settings_back (`:8202`) grab nothing, and
hiding the focused button drops focus to null. Relay browser and
auth panel grab nothing. Fix: explicit per-page/panel initial
focus (worlds→selected row or Play; multiplayer→Join; options→FOV
slider; subpages→first control incl. sliders/checkboxes;
inventory→inv slot 0 or last focused; pause sub-boxes→first
control, Back returns focus to Options/World Options button;
relay→search or Close; auth→field), recursive-first-focusable as
fallback. (= UI-11, UI-38.)

**P0-4. A on a CheckBox double-emits `toggled`**
(`main.gd:13067`): setting `button_pressed` already emits
`toggled` (probed), then the code emits it again. Today's
handlers are mostly idempotent setters so it hides; the music
toggle (`opt_music`, `:12241`) survives only by its guard. Fix:
set `button_pressed` only, delete the manual emit. One line.

**P0-5. Multiplayer Join ignores the selected server**
(`server_list_action`, `:9514`): "Join Server" and "Direct
Connection" both connect to `join_field.text` (prefilled
`127.0.0.1:<port>`), never the selected row. Select Relay Worlds,
press Join, connect to localhost. Fix with the UI-25 footer
cleanup: Join = selected row, Direct = its own page with the
field, Add/Edit = own pages (Edit currently overwrites the server
name with the address text, `:9534`).

**P0-6. Menu-context fallthrough fires gameplay actions.**
When `controller_menu_input` returns false (focus null, focus not
a slider for LB/RB, A on LineEdit), `_unhandled_input` gameplay
bindings still run while panels are open: LB/RB cycles the hotbar
behind pause/map; D-pad Down eats, Up interacts, Left casts,
Right opens chat over pause (focus-null case, P0-3); Y opens
inventory over the world map (no map guard, `:13124`); X likewise
(guard covers craft/pause, not map/relay/auth). Fix: in
`_unhandled_input`, early-return joypad gameplay when
`menu_context()` or relay/mod-creator/auth visible, except the
explicit B/Start/Y/X panel toggles with full guards.
`gameplay_input_blocked()` (`:8760`) also omits map/relay/
mod-creator/auth — WASD moves the player behind the world map.

**P1-1. B/Esc granularity in pause**: B in Settings/World Options
closes the whole pause (`back_action` only knows pause visible);
B with the exit-confirm dialog up closes pause behind the dialog.
Fix: `back_action` unwinds one level: dialog → sub-box → pause →
panel → game. Same for Esc.

**P1-2. `menu_context()` incomplete** (`:13051`): relay browser,
mod creator, auth panel excluded, so A/B/D-pad rely on Godot
defaults + whatever focus exists. Add them (and JEI is covered by
craft), give each initial focus (P0-3) and a B path
(`close_top_panel` already handles relay; mod creator/auth need
adding — auth also needs a visible Cancel/Disconnect button).

**P1-3. No pad route to map / mods / mod creator.** World map is
M/N/`/map`; relay browser and wizard are chat commands. Minecraft
shape: pause menu gains Map (replacing the dead ▣ Worlds toast,
UI-33) and Mods entries; gameplay pad binding for map (e.g.
Back/View tap = map, hold = player list — decide with Tyler,
CONTROLS.md currently assigns Back twice: player list and save).

**P1-4. LineEdit A is a dead end everywhere** (identity npub,
join address, world name/seed, JEI/recipe/chest search, map
rename, chat, auth paste): A returns false, no virtual keyboard.
Fix: A on LineEdit → `DisplayServer.virtual_keyboard_show` where
available + focus/caret; desktop shows a "keyboard needed" hint.
Never a silent no-op. (= UI-13.) Chat also needs a pad send path
(A = send when field focused? decide; B already closes).

**P1-5. Slider ergonomics**: A on a focused slider is a handled
no-op (`:13078`); D-pad Left/Right moves focus away instead of
adjusting; only LB/RB adjust (range/20 steps). Fix: Left/Right
adjust focused slider/toggle-cycle, LB/RB keep adjust + switch
tabs where tabs exist (create-world Game/World/More,
Advancements/Statistics when built). (= UI-12.)

**P1-6. Rebuild-on-type focus loss**: JEI search
(`refresh_jei_panel`, `:5838`) rebuilds the whole panel on every
`text_changed`, destroying the focused LineEdit — first keystroke
kills focus/caret, mouse and pad alike. Recipe-book/chest search
inside `refresh_craft_panel` have the same shape. Fix: rebuild
only the grid, or restore focus+caret after rebuild (inventory
already has `restore_focus` for slots; extend the pattern).

**P1-7. Slot focus invisible** (`slot_style`, `:7509`): same
StyleBox for normal/hover/pressed/focus/disabled. Controller slot
selection shows only via tooltip. Fix: focus = gold 3 px border,
hover = white 2 px, pressed = inset, disabled = dimmed.
(= UI-37.) Selected world/server rows likewise read *less*
highlighted (pressed = darker); add outline style. (= UI-06.)

**P1-8. Toggle-button A doesn't set pressed state**:
`pressed.emit()` on world/server rows and create-world tabs runs
the handler but not the toggle visual; selection state and
`button_pressed` diverge. Fix: for toggle-mode BaseButtons, flip
`button_pressed` (emits `toggled`) and emit `pressed`, or route
rows through one select function that sets both.

**P2-1.** No left-stick menu navigation, no D-pad key repeat
(hold = one step), no focus memory returning to a page, no
`ensure_control_visible` after focus grabs inside scroll
containers (options/worlds pages can focus off-screen controls).
(= UI-12/UI-14.)

**P2-2.** Focus hygiene on close: `set_pause_visible(false)` /
panel closes don't release focus; HUD hotbar slot buttons and
touch buttons are focusable, so Space (jump + `ui_accept`) can
activate a stale focused control. Set HUD/touch buttons
`focus_mode = FOCUS_NONE`, release focus on panel close.

**P2-3.** Docs/help drift: `docs/CONTROLS.md` says D-pad Right =
drop and cycle-focus; code opens chat (`:13122`). Options Controls
help text says "B inventory"; code B = back, Y/X = inventory.
Back button is assigned player-list and save. Fix docs + help
text when P1-3 bindings are decided. (Not edited here — outside
lane; flagged for Gord.)

## 5. Minecraft layout adoption — delta check

Re-verified against current code: `docs/UI_PARITY.md` stands.
Nothing in v0.23.14–19 closed its P0s. Confirmed still live, in
patch order (UI_PARITY IDs): spatial focus/back-stack/initial
focus (UI-09/10/11, = P0-1/2/3 above); slot focus (UI-37);
no bundled font + Buttons-only theming, stock sliders/checkboxes/
line-edits/scrollbars (UI-04/05 — map side panel in this lane's
screenshot shows it too: stock buttons, no `style_mc_buttons`);
selected-row outline (UI-06); one shared scroll column instead of
header/list/pinned-footer, create/edit/direct/add as inline
expansions (UI-21/23/25); dead controls — create-world Allow
Commands/World Type/Structures/Bonus Chest change only their own
text (UI-20), pause icon row toasts its own label (UI-33),
Advancements/Statistics toast stubs with no screens/counters
(UI-48–52), title Texture Packs blind-cycles instead of opening
Resource Packs, opt_packs button label never updates;
Options duplicated (title tree vs pause Settings box, UI-28) and
root page overfull with subpage duplicates (UI-29); inventory is
a scrolling document, recipe book below instead of left, JEI
always docked, offhand display-only (UI-39/40/41); crafting
proximity-based not opened-block state (UI-45); title stack
pushed full-height by extra rows, splash a row not overlay,
status labels appended below Quit (UI-15/17/18); pause panel
forced 620 px with empty box, no Open to LAN (UI-02/34);
singleplayer pause doesn't pause the sim (UI-36, verify first).

Suggested slices (unchanged from UI_PARITY, controller first):
1. P0-1…P0-6 + P1-1 focus/back/fallthrough, with selftests (§6).
2. Theme/font (UI-04/05/06) — every screen moves at once.
3. Header/list/pinned-footer structure + per-screen footers.
4. Options unification (UI-28/30/31), dead controls (UI-20/33/40).
5. Inventory/crafting fixed panel (UI-39/41/45).
6. Advancements + Statistics (UI-48–52). Title composition last.

## 6. Proposed selftests + honest cuts

Add beside the existing controller-A probe (`main.gd:~16161`) and
`options_selftest` (`:12365`): spatial D-pad in options grid +
inventory (P0-1); B pops title→options→video→options→title with
focus restored (P0-2); initial focus per page incl. inventory
first-open and pause sub-boxes (P0-3); CheckBox A emits `toggled`
exactly once (P0-4); Join uses selected row (P0-5); LB/RB and
D-pad gameplay actions inert while pause/map open (P0-6); B in
pause Settings returns to pause main (P1-1).

Honest cuts:

- Overlay is **module-complete, not wired live** until §2 lands;
  in-game `--shot=map` cannot show claims yet. Screenshot is a
  staging harness with synthetic terrain/sample claims, not a
  live world.
- Rect claims: drawing + selftest only; no system emits rect
  claims today.
- Controller pan/zoom + map focus: code + screenshot focus ring;
  **not tested with a physical pad** in this lane. Same for the
  whole §3 table — code-read + input-order/checkbox probes, no
  hardware pass. Tyler's pad playtest is the verdict.
- Full selftest gate polluted by parallel-lane edits (§1);
  isolated `MapUi.selftest()` PASS is this lane's gate evidence.
- Audit only for §3–§5: no `main.gd`, version, or publish changes
  in this branch.
