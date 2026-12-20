# Contributing

Thanks for looking. Argutara is a small project — Tyler owns the
design, Gord maintains the code and cuts releases. Anyone else
contributes the normal way: branch, patch, pull request.
(AI agents: your instructions are in `AGENTS.md`.)

## Rules that aren't negotiable

- **MIT code only.** If you copy or adapt code, it has to be
  MIT-licensed, with attribution in `THIRD_PARTY_LICENSES.md`.
  Anything under another license we can study for behavior and
  then write our own version. We don't paste it in.
- **Other games are a reference, not a source.** Mechanics, menus,
  and pacing are fair to observe and imitate. Code, textures,
  sounds, and names are not.
- **Don't bump the version or publish.** Releases and the update
  feed go through the maintainer, so everyone's auto-updater
  points at builds that were actually tested.
- **Don't delete things** without asking first. If something looks
  like a duplicate, prove it at the content level and list the
  files before removing any of them.
- **Design calls already made:** infinite map, no fake distant
  scenery, controller and keyboard/mouse both first-class, drop is
  G, no creepers, money never vanishes into thin air, tax depends
  on government type, death loot goes in a grave that waits.
  Bosses belong in dungeons and arenas and arrive with the combat
  update. The reasoning is in `docs/DESIGN.md`.

## Sending a patch

Work on a branch, one topic per branch, small commits. Rebase on
`main` before asking for review. Expect comments — that's the
process working, not a rejection.

A few habits that make review painless:

- New systems go in their own file under `godot/scripts/`, with a
  `selftest()` that returns a list of failure strings (empty means
  pass) and a short note in `docs/` explaining how it hooks into
  the game. `main.gd` is big and load-bearing; if your change
  needs to touch it, keep that part small and point at it in the
  PR description.
- Say what you changed and why, in plain words.
- Say what's unfinished. "This works but the panel isn't hooked
  up yet" is a fine thing to write. Pretending otherwise isn't.

## Before you send it

- Run the selftest: `godot --headless --path godot -- --selftest`
  It has to pass, and it must never touch a real save.
- Visual change? Include a screenshot.
- Performance change? Include before/after numbers.
- Touched the core loop? Run the bot playthrough in `agent/`.

Tyler's playtest beats all of the above. If he says it feels
wrong, it feels wrong.

## Art and audio

Original work, public domain, or synthesized. Anything from
elsewhere gets a line in `THIRD_PARTY_LICENSES.md` with its source
and license. Generated assets only if the license clearly allows
MIT redistribution, with provenance noted per file.
