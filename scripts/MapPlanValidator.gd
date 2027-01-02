class_name MapPlanValidator
extends RefCounted

## Checks a MAP PLAN - a plain description of a 3D map (floor tiles, hazards, props, where the heroes start and where monsters spawn) -
## against what the game can really hold: only meshes that exist, positions on the grid the pieces snap to, no two floor tiles in the same
## place, props standing on floor, floors above the ground resting on a pillar / stair / archway that reaches exactly that height, room for
## the figures (2 height units, the Centurion 6), the floor connected through stairs and ladders, no more copies of a physical piece than
## the box has. The fit rules are hard-coded in BuildRules (one table, also readable as text for an AI). It never touches a mission and uses
## no AI; it exists so that whatever produces a plan (later: an AI turning a description or a spoken story into a map) can be checked, and
## told exactly what is wrong, before anything is built. Experimental (branch experiment/ai-map-generation).
##
## THE PLAN (JSON-friendly, everything plain numbers/strings):
##   {
##     "pieces": [ {"mesh": "1a", "x": 0, "z": 0, "rotation": 0, "height": 0, "name": ""}, ... ],
##     "max_players": 4,                                                           (optional, 1-6, default 6: the most heroes that may play)
##     "player_start": [ {"x": 1, "z": 1, "height": 0}, ... ],                     (REQUIRED: one tile square for every hero up to max_players)
##     "spawns": [ {"x": 3, "z": 2, "height": 0, "creature": "figure"|"centaur"}, ... ]   (optional)
##   }
## - `mesh`: a name from the mesh library (floor tile faces "1a".."21b", hazards water/acid/lava/spikes, props gate/tree/tall/...).
## - `x`, `z`: the position in GAME UNITS, exactly what the Creator's status bar shows: the first tile square starts at 0, 0 and a piece's
##   position is the near (lowest x/z) corner of the cells it covers, so it does not change when the piece is rotated. Whole numbers for
##   everything except the pillars (tall / medium / mini), which also sit on half units (they stand where tile squares meet).
## - `rotation`: quarter turns 0..3 (90, 180, 270 degrees are accepted too).
## - `height`: height units (see BuildRules). For a floor tile or hazard the height of its walking surface; for any other piece the height of
##   the floor it stands on. Default 0 = ground.
## - `name`: optional reference name.
## - `player_start`: a hero's square (whole numbers). `spawns`: a monster's square; a "centaur" (Centurion) covers 2x2 squares and `x`, `z`
##   is the near corner of that 2x2 area.
##
## validate() returns {ok, errors, warnings, pieces, starts, spawns, usage, bounds, heights}; format_issues() / render_ascii() / render_stack()
## turn that into text.
##
## `options` (validate() only): {"require_start": bool (default true; false when the plan is one STAGE of a bigger mission, which needs
## no start squares of its own), "used": Dictionary (physical group -> copies the rest of the mission already uses, counted against the box)}.

const MAX_PIECES := 500
const MAX_COORDINATE := 64.0
const MAX_HEIGHT := 9
const MAX_NAME_LENGTH := 60
const MAX_CREATURES := 200
const MESH_LIBRARY_PATH := "res://descent-meshes.res"

static var _known_meshes: Dictionary = {}


## Every mesh name the game has (the shared mesh library's items). Loaded once.
static func known_meshes() -> Dictionary:
	if _known_meshes.is_empty():
		var library := load(MESH_LIBRARY_PATH) as MeshLibrary
		if library != null:
			for item_id in library.get_item_list():
				_known_meshes[library.get_item_name(item_id)] = true
		# the props that only exist in the library built from the game's own models (altar, statue...) are real pieces too
		var original := OriginalPropsLibrary.load_library() if OriginalPropsLibrary.is_available() else null
		if original != null:
			for item_id in original.get_item_list():
				_known_meshes[original.get_item_name(item_id)] = true
		for wall: String in WallPieces.PILLAR_OF:  # made from the pillars when a library is put to use
			if _known_meshes.has(WallPieces.PILLAR_OF[wall]):
				_known_meshes[wall] = true
	return _known_meshes


## Checks `plan` (a Dictionary, see the class doc). Never throws, whatever it is given.
## Returns {
##   "ok": bool                  - no errors (warnings don't count),
##   "errors": Array[Dictionary], "warnings": Array[Dictionary]   - each {severity, code, piece, message}; `piece` = index in plan["pieces"] or -1,
##   "pieces": Array[Dictionary] - the pieces that were readable, normalised: {index, mesh, layer, x, z, height, quarter_turns, name,
##                                 fine_origin (Vector3i), cells (Array[Vector3i], every fine cell it covers), support_cells, solid_cells, sight_cells},
##   "starts" / "spawns": Array[Dictionary] - the readable creature entries, {x, z, height, creature, squares},
##   "usage": Dictionary         - physical group -> copies used,
##   "bounds": Rect2i            - the area covered, in tile squares (empty plan: zero size),
##   "heights": Array[int]       - every height that holds a floor, ascending.
## }
static func validate(plan: Variant, options: Dictionary = {}) -> Dictionary:
	var result := {"ok": false, "errors": [], "warnings": [], "pieces": [], "starts": [], "spawns": [], "usage": {}, "bounds": Rect2i(), "heights": []}
	if typeof(plan) != TYPE_DICTIONARY:
		_add(result, "error", "bad_format", -1, "The plan must be an object with a \"pieces\" list.")
		return result
	var raw_pieces: Variant = plan.get("pieces", null)
	if typeof(raw_pieces) != TYPE_ARRAY:
		_add(result, "error", "bad_format", -1, "The plan needs a \"pieces\" list.")
		return result
	if raw_pieces.size() > MAX_PIECES:
		_add(result, "error", "too_many_pieces", -1, "The plan has %d pieces; the most allowed is %d." % [raw_pieces.size(), MAX_PIECES])
		return result
	if raw_pieces.is_empty():
		_add(result, "error", "empty", -1, "The plan has no pieces.")
		return result

	var pieces: Array[Dictionary] = []
	for index in raw_pieces.size():
		var piece := _read_piece(raw_pieces[index], index, result)
		if not piece.is_empty():
			pieces.append(piece)
	result["pieces"] = pieces

	var heroes := 6
	var players_value: Variant = plan.get("max_players", 6)
	if _is_number(players_value) and _is_multiple(float(players_value), 1.0) and int(players_value) >= 1 and int(players_value) <= 6:
		heroes = int(players_value)
	else:
		_add(result, "error", "bad_format", -1, "\"max_players\" must be a whole number from 1 to 6 (the most heroes that may play).")
	_run_checks(pieces, _creatures_from_plan(plan, result), heroes, result, options)
	return result


## The checks every map goes through, whether it came from a plan or from a loaded mission. `pieces` are normalised (see validate()) and
## carry a `label` the messages use; `creatures` = [{label, kind, creature}]; `heroes` = the most heroes that may play (max players).
static func _run_checks(pieces: Array[Dictionary], creatures: Array[Dictionary], heroes: int, result: Dictionary, options: Dictionary = {}) -> void:
	# a statue's lowest spaces (level 1) are walked on, not solid
	for piece in pieces:
		if piece["layer"] == "prop" and BuildRules.RAISED_SPACES.has(piece["mesh"]):
			var origin: Vector3i = piece["fine_origin"]
			var open: Dictionary = {}
			for square: Vector3i in BuildRules.raised_squares(piece["mesh"], Vector3i(origin.x, piece["height"], origin.z), piece["cells"]):
				if square.y == int(piece["height"]):
					open[Vector2i(square.x, square.z)] = true
			var solid: Array[Vector3i] = []
			for cell: Vector3i in piece["solid_cells"]:
				if not open.has(Vector2i(floori(float(cell.x) / FootprintRegistry.CELLS_PER_TILE), floori(float(cell.z) / FootprintRegistry.CELLS_PER_TILE))):
					solid.append(cell)
			piece["solid_cells"] = solid
	var floor_cells := _cells_of(pieces, "floor")
	# a platform / vault is its own floor (its top, the vault's room): fine cell -> index of the piece it belongs to
	var terrain: Dictionary = {}
	for piece in pieces:
		if piece["layer"] == "prop" and BuildRules.is_terrain_floor(piece["mesh"]):
			for key: Vector3i in BuildRules.terrain_floor_cells(piece["mesh"], piece["height"], piece["cells"]):
				terrain[key] = piece["index"]
	# underlays (hazard cards) are ground to stand on too: props and figures may be put on them (they do not join the walkable floor:
	# water under a bridge is not a separate area anyone has to reach)
	var ground := floor_cells.duplicate()
	ground.merge(_cells_of(pieces, "underlay"))
	_check_overlaps(pieces, result)
	_check_anchors(pieces, result)
	_check_pillar_corners(pieces, result)
	var standing := _check_props_on_floor(pieces, ground, result, terrain)
	for key: Vector3i in terrain:
		floor_cells[key] = true
		ground[key] = true
	var support := _support_map(pieces, standing)
	_check_floor_support(pieces, support, result)
	if options.get("require_start", true):
		_check_start_squares(creatures, heroes, result)
	_check_creatures(creatures, pieces, ground, result)
	_check_connected(pieces, floor_cells, standing, result)
	_check_limits(pieces, result, options.get("used", {}))
	_check_names(pieces, result)
	result["bounds"] = _bounds(pieces)
	var heights: Dictionary = {}
	for key: Vector3i in floor_cells:
		heights[key.y] = true
	var sorted_heights: Array = heights.keys()
	sorted_heights.sort()
	result["heights"] = sorted_heights
	result["ok"] = (result["errors"] as Array).is_empty()


# ---------------------------------------------------------------- a loaded mission

## Checks a MISSION (what the Creator has on screen) with the same rules as a plan: pieces are the placed floor tiles, hazards and props, their
## height is their level (origin_cell.y - one level is one height unit), the heroes' start squares and the monster spawn squares are the
## creatures (all as ordinary figures: which monster is spawned where is decided by effects). Everything counts, revealed or not. Messages
## name pieces the way the Creator shows them ("tree" at 3, 2 - their game position - plus their reference name when they have one), and each
## piece in the result carries its `node_id`, `fine_origin` and `layer`, so a list of problems can jump to what it is about.
## `mission_path` (optional) = the mission's file: a mission inside a campaign folder is checked together with what that campaign gives it / takes over.
static func validate_mission(mission: MissionData, mission_path: String = "") -> Dictionary:
	var result := {"ok": false, "errors": [], "warnings": [], "pieces": [], "starts": [], "spawns": [], "usage": {}, "bounds": Rect2i(), "heights": []}
	var pieces: Array[Dictionary] = []
	for placement in mission.floor_placements:
		_add_tile_piece(pieces, placement, "floor")
	for placement in mission.underlay_placements:
		_add_tile_piece(pieces, placement, "underlay")
	for entry in mission.interactables:
		var cells: Array[Vector3i] = []
		for offset in entry.footprint:
			cells.append(entry.origin_cell + Vector3i(offset.x, 0, offset.z))
		if cells.is_empty():
			continue
		var mesh := entry.mesh_item_name
		var support_cells: Array[Vector3i] = []
		if BuildRules.is_support(mesh):
			if mesh == "stair":
				support_cells = BuildRules.stair_high_end(entry.origin_cell, cells)
			elif BuildRules.TERRAIN_FLOORS.get(mesh, "") == "ring":
				support_cells = BuildRules.ring_cells(cells)  # the vault's wall tops
			else:
				support_cells = cells
		var piece := _mission_piece(pieces.size(), mesh, "prop", entry, cells)
		piece["support_cells"] = support_cells
		piece["solid_cells"] = BuildRules.solid_cells_from_footprint(mesh, cells)
		piece["sight_cells"] = BuildRules.sight_cells_from_footprint(mesh, cells)
		pieces.append(piece)
	result["pieces"] = pieces
	var creatures: Array[Dictionary] = []
	var number := 1
	mission.upgrade_legacy_starts()
	for start_area in mission.player_starts:
		for cell in start_area.cells:
			var start := _mission_creature("Player start %d" % number, "start", cell)
			start["table"] = mission.table_of(start_area)
			creatures.append(start)
			number += 1
	number = 1
	for spawn in mission.monster_spawns:
		var name_text: String = spawn.reference_name if spawn.reference_name != "" else "Monster spawn %d" % number
		var tile := 1
		for cell in spawn.cells:
			var spawn_creature := _mission_creature("%s, tile %d" % [name_text, tile], "spawn", cell)
			spawn_creature["table"] = mission.table_of(spawn)
			creatures.append(spawn_creature)
			tile += 1
		number += 1
	for piece in pieces:  # which Table each piece and creature belongs to (the checks run per Table: only one is on the physical table at a time)
		piece["table"] = mission.table_of(mission.find_node_by_id(str(piece["node_id"])))
	for creature in creatures:
		creature["table"] = str(creature.get("table", ""))
	_run_checks_per_table(mission, pieces, creatures, result)
	_check_objectives(mission, result)
	_check_spawn_targets(mission, result)
	_check_blank_conditions(mission, result)
	_check_encounters(mission, result)
	_check_highlight_targets(mission, result)
	_check_floor_moves(mission, result)
	_check_allies(mission, result)
	_check_object_moves(mission, result)
	_check_macros(mission, result)
	_check_table_targets(mission, result)
	_check_start_visibility(mission, result)
	_check_start_table(mission, result)
	MissionLogicCheck.run(mission, result, mission_path)  # conditions that can never be true, stages nothing reveals, ... (the mission's logic)
	result["ok"] = (result["errors"] as Array).is_empty()
	return result


## A mission with extra Tables is checked one Table at a time (each is set up on its own, with its own box of pieces, start squares and walkable
## floor), the messages say which Table they are about; a mission with only the main table goes through the checks exactly as before.
static func _run_checks_per_table(mission: MissionData, pieces: Array[Dictionary], creatures: Array[Dictionary], result: Dictionary) -> void:
	var table_ids: Array[String] = [""]
	for table in mission.tables():
		table_ids.append(table.id)
	var heroes := maxi(mission.max_players, 1)
	if table_ids.size() == 1:
		_run_checks(pieces, creatures, heroes, result)
		return
	var cells_by_table: Dictionary = {}
	for table_id in table_ids:
		var table_pieces: Array[Dictionary] = []
		var table_creatures: Array[Dictionary] = []
		for piece in pieces:
			if str(piece["table"]) == table_id:
				table_pieces.append(piece)
		for creature in creatures:
			if str(creature["table"]) == table_id:
				table_creatures.append(creature)
		var table_name := "the main table" if table_id == "" else "Table \"%s\"" % _table_name(mission, table_id)
		var sub := {"ok": false, "errors": [], "warnings": [], "pieces": [], "starts": [], "spawns": [], "usage": {}, "bounds": Rect2i(), "heights": []}
		if table_pieces.is_empty() and table_creatures.is_empty():
			if table_id != "":
				_add(result, "warning", "empty_table", -1, "%s is empty: add stages, pieces and start squares to it." % table_name.capitalize())
			continue
		_run_checks(table_pieces, table_creatures, heroes, sub)
		for kind in ["errors", "warnings"]:
			for issue: Dictionary in sub[kind]:
				issue["message"] = "[%s] %s" % [table_name, issue["message"]]
				(result[kind] as Array).append(issue)
		var footprint: Dictionary = {}
		for piece in table_pieces:
			if piece["layer"] == "floor":
				for cell: Vector3i in piece["cells"]:
					footprint[Vector2i(cell.x, cell.z)] = true
		cells_by_table[table_id] = footprint
	var drawn: Array = cells_by_table.keys()
	for a in drawn.size():
		for b in range(a + 1, drawn.size()):
			var overlap := false
			for square: Vector2i in cells_by_table[drawn[a]]:
				if (cells_by_table[drawn[b]] as Dictionary).has(square):
					overlap = true
					break
			if overlap:
				var one := "the main table" if drawn[a] == "" else "Table \"%s\"" % _table_name(mission, drawn[a])
				var two := "the main table" if drawn[b] == "" else "Table \"%s\"" % _table_name(mission, drawn[b])
				_add(result, "error", "tables_overlap", -1, "%s and %s are drawn on the same squares of the editor. Tables must not overlap: move one of them (select its stage and use the arrow keys)." % [one.capitalize(), two])
	result["bounds"] = _bounds(pieces)
	var heights: Dictionary = {}
	for piece in pieces:
		heights[int(piece["height"])] = true
	var sorted_heights: Array = heights.keys()
	sorted_heights.sort()
	result["heights"] = sorted_heights
	result["ok"] = (result["errors"] as Array).is_empty()


static func _table_name(mission: MissionData, table_id: String) -> String:
	var table := mission.find_table(table_id)
	return table.reference_name if table != null and table.reference_name != "" else "(unnamed table)"


## A Switch Table effect needs a Table that exists (the main table or one of the extra ones).
## A player start in a stage that is not visible (its own Visible box or the stage's, or a stage above it, is off) is an error: the heroes would
## start in a part of the map that is not set up.
static func _check_start_visibility(mission: MissionData, result: Dictionary) -> void:
	var number := 1
	for start in mission.player_starts:
		var hidden_in := ""
		var hidden := not start.visible
		if hidden:
			hidden_in = "its own Visible box is off"
		var walk := start.parent_id
		var guard := mission.groups.size() + 1
		while walk != "" and guard > 0:
			var group: MissionGroup = mission._find_group(walk)
			if group == null:
				break
			if not group.visible and not hidden:
				hidden = true
				hidden_in = "the stage \"%s\" it is in is not visible" % (group.reference_name if group.reference_name != "" else "(unnamed)")
			walk = group.parent_id
			guard -= 1
		if hidden and not start.cells.is_empty():
			var label: String = start.reference_name if start.reference_name != "" else "Player start area %d" % number
			_add(result, "error", "start_not_visible", -1, "%s has hero start squares, but %s. Make the stage visible, or move the start into a visible stage." % [label, hidden_in])
		number += 1


## The Table the mission starts on must have floor (otherwise the Player shows nothing at the start).
static func _check_start_table(mission: MissionData, result: Dictionary) -> void:
	if mission.tables().is_empty():
		return
	var start_id := mission.initial_table_id()
	for placement in mission.floor_placements:
		if mission.table_of(placement) == start_id:
			return
	var name_text := "the main table" if start_id == "" else "Table \"%s\"" % _table_name(mission, start_id)
	_add(result, "error", "start_table_empty", -1, "The mission starts on %s, but it has no floor, so nothing would be shown. Right-click the Table you want to begin on and choose \"Start the mission here\"." % name_text)


static func _check_table_targets(mission: MissionData, result: Dictionary) -> void:
	for effect in mission.all_effects():
		if effect.type != Effect.Type.SWITCH_TABLE:
			continue
		if effect.target_group_id == "":
			_add(result, "error", "no_table", -1, "A Switch Table effect has no table chosen. Open the effect and pick the table to switch to.")
		elif effect.target_group_id != Effect.MAIN_TABLE and mission.find_table(effect.target_group_id) == null:
			_add(result, "error", "missing_table", -1, "A Switch Table effect points at a table that no longer exists (deleted?). Open the effect and pick another table.")


## A macro record whose macro this editor does not know (a mission from a newer version), or one applied to something it does not fit.
## Only warnings: what a macro generated is ordinary data and works either way.
static func _check_macros(mission: MissionData, result: Dictionary) -> void:
	var nodes: Array[OutlineNode] = []
	nodes.append_array(mission.interactables)
	nodes.append_array(mission.groups)
	nodes.append_array(mission.monster_spawns)
	for node in nodes:
		for applied in node.macros:
			var macro := MacroEngine.macro_for(mission, applied)
			var name := node.reference_name if node.reference_name != "" else (node as InteractableEntry).mesh_item_name if node is InteractableEntry else "a spawn area" if node is MonsterSpawn else "a stage"
			if macro == null:
				_add(result, "warning", "unknown_macro", -1, "'%s' has a macro ('%s') that this editor does not know. What it generated still works as normal data." % [name, applied.macro_id])
			elif not macro.fits(node):
				_add(result, "warning", "macro_misfit", -1, "The macro '%s' on '%s' does not fit this object (it was changed into something else?). What it generated still works; remove the macro record or regenerate on a fitting object." % [macro.title(), name])


## A Highlight Area effect needs a highlight area that exists and has squares, else it lights up nothing.
static func _check_highlight_targets(mission: MissionData, result: Dictionary) -> void:
	var areas := {}
	for area in mission.highlight_areas:
		areas[area.id] = area
	for effect in mission.all_effects():
		if effect.type != Effect.Type.HIGHLIGHT_AREA:
			continue
		if effect.target_object_id == "":
			_add(result, "error", "no_highlight_area", -1, "A Highlight Area effect has no area chosen, so it lights up nothing. Open the effect and pick one (draw areas with the Palette's Misc tab).")
		elif not areas.has(effect.target_object_id):
			_add(result, "error", "missing_highlight_area", -1, "A Highlight Area effect points at an area that no longer exists (deleted?), so it lights up nothing. Open the effect and pick another.")
		elif (areas[effect.target_object_id] as HighlightArea).cells.is_empty():
			_add(result, "warning", "empty_highlight_area", -1, "A Highlight Area effect points at an area with no squares drawn yet, so it lights up nothing.")


## Allied characters (Ally): what an Add / Change / Remove Ally effect needs to work.
static func _check_allies(mission: MissionData, result: Dictionary) -> void:
	var added: Dictionary = {}  # name -> true
	var interacts := false
	var effects := mission.all_effects()
	for effect in effects:
		if effect.type == Effect.Type.ADD_ALLY:
			added[effect.ally_name] = true
		var settings := MissionAllies.of(mission, effect)
		if effect.type in [Effect.Type.ADD_ALLY, Effect.Type.CHANGE_ALLY] and settings != null and settings.can_interact:
			interacts = true
	for effect in effects:
		if not effect.type in [Effect.Type.ADD_ALLY, Effect.Type.CHANGE_ALLY, Effect.Type.REMOVE_ALLY]:
			continue
		var adding := effect.type == Effect.Type.ADD_ALLY
		var who := "'%s'" % effect.ally_name
		if effect.ally_name.strip_edges() == "":
			_add(result, "error", "ally_no_name", -1, "%s effect has no name. The name is how the other ally effects find the character." % ("An Add Ally" if adding else "A Change Ally or Remove Ally"))
			continue
		if adding and HeroCatalog.HERO_NAMES.has(effect.ally_name):
			_add(result, "error", "ally_hero_name", -1, "The ally %s has the name of a hero. Give it another name." % who)
		if not adding and not added.has(effect.ally_name):
			_add(result, "error", "unknown_ally", -1, "An effect changes or removes the ally %s, but no Add Ally effect has that name." % who)
		if effect.type == Effect.Type.REMOVE_ALLY:
			continue
		var ally := MissionAllies.of(mission, effect)
		if ally == null:
			_add(result, "error", "ally_empty", -1, "The ally effect for %s has no settings yet. Open the effect and fill them in." % who)
			continue
		if adding:
			var area := mission.find_node_by_id(effect.target_object_id) as HighlightArea
			if effect.target_object_id != Effect.SELF_ID and area == null:
				_add(result, "error", "ally_no_area", -1, "The ally %s has no place to appear. Draw a Highlight Area (Palette, Misc tab) and choose it in the Add Ally effect." % who)
			elif area != null and area.cells.is_empty():
				_add(result, "warning", "ally_empty_area", -1, "The ally %s appears at a highlight area with no squares drawn yet." % who)
		elif ally.changes.is_empty():
			_add(result, "warning", "ally_no_change", -1, "The Change Ally effect for %s changes nothing." % who)
		if (adding or ally.changes.has(Ally.MOVE)) and ally.can_move and ally.move_points <= 0:
			_add(result, "error", "ally_no_speed", -1, "The ally %s may move but has no movement points." % who)
		if (adding or ally.changes.has(Ally.ATTACK)) and ally.can_attack and ally.attack_dice.is_empty():
			_add(result, "error", "ally_no_attack_dice", -1, "The ally %s may attack but has no attack dice." % who)
		if (adding or ally.changes.has(Ally.TARGET)) and ally.targeting != Ally.Targeting.NEVER:
			if ally.defense_dice.is_empty():
				_add(result, "error", "ally_no_defense_dice", -1, "Monsters can attack the ally %s, but it has no defense dice." % who)
			if ally.health <= 0:
				_add(result, "error", "ally_no_health", -1, "Monsters can attack the ally %s, but it has no health." % who)
			if MissionAllies.defeat_effects(mission, effect).is_empty() and (adding or not _ally_has_defeat(mission, effects, effect.ally_name)):
				_add(result, "error", "ally_no_defeat", -1, "Monsters can attack the ally %s, but nothing happens when it is defeated. Add a defeat effect (for example Remove Ally)." % who)
	for stored in mission.allies:
		if not added.has(stored.ally_name):
			_add(result, "warning", "unused_ally", -1, "No Add Ally effect adds the ally '%s'. Delete it in Mission > Allies… when you do not need it." % stored.ally_name)
	if interacts:
		for entry in mission.interactables:
			for action in entry.actions:
				if action.allies:
					return
		_add(result, "warning", "ally_nothing_to_do", -1, "An ally may interact, but no action of any object allows allies. Tick 'Allies may do this too' on an action.")


static func _ally_has_defeat(mission: MissionData, effects: Array[Effect], ally_name: String) -> bool:
	for effect in effects:
		if effect.type in [Effect.Type.ADD_ALLY, Effect.Type.CHANGE_ALLY] and effect.ally_name == ally_name:
			if not MissionAllies.defeat_effects(mission, effect).is_empty():
				return true
	return false


## A Move Floor Tile effect needs a floor tile that exists and an offset, else nothing moves.
static func _check_floor_moves(mission: MissionData, result: Dictionary) -> void:
	var tiles := {}
	for placement in mission.floor_placements:
		tiles[placement.id] = placement
	for effect in mission.all_effects():
		if effect.type != Effect.Type.MOVE_FLOOR_TILE:
			continue
		if effect.target_object_id == "":
			_add(result, "error", "no_floor_tile", -1, "A Move Floor Tile effect has no floor tile chosen, so nothing moves. Open the effect and pick one.")
		elif not tiles.has(effect.target_object_id):
			_add(result, "error", "missing_floor_tile", -1, "A Move Floor Tile effect points at a floor tile that no longer exists (deleted?), so nothing moves. Open the effect and pick another.")
		elif effect.move_offset == Vector3i.ZERO:
			_add(result, "warning", "floor_move_zero", -1, "A Move Floor Tile effect moves its tile by 0, so nothing moves.")
		else:
			var problem := _floor_move_problem(mission, tiles[effect.target_object_id], effect.move_offset)
			if problem != "":
				_add(result, "warning", "floor_move_blocked", -1, problem)


## A Move Object By effect needs a piece that exists and an offset, else nothing moves.
static func _check_object_moves(mission: MissionData, result: Dictionary) -> void:
	for effect in mission.all_effects():
		if effect.type == Effect.Type.MOVE_MONSTERS and not effect.monster_move_absolute and effect.move_offset == Vector3i.ZERO:
			_add(result, "warning", "monster_move_zero", -1, "A Move Monsters effect moves its monsters by 0, so nothing moves.")
		if effect.type != Effect.Type.MOVE_OBJECT_BY:
			continue
		if effect.target_object_id == "":
			_add(result, "error", "no_move_object", -1, "A Move Object By effect has no object chosen, so nothing moves. Open the effect and pick one.")
		elif effect.target_object_id != Effect.SELF_ID and mission.find_node_by_id(effect.target_object_id) == null:
			_add(result, "error", "missing_move_object", -1, "A Move Object By effect points at an object that no longer exists (deleted?), so nothing moves. Open the effect and pick another.")
		elif effect.move_offset == Vector3i.ZERO:
			_add(result, "warning", "object_move_zero", -1, "A Move Object By effect moves its object by 0, so nothing moves.")


## What a Move Floor Tile effect would run into when its tile stands where it is drawn ("" = nothing).
static func _floor_move_problem(mission: MissionData, tile: TilePlacement, offset: Vector3i) -> String:
	var cpt := FootprintRegistry.CELLS_PER_TILE
	var fine_offset := Vector3i(offset.x * cpt, offset.y, offset.z * cpt)
	var cells := {}
	for cell in tile.cells():
		cells[cell + fine_offset] = true
	var title := tile.reference_name if tile.reference_name != "" else tile.mesh_item_name
	for other in mission.floor_placements:
		if other == tile:
			continue
		var other_title := other.reference_name if other.reference_name != "" else other.mesh_item_name
		if other.origin_cell == tile.origin_cell + fine_offset:
			return "A Move Floor Tile effect would put \"%s\" exactly on the anchor point of \"%s\" (a limit of the board grid), so it would not move. Move or turn one of them." % [title, other_title]
		if tile.stacked or other.stacked:
			continue
		for cell in other.cells():
			if cells.has(cell):
				return "A Move Floor Tile effect would move \"%s\" onto \"%s\", so it would not move. Tick \"Can lie on top of other tiles\" on the moving tile if it is a lift that ends on top of the other." % [title, other_title]
	return ""


## A condition with no variable chosen (what "Add condition" creates) can never hold, so whatever it guards - an action, a trigger, an
## effect, an objective - silently never happens. Every place a condition can hang is listed here, with a name for the message.
## An Encounter effect needs a story, and an answer's "go to step" must point at a step that still exists.
static func _check_encounters(mission: MissionData, result: Dictionary) -> void:
	for effect in mission.all_effects():
		if effect.type != Effect.Type.ENCOUNTER:
			continue
		var name := "\"%s\"" % effect.encounter_title if effect.encounter_title != "" else "(untitled)"
		if effect.encounter_steps.is_empty():
			_add(result, "warning", "empty_encounter", -1, "The encounter %s has no steps, so nothing is shown. Open it with \"Edit story…\" and add a step." % name)
			continue
		var ids := {}
		for step in effect.encounter_steps:
			ids[step.id] = true
		for step in effect.encounter_steps:
			for answer in step.answers:
				if answer.goto_step_id != "" and not answer.ends_narrative and not ids.has(answer.goto_step_id):
					_add(result, "warning", "broken_encounter_goto", -1, "An answer in the encounter %s goes to a step that no longer exists; it continues with the next step instead." % name)


static func _check_blank_conditions(mission: MissionData, result: Dictionary) -> void:
	var piece_of: Dictionary = {}  # InteractableEntry id -> index in result["pieces"], so the problem can jump to the prop
	var pieces: Array = result["pieces"]
	for index in pieces.size():
		piece_of[str(pieces[index].get("node_id", ""))] = index
	for card in mission.overlord_cards:
		_flag_blank(result, card.conditions, "The overlord card \"%s\"" % card.label(), -1)
	var trigger_number := 1
	for trigger in mission.triggers:
		_flag_blank(result, trigger.conditions, "Trigger %d" % trigger_number, -1)
		trigger_number += 1
	for entry in mission.interactables:
		var prop_name: String = entry.reference_name if entry.reference_name != "" else entry.mesh_item_name
		for action in entry.actions:
			var label := "The action \"%s\" of \"%s\"" % [action.action_name if action.action_name != "" else action.action_id, prop_name]
			_flag_blank(result, action.conditions, label, int(piece_of.get(entry.id, -1)))
	var visited: Dictionary = {}
	var queue: Array[MissionObjective] = mission.objectives.duplicate()
	while not queue.is_empty():
		var node: MissionObjective = queue.pop_front()
		if visited.has(node):
			continue
		visited[node] = true
		_flag_blank(result, node.conditions, "The objective %s" % _objective_label(node), -1)
		_flag_blank(result, node.appear_conditions, "The optional objective %s (appears only when)" % _objective_label(node), -1)
		queue.append_array(node.children)
		queue.append_array(node.optional_objectives)
	for effect in mission.all_effects():
		var what := "An effect" if effect.type == Effect.Type.SET_VARIABLE else "An effect (%s)" % Effect.Type.keys()[effect.type].capitalize().replace("_", " ")
		_flag_blank(result, effect.conditions, what, -1)
		_flag_blank(result, effect.branch_conditions, what, -1)
		for step in effect.encounter_steps:
			_flag_blank(result, step.conditions, what + " (a step)", -1)
			for answer in step.answers:
				_flag_blank(result, answer.conditions, what + " (an answer)", -1)
	for template in mission.collect_monster_templates():
		_flag_blank(result, template.conditions, "The spawn conditions of monster \"%s\"" % template.full_name(), -1)
		for trigger in template.health_triggers:
			var entry := "\"When its health drops\" (%s) of monster \"%s\"" % [trigger.label(), template.full_name()]
			_flag_blank(result, trigger.conditions, entry, -1)
			if trigger.effects.is_empty():
				_add(result, "warning", "empty_health_trigger", -1, "%s has no effects, so nothing happens." % entry)


static func _flag_blank(result: Dictionary, conditions: Array, label: String, piece: int) -> void:
	for condition: Condition in conditions:
		if condition.variable_name == "":
			_add(result, "warning", "blank_condition", piece, "%s has a condition with no variable chosen. It can never be true, so what it guards never happens. Open it and pick a variable, or remove the condition." % label)
			return  # one message per list is enough


## A Spawn Monsters effect needs a monster spawn area that exists (deleting an area leaves the effects that used it pointing at nothing, so
## they would spawn nothing), and so does a Wake Monsters effect that names one (no area = wake every unaware monster, which is fine).
static func _check_spawn_targets(mission: MissionData, result: Dictionary) -> void:
	var areas := {}
	for spawn in mission.monster_spawns:
		areas[spawn.id] = true
	for effect in mission.all_effects():
		if effect.type == Effect.Type.SPAWN_MONSTERS or effect.type == Effect.Type.SPAWN_RANDOM_MONSTERS:
			if effect.target_object_id == "":
				_add(result, "error", "no_spawn_area", -1, "A Spawn Monsters effect has no monster spawn area chosen, so it spawns nothing. Open the effect and pick an area.")
			elif not areas.has(effect.target_object_id) and effect.target_object_id != Effect.SELF_ID:
				_add(result, "error", "missing_spawn_area", -1, "A Spawn Monsters effect points at a monster spawn area that no longer exists (deleted?), so it spawns nothing. Open the effect and pick another area.")
		elif effect.type == Effect.Type.WAKE_MONSTERS and effect.target_object_id != "" and not areas.has(effect.target_object_id):
			_add(result, "error", "missing_spawn_area", -1, "A Wake Monsters effect points at a monster spawn area that no longer exists (deleted?), so it wakes nothing. Open the effect and pick another area.")


## A mission has to be winnable: at least one objective, and some branch must END in an objective whose outcome is Win (the game only ends
## through a leaf). A win that nothing gates (no conditions all the way from a root) is reached at once; a condition on a variable that was
## never declared can never be true, so the objective behind it can never be reached.
static func _check_objectives(mission: MissionData, result: Dictionary) -> void:
	if mission.objectives.is_empty():
		_add(result, "error", "no_win_condition", -1, "The mission has no win condition: add an objective (Objectives...) - the game can only be won through an objective at the end of a branch whose outcome is Win.")
		return
	var nodes: Array[MissionObjective] = []
	var seen: Dictionary = {}
	var queue: Array[MissionObjective] = mission.objectives.duplicate()
	while not queue.is_empty():
		var node: MissionObjective = queue.pop_front()
		if seen.has(node):
			continue
		seen[node] = true
		nodes.append(node)
		queue.append_array(node.children)
		queue.append_array(node.optional_objectives)
	var wins: Array[MissionObjective] = []
	for node in nodes:
		if node.children.is_empty() and node.outcome == MissionObjective.Outcome.WIN and not _is_optional(mission, node):
			wins.append(node)
	if wins.is_empty():
		_add(result, "error", "no_win_condition", -1, "The mission can't be won: there are objectives, but no branch ends in an objective whose outcome is Win (the last objective of a branch decides the outcome).")
	else:
		# reached at once: a chain of objectives without conditions starting at a root
		var instant: Dictionary = {}
		var walk: Array[MissionObjective] = mission.objectives.duplicate()
		while not walk.is_empty():
			var node: MissionObjective = walk.pop_front()
			if instant.has(node) or not node.conditions.is_empty():
				continue
			instant[node] = true
			walk.append_array(node.children)
		for node in wins:
			if instant.has(node):
				_add(result, "warning", "win_at_once", -1, "The win objective %s has no conditions anywhere on the way to it, so the mission is won as soon as it starts." % _objective_label(node))
	var declared: Dictionary = {}
	for key in MissionRuntime.BUILTIN_TYPES:
		declared[key] = true
	declared.merge(MonsterLabels.count_variables(mission))
	for variable in mission.custom_variables:
		declared[variable.name] = true
	for node in nodes:
		for condition in node.conditions:
			if not declared.has(condition.variable_name):
				_add(result, "error", "undeclared_variable", -1, "The objective %s checks the variable \"%s\", which is not declared (Variables...), so it can never be true." % [_objective_label(node), condition.variable_name])


static func _is_optional(mission: MissionData, node: MissionObjective) -> bool:
	var queue: Array[MissionObjective] = mission.objectives.duplicate()
	var seen: Dictionary = {}
	while not queue.is_empty():
		var current: MissionObjective = queue.pop_front()
		if seen.has(current):
			continue
		seen[current] = true
		if current.optional_objectives.has(node):
			return true
		queue.append_array(current.children)
	return false


static func _objective_label(node: MissionObjective) -> String:
	var text := node.description.strip_edges()
	if text == "":
		return "(no description)"
	return "\"%s\"" % (text if text.length() <= 48 else text.substr(0, 45) + "...")


static func _add_tile_piece(pieces: Array[Dictionary], placement: TilePlacement, layer: String) -> void:
	var cells := placement.cells()
	if cells.is_empty():
		return
	var piece := _mission_piece(pieces.size(), placement.mesh_item_name, layer, placement, cells)
	piece["support_cells"] = [] as Array[Vector3i]
	piece["solid_cells"] = [] as Array[Vector3i]
	piece["sight_cells"] = [] as Array[Vector3i]
	piece["stacked"] = layer == "floor" and placement.stacked
	pieces.append(piece)


## A piece the way the validator wants it, from a placed node (a TilePlacement or an InteractableEntry) and its absolute fine cells.
static func _mission_piece(index: int, mesh: String, layer: String, node: OutlineNode, cells: Array[Vector3i]) -> Dictionary:
	var low := Vector2i(cells[0].x, cells[0].z)
	for cell in cells:
		low = Vector2i(mini(low.x, cell.x), mini(low.y, cell.z))
	var cpt := FootprintRegistry.CELLS_PER_TILE
	var origin: Vector3i = node.get("origin_cell")
	var piece := {
		"index": index, "mesh": mesh, "layer": layer, "mission": true,
		"x": float(low.x) / cpt, "z": float(low.y) / cpt, "height": origin.y, "quarter_turns": 0, "name": node.reference_name,
		"fine_origin": origin, "cells": cells, "node_id": node.id,
	}
	var where := "%s, %s" % [_num(piece["x"]), _num(piece["z"])]
	if origin.y > 0:
		where += ", height %d" % origin.y
	var title := "\"%s\" at %s" % [mesh, where]
	piece["label"] = ("\"%s\" (%s)" % [node.reference_name, title]) if node.reference_name != "" else title
	return piece


## A creature on a spawn cell: those are 1-based tile squares at a level (see MissionData.player_spawn_cells), the validator wants 0-based.
static func _mission_creature(label: String, kind: String, cell: Vector3i) -> Dictionary:
	return {"label": label, "kind": kind, "creature": {
		"x": cell.x - 1, "z": cell.z - 1, "height": cell.y, "creature": "figure",
		"squares": 1, "need": BuildRules.FIGURE_HEIGHT,
	}}


## True for a piece that came from a mission (its label is already the short form; used to lower-case the second piece in a sentence).
static func _mission_labels(piece: Dictionary) -> bool:
	return piece.has("mission")


# ---------------------------------------------------------------- reading one piece

## Turns one entry of the plan into a normalised piece, or an empty Dictionary (with the errors added) when it can't be used.
static func _read_piece(entry: Variant, index: int, result: Dictionary) -> Dictionary:
	if typeof(entry) != TYPE_DICTIONARY:
		_add(result, "error", "bad_format", index, "Piece %d is not an object." % index)
		return {}
	var mesh_value: Variant = entry.get("mesh", null)
	if typeof(mesh_value) != TYPE_STRING or str(mesh_value) == "":
		_add(result, "error", "bad_format", index, "Piece %d has no \"mesh\" name." % index)
		return {}
	var mesh := str(mesh_value)
	if not known_meshes().has(mesh):
		_add(result, "error", "unknown_mesh", index, "Piece %d: there is no piece called \"%s\"." % [index, mesh])
		return {}
	var x: Variant = entry.get("x", null)
	var z: Variant = entry.get("z", null)
	if not _is_number(x) or not _is_number(z):
		_add(result, "error", "bad_position", index, "Piece %d (\"%s\") needs numeric \"x\" and \"z\"." % [index, mesh])
		return {}
	var fx := float(x)
	var fz := float(z)
	if absf(fx) > MAX_COORDINATE or absf(fz) > MAX_COORDINATE:
		_add(result, "error", "out_of_range", index, "Piece %d (\"%s\"): position %s, %s is outside -%d..%d." % [index, mesh, String.num(fx), String.num(fz), MAX_COORDINATE, MAX_COORDINATE])
		return {}
	# whole numbers, except the pillars: they stand where four squares meet, so their position (the near corner of what they cover)
	# always ends in .5
	var pillar := FootprintRegistry.allows_fine_placement(mesh)
	var ok_x := _is_multiple(fx - 0.5, 1.0) if pillar else _is_multiple(fx, 1.0)
	var ok_z := _is_multiple(fz - 0.5, 1.0) if pillar else _is_multiple(fz, 1.0)
	if not ok_x or not ok_z:
		_add(result, "error", "bad_position", index, "Piece %d (\"%s\"): position %s, %s must be %s." % [index, mesh, String.num(fx), String.num(fz), "a whole number plus 0.5 (pillars stand where four squares meet)" if pillar else "a whole number"])
		return {}
	var turns := _quarter_turns(entry.get("rotation", 0))
	if turns == -1:
		_add(result, "error", "bad_rotation", index, "Piece %d (\"%s\"): rotation must be 0-3 quarter turns (or 0, 90, 180, 270 degrees)." % [index, mesh])
		return {}
	if entry.has("level"):
		_add(result, "error", "bad_height", index, "Piece %d (\"%s\"): there is no \"level\" any more - use \"height\" in height units." % [index, mesh])
		return {}
	var height := _read_height(entry.get("height", 0))
	if height == -1:
		_add(result, "error", "bad_height", index, "Piece %d (\"%s\"): height must be a whole number from 0 to %d." % [index, mesh, MAX_HEIGHT])
		return {}
	var name_value: Variant = entry.get("name", "")
	var piece_name := str(name_value) if typeof(name_value) == TYPE_STRING else ""
	if piece_name.length() > MAX_NAME_LENGTH:
		_add(result, "error", "bad_format", index, "Piece %d (\"%s\"): the name is longer than %d characters." % [index, mesh, MAX_NAME_LENGTH])
		return {}

	# Exactly the occupancy the Creator/LayeredMap stores: rotate the expanded footprint, anchored by its near corner at the position.
	var basis := Basis(Vector3.UP, deg_to_rad(90.0 * turns))
	var footprint := FootprintRegistry.rotate_footprint(FootprintRegistry.get_footprint(mesh), basis)
	var min_x: int = footprint[0].x
	var min_z: int = footprint[0].z
	for offset in footprint:
		min_x = mini(min_x, offset.x)
		min_z = mini(min_z, offset.z)
	var cpt := FootprintRegistry.CELLS_PER_TILE
	var origin := Vector3i(roundi(fx * cpt) - min_x, height, roundi(fz * cpt) - min_z)
	var cells: Array[Vector3i] = []
	for offset in footprint:
		cells.append(origin + Vector3i(offset.x, 0, offset.z))
	var support_cells: Array[Vector3i] = []
	if BuildRules.is_support(mesh):
		for offset in FootprintRegistry.rotate_footprint(BuildRules.support_offsets(mesh), basis):
			support_cells.append(origin + Vector3i(offset.x, 0, offset.z))
	var layer := FootprintRegistry.get_layer(mesh)
	var solid_cells: Array[Vector3i] = []
	if layer == "prop":
		for offset in FootprintRegistry.rotate_footprint(BuildRules.solid_offsets(mesh), basis):
			solid_cells.append(origin + Vector3i(offset.x, 0, offset.z))
	var sight_cells: Array[Vector3i] = []
	if layer == "prop":
		for offset in FootprintRegistry.rotate_footprint(BuildRules.sight_offsets(mesh), basis):
			sight_cells.append(origin + Vector3i(offset.x, 0, offset.z))
	# An optional macro the planner asks for on this piece ("macro": {"id": ..., params...}): kept only when it is a known macro that fits the mesh and
	# its inputs are usable - otherwise dropped with a warning (what the piece does is then up to the author).
	var macro_request: Dictionary = {}
	var raw_macro: Variant = entry.get("macro", null)
	if typeof(raw_macro) == TYPE_DICTIONARY:
		var wanted := MacroCatalog.for_plan(str(raw_macro.get("id", "")), mesh)
		if wanted == null:
			_add(result, "warning", "bad_macro", index, "Piece %d (\"%s\"): the macro \"%s\" is unknown or does not fit this piece and was ignored." % [index, mesh, str(raw_macro.get("id", ""))])
		else:
			var macro_values := wanted.values_from_plan(raw_macro)
			var macro_problem := wanted.problem(macro_values)
			if macro_problem != "":
				_add(result, "warning", "bad_macro", index, "Piece %d (\"%s\"): the macro \"%s\" was ignored: %s" % [index, mesh, wanted.id(), macro_problem])
			else:
				macro_request = {"id": wanted.id(), "values": macro_values}
	var piece := {
		"index": index, "mesh": mesh, "layer": layer, "macro": macro_request,
		"x": fx, "z": fz, "height": height, "quarter_turns": turns, "name": piece_name,
		"fine_origin": origin, "cells": cells, "support_cells": support_cells, "solid_cells": solid_cells, "sight_cells": sight_cells,
	}
	piece["label"] = "Piece %d %s" % [index, _describe(piece)]
	return piece


static func _is_number(value: Variant) -> bool:
	return typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT


static func _is_multiple(value: float, step: float) -> bool:
	var scaled := value / step
	return absf(scaled - roundf(scaled)) < 0.0001


## A height 0..MAX_HEIGHT as an int; -1 when it is anything else.
static func _read_height(value: Variant) -> int:
	if not _is_number(value) or not _is_multiple(float(value), 1.0):
		return -1
	var whole := roundi(float(value))
	return whole if whole >= 0 and whole <= MAX_HEIGHT else -1


## 0..3 quarter turns from a number of turns or of degrees; -1 when it is neither.
static func _quarter_turns(value: Variant) -> int:
	if not _is_number(value):
		return -1
	var number := float(value)
	if not _is_multiple(number, 1.0):
		return -1
	var whole := roundi(number)
	if whole >= 0 and whole <= 3:
		return whole
	if whole % 90 == 0 and whole >= 0 and whole < 360:
		return whole / 90
	return -1


# ---------------------------------------------------------------- whole-plan checks

## Hazard cards may overlap in a mission (TilePlacement.overlay_layer decides which one is on top); a generated plan must not do it.
## Floor tiles never stack in the same spot, so two covering the same cell at the same height is an error (a floor
## ABOVE another one - a bridge - is a different height and is fine). Props may overlap in the game (a gate inside an archway) but that is
## almost never what a generated plan means, so it only warns.
static func _check_overlaps(pieces: Array[Dictionary], result: Dictionary) -> void:
	for layer in ["floor", "underlay", "prop"]:
		var owner_of: Dictionary = {}  # Vector3i fine cell (x, height, z) -> piece
		var reported: Dictionary = {}
		for piece in pieces:
			if piece["layer"] != layer or (layer == "underlay" and _mission_labels(piece)):
				continue
			for cell in piece["cells"]:
				var key := Vector3i(cell.x, piece["height"], cell.z)
				if owner_of.has(key):
					var other: Dictionary = owner_of[key]
					var pair := "%d-%d" % [other["index"], piece["index"]]
					if bool(piece.get("stacked", false)) or bool(other.get("stacked", false)):
						continue  # a lift may lie on top of another tile
					if layer == "prop" and (_inside(piece, other) or _inside(other, piece)):
						continue  # one prop entirely inside another is the legitimate case (a gate in an archway's passage)
					if not reported.has(pair):
						reported[pair] = true
						_add(result, "error" if layer != "prop" else "warning", "%s_overlap" % layer, piece["index"],
							"%s overlaps %s (both %s%s)." % [piece["label"], str(other["label"]).to_lower() if _mission_labels(piece) else other["label"], layer, " pieces" if layer == "prop" else " tiles"])
				else:
					owner_of[key] = piece


## True when every cell of `inner` is also a cell of `outer` (at the same height).
## The board grid holds ONE piece per anchor cell and layer (floor / hazard / prop). A piece's anchor is a corner point of the area it covers, so
## two pieces that touch side by side can share one when their rotations put the anchors on the same corner - the editor can't hold both.
## Floor tiles only have cut-outs for pillars along their EDGES, not at their inner or outer corners: a pillar should not touch a tile's corner
## at any height it reaches (only a WARNING: it does not fit snugly there, but it can still stand) (the floor it stands on up to the highest floor it can hold).
static func _check_pillar_corners(pieces: Array[Dictionary], result: Dictionary) -> void:
	var owners: Dictionary = {}  # floor cell (x, height, z) -> index of the floor piece
	for i in pieces.size():
		if pieces[i]["layer"] == "floor":
			for cell in pieces[i]["cells"]:
				owners[Vector3i(cell.x, pieces[i]["height"], cell.z)] = i
	for i in pieces.size():
		var piece := pieces[i]
		if piece["layer"] != "prop" or not FootprintRegistry.allows_fine_placement(piece["mesh"]):
			continue
		var cells: Array[Vector3i] = []
		for cell in piece["cells"]:
			cells.append(Vector3i(cell.x, piece["height"], cell.z))
		var hit: Dictionary = pillar_tile_corner(cells, BuildRules.support_rises(piece["mesh"]), owners)
		if not hit.is_empty():
			var tile: Dictionary = pieces[int(hit["owner"])]
			_add(result, "warning", "pillar_on_tile_corner", i, "%s touches the %s corner of %s - floor tiles only have cut-outs for pillars along their edges, not at their corners." % [piece["label"], "inner" if int(hit["count"]) == 3 else "outer", tile["label"]])


## The pillar covering the four fine `cells` (at its own height) and reaching `rises` above it: the first floor tile whose corner it touches,
## as {"owner" (the tile's key in `owners`: fine cell -> any id), "height", "count" (1 outer corner, 3 inner corner, 2 two diagonal
## squares)}; empty when it only meets tiles along their edges (or stands on top of one). Shared with tools that move pillars.
static func pillar_tile_corner(cells: Array[Vector3i], rises: Array, owners: Dictionary) -> Dictionary:
	if cells.is_empty():
		return {}
	var base: int = cells[0].y
	var top := base
	for rise in rises:
		top = maxi(top, base + int(rise))
	for height in range(base, top + 1):
		var by_owner: Dictionary = {}  # owner -> Array of the cells it has here
		for cell in cells:
			var key := Vector3i(cell.x, height, cell.z)
			if owners.has(key):
				var owner: Variant = owners[key]
				if not by_owner.has(owner):
					by_owner[owner] = []
				by_owner[owner].append(key)
		for owner: Variant in by_owner:
			var mine: Array = by_owner[owner]
			var count := mine.size()
			if count == 2 and (mine[0].x == mine[1].x or mine[0].z == mine[1].z):
				continue  # along an edge: there is a cut-out
			if count == 4:
				continue  # standing on it (or holding it from below)
			return {"owner": owner, "height": height, "count": count}
	return {}


static func _check_anchors(pieces: Array[Dictionary], result: Dictionary) -> void:
	var seen: Dictionary = {}  # "layer origin" -> piece
	for piece in pieces:
		var key := "%s %s" % [piece["layer"], str(piece["fine_origin"])]
		if seen.has(key):
			var other: Dictionary = seen[key]
			_add(result, "error", "shared_anchor", piece["index"], "%s and %s cannot both be placed: touching like this they would share one anchor point on the board grid (a limit of the board, the editor holds only one piece there). Move one of them one square away, turn one of them, or change what sits between them." % [other["label"], str(piece["label"]).to_lower()])
		else:
			seen[key] = piece


static func _inside(inner: Dictionary, outer: Dictionary) -> bool:
	if inner["height"] != outer["height"]:
		return false
	var cells: Dictionary = {}
	for cell in outer["cells"]:
		cells[cell] = true
	for cell in inner["cells"]:
		if not cells.has(cell):
			return false
	return true


## A prop has to stand on floor: every cell it covers needs floor at its own height (pillars, stairs, archways and fences at height 0 may stand on bare ground). Returns the indices of the props that do (only those
## can hold anything up or help anyone climb).
static func _check_props_on_floor(pieces: Array[Dictionary], floor_cells: Dictionary, result: Dictionary, terrain: Dictionary = {}) -> Dictionary:
	var standing: Dictionary = {}
	# a piece may also stand on a bridge (a token on its deck) or on a statue's spaces
	var on_floor: Dictionary = floor_cells.duplicate()
	on_floor.merge(BuildRules.standing_cells(pieces))
	for piece in pieces:
		if piece["layer"] != "prop":
			continue
		if piece["height"] == 0 and BuildRules.stands_on_ground(piece["mesh"]):
			standing[piece["index"]] = true  # pillars, stairs, archways and fences may stand on the bare ground
			continue
		if BuildRules.is_bridge(piece["mesh"]):
			# only the outermost square at each end needs floor (at height 0 the bare ground will do); the rest may span anything
			var loose := 0
			if piece["height"] > 0:
				for cell in BuildRules.bridge_foot_cells(piece["cells"]):
					if not floor_cells.has(Vector3i(cell.x, piece["height"], cell.z)):
						loose += 1
			if loose > 0:
				_add(result, "error", "floating_prop", piece["index"],
					"%s: the outermost square at %s has no floor under it at height %d - each end of a bridge must rest on floor (or on the ground at height 0); the rest may span open space." % [piece["label"], "one end" if loose <= FootprintRegistry.CELLS_PER_TILE * 2 else "both ends", piece["height"]])
			else:
				standing[piece["index"]] = true
			continue
		var missing := 0
		for cell in piece["cells"]:
			var key := Vector3i(cell.x, piece["height"], cell.z)
			# on a platform / vault (but not on itself: a vault's own room is not what it stands on)
			if not on_floor.has(key) and int(terrain.get(key, piece["index"])) == piece["index"]:
				missing += 1
		if missing > 0:
			_add(result, "error", "floating_prop", piece["index"],
				"%s is not fully on floor: %d of its %d cells have no floor tile under them at height %d." % [piece["label"], missing, (piece["cells"] as Array).size(), piece["height"]])
		else:
			standing[piece["index"]] = true
	return standing


## Everything a floor can rest on: fine cell (x, height, z) -> the pieces that hold a floor there. A support stands on a floor at height b and
## holds floor at b + each of its rises (BuildRules.SUPPORT_RISES).
static func _support_map(pieces: Array[Dictionary], standing: Dictionary) -> Dictionary:
	var support: Dictionary = {}
	for piece in pieces:
		if not standing.has(piece["index"]):
			continue
		for rise: int in BuildRules.support_rises(piece["mesh"]):
			for cell in piece["support_cells"]:
				var key := Vector3i(cell.x, piece["height"] + rise, cell.z)
				if not support.has(key):
					support[key] = []
				support[key].append(piece["index"])
	return support


## A floor above the ground needs something under it that reaches exactly its height.
static func _check_floor_support(pieces: Array[Dictionary], support: Dictionary, result: Dictionary) -> void:
	var floors: Dictionary = {}  # cells of the floor tiles a stacked tile can lie on
	for piece in pieces:
		if piece["layer"] == "floor" and not bool(piece.get("stacked", false)):
			for cell in piece["cells"]:
				floors[Vector3i(cell.x, piece["height"], cell.z)] = true
	for piece in pieces:
		if piece["layer"] != "floor" or piece["height"] == 0:
			continue
		var held := false
		for cell in piece["cells"]:
			var key := Vector3i(cell.x, piece["height"], cell.z)
			if support.has(key) or (bool(piece.get("stacked", false)) and floors.has(key)):
				held = true
				break
		if not held:
			_add(result, "error", "unsupported_floor", piece["index"],
				"%s is a floor at height %d but nothing holds it up: it needs a pillar, a stair's high end or an archway top reaching exactly height %d under at least one of its squares (the support must itself stand on floor)." % [piece["label"], piece["height"], piece["height"]])


## The heroes need squares to start on: at least one start square, and one for every hero that may play (the most players the map allows).
static func _check_start_squares(creatures: Array[Dictionary], heroes: int, result: Dictionary) -> void:
	var squares := 0
	for entry in creatures:
		if entry["kind"] == "start":
			squares += 1
	if squares == 0:
		_add(result, "error", "no_start", -1, "There are no player start squares: the heroes need somewhere to start (%d square%s for up to %d hero%s)." % [heroes, "" if heroes == 1 else "s", heroes, "" if heroes == 1 else "es"])
	elif squares < heroes:
		_add(result, "error", "too_few_starts", -1, "Only %d player start square%s but up to %d heroes may play: there must be a start square for every hero (draw %d more, or lower the maximum number of players)." % [squares, "" if squares == 1 else "s", heroes, heroes - squares])


## The plan's creatures as [{label, kind: "start"|"spawn", creature}] - read and checked for format here.
static func _creatures_from_plan(plan: Dictionary, result: Dictionary) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var starts: Variant = plan.get("player_start", [])
	if typeof(starts) != TYPE_ARRAY:
		_add(result, "error", "bad_format", -1, "\"player_start\" must be a list of {x, z} squares.")
	else:
		for i in starts.size():
			var creature := _read_creature(starts[i], "Player start %d" % i, "figure", result)
			if not creature.is_empty():
				found.append({"label": "Player start %d" % i, "kind": "start", "creature": creature})
	var spawns: Variant = plan.get("spawns", [])
	if typeof(spawns) != TYPE_ARRAY:
		_add(result, "error", "bad_format", -1, "\"spawns\" must be a list of {x, z, creature} squares.")
	else:
		if spawns.size() + (starts.size() if typeof(starts) == TYPE_ARRAY else 0) > MAX_CREATURES:
			_add(result, "error", "too_many_pieces", -1, "Too many creatures (the most allowed is %d)." % MAX_CREATURES)
			return found
		for i in spawns.size():
			var creature := _read_creature(spawns[i], "Spawn %d" % i, "", result)
			if not creature.is_empty():
				found.append({"label": "Spawn %d" % i, "kind": "spawn", "creature": creature})
	return found


## Heroes and monsters: they stand on floor at their height, not inside a blocking prop, with enough free height above them.
static func _check_creatures(creatures: Array[Dictionary], pieces: Array[Dictionary], floor_cells: Dictionary, result: Dictionary) -> void:
	var blocked: Dictionary = {}  # (x, height, z) -> label of the piece that blocks walking there
	var ceilings: Dictionary = {}  # Vector2i fine column -> Array[int] heights of solid things (floors above, archway tops)
	# a bridge is two stairs placed against each other: a figure stands on any of its squares at the bridge's own height (the steps do not
	# count), and it is a ceiling for anyone below it
	var floors: Dictionary = floor_cells.duplicate()
	for piece in pieces:
		if piece["layer"] == "prop" and BuildRules.is_bridge(piece["mesh"]):
			for cell in piece["cells"]:
				floors[Vector3i(cell.x, piece["height"], cell.z)] = true
	for key: Vector3i in floors:
		var column := Vector2i(key.x, key.z)
		if not ceilings.has(column):
			ceilings[column] = []
		ceilings[column].append(key.y)
	for piece in pieces:
		if piece["layer"] != "prop":
			continue
		for cell in piece["solid_cells"]:
			blocked[Vector3i(cell.x, piece["height"], cell.z)] = piece["label"]
		if BuildRules.CEILING_RISES.has(piece["mesh"]):
			for cell in piece["cells"]:
				var column := Vector2i(cell.x, cell.z)
				if not ceilings.has(column):
					ceilings[column] = []
				ceilings[column].append(piece["height"] + int(BuildRules.CEILING_RISES[piece["mesh"]]))
	# a figure may stand on a bridge at its own height or on its deck one unit up (where the editor puts a spawn tile on it), and on a statue's spaces
	floors.merge(BuildRules.standing_cells(pieces))
	var taken: Dictionary = {}  # (square x, height, square z) -> label, to warn about two creatures on one square
	for entry in creatures:
		(result["starts"] if entry["kind"] == "start" else result["spawns"]).append(entry["creature"])
		_check_creature(entry["creature"], entry["label"], floors, blocked, ceilings, taken, result)


## A creature entry as {x, z, height, creature, squares (side length in squares), need (free height units)}; empty when unusable.
static func _read_creature(entry: Variant, label: String, forced_kind: String, result: Dictionary) -> Dictionary:
	if typeof(entry) != TYPE_DICTIONARY or not _is_number(entry.get("x", null)) or not _is_number(entry.get("z", null)):
		_add(result, "error", "bad_creature", -1, "%s needs numeric \"x\" and \"z\"." % label)
		return {}
	var fx := float(entry["x"])
	var fz := float(entry["z"])
	if not _is_multiple(fx, 1.0) or not _is_multiple(fz, 1.0) or absf(fx) > MAX_COORDINATE or absf(fz) > MAX_COORDINATE:
		_add(result, "error", "bad_creature", -1, "%s (%s, %s) must be a whole tile square inside -%d..%d." % [label, String.num(fx), String.num(fz), MAX_COORDINATE, MAX_COORDINATE])
		return {}
	var height := _read_height(entry.get("height", 0))
	if height == -1:
		_add(result, "error", "bad_creature", -1, "%s: height must be a whole number from 0 to %d." % [label, MAX_HEIGHT])
		return {}
	var kind := forced_kind
	if kind == "":
		kind = str(entry.get("creature", "figure"))
	if kind != "figure" and kind != "centaur":
		_add(result, "error", "bad_creature", -1, "%s: creature must be \"figure\" or \"centaur\" (the Centurion)." % label)
		return {}
	var big := kind == "centaur"
	return {
		"x": roundi(fx), "z": roundi(fz), "height": height, "creature": kind,
		"squares": BuildRules.CENTAUR_SQUARES if big else 1,
		"need": BuildRules.CENTAUR_HEIGHT if big else BuildRules.FIGURE_HEIGHT,
	}


static func _check_creature(creature: Dictionary, label: String, floor_cells: Dictionary, blocked: Dictionary, ceilings: Dictionary, taken: Dictionary, result: Dictionary) -> void:
	var cpt := FootprintRegistry.CELLS_PER_TILE
	var side: int = creature["squares"]
	var height: int = creature["height"]
	var need: int = creature["need"]
	var off_floor := false
	var blocker := ""
	var room := 1 << 20
	for sx in side:
		for sz in side:
			var square := Vector3i(creature["x"] + sx, height, creature["z"] + sz)
			if taken.has(square):
				_add(result, "warning", "creature_overlap", -1, "%s shares the square %d, %d with %s." % [label, square.x, square.z, taken[square]])
			taken[square] = label
			# a square is blocked when solid pieces cover at least half of it (a pillar on the corner between four squares leaves them free)
			var blocked_cells := 0
			var square_blocker := ""
			for dx in cpt:
				for dz in cpt:
					var cell := Vector3i(square.x * cpt + dx, height, square.z * cpt + dz)
					if not floor_cells.has(cell):
						off_floor = true
					if blocked.has(cell):
						blocked_cells += 1
						square_blocker = blocked[cell]
					for above: int in ceilings.get(Vector2i(cell.x, cell.z), []):
						if above > height:
							room = mini(room, above - height)
			if blocked_cells * 2 >= cpt * cpt:
				blocker = square_blocker
	var where := "(%d, %d, height %d)" % [creature["x"], creature["z"], height]
	if off_floor:
		_add(result, "error", "creature_off_floor", -1, "%s %s is not on floor at height %d." % [label, where, height])
	elif blocker != "":
		_add(result, "error", "creature_blocked", -1, "%s %s is inside %s, which blocks walking." % [label, where, blocker])
	elif room < need:
		_add(result, "error", "no_headroom", -1, "%s %s has only %d height units free above it but a %s needs %d - never put it under a bridge, floor or archway." % [label, where, room, "Centurion" if creature["creature"] == "centaur" else "figure", need])


## The walkable floor should be one connected area: floors at one height connect by touching, floors at different heights only through a
## stair (its high end touches the upper floor) or a ladder (the upper floor touches the ladder's square). Solid pieces are ignored here
## (see below). Several separate groups is an ERROR - a part of the map nobody can reach is a design flaw.
static func _check_connected(pieces: Array[Dictionary], floor_cells: Dictionary, standing: Dictionary, result: Dictionary) -> void:
	# Walkable = all the floor. Solid pieces are NOT taken out: gates open, barricades get destroyed, and a room walled off for good would be
	# pointless, so only the floor itself (touching tiles, stairs, ladders) decides whether the map hangs together.
	var walkable: Dictionary = floor_cells
	# label every walkable island: touching cells at one height
	var island_of: Dictionary = {}  # Vector3i -> island id
	var island_height: Array[int] = []
	var island_cells: Array[int] = []
	for start: Vector3i in walkable:
		if island_of.has(start):
			continue
		var id := island_height.size()
		island_height.append(start.y)
		island_cells.append(0)
		var stack: Array[Vector3i] = [start]
		island_of[start] = id
		while not stack.is_empty():
			var current: Vector3i = stack.pop_back()
			island_cells[id] += 1
			for step in [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]:
				var next: Vector3i = current + step
				if walkable.has(next) and not island_of.has(next):
					island_of[next] = id
					stack.append(next)
	if island_height.is_empty():
		return
	var parent: Array[int] = []
	for i in island_height.size():
		parent.append(i)
	var union := func(a: int, b: int):
		var root_a := a
		while parent[root_a] != root_a:
			root_a = parent[root_a]
		var root_b := b
		while parent[root_b] != root_b:
			root_b = parent[root_b]
		if root_a != root_b:
			parent[root_b] = root_a
	for piece in pieces:
		if piece["layer"] != "prop" or not standing.has(piece["index"]):
			continue
		if piece["mesh"] == "stair":
			# the stair stands in the island of the floor it is on; its high end links to the floor one unit up that it holds or touches
			var base := -1
			for cell in piece["cells"]:
				var key := Vector3i(cell.x, piece["height"], cell.z)
				if island_of.has(key):
					base = island_of[key]
					break
			if base == -1:
				continue
			for rise: int in BuildRules.support_rises("stair"):
				for cell in piece["support_cells"]:
					for offset in [Vector3i.ZERO, Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]:
						var upper := Vector3i(cell.x + offset.x, piece["height"] + rise, cell.z + offset.z)
						if island_of.has(upper):
							union.call(base, island_of[upper])
		if BuildRules.is_bridge(piece["mesh"]):
			# a bridge joins the floors that touch its two ramp ends
			var joined := -1
			for cell in BuildRules.bridge_end_cells(piece["cells"]):
				for offset in [Vector3i.ZERO, Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]:
					var key := Vector3i(cell.x + offset.x, piece["height"], cell.z + offset.z)
					if island_of.has(key):
						if joined == -1:
							joined = island_of[key]
						else:
							union.call(joined, island_of[key])
			continue
		var climbs := BuildRules.climb_rises(piece["mesh"])
		if not climbs.is_empty():
			# a ladder is solid: it links every island touching it at its own height with every island touching it `rise` units up
			var covered: Dictionary = {}
			for cell in piece["cells"]:
				covered[Vector2i(cell.x, cell.z)] = true
			var touching: Array[Vector2i] = []
			for column: Vector2i in covered:
				for offset in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var next: Vector2i = column + offset
					if not covered.has(next):
						touching.append(next)
			var lower: Array[int] = []
			for column in touching:
				var key := Vector3i(column.x, piece["height"], column.y)
				if island_of.has(key) and not lower.has(island_of[key]):
					lower.append(island_of[key])
			for rise: int in climbs:
				for column in touching:
					var upper := Vector3i(column.x, piece["height"] + rise, column.y)
					if island_of.has(upper):
						for low_island in lower:
							union.call(low_island, island_of[upper])
	# summarise the groups
	var groups: Dictionary = {}  # root -> {heights: {h: true}, cells: n}
	for i in island_height.size():
		var root := i
		while parent[root] != root:
			root = parent[root]
		if not groups.has(root):
			groups[root] = {"heights": {}, "cells": 0}
		groups[root]["heights"][island_height[i]] = true
		groups[root]["cells"] += island_cells[i]
	if groups.size() > 1:
		var parts: Array[String] = []
		var number := 1
		for root: int in groups:
			var heights: Array = groups[root]["heights"].keys()
			heights.sort()
			parts.append("group %d: height%s %s, about %d squares" % [number, "s" if heights.size() > 1 else "", ", ".join(heights.map(func(h): return str(h))), int(round(float(groups[root]["cells"]) / 4.0))])
			number += 1
		_add(result, "error", "disconnected_floor", -1, "The walkable floor is in %d separate groups that do not connect (%s). Floors at different heights connect only through a stair or ladder." % [groups.size(), "; ".join(parts)])


## Everything that blocks sight, for a line-of-sight check: fine cell (x, base height, z) -> the height its top reaches (base + the piece's own
## height). Floors above block sight too (a floor's underside), but they are in `pieces` already. Plain data so the Player can use it too.
static func sight_blockers(result: Dictionary) -> Dictionary:
	var blockers: Dictionary = {}
	for piece: Dictionary in result["pieces"]:
		var top: float = float(piece["height"]) + BuildRules.piece_height(piece["mesh"])
		for cell: Vector3i in piece["sight_cells"]:
			var key := Vector3i(cell.x, piece["height"], cell.z)
			blockers[key] = maxf(float(blockers.get(key, 0.0)), top)
	return blockers


## Copies used per physical piece (the two faces of a tile, or of a hazard card, are ONE piece) against what the box has.
static func _check_limits(pieces: Array[Dictionary], result: Dictionary, used_elsewhere: Dictionary = {}) -> void:
	var usage: Dictionary = {}
	for piece in pieces:
		var group := ComponentInventory.get_group(piece["mesh"])
		usage[group] = int(usage.get(group, 0)) + 1
	result["usage"] = usage
	for group: String in usage:
		var maximum := ComponentInventory.get_max_count(group)
		var elsewhere := int(used_elsewhere.get(group, 0))
		if maximum >= 0 and int(usage[group]) + elsewhere > maximum:
			if elsewhere > 0:
				_add(result, "error", "over_limit", -1, "The plan uses %d of \"%s\" but the box has %d and %d are already used elsewhere in the mission (%d left)." % [usage[group], group, maximum, elsewhere, maxi(maximum - elsewhere, 0)])
			else:
				_add(result, "error", "over_limit", -1, "The plan uses %d of \"%s\" but the box only has %d." % [usage[group], group, maximum])


static func _check_names(pieces: Array[Dictionary], result: Dictionary) -> void:
	var seen: Dictionary = {}
	for piece in pieces:
		var piece_name: String = piece["name"]
		if piece_name == "":
			continue
		if seen.has(piece_name):
			_add(result, "warning", "duplicate_name", piece["index"], "%s has the same name \"%s\" as %s." % [piece["label"], piece_name, seen[piece_name]])
		else:
			seen[piece_name] = piece["label"]


# ---------------------------------------------------------------- helpers

## Every fine cell of the pieces on `layer`, as (x, height, z).
static func _cells_of(pieces: Array[Dictionary], layer: String) -> Dictionary:
	var cells: Dictionary = {}
	for piece in pieces:
		if piece["layer"] == layer:
			for cell in piece["cells"]:
				cells[Vector3i(cell.x, piece["height"], cell.z)] = true
	return cells


static func _bounds(pieces: Array[Dictionary]) -> Rect2i:
	if pieces.is_empty():
		return Rect2i()
	var cpt := FootprintRegistry.CELLS_PER_TILE
	var low := Vector2i(1 << 30, 1 << 30)
	var high := Vector2i(-(1 << 30), -(1 << 30))
	for piece in pieces:
		for cell in piece["cells"]:
			low = Vector2i(mini(low.x, cell.x), mini(low.y, cell.z))
			high = Vector2i(maxi(high.x, cell.x), maxi(high.y, cell.z))
	var first := Vector2i(floori(float(low.x) / cpt), floori(float(low.y) / cpt))
	var last := Vector2i(floori(float(high.x) / cpt), floori(float(high.y) / cpt))
	return Rect2i(first, last - first + Vector2i.ONE)


## 3 for 3.0, 2.5 stays 2.5.
static func _num(value: float) -> String:
	return str(roundi(value)) if is_equal_approx(value, roundf(value)) else String.num(value)


static func _describe(piece: Dictionary) -> String:
	var where := "%s, %s" % [_num(piece["x"]), _num(piece["z"])]
	if piece["height"] > 0:
		where += ", height %d" % piece["height"]
	return "(\"%s\" at %s)" % [piece["mesh"], where]


static func _add(result: Dictionary, severity: String, code: String, piece: int, message: String) -> void:
	var bucket: Array = result["errors"] if severity == "error" else result["warnings"]
	bucket.append({"severity": severity, "code": code, "piece": piece, "message": message})


# ---------------------------------------------------------------- text output

## The problems as plain lines, errors first - what gets shown to an author, or handed back to an AI so it can repair its plan.
static func format_issues(result: Dictionary) -> String:
	var lines: Array[String] = []
	for issue: Dictionary in result["errors"]:
		lines.append("ERROR: " + str(issue["message"]))
	for issue: Dictionary in result["warnings"]:
		lines.append("Warning: " + str(issue["message"]))
	if lines.is_empty():
		lines.append("No problems found.")
	return "\n".join(lines)


## A text picture of the pieces at one HEIGHT at tile-square resolution (x to the right, z downwards): '.' floor, '#' solid prop (or an
## archway's end post), 'x' a removable solid (gate, fence, barricade), 'g' an archway's passage, 'o' any other passable prop (stairs, tokens), '~' hazard with no floor over it, 'S' a hero's start, 'M' a monster spawn, 'C' a Centurion
## (2x2), ' ' empty. Creatures win over props, props over floor. Props show at the height of the floor they stand on.
static func render_ascii(result: Dictionary, height: int = 0) -> String:
	var bounds: Rect2i = result["bounds"]
	if bounds.size == Vector2i.ZERO:
		return ""
	var cpt := FootprintRegistry.CELLS_PER_TILE
	var grid: Dictionary = {}  # Vector2i tile square -> char
	var rank := {"~": 1, ".": 2, "o": 3, "g": 4, "x": 5, "#": 5, "S": 6, "M": 6, "C": 7}
	for piece: Dictionary in result["pieces"]:
		if piece["height"] != height:
			continue
		var solid_here: Dictionary = {}
		for cell in piece["solid_cells"]:
			solid_here[cell] = true
		for cell in piece["cells"]:
			var symbol := "."
			if piece["layer"] == "underlay":
				symbol = "~"
			elif piece["layer"] == "prop":
				if BuildRules.REMOVABLE.has(piece["mesh"]):
					symbol = "x"
				elif solid_here.has(cell):
					symbol = "#"
				elif BuildRules.POSTED.has(piece["mesh"]):
					symbol = "g"
				else:
					symbol = "o"
			var square := Vector2i(floori(float(cell.x) / cpt), floori(float(cell.z) / cpt))
			if symbol == "~" and grid.has(square):
				continue  # a hazard only shows where there is no floor over it
			if not grid.has(square) or rank[symbol] >= rank[grid[square]]:
				grid[square] = symbol
	for entry: Dictionary in result["starts"]:
		if entry["height"] == height:
			grid[Vector2i(entry["x"], entry["z"])] = "S"
	for entry: Dictionary in result["spawns"]:
		if entry["height"] != height:
			continue
		for sx in entry["squares"]:
			for sz in entry["squares"]:
				grid[Vector2i(entry["x"] + sx, entry["z"] + sz)] = "C" if entry["creature"] == "centaur" else "M"
	var lines: Array[String] = []
	for z in range(bounds.position.y, bounds.end.y):
		var line := ""
		for x in range(bounds.position.x, bounds.end.x):
			line += str(grid.get(Vector2i(x, z), " "))
		lines.append(line)
	return "\n".join(lines)


## Every height that has anything in it, one picture each, labelled - the "layers" of the map.
static func render_stack(result: Dictionary) -> String:
	var used: Dictionary = {}
	for piece: Dictionary in result["pieces"]:
		used[piece["height"]] = true
	var heights: Array = used.keys()
	heights.sort()
	var parts: Array[String] = []
	for height: int in heights:
		parts.append("height %d:\n%s" % [height, render_ascii(result, height)])
	return "\n\n".join(parts)
