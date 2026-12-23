class_name HealthTrigger
extends Resource

## One entry of a monster's "When its health drops" list (MonsterTemplate.health_triggers): when its health is BELOW `below` (a percentage of
## its full health, or hitpoints) and `conditions` hold, `effects` run - once, or again each time it healed back up in between (`repeats`).
## Looked at whenever the monster loses health; an entry whose conditions do not hold then is not used up. Several entries can answer the same
## hit, in list order, each checking its conditions again right before it runs - so an earlier one can rule out a later one. In the effects
## Effect.SELF_ID means the monster (Remove Object, the "which monsters" filters) or the place where it stands (Add Ally).
@export var below: int = 50
@export var percent: bool = true
@export var conditions: Array[Condition] = []  ## implicit AND, empty = always
## One big hit cannot skip it: until it has run (and while its conditions hold) the monster keeps at least 1 hitpoint.
@export var survives: bool = true
@export var repeats: bool = false
@export var effects: Array[Effect] = []

# ---- on a monster in play (RuntimeMonster.health_triggers holds copies)
@export var done: bool = false
var pending: bool = false  ## its effects are about to run


## The hitpoints it has to drop below, for a monster with `max_hitpoints`.
func threshold(max_hitpoints: int) -> float:
	return max_hitpoints * below / 100.0 if percent else float(below)


## "below 50%, 2 conditions"
func label() -> String:
	var text := "below %d%s" % [below, "%" if percent else " hitpoints"]
	if not conditions.is_empty():
		text += ", %d condition%s" % [conditions.size(), "" if conditions.size() == 1 else "s"]
	return text
