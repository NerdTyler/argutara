# Claim Protection Wiring Guide (`godot/scripts/claim_protection.gd`)

Standalone module for the `docs/QUEUE.md` gap:

> *"Faction claim protection for `site_gen` `claim_radius` + block placing; player land claims + map overlay"*

Branch: `contrib/gemini/claim-protection` (base: `main` @ `f7bb93a`, `v0.23.18`). Status: **WIRED by Gord v0.23.19** — edit gate (local + server), /claim create|release|list|info, save/load `# claims` JSON, selftest registered. Map overlay data via build_map_overlay; circle drawing queued.

## Exact Wiring Points for Gord (`godot/scripts/main.gd`)

Line numbers below reference `main` @ `f7bb93a` (16,585 lines).

### 1. Preload & instance (near lines 30–37)

```gdscript
const ClaimProtection := preload("res://scripts/claim_protection.gd")
```

Add instance field alongside `gear` / `world_life`:

```gdscript
var claim_protection := ClaimProtection.new()
```

### 2. Gate block break & place in `request_edit()` (lines 11153–11165)

Currently `request_edit()` only blocks `block == AIR` inside `nearest_village(x, z, 21.0)`. Replace lines 11155–11160 with a unified check using `site_cache` (`SiteGen.sites_for_region`) and `claim_protection`:

```gdscript
	if mode != "client":
		var region := RegionWorldgen.region_of(x, z)
		var sites: Array = site_cache.get("%d,%d" % [region.x, region.y], [])
		var action := ClaimProtection.ACTION_BREAK if block == AIR else ClaimProtection.ACTION_PLACE
		var actor_id := str(player_name) # or authenticated peer id on server
		var verdict := claim_protection.authorize_edit(actor_id, x, y, z, action, {
			"sites": sites,
			"is_flying": flying,
			"is_existing_player_edit": edits.has(Vector3i(x, y, z)),
		})
		if not bool(verdict["allowed"]):
			net_status = "Protected (%s)" % str(verdict["reason"])
			update_hud()
			return
```

Note: `block != AIR` is now protected inside `site_gen` `claim_radius` and player claims too, matching `docs/QUEUE.md`.

### 3. Pass `site_cache` into claim creation

When a player runs `/claim` (or places a claim marker):

```gdscript
var region := RegionWorldgen.region_of(x, z)
var sites: Array = site_cache.get("%d,%d" % [region.x, region.y], [])
var res := claim_protection.create_claim(actor_id, x, z, radius, {
	"sites": sites,
	"name": claim_name,
})
```

The module automatically rejects overlaps with existing player claims, overlaps with `SiteGen` villages (`claim_radius > 0`), and any claim attempted by the Director (default OFF; `director_can_claim()` always returns `false`).

### 4. Persist claims in `save_world` / `load_world` (lines 11521, 11747)

Store `claim_protection.to_dict()` (JSON-safe `Dictionary`, `version: 1`, `pos` stored as `[x, z]`) inside the save payload alongside world edits, and call `claim_protection.from_dict(saved_claims)` on load. Corrupt or tampered Director entries are skipped safely and returned in `errors`.

### 5. Map UI overlay (`map_ui.gd`, wired at lines 16243–16250)

Query the snapshot centered on the player/map viewport:

```gdscript
var overlay := claim_protection.build_map_overlay(
	Vector2i(int(player_pos.x), int(player_pos.z)),
	span_blocks,
	nearby_sites)
```

Feed `overlay["player_claims"]` and `overlay["site_claims"]` into `MapUi` drawing using `MapUi.world_to_screen(...)` (`godot/scripts/map_ui.gd`). Each entry includes `pos: Vector2i`, radius (`radius` or `claim_radius`), `faction`, `government`, and `tax_rate`.

### 6. Register `selftest()` in `sys_selftest()` (lines 15993–16007)

Add directly after `ModCreator.selftest()` (line 16006):

```gdscript
	failures.append_array(ClaimProtection.selftest())
```

### 7. Economy / no-burn tax helper

`ClaimProtection.tax_rate_for_government()` mirrors `ArgutusSystems.TAX_RATES` (`godot/scripts/argutus_systems.gd`) and `docs/DESIGN.md` verbatim:

* `fascist`: 10%
* `monarchy`, `junta`, `theocracy`, `feudal`, `technocracy`, `republic`, `collective`: 5%
* `oligarchy`: 1%
* `anarchist`, `warband`, wilderness (`""`, `"wilderness"`, `"none"`): 0%

`ClaimProtection.transfer_with_tax()` refuses any `tax > 0` transfer with a missing/unknown `recipient_id` so money is never burned.

## Design Rulings Checklist

* Infinite map: center + radius lookups use integer world-block `Vector2i(x, z)` math with no map bounds.
* No boss work: zero boss/arena/loot code.
* Uniform tax by government type & no burned money: covered and selftested.
* Director opt-in default OFF and never claims land: enforced in both `create_claim()` and `from_dict()`.
* `godot/scripts/main.gd` untouched: pure standalone module + this wiring doc.