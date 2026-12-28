class_name CampaignIO
extends RefCounted

## Files of campaigns: one folder per campaign under user://campaigns/ holding
## campaign.tres, the mission files the chapters use and the acts' map images. Never
## instantiated.

const ROOT := "user://campaigns"
const FILE_NAME := "campaign.tres"
const SAVES_ROOT := "user://campaign_saves"
const DRAFT_FILE := "draft.json"
## Sub-folders of a campaign's save folder (never listed as save games): the previous state of each save, and saves of removed releases.
const BACKUP_DIR := "_backups"
const TEMP_DIR := "_tmp"
const REMOVED_DIR := "_removed"
## A book cover is trimmed to this 2:3 portrait ratio (and scaled to this size) when imported.
const COVER_SIZE := Vector2i(400, 600)


## A folder-safe key for a campaign name ("My Campaign!" -> "my_campaign").
static func key_for(campaign_name: String) -> String:
	var key := ""
	for character in campaign_name.strip_edges().to_lower():
		if (character >= "a" and character <= "z") or (character >= "0" and character <= "9"):
			key += character
		elif key != "" and not key.ends_with("_"):
			key += "_"
	return key.trim_suffix("_")


static func folder_path(folder: String) -> String:
	return "%s/%s" % [ROOT, folder]


## Whether `folder` is a frozen RELEASE: an installed package (one of the player's own releases or one from the community). A release is
## never written to - saves are bound to its exact content. Every other campaign folder is a draft the author may change.
static func is_release(folder: String) -> bool:
	return not CommunityLibrary.entry_for_path(folder_path(folder)).is_empty()


## The registry entry of release `folder` ({} for a draft).
static func release_entry(folder: String) -> Dictionary:
	return CommunityLibrary.entry_for_path(folder_path(folder))


## Small facts about a DRAFT, kept next to it (not packed into packages): {package_id, forked_from_id, forked_from_version}.
static func draft_info(folder: String) -> Dictionary:
	var path := "%s/%s" % [folder_path(folder), DRAFT_FILE]
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}


static func write_draft_info(folder: String, info: Dictionary) -> void:
	var file := FileAccess.open("%s/%s" % [folder_path(folder), DRAFT_FILE], FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(info, "\t"))
		file.close()


## Copies the release (or any campaign) `source` into a NEW draft called `new_name` and returns the new folder key ("" on failure).
## No save games are copied; the " (v1.0.0)" an install adds to the name is dropped.
static func fork(source: String, new_name: String) -> String:
	var base := key_for(new_name)
	if base == "":
		base = "campaign"
	var folder := base
	var number := 2
	while DirAccess.dir_exists_absolute(folder_path(folder)):
		folder = "%s_%d" % [base, number]
		number += 1
	DirAccess.make_dir_recursive_absolute(folder_path(folder))
	for file_name in DirAccess.get_files_at(folder_path(source)):
		if file_name == DRAFT_FILE:
			continue
		if DirAccess.copy_absolute("%s/%s" % [folder_path(source), file_name], "%s/%s" % [folder_path(folder), file_name]) != OK:
			push_error("Failed to copy %s while forking %s" % [file_name, source])
			return ""
	var campaign := load_campaign(folder)
	if campaign == null:
		return ""
	campaign.campaign_name = new_name
	if not save_campaign(campaign, folder):
		return ""
	var info := {}
	var entry := release_entry(source)
	if not entry.is_empty():
		info["forked_from_id"] = entry.get("id", "")
		info["forked_from_version"] = entry.get("version", "")
	write_draft_info(folder, info)
	return folder


## Every campaign folder that contains a campaign file, sorted.
static func folder_names() -> Array[String]:
	var names: Array[String] = []
	DirAccess.make_dir_recursive_absolute(ROOT)
	for folder in DirAccess.get_directories_at(ROOT):
		if FileAccess.file_exists("%s/%s" % [folder_path(folder), FILE_NAME]):
			names.append(folder)
	names.sort()
	return names


static func save_campaign(campaign: Campaign, folder: String) -> bool:
	if is_release(folder):
		push_error("Campaign %s is a release and is never changed - fork it to edit." % folder)
		return false
	DirAccess.make_dir_recursive_absolute(folder_path(folder))
	var err := ResourceSaver.save(campaign, "%s/%s" % [folder_path(folder), FILE_NAME])
	if err != OK:
		push_error("Failed to save campaign %s: %s" % [folder, error_string(err)])
	return err == OK


static func load_campaign(folder: String) -> Campaign:
	var path := "%s/%s" % [folder_path(folder), FILE_NAME]
	if not FileAccess.file_exists(path):
		return null
	var loaded: Resource = LText.load_file(path, "Campaign")
	return loaded as Campaign


## The file name (without extension) of a save game called `save_name`.
static func save_key(save_name: String) -> String:
	var key := key_for(save_name)
	return key if key != "" else "save"


static func saves_path(folder: String) -> String:
	return "%s/%s" % [SAVES_ROOT, folder]


## A campaign save game (progress): user://campaign_saves/<campaign folder>/<save key>.tres - a
## campaign can have several, one per playthrough.
static func save_state(state: CampaignState) -> bool:
	var folder_dir := saves_path(state.campaign_folder)
	var key := save_key(state.save_name)
	var target := "%s/%s.tres" % [folder_dir, key]
	DirAccess.make_dir_recursive_absolute("%s/%s" % [folder_dir, TEMP_DIR])
	DirAccess.make_dir_recursive_absolute("%s/%s" % [folder_dir, BACKUP_DIR])
	# written next to the real file first and moved into place, so a failed write never destroys the save; the state it replaces is kept
	var temp := "%s/%s/%s.tres" % [folder_dir, TEMP_DIR, key]
	var err := ResourceSaver.save(state, temp)
	if err != OK:
		push_error("Failed to save campaign progress %s: %s" % [state.campaign_folder, error_string(err)])
		return false
	if FileAccess.file_exists(target):
		DirAccess.copy_absolute(target, "%s/%s/%s.tres" % [folder_dir, BACKUP_DIR, key])
	if DirAccess.rename_absolute(temp, target) != OK:
		DirAccess.remove_absolute(target)
		err = DirAccess.rename_absolute(temp, target)
	if err != OK:
		push_error("Failed to move campaign progress into place %s: %s" % [target, error_string(err)])
	return err == OK


## The save game with file name `key` of campaign `folder`, or null if there is none. A save that can't be read falls back to
## the state it had before its last write.
static func load_state(folder: String, key: String) -> CampaignState:
	var path := "%s/%s.tres" % [saves_path(folder), key]
	if not FileAccess.file_exists(path):
		return null
	var state := LText.load_file(path, "CampaignState") as CampaignState
	if state == null:
		var backup := "%s/%s/%s.tres" % [saves_path(folder), BACKUP_DIR, key]
		if FileAccess.file_exists(backup):
			push_warning("Save %s could not be read - using its previous state." % path)
			state = LText.load_file(backup, "CampaignState") as CampaignState
	return state


## The file names (keys) of every save game of campaign `folder`, sorted.
static func save_keys(folder: String) -> Array[String]:
	var keys: Array[String] = []
	if not DirAccess.dir_exists_absolute(saves_path(folder)):
		return keys
	for file in DirAccess.get_files_at(saves_path(folder)):
		if file.ends_with(".tres"):
			keys.append(file.trim_suffix(".tres"))
	keys.sort()
	return keys


## Whether any campaign has a save game.
static func has_saves() -> bool:
	for folder in folder_names():
		if not save_keys(folder).is_empty():
			return true
	return false


## Moves every save game of `folder` out of the way (to _removed/<folder>/) instead of deleting them. Returns how many.
static func archive_saves(folder: String) -> int:
	var moved := 0
	var target := "%s/%s/%s" % [SAVES_ROOT, REMOVED_DIR, folder]
	for key in save_keys(folder):
		DirAccess.make_dir_recursive_absolute(target)
		if DirAccess.rename_absolute("%s/%s.tres" % [saves_path(folder), key], "%s/%s.tres" % [target, key]) == OK:
			moved += 1
	return moved


static func delete_state(folder: String, key: String) -> void:
	DirAccess.remove_absolute("%s/%s.tres" % [saves_path(folder), key])


## File names of the missions inside the campaign folder (every .tres except the campaign).
static func mission_files(folder: String) -> Array[String]:
	var files: Array[String] = []
	for file in DirAccess.get_files_at(folder_path(folder)):
		if file.ends_with(".tres") and file != FILE_NAME:
			files.append(file)
	files.sort()
	return files


## The variables a mission declares (MissionData.custom_variables) - empty when the file can't be read.
static func mission_variables(folder: String, mission_file: String) -> Array[MissionVariable]:
	if mission_file == "" or not FileAccess.file_exists("%s/%s" % [folder_path(folder), mission_file]):
		return []
	var mission := MissionIO.load_mission("%s/%s" % [folder_path(folder), mission_file])
	return mission.custom_variables if mission != null else []


## Problems with the mission <-> campaign variable rows (mission_outputs and mission_inputs) of every chapter
## and side quest of `campaign`: a mission variable the mission no longer declares, a campaign variable that
## is gone (or read-only where it is written), or the two having another type.
static func mission_link_problems(campaign: Campaign, folder: String) -> Array[String]:
	var found: Array[String] = []
	var targets: Array = []
	for act in campaign.acts:
		for chapter in act.chapters:
			targets.append(chapter)
	targets.append_array(campaign.side_quests)
	var writable := campaign.writable_variables()
	var readable := campaign.all_variables()
	for target in targets:
		if target.get("is_narrative") == true or (target.mission_outputs.is_empty() and target.mission_inputs.is_empty()):
			continue
		var declared := mission_variables(folder, target.mission_file)
		for output: MissionVariableMap in target.mission_outputs:
			found.append_array(_link_problem(target.title, "take over", output, declared, writable))
		for input: MissionVariableMap in target.mission_inputs:
			found.append_array(_link_problem(target.title, "give", input, declared, readable))
	return found


static func _link_problem(title: String, verb: String, link: MissionVariableMap, declared: Array[MissionVariable], campaign_side: Array[MissionVariable]) -> Array[String]:
	var source: MissionVariable
	for variable in declared:
		if variable.name == link.mission_variable:
			source = variable
	var destination: MissionVariable
	for variable in campaign_side:
		if variable.name == link.campaign_variable:
			destination = variable
	if source == null:
		return ["'%s' (%s): mission variable '%s' is not declared in its mission" % [title, verb, link.mission_variable]]
	if destination == null:
		return ["'%s' (%s): campaign variable '%s' does not exist" % [title, verb, link.campaign_variable]]
	if source.type != destination.type:
		return ["'%s' (%s): '%s' and '%s' have different types" % [title, verb, link.mission_variable, link.campaign_variable]]
	return []


## Copies a mission file into the campaign folder (so the campaign stays self-contained);
## returns the file name it got there, "" on failure. An existing file of that name is replaced.
static func import_mission(folder: String, source_path: String) -> String:
	if is_release(folder):
		return ""
	DirAccess.make_dir_recursive_absolute(folder_path(folder))
	var file_name := source_path.get_file()
	var err := DirAccess.copy_absolute(source_path, "%s/%s" % [folder_path(folder), file_name])
	if err != OK:
		push_error("Failed to copy mission %s: %s" % [source_path, error_string(err)])
		return ""
	return file_name


## Copies an image into the campaign folder as the map of an act; returns its file name.
static func import_map_image(folder: String, source_path: String, act_number: int) -> String:
	if is_release(folder):
		return ""
	DirAccess.make_dir_recursive_absolute(folder_path(folder))
	var file_name := "map_%d.%s" % [act_number, source_path.get_extension().to_lower()]
	var err := DirAccess.copy_absolute(source_path, "%s/%s" % [folder_path(folder), file_name])
	if err != OK:
		push_error("Failed to copy map image %s: %s" % [source_path, error_string(err)])
		return ""
	return file_name


## Imports `source_path` as the book cover of campaign `folder`: trimmed (centred) to the 2:3 cover ratio
## and scaled to COVER_SIZE, saved as cover.png. Returns the file name, "" on failure.
static func import_cover_image(folder: String, source_path: String) -> String:
	if is_release(folder):
		return ""
	var image := Image.load_from_file(source_path)
	if image == null or image.is_empty():
		return ""
	var target_ratio := float(COVER_SIZE.x) / float(COVER_SIZE.y)
	var crop := Vector2i(image.get_width(), image.get_height())
	if float(crop.x) / float(crop.y) > target_ratio:
		crop.x = int(round(crop.y * target_ratio))
	else:
		crop.y = int(round(crop.x / target_ratio))
	var origin := Vector2i((image.get_width() - crop.x) / 2, (image.get_height() - crop.y) / 2)
	var cover := image.get_region(Rect2i(origin, crop))
	cover.resize(COVER_SIZE.x, COVER_SIZE.y, Image.INTERPOLATE_LANCZOS)
	DirAccess.make_dir_recursive_absolute(folder_path(folder))
	if cover.save_png("%s/cover.png" % folder_path(folder)) != OK:
		return ""
	return "cover.png"


const STORY_PICTURE_PREFIX := "story_"

## Copies a picture into campaign `folder` as the background of a story step: scaled down to fit a full HD screen, as JPG. The name comes from
## the content, so the same picture used for several steps is one file. Returns the file name, "" on failure.
static func import_story_picture(folder: String, source_path: String) -> String:
	if folder == "" or is_release(folder):
		return ""
	var bytes := Effect.encounter_picture_from_file(source_path)
	if bytes.is_empty():
		return ""
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(bytes)
	var file_name := "%s%s.jpg" % [STORY_PICTURE_PREFIX, hashing.finish().hex_encode().left(12)]
	DirAccess.make_dir_recursive_absolute(folder_path(folder))
	var file := FileAccess.open("%s/%s" % [folder_path(folder), file_name], FileAccess.WRITE)
	if file == null or not file.store_buffer(bytes):
		return ""
	file.close()
	return file_name


## A story step's picture (NarrativeStep.picture_file) as a texture, null when there is none or it can't be read.
static func story_picture(folder: String, file_name: String) -> Texture2D:
	if file_name == "":
		return null
	var path := "%s/%s" % [folder_path(folder), file_name.get_file()]
	if not FileAccess.file_exists(path):
		return null
	var image := Effect.decode_picture(FileAccess.get_file_as_bytes(path))
	return ImageTexture.create_from_image(image) if image != null else null


## Story steps whose picture is no longer in the campaign folder (for the Problems list).
static func story_picture_problems(campaign: Campaign, folder: String) -> Array[String]:
	var problems: Array[String] = []
	for act in campaign.acts:
		for chapter in act.chapters:
			for index in chapter.steps.size():
				var picture := chapter.steps[index].picture_file
				if picture != "" and not FileAccess.file_exists("%s/%s" % [folder_path(folder), picture.get_file()]):
					problems.append("%s: the background picture of step %d of \"%s\" is missing." % [act.act_name, index + 1, chapter.title])
	return problems


## An image file inside the campaign folder (a map, a cover) as a texture, or null when there is none /
## it can't be read.
static func image_texture(folder: String, file_name: String) -> Texture2D:
	if file_name == "":
		return null
	var image := Image.load_from_file("%s/%s" % [folder_path(folder), file_name])
	return ImageTexture.create_from_image(image) if image != null else null
