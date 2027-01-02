class_name MissionJson
extends RefCounted

## Mission logic (effects, conditions, actions, triggers...) as plain JSON data and back, for the mission assistant (MissionWiring / MissionAgent).
## It works on the exported fields of the data classes themselves, with the same names and numbers as the guide (data/agent/mission_agent.md), so
## a new field needs no code here. Never instantiated.
##
## Existing effects, monsters and prop actions carry a handle ("e4" / "m2" / "a3", their place in the mission): the
## assistant gives the handle back to keep one as it is, because pictures, encounters, allies and template contents are only summarised.

## Never shown and never accepted: bookkeeping, and what has its own window in the editor.
const SKIP: Array[String] = ["already_used", "already_fired", "already_achieved", "done", "macros", "editor_position", "children", "optional_objectives", "parent_id",
	"encounter_title_texts", "encounter_picture", "encounter_steps", "encounter_next_step", "ally", "ally_own_defeat", "ally_defeat_effects",
	"overlord_card_type", "overlord_add", "overlord_remove", "base_archetype", "archetypes"]
const SHORT_TEXT := 200  ## longer texts are cut when they are shown to the assistant
## Effect types the assistant may not make (it may keep existing ones): they need pictures or windows of their own.
const EDITOR_ONLY: Array[int] = [Effect.Type.ENCOUNTER, Effect.Type.OVERLORD_CARDS, Effect.Type.OVERLORD_PLAY, Effect.Type.OVERLORD_NEW_HAND,
	Effect.Type.ADD_ALLY, Effect.Type.CHANGE_ALLY, Effect.Type.REMOVE_ALLY]


## The handles of a mission: {handle: resource} and {instance id: handle}. Two copies of the same mission give the same handles.
static func handles(mission: MissionData) -> Dictionary:
	var by_handle := {}
	var by_instance := {}
	var effects := mission.all_effects()
	for index in effects.size():
		by_handle["e%d" % (index + 1)] = effects[index]
		by_instance[effects[index].get_instance_id()] = "e%d" % (index + 1)
	var monsters := mission.collect_monster_templates()
	for index in monsters.size():
		by_handle["m%d" % (index + 1)] = monsters[index]
		by_instance[monsters[index].get_instance_id()] = "m%d" % (index + 1)
	var count := 0
	for prop in mission.interactables:
		for action in prop.actions:
			count += 1
			by_handle["a%d" % count] = action  # action ids are not always unique in missions made by hand
			by_instance[action.get_instance_id()] = "a%d" % count
	return {"objects": by_handle, "names": by_instance}


# ---------------------------------------------------------------- to JSON

## `resource` as a dictionary of the fields that differ from their default. `names` = handles()["names"].
static func describe(resource: Resource, names: Dictionary) -> Dictionary:
	var out := {}
	if names.has(resource.get_instance_id()):
		out["ref"] = names[resource.get_instance_id()]
	var fresh: Resource = (resource.get_script() as Script).new()
	if resource is Effect:
		out["type"] = (resource as Effect).type
		_describe_special_effect(resource as Effect, out)
	if resource is MonsterTemplate:
		var monster := resource as MonsterTemplate
		out["template"] = monster.base_archetype.template_name if monster.base_archetype != null else ""
		out["folder"] = monster.folder
		if not monster.archetypes.is_empty():
			out["additive_templates"] = monster.archetypes.map(func(extra: MonsterArchetype) -> String: return extra.template_name)
	for property in _fields(resource):
		var key: String = property["name"]
		if out.has(key):
			continue
		var value: Variant = resource.get(key)
		var always: bool = resource is Condition or (key == "value" and resource is Effect and (resource as Effect).type == Effect.Type.SET_VARIABLE)
		if not always and _same(value, fresh.get(key)):
			continue
		out[key] = _to_json(value, names, key)
	return out


static func describe_all(list: Array, names: Dictionary) -> Array:
	return list.map(func(item: Resource) -> Dictionary: return describe(item, names))


static func _describe_special_effect(effect: Effect, out: Dictionary) -> void:
	if effect.type == Effect.Type.ENCOUNTER:
		out["summary"] = "encounter \"%s\", %d steps (made in the editor)" % [effect.encounter_title, effect.encounter_steps.size()]
		var inner: Array = []  # what its answers do, so it is clear what is already wired
		for step in effect.encounter_steps:
			for answer in step.answers:
				for nested in answer.effects:
					inner.append("%s%s" % [Effect.Type.keys()[nested.type], " " + nested.variable_name if nested.variable_name != "" else ""])
		if not inner.is_empty():
			out["its_answers_do"] = inner
	elif EDITOR_ONLY.has(effect.type):
		out["summary"] = "%s (made in the editor)" % Effect.Type.keys()[effect.type]


static func _to_json(value: Variant, names: Dictionary, key: String) -> Variant:
	if value is Resource:
		return describe(value, names)
	if value is Array:
		return (value as Array).map(func(item: Variant) -> Variant: return _to_json(item, names, ""))
	if value is Dictionary:
		if key.ends_with("_texts"):
			var texts: Dictionary = value  # only the language the author works in: a mission in three languages would be three times as long
			return _shortened(str(texts.get(LText.write_language(), LText.pick(texts))))
		return value
	if value is Vector3i:
		return [value.x, value.y, value.z]
	return value


static func _shortened(text: String) -> String:
	return text if text.length() <= SHORT_TEXT else text.left(SHORT_TEXT) + "…"


static func _same(a: Variant, b: Variant) -> bool:
	return typeof(a) == typeof(b) and a == b


# ---------------------------------------------------------------- from JSON

## What a conversion needs and finds: `objects` = handles()["objects"] of the mission that is changed, `language` = where plain texts go,
## `errors` = what was wrong, with the place ("changes[2].data.effects[0].type").
class Context:
	extends RefCounted
	var objects: Dictionary = {}
	var language: String = "en"
	var errors: Array[String] = []

	func fail(place: String, what: String) -> void:
		errors.append("%s: %s" % [place, what])


## A new object of the data class `type_script` from `data`. Problems go to `context.errors`; the object is returned in any case.
static func create(type_script: Script, data: Variant, context: Context, place: String) -> Resource:
	var created: Resource = type_script.new()
	if typeof(data) != TYPE_DICTIONARY:
		context.fail(place, "expected a JSON object")
		return created
	var fields: Dictionary = (data as Dictionary).duplicate()
	if fields.has("ref"):
		var handle := str(fields["ref"])
		var existing: Resource = context.objects.get(handle, null)
		if existing == null or existing.get_script() != type_script:
			context.fail(place, "there is no such ref \"%s\" for this place" % handle)
			return created
		created = existing.duplicate(true)  # its own copy, so an effect can also be copied to a second place
		for shown_only in ["ref", "summary", "its_answers_do", "additive_templates"]:
			fields.erase(shown_only)
	elif created is Effect and not fields.has("type"):
		context.fail(place, "an effect needs a \"type\"")
	elif created is Condition and not fields.has("value"):
		context.fail(place, "a condition needs a \"value\"")
	elif created is MonsterTemplate and not (fields.has("template") and fields.has("folder")):
		context.fail(place, "a monster needs a \"template\" and a \"folder\"")
	fill(created, fields, context, place)
	return created


## Sets the fields in `data` on `target`.
static func fill(target: Resource, data: Dictionary, context: Context, place: String) -> void:
	var fields := {}
	for property in _fields(target):
		fields[property["name"]] = property
	for key: String in data:
		var at := "%s.%s" % [place, key]
		if target is MonsterTemplate and key == "template":
			_set_template(target as MonsterTemplate, str(data[key]), context, at)
			continue
		if not fields.has(key):
			context.fail(at, "unknown field. Known: %s" % ", ".join(fields.keys()))
			continue
		_set_field(target, fields[key], data[key], context, at)
	if target is Effect and EDITOR_ONLY.has((target as Effect).type) and data.has("type"):
		context.fail(place, "this kind of effect is made in the editor's own windows; tell the author where to add it")
	if target is MonsterTemplate and MonsterDisplay.find_monster((target as MonsterTemplate).folder).is_empty():
		context.fail(place + ".folder", "there is no figure \"%s\"" % (target as MonsterTemplate).folder)


static func _set_template(monster: MonsterTemplate, name: String, context: Context, place: String) -> void:
	if monster.base_archetype != null and monster.base_archetype.template_name == name:
		return
	var key := MonsterArchetypeLibrary.key_for(name)
	for known in MonsterArchetypeLibrary.names():
		if known.to_lower() == key.to_lower():
			var found := MonsterArchetypeLibrary.load_template(known)
			if found != null and found.kind == MonsterArchetype.Kind.BASE:
				monster.base_archetype = found
				return
	context.fail(place, "there is no base monster template \"%s\" in the library" % name)


static func _set_field(target: Resource, property: Dictionary, value: Variant, context: Context, place: String) -> void:
	var key: String = property["name"]
	match int(property["type"]):
		TYPE_NIL:  # a Variant: the value of a condition, an effect or a variable
			if typeof(value) in [TYPE_BOOL, TYPE_STRING]:
				target.set(key, value)
			elif typeof(value) in [TYPE_FLOAT, TYPE_INT]:
				target.set(key, int(value) if float(value) == floorf(float(value)) else float(value))
			else:
				context.fail(place, "expected true / false, a number or a text")
		TYPE_BOOL:
			if typeof(value) == TYPE_BOOL:
				target.set(key, value)
			else:
				context.fail(place, "expected true or false")
		TYPE_INT:
			if not _is_whole(value):
				context.fail(place, "expected a whole number")
			elif property["hint"] == PROPERTY_HINT_ENUM and not _enum_values(str(property["hint_string"])).has(int(value)):
				context.fail(place, "%d is not one of: %s" % [int(value), str(property["hint_string"])])
			else:
				target.set(key, int(value))
		TYPE_FLOAT:
			if typeof(value) in [TYPE_FLOAT, TYPE_INT]:
				target.set(key, float(value))
			else:
				context.fail(place, "expected a number")
		TYPE_STRING:
			if typeof(value) == TYPE_STRING:
				target.set(key, value)
			elif _is_whole(value):
				target.set(key, str(int(value)))  # a count formula given as a number
			else:
				context.fail(place, "expected a text")
		TYPE_VECTOR3I:
			if _is_vector(value):
				target.set(key, Vector3i(int(value[0]), int(value[1]), int(value[2])))
			else:
				context.fail(place, "expected three whole numbers, [x, level, z]")
		TYPE_DICTIONARY:
			_set_dictionary(target, key, value, context, place)
		TYPE_ARRAY:
			_set_array(target, key, value, context, place)
		_:
			context.fail(place, "this field cannot be set here")


static func _set_dictionary(target: Resource, key: String, value: Variant, context: Context, place: String) -> void:
	if key.ends_with("_texts"):
		if typeof(value) == TYPE_STRING:
			var texts: Dictionary = (target.get(key) as Dictionary).duplicate()
			texts[context.language] = value
			target.set(key, texts)
		elif typeof(value) == TYPE_DICTIONARY and (value as Dictionary).values().all(func(text: Variant) -> bool: return typeof(text) == TYPE_STRING) \
				and (value as Dictionary).keys().all(func(code: Variant) -> bool: return CampaignInfo.LANGUAGES.any(func(language: Dictionary) -> bool: return language["code"] == code)):
			var merged: Dictionary = (target.get(key) as Dictionary).duplicate()
			merged.merge(value, true)
			target.set(key, merged)
		else:
			context.fail(place, "expected a text, or texts per language code")
		return
	if key == "loot_materials" and typeof(value) == TYPE_DICTIONARY:
		var loot := {}
		for material: String in value:
			if not (material == LootMaterials.GOLD or LootMaterials.COMMON.has(material) or LootMaterials.ESSENCES.has(material)):
				context.fail(place, "there is no material \"%s\"" % material)
			elif not _is_whole(value[material]) or int(value[material]) < 1:
				context.fail(place, "\"%s\" needs a whole number of at least 1" % material)
			else:
				loot[material] = int(value[material])
		target.set(key, loot)
		return
	context.fail(place, "this field cannot be set here")


static func _set_array(target: Resource, key: String, value: Variant, context: Context, place: String) -> void:
	if typeof(value) != TYPE_ARRAY:
		context.fail(place, "expected a list")
		return
	var list: Array = (target.get(key) as Array).duplicate()  # keeps the element type
	list.clear()
	var script: Variant = list.get_typed_script()
	for index in (value as Array).size():
		var item: Variant = value[index]
		var at := "%s[%d]" % [place, index]
		if script != null:
			list.append(create(script, item, context, at))
		elif list.get_typed_builtin() == TYPE_STRING and typeof(item) == TYPE_STRING:
			list.append(item)
		elif list.get_typed_builtin() == TYPE_INT and _is_whole(item):
			list.append(int(item))
		elif list.get_typed_builtin() == TYPE_VECTOR3I and _is_vector(item):
			list.append(Vector3i(int(item[0]), int(item[1]), int(item[2])))
		else:
			context.fail(at, "wrong kind of value")
	target.set(key, list)


## The saved fields of a data object the assistant deals with (property info as get_property_list() gives it).
static func _fields(resource: Resource) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for property in resource.get_property_list():
		var usage: int = property["usage"]
		if usage & PROPERTY_USAGE_SCRIPT_VARIABLE and usage & PROPERTY_USAGE_STORAGE and not SKIP.has(property["name"]) and property["name"] != "id":
			found.append(property)
	return found


## "Set Variable:0,Show Stage:1" -> [0, 1]
static func _enum_values(hint: String) -> Array[int]:
	var values: Array[int] = []
	var next := 0
	for part in hint.split(","):
		var pieces := part.split(":")
		if pieces.size() > 1:
			next = int(pieces[1])
		values.append(next)
		next += 1
	return values


static func _is_whole(value: Variant) -> bool:
	return typeof(value) == TYPE_INT or (typeof(value) == TYPE_FLOAT and is_finite(value) and value == floorf(value))


static func _is_vector(value: Variant) -> bool:
	return typeof(value) == TYPE_ARRAY and (value as Array).size() == 3 and (value as Array).all(_is_whole)
