class_name ExpressivePrerender
extends RefCounted

## Fills the expressive-voice cache ahead of time (ChatterboxEngine renders in the background): every text the game can read aloud
## here is planned exactly as the narrator would (Narrator.expressive_clips()) and queued, the nearest first. Opening a screen REPLACES
## what an earlier screen queued (ChatterboxEngine.set_background()), so a mission never waits behind the rest of the campaign.
## Sentences with $1-style variables are left out (their words are only known when shown); they are read by Piper.
## Gear menu > "Prepare all voices" queues a whole campaign (prepare_campaign()).
##
## Order - a mission (queue_mission()): what the first stage can show (messages of round triggers and of the first objectives, the
## descriptions and action messages of props that are shown or in a starting stage), then everything else - each part nearest to the
## hero start squares first (mission_order()). A campaign save game
## (queue_campaign()): the introductions and the stories of what can be played now, the opening of those missions, the rest of the
## act, the rest of those missions, the later acts. Both return the FIRST part's clips: VoicePrepScreen waits for them before the
## mission / campaign starts. Nothing happens unless narration and the expressive voices are on.


static func active() -> bool:
	return Narrator.is_enabled() and ChatterboxEngine.is_active()


## The clips of `texts` read with `characters`. `fits` (optional, PlayerDialog's page check): long texts are also planned as the pages
## they are shown in. `versions` (optional, Callable(text) -> Array[String]) turns a text with hero placeholders into the versions it
## can be shown as (mission_versions(), all_hero_versions()); without it such texts are left out. A sentence with a $1-style variable
## is left out (its words are only known when shown) - the other sentences of the text are planned: the cache is per sentence.
static func plan(texts: Array[String], characters: Array[NarratorCharacter], fits: Callable = Callable(), versions: Callable = Callable()) -> Array:
	var clips: Array = []
	if not active():
		return clips
	var variable := RegEx.create_from_string("\\$\\d")
	for raw in texts:
		var shown: Array = [raw] if not HeroTags.has_placeholder(raw) else (versions.call(raw) if versions.is_valid() else [])
		for text: String in shown:
			var planned := Narrator.expressive_clips(text, characters)
			if fits.is_valid():
				var pages := MessagePages.split(text, fits)
				if pages.size() > 1:
					for page in pages:
						planned.append_array(Narrator.expressive_clips(page, characters))
			for clip in planned:
				if variable.search(str(clip["text"])) == null:
					clips.append(clip)
	return clips


## The versions of a text as a mission with this party shows it (MissionRuntime.hero_text as `heroes`): one, or one per acting hero
## when it has [active_hero] / [other_hero].
static func mission_versions(heroes: Callable, party: Array[String]) -> Callable:
	return func(raw: String) -> Array:
		if not HeroTags.has_active(raw):
			return [heroes.call(raw, "")]
		var found: Array = []
		for actor in party:
			var version: String = heroes.call(raw, actor)
			if not found.has(version):
				found.append(version)
		return found


## The versions of a text for a party that is not known yet ("Prepare all voices"): the six heroes in turn as hero 1 / the acting
## hero, the next one as hero 2 / the other hero (and so on round the list). Every hero gets every role once, so every line a hero
## speaks is covered; a narrator sentence naming two heroes only for neighbouring pairs (the rest is rendered when shown). Sentences
## that come out the same in several versions are kept once (a clip per sentence and voice).
static func all_hero_versions(raw: String) -> Array:
	var found: Array = []
	var names: Array[String] = []
	names.assign(HeroCatalog.HERO_NAMES)
	for start in names.size():
		var party: Array[String] = []
		for offset in names.size():
			party.append(names[(start + offset) % names.size()])
		var version := HeroTags.resolve(raw, party, party[0])
		if not found.has(version):
			found.append(version)
	return found


## Queues a mission (MissionPlayer, when it starts) and returns the clips of its first stage that do not depend on who acts (the
## versions per acting hero follow right after them).
static func queue_mission(mission: MissionData, characters: Array[NarratorCharacter], fits: Callable = Callable(), heroes: Callable = Callable(), party: Array[String] = []) -> Array:
	if not active():
		return []
	var order := mission_order(mission)
	var fixed: Array[String] = []  # the same whoever acts: the loading screen waits for these
	var per_hero: Array[String] = []  # [active_hero] / [other_hero]: a version per hero, rendered right after (not waited for)
	for text in order[0]:
		(per_hero if HeroTags.has_active(text) else fixed).append(text)
	var versions := mission_versions(heroes, party) if heroes.is_valid() else Callable()
	var first := plan(fixed, characters, fits, versions)
	Narrator.expressive.set_background([first, plan(per_hero, characters, fits, versions), plan(order[1], characters, fits, versions)])
	return first


## [first texts, other texts] a mission can read aloud: its Show Message texts and prop descriptions. First = what the first
## stage can show (round triggers, the first objectives, props that are shown or in a starting stage); each part is ordered by how far
## from the hero start squares the text comes up (walking distance over the floor, _walk_distances()): a prop's description and
## action messages at the prop, an event trigger's messages at the nearest prop whose action fires it, monster defeat messages at
## their spawn area (always in the second part), messages of later objectives by their depth in the objective graph
## (OBJECTIVE_STEP squares per step), anything else last.
static func mission_order(mission: MissionData) -> Array:
	var walk := _walk_distances(mission)
	var start_ids := mission.find_starting_group_ids()
	var first: Array = []  # [distance, order, text]
	var rest: Array = []
	for trigger in mission.triggers:
		if trigger.checkpoint != RoundCheckpoint.Checkpoint.NONE:
			_scored(mission, walk, trigger.effects, 0, first, rest)
	for objective in mission.objectives:
		_scored(mission, walk, objective.effects, 0, first, rest)
		for optional in objective.optional_objectives:
			_scored(mission, walk, optional.effects, 0, first, rest)
	var action_distance := {}  # action id -> distance of the nearest prop with that action
	for entry in mission.interactables:
		var distance := _distance(walk, _square(entry.origin_cell))
		var into := first if mission.is_effectively_visible(entry) or _in_groups(mission, entry.parent_id, start_ids) else rest
		_push(into, distance, entry.description)
		for action in entry.actions:
			_scored(mission, walk, action.effects, distance, into, rest)
			if action.action_id != "":
				action_distance[action.action_id] = mini(action_distance.get(action.action_id, FAR), distance)
	for trigger in mission.triggers:
		if trigger.checkpoint == RoundCheckpoint.Checkpoint.NONE:
			var distance := FAR
			for event_id in trigger.event_list():
				distance = mini(distance, action_distance.get(event_id, FAR))
			_scored(mission, walk, trigger.effects, distance, rest, rest)
	var depth := {}
	var frontier: Array = mission.objectives.duplicate()
	for root in frontier:
		depth[root] = 0
	while not frontier.is_empty():
		var node: MissionObjective = frontier.pop_front()
		for child in node.children:
			if not depth.has(child):
				depth[child] = depth[node] + 1
				frontier.append(child)
				_scored(mission, walk, child.effects, depth[child] * OBJECTIVE_STEP, rest, rest)
				for optional in child.optional_objectives:
					_scored(mission, walk, optional.effects, depth[child] * OBJECTIVE_STEP, rest, rest)
	for effect in mission.all_effects():
		if effect.type == Effect.Type.SHOW_MESSAGE or effect.type == Effect.Type.ASK_QUESTION:
			_push(rest, FAR + 1, _hero_variables_as_tags(effect))
		elif effect.type == Effect.Type.ENCOUNTER:
			for text in _encounter_texts(effect):
				_push(rest, FAR + 1, text)
	var first_texts := _sorted_texts(first, [])
	return [first_texts, _sorted_texts(rest, first_texts)]


const FAR := 100000
const OBJECTIVE_STEP := 6  ## squares counted per step down the objective graph (about a room)


## The Show Message and Ask Question texts in `effects` (also nested) at `distance`; the defeat messages of monsters an effect spawns go in `later`
## at the spawn area.
static func _scored(mission: MissionData, walk: Dictionary, effects: Array, distance: int, into: Array, later: Array) -> void:
	for effect: Effect in effects:
		if effect.type == Effect.Type.SHOW_MESSAGE or effect.type == Effect.Type.ASK_QUESTION:
			_push(into, distance, _hero_variables_as_tags(effect))
		elif effect.type == Effect.Type.ENCOUNTER:
			for text in _encounter_texts(effect):
				_push(into, distance, text)
		elif effect.type == Effect.Type.SPAWN_MONSTERS or effect.type == Effect.Type.SPAWN_RANDOM_MONSTERS:
			var area := mission.find_node_by_id(effect.target_object_id) as MonsterSpawn
			var at := distance
			if area != null:
				for cell in area.cells:
					at = mini(at, _distance(walk, Vector2i(cell.x, cell.z)))
			for monster in mission.monsters_for(effect):
				_scored(mission, walk, monster.defeat_effects, at, later, later)
		for nested in effect.nested_lists():
			_scored(mission, walk, nested, distance, into, later)


## A message whose $1, $2... are only the read-only hero variables (active_hero / other_hero) written with the matching placeholders
## instead ("$1 falls" -> "[active_hero] falls"): it reads the same when shown, so it can be planned per hero like those. Other
## variables are only known when shown: the message is kept as it is (and left out).
static func _hero_variables_as_tags(effect: Effect) -> String:
	var text := effect.message
	if effect.message_variables.is_empty() or not text.contains("$"):
		return text
	for variable in effect.message_variables:
		if variable != HeroTags.ACTIVE and variable != HeroTags.OTHER:
			return text
	var out := ""
	var last := 0
	for found in RegEx.create_from_string("\\$(\\d+)").search_all(text):
		var index := int(found.get_string(1)) - 1
		out += text.substr(last, found.get_start() - last)
		out += "[%s]" % effect.message_variables[index] if index >= 0 and index < effect.message_variables.size() else ""
		last = found.get_end()
	return out + text.substr(last)


## What an encounter reads aloud: every step's text and question, every reply, and the answers with voice tags (those are spoken when chosen).
static func _encounter_texts(effect: Effect) -> Array[String]:
	var texts: Array[String] = []
	for step in effect.encounter_steps:
		for text in [step.text, step.question]:
			if str(text).strip_edges() != "":
				texts.append(str(text))
		for answer in step.answers:
			if answer.reply.strip_edges() != "":
				texts.append(answer.reply)
			if not NarrationMarkup.tag_names(answer.text).is_empty():
				texts.append(answer.text)
	return texts


static func _push(into: Array, distance: int, text: String) -> void:
	into.append([distance, into.size(), text])


## The texts nearest first (ties in the order found), each once, leaving out `skip`.
static func _sorted_texts(scored: Array, skip: Array[String]) -> Array[String]:
	scored.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var texts: Array[String] = []
	for item in scored:
		if not skip.has(item[2]):
			_add(texts, item[2])
	return texts


## Walking distance in squares from the hero start squares over every floor and hazard square of the mission (shown or not, levels
## ignored, diagonal steps count 1): tile square (x, z) -> distance.
static func _walk_distances(mission: MissionData) -> Dictionary:
	var floor := {}
	for cell in mission.floor_occupied_cells:
		floor[_square(cell)] = true
	for cell in mission.underlay_occupied_cells:
		floor[_square(cell)] = true
	var distances := {}
	var frontier: Array[Vector2i] = []
	for cell in mission.all_start_cells():
		var square := Vector2i(cell.x, cell.z)
		if not distances.has(square):
			distances[square] = 0
			frontier.append(square)
	var index := 0
	while index < frontier.size():
		var square := frontier[index]
		index += 1
		for dx in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				var next := square + Vector2i(dx, dz)
				if floor.has(next) and not distances.has(next):
					distances[next] = distances[square] + 1
					frontier.append(next)
	return distances


## The distance of a square: its own, else the nearest reached square within two squares (+ the gap), else FAR.
static func _distance(walk: Dictionary, square: Vector2i) -> int:
	if walk.has(square):
		return walk[square]
	var best := FAR
	for dx in range(-2, 3):
		for dz in range(-2, 3):
			var near := square + Vector2i(dx, dz)
			if walk.has(near):
				best = mini(best, int(walk[near]) + maxi(absi(dx), absi(dz)))
	return best


static func _square(fine_cell: Vector3i) -> Vector2i:
	var square := FootprintRegistry.fine_cell_to_tile_square(fine_cell)
	return Vector2i(square.x, square.z)


## Everything a mission can read aloud, in the order above.
static func mission_texts(mission: MissionData) -> Array[String]:
	var order := mission_order(mission)
	var texts: Array[String] = order[0].duplicate()
	texts.append_array(order[1])
	return texts


## Queues a campaign save game (CampaignPlayer, when it opens) and returns the clips of what it shows first: the introductions
## of a new game and the stories of the chapters and side quests that can be played now.
static func queue_campaign(campaign: Campaign, state: CampaignState) -> Array:
	if not active():
		return []
	var speakers := state.speakers(campaign.characters)
	var act: CampaignAct = campaign.acts[state.current_act] if state.current_act >= 0 and state.current_act < campaign.acts.size() else null
	var opening: Array[String] = []  # shown when the save game opens
	var later: Array[String] = []  # the rest of the current act
	if state.completed_chapters.is_empty():
		_add(opening, campaign.intro)
	var playable: Array = []
	if act != null:
		_add(opening, act.intro)
		for chapter in act.chapters:
			if state.completed_chapters.has(chapter.id):
				continue
			if state.available_chapters.has(chapter.id):
				playable.append(chapter)
				_add(opening, chapter.story_before)
			else:
				_add(later, chapter.story_before)
				_chapter_texts(chapter, later)
		var after_playable: Array[String] = []
		for chapter in playable:
			_chapter_texts(chapter, after_playable)  # the narrative steps, the story after
		after_playable.append_array(later)
		later = after_playable
	var files: Array[String] = []
	for chapter in playable:
		if chapter.mission_file != "":
			files.append(chapter.mission_file)
	for quest in campaign.side_quests:
		if state.completed_side_quests.has(quest.id):
			continue
		if state.is_side_quest_visible(campaign, quest):
			_add(opening, quest.story_before)
			if quest.mission_file != "":
				files.append(quest.mission_file)
		else:
			_add(later, quest.story_before)
		_add(later, quest.story_after)
	var future: Array[String] = []  # the later acts
	for index in range(state.current_act + 1, campaign.acts.size()):
		var next: CampaignAct = campaign.acts[index]
		_add(future, next.intro)
		for chapter in next.chapters:
			_add(future, chapter.story_before)
			_chapter_texts(chapter, future)
	var first := plan(opening, speakers)
	var mission_first: Array = []
	var mission_rest: Array = []
	for file_name in files:
		var mission := MissionIO.load_mission("%s/%s" % [CampaignIO.folder_path(state.campaign_folder), file_name])
		if mission != null:
			var order := mission_order(mission)
			var mission_speakers := state.speakers(mission.characters)
			mission_first.append_array(plan(order[0], mission_speakers))
			mission_rest.append_array(plan(order[1], mission_speakers))
	Narrator.expressive.set_background([first, mission_first, plan(later, speakers), mission_rest, plan(future, speakers)])
	return first


## "Prepare all voices" (the campaign player's Gear menu): every story text and every mission of the campaign, for any party
## (all_hero_versions()) - the current act first (what can be played now first), then the side quests, the later acts and the acts
## already played (for another save game). Handed to ChatterboxEngine.prepare_all(), so it keeps rendering after this screen.
## Returns how many lines still have to be rendered. A coroutine: planning a whole campaign takes a few seconds, spread over frames.
static func prepare_campaign(campaign: Campaign, state: CampaignState) -> int:
	if not active():
		return 0
	var speakers := state.speakers(campaign.characters)
	var acts: Array[int] = []
	var current := clampi(state.current_act, 0, maxi(campaign.acts.size() - 1, 0))
	for index in range(current, campaign.acts.size()):
		acts.append(index)
	for index in range(0, current):
		acts.append(index)
	var texts: Array[String] = []
	var files: Array[String] = []
	_add(texts, campaign.intro)
	for index in acts:
		if index >= campaign.acts.size():
			continue
		var act: CampaignAct = campaign.acts[index]
		_add(texts, act.intro)
		var chapters: Array = act.chapters.duplicate()
		chapters.sort_custom(func(a, b): return state.available_chapters.has(a.id) and not state.available_chapters.has(b.id))
		for chapter in chapters:
			_add(texts, chapter.story_before)
			_chapter_texts(chapter, texts)
			if chapter.mission_file != "" and not files.has(chapter.mission_file):
				files.append(chapter.mission_file)
		if index == current:
			for quest in campaign.side_quests:
				_add(texts, quest.story_before)
				_add(texts, quest.story_after)
				if quest.mission_file != "" and not files.has(quest.mission_file):
					files.append(quest.mission_file)
	var versions := ExpressivePrerender.all_hero_versions
	var tree := Engine.get_main_loop() as SceneTree
	var clips: Array = []
	var jobs: Array = [[texts, speakers]]
	for file_name in files:
		var mission := MissionIO.load_mission("%s/%s" % [CampaignIO.folder_path(state.campaign_folder), file_name])
		if mission != null:
			jobs.append([mission_texts(mission), state.speakers(mission.characters)])
	var slice := Time.get_ticks_msec()
	for job in jobs:
		for text: String in job[0]:  # planned a text at a time, a frame now and then, so the game keeps running
			clips.append_array(plan([text] as Array[String], job[1], Callable(), versions))
			if Time.get_ticks_msec() - slice > PLAN_SLICE_MSEC:
				await tree.process_frame
				slice = Time.get_ticks_msec()
	return Narrator.expressive.prepare_all(clips)


const PLAN_SLICE_MSEC := 12


## A chapter's texts after its card: the narrative steps (with their questions, replies and spoken answers) and the story after.
static func _chapter_texts(chapter: CampaignChapter, texts: Array[String]) -> void:
	for step in chapter.steps:
		_add(texts, step.text)
		if step.question != "":
			_add(texts, "%s\n\n%s" % [step.text, step.question])
		for answer in step.answers:
			_add(texts, answer.reply)
			if not NarrationMarkup.tag_names(answer.text).is_empty():
				_add(texts, answer.text)
	_add(texts, chapter.story_after)


## Whether the group `group_id` (or one of its parents) is one of `ids`.
static func _in_groups(mission: MissionData, group_id: String, ids: Array[String]) -> bool:
	var seen := {}
	while group_id != "" and not seen.has(group_id):
		if ids.has(group_id):
			return true
		seen[group_id] = true
		var parent := ""
		for group in mission.groups:
			if group.id == group_id:
				parent = group.parent_id
				break
		group_id = parent
	return false


static func _add(texts: Array[String], text: String) -> void:
	if text.strip_edges() == "" or texts.has(text):
		return
	texts.append(text)
