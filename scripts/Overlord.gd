class_name Overlord
extends RefCounted

## THE OVERLORD (optional, off by default, chosen on the embark screen): somebody plays against the heroes with a hand of cards, while the
## app keeps running the monsters. Who: a PLAYER on their own phone (OverlordServer, so nobody at the table sees the choice) or the APP
## (`play_for_app()`; the mission's author can then play a hero and still be surprised).
##
## The rules: before the heroes move the overlord plays ONE card face down (or none). The table only hears that a card was played; it is
## turned over at its own moment of the round (`Moment`). A played card is gone until REGROUP, which takes every played card back and is
## itself the card of that round - the heroes' quiet round. It needs REGROUP_AFTER played cards. When Regroup is the LAST card in the hand
## the overlord may play another card at once: the bonus for good timing.
##
## This class holds the hand and carries the cards out on a MissionRuntime; it knows no screen, so the story bot plays with it too.

enum Mode { OFF, PLAYER, APP }
enum Moment { NOW, PLAYER_END, MONSTER_START }

const REGROUP := "regroup"
const REGROUP_AFTER := 3
const BLOODLUST_DAMAGE := 1
const MARCH_SPEED := 2
const MEND_PERCENT := 25
const TRIPWIRE_SUCCESSES := 3
const TRIPWIRE_DAMAGE := 3

## card id -> when it is turned over and what the overlord has to choose with it ("" / "hero" / "monsters" = a monster type / "spawn").
const CARDS := {
	"bloodlust": {"moment": Moment.MONSTER_START, "target": ""},
	"forced_march": {"moment": Moment.MONSTER_START, "target": "monsters"},
	"marked": {"moment": Moment.MONSTER_START, "target": "hero"},
	"reinforcements": {"moment": Moment.PLAYER_END, "target": "spawn"},
	"dark_mending": {"moment": Moment.PLAYER_END, "target": ""},
	"tripwire": {"moment": Moment.PLAYER_END, "target": "hero"},
	"creeping_dread": {"moment": Moment.NOW, "target": ""},
	REGROUP: {"moment": Moment.NOW, "target": ""},
}

## The overlord's turn is over: a card was chosen, or none.
signal turn_over

var mode: int = Mode.OFF
## The cards in this game now; every one of them is in the hand, played, or face down. It can change during a mission (`add_card()` /
## `remove_card()`): a leader who joins the fight can bring cards along and take them with it.
var deck: Array[String] = []
var hand: Array[String] = []
var played: Array[String] = []  ## turned over, waiting for Regroup
var face_down := ""             ## this round's card, not turned over yet
var target := ""                ## what was chosen with it
var turn_open := false
var regrouped := false          ## Regroup was played this turn
var runtime: MissionRuntime
var roster: Array[int] = []
var rng := RandomNumberGenerator.new()
var _marked: Array[Dictionary] = []  ## Marked for Death: {monster, rule before it}, put back at the end of the round


func _init(p_mode: int, p_runtime: MissionRuntime, p_roster: Array[int]) -> void:
	mode = p_mode
	runtime = p_runtime
	roster = p_roster
	deck.assign(CARDS.keys())
	hand.assign(deck)
	rng.randomize()


## A card joins the deck (into the hand) / leaves it wherever it is; a card lying face down is still turned over.
func add_card(id: String) -> void:
	if CARDS.has(id) and not deck.has(id):
		deck.append(id)
		hand.append(id)


func remove_card(id: String) -> void:
	deck.erase(id)
	hand.erase(id)
	played.erase(id)


# ---------------------------------------------------------------- the texts

static func card_name(id: String) -> String:
	match id:
		"bloodlust": return TranslationServer.translate("Bloodlust")
		"forced_march": return TranslationServer.translate("Forced March")
		"marked": return TranslationServer.translate("Marked for Death")
		"reinforcements": return TranslationServer.translate("Reinforcements")
		"dark_mending": return TranslationServer.translate("Dark Mending")
		"tripwire": return TranslationServer.translate("Tripwire")
		"creeping_dread": return TranslationServer.translate("Creeping Dread")
		REGROUP: return TranslationServer.translate("Regroup")
	return id


static func card_text(id: String) -> String:
	match id:
		"bloodlust": return TranslationServer.translate("Every monster deals %d extra damage this round.") % BLOODLUST_DAMAGE
		"forced_march": return TranslationServer.translate("All monsters of one type have %d extra speed this round.") % MARCH_SPEED
		"marked": return TranslationServer.translate("This round every monster goes for one hero, if it can.")
		"reinforcements": return TranslationServer.translate("One more monster arrives at a spawn area the heroes have already found.")
		"dark_mending": return TranslationServer.translate("Every wounded monster recovers %d%% of its health.") % MEND_PERCENT
		"tripwire": return TranslationServer.translate("One hero must pass an Agility test or suffer %d damage.") % TRIPWIRE_DAMAGE
		"creeping_dread": return TranslationServer.translate("Every hero places 1 fatigue.")
		REGROUP: return TranslationServer.translate("Take all your played cards back. If this is the last card in your hand, you may play another card at once.")
	return ""


static func moment_text(id: String) -> String:
	match int(CARDS[id]["moment"]):
		Moment.PLAYER_END: return TranslationServer.translate("Turned over when the heroes are done")
		Moment.MONSTER_START: return TranslationServer.translate("Turned over when the monsters start")
	return TranslationServer.translate("Turned over at once")


# ---------------------------------------------------------------- choosing a card

func begin_turn() -> void:
	turn_open = true
	regrouped = false


## Why this card cannot be played now ("" = it can).
func problem(id: String) -> String:
	if not hand.has(id):
		return TranslationServer.translate("Already played")
	if id == REGROUP and played.size() < REGROUP_AFTER:
		return TranslationServer.translate("Play at least %d cards first") % REGROUP_AFTER
	if str(CARDS[id]["target"]) != "" and targets(id).is_empty():
		return TranslationServer.translate("Nothing to choose right now")
	return ""


## What can be chosen with this card: [{id, label}].
func targets(id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	match str(CARDS[id]["target"]):
		"hero":
			for slot in roster:
				result.append({"id": str(slot), "label": HeroCatalog.slot_name(slot)})
		"monsters":
			var seen := {}
			for monster in runtime.monsters:
				if not seen.has(monster.folder):
					seen[monster.folder] = true
					result.append({"id": monster.folder, "label": _type_name(monster.folder)})
		"spawn":
			for index in runtime.mission.monster_spawns.size():
				var spawn := runtime.mission.monster_spawns[index]
				if _is_found(spawn) and not runtime.pick_random_monsters(_reinforcement(spawn.id)).is_empty():
					var label := spawn.reference_name if spawn.reference_name != "" else TranslationServer.translate("Spawn area %d") % (index + 1)
					result.append({"id": spawn.id, "label": label})
	return result


## Plays a card face down; false (nothing happens) when it is not allowed.
func play(id: String, chosen_target: String = "") -> bool:
	if not turn_open or not CARDS.has(id) or problem(id) != "":
		return false
	if str(CARDS[id]["target"]) != "" and not targets(id).any(func(option: Dictionary) -> bool: return option["id"] == chosen_target):
		return false
	if id == REGROUP:
		var last := hand.size() == 1
		hand.assign(deck)
		played.clear()
		regrouped = true
		if not last:
			_close_turn()
		return true
	hand.erase(id)
	face_down = id
	target = chosen_target
	_close_turn()
	return true


## No (further) card this round.
func pass_turn() -> void:
	if turn_open:
		_close_turn()


func _close_turn() -> void:
	turn_open = false
	turn_over.emit()


## The app's own choice: a random card that does something now; Regroup when nothing useful is left (so usually as the last card, with the
## bonus), and now and then earlier so the heroes cannot count on it.
func play_for_app() -> void:
	for attempt in 2:  # a Regroup played as the last card leaves the turn open for a second one
		if not turn_open:
			return
		var useful: Array[String] = []
		for id in hand:
			if id != REGROUP and problem(id) == "" and _is_useful(id):
				useful.append(id)
		var can_regroup := problem(REGROUP) == ""
		if can_regroup and (useful.is_empty() or (hand.size() <= 3 and rng.randf() < 0.25)):
			play(REGROUP)
		elif useful.is_empty():
			pass_turn()
		else:
			var id: String = useful[rng.randi() % useful.size()]
			var options := targets(id)
			play(id, "" if options.is_empty() else str(options[rng.randi() % options.size()]["id"]))
	pass_turn()


func _is_useful(id: String) -> bool:
	match id:
		"bloodlust", "marked":
			return runtime.monsters.any(func(monster: RuntimeMonster) -> bool: return not monster.unaware)
		"dark_mending":
			return runtime.monsters.any(func(monster: RuntimeMonster) -> bool: return monster.hitpoints < monster.max_hitpoints)
	return true


# ---------------------------------------------------------------- turning a card over

## Turns this round's card over when `moment` is its moment, tells the table and carries it out (monsters that arrive are queued on the
## runtime like any spawn effect). Returns the damage the heroes suffer, {slot: damage}: the table takes it, the story bot has to count it.
func resolve(moment: int) -> Dictionary:
	if face_down == "" or int(CARDS[face_down]["moment"]) != moment:
		return {}
	var id := face_down
	var chosen := target
	face_down = ""
	target = ""
	if deck.has(id):
		played.append(id)
	var damage := {}
	var lines: Array[Callable] = []  # what happened, built once per log language (LogText)
	var arrival: Effect = null
	var tested := -1
	match id:
		"bloodlust":
			for monster in runtime.monsters:
				monster.damage_round_bonus += BLOODLUST_DAMAGE
		"forced_march":
			lines.append(func() -> String: return TranslationServer.translate("Monsters: %s") % _type_name(chosen))
			for monster in runtime.monsters:
				if monster.folder == chosen:
					monster.speed_round_bonus += MARCH_SPEED
		"marked":
			lines.append(func() -> String: return TranslationServer.translate("Hero: %s") % HeroCatalog.slot_name(int(chosen)))
			for monster in runtime.monsters:
				_marked.append({"monster": monster, "rule": monster.forced_target_rule})
				var rule := TargetRule.new()
				rule.kind = TargetRule.Kind.FIXED_HERO
				rule.hero_slot = int(chosen)
				monster.forced_target_rule = rule
		"dark_mending":
			for monster in runtime.monsters:
				var healed := runtime.heal_monster(monster, ceili(monster.max_hitpoints * MEND_PERCENT / 100.0))
				if healed > 0:
					var who := monster.display_name()
					var chip := monster.chip
					var now := monster.hitpoints
					lines.append(func() -> String: return TranslationServer.translate("%s recovers %d hitpoints (now %d).") % [
						TranslationServer.translate("%s (%s chip)") % [who, MonsterChip.display_name(chip)], healed, now])
			if lines.is_empty():
				lines.append(func() -> String: return TranslationServer.translate("No monster is wounded: nothing happens."))
		"reinforcements":
			arrival = _reinforcement(chosen)
			if runtime.pick_random_monsters(arrival).is_empty():
				arrival = null
				lines.append(func() -> String: return TranslationServer.translate("No monster can come: nothing happens."))
		"tripwire":
			tested = int(chosen)
			lines.append(func() -> String: return TranslationServer.translate("Hero: %s") % HeroCatalog.slot_name(tested))
	runtime.monsters_changed.emit()
	await _tell(func() -> String:
		var text: String = TranslationServer.translate("The overlord turns over a card: %s") % card_name(id) + "\n\n" + card_text(id)
		for line in lines:
			text += "\n" + str(line.call())
		return text)
	if arrival != null:
		await runtime.apply_effect(arrival)
	if tested >= 0:
		var test := Effect.new()
		test.type = Effect.Type.RUN_TEST
		test.test_attribute = PlayerAttribute.Attribute.AGILITY
		runtime.last_test_successes = -1
		await runtime.apply_effect(test, HeroCatalog.slot_name(tested))
		var successes := runtime.last_test_successes
		if successes >= 0:  # (a cancelled test does nothing)
			var passed := successes >= TRIPWIRE_SUCCESSES
			if not passed:
				damage[tested] = TRIPWIRE_DAMAGE
			await _tell(func() -> String:
				var who := HeroCatalog.slot_name(tested)
				return TranslationServer.translate("%s jumps clear of the tripwire.") % who if passed \
					else TranslationServer.translate("%s is caught by the tripwire and suffers %d damage.") % [who, TRIPWIRE_DAMAGE])
	return damage


## Tells the table that the overlord regrouped (after a turn in which it did).
func tell_regroup() -> void:
	if not regrouped:
		return
	regrouped = false
	var again := face_down != ""
	await _tell(func() -> String:
		var text: String = TranslationServer.translate("The overlord regroups and takes all played cards back.")
		return text + "\n" + (TranslationServer.translate("It was the last card, so another card is played at once!") if again else TranslationServer.translate("No other card this round.")))


## After the monsters acted: what lasted one round and is not one of the runtime's own round bonuses.
func end_round() -> void:
	for entry in _marked:
		(entry["monster"] as RuntimeMonster).forced_target_rule = entry["rule"]
	_marked.clear()


func _tell(text: Callable) -> void:
	if runtime.dialog != null:
		await runtime.dialog.ask_ok(text, true, false, "Overlord")


# ---------------------------------------------------------------- helpers

static func _type_name(folder: String) -> String:
	return str(MonsterDisplay.find_monster(folder).get("name", folder))


## A spawn area the heroes know about: shown, and lying on floor that is on the table (else the card would give away a hidden room).
func _is_found(spawn: MonsterSpawn) -> bool:
	var mission := runtime.mission
	if spawn.cells.is_empty() or not mission.is_effectively_visible(spawn):
		return false
	return MissionSight.build(mission)["squares"].has(Vector3i(spawn.cells[0].x - 1, spawn.cells[0].y, spawn.cells[0].z - 1))


## One random monster at a spawn area, out of the ordinary monsters this mission uses: nothing large and nothing the story reacts to when it is
## defeated. A name usually means somebody in particular, so unnamed monsters come first; when the mission names them all, the lowest-level
## ones come as plain monsters without the name.
func _reinforcement(spawn_id: String) -> Effect:
	var effect := Effect.new()
	effect.type = Effect.Type.SPAWN_RANDOM_MONSTERS
	effect.target_object_id = spawn_id
	effect.random_spawn_count = "1"
	var named: Array[MonsterTemplate] = []
	for template in runtime.mission.collect_monster_templates():
		if not template.defeat_effects.is_empty() or template.bot_focus \
				or float(MonsterDisplay.find_monster(template.folder).get("size_units", 1.0)) >= 2.0:
			continue
		if template.custom_name == "":
			effect.spawn_monsters.append(template)
		else:
			named.append(template)
	if effect.spawn_monsters.is_empty() and not named.is_empty():
		var lowest: int = named.map(func(template: MonsterTemplate) -> int: return template.level).min()
		for template in named:
			if template.level == lowest:
				var plain := template.duplicate() as MonsterTemplate
				plain.custom_name_texts = {}
				effect.spawn_monsters.append(plain)
	return effect


# ---------------------------------------------------------------- saving

func to_dict() -> Dictionary:
	return {"mode": mode, "deck": deck.duplicate(), "hand": hand.duplicate(), "played": played.duplicate(), "face_down": face_down, "target": target}


func load_dict(data: Dictionary) -> void:
	var known := func(id: Variant) -> bool: return CARDS.has(str(id))
	mode = int(data.get("mode", mode))
	deck.assign((data.get("deck", CARDS.keys()) as Array).filter(known))
	hand.assign((data.get("hand", deck) as Array).filter(known))
	played.assign((data.get("played", []) as Array).filter(known))
	face_down = str(data.get("face_down", ""))
	if not CARDS.has(face_down):
		face_down = ""
	target = str(data.get("target", ""))
