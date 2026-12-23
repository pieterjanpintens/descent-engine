class_name SaveGame
extends Resource

## A saved Player session. Most of the actual progress lives on `mission`
## itself for free - MissionData is mutated IN PLACE all through play
## (a fired MissionTrigger's already_fired, a used PropAction's
## already_used, a reached MissionObjective's already_achieved, a
## MissionGroup's visible flag once revealed, a removed/moved prop/tile's
## entry - see claude.md's Story layer section for each of these), so
## saving the live mission resource carries all of that across without any
## extra bookkeeping - **but only as a path-less deep COPY** (see
## MissionPlayer.save_game()): the live mission was loaded from a file, and
## ResourceSaver writes any resource that still has a resource_path as an
## external reference to that file instead of embedding it, which silently
## dropped every bit of that progress on load. This resource only adds what genuinely lives OUTSIDE
## the mission: round/checkpoint, the chosen party, and MissionRuntime's own
## ephemeral state (custom variable values, the monster registry, which
## DAG branch is currently active) - plus the quest log, which is already
## nothing more than a plain list (Journal.entries), so it's carried as-is.
##
## MissionIO.save_game()/load_game() write/read this the same way
## MissionData itself is saved - see that class's own doc.

@export var mission: MissionData
@export var current_round: int = 1
@export var current_checkpoint: int = 0  ## RoundCheckpoint.Checkpoint, stored as a plain int
@export var player_roster: Array[int] = []
@export var hero_numbers: Array[int] = []  ## MissionRuntime.hero_numbers ([hero1], [hero2]... in texts); empty in older saves
@export var player_weapons: Dictionary = {}  ## hero slot -> Array[Weapon]
@export var player_trinkets: Dictionary = {}  ## hero slot -> {"id": base trinket id, "upgraded": bool} (one trinket per hero, equipped at embark)
@export var runtime_variables: Dictionary = {}  ## MissionRuntime.get_variables_state()
@export var wound_health_override: int = 0  ## MissionRuntime.wound_health_override
@export var collected_loot: Dictionary = {}  ## MissionRuntime.collected_loot (material -> count)
@export var hero_injuries: Dictionary = {}  ## MissionRuntime.hero_injuries (hero slot -> injury card name)
@export var hero_wounds: Dictionary = {}  ## MissionRuntime.hero_wounds (hero slot -> wounds)
@export var part_trigger_counts: Dictionary = {}  ## MissionRuntime.part_trigger_counts
@export var affliction_bonus_round: int = 0  ## MissionRuntime.affliction_bonus_round
@export var hero_times_targeted: Dictionary = {}  ## MissionRuntime.hero_times_targeted
@export var brooch_spawned: bool = false  ## MissionRuntime.brooch_spawned
@export var hero_interactions_round: Dictionary = {}  ## MissionRuntime.hero_interactions_round
@export var hero_attacks_round: Dictionary = {}  ## MissionRuntime.hero_attacks_round (hero slot -> attacks this round)
@export var hero_attacks_made: Dictionary = {}  ## MissionRuntime.hero_attacks_made (hero slot -> attacks made)
@export var track_positions: bool = false  ## MissionRuntime.track_positions (the campaign option, kept so a resumed mission plays the same way)
@export var overlord: Dictionary = {}  ## Overlord.to_dict(); {} = nobody plays the overlord
@export var allies: Array[Ally] = []  ## MissionRuntime.allies
@export var hero_positions: Dictionary = {}  ## MissionRuntime.hero_positions_state()
@export var camera_calibrations: Dictionary = {}  ## Table id ("" = main) -> CameraCalibration.to_dict() (MissionPlayer)
@export var monsters: Array[Dictionary] = []  ## RuntimeMonster.to_dict() per live monster
@export var current_objective_ids: Array = []  ## Array[Array[String]] - MissionObjective.id per watched candidate group
@export var journal_entries: Array[Dictionary] = []  ## Journal.entries, verbatim
@export var saved_at: String = ""  ## for the load picker/display only
## DEBUG SNAPSHOTS (see DebugSession): no mission copy (`mission` stays null) - the progress of the play (MissionProgress.capture())
## goes onto the mission as the editor has it NOW. `camera_view` = FreeLookCamera.export_view() so a rollback lands where you were.
@export var progress: Dictionary = {}
@export var camera_view: Dictionary = {}
