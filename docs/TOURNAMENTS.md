# Tournaments Integration Guide (`godot/scripts/tournaments.gd`)

Standalone module for **Round 4, Lane 4 (`tournaments`)** — single-elimination arena brackets (with deterministic non-power-of-two byes), dark fantasy rule sets (`duel_1v1`, `skirmish_2v2`, `joust`, `archery_trials`, `artisan_duel` — **no bosses**), and strict no-burn escrow prize pools.

Branch: `contrib/gemini/tournaments` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`** (integrator's file).

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)

### 1. Preload & instance (DO NOT shadow `class_name Tournaments`!)
```gdscript
const TournamentsMod := preload("res://scripts/tournaments.gd")
var tournaments := TournamentsMod.new()
```

### 2. Lifecycle & no-burn prize pool hooks
```gdscript
var cres := tournaments.create_tournament("Ashfield Autumn Cup", "duel_1v1", host_npub, {
	"entry_fee": 25,
	"arena_fee_bps": 500,
	"treasury_recipient": "guild_treasury",
	"prize_split": [6000, 3000, 1000],
	"idempotency_key": create_idem,
})
var rres := tournaments.register_entrant(tid, entrant_id, systems.wallet, {"idempotency_key": reg_idem})
var sres := tournaments.seed_bracket(tid)
tournaments.start_tournament(tid)
var mres := tournaments.report_match(tid, match_id, winner_id, ref_npub, {"score_a": 2, "score_b": 1})
# Cancel refunds every entrant cleanly from escrow_pools; distribute_prizes routes exact integer remainder.
var pres := tournaments.distribute_prizes(tid, systems.wallet)
var snap := tournaments.build_bracket_ui_snapshot(tid)
```

### 3. Relay sync hook (`kind: 30078`, `d=argutara-tournaments`)
```gdscript
var ev := tournaments.export_tournament_event({"ts": now_ms, "actor_npub": node_npub})
# On incoming Schnorr-verified relay event:
var ires := tournaments.import_tournament_event(remote_ev)
```

### 4. Save / load (`save_world` line 11521, `load_world` line 11747)
```gdscript
payload["tournaments"] = tournaments.to_dict()
# On load:
if payload.has("tournaments"):
	tournaments.from_dict(payload["tournaments"])
```

### 5. Register `selftest()` in `sys_selftest()` (after line 16006)
Add directly after `ModCreator.selftest()` (line 16006):
```gdscript
	var tournaments_script = load("res://scripts/tournaments.gd")
	failures.append_array(tournaments_script.selftest())
```

## Design & Federation Rulings Checklist
- Zero burned money: entry fees enter `escrow_pools`, `cancel_tournament()` refunds every entrant, `arena_fee_bps > 0` without `treasury_recipient` is rejected with `STATUS_REJECTED_BURN`, and integer division remainders route deterministically to 1st place (or `treasury_recipient` if `remainder_to == "treasury"`).
- No bosses in any arena rule set (`duel_1v1`, `skirmish_2v2`, `joust`, `archery_trials`, `artisan_duel`).
- Federation `kind: 30078`, tags `[["d", "argutara-tournaments"], ["t", "argutus-fed"], ["node", node_id]]`, `MAX_APPLIED_IDS := 8192`, LWW `seq > ts > node_id > id`.
- Director auto-run default OFF (`director_enabled := false`).
- Godot 4.8 `class_name` trap avoided (`TournamentsMod` preload in docs + untyped `load()` in `selftest()`).
- Original dark fantasy names, MIT/clean-room only, zero Minecraft/DokuCraft references, zero `FileAccess`/`user://` I/O.
- `godot/scripts/main.gd` untouched.
