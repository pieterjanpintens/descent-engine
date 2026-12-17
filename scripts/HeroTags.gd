class_name HeroTags
extends RefCounted

## Hero placeholders in mission texts, turned into a real hero when the text is shown (MissionRuntime.hero_text()):
##   [Brynn/Galaden/Syrus]...[/Brynn/Galaden/Syrus]  the first hero of the list who is playing (none of them: hero 1)
##   [active_hero]...[/active_hero]                  the hero who did the action the text comes from (nobody: hero 1)
##   [other_hero]...[/other_hero]                    a hero who is NOT the active hero (the first in hero-number order); with nobody
##                                                   acting, hero 2 - for a reply to the hero who just acted
##   [hero1]...[/hero1], [hero2]...                  the heroes in the order given out at the start of the mission (MissionRuntime.hero_numbers);
##                                                   a number above the party size counts round again (hero3 with two heroes = hero 1)
##   [hero3/hero2/hero1]                             a list may also hold hero numbers (and active_hero): the first one that is
##                                                   there - in a list a number above the party size is skipped instead of counting
##                                                   round, so [hero3/hero1] is hero 3 with three or more heroes and hero 1 otherwise
## As a pair the words are spoken in that hero's voice (the tag becomes [Brynn]...[/Brynn], an ordinary voice tag); on its own, without
## a closing tag, the placeholder is replaced by the hero's NAME ("[active_hero] finds a key" -> "Kehli finds a key").
## A single hero's name ([Brynn]) is an ordinary voice tag, not a placeholder: that hero speaks even when not playing.
## Names in a list ignore case and allow one wrong letter ("bryn/galadan"); a part that matches no hero is skipped (Problems warns).

const ACTIVE := "active_hero"
const OTHER := "other_hero"
const TAG := "\\[([^\\[\\]\\n/][^\\[\\]\\n]*)\\]"  ## an opening tag; group 1 = the name
## The words of a pair up to its closing tag, never across another opening of the same tag: in "[active_hero] falls.\n\n
## [active_hero]Ouch.[/active_hero]" the first one is a name on its own and only the second starts the spoken part.
const PAIR_BODY := "((?:(?!\\[\\1\\])[\\s\\S])*?)\\[/\\1\\]"


## `party` = hero names in hero-number order (hero1 first); `actor` = the acting hero's name ("" = nobody).
static func resolve(text: String, party: Array[String], actor: String) -> String:
	if not text.contains("["):
		return text
	var pair := RegEx.create_from_string(TAG + PAIR_BODY)
	var out := ""
	var last := 0
	for found in pair.search_all(text):
		var name := found.get_string(1)
		if not is_placeholder(name):
			continue
		var hero := _hero_for(name, party, actor)
		out += text.substr(last, found.get_start() - last)
		var inner := found.get_string(2)
		out += ("[%s]%s[/%s]" % [hero, inner, hero]) if hero != "" else inner
		last = found.get_end()
	out += text.substr(last)
	# what is left: placeholders without a closing tag (-> the name) and stray closing tags (-> nothing)
	var single := RegEx.create_from_string("\\[(/?)([^\\[\\]\\n]+)\\]")
	var result := ""
	last = 0
	for found in single.search_all(out):
		var name := found.get_string(2)
		if not is_placeholder(name):
			continue
		result += out.substr(last, found.get_start() - last)
		if found.get_string(1) == "":
			result += _hero_for(name, party, actor)
		last = found.get_end()
	return result + out.substr(last)


static func is_placeholder(name: String) -> bool:
	var lower := name.strip_edges().to_lower()
	if lower == ACTIVE or lower == OTHER or _hero_number(lower) > 0:
		return true
	if not lower.contains("/"):
		return false
	for part in lower.split("/", false):
		if _list_part_known(part):
			return true
	return false


static func _list_part_known(part: String) -> bool:
	var lower := part.strip_edges().to_lower()
	return lower == ACTIVE or lower == OTHER or _hero_number(lower) > 0 or hero_name_for(lower) != ""


## True when `text` has any placeholder (as a pair or alone).
static func has_placeholder(text: String) -> bool:
	if not text.contains("["):
		return false
	for found in RegEx.create_from_string("\\[/?([^\\[\\]\\n]+)\\]").search_all(text):
		if is_placeholder(found.get_string(1)):
			return true
	return false


## True when `text` uses [active_hero] or [other_hero] (their heroes are only known when the text is shown).
static func has_active(text: String) -> bool:
	var lower := text.to_lower()
	return lower.contains(ACTIVE) or lower.contains(OTHER)


## The parts of hero lists in `text` that match no hero (for the Problems list).
static func unknown_names(text: String) -> Array[String]:
	var unknown: Array[String] = []
	if not text.contains("/"):
		return unknown
	for found in RegEx.create_from_string(TAG).search_all(text):
		var name := found.get_string(1)
		if not name.contains("/") or not is_placeholder(name):
			continue
		for part in name.split("/", false):
			if not _list_part_known(part) and not unknown.has(part.strip_edges()):
				unknown.append(part.strip_edges())
	return unknown


## The hero's name for a written name: exact (any case), else one letter off and only one hero that close. "" = no hero.
static func hero_name_for(written: String) -> String:
	var lower := written.strip_edges().to_lower()
	if lower == "":
		return ""
	var close := ""
	for hero in HeroCatalog.HERO_NAMES:
		if hero.to_lower() == lower:
			return hero
		if lower.length() >= 3 and _distance(lower, hero.to_lower()) <= 1:
			if close != "":
				return ""  # two heroes are that close: do not guess
			close = hero
	return close


## The hero a placeholder stands for ("active_hero", "other_hero", "hero2", a list) - also the value of the read-only variables
## active_hero / other_hero (MissionRuntime).
static func name_for(placeholder: String, party: Array[String], actor: String) -> String:
	return _hero_for(placeholder, party, actor)


static func _hero_for(name: String, party: Array[String], actor: String) -> String:
	var lower := name.strip_edges().to_lower()
	var first: String = party[0] if not party.is_empty() else ""
	if lower == ACTIVE:
		return actor if actor != "" else first
	if lower == OTHER:
		return _other(party, actor)
	var number := _hero_number(lower)
	if number > 0:
		return party[(number - 1) % party.size()] if not party.is_empty() else ""
	for part in lower.split("/", false):
		var piece := part.strip_edges()
		var index := _hero_number(piece)
		if index > 0:
			if index <= party.size():
				return party[index - 1]  # in a list: only a hero who is there
			continue
		if piece == ACTIVE:
			if actor != "":
				return actor
			continue
		if piece == OTHER:
			var other := _other(party, actor)
			if other != "" and other != (actor if actor != "" else first):
				return other
			continue
		var hero := hero_name_for(piece)
		if hero != "" and party.has(hero):
			return hero
	return first


## The first hero in hero-number order who is not the actor (nobody acting: not hero 1); a party of one has only that hero.
static func _other(party: Array[String], actor: String) -> String:
	var skip := actor if actor != "" else (party[0] if not party.is_empty() else "")
	for hero in party:
		if hero != skip:
			return hero
	return party[0] if not party.is_empty() else ""


static func _hero_number(lower: String) -> int:
	if not lower.begins_with("hero"):
		return 0
	var digits := lower.substr(4)
	return int(digits) if digits.is_valid_int() and int(digits) > 0 else 0


static func _distance(a: String, b: String) -> int:
	var previous: Array[int] = []
	for j in b.length() + 1:
		previous.append(j)
	for i in range(1, a.length() + 1):
		var current: Array[int] = [i]
		for j in range(1, b.length() + 1):
			var cost := 0 if a[i - 1] == b[j - 1] else 1
			current.append(mini(mini(current[j - 1] + 1, previous[j] + 1), previous[j - 1] + cost))
		previous = current
	return previous[b.length()]
