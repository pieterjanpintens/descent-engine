class_name ChatterboxEngine
extends Node

## The expressive narration engine: Chatterbox (Resemble AI, MIT, https://github.com/resemble-ai/chatterbox) in a Python virtual
## environment of its own in the user folder, installed on demand (install()), and a helper process (data/narration/
## chatterbox_server.py) that keeps the model loaded and renders one sentence per request over HTTP on 127.0.0.1. Owned by the
## Narrator (Narrator.expressive).
##
## Rendering is never waited for: clips (ExpressiveNarration) are queued - `request(clips, urgent)` - and rendered in the background
## one by one into the cache; the narrator plays a text from the cache once all its clips are there and reads it with Piper until
## then. Chatterbox copies a voice from a short sample, so each Piper voice keeps its sound: before the first clip of a voice a
## it makes a reference clip, a relay sample made from a Piper reading (ExpressiveNarration.ref_path()). Optional and experimental: it needs about 9 GB and,
## to be fast enough, a graphics card (an NVIDIA one on Windows / Linux).

signal status_changed
signal clip_ready(key: String)

const ROOT := "user://chatterbox/"
const VENV := ROOT + "venv/"
const SERVER_SOURCE := "res://data/narration/chatterbox_server.py"
const SERVER := ROOT + "chatterbox_server.py"
const INSTALLED_MARK := ROOT + "installed.txt"
const INSTALL_LOG := ROOT + "install.log"
const SERVER_LOG := ROOT + "server.log"
const PACKAGES := "chatterbox-tts==0.1.7"
const TORCH := ["torch==2.6.0", "torchaudio==2.6.0"]
const CUDA_INDEX := "https://download.pytorch.org/whl/cu124"
const DOWNLOAD_SIZE_TEXT := "about 9 GB"
const START_TIMEOUT_SEC := 180.0
const MAX_FAILURES := 3  ## failed renders in a row before the queue is dropped (shown as an error in the options)

var installing := false
var install_status := ""
var last_error := ""

var _queue: Array = []  # clips waiting, urgent ones in front
var _queued := {}  # key -> true
var _bake: Array = []  ## clips of "Prepare all voices" (prepare_all()): rendered after what the screen queued, kept when screens change
var _urgent_keys := {}  # keys of clips a text being read right now asked for - set_background() keeps them
var _working := false
var _pid := -1
var _port := 0
var _token := ""
var _ref_thread: Thread
var _failures := 0


func _exit_tree() -> void:
	if _pid > 0 and OS.is_process_running(_pid):
		OS.kill(_pid)
	if _ref_thread != null:
		_ref_thread.wait_to_finish()


## The Python of the engine's own virtual environment.
static func python_path() -> String:
	var relative := "Scripts/python.exe" if OS.get_name() == "Windows" else "bin/python"
	return ProjectSettings.globalize_path(VENV + relative)


static func is_installed() -> bool:
	return FileAccess.file_exists(INSTALLED_MARK) and FileAccess.file_exists(python_path())


## Installed and switched on in the options.
static func is_active() -> bool:
	return PlayerSettings.expressive_narration and is_installed()


func pending_count() -> int:
	return _queue.size()


## Queue clips that are not cached yet. `urgent` (a text being read right now) goes before what a pre-render queued.
func request(clips: Array, urgent: bool = false) -> void:
	if not is_active():
		return
	var fresh: Array = []
	for clip in clips:
		if urgent:
			_urgent_keys[clip["key"]] = true
		if FileAccess.file_exists(clip["path"]):
			continue
		if _queued.has(clip["key"]):
			if urgent:  # move it to the front
				for i in _queue.size():
					if _queue[i]["key"] == clip["key"]:
						_queue.remove_at(i)
						break
				fresh.append(clip)
			continue
		_queued[clip["key"]] = true
		fresh.append(clip)
	if fresh.is_empty():
		return
	_queue = fresh + _queue if urgent else _queue + fresh
	_failures = 0
	status_changed.emit()
	if not _working:
		_work()


## Replaces everything a pre-render queued (ExpressivePrerender, when a screen opens) with `parts`: clip lists in priority order, the
## nearest first. What is being read right now (urgent) stays in front. Within each part, the first clip of every voice that has no
## relay sample yet comes first, so the slow sample (ChatterboxEngine._make_ref()) is made before that voice is needed.
func set_background(parts: Array) -> void:
	if not is_active():
		return
	var kept: Array = []
	for clip in _queue:
		if _urgent_keys.has(clip["key"]):
			kept.append(clip)
		else:
			_queued.erase(clip["key"])
	var ordered: Array = []
	for part in parts:
		var lead: Array = []
		var rest: Array = []
		var voices := {}
		for clip in part:
			if FileAccess.file_exists(clip["path"]) or _queued.has(clip["key"]):
				continue
			_queued[clip["key"]] = true
			var voice := "%s|%s" % [clip["voice_id"], clip["lang"]]
			if not voices.has(voice) and not FileAccess.file_exists(ExpressiveNarration.ref_path(clip["voice_id"], clip["lang"])):
				voices[voice] = true
				lead.append(clip)
			else:
				rest.append(clip)
		ordered.append_array(lead)
		ordered.append_array(rest)
	ordered.append_array(_bake_left(true))
	_queue = kept + ordered
	_failures = 0
	status_changed.emit()
	if not _working and not _queue.is_empty():
		_work()


## "Prepare all voices": `clips` are rendered after whatever the current screen queued, and stay queued when another screen replaces the
## background (set_background()) - until they are all cached or the game closes. Returns how many still had to be rendered.
func prepare_all(clips: Array) -> int:
	if not is_active():
		return 0
	_bake = clips
	var added := _bake_left(true)
	_queue.append_array(added)
	_failures = 0
	status_changed.emit()
	if not _working and not _queue.is_empty():
		_work()
	return prepare_all_left()


## How many clips of "Prepare all voices" are not rendered yet.
func prepare_all_left() -> int:
	var count := 0
	var seen := {}
	for clip in _bake:
		if not seen.has(clip["key"]) and not FileAccess.file_exists(clip["path"]):
			seen[clip["key"]] = true
			count += 1
	return count


## The "Prepare all voices" clips not cached yet; `claim` = only those not queued yet, marked queued.
func _bake_left(claim: bool) -> Array:
	var left: Array = []
	var still: Array = []
	for clip in _bake:
		if FileAccess.file_exists(clip["path"]):
			continue
		still.append(clip)
		if claim and _queued.has(clip["key"]):
			continue
		if claim:
			_queued[clip["key"]] = true
		left.append(clip)
	_bake = still
	return left


## Drop everything queued (the player switched it off).
func clear_queue() -> void:
	_queue.clear()
	_queued.clear()
	_urgent_keys.clear()
	_bake.clear()
	status_changed.emit()


func status_text() -> String:
	if installing:
		return install_status
	if not is_installed():
		return ""
	if last_error != "":
		return tr("Expressive voices: %s") % last_error
	if not _queue.is_empty():
		return tr_n("Expressive voices: %d sentence waiting to be rendered.", "Expressive voices: %d sentences waiting to be rendered.", _queue.size()) % _queue.size()
	return tr("Expressive voices are installed. Sentences are rendered in the background and used once they are ready.")


func _work() -> void:
	_working = true
	while not _queue.is_empty() and is_active():
		var clip: Dictionary = _queue[0]
		var ok := FileAccess.file_exists(clip["path"])
		if not ok:
			if not await _ensure_server():
				break
			ok = await _render(clip)
		if not _queue.is_empty() and _queue[0] == clip:
			_queue.pop_front()
		_queued.erase(clip["key"])
		_urgent_keys.erase(clip["key"])
		if ok:
			_failures = 0
			last_error = ""
			clip_ready.emit(clip["key"])
		else:
			_failures += 1
			if _failures >= MAX_FAILURES:
				clear_queue()
		status_changed.emit()
	_working = false


func _render(clip: Dictionary) -> bool:
	var ref := ExpressiveNarration.ref_path(clip["voice_id"], clip["lang"])
	if not FileAccess.file_exists(ref) and ExpressiveNarration.is_recording(clip["voice_id"]):
		last_error = tr("a recorded voice is missing")
		return false
	if not FileAccess.file_exists(ref) and not await _make_ref(clip, ref):
		last_error = tr("couldn't make a sample of the voice '%s' (is it installed?)") % clip["voice_id"]
		return false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(str(clip["path"]).get_base_dir()))
	var body := {
		"text": clip["text"], "lang": clip["lang"], "ref": ProjectSettings.globalize_path(ref),
		"exaggeration": clip["exaggeration"], "cfg": clip["cfg"], "out": ProjectSettings.globalize_path(clip["path"]),
	}
	var answer := await _call(HTTPClient.METHOD_POST, "/render", body, 0.0)
	if not answer.get("ok", false):
		last_error = str(answer.get("error", tr("the helper didn't answer")))
		return false
	return FileAccess.file_exists(clip["path"])


## The relay sample of the Piper voice the clip copies (ExpressiveNarration.ref_path()): Piper reads ref_text() (in a thread - it takes
## a second), then Chatterbox reads relay_text() copying that reading.
func _make_ref(clip: Dictionary, ref: String) -> bool:
	if not NarratorVoices.model_installed(clip["model"]):
		return false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ExpressiveNarration.REF_DIR))
	var piper_ref := ExpressiveNarration.piper_ref_path(clip["voice_id"], clip["lang"])
	if not FileAccess.file_exists(piper_ref):
		_ref_thread = Thread.new()
		_ref_thread.start(Narrator.render_with_piper.bind(clip["model"], clip["speaker"], ExpressiveNarration.ref_text(clip["lang"]),
				ProjectSettings.globalize_path(piper_ref)))
		while _ref_thread.is_alive():
			await get_tree().process_frame
		var made: bool = _ref_thread.wait_to_finish()
		_ref_thread = null
		if not made or not FileAccess.file_exists(piper_ref):
			return false
	var body := {
		"text": ExpressiveNarration.relay_text(clip["lang"]), "lang": clip["lang"], "ref": ProjectSettings.globalize_path(piper_ref),
		"exaggeration": ExpressiveNarration.RELAY_EXAGGERATION, "cfg": ExpressiveNarration.RELAY_CFG, "out": ProjectSettings.globalize_path(ref),
	}
	var answer := await _call(HTTPClient.METHOD_POST, "/render", body, 0.0)
	return answer.get("ok", false) and FileAccess.file_exists(ref)


func _ensure_server() -> bool:
	if _pid > 0 and OS.is_process_running(_pid):
		return true
	var source := FileAccess.get_file_as_bytes(SERVER_SOURCE)
	if source.is_empty():
		last_error = tr("the helper script is missing")
		return false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ROOT))
	var out := FileAccess.open(SERVER, FileAccess.WRITE)
	out.store_buffer(source)
	out.close()
	var crypto := Crypto.new()
	_token = crypto.generate_random_bytes(16).hex_encode()
	for attempt in 2:
		_port = randi_range(41000, 48999)
		_pid = OS.create_process(python_path(), PackedStringArray([ProjectSettings.globalize_path(SERVER), "--port", str(_port),
				"--token", _token, "--log", ProjectSettings.globalize_path(SERVER_LOG)]), false)
		if _pid <= 0:
			break
		var started := Time.get_ticks_msec()
		while OS.is_process_running(_pid) and Time.get_ticks_msec() - started < START_TIMEOUT_SEC * 1000.0:
			var status := await _call(HTTPClient.METHOD_GET, "/status", null, 3.0)
			if status.get("ok", false):
				return true
			await get_tree().create_timer(0.5).timeout
		if OS.is_process_running(_pid):
			OS.kill(_pid)
	_pid = -1
	last_error = tr("the helper didn't start (see %s)") % ProjectSettings.globalize_path(SERVER_LOG)
	return false


## One request to the helper; {} when it failed, else its JSON answer. `timeout` 0 = wait as long as it takes (the first render
## loads the model).
func _call(method: int, path: String, body: Variant, timeout: float) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = timeout
	add_child(http)
	var headers := PackedStringArray(["X-Token: " + _token, "Content-Type: application/json"])
	var data := JSON.stringify(body) if body != null else ""
	if http.request("http://127.0.0.1:%d%s" % [_port, path], headers, method, data) != OK:
		http.queue_free()
		return {}
	var result: Array = await http.request_completed
	http.queue_free()
	if result[0] != HTTPRequest.RESULT_SUCCESS:
		return {}
	var parsed: Variant = JSON.parse_string((result[3] as PackedByteArray).get_string_from_utf8())
	return parsed if parsed is Dictionary else {}


# --- Installing -------------------------------------------------------------------------------------------------------------------


## Makes the virtual environment and installs PyTorch, Chatterbox and the model files. Needs Python 3.10 - 3.13 on the computer
## (PlayerSettings.chatterbox_python, else `python` / `python3` / `py`). Progress in `install_status` (status_changed).
func install() -> void:
	if installing:
		return
	installing = true
	last_error = ""
	_set_install_status(tr("Looking for Python..."))
	var base := find_python()
	if base == "":
		installing = false
		_set_install_status(tr("Python 3.10 - 3.13 is needed to install the expressive voices. Install it from python.org and try again."))
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ROOT))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(INSTALLED_MARK))
	var done_file := ProjectSettings.globalize_path(ROOT + "install.exit")
	DirAccess.remove_absolute(done_file)
	var log_path := ProjectSettings.globalize_path(INSTALL_LOG)
	var server := ProjectSettings.globalize_path(SERVER)
	var out := FileAccess.open(SERVER, FileAccess.WRITE)
	out.store_buffer(FileAccess.get_file_as_bytes(SERVER_SOURCE))
	out.close()
	var torch := " ".join(TORCH) + (" --index-url " + CUDA_INDEX if _has_nvidia() else "")
	var py := python_path()
	var venv := ProjectSettings.globalize_path(VENV).trim_suffix("/")
	var steps := [
		["\"%s\" -m venv \"%s\"" % [base, venv], tr("Making the environment...")],
		["\"%s\" -m pip install --upgrade pip" % py, tr("Updating pip...")],
		["\"%s\" -m pip install %s" % [py, torch], tr("Downloading PyTorch (about 2.5 GB)...")],
		["\"%s\" -m pip install %s" % [py, PACKAGES], tr("Downloading Chatterbox...")],
		["\"%s\" \"%s\" --download" % [py, server], tr("Downloading the voice models (about 6 GB)...")],
	]
	var script_path: String
	var lines := PackedStringArray()
	if OS.get_name() == "Windows":
		script_path = ProjectSettings.globalize_path(ROOT + "install.bat")
		lines.append("@echo off")
		lines.append("chcp 65001 > nul")
		for i in steps.size():
			lines.append("echo ##STEP %d >> \"%s\"" % [i, log_path])
			lines.append("%s >> \"%s\" 2>&1 || goto fail" % [steps[i][0], log_path])
		lines.append("echo 0 > \"%s\"" % done_file)
		lines.append("exit /b 0")
		lines.append(":fail")
		lines.append("echo 1 > \"%s\"" % done_file)
	else:
		script_path = ProjectSettings.globalize_path(ROOT + "install.sh")
		for i in steps.size():
			lines.append("echo '##STEP %d' >> \"%s\"" % [i, log_path])
			lines.append("%s >> \"%s\" 2>&1 || { echo 1 > \"%s\"; exit 1; }" % [steps[i][0], log_path, done_file])
		lines.append("echo 0 > \"%s\"" % done_file)
	var script := FileAccess.open(script_path, FileAccess.WRITE)
	script.store_string("\n".join(lines) + "\n")
	script.close()
	var log_file := FileAccess.open(log_path, FileAccess.WRITE)
	log_file.store_string("Python: %s\n" % base)
	log_file.close()
	var pid: int
	if OS.get_name() == "Windows":
		pid = OS.create_process("cmd.exe", PackedStringArray(["/c", script_path]), false)
	else:
		pid = OS.create_process("/bin/sh", PackedStringArray([script_path]), false)
	if pid <= 0:
		installing = false
		_set_install_status(tr("Couldn't start the installation."))
		return
	while not FileAccess.file_exists(done_file):
		await get_tree().create_timer(1.0).timeout
		_set_install_status(_install_progress(log_path, steps))
		if not OS.is_process_running(pid) and not FileAccess.file_exists(done_file):
			break
	var code := FileAccess.get_file_as_string(done_file).strip_edges()
	installing = false
	if code == "0":
		var mark := FileAccess.open(INSTALLED_MARK, FileAccess.WRITE)
		mark.store_string(Time.get_datetime_string_from_system())
		mark.close()
		_set_install_status(tr("Expressive voices are installed."))
	else:
		_set_install_status(tr("The installation failed. Details are in %s") % log_path)


## Python 3.10 - 3.13 on this computer (its full path), or "".
static func find_python() -> String:
	var candidates: Array[String] = []
	if PlayerSettings.chatterbox_python != "":
		candidates.append(PlayerSettings.chatterbox_python)
	candidates.append_array(["python", "python3", "py"] as Array[String])
	for command in candidates:
		var output: Array = []
		var code := OS.execute(command, PackedStringArray(["-c", "import sys; print(sys.version_info[0] * 100 + sys.version_info[1]); print(sys.executable)"]), output, true)
		if code != 0 or output.is_empty():
			continue
		var lines := str(output[0]).strip_edges().split("\n")
		if lines.size() < 2:
			continue
		var version := lines[0].strip_edges().to_int()
		if version >= 310 and version <= 313:
			return lines[1].strip_edges()
	return ""


static func _has_nvidia() -> bool:
	if OS.get_name() == "macOS":
		return false
	var output: Array = []
	return OS.execute("nvidia-smi", PackedStringArray(["-L"]), output, true) == 0


func _install_progress(log_path: String, steps: Array) -> String:
	var text := FileAccess.get_file_as_string(log_path)
	var step := -1
	for found in RegEx.create_from_string("##STEP (\\d+)").search_all(text):
		step = found.get_string(1).to_int()
	if step < 0:
		return tr("Installing...")
	var last := ""
	for line in text.split("\n"):
		var clean := line.strip_edges()
		if clean != "" and not clean.begins_with("##STEP"):
			last = clean
	return "%s (%d/%d)\n%s" % [steps[step][1], step + 1, steps.size(), last.left(110)]


func _set_install_status(text: String) -> void:
	install_status = text
	status_changed.emit()
