class_name CreatorPlayMenu
extends PopupMenu

## "Play" menu of the Creator (MenuBar/Play): test the mission you are editing without saving it first.
##  - Play: starts the Player on the editor's mission as it is now (unsaved tweaks included; the file is not touched).
##  - Play from snapshot: starts the Player and loads a snapshot onto the mission as it is now - the progress of the
##    snapshot (what was revealed, fired, used, the variables, the monsters...) on your edited definition.
## In the Player: F9 takes a snapshot, F10 rolls back to it, Ctrl+E returns here with everything as you left it.
## See DebugSession / MissionProgress for the mechanism.

@export var layered_map: LayeredMap
@export var save_load: CreatorSaveLoad  ## the File menu - it owns the mission's file path and starts the Player

## Explicit ids: an item added without one gets its INDEX as id, which collided with FAST_START (the submenu item has
## index 1), so the check mark was set on the submenu entry instead of the check item.
enum Action { PLAY = 0, FAST_START = 1, FORGET_PARTY = 2, TRACK = 3, STORY_BOT = 4, SNAPSHOTS = 10, OVERLORD }

var _snapshots: PopupMenu
var _story_bot: StoryBotWindow


func _ready() -> void:
	add_item("Play", Action.PLAY, (KEY_MASK_CMD_OR_CTRL | KEY_ENTER) as Key)
	_snapshots = PopupMenu.new()
	_snapshots.name = "Snapshots"
	add_child(_snapshots)
	add_submenu_node_item("Play from snapshot", _snapshots, Action.SNAPSHOTS)
	add_separator()
	add_check_item("Fast start (skip setup dialogs and banners)", Action.FAST_START)
	add_check_item("The app moves the monsters", Action.TRACK)
	add_check_item("The app plays the overlord", Action.OVERLORD)
	add_item("Forget the remembered party", Action.FORGET_PARTY)
	add_separator()
	add_item("Test with the story bot…", Action.STORY_BOT)
	set_item_tooltip(get_item_index(Action.STORY_BOT), "Plays the mission's logic many times on its own and reports whether it can be won, where it gets stuck and what never happens.")
	id_pressed.connect(_on_id_pressed)
	_snapshots.index_pressed.connect(_on_snapshot_chosen)
	about_to_popup.connect(_refresh)


func _refresh() -> void:
	set_item_checked(get_item_index(Action.FAST_START), DebugSession.fast())
	set_item_checked(get_item_index(Action.TRACK), DebugSession.track())
	set_item_checked(get_item_index(Action.OVERLORD), DebugSession.overlord_mode() == Overlord.Mode.APP)
	_snapshots.clear()
	var key := _key()
	for slot in DebugSession.SLOTS:
		_snapshots.add_item(DebugSession.slot_label(key, slot))
		_snapshots.set_item_disabled(_snapshots.item_count - 1, not DebugSession.slot_exists(key, slot))


func _key() -> String:
	return DebugSession.mission_key(layered_map.mission, save_load.current_path)


func _on_id_pressed(id: int) -> void:
	match id:
		Action.PLAY:
			save_load.start_play("")
		Action.FAST_START:
			DebugSession.set_fast(not DebugSession.fast())
		Action.TRACK:
			DebugSession.set_track(not DebugSession.track())
		Action.OVERLORD:
			DebugSession.set_overlord_mode(Overlord.Mode.OFF if DebugSession.overlord_mode() == Overlord.Mode.APP else Overlord.Mode.APP)
		Action.FORGET_PARTY:
			DebugSession.forget_party()
		Action.STORY_BOT:
			open_story_bot()


## Opens the story bot window on the mission in the editor (also the tutorial's "Do it for me").
func open_story_bot() -> StoryBotWindow:
	if _story_bot == null:
		_story_bot = StoryBotWindow.new()
		_story_bot.mission_provider = func() -> MissionData: return layered_map.mission
		_story_bot.apply_change = func(label: String, mutate: Callable) -> void:
			save_load.operation_history.record(label, mutate)
			layered_map.notify_objects_changed()
		get_parent().get_parent().add_child(_story_bot)  # MainLayout: a Control, so the window gets the editors' look
	var mission := layered_map.mission
	_story_bot.open_mission(mission, mission.mission_name if mission.mission_name != "" else "(untitled)")
	return _story_bot


func _on_snapshot_chosen(index: int) -> void:
	save_load.start_play(DebugSession.SLOTS[index])
