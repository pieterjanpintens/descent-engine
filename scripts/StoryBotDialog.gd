class_name StoryBotDialog
extends PlayerDialog

## The "table" of the story bot (StoryBot): MissionRuntime talks to it exactly as to the real dialog, but it answers at once - an OK is
## simply read, a yes/no question and a Test are answered at random (the bot plays many runs, so both answers get tried) - and every text is
## handed to `on_text` (what goes into the bot's transcript). Never added to the scene tree, so none of PlayerDialog's widgets exist.

## Callable(kind: String, text: String, answer: String): every dialog, for the transcript.
var on_text: Callable
var rng: RandomNumberGenerator
## Chance that a Test is passed (0-1).
var pass_chance := 0.5
## Roll two black dice for a Test (advantages turned into successes when `use_advantage`) instead of all or nothing.
var use_dice := false
var use_advantage := true
## Chance that a yes/no question is answered yes (0-1).
var yes_chance := 0.5


func ask_ok(text_source: Variant, _dim: bool = true, _large: bool = false, _log_title: Variant = "", _left_image: Texture2D = null, _right_image: Texture2D = null, _narrate: bool = false) -> void:
	_tell("message", _text(text_source), "")


## The answer the author fixed for the next Ask Question (Effect.BotAnswer, set by MissionRuntime._run_question()); used once.
var forced_answer: int = Effect.BotAnswer.RANDOM
## The same for a question with a list of options: the index of the option to take, -1 = at random; used once.
var forced_option: int = -1


func ask_message(text_source: Variant, _log_title: Variant = "", _narrate: bool = false) -> void:
	await ask_ok(text_source)


func ask_yes_no(text: String, _narrate: bool = false) -> bool:
	var yes := rng.randf() < yes_chance
	if forced_answer != Effect.BotAnswer.RANDOM:
		yes = forced_answer == Effect.BotAnswer.YES
		forced_answer = Effect.BotAnswer.RANDOM
	_tell("question", text, "yes" if yes else "no")
	return yes


## Only Tests ask for a count: with dice the roll of two black dice, else all or nothing (so the pass and the fail branch both get played).
func ask_count(text: String, min_value: int = 0, max_value: int = 99, _left_image: Texture2D = null, _right_image: Texture2D = null, _allow_cancel: bool = false) -> int:
	if use_dice:
		var rolled := clampi(Dice.successes(Dice.roll(Dice.TEST_POOL, rng), 0, use_advantage), min_value, max_value)
		_tell("test", text, "%d successes" % rolled)
		return rolled
	var passed := rng.randf() < pass_chance
	var value := max_value if passed else min_value
	_tell("test", text, "passed" if passed else "failed")
	return value


func ask_choice(text: String, option_labels: Array[String], option_disabled: Array[bool] = [], allow_cancel: bool = true, _narrate: bool = false, _option_details: Array[String] = []) -> int:
	var open: Array[int] = []
	for index in option_labels.size():
		if index >= option_disabled.size() or not option_disabled[index]:
			open.append(index)
	if open.is_empty():
		return -1 if allow_cancel else 0
	var picked: int = open[rng.randi() % open.size()]
	if open.has(forced_option):
		picked = forced_option
	forced_option = -1
	_tell("choice", text, option_labels[picked])
	return picked


func ask_narrative(pages: Array[String], _log_title: Variant = "", _dim: bool = true, _on_page: Callable = Callable(), _narrate: bool = false, _log_pages: Array = []) -> void:
	for page in pages:
		_tell("message", page, "")


func encounter_begin(_texture: Texture2D, title: String) -> void:
	_tell("message", "Encounter: %s" % title, "")


## An encounter page: read, and one of its choices at random.
func encounter_page(text: String, question: String, choices: Array[String], _picture: Texture2D = null) -> int:
	var shown := text if question == "" else text + "\n" + question
	if choices.is_empty():
		_tell("message", shown, "")
		return 0
	var picked := rng.randi() % choices.size()
	_tell("choice", shown, choices[picked])
	return picked


func encounter_answer_chosen(_text: String) -> void:
	pass


func encounter_end(_title: String, _log_pages: Array) -> void:
	pass


func _text(source: Variant) -> String:
	return str(source.call()) if source is Callable else str(source)


func _tell(kind: String, text: String, answer: String) -> void:
	if on_text.is_valid():
		on_text.call(kind, text, answer)
