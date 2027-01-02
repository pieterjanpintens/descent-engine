class_name MissionDigest
extends RefCounted

## A mission as compact text for the mission assistant: stages, props, areas, variables and the logic that is wired already (as JSON, see
## MissionJson). Positions are the ones the editor's status bar shows. Never instantiated.


## `selected` = the ids of the pieces the author has selected ("this one").
static func describe(mission: MissionData, selected: Array[String] = []) -> String:
	var names: Dictionary = MissionJson.handles(mission)["names"]
	var lines: Array[String] = []
	lines.append("Mission \"%s\", %d to %d players. Texts are written in: %s." % [mission.mission_name, mission.min_players, mission.max_players, LText.write_language()])
	if mission.level_formula != "":
		lines.append("Level formula of its monsters: %s" % mission.level_formula)

	_section(lines, "STAGES", _stages(mission))
	_section(lines, "PROPS AND TOKENS (id, piece, name, position x, z)", mission.interactables.map(func(prop: InteractableEntry) -> String: return _prop(mission, prop, names)))
	_section(lines, "MONSTER SPAWN AREAS", mission.monster_spawns.map(func(area: MonsterSpawn) -> String: return _area(mission, area, area.cells)))
	_section(lines, "HIGHLIGHT AREAS", mission.highlight_areas.map(func(area: HighlightArea) -> String: return _area(mission, area, area.cells)))
	_section(lines, "HERO START SQUARES", mission.player_starts.map(func(start: PlayerStart) -> String: return _area(mission, start, start.cells)))
	_section(lines, "FLOOR TILES AND HAZARD CARDS", (mission.floor_placements + mission.underlay_placements).map(func(tile: TilePlacement) -> String: return _tile(mission, tile)))
	_section(lines, "VARIABLES", mission.custom_variables.map(func(variable: MissionVariable) -> String:
		return "%s: %s, starts at %s" % [variable.name, str(MissionVariable.Type.keys()[variable.type]).to_lower(), JSON.stringify(variable.default_value)]))
	_section(lines, "MONSTER GROUPS", mission.monster_groups.map(func(group: MonsterGroup) -> String: return _with_id(group, group.id, names)))
	_section(lines, "TRIGGERS", mission.triggers.map(func(trigger: MissionTrigger) -> String: return _with_id(trigger, trigger.id, names)))
	_section(lines, "OBJECTIVES (the first ones, then what follows them)", _objectives(mission, names))
	if not selected.is_empty():
		_section(lines, "SELECTED BY THE AUTHOR RIGHT NOW (\"this\", \"here\")", selected.map(func(id: String) -> String:
			return "%s %s" % [id, MissionWiring.piece_label(MissionWiring.find_piece(mission, id))]))
	return "\n".join(lines)


## The author's monster templates with their labels, for the assistant to choose from.
static func templates() -> String:
	var known: Array[String] = []
	for entry in MonsterArchetypeLibrary.overview():
		if entry["kind"] == MonsterArchetype.Kind.BASE:
			var labels: Array[String] = entry["labels"]
			known.append("%s%s" % [entry["key"], " (%s)" % ", ".join(labels) if not labels.is_empty() else ""])
	return "; ".join(known) if not known.is_empty() else "(none yet: the author has to make or import some with File > Monster Templates…)"


static func _section(lines: Array[String], title: String, entries: Array) -> void:
	lines.append("")
	lines.append("%s:%s" % [title, " none" if entries.is_empty() else ""])
	for entry: String in entries:
		lines.append("- " + entry)


static func _stages(mission: MissionData) -> Array[String]:
	var starting := mission.find_starting_group_ids()
	var found: Array[String] = []
	for group in mission.groups:
		var notes: Array[String] = []
		if group is MissionTable:
			notes.append("a Table")
		if starting.has(group.id):
			notes.append("the heroes start here, shown by itself")
		elif not group.visible:
			notes.append("hidden until a Show Stage effect")
		if group.parent_id != "":
			notes.append("inside %s" % group.parent_id)
		found.append("%s \"%s\"%s" % [group.id, group.reference_name, " (%s)" % ", ".join(notes) if not notes.is_empty() else ""])
	return found


static func _prop(mission: MissionData, prop: InteractableEntry, names: Dictionary) -> String:
	var at := FootprintRegistry.placed_game_position(prop.origin_cell, prop.footprint)
	var text := "%s %s%s at %s%s%s" % [prop.id, prop.mesh_item_name, " \"%s\"" % prop.reference_name if prop.reference_name != "" else "",
		_position(at.x, at.y, at.z), _where(mission, prop), "" if prop.visible else ", starts invisible"]
	if not bool(prop.props.get("interactible", true)):
		text += ", heroes cannot use it (interactible = false)"
	if prop.description != "":
		text += ", described as: %s" % MissionJson._shortened(prop.description)
	for action in prop.actions:
		text += "\n    action " + JSON.stringify(MissionJson.describe(action, names))
	return text


static func _area(mission: MissionData, node: OutlineNode, cells: Array[Vector3i]) -> String:
	var squares: Array[String] = []
	for cell in cells:
		squares.append(_position(cell.x - 1, cell.y, cell.z - 1))  # the file counts squares from 1, the status bar from 0
	return "%s%s%s, %d squares: %s" % [node.id, " \"%s\"" % node.reference_name if node.reference_name != "" else "", _where(mission, node),
		cells.size(), "; ".join(squares)]


static func _tile(mission: MissionData, tile: TilePlacement) -> String:
	var cells := tile.cells()
	var low := cells[0] if not cells.is_empty() else tile.origin_cell
	for cell in cells:
		low = Vector3i(mini(low.x, cell.x), low.y, mini(low.z, cell.z))
	var cpt := float(FootprintRegistry.CELLS_PER_TILE)
	return "%s %s%s at %s%s" % [tile.id, tile.mesh_item_name, " \"%s\"" % tile.reference_name if tile.reference_name != "" else "",
		_position(low.x / cpt, tile.origin_cell.y, low.z / cpt), _where(mission, tile)]


static func _objectives(mission: MissionData, names: Dictionary) -> Array[String]:
	var found: Array[String] = []
	for objective in MissionWiring.objectives_of(mission):
		var parents: Array[String] = []
		var bonus_of := ""
		for other in MissionWiring.objectives_of(mission):
			if other.children.has(objective):
				parents.append(other.id)
			if other.optional_objectives.has(objective):
				bonus_of = other.id
		var note := "first" if mission.objectives.has(objective) else "after %s" % ", ".join(parents)
		if bonus_of != "":
			note = "bonus goal of %s" % bonus_of
		elif objective.children.is_empty():
			note += ", ends the mission: %s" % ("WIN" if objective.outcome == MissionObjective.Outcome.WIN else "LOSE")
		found.append("%s (%s)" % [_with_id(objective, objective.id, names), note])
	return found


static func _with_id(resource: Resource, id: String, names: Dictionary) -> String:
	return "%s %s" % [id, JSON.stringify(MissionJson.describe(resource, names))]


static func _where(mission: MissionData, node: OutlineNode) -> String:
	for group in mission.groups:
		if group.id == node.parent_id:
			return " in \"%s\"" % group.reference_name
	return ""


static func _position(x: float, level: float, z: float) -> String:
	return "%s, %s%s" % [_number(x), _number(z), " on level %d" % int(level) if int(level) != 0 else ""]


static func _number(value: float) -> String:
	return str(int(value)) if value == floorf(value) else "%.1f" % value
