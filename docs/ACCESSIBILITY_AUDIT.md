# Accessibility Audit (`accessibility-audit`)

Standalone Round 5 Lane 8 module for Argutara (`godot/scripts/accessibility_audit.gd`, `class_name AccessibilityAudit extends RefCounted`).

## Scope & Rules
- **Colorblind-safe palettes:** `default`, `deuteranopia`, `protanopia`, `tritanopia`, `high_contrast`, each passing WCAG AA text contrast on background, surface, and subtitle surfaces.
- **WCAG contrast checker:** `contrast_ratio(hex_a, hex_b)`, `relative_luminance(hex_color)`, `wcag_grade(ratio)` (`AAA` >= 7.0, `AA` >= 4.5, `AA_Large` >= 3.0).
- **Remapping presets:** `kbm_standard` (`drop = G`, `cast = Q`), `kbm_left_handed`, `controller_standard`, `controller_one_hand`, `touch_minimal`.
- **Subtitle / closed-caption specs:** `speaker_tag`, `cue_class`, `priority` (0–5), `duration_sec` (0.5–30.0), `bg_opacity` (0.0–1.0), `font_scale` (0.8–1.6).
- **Settings validator:** `validate_settings(candidate)` checks palette, remap preset, font scale, background opacity, subtitle duration, screen shake scale, and WCAG AA contrast.
- **Federation sync-serializable:** Nostr `kind: 30078`, tags `[["d", "argutara-accessibility-audit"], ["t", "argutus-fed"], ["node", node_id]]`, payload `{seq, instance, ts, type, prev, data}`, `idempotency-key`, `actor-npub`, LWW `seq > ts > node_id > id`, `MAX_APPLIED_IDS := 8192`.
- **No persistence I/O:** Pure in-memory state with `to_dict()` / `from_dict()`.
- **Godot 4.8 `class_name` trap compliance:** Preload using a renamed constant so it never shadows `class_name AccessibilityAudit`.

## Usage & Preload Wiring
```gdscript
const AccessibilityAuditMod = preload("res://scripts/accessibility_audit.gd")

var a11y = AccessibilityAuditMod.new("argutara", "world_main", player_npub)
var audit = a11y.audit_palette("deuteranopia")
a11y.apply_settings({"palette": "deuteranopia", "remap_preset": "kbm_standard", "font_scale": 1.2})
var cue = a11y.make_subtitle_spec("Distant bell tolls", "Watchtower", "alert", 3, 4.0)
a11y.push_subtitle(cue)
```

## Public API
- **Palettes & WCAG:** `get_palette(palette_id)`, `audit_palette(palette_id)`, `static contrast_ratio(hex_a, hex_b)`, `static relative_luminance(hex_color)`, `static wcag_grade(ratio)`.
- **Input Presets:** `get_remap_preset(preset_id)` (`kbm_standard`, `kbm_left_handed`, `controller_standard`, `controller_one_hand`, `touch_minimal`).
- **Subtitles:** `make_subtitle_spec(text, speaker_tag, cue_class, priority, duration_sec)`, `push_subtitle(spec)`, `tick_subtitles(delta_sec)`.
- **Validation & Settings:** `validate_settings(candidate)`, `apply_settings(candidate, ts)`.
- **Relay Sync:** `export_accessibility_event(...)`, `import_accessibility_event(event)`.
- **UI & Serialization:** `get_ui_snapshot()`, `to_dict()`, `from_dict(data)`, `static func selftest() -> Array`.

## Recommended Wiring Points (No Edits to `main.gd` in This Patch)
1. Instantiate `AccessibilityAuditMod` in the settings/UI manager.
2. Bind `get_palette()` tokens to theme resources and HUD color slots.
3. Apply `get_remap_preset()` to InputMap actions (preserving KBM `drop = G` / `cast = Q` and controller/touch parity).
4. Feed audio events into `push_subtitle(make_subtitle_spec(...))` and advance with `tick_subtitles(delta)`.
5. Publish/consume `kind: 30078` profile events through the federation relay adapter.
6. Persist `to_dict()` / `from_dict()` in the user settings store.

## Self-Test
`AccessibilityAuditMod.selftest()` loads `"res://scripts/accessibility_audit.gd"` dynamically with untyped variables (no `AccessibilityAudit.new()` call) and returns an empty `Array` on success.
