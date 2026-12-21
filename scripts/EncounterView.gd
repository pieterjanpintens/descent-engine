class_name EncounterView
extends Control

## The full-screen look of an Encounter effect (driven by PlayerDialog.encounter_*()): the encounter's picture fills the screen (it
## stands still - a drift made reading uncomfortable), darkened at the edges and towards the bottom; the title sits top left in gold Cinzel with the
## menu's ornament under it; the story text rises in at the bottom on the darkness - no box - letter by letter (a click, Space or Enter
## shows it all), and then the choices fade in one after the other as quiet lines with a gold edge (1-9 pick one, a click too). A page
## without choices gets a small pulsing "Continue". It sits UNDER PlayerDialog (a sibling just before it), so a message a choice causes
## is shown over the picture.

signal picked(index: int)

const TITLE_COLOR := Color(0.96, 0.82, 0.5)
const TEXT_COLOR := Color(0.94, 0.9, 0.82)
const QUESTION_COLOR := Color(0.98, 0.86, 0.6)
const EDGE_COLOR := Color(0.85, 0.65, 0.3)
const REVEAL_CHARS_PER_SEC := 70.0
const CROSSFADE_SECONDS := 1.2
const COLUMN_MAX_WIDTH := 860.0
const COLUMN_SHARE := 0.74
const BOTTOM_MARGIN := 34.0
const TEXT_SHARE := 0.4  ## the most of the screen height the text takes (longer texts are split over screens)

var hint_label: Label
var buttons: Array[Button] = []

var _stage: Control  ## holds the two pictures
var _picture: TextureRect
var _picture_next: TextureRect  ## the picture fading in over _picture (set_picture())
var _crossfade: Tween
var _drift: Tween
var _title: Label
var _divider: TextureRect
var _column: VBoxContainer
var _text_scroll: ScrollContainer
var _text: Label
var _question: Label
var _answers: VBoxContainer
var continue_button: Button  ## the "Continue" of a page without choices
var _reveal: Tween
var _revealing := false
var _page_open := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP  # the map behind is not reachable while the encounter is on
	var black := ColorRect.new()
	black.color = Color(0.02, 0.02, 0.03)
	black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(black)

	var holder := Control.new()
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.clip_contents = true
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(holder)
	_stage = Control.new()
	_stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(_stage)
	_picture = _picture_rect()
	_stage.add_child(_picture)
	_picture_next = _picture_rect()
	_picture_next.modulate.a = 0.0
	_stage.add_child(_picture_next)

	add_child(_shade(_vignette()))
	add_child(_shade(_bottom_fade()))

	var top := VBoxContainer.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	top.position = Vector2(44, 30)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_theme_constant_override("separation", 2)
	add_child(top)
	_title = Label.new()
	_title.add_theme_font_override("font", MenuStyle.font(700))
	_title.add_theme_font_size_override("font_size", 34)
	_title.add_theme_color_override("font_color", TITLE_COLOR)
	_title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_title.add_theme_constant_override("outline_size", 8)
	_title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
	_title.add_theme_constant_override("shadow_offset_y", 3)
	top.add_child(_title)
	_divider = TextureRect.new()
	_divider.texture = load(MenuStyle.DIVIDER_PATH)
	_divider.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_divider.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	_divider.custom_minimum_size = Vector2(230, 46)  # the art is 211 x 53 with room around the ornament
	_divider.modulate = Color(TITLE_COLOR, 0.85)
	top.add_child(_divider)

	_column = VBoxContainer.new()
	_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_theme_constant_override("separation", 10)
	_column.alignment = BoxContainer.ALIGNMENT_END
	# hangs from the bottom edge and grows upwards, so it is never off the screen whatever height the wrapped texts turn out to have
	_column.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_column.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_column.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_set_rise(0.0)
	add_child(_column)
	_text_scroll = ScrollContainer.new()
	_text_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_text_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	_column.add_child(_text_scroll)
	_text = Label.new()
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text.add_theme_font_size_override("font_size", 19)
	_text.add_theme_color_override("font_color", TEXT_COLOR)
	_text.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	_text.add_theme_constant_override("shadow_offset_x", 1)
	_text.add_theme_constant_override("shadow_offset_y", 2)
	_text.add_theme_constant_override("line_spacing", 4)
	_text.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
	_text_scroll.add_child(_text)
	_text.minimum_size_changed.connect(_fit_text_height)  # a wrapped label only knows its height once it was laid out
	_question = Label.new()
	_question.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_question.add_theme_font_override("font", MenuStyle.font(600))
	_question.add_theme_font_size_override("font_size", 18)
	_question.add_theme_color_override("font_color", QUESTION_COLOR)
	_question.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	_question.add_theme_constant_override("shadow_offset_y", 2)
	_column.add_child(_question)
	_answers = VBoxContainer.new()
	_answers.add_theme_constant_override("separation", 6)
	_column.add_child(_answers)
	var bottom_row := HBoxContainer.new()
	bottom_row.alignment = BoxContainer.ALIGNMENT_END
	_column.add_child(bottom_row)
	hint_label = Label.new()
	hint_label.visible = false
	hint_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint_label.add_theme_font_size_override("font_size", 13)
	hint_label.add_theme_color_override("font_color", Color(0.75, 0.78, 0.85))
	bottom_row.add_child(hint_label)
	continue_button = Button.new()
	continue_button.text = tr("Continue") + "  ▸"
	continue_button.flat = true
	continue_button.focus_mode = Control.FOCUS_NONE
	continue_button.add_theme_font_override("font", MenuStyle.font(700))
	continue_button.add_theme_font_size_override("font_size", 17)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		continue_button.add_theme_color_override(state, TITLE_COLOR if state == "font_color" else Color.WHITE)
	continue_button.pressed.connect(func(): _finish_page(0))
	bottom_row.add_child(continue_button)
	var pulse := create_tween().set_loops()
	pulse.tween_property(continue_button, "modulate:a", 0.55, 0.9).set_trans(Tween.TRANS_SINE)
	pulse.tween_property(continue_button, "modulate:a", 1.0, 0.9).set_trans(Tween.TRANS_SINE)

	resized.connect(_layout)
	_layout()


## Starts the encounter: the picture (null = darkness), the title and a fade in from black.
func begin(texture: Texture2D, title: String) -> void:
	if _crossfade != null:
		_crossfade.kill()
	_picture.texture = texture
	_picture_next.texture = null
	_picture_next.modulate.a = 0.0
	_title.text = title
	_title.get_parent().visible = title != ""
	_text.text = ""
	_question.visible = false
	_clear_answers()
	continue_button.visible = false
	visible = true
	modulate.a = 0.0
	create_tween().tween_property(self, "modulate:a", 1.0, 0.8).set_trans(Tween.TRANS_SINE)
	_start_drift()


## Crossfades the background to `texture` (over CROSSFADE_SECONDS).
func set_picture(texture: Texture2D) -> void:
	if texture == null or texture == _picture.texture:
		return
	if _crossfade != null and _crossfade.is_valid():
		_crossfade.kill()
		if _picture_next.texture != null:
			_picture.texture = _picture_next.texture  # the one that was fading in counts as shown
	_picture_next.texture = texture
	_picture_next.modulate.a = 0.0
	_crossfade = create_tween()
	_crossfade.tween_property(_picture_next, "modulate:a", 1.0, CROSSFADE_SECONDS).set_trans(Tween.TRANS_SINE)
	_crossfade.tween_callback(func():
		_picture.texture = _picture_next.texture
		_picture_next.modulate.a = 0.0
		_picture_next.texture = null)


func _picture_rect() -> TextureRect:
	var rect := TextureRect.new()
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect


## One page: the text, then the question and the choices (empty = a page with Continue). picked(index) follows (0 for Continue).
func show_page(text: String, question: String, choices: Array[String]) -> void:
	_page_open = true
	_clear_answers()
	# the question and the choices take their place at once but unseen, so the text does not jump when they appear
	continue_button.visible = choices.is_empty()
	continue_button.self_modulate.a = 0.0
	_question.visible = question != ""
	_question.modulate.a = 0.0
	_question.text = question
	_text.text = text
	_text.visible_ratio = 0.0
	_text_scroll.scroll_vertical = 0
	_column.modulate.a = 0.0
	_set_rise(14.0)
	var rise := create_tween().set_parallel()
	rise.tween_property(_column, "modulate:a", 1.0, 0.45).set_trans(Tween.TRANS_SINE)
	rise.tween_method(_set_rise, 14.0, 0.0, 0.45).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	for index in choices.size():
		_answers.add_child(_choice_button(index, choices[index]))
	for child in _answers.get_children():
		(child as Control).modulate.a = 0.0
	_layout()
	_revealing = true
	if _reveal != null:
		_reveal.kill()
	_reveal = create_tween()
	_reveal.tween_property(_text, "visible_ratio", 1.0, maxf(0.3, text.length() / REVEAL_CHARS_PER_SEC))
	_reveal.tween_callback(_show_choices)


## The chosen line lights up and the others fade, a moment before the story goes on.
func mark_chosen(index: int) -> void:
	for i in buttons.size():
		if i == index:
			buttons[i].add_theme_stylebox_override("normal", buttons[i].get_theme_stylebox("hover"))
		else:
			create_tween().tween_property(buttons[i], "modulate:a", 0.25, 0.25)


## Fades out to black and hides.
func finish() -> void:
	_page_open = false
	var fade := create_tween()
	fade.tween_property(self, "modulate:a", 0.0, 0.5).set_trans(Tween.TRANS_SINE)
	fade.tween_callback(func():
		visible = false
		if _drift != null:
			_drift.kill())


## Whether `text` (already without voice tags) fits the text area without scrolling: TEXT_SHARE of the screen height, at the column's width.
func fits_text(text: String) -> bool:
	var area := size if size.x > 0.0 else get_viewport_rect().size
	var width := minf(COLUMN_MAX_WIDTH, area.x * COLUMN_SHARE) - 12.0
	var font: Font = _text.get_theme_font("font")
	var font_size: int = _text.get_theme_font_size("font_size")
	var lines := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, width, font_size).y
	var line_height := font.get_height(font_size) + _text.get_theme_constant("line_spacing")
	var count := ceilf(lines / maxf(font.get_height(font_size), 1.0))
	return count * line_height <= area.y * TEXT_SHARE


func page_open() -> bool:
	return _page_open


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and _revealing:
		_show_choices()
		accept_event()


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not _page_open or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key := (event as InputEventKey).keycode
	if key in [KEY_SPACE, KEY_ENTER, KEY_KP_ENTER]:
		if _revealing:
			_show_choices()
		elif continue_button.visible:
			_finish_page(0)
		get_viewport().set_input_as_handled()
	elif key >= KEY_1 and key <= KEY_9 and not _revealing:
		var index: int = key - KEY_1
		if index < buttons.size():
			buttons[index].pressed.emit()
			get_viewport().set_input_as_handled()


func _show_choices() -> void:
	if not _revealing:
		return
	_revealing = false
	if _reveal != null:
		_reveal.kill()
	_text.visible_ratio = 1.0
	_question.modulate.a = 1.0
	continue_button.self_modulate.a = 1.0
	var delay := 0.0
	for child in _answers.get_children():
		var control := child as Control
		var appear := create_tween()
		appear.tween_interval(delay)
		appear.tween_property(control, "modulate:a", 1.0, 0.35).set_trans(Tween.TRANS_SINE)
		delay += 0.12


func _finish_page(index: int) -> void:
	if not _page_open:
		return
	if _revealing:
		_show_choices()
		return
	_page_open = false
	picked.emit(index)


func _choice_button(index: int, text: String) -> Button:
	var button := Button.new()
	button.text = "%d.   %s" % [index + 1, text]
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", 17)
	button.add_theme_color_override("font_color", TEXT_COLOR)
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.95, 0.82))
	button.add_theme_color_override("font_pressed_color", Color.WHITE)
	button.add_theme_stylebox_override("normal", _choice_style(Color(0, 0, 0, 0.42), Color(EDGE_COLOR, 0.55), 3))
	button.add_theme_stylebox_override("hover", _choice_style(Color(EDGE_COLOR, 0.24), EDGE_COLOR, 4))
	button.add_theme_stylebox_override("pressed", _choice_style(Color(EDGE_COLOR, 0.36), EDGE_COLOR, 4))
	button.add_theme_stylebox_override("disabled", _choice_style(Color(0, 0, 0, 0.3), Color(0.4, 0.4, 0.4, 0.4), 3))
	button.pressed.connect(func(): _finish_page(index))
	buttons.append(button)
	return button


func _choice_style(background: Color, edge: Color, edge_width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = edge
	style.border_width_left = edge_width
	style.corner_radius_top_right = 3
	style.corner_radius_bottom_right = 3
	style.content_margin_left = 16
	style.content_margin_right = 14
	style.content_margin_top = 7
	style.content_margin_bottom = 7
	return style


func _clear_answers() -> void:
	buttons.clear()
	for child in _answers.get_children():
		_answers.remove_child(child)
		child.queue_free()


## The story column: centred at the bottom, at most COLUMN_MAX_WIDTH wide; the text scrolls once it is taller than 40% of the screen.
func _layout() -> void:
	if _column == null:
		return
	var area := size if size.x > 0.0 else get_viewport_rect().size
	var width := minf(COLUMN_MAX_WIDTH, area.x * COLUMN_SHARE)
	_text.custom_minimum_size.x = width - 12.0
	_text_scroll.custom_minimum_size.x = width
	_question.custom_minimum_size.x = width
	_column.custom_minimum_size.x = width
	_fit_text_height()
	_stage.pivot_offset = area / 2.0


func _fit_text_height() -> void:
	var area := size if size.x > 0.0 else get_viewport_rect().size
	_text_scroll.custom_minimum_size.y = minf(_text.get_combined_minimum_size().y, area.y * TEXT_SHARE)


## Places the column `down` pixels below its resting place above the bottom edge (the little rise of a new page).
func _set_rise(down: float) -> void:
	_column.offset_top = down - BOTTOM_MARGIN
	_column.offset_bottom = down - BOTTOM_MARGIN


## The picture stands still (a slow drift was tried and made reading uncomfortable); kept as one place to reset it.
func _start_drift() -> void:
	if _drift != null:
		_drift.kill()
	_stage.scale = Vector2.ONE
	_stage.position = Vector2.ZERO

func _shade(texture: Texture2D) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = texture
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect


func _vignette() -> Texture2D:
	var gradient := Gradient.new()
	gradient.set_color(0, Color(0, 0, 0, 0))
	gradient.set_color(1, Color(0, 0, 0, 0.75))
	gradient.add_point(0.55, Color(0, 0, 0, 0.08))
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.45)
	texture.fill_to = Vector2(1.05, 1.05)
	texture.width = 256
	texture.height = 256
	return texture


func _bottom_fade() -> Texture2D:
	var gradient := Gradient.new()
	gradient.set_color(0, Color(0, 0, 0, 0))
	gradient.set_color(1, Color(0.01, 0.01, 0.02, 0.93))
	gradient.add_point(0.3, Color(0, 0, 0, 0))
	gradient.add_point(0.62, Color(0, 0, 0, 0.62))
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill_from = Vector2(0.5, 0.0)
	texture.fill_to = Vector2(0.5, 1.0)
	texture.width = 8
	texture.height = 256
	return texture
