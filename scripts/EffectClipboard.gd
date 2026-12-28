class_name EffectClipboard
extends RefCounted

## The effects copied in an editor (never instantiated): "Copy" on an effect row, "Copy all" / "Paste" under a list (EffectEditor.with_clipboard()).
## It holds its own deep copies, so later edits of the original change nothing here, and every paste makes new ones. Shared by all the editor
## windows; emptied when another mission or campaign is opened.

const PASTE_GROUP := &"effect_paste_buttons"

static var _effects: Array[Effect] = []


static func copy(effects: Array[Effect]) -> void:
	_effects = _copies(effects)


static func is_empty() -> bool:
	return _effects.is_empty()


static func size() -> int:
	return _effects.size()


## New copies of the copied effects for a list where only `allowed` types can be used (empty = all), Monster Escapes only when `escapes`, and
## "Self" only when `has_self` (else that target is left empty, so the author picks one).
static func paste(allowed: Array[int], escapes: bool, has_self: bool) -> Array[Effect]:
	var result: Array[Effect] = []
	for effect in _copies(_effects):
		if not allowed.is_empty() and not allowed.has(effect.type) or effect.type == Effect.Type.MONSTER_ESCAPES and not escapes:
			continue
		if not has_self:
			_drop_self(effect)
		result.append(effect)
	return result


## Another mission or campaign was opened: copies stay inside the one they were made in (their ids mean other pieces elsewhere).
static func clear() -> void:
	_effects = []


static func _copies(effects: Array[Effect]) -> Array[Effect]:
	var result: Array[Effect] = []
	for effect in effects:
		result.append(effect.duplicate(true))
	return result


static func _drop_self(effect: Effect) -> void:
	if effect.target_object_id == Effect.SELF_ID:
		effect.target_object_id = ""
	var own: Variant = effect.ally.defeat_effects if effect.ally != null else null  # "Self" there is the ally, wherever the effect is
	for list in effect.nested_lists():
		if not is_same(list, effect.ally_defeat_effects) and (own == null or not is_same(list, own)):
			for nested: Effect in list:
				_drop_self(nested)

