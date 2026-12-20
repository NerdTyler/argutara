# Tutorial Quests Integration Guide (`godot/scripts/tutorial_quests.gd`)

Standalone module for **Remaining Lane 4** — data-driven 12-quest core-loop tutorial chain synced by `actor_npub` across `argutara`, `vanilla`, and `hybrid`.

Branch: `contrib/gemini/tutorial-quests` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`** (integrator's file).

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)

### 1. Preload & instance (near lines 30–37 — DO NOT shadow `class_name`!)
```gdscript
const TutorialQuestsMod := preload("res://scripts/tutorial_quests.gd")
var tutorial_quests := TutorialQuestsMod.new()
```

### 2. Core-loop action hook
Call `tutorial_quests.record_action(actor_npub, action_id, amount)` on:
`drop_item` (key `G`), `gather_material`, `craft_tool`, `place_block`, `light_hearth`, `claim_land`, `market_trade`, `equip_gear`, `recover_grave`, `cleanse_shrine`, `place_runewire`, `discover_biome`.

### 3. Reward claiming (no burned money)
```gdscript
var res := tutorial_quests.claim_reward(
	actor_npub, quest_id, systems.wallet,
	{"source_wallet_key": "treasury:starter"}) # or {"starter_grant": true}
```

### 4. Relay sync hook (`kind: 30078`, `d=argutara-tutorial`)
```gdscript
var ev := tutorial_quests.export_progress_event(actor_npub, {"ts": now_ms})
# On incoming Schnorr-verified relay event:
var ires := tutorial_quests.import_progress_event(remote_ev)
```

### 5. Save / load (`save_world` line 11521, `load_world` line 11747)
```gdscript
payload["tutorial_quests"] = tutorial_quests.to_dict()
# On load:
if payload.has("tutorial_quests"):
	tutorial_quests.from_dict(payload["tutorial_quests"])
```

### 6. Register `selftest()` in `sys_selftest()` (lines 15993–16007)
Add directly after `ModCreator.selftest()` (line 16006):
```gdscript
	var tutorial_quests_script = load("res://scripts/tutorial_quests.gd")
	failures.append_array(tutorial_quests_script.selftest())
```

## Design & Federation Rulings Checklist
- Dark-fantasy original names (*The Realm*, *Emberdeep*, *The Hollow*, *Grave-token*, *Embersteel*, *Voidglass*, *Runewire*, *Sorcery*, *Shrine of dominion*).
- Drop key = `G`; KBM + controller hints on every quest row.
- No burned money; idempotency dedup blocks double claims (`MAX_APPLIED_IDS := 8192`).
- Zero bosses; Director auto-run default OFF.
- Godot 4.8 `class_name` trap avoided (`TutorialQuestsMod` preload + `load()` in `selftest()`).
- `godot/scripts/main.gd` untouched.
