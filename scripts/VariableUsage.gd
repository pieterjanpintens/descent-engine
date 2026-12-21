class_name VariableUsage
extends RefCounted

## Where the declared variables of a mission or a campaign are used: {name: {"read": n, "written": n}} - read = a condition, a $N in a text,
## a Math operand, a formula, a Test's running total, a campaign mapping that takes it over; written = Set Variable, Math, a Test's running
## total, a Repeat counter, a campaign mapping that gives it a value. Used by the Problems list (MissionLogicCheck: a variable nobody uses,
## one that is set but never read) and by the Variables dialog's "Remove unused" (removes the ones with neither).

const FORMULA_WORD := "[A-Za-z_][A-Za-z0-9_]*"


## A mission's variables. `mission_path` = its file: when it lies in a campaign folder, the campaign's chapters / side quests that play it count
## too (they give the mission values and take values over).
static func for_mission(mission: MissionData, mission_path: String = "") -> Dictionary:
	var usage := _empty(mission.custom_variables)
	for place in MissionLogicCheck.condition_places(mission):
		for condition: Condition in place["conditions"]:
			_count(usage, condition.variable_name, "read")
	for node in MissionLogicCheck.objective_nodes(mission):
		for name in node.description_variables:
			_count(usage, name, "read")
	for effect in mission.all_effects():
		_count_effect(usage, effect)
	var formulas: Array[String] = [mission.level_formula]
	for template in mission.collect_monster_templates():
		formulas.append(template.level_formula)
	for formula in formulas:
		_count_formula(usage, formula)
	_count_campaign_links(usage, mission_path)
	return usage


## A campaign's variables (the built-ins are not declared, so they never show up).
static func for_campaign(campaign: Campaign) -> Dictionary:
	var usage := _empty(campaign.variables)
	var plays: Array = []  # chapters and side quests: conditions, effects, mappings
	for act in campaign.acts:
		for chapter in act.chapters:
			plays.append(chapter)
			for step in chapter.steps:
				_count_conditions(usage, step.conditions)
				for answer in step.answers:
					_count_conditions(usage, answer.conditions)
					for effect in answer.effects:
						_count_effect(usage, effect)
	for quest in campaign.side_quests:
		plays.append(quest)
		_count_conditions(usage, quest.conditions)
	for play in plays:
		for effect: Effect in play.win_effects + play.lose_effects:
			_count_effect(usage, effect)
		for input: MissionVariableMap in play.mission_inputs:
			_count(usage, input.campaign_variable, "read")
		for output: MissionVariableMap in play.mission_outputs:
			_count(usage, output.campaign_variable, "written")
	if campaign.skill_tree != null:
		for node in campaign.skill_tree.nodes:
			_count_conditions(usage, node.conditions)
	return usage


## The declared variables nobody reads or writes.
static func unused(usage: Dictionary) -> Array[String]:
	var names: Array[String] = []
	for name in usage:
		if int(usage[name]["read"]) == 0 and int(usage[name]["written"]) == 0:
			names.append(name)
	return names


static func _empty(variables: Array[MissionVariable]) -> Dictionary:
	var usage := {}
	for variable in variables:
		if variable.name != "":
			usage[variable.name] = {"read": 0, "written": 0}
	return usage


static func _count(usage: Dictionary, name: String, how: String) -> void:
	if usage.has(name):
		usage[name][how] = int(usage[name][how]) + 1


static func _count_conditions(usage: Dictionary, conditions: Array[Condition]) -> void:
	for condition in conditions:
		_count(usage, condition.variable_name, "read")


static func _count_effect(usage: Dictionary, effect: Effect) -> void:
	_count_conditions(usage, effect.conditions)
	_count_conditions(usage, effect.branch_conditions)
	_count_conditions(usage, effect.spawn_wake_conditions)
	for name in effect.message_variables:
		_count(usage, name, "read")
	for step in effect.encounter_steps:
		_count_conditions(usage, step.conditions)
		for answer in step.answers:
			_count_conditions(usage, answer.conditions)
	match effect.type:
		Effect.Type.SET_VARIABLE:
			_count(usage, effect.variable_name, "written")
		Effect.Type.MATH:
			_count(usage, effect.variable_name, "written")
			if effect.math_operand_a_is_variable:
				_count(usage, effect.math_operand_a_variable, "read")
			if effect.math_operand_b_is_variable:
				_count(usage, effect.math_operand_b_variable, "read")
		Effect.Type.RUN_TEST:
			_count(usage, effect.accumulate_variable_name, "read")
			_count(usage, effect.accumulate_variable_name, "written")
		Effect.Type.REPEAT:
			_count(usage, effect.loop_variable_name, "written")
	for formula in [effect.repeat_count, effect.random_spawn_count, effect.monster_count, effect.random_recipe_count]:
		_count_formula(usage, str(formula))


static func _count_formula(usage: Dictionary, formula: String) -> void:
	if formula.strip_edges() == "":
		return
	var regex := RegEx.create_from_string(FORMULA_WORD)
	for found in regex.search_all(formula):
		_count(usage, found.get_string(), "read")


## A mission file inside a campaign folder: what the campaign's chapters and side quests that play it give and take over.
static func _count_campaign_links(usage: Dictionary, mission_path: String) -> void:
	if mission_path == "" or not mission_path.begins_with(CampaignIO.ROOT + "/"):
		return
	var folder := mission_path.get_base_dir().get_file()
	if not FileAccess.file_exists(CampaignIO.folder_path(folder).path_join("campaign.tres")):
		return
	var campaign := CampaignIO.load_campaign(folder)
	if campaign == null:
		return
	var file := mission_path.get_file()
	var plays: Array = []  # untyped: chapters and side quests together
	plays.append_array(campaign.side_quests)
	for act in campaign.acts:
		plays.append_array(act.chapters)
	for play in plays:
		if str(play.mission_file) != file:
			continue
		for input: MissionVariableMap in play.mission_inputs:
			_count(usage, input.mission_variable, "written")
		for output: MissionVariableMap in play.mission_outputs:
			_count(usage, output.mission_variable, "read")
