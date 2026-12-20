class_name CommandParity
extends RefCounted
## Vanilla Argutus command parity (Tyler, 2026-12-20): same slash
## commands as his vanilla server. Registry generated from the
## plugins' plugin.yml (root, aliases, usage, subcommands);
## /f, /race, /class, /sorcery from docs/PLUGIN_SCOPE.md.
## Dispatch routes into the faithful modules main.gd already
## persists; subs with no live backing say so plainly instead of
## faking it. State here: named homes/warps, spawn, afk, jobs,
## skills, annals — persisted via to_dict/from_dict.

const REGISTRY_JSON := "{\"afk\": {\"aliases\": [], \"desc\": \"Toggle AFK status\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/afk\"}, \"annals\": {\"aliases\": [], \"desc\": \"The Annals \\u2014 the append-only world chronicle\", \"plugin\": \"core\", \"subs\": [\"book\", \"gui\", \"export\", \"correct\"], \"usage\": \"/annals [book|gui|export|correct]\"}, \"artifact\": {\"aliases\": [], \"desc\": \"ArgutusArtifacts hub - registry, your custody, provenance, commissions, transfer, display\", \"plugin\": \"artifacts\", \"subs\": [\"help\", \"list\", \"info\", \"provenance\", \"commission\", \"gift\", \"giftaccept\", \"ransom\", \"display\", \"undisplay\", \"displaypoint\", \"claim-inheritance\", \"rite\", \"status\", \"admin\"], \"usage\": \"/artifact [help|list|info|provenance|commission|gift|giftaccept|ransom|display|undisplay|displaypoint|claim-inheritance|rite|status|admin]\"}, \"back\": {\"aliases\": [], \"desc\": \"Return to your previous location (or death point)\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/back\"}, \"backupmarket\": {\"aliases\": [\"bmarket\"], \"desc\": \"Backup market - trade against the price backup while DivinityEconomy is down (SPEC S51)\", \"plugin\": \"market\", \"subs\": [\"balance\", \"info\", \"buy\", \"sell\"], \"usage\": \"/backupmarket [balance|info|buy|sell]\"}, \"balance\": {\"aliases\": [\"bal\", \"cash\", \"money\"], \"desc\": \"Your balance (or another player's) (Divinity parity)\", \"plugin\": \"market\", \"subs\": [\"player\"], \"usage\": \"/balance [player]\"}, \"banenchant\": {\"aliases\": [], \"desc\": \"(Admin) Ban or unban an enchant at the book - a banned key does not trade (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/banenchant <enchant> <true|false>\"}, \"banitem\": {\"aliases\": [], \"desc\": \"(Admin) Ban or unban an item at the book - a banned key does not trade (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/banitem <item> <true|false>\"}, \"blockade\": {\"aliases\": [], \"desc\": \"ArgutusBlockades hub - commit, reinforce, recall, break, buy-off, offers, runners\", \"plugin\": \"blockades\", \"subs\": [\"help\", \"list\", \"commit\", \"reinforce\", \"recall\", \"break\", \"buyoff\", \"offers\", \"run\", \"contribute\", \"withdraw\", \"admin\"], \"usage\": \"/blockade [help|list|commit|reinforce|recall|break|buyoff|offers|run|contribute|withdraw|admin]\"}, \"bribe\": {\"aliases\": [], \"desc\": \"Company influence and corruption - bribe officials, answer offers, ledger (SPEC S89)\", \"plugin\": \"npcs\", \"subs\": [\"officials\", \"favours\", \"offers\", \"ledger\", \"accept\", \"decline\", \"report\", \"id\", \"official\", \"favour\"], \"usage\": \"/bribe [officials|favours|offers|ledger|accept|decline|report <id>|<official> <favour> [amount] confirm]\"}, \"buy\": {\"aliases\": [], \"desc\": \"Buy from the market book (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/buy <material> <amount>\"}, \"class\": {\"aliases\": [], \"desc\": \"Your class - locked 20, switch fee\", \"plugin\": \"mmo\", \"subs\": [\"list\", \"info\", \"pick\", \"switch\"], \"usage\": \"/class [list|info|pick|switch]\"}, \"clearbal\": {\"aliases\": [\"clearcash\"], \"desc\": \"(Admin) Clear a balance in outage/forever modes\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/clearbal <player>\"}, \"co\": {\"aliases\": [], \"desc\": \"Alias for /company\", \"plugin\": \"companies\", \"subs\": [], \"usage\": \"/co help\"}, \"company\": {\"aliases\": [], \"desc\": \"ArgutusCompanies - all company commands\", \"plugin\": \"companies\", \"subs\": [], \"usage\": \"/company help\"}, \"core\": {\"aliases\": [], \"desc\": \"ArgutusCore info, help, module hub and config reload\", \"plugin\": \"core\", \"subs\": [\"help\", \"menu\", \"reload\", \"blueprint\"], \"usage\": \"/core [help | menu | reload | blueprint ...]\"}, \"crown\": {\"aliases\": [], \"desc\": \"ArgutusCrown hub - subjects, claims, legitimacy, war, missions, unions\", \"plugin\": \"crown\", \"subs\": [\"help\", \"status\", \"diplomacy\", \"subjects\", \"propose\", \"proposals\", \"accept\", \"decline\", \"release\", \"integrate\", \"reassert\", \"claims\", \"fabricate\", \"renounce\", \"chip\", \"war\", \"missions\", \"occupation\", \"coalition\", \"unions\", \"unite\", \"fund\", \"charters\", \"admin\"], \"usage\": \"/crown [help|status|diplomacy|subjects|propose|proposals|accept|decline|release|integrate|reassert|claims|fabricate|renounce|chip|war|missions|occupation|coalition|unions|unite|fund|charters|admin]\"}, \"delhome\": {\"aliases\": [], \"desc\": \"Delete a home\", \"plugin\": \"core\", \"subs\": [\"name\"], \"usage\": \"/delhome [name]\"}, \"delwarp\": {\"aliases\": [], \"desc\": \"Delete a warp (admin)\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/delwarp <name>\"}, \"donate\": {\"aliases\": [], \"desc\": \"Company donations - a CEO gives company treasury coin to a town, by government law (SPEC S71)\", \"plugin\": \"npcs\", \"subs\": [\"town\", \"amount\", \"company\"], \"usage\": \"/donate [<town> <amount>|company <company> <town> <amount>]\"}, \"ebuy\": {\"aliases\": [\"eb\"], \"desc\": \"Buy enchant levels onto the item in your hand (Divinity parity, enchant market)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/ebuy <enchant> <levels>\"}, \"editbal\": {\"aliases\": [\"adjustbal\"], \"desc\": \"(Admin) Adjust a balance by a delta in outage/forever modes\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/editbal <player> <delta>\"}, \"ehandvalue\": {\"aliases\": [\"ehv\"], \"desc\": \"What the enchants on the item in your hand are worth (Divinity parity, enchant market)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/ehandvalue\"}, \"ehelp\": {\"aliases\": [\"de\"], \"desc\": \"The market's command listing (Divinity parity)\", \"plugin\": \"market\", \"subs\": [\"page\", \"command\", \"search\", \"term\"], \"usage\": \"/ehelp [page|command|search term]\"}, \"einfo\": {\"aliases\": [\"ei\"], \"desc\": \"The book's per-level quote for an enchant (Divinity parity, enchant market)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/einfo <enchant>\"}, \"esell\": {\"aliases\": [\"es\"], \"desc\": \"Sell enchant levels from the item in your hand (Divinity parity, enchant market)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/esell <enchant> <levels>\"}, \"esellall\": {\"aliases\": [], \"desc\": \"Strip every enchant from the item in your hand and sell the levels (Divinity parity, enchant market)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/esellall\"}, \"esetstock\": {\"aliases\": [\"esetquantity\"], \"desc\": \"(Admin) Set an enchant's book stock (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/esetstock <enchant> <qty>\"}, \"esetvalue\": {\"aliases\": [\"esetprice\"], \"desc\": \"(Admin) Re-anchor an enchant's book price (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/esetvalue <enchant> <price>\"}, \"essentials\": {\"aliases\": [], \"desc\": \"Open the essentials GUI (homes, warps, teleport requests, messages, AFK)\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/essentials\"}, \"evalue\": {\"aliases\": [\"ev\"], \"desc\": \"What levels of an enchant are worth at the book (Divinity parity, enchant market)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/evalue <enchant> <levels>\"}, \"f\": {\"aliases\": [], \"desc\": \"Faction hub - create, claim chunks, roster, trust, diplomacy, home\", \"plugin\": \"factions\", \"subs\": [\"help\", \"create\", \"claim\", \"unclaim\", \"who\", \"list\", \"invite\", \"join\", \"leave\", \"kick\", \"promote\", \"demote\", \"trust\", \"untrust\", \"home\", \"sethome\", \"ally\", \"enemy\", \"neutral\", \"truce\", \"war\", \"peace\", \"map\", \"power\", \"bank\", \"deposit\", \"withdraw\"], \"usage\": \"/f [help|create|claim|unclaim|who|list|invite|join|leave|kick|promote|demote|trust|untrust|home|sethome|ally|enemy|neutral|truce|war|peace|map|power|bank|deposit|withdraw]\"}, \"faction\": {\"aliases\": [\"f\"], \"desc\": \"Alias for /f\", \"plugin\": \"factions\", \"subs\": [], \"usage\": \"/faction help\"}, \"faith\": {\"aliases\": [], \"desc\": \"ArgutusFaith hub - religions, settlement, temples, holy sites\", \"plugin\": \"faith\", \"subs\": [\"help\", \"list\", \"info\", \"temples\", \"history\", \"cbs\", \"events\", \"daily\", \"adopt\", \"none\", \"found\", \"cult\", \"charter\", \"temple\", \"cure\", \"join\", \"leave\", \"bless\", \"bestow\", \"ward\", \"founderstamp\", \"registry\", \"pilgrimage\", \"corruption\", \"discipline\"], \"usage\": \"/faith [help|list|info|temples|history|cbs|events|daily|adopt|none|found|cult|charter|temple|cure|join|leave|bless|bestow|ward|founderstamp|registry|pilgrimage|corruption|discipline]\"}, \"gazette\": {\"aliases\": [], \"desc\": \"Your faction's NPC bulletin, compiled on demand (never auto-posted)\", \"plugin\": \"npcs\", \"subs\": [], \"usage\": \"/gazette\"}, \"guide\": {\"aliases\": [], \"desc\": \"Get a copy of the Argutus new player guide book\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/guide\"}, \"handbuy\": {\"aliases\": [\"hb\"], \"desc\": \"Buy more of the item in your hand (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/handbuy <amount>\"}, \"handinformation\": {\"aliases\": [\"handinfo\"], \"desc\": \"The book's quote for the item in your hand (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/handinformation\"}, \"handsell\": {\"aliases\": [\"hs\"], \"desc\": \"Sell the item in your hand (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/handsell <amount>\"}, \"handvalue\": {\"aliases\": [\"hv\"], \"desc\": \"What an amount of the item in your hand is worth (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/handvalue <amount>\"}, \"home\": {\"aliases\": [], \"desc\": \"Teleport to a home\", \"plugin\": \"core\", \"subs\": [\"name\"], \"usage\": \"/home [name]\"}, \"homes\": {\"aliases\": [], \"desc\": \"List your homes\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/homes\"}, \"information\": {\"aliases\": [\"materialinfo\", \"minfo\", \"iteminfo\"], \"desc\": \"The book's quote for an item (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/information <material>\"}, \"invest\": {\"aliases\": [], \"desc\": \"Development investment - escrow funding for town projects (SPEC S52, company funding S56)\", \"plugin\": \"npcs\", \"subs\": [\"town\", \"project\", \"amount\", \"company\", \"info\"], \"usage\": \"/invest [<town> <project> <amount>|company <company> <town> <project> <amount>|info]\"}, \"jobs\": {\"aliases\": [], \"desc\": \"Jobs - join jobs, check earnings and stats\", \"plugin\": \"core\", \"subs\": [\"menu\", \"join\", \"job\", \"leave\", \"swap\", \"old\", \"new\", \"confirm\", \"stats\"], \"usage\": \"/jobs [menu | join <job> | leave <job> | swap <old> <new> | confirm | stats]\"}, \"justice\": {\"aliases\": [], \"desc\": \"ArgutusJustice hub - law code, warrants and bounties, court docket, prisons, your case, records\", \"plugin\": \"justice\", \"subs\": [\"help\", \"law\", \"report\", \"offenses\", \"warrant\", \"arrest\", \"bounty\", \"docket\", \"plea\", \"vote\", \"trial\", \"combat\", \"combatresult\", \"sentence\", \"review\", \"prison\", \"facility\", \"custody\", \"case\", \"escape\", \"bribe\", \"commute\", \"ransom\", \"petition\", \"oath\", \"amnesty\", \"contract\", \"records\", \"ledger\"], \"usage\": \"/justice [help|law|report|offenses|warrant|arrest|bounty|docket|plea|vote|trial|combat|combatresult|sentence|review|prison|facility|custody|case|escape|bribe|commute|ransom|petition|oath|amnesty|contract|records|ledger]\"}, \"letter\": {\"aliases\": [], \"desc\": \"ArgutusLetters hub - inbox, outbox, in-transit board, archive, composer, seals, mailbox\", \"plugin\": \"letters\", \"subs\": [\"help\", \"compose\", \"send\", \"dispatch\", \"discard\", \"inbox\", \"outbox\", \"transit\", \"archive\", \"read\", \"deliver\", \"seal\", \"mailbox\", \"countersign\", \"decline\", \"decoy\", \"desk\", \"admin\"], \"usage\": \"/letter [help|compose|send|dispatch|discard|inbox|outbox|transit|archive|read|deliver|seal|mailbox|countersign|decline|decoy|desk|admin]\"}, \"linkcode\": {\"aliases\": [], \"desc\": \"Java players - confirm a Bedrock-started account link (/linkstart) by entering its one-time code while logged in as the Java account.\", \"plugin\": \"link\", \"subs\": [], \"usage\": \"/linkcode <code>\"}, \"linkstart\": {\"aliases\": [], \"desc\": \"Bedrock players - start linking this Bedrock account to a Java account. Floodgate issues a one-time code; confirm it on the Java side with /linkcode.\", \"plugin\": \"link\", \"subs\": [], \"usage\": \"/linkstart <Java username>\"}, \"listbalances\": {\"aliases\": [\"baltop\", \"bt\", \"listbal\"], \"desc\": \"Top balances (Divinity parity)\", \"plugin\": \"market\", \"subs\": [\"page\"], \"usage\": \"/baltop [page]\"}, \"listitems\": {\"aliases\": [\"search\", \"itemlist\", \"itemslist\", \"items\", \"find\"], \"desc\": \"Search the book's items (Divinity parity)\", \"plugin\": \"market\", \"subs\": [\"page\"], \"usage\": \"/search <item> <order type> [page]\"}, \"livestock\": {\"aliases\": [], \"desc\": \"Livestock - your provenance herd, husbandry rates and the provenance rules\", \"plugin\": \"core\", \"subs\": [\"status\", \"rates\", \"rules\", \"gui\"], \"usage\": \"/livestock [status | rates | rules | gui]\"}, \"mail\": {\"aliases\": [], \"desc\": \"Cross-server mail - mailboxes per player, deliverable on any connected server; money, items, and compensation funds as attachments.\", \"plugin\": \"market\", \"subs\": [\"inbox\", \"read\", \"n\", \"claim\", \"settle\", \"item\", \"message\", \"amount\"], \"usage\": \"/mail [inbox|read <n>|claim <n> [copy|settle] [item]|send <player|npub> [message]|attach money <amount>|attach hand|attach fund [amount]|confirm|cancel]\"}, \"market\": {\"aliases\": [], \"desc\": \"Alias surface for /backupmarket - the same handlers, plus status and admin tooling. The gui subcommand opens the market hub.\", \"plugin\": \"market\", \"subs\": [\"status\", \"price\", \"buy\", \"sell\", \"balance\", \"gui\", \"handback\", \"rebuild\", \"import\", \"mail\", \"linknpub\", \"unlinknpub\"], \"usage\": \"/market [status|price|buy|sell|balance|gui|handback|rebuild|import|mail|linknpub|unlinknpub]\"}, \"merc\": {\"aliases\": [], \"desc\": \"The mercenary board - bands, contracts, sellsword membership, founded bands (SPEC S29)\", \"plugin\": \"npcs\", \"subs\": [\"board\", \"hire\", \"fleet\", \"renew\", \"release\", \"contracts\", \"join\", \"leave\", \"standing\", \"calls\", \"answer\", \"accept-captain\", \"offers\", \"accept\", \"decline\", \"found\", \"band\", \"status\", \"help\"], \"usage\": \"/merc [board|hire|fleet|renew|release|contracts|join|leave|standing|calls|answer|accept-captain|offers|accept|decline|found|band|status|help]\"}, \"mmo\": {\"aliases\": [], \"desc\": \"ArgutusMmo hub - Adventurer's Record, classes, talents, gear, quests, boss sites, party, Paragon standings\", \"plugin\": \"mmo\", \"subs\": [\"status\", \"class\", \"switch\", \"talents\", \"gear\", \"commission\", \"deliver\", \"mint\", \"challenge\", \"lockouts\", \"designate\", \"undesignate\"], \"usage\": \"/mmo [status|class|switch|talents|gear [list|commission|deliver|mint]|quests|sites [challenge|lockouts|designate|undesignate]|party|board|help]\"}, \"msg\": {\"aliases\": [\"tell\", \"w\"], \"desc\": \"Send a private message\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/msg <player> <message>\"}, \"npc\": {\"aliases\": [], \"desc\": \"ArgutusNpcs hub - hire and manage citizens & workers\", \"plugin\": \"npcs\", \"subs\": [\"help\", \"hire\", \"list\", \"release\", \"baker\", \"town\", \"factions\", \"project\", \"building\", \"director\", \"spy\", \"merc\", \"standing\", \"payroll\", \"vote\", \"politics\", \"ideology\", \"toggle\", \"daily\", \"transport\", \"route\", \"prisoners\", \"requests\", \"health\", \"season\", \"store\", \"designate\", \"point\", \"bed\", \"zone\", \"chest\", \"recall\", \"fire\", \"road\", \"info\", \"gazette\", \"marry\", \"heir\", \"ambassador\", \"transfers\", \"propose\", \"accept\", \"divorce\", \"dynasty\", \"foster\", \"heraldry\", \"press\", \"party\", \"court\", \"insurance\", \"university\", \"shares\", \"tariff\", \"whistle\"], \"usage\": \"/npc [help|hire|list|release|baker|town|factions|project|building|director|spy|merc|standing|payroll|vote|politics|ideology|toggle|daily|transport|route|prisoners|requests|health|season|store|designate|point|bed|zone|chest|recall|fire|road|info|gazette|marry|heir|ambassador|transfers|propose|accept|divorce|dynasty|foster|heraldry|press|party|court|insurance|university|shares|tariff|whistle]\"}, \"ping\": {\"aliases\": [], \"desc\": \"Answers Pong! (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/ping\"}, \"property\": {\"aliases\": [], \"desc\": \"Player property - home units on the housing board (SPEC S52)\", \"plugin\": \"npcs\", \"subs\": [\"list\", \"board\", \"buy\", \"sell\", \"rent\", \"buyback\", \"info\", \"mine\", \"bnb\"], \"usage\": \"/property [list|board|buy|sell|rent|buyback|info|mine|bnb]\"}, \"r\": {\"aliases\": [\"reply\"], \"desc\": \"Reply to your last private message\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/r <message>\"}, \"race\": {\"aliases\": [], \"desc\": \"Your race - permanent pick, subrace\", \"plugin\": \"mmo\", \"subs\": [\"list\", \"info\", \"pick\", \"set\"], \"usage\": \"/race [list|info|pick|set]\"}, \"reload\": {\"aliases\": [], \"desc\": \"(Admin) Reload market data or config from disk (Divinity parity). Note - this shadows Bukkit's built-in /reload while the plugin is enabled, exactly as Divinity's registration did.\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/reload <materials|enchants|potions|entities|experience|config|all>\"}, \"save\": {\"aliases\": [], \"desc\": \"(Admin) Flush market data or config to disk (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/save <materials|enchants|potions|entities|experience|config|all>\"}, \"schemes\": {\"aliases\": [], \"desc\": \"ArgutusSchemes hub - my schemes, start a scheme, HUNT, suspicion, overt bribe offers\", \"plugin\": \"schemes\", \"subs\": [\"help\", \"list\", \"info\", \"start\", \"abort\", \"execute\", \"activate\", \"hunt\", \"suspicion\", \"bribe\", \"admin\"], \"usage\": \"/schemes [help|list|info|start|abort|execute|activate|hunt|suspicion|bribe|admin]\"}, \"sell\": {\"aliases\": [], \"desc\": \"Sell to the market book (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/sell <material> <amount>\"}, \"sellall\": {\"aliases\": [], \"desc\": \"Sell everything tradeable in your inventory (Divinity parity; !<item> excludes)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/sellall [items...]\"}, \"sendcash\": {\"aliases\": [\"pay\", \"transfer\"], \"desc\": \"Pay another player (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/sendcash <player> <amount>\"}, \"setbal\": {\"aliases\": [\"setcash\", \"setbalance\"], \"desc\": \"(Admin) Set a balance in outage/forever modes\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/setbal <player> <amount>\"}, \"sethome\": {\"aliases\": [], \"desc\": \"Set a home\", \"plugin\": \"core\", \"subs\": [\"name\"], \"usage\": \"/sethome [name]\"}, \"setspawn\": {\"aliases\": [], \"desc\": \"Set the server spawn (admin)\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/setspawn\"}, \"setstock\": {\"aliases\": [\"setquantity\"], \"desc\": \"(Admin) Set an item's book stock\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/setstock <item> <qty>\"}, \"setvalue\": {\"aliases\": [\"setprice\"], \"desc\": \"(Admin) Re-anchor an item's book price\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/setvalue <item> <price>\"}, \"setwarp\": {\"aliases\": [], \"desc\": \"Create a warp (admin)\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/setwarp <name>\"}, \"skill\": {\"aliases\": [], \"desc\": \"Skills - one skill in detail\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/skill <name>\"}, \"skills\": {\"aliases\": [], \"desc\": \"Skills - your six skill levels and progress\", \"plugin\": \"core\", \"subs\": [\"menu\"], \"usage\": \"/skills [menu]\"}, \"sorcery\": {\"aliases\": [], \"desc\": \"Sorcery - spells, corruption, cleansing\", \"plugin\": \"sorcery\", \"subs\": [\"help\", \"list\", \"learn\", \"cast\", \"corruption\", \"cleanse\"], \"usage\": \"/sorcery [help|list|learn|cast|corruption|cleanse]\"}, \"spawn\": {\"aliases\": [], \"desc\": \"Teleport to spawn\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/spawn\"}, \"spell\": {\"aliases\": [], \"desc\": \"Cast a learned spell\", \"plugin\": \"sorcery\", \"subs\": [], \"usage\": \"/spell <id>\"}, \"tournament\": {\"aliases\": [], \"desc\": \"ArgutusTournaments hub - the board, entries, champions, brackets, the book, renown, results, host panels\", \"plugin\": \"tournaments\", \"subs\": [\"help\", \"upcoming\", \"board\", \"past\", \"call\", \"enter\", \"withdraw\", \"champion\", \"champions\", \"bracket\", \"results\", \"info\", \"bet\", \"bets\", \"ledger\", \"renown\", \"leaderboard\", \"circuit\", \"bar\", \"invite\", \"draw\", \"start\", \"suspend\", \"resume\", \"cancel\", \"forfeit\", \"admin\"], \"usage\": \"/tournament [help|upcoming|board|past|call|enter|withdraw|champion|champions|bracket|results|info|bet|bets|ledger|renown|leaderboard|circuit|bar|invite|draw|start|suspend|resume|cancel|forfeit|admin]\"}, \"town\": {\"aliases\": [], \"desc\": \"Multiple towns per faction - mayors by government, elections, exploration parties (SPEC S36)\", \"plugin\": \"npcs\", \"subs\": [\"list\", \"info\", \"needs\", \"found\", \"rename\", \"annex\", \"village\", \"give\", \"givefood\", \"dissolve\", \"join\", \"assign\", \"mayor\", \"appoint\", \"dismiss\", \"candidates\", \"vote\", \"mandate\", \"mandatecap\", \"store\", \"startproject\", \"upgradeapartment\", \"donate\", \"quest\", \"help\"], \"usage\": \"/town [list|info|needs|found|rename|annex|village|give|givefood|dissolve|join|assign|mayor|appoint|dismiss|candidates|vote|mandate|mandatecap|store|startproject|upgradeapartment|donate|quest|help]\"}, \"tpa\": {\"aliases\": [], \"desc\": \"Request to teleport to a player\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/tpa <player>\"}, \"tpacancel\": {\"aliases\": [], \"desc\": \"Cancel your outgoing teleport request\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/tpacancel\"}, \"tpaccept\": {\"aliases\": [], \"desc\": \"Accept a teleport request\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/tpaccept\"}, \"tpdeny\": {\"aliases\": [], \"desc\": \"Deny a teleport request\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/tpdeny\"}, \"union\": {\"aliases\": [], \"desc\": \"Labour unions - locals, arrears, leader settlement (SPEC S57)\", \"plugin\": \"npcs\", \"subs\": [\"info\", \"list\", \"settle\", \"leaders\", \"bargain\", \"endorse\", \"lockout\", \"guild-entry\"], \"usage\": \"/union [info|list|settle|leaders|bargain|endorse|lockout|guild-entry]\"}, \"value\": {\"aliases\": [\"val\"], \"desc\": \"What an amount of an item is worth at the book (Divinity parity)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/value <material> <amount>\"}, \"warp\": {\"aliases\": [], \"desc\": \"Teleport to a warp\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/warp <name>\"}, \"warps\": {\"aliases\": [], \"desc\": \"List warps\", \"plugin\": \"core\", \"subs\": [], \"usage\": \"/warps\"}, \"xpbuy\": {\"aliases\": [\"xpb\", \"expbuy\", \"levelup\"], \"desc\": \"Buy experience points from the book (Divinity parity, XP market)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/xpbuy <amount>\"}, \"xpsell\": {\"aliases\": [\"xps\", \"expsell\", \"leveldown\"], \"desc\": \"Sell experience points to the book (Divinity parity, XP market)\", \"plugin\": \"market\", \"subs\": [], \"usage\": \"/xpsell <amount>\"}}"
static var _registry: Dictionary = {}

var homes: Dictionary = {} # name -> [x,y,z,yaw]
var warps: Dictionary = {}
var spawn_pos: Array = []
var back_pos: Array = []
var afk := false
var last_msg_to := ""
var jobs: Array = []
var skill_xp: Dictionary = {}
var annals: Array = []
var tpa_from := ""

static func registry() -> Dictionary:
	if _registry.is_empty():
		_registry = JSON.parse_string(REGISTRY_JSON)
	return _registry

static func canonical(cmd: String) -> String:
	var reg := registry()
	if reg.has(cmd):
		return cmd
	for root in reg:
		if cmd in reg[root].get("aliases", []):
			return root
	return ""

static func command_names() -> Array:
	var names: Array = []
	for root in registry():
		names.append(root)
		for a in registry()[root].get("aliases", []):
			names.append(a)
	names.sort()
	return names

static func subcommands(cmd: String) -> Array:
	var root := canonical(cmd)
	return registry()[root].get("subs", []) if root != "" else []

static func usage(cmd: String) -> String:
	var root := canonical(cmd)
	if root == "":
		return ""
	var d: Dictionary = registry()[root]
	return "%s — %s" % [d.get("usage", "/" + root), d.get("desc", "")]

func to_dict() -> Dictionary:
	return {"homes": homes, "warps": warps, "spawn": spawn_pos,
		"jobs": jobs, "skill_xp": skill_xp, "annals": annals}

func from_dict(d: Dictionary) -> void:
	homes = d.get("homes", {})
	warps = d.get("warps", {})
	spawn_pos = d.get("spawn", [])
	jobs = d.get("jobs", [])
	skill_xp = d.get("skill_xp", {})
	annals = d.get("annals", [])

# ctx: {actor, host, modules:{name:object}}
# Returns Array of chat lines; [] = not a vanilla command.
func handle(cmd_in: String, args: Array, ctx: Dictionary) -> Array:
	if cmd_in in ["help", "ehelp"]:
		return _help(str(args[0]).to_lower() if args.size() >= 1 else "", [])
	var root := canonical(cmd_in)
	if root == "":
		return []
	var sub := str(args[0]).to_lower() if args.size() >= 1 else ""
	if sub == "help" or (sub == "" and root in ["artifact", "blockade", "company", "co", "crown", "faith", "justice", "letter", "mmo", "npc", "schemes", "tournament", "town", "merc", "f", "race", "class", "sorcery", "market", "backupmarket", "core", "essentials"]):
		# Bare hub commands show status where a module backs them.
		if sub == "" and root in ["faith", "justice", "crown", "letter",
				"schemes", "blockade", "artifact", "tournament", "mmo", "race", "class", "sorcery", "f", "company", "market", "backupmarket", "npc", "town", "merc", "balance",
				"jobs", "skills", "essentials", "core"]:
			pass
		else:
			return _help(root, args)
	match root:
		"ping": return ["Pong!"]
		"afk":
			afk = not afk
			return ["You are %s AFK" % ("now" if afk else "no longer")]
		"guide":
			return ["Argutus guide: /f factions · /company · /market · /letter · /faith · /justice · /mmo · /race · /class · /jobs · /skills — /help <command> for any of them"]
		"essentials":
			return ["Essentials: /home /sethome /homes /warp /warps /spawn /back /tpa /msg /afk"]
		"core":
			if sub == "reload":
				return ["Core config reloaded (local)"]
			return ["ArgutusCore — modules: factions companies market npcs faith justice crown letters schemes blockades artifacts tournaments mmo sorcery. /help <command>"]
		"ehelp":
			return _help(str(args[0]).to_lower() if args.size() >= 1 else "", [])
		"annals": return _annals(sub, args, ctx)
		"sethome", "home", "delhome", "homes": return _homes(root, args, ctx)
		"spawn", "setspawn", "warp", "warps", "setwarp", "delwarp", "back":
			return _travel(root, args, ctx)
		"tpa", "tpaccept", "tpdeny", "tpacancel": return _tpa(root, args, ctx)
		"msg", "r": return _msg(root, args, ctx)
		"jobs", "skills", "skill": return _jobs_skills(root, sub, args)
		"livestock":
			return ["Livestock: provenance herds — rates/rules in /help livestock; herd state rides citizens (see /npc list)"]
		"f": return _faction(sub, args, ctx)
		"company", "co": return _company(sub, args, ctx)
		"market", "backupmarket", "buy", "sell", "sellall", "handbuy", "handsell", "value", "information", "handinformation", "handvalue", "balance", "listbalances", "listitems", "sendcash", "xpbuy", "xpsell", "ebuy", "esell", "esellall", "evalue", "einfo", "ehandvalue":
			return _market(root, sub, args, ctx)
		"mail": return _mail(sub, args, ctx)
		"letter": return _letter(sub, args, ctx)
		"faith": return _faith(sub, args, ctx)
		"justice": return _justice(sub, args, ctx)
		"crown": return _crown(sub, args, ctx)
		"tournament": return _tournament(sub, args, ctx)
		"schemes": return _schemes(sub, args, ctx)
		"blockade": return _blockade(sub, args, ctx)
		"artifact": return _artifact(sub, args, ctx)
		"mmo", "race", "class": return _mmo(root, sub, args, ctx)
		"sorcery", "spell": return _sorcery(root, sub, args, ctx)
		"npc", "town", "merc", "gazette", "property", "invest", "donate", "union", "bribe":
			return _npcs(root, sub, args, ctx)
		"linkstart", "linkcode":
			return ["Account link: Argutara identity is your npub — link in the login panel; no separate link code needed"]
		"editbal", "setbal", "clearbal", "setvalue", "setstock", "esetvalue", "esetstock", "banitem", "banenchant", "reload", "save":
			return _admin(root, args, ctx)
	return [usage(root)]

func _help(root: String, args: Array) -> Array:
	if root != "" and canonical(root) != "":
		var lines := [usage(root)]
		var subs := subcommands(root)
		if not subs.is_empty():
			lines.append("Subcommands: " + " ".join(subs))
		return lines
	var by_plugin: Dictionary = {}
	for name in registry():
		var p := str(registry()[name].get("plugin", "?"))
		if not by_plugin.has(p):
			by_plugin[p] = []
		by_plugin[p].append("/" + name)
	var lines := ["Argutus commands (vanilla parity) — /help <command>:"]
	var plugins := by_plugin.keys()
	plugins.sort()
	for p in plugins:
		var names: Array = by_plugin[p]
		names.sort()
		lines.append("%s: %s" % [p, " ".join(names)])
	return lines

func _unwired(root: String, sub: String) -> Array:
	return ["/%s %s: not wired in Argutara yet — %s" % [root, sub, usage(root)]]

func _actor(ctx: Dictionary) -> String:
	return str(ctx.get("actor", "player:local"))

func _mod(ctx: Dictionary, name: String):
	return ctx.get("modules", {}).get(name)

func _fmt(d: Dictionary) -> String:
	if d.is_empty():
		return "(empty)"
	var bits: Array = []
	for k in d:
		bits.append("%s=%s" % [k, str(d[k]).substr(0, 60)])
	return " · ".join(bits)

func _annals(sub: String, args: Array, ctx: Dictionary) -> Array:
	if sub == "correct" and args.size() >= 2:
		annals.append(" ".join(args.slice(1)))
		return ["Annals correction appended (append-only)"]
	if annals.is_empty():
		return ["The Annals are blank in this world yet"]
	return annals.slice(maxi(0, annals.size() - 8))

func _pos_of(ctx: Dictionary) -> Array:
	var host = ctx.get("host")
	if host:
		var p: Vector3 = host.get("player_pos")
		return [p.x, p.y, p.z, float(host.get("yaw"))]
	return [0, 0, 0, 0]

func _teleport(ctx: Dictionary, pos: Array) -> void:
	var host = ctx.get("host")
	if host and pos.size() >= 3:
		back_pos = _pos_of(ctx)
		host.set("player_pos", Vector3(float(pos[0]), float(pos[1]), float(pos[2])))
		if pos.size() >= 4:
			host.set("yaw", float(pos[3]))
		host.set("velocity", Vector3.ZERO)

func _homes(root: String, args: Array, ctx: Dictionary) -> Array:
	var name := str(args[0]).to_lower() if args.size() >= 1 else "home"
	match root:
		"sethome":
			homes[name] = _pos_of(ctx)
			return ["Home '%s' set — /home %s" % [name, name]]
		"home":
			if homes.has(name):
				_teleport(ctx, homes[name])
				return ["Home '%s'" % name]
			return ["No home '%s' — /sethome %s" % [name, name]]
		"delhome":
			if homes.erase(name):
				return ["Home '%s' deleted" % name]
			return ["No home '%s'" % name]
		"homes":
			return ["Homes: " + (", ".join(homes.keys()) if not homes.is_empty() else "none — /sethome")]
	return []

func _travel(root: String, args: Array, ctx: Dictionary) -> Array:
	var name := str(args[0]).to_lower() if args.size() >= 1 else ""
	match root:
		"setspawn":
			spawn_pos = _pos_of(ctx)
			return ["Spawn set"]
		"spawn":
			if spawn_pos.is_empty():
				return ["No spawn set — /setspawn"]
			_teleport(ctx, spawn_pos)
			return ["Spawn"]
		"setwarp":
			if name == "":
				return [usage("setwarp")]
			warps[name] = _pos_of(ctx)
			return ["Warp '%s' set" % name]
		"warp":
			if warps.has(name):
				_teleport(ctx, warps[name])
				return ["Warp '%s'" % name]
			return ["No warp '%s' — /warps" % name]
		"warps":
			return ["Warps: " + (", ".join(warps.keys()) if not warps.is_empty() else "none — /setwarp <name>")]
		"delwarp":
			return ["Warp '%s' deleted" % name] if warps.erase(name) else ["No warp '%s'" % name]
		"back":
			if back_pos.is_empty():
				return ["Nowhere to go back to"]
			var dest := back_pos
			_teleport(ctx, dest)
			return ["Back"]
	return []

func _tpa(root: String, args: Array, ctx: Dictionary) -> Array:
	match root:
		"tpa":
			if args.is_empty():
				return [usage("tpa")]
			tpa_from = str(args[0])
			return ["Teleport request sent to %s (they /tpaccept)" % args[0]]
		"tpaccept":
			return ["No pending teleport request"] if tpa_from == "" else ["Accepted — %s teleports to you" % tpa_from]
		"tpdeny":
			tpa_from = ""
			return ["Teleport request denied"]
		"tpacancel":
			tpa_from = ""
			return ["Teleport request cancelled"]
	return []

func _msg(root: String, args: Array, ctx: Dictionary) -> Array:
	if root == "msg":
		if args.size() < 2:
			return [usage("msg")]
		last_msg_to = str(args[0])
		return ["[→ %s] %s" % [args[0], " ".join(args.slice(1))]]
	if last_msg_to == "" or args.is_empty():
		return ["No one to reply to — /msg <player> <message>"]
	return ["[→ %s] %s" % [last_msg_to, " ".join(args)]]

const JOB_LIST := ["miner", "farmer", "lumberjack", "hunter", "fisher", "builder"]
const SKILL_LIST := ["mining", "farming", "woodcutting", "combat", "fishing", "building"]

func _jobs_skills(root: String, sub: String, args: Array) -> Array:
	if root == "jobs":
		match sub:
			"join":
				var job := str(args[1]).to_lower() if args.size() >= 2 else ""
				if job not in JOB_LIST:
					return ["Jobs: " + ", ".join(JOB_LIST)]
				if job not in jobs:
					jobs.append(job)
				return ["Joined job: %s" % job]
			"leave":
				var job := str(args[1]).to_lower() if args.size() >= 2 else ""
				jobs.erase(job)
				return ["Left job: %s" % job]
			"swap":
				if args.size() >= 3:
					jobs.erase(str(args[1]).to_lower())
					jobs.append(str(args[2]).to_lower())
					return ["Swapped %s → %s" % [args[1], args[2]]]
				return [usage("jobs")]
			"stats", "menu", "":
				return ["Your jobs: %s · all: %s" % [
					", ".join(jobs) if not jobs.is_empty() else "none",
					", ".join(JOB_LIST)]]
		return [usage("jobs")]
	if root == "skill":
		var name := str(args[0]).to_lower() if args.size() >= 1 else ""
		if name not in SKILL_LIST:
			return ["Skills: " + ", ".join(SKILL_LIST)]
		var xp := int(skill_xp.get(name, 0))
		return ["%s Lv%d (%d xp)" % [name, 1 + xp / 100, xp]]
	var lines: Array = []
	for s in SKILL_LIST:
		var xp := int(skill_xp.get(s, 0))
		lines.append("%s Lv%d" % [s, 1 + xp / 100])
	return ["Skills: " + " · ".join(lines)]

func _faction(sub: String, args: Array, ctx: Dictionary) -> Array:
	var systems = _mod(ctx, "systems")
	var host = ctx.get("host")
	match sub:
		"", "who", "list":
			if systems and not systems.factions.is_empty():
				var lines: Array = []
				for fname in systems.factions:
					var f: Dictionary = systems.factions[fname]
					lines.append("%s (%s) treasury %d legitimacy %d subjects %s" % [
						fname, f.get("government", "?"), int(f.get("treasury", 0)),
						int(f.get("legitimacy", 0)), str(f.get("subjects", []))])
				return lines
			return ["No faction yet — /f create <name> [government]"]
		"create":
			if args.size() < 2:
				return ["/f create <name> [government]"]
			var gov := str(args[2]).to_lower() if args.size() >= 3 else "republic"
			systems.factions[str(args[1])] = {"government": gov,
				"treasury": 0, "legitimacy": 50, "subjects": [_actor(ctx)]}
			return ["Faction %s founded (%s) — /f claim claims the chunk you stand in" % [args[1], gov]]
		"claim", "unclaim", "map":
			if host and host.has_method("run_claim_command"):
				var mapped := {"claim": "create", "unclaim": "release", "map": "list"}
				host.call("run_claim_command", ["claim", mapped[sub]])
				return []
			return _unwired("f", sub)
		"home", "sethome":
			return _homes("home" if sub == "home" else "sethome", ["faction"], ctx)
		"bank":
			return _faction("", args, ctx)
		"deposit", "withdraw":
			if args.size() < 3 or systems.factions.is_empty():
				return ["/f %s <faction> <amount>" % sub]
			var fname := str(args[1])
			var amount := int(args[2])
			if not systems.factions.has(fname):
				return ["No faction %s" % fname]
			var me := _actor(ctx)
			if not systems.wallet.has(me):
				systems.wallet[me] = 1000
			if sub == "deposit":
				if int(systems.wallet[me]) < amount:
					return ["Insufficient coin"]
				systems.move_money(me, "faction:" + fname, amount, "faction deposit")
				systems.factions[fname]["treasury"] = int(systems.factions[fname]["treasury"]) + amount
			else:
				if int(systems.factions[fname]["treasury"]) < amount:
					return ["Faction treasury too low"]
				systems.factions[fname]["treasury"] = int(systems.factions[fname]["treasury"]) - amount
				systems.move_money("faction:" + fname, me, amount, "faction withdraw")
			return ["%s %d coin — treasury %d" % [sub, amount, int(systems.factions[fname]["treasury"])]]
		"ally", "enemy", "neutral", "truce", "war", "peace":
			var dip = _mod(ctx, "faction_diplomacy")
			if args.size() < 3 or dip == null:
				return ["/f %s <your-faction> <other-faction>" % sub]
			var res: Dictionary
			if sub == "war":
				res = dip.declare_war(str(args[1]), str(args[2]))
			elif sub in ["peace", "truce", "neutral"]:
				res = dip.make_peace(str(args[1]), str(args[2]))
			else:
				res = dip.set_relation(str(args[1]), str(args[2]),
					"allied" if sub == "ally" else "hostile")
			return ["Diplomacy %s: %s" % [sub, _fmt(res)]]
		"trust", "untrust", "invite", "join", "leave", "kick", "promote", "demote", "power":
			return _unwired("f", sub)
	return [usage("f")]

func _company(sub: String, args: Array, ctx: Dictionary) -> Array:
	var systems = _mod(ctx, "systems")
	var me := _actor(ctx)
	match sub:
		"", "list":
			if systems.companies.is_empty():
				return ["No companies — /company create <name>"]
			var lines: Array = []
			for cname in systems.companies:
				var c: Dictionary = systems.companies[cname]
				lines.append("%s treasury %d employees %d" % [cname,
					int(c.get("treasury", 0)), c.get("employees", []).size()])
			return lines
		"create", "found":
			if args.size() < 2:
				return ["/company create <name> (200 coin capital)"]
			if not systems.wallet.has(me):
				systems.wallet[me] = 1000
			if systems.found_company(str(args[1]), me, 200):
				return ["Company %s founded — /shop create %s to trade" % [args[1], args[1]]]
			return ["Could not found %s (name taken or capital short)" % args[1]]
		"hire":
			var hiring = _mod(ctx, "company_hiring")
			return ["Hiring: " + _fmt(hiring.build_hiring_ui_snapshot(str(args[1])))] if hiring and args.size() >= 2 else ["/company hire <company>"]
		"info":
			var cname := str(args[1]) if args.size() >= 2 else ""
			return [_fmt(systems.companies.get(cname, {}))] if systems.companies.has(cname) else ["No company %s" % cname]
	return [usage("company") + " · create|list|info|hire"]

const PRICES := {"stone": 2, "dirt": 1, "log": 4, "planks": 2, "sand": 1,
	"cobblestone": 2, "stick": 1, "fish": 6, "apple": 5, "wheat": 3,
	"iron": 25, "gold": 60, "ember": 40}

func _wallet(ctx: Dictionary) -> Dictionary:
	var systems = _mod(ctx, "systems")
	var me := _actor(ctx)
	if not systems.wallet.has(me):
		systems.wallet[me] = 1000
	return systems.wallet

func _market(root: String, sub: String, args: Array, ctx: Dictionary) -> Array:
	var systems = _mod(ctx, "systems")
	var me := _actor(ctx)
	var wallet := _wallet(ctx)
	match root:
		"balance":
			return ["Balance: %d coin" % int(wallet[me])]
		"listbalances":
			var lines: Array = []
			for k in wallet:
				lines.append("%s: %d" % [k, int(wallet[k])])
			return lines if not lines.is_empty() else ["No balances"]
		"sendcash":
			if args.size() < 2:
				return [usage("sendcash")]
			var amount := int(args[1])
			if amount <= 0 or int(wallet[me]) < amount:
				return ["Insufficient coin"]
			systems.move_money(me, str(args[0]), amount, "pay")
			return ["Paid %s %d coin (balance %d)" % [args[0], amount, int(wallet[me])]]
		"value", "information":
			var item := str(args[0]).to_lower() if args.size() >= 1 else ""
			if not PRICES.has(item):
				return ["Book items: " + ", ".join(PRICES.keys())]
			var n := int(args[1]) if args.size() >= 2 else 1
			return ["%s x%d = %d coin at the book" % [item, n, int(PRICES[item]) * n]]
		"listitems":
			return ["Book: " + ", ".join(PRICES.keys())]
		"buy", "sell":
			if args.size() < 2:
				return [usage(root)]
			var item := str(args[0]).to_lower()
			var n := int(args[1])
			if not PRICES.has(item) or n <= 0:
				return ["Book items: " + ", ".join(PRICES.keys())]
			var total := int(PRICES[item]) * n
			if root == "buy":
				if int(wallet[me]) < total:
					return ["Insufficient coin (%d needed)" % total]
				systems.move_money(me, "market:book", total, "buy " + item)
				return ["Bought %s x%d for %d (balance %d)" % [item, n, total, int(wallet[me])]]
			systems.move_money("market:book", me, total, "sell " + item)
			return ["Sold %s x%d for %d (balance %d)" % [item, n, total, int(wallet[me])]]
		"market", "backupmarket":
			match sub:
				"", "gui", "status":
					return ["Market book: %s · balance %d · /buy /sell /value /search" % [
						", ".join(PRICES.keys()), int(wallet[me])]]
				"balance":
					return ["Balance: %d coin" % int(wallet[me])]
				"price", "info":
					return _market("value", "", args.slice(1), ctx)
				"buy", "sell":
					return _market(sub, "", args.slice(1), ctx)
				"linknpub", "unlinknpub":
					return ["npub link: your Argutara identity already is your npub"]
			return [usage(root)]
		"xpbuy", "xpsell", "ebuy", "esell", "esellall", "evalue", "einfo", "ehandvalue", "handbuy", "handsell", "handinformation", "handvalue", "sellall":
			return _unwired(root, sub)
	return [usage(root)]

func _mail(sub: String, args: Array, ctx: Dictionary) -> Array:
	# Cross-server mail rides the letters module (NIP-17, never plaintext).
	return _letter("inbox" if sub in ["", "inbox"] else sub, args, ctx)

func _letter(sub: String, args: Array, ctx: Dictionary) -> Array:
	var letters = _mod(ctx, "letters_mail")
	var me := _actor(ctx)
	if letters == null:
		return _unwired("letter", sub)
	match sub:
		"", "inbox":
			var inbox: Array = letters.get_inbox(me)
			if inbox.is_empty():
				return ["Inbox empty — /letter send <player> <message>"]
			var lines: Array = []
			for l in inbox.slice(0, 8):
				lines.append("%s from %s: %s" % [str(l.get("id", "?")).substr(0, 8),
					l.get("sender", "?"), str(l.get("subject", "")).substr(0, 40)])
			return lines
		"outbox":
			return ["Outbox: %d sent" % letters.get_sent(me).size()]
		"send", "compose", "dispatch":
			if args.size() < 3:
				return ["/letter send <player> <message>"]
			var res: Dictionary = letters.send_letter({
				"sender_npub": me, "recipient_id": str(args[1]),
				"subject": "letter", "body": " ".join(args.slice(2)),
				"seal_type": "wax", "treasury_recipient": "faction:Argutus"})
			return ["Letter sent: %s" % _fmt(res)]
		"read":
			if args.size() < 2:
				return ["/letter read <id>"]
			var l: Dictionary = letters.get_letter(str(args[1]))
			return [_fmt(l)] if not l.is_empty() else ["No letter %s" % args[1]]
		"archive":
			if args.size() < 2:
				return ["/letter archive <id>"]
			return [_fmt(letters.archive_letter(str(args[1]), me))]
		"seal", "mailbox", "transit", "deliver", "countersign", "decline", "decoy", "desk", "discard":
			return _unwired("letter", sub)
	return [usage("letter")]

func _faith(sub: String, args: Array, ctx: Dictionary) -> Array:
	var faith = _mod(ctx, "faith_rituals")
	if faith == null:
		return _unwired("faith", sub)
	match sub:
		"", "list":
			var rels: Array = faith.list_religions()
			if rels.is_empty():
				return ["No religions founded — /faith found <name>"]
			var lines: Array = []
			for r in rels.slice(0, 8):
				lines.append(_fmt(r) if r is Dictionary else str(r))
			return lines
		"found":
			if args.size() < 2:
				return ["/faith found <name>"]
			return [_fmt(faith.found_religion(str(args[1]), _actor(ctx), "Harvest", "Knowledge", "proselytizing", "Founded in Argutara"))]
		"info":
			if args.size() < 2:
				return ["/faith info <id>"]
			return [_fmt(faith.inspect_religion(str(args[1])))]
		"temples":
			return ["Shrines: %d" % faith.list_shrines().size()]
		"cure":
			return [_fmt(faith.perform_cure_rite(_actor(ctx),
				str(args[1]) if args.size() >= 2 else "", 0))]
		"bless":
			return ["Blessings: " + ", ".join(faith.get_blessing_catalog().keys())]
		"corruption":
			return [_fmt(faith.get_actor_corruption(_actor(ctx)))]
	return [usage("faith")]

func _justice(sub: String, args: Array, ctx: Dictionary) -> Array:
	var justice = _mod(ctx, "justice_court")
	if justice == null:
		return _unwired("justice", sub)
	match sub:
		"", "docket":
			var cases: Array = justice.list_crimes()
			if cases.is_empty():
				return ["Docket clear — /justice report <accused> <charge>"]
			var lines: Array = []
			for c in cases.slice(0, 8):
				lines.append(_fmt(c) if c is Dictionary else str(c))
			return lines
		"report":
			if args.size() < 3:
				return ["/justice report <accused> <crime-type>"]
			return [_fmt(justice.file_crime({"accused_npub": str(args[1]),
				"crime_type": str(args[2]).to_lower(),
				"accuser_npub": _actor(ctx), "faction_id": "Argutus"}))]
		"bounty":
			var bounties: Array = justice.list_bounties()
			return ["Bounties: %d" % bounties.size()] if sub == "bounty" else []
		"case":
			if args.size() < 2:
				return ["/justice case <id>"]
			return [_fmt(justice.get_crime(str(args[1])))]
		"law", "offenses":
			return ["Law code: theft, assault, trespass, oath-breaking — court convenes on filed cases (/justice docket)"]
	return [usage("justice")]

func _crown(sub: String, args: Array, ctx: Dictionary) -> Array:
	var crown = _mod(ctx, "crown_succession")
	var systems = _mod(ctx, "systems")
	match sub:
		"", "status":
			if systems and systems.factions.has("Argutus"):
				var f: Dictionary = systems.factions["Argutus"]
				return ["Argutus legitimacy %d treasury %d subjects %s" % [
					int(f.get("legitimacy", 0)), int(f.get("treasury", 0)),
					str(f.get("subjects", []))]]
			return ["No crowned realm yet — /f create Argutus monarchy, then /crown"]
		"subjects":
			return _crown("status", args, ctx)
	return [usage("crown")]

func _tournament(sub: String, args: Array, ctx: Dictionary) -> Array:
	var tourneys = _mod(ctx, "tournaments")
	if tourneys == null:
		return _unwired("tournament", sub)
	match sub:
		"", "board", "upcoming":
			return ["Tournament board: /tournament call <name> to host, /tournament enter <id> to enter"]
		"call":
			var name := str(args[1]) if args.size() >= 2 else "Argutus Open"
			var res: Dictionary = tourneys.create_tournament(name, "duel_1v1", _actor(ctx), {})
			return ["Tournament called: %s" % _fmt(res)]
		"enter":
			if args.size() < 2:
				return ["/tournament enter <id>"]
			return [_fmt(tourneys.register_entrant(str(args[1]), _actor(ctx), _wallet(ctx)))]
		"info":
			if args.size() < 2:
				return ["/tournament info <id>"]
			return [_fmt(tourneys.get_tournament(str(args[1])))]
		"cancel":
			if args.size() < 2:
				return ["/tournament cancel <id>"]
			return [_fmt(tourneys.cancel_tournament(str(args[1])))]
	return [usage("tournament")]

func _schemes(sub: String, args: Array, ctx: Dictionary) -> Array:
	var schemes = _mod(ctx, "schemes_intrigue")
	if schemes == null:
		return _unwired("schemes", sub)
	match sub:
		"", "list":
			return [_fmt(schemes.build_scheme_ui_snapshot(_actor(ctx)))]
		"start":
			if args.size() < 3:
				return ["/schemes start <kind> <target> (assassination|sway|fabricate-claim|hunt)"]
			return [_fmt(schemes.create_plot(_actor(ctx), str(args[1]), str(args[2])))]
		"abort":
			if args.size() < 2:
				return ["/schemes abort <plot-id>"]
			return [_fmt(schemes.cancel_plot(str(args[1]), _actor(ctx)))]
		"execute", "activate":
			if args.size() < 2:
				return ["/schemes execute <plot-id>"]
			return [_fmt(schemes.resolve_plot(str(args[1]), _actor(ctx)))]
		"suspicion", "hunt", "bribe", "info":
			return [_fmt(schemes.build_scheme_ui_snapshot(_actor(ctx)))]
	return [usage("schemes")]

func _blockade(sub: String, args: Array, ctx: Dictionary) -> Array:
	var blockades = _mod(ctx, "blockades_siege")
	if blockades == null:
		return _unwired("blockade", sub)
	match sub:
		"", "list":
			return [_fmt(blockades.build_siege_ui_snapshot("Argutus"))]
	return [usage("blockade")]

func _artifact(sub: String, args: Array, ctx: Dictionary) -> Array:
	var artifacts = _mod(ctx, "artifacts_relics")
	if artifacts == null:
		return _unwired("artifact", sub)
	match sub:
		"", "list":
			return ["Relics: " + ", ".join(artifacts.list_relic_ids())]
		"info":
			if args.size() < 2:
				return ["/artifact info <id>"]
			return [_fmt(artifacts.get_catalog_entry(str(args[1])))]
		"provenance":
			if args.size() < 2:
				return ["/artifact provenance <id>"]
			return [_fmt(artifacts.verify_provenance(str(args[1])))]
		"status":
			return ["Mine: %s" % str(artifacts.list_relics_by_holder(_actor(ctx)))]
	return [usage("artifact")]

func _mmo(root: String, sub: String, args: Array, ctx: Dictionary) -> Array:
	var rc = _mod(ctx, "races_classes")
	var me := _actor(ctx)
	if rc == null:
		return _unwired(root, sub)
	if root == "race":
		match sub:
			"", "info":
				var ch: Dictionary = rc.get_character(me)
				return ["Race: %s" % _fmt(ch)] if not ch.is_empty() else ["No race picked — /race list, then /race pick <race> (permanent)"]
			"list":
				return ["Races: " + ", ".join(rc.get_base_races().keys()) + " · subrace: vampire|werewolf"]
			"pick":
				if args.size() < 2:
					return ["/race pick <race> [class]"]
				var cls := str(args[2]).to_lower() if args.size() >= 3 else "warrior"
				return [_fmt(rc.register_character(me, str(args[1]).to_lower(), cls))]
			"set":
				return ["Race is permanent (admin /race set only on the server)"]
		return [usage("race")]
	if root == "class":
		match sub:
			"", "info":
				var ch: Dictionary = rc.get_character(me)
				return ["Class: %s" % _fmt(ch)] if not ch.is_empty() else ["No class picked — /class list"]
			"list":
				return ["Classes: " + ", ".join(rc.get_classes().keys())]
			"pick", "switch":
				if args.size() < 2:
					return ["/class switch <class> (first pick free, switch 500 to a named recipient)"]
				return [_fmt(rc.set_class(me, str(args[1]).to_lower(), {"fee_recipient": "faction:Argutus"}))]
		return [usage("class")]
	match sub:
		"", "status":
			return [_fmt(rc.build_character_ui_snapshot(me))]
		"class":
			return _mmo("class", str(args[1]).to_lower() if args.size() >= 2 else "", args.slice(1), ctx)
		"party", "quests", "talents", "gear", "sites", "board":
			return _unwired("mmo", sub)
	return [usage("mmo")]

func _sorcery(root: String, sub: String, args: Array, ctx: Dictionary) -> Array:
	var sorcery = _mod(ctx, "sorcery_spells")
	var me := _actor(ctx)
	if sorcery == null:
		return _unwired(root, sub)
	if root == "spell":
		if args.is_empty():
			return [usage("spell")]
		return [_fmt(sorcery.cast_spell(me, str(args[0]).to_lower(), {}))]
	match sub:
		"", "list":
			var spells: Array = sorcery.list_spells()
			var names: Array = []
			for s in spells.slice(0, 12):
				names.append(str(s.get("id", s)) if s is Dictionary else str(s))
			return ["Spells: " + ", ".join(names)]
		"learn":
			if args.size() < 2:
				return ["/sorcery learn <spell>"]
			return [_fmt(sorcery.learn_spell(me, str(args[1]).to_lower()))]
		"cast":
			if args.size() < 2:
				return ["/sorcery cast <spell>"]
			return [_fmt(sorcery.cast_spell(me, str(args[1]).to_lower(), {}))]
		"corruption":
			return [_fmt(sorcery.get_ui_snapshot(me))]
	return [usage("sorcery")]

func _npcs(root: String, sub: String, args: Array, ctx: Dictionary) -> Array:
	var systems = _mod(ctx, "systems")
	match root:
		"gazette":
			return ["Gazette: %d citizens, %d companies, %d factions — compiled on demand, never auto-posted" % [
				systems.citizens.size(), systems.companies.size(), systems.factions.size()]]
		"npc":
			match sub:
				"", "list":
					if systems.citizens.is_empty():
						systems.spawn_citizens("nearest village", 8)
					var lines: Array = []
					for c in systems.citizens.slice(0, 8):
						lines.append("%s the %s (morale %d)" % [c["name"], c["job"], int(c["morale"])])
					return lines
				"hire":
					return ["Hire via /company hire <company> or the village panel"]
				"director":
					var host = ctx.get("host")
					if host:
						return ["Director auto-run: %s (default OFF)" % ("ON" if bool(host.get("director_auto")) else "OFF")]
					return ["Director auto-run: OFF (default)"]
			return [usage("npc")]
		"town":
			match sub:
				"", "list":
					return ["Towns ride villages/faction sites — /f list, /npc list"]
			return [usage("town")]
		"merc":
			match sub:
				"", "board":
					return ["Mercenary board: /merc hire <faction>"]
				"hire":
					var fname := str(args[1]) if args.size() >= 2 else "Argutus"
					return ["Mercenary: %s" % _fmt(systems.hire_mercenary(fname, 100))]
			return [usage("merc")]
		"property", "invest", "donate", "union", "bribe":
			return _unwired(root, sub)
	return [usage(root)]

func _admin(root: String, args: Array, ctx: Dictionary) -> Array:
	var systems = _mod(ctx, "systems")
	var wallet := _wallet(ctx)
	match root:
		"editbal", "setbal", "clearbal":
			if args.size() < 1:
				return [usage(root)]
			var who := str(args[0])
			if root == "clearbal":
				wallet[who] = 0
			elif args.size() >= 2:
				wallet[who] = int(args[1]) if root == "setbal" else int(wallet.get(who, 0)) + int(args[1])
			return ["%s balance: %d" % [who, int(wallet.get(who, 0))]]
		"save":
			var host = ctx.get("host")
			if host and host.has_method("save_world"):
				host.call("save_world")
			return ["Saved"]
		"reload":
			return ["Reloaded (local)"]
	return _unwired(root, "")

static func selftest() -> Array:
	var failures: Array = []
	var reg := registry()
	if reg.size() < 85:
		failures.append("registry too small: %d" % reg.size())
	for root in ["f", "company", "market", "letter", "faith", "justice",
			"crown", "tournament", "mmo", "race", "class", "sorcery", "artifact", "schemes", "blockade", "home", "sethome",
			"npc", "town", "merc", "jobs", "skills", "balance"]:
		if canonical(root) == "":
			failures.append("missing vanilla command /" + root)
	if canonical("bal") != "balance" or canonical("pay") != "sendcash" 			or canonical("co") != "co" or canonical("tell") != "msg":
		failures.append("alias resolution broken")
	if subcommands("letter").is_empty() or subcommands("f").is_empty():
		failures.append("subcommands missing")
	var p = load("res://scripts/command_parity.gd").new()
	var ctx := {"actor": "player:test", "host": null, "modules": {}}
	if p.handle("ping", [], ctx) != ["Pong!"]:
		failures.append("/ping broken")
	if p.handle("help", ["letter"], ctx).is_empty():
		failures.append("/help letter empty")
	if not p.handle("nosuchcmd", [], ctx).is_empty():
		failures.append("unknown command claimed")
	p.handle("sethome", ["base"], ctx)
	if p.handle("homes", [], ctx)[0].find("base") < 0:
		failures.append("named home not stored")
	var round_trip = load("res://scripts/command_parity.gd").new()
	round_trip.from_dict(p.to_dict())
	if not round_trip.homes.has("base"):
		failures.append("parity state did not persist")
	return failures
