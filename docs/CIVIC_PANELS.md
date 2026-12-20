# Civic Panels Integration Guide (`godot/scripts/civic_panels.gd`)

Standalone module for **Round 9, Lane 1** — graphical 4-tab Godot 4 panel suite deepening Diplomacy, Court, Faith, and Tournaments with controller + KBM parity (`UI-09`/`UI-10`/`UI-11`).

Branch: `contrib/gemini/civic-panels` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`**.

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)
1. **Preload & mount on `CanvasLayer` (DO NOT shadow `class_name`!):**
   ```gdscript
   const CivicPanelsMod := preload("res://scripts/civic_panels.gd")
   var civic_panels := CivicPanelsMod.new()
   civic_panels.node_id = "argutara"
   civic_panels.actor_npub = nostr_identity.npub
   civic_panels.build_ui()
   hud_layer.add_child(civic_panels)
   civic_panels.visible = false
   civic_panels.action_requested.connect(sys_on_civic_action_requested)
   ```
2. **Bind snapshots:**
   ```gdscript
   civic_panels.bind_tab_snapshot("diplomacy", faction_diplomacy.build_diplomacy_ui_snapshot(fid))
   civic_panels.bind_tab_snapshot("court", justice_court.build_docket_ui_snapshot())
   civic_panels.bind_tab_snapshot("faith", faith_rituals.build_shrine_ui_snapshot(shrine_id))
   civic_panels.bind_tab_snapshot("tournaments", tournaments.build_bracket_ui_snapshot(tour_id))
   ```
3. **Handle `action_requested(intent)`:** route `intent["idempotency_key"]`, `intent["treasury_recipient"]`, `intent["tab"]`, and `intent["action"]` through your exactly-once handler and relay publisher.
4. **Selftest (`sys_selftest`, after line 16006):**
   ```gdscript
   var civic_script = load("res://scripts/civic_panels.gd")
   failures.append_array(civic_script.selftest())
   ```
