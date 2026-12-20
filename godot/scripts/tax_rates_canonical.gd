class_name TaxRatesCanonical
extends RefCounted
## Single canonical tax-rate & integer basis-point (bps) helper (Review-Phase Lane 1):
## standalone, main.gd-free bug-fix module on contrib/gemini/tax-rate-fixes.
##
## Matches ArgutusSystems.TAX_RATES (godot/scripts/argutus_systems.gd) and
## docs/DESIGN.md verbatim using integer basis points (1% = 100 bps) to eliminate
## float drift and duplicated placeholder tax tables across contributor modules.
##
## Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const BPS_DENOMINATOR := 10000

const CANONICAL_BPS := {
	"fascist": 1000,
	"monarchy": 500,
	"junta": 500,
	"theocracy": 500,
	"feudal": 500,
	"technocracy": 500,
	"republic": 500,
	"collective": 500,
	"oligarchy": 100,
	"anarchist": 0,
	"warband": 0,
	"wilderness": 0,
}


static func normalize_gov(gov_type: String) -> String:
	var g := gov_type.strip_edges().to_lower()
	if g.is_empty() or g == "none":
		return "wilderness"
	return g


static func is_canonical_gov(gov_type: String) -> bool:
	return CANONICAL_BPS.has(normalize_gov(gov_type))


static func bps_for(gov_type: String) -> int:
	var g := normalize_gov(gov_type)
	if CANONICAL_BPS.has(g):
		return int(CANONICAL_BPS[g])
	# Unknown/non-canonical government (e.g. "guild"): 0% per plugin scope
	# (fixed v0.23.33). Never invent a tax with no canonical recipient rule.
	return 0


static func percent_for(gov_type: String) -> int:
	return int(bps_for(gov_type) / 100)


## Pure integer tax calculation: tax = (gross_coin * bps) / 10000.
## Guarantees tax + net == gross_coin (zero float drift, zero burned coins).
static func calc_tax(gross_coin: int, gov_type: String) -> Dictionary:
	if gross_coin < 0:
		return {
			"ok": false,
			"reason": "invalid_gross",
			"gov": normalize_gov(gov_type),
			"bps": 0,
			"percent": 0,
			"tax": 0,
			"net": 0,
		}
	var g := normalize_gov(gov_type)
	var bps := bps_for(g)
	var tax := int((gross_coin * bps) / BPS_DENOMINATOR)
	return {
		"ok": true,
		"reason": "",
		"gov": g,
		"bps": bps,
		"percent": int(bps / 100),
		"tax": tax,
		"net": gross_coin - tax,
	}


## Strict no-burn recipient check: a non-empty recipient key must exist in
## either `factions` (with a `treasury` field) or `wallets`.
static func is_valid_treasury_recipient(
		recipient_key: String,
		factions: Dictionary = {},
		wallets: Dictionary = {}) -> bool:
	var key := recipient_key.strip_edges()
	if key.is_empty():
		return false
	if factions.has(key) and (factions[key] is Dictionary) and (factions[key] as Dictionary).has("treasury"):
		return true
	if wallets.has(key):
		return true
	return false


# ---------------------------------------------------------------------------
# Selftest — uses load() + untyped vars (NO ClassName.new() trap in 4.8!)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures = []
	var _script = load("res://scripts/tax_rates_canonical.gd")
	var tr = _script.new()

	# 1. All 12 canonical keys exact bps & percent
	var expected = {
		"fascist": 1000,
		"monarchy": 500,
		"junta": 500,
		"theocracy": 500,
		"feudal": 500,
		"technocracy": 500,
		"republic": 500,
		"collective": 500,
		"oligarchy": 100,
		"anarchist": 0,
		"warband": 0,
		"wilderness": 0,
	}
	for gov in expected.keys():
		_expect(failures, tr.is_canonical_gov(str(gov)), "missing canonical gov %s" % gov)
		_expect(failures, tr.bps_for(str(gov)) == int(expected[gov]), "bps mismatch for %s" % gov)

	_expect(failures, not tr.is_canonical_gov("guild"), "non-canonical 'guild' must return false")
	_expect(failures, tr.bps_for("") == 0 and tr.bps_for("none") == 0, "empty/none must map to wilderness 0 bps")
	_expect(failures, tr.bps_for("guild") == 0 and tr.bps_for("unknown_gov") == 0, "unknown/non-canonical gov must be 0 bps")
	_expect(failures, int(tr.calc_tax(1000, "guild")["tax"]) == 0, "guild tax must be 0")

	# 2. Integer math conservation & zero float drift
	var c1 = tr.calc_tax(1000, "fascist")
	_expect(failures, bool(c1["ok"]) and int(c1["tax"]) == 100 and int(c1["net"]) == 900, "fascist 10% on 1000")
	var c2 = tr.calc_tax(333, "oligarchy")
	_expect(failures, int(c2["tax"]) == 3 and int(c2["net"]) == 330 and (int(c2["tax"]) + int(c2["net"]) == 333),
		"oligarchy 1% integer conservation on 333")
	var c3 = tr.calc_tax(999, "warband")
	_expect(failures, int(c3["tax"]) == 0 and int(c3["net"]) == 999, "warband must be 0%")
	_expect(failures, not bool(tr.calc_tax(-10, "monarchy")["ok"]), "negative gross must fail")

	# 3. No-burn recipient validation
	var factions = {"Argutus": {"treasury": 500}}
	var wallets = {"company:Iron": 100}
	_expect(failures, not tr.is_valid_treasury_recipient("", factions, wallets), "empty recipient invalid")
	_expect(failures, not tr.is_valid_treasury_recipient("ghost", factions, wallets), "ghost recipient invalid")
	_expect(failures, tr.is_valid_treasury_recipient("Argutus", factions, wallets), "faction treasury valid")
	_expect(failures, tr.is_valid_treasury_recipient("company:Iron", factions, wallets), "wallet recipient valid")

	return failures
