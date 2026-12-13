class_name BalanceFixes
extends RefCounted

## Concrete changes for the story bot's balance test (StoryBotBalance): from the table (which party sizes were too easy / too hard, why they
## were lost) and the mission itself it proposes edits that point at a real spawn effect, monster group, formula or round limit - each with a
## text saying exactly what would change and an `apply` Callable that makes the change on THAT mission (the editor wraps it in one undo step).
## Nothing is changed by suggest(); run the balance test again after applying to see whether it helped.
##
## Kinds:
##  - "extra_monster": too easy from N heroes up - a copy of a monster of a Spawn Monsters list that only comes for N or more heroes
##    (only where the spawn area has a free tile and the box another figure).
##  - "fewer_monsters": too hard up to N heroes - the last monster of a list (2 or more) only comes for N + 1 or more heroes.
##  - "random_count": a Spawn Random Monsters count that grows / shrinks with the party.
##  - "levels": the mission's monster level formula gets a step for big / small parties (or +1 / -1 for everyone).
##  - "round_limit": a lose objective on round_number gets more rounds (lost by the round limit) or fewer (too easy for everyone).
##  - "random_timing": a Spawn Random Monsters effect (the reinforcements stream) comes less often / later / with a lower cap when the test was
##    too hard and its monsters counted (the bot counts them per effect, see StoryBot), or more often when it was too easy. It works on the
##    conditions of the trigger that fires it and the effect's own: round_number a multiple of N (every Nth round), round_number >= start,
##    monsters_on_the_map < cap; a repeating trigger without an interval gets "every 2nd round".

## At most this many suggestions of one kind (a mission with ten spawn effects does not need ten copies of the same advice).
const MAX_PER_KIND := 3


## Suggestions for `mission` (the LIVE mission the editor shows - apply works on it) from a balance `result` (StoryBotBalance.run()).
## Returns [{kind, title, detail, apply: Callable()}].
static func suggest(mission: MissionData, result: Dictionary, difficulty: int = 2) -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	if mission == null or bool(result.get("campaign", false)):
		return fixes
	var reports: Array = result.get("sizes", [])
	if reports.is_empty():
		return fixes
	var tested: Array[int] = []
	var easy: Array[int] = []
	var hard: Array[int] = []
	var lost_by_rounds := false
	for report: Dictionary in reports:
		var size := int(report["party_size"])
		tested.append(size)
		match StoryBotBalance.verdict(report):
			"easy":
				easy.append(size)
			"hard":
				hard.append(size)
				var losses := int(report["losses"])
				if losses > 0 and int(report.get("lost_by_wounds", 0)) * 2 < losses:
					lost_by_rounds = true
	tested.sort()
	if easy.is_empty() and hard.is_empty():
		return fixes
	var all_easy := easy.has(tested[0])  # too easy even for the smallest party: more pressure for everyone
	var all_hard := hard.has(tested[-1])
	# The steps by party size: big parties from `big_from` up get more, small ones up to `small_upto` get less (0 = none).
	var big_from: int = 0 if all_easy or easy.is_empty() else easy.min()
	var small_upto: int = 0 if all_hard or hard.is_empty() else hard.max()
	if big_from > 0:
		fixes.append_array(_extra_monsters(mission, big_from))
	if small_upto > 0:
		fixes.append_array(_fewer_monsters(mission, small_upto))
	if all_easy:
		fixes.append_array(_extra_monsters(mission, 0))
	if big_from > 0 or small_upto > 0 or all_easy:
		fixes.append_array(_random_counts(mission, big_from, small_upto, all_easy, false))
	elif all_hard:
		fixes.append_array(_random_counts(mission, 0, 0, false, true))
	# The reinforcement stream: one setting for every party size, so only when the sizes do not pull in opposite directions.
	if not hard.is_empty() and easy.is_empty():
		fixes.append_array(_random_timing(mission, reports, hard, true))
	elif not easy.is_empty() and hard.is_empty():
		fixes.append_array(_random_timing(mission, reports, easy, false))
	var level := _levels(mission, big_from, small_upto, all_easy, all_hard, difficulty)
	if not level.is_empty():
		fixes.append(level)
	if lost_by_rounds:
		fixes.append_array(_round_limits(mission, 2))
	elif all_easy:
		fixes.append_array(_round_limits(mission, -2))
	return fixes


## The suggestions as report lines.
static func format(fixes: Array[Dictionary]) -> Array[String]:
	var lines: Array[String] = []
	for fix in fixes:
		lines.append("%s: %s" % [fix["title"], fix["detail"]])
	return lines


# ---------------------------------------------------------------- spawn lists

## One entry per distinct monster list a Spawn Monsters effect uses: {effect, monsters (the Array to change), area, label, group}.
static func _spawn_lists(mission: MissionData) -> Array[Dictionary]:
	var lists: Array[Dictionary] = []
	var seen_groups := {}
	var seen_labels := {}
	for effect in mission.all_effects():
		if effect.type != Effect.Type.SPAWN_MONSTERS:
			continue
		var group := mission.find_monster_group(effect.spawn_group_id)
		if group != null:
			if seen_groups.has(group.id):
				continue
			seen_groups[group.id] = true
		var monsters := mission.monsters_for(effect)
		if monsters.is_empty():
			continue
		var area := mission.find_node_by_id(effect.target_object_id) as MonsterSpawn
		var names: Array[String] = []
		for template in monsters:
			names.append(_monster_name(template))
		var label := "Spawn Monsters at \"%s\" (%s)" % [_area_name(mission, area), ", ".join(names)]
		if group != null:
			label = "The monster group \"%s\" (%s, used by %d spawn %s)" % [group.display_name(), ", ".join(names), mission.group_use_count(group.id),
				"effect" if mission.group_use_count(group.id) == 1 else "effects"]
		seen_labels[label] = int(seen_labels.get(label, 0)) + 1
		if int(seen_labels[label]) > 1:
			label += " #%d" % seen_labels[label]
		lists.append({"effect": effect, "monsters": monsters, "area": area, "label": label, "group": group})
	return lists


## The name the outline shows: its own name, else "Monster Spawn N".
static func _area_name(mission: MissionData, area: MonsterSpawn) -> String:
	if area == null:
		return "no area"
	if area.reference_name != "":
		return area.reference_name
	return "Monster Spawn %d" % (mission.monster_spawns.find(area) + 1)


static func _monster_name(template: MonsterTemplate) -> String:
	if template.custom_name != "":
		return template.custom_name
	var found := MonsterDisplay.find_monster(template.folder)
	return str(found["name"]) if not found.is_empty() else template.folder


static func _has_party_condition(template: MonsterTemplate) -> bool:
	for condition in template.conditions:
		if condition.variable_name == "player_count":
			return true
	return false


static func _count_condition(at_least: int) -> Condition:
	var condition := Condition.new()
	condition.variable_name = "player_count"
	condition.operator = Condition.Operator.GREATER_EQUAL
	condition.value = at_least
	return condition


## too easy from `from` heroes up (0 = for everyone): a copy of a monster that only comes for big parties (or always).
static func _extra_monsters(mission: MissionData, from: int) -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	for entry in _spawn_lists(mission):
		if fixes.size() >= MAX_PER_KIND:
			break
		var monsters: Array[MonsterTemplate] = entry["monsters"]
		var area: MonsterSpawn = entry["area"]
		if area == null or monsters.size() >= area.cells.size():
			continue  # no free tile for one more
		var counts := {}
		for template in monsters:
			counts[template.folder] = int(counts.get(template.folder, 0)) + 1
		var pick: MonsterTemplate = null
		for template in monsters:
			var box := ComponentInventory.get_monster_count(template.folder)
			if box >= 0 and int(counts[template.folder]) >= box:
				continue  # the box has no more of these figures
			if pick == null or (not _has_party_condition(template) and _has_party_condition(pick)):
				pick = template
		if pick == null:
			continue
		var name := _monster_name(pick)
		var who := "for %d or more heroes" % from if from > 0 else "every game"
		var detail := "add another %s to the list that only comes %s (a copy with the spawn condition player_count >= %d)." % [name, who, from] \
			if from > 0 else "add another %s to the list (a copy of it)." % name
		if entry["group"] != null:
			detail += " The group is used by every effect that spawns it."
		var template_ref := pick
		var list_ref := monsters
		var at_least := from
		fixes.append({"kind": "extra_monster", "title": entry["label"], "detail": detail.substr(0, 1).to_upper() + detail.substr(1),
			"apply": func() -> void:
				var copy := template_ref.duplicate(true) as MonsterTemplate
				if at_least > 0:
					copy.conditions.append(_count_condition(at_least))
				list_ref.append(copy)})
	return fixes


## too hard up to `upto` heroes: the last monster of a list that has 2 or more only comes for bigger parties.
static func _fewer_monsters(mission: MissionData, upto: int) -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	for entry in _spawn_lists(mission):
		if fixes.size() >= MAX_PER_KIND:
			break
		var monsters: Array[MonsterTemplate] = entry["monsters"]
		var free: Array[MonsterTemplate] = []
		for template in monsters:
			if not _has_party_condition(template):
				free.append(template)
		if free.size() < 2:
			continue  # keep at least one monster that always comes
		var pick: MonsterTemplate = free[-1]
		var template_ref := pick
		var at_least := upto + 1
		fixes.append({"kind": "fewer_monsters", "title": entry["label"],
			"detail": "The %s only comes for %d or more heroes (spawn condition player_count >= %d), so %s meet one monster fewer here." % [
				_monster_name(pick), at_least, at_least, "1 hero" if upto == 1 else "parties of up to %d heroes" % upto]
				+ (" The group is used by every effect that spawns it." if entry["group"] != null else ""),
			"apply": func() -> void: template_ref.conditions.append(_count_condition(at_least))})
	return fixes


# ---------------------------------------------------------------- formulas

## "min(1, max(0, player_count - 4))" = 1 from 5 heroes up, else 0.
static func _step_up(from: int) -> String:
	return "min(1, max(0, player_count - %d))" % (from - 1)


## "min(1, max(0, 3 - player_count))" = 1 up to 2 heroes, else 0.
static func _step_down(upto: int) -> String:
	return "min(1, max(0, %d - player_count))" % (upto + 1)


static func _random_counts(mission: MissionData, from: int, upto: int, all_easy: bool, all_hard: bool) -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	var names := LevelFormula.variables(mission)
	for effect in mission.all_effects():
		if fixes.size() >= MAX_PER_KIND:
			break
		if effect.type != Effect.Type.SPAWN_RANDOM_MONSTERS or effect.random_spawn_count.contains("player_count"):
			continue
		var old := effect.random_spawn_count.strip_edges()
		if old == "":
			old = "1"
		var formula := "(%s)" % old if old.contains(" ") else old
		if all_easy:
			formula += " + 1"
		if from > 0:
			formula += " + " + _step_up(from)
		if all_hard:
			formula = "max(0, %s - 1)" % formula
		elif upto > 0:
			formula = "max(0, %s - %s)" % [formula, _step_down(upto)]
		if formula == old or formula == "(%s)" % old or LevelFormula.check(formula, names) != "":
			continue
		var counts := _counts(formula, names)
		if counts.max() == 0:
			continue  # it would never spawn anything any more
		var area := mission.find_node_by_id(effect.target_object_id) as MonsterSpawn
		var effect_ref := effect
		var text := formula
		fixes.append({"kind": "random_count", "title": "Spawn Random Monsters at \"%s\" (count %s)" % [
				_area_name(mission, area), old],
			"detail": "Count becomes %s - for 1-6 heroes: %s." % [formula, ", ".join(counts.map(func(c): return str(c)))],
			"apply": func() -> void: effect_ref.random_spawn_count = text})
	return fixes


static func _counts(formula: String, names: Array[String]) -> Array[int]:
	var counts: Array[int] = []
	for size in range(1, 7):
		counts.append(int(LevelFormula.evaluate_count(formula, _values(names, size, 2))["count"]))
	return counts


static func _values(names: Array[String], party: int, difficulty: int) -> Dictionary:
	var values := {}
	for name in names:
		values[name] = 0
	values["player_count"] = party
	values["difficulty"] = difficulty
	values["round_number"] = 1
	values["level"] = 1
	return values


## The mission's monster level formula with a step for big / small parties (or one level more / less for everyone).
static func _levels(mission: MissionData, from: int, upto: int, all_easy: bool, all_hard: bool, difficulty: int) -> Dictionary:
	if mission.collect_monster_templates().is_empty():
		return {}
	var old := mission.level_formula.strip_edges()
	var base := old if old != "" else LevelFormula.DEFAULT
	var formula := "(%s)" % base if base.contains(" ") else base
	if all_easy:
		formula += " + 1"
	elif all_hard:
		formula += " - 1"
	if from > 0:
		formula += " + " + _step_up(from)
	if upto > 0:
		formula += " - " + _step_down(upto)
	var names := LevelFormula.variables(mission)
	names.append("level")
	if LevelFormula.check(formula, names) != "":
		return {}
	var own := 0
	for template in mission.collect_monster_templates():
		if template.level_formula.strip_edges() != "":
			own += 1
	var shifts: Array[String] = []
	for size in range(1, 7):
		var shift := int(LevelFormula.evaluate(formula, _values(names, size, difficulty))["shift"])
		shifts.append(("+%d" if shift > 0 else "%d") % shift)
	var detail := "Mission > Monster levels becomes %s. Level shift at %s for 1-6 heroes: %s (now: %s)." % [formula,
		Difficulty.display_name(difficulty), ", ".join(shifts), base]
	if own > 0:
		detail += " %d %s its own level formula and %s not change." % [own, "monster has" if own == 1 else "monsters have", "does" if own == 1 else "do"]
	var mission_ref := mission
	var text := formula
	return {"kind": "levels", "title": "Monster levels", "detail": detail, "apply": func() -> void: mission_ref.level_formula = text}


# ---------------------------------------------------------------- random spawns

## Every Spawn Random Monsters effect: [{index (in mission.all_effects() - what the story bot counts by), effect, label, trigger (the
## MissionTrigger that fires it, or null), conditions (the trigger's, then the effect's own)}].
static func random_spawns(mission: MissionData) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var all := mission.all_effects()
	var owners := {}  # effect -> [label, trigger or null]
	var number := 1
	for trigger in mission.triggers:
		var inside: Array[Effect] = []
		_gather(trigger.effects, inside)
		for effect in inside:
			owners[effect] = [MissionLogicCheck.trigger_label(number, trigger) + (", repeating" if not trigger.one_shot else ", once"), trigger]
		number += 1
	for entry in mission.interactables:
		for action in entry.actions:
			var inside: Array[Effect] = []
			_gather(action.effects, inside)
			for effect in inside:
				owners[effect] = ["the action \"%s\" of %s" % [action.action_name if action.action_name != "" else action.action_id,
					MissionLogicCheck._node_name(entry)], null]
	for index in all.size():
		var effect := all[index]
		if effect.type != Effect.Type.SPAWN_RANDOM_MONSTERS:
			continue
		var owner: Array = owners.get(effect, ["an objective or a monster's defeat", null])
		var conditions: Array[Condition] = []
		if owner[1] != null:
			conditions.append_array((owner[1] as MissionTrigger).conditions)
		conditions.append_array(effect.conditions)
		var parts: Array[String] = []
		for condition in conditions:
			parts.append(StoryBotBalance._condition_text(condition))
		var area := mission.find_node_by_id(effect.target_object_id) as MonsterSpawn
		var count := effect.random_spawn_count.strip_edges()
		var label := "Spawn Random Monsters at \"%s\" (count %s; %s%s)" % [_area_name(mission, area), count if count != "" else "1", owner[0],
			"; when " + ", ".join(parts) if not parts.is_empty() else ""]
		found.append({"index": index, "effect": effect, "label": label, "trigger": owner[1], "conditions": conditions})
	return found


static func _gather(effects: Array[Effect], into: Array[Effect]) -> void:
	for effect in effects:
		into.append(effect)
		for nested: Array[Effect] in effect.nested_lists():
			_gather(nested, into)


## The random spawns' monsters per game in the test, for the party sizes `sizes`: "1.8 with 1 hero, 2.4 with 2 heroes".
static func _random_text(reports: Array, index: int, sizes: Array[int]) -> Dictionary:
	var parts: Array[String] = []
	var total := 0.0
	for report: Dictionary in reports:
		var size := int(report["party_size"])
		if not sizes.has(size):
			continue
		var info: Dictionary = report.get("random_spawns", {}).get(index, {})
		var monsters := float(info.get("monsters", 0.0))
		total += monsters
		parts.append("%.1f with %d %s" % [monsters, size, "hero" if size == 1 else "heroes"])
	return {"text": ", ".join(parts), "average": total / maxi(parts.size(), 1)}


## easier = the test was too hard (for `sizes`): less often, later, a lower cap. Otherwise more often / a higher cap.
static func _random_timing(mission: MissionData, reports: Array, sizes: Array[int], easier: bool) -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	for info in random_spawns(mission):
		if fixes.size() >= 2 * MAX_PER_KIND:
			break
		var counted := _random_text(reports, int(info["index"]), sizes)
		if easier and float(counted["average"]) < 0.5:
			continue  # it hardly spawned anything in the hard games: not the problem
		var seen := " Monsters it brought per game in the test: %s." % counted["text"]
		var title: String = info["label"]
		var interval: Condition = null
		for condition: Condition in info["conditions"]:
			if typeof(condition.value) != TYPE_INT:
				continue
			var value := int(condition.value)
			var condition_ref := condition
			match [condition.variable_name, condition.operator]:
				["round_number", Condition.Operator.MULTIPLE_OF]:
					interval = condition
					var every := value + 1 if easier else value - 1
					if every >= 2:
						fixes.append(_change(title, condition_ref, every, "Every %s round instead of every %s round (round_number a multiple of %d instead of %d) - for every party size.%s" % [
							_nth(every), _nth(value), every, value, seen]))
				["round_number", Condition.Operator.GREATER_EQUAL], ["round_number", Condition.Operator.GREATER]:
					var start := value + 2 if easier else value - 2
					if start >= 1 and start != value:
						fixes.append(_change(title, condition_ref, start, "Starts %s: round_number %s %d instead of %d.%s" % ["2 rounds later" if easier else "2 rounds earlier",
							MissionLogicCheck._operator_text(condition.operator), start, value, seen]))
				["monsters_on_the_map", Condition.Operator.LESS], ["monsters_on_the_map", Condition.Operator.LESS_EQUAL]:
					var cap := value - 1 if easier else value + 1
					if cap >= 1:
						fixes.append(_change(title, condition_ref, cap, "Only while fewer monsters are on the map: monsters_on_the_map %s %d instead of %d.%s" % [
							MissionLogicCheck._operator_text(condition.operator), cap, value, seen] if easier else \
							"Also when more monsters are on the map: monsters_on_the_map %s %d instead of %d.%s" % [MissionLogicCheck._operator_text(condition.operator), cap, value, seen]))
		var trigger: MissionTrigger = info["trigger"]
		if easier and interval == null and trigger != null and not trigger.one_shot and trigger.checkpoint != RoundCheckpoint.Checkpoint.NONE:
			var trigger_ref := trigger
			fixes.append({"kind": "random_timing", "title": title,
				"detail": "It can come every round: add the condition round_number a multiple of 2 to the trigger, so it comes every 2nd round.%s" % seen,
				"apply": func() -> void:
					var every := Condition.new()
					every.variable_name = "round_number"
					every.operator = Condition.Operator.MULTIPLE_OF
					every.value = 2
					trigger_ref.conditions.append(every)})
	return fixes


static func _change(title: String, condition: Condition, value: int, detail: String) -> Dictionary:
	return {"kind": "random_timing", "title": title, "detail": detail, "apply": func() -> void: condition.value = value}


static func _nth(value: int) -> String:
	match value:
		1:
			return "round"
		2:
			return "2nd"
		3:
			return "3rd"
	return "%dth" % value


# ---------------------------------------------------------------- round limits

## Lose objectives on round_number ("round_number >= 10"): `delta` more rounds (or fewer when negative).
static func _round_limits(mission: MissionData, delta: int) -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	for node in MissionLogicCheck.objective_nodes(mission):
		if node.outcome != MissionObjective.Outcome.LOSE or not node.children.is_empty():
			continue
		for condition in node.conditions:
			if condition.variable_name != "round_number" or typeof(condition.value) != TYPE_INT:
				continue
			if not [Condition.Operator.GREATER, Condition.Operator.GREATER_EQUAL, Condition.Operator.EQUALS].has(condition.operator):
				continue
			var old := int(condition.value)
			var limit := old + delta
			if limit < 2:
				continue
			var condition_ref := condition
			fixes.append({"kind": "round_limit", "title": "Lose objective \"%s\"" % _clip(node.description, 50),
				"detail": "The round limit goes from %d to %d (%s)." % [old, limit, "more time - most losses came from it" if delta > 0 else "less time - it was too easy for everyone"],
				"apply": func() -> void: condition_ref.value = limit})
			break
	return fixes


static func _clip(text: String, length: int) -> String:
	text = text.strip_edges().replace("\n", " ")
	if text == "":
		return "(no description)"
	return text if text.length() <= length else text.substr(0, length - 1) + "…"
