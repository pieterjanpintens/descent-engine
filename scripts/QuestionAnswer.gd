class_name QuestionAnswer
extends Resource

## One of the options of an Ask Question effect that offers a list instead of Yes / No (Effect.answers): the text of its button (may use
## the question's $1, $2...) and what happens when the table picks it.

@export var text_texts: Dictionary = {}
var text: String:
	get:
		return LText.pick(text_texts)
	set(value):
		LText.put(text_texts, value)
@export var effects: Array[Effect] = []
## The story bot always picks this option (at most one per question; none = at random). The game ignores it.
@export var bot_default: bool = false
