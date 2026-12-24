class_name OverlordDeckDialog
extends Window

## Mission > "Overlord deck...": the cards of the optional overlord (Overlord) in this mission - which standard cards are in the deck at the
## start, and the mission's own cards (OverlordCard), one block per card like the Triggers editor. One instance, made by CreatorSaveLoad.

const MOMENTS := {
	Overlord.Moment.NOW: "At once, before the heroes move",
	Overlord.Moment.PLAYER_END: "When the heroes are done",
	Overlord.Moment.MONSTER_START: "When the monsters start",
}

var operation_history: OperationHistory
var layered_map: LayeredMap
var _mission: MissionData
var _editor: EffectEditor
var _rows: VBoxContainer


func _ready() -> void:
	title = "Overlord deck"
	size = Vector2i(560, 560)
	close_requested.connect(hide)
	visible = false
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 8)
	add_child(root)
	root.add_child(FullScreenWindow.header("Overlord deck", hide))
	root.add_child(HSeparator.new())
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows)
	var add := Button.new()
	add.text = "Add Card"
	add.pressed.connect(func():
		var card := OverlordCard.new()
		_commit("Add overlord card", func():
			card.id = _mission.allocate_object_id()
			_mission.overlord_cards.append(card))
		_rebuild())
	root.add_child(add)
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
	FullScreenWindow.show(self)


## An undo/redo swaps the whole mission for a copy: pick the new cards up.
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
		child.queue_free()  # (called from a block's own button)
	_rows.add_child(_heading("Standard cards the overlord can choose from"))
	var grid := HFlowContainer.new()
	_rows.add_child(grid)
	for id: String in Overlord.CARDS:
		var check := CheckBox.new()
		check.text = Overlord.card_name(id) + (" (%s, %d XP)" % [Overlord.type_names(Overlord.CARDS[id]["types"]), Overlord.CARDS[id]["cost"]] if id != Overlord.REGROUP else "")
		check.tooltip_text = Overlord.card_text(id)
		check.button_pressed = id == Overlord.REGROUP or not _mission.overlord_removed.has(id)
		check.disabled = id == Overlord.REGROUP  # without it the hand never comes back
		check.toggled.connect(func(on: bool):
			_commit("Edit overlord deck", func():
				_mission.overlord_removed.erase(id)
				if not on:
					_mission.overlord_removed.append(id)))
		grid.add_child(check)
	var xp_row := HBoxContainer.new()
	_rows.add_child(xp_row)
	xp_row.add_child(_label("Extra XP for the overlord:"))
	var xp := SpinBox.new()
	xp.min_value = -20
	xp.max_value = 50
	xp.value = _mission.overlord_xp
	xp.tooltip_text = "Before the mission the overlord chooses up to %d cards (Regroup is free) and may spend %d XP + the party's XP + this." % [Overlord.HAND_SIZE, Overlord.BASE_XP]
	xp.value_changed.connect(func(value: float): _commit("Edit overlord XP", func(): _mission.overlord_xp = int(value)))
	xp_row.add_child(xp)
	_rows.add_child(HSeparator.new())
	_rows.add_child(_heading("Cards of this mission"))
	if _mission.overlord_cards.is_empty():
		var hint := Label.new()
		hint.text = "None yet. A card can be one the overlord chooses at the start, belong to a leader (it comes and goes with that monster), or be added by an Overlord Cards effect."
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.custom_minimum_size.x = 300
		_rows.add_child(hint)
	for card in _mission.overlord_cards:
		_rows.add_child(_block(card))


func _heading(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = &"HeadingLabel"
	return label


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	return label


func _check(text: String, tip: String, on: bool, commit: Callable) -> CheckBox:
	var check := CheckBox.new()
	check.text = text
	check.tooltip_text = tip
	check.button_pressed = on
	check.toggled.connect(func(value: bool): _commit("Edit overlord card", commit.bind(value)))
	return check


func _block(card: OverlordCard) -> Control:
	var panel := PanelContainer.new()
	var box := VBoxContainer.new()
	panel.add_child(box)

	var top := HBoxContainer.new()
	box.add_child(top)
	top.add_child(_label("Name:"))
	var name_edit := LineEdit.new()
	name_edit.text = card.name
	name_edit.placeholder_text = "e.g. Bat Swarm"
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var commit_name := func():
		if name_edit.text != card.name:
			_commit("Edit overlord card", func(): card.name = name_edit.text)
	name_edit.focus_exited.connect(commit_name)
	name_edit.text_submitted.connect(func(_text: String): commit_name.call())
	top.add_child(name_edit)
	var remove := Button.new()
	remove.text = "×"
	remove.tooltip_text = "Remove this card"
	remove.pressed.connect(func():
		_commit("Remove overlord card", func(): _mission.overlord_cards.erase(card))
		_rebuild())
	top.add_child(remove)

	box.add_child(ProseEdit.build(card.text, "What the overlord and, when it is turned over, the table reads", Vector2(420, 80), _mission.characters,
		func() -> String: return "The text of a card the players' opponent plays in a dungeon crawler mission: a short flavour line and what it does.",
		func(text: String): _commit("Edit overlord card", func(): card.text = text)))

	var when := HFlowContainer.new()
	box.add_child(when)
	when.add_theme_constant_override("h_separation", 8)
	when.add_child(_label("Types:"))
	for value: int in Overlord.CardType.values():
		when.add_child(_check(Overlord.type_name(value), Overlord.type_hint(value), card.types.has(value), func(on: bool):
			card.types.erase(value)
			if on:
				card.types.append(value)
			card.types.sort()))
	when.add_child(_label("Turned over:"))
	var moment := OptionButton.new()
	for value: int in MOMENTS:
		moment.add_item(MOMENTS[value], value)
	moment.select(moment.get_item_index(card.moment))
	moment.item_selected.connect(func(index: int): _commit("Edit overlord card", func(): card.moment = moment.get_item_id(index)))
	when.add_child(moment)
	when.add_child(_label("Leader:"))
	var leader := OptionButton.new()
	leader.tooltip_text = "The card is in the deck only while this monster is on the board and awake"
	leader.add_item("None")
	var names := _mission.monster_names()
	if card.leader != "" and not names.has(card.leader):
		names.append(card.leader)
	for monster_name in names:
		leader.add_item(monster_name)
	leader.select(names.find(card.leader) + 1)
	leader.item_selected.connect(func(index: int):
		_commit("Edit overlord card", func(): card.leader = "" if index == 0 else names[index - 1])
		_rebuild())
	when.add_child(leader)
	if card.leader == "":
		when.add_child(_check("Can be chosen at the start", "Off: only an Overlord Cards effect brings it", card.in_deck, func(on: bool): card.in_deck = on))
		when.add_child(_label("XP:"))
		var cost := SpinBox.new()
		cost.max_value = 20
		cost.value = card.cost
		cost.tooltip_text = "What it costs the overlord to take this card into the hand"
		cost.value_changed.connect(func(value: float): _commit("Edit overlord card", func(): card.cost = int(value)))
		when.add_child(cost)
	when.add_child(_check("Choose a hero", "The overlord picks a hero with it: the acting hero of the effects, [active_hero] in texts", card.asks_hero, func(on: bool): card.asks_hero = on))
	when.add_child(_check("Only once", "Regroup does not bring it back", card.single_use, func(on: bool): card.single_use = on))

	box.add_child(_label("Can be played while (empty = always):"))
	for condition in card.conditions:
		box.add_child(_editor.build_condition_row(card.conditions, condition, _rebuild))
	box.add_child(_add_button("Add Condition", func():
		var condition := Condition.new()
		_commit("Add condition", func(): card.conditions.append(condition))))
	box.add_child(_label("Effects:"))
	for effect in card.effects:
		box.add_child(_editor.build_effect_row(card.effects, effect, _rebuild))
	box.add_child(_editor.with_clipboard(_add_button("Add Effect", func():
		var effect := Effect.new()
		_commit("Add effect", func(): card.effects.append(effect))), card.effects, _rebuild))
	return panel


func _add_button(text: String, add: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	button.pressed.connect(func():
		add.call()
		_rebuild())
	return button
