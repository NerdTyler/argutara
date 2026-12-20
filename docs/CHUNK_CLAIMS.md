# Chunk claims

Tyler ruling 2026-12-20: chunk claims (plugin design) over radius.
Argutara is the standalone version of the Argutus plugins, so land
claims follow the factions plugin spec (`docs/PLUGIN_SCOPE.md`):

- One `/claim create` claims the 16×16 chunk you stand in. Enclaves
  allowed (no contiguity rule, plugin 1.6.3).
- First chunk of a faction (or owner, factionless) is the free home
  chunk. Later chunks cost **50**, paid to a named recipient
  (`realm:upkeep` in the live hook) — no recipient or short balance,
  no claim; money is never burned.
- Cap **10 + 5/member** with government modifiers (monarchy +20%,
  republic +10, warband half, anarchist +3/member, feudal +15/lord).
  Math single-sourced in `godot/scripts/claim_expansion.gd`.
- Daily upkeep progressive by sprawl: chunks 1–20 **2/day**, 21–40
  **5/day**, 41+ **10/day**, government modifiers as in the plugin.
  Empty treasury → warning → oldest non-home chunk auto-drops after
  24h grace (anarchist 12h). No silent wipes.
- Protection is chunk-based: break/place/interact authorization,
  village site territory (chunks whose center is inside the site's
  claim radius), and the M-map overlay (one rect per chunk).
- `/claim release` releases the chunk you stand in. No refund; the
  original 50 already went to its recipient.

## Migration

Save format v2 stores chunk lists. V1 radius claims migrate on load
to every chunk their circle intersected, grandfathered past cap and
cost, home chunk = the chunk containing the old center. Overlapping
chunks keep the first record and are reported in the load result.

## Live wiring

`godot/scripts/claim_protection.gd` owns records, protection,
overlay, upkeep (`tick_upkeep`). `main.gd` `run_claim_command`
charges `systems.wallet`, resolves faction/government/member count
from `systems.factions`, and ticks upkeep on any `/claim` use.
Honest cut: upkeep also wants the 04:00 daily beat hook when that
lands in main; until then it charges on claim-command use and the
grace clock still runs from the warning.
