# Party Modes (`party_spleef.gd`, `party_parkour.gd`, `party_tower_defense.gd`)

Standalone isolated contributor modules for **Lane 4 (`party-modes`)** on Argutara (`v0.23.18` / `f7bb93a`).

- **Untouched files:** `godot/scripts/main.gd` is **not** edited.
- **Policy:** MIT / clean-room only, dark fantasy original names, controller + KBM parity, Director auto-run defaults to `false`, standard wave archetypes only in Tower Defense (`Husk`, `Bone Archer`, `Hollow-walker`), zero burned money on tower sell refunds.

## Isolated Modules

| Mode | File | Class | Key Features |
| :--- | :--- | :--- | :--- |
| Spleef ("Ashfall Pit") | `godot/scripts/party_spleef.gd` | `PartySpleef` | Crumbling multi-layer grid, round countdown/timer, sudden decay, elimination tracker, spectator target cycling, rematch reset, UI snapshot |
| Parkour ("Spire Ascent") | `godot/scripts/party_parkour.gd` | `PartyParkour` | Sequential checkpoints, split timer, fall-to-checkpoint respawn, deterministic leaderboard (time → falls → player_id), ghost split deltas, UI snapshot |
| Tower Defense ("Bastion Hold") | `godot/scripts/party_tower_defense.gd` | `PartyTowerDefense` | Standard wave archetypes (`husk`, `bone_archer`, `hollow_walker`), lane progress `[0.0..1.0]`, tower placement/upgrade/sell with wallet refund, lives & win/loss, UI snapshot |

## Exact Wiring Points for Gord

### 1. `godot/scripts/party_modes.gd` Registry
Preload and register each isolated module inside the party mode selector:

```gdscript
const PartySpleef := preload("res://scripts/party_spleef.gd")
const PartyParkour := preload("res://scripts/party_parkour.gd")
const PartyTowerDefense := preload("res://scripts/party_tower_defense.gd")

func create_mode_instance(mode_id: String) -> RefCounted:
	match mode_id:
		"party_spleef":
			return PartySpleef.new()
		"party_parkour":
			return PartyParkour.new()
		"party_tower_defense":
			return PartyTowerDefense.new()
		_:
			return null
```

### 2. Arena Tick Hooks
Forward `_physics_process(delta)` or server tick delta to the active mode:

```gdscript
if active_party_mode != null and active_party_mode.has_method("tick"):
	active_party_mode.tick(delta)
```

### 3. Controller / KBM UI Snapshot
Bind HUD widgets to `active_party_mode.get_ui_snapshot()` (or `get_ui_snapshot(local_player_id)` for Parkour and Tower Defense). Every module emits symmetric `input_hints.kbm` and `input_hints.controller` dictionaries.

### 4. `godot/scripts/main.gd` Preload & `sys_selftest` (Gord to wire)
```gdscript
const PartySpleef := preload("res://scripts/party_spleef.gd")
const PartyParkour := preload("res://scripts/party_parkour.gd")
const PartyTowerDefense := preload("res://scripts/party_tower_defense.gd")

# Inside sys_selftest:
failures.append_array(PartySpleef.selftest())
failures.append_array(PartyParkour.selftest())
failures.append_array(PartyTowerDefense.selftest())
```

## Honest Cuts (Out of Scope for This Patch)
- No 3D arena geometry / `.tscn` scene wrappers or particle effects yet — modules own pure deterministic gameplay state and UI snapshots.
- No multiplayer RPC replication layer wired yet (`to_dict()` / `from_dict()` is ready for snapshot sync).
- Tower Defense uses a single default lane path; multi-lane maps can be injected via `lanes` array in a follow-up patch.
- Runtime verified via Python static checks only because `godot`/`godot4` binaries are not installed in this VM.
