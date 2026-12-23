class_name StoryBot
extends RefCounted

## The story bot: plays a mission many times without a screen, through the REAL mission rules (MissionRuntime), to see whether it can be won
## and whether everything the author made can actually happen. It plays the "logic" of the game only:
## - every round it uses the props' actions that are on offer (with a hero that may use them) and attacks monsters on the board (the
##   app's own attack rules; the attack roll is the dice or 1-3 successes) - in a random order, preferring what it has not done yet in this run;
## - Tests and yes/no questions are answered at random (StoryBotDialog), so both outcomes get played over the runs;
## - the round loop fires the checkpoints in the same order as the Player (MissionPlayer), and what the effects queue for the board is
##   carried out as data (a stage becomes visible, a prop is removed, monsters are registered...).
## With `use_dice` the bot rolls the game's dice (Dice) with the basic numbers of the hero cards (HeroCatalog.HERO_*): Tests = two black
## dice, a hero's attack = its attack die, its defense against a monster's attack = its defense die (each success cancels 1 damage), a hero
## at 0 health is wounded and back at full health; advantages are turned into successes (fatigue is not tracked). Surges, hero abilities,
## stat modifiers and armor are not played. Heroes move their card's movement when walking the map. Without dice: attacks have `attack_successes`, Tests pass `pass_chance` of the time and monsters wound `wound_chance` of the time.
## `run_all()` returns a report (see _report()): outcomes, rounds to a win, and what never happened in any run.

## The heroes playing (HeroCatalog slots).
var roster: Array[int] = [0, 1, 2, 3]
## Optional Callable(game index) -> Array[int]: a new party for every game of run_all() (the balance test picks heroes at random, so every
## hero gets played); the party size should stay the same.
var roster_picker: Callable
var difficulty := 2
var runs := 100
var max_rounds := 30
## Prop actions / attacks per round; 0 = two per hero.
var moves_per_round := 0
## Successes of a hero's attack (random between the two, the app's own attack rules do the rest: weapon damage 3, the monster's defense roll,
## weaknesses). The real numbers depend on the hero's dice and skills, which the app does not know.
var attack_successes := Vector2i(1, 3)
## Chance that a monster that acts wounds a hero (0 = the party wins every fight). When walking the map only a monster that can actually
## attack this activation wounds (its target).
var wound_chance := 0.0
## Walk the map: heroes start on the start squares and every round each hero has one free move and two actions (interact, move or
## attack); a prop is used from on or next to it, a monster attacked from within the hero's weapon range; monsters move with the app's
## own monster movement (MonsterMovement). Off, or a mission without start squares: the bot does `moves_per_round` things anywhere.
var walk_map := true
var pass_chance := 0.5
## Roll the dice (see the class comment); off = the % settings above.
var use_dice := true
## How often (0-1) a hero picks something that helps the objective the story is at now (StoryBotFocus), when there is something; the rest
## of the time it explores like before. The author's per-action hints (PropAction.bot_hint) and monsters marked "kill first"
## (MonsterTemplate.bot_focus) always count: such a monster is attacked before anything else whenever a hero can reach it.
var focus := 0.7
## Turn advantages into successes (a fatigue token each; fatigue is not tracked).
var use_advantage := true
## The app plays the overlord's cards against the party (Overlord).
var use_overlord := false
var _overlord: Overlord
## The party's experience (the campaign's XP counter): stands in for the skills, armor and gear the heroes have by then (the author's rule of
## thumb, 2026-12-05, see `_attack_bonus()` / `_defense_bonus()`). In a campaign the bot passes the counter of that moment.
var experience := 0
## Every `heal_every` rounds the hero that misses the most health recovers `heal_amount` (0 = never); stands in for healing abilities.
var heal_every := 4
var heal_amount := 3
var yes_chance := 0.5
var seed := 1
## Values the campaign gives the mission (a chapter's "give to the mission"): mission variable -> value.
var inputs: Dictionary = {}
## Callable(done: int, total: int): called after every run of run_all(), which then waits a frame (so a window can show progress).
var on_progress: Callable
## Callable(text): what the game being played is at ("game 3 - round 7"), for the window.
var on_status: Callable
## Set to stop: the game being played ends at the next pause and run_all() reports the games finished so far.
var cancelled := false
## Callable() -> bool: also stops the bot (CampaignBot hands its own flag down).
var cancel_check: Callable
## The bot works at most this long before giving the editor a frame, so the editor stays usable while it plays.
const SLICE_MSEC := 12
static var _slice_start := 0
var _game_label := ""

var _source: MissionData

# ---- one run
var _mission: MissionData
var _runtime: MissionRuntime
var _dialog: StoryBotDialog
var _rng: RandomNumberGenerator
var _round := 1
var _lines: Array[String] = []
var _keep_lines := false
var _defeated: Array[RuntimeMonster] = []
var _hurt: Array[RuntimeMonster] = []  ## dropped below their threshold (HealthTrigger)
var _done_moves: Dictionary = {}
var _ended: MissionObjective = null
var _lost_by_wounds := ""
var _health: Dictionary = {}  ## slot -> health left (with dice)
var _unreachable_run: Dictionary = {}  ## action keys the heroes could not walk to in this game
var _stats: Dictionary = {}
var _all_effects: Array[Effect] = []  ## _mission.all_effects() of the game (random spawns are counted by their index in it)
var _walking := false
var _board: Dictionary = {}
var _board_dirty := true
var _hero_weapons: Dictionary = {}  ## slot -> Array[Weapon] (the first card of each of the hero's weapon types)
var _hero_range: Dictionary = {}    ## slot -> squares (1 = melee)
var _paths_cache: Dictionary = {}   ## slot -> _paths() result, until a figure moves, a monster comes or goes, or the board changes

# ---- over all runs
var _seen: Dictionary = {}  ## "kind|id" -> times, everything that happened in some run


func _init(mission: MissionData) -> void:
	_source = mission


## Plays `runs` games and returns the report.
func run_all() -> Dictionary:
	_seen.clear()
	var results: Array[Dictionary] = []
	var sample_win: Array[String] = []
	var sample_other: Array[String] = []
	for index in runs:
		if is_cancelled():
			break
		var keep := sample_win.is_empty() or sample_other.is_empty()
		_game_label = "Game %d of %d - " % [index + 1, runs]
		_status(_game_label + "round 1")
		if roster_picker.is_valid():
			roster.assign(roster_picker.call(index))
		var result := await run_once(seed + index, keep)
		if result["outcome"] == "cancelled":
			break
		results.append(result)
		if on_progress.is_valid():
			on_progress.call(index + 1, runs)
			await (Engine.get_main_loop() as SceneTree).process_frame
		if keep and result["outcome"] == "win" and sample_win.is_empty():
			sample_win = result["lines"]
		elif keep and result["outcome"] != "win" and sample_other.is_empty():
			sample_other = result["lines"]
	return _report(results, sample_win, sample_other)


## One game. Returns {outcome: win|lose|stuck, rounds, objective, lines (when `keep_lines`), ...}.
func run_once(run_seed: int, keep_lines: bool = false) -> Dictionary:
	_mission = _source.duplicate(true) as MissionData
	_mission.upgrade_legacy_starts()
	_rng = RandomNumberGenerator.new()
	_rng.seed = run_seed
	_lines.clear()
	_keep_lines = keep_lines
	_defeated.clear()
	_done_moves.clear()
	_ended = null
	_lost_by_wounds = ""
	_health.clear()
	_unreachable_run.clear()
	for slot in roster:
		_health[slot] = HeroCatalog.HERO_HEALTH[slot]
	_stats = {"actions": 0, "attacks": 0, "spawned": 0, "tests": 0, "defeated": 0, "wounds": 0, "damage_taken": 0, "wounds_by": {},
		"random_spawned": 0, "random_by": {}, "random_fired": {}}
	_all_effects = _mission.all_effects()
	_round = 1
	_dialog = StoryBotDialog.new()
	_dialog.rng = _rng
	_dialog.pass_chance = pass_chance
	_dialog.use_dice = use_dice
	_dialog.use_advantage = use_advantage
	_dialog.yes_chance = yes_chance
	_dialog.on_text = _on_dialog
	_mission.active_table_id = _mission.initial_table_id()
	_runtime = MissionRuntime.new(_mission)
	_runtime.log_evaluations = false
	_runtime.dialog = _dialog
	_runtime.party_roster = roster
	_runtime.assign_hero_numbers(roster)
	_runtime.set_variable("ai_bot", true)  # the built-in: a mission can make its puzzles easier for the bot
	_runtime.sync_builtins(_round, roster.size())
	_runtime.set_difficulty(difficulty)
	for name in inputs:
		_runtime.preset_variable(name, inputs[name])
	_runtime.world_flush_requested.connect(_on_flush)
	_paths_cache.clear()
	_runtime.positions_changed.connect(func(): _paths_cache.clear())
	_runtime.monsters_changed.connect(func(): _paths_cache.clear())
	_runtime.monster_defeated.connect(func(monster: RuntimeMonster): _defeated.append(monster))
	_runtime.monster_hurt.connect(func(monster: RuntimeMonster): _hurt.append(monster))
	_hurt.clear()
	_note("Round 1 - the mission starts")
	for group_id in _mission.find_starting_group_ids():
		_reveal(group_id)
	_board_dirty = true
	_setup_heroes()
	_walking = walk_map and _place_heroes()
	_runtime.track_positions = _walking
	_overlord = null
	if use_overlord:
		_overlord = Overlord.new(Overlord.Mode.APP, _runtime, roster)
		_overlord.rng.seed = run_seed
		_overlord.xp += experience + _mission.overlord_xp
		await _overlord.prepare_hand()
	var outcome := await _play()
	_overlord = null
	_collect_coverage()
	_dialog.free()
	var reached := ""
	if _ended != null:
		reached = _ended.description
	elif _lost_by_wounds != "":
		reached = _lost_by_wounds
	_stats["alive_at_end"] = _runtime.monsters.size()
	_stats["lost_by_wounds"] = _lost_by_wounds != ""
	_stats["roster"] = roster.duplicate()
	var result := {"outcome": outcome, "rounds": _round, "objective": reached, "lines": _lines.duplicate(), "stats": _stats.duplicate(),
		"open": _runtime.get_current_objective_descriptions(true) if outcome == "stuck" else [], "variables": _runtime.get_variables_state(),
		"why": StoryBotFocus.stuck_reasons(_mission, _runtime, _unreachable_run) if outcome == "stuck" else []}
	_runtime = null
	return result


func _play() -> String:
	if not await _checkpoint(RoundCheckpoint.Checkpoint.BEFORE_PLAYER_PHASE):
		return _outcome()
	while _round <= max_rounds:
		await breathe()
		if is_cancelled():
			return "cancelled"
		if _overlord != null:
			_overlord.begin_turn()
			await _overlord.choose()
			await _overlord.tell_regroup()
			if not await _overlord_reveal(Overlord.Moment.NOW):
				return _outcome()
		if not await _checkpoint(RoundCheckpoint.Checkpoint.PLAYER_PHASE):
			return _outcome()
		if not await _player_phase():
			return _outcome()
		for checkpoint in [RoundCheckpoint.Checkpoint.AFTER_PLAYER_PHASE, RoundCheckpoint.Checkpoint.BEFORE_DARKNESS_PHASE,
				RoundCheckpoint.Checkpoint.DARKNESS_PHASE]:
			if not await _checkpoint(checkpoint):
				return _outcome()
			if checkpoint == RoundCheckpoint.Checkpoint.AFTER_PLAYER_PHASE and not await _overlord_reveal(Overlord.Moment.PLAYER_END):
				return _outcome()
		if not await _monster_phase():
			return _outcome()
		if not await _checkpoint(RoundCheckpoint.Checkpoint.AFTER_DARKNESS_PHASE):
			return _outcome()
		_heal()
		_round += 1
		_runtime.sync_builtins(_round, roster.size())
		_note("Round %d" % _round)
		_status("%sround %d" % [_game_label, _round])
		if not await _checkpoint(RoundCheckpoint.Checkpoint.BEFORE_PLAYER_PHASE):
			return _outcome()
	_round = max_rounds
	return "stuck"


func _outcome() -> String:
	if is_cancelled():
		return "cancelled"
	if _lost_by_wounds != "":
		return "lose"
	if _ended == null:
		return "stuck"
	return "win" if _ended.outcome == MissionObjective.Outcome.WIN else "lose"


## Fires a checkpoint like MissionPlayer._advance_to(); false = the game ended.
func _checkpoint(checkpoint: RoundCheckpoint.Checkpoint) -> bool:
	var objective := await _runtime.evaluate_checkpoint(checkpoint)
	return await _after_change(objective)


## What the Player does after anything that applied effects: optional objectives, the board queues, defeated monsters, wake-ups.
func _after_change(objective: MissionObjective) -> bool:
	if objective != null:
		return _end(objective)
	for optional in _runtime.drain_pending_optional_completions():
		_mark("optional", optional.id)
		_note("Optional objective completed: %s" % optional.description)
	await _drain_world()
	_runtime.check_wake_conditions()
	while not _hurt.is_empty():
		var weakened: RuntimeMonster = _hurt.pop_front()
		_note("%s drops below its health threshold (%d hitpoints)" % [weakened.display_name(), weakened.hitpoints])
		await _runtime.run_hurt_effects(weakened)
		objective = await _runtime.fire_event(MissionRuntime.EVENT_MONSTER_HURT)
		if objective != null:
			return _end(objective)
		await _drain_world()
	while not _defeated.is_empty():
		var gone: RuntimeMonster = _defeated.pop_front()
		_mark("defeated", gone.display_name())
		if gone.escaped:
			_note("%s escapes" % gone.display_name())
			if gone.escape != null:
				await _runtime.apply_effects(gone.escape.pass_effects, "")
			objective = await _runtime.fire_event(MissionRuntime.EVENT_MONSTER_ESCAPED)
		else:
			_note("%s is defeated" % gone.display_name())
			_stats["defeated"] = int(_stats["defeated"]) + 1
			await _runtime.run_monster_effects(gone, gone.defeat_effects)
			objective = await _runtime.fire_event(MissionRuntime.EVENT_MONSTER_DEFEATED, "", gone)
		if objective != null:
			return _end(objective)
		await _drain_world()
	return await _overlord_damage()


func _end(objective: MissionObjective) -> bool:
	_ended = objective
	_note("GAME OVER - %s: %s" % ["won" if objective.outcome == MissionObjective.Outcome.WIN else "lost", objective.description])
	return false


func _on_flush() -> void:
	await _drain_world()
	_runtime.mark_world_flushed()


## MissionPlayer.drain_world_queues() as data.
func _drain_world() -> void:
	for group_id in _runtime.drain_pending_stage_reveals():
		_reveal(group_id)
	var table := _runtime.drain_pending_table_switch()
	if table != "":
		var target := "" if table == Effect.MAIN_TABLE else table
		if target != _mission.active_table_id:
			_runtime.clear_monsters()
			_mission.active_table_id = target
			_board_dirty = true
			_mark("table", target)
			_note("The table switches to %s" % ("the main table" if target == "" else MissionLogicCheck._node_name(_mission.find_table(target))))
			for group_id in _mission.find_starting_group_ids():
				_reveal(group_id)
			if _walking:
				for slot in roster + _runtime.ally_slots():
					_runtime.set_hero_position(slot, null)  # (signals, so the cached routes are dropped)
				_place_heroes()
	for removed_id in _runtime.drain_pending_object_removals():
		_board_dirty = true
		var node := _mission.find_node_by_id(removed_id)
		if node is InteractableEntry:
			_mission.interactables.erase(node)
			_note("Removed: %s" % MissionLogicCheck._node_name(node))
		elif node is TilePlacement:
			_mission.floor_placements.erase(node)
			_mission.underlay_placements.erase(node)
			_note("Removed: %s" % MissionLogicCheck._node_name(node))
	for shown_id in _runtime.drain_pending_object_shows():
		var node := _mission.find_node_by_id(shown_id)
		if node != null:
			node.visible = true
			_board_dirty = true
			_mark("shown", shown_id)
	for hidden_id in _runtime.drain_pending_object_hides():
		var node := _mission.find_node_by_id(hidden_id)
		if node != null:
			node.visible = false
			_board_dirty = true
	_runtime.drain_pending_object_moves()  # positions are not played
	for gone in _runtime.drain_pending_monster_removals():
		_note("%s leaves the board" % gone.display_name())
	for request in _runtime.drain_pending_monster_spawns():
		_spawn(request)
	for event in _runtime.drain_pending_ally_events():
		var ally: Ally = event["ally"]
		_note("Ally %s %s%s" % [ally.ally_name, event["kind"], "" if event["kind"] == "left" else ": " + ally.summary().replace("\n", " ")])
		if event["kind"] == "joined" and _walking and _runtime.find_ally(ally.ally_name) == ally:
			_runtime.place_ally(ally, event["cells"], _get_board(), roster)
	for highlight in _runtime.drain_pending_highlights():
		_note("Highlighted squares: %s" % _runtime.highlight_text(highlight))


func _reveal(group_id: String) -> void:
	for group in _mission.groups:
		if group.id == group_id and not group.visible:
			group.visible = true
			_board_dirty = true
			_mark("stage", group_id)
			_note("Stage revealed: %s" % MissionLogicCheck._node_name(group))


## MissionPlayer._run_monster_spawn() without the dialogs and figures.
func _spawn(request: Dictionary) -> void:
	var spawned: Array[RuntimeMonster] = []
	var names: Array[String] = []
	for template: MonsterTemplate in request["monsters"]:
		if MonsterDisplay.find_monster(template.folder).is_empty() or template.base_archetype == null:
			_mark("spawn_failed", template.full_name())
			continue
		var registered := _runtime.register_monster(template)
		if registered == null:
			_mark("spawn_failed", template.full_name())
			continue
		spawned.append(registered)
		names.append(registered.display_name())
	_runtime.mark_spawn_batch(spawned, request)
	if _walking:
		var area := _mission.find_node_by_id(str(request.get("spawn_id", ""))) as MonsterSpawn
		if request.has("self"):
			area = _runtime.self_spawn_area(request, spawned, _get_board())
		if area != null:
			for i in mini(spawned.size(), area.cells.size()):
				var size_tiles := spawned[i].size
				var anchor := area.cells[i]
				_runtime.set_monster_position(spawned[i], MonsterMovement.settle(_get_board(), Vector3i(anchor.x - size_tiles, anchor.y, anchor.z - size_tiles)))
	_stats["spawned"] = int(_stats["spawned"]) + spawned.size()
	var random: Effect = request.get("random_effect")
	if random != null and _all_effects.has(random):  # (not the overlord's)  # a Spawn Random Monsters effect: counted per effect (its index in all_effects(), the same in the editor's mission)
		var index := _all_effects.find(random)
		_stats["random_spawned"] = int(_stats["random_spawned"]) + spawned.size()
		_stats["random_by"][index] = int(_stats["random_by"].get(index, 0)) + spawned.size()
		_stats["random_fired"][index] = int(_stats["random_fired"].get(index, 0)) + 1
	_mark("spawn", str(request.get("spawn_id", "")))
	if not names.is_empty():
		_note("Monsters appear%s: %s" % [" (unaware)" if bool(request.get("unaware", false)) else "", ", ".join(names)])


# ---------------------------------------------------------------- the phases

func _player_phase() -> bool:
	if _walking:
		return await _walk_phase()
	var budget := moves_per_round if moves_per_round > 0 else roster.size() * 2
	for step in budget:
		await breathe()
		if is_cancelled():
			return false
		var moves := _moves()
		if moves.is_empty():
			break
		if not await _perform(_pick(moves)):
			return false
	return true


## Does one move (attack a monster, or use a prop's action) with the move's hero; false = the game ended.
func _perform(move: Dictionary) -> bool:
	_done_moves[move["key"]] = true
	if move.has("monster"):
		var monster: RuntimeMonster = move["monster"]
		_stats["attacks"] = int(_stats.get("attacks", 0)) + 1
		var successes := _attack_roll(move["hero"]) if use_dice else _rng.randi_range(attack_successes.x, attack_successes.y)
		var weapons: Array = _hero_weapons.get(move["hero"], [])
		var ally := _runtime.ally_at(move["hero"])
		if ally != null:
			weapons = [ally.weapon()]
		var weapon: Weapon = weapons[_rng.randi() % weapons.size()] if not weapons.is_empty() else Weapon.placeholder()
		var hit := _runtime.resolve_attack(monster, successes, weapon, [], move["hero"])
		_note("%s attacks %s with %s (%d successes): %d damage%s" % [HeroCatalog.slot_name(move["hero"]), monster.display_name(), "the " + weapon.weapon_name if ally == null else "its own dice",
			successes, int(hit.get("dealt", 0)), ", defeated" if bool(hit.get("defeated", false)) else " (%d hitpoints left)" % monster.hitpoints])
		return await _after_change(await _runtime.fire_monster_attacked(monster, HeroCatalog.slot_name(move["hero"])))
	var entry: InteractableEntry = move["entry"]
	var action: PropAction = move["action"]
	var hero_name := HeroCatalog.slot_name(move["hero"])
	_stats["actions"] = int(_stats["actions"]) + 1
	_mark("action", _action_key(entry, action))
	_note("%s: %s (%s)" % [hero_name, MissionLogicCheck._action_name(action), MissionLogicCheck._node_name(entry)])
	var objective := await _runtime.fire_prop_action(action, hero_name, entry)
	return await _after_change(objective)


## What the party can do now: every action on offer of every prop the players can see (with a hero allowed to use it), and - in "the
## party wins" mode - attacking any monster on the board (an attack wakes an unaware one, as in the game).
func _moves(for_slot: int = -1) -> Array[Dictionary]:
	var moves: Array[Dictionary] = []
	for entry in _mission.interactables:
		if not _mission.is_effectively_visible(entry) or not bool(entry.props.get("interactible", true)):
			continue
		for action in _runtime.available_actions(entry):
			if action.single_shot and action.already_used:
				continue
			var heroes: Array[int] = []
			for slot in (roster if not Ally.is_ally(for_slot) else [for_slot]):
				if action.allows_hero(slot):
					heroes.append(slot)
			if heroes.is_empty():
				continue
			_mark("offered", _action_key(entry, action))
			moves.append({"key": "a:" + _action_key(entry, action), "entry": entry, "action": action, "hero": heroes[_rng.randi() % heroes.size()]})
	for monster in _runtime.monsters:
		if monster.can_be_attacked():
			moves.append({"key": "m:" + monster.id, "monster": monster, "hero": roster[_rng.randi() % roster.size()]})
	return moves


## Something not done yet in this run first (most of the time), else anything.
func _pick(all_moves: Array[Dictionary]) -> Dictionary:
	var steered := _steer(all_moves)
	var moves: Array[Dictionary] = steered["moves"]
	if bool(steered["focused"]):
		return moves[_rng.randi() % moves.size()]
	var fresh: Array[Dictionary] = []
	for move in moves:
		if not _done_moves.has(move["key"]):
			fresh.append(move)
	if not fresh.is_empty() and _rng.randf() < 0.85:
		return fresh[_rng.randi() % fresh.size()]
	return moves[_rng.randi() % moves.size()]


## A hero is wounded; false = the game ended.
func _wound(slot: int, by: String) -> bool:
	var wounds := _runtime.wound_hero(slot)
	_stats["wounds"] = int(_stats["wounds"]) + 1
	_stats["wounds_by"][slot] = int(_stats["wounds_by"].get(slot, 0)) + 1
	_note("%s wounds %s (wound %d)" % [by, HeroCatalog.slot_name(slot), wounds])
	_mark("wound", str(slot))
	if wounds >= MissionRuntime.HERO_WOUND_LIMIT:
		_lost_by_wounds = "a hero was wounded a third time"
		_note("GAME OVER - lost: %s was wounded a third time" % HeroCatalog.slot_name(slot))
		return false
	var objective := await _runtime.fire_event(MissionRuntime.EVENT_HERO_WOUNDED, HeroCatalog.slot_name(slot))
	return await _after_change(objective)


## The overlord's card, when this is its moment (Overlord); false = the game ended.
func _overlord_reveal(moment: int) -> bool:
	if _overlord == null:
		return true
	await _overlord.resolve(moment)
	return await _after_change(null)


## The damage the overlord's cards did to heroes; false = the game ended.
func _overlord_damage() -> bool:
	var damage := _overlord.take_damage() if _overlord != null else {}
	for slot: int in damage:
		if not use_dice:
			continue
		_stats["damage_taken"] = int(_stats["damage_taken"]) + int(damage[slot])
		_health[slot] = int(_health.get(slot, HeroCatalog.HERO_HEALTH[slot])) - int(damage[slot])
		if int(_health[slot]) <= 0:
			_health[slot] = HeroCatalog.HERO_HEALTH[slot]
			if not await _wound(slot, "The overlord"):
				return false
	return true


func _monster_phase() -> bool:
	_runtime.check_wake_conditions()
	var results := _runtime.apply_affliction()
	for entry in results:
		if entry["defeated"]:
			_note("%s dies of its affliction" % (entry["monster"] as RuntimeMonster).display_name())
	if not await _after_change(null) or not await _overlord_reveal(Overlord.Moment.MONSTER_START):  # (_after_change also runs what affliction hurt)
		return false
	for monster in _runtime.monsters.duplicate():
		await breathe()
		if is_cancelled():
			return false
		if not _runtime.monsters.has(monster) or monster.unaware:
			continue
		var targets := _runtime.anyone_but(monster, roster) if TargetRule.goes_for_anyone(monster) else _runtime.target_roster(roster)
		var slot: int = targets[_rng.randi() % targets.size()]
		if _walking and monster.placed:
			var plan := _runtime.plan_activation(monster, _get_board(), roster, _hero_weapons, _rng)
			var before: Vector3i = monster.position
			_runtime.set_monster_position(monster, plan["end"])
			var target: int = plan["target"]
			if bool(plan["attack"]) and target >= 0:
				_note("%s %sattacks %s" % [monster.display_name(), "moves and " if plan["end"] != before else "", HeroCatalog.slot_name(target)])
				slot = target
			else:
				if plan["end"] != before:
					_note("%s moves %d squares%s" % [monster.display_name(), (plan["path"] as Array).size() - 1, " towards " + HeroCatalog.slot_name(target) if target >= 0 else ""])
				continue
		var victim := _runtime.monster_at_slot(slot)
		if victim != null:
			var bite := _runtime.damage_monster(victim, monster.effective_attack_power())
			_note("  %s takes %d damage (%d hitpoints left)" % [victim.display_name(), monster.effective_attack_power(), int(bite["hitpoints"])])
			if not await _after_change(null):
				return false
			continue
		if Ally.is_ally(slot):
			var ally := _runtime.ally_at(slot)
			var ally_damage: int = monster.effective_attack_power()
			var successes := Dice.successes(Dice.roll(ally.defense_dice, _rng), 0, false)
			var fell := _runtime.attack_ally(ally, ally_damage, successes)
			_note("  %d damage, %d blocked: %s %s" % [ally_damage, successes, ally.ally_name, "is DEFEATED" if fell else "holds out"])
			if fell:
				await _runtime.run_ally_effects(ally)
				if not await _after_change(await _runtime.fire_event(MissionRuntime.EVENT_ALLY_DEFEATED)):
					return false
			continue
		if use_dice:
			var damage: int = monster.effective_attack_power()
			if damage <= 0:
				continue
			var blocked := _defense_roll(slot)
			var suffered := maxi(damage - blocked, 0)
			_stats["damage_taken"] = int(_stats["damage_taken"]) + suffered
			_health[slot] = int(_health.get(slot, HeroCatalog.HERO_HEALTH[slot])) - suffered
			if not _walking:
				_note("%s attacks %s" % [monster.display_name(), HeroCatalog.slot_name(slot)])
			_note("  %d damage, %d blocked: %s %s" % [damage, blocked, HeroCatalog.slot_name(slot),
				"is wounded" if int(_health[slot]) <= 0 else "has %d health left" % int(_health[slot])])
			if int(_health[slot]) > 0:
				continue
			_health[slot] = HeroCatalog.HERO_HEALTH[slot]
		else:
			if monster.attack_power <= 0 or wound_chance <= 0.0:
				continue
			if _rng.randf() >= wound_chance:
				continue
		if not await _wound(slot, monster.display_name()):
			return false
	_runtime.end_monster_phase_conditions()
	if _overlord != null:
		_overlord.end_round()
	return true


# ---------------------------------------------------------------- record

func _on_dialog(kind: String, text: String, answer: String) -> void:
	if kind == "test":
		_stats["tests"] = int(_stats["tests"]) + 1
	var one_line := text.strip_edges().replace("\n", " / ")
	if one_line.length() > 300:
		one_line = one_line.substr(0, 297) + "..."
	_note(("  [%s] %s" % [kind, one_line]) + (" -> %s" % answer if answer != "" else ""))


func _note(line: String) -> void:
	if _keep_lines:
		_lines.append(line)


func _mark(kind: String, id: String) -> void:
	var key := kind + "|" + id
	_seen[key] = int(_seen.get(key, 0)) + 1


func _action_key(entry: InteractableEntry, action: PropAction) -> String:
	return entry.id + "/" + (action.action_id if action.action_id != "" else str(entry.actions.find(action)))


## The runtime's own flags at the end of a run: objectives reached, triggers fired.
func _collect_coverage() -> void:
	for node in MissionLogicCheck.objective_nodes(_mission):
		if node.already_achieved:
			_mark("objective", node.id)
	for index in _mission.triggers.size():
		if _mission.triggers[index].already_fired:
			_mark("trigger", str(index))


# ---------------------------------------------------------------- report

## The author's rule of thumb for what the heroes have gained by a given party XP (skills, gear, armor), added to the card's own die:
## XP 2-3 = attack +1-3 successes, defense +0-1; XP 4-6 = attack +2-4, defense +0-2; above 6 = a random extra die on both rolls, for an
## attack counting as at least 4 successes.
func _attack_bonus() -> int:
	if experience > 6:
		return maxi(_random_die(), 4)
	if experience >= 4:
		return _rng.randi_range(2, 4)
	if experience >= 2:
		return _rng.randi_range(1, 3)
	return 0


func _defense_bonus() -> int:
	if experience > 6:
		return _random_die()
	if experience >= 4:
		return _rng.randi_range(0, 2)
	if experience >= 2:
		return _rng.randi_range(0, 1)
	return 0


## The successes of one random die (black, blue or orange).
func _random_die() -> int:
	var kind: int = [Dice.Kind.BLACK, Dice.Kind.BLUE, Dice.Kind.ORANGE][_rng.randi() % 3]
	return Dice.successes(Dice.roll([kind], _rng), 0, use_advantage)


func _attack_roll(slot: int) -> int:
	if Ally.is_ally(slot):
		return Dice.successes(Dice.roll(_runtime.ally_at(slot).attack_dice, _rng), 0, false)
	return Dice.successes(Dice.roll([HeroCatalog.HERO_ATTACK_DIE[slot]], _rng), _attack_bonus(), use_advantage)


func _defense_roll(slot: int) -> int:
	return Dice.successes(Dice.roll([HeroCatalog.HERO_DEFENSE_DIE[slot]], _rng), _defense_bonus(), use_advantage)


## Every `heal_every` rounds: the hero missing the most health recovers `heal_amount` (with dice only - without dice health is not tracked).
func _heal() -> void:
	if not use_dice or heal_every <= 0 or heal_amount <= 0 or _round % heal_every != 0:
		return
	var best := -1
	var missing := 0
	for slot in roster:
		var lost := HeroCatalog.HERO_HEALTH[slot] - int(_health.get(slot, HeroCatalog.HERO_HEALTH[slot]))
		if lost > missing:
			best = slot
			missing = lost
	if best < 0:
		return
	var healed := mini(heal_amount, missing)
	_health[best] = int(_health[best]) + healed
	_note("%s recovers %d health (%d now)" % [HeroCatalog.slot_name(best), healed, int(_health[best])])


func is_cancelled() -> bool:
	return cancelled or (cancel_check.is_valid() and bool(cancel_check.call()))


## Gives the editor a frame once the bots have worked SLICE_MSEC since the last one (shared by every bot, so a campaign run breathes too).
static func breathe() -> void:
	if Time.get_ticks_msec() - _slice_start < SLICE_MSEC:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		await tree.process_frame
	_slice_start = Time.get_ticks_msec()


func _status(text: String) -> void:
	if on_status.is_valid():
		on_status.call(text)


func _fight_settings() -> String:
	var cards := ", the overlord plays cards" if use_overlord else ""
	if use_dice:
		return "dice from the hero cards (tests 2 black), party XP %d, heal %s, advantage %s" % [experience,
			"%d every %d rounds" % [heal_amount, heal_every] if heal_every > 0 and heal_amount > 0 else "never",
			"turned into successes" if use_advantage else "not used"] + cards
	return "no dice: attacks %d-%d successes, tests passed %d%%, %s" % [attack_successes.x, attack_successes.y, roundi(pass_chance * 100),
		"the party wins every fight" if wound_chance <= 0.0 else "monsters wound a hero %d%% of the time" % roundi(wound_chance * 100)] + cards


## {runs, wins, losses, stuck, outcomes: {text: times}, rounds_min/avg/max (wins), never: [lines], sample_win, sample_other, settings}
func _report(results: Array[Dictionary], sample_win: Array[String], sample_other: Array[String]) -> Dictionary:
	var counts := {"win": 0, "lose": 0, "stuck": 0}
	var outcomes := {}
	var win_rounds: Array[int] = []
	var open_when_stuck := {}
	var waits := {}  # "objective waits for ..." lines -> stuck games
	var why_first: Array = []  # the full explanation of the first stuck game
	for result in results:
		counts[result["outcome"]] = int(counts[result["outcome"]]) + 1
		var label: String = "%s: %s" % [result["outcome"], result["objective"]] if result["objective"] != "" else str(result["outcome"])
		outcomes[label] = int(outcomes.get(label, 0)) + 1
		if result["outcome"] == "win":
			win_rounds.append(int(result["rounds"]))
		for text in result.get("open", []):
			open_when_stuck[text] = int(open_when_stuck.get(text, 0)) + 1
		for line in result.get("why", []):
			if not str(line).begins_with(" "):
				waits[line] = int(waits.get(line, 0)) + 1
		if why_first.is_empty() and not (result.get("why", []) as Array).is_empty():
			why_first = result["why"]
	var totals := {}  # per-game numbers added up (see "per_game")
	var random_monsters := {}  # effect index -> monsters it spawned in all games
	var random_fired := {}  # effect index -> times it spawned something
	var lost_wounds := 0
	var hero_games := {}  # slot -> games played
	var hero_wounds := {}  # slot -> wounds in those games
	for result in results:
		var stats: Dictionary = result.get("stats", {})
		for key in ["wounds", "damage_taken", "spawned", "random_spawned", "defeated", "alive_at_end", "attacks", "actions", "tests"]:
			totals[key] = int(totals.get(key, 0)) + int(stats.get(key, 0))
		for index in stats.get("random_by", {}):
			random_monsters[index] = int(random_monsters.get(index, 0)) + int(stats["random_by"][index])
		for index in stats.get("random_fired", {}):
			random_fired[index] = int(random_fired.get(index, 0)) + int(stats["random_fired"][index])
		if result["outcome"] == "lose" and bool(stats.get("lost_by_wounds", false)):
			lost_wounds += 1
		for slot in stats.get("roster", []):
			hero_games[slot] = int(hero_games.get(slot, 0)) + 1
		var by: Dictionary = stats.get("wounds_by", {})
		for slot in by:
			hero_wounds[slot] = int(hero_wounds.get(slot, 0)) + int(by[slot])
	var per_game := {}
	for key in totals:
		per_game[key] = float(totals[key]) / maxi(results.size(), 1)
	# Every Spawn Random Monsters effect of the mission, also the ones that never spawned anything.
	var random_spawns := {}
	for info in BalanceFixes.random_spawns(_mission):
		var index: int = info["index"]
		random_spawns[index] = {"label": info["label"], "monsters": float(random_monsters.get(index, 0)) / maxi(results.size(), 1),
			"fired": float(random_fired.get(index, 0)) / maxi(results.size(), 1)}
	var hero_wound_rate := {}
	for slot in hero_games:
		hero_wound_rate[slot] = float(hero_wounds.get(slot, 0)) / int(hero_games[slot])
	var report := {"cancelled": is_cancelled(), "runs": results.size(), "per_game": per_game, "random_spawns": random_spawns, "lost_by_wounds": lost_wounds,
		"hero_wound_rate": hero_wound_rate, "party_size": roster.size(), "wins": counts["win"], "losses": counts["lose"], "stuck": counts["stuck"], "outcomes": outcomes,
		"open_when_stuck": open_when_stuck, "waits": waits, "why_first": why_first, "never": _never(), "board_notes": _board_notes(), "sample_win": sample_win, "sample_other": sample_other,
		"settings": "%d heroes, difficulty %d, %d runs, at most %d rounds, %s, %s" % [roster.size(), difficulty, results.size(), max_rounds,
			"walking the map (the cards' movement, 1 move + 2 actions per hero)" if walk_map else "no positions",
			_fight_settings()]}
	if not win_rounds.is_empty():
		win_rounds.sort()
		var total := 0
		for value in win_rounds:
			total += value
		report["rounds_min"] = win_rounds[0]
		report["rounds_max"] = win_rounds[-1]
		report["rounds_avg"] = float(total) / win_rounds.size()
	return report


## The report as text for the editor's window.
static func format_report(report: Dictionary) -> String:
	var lines: Array[String] = []
	lines.append("MISSION STORY BOT - %s" % report["settings"])
	lines.append("")
	if bool(report.get("cancelled", false)):
		lines.append("CANCELLED - only the %d games that were finished are counted." % report["runs"])
	lines.append("Won %d, lost %d, stuck %d of %d games." % [report["wins"], report["losses"], report["stuck"], report["runs"]])
	if report.has("rounds_min"):
		lines.append("A win took %d to %d rounds (%.1f on average)." % [report["rounds_min"], report["rounds_max"], report["rounds_avg"]])
	lines.append_array(StoryBotBalance.game_summary(report))
	var random: Dictionary = report.get("random_spawns", {})
	if not random.is_empty():
		lines.append("Random spawns, per game on average:")
		for index in random:
			lines.append("  %.1f monsters (spawned %.1f times) - %s" % [float(random[index]["monsters"]), float(random[index]["fired"]), random[index]["label"]])
	var advice := StoryBotBalance.single_advice(report)
	if not advice.is_empty():
		lines.append("")
		lines.append("BALANCE (%d heroes):" % int(report.get("party_size", 0)))
		for text in advice:
			lines.append("  - " + text)
	if not (report.get("board_notes", []) as Array).is_empty():
		lines.append("")
		lines.append("PROBLEMS WITH THE BOARD:")
		for text in report["board_notes"]:
			lines.append("  - " + str(text))
		lines.append("")
	lines.append("How the games ended:")
	for outcome in report["outcomes"]:
		lines.append("  %d x %s" % [report["outcomes"][outcome], outcome])
	if not (report["open_when_stuck"] as Dictionary).is_empty():
		lines.append("")
		lines.append("When it got stuck (no end after the last round), the open objectives were:")
		for text in report["open_when_stuck"]:
			lines.append("  %d x %s" % [report["open_when_stuck"][text], text])
	if not (report.get("waits", {}) as Dictionary).is_empty():
		lines.append("")
		lines.append("WHY IT GOT STUCK - what the open objectives were still waiting for:")
		for text in report["waits"]:
			lines.append("  %d x %s" % [report["waits"][text], text])
		lines.append("In the first stuck game, what could have changed it:")
		for text in report["why_first"]:
			lines.append("  " + str(text))
	lines.append("")
	if (report["never"] as Array).is_empty():
		lines.append("Everything happened in at least one game.")
	else:
		lines.append("Never happened in any game:")
		for line in report["never"]:
			lines.append("  - " + str(line))
	for pair in [["A GAME THAT WAS WON, STEP BY STEP:", report["sample_win"]], ["A GAME THAT WAS LOST OR GOT STUCK, STEP BY STEP:", report["sample_other"]]]:
		if (pair[1] as Array).is_empty():
			continue
		lines.append("")
		lines.append(pair[0])
		for line in pair[1]:
			lines.append("  " + str(line))
	return "\n".join(lines)


## What the author made that never happened in any run (each line once: three barricades with the same action are one line).
## Problems the bot ran into with the board itself (a Table switch without start squares).
func _board_notes() -> Array[String]:
	var lines: Array[String] = []
	for key in _seen:
		var text := str(key)
		var table_id := text.get_slice("|", 1)
		var table := _source.find_table(table_id)
		var name := "the main table" if table_id == "" else ("Table \"%s\"" % MissionLogicCheck._node_name(table) if table != null else table_id)
		if text.begins_with("start_borrowed|"):
			lines.append("%s has no player start of its own; a start that lies on its floor belongs to another Table in the outline (move it into %s). In the Player the heroes would get no start squares there." % [name, name])
		elif text.begins_with("start_missing|"):
			lines.append("%s has no player start squares at all - the bot put the heroes anywhere on its floor; in the Player they get none." % name)
	return lines


func _never() -> Array[String]:
	var found := _never_all()
	var lines: Array[String] = []
	for line in found:
		if not lines.has(line):
			lines.append(line)
	return lines


func _never_all() -> Array[String]:
	var lines: Array[String] = []
	var source_nodes := MissionLogicCheck.objective_nodes(_source)
	for node in source_nodes:
		if node.description.strip_edges() == "" and node.conditions.is_empty():
			continue
		if not _seen.has("objective|" + node.id) and not _seen.has("optional|" + node.id):
			lines.append("Objective never reached: %s" % MissionLogicCheck._objective_label(node))
	for index in _source.triggers.size():
		if not _seen.has("trigger|%d" % index):
			lines.append("%s never fired" % MissionLogicCheck.trigger_label(index + 1, _source.triggers[index]))
	for entry in _source.interactables:
		for action in entry.actions:
			var key := _action_key(entry, action)
			var where := "\"%s\" of \"%s\"" % [MissionLogicCheck._action_name(action), MissionLogicCheck._node_name(entry)]
			if not _seen.has("offered|" + key):
				lines.append("Action never on offer: %s" % where)
			elif not _seen.has("action|" + key):
				if _seen.has("unreachable|a:" + key):
					lines.append("Action on offer but the heroes could never walk to it: %s" % where)
				else:
					lines.append("Action never used (on offer, but the bot never got to it): %s" % where)
	var starting := {}
	for group_id in _source.find_starting_group_ids():
		starting[group_id] = true
	for group in _source.groups:
		if group is MissionTable or group.visible or starting.has(group.id):
			continue
		if not _seen.has("stage|" + group.id):
			lines.append("Stage never revealed: %s" % MissionLogicCheck._node_name(group))
	for key in _seen:
		if str(key).begins_with("spawn_failed|"):
			lines.append("A monster could not be spawned (no base template, unknown figure or no chip left): %s" % str(key).substr(13))
	return lines


# ---------------------------------------------------------------- walking the map

## Each hero's weapons (the first card of each of its two weapon types) and its range: 1 = melee, 2 = reach, else the weapon's range.
func _setup_heroes() -> void:
	_hero_weapons.clear()
	_hero_range.clear()
	for slot in roster:
		var weapons: Array = []
		var reach := 1
		for index in 2:
			var choices := WeaponCatalog.weapons_of_type(WeaponCatalog.type_of(slot, index))
			if choices.is_empty():
				continue
			var weapon: Weapon = choices[0]
			weapons.append(weapon)
			reach = maxi(reach, weapon.weapon_range if weapon.weapon_range > 0 else (2 if weapon.reach else 1))
		_hero_weapons[slot] = weapons
		_hero_range[slot] = reach


func _get_board() -> Dictionary:
	if _board_dirty:
		_board = MonsterMovement.build_board(_mission)
		_board_dirty = false
		_paths_cache.clear()
	return _board


## Puts every hero on a free start square of the Table being played; false when there are none (then the bot plays without positions).
func _place_heroes() -> bool:
	var cells := _mission.player_start_cells_of(_mission.active_table_id)
	if cells.is_empty():
		cells = _start_cells_on_floor_of(_mission.active_table_id)
		if not cells.is_empty():
			_note("NOTE: this Table has no player start of its own; the bot uses start squares that lie on its floor but belong to another Table in the outline (in the Player the table would see no start squares here)")
			_mark("start_borrowed", _mission.active_table_id)
	var board := _get_board()
	if cells.is_empty():
		if board["squares"].is_empty():
			return false
		_note("NOTE: this Table has no player start squares; the bot puts the heroes on its floor")
		_mark("start_missing", _mission.active_table_id)
		for square: Vector3i in board["squares"]:
			cells.append(Vector3i(square.x + 1, square.y, square.z + 1))
			break
	var starts: Array[Vector3i] = []
	for cell in cells:
		starts.append(Vector3i(cell.x - 1, cell.y, cell.z - 1))
	for slot in roster + _runtime.ally_slots():
		var taken := _runtime.occupied_squares()
		for square in starts:
			if not taken.has(square) and MonsterMovement.can_place(board, square, 1, taken):
				_runtime.set_hero_position(slot, square)
				break
		if not _runtime.hero_positions.has(slot):
			# More heroes than free start squares (or a monster on them): the nearest free floor square to the start area.
			var best: Variant = null
			var best_distance := 1 << 30
			for square: Vector3i in board["squares"]:
				if taken.has(square) or not MonsterMovement.can_place(board, square, 1, taken):
					continue
				for start in starts:
					var distance: int = absi(square.x - start.x) + absi(square.z - start.z) + absi(square.y - start.y) * 3
					if distance < best_distance:
						best_distance = distance
						best = square
			if best != null:
				_runtime.set_hero_position(slot, best)
	return not _runtime.hero_positions.is_empty()


## Start squares of any player start that lie on the floor of `table_id` (a start put in the wrong Table in the outline).
func _start_cells_on_floor_of(table_id: String) -> Array[Vector3i]:
	var cells: Array[Vector3i] = []
	for start in _mission.player_starts:
		if not start.visible:
			continue
		for cell in start.cells:
			if _mission.table_of_cell(cell) == table_id and not cells.has(cell):
				cells.append(cell)
	return cells


## Every hero in turn: one free move and two actions (interact, attack or move again). A hero picks something to do (what it has not done
## yet first, the nearest of those most of the time), walks there and does it.
func _walk_phase() -> bool:
	for slot in roster:
		if not await _walk_turn(slot, 2):
			return false
	for slot in _runtime.ally_slots():  # an ally: one move and one action
		if not await _walk_turn(slot, 1):
			return false
	return true


func _walk_turn(slot: int, action_count: int) -> bool:
	await breathe()
	if is_cancelled():
		return false
	if not _runtime.hero_positions.has(slot):
		return true
	var free_move := true
	var actions := action_count
	var goal: Dictionary = {}
	var guard := 0
	while guard < 12:
		guard += 1
		if not _runtime.hero_positions.has(slot):  # e.g. the table switched and there was no square left for this hero
			break
		if goal.is_empty() or not _goal_valid(goal):
			goal = _choose_goal(slot)
			if goal.is_empty():
				break
		var spots := _goal_squares(slot, goal)
		if spots.has(_runtime.hero_positions[slot]):
			if actions == 0:
				break
			actions -= 1
			if not await _perform(goal):
				return false
			goal = {}
			continue
		if not free_move and actions == 0:
			break
		if not _walk_towards(slot, spots):
			if Ally.is_ally(slot):
				break  # it cannot move, or not that far
			_unreachable(goal["key"])
			goal = {}
			continue
		if free_move:
			free_move = false
		else:
			actions -= 1
	return true


func _goal_valid(goal: Dictionary) -> bool:
	if goal.has("monster"):
		return _runtime.monsters.has(goal["monster"])
	var action: PropAction = goal["action"]
	return _mission.interactables.has(goal["entry"]) and _runtime.available_actions(goal["entry"]).has(action) \
		and not (action.single_shot and action.already_used)


## Something for this hero to do: a monster within reach first (90%), else of the moves on offer that the hero may do and can reach,
## mostly the nearest one not done yet.
func _choose_goal(slot: int) -> Dictionary:
	var paths := _paths(slot)
	var options: Array[Dictionary] = []
	var ally := _runtime.ally_at(slot)
	for move in _moves(slot):
		if move.has("action") and not (move["action"] as PropAction).allows_hero(slot):
			continue
		if ally != null and not (ally.may_attack() if move.has("monster") else ally.may_interact()):
			continue
		var cost := FAR_COST
		for square in _goal_squares(slot, move):
			if paths.has(square):
				cost = mini(cost, int(paths[square]["cost"]))
		if cost == FAR_COST:
			if ally == null:
				_unreachable(move["key"])
			continue
		move["hero"] = slot
		move["cost"] = cost
		options.append(move)
	if options.is_empty():
		return {}
	# A monster the hero can hit from where it stands: fight it most of the time (the weakest first), as players do - always when the
	# author marked one "kill first" (MonsterTemplate.bot_focus), and that one before any other.
	var in_reach: Array[Dictionary] = []
	var focus_in_reach: Array[Dictionary] = []
	for option in options:
		if option.has("monster") and int(option["cost"]) == 0:
			in_reach.append(option)
			if (option["monster"] as RuntimeMonster).bot_focus:
				focus_in_reach.append(option)
	if not focus_in_reach.is_empty():
		in_reach = focus_in_reach
	if not in_reach.is_empty() and (not focus_in_reach.is_empty() or _rng.randf() < 0.9):
		in_reach.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return (a["monster"] as RuntimeMonster).hitpoints < (b["monster"] as RuntimeMonster).hitpoints)
		return in_reach[0]
	var steered := _steer(options)
	options = steered["moves"]
	if bool(steered["focused"]):
		options.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["cost"]) < int(b["cost"]))
		return options[0]
	var fresh: Array[Dictionary] = []
	for option in options:
		if option.has("monster") or not _done_moves.has(option["key"]):  # attacking again is never "already done"
			fresh.append(option)
	var pool := fresh if not fresh.is_empty() and _rng.randf() < 0.85 else options
	if _rng.randf() < 0.7:
		pool.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["cost"]) < int(b["cost"]))
		return pool[0]
	return pool[_rng.randi() % pool.size()]


const FAR_COST := 1 << 20


## The author's hints and the current objective narrow the choice: preferred actions not done yet in this game first, avoided actions
## only when nothing else is left, and `focus` of the time the moves that help the objective the story is at now (StoryBotFocus).
## Monsters marked "kill first" (MonsterTemplate.bot_focus) come before everything else.
## {moves, focused}: focused = the bot knows what it wants (kill first / preferred / helping) and goes for the nearest.
func _steer(options: Array[Dictionary]) -> Dictionary:
	var preferred: Array[Dictionary] = []
	var normal: Array[Dictionary] = []
	var kill_first: Array[Dictionary] = []
	for option in options:
		if option.has("monster") and (option["monster"] as RuntimeMonster).bot_focus:
			kill_first.append(option)
		var hint: int = (option["action"] as PropAction).bot_hint if option.has("action") else PropAction.BotHint.NORMAL
		if hint == PropAction.BotHint.PREFER and not _done_moves.has(option["key"]):
			preferred.append(option)
		elif hint != PropAction.BotHint.AVOID:
			normal.append(option)
	if not kill_first.is_empty():  # monsters the author marked "kill first" before anything else
		return {"moves": kill_first, "focused": true}
	if not preferred.is_empty():
		return {"moves": preferred, "focused": true}
	var pool: Array[Dictionary] = normal if not normal.is_empty() else options
	if focus > 0.0 and _rng.randf() < focus:
		var useful := StoryBotFocus.useful(_mission, _runtime)
		var helping: Array[Dictionary] = []
		for option in pool:
			if option.has("action") and (useful["actions"] as Dictionary).has(StoryBotFocus.action_key(option["entry"], option["action"])):
				helping.append(option)
			elif option.has("monster") and (useful["monsters"] as Dictionary).has((option["monster"] as RuntimeMonster).id):
				helping.append(option)
		if not helping.is_empty():
			return {"moves": helping, "focused": true}
	return {"moves": pool, "focused": false}


func _unreachable(key: String) -> void:
	_mark("unreachable", key)
	if key.begins_with("a:"):
		_unreachable_run[key.substr(2)] = true


## Where the hero can stand to do `move`: on or next to the prop (one level up or down at most), or within its weapon range of the monster.
func _goal_squares(slot: int, move: Dictionary) -> Dictionary:
	var board := _get_board()
	var targets: Array[Vector3i] = []
	var reach := 1
	if move.has("monster"):
		var monster: RuntimeMonster = move["monster"]
		if not monster.placed:
			return {_runtime.hero_positions.get(slot, Vector3i.ZERO): true}  # not on the board: attackable from anywhere
		targets = MonsterMovement.block(monster.position, monster.size)
		reach = _runtime.ally_at(slot).attack_squares() if Ally.is_ally(slot) else int(_hero_range.get(slot, 1))
	else:
		var entry: InteractableEntry = move["entry"]
		for cell in MissionSight.cells_of(entry):
			var square := MonsterMovement._square_of(cell, entry.origin_cell.y)
			if not targets.has(square):
				targets.append(square)
	var spots: Dictionary = {}
	var heights := 1 if reach <= 1 else 3
	for target in targets:
		for dx in range(-reach, reach + 1):
			for dz in range(-reach, reach + 1):
				for dy in range(-heights, heights + 1):
					var square := target + Vector3i(dx, dy, dz)
					if board["squares"].has(square) and not board["blocked"].has(square):
						spots[square] = true
	return spots


## The cheapest way from the hero to every square it can walk to: {square: {"cost", "from"}}. Monsters and the other heroes block; spikes,
## poison and ember are walked around when possible (they cost 5 extra).
func _paths(slot: int) -> Dictionary:
	if _board_dirty:
		_get_board()
	if not _paths_cache.has(slot):
		_paths_cache[slot] = _find_paths(slot)
	return _paths_cache[slot]


func _find_paths(slot: int) -> Dictionary:
	if not _runtime.hero_positions.has(slot):
		return {}
	var start: Vector3i = _runtime.hero_positions[slot]
	var blockers: Dictionary = {}
	for monster in _runtime.monsters:
		if monster.placed:
			for square in MonsterMovement.block(monster.position, monster.size):
				blockers[square] = true
	for other: int in _runtime.hero_positions:
		if other != slot:
			blockers[_runtime.hero_positions[other]] = true
	var board := _get_board()
	var hazards: Dictionary = board["hazard"]
	var ctx := {"board": board, "size": 1, "hero_squares": blockers, "monster_squares": {}, "flying": false, "impede": false}
	var best: Dictionary = {start: {"cost": 0, "from": start}}
	var buckets: Dictionary = {0: [start]}
	var cost := 0
	var highest := 0
	while cost <= highest:
		for current: Vector3i in buckets.get(cost, []):
			if int(best[current]["cost"]) != cost:
				continue
			for step: Dictionary in MonsterMovement._square_steps(ctx, current):
				var to: Vector3i = step["to"]
				var total := cost + int(step["cost"]) + (5 if MonsterMovement._is_bad(int(hazards.get(to, 0))) else 0)
				if not best.has(to) or total < int(best[to]["cost"]):
					best[to] = {"cost": total, "from": current}
					if not buckets.has(total):
						buckets[total] = []
					buckets[total].append(to)
					highest = maxi(highest, total)
		buckets.erase(cost)
		cost += 1
	return best


## One move towards the nearest of `spots`: along the cheapest route, as far as the hero's speed goes. False = it cannot get there.
func _walk_towards(slot: int, spots: Dictionary) -> bool:
	var paths := _paths(slot)
	var goal := Vector3i.ZERO
	var goal_cost := FAR_COST
	for square: Vector3i in spots:
		if paths.has(square) and int(paths[square]["cost"]) < goal_cost:
			goal = square
			goal_cost = int(paths[square]["cost"])
	if goal_cost == FAR_COST:
		return false
	var route: Array[Vector3i] = [goal]
	while paths[route[0]]["from"] != route[0]:
		route.push_front(paths[route[0]]["from"])
	var end := route[0]
	for square in route:
		if int(paths[square]["cost"]) > (_runtime.ally_at(slot).speed() if Ally.is_ally(slot) else HeroCatalog.HERO_MOVEMENT[slot]):
			break
		end = square
	if end == route[0]:
		return false
	_runtime.set_hero_position(slot, end)
	_note("%s moves %d squares" % [HeroCatalog.slot_name(slot), route.find(end)])
	return true
