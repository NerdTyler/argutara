class_name WiringCFederation
extends RefCounted
## Lane C1: federation relay pub/sub + security HIGH fixes at the
## module layer (v0.23.43 base). main.gd is the integrator's file
## and is NOT touched by this lane; exact hooks are in
## docs/WIRING_C.md.
##
## What this module is: the single boundary every relay-supplied
## kind-30078 envelope must cross before any module importer sees
## it. Audit refs are docs/SECURITY_AUDIT.md (2026-12-20).
##
## - HIGH #3 (unsigned importers, no author policy): authorize()
##   enforces strict shape -> kind/d/t tags -> freshness -> author
##   allowlist (node keys for federation domains, the actor's own
##   key for per-player domains, pinned authors for the price
##   book) -> Schnorr verify -> actor/node binding -> seq/ts sanity
##   -> dedup + per-(author,d) high-water replay guard. The 46
##   Gemini import_*_event functions are only ever invoked through
##   import_verified()/route_event() with a sanitized, verified
##   event (unsigned sidecar fields such as "payload" are stripped,
##   so importers parse the signed content string only). An empty
##   allowlist fails closed: nothing imports until Gord/Tyler pins
##   the node keys. There is deliberately no "any signed key"
##   policy for state-bearing domains.
## - HIGH #6 (letters plaintext + escrow minting): mail is never
##   subscribed to or published on the public relay (publish guard
##   rejects it), import requires an explicit private transport
##   (host-unwrapped NIP-17 / local), sender == event author, and
##   enclosed coins/items import only against a previously recorded
##   verified debit of exactly that value, consumed exactly once.
##   Forged mail mints nothing.
## - HIGH #9 (relay mod spoofing): listing author_npub must resolve
##   to the event pubkey, d tag must equal argutara-mod:<id>, every
##   file hash/size is verified before install is even offered,
##   duplicate paths are rejected, a manifest entry pointing at
##   code not in the listing (stale local main.lua activation) is
##   rejected, pre-existing non-listing files require a clean-dir
##   install, and silent author change / downgrade are refused.
## - HIGH #10 (unauthenticated Schnorr CPU, no limits): cheap
##   checks and the allowlist run before verify; verify attempts,
##   accepted events, publishes, packet size, queue depth and
##   packets-per-poll are all capped (token buckets, injectable
##   clock for tests).
## - MED #11 (price-book/profile author binding): pinned-author
##   price-book gate and verified, author-matched, sanitized
##   kind-0 profile names.
##
## Transport: one WebSocketPeer to wss://relay.argutus.party
## (canonical hostname only; ws://, IP literals and userinfo are
## rejected so a home IP can never be dialed or leaked by config).
## No private key is ever held, stored, logged or transmitted by
## this module: the host signs locally and hands over signed
## events; publish() re-verifies before queueing. Balances never
## publish (federation doctrine: prices travel, balances don't).
##
## Godot 4.8 headless safety: selftest() uses load() + untyped
## vars, never WiringCFederation.new() inside itself, and does no
## network or disk I/O (transport is exercised via filter/queue
## builders only).

signal event_accepted(event: Dictionary, verdict: Dictionary)
signal event_rejected(reason: String, event_id: String)
signal mod_listing_verified(listing: Dictionary)
signal publish_result(event_id: String, ok: bool, message: String)
signal status_changed(status: String)

const NostrMod := preload("res://scripts/nostr_identity.gd")
const RelayModsMod := preload("res://scripts/relay_mods.gd")
const LettersMailMod := preload("res://scripts/letters_mail.gd")

const RELAY_URL := "wss://relay.argutus.party"
const RELAY_HOST := "relay.argutus.party"
const KIND_APP_DATA := 30078
const KIND_PROFILE := 0
const FED_T_TAG := "argutus-fed"
const MAIL_D_TAG := "argutara-mail"
const PRICE_BOOK_D_TAG := "price-book"
const MOD_D_PREFIX := "argutara-mod:"
const VALID_NODES := ["argutara", "vanilla", "hybrid"]
const FED_D_TAGS := [
	"argutara-claim_protection", "argutara-company_shops",
	"argutara-market_stalls",
]

const POLICY_NODE := "node_allowlist"
const POLICY_ACTOR := "actor_self"
const POLICY_PRICE := "price_book_authors"

const MAX_PACKET_BYTES := 512 * 1024
const MAX_CONTENT_BYTES := 512 * 1024
const MAX_TAGS := 32
const MAX_TAG_PARTS := 8
const MAX_TAG_PART_CHARS := 256
const MAX_SEEN_IDS := 8192
const MAX_OUT_QUEUE := 64
const MAX_PACKETS_PER_POLL := 32
const DEFAULT_MAX_AGE_SEC := 30 * 86400
const PRICE_MAX_AGE_SEC := 2 * 86400
const FUTURE_SKEW_SEC := 300
const DEFAULT_MAX_SEQ_JUMP := 1000000
const MAX_ENCLOSED_COINS := 1000000
const MAX_ENCLOSED_ITEMS := 12
const MAX_ITEM_QTY := 999

## The 46 Gemini import_*_event functions (audit HIGH #3) plus
## their d tags, for register_known_importers(). Policy defaults
## to node_allowlist (fail closed); only clearly per-player
## domains are actor_self. letters_mail is deliberately absent:
## mail goes through import_letters_event(), never the registry.
## market_order_book is the price book (pinned authors).
const KNOWN_IMPORTERS := [
	["accessibility_audit", "import_accessibility_event", "argutara-accessibility-audit", POLICY_NODE],
	["achievements_wiring", "import_achievement_event", "argutara-achievements-wiring", POLICY_ACTOR],
	["advancement_tree", "import_advancement_event", "argutara-advancements", POLICY_ACTOR],
	["artifacts_relics", "import_relic_event", "argutara-relics", POLICY_NODE],
	["biome_ambience", "import_ambience_event", "argutara-ambience", POLICY_NODE],
	["blockades_siege", "import_siege_event", "argutara-siege", POLICY_NODE],
	["brewing", "import_brewing_event", "argutara-brewing", POLICY_NODE],
	["chiseling_blueprints", "import_blueprint_event", "argutara-blueprints", POLICY_NODE],
	["claim_expansion", "import_claim_expansion_event", "argutara-claim-expansion", POLICY_NODE],
	["company_director_ai", "import_director_event", "argutara-company-director-ai", POLICY_NODE],
	["company_hiring", "import_hiring_event", "argutara-hiring", POLICY_NODE],
	["content_volume_pack", "import_volume_event", "argutara-content-volume", POLICY_NODE],
	["crown_succession", "import_crown_event", "argutara-crown", POLICY_NODE],
	["data_pack_examples", "import_pack_event", "argutara-data-pack-examples", POLICY_NODE],
	["dungeon_generator", "import_dungeon_event", "argutara-dungeon-generator", POLICY_NODE],
	["enchanting", "import_enchant_event", "argutara-enchanting", POLICY_NODE],
	["faction_diplomacy", "import_diplomacy_event", "argutara-diplomacy", POLICY_NODE],
	["faith_rituals", "import_faith_event", "argutara-faith", POLICY_NODE],
	["fishing_loot", "import_fishing_event", "argutara-fishing-loot", POLICY_NODE],
	["justice_court", "import_justice_event", "argutara-justice", POLICY_NODE],
	["market_order_book", "import_price_book_event", PRICE_BOOK_D_TAG, POLICY_PRICE],
	["mercenaries", "import_mercenary_event", "argutara-mercenaries", POLICY_NODE],
	["mmo_progression", "import_mmo_event", "argutara-mmo", POLICY_ACTOR],
	["mod_browser_curation", "import_mod_listing_event", "argutara-mod-browser-curation", POLICY_NODE],
	["mounts", "import_mount_event", "argutara-mounts", POLICY_ACTOR],
	["music_discs", "import_disc_event", "argutara-music-discs", POLICY_NODE],
	["npc_dialogue", "import_dialogue_event", "argutara-dialogue", POLICY_NODE],
	["npc_needs_jobs", "import_npc_jobs_event", "argutara-npc-jobs", POLICY_NODE],
	["photo_spectator", "import_replay_markers_event", "argutara-photo-spectator", POLICY_ACTOR],
	["races_classes", "import_character_event", "argutara-characters", POLICY_ACTOR],
	["rails_carts", "import_rail_event", "argutara-rails-carts", POLICY_NODE],
	["rune_circuits", "import_circuit_event", "argutara-rune-circuits", POLICY_NODE],
	["schemes_intrigue", "import_scheme_event", "argutara-schemes", POLICY_NODE],
	["seasonal_calendar", "import_calendar_schedule_event", "argutara-seasonal-calendar", POLICY_NODE],
	["server_browser", "import_listing_event", "argutara-server-browser", POLICY_NODE],
	["shader_presets", "import_preset_event", "argutara-shader-presets", POLICY_NODE],
	["skin_cape_gallery", "import_cosmetic_event", "argutara-skin-cape-gallery", POLICY_ACTOR],
	["sorcery_spells", "import_sorcery_event", "argutara-sorcery-spells", POLICY_NODE],
	["structure_pack_2", "import_federation_event", "argutara-structures", POLICY_NODE],
	["tournaments", "import_tournament_event", "argutara-tournaments", POLICY_NODE],
	["tutorial_quests", "import_progress_event", "argutara-tutorial", POLICY_ACTOR],
	["vehicles", "import_vehicle_event", "argutara-vehicles", POLICY_NODE],
	["villager_trades", "import_trade_event", "argutara-villager-trades", POLICY_NODE],
	["weather_seasons", "import_calendar_event", "argutara-calendar", POLICY_NODE],
	["worldedit_tools", "import_edit_event", "argutara-worldedit-tools", POLICY_NODE],
]

# --- configuration (host-set via configure(); defaults fail closed) ---
var relay_url: String = RELAY_URL
var allow_custom_relay: bool = false
var node_allowlist: Dictionary = {} # node_id -> Array[String] pubkey hex
var domain_allowlist: Dictionary = {} # d_tag -> Array[String] pubkey hex
var price_book_authors: Array = [] # Array[String] pubkey hex
var self_pubkey: String = "" # publish author pin ("" = any signed, host's key)
var subscribe_d_tags: Array = [] # extra d tags beyond registry + fed + price
var subscribe_mods: bool = true
var max_age_sec: int = DEFAULT_MAX_AGE_SEC
var max_seq_jump: int = DEFAULT_MAX_SEQ_JUMP
var verify_per_minute: float = 30.0
var verify_per_author_per_minute: float = 10.0
var accepted_per_author_per_minute: float = 60.0
var publish_per_minute: float = 12.0
var now_override: float = -1.0 # test clock; -1 = system time

# --- callbacks (host wiring; signals mirror these) ---
var on_event: Callable = Callable() # func(event, verdict)
var on_mod_listing: Callable = Callable() # func(listing)
var on_status: Callable = Callable() # func(status: String)

# --- boundary state ---
var _seen_order: Array = []
var _seen_set: Dictionary = {}
var _highwater: Dictionary = {} # author|d -> {created_at, seq}
var _debits: Dictionary = {} # letter_id -> verified debit record
var _registry: Dictionary = {} # name -> {importer, policy}
var _buckets: Dictionary = {} # key -> {tokens, last}
var stats: Dictionary = {"accepted": 0, "rejected": 0, "by_reason": {}}

# --- transport state ---
var _ws: WebSocketPeer = null
var _want_connected: bool = false
var _sent_req: bool = false
var _reconnect_at: float = 0.0
var _backoff_sec: float = 2.0
var _out_queue: Array = []
var _pending_ok: Dictionary = {}
var last_status: String = "idle"
var eose_received: bool = false


func _now() -> float:
	return now_override if now_override >= 0.0 \
		else Time.get_unix_time_from_system()


# ---------------------------------------------------------------------------
# Pure helpers
# ---------------------------------------------------------------------------

static func normalize_pubkey(value: String) -> String:
	## npub1... or 64-hex -> lowercase pubkey hex; "" if neither.
	var v := value.strip_edges()
	if v.begins_with("npub1"):
		return NostrMod.pubkey_hex_from_npub(v).to_lower()
	if v.length() == 64 and _is_hex(v):
		return v.to_lower()
	return ""


static func _is_hex(v: String) -> bool:
	for ch in v:
		if not ((ch >= "0" and ch <= "9") or (ch >= "a" and ch <= "f")
				or (ch >= "A" and ch <= "F")):
			return false
	return not v.is_empty()


static func is_safe_slug(v: String) -> bool:
	## [a-z0-9][a-z0-9_-]{0,63} — ids that may become paths.
	if v.is_empty() or v.length() > 64:
		return false
	for i in v.length():
		var ch := v[i]
		var ok := (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") \
			or (i > 0 and (ch == "-" or ch == "_"))
		if not ok:
			return false
	return true


static func validate_relay_url(url: String,
		allow_custom: bool = false) -> String:
	## "" when dialable. Canonical wss hostname only by default:
	## no ws://, no IP literals (a home/tailnet IP must never be
	## configured, dialed or leaked), no userinfo, no path/query.
	var u := url.strip_edges()
	if not u.begins_with("wss://"):
		return "relay_url_must_be_wss"
	var rest := u.substr(6)
	if rest.contains("@") or rest.contains("?") or rest.contains("#"):
		return "relay_url_has_userinfo_or_query"
	var host := rest.split("/")[0].split(":")[0].to_lower()
	if host.is_empty():
		return "relay_url_missing_host"
	if host.replace(".", "").is_valid_int() or host.contains("[") \
			or host == "localhost":
		return "relay_url_ip_or_localhost_refused"
	if not allow_custom and host != RELAY_HOST:
		return "relay_url_not_canonical"
	return ""


static func tag_values(tags: Array, key: String) -> Array:
	var out: Array = []
	for tag in tags:
		if tag is Array and tag.size() >= 2 and str(tag[0]) == key:
			out.append(str(tag[1]))
	return out


static func sanitize_display_name(raw: String) -> String:
	var out := ""
	for ch in raw:
		var code := ch.unicode_at(0)
		if code >= 32 and code != 127:
			out += ch
	return out.strip_edges().left(40)


static func items_hash(items: Array) -> String:
	## Canonical escrow fingerprint: sorted "item_id:qty" lines.
	var parts: Array = []
	for entry in items:
		if entry is Dictionary:
			parts.append("%s:%d" % [str(entry.get("item_id", "")),
				int(entry.get("qty", 0))])
	parts.sort()
	return "\n".join(parts).sha256_text()


func configure(cfg: Dictionary) -> Dictionary:
	## Host configuration. Allowlist entries may be npub or hex;
	## unresolvable entries are reported, never silently trusted.
	var errors: Array = []
	if cfg.has("relay_url"):
		relay_url = str(cfg["relay_url"])
	if cfg.has("allow_custom_relay"):
		allow_custom_relay = bool(cfg["allow_custom_relay"])
	var url_err := validate_relay_url(relay_url, allow_custom_relay)
	if url_err != "":
		errors.append(url_err)
	node_allowlist = _normalize_allowlist(
		cfg.get("node_allowlist", node_allowlist), errors)
	domain_allowlist = _normalize_allowlist(
		cfg.get("domain_allowlist", domain_allowlist), errors)
	if cfg.has("price_book_authors"):
		price_book_authors = _normalize_key_list(
			cfg["price_book_authors"], errors)
	if cfg.has("self_pubkey"):
		self_pubkey = normalize_pubkey(str(cfg["self_pubkey"]))
		if str(cfg["self_pubkey"]).strip_edges() != "" \
				and self_pubkey == "":
			errors.append("self_pubkey_unresolvable")
	if cfg.has("subscribe_d_tags"):
		subscribe_d_tags = (cfg["subscribe_d_tags"] as Array).duplicate()
	if cfg.has("subscribe_mods"):
		subscribe_mods = bool(cfg["subscribe_mods"])
	if cfg.has("max_age_sec"):
		max_age_sec = maxi(0, int(cfg["max_age_sec"]))
	if cfg.has("max_seq_jump"):
		max_seq_jump = maxi(1, int(cfg["max_seq_jump"]))
	return {"ok": errors.is_empty(), "errors": errors}


func _normalize_key_list(raw: Variant, errors: Array) -> Array:
	var out: Array = []
	if raw is Array:
		for entry in raw:
			var key := normalize_pubkey(str(entry))
			if key == "":
				errors.append("allowlist_entry_unresolvable")
			elif not out.has(key):
				out.append(key)
	return out


func _normalize_allowlist(raw: Variant, errors: Array) -> Dictionary:
	var out: Dictionary = {}
	if raw is Dictionary:
		for k in raw:
			out[str(k)] = _normalize_key_list(raw[k], errors)
	return out


func _allowlist_configured() -> bool:
	if not price_book_authors.is_empty():
		return true
	for k in node_allowlist:
		if not (node_allowlist[k] as Array).is_empty():
			return true
	for k in domain_allowlist:
		if not (domain_allowlist[k] as Array).is_empty():
			return true
	return false


# ---------------------------------------------------------------------------
# Rate limiting (token buckets; checked before expensive verify)
# ---------------------------------------------------------------------------

func _take_token(key: String, per_minute: float) -> bool:
	if per_minute <= 0.0:
		return false
	var now := _now()
	var bucket: Dictionary = _buckets.get(key,
		{"tokens": per_minute, "last": now})
	var tokens := minf(per_minute, float(bucket["tokens"])
		+ (now - float(bucket["last"])) * per_minute / 60.0)
	bucket["last"] = now
	if tokens < 1.0:
		bucket["tokens"] = tokens
		_buckets[key] = bucket
		return false
	bucket["tokens"] = tokens - 1.0
	_buckets[key] = bucket
	return true


func _reject(reason: String, event_id: String = "") -> Dictionary:
	stats["rejected"] = int(stats["rejected"]) + 1
	var by: Dictionary = stats["by_reason"]
	by[reason] = int(by.get(reason, 0)) + 1
	event_rejected.emit(reason, event_id)
	return {"ok": false, "status": "rejected", "reason": reason,
		"event_id": event_id}


# ---------------------------------------------------------------------------
# The boundary gate (HIGH #3 / #10 / #11)
# ---------------------------------------------------------------------------

static func _integral(value: Variant) -> bool:
	## JSON numbers arrive as float; accept integral int/float only.
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) == TYPE_FLOAT:
		return value == floorf(value) and absf(value) < 9.0e15
	return false


func _shape_error(event: Dictionary, want_kind: int) -> String:
	## Cheap exact-shape checks; runs before any crypto.
	for key in ["id", "pubkey", "created_at", "kind", "tags",
			"content", "sig"]:
		if not event.has(key):
			return "missing_field_" + key
	if typeof(event["id"]) != TYPE_STRING \
			or str(event["id"]).length() != 64 \
			or not _is_hex(str(event["id"])):
		return "bad_id"
	if typeof(event["pubkey"]) != TYPE_STRING \
			or str(event["pubkey"]).length() != 64 \
			or not _is_hex(str(event["pubkey"])):
		return "bad_pubkey"
	if typeof(event["sig"]) != TYPE_STRING \
			or str(event["sig"]).length() != 128 \
			or not _is_hex(str(event["sig"])):
		return "bad_signature_shape" # unsigned envelopes land here
	if not _integral(event["kind"]) or int(event["kind"]) != want_kind:
		return "wrong_kind"
	if not _integral(event["created_at"]) \
			or int(event["created_at"]) <= 0:
		return "bad_created_at"
	if typeof(event["content"]) != TYPE_STRING:
		return "content_not_string" # decoded-dict content is unsigned
	if str(event["content"]).to_utf8_buffer().size() \
			> MAX_CONTENT_BYTES:
		return "content_too_large"
	if typeof(event["tags"]) != TYPE_ARRAY \
			or (event["tags"] as Array).size() > MAX_TAGS:
		return "bad_tags"
	for tag in event["tags"]:
		if typeof(tag) != TYPE_ARRAY or (tag as Array).is_empty() \
				or (tag as Array).size() > MAX_TAG_PARTS:
			return "bad_tag"
		for part in tag:
			if typeof(part) != TYPE_STRING \
					or str(part).length() > MAX_TAG_PART_CHARS:
				return "bad_tag_part"
	return ""


static func sanitized_event(event: Dictionary) -> Dictionary:
	## Only the seven signed NIP-01 fields cross the boundary.
	## Sidecars ("payload", "envelope_type", "_author_pubkey", ...)
	## are unsigned and are stripped before any importer runs.
	return {
		"id": str(event["id"]).to_lower(),
		"pubkey": str(event["pubkey"]).to_lower(),
		"created_at": int(event["created_at"]),
		"kind": int(event["kind"]),
		"tags": (event["tags"] as Array).duplicate(true),
		"content": str(event["content"]),
		"sig": str(event["sig"]).to_lower(),
	}


func authorize(event: Dictionary, policy: Dictionary = {}) -> Dictionary:
	## Verify + authorize one envelope. policy keys:
	##   kind (30078), expected_d ("" = any single d),
	##   require_t (FED_T_TAG; "" = none),
	##   author_policy (POLICY_NODE default / POLICY_ACTOR /
	##     POLICY_PRICE), max_age_sec (override; 0 = no age cap),
	##   consume (true: dedup/high-water recorded on success —
	##     exactly-once; false: peek, for price/profile/mod checks)
	## Returns verdict; on ok, verdict.event is the sanitized
	## event and verdict.inner the parsed content ({} if not JSON).
	var want_kind := int(policy.get("kind", KIND_APP_DATA))
	var shape := _shape_error(event, want_kind)
	if shape != "":
		return _reject(shape, str(event.get("id", "")))
	var ev := sanitized_event(event)
	var author := str(ev["pubkey"])
	var tags: Array = ev["tags"]
	var d_values := tag_values(tags, "d")
	if want_kind == KIND_APP_DATA:
		if d_values.size() != 1:
			return _reject("d_tag_count", str(ev["id"]))
		var expected_d := str(policy.get("expected_d", ""))
		if expected_d != "" and str(d_values[0]) != expected_d:
			return _reject("unexpected_d_tag", str(ev["id"]))
		var require_t := str(policy.get("require_t", FED_T_TAG))
		if require_t != "" \
				and not tag_values(tags, "t").has(require_t):
			return _reject("missing_t_tag", str(ev["id"]))
	var d_tag := str(d_values[0]) if not d_values.is_empty() else ""
	var node_values := tag_values(tags, "node")
	var node_id := str(node_values[0]) if not node_values.is_empty() else ""

	# Freshness (before crypto).
	var now := _now()
	var created := int(ev["created_at"])
	if created > int(now) + FUTURE_SKEW_SEC:
		return _reject("created_in_future", str(ev["id"]))
	var age_cap := int(policy.get("max_age_sec", max_age_sec))
	if age_cap > 0 and created < int(now) - age_cap:
		return _reject("created_too_old", str(ev["id"]))

	# Author policy (before crypto: non-allowlisted keys never
	# reach Schnorr verify).
	var author_policy := str(policy.get("author_policy", POLICY_NODE))
	match author_policy:
		POLICY_NODE:
			var allowed: Array = []
			if node_id != "":
				if not VALID_NODES.has(node_id) \
						and not node_allowlist.has(node_id):
					return _reject("unknown_node", str(ev["id"]))
				allowed.append_array(
					node_allowlist.get(node_id, []))
			allowed.append_array(domain_allowlist.get(d_tag, []))
			if allowed.is_empty():
				return _reject("allowlist_unconfigured",
					str(ev["id"]))
			if not allowed.has(author):
				return _reject("author_not_allowlisted",
					str(ev["id"]))
		POLICY_ACTOR:
			var actors := tag_values(tags, "actor-npub")
			if actors.is_empty() \
					or normalize_pubkey(str(actors[0])) != author:
				return _reject("actor_not_author", str(ev["id"]))
		POLICY_PRICE:
			if price_book_authors.is_empty():
				return _reject("allowlist_unconfigured",
					str(ev["id"]))
			if not price_book_authors.has(author):
				return _reject("author_not_allowlisted",
					str(ev["id"]))
		_:
			return _reject("unknown_author_policy", str(ev["id"]))

	# Verify budget, then Schnorr (HIGH #10).
	if not _take_token("verify:global", verify_per_minute) \
			or not _take_token("verify:" + author,
				verify_per_author_per_minute):
		return _reject("verify_rate_limited", str(ev["id"]))
	if not NostrMod.verify_event(ev):
		return _reject("bad_signature", str(ev["id"]))

	# Inner payload binding + seq/ts sanity (signed content only).
	var inner: Dictionary = {}
	var parsed: Variant = JSON.parse_string(str(ev["content"]))
	if parsed is Dictionary:
		inner = parsed
	var data: Dictionary = inner.get("data", {}) \
		if inner.get("data", {}) is Dictionary else {}
	for field in ["actor-npub", "actor_npub"]:
		var claimed := ""
		if field == "actor-npub":
			var vals := tag_values(tags, "actor-npub")
			claimed = str(vals[0]) if not vals.is_empty() else ""
		else:
			claimed = str(data.get(field, inner.get(field, "")))
		if claimed.strip_edges() != "" \
				and normalize_pubkey(claimed) != author:
			return _reject("actor_binding_mismatch", str(ev["id"]))
	var instance := str(inner.get("instance", ""))
	if node_id != "" and VALID_NODES.has(instance) \
			and instance != node_id:
		return _reject("node_binding_mismatch", str(ev["id"]))
	var seq := -1
	if inner.has("seq"):
		if not _integral(inner["seq"]) or int(inner["seq"]) < 0:
			return _reject("bad_seq", str(ev["id"]))
		seq = int(inner["seq"])
	if inner.has("ts") and _integral(inner["ts"]):
		var ts := int(inner["ts"])
		var ts_sec := ts / 1000 if ts > 100000000000 else ts
		if ts_sec > int(now) + FUTURE_SKEW_SEC:
			return _reject("ts_in_future", str(ev["id"]))

	# Dedup + replay high-water, recorded only after verify so a
	# forged copy cannot poison the cursor against the real event.
	var consume := bool(policy.get("consume", true))
	var hw_key := author + "|" + d_tag
	var hw: Dictionary = _highwater.get(hw_key, {})
	if consume and _seen_set.has(str(ev["id"])):
		return _reject("duplicate", str(ev["id"]))
	if not hw.is_empty():
		if created < int(hw.get("created_at", 0)):
			return _reject("replay_stale", str(ev["id"]))
		if seq >= 0 and int(hw.get("seq", -1)) >= 0 \
				and seq > int(hw["seq"]) + max_seq_jump:
			return _reject("seq_jump", str(ev["id"]))
	if consume:
		if not _take_token("accepted:" + author,
				accepted_per_author_per_minute):
			return _reject("author_rate_limited", str(ev["id"]))
		_record_seen(str(ev["id"]))
		_highwater[hw_key] = {
			"created_at": maxi(created, int(hw.get("created_at", 0))),
			"seq": maxi(seq, int(hw.get("seq", -1))),
		}
	stats["accepted"] = int(stats["accepted"]) + 1
	return {"ok": true, "status": "accepted", "reason": "",
		"event": ev, "inner": inner, "d_tag": d_tag,
		"node_id": node_id, "author_pubkey": author,
		"seq": seq, "event_id": str(ev["id"])}


func _record_consumed(verdict: Dictionary) -> bool:
	## Record dedup/high-water for a peek-authorized verdict after
	## downstream guards pass (letters: a debit rejection must not
	## burn the event, or the legitimate retry hits dedup).
	var event_id := str(verdict.get("event_id", ""))
	if _seen_set.has(event_id):
		return false
	_record_seen(event_id)
	var hw_key := str(verdict.get("author_pubkey", "")) + "|" \
		+ str(verdict.get("d_tag", ""))
	var hw: Dictionary = _highwater.get(hw_key, {})
	var ev: Dictionary = verdict.get("event", {})
	_highwater[hw_key] = {
		"created_at": maxi(int(ev.get("created_at", 0)),
			int(hw.get("created_at", 0))),
		"seq": maxi(int(verdict.get("seq", -1)),
			int(hw.get("seq", -1))),
	}
	return true


func _record_seen(event_id: String) -> void:
	if event_id.is_empty() or _seen_set.has(event_id):
		return
	_seen_set[event_id] = true
	_seen_order.append(event_id)
	while _seen_order.size() > MAX_SEEN_IDS:
		_seen_set.erase(str(_seen_order.pop_front()))


func import_verified(event: Dictionary, importer: Callable,
		policy: Dictionary = {}) -> Dictionary:
	## The only sanctioned way to feed a relay envelope to a
	## module importer. The importer runs iff authorize() passes,
	## and receives the sanitized event only.
	if not importer.is_valid():
		return _reject("importer_invalid")
	var verdict := authorize(event, policy)
	if not bool(verdict["ok"]):
		verdict["import_result"] = {}
		return verdict
	var result: Variant = importer.call(verdict["event"])
	verdict["import_result"] = result if result is Dictionary else {}
	return verdict


func register_importer(name: String, importer: Callable,
		policy: Dictionary) -> Dictionary:
	if str(policy.get("expected_d", "")) == "":
		return {"ok": false, "error": "expected_d_required"}
	if not importer.is_valid():
		return {"ok": false, "error": "importer_invalid"}
	_registry[name] = {"importer": importer,
		"policy": policy.duplicate(true)}
	return {"ok": true, "error": ""}


func register_known_importers(instances: Dictionary) -> Dictionary:
	## instances: module name -> module instance (host-owned).
	## Missing modules are reported, not fatal; unregistered
	## domains simply never import (fail closed).
	var registered: Array = []
	var missing: Array = []
	for row in KNOWN_IMPORTERS:
		var module_name := str(row[0])
		var inst: Variant = instances.get(module_name, null)
		if inst == null or not inst.has_method(str(row[1])):
			missing.append(module_name)
			continue
		var policy := {"expected_d": str(row[2]),
			"author_policy": str(row[3])}
		if str(row[3]) == POLICY_PRICE:
			policy["require_t"] = ""
			policy["max_age_sec"] = PRICE_MAX_AGE_SEC
		var res := register_importer(module_name,
			Callable(inst, str(row[1])), policy)
		if bool(res["ok"]):
			registered.append(module_name)
		else:
			missing.append(module_name)
	return {"registered": registered, "missing": missing}


func route_event(event: Dictionary) -> Dictionary:
	## Dispatch by d tag to the registered importer, through the
	## gate. Unknown d tags and mail never route.
	var tags: Variant = event.get("tags", [])
	var d_tag := ""
	if tags is Array:
		var vals := tag_values(tags, "d")
		d_tag = str(vals[0]) if vals.size() == 1 else ""
	if d_tag == MAIL_D_TAG:
		return _reject("mail_not_routed", str(event.get("id", "")))
	for name in _registry:
		var entry: Dictionary = _registry[name]
		if str(entry["policy"].get("expected_d", "")) == d_tag:
			var verdict := import_verified(event,
				entry["importer"], entry["policy"])
			verdict["domain"] = name
			if bool(verdict["ok"]):
				event_accepted.emit(verdict["event"], verdict)
			return verdict
	return _reject("no_registered_importer", str(event.get("id", "")))


# ---------------------------------------------------------------------------
# Price book + profile author binding (MED #11)
# ---------------------------------------------------------------------------

func authorize_price_book(event: Dictionary,
		consume: bool = false) -> Dictionary:
	var verdict := authorize(event, {
		"expected_d": PRICE_BOOK_D_TAG, "require_t": "",
		"author_policy": POLICY_PRICE,
		"max_age_sec": PRICE_MAX_AGE_SEC, "consume": consume})
	if bool(verdict["ok"]):
		var inner: Dictionary = verdict["inner"]
		if str(inner.get("kind", "price-book")) != "price-book" \
				or not (inner.get("items", null) is Dictionary):
			return _reject("not_a_price_book",
				str(verdict["event_id"]))
	return verdict


func authorize_profile(event: Dictionary,
		expected_pubkey: String) -> Dictionary:
	## Kind-0 profile: verified, author == the identity being
	## named, display name sanitized + capped. Returns {ok,name}.
	var expected := normalize_pubkey(expected_pubkey)
	if expected == "":
		return _reject("expected_pubkey_unresolvable")
	var shape := _shape_error(event, KIND_PROFILE)
	if shape != "":
		return _reject(shape, str(event.get("id", "")))
	if str(event["pubkey"]).to_lower() != expected:
		return _reject("profile_author_mismatch",
			str(event.get("id", "")))
	if not _take_token("verify:global", verify_per_minute):
		return _reject("verify_rate_limited", str(event.get("id", "")))
	var ev := sanitized_event(event)
	if not NostrMod.verify_event(ev):
		return _reject("bad_signature", str(ev["id"]))
	var parsed: Variant = JSON.parse_string(str(ev["content"]))
	if not (parsed is Dictionary):
		return _reject("profile_content_invalid", str(ev["id"]))
	var name := sanitize_display_name(str(parsed.get(
		"display_name", parsed.get("name", ""))))
	return {"ok": true, "status": "accepted", "reason": "",
		"name": name, "event_id": str(ev["id"])}


# ---------------------------------------------------------------------------
# Letters escrow minting guard (HIGH #6)
# ---------------------------------------------------------------------------

func record_verified_debit(letter_id: String, sender: String,
		coins: int, items: Array, idempotency_key: String = "") \
		-> Dictionary:
	## Host calls this ONLY after actually debiting the sender on
	## the sending node (no burned money: the debit names its
	## letter). Imported escrow must match a record here exactly
	## and consumes it, so value is moved, never minted.
	var sender_key := normalize_pubkey(sender)
	if letter_id.strip_edges() == "" or sender_key == "" \
			or coins < 0 or coins > MAX_ENCLOSED_COINS \
			or items.size() > MAX_ENCLOSED_ITEMS:
		return {"ok": false, "error": "bad_debit_record"}
	_debits[letter_id] = {"sender_pubkey": sender_key,
		"coins": coins, "items_hash": items_hash(items),
		"idempotency_key": idempotency_key,
		"recorded_at": int(_now())}
	return {"ok": true, "error": ""}


func import_letters_event(event: Dictionary, letters: Variant,
		opts: Dictionary = {}) -> Dictionary:
	## Mail import gate. opts.transport must be "private" (the
	## host unwrapped a NIP-17 gift wrap, or local transfer):
	## plaintext mail on the public relay is refused outright.
	if str(opts.get("transport", "")) != "private":
		return _reject("plaintext_mail_transport_refused",
			str(event.get("id", "")))
	# Peek: consume only after debit + import succeed, so a
	# debit rejection leaves the legitimate retry possible.
	var verdict := authorize(event, {
		"expected_d": MAIL_D_TAG, "require_t": FED_T_TAG,
		"author_policy": POLICY_ACTOR, "consume": false})
	if not bool(verdict["ok"]):
		return verdict
	var inner: Dictionary = verdict["inner"]
	var data: Dictionary = inner.get("data", {}) \
		if inner.get("data", {}) is Dictionary else {}
	var letter_id := str(data.get("letter_id", "")).strip_edges()
	var sender_key := normalize_pubkey(
		str(data.get("sender_npub", "")))
	if letter_id == "" or sender_key == "" \
			or sender_key != str(verdict["author_pubkey"]):
		return _reject("mail_sender_binding_mismatch",
			str(verdict["event_id"]))
	if str(data.get("recipient_id", "")).strip_edges() == "":
		return _reject("mail_missing_recipient",
			str(verdict["event_id"]))
	var coins := int(data.get("enclosed_coins", 0))
	var items: Array = data.get("enclosed_items", []) \
		if data.get("enclosed_items", []) is Array else []
	if coins < 0 or coins > MAX_ENCLOSED_COINS \
			or items.size() > MAX_ENCLOSED_ITEMS:
		return _reject("mail_enclosure_over_cap",
			str(verdict["event_id"]))
	for entry in items:
		if not (entry is Dictionary) \
				or int(entry.get("qty", 0)) <= 0 \
				or int(entry.get("qty", 0)) > MAX_ITEM_QTY \
				or str(entry.get("item_id", "")).strip_edges() == "":
			return _reject("mail_enclosure_invalid",
				str(verdict["event_id"]))
	var has_enclosures := coins > 0 or not items.is_empty()
	var debit: Dictionary = _debits.get(letter_id, {})
	if has_enclosures:
		if debit.is_empty():
			return _reject("escrow_without_verified_debit",
				str(verdict["event_id"]))
		if str(debit.get("sender_pubkey", "")) != sender_key \
				or int(debit.get("coins", -1)) != coins \
				or str(debit.get("items_hash", "")) \
					!= items_hash(items):
			return _reject("escrow_debit_mismatch",
				str(verdict["event_id"]))
	if letters == null or not letters.has_method("import_mail_event"):
		return _reject("letters_module_invalid",
			str(verdict["event_id"]))
	var result: Dictionary = letters.import_mail_event(
		verdict["event"])
	verdict["import_result"] = result
	if bool(result.get("ok", false)):
		_record_consumed(verdict)
		if has_enclosures and bool(result.get("applied", true)):
			_debits.erase(letter_id) # exactly-once consumption
	return verdict


# ---------------------------------------------------------------------------
# Relay mod spoofing + hash guard (HIGH #9)
# ---------------------------------------------------------------------------

func verify_relay_mod_event(event: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	## opts: installed {author_pubkey|author_npub, mod_version},
	## existing_files [relative paths already in user://mods/<id>],
	## install_into_clean_dir, allow_author_change, allow_downgrade.
	## Never installs; returns the bound listing for host consent UI.
	var shape := _shape_error(event, KIND_APP_DATA)
	if shape != "":
		return _reject(shape, str(event.get("id", "")))
	var ev := sanitized_event(event)
	var d_vals := tag_values(ev["tags"], "d")
	if d_vals.size() != 1 \
			or not str(d_vals[0]).begins_with(MOD_D_PREFIX):
		return _reject("not_a_mod_listing", str(ev["id"]))
	if not tag_values(ev["tags"], "t").has("argutara-mod"):
		return _reject("missing_t_tag", str(ev["id"]))
	if not _take_token("verify:global", verify_per_minute) \
			or not _take_token("verify:" + str(ev["pubkey"]),
				verify_per_author_per_minute):
		return _reject("verify_rate_limited", str(ev["id"]))
	var listing: Dictionary = RelayModsMod.parse_relay_event(ev)
	if listing.has("error"):
		return _reject("mod_listing_" + str(listing["error"])
			.replace(" ", "_"), str(ev["id"]))
	var author := str(ev["pubkey"])
	if normalize_pubkey(str(listing.get("author_npub", ""))) \
			!= author:
		return _reject("mod_author_spoof", str(ev["id"]))
	if str(d_vals[0]) != MOD_D_PREFIX + str(listing.get("id", "")) \
			or not is_safe_slug(str(listing.get("id", ""))):
		return _reject("mod_id_binding_mismatch", str(ev["id"]))
	var guard := guard_mod_install(listing, opts)
	if not bool(guard["ok"]):
		return guard
	# Authoritative identity for UI: derived, never content-claimed.
	listing["author_npub"] = NostrMod.npub_from_pubkey_hex(author)
	listing["_author_pubkey"] = author
	listing["_event_id"] = str(ev["id"])
	mod_listing_verified.emit(listing)
	if on_mod_listing.is_valid():
		on_mod_listing.call(listing)
	return {"ok": true, "status": "accepted", "reason": "",
		"listing": listing, "author_pubkey": author,
		"event_id": str(ev["id"])}


func guard_mod_install(listing: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	## Hash/size/duplicate/stale-code/author-change checks on a
	## parsed listing. Pure; writes nothing.
	var files: Array = listing.get("files", []) \
		if listing.get("files", []) is Array else []
	var seen_paths: Dictionary = {}
	var total := 0
	var manifest_text := ""
	for entry in files:
		if not (entry is Dictionary):
			return _reject("mod_bad_file_entry")
		var path := str(entry.get("path", ""))
		if seen_paths.has(path):
			return _reject("mod_duplicate_path")
		seen_paths[path] = true
		var data := Marshalls.base64_to_raw(
			str(entry.get("content_b64", "")))
		if data.size() != int(entry.get("size", -1)) \
				or RelayModsMod._sha256_hex(data) \
					!= str(entry.get("sha256", "")).to_lower():
			return _reject("mod_hash_mismatch")
		total += data.size()
		if path == "mod.toml":
			manifest_text = data.get_string_from_utf8()
	if total != int(listing.get("total_bytes", total)):
		return _reject("mod_total_bytes_mismatch")
	# Stale-code activation: manifest entry must be a file the
	# listing itself carries (data tier only, so .lua/.gd entry
	# pointing outside the listing is refused).
	for line in manifest_text.split("\n"):
		var trimmed := line.strip_edges()
		if trimmed.begins_with("entry"):
			var entry_path := trimmed.split("=", true, 1)[1] \
				.strip_edges().trim_prefix("\"") \
				.trim_suffix("\"") if trimmed.contains("=") else ""
			if entry_path != "" and not seen_paths.has(entry_path):
				return _reject("mod_stale_code_entry")
	# Pre-existing files the listing does not carry (e.g. an old
	# local main.lua) must not survive under a new manifest.
	var existing: Array = opts.get("existing_files", []) \
		if opts.get("existing_files", []) is Array else []
	if not bool(opts.get("install_into_clean_dir", false)):
		for path in existing:
			if not seen_paths.has(str(path)):
				return _reject("mod_existing_files_present")
	var installed: Dictionary = opts.get("installed", {}) \
		if opts.get("installed", {}) is Dictionary else {}
	if not installed.is_empty():
		var installed_author := normalize_pubkey(str(installed.get(
			"author_pubkey", installed.get("author_npub", ""))))
		var listing_author := normalize_pubkey(
			str(listing.get("_author_pubkey",
				listing.get("author_npub", ""))))
		if installed_author != "" and listing_author != "" \
				and installed_author != listing_author \
				and not bool(opts.get("allow_author_change", false)):
			return _reject("mod_author_change_refused")
		if _version_cmp(str(listing.get("mod_version", "0")),
				str(installed.get("mod_version", "0"))) < 0 \
				and not bool(opts.get("allow_downgrade", false)):
			return _reject("mod_downgrade_refused")
	return {"ok": true, "status": "accepted", "reason": ""}


static func _version_cmp(a: String, b: String) -> int:
	var pa := a.split(".")
	var pb := b.split(".")
	for i in maxi(pa.size(), pb.size()):
		var va := int(pa[i]) if i < pa.size() else 0
		var vb := int(pb[i]) if i < pb.size() else 0
		if va != vb:
			return 1 if va > vb else -1
	return 0


# ---------------------------------------------------------------------------
# Publish guard + relay pub/sub transport
# ---------------------------------------------------------------------------

func guard_publish(event: Dictionary) -> Dictionary:
	## Signed, verified, kind-30078, not mail, no public balances,
	## author pinned to self when configured. Unsigned federation
	## exports (sig == "") are local-only and refused here.
	var shape := _shape_error(event, KIND_APP_DATA)
	if shape != "":
		return _reject(shape, str(event.get("id", "")))
	var ev := sanitized_event(event)
	var d_vals := tag_values(ev["tags"], "d")
	if d_vals.size() != 1:
		return _reject("d_tag_count", str(ev["id"]))
	if str(d_vals[0]) == MAIL_D_TAG:
		return _reject("plaintext_mail_publish_refused", str(ev["id"]))
	if self_pubkey != "" and str(ev["pubkey"]) != self_pubkey:
		return _reject("publish_author_not_self", str(ev["id"]))
	var parsed: Variant = JSON.parse_string(str(ev["content"]))
	if parsed is Dictionary:
		var data: Dictionary = parsed.get("data", {}) \
			if parsed.get("data", {}) is Dictionary else {}
		if data.has("body") and (data.has("enclosed_coins")
				or data.has("enclosed_items")):
			return _reject("plaintext_mail_publish_refused",
				str(ev["id"]))
		for key in ["wallet_balance", "player_balance", "balances"]:
			if parsed.has(key) or data.has(key):
				return _reject("public_balance_refused",
					str(ev["id"]))
	if not NostrMod.verify_event(ev):
		return _reject("bad_signature", str(ev["id"]))
	return {"ok": true, "status": "accepted", "reason": "",
		"event": ev, "event_id": str(ev["id"])}


func build_subscription_filters() -> Array:
	## REQ filters: federation d tags (+ registry + price book)
	## from allowlisted authors where pinned; mod listings by t.
	## Mail is never subscribed. Actor-self domains have no pinned
	## authors, so the filter is d-scoped and the gate binds actor.
	var d_tags: Array = FED_D_TAGS.duplicate()
	if not d_tags.has(PRICE_BOOK_D_TAG):
		d_tags.append(PRICE_BOOK_D_TAG)
	for name in _registry:
		var d := str(_registry[name]["policy"].get("expected_d", ""))
		if d != "" and d != MAIL_D_TAG and not d_tags.has(d):
			d_tags.append(d)
	for d in subscribe_d_tags:
		if str(d) != MAIL_D_TAG and not d_tags.has(str(d)):
			d_tags.append(str(d))
	var authors: Array = []
	for k in node_allowlist:
		for key in node_allowlist[k]:
			if not authors.has(key):
				authors.append(key)
	for k in domain_allowlist:
		for key in domain_allowlist[k]:
			if not authors.has(key):
				authors.append(key)
	for key in price_book_authors:
		if not authors.has(key):
			authors.append(key)
	var fed_filter := {"kinds": [KIND_APP_DATA], "#d": d_tags,
		"limit": 200}
	if max_age_sec > 0:
		fed_filter["since"] = int(_now()) - max_age_sec
	if not authors.is_empty():
		fed_filter["authors"] = authors
	var filters: Array = [fed_filter]
	if subscribe_mods:
		filters.append({"kinds": [KIND_APP_DATA],
			"#t": ["argutara-mod"], "limit": 50})
	return filters


func _set_status(status: String) -> void:
	last_status = status
	status_changed.emit(status)
	if on_status.is_valid():
		on_status.call(status)


func start() -> Dictionary:
	var err := validate_relay_url(relay_url, allow_custom_relay)
	if err != "":
		_set_status("refused: " + err)
		return {"ok": false, "error": err}
	_want_connected = true
	_reconnect_at = 0.0
	if not _allowlist_configured():
		_set_status("connecting (allowlist unconfigured: "
			+ "imports fail closed)")
	return {"ok": true, "error": ""}


func stop() -> void:
	_want_connected = false
	if _ws != null:
		if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			_ws.send_text(JSON.stringify(["CLOSE", "argutara-fed"]))
		_ws.close()
		_ws = null
	_sent_req = false
	_set_status("stopped")


func publish(event: Dictionary) -> Dictionary:
	## Queue a host-signed event. Sends on poll() when connected
	## and within the publish rate; relay OK/NOTICE surfaces via
	## publish_result. The relay write whitelist may still refuse
	## (OK false) — that is reported, never retried in a loop.
	var guard := guard_publish(event)
	if not bool(guard["ok"]):
		return guard
	for queued in _out_queue:
		if str(queued["id"]) == str(guard["event_id"]):
			return {"ok": true, "status": "queued_duplicate",
				"event_id": str(guard["event_id"])}
	if _out_queue.size() >= MAX_OUT_QUEUE:
		return _reject("publish_queue_full",
			str(guard["event_id"]))
	_out_queue.append(guard["event"])
	return {"ok": true, "status": "queued",
		"event_id": str(guard["event_id"])}


func poll() -> void:
	## Host calls every frame (or on a timer). Bounded work per
	## call: at most MAX_PACKETS_PER_POLL inbound packets.
	if not _want_connected:
		return
	var now := _now()
	if _ws == null:
		if now < _reconnect_at:
			return
		_ws = WebSocketPeer.new()
		_ws.inbound_buffer_size = MAX_PACKET_BYTES
		_ws.outbound_buffer_size = MAX_PACKET_BYTES
		_ws.max_queued_packets = 64
		if _ws.connect_to_url(relay_url) != OK:
			_ws = null
			_schedule_reconnect(now)
			_set_status("connect failed; backing off")
		return
	_ws.poll()
	match _ws.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			_backoff_sec = 2.0
			if not _sent_req:
				_sent_req = true
				eose_received = false
				var req: Array = ["REQ", "argutara-fed"]
				req.append_array(build_subscription_filters())
				_ws.send_text(JSON.stringify(req))
				_set_status("subscribed on " + RELAY_HOST)
			_flush_out_queue()
			var handled := 0
			while _ws.get_available_packet_count() > 0 \
					and handled < MAX_PACKETS_PER_POLL:
				handled += 1
				_handle_packet(_ws.get_packet())
		WebSocketPeer.STATE_CLOSED:
			_ws = null
			_sent_req = false
			_schedule_reconnect(now)
			_set_status("disconnected; backing off")


func _schedule_reconnect(now: float) -> void:
	_reconnect_at = now + _backoff_sec
	_backoff_sec = minf(_backoff_sec * 2.0, 60.0)


func _flush_out_queue() -> void:
	while not _out_queue.is_empty():
		if not _take_token("publish:global", publish_per_minute):
			return
		var ev: Dictionary = _out_queue.pop_front()
		_pending_ok[str(ev["id"])] = int(_now())
		_ws.send_text(JSON.stringify(["EVENT", ev]))


func _handle_packet(packet: PackedByteArray) -> void:
	if packet.size() > MAX_PACKET_BYTES:
		_reject("packet_too_large")
		return
	var msg: Variant = JSON.parse_string(
		packet.get_string_from_utf8())
	if not (msg is Array) or (msg as Array).is_empty():
		_reject("packet_not_relay_frame")
		return
	match str(msg[0]):
		"EVENT":
			if msg.size() < 3 or str(msg[1]) != "argutara-fed" \
					or not (msg[2] is Dictionary):
				_reject("packet_bad_event_frame")
				return
			var event: Dictionary = msg[2]
			var tags: Variant = event.get("tags", [])
			var d_vals := tag_values(tags, "d") \
				if tags is Array else []
			if d_vals.size() == 1 \
					and str(d_vals[0]).begins_with(MOD_D_PREFIX):
				verify_relay_mod_event(event)
				return
			if not _registry.is_empty():
				route_event(event)
				return
			var verdict := authorize(event)
			if bool(verdict["ok"]):
				event_accepted.emit(verdict["event"], verdict)
				if on_event.is_valid():
					on_event.call(verdict["event"], verdict)
		"EOSE":
			eose_received = true
			_set_status("live on " + RELAY_HOST)
		"OK":
			if msg.size() >= 3:
				var eid := str(msg[1])
				_pending_ok.erase(eid)
				publish_result.emit(eid, bool(msg[2]),
					str(msg[3]) if msg.size() >= 4 else "")
		"NOTICE":
			_set_status("relay notice: "
				+ str(msg[1]).left(120) if msg.size() >= 2
				else "relay notice")
		"CLOSED":
			_set_status("subscription closed by relay")
			if _ws != null:
				_ws.close()


# ---------------------------------------------------------------------------
# Persistence (dedup cursor, high-water, debits, stats; no keys)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {"version": 1, "seen_order": _seen_order.duplicate(),
		"highwater": _highwater.duplicate(true),
		"debits": _debits.duplicate(true),
		"stats": stats.duplicate(true)}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != 1:
		return {"ok": false, "reason": "unsupported_version"}
	_seen_order.clear()
	_seen_set.clear()
	if data.get("seen_order", []) is Array:
		for eid in data["seen_order"]:
			_record_seen(str(eid))
	if data.get("highwater", {}) is Dictionary:
		_highwater = (data["highwater"] as Dictionary).duplicate(true)
	if data.get("debits", {}) is Dictionary:
		_debits = (data["debits"] as Dictionary).duplicate(true)
	if data.get("stats", {}) is Dictionary:
		stats = (data["stats"] as Dictionary).duplicate(true)
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------------------
# Selftest (hermetic: no network, no disk; test keys only)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool,
		message: String) -> void:
	if not condition:
		failures.append("wiring_c_federation: " + message)


static func selftest() -> Array:
	var failures: Array = []
	var script = load("res://scripts/wiring_c_federation.gd")
	var now := int(Time.get_unix_time_from_system())
	# Deterministic throwaway test keys (never real identities).
	var node_priv := "wiring-c-test-node".sha256_text()
	var actor_priv := "wiring-c-test-actor".sha256_text()
	var rogue_priv := "wiring-c-test-rogue".sha256_text()
	var node_pub := NostrMod.pubkey_from_privkey(node_priv)
	var actor_pub := NostrMod.pubkey_from_privkey(actor_priv)
	var actor_npub := NostrMod.npub_from_pubkey_hex(actor_pub)

	# Relay URL guard: canonical wss only, no IPs.
	_expect(failures, validate_relay_url(RELAY_URL) == "",
		"canonical relay url")
	_expect(failures, validate_relay_url(
		"ws://relay.argutus.party") != "", "ws refused")
	_expect(failures, validate_relay_url(
		"wss://203.0.113.1") != "", "ip literal refused")
	_expect(failures, validate_relay_url(
		"wss://example.com") != "", "custom relay refused default")
	_expect(failures, is_safe_slug("argutara-mod_1")
		and not is_safe_slug("../identity")
		and not is_safe_slug("-lead"), "slug guard")

	var fed = script.new()
	fed.now_override = float(now)
	var cfg: Dictionary = fed.configure({
		"node_allowlist": {"hybrid": [NostrMod.npub_from_pubkey_hex(node_pub)]},
		"price_book_authors": [node_pub],
		"self_pubkey": node_pub})
	_expect(failures, bool(cfg["ok"]), "configure allowlist npub/hex")

	var calls: Array = []
	var importer := func(ev: Dictionary) -> Dictionary:
		calls.append(ev)
		return {"ok": true, "status": "applied"}
	var claims_policy := {"expected_d": "argutara-claim_protection",
		"author_policy": POLICY_NODE}
	var inner := {"seq": 5, "instance": "hybrid", "ts": now * 1000,
		"type": "CLAIMS_SYNC", "prev": "",
		"data": {"domain": "claim_protection", "payload": {}}}
	var tags := [["d", "argutara-claim_protection"],
		["t", FED_T_TAG], ["node", "hybrid"]]

	# HIGH #3: unsigned envelope never reaches the importer.
	var unsigned := {"id": "a".repeat(64), "pubkey": node_pub,
		"created_at": now, "kind": 30078, "tags": tags,
		"content": JSON.stringify(inner), "sig": ""}
	var res: Dictionary = fed.import_verified(unsigned, importer,
		claims_policy)
	_expect(failures, not bool(res["ok"]) and calls.is_empty(),
		"unsigned importer rejected")
	# Signed but non-allowlisted key: rejected pre-verify.
	var rogue_ev := NostrMod.sign_event(rogue_priv, 30078, tags,
		JSON.stringify(inner), now)
	res = fed.import_verified(rogue_ev, importer, claims_policy)
	_expect(failures, str(res["reason"]) == "author_not_allowlisted"
		and calls.is_empty(), "rogue author rejected")
	# Allowlisted node key: applied, sidecars stripped.
	var good_ev := NostrMod.sign_event(node_priv, 30078, tags,
		JSON.stringify(inner), now)
	var with_sidecar := good_ev.duplicate(true)
	with_sidecar["payload"] = {"seq": 999999}
	res = fed.import_verified(with_sidecar, importer, claims_policy)
	_expect(failures, bool(res["ok"]) and calls.size() == 1
		and not (calls[0] as Dictionary).has("payload"),
		"allowlisted applied, sidecar stripped")
	# Duplicate + replay + seq jump.
	res = fed.import_verified(good_ev, importer, claims_policy)
	_expect(failures, str(res["reason"]) == "duplicate"
		and calls.size() == 1, "duplicate dropped")
	var jump_inner := inner.duplicate(true)
	jump_inner["seq"] = 5 + DEFAULT_MAX_SEQ_JUMP + 1
	var jump_ev := NostrMod.sign_event(node_priv, 30078, tags,
		JSON.stringify(jump_inner), now)
	res = fed.import_verified(jump_ev, importer, claims_policy)
	_expect(failures, str(res["reason"]) == "seq_jump",
		"huge seq rejected")
	var old_inner := inner.duplicate(true)
	old_inner["seq"] = 6
	var old_ev := NostrMod.sign_event(node_priv, 30078, tags,
		JSON.stringify(old_inner), now - 3600)
	res = fed.import_verified(old_ev, importer, claims_policy)
	_expect(failures, str(res["reason"]) == "replay_stale",
		"replay older than high-water rejected")
	# Empty allowlist fails closed.
	var unconfigured = script.new()
	unconfigured.now_override = float(now)
	res = unconfigured.import_verified(good_ev, importer,
		claims_policy)
	_expect(failures, str(res["reason"]) == "allowlist_unconfigured",
		"empty allowlist fails closed")

	# Actor-self policy: actor tag must be the author.
	var char_tags := [["d", "argutara-characters"], ["t", FED_T_TAG],
		["node", "argutara"], ["actor-npub", actor_npub],
		["idempotency-key", "test:1"]]
	var char_inner := {"seq": 1, "instance": "argutara",
		"ts": now, "type": "character_upsert", "prev": "",
		"data": {"actor_npub": actor_npub, "level": 2}}
	var char_ev := NostrMod.sign_event(actor_priv, 30078, char_tags,
		JSON.stringify(char_inner), now)
	res = fed.import_verified(char_ev, importer,
		{"expected_d": "argutara-characters",
			"author_policy": POLICY_ACTOR})
	_expect(failures, bool(res["ok"]), "actor-self applied")
	var spoof_ev := NostrMod.sign_event(rogue_priv, 30078, char_tags,
		JSON.stringify(char_inner), now)
	res = fed.import_verified(spoof_ev, importer,
		{"expected_d": "argutara-characters",
			"author_policy": POLICY_ACTOR})
	_expect(failures, str(res["reason"]) == "actor_not_author",
		"actor spoof rejected")

	# Verify rate limit (HIGH #10): forged sigs from an
	# allowlisted author exhaust the bucket, then rate-limit.
	var limited = script.new()
	limited.now_override = float(now)
	limited.configure({"node_allowlist": {"hybrid": [node_pub]}})
	limited.verify_per_minute = 2.0
	limited.verify_per_author_per_minute = 2.0
	var forged := good_ev.duplicate(true)
	forged["sig"] = "b".repeat(128)
	var reasons: Array = []
	for i in 3:
		reasons.append(str(limited.authorize(forged,
			claims_policy)["reason"]))
	_expect(failures, reasons[2] == "verify_rate_limited",
		"verify rate limited")

	# HIGH #6: letters escrow needs a verified debit, exactly once.
	var letters = LettersMailMod.new()
	var mail_data := {"letter_id": "ltr_test_1",
		"sender_npub": actor_npub, "recipient_id": "npub1recipient",
		"recipient_type": "player", "status": "delivered",
		"subject": "hi", "body": "secret body",
		"enclosed_coins": 50,
		"enclosed_items": [{"item_id": "gem", "name": "Gem",
			"qty": 2, "metadata": {}}],
		"escrow_state": "held", "treasury_recipient": "",
		"postage_fee": 0}
	var mail_inner := {"seq": 1, "instance": "argutara", "ts": now,
		"type": "mail.upsert", "prev": "", "data": mail_data}
	var mail_tags := [["d", MAIL_D_TAG], ["t", FED_T_TAG],
		["node", "argutara"], ["idempotency-key", "mail:test:1"],
		["actor-npub", actor_npub]]
	var mail_ev := NostrMod.sign_event(actor_priv, 30078, mail_tags,
		JSON.stringify(mail_inner), now)
	res = fed.import_letters_event(mail_ev, letters, {})
	_expect(failures,
		str(res["reason"]) == "plaintext_mail_transport_refused",
		"mail public transport refused")
	res = fed.import_letters_event(mail_ev, letters,
		{"transport": "private"})
	_expect(failures,
		str(res["reason"]) == "escrow_without_verified_debit",
		"escrow mint refused without debit")
	_expect(failures, letters._escrow.is_empty(),
		"no escrow created by forged-value mail")
	_expect(failures, bool(fed.record_verified_debit(
		"ltr_test_1", actor_npub, 50,
		[{"item_id": "gem", "qty": 2}])["ok"]), "debit recorded")
	res = fed.import_letters_event(mail_ev, letters,
		{"transport": "private"})
	_expect(failures, bool(res["ok"])
		and letters._escrow.has("ltr_test_1"),
		"debit-backed escrow imported")
	_expect(failures, fed._debits.is_empty(),
		"debit consumed exactly once")
	res = fed.guard_publish(mail_ev)
	_expect(failures,
		str(res["reason"]) == "plaintext_mail_publish_refused",
		"mail publish refused")

	# HIGH #9: relay mod author binding, hashes, stale code.
	var manifest := "id = \"testmod\"\nentry = \"main.lua\"\n"
	var listing: Dictionary = RelayModsMod.build_listing(
		{"mod.toml": manifest.to_utf8_buffer(),
			"data/x.json": "{}".to_utf8_buffer()},
		{"id": "testmod", "name": "Test", "version": "1.0.0"},
		actor_npub)
	_expect(failures, not listing.has("error"), "listing built")
	var mod_ev := RelayModsMod.build_relay_event(listing, actor_priv)
	# build_relay_event stamps wall-clock; pin the test clock to it.
	fed.now_override = float(int(mod_ev["created_at"]))
	res = fed.verify_relay_mod_event(mod_ev,
		{"existing_files": ["mod.toml", "data/x.json", "main.lua"]})
	_expect(failures, str(res["reason"]) == "mod_stale_code_entry",
		"stale main.lua entry refused")
	var clean_listing: Dictionary = RelayModsMod.build_listing(
		{"mod.toml": "id = \"testmod\"\n".to_utf8_buffer(),
			"data/x.json": "{}".to_utf8_buffer()},
		{"id": "testmod", "name": "Test", "version": "1.0.0"},
		actor_npub)
	var clean_ev := RelayModsMod.build_relay_event(clean_listing,
		actor_priv)
	res = fed.verify_relay_mod_event(clean_ev,
		{"existing_files": ["mod.toml", "main.lua"]})
	_expect(failures,
		str(res["reason"]) == "mod_existing_files_present",
		"existing non-listing files refused")
	res = fed.verify_relay_mod_event(clean_ev,
		{"install_into_clean_dir": true,
			"installed": {"author_pubkey": node_pub,
				"mod_version": "2.0.0"}})
	_expect(failures,
		str(res["reason"]) == "mod_author_change_refused",
		"silent author change refused")
	res = fed.verify_relay_mod_event(clean_ev,
		{"install_into_clean_dir": true})
	_expect(failures, bool(res["ok"])
		and str(res["listing"]["author_npub"]) == actor_npub,
		"bound listing verified")
	# Author spoof: content claims actor, rogue signs.
	var spoof_listing := clean_listing.duplicate(true)
	var spoof_mod_ev := RelayModsMod.build_relay_event(
		spoof_listing, rogue_priv)
	res = fed.verify_relay_mod_event(spoof_mod_ev,
		{"install_into_clean_dir": true})
	_expect(failures, str(res["reason"]) == "mod_author_spoof",
		"mod author spoof refused")
	# Hash mismatch re-signed by the real author.
	var bad_listing := clean_listing.duplicate(true)
	bad_listing["files"][1]["content_b64"] = \
		Marshalls.raw_to_base64("tampered".to_utf8_buffer())
	bad_listing["files"][1]["size"] = 8
	bad_listing["total_bytes"] = int(bad_listing["total_bytes"]) + 6
	var bad_ev := RelayModsMod.build_relay_event(bad_listing,
		actor_priv)
	res = fed.verify_relay_mod_event(bad_ev,
		{"install_into_clean_dir": true})
	_expect(failures, str(res["reason"]) == "mod_hash_mismatch",
		"mod hash mismatch refused")
	fed.now_override = float(now)

	# MED #11: price book pinned author; profile author match.
	var book := {"kind": "price-book", "day": 1,
		"items": {"OAK_LOG": {"price": 3.0}}}
	var book_ev := NostrMod.sign_event(node_priv, 30078,
		[["d", PRICE_BOOK_D_TAG]], JSON.stringify(book), now)
	_expect(failures, bool(fed.authorize_price_book(book_ev)["ok"]),
		"pinned price book accepted")
	var rogue_book := NostrMod.sign_event(rogue_priv, 30078,
		[["d", PRICE_BOOK_D_TAG]], JSON.stringify(book), now)
	_expect(failures, not bool(
		fed.authorize_price_book(rogue_book)["ok"]),
		"rogue price book refused")
	var profile_ev := NostrMod.sign_event(actor_priv, 0, [],
		JSON.stringify({"name": "Evil\nName"}), now)
	res = fed.authorize_profile(profile_ev, actor_npub)
	_expect(failures, bool(res["ok"])
		and str(res["name"]) == "EvilName",
		"profile verified + sanitized")
	_expect(failures, not bool(fed.authorize_profile(
		profile_ev, node_pub)["ok"]), "profile author mismatch")

	# Publish guard + queue + subscription shape.
	_expect(failures, not bool(fed.guard_publish(unsigned)["ok"]),
		"unsigned publish refused")
	res = fed.publish(good_ev)
	_expect(failures, bool(res["ok"])
		and fed._out_queue.size() == 1, "signed publish queued")
	res = fed.publish(good_ev)
	_expect(failures, fed._out_queue.size() == 1,
		"publish queue dedup")
	var filters: Array = fed.build_subscription_filters()
	var fed_filter: Dictionary = filters[0]
	_expect(failures, (fed_filter["#d"] as Array).has(
		"argutara-claim_protection")
		and not (fed_filter["#d"] as Array).has(MAIL_D_TAG)
		and (fed_filter["authors"] as Array).has(node_pub),
		"subscription authors/d, no mail")

	# Registry: known importers route through the gate.
	var reg = script.new()
	reg.now_override = float(now)
	reg.configure({"node_allowlist": {"hybrid": [node_pub]}})
	var reg_calls: Array = []
	var reg_importer := func(_ev: Dictionary) -> Dictionary:
		reg_calls.append(1)
		return {"ok": true}
	reg.register_importer("claims", reg_importer, claims_policy)
	_expect(failures, bool(reg.route_event(good_ev)["ok"])
		and reg_calls.size() == 1, "route_event applied")
	_expect(failures, str(reg.route_event(mail_ev)["reason"])
		== "mail_not_routed", "mail never routes")
	_expect(failures, KNOWN_IMPORTERS.size() == 45,
		"known importer table covers 45 non-mail importers")

	# Persistence round-trip (dedup cursor survives).
	var saved: Dictionary = fed.to_dict()
	var restored = script.new()
	restored.now_override = float(now)
	restored.configure({"node_allowlist": {"hybrid": [node_pub]}})
	_expect(failures, bool(restored.from_dict(
		JSON.parse_string(JSON.stringify(saved)))["ok"]),
		"from_dict round-trip")
	res = restored.import_verified(good_ev, importer, claims_policy)
	_expect(failures, str(res["reason"]) == "duplicate",
		"dedup survives persistence")
	return failures
