# Federation Sync Integration Guide (`godot/scripts/federation_sync.gd`)

Standalone module for **Round 3, Lane 1** — signed-event wrappers and deterministic conflict-resolution rules for `claim_protection`, `company_shops`, and `market_stalls`.

Branch: `contrib/gemini/federation-sync` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`** (integrator's file).

## Critical Godot 4.8 `class_name` Trap Fix (Read Before Wiring!)
In Godot 4.8 headless, naming a `preload` `const` the same as a script's `class_name` shadows the global class and can break script parsing/instantiation. **Always append `Mod` (or another suffix) to preload constants:**

- This module: `const FedSyncMod := preload("res://scripts/federation_sync.gd")`
- Earlier Round 1 / Round 2 guides should rename their preload constants to:
  - `ClaimProtectionMod` (for `res://scripts/claim_protection.gd`)
  - `CompanyShopsMod` (for `res://scripts/company_shops.gd`)
  - `MarketStallsMod` (for `res://scripts/market_stalls.gd`)
  - `ShopStallPanelsMod` (for `res://scripts/shop_stall_panels.gd`)

Inside `selftest()`, `FederationSync.selftest()` uses `load("res://scripts/federation_sync.gd")` and untyped vars — never `FederationSync.new()`.

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)

### 1. Preload & instance (near lines 30–37, NOT shadowing `class_name`)
```gdscript
const FedSyncMod := preload("res://scripts/federation_sync.gd")
var fed_sync := FedSyncMod.new()
```

### 2. Relay publish / subscribe hooks
```gdscript
# Export domain snapshots as signed-event-shaped kind-30078 envelopes:
var ev_claims := fed_sync.export_claims_event(claim_protection.to_dict(), {"ts": now_ms})
var ev_shops := fed_sync.export_shops_event(company_shops.to_dict(), {"ts": now_ms})
var ev_stalls := fed_sync.export_stalls_event(market_stalls.to_dict(), {"ts": now_ms})

# On incoming relay event (after Schnorr signature verification):
var res := fed_sync.import_event(ev)
if bool(res["ok"]):
	# Apply res["domain"] payload from fed_sync.get_domain_payload(res["domain"])
	pass
```
Status codes returned: `"applied"`, `"duplicate"`, `"stale"`, `"invalid"`, `"rejected_director"`, `"rejected_burn"`.

### 3. Save / load (`save_world` line 11521, `load_world` line 11747)
```gdscript
payload["federation_sync"] = fed_sync.to_dict()
# On load:
if payload.has("federation_sync"):
	fed_sync.from_dict(payload["federation_sync"])
```

### 4. Register `selftest()` in `sys_selftest()` (lines 15993–16007)
Add directly after `ModCreator.selftest()` (line 16006):
```gdscript
	var fed_sync_script = load("res://scripts/federation_sync.gd")
	failures.append_array(fed_sync_script.selftest())
```

## Design & Federation Rulings Checklist
- Outer envelope: `kind: 30078`, tags `[["d", "argutara-<domain>"], ["t", "argutus-fed"], ["node", node_id]]`.
- Inner payload: `{seq, instance, ts, type, prev, data}` matching `NerdTyler/argutus-market` (`7bb917d`).
- Dedup cursor capped at `8192` applied IDs with FIFO eviction (`SyncCursor.java` parity).
- Deterministic LWW tie-break across `argutara`, `vanilla`, and `hybrid`: `seq > ts > node_id > id`.
- Director non-claim guard enforced (`director_enabled := false`).
- No burned money (`tax > 0` without named `treasury_recipient` rejected) & uniform government tax rates verified on import.
- `godot/scripts/main.gd` untouched.

## Plugin rulings (balances + claims scope)

See `docs/PLUGIN_RULINGS_LETTERS_FED.md`. §M11: prices/trends travel,
balances never public — balance/treasury/wallet amounts are stripped
recursively on export and import; named recipients/prices travel.
Claims are per-world, not unitary: claims payloads are marked
`_federation_scope: "local_only_per_world"`, `unitary: false`.
