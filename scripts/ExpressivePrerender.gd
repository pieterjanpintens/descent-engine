class_name ExpressivePrerender
extends RefCounted

## Fills the expressive-voice cache ahead of time (ChatterboxEngine renders in the background; nothing waits for it): every text the
## game can read aloud here is planned exactly as the narrator would (Narrator.expressive_clips()) and queued, the nearest first.
## Texts with $1-style variables are left out (their words are only known when shown); they are read by Piper.
##
## Called by the campaign player when a save game opens (the current act's texts, then the missions of the chapters that can be
## played now, then later acts) and by the mission player when a mission starts (its messages and prop descriptions, also as the pages
## a long message is cut into on this screen). Does nothing unless narration and the expressive voices are on.


static func active() -> bool:
	return Narrator.is_enabled() and ChatterboxEngine.is_active()


## Queues `texts` read with `characters`. `fits` (optional, PlayerDialog's page check): long texts are also planned as the pages they
## are shown in. `heroes` (optional, MissionRuntime.hero_text) fills in hero placeholders ([hero1], [Brynn/Kehli]); without it, or for
## [active_hero] (only known when shown), such texts are left out. Returns how many clips were planned.
static func queue(texts: Array[String], characters: Array[NarratorCharacter], fits: Callable = Callable(), heroes: Callable = Callable()) -> int:
	if not active():
		return 0
	var clips: Array = []
	for raw in texts:
		if HeroTags.has_placeholder(raw) and (not heroes.is_valid() or HeroTags.has_active(raw)):
			continue
		var text: String = heroes.call(raw) if heroes.is_valid() else raw
		clips.append_array(Narrator.expressive_clips(text, characters))
		if fits.is_valid():
			var pages := MessagePages.split(text, fits)
			if pages.size() > 1:
				for page in pages:
					clips.append_array(Narrator.expressive_clips(page, characters))
	Narrator.expressive.request(clips, false)
	return clips.size()


## What a mission can read aloud: its Show Message texts and the prop descriptions.
static func mission_texts(mission: MissionData) -> Array[String]:
	var texts: Array[String] = []
	for effect in mission.all_effects():
		if effect.type == Effect.Type.SHOW_MESSAGE:
			_add(texts, effect.message)
	for entry in mission.interactables:
		_add(texts, entry.description)
	return texts


## What a campaign can read aloud, nearest first: the current act (its introduction, the chapters' and side quests' stories, the
## narrative chapters' steps and replies), then the later acts.
static func campaign_texts(campaign: Campaign, state: CampaignState) -> Array[String]:
	var texts: Array[String] = []
	var first := clampi(state.current_act, 0, maxi(campaign.acts.size() - 1, 0))
	for index in range(first, campaign.acts.size()):
		var act: CampaignAct = campaign.acts[index]
		_add(texts, act.intro)
		var chapters: Array = act.chapters.duplicate()
		chapters.sort_custom(func(a, b): return state.available_chapters.has(a.id) and not state.available_chapters.has(b.id))
		for chapter in chapters:
			if state.completed_chapters.has(chapter.id):
				continue
			_add(texts, chapter.story_before)
			_add(texts, chapter.story_after)
			for step in chapter.steps:
				_add(texts, step.text)
				if step.question != "":
					_add(texts, "%s\n\n%s" % [step.text, step.question])
				for answer in step.answers:
					_add(texts, answer.reply)
					if not NarrationMarkup.tag_names(answer.text).is_empty():
						_add(texts, answer.text)
	for quest in campaign.side_quests:
		if not state.completed_side_quests.has(quest.id):
			_add(texts, quest.story_before)
			_add(texts, quest.story_after)
	return texts


## Everything for a campaign save game: its own texts, then the missions of the chapters (and side quests) that can be played now.
static func queue_campaign(campaign: Campaign, state: CampaignState) -> void:
	if not active():
		return
	queue(campaign_texts(campaign, state), state.speakers(campaign.characters))
	var act: CampaignAct = campaign.acts[state.current_act] if state.current_act >= 0 and state.current_act < campaign.acts.size() else null
	var files: Array[String] = []
	if act != null:
		for chapter in act.chapters:
			if state.available_chapters.has(chapter.id) and chapter.mission_file != "":
				files.append(chapter.mission_file)
	for quest in campaign.side_quests:
		if quest.mission_file != "" and state.is_side_quest_visible(campaign, quest):
			files.append(quest.mission_file)
	for file_name in files:
		var mission := MissionIO.load_mission("%s/%s" % [CampaignIO.folder_path(state.campaign_folder), file_name])
		if mission != null:
			queue(mission_texts(mission), state.speakers(mission.characters))


static func _add(texts: Array[String], text: String) -> void:
	if text.strip_edges() == "" or texts.has(text) or RegEx.create_from_string("\\$\\d").search(text) != null:
		return
	texts.append(text)
