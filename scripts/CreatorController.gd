class_name CreatorController
extends Node3D

## In-game paint tool for the Mission Creator - the "mimic GridMap's own
## paint panel, but as an actual game feature" piece. Attach as a sibling of
## LayeredMap (or anywhere in the same scene) and wire up the exports.
##
## CONTROLS (temporary, keyboard-only until a real palette UI exists):
##   D                  - toggle Draw mode (see draw_mode below) - starts OFF
##                        (Select mode), so painting is something you opt
##                        into rather than the permanent default (requested
##                        2026-09-10, it used to always be in draw mode).
##   Left-click         - in Draw mode: place the currently selected mesh at
##                        the hovered cell. In Select mode: pick whatever's
##                        under the cursor and report it via object_picked()
##                        - see select_at_cursor(). CreatorOutline.gd listens
##                        and selects/scrolls to the matching tree item.
##   Shift + Left-click - in Draw mode only: erase whatever's at the hovered
##                        cell.
##   Ctrl+Z             - undo, Ctrl+Shift+Z - redo (OperationHistory.gd,
##                        requested 2026-09-10). Handled here rather than
##                        on OperationHistory.gd's own node - see that
##                        script's doc comment for why.
##
## Hover/placement snaps to tile-square ("game unit") resolution for
## everything except pillars - see FootprintRegistry.allows_fine_placement()
## and _snap_to_tile_square_far_corner(). Pillars alone keep GridMap's raw
## fine-cell resolution, since they genuinely place at tile-square
## intersections rather than centered on one square - that's the actual
## reason CELLS_PER_TILE subdivides cell_size below tile-square scale.
##   , / .              - cycle selected mesh backward/forward within the
##                        current layer FILTER (see below)
##   R                  - rotate the selection 90 degrees before placing
##   L                  - cycle which layer , / . browses: Floor -> Prop -> Underlay
##   Page Up/Down       - move the painting level (Y) up/down
##   O                  - toggle occupancy overlay
##   N                  - toggle tile name labels (mesh_item_name at each origin cell -
##                        mainly useful now that many floor tiles share a generic
##                        material and can't be told apart by looks alone)
##   P                  - toggle player-spawn PAINT mode: left-click TOGGLES the
##                        hovered tile-square in/out of mission.player_spawn_cells
##                        (independent of the normal mesh paint/erase - no mesh
##                        needs to be selected). The yellow overlay itself - see
##                        LayeredMap.set_spawn_overlay_cells() - is always visible
##                        whenever spawn cells exist, not just while P is active;
##                        P only toggles whether clicking edits it. Hides the
##                        normal mesh ghost preview while active - unrelated tool,
##                        unrelated hover target, confusing to see both at once.
##   M                  - toggle Move mode (new 2026-09-18, see move_mode below):
##                        left-click-DRAG an already-placed object/floor/underlay
##                        tile to relocate it - mouse-down picks it up
##                        (_start_move_drag()), a ghost preview of the SAME mesh
##                        follows the cursor while held, mouse-up commits the
##                        move at wherever it's released (_finish_move_drag() ->
##                        LayeredMap.move_node()). The original stays exactly
##                        where it was until release - nothing is touched if the
##                        drag ends over an invalid/occupied target. Mutually
##                        exclusive with D/P - whichever of D/P/M turns on turns
##                        the other two off (see set_move_mode()).
##
## NOTE: mesh cycling deliberately does NOT use Tab - Tab is Godot's
## built-in ui_focus_next action, and now that this scene has real Button
## nodes (Save/Load/New), Tab gets consumed by UI focus navigation before
## _unhandled_input ever sees it.
##
## IMPORTANT: L only changes which meshes Tab offers to browse - it does
## NOT determine where a placed item actually lands. All three GridMaps
## share one MeshLibrary, so nothing physically stops you selecting a prop
## mesh while L is still on "Floor". The actual destination grid is always
## derived from the SELECTED MESH ITSELF via FootprintRegistry.get_layer()
## (see _target_grid() below) - a pillar always lands in PropGridMap no
## matter what L is set to. If a mesh is showing up in the wrong physical
## layer, the fix is in FootprintRegistry.MESH_LAYER / get_layer(), not here.
##
## ARCHITECTURE NOTE: mesh selection goes through select_mesh() /
## cycle_mesh() / select_layer() - these are the only things that touch
## current_mesh_index/current_layer. A future palette UI should call these
## SAME methods (e.g. a button's "pressed" signal calling select_mesh("2a"))
## rather than reaching into this script's state directly, so keyboard
## cycling and UI buttons never disagree about what's selected.

@export var layered_map: LayeredMap
@export var operation_history: OperationHistory  ## records every mutation below for undo/redo - see that script's own doc comment
@export var camera: Camera3D  ## leave unset to auto-grab the viewport's active camera
@export var ghost_color: Color = Color(0.2, 1.0, 0.4, 0.45)
@export var grid_overlay_color: Color = Color(1.0, 1.0, 1.0, 0.15)
@export var grid_overlay_radius: int = 15  ## cells shown in each direction from the hovered cell
@export var origin_overlay_color: Color = Color(0.173, 0.529, 0.431, 0.627)
@export var floor_occupancy_color: Color = Color(0.2, 0.6, 1.0, 0.9)
@export var prop_occupancy_color: Color = Color(1.0, 0.4, 0.2, 0.9)
@export var underlay_occupancy_color: Color = Color(0.7, 0.2, 1.0, 0.9)
@export var selection_highlight_color: Color = Color(1.0, 1.0, 1.0, 0.9)



enum PaintLayer { FLOOR, PROP, UNDERLAY }

## Emitted whenever selection state actually changes, from whichever path
## caused it (keyboard cycling OR a future/present palette UI calling
## select_mesh()/select_layer() directly) - a UI palette should listen to
## these rather than polling, so it never drifts out of sync with keyboard
## input still working side by side.
signal layer_changed(layer: PaintLayer)
signal mesh_changed(mesh_name: String)

## Fires whenever draw_mode is flipped (D key, or set_draw_mode() called
## directly) - same "controller emits, UI listens" convention as
## layer_changed/mesh_changed above.
signal draw_mode_changed(enabled: bool)

## Same idea for spawn_paint_mode (set_spawn_paint_mode(); no hotkey since 2026-11-06) -
## CreatorPalette.gd's "Misc" tab / Player Start tool button (requested
## 2026-09-10, replacing an earlier toolbar-button idea - see claude.md)
## listens to this to stay in sync with the hotkey, same as draw_mode above.
signal spawn_paint_mode_changed(enabled: bool)

## Same idea for monster_spawn_paint_mode (new 2026-09-19) - draws
## MissionData.monster_spawns cells, red instead of yellow.
signal monster_spawn_paint_mode_changed(enabled: bool)
signal los_blocker_paint_mode_changed(enabled: bool)
signal active_los_blocker_changed(id: String)
signal highlight_paint_mode_changed(enabled: bool)
signal active_highlight_area_changed(id: String)
signal active_monster_spawn_changed(id: String)

## Same idea for move_mode (M key, or set_move_mode() - new 2026-09-18) -
## see move_mode's own doc below for what the mode actually does.
signal move_mode_changed(enabled: bool)

## Same "controller emits, UI listens" convention as draw_mode_changed/
## spawn_paint_mode_changed above - CreatorOutline.gd's "Working group:"
## dropdown listens so it stays in sync regardless of what triggered a
## change (a dropdown pick, or a reset when the current working group gets
## deleted - see that script's _delete_group()).
signal working_group_changed(group_id: String)

## Select mode's result - left-click while draw_mode is off resolves
## whatever's under the cursor via select_at_cursor() and reports it here
## instead of painting/erasing anything. `kind` is "object" (an
## InteractableEntry) / "floor" / "underlay" (a TilePlacement) - matching
## the vocabulary CreatorOutline.gd's own tree-item metadata already uses.
## CreatorOutline.gd is the intended listener (selects + scrolls to the
## matching tree item) - this script deliberately doesn't know that class
## exists, same one-directional "controller emits, UI listens" convention.
signal object_picked(kind: String, id: String)
## Same as object_picked, but Ctrl was held: add the piece to the selection (or remove it again) instead of replacing the selection.
signal object_toggled(kind: String, id: String)

## Fire whenever the matching debug overlay is toggled, from EITHER path
## (hotkey or the new `View` menu, requested 2026-09-10 so `O`/`N` are no
## longer "magic" keyboard-only toggles - the hotkeys still work, they
## just now route through set_occupancy_overlay()/set_tile_labels() same
## as the menu does, so neither path can drift out of sync with the
## other - same "controller emits, UI listens" convention as
## layer_changed/mesh_changed/draw_mode_changed above).
signal occupancy_overlay_changed(enabled: bool)
signal tile_labels_changed(enabled: bool)
signal grid_overlay_changed(enabled: bool)

## The reference grid drawn around the hovered square (View menu > Grid). On by default, as it always was.
var show_grid_overlay: bool = true

## Whether left-click paints/erases (true) or selects an object for the
## outline tree (false, see object_picked above) - see set_draw_mode().
## Starts OFF: requested 2026-09-10, painting used to be the permanent
## default with no way to leave it.
var draw_mode: bool = false

## Whether left-click-drag picks up an already-placed object/floor/
## underlay tile and moves it to wherever the mouse releases (new
## 2026-09-18, M key or set_move_mode()) - see _start_move_drag()/
## _finish_move_drag() for the actual drag mechanism. Mutually exclusive
## with draw_mode/spawn_paint_mode, enforced INSIDE the three setters
## themselves (set_draw_mode()/set_spawn_paint_mode()/set_move_mode() each
## turn the other two off when switching itself on) - draw_mode/
## spawn_paint_mode used to rely on every CALLER remembering to clear the
## other one (see CreatorPalette.gd's click handlers), which stopped being
## safe to assume once a THIRD overlapping tool-mode bool existed with no
## caller managing all three at once (a bare hotkey, same as D/P always
## were).
var move_mode: bool = false

## The group any NEW placement's parent_id gets set to (empty = mission
## root, same as before this feature existed) - lets a designer focus on
## filling in one room at a time without manually re-parenting every
## object afterward. See CreatorOutline.gd's "Working group:" dropdown,
## the UI for this, and LayeredMap.sync_prop_cell()/rebuild_floor_tiles()/
## rebuild_underlay_tiles(), which this actually gets threaded into.
var working_group_id: String = ""

## Whether CreatorPalette's mesh grid shows exhausted meshes (greyed out,
## click-to-locate) or just leaves them out entirely - see CreatorPalette.
## _rebuild_mesh_grid(). Lives here (not on CreatorPalette itself) so the
## toolbar checkbox that controls it (CreatorToolbar.gd) and the palette
## that reads it stay decoupled, same "controller emits, UI listens"
## convention as draw_mode/working_group_id above.
var show_unavailable_meshes: bool = false
signal show_unavailable_meshes_changed(enabled: bool)

var current_layer: PaintLayer = PaintLayer.FLOOR
var current_level: int = 0
var current_mesh_index: int = 0
var current_quarter_turn: int = 0  # 0-3, see _quarter_turn_orientations

var _quarter_turn_orientations: Array[int] = []
var _ghost: MeshInstance3D
var _grid_overlay: MeshInstance3D
var _grid_overlay_mesh: ImmediateMesh
var _origin_overlay: MeshInstance3D
var _origin_overlay_mesh: ImmediateMesh
var _occupancy_overlay: MeshInstance3D
var _occupancy_overlay_mesh: ImmediateMesh
var show_occupancy_overlay: bool = false

## The selected object/tile's outline - see highlight_footprint()/
## clear_selection_highlight(), called by CreatorOutline.gd whenever
## selection changes.
var _selection_highlight: MeshInstance3D
var _selection_highlight_mesh: ImmediateMesh

var _tile_labels_container: Node3D
var show_tile_labels: bool = false

var spawn_paint_mode: bool = false
## Draws the squares of the ACTIVE PlayerStart (see active_player_start_id).
## Same tool shape as monster_spawn_paint_mode below (shares its hover/ghost), but each
## left-click toggles a MonsterSpawn entry in mission.monster_spawns
## (one per tile-square, `cell`) instead of a PlayerStart square.
## Mutually exclusive with draw/spawn/move - enforced in all four setters.
var monster_spawn_paint_mode: bool = false
## Which PlayerStart the Player Start tool draws into, see set_active_player_start(). Tool state, not undo-tracked.
var active_player_start_id: String = ""
signal active_player_start_changed(id: String)
## Which MonsterSpawn the monster spawn tool draws into, see
## set_active_monster_spawn().
var active_monster_spawn_id: String = ""
## Draws the squares of the ACTIVE LosBlocker (virtual line-of-sight walls, e.g. to stop shots across open space). Shares the spawn tools'
## hover/ghost; mutually exclusive with draw/spawn/monster spawn/move like they are. Set from the Palette's Misc tab (no hotkey).
var los_blocker_paint_mode: bool = false
## Draws the squares of the ACTIVE HighlightArea (floor squares a Highlight Area effect lights up for the table). Same sharing and exclusivity as the
## LOS blocker tool; set from the Palette's Misc tab.
var highlight_paint_mode: bool = false
## Which HighlightArea the tool draws into, see set_active_highlight_area().
var active_highlight_area_id: String = ""

## What the Draw tool (the toolbar's Draw button / the D key) draws: a mesh from the Palette, Player Start squares, the active monster spawn's
## tiles or the active LOS blocker's squares. Each of those is still its own paint mode underneath (so the Player Start hotkey P etc. keep
## working); this only remembers which one "Draw" means. Turning any of them on sets it. Tool state, not undo-tracked.
enum DrawTarget { MESH, PLAYER_START, MONSTER_SPAWN, LOS_BLOCKER, HIGHLIGHT_AREA }
var draw_target: DrawTarget = DrawTarget.MESH
signal draw_target_changed(target: int)
## Which LosBlocker the tool draws into, see set_active_los_blocker().
var active_los_blocker_id: String = ""
var _spawn_hovered_cell: Vector3i = Vector3i.ZERO
var _spawn_has_hover: bool = false
var _spawn_ghost: MeshInstance3D
var _spawn_ghost_mesh: ImmediateMesh

var _hovered_cell: Vector3i = Vector3i.ZERO
var _has_hover: bool = false

## Move mode's own drag state - see _start_move_drag()/_finish_move_drag().
## _move_dragging_id == "" means nothing is currently picked up (move_mode
## can be on with nothing held yet - the drag only starts on mouse-down
## over an existing placed object/tile). While dragging, the original stays
## exactly where it is on the GridMap/in MissionData - only _move_ghost
## (a preview, same idea as the normal draw-mode ghost) follows the mouse;
## the real move only happens on release, via LayeredMap.move_node().
var _move_dragging_kind: String = ""  # "object" / "floor" / "underlay" - object_picked()'s vocabulary
var _move_dragging_id: String = ""  # OutlineNode.id of whatever's picked up
var _move_drag_grid: GridMap = null
var _move_drag_origin_cell: Vector3i = Vector3i.ZERO
var _move_drag_turn: int = 0  ## the dragged piece's quarter turns (0-3)
var _move_drag_mesh_name: String = ""
var _move_hovered_cell: Vector3i = Vector3i.ZERO
var _move_has_hover: bool = false
var _move_ghost: MeshInstance3D


## Read-only accessors for whatever's currently hovered - CreatorStatusBar.gd
## polls these every frame (same "update every _process() tick" style
## _update_hover() itself already uses, just read from a different class,
## rather than a signal - a continuously-changing value while the mouse
## moves reads more naturally as polled state than an event).
##
## Returns the tile-square ("game unit") coordinate, not the raw fine
## GridMap cell - FootprintRegistry.fine_cell_to_tile_square() is the same
## conversion CreatorController's own spawn-cell paint mode already uses to
## show a designer something in the unit they actually think in, rather
## than GridMap's twice-as-fine internal resolution.
func get_hovered_cell() -> Vector3i:
	return FootprintRegistry.fine_cell_to_tile_square(_hovered_cell)


## The hovered spot as a GAME POSITION (see FootprintRegistry's "Game
## position" doc): the near corner of the pointed-at tile, or - while a
## pillar is selected - the half-unit spot it would occupy.
func get_hovered_game_position() -> Vector3:
	var mesh_name := _current_mesh_name()
	if mesh_name != "" and FootprintRegistry.allows_fine_placement(mesh_name):
		return FootprintRegistry.placed_game_position(_hovered_cell, FootprintRegistry.get_footprint(mesh_name))
	return FootprintRegistry.tile_square_to_game_position(FootprintRegistry.fine_cell_to_tile_square(_hovered_cell))


func has_hover() -> bool:
	return _has_hover


var _setup_done := false  ## _ready() builds the overlays one frame late; _process() must not touch them before that


func _ready() -> void:
	# Wait one frame so every node's own _ready() (including LayeredMap's
	# @onready floor_grid/prop_grid) has definitely run first,
	# regardless of sibling order in the scene tree - otherwise this only
	# works by accident depending on where CreatorController happens to
	# sit relative to LayeredMap.
	await get_tree().process_frame
	_compute_quarter_turn_orientations()
	_setup_ghost()
	_setup_grid_overlay()
	_setup_origin_overlay()
	_setup_occupancy_overlay()
	_setup_selection_highlight()
	_setup_tile_labels()
	_setup_spawn_ghost()
	_setup_move_ghost()
	if camera == null:
		camera = get_viewport().get_camera_3d()

	# Always visible (not gated behind P/spawn_paint_mode) - useful to see
	# the spawn area at a glance while doing other editing, not just while
	# actively drawing it. set_spawn_overlay_visible() already no-ops to
	# invisible when there's no geometry, so this is a safe no-op on a
	# mission with no spawn cells authored yet.
	layered_map.refresh_start_overlay()
	layered_map.set_spawn_overlay_visible(true)
	layered_map.refresh_monster_spawn_overlay()
	layered_map.refresh_blocker_overlay()
	layered_map.refresh_highlight_overlay()
	_setup_done = true


## Computes the real GridMap orientation index for each of the four flat
## Y-axis quarter turns at runtime (0/90/180/270). Basis itself doesn't
## expose an orthogonal-index lookup to GDScript - GridMap does, via
## get_orthogonal_index_from_basis(), so we borrow any GridMap instance
## purely for that calculation.
func _compute_quarter_turn_orientations() -> void:
	_quarter_turn_orientations.clear()
	var reference_grid := layered_map.floor_grid
	for i in 4:
		var basis := Basis(Vector3.UP, deg_to_rad(90.0 * i))
		_quarter_turn_orientations.append(reference_grid.get_orthogonal_index_from_basis(basis))


func _setup_ghost() -> void:
	_ghost = MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.albedo_color = ghost_color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost.material_override = material
	_ghost.visible = false
	add_child(_ghost)


func _setup_grid_overlay() -> void:
	_grid_overlay_mesh = ImmediateMesh.new()
	_grid_overlay = MeshInstance3D.new()
	_grid_overlay.mesh = _grid_overlay_mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = grid_overlay_color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.disable_ambient_light = true
	_grid_overlay.material_override = material
	_grid_overlay.visible = false
	add_child(_grid_overlay)
	
func _setup_origin_overlay() -> void:
	_origin_overlay_mesh = ImmediateMesh.new()
	_origin_overlay = MeshInstance3D.new()
	_origin_overlay.mesh = _origin_overlay_mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = origin_overlay_color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.disable_ambient_light = true
	_origin_overlay.material_override = material
	_origin_overlay.visible = false
	add_child(_origin_overlay)


func _setup_selection_highlight() -> void:
	_selection_highlight_mesh = ImmediateMesh.new()
	_selection_highlight = MeshInstance3D.new()
	_selection_highlight.mesh = _selection_highlight_mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = selection_highlight_color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.disable_ambient_light = true
	_selection_highlight.material_override = material
	_selection_highlight.visible = false
	add_child(_selection_highlight)


## Same idea as the normal mesh ghost preview, so spawn-paint mode "behaves
## like floors/props" instead of leaving you to guess which tile-square a
## click will land on - filled, in ghost_color (the same green as the
## normal ghost), one tile-square at the hovered cell. Uses
## LayeredMap.get_tile_square_world_corners() - the exact same corner math
## the actual placed overlay (LayeredMap._add_spawn_quad) uses, so preview
## and placement can never disagree.
func _setup_spawn_ghost() -> void:
	_spawn_ghost_mesh = ImmediateMesh.new()
	_spawn_ghost = MeshInstance3D.new()
	_spawn_ghost.mesh = _spawn_ghost_mesh
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.disable_ambient_light = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_spawn_ghost.material_override = material
	_spawn_ghost.visible = false
	add_child(_spawn_ghost)


## Move mode's drag preview - unlike _spawn_ghost (a flat quad, since spawn
## cells have no mesh of their own), this shows the ACTUAL mesh being
## dragged, same solid-preview idea as the normal draw-mode _ghost - so
## it's obvious what's being moved and how it's currently oriented. `.mesh`
## gets set per-drag in _start_move_drag() (whatever the picked-up item's
## MeshLibrary item is), not here.
func _setup_move_ghost() -> void:
	_move_ghost = MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.albedo_color = ghost_color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_move_ghost.material_override = material
	_move_ghost.visible = false
	add_child(_move_ghost)


const PAINT_LAYER_NAMES: Array[String] = ["floor", "prop", "underlay"]


func _setup_occupancy_overlay() -> void:
	_occupancy_overlay_mesh = ImmediateMesh.new()
	_occupancy_overlay = MeshInstance3D.new()
	_occupancy_overlay.mesh = _occupancy_overlay_mesh
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.disable_ambient_light = true
	_occupancy_overlay.material_override = material
	_occupancy_overlay.visible = false
	add_child(_occupancy_overlay)


func _setup_tile_labels() -> void:
	_tile_labels_container = Node3D.new()
	_tile_labels_container.visible = false
	add_child(_tile_labels_container)


## Shows the mesh_item_name (plus a direction arrow) of every placed
## floor/underlay/prop piece, centered on the piece's actual footprint,
## not just its origin cell - see _add_tile_label(). Mainly useful now that
## many floor tile faces share the same generic material (flagstone/grass/
## dirt/wood planks) and can no longer be told apart by looks alone.
## Rebuilt on toggle and after edits
## (see _sync_after_edit()), NOT every frame like the occupancy overlay -
## that one's cheap ImmediateMesh geometry, but this creates real Label3D
## scene nodes, which would be wasteful to tear down and recreate 60x/sec.
func _rebuild_tile_labels() -> void:
	for child in _tile_labels_container.get_children():
		child.queue_free()

	var mission := layered_map.mission
	for placement in mission.floor_placements:
		_add_tile_label(layered_map.floor_grid, placement.origin_cell, placement.mesh_item_name)
	for placement in mission.underlay_placements:
		_add_tile_label(layered_map.underlay_grid, placement.origin_cell, placement.mesh_item_name)
	for entry in mission.interactables:
		_add_tile_label(layered_map.prop_grid, entry.origin_cell, entry.mesh_item_name)


func _add_tile_label(grid: GridMap, origin_cell: Vector3i, mesh_name: String) -> void:
	var basis := grid.get_cell_item_basis(origin_cell)

	# Same trick used to build occupied_cells (see LayeredMap._write_tile_footprint()
	# / sync_prop_cell()) - the origin cell is only ever ONE corner of a footprint
	# (far-corner convention), so a label placed there for anything bigger than 1x1
	# reads as floating off the piece instead of sitting on it. Expanding+rotating
	# the real footprint and averaging its cells gives the shape's actual center.
	var footprint := FootprintRegistry.rotate_footprint(FootprintRegistry.get_footprint(mesh_name), basis)
	var cell_size := grid.cell_size
	var centroid_cells := Vector3.ZERO
	for offset in footprint:
		centroid_cells += Vector3(offset) + Vector3(0.5, 0.0, 0.5)  # +0.5: cell corner -> cell center
	centroid_cells /= footprint.size()

	# One label at the shape's center - text carries both the name and a
	# direction arrow (same forward-vector check FootprintRegistry.
	# _quarter_turns_from_basis() uses internally to pick a rotation). A
	# second Label3D positioned independently at the raw origin cell isn't
	# worth it: that cell is only ever ONE tiny fine-cell-sized corner of the
	# footprint (same reason the name needed the centroid fix above), so it
	# reads as floating off to the side of the piece instead of on it.
	var label := Label3D.new()
	label.text = "%s %s" % [_direction_arrow(basis), mesh_name]
	label.font_size = 64
	label.outline_size = 12
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true  # always readable, never hidden behind geometry
	# map_to_local() returns the cell's CORNER (Center X/Y/Z are off project-wide).
	var local_pos: Vector3 = grid.map_to_local(origin_cell) + Vector3(centroid_cells.x * cell_size.x, 0.3, centroid_cells.z * cell_size.z)
	label.global_transform = grid.global_transform * Transform3D(Basis.IDENTITY, local_pos)
	_tile_labels_container.add_child(label)


## Forward-facing arrow glyph for a cell's orientation Basis. Mirrors the
## same quarter-turn thresholds as FootprintRegistry._quarter_turns_from_basis()
## (kept private there, since it only needs to feed rotate_footprint) so the
## printed arrow always agrees with which way the footprint was actually rotated.
func _direction_arrow(basis: Basis) -> String:
	var forward := basis * Vector3.FORWARD
	if forward.z < -0.5:
		return "↑"
	elif forward.x < -0.5:
		return "←"
	elif forward.z > 0.5:
		return "↓"
	else:
		return "→"


func _current_grid() -> GridMap:
	match current_layer:
		PaintLayer.FLOOR:
			return layered_map.floor_grid
		PaintLayer.PROP:
			return layered_map.prop_grid
		PaintLayer.UNDERLAY:
			return layered_map.underlay_grid
	return layered_map.floor_grid


## Resolves the ACTUAL destination grid for the currently selected mesh,
## via FootprintRegistry.get_layer() - this is what placement/erase/hover/
## ghost all use, so a prop always lands in PropGridMap regardless of
## current_layer. current_layer only affects which meshes cycle_mesh()
## offers (see get_available_mesh_names below); it never determines where
## something is actually painted.
func _target_grid() -> GridMap:
	var mesh_name := _current_mesh_name()
	if mesh_name == "":
		return _current_grid()  # nothing selected yet - fall back to the browse filter
	return _grid_for_mesh(mesh_name)


func _grid_for_mesh(mesh_name: String) -> GridMap:
	match FootprintRegistry.get_layer(mesh_name):
		"floor":
			return layered_map.floor_grid
		"underlay":
			return layered_map.underlay_grid
		_:
			return layered_map.prop_grid


## Finds the first placed instance of mesh_name anywhere in the current
## mission and jumps the camera to it - the counterpart to select_mesh()
## for CreatorPalette's "show unavailable, click to locate" mode (an
## exhausted-inventory mesh can't be selected for painting, so locating
## where it's already used is the only useful click left). Returns false
## if nothing is placed yet (nothing to jump to).
func locate_mesh(mesh_name: String) -> bool:
	var found := false
	var origin_cell := Vector3i.ZERO

	match FootprintRegistry.get_layer(mesh_name):
		"prop":
			for entry in layered_map.mission.interactables:
				if entry.mesh_item_name == mesh_name:
					origin_cell = entry.origin_cell
					found = true
					break
		"underlay":
			for placement in layered_map.mission.underlay_placements:
				if placement.mesh_item_name == mesh_name:
					origin_cell = placement.origin_cell
					found = true
					break
		_:  # floor
			for placement in layered_map.mission.floor_placements:
				if placement.mesh_item_name == mesh_name:
					origin_cell = placement.origin_cell
					found = true
					break

	if not found:
		return false

	_jump_camera_to(_grid_for_mesh(mesh_name), origin_cell)
	return true


## Jumps the camera straight to a specific placed object's origin cell -
## the precise counterpart to locate_mesh() above, which only finds the
## FIRST instance of a given mesh name and so can't distinguish between
## several props sharing a mesh. Used by CreatorOutline.gd ("select in
## the tree -> find it in the world"). Defaults to prop_grid since
## interactables are always painted there regardless of
## InteractableEntry.type (see LayeredMap.sync_prop_cell()) - pass grid
## explicitly for a floor/underlay TilePlacement instead, which live on
## their own separate GridMaps.
func jump_to_cell(origin_cell: Vector3i, grid: GridMap = null) -> void:
	_jump_camera_to(grid if grid != null else layered_map.prop_grid, origin_cell)


func _jump_camera_to(grid: GridMap, origin_cell: Vector3i) -> void:
	var world_pos: Vector3 = grid.to_global(grid.map_to_local(origin_cell))
	if camera is FreeLookCamera:
		(camera as FreeLookCamera).jump_to(world_pos)


## Draws a white outline around the actual SHAPE of a placed object/tile's
## footprint (not a bounding box - the true perimeter, so an irregular
## piece like "18a" reads correctly) - called by CreatorOutline.gd
## whenever selection changes, requested 2026-09-10 ("a whitish ticker
## line of the shape outline... is that feasible?"). `footprint` is cell
## offsets from `origin_cell`, same convention as InteractableEntry.footprint/
## FootprintRegistry.get_footprint() - the caller is responsible for
## resolving it (InteractableEntry already stores its own, a TilePlacement
## needs FootprintRegistry.get_footprint()+rotate_footprint() same as
## LayeredMap.sync_prop_cell()/_write_tile_footprint() do).
func highlight_footprint(origin_cell: Vector3i, footprint: Array[Vector3i], grid: GridMap) -> void:
	highlight_footprints([{"origin": origin_cell, "footprint": footprint, "grid": grid}])


## Several pieces at once (a multi-selection): each entry is {"origin": Vector3i, "footprint": Array[Vector3i], "grid": GridMap},
## and every piece gets its own outline.
func highlight_footprints(pieces: Array) -> void:
	if pieces.is_empty():
		clear_selection_highlight()
		return
	_selection_highlight_mesh.clear_surfaces()
	_selection_highlight_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for piece in pieces:
		var grid: GridMap = piece["grid"]
		var origin_cell: Vector3i = piece["origin"]
		var lift := Vector3(0, _selection_highlight_lift(grid), 0)
		if not (piece["footprint"] as Array).is_empty():
			lift.y += layered_map.raise_at(origin_cell + (piece["footprint"] as Array)[0])
		for edge in _footprint_boundary_edges(piece["footprint"]):
			var a: Vector3 = grid.to_global(grid.map_to_local(origin_cell + edge[0])) + lift
			var b: Vector3 = grid.to_global(grid.map_to_local(origin_cell + edge[1])) + lift
			_selection_highlight_mesh.surface_set_color(selection_highlight_color)
			_selection_highlight_mesh.surface_add_vertex(a)
			_selection_highlight_mesh.surface_set_color(selection_highlight_color)
			_selection_highlight_mesh.surface_add_vertex(b)
	_selection_highlight_mesh.surface_end()
	_selection_highlight.global_transform = Transform3D.IDENTITY  # vertices already computed in world space
	_selection_highlight.visible = true


func clear_selection_highlight() -> void:
	_selection_highlight.visible = false


## floor_grid/underlay_grid sit at floor level - lifting only 0.02 (like
## prop_grid, already raised +floor_thickness by LayeredMap._ready()) would
## bury the line under the floor mesh's own visible top surface. Mirrors
## LayeredMap.get_tile_square_world_corners()'s identical lift for the
## spawn overlay.
func _selection_highlight_lift(grid: GridMap) -> float:
	if grid == layered_map.floor_grid or grid == layered_map.underlay_grid:
		return layered_map.floor_thickness + 0.02
	return 0.02


## Traces the OUTER PERIMETER of a footprint as a set of independent edges
## (corner-to-corner, each expressed as a Vector3i cell offset so the
## caller can resolve them via grid.map_to_local() the same way every
## other overlay in this project does) - not one edge per cell (that would
## draw internal grid lines too, like the occupancy overlay does
## deliberately). An edge belongs on the boundary whenever the footprint
## does NOT also contain the cell on the other side of it. Order doesn't
## matter - PRIMITIVE_LINES draws independent segments, not a connected
## loop.
func _footprint_boundary_edges(footprint: Array[Vector3i]) -> Array:
	var cell_set := {}
	for offset in footprint:
		cell_set[offset] = true

	var edges: Array = []
	for offset in footprint:
		var x := offset.x
		var y := offset.y
		var z := offset.z
		if not cell_set.has(Vector3i(x + 1, y, z)):
			edges.append([Vector3i(x + 1, y, z), Vector3i(x + 1, y, z + 1)])
		if not cell_set.has(Vector3i(x - 1, y, z)):
			edges.append([Vector3i(x, y, z), Vector3i(x, y, z + 1)])
		if not cell_set.has(Vector3i(x, y, z + 1)):
			edges.append([Vector3i(x, y, z + 1), Vector3i(x + 1, y, z + 1)])
		if not cell_set.has(Vector3i(x, y, z - 1)):
			edges.append([Vector3i(x, y, z), Vector3i(x + 1, y, z)])
	return edges


## Every mesh item name belonging to the CURRENT layer filter. All three
## GridMaps share one MeshLibrary, so this reads from any one of them
## (floor_grid, arbitrarily) and filters by FootprintRegistry.get_layer()
## rather than by querying a different physical library - there isn't one.
## This is the data source a future palette UI should read from too, via
## this same method, so it can't drift out of sync with what's paintable.
func get_available_mesh_names() -> Array[String]:
	var library := layered_map.floor_grid.mesh_library
	var names: Array[String] = []
	if library == null:
		return names
	var wanted_layer := PAINT_LAYER_NAMES[current_layer]
	for id in library.get_item_list():
		if LayeredMap.is_raised_item(id):
			continue
		var name := library.get_item_name(id)
		if FootprintRegistry.get_layer(name) == wanted_layer:
			names.append(name)
	names.sort_custom(_mesh_name_less_than)
	return names


## Natural sort so tile faces read 1a, 1b, 2a, ..., 9b, 10a, 10b, ... -
## plain alphabetical sort would put "10a" before "2a" since it compares
## character-by-character ("1" < "2"). Splits off the leading digit run
## as a NUMBER for the primary comparison, falling back to plain string
## comparison for the remainder (handles non-numbered names like "gate"/
## "water" too - they just sort alphabetically among themselves, which is
## all that matters since numbered tile faces and plain-named props/
## underlays never appear in the same layer's list together anyway).
func _mesh_name_less_than(a: String, b: String) -> bool:
	var key_a := _natural_sort_key(a)
	var key_b := _natural_sort_key(b)
	if key_a[0] != key_b[0]:
		return key_a[0] < key_b[0]
	return key_a[1] < key_b[1]


func _natural_sort_key(mesh_name: String) -> Array:
	var i := 0
	while i < mesh_name.length() and mesh_name[i].is_valid_int():
		i += 1
	var digit_part := mesh_name.substr(0, i)
	var number: int = int(digit_part) if digit_part != "" else -1
	return [number, mesh_name.substr(i)]


func select_mesh(mesh_name: String) -> void:
	var index := get_available_mesh_names().find(mesh_name)
	if index != -1:
		current_mesh_index = index
		_update_ghost_mesh()
		mesh_changed.emit(mesh_name)


func cycle_mesh(direction: int) -> void:
	var names := get_available_mesh_names()
	if names.is_empty():
		return
	current_mesh_index = wrapi(current_mesh_index + direction, 0, names.size())
	_update_ghost_mesh()
	mesh_changed.emit(names[current_mesh_index])


func select_layer(layer: PaintLayer) -> void:
	current_layer = layer
	current_mesh_index = 0
	_update_ghost_mesh()
	layer_changed.emit(layer)
	mesh_changed.emit(_current_mesh_name())


func cycle_layer() -> void:
	select_layer((current_layer + 1) % 4 as PaintLayer)


func set_draw_mode(enabled: bool) -> void:
	if draw_mode == enabled:
		return
	draw_mode = enabled
	if draw_mode:
		_note_draw_target(DrawTarget.MESH)
		set_spawn_paint_mode(false)
		set_move_mode(false)
		set_monster_spawn_paint_mode(false)
		set_los_blocker_paint_mode(false)
		set_highlight_paint_mode(false)
	print("Draw mode: %s" % ("ON" if draw_mode else "OFF"))
	draw_mode_changed.emit(draw_mode)


## Select mode = every tool off (the Select button and the S key).
func select_mode() -> void:
	set_draw_mode(false)
	set_move_mode(false)
	set_spawn_paint_mode(false)
	set_monster_spawn_paint_mode(false)
	set_los_blocker_paint_mode(false)
	set_highlight_paint_mode(false)


func _note_draw_target(target: DrawTarget) -> void:
	if draw_target != target:
		draw_target = target
		draw_target_changed.emit(target)


## True while any of the drawing tools is on (mesh, Player Start, monster spawn tiles, LOS blocker squares).
func is_drawing() -> bool:
	return draw_mode or spawn_paint_mode or monster_spawn_paint_mode or los_blocker_paint_mode or highlight_paint_mode


## Chooses what Draw draws. While drawing it switches the running tool to the new target; otherwise it only remembers it (the Draw button / D
## then start that tool).
func set_draw_target(target: DrawTarget) -> void:
	if is_drawing():
		start_drawing(target)
	else:
		_note_draw_target(target)


## Starts drawing `target` (turning the other tools off).
func start_drawing(target: DrawTarget) -> void:
	match target:
		DrawTarget.PLAYER_START:
			set_spawn_paint_mode(true)
		DrawTarget.MONSTER_SPAWN:
			set_monster_spawn_paint_mode(true)
		DrawTarget.LOS_BLOCKER:
			set_los_blocker_paint_mode(true)
		DrawTarget.HIGHLIGHT_AREA:
			set_highlight_paint_mode(true)
		_:
			set_draw_mode(true)


## The Draw button / D key: draws the current target, or stops drawing (Select mode).
func toggle_draw_mode() -> void:
	if is_drawing():
		select_mode()
	else:
		start_drawing(draw_target)


## The Table the working group is in ("" = the main table): the physical pieces are counted per Table (a table reset gives them back), so this is
## whose box the limits and the "copies left" badges look at.
func working_table_id() -> String:
	return layered_map.mission.table_of_group(working_group_id) if layered_map.mission != null else ""


func set_working_group(group_id: String) -> void:
	if working_group_id == group_id:
		return
	working_group_id = group_id
	working_group_changed.emit(group_id)


func set_show_unavailable_meshes(enabled: bool) -> void:
	if show_unavailable_meshes == enabled:
		return
	show_unavailable_meshes = enabled
	show_unavailable_meshes_changed.emit(enabled)


func set_spawn_paint_mode(enabled: bool) -> void:
	if spawn_paint_mode == enabled:
		return
	spawn_paint_mode = enabled
	if spawn_paint_mode:
		_note_draw_target(DrawTarget.PLAYER_START)
		set_draw_mode(false)
		set_move_mode(false)
		set_monster_spawn_paint_mode(false)
		set_los_blocker_paint_mode(false)
		set_highlight_paint_mode(false)
	spawn_paint_mode_changed.emit(spawn_paint_mode)


func set_monster_spawn_paint_mode(enabled: bool) -> void:
	if monster_spawn_paint_mode == enabled:
		return
	monster_spawn_paint_mode = enabled
	if monster_spawn_paint_mode:
		_note_draw_target(DrawTarget.MONSTER_SPAWN)
		set_draw_mode(false)
		set_move_mode(false)
		set_spawn_paint_mode(false)
		set_los_blocker_paint_mode(false)
		set_highlight_paint_mode(false)
	monster_spawn_paint_mode_changed.emit(monster_spawn_paint_mode)


func set_los_blocker_paint_mode(enabled: bool) -> void:
	if los_blocker_paint_mode == enabled:
		return
	los_blocker_paint_mode = enabled
	if los_blocker_paint_mode:
		_note_draw_target(DrawTarget.LOS_BLOCKER)
		set_draw_mode(false)
		set_move_mode(false)
		set_spawn_paint_mode(false)
		set_monster_spawn_paint_mode(false)
		set_highlight_paint_mode(false)
	los_blocker_paint_mode_changed.emit(los_blocker_paint_mode)


func set_highlight_paint_mode(enabled: bool) -> void:
	if highlight_paint_mode == enabled:
		return
	highlight_paint_mode = enabled
	if highlight_paint_mode:
		_note_draw_target(DrawTarget.HIGHLIGHT_AREA)
		set_draw_mode(false)
		set_move_mode(false)
		set_spawn_paint_mode(false)
		set_monster_spawn_paint_mode(false)
		set_los_blocker_paint_mode(false)
	highlight_paint_mode_changed.emit(highlight_paint_mode)


## See move_mode's own doc above - mutually exclusive with draw_mode/
## spawn_paint_mode, enforced here and in their own setters (whichever one
## turns on turns the other two off). Turning move_mode OFF mid-drag
## cancels the drag (_cancel_move_drag()) rather than committing it - e.g.
## the palette forcing draw_mode on elsewhere while a move is in progress
## shouldn't silently relocate whatever was picked up.
func set_move_mode(enabled: bool) -> void:
	if move_mode == enabled:
		return
	move_mode = enabled
	if move_mode:
		set_draw_mode(false)
		set_spawn_paint_mode(false)
		set_monster_spawn_paint_mode(false)
		set_los_blocker_paint_mode(false)
		set_highlight_paint_mode(false)
	else:
		_cancel_move_drag()
	print("Move mode: %s" % ("ON" if move_mode else "OFF"))
	move_mode_changed.emit(move_mode)


func toggle_move_mode() -> void:
	set_move_mode(not move_mode)


func _cancel_move_drag() -> void:
	_move_dragging_kind = ""
	_move_dragging_id = ""
	_move_drag_grid = null
	_move_drag_mesh_name = ""
	_move_has_hover = false
	_move_ghost.visible = false


func set_occupancy_overlay(enabled: bool) -> void:
	if show_occupancy_overlay == enabled:
		return
	show_occupancy_overlay = enabled
	occupancy_overlay_changed.emit(enabled)


func set_grid_overlay(enabled: bool) -> void:
	if show_grid_overlay == enabled:
		return
	show_grid_overlay = enabled
	if not enabled:
		_grid_overlay.visible = false
	grid_overlay_changed.emit(enabled)


func set_tile_labels(enabled: bool) -> void:
	if show_tile_labels == enabled:
		return
	show_tile_labels = enabled
	_tile_labels_container.visible = show_tile_labels
	if show_tile_labels:
		_rebuild_tile_labels()
	tile_labels_changed.emit(enabled)


func change_level(delta: int) -> void:
	current_level += delta
	print("Painting level: %d" % current_level)


## R: in Draw mode rotates the placement ghost (what the next placement
## will use); otherwise rotates the SELECTED already-placed piece (see
## rotate_selected_placed()).
func rotate_selection() -> void:
	if draw_mode:
		current_quarter_turn = (current_quarter_turn + 1) % 4
	elif selected_placed_id != "":
		rotate_selected_placed()
	else:
		turn_selection()


## The prop/floor/underlay currently selected in the outline tree (set by
## CreatorOutline whenever exactly one such node is selected, "" otherwise) -
## what R rotates outside Draw mode.
var selected_placed_id: String = ""

## Ids of EVERYTHING selected in the outline (pieces, groups, spawns, blockers; not the root) - what the arrow keys move and, for a stage or
## several things, what R turns as one rigid body (StageTransform). Set by CreatorOutline.
var selected_ids: Array[String] = []


## Moves the selection by `step` tile squares (x, z) as one body - a selected stage takes everything in it along, keeping the pieces' places
## relative to each other. One undo step (repeats within the meld window are one step). Refused when it would land on a piece that is not selected.
func move_selection(step: Vector2i) -> void:
	_transform_selection(false, step, "Move selection")


## Turns the selection a quarter turn around its middle (a stage, several things, or a spawn/blocker); one piece alone uses rotate_selected_placed().
func turn_selection() -> void:
	_transform_selection(true, Vector2i.ZERO, "Turn selection")


func _transform_selection(turn: bool, step: Vector2i, label: String) -> void:
	if selected_ids.is_empty() or layered_map.mission == null:
		return
	var plan := StageTransform.plan(layered_map, selected_ids, turn, step)
	if plan.is_empty():
		return
	operation_history.record(label, func(): StageTransform.apply(layered_map, plan))
	if show_tile_labels:
		_rebuild_tile_labels()


## What an arrow key means in the 3D view: up = away from the camera, right = to the camera's right, snapped to the nearest board axis.
func _arrow_step(keycode: Key) -> Vector2i:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return Vector2i.ZERO
	var basis := cam.global_transform.basis
	var forward := Vector2(-basis.z.x, -basis.z.z)
	if forward.length() < 0.35:  # looking (almost) straight down: the screen's up is the camera's up vector
		forward = Vector2(basis.y.x, basis.y.z)
	var f: Vector2i
	if absf(forward.x) > absf(forward.y):
		f = Vector2i(1 if forward.x > 0.0 else -1, 0)
	else:
		f = Vector2i(0, 1 if forward.y > 0.0 else -1)
	var r := Vector2i(-f.y, f.x)
	match keycode:
		KEY_UP:
			return f
		KEY_DOWN:
			return -f
		KEY_RIGHT:
			return r
		KEY_LEFT:
			return -r
	return Vector2i.ZERO


## Arrow keys move the selection while the pointer is over the 3D view (not over the outline or any panel, so the outline still uses them for
## its own selection) and no text box is being typed in. Handled before the GUI so a button that kept the focus doesn't swallow them.
func _input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed:
		return
	if selected_ids.is_empty() or event.is_command_or_control_pressed() or event.alt_pressed:
		return
	if event.keycode != KEY_UP and event.keycode != KEY_DOWN and event.keycode != KEY_LEFT and event.keycode != KEY_RIGHT:
		return
	var viewport := get_viewport()
	if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE or viewport.gui_get_hovered_control() != null:
		return
	var focus := viewport.gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	var step := _arrow_step(event.keycode)
	if step == Vector2i.ZERO:
		return
	move_selection(step)
	viewport.set_input_as_handled()


## Rotates the selected already-placed piece a quarter turn around its middle (FootprintRegistry.turned_origin(): the same squares for a
## 1x1 / 2x2 / 3x3 piece, a half-square rock for a 2x1 one, back where it started after four turns). One undo step; the piece keeps its
## identity. Props are painted on layers (LayeredMap.paint_prop()), so a turn can never knock out a neighbour; floor / hazard tiles still
## live on one grid with one tile per cell, so a turn that would land on a neighbouring tile's anchor cell is refused.
func rotate_selected_placed() -> void:
	if selected_placed_id == "" or layered_map.mission == null:
		return
	var node := layered_map.mission.find_node_by_id(selected_placed_id)
	if not (node is InteractableEntry or node is TilePlacement):
		return
	var origin: Vector3i = node.get("origin_cell")
	var mesh_name: String = str(node.get("mesh_item_name"))
	var old_index := _quarter_turn_orientations.find(int(node.get("orientation")))
	if old_index == -1:
		old_index = 0
	var new_index := (old_index + 1) % 4
	var new_origin := FootprintRegistry.turned_origin(mesh_name, origin, Basis(Vector3.UP, deg_to_rad(90.0 * old_index)), Basis(Vector3.UP, deg_to_rad(90.0 * new_index)), old_index)
	var new_orientation := _quarter_turn_orientations[new_index]

	if node is InteractableEntry:
		var entry := node as InteractableEntry
		operation_history.record("Rotate", func(): layered_map.place_prop(entry, new_origin, new_orientation))
		if show_tile_labels:
			_rebuild_tile_labels()
		return

	var placement := node as TilePlacement
	var grid := layered_map.floor_grid if placement.layer == TilePlacement.Layer.FLOOR else layered_map.underlay_grid
	var item_id := grid.get_cell_item(origin)
	if item_id == GridMap.INVALID_CELL_ITEM:
		return
	# the tile grid holds one tile per cell: never overwrite a neighbouring tile anchored on the cell this one needs
	if new_origin != origin:
		for other in layered_map.mission.floor_placements if grid == layered_map.floor_grid else layered_map.mission.underlay_placements:
			if other != placement and other.origin_cell == new_origin:
				tell("Can't turn tile %s here: tile %s next to it is anchored on the board cell the turned tile needs (the board holds one tile per cell). Move one of them a square, then turn it." % [mesh_name, other.mesh_item_name])
				return
	var carry: OutlineNode = node
	operation_history.record("Rotate", func():
		if new_origin != origin:
			grid.set_cell_item(origin, GridMap.INVALID_CELL_ITEM)
		grid.set_cell_item(new_origin, item_id, new_orientation)
		_sync_after_edit(grid, new_origin)
		if new_origin != origin:
			var placed_id: String = _resolve_placed_at(grid, new_origin)["id"]
			var placed := layered_map.mission.find_node_by_id(placed_id) if placed_id != "" else null
			if placed != null:
				_carry_identity(carry, placed)
	)
	layered_map.notify_objects_changed()


func _current_mesh_name() -> String:
	var names := get_available_mesh_names()
	if names.is_empty() or current_mesh_index >= names.size():
		return ""
	return names[current_mesh_index]


func _current_orientation() -> int:
	return _quarter_turn_orientations[current_quarter_turn]


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		# Handled here rather than in OperationHistory.gd itself, which is
		# attached to a PopupMenu (a Window-derived node) - see that
		# script's own doc comment for why. Deliberately doesn't check
		# event.echo (OS key-repeat) - holding Ctrl+Z down to keep undoing
		# is standard editor behavior.
		if event.keycode == KEY_Z and event.is_command_or_control_pressed():
			if event.shift_pressed:
				operation_history.redo()
			else:
				operation_history.undo()
			return
		match event.keycode:
			KEY_COMMA:
				cycle_mesh(-1)
			KEY_PERIOD:
				cycle_mesh(1)
			KEY_R:
				rotate_selection()
			KEY_L:
				cycle_layer()
			KEY_PAGEUP:
				change_level(1)
			KEY_PAGEDOWN:
				change_level(-1)
			KEY_O:
				set_occupancy_overlay(not show_occupancy_overlay)
			KEY_N:
				set_tile_labels(not show_tile_labels)
			KEY_G:
				set_grid_overlay(not show_grid_overlay)
			KEY_D:
				if not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):  # D also flies the camera sideways while the right button is held
					toggle_draw_mode()
			KEY_S:
				# Select mode (all tools off); not Ctrl/Cmd+S (Save) and not while flying the camera backwards (right button held)
				if not event.is_command_or_control_pressed() and not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
					select_mode()
			KEY_M:
				toggle_move_mode()
			KEY_DELETE:
				delete_selection()
			KEY_BACKSPACE:
				if OS.get_name() == "macOS":  # the Mac's "delete" key; elsewhere Backspace is left alone
					delete_selection()
	elif event is InputEventMouseMotion and _box_pending:
		_update_box_select(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if spawn_paint_mode:
				_toggle_spawn_cell_at_cursor()
			elif monster_spawn_paint_mode:
				_toggle_monster_spawn_cell_at_cursor()
			elif los_blocker_paint_mode:
				_toggle_los_blocker_cell_at_cursor()
			elif highlight_paint_mode:
				_toggle_highlight_cell_at_cursor()
			elif move_mode:
				_start_move_drag()
			elif not draw_mode:
				# a click picks the piece under the cursor, a drag draws a selection box - decided on release
				_box_pending = true
				_box_dragging = false
				_box_start = event.position
			elif Input.is_key_pressed(KEY_SHIFT):
				erase_at_cursor()
			else:
				place_at_cursor()
		elif _box_pending:
			_finish_box_select(event.position)
		elif move_mode:
			_finish_move_drag()


func _process(_delta: float) -> void:
	if not _setup_done:
		return
	_update_hover()
	_update_ghost_transform()
	_update_grid_overlay()
	_update_origin_overlay()
	_update_occupancy_overlay()
	if spawn_paint_mode or monster_spawn_paint_mode or los_blocker_paint_mode or highlight_paint_mode:
		_update_spawn_hover()
		_update_spawn_ghost()
	else:
		_spawn_ghost.visible = false
	if move_mode:
		_update_move_hover()
		_update_move_ghost()
	else:
		_move_ghost.visible = false


## Separate from _update_hover() deliberately - spawn cells are always
## floor-level regardless of whatever mesh/layer happens to be currently
## selected for normal painting, so this always raycasts against
## floor_grid specifically rather than _target_grid().
func _update_spawn_hover() -> void:
	_spawn_has_hover = false
	if camera == null:
		return

	var grid := layered_map.floor_grid
	var mouse_pos := get_viewport().get_mouse_position()
	var ray_origin := camera.project_ray_origin(mouse_pos)
	var ray_dir := camera.project_ray_normal(mouse_pos)

	var grid_local_y: float = current_level * grid.cell_size.y
	var world_point: Vector3 = grid.to_global(Vector3(0, grid_local_y, 0))
	var plane := Plane(Vector3.UP, world_point.y)

	var hit = plane.intersects_ray(ray_origin, ray_dir)
	if hit == null:
		return

	var local_point: Vector3 = grid.to_local(hit)
	_spawn_hovered_cell = grid.local_to_map(local_point)
	_spawn_hovered_cell.y = current_level
	_spawn_has_hover = true


## Shows exactly which tile-square _toggle_spawn_cell_at_cursor() would
## toggle if clicked right now - same reasoning as the normal mesh ghost
## preview (place_at_cursor()'s own visual guide), just for this separate
## tool. Uses LayeredMap.get_tile_square_world_corners(), the same method
## the actually-placed overlay is built from, so this can never show a
## different square than the one that actually gets toggled.
func _update_spawn_ghost() -> void:
	if not _spawn_has_hover:
		_spawn_ghost.visible = false
		return

	var tile_square := FootprintRegistry.fine_cell_to_tile_square(_spawn_hovered_cell)
	var corners := layered_map.get_tile_square_world_corners(tile_square)

	_spawn_ghost_mesh.clear_surfaces()
	_spawn_ghost_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for v in [corners[0], corners[1], corners[2], corners[0], corners[2], corners[3]]:
		var ghost_tint := ghost_color
		if monster_spawn_paint_mode:
			ghost_tint = layered_map.monster_spawn_color_for_id(active_monster_spawn_id)
		elif los_blocker_paint_mode:
			ghost_tint = LayeredMap.LOS_BLOCKER_COLOR
		elif highlight_paint_mode:
			ghost_tint = LayeredMap.HIGHLIGHT_COLOR
		_spawn_ghost_mesh.surface_set_color(ghost_tint)
		_spawn_ghost_mesh.surface_add_vertex(v)
	_spawn_ghost_mesh.surface_end()
	_spawn_ghost.global_transform = Transform3D.IDENTITY  # vertices already computed in world space
	_spawn_ghost.visible = true


## Spawn areas are authored in tile-squares ("game units", 3.2x3.2 world
## units) not individual fine GridMap cells - a player figure occupies
## roughly one tile-square, not a quarter of one. _spawn_hovered_cell is a
## fine cell (that's the GridMap's own raycast resolution); snap it to its
## containing tile-square before storing - see
## FootprintRegistry.fine_cell_to_tile_square().
func _toggle_spawn_cell_at_cursor() -> void:
	if not _spawn_has_hover:
		return
	var tile_square := FootprintRegistry.fine_cell_to_tile_square(_spawn_hovered_cell)
	var mission := layered_map.mission
	# A square that is already part of a start area is taken out of THAT area (whichever stage / Table it is in).
	for owner in mission.player_starts:
		if layered_map.is_editor_hidden(owner):
			continue
		var at := owner.cells.find(tile_square)
		if at != -1:
			operation_history.record("Toggle spawn cell", func():
				owner.cells.remove_at(at)
			)
			layered_map.refresh_start_overlay()
			layered_map.notify_objects_changed()
			return
	# New squares go into a start area that sits in the group being worked in (a stage, a Table or the root): the active one if it is there,
	# else the first one there, else a new one - so a start belongs to the stage it was drawn for, like a monster spawn.
	var target := _find_player_start(active_player_start_id)
	if target == null or target.parent_id != working_group_id:
		target = null
		for start in mission.player_starts:
			if start.parent_id == working_group_id:
				target = start
				break
		if target == null:
			create_player_start()
			target = _find_player_start(active_player_start_id)
		else:
			set_active_player_start(target.id)
	operation_history.record("Toggle spawn cell", func():
		target.cells.append(tile_square)
	)
	layered_map.refresh_start_overlay()
	layered_map.notify_objects_changed()


func _find_player_start(id: String) -> PlayerStart:
	for start in layered_map.mission.player_starts:
		if start.id == id:
			return start
	return null


## Creates an empty PlayerStart (in the current working group, so it lands in the stage / Table being built) and makes it the active one.
## One undo step. Returns its id.
func create_player_start() -> String:
	var start := PlayerStart.new()
	operation_history.record("New player start", func():
		start.id = layered_map.mission.allocate_object_id()
		start.parent_id = working_group_id
		layered_map.mission.player_starts.append(start)
	)
	layered_map.notify_objects_changed()
	set_active_player_start(start.id)
	return start.id


func set_active_player_start(id: String) -> void:
	if active_player_start_id == id:
		return
	active_player_start_id = id
	active_player_start_changed.emit(id)


## Toggles the hovered tile square in/out of the ACTIVE LosBlocker (one undo step per click); with no active blocker one is created first so
## the first click just works. Blockers MAY overlap: the same square can belong to several (e.g. one wall seen from two sides, each side
## bound to a different stage that can be revealed in any order) - each counts only while its own stage is revealed.
func _toggle_los_blocker_cell_at_cursor() -> void:
	if not _spawn_has_hover:
		return
	var tile_square := FootprintRegistry.fine_cell_to_tile_square(_spawn_hovered_cell)
	if _find_los_blocker(active_los_blocker_id) == null:
		create_los_blocker()
	var target := _find_los_blocker(active_los_blocker_id)
	operation_history.record("Toggle LOS blocker square", func():
		var index := target.cells.find(tile_square)
		if index == -1:
			target.cells.append(tile_square)
		else:
			target.cells.remove_at(index)
	)
	layered_map.refresh_blocker_overlay()
	layered_map.notify_objects_changed()


func _find_los_blocker(id: String) -> LosBlocker:
	for blocker in layered_map.mission.los_blockers:
		if blocker.id == id:
			return blocker
	return null


## Creates an empty LosBlocker (in the current working group, so it lands in the stage being built) and makes it the active one. One undo step.
func create_los_blocker() -> String:
	var blocker := LosBlocker.new()
	operation_history.record("New LOS blocker", func():
		blocker.id = layered_map.mission.allocate_object_id()
		blocker.parent_id = working_group_id
		layered_map.mission.los_blockers.append(blocker)
	)
	layered_map.notify_objects_changed()
	set_active_los_blocker(blocker.id)
	return blocker.id


## Which LosBlocker the tool draws into (the Palette's dropdown, or selecting one in the outline tree). Tool state, not undo-tracked.
func set_active_los_blocker(id: String) -> void:
	if active_los_blocker_id == id:
		return
	active_los_blocker_id = id
	layered_map.blocker_overlay_active_id = id
	layered_map.refresh_blocker_overlay()
	active_los_blocker_changed.emit(id)


## Toggles the hovered tile square in/out of the ACTIVE HighlightArea (one undo step per click); with no active area one is created first so the
## first click just works. Areas may overlap like blockers do.
func _toggle_highlight_cell_at_cursor() -> void:
	if not _spawn_has_hover:
		return
	var tile_square := FootprintRegistry.fine_cell_to_tile_square(_spawn_hovered_cell)
	if _find_highlight_area(active_highlight_area_id) == null:
		create_highlight_area()
	var target := _find_highlight_area(active_highlight_area_id)
	operation_history.record("Toggle highlight square", func():
		var index := target.cells.find(tile_square)
		if index == -1:
			target.cells.append(tile_square)
		else:
			target.cells.remove_at(index)
	)
	layered_map.refresh_highlight_overlay()
	layered_map.notify_objects_changed()


func _find_highlight_area(id: String) -> HighlightArea:
	for area in layered_map.mission.highlight_areas:
		if area.id == id:
			return area
	return null


## Creates an empty HighlightArea (in the current working group, so it lands in the stage being built) and makes it the active one. One undo step.
func create_highlight_area() -> String:
	var area := HighlightArea.new()
	operation_history.record("New highlight area", func():
		area.id = layered_map.mission.allocate_object_id()
		area.parent_id = working_group_id
		layered_map.mission.highlight_areas.append(area)
	)
	layered_map.notify_objects_changed()
	set_active_highlight_area(area.id)
	return area.id


## Which HighlightArea the tool draws into (selecting one in the outline tree, or a new one). Tool state, not undo-tracked.
func set_active_highlight_area(id: String) -> void:
	if active_highlight_area_id == id:
		return
	active_highlight_area_id = id
	layered_map.highlight_overlay_active_id = id
	layered_map.refresh_highlight_overlay()
	active_highlight_area_changed.emit(id)


## Only meaningful WHILE dragging (_move_dragging_id != "") - move mode
## doesn't preview/raycast anything until you've actually picked something
## up, same "nothing to show with no real target yet" reasoning as
## place_at_cursor() having no ghost with no mesh selected. Raycasts
## against a horizontal plane on _move_drag_grid specifically (the grid
## the DRAGGED item lives on, not _target_grid() - irrelevant here, that
## depends on whatever mesh happens to be selected for normal painting) at
## Y = current_level, same PageUp/PageDown-driven level as normal
## placement - lets a drag double as a way to move something to a
## different level by changing current_level mid-drag. Snaps to
## tile-square resolution for everything except pillars, same
## _snap_to_tile_square_far_corner() convention _update_hover() itself
## uses, keyed off the DRAGGED mesh's own name rather than the currently
## selected paint mesh.
## The origin a dragged piece would take at the current move hover -
## shifted like _placement_origin() so a rotated 1x1 piece lands in the
## tile that's pointed at, not swung around its pivot.
func _move_target_origin() -> Vector3i:
	return FootprintRegistry.origin_for_turns(_move_drag_mesh_name, _move_hovered_cell, _move_drag_turn)


func _update_move_hover() -> void:
	_move_has_hover = false
	if _move_dragging_id == "" or camera == null or _move_drag_grid == null:
		return

	var grid := _move_drag_grid
	var mouse_pos := get_viewport().get_mouse_position()
	var ray_origin := camera.project_ray_origin(mouse_pos)
	var ray_dir := camera.project_ray_normal(mouse_pos)

	var grid_local_y: float = current_level * grid.cell_size.y
	var world_point: Vector3 = grid.to_global(Vector3(0, grid_local_y, 0))
	var plane := Plane(Vector3.UP, world_point.y)

	var hit = plane.intersects_ray(ray_origin, ray_dir)
	if hit == null:
		return

	var local_point: Vector3 = grid.to_local(hit)
	_move_hovered_cell = grid.local_to_map(local_point)
	_move_hovered_cell.y = current_level
	if FootprintRegistry.allows_fine_placement(_move_drag_mesh_name):
		_move_hovered_cell = FootprintRegistry.pillar_origin_at_corner(_move_drag_mesh_name, FootprintRegistry.nearest_square_corner(local_point, grid.cell_size, current_level))
	else:
		_move_hovered_cell = _snap_to_tile_square_far_corner(_move_hovered_cell)
	_move_has_hover = true


## The dragged item's actual mesh, at whatever cell _update_move_hover()
## just resolved, keeping the SAME orientation the original still has
## (read live off the original's still-untouched GridMap cell,
## _move_drag_origin_cell - it doesn't move until _finish_move_drag()
## commits, so this stays valid for the whole drag).
func _update_move_ghost() -> void:
	if _move_dragging_id == "" or not _move_has_hover:
		_move_ghost.visible = false
		return
	var grid := _move_drag_grid
	var basis := Basis(Vector3.UP, deg_to_rad(90.0 * _move_drag_turn))
	var local_pos: Vector3 = grid.map_to_local(_move_target_origin())
	_move_ghost.global_transform = grid.global_transform * Transform3D(basis, local_pos)
	_move_ghost.visible = true


## Monster-spawn counterpart to _toggle_spawn_cell_at_cursor() - same
## tile-square snap, but toggles the cell in the ACTIVE MonsterSpawn's
## ordered `cells` list (reworked 2026-09-19, see MonsterSpawn): a new tile
## appends (becoming the next number), removing one renumbers the rest. A
## cell that already belongs to a DIFFERENT spawn is refused - the overlay
## colour shows whose it is. With no active spawn, one is created first so
## the very first click just works.
func _toggle_monster_spawn_cell_at_cursor() -> void:
	if not _spawn_has_hover:
		return
	var tile_square := FootprintRegistry.fine_cell_to_tile_square(_spawn_hovered_cell)
	var spawns := layered_map.mission.monster_spawns

	for spawn in spawns:
		if spawn.id != active_monster_spawn_id and spawn.cells.has(tile_square):
			push_warning("That tile already belongs to another monster spawn - select that spawn to edit it")
			return

	if _find_monster_spawn(active_monster_spawn_id) == null:
		create_monster_spawn()

	var target := _find_monster_spawn(active_monster_spawn_id)
	operation_history.record("Toggle monster spawn tile", func():
		var index := target.cells.find(tile_square)
		if index == -1:
			target.cells.append(tile_square)
		else:
			target.cells.remove_at(index)
	)
	layered_map.refresh_monster_spawn_overlay()
	layered_map.notify_objects_changed()


func _find_monster_spawn(id: String) -> MonsterSpawn:
	for spawn in layered_map.mission.monster_spawns:
		if spawn.id == id:
			return spawn
	return null


## Creates an empty MonsterSpawn (in the current working group) and makes it
## the active one. Returns its id. One undo step.
func create_monster_spawn() -> String:
	var spawn := MonsterSpawn.new()
	operation_history.record("New monster spawn", func():
		spawn.id = layered_map.mission.allocate_object_id()
		spawn.parent_id = working_group_id
		layered_map.mission.monster_spawns.append(spawn)
	)
	layered_map.notify_objects_changed()
	set_active_monster_spawn(spawn.id)
	return spawn.id


## Which MonsterSpawn the Monster Spawn tool draws into (the Palette's
## "Active spawn" dropdown, or selecting a spawn in the outline tree). Tool
## state, not part of MissionData, so not undo-tracked; a stale id (e.g.
## after an undo removed that spawn) just reads as "no active spawn".
func set_active_monster_spawn(id: String) -> void:
	if active_monster_spawn_id == id:
		return
	active_monster_spawn_id = id
	layered_map.monster_overlay_active_id = id
	layered_map.refresh_monster_spawn_overlay()
	active_monster_spawn_changed.emit(id)


func _update_hover() -> void:
	_has_hover = false
	if camera == null:
		return

	var grid := _target_grid()
	if grid.mesh_library == null:
		return

	var mouse_pos := get_viewport().get_mouse_position()
	var ray_origin := camera.project_ray_origin(mouse_pos)
	var ray_dir := camera.project_ray_normal(mouse_pos)

	# Intersect against a horizontal plane at the TARGET grid's CURRENT
	# level, computed in that grid's own local space then converted to
	# world space - keeps this correct even though FloorGridMap/
	# PropGridMap sit at slightly different world Y offsets.
	var grid_local_y: float = current_level * grid.cell_size.y
	var world_point: Vector3 = grid.to_global(Vector3(0, grid_local_y, 0))
	var plane := Plane(Vector3.UP, world_point.y)

	var hit = plane.intersects_ray(ray_origin, ray_dir)
	if hit == null:
		return

	var local_point: Vector3 = grid.to_local(hit)
	_hovered_cell = grid.local_to_map(local_point)
	# The plane intersection is deliberately built at exactly current_level,
	# but local_to_map()'s reverse-mapping is floating-point sensitive right
	# at a level boundary and can round down to the level below by
	# accident. We already KNOW which level this is - don't let a rounding
	# guess override it.
	_hovered_cell.y = current_level
	# Snap to tile-square ("game unit") resolution for everything except
	# pillars - GridMap's own fine-cell resolution is twice as fine as a
	# real physical placement, and painting a floor tile/prop at a
	# half-tile offset isn't a real placement (see
	# FootprintRegistry.allows_fine_placement()). Pillars snap to the square
	# corner nearest the mouse - they stand where four squares meet.
	if FootprintRegistry.allows_fine_placement(_current_mesh_name()):
		_hovered_cell = FootprintRegistry.pillar_origin_at_corner(_current_mesh_name(), FootprintRegistry.nearest_square_corner(local_point, grid.cell_size, current_level))
	else:
		_hovered_cell = _snap_to_tile_square_far_corner(_hovered_cell)
	_has_hover = true


## The far-corner fine cell of the tile-square containing fine_cell - the
## specific fine cell FootprintRegistry's far-corner convention expects as
## a mesh's actual painted origin. Verified directly against
## expand_footprint(): for origin O, offset (0,0) expands to occupied fine
## cells {O-CELLS_PER_TILE, ..., O-1} - so for that occupied range to be
## exactly the block fine_cell_to_tile_square() maps back to tile-square ts
## (i.e. round-trip correctly), O must be ts*CELLS_PER_TILE exactly, NOT
## ts*CELLS_PER_TILE - 1 (an earlier version of this function had that
## extra -1, confirmed wrong by hand-checking every fine cell in a tile
## square's range against fine_cell_to_tile_square() - it does NOT map
## back to the same ts once expanded). Reuses fine_cell_to_tile_square()
## rather than re-deriving the tile-square math a second time.
func _snap_to_tile_square_far_corner(fine_cell: Vector3i) -> Vector3i:
	var cpt := FootprintRegistry.CELLS_PER_TILE
	var tile_square := FootprintRegistry.fine_cell_to_tile_square(fine_cell)
	return Vector3i(tile_square.x * cpt, fine_cell.y, tile_square.z * cpt)


func _update_ghost_mesh() -> void:
	var grid := _target_grid()
	var mesh_name := _current_mesh_name()
	if mesh_name == "" or grid.mesh_library == null:
		_ghost.mesh = null
		_ghost.visible = false
		return
	var item_id: int = layered_map.find_item_id(grid, mesh_name)
	_ghost.mesh = grid.mesh_library.get_item_mesh(item_id) if item_id != -1 else null


## ---- In-place rotation of 1x1 pieces (new 2026-09-19) ----
## A piece's origin cell is a PIVOT on the far corner of its tile, so
## rotating it used to swing the mesh (and its occupied cells) around that
## corner into the neighbouring tiles. For 1x1 pieces (incl. pillars) the
## origin is now shifted so the piece's near corner - the lowest x/z of its
## rotated footprint - stays exactly where the unrotated piece would be:
## it rotates IN PLACE. Occupancy is untouched in principle: it is still
## origin + rotate_footprint(get_footprint(mesh)), just fed a different
## origin. Anything that isn't a single tile-square footprint gets no shift.

## How far the origin must move (fine cells, x/z only) for a piece of
## `mesh_name` rotated by `basis` to keep its near corner in place.
func _origin_shift_1x1(mesh_name: String, basis: Basis) -> Vector3i:
	return FootprintRegistry.origin_shift_1x1(mesh_name, basis)


## The origin cell a placement at the current hover would really use.
func _placement_origin(mesh_name: String) -> Vector3i:
	return FootprintRegistry.origin_for_turns(mesh_name, _hovered_cell, current_quarter_turn)


## The origin of whatever already occupies `cell` on `grid`, or null.
func _existing_origin_at(grid: GridMap, cell: Vector3i) -> Variant:
	var mission := layered_map.mission
	if grid == layered_map.prop_grid:
		var owners := mission.prop_owners_at(cell)
		if owners.is_empty():
			return null
		var entry := mission.find_interactable(mission.resolve_prop_priority(owners))
		return entry.origin_cell if entry != null else null
	var occupied: Dictionary = mission.underlay_occupied_cells if grid == layered_map.underlay_grid else mission.floor_occupied_cells
	return occupied.get(cell, null)


## Copies the authored identity (id/group/name/visibility, and a prop's
## custom properties/actions) from a piece that was just replaced onto its
## replacement, so re-placing a piece with another rotation doesn't lose it.
func _carry_identity(from: OutlineNode, to: OutlineNode) -> void:
	to.id = from.id
	to.parent_id = from.parent_id
	to.reference_name = from.reference_name
	to.visible = from.visible
	if from is TilePlacement and to is TilePlacement:
		to.stacked = from.stacked
		to.overlay_layer = from.overlay_layer
	if from is InteractableEntry and to is InteractableEntry:
		to.props = from.props
		to.actions = from.actions
		to.macros = from.macros
		to.description_texts = from.description_texts


func _update_ghost_transform() -> void:
	# Confusing to see the normal mesh-paint preview while placing spawn
	# markers instead - unrelated tool, unrelated hover target. Same
	# reasoning for Select mode (draw_mode off) - a click wouldn't place
	# anything there, so previewing a placement would be misleading.
	if spawn_paint_mode or not draw_mode or not _has_hover or _ghost.mesh == null:
		_ghost.visible = false
		return
	var grid := _target_grid()
	var local_pos: Vector3 = grid.map_to_local(_placement_origin(_current_mesh_name()))
	var rot_basis := Basis(Vector3.UP, deg_to_rad(90.0 * current_quarter_turn))
	_ghost.global_transform = grid.global_transform * Transform3D(rot_basis, local_pos)
	_ghost.visible = true

## Draws a small axis cross at world origin, scaled to the target grid's
## actual cell size so it stays proportional to whatever scale the project
## is using rather than a fixed, possibly tiny-or-huge 1-unit length.
func _update_origin_overlay() -> void:
	if not _has_hover:
		_origin_overlay.visible = false
		return

	var cell_size := _target_grid().cell_size

	_origin_overlay_mesh.clear_surfaces()
	_origin_overlay_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	_origin_overlay_mesh.surface_add_vertex(Vector3.ZERO)
	_origin_overlay_mesh.surface_add_vertex(Vector3(cell_size.x, 0, 0))
	_origin_overlay_mesh.surface_add_vertex(Vector3.ZERO)
	_origin_overlay_mesh.surface_add_vertex(Vector3(0, cell_size.y, 0))
	_origin_overlay_mesh.surface_add_vertex(Vector3.ZERO)
	_origin_overlay_mesh.surface_add_vertex(Vector3(0, 0, cell_size.z))
	_origin_overlay_mesh.surface_end()
	_origin_overlay.global_transform = Transform3D.IDENTITY
	_origin_overlay.visible = true


## Draws a line grid on the TARGET grid's plane (same one placement/hover
## uses), centered on the hovered cell, so it's always showing the level
## you're actually about to paint on rather than a fixed reference plane.
## Rebuilt every frame via ImmediateMesh - cheap at this line count, but if
## grid_overlay_radius gets large this is the place to add throttling
## (e.g. only rebuild when _hovered_cell or current_level actually changed).
## Line spacing matches whatever _update_hover() actually snaps to for the
## current selection - tile-square ("game unit") steps for everything
## except pillars, fine-cell steps for pillars (see
## FootprintRegistry.allows_fine_placement()). _hovered_cell is already
## snapped the same way, so the lines stay aligned to it regardless of
## which step size is in effect.
func _update_grid_overlay() -> void:
	if not _has_hover or not show_grid_overlay:
		_grid_overlay.visible = false
		return

	var grid := _target_grid()
	var r := grid_overlay_radius
	var step := FootprintRegistry.CELLS_PER_TILE
	# the lines run along the square edges; a pillar's spot is a corner of them (its covered cells start half a square before it)
	var anchor := _hovered_cell
	if FootprintRegistry.allows_fine_placement(_current_mesh_name()):
		var low := FootprintRegistry.footprint_min(FootprintRegistry.get_footprint(_current_mesh_name()))
		anchor = Vector3i(_hovered_cell.x + low.x + step / 2, current_level, _hovered_cell.z + low.y + step / 2)

	_grid_overlay_mesh.clear_surfaces()
	_grid_overlay_mesh.surface_begin(Mesh.PRIMITIVE_LINES)

	for i in range(-r, r + 1):
		var x := anchor.x + i * step
		var p1: Vector3 = grid.map_to_local(Vector3i(x, current_level, anchor.z - r * step))
		var p2: Vector3 = grid.map_to_local(Vector3i(x, current_level, anchor.z + r * step))
		_grid_overlay_mesh.surface_add_vertex(p1)
		_grid_overlay_mesh.surface_add_vertex(p2)

	for j in range(-r, r + 1):
		var z := anchor.z + j * step
		var p1: Vector3 = grid.map_to_local(Vector3i(anchor.x - r * step, current_level, z))
		var p2: Vector3 = grid.map_to_local(Vector3i(anchor.x + r * step, current_level, z))
		_grid_overlay_mesh.surface_add_vertex(p1)
		_grid_overlay_mesh.surface_add_vertex(p2)

	_grid_overlay_mesh.surface_end()
	_grid_overlay.global_transform = grid.global_transform
	_grid_overlay.visible = true


## Draws wireframe outlines of every cell MissionData currently thinks is
## occupied - floor_occupied_cells (floor_occupancy_color) and
## occupied_cells/props (prop_occupancy_color) - so you can visually
## compare against where a mesh actually renders. Toggle with O.
##
## Built assuming GridMap's Center X/Y/Z are OFF, so map_to_local() returns
## a cell's CORNER, not its center - each box extends forward by a full
## cell_size from that corner. If centering is ever re-enabled on an axis,
## that axis's offset needs to be added back in here.
func _update_occupancy_overlay() -> void:
	if not show_occupancy_overlay:
		_occupancy_overlay.visible = false
		return

	_occupancy_overlay_mesh.clear_surfaces()
	_occupancy_overlay_mesh.surface_begin(Mesh.PRIMITIVE_LINES)

	for cell in layered_map.mission.floor_occupied_cells:
		_add_cell_outline(layered_map.floor_grid, cell, floor_occupancy_color)

	for cell in layered_map.mission.occupied_cells:
		_add_cell_outline(layered_map.prop_grid, cell, prop_occupancy_color)

	for cell in layered_map.mission.underlay_occupied_cells:
		_add_cell_outline(layered_map.underlay_grid, cell, underlay_occupancy_color)

	_occupancy_overlay_mesh.surface_end()
	_occupancy_overlay.global_transform = Transform3D.IDENTITY  # vertices already computed in world space
	_occupancy_overlay.visible = true


func _add_cell_outline(grid: GridMap, cell: Vector3i, color: Color) -> void:
	var corner_local: Vector3 = grid.map_to_local(cell)
	var size := grid.cell_size

	# Bottom face of the cell's box: corner -> corner + size on X/Z.
	var local_corners := [
		corner_local,
		corner_local + Vector3(size.x, 0, 0),
		corner_local + Vector3(size.x, 0, size.z),
		corner_local + Vector3(0, 0, size.z),
	]

	var world_corners: Array[Vector3] = []
	for c in local_corners:
		world_corners.append(grid.to_global(c))

	for i in 4:
		var a: Vector3 = world_corners[i]
		var b: Vector3 = world_corners[(i + 1) % 4]
		_occupancy_overlay_mesh.surface_set_color(color)
		_occupancy_overlay_mesh.surface_add_vertex(a)
		_occupancy_overlay_mesh.surface_set_color(color)
		_occupancy_overlay_mesh.surface_add_vertex(b)


func place_at_cursor() -> void:
	if not _has_hover:
		return
	var grid := _target_grid()
	var mesh_name := _current_mesh_name()
	if mesh_name == "":
		return
	var item_id: int = layered_map.find_item_id(grid, mesh_name)
	if item_id == -1:
		push_warning("No MeshLibrary item named '%s' in this layer" % mesh_name)
		return
	var origin := _placement_origin(mesh_name)
	if layered_map.is_prop_layer(grid):
		_place_prop_at(mesh_name, origin)
		return

	# Re-placing the SAME mesh over its own tile with another rotation now
	# lands on a different origin cell (see the in-place rotation notes
	# above), so it would no longer overwrite the old piece by itself -
	# find it and replace it explicitly, keeping its identity.
	var replaced_origin = null
	var carry: OutlineNode = null
	var basis := Basis(Vector3.UP, deg_to_rad(90.0 * current_quarter_turn))
	var footprint := FootprintRegistry.rotate_footprint(FootprintRegistry.get_footprint(mesh_name), basis)
	if not footprint.is_empty() and FootprintRegistry.get_tile_square_footprint(mesh_name).size() == 1:
		var existing = _existing_origin_at(grid, origin + footprint[0])
		if typeof(existing) == TYPE_VECTOR3I and existing != origin:
			var existing_item := grid.get_cell_item(existing)
			if existing_item != GridMap.INVALID_CELL_ITEM and grid.mesh_library.get_item_name(existing_item) == mesh_name:
				replaced_origin = existing
				var resolved := _resolve_placed_at(grid, existing)
				if resolved["id"] != "":
					carry = layered_map.mission.find_node_by_id(resolved["id"])

	# One item per board cell: a piece next to this one may be anchored on the very cell this one needs (anchors sit on square corners).
	# Painting over a piece in the same place replaces it as before, but never silently delete a neighbour.
	if replaced_origin == null and grid.get_cell_item(origin) != GridMap.INVALID_CELL_ITEM:
		var resolved_other := _resolve_placed_at(grid, origin)
		var other := layered_map.mission.find_node_by_id(resolved_other["id"]) if resolved_other["id"] != "" else null
		if other != null and not _shares_cells(other, origin, footprint):
			tell("Can't put the %s here: the %s next to it is anchored on the board cell this %s needs (the board holds one piece per cell). Turn it another way or move the other piece a square." % [mesh_name, str(other.get("mesh_item_name")), mesh_name])
			return
	var limit_check_cell: Vector3i = origin
	if replaced_origin != null:
		limit_check_cell = replaced_origin
	if not _can_place(mesh_name, limit_check_cell):
		var group := ComponentInventory.get_group(mesh_name)
		var max_count := ComponentInventory.get_max_count(mesh_name)
		push_warning("Can't place '%s' - physical limit reached (%d available for '%s')" % [mesh_name, max_count, group])
		return
	operation_history.record("Paint", func():
		if replaced_origin != null:
			grid.set_cell_item(replaced_origin, GridMap.INVALID_CELL_ITEM)
			if grid == layered_map.prop_grid:
				layered_map.sync_prop_cell(replaced_origin)
		grid.set_cell_item(origin, item_id, _current_orientation())
		_sync_after_edit(grid, origin, working_group_id)
		if carry != null:
			var placed_id: String = _resolve_placed_at(grid, origin)["id"]
			var placed := layered_map.mission.find_node_by_id(placed_id) if placed_id != "" else null
			if placed != null:
				_carry_identity(carry, placed)
	)
	if carry != null:
		layered_map.notify_objects_changed()


## Draw mode on the prop layer: a new prop at `origin` with the current turn. The same piece clicked again where it already lies (same
## squares) takes the new turn instead of being placed twice; anything else may overlap (props are painted on layers, nothing is knocked out).
func _place_prop_at(mesh_name: String, origin: Vector3i) -> void:
	var orientation := _current_orientation()
	var footprint := FootprintRegistry.rotate_footprint(FootprintRegistry.get_footprint(mesh_name), Basis(Vector3.UP, deg_to_rad(90.0 * current_quarter_turn)))
	var cells: Dictionary = {}
	for offset in footprint:
		cells[origin + offset] = true
	for entry in layered_map.mission.interactables:
		if entry.mesh_item_name != mesh_name or entry.footprint.size() != footprint.size():
			continue
		var same := true
		for offset in entry.footprint:
			if not cells.has(entry.origin_cell + offset):
				same = false
				break
		if not same:
			continue
		if entry.origin_cell == origin and entry.orientation == orientation:
			return  # already there
		operation_history.record("Paint", func(): layered_map.place_prop(entry, origin, orientation))
		if show_tile_labels:
			_rebuild_tile_labels()
		return
	var max_count := ComponentInventory.get_max_count(mesh_name)
	if max_count >= 0:
		var group := ComponentInventory.get_group(mesh_name)
		if int(layered_map.mission.get_component_usage(working_table_id()).get(group, 0)) + 1 > max_count:
			push_warning("Can't place '%s' - physical limit reached (%d available for '%s')" % [mesh_name, max_count, group])
			return
	operation_history.record("Paint", func():
		layered_map.add_prop(mesh_name, origin, orientation, working_group_id)
		if show_tile_labels:
			_rebuild_tile_labels()
	)


## True when the placed piece `node` covers at least one of the cells `origin` + `footprint` (fine cells).
func _shares_cells(node: OutlineNode, origin: Vector3i, footprint: Array[Vector3i]) -> bool:
	var other_cells: Array[Vector3i] = []
	if node is InteractableEntry:
		var entry := node as InteractableEntry
		for offset in entry.footprint:
			other_cells.append(entry.origin_cell + offset)
	elif node is TilePlacement:
		other_cells = (node as TilePlacement).cells()
	for offset in footprint:
		if other_cells.has(origin + offset):
			return true
	return false


## Places `mesh_name` exactly as a click would with the mouse over `tile_square` (a tile-square index, y = the level) and the
## given rotation: same limits, same working group, one undo step. For things that do the clicking for the user (the tutorial's
## "do it for me"). Returns false when nothing was placed (unknown piece, used up, ...). Leaves that piece selected in the palette.
func place_mesh_at_tile_square(mesh_name: String, tile_square: Vector3i, quarter_turns: int = 0) -> bool:
	var layer_name := FootprintRegistry.get_layer(mesh_name)
	var layer := PaintLayer.FLOOR
	if layer_name == "underlay":
		layer = PaintLayer.UNDERLAY
	elif layer_name != "floor":
		layer = PaintLayer.PROP
	if current_layer != layer:
		select_layer(layer)
	if not get_available_mesh_names().has(mesh_name):
		return false
	select_mesh(mesh_name)
	current_quarter_turn = posmod(quarter_turns, 4)
	_update_ghost_transform()
	var mission := layered_map.mission
	var before := mission.floor_placements.size() + mission.underlay_placements.size() + mission.interactables.size()
	var had_hover := _has_hover
	_hovered_cell = FootprintRegistry.tile_square_to_fine_far_corner(tile_square)
	_has_hover = true
	place_at_cursor()
	_has_hover = had_hover
	return mission.floor_placements.size() + mission.underlay_placements.size() + mission.interactables.size() > before


## True if there's at least one more physical copy of mesh_name available
## to place, ignoring any specific target cell (untracked meshes always
## return true). Used by CreatorPalette to decide whether to show/grey a
## mesh - _can_place() below is the placement-time version, which also
## accounts for replacing an existing piece of the same group in place.
func is_mesh_available(mesh_name: String) -> bool:
	var max_count := ComponentInventory.get_max_count(mesh_name)
	if max_count < 0:
		return true  # untracked - no limit configured yet
	var group := ComponentInventory.get_group(mesh_name)
	var usage := layered_map.mission.get_component_usage(working_table_id())
	return usage.get(group, 0) < max_count


## How many physical copies of mesh_name are still free, and how many exist in all: {"left": int, "max": int}.
## max is -1 for an untracked mesh (no limit). Both faces of a double-sided tile share one count.
func copies_left(mesh_name: String) -> Dictionary:
	var max_count := ComponentInventory.get_max_count(mesh_name)
	if max_count < 0:
		return {"left": -1, "max": -1}
	var group := ComponentInventory.get_group(mesh_name)
	var used: int = layered_map.mission.get_component_usage(working_table_id()).get(group, 0)
	return {"left": maxi(max_count - used, 0), "max": max_count}


## True if placing mesh_name at target_cell would stay within its physical
## component count. Untracked meshes (no ComponentInventory entry) always
## pass. Replacing whatever's ALREADY at target_cell with another piece
## from the SAME physical group (e.g. flipping "1a" to "1b" in place)
## doesn't consume a second copy - that existing piece is excluded from
## the count before checking.
func _can_place(mesh_name: String, target_cell: Vector3i) -> bool:
	var max_count := ComponentInventory.get_max_count(mesh_name)
	if max_count < 0:
		return true  # untracked - no limit configured yet

	var group := ComponentInventory.get_group(mesh_name)
	var usage := layered_map.mission.get_component_usage(working_table_id())
	var current: int = usage.get(group, 0)

	var existing_name := _mesh_name_at(target_cell)
	if existing_name != "" and ComponentInventory.get_group(existing_name) == group:
		current -= 1

	return current + 1 <= max_count


func _mesh_name_at(cell: Vector3i) -> String:
	var grid := _target_grid()
	var item_id := grid.get_cell_item(cell)
	if item_id == GridMap.INVALID_CELL_ITEM or grid.mesh_library == null:
		return ""
	return grid.mesh_library.get_item_name(item_id)


func erase_at_cursor() -> void:
	var hit := _raycast_hit_cell("erase_at_cursor")
	if hit.is_empty():
		return
	var hit_grid: GridMap = hit["grid"]
	var hit_cell: Vector3i = hit["cell"]

	# GridMap only stores an item at a multi-cell placement's ORIGIN cell -
	# every other cell it visually covers is empty as far as GridMap is
	# concerned. The raycast can land on any of those covered cells, so
	# translate back to the real origin before touching GridMap, using the
	# same occupancy maps sync_prop_cell()/rebuild_floor_tiles() maintain.
	if layered_map.is_prop_layer(hit_grid):
		var entry := layered_map.mission.find_interactable(_prop_id_for_hit(hit_cell))
		if entry == null:
			return
		operation_history.record("Erase", func():
			layered_map.delete_prop(entry)
			if show_tile_labels:
				_rebuild_tile_labels()
		)
		return
	var origin := _origin_for_hit(hit_grid, hit_cell)

	print("erase_at_cursor: hit cell %s -> erasing origin %s on %s" % [hit_cell, origin, hit_grid.name])

	operation_history.record("Erase", func():
		hit_grid.set_cell_item(origin, GridMap.INVALID_CELL_ITEM)
		_sync_after_edit(hit_grid, origin)
	)


## ---- Box select and delete (Select mode) ----

## Which pieces a box selected, and whether to add them to the selection (Ctrl held) or replace it.
signal objects_boxed(ids: Array, additive: bool)

const BOX_DRAG_THRESHOLD := 6.0  ## pixels the mouse must move before a press counts as a drag

var _box_pending := false  ## the left button is down in Select mode and has not been released
var _box_dragging := false
var _box_start := Vector2.ZERO
var _box_layer: CanvasLayer
var _box_panel: Panel


func _update_box_select(mouse_pos: Vector2) -> void:
	if not _box_dragging and mouse_pos.distance_to(_box_start) < BOX_DRAG_THRESHOLD:
		return
	_box_dragging = true
	if _box_panel == null:
		_box_layer = CanvasLayer.new()
		_box_layer.layer = 50
		add_child(_box_layer)
		_box_panel = Panel.new()
		_box_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.4, 0.7, 1.0, 0.15)
		style.border_color = Color(0.7, 0.9, 1.0, 0.9)
		style.set_border_width_all(1)
		_box_panel.add_theme_stylebox_override("panel", style)
		_box_layer.add_child(_box_panel)
	var rect := Rect2(_box_start, mouse_pos - _box_start).abs()
	_box_panel.position = rect.position
	_box_panel.size = rect.size
	_box_panel.visible = true


func _finish_box_select(mouse_pos: Vector2) -> void:
	var was_dragging := _box_dragging
	_box_pending = false
	_box_dragging = false
	if _box_panel != null:
		_box_panel.visible = false
	if not was_dragging:
		select_at_cursor()
		return
	var additive := Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_META)
	objects_boxed.emit(pieces_in_screen_rect(Rect2(_box_start, mouse_pos - _box_start).abs()), additive)


## Ids of the placed props and tiles whose middle is inside `rect` (screen pixels), on every level.
func pieces_in_screen_rect(rect: Rect2) -> Array[String]:
	var found: Array[String] = []
	if camera == null:
		return found
	var mission := layered_map.mission
	# pieces of a stage hidden with the eye are not on screen, so the box never takes them
	for entry in mission.interactables:
		if layered_map.is_editor_hidden(entry):
			continue
		if _piece_in_rect(entry.origin_cell, entry.footprint, layered_map.prop_grid, rect):
			found.append(entry.id)
	for placement in mission.floor_placements:
		if layered_map.is_editor_hidden(placement):
			continue
		if _tile_in_rect(placement, layered_map.floor_grid, rect):
			found.append(placement.id)
	for placement in mission.underlay_placements:
		if layered_map.is_editor_hidden(placement):
			continue
		if _tile_in_rect(placement, layered_map.underlay_grid, rect):
			found.append(placement.id)
	# monster spawn areas and LOS blockers: taken when the middle of any of their squares is inside the box
	for spawn in mission.monster_spawns:
		if not layered_map.is_editor_hidden(spawn) and _squares_in_rect(spawn.cells, rect):
			found.append(spawn.id)
	for blocker in mission.los_blockers:
		if not layered_map.is_editor_hidden(blocker) and _squares_in_rect(blocker.cells, rect):
			found.append(blocker.id)
	for start in mission.player_starts:
		if not layered_map.is_editor_hidden(start) and _squares_in_rect(start.cells, rect):
			found.append(start.id)
	for area in mission.highlight_areas:
		if not layered_map.is_editor_hidden(area) and _squares_in_rect(area.cells, rect):
			found.append(area.id)
	return found


func _squares_in_rect(cells: Array[Vector3i], rect: Rect2) -> bool:
	for cell in cells:
		var corners := layered_map.get_tile_square_world_corners(cell)
		var middle := (corners[0] + corners[2]) * 0.5
		if not camera.is_position_behind(middle) and rect.has_point(camera.unproject_position(middle)):
			return true
	return false


func _tile_in_rect(placement: TilePlacement, grid: GridMap, rect: Rect2) -> bool:
	var footprint := FootprintRegistry.rotate_footprint(FootprintRegistry.get_footprint(placement.mesh_item_name), grid.get_cell_item_basis(placement.origin_cell))
	return _piece_in_rect(placement.origin_cell, footprint, grid, rect)


func _piece_in_rect(origin: Vector3i, footprint: Array[Vector3i], grid: GridMap, rect: Rect2) -> bool:
	if footprint.is_empty():
		footprint = [Vector3i.ZERO]
	var middle := Vector3.ZERO
	for offset in footprint:
		middle += grid.to_global(grid.map_to_local(origin + offset))
	middle /= footprint.size()
	# map_to_local is a cell's corner here (Center is off): half a cell over, and up onto the surface
	middle += Vector3(grid.cell_size.x * 0.5, _selection_highlight_lift(grid), grid.cell_size.z * 0.5)
	if camera.is_position_behind(middle):
		return false
	return rect.has_point(camera.unproject_position(middle))


## Delete / Backspace: removes the selected props, tiles, monster spawn areas and LOS blockers as ONE undo step (groups stay - they have their
## own context menu entry).
func delete_selection() -> void:
	# Spawn areas that effects still point at: ask first (those effects would spawn nothing any more).
	var used := 0
	for id in selected_ids:
		var spawn := _find_monster_spawn(id)
		if spawn != null:
			used += layered_map.mission.spawn_use_count(spawn.id)
	if used > 0:
		confirm_then(spawn_warning(used), _delete_selection_now)
		return
	_delete_selection_now()


## The question asked before a monster spawn area that effects use is deleted.
static func spawn_warning(uses: int) -> String:
	return "%d monster effect%s or trigger%s use%s this spawn area. If you delete it, %s stop working. Delete it anyway?" % [
		uses, "" if uses == 1 else "s", "" if uses == 1 else "s", "s" if uses == 1 else "", "it will" if uses == 1 else "they will"]


var _confirm: ConfirmationDialog
var _confirm_action: Callable
var _notice: AcceptDialog


## A short notice in the editor's own look (something could not be done, and why).
func tell(text: String) -> void:
	if _notice == null:
		_notice = AcceptDialog.new()
		_notice.theme = AppTheme.check_theme()
		_notice.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		add_child(_notice)
	_notice.dialog_text = text
	_notice.popup_centered()


## A small yes/no question in the editor's own look; runs `action` on OK.
func confirm_then(text: String, action: Callable) -> void:
	if _confirm == null:
		_confirm = ConfirmationDialog.new()
		_confirm.theme = AppTheme.check_theme()
		_confirm.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_confirm.confirmed.connect(func(): _confirm_action.call())
		add_child(_confirm)
	_confirm_action = action
	_confirm.dialog_text = text
	_confirm.popup_centered()


func _delete_selection_now() -> void:
	var props: Array[InteractableEntry] = []
	var tiles: Array[TilePlacement] = []
	var spawns: Array[MonsterSpawn] = []
	var blockers: Array[LosBlocker] = []
	var starts: Array[PlayerStart] = []
	var highlights: Array[HighlightArea] = []
	for id in selected_ids:
		var node := layered_map.mission.find_node_by_id(id)
		if node is InteractableEntry:
			props.append(node as InteractableEntry)
		elif node is TilePlacement:
			tiles.append(node as TilePlacement)
		elif node is MonsterSpawn:
			spawns.append(node as MonsterSpawn)
		elif node is LosBlocker:
			blockers.append(node as LosBlocker)
		elif node is PlayerStart:
			starts.append(node as PlayerStart)
		elif node is HighlightArea:
			highlights.append(node as HighlightArea)
	if props.is_empty() and tiles.is_empty() and spawns.is_empty() and blockers.is_empty() and starts.is_empty() and highlights.is_empty():
		return
	operation_history.record("Delete selection", func():
		for spawn in spawns:
			layered_map.mission.monster_spawns.erase(spawn)
		for blocker in blockers:
			layered_map.mission.los_blockers.erase(blocker)
		for start in starts:
			layered_map.mission.player_starts.erase(start)
		for area in highlights:
			layered_map.mission.highlight_areas.erase(area)
		var floors_changed := false
		var underlays_changed := false
		for entry in props:
			layered_map.delete_prop(entry)
		for placement in tiles:
			if placement.layer == TilePlacement.Layer.FLOOR:
				layered_map.floor_grid.set_cell_item(placement.origin_cell, GridMap.INVALID_CELL_ITEM)
				floors_changed = true
			else:
				layered_map.underlay_grid.set_cell_item(placement.origin_cell, GridMap.INVALID_CELL_ITEM)
				underlays_changed = true
		if floors_changed:
			layered_map.rebuild_floor_tiles()
		if underlays_changed:
			layered_map.rebuild_underlay_tiles()
		if show_tile_labels:
			_rebuild_tile_labels()
	)
	for spawn in spawns:
		if active_monster_spawn_id == spawn.id:
			set_active_monster_spawn("")
	for blocker in blockers:
		if active_los_blocker_id == blocker.id:
			set_active_los_blocker("")
	for start in starts:
		if active_player_start_id == start.id:
			set_active_player_start("")
	for area in highlights:
		if active_highlight_area_id == area.id:
			set_active_highlight_area("")
	if not highlights.is_empty():
		layered_map.refresh_highlight_overlay()
	if not starts.is_empty():
		layered_map.refresh_start_overlay()
	if not spawns.is_empty():
		layered_map.refresh_monster_spawn_overlay()
	if not blockers.is_empty():
		layered_map.refresh_blocker_overlay()
	clear_selection_highlight()
	layered_map.notify_objects_changed()


## Select mode's counterpart to place_at_cursor()/erase_at_cursor() - left-
## click while draw_mode is off resolves whatever's under the cursor and
## reports it via object_picked() instead of painting/erasing anything.
## Reuses the exact same raycast + origin-cell resolution as
## erase_at_cursor() (see _raycast_hit_cell()/_origin_for_hit()) - the only
## difference is what happens with the resolved origin cell: look up which
## placed object/tile owns it and report that, rather than erasing it.
func select_at_cursor() -> void:
	var ctrl := Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_META)
	var hit := _raycast_hit_cell("select_at_cursor")
	if hit.is_empty():
		# Nothing solid under the cursor (open ground): a monster spawn / LOS blocker drawn there can still be clicked.
		var ground := _overlay_entity_at_ground()
		if ground["id"] != "":
			_emit_overlay_pick(ground, ctrl)
		return
	var hit_grid: GridMap = hit["grid"]
	var hit_cell: Vector3i = hit["cell"]
	var resolved := _resolve_hit(hit_grid, hit_cell)
	# A monster spawn tile / LOS blocker square under the click is selected (and so becomes the one the draw tools edit) - unless a prop
	# stands there; they win over the floor tile beneath them, which stays selectable from the outline (or with Alt+click).
	if resolved["kind"] != "object" and not Input.is_key_pressed(KEY_ALT):
		var overlay := _overlay_entity_at(hit_cell)
		if overlay["id"] == "":
			overlay = _overlay_entity_at_ground()  # the ray ended on a floor tile at another height than the square was drawn at
		if overlay["id"] != "":
			_emit_overlay_pick(overlay, ctrl)
			return
	if resolved["id"] != "":
		# Ctrl (Cmd on macOS) + click adds the piece to the selection, or takes it out when it is already in.
		if ctrl:
			object_toggled.emit(resolved["kind"], resolved["id"])
		else:
			object_picked.emit(resolved["kind"], resolved["id"])
	# Nothing matched at this origin - nothing to select, print()s already
	# covered by _raycast_hit_cell()'s own diagnostics.


func _emit_overlay_pick(overlay: Dictionary, additive: bool) -> void:
	if additive:
		object_toggled.emit(overlay["kind"], overlay["id"])
	else:
		object_picked.emit(overlay["kind"], overlay["id"])


## The monster spawn / LOS blocker whose square is under the cursor on the ground plane of the current level - for spawns and blockers drawn
## where there is no floor to click on.
func _overlay_entity_at_ground() -> Dictionary:
	if camera == null or layered_map.mission == null:
		return {"kind": "", "id": ""}
	var mouse_pos := get_viewport().get_mouse_position()
	var origin := camera.project_ray_origin(mouse_pos)
	var direction := camera.project_ray_normal(mouse_pos)
	var grid := layered_map.floor_grid
	var plane := Plane(Vector3.UP, grid.to_global(Vector3(0, current_level * grid.cell_size.y + layered_map.floor_thickness, 0)).y)
	var point = plane.intersects_ray(origin, direction)
	if point == null:
		return {"kind": "", "id": ""}
	return _overlay_entity_at(grid.local_to_map(grid.to_local(point)))


## The monster spawn (or, failing that, LOS blocker) whose tile square covers this fine cell, as {"kind", "id"} ("" id = none).
func _overlay_entity_at(fine_cell: Vector3i) -> Dictionary:
	var square := FootprintRegistry.fine_cell_to_tile_square(fine_cell)
	for spawn in layered_map.mission.monster_spawns:
		if layered_map.is_editor_hidden(spawn):
			continue
		for cell in spawn.cells:
			if cell.x == square.x and cell.z == square.z:
				return {"kind": "monster_spawn", "id": spawn.id}
	for blocker in layered_map.mission.los_blockers:
		if layered_map.is_editor_hidden(blocker):
			continue
		for cell in blocker.cells:
			if cell.x == square.x and cell.z == square.z:
				return {"kind": "los_blocker", "id": blocker.id}
	for start in layered_map.mission.player_starts:
		if layered_map.is_editor_hidden(start):
			continue
		for cell in start.cells:
			if cell.x == square.x and cell.z == square.z:
				return {"kind": "player_start", "id": start.id}
	for area in layered_map.mission.highlight_areas:
		if layered_map.is_editor_hidden(area):
			continue
		for cell in area.cells:
			if cell.x == square.x and cell.z == square.z:
				return {"kind": "highlight_area", "id": area.id}
	return {"kind": "", "id": ""}


## The placed prop / floor / hazard tile under the mouse as {"kind", "id"} ("" id = nothing there) - what the right-click context menu works on.
## Unlike select_at_cursor() it only looks, it selects nothing.
func pick_at_cursor() -> Dictionary:
	var hit := _raycast_hit_cell("pick_at_cursor")
	if hit.is_empty():
		return {"kind": "", "id": ""}
	return _resolve_hit(hit["grid"], hit["cell"])


## What a raycast hit on `hit_grid` at `hit_cell` is: {"kind", "id"} ("" id = nothing). A prop is found through the occupancy (any cell
## it covers, the smallest of overlapping props), a floor / hazard tile through its own occupancy map.
func _resolve_hit(hit_grid: GridMap, hit_cell: Vector3i) -> Dictionary:
	if layered_map.is_prop_layer(hit_grid):
		var id := _prop_id_for_hit(hit_cell)
		return {"kind": "object" if id != "" else "", "id": id}
	return _resolve_placed_at(hit_grid, _origin_for_hit(hit_grid, hit_cell))


## Looks up which placed InteractableEntry/TilePlacement (if any) has its
## origin_cell exactly at `origin` on `hit_grid` - factored out of
## select_at_cursor() 2026-09-18 so _start_move_drag() (Move mode's own
## "what did I just click on" resolution) can reuse the exact same lookup
## instead of a second copy, since both are in this same class/file
## already (unlike the cross-file "each dialog owns its own near-identical
## helpers" convention used elsewhere in this project). Returns
## {"kind": "", "id": ""} if nothing matches.
func _resolve_placed_at(hit_grid: GridMap, origin: Vector3i) -> Dictionary:
	if layered_map.is_prop_layer(hit_grid):
		var painted := layered_map.prop_painted_at(hit_grid, origin)
		if painted != null:
			return {"kind": "object", "id": painted.id}
		for entry in layered_map.mission.interactables:
			if entry.origin_cell == origin:
				return {"kind": "object", "id": entry.id}
	elif hit_grid == layered_map.underlay_grid:
		for placement in layered_map.mission.underlay_placements:
			if placement.origin_cell == origin:
				return {"kind": "underlay", "id": placement.id}
	elif hit_grid == layered_map.floor_grid:
		for placement in layered_map.mission.floor_placements:
			if placement.origin_cell == origin:
				return {"kind": "floor", "id": placement.id}
	return {"kind": "", "id": ""}


## Move mode's mouse-down handler - resolves whatever's under the cursor
## (same raycast+origin resolution erase_at_cursor()/select_at_cursor()
## already use) and, if it hit something real, picks it up: remembers its
## kind/id/grid/mesh and starts showing a drag ghost from then on (see
## _update_move_hover()/_update_move_ghost(), driven from _process() while
## move_mode is on). The actual GridMap/MissionData move doesn't happen
## here - only on release, via _finish_move_drag() - so the original stays
## exactly where it is throughout the drag, same "don't touch real data
## until committed" spirit as the normal draw-mode ghost never touching
## GridMap before an actual click.
func _start_move_drag() -> void:
	var hit := _raycast_hit_cell("_start_move_drag")
	if hit.is_empty():
		return
	var hit_grid: GridMap = hit["grid"]
	var hit_cell: Vector3i = hit["cell"]
	var resolved := _resolve_hit(hit_grid, hit_cell)
	if resolved["id"] == "":
		return  # nothing placed at the clicked cell - nothing to pick up
	var node := layered_map.mission.find_node_by_id(resolved["id"])
	if node == null:
		return
	var origin: Vector3i = node.get("origin_cell")
	if node is InteractableEntry:
		hit_grid = layered_map.prop_grid_of(node as InteractableEntry)
		if hit_grid == null:
			return
	var item_id := LayeredMap.plain_item(hit_grid.get_cell_item(origin))
	if hit_grid.get_cell_item(origin) == GridMap.INVALID_CELL_ITEM:
		return
	_move_drag_turn = maxi(0, _quarter_turn_orientations.find(int(node.get("orientation"))))

	_move_dragging_kind = resolved["kind"]
	_move_dragging_id = resolved["id"]
	_move_drag_grid = hit_grid
	_move_drag_origin_cell = origin
	_move_drag_mesh_name = hit_grid.mesh_library.get_item_name(item_id)
	_move_ghost.mesh = hit_grid.mesh_library.get_item_mesh(item_id)
	print("Move: picked up %s '%s' (id %s) at %s" % [_move_dragging_kind, _move_drag_mesh_name, _move_dragging_id, origin])


## Move mode's mouse-up handler - commits whatever _start_move_drag()
## picked up to wherever the mouse currently hovers, via
## LayeredMap.move_node() (wrapped in operation_history.record(), same as
## every other mutation in this file, so a move is a single undo step).
## Silently cancels (leaves the original exactly where it was) if nothing
## was actually being dragged, or the release didn't land on a valid
## hover at all - move_node() itself is the one that refuses an occupied
## target cell.
func _finish_move_drag() -> void:
	if _move_dragging_id == "":
		return
	var id := _move_dragging_id
	var target := _move_target_origin()
	var has_target := _move_has_hover
	_cancel_move_drag()  # clear drag state regardless of outcome below

	if not has_target:
		return

	operation_history.record("Move", func():
		if not layered_map.move_node(id, target):
			print("Move: couldn't move to %s (target occupied, or not a real move)" % target)
	)
	if show_tile_labels:
		_rebuild_tile_labels()


func _origin_for_hit(hit_grid: GridMap, hit_cell: Vector3i) -> Vector3i:
	if layered_map.is_prop_layer(hit_grid):
		var entry := layered_map.mission.find_interactable(_prop_id_for_hit(hit_cell))
		return entry.origin_cell if entry != null else hit_cell
	if hit_grid == layered_map.underlay_grid:
		return _find_origin(layered_map.mission.underlay_occupied_cells, hit_cell)
	return _find_origin(layered_map.mission.floor_occupied_cells, hit_cell)


## Prop-layer counterpart to _find_origin() below - occupied_cells now
## supports multiple overlapping owners per cell (e.g. a gate inside an
## archway), so this can't reuse _find_origin()'s single-Vector3i-value
## dictionary walk. Same X/Z-column-ignoring-Y fallback as _find_origin()
## (for a mesh taller than one cell, e.g. "tall"), and defers to
## MissionData.resolve_prop_priority() for picking one when several
## overlap - the same rule get_interactable_at() uses, so Creator
## select/erase always agrees with what the Player would resolve to.
func _prop_id_for_hit(hit_cell: Vector3i) -> String:
	var owners := layered_map.mission.prop_owners_at(hit_cell)
	if owners.is_empty():
		for key in layered_map.mission.occupied_cells.keys():
			if key.x == hit_cell.x and key.z == hit_cell.z:
				owners = layered_map.mission.prop_owners_at(key)
				if not owners.is_empty():
					break
	if owners.is_empty():
		print("Nothing found")
		return ""
	return layered_map.mission.resolve_prop_priority(owners)


## Raycasts from the current mouse position into the 3D scene and resolves
## which GridMap cell was actually clicked - shared by erase_at_cursor()
## and select_at_cursor() (Draw mode's erase, Select mode's pick). Returns
## {"grid": GridMap, "cell": Vector3i}, or an empty Dictionary if the
## raycast hit nothing / hit something that isn't a GridMap. `caller_tag`
## is just for the diagnostic print()s, so they still read like they did
## when this logic lived directly in erase_at_cursor().
func _raycast_hit_cell(caller_tag: String) -> Dictionary:
	if camera == null:
		push_warning("%s: camera is null" % caller_tag)
		return {}

	var mouse_pos := get_viewport().get_mouse_position()
	var ray_origin := camera.project_ray_origin(mouse_pos)
	var ray_dir := camera.project_ray_normal(mouse_pos)
	var ray_end := ray_origin + ray_dir * 1000.0

	var space_state := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(ray_origin, ray_end)
	var result := space_state.intersect_ray(query)
	if result.is_empty():
		print("%s: raycast hit nothing" % caller_tag)
		return {}

	var hit_grid = result.collider
	print("%s: hit collider = %s (type: %s)" % [caller_tag, hit_grid, hit_grid.get_class() if hit_grid != null else "null"])
	if not (hit_grid is GridMap):
		print("%s: hit something that isn't a GridMap" % caller_tag)
		return {}

	# result.position sits exactly ON the surface, right on a cell boundary
	# - mapping that directly to a cell can round into the wrong neighbor.
	# Step a hair inward along the inverse surface normal (in world space,
	# before converting to the grid's local space) to land solidly inside
	# the cell that was actually clicked.
	var interior_point: Vector3 = result.position - result.normal * 0.01
	var local_pos: Vector3 = hit_grid.to_local(interior_point)
	var hit_cell: Vector3i = hit_grid.local_to_map(local_pos)

	# Diagnostic: compare the RAW raycast hit position against where
	# GridMap itself thinks hit_cell's world position is. If these are far
	# apart, the mismatch is in the collision shape/mesh's real-world
	# position, not in our occupancy bookkeeping.
	var gridmap_thinks_cell_is_at: Vector3 = hit_grid.to_global(hit_grid.map_to_local(hit_cell))
	print("%s: raw hit world pos = %s | GridMap's world pos for %s = %s" % [caller_tag, result.position, hit_cell, gridmap_thinks_cell_is_at])

	return {"grid": hit_grid, "cell": hit_cell}


## Looks up hit_cell's origin in the given occupancy map. Falls back to
## matching by X/Z column alone (ignoring Y) if there's no exact match -
## needed because a mesh can render much taller than the single GridMap
## cell it's actually painted at (e.g. the "tall" pillar), so a raycast hit
## partway up it lands at a Y index that doesn't match the real placement.
## Floor/underlay only now (single-owner-per-cell) - the prop layer has
## its own _find_prop_origin() above, since occupied_cells' value shape
## (an Array of overlapping owners, not one Vector3i) no longer fits this
## generic dictionary walk.
func _find_origin(occupancy_map: Dictionary, hit_cell: Vector3i) -> Vector3i:
	if occupancy_map.has(hit_cell):
		return occupancy_map[hit_cell]
	for key in occupancy_map.keys():
		if key.x == hit_cell.x and key.z == hit_cell.z:
			return occupancy_map[key]
	print("Nothing found")
	return hit_cell


## `new_parent_id` (CreatorController.working_group_id) is only ever
## consulted by the sync functions below for a genuinely NEW placement -
## erase_at_cursor()'s own call leaves this at its "" default, which is
## harmless there since erasing never mints a new entry.
func _sync_after_edit(grid: GridMap, cell: Vector3i, new_parent_id: String = "") -> void:
	if grid == layered_map.prop_grid:
		layered_map.sync_prop_cell(cell, new_parent_id)
	elif grid == layered_map.underlay_grid:
		# Full rebuild is simplest/correct for now, same tradeoff as the
		# floor branch below.
		layered_map.rebuild_underlay_tiles(new_parent_id)
	else:
		# Full rebuild is simplest/correct for now. Once maps get large
		# enough for this to matter for responsiveness, this is the place
		# to swap in an incremental single-cell sync instead.
		layered_map.rebuild_floor_tiles(new_parent_id)

	if show_tile_labels:
		_rebuild_tile_labels()
