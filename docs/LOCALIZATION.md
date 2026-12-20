# Argutara Localization (`en` / `es` / `zh`)

Standalone contributor patch **Lane 5 (`contrib/gemini/localization-es-zh`)**.  
`godot/scripts/main.gd` is intentionally untouched so Gord can wire these hooks cleanly during integration.

## Module Overview

- **File:** `godot/scripts/localization_tables.gd`
- **Class:** `LocalizationTables extends RefCounted`
- **Locales:** `en` (baseline), `es` (Spanish), `zh` (Simplified Chinese)
- **Hermeticity:** Zero `FileAccess`, zero `user://` reads/writes, zero network access.
- **Content Rules:** Original dark fantasy terminology (*The Realm*, *Emberdeep*, *The Hollow*, *Husk*, *Bone archer*, *Hollow-walker*, *Sorcery*, *Runewire*, *Shrine of dominion*, *Grave-token*, *Embersteel*, *Voidglass*), drop key `G`, Director auto-run default OFF, uniform tax rates & zero burned money, standard party waves only (no boss lines).

## Public API

| Method | Purpose |
| --- | --- |
| `LocalizationTables.normalize_locale(locale)` | Lowercases, trims, and replaces `-` with `_`. |
| `LocalizationTables.resolve_chain(locale)` | Returns fallback chain: `[requested_locale, base_lang, "en"]`. |
| `LocalizationTables.tr_key(key, locale = "en")` | Resolves key through `requested_locale -> base_lang -> en -> raw_key`. |
| `LocalizationTables.fmt(key, args = {}, locale = "en")` | Resolves key and interpolates `{placeholder}` tokens. |
| `LocalizationTables.extract_placeholders(text)` | Returns sorted list of unique `{placeholder}` names. |
| `LocalizationTables.coverage_report(locale)` | Returns parity dict (`total_en`, `present`, `missing`, `extra`, `empty_values`, `placeholder_mismatches`, `parity_pct`, `ok`). |
| `LocalizationTables.selftest()` | Hermetic validator returning `Array` of failure strings (`[]` = pass). |

## Exact Wiring Points for Gord

1. **Settings Locale Selector** (`godot/scripts/main.gd` or settings panel script):
   - Populate an `OptionButton` from `LocalizationTables.SUPPORTED_LOCALES` using display names in `LocalizationTables.LOCALE_LABELS`.
   - On selection, persist the user's chosen locale code in the existing settings dictionary and emit a UI refresh signal.
   - Bind `/lang <code>` slash command to the same setter, displaying `LocalizationTables.fmt("toast.language_changed", {"locale": code}, code)`.

2. **UI Label & Prompt Hooks**:
   - Replace hardcoded HUD/menu/toast strings incrementally with `LocalizationTables.tr_key(key, active_locale)` or `LocalizationTables.fmt(key, args, active_locale)`.
   - Control prompts support KBM + controller parity (`ctrl.drop_binding`, `ctrl.interact`, `ctrl.attack`, etc.) and explicitly keep `G` as the drop key.
   - Director auto-run toggle label uses `menu.director_toggle`, `hud.director_off`, and `hud.director_on` (default OFF).

3. **Font & CJK Fallback (`UI-04` OFL Font)**:
   - Bundle or configure an SIL Open Font License (OFL) font with Simplified Chinese glyph coverage (tracking item `UI-04`, e.g., Noto Sans SC / Source Han Sans subset) as a `FontVariation` / fallback font on the project's base `Theme`.
   - Assign the primary dark fantasy Latin display font first and attach the OFL CJK font in `fallbacks` so English/Spanish keep their typography while `zh` renders crisply without tofu boxes.
   - Attribution goes into `THIRD_PARTY_LICENSES.md` when the font file is added.

4. **`sys_selftest` Registration**:
   - Call `LocalizationTables.selftest()` from Gord's existing `sys_selftest` runner and fail the gate if the returned `Array` is non-empty.
   - Example:
     ```gdscript
     var loc_failures: Array = LocalizationTables.selftest()
     if not loc_failures.is_empty():
     	failures.append_array(loc_failures)
     ```
