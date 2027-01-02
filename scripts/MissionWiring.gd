class_name MissionWiring
extends RefCounted

## Carries out the changes the mission assistant asks for ("add a trigger", "set the effects of this action"; the format is described in
## data/agent/in_editor.md) on a MissionData, and finds what is wrong with the result. Plain data, no scene and no AI; never instantiated.
## MissionAgent first tries the changes on a copy of the mission and only carries them out on the real one when they are sound.

const PIECE_FIELDS: Array[String] = ["reference_name", "visible", "description_texts", "interactible", "show_name"]
const MISSION_FIELDS: Array[String] = ["mission_name_texts", "min_players", "max_players", "level_formula"]
const MAX_CHANGES := 80


## Applies `changes` to `mission` in order. Returns {errors: [text], summary: [short line per change]}. With errors the mission may be half
## changed: try on a copy.
static func apply(mission: MissionData, changes: Array) -> Dictionary:
	var context := MissionJson.Context.new()
	context.objects = MissionJson.handles(mission)["objects"]
	context.language = LText.write_language()
	var summary: Array[String] = []
	if changes.size() > MAX_CHANGES:
		context.fail("changes", "at most %d at once" % MAX_CHANGES)
		return {"errors": context.errors, "summary": summary}
	var list: Array = _with_real_ids(mission, changes, context)
	for index in list.size():
		var place := "changes[%d]" % index
		if typeof(list[index]) != TYPE_DICTIONARY:
			context.fail(place, "expected a JSON object")
			continue
		var change: Dictionary = list[index]
		var line := _apply_one(mission, change, context, place)
		if line != "":
			summary.append(line)
	return {"errors": context.errors, "summary": summary}


static func _apply_one(mission: MissionData, change: Dictionary, context: MissionJson.Context, place: String) -> String:
	var op := str(change.get("op", ""))
	var kind := str(change.get("kind", ""))
	var body: Variant = change.get("data" if op == "add" else "set", {})
	if op in ["add", "update"] and typeof(body) != TYPE_DICTIONARY:
		context.fail(place, "\"%s\" must be a JSON object" % ("data" if op == "add" else "set"))
		return ""
	match "%s %s" % [op, kind]:
		"add variable":
			return _add_variable(mission, body, context, place)
		"add action":
			return _add_action(mission, str(change.get("prop", "")), body, context, place)
		"add trigger":
			var trigger: MissionTrigger = MissionJson.create(MissionTrigger, _without_id(body), context, place + ".data")
			trigger.id = _new_id(mission, body)
			_check_trigger(trigger, context, place)
			mission.triggers.append(trigger)
			return "+ trigger: %s" % trigger_label(trigger)
		"add monster_group":
			var group: MonsterGroup = MissionJson.create(MonsterGroup, _without_id(body), context, place + ".data")
			group.id = _new_id(mission, body)
			mission.monster_groups.append(group)
			return "+ monster group: %s" % group.display_name()
		"add objective":
			return _add_objective(mission, change, body, context, place)
		"move objective":
			return _move_objective(mission, str(change.get("id", "")), str(change.get("parent", "")), context, place)
		"update piece":
			return _update_piece(mission, str(change.get("id", "")), body, context, place)
		"update mission":
			return _update_mission(mission, body, context, place)
		"update variable", "update action", "update trigger", "update monster_group", "update objective":
			return _update(mission, kind, str(change.get("id", "")), body, context, place)
		"remove variable", "remove action", "remove trigger", "remove monster_group", "remove objective":
			return _remove(mission, kind, str(change.get("id", "")), context, place)
	context.fail(place, "\"%s\" \"%s\" is not a change I know" % [op, kind])
	return ""


# ---------------------------------------------------------------- the kinds

static func _add_variable(mission: MissionData, data: Dictionary, context: MissionJson.Context, place: String) -> String:
	var variable: MissionVariable = MissionJson.create(MissionVariable, data, context, place + ".data")
	if not data.has("default_value"):
		variable.default_value = zero(variable.type)
	_check_variable(mission, variable, context, place)
	mission.custom_variables.append(variable)
	return "+ variable %s" % variable.name


static func _check_variable(mission: MissionData, variable: MissionVariable, context: MissionJson.Context, place: String) -> void:
	if not variable.name.is_valid_identifier():
		context.fail(place, "a variable name has only letters, digits and underscores and does not start with a digit: \"%s\"" % variable.name)
	if MissionRuntime.BUILTIN_TYPES.has(variable.name):
		context.fail(place, "\"%s\" always exists, do not declare it" % variable.name)
	for label in MonsterLabels.for_mission(mission):
		if MonsterLabels.count_name(label) == variable.name:
			context.fail(place, "\"%s\" always exists (it counts the monsters labelled %s), do not declare it" % [variable.name, label])
	for other in mission.custom_variables:
		if other != variable and other.name == variable.name:
			context.fail(place, "there already is a variable \"%s\"" % variable.name)
	if MissionLogicCheck.coerce(variable.default_value, variable.type) == null:
		context.fail(place, "the default value of \"%s\" does not fit its type" % variable.name)


static func zero(type: int) -> Variant:
	match type:
		MissionVariable.Type.INT:
			return 0
		MissionVariable.Type.FLOAT:
			return 0.0
		MissionVariable.Type.STRING:
			return ""
	return false


static func _add_action(mission: MissionData, prop_id: String, data: Dictionary, context: MissionJson.Context, place: String) -> String:
	var prop := mission.find_node_by_id(prop_id) as InteractableEntry
	if prop == null:
		context.fail(place + ".prop", "there is no prop with the id \"%s\"" % prop_id)
		return ""
	var action: PropAction = MissionJson.create(PropAction, data, context, place + ".data")
	prop.actions.append(action)
	_check_action(mission, action, context, place)
	return "+ action \"%s\" on %s" % [action_label(action), piece_label(prop)]


static func _check_action(mission: MissionData, action: PropAction, context: MissionJson.Context, place: String) -> void:
	if action.action_name_texts.is_empty():
		context.fail(place, "an action needs \"action_name_texts\": what the heroes choose")
	_check_action_id(mission, action, context, place)


static func _check_action_id(mission: MissionData, action: PropAction, context: MissionJson.Context, place: String) -> void:
	if action.action_id == "":
		context.fail(place, "an action needs an \"action_id\"")
	elif MissionRuntime.BUILTIN_EVENTS.has(action.action_id):
		context.fail(place, "\"%s\" is the name of an event of the game, choose another action_id" % action.action_id)
	for prop in mission.interactables:
		for other in prop.actions:
			if other != action and other.action_id == action.action_id:
				context.fail(place, "%s already has an action with the action_id \"%s\"; every action_id is used once" % [piece_label(prop), action.action_id])


static func _check_trigger(trigger: MissionTrigger, context: MissionJson.Context, place: String) -> void:
	if (trigger.checkpoint == RoundCheckpoint.Checkpoint.NONE) == (trigger.event_id == ""):
		context.fail(place, "a trigger needs either a \"checkpoint\" (1-6) or an \"event_id\", not both")


static func _add_objective(mission: MissionData, change: Dictionary, data: Dictionary, context: MissionJson.Context, place: String) -> String:
	var objective: MissionObjective = MissionJson.create(MissionObjective, _without_id(data), context, place + ".data")
	objective.id = _new_id(mission, data)
	var parent_id := str(change.get("parent", ""))
	var parent := mission.find_objective_by_id(parent_id) if parent_id != "" else null
	if parent_id != "" and parent == null:
		context.fail(place + ".parent", "there is no objective with the id \"%s\"" % parent_id)
		return ""
	if change.get("optional", false):
		if parent == null:
			context.fail(place, "a bonus goal needs a \"parent\"")
			return ""
		parent.optional_objectives.append(objective)
		return "+ bonus goal: %s" % objective_label(objective)
	_place_in_graph(mission, objective, parent)
	if parent == null:
		mission.objectives.append(objective)
	else:
		parent.children.append(objective)
	return "+ objective: %s" % objective_label(objective)


## Where a new node sits in the editor's graph: right of its parent (or in the first column), below what is there already.
static func _place_in_graph(mission: MissionData, objective: MissionObjective, parent: MissionObjective) -> void:
	var spot := Vector2(60, 80) if parent == null else parent.editor_position + Vector2(300, 0)
	var others := objectives_of(mission)
	while others.any(func(other: MissionObjective) -> bool: return other != objective and other.editor_position.distance_to(spot) < 120.0):
		spot.y += 200
	objective.editor_position = spot


static func _move_objective(mission: MissionData, id: String, parent_id: String, context: MissionJson.Context, place: String) -> String:
	var objective := mission.find_objective_by_id(id)
	var parent := mission.find_objective_by_id(parent_id) if parent_id != "" else null
	if objective == null or (parent_id != "" and parent == null):
		context.fail(place, "there is no objective with the id \"%s\"" % (id if objective == null else parent_id))
		return ""
	if parent != null and (parent == objective or _below(objective).has(parent)):
		context.fail(place, "an objective cannot come after itself")
		return ""
	_detach(mission, objective)
	if parent == null:
		mission.objectives.append(objective)
	else:
		parent.children.append(objective)
		_place_in_graph(mission, objective, parent)
	return "moved objective: %s" % objective_label(objective)


static func _detach(mission: MissionData, objective: MissionObjective) -> void:
	mission.objectives.erase(objective)
	for other in objectives_of(mission):
		other.children.erase(objective)
		other.optional_objectives.erase(objective)


static func _below(objective: MissionObjective) -> Array[MissionObjective]:
	var found: Array[MissionObjective] = []
	var queue: Array[MissionObjective] = objective.children.duplicate()
	while not queue.is_empty():
		var next: MissionObjective = queue.pop_back()
		if not found.has(next):
			found.append(next)
			queue.append_array(next.children)
	return found


## Every objective, bonus goals too, each once.
static func objectives_of(mission: MissionData) -> Array[MissionObjective]:
	var found: Array[MissionObjective] = []
	var queue: Array[MissionObjective] = mission.objectives.duplicate()
	while not queue.is_empty():
		var next: MissionObjective = queue.pop_front()
		if not found.has(next):
			found.append(next)
			queue.append_array(next.children)
			queue.append_array(next.optional_objectives)
	return found


static func _update(mission: MissionData, kind: String, id: String, data: Dictionary, context: MissionJson.Context, place: String) -> String:
	var target := _find_for(mission, kind, id, context, place)
	if target == null:
		return ""
	var renamed_from := (target as MissionVariable).name if target is MissionVariable else ""
	MissionJson.fill(target, _without_id(data), context, place + ".set")
	if target is PropAction:
		if data.has("action_id"):
			_check_action_id(mission, target as PropAction, context, place)
	elif target is MissionTrigger:
		_check_trigger(target as MissionTrigger, context, place)
	elif target is MissionVariable:
		_check_variable(mission, target as MissionVariable, context, place)
		if (target as MissionVariable).name != renamed_from:
			context.fail(place, "a variable cannot be renamed here; add a new one and use that")
	return "changed %s: %s" % [kind.replace("_", " "), label_of(target)]


static func _remove(mission: MissionData, kind: String, id: String, context: MissionJson.Context, place: String) -> String:
	var target := _find_for(mission, kind, id, context, place)
	if target == null:
		return ""
	var line := "- %s: %s" % [kind.replace("_", " "), label_of(target)]
	match kind:
		"variable":
			mission.custom_variables.erase(target)
		"trigger":
			mission.triggers.erase(target)
		"monster_group":
			mission.monster_groups.erase(target)
		"action":
			for prop in mission.interactables:
				prop.actions.erase(target)
		"objective":
			_remove_objective(mission, target as MissionObjective)
	return line


## What came after it takes its place, so the rest of the story stays reachable.
static func _remove_objective(mission: MissionData, objective: MissionObjective) -> void:
	var followed: Array[MissionObjective] = []
	for other in objectives_of(mission):
		if other.children.has(objective):
			followed.append(other)
	var was_first := mission.objectives.has(objective)
	_detach(mission, objective)
	for child in objective.children:
		if was_first and not mission.objectives.has(child):
			mission.objectives.append(child)
		for other in followed:
			if not other.children.has(child):
				other.children.append(child)


static func _update_piece(mission: MissionData, id: String, data: Dictionary, context: MissionJson.Context, place: String) -> String:
	var node := find_piece(mission, id)
	if node == null:
		context.fail(place, "there is no piece, area or stage with the id \"%s\"" % id)
		return ""
	var plain := {}
	for key: String in data:
		if not PIECE_FIELDS.has(key):
			context.fail("%s.set.%s" % [place, key], "can only set %s" % ", ".join(PIECE_FIELDS))
		elif key in ["interactible", "show_name"]:
			if not node is InteractableEntry or typeof(data[key]) != TYPE_BOOL:
				context.fail("%s.set.%s" % [place, key], "expected true or false, on a prop")
				continue
			# only what differs from the default is kept, like the editor's own ticks do
			if data[key] == (key == "interactible"):
				(node as InteractableEntry).props.erase(key)
			else:
				(node as InteractableEntry).props[key] = data[key]
		elif key == "description_texts" and not node is InteractableEntry:
			context.fail("%s.set.%s" % [place, key], "only a prop has a description")
		else:
			plain[key] = data[key]
	MissionJson.fill(node, plain, context, place + ".set")
	return "changed %s: %s" % [piece_label(node), ", ".join(data.keys()).replace("_texts", "").replace("reference_name", "name")]


static func _update_mission(mission: MissionData, data: Dictionary, context: MissionJson.Context, place: String) -> String:
	for key: String in data:
		if not MISSION_FIELDS.has(key):
			context.fail("%s.set.%s" % [place, key], "can only set %s" % ", ".join(MISSION_FIELDS))
			return ""
	MissionJson.fill(mission, data, context, place + ".set")
	if mission.min_players < 1 or mission.max_players > 6 or mission.min_players > mission.max_players:
		context.fail(place, "the number of players goes from 1 to 6")
	return "changed the mission: %s" % ", ".join(data.keys()).replace("_texts", "").replace("_", " ")


# ---------------------------------------------------------------- finding things

static func find(mission: MissionData, kind: String, id: String) -> Resource:
	match kind:
		"variable":
			for variable in mission.custom_variables:
				if variable.name == id:
					return variable
		"trigger":
			for trigger in mission.triggers:
				if trigger.id == id:
					return trigger
		"monster_group":
			return mission.find_monster_group(id)
		"action":
			for prop in mission.interactables:
				for action in prop.actions:
					if action.action_id == id:
						return action
		"objective":
			for objective in objectives_of(mission):
				if objective.id == id:
					return objective
	return null


## find() for a change: an action is given by its ref ("a3"), or by its action_id when only one has it.
static func _find_for(mission: MissionData, kind: String, id: String, context: MissionJson.Context, place: String) -> Resource:
	if kind == "action":
		if context.objects.get(id) is PropAction:
			return context.objects[id]
		var same := 0
		for prop in mission.interactables:
			same += prop.actions.filter(func(action: PropAction) -> bool: return action.action_id == id).size()
		if same > 1:
			context.fail(place, "%d actions have the action_id \"%s\"; give the ref of the one you mean" % [same, id])
			return null
	var target := find(mission, kind, id)
	if target == null:
		context.fail(place, "there is no %s \"%s\"" % [kind, id])
	return target


static func find_piece(mission: MissionData, id: String) -> OutlineNode:
	if id == "":
		return null
	for group in mission.groups:
		if group.id == id:
			return group
	return mission.find_node_by_id(id)


static func _without_id(data: Dictionary) -> Dictionary:
	var copy := data.duplicate()
	copy.erase("id")
	return copy


## _with_real_ids() gave everything that is added a real id already, when the answer named it.
static func _new_id(mission: MissionData, data: Dictionary) -> String:
	return str(data["id"]) if data.has("id") else mission.allocate_object_id()


## The ids the assistant invented for new things ("new_guards"), replaced by real ones wherever the answer mentions them.
static func _with_real_ids(mission: MissionData, changes: Array, context: MissionJson.Context) -> Array:
	var real := {}
	for index in changes.size():
		var change: Variant = changes[index]
		if typeof(change) != TYPE_DICTIONARY or change.get("op", "") != "add" or typeof(change.get("data")) != TYPE_DICTIONARY:
			continue
		if not str(change.get("kind", "")) in ["trigger", "objective", "monster_group"] or not change["data"].has("id"):
			continue
		var invented := str(change["data"]["id"])
		if real.has(invented) or find_piece(mission, invented) != null or ["trigger", "objective", "monster_group"].any(
				func(kind: String) -> bool: return find(mission, kind, invented) != null):
			context.fail("changes[%d].data.id" % index, "\"%s\" is used already" % invented)
			continue
		real[invented] = mission.allocate_object_id()
	return _replace_ids(changes, real)


static func _replace_ids(value: Variant, real: Dictionary) -> Variant:
	if typeof(value) == TYPE_STRING:
		return real.get(value, value)
	if typeof(value) == TYPE_ARRAY:
		return (value as Array).map(func(item: Variant) -> Variant: return _replace_ids(item, real))
	if typeof(value) == TYPE_DICTIONARY:
		var out := {}
		for key in value:
			out[key] = value[key] if str(key).ends_with("_texts") else _replace_ids(value[key], real)
		return out
	return value


# ---------------------------------------------------------------- what is wrong

## Everything wrong with the mission's logic: [{severity "error" | "warning", message}] - the Problems list of the editor plus references to things
## that do not exist.
static func problems(mission: MissionData) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for text in reference_problems(mission):
		found.append({"severity": "error", "message": text})
	var result := MapPlanValidator.validate_mission(mission)
	for issue: Dictionary in (result["errors"] as Array) + (result["warnings"] as Array):
		found.append({"severity": issue["severity"], "message": issue["message"]})
	return found


## The problems in `after` that `before` does not have.
static func new_problems(before: Array[Dictionary], after: Array[Dictionary]) -> Array[Dictionary]:
	var known := {}
	for issue in before:
		known[issue["message"]] = int(known.get(issue["message"], 0)) + 1
	var fresh: Array[Dictionary] = []
	for issue in after:
		if int(known.get(issue["message"], 0)) > 0:
			known[issue["message"]] -= 1
		else:
			fresh.append(issue)
	return fresh


## Effects that point at something that is not there (or at nothing). The Problems list has some of these, not all.
static func reference_problems(mission: MissionData) -> Array[String]:
	var found: Array[String] = []
	for effect in mission.all_effects():
		var name := str(Effect.Type.keys()[effect.type]).capitalize()
		var target := effect.target_object_id
		match effect.type:
			Effect.Type.SHOW_STAGE:
				if mission.groups.all(func(group: MissionGroup) -> bool: return group.id != effect.target_group_id):
					found.append("%s: there is no stage \"%s\"" % [name, effect.target_group_id])
			Effect.Type.REMOVE_OBJECT, Effect.Type.SHOW_OBJECT, Effect.Type.HIDE_OBJECT, Effect.Type.MOVE_OBJECT, Effect.Type.MOVE_OBJECT_BY:
				var node := mission.find_node_by_id(target)
				if target != Effect.SELF_ID and not (node is InteractableEntry or node is TilePlacement):
					found.append("%s: there is no prop or tile \"%s\"" % [name, target])
			Effect.Type.SPAWN_MONSTERS, Effect.Type.SPAWN_RANDOM_MONSTERS:
				if target != Effect.SELF_ID and not mission.find_node_by_id(target) is MonsterSpawn:
					found.append("%s: \"%s\" is not a monster spawn area" % [name, target])
				if effect.spawn_group_id != "" and mission.find_monster_group(effect.spawn_group_id) == null:
					found.append("%s: there is no monster group \"%s\"" % [name, effect.spawn_group_id])
				if mission.monsters_for(effect).is_empty():
					found.append("%s: no monsters are given" % name)
				elif effect.spawn_group_id != "" and not effect.spawn_monsters.is_empty():
					found.append("%s: give a monster group or a list of monsters, not both" % name)
			Effect.Type.SET_VARIABLE, Effect.Type.MATH:
				if effect.variable_name == "":
					found.append("%s: no variable is given" % name)
			Effect.Type.SHOW_MESSAGE, Effect.Type.ASK_QUESTION:
				if effect.message_texts.is_empty():
					found.append("%s: there is no text" % name)
			Effect.Type.LOOT:
				if effect.loot_is_empty():
					found.append("%s: it gives nothing" % name)
	return found


# ---------------------------------------------------------------- names for people

static func label_of(target: Resource) -> String:
	if target is MissionVariable:
		return (target as MissionVariable).name
	if target is PropAction:
		return "\"%s\"" % action_label(target as PropAction)
	if target is MissionTrigger:
		return trigger_label(target as MissionTrigger)
	if target is MissionObjective:
		return objective_label(target as MissionObjective)
	if target is MonsterGroup:
		return (target as MonsterGroup).display_name()
	return piece_label(target as OutlineNode)


static func action_label(action: PropAction) -> String:
	return action.action_name if action.action_name != "" else action.action_id


static func objective_label(objective: MissionObjective) -> String:
	return objective.description if objective.description != "" else objective.id


static func trigger_label(trigger: MissionTrigger) -> String:
	if trigger.checkpoint != RoundCheckpoint.Checkpoint.NONE:
		return str(TriggersDialog.CHECKPOINT_LABELS.get(trigger.checkpoint, "")).to_lower()
	var names: Array[String] = []
	for event in trigger.event_list():
		names.append(str(MissionRuntime.BUILTIN_EVENTS.get(event, "after %s" % event)).to_lower())
	return " or ".join(names)


static func piece_label(node: OutlineNode) -> String:
	if node == null:
		return "?"
	if node.reference_name != "":
		return node.reference_name
	if node is InteractableEntry:
		return (node as InteractableEntry).mesh_item_name
	if node is TilePlacement:
		return (node as TilePlacement).mesh_item_name
	return str((node.get_script() as Script).get_global_name()).replace("Mission", "").capitalize().to_lower()
