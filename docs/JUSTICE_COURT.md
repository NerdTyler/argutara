# Justice & Court System (`justice-court`) — Integration Guide

Branch: `contrib/gemini/justice-court` (base `main` @ `f7bb93a` / `v0.23.18`)
Module: `godot/scripts/justice_court.gd` (`class_name JusticeCourt extends RefCounted`)
License: MIT (clean-room implementation for Argutara)

## Design Guarantees (Tyler's Rulings)

- **Zero burned money**: Every fine, restitution, escrow deposit, bounty claim payout, and bounty cancellation refund must name a valid non-burn recipient wallet or faction treasury. Missing or burn-like destinations (`""`, `"burn"`, `"burned"`, `"null"`, `"none"`, `"void"`, `"sink"`, `"zero"`, `"0x0"`) return `status: "rejected_burn"` without mutating balances or recording a dedup ID.
- **Uniform tax rates**: `get_uniform_tax_rate(gov_type)` matches the uniform schedule (`fascist`: 10%, `oligarchy`: 1%, `anarchist` / `warband` / `wilderness`: 0%, default: 5%).
- **Director auto-run default OFF**: `DIRECTOR_AUTORUN_DEFAULT := false`.
- **Zero local file I/O**: `justice_court.gd` performs zero `FileAccess` or `user://` operations. State persistence goes strictly through `to_dict()` / `from_dict()` inside `main.gd`.
- **Federation sync-serializable**: `kind: 30078` signed-event-shaped records with tags `[["d", "argutara-justice"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", key], ["actor-npub", npub]]`, payload `{seq, instance, ts, type, prev, data}`, deterministic LWW ordering (`seq > ts > node_id > id`), and bounded dedup cursor `MAX_APPLIED_IDS := 8192`.
- **Godot 4.8 `class_name` trap-safe**: Never shadow `JusticeCourt` with a `preload` constant. Always alias the preload as `JusticeCourtMod`, and use untyped `load()` inside `selftest()`.

## `main.gd` Integration Anchors

Gord can wire the module into `godot/scripts/main.gd` using these exact anchors:

### 1. Preload & Member Variable (Top of `main.gd`)

```gdscript
const JusticeCourtMod := preload("res://scripts/justice_court.gd")

var justice_court = null
```

Initialize inside `_ready()` (after node/world instance IDs are known):

```gdscript
justice_court = JusticeCourtMod.new("argutara", str(world_instance_id))
```

### 2. `save_world` (line 11521)

Add the JSON-safe dictionary snapshot to the world save payload:

```gdscript
if justice_court != null:
	save_data["justice_court"] = justice_court.to_dict()
```

### 3. `load_world` (line 11747)

Restore state cleanly (defaulting to a fresh instance if absent from older saves):

```gdscript
if justice_court == null:
	justice_court = JusticeCourtMod.new("argutara", str(world_instance_id))
if save_data.has("justice_court") and save_data["justice_court"] is Dictionary:
	justice_court.from_dict(save_data["justice_court"])
```

### 4. `sys_selftest` (after line 16006)

Register the headless selftest using untyped `load()` (never `JusticeCourt.new()`):

```gdscript
var _jc_script = load("res://scripts/justice_court.gd")
if _jc_script != null:
	var _jc_errs: Array = _jc_script.selftest()
	for _err in _jc_errs:
		failures.append("justice_court: " + str(_err))
```

### 5. Federation Relay Hook

Whenever a `kind: 30078` event with `["d", "argutara-justice"]` and `["t", "argutus-fed"]` arrives from the relay:

```gdscript
var result: Dictionary = justice_court.import_justice_event(event)
# result["status"] in ["applied", "duplicate", "stale", "invalid", "rejected_burn"]
```

To publish local docket/bounty/trial/verdict mutations after player or council actions:

```gdscript
for ev in justice_court.drain_pending_events():
	relay_publish(ev)
```

## Public API Summary

### Crime Docket CRUD
- `file_crime(params: Dictionary) -> Dictionary` — `crime_type` in `["trespass", "theft", "grief", "assault", "tax_evasion", "smuggling"]`, `accused_npub`, `accuser_npub`, `faction_id`, `pos` (`Vector2i(x, z)`), `evidence_refs`. Status starts `"open"`.
- `review_crime(case_id: String, reviewer_npub: String, notes: String = "", new_evidence: Array = [], ts: int = -1) -> Dictionary`
- `dismiss_crime(case_id: String, actor_npub: String, reason: String = "", ts: int = -1) -> Dictionary`
- `get_crime(case_id: String) -> Dictionary`
- `list_crimes(filter_status: String = "", faction_id: String = "") -> Array`

### Bounties (Strict Escrow)
- `post_bounty(params: Dictionary) -> Dictionary` — debits `poster_wallet` to `escrow_wallet`.
- `claim_bounty(bounty_id: String, claimant_wallet: String, actor_npub: String, idempotency_key: String = "", ts: int = -1) -> Dictionary` — atomic release from escrow to `claimant_wallet`.
- `cancel_bounty(bounty_id: String, actor_npub: String, refund_wallet: String = "", idempotency_key: String = "", ts: int = -1) -> Dictionary` — refunds escrow back to `poster_wallet` (or explicit valid `refund_wallet`).
- `get_bounty(bounty_id: String) -> Dictionary`
- `list_bounties(filter_status: String = "", faction_id: String = "") -> Array`

### Trials & Verdicts
- `convene_trial(case_id: String, judge_npub: String, council_npubs: Array = [], ts: int = -1, actor_npub: String = "") -> Dictionary`
- `cast_vote(case_id: String, voter_npub: String, vote: String, rationale: String = "", ts: int = -1) -> Dictionary`
- `tally_votes(case_id: String) -> Dictionary`
- `issue_verdict(case_id: String, verdict: String, params: Dictionary = {}) -> Dictionary` — `verdict` in `["acquitted", "fine", "restitution", "banish"]`. Fines route to faction treasury; restitution routes to victim wallet.
- `settle_case(case_id: String, actor_npub: String, ts: int = -1) -> Dictionary`
- `get_trial(case_id: String) -> Dictionary`

### Federation, UI Snapshot & Serialization
- `export_justice_event(event_type: String, data: Dictionary, actor_npub: String, idempotency_key: String = "", ts: int = -1) -> Dictionary`
- `import_justice_event(event: Dictionary) -> Dictionary`
- `drain_pending_events() -> Array`
- `build_docket_ui_snapshot(selected_case_id: String = "", selected_bounty_id: String = "") -> Dictionary`
- `to_dict() -> Dictionary` / `from_dict(data: Dictionary) -> bool`
- `static func selftest() -> Array`
