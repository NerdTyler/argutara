# Letters & Mail Integration Guide (`contrib/gemini/letters-mail`)

Standalone **Round 4, Lane 2 (`letters-mail`)** module adding **player-to-player and faction/official letters**, **wax seal tiers**, **threading**, **lossless coin/item escrow**, **treasury-routed postage**, and **metadata-only `kind: 30078` federation events** (plugin ruling: mail is NIP-17 gift-wrapped, never plaintext on a relay — see `docs/PLUGIN_RULINGS_LETTERS_FED.md`).

This patch does **not** edit `godot/scripts/main.gd`, merge to `main`, publish, bump versions, delete existing files, or include any credentials/crypto keys. License: MIT / clean-room only.

## Files Added

- `godot/scripts/letters_mail.gd` (`class_name LettersMail extends RefCounted`)
- `docs/LETTERS_MAIL.md` (this integration guide for Gord)

## Godot 4.8 `class_name` Trap Avoidance (Mandatory)

Never shadow `class_name LettersMail` with a `preload` constant of the same name. Rename the preload constant to `LettersMailMod`:

```gdscript
const LettersMailMod := preload("res://scripts/letters_mail.gd")
var _letters_mail = LettersMailMod.new("argutara", "world-main")
```

Inside any `static func selftest() -> Array`, never call `LettersMail.new()` directly. Use `load()` with untyped variables:

```gdscript
var _mail_script = load("res://scripts/letters_mail.gd")
var mail_failures: Array = _mail_script.selftest()
```

## Exact `godot/scripts/main.gd` Wiring Anchors

Target base: `main` @ `f7bb93a` (`v0.23.18`). Gord can wire these minimal hooks during integration:

1. **Module preload & instance (near top-level script constants):**
   ```gdscript
   const LettersMailMod := preload("res://scripts/letters_mail.gd")
   var _letters_mail = LettersMailMod.new("argutara", "local")
   ```
   `_letters_mail.director_auto_run` defaults to `false` per Tyler's ruling. Call `_letters_mail.process_expired_letters(now_ts)` only from an explicit server/tick hook when desired.

2. **`save_world` (line 11521):**
   Store the JSON-safe dictionary inside the existing world save dictionary (zero `FileAccess` or `user://` calls live inside `letters_mail.gd`):
   ```gdscript
   data["letters_mail"] = _letters_mail.to_dict()
   ```

3. **`load_world` (line 11747):**
   Restore saved state when present:
   ```gdscript
   if data.has("letters_mail") and data["letters_mail"] is Dictionary:
   	_letters_mail.from_dict(data["letters_mail"])
   ```

4. **`sys_selftest` (after line 16006):**
   Register the headless selftest using `load()` and untyped vars:
   ```gdscript
   var _mail_script = load("res://scripts/letters_mail.gd")
   if _mail_script != null:
   	for f in _mail_script.selftest():
   		failures.append(f)
   ```

5. **Private Relay / NIP-17 Hook (external transport layer):**
   This module intentionally holds **no private keys or signing logic**. Gord's relay bridge wraps/unwraps the emitted envelope:
   ```gdscript
   # Outbound (sign & gift-wrap externally before publishing to private relay)
   var exported: Dictionary = _letters_mail.export_mail_event(letter_id, "mail.sync")
   if exported.get("ok", false):
   	relay_bridge.publish_private_nip17(recipient_npub, exported["event"])

   # Inbound (after external decryption & signature verification)
   var imported: Dictionary = _letters_mail.import_mail_event(decrypted_event)
   ```

## Design Rules & Invariants (Tyler's Rulings)

- **Zero burned money:**
  - If `treasury_recipient` is empty (wilderness/unchartered dispatch), `postage_fee` is forced to `0`.
  - If `treasury_recipient` is named (e.g., `"treasury_harrowpost"`), postage routes strictly into `_treasury_ledger[treasury_recipient]`.
  - Enclosed coins and items sit in `_escrow[letter_id]` with `escrow_state == "held"` until claimed once by the recipient or returned 100% to `sender_npub` on expire/reject/return.
  - Archiving a letter while `escrow_state == "held"` is blocked (`error: "escrow_still_held"`).
  - Run `_letters_mail.audit_escrow_conservation()` at any time to confirm `burned_coins == 0`.
- **Default wax seal tiers (original dark-fantasy names):**
  - `none` — Unsealed Parchment (default fee `1` when treasury named, `0` in wilderness)
  - `wax_common` — Ashen Tallows Seal (default fee `3` when treasury named, `0` in wilderness)
  - `wax_faction` — Harrowpost Guild Seal (default fee `5` when treasury named, `0` in wilderness)
  - `wax_royal` — Ironcrown Signet Wax (default fee `12` when treasury named, `0` in wilderness)
- **Federation envelope (`kind: 30078`, metadata-only):**
  - Tags: `[["d", "argutara-mail"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", idem_key]]` (no actor tag)
  - Payload: `{seq, instance, ts, type, prev, data}` where data is status metadata only — never subject/body/sender/recipient/enclosure amounts. Expiry 30 days. Two-channel diplomacy + R61–R66: see `docs/PLUGIN_RULINGS_LETTERS_FED.md`.
  - Dedup cursor: FIFO-bounded at `MAX_APPLIED_IDS := 8192`
  - Conflict resolution: strict LWW `seq > ts > node_id > id`
- **Director auto-run:** Defaults to `false`.

## Public API Summary

| Method | Purpose |
| --- | --- |
| `send_letter(params)` | Queue a player/faction letter, route postage to named treasury (or `0`), escrow enclosures |
| `deliver_letter(letter_id, actor_npub, idempotency_key, ts)` | Transition `queued` → `delivered` (idempotent) |
| `mark_read(letter_id, actor_npub, idempotency_key, ts)` | Mark delivered/queued letter as `read` (preserves `claimed` status) |
| `reply_to_letter(original_letter_id, params)` | Send threaded reply inheriting `thread_id` and `reply_to_id` |
| `claim_enclosures(letter_id, claimer_id, idempotency_key, ts, authorized_recipients)` | Transfer held coins/items once to authorized recipient |
| `return_to_sender(letter_id, reason, actor_npub, idempotency_key, ts)` | Lossless escrow refund of held coins/items back to sender |
| `process_expired_letters(now_ts)` | Explicit tick helper returning expired letters to senders |
| `archive_letter(letter_id, actor_npub, idempotency_key, ts)` | Archive settled letters (blocked while escrow is `held`) |
| `get_inbox(recipient_id, recipient_type, include_archived)` | Filtered inbox list sorted newest first |
| `get_sent(sender_npub, include_archived)` | Filtered sent list sorted newest first |
| `get_thread(thread_id)` | Chronological thread view |
| `get_unread_count(recipient_id, recipient_type)` | Count of `queued` / `delivered` inbox letters |
| `build_mailbox_ui_snapshot(viewer_id, recipient_type, tab, selected_letter_id)` | Controller & KBM UI snapshot with hints & action flags |
| `export_mail_event(letter_id, event_type, idempotency_key, actor_npub, ts)` | Emit metadata-only `kind: 30078` envelope (no plaintext) |
| `build_gift_wrap_shape(letter_id, opts)` | NIP-17 kind 14/13/1059 shapes for host encryption/signing |
| `report_seal(letter_id, state, ...)` / `report_hostile_act(letter_id, faction, ...)` | R66 seal law / R62 bonus-void law |
| `import_mail_event(event)` | Validate, dedup (`MAX_APPLIED_IDS := 8192`), and LWW-apply envelope |
| `audit_escrow_conservation()` | Returns coin/item escrow totals + `burned_coins: 0` |
| `to_dict()` / `from_dict(data)` | JSON-safe persistence hooks |
| `selftest()` | Static headless self-test using `load()` + untyped vars |
