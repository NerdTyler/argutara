# Command parity — vanilla Argutus server → Argutara

Tyler (2026-12-20): same slash commands as the vanilla server.
Registry in `godot/scripts/command_parity.gd` generated from the
plugins' `plugin.yml` files (root, aliases, usage, subcommands);
`/f`, `/race`, `/class`, `/sorcery` from `docs/PLUGIN_SCOPE.md`
(no plugin.yml in tree). Dispatch routes into the faithful
modules main.gd already persists. `/help <command>` shows usage
+ subcommands; Tab completes roots, aliases, and subcommands.

91 root commands, 46 aliases, 403 subcommands.

| Command | Plugin | Usage |
|---|---|---|
| /afk | core | `/afk` |
| /annals | core | `/annals [book|gui|export|correct]` |
| /artifact | artifacts | `/artifact [help|list|info|provenance|commission|gift|giftaccept|ransom|display|undisplay|displaypoint|claim-inheritance|rite|status|admin]` |
| /back | core | `/back` |
| /backupmarket (/bmarket) | market | `/backupmarket [balance|info|buy|sell]` |
| /balance (/bal, /cash, /money) | market | `/balance [player]` |
| /banenchant | market | `/banenchant <enchant> <true|false>` |
| /banitem | market | `/banitem <item> <true|false>` |
| /blockade | blockades | `/blockade [help|list|commit|reinforce|recall|break|buyoff|offers|run|contribute|withdraw|admin]` |
| /bribe | npcs | `/bribe [officials|favours|offers|ledger|accept|decline|report <id>|<official> <favour> [amount] confirm]` |
| /buy | market | `/buy <material> <amount>` |
| /class | mmo | `/class [list|info|pick|switch]` |
| /clearbal (/clearcash) | market | `/clearbal <player>` |
| /co | companies | `/co help` |
| /company | companies | `/company help` |
| /core | core | `/core [help | menu | reload | blueprint ...]` |
| /crown | crown | `/crown [help|status|diplomacy|subjects|propose|proposals|accept|decline|release|integrate|reassert|claims|fabricate|renounce|chip|war|missions|occupation|coalition|unions|unite|fund|charters|admin]` |
| /delhome | core | `/delhome [name]` |
| /delwarp | core | `/delwarp <name>` |
| /donate | npcs | `/donate [<town> <amount>|company <company> <town> <amount>]` |
| /ebuy (/eb) | market | `/ebuy <enchant> <levels>` |
| /editbal (/adjustbal) | market | `/editbal <player> <delta>` |
| /ehandvalue (/ehv) | market | `/ehandvalue` |
| /ehelp (/de) | market | `/ehelp [page|command|search term]` |
| /einfo (/ei) | market | `/einfo <enchant>` |
| /esell (/es) | market | `/esell <enchant> <levels>` |
| /esellall | market | `/esellall` |
| /esetstock (/esetquantity) | market | `/esetstock <enchant> <qty>` |
| /esetvalue (/esetprice) | market | `/esetvalue <enchant> <price>` |
| /essentials | core | `/essentials` |
| /evalue (/ev) | market | `/evalue <enchant> <levels>` |
| /f | factions | `/f [help|create|claim|unclaim|who|list|invite|join|leave|kick|promote|demote|trust|untrust|home|sethome|ally|enemy|neutral|truce|war|peace|map|power|bank|deposit|withdraw]` |
| /faction (/f) | factions | `/faction help` |
| /faith | faith | `/faith [help|list|info|temples|history|cbs|events|daily|adopt|none|found|cult|charter|temple|cure|join|leave|bless|bestow|ward|founderstamp|registry|pilgrimage|corruption|discipline]` |
| /gazette | npcs | `/gazette` |
| /guide | core | `/guide` |
| /handbuy (/hb) | market | `/handbuy <amount>` |
| /handinformation (/handinfo) | market | `/handinformation` |
| /handsell (/hs) | market | `/handsell <amount>` |
| /handvalue (/hv) | market | `/handvalue <amount>` |
| /home | core | `/home [name]` |
| /homes | core | `/homes` |
| /information (/materialinfo, /minfo, /iteminfo) | market | `/information <material>` |
| /invest | npcs | `/invest [<town> <project> <amount>|company <company> <town> <project> <amount>|info]` |
| /jobs | core | `/jobs [menu | join <job> | leave <job> | swap <old> <new> | confirm | stats]` |
| /justice | justice | `/justice [help|law|report|offenses|warrant|arrest|bounty|docket|plea|vote|trial|combat|combatresult|sentence|review|prison|facility|custody|case|escape|bribe|commute|ransom|petition|oath|amnesty|contract|records|ledger]` |
| /letter | letters | `/letter [help|compose|send|dispatch|discard|inbox|outbox|transit|archive|read|deliver|seal|mailbox|countersign|decline|decoy|desk|admin]` |
| /linkcode | link | `/linkcode <code>` |
| /linkstart | link | `/linkstart <Java username>` |
| /listbalances (/baltop, /bt, /listbal) | market | `/baltop [page]` |
| /listitems (/search, /itemlist, /itemslist, /items, /find) | market | `/search <item> <order type> [page]` |
| /livestock | core | `/livestock [status | rates | rules | gui]` |
| /mail | market | `/mail [inbox|read <n>|claim <n> [copy|settle] [item]|send <player|npub> [message]|attach money <amount>|attach hand|attach fund [amount]|confirm|cancel]` |
| /market | market | `/market [status|price|buy|sell|balance|gui|handback|rebuild|import|mail|linknpub|unlinknpub]` |
| /merc | npcs | `/merc [board|hire|fleet|renew|release|contracts|join|leave|standing|calls|answer|accept-captain|offers|accept|decline|found|band|status|help]` |
| /mmo | mmo | `/mmo [status|class|switch|talents|gear [list|commission|deliver|mint]|quests|sites [challenge|lockouts|designate|undesignate]|party|board|help]` |
| /msg (/tell, /w) | core | `/msg <player> <message>` |
| /npc | npcs | `/npc [help|hire|list|release|baker|town|factions|project|building|director|spy|merc|standing|payroll|vote|politics|ideology|toggle|daily|transport|route|prisoners|requests|health|season|store|designate|point|bed|zone|chest|recall|fire|road|info|gazette|marry|heir|ambassador|transfers|propose|accept|divorce|dynasty|foster|heraldry|press|party|court|insurance|university|shares|tariff|whistle]` |
| /ping | market | `/ping` |
| /property | npcs | `/property [list|board|buy|sell|rent|buyback|info|mine|bnb]` |
| /r (/reply) | core | `/r <message>` |
| /race | mmo | `/race [list|info|pick|set]` |
| /reload | market | `/reload <materials|enchants|potions|entities|experience|config|all>` |
| /save | market | `/save <materials|enchants|potions|entities|experience|config|all>` |
| /schemes | schemes | `/schemes [help|list|info|start|abort|execute|activate|hunt|suspicion|bribe|admin]` |
| /sell | market | `/sell <material> <amount>` |
| /sellall | market | `/sellall [items...]` |
| /sendcash (/pay, /transfer) | market | `/sendcash <player> <amount>` |
| /setbal (/setcash, /setbalance) | market | `/setbal <player> <amount>` |
| /sethome | core | `/sethome [name]` |
| /setspawn | core | `/setspawn` |
| /setstock (/setquantity) | market | `/setstock <item> <qty>` |
| /setvalue (/setprice) | market | `/setvalue <item> <price>` |
| /setwarp | core | `/setwarp <name>` |
| /skill | core | `/skill <name>` |
| /skills | core | `/skills [menu]` |
| /sorcery | sorcery | `/sorcery [help|list|learn|cast|corruption|cleanse]` |
| /spawn | core | `/spawn` |
| /spell | sorcery | `/spell <id>` |
| /tournament | tournaments | `/tournament [help|upcoming|board|past|call|enter|withdraw|champion|champions|bracket|results|info|bet|bets|ledger|renown|leaderboard|circuit|bar|invite|draw|start|suspend|resume|cancel|forfeit|admin]` |
| /town | npcs | `/town [list|info|needs|found|rename|annex|village|give|givefood|dissolve|join|assign|mayor|appoint|dismiss|candidates|vote|mandate|mandatecap|store|startproject|upgradeapartment|donate|quest|help]` |
| /tpa | core | `/tpa <player>` |
| /tpacancel | core | `/tpacancel` |
| /tpaccept | core | `/tpaccept` |
| /tpdeny | core | `/tpdeny` |
| /union | npcs | `/union [info|list|settle|leaders|bargain|endorse|lockout|guild-entry]` |
| /value (/val) | market | `/value <material> <amount>` |
| /warp | core | `/warp <name>` |
| /warps | core | `/warps` |
| /xpbuy (/xpb, /expbuy, /levelup) | market | `/xpbuy <amount>` |
| /xpsell (/xps, /expsell, /leveldown) | market | `/xpsell <amount>` |

## Honest cuts

- Subs with no live backing return 'not wired in Argutara yet'
  plus usage — never a fake success. Known: property/invest/
  donate/union/bribe, XP/enchant market family, hand buy/sell,
  letter seal/mailbox/desk family, mmo party/quests/talents/
  gear/sites, faction roster/trust family, most crown/blockade
  subs beyond status/list.
- Market book prices are a local table until the federation
  price-book publishes; buy/sell move coin through the wallet
  ledger with named recipient `market:book` (no burned money).
- Jobs/skills state exists; earning hooks into gameplay are
  the Core Jobs/Skills build (fidelity map queue #4).
- `/race pick` is permanent via races_classes; class switch
  fee recipient named. Old live stubs for race/class/faith/
  justice/crown/tournament/company no longer reachable —
  parity intercept runs first.
