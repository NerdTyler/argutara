# Skin & Cape Gallery (`skin-cape-gallery`)

MIT-licensed, clean-room cosmetic metadata catalog and import validator for Argutara (`godot/scripts/skin_cape_gallery.gd`, `class_name SkinCapeGallery extends RefCounted`).

- Does **not** modify `godot/scripts/main.gd`.
- **Director default:** OFF (`DIRECTOR_DEFAULT_ENABLED := false`).
- **Godot 4.8 `class_name` trap rule:** Always alias preloads as `SkinCapeGalleryMod` so the constant never shadows `class_name SkinCapeGallery`.

```gdscript
const SkinCapeGalleryMod = preload("res://scripts/skin_cape_gallery.gd")
```

## Built-in MIT Catalog (12 Metadata Records, No Binary Textures)

| ID | Name | Slot | Category | Dimensions | License |
|---|---|---|---|---|---|
| `skin_ironhearth_warden` | Ironhearth Warden Tunic | `skin` | `guild_tunic` | `64×64` | `MIT` |
| `skin_ashveil_pilgrim` | Ashveil Pilgrim Vestments | `skin` | `guild_tunic` | `64×64` | `MIT` |
| `skin_briarwatch_ranger` | Briarwatch Ranger Jerkin | `skin` | `guild_tunic` | `64×64` | `MIT` |
| `skin_hollow_scribe` | Hollow Archive Scribe Coat | `skin` | `guild_tunic` | `64×64` | `MIT` |
| `skin_saltmarsh_corsair` | Saltmarsh Corsair Greatcoat | `skin` | `guild_tunic` | `64×64` | `MIT` |
| `skin_cinder_alchemist` | Cinder-Vial Alchemist Apron | `skin` | `guild_tunic` | `64×64` | `MIT` |
| `cape_ember_shroud` | Ember Shroud Cloak | `cape` | `dark_fantasy_cloak` | `64×32` | `MIT` |
| `cape_ironhearth_tabard` | Ironhearth Bastion Tabard | `cape` | `faction_tabard` | `64×32` | `MIT` |
| `cape_nightreed_banner` | Nightreed Watch Banner | `cape` | `heraldic_banner` | `64×32` | `MIT` |
| `cape_sable_mantle` | Sable Vigil Mantle | `cape` | `dark_fantasy_cloak` | `64×32` | `MIT` |
| `cape_ochre_pennant` | Ochre Guild Pennant Cape | `cape` | `heraldic_banner` | `64×32` | `MIT` |
| `cape_verdigris_tabard` | Verdigris Order Tabard | `cape` | `faction_tabard` | `64×32` | `MIT` |

## Strict Import Validator Rules

- **Dimensions:** power-of-two integers within `16 – 512` (supports `64×32` capes and square skins up to `512×512`).
- **Payload size:** `1 – 262,144` bytes (256 KiB cap).
- **License allowlist:** `MIT`, `CC0`, `CC-BY-4.0` only.
- **Integrity hash:** valid 64-char lowercase hex `sha256` (optional `expected_sha256` exact match).
- **Executable rejection:** blocks executable extensions (`.exe`, `.dll`, `.so`, `.sh`, `.bat`, `.ps1`, `.py`, `.gd`, `.wasm`, `.apk`, etc.), disallowed MIME types, and binary/script magic prefixes (`MZ`, `ELF`, `#!`, `Mach-O`, `WASM`, `ZIP/APK`).

## Input Parity (KBM + Controller)

| Action | Keyboard / Mouse | Controller |
|---|---|---|
| Open gallery | `F8` | `View / Back + X` |
| Next / Previous item | `Right / D` / `Left / A` | `D-Pad Right` / `D-Pad Left` |
| Switch slot (`skin` / `cape`) | `Tab` | `LB / RB` |
| Preview item | `P` | `Y` |
| Equip item | `Enter / E` | `A / Cross` |
| Toggle favorite | `F` | `X` |
| Rotate preview | `Q / R` | `Right Stick` |
| Close gallery | `Escape` | `B / Circle` |

## Federation Sync Contract

- **Event kind:** `30078`
- **Tags:** `[["d", "argutara-skin-cape-gallery"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", key], ["actor-npub", npub]]`
- **Content envelope:** `{seq, instance, ts, type, prev, data}`
- **Conflict resolution:** Per-`actor_npub` Last-Writer-Wins (`seq > ts > node_id > id`)
- **Deduplication cap:** `MAX_APPLIED_IDS := 8192`
- **Signing:** Schnorr `sig` signing belongs in the Federation relay layer.

## Headless Self-Test

`SkinCapeGallery.selftest() -> Array` loads `res://scripts/skin_cape_gallery.gd` dynamically with untyped local variables to avoid the Godot 4.8 headless `class_name` trap. Returns an empty `Array` on success.
