class_name StoryBotWindow
extends Window

## The editors' window for the story bot: a few settings, Run, and the report as text (copyable). Opened by the mission editor's Play menu
## (`open_mission()`, the mission as it is in the editor, unsaved changes included) and the campaign editor's File menu (`open_campaign()`,
## the campaign as it is in the editor; its missions are read from the campaign folder). Covers the game window like the other big editors.

var _mission: MissionData
var _campaign: Campaign
var _folder := ""
var _running := false

var _heading: Label
var _runs: SpinBox
var _hero_checks: Array[CheckBox] = []
var _difficulty: OptionButton
var _rounds: SpinBox
var _wounds: SpinBox
var _passes: SpinBox
var _walk: CheckBox
var _focus: SpinBox
var _dice: CheckBox
var _advantage: CheckBox
var _overlord: CheckBox
var _xp: SpinBox
var _heal_every: SpinBox
var _heal_amount: SpinBox
var _dice_controls: Array[Control] = []
var _chance_controls: Array[Control] = []
var _always_won: CheckBox
var _stuck_won: CheckBox
var _run_button: Button
var _balance_button: Button
var _balance_row: Control
var _size_checks: Array[CheckBox] = []
var _per_size: SpinBox
## Callable() -> MissionData: the mission as it is NOW in the editor (an undo swaps the mission object); each Run takes it again.
var mission_provider: Callable
## Callable(label: String, mutate: Callable): makes a change to the editor's mission as one undo step (the mission editor sets it); without it
## the balance test only reports its suggested fixes (no Apply buttons).
var apply_change: Callable
var _fixes_panel: Control
var _fixes_list: VBoxContainer
var _fixes_mission: MissionData  ## the mission the shown fixes point at (an undo replaces the mission object: then they are stale)
## How many runs / balance tests have finished (not cancelled) in this session - what the tutorial's "run the bot" steps check.
static var runs_finished := 0
static var balance_runs_finished := 0
var _last_was_balance := false
var _background_button: Button
var _bot: RefCounted  ## the StoryBot / CampaignBot of the run in progress (to cancel it)
var _ai_button: Button
var _ai: AiClient
var _bot_report := ""  ## the last report without the AI's reading (what is sent)
const MAX_AI_REPORT := 60000
var _progress: Label
var _report: TextEdit


func _init() -> void:
	visible = false


func _ready() -> void:
	title = "Story bot"
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	add_child(margin)
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", 8)
	margin.add_child(page)
	var top := HBoxContainer.new()
	page.add_child(top)
	_heading = Label.new()
	_heading.add_theme_font_size_override("font_size", 18)
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_heading.clip_text = true
	top.add_child(_heading)
	var close := Button.new()
	close.text = "Close"
	close.pressed.connect(hide)
	top.add_child(close)
	var about := Label.new()
	about.text = "Plays the game logic many times, rolling the game's dice (the basic numbers of the hero cards: health, movement, attack and defense die): the heroes walk the map (one move and two actions each per round), use the " \
		+ "props' actions on offer and attack with the app's attack rules; questions are answered at random. It shows " \
		+ "what can be won, in how many rounds, where it gets stuck and what never happens. \"Ask the AI\" lets the AI help read the result."
	about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	about.custom_minimum_size.x = 300
	about.modulate = Color(1, 1, 1, 0.75)
	page.add_child(about)

	var settings := HFlowContainer.new()
	settings.add_theme_constant_override("h_separation", 12)
	page.add_child(settings)
	_runs = _spin(settings, "Games", 1, 1000, 30)
	var heroes := HBoxContainer.new()
	var heroes_label := _text("Heroes (for Run)")
	heroes_label.tooltip_text = "The party Run plays with. The balance test ignores these ticks: it picks its own random parties from all six heroes."
	heroes.add_child(heroes_label)
	for slot in HeroCatalog.HERO_NAMES.size():
		var check := CheckBox.new()
		check.text = HeroCatalog.slot_name(slot)
		check.button_pressed = slot < 4
		check.tooltip_text = "%d health, movement %d, attack %s, defense %s" % [HeroCatalog.HERO_HEALTH[slot], HeroCatalog.HERO_MOVEMENT[slot],
			Dice.label(HeroCatalog.HERO_ATTACK_DIE[slot]), Dice.label(HeroCatalog.HERO_DEFENSE_DIE[slot])]
		check.toggled.connect(func(_on): _update_run_button())
		heroes.add_child(check)
		_hero_checks.append(check)
	settings.add_child(heroes)
	_walk = CheckBox.new()
	_walk.text = "Walk the map"
	_walk.button_pressed = true
	_walk.tooltip_text = "Heroes start on the start squares; each round every hero has one free move and two actions (interact, move or attack); monsters move with the app's monster movement. Gives an idea of the rounds a mission takes. Off: the bot does things anywhere (fast)."
	settings.add_child(_walk)
	_focus = _spin(settings, "Follow the objective (%)", 0, 100, 70)
	_focus.tooltip_text = "How often a hero goes for something that helps the objective the story is at now (an action that sets a variable the objective waits for, the action that makes it possible, the stage reveal that shows it, a monster whose defeat counts). The rest of the time it explores. Per action you can also tell the bot to prefer or avoid it (Actions editor, \"Story bot\")."
	settings.add_child(_text("Difficulty"))
	_difficulty = OptionButton.new()
	for level in [1, 2, 3, 4]:
		_difficulty.add_item(Difficulty.label(level), level)
	_difficulty.select(1)
	settings.add_child(_difficulty)
	_rounds = _spin(settings, "At most rounds", 1, 200, 30)
	_dice = CheckBox.new()
	_dice.text = "Roll the dice"
	_dice.button_pressed = true
	_dice.tooltip_text = "Tests roll two black dice, each hero attacks with the attack die of its card and defends against monster attacks with its defense die (each success cancels 1 damage, 0 health = a wound, then back at full health). Surges, abilities, stat modifiers and armor are not played. Off: fixed chances instead."
	_dice.toggled.connect(func(_on): _update_dice_controls())
	settings.add_child(_dice)
	_advantage = CheckBox.new()
	_advantage.text = "Spend fatigue on advantage"
	_advantage.button_pressed = true
	_advantage.tooltip_text = "Every advantage counts as a success (the hero places a fatigue token; fatigue is not tracked)."
	settings.add_child(_advantage)
	_dice_controls.append(_advantage)
	_xp = _spin(settings, "Party XP", 0, 30, 0)
	_xp.tooltip_text = "Stands in for the skills and gear the heroes have by then: XP 2-3 = attack +1-3 successes, defense +0-1; XP 4-6 = attack +2-4, defense +0-2; above 6 = a random extra die on both rolls (on an attack at least 4 successes). A campaign run uses the campaign's own XP counter."
	_dice_controls.append(_xp.get_parent())
	_heal_every = _spin(settings, "Heal every (rounds, 0 = never)", 0, 20, 4)
	_heal_every.tooltip_text = "Stands in for healing abilities: every N rounds the hero missing the most health recovers this much."
	_dice_controls.append(_heal_every.get_parent())
	_heal_amount = _spin(settings, "Health healed", 0, 20, 3)
	_dice_controls.append(_heal_amount.get_parent())
	_overlord = CheckBox.new()
	_overlord.text = "Overlord"
	_overlord.tooltip_text = "The app plays the overlord's cards against the party, one per round, to see how much harder the mission gets."
	settings.add_child(_overlord)
	_wounds = _spin(settings, "A monster wounds a hero (%)", 0, 100, 0)
	_wounds.tooltip_text = "Each monster that acts in the monster phase wounds a random hero this often (0 = the party wins every fight). " \
		+ "The third wound of a hero loses the game, as in the Player."
	_passes = _spin(settings, "Tests passed (%)", 0, 100, 50)
	_chance_controls.append(_wounds.get_parent())
	_chance_controls.append(_passes.get_parent())
	_update_dice_controls()
	_always_won = CheckBox.new()
	_always_won.text = "Count every mission as won"
	_always_won.tooltip_text = "Only the campaign's own structure is tested (links, side quests, narrative answers, variables)."
	settings.add_child(_always_won)
	_stuck_won = CheckBox.new()
	_stuck_won.text = "A mission the bot cannot finish counts as won"
	_stuck_won.button_pressed = true
	settings.add_child(_stuck_won)

	# The balance test: every ticked party size, heroes picked at random each game.
	var balance := HFlowContainer.new()
	balance.add_theme_constant_override("h_separation", 8)
	_balance_row = balance
	page.add_child(balance)
	var balance_label := _text("Balance test - party sizes:")
	balance_label.tooltip_text = "Plays the mission with each ticked number of heroes (the heroes picked at random every game, so all six get played) and compares how often each party size wins. A size that wins almost every game needs more monsters that only come for big parties (spawn condition player_count >= N). For a campaign every game plays the whole campaign with one random party, and the report shows each mission's win rate per party size."
	balance.add_child(balance_label)
	for size in range(1, 7):
		var check := CheckBox.new()
		check.text = str(size)
		check.button_pressed = true
		check.toggled.connect(func(_on): _update_run_button())
		balance.add_child(check)
		_size_checks.append(check)
	_per_size = _spin(balance, "Games per size", 1, 500, 10)
	_per_size.tooltip_text = "For a mission: 10 is a quick look (a win rate can be some 30 points off); use 30 or more before changing the mission. For a campaign: every game plays the whole campaign, so a few games already take a while (it runs in the background)."
	var balance_hint := _text("Each game gets a random party of that size from all six heroes (the hero ticks above are only for Run).")
	balance_hint.modulate = Color(1, 1, 1, 0.7)
	balance_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART  # wraps instead of widening the window on a narrow screen
	balance_hint.custom_minimum_size.x = 300
	balance.add_child(balance_hint)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	page.add_child(actions)
	_run_button = Button.new()
	_run_button.text = "Run"
	_run_button.tooltip_text = "Plays the number of games set above with the ticked heroes."
	_run_button.pressed.connect(_on_run_pressed)
	actions.add_child(_run_button)
	_balance_button = Button.new()
	_balance_button.text = "Balance test"
	_balance_button.tooltip_text = "Plays every ticked party size (1-6 heroes) and compares them."
	_balance_button.pressed.connect(_on_balance_pressed)
	actions.add_child(_balance_button)
	_background_button = Button.new()
	_background_button.text = "Run in the background"
	_background_button.tooltip_text = "Hides this window; the bot keeps playing while you work in the editor (it plays a copy of the mission as it was when you pressed Run). The window comes back with the report when it is done."
	_background_button.visible = false
	_background_button.pressed.connect(hide)
	actions.add_child(_background_button)
	var copy := Button.new()
	copy.text = "Copy report"
	copy.pressed.connect(func(): DisplayServer.clipboard_set(_report.text))
	actions.add_child(copy)
	_ai_button = Button.new()
	_ai_button.text = "Ask the AI to read it"
	_ai_button.pressed.connect(_on_ai_pressed)
	actions.add_child(_ai_button)
	_ai = AiClient.new()
	add_child(_ai)
	_progress = Label.new()
	_progress.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# A long status ("Applied: <long fix title>...") must never widen the row: that pushed Close off the screen.
	_progress.clip_text = true
	_progress.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_progress.custom_minimum_size.x = 120
	actions.add_child(_progress)

	_fixes_panel = ScrollContainer.new()
	_fixes_panel.custom_minimum_size.y = 150
	_fixes_panel.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_fixes_panel.visible = false
	page.add_child(_fixes_panel)
	_fixes_list = VBoxContainer.new()
	_fixes_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fixes_panel.add_child(_fixes_list)

	_report = TextEdit.new()
	_report.editable = false
	_report.add_theme_color_override("font_readonly_color", Color(0.92, 0.92, 0.92))  # read-only text is dimmed by default
	_report.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_report.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var mono := SystemFont.new()
	mono.font_names = PackedStringArray(["Consolas", "Menlo", "DejaVu Sans Mono", "Liberation Mono", "monospace"])
	_report.add_theme_font_override("font", mono)  # the balance table lines up
	_report.add_theme_font_size_override("font_size", 13)
	page.add_child(_report)
	close_requested.connect(hide)


func open_mission(mission: MissionData, name_text: String) -> void:
	if _running:  # a run in the background: just show it
		FullScreenWindow.show(self)
		return
	_mission = mission
	_campaign = null
	_heading.text = "Story bot - mission: %s" % name_text
	_balance_row.visible = true
	_balance_button.visible = true
	_always_won.visible = false
	_stuck_won.visible = false
	_xp.get_parent().visible = _dice.button_pressed
	_runs.value = 30
	_report.text = "Press Run."
	_bot_report = ""
	_update_ai_button()
	FullScreenWindow.show(self)


func open_campaign(campaign: Campaign, folder: String) -> void:
	if _running:
		FullScreenWindow.show(self)
		return
	_campaign = campaign
	_folder = folder
	_mission = null
	_clear_fixes()
	_heading.text = "Story bot - campaign: %s" % campaign.campaign_name
	_balance_row.visible = true
	_balance_button.visible = true
	_always_won.visible = true
	_stuck_won.visible = true
	_xp.get_parent().visible = false
	_runs.value = 10
	_per_size.value = 3  # a campaign game is long
	_report.text = "Press Run. Each game plays the whole campaign; a mission chapter is played once by the mission bot."
	_bot_report = ""
	_update_ai_button()
	FullScreenWindow.show(self)


func _on_run_pressed() -> void:
	if _running:
		_cancel()
		return
	_last_was_balance = false
	_start_running()
	_report.text = "Running... the editor stays usable; press Cancel to stop (the games finished so far are reported) or run it in the background."
	await get_tree().process_frame  # show the above before the first game starts
	await get_tree().process_frame
	var roster: Array[int] = []
	for slot in _hero_checks.size():
		if _hero_checks[slot].button_pressed:
			roster.append(slot)
	var report_text := ""
	if _mission != null:
		var bot := StoryBot.new(_mission.duplicate(true) as MissionData)  # a copy: edits made meanwhile do not mix into the run
		_bot = bot
		bot.on_status = func(text: String): _progress.text = text
		bot.roster = roster
		bot.runs = int(_runs.value)
		_configure_bot(bot)
		bot.on_progress = func(done: int, total: int): _progress.text = "Game %d of %d done" % [done, total]
		report_text = StoryBot.format_report(await bot.run_all())
	elif _campaign != null:
		var bot := CampaignBot.new()
		_bot = bot
		bot.campaign = _campaign.duplicate(true) as Campaign
		bot.on_status = func(text: String): _progress.text = text
		bot.folder = _folder
		bot.roster = roster
		bot.runs = int(_runs.value)
		_configure_campaign_bot(bot)
		bot.on_progress = func(done: int, total: int): _progress.text = "Campaign %d of %d done" % [done, total]
		report_text = CampaignBot.format_report(await bot.run_all())
	if not is_instance_valid(self):
		return
	_finish_running(report_text)


## The window's settings on a mission bot (shared by Run and the balance test).
func _configure_bot(bot: StoryBot) -> void:
	bot.difficulty = _difficulty.get_selected_id()
	bot.max_rounds = int(_rounds.value)
	bot.wound_chance = _wounds.value / 100.0
	bot.pass_chance = _passes.value / 100.0
	bot.walk_map = _walk.button_pressed
	bot.focus = _focus.value / 100.0
	bot.use_dice = _dice.button_pressed
	bot.use_advantage = _advantage.button_pressed
	bot.experience = int(_xp.value)
	bot.heal_every = int(_heal_every.value)
	bot.heal_amount = int(_heal_amount.value)
	bot.use_overlord = _overlord.button_pressed


## Starts a run as if Run was pressed (the tutorial's "Do it for me").
func run_now() -> void:
	if not _running:
		_on_run_pressed()


func run_balance_now() -> void:
	if not _running:
		_on_balance_pressed()


func set_games(count: int) -> void:
	_runs.value = count


func set_games_per_size(count: int) -> void:
	_per_size.value = count


## The window's settings on a campaign bot (Run and the campaign balance test).
func _configure_campaign_bot(bot: CampaignBot) -> void:
	bot.difficulty = _difficulty.get_selected_id()
	bot.max_rounds = int(_rounds.value)
	bot.wound_chance = _wounds.value / 100.0
	bot.pass_chance = _passes.value / 100.0
	bot.walk_map = _walk.button_pressed
	bot.focus = _focus.value / 100.0
	bot.use_dice = _dice.button_pressed
	bot.use_advantage = _advantage.button_pressed
	bot.heal_every = int(_heal_every.value)
	bot.heal_amount = int(_heal_amount.value)
	bot.use_overlord = _overlord.button_pressed
	bot.missions_always_won = _always_won.button_pressed
	bot.stuck_counts_as_won = _stuck_won.button_pressed


func _on_balance_pressed() -> void:
	if _running or (_mission == null and _campaign == null):
		return
	_last_was_balance = true
	var test := StoryBotBalance.new()
	if _campaign != null:
		test.campaign = _campaign.duplicate(true) as Campaign
		test.folder = _folder
		test.configure = _configure_campaign_bot
	else:
		if mission_provider.is_valid():
			_mission = mission_provider.call()
		test.mission = _mission.duplicate(true) as MissionData
		test.configure = _configure_bot
	test.sizes.clear()
	for index in _size_checks.size():
		if _size_checks[index].button_pressed:
			test.sizes.append(index + 1)
	if test.sizes.is_empty():
		return
	test.games = int(_per_size.value)
	test.on_status = func(text: String): _progress.text = text
	test.on_progress = func(done: int, total: int): _progress.text = "Game %d of %d done" % [done, total]
	_start_running()
	_bot = test
	_report.text = "Balance test: %d %s for each of %d party sizes. The editor stays usable; Cancel reports what was finished." % [test.games,
		"campaign games" if _campaign != null else "games", test.sizes.size()]
	await get_tree().process_frame
	await get_tree().process_frame
	var result := await test.run()
	var report_text := StoryBotBalance.format_campaign_report(result) if bool(result.get("campaign", false)) else StoryBotBalance.format_report(result)
	if not is_instance_valid(self):
		return
	if not bool(result.get("campaign", false)) and not bool(result.get("cancelled", false)):
		report_text += _show_fixes(result)
	_finish_running(report_text)


func _start_running() -> void:
	_clear_fixes()
	if mission_provider.is_valid() and _mission != null:
		_mission = mission_provider.call()
	_running = true
	_run_button.text = "Cancel"
	_balance_button.disabled = true
	_background_button.visible = true
	_update_ai_button()
	_progress.text = "Starting..."


func _finish_running(report_text: String) -> void:
	var was_cancelled: bool = _bot != null and bool(_bot.get("cancelled"))
	_bot = null
	_report.text = report_text
	_bot_report = report_text
	_progress.text = "Cancelled." if was_cancelled else "Done."
	if not was_cancelled:
		if _last_was_balance:
			balance_runs_finished += 1
		else:
			runs_finished += 1
	_running = false
	_run_button.text = "Run"
	_background_button.visible = false
	_update_run_button()
	_update_ai_button()
	if not visible and not was_cancelled:
		FullScreenWindow.show(self)  # finished in the background: bring the report back


## Suggested fixes for the mission (BalanceFixes) as rows with an Apply button above the report; returns them as report text.
func _show_fixes(result: Dictionary) -> String:
	_clear_fixes()
	var live: MissionData = mission_provider.call() if mission_provider.is_valid() else _mission
	var fixes := BalanceFixes.suggest(live, result, _difficulty.get_selected_id())
	if fixes.is_empty():
		return ""
	_fixes_mission = live
	var heading := _text("Suggested fixes - each is one change to the mission (one undo step). Apply one or two, then run the balance test again:" 		if apply_change.is_valid() else "Suggested fixes (make them in the editor, then run the balance test again):")
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size.x = 300
	_fixes_list.add_child(heading)
	for fix in fixes:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_fixes_list.add_child(row)
		if apply_change.is_valid():
			var button := Button.new()
			button.text = "Apply"
			button.custom_minimum_size.x = 80
			button.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			button.pressed.connect(_apply_fix.bind(fix, button))
			row.add_child(button)
		var label := _text("%s: %s" % [fix["title"], fix["detail"]])
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size.x = 300
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
	_fixes_panel.visible = true
	var lines: Array[String] = ["", "", "SUGGESTED FIXES (each one change; apply one or two and test again):"]
	for line in BalanceFixes.format(fixes):
		lines.append("  - " + line)
	return "
".join(lines)


func _apply_fix(fix: Dictionary, button: Button) -> void:
	var live: MissionData = mission_provider.call() if mission_provider.is_valid() else _mission
	if live != _fixes_mission:
		_progress.text = "The mission changed since the test: run the balance test again."
		_progress.tooltip_text = "The mission changed since the test (an undo or a loaded mission): run the balance test again for fresh suggestions."
		return
	apply_change.call("Balance fix: %s" % fix["title"], fix["apply"])  # own label: two quick clicks stay two undo steps
	button.disabled = true
	button.text = "Applied"
	_progress.text = "Applied (Ctrl+Z undoes it) - run the balance test again to see whether it helped."
	_progress.tooltip_text = "Applied: %s - %s" % [fix["title"], fix["detail"]]


func _clear_fixes() -> void:
	_fixes_mission = null
	if _fixes_list == null:
		return
	for child in _fixes_list.get_children():
		_fixes_list.remove_child(child)
		child.queue_free()
	_fixes_panel.visible = false


func _exit_tree() -> void:
	_cancel()  # the editor is closed: stop the bot instead of letting it play on unseen


func _cancel() -> void:
	if _bot != null:
		_bot.set("cancelled", true)
		_progress.text = "Stopping..."


## Step 3 of the plan: the AI help reads the report - the games step by step, with every message the table was shown - and says whether
## the story makes sense in that order, what is unclear, and why things never happen. Needs AI help switched on in Options > AI.
func _update_ai_button() -> void:
	var ready := AiClient.is_configured()
	_ai_button.disabled = not ready or _bot_report == "" or _running or _ai.is_busy()
	_ai_button.tooltip_text = "Sends the report above (texts of the mission included) to the AI help you set up in Options > AI." if ready else "Switch on AI help in Options > AI first."


func _on_ai_pressed() -> void:
	if _bot_report == "" or _ai.is_busy():
		return
	_ai_button.disabled = true
	_progress.text = "Waiting for the AI..."
	var what := "campaign \"%s\"" % _campaign.campaign_name if _campaign != null else "mission \"%s\"" % _mission.mission_name
	var context := ""
	if _mission != null:
		var objectives: Array[String] = []
		for node in MissionLogicCheck.objective_nodes(_mission):
			if node.description.strip_edges() != "":
				var ending := "" if not node.children.is_empty() else " (ends the mission: %s)" % ("win" if node.outcome == MissionObjective.Outcome.WIN else "lose")
				objectives.append("- %s%s" % [node.description, ending])
		context = "The objectives the author made:\n%s\n\n" % "\n".join(objectives)
	elif _campaign != null and _campaign.intro.strip_edges() != "":
		context = "The campaign's introduction:\n%s\n\n" % _campaign.intro
	var report := _bot_report.substr(0, MAX_AI_REPORT)
	var answer := await _ai.ask(system_prompt(), "This is the playtest report of the %s.\n\n%sTHE REPORT:\n%s" % [what, context, report], 2500)
	if not is_instance_valid(self):
		return
	_progress.text = "Done." if bool(answer["ok"]) else ""
	if bool(answer["ok"]):
		_report.text = _bot_report + "\n\n==================== THE AI'S READING ====================\n" + str(answer["text"]).strip_edges()
		_report.scroll_vertical = 1000000
	else:
		_report.text = _bot_report + "\n\nThe AI could not read it: " + str(answer["error"])
	_update_ai_button()


static func system_prompt() -> String:
	return "You help the author of a fan-made mission or campaign for a digital companion app of a fantasy board game (heroes explore a " 		+ "map, use props, fight monsters; the app tells the table the story and keeps the rules). You get the report of an automatic playtest: " 		+ "a bot played it many times - rolling the game's dice, choosing actions at random and answering questions at random - and wrote down " 		+ "how the games ended, what never happened, and one or two games step by step with every text the players were shown. Read it as a " 		+ "player and an editor and answer in plain English with short bullet points under these headings: Story (does it make sense in the " 		+ "order things happen, is anything confusing, missing or contradictory), Texts (unclear, too long, typos, placeholders like $1 left), " 		+ "Flow (dead ends, things that never happen and the likely reason, objectives that are hard to understand), Pace (the number of " 		+ "rounds, given that the bot's fights are rough: no surges, abilities, armor or stat modifiers). Point to the exact text or step. Do not invent mechanics " 		+ "the report does not show, and say when something might just be the bot's random play. If the report is a BALANCE TEST (several party sizes), add a heading " + "Balance: which party sizes are too easy or too hard for the bot and what to change in the mission (for example extra monsters with the spawn " + "condition player_count >= N), using only what the report shows."


func _update_dice_controls() -> void:
	for control in _dice_controls:
		control.visible = _dice.button_pressed
	if _campaign != null:
		_xp.get_parent().visible = false
	for control in _chance_controls:
		control.visible = not _dice.button_pressed


func _update_run_button() -> void:
	var any := false
	for check in _hero_checks:
		any = any or check.button_pressed
	_run_button.disabled = not _running and not any
	var sizes := false
	for check in _size_checks:
		sizes = sizes or check.button_pressed
	if _balance_button != null:
		_balance_button.disabled = _running or not sizes

func _spin(parent: Control, caption: String, low: int, high: int, value: int) -> SpinBox:
	var box := HBoxContainer.new()
	box.add_child(_text(caption))
	var spin := SpinBox.new()
	spin.min_value = low
	spin.max_value = high
	spin.value = value
	box.add_child(spin)
	parent.add_child(box)
	return spin


func _text(text: String) -> Label:
	var label := Label.new()
	label.text = text
	return label
