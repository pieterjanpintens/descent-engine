class_name PlayerDialog
extends Control

## Reusable dialog for the Player scene - pops up centered near the top of
## the screen (matches the original companion app's own prompt style) for
## the interaction patterns Player phase needs: confirming an instruction
## (OK), walking through narrative text (OK/NEXT/BACK), asking a yes/no
## question the table answers honestly (the app never sees real board
## state - see claude.md's Story layer section, "if they lie they ruin
## their own game"), or asking for a rolled/counted number.
##
## Built at runtime in _build_ui() rather than hand-authored in a .tscn -
## same reasoning as CreatorPalette: content and buttons change per call,
## nothing here would be static scene content anyway.
##
## Modal while visible: the root Control covers the full screen (a dim
## scrim, mouse_filter STOP - same STOP-blocks-everything-behind-it
## mechanism CreatorPalette's background bug worked through earlier this
## session, deliberately relied on here instead of worked around) so
## nothing else - camera look/zoom, the End Phase/Back buttons, the world -
## is reachable until the dialog is answered. The actual visible box (text
## + buttons) is a child positioned center-top within that full-rect root,
## not the root itself.
##
## Usage (all async - caller awaits the result):
##   await dialog.ask_ok("Place your figures in the highlighted area.")
##   await dialog.ask_ok("Bandit is hit!", true, true)  # large: fills most of the screen
##   var yes: bool = await dialog.ask_yes_no("Is a player on tile 2a?")
##   var n: int = await dialog.ask_count("How many successes did you roll?")
##   await dialog.ask_narrative(["Page one text...", "Page two text..."])
##   var i: int = await dialog.ask_choice("Do what?", ["Pick fruit", "Climb"])  # -1 = Cancel

const PANEL_WIDTH := 480.0
## A choice with several or long answers: a wider box with the answers in a scrolling list (see ask_choice()).
const CHOICE_PANEL_WIDTH := 760.0
const CHOICE_LIST_THRESHOLD := 3  ## more options than this, or any longer than CHOICE_SHORT_LENGTH, = the list layout
const CHOICE_SHORT_LENGTH := 24
const LARGE_MARGIN := 80.0  ## ask_ok(..., large = true): gap to every screen edge
const LARGE_FONT_SIZE := 28

signal _closed(result: Variant)

var _label: Label
## The text sits in a scroll area: a text taller than the room on the screen scrolls, the buttons stay visible (_fit_text()).
var _text_scroll: ScrollContainer
const MAX_HEIGHT_SHARE := 0.86  ## the dialog never gets taller than this part of the window
var _button_row: HBoxContainer
var _choice_scroll: ScrollContainer
var _choice_list: VBoxContainer
var _count_input: SpinBox
var _turn_view: MonsterTurnView  ## a monster's turn, full screen (ask_monster_attack())
var _image_row: HBoxContainer
var _left_image: TextureRect
var _right_image: TextureRect
const IMAGE_WIDTH := 220.0

var _narrative_pages: Array[String] = []

## Voice control context: what the open dialog is asking ("ok"/"yes_no"/
## "count"/"choice"/"narrative", "" when closed), so speech can answer it - see
## try_voice_answer(). MissionPlayer sets voice_hints_enabled when a microphone
## is actually listening; the hint line under the buttons then tells the table
## what can be said.
var voice_hints_enabled: bool = false
## Quest log recorder (Journal.gd), set by MissionPlayer. ask_ok()/ask_narrative()
## record their text into it when given a non-empty `log_title`.
var journal: Journal
## The speakers of what is being shown (the campaign's or the mission's): their `[Name]...[/Name]` tags are read in their
## voice by the Narrator and not shown. Set by the owner (CampaignPlayer / MissionPlayer).
var characters: Array[NarratorCharacter] = []
var _voice_kind: String = ""
var _voice_options: Array[String] = []  ## "choice": the option NAMES, in button order
var _hint_label: Label
var _buttons: Array[Button] = []
var _narrative_index: int = 0


func _ready() -> void:
	_build_ui()
	visible = false


func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP  # the modal scrim - blocks everything behind it

	_scrim = ColorRect.new()
	var scrim := _scrim
	scrim.color = Color(0, 0, 0, 0.35)
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE  # self (the root) already blocks; this is purely visual
	add_child(scrim)

	_panel = Control.new()
	var panel := _panel
	add_child(panel)
	_apply_panel_layout(false)

	# the game's story card look (StoryCard): dark body in the ring-cornered frame, light text, orange buttons
	var card := StoryCard.build(8)
	var background: Control = card["root"]
	_card_root = background
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_child(background)

	var vbox: VBoxContainer = card["content"]

	_label = Label.new()
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label.add_theme_font_size_override("font_size", 15)
	_label.add_theme_color_override("font_color", StoryCard.TEXT_COLOR)
	_text_scroll = ScrollContainer.new()
	_text_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_text_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text_scroll.add_child(_label)
	vbox.add_child(_text_scroll)

	# Optional image row (combat croptops): left = attacker, right = target.
	_image_row = HBoxContainer.new()
	_image_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_image_row.add_theme_constant_override("separation", 24)
	_image_row.visible = false
	vbox.add_child(_image_row)
	vbox.move_child(_image_row, 0)
	_left_image = TextureRect.new()
	_right_image = TextureRect.new()
	for img in [_left_image, _right_image]:
		img.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		img.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		img.custom_minimum_size = Vector2(IMAGE_WIDTH, 0)
		_image_row.add_child(img)


	_count_input = SpinBox.new()
	_count_input.min_value = 0
	_count_input.max_value = 99
	_count_input.visible = false
	_count_input.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vbox.add_child(_count_input)

	# The answers of a choice with many or long options: one per line, wrapping, in a list that scrolls when it is taller than the screen.
	_choice_scroll = ScrollContainer.new()
	_choice_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_choice_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_choice_scroll.visible = false
	vbox.add_child(_choice_scroll)
	_choice_list = VBoxContainer.new()
	_choice_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_choice_list.add_theme_constant_override("separation", 6)
	_choice_scroll.add_child(_choice_list)

	_button_row = HBoxContainer.new()
	_button_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_button_row.add_theme_constant_override("separation", 12)
	vbox.add_child(_button_row)

	_hint_label = Label.new()
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.add_theme_font_size_override("font_size", 13)
	_hint_label.modulate = Color(1, 1, 1, 0.65)
	_hint_label.visible = false
	vbox.add_child(_hint_label)


## The dim overlay behind the box - `ask_ok(text, false)` hides it so the
## scene behind stays fully visible (used to show monster miniatures on the
## map while telling the table where to put them). Reset to visible at the
## end of every dimless ask.
var _scrim: ColorRect


## The box holding the text + buttons; re-laid-out by _apply_panel_layout().
var _panel: Control


## Normal: a 480px box centered near the top. Large: fills most of the
## screen (margins on every side), with bigger, vertically centered text -
## used for moments that deserve the table's full attention (a hit).
func _apply_panel_layout(large: bool, width: float = PANEL_WIDTH) -> void:
	if large:
		_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_panel.custom_minimum_size = Vector2.ZERO
		_panel.offset_left = LARGE_MARGIN
		_panel.offset_right = -LARGE_MARGIN
		_panel.offset_top = LARGE_MARGIN
		_panel.offset_bottom = -LARGE_MARGIN
	else:
		_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
		_panel.custom_minimum_size = Vector2(width, 0)
		_panel.offset_left = -width / 2.0
		_panel.offset_right = width / 2.0
		_panel.offset_top = 16.0
		_panel.offset_bottom = 0.0
	if _label == null:  # first call, from _build_ui(), before the label exists
		return
	_label.size_flags_vertical = Control.SIZE_EXPAND_FILL if large else Control.SIZE_FILL
	_text_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL if large else Control.SIZE_FILL
	_large = large
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER if large else VERTICAL_ALIGNMENT_TOP
	if large:
		_label.add_theme_font_size_override("font_size", LARGE_FONT_SIZE)
	else:
		_label.add_theme_font_size_override("font_size", 15)


## `text` is a String or a Callable that builds it. A Callable is what makes a LOGGED text language-proof: the quest log runs it once per language
## of the content (see LogText), so it must only format (no dice, no state changes). `log_title` is a msgid, a Callable or "" (not logged).
func ask_ok(text_source: Variant, dim: bool = true, large: bool = false, log_title: Variant = "", left_image: Texture2D = null, right_image: Texture2D = null, narrate: bool = false) -> void:
	var text: String = text_source.call() if text_source is Callable else str(text_source)
	_set_images(left_image, right_image)
	_set_modal(dim)
	if journal != null and (log_title is Callable or str(log_title) != ""):
		var builder: Callable = text_source if text_source is Callable else func() -> String: return text
		var speakers := characters
		journal.add(log_title, [func() -> String: return NarrationMarkup.plain(builder.call(), speakers)])
	_apply_panel_layout(large)
	_label.text = NarrationMarkup.plain(text, characters)
	_count_input.visible = false
	_set_buttons([{"text": "OK", "result": null}])
	_set_voice_context("ok")
	if narrate:
		Narrator.speak(text, characters)
	visible = true
	await _closed
	visible = false
	_set_modal(true)
	_set_images(null, null)
	if large:
		_apply_panel_layout(false)


## A story text (the Show Message effect): when it is too long for a dialog of at most a third of the screen's height it is split into pages
## (MessagePages: between paragraphs, else after sentences) shown with Back / Next, so nobody has to scroll. Logged whole, like ask_ok().
func ask_message(text_source: Variant, log_title: Variant = "", narrate: bool = false) -> void:
	var text: String = text_source.call() if text_source is Callable else str(text_source)
	_apply_panel_layout(false)
	var pages := MessagePages.split(text, fits_small_dialog)
	if pages.size() <= 1:
		await ask_ok(text_source, true, false, log_title, null, null, narrate)
		return
	var log_pages: Array = []
	if journal != null and (log_title is Callable or str(log_title) != ""):
		var builder: Callable = text_source if text_source is Callable else func() -> String: return text
		var speakers := characters
		log_pages = [func() -> String: return NarrationMarkup.plain(builder.call(), speakers)]
	await ask_narrative(pages, log_title, true, Callable(), narrate, log_pages)


var _card_root: Control  ## the story card frame around the dialog's content (its margins are what a page has around its text)
const MESSAGE_SCREEN_SHARE := 1.0 / 3.0  ## a paged message's dialog stays below this share of the screen height


## Whether `page` (raw text, voice tags allowed) fits a normal dialog that is at most MESSAGE_SCREEN_SHARE of the screen high.
func fits_small_dialog(page: String) -> bool:
	var font: Font = _label.get_theme_font("font")
	var font_size: int = _label.get_theme_font_size("font_size")
	var frame := Vector2(48, 48)
	if _card_root != null and _card_root.has_theme_stylebox("panel"):
		frame = _card_root.get_theme_stylebox("panel").get_minimum_size()
	var width: float = PANEL_WIDTH - frame.x - 8.0
	var chrome: float = frame.y + StoryCard.BUTTON_HEIGHT + 28.0  # the frame, the button row, the gaps
	var room: float = maxf(get_viewport_rect().size.y * MESSAGE_SCREEN_SHARE - chrome, font_size * 3.0)
	var height := font.get_multiline_string_size(NarrationMarkup.plain(page, characters), HORIZONTAL_ALIGNMENT_LEFT, width, font_size).y
	return height <= room


## dim = false is the "placement" look: no scrim AND the rest of the screen
## stays interactive (only the dialog box itself blocks clicks), so the table
## can still move the camera while being told where to put things.
func _set_images(left: Texture2D, right: Texture2D) -> void:
	_image_row.visible = left != null or right != null
	for pair in [[_left_image, left], [_right_image, right]]:
		var img: TextureRect = pair[0]
		var tex: Texture2D = pair[1]
		img.texture = tex
		img.visible = tex != null
		# Keep the aspect ratio: height follows the texture's proportions.
		img.custom_minimum_size = Vector2(IMAGE_WIDTH, IMAGE_WIDTH * tex.get_height() / tex.get_width()) if tex != null else Vector2.ZERO


func _set_modal(dim: bool) -> void:
	_scrim.visible = dim
	mouse_filter = Control.MOUSE_FILTER_STOP if dim else Control.MOUSE_FILTER_IGNORE


## A MONSTER's turn (attack, tactic or confused action): the full-screen MonsterTurnView, built after the original game's activation
## screen (the model on the left; the name of what it does, "Target: <hero>", the rules text and the speed / range / damage icons on the
## right). `cfg` = MonsterTurnView.configure()'s dictionary (with MonsterDisplay.preview_data() for the model). The table carries the
## turn out itself and presses Continue (0); Interrupt (1) puts the players in charge first (the caller hands control back and shows this
## again afterwards if the monster survived). `dim` false (the app moves the monster, its path is on the map): everything sits in the
## top half, the backdrop is light and the map can still be moved. Answerable by voice ("continue", "interrupt").
func ask_monster_attack(cfg: Dictionary) -> int:
	_ensure_turn_view()
	_turn_view.configure(cfg)
	var dim: bool = cfg.get("dim", true)
	_scrim.visible = false
	_panel.visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP if dim else Control.MOUSE_FILTER_IGNORE
	_turn_view.set_blocking(dim)
	_turn_view.visible = true
	_buttons = [_turn_view.continue_button, _turn_view.interrupt_button]
	_buttons.append_array(_turn_view.ally_buttons)
	var saved_hint := _hint_label
	_hint_label = _turn_view.hint_label
	var spoken: Array[String] = ["Continue", "Interrupt"]
	for ally_name in cfg.get("allies", []):
		spoken.append(str(ally_name))
	_set_voice_context("choice", spoken)
	visible = true
	var result: int = await _closed
	visible = false
	_turn_view.visible = false
	_hint_label = saved_hint
	_panel.visible = true
	_scrim.visible = true
	return result


func _ensure_turn_view() -> void:
	if _turn_view != null:
		return
	_turn_view = MonsterTurnView.new()
	add_child(_turn_view)
	_turn_view.continue_button.pressed.connect(_on_button_pressed.bind(0))
	_turn_view.interrupt_button.pressed.connect(_on_button_pressed.bind(1))
	_turn_view.ally_chosen.connect(func(index: int): _on_button_pressed(2 + index))


## True while a monster's turn screen (ask_monster_attack()) is on screen.
func monster_turn_shown() -> bool:
	return visible and _turn_view != null and _turn_view.visible


## The full-screen combat screen (CombatView): asks for the number of
## successes rolled. Returns -1 if cancelled (the view is closed then). `cfg` is
## CombatView.configure()'s dictionary. Voice answers work like ask_count() (the
## number is spoken, then Confirm is pressed).
## The conditions toggled in the view's Conditions dialog are left in
## `attack_conditions` (empty when the successes screen was skipped).
## **On Confirm the view STAYS OPEN** - the caller resolves the attack and then
## MUST call ask_attack_outcome(), which shows the result on this same screen
## and closes it.
func ask_attack(cfg: Dictionary) -> int:
	_ensure_combat()
	attack_conditions = []
	debug_defeat = false
	_count_input.min_value = 0
	_count_input.max_value = 99
	_count_input.value = 0
	_combat.configure(cfg)
	_enter_combat_view([_combat.confirm_button, _combat.cancel_button])
	_set_voice_context("count")
	visible = true
	var result: Variant = await _closed
	if typeof(result) == TYPE_INT and result == -1:
		_leave_combat_view()
		return -1
	attack_conditions = _combat.selected_conditions.duplicate()
	return int(_count_input.value)


## The result of an attack, shown on the combat screen itself (CombatView.
## show_outcome(): calculation top-left, health bar dropping, weakness/resistance
## revealed). `pre_cfg` is the combat cfg as it was shown for the successes
## screen (known_* lists as they were BEFORE the attack), `post_cfg` the same
## with the monster's post-attack known_* lists, `outcome` the MissionRuntime.
## resolve_attack() breakdown. A second click
## on Confirm (or saying "ok") closes the view. If ask_attack() wasn't shown for
## this attack (the roll was spoken in the command) the view is opened first.
## `log_text` goes to the quest log under `log_title` when given, like ask_ok().
func ask_attack_outcome(pre_cfg: Dictionary, post_cfg: Dictionary, outcome: Dictionary, log_text: Variant = "", log_title: Variant = "") -> void:
	_ensure_combat()
	if journal != null and (log_title is Callable or str(log_title) != ""):
		journal.add(log_title, [log_text])
	if not _combat_open:
		# The PRE-attack cfg goes through configure() so the newly discovered
		# entries still animate in below.
		_combat.configure(pre_cfg)
		_enter_combat_view([_combat.confirm_button])
	_combat.show_outcome(post_cfg, outcome)
	_buttons = [_combat.confirm_button]
	_set_voice_context("ok")
	visible = true
	await _closed
	_leave_combat_view()


## The combat view's weapon-choice stage (CombatView.show_choice(), `cfg` as
## documented there): returns the picked option's index (0/1), or -1 if
## cancelled. Answerable by voice like ask_choice() (the weapon names).
func ask_weapon(cfg: Dictionary) -> int:
	_ensure_combat()
	_combat.show_choice(cfg)
	_enter_combat_view([_combat.choice_buttons[0], _combat.choice_buttons[1], _combat.choice_cancel_button])
	var names: Array[String] = []
	for option: Dictionary in cfg.get("options", []):
		names.append(str(option.get("name", "")))
	_set_voice_context("choice", names)
	visible = true
	var result: Variant = await _closed
	_leave_combat_view()
	return int(result)


func _ensure_combat() -> void:
	if _combat != null:
		return
	_combat = CombatView.new()
	add_child(_combat)
	_combat.step_requested.connect(func(delta: int): _count_input.value = clampi(int(_count_input.value) + delta, int(_count_input.min_value), int(_count_input.max_value)))
	_count_input.value_changed.connect(func(v: float): _combat.show_value(int(v)))
	_combat.confirm_button.pressed.connect(_on_button_pressed.bind(null))
	_combat.cancel_button.pressed.connect(_on_button_pressed.bind(-1))
	_combat.debug_defeat_button.pressed.connect(func():
		debug_defeat = true  # like Confirm, but the attack flow adds a huge amount of damage (see PlayerInteractionController._attack())
		_on_button_pressed(null)
	)
	_combat.choice_buttons[0].pressed.connect(_on_button_pressed.bind(0))
	_combat.choice_buttons[1].pressed.connect(_on_button_pressed.bind(1))
	_combat.choice_cancel_button.pressed.connect(_on_button_pressed.bind(-1))


## Shows the full-screen view in place of the normal dialog box. Call AFTER the
## CombatView stage method (its hint_label depends on the stage). Safe to call
## again while the view is already open (a stage change) - only the buttons and
## hint label are re-pointed then.
## Closes the full-screen combat view (if it is open) so the normal dialog box can ask something - the attack
## outcome opens it again (PartEffectRunner asks questions between the confirmed roll and the result).
func pause_combat_view() -> void:
	if _combat_open:
		_leave_combat_view()


## True while the full-screen combat view (weapon choice, successes, outcome) is on screen.
func combat_view_shown() -> bool:
	return visible and _combat != null and _combat.visible


func _enter_combat_view(buttons: Array[Button]) -> void:
	_scrim.visible = false
	_panel.visible = false
	_combat.visible = true
	_buttons = buttons
	if not _combat_open:
		_combat_saved_hint = _hint_label
		_combat_open = true
	_hint_label = _combat.hint_label


func _leave_combat_view() -> void:
	visible = false
	_combat_open = false
	if _combat_saved_hint != null:
		_hint_label = _combat_saved_hint
		_combat_saved_hint = null
	_combat.visible = false
	_panel.visible = true
	_scrim.visible = true


var attack_conditions: Array[int] = []  ## MonsterCondition.Kind values chosen during the last ask_attack()
var debug_defeat: bool = false  ## the last ask_attack() was confirmed with the debug "Defeat" button: a normal attack, with 10000 extra damage
var _combat_open: bool = false
var _combat_saved_hint: Label


var _combat: CombatView


# ---------------------------------------------------------------- encounters (Effect.Type.ENCOUNTER)

var _encounter: EncounterView
## The encounter screen came up (true) or went away (false): the owner hides the hero portraits, the monster cards and the HUD meanwhile.
signal encounter_shown_changed(shown: bool)


## Puts up the full-screen encounter screen (EncounterView) under this dialog: the picture (null = darkness) and the title. It stays
## up between the pages (also while a message a choice causes is shown over it) until encounter_end().
func encounter_begin(texture: Texture2D, title: String) -> void:
	if _encounter == null:
		_encounter = EncounterView.new()
		_encounter.picked.connect(func(index: int): _on_button_pressed(index))
		var parent := get_parent()
		if parent != null:
			parent.add_child(_encounter)
			parent.move_child(_encounter, get_index())  # right under this dialog
	_encounter.begin(texture, title)
	encounter_shown_changed.emit(true)


## One page of the encounter: its text, and - when there are choices - the question and one line per choice. Returns the index of the
## chosen line (0 for "Continue" on a page without choices). Read aloud when narration is on; answerable by voice (a choice's name, or
## "ok" / "continue"). `picture` (not null) crossfades the background to a new picture first. A text too long for the text area is split
## over several screens like a long message (MessagePages: at paragraphs, else after sentences; voice tags carried over), each with
## Continue, so nobody scrolls; the question and the choices come on the last one.
func encounter_page(text: String, question: String, choices: Array[String], picture: Texture2D = null) -> int:
	if _encounter == null:
		encounter_begin(null, "")
	if picture != null:
		_encounter.set_picture(picture)
	var pages := MessagePages.split(text, func(page: String) -> bool: return _encounter.fits_text(NarrationMarkup.plain(page, characters)))
	var none: Array[String] = []
	for index in pages.size() - 1:
		await _encounter_screen(pages[index], "", none)
	return await _encounter_screen(pages[-1] if not pages.is_empty() else "", question, choices)


func _encounter_screen(text: String, question: String, choices: Array[String]) -> int:
	var shown_choices: Array[String] = []
	for choice in choices:
		shown_choices.append(NarrationMarkup.plain(choice, characters))
	_encounter.show_page(NarrationMarkup.plain(text, characters), NarrationMarkup.plain(question, characters), shown_choices)
	_scrim.visible = false
	_panel.visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE  # the encounter screen under this one takes the clicks
	var saved_hint := _hint_label
	_hint_label = _encounter.hint_label
	if choices.is_empty():
		_buttons = [_encounter.continue_button]
		_set_voice_context("ok")
	else:
		_buttons = _encounter.buttons.duplicate()
		var names: Array[String] = []
		for choice in choices:
			names.append(VoiceAnswerParser.option_name(NarrationMarkup.plain(choice, characters, false)).replace("_", " "))
		_set_voice_context("choice", names)
	var spoken := text if question == "" else text + "\n\n" + question
	if spoken.strip_edges() != "":
		Narrator.speak(spoken, characters)
	visible = true
	var result: int = await _closed
	visible = false
	_hint_label = saved_hint
	_panel.visible = true
	_scrim.visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_encounter_last_pick = maxi(result, 0)
	return _encounter_last_pick


## After a choice: it lights up, and a choice with voice tags ([Brynn]...[/Brynn]) is spoken before the story goes on.
func encounter_answer_chosen(text: String) -> void:
	if _encounter != null:
		_encounter.mark_chosen(_encounter_last_pick)
	if not NarrationMarkup.tag_names(text).is_empty() and Narrator.is_enabled():
		Narrator.speak(text, characters)
		while Narrator.speaking:
			await Narrator.speaking_changed
	elif is_inside_tree():
		await get_tree().create_timer(0.35).timeout


var _encounter_last_pick := -1  ## the line picked on the last encounter page


## Closes the encounter screen and writes what was read and chosen to the quest log (one entry).
func encounter_end(title: String, log_pages: Array) -> void:
	if _encounter != null:
		_encounter.finish()
		encounter_shown_changed.emit(false)
	if journal != null and not log_pages.is_empty():
		journal.add(title, log_pages)


## True while an encounter screen is up.
func encounter_shown() -> bool:
	return _encounter != null and _encounter.visible


func ask_yes_no(text: String, narrate: bool = false) -> bool:
	_label.text = NarrationMarkup.plain(text, characters)
	_count_input.visible = false
	_set_buttons([{"text": "Yes", "result": true}, {"text": "No", "result": false}])
	_set_voice_context("yes_no")
	if narrate:
		Narrator.speak(text, characters)
	visible = true
	var result: bool = await _closed
	visible = false
	return result


## With `allow_cancel` a Cancel button is added too; pressing it (or saying "cancel") returns -1.
func ask_count(text: String, min_value: int = 0, max_value: int = 99, left_image: Texture2D = null, right_image: Texture2D = null, allow_cancel: bool = false) -> int:
	_set_images(left_image, right_image)
	_label.text = text
	_count_input.min_value = min_value
	_count_input.max_value = max_value
	_count_input.value = min_value
	_count_input.visible = true
	var buttons: Array = [{"text": "OK", "result": null}]  # actual answer is read from _count_input below
	if allow_cancel:
		buttons.append({"text": "Cancel", "result": -1})
	_set_buttons(buttons)
	_set_voice_context("count")
	visible = true
	var result: Variant = await _closed
	visible = false
	_set_images(null, null)
	if typeof(result) == TYPE_INT and result == -1:
		return -1
	return int(_count_input.value)


## Offers `option_labels` as buttons (one per entry, in order - result is
## that entry's index) plus a trailing "Cancel" button (result -1) -
## Cancel is always present, never omitted, so the caller never has to
## build its own "and let them back out" affordance. Used by
## PlayerInteractionController's action picker (new 2026-09-14 - "which
## of this prop's currently-available actions do you mean?").
## `option_disabled` (new 2026-09-14, e.g. an exhausted single_shot
## PropAction - see MissionRuntime.available_actions()/PropAction's own
## doc) greys out that option's button rather than omitting it, so the
## player can see it exists but can no longer be chosen. Defaults to all
## enabled - a shorter (or empty) array than option_labels just leaves the
## remaining ones enabled.
func ask_choice(text: String, option_labels: Array[String], option_disabled: Array[bool] = [], allow_cancel: bool = true, narrate: bool = false, option_details: Array[String] = []) -> int:
	_label.text = NarrationMarkup.plain(text, characters)
	_count_input.visible = false
	var specs: Array = []
	for i in option_labels.size():
		var disabled: bool = option_disabled[i] if i < option_disabled.size() else false
		var detail: String = option_details[i] if i < option_details.size() else ""
		specs.append({"text": NarrationMarkup.plain(option_labels[i], characters), "result": i, "disabled": disabled, "detail": NarrationMarkup.plain(detail, characters)})
	if allow_cancel:
		specs.append({"text": "Cancel", "result": -1})
	var as_list := option_labels.size() > CHOICE_LIST_THRESHOLD
	for detail in option_details:
		if detail != "":
			as_list = true  # a description under each option needs the list layout
	for label in option_labels:
		if NarrationMarkup.plain(label, characters).length() > CHOICE_SHORT_LENGTH:
			as_list = true
	if as_list:
		_apply_panel_layout(false, minf(CHOICE_PANEL_WIDTH, get_viewport_rect().size.x - 40.0))
	_set_buttons(specs, as_list)
	var names: Array[String] = []
	for label in option_labels:
		# the table says an option's name (an action id like "open_door" is spoken "open door")
		names.append(VoiceAnswerParser.option_name(NarrationMarkup.plain(label, characters, false)).replace("_", " "))
	_set_voice_context("choice", names)
	if narrate:
		Narrator.speak(text, characters)
	visible = true
	if as_list:
		_fit_choice_list()
	var result: int = await _closed
	visible = false
	if as_list:
		_apply_panel_layout(false)  # back to the normal box width for the next dialog
	return result


## Gives the answer list the height it needs, but never more than fits on screen with the question and the Cancel button
## (the list scrolls beyond that). Waits for two layout passes: a wrapping button only knows its height once it has its width.
func _fit_choice_list() -> void:
	_choice_scroll.custom_minimum_size.y = 0
	await get_tree().process_frame
	await get_tree().process_frame
	var room := get_viewport_rect().size.y - 16.0 - minf(_label.get_combined_minimum_size().y, get_viewport_rect().size.y * 0.35) - _button_row.get_combined_minimum_size().y - 100.0
	_choice_scroll.custom_minimum_size.y = clampf(_choice_list.get_combined_minimum_size().y, 80.0, maxf(room, 120.0))


## `on_page` (optional) is called with the page index every time a page is
## shown (also when going Back) - lets the caller sync the scene to the page.
## `log_pages` (optional) are the pages as builders for the quest log, when the shown ones are only finished strings.
func ask_narrative(pages: Array[String], log_title: Variant = "", dim: bool = true, on_page: Callable = Callable(), narrate: bool = false, log_pages: Array = []) -> void:
	_narrative_page_callback = on_page
	_narrate_pages = narrate
	_set_modal(dim)
	var shown_pages: Array[String] = []
	for page in pages:
		shown_pages.append(NarrationMarkup.plain(page, characters))
	if journal != null and (log_title is Callable or str(log_title) != ""):
		journal.add(log_title, log_pages if not log_pages.is_empty() else shown_pages)
	_narrative_pages = pages
	_narrative_index = 0
	_count_input.visible = false
	_show_narrative_page()
	_set_voice_context("narrative")
	visible = true
	await _closed
	visible = false
	_set_modal(true)
	_narrative_page_callback = Callable()


var _narrative_page_callback: Callable
## ask_narrative(..., narrate): every page is read aloud as it is shown (Narrator).
var _narrate_pages: bool = false


func _show_narrative_page() -> void:
	if _narrative_page_callback.is_valid():
		_narrative_page_callback.call(_narrative_index)
	_label.text = NarrationMarkup.plain(_narrative_pages[_narrative_index], characters)
	if _narrate_pages:
		Narrator.speak(_narrative_pages[_narrative_index], characters)
	var specs: Array = []
	if _narrative_index > 0:
		specs.append({"text": "Back", "result": "_back"})
	if _narrative_index < _narrative_pages.size() - 1:
		specs.append({"text": "Next", "result": "_next"})
	else:
		specs.append({"text": "OK", "result": null})
	_set_buttons(specs)


## `as_list` (ask_choice() with several or long answers): the answers go one per line in the scrolling list, wrapping to the width of the
## box; Cancel (result -1) stays in the button row below it so it is always visible. Everything else is one row of buttons.
var _large := false
var _fit_serial := 0


## Sizes the text's scroll area to the text, up to the room left on the screen (the rest scrolls). Run after every change of text / buttons.
func _fit_text() -> void:
	_fit_serial += 1
	var serial := _fit_serial
	_text_scroll.custom_minimum_size.y = 0
	await get_tree().process_frame
	await get_tree().process_frame
	if serial != _fit_serial or _large:
		return  # a newer fit is on its way / the large layout fills the screen anyway
	var others: float = (_panel.get_child(0) as Control).get_combined_minimum_size().y - _text_scroll.get_combined_minimum_size().y
	var room: float = get_viewport_rect().size.y * MAX_HEIGHT_SHARE - 16.0 - others
	if _choice_scroll.visible:
		room = minf(room, get_viewport_rect().size.y * 0.35)  # a long question shares the room with the answers
	_text_scroll.custom_minimum_size.y = clampf(_label.get_combined_minimum_size().y, 20.0, maxf(room, 60.0))


func _set_buttons(specs: Array, as_list: bool = false) -> void:
	_fit_text()
	for child in _button_row.get_children():
		child.queue_free()
	for child in _choice_list.get_children():
		_choice_list.remove_child(child)
		child.queue_free()
	_choice_scroll.visible = as_list
	_buttons.clear()
	for spec in specs:
		var btn := Button.new()
		btn.text = spec["text"]
		btn.disabled = spec.get("disabled", false)
		btn.pressed.connect(_on_button_pressed.bind(spec["result"]))
		var in_list: bool = as_list and not (typeof(spec["result"]) == TYPE_INT and spec["result"] == -1)
		if in_list:
			btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
			btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			btn.custom_minimum_size.x = 200.0  # a wrapping button needs a width to start from
			var detail: String = spec.get("detail", "")
			if detail != "":
				# the button names the option, a smaller description sits right below it
				var holder := VBoxContainer.new()
				holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				holder.add_theme_constant_override("separation", 2)
				holder.add_child(btn)
				var detail_label := Label.new()
				detail_label.text = detail
				detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				detail_label.custom_minimum_size.x = 200.0
				detail_label.add_theme_font_size_override("font_size", 14)
				detail_label.add_theme_color_override("font_color", Color(0.78, 0.8, 0.88))
				var indent := MarginContainer.new()
				indent.add_theme_constant_override("margin_left", 10)
				indent.add_child(detail_label)
				holder.add_child(indent)
				_choice_list.add_child(holder)
			else:
				_choice_list.add_child(btn)
		else:
			StoryCard.style_dialog_button(btn)
			_button_row.add_child(btn)
		_buttons.append(btn)


## Closes the open dialog from code, as if a button with this result was pressed (the overlord answered on their phone).
func close_with(result: Variant) -> void:
	if visible:
		_on_button_pressed(result)


## "_next"/"_back" are internal sentinels for ask_narrative() - they advance
## the page and rebuild buttons instead of resolving the await, unlike
## every other result value (null/true/false/int - ask_choice()'s option
## indices/-1 for Cancel), which closes the dialog. The typeof() guard is
## required, not just style: GDScript's `==` throws "Invalid operands
## 'int' and 'String'" (a runtime error, not a false result) when compared
## against an incompatible Variant type pair like int vs String - which
## ask_choice()'s int results hit the moment they reached the bare
## `result == "_next"` check below, since every button (regardless of
## which ask_*() call made it) funnels through this one handler.
func _on_button_pressed(result: Variant) -> void:
	if typeof(result) == TYPE_STRING:
		if result == "_next":
			_narrative_index += 1
			_show_narrative_page()
			return
		if result == "_back":
			_narrative_index -= 1
			_show_narrative_page()
			return
	_voice_kind = ""
	_hint_label.visible = false
	Narrator.stop()
	_closed.emit(result)


# ---------------------------------------------------------------- voice answers

func _set_voice_context(kind: String, options: Array[String] = []) -> void:
	_voice_kind = kind
	_voice_options = options
	_show_voice_hint("")


## The line under the buttons telling the table what it can say right now
## (only when a microphone is listening). `problem` is prefixed when the last
## spoken answer wasn't understood.
func _show_voice_hint(problem: String) -> void:
	if not voice_hints_enabled or _voice_kind == "":
		_hint_label.visible = false
		return
	var hint := ""
	match _voice_kind:
		"ok":
			hint = "Say \"ok\""
		"yes_no":
			hint = "Say \"yes\" or \"no\""
		"count":
			hint = tr("Say a sentence with the number, like \"I rolled three\" (%d to %d)") % [int(_count_input.min_value), int(_count_input.max_value)]
		"narrative":
			hint = "Say \"next\" or \"ok\" (or \"back\")"
		"choice":
			var parts: Array[String] = []
			for i in _voice_options.size():
				parts.append("%d: %s" % [i + 1, _voice_options[i]])
			hint = tr("Say a sentence, like \"use the %s\", or a number - %s - or \"cancel\"") % [_voice_options[0].to_lower() if not _voice_options.is_empty() else "sword", " | ".join(parts)]
	_hint_label.text = (problem + " - " if problem != "" else "") + tr("Voice - ") + hint
	_hint_label.visible = true


## A sample of what can be said to the open dialog, phrased as sentences, for
## the speech recogniser's prompt (single words are hard for it, sentences work
## - "sword" alone was never heard, "attack John with sword" was). "" when no
## dialog is open or nothing useful applies.
func voice_prompt() -> String:
	if not visible:
		return ""
	match _voice_kind:
		"count":
			return "I rolled three."
		"choice":
			var sentences: Array[String] = []
			for i in mini(_voice_options.size(), 3):
				sentences.append("I use the %s." % _voice_options[i].to_lower())
			return " ".join(sentences)
	return ""


## Answers the open dialog from speech (see VoiceAnswerParser): presses the
## button the words pick, entering the number first for a count question.
## Returns true if an answer was applied. Called by PlayerCommandRunner
## instead of treating the speech as a command whenever a dialog is open.
func try_voice_answer(text: String) -> bool:
	if not visible or _voice_kind == "":
		return false
	if _combat_open and _combat.conditions_dialog_open():
		return false  # a spoken answer must not act on the combat view behind the Conditions dialog
	match _voice_kind:
		"ok":
			if VoiceAnswerParser.is_ok(text):
				return _press(0)
			_show_voice_hint("Didn't catch that")
		"yes_no":
			if VoiceAnswerParser.is_no(text):
				return _press(1)
			if VoiceAnswerParser.is_yes(text):
				return _press(0)
			_show_voice_hint("Didn't catch that")
		"count":
			if VoiceAnswerParser.is_cancel(text) and _press_text("Cancel"):
				return true
			var number := VoiceAnswerParser.parse_number(text)
			if number < int(_count_input.min_value) or number > int(_count_input.max_value):
				_show_voice_hint("Didn't catch a number in range")
				return false
			_count_input.value = number
			return _press(0)
		"narrative":
			if VoiceAnswerParser.is_back(text):
				return _press_text("Back")
			if VoiceAnswerParser.is_ok(text):
				return _press_text("Next") or _press_text("OK")
			_show_voice_hint("Didn't catch that")
		"choice":
			var picked := VoiceAnswerParser.match_choice(text, _voice_options)
			match picked:
				VoiceAnswerParser.CHOICE_CANCEL:
					return _press(_buttons.size() - 1)  # the trailing Cancel button
				VoiceAnswerParser.CHOICE_NONE:
					_show_voice_hint("Didn't catch which option")
				VoiceAnswerParser.CHOICE_AMBIGUOUS:
					_show_voice_hint("More than one matches - say a number")
				_:
					if _press(picked):
						return true
					_show_voice_hint("That option isn't available")
	return false


## Presses the button at `index` unless it's missing or disabled.
func _press(index: int) -> bool:
	if index < 0 or index >= _buttons.size() or _buttons[index].disabled:
		return false
	_buttons[index].pressed.emit()
	return true


func _press_text(button_text: String) -> bool:
	for i in _buttons.size():
		if _buttons[i].text == button_text:
			return _press(i)
	return false
