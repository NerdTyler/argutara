# Argutara UI parity audit — Minecraft menu layout, clean-room

Tyler ruling (2026-12-19): Minecraft menus/UI layout 1:1, clean-room
**observed layout only**, original art/font/gothic identity, modern UX,
controller parity (controller must be able to *select* in menus, not
just move focus).

Audit only. No code was changed to produce this file. Line numbers are
`godot/scripts/main.gd` as read 2026-12-19 afternoon EST, while main
integration was in progress elsewhere (working tree dirty:
`main.gd`, `updater.gd` modified; several untracked `docs/*.md` and
`godot/scripts/*.gd`). Re-anchor line numbers before patching; function
names are the stable reference.

## Clean-room boundary

- Reference is the **observed layout** of modern Minecraft Java Edition
  menus (title / Select World / Play Multiplayer / Options / Game Menu /
  survival inventory / crafting table / Advancements / Statistics):
  element order, grouping, proportions, footer placement, focus flow.
- No Mojang textures, fonts, logo, splash text, sounds, or code. All
  Argutara art stays original/procedural, font must be an original or
  OFL-licensed face, gothic tint stays.
- Generic functional labels ("Singleplayer", "Options", "Back to
  Game") are layout, not assets; Argutara-specific labels stay.
- Where Argutara has systems Minecraft does not (Nostr identity, relay
  worlds, party modes, updater, JEI-style index, sort, study/trade),
  parity means: the Minecraft-shaped skeleton stays 1:1 and the extra
  system docks into it (half-button, icon row, side panel, subpage) —
  it does not push the skeleton down or replace a footer.

## Verdict

Skeleton is recognizably Minecraft-shaped on title, worlds, servers,
options grid, pause, and inventory — several screens are one
rearrangement away. Two screens do not exist (Advancements,
Statistics are toast stubs). The recurring breaks are not art, they
are structure:

1. **One shared scroll column for every menu page** (`build_menu`,
   12348) instead of Minecraft's header / list / pinned-footer screens.
   Headings and Back scroll away; pages grow downward instead of
   switching screens (create/edit world, direct connection, add/edit
   server are inline expansions, not screens).
2. **Options exists twice**: the title Options tree
   (`build_options_subpages`, 12137) and a divergent pause "Settings"
   box (`build_hud`, ~7968) with different controls. Pause Options
   must open the same Options screens.
3. **Controller focus is linear, not spatial**, and initial focus is
   wrong on most pages (see §1.3): D-pad left/right does the same
   thing as up/down, B does nothing before a world starts, and
   `show_menu_page` (11980) grabs the first *direct* Button child, so
   worlds lands on Back, multiplayer on Host LAN, options on
   Difficulty.
4. **No bundled font and only Buttons are themed.** Sliders,
   checkboxes, line edits, and scrollbars render stock Godot — the
   single biggest "not 1:1" tell after layout.
5. **Inventory panel is a scrolling document**, not a fixed container
   screen: recipe book, chest, study, trade, sort, and status all
   append below the hotbar, and the JEI panel is always docked right.
   The Minecraft part (armor / model / 2×2 / 9×3 / hotbar) is already
   in the right order.

| Screen | Status | One-line gap |
|---|---|---|
| Title | ◐ close | Extra rows push the stack; splash is a row, not an overlay; status labels append below Quit |
| Singleplayer (Select World) | ◐ close | No search/icon rows; create/edit inline; dead toggles; footer is a 3×2 grid, no Cancel |
| Multiplayer | ◐ close | Correct two footer rows, then a duplicate address field + second Join below them |
| Options | ◐ close | Correct 2-column grid buried under duplicated controls; subpages single-column; pause has a second settings screen |
| Pause (Game Menu) | ◐ close | Correct order, but icon row is dead toasts, no Open to LAN, Adv/Stats are stubs, panel is a tall box |
| Inventory | ◐ closest | Right skeleton; scrolls, recipe book below instead of left, offhand unwired, slot focus invisible |
| Crafting table | ◐ close | 3×3 correct; left-aligned in a scroll panel, proximity-based instead of opened-block state |
| Advancements | ○ missing | Button shows a toast; 14 flat achievements, no tree screen |
| Statistics | ○ missing | Button shows the same toast; no counters tracked at all |

Status key: ● 1:1 layout, ◐ skeleton present with named gaps,
○ stub/missing. Nothing is ● yet; inventory is nearest.

---

## 1. Global UI system (applies to every screen)

### 1.1 Geometry / GUI scale

Minecraft layout: a fixed logical GUI scale. Menu column is 200
logical units wide, buttons 20 high with 4-unit gaps, half-buttons
98 wide; the whole column centers and scales in integer steps with
window size (GUI Scale option: Auto/1–4). List screens are
full-window: header at top, list fills the middle, footer buttons
pinned to the bottom. Container screens are fixed-size panels
(survival inventory 176×166 logical) centered, never scrolling.

Argutara now: `layout_responsive` (7671) clamps fixed pixel panels —
menu 480×760, craft 520×560, pause 400×620 — inside a 1280×720
`canvas_items`/`expand` stretch (`godot/project.godot`). Buttons are
42–46 px high (`style_mc_buttons` floor 42, 7620; title/pause set 46),
separation 8. UI Scale cycles `content_scale_factor` 0.75–1.5
(`cycle_ui_scale`, 7730), which scales the 3D view's canvas too, not
just GUI logical units.

Gaps:

- At 1280×720 the menu column is ~480 px wide where Minecraft at
  GUI scale 2–3 is 400–600 px — close — but button height/gap ratio
  is off (46+8 vs Minecraft's 20+4 scaled: at scale 2, 40+8; scale 3,
  60+12). Argutara reads slightly squat and crowded vertically
  because extra rows were added, not because buttons are wrong.
- Pause panel height is forced to `minf(620, vp.y-48)` (layout_responsive)
  regardless of content: `docs/pause-menu.png` shows ~40% empty black
  box under the last button. Minecraft pause has no panel box at all —
  buttons float over the blurred world.
- Menu panel is one 480-wide column for list screens too, so world /
  server rows are narrow text buttons instead of full-width list rows.

Exact patches:

- **UI-01 (P1)** Introduce a logical unit: `ui_unit()` returning
  `clampf(minf(vp.x/640.0, vp.y/360.0), 1.0, 4.0) * ui_scale`, and
  derive menu column width `200*u`, button height `20*u` (min 40 px
  for touch), gap `4*u`, half-button `(200*u - 4*u)/2`. Keep the
  current pixel sizes as the `u=2.3` case so 1280×720 barely moves;
  the win is ultrawide/portrait/TV behaving like a GUI scale instead
  of a clamped box.
- **UI-02 (P1)** Pause: drop the forced height — size to content
  (`custom_minimum_size.y = 0`, no `_place` height), keep width
  `200*u`. Optionally drop the panel background to transparent like
  title (12354) so buttons float over `PauseBlur`; keep a faint
  vignette if readability needs it. Acceptance: pause screenshot at
  1280×720 shows no empty box below the last button.
- **UI-03 (P2)** UI Scale option relabel to Minecraft-shaped steps
  (Auto / 1 / 2 / 3 / 4) mapping onto `ui_unit()` multiplier instead
  of `content_scale_factor`, so it does not rescale HUD anchors
  unpredictably. Keep 0.75× available as "Small" for phones.

### 1.2 Theme, font, backdrop

Minecraft layout: one button style everywhere (normal / hover /
disabled), slider-buttons with the value inside the label, toggle
buttons reading "Label: ON/OFF", dark translucent list background,
dirt-texture background on submenu screens, rotating panorama only on
title, blurred world behind pause.

Argutara now: `style_mc_buttons` (7620) themes Buttons only —
beveled grey, blue hover/focus, gold 3 px focus ring, rounded 6 px,
shadow, 1.03 hover/focus scale tween. That modern gothic read is
good and stays. But:

- **No font is loaded anywhere** (no `FontFile`/`.ttf` reference in
  `main.gd` or `project.godot`); every label is Godot's default face
  at assorted sizes (title 58, headings 24, buttons 17/19, body
  13–15). Minecraft's identity is half font. This is the largest
  single parity gap that is not layout.
- `HSlider`, `CheckBox`, `LineEdit`, `ScrollContainer` scrollbars are
  unthemed stock Godot (options subpages, identity, join field,
  search fields). They read as a different game.
- Disabled buttons get a dark background but no disabled font color;
  selected list rows (toggle-mode world/server rows) use the
  "pressed" style, which is darker than normal — selection reads as
  *less* highlighted. Minecraft selected row gets a light outline.
- Hover/focus scale tween (7620) transforms buttons inside containers;
  in grids/rows this can overlap neighbors and fight focus visuals.
  Modern UX yes, but cap it to title/pause or drop scale on
  list/grid buttons.
- Backdrop: one static procedural panorama (`make_panorama_texture`,
  10675; `build_menu_backdrop`, 10734) behind **every** menu page.
  Minecraft: panorama on title only; Select World / Multiplayer /
  Options sit on a dark tiled background with a darker list band.
  Argutara subpages over a bright panorama hurt list readability.
- `style_mc_buttons` is re-run over whole panels on every inventory
  refresh (5749) and menu build; it re-creates StyleBoxes each time
  and connects tweens once via meta. Works, but a Theme resource
  would make per-state fixes (disabled text, selected row) one place.

Exact patches:

- **UI-04 (P0)** Bundle one OFL display/gothic face for title +
  headings and one OFL readable face for body/buttons (or one family,
  two weights), set as project theme default font, keep sizes.
  Record license in `THIRD_PARTY_LICENSES.md`. Acceptance: no stock
  Godot glyphs on any audited screen; splash/title read gothic.
- **UI-05 (P0)** One `Theme` resource (built in code is fine) styling
  Button (all states incl. `font_disabled_color`), HSlider (track/
  grabber), CheckBox (original check art), LineEdit (dark inset,
  gold caret/focus), ScrollBar (thin, gothic), Label shadow defaults.
  Replace recursive `style_mc_buttons(panel)` calls with theme
  assignment; keep the function as the theme builder.
- **UI-06 (P1)** Selected-row style: toggle-mode rows get
  `pressed` = blue-grey fill + gold/white 2 px outline (mirror the
  focus ring), distinct from hover. Acceptance: selected world/server
  is identifiable in a screenshot without the "▶" prefix.
- **UI-07 (P1)** Backdrop per page class: title = panorama (slow pan
  optional, modern), list/options pages = dark gothic tile/stone
  background (original procedural texture, darkened), pause =
  existing blur. `show_menu_page` switches backdrop visibility.
- **UI-08 (P2)** Remove scale tween from buttons inside
  GridContainer/list rows; keep on title/pause primary buttons, or
  replace with border/brightness lift everywhere (no layout motion).

### 1.3 Controller parity (global)

Minecraft (console/Bedrock-shaped) expectation + Tyler ruling:
D-pad/stick moves selection spatially, A selects/activates, B goes
back one screen, LB/RB switch tabs/adjust, selection is always
visible, first selection on a screen is the primary action.

Argutara now: `controller_menu_input` (12987) — A activates focused
BaseButton / toggles CheckBox / cycles OptionButton, B calls
`back_action()` only `if started`, LB/RB adjust a focused Slider,
D-pad moves focus. Selftest covers A-activation only (~16076).

Gaps, exact:

- **D-pad is linear, not spatial.** 13028 computes `side` then ignores
  it except left/top = previous, right/bottom = next in tree order
  (`find_next/prev_valid_focus`). In a 2-column options grid, Right
  goes to the next button in row order (visually down-left wrap), and
  Down goes right. In inventory, Down moves one slot right, not one
  row down. This is the core "can select" failure.
- **B does nothing pre-game.** 13015: `if started: back_action()`.
  On title subpages (worlds/multiplayer/options/identity) B is dead;
  only the on-screen Back button works. Also `back_action` (7577)
  knows pause/panels, not menu-page history — there is no back stack.
- **Initial focus is wrong on most pages.** `show_menu_page` (11985)
  grabs the first *direct* Button child. Page children are mostly
  containers, so: main → Singleplayer ✓; identity → Log In ✓;
  party → mode cycle ✓; **worlds → Back** (list/grid nested);
  **multiplayer → Host LAN Game** (rows nested); **options →
  Difficulty** (FOV/render rows and checkbox precede it, grid nested);
  options subpages → first direct button, often a cycle button or
  Back when the page is sliders/checkboxes only (opt_music,
  opt_controls, opt_chat, opt_access have no direct Button until
  Back). Pause is correct (`set_pause_visible`, 8144 → Back to Game).
  Inventory open grabs nothing on first open (see §7).
- **No left-stick navigation, no key repeat** on D-pad hold, no focus
  memory when returning to a page (always first button), sliders
  adjust only via LB/RB (D-pad Left/Right on a focused slider moves
  focus away instead of adjusting — opposite of menu convention),
  LineEdit focus + A does nothing (no on-screen keyboard route;
  identity/join/search fields are controller-dead-ends), and focus
  scrolling inside `menu_scroll` relies on Godot defaults rather
  than ensuring the focused control is visible.
- Focus visibility: buttons have the gold ring ✓; **slots do not**
  (`slot_style`, 7504, returns the same style for normal/hover/
  pressed/focus/disabled) — controller slot selection is invisible
  except the tooltip. See §7.

Exact patches:

- **UI-09 (P0)** Spatial D-pad: use Godot focus neighbors properly —
  either set `focus_neighbor_*` when building grids/lists/rows, or in
  `controller_menu_input` pick the focusable control whose rect
  center is nearest in the pressed direction (dot-product cone).
  Delete the `side`-then-ignore code. Acceptance selftest: in
  options grid, Down from "Skin Customization…" lands on
  "Video Settings…" (same column), Right lands on "Music & Sounds…";
  in inventory, Down from inv slot 0 lands on inv slot 9.
- **UI-10 (P0)** Menu back stack: `show_menu_page` pushes history;
  B (and Esc pre-game) pops to the previous page, B on main does
  nothing. `back_action` checks menu stack when `not started`.
  Acceptance: title → Options → Video → B → Options → B → title,
  focus restored to the button that opened each page.
- **UI-11 (P0)** Explicit initial focus per page: store a
  `menu_focus[page] = Control` when building (worlds → Play Selected
  World or selected row; multiplayer → Join Server; options → FOV
  slider or Skin; each subpage → first control incl. sliders/
  checkboxes). `show_menu_page` grabs that, falling back to a
  recursive first-focusable search (not direct children only).
- **UI-12 (P1)** Left stick = D-pad with 0.5 threshold + repeat
  (initial 350 ms, then 120 ms); D-pad Left/Right adjusts a focused
  slider/toggle-cycle instead of moving focus; LB/RB switch tabs
  where tabs exist (create-world Game/World/More, advancements/
  statistics when built) and keep slider adjust as fallback.
- **UI-13 (P1)** LineEdit + A opens `DisplayServer` virtual keyboard
  where available; on desktop, A focuses and shows a hint. Never
  leave A as a no-op on a focused control.
- **UI-14 (P1)** After any focus grab inside a ScrollContainer,
  `ensure_control_visible(focused)`. Add selftests for UI-09/10/11
  beside the existing controller-A probe (~16076) and
  `options_selftest` (12296).

---

## 2. Title screen

Minecraft layout: logo centered in the top third, yellow splash
overlapping the logo's lower-right, rotated, gently pulsing. Below:
Singleplayer / Multiplayer / Realms stacked full-width; then
Options | Quit Game as half-buttons, flanked by small square
language and accessibility icon buttons. Version bottom-left,
copyright bottom-right. Nothing else.

Argutara now (`build_menu` main page, 12374–12472): "ARGUTARA" text
label 58 px, splash as its own right-aligned row under the title
(rotated -0.06, yellow, original splash lines ✓), subtitle
"login is your Nostr account", identity label, five full-width
buttons — Singleplayer, Multiplayer, Relay Worlds (same destination
as Multiplayer, 12412), Party Modes, Texture Packs (cycles in place,
does not open a page) — icon row `@ Login | ⟳ Updates | v<version>`
(3×110), Options | Quit Game half row ✓, version bottom-left ✓,
"Free & open source (MIT)" bottom-right ✓. Then `update_status_label`
and `menu_status` are appended to the main vbox (12837–12853), i.e.
below Quit, inside the scroll column. Screenshot
`docs/menu-title.png` (v0.22.5, predates the Relay Worlds rename)
shows the stack filling the full height with "Listening for LAN
servers…" under Quit.

Status: ◐. The Minecraft spine (title → splash → Single/Multi →
Options|Quit → corner labels) is present; extra Argutara rows push
it from "top-third logo, centered stack" to "full-height column".

Gaps / exact patches:

- **UI-15 (P1)** Splash becomes an overlay anchored to the title's
  lower-right (absolute `_place` relative to title rect, rotation
  -0.35 rad-ish, scale pulse tween), not a layout row. Frees one row
  and matches the observed composition.
- **UI-16 (P1)** Title becomes original logo art (procedural/vector
  wordmark + pine mark, gothic) as a TextureRect, or at minimum the
  UI-04 display font at larger size with letter-spacing. Plain
  default-font caps is the weakest identity element on screen.
- **UI-17 (P1)** Collapse the five-button stack to Minecraft shape
  without losing features: Singleplayer / Multiplayer / Relay Worlds
  as the three full-width buttons (Relay Worlds is the Realms slot —
  it already is, functionally); Party Modes | Texture Packs as a
  half-button row under them (Texture Packs opens the Resource Packs
  page instead of blind-cycling); then Options | Quit Game. Identity
  state moves into the icon row / subtitle area: `@ Login` icon
  button left of Options row, language + accessibility icon buttons
  right of it (Minecraft's flanking icons), Updates/version as a
  small button beside the bottom-left version label. Subtitle +
  identity label merge into one line under the splash
  ("Logged in as …" / "Not logged in — login is your Nostr account").
- **UI-18 (P1)** `menu_status` / `update_status_label` move out of
  the vbox to a fixed bottom-center toast/status line above the
  corner labels; they must never change the stack height. LAN
  listening state belongs on the multiplayer screen anyway.
- **UI-19 (P2)** Quit Game hidden/disabled on web/mobile exports
  where quit is meaningless; Options expands full-width there.
- Controller: initial focus Singleplayer ✓; after UI-17, D-pad order
  must follow visual rows (UI-09), B on main = no-op ✓.

## 3. Singleplayer — Select World

Minecraft layout: "Select World" header, search field under it,
scrolling list (each row: world icon thumbnail left, name bold,
grey detail line — mode, date, version), selected row outlined,
double-click plays. Footer, two rows: Play Selected World |
Create New World; Edit | Delete | Re-create | Cancel. Create and
Edit are separate screens (create has Game / World / More tabs in
current versions); Delete is a confirm screen.

Argutara now (worlds page, ~12560–12700; `refresh_world_list` 9341;
`world_list_action` 9407): heading "Select World" ✓, list in a
220 px scroll, rows are 54 px toggle buttons with two text lines
(name; seed · mode · difficulty · hardcore · visibility · last
played · KB), click selects only ✓ (Tyler ruling), double-click
plays ✓, detail label under list, actions as a **3-column grid**:
Play / Create / Edit / Delete / Re-create / Export, Back below.
Create and Edit expand **inline** in the same scroll page. Create
has Game/World/More tabs ✓ shape, but seed field, cycle-world
button, visibility, sync-to-relay, and fork buttons sit *outside*
the tabs below them, and there is no Cancel for create/edit.

Status: ◐.

Gaps / exact patches:

- **UI-20 (P0)** Dead toggles: Game-tab "Allow Commands", World-tab
  "World Type / Generate Structures / Bonus Chest" only change
  their own text (~12620); `create_world` receives name/seed/mode/
  difficulty/hardcore only. Wire them into world creation or remove
  them. A 1:1-looking control that does nothing is worse than a
  missing one.
- **UI-21 (P1)** Footer shape: Play Selected World | Create New
  World on row one; Edit | Delete | Re-create | Cancel on row two
  (Cancel = Back to title). Export moves into Edit screen (or a
  small icon button) — it is not a Minecraft footer slot. Footer
  pinned outside the scroll (UI-03 structure, §1.1): header +
  search fixed top, list fills, footer fixed bottom.
- **UI-22 (P1)** Search field under the header filtering
  `refresh_world_list` by name; sort by last-played descending
  (verify current order — index order today). Row layout: 48–64 px
  original world icon (procedural from seed — biome/pine glyph)
  left, name line, detail line; drop seed/KB from the row into the
  Edit screen or detail label (Minecraft rows don't show seed).
- **UI-23 (P1)** Create/Edit become their own menu pages
  (`create_world`, `edit_world`) with Back/Cancel returning to the
  list and focus restored; seed field inside World tab, visibility/
  sync/fork inside More tab, cycle-world button deleted (it belongs
  to no Minecraft screen and mutates `current_world` from the list).
  Delete becomes a confirm page/dialog naming the world (replace
  two-click arm, or keep arm + red "Click again" state styled as
  danger — confirm page is the 1:1 shape).
- **UI-24 (P1)** Disabled states: Play/Edit/Delete/Re-create/Export
  disabled with no selection (today they no-op silently); Create
  always enabled. Initial controller focus = selected row or Play
  (UI-11; today Back).
- Keep: click-selects-only, double-click plays, settings only via
  Edit — already Tyler-ruled and Minecraft-shaped.

## 4. Multiplayer — Play Multiplayer

Minecraft layout: "Play Multiplayer" header, server list rows
(icon left; name; MOTD; player count + ping bars right), LAN
servers appear in the same list, footer two rows:
Join Server | Direct Connection | Add Server;
Edit | Delete | Refresh | Cancel. Direct/Add/Edit are separate
screens with name/address fields.

Argutara now (multiplayer page, ~12495–12558; `refresh_server_list`
9479; `server_list_action` 9507): heading "Multiplayer / Relay
Worlds", 200 px list, rows are toggle buttons with
"▣ name players ping / MOTD" text, detail label, then the two
correct footer rows ✓ (Join | Direct | Add; Edit | Delete |
Refresh), **then** Host LAN Game button, always-visible address
LineEdit prefilled `127.0.0.1:<port>`, a second
"Join Server (LAN / self-hosted)" button, and Back.

Status: ◐ — footer rows are already 1:1; everything below them is
the gap.

Gaps / exact patches:

- **UI-25 (P1)** Delete the below-footer block. Direct Connection →
  its own page (address field + Join/Cancel). Add Server → page
  (name + address + Done/Cancel). Edit → same page prefilled
  (today Edit overwrites name with the address text, 9528). Join
  Server uses the selected row only. Host LAN moves to pause
  "Open to LAN" (§6, its Minecraft home) and/or a half-button beside
  Refresh; it is not a title-multiplayer footer item.
- **UI-26 (P1)** Row layout: icon slot left (original glyph; relay
  worlds get the pine mark), name + MOTD two lines, right-aligned
  players "3/20" and ping bars/text. Today players/ping are static
  "—" for saved servers and Refresh only redraws + relabels
  (9538): Refresh must re-ping/discover (LAN discovery already runs;
  surface discovered LAN servers as rows, grouped under a
  "Local network" separator like Minecraft).
- **UI-27 (P1)** Delete confirm (page or dialog), Join/Edit/Delete
  disabled with no selection, Cancel in footer row two (Back button
  below the footer goes away). Initial focus Join Server (today
  Host LAN). Header "Play Multiplayer"; relay worlds keep their
  identity in row MOTD/icon, not the header.
- Keep: click selects, double-click joins ✓; relay/no-home-IP note
  in detail label ✓ (move to Direct page footer).

## 5. Options

Minecraft layout: "Options" header; top row FOV slider | (online/
notifications toggle); 2-column grid: Skin Customization, Music &
Sounds, Video Settings, Controls, Language, Chat Settings,
Resource Packs, Accessibility Settings, Credits & Attribution,
Telemetry/Privacy; Done footer pinned bottom. Subpages: same
2-column button grid, sliders are full/half-width slider-buttons
with "Label: value" text, toggles are cycle buttons
("Label: ON/OFF"), Done returns. Controls page is a scrollable
keybind list (click → press key). Language is a scrollable list.
Resource Packs is two-pane (Available | Selected) with move arrows.
Skin page shows the player model with part toggles.

Argutara now (options page ~12705–12830; `build_options_subpages`
12137; `options_selftest` 12296): the 2-column grid exists with the
right ten labels in the right order ✓ — but above it: FOV slider
row, Render Distance slider row, auto-tune checkbox, Difficulty
button, Hardcore checkbox, Clouds button; below it: texture-pack
cycle, auto-update checkbox, Check for Updates, Version switch,
Fullscreen, UI Scale, Animal Sounds toggle; then Back. The page
scrolls. Subpages are single-column: label+slider rows
(`opt_slider`, value not shown in label), checkboxes
(`opt_toggle`), cycle buttons for language/colorblind/skin tone/
clouds/shader. Controls page = sensitivity + invert + static help
text; the only remap in the game (drop key) lives in pause
Settings. Skin page = tone cycle, no preview. Packs page = cycle
button. Credits = static paragraph. Privacy page carries the
auto-update toggle.

Status: ◐. Grid is right; root page is overfull with duplicates of
subpage controls, and pause duplicates the whole thing (§6).

Gaps / exact patches:

- **UI-28 (P0)** One Options implementation. Pause Options opens
  these same pages with a return target of pause (UI-10 stack
  handles it); delete `pause_settings_box` controls (graphics, UI
  scale, sounds, music, fullscreen, colorblind, controls text, drop
  remap) and move anything unique (drop-key remap) into Controls.
- **UI-29 (P1)** Root page to Minecraft shape: header; FOV slider
  (half) | Difficulty button (half — Argutara's world rule, and it
  is where Minecraft puts difficulty in pause; keep one home:
  pause World Options *or* here, not both — recommend pause only,
  FOV | UI Scale here); the existing 2-column grid; Done footer
  pinned. Everything else moves to its subpage: Render Distance/
  auto-tune/Clouds/Fullscreen/UI Scale → Video (several already
  duplicated there — delete root copies); Animal Sounds → Music &
  Sounds (already there); texture-pack cycle → Resource Packs page;
  auto-update/Check for Updates/Version → Privacy page renamed
  "Privacy & Updates" or its own grid slot replacing nothing —
  grid is full, so Privacy page it is; Hardcore → World Options
  (pause) / Edit World, not global Options.
- **UI-30 (P1)** Subpage shape: 2-column grid of half-width controls;
  sliders become slider-buttons with value in the label
  ("FOV: 75", "Music Volume: 80%") — `opt_slider` gains a value
  formatter; checkboxes become "Label: ON/OFF" cycle buttons
  (controller A already toggles CheckBox, keep that path for the
  new buttons); Done footer pinned, not Back-at-scroll-end.
- **UI-31 (P1)** Controls page: real keybind list — rows
  "Action … Key", click/Enter/A then press key/button to rebind,
  Esc cancels, Reset button; include controller bindings column or
  section. Minimum viable: the actions already hardcoded in
  `_unhandled_input` (13113+) + drop key, persisted like
  `user://drop_key.txt`. Static help text becomes a footer line.
- **UI-32 (P2)** Language page: scrollable list of languages with
  selected outline (cycle button is controller-hostile and hides
  choices). Skin page: player figure preview (reuse
  `player_figure_texture`, 5416) + tone cycle + part toggles if
  skin parts exist. Resource Packs: two-pane Available/Selected
  list with move buttons (cycle button cannot show pack names —
  today it doesn't even update its own label, cf. opt_packs 12255).
  Credits: scrollable credits text. Accessibility: keep
  colorblind/subtitles/reduce-flashing, add GUI scale + narrator/
  high-contrast slots only if real.
- Keep: every grid button opens a real page, settings apply
  immediately and persist, `options_selftest` click-through —
  extend it to assert root page has no duplicate controls and pause
  Options lands on the same page.

## 6. Pause — Game Menu

Minecraft layout: "Game Menu" header over blurred/dimmed world;
Back to Game full-width; Advancements | Statistics half-buttons;
(small feedback/report icon row in current versions);
Options | Open to LAN half-buttons; Save & Quit to Title
full-width (Disconnect in multiplayer). Singleplayer world pauses.
Difficulty selector appears in the menu in current versions.

Argutara now (`build_hud` pause, 7891–8123; `set_pause_visible`
8125; `pause_action` 8197): blur overlay ✓, panel box 400×620,
"Game Menu" ✓, update label row, Back to Game ✓,
Advancements | Statistics ✓ shape (toast stubs, §9–10), icon row
`@ Identity | ⟳ Updates | ▣ Worlds` — **all three only toast their
own label** (7944), Options | World Options, Save & Exit to Title
(relabels Disconnect for clients ✓), Exit World Without Saving
(hidden for clients ✓, confirm dialog ✓). World Options sub-box:
seed label, difficulty, hardcore, keep-inventory. Settings sub-box:
the duplicate options of §5. No Open to LAN. Simulation keeps
running in singleplayer pause (`_process` started-block, ~13400,
gates player input via `gameplay_input_blocked` but not mobs/
day-night/scheduled ticks) — verify before patching; Minecraft
pauses the integrated server.

Status: ◐.

Gaps / exact patches:

- **UI-33 (P0)** Dead icon row: wire or remove. Minecraft-shaped
  wiring: Identity → identity page (return to pause), Updates →
  updater check with status in the update label, Worlds → world
  list is wrong mid-game; replace with Map (M key exists) or remove
  the row entirely and let Options | Open to LAN sit directly under
  Advancements | Statistics, which is the exact Minecraft stack.
- **UI-34 (P1)** Options | Open to LAN row: Open to LAN starts host
  on the current world (reuse `start_host`, 10789) with a small
  confirm (port, allow commands/cheats toggle if real); disabled/
  relabeled when already hosting or in client mode. World Options
  keeps difficulty/hardcore/keep-inventory/seed but moves behind
  its own half-button paired with Options only if Open to LAN gets
  its row — exact stack: Back to Game; Advancements | Statistics;
  Options | Open to LAN; World Options | Save & Exit… no — keep
  Save & Exit full-width last (Minecraft), World Options as a
  half-button with Exit Without Saving:
  Back / Adv|Stats / Options|Open to LAN / World Options|Exit
  Without Saving / Save & Exit to Title. Client mode: Open to LAN
  and World Options disabled, Exit Without Saving hidden, Save &
  Exit → Disconnect full-width.
- **UI-35 (P1)** Panel box → content-height (UI-02); update label
  only occupies a row when there is update text. Settings sub-box
  deleted per UI-28; World Options Back returns focus to World
  Options button.
- **UI-36 (P1)** Singleplayer pause actually pauses sim (mobs,
  day/night, scheduled ticks, fluids) while pause/options/
  advancements/statistics are open; host/client keep running
  (Minecraft behavior). Gate in `_process` on
  `mode == "single" and pause_panel.visible` (plus sub-screens).
- Controller: initial focus Back to Game ✓; B/Start resumes ✓
  (`back_action`); D-pad spatial per UI-09 (half-button rows are
  where linear focus visibly fails).

## 7. Inventory (survival)

Minecraft layout: fixed panel, no title (only "Crafting" label over
the 2×2); left column 4 armor slots, player model in an inset box
center-left (head follows cursor), offhand slot below-left of the
model; recipe-book icon button left of the crafting grid; 2×2 grid,
arrow, result slot; main inventory 9×3, small gap, hotbar 9×1;
slot labels dark grey; active status effects extend a panel to the
right; panel never scrolls; creative mode swaps to tabbed item
picker with search.

Argutara now (`build_craft_panel` 5357; `refresh_craft_panel`
5479–5753; `toggle_craft_panel` 5874; mouse model in
`inventory_mouse.gd`): dark gothic scroll panel 520×560, title
"Inventory", top row = armor column (40 px slots) + armor/toughness/
set-bonus text + offhand slot, player figure 72×168 + name, Crafting
label + 2×2 (44 px, slots [0,1,3,4] of the 3×3) + arrow + result
(52 px), "Recipe Book ▶" full-width button under the grid, always-on
Effects text (Hollowing/Aether/Veil), main 9×3 (48 px), "Hotbar"
label, hotbar 9×1 with selected outline ✓, Sort row, then
conditionally recipe book (search + craftable checkbox + 9-col
recipe grid), chest grid, status note, study grid, villager trade
grid — all appended in the same scroll. JEI panel (288×560) docks
right whenever inventory is open (`build_jei_panel`, 5818).
`docs/inventory-layout.png` shows the result: correct skeleton,
scrollbar present, result slot stretched tall, JEI panel competing
for width.

Status: ◐, closest screen. Slot mouse behavior (pick/place, half,
shift quick-move, drag distribute, double-click gather, number
swap, cursor stack) is already Minecraft-shaped in
`inventory_mouse.gd` — layout is the gap, not interaction.

Gaps / exact patches:

- **UI-37 (P0)** Slot focus/hover invisible: `slot_style` (7504)
  ignores state. Focus = gold 3 px border, hover = white 2 px,
  pressed = inset/darker, disabled = dimmed icon. This is the
  controller-selection visibility Tyler asked for, on the screen
  where it matters most.
- **UI-38 (P0)** First controller open has no focus:
  `toggle_craft_panel` (5890) grabs first direct Button child of
  `craft_list` — there is none (title/top_row/grids/sort_row are
  containers) — and `inv_mouse.restore_focus()` only restores a
  previous slot in controller mode. Patch: on open, focus inv slot
  0 (or last focused) and set `inv_mouse.focused` accordingly;
  D-pad spatial across armor/model/craft/main/hotbar (UI-09);
  verify A/X/Y routing order between `controller_menu_input`
  (main `_input`) and `inventory_mouse._global_input` (cursor view)
  so A on a slot does exactly one of {pressed.emit, left_click} —
  today both handlers can see the same A press; armor/result/recipe
  buttons rely on `pressed`, plain slots on `left_click`.
- **UI-39 (P1)** Fixed panel, no scroll for the survival skeleton:
  panel height fits armor/model/craft + 9×3 + hotbar at the chosen
  slot size; drop "Inventory" title and "Hotbar" label (Minecraft
  has neither; keep "Crafting"); armor stats/set bonuses move to
  armor-slot tooltips + one compact line under the model, not under
  the armor column pushing offhand down; Effects panel only when an
  effect is active, docked right of the panel (Minecraft shape),
  Hollowing/Aether/Veil as effect rows with icons.
- **UI-40 (P1)** Offhand slot is display-only: built with
  `slot_button` (5528), not `inv_mouse_slot`, count read from the
  inventory dict. Wire it as a real partition (`offhand`, size 1)
  so cursor pick/place, shift-click, and F-swap all agree; armor
  slots likewise accept cursor-placed armor (today click-to-equip-
  best/first only, `armor_slot_clicked` 5452 — keep as shift-click
  behavior, add cursor place/swap + shift-equip from inventory).
- **UI-41 (P1)** Recipe book to Minecraft position: small icon
  button left of the 2×2; opening it docks a panel **left** of the
  inventory (search top, craftable toggle, category tabs, recipe
  grid), click fills the crafting grid (ghost preview if missing
  ingredients) instead of crafting instantly from the list
  (5685). JEI index: keep, but toggleable (key/button) and docked
  right only when open — always-on JEI + recipe book + inventory
  cannot all be 1:1 at 1280 wide; default JEI closed, recipe book
  is the Minecraft surface. Remove unlock-toast side effect from
  panel refresh (5678) — unlock on ingredient gain, not on render.
- **UI-42 (P1)** Result slot: fixed square (screenshot shows it
  stretched vertically by the row), click picks result onto cursor
  (shift = craft-all to inventory, already present); durability bar
  under item icon in `slot_button` when gear durability applies;
  count label bottom-right ✓ keep; tooltip first line item name,
  drop the appended "(argutus) · click: recipe + uses" on every
  slot (7587) — JEI hint belongs in JEI, not every tooltip.
- **UI-43 (P2)** Inventory growth: `INV_MIN=27` but partitions grow
  by rows forever (`inventory_mouse.gd` `_grow`), so the grid can
  exceed 9×3 and force scroll. Minecraft fixes 27 + hotbar.
  Decide: cap at 27 with overflow to drops/chest (1:1), or keep
  grow as a named modern deviation with the extra rows in a
  clearly separate scroll region below the hotbar. Do not let it
  silently break the fixed panel.
- **UI-44 (P2)** Creative inventory: when game mode is creative,
  E opens tabbed item picker (categories + search + 9×5 grid +
  hotbar row, click = full stack on cursor) instead of survival
  panel; JEI grid is 80% of this already. Player model: head/eyes
  follow cursor (modern touch, cheap with the figure texture) and
  model sits in an inset box, name label removed.
- Keep: sort row (modern UX, dock it as small icon buttons right of
  the main grid or under JEI, not a full row pushing height),
  long-press tooltip on touch, cursor stack rendering.

## 8. Crafting table

Minecraft layout: same fixed panel; "Crafting" title top-left;
recipe-book icon button; 3×3 grid, arrow, result centered in the
top area; main 9×3 + hotbar below. No armor/model. Opened from the
placed block; walking away closes it.

Argutara now: `refresh_craft_panel` with `at_table = near_workbench()
and no chest open` (5491) — armor/model hidden ✓, 3×3 grid ✓,
arrow/result ✓, then the same appended sort/recipe/chest/study/
trade scroll content; craft box is left-aligned in the top row with
Effects text to its right; `open_workbench` (6590) just opens the
panel — no table position is recorded, and pressing E near any
workbench opens the 3×3 even when the player wanted inventory.

Status: ◐.

Gaps / exact patches:

- **UI-45 (P1)** Record opened container state explicitly:
  `open_container = {kind: "crafting_table", cell: Vector3i}` set by
  `open_workbench(cell)`, cleared on close; E/Y always opens
  survival inventory (2×2), table interaction opens 3×3; auto-close
  when player moves > 6 blocks from cell (Minecraft behavior) or
  cell is broken. Same mechanism generalizes chest (today
  `open_chest_cell` sentinel) and future furnace/anvil screens,
  which should each get their Minecraft container layout rather
  than appending to this panel.
- **UI-46 (P1)** Center the 3×3 + arrow + result block in the panel
  width; recipe-book icon left of grid (UI-41); no Effects text,
  sort row, study, or trade content on the crafting screen (study/
  trade get their own screens or docked panels — villager trade is
  its own Minecraft screen shape: offer list left, trade slots
  right; today it appends under inventory when a villager is near).
- **UI-47 (P2)** Shift-click result craft-all ✓ exists; add
  recipe-book click-to-fill for 3×3 (UI-41) and grid-clear returns
  items to inventory on close ✓ (`inv_mouse_close`, 5402 — verify
  2×2 slots [0,1,3,4] and 3×3 both return, including when closing
  via B/Start/Esc paths in `close_top_panel`, 7553).

## 9. Advancements

Minecraft layout: full screen from pause; category tabs across the
top (icon + label, selected tab raised); large pannable tree area
with tiled background per category; nodes connected by lines —
square frame = advancement, rounded = goal, spiky = challenge;
completed nodes colored, incomplete greyed; hover/focus shows
title + description tooltip; Done button bottom-center. Toast +
chat announcement on completion.

Argutara now: `Extras.ACHIEVEMENTS` (`godot/scripts/extras.gd`, 9)
— 14 flat entries [id, name, description], no parent/category/icon/
frame type. `unlock_achievement` (9792) sets a bool in
`achievements` dict, toasts "Advancement: …", chat line ✓. Pause
button (7927) toasts `"<label>: N achievements · XP level …"` —
identical text for Advancements and Statistics. No screen, no
persistence found for `achievements` (not in save paths searched),
no progress criteria beyond the unlock call sites.

Status: ○ missing screen; data model is a flat list.

Exact patches:

- **UI-48 (P1)** Data: extend entries to
  `{id, name, desc, parent, category, icon_item, frame}` with
  original Argutara categories (e.g. Chronicle / Delving / Sorcery /
  Dominion — original names/art, tree shape is the observed
  layout). Persist unlocked + date in world save; load on world
  entry. Existing 14 map onto the tree (First Steps root, Timber →
  Stone Age, etc.).
- **UI-49 (P1)** Screen: `build_advancements_panel()` full-screen
  overlay from pause (return to pause on Done/B/Esc): tab row top,
  pannable canvas (drag mouse, right-stick/D-pad node focus for
  controller, LB/RB switch category), node frames drawn original
  gothic (square/rounded/spiky silhouettes), connector lines,
  completed = gold/colored, locked = grey, focus/hover tooltip
  panel with name + description + "Completed <date>" if done.
  Done button pinned bottom-center. Acceptance: controller-only
  path pause → Advancements → switch tab → focus node → read
  tooltip → B back to pause with focus on Advancements button.
- **UI-50 (P2)** Completion toast top-right with icon + title
  (today text-only toast label, 8227 — add icon slot), chat line
  keep.

## 10. Statistics

Minecraft layout: full screen from pause; tabs General / Items /
Mobs; scrollable table (stat name left, value right; Items/Mobs are
per-item/per-mob columns: mined/crafted/used/broken/picked up/
dropped; killed/killed-by), column headers sort; Done bottom.

Argutara now: same toast stub as Advancements (7927). No counters
exist: no play-time, blocks broken/placed, deaths, kills, distance,
or per-item counts are tracked in `main.gd` (only XP level and mode
are shown, because that is all the toast has).

Status: ○ missing screen and missing data.

Exact patches:

- **UI-51 (P1)** Counters: `stats` dict persisted per world
  (general: play time, deaths, jumps, distance walked/flown/swum,
  blocks broken/placed, items crafted, mobs killed, damage dealt/
  taken, XP gained; items: per-item mined/crafted/used/picked/
  dropped; mobs: per-type killed/killed-by). Increment at existing
  choke points (break/place in `update_editing`, `craft`/
  `craft_grid_result`, `damage_player`, `apply_mob_damage`, pickup
  in `update_drops`, death in `damage_player` path) — one
  `stat_add(key, n)` helper, no per-site dict poking.
- **UI-52 (P1)** Screen: `build_statistics_panel()` from pause,
  tabs General | Items | Mobs (LB/RB + click), scrollable rows
  name/value, sortable column headers on Items/Mobs, Done pinned
  bottom, B/Esc returns to pause with focus restored. Values
  formatted (time as h:mm, distance in m/km). Acceptance:
  break 3 blocks, craft 1 item, open Statistics — counts match;
  relaunch world — counts persist.

---

## Patch order (suggested slices)

1. **Focus first (Tyler's controller ruling):** UI-09, UI-10,
   UI-11, UI-37, UI-38 + selftests. Small, unblocks every screen.
2. **Theme/font:** UI-04, UI-05, UI-06. One slice, every screen
   moves at once.
3. **Screen structure:** header/list/pinned-footer for worlds,
   multiplayer, options (+ subpages), UI-02 pause height, UI-07
   backdrops. Then per-screen footers UI-21/25/29/34.
4. **Options unification:** UI-28, UI-30, UI-31.
5. **Dead controls:** UI-20, UI-33, UI-40. (Anything that looks
   clickable must work.)
6. **Inventory/crafting fixed panel:** UI-39, UI-41, UI-42, UI-45,
   UI-46; decide UI-43.
7. **Advancements + Statistics:** UI-48–52 (data first, screens
   second; both return to pause).
8. **Title composition:** UI-15–18 (after theme/font, it is mostly
   rearrangement).

## Evidence / references

- Code read: `build_menu` 12348, `build_options_subpages` 12137,
  `show_menu_page` 11980, `refresh_world_list` 9341,
  `refresh_server_list` 9479, `build_hud` 7744 (pause 7891),
  `set_pause_visible` 8125, `pause_action` 8197,
  `build_craft_panel` 5357, `refresh_craft_panel` 5479,
  `toggle_craft_panel` 5874, `style_mc_buttons` 7620,
  `slot_button`/`slot_style` 7583/7504, `layout_responsive` 7671,
  `controller_menu_input` 12987, `unlock_achievement` 9792,
  `godot/scripts/inventory_mouse.gd` (slot model + controller slot
  input), `godot/scripts/extras.gd` ACHIEVEMENTS.
- Screenshots already in tree (may lag current code):
  `docs/menu-title.png`, `docs/menu-worlds.png`,
  `docs/menu-multiplayer.png`, `docs/menu-options.png`,
  `docs/pause-menu.png`, `docs/inventory-layout.png`,
  `docs/crafting-table-layout.png`, `docs/menu-minecraft.png`.
- Existing tests to extend: `options_selftest` (12296), controller-A
  probe (~16076), `inventory_mouse.gd` selftest (conservation).
