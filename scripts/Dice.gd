class_name Dice
extends RefCounted

## The game's three dice (faces given by the author, 2026-12-05). A face is [successes, surges, advantages]. The rules (from the game's own
## glossary): a test = two black dice + the stat's success modifier; a hero's attack = the die next to the attack icon on the hero card; a
## defense = the die next to the defense icon, each success cancels 1 damage, armor adds automatic successes; an advantage can be turned into
## a success by placing a fatigue token. The app itself never rolls - the table does; this is for the story bot and the editors' odds.
## Never instantiated.

enum Kind { BLACK, BLUE, ORANGE }

const FACES := {
	Kind.BLACK: [[2, 0, 0], [2, 0, 0], [3, 0, 0], [3, 0, 0], [2, 0, 2], [1, 1, 0]],
	Kind.BLUE: [[0, 1, 0], [0, 1, 0], [0, 1, 0], [0, 1, 0], [1, 1, 0], [1, 1, 0], [1, 1, 0], [1, 1, 0],
		[1, 0, 1], [1, 0, 1], [1, 0, 1], [0, 1, 1]],
	Kind.ORANGE: [[2, 0, 0], [2, 0, 0], [1, 1, 0], [1, 1, 0], [1, 0, 2], [1, 0, 2], [0, 0, 2], [1, 1, 1]],
}

## A test: two black dice.
const TEST_POOL: Array[int] = [Kind.BLACK, Kind.BLACK]


## The colour as the players read it.
static func colour(kind: int) -> String:
	match kind:
		Kind.BLACK:
			return TranslationServer.translate("Black")
		Kind.BLUE:
			return TranslationServer.translate("Blue")
		Kind.ORANGE:
			return TranslationServer.translate("Orange")
	return "?"


static func label(kind: int) -> String:
	match kind:
		Kind.BLACK:
			return "Black (d6)"
		Kind.BLUE:
			return "Blue (d12)"
		Kind.ORANGE:
			return "Orange (d8)"
	return "?"


## Rolls the dice: {success, surge, advantage}.
static func roll(pool: Array, rng: RandomNumberGenerator) -> Dictionary:
	var total := {"success": 0, "surge": 0, "advantage": 0}
	for kind in pool:
		var faces: Array = FACES[int(kind)]
		var face: Array = faces[rng.randi() % faces.size()]
		total["success"] += int(face[0])
		total["surge"] += int(face[1])
		total["advantage"] += int(face[2])
	return total


## Successes of a roll as the table would count them: `modifier` added (a stat's success modifier, armor), advantages turned into successes
## when `use_advantage` (one fatigue token each), never below 0.
static func successes(result: Dictionary, modifier: int = 0, use_advantage: bool = true) -> int:
	return maxi(int(result["success"]) + (int(result["advantage"]) if use_advantage else 0) + modifier, 0)


## The exact chances of every number of successes: {successes: chance}.
static func distribution(pool: Array, modifier: int = 0, use_advantage: bool = true) -> Dictionary:
	var chances := {0: 1.0}
	for kind in pool:
		var faces: Array = FACES[int(kind)]
		var next := {}
		for value in chances:
			for face in faces:
				var total: int = int(value) + int(face[0]) + (int(face[2]) if use_advantage else 0)
				next[total] = float(next.get(total, 0.0)) + float(chances[value]) / faces.size()
		chances = next
	if modifier == 0:
		return chances
	var shifted := {}
	for value in chances:
		var total := maxi(int(value) + modifier, 0)
		shifted[total] = float(shifted.get(total, 0.0)) + float(chances[value])
	return shifted


## The chance to roll at least `needed` successes.
static func chance_at_least(pool: Array, needed: int, modifier: int = 0, use_advantage: bool = true) -> float:
	var chance := 0.0
	var chances := distribution(pool, modifier, use_advantage)
	for value in chances:
		if int(value) >= needed:
			chance += float(chances[value])
	return chance


static func average(pool: Array, modifier: int = 0, use_advantage: bool = true) -> float:
	var total := 0.0
	var chances := distribution(pool, modifier, use_advantage)
	for value in chances:
		total += int(value) * float(chances[value])
	return total


## How many rolls it takes on average to add up to `needed` successes (a test repeated toward a total). -1 when a roll can give 0 and nothing
## else (it never gets there).
static func average_rolls(pool: Array, needed: int, modifier: int = 0, use_advantage: bool = true) -> float:
	if needed <= 0:
		return 0.0
	var chances := distribution(pool, modifier, use_advantage)
	var nothing := float(chances.get(0, 0.0))
	if nothing >= 0.999999:
		return -1.0
	var expected: Array[float] = [0.0]  # expected[n] = rolls still needed when n successes are missing
	for missing in range(1, needed + 1):
		var sum := 1.0
		for value in chances:
			var left := missing - int(value)
			if int(value) > 0 and left > 0:
				sum += float(chances[value]) * expected[left]
		expected.append(sum / (1.0 - nothing))
	return expected[needed]
