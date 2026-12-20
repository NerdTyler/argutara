# Plugin rulings applied: letters + federation balances

Tyler ruling: copy the Argutus plugin design exactly
(`docs/PLUGIN_SCOPE.md` §3/§11, cross-cutting unitary law).
Files: `godot/scripts/letters_mail.gd`, `godot/scripts/federation_sync.gd`.
No `main.gd` changes; module state/rules + selftests only.

## Letters (`letters_mail.gd`)

- **Never plaintext on a relay.** Plugin mail is NIP-17 gift-wrapped.
  The public kind-30078 export (`export_mail_event`, and every
  send/deliver/claim/return event) is now **metadata-only**:
  letter_id, status, escrow_state, has_enclosures, recipient_type,
  timestamps, return_reason. No subject/body, no sender/recipient,
  no enclosure amounts/items, no act/channel/decoy/carrier detail,
  no actor-npub tag. `envelope_type: "metadata_only"`.
- `build_gift_wrap_shape(letter_id, opts)` emits the NIP-17 shapes
  from `docs/LETTERS_NIP17_DESIGN.md`: unsigned kind-14 rumor
  (plaintext inside the encryption boundary only), kind-13 seal
  template (empty tags), kind-1059 gift-wrap template (`p` tag).
  `requires_host_crypto: true`, `publishable: false` — the host
  layer NIP-44-encrypts and signs with an ephemeral key; this
  module holds no keys.
- `import_mail_event(event, transport)`: `transport == "public"`
  refuses plaintext body/subject outright
  (`plaintext_mail_public_refused`). Default (private/unwrapped by
  the host, the wiring_c gate) still accepts full letter data.
  Metadata-only imports merge status into an existing letter
  without overwriting local content/escrow, or create a shell
  (no body, no coins, **no escrow record** — metadata never mints).
- **Expiry 30 days** (was 7): `DEFAULT_EXPIRE_SECONDS = 2592000`.
- **Two-channel law**: `channel` is `instant` / `letter` / `pouch`.
  Instant diplomacy is untouched/untaxed/ungated (postage forced 0,
  act effective immediately, no bonus). Hand-carried `letter` form
  of a diplomacy act (`act_kind` set) earns bonus eligibility.
- **R61** pouch/guaranteed delivery: zero bonuses.
- **R62** `report_carrier_incident` / `report_hostile_act`: carrier
  private brawl does not void the bonus; a hostile act by the
  `declarer_faction` does.
- **R63** undelivered Tier 0 act expires at 30 days (forced, even
  if a shorter `expires_in` was asked); a delivered act does not
  expire back. Plain unclaimed mail still expires at 30 days (§3).
- **R64** `alliance_ratification` is forced to Tier 2.
- **R65** decoy cap 3 per `dispatch_id` (4th refused,
  `decoy_cap_exceeded`); decoys earn no bonus.
- **R66** `report_seal`: broken seal voids bonus, never the act;
  forged seal voids the act in full (and the bonus). Seal state
  only escalates.
- Escrow unchanged: lossless, exactly-once, zero burned.

### Not decided by the plugins (flagged, not invented)

- Bonus package contents/amounts and who pays it: module tracks
  eligibility/state only (`bonus_state` none/eligible/void), mints
  nothing. Integrator/Tyler to rule the package.
- Tier roster beyond Tier 0 (R63) and Tier 2 alliance (R64), and
  expiry for other tiers: caller `expires_in`, default 30 days.
- Act-kind roster: free string; only alliance ratification is
  special-cased per R64.
- Postage-by-seal-tier fees (1/3/5/12) predate this pass and have
  no plugin counterpart in PLUGIN_SCOPE.md; left as-is, flagged.
- Whether plain (non-act) hand-carried mail earns anything: no
  bonus without an act, per the two-channel law's diplomacy scope.

## Federation balances (`federation_sync.gd`)

- **§M11: prices/trends travel, balances never public.**
  `strip_private_balances()` recursively removes amount-bearing
  keys (exact: balance(s), wallet(s), treasury, treasuries,
  treasury_ledger, treasury/wallet amounts, purse(s), funds,
  net_worth, account_amount; plus any `*_balance`/`*_balances`)
  from public kind-30078 payloads **on export and on import**
  (and on `from_dict` load). Import result reports
  `stripped_private_balances`.
- Identifier keys are names, not amounts, and still travel:
  `treasury_recipient`, `treasury_key`, `tax_recipient_key`,
  `owner_wallet_key`. Prices and tax rates/amounts travel.
- **Claims are per-world** (unitary = identity/roster/diplomacy/
  government/treasury-record-not-amounts). Claims exports/imports
  are marked `_federation_scope: "local_only_per_world"`,
  `unitary: false`; import result reports the scope. Sync still
  functions (existing selftests/consumers unbroken), but the
  integrator must treat the claims domain as a per-world record,
  not the unitary faction record.
- Unknown-government tax already returned 0 in this module;
  regression assertions added.

### Not decided / integrator notes

- Whether shops/stalls domains are also per-world: PLUGIN_SCOPE
  names towns/claims/citizens/town treasuries as per-world; shops/
  stalls were not re-scoped in this pass.
- Metadata-only mail status sync does not settle escrow across
  nodes; escrow moves only via the private gift-wrap path with
  the wiring_c verified-debit gate.
