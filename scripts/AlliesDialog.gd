class_name AlliesDialog
extends Window

## Mission > "Allies...": every ally of the mission with where it is used; Edit opens its window (AllyDialog), Delete takes away one that nothing
## adds any more. One instance, made by CreatorSaveLoad.

const BODY_SIZE := Vector2i(760, 520)

var operation_history: OperationHistory
var layered_map: LayeredMap
var _mission: MissionData
var _editor: EffectEditor
var _rows: VBoxContainer


func _ready() -> void:
	title = "Allies"
	min_size = Vector2i(420, 300)
	close_requested.connect(hide)
	visible = false
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	add_child(margin)
	var column := VBoxContainer.new()
	margin.add_child(column)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 10)
	scroll.add_child(_rows)
	var close := Button.new()
	close.text = "Close"
	close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	close.pressed.connect(hide)
	column.add_child(close)
	_editor = EffectEditor.new()
	_editor.setup(self, _commit)


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and FullScreenWindow.handle_undo_key(event, operation_history):
		get_viewport().set_input_as_handled()


func open_for(mission: MissionData) -> void:
	if not layered_map.mission_objects_changed.is_connected(_on_mission_maybe_replaced):
		layered_map.mission_objects_changed.connect(_on_mission_maybe_replaced)
	_mission = mission
	_editor.mission = mission
	_rebuild()
	popup_centered_clamped(BODY_SIZE, 0.9)


## An undo/redo swaps the whole mission for a copy.
func _on_mission_maybe_replaced() -> void:
	if not visible or layered_map.mission == _mission:
		return
	_editor.hide_nested()
	_mission = layered_map.mission
	_editor.mission = _mission
	_rebuild()


func _commit(label: String, mutate: Callable) -> void:
	operation_history.record(label, mutate)
	layered_map.notify_objects_changed()


func _rebuild() -> void:
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	var names := MissionAllies.names(_mission)
	if names.is_empty():
		_rows.add_child(_label("This mission has no allies yet. An ally is made by an Add Ally effect: add one to an action, a trigger or an objective and give it a name."))
	for ally_name in names:
		_rows.add_child(_row(ally_name))
		_rows.add_child(HSeparator.new())


func _row(ally_name: String) -> Control:
	var stored := MissionAllies.find(_mission, ally_name)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var thumbnail := TextureRect.new()
	thumbnail.custom_minimum_size = Vector2(64, 64)
	thumbnail.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	thumbnail.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumbnail.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var adds := MissionAllies.adds(_mission, ally_name)
	var shown := stored if stored != null else MissionAllies.of(_mission, adds[0])
	var image := Effect.decode_picture(shown.picture) if shown != null else null
	thumbnail.texture = ImageTexture.create_from_image(image) if image != null else OfficialAssetOverrides.texture_for(Ally.DEFAULT_PICTURE)
	row.add_child(thumbnail)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var heading := _label(ally_name)
	heading.add_theme_font_size_override("font_size", 17)
	texts.add_child(heading)
	if stored == null:
		var note := _label("Every Add Ally effect has settings of its own. Open the right one below and press \"Use this one everywhere\".")
		note.modulate = Color(1.0, 0.75, 0.4)
		texts.add_child(note)
	var uses := MissionAllies.uses(_mission, ally_name)
	texts.add_child(_label("\n".join(uses) if not uses.is_empty() else "Not used anywhere."))
	var own := adds.filter(func(effect: Effect) -> bool: return effect.ally != null)
	if not own.is_empty():
		var opens := HFlowContainer.new()
		for index in own.size():
			var effect: Effect = own[index]
			var open := Button.new()
			var first_words := ""
			for defeat in effect.ally.defeat_effects:
				if first_words == "" and defeat.message != "":
					first_words = NarrationMarkup.plain(defeat.message, _mission.characters).replace("\n", " ").left(28)
			open.text = "Open %d…" % (index + 1) if first_words == "" else "Open %d: \"%s…\"" % [index + 1, first_words]
			open.tooltip_text = "The ally as this Add Ally effect has it (the words are what is said when it is defeated)"
			open.pressed.connect(func(): _editor.open_ally_dialog(effect, _rebuild))
			opens.add_child(open)
		texts.add_child(opens)
	row.add_child(texts)
	if stored == null:
		return row
	var edit := Button.new()
	edit.text = "Edit…"
	edit.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	edit.pressed.connect(func():
		var adding := Effect.new()  # stands in for "any Add Ally effect of this name"; it is not part of the mission
		adding.type = Effect.Type.ADD_ALLY
		adding.ally_name = ally_name
		_editor.open_ally_dialog(adding, _rebuild))
	row.add_child(edit)
	var delete := Button.new()
	delete.text = "Delete"
	delete.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	delete.disabled = not adds.is_empty()
	delete.tooltip_text = "Only when no Add Ally effect uses it any more" if delete.disabled else ""
	delete.pressed.connect(func():
		_commit("Delete ally", func(): _mission.allies.erase(stored))
		_rebuild())
	row.add_child(delete)
	return row


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = 200
	return label
