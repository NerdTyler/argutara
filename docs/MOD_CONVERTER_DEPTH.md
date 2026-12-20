# Mod Converter Depth (`mod_converter_depth.gd`)

Standalone clean-room contributor module for **Lane 3 (`mod-converter-depth`)** on Argutara (`v0.23.18` / `f7bb93a`).

- **Class:** `ModConverterDepth extends RefCounted`
- **File:** `godot/scripts/mod_converter_depth.gd`
- **License / Policy:** MIT / clean-room behavioral token mapping only. Rejects non-MIT/proprietary licenses and flagged asset tokens. Director auto-run defaults to `false`.
- **Untouched files:** `godot/scripts/main.gd` is **not** edited.

## What Is Included

1. **Extended Generic Mapping Table (`build_default_mappings`)**
   - 9 categories: `blocks`, `items`, `recipes`, `tags`, `loot_entries`, `crafting_stations`, `biomes`, `tool_tiers`, `status_effects`.
   - 4 explicit confidence tiers: `exact` (1.0), `adapted` (0.72), `stub` (0.25), `unsupported` (0.0).
   - Original dark fantasy Argutara target IDs (e.g., `argutara:slate_stone`, `argutara:ironbark_log`, `argutara:bloomery_foundry`, `argutara:pale_marsh`, `argutara:tier_voidsteel`, `argutara:fx_bog_blight`).
   - Runtime override registry (`register_override`) without mutating base defaults.

2. **Report-Card Accuracy Scorer (`evaluate_manifest`)**
   - Weighted compatibility score (`0.0`–`100.0`) and letter grade (`A`–`F`).
   - Detects license warnings and rejects disallowed/proprietary licenses.
   - Detects and rejects flagged non-clean-room asset tokens (`extracted_jar_texture`, `ripped_audio`, `proprietary_atlas`, `decompiled_bytecode`, etc.).
   - Tracks exact lists of `unmapped_keys`, `stubbed_keys`, `unsupported_keys`, `duplicate_ids`, and `malformed_entries`.
   - Emits human-readable `summary_lines` plus `per_category` breakdown.

3. **Built-In Synthetic Sandbox Test Suite (`build_sandbox_manifests` / `run_sandbox_suite`)**
   - 7 synthetic manifests: `clean_mit_pass`, `partial_adaptation`, `unknown_id_stub`, `license_risk_rejection`, `duplicate_id_conflict`, `empty_malformed_manifest`, and `mixed_unsupported_pack`.

4. **Hermetic Persistence & Self-Test**
   - `to_dict()` / `from_dict()` for safe state serialization (no `FileAccess` or `user://` I/O).
   - `static func selftest() -> Array` returning `[]` on pass.

## Exact Wiring Points for Gord

### 1. `godot/scripts/mod_creator.gd` (or converter pipeline)
Preload and instantiate alongside the existing converter:

```gdscript
const ModConverterDepth := preload("res://scripts/mod_converter_depth.gd")

var converter_depth: ModConverterDepth = ModConverterDepth.new()

func score_mod_manifest(manifest: Dictionary) -> Dictionary:
	return converter_depth.evaluate_manifest(manifest)
```

### 2. Converter UI Report Card
Consume the returned dictionary directly:
- Header: `report["summary_lines"][0]`
- Status / rejection banner: `report["rejected"]`, `report["rejection_reasons"]`
- Warnings list: `report["license_warnings"]`, `report["asset_warnings"]`
- Unmapped / stubbed drill-down: `report["unmapped_keys"]`, `report["stubbed_keys"]`, `report["unsupported_keys"]`
- Category bars: `report["per_category"][category]["score"]`

### 3. `godot/scripts/main.gd` (`sys_selftest` only — Gord to wire)
Add to the existing `sys_selftest` runner:

```gdscript
const ModConverterDepth := preload("res://scripts/mod_converter_depth.gd")
# Inside sys_selftest:
var mcd_failures: Array = ModConverterDepth.selftest()
if not mcd_failures.is_empty():
	failures.append_array(mcd_failures)
```

## Honest Cuts (Out of Scope for This Patch)
- No `.jar` zip parser or filesystem reader (kept strictly hermetic for sandbox/unit verification).
- No live Godot UI scene (`.tscn`) yet — emits structured dicts ready for UI binding.
- No automatic signal-wire (`rune_conduit`) or sigil-imbuing runtime implementations (mapped as `stub`).
- Runtime verified via Python static checks only because `godot`/`godot4` binaries are not installed in this VM.
