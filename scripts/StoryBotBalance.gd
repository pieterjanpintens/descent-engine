class_name StoryBotBalance
extends RefCounted

## The story bot's balance test: plays a mission with every chosen party size (1-6 heroes), the heroes picked at random each game so all
## six get played, and reports per size how often the bot won, lost or got stuck, how long a win took, how hard the fights were, plus
## advice (too easy with many heroes = add monsters that only come for big parties, ...). Nothing in the mission is changed here; BalanceFixes
## turns a result into concrete changes the story bot window offers with Apply buttons.
## It uses StoryBot for the games; `configure` hands the window's settings (dice, XP, difficulty...) to each bot.

## A party size is "too easy" when the bot wins at least this share of the games, "too hard" at most this share.
const EASY := 0.85
const HARD := 0.30
## Above this share of games that ran out of rounds the size's numbers say little (the bot did not finish).
const STUCK := 0.30
## Win rates that differ more than this between the smallest and the largest party: the mission does not grow with the party.
const TREND := 0.40

var mission: MissionData
## Campaign mode (instead of `mission`): every game plays the whole campaign with one party (CampaignBot); `configure` then gets a
## CampaignBot. See run_campaign() / format_campaign_report().
var campaign: Campaign
var folder := ""
var sizes: Array[int] = [1, 2, 3, 4, 5, 6]
var games := 10
## Callable(bot: StoryBot): sets the shared settings on each size's bot.
var configure: Callable
## Callable(done, total) / Callable(text): progress for the window.
var on_progress: Callable
var on_status: Callable
var cancelled := false
var seed := 1


## Plays every size; returns {sizes: [StoryBot report with "party_size"], games, settings, never, waits, why_first, scaling, cancelled}.
func run() -> Dictionary:
	if campaign != null:
		return await run_campaign()
	var reports: Array[Dictionary] = []
	var total := sizes.size() * games
	var done := 0
	var never_everywhere: Array = []
	var waits := {}
	var why_first: Array = []
	var settings := ""
	for size in sizes:
		if cancelled:
			break
		var bot := StoryBot.new(mission)
		if configure.is_valid():
			configure.call(bot)
		bot.runs = games
		bot.seed = seed + 1000 * size
		var picker_seed := seed * 7919 + size
		bot.roster_picker = func(index: int) -> Array[int]: return pick_party(size, picker_seed + index)
		bot.roster = pick_party(size, picker_seed)
		bot.cancel_check = func() -> bool: return cancelled
		var done_before := done
		bot.on_status = func(text: String):
			if on_status.is_valid():
				on_status.call("%d %s - %s" % [size, "hero" if size == 1 else "heroes", text])
		bot.on_progress = func(game: int, _all: int):
			if on_progress.is_valid():
				on_progress.call(done_before + game, total)
		var report := await bot.run_all()
		done += int(report["runs"])
		if int(report["runs"]) == 0:
			break
		reports.append(report)
		settings = str(report["settings"])
		# Never happened in ANY game of ANY size: what every size's list has.
		if reports.size() == 1:
			never_everywhere = (report["never"] as Array).duplicate()
		else:
			never_everywhere = never_everywhere.filter(func(line): return (report["never"] as Array).has(line))
		for line in report.get("waits", {}):
			waits[line] = int(waits.get(line, 0)) + int(report["waits"][line])
		if why_first.is_empty():
			why_first = report.get("why_first", [])
	return {"sizes": reports, "games": games, "settings": settings, "never": never_everywhere, "waits": waits, "why_first": why_first,
		"scaling": scaling_places(mission), "cancelled": cancelled}


## `size` different heroes picked at random (the same `pick_seed` gives the same party).
static func pick_party(size: int, pick_seed: int) -> Array[int]:
	var rng := RandomNumberGenerator.new()
	rng.seed = pick_seed
	var pool: Array[int] = []
	for slot in HeroCatalog.HERO_NAMES.size():
		pool.append(slot)
	for index in range(pool.size() - 1, 0, -1):
		var other := rng.randi_range(0, index)
		var keep := pool[index]
		pool[index] = pool[other]
		pool[other] = keep
	var party: Array[int] = []
	for index in mini(size, pool.size()):
		party.append(pool[index])
	party.sort()
	return party


## Where the mission depends on the party size (`player_count` in a condition or a formula) - one label each. Empty = 1 hero and 6 heroes
## meet exactly the same mission.
static func scaling_places(mission: MissionData) -> Array[String]:
	var found: Array[String] = []
	for place in MissionLogicCheck.condition_places(mission):
		if str(place["label"]).begins_with("The spawn conditions of monster"):
			continue  # listed below with the condition itself
		for condition: Condition in place["conditions"]:
			if condition.variable_name == "player_count":
				found.append(str(place["label"]))
				break
	for template in mission.collect_monster_templates():
		var name := template.custom_name if template.custom_name != "" else template.folder
		for condition in template.conditions:
			if condition.variable_name == "player_count":
				found.append("The monster \"%s\" spawns only if %s" % [name, _condition_text(condition)])
				break
		if template.level_formula.contains("player_count"):
			found.append("The level of the monster \"%s\" (%s)" % [name, template.level_formula])
	if mission.level_formula.contains("player_count"):
		found.append("The mission's monster levels (%s)" % mission.level_formula)
	for effect in mission.all_effects():
		for condition in effect.conditions:
			if condition.variable_name == "player_count":
				found.append("An effect that happens only if %s" % _condition_text(condition))
				break
		for formula in [effect.random_spawn_count, effect.monster_count, effect.repeat_count]:
			if str(formula).contains("player_count"):
				found.append("A count that grows with the party (%s)" % formula)
	var unique: Array[String] = []
	for line in found:
		if not unique.has(line):
			unique.append(line)
	return unique


static func _condition_text(condition: Condition) -> String:
	return "%s %s %s" % [condition.variable_name, MissionLogicCheck._operator_text(condition.operator), str(condition.value)]


## "easy" / "hard" / "unclear" (too many games ran out of rounds) / "fair" for one size's report.
static func verdict(report: Dictionary) -> String:
	var runs := maxi(int(report["runs"]), 1)
	var win := float(report["wins"]) / runs
	if win >= EASY:
		return "easy"
	if win <= HARD and int(report["losses"]) >= int(report["stuck"]):
		return "hard"  # mostly lost, whatever the stuck games would have become
	if float(report["stuck"]) / runs >= STUCK:
		return "unclear"
	if win <= HARD:
		return "hard"
	return "fair"


## How far off a win rate from `games` games can be (95%, in percentage points).
static func margin(games: int) -> int:
	return roundi(196.0 * sqrt(0.25 / maxi(games, 1)))


## Lines about the fights of one size's games (averages per game).
static func game_summary(report: Dictionary) -> Array[String]:
	var lines: Array[String] = []
	var per: Dictionary = report.get("per_game", {})
	if per.is_empty():
		return lines
	lines.append("Per game on average: %.1f wounds, %.1f damage taken, %.1f monsters came (%.1f of them from random spawns), %.1f defeated, %.1f still on the board at the end." % [
		per.get("wounds", 0.0), per.get("damage_taken", 0.0), per.get("spawned", 0.0), per.get("random_spawned", 0.0), per.get("defeated", 0.0),
		per.get("alive_at_end", 0.0)])
	if int(report["losses"]) > 0:
		lines.append("Losses: %d by a hero wounded a third time, %d by the mission's own lose objective." % [int(report.get("lost_by_wounds", 0)),
			int(report["losses"]) - int(report.get("lost_by_wounds", 0))])
	var rates: Dictionary = report.get("hero_wound_rate", {})
	if not rates.is_empty():
		var parts: Array[String] = []
		for slot in rates:
			parts.append("%s %.1f" % [HeroCatalog.slot_name(int(slot)), rates[slot]])
		lines.append("Wounds per game, per hero: " + ", ".join(parts))
	return lines


## Advice for a plain run (one party size).
static func single_advice(report: Dictionary) -> Array[String]:
	var lines: Array[String] = []
	var size := int(report.get("party_size", 0))
	var runs := maxi(int(report["runs"]), 1)
	match verdict(report):
		"easy":
			lines.append("Easy for %d heroes (won %d%%). Run the balance test to see whether bigger or smaller parties differ." % [size, roundi(100.0 * int(report["wins"]) / runs)])
		"hard":
			lines.append("Hard for %d heroes (won %d%%)." % [size, roundi(100.0 * int(report["wins"]) / runs)] + _hard_reason(report))
		"unclear":
			lines.append("%d%% of the games ran out of rounds - see why it got stuck; win rates mean little until the bot can finish." % roundi(100.0 * int(report["stuck"]) / runs))
	return lines


static func _hard_reason(report: Dictionary) -> String:
	var losses := int(report["losses"])
	if losses == 0:
		return ""
	if int(report.get("lost_by_wounds", 0)) * 2 >= losses:
		return " Most losses: a hero wounded a third time (the fights)."
	return " Most losses: the mission's own lose objective (e.g. a round limit)."


## The balance test as text.
static func format_report(result: Dictionary) -> String:
	var lines: Array[String] = []
	var reports: Array = result["sizes"]
	var games := int(result["games"])
	lines.append("BALANCE TEST - %d games per party size, heroes picked at random each game" % games)
	var settings := str(result["settings"])
	var setting_parts := settings.split(", ")
	var kept: Array[String] = []
	for part in setting_parts:
		if not part.ends_with(" heroes") and not part.ends_with(" runs") and not part.ends_with(" hero") and not part.ends_with(" run"):
			kept.append(part)
	settings = ", ".join(kept)  # without "N heroes" and "N runs"
	lines.append("Settings: " + settings)
	if bool(result.get("cancelled", false)):
		lines.append("CANCELLED - only the party sizes and games that were finished are counted.")
	lines.append("")
	if reports.is_empty():
		lines.append("No game was finished.")
		return "\n".join(lines)
	lines.append("Heroes  Won   Lost  Stuck  Rounds  Wounds  Monsters came (random) / defeated / left  Verdict")
	for report: Dictionary in reports:
		var runs := maxi(int(report["runs"]), 1)
		var per: Dictionary = report.get("per_game", {})
		lines.append("%-6d  %3d%%  %3d%%  %4d%%  %6s  %6.1f  %9.1f (%4.1f) / %4.1f / %4.1f            %s" % [int(report["party_size"]),
			roundi(100.0 * int(report["wins"]) / runs), roundi(100.0 * int(report["losses"]) / runs), roundi(100.0 * int(report["stuck"]) / runs),
			"%.1f" % float(report["rounds_avg"]) if report.has("rounds_avg") else "-", per.get("wounds", 0.0), per.get("spawned", 0.0), per.get("random_spawned", 0.0),
			per.get("defeated", 0.0), per.get("alive_at_end", 0.0), _verdict_text(verdict(report))])
	lines.append("(Rounds = rounds a win took on average. Easy = won %d%% or more, hard = %d%% or less. With %d games a win rate can easily be %d points off - use 30 or more games before changing the mission.)" % [
		roundi(EASY * 100), roundi(HARD * 100), games, margin(games)])
	lines.append("")
	lines.append("ADVICE:")
	for text in advice(result):
		lines.append("  - " + text)
	lines.append("")
	lines.append_array(random_spawn_lines(reports))
	var scaling: Array = result["scaling"]
	if scaling.is_empty():
		lines.append("What depends on the party size: nothing (no player_count in any condition or formula).")
	else:
		lines.append("What already depends on the party size:")
		for text in scaling:
			lines.append("  - " + str(text))
	# Per hero over all sizes: who gets hurt most.
	var games_by := {}
	var wounds_by := {}
	for report: Dictionary in reports:
		var rates: Dictionary = report.get("hero_wound_rate", {})
		for slot in rates:
			# rate x games played = wounds; games played is not stored, so weigh every size the same.
			games_by[slot] = int(games_by.get(slot, 0)) + 1
			wounds_by[slot] = float(wounds_by.get(slot, 0.0)) + float(rates[slot])
	if not games_by.is_empty():
		var parts: Array[String] = []
		for slot in games_by:
			parts.append("%s %.1f" % [HeroCatalog.slot_name(int(slot)), wounds_by[slot] / int(games_by[slot])])
		lines.append("")
		lines.append("Wounds per game, per hero (all sizes): " + ", ".join(parts))
	lines.append("")
	lines.append("PER PARTY SIZE:")
	for report: Dictionary in reports:
		lines.append("%d %s: won %d, lost %d, stuck %d of %d." % [int(report["party_size"]), "hero" if int(report["party_size"]) == 1 else "heroes",
			report["wins"], report["losses"], report["stuck"], report["runs"]])
		for text in game_summary(report):
			lines.append("  " + text)
		for outcome in report["outcomes"]:
			lines.append("  %d x %s" % [report["outcomes"][outcome], outcome])
	var waits: Dictionary = result["waits"]
	if not waits.is_empty():
		lines.append("")
		lines.append("WHY IT GOT STUCK (all sizes) - what the open objectives were still waiting for:")
		for text in waits:
			lines.append("  %d x %s" % [waits[text], text])
		lines.append("In the first stuck game, what could have changed it:")
		for text in result["why_first"]:
			lines.append("  " + str(text))
	lines.append("")
	if (result["never"] as Array).is_empty():
		lines.append("Everything happened in at least one game.")
	else:
		lines.append("Never happened in any game of any party size:")
		for line in result["never"]:
			lines.append("  - " + str(line))
	lines.append("")
	lines.append("The bot plays without surges, skills, hero abilities and armor and picks part of its actions at random: read this as a direction, not as exact numbers.")
	return "\n".join(lines)


## The Spawn Random Monsters effects with the monsters they brought per game, per party size ("" when the mission has none).
static func random_spawn_lines(reports: Array) -> Array[String]:
	var lines: Array[String] = []
	if reports.is_empty() or (reports[0].get("random_spawns", {}) as Dictionary).is_empty():
		return lines
	lines.append("RANDOM SPAWNS - monsters per game (times it spawned per game), per party size:")
	var first: Dictionary = reports[0]["random_spawns"]
	for index in first:
		lines.append("  " + str(first[index]["label"]))
		var parts: Array[String] = []
		for report: Dictionary in reports:
			var info: Dictionary = report.get("random_spawns", {}).get(index, {})
			parts.append("%d: %.1f (%.1f)" % [int(report["party_size"]), float(info.get("monsters", 0.0)), float(info.get("fired", 0.0))])
		lines.append("    " + ", ".join(parts))
	lines.append("")
	return lines


static func _verdict_text(value: String) -> String:
	match value:
		"easy":
			return "too easy"
		"hard":
			return "too hard"
		"unclear":
			return "unclear (ran out of rounds)"
	return "fair"


## What to change, from the table: sizes that are too easy / too hard, a trend over the sizes, stuck games, and whether anything in the
## mission depends on the party size.
static func advice(result: Dictionary) -> Array[String]:
	var lines: Array[String] = []
	var reports: Array = result["sizes"]
	var scales := not (result["scaling"] as Array).is_empty()
	var easy: Array[int] = []
	var hard: Array[int] = []
	var unclear: Array[int] = []
	var rates := {}
	for report: Dictionary in reports:
		var size := int(report["party_size"])
		rates[size] = float(report["wins"]) / maxi(int(report["runs"]), 1)
		match verdict(report):
			"easy":
				easy.append(size)
			"hard":
				hard.append(size)
			"unclear":
				unclear.append(size)
	if not unclear.is_empty():
		lines.append("With %s the bot often ran out of rounds: those numbers say little. See \"Why it got stuck\", raise \"At most rounds\" or help the bot with Prefer hints on the key actions." % _heroes(unclear))
	var tested: Array = rates.keys()
	tested.sort()
	if not easy.is_empty() and easy.has(tested[0]):
		lines.append("Too easy even for the smallest party tested (%d %s, won %s over the sizes %s): the mission needs more pressure for everyone - more or stronger monsters, a tighter round limit or harder Tests - before tuning the party sizes." % [
			tested[0], "hero" if tested[0] == 1 else "heroes", _rates(easy, rates), _list(easy)])
	elif not easy.is_empty():
		var from: int = easy.min()
		var text := "Too easy with %s (won %s)." % [_heroes(easy), _rates(easy, rates)]
		text += " Add pressure that only comes for big parties: extra monsters with the spawn condition player_count >= %d (monster properties > Spawns only if...), a Spawn Random Monsters count that grows with the party (e.g. player_count - 2), or monster levels that grow with it (Mission > Monster levels, e.g. difficulty - 2 + (player_count - 3) / 2)." % from
		lines.append(text)
	if not hard.is_empty() and hard.has(tested[-1]):
		lines.append("Too hard even for the biggest party tested (%d heroes, won %s over the sizes %s): the mission needs less pressure for everyone - fewer or weaker monsters, more rounds or easier Tests." % [
			tested[-1], _rates(hard, rates), _list(hard)])
	elif not hard.is_empty():
		var upto: int = hard.max()
		var worst: Dictionary = reports[0]
		for report: Dictionary in reports:
			if int(report["party_size"]) == upto:
				worst = report
		var text := "Too hard with %s (won %s).%s" % [_heroes(hard), _rates(hard, rates), _hard_reason(worst)]
		text += " Take pressure off small parties: give some monsters the spawn condition player_count >= %d, spawn fewer with a count formula, or lower the levels for small parties." % (upto + 1)
		if int(worst.get("lost_by_wounds", 0)) * 2 < int(worst["losses"]):
			text += " Or give small parties more time if a round limit decides it."
		lines.append(text)
	var sizes := rates.keys()
	sizes.sort()
	if sizes.size() >= 2:
		var low: int = sizes[0]
		var high: int = sizes[-1]
		var diff: float = rates[high] - rates[low]
		if diff >= TREND:
			lines.append("The win rate climbs with the party size (%d%% with %d, %d%% with %d): %s" % [
				roundi(rates[low] * 100), low, roundi(rates[high] * 100), high,
				"what grows with the party (listed below) does not keep up with the extra heroes." if scales else "the monsters do not grow with the party."])
		elif diff <= -TREND:
			lines.append("The win rate drops with the party size (%d%% with %d, %d%% with %d): big parties get more than they can handle - check what player_count adds." % [
				roundi(rates[low] * 100), low, roundi(rates[high] * 100), high])
	var differs := (not easy.is_empty() and not easy.has(tested[0])) or (not hard.is_empty() and not hard.has(tested[-1]))
	if not scales and differs:
		lines.append("Nothing in this mission depends on player_count, so 1 hero and 6 heroes meet exactly the same monsters - that is usually why big parties find it easy and small ones hard.")
	if lines.is_empty():
		lines.append("Every party size was won between %d%% and %d%% of the time - balanced as far as the bot can tell." % [roundi(HARD * 100), roundi(EASY * 100)])
	return lines


static func _list(sizes: Array[int]) -> String:
	var parts: Array[String] = []
	for size in sizes:
		parts.append(str(size))
	if parts.size() == 1:
		return parts[0]
	return ", ".join(parts.slice(0, parts.size() - 1)) + " and " + parts[-1]


static func _heroes(sizes: Array[int]) -> String:
	return _list(sizes) + (" hero" if sizes.size() == 1 and sizes[0] == 1 else " heroes")


static func _rates(sizes: Array[int], rates: Dictionary) -> String:
	var parts: Array[String] = []
	for size in sizes:
		parts.append("%d%%" % roundi(float(rates[size]) * 100))
	return ", ".join(parts)


# ---- campaigns

## Plays the campaign `games` times per party size; returns {campaign: true, sizes: [CampaignBot report with "party_size"], games,
## settings, missions: [{title, file, scaling, sizes: {size: {runs, wins, losses, stuck, rounds_avg}}}] in play order, cancelled}.
func run_campaign() -> Dictionary:
	var reports: Array[Dictionary] = []
	var total := sizes.size() * games
	var done := 0
	var settings := ""
	var order: Array[String] = []  # mission titles in the order they were first played
	var per_mission := {}  # title -> {file, sizes: {size: counts}}
	for size in sizes:
		if cancelled:
			break
		var bot := CampaignBot.new()
		bot.campaign = campaign
		bot.folder = folder
		if configure.is_valid():
			configure.call(bot)
		bot.runs = games
		bot.seed = seed + 1000 * size
		var picker_seed := seed * 7919 + size
		bot.roster_picker = func(index: int) -> Array[int]: return pick_party(size, picker_seed + index)
		bot.roster = pick_party(size, picker_seed)
		var done_before := done
		bot.on_status = func(text: String):
			if on_status.is_valid():
				on_status.call("%d %s - %s" % [size, "hero" if size == 1 else "heroes", text])
		bot.on_progress = func(game: int, _all: int):
			if on_progress.is_valid():
				on_progress.call(done_before + game, total)
		# CampaignBot has no cancel callable of its own: pass the flag on while it runs.
		var watch := func() -> void:
			while bot.runs > 0 and not bot.cancelled:
				if cancelled:
					bot.cancelled = true
					return
				await (Engine.get_main_loop() as SceneTree).process_frame
		watch.call()
		var report := await bot.run_all()
		bot.runs = 0  # ends the watcher
		done += int(report["runs"])
		if int(report["runs"]) == 0:
			break
		report["party_size"] = size
		reports.append(report)
		settings = str(report["settings"])
		var files: Dictionary = report.get("mission_files", {})
		for title in report["missions"]:
			if not per_mission.has(title):
				per_mission[title] = {"file": str(files.get(title, "")), "sizes": {}}
				order.append(str(title))
			var counts: Dictionary = report["missions"][title]
			var wins := int(counts.get("win", 0))
			per_mission[title]["sizes"][size] = {"party_size": size, "runs": wins + int(counts.get("lose", 0)) + int(counts.get("stuck", 0)),
				"wins": wins, "losses": int(counts.get("lose", 0)), "stuck": int(counts.get("stuck", 0)),
				"rounds_avg": float(counts.get("rounds", 0)) / wins if wins > 0 else -1.0}
	var missions: Array[Dictionary] = []
	for title in order:
		var entry: Dictionary = per_mission[title]
		var scaling: Array[String] = []
		var path := CampaignIO.folder_path(folder).path_join(str(entry["file"]))
		if str(entry["file"]) != "" and FileAccess.file_exists(path):
			var data := MissionIO.load_mission(path)
			if data != null:
				scaling = scaling_places(data)
		missions.append({"title": title, "file": entry["file"], "scaling": scaling, "sizes": entry["sizes"]})
	return {"campaign": true, "sizes": reports, "games": games, "settings": settings, "missions": missions, "cancelled": cancelled}


## Fewer tries than this at a party size: too few to judge a mission (it is shown, not advised on).
const MIN_TRIES := 3


## The campaign balance test as text.
static func format_campaign_report(result: Dictionary) -> String:
	var lines: Array[String] = []
	var reports: Array = result["sizes"]
	var games := int(result["games"])
	lines.append("CAMPAIGN BALANCE TEST - %d campaign %s per party size, the same random party plays a whole campaign" % [games, "game" if games == 1 else "games"])
	var setting_parts := str(result["settings"]).split(", ")
	var kept: Array[String] = []
	for part in setting_parts:
		if not part.ends_with(" heroes") and not part.ends_with(" runs") and not part.ends_with(" hero") and not part.ends_with(" run"):
			kept.append(part)
	lines.append("Settings: " + ", ".join(kept))
	if bool(result.get("cancelled", false)):
		lines.append("CANCELLED - only the party sizes and games that were finished are counted.")
	lines.append("")
	if reports.is_empty():
		lines.append("No campaign game was finished.")
		return "\n".join(lines)
	lines.append("THE WHOLE CAMPAIGN:")
	lines.append("Heroes  Reached the end  Chapters  How the other games ended")
	for report: Dictionary in reports:
		var runs := maxi(int(report["runs"]), 1)
		var others: Array[String] = []
		for outcome in report["outcomes"]:
			if outcome != "complete":
				others.append("%d x %s" % [report["outcomes"][outcome], _clip(str(outcome), 60)])
		lines.append("%-6d  %14d%%  %8s  %s" % [int(report["party_size"]), roundi(100.0 * int(report["complete"]) / runs),
			"%.1f" % float(report["chapters_avg"]) if int(report["complete"]) > 0 else "-", "; ".join(others) if not others.is_empty() else "-"])
	lines.append("")
	lines.append("EVERY MISSION: won % per party size (tries; a lost mission is played again, so a hard one gets many tries)")
	var size_list: Array[int] = []
	for report: Dictionary in reports:
		size_list.append(int(report["party_size"]))
	var header := "%-34s" % "Mission"
	for size in size_list:
		header += "  %9s" % ("%d heroes" % size if size > 1 else "1 hero")
	lines.append(header)
	for mission_entry: Dictionary in result["missions"]:
		var row := "%-34s" % _clip(str(mission_entry["title"]), 34)
		for size in size_list:
			var counts: Dictionary = (mission_entry["sizes"] as Dictionary).get(size, {})
			if counts.is_empty() or int(counts["runs"]) == 0:
				row += "  %9s" % "-"
			else:
				var mark := ""
				if int(counts["runs"]) >= MIN_TRIES:
					mark = {"easy": "+", "hard": "!", "unclear": "?"}.get(verdict(counts), "")
				row += "  %9s" % ("%d%%%s (%d)" % [roundi(100.0 * int(counts["wins"]) / int(counts["runs"])), mark, int(counts["runs"])])
		lines.append(row)
	lines.append("(+ too easy: won %d%% or more, ! too hard: %d%% or less, ? often ran out of rounds; judged from %d tries up. With %d campaign %s per size a mission win rate is rough - more games give firmer numbers.)" % [
		roundi(EASY * 100), roundi(HARD * 100), MIN_TRIES, games, "game" if games == 1 else "games"])
	lines.append("")
	lines.append("ADVICE PER MISSION:")
	var any := false
	for mission_entry: Dictionary in result["missions"]:
		var judged: Array[Dictionary] = []
		for size in size_list:
			var counts: Dictionary = (mission_entry["sizes"] as Dictionary).get(size, {})
			if not counts.is_empty() and int(counts["runs"]) >= MIN_TRIES:
				judged.append(counts)
		if judged.is_empty():
			continue
		var balanced := true
		for counts in judged:
			if verdict(counts) != "fair":
				balanced = false
		if balanced and judged.size() < 2:
			continue
		var tips := advice({"sizes": judged, "scaling": mission_entry["scaling"]})
		if balanced and tips.size() == 1 and tips[0].begins_with("Every party size"):
			continue
		any = true
		lines.append("  %s%s:" % [mission_entry["title"], "" if mission_entry["scaling"].is_empty() else " (already depends on player_count in %d place%s)" % [
			mission_entry["scaling"].size(), "" if mission_entry["scaling"].size() == 1 else "s"]])
		for tip in tips:
			lines.append("    - " + tip)
	if not any:
		lines.append("  Nothing stands out: every mission that was tried often enough is fair for the party sizes tested.")
	lines.append("")
	# Never happened at ANY size once; per size only what differs.
	var never_all: Array = (reports[0]["never"] as Array).duplicate()
	for report: Dictionary in reports:
		never_all = never_all.filter(func(line): return (report["never"] as Array).has(line))
	lines.append("PER PARTY SIZE:")
	for report: Dictionary in reports:
		lines.append("%d %s:" % [int(report["party_size"]), "hero" if int(report["party_size"]) == 1 else "heroes"])
		for outcome in report["outcomes"]:
			lines.append("  %d x %s" % [report["outcomes"][outcome], outcome])
		for line in report["never"]:
			if not never_all.has(line):
				lines.append("  never at this size: " + str(line))
	if not never_all.is_empty():
		lines.append("")
		lines.append("Never happened at any party size:")
		for line in never_all:
			lines.append("  - " + str(line))
	lines.append("")
	lines.append("The bot plays without surges, skills, hero abilities and armor; a campaign's XP still counts (it stands in for gear and skills). Read this as a direction, not as exact numbers.")
	return "\n".join(lines)


static func _clip(text: String, length: int) -> String:
	return text if text.length() <= length else text.substr(0, length - 3) + "..."

