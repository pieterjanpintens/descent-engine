class_name NarrativeStep
extends Resource

## One screen of a narrative chapter: some story `text` and, optionally, a `question` the table answers by
## picking one of the `answers`. Without answers it is a plain page to read.

## Stable identity (CampaignChapter.new_step_id()) - what an answer's "go to step" points at, so reordering or deleting steps
## never retargets it.
@export var id: String = ""
@export var text_texts: Dictionary = {}
var text: String:
	get:
		return LText.pick(text_texts)
	set(value):
		LText.put(text_texts, value)
@export var question_texts: Dictionary = {}
var question: String:
	get:
		return LText.pick(question_texts)
	set(value):
		LText.put(question_texts, value)
## The step is only shown while all of these hold (implicit AND, over the campaign's variables, counting the answers
## already given in this story); empty = always.
@export var conditions: Array[Condition] = []
@export var answers: Array[NarrativeAnswer] = []
## Encounters only (Effect.Type.ENCOUNTER): a picture FILE's bytes (JPG, see Effect.encounter_picture_from_file()) that becomes the background
## when this step is shown, crossfading from the one before; empty = keep the picture that is showing. Campaign chapters use picture_file instead.
var picture: PackedByteArray:
	get:
		return StoredPicture.bytes_of(stored_picture)
	set(value):
		stored_picture = StoredPicture.of(value)
@export var stored_picture: StoredPicture
## Campaign chapters only: the same, as the name of a picture file in the campaign's folder (CampaignIO.import_story_picture()).
@export var picture_file: String = ""
