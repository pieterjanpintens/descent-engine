class_name MissionRuntime
extends RefCounted

## The live variable registry + evaluator for one playthrough - the runtime
## container MissionData's own class doc says explicitly doesn't exist yet
## ("the story layer's own runtime ... is deliberately NOT part of this
## resource"). Constructed once by MissionPlayer._ready() from the loaded
## MissionData; not persisted, not saved back.
##
## Holds every variable's live value in one flat Dictionary - both
## MissionData.custom_variables (seeded from their default_value at
## construction) and the runtime's own built-ins (round_number/player_count,
## kept in sync via sync_builtins()) live in the same dictionary, evaluated
## identically by Condition/Effect - matching MissionVariable's own doc
## ("built-ins ... use this same shape but aren't authored here").
##
## apply_effect()/apply_effects() genuinely AWAIT now (new 2026-09-14, for
## Effect.Type.RUN_TEST - see that field group's own doc and _run_test()
## below), which makes them, and everything that calls them, real GDScript
## coroutines: _fire_triggers()/_check_current_objectives() ->
## evaluate_checkpoint()/fire_event() -> fire_prop_action(). Every one of
## those needed `await` added at its own call site once this rippled
## through - Godot's parser hard-errors ("Function is a coroutine, so it
## must be called with 'await'") on any call site that's missed, so this
## is self-checking, not a silent-breakage risk.

## Events the game itself fires (besides a prop action's id): a trigger can listen to them. `BUILTIN_EVENTS` = id -> the text the Triggers editor shows.
const EVENT_MONSTER_DEFEATED := "monster_defeated"
const EVENT_MONSTER_ESCAPED := "monster_escaped"
const EVENT_ALLY_DEFEATED := "ally_defeated"
const EVENT_MONSTER_HURT := "monster_hurt"  ## re-checks the objectives after a monster's hurt effects; not offered to triggers
const EVENT_HERO_WOUNDED := "hero_wounded"
## A hero's attack on a monster was resolved (hit or not, killing or not). A trigger can narrow it down to some monsters
## (MissionTrigger.attack_*), see fire_monster_attacked().
const EVENT_MONSTER_ATTACKED := "monster_attacked"
## The events that are about one monster: a trigger on them can be narrowed down to some monsters (MissionTrigger.monster_*).
const MONSTER_EVENTS: Array[String] = [EVENT_MONSTER_ATTACKED, EVENT_MONSTER_DEFEATED]
const BUILTIN_EVENTS := {
	EVENT_HERO_WOUNDED: "A hero is wounded",
	EVENT_MONSTER_ATTACKED: "A monster is attacked",
	EVENT_MONSTER_DEFEATED: "A monster is defeated",
	EVENT_MONSTER_ESCAPED: "A monster escapes",
	EVENT_ALLY_DEFEATED: "An ally is defeated",
}

const BUILTIN_TYPES := {
	"round_number": MissionVariable.Type.INT,
	"player_count": MissionVariable.Type.INT,
	"affliction_damage": MissionVariable.Type.INT,
	"difficulty": MissionVariable.Type.INT,  ## 1-4 (Difficulty), read-only: the player chooses it
	"monsters_on_the_map": MissionVariable.Type.INT,  ## how many monsters are on the board right now, read-only (kept in step with `monsters`)
	"party_wounds": MissionVariable.Type.INT,  ## the wounds of all heroes together, read-only (kept in step with `hero_wounds`); a hero is lost at 3 wounds
	"active_hero": MissionVariable.Type.STRING,  ## the hero whose action's effects are running (nobody: hero 1), read-only - for conditions and $1 in texts
	"other_hero": MissionVariable.Type.STRING,  ## a hero who is not the active hero (HeroTags: the first in hero-number order; nobody acting: hero 2), read-only
	"ai_bot": MissionVariable.Type.BOOL,  ## true only while the editors' story bot plays (StoryBot): lets a mission make puzzles easier for it; read-only, false in real play
	"overlord_available": MissionVariable.Type.BOOL,  ## somebody (a player or the app) plays the overlord in this game (Overlord); read-only
}

## Built-ins an Effect MAY write (the rest are runtime-owned). `affliction_damage`
## is the damage an Afflicted monster takes at the start of the monster phase -
## a runtime variable so a mission can raise/lower it ("by default 4 but can be
## increased / decreased").
const WRITABLE_BUILTINS := ["affliction_damage"]
const DEFAULT_AFFLICTION_DAMAGE := 4

## An Exposed monster takes this many percent extra damage (rounded down).
const EXPOSED_DAMAGE_PERCENT := 20

var mission: MissionData

## The per-check debug prints (evaluate_condition / first_available_action) were
## added while chasing a real bug; callers that check availability in bulk
## (InteractionLabels, every few frames) switch this off for their pass so the
## console isn't flooded. Everything else keeps the prints.
var log_evaluations: bool = true
var _variables: Dictionary = {}  # String -> Variant
## {variable name: label} of the variables that count the monsters with a label (undead_on_the_map, see MonsterLabels.count_variables()): read-only
## whole numbers, kept in step with `monsters` like monsters_on_the_map.
var _label_counts: Dictionary = {}
var _formula_names: Array[String] = []  # what a formula can use (LevelFormula.variables()), looked up once: the mission's variables stay the same in play

## Assigned externally by MissionPlayer._ready() right after construction
## (same "runtime-constructed object, plain var, no @export/NodePath"
## pattern already used for interaction_dock.mission_runtime), NOT held
## since this class's original construction. A deliberate, narrow
## exception to "MissionRuntime has no scene/UI access" (true for
## everything else here - see Effect.Type.SHOW_STAGE/REMOVE_OBJECT's own
## "queue an id, let the caller act on it" pattern): a RUN_TEST effect
## must ask a question and branch on the answer BEFORE the rest of its
## effects list can be applied, which can't be deferred to "the caller
## sorts it out afterward" the way Show Stage/Remove Object can - see
## _run_test() below and this class's own doc for the full reasoning.
var dialog: PlayerDialog

## Objectives-DAG traversal state - each entry is a set of mutually
## exclusive candidate MissionObjective nodes currently being watched.
## Starts as one singleton group per root in mission.objectives (roots are
## independent of each other, not siblings - see MissionObjective's own
## doc). When a group's winner resolves, the WHOLE group is replaced by
## its winner's children (a fresh group of new candidates) - this is what
## makes "first sibling to satisfy its conditions wins, the rest are
## dropped" correct without needing parent-pointers on MissionObjective:
## losing siblings are never explicitly "closed", they simply stop being
## reachable once their group is replaced.
var _current_groups: Array = []  # Array[Array[MissionObjective]]


func _init(p_mission: MissionData) -> void:
	mission = p_mission
	_variables["affliction_damage"] = DEFAULT_AFFLICTION_DAMAGE
	_variables["difficulty"] = Difficulty.DEFAULT
	_label_counts = MonsterLabels.count_variables(mission)
	_formula_names = LevelFormula.variables(mission)
	_sync_monster_count()
	_variables["party_wounds"] = 0
	_variables["ai_bot"] = false
	_variables["overlord_available"] = false
	_variables["active_hero"] = ""
	_variables["other_hero"] = ""
	monsters_changed.connect(_sync_monster_count)  # every spawn, defeat, restore and clear goes through this signal
	for variable in mission.custom_variables:
		var coerced: Variant = _coerce(variable.default_value, variable.type)
		if typeof(coerced) == TYPE_NIL:
			push_warning("MissionVariable '%s' default_value doesn't match its declared type - using a zero value" % variable.name)
			coerced = _zero_value(variable.type)
		_variables[variable.name] = coerced

	for root in mission.objectives:
		_current_groups.append([root])
	_warn_on_cycles()


func sync_builtins(round_number: int, player_count: int) -> void:
	_variables["round_number"] = round_number
	_variables["player_count"] = player_count


## The difficulty (1-4) of this game: the built-in variable `difficulty`, and the level shift of every monster that spawns from now on.
func set_difficulty(value: int) -> void:
	_variables["difficulty"] = Difficulty.clamped(value)


func difficulty() -> int:
	return Difficulty.clamped(int(_variables.get("difficulty", Difficulty.DEFAULT)))


func get_variable(name: String) -> Variant:
	return _variables.get(name)


func set_variable(name: String, value: Variant) -> void:
	_variables[name] = value


# ---------------------------------------------------------------- save/load

## Every variable's live value (custom + builtins), for SaveGame - see that
## class's own doc for why the mission's own progress doesn't need a
## separate mechanism the way this does.
## Presets a declared custom variable from outside before play starts (the campaign handing a value over,
## see MissionVariableMap) - the same type check as an effect; unknown names and mismatches are skipped.
func preset_variable(variable_name: String, value: Variant) -> void:
	var declared: int = _declared_type(variable_name)
	if declared == -1 or BUILTIN_TYPES.has(variable_name) or _label_counts.has(variable_name):
		push_warning("Can't preset '%s': not a declared custom variable" % variable_name)
		return
	var coerced: Variant = _coerce(value, declared as MissionVariable.Type)
	if typeof(coerced) == TYPE_NIL:
		push_warning("Can't preset '%s': the value doesn't match its type" % variable_name)
		return
	_variables[variable_name] = coerced


## The built-in `monsters_on_the_map`: how many monsters are on the board, and the same per label. Always follows the registry, so a saved or restored value is never stale.
func _sync_monster_count() -> void:
	_variables["monsters_on_the_map"] = monsters.size()
	for variable_name: String in _label_counts:
		var label: String = _label_counts[variable_name]
		_variables[variable_name] = monsters.filter(func(monster: RuntimeMonster) -> bool: return MonsterLabels.has(monster.tags, label)).size()


## The built-in `party_wounds`: every hero's wounds added up. Call it after `hero_wounds` was replaced wholesale (a resumed save).
func sync_wound_count() -> void:
	var total := 0
	for slot in hero_wounds:
		total += int(hero_wounds[slot])
	_variables["party_wounds"] = total


func get_variables_state() -> Dictionary:
	return _variables.duplicate()


func load_variables_state(state: Dictionary) -> void:
	_variables = state.duplicate()
	if not _variables.has("overlord_available"):
		_variables["overlord_available"] = false
	if not _variables.has("ai_bot"):  # a save from before the variable existed
		_variables["ai_bot"] = false
	_sync_monster_count()
	sync_wound_count()
	_sync_hero_variables()


## Puts saved variable values onto a mission that may have been edited since (a debug snapshot, see MissionProgress): a
## variable the mission still declares with the same type gets its value, a new one keeps its default, one that is gone
## or changed type is skipped. Returns what could not be matched, for the report.
func restore_variables_checked(state: Dictionary) -> Array[String]:
	var report: Array[String] = []
	for variable_name: String in state:
		if BUILTIN_TYPES.has(variable_name):
			_variables[variable_name] = state[variable_name]
			continue
		if _label_counts.has(variable_name):
			continue  # counted again below
		var declared: int = _declared_type(variable_name)
		if declared == -1:
			report.append(tr("Variable '%s' no longer exists (it was %s).") % [variable_name, str(state[variable_name])])
			continue
		var coerced: Variant = _coerce(state[variable_name], declared as MissionVariable.Type)
		if typeof(coerced) == TYPE_NIL:
			report.append(tr("Variable '%s' changed type - it has its default again.") % variable_name)
			continue
		_variables[variable_name] = coerced
	_sync_monster_count()
	sync_wound_count()
	return report


## Replaces the live monster registry wholesale (SaveGame.monsters, each a
## RuntimeMonster.to_dict()) and re-derives _next_monster_number from the
## restored ids ("monster_N") so a monster spawned after loading never
## collides with one that already existed - no separate save field needed
## for it. Fires monsters_changed so the M view picks it up.
func restore_monsters(dicts: Array[Dictionary]) -> void:
	monsters.clear()
	for d in dicts:
		var restored := RuntimeMonster.from_dict(d)
		restored.enfeeble_extra_percent = _enfeeble_extra()
		monsters.append(restored)
	for monster in monsters:
		var parts := monster.id.split("_")
		if parts.size() == 2 and parts[0] == "monster" and parts[1].is_valid_int():
			_next_monster_number = maxi(_next_monster_number, int(parts[1]) + 1)
		_next_spawn_batch = maxi(_next_spawn_batch, monster.spawn_batch + 1)
	monsters_changed.emit()


## The DAG traversal frontier (_current_groups), as MissionObjective ids -
## a save can't embed direct object references across a reload the way an
## in-memory Array can, since a fresh MissionData load produces entirely new
## MissionObjective instances (this is exactly why OutlineNode/MissionObjective
## carry a stable `id` at all - see that field's own doc).
func get_current_objective_ids() -> Array:
	var result: Array = []
	for group: Array in _current_groups:
		var ids: Array[String] = []
		for node: MissionObjective in group:
			ids.append(node.id)
		result.append(ids)
	return result


## The inverse of get_current_objective_ids() - resolves each id back to the
## REAL MissionObjective instance living in `mission`'s own DAG (via
## MissionData.find_objective_by_id()), so evaluate_checkpoint()/fire_event()
## keep mutating the same objects the mission itself was saved with. A group
## that resolves to nothing (e.g. authoring changed since the save) is
## dropped rather than left empty; if everything drops, the roots-only
## seeding from _init() is left in place instead of being cleared out.
## Returns how many ids could not be found any more (an edited mission).
func load_current_objective_ids(ids: Array) -> int:
	var groups: Array = []
	var dropped := 0
	for id_list: Array in ids:
		var group: Array = []
		for id in id_list:
			var node := mission.find_objective_by_id(id)
			if node != null:
				group.append(node)
			else:
				dropped += 1
		if not group.is_empty():
			groups.append(group)
	if not groups.is_empty():
		_current_groups = groups
	return dropped


func evaluate_condition(condition: Condition) -> bool:
	var declared: int = _declared_type(condition.variable_name)
	if declared == -1:
		push_warning("Condition references unknown variable '%s'" % condition.variable_name)
		return false
	var target: Variant = _coerce(condition.value, declared as MissionVariable.Type)
	if typeof(target) == TYPE_NIL:
		push_warning("Condition value for '%s' doesn't match its declared type" % condition.variable_name)
		return false
	var current: Variant = _variables.get(condition.variable_name)
	var result: bool = condition.holds_for(current, target)
	if log_evaluations:
		print("MissionRuntime.evaluate_condition: '%s' %s %s -> current=%s (%s) => %s" % [condition.variable_name, Condition.Operator.keys()[condition.operator], target, current, typeof(current), result])
	return result


## Implicit AND across every entry - an empty array is vacuously true.
func evaluate_conditions(conditions: Array[Condition]) -> bool:
	for condition in conditions:
		if not evaluate_condition(condition):
			return false
	return true


## Returns the first PropAction in `entry.actions` whose own `conditions`
## currently hold (implicit AND, empty = always available), or null if
## none do - including an empty `actions` list. "First" by declared
## array order - PropAction has no priority field of its own (unlike
## MissionTrigger/MissionObjective), since a multi-action picker UI
## doesn't exist yet; array order is the only ordering that currently
## means anything. PlayerInteractionController uses this to decide both
## whether a prop is currently interactable at all, and which action
## actually fires on drop.
func first_available_action(entry: InteractableEntry, hero_slot: int = -1) -> PropAction:
	for action in entry.actions:
		if action.allows_hero(hero_slot) and evaluate_conditions(action.conditions) and not (action.single_shot and action.already_used):
			return action
	if log_evaluations:
		print("MissionRuntime.first_available_action: '%s' (%d action(s) authored) - none currently available" % [entry.reference_name if entry.reference_name != "" else entry.mesh_item_name, entry.actions.size()])
	return null


## Every action in `entry.actions` whose own `conditions` currently hold -
## the full candidate list for a picker UI (see PlayerInteractionController.
## _offer_actions()), unlike first_available_action() above which only
## returns the first (cheaper existence check, used to decide whether a
## prop is interactable at all) AND additionally skips an exhausted
## single-shot action. This list deliberately does NOT filter out an
## exhausted single_shot action (single_shot and already_used) - the
## picker is meant to still SHOW it, just disabled (see PropAction's own
## doc), so the player can see it's been used rather than have it silently
## vanish. Order matches entry.actions' own declared order.
func available_actions(entry: InteractableEntry, hero_slot: int = -1) -> Array[PropAction]:
	var result: Array[PropAction] = []
	for action in entry.actions:
		if action.allows_hero(hero_slot) and evaluate_conditions(action.conditions):
			result.append(action)
	return result


## Queued Effect.Type.SHOW_STAGE targets from the most recent
## apply_effect()/apply_effects() pass(es), drained by
## drain_pending_stage_reveals() below. A RefCounted with no scene/UI
## access (see this class's own doc) can't itself await a dialog or touch
## LayeredMap when a Show Stage effect fires, so it just collects the
## target group id for the caller (MissionPlayer) to act on afterward -
## same "return a value, let the caller decide" shape
## _check_current_objectives() already uses for ending the game.
var _pending_stage_reveals: Array[String] = []

## Queued Effect.Type.REMOVE_OBJECT targets, same shape/reasoning as
## _pending_stage_reveals above - drained by
## drain_pending_object_removals() below.
var _pending_object_removals: Array[String] = []

## Queued Effect.Type.SHOW_OBJECT targets (object ids), drained by
## drain_pending_object_shows() - same reasoning as _pending_object_removals.
var _pending_object_shows: Array[String] = []
## Same for Effect.Type.HIDE_OBJECT.
var _pending_object_hides: Array[String] = []
## The prop whose PropAction is firing right now (what Effect.SELF_ID means), "" outside one.
var _self_object_id: String = ""

## Queued Effect.Type.MOVE_OBJECT targets, same shape/reasoning as
## _pending_object_removals above - a Dictionary (not a bare String) since
## a move needs BOTH the object id AND its destination, drained by
## drain_pending_object_moves() below. Keys: "id" (String), "cell"
## (Vector3i, tile-square units - see Effect.target_cell's own doc), or
## "offset" (MOVE_FLOOR_TILE) / "by" (MOVE_OBJECT_BY) instead of "cell".
var _pending_object_moves: Array[Dictionary] = []

## SPAWN_MONSTERS effects waiting for MissionPlayer to act on them (it has
## the dialogs/scene access, this class doesn't) - see
## drain_pending_monster_spawns(). Keys: "spawn_id" (String), "monsters"
## (Array[String] of monster folders, in spawn-tile order).
var _pending_monster_spawns: Array[Dictionary] = []
## HIGHLIGHT_AREA effects waiting for MissionPlayer (drain_pending_highlights()). Keys: "area_id", "hero" (the acting hero's name, may be ""),
## "message" and "variables" (the effect's text and its $N variable names, see highlight_text()).
var _pending_highlights: Array[Dictionary] = []

## How many attacks each hero slot has made against monsters (slot -> count),
## counted by resolve_attack() - what the Suppress target rule follows. Saved
## with the game (SaveGame.hero_attacks_made).
var hero_attacks_made: Dictionary = {}
## The same per round (slot -> attacks this round): trinkets like Mana Weave look at the hero's first attack of a round. Cleared when the
## monster phase ends; saved with the game.
var hero_attacks_round: Dictionary = {}
## slot -> prop actions fired this round (Mage-Sight Goggles look at the first one); cleared when the monster phase ends; saved.
var hero_interactions_round: Dictionary = {}
## Undying Skull outside a campaign: enemy type (folder) -> defeats by a wearer this mission.
var skull_counts: Dictionary = {}

## How many times monsters have targeted each hero slot (slot -> count), recorded by
## choose_target() - what the Focus/Spread target rules follow. Saved with the game.
var hero_times_targeted: Dictionary = {}

## Each hero slot's WOUNDS (slot -> 0..HERO_WOUND_LIMIT). Hero hit points are physical
## and not tracked: when a hero drops to zero the table reports it (the "wound hero"
## action, HeroesDialog). 1 wound = wounded, 2 = heavily wounded, the HERO_WOUND_LIMIT-th
## (third) wound loses the game (MissionPlayer). Saved with the game.
const HERO_WOUND_LIMIT := 3
var hero_wounds: Dictionary = {}
## POSITION TRACKING (a campaign option, Campaign.track_positions): the app knows where the heroes stand and moves the monsters itself.
## `hero_positions`: hero slot -> square (x, height, z, 0-based game units); a hero not in it has not been put on the board yet. The
## monsters keep their own square (RuntimeMonster.position). Saved with the mission save.
var track_positions: bool = false
var hero_positions: Dictionary = {}
## hero slot -> the name of the injury card the hero holds (see Injuries). Saved with the game.
var hero_injuries: Dictionary = {}

## Which trinket each hero wears this mission: hero slot -> {"id": base trinket id, "upgraded": bool} (equipped at embark). Nothing applies a
## trinket's effect yet; the data is here for when they are automated.
var hero_trinkets: Dictionary = {}


## The heroes wearing trinket `trinket_id`: [{"slot": int, "upgraded": bool}] (normally one - a trinket is one card).
func trinket_wearers(trinket_id: String) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for slot in hero_trinkets:
		var worn: Dictionary = hero_trinkets[slot]
		if str(worn.get("id", "")) == trinket_id:
			found.append({"slot": int(slot), "upgraded": bool(worn.get("upgraded", false))})
	return found


## Whether any hero wears `trinket_id`: 0 = nobody, 1 = the basic side, 2 = the "+" side (global trinkets work for the whole party).
func trinket_level(trinket_id: String) -> int:
	var level := 0
	for wearer in trinket_wearers(trinket_id):
		level = maxi(level, 2 if wearer["upgraded"] else 1)
	return level


## Mage-Sight Goggles: after the wearer's FIRST fired prop action of a round (its effects have been applied) there is a chance (30% / 50% on "+")
## of an additional action, reported in a popup. Called by PlayerInteractionController once the action has fired.
func interaction_boon(hero_name: String) -> void:
	for wearer in trinket_wearers("TRINKET18_ID"):
		var slot: int = wearer["slot"]
		if HeroCatalog.slot_name(slot) != hero_name:
			continue
		var count := int(hero_interactions_round.get(slot, 0)) + 1
		hero_interactions_round[slot] = count
		if count == 1 and randf() * 100.0 < (50.0 if wearer["upgraded"] else 30.0) and dialog != null:
			await dialog.ask_ok(func() -> String: return tr("Mage-Sight Goggles - %s gains an additional action!") % hero_name, true, false, "Mage-Sight Goggles")


## Heart Thorn Root: Enfeebled monsters deal 10 percentage points less on top of the usual 20.
func _enfeeble_extra() -> int:
	return 10 if trinket_level("TRINKET17_ID") > 0 else 0


## Weapon part abilities (PartEffectRunner): how often each card's ability has triggered this mission (base part id ->
## count, for "every 5th time"), and the extra affliction damage added for THIS round (cleared when the monster phase
## ends). Both saved with the game.
var part_trigger_counts: Dictionary = {}
var affliction_bonus_round: int = 0

## Every live spawned monster (new 2026-09-19), registered by
## register_monster(). Emits monsters_changed on any add/remove so the M
## monster view can rebuild.
var monsters: Array[RuntimeMonster] = []
var _next_monster_number: int = 1
var _next_spawn_batch: int = 1
signal monsters_changed
## An Overlord Cards effect fired; the Overlord (if there is one) listens.
signal overlord_cards_changed(added: Array[String], removed: Array[String])
## The Overlord, when somebody plays it (weak: it holds this runtime). The read-only variable overlord_available says the same to a mission.
var overlord_ref: WeakRef
## Asked right before an effect that shows a dialog (message, test, question, loot) while board changes from earlier
## effects of the same list are still queued (a Show Stage, a spawn...): the owner with scene access (MissionPlayer)
## carries them out and calls mark_world_flushed(), so the effects happen in the order they are listed.
signal world_flush_requested
signal world_flushed
var _world_flushed := false
## A hero or monster changed square (position tracking).
signal positions_changed
## Light up these tile squares (1-based) while a dialog is shown (MOVE_MONSTERS); an empty list = put them out again.
signal spots_requested(cells: Array[Vector3i])
## Unaware monsters woke up (the whole group at once): (the monsters, why: "attack", "status", "conditions" or "effect"). MissionPlayer tells the table.
signal monsters_woke(woken: Array, reason: String)
## A monster was defeated and removed (every way of defeating one ends in release_monster()).
signal monster_defeated(monster: RuntimeMonster)
## A monster dropped below its threshold (MonsterTemplate.health_triggers): the listener runs run_hurt_effects() once the table has seen the damage.
signal monster_hurt(monster: RuntimeMonster)
## The hero wearing the Tarnished Brooch defeated the Brooch's monster with an attack.
signal brooch_defeated(monster: RuntimeMonster)
## An enemy was defeated by a hero wearing the Undying Skull (hero slot given).
signal skull_kill(monster: RuntimeMonster, hero_slot: int)
## The Brooch's monster has spawned in this mission already (once per mission; saved with the game).
var brooch_spawned := false
## A defeated monster's loot went to the party: (monster display name, text for the table, e.g. "Metal, Terros").
## Something the party gained that feats count: crafting materials (a total number), consumables (looted usable ones) and recipes (ids).
signal items_gained(materials: int, consumables: int, recipes: Array)
signal loot_collected(monster_name: String, text: Callable, usable_text: Callable)  ## the texts are builders (language-proof for the quest log, see LogText); an invalid Callable = none
## Materials the party has taken from defeated monsters this mission (LootMaterials key -> count). Handed to the
## campaign when the mission is WON (CampaignState.apply_result()); saved with the game.
var collected_loot: Dictionary = {}
## Extra lines for the next "Time passes" dialog (abilities that change what the heroes may do in that step); shown once.
var time_passes_notes: Array[String] = []
## The groups revealed, pieces removed and moved so far, in order (MissionProgress entries) - what a debug snapshot needs to
## put the same changes on an edited mission again. Written by MissionPlayer where they happen.
var world_log: Array[Dictionary] = []
## Remembrance Hilt: the first hero wounded this round gets this health instead (0 = none); cleared when the monster
## phase ends (MissionPlayer._apply_wound() shows it and clears it earlier).
var wound_health_override: int = 0


## How many levels `template` is moved when it spawns now: its own formula, else the mission's, else LevelFormula.DEFAULT, calculated from the
## difficulty, the player count, the round, the monster's authored level and the mission's INT variables. A broken formula shifts nothing
## (and warns), so a typo can never stop a mission.
func monster_level_shift(template: MonsterTemplate) -> int:
	var formula := template.level_formula.strip_edges()
	if formula == "":
		formula = mission.level_formula.strip_edges()
	var values := {"level": template.level}
	for variable_name in _formula_names:
		if not values.has(variable_name):
			values[variable_name] = int(_variables.get(variable_name, 0))
	var result := LevelFormula.evaluate(formula, values)
	if not result["ok"]:
		push_warning("Level formula '%s' of monster '%s': %s" % [formula, template.folder, result["error"]])
	return int(result["shift"])


## How many monsters a SPAWN_RANDOM_MONSTERS effect asks for now: its formula over difficulty, player_count, round_number and the mission's INT
## variables (blank = 1). A broken formula gives 0 (and warns) so a typo can never stop a mission.
func random_spawn_count(effect: Effect) -> int:
	var values := {}
	for variable_name in _formula_names:
		if variable_name != "level":  # there is no single monster whose level could be meant
			values[variable_name] = int(_variables.get(variable_name, 0))
	var result := LevelFormula.evaluate_count(effect.random_spawn_count, values)
	if not result["ok"]:
		push_warning("Random spawn count '%s': %s" % [effect.random_spawn_count, result["error"]])
	return int(result["count"])


## Whether one more figure of type `folder` could still be put on the board, with `extra_by_type` (folder -> count) and `extra_total` already
## picked but not registered yet: the box holds a limited number of each monster (ComponentInventory.MONSTER_COUNTS) and the colour chips are
## limited too (a type needs a colour of its own, every colour has a limited number of chips). Monsters on the board count.
func can_field_another(folder: String, extra_by_type: Dictionary = {}, extra_total: int = 0) -> bool:
	var of_type := int(extra_by_type.get(folder, 0))
	for monster in monsters:
		if monster.folder == folder:
			of_type += 1
	var physical := ComponentInventory.get_monster_count(folder)
	if physical >= 0 and of_type >= physical:
		return false
	var colours := MonsterChip.Chip.values()
	if of_type >= colours.size():  # one chip colour per monster of a type
		return false
	var chips_total := 0
	for chip in colours:
		var per_colour := ComponentInventory.get_color_indicator_count(MonsterChip.key(chip))
		if per_colour < 0:
			chips_total = -1
			break
		chips_total += per_colour
	return chips_total < 0 or monsters.size() + extra_total < chips_total


## The monsters a SPAWN_RANDOM_MONSTERS effect spawns now: `random_spawn_count()` picks, each a random entry of the effect's pool (its monster
## list or group) among those that are still available - spawn conditions hold, a base template, a known figure, and (see can_field_another())
## a figure left in the box and a chip colour left. Fewer when the pool runs dry, never more than the spawn area has tiles. Empty = nothing spawns.
func pick_random_monsters(effect: Effect) -> Array[MonsterTemplate]:
	var picked: Array[MonsterTemplate] = []
	var spawn := mission.find_node_by_id(effect.target_object_id) as MonsterSpawn
	if spawn == null:
		push_warning("Random spawn references an unknown monster spawn '%s' - skipped" % effect.target_object_id)
		return picked
	var pool: Array[MonsterTemplate] = []
	for entry in mission.monsters_for(effect):
		if entry.base_archetype != null and not MonsterDisplay.find_monster(entry.folder).is_empty() and evaluate_conditions(entry.conditions):
			pool.append(entry)
	var wanted := mini(random_spawn_count(effect), spawn.cells.size())
	var by_type := {}
	while picked.size() < wanted and not pool.is_empty():
		var choices: Array[MonsterTemplate] = []
		for entry in pool:
			if can_field_another(entry.folder, by_type, picked.size()):
				choices.append(entry)
		if choices.is_empty():
			break  # nothing left in the box: spawn whatever was picked
		var chosen: MonsterTemplate = choices[randi() % choices.size()]
		picked.append(chosen)
		by_type[chosen.folder] = int(by_type.get(chosen.folder, 0)) + 1
	return picked


## Registers a newly spawned monster from `template` (its properties are
## inherited) with a random colour chip.
## Rules: a chip colour is never shared by two live monsters of the SAME
## type (two bandits can't both be yellow), and at most
## ComponentInventory.get_color_indicator_count() (4) monsters can hold a
## given colour at once, since that's how many physical chips exist.
## Returns null (and push_warning()s) if no valid colour is left, e.g. a
## fifth bandit or all four yellow chips in use.
func register_monster(template: MonsterTemplate) -> RuntimeMonster:
	if template.base_archetype == null:
		push_warning("Monster '%s' has no base template - not registered" % template.folder)
		return null
	var folder := template.folder
	var candidates: Array[int] = []
	for chip in MonsterChip.Chip.values():
		var used_total := 0
		var used_by_type := false
		for monster in monsters:
			if monster.chip == chip:
				used_total += 1
				if monster.folder == folder:
					used_by_type = true
		var limit := ComponentInventory.get_color_indicator_count(MonsterChip.key(chip))
		if used_by_type or (limit >= 0 and used_total >= limit):
			continue
		candidates.append(chip)
	if candidates.is_empty():
		push_warning("No colour chip available for a new '%s' - not registered" % folder)
		return null
	var created := RuntimeMonster.new()
	created.id = "monster_%d" % _next_monster_number
	_next_monster_number += 1
	created.folder = folder
	created.base_template_name = template.base_archetype.template_name
	created.custom_name = template.custom_name
	created.known_names = template.all_names()
	created.bot_focus = template.bot_focus
	# The level shift formula (the monster's own or the mission's, by default "difficulty - 2") moves the monster's level, so the level
	# tables of its templates give it other numbers.
	var level_shift := monster_level_shift(template)
	created.level = template.shifted_level(level_shift)
	# The template's own values combined with its attached monster templates
	# (MonsterTemplate.resolve()): merged lists, highest attack/defense, name affixes.
	var resolved := template.resolve(level_shift)
	created.hitpoints = resolved["hitpoints"]
	created.max_hitpoints = resolved["hitpoints"]
	created.name_prefix = resolved["name_prefix"]
	created.name_postfix = resolved["name_postfix"]
	created.defense = resolved["defense"]
	created.speed = resolved["speed"]
	created.weaknesses = resolved["weaknesses"]
	created.resistances = resolved["resistances"]
	created.immunities = resolved["immunities"]
	created.condition_immunities = resolved["condition_immunities"]
	created.tags = resolved["tags"]
	created.attack_power = resolved["attack_power"]
	created.attack_range = resolved["attack_range"]
	created.attack_reach = resolved["attack_reach"]
	created.attack_abilities = resolved["attack_abilities"]
	created.defense_abilities = resolved["defense_abilities"]
	created.target_rules = resolved["target_rules"]
	created.size = 2 if MonsterDisplay.size_units(folder) >= 2.0 else 1
	created.confused_actions = resolved["confused_actions"]
	created.loot = resolved["loot"]
	created.defeat_text = resolved["defeat_text"]
	for defeat_effect in template.defeat_effects:
		created.defeat_effects.append(defeat_effect.duplicate(true))
	for health_trigger in template.health_triggers:
		created.health_triggers.append(health_trigger.duplicate(true))
	created.tactics = resolved["tactics"]
	created.chip = candidates[randi() % candidates.size()]
	created.enfeeble_extra_percent = _enfeeble_extra()
	# Prescient Charm: an enemy that spawns is Exposed (and Enfeebled on the "+" side), unless it is immune.
	var charm := trinket_level("TRINKET19_ID")
	if charm > 0:
		var charm_conditions: Array[int] = [MonsterCondition.Kind.EXPOSED]
		if charm > 1:
			charm_conditions.append(MonsterCondition.Kind.ENFEEBLED)
		for condition in charm_conditions:
			if not created.is_condition_immune(condition, 1) and not created.conditions.has(condition):
				created.conditions.append(condition)
	monsters.append(created)
	monsters_changed.emit()
	return created


## Resolves one attack on `monster` with `weapon` (null = Weapon.placeholder()).
## The table reports the final `successes` (dice, abilities and potions all
## happen outside the engine). For each of the weapon's damage types: a
## monster weakness to it adds +1 to the weapon's damage, a resistance
## subtracts 1 (never below 0), and ANY immunity match makes the attack do 0.
## Damage = successes x adjusted weapon damage; unless immune the engine then
## rolls 0..monster.defense and subtracts it (never below 0), and the result
## comes off the monster's hitpoints. A monster at 0 hitpoints or less is
## defeated and released (chip freed, removed from the M view). Returns the
## breakdown for display: {weapon_name, base_damage, weakness_bonus,
## resistance_penalty, immune, weapon_damage, successes, damage, defense_roll,
## dealt, hitpoints, defeated, conditions_applied, conditions_resisted, exposed_bonus}.
## `apply_conditions` (MonsterCondition.Kind values the table chose to apply
## with this attack) are assigned to the monster FIRST - any it doesn't already
## have and isn't immune to (the monster's resolved condition immunities, from its templates - those go
## to `conditions_resisted` instead); `conditions_applied` lists the NEW ones - and then count for the damage:
## an Exposed monster takes `EXPOSED_DAMAGE_PERCENT`% extra damage (rounded
## up, `exposed_bonus`), added to successes x weapon damage before the defense
## roll is subtracted.
## `modifiers` (PartEffectRunner, the weapon part abilities of this attack; all optional): `extra_types` (damage types
## the attack gains), `damage_delta` (added to the weapon's damage per success), `damage_double` (the weapon's own
## damage is doubled first), `extra_successes`, `weakness_bonus_extra` (added to the weakness bonus when the attack
## has one), `ignore_defense` (no defense roll). The monster's `effective_defense()` (this round's reduction taken
## off) is what the defense roll uses.
func resolve_attack(monster: RuntimeMonster, successes: int, weapon: Weapon = null, apply_conditions: Array = [], hero_slot: int = -1, modifiers: Dictionary = {}) -> Dictionary:
	if weapon == null:
		weapon = Weapon.placeholder()
	var attack_types: Array[int] = weapon.damage_types.duplicate()
	for extra_kind in modifiers.get("extra_types", []):
		if not attack_types.has(extra_kind):
			attack_types.append(extra_kind)
	var final_successes: int = successes + int(modifiers.get("extra_successes", 0))
	# Is the monster's defense ability working in this attack? (Spiral Bolts / Star Metal Offhand+ switch it off)
	var ability_on: bool = bool(modifiers.get("defense_ability_active", monster.defense_ability_off == 0))
	var defense_lines: Array[String] = []
	# Who attacked is remembered for the Retaliate/Suppress target rules.
	if hero_slot >= 0:
		monster.last_attacker = hero_slot
		hero_attacks_made[hero_slot] = int(hero_attacks_made.get(hero_slot, 0)) + 1
		hero_attacks_round[hero_slot] = int(hero_attacks_round.get(hero_slot, 0)) + 1
	# Conditions are applied BEFORE the damage is calculated, so a condition
	# applied by this very attack (e.g. Exposed) already affects it.
	var conditions_applied: Array[int] = []
	var conditions_resisted: Array[int] = []  # refused: the monster is immune to them
	for condition in apply_conditions:
		if monster.is_condition_immune(condition, 1 if ability_on else 0):
			conditions_resisted.append(condition)
		elif not monster.conditions.has(condition):
			monster.conditions.append(condition)
			conditions_applied.append(condition)
	# A surprised monster: an attack wakes it and its whole group - or, when it sleeps through attacks, a status put on it does.
	if monster.unaware:
		if monster.wake_on_attack:
			wake_monsters([monster], "attack")
		elif monster.wake_on_status and not conditions_applied.is_empty():
			wake_monsters([monster], "status")
	var bonus := 0
	var penalty := 0
	var immune := false
	for kind in attack_types:
		if monster.weaknesses.has(kind):
			bonus += 1
			if not monster.known_weaknesses.has(kind):
				monster.known_weaknesses.append(kind)
		if monster.resistances.has(kind):
			penalty += 1
			if not monster.known_resistances.has(kind):
				monster.known_resistances.append(kind)
		if monster.immunities.has(kind):
			immune = true
			if not monster.known_immunities.has(kind):
				monster.known_immunities.append(kind)
	if ability_on and DefenseRules.blocks_damage(monster, attack_types):
		immune = true
		defense_lines.append("this attack cannot damage it")
	if bonus > 0:
		bonus += int(modifiers.get("weakness_bonus_extra", 0))
	var own_damage: int = weapon.damage * (2 if modifiers.get("damage_double", false) else 1) + int(modifiers.get("damage_delta", 0))
	var weapon_damage := maxi(own_damage + bonus - penalty, 0)
	var base_total := 0 if immune else final_successes * weapon_damage
	# Exposed: +20% of the attack's damage, rounded UP like the game (before the defense roll). Whole-number maths: 15 gives 3, not 4.
	var exposed_bonus := 0
	if not immune and monster.conditions.has(MonsterCondition.Kind.EXPOSED):
		exposed_bonus = (base_total * EXPOSED_DAMAGE_PERCENT + 99) / 100
	var bonus_damage := 0 if immune else int(modifiers.get("bonus_damage", 0))
	var debug_damage := int(modifiers.get("debug_damage", 0))  # debug "Defeat" button: this much extra damage, immunity or not
	if debug_damage > 0:
		immune = false
		bonus_damage += debug_damage
	var damage := base_total + exposed_bonus + bonus_damage
	var defense_value := monster.effective_defense()
	if ability_on:
		var during := DefenseRules.defense_during(monster, attack_types)
		if during > 0:
			defense_value += during
			defense_lines.append(tr("defense +%d during this attack") % during)
	var defense_roll := 0 if (immune or modifiers.get("ignore_defense", false)) else randi_range(0, defense_value)
	var dealt := maxi(damage - defense_roll, 0)
	var hitpoints_before := monster.hitpoints
	var hurt := lose_hitpoints(monster, dealt)
	monster.attacked_this_round = true
	var defeated := monster.hitpoints <= 0
	var result := {
		"weapon_name": weapon.weapon_name, "base_damage": own_damage,
		"weakness_bonus": bonus, "resistance_penalty": penalty, "immune": immune,
		"weapon_damage": weapon_damage, "successes": final_successes, "damage": damage,
		"defense_roll": defense_roll, "dealt": dealt, "hitpoints": monster.hitpoints, "defeated": defeated, "escaped": false,
		"conditions_applied": conditions_applied, "conditions_resisted": conditions_resisted, "exposed_bonus": exposed_bonus,
		"exposed": not immune and monster.conditions.has(MonsterCondition.Kind.EXPOSED),
		# what feats count: the damage that came from weaknesses (the extra damage per success), the hitpoints it had before, and the overkill (damage past zero)
		"weakness_damage": 0 if immune else final_successes * bonus, "hitpoints_before": hitpoints_before, "overkill": maxi(dealt - maxi(hitpoints_before, 0), 0),
	}
	if defeated:
		var brooch_kill: bool = monster.brooch_target and hero_slot >= 0 and hero_slot == monster.brooch_wearer
		release_monster(monster.id)
		result["escaped"] = monster.escaped
		if brooch_kill and not monster.escaped:
			brooch_defeated.emit(monster)
		if hero_slot >= 0 and not monster.escaped and str(hero_trinkets.get(hero_slot, {}).get("id", "")) == "TRINKET10_ID":
			skull_kill.emit(monster, hero_slot)
	else:
		monsters_changed.emit()  # the M view shows HP
	if ability_on:
		defense_lines.append_array(DefenseRules.after_attack(self, monster, hero_slot))
	result["defense_lines"] = defense_lines
	if hurt:
		monster_hurt.emit(monster)
	return result


## The live monsters an effect's "which monsters" filter allows (Effect.spawn_group_id / target_object_id / monster_folder / monster_name):
## any, one monster group, one spawn area, one type, one name or one label. An id left over from another effect type (a prop for Remove Object...) is no filter; only a real group /
## spawn area is.
func monsters_matching(effect: Effect) -> Array[RuntimeMonster]:
	if effect.target_object_id == Effect.SELF_ID and _self_monster != null:
		var itself: Array[RuntimeMonster] = []
		if monsters.has(_self_monster) and _self_monster.hitpoints > 0:
			itself.append(_self_monster)
		return itself
	var group_id := effect.spawn_group_id if mission.find_monster_group(effect.spawn_group_id) != null else ""
	var area_id := ""
	for area in mission.monster_spawns:
		if group_id == "" and area.id == effect.target_object_id:
			area_id = area.id
	var found: Array[RuntimeMonster] = []
	for monster in monsters:
		if monster.hitpoints > 0 and monster_matches(monster, group_id, area_id, effect.monster_folder, effect.monster_name, effect.monster_label):
			found.append(monster)
	return found


## Does `monster` pass a "which monsters" filter? Each part that is not "" has to fit: the monster group it spawned from, the spawn area it
## appeared at, its figure type, its name (RuntimeMonster.is_named()), its label (has_tag()). All "" = every monster.
static func monster_matches(monster: RuntimeMonster, group_id: String, area_id: String, folder: String = "", monster_name: String = "",
		label: String = "") -> bool:
	if group_id != "" and monster.spawn_group_id != group_id:
		return false
	if area_id != "" and monster.spawn_area_id != area_id:
		return false
	if folder != "" and monster.folder != folder:
		return false
	if label != "" and not monster.has_tag(label):
		return false
	return monster_name == "" or monster.is_named(monster_name)


## Is `trigger` about a monster event, so its "which monster" picker counts?
static func picks_monsters(trigger: MissionTrigger) -> bool:
	return MONSTER_EVENTS.any(func(event: String) -> bool: return trigger.watches(event))


## Is `monster` one of those a trigger on a MONSTER_EVENTS event listens for? Nothing picked = any monster. Unlike an effect's filter an id
## whose group / area was deleted stays a filter here (nothing matches it), so such a trigger does not suddenly fire for every monster.
static func selects_monster(trigger: MissionTrigger, monster: RuntimeMonster) -> bool:
	if trigger.monster_group_id == "" and trigger.monster_spawn_id == "" and trigger.monster_name == "" and trigger.monster_label == "":
		return true
	return monster != null and monster_matches(monster, trigger.monster_group_id, trigger.monster_spawn_id, "", trigger.monster_name, trigger.monster_label)


## Effect.Type.MONSTER_TARGET: the matching monsters get the effect's rule in front of their own (or lose it again when the kind is -1).
func _set_monster_target(effect: Effect) -> void:
	var hero_slot := effect.target_hero_slot if effect.target_hero_slot >= 0 else figure_slot(_acting_hero)
	if effect.target_rule_kind == TargetRule.Kind.FIXED_HERO and hero_slot < 0:
		return  # "the acting hero" and nobody is acting
	for monster in monsters_matching(effect):
		if effect.target_rule_kind < 0:
			monster.forced_target_rule = null
		else:
			var rule := TargetRule.new()
			rule.kind = effect.target_rule_kind as TargetRule.Kind
			rule.hero_slot = maxi(hero_slot, 0)
			monster.forced_target_rule = rule


## How many monsters a CONDITION_MONSTERS / DAMAGE_MONSTERS / MONSTER_BOON effect hits: -1 = all (blank formula), else its formula (like random_spawn_count()).
func monster_effect_count(effect: Effect) -> int:
	if effect.monster_count.strip_edges() == "":
		return -1
	var values := {}
	for variable_name in _formula_names:
		if variable_name != "level":
			values[variable_name] = int(_variables.get(variable_name, 0))
	var result := LevelFormula.evaluate_count(effect.monster_count, values)
	if not result["ok"]:
		push_warning("Monster count '%s': %s" % [effect.monster_count, result["error"]])
	return int(result["count"])


## What a Damage Monsters effect takes off this monster: its points, or a percentage of the monster's current / maximum hitpoints
## (Effect.monster_damage_mode), rounded down but at least 1.
static func damage_amount(effect: Effect, monster: RuntimeMonster) -> int:
	match effect.monster_damage_mode:
		Effect.DamageMode.PERCENT_CURRENT:
			return maxi(1, monster.hitpoints * clampi(effect.monster_damage, 0, 100) / 100)
		Effect.DamageMode.PERCENT_MAX:
			return maxi(1, monster.max_hitpoints * clampi(effect.monster_damage, 0, 100) / 100)
	return effect.monster_damage


## Effect.Type.CONDITION_MONSTERS / DAMAGE_MONSTERS / MONSTER_BOON: picks the monsters at random (for a condition only those that can get it, for
## a heal only the wounded ones), applies the condition, the damage or the boon and tells the table who was hit (a defeat then follows through monster_defeated like any defeat). Returns the lines.
func _apply_to_monsters(effect: Effect) -> PackedStringArray:
	var damage := effect.type == Effect.Type.DAMAGE_MONSTERS
	var condition := effect.type == Effect.Type.CONDITION_MONSTERS
	var boon := effect.monster_boon if effect.type == Effect.Type.MONSTER_BOON else -1
	var kind := effect.monster_condition
	var candidates: Array[RuntimeMonster] = []
	for monster in monsters_matching(effect):
		if condition and (monster.is_condition_immune(kind) or monster.conditions.has(kind)):
			continue
		if boon == Effect.MonsterBoon.HEAL and monster.hitpoints >= monster.max_hitpoints:
			continue
		candidates.append(monster)
	candidates.shuffle()
	var count := monster_effect_count(effect)
	if count >= 0 and candidates.size() > count:
		candidates.resize(count)
	var hits: Array[Dictionary] = []  # what happened, done ONCE; the text below only formats it (it runs once per log language)
	var amount := effect.boon_amount if boon >= 0 else effect.monster_damage
	for monster in candidates:
		var record := {"name": monster.display_name(), "chip": monster.chip}
		if damage:
			var dealt := damage_amount(effect, monster)
			var hit := damage_monster(monster, dealt)
			record["dealt"] = dealt
			record["defeated"] = hit["defeated"]
			record["hitpoints"] = hit["hitpoints"]
		elif boon == Effect.MonsterBoon.DAMAGE:
			monster.damage_round_bonus += amount
		elif boon == Effect.MonsterBoon.SPEED:
			monster.speed_round_bonus += amount
		elif boon == Effect.MonsterBoon.DEFENSE:
			monster.defense_round_bonus += amount
		elif boon == Effect.MonsterBoon.HEAL:
			record["healed"] = heal_monster(monster, amount)
			record["hitpoints"] = monster.hitpoints
		elif not add_condition(monster, kind):
			continue
		hits.append(record)
	var text := func() -> String:
		var lines: Array[String] = []
		for record: Dictionary in hits:
			var who: String = TranslationServer.translate("%s (%s chip)") % [record["name"], MonsterChip.display_name(record["chip"])]
			if boon == Effect.MonsterBoon.DAMAGE:
				lines.append(TranslationServer.translate("%s deals %d extra damage until the end of the round.") % [who, amount])
			elif boon == Effect.MonsterBoon.SPEED:
				lines.append(TranslationServer.translate("%s has %d extra speed until the end of the round.") % [who, amount])
			elif boon == Effect.MonsterBoon.DEFENSE:
				lines.append(TranslationServer.translate("%s has %d extra defense until the end of the round.") % [who, amount])
			elif boon == Effect.MonsterBoon.HEAL:
				lines.append(TranslationServer.translate("%s recovers %d hitpoints (now %d).") % [who, record["healed"], record["hitpoints"]])
			elif not damage:
				lines.append(TranslationServer.translate("%s is now %s.") % [who, MonsterCondition.display_name(kind)])
			elif record["defeated"]:
				lines.append(TranslationServer.translate("%s takes %d damage and is defeated.") % [who, record["dealt"]])
			else:
				lines.append(TranslationServer.translate("%s takes %d damage (%d hitpoints left).") % [who, record["dealt"], record["hitpoints"]])
		return "\n".join(lines)
	if boon >= 0 and not hits.is_empty():
		monsters_changed.emit()
	if not hits.is_empty() and dialog != null:
		await dialog.ask_ok(text, true, false, "Monsters")
	return text.call().split("\n", false)


## Effect.Type.MOVE_MONSTERS: moves the matching monsters (Effect.monster_move_absolute: to a position, else by an offset), lights up where
## they end up and tells the table. A monster whose position the app does not know is only reported (an absolute move gives it one when
## positions are tracked). Landing on a hazard counts as entering it.
func _move_monsters(effect: Effect) -> void:
	var offset := effect.move_offset
	var absolute := effect.monster_move_absolute
	if not absolute and offset == Vector3i.ZERO:
		return
	var chosen := monsters_matching(effect)
	var count := monster_effect_count(effect)
	if count >= 0 and chosen.size() > count:
		chosen.shuffle()
		chosen.resize(count)
	if chosen.is_empty():
		return
	await _flush_world()  # a Show Stage / spawn / Move Object listed before this is carried out first
	if not absolute:  # the front one first, so the one behind it can follow
		chosen.sort_custom(func(a: RuntimeMonster, b: RuntimeMonster) -> bool:
			return a.position.x * offset.x + a.position.z * offset.z > b.position.x * offset.x + b.position.z * offset.z)
	var board := MonsterMovement.build_board(mission)
	var records: Array[Dictionary] = []  # what happened, done ONCE; the text below only formats it (it runs once per log language)
	var lit: Array[Vector3i] = []  # tile squares (1-based) to light up
	var promised: Dictionary = {}  # untracked: squares already given to another monster
	for monster in chosen:
		var tracked := track_positions and monster.placed
		var record := {"name": monster.display_name(), "chip": monster.chip, "tracked": tracked, "stayed": false, "hazard": ""}
		records.append(record)
		if not absolute and not tracked:
			continue
		var occupied := occupied_squares(monster)
		occupied.merge(promised)
		var from: Variant = null if absolute else monster.position
		var wanted: Vector3i = effect.monster_move_to if absolute else monster.position + offset
		var spot: Variant = MonsterMovement.landing_spot(board, monster.size, wanted, occupied, from)
		if spot == null:
			record["stayed"] = true
			continue
		var squares := MonsterMovement.block(spot, monster.size)
		for square in squares:
			lit.append(Vector3i(square.x + 1, square.y, square.z + 1))
		if not track_positions:
			for square in squares:
				promised[square] = true
			continue
		var moved: bool = not monster.placed or monster.position != spot
		record["tracked"] = true
		set_monster_position(monster, spot)
		if moved:
			var hazard := MonsterMovement.hazard_under(board, spot, monster.size, MonsterMovement.is_flying(monster))
			record["hazard"] = apply_hazard(monster, hazard)["text"]
	var distance := maxi(absi(offset.x), absi(offset.z))
	var text := func() -> String:
		var lines: Array[String] = []
		var message := _format_message(effect.message, effect.message_variables)
		if message != "":
			lines.append(message)
		for record: Dictionary in records:
			var who: String = TranslationServer.translate("%s (%s chip)") % [record["name"], MonsterChip.display_name(record["chip"])]
			if record["stayed"]:
				lines.append(TranslationServer.translate("%s cannot move: there is no room.") % who)
			elif record["tracked"]:
				lines.append(TranslationServer.translate("%s: move its figure to where its token is now.") % who)
			elif absolute:
				lines.append(TranslationServer.translate("%s: move its figure to a highlighted square.") % who)
			elif distance == 0:
				lines.append(TranslationServer.translate("%s: move its figure.") % who)
			else:
				lines.append(TranslationServer.translate_plural("%s: move its figure %d square.", "%s: move its figure %d squares.", distance) % [who, distance])
			if record["hazard"] != "":
				lines.append(record["hazard"])
		return "\n".join(lines)
	if dialog == null:
		return
	spots_requested.emit(lit)
	await dialog.ask_ok(text, false, false, "Monsters")  # no dim: the map and the lit squares stay usable
	var none: Array[Vector3i] = []
	spots_requested.emit(none)


## Direct changes to a monster outside combat (MonsterManageDialog): a hero ability that
## damages it or applies a condition without an attack, friendly fire, corrections.
## `amount` hitpoints are removed - no weapon, defense roll, weakness or resistance; at 0 or
## less the monster is defeated and released, as in combat. Returns {hitpoints, defeated}.
func damage_monster(monster: RuntimeMonster, amount: int) -> Dictionary:
	if amount > 0 and monster.unaware and monster.wake_on_attack:
		wake_monsters([monster], "attack")
	var hurt := lose_hitpoints(monster, maxi(amount, 0))
	var defeated := monster.hitpoints <= 0
	if defeated:
		release_monster(monster.id)
	else:
		monsters_changed.emit()
	if hurt:
		monster_hurt.emit(monster)
	return {"hitpoints": monster.hitpoints, "defeated": defeated, "escaped": monster.escaped}


var _self_monster: RuntimeMonster = null  ## whose own effects are running: Effect.SELF_ID means this monster
var _pending_monster_removals: Array[RuntimeMonster] = []


## A monster's own effects ("When defeated" / "When its health drops"), with "Self" = the monster.
func run_monster_effects(monster: RuntimeMonster, effects: Array[Effect]) -> void:
	var previous := _self_monster
	_self_monster = monster
	await apply_effects(effects, "")
	_self_monster = previous


## Takes `amount` hitpoints off `monster` - every loss of health goes through here - and sets off its health triggers (HealthTrigger). A trigger
## that may not be skipped and has not run yet keeps it at 1 hitpoint. True = something was set off: the caller emits monster_hurt.
func lose_hitpoints(monster: RuntimeMonster, amount: int) -> bool:
	monster.hitpoints -= amount
	var hit: Array[HealthTrigger] = []
	for trigger in monster.health_triggers:
		if not trigger.done and monster.hitpoints < trigger.threshold(monster.max_hitpoints) and evaluate_conditions(trigger.conditions):
			hit.append(trigger)
			if trigger.survives:
				monster.hitpoints = maxi(monster.hitpoints, 1)
	if monster.hitpoints <= 0:
		return false
	var set_off := false
	for trigger in hit:
		set_off = set_off or not trigger.pending
		trigger.pending = true
	return set_off


## Runs what was set off on a monster (monster_hurt), in list order. Conditions are checked again right before each one, and nothing more runs
## once the monster is gone.
func run_hurt_effects(monster: RuntimeMonster) -> void:
	for trigger in monster.health_triggers:
		if not trigger.pending:
			continue
		trigger.pending = false
		if not monsters.has(monster) or not evaluate_conditions(trigger.conditions):
			continue
		trigger.done = true
		await run_monster_effects(monster, trigger.effects)


## Takes a monster off the board without defeating it: no loot, no defeat effects (Remove Object "Self" in its own effects).
func remove_monster(monster: RuntimeMonster) -> void:
	if not monsters.has(monster):
		return
	monsters.erase(monster)
	_pending_monster_removals.append(monster)
	monsters_changed.emit()


func drain_pending_monster_removals() -> Array[RuntimeMonster]:
	var gone := _pending_monster_removals
	_pending_monster_removals = []
	return gone


## Heals `amount` hitpoints, never above max_hitpoints; returns how much was really healed.
func heal_monster(monster: RuntimeMonster, amount: int) -> int:
	var healed := clampi(amount, 0, maxi(monster.max_hitpoints - monster.hitpoints, 0))
	monster.hitpoints += healed
	for trigger in monster.health_triggers:
		if trigger.repeats and monster.hitpoints >= trigger.threshold(monster.max_hitpoints):
			trigger.done = false  # healed back up: it can happen again
	monsters_changed.emit()
	return healed


## Adds a condition; false if the monster is immune to it or already has it.
func add_condition(monster: RuntimeMonster, kind: int) -> bool:
	if monster.is_condition_immune(kind) or monster.conditions.has(kind):
		return false
	monster.conditions.append(kind)
	if monster.unaware and monster.wake_on_status:
		wake_monsters([monster], "status")
	monsters_changed.emit()
	return true


## ---- Surprises: unaware monsters (Effect.spawn_unaware) ----

## Marks the monsters one Spawn Monsters effect just created (`request` is the queued spawn, see apply_effect()): they share a batch number
## (so they wake together), remember the group and spawn area they came from, and - for a surprise - start unaware with their wake rules.
func mark_spawn_batch(spawned: Array[RuntimeMonster], request: Dictionary) -> void:
	var batch := _next_spawn_batch
	_next_spawn_batch += 1
	for monster in spawned:
		monster.spawn_batch = batch
		monster.spawn_group_id = str(request.get("group_id", ""))
		monster.spawn_area_id = str(request.get("spawn_id", "")) if not request.has("self") else ""
		if request.has("health_percent"):  # (Dark Resurrection)
			monster.hitpoints = maxi(1, ceili(monster.max_hitpoints * int(request["health_percent"]) / 100.0))
		monster.unaware = bool(request.get("unaware", false))
		if monster.unaware:
			monster.wake_on_attack = bool(request.get("wake_on_attack", true))
			monster.wake_on_status = bool(request.get("wake_on_status", true))
			monster.blocks_attacks = bool(request.get("blocks_attacks", false))
			monster.wake_conditions.clear()
			for condition: Condition in request.get("wake_conditions", []):
				monster.wake_conditions.append(condition.duplicate())
	monsters_changed.emit()


## Wakes `seeds` (the unaware ones among them) AND every other unaware monster of their groups; returns everyone who woke. One
## `monsters_woke` signal tells why: "attack", "status", "conditions" or "effect".
func wake_monsters(seeds: Array, reason: String) -> Array[RuntimeMonster]:
	var batches := {}
	for seed_monster: RuntimeMonster in seeds:
		if seed_monster.unaware and seed_monster.spawn_batch > 0:
			batches[seed_monster.spawn_batch] = true
	var woken: Array[RuntimeMonster] = []
	for monster in monsters:
		if monster.unaware and (seeds.has(monster) or batches.has(monster.spawn_batch)):
			monster.unaware = false
			woken.append(monster)
	if not woken.is_empty():
		monsters_changed.emit()
		monsters_woke.emit(woken, reason)
	return woken


## Wakes the groups whose wake conditions hold now (a group is awake when ANY of its monsters' conditions hold - they share them). Called at
## the start of the monster phase and after every player action.
func check_wake_conditions() -> Array[RuntimeMonster]:
	var ready: Array[RuntimeMonster] = []
	for monster in monsters:
		if monster.unaware and not monster.wake_conditions.is_empty() and evaluate_conditions(monster.wake_conditions):
			ready.append(monster)
	if ready.is_empty():
		return []
	return wake_monsters(ready, "conditions")


func remove_condition(monster: RuntimeMonster, kind: int) -> void:
	monster.conditions.erase(kind)
	monsters_changed.emit()


## Start of the monster phase: every Afflicted monster takes the current
## `affliction_damage` (a runtime variable, default 4). One that drops to 0
## hitpoints or less is defeated and released, same rule as in combat. Returns
## one {monster, damage, hitpoints, defeated} per afflicted monster for the
## caller to show.
func apply_affliction() -> Array[Dictionary]:
	# Heart Thorn Root+: afflicted enemies suffer 2 more in the monster phase.
	var thorn_bonus := 2 if trinket_level("TRINKET17_ID") > 1 else 0
	var damage := maxi(int(_variables.get("affliction_damage", DEFAULT_AFFLICTION_DAMAGE)) + affliction_bonus_round + thorn_bonus, 0)
	var results: Array[Dictionary] = []
	for monster in monsters.duplicate():
		if not monster.conditions.has(MonsterCondition.Kind.AFFLICTED):
			continue
		var hurt: bool = lose_hitpoints(monster, damage)
		if hurt:
			monster_hurt.emit(monster)
		var defeated: bool = monster.hitpoints <= 0
		if defeated:
			release_monster(monster.id)
		results.append({"monster": monster, "damage": damage, "hitpoints": monster.hitpoints, "defeated": defeated, "escaped": monster.escaped})
	if not results.is_empty():
		monsters_changed.emit()
	return results


## End of the monster phase: conditions only last one round, so every
## monster's are cleared - EXCEPT that a Doomed monster loses only Doomed
## (its other conditions stay for another round).
func end_monster_phase_conditions() -> void:
	affliction_bonus_round = 0
	wound_health_override = 0
	hero_attacks_round.clear()
	hero_interactions_round.clear()
	for monster in monsters:
		monster.defense_round_penalty = 0
		monster.attacked_this_round = false
		monster.defense_ability_off = 0
		monster.defense_round_bonus = 0
		monster.damage_round_bonus = 0
		monster.range_round_bonus = 0
		monster.speed_round_bonus = 0
		monster.shadowed_heroes.clear()
		if monster.conditions.has(MonsterCondition.Kind.DOOMED):
			monster.conditions.erase(MonsterCondition.Kind.DOOMED)
		else:
			monster.conditions.clear()
	monsters_changed.emit()


## Which hero `monster` attacks, from its target rules (MonsterTargeting) - `roster`
## the hero slots in play, `hero_weapons` slot -> Array[Weapon]. -1 if there are no
## heroes. Not used by a monster turn yet (monsters don't attack in the Player).
## The choice is recorded in `hero_times_targeted`.
func choose_target(monster: RuntimeMonster, roster: Array[int], hero_weapons: Dictionary) -> int:
	var chosen := MonsterTargeting.choose_target(monster, roster, {
		"weapons": hero_weapons,
		"attacks_made": hero_attacks_made,
		"times_targeted": hero_times_targeted,
		"wounds": hero_wounds,
	})
	if chosen >= 0:
		hero_times_targeted[chosen] = int(hero_times_targeted.get(chosen, 0)) + 1
	return chosen


## True if a visible prop on the board has one of the comma-separated `names` as its
## reference name or mesh name (a removed prop is gone from the mission, so it no longer counts).
func object_on_board(names: String) -> bool:
	var wanted: Array[String] = []
	for part in names.split(","):
		var trimmed := part.strip_edges().to_lower()
		if trimmed != "":
			wanted.append(trimmed)
	for entry in mission.interactables:
		if mission.is_effectively_visible(entry) and (wanted.has(entry.reference_name.to_lower()) or wanted.has(entry.mesh_item_name.to_lower())):
			return true
	return false


## Whether `action` can be taken right now (its required prop is on the board, enough
## monsters are alive).
func is_action_possible(action: MonsterAction) -> bool:
	if monsters.size() < action.min_monsters:
		return false
	return action.required_object.strip_edges() == "" or object_on_board(action.required_object)


## The alternative action `monster` takes instead of attacking (see MonsterAction): one
## picked at random, weighted, among its possible actions (its own list, or the defaults
## when it has none); "What was I doing?" when none is possible.
func pick_confused_action(monster: RuntimeMonster) -> MonsterAction:
	var pool: Array[MonsterAction] = monster.confused_actions if not monster.confused_actions.is_empty() else MonsterAction.defaults()
	var possible: Array[MonsterAction] = []
	var total_weight := 0
	for action in pool:
		# tracking positions: the app moves the monster itself, so an author's own (free-text) action is left out
		if track_positions and action.builtin_kind() == "":
			continue
		if is_action_possible(action):
			possible.append(action)
			total_weight += maxi(action.weight, 1)
	if possible.is_empty():
		return MonsterAction.stand_and_stare()
	var roll := randi_range(1, total_weight)
	for action in possible:
		roll -= maxi(action.weight, 1)
		if roll <= 0:
			return action
	return possible[0]


func wound_count(slot: int) -> int:
	return int(hero_wounds.get(slot, 0))


## The "wound hero" action: adds one wound to hero `slot` and returns their new
## wound count. The caller handles what it means (a dialog; the HERO_WOUND_LIMIT-th
## wound loses the game).
func wound_hero(slot: int) -> int:
	hero_wounds[slot] = wound_count(slot) + 1
	sync_wound_count()
	return int(hero_wounds[slot])


## The injury card (name) a hero holds, "" for none. The first wound gives one (give_injury()), the second flips it.
func injury_of(slot: int) -> String:
	return str(hero_injuries.get(slot, ""))


## Picks the injury for a hero's first wound (random; a unique one for the wearer of the Ironbound Rune) and remembers it.
func give_injury(slot: int) -> String:
	var worn: Dictionary = hero_trinkets.get(slot, {})
	var unique := str(worn.get("id", "")) == Injuries.UNIQUE_TRINKET_ID
	var injury := Injuries.random_injury(unique)
	hero_injuries[slot] = injury
	return injury


static func wound_label(count: int) -> String:
	match count:
		0:
			return TranslationServer.translate("Healthy")
		1:
			return TranslationServer.translate("Wounded")
		2:
			return TranslationServer.translate("Heavily wounded")
	return TranslationServer.translate("Defeated")


## Removes a monster from the registry, freeing its colour chip (called by
## resolve_attack() when a monster is defeated; the release half of
## register_monster()).
func release_monster(monster_id: String) -> void:
	for i in monsters.size():
		if monsters[i].id == monster_id:
			var gone := monsters[i]
			monsters.remove_at(i)
			gone.escape = escape_effect_for(gone)
			gone.escaped = gone.escape != null
			if not gone.escaped:
				_collect_loot(gone)  # an escaped monster takes its loot with it
			monsters_changed.emit()
			monster_defeated.emit(gone)
			return


## The MONSTER_ESCAPES defeat effect that lets `monster` get away now (its conditions hold and its chance is rolled), or null.
func escape_effect_for(monster: RuntimeMonster) -> Effect:
	for effect in monster.defeat_effects:
		if effect.type != Effect.Type.MONSTER_ESCAPES or not evaluate_conditions(effect.conditions):
			continue
		if randi_range(1, 100) <= clampi(effect.escape_chance, 1, 100):
			return effect
	return null


## A defeated monster's loot goes to the players: every material of every LootItem it carries is added to
## `collected_loot` (the game's real drop rules are unknown, so everything listed drops).
func _collect_loot(monster: RuntimeMonster) -> void:
	var gained := loot_materials(monster)
	var usable_ids := loot_usable(monster)
	var has_loot_text := loot_text(monster) != ""
	var compass_gold := 0
	# Dead Man's Compass: no crafting materials from this defeat -> the party gets a little gold (5; a "+" compass sometimes a lot: 25, 20%).
	var compass := trinket_level("TRINKET3_ID")
	if compass > 0 and not _has_materials(gained):
		compass_gold = 25 if compass > 1 and randf() < 0.2 else 5
		gained[LootMaterials.GOLD] = int(gained.get(LootMaterials.GOLD, 0)) + compass_gold
	if gained.is_empty() and usable_ids.is_empty():
		return
	for key in gained:
		collected_loot[key] = int(collected_loot.get(key, 0)) + int(gained[key])
	items_gained.emit(_material_count(gained), usable_ids.size(), [])
	var text_builder := Callable()
	if has_loot_text or compass_gold > 0:
		text_builder = func() -> String:
			var text := loot_text(monster)
			if compass_gold > 0:
				text = (text + ", " if text != "" else "") + tr("%d gold (Dead Man's Compass)") % compass_gold
			return text
	var usable_builder := Callable()
	if not usable_ids.is_empty():
		usable_builder = func() -> String: return ConsumableData.usable_notice(usable_ids)
	loot_collected.emit(monster.display_name(), text_builder, usable_builder)


## How many crafting materials a loot dictionary holds (gold, cards and recipes are not materials).
static func _material_count(loot: Dictionary) -> int:
	var total := 0
	for key in loot:
		var name := str(key)
		if name != LootMaterials.GOLD and not name.begins_with(LootMaterials.CARD_PREFIX) and not name.begins_with(LootMaterials.RECIPE_PREFIX):
			total += int(loot[key])
	return total


## Whether a loot dictionary holds crafting materials (gold, cards and recipes are not materials).
static func _has_materials(loot: Dictionary) -> bool:
	for key in loot:
		var name := str(key)
		if name != LootMaterials.GOLD and not name.begins_with(LootMaterials.CARD_PREFIX) and not name.begins_with(LootMaterials.RECIPE_PREFIX):
			return true
	return false


## Makes `monster` drop `amount` single materials NOW, picked at random from what it still carries (weapon parts
## like Forgik Haft: "the enemy drops a small amount of loot"). They go to the party like a defeat's loot and are taken
## off the monster, so a later defeat does not hand them out twice. Returns the display names dropped.
func drop_loot(monster: RuntimeMonster, amount: int) -> Array[String]:
	var dropped: Array[String] = []
	var dropped_keys: Array[String] = []
	for i in amount:
		var slots: Array = []  ## [item, key list, index]
		for item in monster.loot:
			for index in item.common_materials.size():
				slots.append([item, item.common_materials, index])
			for index in item.essences.size():
				slots.append([item, item.essences, index])
		if slots.is_empty():
			break
		var chosen: Array = slots.pick_random()
		var key: String = chosen[1][chosen[2]]
		chosen[1].remove_at(chosen[2])
		if chosen[0].common_materials.is_empty() and chosen[0].essences.is_empty():
			monster.loot.erase(chosen[0])
		collected_loot[key] = int(collected_loot.get(key, 0)) + 1
		dropped.append(LootMaterials.display_name(key))
		dropped_keys.append(key)
	if not dropped.is_empty():
		loot_collected.emit(monster.display_name(), func() -> String:
			var names: Array[String] = []
			for key in dropped_keys:
				names.append(LootMaterials.display_name(key))
			return ", ".join(names), Callable())
	return dropped


## A defeated monster's loot counts `times` times (weapon part Salvager Haft: "gain more loot"): the loot it still
## carries is handed over again `times - 1` more times - its gold and common materials only, not the essences
## (worth 5-6x as much). Returns the extra materials as text ("" when none).
func multiply_loot(monster: RuntimeMonster, times: int) -> String:
	var gained := loot_materials(monster)
	var parts: Array[String] = []
	var extras: Dictionary = {}
	for key in gained:
		if LootMaterials.ESSENCES.has(key) or str(key).begins_with(LootMaterials.RECIPE_PREFIX) or str(key).begins_with(LootMaterials.CARD_PREFIX):
			continue  # only gold and the common materials are multiplied - essences are worth too much
		var extra := int(gained[key]) * maxi(times - 1, 0)
		if extra <= 0:
			continue
		collected_loot[key] = int(collected_loot.get(key, 0)) + extra
		extras[key] = extra
		parts.append(tr("%d gold") % extra if key == LootMaterials.GOLD else "%dx %s" % [extra, LootMaterials.display_name(key)])
	if not parts.is_empty():
		loot_collected.emit(monster.display_name(), func() -> String: return "+" + loot_summary(extras, [], []), Callable())
	return ", ".join(parts)


## The materials `monster` drops: LootMaterials key -> count.
static func loot_materials(monster: RuntimeMonster) -> Dictionary:
	var gained := {}
	for item in monster.loot:
		for key in item.common_materials:
			gained[key] = int(gained.get(key, 0)) + 1
		for key in item.essences:
			gained[key] = int(gained.get(key, 0)) + 1
		if item.gold > 0:
			gained[LootMaterials.GOLD] = int(gained.get(LootMaterials.GOLD, 0)) + item.gold
		for card_id in item.cards:
			gained[LootMaterials.CARD_PREFIX + card_id] = 1
		for recipe_id in item.recipes:
			gained[LootMaterials.RECIPE_PREFIX + recipe_id] = 1
	return gained


## The consumable ids `monster` drops for use in this mission only.
static func loot_usable(monster: RuntimeMonster) -> Array[String]:
	var ids: Array[String] = []
	for item in monster.loot:
		ids.append_array(item.usable)
	return ids


## "Metal, 2x Terros" - what `monster` drops, for the dialogs and the quest log ("" when nothing).
static func loot_text(monster: RuntimeMonster) -> String:
	var gained := loot_materials(monster)
	var parts: Array[String] = []
	for key in gained:
		var count := int(gained[key])
		if key == LootMaterials.GOLD:
			parts.append(TranslationServer.translate("%d gold") % count)
			continue
		if str(key).begins_with(LootMaterials.CARD_PREFIX):
			parts.append(RecipeData.card_label(str(key).trim_prefix(LootMaterials.CARD_PREFIX)))
			continue
		if str(key).begins_with(LootMaterials.RECIPE_PREFIX):
			var recipe := RecipeData.find(str(key).trim_prefix(LootMaterials.RECIPE_PREFIX))
			parts.append(TranslationServer.translate("Recipe: ") + (RecipeData.label(recipe) if not recipe.is_empty() else str(key).trim_prefix(LootMaterials.RECIPE_PREFIX)))
			continue
		parts.append(LootMaterials.display_name(key) if count == 1 else "%dx %s" % [count, LootMaterials.display_name(key)])
	return ", ".join(parts)


## `hero_name` (new 2026-09-14, optional) is the acting player, threaded
## through purely so a RUN_TEST effect's dialog prompt can address them by
## name - blank when there's no acting player in context (e.g. a
## checkpoint-driven MissionTrigger's effects). See this class's own doc
## for why this function (and everything that calls it) is now a
## coroutine. SHOW_MESSAGE (new 2026-09-17) reuses the same `dialog`
## reference RUN_TEST already established - `await dialog.ask_ok(...)` a
## plain narrative popup with no branching, no variable write of its own.
## The text goes through `_format_message()` first (new 2026-09-19) to
## substitute any `$1`/`$2`/... placeholders against `effect.message_variables`
## - see that method's own doc for the full mechanism.
##
## `effect.conditions` (new 2026-09-18) is checked FIRST, before any
## type branch below - an Effect whose own conditions don't currently
## hold is skipped entirely, same evaluate_conditions() (implicit AND,
## empty = always true) every other conditions list in this class already
## uses. Checked here rather than per-branch so it applies uniformly to
## all seven Effect.Type kinds for free, not just SET_VARIABLE.
func apply_effect(effect: Effect, hero_name: String = "") -> void:
	if not evaluate_conditions(effect.conditions):
		return
	if effect.type == Effect.Type.SHOW_STAGE:
		if effect.target_group_id != "":
			_pending_stage_reveals.append(effect.target_group_id)
		return
	if effect.type == Effect.Type.SWITCH_TABLE:
		if effect.target_group_id != "":
			_pending_table_switch = effect.target_group_id  # the caller with scene access does it (MissionPlayer._switch_table)
		return
	if effect.type == Effect.Type.REMOVE_OBJECT and effect.target_object_id == Effect.SELF_ID and _self_monster != null:
		remove_monster(_self_monster)
		return
	if effect.type == Effect.Type.REMOVE_OBJECT:
		var removal_id := _resolve_object_target(effect.target_object_id)
		if removal_id != "":
			_pending_object_removals.append(removal_id)
		return
	if effect.type == Effect.Type.SHOW_OBJECT:
		var show_id := _resolve_object_target(effect.target_object_id)
		if show_id != "":
			_pending_object_shows.append(show_id)
		return
	if effect.type == Effect.Type.HIDE_OBJECT:
		var hide_id := _resolve_object_target(effect.target_object_id)
		if hide_id != "":
			_pending_object_hides.append(hide_id)
		return
	if effect.type == Effect.Type.MOVE_OBJECT:
		var move_id := _resolve_object_target(effect.target_object_id)
		if move_id != "":
			_pending_object_moves.append({"id": move_id, "cell": effect.target_cell})
		return
	if effect.type == Effect.Type.MONSTER_ESCAPES:
		return  # decided when the monster is defeated (release_monster()); nothing to do as an effect of its own
	if effect.type == Effect.Type.MOVE_FLOOR_TILE:
		if effect.target_object_id != "" and effect.move_offset != Vector3i.ZERO:
			_pending_object_moves.append({"id": effect.target_object_id, "offset": effect.move_offset})  # MissionPlayer._apply_floor_move()
		return
	if effect.type == Effect.Type.MOVE_OBJECT_BY:
		var moved_id := _resolve_object_target(effect.target_object_id)
		if moved_id != "" and effect.move_offset != Vector3i.ZERO:
			_pending_object_moves.append({"id": moved_id, "by": effect.move_offset})  # MissionPlayer._apply_object_move()
		return
	if effect.type == Effect.Type.MATH:
		_apply_math(effect)
		return
	if effect.type == Effect.Type.RUN_TEST:
		await _flush_world()
		await _run_test(effect, hero_name)
		return
	if effect.type == Effect.Type.ASK_QUESTION:
		await _flush_world()
		await _run_question(effect, hero_name)
		return
	if effect.type == Effect.Type.ENCOUNTER:
		await _flush_world()
		await _run_encounter(effect, hero_name)
		return
	if effect.type == Effect.Type.IF_ELSE:
		await _run_if_else(effect, hero_name)
		return
	if effect.type == Effect.Type.REPEAT:
		await _run_repeat(effect, hero_name)
		return
	if effect.type == Effect.Type.SPAWN_MONSTERS:
		# a monster with conditions (e.g. player_count >= 4) only spawns when they hold now; the others take the tiles in order
		var qualifying: Array[MonsterTemplate] = []
		for spawned in mission.monsters_for(effect):  # the effect's group, or its own list
			if evaluate_conditions(spawned.conditions):
				qualifying.append(spawned)
		if not qualifying.is_empty():
			_queue_spawn({"spawn_id": effect.target_object_id, "monsters": qualifying, "group_id": effect.spawn_group_id,
				"unaware": effect.spawn_unaware, "wake_conditions": effect.spawn_wake_conditions,
				"wake_on_attack": effect.spawn_wake_on_attack, "wake_on_status": effect.spawn_wake_on_status,
				"blocks_attacks": effect.spawn_blocks_attacks})
		return
	if effect.type == Effect.Type.SPAWN_RANDOM_MONSTERS:
		var picked := pick_random_monsters(effect)
		if not picked.is_empty():
			_queue_spawn({"spawn_id": effect.target_object_id, "monsters": picked, "group_id": effect.spawn_group_id,
				"random_effect": effect,  # which effect picked them (the story bot counts random spawns per effect)
				"unaware": effect.spawn_unaware, "wake_conditions": effect.spawn_wake_conditions,
				"wake_on_attack": effect.spawn_wake_on_attack, "wake_on_status": effect.spawn_wake_on_status,
				"blocks_attacks": effect.spawn_blocks_attacks})
		return
	if effect.type == Effect.Type.WAKE_MONSTERS:
		var targets: Array[RuntimeMonster] = []
		for candidate in monsters:
			if not candidate.unaware:
				continue
			if effect.spawn_group_id != "" and candidate.spawn_group_id != effect.spawn_group_id:
				continue
			if effect.spawn_group_id == "" and effect.target_object_id != "" and candidate.spawn_area_id != effect.target_object_id:
				continue
			if effect.monster_label != "" and not candidate.has_tag(effect.monster_label):
				continue
			targets.append(candidate)
		wake_monsters(targets, "effect")
		return
	if effect.type == Effect.Type.CONDITION_MONSTERS or effect.type == Effect.Type.DAMAGE_MONSTERS or effect.type == Effect.Type.MONSTER_BOON:
		await _flush_world()  # monsters spawned earlier in the list are on the board first
		await _apply_to_monsters(effect)
		return
	if effect.type == Effect.Type.MONSTER_TARGET:
		await _flush_world()
		_set_monster_target(effect)
		return
	if effect.type == Effect.Type.OVERLORD_NEW_HAND:
		var preparer: Overlord = overlord_ref.get_ref() if overlord_ref != null else null
		if preparer != null:
			await _flush_world()
			await preparer.new_hand()
		return
	if effect.type == Effect.Type.OVERLORD_PLAY:
		var overlord: Overlord = overlord_ref.get_ref() if overlord_ref != null else null
		if overlord != null:
			await _flush_world()  # a stage or monsters listed before this are on the table first
			await overlord.play_extra(effect.overlord_card_type)
			_test_cancelled = false  # a cancelled test of the card does not stop the effects it interrupted
		return
	if effect.type == Effect.Type.OVERLORD_CARDS:
		overlord_cards_changed.emit(effect.overlord_add, effect.overlord_remove)
		return
	if effect.type == Effect.Type.MOVE_MONSTERS:
		await _move_monsters(effect)
		return
	if effect.type == Effect.Type.ADD_ALLY or effect.type == Effect.Type.CHANGE_ALLY or effect.type == Effect.Type.REMOVE_ALLY:
		_apply_ally(effect)
		return
	if effect.type == Effect.Type.HIGHLIGHT_AREA:
		if effect.target_object_id != "":
			_pending_highlights.append({"area_id": effect.target_object_id, "hero": hero_name, "message": effect.message, "variables": effect.message_variables.duplicate()})
		return
	if effect.type == Effect.Type.LOOT:
		await _flush_world()
		await _apply_loot(effect)
		return
	if effect.type == Effect.Type.SHOW_MESSAGE:
		if dialog == null:
			push_warning("SHOW_MESSAGE effect fired but MissionRuntime.dialog isn't wired - skipped")
			return
		await _flush_world()  # a Show Stage / spawn listed before this message is set up first
		# a long message is split over pages (Back / Next) instead of scrolling
		var actor := _acting_hero  # the builder runs once per log language: keep the hero of this moment
		await dialog.ask_message(func() -> String: return _format_message(effect.message, effect.message_variables, actor), "Message", true)
		return
	if _is_read_only(effect.variable_name):
		push_warning("Effect cannot write built-in variable '%s' - skipped" % effect.variable_name)
		return
	var declared: int = _declared_type(effect.variable_name)
	if declared == -1:
		push_warning("Effect references unknown variable '%s' - skipped" % effect.variable_name)
		return
	var coerced: Variant = _coerce(effect.value, declared as MissionVariable.Type)
	if typeof(coerced) == TYPE_NIL:
		push_warning("Effect value for '%s' doesn't match its declared type - skipped" % effect.variable_name)
		return
	_variables[effect.variable_name] = coerced
	if log_evaluations:
		print("MissionRuntime.apply_effect: '%s' = %s" % [effect.variable_name, coerced])


## Effect.Type.LOOT: the gold, materials, cards and recipes go into `collected_loot` (cards and recipes under the keys
## "card:<id>" / "recipe:<id>", count 1) and the table is told what was found.
func _apply_loot(effect: Effect) -> void:
	var materials: Dictionary = effect.loot_materials
	var recipes: Array = effect.loot_recipes
	if effect.random_recipe_count.strip_edges() != "":
		var drawn := draw_loot_recipes(effect)
		recipes = recipes.duplicate()
		recipes.append_array(drawn["ids"])
		if int(drawn["fallback_gold"]) > 0:
			materials = materials.duplicate()
			materials[LootMaterials.GOLD] = int(materials.get(LootMaterials.GOLD, 0)) + int(drawn["fallback_gold"])
	var found := add_loot(materials, effect.loot_cards, recipes)
	var usable := ConsumableData.usable_notice(effect.loot_usable)
	if not effect.loot_usable.is_empty():
		items_gained.emit(0, effect.loot_usable.size(), [])
	if found == "" and effect.loot_text == "" and usable == "":
		return
	var lines: Array[String] = []
	if effect.loot_text != "":
		lines.append(effect.loot_text)
	if found != "":
		lines.append(tr("Loot for the party: ") + found + ".")
	if usable != "":
		lines.append(usable)
	if effect.loot_show_popup and dialog != null and not lines.is_empty():
		var heading := effect.loot_title if effect.loot_title != "" else "Loot"  # same ask_ok popup a defeated monster's loot is announced with
		await dialog.ask_ok("
".join(lines), true, false, heading, null, null, true)


## The party's save game (a campaign mission; set by MissionPlayer) and the heroes in play, for the random recipes of a Loot effect. Without a
## campaign there is no inventory: the draw then runs against an empty one (nothing owned, so no upgrades).
var recipe_state: CampaignState = null
var party_roster: Array[int] = []

## Hero numbers for [hero1], [hero2]... in texts (HeroTags): the party's slots in a random order, given out once when the mission starts
## (assign_hero_numbers()) and saved with the game (SaveGame.hero_numbers), so hero 1 stays the same hero all mission long.
var hero_numbers: Array[int] = []
var _acting_hero := ""  ## the hero whose action's effects are running ([active_hero]); "" = nobody


func assign_hero_numbers(roster: Array[int]) -> void:
	hero_numbers = roster.duplicate()
	hero_numbers.shuffle()
	_sync_hero_variables()


## The read-only variables active_hero / other_hero from the acting hero and the party (the same heroes [active_hero] / [other_hero]
## stand for in texts). Kept in step when effects start and end (apply_effects()); with nobody acting active_hero is hero 1.
func _sync_hero_variables() -> void:
	var party := hero_order()
	_variables["active_hero"] = HeroTags.name_for(HeroTags.ACTIVE, party, _acting_hero)
	_variables["other_hero"] = HeroTags.name_for(HeroTags.OTHER, party, _acting_hero)


## The party's names in hero-number order (hero 1 first); the roster order when no numbers were given out.
func hero_order() -> Array[String]:
	var names: Array[String] = []
	for slot in (hero_numbers if not hero_numbers.is_empty() else party_roster):
		if slot >= 0 and slot < HeroCatalog.HERO_NAMES.size():
			names.append(HeroCatalog.slot_name(slot))
	return names


## `text` with its hero placeholders filled in (see HeroTags). `actor` = the acting hero's name, "" = nobody, null = whoever acts now.
func hero_text(text: String, actor: Variant = null) -> String:
	return HeroTags.resolve(text, hero_order(), str(actor) if actor != null else _acting_hero)


## How many random recipes a Loot effect asks for now: its formula over difficulty, player_count, round_number and the mission's INT variables
## (blank = none, never more than 10). A broken formula gives 0 and warns.
func random_recipe_count(effect: Effect) -> int:
	if effect.random_recipe_count.strip_edges() == "":
		return 0
	var values := {}
	for variable_name in _formula_names:
		if variable_name != "level":
			values[variable_name] = int(_variables.get(variable_name, 0))
	var result := LevelFormula.evaluate_count(effect.random_recipe_count, values)
	if not result["ok"]:
		push_warning("Random recipe count '%s': %s" % [effect.random_recipe_count, result["error"]])
	return mini(int(result["count"]), 10)


## The random recipes a Loot effect hands out now: {ids, fallback_gold}, see CampaignState.draw_random_recipes(). Recipes dropped earlier in this
## mission (or fixed in this effect) are never drawn again.
func draw_loot_recipes(effect: Effect) -> Dictionary:
	var exclude: Array = effect.loot_recipes.duplicate()
	for key in collected_loot:
		if str(key).begins_with(LootMaterials.RECIPE_PREFIX):
			exclude.append(str(key).trim_prefix(LootMaterials.RECIPE_PREFIX))
	var state := recipe_state if recipe_state != null else CampaignState.new()
	return state.draw_random_recipes(effect, random_recipe_count(effect), exclude, party_roster)


## Adds loot to the party's collected loot; returns it as text ("2x Herbs, 10 gold, Armor: Duskplate").
func add_loot(materials: Dictionary, cards: Array, recipes: Array) -> String:
	for key in materials:
		var count := int(materials[key])
		if count > 0:
			collected_loot[key] = int(collected_loot.get(key, 0)) + count
	for card_id in cards:
		collected_loot[LootMaterials.CARD_PREFIX + str(card_id)] = 1
	for recipe_id in recipes:
		collected_loot[LootMaterials.RECIPE_PREFIX + str(recipe_id)] = 1
	items_gained.emit(_material_count(materials), 0, recipes.duplicate())
	return loot_summary(materials, cards, recipes)


## "2x Metal, 5 gold" - the text of some loot in the current language (no state is changed: the quest log builds it once per language).
static func loot_summary(materials: Dictionary, cards: Array, recipes: Array) -> String:
	var parts: Array[String] = []
	for key in materials:
		var count := int(materials[key])
		if count <= 0:
			continue
		parts.append(TranslationServer.translate("%d gold") % count if key == LootMaterials.GOLD else "%dx %s" % [count, LootMaterials.display_name(str(key))])
	for card_id in cards:
		parts.append(RecipeData.card_label(str(card_id)))
	for recipe_id in recipes:
		var recipe := RecipeData.find(str(recipe_id))
		parts.append(TranslationServer.translate("Recipe: ") + (RecipeData.label(recipe) if not recipe.is_empty() else str(recipe_id)))
	return ", ".join(parts)


func apply_effects(effects: Array[Effect], hero_name: String = "") -> void:
	if _effect_depth == 0:
		last_chain_cancelled = false
	_effect_depth += 1
	var previous_actor := _acting_hero
	if hero_name != "":
		_acting_hero = hero_name  # [active_hero] in the texts of these effects (HeroTags)
	_sync_hero_variables()
	for effect in effects:
		if _test_cancelled:
			break  # a Test was cancelled: the rest of this chain does not happen
		await apply_effect(effect, hero_name)
	_acting_hero = previous_actor
	_sync_hero_variables()
	_effect_depth -= 1
	if _effect_depth == 0:
		last_chain_cancelled = _test_cancelled
		_test_cancelled = false


## Effect.Type.SHOW_MESSAGE's own text-substitution mechanism (new
## 2026-09-19) - requested directly: "in our shown message dialog text we
## might want to reference variables... the text can contain $1, $2 etc
## that represent entries in the list... at runtime these must be
## replaced with the actual value of that variable." `template` is
## `effect.message`, `variable_names` is `effect.message_variables` (1st
## entry = $1, 2nd = $2, ...). Uses a real RegEx (`\$(\d+)`, matching ANY
## run of digits, not just single-digit `$1`-`$9`) rather than naive
## string replacement specifically so `$10`/`$11`/... substitute correctly
## instead of `$1` inside `$10` matching first and corrupting the digit
## that follows it. An index with no corresponding list entry (typo, or an
## entry removed after the text was written) is replaced with NOTHING (an
## empty string - requested directly: "if it references a position
## outside the list, just show nothing") and `push_warning()`s, so the
## authoring mistake is still visible to whoever's testing the mission,
## just not to the table. Each substituted variable's value goes through
## plain `str()` - a bool/int/float/string all read naturally in
## narrative text with no special-casing needed.
## Hero placeholders ([hero1], [active_hero], [Brynn/Galaden]) are filled in afterwards (hero_text()); `actor` = the acting hero
## (null = whoever is acting now).
func _format_message(template: String, variable_names: Array[String], actor: Variant = null) -> String:
	return hero_text(_fill_variables(template, variable_names), actor)


func _fill_variables(template: String, variable_names: Array[String]) -> String:
	var regex := RegEx.new()
	regex.compile("\\$(\\d+)")

	var result := ""
	var last_end := 0
	for found in regex.search_all(template):
		result += template.substr(last_end, found.get_start() - last_end)
		var index: int = int(found.get_string(1)) - 1  # $1 -> list index 0
		if index >= 0 and index < variable_names.size():
			result += str(_variables.get(variable_names[index], "?"))
		else:
			push_warning("SHOW_MESSAGE references %s, but only %d variable(s) are listed - showing nothing" % [found.get_string(), variable_names.size()])
		last_end = found.get_end()
	result += template.substr(last_end)
	return result


## Asks dialog.ask_count() for a raw successes roll - the required number
## is NEVER included in the prompt ("how many successes?", not "do you
## need 6?"), so the table can't game a retry with foreknowledge (see
## Effect.required_successes' own doc). Then, independently: (a) if
## accumulate_variable_name is set, adds the raw count to that declared
## INT variable via _accumulate() below (case 2 - repeated tests toward a
## larger cumulative total); (b) if pass_effects or fail_effects is
## non-empty, compares the roll against required_successes and applies
## whichever branch's effects, recursively through apply_effects() (a
## branch can itself contain another RUN_TEST). A Test with both
## pass_effects and fail_effects empty skips the comparison entirely -
## purely accumulate-only.
## Cancelling a Test (the Cancel button of its "how many successes" dialog): the test is not done - nothing is counted, neither branch runs,
## and the rest of the effects that were running stop (_test_cancelled, checked by apply_effects()). Effects that already ran stay. A prop
## action that was cancelled this way is not used up (single shot) and does not fire its event (fire_prop_action() reads last_chain_cancelled).
var _test_cancelled := false
var _effect_depth := 0
var last_chain_cancelled := false
var last_test_successes := -1  ## what the last Test counted (with a Lucky Charm); Overlord's Tripwire reads it
var last_action_cancelled := false  ## the last fire_prop_action() was cancelled at a Test (callers skip feat counting / boons)


func _run_test(effect: Effect, hero_name: String) -> void:
	if dialog == null:
		push_warning("RUN_TEST effect fired but MissionRuntime.dialog isn't wired - skipped")
		return
	var attribute_label := PlayerAttribute.attribute_name(effect.test_attribute)
	var prompt := tr("%s: perform a %s test - how many successes?") % [hero_name, attribute_label] if hero_name != "" else tr("Perform a %s test - how many successes?") % attribute_label
	if find_ally(hero_name) != null:
		prompt += "\n" + tr("(An ally rolls two black dice.)")
	var successes: int = await dialog.ask_count(prompt, 0, 99, null, null, true)
	if successes < 0:
		_test_cancelled = true
		return
	if log_evaluations:
		print("MissionRuntime._run_test: %s -> %d successes" % [attribute_label, successes])
	# Lucky Charm: after the hero enters the result, 0-2 (0-3 on the "+" side) more successes are added.
	var lucky := _lucky_bonus(hero_name)
	if lucky > 0:
		successes += lucky
		await dialog.ask_ok(func() -> String: return tr_n("Lucky Charm: %d extra success is added to %s's result.", "Lucky Charm: %d extra successes are added to %s's result.", lucky) % [lucky, hero_name], true, false, "Lucky Charm")

	last_test_successes = successes
	if effect.accumulate_variable_name != "":
		_accumulate(effect.accumulate_variable_name, successes)

	if not effect.pass_effects.is_empty() or not effect.fail_effects.is_empty():
		var judged := successes
		if effect.compare_accumulated and effect.accumulate_variable_name != "":
			var total: Variant = _variables.get(effect.accumulate_variable_name, 0)
			judged = int(total) if typeof(total) == TYPE_INT else successes
		if judged >= effect.required_successes:
			await apply_effects(effect.pass_effects, hero_name)
		else:
			await apply_effects(effect.fail_effects, hero_name)


## Effect.Type.ASK_QUESTION: asks the table the question (the effect's message, $1/$2... filled in). Yes / No: runs
## pass_effects on "Yes", fail_effects on "No". With a list of options (Effect.answers) the table picks one and its effects
## run. Like a Test's branches any of these lists can hold any effect, including another question.
func _run_question(effect: Effect, hero_name: String) -> void:
	if dialog == null:
		push_warning("ASK_QUESTION effect fired but MissionRuntime.dialog isn't wired - skipped")
		return
	var text := _format_message(effect.message, effect.message_variables)
	if text == "":
		push_warning("ASK_QUESTION effect has no question text - skipped")
		return
	if not effect.answers.is_empty():
		await _run_options(effect, text, hero_name)
		return
	if dialog is StoryBotDialog:  # the author's fixed answer for the story bot (Effect.bot_answer)
		(dialog as StoryBotDialog).forced_answer = effect.bot_answer
	var yes: bool = await dialog.ask_yes_no(text, true)
	if log_evaluations:
		print("MissionRuntime._run_question: '%s' -> %s" % [text, "yes" if yes else "no"])
	if yes:
		await apply_effects(effect.pass_effects, hero_name)
	else:
		await apply_effects(effect.fail_effects, hero_name)


## The most pages one encounter shows (a "go to step" loop can never trap the table).
const MAX_ENCOUNTER_PAGES := 200
var _in_encounter := 0  ## > 0 while an encounter is on screen (world changes wait until it closes)


## Effect.Type.ENCOUNTER: the full-screen narrative event. Walks the effect's steps like a campaign narrative chapter: a step whose
## conditions do not hold is skipped; its text (and question) is shown with the answers whose conditions hold (none = a page to read on);
## a chosen answer's effects run AT ONCE (so later steps and answers see the variables it set), then its reply is shown, then the story goes
## on with the next step, the answer's "go to step" or ends. Board changes the choices cause wait until the encounter closes.
func _run_encounter(effect: Effect, hero_name: String) -> void:
	if dialog == null:
		push_warning("ENCOUNTER effect fired but MissionRuntime.dialog isn't wired - skipped")
		return
	var steps := effect.encounter_steps
	if steps.is_empty():
		return
	var title := _format_message(effect.encounter_title, effect.message_variables)
	var actor := _acting_hero
	var log_pages: Array = []
	_in_encounter += 1
	dialog.encounter_begin(effect.encounter_texture(), title)
	var index := 0
	var shown := 0
	while index < steps.size() and shown < MAX_ENCOUNTER_PAGES:
		var step: NarrativeStep = steps[index]
		if not evaluate_conditions(step.conditions):
			index += 1
			continue
		shown += 1
		var text := _format_message(step.text, effect.message_variables)
		var offered: Array[NarrativeAnswer] = []
		var labels: Array[String] = []
		for answer in step.answers:
			if evaluate_conditions(answer.conditions):
				offered.append(answer)
				var label := _format_message(answer.text, effect.message_variables)
				labels.append(label if label != "" else str(labels.size() + 1))
		var question := _format_message(step.question, effect.message_variables) if not offered.is_empty() else ""
		log_pages.append(LogText.of(func() -> String: return _encounter_log_text(step.text, step.question if not offered.is_empty() else "", effect, actor)))
		var picture: Texture2D = null
		if not step.picture.is_empty():
			var image := Effect.decode_picture(step.picture)
			picture = ImageTexture.create_from_image(image) if image != null else null
		var picked: int = await dialog.encounter_page(text, question, labels, picture)
		if offered.is_empty():
			index += 1
			continue
		var answer: NarrativeAnswer = offered[clampi(picked, 0, offered.size() - 1)]
		var chosen_text := labels[offered.find(answer)]
		log_pages.append(LogText.of(func() -> String:
			return TranslationServer.translate("Chosen: %s") % NarrationMarkup.plain(_format_message(answer.text, effect.message_variables, actor), dialog.characters)))
		if log_evaluations:
			print("MissionRuntime._run_encounter: '%s' -> %s" % [title, chosen_text])
		await dialog.encounter_answer_chosen(chosen_text)
		await apply_effects(answer.effects, hero_name)
		var reply := _format_message(answer.reply, effect.message_variables)
		if reply != "":
			log_pages.append(LogText.of(func() -> String: return _encounter_log_text(answer.reply, "", effect, actor)))
			var no_answers: Array[String] = []
			await dialog.encounter_page(reply, "", no_answers)
		if answer.ends_narrative:
			break
		var target := -1
		if answer.goto_step_id != "":
			for i in steps.size():
				if steps[i].id == answer.goto_step_id:
					target = i
		index = target if target >= 0 else index + 1
	_in_encounter -= 1
	dialog.encounter_end(title if title != "" else TranslationServer.translate("Encounter"), log_pages)


func _encounter_log_text(text: String, question: String, effect: Effect, actor: String) -> String:
	var page := NarrationMarkup.plain(_format_message(text, effect.message_variables, actor), dialog.characters)
	if question != "":
		page += "\n\n" + NarrationMarkup.plain(_format_message(question, effect.message_variables, actor), dialog.characters)
	return page


## The list form of an Ask Question: one button per option (no Cancel), then the picked option's effects.
func _run_options(effect: Effect, text: String, hero_name: String) -> void:
	var labels: Array[String] = []
	for index in effect.answers.size():
		var label := _format_message(effect.answers[index].text, effect.message_variables)
		labels.append(label if label != "" else str(index + 1))  # never an empty button (Problems: blank_answer)
		if dialog is StoryBotDialog and effect.answers[index].bot_default:
			(dialog as StoryBotDialog).forced_option = index
	var none_disabled: Array[bool] = []
	var picked: int = await dialog.ask_choice(text, labels, none_disabled, false, true)
	if picked < 0 or picked >= effect.answers.size():
		return
	if log_evaluations:
		print("MissionRuntime._run_options: '%s' -> %s" % [text, labels[picked]])
	await apply_effects(effect.answers[picked].effects, hero_name)


## Effect.Type.IF_ELSE: the "then" effects (pass_effects) when every branch condition holds right now, else the "else" effects (fail_effects).
## The conditions are read when the effect fires, so an earlier effect of the same list can change the outcome.
func _run_if_else(effect: Effect, hero_name: String) -> void:
	if evaluate_conditions(effect.branch_conditions):
		await apply_effects(effect.pass_effects, hero_name)
	else:
		await apply_effects(effect.fail_effects, hero_name)


## How many times a REPEAT effect runs: its formula (blank = 1) over difficulty, player_count, round_number and the mission's INT variables,
## a whole number from 0 to Effect.MAX_REPEATS. A broken formula gives 0 (and warns) so a typo can never freeze a mission.
func repeat_count(effect: Effect) -> int:
	var values := {}
	for variable_name in _formula_names:
		if variable_name != "level":
			values[variable_name] = int(_variables.get(variable_name, 0))
	var result := LevelFormula.evaluate_count(effect.repeat_count, values)
	if not result["ok"]:
		push_warning("Repeat count '%s': %s" % [effect.repeat_count, result["error"]])
	return mini(int(result["count"]), Effect.MAX_REPEATS)


## Effect.Type.REPEAT: runs pass_effects repeat_count() times. The counter variable (declared INT, optional) is 1, 2, 3... for the run in progress and
## keeps its last value afterwards; branch conditions, when set, are checked before every run and end the loop the first time they fail.
func _run_repeat(effect: Effect, hero_name: String) -> void:
	var times := repeat_count(effect)
	var counter := effect.loop_variable_name
	if counter != "" and (_declared_type(counter) != MissionVariable.Type.INT or _is_read_only(counter)):
		push_warning("Repeat counter '%s' must be a declared INT variable the mission may write - not used" % counter)
		counter = ""
	for index in times:
		if not evaluate_conditions(effect.branch_conditions):
			break
		if counter != "":
			_variables[counter] = index + 1
		await apply_effects(effect.pass_effects, hero_name)


## The extra successes the Lucky Charm of the hero called `hero_name` adds to a test (0 when the hero does not wear one).
func _lucky_bonus(hero_name: String) -> int:
	if hero_name == "":
		return 0
	for wearer in trinket_wearers("TRINKET6_ID"):
		if HeroCatalog.slot_name(int(wearer["slot"])) == hero_name:
			return randi_range(0, 3 if wearer["upgraded"] else 2)
	return 0


## Adds `delta` to a declared INT variable - the operation a cumulative
## test needs that SET_VARIABLE can't do (it only ever overwrites). Same
## warn-and-skip discipline as apply_effect()'s SET_VARIABLE body: rejects
## a built-in, an undeclared name, or a variable not declared INT.
func _accumulate(variable_name: String, delta: int) -> void:
	if _is_read_only(variable_name):
		push_warning("Test result cannot accumulate into built-in variable '%s' - skipped" % variable_name)
		return
	var declared: int = _declared_type(variable_name)
	if declared != MissionVariable.Type.INT:
		push_warning("Test result can only accumulate into an INT variable - '%s' isn't one - skipped" % variable_name)
		return
	var current: Variant = _variables.get(variable_name, 0)
	_variables[variable_name] = (current if typeof(current) == TYPE_INT else 0) + delta
	if log_evaluations:
		print("MissionRuntime._accumulate: '%s' += %d -> %s" % [variable_name, delta, _variables[variable_name]])


## Effect.Type.MATH's own mechanism - resolves both operands (see
## _resolve_math_operand() below), applies effect.math_operator, and
## writes the result to effect.variable_name through the SAME
## declared-type coercion discipline apply_effect()'s own SET_VARIABLE
## body uses (a plain int result naturally coerces into an INT target
## exactly, or a FLOAT target via _coerce()'s existing int-widening rule -
## see that method's own doc). Bails (push_warning() + skip, never a
## partial write) on either operand failing to resolve, a division/modulo
## by zero, an undeclared/built-in target, or a target whose declared type
## can't accept an int.
func _apply_math(effect: Effect) -> void:
	var a: Variant = _resolve_math_operand(effect.math_operand_a_is_variable, effect.math_operand_a_literal, effect.math_operand_a_variable)
	if typeof(a) == TYPE_NIL:
		return
	var b: Variant = _resolve_math_operand(effect.math_operand_b_is_variable, effect.math_operand_b_literal, effect.math_operand_b_variable)
	if typeof(b) == TYPE_NIL:
		return

	var result: int
	match effect.math_operator:
		Effect.MathOperator.ADD:
			result = a + b
		Effect.MathOperator.SUBTRACT:
			result = a - b
		Effect.MathOperator.MULTIPLY:
			result = a * b
		Effect.MathOperator.DIVIDE:
			if b == 0:
				push_warning("Math effect: division by zero writing '%s' - skipped" % effect.variable_name)
				return
			result = a / b
		Effect.MathOperator.MODULO:
			if b == 0:
				push_warning("Math effect: modulo by zero writing '%s' - skipped" % effect.variable_name)
				return
			result = a % b
		_:
			push_warning("Math effect has an unrecognized operator - skipped")
			return

	if _is_read_only(effect.variable_name):
		push_warning("Math effect cannot write built-in variable '%s' - skipped" % effect.variable_name)
		return
	var declared: int = _declared_type(effect.variable_name)
	if declared == -1:
		push_warning("Math effect references unknown variable '%s' - skipped" % effect.variable_name)
		return
	var coerced: Variant = _coerce(result, declared as MissionVariable.Type)
	if typeof(coerced) == TYPE_NIL:
		push_warning("Math effect result for '%s' doesn't match its declared type - skipped" % effect.variable_name)
		return
	_variables[effect.variable_name] = coerced
	if log_evaluations:
		print("MissionRuntime._apply_math: '%s' = %s" % [effect.variable_name, coerced])


## Resolves one MATH operand - `literal_value` verbatim if `is_variable`
## is false, or (if true) a declared INT variable's CURRENT value from
## `variable_name`. Returns null (TYPE_NIL) on failure - an undeclared
## name, or one declared but not INT - so _apply_math() can bail the whole
## effect the same "skip, never half-apply" way every other invalid-effect
## path in this class already does (same null-means-failure,
## typeof()==TYPE_NIL-checked-by-the-caller convention _coerce() itself
## uses - see that method's own doc for why a genuine 0 result must never
## be confused with failure here). Builtins (round_number/player_count)
## are valid operand sources - only WRITING one is disallowed elsewhere in
## this class, reading is fine.
func _resolve_math_operand(is_variable: bool, literal_value: int, variable_name: String) -> Variant:
	if not is_variable:
		return literal_value
	var declared: int = _declared_type(variable_name)
	if declared != MissionVariable.Type.INT:
		push_warning("Math effect operand '%s' isn't a declared INT variable - skipped" % variable_name)
		return null
	var current: Variant = _variables.get(variable_name, 0)
	return current if typeof(current) == TYPE_INT else 0


## The Table a Switch Table effect asked for ("" = none, Effect.MAIN_TABLE = the main table); the last one wins if several fire together.
var _pending_table_switch: String = ""


func drain_pending_table_switch() -> String:
	var wanted := _pending_table_switch
	_pending_table_switch = ""
	return wanted


## Removes every live monster WITHOUT any loot or defeat handling - the table was reset, they just are not on it any more.
func clear_monsters() -> void:
	if monsters.is_empty():
		return
	monsters.clear()
	monsters_changed.emit()


## Clears and returns whatever Show Stage targets queued up since the last
## drain - called by MissionPlayer right after anything that can apply
## effects (a checkpoint transition, a fired PropAction), so it can await
## show_stage() for each.
func drain_pending_stage_reveals() -> Array[String]:
	var reveals := _pending_stage_reveals
	_pending_stage_reveals = []
	return reveals


## Clears and returns whatever Remove Object targets queued up since the
## last drain - called by MissionPlayer right alongside
## drain_pending_stage_reveals(), so it can call
## LayeredMap.remove_node() for each.
## The ids of the objects the effects that just ran will remove (not drained) - what a feat like "open a chest" looks at before the caller acts on them.
func pending_removal_ids() -> Array[String]:
	return _pending_object_removals.duplicate()


## Whether the effects that just ran queued monsters to spawn (not drained).
func has_pending_spawns() -> bool:
	return not _pending_monster_spawns.is_empty()


## Whether earlier effects queued something for the board that has not been carried out yet.
func has_pending_world() -> bool:
	return not (_pending_stage_reveals.is_empty() and _pending_table_switch == "" and _pending_object_removals.is_empty()
		and _pending_object_shows.is_empty() and _pending_object_hides.is_empty() and _pending_object_moves.is_empty()
		and _pending_monster_spawns.is_empty() and _pending_highlights.is_empty() and _pending_ally_events.is_empty()
		and _pending_monster_removals.is_empty())


## Lets the owner carry out the queued board changes before a dialog effect (see world_flush_requested). Does nothing
## without a listener (a throwaway runtime, e.g. CampaignState's) or with nothing queued.
func _flush_world() -> void:
	if _in_encounter > 0:
		return  # an encounter covers the map: what its choices change on the board is set up after it closes
	if not has_pending_world() or world_flush_requested.get_connections().is_empty():
		return
	_world_flushed = false
	world_flush_requested.emit()
	while not _world_flushed:  # the listener may finish at once (nothing to wait for) or later
		await world_flushed


func mark_world_flushed() -> void:
	_world_flushed = true
	world_flushed.emit()


func drain_pending_object_removals() -> Array[String]:
	var removals := _pending_object_removals
	_pending_object_removals = []
	return removals


## "Self" means the prop whose action is firing; "" when there is none (an effect of a trigger/objective cannot use it).
func _resolve_object_target(target_id: String) -> String:
	if target_id != Effect.SELF_ID:
		return target_id
	if _self_object_id == "":
		push_warning("An effect targets 'Self' but is not part of a prop action - ignored.")
	return _self_object_id


## Clears and returns the Hide Object targets queued since the last drain.
func drain_pending_object_hides() -> Array[String]:
	var hides := _pending_object_hides
	_pending_object_hides = []
	return hides


## Clears and returns the Show Object targets queued since the last drain.
func drain_pending_object_shows() -> Array[String]:
	var shows := _pending_object_shows
	_pending_object_shows = []
	return shows


## Clears and returns the HIGHLIGHT_AREA effects queued since the last drain - MissionPlayer runs each via _run_highlight().
func drain_pending_highlights() -> Array[Dictionary]:
	var requests := _pending_highlights
	_pending_highlights = []
	return requests


## The text the table reads for a queued highlight request: the effect's own message (variables filled in, `{hero}` = the acting hero), or a
## default sentence. Built on demand so the quest log can keep it in every language.
func highlight_text(request: Dictionary) -> String:
	var hero: String = str(request.get("hero", ""))
	var template: String = str(request.get("message", ""))
	if template.strip_edges() == "":
		template = TranslationServer.translate("{hero}: place your figure on one of the highlighted squares.") if hero != "" 				else TranslationServer.translate("Place your figure on one of the highlighted squares.")
	var variables: Array[String] = []
	for name in request.get("variables", []):
		variables.append(str(name))
	return _format_message(template, variables, hero).replace("{hero}", hero)


## Clears and returns the SPAWN_MONSTERS effects queued since the last drain (new 2026-09-19) - MissionPlayer runs each via _run_monster_spawn().
func drain_pending_monster_spawns() -> Array[Dictionary]:
	var spawns := _pending_monster_spawns
	_pending_monster_spawns = []
	return spawns


## Clears and returns whatever Move Object targets queued up since the
## last drain - same call site/reasoning as the other two drains above.
## Each entry is {"id": String, "cell": Vector3i} - `cell` is still in
## AUTHORED tile-square units at this point (see Effect.target_cell's own
## doc); MissionPlayer converts to a real fine origin_cell via
## FootprintRegistry.tile_square_to_fine_far_corner() right before calling
## LayeredMap.move_node(), so this class never needs to know that
## conversion exists.
func drain_pending_object_moves() -> Array[Dictionary]:
	var moves := _pending_object_moves
	_pending_object_moves = []
	return moves


## Fires every checkpoint-driven trigger due at `checkpoint`, then checks
## the currently-active objective node(s) - returns the first that just
## resolved as a leaf (or null). Triggers fire before objectives are
## checked so an objective can depend on a variable a trigger just wrote.
## No hero_name to thread through - a checkpoint transition has no acting
## player in context (unlike fire_prop_action() below).
func evaluate_checkpoint(checkpoint: RoundCheckpoint.Checkpoint) -> MissionObjective:
	var due: Array[MissionTrigger] = []
	for trigger in mission.triggers:
		if trigger.checkpoint == checkpoint:
			due.append(trigger)
	await _fire_triggers(due)
	return await _check_current_objectives()


## Fires every event-driven trigger watching `event_id`, then checks the
## currently-active objective node(s) - returns the first that just
## resolved as a leaf (or null). Objectives are re-checked on events too
## (not just checkpoints) since something like "found the item" is
## reported live via a PropAction, not observable only at the next
## checkpoint boundary. `hero_name` (new 2026-09-14) just passes through to
## apply_effect() for a RUN_TEST's dialog prompt - see that function's own
## doc.
## `monster` is the one a MONSTER_EVENTS event is about.
func fire_event(event_id: String, hero_name: String = "", monster: RuntimeMonster = null) -> MissionObjective:
	var due: Array[MissionTrigger] = []
	for trigger in mission.triggers:
		if trigger.watches(event_id) and (not MONSTER_EVENTS.has(event_id) or selects_monster(trigger, monster)):
			due.append(trigger)
	await _fire_triggers(due, hero_name)
	return await _check_current_objectives(hero_name)


## A hero attacked `monster` (call it once the attack is resolved and shown - resolve_attack() cannot await the effects itself; the Player and
## the story bot do). Also after the killing blow: the monster is released by then but still says which group / area / name it had.
## Without a trigger listening nothing happens at all (the objectives are not re-checked either), so an attack is as it was before.
func fire_monster_attacked(monster: RuntimeMonster, hero_name: String = "") -> MissionObjective:
	if not listens_for_attack(monster):
		return null
	return await fire_event(EVENT_MONSTER_ATTACKED, hero_name, monster)


func listens_for_attack(monster: RuntimeMonster) -> bool:
	return mission.triggers.any(func(trigger: MissionTrigger) -> bool:
		return trigger.watches(EVENT_MONSTER_ATTACKED) and selects_monster(trigger, monster))


## Applies a PropAction's own effects, then fires the event-driven half -
## both halves fire per PropAction's own doc ("firing one applies its
## effects immediately - the event-driven half of the trigger system").
## Returns the same nullable MissionObjective fire_event() does. `hero_name`
## (new 2026-09-14, required - its one caller, PlayerInteractionController.
## _offer_actions(), always has one) is the player who performed the
## action, threaded through purely so a RUN_TEST effect anywhere downstream
## of this action can address them by name in its dialog prompt.
func fire_prop_action(action: PropAction, hero_name: String, owner: InteractableEntry = null) -> MissionObjective:
	if log_evaluations:
		print("MissionRuntime.fire_prop_action: '%s' (action_id='%s', %d effect(s))" % [action.description, action.action_id, action.effects.size()])
	var previous_self := _self_object_id
	_self_object_id = owner.id if owner != null else ""
	var previous_owner := _self_prop
	_self_prop = owner
	await apply_effects(action.effects, hero_name)
	_self_object_id = previous_self
	_self_prop = previous_owner
	last_action_cancelled = last_chain_cancelled
	if last_chain_cancelled:
		last_chain_cancelled = false
		return null  # the table cancelled a Test: the action did not happen
	if action.single_shot:
		# Mutating the loaded PropAction resource instance directly is
		# safe, same reasoning as MissionTrigger.already_fired -
		# MissionIO.load_mission() already uses CACHE_MODE_IGNORE for a
		# fresh instance never saved back.
		action.already_used = true
	return await fire_event(action.action_id, hero_name)


## Sorted by priority ascending, then fired SEQUENTIALLY rather than as a
## pre-filtered batch: each trigger's conditions are re-evaluated against
## the CURRENT live variable state right before it fires, not a snapshot
## taken before the loop. This is what MissionTrigger.priority's own doc
## comment is for - "matters when one trigger's effect writes a variable
## another trigger's condition depends on" only makes sense if effects from
## an earlier trigger in this same batch are visible to a later one.
func _fire_triggers(candidates: Array[MissionTrigger], hero_name: String = "") -> void:
	var sorted: Array[MissionTrigger] = candidates.duplicate()
	sorted.sort_custom(func(a, b): return a.priority < b.priority)
	for trigger in sorted:
		if trigger.one_shot and trigger.already_fired:
			continue
		if not evaluate_conditions(trigger.conditions):
			continue
		await apply_effects(trigger.effects, hero_name)
		trigger.already_fired = true


## Evaluates every currently-watched objective group. For each group
## (mutually exclusive candidates): every candidate's optional_objectives
## are checked FIRST, each tick, for every candidate still in the group -
## not just the eventual winner - so a side objective stays completable
## for as long as its node is still a live possibility, even if a
## different sibling ends up being the one that actually resolves. THEN
## each candidate's own conditions are checked in priority order; the
## first (lowest-priority-number) one whose conditions hold wins - its
## effects apply, and the WHOLE group is replaced by its children (a
## fresh group of new candidates), discarding the other siblings entirely
## with no per-node "closed" bookkeeping needed. A winning leaf (no
## children) is returned immediately - the caller ends the game with its
## outcome. Deliberately does NOT recurse into a freshly-installed group
## the same tick - new candidates get their first real evaluation on the
## NEXT call, keeping this non-recursive and incidentally making an
## accidentally-authored cycle harmless (see _warn_on_cycles()).
func _check_current_objectives(hero_name: String = "") -> MissionObjective:
	for group_index in _current_groups.size():
		var group: Array = _current_groups[group_index]
		var sorted: Array = group.duplicate()
		sorted.sort_custom(func(a, b): return a.priority < b.priority)

		for node in sorted:
			for optional in node.optional_objectives:
				if not optional.already_achieved and optional_is_available(optional) and evaluate_conditions(optional.conditions):
					await apply_effects(optional.effects, hero_name)
					optional.already_achieved = true
					if optional.description != "":
						_pending_optional_completions.append(optional)

		for node in sorted:
			if node.already_achieved or not evaluate_conditions(node.conditions):
				continue
			node.already_achieved = true
			await apply_effects(node.effects, hero_name)
			if node.children.is_empty():
				return node
			_current_groups[group_index] = node.children.duplicate()
			break
	return null


## Optional objectives completed since the last drain (with a description to tell the table). MissionPlayer drains this after anything that can
## complete one (a checkpoint, a fired action, a defeated monster) and tells the table, like the other pending queues.
var _pending_optional_completions: Array[MissionObjective] = []


func drain_pending_optional_completions() -> Array[MissionObjective]:
	var completed := _pending_optional_completions
	_pending_optional_completions = []
	return completed


## Whether an optional objective has appeared: its "appear" conditions (MissionObjective.appear_conditions, none = always) hold right now. An already
## achieved one counts as available so it stays on the list with its tick.
func optional_is_available(optional: MissionObjective) -> bool:
	if optional.already_achieved or optional.appear_conditions.is_empty():
		return true
	var logging := log_evaluations
	log_evaluations = false  # the label asks this often
	var holds := evaluate_conditions(optional.appear_conditions)
	log_evaluations = logging
	return holds


## The optional objectives of the nodes that are current right now (the ones with a description) that have appeared:
## [{"objective", "text", "achieved"}]. An optional objective is only possible while its node is current, so once the story moves on it
## disappears from here.
func get_current_optional_objectives() -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for group in _current_groups:
		for node in group:
			for optional in node.optional_objectives:
				if optional.description != "" and optional_is_available(optional):
					found.append({"objective": optional, "text": objective_text(optional), "achieved": optional.already_achieved})
	return found


## Every currently-active objective node's own description, one per
## candidate across every watched group (see _current_groups above),
## skipping blank ones - what MissionPlayer shows the table so it never
## reveals a DAG branch/leaf that hasn't actually become reachable yet.
## Showing every ROOT's description unconditionally (what MissionPlayer
## used to do, reading mission.objectives directly) spoiled branches
## nobody has reached - this reads the runtime's own traversal frontier
## instead, which is already exactly the "what's live right now" set.
func get_current_objective_descriptions(raw: bool = false) -> Array[String]:
	var descriptions: Array[String] = []
	for group in _current_groups:
		for node in group:
			if node.description != "":
				descriptions.append(node.description if raw else objective_text(node))
	return descriptions


## An objective's description as the table sees it: $1, $2, ... replaced by the current values of its description_variables
## (a description without variables is shown as written - a plain "$5" in it is left alone).
func objective_text(objective: MissionObjective) -> String:
	if objective.description_variables.is_empty():
		return GameIcons.apply(hero_text(objective.description, ""))
	return GameIcons.apply(_format_message(objective.description, objective.description_variables, ""))


## Load-time safety net for an accidentally-authored cycle - a DFS from
## each root, push_warning() per back-edge found. Purely informational:
## nothing is stripped, because _check_current_objectives()'s "don't
## recurse into a freshly-installed group the same tick" rule already
## means a cycle can't infinite-loop at runtime - at worst it loops the
## player back through an earlier group on some LATER tick, which might
## even be an intentional "retry this chapter" design, not necessarily a
## mistake.
func _warn_on_cycles() -> void:
	for root in mission.objectives:
		_walk_for_cycles(root, [])


func _walk_for_cycles(node: MissionObjective, path: Array[MissionObjective]) -> void:
	if path.has(node):
		push_warning("MissionObjective '%s' is part of a cycle in the objectives DAG" % node.id)
		return
	var extended: Array[MissionObjective] = path.duplicate()
	extended.append(node)
	for child in node.children:
		_walk_for_cycles(child, extended)


## MissionVariable.Type, or -1 if `name` isn't a declared custom variable
## or a runtime built-in. Returns a plain `int` with a sentinel OUTSIDE the
## valid 0-3 enum range, not `Variant`/`null` - `Type.BOOL` is 0, and
## `declared == null` would need `0 == null` to reliably evaluate false
## for a bare "not found" check to be safe. round_number/player_count are
## both Type.INT (1), so this exact ambiguity was never actually exercised
## until a real custom BOOL variable was declared for the first time
## 2026-09-14 - fixed defensively to an unambiguous int sentinel rather
## than confirming whether `0 == null` was ever actually the problem.
func _declared_type(name: String) -> int:
	if BUILTIN_TYPES.has(name):
		return BUILTIN_TYPES[name] as int  # BUILTIN_TYPES is an untyped Dictionary literal - .[] returns Variant, needs an explicit cast to satisfy the -> int return type
	for variable in mission.custom_variables:
		if variable.name == name:
			return variable.type
	return MissionVariable.Type.INT if _label_counts.has(name) else -1


## A variable the game keeps itself, which no effect may write.
func _is_read_only(name: String) -> bool:
	return _label_counts.has(name) or (BUILTIN_TYPES.has(name) and not WRITABLE_BUILTINS.has(name))


## Returns `value` (coerced if needed) if it matches `type`, else null.
## BOOL/INT/STRING require an exact typeof() match; FLOAT additionally
## accepts TYPE_INT and coerces via float(value) - typing "5" instead of
## "5.0" into a float field's Inspector value is the single most common
## authoring mistake, and would otherwise spuriously warn every time. A
## genuinely null/unset value falls through this same path (typeof(null) ==
## TYPE_NIL never matches any declared type) and is correctly treated as a
## mismatch - no special-casing needed.
func _coerce(value: Variant, type: MissionVariable.Type) -> Variant:
	match type:
		MissionVariable.Type.BOOL:
			return value if typeof(value) == TYPE_BOOL else null
		MissionVariable.Type.INT:
			return value if typeof(value) == TYPE_INT else null
		MissionVariable.Type.FLOAT:
			if typeof(value) == TYPE_FLOAT:
				return value
			if typeof(value) == TYPE_INT:
				return float(value)
			return null
		MissionVariable.Type.STRING:
			return value if typeof(value) == TYPE_STRING else null
	return null


func _zero_value(type: MissionVariable.Type) -> Variant:
	match type:
		MissionVariable.Type.BOOL:
			return false
		MissionVariable.Type.INT:
			return 0
		MissionVariable.Type.FLOAT:
			return 0.0
		MissionVariable.Type.STRING:
			return ""
	return null

# ---------------------------------------------------------------- allies (Ally)

var allies: Array[Ally] = []
var _pending_ally_events: Array[Dictionary] = []  ## {kind: "joined" | "changed" | "left", ally, cells, place}: what the table has to be told
var _self_prop: InteractableEntry = null  ## the prop whose action is running
signal allies_changed


func find_ally(ally_name: String) -> Ally:
	for ally in allies:
		if ally.ally_name == ally_name:
			return ally
	return null


func ally_at(slot: int) -> Ally:
	for ally in allies:
		if ally.slot == slot:
			return ally
	return null


## The slot of a hero or an ally by name, -1 = nobody.
func figure_slot(figure_name: String) -> int:
	var ally := find_ally(figure_name)
	return ally.slot if ally != null else HeroCatalog.HERO_NAMES.find(figure_name)


func ally_slots() -> Array[int]:
	var slots: Array[int] = []
	for ally in allies:
		slots.append(ally.slot)
	return slots


## The heroes and the allies monsters go for like heroes.
func target_roster(roster: Array[int]) -> Array[int]:
	var targets := roster.duplicate()
	for ally in allies:
		if ally.is_target() and ally.targeting == Ally.Targeting.HERO:
			targets.append(ally.slot)
	return targets


## The allies a monster attacks only when it cannot attack a hero.
func last_resort_allies() -> Array[int]:
	var slots: Array[int] = []
	for ally in allies:
		if ally.is_target() and ally.targeting == Ally.Targeting.LAST:
			slots.append(ally.slot)
	return slots


func _apply_ally(effect: Effect) -> void:
	var known := find_ally(effect.ally_name)
	match effect.type:
		Effect.Type.ADD_ALLY:
			var settings := MissionAllies.of(mission, effect)
			if effect.ally_name == "" or settings == null:
				push_warning("Add Ally: no ally called '%s' - skipped" % effect.ally_name)
				return
			if known != null and not known.defeated:
				push_warning("Add Ally: '%s' is already here - skipped" % effect.ally_name)
				return
			var ally: Ally = settings.duplicate(true)
			ally.defeat_effects = effect.duplicate(true).ally_defeat_effects if effect.ally_own_defeat else ally.defeat_effects
			ally.ally_name = effect.ally_name
			ally.defeated = false
			ally.slot = known.slot if known != null else Ally.FIRST_SLOT
			while known == null and ally_at(ally.slot) != null:
				ally.slot += 1
			if known != null:
				allies[allies.find(known)] = ally
			else:
				allies.append(ally)
			var event := {"kind": "joined", "ally": ally, "cells": [] as Array[Vector3i], "place": ""}
			if effect.target_object_id == Effect.SELF_ID:
				event.merge(_self_place(), true)
			else:
				var area := mission.find_node_by_id(effect.target_object_id) as HighlightArea
				if area != null:
					event["cells"] = area.cells.duplicate()
			_pending_ally_events.append(event)
		Effect.Type.CHANGE_ALLY:
			if known == null or effect.ally == null:
				push_warning("Change Ally: '%s' is not here - skipped" % effect.ally_name)
				return
			known.apply_change(effect.ally)
			_pending_ally_events.append({"kind": "changed", "ally": known})
		Effect.Type.REMOVE_ALLY:
			if known == null:
				return
			allies.erase(known)
			set_hero_position(known.slot, null)
			_pending_ally_events.append({"kind": "left", "ally": known})
	sync_allies()


var _self_ally: Ally = null  ## whose defeat effects are running
var _self_ally_square: Variant = null  ## where it stood (position tracking), kept because a Remove Ally effect takes its token away


## An ally's defeat effects, with "Self" = the place where it stands.
func run_ally_effects(ally: Ally) -> void:
	_self_ally = ally
	_self_ally_square = hero_positions.get(ally.slot)
	await apply_effects(ally.defeat_effects, "")
	_self_ally = null


## Queues a spawn; at Effect.SELF_ID the place is remembered now, because the figure that stands there may be gone when it is carried out.
func _queue_spawn(request: Dictionary) -> void:
	if request["spawn_id"] == Effect.SELF_ID:
		request["self"] = _self_place()
	_pending_monster_spawns.append(request)


## The spawn area for a request at "Self": a square per monster, on the place or as near as possible. No squares when only the name of the place is
## known (request["self"]["place"]). Not part of the mission.
func self_spawn_area(request: Dictionary, spawned: Array[RuntimeMonster], board: Dictionary) -> MonsterSpawn:
	var area := MonsterSpawn.new()
	var wanted: Array = request["self"].get("cells", [])
	if wanted.is_empty():
		return area
	var taken := occupied_squares()
	for monster in spawned:
		var spot: Variant = MonsterMovement.landing_spot(board, monster.size, MonsterMovement.settle(board, wanted[0] - Vector3i(1, 0, 1)), taken)
		if spot == null:
			break
		for square in MonsterMovement.block(spot, monster.size):
			taken[square] = true
		area.cells.append(spot + Vector3i(monster.size, 0, monster.size))  # (a spawn tile is the far corner of a large monster)
	return area


## Where the monster, ally or prop stands whose own effect is running: {cells (1-based tile squares), place (its name, when only that is known)}.
func _self_place() -> Dictionary:
	var cells: Array[Vector3i] = []
	if _self_ally != null:
		if _self_ally_square != null:
			cells.append(_self_ally_square + Vector3i(1, 0, 1))
			return {"cells": cells}
		return {"place": _self_ally.ally_name}
	if _self_monster != null:
		if _self_monster.placed:
			for square in MonsterMovement.block(_self_monster.position, _self_monster.size):
				cells.append(square + Vector3i(1, 0, 1))
			return {"cells": cells}
		return {"place": _self_monster.display_name()}
	if _self_prop != null:
		for cell in MissionSight.cells_of(_self_prop):
			var square := MonsterMovement._square_of(cell, _self_prop.origin_cell.y) + Vector3i(1, 0, 1)
			if not cells.has(square):
				cells.append(square)
	return {"cells": cells}


## Position tracking: puts a joining ally on the first free one of `cells`, else as near as possible to them or to a hero of `roster`.
func place_ally(ally: Ally, cells: Array[Vector3i], board: Dictionary, roster: Array[int]) -> void:
	set_hero_position(ally.slot, null)
	var taken := occupied_squares()
	var wanted: Array[Vector3i] = []
	for cell in cells:
		var square := MonsterMovement.settle(board, cell - Vector3i(1, 0, 1))
		if MonsterMovement.can_place(board, square, 1, taken):
			set_hero_position(ally.slot, square)
			return
		wanted.append(square)
	for slot in roster:
		if hero_positions.has(slot):
			wanted.append(hero_positions[slot])
	for square in wanted:
		var spot: Variant = MonsterMovement.landing_spot(board, 1, square, taken)
		if spot != null:
			set_hero_position(ally.slot, spot)
			return


## The names behind the slots, and everybody who shows the allies.
func sync_allies() -> void:
	for ally in allies:
		HeroCatalog.ally_names[ally.slot] = ally.ally_name
	allies_changed.emit()


## The attack on the ally does `damage`, its defense roll had `successes`: defeated when what is left reaches its health, else nothing happens
## (the game's rule). The caller runs its defeat effects.
func attack_ally(ally: Ally, damage: int, successes: int) -> bool:
	if not ally.is_target() or maxi(damage - successes, 0) < ally.health:
		return false
	defeat_ally(ally)
	return true


func defeat_ally(ally: Ally) -> void:
	ally.defeated = true
	sync_allies()


## The allies that left, taken out first: their figures go before anything new is placed.
func drain_pending_ally_departures() -> Array[Dictionary]:
	var left := _pending_ally_events.filter(func(event: Dictionary) -> bool: return event["kind"] == "left")
	_pending_ally_events.assign(_pending_ally_events.filter(func(event: Dictionary) -> bool: return event["kind"] != "left"))
	var events: Array[Dictionary] = []
	events.assign(left)
	return events


func drain_pending_ally_events() -> Array[Dictionary]:
	var events := _pending_ally_events
	_pending_ally_events = []
	return events


# ---------------------------------------------------------------- position tracking

## Puts hero `slot` on `square` (or takes it off the board with a null square).
func set_hero_position(slot: int, square: Variant) -> void:
	if square == null:
		hero_positions.erase(slot)
	else:
		hero_positions[slot] = square
	positions_changed.emit()


## Puts `monster` on `square` (the corner of its base with the lowest x and z).
func set_monster_position(monster: RuntimeMonster, square: Vector3i) -> void:
	monster.position = square
	monster.placed = true
	positions_changed.emit()


## The squares every figure on the board covers, except `skip` (a hero slot or a RuntimeMonster): {square: true}. For checking a drop.
func occupied_squares(skip: Variant = null) -> Dictionary:
	var taken: Dictionary = {}
	for slot: int in hero_positions:
		if typeof(skip) == TYPE_INT and int(skip) == slot:
			continue
		taken[hero_positions[slot]] = true
	for monster in monsters:
		if (skip is RuntimeMonster and monster == skip) or not monster.placed:
			continue
		for square in MonsterMovement.block(monster.position, monster.size):
			taken[square] = true
	return taken


## hero_positions as a plain dictionary for a save (slot -> [x, height, z]).
func hero_positions_state() -> Dictionary:
	var state: Dictionary = {}
	for slot: int in hero_positions:
		var square: Vector3i = hero_positions[slot]
		state[slot] = [square.x, square.y, square.z]
	return state


func load_hero_positions(state: Dictionary) -> void:
	hero_positions.clear()
	for slot in state:
		var spot: Array = state[slot]
		if spot.size() == 3:
			hero_positions[int(slot)] = Vector3i(int(spot[0]), int(spot[1]), int(spot[2]))


## The heroes of `roster` that stand on the board: {slot: square}.
func placed_heroes(roster: Array[int]) -> Dictionary:
	var placed: Dictionary = {}
	for slot in roster:
		if hero_positions.has(slot):
			placed[slot] = hero_positions[slot]
	return placed


## What `monster` does in its activation (MonsterMovement.plan()) on `board`, against the placed heroes of `roster`. Changes nothing;
## record_targeted() when the activation is carried out.
func plan_activation(monster: RuntimeMonster, board: Dictionary, roster: Array[int], hero_weapons: Dictionary, rng: RandomNumberGenerator = null, stats: Dictionary = {}) -> Dictionary:
	var others: Array = []
	for other in monsters:
		if other != monster and other.placed:
			others.append({"square": other.position, "size": other.size})
	var context := targeting_context(hero_weapons)
	if stats.is_empty() and TargetRule.goes_for_anyone(monster):
		return _plan_against_anyone(monster, board, roster, context, rng)
	var companions: Dictionary = {}  # attacked only when no hero can be
	var in_the_way: Dictionary = {}
	for ally in allies:
		if not hero_positions.has(ally.slot):
			continue
		if ally.defeated:
			others.append({"square": hero_positions[ally.slot], "size": 1})
		elif ally.targeting == Ally.Targeting.LAST:
			companions[ally.slot] = hero_positions[ally.slot]
		elif ally.targeting == Ally.Targeting.NEVER:
			in_the_way[ally.slot] = hero_positions[ally.slot]
	return MonsterMovement.plan_with_companions(board, monster, monster.position, monster.size, placed_heroes(target_roster(roster)), companions,
		in_the_way, others, context, rng, stats)


## Slots of monsters as TARGETS of another monster (TargetRule.goes_for_anyone()): MONSTER_SLOT + the number in their id.
const MONSTER_SLOT := 1000


## The slot of a monster as a target; HeroCatalog.slot_name() then gives its name with the chip.
func monster_slot(monster: RuntimeMonster) -> int:
	var slot := MONSTER_SLOT + int(monster.id.get_slice("_", 1))
	HeroCatalog.ally_names[slot] = tr("%s (%s chip)") % [monster.display_name(), MonsterChip.display_name(monster.chip)]
	return slot


func monster_at_slot(slot: int) -> RuntimeMonster:
	if slot >= MONSTER_SLOT:
		for monster in monsters:
			if monster_slot(monster) == slot:
				return monster
	return null


## Everybody a monster without friends can go for: heroes, allies that can be attacked, the other monsters.
func anyone_but(monster: RuntimeMonster, roster: Array[int]) -> Array[int]:
	var slots := roster.duplicate()
	for ally in allies:
		if ally.is_target():
			slots.append(ally.slot)
	for other in monsters:
		if other != monster:
			slots.append(monster_slot(other))
	return slots


## plan_activation() for a monster that goes for the closest figure: the other monsters are targets like heroes (a large one by the square of
## its base nearest to it).
func _plan_against_anyone(monster: RuntimeMonster, board: Dictionary, roster: Array[int], context: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var figures: Dictionary = {}
	var in_the_way: Dictionary = {}
	for slot in anyone_but(monster, roster):
		var other := monster_at_slot(slot)
		if other == null:
			if hero_positions.has(slot):
				figures[slot] = hero_positions[slot]
		elif other.placed:
			var squares := MonsterMovement.block(other.position, other.size)
			squares.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return (a - monster.position).length_squared() < (b - monster.position).length_squared())
			figures[slot] = squares[0]
			for index in range(1, squares.size()):
				in_the_way["%d/%d" % [slot, index]] = squares[index]
	for ally in allies:
		if hero_positions.has(ally.slot) and not figures.has(ally.slot):
			in_the_way[ally.slot] = hero_positions[ally.slot]
	return MonsterMovement.plan_with_companions(board, monster, monster.position, monster.size, figures, {}, in_the_way, [], context, rng)


## The context MonsterTargeting.choose_target() reads.
func targeting_context(hero_weapons: Dictionary) -> Dictionary:
	return {"weapons": hero_weapons, "attacks_made": hero_attacks_made, "times_targeted": hero_times_targeted, "wounds": hero_wounds}


## Counts a hero as targeted (the Focus / Spread target rules read it).
func record_targeted(slot: int) -> void:
	if slot >= 0:
		hero_times_targeted[slot] = int(hero_times_targeted.get(slot, 0)) + 1


## A monster walks into a hazard (MonsterMovement.Hazard): spikes = SPIKE_DAMAGE damage, poison = Enfeebled, ember = Doomed and Afflicted.
## Returns {"text": what happened (empty for water), "defeated": bool}.
func apply_hazard(monster: RuntimeMonster, hazard: int) -> Dictionary:
	match hazard:
		MonsterMovement.Hazard.SPIKES:
			var hit := damage_monster(monster, MonsterMovement.SPIKE_DAMAGE)
			return {"text": tr("%s steps on spikes: %d damage.") % [monster.display_name(), MonsterMovement.SPIKE_DAMAGE], "defeated": hit["defeated"]}
		MonsterMovement.Hazard.POISON:
			var got := add_condition(monster, MonsterCondition.Kind.ENFEEBLED)
			return {"text": tr("%s walks through poison: Enfeebled.") % monster.display_name() if got else "", "defeated": false}
		MonsterMovement.Hazard.EMBER:
			var names: Array[String] = []
			for kind in [MonsterCondition.Kind.DOOMED, MonsterCondition.Kind.AFFLICTED]:
				if add_condition(monster, kind):
					names.append(MonsterCondition.display_name(kind))
			return {"text": tr("%s walks through embers: %s.") % [monster.display_name(), ", ".join(names)] if not names.is_empty() else "", "defeated": false}
	return {"text": "", "defeated": false}
