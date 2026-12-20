class_name ClaimProtection
extends RefCounted
## Faction claim protection & player land claims.
## Tyler ruling 2026-12-20: CHUNK claims (plugin design), not radius.
## Plugin spec (docs/PLUGIN_SCOPE.md): 50/chunk from treasury (or claimer
## balance if short), founding/home chunk free, cap 10 + 5/member with
## government modifiers, progressive daily upkeep (1-20: 2/day, 21-40:
## 5/day, 41+: 10/day, government modifiers), empty treasury -> warning
## -> oldest non-home chunks auto-drop after 24h grace (anarchist 12h).
## Cap/upkeep math lives in claim_expansion.gd (single source); this
## module owns live chunk records, protection checks and the map overlay.
## Legacy radius claims (save v1) migrate to the chunks their circle
## intersected, grandfathered past cap/cost.
##
## Conventions matched to the repo (main @ f7bb93a / v0.23.18):
## - Coordinates: world-block Vector2i(x, z) matching SiteGen (pos.x = x, pos.y = z).
## - Government strings & tax rates: verbatim match to ArgutusSystems.TAX_RATES
##   and docs/DESIGN.md (wilderness untaxed, no burned money).
## - Director: opt-in default OFF and NEVER claims land.
## - Selftest: static func selftest() -> Array returning plain failure strings ([] = pass).

const SAVE_VERSION := 2
const CHUNK_SIZE := 16
const CLAIM_COST := 50
const ClaimExpansionRules := preload("res://scripts/claim_expansion.gd")

const MIN_CLAIM_RADIUS := 4
const MAX_CLAIM_RADIUS := 64
const DEFAULT_CLAIM_RADIUS := 16

const ROLE_OWNER := "owner"
const ROLE_MEMBER := "member"
const ROLE_ALLY := "ally"
const ROLE_OUTSIDER := "outsider"

const ACTION_BREAK := "break"
const ACTION_PLACE := "place"
const ACTION_INTERACT := "interact"

const DIRECTOR_DEFAULT_ENABLED := false

## Uniform transaction tax rates (%) by government type.
## Mirrors godot/scripts/argutus_systems.gd TAX_RATES and docs/DESIGN.md verbatim.
const TAX_RATES := {
	"fascist": 10,
	"monarchy": 5,
	"junta": 5,
	"theocracy": 5,
	"feudal": 5,
	"technocracy": 5,
	"republic": 5,
	"collective": 5,
	"oligarchy": 1,
	"anarchist": 0,
	"warband": 0,
	"wilderness": 0,
}

## Player land claims keyed by claim_id (String -> Dictionary).
var claims: Dictionary = {}

## Opt-in AI Director toggle. Default OFF; even when ON, Director never claims land.
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED


# ---------------------------------------------------------------------------
# Government tax rates & no-burn treasury transfer
# ---------------------------------------------------------------------------

static func tax_rate_for_government(government: String) -> int:
	var gov := government.strip_edges().to_lower()
	if gov.is_empty() or gov == "wilderness" or gov == "none":
		return 0
	return int(TAX_RATES.get(gov, 0))


static func compute_tax(price: int, government: String) -> Dictionary:
	if price < 0:
		return {"ok": false, "reason": "invalid_price", "tax": 0, "seller_got": 0, "rate": 0}
	var rate := tax_rate_for_government(government)
	var tax := int((price * rate) / 100)
	return {
		"ok": true,
		"reason": "",
		"rate": rate,
		"tax": tax,
		"seller_got": price - tax,
	}


## Pure dictionary-backed transfer enforcing "no burned money":
## if tax > 0, recipient_id MUST be non-empty and exist in accounts, otherwise
## the entire transfer is rejected without mutating any balance.
static func transfer_with_tax(
		accounts: Dictionary,
		buyer_id: String,
		seller_id: String,
		recipient_id: String,
		price: int,
		government: String) -> Dictionary:
	if price < 0:
		return {"ok": false, "reason": "invalid_price"}
	if buyer_id.is_empty() or not accounts.has(buyer_id):
		return {"ok": false, "reason": "missing_buyer"}
	if seller_id.is_empty() or not accounts.has(seller_id):
		return {"ok": false, "reason": "missing_seller"}
	var calc := compute_tax(price, government)
	var tax := int(calc["tax"])
	var seller_got := int(calc["seller_got"])
	if tax > 0 and (recipient_id.is_empty() or not accounts.has(recipient_id)):
		return {"ok": false, "reason": "missing_tax_recipient"}
	var buyer_bal := int(accounts[buyer_id])
	if buyer_bal < price:
		return {"ok": false, "reason": "insufficient_funds"}
	accounts[buyer_id] = buyer_bal - price
	accounts[seller_id] = int(accounts[seller_id]) + seller_got
	if tax > 0:
		accounts[recipient_id] = int(accounts[recipient_id]) + tax
	return {
		"ok": true,
		"reason": "",
		"rate": int(calc["rate"]),
		"tax": tax,
		"seller_got": seller_got,
		"recipient_id": recipient_id if tax > 0 else "",
	}


# ---------------------------------------------------------------------------
# Director non-claim guard
# ---------------------------------------------------------------------------

static func is_director_entity(actor_id: String, opts: Dictionary = {}) -> bool:
	if bool(opts.get("is_director", false)):
		return true
	var key := actor_id.strip_edges().to_lower()
	return key == "director" or key == "ai_director" or key.begins_with("director:")


func set_director_enabled(enabled: bool) -> void:
	director_enabled = enabled


## Hard invariant from docs/DESIGN.md: the Director NEVER claims land,
## whether opt-in director_enabled is true or false.
func director_can_claim() -> bool:
	return false


# ---------------------------------------------------------------------------
# site_gen claim_radius helpers
# ---------------------------------------------------------------------------

static func _dist_sq_xz(ax: int, az: int, bx: int, bz: int) -> int:
	var dx := ax - bx
	var dz := az - bz
	return dx * dx + dz * dz


static func chunk_of(x: int, z: int) -> Vector2i:
	return Vector2i(floori(float(x) / CHUNK_SIZE), floori(float(z) / CHUNK_SIZE))


static func chunk_center(chunk: Vector2i) -> Vector2i:
	return Vector2i(chunk.x * CHUNK_SIZE + CHUNK_SIZE / 2, chunk.y * CHUNK_SIZE + CHUNK_SIZE / 2)


static func chunk_rect(chunk: Vector2i) -> Array:
	return [chunk.x * CHUNK_SIZE, chunk.y * CHUNK_SIZE, CHUNK_SIZE, CHUNK_SIZE]


## Chunks whose rect intersects the legacy circle (radius-claim migration).
static func chunks_for_circle(cx: int, cz: int, radius: int) -> Array:
	var out: Array = []
	if radius <= 0:
		return out
	var lo := chunk_of(cx - radius, cz - radius)
	var hi := chunk_of(cx + radius, cz + radius)
	for cz2 in range(lo.y, hi.y + 1):
		for cx2 in range(lo.x, hi.x + 1):
			var chunk := Vector2i(cx2, cz2)
			var near_x := clampi(cx, chunk.x * CHUNK_SIZE, chunk.x * CHUNK_SIZE + CHUNK_SIZE - 1)
			var near_z := clampi(cz, chunk.y * CHUNK_SIZE, chunk.y * CHUNK_SIZE + CHUNK_SIZE - 1)
			if _dist_sq_xz(cx, cz, near_x, near_z) <= radius * radius:
				out.append(chunk)
	return out


## Site (village) territory quantized to chunks: a chunk is site land
## when its center lies within the site's claim_radius.
static func site_chunks(site: Dictionary) -> Array:
	var radius := int(site.get("claim_radius", 0))
	var pos_v: Variant = site.get("pos", Vector2i.ZERO)
	if radius <= 0 or not (pos_v is Vector2i):
		return []
	var pos: Vector2i = pos_v
	var out: Array = []
	for chunk in chunks_for_circle(pos.x, pos.y, radius):
		var c := chunk_center(chunk)
		if _dist_sq_xz(pos.x, pos.y, c.x, c.y) <= radius * radius:
			out.append(chunk)
	return out


static func is_inside_site_claim(x: int, z: int, site: Dictionary) -> bool:
	return site_chunks(site).has(chunk_of(x, z))


## Returns the nearest SiteGen site whose chunk set covers (x, z),
## tie-breaking deterministically by site id. Returns {} if none.
static func site_covering(x: int, z: int, sites: Array) -> Dictionary:
	var here := chunk_of(x, z)
	var best: Dictionary = {}
	var best_d2 := -1
	var best_id := ""
	for s_v in sites:
		if not (s_v is Dictionary):
			continue
		var s: Dictionary = s_v
		if not site_chunks(s).has(here):
			continue
		var pos: Vector2i = s.get("pos", Vector2i.ZERO)
		var d2 := _dist_sq_xz(x, z, pos.x, pos.y)
		var sid := str(s.get("id", ""))
		if best.is_empty() or d2 < best_d2 or (d2 == best_d2 and sid < best_id):
			best = s
			best_d2 = d2
			best_id = sid
	return best


# ---------------------------------------------------------------------------
# Player land-claim CRUD & permission tiers
# ---------------------------------------------------------------------------

static func _group_key(owner_id: String, faction: String) -> String:
	return "faction:" + faction if not faction.is_empty() else "owner:" + owner_id


func _chunk_owner(chunk: Vector2i) -> String:
	for cid in claims.keys():
		if (claims[cid]["chunks"] as Array).has(chunk):
			return str(cid)
	return ""


func group_chunk_count(owner_id: String, faction: String) -> int:
	var key := _group_key(owner_id, faction)
	var n := 0
	for cid in claims.keys():
		var c: Dictionary = claims[cid]
		if _group_key(str(c["owner_id"]), str(c["faction"])) == key:
			n += (c["chunks"] as Array).size()
	return n


## Claim the single chunk containing (x, z). The radius argument is
## legacy (pre-2026-12-20 radius claims) and ignored: one call, one
## chunk, plugin rules. First chunk of a group (faction, else owner)
## is the free home chunk; later chunks cost CLAIM_COST paid from
## opts.accounts[opts.payer_id] (default owner; main passes faction
## treasury first, claimer balance if short, per plugin) to
## opts.recipient_id — no recipient, no claim (no burned money).
## Cap: ClaimExpansionRules.claim_cap(government, member_count).
func create_claim(
		owner_id: String,
		x: int,
		z: int,
		_radius: int = DEFAULT_CLAIM_RADIUS,
		opts: Dictionary = {}) -> Dictionary:
	var clean_owner := owner_id.strip_edges()
	if clean_owner.is_empty():
		return {"ok": false, "reason": "empty_owner"}
	if is_director_entity(clean_owner, opts):
		return {"ok": false, "reason": "director_cannot_claim"}
	var chunk := chunk_of(x, z)
	var conflict := _chunk_owner(chunk)
	if not conflict.is_empty():
		return {"ok": false, "reason": "chunk_already_claimed", "conflict_id": conflict, "chunk": chunk}
	var sites_v: Variant = opts.get("sites", [])
	if sites_v is Array:
		for s_v in sites_v:
			if s_v is Dictionary and site_chunks(s_v).has(chunk):
				return {"ok": false, "reason": "chunk_in_site_claim",
					"conflict_id": str(s_v.get("id", "")), "chunk": chunk}
	var faction := str(opts.get("faction", "")).strip_edges()
	var gov := str(opts.get("government", "")).strip_edges().to_lower()
	var existing := group_chunk_count(clean_owner, faction)
	var is_home := existing == 0
	var cap := ClaimExpansionRules.claim_cap(gov,
		maxi(1, int(opts.get("member_count", 1))), int(opts.get("lord_count", 0)))
	if existing >= cap:
		return {"ok": false, "reason": "claim_cap_reached", "cap": cap, "chunk": chunk}
	var cost := 0 if is_home else CLAIM_COST
	var accounts: Dictionary = opts.get("accounts", {})
	var payer := str(opts.get("payer_id", clean_owner))
	var recipient := str(opts.get("recipient_id", ""))
	if cost > 0:
		if recipient.is_empty() or not accounts.has(recipient):
			return {"ok": false, "reason": "missing_claim_recipient", "cost": cost}
		if not accounts.has(payer) or int(accounts[payer]) < cost:
			return {"ok": false, "reason": "insufficient_funds", "cost": cost}
	var claim_id := str(opts.get("id", "claim:%s:%d,%d" % [clean_owner, chunk.x, chunk.y]))
	if claims.has(claim_id):
		return {"ok": false, "reason": "duplicate_id", "conflict_id": claim_id}
	if cost > 0:
		accounts[payer] = int(accounts[payer]) - cost
		accounts[recipient] = int(accounts[recipient]) + cost
	var members: Array = []
	for m in opts.get("members", []):
		var ms := str(m).strip_edges()
		if not ms.is_empty() and ms != clean_owner and not members.has(ms):
			members.append(ms)
	var allies: Array = []
	for a in opts.get("allies", []):
		var a_s := str(a).strip_edges()
		if not a_s.is_empty() and a_s != clean_owner and not allies.has(a_s):
			allies.append(a_s)
	var created := int(opts.get("created_at", 0))
	var claim := {
		"id": claim_id,
		"kind": "player_claim",
		"name": str(opts.get("name", "%s's Claim" % clean_owner)),
		"owner_id": clean_owner,
		"owner_is_director": false,
		"pos": chunk_center(chunk),
		"radius": 0,
		"chunks": [chunk],
		"home_chunk": chunk if is_home else Vector2i(2147483647, 2147483647),
		"chunk_ts": {"%d,%d" % [chunk.x, chunk.y]: created},
		"faction": faction,
		"government": gov,
		"members": members,
		"allies": allies,
		"allow_ally_build": bool(opts.get("allow_ally_build", false)),
		"allow_public_interact": bool(opts.get("allow_public_interact", false)),
		"created_at": created,
		"last_upkeep_ts": created,
		"grace_started_ts": 0,
	}
	claims[claim_id] = claim
	return {"ok": true, "reason": "", "claim": claim.duplicate(true),
		"chunk": chunk, "cost": cost, "is_home": is_home, "cap": cap,
		"chunk_count": existing + 1, "payer_id": payer if cost > 0 else "",
		"recipient_id": recipient if cost > 0 else ""}


func get_claim(claim_id: String) -> Dictionary:
	if not claims.has(claim_id):
		return {}
	return (claims[claim_id] as Dictionary).duplicate(true)


func release_claim(claim_id: String, actor_id: String, opts: Dictionary = {}) -> Dictionary:
	if not claims.has(claim_id):
		return {"ok": false, "reason": "not_found"}
	var c: Dictionary = claims[claim_id]
	var is_admin := bool(opts.get("is_admin", false))
	if str(c["owner_id"]) != actor_id and not is_admin:
		return {"ok": false, "reason": "not_owner"}
	claims.erase(claim_id)
	return {"ok": true, "reason": "", "claim_id": claim_id}


## Release one chunk (owner/admin). Releasing the last chunk of a
## claim record removes the record. No refund: plugin unclaim is free
## and the original 50 already went to its named recipient.
func release_chunk(x: int, z: int, actor_id: String, opts: Dictionary = {}) -> Dictionary:
	var chunk := chunk_of(x, z)
	var cid := _chunk_owner(chunk)
	if cid.is_empty():
		return {"ok": false, "reason": "not_claimed", "chunk": chunk}
	var c: Dictionary = claims[cid]
	if str(c["owner_id"]) != actor_id and not bool(opts.get("is_admin", false)):
		return {"ok": false, "reason": "not_owner", "chunk": chunk}
	(c["chunks"] as Array).erase(chunk)
	(c["chunk_ts"] as Dictionary).erase("%d,%d" % [chunk.x, chunk.y])
	if (c["chunks"] as Array).is_empty():
		claims.erase(cid)
	return {"ok": true, "reason": "", "claim_id": cid, "chunk": chunk}


func set_member(claim_id: String, actor_id: String, target_id: String, add: bool) -> Dictionary:
	if not claims.has(claim_id):
		return {"ok": false, "reason": "not_found"}
	var c: Dictionary = claims[claim_id]
	if str(c["owner_id"]) != actor_id:
		return {"ok": false, "reason": "not_owner"}
	var tid := target_id.strip_edges()
	if tid.is_empty():
		return {"ok": false, "reason": "empty_target"}
	var members: Array = c["members"]
	if add:
		if tid == str(c["owner_id"]):
			return {"ok": false, "reason": "already_owner"}
		if not members.has(tid):
			members.append(tid)
		(c["allies"] as Array).erase(tid)
	else:
		members.erase(tid)
	return {"ok": true, "reason": "", "claim": c.duplicate(true)}


func set_ally(claim_id: String, actor_id: String, target_id: String, add: bool) -> Dictionary:
	if not claims.has(claim_id):
		return {"ok": false, "reason": "not_found"}
	var c: Dictionary = claims[claim_id]
	if str(c["owner_id"]) != actor_id:
		return {"ok": false, "reason": "not_owner"}
	var tid := target_id.strip_edges()
	if tid.is_empty():
		return {"ok": false, "reason": "empty_target"}
	var allies: Array = c["allies"]
	if add:
		if tid == str(c["owner_id"]):
			return {"ok": false, "reason": "already_owner"}
		if (c["members"] as Array).has(tid):
			return {"ok": false, "reason": "already_member"}
		if not allies.has(tid):
			allies.append(tid)
	else:
		allies.erase(tid)
	return {"ok": true, "reason": "", "claim": c.duplicate(true)}


func set_claim_flags(claim_id: String, actor_id: String, flags: Dictionary) -> Dictionary:
	if not claims.has(claim_id):
		return {"ok": false, "reason": "not_found"}
	var c: Dictionary = claims[claim_id]
	if str(c["owner_id"]) != actor_id:
		return {"ok": false, "reason": "not_owner"}
	if flags.has("name"):
		c["name"] = str(flags["name"])
	if flags.has("allow_ally_build"):
		c["allow_ally_build"] = bool(flags["allow_ally_build"])
	if flags.has("allow_public_interact"):
		c["allow_public_interact"] = bool(flags["allow_public_interact"])
	if flags.has("faction"):
		c["faction"] = str(flags["faction"]).strip_edges()
	if flags.has("government"):
		c["government"] = str(flags["government"]).strip_edges().to_lower()
	return {"ok": true, "reason": "", "claim": c.duplicate(true)}


static func role_in_claim(claim: Dictionary, actor_id: String) -> String:
	if claim.is_empty():
		return ROLE_OUTSIDER
	if actor_id == str(claim.get("owner_id", "")):
		return ROLE_OWNER
	if (claim.get("members", []) as Array).has(actor_id):
		return ROLE_MEMBER
	if (claim.get("allies", []) as Array).has(actor_id):
		return ROLE_ALLY
	return ROLE_OUTSIDER


func claim_at(x: int, z: int) -> Dictionary:
	var cid := _chunk_owner(chunk_of(x, z))
	return claims[cid] if not cid.is_empty() else {}


# ---------------------------------------------------------------------------
# Daily upkeep (plugin: progressive, grace, oldest non-home drops)
# ---------------------------------------------------------------------------

## Charge one day of upkeep per group whose last charge is >= 1 day
## old (call on the daily beat / world load). Payer per group:
## opts.payer_by_group[group_key], else "faction:<name>" in accounts,
## else the owner. Recipient must exist in accounts or nothing is
## charged (no burned money). Short payer: grace starts; still short
## after grace (24h, anarchist 12h) the oldest non-home chunk drops
## and grace resets. Returns per-group summary rows.
func tick_upkeep(accounts: Dictionary, recipient_id: String, now_ts: int,
		opts: Dictionary = {}) -> Array:
	var rows: Array = []
	var groups: Dictionary = {}
	for cid in claims.keys():
		var c: Dictionary = claims[cid]
		var key := _group_key(str(c["owner_id"]), str(c["faction"]))
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(cid)
	for key in groups.keys():
		var cids: Array = groups[key]
		var first: Dictionary = claims[cids[0]]
		var gov := str(first["government"])
		var total := group_chunk_count(str(first["owner_id"]), str(first["faction"]))
		var due := ClaimExpansionRules.daily_upkeep(total, gov, opts)
		var last := int(first.get("last_upkeep_ts", 0))
		if last == 0:
			for cid in cids:
				claims[cid]["last_upkeep_ts"] = now_ts
			rows.append({"group": key, "due": 0, "status": "baseline", "chunks": total})
			continue
		if now_ts - last < 86400:
			rows.append({"group": key, "due": due, "status": "not_due", "chunks": total})
			continue
		var days := maxi(1, int((now_ts - last) / 86400))
		due *= days
		var payer := str((opts.get("payer_by_group", {}) as Dictionary).get(key, ""))
		if payer.is_empty():
			payer = key if accounts.has(key) else str(first["owner_id"])
		if due == 0 or (accounts.has(payer) and int(accounts[payer]) >= due
				and accounts.has(recipient_id)):
			if due > 0:
				accounts[payer] = int(accounts[payer]) - due
				accounts[recipient_id] = int(accounts[recipient_id]) + due
			for cid in cids:
				claims[cid]["last_upkeep_ts"] = now_ts
				claims[cid]["grace_started_ts"] = 0
			rows.append({"group": key, "due": due, "status": "paid",
				"payer_id": payer, "recipient_id": recipient_id, "chunks": total})
			continue
		var grace := int(first.get("grace_started_ts", 0))
		if grace == 0:
			for cid in cids:
				claims[cid]["grace_started_ts"] = now_ts
			rows.append({"group": key, "due": due, "status": "grace_warning",
				"payer_id": payer, "chunks": total})
			continue
		var grace_secs := ClaimExpansionRules.grace_hours_for(gov) * 3600
		if now_ts - grace < grace_secs:
			rows.append({"group": key, "due": due, "status": "in_grace",
				"payer_id": payer, "chunks": total})
			continue
		# Grace expired: drop oldest non-home chunk, reset grace/clock.
		var oldest_cid := ""
		var oldest_chunk := Vector2i.ZERO
		var oldest_ts := 9223372036854775807
		for cid in cids:
			var c: Dictionary = claims[cid]
			for chunk in c["chunks"]:
				if chunk == c["home_chunk"]:
					continue
				var ts := int((c["chunk_ts"] as Dictionary).get(
					"%d,%d" % [chunk.x, chunk.y], 0))
				if ts < oldest_ts:
					oldest_ts = ts
					oldest_cid = str(cid)
					oldest_chunk = chunk
		var dropped: Array = []
		if not oldest_cid.is_empty():
			var oc: Dictionary = claims[oldest_cid]
			(oc["chunks"] as Array).erase(oldest_chunk)
			(oc["chunk_ts"] as Dictionary).erase(
				"%d,%d" % [oldest_chunk.x, oldest_chunk.y])
			if (oc["chunks"] as Array).is_empty():
				claims.erase(oldest_cid)
			dropped.append(oldest_chunk)
		for cid in cids:
			if claims.has(cid):
				claims[cid]["grace_started_ts"] = 0
				claims[cid]["last_upkeep_ts"] = now_ts
		rows.append({"group": key, "due": due, "status": "dropped_oldest",
			"payer_id": payer, "chunks": total, "dropped": dropped})
	return rows


# ---------------------------------------------------------------------------
# Block place / break / interact authorization
# ---------------------------------------------------------------------------

func authorize_edit(
		actor_id: String,
		x: int,
		_y: int,
		z: int,
		action: String,
		ctx: Dictionary = {}) -> Dictionary:
	var act := action.strip_edges().to_lower()
	if bool(ctx.get("is_flying", false)) or bool(ctx.get("is_admin", false)):
		return {
			"allowed": true,
			"reason": "override",
			"owner_kind": "override",
			"owner_id": actor_id,
			"claim_id": "",
			"faction": "",
			"role": ROLE_OWNER,
			"tax_rate": 0,
		}

	# 1. Player land claim takes precedence.
	var pclaim := claim_at(x, z)
	if not pclaim.is_empty():
		var role := role_in_claim(pclaim, actor_id)
		var gov := str(pclaim.get("government", ""))
		var allowed := false
		if role == ROLE_OWNER or role == ROLE_MEMBER:
			allowed = true
		elif role == ROLE_ALLY:
			if act == ACTION_INTERACT:
				allowed = true
			elif act == ACTION_PLACE or act == ACTION_BREAK:
				allowed = bool(pclaim.get("allow_ally_build", false))
		else:
			if act == ACTION_INTERACT:
				allowed = bool(pclaim.get("allow_public_interact", false))
		return {
			"allowed": allowed,
			"reason": "player_claim_allowed" if allowed else "player_claim_denied",
			"owner_kind": "player_claim",
			"owner_id": str(pclaim.get("owner_id", "")),
			"claim_id": str(pclaim.get("id", "")),
			"faction": str(pclaim.get("faction", "")),
			"role": role,
			"tax_rate": tax_rate_for_government(gov),
		}

	# 2. site_gen village claim_radius check.
	var sites_v: Variant = ctx.get("sites", [])
	if sites_v is Array:
		var site := site_covering(x, z, sites_v)
		if not site.is_empty():
			var sfaction := str(site.get("faction", ""))
			var sgov := str(site.get("government", ""))
			var srate := tax_rate_for_government(sgov)
			var is_existing_edit := bool(ctx.get("is_existing_player_edit", false))
			var allowed := false
			var reason := "site_claimed"
			if act == ACTION_INTERACT:
				allowed = true
				reason = "site_interact_allowed"
			elif is_existing_edit:
				allowed = true
				reason = "site_existing_edit_allowed"
			elif sfaction.is_empty():
				allowed = true
				reason = "site_unclaimed"
			return {
				"allowed": allowed,
				"reason": reason,
				"owner_kind": "site",
				"owner_id": sfaction,
				"claim_id": str(site.get("id", "")),
				"faction": sfaction,
				"role": ROLE_OUTSIDER,
				"tax_rate": srate,
			}

	# 3. Wilderness — untaxed and open.
	return {
		"allowed": true,
		"reason": "wilderness",
		"owner_kind": "wilderness",
		"owner_id": "",
		"claim_id": "",
		"faction": "",
		"role": ROLE_OUTSIDER,
		"tax_rate": 0,
	}


func can_break(actor_id: String, x: int, y: int, z: int, ctx: Dictionary = {}) -> bool:
	return bool(authorize_edit(actor_id, x, y, z, ACTION_BREAK, ctx)["allowed"])


func can_place(actor_id: String, x: int, y: int, z: int, ctx: Dictionary = {}) -> bool:
	return bool(authorize_edit(actor_id, x, y, z, ACTION_PLACE, ctx)["allowed"])


func can_interact(actor_id: String, x: int, y: int, z: int, ctx: Dictionary = {}) -> bool:
	return bool(authorize_edit(actor_id, x, y, z, ACTION_INTERACT, ctx)["allowed"])


# ---------------------------------------------------------------------------
# Map overlay snapshot builder
# ---------------------------------------------------------------------------

static func _circle_intersects_rect(
		cx: int, cz: int, r: int,
		min_x: int, min_z: int, max_x: int, max_z: int) -> bool:
	var near_x := clampi(cx, min_x, max_x)
	var near_z := clampi(cz, min_z, max_z)
	return _dist_sq_xz(cx, cz, near_x, near_z) <= r * r


func build_map_overlay(center_xz: Vector2i, span_blocks: int, sites: Array = []) -> Dictionary:
	var half := maxi(1, int(span_blocks / 2))
	var min_x := center_xz.x - half
	var max_x := center_xz.x + half
	var min_z := center_xz.y - half
	var max_z := center_xz.y + half

	# One rect entry per claimed chunk (map_ui draws rect shapes).
	var player_out: Array = []
	for cid in claims.keys():
		var c: Dictionary = claims[cid]
		var gov := str(c.get("government", ""))
		for chunk in c["chunks"]:
			var r := chunk_rect(chunk)
			if r[0] + CHUNK_SIZE < min_x or r[0] > max_x \
					or r[1] + CHUNK_SIZE < min_z or r[1] > max_z:
				continue
			player_out.append({
				"id": str(c["id"]),
				"name": str(c["name"]),
				"owner_id": str(c["owner_id"]),
				"pos": chunk_center(chunk),
				"chunk": chunk,
				"rect": r,
				"is_home": chunk == c["home_chunk"],
				"faction": str(c["faction"]),
				"government": gov,
				"tax_rate": tax_rate_for_government(gov),
				"member_count": (c["members"] as Array).size(),
				"ally_count": (c["allies"] as Array).size(),
			})

	var site_out: Array = []
	for s_v in sites:
		if not (s_v is Dictionary):
			continue
		var s: Dictionary = s_v
		var sgov := str(s.get("government", ""))
		for chunk in site_chunks(s):
			var r := chunk_rect(chunk)
			if r[0] + CHUNK_SIZE < min_x or r[0] > max_x \
					or r[1] + CHUNK_SIZE < min_z or r[1] > max_z:
				continue
			site_out.append({
				"id": str(s.get("id", "")),
				"name": str(s.get("name", "")),
				"kind": str(s.get("kind", "village")),
				"pos": chunk_center(chunk),
				"chunk": chunk,
				"rect": r,
				"faction": str(s.get("faction", "")),
				"government": sgov,
				"tax_rate": tax_rate_for_government(sgov),
				"contested": bool(s.get("contested", false)),
			})

	return {
		"center_xz": center_xz,
		"span_blocks": span_blocks,
		"player_claims": player_out,
		"site_claims": site_out,
		"director_enabled": director_enabled,
	}


# ---------------------------------------------------------------------------
# Hermetic serialize / restore (JSON-safe Dictionary, zero disk I/O)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var list: Array = []
	var keys := claims.keys()
	keys.sort()
	for cid in keys:
		var c: Dictionary = claims[cid]
		var chunk_list: Array = []
		for chunk in c["chunks"]:
			chunk_list.append([chunk.x, chunk.y])
		var home: Vector2i = c["home_chunk"]
		list.append({
			"id": str(c["id"]),
			"name": str(c["name"]),
			"owner_id": str(c["owner_id"]),
			"owner_is_director": false,
			"chunks": chunk_list,
			"home_chunk": [home.x, home.y],
			"chunk_ts": (c["chunk_ts"] as Dictionary).duplicate(),
			"faction": str(c["faction"]),
			"government": str(c["government"]),
			"members": (c["members"] as Array).duplicate(),
			"allies": (c["allies"] as Array).duplicate(),
			"allow_ally_build": bool(c["allow_ally_build"]),
			"allow_public_interact": bool(c["allow_public_interact"]),
			"created_at": int(c["created_at"]),
			"last_upkeep_ts": int(c.get("last_upkeep_ts", 0)),
			"grace_started_ts": int(c.get("grace_started_ts", 0)),
		})
	return {
		"version": SAVE_VERSION,
		"director_enabled": director_enabled,
		"claims": list,
	}


## Restore v2 chunk claims; migrate v1 radius claims to every chunk
## their circle intersected (grandfathered: no cost, cap-exempt, home
## = chunk containing the old center). Overlapping chunks keep the
## first record and are reported, never silently merged.
func from_dict(data: Dictionary) -> Dictionary:
	var errors: Array = []
	var ver := int(data.get("version", -1))
	if ver != 1 and ver != SAVE_VERSION:
		return {"ok": false, "loaded": 0, "skipped": 0, "errors": ["unsupported_version:%d" % ver]}
	claims.clear()
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	var list_v: Variant = data.get("claims", [])
	if not (list_v is Array):
		return {"ok": false, "loaded": 0, "skipped": 0, "errors": ["invalid_claims_list"]}
	var loaded := 0
	var skipped := 0
	var migrated_chunks := 0
	for item_v in list_v:
		if not (item_v is Dictionary):
			skipped += 1
			errors.append("non_dict_entry")
			continue
		var item: Dictionary = item_v
		var owner := str(item.get("owner_id", "")).strip_edges()
		if owner.is_empty() or bool(item.get("owner_is_director", false)) \
				or is_director_entity(owner):
			skipped += 1
			errors.append("director_claim_rejected")
			continue
		var chunk_list: Array = []
		var home := Vector2i(2147483647, 2147483647)
		if ver == 1:
			var pos_v: Variant = item.get("pos", [])
			if not (pos_v is Array) or (pos_v as Array).size() != 2:
				skipped += 1
				errors.append("invalid_pos")
				continue
			var pa: Array = pos_v
			chunk_list = chunks_for_circle(int(pa[0]), int(pa[1]),
				int(item.get("radius", DEFAULT_CLAIM_RADIUS)))
			home = chunk_of(int(pa[0]), int(pa[1]))
			migrated_chunks += chunk_list.size()
		else:
			for cv in item.get("chunks", []):
				if cv is Array and (cv as Array).size() == 2:
					chunk_list.append(Vector2i(int(cv[0]), int(cv[1])))
			var hv: Variant = item.get("home_chunk", [])
			if hv is Array and (hv as Array).size() == 2:
				home = Vector2i(int(hv[0]), int(hv[1]))
		var kept: Array = []
		for chunk in chunk_list:
			if _chunk_owner(chunk).is_empty() and not kept.has(chunk):
				kept.append(chunk)
			else:
				errors.append("chunk_conflict:%d,%d" % [chunk.x, chunk.y])
		if kept.is_empty():
			skipped += 1
			errors.append("no_chunks_kept")
			continue
		if not kept.has(home):
			home = kept[0]
		var claim_id := str(item.get("id", "claim:%s:%d,%d" % [owner, home.x, home.y]))
		if claims.has(claim_id):
			claim_id += ":%d,%d" % [home.x, home.y]
		var created := int(item.get("created_at", 0))
		var chunk_ts: Dictionary = {}
		var saved_ts: Dictionary = item.get("chunk_ts", {})
		for chunk in kept:
			chunk_ts["%d,%d" % [chunk.x, chunk.y]] = int(
				saved_ts.get("%d,%d" % [chunk.x, chunk.y], created))
		claims[claim_id] = {
			"id": claim_id,
			"kind": "player_claim",
			"name": str(item.get("name", "%s's Claim" % owner)),
			"owner_id": owner,
			"owner_is_director": false,
			"pos": chunk_center(home),
			"radius": 0,
			"chunks": kept,
			"home_chunk": home,
			"chunk_ts": chunk_ts,
			"faction": str(item.get("faction", "")).strip_edges(),
			"government": str(item.get("government", "")).strip_edges().to_lower(),
			"members": (item.get("members", []) as Array).duplicate()
				if item.get("members", []) is Array else [],
			"allies": (item.get("allies", []) as Array).duplicate()
				if item.get("allies", []) is Array else [],
			"allow_ally_build": bool(item.get("allow_ally_build", false)),
			"allow_public_interact": bool(item.get("allow_public_interact", false)),
			"created_at": created,
			"last_upkeep_ts": int(item.get("last_upkeep_ts", created)),
			"grace_started_ts": int(item.get("grace_started_ts", 0)),
		}
		loaded += 1
	return {"ok": true, "loaded": loaded, "skipped": skipped,
		"errors": errors, "migrated_chunks": migrated_chunks}


# ---------------------------------------------------------------------------
# Selftest (matches gear_systems.gd / site_gen.gd convention)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures: Array = []

	# 1. Uniform government tax rates (docs/DESIGN.md & ArgutusSystems verbatim)
	var expected_rates := {
		"fascist": 10,
		"monarchy": 5,
		"junta": 5,
		"theocracy": 5,
		"feudal": 5,
		"technocracy": 5,
		"republic": 5,
		"collective": 5,
		"oligarchy": 1,
		"anarchist": 0,
		"warband": 0,
		"": 0,
		"wilderness": 0,
		"none": 0,
		"FASCIST": 10,
		"Oligarchy": 1,
		"unknown_gov": 0,
	}
	for gov in expected_rates.keys():
		var got := tax_rate_for_government(str(gov))
		_expect(failures, got == int(expected_rates[gov]),
			"tax_rate(%s) expected %d got %d" % [gov, int(expected_rates[gov]), got])

	# 2. Tax math & no-burned-money treasury transfer
	var c10 := compute_tax(200, "fascist")
	_expect(failures, bool(c10["ok"]) and int(c10["tax"]) == 20 and int(c10["seller_got"]) == 180,
		"fascist 10% tax math mismatch on 200")
	var c_wild := compute_tax(200, "wilderness")
	_expect(failures, bool(c_wild["ok"]) and int(c_wild["tax"]) == 0 and int(c_wild["seller_got"]) == 200,
		"wilderness must be untaxed")
	_expect(failures, not bool(compute_tax(-5, "monarchy")["ok"]),
		"negative price must be rejected")

	var accts := {"alice": 100, "bob": 10, "treasury": 50}
	var bad_recip := transfer_with_tax(accts, "alice", "bob", "", 50, "monarchy")
	_expect(failures, not bool(bad_recip["ok"]) and str(bad_recip["reason"]) == "missing_tax_recipient",
		"tax > 0 with empty recipient must be rejected (no burned money)")
	_expect(failures, int(accts["alice"]) == 100 and int(accts["bob"]) == 10,
		"failed transfer must not mutate balances")
	var bad_missing := transfer_with_tax(accts, "alice", "bob", "ghost", 50, "fascist")
	_expect(failures, not bool(bad_missing["ok"]),
		"tax > 0 with nonexistent recipient must be rejected")
	var ok_tx := transfer_with_tax(accts, "alice", "bob", "treasury", 100, "fascist")
	_expect(failures, bool(ok_tx["ok"]) and int(ok_tx["tax"]) == 10 and int(ok_tx["seller_got"]) == 90,
		"valid taxed transfer failed")
	_expect(failures, int(accts["alice"]) + int(accts["bob"]) + int(accts["treasury"]) == 160,
		"total money must be conserved (no burned money)")
	var ok_zero := transfer_with_tax(accts, "bob", "alice", "", 20, "anarchist")
	_expect(failures, bool(ok_zero["ok"]) and int(ok_zero["tax"]) == 0,
		"0% tax transfer should succeed without recipient")

	# 3. Director non-claim guard
	var cp = (load("res://scripts/claim_protection.gd") as GDScript).new() # global class cache may not know us yet
	_expect(failures, not cp.director_enabled, "director must default OFF")
	_expect(failures, not cp.director_can_claim(), "director must never claim when OFF")
	cp.set_director_enabled(true)
	_expect(failures, not cp.director_can_claim(), "director must never claim when ON")
	_expect(failures, not bool(cp.create_claim("director", 0, 0, 10)["ok"]),
		"create_claim must reject actor_id='director'")
	_expect(failures, not bool(cp.create_claim("bot_1", 0, 0, 10, {"is_director": true})["ok"]),
		"create_claim must reject is_director=true")
	cp.set_director_enabled(false)

	# 4. site territory quantized to chunks (center within claim_radius)
	var sites := [
		{
			"id": "village:0,0",
			"kind": "village",
			"name": "Ashenford",
			"pos": Vector2i(100, 100),
			"faction": "Iron Pact",
			"government": "feudal",
			"claim_radius": 50,
			"contested": false,
		},
		{
			"id": "ruin:0,1",
			"kind": "ruin",
			"name": "Ruined Keep",
			"pos": Vector2i(100, 105),
			"faction": "",
			"government": "",
		},
	]
	_expect(failures, is_inside_site_claim(140, 100, sites[0]), "chunk center inside site radius")
	_expect(failures, not is_inside_site_claim(150, 100, sites[0]),
		"chunk whose center is outside site radius is wilderness (chunk claims)")
	_expect(failures, chunk_of(-1, -1) == Vector2i(-1, -1), "negative chunk floor")
	_expect(failures, chunk_of(15, 16) == Vector2i(0, 1), "chunk boundary")
	_expect(failures, not is_inside_site_claim(100, 105, sites[1]), "ruin without claim_radius ignored")
	_expect(failures, str(site_covering(100, 105, sites).get("id", "")) == "village:0,0",
		"site_covering should pick village and ignore ruin")

	# 5. Player claim CRUD & permissions
	var r_ok = cp.create_claim("alice", 0, 0, 12, {
		"name": "Alice Keep",
		"faction": "Guild",
		"government": "republic",
		"sites": sites,
		"created_at": 1000,
	})
	_expect(failures, bool(r_ok["ok"]), "alice create_claim should succeed")
	var cid = str(r_ok["claim"]["id"])
	_expect(failures, not bool(cp.create_claim("bob", 10, 0, 12)["ok"]),
		"same chunk claimed twice must be rejected")
	_expect(failures, not bool(cp.create_claim("bob", 100, 100, 10, {"sites": sites})["ok"]),
		"chunk inside site village must be rejected")
	_expect(failures, not bool(cp.create_claim("", 300, 300, 10)["ok"]),
		"empty owner must be rejected")

	_expect(failures, bool(cp.set_member(cid, "alice", "bob", true)["ok"]), "owner adds member")
	_expect(failures, not bool(cp.set_member(cid, "carol", "dave", true)["ok"]), "non-owner cannot add member")
	_expect(failures, bool(cp.set_ally(cid, "alice", "carol", true)["ok"]), "owner adds ally")

	_expect(failures, cp.can_break("alice", 5, 10, 5), "owner can break")
	_expect(failures, cp.can_place("bob", 5, 10, 5), "member can place")
	_expect(failures, cp.can_interact("carol", 5, 10, 5), "ally can interact")
	_expect(failures, not cp.can_place("carol", 5, 10, 5), "ally cannot place by default")
	_expect(failures, not cp.can_break("dave", 5, 10, 5), "outsider cannot break")
	_expect(failures, not cp.can_interact("dave", 5, 10, 5), "outsider cannot interact by default")
	_expect(failures, cp.can_break("dave", 5, 10, 5, {"is_flying": true}), "flying override allowed")

	_expect(failures, bool(cp.set_claim_flags(cid, "alice", {"allow_ally_build": true})["ok"]),
		"owner enables ally build")
	_expect(failures, cp.can_place("carol", 5, 10, 5), "ally can place when enabled")
	_expect(failures, not cp.can_break("dave", 100, 10, 100, {"sites": sites}),
		"outsider blocked in site_gen village")
	_expect(failures, cp.can_break("dave", 100, 10, 100, {"sites": sites, "is_existing_player_edit": true}),
		"existing player edit allowed in site_gen village")
	_expect(failures, cp.can_interact("dave", 100, 10, 100, {"sites": sites}),
		"interact allowed in site_gen village")
	_expect(failures, cp.can_place("dave", 500, 10, 500, {"sites": sites}),
		"wilderness place allowed")

	# 6. Map overlay snapshot
	var ov = cp.build_map_overlay(Vector2i(50, 50), 200, sites)
	_expect(failures, (ov["player_claims"] as Array).size() == 1
		and (ov["player_claims"][0]["rect"] as Array) == [0, 0, 16, 16],
		"overlay player entry is the claimed chunk rect")
	_expect(failures, (ov["site_claims"] as Array).size() > 1,
		"overlay site territory is chunk rects")
	_expect(failures, int(ov["site_claims"][0]["tax_rate"]) == 5, "overlay site tax_rate mismatch")
	var ov_far = cp.build_map_overlay(Vector2i(9000, 9000), 100, sites)
	_expect(failures, (ov_far["player_claims"] as Array).is_empty() and (ov_far["site_claims"] as Array).is_empty(),
		"far overlay should be empty")

	# 7. Hermetic JSON serialize/restore round-trip + tampered director claim guard
	var saved = cp.to_dict()
	var json_str := JSON.stringify(saved)
	var parsed: Variant = JSON.parse_string(json_str)
	_expect(failures, parsed is Dictionary, "JSON round-trip must parse as Dictionary")
	if parsed is Dictionary:
		var pd: Dictionary = parsed
		(pd["claims"] as Array).append({
			"id": "tampered:dir",
			"owner_id": "director",
			"owner_is_director": true,
			"chunks": [[12, 12]],
			"home_chunk": [12, 12],
		})
		var cp2 = (load("res://scripts/claim_protection.gd") as GDScript).new()
		var res = cp2.from_dict(pd)
		_expect(failures, bool(res["ok"]) and int(res["loaded"]) == 1 and int(res["skipped"]) == 1,
			"restore should load 1 valid claim and skip tampered director claim")
		_expect(failures, cp2.claims.has(cid) and not cp2.claims.has("tampered:dir"),
			"restored claims mismatch")
		_expect(failures, cp2.can_place("carol", 5, 10, 5), "restored allow_ally_build preserved")

	# 8. Release permissions
	_expect(failures, not bool(cp.release_claim(cid, "bob")["ok"]), "member cannot release claim")
	_expect(failures, bool(cp.release_claim(cid, "alice")["ok"]), "owner can release claim")
	_expect(failures, cp.claims.is_empty(), "claims should be empty after release")

	# 9. Plugin cost/cap: home free, 50/chunk to named recipient, cap.
	var cp3 = (load("res://scripts/claim_protection.gd") as GDScript).new()
	var accts3 := {"alice": 120, "realm:upkeep": 0}
	var home = cp3.create_claim("alice", 0, 0, 16, {"accounts": accts3,
		"recipient_id": "realm:upkeep", "government": "warband",
		"member_count": 1, "created_at": 1000})
	_expect(failures, bool(home["ok"]) and int(home["cost"]) == 0
		and bool(home["is_home"]), "home chunk free")
	var second = cp3.create_claim("alice", 16, 0, 16, {"accounts": accts3,
		"recipient_id": "realm:upkeep", "government": "warband",
		"member_count": 1, "created_at": 1001})
	_expect(failures, bool(second["ok"]) and int(second["cost"]) == 50
		and int(accts3["alice"]) == 70 and int(accts3["realm:upkeep"]) == 50,
		"second chunk costs 50 to named recipient, none burned")
	var no_recip = cp3.create_claim("alice", 32, 0, 16, {"accounts": accts3,
		"government": "warband", "member_count": 1})
	_expect(failures, not bool(no_recip["ok"])
		and str(no_recip["reason"]) == "missing_claim_recipient",
		"no recipient, no claim (no burned money)")
	# Warband cap with 1 member = (10+5)/2 = 7 chunks.
	for i in range(2, 7):
		accts3["alice"] = 1000
		cp3.create_claim("alice", i * 16, 0, 16, {"accounts": accts3,
			"recipient_id": "realm:upkeep", "government": "warband",
			"member_count": 1, "created_at": 1000 + i})
	var over_cap = cp3.create_claim("alice", 7 * 16, 0, 16, {"accounts": accts3,
		"recipient_id": "realm:upkeep", "government": "warband",
		"member_count": 1})
	_expect(failures, not bool(over_cap["ok"])
		and str(over_cap["reason"]) == "claim_cap_reached"
		and int(over_cap["cap"]) == 7, "warband cap 7 enforced")
	_expect(failures, not cp3.can_break("dave", 20, 10, 5),
		"outsider blocked in second chunk")
	_expect(failures, cp3.can_break("dave", 20, 10, 20),
		"adjacent unclaimed chunk is wilderness")

	# 10. Upkeep: progressive daily, grace, oldest non-home drops.
	var accts4 := {"alice": 0, "realm:upkeep": 0}
	var rows = cp3.tick_upkeep(accts4, "realm:upkeep", 1000 + 86400)
	_expect(failures, str(rows[0]["status"]) == "paid"
		and int(rows[0]["due"]) == 0,
		"warband first 15 chunks upkeep-free")
	var cp4 = (load("res://scripts/claim_protection.gd") as GDScript).new()
	var accts5 := {"bob": 1000, "realm:upkeep": 0}
	cp4.create_claim("bob", 0, 0, 16, {"accounts": accts5,
		"recipient_id": "realm:upkeep", "government": "monarchy",
		"member_count": 4, "created_at": 1000})
	cp4.create_claim("bob", 16, 0, 16, {"accounts": accts5,
		"recipient_id": "realm:upkeep", "government": "monarchy",
		"member_count": 4, "created_at": 1010})
	var paid = cp4.tick_upkeep(accts5, "realm:upkeep", 1000 + 86400)
	# 2 chunks: raw 4/day, monarchy -25% = 3.
	_expect(failures, str(paid[0]["status"]) == "paid"
		and int(paid[0]["due"]) == 3 and int(accts5["realm:upkeep"]) == 53,
		"monarchy upkeep 3/day to recipient")
	accts5["bob"] = 0
	var warn = cp4.tick_upkeep(accts5, "realm:upkeep", 1000 + 2 * 86400)
	_expect(failures, str(warn[0]["status"]) == "grace_warning",
		"empty treasury warns, no silent wipe")
	_expect(failures, cp4.group_chunk_count("bob", "") == 2,
		"nothing dropped during grace")
	var dropped = cp4.tick_upkeep(accts5, "realm:upkeep", 1000 + 2 * 86400 + 24 * 3600)
	_expect(failures, str(dropped[0]["status"]) == "dropped_oldest"
		and cp4.group_chunk_count("bob", "") == 1
		and not cp4.claim_at(0, 0).is_empty(),
		"after 24h grace oldest non-home drops, home kept")

	# 11. Radius save v1 migrates to intersected chunks.
	var cp5 = (load("res://scripts/claim_protection.gd") as GDScript).new()
	var mig = cp5.from_dict({"version": 1, "claims": [{
		"id": "old", "owner_id": "carol", "pos": [8, 8], "radius": 16,
		"name": "Old Radius", "created_at": 5}]})
	_expect(failures, bool(mig["ok"]) and int(mig["loaded"]) == 1
		and int(mig["migrated_chunks"]) >= 4, "v1 radius migrates to chunks")
	_expect(failures, not cp5.can_break("dave", 8, 10, 8),
		"migrated home chunk protected")
	_expect(failures, cp5.can_break("dave", 200, 10, 200),
		"outside migrated chunks is wilderness")

	return failures
