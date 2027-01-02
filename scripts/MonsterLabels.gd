class_name MonsterLabels
extends RefCounted

## The labels (MonsterArchetype.tags) monsters are sorted by: "Undead", "Beast", "Uthuk"... Never instantiated. They are free texts, compared
## ignoring case; KNOWN are the ones always offered, an author can add any other.
##
## Most labels only sort monsters and let an effect pick them (Effect.monster_label). Those in RULES also count in the game's own weapon part
## abilities (data/weapon_part_effects.json: more damage against Uthuk, dragonkind, large enemies...).

const KNOWN: Array[String] = ["Human", "Uthuk", "Dragonkind", "Dragon", "Undead", "Spirit", "Beast", "Fae", "Construct", "Outlaw", "Soldier",
	"Cultist", "Caster", "Flying", "Large"]
const RULES: Array[String] = ["Uthuk", "Dragonkind", "Dragon", "Large"]
## The game's family numbers (monsters.json "type") -> the labels an imported monster gets. Our own reading of the lore: the game data has no
## readable category. Size 2 adds "Large" (MonsterGameImport).
const FAMILY_LABELS := {
	0: ["Human", "Uthuk"],  # berserker
	1: ["Human", "Outlaw"],  # bandit
	2: ["Human", "Cultist"],  # zealot
	3: ["Construct"],  # golem / animus
	4: ["Fae"],
	5: ["Beast"],  # wolf
	6: ["Undead", "Spirit"],  # specter
	7: ["Undead"],  # wight
	8: ["Dragonkind", "Flying"],  # harbinger
	9: ["Dragonkind"],  # centurion
	10: ["Human", "Uthuk", "Caster"],  # blood sister
	11: ["Dragonkind", "Caster"],  # doomcaller
	12: ["Dragon", "Flying"],
	13: ["Dragonkind", "Beast"],  # salamander
	14: ["Undead"],  # vampire
	15: ["Undead"],  # reanimate
	16: ["Human", "Uthuk"],  # viper legionnaire
	17: ["Human", "Soldier"],  # mercenary
}
## Variants that are something more than their family.
const ENEMY_LABELS := {"ENEMY_BLOOD_SISTER_UNDEAD": ["Undead"], "ENEMY_MERCENARY_FALLEN": ["Undead"]}


## Is `label` in `labels`? A "Dragon" is dragonkind too, not the other way around.
static func has(labels: Array[String], label: String) -> bool:
	var wanted := label.strip_edges().to_lower()
	for existing in labels:
		var held := existing.to_lower()
		if held == wanted or (wanted == "dragonkind" and held == "dragon"):
			return true
	return false


## Is exactly this label in `labels` (ignoring case)?
static func lists(labels: Array[String], label: String) -> bool:
	var wanted := label.strip_edges().to_lower()
	return labels.any(func(existing: String) -> bool: return existing.to_lower() == wanted)


## Appends the labels of `extra` that `into` does not list yet.
static func merge(into: Array[String], extra: Array) -> void:
	for label in extra:
		if not lists(into, str(label)):
			into.append(str(label))


static func for_enemy(family: int, enemy_id: String) -> Array[String]:
	var labels: Array[String] = []
	merge(labels, FAMILY_LABELS.get(family, []))
	merge(labels, ENEMY_LABELS.get(enemy_id, []))
	return labels


## The labels an effect of `mission` can pick by: the known ones, then the ones its monsters have besides those.
static func for_mission(mission: MissionData) -> Array[String]:
	var labels: Array[String] = KNOWN.duplicate()
	var own: Array[String] = []
	for template in mission.collect_monster_templates():
		merge(own, template.labels())
	own.sort()
	merge(labels, own)
	return labels


## The labels of the library `overview` (MonsterArchetypeLibrary.overview()): the known ones first, then the author's own, sorted.
static func for_library(overview: Array[Dictionary]) -> Array[String]:
	var labels: Array[String] = KNOWN.duplicate()
	var own: Array[String] = []
	for entry in overview:
		merge(own, entry["labels"])
	own.sort()
	merge(labels, own)
	return labels


## Every label has a read-only whole-number variable that counts the live monsters with it: "Undead" -> undead_on_the_map, next to the
## built-in monsters_on_the_map. Only letters, digits and _ are kept, so a formula can use the name too. "" when nothing is left of the label.
const COUNT_SUFFIX := "_on_the_map"

static func count_name(label: String) -> String:
	var name := ""
	for ch in label.strip_edges().to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			name += ch
		elif name != "" and not name.ends_with("_"):
			name += "_"
	name = name.trim_suffix("_")
	if name == "":
		return ""
	return ("_" if name[0] >= "0" and name[0] <= "9" else "") + name + COUNT_SUFFIX


## {variable name: label} of the counting variables `mission` has: one for every label of for_mission(), or with `in_use` only for the labels
## its own monsters have. A variable the author declared under such a name stays the author's.
static func count_variables(mission: MissionData, in_use: bool = false) -> Dictionary:
	var labels: Array[String] = []
	if in_use:
		for template in mission.collect_monster_templates():
			merge(labels, template.labels())
		labels.sort()
	else:
		labels = for_mission(mission)
	var declared := {}
	for variable in mission.custom_variables:
		declared[variable.name] = true
	var counts := {}
	for label in labels:
		var name := count_name(label)
		if name != "" and not counts.has(name) and not declared.has(name) and not MissionRuntime.BUILTIN_TYPES.has(name):
			counts[name] = label
	return counts


## What a label filter says: fills `option` with "All" , every label some entry has (with how many) and "No label", and keeps `selected`
## ("" = all, NONE = no label). The value of an item is its metadata. Returns the value that is selected now.
const NONE := "@none"

static func fill_filter(option: OptionButton, overview: Array[Dictionary], selected: String) -> String:
	option.clear()
	option.add_item("All labels (%d)" % overview.size())
	option.set_item_metadata(0, "")
	var values: Array[String] = []
	values.append_array(for_library(overview))
	values.append(NONE)
	for value in values:
		var count := 0
		for entry in overview:
			if passes(entry["labels"], value):
				count += 1
		if count == 0:
			continue
		option.add_item("%s (%d)" % ["No label" if value == NONE else value, count])
		option.set_item_metadata(option.item_count - 1, value)
		if value.to_lower() == selected.to_lower():
			option.select(option.item_count - 1)
	return str(option.get_selected_metadata())


static func passes(labels: Array[String], filter: String) -> bool:
	if filter == "":
		return true
	return labels.is_empty() if filter == NONE else has(labels, filter)
