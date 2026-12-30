class_name NarrativeWindow
extends Window

## The full-screen editor of a narrative chapter's story (opened from the campaign editor's chapter panel,
## "Edit story…"). Left: the list of steps. Right: the selected step, laid out as numbered sections under clear
## headings - Story, Question, "Show only when", Answers - and every answer in its own framed block with its own
## headings (what the players choose, the reply, "offered only when", what choosing it does).
##
## It edits the chapter's `NarrativeStep`s in place; every change calls `mark_dirty` (the campaign editor's undo
## bookkeeping). The condition / effect rows are the campaign editor's own (`build_conditions` / `build_effects`
## callables, `(heading, list, parent, rebuild)`), so they behave exactly like everywhere else in the editor.

const BANNER_STEP := Color(0.18, 0.30, 0.52)
const BANNER_ANSWER := Color(0.17, 0.42, 0.34)
const SECTION_COLOR := Color(0.95, 0.80, 0.45)
const HINT_COLOR := Color(0.65, 0.65, 0.7)

## A CampaignChapter, or an EncounterStory (an Encounter effect's steps): anything with `steps`, `title`, new_step_id(),
## find_step_index() and ensure_step_ids().
var chapter: Object
var mission: MissionData  ## the mission an encounter belongs to, null for a campaign
var campaign: Campaign  ## null when editing an encounter of a mission
var mark_dirty: Callable
## Mission editor: every change goes through this (label, mutate) - the editor's undo history - instead of being made in place
## and then reported with mark_dirty.
var commit: Callable
var characters: Array[NarratorCharacter] = []
## Campaign editor: the campaign's folder, where the steps' background pictures are stored.
var picture_folder := ""
## Background for the AI help when there is no campaign (the mission's name).
var context_name := ""
var build_conditions: Callable
var build_effects: Callable

var _selected := 0
var _list_box: VBoxContainer
var _header: HBoxContainer
var _detail: VBoxContainer


func _ready() -> void:
	close_requested.connect(hide)
	visible = false
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	add_child(margin)
	var split := HSplitContainer.new()
	margin.add_child(split)

	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 240
	split.add_child(left)
	left.add_child(_banner("STEPS", Color(0.25, 0.25, 0.3), 18))
	var list_scroll := ScrollContainer.new()
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(list_scroll)
	_list_box = VBoxContainer.new()
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_scroll.add_child(_list_box)
	left.add_child(_button("+ Add step", func():
		_edit("Add encounter step", func():
			var created := NarrativeStep.new()
			created.id = chapter.new_step_id()
			chapter.steps.append(created)
			_selected = chapter.steps.size() - 1)
		refresh()
	))
	left.add_child(_button("Close", hide))

	# Right side: the step's own buttons in a fixed header (always visible, whatever the width of the content below), then the
	# scrolling detail. The condition and effect rows wrap; the scroll only goes sideways if something is still wider.
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(right)
	_header = HBoxContainer.new()
	right.add_child(_header)
	var detail_scroll := ScrollContainer.new()
	detail_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	right.add_child(detail_scroll)
	_detail = VBoxContainer.new()
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail.add_theme_constant_override("separation", 8)
	detail_scroll.add_child(_detail)


func open_for(p_chapter: Object, p_campaign: Campaign, p_mark_dirty: Callable, p_build_conditions: Callable, p_build_effects: Callable) -> void:
	chapter = p_chapter
	campaign = p_campaign
	mark_dirty = p_mark_dirty
	if campaign != null:
		characters = campaign.characters
	build_conditions = p_build_conditions
	build_effects = p_build_effects
	_selected = 0
	chapter.ensure_step_ids()
	refresh()
	_show_full_screen()


## Covers the whole game window and cannot be resized (no title bar either - the Close button is on the left).
func _show_full_screen() -> void:
	borderless = true
	unresizable = true
	var root := get_tree().root
	if not root.size_changed.is_connected(_fit_to_screen):
		root.size_changed.connect(_fit_to_screen)
	popup(Rect2i(Vector2i.ZERO, _screen_size()))


func _fit_to_screen() -> void:
	if visible:
		position = Vector2i.ZERO
		size = _screen_size()


## The size of the game window in the units the embedded windows use. With the project's stretch mode (canvas_items) these are NOT
## the window's pixels: a maximized 1920x1080 window is a 1152x648 area, so root.size would make this window far too big.
func _screen_size() -> Vector2i:
	return Vector2i(get_tree().root.get_visible_rect().size)


## Rebuilds the step list and the selected step (after a structural change, or when the campaign editor changed
## something this window shows - e.g. the characters).
func refresh() -> void:
	if chapter == null:
		return
	title = "Story - %s" % str(chapter.title)
	_selected = clampi(_selected, 0, maxi(chapter.steps.size() - 1, 0))
	_rebuild_list()
	_rebuild_detail()


func _changed() -> void:
	if mark_dirty.is_valid():
		mark_dirty.call()


## One change to the story: through `commit` (an undo step) when there is one, else made here and reported with mark_dirty.
func _edit(label: String, mutate: Callable) -> void:
	if commit.is_valid():
		commit.call(label, mutate)
	else:
		mutate.call()
		_changed()


# ---------------------------------------------------------------- the step list

func _rebuild_list() -> void:
	for child in _list_box.get_children():
		_list_box.remove_child(child)
		child.queue_free()
	if chapter.steps.is_empty():
		_list_box.add_child(_hint("No steps yet - add one."))
	for i in chapter.steps.size():
		var step: NarrativeStep = chapter.steps[i]
		var summary := NarrationMarkup.plain(step.text, characters).replace("\n", " ").strip_edges()
		if summary.length() > 34:
			summary = summary.substr(0, 34) + "…"
		if summary == "":
			summary = "(empty)"
		var extra := ""
		if not step.answers.is_empty():
			extra = "  ?%d" % step.answers.size()
		if _has_picture(step):
			summary = "🖼 " + summary  # this step switches the background picture
		var button := Button.new()
		button.text = "%s%d. %s%s" % ["▶ " if i == _selected else "", i + 1, summary, extra]
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.clip_text = true
		button.toggle_mode = true
		button.button_pressed = i == _selected
		var index: int = i
		button.pressed.connect(func():
			_selected = index
			refresh()
		)
		_list_box.add_child(button)


# ---------------------------------------------------------------- the selected step

func _rebuild_detail() -> void:
	for child in _detail.get_children():
		_detail.remove_child(child)
		child.queue_free()
	for child in _header.get_children():
		_header.remove_child(child)
		child.queue_free()
	if chapter.steps.is_empty():
		_detail.add_child(_hint("Add a step on the left to start the story."))
		return
	var index := _selected
	var step: NarrativeStep = chapter.steps[index]

	# --- banner with the step's own actions (in the fixed header: the title gives way, the buttons never fall off)
	var banner_row := _header
	banner_row.add_child(_banner("STEP %d of %d" % [index + 1, chapter.steps.size()], BANNER_STEP, 22, true))
	var up := _button("↑ Move up", func(): _move_step(index, -1))
	up.disabled = index == 0
	banner_row.add_child(up)
	var down := _button("↓ Move down", func(): _move_step(index, 1))
	down.disabled = index == chapter.steps.size() - 1
	banner_row.add_child(down)
	banner_row.add_child(_button("✕ Delete step", func():
		_edit("Delete step", func():
			_forget_goto_to(step.id)
			chapter.steps.remove_at(index))
		refresh()
	))

	# --- the step's own background picture
	_detail.add_child(_section("Background picture (optional)", "Fills the screen from this step on, fading over the picture before. Empty = the picture that is showing stays."))
	_detail.add_child(_picture_row(step))

	# --- 1 story
	_detail.add_child(_section("1 · Story", "What the party reads. Put words in [Name]...[/Name] to give them to a character's voice; text in (round brackets) is shown but never spoken."))
	var text_edit := _text_edit(190, step.text, "The story the party reads...")
	text_edit.text_changed.connect(func():
		var typed := text_edit.text
		_edit("Edit step text", func(): step.text = typed)
		_rebuild_list()
	)
	_detail.add_child(text_edit)

	# --- 2 question
	_detail.add_child(_section("2 · Question (optional)", "Shown under the story when the step has answers."))
	var question_edit := _text_edit(80, step.question, "e.g. What do you tell the guards?")
	question_edit.text_changed.connect(func():
		var typed := question_edit.text
		_edit("Edit step question", func(): step.question = typed)
	)
	_detail.add_child(question_edit)
	var story_targets: Array[TextEdit] = [text_edit, question_edit]
	_detail.add_child(NarrationHighlight.legend(story_targets, characters))

	# --- 3 conditions
	_detail.add_child(_section("3 · Show this step only when…", "Empty = always shown. Counts what was answered earlier in this story."))
	build_conditions.call("", step.conditions, _detail, refresh)

	# --- 4 answers
	_detail.add_child(_section("4 · Answers", "Without answers the step is a plain page to read. With answers the table must pick one."))
	for k in step.answers.size():
		_detail.add_child(_build_answer(step, step.answers[k], k))
	_detail.add_child(_button("+ Add answer", func():
		_edit("Add answer", func(): step.answers.append(NarrativeAnswer.new()))
		refresh()
	))


func _build_answer(step: NarrativeStep, answer: NarrativeAnswer, k: int) -> Control:
	var frame := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.12, 0.16, 0.15)
	style.border_color = BANNER_ANSWER
	style.set_border_width_all(2)
	style.set_content_margin_all(8)
	frame.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	frame.add_child(box)

	var head := HBoxContainer.new()
	head.add_child(_banner("ANSWER %d" % (k + 1), BANNER_ANSWER, 18, true))
	head.add_child(_button("✕ Delete answer", func():
		_edit("Delete answer", func(): step.answers.erase(answer))
		refresh()
	))
	box.add_child(head)

	box.add_child(_sub("What the players choose", "Voice tags make the chosen answer be spoken, e.g. [Chance](Lie) No, I have not seen that man.[/Chance]"))
	var text_edit := _text_edit(64, answer.text, "The answer as the players read it...")
	text_edit.text_changed.connect(func():
		var typed := text_edit.text
		_edit("Edit answer text", func(): answer.text = typed)
	)
	box.add_child(text_edit)

	box.add_child(_sub("Reply (optional)", "Shown after this answer is chosen."))
	var reply_edit := _text_edit(90, answer.reply, "What happens / is said next...")
	reply_edit.text_changed.connect(func():
		var typed := reply_edit.text
		_edit("Edit answer reply", func(): answer.reply = typed)
	)
	box.add_child(reply_edit)
	var targets: Array[TextEdit] = [text_edit, reply_edit]
	box.add_child(NarrationHighlight.legend(targets, characters))

	box.add_child(_sub("Offered only when…", "Empty = always offered."))
	build_conditions.call("", answer.conditions, box, refresh)

	box.add_child(_sub("Choosing it…", "Variables it sets, and whether it ends the story."))
	build_effects.call("", answer.effects, box, refresh)
	box.add_child(_sub("After this answer", "Branching: carry on with the next step, jump to another step, or end the story."))
	box.add_child(_build_after_picker(answer))
	return frame


var _picture_dialog: PictureDialog
var _picture_step: NarrativeStep


func _has_picture(step: NarrativeStep) -> bool:
	return not step.picture.is_empty() if chapter is EncounterStory else step.picture_file != ""


func _picture_texture(step: NarrativeStep) -> Texture2D:
	if not (chapter is EncounterStory):
		return CampaignIO.story_picture(picture_folder, step.picture_file)
	var image := Effect.decode_picture(step.picture)
	return ImageTexture.create_from_image(image) if image != null else null


## Gives `step` the picture at `path`: an encounter keeps the picture in the mission, a campaign chapter as a file in the campaign's folder.
func _set_picture(step: NarrativeStep, path: String) -> bool:
	if chapter is EncounterStory:
		var bytes := Effect.encounter_picture_from_file(path)
		if bytes.is_empty():
			return false
		var places := StoredPicture.backgrounds_with(mission, step.picture)
		StoredPicture.ask_where(self, places.size() - 1, func(everywhere: bool):
			_edit("Set step picture", func():
				if everywhere:
					for place in places:
						place.call(bytes)
				step.picture = bytes)
			refresh())
		return true
	var file_name := CampaignIO.import_story_picture(picture_folder, path)
	if file_name == "":
		return false
	var others: Array[NarrativeStep] = []
	for act in campaign.acts:
		for other_chapter in act.chapters:
			for other in other_chapter.steps:
				if other != step and step.picture_file != "" and other.picture_file == step.picture_file:
					others.append(other)
	StoredPicture.ask_where(self, others.size(), func(everywhere: bool):
		_edit("Set step picture", func():
			if everywhere:
				for other in others:
					other.picture_file = file_name
			step.picture_file = file_name)
		refresh())
	return true


## Thumbnail + "Choose picture…" + "Remove" for a step's picture (scaled down to a full HD screen).
func _picture_row(step: NarrativeStep) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var thumbnail := TextureRect.new()
	thumbnail.custom_minimum_size = Vector2(160, 90)
	thumbnail.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumbnail.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	thumbnail.texture = _picture_texture(step)
	row.add_child(thumbnail)
	if not _has_picture(step):
		var hint := _hint("(keeps the picture shown before)")
		hint.custom_minimum_size.x = 230
		row.add_child(hint)
	elif thumbnail.texture == null:
		var missing := _hint("(the picture file is missing)")
		missing.custom_minimum_size.x = 230
		row.add_child(missing)
	row.add_child(_button("Choose picture…", func():
		if _picture_dialog == null:
			_picture_dialog = PictureDialog.create("Choose the background picture of this step", func(path: String):
				if not _set_picture(_picture_step, path):
					OS.alert("That picture could not be read (or is larger than 8192 pixels).", "Step picture"))
			add_child(_picture_dialog)
		_picture_step = step
		_picture_dialog.open()
	))
	var remove := _button("Remove", func():
		_edit("Remove step picture", func():
			step.picture = PackedByteArray()
			step.picture_file = "")
		refresh()
	)
	remove.disabled = not _has_picture(step)
	row.add_child(remove)
	return row


## Next step / Go to step… (+ which) / End the story - stored as goto_step_id and ends_narrative (never both).
func _build_after_picker(answer: NarrativeAnswer) -> Control:
	var row := HBoxContainer.new()
	var mode := OptionButton.new()
	mode.add_item("Continue with the next step", 0)
	mode.add_item("Go to step…", 1)
	mode.add_item("End the story", 2)
	var current := 2 if answer.ends_narrative else (1 if answer.goto_step_id != "" else 0)
	mode.select(current)
	row.add_child(mode)
	var target := OptionButton.new()
	target.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in chapter.steps.size():
		var label := NarrationMarkup.plain(chapter.steps[i].text, characters).replace("\n", " ").strip_edges()
		if label.length() > 40:
			label = label.substr(0, 40) + "…"
		target.add_item("Step %d: %s" % [i + 1, label if label != "" else "(empty)"], i)
	var target_index: int = chapter.find_step_index(answer.goto_step_id)
	target.select(target_index)  # -1 (blank) when the step no longer exists
	target.visible = current == 1
	row.add_child(target)
	mode.item_selected.connect(func(index: int):
		_edit("Edit answer branching", func():
			answer.ends_narrative = index == 2
			if index == 1:
				if chapter.find_step_index(answer.goto_step_id) == -1 and not chapter.steps.is_empty():
					answer.goto_step_id = chapter.steps[0].id
			else:
				answer.goto_step_id = "")
		refresh()
	)
	target.item_selected.connect(func(index: int):
		_edit("Edit answer branching", func(): answer.goto_step_id = chapter.steps[index].id)
	)
	return row


## Answers that jumped to a step that is being deleted go back to "continue with the next step".
func _forget_goto_to(step_id: String) -> void:
	for step in chapter.steps:
		for answer in step.answers:
			if answer.goto_step_id == step_id:
				answer.goto_step_id = ""


func _move_step(index: int, delta: int) -> void:
	var other := index + delta
	if other < 0 or other >= chapter.steps.size():
		return
	_edit("Move step", func():
		var moved: NarrativeStep = chapter.steps[index]
		chapter.steps[index] = chapter.steps[other]
		chapter.steps[other] = moved)
	_selected = other
	refresh()


# ---------------------------------------------------------------- small builders

## A coloured bar with a big title; `inline` = no full-width stretch, to sit in a row next to buttons.
func _banner(text: String, color: Color, font_size: int, inline: bool = false) -> Control:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_content_margin_all(8)
	style.content_margin_left = 12
	panel.add_theme_stylebox_override("panel", style)
	if inline:
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	panel.add_child(label)
	return panel


## A numbered section heading with a rule above it and an optional grey explanation under it.
func _section(text: String, hint: String = "") -> Control:
	var box := VBoxContainer.new()
	box.add_child(HSeparator.new())
	var label := Label.new()
	label.text = text
	label.theme_type_variation = &"HeadingLabel"
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_color_override("font_color", SECTION_COLOR)
	box.add_child(label)
	if hint != "":
		box.add_child(_hint(hint))
	return box


## A smaller heading inside an answer block.
func _sub(text: String, hint: String = "") -> Control:
	var box := VBoxContainer.new()
	box.add_child(HSeparator.new())
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", SECTION_COLOR)
	box.add_child(label)
	if hint != "":
		box.add_child(_hint(hint))
	return box


func _hint(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD
	label.add_theme_color_override("font_color", HINT_COLOR)
	label.add_theme_font_size_override("font_size", 13)
	return label


func _button(text: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(on_pressed)
	return button


func _text_edit(height: float, text: String, placeholder: String) -> TextEdit:
	var edit := TextEdit.new()
	edit.custom_minimum_size.y = height
	edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	edit.text = text
	edit.placeholder_text = placeholder
	NarrationHighlight.apply(edit, characters)
	AiAssist.attach(edit, _ai_context, characters)  # only visible when the author switched AI help on in Options
	SpeechDictation.attach(edit, characters)  # only visible when voice is set up (Options > Voice)
	return edit


## Where the text being written sits - given to the AI help as background.
func _ai_context() -> String:
	var lines: Array[String] = []
	if campaign != null:
		lines.append("Campaign: " + campaign.campaign_name)
		if campaign.intro != "":
			lines.append("Campaign introduction: " + campaign.intro.left(600))
	else:
		lines.append("Mission: " + context_name)
	lines.append(("Chapter: " if campaign != null else "Encounter: ") + str(chapter.title))
	if _selected >= 0 and _selected < chapter.steps.size():
		var step: NarrativeStep = chapter.steps[_selected]
		if step.text != "":
			lines.append("Current story step: " + step.text.left(800))
		if step.question != "":
			lines.append("The question asked: " + step.question)
	return "
".join(lines)
