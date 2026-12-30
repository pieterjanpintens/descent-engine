class_name MissionData
extends Resource

## Root resource describing a single mission: grid layout, static occupancy,
## monster spawns, and the story layer (triggers, win/loss objectives, custom
## variables). Both the Mission Creator and the Player load/save this same
## resource so there is one source of truth.
##
## The story layer's own runtime (variable values live during a playthrough,
## current round/checkpoint, win/loss state) is deliberately NOT part of
## this resource - MissionData is what got authored, not a live game. That
## runtime container doesn't exist yet.

@export var mission_name_texts: Dictionary = {}
var mission_name: String:
	get:
		return LText.pick(mission_name_texts)
	set(value):
		LText.put(mission_name_texts, value)
## The language the texts were first written in: what is read when none of the player's languages has a text (see LText).
@export var default_language: String = "en"
## The other languages the mission has (or is meant to have) texts in; with default_language these are what a player can pick.
@export var languages: Array[String] = []


## The languages a player can pick for this mission: its default language first, then the declared ones.
func offered_languages() -> Array[String]:
	var offered: Array[String] = [default_language]
	for code in languages:
		if not offered.has(code):
			offered.append(code)
	return offered


## How many players this mission supports - defaults to the full
## HeroCatalog.SLOT_COUNT (6) range so a mission with nothing authored here
## stays unrestricted. Enforced by EmbarkDialog (greys out remaining slots
## once max_players are selected, requires at least min_players to start).
@export var min_players: int = 1
## The default "level shift" of the monsters of this mission as a formula (see LevelFormula): the shift is added to the level a monster was given.
## "" = LevelFormula.DEFAULT (follow the difficulty). A monster can override it (MonsterTemplate.level_formula).
@export var level_formula: String = ""
@export var max_players: int = 6  ## keep in sync with HeroCatalog.SLOT_COUNT

## Logical per-cell data. Key = Vector3i cell coordinate. Y is the level -
## distinct floors AND localized elevation (a dais, a ledge) both just use
## different Y values; there's no separate "level" concept beyond the cell
## coordinate itself. Value = TileEntry.
@export var tiles: Dictionary = {}  # Dictionary[Vector3i, TileEntry]

## Raw paint records for the floor layer - one entry per origin cell
## painted, regardless of how many cells its footprint covers. Needed to
## repaint FloorGridMap when loading a mission; tiles alone isn't enough
## (see TilePlacement).
@export var floor_placements: Array[TilePlacement] = []

## Floor equivalent of occupied_cells: every cell a floor piece
## covers -> the origin cell GridMap actually has the item painted at.
## GridMap only stores data at the origin cell of a multi-cell item -
## everything else it covers is, as far as GridMap itself is concerned,
## empty. Needed to translate "which cell did a raycast hit" into "which
## cell does GridMap need to actually be told to erase."
@export var floor_occupied_cells: Dictionary = {}  # Dictionary[Vector3i, Vector3i]

## Multi-cell occupancy index. Key = any cell covered by a placed prop,
## Value = an Array of the IDS of every prop whose footprint covers it (since 2026-12-15; it used to hold origin cells, and two props
## may now share an origin cell - rebuild_prop_occupancy() converts an older file)
## (usually one - multiple means an intentional overlap, e.g. a gate
## inside an archway, confirmed 2026-09-13 as a real authored case, see
## FootprintRegistry.mark_occupied()/clear_occupied()). Use
## prop_owners_at()/resolve_prop_priority() below to resolve back down to
## a single prop when exactly one is needed. Populated by
## FootprintRegistry.mark_occupied()/clear_occupied(), consumed by
## movement/LOS (is_walkable() below) and interaction
## (get_interactable_at() below).
@export var occupied_cells: Dictionary = {}  # Dictionary[Vector3i, Array] - Array[String] (prop ids)

## Underlay layer (water/acid/lava/spikes physical paper pieces that sit
## beneath the floor tiles) - a separate painted layer, NOT folded into
## tiles/floor_placements, since underlay coexists with whatever floor
## tile sits above it (it's meant to peek through, not replace it), so it
## can't share TileEntry's single walkable/blocks_los slot per cell
## without one silently clobbering the other.
@export var underlay_placements: Array[TilePlacement] = []
@export var underlay_occupied_cells: Dictionary = {}  # Dictionary[Vector3i, Vector3i]

@export var interactables: Array[InteractableEntry] = []
@export var monster_spawns: Array[MonsterSpawn] = []
@export var triggers: Array[MissionTrigger] = []

## Organizational nodes for the Creator's outline tree - see
## CreatorOutline.gd/MissionGroup.gd. Purely a layering/selection aid over
## `interactables`, not a spatial or gameplay concept of its own.
@export var groups: Array[MissionGroup] = []

## Which Table is on the physical table right now ("" = the main table = everything outside a MissionTable). Play state kept IN the mission like
## the other in-place progress (group.visible, already_fired...): only the Player changes it (Effect.Type.SWITCH_TABLE), a freshly loaded mission file
## starts at "". See MissionTable.
@export var active_table_id: String = ""
## Which Table the mission BEGINS on (authored, Table / root context menu "Start the mission here"): "" = automatic (see initial_table_id()),
## Effect.MAIN_TABLE ("@main") = the main table (everything outside a Table), else a MissionTable id.
@export var start_table_id: String = ""

## Backing counter for allocate_object_id() below - must be @export so it
## persists across save/load and never reissues an id already baked into
## a saved mission's own interactables/groups.
@export var _next_object_id: int = 1

## Where players may start round 1 - just cells, no per-spawn metadata
## (unlike MonsterSpawn, which needs type/facing/trigger per monster).
## TILE-SQUARE ("game unit", 3.2x3.2 world units) coordinates, NOT fine
## GridMap cells - a player figure occupies roughly one tile-square, not a
## quarter of one - see FootprintRegistry.fine_cell_to_tile_square(). Drawn
## in the Creator, shown as a yellow overlay in the Player before round 1 -
## see LayeredMap.set_spawn_overlay_cells(). Empty is valid (no overlay
## shown, round 1 just starts) - not every mission needs this authored yet.
## LEGACY (before 2026-11-06): one flat list of start squares. Only read by upgrade_legacy_starts(), which turns it into PlayerStart entities
## and empties it; nothing writes it any more.
@export var player_spawn_cells: Array[Vector3i] = []

## Where the heroes start: entities that can sit in a Table / stage (see PlayerStart). Use all_start_cells() / player_start_cells_of().
@export var player_starts: Array[PlayerStart] = []

## Virtual line-of-sight walls (see LosBlocker): entities that can sit in a group/stage, so they only count once revealed.
@export var los_blockers: Array[LosBlocker] = []
## Squares an effect can light up for the table (see HighlightArea): where a hero lands after climbing a tree, say.
@export var highlight_areas: Array[HighlightArea] = []

## The ROOTS of a DAG of MissionObjective nodes - not necessarily WIN/LOSE
## leaves themselves, see MissionObjective's own doc for the full design
## (reworked 2026-09-12 from a flat list). Plural roots are fine - e.g. a
## main quest tree plus an independent "all players died" LOSE fail-safe
## that isn't nested under anything.
@export var objectives: Array[MissionObjective] = []

## Custom variable declarations Condition/Effect can reference by name, on
## top of the runtime's own built-ins (round_number, player_count, ...)
## which aren't declared here - see MissionVariable.
@export var custom_variables: Array[MissionVariable] = []
## The overlord's deck in this mission (only when somebody plays the overlord, see Overlord): the mission's own cards, and the standard cards
## the overlord cannot choose.
@export var overlord_cards: Array[OverlordCard] = []
@export var overlord_removed: Array[String] = []
@export var overlord_xp: int = 0  ## extra XP for the overlord's hand in this mission (may be negative)
## Reusable monster lists that several Spawn Monsters effects can share (Effect.spawn_group_id).
@export var monster_groups: Array[MonsterGroup] = []
## The allied characters, each once under its name; Add Ally effects use them by name (MissionAllies).
@export var allies: Array[Ally] = []
## The named speakers of this mission's messages: `[Name]...[/Name]` in a text is read in the character's voice (NarrationMarkup).
@export var characters: Array[NarratorCharacter] = []
## The recipes of the user-defined macros applied in this mission (authoring data, ignored by the Player): each AppliedMacro.template_key names one,
## so a mission is self-contained and its macros can be regenerated anywhere. See MacroEngine.macro_for().
@export var macro_templates: Array[MacroTemplate] = []


## Returns { group_name: count } tallying every placed floor/underlay/
## prop piece by its PHYSICAL component group (see ComponentInventory - both
## faces of a double-sided tile count as the same physical piece).
func get_component_usage(table_id: String = ALL_TABLES) -> Dictionary:
	var usage: Dictionary = {}
	for placement in floor_placements:
		if table_id != ALL_TABLES and table_of(placement) != table_id:
			continue
		var group := ComponentInventory.get_group(placement.mesh_item_name)
		usage[group] = usage.get(group, 0) + 1
	for placement in underlay_placements:
		if table_id != ALL_TABLES and table_of(placement) != table_id:
			continue
		var group := ComponentInventory.get_group(placement.mesh_item_name)
		usage[group] = usage.get(group, 0) + 1
	for entry in interactables:
		if table_id != ALL_TABLES and table_of(entry) != table_id:
			continue
		var group := ComponentInventory.get_group(entry.mesh_item_name)
		usage[group] = usage.get(group, 0) + 1
	return usage


## The hazard cards from the bottom one to the top one (TilePlacement.goes_over()): going through them in this order, the last one that
## covers a cell is the one lying on top there.
func underlays_bottom_up() -> Array[TilePlacement]:
	var ordered := underlay_placements.duplicate()
	ordered.sort_custom(func(a: TilePlacement, b: TilePlacement) -> bool: return b.goes_over(a))
	return ordered


## `table_id` meaning "every Table together" for get_component_usage().
const ALL_TABLES := "@all"


## The Table the mission starts on ("" = the main table). Authored through start_table_id; when that is not set the main table is used if it
## has any floor, else the first Table that has floor - so a mission whose pieces all sit in Tables still starts on one of them.
func initial_table_id() -> String:
	if start_table_id == Effect.MAIN_TABLE:
		return ""
	if start_table_id != "" and find_table(start_table_id) != null:
		return start_table_id
	var has_floor: Dictionary = {}
	for placement in floor_placements:
		has_floor[table_of(placement)] = true
	if has_floor.has("") or has_floor.is_empty():
		return ""
	for table in tables():
		if has_floor.has(table.id):
			return table.id
	return ""


## The extra Tables of this mission (the main table is implicit).
## The smallest tile-square rectangle (1-based, inclusive: [low, high], y = 0) around every floor, underlay and prop of the Table
## `table_id` ("" = the main table); null when that Table has none. What the board takes up on the real table (TableAreaOverlay, embark).
func table_bounds(table_id: String) -> Variant:
	var cpt := FootprintRegistry.CELLS_PER_TILE
	var low := Vector3i(1 << 20, 0, 1 << 20)
	var high := Vector3i(-(1 << 20), 0, -(1 << 20))
	var found := false
	var cells_by_origin := {}
	for source in [floor_occupied_cells, underlay_occupied_cells]:
		for fine: Vector3i in source:
			var origin: Vector3i = source[fine]
			if not cells_by_origin.has(origin):
				cells_by_origin[origin] = []
			cells_by_origin[origin].append(fine)
	var nodes: Array = []
	nodes.append_array(floor_placements)
	nodes.append_array(underlay_placements)
	nodes.append_array(interactables)
	for node: OutlineNode in nodes:
		if table_of(node) != table_id:
			continue
		var cells: Array = []
		if node is InteractableEntry:
			for offset in (node as InteractableEntry).footprint:
				cells.append((node as InteractableEntry).origin_cell + offset)
		else:
			cells = cells_by_origin.get((node as TilePlacement).origin_cell, [])
		for cell: Vector3i in cells:
			var square := Vector3i(floori(float(cell.x) / cpt) + 1, 0, floori(float(cell.z) / cpt) + 1)
			low = Vector3i(mini(low.x, square.x), 0, mini(low.z, square.z))
			high = Vector3i(maxi(high.x, square.x), 0, maxi(high.z, square.z))
			found = true
	return [low, high] if found else null


## The size in tile squares of the biggest board the mission needs on the real table (each Table is set up on its own, so the largest of
## them): Vector2i(long side, short side); (0, 0) for an empty mission.
func board_size() -> Vector2i:
	var best := Vector2i.ZERO
	var ids: Array[String] = [""]
	for table in tables():
		ids.append(table.id)
	for id in ids:
		var bounds: Variant = table_bounds(id)
		if bounds == null:
			continue
		var size: Vector3i = (bounds[1] as Vector3i) - (bounds[0] as Vector3i) + Vector3i.ONE
		var this := Vector2i(maxi(size.x, size.z), mini(size.x, size.z))
		if this.x * this.y > best.x * best.y:
			best = this
	return best


func tables() -> Array[MissionTable]:
	var result: Array[MissionTable] = []
	for group in groups:
		if group is MissionTable:
			result.append(group)
	return result


func find_table(table_id: String) -> MissionTable:
	for group in groups:
		if group is MissionTable and group.id == table_id:
			return group
	return null


## The id of the Table `node` belongs to: the MissionTable at the top of its parent_id chain, "" for the main table.
func table_of(node: OutlineNode) -> String:
	return table_of_group(node.parent_id)


## The Table a group id (or "" = root) is in; a Table's own id is its Table.
func table_of_group(group_id: String) -> String:
	var walk := group_id
	var guard := groups.size() + 1
	while walk != "" and guard > 0:
		var group := _find_group(walk)
		if group == null:
			break
		if group is MissionTable:
			return group.id
		walk = group.parent_id
		guard -= 1
	return ""


## The Table whose floor lies under a tile square ("" = the main table, also when there is no floor there) - how a player start square is
## attributed to a Table.
func table_of_cell(tile_square: Vector3i) -> String:
	var cpt := FootprintRegistry.CELLS_PER_TILE
	var near_fine_cell := Vector3i(tile_square.x * cpt - cpt, tile_square.y, tile_square.z * cpt - cpt)
	if not floor_occupied_cells.has(near_fine_cell):
		return ""
	var placement := _find_floor_placement_at(floor_occupied_cells[near_fine_cell])
	return table_of(placement) if placement != null else ""


## One-time upgrade of a mission saved with the old flat `player_spawn_cells` list: the squares become PlayerStart entities, one per Table
## the square's floor belongs to (parent = that Table, "" = the main table). Safe to call any number of times; the loaders call it, and so do
## the accessors below.
func upgrade_legacy_starts() -> void:
	if player_spawn_cells.is_empty():
		return
	var by_table := {}
	for cell in player_spawn_cells:
		var table_id := table_of_cell(cell)
		if not by_table.has(table_id):
			by_table[table_id] = []
		by_table[table_id].append(cell)
	player_spawn_cells = []
	for table_id in by_table:
		var start := PlayerStart.new()
		start.id = allocate_object_id()
		start.parent_id = table_id
		for cell in by_table[table_id]:
			start.cells.append(cell)
		player_starts.append(start)


## Every start square of the mission, all Tables together.
func all_start_cells() -> Array[Vector3i]:
	upgrade_legacy_starts()
	var result: Array[Vector3i] = []
	for start in player_starts:
		for cell in start.cells:
			if not result.has(cell):
				result.append(cell)
	return result


## The player start squares of one Table (the PlayerStart entities inside it).
func player_start_cells_of(table_id: String) -> Array[Vector3i]:
	upgrade_legacy_starts()
	var result: Array[Vector3i] = []
	for start in player_starts:
		if table_of(start) != table_id:
			continue
		for cell in start.cells:
			if not result.has(cell):
				result.append(cell)
	return result


## Mints a fresh, never-reused id - originally just for InteractableEntry/
## MissionGroup (see CreatorOutline.gd), but a plain generic counter, not
## type-restricted, so ObjectivesDialog.gd reuses it for new MissionObjective
## nodes too. The one shared allocator so no two ids in this mission can
## ever collide with each other, regardless of which kind of thing they
## identify.
func allocate_object_id() -> String:
	var result := "obj_%d" % _next_object_id
	_next_object_id += 1
	return result


## Finds a placed prop or floor/underlay tile by its OutlineNode id -
## resolves what Effect.Type.REMOVE_OBJECT targets (see
## MissionRuntime.apply_effect()/LayeredMap.remove_node()), and what the
## effect-authoring dropdown in ObjectivesDialog.gd/PropActionsDialog.gd
## lists. Groups aren't included - they have no GridMap presence to
## remove. ids are globally unique (allocate_object_id() is one shared
## counter across every OutlineNode subtype, not per-collection), so
## searching all three in sequence is unambiguous.
func find_node_by_id(id: String) -> OutlineNode:
	for entry in interactables:
		if entry.id == id:
			return entry
	for placement in floor_placements:
		if placement.id == id:
			return placement
	for placement in underlay_placements:
		if placement.id == id:
			return placement
	for spawn in monster_spawns:
		if spawn.id == id:
			return spawn
	for blocker in los_blockers:
		if blocker.id == id:
			return blocker
	for start in player_starts:
		if start.id == id:
			return start
	for area in highlight_areas:
		if area.id == id:
			return area
	return null


## How many Highlight Area effects (anywhere, incl. branches and monsters' "when defeated" effects) point at the area - what is left dangling
## when the area is deleted.
func highlight_use_count(area_id: String) -> int:
	var count := 0
	for effect in all_effects():
		if effect.type in [Effect.Type.HIGHLIGHT_AREA, Effect.Type.ADD_ALLY] and effect.target_object_id == area_id:
			count += 1
	return count


## Finds a MissionObjective anywhere in the DAG by its own `id` - used by
## SaveGame/MissionRuntime to restore which branch was "current" (see
## MissionRuntime.get_current_objective_ids()/load_current_objective_ids()).
## A plain BFS from every root, same cycle-guarded traversal shape
## ObjectivesDialog.gd's own _rebuild_graph() already uses for this DAG -
## a node reachable from more than one parent must still only be visited
## once, and an accidentally-authored cycle (MissionRuntime._warn_on_cycles()
## already warns about these) must not infinite-loop the search.
func find_objective_by_id(id: String) -> MissionObjective:
	var visited := {}
	var queue: Array[MissionObjective] = objectives.duplicate()
	while not queue.is_empty():
		var node: MissionObjective = queue.pop_front()
		if visited.has(node):
			continue
		visited[node] = true
		if node.id == id:
			return node
		queue.append_array(node.children)
	return null


## Every top-level effect list in the mission (triggers, prop actions, the
## objectives DAG incl. optional objectives) - the ARRAY REFERENCES themselves, so
## callers can read or edit them in place. Effects nested in a Test's pass/fail
## branches are reached through each effect (see _collect_monster_templates()).
func _effect_lists() -> Array:
	var lists: Array = []
	for trigger in triggers:
		lists.append(trigger.effects)
	for entry in interactables:
		for action in entry.actions:
			lists.append(action.effects)
	var visited := {}
	var queue: Array[MissionObjective] = objectives.duplicate()
	while not queue.is_empty():
		var node: MissionObjective = queue.pop_front()
		if visited.has(node):
			continue
		visited[node] = true
		lists.append(node.effects)
		queue.append_array(node.children)
		queue.append_array(node.optional_objectives)
	for card in overlord_cards:
		lists.append(card.effects)
	for ally in allies:
		lists.append(ally.defeat_effects)
	return lists


## The names a "which monsters" picker offers: every monster of this mission, by its own name (else its full name), sorted.
func monster_names() -> Array[String]:
	var names: Array[String] = []
	for template in collect_monster_templates():
		var monster_name: String = template.custom_name if template.custom_name != "" else template.full_name()
		if not names.has(monster_name):
			names.append(monster_name)
	names.sort()
	return names


## Every MonsterTemplate a SPAWN_MONSTERS effect anywhere in the mission carries
## (incl. effects nested inside a Test's pass/fail branches) - used to update
## their attached monster templates from the library (MonsterArchetypeLibrary).
func collect_monster_templates() -> Array[MonsterTemplate]:
	var result: Array[MonsterTemplate] = []
	for effects in _effect_lists():
		_collect_monster_templates(effects, result)
	for group in monster_groups:
		result.append_array(group.monsters)
		for spawned in group.monsters:
			_collect_monster_templates(spawned.own_effects(), result)
	return result


func _collect_monster_templates(effects: Array[Effect], into: Array[MonsterTemplate]) -> void:
	for effect in effects:
		into.append_array(effect.spawn_monsters)
		for spawned in effect.spawn_monsters:
			_collect_monster_templates(spawned.own_effects(), into)  # a monster's own "when defeated" effects may spawn more
		for nested: Array[Effect] in effect.nested_lists():
			_collect_monster_templates(nested, into)


func find_monster_group(group_id: String) -> MonsterGroup:
	if group_id == "":
		return null
	for group in monster_groups:
		if group.id == group_id:
			return group
	return null


## The monsters a SPAWN_MONSTERS effect spawns: its group's list when it points at an existing group, else its own list.
func monsters_for(effect: Effect) -> Array[MonsterTemplate]:
	var group := find_monster_group(effect.spawn_group_id)
	return group.monsters if group != null else effect.spawn_monsters


## How many Spawn Monsters effects (anywhere, incl. Test branches and monsters' "when defeated" effects) use the group.
func group_use_count(group_id: String) -> int:
	var count := 0
	for effects in _effect_lists():
		count += _count_group_uses(effects, group_id)
	for group in monster_groups:
		for spawned in group.monsters:
			count += _count_group_uses(spawned.own_effects(), group_id)
	return count


## Every effect of the mission, wherever it hangs (triggers, prop actions, objectives, a Test's branches, monsters' "when defeated" effects).
func all_effects() -> Array[Effect]:
	var found: Array[Effect] = []
	for effects in _effect_lists():
		_gather_effects(effects, found)
	for group in monster_groups:
		for spawned in group.monsters:
			_gather_effects(spawned.own_effects(), found)
	return found


func _gather_effects(effects: Array[Effect], into: Array[Effect]) -> void:
	for effect in effects:
		into.append(effect)
		for spawned in effect.spawn_monsters:
			_gather_effects(spawned.own_effects(), into)
		for nested: Array[Effect] in effect.nested_lists():
			_gather_effects(nested, into)


## How many triggers on "a monster is attacked / defeated" are narrowed down to this monster group or spawn area (one of the two ids).
func monster_trigger_count(group_id: String, spawn_id: String = "") -> int:
	return triggers.filter(func(trigger: MissionTrigger) -> bool:
		return MissionRuntime.picks_monsters(trigger) \
			and ((group_id != "" and trigger.monster_group_id == group_id) or (spawn_id != "" and trigger.monster_spawn_id == spawn_id))).size()


## How many Spawn Monsters and Wake Monsters effects (anywhere, incl. Test branches and monsters' "when defeated" effects) and monster
## triggers point at the monster spawn area - what is left dangling when the area is deleted.
func spawn_use_count(spawn_id: String) -> int:
	var count := monster_trigger_count("", spawn_id)
	for effects in _effect_lists():
		count += _count_spawn_uses(effects, spawn_id)
	for group in monster_groups:
		for spawned in group.monsters:
			count += _count_spawn_uses(spawned.own_effects(), spawn_id)
	return count


func _count_spawn_uses(effects: Array[Effect], spawn_id: String) -> int:
	var count := 0
	for effect in effects:
		if (effect.type == Effect.Type.SPAWN_MONSTERS or effect.type == Effect.Type.SPAWN_RANDOM_MONSTERS or effect.type == Effect.Type.WAKE_MONSTERS \
				or effect.type == Effect.Type.CONDITION_MONSTERS or effect.type == Effect.Type.DAMAGE_MONSTERS or effect.type == Effect.Type.MONSTER_TARGET or effect.type == Effect.Type.MONSTER_BOON or effect.type == Effect.Type.MOVE_MONSTERS) and effect.target_object_id == spawn_id:
			count += 1
		for spawned in effect.spawn_monsters:
			count += _count_spawn_uses(spawned.own_effects(), spawn_id)
		for nested: Array[Effect] in effect.nested_lists():
			count += _count_spawn_uses(nested, spawn_id)
	return count


func _count_group_uses(effects: Array[Effect], group_id: String) -> int:
	var count := 0
	for effect in effects:
		if (effect.type == Effect.Type.SPAWN_MONSTERS or effect.type == Effect.Type.SPAWN_RANDOM_MONSTERS or effect.type == Effect.Type.WAKE_MONSTERS \
				or effect.type == Effect.Type.CONDITION_MONSTERS or effect.type == Effect.Type.DAMAGE_MONSTERS or effect.type == Effect.Type.MONSTER_TARGET or effect.type == Effect.Type.MONSTER_BOON or effect.type == Effect.Type.MOVE_MONSTERS) and effect.spawn_group_id == group_id:
			count += 1
		for spawned in effect.spawn_monsters:
			count += _count_group_uses(spawned.own_effects(), group_id)
		for nested: Array[Effect] in effect.nested_lists():
			count += _count_group_uses(nested, group_id)
	return count


func get_tile(cell: Vector3i) -> TileEntry:
	return tiles.get(cell, null)


func is_walkable(cell: Vector3i) -> bool:
	var tile := get_tile(cell)
	if tile == null:
		return false
	if not tile.walkable:
		return false
	# A cell can be walkable floor but still blocked by something occupying
	# it (pillar, bookshelf, ...). Monsters are checked separately by the
	# runtime since they move during play and aren't part of mission data.
	return not occupied_cells.has(cell)


## InteractableEntry no longer carries its own blocks_los (removed
## 2026-09-10, unused - is_walkable() below never referenced the
## equivalent blocks_movement either, occupied_cells.has(cell) alone
## already blocks movement regardless of a specific flag's value). Prop-
## level LOS blocking can come back as a well-known InteractableEntry.props
## key if a real need for it ever shows up - this just reads the floor
## TileEntry's own blocks_los for now.
func blocks_los(cell: Vector3i) -> bool:
	var tile := get_tile(cell)
	return tile != null and tile.blocks_los


## `only_visible` (the Player): props that are not shown right now (hidden by their own flag or their stage, e.g. a
## ladder that a Show Object effect reveals later) are not there yet and must not take the click away from
## whatever IS shown on the same square.
func get_interactable_at(cell: Vector3i, only_visible: bool = false) -> InteractableEntry:
	var owners := prop_owners_at(cell)
	if only_visible:
		var shown: Array = []
		for id: String in owners:
			var entry := find_interactable(id)
			if entry != null and is_effectively_visible(entry):
				shown.append(id)
		owners = shown
	if owners.is_empty():
		return null
	return find_interactable(resolve_prop_priority(owners))


## The ids of every prop whose footprint currently covers `cell` - empty if nothing does. Order is placement order (see
## FootprintRegistry.mark_occupied()), not priority - see resolve_prop_priority() for picking "the" one to act on.
## An occupancy index from an older file (origin cells instead of ids, or a bare single owner) is rebuilt from the props first.
func prop_owners_at(cell: Vector3i) -> Array:
	if not occupied_cells.has(cell):
		return []
	var value = occupied_cells[cell]
	if not (value is Array) or (not value.is_empty() and not (value[0] is String)):
		rebuild_prop_occupancy()
		return occupied_cells.get(cell, [])
	return value


## Rebuilds occupied_cells from the props (and gives a prop without an id one). Run on load (MissionIO, LayeredMap.apply_mission()), so an
## index saved in an older shape, or one that went stale, never matters.
func rebuild_prop_occupancy() -> void:
	occupied_cells.clear()
	for entry in interactables:
		FootprintRegistry.mark_occupied(self, entry)


## Picks the single "most specific" prop id out of a non-empty list of overlapping owners (see prop_owners_at()) - for every caller
## that needs exactly one: get_interactable_at() above, the Creator's select/erase, and the Player's hover/drop hit-test. Smallest
## footprint wins (a gate wins over the archway it sits in, with no authoring); ties go to the most recently placed (last in
## `owners`). Callers must check prop_owners_at().is_empty() first.
func resolve_prop_priority(owners: Array) -> String:
	var best: String = owners[0]
	var best_size := _prop_footprint_size(best)
	for i in range(1, owners.size()):
		var candidate: String = owners[i]
		var size := _prop_footprint_size(candidate)
		if size <= best_size:
			best = candidate
			best_size = size
	return best


func _prop_footprint_size(id: String) -> int:
	var entry := find_interactable(id)
	return entry.footprint.size() if entry != null else 999999


## The placed prop with this id, or null.
func find_interactable(id: String) -> InteractableEntry:
	if id == "":
		return null
	for entry in interactables:
		if entry.id == id:
			return entry
	return null


## Returns every LEVEL_LINK interactable usable FROM the given cell (i.e.
## cell matches link_from_cell, or link_to_cell if the link is
## bidirectional). Movement logic should check this explicitly rather than
## assuming any adjacency between cells at different Y - stairs/ledges are
## deliberate connections, not automatic neighbors.
func get_level_links_from(cell: Vector3i) -> Array[InteractableEntry]:
	var links: Array[InteractableEntry] = []
	for entry in interactables:
		if entry.type != InteractableEntry.Type.LEVEL_LINK:
			continue
		if entry.link_from_cell == cell:
			links.append(entry)
		elif entry.link_bidirectional and entry.link_to_cell == cell:
			links.append(entry)
	return links


## Whether `node` should actually be rendered right now - `node.visible`
## AND every ancestor MissionGroup's own `visible`, walking `parent_id`.
## Pure derived-view query, same category as get_interactable_at()/
## get_component_usage() above - no runtime state involved, just what the
## CURRENT data says. The one canonical implementation, reused by both
## LayeredMap's Player-only paint-skip (see that script's
## respect_visibility) and get_stage_requirements() below, so a "should
## this actually show up" question is only ever answered one way.
func is_effectively_visible(node: OutlineNode) -> bool:
	if not node.visible:
		return false
	if table_of(node) != active_table_id:
		return false  # it belongs to a Table that is not on the table right now
	var walk := node.parent_id
	var guard := groups.size() + 1  # defends against a corrupted/cyclic parent_id chain
	while walk != "" and guard > 0:
		var group := _find_group(walk)
		if group == null:
			break
		if not group.visible:
			return false
		walk = group.parent_id
		guard -= 1
	return true


## True if `node` sits under `group_id` anywhere in its parent_id ancestor
## chain (not just a direct child) - so a stage's requirements/reveal
## include nested subgroups' members too.
func _belongs_to_group_or_descendant(node: OutlineNode, group_id: String) -> bool:
	var walk := node.parent_id
	var guard := groups.size() + 1
	while walk != "" and guard > 0:
		if walk == group_id:
			return true
		var group := _find_group(walk)
		if group == null:
			break
		walk = group.parent_id
		guard -= 1
	return false


func _find_group(group_id: String) -> MissionGroup:
	for group in groups:
		if group.id == group_id:
			return group
	return null


## Everything a designer needs to physically place to build `group_id`
## (recursively, including nested subgroups), bucketed by
## floor/underlay/pillar/prop and counted by raw mesh_item_name - see
## MissionPlayer.show_stage(), the caller. Only counts entries that are
## currently is_effectively_visible() - a nested subgroup separately
## marked hidden isn't listed yet, its own future Show Stage reveals it.
## Pillars are split out of interactables via
## FootprintRegistry.allows_fine_placement() - the existing exact-name
## check for the pillar meshes (tall/mini/medium), reused rather than
## re-derived. Counts by raw mesh name rather than ComponentInventory's
## physical-group key - simpler, and every floor tile's placeholder
## MAX_COUNTS caps it at 1 physical copy today anyway, so grouping
## wouldn't currently change anything there; pillars (where counts > 1
## genuinely matter) are already summed correctly by raw mesh name alone.
func get_stage_requirements(group_id: String) -> Dictionary:
	var result := {"floor": {}, "underlay": {}, "pillar": {}, "prop": {}}
	for placement in floor_placements:
		if _belongs_to_group_or_descendant(placement, group_id) and is_effectively_visible(placement):
			var bucket: Dictionary = result["floor"]
			bucket[placement.mesh_item_name] = bucket.get(placement.mesh_item_name, 0) + 1
	for placement in underlay_placements:
		if _belongs_to_group_or_descendant(placement, group_id) and is_effectively_visible(placement):
			var bucket: Dictionary = result["underlay"]
			bucket[placement.mesh_item_name] = bucket.get(placement.mesh_item_name, 0) + 1
	for entry in interactables:
		if not _belongs_to_group_or_descendant(entry, group_id) or not is_effectively_visible(entry):
			continue
		var bucket_name := "pillar" if FootprintRegistry.allows_fine_placement(entry.mesh_item_name) else "prop"
		var bucket: Dictionary = result[bucket_name]
		bucket[entry.mesh_item_name] = bucket.get(entry.mesh_item_name, 0) + 1
	return result


## Finds the placed floor entry directly under a spawn tile-square, and
## returns the distinct MissionGroup ids covering `player_spawn_cells` -
## "the group containing the tile that has the start position", used to
## auto-reveal the starting room before round 1. Spawn cells are
## TILE-SQUARE coordinates (see player_spawn_cells' own doc); converted to
## their near-corner FINE cell with the exact same formula
## LayeredMap.get_tile_square_world_corners() uses, then looked up in
## floor_occupied_cells to find the covering placement. A spawn tile with
## no floor placed under it, or one that isn't in any group (parent_id ==
## ""), contributes nothing - "no stage to reveal" is a valid, silent
## no-op. Normally resolves to exactly one group (the intended starting
## room); more than one is returned as-is for the caller to loop over,
## not specially handled here.
func find_starting_group_ids() -> Array[String]:
	var ids: Array[String] = []
	var cpt := FootprintRegistry.CELLS_PER_TILE
	for spawn_cell in player_start_cells_of(active_table_id):  # the start squares of the Table that is on the table
		var near_fine_cell := Vector3i(spawn_cell.x * cpt - cpt, spawn_cell.y, spawn_cell.z * cpt - cpt)
		if not floor_occupied_cells.has(near_fine_cell):
			continue
		var origin: Vector3i = floor_occupied_cells[near_fine_cell]
		var placement := _find_floor_placement_at(origin)
		if placement == null or placement.parent_id == "" or placement.parent_id == active_table_id:
			continue
		if not ids.has(placement.parent_id):
			ids.append(placement.parent_id)
	return ids


func _find_floor_placement_at(origin_cell: Vector3i) -> TilePlacement:
	for placement in floor_placements:
		if placement.origin_cell == origin_cell:
			return placement
	return null
