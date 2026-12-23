extends Node3D

## Root script for the Player scene. Expected scene layout:
##   MissionPlayer (Node3D, this script)
##    |- LayeredMap (Node3D with LayeredMap.gd, same Floor/PropGridMap
##    |   setup as the Creator - marked as Unique Name %LayeredMap)
##    |- UI (CanvasLayer or Control, containing at least a Label marked
##        %InfoLabel and a "Back" Button)
##
## Now implements the basic round loop (see claude.md's Story layer
## section for the full RoundCheckpoint.Checkpoint design) - Player phase,
## a manual "all players done" signal, Darkness phase, and back. Every
## checkpoint transition now actually fires triggers/checks objectives via
## MissionRuntime (see _advance_to() below) - still intentionally minimal
## in other ways: no actual movement/LOS, no monster AI. Darkness phase is
## a flat timed pause standing in for real world-effect resolution.

@export var menu_scene_path: String = "res://ui/MainMenu.tscn"  ## <<< set to your actual menu scene
@export var darkness_phase_duration: float = 2.0  ## a pause that only happens when no monster is alive to take its turn

@onready var layered_map: LayeredMap = %LayeredMap
@onready var info_label: Label = %InfoLabel
@onready var objective_label: RichTextLabel = %ObjectiveLabel  ## RichTextLabel (was Label) - _refresh_objective_label() needs two-colour BBCode text, see PlayerHud.gd's own class doc for the surrounding layout this is part of
@onready var phase_label: Label = %PhaseLabel
@onready var end_phase_button: Button = %EndPhaseButton
var hud: PlayerHud
@onready var darkness_overlay: ColorRect = %DarknessOverlay
@onready var dialog: PlayerDialog = %Dialog
@onready var embark_dialog: EmbarkDialog = %Embark
@onready var interaction_dock: PlayerInteractionController = %InteractionDock
@onready var camera: FreeLookCamera = $Camera3D  ## a direct child, not nested under CanvasLayer - no unique name needed, see _frame_camera_on_spawn_area()
@onready var monster_display: MonsterDisplay = %MonsterDisplay

## Minimum jump_to() distance for framing the spawn area (see
## _frame_camera_on_spawn_area()) - broader than FreeLookCamera.jump_to()'s
## own default (12.0), which otherwise leaves the camera sitting too close
## to actually see where the spawn area is relative to the rest of the map.
## Size of the figures shown on the map when monsters spawn, relative to the
## M-view stand size (see _run_monster_spawn()).
const SPAWN_FIGURE_SCALE: float = 2.75
const SPAWN_VIEW_MIN_DISTANCE: float = 30.0
## How far past the spawn area's own bounding radius to pull the camera
## back - scales the view out further for a larger authored spawn area
## rather than using one fixed distance regardless of size.
const SPAWN_VIEW_RADIUS_MULTIPLIER: float = 3.0

var mission: MissionData
var current_round: int = 1
var current_checkpoint: RoundCheckpoint.Checkpoint = RoundCheckpoint.Checkpoint.NONE
var _runtime: MissionRuntime
## The table camera (TableCamera) and how it sees each Table: Table id ("" = main) -> CameraCalibration.to_dict(). A Table is set up
## on its own, so each has its own calibration; kept in the save game.
var _table_camera: TableCamera
var _camera_calibrations: Dictionary = {}
var _calibration_dialog: CameraCalibrationDialog
var _setup_sheet: TableSetupSheet
## The marker-free hero finder per Table (FigureTracker), made from that Table's calibration; memory only.
var _trackers: Dictionary = {}
## The photo of this round's "Where are the heroes?" step, learned from once the player confirms.
var _camera_photo: Image
## Which HeroCatalog slot each player number maps to, in player-number order
## - set once by EmbarkDialog at the start of _ready(), see that class and
## PlayerInteractionController.set_roster(). Player count is just this
## array's size - there's no separate tracked count.
var player_roster: Array[int] = []
## {hero slot index: Array[Weapon]} - the two weapons each hero picked at embark.
var player_weapons: Dictionary = {}
## hero slot -> {"id": base trinket id, "upgraded": bool}: the trinket each hero equipped at embark.
var player_trinkets: Dictionary = {}
## The campaign's Brooch monster (null = no campaign, or it defines none: the Tarnished Brooch is out of the game).
var _campaign_brooch: MonsterTemplate
var _command_runner: PlayerCommandRunner
var los_mode: LineOfSightMode
var stage_highlight: StageHighlight
var journal := Journal.new()  ## quest log replay, see Journal.gd
var interaction_labels: InteractionLabels  ## names of the currently interactable props
var debug_panel: DebugPanel  ## only in a debug session (see DebugSession)
var _snapshot_key := ""  ## the folder name of this mission's debug snapshots


func _ready() -> void:
	info_label.visible = false  # was a debug overlay (tile/interactable/underlay counts) - kept only for the load-failure message below
	# Genuinely disabled, not just hidden - until _enter_player_phase() first
	# runs (after embark + initial player positioning), so neither a click
	# nor the voice/typed "end phase" command (_voice_end_phase(), which
	# only checks .disabled) can skip straight to darkness phase before the
	# table has even placed their figures.
	end_phase_button.visible = false
	end_phase_button.disabled = true
	objective_label.visible = false  # shown again once _show_spawn_area_and_confirm() closes, below

	# Resuming a saved session (GameState.load_save_path) vs. starting a
	# mission fresh (GameState.current_mission_path) - see SaveGame.gd's own
	# doc for what a save actually holds. Consumed immediately so a later
	# scene reload (e.g. Back to Menu -> Play) doesn't re-trigger this.
	var resume_save: SaveGame = null
	if GameState.load_save_path != "":
		resume_save = MissionIO.load_game(GameState.load_save_path)
		GameState.load_save_path = ""

	# A debug session plays the EDITOR's mission (unsaved tweaks included) - as a copy, since play changes the mission in place
	# and the editor's own must stay as it was. A debug snapshot holds no mission, only the progress to put on it.
	var snapshot_progress := {}
	var progress_outcome := MissionProgress.new_outcome()
	if GameState.debug_session and GameState.peek_mission_path != "" and (resume_save == null or resume_save.mission == null):
		mission = MissionIO.load_mission(GameState.peek_mission_path)  # the tutorial's finished mission, a fresh copy each time
		if resume_save != null:
			snapshot_progress = resume_save.progress
		_snapshot_key = "tutorial_peek"
	elif GameState.debug_session and GameState.editor_mission != null and (resume_save == null or resume_save.mission == null):
		mission = GameState.editor_mission.duplicate(true)
		if resume_save != null:
			snapshot_progress = resume_save.progress
		_snapshot_key = DebugSession.mission_key(mission, GameState.editor_mission_path)
	elif resume_save != null:
		mission = resume_save.mission
	else:
		mission = MissionIO.load_mission(GameState.current_mission_path)
	if mission == null:
		info_label.text = tr("Failed to load mission: %s") % GameState.current_mission_path
		info_label.visible = true
		return

	if resume_save == null or resume_save.mission == null:
		mission.active_table_id = mission.initial_table_id()  # a fresh game begins on the mission's start Table (a snapshot's progress replays any later switch)

	LText.edit_language = ""
	if GameState.campaign_folder == "":  # (a mission of a campaign game keeps the language the campaign player chose)
		LText.reset_editing()
		if GameState.debug_session and GameState.editor_language != "":  # played from the editor: in the language that is being edited
			var order: Array[String] = [GameState.editor_language]
			order.append_array(LText.player_order)
			LText.set_preferred(order)
			LText.player_order = PlayerSettings.preferred_languages.duplicate()
	LText.fallback_language = mission.default_language  # what is read when none of the player's languages has a text
	var log_languages: Array = LogText.languages.duplicate() if GameState.campaign_folder != "" else []  # the quest log is written once per language
	log_languages.append_array(mission.offered_languages())
	LogText.set_languages(log_languages)
	dialog.characters = mission.characters
	if GameState.campaign_folder != "":
		var campaign_state := CampaignIO.load_state(GameState.campaign_folder, GameState.campaign_save)
		if campaign_state != null:
			dialog.characters = campaign_state.speakers(mission.characters)
	if not snapshot_progress.is_empty():
		MissionProgress.apply_before_paint(mission, snapshot_progress, progress_outcome)
	layered_map.apply_mission(mission, true)
	if not snapshot_progress.is_empty():
		MissionProgress.apply_after_paint(mission, layered_map, snapshot_progress, progress_outcome)
	_add_ground_floor()
	_add_bounding_box()
	_set_black_sky()
	_add_key_light()
	_style_end_phase_button()

	# New HUD chrome (Quest/Threat icons top-right, Gear/Party menus
	# bottom-left - see PlayerHud.gd's own class doc) - added early so
	# it's present under the embark/spawn modal scrims exactly like every
	# other CanvasLayer child already is, not gated behind player phase the
	# way EndPhaseButton is above (nothing here can skip a phase early, so
	# there's no equivalent risk to guard against).
	hud = PlayerHud.new()
	dialog.get_parent().add_child(hud)
	dialog.get_parent().move_child(hud, 0)
	hud.dialog = dialog
	hud.back_to_menu = _on_back_button_pressed
	if GameState.debug_session:
		debug_panel = DebugPanel.new()
		debug_panel.mission = mission
		debug_panel.snapshot_key = _snapshot_key
		debug_panel.take_snapshot = take_snapshot
		debug_panel.restore_snapshot = restore_snapshot
		debug_panel.back_to_editor = return_to_editor
		debug_panel.reveal_group = show_stage
		debug_panel.state_changed = _refresh_objective_label
		dialog.get_parent().add_child(debug_panel)
		hud.open_debug = debug_panel.toggle
	hud.show_map = _set_monster_display_visible.bind(false)
	hud.open_table_camera = _open_table_camera
	hud.open_table_setup = _show_table_setup.bind(false)
	hud.show_monsters = _set_monster_display_visible.bind(true)
	journal.round_provider = func() -> int: return current_round
	dialog.journal = journal
	var quest_log := LogDialog.new()
	dialog.get_parent().add_child(quest_log)
	quest_log.entries_provider = func() -> Array: return journal.entries
	quest_log.objectives_provider = func() -> Array:
		if _runtime == null:
			return []
		var shown: Array = _runtime.get_current_objective_descriptions()
		for optional: Dictionary in _runtime.get_current_optional_objectives():
			shown.append(tr("%s (optional)") % optional["text"] + (" ✓" if optional["achieved"] else ""))
		return shown
	hud.open_quest_log = quest_log.open
	# The campaign's own screens, linked to the Party menu (a plain mission has no campaign: the menu says so).
	var campaign_log := LogDialog.new()
	campaign_log.heading = "Campaign Log"
	campaign_log.current_label = "You can play"
	campaign_log.entries_provider = func() -> Array: return _campaign_state.log_entries if _campaign_state != null else []
	campaign_log.objectives_provider = func() -> Array:
		var titles: Array = []
		if _campaign_state != null and _campaign_ref != null and _campaign_state.current_act < _campaign_ref.acts.size():
			for id in _campaign_state.available_chapters:
				var chapter := _campaign_ref.acts[_campaign_state.current_act].find_chapter(id)
				if chapter != null:
					titles.append(chapter.title)
		return titles
	dialog.get_parent().add_child(campaign_log)
	var inventory_dialog := InventoryDialog.new()
	inventory_dialog.state_provider = func() -> CampaignState: return _campaign_state
	dialog.get_parent().add_child(inventory_dialog)
	var growth_dialog := HeroGrowthDialog.new()
	growth_dialog.full_screen = true
	_growth_dialog = growth_dialog
	growth_dialog.campaign_provider = func() -> Campaign: return _campaign_ref
	growth_dialog.state_provider = func() -> CampaignState: return _campaign_state
	growth_dialog.on_changed = func():
		if _campaign_state != null:
			CampaignIO.save_state(_campaign_state)  # the feat tracker shares this state, so a feat started here is counted at once
	growth_dialog.in_mission = true  # a feat change during a mission follows the campaign's setting
	growth_dialog.manual_marking = GameState.campaign_from_editor  # hand-marking feat progress is a playtest tool only
	dialog.get_parent().add_child(growth_dialog)
	hud.open_campaign_log = func(): await _open_campaign_screen(campaign_log.open)
	hud.open_inventory = func(): await _open_campaign_screen(inventory_dialog.open)
	hud.open_feats = func(): await _open_campaign_screen(func(): growth_dialog.open(1))
	# The big phase announcement - the LAST child of the CanvasLayer so it draws on top.
	phase_banner = PhaseBanner.new()
	dialog.get_parent().add_child(phase_banner)
	var heroes_dialog := HeroesDialog.new()
	dialog.get_parent().add_child(heroes_dialog)
	heroes_dialog.wound_requested.connect(_wound_hero)
	hud.open_heroes = func(): heroes_dialog.open(player_roster, _runtime)
	monster_manage_dialog = MonsterManageDialog.new()
	dialog.get_parent().add_child(monster_manage_dialog)
	monster_manage_dialog.logged.connect(func(text: Variant): journal.add("Monster", [text]))

	# Embark comes before anything else - the table picks its party before
	# there's any board state to interact with. Defines player count (the
	# roster's size) and which character is player 1/2/3/... - equipment
	# selection is explicitly deferred, see EmbarkDialog's own docstring.
	if GameState.campaign_folder != "":
		var brooch_campaign := CampaignIO.load_campaign(GameState.campaign_folder)
		if brooch_campaign != null:
			_campaign_brooch = brooch_campaign.brooch_monster
	var excluded: Array[String] = []
	if _campaign_brooch == null:
		excluded.append(TrinketData.BROOCH_ID)
	embark_dialog.excluded_trinkets = excluded
	var remembered := DebugSession.load_party() if DebugSession.active() else {}
	if not remembered.is_empty():
		var party_size: int = remembered["roster"].size()
		if party_size < mission.min_players or party_size > mission.max_players:
			remembered = {}  # the edited mission wants another party size - ask again
	if resume_save != null:
		# Already answered when this session was saved - nothing to ask again.
		player_roster = resume_save.player_roster
		player_weapons = resume_save.player_weapons
		player_trinkets = resume_save.player_trinkets.duplicate(true)
	elif not remembered.is_empty():
		player_roster.assign(remembered["roster"])
		player_weapons = remembered["weapons"].duplicate(true)
		player_trinkets = remembered.get("trinkets", {}).duplicate(true)
		overlord_mode = DebugSession.overlord_mode()
	else:
		# Hero/weapon selection: nothing but the dialog - no ground, no view buttons.
		_set_ground_decor_visible(false)
		hud.set_view_buttons_visible(false)
		if GameState.campaign_folder != "":
			var campaign_state := CampaignIO.load_state(GameState.campaign_folder, GameState.campaign_save)
			if campaign_state != null:
				embark_dialog.restrict_to_owned = true
				embark_dialog.overlord_mode = campaign_state.overlord_mode
				embark_dialog.owned_attachments = campaign_state.owned_attachments.duplicate()
				embark_dialog.owned_runes = campaign_state.owned_runes.duplicate()
				embark_dialog.owned_weapons = campaign_state.owned_weapons.duplicate()
				embark_dialog.upgraded_cards = campaign_state.upgraded_cards.duplicate()
				embark_dialog.consumables = campaign_state.consumables.duplicate()
				embark_dialog.owned_armors = campaign_state.owned_armors.duplicate()
				embark_dialog.owned_trinkets = campaign_state.owned_trinkets.duplicate()
				var embark_campaign := CampaignIO.load_campaign(GameState.campaign_folder)
				if embark_campaign != null:
					embark_dialog.consumables_per_player = embark_campaign.consumables_per_player
		embark_dialog.difficulty = GameState.campaign_difficulty if GameState.campaign_folder != "" else PlayerSettings.mission_difficulty
		embark_dialog.offer_track_positions = GameState.campaign_folder != "" or DebugSession.active()
		embark_dialog.track_positions = DebugSession.track() if DebugSession.active() and GameState.campaign_folder == "" else GameState.campaign_track_positions
		if DebugSession.active() and GameState.campaign_folder == "":
			embark_dialog.overlord_mode = DebugSession.overlord_mode()
		player_roster = await embark_dialog.ask_roster(mission)
		overlord_mode = embark_dialog.overlord_mode
		_store_overlord_mode(overlord_mode)
		_store_difficulty(embark_dialog.difficulty)  # the one place to change it: at embark time, not during the mission
		if GameState.campaign_folder != "":
			_store_track_positions(embark_dialog.track_positions)  # the same for monster movement
		elif DebugSession.active():
			DebugSession.set_track(embark_dialog.track_positions)  # playing from the mission editor: the Play menu's switch
		player_weapons = await embark_dialog.ask_loadouts(player_roster)
		player_trinkets = embark_dialog.chosen_trinkets.duplicate(true)
		_set_ground_decor_visible(true)
		hud.set_view_buttons_visible(true)
		if DebugSession.active():
			DebugSession.save_party(player_roster, player_weapons, player_trinkets)
	interaction_dock.set_roster(player_roster)
	interaction_dock.hero_weapons = player_weapons

	_runtime = MissionRuntime.new(mission)
	_runtime.hero_trinkets = player_trinkets
	_runtime.sync_builtins(current_round, player_roster.size())
	# the difficulty chosen on the embark screen (a campaign game keeps its own, a single mission uses the player setting; a resumed save restores its own below)
	_runtime.set_difficulty(GameState.campaign_difficulty if GameState.campaign_folder != "" else PlayerSettings.mission_difficulty)
	# position tracking is a campaign option (single missions never track positions) - and a switch of the Play menu when playing from the editor
	_runtime.track_positions = (GameState.campaign_folder != "" and GameState.campaign_track_positions) or (GameState.campaign_folder == "" and DebugSession.active() and DebugSession.track())
	_runtime.dialog = dialog
	_runtime.world_flush_requested.connect(_on_world_flush_requested)
	_runtime.spots_requested.connect(_on_spots_requested)
	_runtime.monsters_changed.connect(func():
		monster_display.refresh_monsters(_runtime.monsters)
		hud.monster_sidebar.set_monsters(_runtime.monsters)
	)
	_runtime.monster_defeated.connect(_on_monster_defeated)
	_runtime.monster_hurt.connect(_on_monster_defeated)  # the same queue: its own effects run once no dialog is open
	_runtime.allies_changed.connect(interaction_dock.refresh_allies)
	interaction_dock.ally_clicked.connect(_show_ally)
	_runtime.monsters_woke.connect(_on_monsters_woke)
	_runtime.loot_collected.connect(_on_loot_collected)
	_runtime.brooch_defeated.connect(_on_brooch_defeated)
	_runtime.skull_kill.connect(_on_skull_kill)
	interaction_dock.mission_runtime = _runtime
	_setup_feat_tracker()
	_runtime.recipe_state = _campaign_state  # null outside a campaign: random recipes then ignore the inventory
	_runtime.party_roster = player_roster
	if resume_save != null and not resume_save.hero_numbers.is_empty():
		_runtime.hero_numbers = resume_save.hero_numbers.duplicate()
	else:
		_runtime.assign_hero_numbers(player_roster)  # [hero1], [hero2]... in the texts (HeroTags)
	var voice_first := ExpressivePrerender.queue_mission(mission, dialog.characters, dialog.fits_small_dialog, _runtime.hero_text, _runtime.hero_order())
	interaction_dock.monster_display = monster_display
	interaction_dock.monster_sidebar = hud.monster_sidebar
	hud.monster_sidebar.covered_provider = _map_covered
	if resume_save == null:
		for variable_name in GameState.campaign_mission_inputs:
			_runtime.preset_variable(variable_name, GameState.campaign_mission_inputs[variable_name])
	if resume_save != null:
		# Everything the mission resource itself doesn't already carry via its
		# own in-place mutation (see SaveGame.gd's own doc) - variables, the
		# monster registry, and which DAG branch is currently active.
		current_round = resume_save.current_round
		current_checkpoint = resume_save.current_checkpoint
		if resume_save.mission == null:
			progress_outcome["report"].append_array(_runtime.restore_variables_checked(resume_save.runtime_variables))
			_runtime.world_log.assign(progress_outcome["world"])
		else:
			_runtime.load_variables_state(resume_save.runtime_variables)
		_runtime.collected_loot = resume_save.collected_loot.duplicate()
		_runtime.wound_health_override = resume_save.wound_health_override
		_runtime.restore_monsters(resume_save.monsters)
		_runtime.track_positions = resume_save.track_positions
		if DebugSession.active() and GameState.campaign_folder == "":
			_runtime.track_positions = DebugSession.track()  # the Play menu's switch also counts for a snapshot
		_runtime.load_hero_positions(resume_save.hero_positions)
		_camera_calibrations = resume_save.camera_calibrations.duplicate(true)
		_runtime.hero_attacks_made = resume_save.hero_attacks_made.duplicate()
		_runtime.hero_attacks_round = resume_save.hero_attacks_round.duplicate()
		_runtime.hero_interactions_round = resume_save.hero_interactions_round.duplicate()
		_runtime.brooch_spawned = resume_save.brooch_spawned
		_runtime.hero_times_targeted = resume_save.hero_times_targeted.duplicate()
		_runtime.hero_wounds = resume_save.hero_wounds.duplicate()
		_runtime.sync_wound_count()
		_runtime.hero_injuries = resume_save.hero_injuries.duplicate()
		_runtime.part_trigger_counts = resume_save.part_trigger_counts.duplicate()
		_runtime.affliction_bonus_round = resume_save.affliction_bonus_round
		interaction_dock.refresh_wounds(_runtime.hero_wounds)
		for saved_ally in resume_save.allies:
			_runtime.allies.append(saved_ally)
		_runtime.sync_allies()
		var dropped_objectives := _runtime.load_current_objective_ids(resume_save.current_objective_ids)
		if dropped_objectives > 0 and resume_save.mission == null:
			progress_outcome["report"].append(tr("%d of the current objectives no longer exist.") % dropped_objectives)
		journal.entries = resume_save.journal_entries
	if debug_panel != null:
		debug_panel.runtime = _runtime

	# Name labels over everything a hero can interact with right now (parented
	# to layered_map, so they hide with the world in the M monster view).
	interaction_labels = InteractionLabels.new()
	interaction_labels.layered_map = layered_map
	interaction_labels.runtime = _runtime
	layered_map.add_child(interaction_labels)

	stage_highlight = StageHighlight.new()
	stage_highlight.layered_map = layered_map
	stage_highlight.mission = mission
	layered_map.add_child(stage_highlight)

	los_mode = LineOfSightMode.new()
	los_mode.layered_map = layered_map
	los_mode.mission = mission
	layered_map.add_child(los_mode)
	hud.toggle_line_of_sight = func() -> bool:
		los_mode.set_active(not los_mode.active)
		return los_mode.active

	# Position tracking (a campaign option): tokens for every hero and monster, dragged by the table.
	if _runtime.track_positions:
		position_board = PositionBoard.new()
		position_board.layered_map = layered_map
		position_board.mission = mission
		position_board.runtime = _runtime
		position_board.blocked_provider = func() -> bool: return los_mode.active or monster_display.visible
		layered_map.add_child(position_board)
		interaction_dock.position_board = position_board  # a hero dropped on a monster token attacks it
		if resume_save != null and _runtime.hero_positions.is_empty():
			# a snapshot taken without tracking: the heroes start on the start squares (drag them to where the figures are)
			position_board.place_heroes_on(_all_figures(), mission.player_start_cells_of(mission.active_table_id))

	# Typed commands ("attack green bandit") - the stand-in for voice control,
	# see VoiceCommandParser/PlayerCommandRunner.
	_command_runner = PlayerCommandRunner.new()
	_command_runner.runtime = _runtime
	_command_runner.dock = interaction_dock
	_command_runner.dialog = dialog
	_command_runner.roster = player_roster
	_command_runner.labels = interaction_labels
	_command_runner.end_phase = _voice_end_phase
	_command_runner.set_monster_view = _set_monster_display_visible
	var command_input := CommandInput.new()
	dialog.get_parent().add_child(command_input)
	dialog.get_parent().move_child(command_input, dialog.get_index())  # keep the modal dialog above it
	command_input.command_entered.connect(_command_runner.run)

	# Hands-free: "hey DM, attack green bandit" through the microphone (needs
	# the Godot Whisper addon, see VoiceListener; otherwise just a status line).
	var voice_listener := VoiceListener.new()
	dialog.get_parent().add_child(voice_listener)
	dialog.get_parent().move_child(voice_listener, dialog.get_index())
	voice_listener.command_heard.connect(_command_runner.run)
	voice_listener.vocabulary_provider = interaction_labels.spoken_names  # object names help recognition
	voice_listener.monster_name_provider = func() -> Array:
		var names: Array = []
		for monster in _runtime.monsters:
			if monster.custom_name != "" and not names.has(monster.custom_name):
				names.append(monster.custom_name)
		return names
	voice_listener.weapon_name_provider = func() -> Array:
		var names: Array = []
		for weapons: Array in player_weapons.values():
			for weapon: Weapon in weapons:
				if not names.has(weapon.weapon_name):
					names.append(weapon.weapon_name)
		return names
	voice_listener.context_prompt_provider = dialog.voice_prompt
	voice_listener.dialog_open_provider = func() -> bool: return dialog.visible  # skip "hey DM" while answering a dialog

	# Voice SETUP UI (Enable checkbox, "Show voice hints", device/mode, the
	# download button) now lives in its own dialog, opened from the Gear
	# menu's "Options" - see VoiceSettingsDialog.gd's own class doc for the
	# VoiceListener/dialog split. It now owns every write to
	# dialog.voice_hints_enabled itself (combining is_enabled() with its own
	# "Show voice hints" checkbox), so voice_ready connects to IT instead of
	# writing to dialog directly here.
	var voice_settings := VoiceSettingsDialog.new()
	dialog.get_parent().add_child(voice_settings)
	voice_settings.voice_listener = voice_listener
	voice_settings.dialog = dialog
	voice_settings.game_languages = mission.offered_languages()
	if GameState.campaign_folder != "":  # a campaign game: the campaign's own languages (its save game holds the language)
		var campaign := CampaignIO.load_campaign(GameState.campaign_folder)
		if campaign != null:
			voice_settings.game_languages = campaign.offered_languages()
	voice_settings.game_language = LText.reading_order()[0] if not LText.reading_order().is_empty() else "en"
	voice_settings.game_language_changed = _set_game_language
	PlayerSettings.ui_language_changed.connect(func(): _refresh_objective_label())
	voice_listener.voice_ready.connect(func(_ready: bool): voice_settings._update_dialog_hints())
	hud.open_voice_settings = voice_settings.open
	hud.save_requested = save_game

	voice_listener.start()
	interaction_dock.game_over_requested.connect(_on_game_over_requested)
	dialog.encounter_shown_changed.connect(_on_encounter_shown_changed)
	interaction_dock.objectives_progressed.connect(_on_objectives_progressed)
	_refresh_objective_label()

	if not DebugSession.skipping():
		await VoicePrepScreen.wait_for(dialog.get_parent(), voice_first)  # expressive voices: the first stage's lines rendered before it starts
	if resume_save != null and not resume_save.overlord.is_empty():
		overlord_mode = int(resume_save.overlord.get("mode", Overlord.Mode.OFF))
	await _start_overlord(resume_save.overlord if resume_save != null else {})
	if resume_save == null:
		# Before players are placed, tell the table what physical pieces the
		# starting room needs and reveal it - see show_stage(). Whichever
		# group contains the tile under a player_spawn_cells entry, found via
		# MissionData.find_starting_group_ids(); a mission with no groups
		# authored (or no group under its spawn cells) contributes nothing
		# here, same as before this feature existed.
		await _show_table_setup(true)  # where on the real table to build the start, and where the camera goes
		for group_id in mission.find_starting_group_ids():
			await show_stage(group_id)

		# Round 1's first entry into Player phase IS "players spawn" - the app
		# doesn't track real player positions (see claude.md's Story layer
		# section), so there's no digital spawn step beyond this: highlight the
		# authored starting area (if any), wait for confirmation, then remove
		# it - players place their tokens on it themselves.
		if not await _advance_to(RoundCheckpoint.Checkpoint.BEFORE_PLAYER_PHASE):
			return
		await _show_spawn_area_and_confirm()
		objective_label.visible = true
		await _brew_basket_boons()
		await _enter_player_phase()
	else:
		# Resuming: BEFORE_PLAYER_PHASE and PLAYER_PHASE for THIS round both
		# already fired earlier, before the game was saved - _show_player_phase_ui()
		# (not _enter_player_phase()) rebuilds the screen state without
		# refiring either checkpoint, so no trigger can double-apply across
		# a save/reload.
		objective_label.visible = true
		_refresh_objective_label()
		_show_player_phase_ui()
		if not resume_save.camera_view.is_empty():
			camera.import_view(resume_save.camera_view)
		if debug_panel != null and resume_save.mission == null:
			debug_panel.toast(tr("Snapshot loaded - round %d") % current_round)
			var report: Array[String] = progress_outcome["report"]
			if not report.is_empty():
				var make_report := func() -> String: return tr("The snapshot was put on the edited mission, but:\n- ") + "\n- ".join(report)
				await dialog.ask_ok(make_report, true, false, "Snapshot")


## The Gear menu's "Save" item (hud.save_requested) - builds a SaveGame from
## everything currently live (see that class's own doc for the split between
## what the mission resource already carries and what this adds) and writes
## it under user://saves/. Timestamped filename, same "no separate naming
## UI, just never overwrite silently" convention CreatorAutosave.gd's own
## backups already use - not literally shared code (that one is a two-tier
## rotating autosave; a game save is a deliberate, kept snapshot, no rotation).
func save_game() -> void:
	var save := _build_save(false)
	var path := "user://saves/%s_%s.tres" % [mission.mission_name if mission.mission_name != "" else "untitled", save.saved_at]
	if MissionIO.save_game(save, path):
		await dialog.ask_ok("Saved.")
	else:
		await dialog.ask_ok("Failed to save - see the Output panel for details.")


## Everything the Player holds, as a SaveGame. A normal save embeds the mission (see below); a debug SNAPSHOT holds none, only
## the progress to put on the mission as the editor has it when the snapshot is loaded (MissionProgress).
func _build_save(snapshot: bool) -> SaveGame:
	var save := SaveGame.new()
	if snapshot:
		save.progress = MissionProgress.capture(mission, _runtime.world_log)
		save.camera_view = camera.export_view()
	else:
		# A deep copy, NOT the live `mission` itself - the live one was loaded from
		# a mission file, so it still carries that file's resource_path, and
		# ResourceSaver writes any sub-resource that has a path as an external
		# REFERENCE to that file instead of embedding it. The save would then
		# hold none of the in-place progress (revealed groups, fired triggers,
		# used actions, removed/moved pieces) - loading it silently re-read the
		# pristine mission. A duplicate has no path, so it embeds.
		save.mission = mission.duplicate(true)
	save.current_round = current_round
	save.current_checkpoint = current_checkpoint
	save.player_roster = player_roster.duplicate()
	save.hero_numbers = _runtime.hero_numbers.duplicate()
	save.player_weapons = player_weapons.duplicate(true)
	save.player_trinkets = player_trinkets.duplicate(true)
	save.runtime_variables = _runtime.get_variables_state()
	save.collected_loot = _runtime.collected_loot.duplicate()
	save.wound_health_override = _runtime.wound_health_override
	var monster_dicts: Array[Dictionary] = []
	for monster in _runtime.monsters:
		monster_dicts.append(monster.to_dict())
	save.monsters = monster_dicts
	save.track_positions = _runtime.track_positions
	save.overlord = _overlord.to_dict() if _overlord != null else {}
	save.hero_positions = _runtime.hero_positions_state()
	for ally in _runtime.allies:
		save.allies.append(ally.duplicate(true))
	save.camera_calibrations = _camera_calibrations.duplicate(true)
	save.hero_attacks_made = _runtime.hero_attacks_made.duplicate()
	save.hero_attacks_round = _runtime.hero_attacks_round.duplicate()
	save.hero_interactions_round = _runtime.hero_interactions_round.duplicate()
	save.brooch_spawned = _runtime.brooch_spawned
	save.hero_times_targeted = _runtime.hero_times_targeted.duplicate()
	save.hero_wounds = _runtime.hero_wounds.duplicate()
	save.hero_injuries = _runtime.hero_injuries.duplicate()
	save.part_trigger_counts = _runtime.part_trigger_counts.duplicate()
	save.affliction_bonus_round = _runtime.affliction_bonus_round
	save.current_objective_ids = _runtime.get_current_objective_ids()
	save.journal_entries = journal.entries.duplicate(true)

	var d := Time.get_datetime_dict_from_system()
	save.saved_at = "%04d%02d%02d-%02d%02d%02d" % [d.year, d.month, d.day, d.hour, d.minute, d.second]
	return save


# ---------------------------------------------------------------- debug session (see DebugSession)

## Snapshots can be taken in the player phase with no dialog open - the same moments a normal Save allows, since a resume
## always continues in the player phase.
func _snapshot_allowed() -> bool:
	return _runtime != null and current_checkpoint == RoundCheckpoint.Checkpoint.PLAYER_PHASE and not dialog.visible \
		and end_phase_button.visible and not end_phase_button.disabled


func take_snapshot(slot: String, quiet: bool = false) -> bool:
	if not GameState.debug_session:
		return false
	if not _snapshot_allowed():
		if not quiet:
			debug_panel.toast("A snapshot can be taken in the player phase, with no dialog open.")
		return false
	var save := _build_save(true)
	if not MissionIO.save_game(save, DebugSession.slot_path(_snapshot_key, slot)):
		if not quiet:
			debug_panel.toast("The snapshot could not be saved - see the Output panel.")
		return false
	if not quiet:
		debug_panel.toast(tr("Snapshot '%s' taken (round %d).") % [slot, current_round])
	return true


## Rolls back by reloading the Player scene onto the slot - it works whatever is open or pending at the moment.
func restore_snapshot(slot: String) -> void:
	if not GameState.debug_session:
		return
	if not DebugSession.slot_exists(_snapshot_key, slot):
		debug_panel.toast(tr("Snapshot '%s' is empty.") % slot)
		return
	Narrator.stop()
	GameState.load_save_path = DebugSession.slot_path(_snapshot_key, slot)
	get_tree().reload_current_scene()


## Back to the Creator with the editor's mission (and its undo history and camera) as it was; an automatic snapshot "auto"
## is taken first when that is possible, so "Play from snapshot > Auto" continues where you left.
func return_to_editor(take_auto: bool = true) -> void:
	if take_auto:
		take_snapshot("auto", true)
	GameState.editor_returning = true
	Narrator.stop()
	get_tree().change_scene_to_file(GameState.CREATOR_SCENE)


## No-op if the mission doesn't have a spawn area authored - not every
## mission needs this yet (see MissionData.player_spawn_cells).
## Brew Basket: at the start of the mission its wearer gains a random consumable (usable in this mission only - nothing goes to the inventory) and,
## on the "+" side, 2 random common crafting materials for the party (kept like loot).
func _brew_basket_boons() -> void:
	if DebugSession.skipping() or not ConsumableData.available():
		return
	for wearer in _runtime.trinket_wearers("TRINKET2_ID"):
		var pool: Array[String] = []
		for entry in ConsumableData.all():
			if not entry["upgraded"]:
				pool.append(str(entry["id"]))
		if pool.is_empty():
			return
		var hero_name := HeroCatalog.slot_name(int(wearer["slot"]))
		var consumable_id: Variant = pool.pick_random()
		var found: Dictionary = {}
		var upgraded: bool = wearer["upgraded"]
		if upgraded:
			for i in 2:
				var key: String = LootMaterials.COMMON.pick_random()
				found[key] = int(found.get(key, 0)) + 1
			_runtime.add_loot(found, [], [])
		var make_basket := func() -> String:
			var lines: Array[String] = [tr("%s's Brew Basket provides a random consumable:") % hero_name, ConsumableData.usable_notice([consumable_id])]
			if upgraded:
				lines.append(tr("\nAlso some crafting materials for the party: %s.") % MissionRuntime.loot_summary(found, [], []))
			return "\n".join(lines)
		await dialog.ask_ok(make_basket, true, false, "Brew Basket", null, null, true)


func _show_spawn_area_and_confirm(new_table: bool = false) -> void:
	var start_cells := mission.player_start_cells_of(mission.active_table_id)
	if position_board != null:
		# tracking positions: the heroes get a token on the start squares, which the table adjusts to where it puts the figures
		position_board.place_heroes_on(_all_figures(), start_cells, new_table)
	if start_cells.is_empty() or DebugSession.skipping():
		return
	layered_map.set_spawn_overlay_cells(start_cells)
	layered_map.set_spawn_overlay_visible(true)
	_frame_camera_on_spawn_area()
	if position_board != null:
		await dialog.ask_ok(tr("Place your hero figures in the highlighted area, on the squares of their tokens. Drag a token to move it, then confirm."), false)
	else:
		await dialog.ask_ok("Place your player figures in the highlighted area, then confirm.", false)
	layered_map.set_spawn_overlay_visible(false)


## The scene's own starting Camera3D transform is just wherever it happened
## to be left in the editor - fine once the table is actually playing (free
## look takes over from there), but it can easily leave the spawn area out
## of frame entirely, or sitting too close to tell where it actually is
## relative to the rest of the map. Jumps to the spawn cells' own centroid
## instead, with a distance scaled to the spawn area's bounding radius (not
## a single fixed distance regardless of size) so a small authored area
## doesn't get an unnecessarily distant view and a large one still fits.
func _frame_camera_on_spawn_area() -> void:
	var corners: Array[Vector3] = []
	for cell in mission.player_start_cells_of(mission.active_table_id):
		corners.append_array(layered_map.get_tile_square_world_corners(cell))
	if corners.is_empty():
		return

	var centroid := Vector3.ZERO
	for corner in corners:
		centroid += corner
	centroid /= corners.size()

	var radius := 0.0
	for corner in corners:
		radius = max(radius, corner.distance_to(centroid))

	if PlayerSettings.auto_camera_to_spawns:
		camera.jump_to(centroid, max(SPAWN_VIEW_MIN_DISTANCE, radius * SPAWN_VIEW_RADIUS_MULTIPLIER))


## MOVE_OBJECT: the authored target is a tile-square coordinate. For a
## single-tile-square piece the origin cell is a pivot on the tile's far
## corner, so a rotated piece's origin is shifted (see
## FootprintRegistry.origin_shift_1x1()) - apply the same shift here so the
## piece lands IN the target tile, exactly like placing/moving it in the
## Creator does, rather than swinging into a neighbouring tile.
func _apply_object_move(move: Dictionary) -> void:
	if move.has("offset"):
		_apply_floor_move(move["id"], move["offset"])
		return
	var node := mission.find_node_by_id(move["id"])
	if node == null:
		push_warning("MOVE_OBJECT references an unknown object '%s' - skipped" % move["id"])
		return
	if move.has("by"):  # MOVE_OBJECT_BY: from where it is now
		if not (node is InteractableEntry or node is TilePlacement):
			push_warning("MOVE_OBJECT_BY: '%s' is not a placed piece - skipped" % move["id"])
			return
		if node is TilePlacement and (node as TilePlacement).layer == TilePlacement.Layer.FLOOR:
			_apply_floor_move(move["id"], move["by"])
			return
		var by: Vector3i = move["by"]
		var step := Vector3i(by.x * FootprintRegistry.CELLS_PER_TILE, by.y, by.z * FootprintRegistry.CELLS_PER_TILE)
		if layered_map.move_node(move["id"], node.get("origin_cell") + step):
			_runtime.world_log.append(MissionProgress.move_entry(mission.find_node_by_id(move["id"])))
		else:
			push_warning("MOVE_OBJECT_BY: '%s' could not move by %s (the place is taken) - skipped" % [move["id"], by])
		return
	var target := FootprintRegistry.tile_square_to_fine_far_corner(move["cell"])
	var origin: Vector3i = node.get("origin_cell")
	var mesh_name: String = str(node.get("mesh_item_name"))
	if FootprintRegistry.allows_fine_placement(mesh_name):
		# a pillar goes to the far corner of the target square (pillars stand where four squares meet)
		target = FootprintRegistry.pillar_origin_at_corner(mesh_name, target)
	var grid: GridMap = layered_map.prop_grid
	if node is TilePlacement:
		grid = layered_map.floor_grid if (node as TilePlacement).layer == TilePlacement.Layer.FLOOR else layered_map.underlay_grid
	var shift := FootprintRegistry.origin_shift_1x1(mesh_name, grid.get_basis_with_orthogonal_index(int(node.get("orientation"))))
	if layered_map.move_node(move["id"], target - shift):
		_runtime.world_log.append(MissionProgress.move_entry(node))


## MOVE_FLOOR_TILE: the tile and the props on it move (LayeredMap.move_floor_tile()); then the hero and monster figures standing on it (all
## their squares on the tile, at its level), the monster spawn tiles and the highlight squares on it move by the same offset. Every moved
## piece is noted in the world log (a snapshot replays them as ordinary moves).
func _apply_floor_move(id: String, offset: Vector3i) -> void:
	var result := layered_map.move_floor_tile(id, offset)
	if result.is_empty():
		push_warning("MOVE_FLOOR_TILE: floor tile '%s' could not move by %s (unknown, not a floor tile, or the place is taken) - skipped" % [id, offset])
		return
	for node: OutlineNode in result["moved"]:
		_runtime.world_log.append(MissionProgress.move_entry(node))
	var squares: Array[Vector3i] = result["squares"]
	# tile squares (1-based x / z) of things drawn on the board
	var one_based: Dictionary = {}
	for square in squares:
		one_based[Vector3i(square.x + 1, square.y, square.z + 1)] = true
	for spawn in mission.monster_spawns:  # (the Player draws neither: nothing to refresh)
		for index in spawn.cells.size():
			if one_based.has(spawn.cells[index]):
				spawn.cells[index] += offset
	for area in mission.highlight_areas:
		for index in area.cells.size():
			if one_based.has(area.cells[index]):
				area.cells[index] += offset
	if not _runtime.track_positions:
		return
	var on_tile := func(anchor: Vector3i, size: int) -> bool:
		for square in MonsterMovement.block(anchor, size):
			if not squares.has(square):
				return false
		return true
	for slot: int in _runtime.hero_positions.keys():
		var square: Vector3i = _runtime.hero_positions[slot]
		if on_tile.call(square, 1):
			_runtime.set_hero_position(slot, square + offset)
	for monster in _runtime.monsters:
		if monster.placed and on_tile.call(monster.position, monster.size):
			_runtime.set_monster_position(monster, monster.position + offset)


## SHOW_OBJECT / HIDE_OBJECT: switches a piece's `visible` flag (and notes it, see MissionRuntime.world_log).
func _set_objects_visible(ids: Array[String], make_visible: bool) -> void:
	var changed := false
	for id in ids:
		var node := mission.find_node_by_id(id)
		if node == null or node.visible == make_visible:
			continue
		node.visible = make_visible
		_runtime.world_log.append(MissionProgress.show_entry(node) if make_visible else MissionProgress.hide_entry(node))
		changed = true
	if changed:
		layered_map.repaint_visible_entries()


## REMOVE_OBJECT: takes a piece off the board (and notes it, see MissionRuntime.world_log).
func _remove_object(id: String) -> void:
	var node := mission.find_node_by_id(id)
	if node == null:
		return
	_runtime.world_log.append(MissionProgress.remove_entry(node))
	layered_map.remove_node(id)


## SPAWN_MONSTERS effect, in two steps: (1) tell the table which monsters
## to take out of the box (grouped, e.g. "2x Wolf"), then (2) show those
## monsters as figures on the map at their spawn tiles - monster N on tile
## N of the MonsterSpawn, so the tile positions themselves are never
## revealed, only the figures - with an OK button to confirm they've been
## placed. A 2x2 monster (size_units 2, the Centurion) uses its tile as its
## far corner and covers the tiles toward -X/-Z (FootprintRegistry's
## footprint convention). Monsters beyond the spawn's tile count are listed
## as having no free tile.
## The hero (slot) wearing the basic Tarnished Brooch, -1 if nobody does or the Brooch is out of the game in this campaign.
func _brooch_wearer() -> int:
	if _campaign_brooch == null:
		return -1
	for slot in player_trinkets:
		var worn: Dictionary = player_trinkets[slot]
		if str(worn.get("id", "")) == TrinketData.BROOCH_ID and not bool(worn.get("upgraded", false)):
			return int(slot)
	return -1


## The Brooch's monster appears with the FIRST monsters of the mission - once per mission, and once per chapter (a retried mission does not
## spawn it again, so the counter cannot be farmed). It is appended to `spawned`; returns the sentence for the "Monsters appear" popup ("" = none).
func _spawn_brooch_monster(spawned: Array[RuntimeMonster]) -> String:
	var wearer := _brooch_wearer()
	if wearer < 0 or _runtime.brooch_spawned or GameState.campaign_folder == "":
		return ""
	var state := _live_campaign_state()
	if state == null or state.brooch_spawned_chapters.has(GameState.campaign_chapter_id):
		return ""
	if _campaign_brooch.base_archetype == null or MonsterDisplay.find_monster(_campaign_brooch.folder).is_empty():
		return ""
	var template: MonsterTemplate = _campaign_brooch.duplicate(true)
	var registered := _runtime.register_monster(template)
	_runtime.brooch_spawned = true  # even without a free chip: it does not get a second try in this mission
	state.brooch_spawned_chapters.append(GameState.campaign_chapter_id)
	CampaignIO.save_state(state)
	if registered == null:
		return ""
	registered.brooch_target = true
	registered.brooch_wearer = wearer
	spawned.append(registered)
	return tr("Tarnished Brooch: %s (%s chip) appears too. %s must defeat it.") % [MonsterDisplay.find_monster(registered.folder)["name"], MonsterChip.display_name(registered.chip), HeroCatalog.slot_name(wearer)]


## The wearer defeated the Brooch's monster: one more defeat on the campaign's counter (saved at once - a lost or abandoned mission still counts),
## the third unlocks the "+" side.
func _on_brooch_defeated(_monster: RuntimeMonster) -> void:
	if GameState.campaign_folder == "":
		return
	var state := _live_campaign_state()
	if state == null:
		return
	var was_upgraded := state.upgraded_cards.has(TrinketData.BROOCH_ID)
	var count := state.add_brooch_defeat()
	CampaignIO.save_state(state)
	var unlocked := not was_upgraded and state.upgraded_cards.has(TrinketData.BROOCH_ID)
	var make_text := func() -> String:
		if unlocked:
			return tr("Tarnished Brooch: %d of %d. The Brooch is unlocked as its + side from the next mission on!") % [count, TrinketData.BROOCH_DEFEATS_NEEDED]
		return tr("Tarnished Brooch: %d of %d.") % [mini(count, TrinketData.BROOCH_DEFEATS_NEEDED), TrinketData.BROOCH_DEFEATS_NEEDED]
	var quiet := 0
	while quiet < 3:
		await get_tree().process_frame
		quiet = quiet + 1 if not dialog.visible else 0
	await dialog.ask_ok(make_text, true, false, "Tarnished Brooch")  # (this also writes it to the quest log)


## Undying Skull: the first (first or second on "+") time a wearer defeats an enemy TYPE the wearer gains a unique recipe - the most expensive
## weapon recipe for a weapon type they use that the party does not have yet. Counted per enemy type for the whole campaign and saved at once.
func _on_skull_kill(monster: RuntimeMonster, slot: int) -> void:
	var worn: Dictionary = _runtime.hero_trinkets.get(slot, {})
	var allowed := 2 if bool(worn.get("upgraded", false)) else 1
	var state: CampaignState = null
	if GameState.campaign_folder != "":
		state = _live_campaign_state()
	var count := 0
	var recipe_id := ""
	if state != null:
		count = state.bump_skull_count(monster.folder)
	else:
		count = int(_runtime.skull_counts.get(monster.folder, 0)) + 1
		_runtime.skull_counts[monster.folder] = count
	if count > allowed:
		if state != null:
			CampaignIO.save_state(state)
		return
	var chooser := state if state != null else CampaignState.new()
	recipe_id = chooser.pick_skull_recipe(slot)
	if state != null:
		if recipe_id != "":
			state.owned_recipes.append(recipe_id)
		CampaignIO.save_state(state)
	var type_name := str(MonsterDisplay.find_monster(monster.folder).get("name", monster.folder))
	var hero_name := HeroCatalog.slot_name(slot)
	var recipe_name := RecipeData.label(RecipeData.find(recipe_id)) if recipe_id != "" else ""
	var only_campaigns := state == null
	var make_text := func() -> String:
		var text := tr("Undying Skull: %s defeated a %s for the %s time.") % [hero_name, type_name, tr("first") if count == 1 else tr("second")]
		if recipe_id == "":
			text += tr(" There is no recipe left to gain.")
		else:
			text += tr(" %s gains a unique recipe: %s.") % [hero_name, recipe_name]
			if only_campaigns:
				text += tr(" (Only campaigns keep recipes.)")
		return text
	var quiet := 0
	while quiet < 3:
		await get_tree().process_frame
		quiet = quiet + 1 if not dialog.visible else 0
	await dialog.ask_ok(make_text, true, false, "Undying Skull")  # (this also writes it to the quest log)


## Position tracking: each spawned monster gets the square of its spawn tile (in order, like the figures are placed). The spawn tile is
## 1-based and the far corner of a large base; positions are 0-based lowest corners.
func _set_spawn_positions(spawned: Array[RuntimeMonster], spawn: MonsterSpawn) -> void:
	if not _runtime.track_positions or spawn == null:
		return
	var board := MonsterMovement.build_board(mission, layered_map.held_back)
	for i in mini(spawned.size(), spawn.cells.size()):
		var size_tiles := int(round(MonsterDisplay.find_monster(spawned[i].folder).get("size_units", 1.0)))
		var anchor := spawn.cells[i]
		_runtime.set_monster_position(spawned[i], MonsterMovement.settle(board, Vector3i(anchor.x - size_tiles, anchor.y, anchor.z - size_tiles)))


func _run_monster_spawn(request: Dictionary) -> void:
	var spawn := mission.find_node_by_id(request["spawn_id"]) as MonsterSpawn
	if spawn == null and not request.has("self"):
		push_warning("SPAWN_MONSTERS references an unknown monster spawn '%s' - skipped" % request["spawn_id"])
		return
	var templates: Array = request["monsters"]
	if templates.is_empty():
		return

	# Register every spawned monster first (random colour chip, see
	# MissionRuntime.register_monster()) - the dialogs below tell the table
	# which chip goes on which figure. A monster with no valid chip left is
	# not registered/placed.
	var spawned: Array[RuntimeMonster] = []
	var no_chip: Array[String] = []
	var no_base: Array[String] = []
	for template: MonsterTemplate in templates:
		if MonsterDisplay.find_monster(template.folder).is_empty():
			push_warning("SPAWN_MONSTERS lists unknown monster '%s' - skipped" % template.folder)
			continue
		if template.base_archetype == null:
			no_base.append(MonsterDisplay.find_monster(template.folder)["name"])
			continue
		var registered := _runtime.register_monster(template)
		if registered == null:
			no_chip.append(MonsterDisplay.find_monster(template.folder)["name"])
			continue
		spawned.append(registered)
	_runtime.mark_spawn_batch(spawned, request)  # one group: they share their wake rules and wake together
	var brooch_line := _spawn_brooch_monster(spawned)
	if spawned.is_empty() and no_chip.is_empty() and no_base.is_empty():
		return

	if request.has("self"):
		spawn = _runtime.self_spawn_area(request, spawned, MonsterMovement.build_board(mission, layered_map.held_back))
	_set_spawn_positions(spawned, spawn)  # the tokens, also when a fast debug start skips the dialogs below
	if DebugSession.skipping():
		var skipped := tr("%d monster(s) spawned.") % spawned.size()
		if not no_chip.is_empty() or not no_base.is_empty():
			skipped += " Not spawned: %s." % ", ".join(no_chip + no_base)
		debug_panel.toast(skipped)
		return

	# Step 1 - what to take out of the box, one line per monster with its
	# chip colour. Uses the generic TYPE name (Bandit, Zealot, ...) - custom
	# names are story flavour and mean nothing for finding the miniature.
	var lines: Array[String] = ["Take these monsters out of the box:"]
	for monster in spawned:
		lines.append(tr("%s - %s chip") % [MonsterDisplay.find_monster(monster.folder)["name"], MonsterChip.display_name(monster.chip)])
	if brooch_line != "":
		lines.append("\n" + brooch_line)
	if bool(request.get("unaware", false)) and not spawned.is_empty():
		lines.append("\n" + tr("They have not noticed the heroes: they stay where they are until something wakes them."))
	if not no_chip.is_empty():
		lines.append("No colour chip left for: %s - not spawned." % ", ".join(no_chip))
	if not no_base.is_empty():
		lines.append("No base template for: %s - not spawned (fix the mission in the Creator)." % ", ".join(no_base))
	await dialog.ask_ok("
".join(lines), true, false, "Monsters appear")
	if spawned.is_empty():
		return

	if request.has("self") and spawn.cells.is_empty():  # only the name of the place is known
		var place := str(request["self"].get("place", ""))
		await dialog.ask_ok(tr("Put it where %s stood.") % place if place != "" else tr("Put it next to a hero."))
		return

	# Step 2 - figures (with their chips) on the map.
	var tile_corners := layered_map.get_tile_square_world_corners(Vector3i.ZERO)
	var tile_size: float = tile_corners[0].distance_to(tile_corners[1])
	var holder := MonsterDisplay.new()
	holder.standalone = true
	# Sized relative to the M-view stand (a 1-unit base = ~85% of a tile),
	# at 275% of that so the figures - which have no plinth on the map -
	# read clearly (1.5x and 4.5x were tried and judged too small/too big).
	holder.scale = Vector3.ONE * (tile_size * 0.85 * SPAWN_FIGURE_SCALE / MonsterDisplay.BASE_SIZE.x)
	add_child(holder)

	var placed_centers: Array[Vector3] = []
	var unplaced: Array[String] = []
	for i in spawned.size():
		var monster := spawned[i]
		var info := MonsterDisplay.find_monster(monster.folder).duplicate()
		info["name"] = monster.display_name()
		if i >= spawn.cells.size():
			unplaced.append(MonsterDisplay.find_monster(monster.folder)["name"])
			continue
		var size_tiles := int(round(info.get("size_units", 1.0)))
		var anchor := spawn.cells[i]
		var min_corners := layered_map.get_tile_square_world_corners(anchor - Vector3i(size_tiles - 1, 0, size_tiles - 1))
		var max_corners := layered_map.get_tile_square_world_corners(anchor)
		var center := (min_corners[0] + max_corners[2]) * 0.5
		placed_centers.append(center)
		holder.place_stand(center / holder.scale.x, info, i, MonsterChip.color(monster.chip))

	if not placed_centers.is_empty():
		var centroid := Vector3.ZERO
		for c in placed_centers:
			centroid += c
		centroid /= placed_centers.size()
		var radius := 0.0
		for c in placed_centers:
			radius = max(radius, c.distance_to(centroid))
		if PlayerSettings.auto_camera_to_spawns:
			camera.jump_to(centroid, max(SPAWN_VIEW_MIN_DISTANCE, (radius + tile_size) * SPAWN_VIEW_RADIUS_MULTIPLIER))

	var place_text := "Place the monsters on the map as shown."
	if not unplaced.is_empty():
		place_text += "
No free spawn tile for: %s - place them next to the others." % ", ".join(unplaced)
	await dialog.ask_ok(place_text, false)
	holder.queue_free()


## HIGHLIGHT_AREA: lights up the squares of a highlight area on the map and tells the table what to do (normally: place a figure on one of them).
## The dialog does not dim the screen so the table can still look around; the squares go out again when it is confirmed. The app does not track
## where the figure ends up - like everything about positions, the table does that.
func _run_highlight(request: Dictionary) -> void:
	var area := mission.find_node_by_id(str(request["area_id"])) as HighlightArea
	if area == null or area.cells.is_empty():
		push_warning("HIGHLIGHT_AREA references a highlight area that is missing or has no squares ('%s') - skipped" % request["area_id"])
		return
	if DebugSession.skipping():
		debug_panel.toast(tr("%d square(s) highlighted.") % area.cells.size())
		return
	_on_spots_requested(area.cells)
	await dialog.ask_ok(func() -> String: return _runtime.highlight_text(request), false, false, "Placement")
	layered_map.clear_spots()


## Lights up these tile squares on the map and looks at them (with "auto camera"); an empty list puts the lights out.
func _on_spots_requested(cells: Array[Vector3i]) -> void:
	if cells.is_empty():
		layered_map.clear_spots()
		return
	if monster_display.visible:
		_set_monster_display_visible(false)  # the squares are on the map
	layered_map.show_spots(cells)
	if not PlayerSettings.auto_camera_to_spawns:
		return
	var corners: Array[Vector3] = []
	for cell in cells:
		corners.append_array(layered_map.get_tile_square_world_corners(cell))
	var centroid := Vector3.ZERO
	for corner in corners:
		centroid += corner
	centroid /= corners.size()
	var radius := 0.0
	for corner in corners:
		radius = maxf(radius, corner.distance_to(centroid))
	camera.jump_to(centroid, maxf(SPAWN_VIEW_MIN_DISTANCE, radius * SPAWN_VIEW_RADIUS_MULTIPLIER))


## TEMPORARY - "M" toggles the monster display mockup on/off so it can
## actually be seen in a running Player, since no real combat trigger
## exists yet to switch views on its own (see MonsterDisplay.gd's own doc).
## Remove/replace once something real drives this.
func _unhandled_input(event: InputEvent) -> void:
	if GameState.debug_session and event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_F9:
			take_snapshot("quick")
			return
		elif event.keycode == KEY_F10:
			restore_snapshot("quick")
			return
		elif event.keycode == KEY_E and event.is_command_or_control_pressed():
			return_to_editor()
			return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
		_set_monster_display_visible(not monster_display.visible)
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and not monster_display.visible and _runtime != null \
			and (los_mode == null or not los_mode.active) and not dialog.visible:
		# a click on a monster card on the side opens its manage dialog, like clicking the monster in the monster view
		var card_monster := hud.monster_sidebar.monster_at(event.position)
		if card_monster != null:
			monster_manage_dialog.open(card_monster, _runtime)
		else:
			interaction_dock.show_description_at(event.position)
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and monster_display.visible and _runtime != null:
		# Clicking a monster in the monster view opens its manage dialog (damage/heal,
		# conditions) - changes outside combat, see MonsterManageDialog.
		var clicked := monster_display.monster_at(event.position)
		if clicked != null:
			monster_manage_dialog.open(clicked, _runtime)


## Swaps which "scene" is rendered while leaving every CanvasLayer UI child
## (InteractionDock, Dialog, labels, buttons, ...) completely untouched -
## they already render independently on top regardless of what's in the 3D
## scene behind them. Only one Camera3D should ever be `current` at a time;
## also pauses whichever FreeLookCamera ISN'T currently shown (both the
## world one and, since 2026-09-16, MonsterDisplay's own) so its _input()
## doesn't react to right-click-drag while off-screen
## (FreeLookCamera._input() fires unconditionally for every node that
## defines it, per claude.md's own Hard-won lessons).
func _set_monster_display_visible(shown: bool) -> void:
	monster_display.visible = shown
	layered_map.visible = not shown
	monster_display.camera.current = shown
	monster_display.camera.set_process_input(shown)
	monster_display.camera.set_process_unhandled_input(shown)
	camera.current = not shown
	camera.set_process_input(not shown)
	camera.set_process_unhandled_input(not shown)
	if hud != null:
		hud.set_active_view(shown)


func _on_back_button_pressed() -> void:
	_exit_mission({})


## Leaves the mission: back to the campaign screen with `result` ({} = abandoned) when it was
## played as a campaign chapter (GameState.campaign_folder), else to the main menu.
func _exit_mission(result: Dictionary) -> void:
	if GameState.debug_session:
		return_to_editor()
		return
	if GameState.campaign_folder != "":
		GameState.campaign_result = result
		get_tree().change_scene_to_file(GameState.CAMPAIGN_SCENE)
	else:
		get_tree().change_scene_to_file(menu_scene_path)


## A plain flat red theme for the "End Phase" button (no real art - see
## PlayerHud.gd's own class doc for why nothing here uses copyrighted game
## assets), called once from _ready(). `disabled` gets its own dimmer style
## since Godot's default StyleBoxFlat override doesn't otherwise change look
## on disabled - without this the button would look identically pressable
## while genuinely disabled (see _ready()'s own hiding/disabling of it).
##
## A pointy concave-arc `ConcaveBorderBox` sibling was tried here 2026-10-01
## ("make the end phase button with an edge so it looks a bit like our
## general style") and reverted the same day ("revert the end phase
## button, with border i mean like the buttons in the combat view (cancel
## for example)") - the actual ask was the flat bordered-rect look
## CombatView's own `_big_button()` (Confirm/Cancel) already uses, not the
## arced badge shape. Back to a plain `StyleBoxFlat` per state, just now
## matching that exact pattern (lightened border colour, `border_width`
## 3, `corner_radius` 4) instead of the flatter single-colour style this
## had before either round.
func _style_end_phase_button() -> void:
	var color := Color(0.55, 0.12, 0.1)
	for state in ["normal", "hover", "pressed"]:
		var s := StyleBoxFlat.new()
		s.bg_color = color.lightened(0.15) if state == "hover" else color
		s.border_color = color.lightened(0.4)
		s.set_border_width_all(3)
		s.set_corner_radius_all(4)
		end_phase_button.add_theme_stylebox_override(state, s)
	var disabled_color := Color(0.3, 0.28, 0.27)
	var disabled := StyleBoxFlat.new()
	disabled.bg_color = disabled_color
	disabled.border_color = disabled_color.lightened(0.4)
	disabled.set_border_width_all(3)
	disabled.set_corner_radius_all(4)
	end_phase_button.add_theme_stylebox_override("disabled", disabled)
	end_phase_button.add_theme_color_override("font_color", Color.WHITE)
	end_phase_button.add_theme_color_override("font_color_disabled", Color(0.7, 0.68, 0.65))


## Shows only the CURRENTLY ACTIVE objective node(s)' descriptions, via
## MissionRuntime.get_current_objective_descriptions() - NOT mission's full
## DAG. Used to read mission.objectives (the DAG's static roots) directly
## and show every root's description unconditionally, which spoiled any
## branch/leaf the players hadn't actually reached yet. Re-called after
## every checkpoint transition (_advance_to()) and every prop action
## (PlayerInteractionController.objectives_progressed) since either can
## advance the DAG frontier mid-game, not just once at mission start.
var _last_objective_text := ""


## The player picked another language for this game (Options, a moment the game can be saved): the reading order changes, a campaign
## save keeps it, and what is on screen from the game's texts is shown again. The quest log re-reads its entries when it is opened.
func _set_game_language(code: String) -> void:
	var order: Array[String] = [code]
	for preferred in PlayerSettings.preferred_languages:
		if not order.has(preferred):
			order.append(preferred)
	LText.set_preferred(order)
	if GameState.campaign_folder != "":
		var campaign_state := _live_campaign_state()
		if campaign_state != null:
			campaign_state.language = code
			CampaignIO.save_state(campaign_state)
	_last_objective_text = ", ".join(_runtime.get_current_objective_descriptions(true))  # (not a new objective: no log entry)
	_refresh_objective_label()
	monster_display.refresh_monsters(_runtime.monsters)
	hud.monster_sidebar.set_monsters(_runtime.monsters)


## The difficulty picked on the embark screen is remembered: in the campaign save of a campaign game (its next mission suggests it) and always
## as the player's last choice, which a single mission or a new campaign suggests. (It cannot be changed once the mission has started.)
func _store_difficulty(value: int) -> void:
	value = Difficulty.clamped(value)
	if GameState.campaign_folder != "":
		GameState.campaign_difficulty = value
		var campaign_state := _live_campaign_state()
		if campaign_state != null:
			campaign_state.difficulty = value
			CampaignIO.save_state(campaign_state)
	if PlayerSettings.mission_difficulty != value:
		PlayerSettings.mission_difficulty = value
		PlayerSettings.save_settings()


## Position tracking chosen at embark time: kept in the campaign save, so the next mission starts with it.
func _store_track_positions(on: bool) -> void:
	GameState.campaign_track_positions = on
	var campaign_state := _live_campaign_state()
	if campaign_state != null and campaign_state.track_positions != on:
		campaign_state.track_positions = on
		CampaignIO.save_state(campaign_state)


func _store_overlord_mode(value: int) -> void:
	var campaign_state := _live_campaign_state() if GameState.campaign_folder != "" else null
	if campaign_state != null:
		if campaign_state.overlord_mode != value:
			campaign_state.overlord_mode = value
			CampaignIO.save_state(campaign_state)
	elif DebugSession.active():
		DebugSession.set_overlord_mode(value)


# ---------------------------------------------------------------- the overlord (optional, see Overlord)

var overlord_mode: int = Overlord.Mode.OFF
var _overlord: Overlord  ## null = nobody plays the overlord
var _overlord_server: OverlordServer


func _start_overlord(saved: Dictionary) -> void:
	if overlord_mode == Overlord.Mode.OFF:
		_runtime.set_variable("overlord_available", false)  # (a save may say otherwise)
		return
	_overlord = Overlord.new(overlord_mode, _runtime, player_roster)
	if not saved.is_empty():
		_overlord.load_dict(saved)
	else:
		_overlord.xp += mission.overlord_xp + (_campaign_state.experience if _campaign_state != null else 0)
	if overlord_mode != Overlord.Mode.PLAYER:
		if saved.is_empty():
			await _overlord.prepare_hand()
		return
	_overlord_server = OverlordServer.new()
	_overlord_server.overlord = _overlord
	add_child(_overlord_server)
	if not _overlord_server.start():
		await dialog.ask_ok("The overlord's page could not be opened. The app plays the overlord this time.")
		_overlord_to_app()
		if saved.is_empty():
			await _overlord.prepare_hand()
		return
	hud.overlord_button.visible = true
	hud.open_overlord_phone = _open_overlord_phone
	await _connect_overlord()
	if _overlord != null and saved.is_empty():
		await _overlord.prepare_hand()


## Shows the address and the code until the overlord's phone is there. Whoever waits in vain can let the app play or go without.
func _connect_overlord() -> void:
	var close := func(): dialog.close_with(-2)
	_overlord_server.joined.connect(close)
	var answer := await dialog.ask_choice(_overlord_address_text(), [tr("Let the app play the overlord"), tr("Play without an overlord")], [], false)
	_overlord_server.joined.disconnect(close)
	if answer == 0:
		_overlord_to_app()
	elif answer == 1:
		_overlord_to_app()
		_overlord.stop()
		_overlord = null


func _overlord_address_text() -> String:
	var addresses := _overlord_server.addresses()
	var text := tr("The overlord needs a phone on the same Wi-Fi as this computer. Open this address in its browser:") + "\n\n"
	text += ("\n" + tr("or") + " ").join(addresses) if not addresses.is_empty() else tr("(no network found)")
	if _overlord_server.is_taken():
		return text + "\n\n" + tr("The phone that was the overlord before goes on by itself. For another phone: Gear menu > Overlord phone.")
	return text + "\n\n" + tr("Code: %s") % _overlord_server.code() + "\n\n" + tr("If the phone cannot open it, allow the app in this computer's firewall.")


## The phone's part is over: the app chooses the cards from now on.
func _overlord_to_app() -> void:
	overlord_mode = Overlord.Mode.APP
	_overlord.mode = Overlord.Mode.APP
	hud.overlord_button.visible = false
	_overlord_server.queue_free()
	_overlord_server = null


## Gear menu > Overlord phone: another phone, or the same one that lost its place.
func _open_overlord_phone() -> void:
	if dialog.visible or _overlord_server == null:
		return
	if await dialog.ask_yes_no(tr("Give the overlord's place to another phone? The phone that has it now is out.")):
		_overlord_server.new_code()
		await _connect_overlord()


## Before the heroes move: the overlord plays a card face down (or none).
func _overlord_turn() -> void:
	if _overlord == null:
		return
	_overlord.begin_turn()
	await _overlord.choose()
	await _overlord.tell_regroup()
	await _overlord_reveal(Overlord.Moment.NOW)


## Turns the overlord's card over when this is its moment.
func _overlord_reveal(moment: int) -> void:
	if _overlord != null:
		await _overlord.resolve(moment)
		await drain_world_queues()


## The phase label sits right under the objective label, however many lines that has (the optional objectives made it longer than the fixed slot
## the label used to have, so the two overlapped).
func _place_phase_label() -> void:
	var top := objective_label.offset_top + objective_label.get_combined_minimum_size().y + 4.0
	phase_label.offset_top = top
	phase_label.offset_bottom = top + 22.0


func _refresh_objective_label() -> void:
	var descriptions := _runtime.get_current_objective_descriptions()
	var optionals := _runtime.get_current_optional_objectives()
	if descriptions.is_empty() and optionals.is_empty():
		objective_label.text = ""
		_place_phase_label.call_deferred()
		return
	# [lb] escapes a literal "[" - a mission-authored description could
	# otherwise contain one and get misread as a BBCode tag.
	var plain := ", ".join(descriptions)
	# the log gets an entry when the objective changes, not each time a counter in its text does ($1 remaining)
	var key := ", ".join(_runtime.get_current_objective_descriptions(true))
	if key != _last_objective_text:
		_last_objective_text = key
		journal.add("Objective", [func() -> String: return ", ".join(_runtime.get_current_objective_descriptions())])
	var body := plain.replace("[", "[lb]")
	var text := "[color=#8ecae6][b]%s[/b][/color]\n%s" % [tr("Current Objective:"), body] if not descriptions.is_empty() else ""
	if not optionals.is_empty():
		text += ("\n" if text != "" else "") + "[color=#8ecae6][b]%s[/b][/color]" % tr("Optional:")
		for optional: Dictionary in optionals:
			var line := str(optional["text"]).replace("[", "[lb]")
			text += ("\n[color=#8fd18f]✓ %s[/color]" % line) if optional["achieved"] else ("\n• %s" % line)
	objective_label.text = text
	_place_phase_label.call_deferred()


## Tells the table which optional objectives were just completed (a popup, and a quest log entry; with a debug fast start only the entry).
func _show_optional_completions() -> void:
	for optional in _runtime.drain_pending_optional_completions():
		var builder := func() -> String: return tr("Optional objective completed:\n%s") % _runtime.objective_text(optional)
		if DebugSession.skipping():
			journal.add("Optional objective", [builder])
		else:
			await dialog.ask_ok(builder, true, false, "Optional objective")
	_refresh_objective_label()


## Reveals a MissionGroup as part of play - the "Show Stage" effect (see
## Effect.Type.SHOW_STAGE and MissionRuntime.apply_effect()). Used both
## automatically at game start (for the starting room, see _ready() above)
## and for an authored Show Stage effect firing mid-game (see
## drain_pending_stage_reveals() calls below) - one mechanism, not a
## special case either way. Idempotent: a group already visible (already
## revealed) is a silent no-op, so a duplicate starting-group id or a
## re-fired trigger can't show the setup dialog twice.
func show_stage(group_id: String) -> void:
	var group := _find_group(group_id)
	if group == null or group.visible:
		return
	# Flip FIRST - MissionData.is_effectively_visible()'s ancestor walk
	# needs to see this group as visible when get_stage_requirements()
	# below checks this group's own (now-reachable) descendants.
	var before := _visible_nodes()
	group.visible = true
	_runtime.world_log.append(MissionProgress.reveal_entry(group))
	await _announce_pieces(_stage_pieces(before), group.reference_name)
	await _camera_new_squares()


## Tells the table which physical pieces to place, one page per level and kind, revealing them on the map as each page is read (used by a stage
## reveal and by a table switch). `new_pieces` are the nodes that just became visible (_stage_pieces()); they must not be painted yet.
func _announce_pieces(new_pieces: Array[Dictionary], area_name: String) -> void:
	# Reveal piece by piece while the table is told how to set them up, one
	# level at a time (lowest first); within a level: overlays (underlays),
	# then floor tiles, then pillars, then props. One page per (level, kind).
	var order := ["underlay", "floor", "pillar", "prop"]
	var bucket_labels := {"underlay": "Overlays", "floor": "Floor tiles", "pillar": "Pillars", "prop": "Props"}
	var levels: Array[int] = []
	for piece in new_pieces:
		if not levels.has(piece["level"]):
			levels.append(piece["level"])
	levels.sort()
	var pages: Array[String] = []
	var page_builders: Array = []  # the same pages as builders, for the quest log (once per language, see LogText)
	var page_keys: Array[Dictionary] = []  # {level, bucket} per page
	for level in levels:
		for bucket in order:
			var counts: Dictionary = {}
			for piece in new_pieces:
				if piece["level"] == level and piece["bucket"] == bucket:
					counts[piece["mesh"]] = counts.get(piece["mesh"], 0) + 1
			if counts.is_empty():
				continue
			var lines: Array[String] = []
			for mesh_name in counts:
				# Floor tiles are unique pieces - no "1x" prefix.
				lines.append(str(mesh_name) if bucket == "floor" else "%dx %s" % [counts[mesh_name], mesh_name])
			var level_n: int = level
			var bucket_n: String = bucket
			var lines_n := lines.duplicate()
			var make_page := func() -> String:
				var level_text := tr("Level %d - ") % level_n if levels.size() > 1 else ""
				var shown_name: String = area_name if area_name != "" else tr("a new area")
				return tr("Setting up '%s'\n%s%s - place these as shown:\n%s") % [shown_name, level_text, tr(bucket_labels[bucket_n]), "\n".join(lines_n)]
			pages.append(make_page.call())
			page_builders.append(make_page)
			page_keys.append({"level": level, "bucket": bucket})

	if not pages.is_empty() and not DebugSession.skipping():
		# Page index of a piece (its level + kind); pieces on later pages stay held back.
		var page_of := func(piece: Dictionary) -> int:
			for i in page_keys.size():
				if page_keys[i]["level"] == piece["level"] and page_keys[i]["bucket"] == piece["bucket"]:
					return i
			return -1
		var show_upto := func(index: int) -> void:
			layered_map.held_back.clear()
			var shown: Array = []
			for piece in new_pieces:
				var page: int = page_of.call(piece)
				if page > index:
					layered_map.held_back[piece["node"]] = true
				elif page == index:
					shown.append(piece)
			layered_map.repaint_visible_entries()
			# Outline what this page is about (floor tiles also get their name).
			stage_highlight.show_pieces(shown, page_keys[index]["bucket"] == "floor")
		await dialog.ask_narrative(pages, func() -> String: return tr("Setting up %s") % (area_name if area_name != "" else tr("a new area")), false, show_upto, false, page_builders)
	stage_highlight.clear()
	layered_map.held_back.clear()
	layered_map.repaint_visible_entries()


## Every currently visible floor/underlay/prop node -> true (the node is the key).
func _visible_nodes() -> Dictionary:
	var result := {}
	for n in mission.floor_placements:
		if mission.is_effectively_visible(n):
			result[n] = true
	for n in mission.underlay_placements:
		if mission.is_effectively_visible(n):
			result[n] = true
	for n in mission.interactables:
		if mission.is_effectively_visible(n):
			result[n] = true
	return result


## The nodes that became visible since `before` (a _visible_nodes() snapshot),
## as {node, bucket, mesh, level} - bucket "underlay"/"floor"/"pillar"/"prop".
func _stage_pieces(before: Dictionary) -> Array[Dictionary]:
	var pieces: Array[Dictionary] = []
	for n in _visible_nodes():
		if before.has(n):
			continue
		var bucket := "prop"
		if n is TilePlacement:
			bucket = "underlay" if mission.underlay_placements.has(n) else "floor"
		elif FootprintRegistry.allows_fine_placement(n.mesh_item_name):
			bucket = "pillar"
		pieces.append({"node": n, "bucket": bucket, "mesh": n.mesh_item_name, "level": n.origin_cell.y})
	return pieces


## SWITCH_TABLE: resets the physical table to another Table (see MissionTable). The old Table's pieces go back in the box (nothing of it is painted any
## more), the monsters are removed (their places belonged to the old Table), then the new Table is set up page by page like a stage reveal and the
## heroes are placed on its start squares. Variables, objectives, loot, wounds and the round carry over. `table_id` is a MissionTable id or Effect.MAIN_TABLE.
## The setup sheet (TableSetupSheet): where on the real table to build the start of the active Table, and where the table camera
## goes. `automatic` = shown by itself before the first stage is built (skipped when the player turned that off, and in a debug fast
## start); from the Gear menu it always opens.
func _show_table_setup(automatic: bool) -> void:
	if automatic and (not PlayerSettings.show_table_setup or DebugSession.skipping()):
		return
	if _setup_sheet == null:
		_setup_sheet = TableSetupSheet.new()
		dialog.get_parent().add_child(_setup_sheet)
	var fov := Vector2.ZERO
	if _camera_calibrations.has(mission.active_table_id):
		var calibration := CameraCalibration.from_dict(_camera_calibrations[mission.active_table_id])
		if calibration.valid and calibration.focal > 0.0:
			var half := calibration.image_size * 0.5 / calibration.focal
			fov = Vector2(minf(half.x, half.y), maxf(half.x, half.y))
	await _setup_sheet.open_sheet(mission, fov)


## True while a full-screen page covers the map (the monster cards then hide: they belong to the map view only).
## The Heroes / feats screen of a campaign mission (full screen; the monster cards hide while it is open).
var _growth_dialog: HeroGrowthDialog

## An encounter (Effect.Type.ENCOUNTER) is full screen like combat: the hero portraits, the monster cards and the rest of the HUD go
## away while it is up and come back as they were.
var _hidden_for_encounter: Array[CanvasItem] = []


func _on_encounter_shown_changed(shown: bool) -> void:
	if shown:
		for item: CanvasItem in [interaction_dock, hud, end_phase_button]:
			if item != null and item.visible and not _hidden_for_encounter.has(item):
				item.visible = false
				_hidden_for_encounter.append(item)
	else:
		for item in _hidden_for_encounter:
			if is_instance_valid(item):
				item.visible = true
		_hidden_for_encounter.clear()


func _map_covered() -> bool:
	if dialog.encounter_shown():
		return true
	if dialog.combat_view_shown():
		return true
	if _growth_dialog != null and _growth_dialog.visible:
		return true  # the full-screen Heroes / feats screen
	if _setup_sheet != null and _setup_sheet.visible:
		return true
	if _calibration_dialog != null and _calibration_dialog.visible:
		return true
	return embark_dialog != null and embark_dialog.visible


## The squares the placed monsters stand on (a large monster's four), for the table camera.
func _monster_squares() -> Array:
	var squares: Array = []
	for monster in _runtime.monsters:
		if monster.placed:
			squares.append_array(MonsterMovement.block(monster.position, monster.size))
	return squares


## The "Where are the heroes?" step with a calibrated table camera: takes a photo, finds the heroes (FigureTracker) and moves their
## tokens there. Returns the text of the step's dialog (the plain one without a camera, or when the photo fails).
func _camera_suggestion() -> String:
	var plain := tr("Where are the heroes? Drag each hero token to the square its figure stands on, then confirm.")
	_camera_photo = null
	var tracker: FigureTracker = _trackers.get(mission.active_table_id)
	if tracker == null or not tracker.is_ready() or not TableCamera.is_configured() or _table_camera == null:
		return plain
	var before := phase_label.text
	phase_label.text = tr("Taking a photo of the table...")
	var answer := await _table_camera.take_photo()
	phase_label.text = before
	if not answer["ok"]:
		return tr("The table camera could not take a photo: %s") % answer["error"] + "\n" + plain
	_camera_photo = answer["image"]
	var squares: Dictionary = MissionSight.build(mission, layered_map.held_back)["squares"]
	var last := {}
	for slot in player_roster:
		if _runtime.hero_positions.has(slot):
			last[slot] = _runtime.hero_positions[slot]
	var found := tracker.propose(_camera_photo, squares, last, _monster_squares())
	var unsure: Array[String] = []
	for slot in found:
		var guess: Dictionary = found[slot]
		if guess["found"] and guess["square"] != _runtime.hero_positions.get(slot):
			_runtime.set_hero_position(slot, guess["square"])
		if not guess["sure"]:
			unsure.append(HeroCatalog.slot_name(slot))
	var text := tr("The camera has put the hero tokens where it sees the figures. Check them, drag any token that is wrong, then confirm.")
	if not unsure.is_empty():
		text += "\n" + tr("Not sure about: %s.") % ", ".join(unsure)
	return text


## The player confirmed the hero tokens: the camera learns from this round's photo (the empty squares and every hero's look).
func _camera_confirmed() -> void:
	var tracker: FigureTracker = _trackers.get(mission.active_table_id)
	if tracker == null or _camera_photo == null:
		return
	var squares: Dictionary = MissionSight.build(mission, layered_map.held_back)["squares"]
	tracker.learn(_camera_photo, squares, _runtime.hero_positions.duplicate(), _monster_squares())
	_camera_photo = null


## A stage was just built: the camera photographs it before anybody walks in, so it knows what its squares look like empty.
func _camera_new_squares() -> void:
	var tracker: FigureTracker = _trackers.get(mission.active_table_id)
	if tracker == null or not tracker.is_ready() or not TableCamera.is_configured() or _table_camera == null or DebugSession.skipping():
		return
	var before := phase_label.text
	phase_label.text = tr("Taking a photo of the new area...")
	var answer := await _table_camera.take_photo()
	phase_label.text = before
	if answer["ok"]:
		tracker.add_new_squares(answer["image"], MissionSight.build(mission, layered_map.held_back)["squares"])


## The Gear menu's "Table camera": takes a photo with the table camera and lets the player calibrate it on the board as it is on
## the table now (CameraCalibrationDialog). The result is kept for the active Table.
func _open_table_camera() -> void:
	if not TableCamera.is_configured():
		await dialog.ask_ok(tr("Set up the table camera first: Options > Table camera."))
		return
	if dialog.visible:
		return
	if _table_camera == null:
		_table_camera = TableCamera.new()
		add_child(_table_camera)
	if _calibration_dialog == null:
		_calibration_dialog = CameraCalibrationDialog.new()
		dialog.get_parent().add_child(_calibration_dialog)
	var squares: Dictionary = MissionSight.build(mission, layered_map.held_back)["squares"]
	var cards := CameraCalibrationDialog.hazard_cards(mission, layered_map.held_back)
	var existing: CameraCalibration = null
	if _camera_calibrations.has(mission.active_table_id):
		existing = CameraCalibration.from_dict(_camera_calibrations[mission.active_table_id])
	var result := await _calibration_dialog.run(squares, _table_camera, existing, null, cards)
	if result != null:
		_camera_calibrations[mission.active_table_id] = result.to_dict()
		# the calibration photo is the first picture of the board: what the squares nobody stands on look like (the heroes' looks are
		# learned at the first confirmed "Where are the heroes?", when their figures surely stand on their tokens' squares)
		var tracker := FigureTracker.new(result)
		tracker.learn(_calibration_dialog.photo, squares, _runtime.hero_positions.duplicate(), _monster_squares(), false)
		_trackers[mission.active_table_id] = tracker


func _switch_table(table_id: String) -> void:
	var target := "" if table_id == Effect.MAIN_TABLE else table_id
	if target == mission.active_table_id or (target != "" and mission.find_table(target) == null):
		if target != "" and mission.find_table(target) == null:
			push_warning("SWITCH_TABLE points at an unknown table '%s' - skipped" % table_id)
		return
	var table_name := tr("the main table") if target == "" else mission.find_table(target).reference_name
	if table_name == "":
		table_name = tr("a new table")
	stage_highlight.clear()
	layered_map.held_back.clear()
	if not DebugSession.skipping():
		await dialog.ask_ok(func() -> String: return tr("The table is reset!\nTake everything off the table and put the pieces back in the box. Next you set up '%s'.") % table_name, true, false, "Table", null, null, true)
	_runtime.clear_monsters()
	mission.active_table_id = target
	_runtime.world_log.append(MissionProgress.table_entry(target, table_name))
	# the new Table's pieces are all new to the table: nothing is painted until its pages reveal them
	var new_pieces := _stage_pieces({})
	for piece in new_pieces:
		layered_map.held_back[piece["node"]] = true
	layered_map.repaint_visible_entries()
	_rebuild_bounding_box()
	await _show_table_setup(true)
	await _announce_pieces(new_pieces, table_name)
	for group_id in mission.find_starting_group_ids():
		await show_stage(group_id)
	await _show_spawn_area_and_confirm(true)
	_refresh_objective_label()


func _find_group(group_id: String) -> MissionGroup:
	for group in mission.groups:
		if group.id == group_id:
			return group
	return null


## Just below the floor-level plane, so underlay hazards (drawn at floor level) still show.
const GROUND_Y := -0.05


## A huge, subtle cracked-concrete ground under the whole map. Child of
## layered_map so it hides with the world in the monster view. Texture:
## ambientCG "Concrete036" (CC0, https://ambientcg.com/a/Concrete036).
## Ground plane + bounding box (+ label), hidden while the table picks
## heroes/weapons (see _ready()).
var _ground_decor: Array[Node3D] = []
var _ground: MeshInstance3D  ## the big map ground; lit inside the play area, in shadow outside it
var _fog: MeshInstance3D  ## fog drifting along the edge of the play area (only with the game's cloud texture)


func _set_ground_decor_visible(shown: bool) -> void:
	for n in _ground_decor:
		n.visible = shown


## The Player has no sky: what shows past the ground is the background colour, black here so the fog around the play area runs out into
## complete darkness. Without an environment Godot takes the AMBIENT light from the clear colour too, and the floors are lit almost only by
## ambient light (the scene's light shines along the ground), so the ambient light is set explicitly to the colour it always had.
func _set_black_sky() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = ProjectSettings.get_setting("rendering/environment/defaults/default_clear_color", Color(0.3, 0.3, 0.3, 1.0))
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)


## The scene's own light shines horizontally along the ground, so the tops of tiles and props were lit by ambient light only and did not
## stand out from the table. This second light comes from above and to the side; it is a child of the layered map so it goes away with
## the world in the monster view (the figures there keep their lighting).
const KEY_LIGHT_ROTATION := Vector3(-58.0, -32.0, 0.0)
const KEY_LIGHT_ENERGY := 0.7


func _add_key_light() -> void:
	var light := DirectionalLight3D.new()
	light.rotation_degrees = KEY_LIGHT_ROTATION
	light.light_energy = KEY_LIGHT_ENERGY
	light.shadow_enabled = false
	layered_map.add_child(light)
	_ground_decor.append(light)


func _add_ground_floor() -> void:
	var ground := GroundFloor.create(GROUND_Y)
	layered_map.add_child(ground)
	_ground_decor.append(ground)
	_ground = ground
	_fog = PlayFog.create()  # null without the game's cloud texture: then there is simply no fog
	if _fog != null:
		layered_map.add_child(_fog)
		_ground_decor.append(_fog)


## Thickness (world units) of the bounding-box outline strips.
const BOUNDS_LINE_WIDTH := 0.06
## Start camera distance = half the area's diagonal x this.
const BOUNDS_VIEW_MULTIPLIER := 1.6


## A very light rectangle around the smallest tile-square area that holds
## everything in the mission (floors, underlays, props - including stages not
## revealed yet), so the table knows how much room to leave when building the
## map with physical pieces. Also labelled with its size in tiles.
var _bounds_nodes: Array[Node3D] = []  ## the outline and its label (rebuilt when the table is switched)


func _rebuild_bounding_box() -> void:
	for node in _bounds_nodes:
		_ground_decor.erase(node)
		node.queue_free()
	_bounds_nodes.clear()
	_add_bounding_box()


func _add_bounding_box() -> void:
	# only the Table that is on the table counts (every piece, revealed or not - but not the other Tables')
	var table_origins := {}
	for placement in mission.floor_placements:
		if mission.table_of(placement) == mission.active_table_id:
			table_origins[placement.origin_cell] = true
	for placement in mission.underlay_placements:
		if mission.table_of(placement) == mission.active_table_id:
			table_origins[placement.origin_cell] = true
	var table_props := {}
	for entry in mission.interactables:
		if mission.table_of(entry) == mission.active_table_id:
			table_props[entry.id] = true
	var cells: Array = []
	for occupied in [mission.floor_occupied_cells, mission.underlay_occupied_cells]:
		for cell: Vector3i in occupied:
			if table_origins.has(occupied[cell]):
				cells.append(cell)
	for cell: Vector3i in mission.occupied_cells:
		for owner: String in mission.prop_owners_at(cell):
			if table_props.has(owner):
				cells.append(cell)
				break
	if cells.is_empty():
		return
	var min_x := 1 << 30
	var min_z := 1 << 30
	var max_x := -(1 << 30)
	var max_z := -(1 << 30)
	for c: Vector3i in cells:
		min_x = mini(min_x, c.x)
		min_z = mini(min_z, c.z)
		max_x = maxi(max_x, c.x)
		max_z = maxi(max_z, c.z)
	# Snap outward to whole tile squares (fine cell c covers [c, c+1) of them).
	var cpt := FootprintRegistry.CELLS_PER_TILE
	var tile_min_x := floori(float(min_x) / cpt)
	var tile_min_z := floori(float(min_z) / cpt)
	var tile_max_x := floori(float(max_x) / cpt) + 1
	var tile_max_z := floori(float(max_z) / cpt) + 1
	var grid: GridMap = layered_map.floor_grid
	var origin: Vector3 = grid.map_to_local(Vector3i(tile_min_x * cpt, 0, tile_min_z * cpt))
	var tile_size := Vector2(cpt * grid.cell_size.x, cpt * grid.cell_size.z)
	var size := Vector2((tile_max_x - tile_min_x) * tile_size.x, (tile_max_z - tile_min_z) * tile_size.y)

	# Start zoomed out on the whole game area.
	var center := Vector3(origin.x + size.x / 2.0, 0.0, origin.z + size.y / 2.0)
	camera.jump_to(grid.to_global(center), maxf(size.length() * 0.5 * BOUNDS_VIEW_MULTIPLIER, 8.0))

	var w := BOUNDS_LINE_WIDTH
	var y := 0.01
	var x0 := origin.x
	var z0 := origin.z
	var x1 := origin.x + size.x
	var z1 := origin.z + size.y
	# the play area is lit, the ground around it falls into shadow (both grids and the ground sit at the same origin in layered_map)
	# the lit stage reaches a margin past the board, the shadow and the fog sit out there
	var lit_area := Rect2(x0, z0, size.x, size.y).grow(GroundFloor.PLAY_MARGIN)
	GroundFloor.set_play_area(_ground, lit_area)
	PlayFog.set_area(_fog, lit_area)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Four strips just outside the area, so tiles never cover them.
	for r in [
		Rect2(x0 - w, z0 - w, size.x + 2 * w, w),
		Rect2(x0 - w, z1, size.x + 2 * w, w),
		Rect2(x0 - w, z0, w, size.y),
		Rect2(x1, z0, w, size.y),
	]:
		var a := Vector3(r.position.x, y, r.position.y)
		var b := Vector3(r.end.x, y, r.position.y)
		var c := Vector3(r.end.x, y, r.end.y)
		var d := Vector3(r.position.x, y, r.end.y)
		for v in [a, b, c, a, c, d]:
			st.add_vertex(v)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1, 1, 1, 0.35)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var box := MeshInstance3D.new()
	box.mesh = st.commit()
	box.material_override = mat
	box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grid.add_child(box)
	_ground_decor.append(box)
	_bounds_nodes.append(box)

	var label := Label3D.new()
	label.text = tr("%d x %d tiles") % [tile_max_x - tile_min_x, tile_max_z - tile_min_z]
	label.modulate = Color(1, 1, 1, 0.5)
	label.rotation_degrees.x = -90
	label.pixel_size = 0.01
	label.position = Vector3(x0 + size.x / 2.0, y, z1 + 0.5)
	grid.add_child(label)
	_ground_decor.append(label)
	_bounds_nodes.append(label)


func _enter_player_phase() -> void:
	await _overlord_turn()
	if not await _advance_to(RoundCheckpoint.Checkpoint.PLAYER_PHASE):
		return
	_show_player_phase_ui()


## The checkpoint-independent half of _enter_player_phase() above - just the
## screen state for "the table is now free to act." Split out (2026-09-27)
## specifically so resuming a save doesn't have to re-fire the PLAYER_PHASE
## checkpoint to get here: that checkpoint already fired earlier THIS round,
## before the save happened, and refiring it on every resume (which used to
## happen unconditionally, since _enter_player_phase() was the only way in)
## could double-apply a non-one_shot trigger's effects - a real, no-longer-
## needed limitation this split removes outright, not just narrows.
## The big "Player Phase" / "Monster Phase" announcement (PhaseBanner).
var phase_banner: PhaseBanner
var monster_manage_dialog: MonsterManageDialog
## The hero and monster tokens of a campaign that tracks positions (null otherwise).
var position_board: PositionBoard

const PLAYER_PHASE_COLOR := Color(0.75, 0.88, 1.0)
const MONSTER_PHASE_COLOR := Color(0.95, 0.3, 0.25)


func _show_player_phase_ui() -> void:
	if not DebugSession.skipping():
		phase_banner.show_phase("Player Phase", PLAYER_PHASE_COLOR, PhaseSounds.player_phase())
	hud.set_save_enabled(true)  # redundant after _advance_to() itself, but this is resume's only path here
	phase_label.text = tr("Player phase - the overlord has played a card") if _overlord != null and _overlord.face_down != "" else tr("Player phase")
	darkness_overlay.visible = false
	end_phase_button.visible = true
	end_phase_button.disabled = false


## "End phase" by voice: exactly a press of the End Phase button, so it obeys
## the same rules (it's only enabled in the player phase).
func _voice_end_phase() -> void:
	if end_phase_button.disabled:
		await dialog.ask_ok("The phase can't be ended right now.")
		return
	end_phase_button.pressed.emit()


func _on_end_phase_button_pressed() -> void:
	_run_darkness_and_loop()


## Walks every remaining checkpoint for this round - after player phase,
## darkness itself, then after darkness - before looping back to a fresh
## player phase. Every checkpoint now actually fires triggers/checks
## objectives via _advance_to(); the loop bails out early (`return`) the
## moment one of those calls reports the game has ended.
func _run_darkness_and_loop() -> void:
	end_phase_button.disabled = true

	# Tracking positions: before the monsters act, the table makes sure every hero token stands where its figure stands.
	if position_board != null and not DebugSession.skipping():
		var text := await _camera_suggestion()
		await dialog.ask_ok(text, false)
		_camera_confirmed()

	if not await _advance_to(RoundCheckpoint.Checkpoint.AFTER_PLAYER_PHASE):
		return

	await _overlord_reveal(Overlord.Moment.PLAYER_END)

	if not await _advance_to(RoundCheckpoint.Checkpoint.BEFORE_DARKNESS_PHASE):
		return

	if not await _advance_to(RoundCheckpoint.Checkpoint.DARKNESS_PHASE):
		return
	phase_label.text = "Monster phase"
	darkness_overlay.visible = true
	# Announce the change of hands, and wait for it before the monsters act.
	phase_banner.show_phase("Monster Phase", MONSTER_PHASE_COLOR, PhaseSounds.monster_phase())
	if not DebugSession.skipping():
		await phase_banner.finished
	# Step 1 of the darkness phase: Time passes.
	await _run_time_passes()
	# Surprised monsters whose wake conditions now hold wake up (and the table is told) before anyone acts.
	_runtime.check_wake_conditions()
	await _flush_wake_notices()
	# Start of the monster phase: Afflicted monsters take their affliction damage.
	await _apply_affliction()
	await _overlord_reveal(Overlord.Moment.MONSTER_START)
	# Every live monster takes its turn (picks a target, attacks). With none alive a
	# short pause stands in so the phase change is still visible.
	if _runtime.monsters.is_empty():
		await get_tree().create_timer(darkness_phase_duration).timeout
	else:
		await _run_monster_attacks()

	# Last step of the darkness phase: Tactics - one monster prepares a special activation for the next round.
	await _run_tactics_step()

	# The round is over: feats about finishing a round are checked, and the round's records start afresh.
	if _feat_tracker != null:
		_feat_tracker.on_round_end()
		await _drain_feat_queue()

	# End of the monster phase: conditions only last a round (Doomed ones keep the rest).
	_runtime.end_monster_phase_conditions()
	if _overlord != null:
		_overlord.end_round()

	if not await _advance_to(RoundCheckpoint.Checkpoint.AFTER_DARKNESS_PHASE):
		return

	current_round += 1
	_runtime.sync_builtins(current_round, player_roster.size())
	if not await _advance_to(RoundCheckpoint.Checkpoint.BEFORE_PLAYER_PHASE):
		return
	await _enter_player_phase()


## "Time passes": the first step of the darkness phase. The heroes resolve infection and terror and may discard 1 fatigue;
## a prepared tactic can replace that text (Dark Prayer), and abilities can add lines (MissionRuntime.time_passes_notes).
func _run_time_passes() -> void:
	var replaced: Array[String] = []
	for monster in _runtime.monsters:
		var tactic := monster.current_tactic()
		if tactic != null and tactic.time_passes_text() != "":
			replaced.append(tactic.time_passes_text().replace("{0}", ""))
	var benefits: Array[String] = []  # picked once (random); Wanderer's Stone
	var wanderers := _runtime.trinket_level("TRINKET11_ID") > 0
	if wanderers:
		for slot in player_roster:
			benefits.append("%s: %s" % [HeroCatalog.slot_name(slot), TrinketBenefits.pick()])
	var notes: Array[String] = []
	for note in _runtime.time_passes_notes:
		notes.append(str(note))
	_runtime.time_passes_notes.clear()
	var make_text := func() -> String:
		var text := tr("Time passes.\n\n")
		text += "\n".join(replaced) if not replaced.is_empty() else tr("Resolve infection and terror. Each hero may discard 1 [fatigue].")
		# Wanderer's Stone: each hero may take the displayed alternate benefit instead of discarding the fatigue.
		if wanderers:
			text += tr("\n\nWanderer's Stone - each hero may choose their alternate benefit instead of discarding 1 [fatigue]:")
			for line in benefits:
				text += "\n" + line
		for note in notes:
			text += "\n" + note
		return text
	await dialog.ask_ok(make_text, true, false, "Time passes")


## The last step of the darkness phase: Tactics. One random monster that has tactics (and is not Confused) prepares one,
## unless a tactic is already waiting; the table gets its hint (never the tactic's name). The monster does it in the
## NEXT monster phase instead of its normal activation (_monster_tactic()).
func _run_tactics_step() -> void:
	var eligible: Array[RuntimeMonster] = []
	for monster in _runtime.monsters:
		if monster.prepared_tactic >= 0:
			return
		if not monster.tactics.is_empty() and not monster.unaware and not TargetRule.goes_for_anyone(monster) and not monster.conditions.has(MonsterCondition.Kind.CONFUSED):
			eligible.append(monster)
	if eligible.is_empty():
		return
	var chosen: RuntimeMonster = eligible.pick_random()
	chosen.prepared_tactic = randi() % chosen.tactics.size()
	_runtime.monsters_changed.emit()  # its card on the side lights up
	var hero_name := HeroCatalog.slot_name(player_roster.pick_random()) if not player_roster.is_empty() else tr("a hero")
	var chosen_tactic := chosen.current_tactic()
	var make_hint := func() -> String:
		var hint := chosen_tactic.hint_text(chosen.display_name(), hero_name)
		if hint == "":
			hint = tr("%s is up to something...") % chosen.display_name()
		return tr("Tactics") + "\n\n" + hint
	await dialog.ask_ok(make_hint, true, false, "Tactics")


## A monster with a prepared tactic does it instead of its normal activation: the same dialog as an attack, with the
## tactic's numbers and text; a test in the text is answered by the table (pass / fail) and the matching text is shown.
func _monster_tactic(monster: RuntimeMonster, who: String) -> void:
	var tactic := monster.current_tactic()
	monster.prepared_tactic = -1  # used up, whatever happens next
	_runtime.monsters_changed.emit()  # its card is calm again
	var slot := _runtime.choose_target(monster, _runtime.target_roster(player_roster), player_weapons)
	if slot < 0:
		return
	var hero_name := HeroCatalog.slot_name(slot)
	var damage := maxi(monster.effective_attack_power() + tactic.damage_offset, 0)
	var cfg := _turn_cfg(monster, tactic.tactic_name, hero_name, [tactic.activation_text(monster.display_name(), hero_name, damage)],
		_turn_stats(monster, damage, tactic.speed + monster.speed_round_bonus, tactic.attack_range, false))
	_offer_allies(cfg, slot)
	if not await _show_monster_dialog(monster, cfg, who, func() -> String: return tr("perform %s") % tactic.tactic_name):
		return
	if _chosen_ally >= 0:
		slot = _chosen_ally
		hero_name = HeroCatalog.slot_name(slot)
	var tactic_name := tactic.tactic_name
	var tactic_target := hero_name
	journal.add("Monster tactic", [func() -> String: return tr("%s performs %s against %s.") % [_who(monster), tactic_name, tactic_target]])
	await _ally_defends(slot, monster, damage)
	if tactic.has_test():
		var passed := await dialog.ask_yes_no(tr("Did %s pass the test?") % hero_name)
		var result := tactic.pass_text(monster.display_name(), hero_name) if passed else tactic.fail_text(monster.display_name(), hero_name)
		if result != "":
			var tactic_result := result
			await dialog.ask_ok(func() -> String: return tactic_result, true, false, "Tactic")


## The monsters' turn: every live monster with an attack takes its turn in registry
## order (_monster_attack()).
func _run_monster_attacks() -> void:
	# When the app moves the monsters the camera goes from monster to monster (_frame_path()); afterwards it glides back to where it was.
	var view_before := camera.export_view() if position_board != null and PlayerSettings.auto_camera_to_spawns else {}
	for monster in _runtime.monsters.duplicate():
		while _defeat_busy:
			await get_tree().process_frame  # a monster that changes when hurt does so before the monsters go on
		if _runtime.monsters.has(monster) and monster.attack_power > 0 and not monster.unaware:  # a surprised group stays put
			var activation_marker := _feat_tracker.activation_start() if _feat_tracker != null else 0
			await _monster_attack(monster)
			if _feat_tracker != null:
				_feat_tracker.activation_end(activation_marker)
	if not view_before.is_empty() and camera.export_view() != view_before:
		if DebugSession.skipping():
			camera.import_view(view_before)
		else:
			await camera.glide_to_view(view_before, PATH_GLIDE_SECONDS).finished


## One monster's turn: it attacks once - more when an attack ability says so
## (MonsterAbility.Behavior.ATTACK_AGAIN_ON_DAMAGE, e.g. "Bloodseeker": after an attack that
## dealt damage it attacks again; at most MAX_ATTACKS_PER_TURN attacks). Each attack: the
## target hero comes from the monster's target rules (MissionRuntime.choose_target()), and
## a dialog shows the monster's flat model with the target, its damage and range and its
## abilities - like the real game, that is all; the table works out the attack itself
## (the app doesn't track positions or hit points) and presses Continue. "Interrupt" puts
## the players back in charge first (_interrupt()) - they can attack the monster, wound a
## hero from the Party menu's Heroes, ...; a monster defeated meanwhile never attacks, and
## a hero wounded meanwhile ends THIS monster's turn only (the next monster goes on). Only
## when the monster has an ability that depends on the outcome is the table asked about it
## ("Did X deal damage?"). Logged as "Monster attack".
const MAX_ATTACKS_PER_TURN := 3


## "Wolf (Yellow chip)" in the language that is current.
func _who(monster: RuntimeMonster) -> String:
	return tr("%s (%s chip)") % [monster.display_name(), MonsterChip.display_name(monster.chip)]


func _monster_attack(monster: RuntimeMonster) -> void:
	var who := _who(monster)
	if monster.conditions.has(MonsterCondition.Kind.CONFUSED):
		if _tracks_turn(monster):
			await _tracked_confused(monster, who)
		else:
			await _monster_action(monster, who)
		return
	if monster.current_tactic() != null:
		if _tracks_turn(monster):
			await _tracked_tactic(monster, who)
		else:
			await _monster_tactic(monster, who)
		return
	if _tracks_turn(monster):
		await _tracked_monster_turn(monster, who)
		return
	# What the monster's activation abilities do by themselves (ActivationRules), once per activation.
	var activation_lines := ActivationRules.start_of_activation(_runtime, monster)
	var excluded_slot := -1  # Bloodlust: the second attack goes to another hero
	for attack_number in range(1, MAX_ATTACKS_PER_TURN + 1):
		var roster := _runtime.target_roster(player_roster)
		roster.erase(excluded_slot)
		var anyone := TargetRule.goes_for_anyone(monster)
		var slot := await _ask_closest(monster) if anyone else _runtime.choose_target(monster, roster, player_weapons)
		if slot < 0:
			return
		var hero_name := HeroCatalog.slot_name(slot)
		var lines: Array[String] = []
		if attack_number > 1:
			lines.append(tr("(attacks again)"))
		if monster.conditions.has(MonsterCondition.Kind.ENFEEBLED):
			lines.append(tr("(Enfeebled: damage reduced from %d)") % monster.full_attack_power())
		if attack_number == 1 and not activation_lines.is_empty():
			lines.append(tr("Activation: ") + "; ".join(activation_lines))
		if monster.next_activation_damage > 0:
			lines.append(tr("(+%d damage from a defense ability this activation)") % monster.next_activation_damage)
		var cfg := _attack_turn_cfg(monster, hero_name, lines, monster.effective_attack_power())
		if attack_number == 1 and not anyone:
			_offer_allies(cfg, slot)
		if not await _show_monster_dialog(monster, cfg, who, func() -> String: return tr("attack %s") % hero_name):
			return
		if attack_number == 1 and _chosen_ally >= 0:
			slot = _chosen_ally
			hero_name = HeroCatalog.slot_name(slot)
		var attack_damage := monster.effective_attack_power()
		var attack_range := monster.effective_attack_range()
		var attack_reach := monster.attack_reach
		var victim_name := hero_name
		journal.add("Monster attack", [func() -> String: return tr("%s attacks %s (damage %d, %s).") % [_who(monster), victim_name, attack_damage, _range_text_for(attack_range, attack_reach)]])
		await _ally_defends(slot, monster, attack_damage)
		if slot >= MissionRuntime.MONSTER_SLOT:
			monster.next_activation_damage = 0
			return
		monster.next_activation_damage = 0  # used up by this activation
		# Bloodlust: after the attack it may attack a second hero (the table knows whether one is in reach).
		if attack_number == 1 and ActivationRules.has_second_attack(monster) and player_roster.size() > 1:
			if await dialog.ask_yes_no(tr("Can %s attack a second hero?") % monster.display_name()):
				excluded_slot = slot
				continue
		# Abilities that build on the outcome need the table's feedback.
		if monster.has_attack_behavior(MonsterAbility.Behavior.ATTACK_AGAIN_ON_DAMAGE):
			if await _dealt_damage(monster, slot):
				continue
		return


# ---------------------------------------------------------------- position tracking: the app moves the monster

## True when `monster` takes its turn through the movement engine: positions are tracked, it stands on the board and a hero does too.
func _tracks_turn(monster: RuntimeMonster) -> bool:
	return position_board != null and monster.placed and not _runtime.placed_heroes(player_roster).is_empty()


## One monster's turn when positions are tracked (MonsterMovement.plan()): the app picks the target, shows the way on the map (orange line,
## the square it ends on), the table moves the figure and presses Continue; then the hazards it walked through take effect and, when it
## attacks, the table resolves the attack as usual. A second attack (Bloodlust, attack again on damage) only goes to a hero it can attack
## from where it stands. Interrupt works as for an attack; afterwards the turn is planned again (the heroes may have moved).
func _tracked_monster_turn(monster: RuntimeMonster, who: String) -> void:
	var activation_lines := ActivationRules.start_of_activation(_runtime, monster)
	var plan: Dictionary = {}
	while true:
		var board := MonsterMovement.build_board(mission, layered_map.held_back)
		plan = _runtime.plan_activation(monster, board, player_roster, player_weapons)
		var path: Array[Vector3i] = plan["path"]
		position_board.show_path(path, monster.size)
		await _frame_path(path, monster.size)
		var cfg := _tracked_cfg(monster, plan, activation_lines)
		var answer := await _tracked_dialog(monster, cfg)
		if answer < 0:
			return
		if answer == 0:
			break

	var target: int = plan["target"]
	if not await _carry_out_move(monster, plan):  # moves the token, applies the hazards it walked through
		return
	if not plan["attack"]:
		if target >= 0 and int(plan["moves"]) > 0:
			var goal_name := HeroCatalog.slot_name(target)
			journal.add("Monster attack", [func() -> String: return tr("%s moves towards %s.") % [_who(monster), goal_name]])
		return
	_runtime.record_targeted(target)
	var hero_name := HeroCatalog.slot_name(target)
	var damage := monster.effective_attack_power() + int(plan["damage_bonus"])
	journal.add("Monster attack", [func() -> String: return tr("%s attacks %s (damage %d).") % [_who(monster), hero_name, damage]])
	monster.next_activation_damage = 0  # used up by this activation
	await _ally_defends(target, monster, damage)
	await _follow_up_attacks(monster, who, target)


## A monster's turn when the app moves it: the camera glides to look straight down on the path (keeping its compass direction), zoomed
## so the whole path fits in the free left part of the screen with its middle at (PATH_SCREEN_X, PATH_SCREEN_Y) - next to the turn
## screen, which sits on the right in that mode (MonsterTurnView.PATH_PANEL_LEFT). Then whatever still stands between the camera and
## the path turns see-through (PositionBoard.see_through()) until the camera moves or the turn ends.
const PATH_SCREEN_X := 0.225
const PATH_SCREEN_Y := 0.5
const PATH_GLIDE_SECONDS := 0.6
const PATH_PITCH := -1.5  ## nearly straight down (the camera's own limit when looking around)
const PATH_FIT_WIDTH := 0.38  ## part of the screen width the path may use
const PATH_FIT_HEIGHT := 0.8
const PATH_MARGIN := 3.0  ## squares of surroundings around the path, for overview
const PATH_MIN_SQUARES := 14.0  ## at least this many squares from the top to the bottom of the screen (a short path still shows its surroundings)
const PATH_VIEW_MAX := 90.0
const PATH_VIEW_FILL := 0.85  ## part of the screen height counted as useful view (the objective text and the portraits take the rest)
const USEFUL_STEPS := 20  ## places tried along each screen direction when looking for the most useful view (_useful_centre())


## The camera view _frame_path() glides to (export_view() shape), for a screen of `screen` pixels.
static func path_view(camera: FreeLookCamera, board: PositionBoard, path: Array[Vector3i], size: int, screen: Vector2) -> Dictionary:
	var yaw: float = camera.export_view()["yaw"]
	var view_basis := Basis.from_euler(Vector3(PATH_PITCH, yaw, 0.0))
	var right := Vector3(view_basis.x.x, 0.0, view_basis.x.z).normalized()
	var up := Vector3(view_basis.y.x, 0.0, view_basis.y.z).normalized()  # "up" on the screen, along the ground
	# the path's box in the screen's directions
	var half := board.square_width() * (0.5 * size + PATH_MARGIN)
	var reference := board.path_centre(path, size)
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for anchor in path:
		var offset := board.centre_of(anchor, size) - reference
		var at := Vector2(offset.dot(right), offset.dot(up))
		low = Vector2(minf(low.x, at.x - half), minf(low.y, at.y - half))
		high = Vector2(maxf(high.x, at.x + half), maxf(high.y, at.y + half))
	var centre := reference + right * (low.x + high.x) * 0.5 + up * (low.y + high.y) * 0.5
	var tan_half := tan(deg_to_rad(camera.fov) * 0.5)
	var aspect := screen.x / maxf(screen.y, 1.0)
	var distance := maxf((high.y - low.y) / (2.0 * tan_half * PATH_FIT_HEIGHT), (high.x - low.x) / (2.0 * tan_half * aspect * PATH_FIT_WIDTH))
	var closest := PATH_MIN_SQUARES * board.square_width() / (2.0 * tan_half)
	distance = clampf(distance, closest, maxf(closest, PATH_VIEW_MAX))
	centre = _useful_centre(board, path, size, reference, right, up, Vector2(
			distance * tan_half * aspect * 2.0 * PATH_SCREEN_X, distance * tan_half * PATH_VIEW_FILL), centre)
	var view := {"position": centre + view_basis.z * distance, "yaw": yaw, "pitch": PATH_PITCH}
	# shift the view (the camera's angle stays) so the ray through that screen point hits the path's middle
	var local_ray := camera.project_local_ray_normal(Vector2(screen.x * PATH_SCREEN_X, screen.y * PATH_SCREEN_Y))
	var ray := Basis.from_euler(Vector3(view["pitch"], view["yaw"], 0.0)) * local_ray
	if ray.y < -0.01:
		var from: Vector3 = view["position"]
		var hit := from + ray * ((centre.y - from.y) / ray.y)
		view["position"] = from + (centre - hit)
	return view


## Where the view should look: not the path's middle as such, but the spot (with the whole path still in view, a square of room around it)
## that shows the most squares of the board in the free part of the screen - so a monster at the edge of the map does not get a view
## that is half empty table. `half_view` = half the width / height of that free part on the ground; positions are measured along the
## screen's `right` / `up` from `reference`. Returns `fallback` when there is no board or no room to shift.
static func _useful_centre(board: PositionBoard, path: Array[Vector3i], size: int, reference: Vector3, right: Vector3, up: Vector3,
		half_view: Vector2, fallback: Vector3) -> Vector3:
	var squares: Dictionary = board.board_squares()
	if squares.is_empty():
		return fallback
	var keep := board.square_width() * (0.5 * size + 1.0)
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for anchor in path:
		var offset := board.centre_of(anchor, size) - reference
		var at := Vector2(offset.dot(right), offset.dot(up))
		low = Vector2(minf(low.x, at.x - keep), minf(low.y, at.y - keep))
		high = Vector2(maxf(high.x, at.x + keep), maxf(high.y, at.y + keep))
	# the range the view's middle may take with the path still inside the free part
	var min_c := Vector2(high.x - half_view.x, high.y - half_view.y)
	var max_c := Vector2(low.x + half_view.x, low.y + half_view.y)
	var path_mid := (low + high) * 0.5
	for axis in 2:
		if min_c[axis] > max_c[axis]:
			min_c[axis] = path_mid[axis]
			max_c[axis] = path_mid[axis]
	var points: Array[Vector2] = []
	for square: Vector3i in squares:
		var offset := board.centre_of(square, 1) - reference
		points.append(Vector2(offset.dot(right), offset.dot(up)))
	var best := path_mid.clamp(min_c, max_c)
	var best_score := -1
	var best_shift := INF
	for i in USEFUL_STEPS + 1:
		for j in USEFUL_STEPS + 1:
			var candidate := Vector2(lerpf(min_c.x, max_c.x, float(i) / USEFUL_STEPS), lerpf(min_c.y, max_c.y, float(j) / USEFUL_STEPS))
			var score := 0
			for point in points:
				if absf(point.x - candidate.x) <= half_view.x and absf(point.y - candidate.y) <= half_view.y:
					score += 1
			var shift := candidate.distance_to(path_mid)
			if score > best_score or (score == best_score and shift < best_shift):
				best = candidate
				best_score = score
				best_shift = shift
	return reference + right * best.x + up * best.y


func _frame_path(path: Array[Vector3i], size: int) -> void:
	if path.is_empty():
		return
	if not PlayerSettings.auto_camera_to_spawns:
		position_board.see_through(camera, path, size)
		return
	var view := path_view(camera, position_board, path, size, get_viewport().get_visible_rect().size)
	if DebugSession.skipping():
		camera.import_view(view)
	else:
		await camera.glide_to_view(view, PATH_GLIDE_SECONDS).finished
	position_board.see_through(camera, path, size)


## Shows a tracked turn's dialog (no dim, so the path on the map stays visible). Returns 0 = carry it out, 1 = the players interrupted
## and the turn must be planned again, -1 = the turn is over (the monster was defeated, or wounded a hero, during the interrupt).
func _tracked_dialog(monster: RuntimeMonster, cfg: Dictionary) -> int:
	cfg["dim"] = false
	var choice: int = await dialog.ask_monster_attack(cfg)
	position_board.clear_path()
	if choice != 1:
		return 0
	var wounds_before := _total_wounds()
	await _interrupt(monster)
	if not _runtime.monsters.has(monster):
		journal.add("Monster attack", [func() -> String: return tr("%s was defeated during an interrupt before it could %s.") % [_who(monster), tr("act")]])
		return -1
	if _total_wounds() > wounds_before:
		journal.add("Monster attack", [func() -> String: return tr("%s wounded a hero - its turn is over.") % _who(monster)])
		return -1
	return 1


## A Confused monster when positions are tracked: one of the built-in actions (an author's own ones are left out), carried out by the
## app - it moves where the action says (MonsterMovement.confused_move()) or, for Friendly fire, hits the nearest other monster.
func _tracked_confused(monster: RuntimeMonster, who: String) -> void:
	var action := _runtime.pick_confused_action(monster)
	var kind := action.builtin_kind()
	var plan: Dictionary = {}
	var victim: RuntimeMonster = null
	var damage := monster.effective_attack_power()
	while true:
		var board := MonsterMovement.build_board(mission, layered_map.held_back)
		var others: Array = []
		var other_monsters: Array = []
		for other in _runtime.monsters:
			if other != monster and other.placed:
				others.append({"square": other.position, "size": other.size})
				other_monsters.append(other)
		plan = MonsterMovement.confused_move(board, monster, monster.position, monster.size, _runtime.placed_heroes(_all_figures()), others, kind)
		victim = MonsterMovement.nearest_monster(board, monster.position, monster.size, other_monsters) if kind == "friendly_fire" else null
		var path: Array[Vector3i] = plan["path"]
		position_board.show_path(path, monster.size)
		await _frame_path(path, monster.size)
		var lines: Array[String] = [tr("%s is confused!") % monster.display_name()]
		if victim != null:
			lines.append(tr("It lashes out at %s: %d damage.") % [_who(victim), damage])
		elif int(plan["moves"]) > 0:
			lines.append(tr("Move the figure along the orange line to the marked square."))
		elif kind == "stare":
			lines.append(action.shown_text(monster))
		else:
			lines.append(tr("%s stays where it is.") % monster.display_name())
		var cfg := _turn_cfg(monster, action.action_name, "", lines)
		var answer := await _tracked_dialog(monster, cfg)
		if answer < 0:
			return
		if answer == 0:
			break
	var end: Vector3i = plan["end"]
	if end != monster.position:
		_runtime.set_monster_position(monster, end)
	var action_name := action.action_name
	journal.add("Monster action", [func() -> String: return tr("%s is confused: %s.") % [_who(monster), action_name]])
	if victim != null and _runtime.monsters.has(victim):
		var victim_who := _who(victim)
		var hit := _runtime.damage_monster(victim, damage)
		if hit["defeated"]:
			await dialog.ask_ok(tr("%s is defeated! Remove it from the board.") % victim.display_name(), true, false, "Monster action")
		else:
			journal.add("Monster action", [func() -> String: return tr("%s takes %d damage.") % [victim_who, damage]])


## A prepared tactic when positions are tracked: the monster moves with the tactic's own speed and range (MonsterMovement.plan() with
## `stats`) and does the tactic to the hero it reaches. Tactics that move figures are carried out: "Prey on the Weak" (Harbinger) LEAPS -
## the table says which hero has the most fatigue and the monster lands next to that hero, who is the target; "Thrust" (Mercenary) pushes
## the target 1 space away (2 when the mercenary moved). Other tactic texts stay for the table, as without tracking.
func _tracked_tactic(monster: RuntimeMonster, who: String) -> void:
	var tactic := monster.current_tactic()
	monster.prepared_tactic = -1  # used up, whatever happens next
	_runtime.monsters_changed.emit()
	var key := tactic.activation_key
	var stats := {"speed": tactic.speed + monster.speed_round_bonus, "range": tactic.attack_range, "reach": false}
	if MonsterMovement.tactic_unimpeded(key):
		stats["unimpeded"] = true
	var leap_hero := -1
	if key.contains("PREY_ON_THE_WEAK"):
		leap_hero = await _ask_most_fatigue()
	var plan: Dictionary = {}
	while true:
		var board := MonsterMovement.build_board(mission, layered_map.held_back)
		plan = {}
		if leap_hero >= 0 and _runtime.hero_positions.has(leap_hero):
			var hero_square: Vector3i = _runtime.hero_positions[leap_hero]
			var spot: Variant = MonsterMovement.leap_spot(board, monster.position, monster.size, hero_square, _runtime.occupied_squares(monster))
			if spot != null:
				var leap_path: Array[Vector3i] = [monster.position, spot]
				var target_square: Array[Vector3i] = [hero_square]
				plan = {"target": leap_hero, "attack": true, "path": leap_path, "end": spot, "moves": 1, "events": [],
					"damage_bonus": MonsterMovement.damage_bonus(board, MonsterMovement.block(spot, monster.size), target_square)}
		if plan.is_empty():
			plan = _runtime.plan_activation(monster, board, player_roster, player_weapons, null, stats)
		var path: Array[Vector3i] = plan["path"]
		position_board.show_path(path, monster.size)
		await _frame_path(path, monster.size)
		var target: int = plan["target"]
		var hero_name := HeroCatalog.slot_name(target) if target >= 0 else tr("a hero")
		var lines: Array[String] = []
		var shown_stats := {}
		if plan["attack"]:
			var damage := maxi(monster.effective_attack_power() + tactic.damage_offset, 0) + int(plan["damage_bonus"])
			lines.append(tactic.activation_text(monster.display_name(), hero_name, damage))
			shown_stats = _turn_stats(monster, damage, tactic.speed + monster.speed_round_bonus, tactic.attack_range, false)
		else:
			lines.append(tr("%s moves towards %s (it cannot attack this round).") % [monster.display_name(), hero_name])
		if int(plan["moves"]) > 0:
			lines.append(tr("Move the figure along the orange line to the marked square."))
		var cfg := _turn_cfg(monster, tactic.tactic_name, hero_name if plan["attack"] else "", lines, shown_stats)
		var answer := await _tracked_dialog(monster, cfg)
		if answer < 0:
			return
		if answer == 0:
			break
	if not await _carry_out_move(monster, plan):
		return
	if not plan["attack"]:
		return
	var victim: int = plan["target"]
	_runtime.record_targeted(victim)
	var victim_name := HeroCatalog.slot_name(victim)
	var tactic_name := tactic.tactic_name
	journal.add("Monster tactic", [func() -> String: return tr("%s performs %s against %s.") % [_who(monster), tactic_name, victim_name]])
	await _ally_defends(victim, monster, maxi(monster.effective_attack_power() + tactic.damage_offset, 0) + int(plan["damage_bonus"]))
	if key.contains("MERCENARY_THRUST"):
		await dialog.ask_ok(_push_hero(victim, monster, 2 if int(plan["moves"]) > 0 else 1), true, false, "Monster tactic")
	if tactic.has_test():
		var passed := await dialog.ask_yes_no(tr("Did %s pass the test?") % victim_name)
		var result := tactic.pass_text(monster.display_name(), victim_name) if passed else tactic.fail_text(monster.display_name(), victim_name)
		if result != "":
			var tactic_result := result
			await dialog.ask_ok(func() -> String: return tactic_result, true, false, "Tactic")


## Moves the monster's token to the plan's end and applies the hazards it walked through. False when that defeated it.
func _carry_out_move(monster: RuntimeMonster, plan: Dictionary) -> bool:
	var end: Vector3i = plan["end"]
	if end != monster.position:
		_runtime.set_monster_position(monster, end)
	var hazard_lines: Array[String] = []
	for event: Dictionary in plan["events"]:
		var outcome := _runtime.apply_hazard(monster, int(event["hazard"]))
		if str(outcome["text"]) != "":
			hazard_lines.append(str(outcome["text"]))
		if outcome["defeated"]:
			var fallen := tr("%s is defeated! Remove it from the board.") % monster.display_name()
			await dialog.ask_ok("\n".join(hazard_lines) + "\n\n" + fallen, true, false, "Monster attack")
			return false
	if not hazard_lines.is_empty():
		journal.add("Monster attack", ["\n".join(hazard_lines)])
	return true


## "The hero with the most fatigue" (Prey on the Weak): the app does not track fatigue, so the table says. -1 when no hero is on the board.
func _ask_most_fatigue() -> int:
	var heroes: Array[int] = []
	for slot in player_roster:
		if _runtime.hero_positions.has(slot):
			heroes.append(slot)
	if heroes.size() <= 1:
		return heroes[0] if not heroes.is_empty() else -1
	var names: Array[String] = []
	for slot in heroes:
		names.append(HeroCatalog.slot_name(slot))
	var picked := await dialog.ask_choice(tr("Which hero has the most fatigue? (A tie: pick one.)"), names, [], false)
	return heroes[picked] if picked >= 0 else heroes[0]


## Pushes hero `slot` up to `spaces` away from `monster` (a forced move: never into spikes, poison or ember, never onto a figure; other
## heroes may be passed, monsters not). Moves the token and returns the line for the table.
func _push_hero(slot: int, monster: RuntimeMonster, spaces: int) -> String:
	var hero_name := HeroCatalog.slot_name(slot)
	if not _runtime.hero_positions.has(slot):
		return tr("%s moves %d space(s) away from %s.") % [hero_name, spaces, monster.display_name()]
	var board := MonsterMovement.build_board(mission, layered_map.held_back)
	var blockers: Dictionary = {}  # the monsters: a hero cannot move into them
	var index := 0
	for other in _runtime.monsters:
		if other.placed:
			for square in MonsterMovement.block(other.position, other.size):
				blockers[index] = square
				index += 1
	var others: Array = []  # the other heroes: passed, not stopped on
	for other_slot: int in _runtime.hero_positions:
		if other_slot != slot:
			others.append({"square": _runtime.hero_positions[other_slot], "size": 1})
	var away_from := MonsterMovement.block(monster.position, monster.size)
	var moved := MonsterMovement.shift(board, _runtime.hero_positions[slot], 1, spaces, away_from, true, blockers, others)
	var end: Vector3i = moved["end"]
	if end == _runtime.hero_positions[slot]:
		return tr("%s cannot be pushed back.") % hero_name
	_runtime.set_hero_position(slot, end)
	return tr("%s is pushed back %d space(s) - move the figure to its token.") % [hero_name, (moved["path"] as Array).size() - 1]


## After the first attack of a tracked turn: Bloodlust (a second, different hero) and "attack again on damage" - only heroes the monster can
## attack from where it stands now.
func _follow_up_attacks(monster: RuntimeMonster, who: String, first_target: int) -> void:
	if first_target >= MissionRuntime.MONSTER_SLOT:
		return  # it attacked another monster
	var last := first_target
	for attack_number in range(2, MAX_ATTACKS_PER_TURN + 1):
		var board := MonsterMovement.build_board(mission, layered_map.held_back)
		var heroes := _runtime.placed_heroes(_runtime.target_roster(player_roster))
		if Ally.is_ally(last) and _runtime.last_resort_allies().has(last):
			heroes.merge(_runtime.placed_heroes(_runtime.last_resort_allies()))  # no hero could be attacked: the allies are what is left
		var options: Array[int] = []
		if attack_number == 2 and ActivationRules.has_second_attack(monster):
			options = MonsterMovement.attackable_from(board, monster, monster.position, monster.size, heroes)
			options.erase(last)
		if options.is_empty():
			if not monster.has_attack_behavior(MonsterAbility.Behavior.ATTACK_AGAIN_ON_DAMAGE):
				return
			if not await _dealt_damage(monster, last):
				return
			options = MonsterMovement.attackable_from(board, monster, monster.position, monster.size, heroes)
			if options.is_empty():
				return
		var slot := MonsterTargeting.choose_target(monster, options, _runtime.targeting_context(player_weapons))
		if slot < 0:
			return
		_runtime.record_targeted(slot)
		var target_square: Array[Vector3i] = [heroes[slot]]
		var bonus := MonsterMovement.damage_bonus(board, MonsterMovement.block(monster.position, monster.size), target_square)
		var hero_name := HeroCatalog.slot_name(slot)
		var damage := monster.effective_attack_power() + bonus
		var lines: Array[String] = [tr("(attacks again)")]
		if bonus > 0:
			lines.append(tr("(+%d: fire / barricade)") % bonus)
		var cfg := _attack_turn_cfg(monster, hero_name, lines, damage)
		cfg["dim"] = false
		if not await _show_monster_dialog(monster, cfg, who, func() -> String: return tr("attack %s") % hero_name):
			return
		journal.add("Monster attack", [func() -> String: return tr("%s attacks %s (damage %d).") % [_who(monster), hero_name, damage]])
		await _ally_defends(slot, monster, damage)
		last = slot


## The turn screen of a tracked monster turn.
func _tracked_cfg(monster: RuntimeMonster, plan: Dictionary, activation_lines: Array) -> Dictionary:
	var target: int = plan["target"]
	var moved := int(plan["moves"]) > 0
	var lines: Array[String] = []
	var cfg := {}
	if plan["attack"]:
		var hero_name := HeroCatalog.slot_name(target)
		if moved:
			lines.append(tr("Move the figure along the orange line to the marked square, then it attacks."))
		if int(plan["damage_bonus"]) > 0:
			lines.append(tr("(+%d: fire / barricade)") % int(plan["damage_bonus"]))
		if monster.conditions.has(MonsterCondition.Kind.ENFEEBLED):
			lines.append(tr("(Enfeebled: damage reduced from %d)") % monster.full_attack_power())
		if monster.next_activation_damage > 0:
			lines.append(tr("(+%d damage from a defense ability this activation)") % monster.next_activation_damage)
		cfg = _attack_turn_cfg(monster, hero_name, lines, monster.effective_attack_power() + int(plan["damage_bonus"]))
	else:
		if moved:
			lines.append(tr("%s moves towards %s (it cannot attack this round).") % [monster.display_name(), HeroCatalog.slot_name(target)])
			lines.append(tr("Move the figure along the orange line to the marked square."))
		else:
			lines.append(tr("%s stays where it is.") % monster.display_name())
		cfg = _turn_cfg(monster, "", "", lines, _turn_stats(monster, -1))
	var extra: Array[String] = []
	if not activation_lines.is_empty():
		extra.append(tr("Activation: ") + "; ".join(activation_lines))
	var hazards: Array[String] = []
	for event: Dictionary in plan["events"]:
		match int(event["hazard"]):
			MonsterMovement.Hazard.SPIKES:
				hazards.append(tr("spikes (%d damage)") % MonsterMovement.SPIKE_DAMAGE)
			MonsterMovement.Hazard.POISON:
				hazards.append(tr("poison (Enfeebled)"))
			MonsterMovement.Hazard.EMBER:
				hazards.append(tr("embers (Doomed, Afflicted)"))
	if not hazards.is_empty():
		extra.append(tr("On the way: ") + ", ".join(hazards))
	if not extra.is_empty():
		var all_lines: Array[String] = []
		if str(cfg["text"]) != "":
			all_lines.append(str(cfg["text"]))
		all_lines.append_array(extra)
		cfg["text"] = "\n".join(all_lines)
	return cfg


## The turn screen's dictionary (MonsterTurnView): the model, the monster's name, its chip colour (the panel's colour), its target, the name
## of what it does (`action`, may be empty), the rules text (lines, empty ones dropped) and the speed / range / damage stats.
func _turn_cfg(monster: RuntimeMonster, action: String, target_name: String, lines: Array, stats: Dictionary = {}) -> Dictionary:
	var cfg := MonsterDisplay.preview_data(monster.folder)
	cfg["title"] = monster.display_name()
	cfg["chip"] = MonsterChip.color(monster.chip)
	cfg["action"] = action
	cfg["target"] = target_name
	var kept: Array[String] = []
	for line in lines:
		if str(line).strip_edges() != "":
			kept.append(str(line))
	cfg["text"] = "\n".join(kept)
	cfg["stats"] = stats
	return cfg


## Speed / range / damage for the turn screen; -1 = the monster's own (damage -1 leaves damage out: no attack).
func _turn_stats(monster: RuntimeMonster, damage: int, speed: int = -1, attack_range: int = -1, reach: Variant = null) -> Dictionary:
	var stats := {"speed": speed if speed >= 0 else monster.effective_speed(), "speed_base": monster.speed,
		"range": attack_range if attack_range >= 0 else monster.effective_attack_range(),
		"reach": monster.attack_reach if reach == null else bool(reach)}
	if damage >= 0:
		stats["damage"] = damage
		stats["damage_base"] = monster.attack_power
	return stats


## An ordinary attack: the action line is the monster's activation ability ("Sentinel: <rules>" -> "Sentinel" + the rules), its rules
## text and `lines` below it.
func _attack_turn_cfg(monster: RuntimeMonster, hero_name: String, lines: Array[String], damage: int) -> Dictionary:
	var title := ""
	var rules: Array[String] = []
	for ability in monster.attack_abilities:
		var shown := ability.shown_text(monster.display_name(), hero_name, monster.level) if ability.game_key != "" else ability.ability_name
		var colon := shown.find(": ")
		if title == "" and colon > 0 and colon < 40:
			title = shown.substr(0, colon)
			shown = shown.substr(colon + 2)
		elif title == "" and ability.game_key == "" and shown.length() < 40:
			title = shown
			shown = ""
		if ability.behavior != MonsterAbility.Behavior.NONE:
			shown += (" - " if shown != "" else "") + MonsterAbility.behavior_name(ability.behavior).to_lower()
		rules.append(shown)
	var all_lines: Array[String] = rules.duplicate()
	all_lines.append_array(lines)
	return _turn_cfg(monster, title, hero_name, all_lines, _turn_stats(monster, damage))



## A Confused monster does not attack: it takes an alternative action (MonsterAction,
## picked by MissionRuntime.pick_confused_action()), shown in the same dialog as an
## attack - the table carries it out. Interrupt works as for an attack; logged as
## "Monster action".
func _range_text_for(range_value: int, reach: bool) -> String:
	return tr("melee") if range_value == 0 else (tr("range %d, reach") if reach else tr("range %d")) % range_value


func _monster_action(monster: RuntimeMonster, who: String) -> void:
	var action := _runtime.pick_confused_action(monster)
	var cfg := _turn_cfg(monster, action.action_name, "", [tr("%s is confused!") % monster.display_name(), action.shown_text(monster)])
	if not await _show_monster_dialog(monster, cfg, who, func() -> String: return tr("act")):
		return
	var action_name := action.action_name
	journal.add("Monster action", [func() -> String: return tr("%s is confused: %s.") % [_who(monster), action_name]])


## Shows a monster's dialog (attack or action) and handles Interrupt: the players act, the
## dialog comes back. Returns false when the monster's turn is over - it was defeated, or a
## hero was wounded meanwhile (the hero resets their hit points and the monsters carry on
## with the NEXT monster; only a third wound ends the game); true to carry out the turn.
## `goal` completes "before it could ..." in the quest log.
func _show_monster_dialog(monster: RuntimeMonster, cfg: Dictionary, who: String, goal: Callable) -> bool:
	_chosen_ally = -1
	var choice: int = await dialog.ask_monster_attack(cfg)
	while choice == 1:  # the players interrupt
		var wounds_before := _total_wounds()
		await _interrupt(monster)
		if not _runtime.monsters.has(monster):
			journal.add("Monster attack", [func() -> String: return tr("%s was defeated during an interrupt before it could %s.") % [_who(monster), goal.call()]])
			return false
		if _total_wounds() > wounds_before:
			journal.add("Monster attack", [func() -> String: return tr("%s wounded a hero - its turn is over.") % _who(monster)])
			return false
		choice = await dialog.ask_monster_attack(cfg)
	if choice >= 2:
		_chosen_ally = int((cfg["ally_slots"] as Array)[choice - 2])
	return true


# ---------------------------------------------------------------- allied characters (Ally)

var _chosen_ally := -1  ## the ally the table picked on the last monster turn screen ("No hero can be attacked?"), -1 = none
var _ally_fell := false  ## the last attack on an ally defeated it


## The heroes and the allies in play (slots).
func _all_figures() -> Array[int]:
	var figures := player_roster.duplicate()
	figures.append_array(_runtime.ally_slots())
	return figures


## Without position tracking the app cannot know whether a monster reaches a hero: its turn screen gets a button per ally that may be
## attacked then.
func _offer_allies(cfg: Dictionary, target: int) -> void:
	if Ally.is_ally(target):
		return
	var slots := _runtime.last_resort_allies()
	cfg["ally_slots"] = slots
	cfg["allies"] = slots.map(func(slot: int) -> String: return HeroCatalog.slot_name(slot))


## A monster that goes for the closest figure, whoever that is, without position tracking: the table says who. -1 = nobody is there.
func _ask_closest(monster: RuntimeMonster) -> int:
	var slots := _runtime.anyone_but(monster, player_roster)
	if slots.size() <= 1:
		return slots[0] if not slots.is_empty() else -1
	var names: Array[String] = []
	for slot in slots:
		names.append(HeroCatalog.slot_name(slot))
	var picked := await dialog.ask_choice(tr("%s attacks the closest figure: hero, ally or monster. Who is that?") % _who(monster), names, [], false)
	return slots[maxi(picked, 0)]


## A monster attacks slot `slot` for `damage`: for an ally the table rolls its defense dice and the app decides whether it is defeated (all or
## nothing, damage is not tracked). Nothing happens for a hero.
func _ally_defends(slot: int, monster: RuntimeMonster, damage: int) -> void:
	_ally_fell = false
	var victim := _runtime.monster_at_slot(slot)
	if victim != null:  # another monster (TargetRule.goes_for_anyone()): the app knows its health, like Friendly fire
		var victim_who := _who(victim)
		var hit := _runtime.damage_monster(victim, damage)
		if not hit["defeated"]:
			await dialog.ask_ok(func() -> String: return tr("%s takes %d damage (%d hitpoints left).") % [victim_who, damage, hit["hitpoints"]], true, false, "Monster attack")
		return
	var ally := _runtime.ally_at(slot)
	if ally == null or not ally.is_target() or damage <= 0:
		return
	var successes: int = await dialog.ask_count(tr("%s attacks %s for %d damage.\n%s defends with %s. How many successes?")
			% [monster.display_name(), ally.ally_name, damage, ally.ally_name, Ally.dice_text(ally.defense_dice)], 0, 99)
	if _runtime.attack_ally(ally, damage, successes):
		_ally_fell = true
		await _ally_defeated(ally)
		return
	var ally_name := ally.ally_name
	await dialog.ask_ok(func() -> String: return tr("%s withstands the attack.") % ally_name, true, false, "Ally")


## "Did it deal damage?" (attack again on damage): the app knows it for an ally, the table is asked for a hero.
func _dealt_damage(monster: RuntimeMonster, slot: int) -> bool:
	if Ally.is_ally(slot):
		return _ally_fell
	return await dialog.ask_yes_no(tr("Did %s deal damage to %s?") % [monster.display_name(), HeroCatalog.slot_name(slot)])


## The ally is out: tell the table, then its defeat effects, the "ally defeated" event and the objectives.
func _ally_defeated(ally: Ally) -> void:
	var ally_name := ally.ally_name
	await dialog.ask_ok(func() -> String: return tr("%s is defeated!") % ally_name, true, false, "Ally")
	await _runtime.run_ally_effects(ally)
	var ended := await _runtime.fire_event(MissionRuntime.EVENT_ALLY_DEFEATED)
	await _on_objectives_progressed()
	if ended != null:
		await _handle_game_over(ended)


## An ally joined, changed or left (Effect ADD_ALLY / CHANGE_ALLY / REMOVE_ALLY): what the table has to do and know.
func _run_ally_event(event: Dictionary) -> void:
	var ally: Ally = event["ally"]
	var ally_name := ally.ally_name
	if event["kind"] == "left":
		await dialog.ask_ok(func() -> String: return tr("%s is no longer with you. Take the figure off the board.") % ally_name, true, false, "Ally")
		return
	if _runtime.find_ally(ally_name) != ally:
		return  # gone again before the table heard of it
	if event["kind"] == "changed":
		await dialog.ask_ok(func() -> String: return ally_name + "\n\n" + ally.summary(), true, false, "Ally")
		return
	var cells: Array[Vector3i] = event["cells"]
	var place: String = event["place"]
	if position_board != null:
		_runtime.place_ally(ally, cells, MonsterMovement.build_board(mission, layered_map.held_back), player_roster)
	if DebugSession.skipping():
		debug_panel.toast(tr("%s joins you.") % ally_name)
		return
	if not cells.is_empty():
		_on_spots_requested(cells)
	await dialog.ask_ok(func() -> String:
		var where := tr("Put it on any of the highlighted squares.") if not cells.is_empty() \
				else (tr("Put it where %s stood.") % place if place != "" else tr("Put it next to a hero."))
		return tr("%s joins you!") % ally_name + "\n" + tr("Use %s for it.") % ally.figure_text() + " " + where + "\n\n" + ally.summary(), false, false, "Ally")
	if not cells.is_empty():
		layered_map.clear_spots()


## A click on an ally's portrait: what it can do - and the way to report it defeated by something else than a monster's attack.
func _show_ally(slot: int) -> void:
	var ally := _runtime.ally_at(slot)
	if ally == null or dialog.visible:
		return
	if not ally.is_target():
		await dialog.ask_ok(ally.ally_name + "\n\n" + ally.summary())
		return
	if await dialog.ask_choice(ally.ally_name + "\n\n" + ally.summary(), [tr("%s is defeated") % ally.ally_name] as Array[String]) == 0:
		_runtime.defeat_ally(ally)
		await _ally_defeated(ally)


## All heroes' wounds added up - how _monster_attack() notices a wound made during an interrupt.
func _total_wounds() -> int:
	var total := 0
	for slot in _runtime.hero_wounds:
		total += int(_runtime.hero_wounds[slot])
	return total


## The "Interrupt" button of a monster's attack dialog: like the real game, an
## interrupt puts the PLAYERS back in charge - e.g. an ability lets a hero attack the
## monster first. The darkness dim goes away, the monster view is shown (so a hero can
## be dragged onto the monster as usual) and a "Resume monster attack" button waits;
## nothing else is automated. Returns when the players resume.
func _interrupt(monster: RuntimeMonster) -> void:
	var was_dark := darkness_overlay.visible
	var end_phase_was_visible := end_phase_button.visible
	var monster_view_was_shown := monster_display.visible
	var previous_phase_text := phase_label.text
	darkness_overlay.visible = false
	end_phase_button.visible = false
	phase_label.text = "Interrupt - the players act"
	_set_monster_display_visible(true)
	# A copy of the End Phase button (same place/look; no signals, so it does not end the
	# phase) that resumes the monster's attack.
	var resume := end_phase_button.duplicate(Node.DUPLICATE_GROUPS | Node.DUPLICATE_SCRIPTS) as Button
	resume.text = "Resume monster attack"
	resume.disabled = false
	resume.visible = true
	end_phase_button.get_parent().add_child(resume)
	await resume.pressed
	resume.queue_free()
	end_phase_button.visible = end_phase_was_visible
	darkness_overlay.visible = was_dark
	phase_label.text = previous_phase_text
	_set_monster_display_visible(monster_view_was_shown)


## Start of the monster phase: tells the table about each Afflicted monster's
## affliction damage (MissionRuntime.apply_affliction()) - nothing is shown when
## no monster is afflicted. Logged to the quest log as "Affliction".
func _apply_affliction() -> void:
	var results := _runtime.apply_affliction()
	if results.is_empty():
		return
	if _feat_tracker != null:
		var fallen: Array = []
		for entry in results:
			if entry["defeated"] and not entry.get("escaped", false):
				fallen.append(entry["monster"])
		_feat_tracker.on_affliction_defeats(fallen)
	var chips: Dictionary = {}  # a defeated monster has lost its chip by the time the text is built per language
	for entry in results:
		chips[entry["monster"]] = (entry["monster"] as RuntimeMonster).chip
	var make_text := func() -> String:
		var lines: Array[String] = []
		for entry in results:
			var monster: RuntimeMonster = entry["monster"]
			var who := tr("%s (%s chip)") % [monster.display_name(), MonsterChip.display_name(chips[monster])]
			if entry["defeated"] and entry.get("escaped", false):
				lines.append(tr("%s takes %d affliction damage and escapes! Remove it from the board.") % [who, entry["damage"]])
			elif entry["defeated"]:
				lines.append(tr("%s takes %d affliction damage and is defeated! Remove it from the board.") % [who, entry["damage"]])
			else:
				lines.append(tr("%s takes %d affliction damage (%d hitpoints left).") % [who, entry["damage"], entry["hitpoints"]])
		return "\n\n".join(lines)
	await dialog.ask_ok(make_text, true, false, "Affliction")


## Updates current_checkpoint, then hands off to MissionRuntime to fire
## whatever triggers/objectives are due at this checkpoint. If an objective
## fires, shows its outcome and returns to the main menu - callers must
## check the return value and stop advancing the round loop when it's
## false (see _run_darkness_and_loop()). Deliberately NOT a signal
## (objective_reached.emit() + a connected async handler): GDScript signal
## emission only runs a connected handler synchronously up to ITS first
## await, then returns control to the emitter regardless of whether the
## handler finished - the round loop would keep advancing underneath the
## still-open win/loss dialog. A synchronous computation + bool-returning
## coroutine, checked at every call site, has no such race - and it's the
## same "caller awaits and branches on the return value" pattern
## embark_dialog.ask_roster()/dialog.ask_yes_no() already use throughout
## this file.
func _advance_to(checkpoint: RoundCheckpoint.Checkpoint) -> bool:
	current_checkpoint = checkpoint
	hud.set_save_enabled(checkpoint == RoundCheckpoint.Checkpoint.PLAYER_PHASE)
	var objective := await _runtime.evaluate_checkpoint(checkpoint)
	_refresh_objective_label()
	await _show_optional_completions()
	await drain_world_queues()
	_runtime.check_wake_conditions()  # a surprised group whose wake conditions now hold wakes up
	if objective == null:
		return true
	await _handle_game_over(objective)
	return false


## The "wound hero" action (HeroesDialog -> wound_requested): the table reports that
## a hero lost all hitpoints. Confirms, adds the wound, and for the
## MissionRuntime.HERO_WOUND_LIMIT-th (third) wound loses the game. Logged to the
## quest log as "Wound".
var _defeat_queue: Array[RuntimeMonster] = []
var _defeat_busy := false
var _feat_tracker: FeatTracker
## The campaign this mission is played in and its save game (null in a plain mission): what the Party menu's Campaign Log / Feats / Inventory show.
var _campaign_ref: Campaign
var _campaign_state: CampaignState
var _feat_queue: Array[Dictionary] = []
var _feat_busy := false


## What each monster has dropped so far (display name -> texts), for the defeat dialog - a part's early drop, the loot of
## the defeat itself and a later "more loot" bonus all end up in it. Cleared when the dialog has shown them.
var _loot_notes: Dictionary = {}
## The same for consumables found for use in this mission only (monster display name -> notices).
var _usable_notes: Dictionary = {}


func _on_loot_collected(monster_name: String, text: Callable, usable_text: Callable) -> void:
	if text.is_valid():
		journal.add("Loot", [func() -> String: return tr("%s dropped: %s.") % [monster_name, text.call()]])
		if not _loot_notes.has(monster_name):
			_loot_notes[monster_name] = []
		(_loot_notes[monster_name] as Array).append(text)
	if usable_text.is_valid():
		journal.add("Loot", [func() -> String: return tr("%s dropped something usable. %s") % [monster_name, usable_text.call()]])
		if not _usable_notes.has(monster_name):
			_usable_notes[monster_name] = []
		(_usable_notes[monster_name] as Array).append(usable_text)


## EVERY defeated monster tells the table so in an OK dialog - "<name> has been defeated", the loot it gave the party and, when
## its base template has one, its "on defeat" text - once the dialog it was defeated in (the combat outcome, the manage dialog...)
## is closed; several in a row are shown one after the other.
## ---- Surprised monsters wake up (MissionRuntime.monsters_woke) ----
## The table is told once no dialog is open (so an attack's combat view closes first); the monster phase waits for the notices before anyone acts.
var _wake_queue: Array[Dictionary] = []
var _wake_busy: bool = false


func _on_monsters_woke(woken: Array, reason: String) -> void:
	_wake_queue.append({"monsters": woken.duplicate(), "reason": reason})
	if _wake_busy:
		return
	_wake_busy = true
	while not _wake_queue.is_empty():
		var quiet := 0
		while quiet < 3:  # wait until no dialog is open for a few frames in a row
			await get_tree().process_frame
			quiet = quiet + 1 if not dialog.visible else 0
		var item: Dictionary = _wake_queue.pop_front()
		var group: Array = item["monsters"]
		var why: String = item["reason"]
		var make_text := func() -> String:
			var lines: Array[String] = [tr("The monsters wake up!"), ""]
			for monster: RuntimeMonster in group:
				lines.append(_who(monster))
			match why:
				"attack":
					lines.append("\n" + tr("They noticed the attack."))
				"status":
					lines.append("\n" + tr("A condition was put on one of them."))
				"conditions":
					lines.append("\n" + tr("Something has alerted them."))
				_:
					lines.append("\n" + tr("Something has woken them."))
			return "\n".join(lines)
		if DebugSession.skipping():
			debug_panel.toast(tr("%d monster(s) woke up.") % group.size())
		else:
			await dialog.ask_ok(make_text, true, false, "Monsters wake")
	_wake_busy = false


## Waits until every wake notice has been shown.
func _flush_wake_notices() -> void:
	while _wake_busy or not _wake_queue.is_empty():
		await get_tree().process_frame


## Opens one of the campaign's screens from the Party menu; a plain mission (no campaign) says so instead.
func _open_campaign_screen(open_it: Callable) -> void:
	if _campaign_state == null or _campaign_ref == null:
		await dialog.ask_ok(tr("Only available in a campaign."))
		return
	open_it.call()


## The campaign save game of this mission: ONE shared object (the feat tracker, the Heroes screen and the brooch / skull / language / difficulty updates all use it), so
## nothing saves an older copy over what another part has just written. Before the mission's own copy is loaded (the embark screen) it is read from disk.
func _live_campaign_state() -> CampaignState:
	if _campaign_state != null:
		return _campaign_state
	return CampaignIO.load_state(GameState.campaign_folder, GameState.campaign_save)


## Loads the campaign and its save game when this mission is played in a campaign (the Party menu's screens read them).
func _load_campaign_context() -> void:
	if GameState.campaign_folder == "":
		return
	_campaign_ref = CampaignIO.load_campaign(GameState.campaign_folder)
	_campaign_state = CampaignIO.load_state(GameState.campaign_folder, GameState.campaign_save)
	if _campaign_ref == null or _campaign_state == null:
		_campaign_ref = null
		_campaign_state = null


## Counts what happens in this mission towards the heroes' active feats - in a campaign mission, with the hero data export (see FeatTracker).
func _setup_feat_tracker() -> void:
	_load_campaign_context()
	if _campaign_state == null or not HeroData.available():
		return
	var feat_campaign := _campaign_ref
	var feat_state := _campaign_state
	_feat_tracker = FeatTracker.new()
	_feat_tracker.setup(feat_campaign, feat_state, _runtime, player_roster, current_round)
	_feat_tracker.feat_completed.connect(_on_feat_completed)
	interaction_dock.feat_tracker = _feat_tracker


func _on_feat_completed(hero_id: String, result: Dictionary) -> void:
	_feat_queue.append({"hero_id": hero_id, "result": result})
	_drain_feat_queue()


## Announces the completed feats one after the other (once no dialog is open) and lets the player pick a new feat for the hero. Awaitable: when a drain is
## already running it waits for it, so the caller knows everything has been shown.
func _drain_feat_queue() -> void:
	if _feat_busy:
		while _feat_busy:
			await get_tree().process_frame
		return
	_feat_busy = true
	while not _feat_queue.is_empty():
		var quiet := 0
		while quiet < 3:  # wait until no dialog has been open for a few frames in a row
			await get_tree().process_frame
			quiet = quiet + 1 if not dialog.visible else 0
		var done: Dictionary = _feat_queue.pop_front()
		await _announce_feat(str(done["hero_id"]), done["result"])
	_feat_busy = false


func _announce_feat(hero_id: String, result: Dictionary) -> void:
	var make_text := func() -> String:
		var text := tr("%s completed the feat \"%s\"!") % [HeroData.hero_name(hero_id), result["title"]]
		text += "\n" + tr("Skill points: +%d") % int(result["points"])
		if str(result["recipe"]) != "":
			var recipe := RecipeData.find(str(result["recipe"]))
			text += "\n" + tr("Recipe: ") + (RecipeData.label(recipe) if not recipe.is_empty() else str(result["recipe"]))
		if not result.get("started", []).is_empty():
			text += "\n" + tr("Next feat: %s") % ", ".join(result["started"])
		return text
	await dialog.ask_ok(make_text, true, false, func() -> String: return tr("Feat completed"))


func _on_monster_defeated(monster: RuntimeMonster) -> void:
	_defeat_queue.append(monster)
	if _defeat_busy:
		return
	_defeat_busy = true
	while not _defeat_queue.is_empty():
		var quiet := 0
		while quiet < 3:  # wait until no dialog is open for a few frames in a row
			await get_tree().process_frame
			quiet = quiet + 1 if not dialog.visible else 0
		var gone: RuntimeMonster = _defeat_queue.pop_front()
		if gone.hurt_pending():  # not defeated: it dropped below its threshold (HealthTrigger)
			await _runtime.run_hurt_effects(gone)
			var reached := await _runtime.fire_event(MissionRuntime.EVENT_MONSTER_HURT)
			await _on_objectives_progressed()
			if reached != null:
				await _handle_game_over(reached)
			continue
		var shown_name := gone.display_name()
		if gone.escaped:
			await _monster_escaped(gone, shown_name)
			continue
		var loot: Array = _loot_notes.get(shown_name, [])
		_loot_notes.erase(shown_name)
		var usable: Array = _usable_notes.get(shown_name, [])
		_usable_notes.erase(shown_name)
		var make_text := func() -> String:
			var lines: Array[String] = [tr("%s has been defeated.") % shown_name]
			if not loot.is_empty():
				var parts: Array[String] = []
				for builder in loot:
					parts.append((builder as Callable).call())
				lines.append(tr("\nLoot for the party: %s.") % ", ".join(parts))
			for notice in usable:
				lines.append("\n" + (notice as Callable).call())
			if gone.defeat_text.strip_edges() != "":
				lines.append("\n" + gone.defeat_text.replace("{name}", shown_name))
			return "\n".join(lines)
		await dialog.ask_ok(make_text, true, false, "Defeated")
		# the monster's own "when defeated" effects (e.g. captain_dead = true), then the objectives are checked - "defeat X" objectives
		await _runtime.run_monster_effects(gone, gone.defeat_effects)
		var ended := await _runtime.fire_event(MissionRuntime.EVENT_MONSTER_DEFEATED, "", gone)
		await _on_objectives_progressed()
		if ended != null:
			await _handle_game_over(ended)
	_defeat_busy = false


## A defeated monster that escaped (Effect.Type.MONSTER_ESCAPES): it leaves the board with its loot; only the escape's own effects run, then
## the "monster_escaped" event and the objectives.
func _monster_escaped(gone: RuntimeMonster, shown_name: String) -> void:
	_loot_notes.erase(shown_name)
	_usable_notes.erase(shown_name)
	var make_text := func() -> String:
		return tr("%s escapes! Remove it from the board - it takes its loot with it.") % shown_name
	await dialog.ask_ok(make_text, true, false, "Escaped")
	if gone.escape != null:
		await _runtime.apply_effects(gone.escape.pass_effects, "")
	var ended := await _runtime.fire_event(MissionRuntime.EVENT_MONSTER_ESCAPED)
	await _on_objectives_progressed()
	if ended != null:
		await _handle_game_over(ended)


func _wound_hero(slot: int) -> void:
	var hero_name := HeroCatalog.slot_name(slot)
	var is_last := _runtime.wound_count(slot) + 1 >= MissionRuntime.HERO_WOUND_LIMIT
	var question := tr("%s lost all hitpoints. Wound %s?") % [hero_name, hero_name]
	if is_last:
		question += tr("\n\nThis is %s's third wound - the game will be lost!") % hero_name
	if not await dialog.ask_yes_no(question):
		return
	await _apply_wound(slot)


## Adds the wound (no confirmation - the caller asked first) and shows it; the third wound
## loses the game.
func _apply_wound(slot: int) -> void:
	var hero_name := HeroCatalog.slot_name(slot)
	var wounds := _runtime.wound_hero(slot)
	interaction_dock.refresh_wounds(_runtime.hero_wounds)
	if _feat_tracker != null:
		_feat_tracker.on_wound(slot, wounds)
	if wounds >= MissionRuntime.HERO_WOUND_LIMIT:
		var defeat := MissionObjective.new()
		defeat.outcome = MissionObjective.Outcome.LOSE
		defeat.description = tr("%s was wounded a third time.") % hero_name
		await _handle_game_over(defeat)
		return
	var new_injury := _runtime.give_injury(slot) if wounds == 1 else ""  # (picked once)
	var injury := _runtime.injury_of(slot) if wounds == 2 else ""
	var health_override := _runtime.wound_health_override
	_runtime.wound_health_override = 0
	var make_text := func() -> String:
		var wound_text := tr("%s is %s.") % [hero_name, MissionRuntime.wound_label(wounds).to_lower()]
		if wounds == 1:
			wound_text += tr("\n\n%s gains the \"%s\" injury: put its card in your play area.") % [hero_name, tr(new_injury)]
		elif wounds == 2:
			wound_text += (tr("\n\n%s must flip their injury card (%s) to its major side.") % [hero_name, tr(injury)]) if injury != "" else (tr("\n\n%s must flip their injury card to its major side.") % hero_name)
		if health_override > 0:
			# Remembrance Hilt: the first hero wounded this round has this health instead.
			wound_text += tr("\n\nRemembrance Hilt: set %s's health to %d instead.") % [hero_name, health_override]
		return wound_text
	await dialog.ask_ok(make_text, true, false, "Wound")
	await _horn_of_courage(slot)
	# triggers can react to a wound ("when a hero is wounded"; the hero's name is handed on for a Test's prompt), then the objectives are checked
	var ended := await _runtime.fire_event(MissionRuntime.EVENT_HERO_WOUNDED, hero_name)
	await _on_objectives_progressed()
	if ended != null:
		await _handle_game_over(ended)


## Horn of Courage: after a hero is wounded another hero receives a random (advanced) benefit; on the "+" side the wearer gets one too.
func _horn_of_courage(wounded: int) -> void:
	var wearers := _runtime.trinket_wearers("TRINKET4_ID")
	if wearers.is_empty():
		return
	var wearer: int = wearers[0]["slot"]
	var others: Array[int] = []
	for slot in player_roster:
		if slot != wounded:
			others.append(slot)
	var receivers: Array[int] = []
	if bool(wearers[0]["upgraded"]) and player_roster.has(wearer):
		receivers.append(wearer)
		others.erase(wearer)
	if not others.is_empty():
		receivers.append(others.pick_random())
	if receivers.is_empty():
		return
	var benefit_picks: Array = []  # [hero name, benefit] - picked once (random)
	for receiver in receivers:
		benefit_picks.append([HeroCatalog.slot_name(receiver), TrinketBenefits.pick(true)])
	var make_text := func() -> String:
		var lines: Array[String] = [tr("Horn of Courage - %s was wounded.") % HeroCatalog.slot_name(wounded)]
		for pick in benefit_picks:
			lines.append(tr("%s receives a benefit: %s.") % [pick[0], pick[1]])
		return "\n\n".join(lines)
	await dialog.ask_ok(make_text, true, false, "Horn of Courage")


## Shared by both ends of the objectives DAG: the checkpoint-driven path
## above (which needs the synchronous-return-value dance to avoid racing
## the round loop, see _advance_to()'s own comment) and the event-driven
## path (_on_game_over_requested() below, triggered by a PropAction firing
## mid-Player-phase) - a signal is safe there specifically because nothing
## in PlayerInteractionController continues an internal loop afterward
## that would need to wait on this finishing.
func _handle_game_over(objective: MissionObjective) -> void:
	end_phase_button.disabled = true
	var won := objective.outcome == MissionObjective.Outcome.WIN
	var outcome_of := func() -> String: return tr("Victory!") if won else tr("Defeat.")
	var make_text := func() -> String: return "%s\n%s" % [outcome_of.call(), _runtime.objective_text(objective)]
	var make_title := func() -> String: return outcome_of.call().trim_suffix("!").trim_suffix(".")
	await dialog.ask_ok(make_text, true, false, make_title)
	if _feat_tracker != null:
		_feat_tracker.on_quest_end(won)
		await _drain_feat_queue()
	_exit_mission({
		"won": objective.outcome == MissionObjective.Outcome.WIN,
		"chapter_id": GameState.campaign_chapter_id,
		"mission_variables": _runtime.get_variables_state(),
		"loot": _runtime.collected_loot.duplicate(),
	})


## PlayerInteractionController.fire_prop_action() can end the game live,
## the instant a player reports finding/doing something - not just at a
## checkpoint boundary (see MissionRuntime.fire_event()'s own doc).
func _on_game_over_requested(objective: MissionObjective) -> void:
	await _handle_game_over(objective)


## A fired PropAction can advance the DAG frontier and/or queue a Show
## Stage reveal, a Remove Object removal, or a Move Object relocation
## without necessarily ending the game (game_over_requested alone wouldn't
## cover any of those) - refreshes the objective label and drains all
## three pending queues the same way _advance_to() does for the
## checkpoint-driven path.
## Carries out what the effects queued for the board, in the order the queues have always been drained: stage reveals,
## a Table switch, removals, show / hide, moves, monster spawns, highlights. Called after a checkpoint / action, and by
## MissionRuntime itself (world_flush_requested) right before an effect that shows a dialog, so a Show Message after a
## Show Stage in an effects list comes after the stage setup.
func drain_world_queues() -> void:
	for group_id in _runtime.drain_pending_stage_reveals():
		await show_stage(group_id)
	var table_switch := _runtime.drain_pending_table_switch()
	if table_switch != "":
		await _switch_table(table_switch)
	for removed_id in _runtime.drain_pending_object_removals():
		_remove_object(removed_id)
	_set_objects_visible(_runtime.drain_pending_object_shows(), true)
	_set_objects_visible(_runtime.drain_pending_object_hides(), false)
	for move in _runtime.drain_pending_object_moves():
		_apply_object_move(move)
	for departure in _runtime.drain_pending_ally_departures():
		await _run_ally_event(departure)
	for gone in _runtime.drain_pending_monster_removals():
		var gone_name := _who(gone)
		await dialog.ask_ok(func() -> String: return tr("Take %s off the board.") % gone_name, true, false, "Monsters")
	for spawn_request in _runtime.drain_pending_monster_spawns():
		await _run_monster_spawn(spawn_request)
	for highlight_request in _runtime.drain_pending_highlights():
		await _run_highlight(highlight_request)
	for ally_event in _runtime.drain_pending_ally_events():
		await _run_ally_event(ally_event)


func _on_world_flush_requested() -> void:
	await drain_world_queues()
	_runtime.mark_world_flushed()


func _on_objectives_progressed() -> void:
	_refresh_objective_label()
	await _show_optional_completions()
	await drain_world_queues()
