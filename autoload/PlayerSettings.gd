extends Node

## Persisted PLAYER (not Creator) preferences - currently just voice
## control's own configuration (see VoiceSettingsDialog.gd), named
## generically rather than e.g. VoiceSettings so future real (non-mock)
## Options items can land here too without a rename. Direct answer to "do
## we store options somewhere so they persist over restarts" - no, nothing
## did until this autoload; every voice setting used to just live as
## in-memory state (VoiceListener.push_to_talk, a checkbox's own
## button_pressed, ...), reset to its hardcoded default every time the
## Player scene loaded.
##
## Same ConfigFile-at-user:// pattern as CreatorSettings (see that
## autoload's own doc for the full res://-is-read-only-in-an-exported-build
## reasoning - identical here, this project's Player ships as an exported
## build too).
##
## Unlike CreatorSettingsDialog (an explicit Save button, since that form
## has several numeric fields prone to accidental mid-edit changes),
## VoiceSettingsDialog's toggles/picker are simple enough to save()
## immediately on every change - see that script's own handlers.

const SETTINGS_PATH := "user://configuration/player-settings.cfg"
const _SECTION := "voice"
const _GAMEPLAY := "gameplay"
const _NARRATION := "narration"
const _COMMUNITY := "community"
const _UPDATES := "updates"
const _AI := "ai"
const _LANGUAGE := "language"
const _CAMERA := "camera"
const _TABLE := "table"

var voice_enabled: bool = true
var push_to_talk: bool = true
var show_voice_hints: bool = true
## "" = whatever AudioServer.input_device already defaults to (never
## explicitly chosen) - VoiceListener only overrides it when this is
## non-empty AND still a real device on this machine, see its own
## _setup_microphone().
var input_device: String = ""
## Gameplay: jump the camera to the player spawn area / newly spawned monsters.
var auto_camera_to_spawns: bool = true
## Gameplay: the line-of-sight rule (SightLine.Mode): 0 corner to corner (loose), 1 centre to corner (default), 2 centre to centre (strict).
var sight_rule: int = 1
## A spoken line (a [Name]...[/Name] tag) starts with the speaker's name in dialogs and logs ("Brynn: ..."), for players who
## cannot hear the voices well (NarrationMarkup.plain()).
var show_speaker_names: bool = true
## The difficulty (1-4, see Difficulty) of a single mission played outside a campaign: chosen on the embark screen, changeable in Options.
## A campaign game keeps its own in CampaignState.difficulty.
var mission_difficulty: int = Difficulty.DEFAULT
## Use the game's own prop models (chest, gate...) in the map when they were imported (OriginalPropsLibrary); off = the shipped ones.
var use_original_props: bool = true
## Narration: read the story aloud (Narrator, needs the Piper engine installed on demand).
var narration_enabled: bool = true
## The story teller: the voice (NarratorVoices id) that reads everything no character speaks. A player setting - never a
## mission's choice - and characters never get this voice.
var storyteller_voice: String = NarratorVoices.BASE_ID
## The story teller of every other narration language (language code -> voice id); a language without an entry uses its pack's
## first voice (NarratorVoices.default_storyteller()). `storyteller_voice` above is the English one.
var storyteller_voices: Dictionary = {}
## Expressive voices (Chatterbox, ChatterboxEngine): play the story from rendered sentences when they are ready. Off by default -
## an experimental, large optional install.
var expressive_narration: bool = false
## The Python the expressive voices are installed with ("" = look for `python` / `python3` / `py`).
var chatterbox_python: String = ""
## Sentences the expressive voices have not rendered yet: 0 = the normal voice reads the whole text, 1 = mix (rendered sentences
## expressive, the rest the normal voice), 2 = render them now and wait up to `expressive_wait` seconds (then mix). See Narrator.speak().
var expressive_missing: int = 2
var expressive_wait: float = 6.0


## The story teller's voice id for a narration language.
func storyteller_for(lang: String) -> String:
	if lang == "en":
		return storyteller_voice
	return str(storyteller_voices.get(lang, NarratorVoices.default_storyteller(lang)))


func set_storyteller_for(lang: String, voice_id: String) -> void:
	if lang == "en":
		storyteller_voice = voice_id
	else:
		storyteller_voices[lang] = voice_id
## Community sharing: where the catalog of shared missions and campaigns is fetched from (see CommunityService), and the
## author name the export dialog starts with.
var community_catalog_url: String = CommunityService.DEFAULT_CATALOG_URL
var community_author: String = ""
## App updates: ask GitHub at the main menu whether a newer release exists (AppUpdater). Never installs anything by itself.
var check_updates: bool = true
## The game window covers the whole screen (Options > General "Full screen", or F11 anywhere). Applied at start-up.
var fullscreen: bool = false
signal fullscreen_changed(on: bool)
## The version whose "What's new" the player has already been shown (so it opens by itself once after an update).
var last_seen_version: String = ""
## The Setup Assistant (first-run wizard) has been shown once; it then only opens from its button at the main menu.
var setup_assistant_shown: bool = false
## Optional AI writing help in the editors (AiClient / AiAssist). Off by default; the author's OWN Anthropic API key, kept in plain text
## in this file in their own user folder (never in a package, save game or release). Nothing is sent unless an AI button is pressed.
var ai_enabled: bool = false
var ai_api_key: String = ""
var ai_model: String = "claude-sonnet-5-5"
## Which way the AI is reached: "api" = the author's own API key; "claude_code" = the Claude Code program on this PC (it uses the author's own
## Claude sign-in, nothing is paid per request here). `ai_claude_path` = where that program is ("" = look for it).
var ai_provider: String = "api"
var ai_claude_path: String = ""

## The table camera: a phone running the Ascent Camera app (TableCamera, Options > Table camera). The address the app shows
## ("192.168.0.19:8765") and its pairing code; both empty = no camera.
var table_camera_address: String = ""
var table_camera_code: String = ""

## The player's real table and camera stand, for the setup sheet (TableSetupSheet): the table top in cm, the camera's height above the
## table and how far behind the table edge it stands, and whether the sheet opens by itself before every mission.
var table_width_cm: float = 175.0
var table_depth_cm: float = 95.0
var camera_height_cm: float = 60.0
var camera_back_cm: float = 10.0
var show_table_setup: bool = true
## The languages the player wants to read, best first (campaigns and missions are shown in the first one they have; a campaign game
## asks which one when it starts). Starts as English only. See LText / CampaignInfo.LANGUAGES.
var preferred_languages: Array[String] = _default_languages()


## The languages the app's own texts (menus, dialogs) are translated into: translations/<code>.po, registered in the project settings.
const LANGUAGE_DEFAULTS_VERSION := 2
var language_defaults_reset := false  ## the stored language list was dropped at load (see load_settings())
const UI_LANGUAGES: Array[String] = ["en", "es", "nl", "fr", "de", "it", "pt", "pl", "cs", "hu", "ru", "ko", "zh", "zh-TW"]


func _ready() -> void:
	load_settings()
	LText.set_preferred(preferred_languages)
	apply_ui_language()
	apply_fullscreen()


## Puts the window in or out of full screen as `fullscreen` says (nothing in a headless run).
func apply_fullscreen() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var full := DisplayServer.window_get_mode() in [DisplayServer.WINDOW_MODE_FULLSCREEN, DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN]
	if fullscreen and not full:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif not fullscreen and full:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)


## Switches full screen on / off, saves it and tells open Options dialogs.
func set_fullscreen(on: bool) -> void:
	if on == fullscreen:
		return
	fullscreen = on
	apply_fullscreen()
	save_settings()
	fullscreen_changed.emit(on)


## F11 toggles full screen everywhere (game, editors, dialogs).
func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_F11:
		set_fullscreen(not fullscreen)
		get_viewport().set_input_as_handled()


## The language of the app's own texts: the first of the preferred languages that the app is translated into, else English.
func ui_language() -> String:
	for code in preferred_languages:
		if UI_LANGUAGES.has(code):
			return code
	return "en"


## Emitted when the app's own language changed; screens that put translated text in their widgets build themselves again.
signal ui_language_changed


func apply_ui_language() -> void:
	var before := TranslationServer.get_locale()
	TranslationServer.set_locale(ui_language())
	if TranslationServer.get_locale() != before:
		ui_language_changed.emit()


## English only: a new install starts in English, the player adds other languages in Options (the OS language is NOT guessed - it switched
## some players to a language they never chose).
static func _default_languages() -> Array[String]:
	return LText.clean_codes(["en"])


## Changes the list (unknown codes and repeats are dropped; never empty), saves it and makes it the reading order.
func set_preferred_languages(list: Array) -> void:
	var cleaned := LText.clean_codes(list)
	preferred_languages = cleaned if not cleaned.is_empty() else _default_languages()
	LText.set_preferred(preferred_languages)
	apply_ui_language()
	save_settings()


## Falls back silently to the defaults above if the file doesn't exist yet
## (first run) - not an error, just means nobody has saved settings before.
func load_settings() -> void:
	var config := ConfigFile.new()
	if config.load(SETTINGS_PATH) != OK:
		return

	voice_enabled = config.get_value(_SECTION, "voice_enabled", voice_enabled)
	push_to_talk = config.get_value(_SECTION, "push_to_talk", push_to_talk)
	show_voice_hints = config.get_value(_SECTION, "show_voice_hints", show_voice_hints)
	input_device = config.get_value(_SECTION, "input_device", input_device)
	auto_camera_to_spawns = config.get_value(_GAMEPLAY, "auto_camera_to_spawns", auto_camera_to_spawns)
	sight_rule = clampi(int(config.get_value(_GAMEPLAY, "sight_rule", sight_rule)), 0, 2)
	show_speaker_names = bool(config.get_value(_GAMEPLAY, "show_speaker_names", show_speaker_names))
	mission_difficulty = Difficulty.clamped(int(config.get_value(_GAMEPLAY, "mission_difficulty", mission_difficulty)))
	use_original_props = config.get_value(_GAMEPLAY, "use_original_props", use_original_props)
	narration_enabled = config.get_value(_NARRATION, "narration_enabled", narration_enabled)
	storyteller_voice = config.get_value(_NARRATION, "storyteller_voice", storyteller_voice)
	expressive_narration = config.get_value(_NARRATION, "expressive_narration", expressive_narration)
	chatterbox_python = str(config.get_value(_NARRATION, "chatterbox_python", chatterbox_python))
	expressive_missing = clampi(int(config.get_value(_NARRATION, "expressive_missing", expressive_missing)), 0, 2)
	expressive_wait = clampf(float(config.get_value(_NARRATION, "expressive_wait", expressive_wait)), 1.0, 30.0)
	for code in NarratorVoices.PACKS:
		var saved_voice := str(config.get_value(_NARRATION, "storyteller_voice_" + code, ""))
		if saved_voice != "":
			storyteller_voices[code] = saved_voice
	community_catalog_url = config.get_value(_COMMUNITY, "catalog_url", community_catalog_url)
	if CommunityService.OLD_CATALOG_URLS.has(community_catalog_url):
		community_catalog_url = CommunityService.DEFAULT_CATALOG_URL  # saved by an earlier version, now moved
	community_author = config.get_value(_COMMUNITY, "author", community_author)
	check_updates = config.get_value(_UPDATES, "check_updates", check_updates)
	fullscreen = bool(config.get_value(_GAMEPLAY, "fullscreen", fullscreen))
	last_seen_version = config.get_value(_UPDATES, "last_seen_version", last_seen_version)
	setup_assistant_shown = config.get_value(_UPDATES, "setup_assistant_shown", setup_assistant_shown)
	ai_enabled = config.get_value(_AI, "enabled", ai_enabled)
	ai_api_key = config.get_value(_AI, "api_key", ai_api_key)
	ai_model = config.get_value(_AI, "model", ai_model)
	ai_provider = config.get_value(_AI, "provider", ai_provider)
	ai_claude_path = config.get_value(_AI, "claude_path", ai_claude_path)
	table_camera_address = str(config.get_value(_CAMERA, "address", table_camera_address))
	table_camera_code = str(config.get_value(_CAMERA, "code", table_camera_code))
	table_width_cm = float(config.get_value(_TABLE, "width_cm", table_width_cm))
	table_depth_cm = float(config.get_value(_TABLE, "depth_cm", table_depth_cm))
	camera_height_cm = float(config.get_value(_TABLE, "camera_height_cm", camera_height_cm))
	camera_back_cm = float(config.get_value(_TABLE, "camera_back_cm", camera_back_cm))
	show_table_setup = bool(config.get_value(_TABLE, "show_setup", show_table_setup))
	var saved_languages := LText.clean_codes(config.get_value(_LANGUAGE, "preferred", []))
	# Older versions guessed the OS language and stored that guess as if it were a choice: those lists are dropped once (back to English).
	if int(config.get_value(_LANGUAGE, "defaults_version", 0)) < LANGUAGE_DEFAULTS_VERSION:
		saved_languages = []
		language_defaults_reset = true
	if not saved_languages.is_empty():
		preferred_languages = saved_languages


func save_settings() -> void:
	var config := ConfigFile.new()
	config.set_value(_SECTION, "voice_enabled", voice_enabled)
	config.set_value(_SECTION, "push_to_talk", push_to_talk)
	config.set_value(_SECTION, "show_voice_hints", show_voice_hints)
	config.set_value(_SECTION, "input_device", input_device)
	config.set_value(_GAMEPLAY, "auto_camera_to_spawns", auto_camera_to_spawns)
	config.set_value(_GAMEPLAY, "sight_rule", sight_rule)
	config.set_value(_GAMEPLAY, "show_speaker_names", show_speaker_names)
	config.set_value(_GAMEPLAY, "mission_difficulty", mission_difficulty)
	config.set_value(_GAMEPLAY, "use_original_props", use_original_props)
	config.set_value(_NARRATION, "narration_enabled", narration_enabled)
	config.set_value(_NARRATION, "storyteller_voice", storyteller_voice)
	config.set_value(_NARRATION, "expressive_narration", expressive_narration)
	config.set_value(_NARRATION, "chatterbox_python", chatterbox_python)
	config.set_value(_NARRATION, "expressive_missing", expressive_missing)
	config.set_value(_NARRATION, "expressive_wait", expressive_wait)
	for code in storyteller_voices:
		config.set_value(_NARRATION, "storyteller_voice_" + str(code), storyteller_voices[code])
	config.set_value(_COMMUNITY, "catalog_url", community_catalog_url)
	config.set_value(_COMMUNITY, "author", community_author)
	config.set_value(_UPDATES, "check_updates", check_updates)
	config.set_value(_GAMEPLAY, "fullscreen", fullscreen)
	config.set_value(_UPDATES, "last_seen_version", last_seen_version)
	config.set_value(_UPDATES, "setup_assistant_shown", setup_assistant_shown)
	config.set_value(_AI, "enabled", ai_enabled)
	config.set_value(_AI, "api_key", ai_api_key)
	config.set_value(_AI, "model", ai_model)
	config.set_value(_AI, "provider", ai_provider)
	config.set_value(_AI, "claude_path", ai_claude_path)
	config.set_value(_CAMERA, "address", table_camera_address)
	config.set_value(_CAMERA, "code", table_camera_code)
	config.set_value(_TABLE, "width_cm", table_width_cm)
	config.set_value(_TABLE, "depth_cm", table_depth_cm)
	config.set_value(_TABLE, "camera_height_cm", camera_height_cm)
	config.set_value(_TABLE, "camera_back_cm", camera_back_cm)
	config.set_value(_TABLE, "show_setup", show_table_setup)
	config.set_value(_LANGUAGE, "preferred", preferred_languages)
	config.set_value(_LANGUAGE, "defaults_version", LANGUAGE_DEFAULTS_VERSION)

	var dir := SETTINGS_PATH.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)

	var err := config.save(SETTINGS_PATH)
	if err != OK:
		push_error("Failed to save player settings to %s: %s" % [SETTINGS_PATH, error_string(err)])
