class_name TriggersDialog
extends Window

## Editor for MissionData.triggers - the story layer's rules that fire when something
## happens, opened via CreatorSaveLoad's "Triggers…" button. A trigger watches EITHER a
## round-loop checkpoint (RoundCheckpoint - e.g. "before the monster phase") OR an event (a
## prop action's action_id - fires the instant a player reports that action) and, when
## all its Conditions hold, applies its Effects. Unlike an objective (reached once, then
## done) a trigger can repeat: untick "One shot" for "every round...". Triggers at the
## same moment fire in priority order (lower first), each re-checking its conditions
## against the state the earlier ones left behind.
##
## A flat scrollable list, one block per trigger (like PropActionsDialog); the conditions
## and effects are edited with the shared EffectEditor widgets. One instance, created in
## code by CreatorSaveLoad and reused via open_for(); every edit goes through
## operation_history.record() then layered_map.notify_objects_changed().

var operation_history: OperationHistory
var layered_map: LayeredMap

const CHECKPOINT_LABELS := {
	RoundCheckpoint.Checkpoint.BEFORE_PLAYER_PHASE: "Before the player phase",
	RoundCheckpoint.Checkpoint.PLAYER_PHASE: "Player phase starts",
	RoundCheckpoint.Checkpoint.AFTER_PLAYER_PHASE: "After the player phase",
	RoundCheckpoint.Checkpoint.BEFORE_DARKNESS_PHASE: "Before the monster phase",
	RoundCheckpoint.Checkpoint.DARKNESS_PHASE: "Monster phase starts",
	RoundCheckpoint.Checkpoint.AFTER_DARKNESS_PHASE: "After the monster phase",
}

var _mission: MissionData
var _editor: EffectEditor
var _rows_container: VBoxContainer
var _empty_label: Label


func _ready() -> void:
	title = "Triggers"
	size = Vector2i(560, 560)
	close_requested.connect(hide)
	visible = false

	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 8
	root.offset_top = 8
	root.offset_right = -8
	root.offset_bottom = -8
	add_child(root)
	root.add_child(FullScreenWindow.header("Triggers", hide))
	root.add_child(HSeparator.new())

	_empty_label = Label.new()
	_empty_label.text = "No triggers yet."
	root.add_child(_empty_label)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)

	_rows_container = VBoxContainer.new()
	_rows_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows_container)

	var add_button := Button.new()
	add_button.text = "Add Trigger"
	add_button.pressed.connect(_on_add_trigger_pressed)
	root.add_child(add_button)

	_editor = EffectEditor.new()
	_editor.setup(self, _commit_field)


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and FullScreenWindow.handle_undo_key(event, operation_history):
		get_viewport().set_input_as_handled()


## An undo/redo swaps the whole mission for a copy: pick the new triggers up.
func _on_mission_maybe_replaced() -> void:
	if not visible or layered_map.mission == _mission:
		return
	_editor.hide_nested()
	_mission = layered_map.mission
	_editor.mission = _mission
	_rebuild_rows()


## Public - CreatorSaveLoad calls this from its "Triggers…" button.
func open_for(mission: MissionData) -> void:
	if layered_map != null and not layered_map.mission_objects_changed.is_connected(_on_mission_maybe_replaced):
		layered_map.mission_objects_changed.connect(_on_mission_maybe_replaced)
	_mission = mission
	_editor.mission = mission
	_rebuild_rows()
	FullScreenWindow.show(self)


func _commit_field(label: String, mutate: Callable) -> void:
	operation_history.record(label, mutate)
	layered_map.notify_objects_changed()


func _rebuild_rows() -> void:
	# queue_free(): called from a block's own button handler (see PropActionsDialog).
	for child in _rows_container.get_children():
		child.queue_free()
	if _mission == null:
		return
	_empty_label.visible = _mission.triggers.is_empty()
	for trigger in _mission.triggers:
		_rows_container.add_child(_build_trigger_block(trigger))
		_rows_container.add_child(HSeparator.new())


func _build_trigger_block(trigger: MissionTrigger) -> Control:
	var panel := PanelContainer.new()
	var box := VBoxContainer.new()
	panel.add_child(box)

	# --- when: a checkpoint or an event
	var when_row := HBoxContainer.new()
	box.add_child(when_row)
	when_row.add_child(_label("When:"))
	var kind_option := OptionButton.new()
	kind_option.add_item("Round checkpoint", 0)
	kind_option.add_item("Event (a prop action)", 1)
	var is_event := trigger.checkpoint == RoundCheckpoint.Checkpoint.NONE
	kind_option.select(1 if is_event else 0)
	when_row.add_child(kind_option)

	var checkpoint_option := OptionButton.new()
	var checkpoint_ids: Array[int] = []
	for checkpoint in CHECKPOINT_LABELS:
		checkpoint_option.add_item(CHECKPOINT_LABELS[checkpoint])
		checkpoint_ids.append(checkpoint)
	checkpoint_option.select(checkpoint_ids.find(trigger.checkpoint))
	checkpoint_option.item_selected.connect(func(index: int):
		_commit_field("Edit trigger checkpoint", func(): trigger.checkpoint = checkpoint_ids[index] as RoundCheckpoint.Checkpoint)
	)
	when_row.add_child(checkpoint_option)

	# The event picker lists every action id used by a prop (plus the current one if it
	# matches none - e.g. its prop was since removed - so nothing is silently lost).
	var event_option := OptionButton.new()
	var event_ids := _known_event_ids()
	if trigger.event_id != "" and not event_ids.has(trigger.event_id):
		event_ids.append(trigger.event_id)
	for event_id in event_ids:
		event_option.add_item(_event_text(event_id))
	event_option.select(event_ids.find(trigger.event_id))
	event_option.item_selected.connect(func(index: int):
		_commit_field("Edit trigger event", func(): trigger.event_id = event_ids[index])
		_rebuild_rows()
	)
	when_row.add_child(event_option)

	# More events that fire the same trigger ("or"): one row each, plus a button to add another.
	var or_box := VBoxContainer.new()
	box.add_child(or_box)
	for extra_index in trigger.extra_event_ids.size():
		var or_row := HBoxContainer.new()
		or_row.add_child(_label("or"))
		var or_option := OptionButton.new()
		var or_ids := _known_event_ids()
		var current: String = trigger.extra_event_ids[extra_index]
		if current != "" and not or_ids.has(current):
			or_ids.append(current)
		for or_id in or_ids:
			or_option.add_item(_event_text(or_id))
		or_option.select(or_ids.find(current))
		or_option.item_selected.connect(func(index: int):
			_commit_field("Edit trigger event", func(): trigger.extra_event_ids[extra_index] = or_ids[index])
			_rebuild_rows()
		)
		or_row.add_child(or_option)
		var or_remove := Button.new()
		or_remove.text = "×"
		or_remove.tooltip_text = "Remove this event"
		or_remove.pressed.connect(func():
			_commit_field("Remove trigger event", func(): trigger.extra_event_ids.remove_at(extra_index))
			_rebuild_rows()
		)
		or_row.add_child(or_remove)
		or_box.add_child(or_row)
	var add_or := Button.new()
	add_or.text = "+ or another event"
	add_or.tooltip_text = "Fire this trigger when this OR another event happens"
	add_or.disabled = event_ids.is_empty()
	add_or.pressed.connect(func():
		var unused := ""
		for candidate in event_ids:
			if candidate != trigger.event_id and not trigger.extra_event_ids.has(candidate):
				unused = candidate
				break
		if unused == "":
			unused = event_ids[0]
		_commit_field("Add trigger event", func(): trigger.extra_event_ids.append(unused))
		_rebuild_rows()
	)
	or_box.add_child(add_or)

	# "A monster is attacked / defeated" can be narrowed down to some monsters.
	var monster_row := _build_monster_row(trigger)
	box.add_child(monster_row)

	var update_when := func():
		var event_mode: bool = kind_option.selected == 1
		checkpoint_option.visible = not event_mode
		event_option.visible = event_mode
		or_box.visible = event_mode
		monster_row.visible = event_mode and MissionRuntime.picks_monsters(trigger)
	update_when.call()
	kind_option.item_selected.connect(func(index: int):
		_commit_field("Edit trigger kind", func():
			if index == 1:
				trigger.checkpoint = RoundCheckpoint.Checkpoint.NONE
				trigger.event_id = event_ids[0] if not event_ids.is_empty() else ""
			else:
				trigger.event_id = ""
				trigger.extra_event_ids.clear()
				trigger.checkpoint = RoundCheckpoint.Checkpoint.BEFORE_PLAYER_PHASE
		)
		if index == 1:
			event_option.select(0 if not event_ids.is_empty() else -1)
		else:
			checkpoint_option.select(checkpoint_ids.find(RoundCheckpoint.Checkpoint.BEFORE_PLAYER_PHASE))
		_rebuild_rows()  # the monster picker follows the new event
	)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	when_row.add_child(spacer)
	var remove_button := Button.new()
	remove_button.text = "×"
	remove_button.tooltip_text = "Remove this trigger"
	remove_button.pressed.connect(func():
		_commit_field("Remove trigger", func(): _mission.triggers.erase(trigger))
		_rebuild_rows()
	)
	when_row.add_child(remove_button)

	# --- priority + one shot
	var options_row := HBoxContainer.new()
	box.add_child(options_row)
	options_row.add_child(_label("Priority (lower fires first):"))
	var priority_spin := SpinBox.new()
	priority_spin.min_value = -999
	priority_spin.max_value = 999
	priority_spin.value = trigger.priority
	priority_spin.value_changed.connect(func(value: float):
		_commit_field("Edit trigger priority", func(): trigger.priority = int(value))
	)
	options_row.add_child(priority_spin)
	var one_shot_check := CheckBox.new()
	one_shot_check.text = "One shot (fires only once)"
	one_shot_check.button_pressed = trigger.one_shot
	one_shot_check.toggled.connect(func(pressed: bool):
		_commit_field("Edit trigger one-shot", func(): trigger.one_shot = pressed)
	)
	options_row.add_child(one_shot_check)

	# --- conditions + effects (the shared editor widgets)
	box.add_child(HSeparator.new())
	box.add_child(_label("Conditions (implicit AND - empty = always):"))
	for condition in trigger.conditions:
		box.add_child(_editor.build_condition_row(trigger.conditions, condition, _rebuild_rows))
	var add_condition_button := Button.new()
	add_condition_button.text = "Add Condition"
	add_condition_button.pressed.connect(func():
		var condition := Condition.new()
		_commit_field("Add condition", func(): trigger.conditions.append(condition))
		_rebuild_rows()
	)
	box.add_child(add_condition_button)

	box.add_child(HSeparator.new())
	box.add_child(_label("Effects (applied when it fires):"))
	for effect in trigger.effects:
		box.add_child(_editor.build_effect_row(trigger.effects, effect, _rebuild_rows))
	var add_effect_button := Button.new()
	add_effect_button.text = "Add Effect"
	add_effect_button.pressed.connect(func():
		var effect := Effect.new()
		_commit_field("Add effect", func(): trigger.effects.append(effect))
		_rebuild_rows()
	)
	box.add_child(_editor.with_clipboard(add_effect_button, trigger.effects, _rebuild_rows))

	return panel


## The "Which monster:" picker of a trigger on a monster event (attacked / defeated): any, a monster group, a spawn area, a name or a label - one at a time.
func _build_monster_row(trigger: MissionTrigger) -> Control:
	var row := HBoxContainer.new()
	row.add_child(_label("Which monster:"))
	var option := OptionButton.new()
	option.tooltip_text = "The trigger only reacts to these monsters"
	row.add_child(option)
	var targets: Array = []  # [kind, value] per entry
	_fill_monster_targets(option, targets, trigger)
	# a group / spawn area / monster made in an effect's window since this block was built is listed when the picker opens
	option.get_popup().about_to_popup.connect(func(): _fill_monster_targets(option, targets, trigger))
	option.item_selected.connect(func(index: int):
		var picked: Array = targets[index]
		_commit_field("Edit which monster", func():
			trigger.monster_group_id = picked[1] if picked[0] == "group" else ""
			trigger.monster_spawn_id = picked[1] if picked[0] == "area" else ""
			trigger.monster_name = picked[1] if picked[0] == "name" else ""
			trigger.monster_label = picked[1] if picked[0] == "label" else ""
		)
	)
	return row


func _fill_monster_targets(option: OptionButton, targets: Array, trigger: MissionTrigger) -> void:
	option.clear()
	targets.clear()
	option.add_item("Any monster")
	targets.append(["", ""])
	for group in _mission.monster_groups:
		option.add_item("Group: %s" % group.display_name())
		targets.append(["group", group.id])
	for index in _mission.monster_spawns.size():
		var area: MonsterSpawn = _mission.monster_spawns[index]
		option.add_item("Spawned at: %s" % (area.reference_name if area.reference_name != "" else "Monster Spawn %d" % (index + 1)))
		targets.append(["area", area.id])
	for monster_name in _mission.monster_names():
		option.add_item("Named: %s" % monster_name)
		targets.append(["name", monster_name])
	for label in MonsterLabels.for_mission(_mission):
		option.add_item("Label: %s" % label)
		targets.append(["label", label])

	var kind := ""
	var value := ""
	if trigger.monster_group_id != "":
		kind = "group"
		value = trigger.monster_group_id
	elif trigger.monster_spawn_id != "":
		kind = "area"
		value = trigger.monster_spawn_id
	elif trigger.monster_name != "":
		kind = "name"
		value = trigger.monster_name
	elif trigger.monster_label != "":
		kind = "label"
		value = trigger.monster_label
	var selected := -1
	for index in targets.size():
		if targets[index][0] == kind and targets[index][1] == value:
			selected = index
	if selected < 0:  # deleted or renamed since: keep it visible, so nothing is silently changed
		var missing := {"group": "(a group that no longer exists)", "area": "(a spawn area that no longer exists)", "name": "Named: %s (no such monster)" % value,
			"label": "Label: %s (no such monster)" % value}
		option.add_item(missing[kind])
		targets.append([kind, value])
		selected = targets.size() - 1
	option.select(selected)


func _on_add_trigger_pressed() -> void:
	if _mission == null:
		return
	var trigger := MissionTrigger.new()
	trigger.id = _mission.allocate_object_id()
	trigger.checkpoint = RoundCheckpoint.Checkpoint.BEFORE_PLAYER_PHASE
	_commit_field("Add trigger", func(): _mission.triggers.append(trigger))
	_rebuild_rows()


## Every distinct, non-empty action_id of every prop in the mission - the events a
## trigger can listen for.
func _known_event_ids() -> Array[String]:
	var ids: Array[String] = []
	for built_in in MissionRuntime.BUILTIN_EVENTS:  # the game's own events first
		ids.append(built_in)
	for entry in _mission.interactables:
		for action in entry.actions:
			if action.action_id != "" and not ids.has(action.action_id):
				ids.append(action.action_id)
	return ids


## What the event picker shows: a built-in event in words, a prop action's id as it is.
func _event_text(event_id: String) -> String:
	if MissionRuntime.BUILTIN_EVENTS.has(event_id):
		return str(MissionRuntime.BUILTIN_EVENTS[event_id])
	return event_id


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	return label
