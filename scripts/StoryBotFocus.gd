class_name StoryBotFocus
extends RefCounted

## What helps the story bot (StoryBot) with the CURRENT objective, and why a game got stuck. Plain data over a mission and its live
## MissionRuntime; never instantiated.
##
## "Needed" variables start as the variables in the conditions of the objectives the story is at now; then, until nothing changes: a prop
## action whose effects write a needed variable is useful (and the variables in its own conditions become needed - to make it available);
## a trigger that writes one makes its conditions needed and the actions that fire it useful; a monster whose defeat effects write one is a
## useful target; and a useful action on a prop that is not shown yet makes the actions that reveal it (Show Stage of its stage, Show
## Object) useful. Effects are followed into Test / If / Question / Repeat branches.


static func action_key(entry: InteractableEntry, action: PropAction) -> String:
	return entry.id + "/" + (action.action_id if action.action_id != "" else str(entry.actions.find(action)))


## The objectives the story is waiting on now (every candidate of every group the runtime watches).
static func current_objectives(mission: MissionData, runtime: MissionRuntime) -> Array[MissionObjective]:
	var nodes: Array[MissionObjective] = []
	for group in runtime.get_current_objective_ids():
		for id in group:
			var node := mission.find_objective_by_id(str(id))
			if node != null and not nodes.has(node):
				nodes.append(node)
	return nodes


## Variables the effects write (into `vars`) and what they reveal (into `shows`: "group:<id>" / "object:<id>").
static func effect_writes(effects: Array, vars: Dictionary, shows: Dictionary) -> void:
	for effect: Effect in effects:
		match effect.type:
			Effect.Type.SET_VARIABLE, Effect.Type.MATH:
				vars[effect.variable_name] = true
			Effect.Type.RUN_TEST:
				if effect.accumulate_variable_name != "":
					vars[effect.accumulate_variable_name] = true
			Effect.Type.REPEAT:
				if effect.loop_variable_name != "":
					vars[effect.loop_variable_name] = true
			Effect.Type.SHOW_STAGE:
				shows["group:" + effect.target_group_id] = true
			Effect.Type.SHOW_OBJECT:
				shows["object:" + effect.target_object_id] = true
		for nested: Array[Effect] in effect.nested_lists():
			effect_writes(nested, vars, shows)


## {"needed": {variable: true}, "actions": {action key: true}, "monsters": {monster id: true}} for the objectives the story is at now.
static func useful(mission: MissionData, runtime: MissionRuntime) -> Dictionary:
	var needed := {}
	for node in current_objectives(mission, runtime):
		for condition in node.conditions:
			if condition.variable_name != "":
				needed[condition.variable_name] = true
	var actions := {}
	var monsters := {}
	var wanted_props := {}  # props with a useful action that are not shown yet
	for _pass in 12:
		var before := needed.size() + actions.size() + wanted_props.size()
		for entry in mission.interactables:
			for action in entry.actions:
				var vars := {}
				var shows := {}
				effect_writes(action.effects, vars, shows)
				if not _hits(vars, needed) and not _reveals(shows, entry, wanted_props, mission):
					continue
				actions[action_key(entry, action)] = true
				for condition in action.conditions:
					if condition.variable_name != "":
						needed[condition.variable_name] = true
				if not mission.is_effectively_visible(entry):
					wanted_props[entry.id] = true
		for trigger in mission.triggers:
			if trigger.one_shot and trigger.already_fired:
				continue
			var vars := {}
			var shows := {}
			effect_writes(trigger.effects, vars, shows)
			if not _hits(vars, needed):
				continue
			for condition in trigger.conditions:
				if condition.variable_name != "":
					needed[condition.variable_name] = true
			for event in trigger.event_list():
				for entry in mission.interactables:
					for action in entry.actions:
						if action.action_id == event:
							actions[action_key(entry, action)] = true
		if needed.size() + actions.size() + wanted_props.size() == before:
			break
	var counts := _monster_counts(mission)
	for monster in runtime.monsters:
		var vars := {}
		effect_writes(monster.own_effects(), vars, {})
		for name: String in counts:  # "no undead on the map": defeating one changes the count
			if counts[name] == "" or MonsterLabels.has(monster.tags, counts[name]):
				vars[name] = true
		if _hits(vars, needed):
			monsters[monster.id] = true
		for trigger in mission.triggers:  # or a trigger on attacking / defeating it is what helps
			if not MissionRuntime.picks_monsters(trigger) or (trigger.one_shot and trigger.already_fired) \
					or not MissionRuntime.selects_monster(trigger, monster):
				continue
			var attack_vars := {}
			effect_writes(trigger.effects, attack_vars, {})
			if _hits(attack_vars, needed):
				monsters[monster.id] = true
	return {"needed": needed, "actions": actions, "monsters": monsters}


## {variable: label} of the variables that count monsters ("" = every monster).
static func _monster_counts(mission: MissionData) -> Dictionary:
	var counts := MonsterLabels.count_variables(mission)
	counts["monsters_on_the_map"] = ""
	return counts


static func _hits(vars: Dictionary, needed: Dictionary) -> bool:
	for name in vars:
		if needed.has(name):
			return true
	return false


## Do these reveals show one of the props we want (the prop itself, or a stage it sits in)?
static func _reveals(shows: Dictionary, _entry: InteractableEntry, wanted_props: Dictionary, mission: MissionData) -> bool:
	if shows.is_empty() or wanted_props.is_empty():
		return false
	for id in wanted_props:
		if shows.has("object:" + str(id)):
			return true
		var node: OutlineNode = mission.find_node_by_id(str(id))
		var parent_id := node.parent_id if node != null else ""
		var guard := 0
		while parent_id != "" and guard < 32:
			guard += 1
			if shows.has("group:" + parent_id):
				return true
			var group: MissionGroup = mission._find_group(parent_id)
			parent_id = group.parent_id if group != null else ""
	return false


## Why the story did not move on: per objective it is waiting for, the conditions that do not hold (with the value now) and, per
## variable, what could change it and what state that is in. `unreachable` = action keys the heroes could not walk to in this game.
static func stuck_reasons(mission: MissionData, runtime: MissionRuntime, unreachable: Dictionary) -> Array[String]:
	var lines: Array[String] = []
	var values := runtime.get_variables_state()
	for node in current_objectives(mission, runtime):
		var label := node.description.strip_edges().get_slice("\n", 0) if node.description.strip_edges() != "" else "(an objective without a description)"
		var waiting: Array[String] = []
		for condition in node.conditions:
			if runtime.evaluate_condition(condition):
				continue
			waiting.append(condition.variable_name)
			lines.append("\"%s\" waits for %s %s %s (it is %s)" % [label, condition.variable_name if condition.variable_name != "" else "(no variable)",
				MissionLogicCheck._operator_text(condition.operator), str(condition.value), str(values.get(condition.variable_name, "not declared"))])
		if node.conditions.is_empty():
			lines.append("\"%s\" has no conditions - it should have been reached" % label)
		for name in waiting:
			for line in _writers(mission, runtime, name, unreachable):
				lines.append("  %s: %s" % [name, line])
	return lines


## What can change variable `name`, each with its state now.
static func _writers(mission: MissionData, runtime: MissionRuntime, name: String, unreachable: Dictionary) -> Array[String]:
	var lines: Array[String] = []
	for entry in mission.interactables:
		for action in entry.actions:
			var vars := {}
			effect_writes(action.effects, vars, {})
			if not vars.has(name):
				continue
			var what := "%s (%s)" % [MissionLogicCheck._action_name(action), MissionLogicCheck._node_name(entry)]
			var state := ""
			if not mission.is_effectively_visible(entry):
				state = "the prop is not shown yet"
			elif action.single_shot and action.already_used:
				state = "used already (single shot)"
			elif not bool(entry.props.get("interactible", true)):
				state = "the prop is switched off (not interactible)"
			elif runtime.available_actions(entry).has(action):
				state = "on offer, but the heroes found no way to it" if unreachable.has(action_key(entry, action)) else "on offer (the bot did not get to it or its effect did not set it)"
			else:
				var failing: Array[String] = []
				for condition in action.conditions:
					if not runtime.evaluate_condition(condition):
						failing.append("%s %s %s" % [condition.variable_name, MissionLogicCheck._operator_text(condition.operator), str(condition.value)])
				state = "not on offer: needs %s" % ", ".join(failing) if not failing.is_empty() else "not on offer"
			lines.append("set by %s - %s" % [what, state])
	for index in mission.triggers.size():
		var trigger := mission.triggers[index]
		var vars := {}
		effect_writes(trigger.effects, vars, {})
		if not vars.has(name):
			continue
		var state := "fired already" if trigger.already_fired else "has not fired"
		var failing: Array[String] = []
		for condition in trigger.conditions:
			if not runtime.evaluate_condition(condition):
				failing.append("%s %s %s" % [condition.variable_name, MissionLogicCheck._operator_text(condition.operator), str(condition.value)])
		if not failing.is_empty():
			state += ", needs %s" % ", ".join(failing)
		lines.append("set by %s - %s" % [MissionLogicCheck.trigger_label(index + 1, trigger), state])
	for monster in runtime.monsters:
		var vars := {}
		effect_writes(monster.own_effects(), vars, {})
		if vars.has(name):
			lines.append("set by defeating %s - it is still alive (%d hitpoints%s)" % [monster.display_name(), monster.hitpoints,
				"" if monster.can_be_attacked() else ", unaware and cannot be attacked"])
	if _monster_counts(mission).has(name):
		lines.append("counts the monsters on the board, so it changes when they are spawned or defeated")
	if lines.is_empty():
		lines.append("nothing on the board now can change it (a monster's defeat effect not spawned yet, or nothing sets it at all)")
	return lines
