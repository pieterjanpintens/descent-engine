## v0.0.118 - 2027-01-02
- Editor: count the monsters on the map by label. Next to monsters_on_the_map every label has its own counter, such as undead_on_the_map or beast_on_the_map, for conditions, texts, Math effects and formulas ("when all the undead are gone"). The lists offer the labels that the monsters of your mission have; the Problems list warns when you count a label that none of them has.
- Editor: the story bot goes for the monsters an objective counts.
- The mission assistant knows the new counters.

## v0.0.117 - 2027-01-02
- New, for authors: a mission assistant (AI > Assistant, Ctrl+J). Draw the map and place the monster spawns, then type or say how the parts work together ("when the gate opens, show the crypt and spawn three wolves") and it adds the variables, actions, triggers and effects for you. Each answer is one undo step, and it changes nothing when its changes would add errors. It needs the AI help from Options > AI; speaking also needs the voice setup. It does not draw maps.
- Editor: monsters can have labels, such as Undead, Beast or Uthuk, or any you add yourself. Tick them in the monster template editor; the list of templates and the template picker of a monster can be filtered by label.
- Editor: effects that pick monsters, and triggers on a monster event, can use a label: damage every Undead, or do something when a Beast is defeated. Importing the game's monsters fills in labels.
- Fixed: the weapon part bonuses against Uthuk and dragonkind never worked, because no imported monster was marked as such. Monsters you imported earlier need those labels ticked once.
- Fixed: the menu shortcuts of both editors work again, such as Ctrl+S to save, Ctrl+O to open and Ctrl+Enter to play, and Ctrl+Z in the campaign editor.
- Editor: New asks what to do with unsaved changes first.
- Fixed: the monster properties window was cut off on the right.

## v0.0.116 - 2026-12-30
- The story chapters of a campaign now play full screen, like the encounters in missions: the text at the bottom of the screen, the answers as lines under it.
- Campaign editor: every step of a story can have its own background picture (Edit story…). Pictures travel along in a released campaign.
- Campaign editor: the story editor shows the colours and tag buttons of the campaign's own characters again.
- Editors: choosing a picture shows small pictures of the ones you chose before; one click takes it again. The dialog opens in the folder you used last, and Downloads, Pictures, Desktop and Documents are in its favorites.
- Editor: an ally is stored once in the mission. Every Add Ally effect with that name uses it, so a new portrait or other stats count everywhere; what happens when it is defeated can still differ per effect. Missions made earlier keep their copies until you press "Use this one everywhere" in the ally window.
- Editor: Mission > Allies… lists the allies and where each is used.
- Editor: replacing an encounter or story background that is used in more places asks whether to replace it there too. A picture used several times is stored only once, which makes such missions a lot smaller.
- Editor: hazard cards (water, lava, acid, spikes) may overlap: this is no longer an error and they no longer flicker. A new Layer number on a selected card decides which one is on top, higher wins; with the same number it is the one placed later.

## v0.0.115 - 2026-12-28
- An ally in the combat screen is a slowly swaying coin with its portrait, never bigger than the picture instead of blown up.
- Ally pictures are saved at up to 512 x 512 pixels (was 256 x 256). Choose the picture again to get the sharper version; old ones keep working.
- Editor: the window of an ally is wider, so its effects fit, and you can resize it.

## v0.0.114 - 2026-12-25
- Editor: effects can be copied. Every effect has a Copy button and every list of effects has Paste and Copy all, so you can reuse them in another action, trigger, objective or branch of the same mission.

## v0.0.113 - 2026-12-23
- New: allied characters. An Add Ally effect lets a named character join the party. You decide whether it can move, attack and interact, and whether monsters attack it: never, only when they cannot attack a hero, or like a hero (for an escort). The players control it.
- An ally has a small portrait next to the heroes. Drag it onto a monster or an object like a hero, or click it to see what it can do. You can give it your own picture (256 x 256 pixels is ideal).
- An ally defends with its own dice. It is defeated by one attack that reaches its health; smaller hits do nothing. What happens then is up to you.
- New effects Change Ally (for example: he can attack once he is armed) and Remove Ally. Actions of objects have a new tick, "Allies may do this too".
- Monsters can do something when their health drops below a value you choose, in % or hitpoints. It is a list: every entry has its own value, conditions and effects. Together with allies this makes a werewolf that turns back into a man when the heroes wound it.
- Fixed: effects on monsters (damage, condition, boon, target) now also reach monsters spawned just before them in the same list.
- New target rule for monsters: Nearest Anyone. The monster goes for the closest figure, whether that is a hero, an ally or another monster. Set it in the monster template, or with a Monster Target effect.
- "Self" now also works in the effects of a monster: take the monster itself off the board, change only this monster, or let an ally appear where it stood. Spawn Monsters can use the place of an object, a monster or a defeated ally the same way.

## v0.0.112 - 2026-12-22
- New and optional: the Overlord. A player can play against the heroes with a hand of cards, one per round, chosen on their own phone where nobody else can see it (same Wi-Fi, nothing to install). Or let the app play the cards. Choose it on the party screen; the default is nobody.
- Overlord cards are played face down and turned over later in the round. Regroup takes all played cards back; as the last card in the hand it lets the overlord play another card at once.
- Before the mission the overlord chooses up to 7 cards. Cards cost XP: the overlord has 7 XP plus the XP of the party, so stronger cards come within reach as the heroes grow.
- The overlord has 18 cards (five of them strong ones for more XP), among them traps, reinforcements, boons for the monsters and plagues for the heroes.
- Mission editor: Mission > Overlord deck. Choose the standard cards of a mission and write your own, with any effects. A card can belong to a leader: it joins the deck when that monster is on the board and awake, and leaves when it is gone. Cards have an XP cost and types: trap, tactical, boon, plague, elite, unique.
- Monster Boon effects can give extra defense.
- New effects: Overlord Cards (add or remove cards during the mission), Overlord Plays a Card (an extra card of a chosen type, right now) and Overlord New Hand (choose a new hand in the middle of a mission). New read-only variable overlord_available.
- Story bot: the "Overlord" setting plays the cards against the party, also in a balance test.

## v0.0.111 - 2026-12-21
- New mission effect: Encounter. A story scene in the middle of a mission, shown full screen over your own picture, with text, questions and choices. Each choice can have any effects, and can lead to another step or end the scene.
- An encounter step can change the background picture. Long texts are split over several screens, and the scene is read aloud and written to the quest log.
- Shared missions that contain an encounter picture can only be installed with this version or newer.

## v0.0.110 - 2026-12-17
- Ask Question effects no longer show voice tags such as [Chance]...[/Chance] in the question; the question is read aloud like a message, and prepared ahead with the expressive voices.

## v0.0.109 - 2026-12-17
- Dialogs and logs show who is speaking: a spoken line starts with the hero's or character's name, for players who cannot hear the voices well. Switch it off in Options > General.
- Expressive voices sound more natural: each voice is first read once with feeling, and that reading is what the voice is copied from. Lines prepared before are made again.
- Expressive voices: what you will see first is prepared first. A short "Preparing the voices" screen waits for the first lines when a mission starts or a campaign opens; it can be skipped. The rest follows by distance from the start.
- New in the campaign's Gear menu: "Prepare all voices" prepares every mission of the campaign in the background, also while you play.
- Only the sentences that contain a variable ($1) are left to be read by the normal voice; the rest of such a text is prepared ahead.
- New read-only variables active_hero and other_hero, for conditions and for $1 in texts.
- Fixed: a hero tag used as a name before a spoken line of the same hero made the narration speak in that hero's voice.

## v0.0.108 - 2026-12-16
- Mission texts: [other_hero] is a hero who is not the one who did the action, for a reply to the acting hero.
- A hero list can also hold hero numbers: [hero3/hero2/hero1] is the first of them who is playing, so a line for a third hero falls back to hero 2 or hero 1 with fewer heroes.

## v0.0.107 - 2026-12-16
- Narration (experimental): optional expressive voices (Chatterbox) that read the story with more feeling. Install them in Options > Voice. They need a fast NVIDIA graphics card and about 9 GB of disk space. Sentences are prepared in the background; until then the normal voices read.
- Options > Voice: choose what happens with lines that are not prepared yet. The normal voice can read the whole text, the normal voice can read only those lines, or they can be prepared on the spot with a short wait.
- With the expressive voices installed, players can record their own voice for a hero on the campaign setup page. The predefined voices stay available.
- Mission texts can name heroes: [Brynn/Galaden/Syrus] is the first of them who is playing, [active_hero] is the hero who did the action, and [hero1], [hero2]... are the heroes in an order given out at the start of the mission. As a pair the words are spoken in that hero's voice; on its own the tag is replaced by the hero's name.
- Write (pause) or (pause 2) in a text for a moment of silence in the narration. It is not shown.
- Fixed: a closing voice tag such as [/Name] could show as text on a page of a long message.

## v0.0.106 - 2026-12-16
- A Test's "how many successes" dialog has a Cancel button. Cancelling means the test did not happen: nothing is counted and the effects after it do not run. A prop action cancelled this way is not used up.
- A long message from a Show Message effect is split into pages with Back and Next instead of scrolling. Pages break between paragraphs or after sentences, and the dialog stays below a third of the screen height.

## v0.0.105 - 2026-12-16
- Mission editor: turning a piece keeps it in place. Square pieces turn on the spot; pieces with one even and one odd side shift half a square back and forth.
- Turning or placing a piece no longer deletes the pieces next to it, and the freeze that could follow is gone. Two props can now share a spot (a ladder on a token).
- Mission editor: File > "Import from mission…" copies pieces from another mission file, for example an older backup, back to the same place. Variables and monster groups they use come along.
- The autosave setting no longer switches itself off when the settings window is closed with its X.
- New game: the campaign cards show their frame again instead of white blocks.

## v0.0.104 - 2026-12-13
- Mission editor: a new effect, "Move Monsters". It moves monsters by a number of squares from where they stand, or to a position.
- The monster effects can pick monsters by name.
- "Ask Question" can offer your own list of options instead of Yes or No, each with its own effects. You can choose which option the story bot takes.

## v0.0.103 - 2026-12-13
- Mission editor: a trigger can react to "A monster is attacked".
- "A monster is attacked" and "A monster is defeated" triggers can be limited to a monster group, a spawn location or a monster's name. The default is any monster, so existing missions play as before.
- Unaware monsters can be closed to hero attacks until they are awake (Spawn Monsters effect > Unaware...).
- The Problems list warns about a picked group or spawn area that no longer exists, and about monsters that nothing can ever wake. The story bot follows the new rules.

## v0.0.102 - 2026-12-13
- Weapons, armor, potions and trinkets were checked against the printed cards: where a card differs from the game's own text, the card wins.
- Galaden's second weapon is now Dual Blades (it was a sword). An existing campaign has no blades for Galaden until you tick one under Starting equipment.
- Grasp of Fear is a melee weapon, and Ice Storm has a range of 3.
- Stormbound Pendant+ now helps every hero's attack, not only the attack of the hero wearing it.
- The Alchemist can't brew more of a potion than there are cards in the box.
- Armor names follow the language of the game.

## v0.0.101 - 2026-12-08
- Story bot: a monster can be marked "Story bot: kill this monster first" in its properties - the bot's heroes go for it and attack it before anything else.
- Story bot: an Ask Question effect can tell the bot which answer to give (at random, always Yes or always No), so it no longer has to guess a riddle.
- Tutorial 5 (story bot) has steps for both.

## v0.0.100 - 2026-12-06
- Story bot: it counts the monsters each Spawn Random Monsters effect brings (per game and per party size, in the report and the balance table), and the balance fixes can make reinforcements come less often, later or with a lower cap (or the opposite when a mission is too easy).
- Story bot: a long status text no longer pushes the window's Close button off the screen.

## v0.0.99 - 2026-12-06
- Story bot: after a balance test the mission editor suggests concrete fixes with an Apply button each (one undo step): extra monsters that only come for big parties, one monster fewer for small parties, Spawn Random Monsters counts and monster levels that follow the party size, and more or fewer rounds for a lose objective's round limit.

## v0.0.98 - 2026-12-06
- Story bot: the balance test also works for a campaign (campaign editor, File > Test with the story bot…): every game plays the whole campaign with one random party, and the report shows each mission's win rate per party size with advice per mission.
- Story bot: the window explains that the hero ticks are for Run, while the balance test picks random parties from all six heroes.

## v0.0.97 - 2026-12-06
- Rules: the Exposed status adds 20% damage rounded up, as in the game.
- Rules (when the app moves the monsters): a hero next to a fire, or attacking a monster next to a barricade, gets +1 success instead of +1 damage, as in the game. The successes screen says the app adds it, so do not count it yourself.
- Story bot: a balance test plays a mission with 1 to 6 heroes (random parties) and compares them: a table per party size with win rate, rounds, wounds and monsters, a verdict (too easy / fair / too hard) and advice, such as monsters that only come for bigger parties (player_count).
- Story bot: every report now shows wounds, damage taken and monsters per game, wounds per hero, and how the losses happened.
- Tutorials: a fifth tutorial, "Testing with the story bot": running the bot, reading the report, the Prefer / Avoid hints, the ai_bot variable for puzzles only people can solve, and the balance test.

## v0.0.96 - 2026-12-06
- Editors: a chapter can be turned into a side quest and back (campaign editor, at the bottom of its panel). Links and side quest settings are cleared.
- Story bot: heroes follow the current objective most of the time (new setting "Follow the objective"), fight monsters next to them, use their hero card numbers (health, movement, attack and defense die) and get bonuses from the party's XP; every 4 rounds the most hurt hero heals 3.
- Story bot: each prop action can carry a hint for the bot (Prefer / Avoid) in the Actions editor, and the new built-in variable ai_bot is true only while the bot plays, to make puzzles easier for it.
- Story bot: the report explains why a game got stuck (what the objective waits for and what could change it) and lists problems with the board, such as a Table without start squares.
- Story bot: fixed a crash and a standstill after a Table switch.

## v0.0.95 - 2026-12-05
- Editors: the Problems list now also checks the mission's logic: conditions that can never be true, undeclared or wrongly typed variables, effects writing read-only variables, $N placeholders without a variable, stages / pieces / tables nothing ever shows, events nothing fires, too many monsters for the box or the spawn area, and variables nobody uses or reads.
- Editors: the Variables dialog marks unused variables and can remove them in one step.
- Editors: a story bot (Play menu in the mission editor, File menu in the campaign editor) plays a mission or a whole campaign many times through the real rules: heroes walk the map, use props and fight with the game's dice and the basic hero cards, monsters move with the app's monster movement. The report shows how often it is won, in how many rounds, where it gets stuck and what never happens; the AI help can read the report. Runs keep the editor usable, can be cancelled or run in the background.
- Editors: the Test editor shows the chance to pass with two black dice per stat modifier (or the average number of rolls toward a total).
- Monster movement is faster.

## v0.0.94 - 2026-12-05
- Editors: Languages > "All texts…" lists every text of the mission or campaign in one place, searchable and editable. The original text is now editable in the translation window too.
- The translation window no longer grows past the screen (its Close button stays visible).
- Full screen: a new option in Options > General, or press F11 anywhere.

## v0.0.93 - 2026-12-04
- Damage Monsters can now take a percentage of each monster's current or maximum health instead of a fixed number of hitpoints (rounded down, at least 1).
- Effects play in the order they are listed: a Show Message (or a Test, question or loot popup) after a Show Stage now comes after the stage setup.

## v0.0.92 - 2026-11-30
- Lifts: a floor tile can be marked "Can lie on top of other tiles". It is then drawn lying on whatever is under it (another tile, the platform, the vault's walls) and may move there with a Move Floor Tile effect; held up by a pillar it looks like any floor tile.
- New effect Monster Boon: extra damage or extra speed for monsters until the end of the round, or healing for wounded ones. Pick which monsters and how many.
- New effect Move Object By: moves a prop, token or hazard by a number of squares and levels from where it is now.
- Pillars can stand in a square as a wall (tall-wall, medium-wall, mini-wall). They use the same copies as the pillars, block movement, and block line of sight except the smallest.
- Fixed: when the app moves the monsters, the one-time damage bonus from some defense abilities was counted twice. Moving a piece of a stage that is not revealed yet no longer makes it show up.

## v0.0.91 - 2026-11-30
- New map piece: the game's Platform & Vault. One big 9x9 piece, 2 levels high, used either way up: "platform" is a solid block you stand on, "vault" is a 7x7 room inside walls you can stand on top of. There is one of it, so a table holds one or the other.
- Figures, props and floor tiles can stand on top of it, and monster movement, line of sight, ranges and the Problems check know about it.
- To get the piece, run the "Game assets" import again (Options > Game assets); the import tool is downloaded again once for it.

## v0.0.90 - 2026-11-25
- New look for dialogs in missions and campaigns, in the style of the original game: a dark card with the game's ring-cornered frame and a soft halo, white titles, an orange subtitle and orange buttons. Messages, questions, results, confirmations, shops and the quest log, heroes, inventory and embark windows all use it.
- Clicking a chapter or side quest on the campaign map opens a quest card: title, "Main Quest" / "Side Quest" / "Story", the story, the reward and a Prepare button.
- After a mission the result card is titled "Victory!" or "Defeat.".
- Long texts in dialogs scroll instead of running off the screen; the buttons stay visible.
- Buttons are as wide as their text (at least the width of "Cancel") instead of stretching over the whole window.
- The embark weapons page covers the whole screen with the heroes in two columns, so all six fit without scrolling.
- New monster defeat effect "Monster Escapes": with a chance (and optional conditions) a defeated monster gets away - no loot, only its escape effects run, and the event "A monster escapes" fires.
- The "Time passes" step shows the game's fatigue icon.
- A monster phase without monsters pauses 2 seconds instead of 5.

## v0.0.89 - 2026-11-24
- When the app moves the monsters, the camera frames the most useful part of the map around the monster's path instead of empty table, while keeping the whole path in view.

## v0.0.88 - 2026-11-24
- When the app moves the monsters, the camera looks down on each monster's path from above, zoomed out so you keep an overview. Trees, doors and floors on other levels that block the view turn see-through until the camera moves or the monster's turn ends; the floor the path goes over stays solid.
- New mission effect "Move Floor Tile": moves a floor tile by a number of squares or levels, together with the props, figures, spawn tiles and highlight squares on it - for lifts and moving platforms.
- Fixed: moving or removing a floor tile with an effect during play no longer loses the floors of stages that were not revealed yet.

## v0.0.87 - 2026-11-23
- A monster's turn has its own screen like the original game: its picture, its name, a panel in the colour of its chip with the target, what it does and its speed, range and damage, and Interrupt / Continue buttons.
- When the app moves the monsters, the camera glides from monster to monster with the path shown next to the turn panel, and goes back to where it was afterwards.
- Zooming in on the monster view swings the camera down until you look the monsters in the face.
- The combat screen shows damage types and weaknesses in the game's diamonds.
- The monster cards on the side of the map are a bit smaller.
- The Heroes / feats screen in a mission covers the whole screen.

## v0.0.86 - 2026-11-23
- The monster view looks like the original game: each monster has the game's nameplate (level, name, health bar with a heart and a shield, a diamond per weakness), a warm glow under its base, a lit area with the map's shadow edge and fog, and a steeper camera.
- Zooming in on the monsters swings the camera down until you look them in the face.
- The combat screen shows damage types and weaknesses in the same diamonds.
- Rule icons in texts: the game's icons (success, surge, damage, fatigue, actions, health dial, advantage) appear in rule texts, and authors can write [health dial], [actions] and the like in their own texts. The narrator reads them as words.
- Monster tactics fill in their numbers correctly, and a template's tactic can be given the number the game data leaves out.
- The table setup sheet only shows the space the whole map needs, not the map itself; the monster cards only show over the map.

## v0.0.85 - 2026-11-22
- When the app moves the monsters, a monster that steps next to a hero is stopped there (impeded), as the rules say. It still attacks if it has an action left. Flying monsters and the Wight's Blade Sweep are not stopped.
- New mission effects: put a condition on all or some monsters ("ring the bell: 4 monsters become Enfeebled"), deal damage to all or some random monsters, and make monsters go for a chosen hero or target rule ("the wolves go for Brynn"). Each can be limited to a monster group, a spawn area or a monster type.
- The app has its own icon now.

## v0.0.84 - 2026-11-18
- Mission editor: the Play menu has a new switch, "The app moves the monsters", to test a mission with monster movement (also with Fast start: monsters get their tokens when they spawn).

## v0.0.83 - 2026-11-18
- The mission editor can show your real table around the map (View > Table Area): pick a Large (175 x 95 cm), Medium (120 x 90 cm), Small (120 x 75 cm) or your own table size in File > Settings. The outline turns red when the map does not fit, and a label gives both sizes in cm.
- Before a mission starts, the party screen tells you how much table you need and which table size it fits on.
- Tile 19 can now only be placed once, like every other tile.

## v0.0.82 - 2026-11-17
- Line of sight now follows the game's rules: heights don't matter (look at the map as if every tile were on one level), a line may not leave the map, and only doors, trees, bookshelves, the dragon arch and head and an archway's two pillars block it. Pillars, statues, bells, shrines, fences, furniture, stairs and bridges no longer block.
- Statues have spaces you can stand on, like the real pieces: figures, tokens and monster spawns may be placed on their ledges, and when the app moves the monsters they climb them like steps.
- Monsters may move diagonally between two squares with terrain in them, as the game allows.
- The Problems list accepts props and figures on underlays, and a door on the top of a stair or on a bridge (it also blocks the way there when the app moves the monsters).

## v0.0.81 - 2026-11-17
- A bridge now works like two stairs placed against each other: figures walk and stand on all six squares, monsters cross it when the app moves them, tokens stand on the bridge itself, and line of sight and range count across it. A hazard under the bridge does not affect figures on it.
- The mission editor's Problems list no longer calls a correctly built bridge floating: only the outermost square at each end has to rest on floor, so a bridge can cross a gap of up to 4 squares (this also removes the "separate floor groups" error it caused). Tokens and monster spawns on top of a bridge are fine.
- The Problems list warns when a pillar touches the corner of a floor tile: tiles only have cut-outs for pillars along their edges. Pillars in existing missions were moved off tile corners where possible.

## v0.0.80 - 2026-11-17
- Pillars now stand where four squares meet, like the real pieces (the floor tiles have small cut-outs at their corners for them): in the mission editor a pillar snaps to the nearest square corner and moves in whole squares. Existing missions were updated once - please check pillars that stand on the edge of a raised floor.
- When the app moves the monsters, tactics move the monster too: the Harbinger's Prey on the Weak leaps next to the hero with the most fatigue (the app asks who that is), and the Mercenary's Thrust pushes its target back. Flying monsters (Fae, Harbinger Vanguard) fly over terrain, height differences and hazards.

## v0.0.79 - 2026-11-17
- When the app moves the monsters: defense abilities that shift a monster now move it on the map too - the bandit's Smokebomb (2 away from the hero), Shadowstep (3 away), Sound the Alarm, the wolves' shift toward the hero (and whether the wolf now stands next to the hero), and the shifting bosses. The attack result says who moved; move the figures to their tokens.
- Drag a hero onto a monster's token on the map to attack it.
- Monsters no longer all go for the nearest hero: without a target rule in their template they pick at random among the heroes they can attack this turn. Give a template the Nearest or Focus rule to make it gang up.
- Water now follows the game's rule: the extra movement point is paid to move out of a water space.

## v0.0.78 - 2026-11-17
- New way to play a campaign: **the app moves the monsters**. Switch it on when you start a campaign (setup page, "Monster movement") or before any campaign mission (embark screen). Every hero and monster gets a token on the map; before each monster phase you drag the hero tokens to where the figures stand, and the app works out each monster's turn: it picks its target, shows the way it walks as a dotted orange line with a moving arrow and the square where it stops, and tells you whom it attacks. Monsters walk around holes, take stairs and ladders, avoid spikes, poison and embers unless there is no other way, ranged monsters keep their distance, large monsters need room for their whole base, and a figure next to a fire hits harder while one next to a barricade takes more damage. Confused monsters do their confused action by themselves (retreat, wander, head for a gate, tree or pillar, lash out at another monster...). Off (the default) the game plays as before.
- Tokens on a stair stand on the step, and clicking a step picks it - also in the line-of-sight tool, whose numbers now sit on the steps.
- Translations of the newest texts in all languages.

## v0.0.77 - 2026-11-15
- The **Loot** effect can hand out **random recipes**: in its Loot window set how many (a number or a formula, blank = none), the kind (All / Weapon / Weapon part / Armor / Consumable / Trinket), the chance per tier, a gold value band and how strongly the draw leans toward what the party can use ("Fit to the party"). It takes the campaign's inventory into account: never a recipe the party already has or has nothing left to make, never one already found earlier in the mission, and - when fitting is on - upgrades of owned cards, the weapon types of the heroes in play and recipes whose materials the party already holds come up more often. When nothing is left to draw the chest gives some gold instead (can be switched off).
- Fixed: the Loot window of a macro (Mission > Macros…) crashed because there was no mission, and a macro whose loot only had random recipes said "Fill in loot first" and could not be applied.

## v0.0.76 - 2026-11-14
- Two new effects for mission authors: **If / Else** (when the conditions hold run the "Then" effects, otherwise the "Else" ones) and **Repeat** (run effects several times, with an optional counter variable and an optional stop condition). They can be nested in each other and in tests and questions.
- An optional objective can now appear only when conditions hold: in its window under "Appears only when". Until then the players do not see it and it cannot be completed.
- A prop action can be limited to certain heroes: in the Actions editor tick the heroes it is for (none ticked = everyone). Other heroes are not offered it, and the prop does not light up for them when it has nothing else for them.
- New **Highlight Area** effect: draw floor squares in the mission editor (Palette > Misc > Highlight Area), then let an effect light them up for the table - for example a tree's "Climb" action whose successful Test highlights the squares where the hero lands, with a message such as "{hero} reaches the branches" (blank = "<hero>: place your figure on one of the highlighted squares."). The squares stay lit until the table confirms.
- The Problems list now warns about a condition with no variable chosen (it can never be true, so the action, trigger, effect or objective it guards never happens), and about Highlight Area effects without a usable area.

## v0.0.75 - 2026-11-14
- The monster list on the side of the map view now scrolls with the mouse wheel (while the pointer is over it) instead of turning round by itself.

## v0.0.74 - 2026-11-14
- Mission triggers can react to a hero being wounded: pick "A hero is wounded" as the event of a trigger in the Triggers editor ("A monster is defeated" is in the list too).
- New variable `party_wounds`: all heroes' wounds added up, usable in any condition (for example to wake sneaky monsters once the party is in bad shape).
- The AI help, dictation, spell check and character colours are now in every text the players read: the campaign editor's story boxes (before and after a mission, chapters and side quests), the campaign and act introductions, place descriptions, the "coming soon" teaser and a monster template's defeat text.
- The map view of a mission now lists the monsters on the board as cards on the right, like the original game: the monster, its colour chip, its health and its level. With more than five monsters the list turns round, one step every few seconds. The cards work like the monsters in the monster view: drop a hero on one to attack it, click one to manage it. A monster that is about to do a special tactic is highlighted.

## v0.0.73 - 2026-11-13
- Campaigns can now be released episode by episode: a chapter can be marked "coming soon". Players see it on the map with a short teaser text, cannot play it yet, and get a "To be continued" notice after the last playable chapter. When a new version of the campaign comes out, their save games can be moved over to it.
- Campaigns can have a feedback link: a "Send feedback" item in the Gear menu (and in the "to be continued" notice) opens it in the browser.
- After installing a newer version of a campaign from the New game page, the game offers to move your save games of the older version over.

## v0.0.72 - 2026-11-12
- The mission Player's board is lit from above, so tiles and props stand out better against a darker table.

## v0.0.71 - 2026-11-12
- The mission Player has a new look around the board: the play area is lit and the table around it fades into darkness with a black background, the edge of the shadow slowly drifts, and (with the game's own cloud picture imported through Game assets) fog drifts along the edge. The floor is brighter and its pattern repeats less often.
- Fixed: the map icon in the Player is now shown bigger at the start, as if it was clicked.
- Fixed: the "Save as macro" window could push its Save button out of sight when an action had a long description.

## v0.0.70 - 2026-11-11
- The mission editor now asks to save when you close the game window with unsaved changes, like Back to Menu does.
- The outline shows how many macros a prop or spawn area has (a small number next to the gear).

## v0.0.69 - 2026-11-10
- Fixed the shapes and textures of floor tiles 6 and 19.

## v0.0.68 - 2026-11-09
- New in the mission editor: macros. A macro is a recipe with a few questions that builds the data for a common thing for you. Select a prop or spawn area and press "Apply macro" in its properties (or use the right-click menu): Treasure chest (a test to open it, accumulated successes, loot, the chest removes itself), Locked door (a key variable, optionally forced with a test) and Reinforcements (a stream of random monsters while the board is nearly empty). What a macro makes is ordinary data you can still edit, and you can reopen the macro to regenerate it or remove it. Props with macros show a gear mark in the outline.
- New tutorial "Macros: shortcuts for common things" (Help menu).
- New tutorial "Your own macro: capture, reuse, manage" (Help menu): build a small well by hand, save it as your own macro, reuse it on another prop with different answers, check what it made, and learn how to update, manage and share it.
- You can make your own macros: put actions on a prop, then "Save as macro…" (properties panel or right-click menu). Choose which actions, triggers and variables belong to it and which values (loot, test, successes needed, texts...) you want to fill in each time; the macro is then offered on matching props like the built-in ones. Variables other parts of the mission use become a picker when you apply it.
- New Mission > Macros… screen to manage your own macros: rename them, change the description, the labels, hints and defaults of their inputs and the order of the inputs, delete them, or export a macro to a file and import one someone sent you (imported files are checked before anything is loaded).
- Missions now carry the recipes of your own macros, so a mission you share can still be regenerated by someone who does not have your macro. When your own version of a macro has changed, the macro form offers to regenerate with it, and a macro that came with a mission can be added to your own macros with one button.
- The AI stage generator can now ask for a treasure chest or a locked door on the props it plans.
- "Save as macro…" can now replace what you built by hand with the macro (a tick box, on by default), so the prop itself comes from the macro. Fixed: capturing an action that only had a name and no id failed with "A part has no usable key".
- Tutorials: the tutorial panel's text scrolls on a short window, and dialogs that open over the panel move to its right.

## v0.0.67 - 2026-11-08
- New condition operators "mod = 0" and "mod != 0": true when a whole-number variable is (not) a multiple of the value, e.g. every third round (round_number mod = 0 3).
- New effect "Spawn Random Monsters" for mission authors: spawns a number of monsters (a number or a formula, e.g. player_count / 2) picked at random from a pool, skipping monsters that are no longer physically available in the box. When the pool runs dry, whatever is left spawns. Good for a steady stream of enemies that keeps players moving.
- New built-in variable monsters_on_the_map (the number of monsters on the board), usable in conditions, math and spawn formulas.
- Mission debugging: the combat screen has a "Defeat (debug)" button that defeats the monster through a normal attack (feats, loot and defeat effects still happen).

## v0.0.66 - 2026-11-08
- New hero growth in campaigns. Every hero has a list of feats in the game's own order; the first ones (the campaign decides how many run in parallel) are active from the start, and when one is completed the next one starts by itself. Feat progress is kept between missions. Completed feats pay skill points, which are spent on skills in a skill tree the campaign author designs (with defaults). Open it from the Party menu > Heroes (also during a mission, where the list is read-only).
- Feats are now counted automatically during missions (attacks, defeats, wounds, interactions, loot, ...). Campaign authors choose which monster templates count as dragons and animus, and what rearranging a hero's feat list costs on the campaign map (free, not allowed, gold, or a limited number of times).
- Chapters and side quests can reward skill points and skills. The Party menu's Campaign Log, Feats and Inventory now work inside a campaign mission.
- Fixed: parts of a campaign mission could save an older copy of the campaign over newer progress.
- The hero data needs the game assets: use Options > Game assets > Import again once (new "Hero data" step).
- All new texts are translated into the 13 app languages.

## v0.0.65 - 2026-11-06
- Mission editor: new Tables. A Table is a wrapper above stages that lets one mission hold several complete set-ups (for example a magic portal that brings the party somewhere else). The new "Switch Table" effect resets the physical table to another Table; every Table has its own pieces, hero start and box limits, and the Problems list checks them per Table. Create one with right-click > New Table on the top row of the outline, and choose where the mission begins with "Start the mission here".
- Mission editor: hero start squares are now Player Start entries in the outline, like monster spawns: select them, rename them, move them into a stage or Table, and hide them with the stage. Older missions are converted when they are opened. The P hotkey is gone; use the Draw tool.
- Mission editor: new Select / Draw / Move / Rotate buttons with a single Draw tool for pieces, player starts, monster spawns and LOS blockers. Spawns and blockers can now be clicked in the 3D view (Ctrl adds, Alt picks the floor beneath, a dragged box selects several).
- The Problems list now reports a player start in a stage that is not visible and a start Table without floor.
- Fixed: the example mission of tutorial 2 and "Peek" did not load in the released game.

## v0.0.64 - 2026-11-05
- The heroes and monsters in the combat screens (attack, weapon choice, monster attack) now play the game's own idle animation, for all 17 monsters and both weapon poses of every hero. It needs the game assets: use Options > Game assets > Import again once (it has a new "Animated figures" step).

## v0.0.63 - 2026-11-05
- New Setup Assistant: a short wizard for the one-time setup - language, game assets, narration voices, voice commands and the optional AI writing help. It opens by itself the first time the app starts and any time from "Setup Assistant" at the bottom right of the main menu.
- The reading language now starts as English only. It used to follow the computer's language, which could switch the app to a language you never chose (for example Hungarian); a language list stored by an earlier version is reset to English once - add your languages again in Options > General or in the assistant.

## v0.0.62 - 2026-11-05
- Player: the arrow dragged from a hero now uses the game's own arrow: a strip of chevrons that slides towards a wider arrow head, coloured like the hero's portrait background (Kehli blue, Syrus purple, ...). It starts in the middle of the portrait, behind it.
- Player: the map-view and monster-view icons (top right) grow by 15% for the view that is showing and shrink by 15% for the other.
- Player: the map and monster-view floors use the original game's ground textures when the game assets are imported.

## v0.0.61 - 2026-11-04
- The app's menus and dialogs are now translated into French, German, Italian, Portuguese, Polish, Czech, Hungarian, Russian, Korean, Simplified Chinese and Traditional Chinese (besides English, Spanish and Dutch). Key terms follow the game's own glossary where it has one. The translations are machine-made and still need a native speaker's review.
- These languages can also be used as the language of a campaign or mission, and the language list in Options shows all of them.
- Narration: German and French voices (four each, about 205 MB per language) can be downloaded in Options > Voice, like the Spanish and Dutch ones.

## v0.0.60 - 2026-11-04
- Player: dragging from a hero now draws a smooth arch that starts at the top of the portrait, is wide at the start and thin at the end, and finishes in an arrow head.
- Player: the "Players spawn. Place your tokens, then play." text is gone, and the phase label now sits right under the objective label, so it no longer overlaps the optional objectives.

## v0.0.59 - 2026-11-04
- Campaign map: the marker under the mouse grows a little and the cursor turns into a hand, so it is clear what can be clicked.

## v0.0.58 - 2026-11-04
- Campaign map: a recipe shop shows the market badge, like the market.

## v0.0.57 - 2026-11-04
- Campaign map: the map now lies on a wooden table, with a soft shadow under the map image.
- Campaign map: the pins use the game's own marker art when you have imported the game assets (Options > Game assets, then restart): the gold quest marker for a mission chapter, the blue star badge for a narrative chapter, the dark marker for a side quest, and the city badges for places (market, smithy, crafting, person). Without the import you see simple placeholders. In the editor the start chapter has a gold ring and the finale a purple one.

## v0.0.56 - 2026-11-04
- Optional objectives now work end to end. The "Edit..." button in the objectives editor opens its window again, and the Player shows them: an "Optional:" section under the current objective (a bullet until done, a green tick once achieved), a popup and a quest log entry when one is completed, and "(optional)" lines in the quest log.
- Mission editor: monster spawn areas can be deleted (right-click in the outline, or the Delete key, which now also removes selected LOS blockers). Deleting a spawn area that effects still use asks first, and the Problems checker reports a Spawn Monsters effect with no spawn area, or one whose area no longer exists.
- Monsters: nine monster cards (berserker, doomcaller, golem, legionnaire, mercenary, reanimate, salamander, vampire, zealot) were lying on their side in the combat view and the monster attack dialog; they stand upright now. Single-piece cards also draw their front over their back, which fixes hollow helmets and parts of the back showing through.

## v0.0.55 - 2026-11-04
- Mission editor: a second tutorial, "The fork". It carries on from the first one (or loads an example mission to start from): a door and a side passage lead into the same hidden Lair, and you meet conditions on actions and effects, the built-in variables (player count, round number, difficulty), the details of an action, reusable monster groups, unaware monsters that sleep until they are attacked or woken, and a trigger that wakes them. Every step has a "Do it for me" button, and "Peek" plays the finished mission. The Help menu lists both tutorials.

## v0.0.54 - 2026-11-03
- Mission editor: a guided tutorial, in the editor itself. Help > Tutorial: build a mission takes you from an empty mission to a playable one in 25 steps: moving the camera, stages, tiles, props, start squares, monsters and where they appear, line-of-sight blockers, variables, actions and effects, triggers and objectives. A step is done when your mission reaches the right state, every step has a "Do it for me" button, and "Peek" plays a finished example mission (Ctrl+E brings you back). The tutorial panel can be moved and shrunk to a small icon.
- Mission editor: the "Custom Properties" button is replaced by an "Interactible" tick next to "Show name to players". Untick it to make a prop unusable for the heroes until something turns it on.
- Mission editor: unchecked check boxes (and menu ticks such as Fast start in the Play menu) were almost invisible on the dark background; they are visible now. The Play menu also showed the Fast start tick on the wrong entry.
- Mission editor: no more error messages in the Output log every time the editor starts.

## v0.0.53 - 2026-11-02
- Mission editor: a prop's floating name label in the Player is now opt-in. Tick "Show name to players" on a prop to show its name over it; unticked (the default) there is no label, so names you use to find things in the editor no longer leak. Voice commands still work on props without a label.
- Player: moving the mouse over a prop a hero can interact with now highlights it.
- Mission editor: the Loot effect's text box has the same AI help, dictation and spell check as other text boxes.
- Mission editor: a prop's description is no longer lost when the prop is repainted, rotated or moved.

## v0.0.52 - 2026-11-01
- Mission editor: how difficulty changes monsters is now a formula you control. Mission menu > Monster levels sets the default for the mission (it can use the difficulty, the number of heroes, the round and your own variables); a monster's properties > Level shift overrides it for that monster (for example 0 to ignore the difficulty). A preview table shows the result for every difficulty and party size.
- Mission editor: monster groups. In a Spawn Monsters effect, "Make a reusable group of this list" names the list as a group; other Spawn Monsters effects can then use the same group at their own spawn area, so the same encounter can appear in two places and is edited once.
- Mission editor: a new effect "Ask Question". It asks the table a yes/no question (your own text, with $1/$2 variables like a message) and runs the "Yes" effects or the "No" effects. Use it for things the app cannot see on the board, for example "is a hero standing on tile 4?" together with Wake Monsters.
- Mission editor: fixed condition and Set Variable values that stayed unset. A yes/no variable's value used to show as an empty String field and was never stored, so the condition could never hold (a spawn gated on it never fired). The value now starts at the variable's own type, follows the variable when you pick another one, and picking a type in the dropdown stores a value of that type right away.
- Mission editor: surprises. A Spawn Monsters effect can spawn its monsters unaware ("Unaware: yes"): the players see them and can attack them, but they do nothing in the monster phase. The whole group wakes together when its wake conditions hold, when one of them is attacked, when a status is put on one of them, or when a Wake Monsters effect fires (all of them, one group or one spawn area). A surprised monster has a Wake up button in its manage dialog.

## v0.0.51 - 2026-10-31
- New: difficulty, a number from 1 to 4 (Apprentice, Adventurer, Veteran, Nightmare). Pick it when you start a campaign and before every mission (on the party screen); the last choice is suggested next time. Monsters spawn one level weaker/stronger per step, and missions and campaigns can read it as the variable `difficulty`.
- Mission editor: monsters can have spawn conditions (e.g. only with 4+ players or on a high difficulty) and "When defeated..." effects, so a mission objective can depend on defeating monsters.
- Mission editor: objective texts can show variables ($1 remaining); prop actions have a name (shown and spoken) separate from their technical id; spawn and line-of-sight areas can be selected by clicking them and redrawn with a toggle; G toggles the grid.
- The purple look is only used in the Options dialog of the main menu now; everywhere else the standard look is back.
- Fixed a crash when editing loot in the effect editor.

## v0.0.50 - 2026-10-31
- Mission editor: right-click on the board (without dragging) opens a menu. On a piece: Actions, Properties, Move to stage, Visible, Rotate, Delete. On empty ground: Select / Draw / Move mode and level up / down. Holding the right button and dragging still looks around.
- Mission editor: a new Mission menu opens Objectives, Variables, Characters and Triggers directly, without selecting the root first.
- The palette now has the "Show unavailable" checkbox, and shows how many copies of each prop, pillar or hazard are left (not on floor tiles).
- View menu: the reference grid can be switched off.

## v0.0.49 - 2026-10-31
- Mission editor: the Languages menu moved to the top menu bar, and a new AI menu holds "Generate stage…". The toolbar is narrower, so it fits small windows.
- Scrolling the side panel in the mission editor no longer zooms the 3D view.
- The monster template editor now fills the whole window.

## v0.0.48 - 2026-10-30
- A mission trigger on an event can now listen to several events at once: "when the lever is pulled OR the door is kicked in". In the Triggers editor use "+ or another event". With one shot ticked it fires for whichever event happens first, and then never again.

## v0.0.47 - 2026-10-29
- The story can be read aloud in Spanish and Dutch. In Options > Voice pick the language under "Voices for" and download its voices (four voices each, about 200-270 MB); the story teller is chosen per language, and the hero voices are chosen per language when you start a game.
- The narration follows the language of the game: a game read in Spanish uses Spanish voices, and switching the language in Options switches the voices. A language without installed voices stays silent and tells you where to download them.
- Narration no longer needs the English voice: the voice engine installs together with the first language you pick.

## v0.0.46 - 2026-10-29
- You can change the language of a game you are playing: Options > General has "Language of this game" (in a campaign and in a mission). The story, the log and the game's own terms follow it.
- The quest log and the campaign log are written in every language of the campaign, so they never mix languages and show the whole history in the language you switch to.
- Names and rules of weapons, parts, armor, trinkets, potions and recipes follow the language of the game (13 languages in the game data - run the asset import again to get them; Dutch has none and falls back to your next language).
- Spanish uses the game's own words (Accesorio, Conmocionado, Proezas, Estados, Capacidades).

## v0.0.45 - 2026-10-29
- Campaigns and missions can have several languages. Authors pick the language they write in with the new language bar in both editors, can add languages, copy or move texts between them, export and import all texts as a spreadsheet (CSV) and let the AI draft translations (four at a time). Nothing is applied without a click.
- Choosing a campaign to play asks which of its languages to read it in; it stays that language for that save game, like picking a dub. Your preferred languages (Options > General) decide the order texts are read in and the language of the app itself.
- The app itself is translated into Spanish and Dutch: menus, dialogs, the game screens. Changing the language in Options updates the menu and the dialog at once. The editors stay in English.
- The Install, Begin campaign and Play mission buttons draw their caption as text now, so they fit every language.

## v0.0.44 - 2026-10-28
- The Load game screen has a new look: every save game is a wide row with the campaign's art, the save game's name, the campaign and how far it is, with play and delete buttons. The rows turn like the New game cover-flow, but vertically - about three are fully visible, whatever the window size. Drag, mouse wheel, arrow keys or click a row to move the list.

## v0.0.43 - 2026-10-27
- New look for the menus and the play parts: a violet palette, framed buttons and tabs, and the Cinzel font for headings and buttons. The mission and campaign editors keep their plain look.
- Beginning a campaign opens a setup page (full screen) where you name the save game and, when narration is installed, pick each hero's voice - instead of two separate dialogs. It has room for more settings later.
- The Options dialog keeps the same size on every tab. In a mission or campaign it only shows what affects play (General and Voice).
- After importing the game assets the app offers to restart, so the imported models and data are loaded.
- The New game screen no longer shows the date of the community list.

## v0.0.42 - 2026-10-27
- The New game screen is a cover-flow carousel now: the campaign in focus sits large in the middle, the others step back to each side, and moving between them animates smoothly. Click a side card to bring it forward, click the middle one to open it; the arrows, mouse wheel, arrow keys and dragging (with a flick) also work.
- Fixed: the "use the original game props" option in Options unlocks right after an import finishes, without restarting the app.

## v0.0.41 - 2026-10-27
- Fixed: the game assets import now really includes the original props (chest, gate, statues...). The downloadable import tool was built without that step, so "Use the game's own prop models" stayed greyed out. Importing again with this version enables it.
- Fixed: an import tool downloaded by an older version is replaced automatically, instead of being kept because it looked compatible.

## v0.0.40 - 2026-10-26
- New UI from the designer's real art: the main menu uses his frames, divider and options button, and the New game screen is a carousel of campaign cards with a detail page (cover, author, languages, play time, introduction) and his Install / Begin campaign buttons.
- New game also shows campaigns from the community list: it fills itself when the screen opens (the white refresh icon forces an update), is cached for an hour, and a campaign can be installed straight from its detail page. Only the newest version of each package is shown.
- Campaigns and community packages now carry languages and a play time (set in the campaign editor and the release dialog).
- The Community button is gone from the main menu: managing and installing by hand moved to a Community tab in Options.
- Begin campaign asks for a save game name again, prefilled with the date and time.
- Fixed: the Release dialog no longer runs off the screen on small windows.

## v0.0.39 - 2026-10-25
- New props from the game's own models: second statue, and a bridge that is now properly sized (2x6) and walkable: its two outer squares at each end are ramps that must rest on floor (or the ground), the middle deck is 1 unit higher and may span hazards or open space, and it counts as floor for line of sight and range.
- Prop rules decided: bookshelf, blood shrine and statues block line of sight, the bell blocks it only in its middle squares (its ends block walking), altar, fire, dragon arch (now 6x3) and dragon head (now 2x3, turned and lying flat) do not; the stair and barricade are turned to match our own models.
- Piece limits from the box: for example tree 3, gate 4, fence 2, archway 2, bridge 1, bookshelf 4, and the dragon arch and dragon head share one copy.
- Fixed: placed altars, statues and other new props were reported as unknown pieces in the editor's Problems list.
- Fixed: the palette pictures of the original props, floor tiles, hazards and tokens are rendered at import time with the official textures.

## v0.0.38 - 2026-10-25
- The game's own prop models can be used in the map: the Game assets import now builds a prop library from them (chest, gate, fence, tree, well, cart, tables, ladders, barricade, stairs, pillars, pot, bridge and new props: altar, bell, blood shrine, bookshelf, dragon arch, dragon head, fire, statue). Turn it off with "Use the original game props" in Options > General; without the import nothing changes.
- The palette shows pictures of the new props, and the floor tiles, hazards and tokens in the palette now show their official textures.

## v0.0.37 - 2026-10-25
- Mission editor: an exploration / interact / umbra token can be changed to another token type from the properties panel without losing its name, group, properties or actions.
- Mission editor: props can have a description; the Player shows it when the table clicks the prop.
- Mission editor: an action can be set to apply automatically - no choice dialog, the effects just happen when a hero is dragged onto the prop (like an exploration token).
- Mission editor: a Test that accumulates into a variable can now pass or fail on the accumulated total instead of the single roll.
- Fixed: a hidden prop (for example a ladder revealed later) no longer blocks interacting with the prop on the same square.

## v0.0.36 - 2026-10-25
- New main menu look from the designer's mockup (Cinzel lettering, framed buttons, Options with a Game assets tab).
- Mission editor: stages (groups) have an eye in the outline tree to hide them in the editor only; hidden pieces are not drawn, not box-selected and keep their data. The tree also keeps its collapsed rows while you edit.
- Mission editor: Ctrl+click adds or removes a piece from the selection in the 3D view, drag a box to select several, and Delete removes the selection (one undo step).
- Mission editor: new effects Show Object and Hide Object, and a "Self" target (the prop the action belongs to) for Remove, Move, Show and Hide Object in prop actions.
- Mission editor: the action description, Show Message text and objective descriptions are big multi-line boxes with spell check, AI help and dictation.
- Mission editor: the Objectives, Actions and Triggers editors fill the whole window (with a Close button), Ctrl+Z works inside them, and a connection in the objectives graph is removed with a right-click.
- Campaign editor: an Edit... button next to a chapter's mission opens it in the mission editor; leaving the mission editor with unsaved changes asks first.
- Fixed: playing a mission from the editor failed with an error about excluded trinkets.

## v0.0.34 - 2026-10-22
- Mission editor: Generate stage... - describe an area in words and the AI designs it from the pieces still free; every answer is checked by the map rules and retried with the problems as feedback. Needs AI help turned on in Options.
- Mission editor: a selected stage (or any selection) can be moved with the arrow keys and turned with R as one body; floors, props, monster spawns, LOS blockers and the hero start squares on it travel along, and the move is refused if it would land on another piece. One undo step.
- New documentation in the docs folder: the mission editor, the campaign editor, the other tools and a full hotkey sheet.

## v0.0.33 - 2026-10-22
- Consumables: potions and grenades with a count in the inventory (new Consumables tab), potion recipes in shops and loot, and a new Alchemist place where potions are brewed. Crafted potions are available again every mission; a potion found in a mission can be used in that mission only (the loot popup says so). The embark screens have Armor and Consumables shortcuts.
- Trinkets: the 20 trinkets can be owned, bought, upgraded, found as loot and are shown in a new Inventory tab. Each hero equips one at embark.
- Trinket effects: Bloodthirsty Bracers, War Rune, Stormbound Pendant, Cracked Mirror, Rusted Nail, Shadow Bracers, Mana Weave, Bolt of Blood, Heart Thorn Root, Prescient Charm, Brew Basket, Dead Man's Compass, Lucky Charm, Wanderer's Stone, Fae Crystal, Horn of Courage, Ironbound Rune, Mage-Sight Goggles and Undying Skull are applied by the game. Tarnished Brooch spawns its campaign-defined monster once per mission and chapter; three defeats unlock the + side.
- Benefits (heal, prepare, focus, shift, remove conditions...) are handed out by Wanderer's Stone, Fae Crystal and Horn of Courage and reported in a popup.
- Injuries: a hero's first wound gives a random injury card to put in their play area, the second wound tells them to flip it. The Ironbound Rune gives a unique injury instead.
- New Fortunos damage type (luck), used by trinkets.

## v0.0.32 - 2026-10-22
- Mission editor: new Loot effect for chests, bookshelves, tables, trees... - the party finds gold, materials, weapon/armor cards and recipes, with an optional popup, title and custom text. Loot is handed to the campaign when the mission is won.
- One common loot dialog is used everywhere: the Loot effect, a chapter's and side quest's rewards (which can now also give cards and recipes) and a monster's drops (which can drop cards and recipes too).
- Map checks: a gate no longer counts as something that holds up a floor or as a ceiling, and a gate needs a floor under it; stairs may stand on bare ground.

## v0.0.31 - 2026-10-21
- Mission editor: new LOS Blocker tool (Misc tab) - draw squares that block line of sight like an infinitely high wall, e.g. to stop shots across open space. A blocker can sit in a stage group so it only counts once that stage is revealed, and blockers may overlap. In the Player the walls are drawn as a hand-drawn charcoal line on the floor.
- Mission editor: a Problems button in the toolbar checks the map (pieces floating over nothing, unreachable floor, no start squares, no way to win, ...) and can jump to the piece.
- Line of sight tool in the Player: uses 3D sight rules (tall pieces, floors, bridges); the rule (centre to corner by default, corner to corner, centre to centre) is an Options setting. Range numbers count diagonals and ignore height.
- Opening the mission editor or Player from the editor build is about 4x faster (the mesh library is now a binary file).

## v0.0.30 - 2026-10-20
- Campaign: when a chapter or side quest ends, the result popup lists the side quests that just came up ("New side quest: ..."); quests that were already on offer are not repeated.
- Campaign: a side quest that is about to disappear (winning the chapter it is offered at takes it away) gets a red ENDING tag on the map and a warning in its panel. Authors can switch the warning off per side quest.
- Campaign playtest: "Back to Editor" is now in the Gear menu, where "Back to Menu" is in normal play. The Auto-win checkbox is gone (use "Count as won / lost" on a chapter instead), and the playtest tools only show when a draft is opened from the editor - a draft played from the main menu is just played.

## v0.0.29 - 2026-10-20
- Campaign editor: the side panel now has three tabs - General (campaign, book cover, story tools), Acts and Selection. The Problems list moved to a button in the menu bar that shows how many there are and opens a dialog.
- Campaign editor: the Selection tab is grouped into sections - Mission, Variables, Links, Before mission and After mission (story, when won / lost, loot). Side quests got the same layout.
- Campaign editor: materials (what a chapter gives, what an offer costs) are edited in an inventory-style dialog with a picture and a counter per material.
- Narration: 61 more voices (more English regional, Scottish, Irish, American, Canadian, Indian and other accents) from the model of the extra voices - no extra download, so campaigns with many characters get distinct voices.

## v0.0.28 - 2026-10-20
- New props: a big and a small ladder (both 1x1), in the Prop tab of the mission editor.
- Fixed a harmless "Unicode parsing error / Unexpected NUL character" message that Godot printed on every start.

## v0.0.27 - 2026-10-19
- The smithy shows your material stock as pictures with amounts on top, and each recipe shows how much you have of every material it needs (green = enough, red = too few). The popup of a place is now a fixed, narrow width and uses nearly the whole height of the window; lists grow downwards and scroll.
- The recipe shop and the smithy show their recipes as cards: the picture of the item on the left, the tier, what an armor does, the materials it needs as small pictures (red when you have too few) and the Buy recipe / Forge button.
- The market looks like the inventory: a grid of material tiles with their pictures, how many the party has, and Buy / Sell buttons with the prices under each.
- Recipe shops now use tiers instead of the game's XP numbers (tier 1 = the game's 4 XP, tier 2 = 5 XP, and so on; story-only recipes are no tier). Each shop has a chance per tier (default 50 / 30 / 15 / 4 / 1: mostly common recipes, now and then a rare one; 0 = never) and the party's XP no longer matters, so shops are no longer empty at 0 XP. Recipes show their tier in the shop.
- Campaign: the narrator now reads the campaign introduction, the act introductions and a chapter's story after it is won (and a 'Read aloud' button next to a chapter's or side quest's story), in the story teller's and the characters' voices, when narration is set up and on. Voice tags are no longer shown in these texts.
- Campaign inventory: every item is a tile with its picture (weapons, runes and parts, armor, recipes, materials with counts). The pictures come from your own game files: run the asset import again (Item data) to get the armor and material pictures; without them a tile shows a coloured placeholder.
- Campaign: a popup with the act's introduction opens at the beginning of every act (also in a playtest), after the campaign introduction in a new game and after the result of the chapter that ended the previous act.
- Campaign player: the map now fills the whole screen (centred), the right sidebar is gone and clicking a chapter, side quest or place opens its panel in a popup. The menu is the same as in the mission player (Gear: Back to Menu, Options, Rules Reference; Party: Campaign Log, Inventory), the campaign and act name sit over the map top-left, XP and gold top-right, and the playtest tools stay on top.
- Campaign: a new Inventory button opens a dialog with gold always on top and tabs for weapons, armor, consumables, recipes and materials. The materials and owned-item lists are gone from the top bar and the shop panels.
- While playtesting a campaign from the editor the play page has no 'Main menu' button, only 'Back to editor'.
- Changing the type of a place deletes the offers / listed recipes that only the old type used (after a confirmation), and the type list starts with Market, which is also what a new place is.
- A place can close after one chapter and open again after a later one (the shop is gone during a mid-act fight and keeps its stock).
- The recipe shop no longer uses the game's act for a recipe, only its XP requirement.
## v0.0.26 - 2026-10-18
- Playtest a campaign from the campaign editor: File > Playtest from the start (Ctrl+Enter) or Continue playtest opens it in the player on a 'Playtest' save, with a 'Back to editor' button. For campaigns you are editing (not releases) the player also has 'Auto-win missions' and, on every chapter and side quest, 'Count as won' / 'Count as lost' (a lost one follows the 'on lose' link) so you can click through a campaign and test both ways.
- A choice with many or long answers (a narrative question with 8 answers) now shows them one per line, wrapped, in a wider box that scrolls when needed, with Cancel always visible. Short choices (up to 3 short answers) stay in one row.
- The campaign introduction dialog is no longer wider than the screen: long texts wrap, and the dialog is titled with the campaign's name.
- Making a new plan no longer risks the old one: the previous plan is kept (button 'Previous plan' swaps back), and if the AI finds nothing new for the chapters your plan stays and only new characters and variables are added.
- In the plan you can now combine several chapters of one act into one (tick 'combine', then 'Combine selected'), also chapters that are already built into the campaign (missions with a drawn map cannot be merged; empty ones are replaced by one new empty mission): their summaries, manuscript sections and mission briefs are merged, and the links around the group stay. Handy for a long mission that was split into many chapters; keep the narrative chapters before and after as the intro and outro.
- Winning a chapter or side quest gives no experience by default any more (experience is rare); set the reward in the editor when a win should give some. Rewards read "no reward" when there is none.

## v0.0.25 - 2026-10-18
- A writing workspace for campaigns (button in the campaign editor): private notes (story bible, style, characters...) and one manuscript per act, saved as you type.
- From the manuscript, an optional AI can propose a plan of acts, chapters, characters and variables. You review it, then build the accepted items into the campaign in one undo step; narrative chapters get their story pages from the manuscript, and mission chapters get a brief and an empty mission file with objectives and variables (no map).
- A sync check tells you when the manuscript and the chapters made from it drift apart, shows what changed, and never overwrites anything without asking.
- Optional AI writing help in the story texts (fix, improve, shorten, continue...). Off by default; use your own Anthropic API key or the Claude Code program on your PC. Set it up in Options, which now has General, Voice and AI tabs.
- The story editor now uses the whole window, and its condition and effect rows wrap instead of running off the screen.
- New props for missions: small table (1x1) and barricade (2x1).
- Chapter pins from a built plan are laid out left to right along the story.
- Downloads (updates, voices, tools) now stop with a clear message after 30 seconds without data, and only one runs at a time, so a dropped connection no longer hangs the app.

## v0.0.24 - 2026-10-16
- New props for missions: fence (a see-through gate), cart, chest, pot, table and well.
- Campaign shop (first version): places on the map can be a market (buy and sell materials), a recipe shop with a rotating stock, or a smithy where you forge weapon cards and parts from recipes and materials. Needs the game's data import.
- Armor cards: part of a campaign's starting equipment, given by authored offers, sold in the recipe shop (with upgrades forged at the smithy). Their effects stay at the table.
- Places can close again after a chapter, and a bought recipe disappears from every shop.

## v0.0.23 - 2026-10-16
- New logo on the main menu, and the credits now list the 2D art (logo and background).

## v0.0.22 - 2026-10-15
- Releasing needs an author (your name or GitHub name): no more "anonymous" packages. The author is prefilled from your last name or GitHub sign-in.
- The message after releasing wraps properly (it was very wide and cut off), and "Publish to the community" now comes before "Save package file".

## v0.0.21 - 2026-10-15
- Fixed: a forked campaign is editable again (the editor stayed read-only after a fork).
- The Community page is for getting packages: importing a file or web address now has its own "Import" tab, and the publish button is gone from that page (publishing stays in the Release dialog).

## v0.0.20 - 2026-10-15
- A "What's new" page in the main menu; it opens by itself once after an update.
- New main menu background.

## v0.0.19 - 2026-10-15
- The app can update itself: when a newer version exists the main menu shows "Update available" and one click downloads, checks and installs it.
- Releases: a campaign or mission can be released as a frozen, numbered version. Released versions are read-only and save games stay on the version they were started on.
- Fork a release to make your own editable copy (campaign editor, mission editor and the Community page).
- Updating a save game to a newer release is an explicit action that writes a copy and tells you what would change; your original save is never touched.
- Saves are written safely and keep a backup of the previous state; removing an installed release moves its saves aside instead of deleting them.
- Weapon choice no longer shows the ability text, the embark loadout page scrolls, and Vaerix starts with a spear.

## v0.0.18 - 2026-10-13
- Community: share missions and campaigns as packages, browse the online catalog, and publish from inside the app with a GitHub sign-in.
- Packages are checked before anything is installed; every version is installed next to the others.
- Fixes to publishing for the owner of the community repository.

## Earlier
- In-app import of the game's own art and data, on Windows, macOS and Linux.
- Voice control and narration (Piper) on all platforms, with accent voices and per-character voices.
- Campaigns with acts, chapters, branching, side quests, a shop and a campaign log; narrative chapters with questions and answers.
- Monsters with templates, conditions, attack and defense abilities, tactics; weapons with real parts and abilities.
