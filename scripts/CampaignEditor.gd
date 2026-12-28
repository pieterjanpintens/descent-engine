class_name CampaignEditor
extends Control

## The campaign editor (standalone scene, opened from the main menu): create or open a
## campaign (a folder under user://campaigns/, see CampaignIO), then edit its acts. Each act
## has a map image and chapters pinned on it (CampaignMapView - drag pins to place them);
## each chapter picks a mission (copied into the campaign folder), optional story texts and
## links to the chapters that follow a win or a loss. A chapter can be the act's start or
## a finale. "Problems" lists what is wrong with each act's path (no start, unreachable
## chapters, missing missions, no reachable finale).
##
## Edits are not undo-tracked; they are saved with Save, and automatically when switching to
## another campaign or leaving (so nothing is lost). Built entirely in code.

const MENU_SCENE := "res://ui/MainMenu.tscn"

## The tabs of the side panel: General (campaign / book / story), Acts, Selection (the chapter, place or side quest picked on the map).
const TAB_GENERAL := 0
const TAB_ACTS := 1
const TAB_SELECTION := 2

var _campaign: Campaign
var _folder: String = ""
var _story_bot: StoryBotWindow
var _act_index: int = -1
var _selected: CampaignChapter
var _selected_place: CampaignPlace
var _selected_quest: CampaignSideQuest
var _condition_editor: EffectEditor
var _effect_editor: EffectEditor
var _variables_dialog: MissionVariablesDialog
var _characters_dialog: CharactersDialog
var _starting_set_dialog: StartingSetDialog
var _skill_tree_dialog: SkillTreeDialog
var _feat_monsters_dialog: FeatMonstersDialog
var _sell_spin: SpinBox
var _feedback_edit: LineEdit
var _feedback_hint: Label
var _story_window: NarrativeWindow
var _manuscript_window: ManuscriptWindow
var _dirty: bool = false

var _status_label: Label
var _tabs: TabContainer
var _file_menu: PopupMenu
var _edit_menu: PopupMenu
var _open_menu: PopupMenu
## One entry per item of the Open menu: the campaign folder, "" for a heading.
var _open_folders: Array[String] = []
## The campaign on screen is a RELEASE (frozen, played by saves): it can be looked at, not changed - fork it to edit.
var _read_only := false
var _banner: HBoxContainer
var _banner_label: Label
var _lock_timer := 0.0
var _map_toolbar: HBoxContainer
## Controls switched off while a release is on screen: instance id -> the value they had (disabled / editable), so a draft can switch them back on.
var _locked_state: Dictionary = {}

enum FileAction { NEW, SAVE, BACK, OPEN, EXPORT, PLAYTEST, PLAYTEST_CONTINUE, STORY_BOT }
const PLAYER_SCENE := "res://ui/CampaignPlayer.tscn"
enum EditAction { UNDO, REDO }

## Undo/redo works on whole-campaign snapshots (like the mission editor's OperationHistory):
## `_baseline` is a copy of the campaign as of the last recorded edit, and every edit pushes the
## previous baseline on the undo stack. Edits less than UNDO_MELD_MSEC apart (typing, dragging a
## pin) share one undo step.
const MAX_UNDO := 50
const UNDO_MELD_MSEC := 1500
var _baseline: Campaign
var _undo_stack: Array[Campaign] = []
var _redo_stack: Array[Campaign] = []
var _last_edit_msec: int = 0
var _body: Control
var _welcome_label: Label
var _campaign_name_edit: LineEdit
var _campaign_intro_edit: TextEdit
var _start_xp_spin: SpinBox
var _acts_list: ItemList
var _act_name_edit: LineEdit
var _act_intro_edit: TextEdit
var _map_label: Label
var _cover_label: Label
var _cover_preview: TextureRect
var _duration_spin: SpinBox
var _cover_dialog: FileDialog
var _problems_button: Button
var _problems_dialog: AcceptDialog
var _language_bar: LanguageBar
var _languages_dialog: LanguagesDialog
var _translation_window: TranslationWindow
var _problems_list: VBoxContainer
var _problem_lines: Array[String] = []
var _materials_dialog: LootDialog
var _potion_spin: SpinBox
var _feats_spin: SpinBox
var _feat_change_option: OptionButton
var _feat_change_spin: SpinBox
var _feat_change_unit: Label
var _brooch_option: OptionButton
var _brooch_properties: Button
var _brooch_dialog: MonsterPropertiesDialog
var _map_view: CampaignMapView
var _chapter_panel: VBoxContainer
var _suppress: bool = false

var _new_dialog: ConfirmationDialog
## Asks "are you sure" before something destructive; `_confirm_action` runs when confirmed.
var _confirm_dialog: ConfirmationDialog
var _export_dialog: PackageExportDialog
var _confirm_action: Callable
var _new_name_edit: LineEdit
var _image_dialog: FileDialog
var _mission_dialog: FileDialog
var _notice: AcceptDialog


func _ready() -> void:
	AppTheme.apply_classic(self)  # the editors keep the normal look, the play parts use the app theme
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	add_child(margin)
	var root := VBoxContainer.new()
	margin.add_child(root)

	# --- menu bar (File, like the mission editor's)
	var bar := HBoxContainer.new()
	root.add_child(bar)
	var menu_bar := MenuBar.new()
	menu_bar.prefer_global_menu = false  # macOS: keep the menus in the window, like on Windows and Linux
	bar.add_child(menu_bar)
	_file_menu = PopupMenu.new()
	_file_menu.name = "File"
	menu_bar.add_child(_file_menu)
	_open_menu = PopupMenu.new()
	_open_menu.name = "OpenMenu"
	_open_menu.index_pressed.connect(_on_open_index_pressed)
	_file_menu.add_child(_open_menu)
	_file_menu.add_item("New", FileAction.NEW, (KEY_MASK_CMD_OR_CTRL | KEY_N) as Key)
	_file_menu.add_submenu_node_item("Open", _open_menu, FileAction.OPEN)
	_file_menu.add_item("Save", FileAction.SAVE, (KEY_MASK_CMD_OR_CTRL | KEY_S) as Key)
	_file_menu.add_item("Release…", FileAction.EXPORT)
	_file_menu.add_separator()
	_file_menu.add_item("Playtest from the start", FileAction.PLAYTEST, (KEY_MASK_CMD_OR_CTRL | KEY_ENTER) as Key)
	_file_menu.add_item("Continue playtest", FileAction.PLAYTEST_CONTINUE)
	_file_menu.add_item("Test with the story bot…", FileAction.STORY_BOT)
	_file_menu.add_separator()
	_file_menu.add_item("Back to Menu", FileAction.BACK)
	_file_menu.id_pressed.connect(_on_file_action)
	_edit_menu = PopupMenu.new()
	_edit_menu.name = "Edit"
	menu_bar.add_child(_edit_menu)
	_edit_menu.add_item("Undo", EditAction.UNDO, (KEY_MASK_CMD_OR_CTRL | KEY_Z) as Key)
	_edit_menu.add_item("Redo", EditAction.REDO, (KEY_MASK_CMD_OR_CTRL | KEY_MASK_SHIFT | KEY_Z) as Key)
	_edit_menu.id_pressed.connect(_on_edit_action)
	_update_edit_menu()
	_language_bar = LanguageBar.new()
	_language_bar.visible = false
	_language_bar.language_selected.connect(_on_language_selected)
	_language_bar.manage_pressed.connect(_open_languages_dialog)
	_language_bar.translate_pressed.connect(_open_translation_window)
	_language_bar.all_texts_pressed.connect(func():
		_translation_window.read_only = _read_only
		_translation_window.open_all(LText.edit_language))
	bar.add_child(_language_bar)
	_status_label = Label.new()
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	bar.add_child(_status_label)
	_problems_button = Button.new()
	_problems_button.flat = true
	_problems_button.visible = false
	_problems_button.tooltip_text = "What is wrong or unfinished in this campaign. Click to read the list."
	_problems_button.pressed.connect(_open_problems_dialog)
	bar.add_child(_problems_button)

	_welcome_label = Label.new()
	_welcome_label.text = "Create a new campaign or open an existing one."
	root.add_child(_welcome_label)

	_banner = HBoxContainer.new()
	_banner.visible = false
	_banner_label = Label.new()
	_banner_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.4))
	_banner.add_child(_banner_label)
	_banner.add_child(_button("Fork to edit", _on_fork_pressed))
	root.add_child(_banner)

	# --- body: the map (as big as possible) | tabs on the right: Campaign / Selection
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(split)
	_body = split

	_map_view = CampaignMapView.new()
	_map_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_view.custom_minimum_size = Vector2(400, 300)
	_map_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_map_view.chapter_selected.connect(_on_map_chapter_selected)
	_map_view.chapter_moved.connect(func(_id: String): _mark_dirty())
	_map_view.place_selected.connect(_on_map_place_selected)
	_map_view.place_moved.connect(func(_id: String): _mark_dirty())
	_map_view.side_quest_selected.connect(_on_map_side_quest_selected)
	_map_view.side_quest_moved.connect(func(_id: String): _mark_dirty())
	var map_column := VBoxContainer.new()
	map_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_column.size_flags_stretch_ratio = 4.0
	split.add_child(map_column)
	_map_toolbar = HBoxContainer.new()
	map_column.add_child(_map_toolbar)
	_map_toolbar.add_child(_button("Add chapter", _on_add_chapter_pressed))
	_map_toolbar.add_child(_button("Add place", _on_add_place_pressed))
	_map_toolbar.add_child(_button("Add side quest", _on_add_side_quest_pressed))
	map_column.add_child(_map_view)

	_tabs = TabContainer.new()
	_tabs.custom_minimum_size.x = 360
	split.add_child(_tabs)

	# --- General: the campaign itself, its book, and the story tools
	var general := _tab_page("General")
	_section(general, "Campaign")
	general.add_child(_label("Name:"))
	_campaign_name_edit = LineEdit.new()
	_campaign_name_edit.text_changed.connect(func(text: String):
		if _suppress or _campaign == null:
			return
		_campaign.campaign_name = text
		_mark_dirty()
	)
	general.add_child(_campaign_name_edit)
	general.add_child(_label("Introduction:"))
	_campaign_intro_edit = _text_edit(80, _plain_context(func(): return "Writing: the introduction of the whole campaign, read to the players when a new game starts."))
	_campaign_intro_edit.text_changed.connect(func():
		if _suppress or _campaign == null:
			return
		_campaign.intro = _campaign_intro_edit.text
		_mark_dirty()
	)
	general.add_child(_campaign_intro_edit)

	_section(general, "Book")
	var book_row := HBoxContainer.new()
	book_row.add_theme_constant_override("separation", 12)
	general.add_child(book_row)
	_cover_preview = TextureRect.new()
	_cover_preview.custom_minimum_size = Vector2(120, 180)
	_cover_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cover_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	book_row.add_child(_cover_preview)
	var book_column := VBoxContainer.new()
	book_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	book_row.add_child(book_column)
	book_column.add_child(_button("Book cover…", func(): _cover_dialog.popup_centered_ratio(0.6)))
	book_column.add_child(_button("Clear cover", _on_clear_cover_pressed))
	_cover_label = _wrapped_label("")
	_cover_label.custom_minimum_size.x = 150.0  # a wrapping label needs a width to start from
	book_column.add_child(_cover_label)
	var duration_row := HBoxContainer.new()
	general.add_child(duration_row)
	duration_row.add_child(_label("Play time (minutes):"))
	_duration_spin = SpinBox.new()
	_duration_spin.min_value = 0
	_duration_spin.max_value = CampaignInfo.MAX_MINUTES
	_duration_spin.step = 5
	_duration_spin.tooltip_text = "About how long the whole campaign takes. Shown on the library card and in the community catalog (0 = unknown)."
	_duration_spin.value_changed.connect(func(value: float):
		if _suppress or _campaign == null:
			return
		_campaign.duration_minutes = int(value)
		_mark_dirty()
	)
	duration_row.add_child(_duration_spin)

	_section(general, "Story")
	general.add_child(_button("Writing workspace…", _open_manuscript_window))
	general.add_child(_button("Variables…", func():
		var campaign := _campaign
		_variables_dialog.usage_provider = func() -> Dictionary: return VariableUsage.for_campaign(campaign)
		_variables_dialog.open_for_list(_campaign.variables, func(_label: String, mutate: Callable):
			mutate.call()
			_mark_dirty()
		)))
	general.add_child(_button("Starting equipment…", func(): _starting_set_dialog.open_for(_campaign, func():
		_mark_dirty()
		_update_problems()
	)))
	general.add_child(_button("Feat monsters…", func(): _feat_monsters_dialog.open_for(_campaign, func(): _mark_dirty())))
	general.add_child(_button("Skill tree…", func(): _skill_tree_dialog.open_for(_campaign, func():
		_mark_dirty()
	, _build_conditions_section)))
	general.add_child(_button("Characters…", func(): _characters_dialog.open_for_list(_campaign.characters, func(_label: String, mutate: Callable):
		mutate.call()
		_mark_dirty()
		_rebuild_chapter_panel()
	, _campaign.narrative_texts)))
	var sell_row := HBoxContainer.new()
	general.add_child(sell_row)
	sell_row.add_child(_label("Markets pay (% of value):"))
	var sell_spin := SpinBox.new()
	sell_spin.min_value = 0
	sell_spin.max_value = 100
	sell_spin.value = _campaign.sell_percent if _campaign != null else 50
	sell_spin.tooltip_text = "What a market pays for a material you sell, as a percentage of its gold value (0 = markets do not buy). Buying always costs the full value."
	sell_spin.value_changed.connect(func(value: float):
		if _campaign != null:
			_campaign.sell_percent = int(value)
			_mark_dirty()
	)
	_sell_spin = sell_spin
	sell_row.add_child(sell_spin)
	var feedback_row := HBoxContainer.new()
	general.add_child(feedback_row)
	feedback_row.add_child(_label("Feedback link:"))
	_feedback_edit = LineEdit.new()
	_feedback_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_feedback_edit.placeholder_text = "https://… (a form or page where players can leave feedback)"
	_feedback_edit.tooltip_text = "Players can open this from the Gear menu and from the 'to be continued' notice. Only a plain https address is accepted."
	_feedback_edit.text_changed.connect(func(text: String):
		if _suppress or _campaign == null:
			return
		_campaign.feedback_url = text.strip_edges()
		_update_feedback_hint()
		_mark_dirty()
	)
	feedback_row.add_child(_feedback_edit)
	_feedback_hint = _wrapped_label("")
	_feedback_hint.custom_minimum_size.x = 150.0
	_feedback_hint.modulate = Color(1.0, 0.45, 0.4)
	_feedback_hint.visible = false
	general.add_child(_feedback_hint)

	var potion_row := HBoxContainer.new()
	general.add_child(potion_row)
	potion_row.add_child(_label("Consumables per player:"))
	var potion_spin := SpinBox.new()
	potion_spin.min_value = 0
	potion_spin.max_value = 20
	potion_spin.value = _campaign.consumables_per_player if _campaign != null else 3
	potion_spin.tooltip_text = "How many crafted consumables each player may take into a mission (shown at embark, 3 normally). Crafted consumables are available again every mission."
	potion_spin.value_changed.connect(func(value: float):
		if _campaign != null:
			_campaign.consumables_per_player = int(value)
			_mark_dirty()
	)
	_potion_spin = potion_spin
	potion_row.add_child(potion_spin)
	var feats_row := HBoxContainer.new()
	general.add_child(feats_row)
	feats_row.add_child(_label("Feats active at once (per hero):"))
	var feats_spin := SpinBox.new()
	feats_spin.min_value = 1
	feats_spin.max_value = 20
	feats_spin.value = _campaign.parallel_feats if _campaign != null else 1
	feats_spin.tooltip_text = "How many feats a hero may work on at the same time. The original game allows one; each hero has 20 feats."
	feats_spin.value_changed.connect(func(value: float):
		if _campaign != null:
			_campaign.parallel_feats = int(value)
			_mark_dirty()
	)
	_feats_spin = feats_spin
	feats_row.add_child(feats_spin)
	_build_feat_change_row(general)
	var brooch_row := HBoxContainer.new()
	general.add_child(brooch_row)
	brooch_row.add_child(_label("Tarnished Brooch monster:"))
	_brooch_option = OptionButton.new()
	_brooch_option.tooltip_text = "The monster that spawns with the first monster of a mission when a hero wears the Tarnished Brooch. The wearer must defeat it 3 times (over all missions) to unlock the Brooch's + side. None = the Brooch is out of the game in this campaign."
	_brooch_option.add_item("(none - no Brooch)", -1)
	for monster_index in MonsterDisplay.REAL_MONSTERS.size():
		_brooch_option.add_item(str(MonsterDisplay.REAL_MONSTERS[monster_index]["name"]), monster_index)
	_brooch_option.item_selected.connect(func(index: int):
		if _campaign == null:
			return
		var id := _brooch_option.get_item_id(index)
		if id < 0:
			_campaign.brooch_monster = null
		else:
			if _campaign.brooch_monster == null:
				_campaign.brooch_monster = MonsterTemplate.create_with_default_base()
				if _campaign.brooch_monster == null:
					OS.alert("Every monster needs a base template. Create one first (Monster Templates in the mission editor).", "No base template")
					_refresh_brooch_row()
					return
			_campaign.brooch_monster.folder = str(MonsterDisplay.REAL_MONSTERS[id]["folder"])
		_mark_dirty()
		_refresh_brooch_row()
	)
	brooch_row.add_child(_brooch_option)
	_brooch_properties = _button("Properties…", func():
		if _campaign == null or _campaign.brooch_monster == null:
			return
		if _brooch_dialog == null:
			_brooch_dialog = MonsterPropertiesDialog.new()
			add_child(_brooch_dialog)
		_brooch_dialog.commit_field = func(_label_text: String, mutate: Callable):
			mutate.call()
			_mark_dirty()
		_brooch_dialog.on_changed = func(): _refresh_brooch_row()
		_brooch_dialog.open_for(_campaign.brooch_monster)
	)
	brooch_row.add_child(_brooch_properties)

	# --- Acts: the list and what belongs to the act picked in it
	var left := _tab_page("Acts")
	_section(left, "Acts")
	_acts_list = ItemList.new()
	_acts_list.custom_minimum_size.y = 110
	_acts_list.item_selected.connect(func(index: int):
		_act_index = index
		_selected = null
		_selected_place = null
		_selected_quest = null
		_refresh_act()
	)
	left.add_child(_acts_list)
	var act_buttons := HBoxContainer.new()
	left.add_child(act_buttons)
	act_buttons.add_child(_button("Add act", _on_add_act_pressed))
	act_buttons.add_child(_button("Remove", _on_remove_act_pressed))
	act_buttons.add_child(_button("↑", func(): _move_act(-1)))
	act_buttons.add_child(_button("↓", func(): _move_act(1)))

	_section(left, "Selected act")
	left.add_child(_label("Name:"))
	_act_name_edit = LineEdit.new()
	_act_name_edit.text_changed.connect(func(text: String):
		var act := _current_act()
		if _suppress or act == null:
			return
		act.act_name = text
		_acts_list.set_item_text(_act_index, text)
		_mark_dirty()
	)
	left.add_child(_act_name_edit)
	left.add_child(_label("Introduction:"))
	_act_intro_edit = _text_edit(80, _plain_context(func():
		var act := _current_act()
		return "Writing: the introduction of the act \"%s\", read to the players when the act begins." % (act.act_name if act != null else "")
	))
	_act_intro_edit.text_changed.connect(func():
		var act := _current_act()
		if _suppress or act == null:
			return
		act.intro = _act_intro_edit.text
		_mark_dirty()
	)
	left.add_child(_act_intro_edit)
	var xp_row := HBoxContainer.new()
	left.add_child(xp_row)
	xp_row.add_child(_label("XP when the act begins (-1 = keep):"))
	_start_xp_spin = SpinBox.new()
	_start_xp_spin.min_value = -1
	_start_xp_spin.max_value = 9999
	_start_xp_spin.value_changed.connect(func(value: float):
		var act := _current_act()
		if _suppress or act == null:
			return
		act.start_experience = int(value)
		_mark_dirty()
	)
	xp_row.add_child(_start_xp_spin)
	var map_row := HBoxContainer.new()
	left.add_child(map_row)
	map_row.add_child(_button("Map image…", func(): _image_dialog.popup_centered_ratio(0.6)))
	map_row.add_child(_button("Clear map", _on_clear_map_pressed))
	_map_label = _label("")
	left.add_child(_map_label)

	var right_scroll := ScrollContainer.new()
	right_scroll.name = "Selection"
	right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_tabs.add_child(right_scroll)
	_chapter_panel = VBoxContainer.new()
	_chapter_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_scroll.add_child(_chapter_panel)

	# --- dialogs
	_new_dialog = ConfirmationDialog.new()
	_new_dialog.title = "New campaign"
	_new_name_edit = LineEdit.new()
	_new_name_edit.placeholder_text = "Campaign name"
	_new_dialog.add_child(_new_name_edit)
	_new_dialog.confirmed.connect(_on_new_confirmed)
	add_child(_new_dialog)

	_confirm_dialog = ConfirmationDialog.new()
	_confirm_dialog.title = "Are you sure?"
	_confirm_dialog.confirmed.connect(func(): _confirm_action.call())
	add_child(_confirm_dialog)
	_export_dialog = PackageExportDialog.new()
	add_child(_export_dialog)

	_image_dialog = FileDialog.new()
	_image_dialog.title = "Choose the map image of this act"
	_image_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_image_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_image_dialog.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; Images"])
	_image_dialog.file_selected.connect(_on_image_selected)
	add_child(_image_dialog)

	_cover_dialog = FileDialog.new()
	_cover_dialog.title = "Choose the book cover (it is trimmed to a 2:3 portrait)"
	_cover_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_cover_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_cover_dialog.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; Images"])
	_cover_dialog.file_selected.connect(_on_cover_selected)
	add_child(_cover_dialog)

	_mission_dialog = FileDialog.new()
	_mission_dialog.title = "Add a mission to this campaign"
	_mission_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_mission_dialog.access = FileDialog.ACCESS_USERDATA
	_mission_dialog.filters = PackedStringArray(["*.tres ; Missions"])
	_mission_dialog.file_selected.connect(_on_mission_file_selected)
	add_child(_mission_dialog)

	_notice = AcceptDialog.new()
	add_child(_notice)
	_materials_dialog = LootDialog.new()
	add_child(_materials_dialog)
	_problems_dialog = AcceptDialog.new()
	_problems_dialog.title = "Problems"
	_problems_dialog.ok_button_text = "Close"
	_problems_dialog.min_size = Vector2i(520, 300)
	var problems_scroll := ScrollContainer.new()
	problems_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	problems_scroll.custom_minimum_size = Vector2(500, 260)
	_problems_list = VBoxContainer.new()
	_problems_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_problems_list.add_theme_constant_override("separation", 6)
	problems_scroll.add_child(_problems_list)
	_problems_dialog.add_child(problems_scroll)
	add_child(_problems_dialog)
	_languages_dialog = LanguagesDialog.new()
	_languages_dialog.root_provider = func() -> Resource: return _campaign
	_languages_dialog.commit = _commit_language_change
	_languages_dialog.language_requested.connect(_on_language_selected)
	add_child(_languages_dialog)
	_translation_window = TranslationWindow.new()
	_translation_window.root_provider = func() -> Resource: return _campaign
	_translation_window.commit = _commit_language_change
	add_child(_translation_window)

	# The conditions of a side quest are edited with the mission editor's own condition rows, over the
	# campaign's values.
	var commit := func(_label: String, mutate: Callable):
		mutate.call()
		_mark_dirty()
	_condition_editor = EffectEditor.new()
	_condition_editor.setup(self, commit)
	# What happens when a chapter or side quest is won / lost: set a variable or do math on it.
	_effect_editor = EffectEditor.new()
	_effect_editor.allowed_effect_types = [Effect.Type.SET_VARIABLE, Effect.Type.MATH]
	_effect_editor.mission = MissionData.new()
	_effect_editor.setup(self, commit)
	_variables_dialog = MissionVariablesDialog.new()
	add_child(_variables_dialog)
	_characters_dialog = CharactersDialog.new()
	add_child(_characters_dialog)
	_starting_set_dialog = StartingSetDialog.new()
	add_child(_starting_set_dialog)
	_skill_tree_dialog = SkillTreeDialog.new()
	add_child(_skill_tree_dialog)
	_feat_monsters_dialog = FeatMonstersDialog.new()
	add_child(_feat_monsters_dialog)

	_refresh_open_list()
	_refresh_all()
	# Back from a playtest: open the campaign that was being played again.
	if GameState.campaign_editor_folder != "":
		var folder := GameState.campaign_editor_folder
		GameState.campaign_editor_folder = ""
		_load_folder(folder)


# ---------------------------------------------------------------- campaign files

func _refresh_open_list() -> void:
	_open_folders = []
	_open_menu.clear()
	var releases: Array[String] = []
	for folder in CampaignIO.folder_names():
		if CampaignIO.is_release(folder):
			releases.append(folder)
		else:
			_add_open_item(folder, folder)
	if not releases.is_empty():
		_open_menu.add_separator("Releases (read-only)")
		_open_folders.append("")
		for folder in releases:
			_add_open_item(folder, "%s  (v%s)" % [CampaignIO.release_entry(folder).get("name", folder), CampaignIO.release_entry(folder).get("version", "?")])


func _add_open_item(folder: String, label: String) -> void:
	_open_menu.add_radio_check_item(label)
	_open_menu.set_item_checked(_open_menu.item_count - 1, folder == _folder)
	_open_folders.append(folder)


func _on_file_action(id: int) -> void:
	match id:
		FileAction.NEW:
			_new_name_edit.text = ""
			_new_dialog.popup_centered()
		FileAction.SAVE:
			_save()
		FileAction.EXPORT:
			if _campaign != null and not _read_only:
				_save()
				_export_dialog.open_campaign(_folder, _campaign.campaign_name)
		FileAction.PLAYTEST:
			_start_playtest(true)
		FileAction.PLAYTEST_CONTINUE:
			_start_playtest(false)
		FileAction.STORY_BOT:
			if _campaign != null:
				if _story_bot == null:
					_story_bot = StoryBotWindow.new()
					add_child(_story_bot)
				_story_bot.open_campaign(_campaign, _folder)
		FileAction.BACK:
			_on_back_pressed()


func _on_new_confirmed() -> void:
	var key := CampaignIO.key_for(_new_name_edit.text)
	if key == "":
		_say("A campaign needs a name.")
		return
	if _open_folders.has(key):
		_say("A campaign called '%s' already exists." % key)
		return
	_save_if_dirty()
	var campaign := Campaign.new()
	LText.use_for_editing(campaign.default_language, campaign.default_language)  # the name is written in the new campaign's own language
	campaign.campaign_name = _new_name_edit.text.strip_edges()
	campaign.acts.append(CampaignAct.new())
	if not CampaignIO.save_campaign(campaign, key):
		_say("Could not create the campaign.")
		return
	_load_folder(key)


func _on_open_index_pressed(index: int) -> void:
	if index < 0 or index >= _open_folders.size() or _open_folders[index] == "":
		return
	_save_if_dirty()
	_load_folder(_open_folders[index])


func _load_folder(folder: String) -> void:
	var campaign := CampaignIO.load_campaign(folder)
	if campaign == null:
		_say("Could not open '%s'." % folder)
		return
	if _manuscript_window != null:
		_manuscript_window.hide()  # saves what is being written; it belongs to the campaign that is being swapped out
	_campaign = campaign
	_folder = folder
	_read_only = CampaignIO.is_release(folder)
	_act_index = 0 if not campaign.acts.is_empty() else -1
	_selected = null
	_selected_place = null
	_selected_quest = null
	_dirty = false
	_undo_stack.clear()
	EffectClipboard.clear()
	_redo_stack.clear()
	_baseline = campaign.duplicate(true)
	_update_edit_menu()
	_refresh_open_list()
	_use_language(GameState.editor_language if campaign.offered_languages().has(GameState.editor_language) else campaign.default_language)
	_refresh_all()
	_status_label.text = "Opened %s" % folder
	_apply_read_only()


func _save() -> void:
	if _campaign == null or _read_only:
		return
	if CampaignIO.save_campaign(_campaign, _folder):
		_dirty = false
		_status_label.text = "Saved %s" % _folder
	else:
		_status_label.text = "Could not save!"


## A release is frozen: banner, locked map, and every control in the side panel switched off (checked again twice a second,
## because the selection panel is rebuilt as the selection changes). The hard guarantee is CampaignIO, which refuses to write a release.
func _apply_read_only() -> void:
	_banner.visible = _read_only
	_map_view.locked = _read_only
	if _read_only:
		var entry := CampaignIO.release_entry(_folder)
		_banner_label.text = "Release v%s - read-only: it is what save games play, so it is never changed.   " % str(entry.get("version", "?"))
		_status_label.text = "Release v%s (read-only)" % str(entry.get("version", "?"))
		_lock_all()
	else:
		_unlock_all()
	_file_menu.set_item_disabled(_file_menu.get_item_index(FileAction.SAVE), _read_only or _campaign == null)
	_file_menu.set_item_disabled(_file_menu.get_item_index(FileAction.EXPORT), _read_only or _campaign == null)


func _process(delta: float) -> void:
	if not _read_only:
		return
	_lock_timer += delta
	if _lock_timer > 0.5:
		_lock_timer = 0.0
		_lock_all()


func _lock_all() -> void:
	_lock_controls(_tabs)
	_lock_controls(_map_toolbar)


## Remembers what each control had before it was switched off (once), so leaving read-only mode restores it exactly - a control that was
## disabled for its own reasons (a "move up" at the top of a list) stays disabled.
func _lock_controls(node: Node) -> void:
	var id := node.get_instance_id()
	if node is BaseButton:
		if not _locked_state.has(id):
			_locked_state[id] = (node as BaseButton).disabled
		(node as BaseButton).disabled = true
	elif node is LineEdit:
		if not _locked_state.has(id):
			_locked_state[id] = (node as LineEdit).editable
		(node as LineEdit).editable = false
	elif node is TextEdit:
		if not _locked_state.has(id):
			_locked_state[id] = (node as TextEdit).editable
		(node as TextEdit).editable = false
	elif node is SpinBox:
		if not _locked_state.has(id):
			_locked_state[id] = (node as SpinBox).editable
		(node as SpinBox).editable = false
	for child in node.get_children():
		_lock_controls(child)


func _unlock_all() -> void:
	for id: int in _locked_state:
		var node := instance_from_id(id)
		if node == null or not is_instance_valid(node):
			continue
		if node is BaseButton:
			(node as BaseButton).disabled = bool(_locked_state[id])
		elif node is LineEdit:
			(node as LineEdit).editable = bool(_locked_state[id])
		elif node is TextEdit:
			(node as TextEdit).editable = bool(_locked_state[id])
		elif node is SpinBox:
			(node as SpinBox).editable = bool(_locked_state[id])
	_locked_state.clear()


func _on_fork_pressed() -> void:
	if _campaign == null or not _read_only:
		return
	var base_name := CommunityLibrary.strip_version_suffix(_campaign.campaign_name)
	var forked := CampaignIO.fork(_folder, base_name if base_name != "" else "campaign")
	if forked == "":
		_say("The campaign could not be forked.")
		return
	_refresh_open_list()
	_load_folder(forked)
	_status_label.text = "Forked into your draft '%s'" % forked


func _save_if_dirty() -> void:
	if _dirty:
		_save()


## Plays the campaign being edited in the campaign player, on a "Playtest" save game (from the start, or where the last playtest stopped).
## What is saved is what is played; the player has cheat buttons for drafts and a "Back to editor" button.
func _start_playtest(fresh: bool) -> void:
	if _campaign == null:
		return
	_save_if_dirty()
	GameState.campaign_playtest = _folder
	GameState.campaign_playtest_fresh = fresh
	GameState.campaign_from_editor = true
	get_tree().change_scene_to_file(PLAYER_SCENE)


func _on_back_pressed() -> void:
	_save_if_dirty()
	get_tree().change_scene_to_file(MENU_SCENE)


func _mark_dirty() -> void:
	if _read_only:
		return
	_dirty = true
	_status_label.text = "Unsaved changes"
	_record_edit()
	_update_problems()


func _record_edit() -> void:
	if _campaign == null or _baseline == null:
		return
	var now := Time.get_ticks_msec()
	if now - _last_edit_msec > UNDO_MELD_MSEC:
		_undo_stack.append(_baseline)
		if _undo_stack.size() > MAX_UNDO:
			_undo_stack.pop_front()
	_baseline = _campaign.duplicate(true)
	_redo_stack.clear()
	_last_edit_msec = now
	_update_edit_menu()


func _on_edit_action(id: int) -> void:
	match id:
		EditAction.UNDO:
			_step_history(_undo_stack, _redo_stack)
		EditAction.REDO:
			_step_history(_redo_stack, _undo_stack)


## Swaps the campaign for the newest snapshot of `from`; the current state goes onto `to`.
func _step_history(from: Array[Campaign], to: Array[Campaign]) -> void:
	if _campaign == null or from.is_empty():
		return
	var chapter_id := _selected.id if _selected != null else ""
	var place_id := _selected_place.id if _selected_place != null else ""
	var quest_id := _selected_quest.id if _selected_quest != null else ""
	to.append(_baseline)
	_campaign = from.pop_back()
	_baseline = _campaign.duplicate(true)
	_last_edit_msec = 0
	_act_index = clampi(_act_index, 0, _campaign.acts.size() - 1) if not _campaign.acts.is_empty() else -1
	var act := _current_act()
	_selected = act.find_chapter(chapter_id) if act != null and chapter_id != "" else null
	_selected_place = act.find_place(place_id) if act != null and place_id != "" else null
	_selected_quest = _campaign.find_side_quest(quest_id) if quest_id != "" else null
	_dirty = true
	_status_label.text = "Unsaved changes"
	if _story_window != null:
		_story_window.hide()  # it points at the chapter of the campaign that was swapped out
	if _manuscript_window != null:
		_manuscript_window.hide()  # and this one at the campaign that was swapped out
	_update_edit_menu()
	if not _campaign.offered_languages().has(LText.edit_language):
		_use_language(_campaign.default_language)
	_refresh_all()
	_translation_window.refresh()


# ---------------------------------------------------------------- languages

## From now on the texts are read, shown and written in `language` (LText is static; the player started from here also uses it).
func _use_language(language: String) -> void:
	LText.use_for_editing(language, _campaign.default_language)
	GameState.editor_language = language


func _on_language_selected(language: String) -> void:
	if _campaign == null:
		return
	_use_language(language)
	_refresh_all()


func _update_language_bar() -> void:
	if _campaign == null:
		return
	var codes := TextWalker.content_languages(_campaign, TextWalker.collect(_campaign))
	_language_bar.show_languages(codes, LText.edit_language, _campaign.default_language)


## What the languages dialog and the translation window do to the campaign: one undo step, then everything is shown again.
func _commit_language_change(_label_text: String, mutate: Callable) -> void:
	if _read_only or _campaign == null:
		return
	mutate.call()
	_mark_dirty()
	_refresh_all()


func _open_languages_dialog() -> void:
	_languages_dialog.read_only = _read_only
	_languages_dialog.open()


func _open_translation_window() -> void:
	_translation_window.read_only = _read_only
	_translation_window.open(LText.edit_language)


func _update_edit_menu() -> void:
	_edit_menu.set_item_disabled(_edit_menu.get_item_index(EditAction.UNDO), _undo_stack.is_empty())
	_edit_menu.set_item_disabled(_edit_menu.get_item_index(EditAction.REDO), _redo_stack.is_empty())


# ---------------------------------------------------------------- acts

func _current_act() -> CampaignAct:
	if _campaign == null or _act_index < 0 or _act_index >= _campaign.acts.size():
		return null
	return _campaign.acts[_act_index]


func _on_add_act_pressed() -> void:
	if _campaign == null:
		return
	var act := CampaignAct.new()
	act.act_name = "Act %d" % (_campaign.acts.size() + 1)
	_campaign.acts.append(act)
	_act_index = _campaign.acts.size() - 1
	_selected = null
	_mark_dirty()
	_refresh_all()


func _on_remove_act_pressed() -> void:
	var act := _current_act()
	if act == null:
		return
	_confirm("Remove the act '%s' with its %d chapter(s) and places?" % [act.act_name, act.chapters.size()], _remove_current_act)


func _remove_current_act() -> void:
	if _current_act() == null:
		return
	_campaign.acts.remove_at(_act_index)
	_act_index = mini(_act_index, _campaign.acts.size() - 1)
	_selected = null
	_mark_dirty()
	_refresh_all()


func _move_act(delta: int) -> void:
	var other := _act_index + delta
	if _current_act() == null or other < 0 or other >= _campaign.acts.size():
		return
	var moved := _campaign.acts[_act_index]
	_campaign.acts[_act_index] = _campaign.acts[other]
	_campaign.acts[other] = moved
	_act_index = other
	_mark_dirty()
	_refresh_all()


func _on_image_selected(path: String) -> void:
	var act := _current_act()
	if act == null:
		return
	var file := CampaignIO.import_map_image(_folder, path, _act_index + 1)
	if file == "":
		_say("Could not copy the image into the campaign.")
		return
	act.map_image = file
	_mark_dirty()
	_refresh_act()


func _on_cover_selected(path: String) -> void:
	if _campaign == null:
		return
	var file := CampaignIO.import_cover_image(_folder, path)
	if file == "":
		_say("Could not read that image.")
		return
	_campaign.cover_image = file
	_mark_dirty()
	_refresh_all()


func _on_clear_cover_pressed() -> void:
	if _campaign == null:
		return
	_campaign.cover_image = ""
	_mark_dirty()
	_refresh_all()


func _on_clear_map_pressed() -> void:
	var act := _current_act()
	if act == null:
		return
	act.map_image = ""
	_mark_dirty()
	_refresh_act()


# ---------------------------------------------------------------- chapters

func _on_add_chapter_pressed() -> void:
	var act := _current_act()
	if act == null:
		return
	var chapter := CampaignChapter.new()
	chapter.id = _campaign.new_chapter_id()
	chapter.title = "Chapter %d" % (act.chapters.size() + 1)
	# A slightly different spot each time so new pins don't pile up on one another.
	chapter.map_position = Vector2(0.15 + 0.1 * (act.chapters.size() % 8), 0.2 + 0.08 * (act.chapters.size() % 8))
	act.chapters.append(chapter)
	if act.start_chapter_id == "":
		act.start_chapter_id = chapter.id
	_selected = chapter
	_selected_place = null
	_selected_quest = null
	_tabs.current_tab = TAB_SELECTION
	_mark_dirty()
	_refresh_act()


func _on_map_chapter_selected(chapter_id: String) -> void:
	var act := _current_act()
	if act == null:
		return
	_selected = act.find_chapter(chapter_id)
	_selected_place = null
	_selected_quest = null
	_tabs.current_tab = TAB_SELECTION
	_rebuild_chapter_panel()


func _confirm(text: String, action: Callable) -> void:
	_confirm_action = action
	_confirm_dialog.dialog_text = text
	_confirm_dialog.popup_centered()


func _on_delete_chapter_pressed(chapter: CampaignChapter) -> void:
	_confirm("Delete the chapter '%s'?
Links to it are removed too." % chapter.title, func(): _delete_chapter(chapter))


func _delete_chapter(chapter: CampaignChapter) -> void:
	var act := _current_act()
	if act == null:
		return
	act.chapters.erase(chapter)
	for other in act.chapters:
		for link in other.links.duplicate():
			if link.target_id == chapter.id:
				other.links.erase(link)
	if act.start_chapter_id == chapter.id:
		act.start_chapter_id = ""
	for place in act.places:
		if place.unlocked_by_chapter == chapter.id:
			place.unlocked_by_chapter = ""
		if place.closes_after_chapter == chapter.id:
			place.closes_after_chapter = ""
		if place.reopens_after_chapter == chapter.id:
			place.reopens_after_chapter = ""
	for quest in _campaign.side_quests:
		quest.chapter_ids.erase(chapter.id)
	_selected = null
	_mark_dirty()
	_refresh_act()


## A mission can be opened in the mission editor when this campaign is a draft and the file is really in the campaign folder.
func _can_edit_mission(file: String) -> bool:
	return not _read_only and _folder != "" and file != "" and FileAccess.file_exists("%s/%s" % [CampaignIO.folder_path(_folder), file])


## The "Edit…" button next to a mission picker: `get_file` returns the picker's current file name when it is pressed.
func _edit_mission_button(get_file: Callable) -> Button:
	var button := _button("Edit…", func(): _edit_mission(str(get_file.call())))
	button.tooltip_text = "Open this mission in the mission editor. Back there returns to the campaign editor."
	button.disabled = not _can_edit_mission(str(get_file.call()))
	return button


func _edit_mission(file: String) -> void:
	if not _can_edit_mission(file):
		return
	_save_if_dirty()
	GameState.edit_mission_path = "%s/%s" % [CampaignIO.folder_path(_folder), file]
	GameState.edit_mission_return_folder = _folder
	get_tree().change_scene_to_file(GameState.CREATOR_SCENE)


func _on_mission_file_selected(path: String) -> void:
	if _selected == null and _selected_quest == null:
		return
	var file := CampaignIO.import_mission(_folder, path)
	if file == "":
		_say("Could not copy the mission into the campaign.")
		return
	if _selected_quest != null:
		_selected_quest.mission_file = file
	else:
		_selected.mission_file = file
	_mark_dirty()
	_rebuild_chapter_panel()


# ---------------------------------------------------------------- side quests

## The side quests shown on `act`'s map: the ones linked to one of its chapters, plus the ones not linked
## yet (so a new one can be placed and linked).
func _no_quests() -> Array[CampaignSideQuest]:
	return []


func _quests_on_act(act: CampaignAct) -> Array[CampaignSideQuest]:
	var shown: Array[CampaignSideQuest] = []
	for quest in _campaign.side_quests:
		var on_act := quest.chapter_ids.is_empty()
		for chapter_id in quest.chapter_ids:
			if act.find_chapter(chapter_id) != null:
				on_act = true
		if on_act:
			shown.append(quest)
	return shown


func _on_add_side_quest_pressed() -> void:
	var act := _current_act()
	if act == null:
		return
	var quest := CampaignSideQuest.new()
	quest.id = _campaign.new_side_quest_id()
	quest.title = "Side quest %d" % (_campaign.side_quests.size() + 1)
	quest.map_position = Vector2(0.5 + 0.06 * (_campaign.side_quests.size() % 6), 0.15 + 0.07 * (_campaign.side_quests.size() % 6))
	if _selected != null:
		quest.chapter_ids.append(_selected.id)  # offered at the chapter that is selected right now
	_campaign.side_quests.append(quest)
	_selected = null
	_selected_place = null
	_selected_quest = quest
	_tabs.current_tab = TAB_SELECTION
	_mark_dirty()
	_refresh_act()


func _on_map_side_quest_selected(quest_id: String) -> void:
	_selected = null
	_selected_place = null
	_selected_quest = _campaign.find_side_quest(quest_id)
	_tabs.current_tab = TAB_SELECTION
	_rebuild_chapter_panel()


## Rows linking a variable of the mission (listed by reading the mission file, so no typing) with a campaign
## variable of the same type. `from_mission` true = "take over from the mission" (mission_outputs: mission
## variable -> a writable campaign variable, copied when the mission ends); false = "give to the mission"
## (mission_inputs: any campaign variable -> a mission variable, preset when the mission starts).
## Lets an EffectEditor's pickers create campaign variables in place ("+ New variable…").
func _bind_variable_editor(editor: EffectEditor) -> void:
	editor.campaign_mode = true
	editor.campaign_target = _campaign.variables
	editor.variables_changed = _rebuild_chapter_panel


func _build_mapping_section(heading: String, maps: Array[MissionVariableMap], mission_file: String, from_mission: bool) -> void:
	_chapter_panel.add_child(_sub_heading(heading))
	var declared := CampaignIO.mission_variables(_folder, mission_file)
	var campaign_side := _campaign.writable_variables() if from_mission else _campaign.all_variables()
	var left_list := declared if from_mission else campaign_side
	var right_list := campaign_side if from_mission else declared
	var left_property := "mission_variable" if from_mission else "campaign_variable"
	var right_property := "campaign_variable" if from_mission else "mission_variable"
	for link in maps:
		var row := HBoxContainer.new()
		var left_option := OptionButton.new()
		var left_index := -1
		var left_type := -1
		for i in left_list.size():
			left_option.add_item(left_list[i].name)
			if left_list[i].name == link.get(left_property):
				left_index = i
				left_type = left_list[i].type
		if not from_mission:
			left_option.add_item(EffectEditor.NEW_VARIABLE_ENTRY)  # the left side is the campaign's
		left_option.select(left_index)
		left_option.item_selected.connect(func(index: int):
			if index >= left_list.size():
				left_option.select(left_index)
				_bind_variable_editor(_effect_editor)
				_effect_editor.campaign_variables = _campaign.writable_variables()
				_effect_editor.ask_new_variable(-1, func(created: String):
					link.set(left_property, created)
					_mark_dirty()
					_rebuild_chapter_panel()
				)
				return
			link.set(left_property, left_list[index].name)
			_mark_dirty()
			_rebuild_chapter_panel()
		)
		row.add_child(left_option)
		row.add_child(_label("→"))
		var right_option := OptionButton.new()
		var candidates: Array[MissionVariable] = []
		for variable in right_list:
			if left_type == -1 or variable.type == left_type:
				candidates.append(variable)
				right_option.add_item(variable.name)
		var right_index := -1
		for i in candidates.size():
			if candidates[i].name == link.get(right_property):
				right_index = i
		if from_mission:
			right_option.add_item(EffectEditor.NEW_VARIABLE_ENTRY)  # the right side is the campaign's
		right_option.select(right_index)
		right_option.item_selected.connect(func(index: int):
			if index >= candidates.size():
				right_option.select(right_index)
				_bind_variable_editor(_effect_editor)
				_effect_editor.campaign_variables = _campaign.writable_variables()
				_effect_editor.ask_new_variable(left_type, func(created: String):  # same type as the mission variable
					link.set(right_property, created)
					_mark_dirty()
					_rebuild_chapter_panel()
				)
				return
			link.set(right_property, candidates[index].name)
			_mark_dirty()
		)
		row.add_child(right_option)
		row.add_child(_button("×", func():
			maps.erase(link)
			_mark_dirty()
			_rebuild_chapter_panel()
		))
		_chapter_panel.add_child(row)
	var add := _button("Add", func():
		maps.append(MissionVariableMap.new())
		_mark_dirty()
		_rebuild_chapter_panel()
	)
	add.disabled = declared.is_empty()
	add.tooltip_text = "The mission declares no variables yet (Variables… in the mission editor)." if declared.is_empty() else ""
	_chapter_panel.add_child(add)


## A list of effects (set a variable / do math on it) the campaign applies when a chapter or side quest is
## won or lost, in the panel on the right.
## Condition rows over the campaign's variables, with an "Add condition" button, appended to `parent` (the chapter panel by default).
func _build_conditions_section(heading: String, conditions: Array[Condition], parent: Container = null, rebuild: Callable = Callable()) -> void:
	var into: Container = parent if parent != null else _chapter_panel
	var changed: Callable = rebuild if rebuild.is_valid() else _rebuild_chapter_panel
	if heading != "":
		into.add_child(HSeparator.new())
		into.add_child(_label(heading))
	_bind_variable_editor(_condition_editor)
	_condition_editor.variables_changed = changed
	_condition_editor.campaign_variables = _campaign.all_variables()
	for condition in conditions:
		into.add_child(_condition_editor.build_condition_row(conditions, condition, changed))
	into.add_child(_button("Add condition", func():
		var created := Condition.new()
		created.variable_name = Campaign.BUILTIN_VARIABLES[0]
		created.operator = Condition.Operator.GREATER_EQUAL
		created.value = 0
		conditions.append(created)
		_mark_dirty()
		changed.call()
	))


func _build_effects_section(heading: String, effects: Array[Effect], parent: Container = null, rebuild: Callable = Callable()) -> void:
	var into: Container = parent if parent != null else _chapter_panel
	var changed: Callable = rebuild if rebuild.is_valid() else _rebuild_chapter_panel
	if heading != "":
		into.add_child(_sub_heading(heading))
	_bind_variable_editor(_effect_editor)
	_effect_editor.variables_changed = changed
	_effect_editor.campaign_variables = _campaign.writable_variables()
	for effect in effects:
		into.add_child(_effect_editor.build_effect_row(effects, effect, changed))
	into.add_child(_effect_editor.with_clipboard(_button("Add effect", func():
		var created := Effect.new()
		created.type = Effect.Type.SET_VARIABLE
		created.variable_name = _campaign.writable_variables()[0].name
		created.value = 0
		effects.append(created)
		_mark_dirty()
		changed.call()
	), effects, changed))


func _confirm_to_side_quest(chapter: CampaignChapter) -> void:
	_confirm("Turn the chapter '%s' into a side quest?
Its links and the links to it are removed, it is no longer the start or finale, and it is offered at no chapter yet (choose them in its panel). Mission, stories, rewards and effects are kept." % chapter.title,
		func():
			var act := _current_act()
			if act == null:
				return
			var quest := CampaignQuestConvert.to_side_quest(_campaign, act, chapter)
			if quest == null:
				return
			_selected = null
			_selected_place = null
			_selected_quest = quest
			_tabs.current_tab = TAB_SELECTION
			_mark_dirty()
			_refresh_act())


func _confirm_to_chapter(quest: CampaignSideQuest) -> void:
	var act := _current_act()
	if act == null:
		return
	_confirm("Turn the side quest '%s' into a main quest chapter of '%s'?
The chapters it is offered at and its conditions are cleared, and it has no links yet (add them in its panel). Mission, stories, rewards and effects are kept." % [quest.title, act.act_name],
		func():
			var chapter := CampaignQuestConvert.to_chapter(_campaign, act, quest)
			if chapter == null:
				return
			_selected = chapter
			_selected_place = null
			_selected_quest = null
			_tabs.current_tab = TAB_SELECTION
			_mark_dirty()
			_refresh_act())


func _delete_side_quest(quest: CampaignSideQuest) -> void:
	_campaign.side_quests.erase(quest)
	_selected_quest = null
	_mark_dirty()
	_refresh_act()


## The right-hand panel for a selected side quest: its mission, rewards, stories, the chapters it is offered
## at and the conditions that have to hold.
func _build_side_quest_panel(quest: CampaignSideQuest) -> void:
	_map_view.selected_id = quest.id
	_map_view.queue_redraw()
	_section(_chapter_panel, "Mission")
	_chapter_panel.add_child(_label("Side quest title:"))
	var title_edit := LineEdit.new()
	title_edit.text = quest.title
	title_edit.text_changed.connect(func(text: String):
		quest.title = text
		_mark_dirty()
	)
	_chapter_panel.add_child(title_edit)

	_chapter_panel.add_child(_label("Mission file:"))
	var mission_row := HBoxContainer.new()
	_chapter_panel.add_child(mission_row)
	var files := CampaignIO.mission_files(_folder)
	var mission_option := OptionButton.new()
	mission_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mission_option.add_item("(none)")
	for file in files:
		mission_option.add_item(file)
	if quest.mission_file != "" and not files.has(quest.mission_file):
		mission_option.add_item("%s (missing)" % quest.mission_file)
		mission_option.select(mission_option.item_count - 1)
	else:
		mission_option.select(files.find(quest.mission_file) + 1 if quest.mission_file != "" else 0)
	var edit_button := _edit_mission_button(func(): return quest.mission_file)
	mission_option.item_selected.connect(func(index: int):
		quest.mission_file = files[index - 1] if index >= 1 and index <= files.size() else quest.mission_file if index > files.size() else ""
		edit_button.disabled = not _can_edit_mission(quest.mission_file)
		_mark_dirty()
	)
	mission_row.add_child(mission_option)
	mission_row.add_child(_button("Add mission…", func():
		_mission_dialog.current_dir = "user://missions"
		_mission_dialog.popup_centered_ratio(0.6)
	))
	mission_row.add_child(edit_button)

	_section(_chapter_panel, "Variables")
	_build_mapping_section("Give to the mission when it starts:", quest.mission_inputs, quest.mission_file, false)
	_build_mapping_section("Take over from the mission when it ends:", quest.mission_outputs, quest.mission_file, true)

	_section(_chapter_panel, "Offered")
	_chapter_panel.add_child(_sub_heading("While the party is at one of these chapters:"))
	for act in _campaign.acts:
		for chapter in act.chapters:
			var check := CheckBox.new()
			check.text = "%s - %s" % [act.act_name, chapter.title]
			check.button_pressed = quest.chapter_ids.has(chapter.id)
			check.toggled.connect(func(on: bool):
				if on and not quest.chapter_ids.has(chapter.id):
					quest.chapter_ids.append(chapter.id)
				elif not on:
					quest.chapter_ids.erase(chapter.id)
				_mark_dirty()
				_map_view.side_quests = _quests_on_act(_current_act()) if _current_act() != null else _no_quests()
				_map_view.queue_redraw()
			)
			_chapter_panel.add_child(check)
	_build_conditions_section("Only offered when:", quest.conditions)
	var warn_check := CheckBox.new()
	warn_check.text = "Warn the player when it is about to disappear"
	warn_check.tooltip_text = "Shows a red ENDING tag on the map and a line in the quest's panel when winning the chapter it is offered at would take it away."
	warn_check.button_pressed = quest.warn_when_ending
	warn_check.toggled.connect(func(on: bool):
		quest.warn_when_ending = on
		_mark_dirty()
	)
	_chapter_panel.add_child(warn_check)

	_section(_chapter_panel, "Before mission")
	_chapter_panel.add_child(_sub_heading("Story:"))
	var before_edit := _text_edit(80, _story_context(quest.title, "Side quest", func(): return quest.story_before, func(): return quest.story_after))
	before_edit.text = quest.story_before
	before_edit.text_changed.connect(func():
		quest.story_before = before_edit.text
		_mark_dirty()
	)
	_chapter_panel.add_child(before_edit)

	_section(_chapter_panel, "After mission")
	_chapter_panel.add_child(_sub_heading("Story:"))
	var after_edit := _text_edit(80, _story_context(quest.title, "Side quest", func(): return quest.story_before, func(): return quest.story_after))
	after_edit.text = quest.story_after
	after_edit.text_changed.connect(func():
		quest.story_after = after_edit.text
		_mark_dirty()
	)
	_chapter_panel.add_child(after_edit)
	_build_effects_section("When won, set:", quest.win_effects)
	_build_effects_section("When lost, set:", quest.lose_effects)
	_chapter_panel.add_child(_sub_heading("Loot (when won):"))
	var reward_row := HBoxContainer.new()
	_chapter_panel.add_child(reward_row)
	reward_row.add_child(_label("XP:"))
	reward_row.add_child(_reward_spin(quest.reward_xp, func(value: int): quest.reward_xp = value))
	_chapter_panel.add_child(_reward_loot_row(quest))
	_build_skill_reward_rows(quest)

	_chapter_panel.add_child(HSeparator.new())
	var to_main := _button("Turn into a main quest chapter…", func(): _confirm_to_chapter(quest))
	to_main.tooltip_text = "Becomes a chapter of the act shown on the map, without links. Its mission, stories, rewards and effects are kept; the chapters it is offered at and its conditions are cleared."
	to_main.disabled = _current_act() == null
	_chapter_panel.add_child(to_main)
	_chapter_panel.add_child(_button("Delete side quest", func(): _delete_side_quest(quest)))


# ---------------------------------------------------------------- places

func _selected_id() -> String:
	if _selected_quest != null:
		return _selected_quest.id
	if _selected_place != null:
		return _selected_place.id
	return _selected.id if _selected != null else ""


func _on_add_place_pressed() -> void:
	var act := _current_act()
	if act == null:
		return
	var place := CampaignPlace.new()
	place.id = _campaign.new_place_id()
	place.title = "Place %d" % (act.places.size() + 1)
	place.kind = CampaignPlace.Kind.MARKET  # new places start as a market (the saved default stays Offers for older campaigns)
	place.map_position = Vector2(0.8 - 0.08 * (act.places.size() % 6), 0.8 - 0.06 * (act.places.size() % 6))
	act.places.append(place)
	_selected_place = place
	_selected = null
	_tabs.current_tab = TAB_SELECTION
	_mark_dirty()
	_refresh_act()


func _on_map_place_selected(place_id: String) -> void:
	var act := _current_act()
	if act == null:
		return
	_selected_place = act.find_place(place_id)
	_selected = null
	_tabs.current_tab = TAB_SELECTION
	_rebuild_chapter_panel()


func _delete_place(place: CampaignPlace) -> void:
	var act := _current_act()
	if act == null:
		return
	act.places.erase(place)
	_selected_place = null
	_selected_quest = null
	_mark_dirty()
	_refresh_act()


## The right-hand panel for a selected place: its name, description, which chapter unlocks it and
## its offers (cost in gold/materials, the attachment it gives, once-only or not).
func _build_place_panel(act: CampaignAct, place: CampaignPlace) -> void:
	_map_view.selected_id = place.id
	_map_view.queue_redraw()
	_chapter_panel.add_child(_label("Place name:"))
	var title_edit := LineEdit.new()
	title_edit.text = place.title
	title_edit.text_changed.connect(func(text: String):
		place.title = text
		_mark_dirty()
	)
	_chapter_panel.add_child(title_edit)
	_chapter_panel.add_child(_label("Description:"))
	var description_edit := _text_edit(60, _plain_context(func(): return "Writing: the description of the place \"%s\" on the map (what the players see when they visit it)." % place.title))
	description_edit.text = place.description
	description_edit.text_changed.connect(func():
		place.description = description_edit.text
		_mark_dirty()
	)
	_chapter_panel.add_child(description_edit)

	_chapter_panel.add_child(_label("Opens when this chapter is won:"))
	var unlock_option := OptionButton.new()
	unlock_option.add_item("(from the start of the act)")
	var unlock_index := 0
	for i in act.chapters.size():
		unlock_option.add_item(act.chapters[i].title)
		if act.chapters[i].id == place.unlocked_by_chapter:
			unlock_index = i + 1
	unlock_option.select(unlock_index)
	unlock_option.item_selected.connect(func(index: int):
		place.unlocked_by_chapter = act.chapters[index - 1].id if index >= 1 else ""
		_mark_dirty()
	)
	_chapter_panel.add_child(unlock_option)

	_chapter_panel.add_child(_label("Closes when this chapter is won:"))
	var closes_option := OptionButton.new()
	closes_option.add_item("(stays open)")
	var closes_index := 0
	for i in act.chapters.size():
		closes_option.add_item(act.chapters[i].title)
		if act.chapters[i].id == place.closes_after_chapter:
			closes_index = i + 1
	closes_option.select(closes_index)
	closes_option.item_selected.connect(func(index: int):
		place.closes_after_chapter = act.chapters[index - 1].id if index >= 1 else ""
		_mark_dirty()
	)
	_chapter_panel.add_child(closes_option)

	_chapter_panel.add_child(_label("Opens again when this chapter is won (stock is kept):"))
	var reopens_option := OptionButton.new()
	reopens_option.add_item("(stays closed)")
	var reopens_index := 0
	for i in act.chapters.size():
		reopens_option.add_item(act.chapters[i].title)
		if act.chapters[i].id == place.reopens_after_chapter:
			reopens_index = i + 1
	reopens_option.select(reopens_index)
	reopens_option.item_selected.connect(func(index: int):
		place.reopens_after_chapter = act.chapters[index - 1].id if index >= 1 else ""
		_mark_dirty()
	)
	_chapter_panel.add_child(reopens_option)

	_chapter_panel.add_child(_label("This place is:"))
	var kind_option := OptionButton.new()
	# Market first (the usual choice); the item ids are the saved enum values, so the order here is free to change.
	kind_option.add_item("Market (buy and sell materials)", CampaignPlace.Kind.MARKET)
	kind_option.add_item("Recipe shop (rotating recipes)", CampaignPlace.Kind.RECIPE_SHOP)
	kind_option.add_item("Smithy (forge from recipes)", CampaignPlace.Kind.SMITHY)
	kind_option.add_item("Alchemist (brew potions from recipes)", CampaignPlace.Kind.ALCHEMIST)
	kind_option.add_item("Offers (authored)", CampaignPlace.Kind.OFFERS)
	kind_option.select(kind_option.get_item_index(place.kind))
	kind_option.item_selected.connect(func(index: int):
		var new_kind := kind_option.get_item_id(index) as CampaignPlace.Kind
		if new_kind == place.kind:
			return
		# Changing the type removes what only the old type uses (authored offers / hand-listed recipes) - asked first when there is any.
		var count := place.offers.size() + place.listed_recipes.size()
		if count == 0:
			_change_place_kind(place, new_kind)
		else:
			kind_option.select(kind_option.get_item_index(place.kind))
			_confirm("Change this place's type? Its %d offer(s) / listed recipe(s) will be deleted." % count, func(): _change_place_kind(place, new_kind))
	)
	_chapter_panel.add_child(kind_option)

	_chapter_panel.add_child(HSeparator.new())
	match place.kind:
		CampaignPlace.Kind.MARKET:
			_chapter_panel.add_child(_wrapped_label("Players buy any material here at its full gold value and sell materials at the campaign's sell percentage (General tab)."))
		CampaignPlace.Kind.SMITHY:
			_chapter_panel.add_child(_wrapped_label("Players forge the items of recipes they own from materials. Recipes are sold in a recipe shop."))
		CampaignPlace.Kind.ALCHEMIST:
			_chapter_panel.add_child(_wrapped_label("Players brew consumables (potions) from recipes they own and materials, as often as they like. Potion recipes are sold in a recipe shop or found as loot. Crafted potions are never used up: they are available again in every mission."))
		CampaignPlace.Kind.RECIPE_SHOP:
			_build_recipe_shop_settings(act, place)
		_:
			_chapter_panel.add_child(_label("Offers:"))
			var attachment_ids: Array[String] = []
			for attachment in AttachmentCatalog.all():
				attachment_ids.append(attachment.part_id)
			for offer in place.offers:
				_chapter_panel.add_child(_build_offer_block(place, offer, attachment_ids))
			_chapter_panel.add_child(_button("Add offer", func():
				var created := CampaignOffer.new()
				created.id = _campaign.new_offer_id()
				place.offers.append(created)
				_mark_dirty()
				_rebuild_chapter_panel()
			))
	_chapter_panel.add_child(HSeparator.new())
	_chapter_panel.add_child(_button("Delete place", func(): _delete_place(place)))


func _change_place_kind(place: CampaignPlace, new_kind: CampaignPlace.Kind) -> void:
	place.kind = new_kind
	place.offers.clear()
	place.listed_recipes.clear()
	_mark_dirty()
	_rebuild_chapter_panel()


func _wrapped_label(text: String) -> Label:
	var label := _label(text)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


## The settings of a recipe shop: the rotating stock (size, how long a recipe is guaranteed to stay, whether the game's own
## tier range is) and the recipes put in by hand (always on sale, or after a chapter is won).
func _build_recipe_shop_settings(act: CampaignAct, place: CampaignPlace) -> void:
	if not RecipeData.available():
		_chapter_panel.add_child(_wrapped_label("No recipe data found - import the game's data first (Game assets in the main menu). The shop will be empty until then."))
	_chapter_panel.add_child(_wrapped_label("Recipes rotate each time the party wins a chapter or a side quest."))
	var size_row := HBoxContainer.new()
	_chapter_panel.add_child(size_row)
	size_row.add_child(_label("Stock size:"))
	size_row.add_child(_reward_spin(place.stock_size, func(value: int): place.stock_size = value))
	size_row.add_child(_label("Stays at least:"))
	var stay_spin := _reward_spin(place.min_stay, func(value: int): place.min_stay = maxi(value, 1))
	stay_spin.tooltip_text = "How many rotation steps (won chapters / side quests) a recipe is guaranteed to stay."
	size_row.add_child(stay_spin)
	var highest := RecipeData.highest_tier()
	while place.tier_weights.size() < highest:
		place.tier_weights.append(0)
	var tier_title := _label("Chance per tier (relative, 0 = never):")
	tier_title.tooltip_text = "How likely a recipe of each tier is to be in the stock. Tier 1 is the cheapest, most common recipes (the game's 4 XP gate), tier 2 the 5 XP gate, and so on. The numbers are relative: 50 / 30 / 15 / 4 / 1 means half of the stock is tier 1 and a tier 5 recipe only turns up now and then. Story-only recipes never appear by themselves - list them by hand below."
	_chapter_panel.add_child(tier_title)
	var tier_row := HFlowContainer.new()
	_chapter_panel.add_child(tier_row)
	for tier in range(1, highest + 1):
		tier_row.add_child(_label("Tier %d:" % tier))
		tier_row.add_child(_reward_spin(place.tier_weights[tier - 1], func(value: int): place.tier_weights[tier - 1] = value))
	_chapter_panel.add_child(_label("Recipes put in by hand:"))
	var recipe_ids: Array[String] = []
	var recipe_labels: Array[String] = []
	var order: Array[Dictionary] = RecipeData.all().duplicate()
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return RecipeData.label(a) < RecipeData.label(b))
	for recipe in order:
		recipe_ids.append(str(recipe["id"]))
		recipe_labels.append(RecipeData.label(recipe))
	for listed in place.listed_recipes:
		var row := HBoxContainer.new()
		_chapter_panel.add_child(row)
		var recipe_option := OptionButton.new()
		recipe_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		recipe_option.clip_text = true
		for label_text in recipe_labels:
			recipe_option.add_item(label_text)
		var recipe_index := recipe_ids.find(listed.recipe_id)
		if recipe_index >= 0:
			recipe_option.select(recipe_index)
		else:
			recipe_option.add_item("(unknown recipe)")
			recipe_option.select(recipe_option.item_count - 1)
		recipe_option.item_selected.connect(func(index: int):
			if index < recipe_ids.size():
				listed.recipe_id = recipe_ids[index]
				_mark_dirty()
		)
		row.add_child(recipe_option)
		var chapter_option := OptionButton.new()
		chapter_option.add_item("always")
		var chapter_index := 0
		for i in act.chapters.size():
			chapter_option.add_item("after: " + act.chapters[i].title)
			if act.chapters[i].id == listed.unlocked_by_chapter:
				chapter_index = i + 1
		chapter_option.select(chapter_index)
		chapter_option.item_selected.connect(func(index: int):
			listed.unlocked_by_chapter = act.chapters[index - 1].id if index >= 1 else ""
			_mark_dirty()
		)
		row.add_child(chapter_option)
		row.add_child(_button("×", func():
			place.listed_recipes.erase(listed)
			_mark_dirty()
			_rebuild_chapter_panel()
		))
	_chapter_panel.add_child(_button("Add recipe", func():
		var created := ShopListedRecipe.new()
		created.recipe_id = recipe_ids[0] if not recipe_ids.is_empty() else ""
		place.listed_recipes.append(created)
		_mark_dirty()
		_rebuild_chapter_panel()
	))


func _build_offer_block(place: CampaignPlace, offer: CampaignOffer, attachment_ids: Array[String]) -> Control:
	var panel := PanelContainer.new()
	var box := VBoxContainer.new()
	panel.add_child(box)
	var top := HBoxContainer.new()
	box.add_child(top)
	var title_edit := LineEdit.new()
	title_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_edit.text = offer.title
	title_edit.text_changed.connect(func(text: String):
		offer.title = text
		_mark_dirty()
	)
	top.add_child(title_edit)
	top.add_child(_button("×", func():
		place.offers.erase(offer)
		_mark_dirty()
		_rebuild_chapter_panel()
	))
	var description_edit := LineEdit.new()
	description_edit.placeholder_text = "Description"
	description_edit.text = offer.description
	description_edit.text_changed.connect(func(text: String):
		offer.description = text
		_mark_dirty()
	)
	box.add_child(description_edit)
	var cost_row := HBoxContainer.new()
	box.add_child(cost_row)
	cost_row.add_child(_label("Gold:"))
	cost_row.add_child(_reward_spin(offer.cost_gold, func(value: int): offer.cost_gold = value))
	box.add_child(_materials_row("Materials:", offer.cost_materials))
	var give_row := HBoxContainer.new()
	box.add_child(give_row)
	give_row.add_child(_label("Gives:"))
	var attachment_option := OptionButton.new()
	attachment_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	attachment_option.add_item("(nothing)")
	for attachment_id in attachment_ids:
		attachment_option.add_item(AttachmentCatalog.label(attachment_id))
	var attachment_index := attachment_ids.find(offer.attachment)
	if offer.attachment != "" and attachment_index < 0:
		attachment_option.add_item("%s (unknown)" % offer.attachment)
		attachment_option.select(attachment_option.item_count - 1)
	else:
		attachment_option.select(attachment_index + 1 if attachment_index >= 0 else 0)
	attachment_option.item_selected.connect(func(index: int):
		if index == 0:
			offer.attachment = ""
		elif index <= attachment_ids.size():
			offer.attachment = attachment_ids[index - 1]
		_mark_dirty()
	)
	give_row.add_child(attachment_option)
	var rune_option := OptionButton.new()
	rune_option.add_item("(no rune)")
	var rune_ids: Array[String] = []
	for rune in WeaponData.runes():
		rune_ids.append(rune.part_id)
		rune_option.add_item("Rune: " + rune.weapon_name)
	var rune_index := rune_ids.find(offer.rune)
	if offer.rune != "" and rune_index < 0:
		rune_option.add_item("%s (unknown)" % offer.rune)
		rune_option.select(rune_option.item_count - 1)
	else:
		rune_option.select(rune_index + 1 if rune_index >= 0 else 0)
	rune_option.item_selected.connect(func(index: int):
		offer.rune = rune_ids[index - 1] if index >= 1 and index <= rune_ids.size() else ""
		_mark_dirty()
	)
	give_row.add_child(rune_option)
	var weapon_row := HBoxContainer.new()
	box.add_child(weapon_row)
	weapon_row.add_child(_label("Weapon card:"))
	var weapon_option := OptionButton.new()
	weapon_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	weapon_option.add_item("(no weapon)")
	var weapon_ids: Array[String] = []
	for type_name: String in WeaponData.TYPE_TO_GAME_WEAPON:
		for weapon in WeaponData.weapons_for_type(type_name):
			weapon_ids.append(weapon.part_id)
			weapon_option.add_item("%s (%s)" % [weapon.weapon_name, type_name])
	var weapon_index := weapon_ids.find(offer.weapon)
	if offer.weapon != "" and weapon_index < 0:
		weapon_option.add_item("%s (unknown)" % offer.weapon)
		weapon_option.select(weapon_option.item_count - 1)
	else:
		weapon_option.select(weapon_index + 1 if weapon_index >= 0 else 0)
	weapon_option.item_selected.connect(func(index: int):
		offer.weapon = weapon_ids[index - 1] if index >= 1 and index <= weapon_ids.size() else ""
		_mark_dirty()
	)
	weapon_row.add_child(weapon_option)
	var upgraded_check := CheckBox.new()
	upgraded_check.text = "Upgraded (+)"
	upgraded_check.tooltip_text = "What it gives comes with its + side up (also upgrades a card the party already owns)"
	upgraded_check.button_pressed = offer.upgraded
	upgraded_check.toggled.connect(func(on: bool):
		offer.upgraded = on
		_mark_dirty()
	)
	weapon_row.add_child(upgraded_check)
	var armor_row := HBoxContainer.new()
	box.add_child(armor_row)
	armor_row.add_child(_label("Armor card:"))
	var armor_option := OptionButton.new()
	armor_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	armor_option.add_item("(no armor)")
	var armor_ids: Array[String] = []
	for armor in ArmorData.all():
		armor_ids.append(str(armor["id"]))
		armor_option.add_item(ArmorData.label(str(armor["id"])))
	var armor_index := armor_ids.find(offer.armor)
	if offer.armor != "" and armor_index < 0:
		armor_option.add_item("%s (unknown)" % offer.armor)
		armor_option.select(armor_option.item_count - 1)
	else:
		armor_option.select(armor_index + 1 if armor_index >= 0 else 0)
	armor_option.item_selected.connect(func(index: int):
		offer.armor = armor_ids[index - 1] if index >= 1 and index <= armor_ids.size() else ""
		_mark_dirty()
	)
	armor_row.add_child(armor_option)
	var trinket_row := HBoxContainer.new()
	box.add_child(trinket_row)
	trinket_row.add_child(_label("Trinket card:"))
	var trinket_option := OptionButton.new()
	trinket_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	trinket_option.add_item("(no trinket)")
	var trinket_ids: Array[String] = []
	for trinket in TrinketData.all():
		trinket_ids.append(str(trinket["id"]))
		trinket_option.add_item(TrinketData.label(str(trinket["id"])))
	var trinket_index := trinket_ids.find(offer.trinket)
	if offer.trinket != "" and trinket_index < 0:
		trinket_option.add_item("%s (unknown)" % offer.trinket)
		trinket_option.select(trinket_option.item_count - 1)
	else:
		trinket_option.select(trinket_index + 1 if trinket_index >= 0 else 0)
	trinket_option.item_selected.connect(func(index: int):
		offer.trinket = trinket_ids[index - 1] if index >= 1 and index <= trinket_ids.size() else ""
		_mark_dirty()
	)
	trinket_row.add_child(trinket_option)
	var once_check := CheckBox.new()
	once_check.text = "Only once"
	once_check.button_pressed = offer.once
	once_check.toggled.connect(func(on: bool):
		offer.once = on
		_mark_dirty()
	)
	give_row.add_child(once_check)
	return panel


# ---------------------------------------------------------------- refreshing

## A red note under the feedback link when it is not a plain https address (the players could not open it).
func _update_feedback_hint() -> void:
	var url := _campaign.feedback_url if _campaign != null else ""
	_feedback_hint.text = "" if url == "" or Campaign.valid_feedback_url(url) else "This is not a plain https:// address (max 300 characters, no spaces) - players will not be able to open it."
	_feedback_hint.visible = _feedback_hint.text != ""


func _refresh_all() -> void:
	var has_campaign := _campaign != null
	_body.visible = has_campaign
	_welcome_label.visible = not has_campaign
	_problems_button.visible = has_campaign
	_language_bar.visible = has_campaign
	_file_menu.set_item_disabled(_file_menu.get_item_index(FileAction.SAVE), not has_campaign)
	_file_menu.set_item_disabled(_file_menu.get_item_index(FileAction.EXPORT), not has_campaign)
	if not has_campaign:
		return
	_suppress = true
	_campaign_name_edit.text = _campaign.campaign_name
	_campaign_intro_edit.text = _campaign.intro
	_sell_spin.set_value_no_signal(_campaign.sell_percent)
	_feedback_edit.text = _campaign.feedback_url
	_update_feedback_hint()
	_duration_spin.set_value_no_signal(_campaign.duration_minutes)
	_update_language_bar()
	_potion_spin.set_value_no_signal(_campaign.consumables_per_player)
	_feats_spin.set_value_no_signal(_campaign.parallel_feats)
	_refresh_feat_change_ui()
	_refresh_brooch_row()
	_cover_label.text = "Book cover: %s (trimmed to 2:3)" % (_campaign.cover_image if _campaign.cover_image != "" else "none - a dummy is shown")
	_cover_preview.texture = CampaignIO.image_texture(_folder, _campaign.cover_image)
	_cover_preview.visible = _cover_preview.texture != null
	_acts_list.clear()
	for act in _campaign.acts:
		_acts_list.add_item(act.act_name)
	if _act_index >= 0:
		_acts_list.select(_act_index)
	_suppress = false
	_refresh_act()


func _refresh_act() -> void:
	var act := _current_act()
	_suppress = true
	_act_name_edit.editable = act != null
	_act_intro_edit.editable = act != null
	_act_name_edit.text = act.act_name if act != null else ""
	_act_intro_edit.text = act.intro if act != null else ""
	_start_xp_spin.editable = act != null
	_start_xp_spin.value = act.start_experience if act != null else -1
	_suppress = false
	_map_label.text = "Map: %s" % (act.map_image if act != null and act.map_image != "" else "none")
	_map_view.side_quests = _quests_on_act(act) if act != null else _no_quests()
	_map_view.show_act(act, CampaignIO.image_texture(_folder, act.map_image) if act != null else null, _selected_id())
	_rebuild_chapter_panel()
	_update_problems()


func _refresh_brooch_row() -> void:
	if _brooch_option == null or _campaign == null:
		return
	var monster := _campaign.brooch_monster
	var selected := 0
	if monster != null:
		for monster_index in MonsterDisplay.REAL_MONSTERS.size():
			if MonsterDisplay.REAL_MONSTERS[monster_index]["folder"] == monster.folder:
				selected = _brooch_option.get_item_index(monster_index)
	_brooch_option.select(selected)
	_brooch_properties.disabled = monster == null


## The "rearranging the feat list" setting: what it costs on the campaign map to change the order of a hero's feats.
func _build_feat_change_row(parent: Container) -> void:
	var row := HFlowContainer.new()
	parent.add_child(row)
	var label := _label("Rearranging a hero's feat list:")
	label.tooltip_text = "Each hero has an ordered list of feats; the first ones are worked on and the next one starts when one is completed. Changing the order (which loses the progress of an active feat pushed out of the first places) is paid ONCE per rearrangement, however many entries it moves. During a mission the list cannot be changed."
	row.add_child(label)
	_feat_change_option = OptionButton.new()
	for mode_name in ["Free", "Not allowed", "Costs gold", "Limited per hero (whole campaign)"]:
		_feat_change_option.add_item(mode_name)
	row.add_child(_feat_change_option)
	_feat_change_spin = SpinBox.new()
	_feat_change_spin.min_value = 0
	_feat_change_spin.max_value = 9999
	row.add_child(_feat_change_spin)
	_feat_change_unit = _label("")
	row.add_child(_feat_change_unit)
	_feat_change_option.item_selected.connect(func(index: int):
		if _campaign == null:
			return
		_campaign.feat_change_mode = index
		_refresh_feat_change_ui()
		_mark_dirty()
	)
	_feat_change_spin.value_changed.connect(func(value: float):
		if _campaign == null:
			return
		_campaign.feat_change_amount = int(value)
		_mark_dirty()
	)


## Shows the amount only for the modes that have one, with its unit, and the campaign's current values.
func _refresh_feat_change_ui() -> void:
	if _campaign == null or _feat_change_option == null:
		return
	var mode := clampi(_campaign.feat_change_mode, 0, _feat_change_option.item_count - 1)
	_feat_change_option.select(mode)
	_feat_change_spin.set_value_no_signal(_campaign.feat_change_amount)
	_feat_change_spin.visible = mode >= Campaign.FeatChange.GOLD
	_feat_change_unit.visible = _feat_change_spin.visible
	match mode:
		Campaign.FeatChange.GOLD:
			_feat_change_unit.text = " gold per rearrangement"
		Campaign.FeatChange.PER_HERO:
			_feat_change_unit.text = " rearrangements per hero in the campaign"
		_:
			_feat_change_unit.text = ""


func _update_problems() -> void:
	if _campaign == null:
		return
	var files := CampaignIO.mission_files(_folder)
	var lines: Array[String] = []
	for act in _campaign.acts:
		for problem in act.problems(files):
			lines.append("%s: %s" % [act.act_name, problem])
	for problem in _campaign.side_quest_problems(files):
		lines.append(problem)
	for problem in _campaign.starting_set_problems():
		lines.append(problem)
	for problem in _campaign.brooch_problems():
		lines.append(problem)
	for problem in _campaign.skill_tree_problems():
		lines.append(problem)
	for problem in CampaignIO.mission_link_problems(_campaign, _folder):
		lines.append(problem)
	for problem in CampaignIO.story_picture_problems(_campaign, _folder):
		lines.append(problem)
	for name in VariableUsage.unused(VariableUsage.for_campaign(_campaign)):
		lines.append("The campaign variable \"%s\" is not used anywhere. Remove it in Variables… (\"Remove unused\" removes all of them)." % name)
	_problem_lines = lines
	_problems_button.text = "⚠ Problems (%d)" % lines.size() if not lines.is_empty() else "No problems"
	_problems_button.add_theme_color_override("font_color", Color(1.0, 0.65, 0.4) if not lines.is_empty() else Color(0.6, 0.85, 0.6))
	if _problems_dialog.visible:
		_fill_problems_dialog()
	_map_view.queue_redraw()


func _open_problems_dialog() -> void:
	_fill_problems_dialog()
	_problems_dialog.popup_centered_clamped(Vector2i(560, 380), 0.9)


func _fill_problems_dialog() -> void:
	for child in _problems_list.get_children():
		_problems_list.remove_child(child)
		child.free()
	if _problem_lines.is_empty():
		_problems_list.add_child(_label("No problems - everything the checks look at is in order."))
		return
	for line in _problem_lines:
		var label := _wrapped_label("• " + line)
		label.custom_minimum_size.x = 480.0  # a wrapping label needs a width to start from
		label.add_theme_color_override("font_color", Color(1.0, 0.75, 0.55))
		_problems_list.add_child(label)


func _rebuild_chapter_panel() -> void:
	if _story_window != null and _story_window.visible:
		if _selected != null and _selected == _story_window.chapter and _selected.is_narrative and _selected_quest == null and _selected_place == null:
			_story_window.refresh()
		else:
			_story_window.hide()
	for child in _chapter_panel.get_children():
		_chapter_panel.remove_child(child)
		child.queue_free()
	var act := _current_act()
	if act != null and _selected_quest != null:
		_build_side_quest_panel(_selected_quest)
		return
	if act != null and _selected_place != null:
		_build_place_panel(act, _selected_place)
		return
	if act == null or _selected == null:
		_chapter_panel.add_child(_label("Select a chapter, place or side quest on the map, or add one."))
		return
	var chapter := _selected
	_map_view.selected_id = chapter.id
	_map_view.queue_redraw()

	# ---- Mission
	_section(_chapter_panel, "Mission")
	_chapter_panel.add_child(_label("Chapter title:"))
	var title_edit := LineEdit.new()
	title_edit.text = chapter.title
	title_edit.text_changed.connect(func(text: String):
		chapter.title = text
		_mark_dirty()
	)
	_chapter_panel.add_child(title_edit)

	var soon_check := CheckBox.new()
	soon_check.text = "Not released yet (coming soon)"
	soon_check.tooltip_text = "The chapter shows on the map as 'coming soon' and cannot be played. It needs no mission. Release a later version of the campaign that makes it playable - keep this chapter, so the save games of players move over to it."
	soon_check.button_pressed = chapter.coming_soon
	soon_check.toggled.connect(func(on: bool):
		chapter.coming_soon = on
		_mark_dirty()
		_rebuild_chapter_panel()
		_map_view.queue_redraw()
	)
	_chapter_panel.add_child(soon_check)
	if chapter.coming_soon:
		_chapter_panel.add_child(_label("Teaser shown to the players (text only, no dates):"))
		var teaser_edit := _text_edit(80, _plain_context(func(): return "Writing: a short teaser for the chapter \"%s\", which is announced but not playable yet. Text only: no dates, do not give away the story." % chapter.title))
		teaser_edit.text = chapter.coming_soon_text
		teaser_edit.text_changed.connect(func():
			chapter.coming_soon_text = teaser_edit.text
			_mark_dirty()
		)
		_chapter_panel.add_child(teaser_edit)
	else:
		var type_row := HBoxContainer.new()
		_chapter_panel.add_child(type_row)
		type_row.add_child(_label("Type:"))
		var type_option := OptionButton.new()
		type_option.add_item("Mission")
		type_option.add_item("Narrative (story and questions)")
		type_option.select(1 if chapter.is_narrative else 0)
		type_option.item_selected.connect(func(index: int):
			chapter.is_narrative = index == 1
			_mark_dirty()
			_rebuild_chapter_panel()
			_map_view.queue_redraw()
		)
		type_row.add_child(type_option)
		if chapter.is_narrative:
			_build_narrative_section(chapter)
		else:
			_chapter_panel.add_child(_label("Mission file:"))
			var mission_row := HBoxContainer.new()
			_chapter_panel.add_child(mission_row)
			var files := CampaignIO.mission_files(_folder)
			var mission_option := OptionButton.new()
			mission_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			mission_option.add_item("(none)")
			for file in files:
				mission_option.add_item(file)
			if chapter.mission_file != "" and not files.has(chapter.mission_file):
				mission_option.add_item("%s (missing)" % chapter.mission_file)
				mission_option.select(mission_option.item_count - 1)
			else:
				mission_option.select(files.find(chapter.mission_file) + 1 if chapter.mission_file != "" else 0)
			var edit_button := _edit_mission_button(func(): return chapter.mission_file)
			mission_option.item_selected.connect(func(index: int):
				chapter.mission_file = files[index - 1] if index >= 1 and index <= files.size() else chapter.mission_file if index > files.size() else ""
				edit_button.disabled = not _can_edit_mission(chapter.mission_file)
				_mark_dirty()
			)
			mission_row.add_child(mission_option)
			mission_row.add_child(_button("Add mission…", func():
				_mission_dialog.current_dir = "user://missions"
				_mission_dialog.popup_centered_ratio(0.6)
			))
			mission_row.add_child(edit_button)

	var start_check := CheckBox.new()
	start_check.text = "Start of the act"
	start_check.button_pressed = act.start_chapter_id == chapter.id
	start_check.toggled.connect(func(on: bool):
		if on:
			act.start_chapter_id = chapter.id
		elif act.start_chapter_id == chapter.id:
			act.start_chapter_id = ""
		_mark_dirty()
		_map_view.queue_redraw()
	)
	_chapter_panel.add_child(start_check)
	var finale_check := CheckBox.new()
	finale_check.text = "Act finale (winning it ends the act)"
	finale_check.button_pressed = chapter.is_finale
	finale_check.toggled.connect(func(on: bool):
		chapter.is_finale = on
		_mark_dirty()
		_map_view.queue_redraw()
	)
	_chapter_panel.add_child(finale_check)

	# ---- Variables (what is handed to the mission and taken back from it)
	if not chapter.is_narrative and not chapter.coming_soon:
		_section(_chapter_panel, "Variables")
		_build_mapping_section("Give to the mission when it starts:", chapter.mission_inputs, chapter.mission_file, false)
		_build_mapping_section("Take over from the mission when it ends:", chapter.mission_outputs, chapter.mission_file, true)

	# ---- Links (the arrows on the map)
	_section(_chapter_panel, "Links")
	_chapter_panel.add_child(_sub_heading("Next (no link for an outcome = play this chapter again):"))
	var others: Array[CampaignChapter] = []
	for other in act.chapters:
		if other != chapter:
			others.append(other)
	for link in chapter.links:
		_chapter_panel.add_child(_build_link_row(chapter, link, others))
	var add_link := _button("Add link", func():
		if others.is_empty():
			return
		var created := CampaignLink.new()
		created.target_id = others[0].id
		chapter.links.append(created)
		_mark_dirty()
		_rebuild_chapter_panel()
		_map_view.queue_redraw()
	)
	add_link.disabled = others.is_empty()
	_chapter_panel.add_child(add_link)
	var join_check := CheckBox.new()
	join_check.text = "Wait for all chapters that lead here"
	join_check.tooltip_text = "Playable only once every chapter linking to it is won (fan-out, then join). Don't use it after exclusive branches."
	join_check.button_pressed = chapter.wait_for_all
	join_check.toggled.connect(func(on: bool):
		chapter.wait_for_all = on
		_mark_dirty()
		_map_view.queue_redraw()
	)
	# Only meaningful where several arrows meet (a ticked box always stays visible so it can be unticked).
	if chapter.wait_for_all or act.predecessors(chapter.id).size() >= 2:
		_chapter_panel.add_child(join_check)
	var choice_check := CheckBox.new()
	choice_check.text = "Its links are a choice (only one can be played)"
	choice_check.tooltip_text = "Once the party has won one of the chapters this one links to, the others close for good."
	choice_check.button_pressed = chapter.exclusive_links
	choice_check.toggled.connect(func(on: bool):
		chapter.exclusive_links = on
		_mark_dirty()
		_map_view.queue_redraw()
	)
	if chapter.exclusive_links or chapter.links.size() >= 2:
		_chapter_panel.add_child(choice_check)

	# ---- Before mission
	_section(_chapter_panel, "Before mission")
	_chapter_panel.add_child(_sub_heading("Story:"))
	var before_edit := _text_edit(80, _story_context(chapter.title, "Chapter", func(): return chapter.story_before, func(): return chapter.story_after))
	before_edit.text = chapter.story_before
	before_edit.text_changed.connect(func():
		chapter.story_before = before_edit.text
		_mark_dirty()
	)
	_chapter_panel.add_child(before_edit)

	# ---- After mission
	_section(_chapter_panel, "After mission")
	_chapter_panel.add_child(_sub_heading("Story:"))
	var after_edit := _text_edit(80, _story_context(chapter.title, "Chapter", func(): return chapter.story_before, func(): return chapter.story_after))
	after_edit.text = chapter.story_after
	after_edit.text_changed.connect(func():
		chapter.story_after = after_edit.text
		_mark_dirty()
	)
	_chapter_panel.add_child(after_edit)
	_build_effects_section("When won, set:", chapter.win_effects)
	if not chapter.is_narrative:
		_build_effects_section("When lost, set:", chapter.lose_effects)
	_chapter_panel.add_child(_sub_heading("Loot (when won):"))
	var reward_row := HBoxContainer.new()
	_chapter_panel.add_child(reward_row)
	reward_row.add_child(_label("XP:"))
	reward_row.add_child(_reward_spin(chapter.reward_xp, func(value: int): chapter.reward_xp = value))
	_chapter_panel.add_child(_reward_loot_row(chapter))
	_build_skill_reward_rows(chapter)

	_chapter_panel.add_child(HSeparator.new())
	var to_side := _button("Turn into a side quest…", func(): _confirm_to_side_quest(chapter))
	to_side.disabled = not CampaignQuestConvert.can_become_side_quest(chapter)
	to_side.tooltip_text = "Becomes a side quest. Its mission, stories, rewards and effects are kept; its links, the links to it and the finale / start / choice settings are cleared, and it is offered at no chapter yet." if not to_side.disabled else "A narrative chapter cannot be a side quest (side quests are missions)."
	_chapter_panel.add_child(to_side)
	_chapter_panel.add_child(_button("Delete chapter", func(): _on_delete_chapter_pressed(chapter)))


func _build_link_row(chapter: CampaignChapter, link: CampaignLink, others: Array[CampaignChapter]) -> Control:
	var row := HBoxContainer.new()
	var outcome_option := OptionButton.new()
	for outcome in CampaignLink.Outcome.values():
		outcome_option.add_item(CampaignLink.outcome_name(outcome), outcome)
	outcome_option.select(outcome_option.get_item_index(link.outcome))
	outcome_option.item_selected.connect(func(index: int):
		link.outcome = outcome_option.get_item_id(index) as CampaignLink.Outcome
		_mark_dirty()
		_map_view.queue_redraw()
	)
	row.add_child(outcome_option)
	var target_option := OptionButton.new()
	target_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var target_index := -1
	for i in others.size():
		target_option.add_item(others[i].title)
		if others[i].id == link.target_id:
			target_index = i
	target_option.select(target_index)
	target_option.item_selected.connect(func(index: int):
		link.target_id = others[index].id
		_mark_dirty()
		_map_view.queue_redraw()
	)
	row.add_child(target_option)
	row.add_child(_button("×", func():
		chapter.links.erase(link)
		_mark_dirty()
		_rebuild_chapter_panel()
		_map_view.queue_redraw()
	))
	return row


# ---------------------------------------------------------------- small helpers

func _reward_spin(initial: int, on_change: Callable) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = 0
	spin.max_value = 9999
	spin.value = initial
	spin.value_changed.connect(func(value: float):
		on_change.call(int(value))
		_mark_dirty()
	)
	return spin


## The skill rewards of a chapter or side quest (`holder`): skill points for EVERY hero, and a list of skills handed out for free to one hero or all.
func _build_skill_reward_rows(holder: Object) -> void:
	var points_row := HBoxContainer.new()
	_chapter_panel.add_child(points_row)
	var points_label := _label("Skill points (every hero):")
	points_label.tooltip_text = "Skill points every hero gets when this is won, to spend in the skill tree."
	points_row.add_child(points_label)
	points_row.add_child(_reward_spin(int(holder.reward_skill_points), func(value: int): holder.reward_skill_points = value))
	var grants: Array[SkillGrant] = holder.skill_grants
	if not grants.is_empty():
		_chapter_panel.add_child(_label("Skills handed out for free:"))
	for grant in grants:
		_chapter_panel.add_child(_skill_grant_row(grants, grant))
	_chapter_panel.add_child(_button("Add skill reward", func():
		grants.append(SkillGrant.new())
		_mark_dirty()
		_rebuild_chapter_panel()
	))


func _skill_grant_row(grants: Array[SkillGrant], grant: SkillGrant) -> Control:
	var row := HFlowContainer.new()
	var hero_option := OptionButton.new()
	hero_option.add_item("Every hero")
	hero_option.set_item_metadata(0, "")
	var selected := 0
	for hero_id in CampaignState.hero_ids():
		hero_option.add_item(HeroData.hero_name(hero_id) if HeroData.available() else hero_id.trim_prefix("HERO_").capitalize())
		hero_option.set_item_metadata(hero_option.item_count - 1, hero_id)
		if hero_id == grant.hero_id:
			selected = hero_option.item_count - 1
	hero_option.select(selected)
	var skill_option := OptionButton.new()
	var fill_skills := func():
		skill_option.clear()
		for number in range(1, SkillTree.SLOTS + 1):
			var text := "Skill %d" % number
			if grant.hero_id != "" and HeroData.available():
				text += " - " + HeroData.skill_name(HeroData.slot_id(grant.hero_id, number))
			skill_option.add_item(text)
		skill_option.select(clampi(grant.number, 1, SkillTree.SLOTS) - 1)
	fill_skills.call()
	hero_option.item_selected.connect(func(index: int):
		grant.hero_id = str(hero_option.get_item_metadata(index))
		fill_skills.call()
		_mark_dirty()
	)
	skill_option.item_selected.connect(func(index: int):
		grant.number = index + 1
		_mark_dirty()
	)
	row.add_child(hero_option)
	row.add_child(skill_option)
	row.add_child(_button("×", func():
		grants.erase(grant)
		_mark_dirty()
		_rebuild_chapter_panel()
	))
	return row


# ---------------------------------------------------------------- narrative chapters

## The steps of a narrative chapter: each is a screen of story, optionally with a question and answers; choosing an
## answer applies its effects to the campaign's variables (that is how answers get into the campaign).
func _build_narrative_section(chapter: CampaignChapter) -> void:
	_chapter_panel.add_child(HSeparator.new())
	var answers := 0
	for step in chapter.steps:
		answers += step.answers.size()
	_chapter_panel.add_child(_label("Story: %d step(s), %d answer(s)" % [chapter.steps.size(), answers]))
	var edit := _button("Edit story…  (full screen)", func(): _open_story_window(chapter))
	edit.custom_minimum_size.y = 40
	_chapter_panel.add_child(edit)


func _open_manuscript_window() -> void:
	if _campaign == null or _folder == "":
		return
	if _manuscript_window == null:
		_manuscript_window = ManuscriptWindow.new()
		add_child(_manuscript_window)
	_manuscript_window.open_for(_campaign, _folder, _read_only, func():
		_mark_dirty()
		_refresh_all()
	)


func _open_story_window(chapter: CampaignChapter) -> void:
	if _story_window == null:
		_story_window = NarrativeWindow.new()
		add_child(_story_window)
	_story_window.picture_folder = _folder
	_story_window.open_for(chapter, _campaign, _mark_dirty, _build_conditions_section, _build_effects_section)


## A materials dictionary (LootMaterials key -> count) as a row: the heading, a small picture chip per material (or "none") and an
## "Edit…" button that opens the inventory-style LootDialog. The dictionary is changed in place. Used for what a chapter / side
## quest gives and what an offer costs.
## What a chapter / side quest gives when won, as one row with a summary and an Edit button for the common loot dialog: gold, materials,
## cards and recipes (`holder` is the CampaignChapter / CampaignSideQuest; gold is its reward_gold field, shown in the dialog).
func _reward_loot_row(holder: Object) -> Control:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var top := HBoxContainer.new()
	column.add_child(top)
	var summary := Label.new()
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.custom_minimum_size.x = 200.0
	summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(summary)
	var refresh := func():
		var parts: Array[String] = []
		if int(holder.reward_gold) > 0:
			parts.append("%d gold" % int(holder.reward_gold))
		var materials: Dictionary = holder.reward_materials
		if not materials.is_empty():
			parts.append(CampaignState.format_materials(materials))
		for card_id in holder.reward_cards:
			parts.append(RecipeData.card_label(card_id))
		if not (holder.reward_recipes as Array).is_empty():
			parts.append("%d recipe(s)" % (holder.reward_recipes as Array).size())
		summary.text = "none" if parts.is_empty() else ", ".join(parts)
		summary.modulate = Color(1, 1, 1, 0.6) if parts.is_empty() else Color.WHITE
	top.add_child(_button("Edit…", func():
		var work: Dictionary = (holder.reward_materials as Dictionary).duplicate()
		if int(holder.reward_gold) > 0:
			work[LootMaterials.GOLD] = int(holder.reward_gold)
		var cards: Array[String] = (holder.reward_cards as Array[String]).duplicate()
		var recipes: Array[String] = (holder.reward_recipes as Array[String]).duplicate()
		_materials_dialog.open_for("Loot (when won)", work, func():
			holder.reward_gold = int(work.get(LootMaterials.GOLD, 0))
			var materials := work.duplicate()
			materials.erase(LootMaterials.GOLD)
			holder.reward_materials = materials
			holder.reward_cards = cards.duplicate()
			holder.reward_recipes = recipes.duplicate()
			_mark_dirty()
			refresh.call()
		, _read_only, true, {"cards": cards, "recipes": recipes})
	))
	refresh.call()
	return column


func _materials_row(heading: String, materials: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var top := HBoxContainer.new()
	column.add_child(top)
	var title := _label(heading)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	var chips := HFlowContainer.new()
	chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chips.add_theme_constant_override("h_separation", 10)
	column.add_child(chips)
	var refresh := func():
		for child in chips.get_children():
			chips.remove_child(child)
			child.free()
		var any := false
		var keys: Array[String] = []
		keys.append_array(LootMaterials.COMMON)
		keys.append_array(LootMaterials.ESSENCES)
		for key in keys:
			var count := int(materials.get(key, 0))
			if count > 0:
				chips.add_child(ItemTile.stock_chip(key, count))
				any = true
		if not any:
			var none := _label("none")
			none.modulate = Color(1, 1, 1, 0.6)
			chips.add_child(none)
	top.add_child(_button("Edit…", func():
		_materials_dialog.open_for(heading.trim_suffix(":"), materials, func():
			_mark_dirty()
			refresh.call()
		, _read_only)
	))
	refresh.call()
	return column


## A page of the side panel: a scrolling column named `tab_name`, added to the tabs.
func _tab_page(tab_name: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = tab_name
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_tabs.add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 4)
	scroll.add_child(column)
	return column


## A heading inside a page: the same blue as the inventory's headings, a line under it.
func _section(parent: Container, title: String) -> void:
	if parent.get_child_count() > 0:
		var gap := Control.new()
		gap.custom_minimum_size.y = 8
		parent.add_child(gap)
	var heading := _label(title)
	heading.theme_type_variation = &"HeadingLabel"
	heading.add_theme_font_size_override("font_size", 16)
	parent.add_child(heading)
	parent.add_child(HSeparator.new())


## A smaller, dimmed heading inside a section.
func _sub_heading(text: String) -> Label:
	var label := _label(text)
	label.modulate = Color(1, 1, 1, 0.75)
	return label


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	return label


func _button(text: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(on_pressed)
	return button


## A multi-line text box. With a `context` (a Callable that says where the text sits, handed to the AI as background) it is a story box:
## [Character] colours, spell check, the optional AI help and dictation, like the boxes of the story window.
func _text_edit(height: float, context: Callable = Callable()) -> TextEdit:
	var edit := TextEdit.new()
	edit.custom_minimum_size.y = height
	edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	if context.is_valid():
		var speakers: Array[NarratorCharacter] = []
		if _campaign != null:
			speakers = _campaign.characters
		NarrationHighlight.apply(edit, speakers)
		AiAssist.attach(edit, context, speakers)  # only visible when AI help is switched on in Options
		SpeechDictation.attach(edit, speakers)  # only visible when voice is set up (Options > Voice)
	return edit


## Background for the AI help of a text that is not tied to a chapter: the campaign and one extra line about what is being written.
func _plain_context(about: Callable) -> Callable:
	return func() -> String:
		var lines: Array[String] = []
		if _campaign != null:
			lines.append("Campaign: " + _campaign.campaign_name)
			if _campaign.intro != "":
				lines.append("Campaign introduction: " + _campaign.intro.left(600))
		lines.append(str(about.call()))
		return "
".join(lines)


## Background for the AI help of a chapter's or side quest's story boxes: the campaign, the chapter, and the other story text around it.
func _story_context(title: String, kind: String, before: Callable, after: Callable) -> Callable:
	return func() -> String:
		var lines: Array[String] = []
		if _campaign != null:
			lines.append("Campaign: " + _campaign.campaign_name)
			if _campaign.intro != "":
				lines.append("Campaign introduction: " + _campaign.intro.left(600))
		lines.append("%s: %s" % [kind, title])
		var story_before: String = before.call()
		var story_after: String = after.call()
		if story_before != "":
			lines.append("Story shown before the mission: " + story_before.left(800))
		if story_after != "":
			lines.append("Story shown after the mission: " + story_after.left(800))
		return "
".join(lines)


func _say(message: String) -> void:
	_notice.dialog_text = message
	_notice.popup_centered()
