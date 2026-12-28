class_name StoredPicture
extends Resource

## A picture FILE's bytes kept inside a mission (an encounter's or a story step's background, an ally's portrait). A resource of its own so that
## several places can hold the SAME one: Godot then writes it to the mission file once. share() makes equal pictures one and the same before a
## mission is saved. The bytes are never changed after of() - another picture is another StoredPicture.

@export var data: PackedByteArray = PackedByteArray()


static func of(bytes: PackedByteArray) -> StoredPicture:
	if bytes.is_empty():
		return null
	var picture := StoredPicture.new()
	picture.data = bytes
	return picture


static func bytes_of(picture: StoredPicture) -> PackedByteArray:
	return picture.data if picture != null else PackedByteArray()


## Lets every place of the mission with an equal picture hold one and the same.
static func share(mission: MissionData) -> void:
	var known := {}  # hash -> StoredPicture
	var one := func(picture: StoredPicture) -> StoredPicture:
		if picture == null or picture.data.is_empty():
			return null
		var key := _hash(picture.data)
		if not known.has(key):
			known[key] = picture
		return known[key]
	for effect in mission.all_effects():
		effect.encounter_picture = one.call(effect.encounter_picture)
		for step in effect.encounter_steps:
			step.stored_picture = one.call(step.stored_picture)
		if effect.ally != null:
			effect.ally.stored_picture = one.call(effect.ally.stored_picture)
	for ally in mission.allies:
		ally.stored_picture = one.call(ally.stored_picture)


## The encounter backgrounds of the mission (openings and steps) that show `bytes`: one Callable(new_bytes) per place that replaces it.
static func backgrounds_with(mission: MissionData, bytes: PackedByteArray) -> Array[Callable]:
	var places: Array[Callable] = []
	if mission == null or bytes.is_empty():
		return places
	for effect in mission.all_effects():
		if effect.encounter_image == bytes:
			places.append(func(new_bytes: PackedByteArray): effect.encounter_image = new_bytes)
		for step in effect.encounter_steps:
			if step.picture == bytes:
				places.append(func(new_bytes: PackedByteArray): step.picture = new_bytes)
	return places


static func _hash(bytes: PackedByteArray) -> String:
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(bytes)
	return hashing.finish().hex_encode()


## Asks whether a new picture goes only `here` or also in the `others` places that show the old one; `apply` gets true for everywhere.
## Without other places it just applies.
static func ask_where(host: Node, others: int, apply: Callable) -> void:
	if others <= 0:
		apply.call(false)
		return
	var question := ConfirmationDialog.new()
	question.title = "Replace the picture"
	question.dialog_text = "The old picture is also used in %d other place%s.\nReplace it there too?" % [others, "" if others == 1 else "s"]
	question.ok_button_text = "Replace everywhere"
	question.cancel_button_text = "Cancel"
	question.add_button("Only here", true, "here")
	question.confirmed.connect(func():
		question.queue_free()
		apply.call(true))
	question.custom_action.connect(func(_action: StringName):
		question.queue_free()
		apply.call(false))
	question.canceled.connect(question.queue_free)
	host.add_child(question)
	question.popup_centered()
