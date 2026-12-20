# NPC Dialogue Integration Guide (`godot/scripts/npc_dialogue.gd`)

Standalone module for **Round 6, Lane 1** — branching conversation trees, reputation gates (`"access, never power"`), `argutus-npcs` §24.2 local barks, and §73 quest hook emission.

Branch: `contrib/gemini/npc-dialogue` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`**.

## Plugin Alignment & Flagged Ambiguity
- Verified against `docs/PLUGIN_SCOPE.md` (`f7bb93a`) and `NerdTyler/argutus-npcs` (`48b6640`, `SPEC.md`).
- **Ambiguity flagged explicitly:** `argutus-npcs/SPEC.md` contains **zero** branching dialogue trees. This module adds lightweight branching trees for `docs/QUEUE.md` while strictly honoring the plugin's actual rules:
  - Reputation is **access, never power** (never modifies tax, rate, damage, or payout).
  - Local barks (§24.2) use `radius_blocks: 24`, max `3`/NPC/day, priority `unpaid_wage > tourism_report > role_flavor`, and `bridge_excluded: true` (never bridged via Nostr).
  - Quest hooks mirror §73 (`C4 -> C2 -> C1 -> F1 -> C5` priority) and fail soft if MMO/tutorial consumers are absent.

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)
1. **Preload & instance (lines 30–37 — DO NOT shadow `class_name`!):**
   ```gdscript
   const NpcDialogueMod := preload("res://scripts/npc_dialogue.gd")
   var npc_dialogue := NpcDialogueMod.new()
   ```
2. **Conversation / bark hooks:** call `start_conversation()` / `choose_option()`, drain emitted hooks via `drain_quest_hooks()`, and deliver `select_bark()` strictly as local chat (`bridge_excluded == true`).
3. **Relay sync (`kind: 30078`, `d=argutara-dialogue`):** `export_dialogue_event()` / `import_dialogue_event()`.
4. **Save / load (`save_world` line 11521, `load_world` line 11747):** persist under `payload["npc_dialogue"]`.
5. **Selftest (`sys_selftest`, after line 16006):**
   ```gdscript
   var npc_dlg_script = load("res://scripts/npc_dialogue.gd")
   failures.append_array(npc_dlg_script.selftest())
   ```
