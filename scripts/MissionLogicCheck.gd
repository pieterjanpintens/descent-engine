class_name MissionLogicCheck
extends RefCounted

## The mission's LOGIC, checked without playing it (MapPlanValidator.validate_mission() calls `run()`, so the findings show in the editor's
## Problems list): things that can never happen because of how the variables, conditions and effects are wired.
## - a condition that can never be true: its variable is only ever set to values that do not satisfy it (a flag nothing sets to yes);
## - a condition, effect or text on a variable that is not declared, an effect that writes a read-only built-in;
## - a $N in a message / objective text with no Nth variable listed;
## - a stage, prop or tile that starts hidden and that nothing reveals; an extra Table nothing switches to;
## - an event trigger that listens to an event nothing fires;
## - a spawn that needs more figures of one monster than the box has, or more monsters than its area has tiles.
## Most are warnings: a mission played in a campaign can get a variable's value from the campaign (the chapter's "give to the mission"),
## which the mission on its own cannot know.

## Built-ins whose values are known in advance (the rest change while playing: any value).
const KNOWN_BUILTIN_VALUES := {"player_count": [1, 2, 3, 4, 5, 6], "difficulty": [1, 2, 3, 4], "ai_bot": [false, true], "overlord_available": [false, true]}


static func run(mission: MissionData, result: Dictionary, mission_path: String = "") -> void:
	var piece_of := _piece_index(result)
	var types := _declared_types(mission)
	var possible := _possible_values(mission, types)
	_check_conditions(mission, result, types, possible, piece_of)
	_check_writes(mission, result, types)
	_check_texts(mission, result, types)
	_check_hidden(mission, result, piece_of)
	_check_tables(mission, result)
	_check_events(mission, result)
	_check_spawn_sizes(mission, result)
	_check_effect_names(mission, result)
	_check_overlord(mission, result)
	_check_blocked_sleepers(mission, result)
	_check_unused(mission, result, mission_path)


## The overlord's cards: ones that do nothing, that wait for a leader who does not exist, or that never get into the deck.
static func _check_overlord(mission: MissionData, result: Dictionary) -> void:
	var said := {}
	var known: Array = Overlord.CARDS.keys()
	var added := {}
	for card in mission.overlord_cards:
		known.append(card.id)
	for effect in mission.all_effects():
		if effect.type == Effect.Type.OVERLORD_PLAY and effect.overlord_card_type >= 0 \
				and not Overlord.CARDS.values().any(func(info: Dictionary) -> bool: return (info["types"] as Array).has(effect.overlord_card_type)) \
				and not mission.overlord_cards.any(func(card: OverlordCard) -> bool: return card.types.has(effect.overlord_card_type)):
			_say(result, said, "warning", "no_card_of_type", -1,
				"An Overlord Plays a Card effect asks for the type \"%s\", but no card has it." % Overlord.type_name(effect.overlord_card_type))
		if effect.type != Effect.Type.OVERLORD_CARDS:
			continue
		for id in effect.overlord_add:
			added[id] = true
		if effect.overlord_add.is_empty() and effect.overlord_remove.is_empty():
			_say(result, said, "warning", "empty_overlord_effect", -1, "An Overlord Cards effect adds and removes nothing.")
		for id in effect.overlord_add + effect.overlord_remove:
			if not known.has(id):
				_say(result, said, "error", "missing_overlord_card", -1, "An Overlord Cards effect uses a card that no longer exists.")
	var names := mission.monster_names()
	for card in mission.overlord_cards:
		if card.types.is_empty():
			_say(result, said, "warning", "no_card_type", -1, "The overlord card \"%s\" has no type, so an effect that asks for a type never offers it." % card.label())
		if card.effects.is_empty():
			_say(result, said, "warning", "empty_overlord_card", -1, "The overlord card \"%s\" has no effects, so it does nothing." % card.label())
		if card.leader != "":
			if not names.any(func(known_name: String) -> bool: return known_name.to_lower() == card.leader.to_lower()):
				_say(result, said, "warning", "unknown_leader", -1,
					"The overlord card \"%s\" belongs to the leader \"%s\", but this mission has no monster with that name." % [card.label(), card.leader])
		elif not card.in_deck and not added.has(card.id):
			_say(result, said, "warning", "unused_overlord_card", -1,
				"The overlord card \"%s\" never gets into the deck: let it be chosen at the start, give it a leader, or add it with an Overlord Cards effect." % card.label())


## Declared variables nobody uses (the Variables dialog's "Remove unused" removes them) and ones that are set but never read.
static func _check_unused(mission: MissionData, result: Dictionary, mission_path: String) -> void:
	var usage := VariableUsage.for_mission(mission, mission_path)
	for name in usage:
		var used: Dictionary = usage[name]
		if int(used["read"]) == 0 and int(used["written"]) == 0:
			_add(result, "warning", "unused_variable", -1,
				"The variable \"%s\" is not used anywhere. Remove it in Mission > Variables... (\"Remove unused\" removes all of them)." % name)
		elif int(used["read"]) == 0:
			_add(result, "warning", "unread_variable", -1,
				"The variable \"%s\" is set but never read (no condition, text or formula uses it) - fine if a campaign takes it over, otherwise it can go." % name)


static func _piece_index(result: Dictionary) -> Dictionary:
	var found := {}
	var pieces: Array = result.get("pieces", [])
	for index in pieces.size():
		found[str(pieces[index].get("node_id", ""))] = index
	return found


static func _declared_types(mission: MissionData) -> Dictionary:
	var types := {}
	for key in MissionRuntime.BUILTIN_TYPES:
		types[key] = MissionRuntime.BUILTIN_TYPES[key]
	for key in MonsterLabels.count_variables(mission):
		types[key] = MissionVariable.Type.INT
	for variable in mission.custom_variables:
		types[variable.name] = variable.type
	return types


## What each variable can ever hold: {name: {"any": bool, "values": Array}}. A custom variable starts at its default and can become any
## value a Set Variable effect writes; Math, a Test's running total or a Repeat counter make it "any" (not worked out).
static func _possible_values(mission: MissionData, types: Dictionary) -> Dictionary:
	var possible := {}
	for key in MissionRuntime.BUILTIN_TYPES:
		possible[key] = {"any": not KNOWN_BUILTIN_VALUES.has(key), "values": KNOWN_BUILTIN_VALUES.get(key, []).duplicate()}
	var counts := MonsterLabels.count_variables(mission)
	var templates := mission.collect_monster_templates()
	for key in counts:
		var label: String = counts[key]
		possible[key] = {"any": templates.any(func(template: MonsterTemplate) -> bool: return MonsterLabels.has(template.labels(), label)), "values": [0],
			"why": "No monster of this mission has the label \"%s\"" % label}
	for variable in mission.custom_variables:
		var start: Variant = coerce(variable.default_value, variable.type)
		possible[variable.name] = {"any": false, "values": [start if typeof(start) != TYPE_NIL else zero(variable.type)], "written": false}
	for effect in mission.all_effects():
		match effect.type:
			Effect.Type.SET_VARIABLE:
				_add_value(possible, types, effect.variable_name, effect.value)
			Effect.Type.MATH:
				_make_any(possible, effect.variable_name)
			Effect.Type.RUN_TEST:
				_make_any(possible, effect.accumulate_variable_name)
			Effect.Type.REPEAT:
				_make_any(possible, effect.loop_variable_name)
	return possible


static func _add_value(possible: Dictionary, types: Dictionary, name: String, value: Variant) -> void:
	if not possible.has(name):
		return
	possible[name]["written"] = true
	var coerced: Variant = coerce(value, types[name])
	if typeof(coerced) == TYPE_NIL:
		return
	if not (possible[name]["values"] as Array).has(coerced):
		(possible[name]["values"] as Array).append(coerced)


static func _make_any(possible: Dictionary, name: String) -> void:
	if name != "" and possible.has(name):
		possible[name]["any"] = true
		possible[name]["written"] = true


## The same rule as MissionRuntime._coerce(): a value of the wrong type is null (and the runtime treats the condition as false).
static func coerce(value: Variant, type: int) -> Variant:
	match type:
		MissionVariable.Type.BOOL:
			return value if typeof(value) == TYPE_BOOL else null
		MissionVariable.Type.INT:
			return value if typeof(value) == TYPE_INT else null
		MissionVariable.Type.FLOAT:
			if typeof(value) == TYPE_FLOAT:
				return value
			return float(value) if typeof(value) == TYPE_INT else null
		MissionVariable.Type.STRING:
			return value if typeof(value) == TYPE_STRING else null
	return null


static func zero(type: int) -> Variant:
	match type:
		MissionVariable.Type.BOOL:
			return false
		MissionVariable.Type.INT:
			return 0
		MissionVariable.Type.FLOAT:
			return 0.0
	return ""


# ---------------------------------------------------------------- conditions

## Every list of conditions in the mission with a label saying where it is: [{label, conditions, piece}].
static func condition_places(mission: MissionData, piece_of: Dictionary = {}) -> Array[Dictionary]:
	var places: Array[Dictionary] = []
	var number := 1
	for trigger in mission.triggers:
		places.append({"label": trigger_label(number, trigger), "conditions": trigger.conditions, "piece": -1, "what": "it never fires"})
		number += 1
	for entry in mission.interactables:
		for action in entry.actions:
			places.append({"label": "The action \"%s\" of \"%s\"" % [_action_name(action), _node_name(entry)], "conditions": action.conditions,
				"piece": int(piece_of.get(entry.id, -1)), "what": "it is never offered"})
	for node in objective_nodes(mission):
		places.append({"label": "The objective %s" % _objective_label(node), "conditions": node.conditions, "piece": -1, "what": "it is never reached"})
		places.append({"label": "The optional objective %s (appears only when)" % _objective_label(node), "conditions": node.appear_conditions,
			"piece": -1, "what": "it never appears"})
	for card in mission.overlord_cards:
		places.append({"label": "The overlord card \"%s\"" % card.label(), "conditions": card.conditions, "piece": -1, "what": "it can never be played"})
	for effect in mission.all_effects():
		var what := _effect_label(effect)
		places.append({"label": what, "conditions": effect.conditions, "piece": -1, "what": "it never happens"})
		var branch_what := "its Then part never runs" if effect.type == Effect.Type.IF_ELSE else "it never runs"
		places.append({"label": what, "conditions": effect.branch_conditions, "piece": -1, "what": branch_what})
		places.append({"label": what + " (wake-up)", "conditions": effect.spawn_wake_conditions, "piece": -1, "what": "the monsters never wake that way"})
		for step_number in effect.encounter_steps.size():
			var step: NarrativeStep = effect.encounter_steps[step_number]
			places.append({"label": "%s (step %d)" % [what, step_number + 1], "conditions": step.conditions, "piece": -1, "what": "it is never shown"})
			for answer in step.answers:
				places.append({"label": "%s (an answer of step %d)" % [what, step_number + 1], "conditions": answer.conditions, "piece": -1, "what": "it is never offered"})
	for template in mission.collect_monster_templates():
		places.append({"label": "The spawn conditions of monster \"%s\"" % template.full_name(), "conditions": template.conditions, "piece": -1,
			"what": "it never spawns"})
		for trigger in template.health_triggers:
			places.append({"label": "\"When its health drops\" (%s) of monster \"%s\"" % [trigger.label(), template.full_name()], "conditions": trigger.conditions,
				"piece": -1, "what": "its effects never run"})
	return places


static func _check_conditions(mission: MissionData, result: Dictionary, types: Dictionary, possible: Dictionary, piece_of: Dictionary) -> void:
	var said := {}
	for place in condition_places(mission, piece_of):
		for condition: Condition in place["conditions"]:
			var name := condition.variable_name
			if name == "":
				continue  # blank conditions have their own message (MapPlanValidator._check_blank_conditions)
			if not types.has(name):
				if not str(place["label"]).begins_with("The objective "):  # objectives: MapPlanValidator._check_objectives() says it already
					_say(result, said, "error", "undeclared_variable", int(place["piece"]),
						"%s checks the variable \"%s\", which is not declared (Mission > Variables...), so %s." % [place["label"], name, place["what"]])
				continue
			var target: Variant = coerce(condition.value, types[name])
			if typeof(target) == TYPE_NIL:
				_say(result, said, "error", "condition_type", int(place["piece"]),
					"%s compares \"%s\" with a value of the wrong type, so it is never true and %s. Open it and pick the value again." % [place["label"], name, place["what"]])
				continue
			var can: Dictionary = possible[name]
			if bool(can["any"]):
				continue
			var ever := false
			for value: Variant in can["values"]:
				if condition.holds_for(value, target):
					ever = true
					break
			if ever:
				continue
			var shown: Array[String] = []
			for value: Variant in can["values"]:
				shown.append(str(value))
			var source := "Nothing in the mission changes it" if not bool(can.get("written", true)) else "The mission only ever sets it to %s" % " or ".join(shown)
			source = can.get("why", source)
			_say(result, said, "warning", "never_true", int(place["piece"]),
				"%s needs %s %s %s, which never happens: %s (it starts at %s). So %s - unless a campaign gives the mission another value." % [
					place["label"], name, _operator_text(condition.operator), str(target), source, shown[0], place["what"]])


static func _operator_text(operator: int) -> String:
	return ["=", "!=", ">", ">=", "<", "<=", "a multiple of", "not a multiple of"][clampi(operator, 0, 7)]


## Effects that write a variable that is not declared (or a built-in nobody may write) do nothing.
static func _check_writes(mission: MissionData, result: Dictionary, types: Dictionary) -> void:
	var said := {}
	var counts := MonsterLabels.count_variables(mission)
	for effect in mission.all_effects():
		var names: Array[String] = []
		match effect.type:
			Effect.Type.SET_VARIABLE, Effect.Type.MATH:
				names.append(effect.variable_name)
			Effect.Type.RUN_TEST:
				if effect.accumulate_variable_name != "":
					names.append(effect.accumulate_variable_name)
			Effect.Type.REPEAT:
				if effect.loop_variable_name != "":
					names.append(effect.loop_variable_name)
		for name in names:
			if name == "":
				_say(result, said, "warning", "no_variable", -1, "%s has no variable chosen, so it changes nothing." % _effect_label(effect))
			elif not types.has(name):
				_say(result, said, "error", "undeclared_variable", -1,
					"%s writes the variable \"%s\", which is not declared (Mission > Variables...), so it changes nothing." % [_effect_label(effect), name])
			elif counts.has(name) or (MissionRuntime.BUILTIN_TYPES.has(name) and not MissionRuntime.WRITABLE_BUILTINS.has(name)):
				_say(result, said, "error", "read_only_variable", -1,
					"%s writes \"%s\", which the game keeps itself (read-only), so it changes nothing." % [_effect_label(effect), name])


# ---------------------------------------------------------------- texts with $1, $2...

static func _check_texts(mission: MissionData, result: Dictionary, types: Dictionary) -> void:
	var said := {}
	for effect in mission.all_effects():
		if effect.type in [Effect.Type.SHOW_MESSAGE, Effect.Type.ASK_QUESTION, Effect.Type.HIGHLIGHT_AREA, Effect.Type.MOVE_MONSTERS]:
			_check_placeholders(result, said, types, effect.message, effect.message_variables, _effect_label(effect))
		if effect.type == Effect.Type.ASK_QUESTION:
			for answer in effect.answers:
				_check_placeholders(result, said, types, answer.text, effect.message_variables, _effect_label(effect))
				if answer.text.strip_edges() == "":
					_say(result, said, "warning", "blank_answer", -1, "%s has an option with no text, so its button only shows a number." % _effect_label(effect))
	for node in objective_nodes(mission):
		_check_placeholders(result, said, types, node.description, node.description_variables, "The objective %s" % _objective_label(node))
	for entry in mission.interactables:
		for part in HeroTags.unknown_names(entry.description):
			_say(result, said, "warning", "unknown_hero", -1, "The description of \"%s\" names \"%s\" in a hero list ([Name/Name]), which is no hero, so it is skipped." % [entry.reference_name if entry.reference_name != "" else entry.mesh_item_name, part])


static func _check_placeholders(result: Dictionary, said: Dictionary, types: Dictionary, text: String, names: Array[String], label: String) -> void:
	var regex := RegEx.create_from_string("\\$(\\d+)")
	for found in regex.search_all(text):
		var index := int(found.get_string(1))
		if index < 1 or index > names.size():
			_say(result, said, "warning", "unknown_placeholder", -1,
				"%s uses $%d in its text, but only %d variable(s) are listed for it (Variables...), so nothing is shown there." % [label, index, names.size()])
	for name in names:
		if name != "" and not types.has(name):
			_say(result, said, "warning", "undeclared_variable", -1, "%s shows the variable \"%s\" in its text, which is not declared, so nothing is shown there." % [label, name])
	for part in HeroTags.unknown_names(text):
		_say(result, said, "warning", "unknown_hero", -1, "%s names \"%s\" in a hero list ([Name/Name]), which is no hero, so it is skipped." % [label, part])


# ---------------------------------------------------------------- hidden things nothing reveals

static func _check_hidden(mission: MissionData, result: Dictionary, piece_of: Dictionary) -> void:
	var revealed := {}
	var shown := {}
	for effect in mission.all_effects():
		if effect.type == Effect.Type.SHOW_STAGE:
			revealed[effect.target_group_id] = true
		elif effect.type == Effect.Type.SHOW_OBJECT:
			shown[effect.target_object_id] = true
	var starting := {}
	for group_id in mission.find_starting_group_ids():
		starting[group_id] = true
	for group in mission.groups:
		if group is MissionTable or group.visible or revealed.has(group.id) or starting.has(group.id):
			continue
		_add(result, "warning", "never_revealed", -1, "The stage \"%s\" starts hidden and no Show Stage effect reveals it, so the players never see it." % _node_name(group))
	var nodes: Array[OutlineNode] = []
	for entry in mission.interactables:
		nodes.append(entry)
	for placement in mission.floor_placements:
		nodes.append(placement)
	for placement in mission.underlay_placements:
		nodes.append(placement)
	for node in nodes:
		if node.visible or shown.has(node.id):
			continue
		_add(result, "warning", "never_shown", int(piece_of.get(node.id, -1)),
			"\"%s\" starts hidden (its Visible box is off) and no Show Object effect shows it, so the players never see it." % _node_name(node))


static func _check_tables(mission: MissionData, result: Dictionary) -> void:
	var used := {mission.initial_table_id(): true}
	for effect in mission.all_effects():
		if effect.type == Effect.Type.SWITCH_TABLE:
			used["" if effect.target_group_id == Effect.MAIN_TABLE else effect.target_group_id] = true
	for table in mission.tables():
		if not used.has(table.id):
			_add(result, "warning", "table_never_used", -1, "No Switch Table effect leads to the Table \"%s\" (and the mission does not start there), so it is never played." % _node_name(table))


static func _check_events(mission: MissionData, result: Dictionary) -> void:
	var events := {}
	for key in MissionRuntime.BUILTIN_EVENTS:
		events[key] = true
	for entry in mission.interactables:
		for action in entry.actions:
			if action.action_id != "":
				events[action.action_id] = true
	var number := 1
	for trigger in mission.triggers:
		if trigger.checkpoint == RoundCheckpoint.Checkpoint.NONE:
			for event in trigger.event_list():
				if event != "" and not events.has(event):
					_add(result, "error", "event_never_fires", -1,
						"%s waits for the event \"%s\", but no prop action has that id, so it never fires." % [trigger_label(number, trigger), event])
			if MissionRuntime.picks_monsters(trigger):
				_check_monster_selector(mission, result, trigger, trigger_label(number, trigger))
		number += 1


## The monsters a "monster is attacked / defeated" trigger listens for must exist: a deleted group / spawn area (or a name no monster has) never matches.
static func _check_monster_selector(mission: MissionData, result: Dictionary, trigger: MissionTrigger, label: String) -> void:
	if trigger.monster_group_id != "" and mission.find_monster_group(trigger.monster_group_id) == null:
		_add(result, "error", "missing_trigger_group", -1,
			"%s waits for a monster of a group that no longer exists (deleted?), so that never happens. Open the trigger and pick again." % label)
	if trigger.monster_spawn_id != "" and not mission.monster_spawns.any(func(area: MonsterSpawn) -> bool: return area.id == trigger.monster_spawn_id):
		_add(result, "error", "missing_trigger_spawn", -1,
			"%s waits for a monster from a spawn area that no longer exists (deleted?), so that never happens. Open the trigger and pick again." % label)
	var wanted := trigger.monster_name.strip_edges().to_lower()
	if wanted != "" and not mission.collect_monster_templates().any(func(template: MonsterTemplate) -> bool:
			return template.all_names().any(func(known: String) -> bool: return known.to_lower() == wanted)):
		_add(result, "warning", "unknown_trigger_monster", -1,
			"%s waits for a monster named \"%s\", but no monster of this mission has that name. Open the trigger and pick again." % [
				label, trigger.monster_name])
	if trigger.monster_label != "" and not mission.collect_monster_templates().any(func(template: MonsterTemplate) -> bool:
			return MonsterLabels.has(template.labels(), trigger.monster_label)):
		_add(result, "warning", "unknown_trigger_label", -1,
			"%s waits for a monster with the label \"%s\", but no monster of this mission has that label. Open the trigger and pick again." % [
				label, trigger.monster_label])


static func _check_spawn_sizes(mission: MissionData, result: Dictionary) -> void:
	for effect in mission.all_effects():
		if effect.type != Effect.Type.SPAWN_MONSTERS:
			continue
		var monsters := mission.monsters_for(effect)
		var counts := {}
		for template in monsters:
			counts[template.folder] = int(counts.get(template.folder, 0)) + 1
		for folder in counts:
			var box := ComponentInventory.get_monster_count(folder)
			if box >= 0 and int(counts[folder]) > box:
				var shown: String = folder
				if not MonsterDisplay.find_monster(folder).is_empty():
					shown = MonsterDisplay.find_monster(folder)["name"]
				_add(result, "warning", "too_many_monsters", -1,
					"A Spawn Monsters effect needs %d %s figures, but the box has %d: the rest are not spawned." % [counts[folder], shown, box])
		var area := mission.find_node_by_id(effect.target_object_id) as MonsterSpawn
		if area != null and monsters.size() > area.cells.size():
			_add(result, "warning", "too_few_spawn_tiles", -1,
				"A Spawn Monsters effect spawns %d monsters at \"%s\", which has only %d tiles: the table is told there is no free tile for the rest." % [
					monsters.size(), _node_name(area), area.cells.size()])


## An effect that picks monsters by a name or a label no monster of the mission has does nothing.
static func _check_effect_names(mission: MissionData, result: Dictionary) -> void:
	var known := {}
	var labels: Array[String] = []
	for template in mission.collect_monster_templates():
		for name in template.all_names():
			known[name.to_lower()] = true
		MonsterLabels.merge(labels, template.labels())
	var said := {}
	for effect in mission.all_effects():
		var picks := effect.type in [Effect.Type.CONDITION_MONSTERS, Effect.Type.DAMAGE_MONSTERS, Effect.Type.MONSTER_BOON,
			Effect.Type.MONSTER_TARGET, Effect.Type.MOVE_MONSTERS]
		if picks and effect.monster_name != "" and not known.has(effect.monster_name.strip_edges().to_lower()):
			_say(result, said, "warning", "unknown_effect_monster", -1,
				"%s picks the monsters named \"%s\", but no monster of this mission has that name, so it does nothing." % [
					_effect_label(effect), effect.monster_name])
		if (picks or effect.type == Effect.Type.WAKE_MONSTERS) and effect.monster_label != "" and not MonsterLabels.has(labels, effect.monster_label):
			_say(result, said, "warning", "unknown_effect_label", -1,
				"%s picks the monsters with the label \"%s\", but no monster of this mission has that label, so it does nothing." % [
					_effect_label(effect), effect.monster_label])


## Unaware monsters that cannot be attacked need another way to wake up, else they stay on the board for good.
static func _check_blocked_sleepers(mission: MissionData, result: Dictionary) -> void:
	var effects := mission.all_effects()
	var woken := effects.any(func(effect: Effect) -> bool: return effect.type == Effect.Type.WAKE_MONSTERS)
	var statuses := effects.any(func(effect: Effect) -> bool: return effect.type == Effect.Type.CONDITION_MONSTERS)
	var said := {}
	for effect in effects:
		if not (effect.type == Effect.Type.SPAWN_MONSTERS or effect.type == Effect.Type.SPAWN_RANDOM_MONSTERS):
			continue
		if not (effect.spawn_unaware and effect.spawn_blocks_attacks) or not effect.spawn_wake_conditions.is_empty() \
				or woken or (statuses and effect.spawn_wake_on_status):
			continue
		_say(result, said, "warning", "never_wakes", -1,
			"A Spawn Monsters effect brings unaware monsters that cannot be attacked, and nothing wakes them (no wake conditions, no Wake Monsters effect), so they stay on the board for good.")


# ---------------------------------------------------------------- helpers

static func objective_nodes(mission: MissionData) -> Array[MissionObjective]:
	var nodes: Array[MissionObjective] = []
	var seen := {}
	var queue: Array[MissionObjective] = mission.objectives.duplicate()
	while not queue.is_empty():
		var node: MissionObjective = queue.pop_front()
		if seen.has(node):
			continue
		seen[node] = true
		nodes.append(node)
		queue.append_array(node.children)
		queue.append_array(node.optional_objectives)
	return nodes


## "Trigger 2 (before the monster phase)" / "Trigger 3 (event: open)": triggers have no name, so say when they fire.
static func trigger_label(number: int, trigger: MissionTrigger) -> String:
	if trigger.checkpoint != RoundCheckpoint.Checkpoint.NONE:
		return "Trigger %d (%s)" % [number, RoundCheckpoint.Checkpoint.keys()[trigger.checkpoint].to_lower().replace("_", " ").replace("darkness", "monster")]
	return "Trigger %d (event: %s)" % [number, ", ".join(trigger.event_list())]


static func _effect_label(effect: Effect) -> String:
	return "A %s effect" % Effect.Type.keys()[effect.type].capitalize()


static func _action_name(action: PropAction) -> String:
	return action.action_name if action.action_name != "" else action.action_id


static func _node_name(node: OutlineNode) -> String:
	if node == null:
		return "?"
	if node.reference_name != "":
		return node.reference_name
	var mesh: Variant = node.get("mesh_item_name")
	return str(mesh) if mesh != null and str(mesh) != "" else "(unnamed)"


static func _objective_label(node: MissionObjective) -> String:
	var text := node.description.strip_edges()
	if text == "":
		return "(no description)"
	return "\"%s\"" % (text if text.length() <= 48 else text.substr(0, 45) + "...")


## One message per text (the same effect can sit in several places).
static func _say(result: Dictionary, said: Dictionary, severity: String, code: String, piece: int, message: String) -> void:
	if said.has(message):
		return
	said[message] = true
	_add(result, severity, code, piece, message)


static func _add(result: Dictionary, severity: String, code: String, piece: int, message: String) -> void:
	var bucket: Array = result["errors"] if severity == "error" else result["warnings"]
	bucket.append({"severity": severity, "code": code, "piece": piece, "message": message})
