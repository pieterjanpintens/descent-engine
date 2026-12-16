class_name VoiceRecordDialog
extends Window

## Records a player reading a short text, to be a hero's voice in the expressive narration (ChatterboxEngine copies a voice from about
## ten seconds of speech). Optional: the hero's predefined voice stays, Piper reads with it until a line has been rendered, and the
## recording can be removed again. Recording only - no audio file can be picked - so a voice is copied from someone at the table.
## The recording stays in the user folder (ExpressiveNarration.RECORDED_DIR) and is never put in a package or a release.
##
## Add it to the tree, then `await ask(hero, voice_id, recording_id)`: the new recording id, "" = remove the recording, or
## `recording_id` unchanged when cancelled.

signal done

const MAX_SEC := 20.0
const MIN_SEC := 4.0
const LOUD_PEAK := 0.02

var _hero := ""
var _voice_id := ""
var _result := ""
var _frames := PackedVector2Array()
var _peak := 0.0
var _recording := false
var _take: AudioStreamWAV  # the last recording, trimmed, not saved yet
var _saved_id := ""  # the take once saved (Try it, then Use this voice share the file)
var _mic: AudioStreamPlayer
var _capture: AudioEffectCapture
var _playback: AudioStreamPlayer

var _record_button: Button
var _listen_button: Button
var _try_button: Button
var _use_button: Button
var _remove_button: Button
var _level: ProgressBar
var _status: Label


func ask(hero: String, voice_id: String, recording_id: String) -> String:
	_hero = hero
	_voice_id = voice_id
	_result = recording_id
	title = tr("Record %s's voice") % hero
	exclusive = true
	unresizable = true
	transient = true
	close_requested.connect(_finish)
	_build(recording_id != "")
	popup_centered(Vector2i(560, 430))
	await done
	_stop_mic()
	hide()
	return _result


func _build(has_recording: bool) -> void:
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 16
	root.offset_top = 12
	root.offset_right = -16
	root.offset_bottom = -12
	root.add_theme_constant_override("separation", 10)
	add_child(root)
	var intro := Label.new()
	intro.text = tr("Read the text below aloud in the voice you want %s to have. About ten seconds; a quiet room and a headset microphone work best. %s's lines are then read in this voice, with feeling, once they have been rendered.") % [_hero, _hero]
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.custom_minimum_size.x = 500
	root.add_child(intro)
	var text := Label.new()
	text.text = ExpressiveNarration.reading_text(NarratorVoices.reading_language())
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.custom_minimum_size.x = 500
	text.add_theme_font_size_override("font_size", 18)
	text.add_theme_color_override("font_color", Color(1.0, 0.92, 0.75))
	root.add_child(text)
	_level = ProgressBar.new()
	_level.max_value = 1.0
	_level.show_percentage = false
	_level.custom_minimum_size.y = 10
	root.add_child(_level)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	root.add_child(row)
	_record_button = _button(row, tr("● Record"), _on_record_pressed)
	_listen_button = _button(row, tr("▶ Listen"), _on_listen_pressed)
	_try_button = _button(row, tr("Try it"), _on_try_pressed)
	_try_button.tooltip_text = tr("Hear a sentence read in the copied voice (takes a little while)")
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.x = 500
	_status.add_theme_font_size_override("font_size", 13)
	_status.modulate = Color(1, 1, 1, 0.8)
	root.add_child(_status)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(spacer)
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 8)
	root.add_child(bottom)
	_remove_button = _button(bottom, tr("Use the predefined voice"), _on_remove_pressed)
	_remove_button.visible = has_recording
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(gap)
	_button(bottom, tr("Cancel"), _finish)
	_use_button = _button(bottom, tr("Use this voice"), _on_use_pressed)
	_playback = AudioStreamPlayer.new()
	add_child(_playback)
	_refresh()


func _button(parent: Control, text: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(on_pressed)
	parent.add_child(button)
	return button


func _refresh() -> void:
	_record_button.text = tr("■ Stop") if _recording else (tr("● Record again") if _take != null else tr("● Record"))
	_listen_button.disabled = _take == null or _recording
	_try_button.disabled = _take == null or _recording
	_use_button.disabled = _take == null or _recording


func _process(_delta: float) -> void:
	if not _recording or _capture == null:
		return
	var available := _capture.get_frames_available()
	if available <= 0:
		return
	var frames := _capture.get_buffer(available)
	var peak := 0.0
	for frame in frames:
		peak = maxf(peak, maxf(absf(frame.x), absf(frame.y)))
	_level.value = peak
	_peak = maxf(_peak, peak)
	_frames.append_array(frames)
	var seconds := _frames.size() / AudioServer.get_mix_rate()
	_status.text = tr("Recording... %d s") % int(seconds)
	if seconds >= MAX_SEC:
		_stop_recording()


func _on_record_pressed() -> void:
	if _recording:
		_stop_recording()
		return
	if not ProjectSettings.get_setting("audio/driver/enable_input", false):
		_status.text = tr("The microphone is switched off for this game.")
		return
	Narrator.stop()
	_playback.stop()
	_setup_mic()
	_frames = PackedVector2Array()
	_peak = 0.0
	_capture.clear_buffer()
	_mic.play()
	_recording = true
	_refresh()


func _stop_recording() -> void:
	_recording = false
	_stop_mic()
	_level.value = 0.0
	if _peak < LOUD_PEAK:
		_status.text = tr("Heard only silence - check the microphone (Options > Voice).")
	else:
		var take := _trimmed(_frames)
		if take.data.size() / 2.0 / take.mix_rate < MIN_SEC:
			_status.text = tr("That was too short - read the whole text.")
		else:
			_take = take
			_saved_id = ""
			_status.text = tr("Recorded %.0f seconds. Listen to it, try it, or record again.") % (take.data.size() / 2.0 / take.mix_rate)
	_refresh()


func _on_listen_pressed() -> void:
	if _take != null:
		Narrator.stop()
		_playback.stream = _take
		_playback.play()


## Renders a sample sentence in the copied voice (the expressive voices must be on) and plays it.
func _on_try_pressed() -> void:
	if not ChatterboxEngine.is_active():
		_status.text = tr("Switch on the expressive voices in Options > Voice to try it.")
		return
	var trial := _save_take()
	if trial == "":
		return
	var character := NarratorCharacter.new()
	character.character_name = _hero
	character.voice_id = _voice_id
	character.is_hero = true
	character.recording_id = trial
	var speakers: Array[NarratorCharacter] = [character]
	var line := "[%s]%s[/%s]" % [_hero, NarratorVoices.sample_line(NarratorVoices.reading_language()), _hero]
	var clips := Narrator.expressive_clips(line, speakers)
	_try_button.disabled = true
	_status.text = tr("Rendering a sample... the first time the voice model has to load, this can take a minute.")
	Narrator.expressive.request(clips, true)
	var waited := 0.0
	while not ExpressiveNarration.all_cached(ExpressiveNarration.items(Narrator.pieces(line, speakers, NarratorVoices.reading_language()), NarratorVoices.reading_language())) and waited < 240.0:
		await get_tree().create_timer(0.5).timeout
		waited += 0.5
		if not visible:
			return
		if Narrator.expressive.last_error != "":
			_status.text = Narrator.expressive.status_text()
			_refresh()
			return
	_refresh()
	if waited >= 240.0:
		_status.text = tr("The sample isn't ready yet - try again in a moment.")
		return
	_status.text = ""
	if PlayerSettings.narration_enabled:
		Narrator.speak(line, speakers)


func _on_use_pressed() -> void:
	var id := _save_take()
	if id != "":
		_result = id
		_finish()


func _on_remove_pressed() -> void:
	_result = ""
	_finish()


func _finish() -> void:
	_recording = false
	_stop_mic()
	done.emit()


## Saves the take as a recording and returns its id ("rec_" + random), "" on failure. A trial (Try it) and the final choice of the
## same take share the file.
func _save_take() -> String:
	if _take == null:
		return ""
	if _saved_id != "" and FileAccess.file_exists(ExpressiveNarration.ref_path(_saved_id, "")):
		return _saved_id
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ExpressiveNarration.RECORDED_DIR))
	var id := "rec_" + Crypto.new().generate_random_bytes(6).hex_encode()
	if _take.save_to_wav(ExpressiveNarration.ref_path(id, "")) != OK:
		_status.text = tr("Couldn't save the recording.")
		return ""
	_saved_id = id
	return id


## Mono 16-bit with the quiet start and end cut off (a little margin kept).
func _trimmed(frames: PackedVector2Array) -> AudioStreamWAV:
	var rate := int(AudioServer.get_mix_rate())
	var threshold := maxf(LOUD_PEAK, _peak * 0.08)
	var first := 0
	var last := frames.size() - 1
	while first < last and maxf(absf(frames[first].x), absf(frames[first].y)) < threshold:
		first += 1
	while last > first and maxf(absf(frames[last].x), absf(frames[last].y)) < threshold:
		last -= 1
	var margin := int(rate * 0.2)
	first = maxi(0, first - margin)
	last = mini(frames.size() - 1, last + margin)
	var data := PackedByteArray()
	data.resize((last - first + 1) * 2)
	for i in range(first, last + 1):
		data.encode_s16((i - first) * 2, int(clampf((frames[i].x + frames[i].y) * 0.5, -1.0, 1.0) * 32767.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = rate
	stream.stereo = false
	stream.data = data
	return stream


## The same muted "Record" bus + AudioEffectCapture voice control and dictation use (made here when it doesn't exist yet).
func _setup_mic() -> void:
	if _mic != null:
		return
	if PlayerSettings.input_device != "" and PlayerSettings.input_device in AudioServer.get_input_device_list():
		AudioServer.input_device = PlayerSettings.input_device
	var bus := AudioServer.get_bus_index(VoiceListener.BUS_NAME)
	if bus == -1:
		AudioServer.add_bus()
		bus = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus, VoiceListener.BUS_NAME)
		AudioServer.add_bus_effect(bus, AudioEffectCapture.new(), 0)
		AudioServer.set_bus_mute(bus, true)
	_capture = AudioServer.get_bus_effect(bus, 0) as AudioEffectCapture
	_mic = AudioStreamPlayer.new()
	_mic.stream = AudioStreamMicrophone.new()
	_mic.bus = VoiceListener.BUS_NAME
	add_child(_mic)


func _stop_mic() -> void:
	if _mic != null:
		_mic.stop()
