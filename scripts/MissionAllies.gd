class_name MissionAllies
extends RefCounted

## The allies of a mission (never instantiated): each is stored ONCE in MissionData.allies under its name, and every Add Ally effect with that
## name uses it - so an edit counts everywhere, and an ally whose defeat effects lead back to itself (a farmer who turns into a werewolf and
## back) is no endless copy in a copy. An Add Ally effect that carries an `ally` of its own (missions from before 2026-12-28, a pasted macro)
## keeps using that one until the author presses "Use this one everywhere" (share()).

static func find(mission: MissionData, ally_name: String) -> Ally:
	if mission != null and ally_name != "":
		for ally in mission.allies:
			if ally.ally_name == ally_name:
				return ally
	return null


## What an ally effect works with: its own settings, else (Add Ally) the mission's ally of that name; null when there is none.
static func of(mission: MissionData, effect: Effect) -> Ally:
	if effect.ally != null or effect.type != Effect.Type.ADD_ALLY:
		return effect.ally
	return find(mission, effect.ally_name)


## What happens when the ally this effect adds is defeated: the effect's own list, else the ally's.
static func defeat_effects(mission: MissionData, effect: Effect) -> Array[Effect]:
	if effect.type == Effect.Type.ADD_ALLY and effect.ally_own_defeat:
		return effect.ally_defeat_effects
	var ally := of(mission, effect)
	return ally.defeat_effects if ally != null else ([] as Array[Effect])


## A new ally starts with "Remove Ally" as what happens when it is defeated.
static func create(ally_name: String) -> Ally:
	var ally := Ally.new()
	ally.ally_name = ally_name
	var leave := Effect.new()
	leave.type = Effect.Type.REMOVE_ALLY
	leave.ally_name = ally_name
	ally.defeat_effects.append(leave)
	return ally


## Every name the mission has an ally for: stored ones and those of Add Ally effects with settings of their own.
static func names(mission: MissionData) -> Array[String]:
	var found: Array[String] = []
	for ally in mission.allies:
		found.append(ally.ally_name)
	for effect in mission.all_effects():
		if effect.type == Effect.Type.ADD_ALLY and effect.ally_name != "" and not found.has(effect.ally_name):
			found.append(effect.ally_name)
	return found


static func adds(mission: MissionData, ally_name: String) -> Array[Effect]:
	return mission.all_effects().filter(func(effect: Effect) -> bool: return effect.type == Effect.Type.ADD_ALLY and effect.ally_name == ally_name)


## An Add Ally effect gets the name `typed`. An ally the mission has is used; else, when this was the only effect that adds the old one, that ally
## is renamed everywhere; when others add it too the new name starts as a copy of it. A first name makes a new ally.
static func name_effect(mission: MissionData, effect: Effect, typed: String) -> void:
	var old_name := effect.ally_name
	if typed == old_name:
		return
	_rename_in(effect.ally_defeat_effects, old_name, typed)
	if effect.ally != null:  # settings of its own
		_rename_in(effect.ally.defeat_effects, old_name, typed)
		effect.ally_name = typed
		return
	effect.ally_name = typed
	if typed == "" or find(mission, typed) != null:
		return
	var old := find(mission, old_name)
	if old == null:
		mission.allies.append(create(typed))
	elif adds(mission, old_name).is_empty():
		rename(mission, old_name, typed)
	else:
		var copy: Ally = old.duplicate(true)
		copy.ally_name = typed
		_rename_in(copy.defeat_effects, old_name, typed)
		mission.allies.append(copy)


## The stored ally and every effect that names it.
static func rename(mission: MissionData, old_name: String, new_name: String) -> void:
	for effect in mission.all_effects():
		if effect.type in [Effect.Type.ADD_ALLY, Effect.Type.CHANGE_ALLY, Effect.Type.REMOVE_ALLY] and effect.ally_name == old_name:
			effect.ally_name = new_name
	var ally := find(mission, old_name)
	if ally != null:
		ally.ally_name = new_name


## "Use this one everywhere": the settings `effect` carries become the mission's ally, and every Add Ally effect of that name uses it. An effect
## where something else happens when the ally is defeated keeps that list as its own.
static func share(mission: MissionData, effect: Effect) -> void:
	var ally: Ally = effect.ally.duplicate(true)
	ally.ally_name = effect.ally_name
	var before := find(mission, effect.ally_name)
	if before != null:
		mission.allies[mission.allies.find(before)] = ally
	else:
		mission.allies.append(ally)
	var shared := _text_of(ally.defeat_effects)
	for adding in adds(mission, effect.ally_name) + ([effect] as Array[Effect]):
		if adding.ally == null:
			continue
		if not adding.ally_own_defeat and _text_of(adding.ally.defeat_effects) != shared:
			adding.ally_own_defeat = true
			adding.ally_defeat_effects = adding.ally.defeat_effects
		adding.ally = null


## Where the ally is added / changed / removed, e.g. "Adds: Farmer: action \"Talk\"  (2 times)".
static func uses(mission: MissionData, ally_name: String) -> Array[String]:
	var lines: Array[String] = []
	var look := func(where: String, effects: Array[Effect]):
		var found: Array[Effect] = []
		mission._gather_effects(effects, found)
		for effect in found:
			if effect.ally_name == ally_name and effect.type in [Effect.Type.ADD_ALLY, Effect.Type.CHANGE_ALLY, Effect.Type.REMOVE_ALLY]:
				var what: String = {Effect.Type.ADD_ALLY: "Adds", Effect.Type.CHANGE_ALLY: "Changes", Effect.Type.REMOVE_ALLY: "Removes"}[effect.type]
				lines.append("%s: %s%s" % [what, where, "  (with settings of its own)" if effect.type == Effect.Type.ADD_ALLY and effect.ally != null else ""])
	for index in mission.triggers.size():
		look.call(MissionLogicCheck.trigger_label(index + 1, mission.triggers[index]), mission.triggers[index].effects)
	for entry in mission.interactables:
		for action in entry.actions:
			look.call("%s: action \"%s\"" % [entry.reference_name if entry.reference_name != "" else entry.mesh_item_name, action.action_name if action.action_name != "" else action.action_id], action.effects)
	for node in MissionLogicCheck.objective_nodes(mission):
		look.call("Objective \"%s\"" % node.description.left(40), node.effects)
	for group in mission.monster_groups:
		for spawned in group.monsters:
			look.call("Monster %s (group %s): when it is hurt or defeated" % [spawned.full_name(), group.display_name()], spawned.own_effects())
	for card in mission.overlord_cards:
		look.call("Overlord card", card.effects)
	for ally in mission.allies:
		look.call("Ally %s: when it is defeated" % ally.ally_name, ally.defeat_effects)
	var merged: Array[String] = []
	for line in lines:
		var times := lines.count(line)
		var text := line if times == 1 else "%s  (%d times)" % [line, times]
		if not merged.has(text):
			merged.append(text)
	return merged


static func _text_of(effects: Array[Effect]) -> String:
	return MacroEngine.dump(effects)


static func _rename_in(effects: Array[Effect], old_name: String, new_name: String) -> void:
	for effect in effects:
		if effect.type == Effect.Type.REMOVE_ALLY and effect.ally_name == old_name:
			effect.ally_name = new_name


## For effects that leave the mission (a macro's recipe): every Add Ally among them takes a copy of the mission's ally along.
static func embed(mission: MissionData, effects: Array[Effect]) -> void:
	var found: Array[Effect] = []
	mission._gather_effects(effects, found)
	for effect in found:
		if effect.type == Effect.Type.ADD_ALLY and effect.ally == null:
			var ally := find(mission, effect.ally_name)
			if ally != null:
				effect.ally = ally.duplicate(true)
