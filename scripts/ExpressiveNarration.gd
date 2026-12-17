class_name ExpressiveNarration
extends RefCounted

## Planning for the expressive narration (Chatterbox, see ChatterboxEngine): what to render and where it is cached. Static, no scene
## nodes, so the narrator (when it speaks) and a background pre-render (everything a mission can say) plan exactly the same clips.
##
## A narrated text is read sentence by sentence: every sentence is one CLIP, rendered once and kept in the cache
## (user://narration_cache/chatterbox/), and played with a short silence between sentences (SENTENCE_GAP) - Chatterbox on its own
## speaks faster than Piper, pauses between sentences give it the calmer pace of a story teller. An author's "(pause)" adds a longer
## silence (NarrationMarkup.pause_parts). The round-bracket hints set the emotion of the text after them, until the next hint or the
## end of the PARAGRAPH: "(hushed)" is calm and slow, "(feverish)" intense (MOODS). Per paragraph so a long message read page by page
## (MessagePages breaks between paragraphs where it can) gets the same clips as the whole text planned at once. A clip's key covers everything that changes the
## sound (text, voice, language, emotion), so an edited sentence is rendered again on its own and the rest stays cached.

const CACHE_DIR := "user://narration_cache/chatterbox/"
const REF_DIR := "user://narration_cache/chatterbox/refs/"
## Voices recorded by players (VoiceRecordDialog): "rec_..." ids, used instead of a Piper sample. Never packaged or shared.
const RECORDED_DIR := "user://narration_cache/recorded/"
const KEY_VERSION := "cb2"  ## bump when the rendering changes in a way the cached audio should not survive
const SENTENCE_GAP := 0.55
const PARAGRAPH_GAP := 0.9
const LONG_SENTENCE := 300  ## longer sentences are cut at commas / semicolons, the model drifts on very long input

## [words in the hint, exaggeration, cfg_weight] - the first match wins. Exaggeration = intensity; a lower cfg_weight = slower pacing.
const MOODS := [
	[["feverish", "frantic", "rising", "laugh", "quickening", "excited", "shout", "furious", "angry", "panic", "scream"], 0.95, 0.3],
	[["hushed", "whisper", "soundless", "low", "reverent", "trembling", "breath", "soft", "sad", "tired", "weak", "afraid"], 0.35, 0.3],
	[["cold", "silence", "steady", "steadier", "thoughtful", "darker", "flat", "calm", "grim"], 0.4, 0.45],
	[["warm", "warmly", "kind", "gentle", "fond"], 0.6, 0.5],
	[["proud", "commanding", "loud", "bold", "triumphant"], 0.75, 0.4],
]
const DEFAULT_MOOD := [0.5, 0.45]


## [exaggeration, cfg] for a hint's text, or [] when it names no mood (an acting note like "(Lie)" keeps the current one).
static func mood_for(hint: String) -> Array:
	var lower := hint.to_lower()
	for mood in MOODS:
		for word in mood[0]:
			if RegEx.create_from_string("\\b%s\\b" % word).search(lower) != null:
				return [mood[1], mood[2]]
	return []


## Items to play for voice-resolved pieces ([{"voice": voice dictionary, "text": raw text of the piece}] - Narrator.pieces()):
## {"clip": {...}} for a sentence, a float for a silence in seconds. A clip: text, lang, voice_id, model, speaker (the Piper voice it
## copies), exaggeration, cfg, key, path.
static func items(pieces: Array, lang: String) -> Array:
	var result: Array = []
	for piece in pieces:
		var voice: Dictionary = piece["voice"]
		var recording := str(piece.get("recording", ""))
		if recording != "" and FileAccess.file_exists(ref_path(recording, lang)):
			voice = voice.duplicate()
			voice["id"] = recording  # the recording is copied instead of the Piper voice (which still reads until it's rendered)
		for paragraph in RegEx.create_from_string("\\n\\s*\\n").sub(str(piece["text"]), "\u0001", true).split("\u0001"):
			_add_silence(result, PARAGRAPH_GAP)
			var mood: Array = DEFAULT_MOOD
			for part in NarrationMarkup.pause_parts(paragraph):
				if part is float:
					_add_silence(result, part)
					continue
				var cursor := 0
				var text := str(part)
				for hint in RegEx.create_from_string("\\(([^()]*)\\)").search_all(text):
					_add_sentences(result, text.substr(cursor, hint.get_start() - cursor), voice, lang, mood)
					var found := mood_for(hint.get_string(1))
					if not found.is_empty():
						mood = found
					cursor = hint.get_end()
				_add_sentences(result, text.substr(cursor), voice, lang, mood)
	while not result.is_empty() and result[-1] is float:
		result.pop_back()
	return result


## The clips among `items`.
static func clips(planned: Array) -> Array:
	var found: Array = []
	for item in planned:
		if item is Dictionary:
			found.append(item["clip"])
	return found


## Every clip of `planned` is in the cache.
static func all_cached(planned: Array) -> bool:
	for clip in clips(planned):
		if not FileAccess.file_exists(clip["path"]):
			return false
	return not clips(planned).is_empty()


## The wav of a voice for Chatterbox to copy: a player's recording, or for a Piper voice a RELAY sample (ChatterboxEngine makes it before
## the first clip of that voice): Piper reads ref_text() (piper_ref_path()), then Chatterbox reads relay_text() copying that, and its
## reading is what every clip copies - it keeps the voice's sound but takes Chatterbox's livelier delivery instead of Piper's flat one
## (compared by ear 2026-12-17: clearly better than copying the Piper sample, or a longer Piper sample, directly).
static func ref_path(voice_id: String, lang: String) -> String:
	if is_recording(voice_id):
		return RECORDED_DIR + voice_id.validate_filename() + ".wav"
	return REF_DIR + "%s_%s_relay.wav" % [lang, voice_id.validate_filename()]


## The plain Piper reading of ref_text() for a Piper voice, the first step of its relay sample.
static func piper_ref_path(voice_id: String, lang: String) -> String:
	return REF_DIR + "%s_%s.wav" % [lang, voice_id.validate_filename()]


static func is_recording(voice_id: String) -> bool:
	return voice_id.begins_with("rec_")


## What a player reads aloud to record a voice (VoiceRecordDialog).
static func reading_text(lang: String) -> String:
	return NarratorVoices.teller_sample_line(lang) + " " + NarratorVoices.sample_line(lang)


## What the reference clip says: a few calm sentences, long enough (about 8-10 s) for the voice to be copied well.
static func ref_text(lang: String) -> String:
	return NarratorVoices.teller_sample_line(lang) + " " + NarratorVoices.sample_line(lang) + " " + NarratorVoices.teller_sample_line(lang)


## What Chatterbox reads (copying the Piper sample) to make the relay sample: about 20 s, with questions, an exclamation and a change of
## mood, so the copied delivery is not flat.
const RELAY_TEXTS := {
	"en": "Listen closely, because I will only say this once. The road north was quiet, far too quiet, and nobody in the village would tell us why. Did they truly not know? Or were they afraid? I think they were afraid. And honestly, after what we found in that cellar, so am I. But we keep going. We always keep going!",
	"es": "Escuchad bien, porque solo lo diré una vez. El camino hacia el norte estaba tranquilo, demasiado tranquilo, y nadie en el pueblo quiso decirnos por qué. ¿De verdad no lo sabían? ¿O tenían miedo? Creo que tenían miedo. Y sinceramente, después de lo que encontramos en aquella bodega, yo también. Pero seguimos adelante. ¡Siempre seguimos adelante!",
	"nl": "Luister goed, want ik zeg dit maar één keer. De weg naar het noorden was stil, veel te stil, en niemand in het dorp wilde ons vertellen waarom. Wisten ze het echt niet? Of waren ze bang? Ik denk dat ze bang waren. En eerlijk gezegd, na wat we in die kelder vonden, ben ik het ook. Maar we gaan door. We gaan altijd door!",
	"de": "Hört gut zu, denn ich sage das nur einmal. Die Straße nach Norden war ruhig, viel zu ruhig, und niemand im Dorf wollte uns sagen, warum. Wussten sie es wirklich nicht? Oder hatten sie Angst? Ich glaube, sie hatten Angst. Und ehrlich gesagt, nach dem, was wir in diesem Keller gefunden haben, habe ich sie auch. Aber wir machen weiter. Wir machen immer weiter!",
	"fr": "Écoutez bien, car je ne le dirai qu'une fois. La route du nord était calme, bien trop calme, et personne au village n'a voulu nous dire pourquoi. Ne savaient-ils vraiment rien ? Ou avaient-ils peur ? Je crois qu'ils avaient peur. Et honnêtement, après ce que nous avons trouvé dans cette cave, moi aussi. Mais nous continuons. Nous continuons toujours !",
}
const RELAY_EXAGGERATION := 0.6
const RELAY_CFG := 0.4


static func relay_text(lang: String) -> String:
	return str(RELAY_TEXTS.get(lang, ref_text(lang)))


static func _add_silence(result: Array, seconds: float) -> void:
	if result.is_empty():
		return
	if result[-1] is float:
		result[-1] = maxf(result[-1], seconds)
	else:
		result.append(seconds)


static func _add_sentences(result: Array, text: String, voice: Dictionary, lang: String, mood: Array) -> void:
	var spoken := GameIcons.spoken(text, LogText.ui_locale_for(lang))
	spoken = " ".join(spoken.replace("\r", " ").replace("\n", " ").replace("\t", " ").split(" ", false))
	for sentence in _sentences(spoken):
		if not result.is_empty() and result[-1] is Dictionary:
			result.append(SENTENCE_GAP)
		result.append({"clip": _clip(sentence, voice, lang, mood)})


## `text` cut after . ! ? (and a closing quote / bracket), very long sentences also at , ; :
static func _sentences(text: String) -> Array[String]:
	var found: Array[String] = []
	var cursor := 0
	for end in RegEx.create_from_string("[.!?…]+[\"'”’)\\]]*\\s+").search_all(text):
		_add_sentence(found, text.substr(cursor, end.get_end() - cursor))
		cursor = end.get_end()
	_add_sentence(found, text.substr(cursor))
	return found


static func _add_sentence(found: Array[String], sentence: String) -> void:
	sentence = sentence.strip_edges()
	if sentence == "" or RegEx.create_from_string("[\\p{L}\\p{N}]").search(sentence) == null:
		return
	if sentence.length() <= LONG_SENTENCE:
		found.append(sentence)
		return
	var chunk := ""
	for part in RegEx.create_from_string("[^,;:]+[,;:]?\\s*").search_all(sentence):
		if chunk != "" and chunk.length() + part.get_string().length() > LONG_SENTENCE:
			found.append(chunk.strip_edges())
			chunk = ""
		chunk += part.get_string()
	if chunk.strip_edges() != "":
		found.append(chunk.strip_edges())


static func _clip(sentence: String, voice: Dictionary, lang: String, mood: Array) -> Dictionary:
	var voice_id := str(voice.get("id", NarratorVoices.BASE_ID))
	var key := ("%s|%s|%s|%.2f|%.2f|%s" % [KEY_VERSION, lang, voice_id, mood[0], mood[1], sentence]).sha256_text()
	return {
		"text": sentence, "lang": lang, "voice_id": voice_id, "model": str(voice.get("model", "")),
		"speaker": int(voice.get("speaker", -1)), "exaggeration": mood[0], "cfg": mood[1], "key": key,
		"path": CACHE_DIR + key.substr(0, 2) + "/" + key + ".wav",
	}
