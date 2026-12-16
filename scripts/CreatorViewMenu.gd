extends PopupMenu

## "View" menu - attached to `MenuBar/View`, sibling of `MenuBar/File`
## (`CreatorSaveLoad.gd`) and `MenuBar/Edit` (`OperationHistory.gd`).
## Requested 2026-09-10: `O`/`N` were keyboard-only "magic" toggles with
## no visible UI anywhere. The hotkeys still work exactly as before -
## `CreatorController._unhandled_input()` still handles them directly -
## this menu is just a second, discoverable way to reach the SAME
## `set_occupancy_overlay()`/`set_tile_labels()` methods, kept in sync via
## `CreatorController.occupancy_overlay_changed`/`tile_labels_changed` so
## whichever path toggles a setting, the checkmark here always matches -
## same "controller emits, UI listens" convention as every other Creator
## UI piece.

@export var creator_controller: CreatorController

enum _ViewAction { OCCUPANCY_OVERLAY, TILE_LABELS, GRID, TABLE_AREA }

var _occupancy_item_index: int
var _tile_labels_item_index: int
var _grid_item_index: int
var _table_item_index: int


func _ready() -> void:
	add_check_item("Grid (G)", _ViewAction.GRID)
	_grid_item_index = get_item_index(_ViewAction.GRID)
	creator_controller.grid_overlay_changed.connect(func(enabled: bool): set_item_checked(_grid_item_index, enabled))
	set_item_checked(_grid_item_index, creator_controller.show_grid_overlay)
	add_check_item("Occupancy Overlay (O)", _ViewAction.OCCUPANCY_OVERLAY)
	_occupancy_item_index = get_item_index(_ViewAction.OCCUPANCY_OVERLAY)
	add_check_item("Tile Name Labels (N)", _ViewAction.TILE_LABELS)
	_tile_labels_item_index = get_item_index(_ViewAction.TILE_LABELS)

	# the real table's outline around the map (TableAreaOverlay; its size is set in File > Settings)
	add_check_item("Table Area", _ViewAction.TABLE_AREA)
	_table_item_index = get_item_index(_ViewAction.TABLE_AREA)
	set_item_checked(_table_item_index, CreatorSettings.table_overlay)
	CreatorSettings.settings_changed.connect(func(): set_item_checked(_table_item_index, CreatorSettings.table_overlay))
	var overlay := TableAreaOverlay.new()
	overlay.layered_map = creator_controller.layered_map
	overlay.creator_controller = creator_controller
	creator_controller.layered_map.add_child.call_deferred(overlay)

	id_pressed.connect(_on_id_pressed)
	creator_controller.occupancy_overlay_changed.connect(_on_occupancy_overlay_changed)
	creator_controller.tile_labels_changed.connect(_on_tile_labels_changed)

	set_item_checked(_occupancy_item_index, creator_controller.show_occupancy_overlay)
	set_item_checked(_tile_labels_item_index, creator_controller.show_tile_labels)


func _on_id_pressed(id: int) -> void:
	match id:
		_ViewAction.GRID:
			creator_controller.set_grid_overlay(not creator_controller.show_grid_overlay)
		_ViewAction.OCCUPANCY_OVERLAY:
			creator_controller.set_occupancy_overlay(not creator_controller.show_occupancy_overlay)
		_ViewAction.TILE_LABELS:
			creator_controller.set_tile_labels(not creator_controller.show_tile_labels)
		_ViewAction.TABLE_AREA:
			CreatorSettings.load_settings()  # another running copy may have changed the other settings (autosave) meanwhile
			CreatorSettings.table_overlay = not CreatorSettings.table_overlay
			CreatorSettings.save_settings()


func _on_occupancy_overlay_changed(enabled: bool) -> void:
	set_item_checked(_occupancy_item_index, enabled)


func _on_tile_labels_changed(enabled: bool) -> void:
	set_item_checked(_tile_labels_item_index, enabled)
