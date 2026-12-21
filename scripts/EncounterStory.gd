class_name EncounterStory
extends RefCounted

## The steps of an Encounter effect seen the way NarrativeWindow sees a campaign chapter (steps, title, step ids), so the same
## full-screen story editor edits both.

var effect: Effect

var steps: Array[NarrativeStep]:
	get:
		return effect.encounter_steps

var title: String:
	get:
		return effect.encounter_title if effect.encounter_title != "" else "Encounter"


func _init(p_effect: Effect) -> void:
	effect = p_effect


func new_step_id() -> String:
	return effect.encounter_new_step_id()


func find_step_index(step_id: String) -> int:
	if step_id == "":
		return -1
	for i in effect.encounter_steps.size():
		if effect.encounter_steps[i].id == step_id:
			return i
	return -1


func ensure_step_ids() -> void:
	for step in effect.encounter_steps:
		if step.id == "":
			step.id = effect.encounter_new_step_id()
