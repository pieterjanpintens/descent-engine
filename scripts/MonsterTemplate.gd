class_name MonsterTemplate
extends Resource

## Design-time definition of ONE monster an Effect.Type.SPAWN_MONSTERS
## effect spawns (Effect.spawn_monsters). Its properties are copied onto the
## RuntimeMonster registered at play time (MissionRuntime.register_monster()).
##
## Monsters are managed CENTRALLY through reusable monster templates
## (MonsterArchetype): exactly one BASE template (`base_archetype`, required - the
## Player does not spawn a monster without one, see
## MissionRuntime.register_monster()) defines what the monster is - its
## level-scaled hitpoints/attack/defense, attack range/reach, abilities, target
## rules - and any number of ADDITIVE templates (`archetypes`) add to it ("Tough":
## +hitpoints). The monster itself only has a type, a name and a level (the scaling
## input) - everything else comes from its templates. See resolve().

## MonsterDisplay.REAL_MONSTERS `folder`, e.g. "bandit", "blood sister".
@export var folder: String = "bandit"
## Optional; empty = use the monster type's generic name ("Bandit").
@export var custom_name_texts: Dictionary = {}
var custom_name: String:
	get:
		return LText.pick(custom_name_texts)
	set(value):
		LText.put(custom_name_texts, value)
## Picks the rows of the base/additive templates' scaling tables.
@export_range(0, 9999) var level: int = 1
## This monster's own "level shift" formula (see LevelFormula): "" = the mission's default (MissionData.level_formula), "0" = ignore the
## difficulty. The shift is added to `level` when the monster spawns.
@export var level_formula: String = ""
## The monster's BASE template (an embedded COPY of the library entry, so the
## mission is self-contained). Required.
@export var base_archetype: MonsterArchetype
## ADDITIVE templates attached to this monster (embedded copies, in order).
@export var archetypes: Array[MonsterArchetype] = []
## The monster only spawns when these hold at the moment its spawn effect fires (implicit AND, empty = always) - e.g. `player_count >= 4` for an
## extra monster in a big party. Two monsters with opposite conditions give "level 3 for up to 3 players, level 4 for more". Monsters that
## do not qualify are left out and the rest take the spawn's tiles in order (no gaps). Checked in MissionRuntime.apply_effect().
@export var conditions: Array[Condition] = []
## Effects applied when THIS monster is defeated (after the table has been told, see MissionPlayer._on_monster_defeated()), then the objectives
## are checked - how a mission objective like "defeat the captain" is tracked: set a variable (captain_dead = true) or count (kills + 1)
## and use that variable in the objective's conditions.
@export var defeat_effects: Array[Effect] = []
## Effects applied once, when its health drops BELOW `hurt_below` (a percentage of its full health, or hitpoints) for the first time - e.g. a
## werewolf that turns back into a man: Remove Object "Self", then Add Ally. In both lists Effect.SELF_ID means this monster (Remove Object, the
## "which monsters" filters) or the place where it stands (Add Ally).
@export var hurt_effects: Array[Effect] = []
@export var hurt_below: int = 50
@export var hurt_percent: bool = true
## One big hit cannot skip it: until these effects have run the monster keeps at least 1 hitpoint.
@export var hurt_survives: bool = true


## Every effect the monster itself carries (for everything that looks through a mission's effects).
func own_effects() -> Array[Effect]:
	var all := defeat_effects.duplicate()
	all.append_array(hurt_effects)
	return all
## A hint for the story bot only (the game ignores it): the heroes go for this monster first and attack it before anything else whenever they
## can reach it - for a boss the mission waits on, so the bot does not wander off while it lives.
@export var bot_focus: bool = false

## A new monster definition with the first BASE template in the library attached
## (every monster needs a base), or null if the library has none yet.
static func create_with_default_base() -> MonsterTemplate:
	var keys := MonsterArchetypeLibrary.names_of_kind(MonsterArchetype.Kind.BASE)
	if keys.is_empty():
		return null
	var created := MonsterTemplate.new()
	created.base_archetype = MonsterArchetypeLibrary.load_template(keys[0])
	return created


## resolve()'s stat names -> the MonsterArchetype scaling table that feeds each.
const STAT_TABLES := {
	"hitpoints": "hitpoints_scaling",
	"attack_power": "attack_scaling",
	"defense": "defense_scaling",
	"speed": "speed_scaling",
}


## The monster's EFFECTIVE properties - its base template combined with every
## additive template (`archetypes`, in order):
## - name prefixes/postfixes are added (base, then additives);
## - weakness/resistance/immunity/condition-immunity lists are merged (union - an
##   additive can add but never remove);
## - attack/defense abilities, target rules, confused actions and attack range/reach
##   come from the BASE template; additives do not touch them (for now);
## - hitpoints/attack power/defense/speed = the base template's value for the monster's
##   level PLUS each additive's value for that level (may be negative); a table
##   with no rows contributes 0. A level outside a table's rows uses the closest
##   row (LevelValue.pick()). Hitpoints end up >= 1, attack/defense/speed >= 0.
## Returns {name_prefix, name_postfix, weaknesses, resistances, immunities,
## condition_immunities, attack_abilities, defense_abilities, target_rules,
## attack_range, attack_reach, hitpoints, attack_power, defense, speed, sources}
## (`sources`: stat -> [[template name, value], ...], the
## breakdown the totals were summed from). Used by MissionRuntime.register_monster()
## and the properties dialog's preview.
##
## `level_shift` (see LevelFormula, MissionRuntime.monster_level_shift()) moves the level the tables are read at; 0 = the level as authored.
func resolve(level_shift: int = 0) -> Dictionary:
	var at_level := shifted_level(level_shift)
	var prefix := ""
	var postfix := ""
	var weak: Array[int] = []
	var resist: Array[int] = []
	var immune: Array[int] = []
	var condition_immune: Array[int] = []
	var attack_abils: Array[MonsterAbility] = []
	var defense_abils: Array[MonsterAbility] = []
	var tag_list: Array[String] = []
	var rules: Array[TargetRule] = []
	var confused: Array[MonsterAction] = []
	var drops: Array[LootItem] = []
	var defeat := ""
	var tactic_list: Array[MonsterTactic] = []
	var range_value := 0
	var reach_value := false
	var sources := {}
	for stat in STAT_TABLES:
		sources[stat] = []

	if base_archetype != null:
		prefix += base_archetype.name_prefix
		postfix += base_archetype.name_postfix
		_merge_ints(weak, base_archetype.weaknesses)
		_merge_ints(resist, base_archetype.resistances)
		_merge_ints(immune, base_archetype.immunities)
		_merge_ints(condition_immune, base_archetype.condition_immunities)
		_merge_tags(tag_list, base_archetype.tags)
		_merge_abilities(attack_abils, base_archetype.attack_abilities)
		_merge_abilities(defense_abils, base_archetype.defense_abilities)
		_merge_rules(rules, base_archetype.target_rules)
		confused = MonsterAction.copies(base_archetype.confused_actions)
		defeat = base_archetype.defeat_text
		tactic_list = MonsterTactic.copies(base_archetype.tactics)
		drops.append_array(LootItem.copies(base_archetype.loot))
		range_value = base_archetype.attack_range
		reach_value = base_archetype.attack_reach
		for stat in STAT_TABLES:
			var table: Array[LevelValue] = base_archetype.get(STAT_TABLES[stat])
			if LevelValue.has_rows(table):
				sources[stat].append([base_archetype.template_name, LevelValue.pick(table, at_level)])

	for additive in archetypes:
		prefix += additive.name_prefix
		postfix += additive.name_postfix
		_merge_ints(weak, additive.weaknesses)
		_merge_ints(resist, additive.resistances)
		_merge_ints(immune, additive.immunities)
		_merge_ints(condition_immune, additive.condition_immunities)
		_merge_tags(tag_list, additive.tags)
		drops.append_array(LootItem.copies(additive.loot))
		for stat in STAT_TABLES:
			var table: Array[LevelValue] = additive.get(STAT_TABLES[stat])
			if LevelValue.has_rows(table):
				sources[stat].append([additive.template_name, LevelValue.pick(table, at_level)])

	var totals := {}
	for stat in STAT_TABLES:
		var total := 0
		for entry: Array in sources[stat]:
			total += int(entry[1])
		totals[stat] = maxi(total, 1 if stat == "hitpoints" else 0)
	return {
		"name_prefix": prefix, "name_postfix": postfix,
		"weaknesses": weak, "resistances": resist, "immunities": immune,
		"condition_immunities": condition_immune, "tags": tag_list,
		"attack_abilities": attack_abils, "defense_abilities": defense_abils,
		"target_rules": rules, "confused_actions": confused, "loot": drops, "defeat_text": defeat, "tactics": tactic_list, "attack_range": range_value, "attack_reach": reach_value,
		"hitpoints": totals["hitpoints"], "attack_power": totals["attack_power"], "defense": totals["defense"],
		"speed": totals["speed"],
		"sources": sources,
	}


## The authored level moved by `level_shift` levels, never below 1 (unchanged when the shift is 0).
func shifted_level(level_shift: int) -> int:
	return self.level if level_shift == 0 else maxi(self.level + level_shift, 1)


## The final display name with every prefix/postfix applied.
func full_name() -> String:
	var resolved := resolve()
	var base := custom_name if custom_name != "" else str(MonsterDisplay.find_monster(folder).get("name", folder))
	return "%s%s%s" % [resolved["name_prefix"], base, resolved["name_postfix"]]


## Every name this monster can show up under, in every language it has texts for: the custom name, and the full name with prefix and
## postfix. What a name filter (a "monster is attacked" trigger) is compared with, so it does not matter which language is played.
func all_names() -> Array[String]:
	var languages: Array = custom_name_texts.keys()
	for archetype: MonsterArchetype in [base_archetype] + archetypes:
		if archetype != null:
			languages.append_array(archetype.name_prefix_texts.keys())
			languages.append_array(archetype.name_postfix_texts.keys())
	var names: Array[String] = []
	var wanted: Array = LText.preferred.duplicate()
	for code in [""] + languages:  # "" = as it reads now
		if code != "":
			LText.preferred.assign([code])
		for name in [full_name(), custom_name]:
			if name != "" and not names.has(name):
				names.append(name)
		LText.preferred.assign(wanted)
	return names


## Multi-line readable form of resolve() for the properties dialog's preview,
## with each stat's breakdown ("HP 24 = 18 (Wolf Pack) + 6 (Tough)").
func resolved_summary() -> String:
	var r := resolve()
	var lines: Array[String] = []
	lines.append(tr("%s - level %d") % [full_name(), level])
	if base_archetype == null:
		lines.append("No base template - choose one.")
	lines.append(_breakdown("HP", r["hitpoints"], r["sources"]["hitpoints"]))
	lines.append(_breakdown("Attack", r["attack_power"], r["sources"]["attack_power"]))
	lines.append(_breakdown("Defense", r["defense"], r["sources"]["defense"]))
	lines.append(_breakdown("Speed", r["speed"], r["sources"]["speed"]))
	lines.append((tr("Range %d, reach") if r["attack_reach"] else tr("Range %d")) % r["attack_range"])
	lines.append(tr("Weak: %s") % _names(r["weaknesses"], false))
	lines.append(tr("Resistant: %s") % _names(r["resistances"], false))
	lines.append(tr("Immune: %s") % _names(r["immunities"], false))
	lines.append(tr("Immune to conditions: %s") % _names(r["condition_immunities"], true))
	lines.append(tr("Attack abilities: %s") % _ability_names(r["attack_abilities"]))
	lines.append(tr("Defense abilities: %s") % _ability_names(r["defense_abilities"]))
	var rule_names: Array[String] = []
	for rule: TargetRule in r["target_rules"]:
		rule_names.append(rule.display_name())
	lines.append(tr("Preferred targets: %s") % (", ".join(rule_names) if not rule_names.is_empty() else "-"))
	return "\n".join(lines)


static func _breakdown(label: String, total: int, parts: Array) -> String:
	if parts.is_empty():
		return TranslationServer.translate("%s %d (no table rows)") % [label, total]
	var text := ""
	for i in parts.size():
		var value := int(parts[i][1])
		if i == 0:
			text += "%d (%s)" % [value, parts[i][0]]
		else:
			text += " %s %d (%s)" % ["+" if value >= 0 else "-", absi(value), parts[i][0]]
	return "%s %d = %s" % [label, total, text] if parts.size() > 1 else "%s %d (%s)" % [label, total, parts[0][0]]


static func _ability_names(list: Array) -> String:
	var names: Array[String] = []
	for ability: MonsterAbility in list:
		names.append(ability.ability_name)
	return ", ".join(names) if not names.is_empty() else "-"


static func _names(kinds: Array, is_condition: bool) -> String:
	if kinds.is_empty():
		return "-"
	var names: Array[String] = []
	for kind in kinds:
		names.append(MonsterCondition.display_name(kind) if is_condition else Vulnerability.display_name(kind))
	return ", ".join(names)


static func _merge_tags(into: Array[String], extra: Array[String]) -> void:
	for tag in extra:
		var present := false
		for existing in into:
			present = present or existing.to_lower() == tag.to_lower()
		if not present:
			into.append(tag)


static func _merge_ints(into: Array[int], extra: Array[int]) -> void:
	for value in extra:
		if not into.has(value):
			into.append(value)


static func _merge_abilities(into: Array[MonsterAbility], extra: Array[MonsterAbility]) -> void:
	for ability in extra:
		var present := false
		for existing in into:
			if existing.ability_name == ability.ability_name:
				present = true
				break
		if not present:
			into.append(MonsterAbility.from_dict(ability.to_dict()))


static func _merge_rules(into: Array[TargetRule], extra: Array[TargetRule]) -> void:
	for rule in extra:
		var present := false
		for existing in into:
			if existing.kind == rule.kind and existing.hero_slot == rule.hero_slot:
				present = true
				break
		if not present:
			into.append(TargetRule.from_dict(rule.to_dict()))


## One-line description for lists, e.g. "Rex - HP 20, Lv 1" (generic type
## name when no custom name is set).
func summary() -> String:
	var r := resolve()
	var text := tr("%s - HP %d, Lv %d, Def %d, Atk %d") % [full_name(), r["hitpoints"], level, r["defense"], r["attack_power"]]
	if not conditions.is_empty():
		text += tr(" - only if %d condition(s)") % conditions.size()
	if bot_focus:
		text += " - story bot: kill first"
	return text
