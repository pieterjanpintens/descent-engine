class_name Overlord
extends RefCounted

## THE OVERLORD (optional, off by default, chosen on the embark screen): somebody plays against the heroes with a hand of cards, while the
## app keeps running the monsters. Who: a PLAYER on their own phone (OverlordServer, so nobody at the table sees the choice) or the APP
## (`play_for_app()`; the mission's author can then play a hero and still be surprised).
##
## PREPARATION: before the mission starts the overlord chooses a hand of at most HAND_SIZE cards from the mission's cards (`pool`). Every card
## costs XP and the hand may cost at most `xp` = BASE_XP + the party's XP (a campaign's counter) + what the mission adds, so the overlord
## grows with the heroes. At most one UNIQUE card. Regroup is free and always there; a leader's cards and those an effect adds come on top.
##
## The rules: before the heroes move the overlord plays ONE card face down (or none). The table only hears that a card was played; it is
## turned over at its own moment of the round (`Moment`). A played card is gone until REGROUP, which takes every played card back and is
## itself the card of that round - the heroes' quiet round. It needs REGROUP_AFTER played cards. When Regroup is the LAST card in the hand
## the overlord may play another card at once: the bonus for good timing.
##
## This class holds the hand and carries the cards out on a MissionRuntime; it knows no screen, so the story bot plays with it too.

enum Mode { OFF, PLAYER, APP }
enum Moment { NOW, PLAYER_END, MONSTER_START }

## What kind of card it is (an Overlord Plays a Card effect asks for one of these; a card can have several, Regroup has none):
enum CardType {
	TRAP,      ## something on the map that harms heroes, typically with a test
	TACTICAL,  ## another monster, other monster tactics, defense abilities...
	BOON,      ## boosts monsters directly
	PLAGUE,    ## harms heroes directly
	ELITE,     ## a stronger card (given next to one of the types above)
	UNIQUE,    ## a really special card
}

const REGROUP := "regroup"
const REGROUP_AFTER := 3
const HAND_SIZE := 7
const BASE_XP := 7
const ANY_TYPE := -1
const NO_EXTRA := -2
const BLOODLUST_DAMAGE := 1
const MARCH_SPEED := 2
const MEND_PERCENT := 25
const FESTER_DAMAGE := 1
const FRENZY_DAMAGE := 2
const FRENZY_SPEED := 1
const AMBUSH_MONSTERS := 2
const BLACK_PLAGUE_DAMAGE := 1
const SHIELD_DEFENSE := 2
## The trap cards: what the chosen hero tests, the successes needed (never told to the table) and the damage of failing.
const TRAPS := {
	"tripwire": {"test": PlayerAttribute.Attribute.AGILITY, "successes": 3, "damage": 3},
	"falling_rocks": {"test": PlayerAttribute.Attribute.STRENGTH, "successes": 3, "damage": 2},
	"cursed_rune": {"test": PlayerAttribute.Attribute.WILL, "successes": 3, "damage": 0},
	"collapsing_ceiling": {"test": PlayerAttribute.Attribute.AGILITY, "successes": 3, "damage": 3},  # every hero
}

## card id -> when it is turned over and what the overlord has to choose with it ("" / "hero" / "monsters" = a monster type / "spawn").
const CARDS := {
	"bloodlust": {"cost": 1, "types": [CardType.BOON], "moment": Moment.MONSTER_START, "target": ""},
	"forced_march": {"cost": 1, "types": [CardType.BOON], "moment": Moment.MONSTER_START, "target": "monsters"},
	"marked": {"cost": 1, "types": [CardType.TACTICAL], "moment": Moment.MONSTER_START, "target": "hero"},
	"reinforcements": {"cost": 1, "types": [CardType.TACTICAL], "moment": Moment.PLAYER_END, "target": "spawn"},
	"dark_mending": {"cost": 1, "types": [CardType.BOON], "moment": Moment.PLAYER_END, "target": ""},
	"tripwire": {"cost": 1, "types": [CardType.TRAP], "moment": Moment.PLAYER_END, "target": "hero"},
	"falling_rocks": {"cost": 1, "types": [CardType.TRAP], "moment": Moment.PLAYER_END, "target": "hero"},
	"cursed_rune": {"cost": 1, "types": [CardType.TRAP], "moment": Moment.PLAYER_END, "target": "hero"},
	"shield_wall": {"cost": 1, "types": [CardType.TACTICAL], "moment": Moment.NOW, "target": ""},  # (defense only counts while the heroes attack)
	"festering_wounds": {"cost": 1, "types": [CardType.PLAGUE], "moment": Moment.PLAYER_END, "target": ""},
	"exhaustion": {"cost": 1, "types": [CardType.PLAGUE], "moment": Moment.NOW, "target": "hero"},
	"creeping_dread": {"cost": 1, "types": [CardType.PLAGUE], "moment": Moment.NOW, "target": ""},
	"frenzy": {"cost": 2, "types": [CardType.BOON, CardType.ELITE], "moment": Moment.MONSTER_START, "target": ""},
	"ambush": {"cost": 3, "types": [CardType.TACTICAL, CardType.ELITE], "moment": Moment.PLAYER_END, "target": "spawn"},
	"collapsing_ceiling": {"cost": 3, "types": [CardType.TRAP, CardType.ELITE], "moment": Moment.PLAYER_END, "target": ""},
	"black_plague": {"cost": 3, "types": [CardType.PLAGUE, CardType.ELITE], "moment": Moment.NOW, "target": ""},
	"dark_resurrection": {"cost": 5, "types": [CardType.TACTICAL, CardType.UNIQUE], "moment": Moment.PLAYER_END, "target": "spawn", "once": true},
	REGROUP: {"cost": 0, "types": [], "moment": Moment.NOW, "target": ""},
}

## The overlord's turn is over: a card was chosen, or none.
signal turn_over
## The hand is chosen (preparation).
signal prepared

var mode: int = Mode.OFF
## The cards in this game now; every one of them is in the hand, played, or face down. It can change during a mission (`add_card()` /
## `remove_card()`): a leader who joins the fight can bring cards along and take them with it.
var deck: Array[String] = []
var pool: Array[String] = []  ## what the hand could be chosen from (without Regroup)
var xp := BASE_XP
var preparing := false
var hand: Array[String] = []
var played: Array[String] = []  ## turned over, waiting for Regroup
var face_down := ""             ## this round's card, not turned over yet
var target := ""                ## what was chosen with it
var turn_open := false
var extra_type := NO_EXTRA  ## an extra card, asked for by an effect, is being chosen: its CardType, ANY_TYPE, or NO_EXTRA = the round's own card
var regrouped := false          ## Regroup was played this turn
var runtime: MissionRuntime
var roster: Array[int] = []
var rng := RandomNumberGenerator.new()
var blocked: Array[String] = []  ## cards that stay out: played single-use ones, and those an effect took away
var fallen := -1  ## the last ordinary monster that was defeated: its index in MissionData.collect_monster_templates() (Dark Resurrection), -1 = none
var _damage := {}  ## hero slot -> damage the cards did since take_damage()
var _marked: Array[Dictionary] = []  ## {monster, rule before a card changed who it goes for}, put back at the end of the round


func _init(p_mode: int, p_runtime: MissionRuntime, p_roster: Array[int]) -> void:
	mode = p_mode
	runtime = p_runtime
	roster = p_roster
	for id: String in CARDS:
		if id == REGROUP or not runtime.mission.overlord_removed.has(id):
			deck.append(id)
	for card in runtime.mission.overlord_cards:
		if card.in_deck and card.leader == "":
			deck.append(card.id)
	hand.assign(deck)
	pool.assign(deck.filter(func(id: String) -> bool: return id != REGROUP))
	rng.randomize()
	runtime.overlord_cards_changed.connect(_on_cards_changed)
	runtime.monster_defeated.connect(_on_monster_defeated)
	runtime.overlord_ref = weakref(self)
	runtime.set_variable("overlord_available", true)


## Nobody plays the overlord any more.
func stop() -> void:
	runtime.overlord_cards_changed.disconnect(_on_cards_changed)
	runtime.monster_defeated.disconnect(_on_monster_defeated)
	runtime.overlord_ref = null
	runtime.set_variable("overlord_available", false)


# ---------------------------------------------------------------- the deck

## The mission's own card with this id, null for a standard card.
func own_card(id: String) -> OverlordCard:
	for card in runtime.mission.overlord_cards:
		if card.id == id:
			return card
	return null


func exists(id: String) -> bool:
	return CARDS.has(id) or own_card(id) != null


## {cost, types, moment, target} of any card.
func info(id: String) -> Dictionary:
	if CARDS.has(id):
		return CARDS[id]
	var card := own_card(id)
	return {"cost": card.cost if card != null else 1, "types": card.types if card != null else [], "moment": card.moment if card != null else Moment.NOW, "target": "hero" if card != null and card.asks_hero else ""}


func name_of(id: String) -> String:
	var card := own_card(id)
	return card.label() if card != null else card_name(id)


func text_of(id: String) -> String:
	var card := own_card(id)
	return card.text if card != null else card_text(id)


## Leaders: a card tied to a monster is in the deck while that monster is on the board and awake. Called before the overlord chooses.
func update_leaders() -> void:
	for card in runtime.mission.overlord_cards:
		if card.leader == "":
			continue
		if has_leader(card):
			if not blocked.has(card.id):
				add_card(card.id)
		else:
			remove_card(card.id)


func has_leader(card: OverlordCard) -> bool:
	return card.leader == "" or runtime.monsters.any(func(monster: RuntimeMonster) -> bool: return not monster.unaware and monster.is_named(card.leader))


## Remembers who Dark Resurrection can bring back: an ordinary monster (not large, the story does not react to its defeat, not one of a kind).
func _on_monster_defeated(monster: RuntimeMonster) -> void:
	if monster.escaped:
		return
	var templates := runtime.mission.collect_monster_templates()
	for index in templates.size():
		var template := templates[index]
		if template.folder == monster.folder and template.defeat_effects.is_empty() and not template.bot_focus and monster.size < 2 \
				and template.all_names().any(monster.is_named):
			fallen = index
			return


## An Overlord Cards effect (Effect.Type.OVERLORD_CARDS).
func _on_cards_changed(added: Array[String], removed: Array[String]) -> void:
	for id in removed:
		if id != REGROUP:
			remove_card(id)
			if not blocked.has(id):
				blocked.append(id)
	for id in added:
		blocked.erase(id)
		var card := own_card(id)
		if card == null or has_leader(card):
			add_card(id)


## A card joins the deck (into the hand) / leaves it wherever it is; a card lying face down is still turned over.
func add_card(id: String) -> void:
	if exists(id) and not deck.has(id):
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
		"falling_rocks": return TranslationServer.translate("Falling Rocks")
		"cursed_rune": return TranslationServer.translate("Cursed Rune")
		"shield_wall": return TranslationServer.translate("Shield Wall")
		"festering_wounds": return TranslationServer.translate("Festering Wounds")
		"exhaustion": return TranslationServer.translate("Exhaustion")
		"creeping_dread": return TranslationServer.translate("Creeping Dread")
		"frenzy": return TranslationServer.translate("Frenzy")
		"ambush": return TranslationServer.translate("Ambush")
		"collapsing_ceiling": return TranslationServer.translate("Collapsing Ceiling")
		"black_plague": return TranslationServer.translate("Black Plague")
		"dark_resurrection": return TranslationServer.translate("Dark Resurrection")
		REGROUP: return TranslationServer.translate("Regroup")
	return id


static func card_text(id: String) -> String:
	match id:
		"bloodlust": return TranslationServer.translate("Every monster deals %d extra damage this round.") % BLOODLUST_DAMAGE
		"forced_march": return TranslationServer.translate("All monsters of one type have %d extra speed this round.") % MARCH_SPEED
		"marked": return TranslationServer.translate("This round every monster goes for one hero, if it can.")
		"reinforcements": return TranslationServer.translate("One more monster arrives at a spawn area the heroes have already found.")
		"dark_mending": return TranslationServer.translate("Every wounded monster recovers %d%% of its health.") % MEND_PERCENT
		"tripwire": return TranslationServer.translate("One hero must pass an Agility test or suffer %d damage.") % TRAPS[id]["damage"]
		"falling_rocks": return TranslationServer.translate("One hero must pass a Strength test or suffer %d damage and place 1 fatigue.") % TRAPS[id]["damage"]
		"cursed_rune": return TranslationServer.translate("One hero must pass a Will test or discard 1 prepared card.")
		"shield_wall": return TranslationServer.translate("Every monster on the board has %d extra defense this round.") % SHIELD_DEFENSE
		"festering_wounds": return TranslationServer.translate("Every hero with a wound suffers %d damage.") % FESTER_DAMAGE
		"exhaustion": return TranslationServer.translate("One hero cannot discard fatigue this round.")
		"creeping_dread": return TranslationServer.translate("Every hero places 1 fatigue.")
		"frenzy": return TranslationServer.translate("Every monster deals %d extra damage and has %d extra speed this round.") % [FRENZY_DAMAGE, FRENZY_SPEED]
		"ambush": return TranslationServer.translate("%d more monsters arrive at a spawn area the heroes have already found.") % AMBUSH_MONSTERS
		"collapsing_ceiling": return TranslationServer.translate("Every hero must pass an Agility test or suffer %d damage.") % TRAPS[id]["damage"]
		"black_plague": return TranslationServer.translate("Every hero suffers %d damage and places 1 fatigue.") % BLACK_PLAGUE_DAMAGE
		"dark_resurrection": return TranslationServer.translate("The last ordinary monster that was defeated returns at a spawn area, with half its health. Only once per mission.")
		REGROUP: return TranslationServer.translate("Take all your played cards back. If this is the last card in your hand, you may play another card at once.")
	return ""


static func type_name(type: int) -> String:
	match type:
		CardType.TRAP: return TranslationServer.translate("Trap")
		CardType.TACTICAL: return TranslationServer.translate("Tactical")
		CardType.BOON: return TranslationServer.translate("Boon")
		CardType.PLAGUE: return TranslationServer.translate("Plague")
		CardType.ELITE: return TranslationServer.translate("Elite")
		CardType.UNIQUE: return TranslationServer.translate("Unique")
	return ""


static func type_names(types: Array) -> String:
	return ", ".join(types.map(func(type: int) -> String: return type_name(type)))


## For the editor: what belongs in the type.
static func type_hint(type: int) -> String:
	match type:
		CardType.TRAP: return "Something on the map that harms heroes, typically with a test."
		CardType.TACTICAL: return "Another monster, other monster tactics, defense abilities..."
		CardType.BOON: return "Boosts monsters directly."
		CardType.PLAGUE: return "Harms heroes directly."
		CardType.ELITE: return "A stronger card, next to what it does. Give it a higher XP cost."
		CardType.UNIQUE: return "A really special card, e.g. of a leader."
	return ""


static func moment_text(moment: int) -> String:
	match moment:
		Moment.PLAYER_END: return TranslationServer.translate("Turned over when the heroes are done")
		Moment.MONSTER_START: return TranslationServer.translate("Turned over when the monsters start")
	return TranslationServer.translate("Turned over at once")


# ---------------------------------------------------------------- the preparation

func cost_of(ids: Array) -> int:
	return ids.reduce(func(total: int, id: String) -> int: return total + int(info(id)["cost"]), 0)


func is_unique(id: String) -> bool:
	return (info(id)["types"] as Array).has(CardType.UNIQUE)


## At most HAND_SIZE cards, at most one unique, within the XP.
func fits(ids: Array) -> bool:
	return ids.size() <= HAND_SIZE and cost_of(ids) <= xp and ids.filter(is_unique).size() <= 1


## The fewest cards a hand needs (else Regroup could never be played), less when the overlord cannot afford them.
func least_cards() -> int:
	var costs := pool.filter(func(id: String) -> bool: return not is_unique(id)).map(func(id: String) -> int: return int(info(id)["cost"]))
	costs.sort()
	var count := 0
	var spent := 0
	for cost: int in costs:
		spent += cost
		if spent > xp or count == REGROUP_AFTER:
			break
		count += 1
	return count


## Before the first round: a player chooses on their phone while the table waits, the app at once. Nothing to choose when everything fits.
func prepare_hand() -> void:
	preparing = true
	if fits(pool):
		prepare(pool)
		return
	if mode == Mode.APP or runtime.dialog == null:
		prepare_for_app()
		return
	var close := func(): runtime.dialog.close_with(-2)
	prepared.connect(close)
	await runtime.dialog.ask_choice(TranslationServer.translate("The overlord is preparing a hand of cards."),
		[TranslationServer.translate("Let the app choose the cards")], [], false)
	prepared.disconnect(close)
	if preparing:
		prepare_for_app()


## Takes these cards (and Regroup); false = not allowed, nothing changes.
func prepare(ids: Array) -> bool:
	var chosen: Array[String] = []
	for id in ids:
		if not pool.has(str(id)) or chosen.has(str(id)):
			return false
		chosen.append(str(id))
	if not preparing or not fits(chosen) or chosen.size() < mini(least_cards(), pool.size()):
		return false
	chosen.append(REGROUP)
	for id in deck:  # a leader's cards and those an effect added stay (a new hand during the mission)
		if id != REGROUP and not pool.has(id):
			chosen.append(id)
	deck = chosen
	played.clear()
	hand.assign(deck)
	preparing = false
	prepared.emit()
	return true


## An Overlord New Hand effect: the preparation once more, in the middle of the mission. Every card is back (used up ones are not) and the
## same XP counts; a card that lies face down is still turned over.
func new_hand() -> void:
	if turn_open or preparing:
		return
	update_leaders()
	pool.assign(pool.filter(func(id: String) -> bool: return not blocked.has(id)))
	await _tell(func() -> String: return TranslationServer.translate("The overlord takes a new hand of cards."))
	await prepare_hand()
	# the card that is still face down is not in the hand as well
	hand.erase(face_down)


## The app's hand: random, as full as possible, spending spare XP on the stronger cards.
func prepare_for_app() -> void:
	var left := pool.duplicate()
	var cheapest: int = left.map(func(id: String) -> int: return int(info(id)["cost"])).min() if not left.is_empty() else 0
	var chosen: Array[String] = []
	while chosen.size() < HAND_SIZE:
		var spare := xp - cost_of(chosen)
		var has_unique := chosen.any(is_unique)
		var affordable := left.filter(func(id: String) -> bool: return int(info(id)["cost"]) <= spare and not (has_unique and is_unique(id)))
		if affordable.is_empty():
			break
		# leave enough for a cheap card in every other place
		var sensible := affordable.filter(func(id: String) -> bool: return int(info(id)["cost"]) <= spare - cheapest * (HAND_SIZE - 1 - chosen.size()))
		if not sensible.is_empty():
			affordable = sensible
		var strong := affordable.filter(func(id: String) -> bool: return int(info(id)["cost"]) > cheapest)
		if not strong.is_empty() and rng.randf() < 0.7:
			affordable = strong
		var pick: String = affordable[rng.randi() % affordable.size()]
		chosen.append(pick)
		left.erase(pick)
	preparing = true
	prepare(chosen)


# ---------------------------------------------------------------- choosing a card

## The overlord chooses: the app at once, a player on their phone while the table waits (and can go on without them).
func choose() -> void:
	if mode == Mode.APP or runtime.dialog == null:
		play_for_app()
		return
	var close := func(): runtime.dialog.close_with(-2)
	turn_over.connect(close)
	await runtime.dialog.ask_choice(TranslationServer.translate("The overlord is choosing a card. Heroes, wait before you move."),
		[TranslationServer.translate("Go on without a card")], [], false)
	turn_over.disconnect(close)
	pass_turn()


## An Overlord Plays a Card effect: the overlord may play one card of this type (ANY_TYPE = any) from the hand right now, on top of the
## round's own card, and it is turned over at once. Asked whenever the overlord could have such a card, also when it is not in the hand (or
## was not chosen at the preparation): the table must not learn what the overlord holds.
func play_extra(type: int) -> void:
	if turn_open:
		return
	update_leaders()
	if not (deck + pool).any(func(id: String) -> bool: return _is_type(id, type)):
		return
	var kept := [face_down, target]
	face_down = ""
	target = ""
	extra_type = type
	turn_open = true
	await choose()
	extra_type = NO_EXTRA
	if face_down != "":
		await resolve(int(info(face_down)["moment"]))
	face_down = kept[0]
	target = kept[1]


func _is_type(id: String, type: int) -> bool:
	return id != REGROUP and (type == ANY_TYPE or (info(id)["types"] as Array).has(type))


func begin_turn() -> void:
	update_leaders()
	turn_open = true
	regrouped = false


## Why this card cannot be played now ("" = it can).
func problem(id: String) -> String:
	if not hand.has(id):
		return TranslationServer.translate("Already played")
	if extra_type != NO_EXTRA and not _is_type(id, extra_type):
		return TranslationServer.translate("Not this kind of card now")
	var needed := clampi(deck.size() - 1, 1, REGROUP_AFTER)  # (a small deck)
	if id == REGROUP and played.size() < needed:
		return TranslationServer.translate("Play at least %d cards first") % needed
	var card := own_card(id)
	if card != null and not (has_leader(card) and runtime.evaluate_conditions(card.conditions)):
		return TranslationServer.translate("Not possible right now")
	if id == "dark_resurrection" and _fallen_template() == null:
		return TranslationServer.translate("No ordinary monster has been defeated yet")
	if str(info(id)["target"]) != "" and targets(id).is_empty():
		return TranslationServer.translate("Nothing to choose right now")
	return ""


## What can be chosen with this card: [{id, label}].
func targets(id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	match str(info(id)["target"]):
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
				if _is_found(spawn) and (id == "dark_resurrection" or not runtime.pick_random_monsters(_reinforcement(spawn.id)).is_empty()):
					var label := spawn.reference_name if spawn.reference_name != "" else TranslationServer.translate("Spawn area %d") % (index + 1)
					result.append({"id": spawn.id, "label": label})
	return result


## Plays a card face down; false (nothing happens) when it is not allowed.
func play(id: String, chosen_target: String = "") -> bool:
	if not turn_open or not exists(id) or problem(id) != "":
		return false
	if str(info(id)["target"]) != "" and not targets(id).any(func(option: Dictionary) -> bool: return option["id"] == chosen_target):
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
			# a leader fights with the cards it brought: usually one of those
			var led := useful.filter(func(other: String) -> bool: return own_card(other) != null and own_card(other).leader != "")
			if not led.is_empty() and rng.randf() < 0.6:
				useful.assign(led)
			var id: String = useful[rng.randi() % useful.size()]
			var options := targets(id)
			play(id, "" if options.is_empty() else str(options[rng.randi() % options.size()]["id"]))
	pass_turn()


func _is_useful(id: String) -> bool:
	match id:
		"bloodlust", "marked", "shield_wall", "frenzy":
			return runtime.monsters.any(func(monster: RuntimeMonster) -> bool: return not monster.unaware)
		"festering_wounds":
			return roster.any(func(slot: int) -> bool: return runtime.wound_count(slot) > 0)
		"dark_mending":
			return runtime.monsters.any(func(monster: RuntimeMonster) -> bool: return monster.hitpoints < monster.max_hitpoints)
	return true


# ---------------------------------------------------------------- turning a card over

## Turns this round's card over when `moment` is its moment, tells the table and carries it out (monsters that arrive are queued on the
## runtime like any spawn effect).
func resolve(moment: int) -> void:
	if face_down == "" or int(info(face_down)["moment"]) != moment:
		return
	var id := face_down
	var chosen := target
	face_down = ""
	target = ""
	var own := own_card(id)
	if (own != null and own.single_use) or bool(info(id).get("once", false)):
		deck.erase(id)
		blocked.append(id)
	elif deck.has(id):
		played.append(id)
	var lines: Array[Callable] = []  # what happened, built once per log language (LogText)
	var arrival: Effect = null
	var tested: Array[int] = []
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
				_marked.append({"monster": monster, "rule": monster.forced_target_rule})  # end_round()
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
		"frenzy":
			for monster in runtime.monsters:
				monster.damage_round_bonus += FRENZY_DAMAGE
				monster.speed_round_bonus += FRENZY_SPEED
		"black_plague":
			for slot in roster:
				_hurt(slot, BLACK_PLAGUE_DAMAGE)
		"dark_resurrection":
			var template := _fallen_template()
			if template == null:
				lines.append(func() -> String: return TranslationServer.translate("No monster can come: nothing happens."))
			else:
				lines.append(func() -> String: return TranslationServer.translate("Monsters: %s") % template.full_name())
				runtime._pending_monster_spawns.append({"spawn_id": chosen, "monsters": [template] as Array[MonsterTemplate], "health_percent": 50})
				fallen = -1
		"reinforcements", "ambush":
			arrival = _reinforcement(chosen, AMBUSH_MONSTERS if id == "ambush" else 1)
			if runtime.pick_random_monsters(arrival).is_empty():
				arrival = null
				lines.append(func() -> String: return TranslationServer.translate("No monster can come: nothing happens."))
		"shield_wall":
			for monster in runtime.monsters:
				monster.defense_round_bonus += SHIELD_DEFENSE
		"festering_wounds":
			for slot in roster:
				if runtime.wound_count(slot) > 0:
					_hurt(slot, FESTER_DAMAGE)
					lines.append(func() -> String: return TranslationServer.translate("Hero: %s") % HeroCatalog.slot_name(slot))
			if lines.is_empty():
				lines.append(func() -> String: return TranslationServer.translate("No hero has a wound: nothing happens."))
		"exhaustion":
			lines.append(func() -> String: return TranslationServer.translate("Hero: %s") % HeroCatalog.slot_name(int(chosen)))
		"tripwire", "falling_rocks", "cursed_rune":
			tested.append(int(chosen))
			lines.append(func() -> String: return TranslationServer.translate("Hero: %s") % HeroCatalog.slot_name(int(chosen)))
		"collapsing_ceiling":
			tested.assign(roster)
	var works := own != null and has_leader(own)
	if own != null and not works:
		lines.append(func() -> String: return TranslationServer.translate("%s is gone: nothing happens.") % own.leader)
	var actor := HeroCatalog.slot_name(int(chosen)) if own != null and own.asks_hero else ""
	if works and actor != "":
		lines.append(func() -> String: return TranslationServer.translate("Hero: %s") % actor)
	runtime.monsters_changed.emit()
	await _tell(func() -> String:
		var text: String = TranslationServer.translate("The overlord turns over a card: %s") % name_of(id) + "\n\n" + (runtime.hero_text(own.text, actor) if own != null else card_text(id))
		for line in lines:
			text += "\n" + str(line.call())
		return text)
	if arrival != null:
		await runtime.apply_effect(arrival)
	if works:
		var rules := {}
		for monster in runtime.monsters:
			rules[monster] = monster.forced_target_rule
		await runtime.apply_effects(own.effects, actor)
		for monster: RuntimeMonster in rules:
			if monster.forced_target_rule != rules[monster]:
				_marked.append({"monster": monster, "rule": rules[monster]})  # like every card: for this round
	for slot in tested:
		await _run_trap(id, slot)


## A trap: the hero's test, then what it does when they fail (a cancelled test does nothing).
func _run_trap(id: String, slot: int) -> void:
	var trap: Dictionary = TRAPS[id]
	var test := Effect.new()
	test.type = Effect.Type.RUN_TEST
	test.test_attribute = trap["test"]
	runtime.last_test_successes = -1
	await runtime.apply_effect(test, HeroCatalog.slot_name(slot))
	var successes := runtime.last_test_successes
	if successes < 0:
		return
	var passed := successes >= int(trap["successes"])
	var damage: int = trap["damage"]
	if not passed and damage > 0:
		_hurt(slot, damage)
	await _tell(func() -> String:
		var who := HeroCatalog.slot_name(slot)
		match id:
			"collapsing_ceiling":
				return TranslationServer.translate("%s gets out of the way.") % who if passed \
					else TranslationServer.translate("%s is buried under rubble and suffers %d damage.") % [who, damage]
			"falling_rocks":
				return TranslationServer.translate("%s holds the rocks back.") % who if passed \
					else TranslationServer.translate("%s is hit by the rocks, suffers %d damage and places 1 fatigue.") % [who, damage]
			"cursed_rune":
				return TranslationServer.translate("%s resists the rune.") % who if passed \
					else TranslationServer.translate("The rune takes hold: %s discards 1 prepared card.") % who
		return TranslationServer.translate("%s jumps clear of the tripwire.") % who if passed \
			else TranslationServer.translate("%s is caught by the tripwire and suffers %d damage.") % [who, damage])


func _hurt(slot: int, damage: int) -> void:
	_damage[slot] = int(_damage.get(slot, 0)) + damage


## The damage the cards did to the heroes since the last call, {slot: damage}: the table takes it, the story bot has to count it.
func take_damage() -> Dictionary:
	var result := _damage
	_damage = {}
	return result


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


func _fallen_template() -> MonsterTemplate:
	var templates := runtime.mission.collect_monster_templates()
	return templates[fallen] if fallen >= 0 and fallen < templates.size() else null


## Random monsters (`count`) at a spawn area, out of the ordinary monsters this mission uses: nothing large and nothing the story reacts to when it is
## defeated. A name usually means somebody in particular, so unnamed monsters come first; when the mission names them all, the lowest-level
## ones come as plain monsters without the name.
func _reinforcement(spawn_id: String, count: int = 1) -> Effect:
	var effect := Effect.new()
	effect.type = Effect.Type.SPAWN_RANDOM_MONSTERS
	effect.target_object_id = spawn_id
	effect.random_spawn_count = str(count)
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
	return {"mode": mode, "xp": xp, "fallen": fallen, "pool": pool.duplicate(), "deck": deck.duplicate(), "hand": hand.duplicate(), "played": played.duplicate(), "face_down": face_down, "target": target, "blocked": blocked.duplicate()}


func load_dict(data: Dictionary) -> void:
	var known := func(id: Variant) -> bool: return exists(str(id))
	mode = int(data.get("mode", mode))
	xp = int(data.get("xp", xp))
	fallen = int(data.get("fallen", -1))
	pool.assign((data.get("pool", pool) as Array).filter(known))
	deck.assign((data.get("deck", deck) as Array).filter(known))
	hand.assign((data.get("hand", deck) as Array).filter(known))
	played.assign((data.get("played", []) as Array).filter(known))
	face_down = str(data.get("face_down", ""))
	if not exists(face_down):
		face_down = ""
	blocked.assign((data.get("blocked", []) as Array).filter(known))
	target = str(data.get("target", ""))
