class_name MissionAgentPanel
extends PanelContainer

## The mission assistant in the editor (AI > Assistant, Ctrl+J): a small panel over the bottom right of the 3D view, so the map and the outline
## stay usable. Type or speak; the answer and what was changed appear in the log. Speaking sends at once: Ctrl+J starts and ends a recording
## while the panel is open. Made and wired by CreatorToolbar; the work is done by MissionAgent.

const SIZE := Vector2(430, 330)
const MARGIN := 10.0
const COLOR_AUTHOR := Color(0.62, 0.82, 1.0)
const COLOR_DONE := Color(0.62, 0.85, 0.62)
const COLOR_WARNING := Color(1.0, 0.8, 0.45)
const COLOR_ERROR := Color(1.0, 0.6, 0.5)
const WELCOME := "Draw the map and place props and spawn areas, then tell me how they work together. For example: \"When they open the gate, show the crypt and spawn three wolves at the back.\" Select a piece to talk about \"this one\"."

var agent: MissionAgent
var read_only_provider: Callable = Callable()  ## () -> bool: a released mission is not changed

var _log: RichTextLabel
var _input: TextEdit
var _send_button: Button
var _speak_button: Button
var _undo_button: Button
var _status: Label
var _aloud_check: CheckBox

## The conversation survives a visit to the Player (the editor is a new scene afterwards, with the same mission object).
static var _kept_for: int = 0
static var _kept_history: Array[String] = []
static var _kept_log: Array[Array] = []
var _entries: Array[Array] = []  # [text, color]


func _ready() -> void:
	visible = false
	set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_left = -SIZE.x - MARGIN
	offset_top = -SIZE.y - MARGIN
	offset_right = -MARGIN
	offset_bottom = -MARGIN
	_build()
	agent.on_status = func(text: String): _status.text = text
	agent.layered_map.editor_view_reset.connect(_start_over)  # another mission was opened
	agent.operation_history.recorded.connect(func(_label: String): _refresh())
	agent.operation_history.undone.connect(_refresh)
	agent.operation_history.redone.connect(_refresh)
	DictationEngine.instance().finished.connect(_on_heard)
	DictationEngine.instance().state_changed.connect(_refresh)


func _exit_tree() -> void:
	if agent.layered_map.mission != null:
		_kept_for = agent.layered_map.mission.get_instance_id()
		_kept_history = agent.history.duplicate()
		_kept_log = _entries.duplicate()
	agent.cancel()
	if DictationEngine.instance().current_owner == self:
		DictationEngine.instance().cancel()


func _build() -> void:
	var background := StyleBoxFlat.new()  # the editor's own panel is see-through: text over the map is hard to read
	background.bg_color = Color(0.13, 0.13, 0.14, 0.95)
	background.border_color = Color(1, 1, 1, 0.18)
	background.set_border_width_all(1)
	background.set_corner_radius_all(4)
	add_theme_stylebox_override("panel", background)
	var margin := MarginContainer.new()
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	add_child(margin)
	var box := VBoxContainer.new()
	margin.add_child(box)

	var header := HBoxContainer.new()
	box.add_child(header)
	var title := Label.new()
	title.text = "Assistant"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	_aloud_check = CheckBox.new()
	_aloud_check.text = "Aloud"
	_aloud_check.tooltip_text = "Read the answers aloud, with the story teller's voice"
	_aloud_check.button_pressed = CreatorSettings.assistant_speaks
	_aloud_check.toggled.connect(func(on: bool):
		CreatorSettings.assistant_speaks = on
		CreatorSettings.save_settings()
		if not on:
			Narrator.stop())
	header.add_child(_aloud_check)
	_undo_button = Button.new()
	_undo_button.text = "Undo"
	_undo_button.tooltip_text = "Take back the assistant's last change"
	_undo_button.pressed.connect(_on_undo_pressed)
	header.add_child(_undo_button)
	var close := Button.new()
	close.text = "×"
	close.tooltip_text = "Close (the conversation is kept)"
	close.pressed.connect(hide)
	header.add_child(close)

	_log = RichTextLabel.new()
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log.scroll_following = true
	_log.selection_enabled = true
	_log.context_menu_enabled = true
	box.add_child(_log)

	_status = Label.new()
	_status.clip_text = true
	_status.custom_minimum_size.x = 50
	_status.add_theme_font_size_override("font_size", 13)
	_status.modulate = Color(1, 1, 1, 0.7)
	box.add_child(_status)

	var row := HBoxContainer.new()
	box.add_child(row)
	_input = TextEdit.new()
	_input.placeholder_text = "What should happen?"
	_input.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_input.custom_minimum_size = Vector2(0, 62)
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.gui_input.connect(_on_input_key)
	row.add_child(_input)
	var buttons := VBoxContainer.new()
	row.add_child(buttons)
	_send_button = Button.new()
	_send_button.pressed.connect(_on_send_pressed)
	buttons.add_child(_send_button)
	_speak_button = Button.new()
	_speak_button.tooltip_text = "Speak: click (or Ctrl+J), say what you want, click again. It is sent at once."
	_speak_button.pressed.connect(toggle_speaking)
	buttons.add_child(_speak_button)


# ---------------------------------------------------------------- opening

## Ctrl+J: opens the panel; when it is open it starts and ends speaking, or just puts the cursor in the box when voice is not set up.
func on_hotkey() -> void:
	if not visible:
		open()
	elif DictationEngine.instance().is_available():
		toggle_speaking()
	else:
		_input.grab_focus()


func open() -> void:
	if _entries.is_empty():
		_restore()
	if _entries.is_empty():
		_add(WELCOME, Color(1, 1, 1, 0.75))
	visible = true
	_refresh()
	_input.grab_focus()


func _restore() -> void:
	var mission := agent.layered_map.mission
	if mission == null or _kept_for != mission.get_instance_id():
		return
	agent.history = _kept_history.duplicate()
	for entry in _kept_log:
		_add(entry[0], entry[1])


func _start_over() -> void:
	agent.cancel()
	agent.forget()
	_entries.clear()
	_log.clear()
	_status.text = ""
	if visible:
		_add(WELCOME, Color(1, 1, 1, 0.75))


# ---------------------------------------------------------------- talking

func _on_input_key(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.keycode not in [KEY_ENTER, KEY_KP_ENTER] or key.shift_pressed:
		return
	_input.accept_event()  # Shift+Enter makes a new line
	if not agent.is_busy():
		_say(_input.text)


func _on_send_pressed() -> void:
	if agent.is_busy():
		agent.cancel()
	else:
		_say(_input.text)


func toggle_speaking() -> void:
	var engine := DictationEngine.instance()
	if engine.state == DictationEngine.State.RECORDING and engine.current_owner == self:
		engine.stop(whisper_prompt())
		return
	if agent.is_busy():
		return
	var started := engine.start(self)
	if not started["ok"]:
		_status.text = str(started["reason"])


## Names from the mission, in sentences, so the speech engine knows how to spell them.
func whisper_prompt() -> String:
	var mission := agent.layered_map.mission
	var names: Array[String] = []
	for node: OutlineNode in (mission.groups as Array) + (mission.interactables as Array) + (mission.monster_spawns as Array):
		var name := node.reference_name.replace("_", " ")
		if name != "" and not names.has(name):
			names.append(name)
	var prompt := "When they open the gate, reveal the stage, spawn three wolves at the spawn area and set the variable. Add a trigger."
	if not names.is_empty():
		prompt += " The map has %s." % ", ".join(names.slice(0, 25))
	return prompt


func _on_heard(requester: Object, text: String, error: String) -> void:
	if requester != self:
		return
	if text != "":
		_say(text)
	elif error != "":
		_status.text = error


func _say(text: String) -> void:
	var said := text.strip_edges()
	if said == "" or agent.is_busy():
		return
	if not AiClient.is_configured() and agent.client == null:
		_status.text = "AI help is not set up. Turn it on in Options > AI in the main menu."
		return
	if read_only_provider.is_valid() and read_only_provider.call():
		_status.text = "This mission is a release and cannot be changed. Fork it to edit it."
		return
	Narrator.stop()
	_input.text = ""
	_add(said, COLOR_AUTHOR)
	_refresh.call_deferred()  # "Stop" instead of "Send" while it works
	var result: Dictionary = await agent.send(said)
	if not is_inside_tree():
		return
	_status.text = ""
	if not result["ok"]:
		_add(str(result["error"]), COLOR_ERROR)
		if result["cancelled"]:
			_input.text = said  # to change and send again
	else:
		_add(str(result["say"]), Color.WHITE)
		if not (result["done"] as Array).is_empty():
			_add("\n".join(result["done"]), COLOR_DONE)
		for issue: Dictionary in result["problems"]:
			_add("Problems list: " + str(issue["message"]), COLOR_WARNING)
		if CreatorSettings.assistant_speaks and Narrator.is_enabled():
			Narrator.speak(str(result["say"]))
	_refresh()


func _on_undo_pressed() -> void:
	if agent.undo():
		agent.history.append("(The author took back your last change.)")
		_add("Took back the last change.", COLOR_DONE)
	_refresh()


# ---------------------------------------------------------------- showing

func _add(text: String, color: Color) -> void:
	_entries.append([text, color])
	if _entries.size() > 1:
		_log.newline()
	_log.push_color(color)
	_log.add_text(text)
	_log.pop()
	_log.newline()


func _refresh() -> void:
	if not visible:
		return
	var engine := DictationEngine.instance()
	var mine := engine.current_owner == self
	_speak_button.visible = engine.is_available()
	_speak_button.disabled = agent.is_busy() or (engine.state != DictationEngine.State.IDLE and not (mine and engine.state == DictationEngine.State.RECORDING))
	_speak_button.text = "● Done" if mine and engine.state == DictationEngine.State.RECORDING else "Speak"
	if mine:
		_status.text = "Listening… (Ctrl+J when you are done)" if engine.state == DictationEngine.State.RECORDING else "Writing down what you said…"
	elif _status.text.begins_with("Listening") or _status.text.begins_with("Writing down"):
		_status.text = ""
	_send_button.text = "Stop" if agent.is_busy() else "Send"
	_undo_button.disabled = agent.is_busy() or not agent.can_undo()
	_aloud_check.visible = Narrator.is_enabled()
