class_name BiomeAmbience
extends RefCounted
## Per-biome sound-design ambience tables & pure-math mix resolver (Remaining Lane 7):
## standalone, main.gd-free module on branch contrib/gemini/biome-ambience.
##
## Covers all 8 Argutara biomes matching content_packs.gd:
## realm_plains, taiga, marsh, highland, coast, ashland, emberdeep, hollow
## across time-of-day bands (dawn, day, dusk, night), weather modifiers
## (clear, rain, fog, storm, ashfall), underground filtering, and Blight/Hollowing
## corruption tension scaling (0..100). Zero audio server / binary file deps.
##
## Conventions:
## - Original dark-fantasy cue IDs only (zero copied names, zero combat-music cues).
## - Federation sync-serializable (kind 30078, d=argutara-ambience, LWW, MAX_APPLIED_IDS := 8192).
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "ambience"
const MINUTES_PER_DAY := 1440

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"

const BIOMES := [
	"realm_plains",
	"taiga",
	"marsh",
	"highland",
	"coast",
	"ashland",
	"emberdeep",
	"hollow",
]
const TIME_BANDS := ["dawn", "day", "dusk", "night"]
const WEATHERS := ["clear", "rain", "fog", "storm", "ashfall"]

## Structured bed-loop specs & scatter pools per biome (no binary assets required).
const BIOME_TABLE := {
	"realm_plains": {
		"beds": {
			"dawn": {"cue_id": "amb:plains_dawn_wind", "bus": "Ambience", "base_db": -16.0, "fade_in_sec": 3.0, "fade_out_sec": 3.0, "loop": true, "lowpass_hz": 12000, "reverb_room": 0.15},
			"day": {"cue_id": "amb:plains_day_grass", "bus": "Ambience", "base_db": -15.0, "fade_in_sec": 2.5, "fade_out_sec": 2.5, "loop": true, "lowpass_hz": 14000, "reverb_room": 0.12},
			"dusk": {"cue_id": "amb:plains_dusk_crickets", "bus": "Ambience", "base_db": -16.0, "fade_in_sec": 3.0, "fade_out_sec": 3.0, "loop": true, "lowpass_hz": 10000, "reverb_room": 0.18},
			"night": {"cue_id": "amb:plains_night_hush", "bus": "Ambience", "base_db": -18.0, "fade_in_sec": 4.0, "fade_out_sec": 4.0, "loop": true, "lowpass_hz": 7500, "reverb_room": 0.25},
		},
		"scatter": [
			{"cue_id": "sct:lark_call", "interval_min_sec": 8.0, "interval_max_sec": 22.0, "pitch_jitter": 0.08, "volume_jitter_db": 3.0, "max_concurrent": 2},
			{"cue_id": "sct:oat_rustle", "interval_min_sec": 5.0, "interval_max_sec": 14.0, "pitch_jitter": 0.05, "volume_jitter_db": 2.5, "max_concurrent": 2},
		],
	},
	"taiga": {
		"beds": {
			"dawn": {"cue_id": "amb:taiga_dawn_breeze", "bus": "Ambience", "base_db": -15.0, "fade_in_sec": 3.5, "fade_out_sec": 3.5, "loop": true, "lowpass_hz": 10500, "reverb_room": 0.28},
			"day": {"cue_id": "amb:taiga_day_pines", "bus": "Ambience", "base_db": -14.0, "fade_in_sec": 3.0, "fade_out_sec": 3.0, "loop": true, "lowpass_hz": 11500, "reverb_room": 0.30},
			"dusk": {"cue_id": "amb:taiga_dusk_frost", "bus": "Ambience", "base_db": -16.0, "fade_in_sec": 3.5, "fade_out_sec": 3.5, "loop": true, "lowpass_hz": 9000, "reverb_room": 0.34},
			"night": {"cue_id": "amb:taiga_night_howl", "bus": "Ambience", "base_db": -17.0, "fade_in_sec": 4.0, "fade_out_sec": 4.0, "loop": true, "lowpass_hz": 6800, "reverb_room": 0.42},
		},
		"scatter": [
			{"cue_id": "sct:pine_creak", "interval_min_sec": 7.0, "interval_max_sec": 19.0, "pitch_jitter": 0.10, "volume_jitter_db": 3.0, "max_concurrent": 2},
			{"cue_id": "sct:distant_owl", "interval_min_sec": 14.0, "interval_max_sec": 35.0, "pitch_jitter": 0.06, "volume_jitter_db": 4.0, "max_concurrent": 1},
		],
	},
	"marsh": {
		"beds": {
			"dawn": {"cue_id": "amb:marsh_dawn_mist", "bus": "Ambience", "base_db": -15.0, "fade_in_sec": 3.5, "fade_out_sec": 3.5, "loop": true, "lowpass_hz": 9500, "reverb_room": 0.35},
			"day": {"cue_id": "amb:marsh_day_reeds", "bus": "Ambience", "base_db": -14.5, "fade_in_sec": 3.0, "fade_out_sec": 3.0, "loop": true, "lowpass_hz": 10000, "reverb_room": 0.32},
			"dusk": {"cue_id": "amb:marsh_dusk_frogs", "bus": "Ambience", "base_db": -13.5, "fade_in_sec": 3.0, "fade_out_sec": 3.0, "loop": true, "lowpass_hz": 8500, "reverb_room": 0.38},
			"night": {"cue_id": "amb:marsh_night_mire", "bus": "Ambience", "base_db": -16.0, "fade_in_sec": 4.0, "fade_out_sec": 4.0, "loop": true, "lowpass_hz": 6200, "reverb_room": 0.45},
		},
		"scatter": [
			{"cue_id": "sct:bog_bubble", "interval_min_sec": 4.0, "interval_max_sec": 12.0, "pitch_jitter": 0.14, "volume_jitter_db": 3.5, "max_concurrent": 3},
			{"cue_id": "sct:reed_snap", "interval_min_sec": 9.0, "interval_max_sec": 24.0, "pitch_jitter": 0.08, "volume_jitter_db": 2.0, "max_concurrent": 1},
		],
	},
	"highland": {
		"beds": {
			"dawn": {"cue_id": "amb:highland_dawn_ridge", "bus": "Ambience", "base_db": -14.0, "fade_in_sec": 3.0, "fade_out_sec": 3.0, "loop": true, "lowpass_hz": 13000, "reverb_room": 0.40},
			"day": {"cue_id": "amb:highland_day_gale", "bus": "Ambience", "base_db": -13.0, "fade_in_sec": 2.5, "fade_out_sec": 2.5, "loop": true, "lowpass_hz": 13500, "reverb_room": 0.42},
			"dusk": {"cue_id": "amb:highland_dusk_stone", "bus": "Ambience", "base_db": -15.0, "fade_in_sec": 3.0, "fade_out_sec": 3.0, "loop": true, "lowpass_hz": 10000, "reverb_room": 0.46},
			"night": {"cue_id": "amb:highland_night_wind", "bus": "Ambience", "base_db": -15.5, "fade_in_sec": 4.0, "fade_out_sec": 4.0, "loop": true, "lowpass_hz": 8000, "reverb_room": 0.50},
		},
		"scatter": [
			{"cue_id": "sct:pebble_tumble", "interval_min_sec": 10.0, "interval_max_sec": 26.0, "pitch_jitter": 0.12, "volume_jitter_db": 3.5, "max_concurrent": 2},
			{"cue_id": "sct:crag_gust", "interval_min_sec": 6.0, "interval_max_sec": 15.0, "pitch_jitter": 0.08, "volume_jitter_db": 3.0, "max_concurrent": 2},
		],
	},
	"coast": {
		"beds": {
			"dawn": {"cue_id": "amb:coast_dawn_surf", "bus": "Ambience", "base_db": -13.5, "fade_in_sec": 3.0, "fade_out_sec": 3.0, "loop": true, "lowpass_hz": 12500, "reverb_room": 0.22},
			"day": {"cue_id": "amb:coast_day_waves", "bus": "Ambience", "base_db": -12.5, "fade_in_sec": 2.5, "fade_out_sec": 2.5, "loop": true, "lowpass_hz": 13500, "reverb_room": 0.20},
			"dusk": {"cue_id": "amb:coast_dusk_tide", "bus": "Ambience", "base_db": -14.0, "fade_in_sec": 3.0, "fade_out_sec": 3.0, "loop": true, "lowpass_hz": 11000, "reverb_room": 0.25},
			"night": {"cue_id": "amb:coast_night_swell", "bus": "Ambience", "base_db": -15.0, "fade_in_sec": 4.0, "fade_out_sec": 4.0, "loop": true, "lowpass_hz": 8500, "reverb_room": 0.30},
		},
		"scatter": [
			{"cue_id": "sct:sea_spray", "interval_min_sec": 5.0, "interval_max_sec": 14.0, "pitch_jitter": 0.07, "volume_jitter_db": 2.5, "max_concurrent": 2},
			{"cue_id": "sct:gull_cry", "interval_min_sec": 12.0, "interval_max_sec": 30.0, "pitch_jitter": 0.09, "volume_jitter_db": 3.5, "max_concurrent": 2},
		],
	},
	"ashland": {
		"beds": {
			"dawn": {"cue_id": "amb:ash_dawn_sift", "bus": "Ambience", "base_db": -15.5, "fade_in_sec": 3.5, "fade_out_sec": 3.5, "loop": true, "lowpass_hz": 9000, "reverb_room": 0.36},
			"day": {"cue_id": "amb:ash_day_cinder", "bus": "Ambience", "base_db": -14.5, "fade_in_sec": 3.0, "fade_out_sec": 3.0, "loop": true, "lowpass_hz": 9500, "reverb_room": 0.38},
			"dusk": {"cue_id": "amb:ash_dusk_drywind", "bus": "Ambience", "base_db": -15.0, "fade_in_sec": 3.5, "fade_out_sec": 3.5, "loop": true, "lowpass_hz": 8000, "reverb_room": 0.42},
			"night": {"cue_id": "amb:ash_night_ember", "bus": "Ambience", "base_db": -16.5, "fade_in_sec": 4.0, "fade_out_sec": 4.0, "loop": true, "lowpass_hz": 6500, "reverb_room": 0.48},
		},
		"scatter": [
			{"cue_id": "sct:ash_flurry", "interval_min_sec": 6.0, "interval_max_sec": 16.0, "pitch_jitter": 0.10, "volume_jitter_db": 3.0, "max_concurrent": 2},
			{"cue_id": "sct:char_crackle", "interval_min_sec": 8.0, "interval_max_sec": 20.0, "pitch_jitter": 0.12, "volume_jitter_db": 2.5, "max_concurrent": 2},
		],
	},
	"emberdeep": {
		"beds": {
			"dawn": {"cue_id": "amb:emberdeep_hum", "bus": "Ambience", "base_db": -14.0, "fade_in_sec": 3.5, "fade_out_sec": 3.5, "loop": true, "lowpass_hz": 5500, "reverb_room": 0.70},
			"day": {"cue_id": "amb:emberdeep_hum", "bus": "Ambience", "base_db": -14.0, "fade_in_sec": 3.5, "fade_out_sec": 3.5, "loop": true, "lowpass_hz": 5500, "reverb_room": 0.70},
			"dusk": {"cue_id": "amb:emberdeep_rumble", "bus": "Ambience", "base_db": -13.5, "fade_in_sec": 3.5, "fade_out_sec": 3.5, "loop": true, "lowpass_hz": 5000, "reverb_room": 0.74},
			"night": {"cue_id": "amb:emberdeep_rumble", "bus": "Ambience", "base_db": -13.0, "fade_in_sec": 4.0, "fade_out_sec": 4.0, "loop": true, "lowpass_hz": 4800, "reverb_room": 0.78},
		},
		"scatter": [
			{"cue_id": "sct:basalt_shift", "interval_min_sec": 9.0, "interval_max_sec": 25.0, "pitch_jitter": 0.15, "volume_jitter_db": 4.0, "max_concurrent": 2},
			{"cue_id": "sct:magma_pop", "interval_min_sec": 4.0, "interval_max_sec": 11.0, "pitch_jitter": 0.12, "volume_jitter_db": 3.0, "max_concurrent": 3},
		],
	},
	"hollow": {
		"beds": {
			"dawn": {"cue_id": "amb:hollow_void_drone", "bus": "Ambience", "base_db": -16.0, "fade_in_sec": 4.5, "fade_out_sec": 4.5, "loop": true, "lowpass_hz": 4200, "reverb_room": 0.85},
			"day": {"cue_id": "amb:hollow_void_drone", "bus": "Ambience", "base_db": -16.0, "fade_in_sec": 4.5, "fade_out_sec": 4.5, "loop": true, "lowpass_hz": 4200, "reverb_room": 0.85},
			"dusk": {"cue_id": "amb:hollow_pale_echo", "bus": "Ambience", "base_db": -15.5, "fade_in_sec": 4.5, "fade_out_sec": 4.5, "loop": true, "lowpass_hz": 3800, "reverb_room": 0.88},
			"night": {"cue_id": "amb:hollow_pale_echo", "bus": "Ambience", "base_db": -15.0, "fade_in_sec": 5.0, "fade_out_sec": 5.0, "loop": true, "lowpass_hz": 3500, "reverb_room": 0.92},
		},
		"scatter": [
			{"cue_id": "sct:void_chime", "interval_min_sec": 12.0, "interval_max_sec": 32.0, "pitch_jitter": 0.08, "volume_jitter_db": 3.5, "max_concurrent": 1},
			{"cue_id": "sct:hollow_breath", "interval_min_sec": 10.0, "interval_max_sec": 24.0, "pitch_jitter": 0.10, "volume_jitter_db": 4.0, "max_concurrent": 2},
		],
	},
}

const WEATHER_MODIFIERS := {
	"clear": {"db_delta": 0.0, "lowpass_mult": 1.0, "reverb_delta": 0.0, "layer_cue": ""},
	"rain": {"db_delta": 1.5, "lowpass_mult": 0.78, "reverb_delta": 0.10, "layer_cue": "amb:weather_rain"},
	"fog": {"db_delta": -1.5, "lowpass_mult": 0.65, "reverb_delta": 0.18, "layer_cue": "amb:weather_fog_hush"},
	"storm": {"db_delta": 3.0, "lowpass_mult": 0.70, "reverb_delta": 0.22, "layer_cue": "amb:weather_storm"},
	"ashfall": {"db_delta": 0.5, "lowpass_mult": 0.72, "reverb_delta": 0.15, "layer_cue": "amb:weather_ashfall"},
}

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Optional custom biome ambience overrides (federation-serializable).
var overrides: Dictionary = {}

## Bounded FIFO applied-ID cursor (SyncCursor.java parity, max 8192).
var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}


# ---------------------------------------------------------------------------
# Pure time-of-day, validation & mix resolution
# ---------------------------------------------------------------------------

static func time_band_for_minute(minute_of_day: int) -> String:
	var m = posmod(minute_of_day, MINUTES_PER_DAY)
	if m >= 300 and m < 480:
		return "dawn"
	if m >= 480 and m < 1080:
		return "day"
	if m >= 1080 and m < 1230:
		return "dusk"
	return "night"


static func _compare_version(a: Dictionary, b: Dictionary) -> int:
	var seq_a = int(a.get("seq", -1))
	var seq_b = int(b.get("seq", -1))
	if seq_a != seq_b:
		return 1 if seq_a > seq_b else -1
	var ts_a = int(a.get("ts", -1))
	var ts_b = int(b.get("ts", -1))
	if ts_a != ts_b:
		return 1 if ts_a > ts_b else -1
	var node_a = str(a.get("node_id", ""))
	var node_b = str(b.get("node_id", ""))
	if node_a != node_b:
		return 1 if node_a > node_b else -1
	var id_a = str(a.get("id", ""))
	var id_b = str(b.get("id", ""))
	if id_a != id_b:
		return 1 if id_a > id_b else -1
	return 0


func has_applied(event_id: String) -> bool:
	return _applied_set.has(event_id)


func applied_count() -> int:
	return _applied_order.size()


func _record_applied(event_id: String) -> void:
	if event_id.is_empty() or _applied_set.has(event_id):
		return
	_applied_set[event_id] = true
	_applied_order.append(event_id)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest = str(_applied_order.pop_front())
		_applied_set.erase(oldest)


static func validate_table(table: Dictionary) -> Dictionary:
	var errors: Array = []
	for biome_id in table.keys():
		var bv: Variant = table[biome_id]
		if not (bv is Dictionary):
			errors.append("non_dict_biome:" + str(biome_id))
			continue
		var bd: Dictionary = bv
		var beds_v: Variant = bd.get("beds", {})
		if not (beds_v is Dictionary):
			errors.append("missing_beds:" + str(biome_id))
			continue
		var beds: Dictionary = beds_v
		for band in TIME_BANDS:
			if not beds.has(band):
				errors.append("missing_band:%s:%s" % [biome_id, band])
				continue
			var spec: Dictionary = beds[band]
			if str(spec.get("cue_id", "")).is_empty():
				errors.append("empty_cue:%s:%s" % [biome_id, band])
			if int(spec.get("lowpass_hz", 0)) < 200:
				errors.append("bad_lowpass:%s:%s" % [biome_id, band])
		var sc_v: Variant = bd.get("scatter", [])
		if sc_v is Array:
			for sc in sc_v:
				if sc is Dictionary:
					var sd: Dictionary = sc
					if float(sd.get("interval_max_sec", 0.0)) < float(sd.get("interval_min_sec", 0.0)):
						errors.append("bad_scatter_interval:%s" % biome_id)
	return {"ok": errors.is_empty(), "errors": errors}


func _effective_biome(biome_id: String) -> Dictionary:
	var key = biome_id.strip_edges().to_lower()
	if overrides.has(key):
		return overrides[key]
	if BIOME_TABLE.has(key):
		return BIOME_TABLE[key]
	return BIOME_TABLE["realm_plains"]


## Pure-math mixer state resolver (zero AudioServer dependency).
func resolve_mix(
		biome_id: String,
		minute_of_day: int,
		weather: String = "clear",
		corruption_level: float = 0.0,
		is_underground: bool = false) -> Dictionary:
	var bkey = biome_id.strip_edges().to_lower()
	if not BIOME_TABLE.has(bkey) and not overrides.has(bkey):
		bkey = "realm_plains"
	var band = time_band_for_minute(minute_of_day)
	var wkey = weather.strip_edges().to_lower()
	if not WEATHER_MODIFIERS.has(wkey):
		wkey = "clear"

	var bspec = _effective_biome(bkey)
	var beds: Dictionary = bspec["beds"]
	var bed: Dictionary = beds.get(band, beds["day"])
	var wmod: Dictionary = WEATHER_MODIFIERS[wkey]
	var corr = clampf(corruption_level, 0.0, 100.0) / 100.0

	var gain_db = float(bed["base_db"]) + float(wmod["db_delta"])
	var lowpass = float(bed["lowpass_hz"]) * float(wmod["lowpass_mult"])
	var reverb = clampf(float(bed["reverb_room"]) + float(wmod["reverb_delta"]), 0.0, 1.0)

	if is_underground:
		gain_db -= 2.0
		lowpass *= 0.45
		reverb = clampf(reverb + 0.35, 0.0, 1.0)

	# Blight / Hollowing tension layer scales smoothly from -60 dB (silent) to -10 dB.
	var tension_db = -60.0 + corr * 50.0
	var scatter_out: Array = []
	for sc in bspec.get("scatter", []):
		scatter_out.append((sc as Dictionary).duplicate(true))

	return {
		"biome_id": bkey,
		"time_band": band,
		"weather": wkey,
		"is_underground": is_underground,
		"corruption_level": clampf(corruption_level, 0.0, 100.0),
		"bed_cue_id": str(bed["cue_id"]),
		"weather_cue_id": str(wmod["layer_cue"]),
		"tension_cue_id": "amb:blight_tension" if corr > 0.05 else "",
		"bus": str(bed["bus"]),
		"gain_db": snappedf(gain_db, 0.01),
		"tension_db": snappedf(tension_db, 0.01),
		"lowpass_hz": snappedf(clampf(lowpass, 400.0, 20000.0), 1.0),
		"reverb_room": snappedf(reverb, 0.01),
		"scatter": scatter_out,
	}


## Deterministic exponential-free linear crossfade step between mix states.
static func step_mix(current_mix: Dictionary, target_mix: Dictionary, delta_sec: float, crossfade_sec: float = 2.5) -> Dictionary:
	if current_mix.is_empty():
		return target_mix.duplicate(true)
	var span = maxf(0.05, crossfade_sec)
	var t = clampf(delta_sec / span, 0.0, 1.0)
	var out = target_mix.duplicate(true)
	out["gain_db"] = snappedf(lerpf(float(current_mix.get("gain_db", target_mix["gain_db"])), float(target_mix["gain_db"]), t), 0.01)
	out["tension_db"] = snappedf(lerpf(float(current_mix.get("tension_db", target_mix["tension_db"])), float(target_mix["tension_db"]), t), 0.01)
	out["lowpass_hz"] = snappedf(lerpf(float(current_mix.get("lowpass_hz", target_mix["lowpass_hz"])), float(target_mix["lowpass_hz"]), t), 1.0)
	out["reverb_room"] = snappedf(lerpf(float(current_mix.get("reverb_room", target_mix["reverb_room"])), float(target_mix["reverb_room"]), t), 0.01)
	return out


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_ambience_event(opts: Dictionary = {}) -> Dictionary:
	var seq = int(opts.get("seq", _event_seq))
	if seq >= _event_seq:
		_event_seq = seq + 1
	var ts_ms = int(opts.get("ts", 0))
	var inst = str(opts.get("node_id", node_id))
	var actor = str(opts.get("actor_npub", node_pubkey))
	var prev_id = str(opts.get("prev", str(_last_version.get("id", ""))))
	var idem = str(opts.get("idempotency_key", "%s:%s:%d:%d" % [inst, DOMAIN, seq, ts_ms]))
	var inner = {
		"seq": seq,
		"instance": inst,
		"ts": ts_ms,
		"type": "AMBIENCE_SYNC",
		"prev": prev_id,
		"data": {
			"domain": DOMAIN,
			"idempotency-key": idem,
			"actor-npub": actor,
			"payload": to_dict(),
		},
	}
	var content_json = JSON.stringify(inner)
	var eid = ("%s\n%d\n%s\n%d\n%s\n%s" % [DOMAIN, seq, inst, ts_ms, prev_id, content_json]).sha256_text()
	return {
		"id": eid,
		"pubkey": actor,
		"kind": KIND_APP_DATA,
		"created_at": int(ts_ms / 1000) if ts_ms > 0 else 0,
		"tags": [
			["d", "argutara-" + DOMAIN],
			["t", "argutus-fed"],
			["node", inst],
		],
		"content": content_json,
		"sig": str(opts.get("sig", "")),
	}


func import_ambience_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != KIND_APP_DATA:
		return {"ok": false, "status": STATUS_INVALID, "reason": "wrong_kind"}
	var eid = str(event.get("id", "")).strip_edges()
	if eid.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_id"}
	if has_applied(eid):
		return {"ok": false, "status": STATUS_DUPLICATE, "event_id": eid}
	var parsed: Variant = JSON.parse_string(str(event.get("content", "")))
	if not (parsed is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_content_json"}
	var inner: Dictionary = parsed
	var data: Dictionary = inner.get("data", {})
	if str(data.get("domain", "")) != DOMAIN:
		return {"ok": false, "status": STATUS_INVALID, "reason": "wrong_domain"}
	var payload_v: Variant = data.get("payload", {})
	if not (payload_v is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_payload"}

	var candidate = {
		"seq": int(inner.get("seq", 0)),
		"ts": int(inner.get("ts", 0)),
		"node_id": str(inner.get("instance", "")),
		"id": eid,
	}
	if not _last_version.is_empty() and _compare_version(candidate, _last_version) <= 0:
		_record_applied(eid)
		return {"ok": false, "status": STATUS_STALE, "event_id": eid}
	var res = from_dict(payload_v)
	if not bool(res.get("ok", false)):
		return {"ok": false, "status": STATUS_INVALID, "reason": str(res.get("reason", "restore_failed"))}
	_last_version = candidate
	_record_applied(eid)
	return {"ok": true, "status": STATUS_APPLIED, "event_id": eid}


# ---------------------------------------------------------------------------
# Hermetic JSON-safe serialization (zero FileAccess / user:// I/O)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"overrides": overrides.duplicate(true),
		"applied_order": _applied_order.duplicate(),
		"event_seq": _event_seq,
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	var ov_v: Variant = data.get("overrides", {})
	if ov_v is Dictionary and not (ov_v as Dictionary).is_empty():
		var check = validate_table(ov_v)
		if not bool(check["ok"]):
			return {"ok": false, "reason": "invalid_overrides", "errors": check["errors"]}
		overrides = (ov_v as Dictionary).duplicate(true)
	else:
		overrides = {}
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	_applied_order.clear()
	_applied_set.clear()
	var ord_v: Variant = data.get("applied_order", [])
	if ord_v is Array:
		for eid in ord_v:
			_record_applied(str(eid))
	_event_seq = maxi(1, int(data.get("event_seq", 1)))
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------------------
# Selftest — uses load() + untyped vars (NO ClassName.new() trap in 4.8!)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures = []
	var _script = load("res://scripts/biome_ambience.gd")
	var ba = _script.new()
	ba.node_id = "argutara"

	_expect(failures, not ba.director_enabled, "director_enabled must default false")

	# 1. Built-in table validation covers all 8 biomes & 4 time bands
	var vres = validate_table(BIOME_TABLE)
	_expect(failures, bool(vres["ok"]), "BIOME_TABLE must pass validation")
	for b in BIOMES:
		_expect(failures, BIOME_TABLE.has(b), "missing biome %s" % b)

	# 2. Time-band resolver
	_expect(failures, time_band_for_minute(360) == "dawn", "06:00 should be dawn")
	_expect(failures, time_band_for_minute(720) == "day", "12:00 should be day")
	_expect(failures, time_band_for_minute(1140) == "dusk", "19:00 should be dusk")
	_expect(failures, time_band_for_minute(60) == "night", "01:00 should be night")

	# 3. Mix resolver across weather, underground & corruption tension
	var m_clear = ba.resolve_mix("realm_plains", 720, "clear", 0.0, false)
	var m_storm = ba.resolve_mix("realm_plains", 720, "storm", 80.0, true)
	_expect(failures, str(m_clear["bed_cue_id"]) == "amb:plains_day_grass", "plains day cue mismatch")
	_expect(failures, str(m_clear["tension_cue_id"]).is_empty(), "0% corruption should have no tension cue")
	_expect(failures, str(m_storm["weather_cue_id"]) == "amb:weather_storm", "storm weather cue mismatch")
	_expect(failures, str(m_storm["tension_cue_id"]) == "amb:blight_tension", "80% corruption tension cue missing")
	_expect(failures, float(m_storm["lowpass_hz"]) < float(m_clear["lowpass_hz"]), "underground storm must lower cutoff")
	_expect(failures, float(m_storm["reverb_room"]) > float(m_clear["reverb_room"]), "underground storm must raise reverb")

	# 4. Crossfade step_mix
	var mid = step_mix(m_clear, m_storm, 1.25, 2.5)
	_expect(failures, float(mid["lowpass_hz"]) < float(m_clear["lowpass_hz"]) and float(mid["lowpass_hz"]) > float(m_storm["lowpass_hz"]),
		"step_mix should interpolate lowpass_hz")

	# 5. Federation export/import & LWW
	var ev = ba.export_ambience_event({"seq": 2, "ts": 1000, "node_id": "argutara"})
	var ba2 = _script.new()
	ba2.node_id = "hybrid"
	_expect(failures, str(ba2.import_ambience_event(ev)["status"]) == STATUS_APPLIED, "import ambience event failed")
	_expect(failures, str(ba2.import_ambience_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate event must drop")
	var ev_old = ba.export_ambience_event({"seq": 1, "ts": 500, "node_id": "vanilla"})
	_expect(failures, str(ba2.import_ambience_event(ev_old)["status"]) == STATUS_STALE, "stale event must reject")

	# 6. JSON round-trip
	var parsed = JSON.parse_string(JSON.stringify(ba2.to_dict()))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")

	return failures
