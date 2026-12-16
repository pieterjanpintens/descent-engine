class_name ExpressiveVoicesPanel
extends VBoxContainer

## Options > Voice: the expressive voices (ChatterboxEngine) - install, switch on, and what is being rendered. Experimental.


var _check: CheckBox
var _missing: OptionButton
var _wait_row: HBoxContainer
var _wait: SpinBox
var _install_button: Button
var _status: Label


func _ready() -> void:
	var title := Label.new()
	title.text = tr("Expressive voices (experimental)")
	var bold := FontVariation.new()
	bold.base_font = title.get_theme_font("font")
	bold.variation_embolden = 1.0
	title.add_theme_font_override("font", bold)
	add_child(title)

	var about := Label.new()
	about.text = tr("Reads the story with more feeling (Chatterbox): your voices are copied and the hints in round brackets set the mood. Sentences are rendered in the background and used once they are ready; until then the normal voices read. Needs a fast graphics card (NVIDIA) and %s of disk space.") % ChatterboxEngine.DOWNLOAD_SIZE_TEXT
	about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	about.custom_minimum_size.x = 300
	about.add_theme_font_size_override("font_size", 13)
	about.modulate = Color(1, 1, 1, 0.75)
	add_child(about)

	_check = CheckBox.new()
	_check.text = tr("Use the expressive voices")
	_check.toggled.connect(_on_toggled)
	add_child(_check)

	var missing_row := HBoxContainer.new()
	var missing_label := Label.new()
	missing_label.text = tr("Lines not rendered yet:")
	missing_row.add_child(missing_label)
	_missing = OptionButton.new()
	_missing.add_item(tr("Normal voice reads the whole text"), Narrator.MISSING_PIPER)
	_missing.add_item(tr("Mix: normal voice only for those lines"), Narrator.MISSING_MIX)
	_missing.add_item(tr("Render them now and wait"), Narrator.MISSING_WAIT)
	_missing.tooltip_text = tr("Sentences with a variable ($1) and lines that were not rendered ahead. Waiting needs a fast graphics card; on a slow computer choose one of the others.")
	_missing.item_selected.connect(_on_missing_selected)
	missing_row.add_child(_missing)
	add_child(missing_row)
	_wait_row = HBoxContainer.new()
	var wait_label := Label.new()
	wait_label.text = tr("Wait at most (seconds):")
	_wait_row.add_child(wait_label)
	_wait = SpinBox.new()
	_wait.min_value = 1
	_wait.max_value = 30
	_wait.step = 1
	_wait.value_changed.connect(_on_wait_changed)
	_wait_row.add_child(_wait)
	var then_label := Label.new()
	then_label.text = tr("then mix")
	then_label.modulate = Color(1, 1, 1, 0.75)
	_wait_row.add_child(then_label)
	add_child(_wait_row)

	_install_button = Button.new()
	_install_button.pressed.connect(_on_install_pressed)
	StoryCard.fit_button(_install_button)
	add_child(_install_button)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.x = 300
	_status.add_theme_font_size_override("font_size", 13)
	_status.modulate = Color(1, 1, 1, 0.75)
	add_child(_status)

	Narrator.expressive.status_changed.connect(refresh)
	refresh()


func refresh() -> void:
	var engine := Narrator.expressive
	var installed := ChatterboxEngine.is_installed()
	_check.set_pressed_no_signal(PlayerSettings.expressive_narration and installed)
	_check.disabled = not installed or engine.installing
	_missing.select(_missing.get_item_index(PlayerSettings.expressive_missing))
	_missing.disabled = not installed
	_wait.set_value_no_signal(PlayerSettings.expressive_wait)
	_wait_row.visible = PlayerSettings.expressive_missing == Narrator.MISSING_WAIT
	_wait.editable = installed
	_install_button.visible = not installed or engine.installing
	_install_button.disabled = engine.installing or not PiperInstaller.is_installed()
	_install_button.text = tr("Installing...") if engine.installing else tr("Install the expressive voices (downloads %s)") % ChatterboxEngine.DOWNLOAD_SIZE_TEXT
	var text := engine.status_text()
	if not installed and not engine.installing and not PiperInstaller.is_installed():
		text = tr("Set up narration first: the expressive voices copy its voices.")
	_status.text = text
	_status.visible = text != ""


func _on_toggled(on: bool) -> void:
	PlayerSettings.expressive_narration = on
	PlayerSettings.save_settings()
	if not on:
		Narrator.expressive.clear_queue()
	refresh()


func _on_missing_selected(index: int) -> void:
	PlayerSettings.expressive_missing = _missing.get_item_id(index)
	PlayerSettings.save_settings()
	refresh()


func _on_wait_changed(value: float) -> void:
	PlayerSettings.expressive_wait = value
	PlayerSettings.save_settings()


func _on_install_pressed() -> void:
	await Narrator.expressive.install()
	if ChatterboxEngine.is_installed():
		PlayerSettings.expressive_narration = true
		PlayerSettings.save_settings()
	refresh()
