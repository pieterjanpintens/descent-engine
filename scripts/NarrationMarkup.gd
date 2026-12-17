class_name NarrationMarkup
extends RefCounted

## Story text can hand parts of itself to characters: `He said [Donal]"Take the key."[/Donal] and left.`
## The tag name is a NarratorCharacter's name (exact spelling and case). Every matching pair of tags is stripped from
## what is shown; a pair whose name is no character's is a throwaway character - the Narrator gives it a voice of its
## own, chosen from its name.
## A square bracket without a matching closing tag stays plain text. Untagged text belongs to the story teller.
## Never instantiated.

## A tag pair: [Name]words[/Name]; the words never run across another opening of the same tag (a bare "[Name]" before it stays text).
const TAG_PAIR := "\\[([^\\[\\]/]+)\\]((?:(?!\\[\\1\\])[\\s\\S])*?)\\[/\\1\\]"


## Pieces in reading order: {"speaker": NarratorCharacter (null = the story teller or an undefined name), "name": the tag name
## ("" for untagged text), "text": String}.
static func segments(text: String, characters: Array[NarratorCharacter]) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var regex := RegEx.new()
	regex.compile(TAG_PAIR)
	var cursor := 0
	for match in regex.search_all(text):
		_add(found, null, "", text.substr(cursor, match.get_start() - cursor))
		_add(found, _find(match.get_string(1), characters), match.get_string(1), match.get_string(2))
		cursor = match.get_end()
	_add(found, null, "", text.substr(cursor))
	return found


## The text without the tags of known characters - what is shown. Icon tags ("[health dial]") become the game's icons
## when its icon font was imported (GameIcons).
## `speaker_names` false = never the speaker's name in front (e.g. for matching spoken answers).
static func plain(text: String, characters: Array[NarratorCharacter], speaker_names: bool = true) -> String:
	text = without_pauses(text)
	if not text.contains("["):
		return text
	return GameIcons.apply(_untagged(text, speaker_names))


## "(pause)", "(pause 2)", "(pause 0.5s)" (any case): a silence for the narrator, never shown to the players.
const PAUSE_PATTERN := "(?i)\\(\\s*pause(?:\\s+(\\d+(?:[.,]\\d+)?)\\s*s?)?\\s*\\)"
const PAUSE_DEFAULT := 1.0
const PAUSE_MAX := 10.0


## `text` with the pause markers taken out (and the spaces before them, so "Yes. (pause) No." reads "Yes. No.").
static func without_pauses(text: String) -> String:
	if not text.containsn("pause"):
		return text
	return RegEx.create_from_string("[ \\t]*" + PAUSE_PATTERN).sub(text, "", true)


## `text` cut at its pause markers: Strings (the text between) and floats (seconds of silence), in order.
static func pause_parts(text: String) -> Array:
	var parts: Array = []
	if not text.containsn("pause"):
		return [text]
	var cursor := 0
	for found in RegEx.create_from_string(PAUSE_PATTERN).search_all(text):
		parts.append(text.substr(cursor, found.get_start() - cursor))
		var seconds := PAUSE_DEFAULT
		if found.get_string(1) != "":
			seconds = clampf(found.get_string(1).replace(",", ".").to_float(), 0.1, PAUSE_MAX)
		parts.append(seconds)
		cursor = found.get_end()
	parts.append(text.substr(cursor))
	return parts


## The tags taken out. With PlayerSettings.show_speaker_names a spoken part that starts a line gets its speaker's name in front
## ("Brynn: They haven't noticed us."), so a player who cannot hear the voices still knows who says what - also a part that
## follows another spoken part on the same line; a part in the middle of a sentence ('He said [Donal]"Take it."[/Donal]') gets
## none - the sentence around it already says who speaks.
static func _untagged(text: String, speaker_names: bool = true) -> String:
	var parts := PackedStringArray()
	var cursor := 0
	var regex := RegEx.new()
	regex.compile(TAG_PAIR)
	var labels := speaker_names and PlayerSettings.show_speaker_names
	for match in regex.search_all(text):
		var between := text.substr(cursor, match.get_start() - cursor)
		parts.append(between)
		var spoken := match.get_string(2)
		var follows_speech := cursor > 0 and between.strip_edges() == ""  # right after another spoken part: a new speaker
		if labels and (_starts_line(text, match.get_start()) or follows_speech) and spoken.strip_edges() != "":
			spoken = TranslationServer.translate("%s:") % speaker_label(match.get_string(1)) + " " + spoken.strip_edges(true, false)
		parts.append(spoken)
		cursor = match.get_end()
	parts.append(text.substr(cursor))
	return "".join(parts)


## How a tag name is shown as the speaker: the M / F voice prefix of a throwaway character dropped ("MGuard" -> "Guard"),
## underscores as spaces, the first letter a capital ("highpriestess" -> "Highpriestess").
static func speaker_label(tag_name: String) -> String:
	var shown := tag_name.strip_edges().replace("_", " ")
	if shown.length() > 1 and (shown[0] == "M" or shown[0] == "F") and shown[1] == shown[1].to_upper() and shown[1] != shown[1].to_lower():
		shown = shown.substr(1)
	return shown.left(1).to_upper() + shown.substr(1)


static func _starts_line(text: String, at: int) -> bool:
	var line_start := text.rfind("\n", at - 1) + 1 if at > 0 else 0
	return text.substr(line_start, at - line_start).strip_edges() == ""


## The names used in tags in `text` (each once, in order).
static func tag_names(text: String) -> Array[String]:
	var found: Array[String] = []
	var regex := RegEx.new()
	regex.compile(TAG_PAIR)
	for match in regex.search_all(text):
		var tag_name := match.get_string(1)
		if not found.has(tag_name):
			found.append(tag_name)
	return found


static func _find(character_name: String, characters: Array[NarratorCharacter]) -> NarratorCharacter:
	for character in characters:
		if character.character_name == character_name:
			return character
	return null


static func _add(into: Array[Dictionary], speaker: NarratorCharacter, tag_name: String, text: String) -> void:
	if text.strip_edges() != "":
		into.append({"speaker": speaker, "name": tag_name, "text": text})
