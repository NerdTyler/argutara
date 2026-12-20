# Artifacts & Relics (`artifacts-relics`)

Integration guide for Gord (Round 4, Lane 3, base `main` @ `f7bb93a` / `v0.23.18`).
Standalone clean-room, MIT-licensed module — does **not** edit `godot/scripts/main.gd`.

## Overview

`godot/scripts/artifacts_relics.gd` (`class_name ArtifactsRelics extends RefCounted`) implements:

- **12 unique dark-fantasy relics** across 6 slots (`weapon`, `armor`, `talisman`, `codex`, `banner`, `instrument`) with original Argutara lore (*Emberdeep*, *The Hollow*, *Embersteel*, *Voidglass*, *Grave-token*, *Shrine of dominion*, *Sorcery*, *Runewire*).
- **1-of-1 global uniqueness** across federated nodes (`argutara`, `vanilla`, `hybrid`).
- **Append-only provenance chain** per relic (`mint`, `transfer`, `grave_deposit`, `grave_claim`, `shrine_bind`) with contiguous custody checks and idempotency keys.
- **Grave-token safe custody** — relics never decay or burn; withdrawing from a grave requires the matching `gravetoken_id`.
- **Federation sync (`kind: 30078`)** — tags `[["d", "argutara-relics"], ["t", "argutus-fed"], ["node", node_id]]`, `{seq, instance, ts, type, prev, data}`, `idempotency-key`, `actor-npub`, LWW `seq > ts > node_id > id`, dedup cursor `MAX_APPLIED_IDS := 8192`.
- **Director auto-run default OFF** (`DIRECTOR_AUTO_RUN_DEFAULT := false`).
- **Controller / KBM UI snapshot** (`build_relic_ui_snapshot()`).
- **Zero `FileAccess` / `user://` I/O** — pure in-memory + JSON-safe `to_dict()` / `from_dict()`.

## Godot 4.8 `class_name` Trap Rules

1. **Never shadow `class_name` with a `preload` const.** Always rename the preload alias:

```gdscript
const ArtifactsRelicsMod := preload("res://scripts/artifacts_relics.gd")
```

2. **Inside `selftest()`, use `load()` and untyped vars** (never `ArtifactsRelics.new()` directly):

```gdscript
static func _selftest_artifacts_relics() -> Array:
	var _script = load("res://scripts/artifacts_relics.gd")
	if _script == null:
		return ["artifacts_relics_load_failed"]
	return _script.selftest()
```

## Wiring Points in `godot/scripts/main.gd`

Apply these hooks during integration (none are pre-applied in this patch):

### 1. Preload & Field (top of `main.gd`)

```gdscript
const ArtifactsRelicsMod := preload("res://scripts/artifacts_relics.gd")
var relics_mgr = ArtifactsRelicsMod.new("argutara")
```

### 2. `save_world` (line `11521`)

Persist the serialized state inside the world save dictionary:

```gdscript
save_data["artifacts_relics"] = relics_mgr.to_dict()
```

### 3. `load_world` (line `11747`)

Restore state on load when present:

```gdscript
if save_data.has("artifacts_relics"):
	var _relics_restore = relics_mgr.from_dict(save_data["artifacts_relics"])
	if not _relics_restore.get("ok", false):
		push_warning("artifacts_relics restore warnings: %s" % str(_relics_restore.get("errors", [])))
```

### 4. `sys_selftest` (after line `16006`)

Run the headless-safe self-test using untyped `load()`:

```gdscript
var _relics_script = load("res://scripts/artifacts_relics.gd")
if _relics_script != null:
	var _relics_fails: Array = _relics_script.selftest()
	for _err in _relics_fails:
		failures.append("artifacts_relics: %s" % str(_err))
else:
	failures.append("artifacts_relics: load_failed")
```

### 5. Federation Relay Hook

Route inbound `kind: 30078` events matching `d = "argutara-relics"` and `t = "argutus-fed"` into `relics_mgr.import_relic_event(event)`:

```gdscript
func _on_fed_event(event: Dictionary) -> void:
	if int(event.get("kind", -1)) == 30078:
		var tags: Array = event.get("tags", [])
		for tag in tags:
			if typeof(tag) == TYPE_ARRAY and tag.size() >= 2 and str(tag[0]) == "d" and str(tag[1]) == "argutara-relics":
				relics_mgr.import_relic_event(event)
				return
```

Publish outbound mutations with:

```gdscript
var ev: Dictionary = relics_mgr.export_relic_event(relic_id, event_type, actor_npub)
relay_publish(ev)
```

## Catalog Summary (12 Unique Relics)

| ID | Name | Slot | Origin |
| --- | --- | --- | --- |
| `ashen_signet` | Ashen Signet | `talisman` | Emberdeep |
| `voidglass_astrolabe` | Voidglass Astrolabe | `instrument` | The Hollow |
| `embersteel_aegis` | Embersteel Aegis | `armor` | Emberdeep |
| `hearthkeepers_bell` | Hearthkeeper's Bell | `instrument` | Shrine of dominion |
| `ledger_of_oaths` | Ledger of Oaths | `codex` | Shrine of dominion |
| `lantern_of_vigil` | Lantern of Vigil | `talisman` | The Hollow |
| `hollow_edge_halberd` | Hollow-Edge Halberd | `weapon` | The Hollow |
| `cinder_pin_stiletto` | Cinder-Pin Stiletto | `weapon` | Emberdeep |
| `pall_of_emberdeep` | Pall of Emberdeep | `armor` | Emberdeep |
| `grimoire_of_runewire` | Grimoire of Runewire | `codex` | Emberdeep |
| `standard_of_ashwatch` | Standard of the Ashwatch | `banner` | Shrine of dominion |
| `pennant_of_hollow` | Pennant of The Hollow | `banner` | The Hollow |

## Provenance & Custody APIs

- `mint_relic(relic_id, holder_id, holder_type, ts, reason, idempotency_key, origin_node)`
- `transfer_relic(relic_id, to_id, to_type, ts, reason, idempotency_key, origin_node)`
- `deposit_in_grave(relic_id, grave_holder_id, grave_token_id, ts, reason, idempotency_key)`
- `claim_from_grave(relic_id, claimant_id, claimant_type, grave_token_id, ts, reason, idempotency_key)`
- `bind_to_shrine(relic_id, shrine_id, ts, reason, idempotency_key)`
- `verify_provenance(relic_id)` / `verify_all_provenance()`
- `list_relics_by_holder(holder_id)` / `list_relics_by_slot(slot)`
- `export_relic_event(relic_id, event_type, actor_npub, idempotency_key)`
- `import_relic_event(event)`
- `build_relic_ui_snapshot(focus_holder_id, selected_relic_id)`
- `to_dict()` / `from_dict(d)`
- `selftest()` (static)

## Input Bindings (from `build_relic_ui_snapshot()`)

- **KBM:** `Tab` cycle slot, `Up/Down` move, `Enter` inspect, `G` claim from grave, `B` bind to shrine, `Esc` close.
- **Controller:** `LB/RB` cycle slot, `D-Pad` move, `A` inspect, `X` claim from grave, `Y` bind to shrine, `B` close.

## Honest Cuts (Scope Boundaries)

- No 3D meshes, icon sprites, or Godot Control scene (`.tscn`) — UI snapshot data only.
- No live relay transport or signature verification inside this standalone module (relay hook provided for Gord).
- No gameplay stat modifiers / Sorcery effect execution — catalog metadata and custody invariants only.
- No automatic Director spawning (`director_auto_run` defaults to `false`).
