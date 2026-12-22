class_name OverlordCard
extends Resource

## A card of the OVERLORD (see Overlord) that belongs to this mission: written in Mission > Overlord deck..., on top of the standard cards.
## What it does is an ordinary effects list. It can be chosen for the hand (`in_deck`), comes with a LEADER (`leader`), or is added by an
## Overlord Cards effect.

@export var id: String = ""
@export var name_texts: Dictionary = {}
var name: String:
	get:
		return LText.pick(name_texts)
	set(value):
		LText.put(name_texts, value)
## What the overlord reads on their phone, and the table when the card is turned over.
@export var text_texts: Dictionary = {}
var text: String:
	get:
		return LText.pick(text_texts)
	set(value):
		LText.put(text_texts, value)
@export var cost: int = 1  ## XP, at the preparation (cards of a leader or added by an effect are free)
@export var types: Array[int] = []  ## Overlord.CardType values
@export var moment: int = 2  ## Overlord.Moment (MONSTER_START)
## The overlord chooses a hero with the card: that hero is the acting hero of the effects ([active_hero] in texts, "The acting hero" of a
## Monster Target effect, the hero a Test is about).
@export var asks_hero: bool = false
@export var in_deck: bool = true
## The name of a monster: the card is in the deck only while that monster is on the board and awake. "" = no leader.
@export var leader: String = ""
## Regroup does not bring it back.
@export var single_use: bool = false
## Can only be played while these hold (implicit AND).
@export var conditions: Array[Condition] = []
@export var effects: Array[Effect] = []


func label() -> String:
	return name if name != "" else "(unnamed card)"
