# Werewolf form

Tyler's custom werewolf transformation model (`godot/scripts/werewolf_model.gd`).

- Original dark-fantasy bipedal wolf built from smooth primitives
  only (capsules, spheres, tapered cylinders — no boxes):
  digitigrade legs, hunched heavy chest, mane ruff, spine ridge,
  long clawed arms, muzzled head with ears, fangs and glowing
  amber eyes, segmented tail, procedural fur-streak texture.
- Plugin scale: the model is built at human height and the root
  carries scale **2.0** (about 3.8 m to the ear tips).
- Skin-compatible: the coat is tinted from the player's skin
  (hair → fur/mane, torso → chest bib), so the beast still reads
  as the same character. NPC coats vary by seed.

## Morphing

`/wolf` toggles, `/wolf on|off` sets the form, `/wolf npc`
spawns an NPC werewolf nearby. The swap animates both ways
(hunch-shrink, fur-burst at the swap point, grow to scale 2.0
with overshoot; `MORPH_DURATION` 1.6 s).

Form drives the body, not just the look:

- Hitbox: human 1.8 m × 0.6 m → werewolf 3.4 m × 0.9 m.
  Transforming under a low ceiling is refused ("Not enough room
  to transform here") instead of clipping into blocks.
- Eye height 1.62 → 2.95 (sneak 1.27 → 2.45); third-person
  camera distance 4.0 → 7.5.
- Save/load: the save header carries `# form werewolf|human
  <race> <subrace>`, so saving mid-form reloads mid-form.
- Multiplayer: `player_state` carries `form`; remote avatars
  swap between the human body and the werewolf model (with walk
  pose and raised nameplate) when a peer transforms.
- NPCs: `werewolf` mob type uses the same model with walk/idle
  pose (neutral, like wolves/bears — Peaceful stays peaceful).

## Full moon (plugin rule)

A werewolf subrace in the realm is forced into wolf form from
dusk to dawn on the full moon (phase 0 of the 8-day moon cycle
the sky already shows; the world clock now persists in the
save). Unmorph and sleep are refused until dawn, guards read
the forced form as hostile and engage it (Peaceful stays
peaceful), and Emberdeep/Hollow never compel the change — the
plugins' Nether/End exemption. A low ceiling still refuses the
morph itself; the moon retries as soon as there is room, with
one warning per night. Dawn releases the form.

## Pack Howl (plugin signature active)

Sneak + use with an empty hand (keyboard/mouse, controller, or
touch Place while sneaking), or `/wolf howl`. Summons **2
wolves for 30 s, cooldown 90 s**, no resource cost. The wolves
are tamed to the caller: they follow, engage hostiles, and
despawn when the 30 s ends. In multiplayer the server owns the
summon and the per-peer cooldown; summoned wolves follow their
owner peer.

## Sound and first-person claws

Morph and howl are synthesized originals in
`godot/scripts/combat_sounds.gd` (grunt sinking into a growl
with bone cracks, timed to the 1.6 s morph; a rising harmonic
howl), positional, with subtitles. Remote peers transforming
nearby are audible too. First person shows both clawed paws in
the lower corners, coat tinted from your skin like the full
form; the right paw chops with mine/attack swings and both
sway with your stride.

QA screenshots: `docs/qa/werewolf.png` (`--shot=werewolf`),
`docs/qa/werewolf_claws.png` (`--shot=werewolf_claws`),
`docs/qa/werewolf_pack.png` (`--shot=werewolf_pack`).
Selftests: `WerewolfModel.selftest()` (model, palette, morph
curves, claw viewmodel), player-body morph both ways, and
main-level checks for hitbox/ceiling/save-header/NPC/MP avatar
swap, full-moon forcing/refusals/guard/dimension exemption,
Pack Howl summon/cooldown/despawn, and claw visibility.
