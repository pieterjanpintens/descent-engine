class_name MissionImport
extends RefCounted

## Copies pieces of another mission file into the mission being edited (File > "Import from mission…", MissionImportDialog) - made to get a
## deleted object back from an older backup, but any mission works. Pure data: run() changes `target` only; the caller repaints.
##
## Rules:
## - A piece the target already has (same id, same kind, same mesh and place / same cells) is left out silently - so a backup of the same
##   mission only adds what was deleted since. A stage (group) with the same id and name is MERGED: what is imported into it lands in the
##   target's own stage.
## - A piece keeps its id when the target does not use that id (a backup of the same mission: effects that point at it work again), else it
##   gets a new one and every reference among the imported pieces is rewritten (MacroWalker.map_strings).
## - A floor / hazard tile that would overlap a tile already there (or share its anchor) is skipped and reported (one piece per board cell).
##   Props may overlap (prop layers, see LayeredMap).
## - A piece whose stage is neither imported nor in the target goes into `fallback_parent` (the working group).
## - Variables and monster groups the imported pieces mention by name / id and the target lacks are copied along.


## Every outline node of a mission: stages first, then tiles, props and the drawn areas.
static func all_nodes(mission: MissionData) -> Array[OutlineNode]:
	var nodes: Array[OutlineNode] = []
	for list: Array in [mission.groups, mission.floor_placements, mission.underlay_placements, mission.interactables, mission.monster_spawns,
			mission.los_blockers, mission.player_starts, mission.highlight_areas]:
		for node: OutlineNode in list:
			nodes.append(node)
	return nodes


static func kind_of(node: OutlineNode) -> String:
	if node is MissionTable:
		return "Table"
	if node is MissionGroup:
		return "Stage"
	if node is TilePlacement:
		return "Floor tile" if (node as TilePlacement).layer == TilePlacement.Layer.FLOOR else "Hazard tile"
	if node is InteractableEntry:
		return "Prop"
	if node is MonsterSpawn:
		return "Monster spawn"
	if node is LosBlocker:
		return "LOS blocker"
	if node is PlayerStart:
		return "Player start"
	if node is HighlightArea:
		return "Highlight area"
	return "Piece"


## "chest - Prop at (4, 0, 2)" / "Lair - Stage" - for lists and reports.
static func label_of(node: OutlineNode) -> String:
	var name := node.reference_name
	var where := ""
	if node is InteractableEntry:
		var entry := node as InteractableEntry
		if name == "":
			name = entry.mesh_item_name
		where = " at " + FootprintRegistry.format_game_position(FootprintRegistry.placed_game_position(entry.origin_cell, entry.footprint))
	elif node is TilePlacement:
		var tile := node as TilePlacement
		if name == "":
			name = tile.mesh_item_name
		var offsets: Array[Vector3i] = []
		for cell in tile.cells():
			offsets.append(cell - tile.origin_cell)
		where = " at " + FootprintRegistry.format_game_position(FootprintRegistry.placed_game_position(tile.origin_cell, offsets))
	elif node is MissionGroup:
		if name == "":
			name = "(unnamed)"
	else:
		var cells: Array = node.get("cells")
		where = " (%d squares)" % cells.size()
	if name == "":
		return kind_of(node) + where
	return "%s - %s%s" % [name, kind_of(node), where]


## The target's node that is the same piece as `node` (same id and kind, same mesh / place or the same squares), or null.
static func matching_in(target: MissionData, node: OutlineNode) -> OutlineNode:
	if node.id == "":
		return null
	if node is MissionGroup:
		for group in target.groups:
			if group.id == node.id and group.reference_name == node.reference_name and (group is MissionTable) == (node is MissionTable):
				return group
		return null
	var other := target.find_node_by_id(node.id)
	if other == null or other.get_script() != node.get_script():
		return null
	if node is InteractableEntry or node is TilePlacement:
		if other.get("mesh_item_name") != node.get("mesh_item_name") or other.get("origin_cell") != node.get("origin_cell"):
			return null
		if node is TilePlacement and (other as TilePlacement).layer != (node as TilePlacement).layer:
			return null
		return other
	if other.get("cells") == node.get("cells"):
		return other
	return null


## `picked` ids plus everything under picked stages (any depth), in the source's own order.
static func collect(source: MissionData, picked: Array) -> Array[OutlineNode]:
	var wanted := {}
	for id in picked:
		if String(id) != "":
			wanted[String(id)] = true
	var nodes := all_nodes(source)
	var changed := true
	while changed:  # a child of a wanted stage is wanted too
		changed = false
		for node in nodes:
			if not wanted.has(node.id) and node.parent_id != "" and wanted.has(node.parent_id):
				wanted[node.id] = true
				changed = true
	var result: Array[OutlineNode] = []
	for node in nodes:
		if wanted.has(node.id):
			result.append(node)
	return result


## Copies the picked pieces of `source` into `target`. Returns {added: Array[OutlineNode] (the copies), skipped: Array[String] (why),
## variables: Array[String], monster_groups: Array[String]}.
static func run(target: MissionData, source: MissionData, picked: Array, fallback_parent: String = "") -> Dictionary:
	var skipped: Array[String] = []
	var remap := {}  # source id -> target id
	var to_add: Array[OutlineNode] = []
	for node in collect(source, picked):
		var same := matching_in(target, node)
		if same != null:
			if node is MissionGroup:
				remap[node.id] = same.id  # merge: children land in the target's stage
			continue
		to_add.append(node)

	# floor / hazard tiles: one piece per board cell
	var taken := {TilePlacement.Layer.FLOOR: {}, TilePlacement.Layer.UNDERLAY: {}}
	var anchors := {TilePlacement.Layer.FLOOR: {}, TilePlacement.Layer.UNDERLAY: {}}
	for cell in target.floor_occupied_cells:
		taken[TilePlacement.Layer.FLOOR][cell] = true
	for cell in target.underlay_occupied_cells:
		taken[TilePlacement.Layer.UNDERLAY][cell] = true
	for placement in target.floor_placements:
		anchors[TilePlacement.Layer.FLOOR][placement.origin_cell] = true
	for placement in target.underlay_placements:
		anchors[TilePlacement.Layer.UNDERLAY][placement.origin_cell] = true
	var kept: Array[OutlineNode] = []
	for node in to_add:
		if node is TilePlacement:
			var tile := node as TilePlacement
			var cells := tile.cells()
			var clash: bool = anchors[tile.layer].has(tile.origin_cell)
			if not tile.stacked and tile.layer == TilePlacement.Layer.FLOOR:  # hazard cards may overlap
				for cell in cells:
					if taken[tile.layer].has(cell):
						clash = true
						break
			if clash:
				skipped.append("%s: would overlap a tile that is already there." % label_of(tile))
				continue
			anchors[tile.layer][tile.origin_cell] = true
			if not tile.stacked:
				for cell in cells:
					taken[tile.layer][cell] = true
		kept.append(node)

	# ids: keep the old one when it is free
	var used := {}
	for node in all_nodes(target):
		used[node.id] = true
	for node in kept:
		if node.id != "" and not used.has(node.id):
			used[node.id] = true
			continue
		var fresh := target.allocate_object_id()
		while used.has(fresh):
			fresh = target.allocate_object_id()
		used[fresh] = true
		if node.id != "":
			remap[node.id] = fresh
		else:
			remap[node.get_instance_id()] = fresh  # no id to rewrite references to; only the node itself gets it

	var copies: Array[OutlineNode] = []
	var visit := func(text: String) -> String: return remap.get(text, text)
	for node in kept:
		var copy: OutlineNode = node.duplicate(true)
		MacroWalker.map_strings(copy, visit)
		if node.id == "":
			copy.id = remap[node.get_instance_id()]
		copies.append(copy)
		_bump_counter(target, copy.id)

	# a stage nobody brings along: the working group
	var group_ids := {}
	for group in target.groups:
		group_ids[group.id] = true
	for copy in copies:
		if copy is MissionGroup:
			group_ids[copy.id] = true
	for copy in copies:
		if copy.parent_id != "" and not group_ids.has(copy.parent_id):
			copy.parent_id = fallback_parent

	# allies the copies add (by name), also ones only another ally or a monster group leads to
	var texts: Array = []  # (untyped: allies join the nodes)
	texts.append_array(copies)
	var ally_by_name := {}
	for ally in source.allies:
		ally_by_name[ally.ally_name] = ally
	var looking := true
	while looking:
		looking = false
		var roots: Array = texts.duplicate()
		var groups_named := MacroWalker.count_texts(texts, source.monster_groups.reduce(func(ids: Dictionary, group: MonsterGroup): ids[group.id] = group; return ids, {}))
		for group in source.monster_groups:
			if groups_named.has(group.id):
				roots.append(group)
		for name: String in MacroWalker.count_texts(roots, ally_by_name):
			if MissionAllies.find(target, name) == null:
				var ally: Ally = (ally_by_name[name] as Ally).duplicate(true)
				target.allies.append(ally)
				texts.append(ally)
				looking = true

	# variables and monster groups mentioned by the copies
	var variables: Array[String] = []
	var var_names := {}
	for variable in source.custom_variables:
		var_names[variable.name] = variable
	var mentioned := MacroWalker.count_texts(texts, var_names)
	for name: String in mentioned:
		var present := false
		for variable in target.custom_variables:
			present = present or variable.name == name
		if not present:
			target.custom_variables.append((var_names[name] as MissionVariable).duplicate(true))
			variables.append(name)
	var monster_groups: Array[String] = []
	var group_by_id := {}
	for group in source.monster_groups:
		group_by_id[group.id] = group
	var group_remap := {}
	for id: String in MacroWalker.count_texts(texts, group_by_id):
		var group: MonsterGroup = group_by_id[id]
		var existing := target.find_monster_group(id)
		if existing != null and existing.group_name == group.group_name:
			continue  # the same group (a backup of this mission)
		var copy: MonsterGroup = group.duplicate(true)
		if existing != null:  # another group under the same id: the copy gets a new one
			copy.id = target.allocate_object_id()
			while target.find_monster_group(copy.id) != null or used.has(copy.id):
				copy.id = target.allocate_object_id()
			group_remap[id] = copy.id
		_bump_counter(target, copy.id)
		target.monster_groups.append(copy)
		monster_groups.append(group.group_name)
	if not group_remap.is_empty():
		var visit_groups := func(text: String) -> String: return group_remap.get(text, text)
		for copy in texts:
			MacroWalker.map_strings(copy, visit_groups)

	for copy in copies:
		if copy is MissionGroup:
			target.groups.append(copy)
		elif copy is TilePlacement:
			if (copy as TilePlacement).layer == TilePlacement.Layer.FLOOR:
				target.floor_placements.append(copy)
			else:
				target.underlay_placements.append(copy)
		elif copy is InteractableEntry:
			target.interactables.append(copy)
		elif copy is MonsterSpawn:
			target.monster_spawns.append(copy)
		elif copy is LosBlocker:
			target.los_blockers.append(copy)
		elif copy is PlayerStart:
			target.player_starts.append(copy)
		elif copy is HighlightArea:
			target.highlight_areas.append(copy)
	return {"added": copies, "skipped": skipped, "variables": variables, "monster_groups": monster_groups}


## A kept "obj_N" id must never be handed out again.
static func _bump_counter(target: MissionData, id: String) -> void:
	if id.begins_with("obj_") and id.substr(4).is_valid_int():
		target._next_object_id = maxi(target._next_object_id, int(id.substr(4)) + 1)
