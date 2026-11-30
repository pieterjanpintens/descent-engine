class_name MonsterDisplay
extends Node3D

## Placeholder mockup for the Player's monster display (new 2026-09-15) -
## "combat" itself isn't designed yet; this exists purely to evaluate what
## switching the Player into a monster-facing view should look like before
## building anything real.
##
## Laid out in a grid (GRID_COLUMNS wide), each stand spaced CELL_SPACING
## apart. Builds its own Camera3D (a fixed, angled "look down at the
## tabletop" framing - no FreeLookCamera navigation needed for a first
## mockup) and the whole grid in _ready(), same "build dynamic content in
## code" convention used throughout this project (CreatorPalette's mesh
## grid, PropActionsDialog's action blocks, ...). Reuses the scene's
## existing DirectionalLight3D for lighting - a directional light isn't
## position-dependent, so it already illuminates this grid the same as it
## does LayeredMap, no dedicated light needed.
##
## Toggled on/off by MissionPlayer.gd (temporary "M" key hotkey for now,
## see that script's own _unhandled_input() - there's no real combat-
## trigger to switch views on yet, this is purely for eyeballing the look).
##
## **Real-asset proof of concept, 2026-09-16**: every stand now uses an
## actual extracted mesh + texture (REAL_MONSTERS below) instead of a cube
## placeholder - started with just Centurion, extended to 4 different
## monsters once that first one confirmed working. Sourced via
## tools/asset_import/dump_all_assets.py from each monster's own
## "<name> plastic pool.prefab" (the 3D-miniature-style mesh, not the
## flat/card one - see that tool's README).
##
## **Mesh loading, reworked 2026-09-16**: a hand-rolled runtime OBJ parser
## (ObjMeshLoader.gd) was tried first and produced consistently wrong
## orientation/shading no matter what coordinate-math theory was applied to
## it (several were, all wrong - see git history), while Godot's OWN native
## res:// OBJ importer rendered the identical file correctly on the first
## try with zero adjustment. Rather than keep chasing the custom parser's
## bug, the mesh is now converted ONCE via a one-off headless pass
## (models/original/monsters_temp/convert.gd - see that file and
## tools/asset_import/README.md) that lets Godot's own importer do the
## real work, then re-saves the result as a portable .tres under user://.
## At runtime this script just `ResourceLoader.load()`s that .tres directly
## - no custom parsing left in the runtime path at all. The raw .obj/texture
## files still live under user://monster_assets/<folder>/ (copied BY HAND,
## never committed, same rule as every other official asset - see
## claude.md's "Official asset overrides" section - this project ships zero
## copyrighted game content); only mesh.tres is actually read now, the
## .obj stays alongside it purely as the conversion's own source input.
## `_build_real_figure()` falls back to the same cube placeholder
## `_build_placeholder_figure()` still provides if a monster's .tres is
## missing (e.g. on a machine that never ran the extraction+conversion
## steps) - never hard-fails the whole grid over one missing asset.

const GRID_COLUMNS := 5  ## 18 monsters at 5 wide -> 4 rows (5/5/5/3), roughly square
const CELL_SPACING := 2.0
const BASE_SIZE := Vector3(1.2, 0.15, 1.2)
const FIGURE_SIZE := Vector3(0.6, 1.0, 0.6)  ## placeholder-cube size; its own diagonal is also the base target real meshes are auto-scaled to, see target_figure_diagonal below

## Where the nameplate (MonsterNameplate) sits: the middle of the tilted plate, in front of the base and lifted so its lower
## edge stays above the floor. Tune after a look.
const PLATE_Z_OFFSET := 0.95
const PLATE_LIFT := 0.38
## The camera: distance for a single monster (more monsters add to it) and how far in front of the figures it looks.
const CAMERA_BASE_DISTANCE := 3.2
const CAMERA_LOOK_AHEAD := 0.35
## The warm glow under every figure, like the original game's lit bases: an orange light just above the base and a soft glow on
## the floor around it. Tune after a look.
const BASE_GLOW_COLOR := Color(1.0, 0.45, 0.12)
const BASE_GLOW_ENERGY := 1.6
const BASE_GLOW_RANGE := 1.0
const BASE_GLOW_FLOOR_SIZE := 2.0
const BASE_GLOW_FLOOR_ALPHA := 0.55

## How deep to extrude the gap marker's flat quad into a real box, as a
## fraction of the panel's OWN height (outer-to-inner distance) rather than
## a fixed world-space number - keeps proportions consistent per-monster
## automatically, same reasoning as BaseGapDetector.GAP_WALL_HEIGHT_PCT.
## Visual tuning knob, not derived from geometry - see _build_gap_marker().
## Doubled 0.5 -> 1.0 2026-09-17 per direct user review in the Player.
const GAP_MARKER_DEPTH_RATIO := 1.0

## The gap marker's wall height, in GAME/WORLD space, applied identically
## to every monster regardless of its own raw mesh proportions - replaces
## an earlier per-mesh PERCENTAGE (BaseGapDetector's old GAP_WALL_HEIGHT_PCT,
## a fraction of each mesh's own height) 2026-09-17, after direct review in
## the Player ("the doomcaller height is fine, make that the height for
## all"): a percentage-of-own-height read inconsistent once monsters of
## different body proportions were compared side-by-side, even though it
## scaled correctly in the abstract. This value is Doomcaller's own
## previous 6%-based result, back-calculated once into world space (not
## eyeballed): (Doomcaller's raw mesh height) * 0.06 * (Doomcaller's own
## scale_factor at the time) = 0.05357. `_build_gap_marker()` converts this
## back into each mesh's own LOCAL units via `/ scale_factor` before
## calling `BaseGapDetector.detect_gap_quad()`, so the RENDERED height ends
## up identical everywhere, not just the percentage.
const GAP_WALL_HEIGHT_WORLD := 0.05357

## A `GAP_WIDTH_WORLD` constant (a shared world-space target for the
## outer_a/outer_b chord width, mirroring GAP_WALL_HEIGHT_WORLD above) was
## added and then REMOVED again 2026-09-17, same day - see
## `_build_gap_marker()`'s own doc comment for why (direct user review
## found it made every monster's marker look worse, not just failing to
## fix the Wight report it was built for). Numeric roster-wide
## verification (16/17 monsters already clustering around the same chord
## width) is NOT kept as justification here, on purpose - it looked like
## solid evidence beforehand and still turned out wrong once rendered.

## Each entry's own folder holds mesh.tres/diffuse.png under
## user://monster_assets/<folder>/ (see class doc above for how mesh.tres
## gets there). `extra_rotation_degrees` defaults to 0 for every monster now
## that Godot's native import path needs no coordinate correction for
## HANDEDNESS/winding - left in place as a real per-monster authoring knob
## (a specific model's own sculpted facing direction, a plain Y-axis yaw)
## rather than removed.
##
## `pitch_correction_degrees` (new 2026-09-16) is a DIFFERENT, X-axis fix -
## confirmed via Mesh.get_aabb() on the converted meshes that Zealot's own
## height genuinely runs along local Y (size.y is its largest dimension,
## as expected for an upright figure), but Centurion/Doomcaller/Fae all
## have Y as their SMALLEST dimension while Z is largest - i.e. those three
## are lying on their front, height running along Z instead of Y. This is
## a per-monster AUTHORING inconsistency in the original game's own Unity
## assets (each monster prefab apparently bakes a different rest-pose
## rotation into its mesh data), not a coordinate-system/handedness bug -
## same category as this project's own pillar-mesh pivot quirk (see
## FootprintRegistry's calibration note), just on a different axis and a
## different asset source. -90 brings a Z-up mesh's height into world Y
## (Rx(-90): y' = z, z' = -y, x' = x - verified by hand against Godot's
## rotation-matrix convention, not guessed) - `_build_real_figure()` below
## also has to read the CORRECT AABB axis (z instead of y) for scale/lift
## math when this is non-zero, since Mesh.get_aabb() reports the mesh's
## own local-space bounds, unaffected by whatever rotation gets applied to
## the MeshInstance3D node afterward. **Confirmed working in-editor** - the
## data-derived -90 sign was correct, no monster came out upside-down.
## Expanded 2026-09-16 from the original 4-monster proof of concept to
## (almost) every monster type `dump_all_assets.py` found under
## assets/d3/enemies/ (18 found; Dragon was extracted too but then dropped
## from this list - "not a model we need" - leaving 17) -
## `import_monster_meshes.py` reads this exact list (see that script's own
## docstring), so this array is the single source of truth for which
## monsters get extracted/converted, not just which ones the grid shows.
## `"folder"` values must match the game's own Unity folder names EXACTLY
## (case-insensitively) - confirmed against the real bundles, not guessed -
## including "blood sister"'s literal space.
##
## `pitch_correction_degrees` was FIRST guessed from a headless
## Mesh.get_aabb() dump of the converted meshes, classified by
## `ratio = size.y / max(size.x, size.z)` (Y vs. the taller horizontal
## axis), `ratio < 0.85` -> -90 - but that heuristic turned out to be
## insufficient on its own, confirmed 2026-09-17: Legionnaire (ratio
## 0.867), Salamander (1.159), and Vampire (1.085) all scored "OK" yet
## were STILL lying face-down in-editor - a large bounding box on the
## horizontal axes doesn't guarantee Y is actually the mesh's real height
## axis, it can just mean the mesh is wide/deep as well as mis-oriented.
## **Every current value below is either visually confirmed in-editor, or
## still unverified (Dragon was dropped from the roster entirely - "not a
## model we need" - so it's no longer a concern either way)**. Wolf is the
## one case where NEITHER sign was right: -90 (the ratio heuristic's
## guess) and +90 (tried next, since the user reported "needs the same
## rotation as Vampire/Salamander/Legionnaire but in the other way
## around") both actively broke it - the user's precise report of WHERE
## "down" ended up after +90 ("bottom part pointing to -Z axis", stated
## coordinate convention X=left/right, Y=up/down, Z=toward viewer) was
## enough to back-derive by hand that the RAW, uncorrected mesh's own
## local down direction is already ~(0,-1,0) - i.e. Wolf was correctly
## oriented from the start, and 0 is the only value that doesn't rotate a
## correct mesh into a wrong one. Exactly the "elongated quadruped body,
## naturally longer than tall even when standing right" case flagged as
## low-confidence in the very first diagnosis pass - the ratio heuristic
## isn't just less reliable for that shape, it was actively wrong here.
## `size_units` (new 2026-09-17) - the monster's real physical footprint in
## the actual board game, "1 unit" (a single tile-square) for every regular
## monster, "2" for Centurion specifically ("centaur is actually 2 times as
## big, so all monsters occupy one game unit, centurion is 4 units square"
## - 2x LINEAR scale, matching a 2x2 = 4-square footprint). This is real,
## intentional size variation, not mesh-scale noise to normalize away - see
## target_figure_diagonal below for how it's actually applied.
const REAL_MONSTERS := [
	{"name": "Bandit", "folder": "bandit", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": -90.0, "size_units": 1.0},
	{"name": "Berserker", "folder": "berserker", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": 0.0, "size_units": 1.0},
	{"name": "Blood Sister", "folder": "blood sister", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": 0.0, "size_units": 1.0},
	{"name": "Centurion", "folder": "centurion", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": -90.0, "size_units": 2.0},
	{"name": "Doomcaller", "folder": "doomcaller", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": -90.0, "size_units": 1.0},
	{"name": "Fae", "folder": "fae", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": -90.0, "size_units": 1.0},
	{"name": "Golem", "folder": "golem", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": 0.0, "size_units": 1.0},
	{"name": "Harbinger", "folder": "harbinger", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": -90.0, "size_units": 1.0},  ## BORDERLINE ratio (0.844), see array's own doc above
	{"name": "Legionnaire", "folder": "legionnaire", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": -90.0, "size_units": 1.0},  ## CONFIRMED in-editor 2026-09-17 - ratio heuristic said OK (0.867), was actually still lying face-down
	{"name": "Mercenary", "folder": "mercenary", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": -90.0, "size_units": 1.0},
	{"name": "Reanimate", "folder": "reanimate", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": -90.0, "size_units": 1.0},
	{"name": "Salamander", "folder": "salamander", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": -90.0, "size_units": 1.0},  ## CONFIRMED in-editor 2026-09-17 - ratio heuristic said OK (1.159), was actually still lying face-down
	{"name": "Specter", "folder": "specter", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": 0.0, "size_units": 1.0},
	{"name": "Vampire", "folder": "vampire", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": -90.0, "size_units": 1.0},  ## CONFIRMED in-editor 2026-09-17 - ratio heuristic said OK (1.085), was actually still lying face-down
	{"name": "Wight", "folder": "wight", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": -90.0, "size_units": 1.0},
	{"name": "Wolf", "folder": "wolf", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": 0.0, "size_units": 1.0},  ## CONFIRMED in-editor 2026-09-17 - was ALREADY correctly oriented; +90 (tried first) put its "down" at world -Z, back-derived by hand from that report to mean the RAW mesh's own local down is already (0,-1,0) - see array's own doc above
	{"name": "Zealot", "folder": "zealot", "extra_rotation_degrees": 0.0, "pitch_correction_degrees": 0.0, "size_units": 1.0},
]

## **Scaling reworked 2026-09-17** ("all these monsters are more or less
## the same size in real live, but they are not scaled like that") - every
## real mesh used to be auto-scaled so its HEIGHT (Y-axis, or the
## orientation-corrected equivalent) matched a fixed target, which
## guarantees identical HEIGHTS but leaves WIDTH/DEPTH completely
## unconstrained - confirmed as the actual root cause via direct
## computation, not guessed: Wolf (a naturally wide/long quadruped) and
## Vampire (a slender humanoid) both land on exactly the same forced
## height by construction, yet Wolf's rendered WIDTH (0.945) and DEPTH
## (1.483) came out meaningfully bigger than Vampire's (0.648/1.084) -
## same height, genuinely different overall bulk, which is exactly what
## the user was seeing ("the wolf is just a lot bigger than the vampire").
## Now scales by the mesh's own OVERALL BOUNDING-BOX DIAGONAL
## (`aabb.size.length()`, `sqrt(x²+y²+z²)`) instead of a single axis -
## rotation-invariant (doesn't care which local axis pitch_correction maps
## to "up", so no per-branch axis selection needed the way height_min
## still needs below) and captures TRUE overall size regardless of
## whether a creature is naturally tall-thin or short-wide, rather than
## forcing every body type into an identical silhouette height while
## bulk drifts freely.
##
## `size_units` (see REAL_MONSTERS' own doc above) is a REAL, intentional
## exception to "same size" - Centurion is canonically 2x bigger in the
## actual game, not mesh-scale noise, so its target diagonal is doubled
## rather than matched to everyone else's.
##
## Replaces an earlier single fixed REAL_MESH_SCALE that made Centurion
## look oddly large next to a placeholder cube ("the centaur is a bit
## different as it is bigger" - turned out, much later, to be a real
## design fact about the game rather than noise to normalize away, see
## REAL_MONSTERS' own `size_units` doc above).
##
## Not a `const` - `Vector3.length()` isn't a constant-foldable expression
## in GDScript (confirmed via a real parse error, not assumed:
## "Assigned value... isn't a constant expression"), so this is computed
## once in `_ready()` instead.
var target_figure_diagonal: float

var camera: MonsterViewCamera

## Set BEFORE add_child() to use this node as a plain holder for individual
## stands placed via place_stand() (MissionPlayer's "place the monsters on
## the map" step) instead of the roster-grid mockup: skips building the
## camera/grid and the test-only base-gap markers.
var standalone: bool = false


## Parent of every stand/figure/label, so refresh_monsters() can clear
## them all without touching the camera.
var _stands_root: Node3D

## One {"monster": RuntimeMonster, "box": AABB (local space)} per stand in the
## M view, rebuilt by refresh_monsters(); what monster_at() tests against.
var _stand_hits: Array = []

var _ground: MeshInstance3D
var _fog: MeshInstance3D  ## null without the game's cloud texture
## How far the lit floor reaches past the outer monsters (world units; the stands are CELL_SPACING apart), the fog's size compared
## with the map's, and the light on the figures. Tune after a look.
const LIT_MARGIN := 1.2
const FOG_SCALE := 0.15
## The lit area here is small, so the fog stays at its edge (barely reaching in) and is thinner than the map's.
const FOG_STRENGTH := 0.55
const FOG_INNER := 0.15
const FOG_OUTER := 0.45
const KEY_LIGHT_ROTATION := Vector3(-50.0, 20.0, 0.0)
const KEY_LIGHT_ENERGY := 0.9


func _ready() -> void:
	target_figure_diagonal = FIGURE_SIZE.length()
	_stands_root = Node3D.new()
	add_child(_stands_root)
	if standalone:
		return
	# Same big floor as the world map; the figures stand right on it. Like the map, only the area around the monsters is lit and the
	# rest falls into shadow and fog (set in _frame_camera()).
	_ground = GroundFloor.create(-0.01, GroundFloor.MONSTER_TEXTURE)
	add_child(_ground)
	_fog = PlayFog.create(FOG_SCALE, FOG_STRENGTH, FOG_INNER, FOG_OUTER)
	if _fog != null:
		add_child(_fog)
	# The map's key light belongs to the map and is hidden with it; this one lights the figures from the camera's side.
	var light := DirectionalLight3D.new()
	light.rotation_degrees = KEY_LIGHT_ROTATION
	light.light_energy = KEY_LIGHT_ENERGY
	add_child(light)
	_build_camera()
	refresh_monsters([])


## Rebuilds the M-key monster view from the live registry
## (MissionRuntime.monsters, new 2026-09-19): one stand per registered
## monster in a grid, each with its real colour chip on the base notch (the
## old roster-of-every-type test grid is gone - this shows only monsters
## that actually spawned). Also re-frames the camera on the grid.
func refresh_monsters(monsters: Array) -> void:
	for child in _stands_root.get_children():
		child.free()
	_stand_hits.clear()
	for i in monsters.size():
		var monster: RuntimeMonster = monsters[i]
		var info := find_monster(monster.folder).duplicate()
		if info.is_empty():
			continue
		info["name"] = monster.display_name()
		info["hitpoints"] = monster.hitpoints
		info["max_hitpoints"] = monster.max_hitpoints
		var status: Array[String] = []
		if monster.unaware:
			status.append(tr("Unaware"))
		for condition in monster.conditions:
			status.append(MonsterCondition.display_name(condition))
		if monster.damage_round_bonus != 0:
			status.append(tr("Damage %+d") % monster.damage_round_bonus)
		if monster.speed_round_bonus != 0:
			status.append(tr("Speed %+d") % monster.speed_round_bonus)
		info["plate"] = {"name": monster.display_name(), "level": monster.level, "hitpoints": monster.hitpoints,
			"max_hitpoints": monster.max_hitpoints, "defense": monster.effective_defense(),
			"weaknesses": monster.weaknesses, "resistances": monster.resistances, "immunities": monster.immunities,
			"known_weaknesses": monster.known_weaknesses, "known_resistances": monster.known_resistances,
			"known_immunities": monster.known_immunities, "status": ", ".join(status)}
		var origin := Vector3((i % GRID_COLUMNS) * CELL_SPACING, 0, (i / GRID_COLUMNS) * CELL_SPACING)
		_build_stand(origin, info, i, MonsterChip.color(monster.chip))

		# Pick box for monster_at(): a generous box over the stand (the
		# figures have no collision shapes, and their real height varies
		# with body proportions, see target_figure_diagonal).
		var size_units: float = info.get("size_units", 1.0)
		var half := BASE_SIZE.x * size_units * 0.5
		var height := target_figure_diagonal * size_units + BASE_SIZE.y
		_stand_hits.append({"monster": monster, "box": AABB(origin + Vector3(-half, 0, -half), Vector3(half * 2.0, height, half * 2.0))})
	_frame_camera(monsters.size())


## The live monster whose stand is under `screen_pos` as seen by this view's
## camera (nearest wins), or null. Used to resolve a hero portrait being
## dragged onto a monster (PlayerInteractionController) - combat's "attack".
func monster_at(screen_pos: Vector2) -> RuntimeMonster:
	if camera == null or not visible:
		return null
	var inverse := global_transform.affine_inverse()
	var ray_from: Vector3 = inverse * camera.project_ray_origin(screen_pos)
	var ray_dir: Vector3 = inverse.basis * camera.project_ray_normal(screen_pos)
	var best: RuntimeMonster = null
	var best_distance := INF
	for hit in _stand_hits:
		var point = (hit["box"] as AABB).intersects_ray(ray_from, ray_dir)
		if point == null:
			continue
		var distance := ray_from.distance_to(point)
		if distance < best_distance:
			best_distance = distance
			best = hit["monster"]
	return best


## Builds one monster stand (base + figure + name label) at `origin` in
## this node's local space. `monster` is a MonsterDisplay.REAL_MONSTERS
## entry; `index` only picks the placeholder-cube colour. `chip_color`
## (alpha 0 = none) draws the colour-chip marker on the base notch.
## Height figures stand at above a stand's origin: the plinth's thickness in
## the M-view grid, 0 for standalone (on-map) holders that have no plinth.
func _base_height() -> float:
	return 0.0  # no plinths anymore - figures stand directly on the floor


func place_stand(origin: Vector3, monster: Dictionary, index: int = 0, chip_color: Color = Color(0, 0, 0, 0)) -> void:
	_build_stand(origin, monster, index, chip_color)


## The REAL_MONSTERS entry whose `folder` matches, or an empty Dictionary.
## The combat dialog "croptop" of a monster type (`folder` as in REAL_MONSTERS).
static func crop_texture(folder: String) -> Texture2D:
	return OfficialAssetOverrides.texture_for("res://models/crops/monster_%s.png" % folder.replace(" ", "_"))


## EXPERIMENTAL (2026-09-27, branch experiment/monster-flat-meshes) - the
## combat view's monster side, second attempt: the game's own flat "card"
## mesh + texture (extracted by import_monster_meshes.py, see that script's
## own doc) instead of the tab-image crop_texture() above. `has_flat_card()`
## is the one place "does this monster have a real card" is decided, so
## callers never special-case a specific monster by name themselves - if
## the import script hasn't been run, or found nothing for a given folder,
## callers fall back to crop_texture() instead (currently expected for none
## of the 17, but the fallback stays cheap insurance either way).
##
## user://monster_assets/<folder>/flat_N.tres, N = 0, 1, 2... - usually just
## one piece, but a genuinely multi-piece card (confirmed: Fae, 3 pieces;
## Centurion, 1 piece but 3 SURFACES - body/wings/cloth, one mesh - see
## flat_surface_texture_overrides()'s own doc and import_monster_meshes.py's
## stage_centurion_flat()) stages/converts every kept piece, not just the
## first.
static func flat_mesh_paths(folder: String) -> Array[String]:
	var paths: Array[String] = []
	var i := 0
	while true:
		var path := "user://monster_assets/%s/flat_%d.tres" % [folder, i]
		if not ResourceLoader.exists(path):
			break
		paths.append(path)
		i += 1
	return paths


static func flat_diffuse_texture(folder: String) -> Texture2D:
	return _load_flat_texture(folder, "flat_diffuse.png")


static func _load_flat_texture(folder: String, filename: String) -> Texture2D:
	var path := "user://monster_assets/%s/%s" % [folder, filename]
	if not FileAccess.file_exists(path):
		return null
	var image := Image.load_from_file(path)  # same idiom as OfficialAssetOverrides._load_override_texture()
	if image == null:
		return null
	return ImageTexture.create_from_image(image)


## Per-monster surface-name -> extra texture filename, for a card whose
## pieces genuinely need more than one texture (confirmed: Centurion only -
## its card is one mesh with "body"/"wings"/"body" surfaces, see
## import_monster_meshes.py's stage_centurion_flat() for the full story;
## the "rock" the physical miniature stands on isn't part of this mesh at
## all). Any surface name NOT listed here just uses flat_diffuse_texture()
## - MonsterCombatPreview.show_meshes() is what actually applies this,
## per surface, by name.
const FLAT_SURFACE_TEXTURE_FILES: Dictionary = {
	"centurion": {"wings": "flat_diffuse_wings.png"},
}


static func flat_surface_texture_overrides(folder: String) -> Dictionary:
	var result := {}
	var files: Dictionary = FLAT_SURFACE_TEXTURE_FILES.get(folder, {})
	for surface_name in files:
		var texture := _load_flat_texture(folder, files[surface_name])
		if texture != null:
			result[surface_name] = texture
	return result


## True when a real flat card (mesh + texture) is available for this monster,
## or if the asset import script hasn't been run/found nothing.
## What a dialog needs to show this monster's flat model (CombatMeshPreview): the
## `monster_flat_*` keys when the real card exists, else the crop image, plus its
## `monster_size_units` - the same keys the combat view's cfg uses.
static func preview_data(folder: String) -> Dictionary:
	var data := {"monster_size_units": size_units(folder)}
	if has_flat_card(folder):
		data["monster_flat_meshes"] = flat_mesh_paths(folder)
		data["monster_flat_texture"] = flat_diffuse_texture(folder)
		data["monster_flat_rotation"] = flat_card_rotation(folder)
		data["monster_flat_surface_overrides"] = flat_surface_texture_overrides(folder)
		data["monster_flat_write_depth"] = flat_write_depth(folder)
	else:
		data["monster_image"] = crop_texture(folder)
	return data


static func has_flat_card(folder: String) -> bool:
	return not flat_mesh_paths(folder).is_empty() and flat_diffuse_texture(folder) != null


## Per-monster correction for the flat card's true facing (X/Y/Z degrees), applied by the combat view and the monster attack dialog.
## Confirmed by eye 2026-11-04 in a dummy render of every card: these nine were authored lying down (their thinnest axis is Y and their height runs
## along Z, the same signature the hero cards have), a pitch of -90 stands them up facing front. The others (thinnest axis Z) need nothing.
## +90 puts them upside down.
const FLAT_CARD_ROTATION_DEGREES: Dictionary = {
	"berserker": Vector3(-90, 0, 0),
	"doomcaller": Vector3(-90, 0, 0),
	"golem": Vector3(-90, 0, 0),
	"legionnaire": Vector3(-90, 0, 0),
	"mercenary": Vector3(-90, 0, 0),
	"reanimate": Vector3(-90, 0, 0),
	"salamander": Vector3(-90, 0, 0),
	"vampire": Vector3(-90, 0, 0),
	"zealot": Vector3(-90, 0, 0),
}


## Whether a card's material writes depth (CombatMeshPreview.show_meshes(..., write_depth)). A card that is ONE open mesh needs it, or its back-facing
## triangles are drawn over the front ones (the mercenary's helmet and torso looked hollow, parts of the back showed through). Cards made of
## several pieces that composite by paint order and alpha (a jacket cutout over trousers) must NOT write depth, or the transparent parts of the
## piece drawn first hide the piece drawn after it.
static func flat_write_depth(folder: String) -> bool:
	return flat_mesh_paths(folder).size() == 1


static func flat_card_rotation(folder: String) -> Vector3:
	return FLAT_CARD_ROTATION_DEGREES.get(folder, Vector3.ZERO)


static func find_monster(folder: String) -> Dictionary:
	for monster in REAL_MONSTERS:
		if monster["folder"] == folder:
			return monster
	return {}


## This monster's own REAL_MONSTERS size_units (1.0 default for an unlisted
## folder) - the same physical-size figure the M-view grid already scales
## by, reused as-is by CombatMeshPreview's relative-scale system (see that
## script's own doc) for the combat screen's monster side.
static func size_units(folder: String) -> float:
	return find_monster(folder).get("size_units", 1.0)


## TEMPORARY - a plain fixed Camera3D made it hard to tell what was
## actually wrong with a mesh's orientation/scale ("it's hard to tell
## what's wrong" - fair, a static angle can't rotate around a model to
## check). FreeLookCamera (the same right-click-drag/WASD navigation the
## world view already uses) for now - revisit once this stops being a
## "compare test meshes" mockup and becomes a real designed view.
func _build_camera() -> void:
	# A fixed angle with only zoom and sideways moves (MonsterViewCamera): the names and health bars face it once
	# instead of turning with it.
	camera = MonsterViewCamera.new()
	add_child(camera)
	camera.pitch_changed.connect(_on_camera_pitch_changed)

	# Starts hidden (visible = false in MissionPlayer.tscn), but a node's
	# _input()/_unhandled_input() processing is ON by default regardless of
	# visibility - without this, right-click-dragging in the WORLD view
	# before "M" is ever pressed would ALSO silently rotate this (invisible,
	# not yet current) camera. MissionPlayer._set_monster_display_visible()
	# re-enables this while shown.
	camera.set_process_input(false)
	camera.set_process_unhandled_input(false)


## Frames the camera on a grid of `count` stands (jump_to() rather than a
## manual position, so FreeLookCamera's internal yaw/pitch stay in sync).
## Called from refresh_monsters(), i.e. every time the registry changes.
func _frame_camera(count: int) -> void:
	var columns := mini(maxi(count, 1), GRID_COLUMNS)
	var rows := ceili(float(maxi(count, 1)) / GRID_COLUMNS)
	var grid_width := (columns - 1) * CELL_SPACING
	var grid_depth := (rows - 1) * CELL_SPACING
	var center := Vector3(grid_width * 0.5, 0, grid_depth * 0.5)

	# Distance scales with the grid's own diagonal (not a flat constant) -
	# 8.0 was sized for the original 2x2 proof-of-concept grid and left the
	# 5-wide/4-deep 18-monster grid mostly out of frame. Same "scale to
	# what's actually being framed" idea as MissionPlayer's
	# SPAWN_VIEW_RADIUS_MULTIPLIER, just simpler (a flat multiplier is
	# enough here - this is a static initial framing, not something that
	# needs a min-distance floor for a tiny grid, since FreeLookCamera
	# navigation is right there either way).
	var distance: float = max(grid_width, grid_depth) * 0.9 + CAMERA_BASE_DISTANCE
	# look a little in front of the figures, so figure and nameplate together sit in the middle of the screen
	center.z += CAMERA_LOOK_AHEAD

	# jump_to() (not a manual position + look_at()) specifically because it
	# also updates FreeLookCamera's own internal _yaw/_pitch state - set
	# those directly and the FIRST right-click-drag would compute rotation
	# from stale zeros and snap the camera back to facing however it
	# happened to be oriented at _ready(), same gotcha jump_to()'s own doc
	# comment already warns about.
	camera.set_limits(0.0, grid_width)
	camera.jump_to(center, distance)
	var lit_area := Rect2(0.0, 0.0, grid_width, grid_depth).grow(LIT_MARGIN)
	GroundFloor.set_play_area(_ground, lit_area, GroundFloor.MONSTER_FADE)
	PlayFog.set_area(_fog, lit_area)


## One "stand" = a base (the plastic-base stand-in) plus a figure (the real
## extracted mesh, or a placeholder cube if its files are missing) sitting
## on top, plus a floating name label.
func _build_stand(origin: Vector3, monster: Dictionary, index: int, chip_color: Color = Color(0, 0, 0, 0)) -> void:
	var size_units: float = monster.get("size_units", 1.0)

	# Base FOOTPRINT (X/Z) scales with size_units too, not just the figure
	# on top - confirmed as a real follow-on bug, not a math error: after
	# the diagonal-based scaling rework, Centurion's mesh was verified by
	# direct computation to be EXACTLY centered on its stand origin (world
	# X/Z center = (0,0), corner-to-corner), but a size_units=2.0 figure
	# standing on a still-1-unit-sized base visibly dwarfs/overflows a
	# base far too small to contain it, which reads as "off center" even
	# though the underlying math never was. Thickness (Y) stays constant -
	# only the game's own real footprint concept (bigger monster, bigger
	# base) should scale, not how tall the plinth itself is.
	_build_real_figure(origin, monster, index, chip_color)

	# Label offset scales with size_units too (a rough approximation, not
	# exact geometry - the real per-monster rendered height now varies with
	# body proportions as well as size_units since the diagonal-based scale
	# above no longer forces identical heights) so a genuinely bigger
	# monster's name doesn't end up floating inside its own figure.
	if monster.has("plate"):
		# a registered monster in the monster view: the original game's nameplate in front of the base (level, name, health,
		# defense, weaknesses, state) instead of a text label and a bare bar
		_build_base_glow(origin, size_units)
		var plate := MonsterNameplate.create(monster["plate"], camera.pitch if camera != null else MonsterViewCamera.PITCH)
		plate.position = origin + Vector3(0, PLATE_LIFT, PLATE_Z_OFFSET * size_units)
		_stands_root.add_child(plate)
		return
	var label := Label3D.new()
	label.text = monster["name"] if not monster.has("extra") else "%s\n%s" % [monster["name"], monster["extra"]]
	if standalone:
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED  # on the map: the free map camera can look from anywhere
	else:
		label.rotation.x = camera.pitch if camera != null else MonsterViewCamera.PITCH  # faces the monster-view camera
		label.add_to_group(FACING_GROUP)
	label.position = origin + Vector3(0, _base_height() + FIGURE_SIZE.y * size_units + 0.3, 0)
	_stands_root.add_child(label)


## Nameplates and labels that are tilted to face the monster-view camera follow its angle while zooming.
const FACING_GROUP := &"faces_monster_camera"


func _on_camera_pitch_changed(new_pitch: float) -> void:
	if _stands_root == null:
		return
	for node in _stands_root.find_children("*", "", true, false):
		if node.is_in_group(FACING_GROUP):
			(node as Node3D).rotation.x = new_pitch


static var _glow_texture: Texture2D


func _build_base_glow(origin: Vector3, size_units: float) -> void:
	var light := OmniLight3D.new()
	light.light_color = BASE_GLOW_COLOR
	light.light_energy = BASE_GLOW_ENERGY
	light.omni_range = BASE_GLOW_RANGE * size_units
	light.position = origin + Vector3(0, 0.18, 0.25 * size_units)
	_stands_root.add_child(light)
	if _glow_texture == null:
		var gradient := Gradient.new()
		gradient.set_color(0, Color(1, 1, 1, 1))
		gradient.set_color(1, Color(1, 1, 1, 0))
		var texture := GradientTexture2D.new()
		texture.gradient = gradient
		texture.fill = GradientTexture2D.FILL_RADIAL
		texture.fill_from = Vector2(0.5, 0.5)
		texture.fill_to = Vector2(1.0, 0.5)
		texture.width = 128
		texture.height = 128
		_glow_texture = texture
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * BASE_GLOW_FLOOR_SIZE * size_units
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.albedo_texture = _glow_texture
	material.albedo_color = Color(BASE_GLOW_COLOR, BASE_GLOW_FLOOR_ALPHA)
	material.no_depth_test = false
	quad.material = material
	var glow := MeshInstance3D.new()
	glow.mesh = quad
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glow.rotation.x = -PI * 0.5
	glow.position = origin + Vector3(0, 0.004, 0.1 * size_units)
	_stands_root.add_child(glow)


func _build_placeholder_figure(origin: Vector3, index: int, size_units: float = 1.0) -> void:
	var figure := MeshInstance3D.new()
	var figure_mesh := BoxMesh.new()
	figure_mesh.size = FIGURE_SIZE * size_units
	var figure_material := StandardMaterial3D.new()
	figure_material.albedo_color = Color.from_hsv(float(index) / REAL_MONSTERS.size(), 0.6, 0.85)
	figure_mesh.material = figure_material
	figure.mesh = figure_mesh
	figure.position = origin + Vector3(0, _base_height() + FIGURE_SIZE.y * size_units * 0.5, 0)
	_stands_root.add_child(figure)


## Loads `monster`'s pre-converted mesh + texture from
## user://monster_assets/<folder>/ via a plain ResourceLoader.load() (see
## class doc above for how mesh.tres gets there - Godot's own native
## importer already did the real conversion work, this just reads the
## result) and Image.load_from_file()/ImageTexture.create_from_image() (the
## exact same proven pattern OfficialAssetOverrides._load_override_texture()
## already uses for user:// textures). Auto-scales via the loaded mesh's own
## Mesh.get_aabb() so every monster's OVERALL SIZE (bounding-box diagonal,
## not just height - see target_figure_diagonal's own doc above for why)
## matches its `size_units`-scaled target regardless of its source mesh's
## native scale, and lifts it by its own AABB's lowest point (not a flat
## BASE_SIZE.y guess) so its feet sit AT the base's top surface rather than
## floating or sinking in. Falls back to the cube placeholder if the .tres
## is missing or fails to load.
##
## When `pitch_correction_degrees` is non-zero (see REAL_MONSTERS' own doc
## above), the "height" axis in the mesh's own LOCAL space is Z, not Y -
## Mesh.get_aabb() always reports LOCAL bounds, unaffected by whatever
## rotation gets applied to the MeshInstance3D node below, so the
## vertical-lift math (height_min below - the SCALE factor itself no
## longer needs this axis selection, see target_figure_diagonal's own doc)
## has to read aabb.position.z instead of aabb.position.y for those
## meshes, or feet/head would swap places.
func _build_real_figure(origin: Vector3, monster: Dictionary, index: int, chip_color: Color = Color(0, 0, 0, 0)) -> void:
	var mesh_path := "user://monster_assets/%s/mesh.tres" % monster["folder"]
	var texture_path := "user://monster_assets/%s/diffuse.png" % monster["folder"]

	if not ResourceLoader.exists(mesh_path):
		_build_placeholder_figure(origin, index, monster.get("size_units", 1.0))
		return
	var mesh: Mesh = ResourceLoader.load(mesh_path)
	if mesh == null:
		_build_placeholder_figure(origin, index, monster.get("size_units", 1.0))
		return

	var aabb := mesh.get_aabb()
	var pitch_correction: float = monster["pitch_correction_degrees"]

	# Which local-Z extreme counts as "feet" flips with the SIGN of the
	# pitch correction, not just whether it's applied - Rx(-90) maps
	# world_y = +local_z (so the local Z MINIMUM is the lowest point,
	# "feet"), but Rx(+90) maps world_y = -local_z (NEGATED - so the local
	## Z MAXIMUM becomes the lowest point instead). Using the min
	# unconditionally here was a real bug caught before Wolf's own
	# pitch_correction_degrees became the first (and, so far, only) +90 in
	# this roster ("needs the same rotation as Vampire/Salamander/
	# Legionnaire but the other way around") - without this, Wolf's feet
	# and head swap places, floating the figure off its base instead of
	# standing on it.
	var height_min: float
	if pitch_correction < 0.0:
		height_min = aabb.position.z
	elif pitch_correction > 0.0:
		height_min = aabb.position.z + aabb.size.z
	else:
		height_min = aabb.position.y

	# Diagonal-based, not height-based (see target_figure_diagonal's own doc
	# above for why) - rotation-invariant (sqrt(x²+y²+z²) doesn't care which
	# local axis pitch_correction maps to "up"), so no axis-selection branch
	# needed here the way height_min still needs one below for POSITIONING.
	var size_units: float = monster.get("size_units", 1.0)
	var raw_diagonal := aabb.size.length()
	var scale_factor := (target_figure_diagonal * size_units) / raw_diagonal if raw_diagonal > 0.0 else 1.0

	var figure := MeshInstance3D.new()
	figure.mesh = mesh
	figure.scale = Vector3.ONE * scale_factor
	figure.rotation_degrees = Vector3(pitch_correction, monster["extra_rotation_degrees"], 0.0)

	# Centers the figure horizontally on its stand (X/Z only - vertical
	# placement stays governed by height_min above, "feet on the base");
	# a mesh whose own local origin isn't centered under its geometry
	# otherwise sits visibly off to one side (confirmed real, e.g.
	# "model 2 is off center"). pivot_local is the local-space POINT that
	# should map onto the stand's origin: the AABB's CENTER on the two
	# horizontal axes, but its MIN on the height axis (same height_min as
	# above - swap which local axis is "up" under pitch_correction, don't
	# swap min-vs-center). figure.basis, read AFTER scale/rotation are
	# both set, already composes rotation+scale (confirmed via a headless
	# check, not assumed - Node3D.basis correctly reflects both), so
	# multiplying it through pivot_local gives the correctly rotated AND
	# scaled world-space offset with no separate hand-derived per-axis
	# formula needed.
	var pivot_local: Vector3
	if pitch_correction != 0.0:
		pivot_local = Vector3(
			aabb.position.x + aabb.size.x * 0.5,
			aabb.position.y + aabb.size.y * 0.5,
			height_min,
		)
	else:
		pivot_local = Vector3(
			aabb.position.x + aabb.size.x * 0.5,
			height_min,
			aabb.position.z + aabb.size.z * 0.5,
		)
	figure.position = origin + Vector3(0, _base_height(), 0) - figure.basis * pivot_local

	var material := StandardMaterial3D.new()
	if FileAccess.file_exists(texture_path):
		var image := Image.load_from_file(texture_path)
		if image != null:
			material.albedo_texture = ImageTexture.create_from_image(image)
	figure.material_override = material
	_stands_root.add_child(figure)

	# TEST ONLY - see BaseGapDetector.gd's own class doc for the full
	# feasibility investigation this is built from, including the
	# annulus-related known limitation logged as an open TODO rather than
	# re-guessed at again. figure.basis already has scale+rotation baked
	# in at this point (needed for the centering math above) - reused
	# as-is here too, since uniform scale doesn't change which vertices
	# are lowest/highest or their angular order, so it works equally well
	# for BaseGapDetector's own internal floor/angle analysis. scale_factor
	# is threaded through separately (not re-derived from figure.basis) so
	# _build_gap_marker() can convert GAP_WALL_HEIGHT_WORLD back into this
	# specific mesh's own local units - see that constant's own doc.
	# The chip marker: the REAL colour when one was given (registered
	# monsters), else - only in the old non-standalone mockup path - the
	# per-index test colour. Standalone placement without a chip has none.
	if chip_color.a > 0.0:
		_build_gap_marker(figure, mesh, chip_color, scale_factor)


## TEST ONLY - visually verifies BaseGapDetector.gd actually finds the
## right spot on every monster in the roster at once, without needing to
## launch the editor and eyeball each one individually (which isn't
## possible in this environment anyway - see this project's own
## "Unverified in-editor" convention). Builds a small flat 2-triangle quad
## covering the detected gap and parents it directly to `figure` - a plain
## child with NO extra local transform needed, since BaseGapDetector
## returns its 4 corners in the mesh's own untouched local space (the same
## space `figure.mesh`'s own vertex data already lives in), so it
## automatically inherits `figure`'s full position/rotation/scale chain
## for free. Cycles through GAP_MARKER_TEST_COLORS by grid index purely so
## every stand's coverage is visible at a glance, NOT a real per-monster
## color assignment (see that const's own doc). Silently does nothing if
## detection fails for this particular mesh - same "never hard-fail over
## one thing" convention as the real-mesh/placeholder fallback above.
##
## **`BaseGapDetector` SYNTHESIZES the inner two corners (outer_a/outer_b
## nudged straight up) instead of searching the mesh for a "real" higher
## vertex** - see that script's own class doc for why (the search-based
## approach's annulus bug and the two abandoned attempts at fixing the
## search itself, both tried and reverted after making the rendered result
## worse per direct user feedback).
##
## **Extruded into a real solid box, 2026-09-17** ("can we make it a mesh
## by extruding it backward a bit?") - the flat 2-triangle quad from before
## had zero thickness, relying entirely on UNSHADED + CULL_DISABLED to stay
## visible at all; this instead builds a genuine 6-face prism (front face +
## back face + 4 side walls) by pushing a second copy of the same 4 corners
## along the front face's own normal. `GAP_MARKER_DEPTH_RATIO` sizes that
## push as a fraction of the panel's OWN height (the outer-to-inner
## distance) rather than a fixed world-space number, so the marker's
## proportions stay consistent per-monster the same way GAP_WALL_HEIGHT_WORLD
## does. The extrude direction is just "whichever side the existing
## front-triangle winding faces, or its opposite" - `BaseGapDetector`
## never promised a specific outward/inward winding (see its own doc), so
## this was never derived from which way is physically "into the model,"
## it only needed SOME consistent direction to extrude into, and the sign
## is whatever reads correctly once actually seen rendered - currently
## `-normal` (see this function's own `back_offset` line for the full
## history: flipped to `+normal` once per direct feedback, then flipped
## BACK to `-normal` after `BaseGapDetector`'s own outer_a/outer_b
## labeling swapped under it during an unrelated rewrite, which silently
## reversed what `+normal` meant without this file's own sign changing -
## confirmed by direct computation, not guessed, that the swap exactly
## negates the cross product this normal comes from).
##
## `scale_factor` (the same value `_build_real_figure()` already computed
## for this monster's own scale) is what lets `GAP_WALL_HEIGHT_WORLD` - one
## fixed height in GAME space, shared by every monster - become the right
## LOCAL-space bump amount for THIS specific mesh (`/ scale_factor`, see
## that constant's own doc for why a shared world height replaced the
## earlier per-mesh percentage).
##
## **Width normalization (a `GAP_WIDTH_WORLD` re-centering step, matching
## the wall-height fix) was tried and REVERTED 2026-09-17** - direct
## review in the Player found it made every monster look WORSE, not just
## failing to fix Wight ("its still bad and all others look worse now").
## Numeric verification (16/17 monsters clustering tightly around the same
## world chord width before the change) looked like solid justification
## going in, but the rendered result said otherwise - the same lesson
## `BaseGapDetector.gd`'s own class doc already records from the annulus
## saga: don't trust numeric "looks consistent" checks over an actual look
## at the rendered output. Reverted back to using `detect_gap_quad()`'s
## own raw `outer_a`/`outer_b` directly - Wight's real problem (whatever it
## actually is) is still open, and needs a real look at its base mesh
## rather than another guess from this environment.
func _build_gap_marker(figure: MeshInstance3D, mesh: Mesh, marker_color: Color, scale_factor: float) -> void:
	var wall_height_local: float = GAP_WALL_HEIGHT_WORLD / scale_factor if scale_factor > 0.0 else GAP_WALL_HEIGHT_WORLD
	var quad := BaseGapDetector.detect_gap_quad(mesh, figure.basis, wall_height_local)
	if quad.is_empty():
		return

	var outer_a: Vector3 = quad["outer_a"]
	var outer_b: Vector3 = quad["outer_b"]
	var inner_a: Vector3 = quad["inner_a"]
	var inner_b: Vector3 = quad["inner_b"]

	var normal: Vector3 = (outer_b - outer_a).cross(inner_a - outer_a).normalized()
	var panel_height: float = (inner_a - outer_a).length()
	# Negated - 2026-09-17, after `BaseGapDetector.detect_gap_quad()` was
	# rewritten and its outer_a/outer_b labeling came out SWAPPED relative
	# to before (confirmed by direct computation: Zealot's new outer_a/
	# outer_b are the old outer_b/outer_a, and (outer_b - outer_a).cross(...)
	# is linear in its first argument, so swapping the two operands exactly
	# negates the result - verified numerically, dot product -1.0, not
	# assumed). That silently flipped the extrude direction back to the
	# one already rejected once ("extrude in the other direction") without
	# this file's own `+normal` sign actually changing - the fix belongs
	# here, not in BaseGapDetector (which never promised a specific
	# outer_a/outer_b handedness to begin with, see its own doc).
	var back_offset: Vector3 = -normal * panel_height * GAP_MARKER_DEPTH_RATIO

	var back_outer_a: Vector3 = outer_a + back_offset
	var back_outer_b: Vector3 = outer_b + back_offset
	var back_inner_a: Vector3 = inner_a + back_offset
	var back_inner_b: Vector3 = inner_b + back_offset

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_quad_face(st, outer_a, outer_b, inner_b, inner_a)  # front
	_add_quad_face(st, back_inner_a, back_inner_b, back_outer_b, back_outer_a)  # back (reversed)
	_add_quad_face(st, outer_a, outer_b, back_outer_b, back_outer_a)  # side: outer edge
	_add_quad_face(st, outer_b, inner_b, back_inner_b, back_outer_b)  # side: inner_b edge
	_add_quad_face(st, inner_b, inner_a, back_inner_a, back_inner_b)  # side: inner edge
	_add_quad_face(st, inner_a, outer_a, back_outer_a, back_inner_a)  # side: outer_a edge
	var marker_mesh := st.commit()

	var marker := MeshInstance3D.new()
	marker.mesh = marker_mesh
	var marker_material := StandardMaterial3D.new()
	marker_material.albedo_color = marker_color
	# Unshaded (flat, ignores DirectionalLight3D) so the test color always
	# reads the same regardless of lighting angle - a real solid box now
	# has correct outward-facing normals on every face (see
	# _add_quad_face()), so CULL_DISABLED is no longer load-bearing the way
	# it was for the old zero-thickness quad, but it's kept anyway as cheap
	# insurance against a degenerate/inverted face on some mesh's geometry.
	marker_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	marker_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	marker.material_override = marker_material
	figure.add_child(marker)


## Adds one flat-shaded quad face (as two triangles, `a-b-c` and `a-c-d`)
## to `st`, all four vertices sharing the SAME computed normal - correct
## for a hard-edged box like the gap marker's, where each face should read
## as a distinct flat plane rather than smoothly blending into its
## neighbors. `a, b, c, d` must be wound consistently (CCW when viewed from
## the direction the face should point) same as every other quad-from-4-
## points helper in this project.
func _add_quad_face(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var normal: Vector3 = (b - a).cross(c - a).normalized()
	st.set_normal(normal)
	st.add_vertex(a)
	st.set_normal(normal)
	st.add_vertex(b)
	st.set_normal(normal)
	st.add_vertex(c)
	st.set_normal(normal)
	st.add_vertex(a)
	st.set_normal(normal)
	st.add_vertex(c)
	st.set_normal(normal)
	st.add_vertex(d)
