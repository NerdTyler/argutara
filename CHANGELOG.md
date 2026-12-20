# Changelog

New builds land at https://argutus.party/play. If you turned on
auto-update, they download in the background.

## 0.23.64 (2026-12-20)

- The werewolf rules from the plugins are wired now. Under a
  full moon a werewolf is forced into wolf form from dusk to
  dawn in the realm — no unmorphing, no sleeping, and guards
  treat the beast as hostile. Emberdeep and the Hollow don't
  compel the change. Pack Howl (sneak + use with an empty hand,
  or `/wolf howl`) calls two wolves that fight beside you for
  30 seconds, on a 90-second cooldown. Transforming and howling
  have their own sounds, and first person finally shows your
  clawed paws, chopping when you mine or attack.

## 0.23.63 (2026-12-20)

- Werewolves get a proper beast: a custom smooth model (mane,
  muzzle, fangs, claws, tail, glowing amber eyes) at twice human
  scale, tinted from your skin. `/wolf` transforms you with an
  animated swap both ways; your hitbox, eye height and camera
  grow with the form, low ceilings refuse the change, saving
  mid-form reloads mid-form, and other players see you transform.
  `/wolf npc` calls one over.

## 0.23.62 (2026-12-20)

- Race roster clarified: 10 base races, with vampire and
  werewolf as mutually exclusive subraces. No missing 11th
  base race.

## 0.23.61 (2026-12-20)

- The civic systems now follow the same rules as the Argutus
  Minecraft plugins, exactly: mail is private (gift-wrapped,
  never plaintext on a relay), balances never travel in public
  federation events, wars don't end on their own, and the
  race/class/faith/scheme rosters match the plugins instead of
  earlier invented drafts.

## 0.23.46 (2026-12-20)

- Tax rates are now the same everywhere in the code: one table,
  by government type, no leftovers from earlier drafts.
- Federation keys pinned, so market prices and faction state can
  actually sync with the other Argutus servers. Verified against
  the live relay.
- Party modes (spleef, parkour, tower defense) are playable
  against NPCs, with prize pools that pay out properly — winner
  gets paid, house cut goes to a named treasury, aborted matches
  refund everyone.
- Civic systems tick with the world clock now: stall leases
  expire, treaties lapse, tournaments refund if they don't fill.
  Panels for diplomacy, court, faith, and tournaments.
- Citizen schedules drive actual villagers walking around.
  Content-pack plants grow in the world. Spanish and Chinese UI
  switching works. Tutorial tracker on the HUD. Biome ambience.
- Security fixes from the audit: unauthenticated players could
  edit a host's world; that's closed. So is a path-traversal hole
  in relay IDs. Federation imports now check signatures and an
  author list before anything is applied.

## 0.23.x (2026-12-19)

A lot landed in one day, mostly systems: claim protection,
company shops, market stalls and their panels, federation sync,
diplomacy, justice/courts, faith/rituals, tutorial quests,
advancements, structures, biome ambience, schemes, letters,
artifacts, tournaments, races/classes, weather and seasons,
blockades, crown succession, mercenaries, sorcery spells, dungeon
generator, villager trades, music discs, accessibility options,
NPC dialogue, company Director AI (opt-in, off by default),
enchanting, brewing, fishing, mounts, rune circuits, rails,
vehicles, chiseling blueprints, server browser, achievements.

Also the unglamorous stuff that matters more:

- Bed sleep, bow firing, XP earning, ore drops, and dimension
  portals actually work. Sheep need shears and regrow wool; cows
  have a milk cooldown. No more infinite anything.
- Controller menus: spatial D-pad movement, B goes back properly,
  focus starts in the right place.
- Save recovery if a world file is damaged, crash logs, a
  multiplayer soak test, background update downloads.
- Every new world used to generate the same terrain. Fixed.
  Music never played in shipped builds. Fixed. Peaceful mode
  spawns no hostiles. Controller layout and skin import follow
  the reference game.
- A bot client that plays under the same rules as a person, used
  for QA. A mod converter that grades what it can carry over.

## 0.22.x (2026-12-18)

- Renamed to Argutara; the site moved to argutus.party/play.
- Menus rebuilt to feel familiar: title, worlds, multiplayer,
  options, pause, inventory with a searchable item index.
- Real light propagation, block crack overlay, Veil Stability,
  chiseling.
- Classical background music, per-material block sounds, animals
  that make noise before they reach you.

## 0.18.0 (2026-12-18)

First public build. Voxel world, survival, texture packs, Nostr
login, Rust dedicated server, biomes, caves, ores, farming,
breeding, sorcery, mobs, villages, dungeons, machines, party
modes, rivers and oceans, block variants, relay-synced worlds,
the Argutus systems, and the Emberdeep and Hollow dimensions.
Browser version from day one.
