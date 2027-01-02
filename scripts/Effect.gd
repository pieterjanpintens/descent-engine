class_name Effect
extends Resource

## Four kinds of thing an effect can do when it fires - the one write
## primitive behind PropAction/MissionTrigger/MissionObjective's own
## effects lists. SET_VARIABLE (default) writes a single named variable
## in the mission's runtime variable registry - deliberately just a SET
## for now (no increment/expression support), matching Condition's "basic
## power first" scope, see that class for the read-side equivalent and why
## value is a loosely-typed Variant. SHOW_STAGE (new 2026-09-14) reveals a
## MissionGroup - see MissionRuntime.apply_effect()/MissionPlayer.
## show_stage() for what "reveal" actually does (a setup dialog listing
## the group's required physical pieces, then making it visible/paintable).
## REMOVE_OBJECT (new 2026-09-14) erases a placed prop or floor/underlay
## tile from the board entirely - e.g. an opened door coming off the
## board, matching the physical game's own rule, rather than just being
## marked "open" - see MissionRuntime.apply_effect()/LayeredMap.remove_node()
## for how removal actually happens. RUN_TEST (new 2026-09-14) is a
## PlayerAttribute roll - see that field group's own doc below and
## MissionRuntime._run_test() for the full mechanism (this is the one Type
## that made MissionRuntime's effect-application chain genuinely
## asynchronous - see that class's own doc). SHOW_MESSAGE (new 2026-09-17)
## just shows the table a plain narrative popup (OK button, no branching) -
## requested for the exact gap it closes: a prop action can already SET a
## variable silently (e.g. "talk to Donal" setting has_key = true), but
## nothing ever told the PLAYERS that happened - "the players are not
## notified of this... we should add an effect that just pops up a dialog
## telling what happened." Reuses the exact same `dialog: PlayerDialog`
## reference RUN_TEST already established as a deliberate, narrow exception
## to "MissionRuntime has no scene/UI access" - see
## MissionRuntime.apply_effect()'s own entry for the one line this adds.
## MOVE_OBJECT (new 2026-09-18) relocates a placed prop or floor/underlay
## tile to a new coordinate - the Story-layer/runtime counterpart to
## CreatorController's own interactive Move mode (see that script's own
## doc), just authored ahead of time instead of dragged live in the
## Creator. Reuses target_object_id (the SAME field REMOVE_OBJECT already
## has - "which placed thing" is identical for both), plus a new
## target_cell for the destination. See MissionRuntime.apply_effect()/
## LayeredMap.move_node() for how the move actually happens, and
## target_cell's own doc below for the coordinate system it's authored in.
## MATH (new 2026-09-18) does basic arithmetic - operand_a OP operand_b,
## written to variable_name (the SAME field SET_VARIABLE already uses for
## its own target). Requested directly as a generalization of
## SET_VARIABLE's plain assignment ("we can already assign a value to a
## property... make effects to do basic math"): +, −, ×, ÷, mod (see
## MathOperator below), where either operand can be a plain authored int
## constant or another declared INT variable's live value - see
## math_operand_a_is_variable's own doc and MissionRuntime._apply_math()
## for the full mechanism.
## All seven live in one Type rather than separate effect classes so every
## existing effects list (PropAction/MissionTrigger/MissionObjective) gains
## all of them for free, no extra list to add anywhere.

enum Type {
	SET_VARIABLE,
	SHOW_STAGE,
	REMOVE_OBJECT,
	RUN_TEST,
	SHOW_MESSAGE,
	MOVE_OBJECT,
	MATH,
	SPAWN_MONSTERS,
	LOOT,
	SHOW_OBJECT,
	HIDE_OBJECT,
	WAKE_MONSTERS,
	ASK_QUESTION,
	SWITCH_TABLE,
	SPAWN_RANDOM_MONSTERS,
	IF_ELSE,
	REPEAT,
	HIGHLIGHT_AREA,
	CONDITION_MONSTERS,
	DAMAGE_MONSTERS,
	MONSTER_TARGET,
	MOVE_FLOOR_TILE,
	MONSTER_ESCAPES,
	MONSTER_BOON,
	MOVE_OBJECT_BY,
	MOVE_MONSTERS,
	ENCOUNTER,
	OVERLORD_CARDS,
	OVERLORD_PLAY,
	OVERLORD_NEW_HAND,
	ADD_ALLY,
	CHANGE_ALLY,
	REMOVE_ALLY,
}

## ADD_ALLY / CHANGE_ALLY / REMOVE_ALLY (appended, 2026-12-23): an allied character joins, changes or leaves (see Ally). `ally_name` is the key;
## `ally` = what a CHANGE_ALLY changes; for ADD_ALLY normally null: the mission's ally of that name is used (MissionAllies.of()), see there. ADD_ALLY also uses `target_object_id` = the HighlightArea whose squares light up: the table puts
## the figure on one of them.
@export var ally_name: String = ""
## ADD_ALLY: this effect has its own "when it is defeated" (the list below) instead of the ally's, e.g. other last words each time.
@export var ally_own_defeat: bool = false
@export var ally_defeat_effects: Array[Effect] = []
@export var ally: Ally = null

## OVERLORD_NEW_HAND (appended, 2026-12-22): the overlord chooses a new hand, like at the preparation (Overlord.new_hand()). No fields; nothing
## happens without an overlord.

## OVERLORD_PLAY (appended, 2026-12-22): the overlord may play a card of the type `overlord_card_type` (Overlord.CardType, -1 = any) from the hand
## right now, on top of the round's own card; it is turned over at once (Overlord.play_extra()). Nothing happens without an overlord.
@export var overlord_card_type: int = 0

## OVERLORD_CARDS (appended, 2026-12-22): cards join (`overlord_add`) or leave (`overlord_remove`) the overlord's deck - standard card ids
## (Overlord.CARDS) and the mission's own (OverlordCard.id). Does nothing when nobody plays the overlord; nothing is shown to the table.
@export var overlord_add: Array[String] = []
@export var overlord_remove: Array[String] = []

## ENCOUNTER (appended, 2026-12-19): an in-mission narrative event shown full screen over a background picture - a little story with
## pages and choices (the same NarrativeStep / NarrativeAnswer data a campaign's narrative chapter uses: text, an optional question,
## answers with a reply, conditions and "go to step" branching). Choosing an answer runs its effects at once (any effect, so a choice can
## set a variable, give loot, spawn monsters...); world changes they cause (stages, spawns, moves) are carried out when the encounter
## closes, so they happen on the map that is visible again. Texts take hero placeholders and the effect's $1/$2... `message_variables`.
## See MissionRuntime._run_encounter() and EncounterView.
@export var encounter_title_texts: Dictionary = {}
var encounter_title: String:
	get:
		return LText.pick(encounter_title_texts)
	set(value):
		LText.put(encounter_title_texts, value)
## The background picture: the image FILE's bytes (a JPG made by the editor when a picture is chosen, at most ENCOUNTER_MAX_SIZE), kept in
## the mission itself so it is self-contained and travels in shared packages. Empty = a dark background.
var encounter_image: PackedByteArray:
	get:
		return StoredPicture.bytes_of(encounter_picture)
	set(value):
		encounter_picture = StoredPicture.of(value)
@export var encounter_picture: StoredPicture
@export var encounter_steps: Array[NarrativeStep] = []
## Counter behind the steps' ids (encounter_new_step_id()), never reused.
@export var encounter_next_step: int = 1
const ENCOUNTER_MAX_SIZE := Vector2i(1920, 1080)

## MOVE_MONSTERS (appended, 2026-12-13): moves monsters on the board (a push, a trap, a teleport). Which monsters: the filter below (any /
## group / spawn area / type / name), and of those `monster_count` at random (blank = all). Relative (`monster_move_absolute` off): by
## `move_offset` from where each one stands (x / z tile squares, y levels). Absolute: to `monster_move_to`, a game position as the Creator's
## status bar shows it (the first tile is 0, 0; a large monster's lowest corner). A taken or impossible spot: the nearest free one (on the way
## there for a relative move, around it for an absolute one). The table is told (`message`, shown above the list) and the squares light up;
## without position tracking the app does not know where they stand, so the message has to say which way. See MissionRuntime._move_monsters().
@export var monster_move_absolute: bool = false
@export var monster_move_to: Vector3i = Vector3i.ZERO

## MONSTER_BOON (appended, 2026-12-01): something good for the monsters. `monster_boon` DAMAGE / SPEED: the monsters deal `boon_amount` more
## damage / move `boon_amount` squares more until the end of the round (the same round bonuses a defense ability gives, so cleared after the
## monster phase; several add up). HEAL: they recover `boon_amount` hitpoints at once. Which monsters: the filter below (any / group / spawn area /
## type), and of those `monster_count` at random (blank = all; for HEAL only wounded ones are picked). The table is told. Monsters that
## spawn later do not get it. See MissionRuntime._apply_to_monsters().
enum MonsterBoon { DAMAGE, SPEED, HEAL, DEFENSE }  # (DEFENSE, 2026-12-22: a round bonus like damage and speed)
@export var monster_boon: MonsterBoon = MonsterBoon.DAMAGE
@export var boon_amount: int = 1

## MONSTER_ESCAPES (appended, 2026-11-25): only meaningful in a monster's "When defeated" effects. When the monster is defeated and this
## effect's own `conditions` hold, it escapes with `escape_chance` percent (100 = always): it leaves the board like a defeated monster, but
## the party gets NO loot, its other defeat effects and defeat text are skipped and the event "monster_escaped" fires instead of
## "monster_defeated" - only the effects in `pass_effects` ("When it escapes") run. Feats, the Tarnished Brooch and the Undying Skull do
## not count it as a kill. See MissionRuntime.release_monster() / escape_effect_for().
@export_range(1, 100) var escape_chance: int = 100

## MONSTER_TARGET (appended, 2026-11-20): changes who the monsters on the board go for - every live monster matching the "which monsters"
## filter below (any / group / spawn area / type) gets `target_rule_kind` (a TargetRule.Kind; FIXED_HERO uses `target_hero_slot`) as a rule tried
## BEFORE its own target rules ("all the wolves go for Brynn"); when that rule finds nobody its own rules decide. -1 = back to their own rules.
## Monsters spawned later keep their template's rules. Nothing is shown to the table. See MissionRuntime._set_monster_target().
@export var target_rule_kind: int = TargetRule.Kind.FIXED_HERO
@export var target_hero_slot: int = 0  ## -1 = the acting hero (nobody acting: the effect does nothing)

## CONDITION_MONSTERS (appended, 2026-11-20): puts `monster_condition` (MonsterCondition.Kind) on `monster_count` monsters ("ring the bell: 4
## monsters become Enfeebled"). DAMAGE_MONSTERS (appended, same day): `monster_damage` direct damage (no defense roll, weakness or resistance -
## like the monster manage dialog) to `monster_count` monsters; a monster at 0 hitpoints is defeated as usual (loot, defeat effects).
## The monsters are picked at random among the live ones (for a condition only those that can get it: not immune, not already having it);
## `monster_count` is a formula like a random spawn's count, BLANK = all of them. The table is told who was hit. See
## MissionRuntime._apply_to_monsters().
## Which monsters can be picked (both types): every live monster, or only those of the monster group `spawn_group_id`, or only those spawned at
## the spawn area `target_object_id`, or only those of the figure type `monster_folder` (a MonsterDisplay folder, e.g. "wolf") - one at a time,
## like Wake Monsters' target.
@export var monster_folder: String = ""
## Only the monsters with this name (RuntimeMonster.is_named(), any language); "" = no name filter.
@export var monster_name: String = ""
## Only the monsters with this label (RuntimeMonster.has_tag(), see MonsterLabels), e.g. "Undead"; "" = no label filter. WAKE_MONSTERS has it too.
@export var monster_label: String = ""
@export var monster_count: String = ""
@export var monster_condition: int = 4  # MonsterCondition.Kind.ENFEEBLED
@export var monster_damage: int = 3
## How `monster_damage` is read (2026-12-04): POINTS = that many hitpoints; PERCENT_CURRENT / PERCENT_MAX = that percentage (1-100) of each
## monster's current / maximum hitpoints, rounded down but at least 1. Older effects load as POINTS.
enum DamageMode { POINTS, PERCENT_CURRENT, PERCENT_MAX }
@export var monster_damage_mode: DamageMode = DamageMode.POINTS

## HIGHLIGHT_AREA (appended, 2026-11-15): lights up the squares of a HighlightArea drawn in the editor (`target_object_id`) on the map and tells the
## table what to do with them - `message` is the text (blank = "<hero>: place your figure on one of the highlighted squares."; `{hero}` is the
## acting hero, `$1`.. take `message_variables` like Show Message). The squares stay lit until the table confirms. "Climb the tree: on a success you
## land on one of the highlighted squares" = a Test whose pass effects hold this one. Nothing is tracked afterwards - the table moves the figure.

## IF_ELSE (appended, 2026-11-15): when ALL `branch_conditions` hold (empty = always) the effects of `pass_effects` ("then") run, otherwise the
## effects of `fail_effects` ("else"; may be empty). Not to be mixed up with `conditions` below, which decides whether the effect is applied
## at all. Either list can hold any effect, including another If/Else, a Repeat or a Test. See MissionRuntime._run_if_else().
## REPEAT (appended, 2026-11-15) is a "for": the effects of `pass_effects` run `repeat_count` times (a formula like a random spawn's count -
## difficulty, player_count, round_number, the mission's INT variables - blank = 1, at most MAX_REPEATS). `loop_variable_name` (optional, a
## declared INT variable) is set to 1, 2, 3... before each run so the body can use it. When `branch_conditions` are set they are checked before
## every run and the loop stops at the first time they do not hold (a "while" with a limit). See MissionRuntime._run_repeat().
const MAX_REPEATS := 20
@export var branch_conditions: Array[Condition] = []
@export var repeat_count: String = "1"
@export var loop_variable_name: String = ""

## SPAWN_RANDOM_MONSTERS (appended, 2026-11-08) spawns a RANDOM selection of monsters at the MonsterSpawn `target_object_id` - a steady stream of
## enemies so the players cannot stand still and heal up ("move on or die"). How many is `random_spawn_count` (a formula, see below); WHICH comes
## from the same list / group a Spawn Monsters effect uses (`spawn_monsters` or `spawn_group_id`, here a POOL, not an ordered list): every pick is
## a random pool entry (an entry listed twice is twice as likely). Only monsters that are still physically available are picked (the box has a
## limited number of each figure, and of the colour chips - ComponentInventory.MONSTER_COUNTS / COLOR_INDICATOR_COUNTS, minus the ones already on
## the board); entries whose own spawn conditions fail are ignored too. When fewer are available than asked for, whatever is left spawns (maybe
## nothing - then the effect quietly does nothing). Never more than the spawn area has tiles. Surprise (`spawn_unaware`...) works as for Spawn
## Monsters. See MissionRuntime.pick_random_monsters().
## How many monsters: a small formula (LevelFormula: difficulty, player_count, round_number, the mission's INT variables; + - * / % min max clamp ...),
## e.g. "1", "player_count / 2", "1 + difficulty - 2". A blank formula means 1; the result is a whole number between 0 and 20 (LevelFormula.MAX_SHIFT).
@export var random_spawn_count: String = "1"

## SWITCH_TABLE (appended, 2026-11-05) resets the physical table to another Table (see MissionTable): everything of the current Table goes back in the
## box, the monsters are removed, and the target Table is set up and the heroes placed on its start squares. Variables, objectives, loot and wounds
## carry over. The target Table is `target_group_id` (a MissionTable's id, or MAIN_TABLE for the main table); there is no way "back" other than
## another Switch Table effect.
const MAIN_TABLE := "@main"

## ASK_QUESTION (appended) asks the table a yes/no question - the text is `message` (with its $1/$2... `message_variables`),
## "Yes" runs `pass_effects`, "No" runs `fail_effects` (the same two lists a Test uses, no accumulation, no roll).
## Use it for things the app cannot see on the board ("is a hero on tile X?") and let the answer decide what happens next.
## `bot_answer` is what the story bot answers (the game ignores it): RANDOM = yes or no at random (StoryBot.yes_chance), YES / NO = always that answer.
enum BotAnswer { RANDOM, YES, NO }
@export var bot_answer: int = BotAnswer.RANDOM
## ASK_QUESTION with a list of options instead of Yes / No: when not empty the table picks one of these and its effects run (pass_effects,
## fail_effects and bot_answer are then not used; QuestionAnswer.bot_default is the story bot's pick).
@export var answers: Array[QuestionAnswer] = []

## target_object_id value meaning "the prop this action belongs to" - offered as the
## first entry of the object picker, in prop actions only (Remove/Move/Show/Hide Object).
## Resolved by MissionRuntime when the action fires.
const SELF_ID := "@self"

## SHOW_OBJECT (new 2026-10-25) makes a placed prop or floor/underlay tile
## that starts invisible (its `visible` flag off in the Creator) appear on the
## board - the single-piece counterpart of SHOW_STAGE (no setup dialog, no
## group). Reuses target_object_id. See MissionPlayer._show_object().

## SPAWN_MONSTERS (new 2026-09-19) tells the table which monsters to take
## from the box and where on the map to put them - target_object_id is the
## MonsterSpawn's id, spawn_monsters the ordered monster list (see that
## field's own doc). See MissionRuntime.apply_effect()/MissionPlayer.
## _run_monster_spawn().

## MATH only - see Type's own doc above.
enum MathOperator {
	ADD,
	SUBTRACT,
	MULTIPLY,
	DIVIDE,
	MODULO,
}

@export var type: Type = Type.SET_VARIABLE

## Implicit AND (empty = always fires), same convention as every other
## conditions list in this project (Condition's own doc, PropAction.
## conditions) - gates whether this Effect actually executes at all when
## its list is applied. Requested 2026-09-18 as a genuinely general
## mechanism ("can we make effects also conditional... only execute the
## effect if its condition holds"), checked ONCE in
## MissionRuntime.apply_effect() before it branches on `type` - so it
## applies uniformly to all six Effect.Type kinds for free (a SHOW_MESSAGE
## that only narrates once has_key is true, a MOVE_OBJECT that only
## relocates a prop once a puzzle's own variable is set, ...), not just
## SET_VARIABLE. Same "basic power first, no nesting" scope as Condition
## itself - just an implicit-AND array, nothing fancier.
@export var conditions: Array[Condition] = []

## SET_VARIABLE/MATH - which variable this effect writes ("which variable"
## is identical for both, same reuse convention as target_object_id
## covering REMOVE_OBJECT/MOVE_OBJECT).
@export var variable_name: String = ""
## SET_VARIABLE only. Checked against the target variable's declared
## MissionVariable.type at evaluation time, not in the Inspector - see
## Condition's own doc for why.
@export var value: Variant = null

## SHOW_STAGE only - the MissionGroup.id to reveal.
@export var target_group_id: String = ""

## REMOVE_OBJECT/MOVE_OBJECT - the OutlineNode.id (an InteractableEntry or
## TilePlacement - not a MissionGroup, which has no GridMap presence to
## remove/relocate) to erase from the board, or move.
@export var target_object_id: String = ""

## MOVE_OBJECT only - the destination, authored in TILE-SQUARE ("game
## unit") coordinates, the same human-facing unit CreatorStatusBar shows
## while hovering in the Creator (NOT the finer GridMap cell
## InteractableEntry.origin_cell/TilePlacement.origin_cell actually store -
## converted via FootprintRegistry.tile_square_to_fine_far_corner()
## wherever the move actually happens, see MissionRuntime.apply_effect()/
## MissionPlayer's drain of drain_pending_object_moves()). Y is the
## painting LEVEL, unscaled - matches CreatorController.current_level's
## own convention, only X/Z are tile-square-sized. Targeting a pillar
## (tall/mini/medium) lands it at this tile square's far corner
## specifically, not any other sub-tile-resolution position a pillar could
## otherwise occupy - see tile_square_to_fine_far_corner()'s own doc for
## why that's a real, accepted limitation rather than a bug.
@export var target_cell: Vector3i = Vector3i.ZERO

## MOVE_FLOOR_TILE (appended, 2026-11-24): moves the floor tile `target_object_id` by `move_offset` - x / z in tile squares, y in levels
## (a lift: y +1) - and takes along everything standing on it: props whose cells all lie on the tile at its level, tracked hero and monster
## figures on it, monster spawn tiles and highlight squares on it. Refused (nothing moves) when the new place is taken by a floor tile or
## a prop that does not move. See LayeredMap.move_floor_tile() / MissionPlayer._apply_floor_move().
## MOVE_OBJECT_BY (appended, 2026-12-01): moves the prop or hazard `target_object_id` ("Self" in a prop action) by `move_offset` from where it is
## NOW (Move Object goes to a fixed square), so firing it again moves it further. A floor tile moves like MOVE_FLOOR_TILE.
## See MissionPlayer._apply_object_move().
@export var move_offset: Vector3i = Vector3i(0, 1, 0)

## RUN_TEST only - which attribute the player rolls.
@export var test_attribute: PlayerAttribute.Attribute = PlayerAttribute.Attribute.WILL
## RUN_TEST only - successes needed to pass. NEVER shown to the player -
## MissionRuntime._run_test() only ever asks "how many successes", never
## states the target, so the table can't game a retry with foreknowledge.
## Only consulted if pass_effects or fail_effects below is non-empty.
@export var required_successes: int = 0
## RUN_TEST only - fires (recursively, via apply_effects()) if the roll met
## required_successes AND at least one of pass_effects/fail_effects is
## non-empty; a Test with both empty skips the comparison entirely (it's
## accumulate-only - see accumulate_variable_name). Either branch can
## itself contain another RUN_TEST effect - Effect containing Array[Effect]
## is genuinely recursive, same self-referential shape as
## MissionObjective.children.
@export var pass_effects: Array[Effect] = []
@export var fail_effects: Array[Effect] = []
## RUN_TEST only, optional - if set, the RAW rolled successes count is
## ADDED (not set) to this declared INT variable, regardless of pass/fail -
## for a test that's repeated toward a larger cumulative total (e.g. "put
## out the fire" needing 20 successes across several attempts) rather than
## a single pass/fail. Independent of pass_effects/fail_effects - a Test
## can accumulate, branch, both, or (pointlessly) neither.
@export var accumulate_variable_name: String = ""
## RUN_TEST only, needs accumulate_variable_name - pass/fail is decided by the ACCUMULATED total (the variable's value
## after this roll was added) instead of this roll alone: the test passes once the running total reaches
## required_successes, so a test repeated toward a larger goal needs no extra effects after it.
@export var compare_accumulated: bool = false

## SHOW_MESSAGE only - the text shown to the table, e.g. "Donal gave you
## the key to the front door." A plain OK-button popup
## (`PlayerDialog.ask_ok()`, already existed for other purposes) - no
## branching, no variable write of its own, purely narrative. Can
## reference message_variables via $1/$2/... placeholders (new
## 2026-09-19, see that field's own doc) - substituted at evaluation time
## by MissionRuntime._format_message(), e.g. "$1 gave you the key" with
## message_variables[0] == "npc_name".
@export var message_texts: Dictionary = {}
var message: String:
	get:
		return LText.pick(message_texts)
	set(value):
		LText.put(message_texts, value)

## SHOW_MESSAGE only, optional - an ORDERED list of declared variable
## names `message` can reference by position: the first entry is $1, the
## second is $2, and so on. Requested directly: "in our shown message
## dialog text we might want to reference variables... the text can
## contain $1, $2 etc that represent entries in the list... at runtime
## these must be replaced with the actual value of that variable." Any
## declared variable (built-in or custom, any type) is valid here - a
## message is narrative text, not a comparison, so there's no reason to
## restrict this the way MATH's operand pickers restrict to INT. A $N
## with no corresponding entry (out of range, or the list is shorter than
## the text expects) substitutes as nothing at runtime, not literal "$N" -
## see MissionRuntime._format_message()'s own doc.
@export var message_variables: Array[String] = []

## MATH only - the arithmetic operator applied to operand_a/operand_b (see
## MathOperator's own doc above), result written to variable_name.
@export var math_operator: MathOperator = MathOperator.ADD

## MATH only - the first operand. `false` (default) reads
## `math_operand_a_literal`, a plain authored int constant; `true` reads
## `math_operand_a_variable`, a declared INT variable's CURRENT value at
## evaluation time - the Creator's own operand picker only ever offers
## INT-typed variables here ("filtered to the ones of type int"), since a
## math result and both its operands are always plain ints, not the
## general Variant Condition/Effect.value otherwise has to support.
@export var math_operand_a_is_variable: bool = false
@export var math_operand_a_literal: int = 0
@export var math_operand_a_variable: String = ""

## MATH only - the second operand, same shape as operand_a above.
@export var math_operand_b_is_variable: bool = false
@export var math_operand_b_literal: int = 0
@export var math_operand_b_variable: String = ""

## SPAWN_MONSTERS only - ORDERED list of MonsterTemplates (type folder +
## optional name/hitpoints/level; repeats of a type allowed). The first monster goes on tile 1 of the
## target MonsterSpawn (target_object_id), the second on tile 2, and so on.
## Extras beyond the spawn's tile count are reported to the table as having
## no free spawn tile. A 2x2 monster (Centurion) uses its tile as its far
## corner and covers the three tiles toward -X/-Z, same convention as
## FootprintRegistry's footprints.
@export var spawn_monsters: Array[MonsterTemplate] = []
## SPAWN_MONSTERS only - the id of a MonsterGroup (MissionData.monster_groups) to spawn INSTEAD of `spawn_monsters` ("" = this effect's own
## list). The two are mutually exclusive: with a group set, the own list is not used (and is kept empty by the editor). Use
## MissionData.monsters_for(effect) to get the list that applies.
@export var spawn_group_id: String = ""
## SPAWN_MONSTERS only - a SURPRISE: the monsters spawn UNAWARE. The players can see them (positions, hitpoints...) but they are skipped in the
## monster phase (no attack, no tactic) until they wake up. The whole spawn (this effect firing) is one group: they all wake together.
@export var spawn_unaware: bool = false
## They wake when ALL of these hold (checked at the start of every monster phase and after every player action; empty = never by conditions).
@export var spawn_wake_conditions: Array[Condition] = []
## Any hero attack on one of them wakes the whole group (default), and/or any status condition put on one of them.
@export var spawn_wake_on_attack: bool = true
@export var spawn_wake_on_status: bool = true
## While unaware the heroes cannot attack them: they have to be woken first (a condition, a Wake Monsters effect...). Off = as before.
@export var spawn_blocks_attacks: bool = false
## WAKE_MONSTERS (new 2026-10-31) wakes unaware monsters (and so their whole group): the monsters of the group `spawn_group_id`, or those spawned at
## the MonsterSpawn `target_object_id`, or - both empty - every unaware monster. See MissionRuntime.apply_effect().

## LOOT (new 2026-10-22) - what the party finds in a chest, a bookshelf, a tree...: it goes to the party's inventory (the mission's
## collected loot, paid to the campaign when the mission is won, exactly like a monster's loot). Everything is optional; a popup
## tells the table what was found (loot_title is the heading in the quest log, loot_text a custom line before the list).
## LootMaterials key -> count: the 17 crafting materials, and gold under LootMaterials.GOLD.
@export var loot_materials: Dictionary = {}
## Card ids found: weapons, B/C parts, runes and armor (the game's ids, RecipeData.card_kind() tells which kind). The party owns them
## afterwards (a campaign mission; a plain mission only shows them).
@export var loot_cards: Array[String] = []
## Recipe ids (RecipeData) the party learns.
@export var loot_recipes: Array[String] = []
## RANDOM RECIPES (new 2026-11-15) - besides the fixed loot_recipes the chest can hand out recipes drawn at random when it is opened, taking the
## party's inventory into account (CampaignState.draw_random_recipes()): never one the party owns or that has nothing left to make, never one
## already dropped earlier in this mission. `random_recipe_count` is a formula like the random spawn's (difficulty, player_count, round_number,
## the mission's INT variables); BLANK = no random recipes. Which ones: tier weights (index 0 = tier 1, like a recipe shop's), a gold value band
## (0 = no limit) and a kind filter. `random_recipe_fit` leans the draw toward what the party can use (upgrades of owned cards, the weapon types of
## the heroes in the party, recipes whose materials it already holds). With nothing to draw the chest gives some gold instead (when on).
enum RecipeKind { ALL, WEAPON, WEAPON_PART, ARMOR, CONSUMABLE, TRINKET }
enum RecipeFit { OFF, MILD, STRONG }
@export var random_recipe_count: String = ""
@export var random_recipe_tier_weights: Array[int] = [50, 30, 15, 4, 1]
@export var random_recipe_min_price: int = 0
@export var random_recipe_max_price: int = 0
@export var random_recipe_kind: RecipeKind = RecipeKind.ALL
@export var random_recipe_fit: RecipeFit = RecipeFit.MILD
@export var random_recipe_gold_fallback: bool = true
## True when this LOOT effect gives nothing at all (no gold, materials, cards, recipes, usable items or random recipes).
func loot_is_empty() -> bool:
	return loot_materials.is_empty() and loot_cards.is_empty() and loot_recipes.is_empty() and loot_usable.is_empty() and random_recipe_count.strip_edges() == ""


## Consumable ids (ConsumableData) the party can use during THIS mission only: not added to the inventory, the popup tells the table to put
## them in their play area. Repeats are counted.
@export var loot_usable: Array[String] = []
## Heading of the popup / quest log entry ("Chest"), blank = "Loot".
@export var loot_title_texts: Dictionary = {}
var loot_title: String:
	get:
		return LText.pick(loot_title_texts)
	set(value):
		LText.put(loot_title_texts, value)
## A custom line shown above the list ("Under the rotten planks you find...").
@export var loot_text_texts: Dictionary = {}
var loot_text: String:
	get:
		return LText.pick(loot_text_texts)
	set(value):
		LText.put(loot_text_texts, value)
## Show the popup. Off = the loot is added silently.
@export var loot_show_popup: bool = true


## The effect lists nested in this one (the branches of a Test, a question, an If, a Repeat, an escape, and a question's options) - for
## code that walks every effect.
func nested_lists() -> Array:
	var lists: Array = [pass_effects, fail_effects]
	for answer in answers:
		lists.append(answer.effects)
	for step in encounter_steps:
		for answer in step.answers:
			lists.append(answer.effects)
	if ally != null:
		lists.append(ally.defeat_effects)
	lists.append(ally_defeat_effects)
	return lists


func encounter_new_step_id() -> String:
	var step_id := "es_%d" % encounter_next_step
	encounter_next_step += 1
	return step_id


## The background picture of an encounter as a texture (null when there is none or it cannot be read). Decoded each time it is asked for.
func encounter_texture() -> Texture2D:
	var image := decode_picture(encounter_image)
	return ImageTexture.create_from_image(image) if image != null else null


## A picture file's bytes (JPG, PNG or WEBP, told apart by their first bytes) as an Image; null when unreadable or larger than 8192 px.
static func decode_picture(bytes: PackedByteArray) -> Image:
	if bytes.size() < 12:
		return null
	var image := Image.new()
	var error := ERR_FILE_UNRECOGNIZED
	if bytes[0] == 0xFF and bytes[1] == 0xD8:
		error = image.load_jpg_from_buffer(bytes)
	elif bytes[0] == 0x89 and bytes[1] == 0x50:
		error = image.load_png_from_buffer(bytes)
	elif bytes.slice(0, 4).get_string_from_ascii() == "RIFF" and bytes.slice(8, 12).get_string_from_ascii() == "WEBP":
		error = image.load_webp_from_buffer(bytes)
	if error != OK or image.is_empty() or image.get_width() > 8192 or image.get_height() > 8192:
		return null
	return image


## A picture file on disk made ready for an encounter: scaled down to fit ENCOUNTER_MAX_SIZE and stored as JPG bytes. Empty on failure.
static func encounter_picture_from_file(path: String) -> PackedByteArray:
	var image := Image.load_from_file(path)
	if image == null or image.is_empty() or image.get_width() > 8192 or image.get_height() > 8192:
		return PackedByteArray()
	var factor := minf(1.0, minf(float(ENCOUNTER_MAX_SIZE.x) / image.get_width(), float(ENCOUNTER_MAX_SIZE.y) / image.get_height()))
	if factor < 1.0:
		image.resize(maxi(1, roundi(image.get_width() * factor)), maxi(1, roundi(image.get_height() * factor)), Image.INTERPOLATE_LANCZOS)
	if image.detect_alpha() != Image.ALPHA_NONE:
		image.convert(Image.FORMAT_RGB8)
	return image.save_jpg_to_buffer(0.86)
