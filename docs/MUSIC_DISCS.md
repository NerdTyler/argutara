# Music Discs & Jukebox System (`music-discs`)

Standalone Round 5 Lane 7 module for Argutara (`godot/scripts/music_discs.gd`, `class_name MusicDiscs extends RefCounted`).

## Scope & Rules
- **Original dark-fantasy catalog:** 12 MIT-licensed disc metadata entries (`disc_id`, `title`, `composer`, `mood`, `bpm`, `duration_sec`, `biome_affinity`, `rarity`, `license`, `loop`). No bundled audio files and no copied assets or names.
- **Lossless jukebox state machine:** `insert_disc`, `eject_disc`, `play`, `pause`, `stop`, `set_volume`, `tick_playback`. Ejecting or swapping discs always returns the prior disc to `owned_discs` and never deletes it.
- **Federation sync-serializable:** Nostr `kind: 30078`, tags `[["d", "argutara-music-discs"], ["t", "argutus-fed"], ["node", node_id]]`, payload `{seq, instance, ts, type, prev, data}`, `idempotency-key`, `actor-npub`, LWW ordering `seq > ts > node_id > id`, dedup cursor cap `MAX_APPLIED_IDS := 8192`.
- **No persistence I/O:** Pure in-memory state with `to_dict()` / `from_dict()`; the host game persists serialized dictionaries.
- **Godot 4.8 `class_name` trap compliance:** Preload using a renamed constant so it never shadows `class_name MusicDiscs`.

## Usage & Preload Wiring
```gdscript
const MusicDiscsMod = preload("res://scripts/music_discs.gd")

var discs = MusicDiscsMod.new("argutara", "world_main", player_npub)
discs.grant_disc("disc_ashfall_vigil", 1)
discs.register_jukebox("jb_hearth_01", player_npub)
discs.insert_disc("jb_hearth_01", "disc_ashfall_vigil", Time.get_unix_time_from_system())
discs.play("jb_hearth_01", Time.get_unix_time_from_system())
```

## Public API
- **Catalog:** `get_catalog()`, `get_disc(disc_id)`, `has_disc(disc_id)`, `register_disc(disc)` (enforces `license == "MIT"`).
- **Inventory:** `grant_disc(disc_id, count)`, `get_owned_count(disc_id)`, `total_disc_count(disc_id)`.
- **Jukebox:** `register_jukebox(jukebox_id, owner_npub)`, `get_jukebox(jukebox_id)`, `insert_disc(...)`, `eject_disc(...)`, `play(...)`, `pause(...)`, `stop(...)`, `set_volume(...)`, `tick_playback(delta_sec, jukebox_id)`.
- **Relay Sync:** `export_disc_event(...)`, `import_disc_event(event)`.
- **UI & Serialization:** `get_ui_snapshot(jukebox_id)`, `to_dict()`, `from_dict(data)`, `static func selftest() -> Array`.

## Default Catalog (12 Discs)
| `disc_id` | Title | Composer | Mood | BPM | Duration (s) | Biome Affinity | Rarity |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `disc_ashfall_vigil` | Ashfall Vigil | Seren Vale | somber | 72 | 196 | `ashfall_plains` | common |
| `disc_sunken_bells` | Sunken Bells of Mireholm | Tamsin Corvus | eerie | 66 | 214 | `sunken_bog` | uncommon |
| `disc_frostbound_oath` | Frostbound Oath | Halric Stone | solemn | 80 | 208 | `frost_ridge` | uncommon |
| `disc_blackstone_echo` | Echoes Under Blackstone | Mira Halden | brooding | 68 | 242 | `blackstone_cavern` | rare |
| `disc_embered_hearth` | Embered Hearth | Bramwell Reed | warm | 88 | 174 | `timber_hamlet` | common |
| `disc_lantern_procession` | Lantern Procession | Isolde Fen | wistful | 76 | 188 | `lantern_market` | common |
| `disc_silverwood_hymn` | Silverwood Hymn | Oren Ash | tranquil | 62 | 226 | `silverwood_grove` | uncommon |
| `disc_saltwind_lament` | Saltwind Lament | Celia Thorn | melancholic | 74 | 205 | `basalt_coast` | common |
| `disc_duskwood_hollow` | Duskwood Hollow | Kaelen Rook | mysterious | 84 | 198 | `duskwood_forest` | rare |
| `disc_gale_citadel` | Gale Over the Viaduct | Daria Moor | stirring | 104 | 190 | `ancient_viaduct` | rare |
| `disc_silent_reliquary` | Silent Reliquary | Vespera Crowe | sacred | 58 | 260 | `old_ossuary` | relic |
| `disc_cinder_star` | Cinder Star Nocturne | Gareth Low | reflective | 70 | 232 | `high_plateau` | relic |

## Recommended Wiring Points (No Edits to `main.gd` in This Patch)
1. Instantiate `MusicDiscsMod` in the audio/world manager and advance with `tick_playback(delta)`.
2. Route loot/vendor rewards to `grant_disc(disc_id, 1)`.
3. Route jukebox interact controls (KBM `G` drop key parity, controller, touch, VR) to `insert_disc` / `eject_disc` / `play` / `pause` / `stop`.
4. Bind `get_ui_snapshot(jukebox_id)` to the jukebox panel UI.
5. Publish/consume `kind: 30078` events via the federation relay adapter.
6. Persist `to_dict()` / `from_dict()` inside world save snapshots.

## Self-Test
`MusicDiscsMod.selftest()` loads `"res://scripts/music_discs.gd"` dynamically with untyped variables (no `MusicDiscs.new()` call) and returns an empty `Array` on success.
