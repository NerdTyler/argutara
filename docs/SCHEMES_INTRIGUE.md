# Schemes (`godot/scripts/schemes_intrigue.gd`)

Aligned to **PLUGIN_SCOPE.md §11 (R54–R60)** (Tyler ruling: copy the
Argutus Schemes plugin design exactly). Espionage is **eyes**, schemes
are **hands**.

## The four ruled schemes + HUNT

`create_plot(leader, kind, target_id, opts)` accepts only
`fabricate_claim`, `sway` (alias `sway_turn`/`turn`), `undermine`,
`assassination`, `hunt`. **Sabotage is NOT a scheme**; `espionage`,
`coup`, `embezzle`, `smear` likewise reject `not_a_scheme`. No ruled
mapping exists for any legacy kind, so none is mapped — v1 save plots
with those kinds are kept, flagged `status: rejected_legacy_kind` +
`legacy_kind` (never deleted, never silently converted).

- **Fabricate Claim** — claim project **XOR** scheme (R58):
  `has_active_claim_project` rejects. Resolve grants a
  `fabricated_active` claim. **Late exposure destroys the claim and
  grants the victim an annexation-grade CB** (R55, in `casus_belli`).
  Flagged interpretation: "late" = after the claim was granted
  (post-resolve); early exposure only kills the scheme.
- **Sway/Turn** — citizens covertly. **Player officers only via overt
  bribe** (R56): covert attempt rejects; creation lands
  `awaiting_bribe_decision`, `get_bribe_offer` shows the offer,
  `decide_bribe(plot, accept, wallets)` — **refusal spends the
  scheme** (`spent_refused`, no coins move); acceptance pays
  leader → officer, no burn.
- **Undermine** — capped legitimacy drain (`drain_cap`), **floor
  enforced** (`legitimacy_floor`): resolve returns
  before/drain/after, after never below floor.
- **Assassination** — **citizens only, never players** (target must be
  declared citizen; player or undeclared targets reject).
  **Confirm-at-ready** (`confirm_assassination`) **or pre-authorized**,
  **signed act** either way (R59): unsigned pre-authorization rejects
  at creation; unconfirmed resolve rejects. Escrow contracts
  (`post_contract` etc.) enforce the same citizens-only rule; escrow
  refunds/payouts conserve coins (no burned money).
- **HUNT** counter-scheme (R60): `suspicion > 0` →
  `suspicion_backed`, else `blind_standing`; resolving a hunt with
  `target_plot_id` exposes that scheme.

## Handicap + Director

- NPC factions: full menu vs NPC factions at **×0.7 cadence**
  (`advance_plot` progress scaled), **cap 1** active scheme per NPC
  faction; **vs player factions HUNT only** — others reject.
- **Director NEVER initiates for a player faction** — enforced in
  `create_plot` (`initiated_by_director` + player/non-NPC initiator
  rejects), and director initiation while `director_enabled` is OFF
  (the default) rejects too. Not an inert flag.
- No map layer ever; UI snapshot lists only the actor's own schemes.

## Federation privacy

**Plots NEVER ride public kind-30078.** `export_scheme_event` returns
a metadata-free redacted heartbeat (no plot/secret/contract/claim
details, no counts). `import_scheme_event` refuses any payload
carrying plot details (`plot_details_never_public_kind_30078`) and
treats redacted heartbeats as liveness-only (LWW + dedup kept).
Scheme state persists local-only via `to_dict`/`from_dict`
(save version 2; v1 loads with legacy-kind flagging).

## Flagged defaults / undecided

- `drain_cap` default 10 when caller gives none; legitimacy/floor are
  caller-supplied (Crown owns the real numbers).
- Secrecy default 85, −5 per conspirator, advance secrecy −5:
  pre-existing invented numbers, kept and flagged.
- "Late exposure" threshold (above), NPC cap counted per initiator
  faction across NPC targets, ×0.7 applied to progress gain: flagged
  interpretations of §11's terse handicap line.
- Daily-cycle riding is caller-driven (`advance_plot` per 04:00 beat);
  no beat contract in-module.
- Blackmail secrets kept as a local hook; §11 does not rule blackmail
  as a scheme kind and it is not one here.

## Wiring

Already wired in `main.gd` (preload as `SchemesIntrigueMod`, instance,
`to_dict`/`from_dict`, `selftest()`). New scheme APIs are module-level
until Gord wires UI/commands and supplies faction/citizen context in
`opts`. Director default OFF.
