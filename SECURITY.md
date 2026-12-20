# Security Policy

## Supported versions

Argutara is alpha software. Only the latest published version
(see https://argutus.party/play) receives security fixes.

## Reporting a vulnerability

Do not open a public issue for security problems. Contact the
repository owner privately (GitHub security advisory on this repo,
or the maintainer contact listed on argutus.party) with:

- what you found and where (file, version, platform),
- steps to reproduce,
- impact as you understand it.

We will acknowledge, fix, and credit reporters who want credit.
Please give us a reasonable window to ship a fix before public
disclosure.

## Scope notes

- Identity is Nostr-based; an nsec is never transmitted by the game.
  Reports of any path that leaks keys are treated as critical.
- Mods run sandboxed (data packs, Lua); sandbox escapes are in scope.
- Server operators: run the dedicated server behind your own
  firewall/tunnel; never expose a home IP in public listings.
