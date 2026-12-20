# Letters NIP-17 Design Spec (`letters-nip17-design`)

**Lane:** Parity Phase, Lane 7 (`contrib/gemini/letters-nip17-design`)  
**Base Anchor:** `NerdTyler/argutara` `main` @ `f7bb93a` (`v0.23.18`)  
**License:** MIT / clean-room  
**Status:** Review-Phase Parity Spec — **awaiting Tyler Berberian ruling (`OPEN_RULING_LETTERS_PLAINTEXT`)**

## Scope & Safety Boundaries

- **Pure shape & state contract only.** No real cryptographic private keys, Schnorr signing, or NIP-44 encryption/decryption live in `godot/scripts/letters_nip17_design.gd`. All key material and cipher operations belong in the relay/Rust host layer.
- **No edits to `godot/scripts/main.gd`.**
- **Economy invariant:** `BURN_BPS := 0`, `BURN_ON_EXPIRY := false`, `BURN_ON_FAILURE := false`.
- **Director default:** `DIRECTOR_DEFAULT_ENABLED := false`.
- **Godot 4.8 `class_name` trap fix:** Always preload using a renamed constant:
  ```gdscript
  const LettersNip17DesignMod = preload("res://scripts/letters_nip17_design.gd")
  ```
  Inside `static func selftest() -> Array`, instantiate with `load("res://scripts/letters_nip17_design.gd")` and untyped `var` (never `LettersNip17Design.new()`).

## Explicit Divergences & Open Rulings

| ID | Status | Summary | Owner |
| --- | --- | --- | --- |
| `OPEN_RULING_LETTERS_PLAINTEXT` | `OPEN_RULING` | Round 4 `godot/scripts/letters_mail.gd` (`817014d`) emits plaintext letter payloads inside Federation `kind: 30078` envelopes instead of encrypted NIP-17 gift wraps. | Tyler Berberian |
| `MISSING_SOURCE_NIP17_JAVA` | `MISSING_SOURCE` | `NerdTyler/argutus-market/Nip17.java` was not readable in the authoring sandbox. Envelope rules follow standard open NIP-17 and must be diffed against `Nip17.java` before merge. | Gord / Tyler Berberian |
| `MISSING_SOURCE_LETTERS_MAIL_GD` | `MISSING_SOURCE` | `godot/scripts/letters_mail.gd` (`817014d`) was not mounted in the authoring sandbox. `build_rumor_from_letter()` accepts canonical fallback keys (`from_pubkey`/`sender_pubkey`, `to_pubkey`/`recipient_pubkey`, `body`/`content`, `ts`/`created_at`, `attachments`, `coins`). | Gord |

## 3-Layer NIP-17 Envelope Shapes

1. **Rumor (`kind: 14`) — Unsigned Inner Event**
   - `kind`: `14`
   - `pubkey`: 64-char hex sender pubkey
   - `created_at`: positive unix timestamp integer
   - `tags`: array containing at least one `["p", <64-hex recipient_pubkey>]` (optional `["subject", ...]` and `["idempotency-key", ...]`)
   - `content`: plaintext JSON string inside the encryption boundary
   - `sig`: **MUST be absent or empty** (unsigned rumor prevents repudiable leak if extracted)

2. **Seal (`kind: 13`) — Encrypted Rumor**
   - `kind`: `13`
   - `pubkey`: 64-char hex sender pubkey
   - `created_at`: positive unix timestamp integer
   - `tags`: **MUST be empty `[]`** per NIP-17
   - `content`: non-empty opaque ciphertext string (NIP-44 handled by relay/host layer)
   - `sig`: placeholder string warning if absent; real signature attached by relay/host layer

3. **Gift Wrap (`kind: 1059`) — Ephemeral Outer Envelope**
   - `kind`: `1059`
   - `pubkey`: 64-char hex **ephemeral** pubkey (**MUST differ** from sender pubkey when provided in `opts`)
   - `created_at`: jittered timestamp within `[now_ts - 172800, now_ts + 300]` when `now_ts > 0`
   - `tags`: array containing at least one `["p", <64-hex recipient_pubkey>]`
   - `content`: non-empty opaque ciphertext string wrapping the seal
   - `sig`: placeholder string warning if absent; real signature attached by relay/host layer

## Migration Adapter (`letters_mail.gd` -> NIP-17 Rumor)

`build_rumor_from_letter(letter: Dictionary) -> Dictionary` converts a Round 4 `kind: 30078` plaintext letter dictionary into a validated `kind: 14` unsigned rumor payload:

- Maps `from_pubkey`/`sender_pubkey` -> `pubkey`
- Maps `to_pubkey`/`recipient_pubkey` -> `["p", ...]` tag
- Preserves `subject`, `body`/`content`, `attachments`, and non-negative `coins` inside the JSON string `content`
- Stamps `"migrated_from_kind": 30078`, `"burn_bps": 0`, and `"open_ruling_flag": "OPEN_RULING_LETTERS_PLAINTEXT"` inside the payload
- Does **not** encrypt or sign — host/relay layer performs NIP-44 sealing and ephemeral gift-wrapping once Tyler rules

## Exactly-Once Escrow State Machine

States: `locked` -> `claimed` | `returned`

- **Creation (`create_escrow`)**: validates non-empty `escrow_id`, non-empty `idempotency_key`, and 64-char hex sender/recipient pubkeys. Initializes `burned_coins: 0`, `burned_items: 0`, `burn_bps: 0`.
- **Transition (`transition_escrow`)**:
  - Only `locked` escrows can transition.
  - Duplicate `idempotency_key` returns `{ok: true, deduped: true, burned_coins: 0, burned_items: 0}` without re-applying.
  - If `expires_at > 0` and `now_ts >= expires_at` when claiming, the transition automatically flips to `returned` (`reason: "expired_auto_return_no_burn"`) with zero burned coins or items.
- **Dedup Cap**: `MAX_APPLIED_IDS := 8192` FIFO ring buffer (`_applied_ids` + `_applied_id_set`).
- **Persistence**: `to_dict()` and `static func from_dict(data: Dictionary)` preserve escrows, dedup history, and `director_enabled`.

## Public API

- `get_module_metadata() -> Dictionary`
- `list_divergences() -> Array`
- `validate_rumor_shape(rumor: Dictionary) -> Dictionary`
- `validate_seal_shape(seal: Dictionary) -> Dictionary`
- `validate_gift_wrap_shape(wrap: Dictionary, opts: Dictionary = {}) -> Dictionary`
- `build_rumor_from_letter(letter: Dictionary) -> Dictionary`
- `create_escrow(escrow_id, sender_pubkey, recipient_pubkey, payload, expires_at, idempotency_key) -> Dictionary`
- `transition_escrow(escrow_id, target_state, idempotency_key, now_ts = 0) -> Dictionary`
- `get_escrow(escrow_id: String) -> Dictionary`
- `to_dict() -> Dictionary` / `static func from_dict(data: Dictionary)`
- `static func selftest() -> Array`
