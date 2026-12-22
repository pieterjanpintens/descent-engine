class_name CampaignState
extends Resource

## A campaign in progress - the campaign save (CampaignIO.save_state()), separate from a
## mission save: where the party is on the campaign's map, which chapters are done, the experience
## counter and what the party owns. One save per campaign, in user://campaign_saves/.

@export var campaign_folder: String = ""
## Which package and version this save was started on ("" for a draft or an older save) - shown in the lists, and what an update starts from.
@export var campaign_id: String = ""
@export var campaign_version: String = ""
## The name of this save game (a campaign can have several playthroughs).
@export var save_name: String = ""
## The language this playthrough is read, logged and narrated in: chosen when it was started, changeable later in Options (a moment the game
## can be saved). "" = a save game from before the choice existed: the player's preferred languages decide.
@export var language: String = ""
## The difficulty of this playthrough (1-4, Difficulty): chosen when it was started, changeable in Options. Missions played in it spawn
## their monsters at a shifted level, and conditions can read it as the variable `difficulty`. A save from before it existed is Adventurer (2).
@export var difficulty: int = Difficulty.DEFAULT
## POSITION TRACKING (a different way to play, off by default, chosen on the setup page when the game starts): the table tells the app where the
## heroes stand and the app moves every monster itself (MonsterMovement). Single missions never track positions.
@export var track_positions: bool = false
## Who plays the overlord (Overlord.Mode), as last chosen on the embark screen of this game; 0 = nobody.
@export var overlord_mode: int = 0
@export var current_act: int = 0
## Ids of the chapters the party has won.
@export var completed_chapters: Array[String] = []
## The chapters of the current act the party can play now (the frontier of its path: the start
## chapter at first, then wherever the links of won/lost chapters lead).
@export var available_chapters: Array[String] = []
@export var campaign_complete: bool = false
## Ids of the once-only offers the party has bought.
@export var purchased_offers: Array[String] = []
## The party's experience points - just a counter: a won chapter adds its `reward_xp`, and an
## act can set it to a fixed number when it begins (CampaignAct.start_experience).
@export var experience: int = 0
@export var gold: int = 0
## The values of the campaign's declared variables (Campaign.variables): name -> value.
@export var variables: Dictionary = {}
## Ids of the side quests the party has won.
@export var completed_side_quests: Array[String] = []
## The campaign log: what the party was told and did, oldest first - {title, pages} (see LogDialog).
@export var log_entries: Array[Dictionary] = []
## Crafting materials: name -> count.
@export var materials: Dictionary = {}
## Part ids of the weapon attachments (AttachmentCatalog) the party owns.
@export var owned_attachments: Array[String] = []
## Part ids of the runes the party owns (any hero can take one in place of Weapon 1 or 2).
@export var owned_runes: Array[String] = []
## Part ids of the weapon cards the party owns (base ids; a card and its "+" side are one card).
@export var owned_weapons: Array[String] = []
## Base ids of the armor cards the party owns (ArmorData). Armor effects are resolved at the table; the app only tracks
## ownership (and the "+" side in upgraded_cards).
@export var owned_armors: Array[String] = []
## Base ids of the trinket cards the party owns (TrinketData); the "+" side is in upgraded_cards. Each hero equips one at embark.
@export var owned_trinkets: Array[String] = []
## Progress counters of trinkets: trinket id -> count. The Tarnished Brooch counts the defeats of its monster by the wearer (3 unlock the "+").
@export var trinket_counters: Dictionary = {}
## Chapters / side quests (ids) in which the Brooch monster already spawned: it spawns once per chapter, so retrying a lost mission cannot farm the counter.
@export var brooch_spawned_chapters: Array[String] = []
## Set by the campaign player from the Campaign: false = no Brooch monster is defined, the Brooch is out of the game (not sold, not offered).
var brooch_enabled := true
## The owned cards (weapon, part or rune base ids) that are upgraded: their "+" side is up. Permanent, like flipping
## the physical card; set by the starting set and by shop offers marked "upgraded".
@export var upgraded_cards: Array[String] = []
## The narration voice of each hero, per narration language: {language code -> {hero name -> NarratorVoices id, "" = picked
## from the name}}. Asked when the campaign starts (for the language it starts in); no two heroes share a voice (HeroVoicesPicker).
## A save from before narration languages holds one flat {hero name -> id} of English voices - read through hero_voices_for().
@export var hero_voices: Dictionary = {}
## Ids of the recipes the party has bought (RecipeData); the smithy forges from these.
@export var owned_recipes: Array[String] = []
## Crafted consumables the party carries: consumable id (a potion and its "+" version are two ids) -> count. Their effect is resolved at the table.
@export var consumables: Dictionary = {}
## Rotation steps so far: one for every won chapter or side quest (see advance_shops()).
@export var shop_steps: int = 0
## Per recipe shop (place id): its rotating stock and its random seed - see ShopRotation. Kept in the save so the stock
## is the same after reloading.
@export var shop_state: Dictionary = {}

## Each hero's growth: skill points, owned skills, active and completed feats (see HeroProgress and the "Heroes' skills and feats" methods at the end).
## An entry is made the first time a hero is looked at, so saves from before it existed just start fresh.
@export var hero_progress: Array[HeroProgress] = []
## How often each hero rearranged their feat list (hero id -> count), for a per-hero limit (see Campaign.feat_change_mode).
@export var feat_changes: Dictionary = {}


## {hero name -> voice id} for a narration language ({} = not chosen for it yet).
func hero_voices_for(lang: String) -> Dictionary:
	if hero_voices.is_empty():
		return {}
	if not hero_voices.values()[0] is Dictionary:  # the old flat form: English voices
		return hero_voices if lang == "en" else {}
	return hero_voices.get(lang, {})


func set_hero_voices_for(lang: String, voices: Dictionary) -> void:
	if not hero_voices.is_empty() and not hero_voices.values()[0] is Dictionary:
		hero_voices = {"en": hero_voices}
	hero_voices[lang] = voices


## Voices the players recorded for heroes (hero name -> "rec_..." id, VoiceRecordDialog), copied by the expressive voices in every
## language. Optional: a hero without one uses the voice picked for it.
@export var hero_recordings: Dictionary = {}


## The heroes as speakers, with this save game's voices for the language the game is read in.
func hero_characters() -> Array[NarratorCharacter]:
	var voices := hero_voices_for(NarratorVoices.reading_language())
	var heroes: Array[NarratorCharacter] = []
	for template in HeroCatalog.hero_characters():
		var hero := NarratorCharacter.new()
		hero.character_name = template.character_name
		hero.color = template.color
		hero.is_hero = true
		hero.voice_id = voices.get(hero.character_name, NarratorVoices.RANDOM_ID)
		hero.recording_id = str(hero_recordings.get(hero.character_name, ""))
		heroes.append(hero)
	return heroes


## `characters` (a campaign's or mission's own) plus the heroes - every speaker a text of this playthrough can name.
func speakers(characters: Array[NarratorCharacter]) -> Array[NarratorCharacter]:
	var all: Array[NarratorCharacter] = characters.duplicate()
	all.append_array(hero_characters())
	return all


## A MissionRuntime over the campaign's variables (the built-in counters from this state plus the declared
## ones), used to evaluate conditions and apply effects with the mission rules instead of a second copy of
## them. A declared variable this save game has no value for yet gets its default.
func _runtime(campaign: Campaign) -> MissionRuntime:
	var data := MissionData.new()
	data.custom_variables = campaign.all_variables()
	var runtime := MissionRuntime.new(data)
	runtime.log_evaluations = false
	var values := {"experience": experience, "gold": gold, "act_number": current_act + 1, "difficulty": Difficulty.clamped(difficulty)}
	for variable in campaign.variables:
		values[variable.name] = variables.get(variable.name, variable.default_value)
	runtime.load_variables_state(values)
	return runtime


## The current value of every campaign variable (the built-in counters and the declared ones), name -> value.
func variable_values(campaign: Campaign) -> Dictionary:
	return _runtime(campaign).get_variables_state()


func conditions_hold(campaign: Campaign, conditions: Array[Condition]) -> bool:
	return conditions.is_empty() or _runtime(campaign).evaluate_conditions(conditions)


## Copies the mission's final variable values into the campaign variables named by `outputs` (a plain
## Set Variable effect per row, so type checks and the built-in counters behave like any other effect).
func apply_mission_outputs(campaign: Campaign, outputs: Array[MissionVariableMap], mission_values: Dictionary) -> void:
	var copies: Array[Effect] = []
	for output in outputs:
		if mission_values.has(output.mission_variable):
			var copy := Effect.new()
			copy.type = Effect.Type.SET_VARIABLE
			copy.variable_name = output.campaign_variable
			copy.value = mission_values[output.mission_variable]
			copies.append(copy)
	await apply_effects(campaign, copies)


## Applies `effects` (Set Variable / Math) to the campaign's variables and counters.
## What a win gives, in words: "+2 XP, 50 gold", or "no reward" when it gives neither (experience is rare, so most wins give none).
static func reward_text(xp: int, gold: int) -> String:
	var parts: Array[String] = []
	if xp > 0:
		parts.append("+%d XP" % xp)
	if gold > 0:
		parts.append(TranslationServer.translate("%d gold") % gold)
	return ", ".join(parts) if not parts.is_empty() else "no reward"


func apply_effects(campaign: Campaign, effects: Array[Effect]) -> void:
	if effects.is_empty():
		return
	var runtime := _runtime(campaign)
	await runtime.apply_effects(effects)
	var values := runtime.get_variables_state()
	experience = int(values["experience"])
	gold = int(values["gold"])
	for variable in campaign.variables:
		variables[variable.name] = values[variable.name]


## Offered on the map now: not won yet, the party is at one of its chapters and its conditions hold.
func is_side_quest_visible(campaign: Campaign, quest: CampaignSideQuest) -> bool:
	if completed_side_quests.has(quest.id):
		return false
	var at_chapter := false
	for chapter_id in quest.chapter_ids:
		if available_chapters.has(chapter_id):
			at_chapter = true
	return at_chapter and conditions_hold(campaign, quest.conditions)


## The title of the chapter whose win would take `quest` off the map, or "" when it is not about to go: the quest is offered at
## exactly one chapter the party can play now and winning that chapter does not lead to another chapter of the quest.
## (A quest offered at several playable chapters stays while one of them is left; its conditions are not looked at.)
func vanishing_chapter(campaign: Campaign, quest: CampaignSideQuest) -> String:
	if not is_side_quest_visible(campaign, quest) or current_act >= campaign.acts.size():
		return ""
	var here: Array[String] = []
	for chapter_id in quest.chapter_ids:
		if available_chapters.has(chapter_id):
			here.append(chapter_id)
	if here.size() != 1:
		return ""
	var chapter := campaign.acts[current_act].find_chapter(here[0])
	if chapter == null:
		return ""
	for link in chapter.links:
		if link.outcome != CampaignLink.Outcome.LOSE and quest.chapter_ids.has(link.target_id):
			return ""
	return chapter.title


func visible_side_quests(campaign: Campaign) -> Array[CampaignSideQuest]:
	var visible: Array[CampaignSideQuest] = []
	for quest in campaign.side_quests:
		if is_side_quest_visible(campaign, quest):
			visible.append(quest)
	return visible


## Applies how a side quest's mission ended. A win completes it (never offered again) and gives its XP, gold
## and materials; a loss gives nothing (it can be played again). The quest's win / lose effects are applied.
## Returns the same summary shape as apply_result() so the screen can tell it the same way.
func apply_side_quest_result(campaign: Campaign, quest_id: String, won: bool, mission_values: Dictionary = {}, loot: Dictionary = {}) -> Dictionary:
	var summary := {"won": won, "xp": experience, "xp_gained": 0, "gold": 0, "materials": {}, "next": [], "story_after": "", "act_complete": false, "campaign_complete": false}
	var quest := campaign.find_side_quest(quest_id)
	if quest == null or not is_side_quest_visible(campaign, quest):
		return summary
	if not won:
		await apply_mission_outputs(campaign, quest.mission_outputs, mission_values)
		await apply_effects(campaign, quest.lose_effects)
		summary["xp"] = experience
		return summary
	completed_side_quests.append(quest.id)
	experience += quest.reward_xp
	gold += quest.reward_gold
	for material_name in quest.reward_materials:
		add_material(str(material_name), int(quest.reward_materials[material_name]))
	summary["xp"] = experience
	summary["xp_gained"] = quest.reward_xp
	summary["gold"] = quest.reward_gold
	summary["materials"] = quest.reward_materials.duplicate()
	_take_loot(summary, loot)
	_take_loot(summary, _reward_items(quest.reward_cards, quest.reward_recipes))
	_give_skill_rewards(campaign, quest.reward_skill_points, quest.skill_grants, summary)
	summary["story_after"] = quest.story_after
	add_log(func() -> String: return tr("Side quest: %s") % quest.title, [
		func() -> String: return quest.story_before,
		func() -> String: return quest.story_after,
		func() -> String: return tr("Side quest won: %s.") % reward_text(quest.reward_xp, quest.reward_gold)])
	await apply_mission_outputs(campaign, quest.mission_outputs, mission_values)
	await apply_effects(campaign, quest.win_effects)
	advance_shops(campaign)
	summary["xp"] = experience
	return summary


## `title` and every page are a Callable (built once per language, see LogText), a language map or a finished String.
func add_log(title: Variant, pages: Array) -> void:
	var recorded: Array = []
	for page in pages:
		recorded.append(LogText.record(page))
	log_entries.append({"title": LogText.record(title), "pages": recorded})


## Puts a brand-new campaign at the start of its first act (does nothing once started).
func ensure_started(campaign: Campaign) -> void:
	if campaign_complete or not available_chapters.is_empty():
		return
	if log_entries.is_empty():
		for variable in campaign.variables:
			variables[variable.name] = variable.default_value
		owned_weapons = campaign.starting_weapons.duplicate()
		owned_attachments = campaign.starting_attachments.duplicate()
		owned_runes = campaign.starting_runes.duplicate()
		owned_armors = campaign.starting_armors.duplicate()
		owned_trinkets = campaign.starting_trinkets.duplicate()
		upgraded_cards = campaign.starting_upgrades.duplicate()
		add_log(func() -> String: return campaign.campaign_name, [func() -> String: return campaign.intro if campaign.intro != "" else tr("The story begins.")])
	_begin_act(campaign, current_act)


func _begin_act(campaign: Campaign, index: int) -> void:
	current_act = index
	available_chapters.clear()
	if index >= campaign.acts.size():
		campaign_complete = true
		add_log(func() -> String: return tr("The end"), [func() -> String: return tr("The campaign is complete.")])
		return
	var act := campaign.acts[index]
	add_log(func() -> String: return act.act_name, [func() -> String: return act.intro if act.intro != "" else tr("A new act begins.")])
	if act.start_experience >= 0:
		experience = act.start_experience
	if act.find_chapter(act.start_chapter_id) != null:
		available_chapters.append(act.start_chapter_id)


## Applies how a chapter's mission ended. A win: the chapter is completed, the experience counter
## goes up by the chapter's reward_xp, the party gets its gold, and the way forward opens (the chapter's "on win"/"always"
## links; winning a finale ends the act and starts the next one - or finishes the campaign). A loss:
## an "on lose"/"always" link leads on; without one the chapter is simply played again. Returns
## {won, xp (the counter after the result), gold, next (titles of the chapters now
## available), story_after, act_complete, campaign_complete} for the screen to tell.
func apply_result(campaign: Campaign, chapter_id: String, won: bool, mission_values: Dictionary = {}, loot: Dictionary = {}) -> Dictionary:
	var summary := {"won": won, "xp": experience, "xp_gained": 0, "gold": 0, "materials": {}, "next": [], "story_after": "", "act_complete": false, "campaign_complete": false}
	if current_act < 0 or current_act >= campaign.acts.size() or not available_chapters.has(chapter_id):
		return summary
	var act := campaign.acts[current_act]
	var chapter := act.find_chapter(chapter_id)
	if chapter == null:
		return summary
	if won:
		mark_completed(chapter_id)
		experience += chapter.reward_xp
		summary["xp_gained"] = chapter.reward_xp
		summary["gold"] = chapter.reward_gold
		summary["materials"] = chapter.reward_materials.duplicate()
		for material_name in chapter.reward_materials:
			add_material(str(material_name), int(chapter.reward_materials[material_name]))
		_take_loot(summary, loot)
		_take_loot(summary, _reward_items(chapter.reward_cards, chapter.reward_recipes))
		_give_skill_rewards(campaign, chapter.reward_skill_points, chapter.skill_grants, summary)
		summary["story_after"] = chapter.story_after
		add_log(func() -> String: return chapter.title, [
			func() -> String: return chapter.story_before,
			func() -> String: return chapter.story_after,
			func() -> String: return tr("Won: %s.") % reward_text(chapter.reward_xp, chapter.reward_gold)])
		gold += chapter.reward_gold
	await apply_mission_outputs(campaign, chapter.mission_outputs, mission_values)
	await apply_effects(campaign, chapter.win_effects if won else chapter.lose_effects)
	var targets: Array[String] = []
	for link in chapter.links:
		var applies := link.outcome == CampaignLink.Outcome.ANY \
			or (won and link.outcome == CampaignLink.Outcome.WIN) \
			or (not won and link.outcome == CampaignLink.Outcome.LOSE)
		var target := act.find_chapter(link.target_id)
		if applies and target != null and not targets.has(link.target_id) and _predecessors_done(act, target):
			targets.append(link.target_id)
	if won or not targets.is_empty():  # a loss with no way on = play the chapter again
		available_chapters.erase(chapter_id)
		for target in targets:
			if not available_chapters.has(target):
				available_chapters.append(target)
	if won:
		_close_alternatives(act, chapter)
	if won and (chapter.is_finale or available_chapters.is_empty()):
		summary["act_complete"] = true
		_begin_act(campaign, current_act + 1)
		summary["campaign_complete"] = campaign_complete
	if won:
		advance_shops(campaign)
	summary["xp"] = experience
	for next_id in available_chapters:
		var next_chapter := campaign.acts[current_act].find_chapter(next_id) if current_act < campaign.acts.size() else null
		if next_chapter != null:
			summary["next"].append(next_chapter.title)
	return summary


## After `chapter` is won: for every chapter before it that offered its links as a choice
## (`exclusive_links`), the other targets it opened close for good unless they are done already.
func _close_alternatives(act: CampaignAct, chapter: CampaignChapter) -> void:
	for before in act.predecessors(chapter.id):
		if not before.exclusive_links or not completed_chapters.has(before.id):
			continue
		for link in before.links:
			if link.target_id != chapter.id and not completed_chapters.has(link.target_id):
				available_chapters.erase(link.target_id)


## A join chapter (`wait_for_all`) opens only when every chapter linking to it has been won.
func _predecessors_done(act: CampaignAct, chapter: CampaignChapter) -> bool:
	if not chapter.wait_for_all:
		return true
	for before in act.predecessors(chapter.id):
		if not completed_chapters.has(before.id) and not _is_closed(act, before):
			return false
	return true


## Whether `chapter` was closed for good by a choice: a chapter before it offered its links as a choice
## (`exclusive_links`) and the party won another of them.
func _is_closed(act: CampaignAct, chapter: CampaignChapter) -> bool:
	for before in act.predecessors(chapter.id):
		if not before.exclusive_links or not completed_chapters.has(before.id):
			continue
		for link in before.links:
			if link.target_id != chapter.id and completed_chapters.has(link.target_id):
				return true
	return false


## Whether `place` can be visited now: its unlocking chapter (if any) has been won and its closing chapter (if any) has not - or, once closed, its reopening chapter (if any) has been won.
func is_place_open(place: CampaignPlace) -> bool:
	if place.unlocked_by_chapter != "" and not completed_chapters.has(place.unlocked_by_chapter):
		return false
	if place.closes_after_chapter == "" or not completed_chapters.has(place.closes_after_chapter):
		return true
	return place.reopens_after_chapter != "" and completed_chapters.has(place.reopens_after_chapter)


## The materials the party took from defeated monsters during a WON mission go into the stock (and the summary).
## A lost mission gives no loot (it is played again).
func _take_loot(summary: Dictionary, loot: Dictionary) -> void:
	for material_name in loot:
		var count := int(loot[material_name])
		var key := str(material_name)
		if key.begins_with(LootMaterials.CARD_PREFIX):
			var card_id := key.trim_prefix(LootMaterials.CARD_PREFIX)
			if not owns_card(card_id):
				_add_card(card_id)
			_note_item(summary, RecipeData.card_label(card_id))
			continue
		if key.begins_with(LootMaterials.RECIPE_PREFIX):
			var recipe_id := key.trim_prefix(LootMaterials.RECIPE_PREFIX)
			var recipe := RecipeData.find(recipe_id)
			if not recipe.is_empty() and recipe["direct"]:
				# a base armor / trinket: like in the shop it is the card itself, nothing to forge
				if not owns_card(str(recipe["card"])):
					_add_card(str(recipe["card"]))
			elif not owned_recipes.has(recipe_id):
				owned_recipes.append(recipe_id)
			_note_item(summary, tr("Recipe: ") + (RecipeData.label(recipe) if not recipe.is_empty() else recipe_id))
			continue
		if material_name == LootMaterials.GOLD:
			gold += count
			summary["gold"] = int(summary.get("gold", 0)) + count
			continue
		add_material(str(material_name), count)
		summary["materials"][material_name] = int(summary["materials"].get(material_name, 0)) + count


## A reward's cards and recipes in the collected-loot form _take_loot() understands.
static func _reward_items(cards: Array[String], recipes: Array[String]) -> Dictionary:
	var items := {}
	for card_id in cards:
		items[LootMaterials.CARD_PREFIX + card_id] = 1
	for recipe_id in recipes:
		items[LootMaterials.RECIPE_PREFIX + recipe_id] = 1
	return items


## The party owns this weapon / part / rune / armor card from now on.
func _add_card(card_id: String) -> void:
	match RecipeData.card_kind(card_id):
		"armor":
			owned_armors.append(card_id)
		"trinket":
			owned_trinkets.append(card_id)
		"rune":
			owned_runes.append(card_id)
		"weapon":
			owned_weapons.append(card_id)
		_:
			owned_attachments.append(card_id)


func _note_item(summary: Dictionary, text: String) -> void:
	if not summary.has("items"):
		summary["items"] = []
	(summary["items"] as Array).append(text)


func has_materials(cost: Dictionary) -> bool:
	for material_name in cost:
		if int(materials.get(material_name, 0)) < int(cost[material_name]):
			return false
	return true


## Can the party buy `offer` now: enough gold and materials, and a once-only offer not bought yet.
func can_buy(offer: CampaignOffer) -> bool:
	if offer.once and purchased_offers.has(offer.id):
		return false
	return gold >= offer.cost_gold and has_materials(offer.cost_materials)


## Buys `offer`: pays its cost and the party owns the attachment it gives. False if it can't be bought.
func buy(offer: CampaignOffer) -> bool:
	if not can_buy(offer):
		return false
	gold -= offer.cost_gold
	for material_name in offer.cost_materials:
		add_material(str(material_name), -int(offer.cost_materials[material_name]))
	if offer.attachment != "":
		owned_attachments.append(offer.attachment)
	if offer.rune != "" and not owned_runes.has(offer.rune):
		owned_runes.append(offer.rune)
	if offer.weapon != "" and not owned_weapons.has(offer.weapon):
		owned_weapons.append(offer.weapon)
	if offer.armor != "" and not owned_armors.has(offer.armor):
		owned_armors.append(offer.armor)
	if offer.trinket != "" and not owned_trinkets.has(offer.trinket):
		owned_trinkets.append(offer.trinket)
	if offer.upgraded:
		for card_id in [offer.attachment, offer.rune, offer.weapon, offer.armor, offer.trinket]:
			if card_id != "" and not upgraded_cards.has(card_id):
				upgraded_cards.append(card_id)
	if offer.once:
		purchased_offers.append(offer.id)
	return true


# ---------------------------------------------------------------- market, recipe shop and smithy

## What the market pays for one `material_key`: the campaign's sell percentage of its value, rounded down.
func sell_price(campaign: Campaign, material_key: String) -> int:
	return floori(LootMaterials.value(material_key) * clampi(campaign.sell_percent, 0, 100) / 100.0)


## Buys `count` of a material at its full value.
func buy_material(material_key: String, count: int = 1) -> bool:
	var price := LootMaterials.value(material_key) * count
	if count <= 0 or price <= 0 or gold < price:
		return false
	gold -= price
	add_material(material_key, count)
	return true


## Sells `count` of a material for the campaign's sell price (false when the party has too few or nothing is paid).
func sell_material(campaign: Campaign, material_key: String, count: int = 1) -> bool:
	var price := sell_price(campaign, material_key) * count
	if count <= 0 or price <= 0 or int(materials.get(material_key, 0)) < count:
		return false
	add_material(material_key, -count)
	gold += price
	return true


## Whether the party already has this card (a weapon card, a part B / C or a rune).
func owns_card(card_id: String) -> bool:
	match RecipeData.card_kind(card_id):
		"armor":
			return owned_armors.has(card_id)
		"trinket":
			return owned_trinkets.has(card_id)
		"rune":
			return owned_runes.has(card_id)
		"weapon":
			return owned_weapons.has(card_id)
		_:
			return owned_attachments.has(card_id)


## Whether the recipe still has something to make: a new card the party lacks, or an upgrade for a card it owns that is not
## upgraded yet.
func recipe_target_open(recipe: Dictionary) -> bool:
	if recipe.get("consumable", false):
		return true  # a potion recipe makes the potion again and again
	var card := str(recipe["card"])
	if recipe["upgrade"]:
		return owns_card(card) and not upgraded_cards.has(card)
	return not owns_card(card)


## The recipe ids that may appear in `place`'s rotating stock now: not owned, not listed by hand, still useful and (if the
## shop asks for it) reached in the game's own terms.
func _recipe_pool(place: CampaignPlace) -> Array[String]:
	var listed: Array[String] = []
	for entry in place.listed_recipes:
		listed.append(entry.recipe_id)
	var pool: Array[String] = []
	for recipe in RecipeData.all():
		var id := str(recipe["id"])
		if owned_recipes.has(id) or listed.has(id) or not recipe_target_open(recipe):
			continue
		if _is_brooch_recipe(recipe):
			continue
		if place.tier_weight(RecipeData.tier(recipe)) <= 0:
			continue
		pool.append(id)
	return pool


## How likely each recipe of `pool` is to be drawn: its tier's weight shared by the recipes of that tier in the pool, so the chance that a
## draw comes from a tier follows the tier weights whatever the number of recipes in it.
func _recipe_weights(place: CampaignPlace, pool: Array[String]) -> Dictionary:
	var per_tier := {}
	for id in pool:
		var tier := RecipeData.tier(RecipeData.find(id))
		per_tier[tier] = int(per_tier.get(tier, 0)) + 1
	var weights := {}
	for id in pool:
		var tier := RecipeData.tier(RecipeData.find(id))
		weights[id] = float(place.tier_weight(tier)) / float(per_tier[tier])
	return weights


## Whether `recipe` passes a Loot effect's kind filter (Effect.RecipeKind).
static func recipe_matches_kind(recipe: Dictionary, kind: int) -> bool:
	if kind == Effect.RecipeKind.ALL:
		return true
	var card_kind := RecipeData.card_kind(str(recipe["card"]))
	match kind:
		Effect.RecipeKind.WEAPON:
			return card_kind == "weapon" or card_kind == "rune"
		Effect.RecipeKind.WEAPON_PART:
			return card_kind == "B" or card_kind == "C"
		Effect.RecipeKind.ARMOR:
			return card_kind == "armor"
		Effect.RecipeKind.CONSUMABLE:
			return card_kind == "consumable"
		Effect.RecipeKind.TRINKET:
			return card_kind == "trinket"
	return false


## The recipes of a Loot effect's "random recipes" block drawn now: {"ids": Array[String], "fallback_gold": int}. `count` is how many are wanted,
## `exclude` recipe ids that may not be drawn (already dropped in this mission), `roster` the HeroCatalog slots in the party (empty = all six).
## Only recipes the party can still use are in the pool (not owned, something left to make); the tier weights decide how likely each tier is (shared
## by its recipes, like a shop), the price band and kind filter narrow it, and `random_recipe_fit` leans the draw toward upgrades of owned cards,
## the weapon types the party's heroes use and recipes whose materials the party already holds. Drawn without repeats. When the pool runs dry the
## missing ones become gold (`fallback_gold`: half the average value of what the filters would allow, 0 when the effect has the fallback off).
func draw_random_recipes(effect: Effect, count: int, exclude: Array, roster: Array[int]) -> Dictionary:
	var result := {"ids": [] as Array[String], "fallback_gold": 0}
	if count <= 0:
		return result
	var heroes: Array[int] = roster
	if heroes.is_empty():
		for slot in HeroCatalog.SLOT_COUNT:
			heroes.append(slot)
	var types: Array[String] = []
	for slot in heroes:
		for weapon_index in 2:
			var weapon_type := WeaponCatalog.type_of(slot, weapon_index)
			if weapon_type != "" and not types.has(weapon_type):
				types.append(weapon_type)
	var tier_count := {}
	var pool: Array[Dictionary] = []
	var band_prices: Array[int] = []  # every recipe the filters allow, owned or not, for the gold fallback
	for recipe in RecipeData.all():
		var tier := RecipeData.tier(recipe)
		var weight := maxi(effect.random_recipe_tier_weights[tier - 1], 0) if tier >= 1 and tier <= effect.random_recipe_tier_weights.size() else 0
		if weight <= 0 or not recipe_matches_kind(recipe, effect.random_recipe_kind) or _is_brooch_recipe(recipe):
			continue
		var price := int(recipe["price"])
		if price < effect.random_recipe_min_price or (effect.random_recipe_max_price > 0 and price > effect.random_recipe_max_price):
			continue
		band_prices.append(price)
		var id := str(recipe["id"])
		if owned_recipes.has(id) or exclude.has(id) or not recipe_target_open(recipe):
			continue
		pool.append(recipe)
		tier_count[tier] = int(tier_count.get(tier, 0)) + 1
	var boost := 1.0 + (0.5 if effect.random_recipe_fit == Effect.RecipeFit.MILD else 1.0 if effect.random_recipe_fit == Effect.RecipeFit.STRONG else 0.0)
	var picked: Array[String] = []
	while picked.size() < count and not pool.is_empty():
		var weights: Array[float] = []
		var total := 0.0
		for recipe in pool:
			var tier := RecipeData.tier(recipe)
			var weight := float(effect.random_recipe_tier_weights[tier - 1]) / float(tier_count[tier])
			if boost > 1.0:
				var factor := 1.0
				var card := str(recipe["card"])
				if recipe["upgrade"]:
					factor += boost - 1.0  # an upgrade of a card the party owns: useful at once
				if types.has(WeaponData.weapon_type_of_part(card)):
					factor += boost - 1.0
				var needed := 0
				var held := 0
				for material in recipe["ingredients"]:
					needed += int(recipe["ingredients"][material])
					held += mini(int(materials.get(material, 0)), int(recipe["ingredients"][material]))
				if needed > 0:
					factor += (boost - 1.0) * float(held) / float(needed)
				weight *= factor
			weights.append(weight)
			total += weight
		var roll := randf() * total
		var chosen := pool.size() - 1
		for i in pool.size():
			roll -= weights[i]
			if roll <= 0.0:
				chosen = i
				break
		var taken: Dictionary = pool[chosen]
		picked.append(str(taken["id"]))
		pool.remove_at(chosen)
		tier_count[RecipeData.tier(taken)] = int(tier_count[RecipeData.tier(taken)]) - 1
	result["ids"] = picked
	if picked.size() < count and effect.random_recipe_gold_fallback and not band_prices.is_empty():
		var sum := 0
		for price in band_prices:
			sum += price
		result["fallback_gold"] = (count - picked.size()) * (sum / band_prices.size() / 2)
	return result


## The Brooch's "+" is earned by the counter, never bought or forged; the Brooch itself is only sold when the campaign defines its monster.
func _is_brooch_recipe(recipe: Dictionary) -> bool:
	if str(recipe["card"]) != TrinketData.BROOCH_ID:
		return false
	return recipe["upgrade"] or not brooch_enabled


func _rotate_shop(place: CampaignPlace) -> void:
	var shop: Dictionary = shop_state.get(place.id, {})
	if not shop.has("seed"):
		shop["seed"] = randi()
	var pool := _recipe_pool(place)
	var next := ShopRotation.rotate(shop, shop_steps, pool, maxi(place.stock_size, 0), maxi(place.min_stay, 1), int(shop["seed"]), _recipe_weights(place, pool))
	next["seed"] = shop["seed"]
	shop_state[place.id] = next


## One rotation step - called when the party wins a chapter or a side quest: every recipe shop of the current act the party
## can visit rotates (a shop met for the first time gets its first stock). A lost mission or a replay does not rotate.
func advance_shops(campaign: Campaign) -> void:
	shop_steps += 1
	if current_act < 0 or current_act >= campaign.acts.size():
		return
	for place in campaign.acts[current_act].places:
		if place.kind == CampaignPlace.Kind.RECIPE_SHOP and is_place_open(place):
			_rotate_shop(place)


## What a recipe shop has on sale now: {"entries": [{id, leaving, listed}], "rumour": String}. `leaving` = it goes at the
## next rotation; the rumour is a vague hint of what may arrive then ("" when nothing is announced).
func shop_view(place: CampaignPlace) -> Dictionary:
	if not shop_state.has(place.id):
		_rotate_shop(place)
	var entries: Array[Dictionary] = []
	for listed in place.listed_recipes:
		var recipe := RecipeData.find(listed.recipe_id)
		if recipe.is_empty() or owned_recipes.has(listed.recipe_id) or _is_brooch_recipe(recipe):
			continue
		if listed.unlocked_by_chapter != "" and not completed_chapters.has(listed.unlocked_by_chapter):
			continue
		entries.append({"id": listed.recipe_id, "leaving": false, "listed": true})
	var shop: Dictionary = shop_state[place.id]
	for entry: Dictionary in shop.get("stock", []):
		var recipe := RecipeData.find(str(entry["id"]))
		if not recipe.is_empty() and not owned_recipes.has(entry["id"]) and recipe_target_open(recipe):
			entries.append({"id": entry["id"], "leaving": bool(entry.get("leaving", false)), "listed": false})
	var hints: Array[String] = []
	for id: String in shop.get("incoming", []):
		var recipe := RecipeData.find(id)
		if not recipe.is_empty() and hints.size() < 2:
			hints.append(RecipeData.hint(recipe))
	return {"entries": entries, "rumour": "" if hints.is_empty() else "Rumour: %s may arrive soon." % " and ".join(hints)}


func can_buy_recipe(recipe_id: String) -> bool:
	var recipe := RecipeData.find(recipe_id)
	if recipe.is_empty() or gold < int(recipe["price"]):
		return false
	# a direct entry (a base armor) is bought as the card itself; a recipe is bought once
	return not owns_card(str(recipe["card"])) if recipe["direct"] else not owned_recipes.has(recipe_id)


## Buys a recipe for its price; it leaves every shop (the pool no longer holds it). A direct entry (a base armor) gives the
## card at once instead of a recipe.
func buy_recipe(recipe_id: String) -> bool:
	if not can_buy_recipe(recipe_id):
		return false
	var recipe := RecipeData.find(recipe_id)
	gold -= int(recipe["price"])
	if recipe["direct"]:
		_add_card(str(recipe["card"]))
	else:
		owned_recipes.append(recipe_id)
	_remove_from_shops(recipe_id)
	return true


## A bought recipe is no longer offered anywhere: it leaves the stock and the announced arrivals of every recipe shop (several
## shops may offer the same recipe). The emptied slot is refilled at the next rotation, not at once. A recipe a shop lists by
## hand is hidden by shop_view() as long as it is owned.
func _remove_from_shops(recipe_id: String) -> void:
	for place_id in shop_state:
		var shop: Dictionary = shop_state[place_id]
		var stock: Array[Dictionary] = []
		for entry: Dictionary in shop.get("stock", []):
			if str(entry["id"]) != recipe_id:
				stock.append(entry)
		shop["stock"] = stock
		var incoming: Array[String] = []
		for id: String in shop.get("incoming", []):
			if id != recipe_id:
				incoming.append(id)
		shop["incoming"] = incoming


## The owned recipes that still have something to make.
func forgeable_recipes() -> Array[Dictionary]:
	var list: Array[Dictionary] = []
	for recipe_id in owned_recipes:
		var recipe := RecipeData.find(recipe_id)
		if not recipe.is_empty() and not recipe.get("consumable", false) and recipe_target_open(recipe):
			list.append(recipe)
	return list


func can_forge(recipe_id: String) -> bool:
	var recipe := RecipeData.find(recipe_id)
	return not recipe.is_empty() and not recipe.get("consumable", false) and owned_recipes.has(recipe_id) and recipe_target_open(recipe) and has_materials(recipe["ingredients"])


## The owned consumable (potion) recipes - what the alchemist can brew.
func brewable_recipes() -> Array[Dictionary]:
	var list: Array[Dictionary] = []
	for recipe_id in owned_recipes:
		var recipe := RecipeData.find(recipe_id)
		if not recipe.is_empty() and recipe.get("consumable", false):
			list.append(recipe)
	return list


func can_brew(recipe_id: String) -> bool:
	var recipe := RecipeData.find(recipe_id)
	if recipe.is_empty() or not recipe.get("consumable", false) or not owned_recipes.has(recipe_id):
		return false
	var card := str(recipe["card"])
	return (has_free_card(card) or flips_a_card(card)) and has_materials(recipe["ingredients"])


## The party can't own more of a potion than there are cards in the box; both sides of a potion are one card.
func has_free_card(consumable_id: String) -> bool:
	var base := consumable_id.trim_suffix("_PLUS")
	return consumable_count(base) + consumable_count(base + "_PLUS") < ComponentInventory.get_consumable_count(base)


## Brewing a "+" potion with no card left turns one of the basic ones over.
func flips_a_card(consumable_id: String) -> bool:
	return consumable_id.ends_with("_PLUS") and not has_free_card(consumable_id) and consumable_count(consumable_id.trim_suffix("_PLUS")) > 0


## Brews one consumable of an owned recipe: pays the materials, the party carries one more (or, for a "+" potion with every card in use,
## one basic card becomes a "+" one).
func brew(recipe_id: String) -> bool:
	if not can_brew(recipe_id):
		return false
	var recipe := RecipeData.find(recipe_id)
	for material_name in recipe["ingredients"]:
		add_material(str(material_name), -int(recipe["ingredients"][material_name]))
	var card := str(recipe["card"])
	if flips_a_card(card):
		add_consumable(card.trim_suffix("_PLUS"), -1)
	add_consumable(card, 1)
	return true


func consumable_count(consumable_id: String) -> int:
	return int(consumables.get(consumable_id, 0))


func add_consumable(consumable_id: String, amount: int) -> void:
	consumables[consumable_id] = maxi(consumable_count(consumable_id) + amount, 0)


## Forges the item of an owned recipe: pays the materials, and the party gets the new card or flips the owned one to its "+".
func forge(recipe_id: String) -> bool:
	if not can_forge(recipe_id):
		return false
	var recipe := RecipeData.find(recipe_id)
	for material_name in recipe["ingredients"]:
		add_material(str(material_name), -int(recipe["ingredients"][material_name]))
	var card := str(recipe["card"])
	if recipe["upgrade"]:
		upgraded_cards.append(card)
	else:
		_add_card(card)
	return true


## {"metal": 2, "terros": 1} -> "2x Metal, Terros" - for the screens (the editors use a counter per material).
static func format_materials(cost: Dictionary) -> String:
	var parts: Array[String] = []
	for material_name in cost:
		var count := int(cost[material_name])
		var shown := LootMaterials.display_name(str(material_name))
		parts.append(shown if count == 1 else "%dx %s" % [count, shown])
	return ", ".join(parts)


func add_material(material_name: String, amount: int) -> void:
	materials[material_name] = maxi(int(materials.get(material_name, 0)) + amount, 0)


func bind_campaign(campaign: Campaign) -> void:
	brooch_enabled = campaign.brooch_monster != null


## One more defeat of the Brooch monster by the wearer; the third unlocks the "+" side. Returns the new count.
func add_brooch_defeat() -> int:
	var count := int(trinket_counters.get(TrinketData.BROOCH_ID, 0)) + 1
	trinket_counters[TrinketData.BROOCH_ID] = count
	if count >= TrinketData.BROOCH_DEFEATS_NEEDED and not upgraded_cards.has(TrinketData.BROOCH_ID):
		upgraded_cards.append(TrinketData.BROOCH_ID)
	return count


## Undying Skull: one more defeat of this enemy type (folder) by a wearer; returns the new count (kept for the whole campaign).
func bump_skull_count(folder: String) -> int:
	var key := "TRINKET10_ID:" + folder
	var count := int(trinket_counters.get(key, 0)) + 1
	trinket_counters[key] = count
	return count


## The Undying Skull's "unique recipe": the most expensive recipe (a new weapon / part card or an upgrade, not rune / armor / trinket / potion) for a
## weapon type the hero in `slot` uses that the party can still make use of and does not own yet. "" when there is none.
func pick_skull_recipe(slot: int) -> String:
	var types: Array[String] = [WeaponCatalog.type_of(slot, 0), WeaponCatalog.type_of(slot, 1)]
	var best: Array[String] = []
	var best_price := -1
	for recipe in RecipeData.all():
		if recipe["direct"] or recipe.get("consumable", false) or owned_recipes.has(recipe["id"]):
			continue
		var card := str(recipe["card"])
		var kind := RecipeData.card_kind(card)
		if kind != "weapon" and kind != "B" and kind != "C":
			continue
		if not types.has(WeaponData.weapon_type_of_part(card)) or not recipe_target_open(recipe):
			continue
		var price := int(recipe["price"])
		if price > best_price:
			best_price = price
			best = [str(recipe["id"])]
		elif price == best_price:
			best.append(str(recipe["id"]))
	return "" if best.is_empty() else best.pick_random()


func mark_completed(chapter_id: String) -> void:
	if not completed_chapters.has(chapter_id):
		completed_chapters.append(chapter_id)


# --- Heroes' skills and feats ----------------------------------------------------------------------------------------------------
# The six heroes grow separately (heroes not used in a mission keep their progress). A hero has skill points (the campaign's SkillTree: starting
# points, `points_per_feat` for every completed feat), owns skills (bought from the tree, or granted by the campaign) and works on up to
# Campaign.parallel_feats feats at once. A feat is "live": it keeps its progress until it is completed or the player changes it - changing it
# (replace / unequip) throws that progress away. Counting what happens in a mission towards a feat is a separate step: add_feat_progress().
# Needs the hero data export (HeroData.available()) for the feats; without it no feat can be equipped.

## The hero ids a campaign tracks (HeroCatalog's six).
static func hero_ids() -> Array[String]:
	var ids: Array[String] = []
	for slot in HeroCatalog.HERO_NAMES.size():
		ids.append(HeroData.id_for_slot(slot))
	return ids


## A hero's progress record, made on first use (starting skill points of the campaign's tree). null for an id that is not one of the six.
func hero_state(campaign: Campaign, hero_id: String) -> HeroProgress:
	for entry in hero_progress:
		if entry.hero_id == hero_id:
			_normalize_feats(campaign, entry)
			return entry
	if not hero_ids().has(hero_id):
		return null
	var created := HeroProgress.new()
	created.hero_id = hero_id
	created.skill_points = campaign.effective_skill_tree().starting_points
	hero_progress.append(created)
	_normalize_feats(campaign, created)
	return created


## Keeps a hero's feats in line with the rules: an active feat is always in the list (a save from before the list existed gets its active feats at the front);
## the first time (and only then) the list is filled with ALL the hero's feats in the game's own order, so the hero has feats to work on from the start - the
## player can rearrange it; and the free places among the first `parallel_feats` are filled from the list (the setting may have been raised).
func _normalize_feats(campaign: Campaign, entry: HeroProgress) -> void:
	var at := 0
	for feat_id in entry.active_feats:
		if not entry.feat_queue.has(str(feat_id)):
			entry.feat_queue.insert(at, str(feat_id))
			at += 1
	if not entry.feat_list_ready and HeroData.available():
		for feat in HeroData.feats_of(entry.hero_id):
			var feat_id := str(feat["id"])
			if not entry.feat_queue.has(feat_id) and not entry.completed_feats.has(feat_id):
				entry.feat_queue.append(feat_id)
		entry.feat_list_ready = true
	_fill_active_feats(campaign, entry)


## Starts the next feats of the list until the hero works on `parallel_feats` of them. A feat the game does not offer yet (it needs other feats completed first)
## is skipped - it stays in the list and starts once it is unlocked and a place is free. Returns the ids started.
func _fill_active_feats(campaign: Campaign, entry: HeroProgress) -> Array[String]:
	var started: Array[String] = []
	var limit := maxi(campaign.parallel_feats, 1)
	for feat_id in entry.feat_queue:
		if entry.active_feats.size() >= limit:
			break
		if not entry.active_feats.has(feat_id) and HeroData.feat_offered(feat_id, entry.completed_feats):
			entry.active_feats[feat_id] = 0
			started.append(feat_id)
	return started


## The feats `list` would have the hero work on: its first `parallel_feats` entries that the game offers now (the others are locked or waiting).
func feat_window(campaign: Campaign, hero_id: String, list: Array[String]) -> Array[String]:
	var window: Array[String] = []
	var state := hero_state(campaign, hero_id)
	if state == null:
		return window
	var limit := maxi(campaign.parallel_feats, 1)
	for feat_id in list:
		if window.size() >= limit:
			break
		if HeroData.feat_offered(feat_id, state.completed_feats):
			window.append(feat_id)
	return window


## Whether the game offers this feat to the hero now (otherwise it is locked: other feats have to be completed first).
func feat_unlocked(campaign: Campaign, hero_id: String, feat_id: String) -> bool:
	var state := hero_state(campaign, hero_id)
	return state != null and HeroData.feat_offered(feat_id, state.completed_feats)


func skill_points(campaign: Campaign, hero_id: String) -> int:
	var state := hero_state(campaign, hero_id)
	return state.skill_points if state != null else 0


func owned_skills(campaign: Campaign, hero_id: String) -> Array[int]:
	var state := hero_state(campaign, hero_id)
	return state.skills if state != null else []


## The feats a hero is working on: feat id -> progress.
func active_feats(campaign: Campaign, hero_id: String) -> Dictionary:
	var state := hero_state(campaign, hero_id)
	return state.active_feats if state != null else {}


func completed_feats(campaign: Campaign, hero_id: String) -> Array[String]:
	var state := hero_state(campaign, hero_id)
	return state.completed_feats if state != null else []


## The hero's feat list, in order. The first `parallel_feats` entries are the active ones.
func feat_queue(campaign: Campaign, hero_id: String) -> Array[String]:
	var state := hero_state(campaign, hero_id)
	return state.feat_queue if state != null else []


## How many feats of the list are not being worked on yet because they are further down (the active places are taken).
func waiting_feats(campaign: Campaign, hero_id: String) -> int:
	var state := hero_state(campaign, hero_id)
	return maxi(state.feat_queue.size() - state.active_feats.size(), 0) if state != null else 0


## The feats the hero is offered that are not in their list yet - the choices for "add to the list".
func startable_feats(campaign: Campaign, hero_id: String) -> Array[Dictionary]:
	var queued := feat_queue(campaign, hero_id)
	var choices: Array[Dictionary] = []
	for feat in HeroData.feats_offered(hero_id, completed_feats(campaign, hero_id)):
		if not queued.has(feat["id"]):
			choices.append(feat)
	return choices


## Whether rearranging the list from `old_list` to `new_list` is a "change" the campaign may charge for: anything but adding feats at the END.
static func feat_list_change_costs(old_list: Array[String], new_list: Array[String]) -> bool:
	if new_list.size() < old_list.size():
		return true
	for index in old_list.size():
		if new_list[index] != old_list[index]:
			return true
	return false


## The active feats that would lose their progress if the list became `new_list` (they would be pushed out of its first `parallel_feats` available places or removed):
## feat id -> progress. Only a costly change (feat_list_change_costs) does that.
func feats_lost_by(campaign: Campaign, hero_id: String, new_list: Array[String]) -> Dictionary:
	var lost := {}
	var state := hero_state(campaign, hero_id)
	if state == null:
		return lost
	var window := feat_window(campaign, hero_id, new_list)
	for feat_id in state.active_feats:
		if not window.has(str(feat_id)):
			lost[feat_id] = state.active_feats[feat_id]
	return lost


## Replaces the hero's feat list (campaign map only: `in_mission` refuses). Every feat must be the hero's, not completed, and either already in the list or offered
## by the game's unlock rule. A rearrangement (not just feats added at the end) is charged once as the campaign says; the feats pushed out of the first places lose
## their progress and the next ones in the list start. Returns {} when refused, else {paid, lost (feat id -> progress), started (feat ids)}.
func set_feat_list(campaign: Campaign, hero_id: String, new_list: Array[String], in_mission: bool = false) -> Dictionary:
	var state := hero_state(campaign, hero_id)
	if state == null or in_mission:
		return {}
	var wanted: Array[String] = []
	wanted.append_array(new_list)  # a copy: new_list may be the list itself
	var seen := {}
	for feat_id in wanted:
		var feat := HeroData.feat(feat_id)
		if seen.has(feat_id) or feat.is_empty() or feat["hero"] != hero_id or state.completed_feats.has(feat_id):
			return {}
		if not state.feat_queue.has(feat_id) and not HeroData.feat_offered(feat_id, state.completed_feats):
			return {}
		seen[feat_id] = true
	var costly := feat_list_change_costs(state.feat_queue, wanted)
	if costly and feat_change_problem(campaign, hero_id) != "":
		return {}
	var lost := {}
	if costly:
		lost = feats_lost_by(campaign, hero_id, wanted)
		for feat_id in lost:
			state.active_feats.erase(feat_id)
		_pay_feat_change(campaign, hero_id)
	state.feat_queue.clear()
	state.feat_queue.append_array(wanted)
	return {"paid": costly, "lost": lost, "started": _fill_active_feats(campaign, state)}


## Adds a feat to the END of the hero's list (free). False when it is not allowed (not the hero's, not offered, already in the list).
func queue_feat(campaign: Campaign, hero_id: String, feat_id: String) -> bool:
	var state := hero_state(campaign, hero_id)
	if state == null or state.feat_queue.has(feat_id):
		return false
	var wanted: Array[String] = []
	wanted.append_array(state.feat_queue)
	wanted.append(feat_id)
	return not set_feat_list(campaign, hero_id, wanted).is_empty()


## "" when the hero's feat list may be rearranged now; else why not (the campaign's setting).
func feat_change_problem(campaign: Campaign, hero_id: String) -> String:
	match campaign.feat_change_mode:
		Campaign.FeatChange.NOT_ALLOWED:
			return tr("The feat order cannot be changed in this campaign.")
		Campaign.FeatChange.GOLD:
			if gold < campaign.feat_change_amount:
				return tr("Rearranging the feats costs %d gold - the party has only %d.") % [campaign.feat_change_amount, gold]
		Campaign.FeatChange.PER_HERO:
			if int(feat_changes.get(hero_id, 0)) >= campaign.feat_change_amount:
				return tr("No rearrangements left for this hero in the campaign.")
	return ""


## What rearranging the list costs, for the confirmation ("" when it is free).
func feat_change_note(campaign: Campaign, hero_id: String) -> String:
	match campaign.feat_change_mode:
		Campaign.FeatChange.GOLD:
			return tr("This costs %d gold.") % campaign.feat_change_amount
		Campaign.FeatChange.PER_HERO:
			return tr("Rearrangements left after this: %d") % maxi(campaign.feat_change_amount - int(feat_changes.get(hero_id, 0)) - 1, 0)
	return ""


## A rearrangement was made: take the gold and count it.
func _pay_feat_change(campaign: Campaign, hero_id: String) -> void:
	if campaign.feat_change_mode == Campaign.FeatChange.GOLD:
		gold = maxi(gold - campaign.feat_change_amount, 0)
	feat_changes[hero_id] = int(feat_changes.get(hero_id, 0)) + 1


## Counts `amount` more events towards an active feat (a negative amount takes some back; progress never drops below 0). When the goal is reached the
## feat is completed: it leaves the list, the next feat of the list starts by itself, the hero gets the campaign's `points_per_feat` skill points, and a recipe reward is learned by the party
## (a skill reward of the original game is not given - the points replace it). Returns {completed, title, points, recipe, started (titles of the feats that
## started because of it)} ({} when the feat is not active).
func add_feat_progress(campaign: Campaign, hero_id: String, feat_id: String, amount: int = 1) -> Dictionary:
	var state := hero_state(campaign, hero_id)
	var feat := HeroData.feat(feat_id)
	if state == null or feat.is_empty() or not state.active_feats.has(feat_id):
		return {}
	var progress := maxi(int(state.active_feats[feat_id]) + amount, 0)
	var result := {"completed": false, "title": str(feat["title"]), "points": 0, "recipe": "", "started": []}
	if progress < int(feat["goal"]):
		state.active_feats[feat_id] = progress
		return result
	state.active_feats.erase(feat_id)
	state.feat_queue.erase(feat_id)
	state.completed_feats.append(feat_id)
	for started_id in _fill_active_feats(campaign, state):
		result["started"].append(str(HeroData.feat(started_id).get("title", started_id)))
	var points := campaign.effective_skill_tree().points_per_feat
	state.skill_points += points
	result["completed"] = true
	result["points"] = points
	if feat["reward_kind"] == "recipe":
		var recipe_id := str(feat["reward"])
		if recipe_id != "" and not owned_recipes.has(recipe_id):
			owned_recipes.append(recipe_id)
			_remove_from_shops(recipe_id)
		result["recipe"] = recipe_id
	return result


## Whether the hero may buy this skill now: the campaign's tree opens it (parent owned, its conditions hold) and the points cover its cost.
func can_buy_skill(campaign: Campaign, hero_id: String, number: int) -> bool:
	var state := hero_state(campaign, hero_id)
	if state == null:
		return false
	var tree := campaign.effective_skill_tree()
	var slot := tree.node(number)
	if slot == null or state.skill_points < slot.cost:
		return false
	return tree.can_learn(number, state.skills, func(conditions: Array[Condition]) -> bool: return conditions_hold(campaign, conditions))


func buy_skill(campaign: Campaign, hero_id: String, number: int) -> bool:
	if not can_buy_skill(campaign, hero_id, number):
		return false
	var state := hero_state(campaign, hero_id)
	state.skill_points -= campaign.effective_skill_tree().node(number).cost
	state.skills.append(number)
	state.skills.sort()
	return true


## The campaign hands a skill out directly (a story reward): no points, no tree rules. False when the hero owns it already or the number is not a slot (1-14).
func grant_skill(campaign: Campaign, hero_id: String, number: int) -> bool:
	var state := hero_state(campaign, hero_id)
	if state == null or number < 1 or number > SkillTree.SLOTS or state.skills.has(number):
		return false
	state.skills.append(number)
	state.skills.sort()
	return true


func grant_skill_points(campaign: Campaign, hero_id: String, points: int) -> void:
	var state := hero_state(campaign, hero_id)
	if state != null:
		state.skill_points = maxi(state.skill_points + points, 0)


## What a won chapter / side quest gives the heroes: `points` skill points to EVERY hero and the listed skills (a grant for "" goes to every hero). Each
## thing given is noted in the summary's "items" for the result popup.
func _give_skill_rewards(campaign: Campaign, points: int, grants: Array[SkillGrant], summary: Dictionary) -> void:
	if points > 0:
		for hero_id in hero_ids():
			grant_skill_points(campaign, hero_id, points)
		_note_item(summary, tr("Skill points: +%d") % points)
	for grant in grants:
		var targets: Array[String] = []
		if grant.hero_id == "":
			targets = hero_ids()
		else:
			targets.append(grant.hero_id)
		for hero_id in targets:
			if grant_skill(campaign, hero_id, grant.number):
				_note_item(summary, "%s: %s" % [HeroData.hero_name(hero_id), HeroData.skill_name(HeroData.slot_id(hero_id, grant.number))])
