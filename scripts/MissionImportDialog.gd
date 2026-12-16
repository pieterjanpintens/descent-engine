class_name MissionImportDialog
extends Window

## File > "Import from mission…" in the mission editor: pick another mission file (a backup in missions/backup, another mission, a
## campaign's mission), tick pieces in its outline and copy them into the mission being edited at the same place, as ONE undo step. The
## copying rules are MissionImport's. Editor text, so English only. Built in code, one instance (CreatorSaveLoad), opened with open().

const BODY_SIZE := Vector2i(600, 560)

var layered_map: LayeredMap
var operation_history: OperationHistory
var creator_controller: CreatorController

var _file_dialog: FileDialog
var _source: MissionData
var _source_path := ""
var _from_label: Label
var _hide_check: CheckBox
var _tree: Tree
var _count_label: Label
var _import_button: Button


func _ready() -> void:
	title = "Import from another mission"
	size = BODY_SIZE
	unresizable = true
	visible = false
	close_requested.connect(hide)

	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 8
	root.offset_top = 8
	root.offset_right = -8
	root.offset_bottom = -8
	add_child(root)

	var top := HBoxContainer.new()
	root.add_child(top)
	_from_label = Label.new()
	_from_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_from_label.clip_text = true
	_from_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	top.add_child(_from_label)
	var other := Button.new()
	other.text = "Other file…"
	other.pressed.connect(_choose_file)
	top.add_child(other)

	var hint := Label.new()
	hint.text = "Tick what to copy. It is put back at the same place; a stage brings everything in it along."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size.x = 400
	root.add_child(hint)

	_hide_check = CheckBox.new()
	_hide_check.text = "Hide what this mission already has"
	_hide_check.button_pressed = true
	_hide_check.toggled.connect(func(_on: bool): _fill_tree())
	root.add_child(_hide_check)

	_tree = Tree.new()
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.item_edited.connect(_on_item_edited)
	root.add_child(_tree)

	var bottom := HBoxContainer.new()
	root.add_child(bottom)
	_count_label = Label.new()
	_count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(_count_label)
	var cancel := Button.new()
	cancel.text = "Cancel"
	cancel.pressed.connect(hide)
	bottom.add_child(cancel)
	_import_button = Button.new()
	_import_button.text = "Import"
	_import_button.pressed.connect(_on_import_pressed)
	bottom.add_child(_import_button)

	_file_dialog = FileDialog.new()
	_file_dialog.title = "Import from which mission?"
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM  # a backup can be anywhere on the computer
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.filters = PackedStringArray(["*.tres ; Missions"])
	_file_dialog.file_selected.connect(_on_file_selected)
	add_child(_file_dialog)


## Asks for the file first; `start_folder` is where the file dialog opens (the backups when they exist).
func open(start_folder: String = "") -> void:
	var folder := start_folder
	if folder == "" or not DirAccess.dir_exists_absolute(folder):
		folder = "user://missions"
	_file_dialog.current_dir = ProjectSettings.globalize_path(folder)
	_file_dialog.popup_centered_clamped(Vector2i(760, 520), 0.9)


func _choose_file() -> void:
	open(_source_path.get_base_dir() if _source_path != "" else "")


## Shows an absolute path the way the user folder spells it (user://...) when it is inside it.
static func _short(path: String) -> String:
	var user := OS.get_user_data_dir().replace("\\", "/")
	var plain := path.replace("\\", "/")
	return "user://" + plain.substr(user.length() + 1) if plain.begins_with(user + "/") else plain


func _on_file_selected(path: String) -> void:
	path = _short(path)
	var loaded := MissionIO.load_mission(path)
	if loaded == null:
		creator_controller.tell("%s is not a mission file." % path.get_file())
		return
	_source = loaded
	_source_path = path
	var name := loaded.mission_name if loaded.mission_name != "" else "(untitled)"
	_from_label.text = "From: %s  (%s)" % [name, path.get_file()]
	_from_label.tooltip_text = path
	_fill_tree()
	popup_centered_clamped(BODY_SIZE, 0.9)


func _fill_tree() -> void:
	_tree.clear()
	if _source == null:
		return
	var target := layered_map.mission
	var hide_present := _hide_check.button_pressed
	var root := _check_item(null, _source.mission_name if _source.mission_name != "" else "(the whole mission)", "")
	var group_items := {}
	for group in _source.groups:
		_group_item(group, group_items, root, target)
	for node in MissionImport.all_nodes(_source):
		if node is MissionGroup:
			continue
		var present := MissionImport.matching_in(target, node) != null
		if present and hide_present:
			continue
		var parent: TreeItem = group_items.get(node.parent_id, root)
		var item := _check_item(parent, MissionImport.label_of(node) + (" - already here" if present else ""), node.id)
		if present:
			item.set_custom_color(0, Color(0.6, 0.6, 0.6))
	if hide_present:  # stages left empty only clutter the list
		for i in 8:
			for key in group_items.keys():
				var group_item: Object = group_items[key]
				if is_instance_valid(group_item) and (group_item as TreeItem).get_child_count() == 0 and group_item.has_meta("present"):
					group_items.erase(key)
					group_item.free()
	_update_count()


func _group_item(group: MissionGroup, items: Dictionary, root: TreeItem, target: MissionData) -> TreeItem:
	if items.has(group.id):
		return items[group.id]
	var parent := root
	if group.parent_id != "":
		for other in _source.groups:
			if other.id == group.parent_id and other != group:
				items[group.id] = root  # guard against a parent loop
				parent = _group_item(other, items, root, target)
				break
	var present := MissionImport.matching_in(target, group) != null
	var item := _check_item(parent, MissionImport.label_of(group) + (" (in this mission)" if present else ""), group.id)
	if present:
		item.set_meta("present", true)
	items[group.id] = item
	return item


func _check_item(parent: TreeItem, text: String, id: String) -> TreeItem:
	var item := _tree.create_item(parent)
	item.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
	item.set_editable(0, true)
	item.set_text(0, text)
	item.set_metadata(0, id)
	return item


## Ticking a stage ticks everything under it.
func _on_item_edited() -> void:
	var item := _tree.get_edited()
	if item == null:
		return
	_set_checked(item, item.is_checked(0))
	_update_count()


func _set_checked(item: TreeItem, checked: bool) -> void:
	item.set_checked(0, checked)
	for child in item.get_children():
		_set_checked(child, checked)


func _picked_ids() -> Array:
	var ids: Array = []
	var stack: Array[TreeItem] = []
	if _tree.get_root() != null:
		stack.append(_tree.get_root())
	while not stack.is_empty():
		var item: TreeItem = stack.pop_back()
		if item.is_checked(0) and String(item.get_metadata(0)) != "":
			ids.append(String(item.get_metadata(0)))
		stack.append_array(item.get_children())
	return ids


func _update_count() -> void:
	var count := _picked_ids().size()
	_count_label.text = "%d ticked" % count
	_import_button.disabled = count == 0


func _on_import_pressed() -> void:
	var ids := _picked_ids()
	if ids.is_empty() or _source == null:
		return
	var result := {}  # filled inside the lambda (a captured Dictionary is shared, a reassigned local is not)
	var source := _source
	operation_history.record("Import from mission", func():
		result.merge(MissionImport.run(layered_map.mission, source, ids, creator_controller.working_group_id))
		var target := layered_map.mission
		layered_map.apply_mission(target)  # paints the copies and rebuilds prop occupancy
		layered_map.rebuild_floor_tiles()  # floor / hazard occupancy comes from the painted grid
		layered_map.rebuild_underlay_tiles()
		layered_map.notify_objects_changed()
	)
	hide()
	_report(result)
	_fill_tree()  # what was just copied now counts as already here


func _report(result: Dictionary) -> void:
	var added: Array = result.get("added", [])
	var lines: Array[String] = ["Imported %d piece(s)." % added.size()]
	var variables: Array = result.get("variables", [])
	if not variables.is_empty():
		lines.append("Variables added: " + ", ".join(variables))
	var groups: Array = result.get("monster_groups", [])
	if not groups.is_empty():
		lines.append("Monster groups added: " + ", ".join(groups))
	var skipped: Array = result.get("skipped", [])
	if not skipped.is_empty():
		lines.append("Not imported:")
		for line in skipped:
			lines.append("  " + String(line))
	creator_controller.tell("\n".join(lines))
	for node in added:  # show the first piece that is on the board
		if node is InteractableEntry:
			creator_controller.jump_to_cell((node as InteractableEntry).origin_cell, layered_map.prop_grid_of(node))
			break
		if node is TilePlacement:
			var tile := node as TilePlacement
			creator_controller.jump_to_cell(tile.origin_cell, layered_map.floor_grid if tile.layer == TilePlacement.Layer.FLOOR else layered_map.underlay_grid)
			break
