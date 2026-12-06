class_name CampaignQuestConvert
extends RefCounted

## Turns a main quest chapter into a side quest and back (campaign editor). What both have is carried over: title, mission, stories, map
## position, rewards (XP, gold, materials, cards, recipes, skill points and skills), the mission variable mappings and the win / lose
## effects. What only one of them has is cleared, as the author asked: a chapter's links (and every link, start chapter and place that
## pointed at it), finale / "wait for all" / choice / coming-soon flags; a side quest's chapters it is offered at and its conditions. The
## new object gets a new id. A narrative chapter cannot become a side quest (side quests are missions). Never instantiated.


static func can_become_side_quest(chapter: CampaignChapter) -> bool:
	return chapter != null and not chapter.is_narrative


## Replaces `chapter` (in `act`) by a new side quest, which is returned (null when it cannot).
static func to_side_quest(campaign: Campaign, act: CampaignAct, chapter: CampaignChapter) -> CampaignSideQuest:
	if not can_become_side_quest(chapter) or not act.chapters.has(chapter):
		return null
	var quest := CampaignSideQuest.new()
	quest.id = campaign.new_side_quest_id()
	_copy_common(chapter, quest)
	act.chapters.erase(chapter)
	for other in act.chapters:
		for link in other.links.duplicate():
			if link.target_id == chapter.id:
				other.links.erase(link)
	if act.start_chapter_id == chapter.id:
		act.start_chapter_id = ""
	for place in act.places:
		if place.unlocked_by_chapter == chapter.id:
			place.unlocked_by_chapter = ""
		if place.closes_after_chapter == chapter.id:
			place.closes_after_chapter = ""
		if place.reopens_after_chapter == chapter.id:
			place.reopens_after_chapter = ""
	for other_quest in campaign.side_quests:
		other_quest.chapter_ids.erase(chapter.id)
	campaign.side_quests.append(quest)
	return quest


## Replaces `quest` by a new mission chapter of `act` (without links), which is returned. It becomes the act's start chapter when the act
## has none.
static func to_chapter(campaign: Campaign, act: CampaignAct, quest: CampaignSideQuest) -> CampaignChapter:
	if act == null or not campaign.side_quests.has(quest):
		return null
	var chapter := CampaignChapter.new()
	chapter.id = campaign.new_chapter_id()
	_copy_common(quest, chapter)
	campaign.side_quests.erase(quest)
	act.chapters.append(chapter)
	if act.start_chapter_id == "":
		act.start_chapter_id = chapter.id
	return chapter


static func _copy_common(from: Resource, to: Resource) -> void:
	for field in ["title_texts", "story_before_texts", "story_after_texts", "reward_materials"]:
		to.set(field, (from.get(field) as Dictionary).duplicate(true))
	for field in ["mission_file", "map_position", "reward_xp", "reward_gold", "reward_skill_points"]:
		to.set(field, from.get(field))
	for field in ["reward_cards", "reward_recipes"]:
		to.set(field, (from.get(field) as Array).duplicate())
	for field in ["skill_grants", "mission_inputs", "mission_outputs", "win_effects", "lose_effects"]:
		var target: Array = to.get(field)
		for item: Resource in from.get(field):
			target.append(item.duplicate(true))
