class_name CampaignBot
extends RefCounted

## The story bot for a whole campaign: plays it from the start many times with the REAL campaign rules (CampaignState) - every chapter on
## offer (and now and then a side quest) in a random order; a mission chapter is played by the mission story bot (StoryBot, one game, with the
## values the campaign gives the mission), a narrative chapter by picking random answers among those on offer. Reports how often the end is
## reached, where it gets stuck, and which chapters, side quests, acts and places never came up.

var campaign: Campaign
var folder := ""
var runs := 20
## Settings handed to the mission bot.
var roster: Array[int] = [0, 1, 2, 3]
## Optional Callable(game index) -> Array[int]: a new party for every campaign game (the balance test; the same party plays the whole
## campaign).
var roster_picker: Callable
var difficulty := 2
var wound_chance := 0.0
var pass_chance := 0.5
var walk_map := true
var use_dice := true
var use_advantage := true
var heal_every := 4
var focus := 0.7
var heal_amount := 3
var use_overlord := false
var max_rounds := 30
## true: every mission counts as won (only the campaign's own structure is tested); false: the missions are played.
var missions_always_won := false
## A mission the bot cannot finish (stuck) is counted as won so the campaign can go on (and reported).
var stuck_counts_as_won := true
## The same chapter lost this many times in a row = the campaign is stuck there.
const MAX_LOSSES := 6
const MAX_STEPS := 300
var on_progress: Callable
## Callable(text): what is being played now, for the window.
var on_status: Callable
## Set to stop: the mission being played ends at the next pause and run_all() reports the games finished so far.
var cancelled := false
var seed := 1

var _missions: Dictionary = {}  ## file -> MissionData (loaded once)
var _seen: Dictionary = {}
var _mission_stats: Dictionary = {}  ## chapter title -> {win, lose, stuck, rounds (sum over the wins)}
var _mission_files: Dictionary = {}  ## chapter title -> mission file
var _lines: Array[String] = []
var _keep := false


func run_all() -> Dictionary:
	_seen.clear()
	_mission_stats.clear()
	_mission_files.clear()
	var outcomes := {}
	var steps_total := 0
	var finished := 0
	var sample: Array[String] = []
	var played := 0
	for index in runs:
		if cancelled:
			break
		_keep = sample.is_empty()
		_status_game = "Campaign %d of %d" % [index + 1, runs]
		_status(_status_game)
		if roster_picker.is_valid():
			roster.assign(roster_picker.call(index))
		var result := await _run_once(seed + index * 7919)
		if result["outcome"] == "cancelled":
			break
		played += 1
		outcomes[result["outcome"]] = int(outcomes.get(result["outcome"], 0)) + 1
		if result["outcome"] == "complete":
			finished += 1
			steps_total += int(result["steps"])
		if _keep:
			sample = result["lines"]
		if on_progress.is_valid():
			on_progress.call(index + 1, runs)
			await (Engine.get_main_loop() as SceneTree).process_frame
	return {"runs": played, "cancelled": cancelled, "complete": finished, "outcomes": outcomes, "chapters_avg": float(steps_total) / finished if finished > 0 else 0.0,
		"missions": _mission_stats, "mission_files": _mission_files, "party_size": roster.size(), "never": _never(), "sample": sample,
		"settings": "%d runs, %d heroes, difficulty %d, %s" % [played, roster.size(), difficulty,
			"every mission counts as won" if missions_always_won else "missions played by the bot (stuck = %s)" % ("won" if stuck_counts_as_won else "lost")]}


func _run_once(run_seed: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = run_seed
	_lines.clear()
	var state := CampaignState.new()
	state.campaign_folder = folder
	state.difficulty = difficulty
	state.ensure_started(campaign)
	var losses := {}
	var steps := 0
	var last_act := -1
	while not state.campaign_complete:
		await StoryBot.breathe()
		if cancelled:
			return {"outcome": "cancelled", "steps": steps, "lines": []}
		if state.current_act != last_act and state.current_act < campaign.acts.size():
			last_act = state.current_act
			_mark("act", str(last_act))
			_note("== Act %d: %s" % [last_act + 1, campaign.acts[last_act].act_name])
		_mark_places(state)
		steps += 1
		if steps > MAX_STEPS:
			return _done("stuck: more than %d chapters played without reaching the end" % MAX_STEPS, steps)
		var act := campaign.acts[state.current_act]
		var options: Array[Dictionary] = []
		var soon: Array[String] = []
		for chapter_id in state.available_chapters:
			var chapter := act.find_chapter(chapter_id)
			if chapter == null:
				continue
			if chapter.coming_soon:
				soon.append(chapter.title)
				continue
			options.append({"chapter": chapter})
		for quest in state.visible_side_quests(campaign):
			_mark("quest_seen", quest.id)
			if rng.randf() < 0.4:
				options.append({"quest": quest})
		if options.is_empty():
			if not soon.is_empty():
				return _done("to be continued: only coming-soon chapters left (%s)" % ", ".join(soon), steps)
			return _done("stuck: nothing to play in act %d" % (state.current_act + 1), steps)
		var pick: Dictionary = options[rng.randi() % options.size()]
		if pick.has("quest"):
			var quest: CampaignSideQuest = pick["quest"]
			var outcome := await _play_mission(quest.mission_file, quest.mission_inputs, state, quest.title, rng)
			_mark("quest_played", quest.id)
			await state.apply_side_quest_result(campaign, quest.id, outcome["won"], outcome["variables"])
			_note("Side quest \"%s\": %s" % [quest.title, outcome["text"]])
			continue
		var chapter: CampaignChapter = pick["chapter"]
		_mark("chapter", chapter.id)
		if chapter.is_narrative:
			await _play_narrative(chapter, state, rng)
			_note("Story \"%s\" read" % chapter.title)
			await state.apply_result(campaign, chapter.id, true, {})
			continue
		var outcome := await _play_mission(chapter.mission_file, chapter.mission_inputs, state, chapter.title, rng)
		_note("Chapter \"%s\": %s" % [chapter.title, outcome["text"]])
		if outcome["won"]:
			_mark("chapter_won", chapter.id)
			losses.erase(chapter.id)
		else:
			losses[chapter.id] = int(losses.get(chapter.id, 0)) + 1
			if int(losses[chapter.id]) >= MAX_LOSSES:
				await state.apply_result(campaign, chapter.id, false, outcome["variables"])
				return _done("stuck: \"%s\" lost %d times in a row" % [chapter.title, MAX_LOSSES], steps)
		await state.apply_result(campaign, chapter.id, outcome["won"], outcome["variables"])
	_note("== The campaign is complete")
	return _done("complete", steps)


var _status_game := ""


func _status(text: String) -> void:
	if on_status.is_valid():
		on_status.call(text)


func _done(outcome: String, steps: int) -> Dictionary:
	if outcome != "complete":
		_note("== Ended: " + outcome)
	return {"outcome": outcome, "steps": steps, "lines": _lines.duplicate()}


## One game of the mission: {won, variables, text}.
func _play_mission(file: String, inputs: Array[MissionVariableMap], state: CampaignState, title: String, rng: RandomNumberGenerator) -> Dictionary:
	if missions_always_won:
		return {"won": true, "variables": {}, "text": "counted as won"}
	var mission := _mission(file)
	_mission_files[title] = file
	if mission == null:
		_count(title, "stuck")
		return {"won": stuck_counts_as_won, "variables": {}, "text": "NO MISSION FILE (%s) - counted as %s" % [file, "won" if stuck_counts_as_won else "lost"]}
	var bot := StoryBot.new(mission)
	bot.cancel_check = func() -> bool: return cancelled
	bot.on_status = func(text: String): _status("%s - %s: %s" % [_status_game, title, text])
	bot.roster = roster
	bot.difficulty = difficulty
	bot.wound_chance = wound_chance
	bot.pass_chance = pass_chance
	bot.walk_map = walk_map
	bot.focus = focus
	bot.use_dice = use_dice
	bot.use_advantage = use_advantage
	bot.experience = state.experience
	bot.heal_every = heal_every
	bot.heal_amount = heal_amount
	bot.use_overlord = use_overlord
	bot.max_rounds = max_rounds
	var values := state.variable_values(campaign)
	for input in inputs:
		if values.has(input.campaign_variable):
			bot.inputs[input.mission_variable] = values[input.campaign_variable]
	var result := await bot.run_once(rng.randi())
	if result["outcome"] == "cancelled":
		return {"won": false, "variables": {}, "text": "cancelled"}
	_count(title, result["outcome"], int(result["rounds"]))
	var won: bool = result["outcome"] == "win" or (result["outcome"] == "stuck" and stuck_counts_as_won)
	var text := "%s in %d rounds" % ["won" if result["outcome"] == "win" else "lost" if result["outcome"] == "lose" else "STUCK", result["rounds"]]
	if result["outcome"] == "stuck":
		text += " (counted as %s)" % ("won" if won else "lost")
	elif result["objective"] != "":
		text += " - " + str(result["objective"])
	return {"won": won, "variables": result["variables"], "text": text}


func _mission(file: String) -> MissionData:
	if file == "":
		return null
	if not _missions.has(file):
		var path := CampaignIO.folder_path(folder).path_join(file)
		_missions[file] = MissionIO.load_mission(path) if FileAccess.file_exists(path) else null
	return _missions[file]


## CampaignPlayer._play_narrative() with random answers: the answers' effects go to a scratch copy while reading (later steps can depend on
## them) and to the real state at the end.
func _play_narrative(chapter: CampaignChapter, state: CampaignState, rng: RandomNumberGenerator) -> void:
	var scratch: CampaignState = state.duplicate(true)
	var chosen: Array[NarrativeAnswer] = []
	var position := 0
	var shown := 0
	while position < chapter.steps.size() and shown < 200:
		var step := chapter.steps[position]
		position += 1
		if not scratch.conditions_hold(campaign, step.conditions):
			continue
		shown += 1
		_mark("step", chapter.id + "/" + step.id)
		var offered: Array[NarrativeAnswer] = []
		for answer in step.answers:
			if scratch.conditions_hold(campaign, answer.conditions):
				offered.append(answer)
		if offered.is_empty():
			continue
		var answer: NarrativeAnswer = offered[rng.randi() % offered.size()]
		_mark("answer", chapter.id + "/" + step.id + "/" + str(step.answers.find(answer)))
		chosen.append(answer)
		await scratch.apply_effects(campaign, answer.effects)
		if answer.ends_narrative:
			break
		var target := chapter.find_step_index(answer.goto_step_id)
		if target != -1:
			position = target
	for answer in chosen:
		await state.apply_effects(campaign, answer.effects)


func _mark_places(state: CampaignState) -> void:
	if state.current_act >= campaign.acts.size():
		return
	for place in campaign.acts[state.current_act].places:
		if state.is_place_open(place):
			_mark("place", place.id)


func _count(title: String, outcome: String, rounds: int = 0) -> void:
	if not _mission_stats.has(title):
		_mission_stats[title] = {"win": 0, "lose": 0, "stuck": 0, "rounds": 0}
	_mission_stats[title][outcome] = int(_mission_stats[title].get(outcome, 0)) + 1
	if outcome == "win":
		_mission_stats[title]["rounds"] = int(_mission_stats[title].get("rounds", 0)) + rounds


func _mark(kind: String, id: String) -> void:
	var key := kind + "|" + id
	_seen[key] = int(_seen.get(key, 0)) + 1


func _note(line: String) -> void:
	if _keep:
		_lines.append(line)


func _never() -> Array[String]:
	var lines: Array[String] = []
	for index in campaign.acts.size():
		var act := campaign.acts[index]
		if not _seen.has("act|%d" % index):
			lines.append("Act never reached: %d %s" % [index + 1, act.act_name])
			continue
		for chapter in act.chapters:
			if chapter.coming_soon:
				continue
			if not _seen.has("chapter|" + chapter.id):
				lines.append("Chapter never on offer: \"%s\" (act %d)" % [chapter.title, index + 1])
			elif not chapter.is_narrative and not _seen.has("chapter_won|" + chapter.id):
				lines.append("Chapter never won: \"%s\" (act %d)" % [chapter.title, index + 1])
			if chapter.is_narrative:
				for step in chapter.steps:
					for answer_index in step.answers.size():
						if _seen.has("chapter|" + chapter.id) and not _seen.has("answer|%s/%s/%d" % [chapter.id, step.id, answer_index]):
							lines.append("Answer never chosen or offered: \"%s\" in \"%s\"" % [_short(step.answers[answer_index].text), chapter.title])
		for place in act.places:
			if not _seen.has("place|" + place.id):
				lines.append("Place never opened: \"%s\" (act %d)" % [place.title, index + 1])
	for quest in campaign.side_quests:
		if not _seen.has("quest_seen|" + quest.id):
			lines.append("Side quest never on offer: \"%s\"" % quest.title)
		elif not _seen.has("quest_played|" + quest.id):
			lines.append("Side quest on offer but never played by the bot: \"%s\"" % quest.title)
	return lines


## The report as text for the editor's window.
static func format_report(report: Dictionary) -> String:
	var lines: Array[String] = []
	lines.append("CAMPAIGN STORY BOT - %s" % report["settings"])
	lines.append("")
	if bool(report.get("cancelled", false)):
		lines.append("CANCELLED - only the %d games that were finished are counted." % report["runs"])
	lines.append("Reached the end in %d of %d games%s." % [report["complete"], report["runs"],
		" (%.1f chapters on average)" % report["chapters_avg"] if int(report["complete"]) > 0 else ""])
	lines.append("How the games ended:")
	for outcome in report["outcomes"]:
		lines.append("  %d x %s" % [report["outcomes"][outcome], outcome])
	if not (report["missions"] as Dictionary).is_empty():
		lines.append("")
		lines.append("Missions played by the bot (won / lost / stuck):")
		for title in report["missions"]:
			var counts: Dictionary = report["missions"][title]
			lines.append("  %s: %d / %d / %d" % [title, counts.get("win", 0), counts.get("lose", 0), counts.get("stuck", 0)])
	lines.append("")
	if (report["never"] as Array).is_empty():
		lines.append("Everything came up in at least one game.")
	else:
		lines.append("Never happened in any game:")
		for line in report["never"]:
			lines.append("  - " + str(line))
	lines.append("")
	lines.append("ONE GAME, STEP BY STEP:")
	for line in report["sample"]:
		lines.append("  " + str(line))
	return "\n".join(lines)


func _short(text: String) -> String:
	var plain := text.strip_edges().replace("\n", " ")
	return plain if plain.length() <= 60 else plain.substr(0, 57) + "..."
