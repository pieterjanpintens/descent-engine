class_name AllyDialog
extends Window

## What an allied character can do (Ally), for one Add Ally or Change Ally effect. With Change Ally every capability is "Leave as it is / Yes /
## No" (Ally.changes) and the values only show when it is switched on. A FRESH window per open (EffectEditor.open_ally_dialog()), freed on close,
## because the ally's own defeat effects can hold another Change Ally that opens one more on top. Every edit goes through the editor's commit.

const BODY_SIZE := Vector2i(1000, 640)  ## wide enough for the defeat effects' rows
const LEAVE := 0
const YES := 1
const NO := 2

var _editor: EffectEditor
var _effect: Effect
var _after: Callable
var _form: VBoxContainer
var _scroll: ScrollContainer
var _picture_dialog: PictureDialog


func open(editor: EffectEditor, effect: Effect, after: Callable) -> void:
	_editor = editor
	_effect = effect
	_after = after
	min_size = Vector2i(520, 300)
	var shown_name := effect.ally_name if effect.ally_name != "" else "(no name yet)"
	title = ("Ally: %s" if effect.type == Effect.Type.ADD_ALLY else "Change ally: %s") % shown_name
	close_requested.connect(queue_free)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	add_child(margin)
	var column := VBoxContainer.new()
	margin.add_child(column)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	column.add_child(_scroll)
	_form = VBoxContainer.new()
	_form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form.add_theme_constant_override("separation", 6)
	_scroll.add_child(_form)
	var close := Button.new()
	close.text = "Close"
	close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	close.pressed.connect(queue_free)
	column.add_child(close)
	_rebuild()
	popup_centered_clamped(BODY_SIZE, 0.9)


func _commit(label: String, mutate: Callable) -> void:
	_editor.commit(label, mutate)
	if _after.is_valid():
		_after.call()


func _changing() -> bool:
	return _effect.type == Effect.Type.CHANGE_ALLY


func _rebuild() -> void:
	for child in _form.get_children():
		_form.remove_child(child)
		child.queue_free()
	var ally := MissionAllies.of(_editor.mission, _effect)
	if ally == null:
		queue_free()
		return
	if _changing():
		_form.add_child(_hint("Switches things on or off for an ally who is already with the party. An ally that was defeated is back in play after this."))
	else:
		_build_sharing(ally)
		_build_looks(ally)
	_build_move(ally)
	_build_attack(ally)
	_build_interact(ally)
	_build_target(ally)


# ---------------------------------------------------------------- one ally, used in several places

func _build_sharing(ally: Ally) -> void:
	var mission := _editor.mission
	if _effect.ally == null:
		var name_edit := LineEdit.new()
		name_edit.text = _effect.ally_name
		name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_edit.tooltip_text = "Renames the ally in every effect that uses it"
		var commit_name := func(_text: String = ""):
			var typed := name_edit.text.strip_edges()
			if typed == ally.ally_name:
				return
			if typed == "" or MissionAllies.names(mission).has(typed):
				name_edit.text = ally.ally_name  # taken
				return
			_commit("Rename ally", func():
				MissionAllies.rename(mission, ally.ally_name, typed)
				_effect.ally_name = typed)
			title = "Ally: %s" % typed
			_rebuild.call_deferred()
		name_edit.text_submitted.connect(commit_name)
		name_edit.focus_exited.connect(commit_name)
		_form.add_child(_row("Name:", [name_edit]))
	else:
		var others := MissionAllies.adds(mission, _effect.ally_name)
		others.erase(_effect)
		var text := "This Add Ally effect has settings of its own"
		if not others.is_empty():
			text += "; %d other effect%s %s too" % [others.size(), "" if others.size() == 1 else "s", ("adds" if others.size() == 1 else "add") + " %s" % _effect.ally_name]
		var note := _hint(text + ". \"Use this one everywhere\" gives the mission one %s with the portrait and settings below, which all of them use. What happens when it is defeated stays as it is in each of them." % _effect.ally_name)
		note.modulate = Color(1.0, 0.75, 0.4)
		_form.add_child(note)
		var buttons := HFlowContainer.new()
		var share := Button.new()
		share.text = "Use this one everywhere"
		share.disabled = _effect.ally_name == ""
		share.pressed.connect(func(): _switch("Share ally", func(): MissionAllies.share(mission, _effect)))
		buttons.add_child(share)
		if MissionAllies.find(mission, _effect.ally_name) != null:
			var use := Button.new()
			use.text = "Use the mission's %s here" % _effect.ally_name
			use.tooltip_text = "Drops the settings below"
			use.pressed.connect(func(): _switch("Use the mission's ally", func(): _effect.ally = null))
			buttons.add_child(use)
		_form.add_child(buttons)
	var uses := MissionAllies.uses(mission, _effect.ally_name)
	if not uses.is_empty():
		_form.add_child(_heading("Used in"))
		_form.add_child(_hint("\n".join(uses)))
	_form.add_child(HSeparator.new())


## False when the window was opened from Mission > Allies (no particular effect).
func _in_mission() -> bool:
	return _editor.mission.all_effects().has(_effect)


## Other windows can still show settings that are gone after this, so they all close; this one opens again.
func _switch(label: String, mutate: Callable) -> void:
	var editor := _editor
	var effect := _effect
	var after := _after
	_commit(label, mutate)
	editor.hide_nested()
	editor.open_ally_dialog(effect, after)


# ---------------------------------------------------------------- figure and picture

func _build_looks(ally: Ally) -> void:
	_form.add_child(_heading("On the table"))
	var figure := LineEdit.new()
	figure.text = ally.figure
	figure.placeholder_text = "an interaction token"
	figure.tooltip_text = "What stands for the ally on the table. The players read: \"Use … for it.\""
	figure.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var commit_figure := func(_text: String = ""):
		if figure.text != ally.figure:
			var typed := figure.text
			_commit("Edit ally figure", func(): ally.figure = typed)
	figure.text_submitted.connect(commit_figure)
	figure.focus_exited.connect(commit_figure)
	_form.add_child(_row("Figure:", [figure]))

	var thumbnail := TextureRect.new()
	thumbnail.custom_minimum_size = Vector2(64, 64)
	thumbnail.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumbnail.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var image := Effect.decode_picture(ally.picture)
	thumbnail.texture = ImageTexture.create_from_image(image) if image != null else OfficialAssetOverrides.texture_for(Ally.DEFAULT_PICTURE)
	var choose := Button.new()
	choose.text = "Choose…"
	choose.pressed.connect(_choose_picture)
	var remove := Button.new()
	remove.text = "Remove"
	remove.disabled = ally.picture.is_empty()
	remove.pressed.connect(func():
		_commit("Remove ally picture", func(): ally.picture = PackedByteArray())
		_rebuild())
	for button: Button in [choose, remove]:
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_form.add_child(_row("Portrait:", [thumbnail, choose, remove]))
	_form.add_child(_hint("Ideal size: %d x %d pixels; it is cropped to a square and shown as a circle." % [Ally.PICTURE_SIZE, Ally.PICTURE_SIZE]))


func _choose_picture() -> void:
	if _picture_dialog == null:
		_picture_dialog = PictureDialog.create("Choose the ally's portrait", func(path: String):
			var bytes := Ally.picture_from_file(path)
			if bytes.is_empty():
				OS.alert("That picture could not be read (or is larger than 8192 pixels).", "Ally portrait")
				return
			var ally := MissionAllies.of(_editor.mission, _effect)
			_commit("Set ally picture", func(): ally.picture = bytes)
			_rebuild())
		add_child(_picture_dialog)
	_picture_dialog.open()


# ---------------------------------------------------------------- capabilities

## A yes / no capability with its heading; returns whether its values are to be shown.
func _capability(ally: Ally, key: String, heading: String, is_on: bool, set_on: Callable) -> bool:
	_form.add_child(HSeparator.new())
	_form.add_child(_heading(heading))
	if not _changing():
		var check := CheckBox.new()
		check.text = "Yes"
		check.button_pressed = is_on
		check.toggled.connect(func(on: bool):
			_commit("Edit ally %s" % key, func(): set_on.call(on))
			_rebuild())
		_form.add_child(check)
		return is_on
	var picker := _change_picker(ally, key, ["Yes", "No"], (0 if is_on else 1), func(index: int): set_on.call(index == 0))
	_form.add_child(picker)
	return ally.changes.has(key) and is_on


## "Leave as it is" + `options`; picking an option adds `key` to the change and calls `pick` with the option's index.
func _change_picker(ally: Ally, key: String, options: Array, current: int, pick: Callable) -> OptionButton:
	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	picker.add_item("Leave as it is")
	for option: String in options:
		picker.add_item(option)
	picker.select(current + 1 if ally.changes.has(key) else 0)
	picker.item_selected.connect(func(index: int):
		_commit("Edit ally %s" % key, func():
			if index == 0:
				ally.changes.erase(key)
				return
			if not ally.changes.has(key):
				ally.changes.append(key)
			pick.call(index - 1))
		_rebuild())
	return picker


func _build_move(ally: Ally) -> void:
	if _capability(ally, Ally.MOVE, "Can move", ally.can_move, func(on: bool): ally.can_move = on):
		_form.add_child(_row("Movement points:", [_spin(ally.move_points, 1, 20, "Edit ally movement", func(value: int): ally.move_points = value)]))


func _build_attack(ally: Ally) -> void:
	if not _capability(ally, Ally.ATTACK, "Can attack", ally.can_attack, func(on: bool): ally.can_attack = on):
		return
	_form.add_child(_dice_row("Attack dice:", ally.attack_dice, "Edit ally attack dice"))
	var type_picker := OptionButton.new()
	type_picker.add_item("Neutral")
	var kinds: Array[int] = [Ally.NEUTRAL]
	for kind in Vulnerability.all():
		type_picker.add_item(Vulnerability.display_name(kind))
		kinds.append(kind)
	type_picker.select(maxi(kinds.find(ally.attack_type), 0))
	type_picker.tooltip_text = "Against a monster weak to it every success does 1 more damage, against a resistant one 1 less"
	type_picker.item_selected.connect(func(index: int): _commit("Edit ally attack type", func(): ally.attack_type = kinds[index]))
	_form.add_child(_row("Attack type:", [type_picker]))

	var range_picker := OptionButton.new()
	for label in ["Melee", "Reach", "Range"]:
		range_picker.add_item(label)
	range_picker.select(2 if ally.attack_range > 0 else (1 if ally.attack_reach else 0))
	range_picker.item_selected.connect(func(index: int):
		_commit("Edit ally range", func():
			ally.attack_reach = index == 1
			ally.attack_range = maxi(ally.attack_range, 3) if index == 2 else 0)
		_rebuild())
	var range_parts: Array[Control] = [range_picker]
	if ally.attack_range > 0:
		range_parts.append(_spin(ally.attack_range, 1, 20, "Edit ally range", func(value: int): ally.attack_range = value))
	_form.add_child(_row("Range:", range_parts))
	_form.add_child(_row("Damage per success:", [_spin(ally.attack_damage, 1, 20, "Edit ally damage", func(value: int): ally.attack_damage = value)]))


func _build_interact(ally: Ally) -> void:
	_capability(ally, Ally.INTERACT, "Can interact with objects", ally.can_interact, func(on: bool): ally.can_interact = on)
	_form.add_child(_hint("An object's action must also have \"Allies may do this too\" ticked."))


func _build_target(ally: Ally) -> void:
	_form.add_child(HSeparator.new())
	_form.add_child(_heading("Do monsters attack it?"))
	var options := ["Never", "Only when no hero can be attacked (the companion rule)", "Like a hero (for an escort)"]
	if _changing():
		_form.add_child(_change_picker(ally, Ally.TARGET, options, ally.targeting, func(index: int): ally.targeting = index))
	else:
		var picker := OptionButton.new()
		picker.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		for option: String in options:
			picker.add_item(option)
		picker.select(ally.targeting)
		picker.item_selected.connect(func(index: int):
			_commit("Edit ally target", func(): ally.targeting = index)
			_rebuild())
		_form.add_child(picker)
	if ally.targeting == Ally.Targeting.NEVER or (_changing() and not ally.changes.has(Ally.TARGET)):
		return
	_form.add_child(_dice_row("Defense dice:", ally.defense_dice, "Edit ally defense dice"))
	_form.add_child(_row("Health:", [_spin(ally.health, 1, 99, "Edit ally health", func(value: int): ally.health = value)]))
	_form.add_child(_hint("One attack that does this much damage after the defense roll defeats it; anything less does nothing. Damage is not kept."))

	_form.add_child(_heading("When it is defeated"))
	var defeat: Array[Effect] = ally.defeat_effects
	if not _changing() and _effect.ally == null:
		if _in_mission():
			var own := CheckBox.new()
			own.text = "Something else happens here than in the other places"
			own.tooltip_text = "Only for this Add Ally effect, e.g. other last words. Unticked, all places that add it share the effects below."
			own.button_pressed = _effect.ally_own_defeat
			own.toggled.connect(func(on: bool):
				_commit("Edit ally defeat effects", func():
					if on and _effect.ally_defeat_effects.is_empty():
						_effect.ally_defeat_effects = (ally.duplicate(true) as Ally).defeat_effects  # start from the shared ones
					_effect.ally_own_defeat = on)
				_rebuild())
			_form.add_child(own)
		if _effect.ally_own_defeat:
			defeat = _effect.ally_defeat_effects
	if defeat.is_empty():
		if _changing():
			_form.add_child(_hint("Empty: the defeat effects it already has stay."))
		else:
			var missing := _hint("A defeat effect is required, e.g. Remove Ally.")
			missing.modulate = Color(1.0, 0.45, 0.4)
			_form.add_child(missing)
	var refresh := func():
		if _after.is_valid():
			_after.call()
		_rebuild()
	for effect in defeat:
		_form.add_child(_editor.build_effect_row_for(EffectEditor.SelfKind.ALLY, defeat, effect, refresh))
	var add := Button.new()
	add.text = "Add Effect"
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add.pressed.connect(func():
		_commit("Add ally defeat effect", func(): defeat.append(Effect.new()))
		_rebuild())
	_form.add_child(_editor.with_clipboard(add, defeat, refresh, EffectEditor.SelfKind.ALLY))


# ---------------------------------------------------------------- widgets

func _heading(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 17)
	return label


func _hint(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD
	label.custom_minimum_size.x = 420
	label.modulate = Color(1, 1, 1, 0.65)
	return label


func _row(text: String, parts: Array) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var label := Label.new()
	label.text = text
	label.custom_minimum_size.x = 150
	row.add_child(label)
	for part: Control in parts:
		row.add_child(part)
	return row


func _spin(value: int, low: int, high: int, commit_label: String, set_value: Callable) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = low
	spin.max_value = high
	spin.value = value
	spin.value_changed.connect(func(new_value: float): _commit(commit_label, func(): set_value.call(int(new_value))))
	return spin


## A count per die colour.
func _dice_row(text: String, pool: Array[int], commit_label: String) -> HBoxContainer:
	var parts: Array[Control] = []
	for kind: int in Dice.FACES:
		var label := Label.new()
		label.text = Dice.label(kind).get_slice(" ", 0)  # the colour
		parts.append(label)
		parts.append(_spin(pool.count(kind), 0, 5, commit_label, func(value: int):
			while pool.count(kind) > value:
				pool.erase(kind)
			while pool.count(kind) < value:
				pool.append(kind)
			pool.sort()))
	return _row(text, parts)
