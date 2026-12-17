class_name VoicePrepScreen
extends Control

## "Preparing the voices": a short loading screen before a mission or a campaign save game starts, while the expressive voices
## (ChatterboxEngine) render the lines of what is shown first (ExpressivePrerender.queue_mission() / queue_campaign() return them,
## already at the front of the queue). Ends by itself when they are all cached, when the engine has nothing left to do (an error,
## a voice that is not installed) or when the player presses "Continue without waiting" - the missing lines are then read by Piper
## as usual and keep rendering in the background. Covers the screen and takes the mouse while up.
##
## Use: `await VoicePrepScreen.wait_for(parent, clips)` - returns at once (nothing shown) when there is nothing to wait for; or
## `show_on(parent, clips)` (null = nothing to wait for), which does not block: the screen emits `finished` and frees itself.

signal finished

const POLL_SEC := 0.25
const IDLE_GIVE_UP_SEC := 3.0  ## the engine queue is empty but lines are still missing: nothing more will come

var _clips: Array = []
var _bar: ProgressBar
var _count: Label
var _status: Label
var _skipped := false


## Shows the screen on `parent` until the clips are ready (or skipped).
static func wait_for(parent: Node, clips: Array) -> void:
	var screen := show_on(parent, clips)
	if screen != null:
		await screen.finished


## The screen on `parent` (it frees itself when done), or null when there is nothing to wait for.
static func show_on(parent: Node, clips: Array) -> VoicePrepScreen:
	var unique := _unique(clips)
	if unique.is_empty() or not ExpressivePrerender.active() or _ready_count(unique) == unique.size():
		return null
	var screen := VoicePrepScreen.new()
	screen._clips = unique
	parent.add_child(screen)
	return screen


static func _unique(clips: Array) -> Array:
	var seen := {}
	var result: Array = []
	for clip in clips:
		if not seen.has(clip["key"]):
			seen[clip["key"]] = true
			result.append(clip)
	return result


static func _ready_count(clips: Array) -> int:
	var count := 0
	for clip in clips:
		if FileAccess.file_exists(clip["path"]):
			count += 1
	return count


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 100
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.82)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var card := StoryCard.build(12)
	(card["root"] as Control).custom_minimum_size = Vector2(440, 0)
	center.add_child(card["root"])
	var content: VBoxContainer = card["content"]
	content.add_child(StoryCard.title(tr("Preparing the voices")))
	content.add_child(StoryCard.text(tr("The first lines are being rendered so the story can be read with feeling. The rest is rendered while you play.")))
	_bar = ProgressBar.new()
	_bar.min_value = 0
	_bar.max_value = _clips.size()
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(0, 14)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.22, 0.2, 0.24)
	track.set_corner_radius_all(4)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.86, 0.45, 0.12)
	fill.set_corner_radius_all(4)
	_bar.add_theme_stylebox_override("background", track)
	_bar.add_theme_stylebox_override("fill", fill)
	content.add_child(_bar)
	_count = StoryCard.text("")
	content.add_child(_count)
	_status = StoryCard.text("")
	_status.add_theme_font_size_override("font_size", 12)
	_status.modulate = Color(1, 1, 1, 0.7)
	content.add_child(_status)
	var skip := StoryCard.dialog_button(tr("Continue without waiting"))
	skip.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	skip.pressed.connect(func(): _skipped = true)
	content.add_child(skip)
	_watch()


func _watch() -> void:
	var idle := 0.0
	while true:
		var ready_count := _ready_count(_clips)
		_bar.value = ready_count
		_count.text = tr("%d of %d lines ready") % [ready_count, _clips.size()]
		var engine: ChatterboxEngine = Narrator.expressive
		_status.text = engine.last_error
		_status.visible = engine.last_error != ""
		if _skipped or ready_count >= _clips.size() or not ExpressivePrerender.active():
			break
		idle = idle + POLL_SEC if engine.pending_count() == 0 else 0.0
		if idle >= IDLE_GIVE_UP_SEC:
			break
		await get_tree().create_timer(POLL_SEC).timeout
	finished.emit()
	queue_free()
