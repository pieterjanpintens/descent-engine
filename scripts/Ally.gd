class_name Ally
extends Resource

## An ALLIED CHARACTER of a mission (2026-12-23), after the game's companions: a named figure that is neither a hero nor an enemy and that the
## TABLE controls - who moves it and when is up to the players, the app only knows what it may do. Three effects handle it, with the ally's
## NAME as the key (Effect.ally_name): ADD_ALLY puts it in play with everything below, CHANGE_ALLY switches single capabilities on or off
## (`changes` says which; an ally that was defeated is back in play), REMOVE_ALLY takes it out.
##
## The rules (the game's, TERM_COMPANIONS*): a monster attacks an ally only when it cannot attack any hero (Targeting.LAST) - or like a hero,
## for an escort (Targeting.HERO). The table rolls the ally's defense dice, every success takes 1 off the damage; when what is left reaches its
## health it is defeated and its defeat effects run, otherwise nothing happens: damage is never tracked. Monsters are impeded next to it and
## cannot walk through it. It attacks like a hero (successes x damage, weakness +1 / resistance -1 for its attack type) without anything a hero
## has: no weapon parts, trinkets, feats. It uses a prop's action only when that action allows allies (PropAction.allies).
##
## The same class is the ally IN PLAY (MissionRuntime.allies): a copy with `slot` >= FIRST_SLOT, so everything that works with hero slots
## (positions, targets, dragging the portrait) works with allies too; HeroCatalog.slot_name() knows their names. Saved in SaveGame.allies.

enum Targeting { NEVER, LAST, HERO }

const FIRST_SLOT := 100
const NEUTRAL := -1  ## attack_type: no damage type
const PICTURE_SIZE := 512  ## a picture is saved at most this big (a smaller one keeps its own size)
const DEFAULT_PICTURE := "res://models/tokens_Interact.png"
const RING_COLOR := Color(0.85, 0.72, 0.4)
const MOVE := "move"
const ATTACK := "attack"
const INTERACT := "interact"
const TARGET := "target"
const CAPABILITIES: Array[String] = [MOVE, ATTACK, INTERACT, TARGET]

## CHANGE_ALLY only: the capabilities this change touches; the others stay as they are.
@export var changes: Array[String] = []

@export var can_move: bool = true
@export var move_points: int = 3
@export var can_attack: bool = false
@export var attack_dice: Array[int] = []  ## Dice.Kind values, repeats allowed
@export var attack_type: int = NEUTRAL    ## Vulnerability.Kind
@export var attack_range: int = 0         ## 0 = melee (or reach)
@export var attack_reach: bool = false
@export var attack_damage: int = 1        ## damage per success
@export var can_interact: bool = false
@export var targeting: int = Targeting.LAST
@export var defense_dice: Array[int] = []
@export var health: int = 4
@export var defeat_effects: Array[Effect] = []
## What stands for it on the table ("a spare figure"); empty = an interaction token.
@export var figure_texts: Dictionary = {}
var figure: String:
	get:
		return LText.pick(figure_texts)
	set(value):
		LText.put(figure_texts, value)
## The portrait: a picture file's bytes (square JPG, picture_from_file()), kept in the mission so it travels along. Empty = the token's picture.
var picture: PackedByteArray:
	get:
		return StoredPicture.bytes_of(stored_picture)
	set(value):
		stored_picture = StoredPicture.of(value)
@export var stored_picture: StoredPicture

# ---- the name (in MissionData.allies and in play), and the ally in play
@export var ally_name: String = ""
@export var slot: int = -1
@export var defeated: bool = false  ## out of action (its defeat effects did not remove it); a Change Ally effect brings it back
var _portrait: Texture2D


static func is_ally(hero_slot: int) -> bool:
	return hero_slot >= FIRST_SLOT and hero_slot < MissionRuntime.MONSTER_SLOT


func may_attack() -> bool:
	return can_attack and not defeated


func may_interact() -> bool:
	return can_interact and not defeated


func speed() -> int:
	return move_points if can_move and not defeated else 0


func is_target() -> bool:
	return targeting != Targeting.NEVER and not defeated


## Squares it can attack over (1 = melee, 2 = reach).
func attack_squares() -> int:
	return attack_range if attack_range > 0 else (2 if attack_reach else 1)


## Its attack as a weapon for MissionRuntime.resolve_attack().
func weapon() -> Weapon:
	var made := Weapon.new()
	made.weapon_name = ally_name
	made.damage = attack_damage
	if attack_type != NEUTRAL:
		made.damage_types = [attack_type]
	made.weapon_range = attack_range
	made.reach = attack_reach
	return made


## Carries out a Change Ally effect. A defeated ally is in play again.
func apply_change(change: Ally) -> void:
	defeated = false
	if change.changes.has(MOVE):
		can_move = change.can_move
		move_points = change.move_points
	if change.changes.has(ATTACK):
		can_attack = change.can_attack
		attack_dice = change.attack_dice.duplicate()
		attack_type = change.attack_type
		attack_range = change.attack_range
		attack_reach = change.attack_reach
		attack_damage = change.attack_damage
	if change.changes.has(INTERACT):
		can_interact = change.can_interact
	if change.changes.has(TARGET):
		targeting = change.targeting
		defense_dice = change.defense_dice.duplicate()
		health = change.health
		if not change.defeat_effects.is_empty():
			defeat_effects.clear()
			for effect in change.defeat_effects:
				defeat_effects.append(effect.duplicate(true))


# ---------------------------------------------------------------- what the table reads

## "2x Black, Blue"; "-" without dice.
static func dice_text(pool: Array[int]) -> String:
	var parts: Array[String] = []
	for kind: int in Dice.FACES:
		var count := pool.count(kind)
		if count > 0:
			parts.append(("%dx " % count if count > 1 else "") + Dice.colour(kind))
	return ", ".join(parts) if not parts.is_empty() else "-"


func figure_text() -> String:
	return figure if figure.strip_edges() != "" else TranslationServer.translate("an interaction token")


## What it can do, a line per capability.
func summary() -> String:
	if defeated:
		return TranslationServer.translate("Defeated: it cannot do anything.")
	var lines: Array[String] = []
	lines.append(TranslationServer.translate("Moves up to %d squares.") % move_points if can_move else TranslationServer.translate("Cannot move."))
	if can_attack:
		var details: Array[String] = [dice_text(attack_dice), TranslationServer.translate("%d damage per success") % attack_damage]
		if attack_type != NEUTRAL:
			details.append(Vulnerability.display_name(attack_type))
		details.append(TranslationServer.translate("range %d") % attack_range if attack_range > 0
			else (TranslationServer.translate("Reach") if attack_reach else TranslationServer.translate("melee")))
		lines.append(TranslationServer.translate("Attacks: %s.") % ", ".join(details))
	else:
		lines.append(TranslationServer.translate("Cannot attack."))
	lines.append(TranslationServer.translate("Can interact with some objects.") if can_interact else TranslationServer.translate("Cannot interact."))
	match targeting:
		Targeting.NEVER:
			lines.append(TranslationServer.translate("Monsters leave it alone."))
		Targeting.LAST:
			lines.append(TranslationServer.translate("Monsters attack it only when they cannot attack a hero. Health %d, defense %s.") % [health, dice_text(defense_dice)])
		Targeting.HERO:
			lines.append(TranslationServer.translate("Monsters attack it like a hero. Health %d, defense %s.") % [health, dice_text(defense_dice)])
	return "\n".join(lines)


func portrait() -> Texture2D:
	if _portrait == null:
		var image := Effect.decode_picture(picture)
		_portrait = ImageTexture.create_from_image(_medallion(image)) if image != null else OfficialAssetOverrides.texture_for(DEFAULT_PICTURE)
	return _portrait


## The picture cut to a circle with a gold ring.
static func _medallion(image: Image) -> Image:
	var side := mini(image.get_width(), PICTURE_SIZE)
	image.resize(side, side, Image.INTERPOLATE_LANCZOS)
	image.convert(Image.FORMAT_RGBA8)
	var radius := side / 2.0
	var ring := radius * 0.07
	for y in side:
		for x in side:
			var from_edge := radius - Vector2(x + 0.5 - radius, y + 0.5 - radius).length()
			if from_edge < ring + 1.0:
				var colour := image.get_pixel(x, y).lerp(RING_COLOR, clampf(ring + 1.0 - from_edge, 0.0, 1.0))
				colour.a = clampf(from_edge, 0.0, 1.0)
				image.set_pixel(x, y, colour)
	image.generate_mipmaps()
	return image


## A picture file cut to its middle square and scaled down to PICTURE_SIZE, as JPG bytes; empty when it cannot be read.
static func picture_from_file(path: String) -> PackedByteArray:
	var image := Image.load_from_file(path)
	if image == null or image.is_empty() or image.get_width() > 8192 or image.get_height() > 8192:
		return PackedByteArray()
	if image.is_compressed() and image.decompress() != OK:
		return PackedByteArray()
	var side := mini(image.get_width(), image.get_height())
	image = image.get_region(Rect2i((image.get_width() - side) / 2, (image.get_height() - side) / 2, side, side))
	side = mini(side, PICTURE_SIZE)
	image.resize(side, side, Image.INTERPOLATE_LANCZOS)
	image.convert(Image.FORMAT_RGBA8)
	var flat := Image.create(side, side, false, Image.FORMAT_RGBA8)  # see-through parts become dark
	flat.fill(Color(0.1, 0.08, 0.16))
	flat.blend_rect(image, Rect2i(0, 0, side, side), Vector2i.ZERO)
	flat.convert(Image.FORMAT_RGB8)
	return flat.save_jpg_to_buffer(0.9)
