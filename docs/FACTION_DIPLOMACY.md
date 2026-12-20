# Faction Diplomacy (`godot/scripts/faction_diplomacy.gd`)

Standalone, federation-serializable diplomacy: alliances, truces, vassalages,
wars, peace treaties, no-burn tribute/reparations. Kind 30078, canonical
sorted pair keys, LWW `seq > ts > node_id > id`, dedup cursor 8192, Director
default OFF. **Ruling:** Tyler — copy Argutus plugin rulings exactly
(`docs/PLUGIN_SCOPE.md` §1).

## R67 — no auto-peace (hard rule)

War-lapse auto-peace is **abolished**. `expire_treaties(current_day)` never
ends a war: war relations persist indefinitely until an explicit
`make_peace()` / `set_relation(neutral|truce)`. War records carry
`expires_day = -1` (enforced in `set_relation`); a legacy pre-R67 war expiry
is cleared on load and ignored on expiry. Truces/alliances/vassalages still
lapse to neutral on schedule; pending proposals still expire.

## Government diplomacy rules (§1)

Enforced when governments are supplied — backward-compatible optional opts on
`set_relation` / `declare_war` / `make_peace` / `propose_treaty` /
`accept_treaty`: `government_a`/`government_b` (aliases `gov_a`/`gov_b`;
names normalized, e.g. `fascist_regime`→`fascist`,
`anarchist_free_association`→`anarchist`, `merchant_oligarchy`→`oligarchy`),
plus `composition_a`/`composition_b` (`{race: share 0..1}`),
`ethnostate_race_a/b`, `cursed_theocracy_a/b`, `declarer`. **Unknown/absent
government = no restriction** (legacy callers keep working) — the integrator
should pass governments so the rules actually bind. `validate_government_rules()`
and `truce_cap_days()` are public for UI pre-checks.

- **Warband:** truces only, max **3 days**, no alliances (ally/vassal reject).
- **Anarchist:** no formal war declaration, no binding alliances; handshake
  truces max **1 day** (24h). `declare_war` gates on the declarer's
  government (being declared on is allowed); `set_relation(war)` without a
  `declarer` rejects if either side is anarchist.
- **Fascist:** cannot ally Republic / Collective / Anarchist (either direction).
- **Theocracy:** cannot ally a majority-Demon/Tiefling faction (composition
  input; read as demon+tiefling combined share > 50% — **⚠ flagged**, §1 does
  not disambiguate combined vs either-alone). Cursed Theocracy
  (`cursed_theocracy_a/b`) flips the lock: never a normal Theocracy,
  Demon/Tiefling-majority allowed.
- **Kinship lock:** ethnostates (≥90% one race, or explicit
  `ethnostate_race_*`) of different races cannot ally; same-race can.
- Truces for capped governments must have an expiry within the cap;
  over-limit explicit truces reject (`truce_exceeds_<gov>_limit`).

## Defaults that changed

- `make_peace(a, b, day, truce_days=-1, opts={})`: default truce is now the
  government-capped default (warband 3d, anarchist 1d, otherwise 3d) instead
  of a flat 7 days that exceeded Warband's cap. `truce_days=0` = straight to
  neutral; explicit `>0` validated against caps.
- `propose_treaty(..., duration_days=-1, opts={})`: default truce = capped
  default, war = no expiry, ally/vassal = indefinite (was flat 30d). Proposals
  store their gov opts; `accept_treaty(..., opts={})` re-validates on accept.
- `declare_war(attacker, defender, day, opts={})` records the declarer.

## Wiring notes for Gord (main.gd / wiring_b.gd)

Existing calls keep working unchanged. To make government rules bind, pass
`{"government_a": …, "government_b": …, "composition_a": …, "composition_b": …}`
from faction state at declare/peace/propose/accept time. Day rollover still
calls `expire_treaties(day)` — it now only lapses truces/alliances/vassalages
and proposals, never wars. Tribute/reparation no-burn behavior unchanged.
