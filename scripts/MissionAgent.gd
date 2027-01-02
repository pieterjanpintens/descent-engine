class_name MissionAgent
extends Node

## The mission assistant's conversation: the author says what should happen ("when they open the gate, spawn three wolves at the back"), the AI
## answers with a few words and a list of changes, and the changes are carried out on the mission in the editor as ONE undo step. It wires
## what the author drew; StageGenerator is the one that makes maps. MissionAgentPanel is the window around it.
##
## What the AI knows comes from the same guide a standalone agent reads (data/agent/mission_agent.md), with the section about editing the
## file replaced by data/agent/in_editor.md (the list of changes, MissionWiring). Every answer is first tried on a COPY of the mission; mistakes
## and new entries for the Problems list go back to the AI, up to MAX_ATTEMPTS times. Nothing is sent unless the author says something.

const GUIDE := "res://data/agent/mission_agent.md"
const PROTOCOL := "res://data/agent/in_editor.md"
const UNDO_LABEL := "Assistant: "
const MAX_TOKENS := 8000
const MAX_ATTEMPTS := 3
const TIMEOUT_SEC := 180.0
const MAX_HISTORY := 16  ## lines of the conversation that are sent along

var layered_map: LayeredMap
var operation_history: OperationHistory
var creator_controller: CreatorController  ## what is selected; may be null
## Tests give this a stub that overrides ask().
var client: AiClient
var on_status: Callable = Callable()  ## (text) - what it is doing

var history: Array[String] = []  ## "Author: ..." / "You: ..."

var _busy := false
var _cancelled := false


func is_busy() -> bool:
	return _busy


func cancel() -> void:
	_cancelled = true
	if client != null:
		client.cancel()


func forget() -> void:
	history.clear()


## One thing the author says. Returns {ok, say, done: [what was changed], problems: [new remarks of the checker], error, cancelled}.
func send(text: String) -> Dictionary:
	var said := text.strip_edges()
	if _busy:
		return _failure("Still working on the last question.")
	if said == "" or layered_map == null or layered_map.mission == null:
		return _failure("")
	if client == null:
		client = AiClient.new()
		client.timeout_sec = TIMEOUT_SEC
		add_child(client)
	_busy = true
	_cancelled = false
	var result := await _converse(said)
	_busy = false
	if result["ok"]:
		history.append("Author: " + said)
		var carried_out := " [changed: %s]" % "; ".join(result["done"]) if not (result["done"] as Array).is_empty() else ""
		history.append("You: " + str(result["say"]) + carried_out)
		while history.size() > MAX_HISTORY:
			history.pop_front()
	return result


func _converse(said: String) -> Dictionary:
	var system := system_prompt()
	var feedback := ""
	var told := {}  # checker remarks the AI has seen already: answering the same again means "that is intended"
	var last_problem := ""
	for attempt in MAX_ATTEMPTS:
		if on_status.is_valid():
			on_status.call("Thinking…" if attempt == 0 else "Correcting a mistake…")
		var selected := _selected()
		var digest := MissionDigest.describe(layered_map.mission, selected)
		var answer := await client.ask(system, user_prompt(digest, said, feedback), MAX_TOKENS)
		if _cancelled or answer.get("cancelled", false):
			var stopped := _failure("Stopped.")
			stopped["cancelled"] = true
			return stopped
		if not answer["ok"]:
			return _failure(str(answer["error"]))
		var raw := str(answer["text"])
		var parsed := parse_answer(raw)
		if parsed.is_empty():
			last_problem = "the answer could not be read"
			feedback = _feedback(raw, ["It was not one JSON object with \"say\" and \"changes\"."])
			continue
		var changes: Array = parsed["changes"]
		if changes.is_empty():
			return _success(parsed["say"], [], [])
		if changes.size() == 1 and typeof(changes[0]) == TYPE_DICTIONARY and changes[0].get("op", "") == "undo":
			if undo():
				return _success(parsed["say"], ["took back the last change"], [])
			return _success("The last step in the editor was not mine, so I left it. Use Edit > Undo for your own steps.", [], [])
		if MissionDigest.describe(layered_map.mission, selected) != digest:
			last_problem = "the mission changed while I was thinking"
			feedback = _feedback(raw, ["The author changed the mission in the meantime. Look at it again, as it is above."])
			continue
		var trial: MissionData = layered_map.mission.duplicate(true)
		var before := MissionWiring.problems(trial)
		var outcome := MissionWiring.apply(trial, changes)
		var errors: Array = outcome["errors"]
		if not errors.is_empty():
			last_problem = str(errors[0])
			feedback = _feedback(raw, errors)
			continue
		var fresh := MissionWiring.new_problems(before, MissionWiring.problems(trial))
		var unseen := fresh.filter(func(issue: Dictionary) -> bool: return not told.has(issue["message"]))
		if not unseen.is_empty() and attempt < MAX_ATTEMPTS - 1:
			for issue: Dictionary in fresh:
				told[issue["message"]] = true
			feedback = _feedback(raw, unseen.map(func(issue: Dictionary) -> String: return "%s: %s" % [issue["severity"], issue["message"]]))
			continue
		var broken := MissionWiring.reference_problems(trial).filter(func(problem: String) -> bool:
			return fresh.any(func(issue: Dictionary) -> bool: return issue["message"] == problem))
		if not broken.is_empty():
			last_problem = broken[0]
			break
		_carry_out(changes, outcome["summary"])
		return _success(parsed["say"], outcome["summary"], fresh)
	return _failure("I could not work that out (%s). Nothing was changed. Could you say it in another way?" % last_problem)


func _carry_out(changes: Array, summary: Array) -> void:
	var mission := layered_map.mission
	var label := UNDO_LABEL + str(summary[0] if not summary.is_empty() else "change").left(60)
	operation_history.record(label, func(): MissionWiring.apply(mission, changes))
	layered_map.notify_objects_changed()


## Takes back the last step when it was one of the assistant's.
func undo() -> bool:
	if not can_undo():
		return false
	operation_history.undo()
	return true


func can_undo() -> bool:
	return operation_history != null and operation_history.next_undo_label().begins_with(UNDO_LABEL)


func _selected() -> Array[String]:
	return creator_controller.selected_ids.duplicate() if creator_controller != null else [] as Array[String]


# ---------------------------------------------------------------- the texts

## The guide with its section about the mission file ("## 9.") replaced by the one about the list of changes.
static func system_prompt() -> String:
	var guide := FileAccess.get_file_as_string(GUIDE).replace("\r\n", "\n")
	var start := guide.find("\n## 9. ")
	var end := guide.find("\n## 10. ")
	if start == -1 or end == -1:
		push_warning("MissionAgent: %s no longer has the sections 9 and 10" % GUIDE)
		return guide + "\n\n" + FileAccess.get_file_as_string(PROTOCOL)
	return guide.left(start + 1) + FileAccess.get_file_as_string(PROTOCOL).replace("\r\n", "\n") + "\n" + guide.substr(end + 1)


func user_prompt(digest: String, said: String, feedback: String) -> String:
	var parts: Array[String] = ["THE MISSION AS IT IS NOW\n\n" + digest, "MONSTER TEMPLATES: " + MissionDigest.templates()]
	if not history.is_empty():
		parts.append("THE CONVERSATION SO FAR\n" + "\n".join(history))
	parts.append("THE AUTHOR SAYS\n" + said)
	if feedback != "":
		parts.append(feedback)
	parts.append("Answer with one JSON object: {\"say\": ..., \"changes\": [...]}")
	return "\n\n".join(parts)


static func _feedback(raw: String, problems: Array) -> String:
	return "YOUR ANSWER TO THIS WAS\n%s\n\nNothing has been changed yet, because:\n- %s\nAnswer again with the complete, corrected JSON object." % [
		raw.left(12000), "\n- ".join(problems)]


## {say, changes} from the AI's answer, {} when it cannot be read. Plain words without any JSON are an answer without changes.
static func parse_answer(raw: String) -> Dictionary:
	var text := raw.strip_edges()
	var first := text.find("{")
	var last := text.rfind("}")
	if first == -1:
		return {"say": text, "changes": []} if text != "" else {}
	var parser := JSON.new()  # not JSON.parse_string(): that prints an engine error for every mistake
	if last <= first or parser.parse(text.substr(first, last - first + 1)) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return {}
	var data: Dictionary = parser.data
	if typeof(data.get("say", null)) != TYPE_STRING or typeof(data.get("changes", [])) != TYPE_ARRAY:
		return {}
	return {"say": str(data["say"]).strip_edges(), "changes": data.get("changes", [])}


static func _success(say: String, done: Array, problems: Array) -> Dictionary:
	return {"ok": true, "say": say, "done": done, "problems": problems, "error": "", "cancelled": false}


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "say": "", "done": [], "problems": [], "error": message, "cancelled": false}
