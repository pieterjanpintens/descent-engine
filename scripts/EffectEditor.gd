class_name EffectEditor
extends RefCounted

## The shared editor widgets for the story layer's Conditions and Effects (the rows,
## the value-type picker, the MATH operand editor, and the nested editor windows for a
## Test, an effect's own conditions, a message's variables and a spawn's monsters).
## ObjectivesDialog (objectives), PropActionsDialog (prop actions) and TriggersDialog
## (triggers) each own one instance, so every place that edits conditions/effects
## looks and behaves the same - there used to be a copy per dialog.
##
## Usage: `setup(host, commit)` once (host = the dialog Window the nested windows are
## added to; commit = the dialog's `_commit_field(label, mutate)`, which runs the change
## through the undo history), set `mission` whenever the dialog opens for a mission,
## then add `build_condition_row()` / `build_effect_row()` rows to the dialog's lists.
## `on_changed` of a row is what the dialog calls to rebuild its list after a
## remove/reorder.

enum _ValueType { STRING, BOOL, INT, FLOAT }

var mission: MissionData
## When not empty, the variables the dropdowns offer INSTEAD of the mission's (the campaign editor uses
## this editor for conditions/effects over the campaign's own variables - Campaign.all_variables()).
var campaign_variables: Array[MissionVariable] = []
## When not empty, the only effect types the type dropdown offers (the campaign editor: set variable / math).
var allowed_effect_types: Array[int] = []
## True where the effect belongs to a prop's action (PropActionsDialog): the object pickers then start with "Self".
var allow_self := false
## What "Self" is for the rows being built: nothing, the prop whose action it is (allow_self), or the monster whose own list it is (its defeat /
## health lists). -1 = by allow_self. Nested editors (Test, If / Else, answers, encounters) take it over from the effect they were opened for
## (_self_of), so a row deep inside a monster's list still offers the monster.
enum SelfKind { NONE, OBJECT, MONSTER, ALLY }  # (ALLY: only as a place)
const SELF_PLACE := {SelfKind.OBJECT: "Where this object stands", SelfKind.MONSTER: "Where this monster stands", SelfKind.ALLY: "Where this ally stands"}
var _self_override := -1
var _self_of: Dictionary = {}  # Effect -> SelfKind of the list it sits in
var _encounter_self := -1
var _ally_dialogs: Array[AllyDialog] = []
## Campaign mode (the campaign editor): "New variable…" adds to this list (the campaign's own `variables`) instead of the
## mission's, and `variables_changed` (if set) is called afterwards so the owner can rebuild its other pickers.
var campaign_mode := false
var campaign_target: Array[MissionVariable] = []
var variables_changed: Callable = Callable()
var host: Node
var _commit: Callable

var _level_formula_dialog: LevelFormulaDialog
var _test_editor: Window
var _test_editor_container: VBoxContainer
var _effect_conditions_editor: Window
var _effect_conditions_editor_container: VBoxContainer
var _message_variables_editor: Window
var _message_variables_editor_container: VBoxContainer


func setup(p_host: Node, p_commit: Callable) -> void:
	host = p_host
	_commit = p_commit
	_build_test_editor()
	_build_effect_conditions_editor()
	_build_message_variables_editor()


## For windows of their own that belong to this editor (AllyDialog).
func commit(label: String, mutate: Callable) -> void:
	_commit_field(label, mutate)


func _self_kind() -> int:
	return _self_override if _self_override >= 0 else (SelfKind.OBJECT if allow_self else SelfKind.NONE)


## Runs `build` with "Self" meaning `kind` for the rows it makes.
func _with_self(kind: int, build: Callable) -> void:
	var before := _self_override
	_self_override = kind
	build.call()
	_self_override = before


func build_effect_row_for(kind: int, effects_list: Array[Effect], effect: Effect, on_changed: Callable) -> Control:
	var before := _self_override
	_self_override = kind
	var row := build_effect_row(effects_list, effect, on_changed)
	_self_override = before
	return row


## An effects list's "Add" button with "Paste" and "Copy all" next to it (shown when there is something to paste / more than one effect to copy).
## `kind` = what "Self" is in that list (-1 = as for the rows being built).
func with_clipboard(add_button: Control, effects_list: Array[Effect], on_changed: Callable, kind: int = -1) -> Control:
	var self_kind := kind if kind >= 0 else _self_kind()
	var row := HFlowContainer.new()
	row.add_child(add_button)
	var paste := Button.new()
	paste.tooltip_text = "Add the copied effects at the end of this list"
	paste.add_to_group(EffectClipboard.PASTE_GROUP)
	_refresh_paste(paste)
	paste.pressed.connect(func():
		var pasted := EffectClipboard.paste(allowed_effect_types, is_same(effects_list, _defeat_list), self_kind != SelfKind.NONE)
		if pasted.is_empty():
			OS.alert("The copied effects cannot be used in this list.", "Paste")
			return
		_commit_field("Paste effects", func(): effects_list.append_array(pasted))
		on_changed.call()
	)
	row.add_child(paste)
	if effects_list.size() > 1:
		var copy_all := Button.new()
		copy_all.text = "Copy all"
		copy_all.tooltip_text = "Copy every effect of this list, to paste in any other list"
		copy_all.pressed.connect(func(): _copy(effects_list))
		row.add_child(copy_all)
	return row


func _copy(effects: Array[Effect]) -> void:
	EffectClipboard.copy(effects)
	for button: Button in host.get_tree().get_nodes_in_group(EffectClipboard.PASTE_GROUP):
		_refresh_paste(button)


static func _refresh_paste(button: Button) -> void:
	button.visible = not EffectClipboard.is_empty()
	button.text = "Paste" if EffectClipboard.size() < 2 else "Paste (%d)" % EffectClipboard.size()


func open_ally_dialog(effect: Effect, after: Callable) -> void:
	var window := AllyDialog.new()
	window.visible = false
	host.add_child(window)
	_ally_dialogs.append(window)
	window.tree_exited.connect(func(): _ally_dialogs.erase(window))
	window.open(self, effect, after)


func _commit_field(label: String, mutate: Callable) -> void:
	_commit.call(label, mutate)


## Closes the small nested editors (Edit Test, Conditions, Variables, Monsters, Loot) - they hold effects of the old
## mission, so they must go when an undo/redo replaces the mission under them.
func hide_nested() -> void:
	for window: Window in [_test_editor, _effect_conditions_editor, _message_variables_editor, _spawn_monsters_editor, _loot_editor, _defeat_editor, _surprise_editor, _question_editor, _branch_editor, _encounter_window]:
		if window != null:
			window.hide()
	for window: AllyDialog in _ally_dialogs.duplicate():
		window.queue_free()
	_ally_dialogs.clear()
	_self_of.clear()
	_branch_stack.clear()


## Swaps `item` with its neighbor `delta` slots away (-1 = up/earlier,
## +1 = down/later) - a no-op if `item` is already at that end of the
## array. Added 2026-09-17 so reordering a condition/effect doesn't mean
## deleting everything just to re-add it in the right order ("its kinda
## shitty having to delete all because you want to add something in the
## beginning"). Takes a plain `Array` rather than a typed one - a typed
## `Array[Condition]`/`Array[Effect]` is still a real Array object
## underneath in GDScript, so passing it in untyped and mutating it in
## place still affects the original caller's array.
func _move_in_array(array: Array, item, delta: int) -> bool:
	var index := array.find(item)
	if index == -1:
		return false
	var target := index + delta
	if target < 0 or target >= array.size():
		return false
	array[index] = array[target]
	array[target] = item
	return true


## The names the "how many" formula of a random spawn can use (the level formula's names, without "level": no single monster is meant).
## The mission's characters / name for the text boxes; there is no mission when the macro manager edits a recipe's loot.
func _characters() -> Array[NarratorCharacter]:
	var list: Array[NarratorCharacter] = []
	if mission != null:
		list = mission.characters
	return list


func _mission_name() -> String:
	return mission.mission_name if mission != null else ""


func _random_count_names() -> Array[String]:
	var names: Array[String] = []
	for variable_name in LevelFormula.variables(mission):
		if variable_name != "level":
			names.append(variable_name)
	return names


## The odds of a Test for the author: two black dice, advantages turned into successes (fatigue), per stat modifier -1 .. +2; toward an
## accumulated total the average number of rolls instead.
static func test_odds_text(required: int, accumulated: bool) -> String:
	var parts: Array[String] = []
	for modifier in [-1, 0, 1, 2]:
		var shown := "%+d" % modifier if modifier != 0 else "0"
		if accumulated:
			var rolls := Dice.average_rolls(Dice.TEST_POOL, required, modifier)
			parts.append("%s: %s" % [shown, "never" if rolls < 0.0 else "%.1f rolls" % rolls])
		else:
			parts.append("%s: %d%%" % [shown, roundi(Dice.chance_at_least(Dice.TEST_POOL, required, modifier) * 100.0)])
	return ("On average with two black dice (advantage used), per stat modifier - " if accumulated else
		"Chance with two black dice (advantage used), per stat modifier - ") + ", ".join(parts)


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	return label


## A label that wraps at `width` (a wrapping label with no minimum width wraps per letter).
func _wrapped_label(text: String, width: int) -> Label:
	var label := _label(text)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = width
	return label


## The width of the small list windows (an effect's conditions, a monster's spawn conditions, the $1/$2 variables): a condition row is long.
const LIST_WINDOW_WIDTH := 640


## Built-in variable names (MissionRuntime.BUILTIN_TYPES) plus every
## declared MissionData.custom_variables name - the full set a Condition/
## Effect's variable_name can validly reference right now.
## The declared type (MissionVariable.Type as int) of a variable the pickers offer, -1 when unknown. Built-ins are INT.
func _declared_type_of(variable_name: String) -> int:
	if not campaign_variables.is_empty():
		for variable in campaign_variables:
			if variable.name == variable_name:
				return variable.type
		return -1
	if MissionRuntime.BUILTIN_TYPES.has(variable_name):
		return int(MissionRuntime.BUILTIN_TYPES[variable_name])
	for variable in mission.custom_variables:
		if variable.name == variable_name:
			return variable.type
	return MissionVariable.Type.INT if MonsterLabels.count_variables(mission).has(variable_name) else -1


## Whether `value` is a usable value for a variable of this declared type (an INT is fine for a FLOAT variable).
func _value_fits_type(value: Variant, declared: int) -> bool:
	match declared:
		MissionVariable.Type.BOOL:
			return typeof(value) == TYPE_BOOL
		MissionVariable.Type.INT:
			return typeof(value) == TYPE_INT
		MissionVariable.Type.FLOAT:
			return typeof(value) == TYPE_FLOAT or typeof(value) == TYPE_INT
		MissionVariable.Type.STRING:
			return typeof(value) == TYPE_STRING
	return true


func _zero_for_type(declared: int) -> Variant:
	match declared:
		MissionVariable.Type.BOOL:
			return false
		MissionVariable.Type.INT:
			return 0
		MissionVariable.Type.FLOAT:
			return 0.0
		MissionVariable.Type.STRING:
			return ""
	return null


func _known_variable_names() -> Array[String]:
	if not campaign_variables.is_empty():
		var campaign_names: Array[String] = []
		for variable in campaign_variables:
			campaign_names.append(variable.name)
		return campaign_names
	var names: Array[String] = ["round_number", "player_count", "affliction_damage", "difficulty", "monsters_on_the_map", "party_wounds", "ai_bot", "overlord_available", "active_hero", "other_hero"]
	for variable in mission.custom_variables:
		names.append(variable.name)
	names.append_array(_label_count_names())
	return names


## The monster counts per label (undead_on_the_map) the pickers offer: only for labels the mission's monsters have, the others are always 0.
func _label_count_names() -> Array[String]:
	var names: Array[String] = []
	names.assign(MonsterLabels.count_variables(mission, true).keys())
	return names


## A dropdown of _known_variable_names() (new 2026-09-14, replacing a
## free-text LineEdit - "can we provide them in a dropdown... instead of
## requiring a string") - shared by build_condition_row()/
## build_effect_row() below.
## Selects nothing (blank) if `current_name` isn't among them - e.g.
## authored before the variable was declared, or a since-renamed/deleted
## one - rather than silently picking the first entry and corrupting the
## data; the underlying value stays whatever it was until the user
## actively picks something from the dropdown.
func _build_variable_name_option(current_name: String, on_commit: Callable) -> OptionButton:
	var option := OptionButton.new()
	_wire_variable_option(option, _known_variable_names, current_name, -1, on_commit)
	return option


## Same as _known_variable_names() but filtered to variables actually
## declared INT (built-ins round_number/player_count are both INT, plus
## any custom_variables entry with type == MissionVariable.Type.INT) -
## Effect.Type.MATH's own operand pickers use this instead of the
## unfiltered list, since a math result and both its operands are always
## plain GDScript ints, not the general Variant every other Condition/
## Effect value has to support - requested directly ("allow the operands
## be value (int) or a other variable... filtered to the ones of type
## int").
func _known_int_variable_names() -> Array[String]:
	if not campaign_variables.is_empty():
		var campaign_names: Array[String] = []
		for variable in campaign_variables:
			if variable.type == MissionVariable.Type.INT:
				campaign_names.append(variable.name)
		return campaign_names
	var names: Array[String] = ["round_number", "player_count", "affliction_damage", "difficulty", "monsters_on_the_map", "party_wounds"]
	for variable in mission.custom_variables:
		if variable.type == MissionVariable.Type.INT:
			names.append(variable.name)
	names.append_array(_label_count_names())
	return names


## Builds one MATH operand's mini-editor: a "Var" CheckBox toggling
## literal-vs-variable, plus whichever ONE widget matches (a SpinBox for a
## literal int, or an OptionButton of _known_int_variable_names() for a
## variable reference) - same "build both, toggle .visible" trick
## _build_value_editor() already uses for its own type picker. `prefix` is
## "math_operand_a_" or "math_operand_b_" - reads/writes the three
## matching Effect fields (`<prefix>is_variable`/`<prefix>literal`/
## `<prefix>variable`) via Object.get()/set() (dynamic property access by
## name) rather than two near-identical copies of this function, since
## that's the only thing that differs between operand A and B.
func _build_math_operand_editor(effect: Effect, prefix: String) -> Control:
	var box := HBoxContainer.new()

	var is_variable_check := CheckBox.new()
	is_variable_check.text = "Var"
	is_variable_check.button_pressed = effect.get(prefix + "is_variable")
	box.add_child(is_variable_check)

	var literal_spin := SpinBox.new()
	literal_spin.min_value = -999999
	literal_spin.max_value = 999999
	literal_spin.step = 1
	literal_spin.value = effect.get(prefix + "literal")
	box.add_child(literal_spin)

	var variable_option := OptionButton.new()
	_wire_variable_option(variable_option, _known_int_variable_names, effect.get(prefix + "variable"), MissionVariable.Type.INT, func(picked: String):
		_commit_field("Edit math operand variable", func(): effect.set(prefix + "variable", picked))
	)
	box.add_child(variable_option)

	var update_visibility := func():
		var is_var: bool = is_variable_check.button_pressed
		literal_spin.visible = not is_var
		variable_option.visible = is_var
	update_visibility.call()

	is_variable_check.toggled.connect(func(pressed: bool):
		_commit_field("Edit math operand mode", func(): effect.set(prefix + "is_variable", pressed))
		update_visibility.call()
	)
	literal_spin.value_changed.connect(func(new_value: float):
		_commit_field("Edit math operand value", func(): effect.set(prefix + "literal", int(new_value)))
	)

	return box


## `conditions_list` (changed 2026-09-18 from a typed `holder: MissionObjective` -
## the ONLY thing holder was ever used for was `holder.conditions.find()`/
## `.erase()` - same refactor `build_effect_row()`'s own `effects_list`
## parameter already went through, for the same reason: a plain array
## reference works identically whether it's an objective's own
## `.conditions`, an optional objective's `.conditions`, or - new the same
## day - an `Effect`'s own `.conditions` (see _open_effect_conditions_editor()
## below), which isn't a `MissionObjective` at all). `on_changed` lets each
## caller decide what to rebuild after a remove/reorder (the outer panel,
## the nested optional-objective editor, or the nested effect-conditions
## editor).
func build_condition_row(conditions_list: Array[Condition], condition: Condition, on_changed: Callable) -> Control:
	var row := HFlowContainer.new()  # wraps when the editor is narrow

	# An unset value (null) would never match the variable's type at play time (the condition is then false for good), so it starts at the
	# variable's own zero value - the editor below then shows the right widget (a Bool check box for a yes/no variable).
	var declared_type := _declared_type_of(condition.variable_name)
	if declared_type != -1 and typeof(condition.value) == TYPE_NIL:
		condition.value = _zero_for_type(declared_type)
	var var_option := _build_variable_name_option(condition.variable_name, func(new_name: String):
		_commit_field("Edit condition variable", func():
			condition.variable_name = new_name
			var new_type := _declared_type_of(new_name)
			if new_type != -1 and not _value_fits_type(condition.value, new_type):
				condition.value = _zero_for_type(new_type)
		)
		on_changed.call_deferred()  # not while this dropdown is still handling its own click
	)
	row.add_child(var_option)

	var operator_option := OptionButton.new()
	operator_option.add_item("=", Condition.Operator.EQUALS)
	operator_option.add_item("!=", Condition.Operator.NOT_EQUALS)
	operator_option.add_item(">", Condition.Operator.GREATER)
	operator_option.add_item(">=", Condition.Operator.GREATER_EQUAL)
	operator_option.add_item("<", Condition.Operator.LESS)
	operator_option.add_item("<=", Condition.Operator.LESS_EQUAL)
	operator_option.add_item("mod = 0", Condition.Operator.MULTIPLE_OF)
	operator_option.set_item_tooltip(operator_option.get_item_index(Condition.Operator.MULTIPLE_OF), "True when the variable is a whole multiple of the value (variable mod value = 0), e.g. round_number mod 3 = 0 is every third round.")
	operator_option.add_item("mod != 0", Condition.Operator.NOT_MULTIPLE_OF)
	operator_option.set_item_tooltip(operator_option.get_item_index(Condition.Operator.NOT_MULTIPLE_OF), "True when the variable is NOT a whole multiple of the value (variable mod value is not 0), e.g. round_number mod 2 != 0 is every odd round.")
	operator_option.select(operator_option.get_item_index(condition.operator))
	operator_option.item_selected.connect(func(_index):
		var value: int = operator_option.get_selected_id()
		_commit_field("Edit condition operator", func(): condition.operator = value)
	)
	row.add_child(operator_option)

	row.add_child(_build_value_editor(condition.value, func(new_value): _commit_field("Edit condition value", func(): condition.value = new_value)))

	var move_up_button := Button.new()
	move_up_button.text = "↑"
	move_up_button.tooltip_text = "Move up"
	move_up_button.disabled = conditions_list.find(condition) == 0
	move_up_button.pressed.connect(func():
		_commit_field("Reorder condition", func(): _move_in_array(conditions_list, condition, -1))
		on_changed.call()
	)
	row.add_child(move_up_button)

	var move_down_button := Button.new()
	move_down_button.text = "↓"
	move_down_button.tooltip_text = "Move down"
	move_down_button.disabled = conditions_list.find(condition) == conditions_list.size() - 1
	move_down_button.pressed.connect(func():
		_commit_field("Reorder condition", func(): _move_in_array(conditions_list, condition, 1))
		on_changed.call()
	)
	row.add_child(move_down_button)

	var remove_button := Button.new()
	remove_button.text = "×"
	remove_button.pressed.connect(func():
		_commit_field("Remove condition", func(): conditions_list.erase(condition))
		on_changed.call()
	)
	row.add_child(remove_button)

	return row


## `type_option` (Set Variable/Show Stage/Remove Object/Test) picks between
## pre-built widget groups shown one at a time - same "build all, toggle
## .visible" trick _build_value_editor() below already uses for its own
## String/Bool/Int/Float picker. Show Stage's group_option has no "(root)"
## entry - showing a stage for the mission root doesn't mean anything.
## `effects_list` (new 2026-09-14, replacing a typed `holder: MissionObjective` -
## the ONLY thing holder was ever used for was `holder.effects.erase(effect)`)
## is the actual Array[Effect] this row's effect lives in - a plain array
## reference works identically whether that's an objective's own `.effects`
## or a RUN_TEST effect's nested `.pass_effects`/`.fail_effects`, which is
## what lets this same row-builder recurse into a Test's own branches (see
## the RUN_TEST widget group below and _open_test_editor()).
func build_effect_row(effects_list: Array[Effect], effect: Effect, on_changed: Callable) -> Control:
	var row := HFlowContainer.new()  # wraps when the editor is narrow
	var self_kind := _self_kind()
	_self_of[effect] = self_kind

	var type_option := OptionButton.new()
	for entry in [["Set Variable", Effect.Type.SET_VARIABLE], ["Show Stage", Effect.Type.SHOW_STAGE], ["Remove Object", Effect.Type.REMOVE_OBJECT],
			["Test", Effect.Type.RUN_TEST], ["Show Message", Effect.Type.SHOW_MESSAGE], ["Move Object", Effect.Type.MOVE_OBJECT], ["Move Object By", Effect.Type.MOVE_OBJECT_BY],
			["Math", Effect.Type.MATH], ["Spawn Monsters", Effect.Type.SPAWN_MONSTERS], ["Spawn Random Monsters", Effect.Type.SPAWN_RANDOM_MONSTERS], ["Loot", Effect.Type.LOOT],
			["Show Object", Effect.Type.SHOW_OBJECT], ["Hide Object", Effect.Type.HIDE_OBJECT], ["Wake Monsters", Effect.Type.WAKE_MONSTERS], ["Ask Question", Effect.Type.ASK_QUESTION], ["If / Else", Effect.Type.IF_ELSE], ["Repeat", Effect.Type.REPEAT], ["Switch Table", Effect.Type.SWITCH_TABLE], ["Highlight Area", Effect.Type.HIGHLIGHT_AREA],
			["Condition on Monsters", Effect.Type.CONDITION_MONSTERS], ["Damage Monsters", Effect.Type.DAMAGE_MONSTERS], ["Monster Boon", Effect.Type.MONSTER_BOON], ["Monster Target", Effect.Type.MONSTER_TARGET], ["Move Monsters", Effect.Type.MOVE_MONSTERS],
			["Move Floor Tile", Effect.Type.MOVE_FLOOR_TILE], ["Monster Escapes", Effect.Type.MONSTER_ESCAPES], ["Encounter", Effect.Type.ENCOUNTER], ["Overlord Cards", Effect.Type.OVERLORD_CARDS], ["Overlord Plays a Card", Effect.Type.OVERLORD_PLAY], ["Overlord New Hand", Effect.Type.OVERLORD_NEW_HAND],
			["Add Ally", Effect.Type.ADD_ALLY], ["Change Ally", Effect.Type.CHANGE_ALLY], ["Remove Ally", Effect.Type.REMOVE_ALLY]]:
		if entry[1] == Effect.Type.MONSTER_ESCAPES and not is_same(effects_list, _defeat_list) and effect.type != entry[1]:
			continue  # only a monster's own "When defeated" list can use it
		if allowed_effect_types.is_empty() or allowed_effect_types.has(entry[1]):
			type_option.add_item(entry[0], entry[1])
	type_option.select(type_option.get_item_index(effect.type))
	row.add_child(type_option)

	var effect_declared_type := _declared_type_of(effect.variable_name)
	if effect.type == Effect.Type.SET_VARIABLE and effect_declared_type != -1 and typeof(effect.value) == TYPE_NIL:
		effect.value = _zero_for_type(effect_declared_type)  # see build_condition_row(): an unset value never matches the variable's type
	var var_option := _build_variable_name_option(effect.variable_name, func(new_name: String):
		_commit_field("Edit effect variable", func():
			effect.variable_name = new_name
			var new_type := _declared_type_of(new_name)
			if effect.type == Effect.Type.SET_VARIABLE and new_type != -1 and not _value_fits_type(effect.value, new_type):
				effect.value = _zero_for_type(new_type)
		)
		if effect.type == Effect.Type.SET_VARIABLE:
			on_changed.call_deferred()
	)
	row.add_child(var_option)

	var value_editor := _build_value_editor(effect.value, func(new_value): _commit_field("Edit effect value", func(): effect.value = new_value))
	row.add_child(value_editor)

	var group_option := OptionButton.new()
	var group_ids: Array[String] = []
	for group in mission.groups:
		if group is MissionTable:
			continue  # a Table is switched to (Switch Table), not revealed
		group_option.add_item(group.reference_name if group.reference_name != "" else "(unnamed group)")
		group_ids.append(group.id)
	var initial_group_index := group_ids.find(effect.target_group_id)
	group_option.select(initial_group_index)
	group_option.item_selected.connect(func(index: int):
		if index >= 0 and index < group_ids.size():
			_commit_field("Edit effect target stage", func(): effect.target_group_id = group_ids[index])
	)
	row.add_child(group_option)

	## Every prop plus every floor/underlay tile - not groups, which have
	## no GridMap presence to remove. The origin-cell suffix disambiguates
	## entries sharing a mesh name (several "gate"s, or every plain "1a"
	## floor tile) - genuinely needed here unlike the group picker above,
	## since groups are already uniquely named.
	var object_option := OptionButton.new()
	var object_ids: Array[String] = []
	if self_kind == SelfKind.OBJECT or self_kind == SelfKind.MONSTER:
		object_option.add_item("Self (this object)" if self_kind == SelfKind.OBJECT else "Self (this monster)")
		object_ids.append(Effect.SELF_ID)
	var removable_nodes: Array = []
	removable_nodes.append_array(mission.interactables)
	removable_nodes.append_array(mission.floor_placements)
	removable_nodes.append_array(mission.underlay_placements)
	for node in removable_nodes:
		var label: String = node.reference_name if node.reference_name != "" else node.mesh_item_name
		object_option.add_item("%s (%s)" % [label, node.origin_cell])
		object_ids.append(node.id)
	var initial_object_index := object_ids.find(effect.target_object_id)
	object_option.select(initial_object_index)
	object_option.item_selected.connect(func(index: int):
		if index >= 0 and index < object_ids.size():
			_commit_field("Edit effect target object", func(): effect.target_object_id = object_ids[index])
	)
	row.add_child(object_option)

	## SWITCH_TABLE - which Table the physical table is reset to (the main table, or one of the extra Tables); see MissionTable.
	var table_option := OptionButton.new()
	var table_ids: Array[String] = [Effect.MAIN_TABLE]
	table_option.add_item("Main table")
	for table in mission.tables():
		table_option.add_item("Table: %s" % (table.reference_name if table.reference_name != "" else "(unnamed table)"))
		table_ids.append(table.id)
	table_option.tooltip_text = "Resets the table: everything of the current Table goes back in the box, the monsters are removed, and this Table is set up with the heroes on its start squares."
	table_option.select(table_ids.find(effect.target_group_id))
	table_option.item_selected.connect(func(index: int):
		if index >= 0 and index < table_ids.size():
			_commit_field("Edit effect table", func(): effect.target_group_id = table_ids[index])
	)
	row.add_child(table_option)

	## RUN_TEST's full editor (attribute + threshold + accumulate variable +
	## two nested effect lists) doesn't fit in one row - a compact button
	## opens a small nested Window instead, same "a dialog opens a smaller
	## dialog" pattern _open_optional_editor() already establishes.
	var test_button := Button.new()
	test_button.text = "Edit Test…"
	test_button.pressed.connect(func(): _open_test_editor(effect))
	row.add_child(test_button)

	## SHOW_MESSAGE - a plain narrative popup (OK button, no branching), see
	## Effect.gd's own doc. The message text stays inline (the common case
	## - most messages reference nothing) - only the ordered
	## message_variables list (new 2026-09-19, $1/$2/... placeholders) gets
	## its own nested editor, same "doesn't fit one row, open a small
	## Window" reasoning as "Edit Test…"/"Conditions…" above.
	var message_edit := ProseEdit.build(effect.message, "Message shown to the table, e.g. \"$1 gave you the key.\"", Vector2(480, 130), _characters(),
		func(): return "Text for the board game Descent: Legends of the Dark. This is a message popup shown to the players during a mission (placeholders like $1 are replaced by variable values - keep them). Mission: %s." % _mission_name(),
		func(new_text: String): _commit_field("Edit effect message", func(): effect.message = new_text))
	row.add_child(message_edit)

	## ASK_QUESTION reuses the message text above as the question; "Edit answers…" holds the Yes / No effect lists, or the list of options.
	var question_button := Button.new()
	question_button.text = "Edit answers…" if effect.answers.is_empty() else "Edit answers… (%d options)" % effect.answers.size()
	question_button.tooltip_text = "The answers the table can give (Yes / No, or your own list of options) and what each one does"
	question_button.pressed.connect(func(): _open_question_editor(effect))
	row.add_child(question_button)

	## ENCOUNTER: a title, the background picture and the story (pages and choices) in the full-screen story editor.
	var encounter_box := HBoxContainer.new()
	var encounter_title := LineEdit.new()
	encounter_title.placeholder_text = "Title (optional)"
	encounter_title.custom_minimum_size.x = 170
	encounter_title.text = effect.encounter_title
	var commit_title := func(_typed: String = ""):
		if encounter_title.text != effect.encounter_title:
			var typed := encounter_title.text
			_commit_field("Edit encounter title", func(): effect.encounter_title = typed)
	encounter_title.text_submitted.connect(commit_title)
	encounter_title.focus_exited.connect(commit_title)
	encounter_box.add_child(encounter_title)
	var thumbnail := TextureRect.new()
	thumbnail.custom_minimum_size = Vector2(64, 36)
	thumbnail.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumbnail.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	thumbnail.tooltip_text = "The background picture"
	encounter_box.add_child(thumbnail)
	var picture_button := Button.new()
	picture_button.text = "Picture…"
	picture_button.tooltip_text = "Choose the background picture (PNG, JPG or WEBP; it is stored in the mission, scaled down to at most 1920x1080)"
	encounter_box.add_child(picture_button)
	var clear_picture := Button.new()
	clear_picture.text = "×"
	clear_picture.tooltip_text = "Remove the picture (a dark background)"
	encounter_box.add_child(clear_picture)
	var story_button := Button.new()
	story_button.tooltip_text = "The pages and choices of the encounter, in the full-screen story editor"
	encounter_box.add_child(story_button)
	var refresh_encounter := func():
		if not is_instance_valid(story_button):
			return
		story_button.text = "Edit story… (%d steps)" % effect.encounter_steps.size()
		thumbnail.texture = effect.encounter_texture() if not effect.encounter_image.is_empty() else null
		clear_picture.disabled = effect.encounter_image.is_empty()
	refresh_encounter.call()
	picture_button.pressed.connect(func(): _choose_encounter_picture(effect, refresh_encounter))
	clear_picture.pressed.connect(func():
		_commit_field("Remove encounter picture", func(): effect.encounter_image = PackedByteArray())
		refresh_encounter.call()
	)
	story_button.pressed.connect(func(): _open_encounter_editor(effect, refresh_encounter))
	row.add_child(encounter_box)

	## IF_ELSE / REPEAT: the condition, the "then" / "else" lists and the loop settings live in their own small Window.
	## MONSTER_ESCAPES - the chance; what happens when it escapes is the branch window's single list.
	var escape_box := HBoxContainer.new()
	escape_box.add_child(_label("Chance %:"))
	var escape_spin := SpinBox.new()
	escape_spin.min_value = 1
	escape_spin.max_value = 100
	escape_spin.value = effect.escape_chance
	escape_spin.tooltip_text = "How likely the monster escapes when it is defeated (100 = always). Use the effect's Conditions to limit when."
	escape_spin.value_changed.connect(func(value: float):
		_commit_field("Edit escape chance", func(): effect.escape_chance = int(value))
	)
	escape_box.add_child(escape_spin)
	row.add_child(escape_box)

	var branch_button := Button.new()
	var refresh_branch_button := func():
		if not is_instance_valid(branch_button):  # the row was rebuilt or its window now shows another effect
			return
		var then_count := effect.pass_effects.size()
		if effect.type == Effect.Type.MONSTER_ESCAPES:
			branch_button.text = "When it escapes… (%d)" % then_count
			branch_button.tooltip_text = "Effects that run when the monster escapes (its other defeat effects do not run then)"
		elif effect.type == Effect.Type.REPEAT:
			branch_button.text = "Repeat %s×…" % (effect.repeat_count if effect.repeat_count.strip_edges() != "" else "1")
			branch_button.tooltip_text = "Run %d effect(s) several times, optionally with a counter variable" % then_count
		else:
			branch_button.text = "If / Else… (%d / %d)" % [then_count, effect.fail_effects.size()]
			branch_button.tooltip_text = "When the conditions hold the first list of effects runs, otherwise the second"
	refresh_branch_button.call()
	branch_button.pressed.connect(func():
		# opened from a row inside the branch window itself = a nested If / Repeat: keep the way back
		var nested := _branch_editor != null and _branch_editor.visible and _branch_editor.is_ancestor_of(branch_button)
		_open_branch_editor(effect, refresh_branch_button, BranchOpen.NESTED if nested else BranchOpen.FRESH)
	)
	row.add_child(branch_button)

	var message_variables_button := Button.new()
	message_variables_button.text = "Variables…"
	message_variables_button.tooltip_text = "The variables $1, $2, ... refer to in the message text"
	message_variables_button.pressed.connect(func(): _open_message_variables_editor(effect))
	row.add_child(message_variables_button)

	## MOVE_OBJECT - a destination cell, authored in TILE-SQUARE ("game
	## unit") coordinates, same unit CreatorStatusBar shows while hovering
	## in the Creator (see Effect.target_cell's own doc for the full
	## reasoning/conversion). Which OBJECT moves reuses the existing
	## object_option picker above (same field, target_object_id, as
	## REMOVE_OBJECT) - only the destination needs its own widgets here.
	var move_cell_box := HBoxContainer.new()
	var move_x_spin := SpinBox.new()
	var move_y_spin := SpinBox.new()
	var move_z_spin := SpinBox.new()
	for spin in [move_x_spin, move_y_spin, move_z_spin]:
		spin.min_value = -999
		spin.max_value = 999
		spin.step = 1
	move_x_spin.value = effect.target_cell.x
	move_y_spin.value = effect.target_cell.y
	move_z_spin.value = effect.target_cell.z
	var move_x_label := Label.new()
	move_x_label.text = "X"
	var move_y_label := Label.new()
	move_y_label.text = "Y"
	var move_z_label := Label.new()
	move_z_label.text = "Z"
	move_cell_box.add_child(move_x_label)
	move_cell_box.add_child(move_x_spin)
	move_cell_box.add_child(move_y_label)
	move_cell_box.add_child(move_y_spin)
	move_cell_box.add_child(move_z_label)
	move_cell_box.add_child(move_z_spin)
	var commit_move_cell := func():
		_commit_field("Edit effect move target", func():
			effect.target_cell = Vector3i(int(move_x_spin.value), int(move_y_spin.value), int(move_z_spin.value))
		)
	move_x_spin.value_changed.connect(func(_v): commit_move_cell.call())
	move_y_spin.value_changed.connect(func(_v): commit_move_cell.call())
	move_z_spin.value_changed.connect(func(_v): commit_move_cell.call())
	row.add_child(move_cell_box)

	## MOVE_FLOOR_TILE - which floor tile (floor tiles only) and how far: x / z in tile squares, y in levels (a lift: level +1). What stands
	## on the tile goes along (Effect.move_offset's doc).
	var floor_box := HBoxContainer.new()
	var floor_option := OptionButton.new()
	var floor_ids: Array[String] = []
	for placement in mission.floor_placements:
		var floor_label: String = placement.reference_name if placement.reference_name != "" else placement.mesh_item_name
		floor_option.add_item("%s (%s)" % [floor_label, placement.origin_cell])
		floor_ids.append(placement.id)
	floor_option.select(floor_ids.find(effect.target_object_id))
	floor_option.tooltip_text = "The floor tile that moves; the props, figures, spawn tiles and highlight squares standing on it move along"
	floor_option.item_selected.connect(func(index: int):
		if index >= 0 and index < floor_ids.size():
			_commit_field("Edit effect floor tile", func(): effect.target_object_id = floor_ids[index])
	)
	floor_box.add_child(floor_option)
	## MOVE_OBJECT_BY - the same "Move by" fields for a prop or a hazard.
	var move_by_option := OptionButton.new()
	var move_by_ids: Array[String] = []
	if self_kind == SelfKind.OBJECT:
		move_by_option.add_item("Self (this object)")
		move_by_ids.append(Effect.SELF_ID)
	var movable_nodes: Array = []
	movable_nodes.append_array(mission.interactables)
	movable_nodes.append_array(mission.underlay_placements)
	for node in movable_nodes:
		move_by_option.add_item("%s (%s)" % [node.reference_name if node.reference_name != "" else node.mesh_item_name, node.origin_cell])
		move_by_ids.append(node.id)
	move_by_option.select(move_by_ids.find(effect.target_object_id))
	move_by_option.tooltip_text = "The prop or hazard that moves, from where it is at that moment (firing it again moves it further). For a floor tile with what stands on it, use Move Floor Tile."
	move_by_option.item_selected.connect(func(index: int):
		if index >= 0 and index < move_by_ids.size():
			_commit_field("Edit effect target object", func(): effect.target_object_id = move_by_ids[index])
	)
	floor_box.add_child(move_by_option)
	var offset_label := Label.new()
	offset_label.text = "Move by"
	floor_box.add_child(offset_label)
	var offset_spins: Array[SpinBox] = []
	for axis in [["X", effect.move_offset.x, "Tile squares along X"], ["Level", effect.move_offset.y, "Levels up (+) or down (-)"], ["Z", effect.move_offset.z, "Tile squares along Z"]]:
		var axis_label := Label.new()
		axis_label.text = axis[0]
		floor_box.add_child(axis_label)
		var spin := SpinBox.new()
		spin.min_value = -99
		spin.max_value = 99
		spin.step = 1
		spin.value = axis[1]
		spin.tooltip_text = axis[2]
		floor_box.add_child(spin)
		offset_spins.append(spin)
	for spin in offset_spins:
		spin.value_changed.connect(func(_v):
			var new_offset := Vector3i(int(offset_spins[0].value), int(offset_spins[1].value), int(offset_spins[2].value))
			_commit_field("Edit effect move offset", func(): effect.move_offset = new_offset)
		)
	row.add_child(floor_box)

	## MATH - operand_a OP operand_b, written to variable_name (the SAME
	## var_option picker above, reused - "which variable this writes" is
	## identical to SET_VARIABLE's own target, see Effect.variable_name's
	## own doc). Each operand is its own mini-editor
	## (_build_math_operand_editor()) since either can independently be a
	## literal or a variable reference.
	var math_box := HBoxContainer.new()
	math_box.add_child(_build_math_operand_editor(effect, "math_operand_a_"))
	var math_operator_option := OptionButton.new()
	math_operator_option.add_item("+", Effect.MathOperator.ADD)
	math_operator_option.add_item("−", Effect.MathOperator.SUBTRACT)
	math_operator_option.add_item("×", Effect.MathOperator.MULTIPLY)
	math_operator_option.add_item("÷", Effect.MathOperator.DIVIDE)
	math_operator_option.add_item("mod", Effect.MathOperator.MODULO)
	math_operator_option.select(math_operator_option.get_item_index(effect.math_operator))
	math_operator_option.item_selected.connect(func(_index):
		var new_op: int = math_operator_option.get_selected_id()
		_commit_field("Edit math operator", func(): effect.math_operator = new_op)
	)
	math_box.add_child(math_operator_option)
	math_box.add_child(_build_math_operand_editor(effect, "math_operand_b_"))
	row.add_child(math_box)

	## SPAWN_MONSTERS - which MonsterSpawn (reusing target_object_id, same
	## "which placed thing" field REMOVE_OBJECT/MOVE_OBJECT use - a
	## MonsterSpawn resolves through MissionData.find_node_by_id() too) plus
	## the ordered monster list, edited in its own small nested Window.
	var spawn_option := OptionButton.new()
	var spawn_ids: Array[String] = []
	if self_kind != SelfKind.NONE:
		spawn_option.add_item(SELF_PLACE[self_kind])
		spawn_ids.append(Effect.SELF_ID)
	for spawn_index in mission.monster_spawns.size():
		var candidate: MonsterSpawn = mission.monster_spawns[spawn_index]
		var spawn_label := candidate.reference_name if candidate.reference_name != "" else "Monster Spawn %d" % (spawn_index + 1)
		spawn_option.add_item("%s (%d tiles)" % [spawn_label, candidate.cells.size()])
		spawn_ids.append(candidate.id)
	spawn_option.select(spawn_ids.find(effect.target_object_id))
	spawn_option.item_selected.connect(func(index: int):
		if index >= 0 and index < spawn_ids.size():
			_commit_field("Edit effect monster spawn", func(): effect.target_object_id = spawn_ids[index])
	)
	row.add_child(spawn_option)

	## HIGHLIGHT_AREA - which HighlightArea (drawn in the editor with the Palette's Misc tab) lights up; the message edit above is its text
	## (blank = "<hero>: place your figure on one of the highlighted squares.", {hero} = the acting hero).
	var highlight_option := OptionButton.new()
	var highlight_ids: Array[String] = []
	if self_kind != SelfKind.NONE:  # Add Ally only
		highlight_option.add_item(SELF_PLACE[self_kind])
		highlight_ids.append(Effect.SELF_ID)
	for highlight_index in mission.highlight_areas.size():
		var candidate_area: HighlightArea = mission.highlight_areas[highlight_index]
		var area_label := candidate_area.reference_name if candidate_area.reference_name != "" else "Highlight Area %d" % (highlight_index + 1)
		highlight_option.add_item("%s (%d squares)" % [area_label, candidate_area.cells.size()])
		highlight_ids.append(candidate_area.id)
	highlight_option.select(highlight_ids.find(effect.target_object_id))
	highlight_option.tooltip_text = "The squares to light up on the map. Draw them with the Palette's Misc tab > Highlight Area."
	highlight_option.item_selected.connect(func(index: int):
		if index >= 0 and index < highlight_ids.size():
			_commit_field("Edit effect highlight area", func(): effect.target_object_id = highlight_ids[index])
	)
	row.add_child(highlight_option)

	## ADD_ALLY / CHANGE_ALLY / REMOVE_ALLY - the name is the key; what the ally can do has its own window (AllyDialog).
	var ally_name_edit := LineEdit.new()
	ally_name_edit.placeholder_text = "Name of the ally"
	ally_name_edit.custom_minimum_size.x = 150
	ally_name_edit.text = effect.ally_name
	ally_name_edit.tooltip_text = "The same in every language. Change Ally and Remove Ally find the ally by it, and [%s]…[/%s] speaks with its voice." % ["Name", "Name"]
	var refresh_name: Array[Callable] = [Callable()]  # set below, once the ally button exists
	var commit_ally_name := func(_text: String = ""):
		var typed := ally_name_edit.text.strip_edges()
		if typed == effect.ally_name:
			return
		_commit_field("Edit ally name", func(): MissionAllies.name_effect(mission, effect, typed))
		if refresh_name[0].is_valid():
			refresh_name[0].call()
	ally_name_edit.text_submitted.connect(commit_ally_name)
	ally_name_edit.focus_exited.connect(commit_ally_name)
	row.add_child(ally_name_edit)
	var ally_option := OptionButton.new()
	ally_option.tooltip_text = "Which ally (the names of the mission's allies)"
	var ally_names := MissionAllies.names(mission) if mission != null else ([] as Array[String])
	if effect.ally_name != "" and not ally_names.has(effect.ally_name):
		ally_names.append(effect.ally_name)
	for ally_name in ally_names:
		ally_option.add_item(ally_name)
	ally_option.select(ally_names.find(effect.ally_name))
	ally_option.item_selected.connect(func(index: int):
		if effect.type == Effect.Type.ADD_ALLY:
			ally_name_edit.text = ally_names[index]
			commit_ally_name.call()
		else:
			_commit_field("Edit effect ally", func(): effect.ally_name = ally_names[index]))
	row.add_child(ally_option)
	var ally_button := Button.new()
	var refresh_ally_button := func():
		var can: Array[String] = []
		var ally := MissionAllies.of(mission, effect)
		if ally != null:
			for part in [[Ally.MOVE, ally.can_move, "move"], [Ally.ATTACK, ally.can_attack, "attack"], [Ally.INTERACT, ally.can_interact, "interact"], [Ally.TARGET, ally.targeting != Ally.Targeting.NEVER, "be attacked"]]:
				if effect.type == Effect.Type.ADD_ALLY:
					if part[1]:
						can.append(part[2])
				elif ally.changes.has(part[0]):
					can.append(("can " if part[1] else "cannot ") + str(part[2]))
		ally_name_edit.text = effect.ally_name
		if effect.type == Effect.Type.ADD_ALLY:
			ally_button.disabled = effect.ally_name == ""  # (a named one always has settings)
			ally_button.text = "Ally… (give it a name first)" if effect.ally_name == "" else "Ally… (can %s)" % ", ".join(can) if not can.is_empty() else "Ally… (can do nothing)"
		else:
			ally_button.disabled = false
			ally_button.text = "Change… (%s)" % ", ".join(can) if not can.is_empty() else "Change… (nothing yet)"
	refresh_name[0] = refresh_ally_button
	refresh_ally_button.call()
	ally_button.pressed.connect(func():
		commit_ally_name.call()
		if MissionAllies.of(mission, effect) == null:
			_commit_field("Edit ally", func():
				if effect.type == Effect.Type.ADD_ALLY:
					mission.allies.append(MissionAllies.create(effect.ally_name))
				else:
					effect.ally = Ally.new())
		open_ally_dialog(effect, refresh_ally_button))
	row.add_child(ally_button)

	var spawn_monsters_button := Button.new()
	spawn_monsters_button.tooltip_text = "Which monsters spawn, in tile order (first = tile 1): this effect's own list, or a named group several effects can share"
	var refresh_spawn_button := func():
		var shared := mission.find_monster_group(effect.spawn_group_id)
		spawn_monsters_button.text = "Monsters…" if shared == null else "Group: %s…" % shared.display_name()
	refresh_spawn_button.call()
	spawn_monsters_button.pressed.connect(func(): _open_spawn_monsters_editor(effect, refresh_spawn_button))
	row.add_child(spawn_monsters_button)

	var surprise_button := Button.new()
	surprise_button.tooltip_text = "A surprise: the monsters spawn unaware (visible, attackable, but skipped in the monster phase) until something wakes them"
	var refresh_surprise_button := func():
		surprise_button.text = "Unaware: yes…" if effect.spawn_unaware else "Unaware: no…"
	refresh_surprise_button.call()
	surprise_button.pressed.connect(func(): _open_surprise_editor(effect, refresh_surprise_button))
	row.add_child(surprise_button)

	## SPAWN_RANDOM_MONSTERS - how many: a formula (difficulty, player_count, round_number, the mission's INT variables...). The pool is the same
	## list / group the Spawn Monsters rows above edit ("Monsters…").
	var random_count_box := HBoxContainer.new()
	random_count_box.add_child(_label("How many:"))
	var random_count_edit := LineEdit.new()
	random_count_edit.custom_minimum_size.x = 150
	random_count_edit.placeholder_text = "1"
	random_count_edit.text = effect.random_spawn_count
	random_count_edit.tooltip_text = "How many monsters spawn: a number or a formula, e.g. player_count / 2 or 1 + difficulty - 2. You can use: %s. Blank = 1, never more than 20 or the spawn area's tiles." % LevelFormula.names_text(_random_count_names())
	var check_random_count := func():
		var problem := LevelFormula.check(random_count_edit.text, _random_count_names())
		random_count_edit.modulate = Color.WHITE if problem == "" else Color(1.0, 0.55, 0.45)
		if problem != "":
			random_count_edit.tooltip_text = problem
	check_random_count.call()
	var commit_random_count := func(new_text: String = ""):
		if random_count_edit.text != effect.random_spawn_count:
			var typed := random_count_edit.text
			_commit_field("Edit random spawn count", func(): effect.random_spawn_count = typed)
		check_random_count.call()
	random_count_edit.text_submitted.connect(commit_random_count)
	random_count_edit.focus_exited.connect(commit_random_count)
	random_count_box.add_child(random_count_edit)
	row.add_child(random_count_box)

	## CONDITION_MONSTERS / DAMAGE_MONSTERS - which condition or how much damage, and how many random monsters (a formula, blank = all).
	var monster_box := HBoxContainer.new()
	var which_option := OptionButton.new()
	which_option.tooltip_text = "Which monsters can be picked: all of them, one monster group, those spawned at one spawn area, one type, one name, or those with one label"
	var which_targets: Array = [["", ""]]  # [kind, id] per entry; "" = any monster
	which_option.add_item("Any monster")
	if self_kind == SelfKind.MONSTER:
		which_option.add_item("Self (this monster)")
		which_targets.append(["area", Effect.SELF_ID])
	for which_group in mission.monster_groups:
		which_option.add_item("Group: %s" % which_group.display_name())
		which_targets.append(["group", which_group.id])
	for which_index in mission.monster_spawns.size():
		var which_area: MonsterSpawn = mission.monster_spawns[which_index]
		which_option.add_item("Spawned at: %s" % (which_area.reference_name if which_area.reference_name != "" else "Monster Spawn %d" % (which_index + 1)))
		which_targets.append(["area", which_area.id])
	for which_type: Dictionary in MonsterDisplay.REAL_MONSTERS:
		which_option.add_item("Type: %s" % which_type["name"])
		which_targets.append(["type", which_type["folder"]])
	var which_names := mission.monster_names()
	if effect.monster_name != "" and not which_names.has(effect.monster_name):
		which_names.append(effect.monster_name)  # renamed or removed since: keep it visible
	for which_name in which_names:
		which_option.add_item("Named: %s" % which_name)
		which_targets.append(["name", which_name])
	for which_label in _monster_labels(effect):
		which_option.add_item("Label: %s" % which_label)
		which_targets.append(["label", which_label])
	var which_selected := 0
	for target_index in which_targets.size():
		var target: Array = which_targets[target_index]
		if (target[0] == "group" and target[1] == effect.spawn_group_id) \
				or (target[0] == "area" and effect.spawn_group_id == "" and target[1] == effect.target_object_id) \
				or (target[0] == "type" and target[1] == effect.monster_folder) \
				or (target[0] == "name" and target[1] == effect.monster_name) \
				or (target[0] == "label" and target[1] == effect.monster_label):
			which_selected = target_index
	which_option.select(which_selected)
	which_option.item_selected.connect(func(index: int):
		var picked: Array = which_targets[index]
		_commit_field("Edit which monsters", func():
			effect.spawn_group_id = picked[1] if picked[0] == "group" else ""
			effect.target_object_id = picked[1] if picked[0] == "area" else ""
			effect.monster_folder = picked[1] if picked[0] == "type" else ""
			effect.monster_name = picked[1] if picked[0] == "name" else ""
			effect.monster_label = picked[1] if picked[0] == "label" else ""
		)
	)
	monster_box.add_child(which_option)
	var condition_option := OptionButton.new()
	for kind in MonsterCondition.all():
		condition_option.add_item(MonsterCondition.display_name(kind), kind)
	condition_option.select(maxi(condition_option.get_item_index(effect.monster_condition), 0))
	condition_option.item_selected.connect(func(index: int):
		var picked := condition_option.get_item_id(index)
		_commit_field("Edit monster condition", func(): effect.monster_condition = picked)
	)
	monster_box.add_child(condition_option)
	var damage_box := HBoxContainer.new()
	damage_box.add_child(_label("Damage:"))
	var damage_spin := SpinBox.new()
	damage_spin.min_value = 1
	damage_spin.max_value = 999
	damage_spin.value = effect.monster_damage
	damage_spin.tooltip_text = "Direct damage to each monster hit: no defense roll, weakness or resistance"
	damage_spin.value_changed.connect(func(new_value: float):
		_commit_field("Edit monster damage", func(): effect.monster_damage = int(new_value))
	)
	damage_box.add_child(damage_spin)
	var damage_mode_option := OptionButton.new()
	damage_mode_option.add_item("hitpoints", Effect.DamageMode.POINTS)
	damage_mode_option.add_item("% of current health", Effect.DamageMode.PERCENT_CURRENT)
	damage_mode_option.add_item("% of max health", Effect.DamageMode.PERCENT_MAX)
	damage_mode_option.select(maxi(damage_mode_option.get_item_index(effect.monster_damage_mode), 0))
	damage_mode_option.tooltip_text = "A percentage is taken of each monster's own health, rounded down but at least 1"
	damage_spin.max_value = 999 if effect.monster_damage_mode == Effect.DamageMode.POINTS else 100
	damage_mode_option.item_selected.connect(func(index: int):
		var picked: Effect.DamageMode = damage_mode_option.get_item_id(index) as Effect.DamageMode
		damage_spin.max_value = 999 if picked == Effect.DamageMode.POINTS else 100  # clamps the value too (one commit through value_changed)
		_commit_field("Edit monster damage", func(): effect.monster_damage_mode = picked)
	)
	damage_box.add_child(damage_mode_option)
	monster_box.add_child(damage_box)
	## MONSTER_BOON - what the monsters get and how much.
	var boon_box := HBoxContainer.new()
	var boon_option := OptionButton.new()
	boon_option.add_item("Extra damage", Effect.MonsterBoon.DAMAGE)
	boon_option.add_item("Extra speed", Effect.MonsterBoon.SPEED)
	boon_option.add_item("Extra defense", Effect.MonsterBoon.DEFENSE)
	boon_option.add_item("Heal", Effect.MonsterBoon.HEAL)
	boon_option.select(boon_option.get_item_index(effect.monster_boon))
	boon_option.tooltip_text = "Extra damage, speed and defense last until the end of the round (after the monster phase); defense only helps while the heroes still have to attack. Heal happens at once, and only wounded monsters are picked."
	boon_option.item_selected.connect(func(index: int):
		var picked := boon_option.get_item_id(index) as Effect.MonsterBoon
		_commit_field("Edit monster boon", func(): effect.monster_boon = picked)
	)
	boon_box.add_child(boon_option)
	var boon_spin := SpinBox.new()
	boon_spin.min_value = 1
	boon_spin.max_value = 999
	boon_spin.value = effect.boon_amount
	boon_spin.value_changed.connect(func(new_value: float):
		_commit_field("Edit boon amount", func(): effect.boon_amount = int(new_value))
	)
	boon_box.add_child(boon_spin)
	monster_box.add_child(boon_box)
	## MONSTER_TARGET - the rule put in front of their own target rules (FIXED_HERO: which hero), or back to their own rules.
	var rule_box := HBoxContainer.new()
	rule_box.add_child(_label("Go for:"))
	var rule_option := OptionButton.new()
	rule_option.add_item("Their own rules again", 1000)
	for rule_kind in TargetRule.Kind.values():
		rule_option.add_item(TargetRule.kind_name(rule_kind), rule_kind)
		rule_option.set_item_tooltip(rule_option.item_count - 1, TargetRule.description(rule_kind))
	rule_option.select(rule_option.get_item_index(1000 if effect.target_rule_kind < 0 else effect.target_rule_kind))
	rule_option.tooltip_text = "Tried before the monsters' own target rules; when it finds nobody their own rules decide. Only the monsters on the board now."
	rule_box.add_child(rule_option)
	var hero_option := OptionButton.new()
	for hero_slot in HeroCatalog.SLOT_COUNT:
		hero_option.add_item(HeroCatalog.slot_name(hero_slot), hero_slot)
	hero_option.add_item("The acting hero", HeroCatalog.SLOT_COUNT)
	hero_option.set_item_tooltip(HeroCatalog.SLOT_COUNT, "The hero whose action this is, or the hero chosen with an overlord card")
	hero_option.select(HeroCatalog.SLOT_COUNT if effect.target_hero_slot < 0 else mini(effect.target_hero_slot, HeroCatalog.SLOT_COUNT - 1))
	hero_option.visible = effect.target_rule_kind == TargetRule.Kind.FIXED_HERO
	hero_option.item_selected.connect(func(index: int):
		_commit_field("Edit target hero", func(): effect.target_hero_slot = index if index < HeroCatalog.SLOT_COUNT else -1)
	)
	rule_box.add_child(hero_option)
	rule_option.item_selected.connect(func(index: int):
		var picked := rule_option.get_item_id(index)
		var new_kind := -1 if picked == 1000 else picked
		_commit_field("Edit target rule", func(): effect.target_rule_kind = new_kind)
		hero_option.visible = new_kind == TargetRule.Kind.FIXED_HERO
	)
	monster_box.add_child(rule_box)
	var count_label := _label("Monsters:")
	monster_box.add_child(count_label)
	var monster_count_edit := LineEdit.new()
	monster_count_edit.custom_minimum_size.x = 110
	monster_count_edit.placeholder_text = "all"
	monster_count_edit.text = effect.monster_count
	monster_count_edit.tooltip_text = "How many monsters, picked at random: a number or a formula, e.g. 4 or player_count. You can use: %s. Blank = all of them. For a condition only monsters that can get it are picked." % LevelFormula.names_text(_random_count_names())
	var check_monster_count := func():
		var problem := LevelFormula.check(monster_count_edit.text, _random_count_names())
		monster_count_edit.modulate = Color.WHITE if problem == "" else Color(1.0, 0.55, 0.45)
	check_monster_count.call()
	var commit_monster_count := func(_new_text: String = ""):
		if monster_count_edit.text != effect.monster_count:
			var typed := monster_count_edit.text
			_commit_field("Edit monster count", func(): effect.monster_count = typed)
		check_monster_count.call()
	monster_count_edit.text_submitted.connect(commit_monster_count)
	monster_count_edit.focus_exited.connect(commit_monster_count)
	monster_box.add_child(monster_count_edit)
	row.add_child(monster_box)

	## MOVE_MONSTERS - by an offset from where each monster stands, or (the check box) to one position.
	var monster_move_box := HBoxContainer.new()
	var absolute_check := CheckBox.new()
	absolute_check.text = "To a position"
	absolute_check.button_pressed = effect.monster_move_absolute
	absolute_check.tooltip_text = "Off: move by this much from where each monster stands. On: move to this position (the numbers the status bar shows)."
	monster_move_box.add_child(absolute_check)
	var move_word := _label("To" if effect.monster_move_absolute else "Move by")
	monster_move_box.add_child(move_word)
	var monster_spins: Array[SpinBox] = []
	var shown_move := effect.monster_move_to if effect.monster_move_absolute else effect.move_offset
	for axis in [["X", shown_move.x], ["Level", shown_move.y], ["Z", shown_move.z]]:
		monster_move_box.add_child(_label(axis[0]))
		var spin := SpinBox.new()
		spin.min_value = -999
		spin.max_value = 999
		spin.step = 1
		spin.value = axis[1]
		monster_move_box.add_child(spin)
		monster_spins.append(spin)
	for spin in monster_spins:
		spin.value_changed.connect(func(_v):
			var typed := Vector3i(int(monster_spins[0].value), int(monster_spins[1].value), int(monster_spins[2].value))
			_commit_field("Edit monster move", func():
				if effect.monster_move_absolute:
					effect.monster_move_to = typed
				else:
					effect.move_offset = typed
			)
		)
	absolute_check.toggled.connect(func(pressed: bool):
		_commit_field("Edit monster move", func(): effect.monster_move_absolute = pressed)
		move_word.text = "To" if pressed else "Move by"
		var other := effect.monster_move_to if pressed else effect.move_offset
		var values := [other.x, other.y, other.z]
		for index in monster_spins.size():
			monster_spins[index].set_value_no_signal(values[index])
	)
	row.add_child(monster_move_box)

	## WAKE_MONSTERS - wakes unaware monsters (and so their groups): all of them, one monster group, or those spawned at one spawn area.
	var wake_option := OptionButton.new()
	var wake_targets: Array = [["", ""]]  # [kind, id] per entry; "" = every unaware monster
	wake_option.add_item("All unaware monsters")
	for wake_group in mission.monster_groups:
		wake_option.add_item("Group: %s" % wake_group.display_name())
		wake_targets.append(["group", wake_group.id])
	for wake_index in mission.monster_spawns.size():
		var wake_area: MonsterSpawn = mission.monster_spawns[wake_index]
		wake_option.add_item("Spawned at: %s" % (wake_area.reference_name if wake_area.reference_name != "" else "Monster Spawn %d" % (wake_index + 1)))
		wake_targets.append(["area", wake_area.id])
	for wake_label in _monster_labels(effect):
		wake_option.add_item("Label: %s" % wake_label)
		wake_targets.append(["label", wake_label])
	var wake_selected := 0
	for target_index in wake_targets.size():
		if (wake_targets[target_index][0] == "group" and wake_targets[target_index][1] == effect.spawn_group_id) \
				or (wake_targets[target_index][0] == "area" and effect.spawn_group_id == "" and wake_targets[target_index][1] == effect.target_object_id) \
				or (wake_targets[target_index][0] == "label" and wake_targets[target_index][1] == effect.monster_label):
			wake_selected = target_index
	wake_option.select(wake_selected)
	wake_option.item_selected.connect(func(index: int):
		var picked: Array = wake_targets[index]
		_commit_field("Edit wake target", func():
			effect.spawn_group_id = picked[1] if picked[0] == "group" else ""
			effect.target_object_id = picked[1] if picked[0] == "area" else ""
			effect.monster_label = picked[1] if picked[0] == "label" else ""
		)
	)
	row.add_child(wake_option)

	## LOOT - gold, materials, cards, recipes, a title and a custom text, edited in its own small Window.
	var loot_button := Button.new()
	loot_button.tooltip_text = "What the party finds (chest, bookshelf, tree...): gold, materials, cards, recipes, and the text shown"
	var refresh_loot_button := func():
		var found := _loot_summary(effect)
		loot_button.text = "Loot…" if found == "" else "Loot: " + found
	refresh_loot_button.call()
	loot_button.pressed.connect(func(): _open_loot_editor(effect, refresh_loot_button))
	row.add_child(loot_button)

	## OVERLORD_CARDS - which cards join and leave the overlord's deck.
	var overlord_box := HBoxContainer.new()
	overlord_box.add_child(_overlord_cards_menu("Add", effect.overlord_add, effect.overlord_remove))
	overlord_box.add_child(_overlord_cards_menu("Remove", effect.overlord_remove, effect.overlord_add))
	row.add_child(overlord_box)
	## OVERLORD_PLAY - which type of card.
	var card_type_option := OptionButton.new()
	card_type_option.tooltip_text = "The overlord may play a card of this type now, on top of the round's own card. Nothing happens without an overlord."
	card_type_option.add_item("Any type", 100)
	for card_type: int in Overlord.CardType.values():
		card_type_option.add_item(Overlord.type_name(card_type), card_type)
		card_type_option.set_item_tooltip(card_type_option.item_count - 1, Overlord.type_hint(card_type))
	card_type_option.select(card_type_option.get_item_index(100 if effect.overlord_card_type < 0 else effect.overlord_card_type))
	card_type_option.item_selected.connect(func(index: int):
		var picked := card_type_option.get_item_id(index)
		_commit_field("Edit overlord card type", func(): effect.overlord_card_type = -1 if picked == 100 else picked))
	row.add_child(card_type_option)

	var update_visibility := func():
		var type: int = type_option.get_selected_id()
		card_type_option.visible = type == Effect.Type.OVERLORD_PLAY
		overlord_box.visible = type == Effect.Type.OVERLORD_CARDS
		loot_button.visible = type == Effect.Type.LOOT
		var spawns_monsters := type == Effect.Type.SPAWN_MONSTERS or type == Effect.Type.SPAWN_RANDOM_MONSTERS
		spawn_option.visible = spawns_monsters
		spawn_monsters_button.visible = spawns_monsters
		surprise_button.visible = spawns_monsters
		random_count_box.visible = type == Effect.Type.SPAWN_RANDOM_MONSTERS
		monster_box.visible = type == Effect.Type.CONDITION_MONSTERS or type == Effect.Type.DAMAGE_MONSTERS or type == Effect.Type.MONSTER_TARGET or type == Effect.Type.MONSTER_BOON or type == Effect.Type.MOVE_MONSTERS
		monster_move_box.visible = type == Effect.Type.MOVE_MONSTERS
		boon_box.visible = type == Effect.Type.MONSTER_BOON
		condition_option.visible = type == Effect.Type.CONDITION_MONSTERS
		damage_box.visible = type == Effect.Type.DAMAGE_MONSTERS
		rule_box.visible = type == Effect.Type.MONSTER_TARGET
		count_label.visible = type != Effect.Type.MONSTER_TARGET
		monster_count_edit.visible = type != Effect.Type.MONSTER_TARGET
		wake_option.visible = type == Effect.Type.WAKE_MONSTERS
		highlight_option.visible = type == Effect.Type.HIGHLIGHT_AREA or type == Effect.Type.ADD_ALLY
		if self_kind != SelfKind.NONE:
			highlight_option.set_item_disabled(0, type != Effect.Type.ADD_ALLY)
		highlight_option.select(highlight_ids.find(effect.target_object_id))
		if self_kind == SelfKind.MONSTER:
			object_option.set_item_disabled(0, type != Effect.Type.REMOVE_OBJECT)  # a monster can only be taken off the board
		ally_name_edit.visible = type == Effect.Type.ADD_ALLY
		ally_option.visible = type == Effect.Type.CHANGE_ALLY or type == Effect.Type.REMOVE_ALLY or (type == Effect.Type.ADD_ALLY and not ally_names.is_empty())
		ally_button.visible = type == Effect.Type.ADD_ALLY or type == Effect.Type.CHANGE_ALLY
		refresh_ally_button.call()
		var_option.visible = type == Effect.Type.SET_VARIABLE or type == Effect.Type.MATH
		value_editor.visible = type == Effect.Type.SET_VARIABLE
		group_option.visible = type == Effect.Type.SHOW_STAGE
		table_option.visible = type == Effect.Type.SWITCH_TABLE
		object_option.visible = type == Effect.Type.REMOVE_OBJECT or type == Effect.Type.MOVE_OBJECT or type == Effect.Type.SHOW_OBJECT or type == Effect.Type.HIDE_OBJECT
		test_button.visible = type == Effect.Type.RUN_TEST
		message_edit.visible = type == Effect.Type.SHOW_MESSAGE or type == Effect.Type.ASK_QUESTION or type == Effect.Type.HIGHLIGHT_AREA or type == Effect.Type.MOVE_MONSTERS
		message_edit.placeholder_text = "Optional, shown above the list. Without position tracking the app only knows the distance, so say which way: \"A gust pushes them towards the gate.\"" \
				if type == Effect.Type.MOVE_MONSTERS else "Message shown to the table, e.g. \"$1 gave you the key.\""
		message_variables_button.visible = type == Effect.Type.SHOW_MESSAGE or type == Effect.Type.ASK_QUESTION or type == Effect.Type.HIGHLIGHT_AREA or type == Effect.Type.MOVE_MONSTERS or type == Effect.Type.ENCOUNTER
		question_button.visible = type == Effect.Type.ASK_QUESTION
		encounter_box.visible = type == Effect.Type.ENCOUNTER
		branch_button.visible = type == Effect.Type.IF_ELSE or type == Effect.Type.REPEAT or type == Effect.Type.MONSTER_ESCAPES
		escape_box.visible = type == Effect.Type.MONSTER_ESCAPES
		refresh_branch_button.call()
		move_cell_box.visible = type == Effect.Type.MOVE_OBJECT
		floor_box.visible = type == Effect.Type.MOVE_FLOOR_TILE or type == Effect.Type.MOVE_OBJECT_BY
		floor_option.visible = type == Effect.Type.MOVE_FLOOR_TILE
		move_by_option.visible = type == Effect.Type.MOVE_OBJECT_BY
		for option in [[floor_option, floor_ids], [move_by_option, move_by_ids], [object_option, object_ids]]:
			option[0].select((option[1] as Array).find(effect.target_object_id))  # the three pickers share one target
		math_box.visible = type == Effect.Type.MATH
	update_visibility.call()
	type_option.item_selected.connect(func(_index):
		var new_type: int = type_option.get_selected_id()
		_commit_field("Edit effect type", func():
			effect.type = new_type
			if new_type == Effect.Type.ADD_ALLY:
				effect.ally = null  # the mission's ally of that name
				if effect.ally_name != "" and MissionAllies.find(mission, effect.ally_name) == null:
					mission.allies.append(MissionAllies.create(effect.ally_name))
			elif new_type == Effect.Type.CHANGE_ALLY and effect.ally == null:
				effect.ally = Ally.new())
		refresh_ally_button.call()
		if new_type == Effect.Type.MOVE_OBJECT_BY and effect.move_offset == Vector3i(0, 1, 0):
			offset_spins[0].value = 1  # a lift's "one level up" makes no sense for a prop: start at one square along X
			offset_spins[1].value = 0
		if new_type == Effect.Type.MOVE_MONSTERS and effect.move_offset == Vector3i(0, 1, 0):
			monster_spins[0].value = 1  # the same for monsters
			monster_spins[1].value = 0
		update_visibility.call()
	)

	## Effect.conditions (new 2026-09-18) applies to EVERY type, not just
	## one widget group - so this button is always visible, unlike
	## test_button/message_edit/etc. above which toggle with the type
	## picker. Same "doesn't fit one row, open a small nested Window"
	## reasoning as "Edit Test…" - see _open_effect_conditions_editor().
	var conditions_button := Button.new()
	conditions_button.text = "Conditions…"
	conditions_button.tooltip_text = "Only execute this effect if these hold (empty = always)"
	conditions_button.pressed.connect(func(): _open_effect_conditions_editor(effect))
	row.add_child(conditions_button)

	var move_up_button := Button.new()
	move_up_button.text = "↑"
	move_up_button.tooltip_text = "Move up"
	move_up_button.disabled = effects_list.find(effect) == 0
	move_up_button.pressed.connect(func():
		_commit_field("Reorder effect", func(): _move_in_array(effects_list, effect, -1))
		on_changed.call()
	)
	row.add_child(move_up_button)

	var move_down_button := Button.new()
	move_down_button.text = "↓"
	move_down_button.tooltip_text = "Move down"
	move_down_button.disabled = effects_list.find(effect) == effects_list.size() - 1
	move_down_button.pressed.connect(func():
		_commit_field("Reorder effect", func(): _move_in_array(effects_list, effect, 1))
		on_changed.call()
	)
	row.add_child(move_down_button)

	var copy_button := Button.new()
	copy_button.text = "Copy"
	copy_button.tooltip_text = "Copy this effect, to paste in this or any other list"
	copy_button.pressed.connect(func():
		var one: Array[Effect] = [effect]
		_copy(one)
	)
	row.add_child(copy_button)

	var remove_button := Button.new()
	remove_button.text = "×"
	remove_button.pressed.connect(func():
		_commit_field("Remove effect", func(): effects_list.erase(effect))
		on_changed.call()
	)
	row.add_child(remove_button)

	return row


## A type picker (String/Bool/Int/Float, defaulted from typeof(current_value)
## when already set) plus the one matching value widget shown at a time -
## same reasoning as PropertiesDialog's own per-type row/add-dialog
## widgets: Condition/Effect.value is a loosely-typed Variant, checked
## against the target variable's declared type only at evaluation time
## (see MissionRuntime._coerce()), not enforced here.
## A menu button with a tick per overlord card; ticking one here unticks it in the other list.
func _overlord_cards_menu(verb: String, list: Array[String], other: Array[String]) -> MenuButton:
	var button := MenuButton.new()
	button.flat = false
	var popup := button.get_popup()
	popup.hide_on_checkable_item_selection = false
	var ids: Array[String] = []
	var update := func():
		ids.clear()
		popup.clear()
		for id: String in Overlord.CARDS:
			if id != Overlord.REGROUP:
				ids.append(id)
				popup.add_check_item(Overlord.card_name(id))
		for card in mission.overlord_cards:
			ids.append(card.id)
			popup.add_check_item(card.label())
		var names: Array[String] = []
		for index in ids.size():
			popup.set_item_checked(index, list.has(ids[index]))
			if list.has(ids[index]):
				names.append(popup.get_item_text(index))
		button.text = "%s: %s" % [verb, ", ".join(names) if not names.is_empty() else "none"]
	update.call()
	button.about_to_popup.connect(update)
	popup.index_pressed.connect(func(index: int):
		var id := ids[index]
		_commit_field("Edit overlord cards", func():
			if list.has(id):
				list.erase(id)
			else:
				list.append(id)
				other.erase(id))
		update.call())
	return button


func _build_value_editor(current_value: Variant, on_commit: Callable) -> Control:
	var box := HBoxContainer.new()

	var type_option := OptionButton.new()
	type_option.add_item("String", _ValueType.STRING)
	type_option.add_item("Bool", _ValueType.BOOL)
	type_option.add_item("Int", _ValueType.INT)
	type_option.add_item("Float", _ValueType.FLOAT)
	box.add_child(type_option)

	var string_edit := LineEdit.new()
	var bool_check := CheckBox.new()
	var int_spin := SpinBox.new()
	int_spin.min_value = -999999
	int_spin.max_value = 999999
	int_spin.step = 1
	var float_spin := SpinBox.new()
	float_spin.min_value = -999999
	float_spin.max_value = 999999
	float_spin.step = 0.01
	box.add_child(string_edit)
	box.add_child(bool_check)
	box.add_child(int_spin)
	box.add_child(float_spin)

	var initial_type: int
	match typeof(current_value):
		TYPE_BOOL:
			initial_type = _ValueType.BOOL
			bool_check.button_pressed = current_value
		TYPE_INT:
			initial_type = _ValueType.INT
			int_spin.value = current_value
		TYPE_FLOAT:
			initial_type = _ValueType.FLOAT
			float_spin.value = current_value
		_:
			initial_type = _ValueType.STRING
			string_edit.text = str(current_value) if current_value != null else ""
	type_option.select(type_option.get_item_index(initial_type))

	var update_visibility := func():
		var type: int = type_option.get_selected_id()
		string_edit.visible = type == _ValueType.STRING
		bool_check.visible = type == _ValueType.BOOL
		int_spin.visible = type == _ValueType.INT
		float_spin.visible = type == _ValueType.FLOAT
	update_visibility.call()
	# Picking another type must also STORE a value of that type; before, only the widget changed and the old (or unset) value stayed
	# until the new widget was touched - so forgetting to toggle the check box left the value as it was.
	type_option.item_selected.connect(func(_index):
		update_visibility.call()
		match type_option.get_selected_id():
			_ValueType.STRING: on_commit.call(string_edit.text)
			_ValueType.BOOL: on_commit.call(bool_check.button_pressed)
			_ValueType.INT: on_commit.call(int(int_spin.value))
			_ValueType.FLOAT: on_commit.call(float_spin.value)
	)

	var commit_string := func(): on_commit.call(string_edit.text)
	string_edit.text_submitted.connect(func(_t): commit_string.call())
	string_edit.focus_exited.connect(commit_string)
	bool_check.toggled.connect(func(pressed: bool): on_commit.call(pressed))
	int_spin.value_changed.connect(func(new_value: float): on_commit.call(int(new_value)))
	float_spin.value_changed.connect(func(new_value: float): on_commit.call(new_value))

	return box


## ---- Nested "edit one Test effect" dialog ----
## Same "a dialog opens a smaller dialog" pattern as _optional_editor
## above - Effect.Type.RUN_TEST's attribute/threshold/accumulate-variable/
## two-nested-effect-list editor doesn't fit in one row, see
## build_effect_row()'s own "Edit Test…" button.

func _build_test_editor() -> void:
	_test_editor = Window.new()
	_test_editor.title = "Test"
	_test_editor.size = Vector2i(360, 480)
	_test_editor.close_requested.connect(_test_editor.hide)
	_test_editor.visible = false
	host.add_child(_test_editor)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left = 8
	scroll.offset_top = 8
	scroll.offset_right = -8
	scroll.offset_bottom = -8
	_test_editor.add_child(scroll)

	_test_editor_container = VBoxContainer.new()
	_test_editor_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_test_editor_container)


func _open_test_editor(effect: Effect) -> void:
	_with_self(_self_of.get(effect, -1), _fill_test_editor.bind(effect))


func _fill_test_editor(effect: Effect) -> void:
	for child in _test_editor_container.get_children():
		child.queue_free()

	var attribute_row := HBoxContainer.new()
	_test_editor_container.add_child(attribute_row)
	attribute_row.add_child(_label("Attribute:"))
	var attribute_option := OptionButton.new()
	attribute_option.add_item("Intelligence", PlayerAttribute.Attribute.INTELLIGENCE)
	attribute_option.add_item("Will", PlayerAttribute.Attribute.WILL)
	attribute_option.add_item("Agility", PlayerAttribute.Attribute.AGILITY)
	attribute_option.add_item("Strength", PlayerAttribute.Attribute.STRENGTH)
	attribute_option.select(attribute_option.get_item_index(effect.test_attribute))
	attribute_option.item_selected.connect(func(_index):
		var new_attribute: int = attribute_option.get_selected_id()
		_commit_field("Edit test attribute", func(): effect.test_attribute = new_attribute)
	)
	attribute_row.add_child(attribute_option)

	var required_row := HBoxContainer.new()
	_test_editor_container.add_child(required_row)
	required_row.add_child(_label("Required successes (never shown to the player):"))
	var required_spin := SpinBox.new()
	required_spin.min_value = 0
	required_spin.max_value = 99
	required_spin.step = 1
	required_spin.value = effect.required_successes
	var odds := _label(test_odds_text(effect.required_successes, effect.accumulate_variable_name != "" and effect.compare_accumulated))
	odds.modulate = Color(1, 1, 1, 0.75)
	required_spin.value_changed.connect(func(new_value: float):
		_commit_field("Edit test required successes", func(): effect.required_successes = int(new_value))
		odds.text = test_odds_text(int(new_value), effect.accumulate_variable_name != "" and effect.compare_accumulated)
	)
	required_row.add_child(required_spin)
	_test_editor_container.add_child(odds)

	_test_editor_container.add_child(HSeparator.new())
	_test_editor_container.add_child(_label("Accumulate raw successes into (optional - for a test repeated toward a larger total, e.g. 20 successes to put out a fire):"))
	var compare_check := CheckBox.new()
	compare_check.text = "Pass/fail uses the accumulated total instead of this roll"
	compare_check.tooltip_text = "The test passes once the running total (including this roll) reaches the required successes."
	compare_check.button_pressed = effect.compare_accumulated
	compare_check.disabled = effect.accumulate_variable_name == ""
	compare_check.toggled.connect(func(pressed: bool):
		_commit_field("Edit test compare accumulated", func(): effect.compare_accumulated = pressed)
		odds.text = test_odds_text(effect.required_successes, effect.accumulate_variable_name != "" and pressed)
	)
	var accumulate_option := OptionButton.new()
	accumulate_option.add_item("(none)")
	var accumulate_names := _known_variable_names()
	for name in accumulate_names:
		accumulate_option.add_item(name)
	accumulate_option.add_item(NEW_VARIABLE_ENTRY)
	accumulate_option.select(accumulate_names.find(effect.accumulate_variable_name) + 1 if effect.accumulate_variable_name != "" else 0)
	accumulate_option.item_selected.connect(func(index: int):
		if index == accumulate_names.size() + 1:
			ask_new_variable(MissionVariable.Type.INT, func(created: String):
				_commit_field("Edit test accumulate variable", func(): effect.accumulate_variable_name = created)
				_open_test_editor(effect)
			)
			accumulate_option.select(accumulate_names.find(effect.accumulate_variable_name) + 1 if effect.accumulate_variable_name != "" else 0)
			return
		var new_name := accumulate_names[index - 1] if index > 0 else ""
		_commit_field("Edit test accumulate variable", func(): effect.accumulate_variable_name = new_name)
		compare_check.disabled = new_name == ""
		odds.text = test_odds_text(effect.required_successes, new_name != "" and effect.compare_accumulated)
	)
	_test_editor_container.add_child(accumulate_option)

	_test_editor_container.add_child(compare_check)

	_test_editor_container.add_child(HSeparator.new())
	_test_editor_container.add_child(_label("Pass Effects (met the required successes - the roll, or the accumulated total when ticked above):"))
	for pass_effect in effect.pass_effects:
		_test_editor_container.add_child(build_effect_row(effect.pass_effects, pass_effect, func(): _open_test_editor(effect)))
	var add_pass_button := Button.new()
	add_pass_button.text = "Add Pass Effect"
	add_pass_button.pressed.connect(func():
		var new_effect := Effect.new()
		_commit_field("Add test pass effect", func(): effect.pass_effects.append(new_effect))
		_open_test_editor(effect)
	)
	_test_editor_container.add_child(with_clipboard(add_pass_button, effect.pass_effects, func(): _open_test_editor(effect)))

	_test_editor_container.add_child(HSeparator.new())
	_test_editor_container.add_child(_label("Fail Effects (roll fell short):"))
	for fail_effect in effect.fail_effects:
		_test_editor_container.add_child(build_effect_row(effect.fail_effects, fail_effect, func(): _open_test_editor(effect)))
	var add_fail_button := Button.new()
	add_fail_button.text = "Add Fail Effect"
	add_fail_button.pressed.connect(func():
		var new_effect := Effect.new()
		_commit_field("Add test fail effect", func(): effect.fail_effects.append(new_effect))
		_open_test_editor(effect)
	)
	_test_editor_container.add_child(with_clipboard(add_fail_button, effect.fail_effects, func(): _open_test_editor(effect)))

	_test_editor.popup_centered()


## ---- Nested "edit one Effect's own conditions" dialog ----
## Same "a dialog opens a smaller dialog" pattern as _optional_editor/
## _test_editor above - Effect.conditions (new 2026-09-18, requested
## directly: "can we make effects also conditional... only execute the
## effect if its condition holds") is a universal Effect field, not tied
## to one Type, so a compact "Conditions…" button on EVERY effect row (see
## build_effect_row()) opens this rather than growing every widget group
## with its own copy of the conditions list.

func _build_effect_conditions_editor() -> void:
	_effect_conditions_editor = Window.new()
	_effect_conditions_editor.title = "Effect Conditions"
	_effect_conditions_editor.size = Vector2i(360, 320)
	_effect_conditions_editor.close_requested.connect(_effect_conditions_editor.hide)
	_effect_conditions_editor.visible = false
	host.add_child(_effect_conditions_editor)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left = 8
	scroll.offset_top = 8
	scroll.offset_right = -8
	scroll.offset_bottom = -8
	_effect_conditions_editor.add_child(scroll)

	_effect_conditions_editor_container = VBoxContainer.new()
	_effect_conditions_editor_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_effect_conditions_editor_container)


## `effect` is whichever Effect the "Conditions…" button was clicked on -
## any type, including one nested inside a RUN_TEST's own pass_effects/
## fail_effects, since conditions apply uniformly regardless of type (see
## MissionRuntime.apply_effect()'s own doc).
func _open_effect_conditions_editor(effect: Effect) -> void:
	open_condition_list(effect.conditions, "Implicit AND - empty means this effect always fires:", "Effect Conditions")


## An ordered list of conditions in the small conditions window (effects, a monster's spawn conditions...). `list` is edited in place;
## `after` (optional) is called after every change.
func open_condition_list(list: Array[Condition], hint: String, window_title: String, after: Callable = Callable()) -> void:
	for child in _effect_conditions_editor_container.get_children():
		_effect_conditions_editor_container.remove_child(child)
		child.queue_free()

	_effect_conditions_editor_container.add_child(_wrapped_label(hint, LIST_WINDOW_WIDTH - 40))
	var rebuild := func():
		if after.is_valid():
			after.call()
		open_condition_list(list, hint, window_title, after)
	for condition in list:
		_effect_conditions_editor_container.add_child(build_condition_row(list, condition, rebuild))
	var add_condition_button := Button.new()
	add_condition_button.text = "+ Add condition"
	add_condition_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN  # a bare button in a VBox would stretch over the whole window
	add_condition_button.pressed.connect(func():
		var condition := Condition.new()
		_commit_field("Add condition", func(): list.append(condition))
		rebuild.call()
	)
	_effect_conditions_editor_container.add_child(add_condition_button)

	_effect_conditions_editor.title = window_title
	if not _effect_conditions_editor.visible:  # rebuilding after an edit keeps the window where (and as big as) the author left it
		_effect_conditions_editor.popup_centered_clamped(Vector2i(LIST_WINDOW_WIDTH, 440), 0.9)


## ---- Nested "edit one SHOW_MESSAGE effect's $1/$2/... list" dialog ----
## Same "a dialog opens a smaller dialog" pattern as the others above -
## message_variables (new 2026-09-19) is an ORDERED Array[String], and
## order IS the data (entry 0 is $1, entry 1 is $2, ...), so this needs
## reorder buttons the same way condition/effect lists do - but
## _move_in_array() (used by every OTHER reorderable list in this file)
## finds its target by VALUE (`array.find(item)`), which is wrong here:
## message_variables can legitimately contain the SAME variable name more
## than once (e.g. "$1 and $1 both need to agree" isn't a realistic
## example, but there's no reason to forbid it), and .find() would always
## resolve to the FIRST matching entry regardless of which row's button
## was actually clicked. Swaps by INDEX directly instead - each row
## captures its own `index` from the loop it's built in.

func _build_message_variables_editor() -> void:
	_message_variables_editor = Window.new()
	_message_variables_editor.title = "Message Variables"
	_message_variables_editor.size = Vector2i(360, 320)
	_message_variables_editor.close_requested.connect(_message_variables_editor.hide)
	_message_variables_editor.visible = false
	host.add_child(_message_variables_editor)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left = 8
	scroll.offset_top = 8
	scroll.offset_right = -8
	scroll.offset_bottom = -8
	_message_variables_editor.add_child(scroll)

	_message_variables_editor_container = VBoxContainer.new()
	_message_variables_editor_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_message_variables_editor_container)


## `effect` is whichever SHOW_MESSAGE Effect the "Variables…" button was
## clicked on. A $N with no corresponding entry here substitutes as
## nothing at runtime (not the literal "$N" text) - see
## MissionRuntime._format_message()'s own doc for the full reasoning.
func _open_message_variables_editor(effect: Effect) -> void:
	open_variable_list(effect.message_variables, "message text", "Message Variables")


## The ordered list of variables behind $1, $2, ... in a text (a message, an objective description): any declared variable, any type.
## `list` is edited in place; `what` names the text in the hint.
func open_variable_list(list: Array[String], what: String, window_title: String) -> void:
	for child in _message_variables_editor_container.get_children():
		_message_variables_editor_container.remove_child(child)
		child.queue_free()

	_message_variables_editor_container.add_child(_wrapped_label("$1, $2, ... in the " + what + ", in order - any declared variable, any type:", LIST_WINDOW_WIDTH - 40))
	for i in list.size():
		var index := i  # captured by value for this row's own closures below
		var row := HBoxContainer.new()
		row.add_child(_label("$%d:" % (index + 1)))

		var var_option := _build_variable_name_option(list[index], func(new_name: String):
			_commit_field("Edit message variable", func(): list[index] = new_name)
		)
		row.add_child(var_option)

		var move_up_button := Button.new()
		move_up_button.text = "↑"
		move_up_button.tooltip_text = "Move up"
		move_up_button.disabled = index == 0
		move_up_button.pressed.connect(func():
			_commit_field("Reorder message variable", func():
				var tmp: String = list[index]
				list[index] = list[index - 1]
				list[index - 1] = tmp
			)
			open_variable_list(list, what, window_title)
		)
		row.add_child(move_up_button)

		var move_down_button := Button.new()
		move_down_button.text = "↓"
		move_down_button.tooltip_text = "Move down"
		move_down_button.disabled = index == list.size() - 1
		move_down_button.pressed.connect(func():
			_commit_field("Reorder message variable", func():
				var tmp: String = list[index]
				list[index] = list[index + 1]
				list[index + 1] = tmp
			)
			open_variable_list(list, what, window_title)
		)
		row.add_child(move_down_button)

		var remove_button := Button.new()
		remove_button.text = "×"
		remove_button.pressed.connect(func():
			_commit_field("Remove message variable", func(): list.remove_at(index))
			open_variable_list(list, what, window_title)
		)
		row.add_child(remove_button)

		_message_variables_editor_container.add_child(row)

	var add_button := Button.new()
	add_button.text = "+ Add variable"
	add_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_button.pressed.connect(func():
		_commit_field("Add message variable", func(): list.append(""))
		open_variable_list(list, what, window_title)
	)
	_message_variables_editor_container.add_child(add_button)

	_message_variables_editor.title = window_title
	if not _message_variables_editor.visible:
		_message_variables_editor.popup_centered_clamped(Vector2i(LIST_WINDOW_WIDTH, 360), 0.9)


## Shared-shape helper for the "Properties…" button on each monster row:
## lazily builds the single MonsterPropertiesDialog and opens it for
## `template`. `refresh` re-renders the row's summary label after an edit.
var _monster_properties_dialog: MonsterPropertiesDialog


func _open_monster_properties(template: MonsterTemplate, refresh: Callable) -> void:
	if _monster_properties_dialog == null:
		_monster_properties_dialog = MonsterPropertiesDialog.new()
		host.add_child(_monster_properties_dialog)
	_monster_properties_dialog.commit_field = _commit_field
	_monster_properties_dialog.on_changed = refresh
	_monster_properties_dialog.edit_defeat_effects = _open_defeat_editor
	_monster_properties_dialog.edit_hurt_effects = _open_hurt_editor
	_monster_properties_dialog.edit_level_formula = func(t: MonsterTemplate, after: Callable):
		if _level_formula_dialog == null:
			_level_formula_dialog = LevelFormulaDialog.new()
			host.add_child(_level_formula_dialog)
		_level_formula_dialog.open_for("Level shift of this monster", t.level_formula, mission, true, mission.level_formula, t.level, func(formula: String):
			_commit_field("Edit monster level formula", func(): t.level_formula = formula)
			after.call())
	_monster_properties_dialog.edit_spawn_conditions = func(t: MonsterTemplate, after: Callable):
		open_condition_list(t.conditions, "This monster only spawns when ALL of these hold when the spawn happens (empty = always). E.g. player_count >= 4 for an extra monster in a big party.", "Spawn conditions", after)
	_monster_properties_dialog.open_for(template)


## ---- "When defeated" effects of one monster (MonsterTemplate.defeat_effects) ----
## A plain list of effect rows; `after` is called after every change (the properties dialog refreshes its button text).
var _defeat_editor: Window
var _defeat_editor_container: VBoxContainer


## The defeat list shown in the "When defeated" window: only it offers the Monster Escapes effect.
var _defeat_list: Array[Effect] = []


func _open_defeat_editor(template: MonsterTemplate, after: Callable) -> void:
	_with_self(SelfKind.MONSTER, _fill_defeat_editor.bind(template, after, false))


## The same window for what happens when the monster's health drops below a value (MonsterTemplate.health_triggers).
func _open_hurt_editor(template: MonsterTemplate, after: Callable) -> void:
	_with_self(SelfKind.MONSTER, _fill_defeat_editor.bind(template, after, true))


func _fill_defeat_editor(template: MonsterTemplate, after: Callable, hurt: bool) -> void:
	if _defeat_editor == null:
		_defeat_editor = Window.new()
		_defeat_editor.size = Vector2i(940, 580)
		_defeat_editor.close_requested.connect(_defeat_editor.hide)
		_defeat_editor.visible = false
		host.add_child(_defeat_editor)
		var scroll := ScrollContainer.new()
		scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		scroll.offset_left = 8
		scroll.offset_top = 8
		scroll.offset_right = -8
		scroll.offset_bottom = -8
		_defeat_editor.add_child(scroll)
		_defeat_editor_container = VBoxContainer.new()
		_defeat_editor_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(_defeat_editor_container)
	for child in _defeat_editor_container.get_children():
		_defeat_editor_container.remove_child(child)
		child.queue_free()
	_defeat_editor.title = "When its health drops" if hurt else "When defeated"
	var hint := _label("Looked at every time the monster loses health. Entries whose value and conditions fit run from top to bottom. \"Self\" is this monster: Remove Object on Self takes it off the board (no loot, it is not defeated), and Add Ally can put an ally where it stands." if hurt
			else "Applied when this monster is defeated, then the mission objectives are checked. For a \"defeat the captain\" objective: set a variable here (captain_dead = true) and use it in the objective's conditions; count kills with Math (kills + 1).")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD
	hint.custom_minimum_size.x = 420
	_defeat_editor_container.add_child(hint)
	var rebuild := func():
		after.call()
		if hurt:
			_open_hurt_editor(template, after)
		else:
			_open_defeat_editor(template, after)
	_defeat_list = template.defeat_effects
	if hurt:
		for index in template.health_triggers.size():
			_add_health_trigger(template, index, after, rebuild)
		var add_entry := Button.new()
		add_entry.text = "Add Entry"
		add_entry.pressed.connect(func():
			_commit_field("Add monster health entry", func(): template.health_triggers.append(HealthTrigger.new()))
			rebuild.call())
		_defeat_editor_container.add_child(add_entry)
	else:
		_add_effect_list(_defeat_editor_container, template.defeat_effects, "Add monster defeat effect", rebuild)
	if not _defeat_editor.visible:
		_defeat_editor.popup_centered_clamped(Vector2i(940, 580), 0.95)


func _add_effect_list(box: Container, list: Array[Effect], commit_label: String, rebuild: Callable) -> void:
	for effect in list:
		box.add_child(build_effect_row(list, effect, rebuild))
	var add_button := Button.new()
	add_button.text = "Add Effect"
	add_button.pressed.connect(func():
		_commit_field(commit_label, func(): list.append(Effect.new()))
		rebuild.call())
	box.add_child(with_clipboard(add_button, list, rebuild))


## One entry of the health list: "Below [50] [% of its full health]", its options, conditions and effects.
func _add_health_trigger(template: MonsterTemplate, index: int, after: Callable, rebuild: Callable) -> void:
	var trigger: HealthTrigger = template.health_triggers[index]
	var panel := PanelContainer.new()
	_defeat_editor_container.add_child(panel)
	var box := VBoxContainer.new()
	panel.add_child(box)
	var line := HBoxContainer.new()
	line.add_child(_label("%d. Below" % (index + 1)))
	var spin := SpinBox.new()
	spin.min_value = 1
	spin.max_value = 99 if trigger.percent else 9999
	spin.value = trigger.below
	spin.value_changed.connect(func(value: float):
		_commit_field("Edit monster health value", func(): trigger.below = int(value))
		after.call())
	line.add_child(spin)
	var unit := OptionButton.new()
	unit.add_item("% of its full health")
	unit.add_item("hitpoints")
	unit.select(0 if trigger.percent else 1)
	unit.item_selected.connect(func(picked: int):
		_commit_field("Edit monster health value", func():
			trigger.percent = picked == 0
			if trigger.percent:
				trigger.below = mini(trigger.below, 99))
		spin.max_value = 9999 if picked == 1 else 99
		after.call())
	line.add_child(unit)
	for step: int in [-1, 1]:
		var move := Button.new()
		move.text = "↑" if step < 0 else "↓"
		move.disabled = index + step < 0 or index + step >= template.health_triggers.size()
		move.pressed.connect(func():
			_commit_field("Reorder monster health entries", func(): _move_in_array(template.health_triggers, trigger, step))
			rebuild.call())
		line.add_child(move)
	var remove := Button.new()
	remove.text = "×"
	remove.tooltip_text = "Remove this entry with its effects"
	remove.pressed.connect(func():
		_commit_field("Remove monster health entry", func(): template.health_triggers.erase(trigger))
		rebuild.call())
	line.add_child(remove)
	box.add_child(line)
	for option: Array in [["survives", "One big hit cannot skip this (it stays alive with 1 hitpoint until then)"],
			["repeats", "Can happen again after it healed back up"]]:
		var check := CheckBox.new()
		check.text = option[1]
		check.button_pressed = trigger.get(option[0])
		check.toggled.connect(func(on: bool): _commit_field("Edit monster health entry", func(): trigger.set(option[0], on)))
		box.add_child(check)
	box.add_child(_label("Only when (all of these hold; none = always):"))
	for condition in trigger.conditions:
		box.add_child(build_condition_row(trigger.conditions, condition, rebuild))
	var add_condition := Button.new()
	add_condition.text = "Add Condition"
	add_condition.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_condition.pressed.connect(func():
		_commit_field("Add monster health condition", func(): trigger.conditions.append(Condition.new()))
		rebuild.call())
	box.add_child(add_condition)
	box.add_child(_label("Then:"))
	_add_effect_list(box, trigger.effects, "Add monster health effect", rebuild)


## ---- Nested "edit one SPAWN_MONSTERS effect's monster list" dialog ----
## Built lazily on first use (single instance, reused). The list is ORDERED
## (entry 0 spawns on tile 1) and may repeat a monster, so like
## message_variables it reorders by INDEX, never by value.
var _spawn_monsters_editor: Window
var _spawn_monsters_editor_container: VBoxContainer


func _open_spawn_monsters_editor(effect: Effect, after: Callable = Callable()) -> void:
	if _spawn_monsters_editor == null:
		_spawn_monsters_editor = Window.new()
		_spawn_monsters_editor.title = "Spawn Monsters"
		_spawn_monsters_editor.size = Vector2i(640, 460)
		_spawn_monsters_editor.close_requested.connect(_spawn_monsters_editor.hide)
		_spawn_monsters_editor.visible = false
		host.add_child(_spawn_monsters_editor)
		var scroll := ScrollContainer.new()
		scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		scroll.offset_left = 8
		scroll.offset_top = 8
		scroll.offset_right = -8
		scroll.offset_bottom = -8
		_spawn_monsters_editor.add_child(scroll)
		_spawn_monsters_editor_container = VBoxContainer.new()
		_spawn_monsters_editor_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(_spawn_monsters_editor_container)

	for child in _spawn_monsters_editor_container.get_children():
		_spawn_monsters_editor_container.remove_child(child)
		child.queue_free()

	# An effect spawns EITHER its own list OR one named group (shared with other effects) - never both.
	var group: MonsterGroup = mission.find_monster_group(effect.spawn_group_id)
	var list: Array[MonsterTemplate] = group.monsters if group != null else effect.spawn_monsters
	var refresh := func():
		if after.is_valid():
			after.call()
		_open_spawn_monsters_editor(effect, after)

	var source_row := HBoxContainer.new()
	source_row.add_child(_label("Monsters:"))
	var source_option := OptionButton.new()
	source_option.add_item("This effect's own list", 0)
	for group_index in mission.monster_groups.size():
		var candidate: MonsterGroup = mission.monster_groups[group_index]
		source_option.add_item("Group: %s (%d)" % [candidate.display_name(), candidate.monsters.size()], group_index + 1)
	source_option.select(0 if group == null else mission.monster_groups.find(group) + 1)
	source_option.item_selected.connect(func(_selected: int):
		var picked := source_option.get_selected_id()
		_commit_field("Choose spawned monster list", func():
			if picked == 0:
				if group != null:  # leaving a group: this effect gets its own, independent copy of the monsters
					var copies: Array[MonsterTemplate] = []
					for member in group.monsters:
						copies.append(member.duplicate(true))
					effect.spawn_monsters = copies
				effect.spawn_group_id = ""
			else:
				effect.spawn_monsters = []  # exclusive: a group replaces the own list
				effect.spawn_group_id = mission.monster_groups[picked - 1].id
		)
		refresh.call()
	)
	source_row.add_child(source_option)
	_spawn_monsters_editor_container.add_child(source_row)

	if group != null:
		# The group's name (several effects point at it), how many use it, and what can be done with it.
		var name_row := HBoxContainer.new()
		name_row.add_child(_label("Group name:"))
		var name_edit := LineEdit.new()
		name_edit.text = group.group_name
		name_edit.placeholder_text = "e.g. Bandit ambush"
		name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var commit_name := func():
			var new_name := name_edit.text.strip_edges()
			if new_name != group.group_name:
				_commit_field("Rename monster group", func(): group.group_name = new_name)
				refresh.call()
		name_edit.text_submitted.connect(func(_text: String): commit_name.call())
		name_edit.focus_exited.connect(commit_name)
		name_row.add_child(name_edit)
		_spawn_monsters_editor_container.add_child(name_row)
		var uses := mission.group_use_count(group.id)
		_spawn_monsters_editor_container.add_child(_wrapped_label("Used by %d spawn effect%s - changing this list changes all of them." % [uses, "" if uses == 1 else "s"], 600))
		var group_buttons := HBoxContainer.new()
		var duplicate_button := Button.new()
		duplicate_button.text = "Duplicate group"
		duplicate_button.tooltip_text = "A new group with a copy of these monsters, which this effect then uses"
		duplicate_button.pressed.connect(func():
			_commit_field("Duplicate monster group", func():
				var copy := MonsterGroup.new()
				copy.id = mission.allocate_object_id()
				copy.group_name = group.display_name() + " copy"
				for member in group.monsters:
					copy.monsters.append(member.duplicate(true))
				mission.monster_groups.append(copy)
				effect.spawn_group_id = copy.id
			)
			refresh.call()
		)
		group_buttons.add_child(duplicate_button)
		var dissolve_button := Button.new()
		dissolve_button.text = "Remove group (keep monsters here)"
		var in_use := uses > 1 or mission.monster_trigger_count(group.id) > 0
		dissolve_button.disabled = in_use
		dissolve_button.tooltip_text = "Only possible while no other effect or trigger uses the group" if in_use else "Deletes the group; this effect keeps the monsters as its own list"
		dissolve_button.pressed.connect(func():
			_commit_field("Remove monster group", func():
				effect.spawn_monsters = group.monsters.duplicate()
				effect.spawn_group_id = ""
				mission.monster_groups.erase(group)
			)
			refresh.call()
		)
		group_buttons.add_child(dissolve_button)
		_spawn_monsters_editor_container.add_child(group_buttons)
	else:
		var make_group_button := Button.new()
		make_group_button.text = "Make a reusable group of this list"
		make_group_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		make_group_button.tooltip_text = "Names this list as a group that other Spawn Monsters effects can use too (for the same encounter at two spots)"
		make_group_button.pressed.connect(func():
			_commit_field("Make monster group", func():
				var created_group := MonsterGroup.new()
				created_group.id = mission.allocate_object_id()
				created_group.group_name = "Group %d" % (mission.monster_groups.size() + 1)
				created_group.monsters.assign(effect.spawn_monsters)
				effect.spawn_monsters = []
				mission.monster_groups.append(created_group)
				effect.spawn_group_id = created_group.id
			)
			refresh.call()
		)
		_spawn_monsters_editor_container.add_child(make_group_button)

	if effect.type == Effect.Type.SPAWN_RANDOM_MONSTERS:
		_spawn_monsters_editor_container.add_child(_wrapped_label("The pool: each spawn picks a random entry (list a monster twice to make it twice as likely). Monsters that are not left in the box are skipped, and when the pool runs dry whatever is left spawns. Name, hitpoints, level, spawn conditions: Properties…", 600))
	else:
		_spawn_monsters_editor_container.add_child(_wrapped_label("Monsters in spawn-tile order (1st on tile 1, ...). Name, hitpoints, level: Properties…", 600))
	for i in list.size():
		var index := i  # captured by value for this row's own closures below
		var template: MonsterTemplate = list[index]
		var row := HBoxContainer.new()
		row.add_child(_label("%d:" % (index + 1)))

		var monster_option := OptionButton.new()
		for monster_index in MonsterDisplay.REAL_MONSTERS.size():
			monster_option.add_item(MonsterDisplay.REAL_MONSTERS[monster_index]["name"], monster_index)
			if MonsterDisplay.REAL_MONSTERS[monster_index]["folder"] == template.folder:
				monster_option.select(monster_index)
		monster_option.item_selected.connect(func(_selected: int):
			var folder: String = MonsterDisplay.REAL_MONSTERS[monster_option.get_selected_id()]["folder"]
			_commit_field("Edit spawned monster", func(): template.folder = folder)
		)
		row.add_child(monster_option)

		var summary := Label.new()
		summary.text = template.summary()
		summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(summary)

		var properties_button := Button.new()
		properties_button.text = "Properties…"
		properties_button.pressed.connect(func():
			_open_monster_properties(template, func(): summary.text = template.summary())
		)
		row.add_child(properties_button)

		var move_up_button := Button.new()
		move_up_button.text = "↑"
		move_up_button.disabled = index == 0
		move_up_button.pressed.connect(func():
			_commit_field("Reorder spawned monster", func():
				var tmp: MonsterTemplate = list[index]
				list[index] = list[index - 1]
				list[index - 1] = tmp
			)
			refresh.call()
		)
		row.add_child(move_up_button)

		var move_down_button := Button.new()
		move_down_button.text = "↓"
		move_down_button.disabled = index == list.size() - 1
		move_down_button.pressed.connect(func():
			_commit_field("Reorder spawned monster", func():
				var tmp: MonsterTemplate = list[index]
				list[index] = list[index + 1]
				list[index + 1] = tmp
			)
			refresh.call()
		)
		row.add_child(move_down_button)

		var remove_button := Button.new()
		remove_button.text = "×"
		remove_button.pressed.connect(func():
			_commit_field("Remove spawned monster", func(): list.remove_at(index))
			refresh.call()
		)
		row.add_child(remove_button)

		_spawn_monsters_editor_container.add_child(row)

	var add_button := Button.new()
	add_button.text = "+ Add monster"
	add_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_button.pressed.connect(func():
		var created := MonsterTemplate.create_with_default_base()
		if created == null:
			OS.alert("Every monster needs a base template. Create one first (File > Monster Templates…).", "No base template")
			return
		_commit_field("Add spawned monster", func(): list.append(created))
		refresh.call()
	)
	_spawn_monsters_editor_container.add_child(add_button)

	if not _spawn_monsters_editor.visible:
		_spawn_monsters_editor.popup_centered_clamped(Vector2i(640, 460), 0.9)


## ---- Nested "Ask Question" answers dialog ----
## The question text itself is the effect row's message box; this window holds what a Yes and a No do (any effects, incl. another question).
var _question_editor: Window
var _question_editor_container: VBoxContainer


## The rows of one answer's effects plus its "Add" button, in the question window.
func _add_answer_effects(effects_list: Array[Effect], add_text: String, refresh: Callable) -> void:
	for branch_effect in effects_list:
		_question_editor_container.add_child(build_effect_row(effects_list, branch_effect, refresh))
	var add_button := Button.new()
	add_button.text = add_text
	add_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_button.pressed.connect(func():
		var new_effect := Effect.new()
		_commit_field("Add question effect", func(): effects_list.append(new_effect))
		refresh.call()
	)
	_question_editor_container.add_child(with_clipboard(add_button, effects_list, refresh))


static func _short_answer(answer: QuestionAnswer, index: int) -> String:
	var shown := answer.text if answer.text != "" else "option %d" % (index + 1)
	return shown if shown.length() <= 40 else shown.left(39) + "…"


## Yes / No becomes a list: "Yes" and "No" take over the two effect lists (and the story bot's fixed answer).
static func _to_options(effect: Effect) -> void:
	var made: Array[QuestionAnswer] = []
	for entry in [["Yes", effect.pass_effects, Effect.BotAnswer.YES], ["No", effect.fail_effects, Effect.BotAnswer.NO]]:
		var answer := QuestionAnswer.new()
		answer.text = entry[0]
		answer.effects.assign(entry[1])
		answer.bot_default = effect.bot_answer == entry[2]
		made.append(answer)
	effect.answers = made
	effect.pass_effects = [] as Array[Effect]
	effect.fail_effects = [] as Array[Effect]
	effect.bot_answer = Effect.BotAnswer.RANDOM


## Back to Yes / No: the first option's effects become the Yes list, the second's the No list.
static func _to_yes_no(effect: Effect) -> void:
	effect.bot_answer = Effect.BotAnswer.RANDOM
	var yes: Array[Effect] = []
	var no: Array[Effect] = []
	for index in mini(effect.answers.size(), 2):
		var answer := effect.answers[index]
		(yes if index == 0 else no).assign(answer.effects)
		if answer.bot_default:
			effect.bot_answer = Effect.BotAnswer.YES if index == 0 else Effect.BotAnswer.NO
	effect.pass_effects = yes
	effect.fail_effects = no
	effect.answers = [] as Array[QuestionAnswer]


func _open_question_editor(effect: Effect) -> void:
	_with_self(_self_of.get(effect, -1), _fill_question_editor.bind(effect))


func _fill_question_editor(effect: Effect) -> void:
	if _question_editor == null:
		_question_editor = Window.new()
		_question_editor.title = "Question answers"
		_question_editor.size = Vector2i(560, 420)
		_question_editor.close_requested.connect(_question_editor.hide)
		_question_editor.visible = false
		host.add_child(_question_editor)
		var scroll := ScrollContainer.new()
		scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		scroll.offset_left = 8
		scroll.offset_top = 8
		scroll.offset_right = -8
		scroll.offset_bottom = -8
		_question_editor.add_child(scroll)
		_question_editor_container = VBoxContainer.new()
		_question_editor_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(_question_editor_container)

	for child in _question_editor_container.get_children():
		_question_editor_container.remove_child(child)
		child.queue_free()
	var refresh := func(): _open_question_editor(effect)

	_question_editor_container.add_child(_wrapped_label("The table is asked the question in the message box of this effect.", 520))
	var has_options := not effect.answers.is_empty()
	var mode_row := HBoxContainer.new()
	mode_row.add_child(_label("Answers:"))
	var mode_option := OptionButton.new()
	mode_option.add_item("Yes or No", 0)
	mode_option.add_item("A list of options", 1)
	mode_option.select(1 if has_options else 0)
	mode_option.disabled = effect.answers.size() > 2
	mode_option.tooltip_text = "Remove options until two are left to go back to Yes / No" if mode_option.disabled else "Yes / No, or your own options with their own texts"
	mode_option.item_selected.connect(func(index: int):
		if (index == 1) == (not effect.answers.is_empty()):
			return
		_commit_field("Edit question answers", func():
			if index == 1:
				_to_options(effect)
			else:
				_to_yes_no(effect)
		)
		refresh.call()
	)
	mode_row.add_child(mode_option)
	_question_editor_container.add_child(mode_row)

	var bot_row := HBoxContainer.new()
	bot_row.add_child(_label("Story bot answers:"))
	var bot_option := OptionButton.new()
	bot_option.tooltip_text = "Only for the story bot (Play > Test with the story bot…): the answer it gives to this question. The game ignores it."
	if has_options:
		bot_option.add_item("At random", 0)
		var bot_selected := 0
		for index in effect.answers.size():
			bot_option.add_item("Always: %s" % _short_answer(effect.answers[index], index), index + 1)
			if effect.answers[index].bot_default:
				bot_selected = index + 1
		bot_option.select(bot_selected)
		bot_option.item_selected.connect(func(selected: int):
			_commit_field("Edit question bot answer", func():
				for index in effect.answers.size():
					effect.answers[index].bot_default = index == selected - 1
			)
		)
	else:
		bot_option.add_item("At random (Yes half the time)", Effect.BotAnswer.RANDOM)
		bot_option.add_item("Always Yes", Effect.BotAnswer.YES)
		bot_option.add_item("Always No", Effect.BotAnswer.NO)
		bot_option.select(bot_option.get_item_index(effect.bot_answer))
		bot_option.item_selected.connect(func(index: int):
			var answer := bot_option.get_item_id(index)
			_commit_field("Edit question bot answer", func(): effect.bot_answer = answer)
		)
	bot_row.add_child(bot_option)
	_question_editor_container.add_child(bot_row)

	if not has_options:
		for branch in [["If the answer is Yes:", effect.pass_effects, "Add Yes effect"], ["If the answer is No:", effect.fail_effects, "Add No effect"]]:
			_question_editor_container.add_child(HSeparator.new())
			_question_editor_container.add_child(_label(branch[0]))
			_add_answer_effects(branch[1], branch[2], refresh)
	else:
		for index in effect.answers.size():
			var answer: QuestionAnswer = effect.answers[index]
			_question_editor_container.add_child(HSeparator.new())
			var head := HBoxContainer.new()
			head.add_child(_label("Option %d:" % (index + 1)))
			var text_edit := LineEdit.new()
			text_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			text_edit.placeholder_text = "The text on the button"
			text_edit.text = answer.text
			var commit_text := func(_new_text: String = ""):
				if text_edit.text != answer.text:
					var typed := text_edit.text
					_commit_field("Edit option text", func(): answer.text = typed)
			text_edit.text_submitted.connect(commit_text)
			text_edit.focus_exited.connect(commit_text)
			head.add_child(text_edit)
			for move in [["↑", -1, "Move up"], ["↓", 1, "Move down"]]:
				var step: int = move[1]
				var move_button := Button.new()
				move_button.text = move[0]
				move_button.tooltip_text = move[2]
				move_button.disabled = index + step < 0 or index + step >= effect.answers.size()
				move_button.pressed.connect(func():
					_commit_field("Reorder options", func(): _move_in_array(effect.answers, answer, step))
					refresh.call()
				)
				head.add_child(move_button)
			var remove_button := Button.new()
			remove_button.text = "×"
			remove_button.tooltip_text = "Remove this option and its effects"
			remove_button.disabled = effect.answers.size() == 1
			remove_button.pressed.connect(func():
				_commit_field("Remove option", func(): effect.answers.erase(answer))
				refresh.call()
			)
			head.add_child(remove_button)
			_question_editor_container.add_child(head)
			_add_answer_effects(answer.effects, "Add effect for this option", refresh)
		_question_editor_container.add_child(HSeparator.new())
		var add_option := Button.new()
		add_option.text = "Add option"
		add_option.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add_option.pressed.connect(func():
			var created := QuestionAnswer.new()
			created.text = "Option %d" % (effect.answers.size() + 1)
			_commit_field("Add option", func(): effect.answers.append(created))
			refresh.call()
		)
		_question_editor_container.add_child(add_option)

	if not _question_editor.visible:
		_question_editor.popup_centered_clamped(Vector2i(560, 420), 0.9)


## ---- Encounter: the picture and the story ----
var _encounter_window: NarrativeWindow
var _encounter_after: Callable
var _picture_dialog: PictureDialog
var _picture_effect: Effect
var _picture_after: Callable


func _choose_encounter_picture(effect: Effect, after: Callable) -> void:
	if _picture_dialog == null:
		_picture_dialog = PictureDialog.create("Choose the encounter's background picture", func(path: String):
			var bytes := Effect.encounter_picture_from_file(path)
			if bytes.is_empty():
				OS.alert("That picture could not be read (or is larger than 8192 pixels).", "Encounter picture")
				return
			var target := _picture_effect
			var places := StoredPicture.backgrounds_with(mission, target.encounter_image)
			StoredPicture.ask_where(host, places.size() - 1, func(everywhere: bool):
				_commit_field("Set encounter picture", func():
					if everywhere:
						for place in places:
							place.call(bytes)
					target.encounter_image = bytes)
				if _picture_after.is_valid():
					_picture_after.call())
		)
		host.add_child(_picture_dialog)
	_picture_effect = effect
	_picture_after = after
	_picture_dialog.open()


## The encounter's pages and choices in the campaign's full-screen story editor (NarrativeWindow), every change an undo step.
func _open_encounter_editor(effect: Effect, after: Callable) -> void:
	if _encounter_window == null:
		_encounter_window = NarrativeWindow.new()
		host.add_child(_encounter_window)
		_encounter_window.visibility_changed.connect(func():
			if not _encounter_window.visible and _encounter_after.is_valid():
				_encounter_after.call())
	_encounter_after = after
	_encounter_self = _self_of.get(effect, -1)
	_encounter_window.commit = _commit
	_encounter_window.mission = mission
	_encounter_window.characters = _characters()
	_encounter_window.context_name = _mission_name()
	_encounter_window.open_for(EncounterStory.new(effect), null, Callable(), _encounter_conditions_section, _encounter_effects_section)


func _encounter_conditions_section(heading: String, conditions: Array[Condition], parent: Container, rebuild: Callable) -> void:
	if heading != "":
		parent.add_child(_label(heading))
	for condition in conditions:
		parent.add_child(build_condition_row(conditions, condition, rebuild))
	var add := Button.new()
	add.text = "Add condition"
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add.pressed.connect(func():
		_commit_field("Add condition", func(): conditions.append(Condition.new()))
		rebuild.call()
	)
	parent.add_child(add)


func _encounter_effects_section(heading: String, effects: Array[Effect], parent: Container, rebuild: Callable) -> void:
	if heading != "":
		parent.add_child(_label(heading))
	for effect in effects:
		parent.add_child(build_effect_row_for(_encounter_self, effects, effect, rebuild))
	var add := Button.new()
	add.text = "Add effect"
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add.pressed.connect(func():
		_commit_field("Add effect", func(): effects.append(Effect.new()))
		rebuild.call()
	)
	parent.add_child(with_clipboard(add, effects, rebuild, _encounter_self))


## ---- Nested "If / Else" and "Repeat" editor ----
## One small Window for both control-flow effects (like the Test editor, a nested one replaces the content of the open window).
var _branch_editor: Window
var _branch_editor_container: VBoxContainer
var _branch_stack: Array = []  ## the outer If / Repeat effects when a nested one is open: [{effect, after}]
var _branch_effect: Effect
var _branch_after: Callable

enum BranchOpen { FRESH, NESTED, REFRESH }


## `mode`: FRESH = opened from a row outside the window (clears the way back), NESTED = from a row inside it (the effect shown now becomes the
## way back), REFRESH = the same effect again after an edit.
func _open_branch_editor(effect: Effect, after: Callable = Callable(), mode: int = BranchOpen.FRESH) -> void:
	_with_self(_self_of.get(effect, -1), _fill_branch_editor.bind(effect, after, mode))


func _fill_branch_editor(effect: Effect, after: Callable, mode: int) -> void:
	if mode == BranchOpen.FRESH:
		_branch_stack.clear()
	elif mode == BranchOpen.NESTED and _branch_effect != null:
		_branch_stack.append({"effect": _branch_effect, "after": _branch_after})
	_branch_effect = effect
	_branch_after = after
	if _branch_editor == null:
		_branch_editor = Window.new()
		_branch_editor.close_requested.connect(_branch_editor.hide)
		_branch_editor.visible = false
		host.add_child(_branch_editor)
		var scroll := ScrollContainer.new()
		scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		scroll.offset_left = 8
		scroll.offset_top = 8
		scroll.offset_right = -8
		scroll.offset_bottom = -8
		_branch_editor.add_child(scroll)
		_branch_editor_container = VBoxContainer.new()
		_branch_editor_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(_branch_editor_container)

	for child in _branch_editor_container.get_children():
		_branch_editor_container.remove_child(child)
		child.queue_free()
	var is_repeat := effect.type == Effect.Type.REPEAT
	var is_escape := effect.type == Effect.Type.MONSTER_ESCAPES
	_branch_editor.title = "Monster escapes" if is_escape else ("Repeat" if is_repeat else "If / Else")
	var refresh := func():
		if after.is_valid():
			after.call()
		_open_branch_editor(effect, after, BranchOpen.REFRESH)
	var box := _branch_editor_container

	if not _branch_stack.is_empty():
		var back_button := Button.new()
		back_button.text = "◀ Back to the outer %s" % ("Repeat" if _branch_stack.back()["effect"].type == Effect.Type.REPEAT else "If / Else")
		back_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		back_button.pressed.connect(func():
			var outer: Dictionary = _branch_stack.pop_back()
			if after.is_valid():
				after.call()
			_open_branch_editor(outer["effect"], outer["after"], BranchOpen.REFRESH)
		)
		box.add_child(back_button)

	if is_repeat:
		box.add_child(_wrapped_label("The effects below run several times, one after the other. Use the counter in their conditions, math or messages.", 520))
		var count_row := HBoxContainer.new()
		box.add_child(count_row)
		count_row.add_child(_label("How many times:"))
		var count_edit := LineEdit.new()
		count_edit.custom_minimum_size.x = 160
		count_edit.placeholder_text = "1"
		count_edit.text = effect.repeat_count
		count_edit.tooltip_text = "A number or a formula, e.g. player_count or 1 + difficulty. You can use: %s. Blank = 1, at most %d." % [LevelFormula.names_text(_random_count_names()), Effect.MAX_REPEATS]
		var check_count := func():
			var problem := LevelFormula.check(count_edit.text, _random_count_names())
			count_edit.modulate = Color.WHITE if problem == "" else Color(1.0, 0.55, 0.45)
			if problem != "":
				count_edit.tooltip_text = problem
		check_count.call()
		var commit_count := func(_new_text: String = ""):
			if count_edit.text != effect.repeat_count:
				var typed := count_edit.text
				_commit_field("Edit repeat count", func(): effect.repeat_count = typed)
				if after.is_valid():
					after.call()
			check_count.call()
		count_edit.text_submitted.connect(commit_count)
		count_edit.focus_exited.connect(commit_count)
		count_row.add_child(count_edit)

		var counter_row := HBoxContainer.new()
		box.add_child(counter_row)
		counter_row.add_child(_label("Counter variable (1, 2, 3…):"))
		var counter_option := OptionButton.new()
		counter_option.add_item("(none)")
		var counter_names: Array[String] = []
		var label_counts := _label_count_names() if not campaign_mode else ([] as Array[String])
		for int_name in _known_int_variable_names():
			if not label_counts.has(int_name) and (not MissionRuntime.BUILTIN_TYPES.has(int_name) or MissionRuntime.WRITABLE_BUILTINS.has(int_name)):  # the runtime owns the other built-ins
				counter_names.append(int_name)
		for counter_name in counter_names:
			counter_option.add_item(counter_name)
		counter_option.add_item(NEW_VARIABLE_ENTRY)
		counter_option.select(counter_names.find(effect.loop_variable_name) + 1 if effect.loop_variable_name != "" else 0)
		counter_option.item_selected.connect(func(index: int):
			if index == counter_names.size() + 1:
				ask_new_variable(MissionVariable.Type.INT, func(created: String):
					_commit_field("Edit repeat counter", func(): effect.loop_variable_name = created)
					refresh.call()
				)
				counter_option.select(counter_names.find(effect.loop_variable_name) + 1 if effect.loop_variable_name != "" else 0)
				return
			var new_name := counter_names[index - 1] if index > 0 else ""
			_commit_field("Edit repeat counter", func(): effect.loop_variable_name = new_name)
		)
		counter_row.add_child(counter_option)
		box.add_child(HSeparator.new())

	if is_escape:
		box.add_child(_wrapped_label("When the monster escapes it leaves the board without loot and its other defeat effects do not run - only these. The event \"A monster escapes\" fires too.", 520))
	else:
		box.add_child(_wrapped_label("Only while these hold (empty = no check):" if is_repeat else "If all of these hold (empty = always true):", 520))
	for condition in (effect.branch_conditions if not is_escape else []):
		box.add_child(build_condition_row(effect.branch_conditions, condition, refresh))
	var add_condition_button := Button.new()
	add_condition_button.text = "+ Add condition"
	add_condition_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_condition_button.pressed.connect(func():
		var condition := Condition.new()
		_commit_field("Add condition", func(): effect.branch_conditions.append(condition))
		refresh.call()
	)
	if not is_escape:
		box.add_child(add_condition_button)

	var branches: Array = [["When it escapes:", effect.pass_effects, "Add effect"]] if is_escape else [["Do:", effect.pass_effects, "Add effect"]] if is_repeat else [["Then:", effect.pass_effects, "Add effect to Then"], ["Else:", effect.fail_effects, "Add effect to Else"]]
	for branch in branches:
		var effects_list: Array[Effect] = branch[1]
		box.add_child(HSeparator.new())
		box.add_child(_label(branch[0]))
		for branch_effect in effects_list:
			box.add_child(build_effect_row(effects_list, branch_effect, refresh))
		var add_button := Button.new()
		add_button.text = branch[2]
		add_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add_button.pressed.connect(func():
			var new_effect := Effect.new()
			_commit_field("Add effect", func(): effects_list.append(new_effect))
			refresh.call()
		)
		box.add_child(with_clipboard(add_button, effects_list, refresh))

	if not _branch_editor.visible:
		_branch_editor.popup_centered_clamped(Vector2i(600, 520), 0.9)


## ---- Nested "make this spawn a surprise" dialog ----
## An unaware group is visible and attackable but skipped in the monster phase until it wakes: by conditions (checked at the start of every monster
## phase and after every player action), by an attack on one of them, by a status put on one of them, or by a Wake Monsters effect. The whole group
## (everything this effect spawned) wakes together.
var _surprise_editor: Window
var _surprise_editor_container: VBoxContainer


func _open_surprise_editor(effect: Effect, after: Callable) -> void:
	if _surprise_editor == null:
		_surprise_editor = Window.new()
		_surprise_editor.title = "Unaware monsters"
		_surprise_editor.size = Vector2i(600, 340)
		_surprise_editor.close_requested.connect(_surprise_editor.hide)
		_surprise_editor.visible = false
		host.add_child(_surprise_editor)
		var scroll := ScrollContainer.new()
		scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		scroll.offset_left = 8
		scroll.offset_top = 8
		scroll.offset_right = -8
		scroll.offset_bottom = -8
		_surprise_editor.add_child(scroll)
		_surprise_editor_container = VBoxContainer.new()
		_surprise_editor_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(_surprise_editor_container)

	for child in _surprise_editor_container.get_children():
		_surprise_editor_container.remove_child(child)
		child.queue_free()
	var refresh := func():
		after.call()
		_open_surprise_editor(effect, after)

	var unaware_check := CheckBox.new()
	unaware_check.text = "The monsters spawn unaware"
	unaware_check.button_pressed = effect.spawn_unaware
	unaware_check.toggled.connect(func(on: bool):
		_commit_field("Edit spawn unaware", func(): effect.spawn_unaware = on)
		refresh.call())
	_surprise_editor_container.add_child(unaware_check)
	_surprise_editor_container.add_child(_wrapped_label("The heroes can see them (position, hitpoints...) but they do nothing in the monster phase - no attack, no tactic - until they wake up. The whole group wakes together.", 560))
	if not effect.spawn_unaware:
		_surprise_editor.title = "Unaware monsters"
		if not _surprise_editor.visible:
			_surprise_editor.popup_centered_clamped(Vector2i(600, 340), 0.9)
		return

	var block_check := CheckBox.new()
	block_check.text = "The heroes cannot attack them until they are awake"
	block_check.button_pressed = effect.spawn_blocks_attacks
	block_check.toggled.connect(func(on: bool):
		_commit_field("Edit blocked attacks", func(): effect.spawn_blocks_attacks = on)
		refresh.call())
	_surprise_editor_container.add_child(block_check)
	var attack_check := CheckBox.new()
	attack_check.text = "An attack on one of them wakes the whole group"
	attack_check.disabled = effect.spawn_blocks_attacks  # there are no attacks then
	attack_check.button_pressed = effect.spawn_wake_on_attack
	attack_check.toggled.connect(func(on: bool):
		_commit_field("Edit wake on attack", func(): effect.spawn_wake_on_attack = on)
		after.call())
	_surprise_editor_container.add_child(attack_check)
	var status_check := CheckBox.new()
	status_check.text = "A status condition put on one of them wakes the whole group"
	status_check.button_pressed = effect.spawn_wake_on_status
	status_check.toggled.connect(func(on: bool):
		_commit_field("Edit wake on status", func(): effect.spawn_wake_on_status = on)
		after.call())
	_surprise_editor_container.add_child(status_check)

	var count := effect.spawn_wake_conditions.size()
	var conditions_button := Button.new()
	conditions_button.text = "They also wake when… (no conditions)" if count == 0 else "They also wake when… (%d condition%s)" % [count, "" if count == 1 else "s"]
	conditions_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	conditions_button.tooltip_text = "Checked at the start of every monster phase and after every player action"
	conditions_button.pressed.connect(func():
		open_condition_list(effect.spawn_wake_conditions, "The group wakes up when ALL of these hold (checked at the start of every monster phase and after every player action). Empty = never by conditions.", "Wake conditions", func():
			after.call()
			_open_surprise_editor(effect, after))
	)
	_surprise_editor_container.add_child(conditions_button)
	_surprise_editor_container.add_child(_wrapped_label("A Wake Monsters effect (fired by a trigger, an action or an objective) can also wake them: pick this group or this spawn area in it.", 560))
	if not _surprise_editor.visible:
		_surprise_editor.popup_centered_clamped(Vector2i(600, 340), 0.9)


## ---- Nested "edit one LOOT effect" dialog ----
## Gold, materials, cards and recipes are edited in the common LootDialog (also used for chapter / side quest rewards and monster drops).
var _loot_editor: Window
var _loot_editor_container: VBoxContainer
var _loot_materials_dialog: LootDialog


## "10 gold, 2x Herbs, Armor: Duskplate" - what a LOOT effect gives, "" when nothing.
func _loot_summary(effect: Effect) -> String:
	var parts: Array[String] = []
	for key in effect.loot_materials:
		if int(effect.loot_materials[key]) > 0:
			parts.append("%d gold" % int(effect.loot_materials[key]) if key == LootMaterials.GOLD else "%dx %s" % [int(effect.loot_materials[key]), LootMaterials.display_name(str(key))])
	for card_id in effect.loot_cards:
		parts.append(RecipeData.card_label(card_id))
	if not effect.loot_recipes.is_empty():
		parts.append("%d recipe(s)" % effect.loot_recipes.size())
	if effect.random_recipe_count.strip_edges() != "":
		parts.append("random recipes: %s" % effect.random_recipe_count)
	if not effect.loot_usable.is_empty():
		parts.append("usable: " + ConsumableData.list_text(effect.loot_usable))
	return ", ".join(parts)


## Public entry points for other dialogs (MacroDialog edits a Loot effect with the same editor and summary text).
func loot_summary(effect: Effect) -> String:
	return _loot_summary(effect)


func open_loot_editor(effect: Effect, on_refresh: Callable) -> void:
	_open_loot_editor(effect, on_refresh)


func open_monsters_editor(effect: Effect, on_refresh: Callable) -> void:
	_open_spawn_monsters_editor(effect, on_refresh)


## "3 monsters" / "Group: Lair guards" / "" - what a spawn effect's list holds, for a button caption.
func monsters_summary(effect: Effect) -> String:
	var shared := mission.find_monster_group(effect.spawn_group_id)
	if shared != null:
		return "Group: %s" % shared.display_name()
	return "" if effect.spawn_monsters.is_empty() else "%d monster(s)" % effect.spawn_monsters.size()


## The "Random recipes" block of the Loot editor: how many (a formula, blank = none), which kind, the chance per tier, a gold value band and how
## strongly the draw leans toward what the party can use (CampaignState.draw_random_recipes()).
func _add_random_recipe_section(box: VBoxContainer, effect: Effect, on_refresh: Callable) -> void:
	box.add_child(HSeparator.new())
	var heading := _label("Random recipes (drawn when the loot is found; the party's inventory is taken into account):")
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size.x = 480
	box.add_child(heading)

	var count_row := HBoxContainer.new()
	count_row.add_child(_label("How many:"))
	var count_edit := LineEdit.new()
	count_edit.custom_minimum_size.x = 150
	count_edit.placeholder_text = "none"
	count_edit.text = effect.random_recipe_count
	count_edit.tooltip_text = "How many recipes are drawn: a number or a formula, e.g. 1 or difficulty - 1. You can use: %s. Blank = none, at most 10." % LevelFormula.names_text(_random_count_names())
	var check_count := func():
		var problem := LevelFormula.check(count_edit.text, _random_count_names()) if count_edit.text.strip_edges() != "" else ""
		count_edit.modulate = Color.WHITE if problem == "" else Color(1.0, 0.55, 0.45)
		if problem != "":
			count_edit.tooltip_text = problem
	check_count.call()
	var commit_count := func(_new_text: String = ""):
		if count_edit.text != effect.random_recipe_count:
			var typed := count_edit.text
			_commit_field("Edit random recipe count", func(): effect.random_recipe_count = typed)
			on_refresh.call()
		check_count.call()
	count_edit.text_submitted.connect(commit_count)
	count_edit.focus_exited.connect(commit_count)
	count_row.add_child(count_edit)
	box.add_child(count_row)

	var kind_row := HBoxContainer.new()
	kind_row.add_child(_label("Kind:"))
	var kind_option := OptionButton.new()
	for kind_name in ["All", "Weapon", "Weapon part", "Armor", "Consumable", "Trinket"]:
		kind_option.add_item(kind_name)
	kind_option.select(int(effect.random_recipe_kind))
	kind_option.item_selected.connect(func(index: int): _commit_field("Edit random recipe kind", func(): effect.random_recipe_kind = index as Effect.RecipeKind))
	kind_row.add_child(kind_option)
	box.add_child(kind_row)

	var tier_box := HFlowContainer.new()
	tier_box.add_child(_label("Chance per tier (relative, 0 = never):"))
	var tiers := maxi(RecipeData.highest_tier(), effect.random_recipe_tier_weights.size())
	for tier in range(1, tiers + 1):
		var tier_spin := SpinBox.new()
		tier_spin.min_value = 0
		tier_spin.max_value = 1000
		tier_spin.prefix = "T%d " % tier
		tier_spin.value = effect.random_recipe_tier_weights[tier - 1] if tier <= effect.random_recipe_tier_weights.size() else 0
		tier_spin.value_changed.connect(func(value: float):
			_commit_field("Edit random recipe tier", func():
				while effect.random_recipe_tier_weights.size() < tiers:
					effect.random_recipe_tier_weights.append(0)
				effect.random_recipe_tier_weights[tier - 1] = int(value)
			)
		)
		tier_box.add_child(tier_spin)
	box.add_child(tier_box)

	var price_row := HBoxContainer.new()
	price_row.add_child(_label("Value in gold, from:"))
	var min_spin := SpinBox.new()
	min_spin.min_value = 0
	min_spin.max_value = 9999
	min_spin.value = effect.random_recipe_min_price
	min_spin.value_changed.connect(func(value: float): _commit_field("Edit random recipe price", func(): effect.random_recipe_min_price = int(value)))
	price_row.add_child(min_spin)
	price_row.add_child(_label("to (0 = no limit):"))
	var max_spin := SpinBox.new()
	max_spin.min_value = 0
	max_spin.max_value = 9999
	max_spin.value = effect.random_recipe_max_price
	max_spin.value_changed.connect(func(value: float): _commit_field("Edit random recipe price", func(): effect.random_recipe_max_price = int(value)))
	price_row.add_child(max_spin)
	box.add_child(price_row)

	var fit_row := HBoxContainer.new()
	fit_row.add_child(_label("Fit to the party:"))
	var fit_option := OptionButton.new()
	for fit_name in ["Off", "Mild", "Strong"]:
		fit_option.add_item(fit_name)
	fit_option.select(int(effect.random_recipe_fit))
	fit_option.tooltip_text = "Leans the draw toward upgrades of cards the party owns, the weapon types its heroes use and recipes whose materials it already holds."
	fit_option.item_selected.connect(func(index: int): _commit_field("Edit random recipe fit", func(): effect.random_recipe_fit = index as Effect.RecipeFit))
	fit_row.add_child(fit_option)
	box.add_child(fit_row)

	var fallback_check := CheckBox.new()
	fallback_check.text = "Nothing left to draw: give some gold instead"
	fallback_check.button_pressed = effect.random_recipe_gold_fallback
	fallback_check.toggled.connect(func(on: bool): _commit_field("Edit random recipe fallback", func(): effect.random_recipe_gold_fallback = on))
	box.add_child(fallback_check)


func _open_loot_editor(effect: Effect, on_refresh: Callable) -> void:
	if _loot_editor == null:
		_loot_editor = Window.new()
		_loot_editor.title = "Loot"
		_loot_editor.size = Vector2i(560, 560)
		_loot_editor.close_requested.connect(_loot_editor.hide)
		_loot_editor.visible = false
		host.add_child(_loot_editor)
		var scroll := ScrollContainer.new()
		scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		scroll.offset_left = 8
		scroll.offset_top = 8
		scroll.offset_right = -8
		scroll.offset_bottom = -8
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_loot_editor.add_child(scroll)
		_loot_editor_container = VBoxContainer.new()
		_loot_editor_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_loot_editor_container.add_theme_constant_override("separation", 6)
		scroll.add_child(_loot_editor_container)
		_loot_materials_dialog = LootDialog.new()
		host.add_child(_loot_materials_dialog)

	for child in _loot_editor_container.get_children():
		_loot_editor_container.remove_child(child)
		child.free()
	var box := _loot_editor_container

	box.add_child(_label("Title (heading of the popup and the quest log; blank = Loot):"))
	var title_edit := LineEdit.new()
	title_edit.text = effect.loot_title
	title_edit.placeholder_text = "Chest"
	title_edit.text_submitted.connect(func(text: String): _commit_field("Edit loot title", func(): effect.loot_title = text))
	title_edit.focus_exited.connect(func(): _commit_field("Edit loot title", func(): effect.loot_title = title_edit.text))
	box.add_child(title_edit)

	box.add_child(_label("Text shown above the list (optional):"))
	var text_edit := ProseEdit.build(effect.loot_text, "You find a rusty key under the bones.", Vector2(0, 100), _characters(),
		func(): return "Text for the board game Descent: Legends of the Dark. This is a line shown above the list of loot (gold, materials, cards) the party finds, e.g. in a chest. Mission: %s." % _mission_name(),
		func(new_text: String): _commit_field("Edit loot text", func(): effect.loot_text = new_text))
	box.add_child(text_edit)

	var popup_check := CheckBox.new()
	popup_check.text = "Show a popup (off = added silently)"
	popup_check.button_pressed = effect.loot_show_popup
	popup_check.toggled.connect(func(on: bool): _commit_field("Edit loot popup", func(): effect.loot_show_popup = on))
	box.add_child(popup_check)

	var materials_button := Button.new()
	materials_button.text = "Gold, materials, cards and recipes…"
	materials_button.pressed.connect(func():
		var work: Dictionary = effect.loot_materials.duplicate()
		var cards: Array[String] = effect.loot_cards.duplicate()
		var recipes: Array[String] = effect.loot_recipes.duplicate()
		var usable: Array[String] = effect.loot_usable.duplicate()
		_loot_materials_dialog.open_for("Loot", work, func():
			_commit_field("Edit loot", func():
				effect.loot_materials = work.duplicate()
				effect.loot_cards = cards.duplicate()
				effect.loot_recipes = recipes.duplicate()
				effect.loot_usable = usable.duplicate()
			)
			on_refresh.call()
		, false, true, {"cards": cards, "recipes": recipes, "usable": usable})
	)
	box.add_child(materials_button)
	_add_random_recipe_section(box, effect, on_refresh)

	var done := Button.new()
	done.text = "Done"
	done.pressed.connect(_loot_editor.hide)
	box.add_child(done)
	_loot_editor.popup_centered_clamped(Vector2i(560, 560), 0.9)


# ---------------------------------------------------------------- "New variable..." in every picker

const NEW_VARIABLE_ENTRY := "+ New variable…"

var _new_variable_dialog: ConfirmationDialog
var _new_name_edit: LineEdit
var _new_type_option: OptionButton
var _new_default_check: CheckBox
var _new_default_spin: SpinBox
var _new_default_line: LineEdit
var _new_error_label: Label
var _new_on_created: Callable


## Where "New variable…" adds a variable: the campaign's own list in campaign mode, else the mission's.
func _target_list() -> Array[MissionVariable]:
	return campaign_target if campaign_mode else mission.custom_variables


## Fills `option` with the names `names_getter` returns plus a final "+ New variable…" entry. Picking a name calls
## `on_pick(name)`; picking the entry opens the create dialog (`type_lock` = a MissionVariable.Type to force, -1 = free)
## and, once created, selects and picks the new variable. Re-fetches the names, so the new one is listed at once.
func _wire_variable_option(option: OptionButton, names_getter: Callable, current: String, type_lock: int, on_pick: Callable) -> void:
	var state := {"names": [] as Array[String], "previous": -1}
	var fill := func(select_name: String):
		option.clear()
		var current_names: Array[String] = names_getter.call()
		if not campaign_mode and not current_names.has(select_name) and MonsterLabels.count_variables(mission).has(select_name):
			current_names.append(select_name)  # a label no monster has (any more) stays shown
		state["names"] = current_names
		for variable_name in current_names:
			option.add_item(variable_name)
		option.add_item(NEW_VARIABLE_ENTRY)
		state["previous"] = current_names.find(select_name)
		option.select(state["previous"])
	fill.call(current)
	option.item_selected.connect(func(index: int):
		var current_names: Array[String] = state["names"]
		if index >= 0 and index < current_names.size():
			state["previous"] = index
			on_pick.call(current_names[index])
			return
		option.select(state["previous"])
		ask_new_variable(type_lock, func(new_name: String):
			on_pick.call(new_name)
			fill.call(new_name)
			if variables_changed.is_valid():
				variables_changed.call()
		)
	)


## Opens the small create dialog (name, type, default). `type_lock` forces the type (Math operands need an INT); -1 =
## free. `on_created(name)` runs after the variable has been added as one undo step.
func ask_new_variable(type_lock: int, on_created: Callable) -> void:
	if _new_variable_dialog == null:
		_build_new_variable_dialog()
	_new_on_created = on_created
	_new_name_edit.text = ""
	_new_error_label.text = ""
	var type := type_lock if type_lock != -1 else int(MissionVariable.Type.BOOL)
	_new_type_option.select(_new_type_option.get_item_index(type))
	_new_type_option.disabled = type_lock != -1
	_refresh_new_default()
	_new_variable_dialog.popup_centered()
	_new_name_edit.grab_focus()


func _build_new_variable_dialog() -> void:
	_new_variable_dialog = ConfirmationDialog.new()
	_new_variable_dialog.title = "New variable"
	_new_variable_dialog.ok_button_text = "Create"
	host.add_child(_new_variable_dialog)
	var box := VBoxContainer.new()
	_new_variable_dialog.add_child(box)

	var name_row := HBoxContainer.new()
	name_row.add_child(_label("Name:"))
	_new_name_edit = LineEdit.new()
	_new_name_edit.custom_minimum_size.x = 220
	_new_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_row.add_child(_new_name_edit)
	box.add_child(name_row)

	var type_row := HBoxContainer.new()
	type_row.add_child(_label("Type:"))
	_new_type_option = OptionButton.new()
	_new_type_option.add_item("Bool", MissionVariable.Type.BOOL)
	_new_type_option.add_item("Int", MissionVariable.Type.INT)
	_new_type_option.add_item("Float", MissionVariable.Type.FLOAT)
	_new_type_option.add_item("String", MissionVariable.Type.STRING)
	_new_type_option.item_selected.connect(func(_index: int): _refresh_new_default())
	type_row.add_child(_new_type_option)
	box.add_child(type_row)

	var default_row := HBoxContainer.new()
	default_row.add_child(_label("Default:"))
	_new_default_check = CheckBox.new()
	default_row.add_child(_new_default_check)
	_new_default_spin = SpinBox.new()
	_new_default_spin.min_value = -999999
	_new_default_spin.max_value = 999999
	default_row.add_child(_new_default_spin)
	_new_default_line = LineEdit.new()
	_new_default_line.custom_minimum_size.x = 160
	default_row.add_child(_new_default_line)
	box.add_child(default_row)

	_new_error_label = Label.new()
	_new_error_label.add_theme_color_override("font_color", Color(1.0, 0.45, 0.4))
	box.add_child(_new_error_label)
	_new_variable_dialog.confirmed.connect(_on_new_variable_confirmed)


func _refresh_new_default() -> void:
	var type := _new_type_option.get_selected_id()
	_new_default_check.visible = type == MissionVariable.Type.BOOL
	_new_default_spin.visible = type == MissionVariable.Type.INT or type == MissionVariable.Type.FLOAT
	_new_default_spin.step = 1.0 if type == MissionVariable.Type.INT else 0.01
	_new_default_line.visible = type == MissionVariable.Type.STRING


func _on_new_variable_confirmed() -> void:
	var new_name := _new_name_edit.text.strip_edges()
	var taken := _known_variable_names()
	if campaign_mode:
		taken.append_array(Campaign.BUILTIN_VARIABLES)
	else:
		taken.append_array(MonsterLabels.count_variables(mission).keys())
	var problem := ""
	if new_name == "":
		problem = "Give the variable a name."
	elif taken.has(new_name):
		problem = "A variable called '%s' already exists." % new_name
	if problem != "":
		_new_error_label.text = problem
		_new_variable_dialog.popup_centered()
		return
	var type := _new_type_option.get_selected_id()
	var variable := MissionVariable.new()
	variable.name = new_name
	variable.type = type as MissionVariable.Type
	match type:
		MissionVariable.Type.BOOL:
			variable.default_value = _new_default_check.button_pressed
		MissionVariable.Type.INT:
			variable.default_value = int(_new_default_spin.value)
		MissionVariable.Type.FLOAT:
			variable.default_value = float(_new_default_spin.value)
		_:
			variable.default_value = _new_default_line.text
	_commit_field("Add variable", func(): _target_list().append(variable))
	if campaign_mode:
		campaign_variables.append(variable)
	if _new_on_created.is_valid():
		_new_on_created.call(new_name)


## The labels the "which monsters" pickers offer; a label `effect` uses that no monster has any more stays listed.
func _monster_labels(effect: Effect) -> Array[String]:
	var labels := MonsterLabels.for_mission(mission)
	if effect.monster_label != "" and not labels.has(effect.monster_label):
		labels.append(effect.monster_label)
	return labels
