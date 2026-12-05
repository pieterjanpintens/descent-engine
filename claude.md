# Descent: Legends of the Dark — Mission Tooling: Project Summary

Custom Godot 4 (GDScript) tooling for designing and playing custom missions for
*Descent: Legends of the Dark*, built around the game's physical tile/pillar/stairs
components. Two apps share one data format: a **Mission Creator** (in-game paint
tool) and a **Mission Player** (loads and renders a saved mission).

## Architecture overview

**Note on file layout**: nearly all non-autoload `.gd` scripts (data classes,
`CreatorController`, `MissionPlayer`, `MainMenu`, `LayeredMap`, etc.) physically live
in one flat folder, `scripts/` — the groupings below (`creator/`, `player/`, `ui/`,
`map/`) describe the **scene** files (`.tscn`) and functional area, not the script's
actual directory. This works fine (Godot doesn't care where a script sits relative to
its scene, and several scripts are genuinely shared across Creator/Player). All five
autoload scripts (`FootprintRegistry`, `GameState`, `ComponentInventory`,
`OfficialAssetMap`, `OfficialAssetOverrides` — see **Official asset overrides**
below) live together in `autoload/`. (This folder was called `mission_data/` until it
was renamed to `scripts/` once it held far more than data-resource classes.)

**Data layer** (scripts in `scripts/`) — pure Resource classes, no logic beyond helpers:

- `MissionData` — root resource. Fields: `mission_name`, `grid_size`, `cell_size`,
  `tiles` (Dict[Vector3i, TileEntry] — flattened per-cell walkable/LOS data),
  `floor_placements` (Array[TilePlacement] — raw paint records: origin+mesh+orientation,
  needed to *repaint* the floor GridMap from saved data), `floor_occupied_cells`
  (Dict[Vector3i, Vector3i] — every covered cell → its origin, single-owner —
  floor tiles don't physically stack), `occupied_cells` (the prop equivalent,
  but **multi-owner**: Dict[Vector3i, Array] — every covered cell → an Array
  of every prop's origin cell whose footprint covers it, usually one entry
  but more than one is a legitimate, supported overlap, e.g. a gate inside an
  archway — see `FootprintRegistry.mark_occupied()`/`clear_occupied()` and
  `get_interactable_at()`/`prop_owners_at()`/`resolve_prop_priority()` below
  for how this is populated and resolved back to a single prop -
  `prop_owners_at()` also transparently migrates a cell still in the OLD
  single-owner format (a bare `Vector3i`, from a mission saved before
  this rework - confirmed as a real bug the same day: the very next edit
  that reached `mark_occupied()`/`clear_occupied()` on such a mission
  crashed with `Trying to assign value of type 'Vector3i' to a variable
  of type 'Array'`) into the new Array format on first touch, since both
  functions read through it rather than `occupied_cells` directly),
  `underlay_placements` /
  `underlay_occupied_cells` (floor-equivalent pair for the underlay hazard layer — kept
  as its OWN separate pair rather than folded into `floor_placements`/`tiles`, because
  an underlay hazard physically coexists with whatever floor tile sits on the same
  cells; writing it into the shared `tiles` dict would have one silently overwrite the
  other's `walkable`/`blocks_los` depending on sync order), `interactables`
  (Array[InteractableEntry]), `monster_spawns`, `triggers`, `objectives`,
  `custom_variables` (see **Story layer** below for the last three),
  `player_spawn_cells` (Array[Vector3i] - just cells, no per-spawn metadata
  unlike `MonsterSpawn`; drawn in the Creator with `P`, shown as a yellow
  overlay in the Player before round 1 - see `LayeredMap.gd` and
  `CreatorController.gd`'s controls list), `min_players`/`max_players`
  (both default 1-6, the full `HeroCatalog` range - enforced by
  `EmbarkDialog`, authored via `%MinPlayersSpinBox`/`%MaxPlayersSpinBox` in
  the Creator). Methods: `get_tile()`,
  `is_walkable()`, `blocks_los()` (simplified 2026-09-10 to just the floor
  `TileEntry`'s own flag, once `InteractableEntry.blocks_los` was
  removed as unused — see that entry below), `get_interactable_at()`
  (**reworked 2026-09-13** to resolve through `occupied_cells`' multi-owner
  shape: `prop_owners_at(cell)` returns every prop origin covering a cell,
  `resolve_prop_priority(owners)` picks the single "most specific" one —
  smallest footprint wins, a generic "specific object over a large
  structural one" heuristic requiring no authored priority field, confirmed
  against the real gate-inside-archway case where the gate's footprint is a
  strict subset of the archway's; ties break toward the most recently
  placed. `CreatorController._find_prop_origin()` uses the same two methods
  for raycast select/erase, so Creator and Player always agree on which
  prop a shared cell resolves to),
  `get_level_links_from()`, `get_component_usage()` (tallies floor + underlay +
  prop placements together for `ComponentInventory`). New 2026-09-14, all
  pure derived-view queries over current data (same category as the
  above, no runtime state involved) — see **Story layer**'s "Show Stage"
  entry for how they're used: `is_effectively_visible(node)` (a node's own
  `visible` AND every ancestor `MissionGroup`'s, cycle-guarded ancestor
  walk mirroring `CreatorOutline.is_valid_move_target()`'s own pattern),
  `get_stage_requirements(group_id)` (returns
  `{"floor"/"underlay"/"pillar"/"prop": {mesh_name: count}}` for
  everything under a group recursively that's currently
  `is_effectively_visible()` — pillars split out of `interactables` via
  `FootprintRegistry.allows_fine_placement()`, the existing exact-name
  check for `tall`/`mini`/`medium`), `find_starting_group_ids()` (which
  group(s) cover `player_spawn_cells`, for the auto-revealed starting room),
  `find_node_by_id(id)` (new 2026-09-14, returns whichever
  `InteractableEntry`/`TilePlacement` has that `OutlineNode.id` - searches
  `interactables`/`floor_placements`/`underlay_placements` in that order;
  groups aren't included, they have no GridMap presence to remove; safe
  to search all three since ids are globally unique -
  `allocate_object_id()` is one shared counter across every `OutlineNode`
  subtype, not per-collection - what `Effect.Type.REMOVE_OBJECT` resolves
  through, see `MissionRuntime.apply_effect()`/`LayeredMap.remove_node()`
  and **Story layer**'s `Effect` entry).
- `TileEntry` — mesh_item_name, walkable, blocks_los, region_id. Unrelated
  to `OutlineNode` below despite the similar-sounding `blocks_los` name —
  this is the flattened per-CELL floor logical data, not a placed
  object.
- **`OutlineNode`** (new 2026-09-10, `scripts/OutlineNode.gd`) — shared
  base class for everything that can appear as its own node in the
  Creator's outline tree (see **Creator outline tree** below):
  `InteractableEntry`, `TilePlacement`, and `MissionGroup` all
  `extends OutlineNode` now instead of each separately declaring the same
  four fields. Pulled out once all three ended up needing exactly the
  same thing — GDScript supports `class_name X extends Y` for custom
  Resource classes just as well as for built-in ones. Fields:
  - `id` — stable outline-tree identity, assigned once via
	`MissionData.allocate_object_id()` when first created, never
	regenerated. A caller that reconstructs one of these from scratch
	(e.g. `LayeredMap.sync_prop_cell()`/`rebuild_floor_tiles()`'s
	erase-then-recreate pattern) must carry this over from whatever was
	there before, or it silently orphans the node's identity/group
	membership — see those functions' own comments.
  - `parent_id` — empty = directly under the mission root in the outline
	tree, else another node's `id` (in practice always a `MissionGroup`'s,
	since only groups can be a parent — objects/tiles never are).
  - `reference_name` — optional, human-facing identifier (e.g.
	"front_door") so other props/triggers can reference this node's state
	in a Condition/Effect (see **Story layer**) — and doubles as the
	outline tree's display label when set, falling back to the node's own
	mesh name (or "(unnamed group)" for a `MissionGroup`) when empty.
  - `visible` — plain top-level bool (default true), not a dict key.
	Moved out of `InteractableEntry.props` here 2026-09-10 once every
	`OutlineNode` needed it, not just props with genuinely free-form extra
	data. **Consumed for real 2026-09-14** by `MissionData.is_effectively_visible()`
	(walks a node's own `visible` AND every ancestor `MissionGroup`'s
	`visible`) and `LayeredMap`'s Player-only paint-skip — see **Story
	layer**'s "Show Stage" entry and `LayeredMap.gd`'s own entry below.
- `TilePlacement` — layer (FLOOR/UNDERLAY enum), origin_cell,
  mesh_item_name, orientation, plus everything from `OutlineNode` above.
  Both FLOOR and UNDERLAY placements appear in the outline tree. A WALL
  layer/`WallGridMap` existed earlier but was removed 2026-09-11 (Open
  item #14, done) — the game has no wall concept, it was never used in
  real missions.
- `InteractableEntry` — type (PROP/DOOR/OBJECTIVE/HAZARD/LEVEL_LINK),
  mesh_item_name, origin_cell, footprint (Array[Vector3i],
  rotation-adjusted), orientation, plus everything from `OutlineNode`
  above (`id`/`parent_id`/`reference_name`/`visible`). Also: `props`
  (free-form Dict — "interactible" is the one well-known key left here,
  bool, default true when absent, toggling whether `actions` can
  currently be used; `blocks_movement`/`blocks_los` were removed
  entirely 2026-09-10, unused — `MissionData.is_walkable()` never
  actually read `blocks_movement`, `occupied_cells.has(cell)` alone
  already blocks movement regardless of a specific flag's value; either
  can come back as a `props` key later if a real need shows up), `actions`
  (Array[PropAction] — see **Story layer**), plus
  `link_from_cell`/`link_to_cell`/`link_bidirectional` for stairs
  (LEVEL_LINK type) — **not yet wired up to real stairs instances**, see
  Open Items. This dict is deliberately Object-only — `TilePlacement`/
  `MissionGroup` don't have one, `visible` graduating to `OutlineNode`
  itself is what made that possible.
- `MissionGroup` — a purely organizational node in the Creator's outline
  tree, NOT a spatial/gameplay concept. Entirely `OutlineNode` fields, no
  fields of its own — still its own distinct class (not just
  `OutlineNode` directly) so `MissionData.groups: Array[MissionGroup]` and
  the outline tree's own `SelectionType.GROUP` checks stay meaningful.
  `visible` cascades to a group's members for real now (2026-09-14) - see
  `OutlineNode`'s own entry above and **Story layer**'s "Show Stage"
  entry - `visible` here specifically is what an ancestor-chain walk
  checks at every level, so a group set invisible hides everything under
  it (recursively) regardless of each individual member's own flag.
- **`MonsterSpawn`** (reworked 2026-09-19) - a spawn AREA, an `OutlineNode`
  entity (id/parent_id/reference_name/visible) whose only own field is
  `cells: Array[Vector3i]` - an ORDERED list of tile-square ("game unit")
  cells. Tile N is `cells[N - 1]`: the number is just list position, so
  deleting or reordering a tile renumbers the rest automatically and no
  number is stored (an earlier version had one entity per drawn cell;
  never used, no migration). The old unused fields (`monster_type`,
  `facing`, ...) were removed. It appears in the Creator outline tree
  (`SelectionType.MONSTER_SPAWN`, label = `reference_name` or "Monster
  Spawn N (M tiles)"); selecting one highlights ALL its tiles, jumps the
  camera to the first, and makes it the ACTIVE spawn (see
  **`monster_spawn_paint_mode`**). Movable into groups (context menu +
  batch), promoted to the parent on group delete, found by
  `MissionData.find_node_by_id()`. `CreatorPropertiesPanel` shows an
  ordered tile list with up/down (swap by index) and remove buttons -
  the cheap alternative to redrawing tiles to insert one mid-list.
  Not done: click-selecting a spawn tile in Select mode
  (`select_at_cursor()` doesn't know the overlay), and no author-time
  warning for a 2x2 monster whose footprint overlaps another used tile
  (the Player just places the figures). **Unverified in-editor**
  (headless `--import` clean only).

## Story layer

Not built from a spec — designed in conversation, working through the actual
game flow first (see the round-loop diagram below) before naming any resource
shapes. Nothing here has a runtime evaluator or authoring UI yet — this is
the data model only, agreed upon 2026-09-10, implementation to follow.

**The round loop** (`RoundCheckpoint.Checkpoint` enum): six named points -
`BEFORE_PLAYER_PHASE` → `PLAYER_PHASE` → `AFTER_PLAYER_PHASE` →
`BEFORE_DARKNESS_PHASE` → `DARKNESS_PHASE` → `AFTER_DARKNESS_PHASE` → loop.
Player phase is where players act and report interactions (the app never
sees real player positions on the physical board - it only knows what gets
reported, matching the original game's own companion app). Darkness phase is
mostly hardcoded monster AI, not condition/effect driven. `NONE` means "not
checkpoint-driven" - see event-driven triggers below.

**Modulo check (2026-11-08)**: `Condition.Operator` also has `MULTIPLE_OF` ("mod = 0": the variable is a whole multiple of the value, e.g. `round_number` mod 3 = 0 = every third round) and `NOT_MULTIPLE_OF` ("mod != 0", e.g. every odd round with value 2), appended so saved operators keep their meaning. Whole-number variables only; a value of 0 or a non-INT variable never holds (neither operator). Offered in every condition row (`EffectEditor.build_condition_row()`), so objectives, triggers, prop actions, effects, side quests and narrative steps all get it. Headless-checked (6/3, 7/3, 0, divisor 0, float, via a real `MissionRuntime`); the dropdown was not seen on screen.

**One comparison primitive, shared everywhere**: `Condition` (variable_name +
Operator enum + value) and `Effect` (variable_name + value, a SET -
Condition's own read-side). Both
deliberately basic for now - no AND/OR nesting, no cross-object queries, no
increment/expression support. `conditions: Array[Condition]` anywhere in this
system is an implicit AND across every entry.

**`Effect` gained a second kind 2026-09-14, then a third, then a fourth,
all the same day**: `type` (`Effect.Type` enum
`SET_VARIABLE`/`SHOW_STAGE`/`REMOVE_OBJECT`/`RUN_TEST`, defaults
`SET_VARIABLE` - every existing saved `Effect` loads at this default,
matching its old behavior exactly, purely additive). `SET_VARIABLE`
is everything described above (`variable_name`+`value`). `SHOW_STAGE`
instead carries `target_group_id` (a `MissionGroup.id`) and means "reveal
this stage" - see **"Show Stage": board setup + group visibility** below.
`REMOVE_OBJECT` carries `target_object_id` (an `InteractableEntry` or
`TilePlacement`'s `id` - not a `MissionGroup`, which has no GridMap presence
to remove) and means "erase this prop or floor/underlay tile from the
board entirely" - requested for a door that should disappear once opened
(matching the physical game's own rule - an opened door token comes off
the board, rather than just being marked open), then immediately
generalized ("in general we should have an effect to remove things") so it
targets any placed prop or tile, picked by name, not a door/gate special
case. See `MissionRuntime.apply_effect()`/`LayeredMap.remove_node()` below
for how removal actually happens - same "runtime queues an id, the caller
with scene access acts on it" split `SHOW_STAGE` already established, since
`MissionRuntime` (a `RefCounted` with no scene/UI access) can't touch
`LayeredMap` itself. `RUN_TEST` is a "Test" - see that subsection below and
`MissionRuntime._run_test()` for the full mechanism; unlike the other
three, it's genuinely RECURSIVE (`pass_effects`/`fail_effects: Array[Effect]`
live directly on `Effect` itself - the exact same self-referential shape
`MissionObjective.children: Array[MissionObjective]` already proved safe in
this codebase) and it's what forced `MissionRuntime`'s effect-application
chain to become properly asynchronous, see that subsection for why. A
fifth kind, `SHOW_MESSAGE` (new 2026-09-17), was added later the same
session - see its own entry right below this paragraph. A sixth,
`MOVE_OBJECT`, and a seventh, `MATH` (both new 2026-09-18), were added the
next session - see their own entries right after `SHOW_MESSAGE`'s below.
All seven live in
ONE `Effect` type rather than separate effect classes specifically so
every existing `effects: Array[Effect]` list (`PropAction`,
`MissionTrigger`, `MissionObjective`/its `optional_objectives`) gets Show
Stage/Remove Object/Test/Show Message/Move Object/Math for free - no
second/third/fourth/fifth/sixth/seventh list needed anywhere.

**`SHOW_MESSAGE` (new 2026-09-17)** closes a real gap the others don't
cover: a `PropAction` can already fire a `SET_VARIABLE` effect silently
(e.g. talking to Donal sets `has_key = true`), but nothing ever told the
table that happened - "the problem is that the players are not notified
of this... we should add an effect that just pops up a dialog telling
what happened... eg 'Donald gave you the key to the front door' with an
ok button to close." Carries one field, `message: String` - the exact
text shown. Deliberately the simplest possible new Effect kind: no
branching, no variable write of its own, just
`await dialog.ask_ok(...)` in `MissionRuntime.apply_effect()` (the text
now passed through `_format_message()` first - see `message_variables`'
own entry right below for why) - reusing BOTH the already-existing
`PlayerDialog.ask_ok()` primitive
(built earlier for other purposes, never previously wired to an
authorable effect) and the same `dialog: PlayerDialog` reference
`RUN_TEST` already established as the one deliberate, narrow exception to
"`MissionRuntime` has no scene/UI access" - see that field's own doc
above for the full reasoning on why that exception exists. Authorable
from both `ObjectivesDialog.gd` and `PropActionsDialog.gd`'s own
`_build_effect_row()` copies - a "Show Message" entry in the existing
`Effect.Type` picker toggling a plain message `LineEdit` (committed on
Enter or focus-lost, same convention as every other single-line text
field in this project). Originally no separate editor window at all -
gained one anyway 2026-09-19 for `message_variables` alone, see that
field's own entry right below; the message text itself still stays
inline, only the growing variable list needed its own Window.

**`message_variables` (new 2026-09-19)** - requested directly: "in our
shown message dialog text we might want to reference variables... the
text can contain $1, $2 etc that represent entries in the list... at
runtime these must be replaced with the actual value of that variable."
An ORDERED `Array[String]` of declared variable names (any type, any
mix of built-in/custom - a message is narrative text, not a comparison,
so there's no reason to restrict this the way `MATH`'s operand pickers
restrict to INT) - the first entry is `$1`, the second `$2`, and so on.
`MissionRuntime._format_message(template, variable_names)` (new the same
day) does the actual substitution: a real `RegEx` (`\$(\d+)`, matching
ANY run of digits) rather than naive string replacement, specifically so
`$10`/`$11`/... substitute correctly instead of `$1` inside `$10`
matching first and corrupting the digit that follows it - confirmed by
direct headless computation across several cases (multi-digit indices,
the same `$N` reused twice, no placeholders at all, a bare `$` with no
digits after it left untouched), not assumed. **A `$N` with no
corresponding list entry substitutes as NOTHING** (an empty string, not
the literal `"$N"` text) - "if it references a position outside the
list, just show nothing" - `push_warning()`s regardless, so the
authoring mistake still surfaces to whoever's testing the mission, just
not to the table. Each substituted value goes through plain `str()` - a
bool/int/float/string all read naturally in narrative text with no
special-casing needed. Authorable via a new "Variables…" button (visible
alongside the inline message `LineEdit`, same `SHOW_MESSAGE`-only gate)
opening a small nested `Window` - same "doesn't fit one row, open a
small Window" reasoning as `RUN_TEST`'s own "Edit Test…" and the
`Effect.conditions` "Conditions…" button - listing each `$N:` entry with
a variable-name dropdown (the UNFILTERED `_build_variable_name_option()`,
any type), reorder ↑/↓, and remove buttons, plus "Add Variable".
**Reordering swaps by INDEX directly, NOT via the existing
`_move_in_array()` helper** - that helper finds its target by VALUE
(`array.find(item)`), which silently breaks for an `Array[String]` that
can legitimately contain the same variable name more than once (unlike
every other reorderable list in this project, which holds unique
`Resource` object references) - `.find()` would always resolve to the
FIRST matching entry regardless of which row's button was actually
clicked, quietly reordering the wrong one. Own copies of the editor in
both `ObjectivesDialog.gd`/`PropActionsDialog.gd`, same "each dialog
owns its own row-builder helpers" convention as everything else here.

**`MOVE_OBJECT` (new 2026-09-18)** - requested directly: "the input will
be an object and new target coordinates." The Story-layer/runtime
counterpart to `CreatorController`'s own interactive Move mode (`M` key,
new the same session, see **Creator tooling** below) - that one is
dragged live by a designer while building a mission; this one is
AUTHORED ahead of time and fires during actual play (a trap tile that
slides a prop, a trigger that repositions something once a puzzle
solves). Reuses `target_object_id` - the SAME field `REMOVE_OBJECT`
already has, since "which placed thing" is identical for both - plus a
new `target_cell: Vector3i`, the destination. **Authored in TILE-SQUARE
("game unit") coordinates**, not the finer GridMap `origin_cell`
`InteractableEntry`/`TilePlacement` actually store internally - the same
human-facing unit `CreatorStatusBar` (new the same session, see **Creator
tooling** below) shows a designer while hovering in the Creator, so a
coordinate read off that readout can be typed straight into this effect's
three X/Y/Z `SpinBox`es with no unit conversion in the designer's own
head. The actual conversion happens right before the move, via a new
`FootprintRegistry.tile_square_to_fine_far_corner()` (the missing inverse
of `fine_cell_to_tile_square()` - see that autoload's own entry above) -
`MissionRuntime` itself never needs to know this conversion exists, it
only ever queues/returns the raw authored tile-square `Vector3i`.

Same "runtime queues, the caller with scene access acts on it" split
`SHOW_STAGE`/`REMOVE_OBJECT` already established (`MissionRuntime` is a
`RefCounted` with no scene/UI access, can't call
`LayeredMap.move_node()` itself) - `apply_effect()` appends
`{"id": target_object_id, "cell": target_cell}` to a new
`_pending_object_moves: Array[Dictionary]` (a Dictionary rather than a
bare id, unlike `_pending_object_removals`, since a move genuinely needs
BOTH pieces of data), drained via the new
`drain_pending_object_moves() -> Array[Dictionary]` - `MissionPlayer`
drains it at the exact same two call sites as the other two queues
(`_advance_to()`, `_on_objectives_progressed()`), converting each entry's
tile-square `cell` to a real fine `origin_cell` via
`FootprintRegistry.tile_square_to_fine_far_corner()` right before calling
`layered_map.move_node(id, fine_cell)` (see that method's own entry
above - it already preserves the moved node's outline-tree identity,
built the same session for the Creator's own Move mode, so this effect
gets that guarantee for free with zero new logic there).

Authorable from both `ObjectivesDialog.gd` and `PropActionsDialog.gd`'s
own `_build_effect_row()` copies - a "Move Object" entry in the existing
`Effect.Type` picker, REUSING the same object-picker `OptionButton`
`REMOVE_OBJECT` already built (both write `target_object_id`, so
`object_option.visible` is now `true` for either type, not just
`REMOVE_OBJECT` alone), plus three new `SpinBox`es (X/Y/Z, each
committing on `value_changed` straight to `effect.target_cell` - unlike
`SHOW_MESSAGE`'s text field there's no natural "focus lost"/"submitted"
moment for a `SpinBox` trio, so this commits immediately per spin rather
than batching all three).

**(Superseded 2026-11-17: pillars now always sit on square corners, and Move Object puts a pillar on the far corner of the target square.)** **One accepted limitation, documented rather than solved**: targeting a
pillar (`tall`/`mini`/`medium`) with a tile-square coordinate lands it at
that tile square's FAR CORNER specifically, not any other sub-tile
position a pillar could otherwise legitimately occupy (pillars place at
`CELLS_PER_TILE`-subdivided fine-cell resolution - see
`FootprintRegistry.CELLS_PER_TILE`'s own doc for why) - a bare
tile-square index can't disambiguate which of a tile square's several
fine-cell corners was meant. Not expected to matter in practice (an
authored "move this to storyline-relevant coordinate X" effect is far
more likely to target a prop/door/tile than a structural pillar), and
`tile_square_to_fine_far_corner()`'s own doc comment carries the same
note for the next person who hits it.

**`MATH` (new 2026-09-18)** - requested directly as a generalization of
`SET_VARIABLE`'s plain assignment: "we can already assign a value to a
property... make effects to do basic math: operator: plus, minus,
multiply, divide, mod... allow the operands be value (int) or a other
variable (if possible filtered to the ones of type int)." Computes
`operand_a OP operand_b` and writes the result to `variable_name` - the
SAME field `SET_VARIABLE` already uses for its own target ("which
variable this effect writes" is identical for both, same reuse convention
`target_object_id` already established across `REMOVE_OBJECT`/
`MOVE_OBJECT`). `math_operator` is a small `Effect.MathOperator` enum
(`ADD`/`SUBTRACT`/`MULTIPLY`/`DIVIDE`/`MODULO`). Each of the two operands
is independently either a plain authored int constant
(`math_operand_a_literal`/`math_operand_b_literal`) or a reference to
another declared **INT** variable, read at evaluation time
(`math_operand_a_variable`/`math_operand_b_variable`, gated by
`math_operand_a_is_variable`/`math_operand_b_is_variable`) - "filtered to
the ones of type int" is enforced in the Creator's own operand picker
(`_known_int_variable_names()`, see `ObjectivesDialog.gd`'s own entry
below), not just documented, so an author literally can't select a
FLOAT/BOOL/STRING variable as a math operand in the first place.

See `MissionRuntime._apply_math()`/`_resolve_math_operand()` for the full
mechanism (both new the same day): resolves both operands first (bailing
- `push_warning()`, no partial write - if either references an
undeclared or non-INT variable), applies the operator via GDScript's own
native `int` `/`/`%` (confirmed by direct headless computation, not
assumed, that these truncate toward zero / take the dividend's sign,
same as most C-family languages - `-15 / 4 == -3`, `-15 % 4 == -3`),
guards division/modulo by zero explicitly (`push_warning()` + skip -
GDScript's own `int / 0` would otherwise be a hard runtime error, not a
graceful `INF`/`NaN` the way float division is), then writes the
computed int result through the EXACT SAME declared-type coercion
discipline `apply_effect()`'s own `SET_VARIABLE` body already uses
(`_declared_type()` + `_coerce()` - rejects an undeclared or built-in
target, but happily WIDENS an int result into a FLOAT-declared target,
same as `_coerce()` already does for a plain authored float value).
Reading a builtin (`round_number`/`player_count`) as an OPERAND is fine
(both are declared `INT`) - only WRITING one is disallowed, same rule
every other effect type already follows.

Authorable from both `ObjectivesDialog.gd` and `PropActionsDialog.gd`'s
own `_build_effect_row()` copies - a "Math" entry in the `Effect.Type`
picker reveals a `math_box`: the existing `var_option` target-variable
picker (reused, same as `SET_VARIABLE`'s), an operator `OptionButton`
(`+`/`−`/`×`/`÷`/`mod`), and two operand mini-editors built by a new
shared `_build_math_operand_editor(effect, prefix)` (own copy per file,
`prefix` is `"math_operand_a_"` or `"math_operand_b_"` - ONE function
handles both operands via `Object.get()`/`.set()` dynamic property
access rather than two near-identical copies, since the three fields
each operand reads/writes only differ by that prefix). Each operand's
own mini-editor is a "Var" `CheckBox` toggling between a literal
`SpinBox` and a variable `OptionButton` sourced from the new
`_known_int_variable_names()` (own copy per file, same "own copy per
dialog" convention as every other row-builder helper here - built-ins
`round_number`/`player_count` plus every `custom_variables` entry
whose `type == MissionVariable.Type.INT`, filtering out FLOAT/BOOL/
STRING variables entirely from this ONE picker specifically, unlike
`_known_variable_names()`'s unfiltered list every other variable
dropdown in this project still uses).

**`MOVE_FLOOR_TILE` (new 2026-11-24)** - appended `Effect.Type` ("Move Floor Tile" in the editor), e.g. a lift: moves the floor tile `target_object_id` by `Effect.move_offset` (x / z tile squares, y levels; default level +1; an OFFSET, not a destination, so no coordinate convention is involved) and everything standing on it: props whose cells all lie on the tile at its level (pillars on an inner corner too), tracked hero / monster figures whose squares are all on it, monster spawn tiles and highlight squares on it. Refused with a warning (nothing moves) when another floor tile or a prop that stays is in the way. `MissionRuntime` queues it in `_pending_object_moves` with an `offset` key; `MissionPlayer._apply_object_move()` sends it to `_apply_floor_move()` -> `LayeredMap.move_floor_tile(id, offset)` (returns the moved nodes and the tile's squares before the move; works for unpainted pieces too); every moved piece goes into the world log as an ordinary move (snapshots replay it). Editor row: a floor-tile picker + "Move by X / Level / Z". Problems checker: `no_floor_tile` / `missing_floor_tile` errors, `floor_move_zero` warning. **Bug fixed with it**: `rebuild_floor_tiles()` / `rebuild_underlay_tiles()` (which rebuild the data from the painted grid) used to DROP every piece the Player had not painted yet (an unrevealed stage) - so a Move Object / Remove Object on a floor tile during play lost the hidden stages' floors; they now keep every piece `LayeredMap.left_unpainted()` (editor-hidden, or in the Player not revealed / held back). Headless-checked (tile + tree up a level and back, a move onto another tile refused, unrevealed floors kept, validator, editor row); the figure / spawn-tile part and a real mission not run.

**Pillars as walls (2026-12-01)** - prop items `tall-wall`, `medium-wall`, `mini-wall` (`WallPieces`, `scripts/WallPieces.gd`): a pillar standing IN a square; plain 1x1 props (whole squares, floor needed under them), solid, sharing the pillar's copies (`ComponentInventory.MESH_TO_GROUP`), tall and medium block line of sight (`BuildRules.SIGHT_BLOCKING`), mini does not; they hold no floor up. Not stored in a mesh library: `WallPieces.add_to()` (from `LayeredMap._ready()`) makes the items from the pillar's mesh, shifted by one square, so no asset import is needed; `OriginalPropsLibrary.build()` skips them and `MapPlanValidator.known_meshes()` adds them. Offered to the AI stage generator; the confused "Take cover" action counts them as pillars (new / default lists only). Headless-checked and rendered; not placed by hand in the editor.

**`MOVE_OBJECT_BY` (2026-12-01)** - appended `Effect.Type` ("Move Object By"): moves a prop or hazard (`target_object_id`, "Self" in prop actions) by `move_offset` (the Move Floor Tile fields) from where it is NOW; firing it again moves it further. Queued in `_pending_object_moves` with a `by` key, carried out by `MissionPlayer._apply_object_move()` (a floor tile left as target moves like Move Floor Tile), logged as an ordinary move (snapshots). Figures on a moved prop do not go along. `LayeredMap.move_node()` (also Move Object and the editor's Move mode) no longer paints a piece of a stage that is not revealed, and refuses a cell whose anchor an unpainted piece holds. Problems: `no_move_object` / `missing_move_object` errors, `object_move_zero` warning. Headless-checked; not played.

**Stacked floor tiles (2026-11-30, for lifts)** - `TilePlacement.stacked` (floor tiles only; properties panel "Can lie on top of other tiles", one undo step): the tile may share squares with another floor tile, a platform or the vault's wall tops at its level. It is only DRAWN raised (one `floor_thickness`) while something really lies under it: `LayeredMap._update_raised()` (after every `_paint_all()` and on `mission_objects_changed`) checks every painted stacked tile against the painted other floors and `BuildRules.terrain_floor_cells()`; held by a pillar it looks like any floor tile. A GridMap cannot shift one cell, so a raised piece is painted with a COPY of its MeshLibrary item (same name, id + `RAISED_ITEM_IDS` 10000 - a GridMap cell holds 16 bits -, mesh and shapes 0.2 higher, made when first needed); name lookups by grid scan keep working, `find_item_id()` gives the plain one, code listing library items must skip `is_raised_item()`, and comparing ids needs `plain_item()`. Props standing wholly on a raised tile are raised too; `raise_at(cell)` lifts everything drawn through `get_tile_square_world_corners()` (figures, range numbers, start / spawn / highlight squares), the selection outline and the stage highlight. Ownership: `floor_occupied_cells` still has one owner per cell; `rebuild_floor_tiles()` writes unpainted tiles first and stacked ones last, so the visible tile on top owns shared cells (a click picks it) and the one below gets them back when the lift leaves. Because of that **`TilePlacement.cells()` (from the footprint) is what to use for "which cells does this tile cover"**: the validator, `MissionSight`, `MonsterMovement`, `StageHighlight`, `TableSetup.start_area()` and `move_floor_tile()` do. `move_floor_tile()` lets a stacked tile land on (or leave / go under) another one, refused only when both would have the SAME anchor cell (one item per GridMap cell). Validator: no `floor_overlap` for stacked tiles, a raised stacked tile may rest on a floor at its height, new warning `floor_move_blocked` (a Move Floor Tile effect that, from where the tile is drawn, would hit a tile or share an anchor). Headless-checked (tile on a tile with a chest, up one level free, onto the platform, back down, reload, removal) and rendered in a real window. Not done: two stacked tiles on each other, a tile on the vault's ROOM floor (the plate is ~0.4 high there), played in a mission.

**`SPAWN_MONSTERS` (new 2026-09-19)** - an eighth `Effect.Type`: tells the
table which monsters to take from the box and where to put them.
`target_object_id` = a `MonsterSpawn` id (the same "which placed thing"
field REMOVE_OBJECT/MOVE_OBJECT reuse), `spawn_monsters: Array[String]` =
ordered monster `folder`s (repeats allowed; first monster -> tile 1 of the
spawn, second -> tile 2, ...). Same "runtime queues, caller with scene
access acts" split: `MissionRuntime.apply_effect()` appends
`{"spawn_id", "monsters"}` to `_pending_monster_spawns`
(`drain_pending_monster_spawns()`), and `MissionPlayer` drains it at the
same two call sites as the other queues, `await`ing
`_run_monster_spawn()`: **step 1** an `ask_ok` listing what to take out of
the box ("2× Wolf"); **step 2** a standalone `MonsterDisplay` holder
(`standalone = true`, `place_stand()`) puts the real monster stands on the
map at their spawn tiles (so only the figures are shown, never the tile
positions), the camera frames them, and a scrim-less `ask_ok(text, false)`
("Place the monsters on the map as shown") waits for OK, then the holder is
freed. The holder is scaled so a 1-unit base fills ~85% of a tile. **2x2
monsters (Centurion, `size_units` 2)** use their tile as the FAR corner and
cover the tiles toward -X/-Z (FootprintRegistry's footprint convention).
Monsters beyond the spawn's tile count are listed as having no free tile.

**`SPAWN_RANDOM_MONSTERS` (new 2026-11-08)** - a stream of random enemies so players cannot stand still and heal ("move on or die"). Appended `Effect.Type`; `target_object_id` = the MonsterSpawn, `random_spawn_count` = HOW MANY as a formula (`LevelFormula.evaluate_count()`: difficulty, player_count, round_number, the mission's INT variables, min/max/clamp...; blank = 1, result 0-20, a broken formula = 0 with a warning), and the POOL is the same list / group a Spawn Monsters effect has (`spawn_monsters` / `spawn_group_id`, the "Monsters…" button; an entry listed twice is twice as likely). `MissionRuntime.pick_random_monsters()` makes each pick a random entry among those still available: spawn conditions hold, a base template, a known figure, and `can_field_another()` = a figure left in the box (`ComponentInventory.MONSTER_COUNTS` minus the live monsters of that type) and a chip colour left (a type needs its own colour, `COLOR_INDICATOR_COUNTS` limit the total). Unavailable entries are ignored, when the pool runs dry whatever is left spawns (maybe nothing, silently), never more than the spawn area's tiles. The picks are queued as an ordinary spawn request (`_pending_monster_spawns`), so the "take from the box" dialog, placement, surprise (Unaware…) and wake groups work exactly as for Spawn Monsters (the picks take the tiles in order). Counted by `spawn_use_count()` / `group_use_count()` and the no-area Problems check. Headless-checked (box limits: 3 wolves + 1 centurion = 4 picks, then none until one is released; formulas; editor row and formula check); not played in a mission. Typical use: a trigger "before the monster phase" with `round_number mod = 0` 3 and this effect. **Built-in variable `monsters_on_the_map`** (same day; read-only INT in `MissionRuntime.BUILTIN_TYPES`, in every variable picker and usable in `LevelFormula`s, so a count of `3 - monsters_on_the_map` tops the board up to three): the number of live monsters, kept in step by `_sync_monster_count()` on every `monsters_changed` (spawn, defeat, restore, table switch) and after a variables load, so a saved value is never stale. Headless-checked.

**Debug "Defeat" button (2026-11-08)**: during a debug session (`DebugSession.active()`) the combat view's successes screen has a red "Defeat (debug)" button under Conditions (`CombatView.debug_defeat_button`, hidden in the outcome and outside debugging). It confirms the attack like Confirm, but `PlayerInteractionController._attack()` passes `modifiers["debug_damage"] = 10000` to `MissionRuntime.resolve_attack()` (extra damage, immunity ignored), so it is a NORMAL attack: weapon parts, feat tracking, loot, defeat effects and the outcome view all still run. Headless-checked (button visibility, flag, kill of an immune monster with defense 50).

**Macros (branch `feature/macros`, phase 1 = core, 2026-11-08)** - make simple things easy: a MACRO is a named recipe with a few inputs that, applied to a node, GENERATES ordinary mission data (variables, prop actions, triggers); the runtime and the Player know nothing about macros and the generated data stays hand-editable. `MissionMacro` (`scripts/MissionMacro.gd`, a `RefCounted` base class; override `id()` (stable, saved), `title()`, `description()`, `fits(target)`, `params()`, `problem(values)`, `build(ctx, values)`), `MacroParam` (input kinds INT / BOOL / TEXT / CHOICE [[label, value]] / LOOT = an `Effect` of type LOOT edited with the normal Loot editor; the dialog is generated from them, so a macro needs no UI code), `MacroContext` (what `build()` creates through: `variable(wanted, type, default)` unique-names a declared variable, `action(wanted_id)` adds a `PropAction` with a mission-unique id, `trigger(t)` adds a trigger with an id, `base_name()` = the target's name or mesh name as a safe identifier - everything is recorded), `AppliedMacro` (a Resource on `OutlineNode.macros`: macro id, the input values, the generated variable names / action ids / trigger ids and a text fingerprint; carried over by `LayeredMap.sync_prop_cell()` and `CreatorController._carry_identity()` like `actions`), `MacroCatalog` (`builtin()` is still EMPTY in phase 1, `register()` for tests, `find()`, `for_target()`), `MacroEngine` (static, pure data: `apply()`, `reapply()` = regenerate with new inputs - frees and reuses the variable names so outside references stay valid and puts the new action back at the old action's position -, `remove()`, `is_modified()` = the generated pieces were edited by hand or deleted, `problem()` = unknown macro id) and `MacroDialog` (fixed 600x540 window, form scrolls; `open_for(mission, target, macro, existing = null)`; Apply / Regenerate, Remove macro and a yellow warning when the generated data was edited by hand; each is ONE undo step through `operation_history.record()`, `macro_changed` signal; the owner assigns `operation_history` / `layered_map`). `EffectEditor` got public `loot_summary()` / `open_loot_editor()`. Headless-checked with a test macro (apply, unique names, regenerate keeps names and order, hand-edit detection, remove, save / load round trip, `SharePackage.validate_resource_text` accepts the saved mission, the dialog's apply / edit / remove); the dialog was not seen on screen. **Phase 2 (same day): the Treasure Chest macro and the editor entry points.** `TreasureChestMacro` (`id` "treasure_chest", fits a prop whose mesh is `chest`; inputs: test attribute (Strength / Agility / Intelligence / Will), successes needed in total (1-99), loot (a Loot effect, must not be empty)) generates, on the chest: the INT variable `<chest>_progress`; ONE prop action "Open the chest" (description = a default sentence per attribute + "(<Attribute> test)", texts in `TreasureChestMacro.ATTRIBUTE_TEXTS`); its effect is a Test that accumulates into the variable and is judged on the running total (`compare_accumulated`), pass branch = the Loot effect (title "Chest", text = the attribute's success sentence when the author left it empty) then Remove Object on "Self"; fail branch = a "the lock holds" message (the required number is never shown). `MissionMacro.repeatable()` (default false: a macro already applied is not offered again), `MacroEngine.available_for(target)` / `titles()`. **Entry points**: the properties panel has a "Macros:" section for a selected prop (`CreatorPropertiesPanel._rebuild_macros()`: each applied macro with an Edit… button, "(edited by hand)" when the generated data changed, and an "Apply macro: X…" button per macro that fits; `open_macro()`), the 3D right-click menu has "Edit macro: X…" / "Apply macro: X…" items on a prop (`CreatorContextMenu._fill_macro_items()`, ids from `MACRO_FIRST_ID` 2000), and the outline marks a prop that has macros with " ⚙" and a tooltip. **Problems checker**: `MapPlanValidator._check_macros()` warns about a macro record this editor does not know and a macro on a node it does not fit. Headless-checked: the generated structure, a play-through with a real `MissionRuntime` and `PlayerDialog` (attempt 1 = 2 successes: no loot, attempt 2 = 4: total 6 >= 5, 30 gold collected, the chest queued for removal), the properties panel (apply through the real undo history, the section switches to the applied row), the outline marker and the context menu items; the dialog and menus were not seen on screen. **Phase 3 (same day): two more macros, tutorial 3.** `LockedDoorMacro` (a `gate`; inputs: the message when it is tried while locked, "can be forced" + attribute + successes): declares `<door>_unlocked` (BOOL, false - set it from anywhere, e.g. a key found in a chest) and the actions "Open the door" (condition unlocked = yes, removes the door via Remove Object on Self) and "Try the door" (unlocked = no, shows the message); when forceable also `<door>_force` (INT) and "Force the door" (unlocked = no, an accumulating Test, pass = message + remove the door, fail = "the door holds"). `ReinforcementsMacro` (a `MonsterSpawn`; inputs: a MONSTERS pool, every Nth round, not before round, limit on `monsters_on_the_map`, fill-up-to-the-limit or a fixed count): ONE repeating trigger before the monster phase (`round_number >= start`, `round_number mod = 0 every`, `monsters_on_the_map < limit`) with a Spawn Random Monsters effect at that spawn area (count `limit - monsters_on_the_map` when filling). New param kind `MacroParam.Kind.MONSTERS` (an Effect of type SPAWN_RANDOM_MONSTERS edited with the Spawn Monsters editor; `EffectEditor.open_monsters_editor()` / `monsters_summary()`; note: a monster group made inside that editor is a mission change without its own undo step). The outline marks spawn areas with macros (" ⚙") and the Problems check covers them. **Tutorial 3, "Macros: shortcuts for common things"** (`data/tutorials/macros.json`, 9 steps, start = `finished_fork.tres`, peek = `finished_macros.tres`): a chest in the Lair + the Treasure chest macro (check `lair_chest` / `chest_macro`, assists `place_lair_chest` - picks a free Lair square from `floor_occupied_cells` - and `apply_chest_macro`), Reinforcements on the cave's spawn area (`reinforce_macro`, `apply_reinforce_macro`, pool = the Lair guards group), then edit / regenerate / remove and the Problems check; `finished_macros.tres` was made by running the three assists on the finished fork (0 errors, 0 warnings).
**Phase 4 (same day): macros in packages and in the AI stage generator.** Shared packages need nothing new: `AppliedMacro` records and what the macros generated are plain mission data (checked: `SharePackage.build_mission` + `read` accept a mission with macros; an editor that does not know a macro id only warns). The AI stage generator (`StageGenerator`) may now ask for a macro on a planned prop: a piece can carry `"macro": {"id": ..., params}`; `MissionMacro.plan_hint()` ("" = not offered to the AI; chest and door only) tells the AI how, `MacroCatalog.describe_for_ai()` / `StageGenerator._macro_section()` put it in the prompt, `MacroCatalog.for_plan()` + `MissionMacro.fits_mesh()` / `values_from_plan()` (nothing is trusted: numbers clamped, a choice matched by label, loot from a "gold" number) turn the answer into inputs in `MapPlanValidator._read_piece()` (an unknown macro, a macro that does not fit the mesh or unusable inputs are dropped with a `bad_macro` WARNING), and `StageBuilder.build()` applies them through `MacroEngine` after the names are set. Headless-checked with a hand-written plan (chest Agility 5 / 50 gold, a forceable gate with the number clamped to 99, a tree and an unknown macro ignored; the prompt mentions the two macros); not tried against a real AI. **Not built (later)**: user-defined macros ("save this selection as a macro" - needs placeholders for names / variables), a macro for other targets (stages, tables), the AI plan generator proposing macros for campaign missions.
**User-defined macros, engine part (phase 5, steps 1-2, no UI yet):** a macro can now be DATA instead of a GDScript class. `MacroTemplate` (Resource: `macro_id`, title, description, version, `target_type` PROP / MONSTER_SPAWN / ANY, `meshes`, `plan_hint`, `params`, `parts`, `bindings`; `problems()` = every defect, built-in ids refused) holds the recipe: `MacroTemplatePart`s (kind VARIABLE / ACTION / TRIGGER, unique `key`, `wanted` name or id, `data` = a plain MissionVariable / PropAction / MissionTrigger) and `MacroBinding`s (`path` "partkey/field/0/field" -> `param_id`; a Resource input such as Loot or Monsters is copied in whole with `overrides` always set and `fill_empty` set only where empty). Texts use `{tokens}` (`MacroTokens`, replaced in every saved String of the copies incl. the per-language maps, unknown tokens left alone): `{base}`, `{var:KEY}` / `{action:KEY}` (the real unique names), `{PARAM}`, `{PARAM.label}`, `{PARAM.value}` and for a CHOICE the extra texts of its optional third element (`{attribute.success}`). `UserMacro` (extends MissionMacro) builds it: names variables / action ids first (`MacroContext.unique_action_id()`, `adopt_action()`, `unique_variable_name()` are new), then tokens, then bindings, then adds actions and triggers - so MacroEngine apply / regenerate / remove / hand-edit detection, MacroDialog, panel, context menu and Problems work unchanged. `MacroParam` is now a Resource (`allow_empty` added) so inputs can be saved. `MacroTemplateLibrary` keeps templates as `user://macros/<id>.tres`; `MacroCatalog.user_macros()` / `reload_user_macros()` add them to `all()` (a built-in id always wins). Limits on purpose: a template has no conditionals ("only when this input is on"); an applied record stores only the macro id and inputs, so a mission opened where the template is missing only warns (embedding the template in the record is still to do). Headless-checked: the Treasure chest macro rewritten as a template gives byte-identical generated data (variables, action, effects) to the built-in for all four attributes with and without loot text; unique names for two chests, regenerate, hand-edit detection, remove, a trigger using {action:KEY} and a bound number, bad bindings found, disk round trip through the catalog, record survives a mission save. **Capture (phase 5, step 3):** "Save as macro…" (properties panel macros section, right-click menu on a prop with actions) opens `MacroCaptureDialog` (fixed 660x640, form scrolls) around `MacroCapture` (`scripts/MacroCapture.gd`, pure data, instance per prop holding the author's choices; `refresh()` recomputes candidates, `build(title, description, id, any_prop)` makes the `MacroTemplate`). It decides: which prop actions are in (default all); which triggers belong (fired by a chosen action's id = in; reading one of the macro's variables = in when that variable is owned); for each variable the pieces mention, CREATED BY THE MACRO (default when nothing outside the chosen pieces mentions it - counted over the whole mission with `MacroWalker.count_texts`, skipping the macro records and declarations; wanted name becomes `{base}_rest` when it starts with the prop's base name) or CHOSEN WHEN APPLIED (the new `MacroParam.Kind.VARIABLE` input: a variable picker limited to the type, default the captured name; `UserMacro.problem()` refuses an empty choice; `MacroDialog._variable_picker()`); which fields become inputs (offered and ticked by default: Loot effects, the test attribute, successes needed; offered but unticked: message texts, action name / description, numbers and yes/no in conditions, Set Variable values, Math literals; each gets an editable label and becomes a typed MacroParam with the captured value as its default - a Loot input keeps a copy of the captured effect - plus a MacroBinding). Names in the copies are rewritten to tokens by exact match (`MacroWalker.map_strings`: owned variable -> `{var:KEY}`, chosen variable -> `{param}`, action id -> `{action:KEY}`, the prop's own id in effects -> `Effect.SELF_ID`); runtime flags (`already_used`, `already_fired`) are cleared. An action with NO id (only its Name was typed) gets an id from its name (`drink_from_the_well`, else `action`) so the part has a usable key - before this the capture failed with "A part has no usable key ('m_')" (fixed 2026-11-09); an empty id is never put in the text-to-token mapping. Warnings (shown in the dialog) for effects that point at another prop, a stage or a monster group of this mission (a template cannot choose those when applied). **"Replace what I made with the macro" (checkbox in the dialog, ticked by default, 2026-11-09)**: after saving, `MacroCapture.replace_original(template)` removes the chosen actions, the selected triggers and the created-by-the-macro variables from the mission and applies the new macro to the same prop with the captured values (`UserMacro.default_values()`), as ONE undo step ("Replace with macro", through the dialog's `operation_history` / `layered_map`, set by the properties panel) - removing first frees the names, so the prop gets the same variable name / action id back and other references keep working; unticked, nothing in the mission changes. Tutorial 4's capture step and its `save_well_macro` assist do the same. Saving writes `user://macros/<id>.tres`; saving an existing id replaces it with `version + 1` (records already applied keep their data until regenerated). Not captured: monster / spawn effects as inputs (the spawn area and monster group references are mission-specific), other kinds of target (spawn areas, groups). Headless-checked: the captured Treasure chest macro applied elsewhere with its default inputs gives byte-identical data to the original (fingerprint), changed inputs change the data, names follow the new prop, an external flag becomes a variable picker and is rewritten into the new mission's variable, owned counter gets a unique name, trigger fired by the action is copied and still hooked to the new action id, self-removal stays self, other-object warning, text input with a custom label, disk round trip, the dialog (title / id / save enabled rules, replace + version bump, the macro form opens for the saved macro) and a real-window screenshot of the dialog. **Macro manager (phase 5, step 4):** Mission > "Macros…" opens `MacroManagerDialog` (fixed 820x600, code-built; `changed` signal makes `CreatorSaveLoad` call `notify_objects_changed()` so open panels offer the current list): a list of the author's templates (`MacroCatalog.user_macros()`) and a form for the selected one, edited as a COPY (Revert / switching drops it; Save adds 1 to `version` and writes through `MacroTemplateLibrary.save_template()`). Editable: name, description, the piece names it applies to (empty = any prop), repeatable, and per input its label, hint, default (number / yes-no / text / choice / variable name / Loot and Monsters via the normal editors) and order (up / down); what it GENERATES is shown as a count and changed by capturing again under the same id. Also Delete macro (confirmation; props that used it keep their data), Export… (copies the saved .tres to a chosen path) and Import… (`MacroTemplateLibrary.read_importable(path)`: size cap 1 MB, the TEXT is checked first with `SharePackage.validate_resource_text(text, "MacroTemplate")` - only the app's own data classes and plain values -, then loaded through a temp file, then `problems()`; a built-in id is refused, an existing id asks before replacing). Headless-checked: list / select / edit / save (version 2, order kept) / revert / export + import round trip / five hostile files (foreign script, Object(...), wrong class, a node section, plain text) and a built-in id all refused / delete / empty-state hint; the dialog was looked at in a real window. Note: `SharePackage.validate_resource_text()` prints an engine "Unexpected NUL character" message on every call (it builds `String.chr(0)` for its binary check) - harmless noise, pre-existing. **Embedded recipes (phase 5, step 5):** a mission carries the recipes of the user-defined macros applied in it, so a shared mission regenerates anywhere. `MissionData.macro_templates: Array[MacroTemplate]` (one stored copy per distinct recipe, keyed by `MacroTemplate.content_key()` = hash of `MacroEngine.dump()`), `AppliedMacro.template_key` + `macro_version` (empty / 0 for built-in macros, which need no recipe). `MacroEngine._build()` embeds for a `UserMacro` (`embed()`), `reapply()` / `remove()` call `prune_templates()` (unused recipes dropped). `MacroEngine.macro_for(mission, applied)` is THE lookup now (stored recipe first, else the catalog - so old records and built-ins keep working); used by the outline tooltip / marker (`titles(records, mission)`), the properties panel, the context menu, `problem(applied, mission)` and the Problems check (no "unknown macro" warning when the recipe is stored). A record regenerates from ITS recipe (reproducible; another author's macro with the same id cannot change it). When the author's library holds a different version of the same id, `MacroEngine.library_update_for()` makes `MacroDialog` show a "Use my current version of this macro (vN; this prop was made with vM)" checkbox (regenerating with it embeds the new recipe); when the library does not have the macro at all the dialog shows "Add to my macros" (saves the stored recipe to `user://macros/`). Packages accept the stored recipes (checked with `SharePackage.build_mission` + `read`); `TextWalker` skips `MacroTemplate` / `AppliedMacro` so recipe texts are not offered for translation (the texts a macro GENERATED are ordinary data and are). Headless-checked: one stored copy for two records and none for a built-in, the macro deleted from the library still resolves / titles / regenerates and the validator does not warn, save / load, package accepted, translation walker clean, library update offered and applied (old recipe pruned only when nobody uses it), "Add to my macros", old records fall back to the catalog; the dialog changes were not seen on screen. **Tutorial 4, "Your own macro: capture, reuse, manage"** (`data/tutorials/own_macro.json`, 15 steps, start = `finished_macros.tres`, peek = `finished_own_macro.tres`): the author builds a well by hand (a prop named `old_well`, an INT variable `old_well_uses`, the action "Drink from the well" offered while `old_well_uses < 3`, with a message and a Math +1), saves it with "Save as macro…" as `Limited well` (id `user.limited_well`, applies to ANY prop, owned variable, inputs "Uses allowed" and "Message"), adds a hint in Mission > Macros…, then applies it to a `pot` named `cauldron` with 2 uses and another message and verifies the result (`cauldron_uses`, action id `drink_2`), followed by explanation steps on updating props after the macro changes ("Use my current version"), recipes stored in missions, export / import, and the Problems check. Checks in `TutorialChecks` (`old_well`, `well_variable`, `well_action`, `well_effects`, `well_macro` = saved macro applies to any prop with 2+ inputs, `well_hint`, `cauldron`, `cauldron_macro`, `cauldron_variable`; constants `WELL_NAME` / `CAULDRON_NAME` / `WELL_VARIABLE` / `WELL_MACRO_ID`), assists in `TutorialAssists` (`place_well`, `add_well_variable`, `add_well_action`, `add_well_effects`, `save_well_macro` (uses `MacroCapture`), `set_well_hint`, `place_cauldron`, `apply_cauldron_macro`; props go on free squares of the shown stage). NOTE: "Do it for me" on the capture and hint steps writes `user://macros/user.limited_well.tres` (a real user macro, replaced with a version bump when it already exists; delete it in Mission > Macros…). Headless-checked: every assist makes its check true (and false before), the Problems check is clean, and on a real `MissionRuntime` the cauldron can be used exactly twice and the well three times with separate counters; the tutorial panel itself was not seen with a real mouse session.

**Still to build**: standalone sharing of macros (community / packages as their own type), AI hints for user macros, capture for other target kinds, a cleanup of recipes orphaned by deleting a prop (they are pruned the next time a macro is applied / removed).

**`LOOT` (new 2026-10-22)** - a ninth `Effect.Type` for chests, bookshelves, tables, trees...: it adds items to the party's inventory.
Fields on `Effect`: `loot_materials` (LootMaterials key -> count, **gold under `LootMaterials.GOLD`**), `loot_cards` (weapon / B-C part / rune / armor
ids), `loot_recipes` (RecipeData ids), `loot_title` (popup heading and quest log entry, blank = "Loot"), `loot_text` (custom line above the list) and
`loot_show_popup`. `MissionRuntime._apply_loot()` / `add_loot()` put everything into `collected_loot` (the same dictionary a defeated monster's loot
goes to; cards and recipes under the keys `"card:<id>"` / `"recipe:<id>"`, count 1) and, when the popup is on, show it with the existing
`PlayerDialog.ask_ok` - "Loot for the party: ..." like the monster-defeat dialog. A won campaign mission hands it over like any loot:
`CampaignState._take_loot()` pays gold, adds materials, makes the party own the cards (`_add_card()`) and learn the recipes, and lists them
as `summary["items"]` in the result popup.
**One common loot editor, `LootDialog`** (`scripts/LootDialog.gd`, was MaterialsDialog): picture tiles for the 17 materials, optionally a Gold counter
(`with_gold`, stored under `LootMaterials.GOLD`) and card / recipe lists with pickers (`lists = {"cards": Array[String], "recipes": Array[String]}`, edited
in place; the pickers need the user's own game export). Used in ALL loot places: the Loot effect (a "Loot…" button on the effect row opens a small window
with title, text, popup tick and the dialog button; `EffectEditor._open_loot_editor()`), a chapter's and a side quest's "Loot (when won)" row
(`CampaignEditor._reward_loot_row()`: XP spin + a summary and Edit button; `reward_gold` is edited inside the dialog, new `reward_cards` /
`reward_recipes` fields, handed out by `CampaignState` through `_take_loot()`, merged by `CampaignCombine`), and a monster's drops (the template editor's
loot entry button; `LootItem` gained `cards` and `recipes`; a material counted N times is listed N times). An offer's COST still uses the dialog
materials-only (no gold, no items). `MissionRuntime.loot_materials()` / `loot_text()` include cards and recipes, and the Salvager Haft multiplier skips them.
A plain mission only shows the loot (the campaign applies it when the mission is won). Headless-checked (effect -> collected loot -> campaign state,
monster loot text, editors build); the popup and dialogs were not seen on screen.

**Random recipes in the Loot effect (2026-11-15)**: `Effect.random_recipe_count` (a `LevelFormula` count, BLANK = none, max 10; `MissionRuntime.random_recipe_count()`), `random_recipe_tier_weights` (default 50/30/15/4/1, index 0 = tier 1 like `CampaignPlace.tier_weights`; tier 0 story-only recipes are never drawn), `random_recipe_min_price` / `random_recipe_max_price` (0 = no limit), `random_recipe_kind` (`Effect.RecipeKind` ALL / WEAPON (A parts + runes) / WEAPON_PART (B, C) / ARMOR / CONSUMABLE / TRINKET - Trinket added beyond the four asked for so trinkets are not only reachable through All), `random_recipe_fit` (`Effect.RecipeFit` OFF / MILD (x1.5) / STRONG (x2) ) and `random_recipe_gold_fallback`. `MissionRuntime._apply_loot()` calls `draw_loot_recipes()` -> `CampaignState.draw_random_recipes(effect, count, exclude, roster)`: pool = recipes passing the tier / price / kind filters that the party does not own and that still have something to make (`recipe_target_open()`), minus recipes already in this mission's `collected_loot` (or fixed in the effect); each draw is weighted by tier weight shared by the recipes of that tier (like a shop), times a fit factor (upgrade of an owned card, the weapon type is one of the party's heroes' - `party_roster`, empty = all six -, share of the ingredients the party holds), drawn without repeats. The gold fallback for missing draws is half the average price of what the filters would allow (owned or not). The result goes into the loot as ordinary `recipe:<id>` keys, so the popup, quest log and the campaign's pay-out on a win are the existing ones; `CampaignState._take_loot()` now gives a DIRECT entry (base armor / trinket) as the card itself like the shop does. `MissionPlayer` hands the live campaign save (`recipe_state`) and the party to the runtime; outside a campaign the draw runs against an empty inventory (no upgrades, so Weapon gives only gold). **Note**: the game's weapon (A part) recipes are ALL upgrades, so Weapon only draws once the party owns weapon cards (the starting set does). The draw is not seeded - reloading a save re-rolls (decided: not worth the complexity). Editor: "Random recipes" block in the Loot window (`EffectEditor._add_random_recipe_section()`). Headless-checked against the real recipe export (every kind, price cap, empty tier fallback, runtime with a formula and no repeats between two chests, broken formula = 0, direct armor paid as a card); the Loot window block was not seen on screen, and the macros' "is the loot empty" checks do not count random recipes.

**`SHOW_OBJECT` (new 2026-10-25)** - a tenth `Effect.Type` (appended): makes a placed prop or floor/underlay tile that starts invisible (its `visible` flag off in the outline panel, so the Player never paints it) appear - the single-piece counterpart of `SHOW_STAGE` (no setup dialog, no group). Reuses `target_object_id` and the object picker of Remove/Move Object (`EffectEditor`: "Show Object"). Same queue split as the others: `MissionRuntime.apply_effect()` appends to `_pending_object_shows` (`drain_pending_object_shows()`), `MissionPlayer._show_objects()` (drained at the same two call sites) sets `node.visible = true`, logs a `"show"` entry in `MissionRuntime.world_log` (`MissionProgress.show_entry()`; a debug snapshot sets it visible again before painting) and calls `repaint_visible_entries()` once. A piece inside a hidden GROUP stays hidden (the group's own flag wins - use Show Stage for that). **`HIDE_OBJECT`** (eleventh type, same day) is the counterpart (`_pending_object_hides`, `_set_objects_visible(ids, visible)`, `"hide"` world-log entries). **"Self" target**: `Effect.SELF_ID` ("@self") is the first entry of the object picker of Remove/Move/Show/Hide Object, offered only in prop actions (`EffectEditor.allow_self`, set by `PropActionsDialog`); `MissionRuntime.fire_prop_action(action, hero, owner)` remembers the owning prop in `_self_object_id` while the action's effects run (nested Test branches included) and `_resolve_object_target()` turns "Self" into its id; outside a prop action it is ignored with a warning. Headless-checked (queue, repaint, snapshot restore, Self resolving with and without an owner, the picker's first entry); not played in a real mission.

**Bigger text boxes with AI help (2026-10-25)**: a prop action's **Description** (`PropActionsDialog`) and the **Show Message** text (`EffectEditor`) are no longer one-line fields but roomy wrapping `TextEdit`s (420x110 / 480x130) built by `ProseEdit.build()` (`scripts/ProseEdit.gd`): spell check and `[Character]` colours from the mission's characters (`NarrationHighlight`), the optional AI help (`AiAssist`, with a context sentence saying what the text is) and dictation (`SpeechDictation`), like the campaign story boxes. Enter makes a new line; the text is committed (one undo step, label-melded) 0.5 s after typing stops - so also after an AI or dictation edit - and at once when the box loses focus. Objective descriptions (the main one and the optional objective's, `ObjectivesDialog`) use it too (280x120 / 320x110). The Loot effect's "Text shown above the list" (`EffectEditor._open_loot_editor()`, 2026-11-02) is a `ProseEdit` as well (AI help, dictation, spell check; compile-checked only). **Removing a connection in the objectives graph** (2026-10-25): right-click it (`ObjectivesDialog._on_graph_gui_input()`, `GraphEdit.get_closest_connection_at_point()`, same path as dragging it off its end dot, so the root invariant still holds); a short hint next to "Add Node" says so. **Full-screen editors (2026-10-25)**: the Objectives, Actions and Triggers editors now cover the whole game window like the story window (`FullScreenWindow.show()`: borderless so they cannot be dragged, unresizable, follows the game window; each has its own Close button - `ObjectivesDialog` in its toolbar and it still saves the node positions, the other two in a `FullScreenWindow.header()` row). The objectives properties column is 480 wide. **Undo inside them**: Ctrl/Cmd+Z / +Shift+Z work while one is open (`FullScreenWindow.handle_undo_key()` from the window's `_unhandled_key_input()` - the Creator's own shortcut never sees keys that go to another window; a focused text box keeps its own text undo). An undo/redo swaps the whole mission for a copy, so each editor listens to `layered_map.mission_objects_changed` and re-binds to the new mission when it changed (`_on_mission_maybe_replaced()`: same objective / prop selected by id, graph node positions kept, nested editors closed via `EffectEditor.hide_nested()`; the Actions editor closes when its prop no longer exists). Checked in a real 1152x648 window with a screenshot (objectives); the other two only headless. Headless-checked (commit after the delay, commit on focus loss, both dialogs); not seen on screen.

**Consumables (new 2026-10-22)** - potions, grenades... (48 in the game's export: 24 base + their "+" version). Their effect is resolved at the table;
the app only tracks who has how many. `ConsumableData` (static, reads the user's own export through `ItemData.consumable_entries()` / `text_for()`):
id, name, "+" flag, card text, picture. A potion and its "+" are two ids (`CSM_X` / `CSM_X_PLUS`) with their own recipe each.
- **Recipes**: `RecipeData` now also loads the 32 potion recipes (`recipe["consumable"] = true`, `card` = the potion id, `upgrade` = false: a "+" recipe makes
  the "+" potion by itself, it needs no base recipe). They appear in the recipe shops' rotating stock, in a shop's hand-listed recipes, and as loot
  (`loot_recipes` / `LootItem.recipes`); `RecipeData.card_kind()` = "consumable". `forgeable_recipes()` / the smithy skip them.
- **Owning**: `CampaignState.consumables` (id -> count, `consumable_count()` / `add_consumable()`). **Crafted consumables are never used up** - they are
  available again every mission (user's rule), so nothing deducts them.
- **Alchemist**: `CampaignPlace.Kind.ALCHEMIST` (editor: "Alchemist (brew potions from recipes)"), same mechanics as the smithy but for potion recipes:
  `CampaignPlayer._build_alchemist_panel()` lists the owned potion recipes with "You carry N." and a Brew button (`CampaignState.brewable_recipes()` /
  `can_brew()` / `brew()`: pays the materials, +1). Not recipes shown at the smithy.
- **Inventory**: the Consumables tab shows a tile with a count per potion (tooltip = card text).
- **Embark**: an "Armor…" shortcut (read-only list of the owned armor with its rules as tooltip, `EmbarkDialog.owned_armors`) and a "Consumables…" shortcut on both embark pages (campaign only) opens a read-only list with the limit; `Campaign.consumables_per_player`
  (3, editable on the editor's General tab) is shown as "each player may take N (N x players)" - **displayed, not enforced** (the table keeps its play area).
  The potions themselves are not picked at embark.
- **Found in a mission, usable in that mission only**: `Effect.loot_usable` / `LootItem.usable` (consumable ids, repeats counted). They are NOT added to
  the inventory or `collected_loot`; the Loot popup / defeat popup says "Usable in this mission: ... Put it in your play area to use it. It is not added
  to the inventory and is gone when the mission ends." (`ConsumableData.usable_notice()`; `MissionRuntime.loot_collected` got a third `usable_text`
  argument, and the quest log records it). The "Usable in this mission only" list exists in `LootDialog` only for the MISSION editor's places (the Loot
  effect and monster drops) - the campaign editor's chapter / side quest rewards do not offer it. Not built: consumables as chapter rewards / shop offers,
  starting consumables, hero limits (`LimitedHeroesId`) and "Unique" shown/enforced.
Headless-checked (data, potion recipes, brewing, inventory tab, usable loot -> nothing in the inventory, embark list, editors build); screens not seen.

**Trinkets (new 2026-10-22; effects built for 7 of the 20, see the end of this paragraph)** - 20 trinket cards, each with a "+" side (`TrinketData`, reads the user's export: id `TRINKET10_ID`, name, rule text,
"+" text, price 200, XP, act, picture). Handled like armor: **owned** (`CampaignState.owned_trinkets`, base ids; the "+" side is in `upgraded_cards`;
`Campaign.starting_trinkets` + a "Trinkets" section in the Starting equipment dialog), **bought / upgraded** through `RecipeData` (the base trinkets have no recipe,
so each is a direct entry `BUY_TRINKETnn_ID` at 200 gold in the rotating recipe shop; the 19 "+" upgrade recipes are forged at the smithy and flip `upgraded_cards`;
the Bolt of Blood+ recipe is skipped because the export has no material names for it - **any recipe with an unresolved ingredient is now skipped**, the weapon
recipe count stayed 308), **authored offers** (`CampaignOffer.trinket`), **loot** (trinket ids are cards in `LootDialog.card_choices()`; `CampaignState._add_card()`
handles them), and shown in the **Inventory's new "Trinkets" tab** (tile, "+" badge, rule text as tooltip). **Equipped at embark**: the loadout page has a "Trinket"
picker per hero (ONE slot per hero; a trinket is one physical card, so while one hero wears it, it is greyed out for the others, like runes; a campaign offers the
owned trinkets and shows the "+" read-only, a plain mission offers all 20 with an editable "+"). `EmbarkDialog.chosen_trinkets` (hero slot -> `{"id", "upgraded"}`) ->
`MissionPlayer.player_trinkets` -> `MissionRuntime.hero_trinkets`, saved in `SaveGame.player_trinkets` and the debug session's remembered party. **Nothing applies a trinket's
effect yet** (the app only knows who wears what); the effects are mostly attack modifiers (+damage, damage types, statuses, reveal weakness, a kill chain),
economy hooks (gold / loot / a consumable at quest start) and table text - to be done trinket by trinket later. Headless-checked (data, recipes, buy + forge, inventory
tab, embark pickers incl. the one-hero-per-trinket rule); screens not seen.
**Trinket effects (first group, 2026-10-22)** - `data/trinket_effects.json` (same format as `weapon_part_effects.json`: `effects` / `upgraded_effects` per base id).
`PartEffectRunner.plan()` first applies the attacking hero's trinket (`MissionRuntime.hero_trinkets[slot]`) as a pseudo part that always triggers (`_apply_trinket()`),
then the weapon parts; a line "Trinket X: ..." appears in the outcome only when something happened. New effect kinds `bonus_flat`, `bonus_roll`, `random_damage_type`,
`chance_bonus` and new conditions (`to`): `damaged` (hitpoints < max), `most_health` (strictly more hitpoints than every other live enemy), `quest_attacks_below` (the hero's
attacks so far this mission, `hero_attacks_made`), `first_attack_round` (new `MissionRuntime.hero_attacks_round`, cleared at the end of the monster phase, saved). Built:
Bloodthirsty Bracers (+3 / +5 damage on a damaged target), War Rune (weapon damage +1 / +2 on the enemy with the most health), Stormbound Pendant (1-7 / 1-9 extra damage
on a target not attacked this round; ONLY the wearer's attacks), Cracked Mirror (a random status on a target not yet attacked; "+" also Lumos and weapon damage +1),
Rusted Nail (a random damage type + reveal a hidden weakness; "+" weapon damage +1), Shadow Bracers (+7 / +10 damage and Dazed on the first 3 / 4 attacks of the
mission), Mana Weave (weapon part chances +5 points on the hero's first attack of a round; "+" Aquos and weapon damage +1). **Fortunos** (luck) is now a
`Vulnerability.Kind` (appended, generated placeholder icon `damage_fortunos.png` mapped to `Icons_Fortunos`); weapons never have it, trinkets can. Not built yet: Horn of Courage, Ironbound Rune, Mage-Sight Goggles, Fae Crystal, Wanderer's Stone, Undying Skull (group B, to be defined with the user: the "benefit" of Fae Crystal / Horn of Courage / Wanderer's Stone is undefined, Undying Skull's unique recipe = an expensive recipe for a weapon the wearer uses, an "interaction" = dragging a hero arrow onto a map object). **Group A (2026-10-22)**: Bolt of Blood (`kill_chain` post effect in `PartEffectRunner.finish()`: when the wearer's attack defeats the target, a random other enemy takes direct damage = 10% of the dead one's `max_hitpoints`, min 1; "+" also Vigos and weapon damage +1), Prescient Charm (`MissionRuntime.register_monster()`: every enemy that spawns is Exposed, and Enfeebled on "+", unless immune; "+" also gives the wearer's attacks Fortunos and weapon damage +1), Heart Thorn Root (global while ANY hero wears it: Enfeebled enemies lose 10 more percentage points of damage via `RuntimeMonster.enfeeble_extra_percent`, runtime only; "+": afflicted enemies take 2 more in `apply_affliction()`), Dead Man's Compass (global: a defeated enemy that drops no crafting materials gives 5 gold, "+" 20% chance of 25, noted in the loot text), Lucky Charm (`MissionRuntime._run_test()`: after the wearer enters the successes of a Test, 0-2 (0-3 on "+") are added and a popup says so when >0), Brew Basket (`MissionPlayer._brew_basket_boons()` at the start of a FRESH mission, skipped by a debug fast start: the wearer gets a random base consumable as a mission-only item; "+" also 2 random common materials into `collected_loot`). Helpers `MissionRuntime.trinket_wearers(id)` / `trinket_level(id)` (0 nobody, 1 basic, 2 "+"). Headless-checked (numbers, wearer-only, kill chain, spawn conditions, loot); the popups were not seen. **Injuries** (asked by the user): the game data holds only the 10 injury card NAMES (INJURY_1..10: Cautious, Slowed, Tired, Frustrated, Frantic, Hesitant, Hardened Skin, Heavy Heart, Heavy Hands, Cauterization) and the rules text (a wound gives a minor injury, a second wound flips it to major, a major injury + wound loses the game, injury cards are returned after the quest); the effect of each card is not in the text tables (probably only on the card pictures). **Tarnished Brooch (built 2026-10-22)**: the monster that goes with it is defined IN THE CAMPAIGN (`Campaign.brooch_monster`, a `MonsterTemplate`; General tab: a
monster type picker + Properties…; no monster = the Brooch is out of the game: `CampaignState.brooch_enabled` (set by `bind_campaign()`) removes it from the recipe shops
(direct buy; the "+" upgrade recipe is NEVER sold or forged), `EmbarkDialog.excluded_trinkets` removes it from the embark pickers (also in plain missions), and
`Campaign.brooch_problems()` warns in the Problems list when it is given out anyway or the monster has no base template). It spawns together with the FIRST monsters of the
mission (`MissionPlayer._spawn_brooch_monster()`, called from `_run_monster_spawn()`: registered like the others, announced in the "Monsters appear" popup, placed on a free
spawn tile or "next to the others") when a hero wears the basic (not "+") Brooch - **once per mission** (`MissionRuntime.brooch_spawned`, saved) **and once per chapter**
(`CampaignState.brooch_spawned_chapters`, saved at once: retrying a lost mission does not spawn it again, no endless tries). Only a killing attack by the wearer counts
(`RuntimeMonster.brooch_target` / `brooch_wearer`, `MissionRuntime.brooch_defeated`): `MissionPlayer._on_brooch_defeated()` adds 1 to `CampaignState.trinket_counters` and
saves the campaign state IMMEDIATELY (a lost or abandoned mission still counts), shows "n of 3", and at 3 puts the Brooch in `upgraded_cards` ("+" from the next mission).
The "+" itself is a player action (nothing built). Headless-checked each effect (numbers, conditions, per-round reset).

**Tracking monster deaths for mission objectives (2026-10-31)** - `MonsterTemplate.defeat_effects: Array[Effect]` (a "When defeated…" button in `MonsterPropertiesDialog`, list editor `EffectEditor._open_defeat_editor()`): copied onto `RuntimeMonster.defeat_effects` (duplicated at spawn, saved in `to_dict`). When a monster is defeated, `MissionPlayer._on_monster_defeated()` - after the "Defeated" dialog - applies them, fires the event `"monster_defeated"` (so triggers can watch it and the objectives are re-checked), drains the queues (`_on_objectives_progressed()`) and ends the game if an objective was reached. A "defeat the captain" objective = a BOOL variable set by the captain's defeat effect and used in the objective's conditions; "defeat 5 bandits" = Math kills + 1 on each bandit's effects. Nested spawns inside defeat effects are included in the monster-template sync (`MissionData._collect_monster_templates()`). Headless-checked (defeat effect -> variable -> WIN objective, save round trip, the editor button); not played in a Player. Not built: an automatic per-type/total kill counter, a trigger event picker entry for "monster_defeated" (a trigger can only be given it by id today).

**Monster Escapes (2026-11-25)** - `Effect.Type.MONSTER_ESCAPES` (appended), offered only in a monster's "When defeated…" list (`EffectEditor._defeat_list`, `is_same()` on the list): when the monster is brought down and the effect's own Conditions hold, it escapes with `Effect.escape_chance` % (1-100, default 100). `MissionRuntime.release_monster()` decides it (`escape_effect_for()`) and sets `RuntimeMonster.escaped` / `escape` (runtime only): no loot (`_collect_loot` skipped; Salvager Haft says "escaped, no loot", Bolt of Blood does not chain), not a kill for feats, the Tarnished Brooch or the Undying Skull, results carry `"escaped"` (attack, `damage_monster`, affliction). `MissionPlayer._monster_escaped()` shows "X escapes! Remove it from the board - it takes its loot with it." (logged "Escaped"), runs ONLY the escape's `pass_effects` ("When it escapes…" button = the branch window in escape mode; the other defeat effects and the defeat text are skipped), fires the new built-in event `monster_escaped` ("A monster escapes" in the Triggers editor) and re-checks the objectives. The combat outcome says "Escaped!". As an effect on its own it does nothing. Headless-checked (escape, no loot, escape effects, a failed condition = normal defeat with loot, 203/400 at 50%, editor offer only in the defeat list, branch window); not played in a mission.

**Variables in objective texts (2026-10-31)** - `MissionObjective.description_variables` (ordered names, a "Variables…" button under the description in the Objectives editor, the same list editor as the Show Message one: `EffectEditor.open_variable_list(list, what, title)`) replace `$1`, `$2`... in the description with the variables' current values ("$1 bandits remaining"): `MissionRuntime.objective_text()` (uses `_format_message()`; a description with no variables is shown as written) is used by `get_current_objective_descriptions()` (the label, the quest log's current objectives) and the game over text. The label is refreshed after every checkpoint / prop action / monster defeat; the quest log gets a new "Objective" entry when the objective changes, not each time its counter does (it compares `get_current_objective_descriptions(true)`, the raw texts). Headless-checked (3 -> 2 remaining, a plain "$5" left alone); the dialog button not seen on screen. Optional objectives show their text now (next paragraph).

**Editing a monster spawn / LOS blocker after drawing it (2026-10-31)** - three ways in: (1) click one of its tiles in the 3D view in Select mode (`CreatorController.select_at_cursor()` -> `_overlay_entity_at()`; a prop on the square wins, the spawn/blocker wins over the floor tile beneath it, Ctrl+click skips this) - the outline selects it and it becomes the active one; (2) the selected spawn's / blocker's properties have a "Draw / erase tiles" toggle (`CreatorPropertiesPanel._paint_toggle()`: makes it active, then switches the paint mode - no Palette tab needed); (3) the Palette's Misc tab has the same toggles under the spawn / blocker dropdowns (picking the already-active entry in a dropdown does nothing, so it needed a button). While painting, clicking a tile adds it, clicking one of its own tiles removes it; the properties list also has × per tile. **G** toggles the reference grid (`set_grid_overlay()`, View > Grid). **Spawn conditions**: `MonsterTemplate.conditions` (implicit AND, "Spawns only if…" button in the monster properties) - a monster that does not qualify when the spawn effect fires is left out and the others take the tiles in order (`MissionRuntime.apply_effect()`); e.g. `player_count >= 4` for an extra monster, or two versions of a monster with different levels and opposite conditions. Headless-checked (players 2 -> levels [1, 3], 5 -> [1, 4]; the select + toggle chain); not seen on screen.

**Monster registry (new 2026-09-19)** - every monster a SPAWN_MONSTERS effect
spawns is registered in `MissionRuntime.monsters` (`Array[RuntimeMonster]`:
`id`, `folder`, `chip`; runtime-only state, never saved; position is
deliberately NOT tracked - the original game doesn't track monster movement
either, can be added later) via `register_monster(folder)`, called at the
start of `MissionPlayer._run_monster_spawn()` so the "take from the box"
dialog can say which chip goes on which figure ("Wolf - Yellow chip").
`MonsterChip` (never instantiated) is the four-colour enum
(yellow/green/orange/purple) + RGB values; the physical chip pool is
`ComponentInventory.COLOR_INDICATOR_COUNTS` (4 each). **Colour rule**: a
random colour, never shared by two live monsters of the SAME type (so at
most 4 of one type alive), and never more live monsters on one colour than
chips exist. If none is valid the monster is NOT registered/placed and the
dialog says "No colour chip left for: ...". `release_monster(id)` frees a
chip (nothing calls it yet - no damage/death). `monsters_changed` makes the
M monster view rebuild.

**Typed/voice commands (new 2026-09-20, branch `experiment/voice-commands`)** -
step one of voice control ("hey DM, attack green bandit"): everything except
the audio. `VoiceCommandParser` (static, pure text -> data, headless-testable)
strips an optional wake phrase ("hey DM" and common mishearings), an optional
"hero N" (digit or spoken number incl. homophones like "to"), the verb
(attack/hit/strike/fight/kill/stab/slash, plurals and small slips ok), then
reads a chip colour and monster name words, matching them against the LIVE
monsters (`MissionRuntime.monsters`) with light fuzzy matching (edit distance
1-2 for words of 4+ letters) - closed vocabulary, since speech recognition
mishears. Returns `{error, verb, hero_slot (-1 = unspoken), monsters}`.
`PlayerCommandRunner` (built by `MissionPlayer`) runs it: error -> `ask_ok`;
several matching monsters -> "Which monster?"; no hero spoken -> the only
hero or "Who attacks?"; then straight to `PlayerInteractionController.attack(slot,
monster)` - **no yes/no confirmation** (removed 2026-09-21: voice control exists
to avoid mouse clutter; a first version confirmed every command) - the same public call a portrait drag ends in (extracted from the
old `_attack_monster`). Ignored while a dialog is open. `CommandInput` (a
`LineEdit`, bottom-left of the Player) is the text stand-in for the mic; a
later mic/STT step only has to feed it text. Resolves from the registry, so
it works from the world view too. **Unverified in-editor** (parser tested
headlessly).

**Voice setup from user data (new 2026-09-21)** - voice is deliberately NOT in
releases (addon + models are ~1 GB and gitignored). `VoiceInstaller` (Node)
downloads, on the player's click of "Set up voice control (about 265 MB)" in the
Player, the speech engine (Godot Whisper v2.0.3 release zip from GitHub; only
`godot_whisper.gdextension` + this platform's single-precision library are
extracted) and the models (Whisper small.en q5_1 + Silero VAD, from Hugging
Face, SHA-256 pinned, via `.part` files) into `user://whisper/`, then loads the
extension at runtime with `GDExtensionManager.load_extension()` (no restart).
Nothing is redistributed by us (upstream sources, both MIT). `VoiceListener.
start()` now: needs `audio/driver/enable_input`, then the native `SpeechToText`
class (res://addons copy OR `VoiceInstaller.load_extension()`), then models from
`MODEL_DIRS` (user data first, then res://addons); if missing it shows the setup
button and returns false. New `voice_ready(bool)` signal drives
`dialog.voice_hints_enabled` (re-fired after setup). **Hands-free is our own
code now (2026-09-21)**, no longer the addon's streaming `CaptureStreamToText`
GDScript (not part of the user-data install): `VoiceListener._hands_free_step()`
watches the mic level (`LOUD_PEAK`), cuts an utterance (0.3 s pre-roll, ends
after `HANDS_FREE_SILENCE_SEC` = 0.8 s of quiet, max `PTT_MAX_SEC`), sends it
through the same `_send_recording()`/worker-thread path as push to talk, and the
result goes through the wake-phrase logic (`_on_hands_free_sentence()`). Both
modes therefore need only the native `SpeechToText` class. The rolling-window
partial results and VAD-based commit of the addon are gone (energy threshold
only - a noisy room may need a higher `LOUD_PEAK`); an utterance that starts
while the previous one is still being transcribed is skipped.

**"Hey DM" no longer needed to answer an open dialog (2026-09-23)** - saying
it before every reply ("yes", "three", a weapon name) was reported as
annoying, and there's no real ambiguity to guard against while a modal
`PlayerDialog` is up (see **Voice context** below - the table is already
expected to answer it, that's what "modal" means). `VoiceListener.
dialog_open_provider` (new, set by `MissionPlayer` to `func(): return dialog.
visible` - the exact same `dialog.visible` check `PlayerCommandRunner.run()`
already uses to route speech to `try_voice_answer()` instead of the command
parser) is consulted by `_on_hands_free_sentence()`: while it's true, the
wake-phrase gate is skipped entirely - any transcribed sentence goes straight
through as a command/answer, no "hey DM" prefix and no reliance on the 8 s
window. A bare "hey DM" said while a dialog happens to be open is no longer
treated as opening a command window either (would be pointless - the very
next sentence already goes through unconditionally) - it just falls through
as ordinary (harmless, no-match) dialog-answer text. Outside a dialog,
behavior is unchanged - an unprompted command still needs the wake phrase,
same ambiguity-avoidance reasoning as before. Push to talk was never gated
behind a wake word at all (holding the key is already unambiguous consent),
so this only changes hands-free. **Hands-free was tried with a real mic and works (confirmed by the user).** Windows/Linux only (macOS framework
not handled). Tested: full install against a local HTTP server (checksums,
extraction, runtime load). **Not verified in an exported build**, nor against the
real GitHub/Hugging Face URLs (the pinned addon zip has no checksum; its entry
layout is matched by name, not path).

**Voice split into a settings dialog + a minimal status line (new
2026-09-23)** - `VoiceListener` used to build its own device picker/mode
checkbox/download button right on its status Label; per direct request
("put a dialog behind [the Options menu item]... move all the voice stuff
there except for the micro and what it heard text box") that configuration
UI moved to a new `VoiceSettingsDialog.gd`, opened from `PlayerHud`'s Gear
menu "Options" (now real, not a mock - see that script's own entry below).
`VoiceListener` itself lost `_build_controls()`/`_offer_setup()`/
`_run_setup()`/`_device_picker`/`_mode_check`/`_setup_button` entirely and
gained a small public surface the dialog drives instead:
`is_available()` (engine + a model confirmed present - re-checked fresh
each call, cheap, no caching needed beyond the `_available` field it also
updates for `set_enabled()`'s own guard), `is_enabled()` (actively
listening right now - distinct from "available": the checkbox can be
unchecked even with models present, "even with the models downloaded you
want to be able to turn if off"), `set_enabled(bool)` (the checkbox's
actual driver - turning off `_finish_thread()`s, frees `_stt`, stops
`_mic_player`, hides the label, and clears `_status`/`_level_text` **and
calls `_refresh_text()`** - a real bug caught by a headless test: clearing
those two fields alone doesn't touch the Label's own `.text`, which is
only ever written by `_refresh_text()`/`_set_status()`, so the old status
stayed visibly displayed even though the label was theoretically "cleared"
- turning on lazily `_setup_microphone()`s once then just `_mic_player.
play()`s again on later re-enables), `set_push_to_talk(bool)`/
`set_input_device(String)` (restart the engine/mic only if currently
enabled). `start()` (still MissionPlayer's one bootstrap call) is now just
`set_enabled(is_available())` - voice still defaults to ON when set up,
exactly as before, but a `VoiceSettingsDialog`-driven `false` genuinely
means off, not "hidden but still capturing." `voice_ready` now fires from
`set_enabled()` itself (whenever `_enabled` actually changes), so
`dialog.voice_hints_enabled` - and by extension every voice caption
`PlayerDialog` shows - already goes false the moment voice is disabled,
with zero new plumbing needed for "hide all voice captions we added."
Verified headlessly, and unusually for this session actually against the
REAL installed engine+model (already present in this dev environment from
earlier testing, not simulated) - `is_available()` legitimately true,
`set_enabled(true)`/`(false)`/`(true)` again all behaved correctly
end-to-end including the real Whisper model loading, and `VoiceSettingsDialog.
_refresh()` correctly showed the Enable checkbox checked+enabled once
available.

**`VoiceSettingsDialog.gd`** (new 2026-09-23, `class_name VoiceSettingsDialog
extends Control`) - the new home for CONFIGURING voice (see `VoiceListener`'s
own entry above for the split): an Enable checkbox (`_on_enabled_toggled()` ->
`voice_listener.set_enabled()` - unchecked and DISABLED, not just unchecked,
whenever `is_available()` is false, matching "If the models are not present
this box is checked off and read only" exactly), an input-device
`OptionButton` (built fresh in `_refresh()`, same `AudioServer.
get_input_device_list()` the old `_build_controls()` used), a push-to-talk/
hands-free mode `CheckBox`, and the "Set up voice control" download button
(moved here verbatim in spirit from `VoiceListener`'s old `_offer_setup()`/
`_run_setup()` - runs `VoiceInstaller`, shows its progress in a status
`Label`, and calls `voice_listener.start()` again on success so availability
and the Enable checkbox both refresh). Built entirely in code, same modal
scrim pattern as `PlayerDialog`/`EmbarkDialog` (see those scripts' own class
docs), added as a plain child by `MissionPlayer._ready()` and opened via
`open()` (not `await`-based like `PlayerDialog`'s `ask_*()` methods - nothing
needs to block on a settings dialog closing, it's fire-and-forget). Every
control's state is rebuilt fresh in `_refresh()` on every `open()` call, not
cached, so a device plugged in or a download finished between opens is
always reflected. **Not visually confirmed in-editor.**

**Player options persist (new 2026-09-25)** - nothing was stored before; every
voice setting reset to its default on each Player load. New `PlayerSettings`
autoload (`autoload/PlayerSettings.gd`, ConfigFile at
`user://configuration/player-settings.cfg`, section `voice`: `voice_enabled`,
`push_to_talk`, `show_voice_hints`, `input_device`; same pattern as
`CreatorSettings`). `VoiceSettingsDialog` saves immediately on every change
and refreshes its widgets with `set_pressed_no_signal()` so merely opening it
(e.g. with no engine installed) can't overwrite the saved values.
`VoiceListener.start()` honours saved `voice_enabled`, `_ready()` loads
`push_to_talk`, `_setup_microphone()` applies the saved input device if still
present; a finished voice install sets `voice_enabled = true`. Compile-checked
only.

**Original interaction arrow (2026-11-04)**: the drag arrow from a hero portrait (`PlayerInteractionController`) is built from the game's own pieces and settings (read from the game's bundles: the `Targeting Arc` prefab = a Unity `LineRenderer` driven by `ArcRenderer`, NumSamples 20, texture mode STRETCH, material `Custom/TargetingArc` with `_MainTex` tiling x 3, `_AnimSpeed` 8 (the shader code is compiled, its scroll formula unknown), `_Color` yellow, width curve 0.79 -> 0.5 at 75% -> 0 at the end, plus a separate `TargetingArrow` head with `Arrow_Tip`). Ours: a ribbon `MeshInstance2D` (`_set_strip()`, a triangle strip along the curve) textured with `TargetingArcBody` (the whole picture, `ARROW_REPEATS` = 3 repeats stretched over the whole strip like the game, so a longer strip means longer arrows; a mipmapped copy so it does not shimmer; it slides because `_process()` shifts the strip's texture coordinates every frame (`ARROW_SLIDE_SPEED` 0.25 repeats/s) and the mesh is rebuilt - **no shader: a canvas shader that scrolled the UVs with `TIME`/a uniform on this `MeshInstance2D` rendered a changing, ghosted pattern of extra arrows (found by rendering the strip at several slide values), mesh UVs shift cleanly**; the grey pictures are tinted with `self_modulate`, strip AND head, in the colour of the dragged hero's portrait background - hard-coded in `HeroCatalog.ARROW_COLORS` / `arrow_color()`, measured from the official portraits (Chance pale green, Galaden green, Brynn sand, Vaerix orange-brown, Kehli blue, Syrus purple), set when a drag starts). The strip starts in the middle of the portrait (drawn behind it), narrows evenly to 60% (`ARROW_WIDTH_AT_HEAD`) where the head begins and to a point under the head. The head (`Sprite2D`, `Arrow_Tip` flipped to point along the drag, `ARROW_HEAD_WIDEN` 1.45 wider than the strip) is drawn over the strip; its tip sits on the mouse and the strip's curve aims at the head's MIDDLE (the end point and the arrival direction depend on each other, so `_update_drag_line()` settles them in 4 rounds) and runs on, straight, to the tip. Closer than the head's length only the head shows. Both pictures go through `OfficialAssetMap` (`models/arrow_body.png` / `arrow_tip.png` are my own placeholders). Rendered in a real window with the real textures; **the animation itself was never seen moving by me, and the user reported 'moving arrows over paused arrows' that I could not reproduce (a frame-by-frame comparison showed only the strip's outer bands staying still)** - the game's exact scroll formula is not known.

**The game's rules icons in texts (2026-11-22)**: the icons in the game's rule texts (success, surge, damage, fatigue, actions, health dial, advantage) are private-use glyphs (U+F5E8, F5E1, F5E5, F5E3, F5E4, F5D0, F5DE) of the game's "D3 Calibri" font inside `<link=TERM_X>` links. The asset import (`import_official_assets.py`, `save_icon_font()`; importer `PROTOCOL` 6 both sides) copies that font to `user://official_assets/game_icons.ttf`; `GameIcons` (`scripts/GameIcons.gd`) loads it as a FontVariation (x1.3, 3 px after each glyph) and `install()` (from `OfficialAssetOverrides._ready()`) appends it to `ThemeDB.fallback_font.fallbacks`, which every font of the app falls back to (`MenuStyle.font()` got that fallback too), so Labels, buttons and tooltips draw the icons. `ItemData._clean()` keeps the glyphs inside term links when `GameIcons.available()` and writes "[fatigue]" otherwise (stray glyphs elsewhere are still stripped); `WeaponData._clean()` now uses it too (it used to turn every term link, also word links, into "[word]"), and weapon / part ability texts are cleaned from the raw text (`WeaponData._raw()`), so their icons survive. Rendered in a real window (Labels and a Cinzel button). Texts are cached when first read: a fresh import needs the restart the import already offers. **Icon tags in authored texts (same day)**: an author can write `[success]`, `[surge]`, `[damage]`, `[fatigue]`, `[actions]`, `[health dial]` or `[advantage]` (any case) in a story / message / description / objective text ("Heal 2 [health dial]", "Recover [actions]"): `GameIcons.apply()` turns a tag into the glyph when the font was imported and leaves the word otherwise (so shared missions carry only the word). It runs in `NarrationMarkup.plain()` (after the character tags are removed, so a character called "Fatigue" with a closing tag still works) - i.e. every dialog, narrative page, choice, log entry and campaign notice - and in `MissionRuntime.objective_text()`. The narrator never reads a glyph: `Narrator._flatten()` runs `GameIcons.spoken(text, locale)`, which turns tags AND glyphs into words (`GameIcons.SPOKEN`, "health dial" = "health", app texts ids 1017-1023 translated into the language read aloud via `TranslationServer.get_translation_object()`). Headless-checked (glyphs, unknown tag left alone, Spanish / Chinese spoken words); not seen on screen. Not covered: texts shown without `plain()` (monster ability / defeat texts in the combat view, prop action names, the campaign map labels).

**Original ground textures (2026-11-04)**: `GroundFloor.create(y, placeholder)` now goes through `OfficialAssetOverrides.texture_for()`: the map view floor (`MAP_TEXTURE` = `floor_concrete.jpg`) maps to the game's `GroundStone_Diffuse` (512 px) and the monster view floor (`MONSTER_TEXTURE` = new dark placeholder `models/floor_enemy.jpg`) to `EnemyGround` (1024 px), both in `OfficialAssetMap`; the normal asset import fetches them (unique Texture2D names), without it the placeholders show. Texture repeat (4 units per tile) is unchanged - tune `TEXTURE_REPEAT` after a look. **Macro dialogs and the window (2026-11-12)**: a check box cannot wrap, so a long action description in the capture dialog widened the whole form past its window and pushed the Cancel / Save macro row off the right edge. The capture dialog clips such check boxes with an ellipsis (tooltip = full text, `_clipped()`), its wrapping labels have a small minimum width, the form of all three macro dialogs scrolls sideways instead of widening (`SCROLL_MODE_AUTO`) and they open with `popup_centered_clamped(BODY_SIZE, 0.9)`. Rendered in a real window with a long action text; the user's own window not seen again. **Fog of war (2026-11-12)**: the map ground shader also takes a play-area rectangle (`GroundFloor.set_play_area()`, fed by `MissionPlayer._add_bounding_box()` with the same rectangle as the bounding box, so it follows a Table switch): inside it the floor is lit (`PLAY_INSIDE_BOOST` 1.12), outside it fades over `PLAY_FADE` (14 units) to `PLAY_OUTSIDE_LIGHT` (0.0: the shader works in linear light, where even 0.05 still shows as ~20% grey, and the specular is faded out too or the far floor keeps a glow). The Player also has a black background (`MissionPlayer._set_black_sky()`: a `WorldEnvironment` with a black background colour), so the fog runs out into complete darkness with no horizon line. **Keep the ambient light explicit there**: with no environment Godot takes the ambient light from the clear colour, and the scene's `DirectionalLight3D` has an identity rotation (it shines horizontally along the ground), so floors are lit almost only by ambient light - the first version only set the clear colour to black and everything in the play area went nearly black; the environment now sets `AMBIENT_SOURCE_COLOR` to the project's default clear colour (0.3 grey), which renders identically to the old look (checked on a test object). **Key light + darker table (2026-11-12, after the floor came out too light and the tiles did not pop)**: the scene's own `DirectionalLight3D` has an identity rotation (it shines along the ground), so tile and prop tops only had ambient light. `MissionPlayer._add_key_light()` adds a second `DirectionalLight3D` (`KEY_LIGHT_ROTATION` (-58, -32, 0), `KEY_LIGHT_ENERGY` 0.7, no shadows) as a child of `layered_map` and in `_ground_decor`, so it disappears with the world in the monster view and during embark; the table then needs little of its own glow: `PLAY_GLOW` is 0.1 and `OFFICIAL_GAMMA_MAP` 0.7 (measured on a test floor with the real texture: floor ~0.29 on screen with glow 0, a stand-in tile top 0.44). Tune these; shadows on the key light (props casting on tiles) are an untried option. **Floor glow (2026-11-12)**: with the game's ground texture the floor was lit by little more than the 0.3 ambient light (it showed as ~#303030 in the Player), so the map ground shader also emits `PLAY_GLOW` (1.0) of its own colour (`EMISSION = c * glow`, fades with the shadow; the monster-view ground has none): the centre of a test floor with the real texture went from ~0.19 to 0.38 (on screen). The noise hash is `sin`-free (a `sin` hash gave hard-edged blocks in the shadow edge). Tune `PLAY_GLOW` to taste. **Lit margin (2026-11-12)**: the original game leaves a strip of lit table around the board, so the lit rectangle handed to the ground and the fog is the board's bounding box grown by `GroundFloor.PLAY_MARGIN` (9 units, ~3 tile squares) and the fade is longer (`PLAY_FADE` 18). (Widening it to 80 / 50 so the dialogs sit on stone was tried 2026-11-25 and reverted - the user prefers less visible stone; the card's halo gives the contrast instead); not seen in the Player, tune both. **Moving shadow edge (2026-11-12)**: the ground shader pushes the edge of the shadow in and out with two layers of slow value noise that drift over the ground (`PLAY_WOBBLE` 3.5 world units, 0 = a still edge; the noise is in the shader, no texture), so the dark boundary creeps and breathes; the fog's band does not follow it (its wisps drift on their own). Rendered top-down at two moments nine seconds apart (different ragged edge); not seen in the Player. **Fog along the edge (2026-11-12)**: `PlayFog` (`scripts/PlayFog.gd`, static; created next to the ground by `MissionPlayer._add_ground_floor()`, positioned by `_add_bounding_box()` so it follows a Table switch, hidden with the other ground decor) is a transparent unshaded plane 0.7 above the floor: two layers of the game's seamless cloud texture (`Clouds_Wrappable`, 1024x512, greyscale ~0.72-0.97, mapped at `CLOUD_SIZE` with the 2:1 aspect kept) drift past each other and a band around the area's edge (`INNER` 3 units inside, `OUTER` 16 outside) decides where the fog is. **No game art, no fog**: `OfficialAssetOverrides.official_texture()` gives null when `user://official_assets/Clouds_Wrappable.png` was not imported and `PlayFog.create()` then returns null (the OfficialAssetMap entry `res://models/fog_clouds.png` has no file, it is only the label the import tool reads; the next "Game assets" import fetches it, the three Clouds_Wrappable textures in the game are identical). Rendered on a flat test plane with the texture from the dump (two frames seconds apart: it drifts); not seen in the Player. Rendered on a flat test plane only; tune the constants after a look in the Player. The monster-view ground has no play area (but the clear colour is black there too while the Player is open). **Too dark (2026-11-11)**: the official ground texture averages ~15% brightness (the shipped placeholder ~72%), so `GroundFloor.create()` draws an imported texture through a tiny shader that lifts it with a gamma curve (`OFFICIAL_GAMMA_MAP` 0.6, lower = brighter; `OFFICIAL_GAMMA_MONSTER` 1.0 = unchanged); the shipped placeholders keep the plain material. Compared in a real-window render of both; tune the constants after a look in the Player. Both loaded headless; not seen on screen.

**Full screen (2026-12-05)**: `PlayerSettings.fullscreen` (section `[gameplay]`, default off) puts the game window in `WINDOW_MODE_FULLSCREEN` at start-up (`apply_fullscreen()`, skipped headless); Options > General has a "Display" heading with "Full screen (F11)" (also from a mission and the campaign player), and F11 toggles it anywhere (`PlayerSettings._input()` -> `set_fullscreen()`, saved at once, `fullscreen_changed` keeps an open Options checkbox in step). Translated in all 13 languages (ids 1053-1054). Compile-checked only; not tried in a real window.

**Ground floor + stage list tweak (new 2026-09-25)** - `MissionPlayer._add_ground_floor()` adds a 2000x2000 `PlaneMesh` (child of `layered_map`, so it hides in the monster view) at y -0.05 under the map, textured with `models/floor_concrete.jpg` (ambientCG "Concrete036", CC0, redistributable; 2K, tiled every ~4 units, brightened (gamma 0.6) in the file, albedo x1.0). Constants `GROUND_*` tune it. The stage-setup dialog lists floor tiles without the "1x" prefix (they're unique). Compile-checked only, not seen visually.

**Level bounding box (new 2026-09-25)** - `MissionPlayer._add_bounding_box()` draws a very light (35% white) outline on the ground around the smallest tile-square rectangle covering every floor/underlay/prop cell of the mission (all stages, revealed or not), plus a faint "W x H tiles" label, so the table can leave room when building the physical map. Child of `floor_grid`, thin strips just outside the area. Compile-checked only, not seen visually.

**Quest log (new 2026-09-25)** - a replay of what the table was told, nothing authored. `Journal` (`scripts/Journal.gd`, runtime-only `RefCounted`, entries are plain `{round, title, pages}` dicts so Save can serialise them later) is owned by `MissionPlayer` and handed to `PlayerDialog.journal`. `PlayerDialog.ask_ok(..., log_title)`/`ask_narrative(pages, log_title)` record their text when `log_title` is non-empty, so logging is opt-in per caller (voice prompts, "Which weapon?", mock dialogs are not logged; never log hidden info such as a Test's required successes). Currently logged: Show Message effects ("Message"), stage setup ("Setting up <group>"), monster spawn list ("Monsters appear"), attack results ("Attack"), win/lose, and every change of the current objective ("Objective", from `_refresh_objective_label()`). `LogDialog` (modal, opened from the Party menu's "Quest Log" via `PlayerHud.open_quest_log`) shows current objectives, then entries newest-first; click one to re-read it (read-only - "back" means re-read, not re-decide). Verified headlessly (list + entry text); logging hooks compile-checked only. Not built yet: a Back/Next "wizard" for multi-step flows (weapon -> successes).

**Layout change (2026-09-25)**: the mic/heard status line (`VoiceListener`) is now top-center (offset 12..40) with the Tab-revealed `CommandInput` right below it (44..76); the hero portrait row sits at the very bottom (`PlayerInteractionController.BOTTOM_MARGIN` 104 -> 12). This supersedes the 'under the portraits' placement described in the next paragraph. Compile-checked only.

**Camera stays usable during placement dialogs (2026-09-25)** - `PlayerDialog._set_modal(dim)`: with `dim = false` the scrim is hidden AND the root stops blocking the mouse (only the dialog box itself does), so the camera can still be moved. `ask_ok(..., dim=false)` already existed (monster placement); now also used for player placement, and `ask_narrative(pages, log_title, dim)` gained `dim` (used for the stage/tile/prop setup pages). Portrait drags are ignored while any dialog is visible. Compile-checked only.

**Embark screens are bare (2026-09-25)** - while heroes/weapons are being picked, `MissionPlayer` hides the ground plane, bounding box and label (`_ground_decor`) and the HUD's top-right Quest/Threat buttons (`PlayerHud.set_view_buttons_visible()`), restoring them afterwards. The map tiles themselves are untouched. Compile-checked only.

**Line of sight, first step (2026-09-25)** - the Gear menu's "Line of Sight" now toggles `LineOfSightMode` (`scripts/LineOfSightMode.gd`, child of `layered_map`, built by `MissionPlayer`; the menu item reads "Line of Sight (on)" while active). While active a left click on a floor tile square (ray vs the floor plane -> fine cell -> `fine_cell_to_tile_square`) shows a flat `Label3D` on every reachable floor tile square with its shortest horizontal/vertical route length (BFS over squares of currently visible floor AND underlay (hazard) placements - both are walkable terrain, so it walks around holes; the clicked square shows an "X"): 1 green, 2 yellow, 3-4 orange, 5+ red. Clicking a non-floor spot does nothing; toggling off clears the labels. NOT considered yet: blocking props, real sight lines, stairs/levels (squares keyed by x,z only). Compile-checked only, not seen in a running Player.

**Mic status "flaps" in/out (2026-09-25)** - the `VoiceListener` status line is a debug aid, so it starts slid up off-screen with only a small mic handle button (child of the label, below it) showing at the top-center edge; clicking the handle tweens it down/up (`_set_flap()`, 0.2 s). Not persisted. `CommandInput` moved to 62..94 so it clears the open handle. Compile-checked only.

**Stage setup reveals piece by piece (2026-09-25)** - `MissionPlayer.show_stage()` no longer lists everything on paged text then paints it all: it diffs the visible nodes before/after flipping the group (`_visible_nodes()`/`_stage_pieces()`), holds every new piece back (`LayeredMap.held_back`, honoured by `_paint_all()`; `repaint_visible_entries()` now clears the grids first so held-back pieces can vanish again) and reveals them page by page in the order overlays (underlays) -> floor tiles -> pillars -> props, so the map shows exactly what the page is telling the table to place. `ask_narrative(pages, log_title, dim, on_page)` gained an `on_page(index)` callback (also fires on Back) that re-syncs what's held back. The dialog is dimless so the map is visible and the camera stays movable. Supersedes `_format_stage_pages()`/`get_stage_requirements()` for this flow (the latter is still on MissionData). Compile-checked only; the camera isn't re-framed on the new area.

**Camera + labels (2026-09-25)** - the camera now starts zoomed out on the whole game area (`_add_bounding_box()` calls `camera.jump_to()` on the outline's centre, distance = half diagonal x `BOUNDS_VIEW_MULTIPLIER`). New persisted option `PlayerSettings.auto_camera_to_spawns` (default true, config section `gameplay`), checkbox under "Gameplay" in the Options dialog: when off, the camera is NOT moved to the player spawn area nor to newly spawned monsters. Interaction labels (`InteractionLabels`) skip pieces that are `LayeredMap.held_back` so a stage's prop labels appear only when the prop itself is revealed. Compile-checked only.

**Stage page highlights (2026-09-25)** - `StageHighlight` (`scripts/StageHighlight.gd`, child of `layered_map`, built by `MissionPlayer`) draws a white outline (thin quads along the true perimeter of each piece's occupied cells, found via the mission's occupancy dicts) around the pieces the current stage-setup page is about, and for floor pages a flat name label (tile name) at each tile's centre. Driven by `show_stage()`'s `on_page` callback; cleared on every page change and when the dialog closes, so labels only exist while their page is open. Verified headlessly on a 4x5 cell block (perimeter geometry = 18 edges); not seen in the running Player.

**Stage setup by level (2026-09-25, branch `experiment/stage-levels`)** - `show_stage()` now builds one page per (level, kind): lowest level first (level = the pieces' `origin_cell.y`), and within a level overlays -> floor tiles -> pillars -> props; page titles say "Level N - ..." when the stage spans more than one level. `_stage_pieces()` entries gained `level`. `StageHighlight` draws outlines and labels at each cell's OWN height (`map_to_local(cell).y` + floor_thickness + lift) instead of a fixed level-0 height, so a level-1 floor's label sits on top of that floor. Compile-checked only.

**Monster view floor (2026-09-26)** [Camera note 2026-11-22: the M view's camera is now `MonsterViewCamera` (`scripts/MonsterViewCamera.gd`), not a FreeLookCamera: a fixed downward angle (`PITCH` -0.54), the mouse wheel zooms (3-40), A / D, the left / right arrows or a right-button drag move it sideways within the row of monsters (`set_limits()`); names and health bars are no longer billboards but tilted once to face it (`rotation.x = PITCH`; standalone on-map holders still billboard). Rendered in a real window. **Lit area + shadow + fog (2026-11-22)**: like the map, the monster view's ground now uses the lift shader (`GroundFloor.create()` always does for `MONSTER_TEXTURE`): gamma `OFFICIAL_GAMMA_MONSTER` 0.85, glow `MONSTER_GLOW` 0.45, and only a rectangle around the monsters is lit (`MonsterDisplay._frame_camera()`: the grid grown by `LIT_MARGIN` 1.2, shadow over `GroundFloor.MONSTER_FADE` 2.5 with `MONSTER_WOBBLE` 0.5; `set_play_area()` got a `fade` argument), with the map's drifting fog at `FOG_SCALE` 0.15 (`PlayFog.create(scale)`) and a key light of its own (`KEY_LIGHT_ROTATION` / `KEY_LIGHT_ENERGY`, hidden with the view). Rendered with 1 and 3 monsters; tune after a look in the Player. **Rebuilt after the original game (same day)**: (1) **Nameplate** `MonsterNameplate` (`scripts/MonsterNameplate.gd`): a 640x280 Control drawn into a SubViewport (`UPDATE_ONCE`) that a Sprite3D shows in front of the base (`PLATE_Z_OFFSET` / `PLATE_LIFT`, tilted by `MonsterViewCamera.PITCH`): the level in the round badge and the name (Cinzel) above a health bar (background, the red fill cut at hitpoints / max, frame), the hitpoints in a heart at its left end, the effective defense in a shield at its right end, a diamond per weakness / resistance / immunity ("?" until discovered, a discovered one shows its damage icon with a gold / red / purple frame) and a line for Unaware / conditions. The art is the game's own (`EnemyLVLBadge_White`, `HealthBarBKG`, `HealthBarHealthLVL`, `HealthBarFrameColorShift`, `Icon_Health`, `Icon_Defense`, `Icon_Weakness`) through `OfficialAssetMap` with dummy placeholders `models/ui/nameplate_*.png`, so the next "Game assets" import fetches it. Font and textures used in `_draw()` are kept in statics (a resource made in `_draw()` and dropped is freed before it is drawn: white blocks). It replaces the text label and the bare health bar of registered monsters (`_build_health_bar()` is gone); standalone holders on the map keep their billboard label. (2) **Base glow** `_build_base_glow()`: an orange OmniLight3D just above each base plus an additive radial glow on the floor (`BASE_GLOW_*`). (3) **Camera** `MonsterViewCamera.PITCH` -0.9 (about 52 degrees down), `MIN_DISTANCE` 2, `MonsterDisplay.CAMERA_BASE_DISTANCE` 3.2 and `CAMERA_LOOK_AHEAD` 0.35 (looks a little in front of the figures). (4) **Fog** kept to the edge: `PlayFog.create(scale, strength, inner, outer)`, monster view 0.15 / 0.55 / 0.15 / 0.45, and `MONSTER_GLOW` 0.3. Rendered with 1 and 3 monsters; not seen in a running mission. **Zoom arc + diamonds everywhere (2026-11-23)**: zooming in closer than `MonsterViewCamera.ARC_DISTANCE` (4) swings the camera down along an arc to `CLOSE_PITCH` (-0.22) at `MIN_DISTANCE` (1.2), looking at a point that rises to `CLOSE_LOOK_HEIGHT` (smoothstep; smaller wheel steps there); `pitch_changed` -> `MonsterDisplay._on_camera_pitch_changed()` tilts every nameplate / label in `FACING_GROUP` along. Every icon inside a nameplate diamond uses one `ICON_INSET` (0.3). The combat view's damage-type / weakness badges (`CombatView._bordered_icon_box()`) are now the same diamond (`BADGE_SIZE` 62): tinted gold / red / purple once discovered, white otherwise, a highlight (the attack hits it) is a glowing diamond behind it, the weapon-choice badges take the highlight colour as tint; `ConcaveBorderBox` is no longer used. Rendered in a real window.] - the M monster view gets the same huge concrete floor as the world map (`GroundFloor.create(y)`, `scripts/GroundFloor.gd`, now shared by `MissionPlayer._add_ground_floor()` and `MonsterDisplay._ready()`), and the dark box plinths under the figures are gone (`_base_height()` is 0, figures stand directly on the floor at y 0; the floor is at -0.01). Compile-checked only, not seen visually.

**Combat croptops (2026-09-26)** - the "how many successes" dialog (`PlayerDialog.ask_count(..., left_image, right_image)`, same optional images on `ask_ok`) now shows the attacking hero's croptop on the left and the attacked monster's on the right. Findings in the game's bundles: the ONLY `_Crop` textures are 24 hero ones (`assets/d3/heroes/<hero>/acti|actii/<hero>_crop.png`, Texture2D 256x85 + a trimmed Sprite each); there is NO monster `_CROP` - the equivalent is each monster's `..._tab.png` (256x121, `assets/d3/enemies/<folder>/<folder>_tab.png`), used instead. Hero weapon mapping (assumed from what the images show): Weapon 1 = acti, Weapon 2 = actii. Dummy placeholders (generated, hero colour + name, same sizes) ship in `models/crops/` (`hero_<name>_weapon<1|2>.png`, `monster_<folder_with_underscores>.png`), mapped in `OfficialAssetMap` to `<Hero>_Weapon<N>_Crop` / `<Monster>_Tab`; `HeroCatalog.slot_crop(slot, weapon_index)` and `MonsterDisplay.crop_texture(folder)` load them via `texture_for()` (user override wins). `import_official_assets.py` gained `source_for()` (alias + container + Texture2D pin for these names); re-run for real: 48/48 textures. **Weapons**: the loadout screen stays - each hero picks TWO weapons and the pick POSITION is hard-wired to the croptop (first picker = "Weapon 1", second = "Weapon 2", whichever weapon is chosen), so the image is consistent; the attack flow uses the weapon's index in the hero's list. `WeaponCatalog.for_hero(slot)` is the seam for a future predefined per-hero weapon set (currently the whole catalog; `EmbarkDialog.ask_loadouts()` uses it). Verified headlessly (textures load at 256x85/256x121, dialog image row); not seen in the running Player.

**Full-screen combat view (2026-09-26)** - `CombatView` (`scripts/CombatView.gd`) mimics the real game's attack screen: hero croptop left / monster croptop right on a blue->red gradient, weapon-name plaque top-left, monster HP (heart) + defense (shield) and name top-right, centre info box + big successes picker (arrows, disc, "Successes" label) + Confirm/Cancel, "Damage Type" bottom-left (the weapon's damage types as labelled boxes), "Weakness"/"Resistance"/"Immunity" bottom-right. `PlayerDialog.ask_attack(cfg)` shows it (returns -1 on cancel; the hidden `_count_input` stays the source of truth so typed and voice answers - "I rolled four" - work exactly like `ask_count()`); `PlayerInteractionController.attack()` uses it when the successes weren't already spoken. **Monster properties stay hidden until discovered**: each weakness/resistance/immunity is a red "?" box (one per entry, so the count is visible) until an attack with a matching damage type has hit it - `MissionRuntime.resolve_attack()` records that in `RuntimeMonster.known_weaknesses/known_resistances/known_immunities` (persistent for that monster). The hero portrait bar (`PlayerInteractionController`, `visible = false` while `ask_attack()` is up) is hidden during the combat view. **Combat view polish (2026-09-27)** - the "Successes" caption under the picker disc was removed (implied by context). The top-left plaque now shows hero name / weapon name / base damage stacked (`configure()` reads `hero_name`/`weapon_name`/`base_damage`). The info box is now for a MONSTER ABILITY/effect only (`cfg["ability_text"]`, optional, hidden entirely when empty - no monster abilities are authorable yet) rather than a description of the attack; `PlayerInteractionController.attack()` no longer builds a "X attacks Y..." string for it. Confirm/Cancel (+ the voice hint label) moved out of the centre column to their own bottom-anchored group between the Damage Type and Weakness/Resistance/Immunity columns, so they sit at a fixed spot regardless of the (optional) info box's height. Compile-checked / built headlessly; not seen rendered.

**Art blown up to fill the screen, drawn behind the UI (2026-09-28)** -
direct request with a reference screenshot: "try to make the hero/monsters
a lot bigger, just draw them behind the UI elements... to give an
impression of the real game." `_hero_preview`/`_monster_preview`'s anchors
changed from a small centred box (2-44% width, 12-62% height) to
FULL-HEIGHT and most of the width each (`_anchor(_hero_preview, 0.0, 0.55,
0.0, 1.0)` / `_anchor(_monster_preview, 0.45, 1.0, 0.0, 1.0)`) - a
deliberate 10%-of-width overlap in the middle (0.45-0.55) rather than
meeting edge-to-edge at 0.5, so a weapon/limb can dramatically cross into
the centre the way the reference screenshot's hammer does. **"Behind the
UI" needed no z-order change at all** - both previews were already
`add_child()`ed before every other node in `_build()` (plaque/stats/
centre/buttons/bottom columns), so Control's child-order-is-draw-order
already put them at the back; that just was never visible while the art
was small enough to never reach under anything. `CombatMeshPreview`'s
`SubViewportContainer.stretch = true` auto-resizes its child `SubViewport`
to the container's actual pixel size on layout, so no internal-resolution
change was needed to avoid blur at the larger size - and `_frame_camera()`'s
existing "size the ortho camera off the mesh's own AABB, independent of
container size" logic means enlarging the anchor box directly enlarges
the rendered character with zero camera-math changes. Verified headlessly
in a throwaway scene (`_check_combat_view_layout.gd`, deleted after) at a
1600x900 window: hero rect `(0,0)-(880,900)`, monster rect
`(720,0)-(1600,900)` - full height, a 160px (10%) overlap, and both sit at
child index 1/2 of 9 (right after the background, before everything
else) - matches the intended geometry exactly, not just assumed from the
anchor numbers. **Not yet seen rendered** - the geometry is confirmed, the
actual visual impression (does it read like the reference) still needs a
real look in the Player.

**No more weapon plaque; damage-type modifiers; ambient smoke (2026-09-28)**
- three direct follow-ups after the art was blown up (above), all landed
together:
1. **Top-left plaque removed** - "given that the weapon is not visible from
   the character, we can remove it, the character name is also kinda
   [redundant]... lets remove the blue box top left." `CombatView`'s
   `_hero_name_label`/`_weapon_label`/`_damage_label` and the `BLUE` const
   are gone entirely, along with the `PanelContainer` that held them.
   `PlayerInteractionController.attack()`'s `cfg` dict no longer builds
   `hero_name`/`weapon_name`/`base_damage` either (those existed ONLY to
   feed this plaque) - `hero_name` the local VARIABLE stays, still used
   for the "Which weapon?" prompt and the post-attack log text, just no
   longer added to `cfg`.
2. **Damage Type icons now carry a +1/-1/+? modifier badge** - "maybe also
   show +1/-1 based on know weakness/resistance so players get an idea of
   what bonuses they can expect. If unknown do '+ ?'." New
   `CombatView._damage_type_box(kind, known_weaknesses, known_resistances,
   known_immunities)` wraps the existing `_icon_box()` plus a small `Label`
   underneath: known weakness -> `"+1"` (green), known resistance ->
   `"-1"` (red), a known IMMUNITY to that kind (not asked for directly, but
   added for consistency - `MissionRuntime.resolve_attack()`'s own
   precedence already treats immune as an override, and leaving it
   unindicated would silently contradict a property already shown as
   discovered in the Immunity section) -> `"×"` (grey), both weakness AND
   resistance known for the same kind (data allows a kind to appear in
   both lists, though unlikely in practice) -> `"+0"`, anything not yet
   discovered -> `"+?"` (grey). Deliberately reads ONLY the `known_*` sets
   cfg already carries, never the full (still-secret) `weaknesses`/
   `resistances`/`immunities` arrays also present - showing the real
   answer here would let a table read a monster's hidden properties
   straight off the weapon picker without ever landing a matching hit
   first, defeating the whole "hidden until discovered" design the
   Weakness/Resistance/Immunity sections already establish.
3. **Ambient smoke** - "to make it spectacular can we add some smoke
   animation, just to spice up the looks a bit." `CombatView._build_smoke()`
   (new) adds one `CPUParticles2D` (not `GPUParticles2D` - needs no
   separate `ParticleProcessMaterial` resource, works the same on every
   render backend) emitting soft grey wisps from a wide rectangle at the
   bottom of the screen, drifting upward and fading via a `color_ramp`
   gradient (fade in by 20% of lifetime, hold, fade out by 100%).
   `preprocess = lifetime` so the screen doesn't open empty and fill up
   over the first several seconds. The "smoke" sprite is a generated
   radial-gradient texture (`GradientTexture2D`, `FILL_RADIAL`) - no
   external asset, same generated-placeholder approach as every other
   piece of this project's own art. Added right after the hero/monster art
   (drifts OVER the characters, not hidden behind them - the art now fills
   nearly the whole screen, so anything placed further back would barely
   show) and before every other UI element, same z-order convention the
   art's own comment already documents. A plain `Node2D`-based system
   (CPUParticles2D isn't a Control) added directly under this `Control` -
   Node2D ignores Godot's Control mouse/layout system entirely, so it
   can't block clicks and needed no `mouse_filter`. Position/size are
   computed once from `get_viewport_rect().size` at build time, not kept
   in sync with a later resize - same simplification every other piece of
   this experimental combat view already makes (it's shown full-screen and
   not expected to resize live).

Verified headlessly where possible: a scene test confirmed the smoke node
exists with the expected amount/lifetime/texture/color_ramp and the
correct emission rect/position for a 1600x900 window. The damage-type
badge logic could NOT be exercised the same way - `_icon_box()` calls
`Vulnerability.icon()`, which needs the `OfficialAssetOverrides` autoload,
unavailable in `-s` script mode (a known, already-documented limitation of
this project's own headless test harness) - so that part is reasoned
through by code review plus the full-project `--import` compile check
(which DOES register autoloads) passing clean, not exercised end-to-end.
**Smoke tuned down after two real looks in the Player, same day (2026-09-28)**
- the badges and plaque removal weren't reported as wrong; the smoke went
through two follow-up rounds:
1. "the smoke bubbles go up to high and the are to big; also they have a
   moment that they are very shiny" - `lifetime`/`preprocess` cut
   7.0 -> 4.5, `gravity` -5 (was -10, less upward acceleration),
   `initial_velocity` 6-16 (was 14-34) so wisps stay low near where they
   spawn instead of climbing the whole screen; `scale_amount` 0.6-1.6 (was
   1.6-3.8, much smaller); the colour ramp changed from a two-plateau shape
   to one smooth rise-and-fall peaking at alpha 0.14 (was 0.35), and the
   generated puff texture's own center alpha dropped from a fully-opaque
   1.0 to 0.6 - both feed the "shiny" flash a particle showed at its peak,
   since the ramp and texture alpha multiply together.
2. "i think making more smaller ones with slightly varying size will be
   perfect, the shiny part happens in the middle" - confirms the flash IS
   specifically the ramp's peak (the middle of a particle's own life, not
   the screen), not a reason to abandon the approach. `amount` raised
   30 -> 48, `scale_amount` narrowed further to 0.35-0.85 (still
   per-particle randomized, so still "slightly varying," just around a
   smaller baseline), the ramp's peak alpha dropped again to 0.09, and the
   texture's own core alpha dropped again to 0.45 - smaller, more numerous,
   and dimmer at peak together, so no individual wisp reads as a
   noticeable bright puff.

**Smoke replaced entirely with dust + sparks at the feet, same day, third
round (2026-09-28)** - "i want to represent dust and smoke at the feets, to
give it a bit of animo, but now it looks kinda chemical"; "fire sparks are
also nice." The two tuning rounds above shrank and dimmed the effect, but
the STRUCTURE was the real problem: one wide `EMISSION_SHAPE_RECTANGLE`
spanning the whole screen width, rising in unison from a single flat band,
reads like a fog machine or lab bubbles - not a kick-up at anyone's feet.
`_build_smoke()`/`_smoke_texture()` were removed outright and replaced with
four localized `CPUParticles2D` bursts, two per fighter (`_build_foot_dust()`
+ `_build_foot_sparks()`, both parametrized by an `x_fraction`, called once
each for `HERO_FOOT_X`/`MONSTER_FOOT_X` - new consts, the horizontal centre
of each side's own preview box; `FOOT_Y_FRACTION` = 0.97, near the very
bottom of the screen). Both texture generators were unified into one
`_puff_texture(core_color)` (parametrized by colour instead of a fixed
white/grey), replacing `_smoke_texture()`.
- **Dust**: `EMISSION_SHAPE_RECTANGLE` sized to a small stance-width area
  (not the screen), a WIDE spread (70°, mostly sideways with a little up -
  dust radiates outward from an impact, it doesn't rise like buoyant
  smoke), positive (downward) `gravity` so it settles back down instead of
  climbing, and `damping_min`/`damping_max` so it kicks out fast then
  visibly slows - a "kick, spread, settle" motion instead of an even
  drift. Warm dusty tan tint (`Color(0.72, 0.62, 0.46, ...)`), not neutral
  grey, so it reads as ground dust rather than machine fog.
- **Sparks (short-lived)** - same shape/positioning idea, much smaller,
  much shorter-lived, faster, pulled down hard (embers arc back down
  quickly), bright yellow-orange colour ramp, and **additive blending**
  via a `CanvasItemMaterial` (`blend_mode = BLEND_MODE_ADD`) assigned to
  the node's own `material` property - CPUParticles2D has no
  `ParticleProcessMaterial` the way GPUParticles2D does, but it's still a
  `CanvasItem` underneath, so a plain canvas material works - this is what
  made sparks actually glow against the dark background instead of
  reading as flat orange dots; the dust deliberately stayed normal alpha
  blending throughout (a glowing dust cloud would look wrong).

Verified headlessly at this point (not just reasoned about, given how much
this restructured): a scene test at a 1600x900 window confirmed exactly 4
`CPUParticles2D` nodes existed, at the expected positions `(440, 873)`/
`(1160, 873)` (0.275/0.725 x 1600, 0.97 x 900), and the sparks' own
`material.blend_mode` read `1` (`CanvasItemMaterial.BLEND_MODE_ADD`) while
the dust nodes' `material` was unset (`none`), confirming the
additive-vs-normal split actually took.

**Sparks removed again, dust scaled back UP, fourth round, same day** -
direct feedback after an actual look: "mm its way to small now, actually
the first version with the big smoke bubbles looked the best; remove the
sparks; try to use bigger clouds but with the new sprites." Read as: keep
the foot-localized, settle-down STRUCTURE from the third round (that fixed
a real, distinct complaint - "looks kinda chemical" - and wasn't itself
called out as wrong here), but the SIZE went too far in the shrinking
direction across the two tuning rounds before the sparks even existed, and
should go back toward the very first pass's own big scale. `_build_foot_sparks()`
was deleted outright (not just disabled - confirmed via
`view.has_method("_build_foot_sparks")` returning `false` in a headless
test, and its two call sites in `_build()` removed). `_build_foot_dust()`'s
`scale_amount` went from 0.35-0.9 back up to 1.6-3.2 (close to the very
first pass's own 1.6-3.8), `amount` dropped 16 -> 20... actually reads as
FEWER-but-bigger relative to how crowded the shrunk version was at 16
small particles, `lifetime`/`preprocess` extended 1.6 -> 2.2s so a bigger
cloud has room to visibly billow before fading, and the emission rectangle
widened slightly (0.05 of screen width, was 0.03) so several big clouds
don't all spawn from the exact same point. "The new sprites" = the
`_puff_texture(core_color)` generator and its warm dusty tint from the
third round, kept as-is - nothing was asked to revert to the original
neutral grey/white look, only the size and the sparks.

Verified headlessly again after this pass: exactly 2 `CPUParticles2D`
nodes now (sparks confirmed gone via the `has_method()` check above),
`amount=20`, `lifetime=2.2`, `scale_amount` `1.6`-`3.2` at both foot
positions, `material` unset on both (dust never carried the additive
material to begin with, so removing sparks left nothing behind to clean
up there). **Still not seen rendered** - the foot-position guesses
(`HERO_FOOT_X`/`MONSTER_FOOT_X`) are exactly that, guesses, since there's
no way to know where a given mesh's feet land on screen from this
environment; the whole look (position, warmth, cloud size/density,
motion) needs a real look before it's trusted. A real downloadable CC0
smoke sprite pack (Kenney's "Smoke Particles," kenney.nl, 70 PNGs) was
found and offered as an alternative to the generated gradient texture but
never actually downloaded/integrated - the generated `_puff_texture()`
approach is still what's shipped; revisit if the generated look is ever
judged not good enough on its own.

**All particle effects removed, same day, fifth and final round** - direct
feedback once actually seen at the bigger scale: "does not look good
remove the particles all together, we come back to that." Four rounds of
tuning (wide ambient band -> localized foot burst -> sparks added -> sparks
removed + scale enlarged) never landed on something that read well, so
rather than tune a fifth time, the whole feature came out: `_build_foot_dust()`
and `_puff_texture()` are both deleted (confirmed via `Grep` for
`CPUParticles2D`/`_puff_texture`/`_build_foot`/`FOOT_X`/`FOOT_Y` across the
file turning up nothing left except one doc-comment reference), the two
`_build_foot_dust()` call sites and the now-unused `HERO_FOOT_X`/
`MONSTER_FOOT_X`/`FOOT_Y_FRACTION` consts are gone too, and `_build()` left
with a short comment pointing at this section of claude.md as the starting
point for a future attempt, rather than any code. **Dropped for good (2026-10-06, the combat dialog
was pimped another way - no particle effects are wanted)**; the candidate directions
already explored (and their outcomes) are: a generated `_puff_texture()`
gradient sprite (never looked right at any tried size/count/position), the
foot-localized positioning idea (fixed the "chemical" complaint but the
follow-on size tuning never satisfied), additive-blended sparks (added
then explicitly asked to be removed), and Kenney's CC0 "Smoke Particles"
pack (kenney.nl, 70 PNGs, found and offered but never actually downloaded
or tried) - a real sprite sheet instead of a generated gradient is probably
worth trying first next time, since every round of tuning the generated
texture's own shape/softness never got specific negative feedback the way
size/position/structure did, but the generated LOOK itself may simply be
the ceiling of what a code-only radial gradient can achieve.

**Relative scale between heroes and monsters, same day (2026-09-28)** -
direct request: "do we have a relative scale of the monsters and heroes?"
- answer was no: `MonsterDisplay`'s own M-view grid already scales
monsters relative to EACH OTHER (`target_figure_diagonal` x `size_units`,
Centurion at 2x everyone else), but that's monster-only, and
`CombatMeshPreview`'s two sides (hero/monster) each independently
auto-fit their own camera to whatever mesh was shown - a huge Centurion
and a tiny Wolf, or a hero next to either, all rendered at the same
on-screen size regardless of true relative scale. Fixed with a new
system, added directly: "yes, add relative scale using size_units for
monsters, for heroes. take the mercanary as a base and use this sizing:
bryn: 0.8, galadan: 0.9, vairix: 1, kelhi: 0.5, syrus: 0.8, chance: 0.6."
- `HeroCatalog.HERO_SIZE_UNITS`/`size_units(index)` (new) - the given
  values, index-aligned with `HERO_NAMES`.
- `MonsterDisplay.size_units(folder)` (new) - a thin wrapper over
  `find_monster(folder).get("size_units", 1.0)`, reusing the SAME
  `REAL_MONSTERS` data the M-view grid already has (Centurion still 2.0,
  everyone else 1.0) rather than a second, parallel dataset.
- `CombatMeshPreview` gained the actual mechanism: every mesh shown via
  `show_meshes()` is scaled (`_root.scale`) by
  `(reference_diagonal * size_units) / raw_diagonal` - the EXACT same
  diagonal-based formula `MonsterDisplay._build_real_figure()` already
  uses for the M-view, just against a DIFFERENT reference point, since
  the M-view's own `target_figure_diagonal` is an arbitrary placeholder-
  cube size with no meaning for these "flat card" meshes.
  `REFERENCE_MONSTER_FOLDER = "mercenary"` ("take the mercenary as a
  base") - `_reference_diagonal()` lazily loads/caches Mercenary's own
  flat-card mesh once and returns its raw AABB diagonal, the "size_units
  1.0" reference everything else scales against. `show_quad()`'s
  fallback path (a flat crop image, no size_units concept) is untouched
  and keeps auto-fitting via the original `_frame_camera()` - it also now
  explicitly resets `_root.scale` (a real latent bug otherwise: a stale
  scale factor from a PREVIOUS `show_meshes()` call on the same reused
  preview would silently carry over, the exact same class of bug this
  project already fixed once for rotation).
- **Camera framing had to become FIXED, not auto-fit, for relative scale
  to actually be visible** - if the camera still auto-fit to whatever's
  shown, a scaled-down mesh would just get zoomed back in to fill the
  frame, cancelling the whole point. `_frame_camera_relative()` (new,
  `show_meshes()`'s relative-scale path only) uses a camera size that
  does NOT depend on which specific mesh is being shown, so two calls
  sharing the same camera size render at genuinely different apparent
  sizes when their own `size_units` differ.
- **What that fixed camera size should be was corrected the same day,
  twice more**: first tried sizing it off the LARGEST size_units in the
  whole game (Centurion, 2.0) - correct for relative scale, but meant
  almost every real encounter (nothing else reaches 2.0) rendered small
  inside headroom reserved for a creature that isn't even there. "ok but
  now let try to show characters as big as possible, not relative to the
  biggest character in the game but to each other" - `show_meshes()`
  gained a SECOND, separate parameter, `camera_size_units` (the fixed
  frame size), distinct from `size_units` (this mesh's own size) -
  `CombatView.configure()` (the only place that sees both sides of an
  encounter at once) now computes `maxf(hero_size_units,
  monster_size_units)` ONCE and passes that SAME value to both
  `_configure_preview()` calls, so e.g. a Wolf (1.0) vs. Kehli (0.5)
  encounter fills the frame based on the Wolf's own 1.0, while a
  Centurion encounter still gets its actual 2.0 headroom - both sides
  MUST receive the identical value or the whole mechanism silently breaks
  again (documented explicitly in both scripts' own comments, since nothing
  enforces this at the type level). Then, same day, a second correction:
  "make them bigger again, they can really fill the entire space off the
  screen, if they fall off a bit that is ok" - `RELATIVE_CAMERA_MARGIN`
  dropped from `1.15` (15% headroom around the figure) to `0.85`
  (deliberately BELOW 1.0 - the frame is now smaller than the figure's
  own diagonal, so it fills and slightly overflows the screen on purpose,
  clipping accepted).
- `PlayerInteractionController.attack()`'s `cfg` builder gained
  `"hero_size_units": HeroCatalog.size_units(hero_slot)` /
  `"monster_size_units": MonsterDisplay.size_units(monster.folder)`.

Verified partially headlessly, then stopped short at the user's own
request ("stop testing ffs") - a scene-based test (autoloads are needed
for `HeroCatalog`/`MonsterDisplay`, unavailable in plain `-s` script mode,
same limitation this doc already notes elsewhere - so this went through a
real throwaway `.tscn`, not just a `.gd` run via `-s`) confirmed, against
the REAL mercenary/wolf mesh data in this dev environment: every hero's
`size_units()` matches the given values exactly; Mercenary at
`size_units=1.0` scales to exactly `1.0`; Wolf (also `size_units=1.0`)
renders at the same diagonal as Mercenary (`0.036377...`, matching to 8
significant figures) and, critically, at the IDENTICAL `camera.size` as
Mercenary despite being a completely different mesh - confirming the
fixed-frame mechanism actually holds camera size constant across
different meshes sharing the same `camera_size_units`. The follow-on
checks (a hero's own scaling, a Centurion encounter getting a bigger
frame than a Wolf/Kehli one, and `CombatView.configure()` itself applying
the identical `camera.size` to both its hero and monster preview) were
cut off by a test-script-only bug (an unrelated `Array`/`Array[String]`
`:=` inference quirk, not a production-code issue) and never re-verified
after the fix, since testing was explicitly stopped at that point. The
`RELATIVE_CAMERA_MARGIN = 0.85` change landed after all scene-based
testing had already stopped - compile-checked only (`--headless --path .
--import`, clean), not exercised in a scene at all. **Nothing in this
whole feature has been seen rendered in the actual Player.**

**Combat dialogs as stages of one full-screen view (new 2026-10-04)** -
"the weapon choice and the result overview look kinda dull... use the combat
overview background there as well, so full screen. use the flat 3d model of the
hero to make the choice... put the final overview of the damage in the same
full screen overview, just show the text for now." `CombatView` now has three
stages sharing its gradient/pentagram background (`_set_stage()`, which also
repoints `hint_label` at the current stage's voice-hint label):
1. **Weapon choice** (`show_choice(cfg)`, `PlayerDialog.ask_weapon(cfg) -> int`,
   -1 = cancel): the hero's flat mesh for weapon 1 (left half) and weapon 2
   (right half), big translucent-on-hover click targets over each half, the
   weapon's name / "<Type> - damage N, range, reach" / damage-type icon badges at
   the bottom of its half, a title ("<hero> attacks <monster> - choose a weapon")
   and Cancel in the middle. **Reuses the two existing `CombatMeshPreview`s**
   (re-anchored to 0-0.5 / 0.5-1 for this stage, `_anchor_art_for_choice()`) - no
   extra 3D viewports. Both get the hero's own `size_units` x `CHOICE_CAMERA_SCALE`
   (1.15) as camera size. Voice works like `ask_choice()` ("choice" context, the
   weapon names; `_buttons` = [option 0, option 1, Cancel]). Only used when the
   hero has exactly two weapons and none was already spoken; a spoken weapon
   skips it, one weapon needs no choice, other counts fall back to the old
   `ask_choice()` list.
2. **Successes** - the existing combat screen (`configure()`), unchanged.
3. **Outcome - no separate result screen any more** (feature/combat-result-view,
   "ditch that screen and show the effect on the combat screen"): after Confirm the
   combat screen stays and becomes its own result. `PlayerDialog.ask_attack()` leaves
   the view OPEN on Confirm (cancel closes it); the caller resolves and calls
   `ask_attack_outcome(pre_cfg, post_cfg, outcome, log_text, log_title)` ->
   `CombatView.show_outcome(post_cfg, r)`, which (outcome mode: picker + Cancel hidden,
   the Confirm button is relabelled "Close" - **a second click on it, or "ok", closes the view**) plays one
   tween timeline: (a) a calculation panel top-left, term by term -
   `2★ × (4⚔ +1▲ −1▼) − 3⛨ = 5♥` (▲ gold = weakness bonus, ▼ red = resistance penalty,
   parentheses only when there is a modifier; immune shows `4⚔ immune = 0♥`; the
   defense value is the roll as rolled; "☠ Defeated" note underneath); (b) newly
   discovered weakness/resistance/immunity badges fade in (`_rebuild_properties()`
   diffs against `_shown_known`, the lists as last shown) - a weakness entry the attack
   hit gets a GOLD outer border, a resistance entry it hit RED, anything else gray; (c)
   the health bar and number animate down to the new value (`_set_hp_display`), with the
   lost health left showing in dark grey (`_hp_lost`/`HP_LOST_COLOR`, a bar behind the red
   fill as wide as the pre-attack health); calc terms fade in at `OUTCOME_TERM_FADE_SEC` 0.1.
   `attack()` snapshots the monster's known_* lists (`.duplicate()`) into the combat
   `cfg` BEFORE `resolve_attack()` (which mutates the live arrays) and builds `post_cfg`
   with the new ones; if the roll was spoken (successes screen skipped) the dialog opens
   the view itself from `pre_cfg`, so the reveal still animates. The quest log still gets
   the old long text. The old result stage (`show_result`, `ask_attack_result`,
   `_result_layer`) is deleted. The hero portrait bar is hidden for the whole flow
   (`attack()` wraps `_attack()`; the cfg is built in `_hero_art()` terms).
**Weapon-choice damage badges tint their OUTER border by what's known about the
target (same day)**: gold (`CHOICE_WEAKNESS_COLOR`) = a known weakness of the monster,
red (`CHOICE_RESISTANCE_COLOR`) = a known resistance, plain gray otherwise (neutral, or
not discovered yet). `_bordered_icon_box()` gained `outer_border_color`; the choice cfg
carries the monster's `known_weaknesses`/`known_resistances`. Only the discovered lists
are read, so nothing hidden leaks; a kind both a known weakness and resistance shows gold;
immunity isn't tinted. The combat screen's own Damage Type row is unchanged.

**Immunity joins the combined list (same day, "just put it with the others")**: no
separate "Immunity" section any more - immunity entries are `_bordered_icon_box()` badges
in the same Weakness list as weaknesses/resistances, inner border dark purple
(`IMMUNITY_BORDER_COLOR`), "?" until discovered like the others, tooltip "Immunity: ...".
Outer-border rule is now consistent everywhere (weapon-choice damage badges AND the
outcome's monster list): gold = weakness, red = resistance, bright purple
(`CHOICE_IMMUNITY_COLOR`) = immunity, gray = neutral/undiscovered; the choice cfg also
carries `known_immunities`, the outcome calc's "immune" term uses the purple, and newly
discovered immunities fade in with the others. `_icon_box()` (immunity's old renderer) is
deleted. Compile-checked only.

**Monster conditions, first step (2026-10-04, feature/combat-result-view)** - "a monster
can be affected by various conditions... 7 predefined ones can be applied by attacks or
abilities of heroes... focus on that part now." `MonsterCondition`
(`scripts/MonsterCondition.gd`, never instantiated enum namespace like `Vulnerability`):
`Kind` = AFFLICTED/CONFUSED/DAZED/DOOMED/ENFEEBLED/EXPOSED/SLOWED, `all()`,
`display_name()`. `RuntimeMonster.conditions: Array[int]` holds them (round-trips through
`to_dict()`/`from_dict()` for saves; older saves load as none). **Scripted** (game-applied,
per-mission) conditions are NOT modelled - they'll need their own storage next to this
list. **Only some conditions react yet** - see "Condition rules implemented so far" below (the rest are only recorded and shown).
Applying: the combat view has a **"Conditions" button under the successes picker**
("Conditions (2)" once something is toggled) opening a small modal dialog
(`CombatView._build_conditions_dialog()`, own dimmed scrim) with a toggle per condition and
a Done button; a condition the monster already has is shown checked + disabled "(active)"
(cfg key `monster_conditions`). Toggling only fills `CombatView.selected_conditions`;
`PlayerDialog.ask_attack()` copies it to `attack_conditions`, and on Confirm
`attack()` passes it to `MissionRuntime.resolve_attack(monster, successes, weapon,
apply_conditions)`, which assigns any the monster lacks (also when the damage is 0) and
returns `conditions_applied` (the NEW ones). Feedback: an "Applied: Afflicted, Dazed" line
under the outcome calculation, the quest-log text, and the M view's floating monster label
(second line). Button hidden in outcome mode; voice answers are ignored while the dialog is
open (`PlayerDialog.try_voice_answer()` guard, `CombatView.conditions_dialog_open()`). With
a spoken roll (successes screen skipped) no conditions can be chosen. Compile-checked only.

**Condition rules implemented so far (2026-10-04)** - conditions only last ONE round:
`MissionRuntime.end_monster_phase_conditions()` (called by `MissionPlayer._run_darkness_and_loop()`
after the darkness-phase timer, before the AFTER_DARKNESS checkpoint) clears every monster's
conditions, except that a **Doomed** monster loses ONLY Doomed (its other conditions stay one
more round). Conditions are applied BEFORE the damage is calculated in `resolve_attack()`, so a
condition applied by that very attack already counts. Per condition:
- **Afflicted** - `MissionRuntime.apply_affliction()` (called right after the Darkness phase
  starts, `MissionPlayer._apply_affliction()`): each afflicted monster takes the runtime variable
  **`affliction_damage`** (new built-in INT, default 4, `DEFAULT_AFFLICTION_DAMAGE`); at <= 0
  hitpoints (same rule as combat) it is defeated and released. The table gets one dialog
  listing each monster ("takes 4 affliction damage (N hitpoints left)" / "...is defeated!"),
  logged as "Affliction". `affliction_damage` is the first built-in an Effect MAY write
  (`MissionRuntime.WRITABLE_BUILTINS`; SET/MATH/accumulate accept it, round_number/player_count
  stay runtime-owned) and appears in the Creator's variable pickers, so a mission can raise or
  lower it.
- **Exposed** - +`EXPOSED_DAMAGE_PERCENT` (20)% of the attack's damage (successes x weapon
  damage), rounded down (`floori`), added BEFORE the defense roll; not applied when immune.
  `resolve_attack()` returns `exposed_bonus`/`exposed`; the outcome calculation shows an orange
  arrow term `+N↑` after the multiplication (`2★ × (4⚔ +1▲) +2↑ − 3⛨ = ...`, `EXPOSED_COLOR`),
  and the quest-log text an "Exposed: +N damage" line.
- **Doomed** - only its end-of-phase behaviour above (it has no other effect yet).
- **Enfeebled (2026-10-06)** - the monster deals `MonsterCondition.ENFEEBLED_DAMAGE_PERCENT` (20)% less damage, the REDUCTION rounded up (3 -> 2,
  10 -> 8; `RuntimeMonster.effective_attack_power()`, min 0). Used by the monster attack dialog (which adds "(Enfeebled: damage reduced from N)") and
  the quest-log line. It applies in the monster phase of the round it was applied in (conditions last until the end of the monster phase).
- **Slowed (2026-10-06)** - the monster's speed is SET to `MonsterCondition.SLOWED_SPEED` (1) (`RuntimeMonster.effective_speed()`), shown in the
  monster attack dialog; nothing moves monsters yet.
- **Confused = an alternative activation (2026-10-06)** - instead of attacking, a Confused monster takes a **`MonsterAction`**
  (`scripts/MonsterAction.gd`, Resource): `action_name`, `text` (`{speed}`/`{damage}` are filled in by `shown_text()`), optional requirements
  `required_object` (a prop's reference name or mesh name on the board and visible - several separated by commas) and `min_monsters` (monsters
  alive), and a `weight`. A BASE template holds the list (`MonsterArchetype.confused_actions`, copied/signed/synced like the other fields,
  resolved to `RuntimeMonster.confused_actions`, saved in `to_dict`); **an empty list = the built-in `MonsterAction.defaults()`** (so existing
  templates work without migration): Retreat, What was I doing? (does nothing), Guard the gate (needs "gate"), Towards the tree (needs "tree"),
  Wander, Friendly fire (needs 2 monsters), Lunge no bite, Take cover (needs a pillar: tall/mini/medium). The template editor has a "Confused
  actions" list on base templates (name, needs prop, monsters >=, weight, text; "Add action", "Fill with defaults" copies the defaults in to edit).
  `MissionRuntime.pick_confused_action()` picks randomly (weighted) among the possible actions (`is_action_possible()`/`object_on_board()`),
  "What was I doing?" if none; `MissionPlayer._monster_action()` shows it in the monster attack dialog ("X is confused! / name / text", Continue +
  Interrupt, logged "Monster action"; no damage line, no Bloodseeker question); the interrupt handling is shared with attacks
  (`_show_monster_dialog()`). The table carries the action out (positions aren't tracked). **Friendly fire is resolved with the monster
  manage dialog below**: Interrupt, click the victim in the monster view, apply the damage.
  **Monster manage dialog (2026-10-06)** - clicking a monster in the M view (`MissionPlayer._unhandled_input()`, left click +
  `MonsterDisplay.monster_at()`) opens `MonsterManageDialog` (`scripts/MonsterManageDialog.gd`, modal like HeroesDialog): HP "x / max", an amount
  with **Damage** / **Heal** buttons, and a checkbox per condition (immunities shown disabled "(immune)"). For everything outside combat: hero
  abilities that damage a monster or apply conditions without an attack, friendly fire, corrections. Backed by `MissionRuntime.damage_monster()`
  (no weapon/defense roll/weakness; 0 hp = defeated + released), `heal_monster()` (capped at `max_hitpoints`), `add_condition()` (refuses immune/
  duplicates), `remove_condition()`; each change is logged to the quest log as "Monster". Works during an Interrupt (the monster view is shown).
  No voice command yet.
  **Not built**: variable conditions on actions (the library editor isn't tied to a mission's variables), other conditions' action lists.
- **Weapon attachments / secondary abilities (2026-10-06)** - premade `WeaponAttachment`s (`scripts/WeaponAttachment.gd`; premade list
  `AttachmentCatalog`, INVENTED placeholders) a weapon can carry (`Weapon.attachments`, max `WeaponAttachment.MAX_PER_WEAPON` = 2, none by
  default). An attachment has a name, where it fits (`hero_slot`, `weapon_index`, `weapon_type`; -1/"" = any - e.g. "Weapon 1 (sword) of Brynn"),
  the ability that can trigger = a `MonsterCondition` to apply, and a `chance_percent`. **Equipped at embark**: the loadout page has two
  "Attachment N" pickers under each weapon (only the ones that fit; the same one can't be picked twice on a weapon). **On every attack with the
  weapon each attachment rolls its chance** (`PlayerInteractionController.attack()`); a triggered one adds its condition to the attack's conditions
  (a monster immune to it resists, as for table-chosen conditions) and is listed in the outcome ("Attachment: ...") and the quest log; the weapon-choice
  screen lists a weapon's attachments. Saved with the weapon in `SaveGame.player_weapons`. Only "apply a condition" is a possible ability so far.
- **Dazed (2026-10-06)** - against a Dazed monster every weapon attachment's trigger chance is raised by
  `MonsterCondition.DAZED_ATTACHMENT_BONUS_PERCENT` (10) percentage points, capped at 100 (`WeaponAttachment.effective_chance()`); "Dazed" counts if the
  monster has it already or the table applies it with this very attack (unless immune); the triggered line notes "(Dazed +10%)".
  **Interpretation: +10 percentage points, not x1.1.**
**All seven predefined conditions now have an effect.** Still missing: the scripted (game-applied) conditions. Verified with a throwaway scene (12 dmg + new Exposed -> 14,
8 -> 9 rounding down, afflicted 4 damage, clearing, Doomed keeping Dazed, a defeat by affliction);
the Player-side dialog/round-loop hooks are compile-checked only.

**Monster attack properties + condition immunities (2026-10-05, branch
`feature/monster-attacks`)** - "eventually they must attack, so probably they need some additional
properties." All **data only - nothing uses the attack side yet** (monsters don't attack in the
Player). On `MonsterTemplate` (authored) -> copied onto `RuntimeMonster` by `register_monster()`:
`attack_power` (damage dealt, default 3; heroes will be able to defend against it - not built),
`attack_range`/`attack_reach` (same meaning as `Weapon.weapon_range`/`reach`, 0 = melee),
`attack_abilities` and `defense_abilities` (**one shared structure**, `MonsterAbility` Resource -
`ability_name` only for now; which list it sits in says which kind), `target_rules` (ordered
"preferred target" rules, `TargetRule` Resource - since turned into rule KINDS, see "Monster target rules" below), plus `condition_immunities`
(`Array[int]` of `MonsterCondition.Kind` - "a zombie can't be Confused, no brain"). Runtime copies of
the ability/rule lists are independent (`MonsterAbility.copies()`/`TargetRule.copies()`) so a spawned
monster can't mutate the template; `RuntimeMonster.to_dict()/from_dict()` carry all of it for saves
(older saves default: power 3, range 0, no abilities/rules/immunities). Authoring: `MonsterPropertiesDialog`
(now scrollable, 440x760) got a "Condition immunities" checkbox grid and an "Attack" section (Power, Range,
Reach, and three add/rename/remove name-list editors via `_add_name_list()`); `MonsterTemplate.summary()`
shows "Atk N". **Condition immunity is enforced**: `resolve_attack()` refuses an immune condition (not
added to the monster) and returns it in `conditions_resisted`; the outcome shows an "Immune to: Confused"
line under "Applied:" and the quest-log text a line too. Condition immunities are NOT secret (unlike
damage-type immunities): the combat view's Conditions dialog shows them disabled and marked "(immune)"
(cfg `monster_condition_immunities`), so they can't even be picked; the `resolve_attack()` refusal
remains as a safety net. Verified with throwaway scenes (template->runtime copy, independent lists, dict
round-trip, dialog add/remove rows, Confused refused while Exposed applies and boosts); dialog
look not seen rendered.

**Reusable monster templates (2026-10-05, branch `feature/monster-templates`, first try)** - "monsters
are becoming quite complex... offer some sort of template functionality... reusable over levels."
**Naming**: the UI says "Monster Template", but the class is **`MonsterArchetype`** because
`MonsterTemplate` already means ONE monster a SPAWN_MONSTERS effect creates. A `MonsterArchetype` (Resource)
pins: `name_prefix`/`name_postfix` (verbatim - include the spaces: "Shady " + John + " of the
Shadowguild"), `weaknesses`/`resistances`/`immunities`, `condition_immunities`, `attack_abilities`/
`defense_abilities` (MonsterAbility), and level scaling tables `attack_scaling`/`defense_scaling`
(`Array[LevelValue]`: `min_level`..`max_level` INCLUSIVE -> `value`; `LevelValue.lookup()` = highest matching row,
-1 = pins nothing at that level). **Storage**: a shared library of `.tres` files in user data
(`user://monster_templates/<name>.tres`, `MonsterArchetypeLibrary` - static `names()/load_template()/
save_template()/delete_template()/key_for()`), edited by `MonsterTemplateEditor` (Window, File menu "Monster
Templates…" in `CreatorSaveLoad`; **full screen since 2026-10-31** via `FullScreenWindow` with a Close button in its header; list + New/Delete; form for every pin incl. scaling rows and a "preview at
level" readout; **every edit is written to the library straight away**, a rename = save under the new key + remove
the old file; not tied to the mission so no undo history). **Attaching**: `MonsterPropertiesDialog` got a
"Templates" section (list with ×, a picker of library entries + "Add template") - attaching stores an
**embedded COPY** (`MonsterArchetype.deep_copy()`, hand-written so no resource paths survive; verified a saved
template does not reference the library file) in the new `MonsterTemplate.archetypes`, so a mission stays
self-contained - **but see "Updating monsters when a template changes" right below**: the library is kept in sync
with those copies. The same dialog gained `name_prefix`/`name_postfix` for the monster itself (the
"prefix/postfix as general monster properties" idea) and an "Effective (with templates)" preview
(`MonsterTemplate.resolved_summary()`). **Combining** (**superseded by "Base + additive templates" below for the numbers and
abilities** - `MonsterTemplate.resolve()`, used by
`MissionRuntime.register_monster()` and the preview): name prefixes/postfixes are simply ADDED (monster's own
first, then the templates in attach order); weakness/resistance/immunity/condition-immunity lists and
attack/defense abilities are MERGED (no duplicates; abilities compared by name); attack power, defense and **hitpoints** (hitpoints scaling added the same day, `hitpoints_scaling`) take
the HIGHEST of the monster's own value and each template's level-scaled value (the monster's `level` picks the
row). `RuntimeMonster` gained `name_prefix`/`name_postfix` (saved) and `display_name()` = prefix + base name +
postfix (so "Sir Shady Big John of the Shadowguild" shows everywhere - M view, dialogs, voice matching still works
word-by-word). Verified with a throwaway scene (library save/load/delete, two templates combined at level 3 ->
attack 6/defense 3, level 1 -> own values only, runtime + dict round trip, editor builds); the editor/dialog
look is not seen rendered. **Decisions I made that are easy to change**: scaling rows are inclusive; own
name affix comes first; templates don't carry target rules or attack range yet; no template-in-template nesting; deleting a library
template doesn't touch copies already attached (a copy whose library entry is gone is simply left alone).

**Updating monsters when a template changes (same day, "the goal is to batch update monsters")** - the library is
the source of truth; copies are matched BY NAME and replaced when their content differs
(`MonsterArchetype.signature()`). `MonsterArchetypeLibrary.sync_templates(templates, apply)`/`sync_mission(mission,
apply)` (`apply = false` just counts) walk every monster definition in a mission
(`MissionData.collect_monster_templates()`: triggers, prop actions, the objectives DAG incl. optional objectives, and
effects nested in a Test's pass/fail branches). It runs: (1) **live, on every saved template edit** in
`MonsterTemplateEditor` - the monsters in the mission currently open in the Creator are updated as ONE undo step
("Update monster templates"; the editor gets `layered_map`/`operation_history` from `CreatorSaveLoad`); (2) **when a
mission is loaded in the Creator** (`CreatorSaveLoad._load_from()`, with a notice "Updated N monster template(s)...
Save the mission to keep the update"); (3) **batch: "Update all missions…" in the template editor**
(`MonsterArchetypeLibrary.update_missions_in("user://missions")` - loads every mission file directly in that folder
(not the backup sub-folder), syncs, saves the changed ones, reports "Updated N monster(s) in M mission(s)"; a mission
open in the Creator at that moment keeps its in-memory state - reload it). **The Player does NOT sync** - it plays the
copies embedded in the mission file, so a shared mission behaves as its author saved it even if a player's library
differs. So: edit a template -> open mission updates immediately; other missions update when you click "Update all
missions…" or next open them in the Creator and save. Verified with throwaway scenes (hitpoints scaling 40 -> 55
propagates through a trigger effect and one nested in a Test's pass branch; counts 0/2/0; batch over a temp folder
saved + reloaded 55); the editor/dialog UI not seen rendered.

**Base + additive templates (2026-10-05, branch `feature/monster-templates`)** - "make certain templates additive
while other count as base. A monster must always have a base template." `MonsterArchetype.kind` = `BASE` or
`ADDITIVE` (default BASE; chosen in `MonsterTemplateEditor`, library list marks each "(base)"/"(additive)").
A monster has ONE `MonsterTemplate.base_archetype` (embedded copy, null = legacy/none) plus any number of additive
templates in `archetypes`. **What each kind affects** (`MonsterTemplate.resolve()`):
- *Both kinds*: name prefix/postfix (own, then base, then additives, added); weaknesses, resistances, immunities and
  condition immunities (merged union - an additive can add but never remove); hitpoints/attack/defense via the level
  tables (below).
- *Base only*: attack range + reach, attack abilities, defense abilities, target rules (an additive's are ignored, "for
  now"; the editor hides those sections for additive templates). The monster's own extra abilities/rules/lists still merge in.
- *Numbers*: `final = base(level) + sum(additive(level))` per stat (`MonsterTemplate.STAT_TABLES`: hitpoints/attack/
  defense/**speed** -> `hitpoints_scaling`/`attack_scaling`/`defense_scaling`/`speed_scaling`). **Speed (2026-10-06)** = how far the monster can
  walk (tiles); defined by the base template's table like the others (a base without rows gives 0 - not enforced), additives add/subtract,
  clamped >= 0; `RuntimeMonster.speed` (saved; older saves 0), shown in the template editor/preview, the properties dialog's effective
  summary and the monster attack dialog ("Damage 4 - melee - Speed 5"). Nothing moves monsters yet. A BASE table's value is the stat itself; an
  ADDITIVE table's value is ADDED and may be **negative** (`LevelValue.value` now -9999..9999). A level outside every row
  uses the **closest row by absolute distance** (`LevelValue.pick()`; ties -> highest value; replaces the old
  `lookup()`). An additive with an empty table adds nothing; a table with no rows contributes 0. Clamped: hitpoints >= 1, attack/defense >= 0. The old "highest wins" rule is gone.
  `resolve()` also returns `sources` (the per-stat breakdown) so the dialog preview reads "HP 24 = 18 (Wolf Pack) + 6 (Tough)".
`MonsterPropertiesDialog`: a "Base template" picker (BASE templates only, item 0 = none, with a red "every monster
should have a base template" warning while none) and "Additive templates" (ADDITIVE ones only); **with a base
attached the monster's own hitpoints/defense/attack/range/reach fields are hidden** (since removed entirely - see the
mandatory-base paragraph). The library sync now also
refreshes `base_archetype` (`_fresh_copy_if_stale()`), and `names_of_kind()` feeds the pickers. `register_monster()`
takes hitpoints/attack/defense/range/reach/abilities/target rules from `resolve()`. Existing library templates load as BASE
and anything already in `archetypes` now counts as additive (its table values are added). Verified with a throwaway scene
(L3 wolf 18 base + 6 additive = 24; level 8 -> closest row; level 0; negative additive clamped; no-base uses own values;
additive's abilities/range ignored; kind-filtered library lists; base sync; runtime values; both UIs build); look not seen.

**A base template is MANDATORY (2026-10-05)** - "enforce use of a base template... fix the mission files once, no
technical debt." Every monster has exactly one `MonsterTemplate.base_archetype`. The monster's own
hitpoints/defense/attack power/attack range/reach fields are **gone** (they were only a fallback): the base template
defines them, so give base templates all three scaling tables (a table with no rows contributes 0; hitpoints end up >= 1).
Enforcement: "Add Monster" in the spawn-monsters editor (ObjectivesDialog/PropActionsDialog) builds the monster via
`MonsterTemplate.create_with_default_base()` (first BASE template in the library) and refuses with an `OS.alert` when
the library has none; `MonsterPropertiesDialog`'s base picker item 0 "(choose a base template)" is disabled, so a base can
be swapped but never removed; `MissionRuntime.register_monster()` returns null without a base and `MissionPlayer.
_run_monster_spawn()` tells the table "No base template for: X - not spawned (fix the mission in the Creator)".
**Existing missions were upgraded once, by hand**: the monster spawn effects without a base were removed from
`DemoMission2.tres` in the real missions folder (2 effects; a backup copy of the file was kept outside the repo) - there is
deliberately NO migration code in the project (no load-time upgrade). Older files in `missions/backup` (autosaves) and old
saved games may still contain baseless monsters/removed fields; a baseless spawn there is simply refused at runtime.
`MissionData._effect_lists()` is the shared walk used by `collect_monster_templates()`. Verified (throwaway scenes) that
resolve works without own stats, the dialog builds with its disabled item, and the upgraded mission loads with 0 monsters.
**Minimal monster definition (same day)**: "in the monster creation view I expected only name, base template and additive
templates." `MonsterPropertiesDialog` now has only: name, **level** (kept - it is the input of the templates' scaling tables),
the required base template, the additive templates, and a read-only "Effective (with templates)" preview. `MonsterTemplate`
lost every other own property (weaknesses/resistances/immunities, condition immunities, name prefix/postfix, extra attack/defense
abilities, target rules) - they only come from templates now; `resolve()` starts empty and merges base then additives.
(`RuntimeMonster` still carries the resolved values.) The dialog is rewritten (~200 lines, was ~480).

**Monster target rules (2026-10-05, branch `feature/monster-targeting`)** - `TargetRule` is no longer a name: it has a
`kind` (`TargetRule.Kind`): **RANDOM** (a random hero), **RETALIATE** (the hero that most recently attacked this monster),
**JUMP** (the hero whose weapon has the longest `weapon_range`, ties random), **TANK** (the hero whose weapon does the most
`damage`, ties random), **SUPPRESS** (the hero that has attacked the most, ties random). A base template holds an ORDERED list of
them (`MonsterArchetype.target_rules`; the template editor has a kind picker per row with a tooltip, up/down and remove);
`MonsterTargeting.choose_target(monster, roster, hero_weapons, hero_attacks_made, rng)` (pure, static) tries them in order, the
first that finds a hero wins, otherwise a random hero (-1 only for an empty roster). Jump/Tank look at the best of a hero's two
weapons. Retaliate needs the attacker to still be in the roster; Suppress needs someone to have attacked, else the next rule
decides. **New tracking** (it did not exist): `RuntimeMonster.last_attacker` (hero slot, -1 none; saved in `to_dict`) and
`MissionRuntime.hero_attacks_made` (slot -> count; saved in `SaveGame.hero_attacks_made`), both set by
`resolve_attack(..., hero_slot)` when an attack is confirmed (`PlayerInteractionController` passes the slot).
`MissionRuntime.choose_target(monster, roster, hero_weapons)` is the entry point. **Not wired into any monster turn yet**
(monsters don't attack in the Player). Interpretation to confirm: "suppress - attack the hero that is attacked the most" was
read as "the hero that ATTACKS the most". Verified with a throwaway scene (each rule, fallthrough, ties spread, empty roster,
tracking + dict round trip, editor row builds).

**Hero wounds + more target rules (2026-10-05, branch `feature/monster-targeting`)** - hero hit points are physical and NOT
tracked; what the game tracks is **wounds**: when a hero drops to zero the table reports it (the **"wound hero" action**).
1 wound = Wounded, 2 = Heavily wounded, the **third wound loses the game**. State: `MissionRuntime.hero_wounds` (slot -> count,
`HERO_WOUND_LIMIT` = 3, `wound_count()`, `wound_hero(slot)` -> new count, static `wound_label(count)`), saved in
`SaveGame.hero_wounds`. UI: the Party menu's **"Heroes"** item (was a mock) opens `HeroesDialog` (portrait, name, wound state,
a "Wound" button per hero; closes and emits `wound_requested`); `MissionPlayer._wound_hero(slot)` asks for confirmation (a
third wound warns that the game will be lost), adds the wound, updates the portrait markers
(`PlayerInteractionController.refresh_wounds()` - a red/orange "✚" per wound at the top-right of each portrait), logs "Wound"
to the quest log, and on the third wound ends the game through `_handle_game_over()` with a synthetic LOSE objective
("<Hero> was wounded a third time."). No voice command yet. **Benefits (2026-10-22, group B part 1)**: `TrinketBenefits` (`scripts/TrinketBenefits.gd`, never instantiated) = the list of benefits handed out by Wanderer's Stone, Fae Crystal and Horn of Courage (user-defined, resolved at the table, only reported in a popup): BASIC = Heal 2, Prepare a card, Focus 2 cards, Remove a single condition, Shift 1; ADVANCED = Heal 4, Prepare 2 cards, Remove all conditions of a given type, Remove all fatigue from a single card, Flip your hero card. `pick()` = 75% basic / 25% advanced; `pick(true)` = always advanced. **Wanderer's Stone** (global): in the "Time passes" dialog (`MissionPlayer._run_time_passes()`) every hero gets a displayed alternate benefit they may take instead of discarding 1 fatigue; "+" also gives the wearer's attacks Anemos and weapon damage +1. **Fae Crystal**: after the wearer's attack (`benefit` post effect in `PartEffectRunner.finish()`, popup with the combat view paused) there is a chance of an extra benefit - 30% ("sometimes") / 50% ("often" on "+"); the percentages are my numbers for the words in the card text. **Horn of Courage** (`MissionPlayer._horn_of_courage()`, after the Wound dialog, not for the third wound that loses the game): another hero (random, not the wounded one) receives an ADVANCED benefit; on "+" the wearer receives one too. Compile-checked, the 75/25 split and the spec data run headlessly; the popups were not seen. Ironbound Rune is done: unique injuries (see below) and, on "+", the wearer's attacks gain Terros and weapon damage +1. **Mage-Sight Goggles** (`MissionRuntime.interaction_boon()`, called by `PlayerInteractionController._offer_actions()` after a prop action has fired and its effects ran; a cancelled choice does not count): the wearer's FIRST fired action each round (`hero_interactions_round`, cleared with the monster phase, saved) has a 30% / 50% ("+") chance of an additional action, reported in a popup (my numbers for "sometimes"/"often"). **Undying Skull** (`MissionRuntime.skull_kill` -> `MissionPlayer._on_skull_kill()`): the first (first or second on "+") defeat of an enemy TYPE (figure folder) by a wearer gives a unique recipe - `CampaignState.pick_skull_recipe(slot)` = the most expensive weapon / B / C recipe (new card or an upgrade; not rune, armor, trinket, potion) for a weapon type the wearer uses that the party does not own; counted per type for the whole campaign (`trinket_counters["TRINKET10_ID:<folder>"]`), saved at once so a lost mission still counts, the recipe goes straight into `owned_recipes` and a popup names it ("no recipe left" if none); outside a campaign the count is per mission and the popup only names the recipe. All of group B is now built. Headless-checked (kill signal for the wearer only, counters, recipe choice per hero, goggles first-action counting); popups not seen.
**Injuries (2026-10-22)**: `Injuries` (`scripts/Injuries.gd`, never instantiated) holds the game's 10 injury card names (the effects are on the physical cards, resolved at the table): NORMAL = the single-word ones (Cautious, Slowed, Tired, Frustrated, Frantic, Hesitant, Cauterization), UNIQUE = Hardened Skin, Heavy Heart, Heavy Hands. `MissionPlayer._apply_wound()`: the FIRST wound picks a random normal injury (`MissionRuntime.give_injury(slot)`, remembered in `hero_injuries`, saved in `SaveGame.hero_injuries`) and the Wound dialog tells the hero to put that card in their play area; the SECOND wound tells them to flip it (to its major side); the third still loses the game. A hero wearing the Ironbound Rune (`Injuries.UNIQUE_TRINKET_ID` = TRINKET5_ID, "when you are wounded, you gain a unique injury") draws from the unique ones instead - the rest is the same. Headless-checked (pools, wearer, ownership); the dialog text was not seen. **Six more `TargetRule.Kind`s** (appended, so saved values keep
their meaning): **FOCUS** (the hero the monsters targeted the most, pile on), **SPREAD** (targeted the least), **FIXED_HERO**
(`TargetRule.hero_slot`, hero picker shown in the template editor for that kind), **CASTER** (a hero with a magic-damage weapon,
`Vulnerability.is_magic`), **FINISH** (the most wounded hero; nobody wounded -> next rule), **FRESH** (the least wounded).
`MonsterTargeting.choose_target(monster, roster, context, rng)` now takes ONE context dict ("weapons", "attacks_made",
"times_targeted", "wounds") instead of separate args; `MissionRuntime.choose_target()` builds it and RECORDS the pick in the new
`hero_times_targeted` (saved in `SaveGame.hero_times_targeted`). Still NOT wired into a monster turn. Not built: Weakest/Nearest
(hit points / positions aren't tracked), wound-related variables for mission conditions, a "wound hero" mission effect.
Verified with a throwaway scene (each new rule + fallthrough, wound counts 1/2/3 + labels, targeting recorded, rule dict round
trip, HeroesDialog rows + wound signal, portrait badges, editor hero picker); the dialogs/badges are not seen rendered.

**Monsters attack (2026-10-05, branch `feature/monster-attacks-turn`)** - the monster phase has a real monster turn: after
`_apply_affliction()`, `MissionPlayer._run_monster_attacks()` lets EVERY live monster with `attack_power > 0` take its turn in registry
order (`_monster_attack()`); with no monsters alive the old `darkness_phase_duration` pause remains. **Modelled on the real game, which
only shows damage and range**: a plain dialog - `PlayerDialog.ask_monster_attack(cfg)`, the normal box with the monster's FLAT MODEL on
top (`_attack_preview`, a `CombatMeshPreview`, data from `MonsterDisplay.preview_data(folder)`) and the text "Wolf (Yellow chip) attacks
Chance! / Damage 4 - melee|range N, reach / <abilities>" - NOT the combat view. The app does not work out the attack (the table does;
positions and hit points aren't tracked). Two buttons (voice too): **Continue** (the attack is resolved) and **Interrupt**. The target
comes from the monster's target rules (`MissionRuntime.choose_target()`, which records `hero_times_targeted`); each attack is logged as
"Monster attack". **Interrupt puts the PLAYERS back in charge** (`MissionPlayer._interrupt()`): the darkness dim and End Phase button are
hidden, the monster view is shown (a hero can be dragged onto the monster as usual) and a **"Resume monster attack"** button (a
signal-less duplicate of the End Phase button) waits; nothing else is automated - the players attack the monster, **wound a hero from
the Party menu's Heroes (the wound hero action)**, etc. On resume everything is restored; a monster defeated meanwhile never attacks (quest
log: "defeated during an interrupt before it could attack"); **a hero wounded meanwhile ends only THAT monster's turn** (`_total_wounds()` is
compared before/after the interrupt; quest log "wounded a hero - its turn is over") and the monster phase simply continues with the NEXT monster
(only a third wound ends the game); otherwise the same dialog returns. **Feedback only when an ability needs it**:
`MonsterAbility.behavior` (`MonsterAbility.Behavior`: `NONE` flavour only, and **`ATTACK_AGAIN_ON_DAMAGE`** - the "Bloodseeker" idea) - after
Continue, a monster with that ability triggers the question **"Did X deal damage to Y?"** (yes/no); Yes -> it attacks again, re-choosing its
target, at most `MissionPlayer.MAX_ATTACKS_PER_TURN` = 3 attacks per turn (the dialog marks "(attacks again)"). Abilities are listed in the
dialog with their behavior; `RuntimeMonster.has_attack_behavior()`; saved in the ability dict; the template editor has a behavior picker on
each ATTACK ability row (defense abilities have none yet; `signature()` includes it). The earlier no-damage/damage/wounded buttons, the
defense-successes dialog, `MissionRuntime.monster_attack_damage()` and the game-over return plumbing of the monster turn were removed.
Not used yet: defense-ability behaviors, conditions that should affect attacking (Dazed/Slowed/Confused/Enfeebled are unimplemented), monster
movement, the monster's `attack_range` beyond being shown. Verified: the dialog with a real wolf model (button + voice answers); the
`_monster_attack`/`_interrupt` flow was not run in a Player session.

**Monster turn screen (2026-11-23)**: `PlayerDialog.ask_monster_attack()` now shows `MonsterTurnView` (`scripts/MonsterTurnView.gd`), built after the original game's activation screen: the monster's flat model big on the left; on the right the MONSTER's name over the game's `Underline` and a panel framed with the game's `9Slice_2` IN THE COLOUR OF ITS CHIP (frame tinted, a dark-to-chip gradient inside - like the game, the colour tells the table which figure acts) holding "Target: <hero>", what it does in gold (the activation ability's name - `MissionPlayer._attack_turn_cfg()` splits "Name: rules" - or the tactic / confused action name), the rules text (icon tags become icons) and the game's `Icon_Movement` / `Icon_Range` / `Icon_Damage` with the numbers (green above the monster's normal value, red below; no range for a melee monster, like the game), and Interrupt / Continue buttons (on the game's small `Button1_Small`, tinted orange) lined up under the panel's left and right edges; the whole screen was scaled down once (2026-11-23, "too wide and big"), and the monster cards (`MonsterTabCard.CARD_SIZE`) went from 156x81 to 128x66. Placeholders `models/ui/turn_*.png`, mapped in `OfficialAssetMap`. The callers build the dictionary with `MissionPlayer._turn_cfg()` / `_turn_stats()` / `_tracked_cfg()` (title, chip, target, action, text, stats). With `dim` off (the app moves the monster; its path is on the map) the model is left out, the panel sits on the right and only that side is darkened, and the map stays usable. Rendered in a real window (full and path mode); not seen inside a running mission. The old in-box model preview (`_attack_preview`) is gone. **Camera during a tracked monster phase (2026-11-23)**: when the app moves the monsters (and "auto camera" is on), `_run_monster_attacks()` remembers the map camera's view, `_frame_path()` GLIDES it to each monster's path in turn (`FreeLookCamera.view_for()` / `glide_to_view()`, `PATH_GLIDE_SECONDS` 0.6, sine ease; looking down ~50 degrees (`PATH_VIEW_HEIGHT` 1.2), zoomed to the path (`PATH_VIEW_MIN`..`MAX` 7-18); the view shifted so the path's middle sits at (`PATH_SCREEN_X` 0.23, `PATH_SCREEN_Y` 0.55) of the screen - in this mode the turn screen leaves out the model, sits on the right from `MonsterTurnView.PATH_PANEL_LEFT` (0.45) and only darkens that side, so the path shows next to it) and afterwards it glides back to the remembered view (instant in a debug fast start). The framing math was checked in a real window (the point lands at 0.5 / 0.8 of the screen, the glide back ends exactly where it started); not run in a mission. **Top-down + see-through (2026-11-24)**: the camera now looks nearly straight down on the path (`PATH_PITCH` -1.5, the free-look limit; it keeps its compass direction), zoomed by `MissionPlayer.path_view()` (static, testable) so the path's box in the screen's directions plus `PATH_MARGIN` (3 squares of surroundings) fits `PATH_FIT_WIDTH` 0.38 x `PATH_FIT_HEIGHT` 0.8 of the screen, never closer than `PATH_MIN_SQUARES` (14 squares from top to bottom of the screen; was much too close for overview at first), at most `PATH_VIEW_MAX` 90; then `_useful_centre()` slides the view (the path kept fully in the free part with a square of room) to the spot that shows the most squares of the board (`PositionBoard.board_squares()`, revealed floor) in the free part (`PATH_VIEW_FILL` 0.85 of the height; a 21x21 grid of tries, `USEFUL_STEPS`; ties go to the place nearest the path), so a monster at the edge of the map does not get a half-empty view - rendered on the fork tutorial map with a path in its corner, its middle at (`PATH_SCREEN_X` 0.225, `PATH_SCREEN_Y` 0.5). Then `PositionBoard.see_through(camera, path, size)` casts rays from the camera to the middle and four corners of every path square (0.35 above it) and every prop / floor tile they pass through (prop and floor grids; up to 8 per ray; never the floor tiles the path squares lie on (at the square's own level - a floor at ANOTHER level that blocks the view, e.g. a raised floor above the path, is still made see-through) nor a stair / bridge / statue the path goes over, `WALKED_ON_PROPS`) is taken off its GridMap and shown as a transparent copy (alpha 0.22, own material copy per surface, no shadow); `restore_see_through()` puts them back - called by `clear_path()` (so when the turn dialog closes) and by itself as soon as the camera moves (`_process()` compares the camera transform). With "auto camera" off the see-through still happens from wherever the camera is. Checked with a scene test (a tree between the camera and the path turns into a ghost and comes back) and a top-down render of the fork tutorial map; not played in a mission.

**Phase banners (2026-10-06, branch `feature/phase-banner`)** - "a clearer separation between the monster and player phase; in the real
game the phase name is shown big, fades out, and a sound is played." `PhaseBanner` (`scripts/PhaseBanner.gd`, a click-through full-rect
Control, built by `MissionPlayer._ready()` as a child of the CanvasLayer and moved to the front each time it shows) puts the phase name
(upper-case, 96pt, outlined, coloured) across the middle of the screen on a dark band: fades in 0.3 s, holds 1.1 s, fades out 0.9 s
(`FADE_IN_SEC`/`HOLD_SEC`/`FADE_OUT_SEC`) while a sound plays. `show_phase(text, color, sound)` is fire-and-forget; the `finished` signal
fires after the fade-out. **"Player Phase"** (light blue, `PhaseSounds.player_phase()`) is shown from `_show_player_phase_ui()` (so also
after resuming a save) without waiting; **"Monster Phase"** (red, `PhaseSounds.monster_phase()`) is shown at the start of the darkness phase
and AWAITED (`await phase_banner.finished`, ~2.2 s) before affliction/monster attacks, so the first monster dialog never lands on top of it.
The HUD phase label now says "Monster phase" (was "Darkness phase..."). **Sounds are generated in code** (`PhaseSounds`, 22.05 kHz 16-bit mono
`AudioStreamWAV`, built once and cached, ~0.1 s): a bright bell (523 Hz, harmonic partials) and a low gong (98 Hz, inharmonic partials, slow
tremolo) - the project ships no copyrighted audio; there is no override mechanism for real game sounds yet. Verified headlessly (sounds built,
non-silent, banner shows/finishes in ~2.1 s and ends hidden/on top); the look and the actual sound were not heard/seen.

**Dialog sizing**: `MonsterTemplateEditor` and `MonsterPropertiesDialog` open with `popup_centered_clamped(preferred size, 0.9)`
(820x720 / 440x760 at most, never more than 90% of the game window) and have a small `min_size`; their forms scroll.
**Scaling rows**: "Add row" in the template editor continues the table - the new row starts after the highest existing max level
(level 1 in an empty table) and spans two levels (1-2, 3-4, 5-6...), instead of the old 1-99.

**Slide-in (same day, "make the models slide in from the side")**: on entering the
choice stage `_slide_in_choice()` tweens both previews' `offset_left`/`offset_right`
from +-half a screen width to 0 (`CHOICE_SLIDE_SEC` 0.55, cubic ease-out, the right
one `CHOICE_SLIDE_STAGGER_SEC` 0.12 later) and fades each weapon's text in at ~60% of
the slide. **The combat (successes) stage slides the same way** (`_slide_in_combat()`:
hero from the left, monster from the right by 0.55 of the screen width, the whole
`_ui_layer` fading in at ~60%); both go through the shared `_slide_in(distance,
fade_in)`. `configure(cfg, animate = true)`; the outcome doesn't re-slide (it reuses the open
view; with a spoken roll the view is opened via configure() and does slide). The tween lives on offsets, so `_reset_art_offsets()` (called by
`_anchor_art_for_combat()`) must zero them again for the other stages. Compile-checked
only, not seen.
The stage layers: `_art_layer` (previews, all stages), `_ui_layer` (stats/picker/
buttons/bottom columns, combat only), `_choice_layer`;
`PlayerDialog._ensure_combat()`/`_enter_combat_view()`/`_leave_combat_view()` are
the shared plumbing. Between stages the view is hidden and re-shown in the same
frame (no flicker expected). Compile-checked only (`--headless --path . --import`
clean), not seen rendered - tune `CHOICE_CAMERA_SCALE`, the click-target offsets
and font sizes after a real look.

**Damage-type icons (2026-09-26)**: the text boxes are replaced by icons (`Vulnerability.icon(kind)`, kind < 0 = the red "?" `Icons_Unknown`, used for undiscovered weaknesses/resistances/immunities). Dummy placeholders ship in `models/icons/damage_<kind>.png` (labelled diamonds, same sizes as the real sprites) mapped in `OfficialAssetMap` to the game's `Icons_Pierce/Slash/Crush/Lumos/Aquos/Ignos/Mortos/Terros/Anemos/Unknown` (found under `assets/d3/glossaryterms/damage/mainterms/damage types/`, Sprites; fetched by the normal import script - 58/58 now). The game ALSO has `Icons_Fortunos/Toxos/Umbros/Vigos`, which our `Vulnerability.Kind` doesn't have. Rest of the view is still Placeholder look (flat colours, no game art, glyph stand-ins for icons; the croptops are the wide crop images, not the game's full-body art). Verified headlessly (builds, arrows, voice answer confirms, property sections/"?" counts); layout not seen rendered.

**Save/Load games (2026-09-27)** - "dumping the game state is enough": no
separate action-log/event-tracking mechanism was built, because most of a
Player session's progress is ALREADY tracked, for free, by how this codebase
already works - every MissionData the Player uses is mutated IN PLACE all
through play (a fired MissionTrigger's `already_fired`, a used PropAction's
`already_used`, a reached MissionObjective's `already_achieved`, a
MissionGroup's `visible` once revealed, a removed/moved prop/tile's own
entry - see each field's own doc). So a save just embeds the LIVE mission
resource as-is (`SaveGame.mission`, a real sub-resource, not a path) and all
of that comes along automatically through the ordinary ResourceSaver/
ResourceLoader round trip `MissionIO.save_mission()`/`load_mission()`
already use for a mission file itself.

**`SaveGame`** (`scripts/SaveGame.gd`, a plain `Resource`) only adds what
genuinely lives OUTSIDE the mission: `current_round`/`current_checkpoint`
(the checkpoint stored as a plain int, not the enum type, to keep this
resource simple), `player_roster`/`player_weapons` (the chosen party -
`Weapon` is already a `Resource`, embeds directly), `runtime_variables`
(`MissionRuntime.get_variables_state()`/`load_variables_state()` - a plain
copy of its `_variables` dict, custom values + builtins), `monsters` (the
live monster registry - see RuntimeMonster's own entry below for why this
is `Array[Dictionary]` not `Array[RuntimeMonster]`), `current_objective_ids`
(which DAG branch is currently active - see below), and `journal_entries` -
literally `Journal.entries` copied verbatim, since the quest log was
ALREADY nothing more than a plain replay list (`{round, title, pages}`
dicts, see that class's own entry above) - no second mechanism needed, "do
we already have that in a list" was exactly the right question.
`MissionIO.save_game()`/`load_game()` mirror `save_mission()`/`load_mission()`
exactly (same mkdir-if-missing, same `CACHE_MODE_IGNORE` reasoning).

**`RuntimeMonster` gained `to_dict()`/`from_dict()`** (2026-09-27) - it's
`RefCounted`, not a `Resource`, so it can't be embedded directly in a
`Resource`'s exported field the way `Weapon`/`MissionData` can; a save
carries a plain `Dictionary` per monster instead (`_int_array()` copies a
save's untyped-Array-back-from-disk values into a real `Array[int]`, since
nothing guarantees Godot preserves `Array[int]` typing through a generic
`Dictionary` value on a round trip).

**`MissionRuntime.restore_monsters(dicts)`** (2026-09-27) replaces the live
registry wholesale and RE-DERIVES `_next_monster_number` from the restored
ids (`"monster_N"`, taking the max `N + 1`) rather than adding a separate
save field for it - a monster spawned after loading can never collide with
one that already existed. Fires `monsters_changed` so the M view picks it
up. **`get_current_objective_ids()`/`load_current_objective_ids()`**
(2026-09-27) convert `_current_groups` (the DAG traversal frontier - which
node(s) are currently "current" candidates) to/from `MissionObjective.id`
strings, since a save can't embed direct object references across a
reload the way live memory can (a fresh `MissionData` load produces
entirely new `MissionObjective` instances) - resolved back via the new
**`MissionData.find_objective_by_id(id)`** (a cycle-guarded BFS from every
root, same traversal shape `ObjectivesDialog.gd`'s own `_rebuild_graph()`
already uses for this DAG). A group that resolves to nothing (e.g.
authoring changed since the save) is dropped rather than left empty; if
everything drops, the roots-only seeding `_init()` already did is left in
place instead of being cleared to nothing.

**`MissionPlayer._ready()` branches on `GameState.load_save_path`** (new,
alongside the existing `current_mission_path` - consumed/cleared the moment
it's read, same one-shot handoff shape) instead of always loading a fresh
mission and running Embark: when resuming, `player_roster`/`player_weapons`/
`current_round`/`current_checkpoint` come from the save, `MissionRuntime`'s
variables/monsters/objective-frontier are restored right after construction,
`journal.entries` is restored, and the flow skips straight to
`_show_player_phase_ui()` (see its own entry right below) - the starting-group
reveal loop and the fresh-game `BEFORE_PLAYER_PHASE`/`PLAYER_PHASE` checkpoint
fires are skipped (both already fired earlier THIS round, before the save
happened; refiring either would double-fire its triggers for the same round
transition).

**`_enter_player_phase()` split into checkpoint-firing + UI, same day,
closing out a real limitation rather than just gating around it** - it used
to do both `await _advance_to(PLAYER_PHASE)` AND the "table can now act"
screen state (phase label, hide the darkness overlay, enable End Phase) in
one function, which was the ONLY way to reach that screen state - so a
resumed save had no way to show it without ALSO refiring the `PLAYER_PHASE`
checkpoint a second time for a round transition that had already happened.
The user's first suggestion was "disable the Save button unless at a safe
point" - investigating what a real safe point would even mean under the OLD
code found there wasn't one: `current_checkpoint` stays `PLAYER_PHASE` for
the entire round while the table acts, so ANY resume during that whole
window would have hit the refire, not just some narrow moment within it -
gating the button couldn't have found a safe window to allow, it would have
meant disabling Save for nearly the whole game. The actual fix instead:
`_show_player_phase_ui()` (new) is just the checkpoint-independent screen
state; `_enter_player_phase()` is now `_advance_to(PLAYER_PHASE)` +
`_show_player_phase_ui()`, and resume calls `_show_player_phase_ui()`
directly - removing the double-fire risk outright rather than narrowing it.

**A DIFFERENT, genuine safe-point need was found in the same
investigation and IS worth gating on**: resume unconditionally jumps
straight back into Player phase for the saved round - it has no way to
resume mid-Darkness-phase or mid-checkpoint-transition. Saving during any
checkpoint other than `PLAYER_PHASE` (`AFTER_PLAYER_PHASE`/
`BEFORE_DARKNESS_PHASE`/`DARKNESS_PHASE`/`AFTER_DARKNESS_PHASE`) would
silently skip the rest of that round's resolution on reload - a real
correctness gap, not a double-fire risk. `PlayerHud.set_save_enabled(bool)`
(new) disables the Gear menu's "Save" button (starts disabled) outside
Player phase; `MissionPlayer._advance_to()` calls it with
`checkpoint == RoundCheckpoint.Checkpoint.PLAYER_PHASE` on every checkpoint
change (covering the fresh-play path), and `_show_player_phase_ui()` also
calls it directly (covering resume, which doesn't go through
`_advance_to()`). Verified headlessly: starts disabled, `set_save_enabled(true)`/`(false)` toggle the button correctly.

**`MissionPlayer.save_game()`** (the Gear menu's "Save" item, now real -
`PlayerHud.save_requested`, replacing its old mock) builds a `SaveGame` from
everything currently live and writes it to
`user://saves/<mission_name>_<timestamp>.tres` (zero-padded
`YYYYMMDD-HHMMSS`, same Windows-filename-safe reasoning
`CreatorAutosave.gd`'s own timestamp already uses) - a deliberate, kept
snapshot, no rotation/pruning (unlike that autosave system - a game save is
something the player chose to keep, not a safety-net copy). `MainMenu.gd`
gained a **"Load Game" button** + a second `FileDialog` (`%SaveFileDialog`,
rooted at `user://saves/`) alongside the existing "Play Mission" one (rooted
at `user://missions/`) - picking a file sets `GameState.load_save_path` and
opens the Player exactly like picking a mission does with
`current_mission_path`.

**Fresh-install `FileDialog.root_subfolder` bug, found and fixed the same
day**: `root_subfolder` is validated at SCENE DESERIALIZATION time (before
any `_ready()` runs) - `FileDialog.root_subfolder` errors
("must be an existing sub-directory") if that folder doesn't exist yet,
true for BOTH `user://missions/` and the new `user://saves/` on a
genuinely fresh install (confirmed the hard way: `MainMenu.tscn` itself
failed to load headlessly the moment `user://saves/` didn't exist -
`user://missions/` had the identical latent bug, just never noticed since
every dev machine here had already saved a mission at least once).
`MainMenu._ready()` now creates both folders if missing and RE-APPLIES
`root_subfolder` on the already-instantiated dialogs afterward - a no-op
when the deserialization-time value already took, the actual fix when it
didn't (a startup `ERROR:` print from the initial failed deserialization
attempt is harmless noise on a first-ever run, same "benign engine noise"
tolerance as e.g. the Whisper addon's "Unsupported GPU" message elsewhere
in this doc).

Verified end-to-end headlessly (not just compiled): a full save -> disk ->
load -> new `MissionRuntime` round trip confirmed an achieved objective
survives (via the embedded mission), round/checkpoint/roster/weapon name
restore correctly, a custom variable's non-default value survives, a
monster's hp/discovered-weakness restores and a NEWLY registered monster
after loading gets a genuinely distinct id (no collision), the DAG frontier
resolves to the correct non-root node (not silently re-seeded to the
roots), and journal entries round-trip verbatim. **Not run in the actual
Player** - the Gear menu's "Save" click, the Main Menu's "Load Game" flow,
and the known mid-Player-phase re-fire limitation above are all unverified
in a real session.

**Save/Load bug fixed (2026-10-04): a loaded game did not restore the
revealed level/stage** - "our save functionality does not restore the level
visibility." Root cause was NOT the visibility flag (`MissionGroup.visible`
is `@export` and round-trips fine): `MissionPlayer.save_game()` put the
LIVE `mission` into `SaveGame.mission`, but that mission was loaded from a
mission file, so it still carries that file's `resource_path` - and
`ResourceSaver` writes any resource that has a path as an external
REFERENCE to that file, not an embedded copy. The save file contained no
mission data at all, just a pointer back to the pristine mission, so
loading it re-read the unmodified original: every revealed group went back
to hidden, and every other piece of "free" in-place progress this doc
describes above (`already_fired`, `already_used`, `already_achieved`,
removed/moved props and tiles) was silently lost too - only the parts
`SaveGame` stores itself (round, party, variables, monsters, objective
frontier, journal) survived, which is why the earlier "verified
end-to-end" round trip passed: it used a mission built in memory (no
path), which embeds. Fixed by saving `mission.duplicate(true)` (a
path-less deep copy - the live mission is untouched and keeps playing
normally). Verified with a throwaway scene reproducing the real flow (mission
written to a file, loaded back via `MissionIO.load_mission()`, mutated in
place, saved, reloaded): before the fix the save referenced the mission
file and `visible` came back `false`; after it the save embeds, and a
revealed group, a fired trigger and a removed tile all restore. (Saves made
before this fix contain only the mission reference - nothing to recover and not
a concern, no old saves matter.)

**EXPERIMENTAL: real hero meshes too, same day (2026-09-27)** - direct
follow-up question ("the heroes also have flat meshes, one for each weapon
it seems") led to checking, which turned up a REAL asset but a DIFFERENT
shape than assumed: heroes DO have a real rigged "flat" mesh (structurally
like Centurion's card - a bone armature, not a plain quad), but there is
only ONE per hero, not one per weapon - it only exists under `actii`;
`acti` has no equivalent asset at all (confirmed directly, not assumed -
`acti` only has the regular non-flat model + its own diffuse). So unlike
the crop image (genuinely one per act/weapon slot), both weapon slots in
the combat view reuse this SAME single mesh/texture - there's no per-weapon
mesh to bind. The rig also carries a "Weapon" bone/socket with nothing
attached to it - showing the actually-equipped weapon in-hand would need a
separate weapon-prop mesh rigged onto that bone, explicitly out of scope
for this pass (agreed with the user before building anything, rather than
silently reusing the mesh under the original "one per weapon" premise once
it turned out not to hold).

`CombatMeshPreview` (renamed from `MonsterCombatPreview` - it was already
fully generic, just misleadingly named after only one of its two now-real
uses) is reused as-is for both sides of `CombatView` - `_hero_preview`
alongside the existing `_monster_preview`, both driven through one shared
`_configure_preview()` helper. `HeroCatalog` gained
`flat_mesh_paths()`/`flat_diffuse_texture()`/`has_flat_mesh()`, mirroring
`MonsterDisplay`'s equivalents exactly (no per-monster rotation-correction
hook yet for heroes - not needed until one is actually seen mis-oriented).

**`import_hero_meshes.py`** (new, `convert_staged_hero_meshes.gd` its own
converter twin - own copies, not shared code with the monster versions,
same "each tool owns its own near-identical logic" convention already
established) - picking the RIGHT `SkinnedMeshRenderer` needed real care:
Syrus's own `actii` prefab has THREE of them - "Syrus" (his own body) plus
"Bird" and "Bird.Flame" (an unrelated companion creature sharing the same
prefab) - resolved by matching the MESH's own name against the hero's name
case-insensitively (a vertex-count fallback exists for any future hero this
doesn't hold for, untested since all 6 resolved by name). Texture
resolution checks BOTH `_MainTex` and `_Diffuse` keys (some materials -
any "Cloth" piece, and Syrus's own body - use `_Diffuse` instead of the
more common `_MainTex`, the same non-standard key Centurion's cloth
material also turned out to use). No multi-surface material splitting was
needed here (unlike Centurion) - every material on a given hero resolves to
the SAME single diffuse texture, confirmed for all 6, so the plain
`Mesh.export()` (no `material_names`) is enough.

Fetched for real against the actual game install: 6/6 heroes converted,
zero needing the vertex-count fallback. Verified headlessly: every hero's
`has_flat_mesh()` is true, `CombatMeshPreview.show_meshes()` renders the
mesh, and `CombatView`'s hero-side preview picks it up through
`PlayerInteractionController.attack()`'s `cfg` builder (which now checks
`HeroCatalog.has_flat_mesh()` the same way it already checks `MonsterDisplay.
has_flat_card()`). **Orientation fix, same day, follow-up report ("I see their bottom or
top")**: DATA-DRIVEN diagnosis rather than a blind guess - every hero's raw
AABB has Y as its SMALLEST extent while Z is consistently the LARGEST
(Chance: Y 0.0092 vs Z 0.0135/X 0.0146; Galaden: Y 0.0154 vs Z 0.0284/X
0.0221) - the exact same signature several monster plastic-pool rigs
already needed a -90-degree X pitch correction for (their real height baked
into local Z instead of Y - see `REAL_MONSTERS`' own `pitch_correction_degrees`
history). The flat MONSTER cards (Wolf, Harbinger, Centurion) do NOT show
this pattern - their smallest axis is a plausible card-thickness Z, no
correction needed - so this looks like a heroes-only issue, consistent with
heroes being genuinely rigged full-body models (like Centurion's card) while
most flat cards are simpler. `HeroCatalog.flat_mesh_rotation()`
(`FLAT_MESH_ROTATION_DEGREES = Vector3(-90, 0, 0)`, applied uniformly to all
6 - unlike monsters, every hero showed the identical pattern) is wired
through `PlayerInteractionController.attack()`'s `cfg["hero_flat_rotation"]`
into `CombatView._configure_preview()`'s hero-side call (previously
hardcoded to no correction) - `CombatMeshPreview.show_meshes()` already
supported this parameter, it just wasn't being passed for the hero side yet.
Verified headlessly that the rotation is actually applied and the camera
correctly reframes the ROTATED bounds (not the raw ones). **Still not
confirmed correct once actually rendered** - `-90` is the informed first
guess this project's own established pattern would predict, not a visual
confirmation; may need `+90` or further adjustment once seen, the same way
Wolf's own plastic-pool correction took three rounds before landing.

**NOT verified visually** - same caveat as the monster
side, nothing here has been looked at rendered yet.

**EXPERIMENTAL: real monster cards in the combat view, branch
`experiment/monster-flat-meshes` (2026-09-27)** - replaces the tab-image
crop on the monster side of `CombatView` with the game's own flat "card"
mesh + texture, rendered live in 3D, instead of a flat 2D image. Built in
three steps, per direct request, so the rendering mechanism was proven with
a known-good image before trusting a freshly-extracted mesh:

1. **Mockup**: `MonsterCombatPreview` (`scripts/MonsterCombatPreview.gd`, a
   `SubViewportContainer`) - a `SubViewport` (transparent background) with
   an orthographic `Camera3D` and no light at all (every material is
   UNSHADED - these are flat painted illustrations, not lit 3D props, so a
   light would only ever be a source of inconsistency between the mockup
   and the real card). `show_quad(texture)` builds a single unit quad sized
   to the texture's own aspect ratio - this is both the permanent Centurion-
   less-common fallback path AND what this step was proven with, using the
   existing crop texture with zero new asset dependencies.
2. **Fetch script**: `import_monster_meshes.py` extended to also stage each
   monster's flat card - see that script's own doc for the full story,
   condensed here: `find_flat_mesh_and_texture()` resolves the card by
   CONTAINER PATH plus a junk-name exclude list (`smoke`/`particle`/`glow`/
   `bg`/`background` for meshes, plus `diamond`/`rune`/`lava`/`circle` for
   textures) rather than a material-graph walk (tried first, unreliable for
   these nested prefabs - most sub-objects don't carry a usable container
   path at all). Confirmed against the real dump that this leaves exactly
   one correct mesh+texture pair per monster, with ONE deliberate
   exception: Fae's card is genuinely 3 separate mesh pieces (kept
   entirely, not merged), so `flat_mesh_paths()` returns however many
   pieces a monster actually has - usually 1, sometimes more.
   **Centurion is its own dedicated case, `stage_centurion_flat()`** - its
   card has no plain mesh at all through the generic path (a rigged
   `SkinnedMeshRenderer`, unlike every other monster's static quad), but
   turned out to be extractable properly rather than left on the crop
   mockup: ONE mesh with THREE submeshes/materials - confirmed directly
   from the renderer's own data, not guessed - "Regular_ID1_Body" (body,
   texture `Centurion_ID1_DiffuseMap`), "Regular_ID2_Wings" (wings, texture
   `Centurion_ID2_DiffuseMap`), "Regular_ID3_Cloth" (reuses the body
   texture) - and there is NO separate "rock" mesh/texture anywhere in this
   prefab at all (the miniature's plinth isn't part of this asset).
   Exported via UnityPy's `export_mesh_obj(mesh, material_names=[...])`
   (bypassing the plain `.export()` every other monster uses, which has no
   such parameter) - tags each submesh with a `g`/`usemtl` group name in
   the .obj text, which Godot's own native OBJ importer was CONFIRMED (a
   synthetic multi-group test through this exact staging/import/convert
   pipeline, before trusting it on the real asset) to split into a
   MULTI-SURFACE `ArrayMesh`, one surface per group, correctly by NAME even
   with same-named groups repeated (`["body", "wings", "body"]` - Godot
   keeps them as 3 distinct surfaces, doesn't merge same-named ones) and
   even with no real `.mtl` file present (the exporter only ever writes the
   `mtllib` reference line, never the file itself - Godot's importer prints
   a harmless "Couldn't open MTL file" warning and imports the geometry
   fine regardless, confirmed on the real Centurion mesh too, not just the
   synthetic test). `convert_staged_meshes.gd` was generalized from a
   hardcoded `mesh.obj` to converting EVERY `*.obj` in a staged folder
   (needed once flat cards started staging as `flat_0.obj`/`flat_1.obj`/...
   alongside the existing `mesh.obj`) - each becomes its own `<basename>.tres`.
3. **Render the mesh**: `MonsterCombatPreview.show_meshes(mesh_paths,
   default_texture, rotation_degrees_correction, surface_texture_overrides)`
   - one `MeshInstance3D` per piece, each surface gets
   `set_surface_override_material()` individually (not one uniform
   `material_override` - needed for Centurion's per-surface textures, see
   below), looked up by `ArrayMesh.surface_get_name()` against
   `surface_texture_overrides` (falling back to `default_texture` for any
   surface not listed - covers every monster except Centurion, where
   `MonsterDisplay.flat_surface_texture_overrides("centurion")` maps
   `"wings"` to its own separate texture file, `flat_diffuse_wings.png`).
   Camera framing is PER-MONSTER (`_frame_camera()` sizes the orthographic
   camera off that mesh's own combined AABB every time), so the wildly
   inconsistent raw mesh scale actually seen across monsters (confirmed:
   camera-fit sizes ranged from ~0.025 to ~13.7 across the 17, a ~500x
   spread) needs no manual normalization here the way the M-view grid's
   shared-world-space miniatures did - each card fills its own frame
   regardless of its absolute units, since only one monster is ever shown
   at a time.

**Card orientation (2026-11-04):** nine cards were authored lying down (thinnest axis Y, height along Z): berserker, doomcaller, golem, legionnaire, mercenary, reanimate, salamander, vampire, zealot; `FLAT_CARD_ROTATION_DEGREES` now pitches each by -90 (the mercenary also turned 180 degrees around the up axis; checked by eye in a dummy render of all 17 cards; +90 is upside down). Harbinger's pose is tilted by design and was left alone. The mercenary's "weirdness" (hollow helmet, parts of the back showing through) was NOT its facing but the depth-write problem again: monster cards were all drawn with `write_depth = false` (the layering fix for multi-piece cards), so every ONE-piece card had its back-facing triangles over the front. `MonsterDisplay.flat_write_depth(folder)` is now true for single-piece cards (all but bandit and fae), sent as `monster_flat_write_depth` to the combat view and the attack dialog; the 180 turn of the mercenary was taken out again. `MonsterDisplay` gained `flat_mesh_paths()`, `flat_diffuse_texture()`,
`flat_surface_texture_overrides()`, `has_flat_card()` (the ONE place "does
this monster have a real card" is decided - callers never special-case a
monster by name), and `flat_card_rotation()` (`FLAT_CARD_ROTATION_DEGREES`,
currently empty for every monster - a placeholder correction hook, same
"expect to fix these one at a time once actually seen" situation
`REAL_MONSTERS`' own `pitch_correction_degrees` went through, not yet
exercised since NONE of these cards have been visually confirmed correct
yet). `PlayerInteractionController.attack()`'s `cfg` builder now checks
`has_flat_card()` and sends either the flat-card keys or the old
`monster_image` crop key - `CombatView.configure()` routes to
`show_meshes()`/`show_quad()` accordingly, both going through the exact
same `MonsterCombatPreview` node either way.

Verified end-to-end headlessly across the full 17-monster roster: every
monster's `has_flat_card()` is true, every one's mesh(es) load with the
expected piece count (Fae: 3, Bandit: 2 - kept its 'Object001' piece
alongside the main body mesh since it doesn't match any junk-word,
uncertain what it actually is - everyone else: 1), Centurion's card comes
back with exactly 3 surfaces named body/wings/body, its wings surface
resolves to a texture file CONFIRMED byte-different from the body one (not
accidentally the same file twice), and the mockup quad path still renders
correctly. **Real correction, same day: heroes DO have two meshes after all**
("i the dumped object it looks fine, i can open blender and see two attack
meshes for vairix") - the earlier "only one flat mesh per hero" claim in
`HeroCatalog`/`import_hero_meshes.py` was WRONG, found by the user directly
inspecting the raw dump in Blender, not by anything caught in this
environment. The mistake: the first search only matched container paths
containing the literal word "flat" - acti's own mesh isn't named that
(e.g. it's just `"<hero>.fbx"`, not `"<hero> flat.fbx"`), so it was missed
entirely. Corrected: BOTH `acti` and `actii` have a real mesh + dedicated
texture per hero, exactly mirroring `slot_crop()`'s own weapon split
(index 0 = acti = Weapon 1, index 1 = actii = Weapon 2) - there was no
"heroes only get one shared mesh" limitation after all. One naming
exception found the same way: Chance's ACTI body mesh is internally named
"Meiyer", not "Chance" - recorded by hand in the new
`HERO_BODY_MESH_NAME_OVERRIDES` dict (`import_hero_meshes.py`), same
"can't be derived, only hand-authored" precedent as
`import_official_assets.py`'s own `HERO_PORTRAIT_CONTAINERS`.

Renamed the on-disk convention to avoid ambiguity with `MonsterDisplay`'s
own `flat_N.tres` ("N = piece of one card") - heroes now use
`weapon_<0|1>.tres`/`weapon_<0|1>_diffuse.png` under
`user://hero_assets/<hero>/`, since N here means a whole separate WEAPON-
slot mesh, never multiple pieces of one. `HeroCatalog.flat_mesh_paths()`/
`flat_diffuse_texture()`/`has_flat_mesh()` all gained a `weapon_index`
parameter to match. Re-fetched for real against the actual game install:
6/6 heroes, both weapon slots each, Chance's "Meiyer" override resolved
correctly. Verified headlessly that Chance's two weapon meshes are
genuinely different geometry (different AABBs), not the same mesh reused.

**Real per-hero weapon names applied the same day** (given directly by the
user: Chance = Gloves/Throwing Knives, Galaden = Swords/Bow, Brynn =
Warhammer/Sword, Vaerix = War Bell/Staff, Kehli = Hammer/Crossbow, Syrus =
Staff/Wand) - `WeaponCatalog.for_hero(slot)` (previously just returning the
whole generic catalog, explicitly built as "the seam for a predefined,
per-hero set later") now returns each hero's own real two-weapon pair via
`HERO_WEAPONS` (index-aligned with `HeroCatalog.HERO_NAMES`, position 0/1
matching Weapon 1/Weapon 2 - and, not coincidentally, the same acti/actii
split the meshes and crops already use). Damage/type/range are still
INVENTED placeholders guessed from each weapon's own name
(`_placeholder_damage()`/`_placeholder_types()`/`_placeholder_range()`) -
only the NAMES are real so far. The Embark loadout screen (`EmbarkDialog.
ask_loadouts()`) is unchanged in mechanism - it still shows two dropdowns
per hero populated from `for_hero(slot)` - but now defaults to (and only
ever offers) that hero's own real pair instead of the generic 8-item
catalog. **Weapon TYPES, not fixed named weapons, same day** ("categorize weapons
under the 'types' I gave... all swords should fall under the sword
dropdown... feel free to make some up for testing") - `WeaponCatalog`
reworked again: each hero's two slots are now fixed to a TYPE
(`HERO_WEAPON_TYPES`, the same names given directly - e.g. Brynn =
Warhammer + Sword), and each type has a pool of multiple INVENTED named
items (`WEAPONS_BY_TYPE`, e.g. Sword: Iron Longsword/Silverblade/Kingsbane) -
a type is a single GLOBAL pool shared by every hero who has a slot of it
(Galaden and Brynn both have a "Sword" slot and pick from the exact same
three swords, not separate lists). `type_of(slot, weapon_index)` returns
the fixed type for a slot; `weapons_of_type(type_name)` returns that type's
item pool. `EmbarkDialog.ask_loadouts()` reworked to match: each weapon
slot is now a small type-labelled column (a caption showing the fixed type
name, e.g. "Warhammer") with a dropdown offering only that type's own
items - the position (Weapon 1/2) and its type stay fixed per hero;
picking WHICH item fills it is the only free choice. `for_hero()` (the old
single-flat-pair accessor) is removed - callers now go through
`type_of()`/`weapons_of_type()` directly. Verified headlessly: the Sword
type resolves identically for both Galaden and Brynn, and a built
`EmbarkDialog` shows Brynn's Warhammer column with all 3 invented items and
a correctly separate "Sword" column for his second slot.

**Vaerix's Staff slot is a Spear (2026-10-13)** - `HERO_WEAPON_TYPES[3]` is now `["Spear", "War Bell"]` (the user: the starting item should be a spear, not the Crook'd Staff); the game's Spear weapon starts with `WEAPON_PART_A_SPEAR_1` (Riverwatch Spear). Staff stays for Syrus. `WeaponData.hero_types()` therefore lists Spear too: an existing campaign's starting set has no spear yet (its Problems list says so - open Starting equipment and use "Fill with the basic set" or tick one).

**Weapon 1/Weapon 2 order corrected for 3 heroes, 2026-09-28, follow-up
report ("weapons of galaden, bryn and vairix must swap")** - the acti/actii
assumption (index 0 = acti = Weapon 1) turned out backwards for these
three specifically, confirmed by the user checking the rendered result per
their own stated plan above. `WeaponCatalog.HERO_WEAPON_TYPES` swapped:
Galaden `["Sword","Bow"]` -> `["Bow","Sword"]`, Brynn
`["Warhammer","Sword"]` -> `["Sword","Warhammer"]`, Vaerix
`["War Bell","Staff"]` -> `["Staff","War Bell"]`. Chance/Kehli/Syrus were
NOT reported wrong, left unchanged. Compile-checked only (headless
`--import`, no script errors) - not re-confirmed visually after the swap.

**Fourth confirmed bug, same day, follow-up report ("the new meshes are
rotated badly again... in blender they also have a different orientation")**:
once acti meshes were added, the single shared `-90` pitch correction (only
ever calibrated against actii's own data) tipped every acti mesh onto its
back. Confirmed data-driven, not guessed, and matching the user's own
independent Blender observation: acti and actii are authored under
COMPLETELY DIFFERENT conventions - actii has Y as the smallest axis (needs
`-90`, as already established), while ACTI has Y as a full, substantial
dimension comparable to X, with Z consistently smallest - the same
"already correctly oriented, Z is a plausible depth axis" shape the flat
MONSTER cards have, needing NO correction at all. `HeroCatalog.
flat_mesh_rotation()` now takes `weapon_index` and returns `Vector3.ZERO`
for acti (0) / `Vector3(-90,0,0)` for actii (1) via
`FLAT_MESH_ROTATION_BY_WEAPON`, instead of one value for both. Verified
headlessly that each weapon index now resolves to its own correct value.

**Third confirmed bug, same day, follow-up report ("nope still looks
bad")** - the mipmap fix was real but not the dominant cause. The actual
one: `CombatMeshPreview._clear()` used `queue_free()`, which defers actual
removal to END OF FRAME - a SECOND `show_meshes()`/`show_quad()` call on the
SAME preview (any second attack, since `PlayerDialog` caches and reuses one
`CombatView`/`CombatMeshPreview` per side) added its new mesh while the
PREVIOUS one was still technically present and rendering for at least that
frame, overlapping it - CONFIRMED directly with a synthetic two-call test
(child count was 2 immediately after a second call, not the expected 1),
not just inferred from the symptom. This is the exact same bug CLASS
claude.md's own Hard-won lessons already documents for `ObjectivesDialog`'s
`GraphNode` rebuild (`queue_free()` + immediate re-add) - the general rule
there applies here too, just surfacing as an overlapping-mesh visual
glitch ("an additional/wrong texture") rather than a silent name collision.
Fixed with immediate `remove_child()` + `free()` instead of `queue_free()` -
re-verified the same synthetic test now holds at 1 child after any number
of repeated calls, including switching from a real mesh back to the
show_quad() mockup path. **Still not confirmed against the actual reported
screenshots** - this was diagnosed and fixed from a proven, reproducible
mechanism (not a guess), but this environment still can't render a frame to
compare directly against what was seen.

**Second confirmed bug, same day, follow-up report ("the others seem to
have additional/wrong texture applied. Do you apply two textures or
something?")** - NO, only ever one texture per hero/monster, applied
uniformly (confirmed by re-checking the actual data, not just asserted):
every hero's "second" material (Kehli's "Fluid", Galaden's "Cloth",
Vaerix's "Bell") genuinely shares the SAME diffuse image as the main body,
each sampling its own small, valid UV region - not a second texture file,
not mismatched UVs. The actual cause, found by looking at the real texture
files directly (cropped to the relevant region and viewed): these diffuse
textures are dense ATLASES packing many small hand-painted pieces edge-to-
edge with little to no padding between them (a crossbow, straps, cloth,
feathers, each in their own tiny rectangle). `StandardMaterial3D`'s default
`TEXTURE_FILTER_LINEAR_WITH_MIPMAPS` blends each texel with its neighbours
across generated mip levels - on a tightly packed atlas like this, that
bleeds colour in from the ADJACENT, unrelated patch, which is exactly what
"an additional/wrong texture" looks like. Vaerix's own second submesh
happens to sit in a less crowded part of his atlas, which is why only his
came out clean while Kehli's and Galaden's didn't. Fixed with one line -
`material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR` (no
mipmaps) in `CombatMeshPreview._unshaded_material()` - confirmed headlessly
that the property is actually applied to the resulting material. **Still
not confirmed visually** - the same rendering-access limitation applies
(this environment can only inspect data, not see a rendered frame), so
whether this fully resolves what was seen still needs a real look.

**Confirmed real bug, fixed the same branch, same day** - reported directly:
"I see parts of the mesh of the monster overlay in the combat dialog, and
after combat the flat mesh is also in the monster overview." Root cause:
`MonsterCombatPreview`'s `SubViewport` never set `own_world_3d = true`, so
by Godot's own default it shared the SAME `World3D` as whatever it's nested
under - which, despite living inside `PlayerDialog`'s `Control`/`CanvasLayer`
tree, still resolves to the game's own main 3D world. Two consequences from
one cause: the preview's camera could see `MonsterDisplay`'s M-view stands
(the "parts of the monster overlay" bleeding IN), and the preview's own
card `MeshInstance3D`s kept existing in that shared world after the dialog
closed - `_clear()` only ever ran on the NEXT `show_quad()`/`show_meshes()`
call, not when the dialog itself closed, so a stale card was left sitting
in the M-view's own world until the next attack (the "flat mesh also in the
monster overview" bleeding OUT). Fixed with the one missing line -
`_viewport.own_world_3d = true` - confirmed headlessly that the preview's
`SubViewport.find_world_3d()` is now a genuinely different object from the
main viewport's, not just assumed from the symptom matching.

**Fifth confirmed bug, same day: back-face clipping, fixed via depth write,
CONFIRMED WORKING (2026-09-28)** - direct report: "the heros still look
funny... certain parts that need to be in the back are clipped to the
front. The models themselves are not concave, that is they are not
closed." Diagnosed with a temporary Y-axis auto-rotate
(`CombatMeshPreview._process()`, added first "to test," spinning `_root`
continuously) - the user spun it and confirmed the symptom directly
("yeah confirmed, it's clipping"). Root cause: `_unshaded_material()` sets
`TRANSPARENCY_ALPHA`, and Godot's `StandardMaterial3D` alpha-blend
materials do NOT write to the depth buffer by default
(`depth_draw_mode` = `DEPTH_DRAW_OPAQUE_ONLY`) - so triangles within one
transparent mesh never depth-test against each other, only draw in
vertex/submission order, regardless of which is actually nearer the
camera. Combined with `CULL_DISABLED` (both faces render) and a mesh
that's open/non-manifold (no back wall to occlude anything geometrically
either), a back-facing triangle drawn after a front-facing one paints over
it. Fixed with `material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS`
in `_unshaded_material()` - makes the material write depth like an opaque
one, so each triangle now correctly depth-tests against whatever already
drew regardless of submission order. **Confirmed working in-editor** ("yeah
confirmed" - re-checked live with the diagnostic rotation still spinning).
The temporary rotate diagnostic (`_process()`/`ROTATE_SPEED_DEG`) was
removed again once confirmed - `CombatMeshPreview` is static again outside
an actual attack.

**NOT verified visually in the Player at all** - no monster's
card orientation (`flat_card_rotation()`), unlit shading, or actual
on-screen look has been confirmed correct; expect a real per-monster
tuning pass once actually seen, the same way the plastic-pool miniatures'
own rotation/scale needed several rounds of real feedback before landing.

**Sixth confirmed bug, 2026-09-29: the depth-write fix above broke monster
cards' own alpha-layering, fixed by scoping it per-side** - direct report
("we did some trick on the flat meshes to make them look correct, but i
have the impression that the monster look worse, make them rotate again to
see what is going on"), diagnosed the same way as bug five (re-adding the
temporary rotate diagnostic), and root-caused directly by the user before
any fix was written: "ok i think i get it, the bandit upper jacked comes
over his pants, and they use alfa channel to hide parts of it but that is
not happening anymore, so the pant are hidden a bit by blackness." Monster
flat cards are built from SEPARATE mesh pieces (Bandit: jacket + pants, see
this doc's own earlier "kept its 'Object001' piece" note) that were never
meant to depth-test against each other at all - they composite via PAINT
ORDER + ALPHA (pants drawn first, the jacket's mostly-transparent cutout
drawn second, its alpha reveals the pants underneath). `DEPTH_DRAW_ALWAYS`
(bug five's fix) makes even the jacket's fully-transparent pixels write
depth, so the pants piece - drawn after - fails the depth test under the
jacket's footprint regardless of the jacket's own alpha value, rendering
as black. Confirmed this needed a PER-SIDE fix, not a blanket revert -
"CULL_DISABLED it was better before this fix, but that will break the
heroes again" (heroes are a single open mesh with the genuine back-face
self-occlusion problem bug five fixed; monsters are multiple alpha-layered
pieces that need the OLD depth-write-off behavior instead). Fixed by
threading a new `write_depth: bool = true` parameter through
`CombatMeshPreview.show_meshes()` -> `_unshaded_material()` (the
`DEPTH_DRAW_ALWAYS` line is now behind `if write_depth:`), with
`CombatView.configure()`/`_configure_preview()` passing `true` for the hero
side (keeps bug five's fix) and `false` for the monster side (restores the
pre-bug-five alpha-layering behavior). The diagnostic rotation was removed
again once the cause was confirmed ("also stop the rotation"). Compile-
checked only - not re-confirmed visually against the actual Bandit report.
Bandit's extra 'Object001' piece and Doomcaller/Golem's excluded second
textures (`Rune`/`Golem_Lava` - possible legitimate overlay effects, not
just junk, per the exclude-list's own doc) are both open questions a real
look might answer differently than the current guess.

**Health bars, both views (new 2026-09-29)** - direct request: "can we
somehow store the maxhealth of a monster and draw a health bar that shows
'progress'... both in the monster and combat view please, in the monster
view it can go underneath the monster." `RuntimeMonster` gained
`max_hitpoints: int = 20` (the starting hitpoints - `hitpoints` alone
already decrements via combat and loses the original value, so there was
nothing to compute a fraction against before this). Set alongside
`hitpoints` in `MissionRuntime.register_monster()`
(`created.max_hitpoints = template.hitpoints`) and round-tripped through
`RuntimeMonster.to_dict()`/`from_dict()` for `SaveGame` (an older save with
no `max_hitpoints` key falls back to its own saved `hitpoints`, not a flat
20 - a better guess for anything already damaged, or spawned from a
template with a non-default hitpoints value, at save time).
`PlayerInteractionController.attack()`'s `cfg` builder gained
`cfg["max_hitpoints"] = monster.max_hitpoints` alongside the existing
`cfg["hitpoints"]`.

**Combat view**: a small bar under the existing heart/HP number badge
(`CombatView._hp_bar_fill`, a plain background `ColorRect` + a foreground
`ColorRect` resized to `hitpoints/max_hitpoints` in `configure()`) - same
flat-colour placeholder look as the rest of this screen, no new mechanism
needed since it's an ordinary 2D Control.

**Monster (M) view, "underneath the monster"**: `MonsterDisplay._build_health_bar()`
(called from `_build_stand()`, only when the passed-in info dict actually
has both `hitpoints`/`max_hitpoints` keys - `refresh_monsters()` sets both
now, but the standalone spawn-placement holder's info dict
(`MissionPlayer._run_monster_spawn()`) still doesn't carry them, so the bar
is silently skipped there - nothing meaningful to show a fraction of before
a monster is actually registered/damaged) draws ONE billboarded
`QuadMesh` positioned on the floor just in front of the stand's base
(`HP_BAR_LIFT`/`HP_BAR_Z_OFFSET`, scaled by `size_units` like the base
footprint already is), textured from a small GENERATED `Image` (dark
background + a filled portion sized to the hp fraction, baked in directly)
rather than two independently-positioned quads - a `BILLBOARD_ENABLED`
material only screen-aligns the ROTATION of its own mesh around its node's
origin, it doesn't make a SIBLING node's world-space offset track the
screen's axes, so two separately-billboarded quads (one dark background,
one coloured fill) would visually drift apart at some camera angles in
this view's free-orbiting `FreeLookCamera` - one quad, one baked texture,
is correct at every angle by construction. The fill colour shifts from red
to amber below 25% health (`fraction > 0.25` check), a small touch beyond
what was literally asked for but cheap given the mechanism already existed.
Positioned below the existing floating name/HP `Label3D` caption (which
sits above the figure), not overlapping it, per the explicit "underneath"
instruction. Compile-checked only (`--headless --path . --import`, clean) -
not seen rendered; `HP_BAR_SIZE`/`HP_BAR_Z_OFFSET` are first-guess tuning
constants, same "adjust after a real look" caveat as every other visual
constant in this Player.

**Weakness/Resistance combined into one compact shield-badge list (new
2026-09-29)** - direct request: "weakness is a bit verbose, in the game
they put the weakness on a list, make the icon smaller. the resistance
can go next to it to differentiate, find a shield / broken shield icon
and use that as background. weakness -> broken shield, resistance ->
shield." The old layout gave Weakness/Resistance/Immunity each their own
full-size heading + row of `_icon_box()`-sized damage-type icons (64px
tall); Weakness/Resistance are now ONE combined list under a single
"Weakness / Resistance" heading (`_property_sections["vulnerability"]`,
replacing the separate `"weakness"`/`"resistance"` keys), each entry a
small (`PROPERTY_ICON_HEIGHT` 30px) damage-type icon layered on a
`SHIELD_ICON_SIZE` (44x51) background badge - `_shield_icon_box(kind,
is_weakness)` (new, `scripts/CombatView.gd`) - broken shield for a
weakness entry, intact shield for a resistance entry, so the two are
visually differentiated by background alone rather than by which section
they're listed under. Immunity is untouched - still its own full-size
section via `_icon_box()` - only Weakness/Resistance were called out.
**A not-yet-discovered entry (`kind < 0`) still shows the correct shield**
(broken vs intact) with the red "?" damage icon on top - which CATEGORY
a monster has was already non-secret before this change (the table could
already see how MANY weakness/resistance icons existed, just not which
damage kind each was, per `_icon_box()`'s own pre-existing "?" rule), so
carrying that same non-secret distinction into the shield background
doesn't leak anything new.

**Shield art**: `models/icons/shield.png` (intact, steel-blue, for
resistance) and `models/icons/shield_broken.png` (duller red with a
jagged transparent crack cut through it, for weakness) - both new,
generated placeholders (a throwaway Pillow script, deleted after running,
same "generated placeholder, not a real asset" convention as every other
piece of art in this project). **No `OfficialAssetMap` entry** - unlike
the damage-type diamond icons (which map to confirmed real names pulled
from the game's own asset dump), no real "shield"/"broken shield" icon
name has been confirmed anywhere in this project's asset exploration, so
these are treated the same way `gate`/`archway`/`tree` already are (see
**Official asset overrides** below) - the user's own original art, no
official version to swap in, loaded via a plain `preload()` in
`CombatView.gd` rather than `OfficialAssetOverrides.texture_for()`.
Compile-checked only (`--headless --path . --import`, clean, including
both new `.import` files generating without error) - not seen rendered;
the shield shape/crack styling and the two size constants are first-guess
placeholders, same "adjust after a real look" caveat as everything else
in this file that hasn't been visually confirmed yet.

**Three follow-up tweaks, same day** ("change the label to just Weakness.
use the same style for the weapon damage type, same font size. Remove the
actual damage indicator, it needs a better spot but not there it should
be a bit symetrical"):
1. The "Weakness / Resistance" heading is now just **"Weakness"** - the
   shield background already tells a resistance entry apart from a
   weakness one (see the entry just above), so spelling both out in the
   heading was redundant.
2. New shared `HEADING_FONT_SIZE` (20) const, used by BOTH the "Damage
   Type" heading (was 30) and the "Weakness" heading - the two bottom
   corners now read as a matching pair instead of Damage Type dominating
   with a noticeably bigger heading.
3. **The Damage Type row's +1/-1/+?/× modifier badge is gone** -
   `_damage_type_box()` (built 2026-09-28, one damage-type icon plus a
   small colour-coded bonus/penalty label underneath) is deleted outright,
   along with its own now-unused `WEAKNESS_COLOR`/`RESISTANCE_COLOR`/
   `IMMUNE_COLOR`/`UNKNOWN_MODIFIER_COLOR` consts - the Damage Type row
   now just shows plain `_icon_box()` icons, the same shape as the
   Weakness row opposite it now that its own badge (the modifier text)
   is gone too, closing the visual gap between the two bottom corners
   ("it should be a bit symmetrical"). **Dropped (2026-10-06)** - the idea
   (telling the table what bonus a damage type is expected to give) is no
   longer wanted; the combat dialog was reworked since.

**HP badge widened into the health bar itself, separate bar removed
(2026-09-29)** - direct follow-up on the earlier health-bar pass: "there
is a box with the actual health in it, make that wider 2.5x and use
that. The border can stay, the inline must be colored black/red based on
the health. Remove the healthbar you added underneath. Keep the number
in it allign that to the left." The standalone bar
(`_hp_bar_fill`/`HP_BAR_SIZE`, built earlier the same day sitting under
the heart+defense badge row) is gone entirely - `CombatView._build_hp_box()`
(new, replaces the plain `_stat_badge()` call for HP only; Defense keeps
its original compact badge) builds a much wider (`HP_BOX_SIZE`, 240x48 -
"~2.5x" the original compact badge) box that IS the bar: a black
`ColorRect` baseline (the missing portion) with a red `ColorRect`
overlay on top sized to `hitpoints/max_hitpoints` (the current portion,
resized in `configure()`), and the original bordered-panel look kept as
a THIRD, topmost, fully-transparent-fill overlay so its border renders
over the fill without hiding it ("the border can stay"). The heart glyph
+ HP number are left-anchored within the box (`PRESET_CENTER_LEFT` +
`GROW_DIRECTION_END`, same anchor-plus-grow centring trick
`_shield_icon_box()` already uses, just pinned to the left edge instead
of the centre point) rather than centred like `_stat_badge()`'s own
labels - "keep the number in it, align that to the left" - so it reads
at roughly its original position instead of drifting to the middle of
the now much wider bar. Compile-checked only, not seen rendered.

**A second concentric ring around the successes picker disc (2026-09-29)**
- "to give the input a bit more feel, can we add a double circle around
it." The disc (the number-of-successes picker, previously a single
bordered circle) is now wrapped in a `disc_wrap` Control holding a second,
slightly bigger bordered-but-transparent-fill ring BEHIND it
(`outer_ring`, 112x112 vs. the disc's own 96x96), both centred on the
same point via `PRESET_CENTER` so an even ~8px gap shows between the two
circles - a plain decorative double-ring, no new interaction. Compile-
checked only, not seen rendered.

**Confirm/Cancel sized down (2026-09-29)** - "make confirm and cancel
buttons a bit smaller, they feel very large." Confirm: 260x60/30pt ->
190x44/22pt; Cancel: 200x40/22pt -> 150x32/16pt (`CombatView._build()`'s
two `_big_button()` calls) - the surrounding `buttons` anchor area/layout
is untouched, only the two buttons' own size/font shrank. Compile-checked
only, not seen rendered.

**Shield placeholder art reshaped, twice, same day** - direct follow-up
question confirming these are generated, not real game art ("the shield's
you use? are they drawn, if so make the upper rectangle part a bit larger
and the pointy part less pointy") - re-ran the same throwaway Pillow
generator (see that section's own entry above) with a taller top
rectangle (the flat-topped section now runs to 58% of the shape's height,
was 48%). The first attempt at "less pointy" used a short flat edge
between two corner points instead of a single point - immediately
corrected ("if possible a bit more round to the bottom"): the bottom is
now a genuine curve, a quadratic bezier sampled at 16 points between the
two shoulder points with a shallow control-point dip (`BOTTOM_CONTROL_Y`
0.90), giving a rounded dome rather than a flat cut or a sharp point.
Same six-ish-point (now ~19-point, most of them along the curve) polygon
approach as before, both icons regenerated in place at the same 96x112
size. Compile-checked only (`--headless --path . --import` re-imported
both PNGs cleanly each time) - not seen rendered.

**Real screenshots came back, three confirmed layout bugs fixed, same
day** - the first actual look at this whole pass in the running Player.

1. **HP bar rendered as a top/bottom split, not full at 20/20 health,
   with the heart+number "floating somewhere halfway"** - root cause:
   `_build_hp_box()`'s `box` is a plain (non-Container) `Control` sitting
   inside `stat_row`, an `HBoxContainer` - by default a Control's
   CROSS-axis size flag is `SIZE_FILL`, so `box` was silently stretched
   TALLER to match its sibling (the taller Defense badge), while
   `_hp_fill`'s hardcoded `size = HP_BOX_SIZE` only ever covered the
   intended 48px from the top - the rest of the now-taller box stayed
   bare black underneath it, reading as a horizontal top/bottom split
   instead of a left/right progress bar, and the heart+number (vertically
   centred within the now-much-taller box) landed near that seam. Fixed
   two ways at once: `box.size_flags_vertical = SIZE_SHRINK_CENTER` stops
   the stretch outright, and every child switched from anchor-preset
   tricks (`PRESET_FULL_RECT`/`PRESET_CENTER_LEFT`) to plain absolute
   `position`/`size` (default top-left anchors) - fully deterministic,
   immune to this whole class of cross-axis-stretch surprise.
2. **The double ring came out off-centre from the disc, and the whole
   picker no longer sat evenly between the two arrow buttons** - the
   exact same root cause: `disc_wrap` (also a plain Control inside an
   `HBoxContainer`) could stretch unpredictably, and `set_anchors_and_offsets_preset(PRESET_CENTER)`
   pre-computes a FIXED offset once from the current (not-yet-settled)
   combined minimum size rather than re-resolving live - fragile in a way
   `_shield_icon_box()`'s OWN icon-centring (`set_anchors_preset()` +
   explicit grow direction, which DOES re-resolve live every layout pass)
   happens not to be. Fixed the same way as the HP box:
   `disc_wrap.size_flags_vertical = SIZE_SHRINK_CENTER` plus absolute
   `position`/`size` for both the ring and the disc (`disc` hand-centred
   at `(112-96)/2 = 8` on each side) - no more anchor-preset guessing.
3. **The shield badges were too small vertically for their own icon** -
   confirmed directly from a screenshot (the red "?" overflowing below
   the shield's rounded point). `SHIELD_ICON_SIZE` bumped from `(44, 51)`
   to `(62, 72)` (same aspect ratio as the 96x112 PNG, ~1.4x bigger) -
   `PROPERTY_ICON_HEIGHT` (the icon itself) left alone, per the request
   being about the shield, not the icon.

**Two more direct requests landed the same pass**:
- **"make the blue also silverish"** - the intact/resistance shield's
  fill recoloured from steel-blue `(96,128,156)` to a silver/grey
  `(176,178,182)` (outline/highlight tones adjusted to match) - same
  throwaway Pillow regeneration, shape untouched this time.
- **"damage type can also use the shields"** - the Damage Type row now
  goes through the SAME `_shield_icon_box()` as Weakness/Resistance
  instead of the plain `_icon_box()` it used before, using the intact
  (now silver) shield as a neutral background - there's no secret/
  discovered concept for a weapon's own damage types, so it never passes
  `kind < 0`. `_shield_icon_box()`'s signature changed from
  `(kind, is_weakness: bool)` to `(kind, shield_texture: Texture2D,
  tooltip: String)` to support this third, non-weakness/resistance
  caller - both Weakness/Resistance call sites build their own tooltip
  string and pass `SHIELD_BROKEN_TEXTURE`/`SHIELD_TEXTURE` explicitly
  now, same behavior as before, just no longer inferred from a bool.
  `_icon_box()` itself is unchanged and still backs the (untouched)
  Immunity list.

Compile-checked only (`--headless --path . --import`, clean - caught and
fixed one real `:=` type-inference error along the way, the same
"ternary from an untyped Array loop variable needs an explicit `int`
annotation" class of issue this project's own Hard-won lessons section
already documents elsewhere) - all of the above is reasoned from the
screenshots and re-verified geometrically, not re-rendered end-to-end in
this environment; still worth a fresh look once available.

**Radial tick marks around the outer ring (new 2026-09-29)** - "for the
second ring if possible add a small outside pointing lines, lets say we
add one every 45degree, make the ones for which mod 90 = 0 a bit longer."
`CombatView._build_disc_ticks(parent)` (new) draws 8 short `Line2D`
segments radiating straight out from `disc_wrap`'s own centre, one every
45 degrees (`TICK_COUNT`), the 4 cardinal ones (0/90/180/270,
`int(angle_deg) % 90 == 0`) drawn at `TICK_LENGTH_LONG` (10px) and the 4
diagonal ones at `TICK_LENGTH_SHORT` (6px), both starting `TICK_GAP` (2px)
outside `TICK_RADIUS` (56, matching `outer_ring`'s own true edge - half
of its 112x112 size). `Line2D` is a `Node2D`, not a `Control`, but Godot
freely allows mixing CanvasItem-derived nodes under a Control - its
`position`/`points` just live in the same local coordinate space
`disc_wrap`'s other children already use (top-left origin, absolute
pixels), so no special handling was needed to parent it there. A plain
dial/gauge decoration, no new interaction. Compile-checked only, not seen
rendered.

**Shields made taller, not wider, same day, follow-up correction** - "you
made the shields wider but not longer, that is what i need, revert to the
previous wide and make them longer." The previous fix (44x51 -> 62x72)
scaled the badge UNIFORMLY, which grew width as much as height - not what
was wanted. Since a `TextureRect` with `STRETCH_KEEP_ASPECT_CENTERED`
never stretches past the source image's own aspect ratio, just enlarging
`SHIELD_ICON_SIZE`'s height while leaving its width alone wouldn't have
made the rendered artwork any taller (only added empty letterboxed
space) - the shield PNGs themselves needed a taller aspect ratio. Both
regenerated at 96x168 (was 96x112, same width, taller canvas) - every
point in the generator is a FRACTION of (W, H), so raising H alone
elongates the shape vertically while every X-coordinate (and the overall
width) stays exactly where it was. `SHIELD_ICON_SIZE` is now `(44, 78)` -
44 is the ORIGINAL width from before any of this session's shield-sizing
changes, 78 matches the new 96x168 image's own aspect ratio at that
width. Compile-checked only (`--headless --path . --import` re-imported
both PNGs cleanly) - not seen rendered.

**Two more small layout tweaks, same day**:
- "not put the weakness more to the top, i would say 30px" (read as "now
  put...") - the combined Weakness/Resistance + Immunity column
  (`right`, `CombatView._build()`) shifted up 30px (`offset_top`/
  `offset_bottom` both `-= 30`) - the shield badges had just grown
  noticeably taller in the same pass and needed more headroom above the
  bottom edge. Only the right column moved - Damage Type (`left`) is
  untouched.
- "also make the shield box the same size as the health bar vertically" -
  **this was a genuine mix-up, corrected the same conversation**: read at
  first as the Weakness/Resistance shield-BACKGROUND icons
  (`SHIELD_ICON_SIZE`, whose height was set to `HP_BOX_SIZE.y`), which
  made them noticeably smaller than the "make them longer" pass just
  before it ("mzz now the shield are smaller :)"). Reverted
  `SHIELD_ICON_SIZE` straight back to `(44, 78)`. The user then clarified
  what "the shield box" actually meant - "i meant the defense bar before
  that sits next to the health bar... it also has a shield icon so that
  got us confused" - the Defense stat badge's own ⛨ glyph, not the
  Weakness/Resistance icons at all. See the Defense-badge entry right
  below for the real fix.

**Defense badge height matched to the HP bar (new 2026-09-29)** - "make
the defense (gray bar) vertical size the same as the health bar vertical
size." The Defense badge used to be built via the generic
`_stat_badge()`/`_panel()` helpers, whose `PanelContainer`
`content_margin_all(10)` added 20px on top of the label text - that
margin, not the font size, was the actual reason it came out taller
(~60px) than `HP_BOX_SIZE.y` (48): the same 34pt number font already
fits comfortably inside 48px on its own (confirmed - `_build_hp_box()`
already uses that exact font size at that exact height). New
`_build_defense_box()` (replacing the `_stat_badge()` call, same
deterministic technique as `_build_hp_box()` - absolute `position`/`size`,
no `PanelContainer` content-margin overhead, `size_flags_vertical =
SIZE_SHRINK_CENTER` so it can't stretch to match a taller sibling) builds
a `DEFENSE_BOX_WIDTH` (100) x `HP_BOX_SIZE.y` (48) badge that reliably
matches the HP bar's height exactly. `_stat_badge()` itself is deleted -
HP had already moved off it earlier the same day, this was its only
remaining caller. Compile-checked only, not seen rendered.

**Shield art fully reworked from a reference image, 2026-09-29/30, and
promoted to a real kept tool** - "can we make shields that look more like
this. so double edged with a bit more feeling :)" (a reference image of a
proper heraldic/heater shield - rounded shoulders, pointed bottom, a
crisp double-line border, glossy two-tone shading). The plain 6-point
polygon-plus-bezier-bottom shape from earlier in this session was
replaced entirely:
- **Shape**: a proper heater-shield silhouette built from two mirrored
  cubic-bezier segments (top-centre -> rounded shoulder -> bottom point),
  not a hand-typed polygon - `tools/asset_import/generate_shield_icons.py`'s
  `_shield_points_frac()`.
- **"Double edged"**: an outer dark border plus a thin inset light stroke
  drawn just inside it (`_draw_shield_body()`), reading as a two-line
  border like the reference.
- **Anti-aliasing** ("make the edges less pixel block like") - the whole
  thing is drawn supersampled at 4x the final resolution and downsampled
  with `Image.LANCZOS`, so every curve/line comes out smooth instead of
  aliased/blocky.
- **Gradient shading** ("maybe a bit more gradient") - a real smooth
  left-to-right gradient (a generated grayscale gradient mask, not a
  hard-edged two-tone split) gives the fill some actual dimension.
- **The broken shield's crack, three follow-up rounds**: (1) "the broken
  shield should be broken trough[,] the white lines you draw over are not
  long enough" -> "they dont go over the edges of the actual shield" - the
  crack's erasure path now deliberately OVERSHOOTS past the shield's own
  top/bottom points into the transparent margin beyond the silhouette, so
  it fully crosses the border stroke at both ends instead of stopping
  just inside it (erasing empty canvas past the tip is harmless). (2)
  "where the cracks are, darken the edge a bit" - a wider dark stroke
  drawn first along the same path, then the (narrower) transparent gap
  erased on top of it, leaving a dark rim/shadow visible on both sides of
  the break. (3) "the shadow effect must stop at the edges of the shield"
  - that dark rim is CLIPPED to the shield's own silhouette (multiplied
  against a shape mask before pasting) - UNLIKE the erasure gap, which
  deliberately isn't clipped, the rim must never bleed past the border
  into the overshoot margin the erasure fix just added.
- **Width, several rounds**: "15% wider" (96 -> 110), then "widen the
  shield another 10% in general" (110 -> 121) - each applied to the
  generated PNG's own width, `SHIELD_ICON_SIZE` recomputed afterward
  (`(56, 78)`) to match the final 121x168 aspect at the same 78px height
  the earlier "make them longer" pass had already settled on.
- **A genuine mix-up, corrected in the same round**: "make the darker
  edge a bit wider" was first read as the CRACK's own dark shadow rim
  (widened 16 -> 24), then corrected - "revert the crack rim widening, i
  meant the darker border of the shield itself" - reverted the rim back
  to 16 and widened the shield's own outer border stroke instead (5 -> 8).
- **Promoted to a permanent tool** ("keep the script around, might want
  to tweak further") - moved from a throwaway `scripts/_gen_...py` (this
  project's usual convention, normally deleted once done) to
  `tools/asset_import/generate_shield_icons.py`, the first placeholder-
  art generator in this project kept as a real, re-runnable tool rather
  than a one-off - it went through eight rounds of live tuning across two
  days and is likely to see more. Output paths resolve relative to the
  script's own file location (`SCRIPT_DIR`), not the working directory,
  matching this folder's other tools' convention - confirmed by actually
  running it from a different directory, not just reasoned about. No
  `OfficialAssetMap` entry, same as before - there's still no confirmed
  real "shield"/"broken shield" asset name anywhere in this project's own
  asset exploration.

Wired back into the game the same day: `SHIELD_ICON_SIZE` updated to
`(56, 78)` for the final art, full project re-import confirmed clean
(both PNGs reimport without error). Every step along the way was sent to
the user as a rendered PNG for a real look before moving on, rather than
reasoned about blind - unusual for this project's own "unverified in-
editor" art (see this doc's own many caveats elsewhere), since this
specific case allowed showing the actual generated file directly. This
whole pass was committed ("commit this already") before the follow-up
below.

**A dark backing plate behind the damage-type icon (new 2026-10-01)** -
"can we make that the icon on the shield sits in a black area." The
small damage-type icon layered on top of each shield badge
(`_shield_icon_box()`) used to sit directly on the shield's own
gradient/colour fill, which could fight the icon's own colours for
contrast depending on the damage kind. A `PanelContainer` with a flat
black (88% opacity), slightly rounded `StyleBoxFlat` is now inserted
BETWEEN the shield art and the icon (`shield` -> `icon_bg` -> `icon`,
matching draw order = child order), sized to the icon's own computed
size plus an 8px pad on each axis, centred with the identical
`PRESET_CENTER` + `GROW_DIRECTION_BOTH` technique the icon itself
already used - both now share the same `icon_size` value (computed once
and reused for both, rather than each independently re-deriving it from
the texture's own aspect ratio) so the backing plate and the icon stay
concentric regardless of which damage icon's aspect ratio is in play.
Compile-checked only (`--headless --path . --import`, clean), not seen
rendered.

**Shields removed entirely, replaced with a double gray border, same
day** - "ok remove the shields, but a double gray border arround the
icons, make sure that the weapon damage and weakness areas are alligned
vertically on the same height." The backing-plate fix above lasted one
round - `_shield_icon_box()` is gone, replaced by `_bordered_icon_box(kind,
tooltip)`: a small Damage-Type/Weakness/Resistance icon framed by two
concentric gray `StyleBoxFlat` borders (an outer transparent-fill ring, a
smaller inset ring that doubles as the icon's own dark backdrop - folding
the previous round's "icon sits in a black area" fix into the SAME inner
box rather than a separate layer, since the new border look already needs
one anyway), same "no shape distinguishes weakness from resistance"
simplification the request implied - that distinction now lives only in
each badge's tooltip text ("Weakness: ..."/"Resistance: ..."), not a
broken-vs-intact background shape. `SHIELD_TEXTURE`/`SHIELD_BROKEN_TEXTURE`/
`SHIELD_ICON_SIZE` are deleted from `CombatView.gd`; the generated PNGs
themselves (`models/icons/shield.png`/`shield_broken.png`) and
`tools/asset_import/generate_shield_icons.py` are left in place untouched,
in case this look is revisited - the tool was explicitly kept around for
exactly that possibility in the previous round.

**Vertical alignment fix**: the Weakness column's own `right.offset_top -=
30`/`right.offset_bottom -= 30` (added back when the shield badges were
noticeably taller than the Damage Type row's plain icons) is removed -
Damage Type and Weakness now both go through the identical
`_bordered_icon_box()`, so they're the same height again and
`_bottom_column()`'s shared anchoring lines the two columns up with no
per-column correction needed. Compile-checked only
(`--headless --path . --import`, clean), not seen rendered.

**Square badges, colour-coded inner border, solid black between the rings,
same day, follow-up round** - "can we make all equal size (square), make
weak inner border dark red, resistance dark blue, much like the colors
used for the background gradient. Make sure the color between the borders
is also black so it is visible" - then, mid-edit, a correction limiting
scope: "damage type can stay as is" followed immediately by the sharper
"damage type can stay as is color wise" (the second message supersedes the
first - only the COLOUR was meant to stay put, not the sizing/fill).
`_bordered_icon_box()` gained a new `inner_border_color: Color =
ICON_BORDER_COLOR` parameter (defaulting to the existing neutral gray) and
three other changes applying to every caller equally:
1. **Square, not aspect-ratio-shaped** - `icon_size` is now a flat
   `Vector2(h, h)` instead of `Vector2(h * aspect, h)`, so every ring this
   function builds is an identical square regardless of a given damage
   icon's own real proportions - `STRETCH_KEEP_ASPECT_CENTERED` still
   letterboxes the actual artwork inside that square undistorted.
2. **Both rings now have an opaque-ish black fill** (`bg_color = Color(0,
   0, 0, 0.9)`, was fully transparent on the outer ring and 0.85 on the
   inner) - "the color between the borders is also black so it is
   visible": since a `StyleBoxFlat`'s border is drawn as a frame INSET
   from its own rect with `bg_color` filling the remaining interior, the
   outer ring's own interior (the ring/gap area between the two borders)
   is now solid black same as the inner ring's own interior, so the two
   rings read as one continuous black field with just their two border
   lines visible - rather than the gap showing whatever art/background sat
   behind the badge.
3. **The inner ring's border colour is the new weakness/resistance
   signal** - `WEAKNESS_BORDER_COLOR` (dark red, `Color(0.55, 0.12, 0.10)`)
   and `RESISTANCE_BORDER_COLOR` (dark blue, `Color(0.14, 0.22, 0.42)`),
   both picked "much like the colors used for the background gradient"
   (same hue family as that gradient's own monster-side/hero-side end
   colours, `Color(0.22, 0.06, 0.07)`/`Color(0.05, 0.09, 0.16)`, just
   brightened enough that a thin 2px border actually reads against a black
   fill) - passed explicitly by the Weakness/Resistance call sites in
   `configure()`. **Damage Type's own call site passes no
   `inner_border_color` at all**, per the follow-up correction - it keeps
   the plain `ICON_BORDER_COLOR` gray on both rings, same as before this
   round, while still getting the square sizing and black-fill changes
   above (those weren't what "stay as is" was about). The outer ring's
   border stays the shared neutral gray for every caller regardless - only
   the INNER ring's colour ever changes. Compile-checked only
   (`--headless --path . --import`, clean), not seen rendered.

**Concave-arc "pointy corner" badge shape, same day, follow-up round** -
"ok lets try to make it a tiny bit cooler they grey borders make it arcs
pointing inward so that their tips come together on the corners making
sharp pointy corner. try something first we correct it" - explicitly
framed as a first attempt to react to, same iterative pattern as the
shield art's own many tuning rounds. New `scripts/ConcaveBorderBox.gd`
(`class_name ConcaveBorderBox extends Control`) - the first custom
`_draw()`-based 2D Control in this project (everything else that draws
its own geometry is 3D, via `ImmediateMesh`/`SurfaceTool`). Replaces the
plain `StyleBoxFlat` rounded-rect `PanelContainer`s
`CombatView._bordered_icon_box()`'s outer/inner rings used - both rings
are now `ConcaveBorderBox` instances instead, same fill/border colour
scheme as before (always-gray outer, weakness=red/resistance=blue/
damage-type=gray inner), just a different shape: each of the four edges
is a circular arc bulging INWARD (toward the badge's own centre) by
`concavity` (0.18, a fraction of the square's own side length) instead of
a straight line, so the four corners come to a real sharp point instead
of a flat or rounded one.

**Geometry**: the classic "sagitta" arc construction - for a given edge's
two corners, the circle that passes through both while bulging toward the
centre by the target depth has a computable radius
(`(depth² + (chord/2)²) / (2·depth)`) and its own centre sits on the
OPPOSITE side of that edge from the badge's centre, by `(depth - radius)`
along the inward normal. `_arc_between()` (shared by all four edges - the
only per-edge input is which two corners and which direction counts as
"inward," resolved via a `normal.dot(center - mid) < 0` flip rather than
hand-picking a sign per side) samples `arc_segments` (14) points along
that circle between the two corner angles, wrapping the ±π `atan2` seam
correctly since the two corner angles are always close together (the
arc's own circle is huge relative to the badge). `_outline_points()`
concatenates all four edges into one closed polygon; `_draw()` fills it
(`draw_colored_polygon`) then strokes the same closed loop
(`draw_polyline`, antialiased) for the border line.

**A real sign bug, caught by a headless check before trusting it** - the
first version placed `arc_center` at `mid + normal * (radius - depth)`
(centre on the SAME side as the bulge), which bulges every edge OUTWARD
instead of inward - confirmed directly: a 60x60 box at `concavity=0.18`
produced a top-edge arc midpoint at `(30, -10.8)` (above the square,
negative) instead of `(30, +10.8)` (dipped into the square). Fixed to
`mid + normal * (depth - radius)` (centre on the OPPOSITE side) and
re-verified: all four edges of the same 60x60/0.18 box now produce an arc
midpoint exactly `depth` (10.8) inside their own straight-edge position,
each landing at the same distance from the square's centre
(`30 - 10.8 = 19.2`, confirmed symmetric across all four edges, not just
the one originally checked), every corner exact, the polygon closes back
to its own start point to within floating-point epsilon, and no NaNs
across the full 36-point outline - run via a throwaway headless script
in the scratchpad (not committed, same disposable-diagnostic convention
as this project's other one-off geometry checks). `ConcaveBorderBox`
itself also connects `resized` to `queue_redraw()` in `_ready()` as cheap
insurance, even though none of this round's actual badge sizes change
after creation. Compile-checked (`--headless --path . --import`, clean)
and the arc math is numerically verified - but the actual VISUAL result
(does the pointy-corner look read well at this badge's real on-screen
size, and is `concavity = 0.18` the right depth) has not been seen
rendered - explicitly a first attempt per the request's own framing, to
be corrected once actually looked at in the Player.

**Two tuning tweaks after the first real look, same day** ("not to bad at
all, lets make it arc a little bit less if possible have a small bit of
whitespace (filled with black) between the inner and outer border") -
confirmation the overall shape landed, just two knobs to adjust:
1. `ConcaveBorderBox.concavity` eased back `0.18 -> 0.12` - shallower
   arcs, less dramatic inward bulge.
2. `CombatView.ICON_BORDER_GAP` widened `5.0 -> 9.0` - more black space
   between the outer and inner ring (both rings already fill black per
   the previous round's own "color between the borders is also black"
   fix - this just widens the band of it that's actually visible between
   the two border strokes, rather than changing any fill colour). Compile-
   checked only (`--headless --path . --import`, clean), not re-confirmed
   visually after this pair of adjustments.

**Corner smoothing + an outward dash accent, same day, follow-up round**
- "it's pretty solid, the corners where the arc come together are
looking a bit off, can we smooth those? also try adding a small dash in
the middle of each arc pointing outward so it touches the size of the
shape bounding box." Two additions to `ConcaveBorderBox._draw()`, both
after the existing fill+outline-stroke:
1. **Corner smoothing** - a small filled `draw_circle()` (radius =
   `border_width / 2.0`, same colour as the ring's own border) at each of
   the 4 raw corner points. `draw_polyline()` has no round-join option of
   its own and strokes each segment as an independent rectangle, which
   leaves a visible notch/gap right at a corner this acute (two arcs
   meeting at a near-cusp) - a plain circle caps the join the same way a
   round line-join would, the standard fix for this exact artifact.
2. **Outward dash** - `_edge_dash_points()` (new) returns one line-segment
   pair per edge: from the arc's own deepest (most-inward) point straight
   back out to the plain bounding-box edge at that same spot, drawn via
   one `draw_multiline()` call. No new geometry derivation needed for the
   "inward" endpoint - a circular arc's own midpoint (`t = 0.5`) always
   lands exactly `depth` along the chord's inward normal from the chord's
   own straight midpoint, by the definition of sagitta itself, so this
   reuses the exact same `depth`/`_inward_normal()` values `_arc_between()`
   already computes rather than re-deriving anything. `_inward_normal()`
   itself is new too - factored out of `_arc_between()`'s own normal-flip
   logic so both this and the dash helper share one implementation instead
   of two near-identical copies.
Verified numerically (not just assumed): all four dashes come out exactly
`depth` long, landing on the correct bounding-box edge, symmetric across
every side, no NaNs.

**A near-miss with an extreme `concavity`, same round** - mid-request the
user also asked for `ICON_BORDER_GAP -> 7` (applied, a small ease-back
from 9) and `concavity -> 0.9` - the LATTER was caught and NOT applied as
asked. A direct headless check (three `concavity` values - 0.12/0.5/0.9 -
on the same 60x60 box) confirmed `_arc_between()`'s sagitta formula only
traces the correct INWARD arc while `depth < chord/2` (concavity < 0.5 for
a square): at 0.5 and 0.9 the arc silently flips to bulge OUTWARD instead
and misses the requested depth entirely (0.9's own top-edge midpoint came
out at `y = -16.67`, not the requested `+54`) - not merely "more extreme,"
genuinely broken/inverted geometry. Flagged directly rather than applied
blind, given firm numeric proof rather than just stylistic doubt; the user
confirmed it was a typo for `0.09` ("sorry 0.09"), which was applied
instead - continuing the same day's own easing trend (`0.18 -> 0.12 ->
0.09`). `concavity`'s own doc comment now carries an explicit "keep this
well under ~0.3" warning plus the confirmed failure mode, so a future
attempt at a more dramatic arc doesn't rediscover this the same way.
Compile-checked only (`--headless --path . --import`, clean); the corner-
smoothing/dash accents and the final `0.09`/`7.0` values are not yet seen
rendered. This whole pass was committed and pushed ("commit and push,
looks a lot better than those shields") as
`b3f8934` on `experiment/monster-flat-meshes`.

**Tried on the HP bar/Defense badge and the End Phase button too, then
BOTH reverted, same day** - "can we use the same style for the health bar
and defense UI elements?" led to replacing `_build_hp_box()`/
`_build_defense_box()`'s own plain straight `PanelContainer` border with a
`ConcaveBorderBox`, which then needed a follow-up fix once the fill
(`ColorRect`s, unchanged) visibly poked out past the new border's own
inward-bulging edges ("the background color... goes out of the arcs now")
- the Defense badge collapsed its fill+border into one `ConcaveBorderBox`
node (no proportional split to worry about), while the HP bar needed a
`clip_contents = true` wrapper (`_hp_fill_clip`) around an always-full-
width `ConcaveBorderBox`, since the red portion's own WIDTH changes every
attack and naively resizing a `ConcaveBorderBox` directly would re-bulge
its edges relative to the new, smaller size instead of just cropping the
original shape. The same look was then also applied to
`MissionPlayer`'s End Phase button ("also make the end phase button with
an edge so it looks a bit like our general style") - its own `StyleBoxFlat`
background made fully transparent, a `ConcaveBorderBox` SIBLING (not a
child - a child's own drawn content renders on top of the parent's,
which would have painted over the button's text) inserted directly before
it in `CanvasLayer`, copying its anchors/offsets exactly (verified via a
synthetic headless scene test that the sibling lands at the right index
with matching anchors).

**All of it reverted the same day, once actually looked at**: "revert the
end phase button, with border i mean like the buttons in the combat view
(cancel for example)" and "also revert the health and defense, that arced
thing is not good there." `_style_end_phase_button()` is back to a plain
per-state `StyleBoxFlat` (bg colour + lightened border + `corner_radius`),
just now explicitly matching `_big_button()`'s own Confirm/Cancel pattern
(border width 3, corner radius 4) rather than the flatter single-colour
style it had before either round - that was the actual ask, a flat
bordered rect "like the buttons in the combat view," not the pointy-arc
badge look. `_build_hp_box()`/`_build_defense_box()` are back to plain
`ColorRect` fills + a straight `PanelContainer`/`StyleBoxFlat` border,
exactly as they were before this whole detour (the now-unused
`_hp_fill_clip` var and its ConcaveBorderBox-typed `_hp_fill` are reverted
too - `_hp_fill` is a plain `ColorRect` again, resized directly in
`configure()`). `ConcaveBorderBox` itself is untouched and still used
exactly as before by the icon badges (`_bordered_icon_box()`) - this
reversion only concerns the three OTHER places it got tried afterward.
Compile-checked only (`--headless --path . --import`, clean) after the
revert.

**A faint user-supplied background texture, same day** - "can we use this
as a very light overlay in the combat view, make it very transparant" (a
dark pentagram/skulls illustration) -> clarified immediately after,
"i mean as background" (not a full-screen overlay drawn on top of
everything, as the first phrasing could have meant). Saved as
`models/combat_background_pentagram.jpg` (the user's own supplied image,
not derived from the real game's own assets in any way - same "original/
generated art, no official counterpart" treatment this project already
gives gate/archway/tree and the now-removed shield icons). New
`CombatView.BACKGROUND_TEXTURE`/`BACKGROUND_TEXTURE_ALPHA` (0.12, "very
transparant" - a first guess) - a `TextureRect` layered directly on top of
the existing blue->red gradient (not replacing it), added right after it
in `_build()` so the hero/monster art and every UI element still draws on
top of both exactly as before. `STRETCH_KEEP_ASPECT_COVERED` fills the
screen at any aspect ratio without distortion (cropped, not letterboxed).
Compile-checked (`--headless --path . --import`, clean, including the new
`.jpg`'s own `.import` file generating without error), not seen rendered.

**Background off-centre, fixed; then the real idea behind it: characters
standing on its own floor, same day** - "ok but can we really like center
it, it's off center atm." A quick detour explored actually measuring the
star's own visual centroid in the source image via Python/PIL to crop
around it - abandoned once the user clarified the real intent: "what are
you trying to do, just put the entire image in the center not the
pentagram alone." The actual bug was much simpler and Godot-side, not the
source image at all: the new `background_texture` `TextureRect` never had
`expand_mode = TextureRect.EXPAND_IGNORE_SIZE` set, unlike the existing,
already-correct gradient `background` `TextureRect` right above it in the
same function - without it, a `TextureRect`'s own minimum size defaults to
its texture's native pixel size (1408x768), which can win out over the
`PRESET_FULL_RECT` anchors and leave it sized/positioned from its top-left
corner instead of genuinely filling (and `STRETCH_KEEP_ASPECT_COVERED`
correctly centring within) the real viewport rect. Fixed by matching the
gradient's own existing, working setup.

**"put the characters more to the bottom if there is room," then "the
hero en monster do not need to be aligned vertically," then the actual
reasoning behind both**: "the image has a floor on the lower part, the
idea is that the hero/monster stands on it." `CombatMeshPreview` gained
`VERTICAL_SHIFT_FRACTION` (0.15) - both camera-framing functions
(`_frame_camera_relative()`, used by the real extracted meshes, and
`_frame_camera()`, `show_quad()`'s flat-crop fallback path) now aim the
camera at a point shifted UP from the figure's own true centre by this
fraction of the frame's own size, before computing `global_position`/
`look_at()` from that shifted point - since the figure itself doesn't
move, aiming higher pushes its rendered position DOWN in the frame,
toward where the new background's own floor sits, instead of vertically
centred. Applied identically (same constant, no per-side coordination) to
both the hero and monster preview independently - confirmed fine per the
user's own follow-up ("do not need to be aligned vertically"), unlike
`RELATIVE_CAMERA_MARGIN`/`camera_size_units` above, which DO need to match
between both sides for relative scale to hold. A side that's already
overflowing its own frame edge-to-edge (`RELATIVE_CAMERA_MARGIN`'s own
deliberate <1.0 overflow) will just clip a bit more at the top instead of
visibly shifting - "if there is room" already allows for that; a side
with headroom to spare (a smaller `size_units` figure inside a larger
shared `camera_size_units` frame) will genuinely move down. Compile-
checked only (`--headless --path . --import`, clean) - the camera-aim math
itself is straightforward Y-up geometry, not independently verified via a
headless scene test the way the ConcaveBorderBox arc math was, and none of
this has been seen rendered yet.

**Mic status line repositioned, CommandInput too, "for now" (new
2026-09-23)** - per direct request: `VoiceListener`'s own status Label (mic
level meter + what it last heard - the ONE thing that stayed OUT of
`VoiceSettingsDialog`, see that entry above) moved from bottom-left, above
the command box, to centered directly under the hero portraits -
`PORTRAIT_SIZE`/`Control.PRESET_CENTER_BOTTOM`, matching `PlayerInteractionController`'s
own row. `CommandInput` (the typed-command stand-in) moved to sit
centered under THAT, in the same stack - explicitly "for now," not a final
call on where either belongs. `PlayerInteractionController._row` (the
portrait row itself) gained a new `BOTTOM_MARGIN` const (104px, was a bare
24px) so it sits high enough to leave room for both of these underneath it
without overlapping - all three pieces' offsets are hand-coordinated
against this one shared margin (see each script's own comments) since they're
built by three separate scripts with no shared layout container.
**Confirmed genuinely off-centre, same day, follow-up report** ("the heroes
are not very centered") - `Control.set_anchors_and_offsets_preset(PRESET_CENTER_BOTTOM)`
leaves `grow_horizontal` at its own default of `GROW_DIRECTION_END`, NOT
`BOTH` - with `_row`'s own `offset_left`/`offset_right` left at the
preset's `0`/`0` (a zero-width rect at the anchor point, since its actual
width comes from its children, added after this call) and no explicit
width set, the row only ever grew RIGHTWARD as portraits were added,
pinning its LEFT edge to screen-centre instead of centring - confirmed
with a headless test reading the row's real global rect (500px left
margin vs. 80px right, not remotely symmetric, before the fix). Fixed
with one explicit line, `_row.grow_horizontal = Control.GROW_DIRECTION_BOTH`,
re-verified with the same test (290px both sides, `diff = 0.0`).
**CommandInput hidden by default, Tab reveals it (new 2026-09-23,
follow-up request - "it's more of a debug thing")** - `visible = false`
in `_ready()`; `Tab` toggles show+focus / hide+unfocus, and submitting a
command (`_on_submitted()`) hides it again afterward. Caught in
`_input()`, deliberately NOT `_unhandled_input()` - claude.md's own
Hard-won lessons already flags `Tab` as `ui_focus_next`, consumed by
Godot's GUI focus dispatch before an `_unhandled_input()` handler would
ever see it once real Controls exist in the scene (which the Player now
has plenty of); `_input()` runs BEFORE that dispatch, so calling
`set_input_as_handled()` there actually pre-empts it, and fires
regardless of this control's own visibility (unlike `_gui_input()`,
which only a visible/hit-testable Control ever receives). Trades away
Tab's usual focus-navigation role within this scene (e.g. between
`VoiceSettingsDialog`'s own fields) for this one repurposed global
hotkey - acceptable for a small dialog reachable by mouse either way.

**"Show voice hints" - a caption toggle independent of Enable Voice (new
2026-09-23, follow-up request - "once people understand how it works
they can remove the clutter")** - a second `CheckBox` in
`VoiceSettingsDialog`, default ON, that hides `PlayerDialog`'s own
"Voice - say X or Y" hint caption WITHOUT turning voice recognition
itself off (unlike the Enable Voice checkbox, which stops listening
entirely - see that entry above). Centralized in one place rather than
split across two: `VoiceSettingsDialog` gained a `dialog: PlayerDialog`
var (assigned by `MissionPlayer` alongside `voice_listener`) and is now
the ONLY thing that ever writes `dialog.voice_hints_enabled` -
`_update_dialog_hints()` ANDs `voice_listener.is_enabled()` with the new
checkbox's own state, called from both `_on_hints_toggled()` and
(via a `MissionPlayer`-wired lambda, since `VoiceSettingsDialog` doesn't
exist as an object `voice_listener.voice_ready` could directly bind a
plain method reference to at signal-connect time... actually it does,
this is just wired as `voice_listener.voice_ready.connect(func(_ready):
voice_settings._update_dialog_hints())`) `voice_ready` firing - covers
every way `is_enabled()` can change (the checkbox, a fresh install)
without `VoiceSettingsDialog` needing its own duplicate `voice_ready`
listener logic. `MissionPlayer` no longer writes
`dialog.voice_hints_enabled` directly at all. Verified headlessly against
the real installed engine+model in this environment: enabled+hints-on,
enabled+hints-off, and disabled+hints-on (still off, since `is_enabled()`
now false) all produced the correct combined result, with the signal
wiring connected exactly as `MissionPlayer` really connects it - the
first version of this test skipped that wiring and consequently failed,
which is itself a small confirmation that the test was actually
exercising real logic, not just trivially passing.

**A real texture for "Threat" too (new 2026-09-23, follow-up request -
"lets also use the real texture for thread [threat]... same trick")** -
same override mechanism as the hero portraits: a dummy placeholder
(`models/hud_threat.png`, 256x256, same flat-colour-plus-ring-plus-text
generated style) ships, and `OfficialAssetMap.MAP` maps it to
`"Button_EnemyView"` - confirmed, unlike the hero portraits, to be a
genuinely UNIQUE name in the game's own bundles (one Sprite object, no
acti/actii-style collision), so `import_official_assets.py` needed no
special-case container-path logic - the existing generic by-name
matching (already reads every `OfficialAssetMap.MAP` value automatically)
picks it up with zero script changes, confirmed by re-running its own
`read_official_names_from_gd()`. `PlayerHud._round_icon_button()` gained
an optional `icon_path` param: when given (Threat), it sets `btn.icon =
OfficialAssetOverrides.texture_for(icon_path)` + `expand_icon = true`
instead of the flat-colour-circle-plus-text look every icon here started
with. Verified headlessly: Quest still had no icon at this point, Threat's
icon loaded at the expected 256x256.

**"Quest" got the same treatment minutes later, same day** -
`-1208681132410346426_Button_MapView` (also confirmed unique, no
disambiguation needed, same as `Button_EnemyView`) -> `models/hud_quest.png`
(same generated style) -> a second `OfficialAssetMap.MAP` entry -> Quest's
own `_round_icon_button()` call now passes the new `QUEST_ICON_PATH` too.
Both icon buttons are real textures now, no icon-less button left in
`PlayerHud`'s top-right cluster. `import_official_assets.py` was re-run for
real against the actual game install right after (`19/19 official textures`,
including both new HUD icons this time, confirmed `318x319` like every
other Sprite-backed asset here) - `user://official_assets/` now has
everything this project currently maps.

**"Rules Reference" opens the real rulebook PDF (new 2026-09-23)** -
`PlayerHud`'s Gear-menu "Rules Reference" item (previously a mock) now
calls `OS.shell_open(RULES_REFERENCE_URL)` - Fantasy Flight Games' own
publicly hosted PDF, opened in the system browser, nothing fetched,
embedded, or redistributed by this project.

**Voice listening (new 2026-09-20, experiment branch)** - `VoiceListener` (a
`Label`, doubles as the status line above the command box) feeds spoken text
into the same `PlayerCommandRunner.run()` as the typed box. Audio/STT is the
third-party **Godot Whisper** addon (MIT, appsinacup/godot-whisper -
whisper.cpp + Silero VAD; node `CaptureStreamToText`, signal
`transcribed_msg(is_complete, new_text)`), deliberately NOT vendored: install
it via the Asset Library and download a Whisper model + the Silero VAD model
in the editor (Project > Tools > Whisper Models, lands in
`res://addons/godot_whisper/models/`, gitignored). **`CaptureStreamToText` is a
GDScript class of the addon (`capture_stream_to_text.gd`, extending the native
`SpeechToText` from its GDExtension), NOT a native class - `ClassDB` can't see
it** (the first version checked `ClassDB.class_exists` and always reported the
addon missing). `VoiceListener` checks `ResourceLoader.exists()` on the script
+ `ClassDB.class_exists("SpeechToText")` for the extension, then `load()`s the
script and drives it via `set()`/`connect()` (also `status_changed`, shown in
the status line), so the project compiles and runs without the addon. The
language model `.bin` loads as a `WhisperResource`; without the Silero VAD
model the addon still commits sentences (punctuation / window timeout) but
slower. Verified headlessly: script loads, native class present, model loads
as `WhisperResource`, `language_model`/`vad_model`/`record_bus`/
`initial_prompt` exist. The addon itself is untracked (not committed).
**Push to talk (2026-09-20, now the DEFAULT mode)** - a checkbox next to the
device picker switches between it and the hands-free wake-word mode
(`_start_engine()` rebuilds the engine). Hold `PTT_KEY` (V): `_unhandled_input`
starts collecting the mic (`_process` drains the `AudioEffectCapture` into
`_ptt_frames`; the buffer is cleared at key-down so nothing older leaks in),
release sends it - `_transcribe_recording()` runs on a worker `Thread`
(`resample` to 16 kHz then a single `transcribe` call on the addon's NATIVE
`SpeechToText` node - MEASURED on real speech (a Windows-TTS clip of "Hey DM,
hero two attack the green bandit", 3.9 s): small.en-q5_1 ~120-140 ms,
large-v3-turbo-q5_0 ~400 ms, no first-call warm-up penalty, both transcribed
it perfectly; an earlier "4.6 s" figure was a pure test TONE, which makes the
decoder babble - not representative. Do NOT pass a reduced `audio_ctx` to
`transcribe()`: it halves the time but made the large model return just "It"),
and the text is emitted as `command_heard` with NO wake word needed
(the parser still strips one if said). Recordings under 0.4 s or below
`LOUD_PEAK` are dropped without asking Whisper (it echoes its prompt on
silence - a pure tone came back as " DM"). No rolling window, so no
contamination from earlier speech. Verified headlessly: `resample`/`transcribe`
exist and work with the real model; key handling, threading and the UI are
unverified in-editor. `_load_model()` prefers `PREFERRED_MODELS` (small.en,
base.en, small, base) over whatever else is in the models folder, so the small
model (`ggml-small.en-q5_1.bin`, 181 MiB, downloaded from
huggingface.co/ggerganov/whisper.cpp, same source as the addon's own
downloader) is used even with the large one still present. The addon's
"Unsupported GPU" message (RTX 3070) is its OpenCL backend rejecting non-Adreno
GPUs; it just falls back to CPU, which is plenty fast for command-length audio

**Silent-mic diagnosis (2026-09-20)**: the addon reported "signal is silent
from 'Default'" and Whisper printed "thank you"/echoed the prompt - it
hallucinates on silence. Verified headlessly that a MUTED bus still feeds
`AudioEffectCapture` at full level (peak ~0.7, same as unmuted), so the bus
setup is not the cause - the OS/default input device is. Added: an input
device `OptionButton` above the status (`AudioServer.get_input_device_list()`,
switches live), a live mic-level meter in the status line
(`input_level_changed`), a guard that drops transcripts unless the mic was
audibly loud (`LOUD_PEAK`) within `SOUND_MEMORY_MSEC` (kills the silence
hallucinations), and a sentence-style `initial_prompt` (the old
"Colours: ..." list got echoed back) - `start()` then just shows "Voice off - ..." (also for a missing
model or `audio/driver/enable_input`, now set to true in `project.godot`).
`start()` builds a muted `Record` bus with an `AudioEffectCapture` fed by an
`AudioStreamMicrophone`, sets the models, and passes an `initial_prompt` of
the wake phrase + chip colours + monster names to bias recognition. Only
COMPLETE sentences count; noise markers ("[BLANK_AUDIO]") are dropped. Wake
logic: a sentence containing the wake phrase is a command
(`VoiceCommandParser.has_wake_phrase`); a sentence that is ONLY the wake
phrase (`is_wake_only`) opens an 8 s window where the next sentence is a
command; everything else is ignored table chatter. No confirmation dialog
follows a command. **Entirely unverified** - I can't run a mic, the
addon's API here comes from its docs (property names `record_bus`,
`language_model`, `vad_model`, `initial_prompt`), and whether a muted bus
still feeds `AudioEffectCapture` needs a real test. No push-to-talk yet.

**Voice combat, expanded (2026-09-21)** - single words are hard for Whisper
("sword" alone was never heard; "attack John with sword" was), so combat is
sentence-based. `VoiceCommandParser._parse_attack()` now also reads a WEAPON
("attack John WITH the sword": everything after with/using/wielding ->
`weapon_text`) and the ROLL ("I rolled three", "got a 4", "3 successes":
`ROLL_WORDS` verbs rolled/got/scored/made/have/... or `SUCCESS_WORDS`, incl.
"a"/"the" between -> `successes`, -1 if unspoken); both go to
`PlayerInteractionController.attack(slot, monster, weapon_text, preset_successes)`
which skips "Which weapon?" when `weapon_text` names one of the hero's weapons
(`VoiceAnswerParser.match_choice()` on `weapon_name`) and skips "How many
successes?" when a number was given - anything not clearly given is asked as
before. The count dialog now asks for a SENTENCE ("I rolled three") but does
not depend on the verb: `VoiceAnswerParser.parse_number()` takes the first
number anywhere, and the homophones (to/too/for/won/ate) only count when there
is no real number AND the reply is <= 3 words ("I rolled it for three" = 3, not
4; "to" alone = 2). Recognition is primed with sentences: `PlayerDialog.
voice_prompt()` ("I rolled three." / "I use the sword. ...") via
`VoiceListener.context_prompt_provider`, plus `weapon_name_provider` ("Attack
with the sword."). The choice hint also now suggests "use the <name>". The successes question
now names the weapon in use ("... attacks X / with the Sword (damage 3, Slash)")
because the weapon question is often skipped (one weapon, or it was spoken).

**Voice for the rest of the mouse work (2026-09-21)** - three more commands
in `VoiceCommandParser._system_command()` (verbs "end_phase" / "show_monsters" /
"show_map", no target): "end phase" / "next phase" / "end turn" / "finish
round" (`END_WORDS` + `PHASE_WORDS`, incl. Whisper's "face"); "show monsters" /
"monster view" / "monsters" / "switch to the monsters"; "show map" / "world
view" / "back to the map" / "board". `PlayerCommandRunner` calls two Callables
set by `MissionPlayer` (it has the scene access): `_voice_end_phase()` presses
the End Phase button itself (so it obeys the button's rules - disabled outside
the player phase -> a "can't be ended right now" dialog) and
`_set_monster_display_visible(bool)` (the M key's function). No confirmation
for end phase (same "no mouse clutter" rule as attacks). The prompt hint got
"End phase. Show monsters.". Compile-checked only.

**Custom monster names by voice (2026-09-21)** - "attack Mieke" failed because
speech recognition can't spell an unusual name and my fuzzy matching allows only
1-2 edits ("Mikey" is 2 off). Two fixes: (1) `VoiceListener.
monster_name_provider` (set by `MissionPlayer` to the live monsters' custom
names) adds "Attack <name>." sentences to Whisper's prompt so it knows the
spelling; (2) `VoiceCommandParser._parse_attack()` retries by SOUND when nothing
matched: `_sounds_alike()` = same first letter + same consonant skeleton
(`_consonant_key()`: ck/c/q->k, ph->f, vowels and y dropped, doubles collapsed;
"mieke"/"mikey"/"micky"/"meeka" are all "mk"), key length >= 2 - a crude
fallback that only runs when the normal matching found nothing.

**Voice/typed interaction (2026-09-21)** - "hey DM, use the pile of dirt" /
"interact with the pile of dirt" / "trigger the pile of dirt".
`VoiceCommandParser.INTERACT_VERBS` = use / interact / trigger ONLY, on
purpose: never open/search/touch, so level designers aren't forced to name
actions to match a verb - WHICH action runs is chosen afterwards from the
prop's own available actions (`PlayerInteractionController._offer_actions()`,
the existing choice dialog, answerable by voice). `parse(text, monsters,
interactables)` now returns `verb` "attack"|"interact" plus `objects`
(`[{"entry", "label"}]` from `InteractionLabels.labelled()`); an object is
picked by its spoken name - every spoken word must match a label word
(`VoiceAnswerParser.word_matches()`: fuzzy, and spoken numbers match digit
words: "exploration two" -> "exploration 2"; `front_door` is spoken "front
door"), keeping only the matches with the fewest extra words so "exploration
2" isn't confused with "exploration 20" while plain "exploration" matches every
numbered token and the runner asks "Which one?". `PlayerCommandRunner` gained
`labels` (refreshes them before parsing), `_run_interact()` and a shared
`_pick_hero()` (spoken hero / only hero / asked), then calls the new public
`PlayerInteractionController.interact(slot, entry)`. `VoiceListener.
vocabulary_provider` (= `InteractionLabels.spoken_names`) works up to three
object names into Whisper's prompt as command sentences so names like "pile of
dirt" are recognised. Parser cases tested headlessly; the runner/dialog flow
and real-mic recognition of custom names are unverified.

**Interaction labels (2026-09-21)** - first half of voice control for
interaction: `InteractionLabels` (a `Node3D` under `layered_map`, so it hides
with the world in the M view; `MissionPlayer.interaction_labels`) floats a name
`Label3D` over every prop a hero can interact with RIGHT NOW: `props
["interactible"]` not false, `MissionData.is_effectively_visible()`, and
`MissionRuntime.first_available_action()` non-null (so an exhausted single-shot
action or unmet conditions = no label; a removed prop = no label; a moved prop's
label follows). Text = `reference_name` else `mesh_item_name`; **duplicate names
are numbered** ("exploration 1", "exploration 2") so each is speakable.
`labelled()` -> `[{"entry", "label"}]` is what a voice command will resolve
against (NOT built yet: "interact with exploration two" + choosing the action
is the next step). Re-evaluated every `REFRESH_SEC` (0.3 s) by a `Timer`
instead of hooking every state change (effects, removals, moves, stage reveals,
round counter) - simple and can't miss a case. Labels are billboards with
`no_depth_test` (readable behind tall props). **Size follows the camera
distance** (`_process()`, per frame; the first version used `fixed_size`,
which kept them huge next to a shrinking map when zoomed out - "zooming out is
for an overview, losing label visibility is ok"): `pixel_size = PIXEL_SIZE *
min(distance, FULL_SIZE_DISTANCE)`, i.e. a constant on-screen size (~27 px, the
`PIXEL_SIZE`/`FONT_SIZE` knobs) up to `FULL_SIZE_DISTANCE` (25), then it stops
growing in world terms so the text shrinks as you zoom out, fading out from
`FADE_START_DISTANCE` (40) and hidden at `HIDE_DISTANCE` (70). Verified
numerically headlessly (27 px at 5/15/25, 19 at 35, 15 at 45, 11 at 60, gone
at 70) - the constants are tuning guesses, adjust after looking. Placed at the middle of the
footprint `LABEL_LIFT` above the cell base (GridMap Center is OFF, so
`map_to_local` is the corner). New `MissionRuntime.log_evaluations` (default
true) gates the two per-check debug prints; the labels pass turns it off so
the console isn't flooded. Verified headlessly in a scene (autoloads are
unavailable in `-s` mode): available/duplicate/custom-name/not-interactible/no-
actions/used-single-shot/hidden cases, label positions, follow-on-move,
removal. **The on-screen size maths is checked numerically but not
visually** - tune `PIXEL_SIZE`/the distance constants after a look.

**Voice context (2026-09-21)** - speech is interpreted by what is on screen.
`PlayerCommandRunner.run(text)`: while a `PlayerDialog` is open the speech is an
ANSWER to it (`PlayerDialog.try_voice_answer(text)`), otherwise a command
(`VoiceCommandParser`). The dialog tracks what it is asking (`_voice_kind`:
ok / yes_no / count / choice / narrative, `_voice_options` = the option NAMES
via `VoiceAnswerParser.option_name()`, i.e. the label minus " (damage 3,...)")
and presses its own buttons: **ok** -> "ok/okay/continue/done...", **yes_no**
-> yes/no words, **count** -> a number 0-99 as digits or words ("three",
"twenty five", homophones "to"/"for", "I rolled four"; entered then OK'd; out
of range -> hint), **choice** -> by name ("sword" beats "Sword of Light" - an
exact/shorter name wins; identical names stay ambiguous), by ordinal/number
("first", "second", "two", "last") or "cancel"/"never mind" (the trailing Cancel
button), **narrative** -> "next"/"ok"/"back". A disabled option can't be
picked. `VoiceAnswerParser` (static, pure text, headless-tested) holds the
matching. When a mic is listening (`MissionPlayer` sets
`dialog.voice_hints_enabled = voice_listener.start()`) a hint line under the
buttons says what can be said ("Voice - Say a name or number - 1: Sword | 2:
Sword of Light - or \"cancel\"") and, after a miss, why ("Didn't catch which
option - ..."). The typed `CommandInput` answers dialogs the same way.
Verified headlessly: the parser cases and a real dialog closing on spoken
answers; unverified with a real mic/in the editor.

**Weapons (new 2026-09-19)** - `Weapon` (Resource): `weapon_name`, `damage`
(per success), `damage_types` (`Vulnerability.Kind` list), `weapon_range`
(int >= 0, 0 = melee; not named `range`, a GDScript built-in) and `reach`
(bool) - range/reach are data only, nothing reads them yet. `summary()` =
one-line description for pickers. `WeaponCatalog` (never instantiated) lists
the pickable weapons - generic invented placeholders (Sword 3 slash, Dagger,
Mace, Warhammer, Spear w/ reach, Bow range 5, Sword of Light slash+lumos,
Flame Staff), edit freely. **Embark**: after the party page,
`EmbarkDialog.ask_loadouts(roster)` shows a second page where each hero
picks TWO weapons (dropdowns, duplicates allowed; defaults = the first two
catalog entries) and returns `{slot: Array[Weapon]}`, kept in
`MissionPlayer.player_weapons` and handed to
`PlayerInteractionController.hero_weapons`. When attacking, a hero with two
weapons is asked "Which weapon?" (`ask_choice`, Cancel aborts) before the
successes prompt. No weapon authoring UI, no equipment beyond this.
**Unverified in-editor.**

**Vulnerabilities (new 2026-09-19)** - `Vulnerability` (never instantiated,
enum namespace like `MonsterChip`): `Kind` = physical PIERCE/SLASH/CRUSH +
magic LUMOS (light)/AQUOS (water)/IGNOS (fire)/MORTOS (dead)/TERROS
(earth)/ANEMOS (wind); helpers `is_physical()`/`is_magic()`/`all()`/
`display_name()`. A monster has three lists of them - `weaknesses`,
`resistances`, `immunities` (`Array[int]` of `Kind` values) on
`MonsterTemplate`, copied onto `RuntimeMonster` by `register_monster()`.
Authored as checkbox grids in `MonsterPropertiesDialog`. **Data only - combat
doesn't read them yet**, and nothing stops the same kind being in more than
one list. **Unverified in-editor.**

**Combat, first step (new 2026-09-19)** - players attack monsters by
dragging a hero portrait from the dock onto a monster in the M view.
`PlayerInteractionController.monster_display` (plain var, assigned by
`MissionPlayer._ready()`) tells it the M view is showing
(`_monster_view_active()`): drags then skip the world raycast/highlight and
`_end_drag()` resolves the drop with `MonsterDisplay.monster_at(screen_pos)`
- a ray vs per-stand pick boxes (`_stand_hits`, rebuilt by
`refresh_monsters()`; the figures have no collision shapes) returning the
nearest `RuntimeMonster`. A hit calls `_attack_monster()`: an `ask_count`
asks the table for its FINAL number of successes (dice, abilities and
potions all happen outside the engine), then
`MissionRuntime.resolve_attack(monster, successes, weapon = null)`.
The `weapon` is one of the hero's two embark weapons (see **Weapons**
below; `Weapon.placeholder()` = Sword/3/SLASH is only the null fallback).
Per weapon damage type: a monster weakness to it = +1 weapon damage, a
resistance = -1 (floored at 0), ANY immunity match = the attack does 0 (no
defense roll). Then damage = successes x adjusted weapon damage; unless
immune the engine rolls `randi_range(0,
monster.defense)` and subtracts it (floored at 0); the result comes off
`monster.hitpoints`; at <= 0 the monster is defeated and
`release_monster()`d (chip freed, gone from the M view), else
`monsters_changed` refreshes the M view's HP label. Returns a breakdown
dictionary shown in a large dialog (`PlayerDialog.ask_ok(text, true, large =
true)`; `_apply_panel_layout()`, `LARGE_MARGIN` 80px, 28pt text, layout
restored afterwards). New monster property **`defense`** (int >= 0, default 0)
on `MonsterTemplate` -> `RuntimeMonster`, editable in
`MonsterPropertiesDialog`. No hover highlight over monsters, no weapons, and
"defeated" is hitpoints <= 0 (the spec said "under 0" - ambiguous).
**Unverified in-editor.**

**Monster properties (new 2026-09-19)** - `Effect.spawn_monsters` is now
`Array[MonsterTemplate]` (was folder strings; no migration, nothing used it
yet). `MonsterTemplate` (design time): `folder`, optional `custom_name`
(blank = the generic type name, "Bandit"), `hitpoints` (int >= 0, default
20), `level` (int >= 0, default 1) - more to follow. `register_monster(
template)` copies them onto the `RuntimeMonster` (`custom_name`,
`hitpoints`, `level`, `display_name()`), so they're inherited at play time.
Authored in the "Monsters…" nested Window of both effect dialogs (per row:
type, a summary label, a "Properties…" button, reorder, remove; "Add
Monster" creates a default template). The properties themselves live in
their own `MonsterPropertiesDialog` (name/HP/level, one instance per effect
dialog, applies edits through that dialog's undo-tracked `_commit_field`) so
more properties can be added without crowding the list rows. Shown as the display name in the spawn dialogs and, in
the M monster view, as a floating label "Name / HP n · Level n" on each
stand. **Unverified in-editor.**
Authorable in both `ObjectivesDialog.gd`/`PropActionsDialog.gd` (own copies)
via a "Spawn Monsters" type: a spawn picker plus a "Monsters…" button
opening a lazily-built nested Window (monster dropdown per row, ↑/↓ by
index, ×, Add Monster). **Unverified in-editor.**

**One variable registry, three ways to fill it**: `MissionVariable` (name +
Type enum [BOOL/INT/FLOAT/STRING] + default_value) declares a custom
variable in `MissionData.custom_variables` - authored via
`MissionVariablesDialog.gd` (new 2026-09-14, see **Creator tooling**
below). **Without a declaration here, a `Condition`/`Effect` referencing
that name is silently inert** - `MissionRuntime._declared_type()` returns
null for an unknown name, so an `Effect` writing it gets skipped
(`push_warning()`) and a `Condition` reading it always evaluates false.
Confirmed as a real bug report 2026-09-14 ("I set up a conditional
action, the effect fires but the condition never becomes true") - the
Condition/Effect were both authored correctly, `key_retrieved` (the name
being written/read) had just never been declared anywhere, because
nothing in the Creator could do that until this dialog existed. The
runtime provides its own
built-ins (round_number, player_count, ...) using the same shape without
being authored. A variable's value can come from: the runtime advancing it
itself (round_number), an `Effect` writing it (a prop action fires), or a
posed yes/no question answered by the table (since some things - "is a
player on tile 2a" - can't be computed, only asked, and the honest answer is
the whole point: "if they lie they ruin their own game"). All three look
identical to a `Condition` reading the variable - "asked" isn't a special
condition type, just a variable source. Type is checked against `type` at
evaluation/mission-load time (push_warning() + skip on mismatch), not in the
Inspector - a per-variable-typed widget would need a custom
EditorInspectorPlugin, more tooling than this needs right now.

**`PropAction`** (on `InteractableEntry.actions`) — action_id + description +
`effects: Array[Effect]`. What a player can report doing to a prop ("push" /
"You can push this lever"). Firing one applies its effects immediately - the
event-driven half of the trigger system below.

**Action name (2026-10-31)**: `PropAction.action_name` (translatable, a "Name:" field in the Actions editor) is what the table picks and what voice control listens for; `action_id` stays a technical id for triggers (`fire_event`) and is never shown. `PlayerInteractionController._offer_actions()` shows the name as the choice with the description in a smaller line below it (`PlayerDialog.ask_choice(..., option_details)`, list layout; an underscore in a name is spoken as a space); an action with no name keeps the old look (the description is the choice).

**If / Else and Repeat effects (2026-11-15)**: two more `Effect.Type`s (appended, `IF_ELSE`, `REPEAT`), for control flow inside any effects list. **If / Else**: when ALL `Effect.branch_conditions` hold (empty = always) the effects of `pass_effects` ("Then") run, else those of `fail_effects` ("Else", may be empty) - the same two lists a Test / Ask Question use; not to be mixed up with `Effect.conditions`, which decides whether the effect is applied at all. **Repeat** (a "for"): `pass_effects` run `repeat_count` times - a `LevelFormula` count like the random spawn's (difficulty, player_count, round_number, the mission's INT variables; blank = 1; clamped to `Effect.MAX_REPEATS` 20, a broken formula = 0 with a warning) - with an optional `loop_variable_name` (declared INT the mission may write) set to 1, 2, 3... before each run (it keeps its last value), and optional `branch_conditions` that are checked before every run and end the loop the first time they fail (a "while" with a limit: count 20 + a condition). Either body can hold any effect (nested If / Repeat / Test / Ask Question...). `MissionRuntime._run_if_else()` / `_run_repeat()` / `repeat_count()`; `EffectEditor`: "If / Else" and "Repeat" in the type picker, one button ("If / Else… (then / else counts)", "Repeat N×…") opening `_open_branch_editor()` (one small Window for both: counter + count + conditions + the effect lists, a nested one replaces its content like the Test editor), `MacroCapture` discovers `branch_conditions`. Headless-checked (loop with counter, if both ways, empty condition, while-style stop, cap, broken formula, nesting, effect conditions still gating, the editor rows and window); the window was not seen on screen. Not built: a "for each hero / monster" loop (the app has no hero positions; a monster loop would need the effects to say "this monster"), the campaign editor's effect rows do not offer the two (they only allow Set Variable / Math).

**Condition on Monsters / Damage Monsters effects (2026-11-20)**: two more `Effect.Type`s (appended, `CONDITION_MONSTERS`, `DAMAGE_MONSTERS`) - "ring the bell: 4 monsters become Enfeebled", "the ceiling collapses: 3 damage to 2 random monsters". Fields `monster_count` (a `LevelFormula` count like the random spawn's, BLANK = all; `MissionRuntime.monster_effect_count()` gives -1 for all), `monster_condition` (a `MonsterCondition.Kind`, default Enfeebled) and `monster_damage` (default 3). `MissionRuntime._apply_to_monsters()` picks the monsters at random among the live ones - for a condition only those that can get it (not immune, not already having it) so the effect is not wasted -, applies it through `add_condition()` / `damage_monster()` (so the wake rules of unaware monsters apply, damage is direct: no defense roll, weakness or resistance; a defeat goes through `monster_defeated` like any defeat: dialog, loot, defeat effects) and shows the table one dialog with who was hit (logged as "Monsters", text built per log language). Editor: "Condition on Monsters" / "Damage Monsters" in the type picker with a condition picker or a damage spin box and a "Monsters:" formula field. **Which monsters** (same day): a picker on both rows - Any monster / Group: X (`spawn_group_id`) / Spawned at: X (`target_object_id`) / Type: X (new `monster_folder`, a `MonsterDisplay.REAL_MONSTERS` folder), one at a time like Wake Monsters; the runtime only treats an id as a filter when that group / spawn area exists (an id left over from another effect type filters nothing), and `group_use_count()` / `spawn_use_count()` count these effects (and Wake Monsters for groups, which was missing) so deleting one still warns. Headless-checked (2 of 4 with one immune, the rest with a blank count, damage to `player_count` monsters with defeats, each filter, both editor rows); not played in a mission. **Percentage damage** (2026-12-04): `Effect.monster_damage_mode` (`DamageMode` POINTS / PERCENT_CURRENT / PERCENT_MAX, older effects load as POINTS) - a picker next to the Damage spin box ("hitpoints" / "% of current health" / "% of max health", the spin then goes up to 100); `MissionRuntime.damage_amount(effect, monster)` takes that percentage of each monster's own hitpoints, rounded down but at least 1, and the dialog says how much each one took. Headless-checked (50 pts, 50% of 25 = 12, 50% of 40 max = 20, 1% min 1, editor row builds). Not built: monsters near something (positions), several filters at once. **Monster Target effect** (same day, `Effect.Type.MONSTER_TARGET`, appended): "all the wolves go for Brynn" - every live monster matching the same "which monsters" filter (`MissionRuntime.monsters_matching()`, shared with the two effects above) gets `RuntimeMonster.forced_target_rule` (a `TargetRule` from `Effect.target_rule_kind` / `target_hero_slot`; saved in `to_dict()`), which `MonsterTargeting.choose_target()` tries FIRST (before the Duelist defense ability and the template's rules); when it finds nobody (the hero is not in play / not attackable this activation) the monster's own rules decide. `target_rule_kind` -1 ("Their own rules again" in the editor) clears it. Only monsters on the board when it fires; monsters spawned later keep their template's rules. Silent (nothing shown to the table). Editor: "Monster Target" in the type picker = the which-monsters picker + "Go for:" (every TargetRule kind, a hero picker for Fixed hero). Headless-checked (wolves 120/120 on Brynn while a bandit stays random, fallback without Brynn, save round trip, reset, editor row).

**Monster Boon (2026-12-01)** - `Effect.Type.MONSTER_BOON` (appended; "Monster Boon" in the editor): `monster_boon` DAMAGE / SPEED adds `boon_amount` to `RuntimeMonster.damage_round_bonus` / `speed_round_bonus` (the round bonuses defense abilities already use: they stack, are saved, count in attacks, tactics and tracked movement, and are cleared after the monster phase), HEAL recovers `boon_amount` hitpoints at once. Same "which monsters" filter and `monster_count` formula (blank = all) as Damage Monsters; HEAL only picks wounded ones. One dialog lists who got what (logged as "Monsters"); the M view nameplate shows "Damage +2, Speed +1". Goes through `MissionRuntime._apply_to_monsters()`. Monsters spawned later in the round do not get it. Tactics now add the speed bonus; "Enfeebled: damage reduced from N" uses the damage incl. bonuses (`full_attack_power()`); the app-moved attack counted `next_activation_damage` twice (fixed). Headless-checked (all three, filter, save round trip, cleared after the round, editor row); not played in a mission.

**Highlight areas + the Highlight Area effect (2026-11-15)**: `HighlightArea` (`scripts/HighlightArea.gd`, an `OutlineNode` entity like `LosBlocker`/`MonsterSpawn`, `cells` = tile squares, `MissionData.highlight_areas`, found by `find_node_by_id()`, `highlight_use_count()`) is a set of floor squares drawn in the editor that an effect can light up: `Effect.Type.HIGHLIGHT_AREA` (appended; `target_object_id` = the area, `message` = the text, blank = "<hero>: place your figure on one of the highlighted squares.", `{hero}` = the acting hero, `$1`.. via `message_variables`; the row reuses the Show Message text box + "Variables…"). "Climb the tree, on a success you land on one of the highlighted squares" = a Test whose pass effects hold a Highlight Area effect. Runtime: `MissionRuntime.apply_effect()` queues `{area_id, hero, message, variables}` (`drain_pending_highlights()`, `highlight_text()`); `MissionPlayer._run_highlight()` (drained at the same two sites as the monster spawns) shows the squares (`LayeredMap.show_spots()` = gold squares pulsing, `clear_spots()`), frames the camera on them (when "auto camera" is on), waits on a dimless `ask_ok` (logged as "Placement") and clears them; skipped with a toast in a debug fast start. Nothing is tracked afterwards - the table moves the figure. Editor: Palette > Misc > "Highlight Area" (`DrawTarget.HIGHLIGHT_AREA`, `highlight_paint_mode`, `active_highlight_area_id`, `create_highlight_area()`, `_toggle_highlight_cell_at_cursor()`; exclusive with the other paint modes), teal overlay (`LayeredMap.refresh_highlight_overlay()`, `HIGHLIGHT_COLOR`), outline rows / context menu (Move to…, Delete, with a warning when effects use it) / properties panel squares list / box and click select / Delete key, moves and turns with its stage (`StageTransform`), hidden with its stage's eye. Problems checker: `no_highlight_area` / `missing_highlight_area` errors and `empty_highlight_area` warning. Headless-checked (draw, overlay, outline row, mode exclusivity, stage move, use count, validator, runtime queue + texts, spots on/off, delete + undo, save/load round trip, the effect row); **the Player flow (`_run_highlight`, dialog, camera) was not run in a real mission and the editor look was not seen on screen**. New texts are `tr()`-wrapped (English fallback until translated). Not built: a "Place hero" check or a choice of one square (the table picks), a highlight that stays after the dialog, per-effect colours.

**Blank conditions are flagged (2026-11-15)**: a condition with no variable chosen (what "Add condition" creates) can never hold, so the action / trigger / effect / objective it guards silently never happens (found when a token's action stopped being offered). `MapPlanValidator._check_blank_conditions()` adds a `blank_condition` WARNING to the Problems list for every place a condition hangs (triggers, prop actions - with a Show button to the prop -, objectives, optional objectives' appear conditions, effect and branch conditions, monster spawn conditions). The runtime is unchanged (a blank condition is still false).

**Actions for certain heroes only (2026-11-14)**: `PropAction.heroes` (Array[int] of `HeroCatalog` slots, empty = every hero; `allows_hero(slot)`) - e.g. Syrus's bird setting a barricade on fire. `MissionRuntime.first_available_action(entry, hero_slot = -1)` / `available_actions(entry, hero_slot = -1)` skip an action the hero may not use (-1 = any hero, used by the floating labels, which are not about one hero); `PlayerInteractionController` passes the dragged hero for the hover highlight, the drop test and the choice list (voice commands too, through `_offer_actions()`), so a prop whose only action belongs to another hero does not light up for you. Editor: a row of hero check boxes per action in the Actions window (none ticked = everyone). Not done: a voice command by a hero without a fitting action just does nothing (no message); effects have no hero filter of their own.

`PropAction` also has `conditions: Array[Condition]` (new 2026-09-14,
implicit AND, empty = always available - same convention as every other
conditions list) gating whether this SPECIFIC action is currently
OFFERED at all, e.g. a "search" action only while `chest.searched` is
false. Separate mechanism from `InteractableEntry.props["interactible"]`
(a manual whole-prop on/off switch) - both apply together.
`MissionRuntime.first_available_action(entry) -> PropAction` (nullable) is
a cheap EXISTENCE check (is there anything to interact with at all);
`available_actions(entry) -> Array[PropAction]` returns the FULL
candidate list, in declared order, for a real choice - `PlayerInteractionController`
uses the first for its hover highlight and the second to build a
`PlayerDialog.ask_choice()` picker (Cancel always included) once the drag
is released, so a prop offering several simultaneously-available actions
(e.g. a tree with "pick fruit" and "climb") actually lets the table
choose which one, rather than always firing whichever happens to be
first (see that script's own entry below).

`PropAction` also has `single_shot`/`already_used` (new 2026-09-14, same
one_shot/already_fired shape as `MissionTrigger`, but a deliberately
SEPARATE gate from `conditions` above rather than folded into it -
`conditions` is author-defined state, this is intrinsic "has this action
already fired" runtime bookkeeping, same split `MissionTrigger` already
draws). Requested so an action like "open door" can become permanently
unavailable once used, without needing an author-managed variable just to
fake that. `fire_prop_action()` sets `already_used = true` after firing,
same "mutate the loaded resource directly" safety as
`MissionTrigger.already_fired` (`MissionIO.load_mission()` uses
`CACHE_MODE_IGNORE`, never saved back). `first_available_action()` (the
existence check gating hover-highlight) skips an exhausted single-shot
action, same as one whose `conditions` don't hold - but
`available_actions()` (the picker's candidate list) deliberately does
NOT: an exhausted single-shot action still appears there, so
`PlayerInteractionController`'s `ask_choice()` picker can show it with its
button disabled rather than silently removing it - "the UI must still
show them, but the button must be disabled" was the exact request. Wired
through `PlayerDialog.ask_choice()`'s new `option_disabled: Array[bool]`
parameter (defaults all-enabled, so its one pre-existing caller and any
future one that doesn't care both work unchanged) and
`_set_buttons()`'s new `spec.get("disabled", false)` read - see
`PlayerDialog.gd`'s own entry below. Defaults `single_shot = false`
(unlike `MissionTrigger.one_shot`'s `true` default) - most prop actions
(push, search, talk) are naturally repeatable, this is an opt-in for the
ones that aren't. Authored via a "Single shot" `CheckBox` in
`PropActionsDialog.gd`'s per-action block (see that script's own entry
below) - `already_used` itself has no authoring UI, it's pure runtime
state that's always `false` again the moment a mission is freshly loaded
(Creator and Player never share a live `MissionData` instance).

**"Show Stage": board setup + group visibility cascade** (new 2026-09-14) -
an `Effect.Type.SHOW_STAGE` firing means "reveal this `MissionGroup` as
part of play." Built to deliver on the "exploration" goal `MissionGroup.
visible` was always meant for (rooms behind a door shouldn't be
known/visible until discovered) - firing one does two things, in order:
1. Shows the table a setup dialog listing the physical pieces the
   revealed stage needs - floors, then pillars, then props, then hazards
   (`MissionData.get_stage_requirements(group_id)`, `MissionPlayer.
   _format_stage_pages()`, `PlayerDialog.ask_narrative()` - its first
   real caller).
2. Makes the group (and, by cascade, everything under it whose OWN
   `visible` is also true) actually paintable -
   `MissionData.is_effectively_visible(node)` walks a node's own
   `visible` AND every ancestor group's `visible`; `LayeredMap`'s
   Player-only paint pass (see that script's own entry below) skips
   anything that isn't. GridMap has no per-cell hide, so "invisible"
   really means "was never painted" - a reveal repaints.

Used TWO ways, one mechanism either way:
- **Automatically at game start**, for whichever group contains the
  tile under a `player_spawn_cells` entry -
  `MissionData.find_starting_group_ids()` (converts each spawn
  tile-square to its near-corner fine cell, the same formula
  `LayeredMap.get_tile_square_world_corners()` uses, looks it up in
  `floor_occupied_cells`, resolves that placement's `parent_id`). A
  mission with no groups authored, or whose spawn area isn't grouped,
  contributes nothing - a silent no-op, no regression for missions that
  don't use this.
- **Authored**, like any other effect - attach a SHOW_STAGE `Effect` to a
  `PropAction`'s or `MissionObjective`'s `effects` ("when this door
  opens, reveal the next room"). `MissionRuntime` (a `RefCounted` with no
  scene/UI access) can't itself show a dialog or touch `LayeredMap` when
  one fires, so `apply_effect()` just queues the target group id
  (`_pending_stage_reveals`, drained via `drain_pending_stage_reveals()`)
  for `MissionPlayer` to act on afterward - see that script's and
  `MissionRuntime`'s own entries below for the exact drain points.

**Effects keep their list order (2026-12-04)**: before an effect that shows a dialog (Show Message, Test, Ask Question, Loot) `MissionRuntime._flush_world()` lets the owner carry out what earlier effects of the list queued for the board (stage reveals, Table switch, removals, show / hide, moves, spawns, highlights): signal `world_flush_requested` -> `MissionPlayer._on_world_flush_requested()` -> `drain_world_queues()` (the one drain routine `_advance_to()` / `_on_objectives_progressed()` now use) -> `mark_world_flushed()`. So "Show Stage, then Show Message" shows the message after the stage setup; a message listed first still comes first. Without a listener (CampaignState's throwaway runtime) nothing changes. Headless-checked (message, stage, message in that order; no listener = old behaviour, no hang); not played in a mission.

`MissionPlayer.show_stage(group_id)` is the actual orchestrator (flips
`group.visible = true` FIRST so `is_effectively_visible()`'s ancestor
walk sees this group - and its now-reachable descendants - correctly
when computing requirements, shows the dialog, then
`LayeredMap.repaint_visible_entries()`) - idempotent, a no-op if the
group is already visible, so a duplicate detection result or a re-fired
trigger can't show the setup dialog twice.

**`PlayerStart` (2026-11-06, branch `feature/table`)** - the hero start squares are an `OutlineNode` entity like `MonsterSpawn` / `LosBlocker`
(`scripts/PlayerStart.gd`, `cells: Array[Vector3i]` = tile squares), `MissionData.player_starts`; they show in the outline tree ("Player Start N (M squares)",
`SelectionType.PLAYER_START`), can be moved into a stage / Table (context menu Move to…, Delete Player Start), are found by `find_node_by_id()`, selectable in the
3D view (click, Ctrl, box) and edited with Draw: `CreatorController.active_player_start_id`, `create_player_start()`, `set_active_player_start()`; drawing a
square goes into the start that sits in the WORKING GROUP (the active one if it is there, else the first one there, else a new one - so a start belongs to
the stage it was drawn for); clicking a square that already belongs to any start removes it from that start. A start's squares always move together (move the
whole start to another stage with Move to…; draw separate squares per stage to get separate starts). The yellow editor overlay skips starts in stages hidden
with the eye (`LayeredMap.refresh_start_overlay()`). The Misc tab's Player
Start button just starts drawing. **The P hotkey is gone** (tutorial text updated). The old flat `player_spawn_cells` is LEGACY: `MissionData.upgrade_legacy_starts()`
(idempotent, called by `MissionIO.load_mission()` / `load_game()` and the accessors) turns it into one PlayerStart per Table (by the floor under each square) and
empties it. Accessors: `all_start_cells()`, `player_start_cells_of(table_id)` (uses `table_of(start)`). `StageTransform` moves/turns the starts inside the selection,
`StageBuilder` (heroes start) creates a PlayerStart in the new stage, `MapPlanValidator.validate_mission()` takes its start creatures from the entities (table via
parent). Headless-checked (legacy upgrade of the shipped tutorial mission, tree entry, toggling, per-Table starts, undo, delete, stage move, stage builder); the Player
switch flow was not re-run after this refactor, the outline was not looked at on screen. Not done: highlighting all squares of a start in the Player before round 1
differently per start, a start deciding which stage is revealed first (`find_starting_group_ids()` still goes by the floor under the squares).

**Which Table a mission starts on (2026-11-06)** - the main table (everything outside a Table) is implicit and normally first, but a mission whose pieces all sit
inside Tables left it empty and the Player showed nothing (found in `DemoMission2`). `MissionData.start_table_id` ("" = automatic, `Effect.MAIN_TABLE` = the main
table, else a Table id; set by "Start the mission here" in a Table's context menu / "Start the mission in the main table" on the root row; the tree shows
"(starts here)") and `initial_table_id()` (explicit choice, else the main table when it has floor, else the first Table with floor). A FRESH `MissionPlayer`
game sets `active_table_id = initial_table_id()` before painting (resumed saves keep theirs; a debug snapshot replays later switches). The validator reports
`start_table_empty` (error) when the start Table has no floor, and `start_not_visible` (error) for a player start in a stage whose Visible box is off.

**Tables (2026-11-05, branch `feature/table`)** - a wrapper ABOVE stages, to "reset the table" (a magic portal that brings the party somewhere else).
`MissionTable` (`scripts/MissionTable.gd`, `extends MissionGroup`, no fields of its own) is a top-level group: a mission always has its **main table** (the
outline root - everything outside a `MissionTable`) plus any number of extra Tables; the working group is now two levels deep (Table > stage). Exactly one
Table is on the physical table at a time: `MissionData.active_table_id` ("" = main; an `@export` so it is saved with the embedded mission like the other
in-place progress, but only the Player changes it). `MissionData` helpers: `tables()`, `find_table()`, `table_of(node)` / `table_of_group(id)` (the
`MissionTable` at the top of the parent chain), `table_of_cell(tile_square)` (the Table whose floor lies under a square), `player_start_cells_of(table_id)`,
`get_component_usage(table_id)` (default `ALL_TABLES`); **`is_effectively_visible()` now also requires the node's Table to be the active one**, so every
Player-side consumer (painting, sight, labels, stage requirements, blockers) follows the table switch for free; `find_starting_group_ids()` looks at the
active Table's start squares only. **Player starts are outline entities (`PlayerStart`, since 2026-11-06, see below) - a start belongs to the Table it sits in
(parent chain; none = main)**, so tables must be drawn in DIFFERENT places of the editor space (no overlap - the validator reports `tables_overlap`; the board grid holds one
piece per cell anyway). **`Effect.Type.SWITCH_TABLE`** (appended; `target_group_id` = a Table id or `Effect.MAIN_TABLE`, "Switch Table" in `EffectEditor`):
`MissionRuntime` queues it (`drain_pending_table_switch()`, drained next to the stage reveals at both `MissionPlayer` sites) and `MissionPlayer._switch_table()`
does it: dialog "The table is reset!..." (skipped in a fast debug start), `MissionRuntime.clear_monsters()` (monsters are removed WITHOUT loot - decided with
the user: "people do not switch between pieces all the time, it's not a builder game"; going back is just another Switch Table effect, other ways exist inside
one table), `active_table_id` set + `MissionProgress.table_entry()` in the world log (debug snapshots replay it), repaint with every piece of the new Table
held back, `_rebuild_bounding_box()` (outline + camera jump now follow the active Table), the new Table's visible pieces announced page by page
(`_announce_pieces()`, extracted from `show_stage()` and shared with it), its starting stages revealed, and the start-square confirmation
(`_show_spawn_area_and_confirm()` uses the active Table's squares). Variables, objectives, loot, wounds and the round carry over. **Creator**: root context
menu "New Table" (a Table row has its own icon / colour, "New Stage", "Rename Table", "Delete Table" with a confirmation - its contents move to the main
table - and cannot be moved into a group), the working-group dropdown lists Table > stage indented, `CreatorController.working_table_id()` makes the
component limits and the "copies left" badges count PER TABLE (a reset hands the physical pieces back), a generated stage lands in the working Table. **Validator**:
`MapPlanValidator.validate_mission()` runs the checks per Table when extra Tables exist (messages prefixed `[Table "X"]` / `[the main table]`; each Table needs its
own start squares and walkable floor; `empty_table` warning), plus `tables_overlap`, `no_table` / `missing_table` for a Switch Table effect. Headless-checked in a
real Player (switch at BEFORE_PLAYER_PHASE through a trigger, fast and with dialogs: only the new Table is painted, the setup pages list its pieces, the
snapshot restores the table), the Creator logic and the validator; the outline / dropdown were looked at in a real window. Not built: hero placement
overrides per switch effect, remembering a Table's state when switching away and back, a tutorial step.

**"Test": attribute rolls, pass/fail branching, cumulative totals** (new
2026-09-14) - `Effect.Type.RUN_TEST`. The physical game resolves many
situations by having a player roll a dice pool for one of four attributes
(`PlayerAttribute.Attribute`: `INTELLIGENCE`/`WILL`/`AGILITY`/`STRENGTH`,
`scripts/PlayerAttribute.gd` - never instantiated, same shared-enum-
namespace pattern as `RoundCheckpoint`/`HeroCatalog`) and counting
successes - the engine never computes a hero's actual dice pool or bonuses,
it only asks for the already-calculated number and compares it, so the
enum exists purely to label which attribute a Test is about. The user
described three situations; two are built:
1. **Event-driven** - after a `PropAction`/trigger fires, the acting player
   rolls; the app knows `required_successes` internally but **NEVER tells
   the player that number** ("we don't expose the required successes...
   players can retry without knowledge") - `pass_effects`/`fail_effects`
   (both `Array[Effect]`) each run their own list, only consulted at all if
   at least one of them is non-empty.
2. **Cumulative** - the same roll, but instead of branching,
   `accumulate_variable_name` (optional, a declared INT variable) gets the
   RAW rolled successes ADDED to it (not set) across repeated attempts -
   e.g. 20 successes needed to put out a fire, spread over several tries.
   Checking whether the running total has reached its target needs no new
   mechanism - an ordinary `Condition` (`fire_progress >= 20`) already
   does it; the only missing piece was the ADD operation itself, which the
   user identified themselves as a genuine gap ("this operation is not
   possible with what we have now") - see `MissionRuntime._accumulate()`.
3. **Told-target / all-players negation** (e.g. "a pillar collapses, all
   players take 8 damage, an agility test negates") - explicitly deferred
   by the user ("we can ignore case 3 for now... it's a new kind of effect
   we should add later") once it became clear it isn't really a Test at
   all in this codebase's sense (no pass/fail branching, no hidden target -
   the roll's raw number would need to feed an arithmetic formula against a
   separately-applied numeric effect like damage, which doesn't exist yet
   either) - see Open items for the TODO.

**`pass_effects`/`fail_effects` make `Effect` genuinely recursive** (a
Test's pass branch can itself contain another Test) - proven safe already
via `MissionObjective.children`'s identical self-referential shape.

**Architectural fork this forced**: every other `Effect` is either
synchronous or "queue an id, let the caller (`MissionPlayer`, which HAS
scene access) act on it afterward" (`SHOW_STAGE`/`REMOVE_OBJECT`'s
`_pending_stage_reveals`/`_pending_object_removals`) - nothing downstream
ever needed to branch on the outcome, so `MissionRuntime` (a `RefCounted`
with no scene/UI access, by original design) never needed to itself await
anything. A Test breaks that: it must ask a question, get an answer, and
use it to decide which effects list to apply next, recursively - that
can't be deferred to "the caller sorts it out later", the caller doesn't
have enough context to re-enter a partially-applied effects list. So
`apply_effect()`/`apply_effects()` genuinely `await` now, which makes
them - and everything that calls them - real GDScript coroutines:
`_fire_triggers()`/`_check_current_objectives()` ->
`evaluate_checkpoint()`/`fire_event()` -> `fire_prop_action()`, each
gaining an `await` at its own call site (confirmed via Godot's own
documented behavior that a coroutine call site without `await` is a hard
PARSE ERROR, not silent breakage, so this ripple is self-checking). Only
TWO external call sites needed the same treatment:
`MissionPlayer._advance_to()` and
`PlayerInteractionController._offer_actions()`, both already inside
functions that were themselves coroutines.

**How `MissionRuntime` actually awaits a dialog without touching scene
nodes it doesn't own**: tried and rejected an injected `Callable` first
(`await some_callable.call(...)`) - research turned up real, documented
Godot inconsistencies awaiting a coroutine through `Callable.call()` (can
return an unusable `GDScriptFunctionState`), not something to build a core
mechanism on. Landed on a plain `var dialog: PlayerDialog`, assigned by
`MissionPlayer._ready()` right after construction (same "runtime-
constructed object, plain var, no `@export`/NodePath" pattern already used
for `interaction_dock.mission_runtime`), calling `await
dialog.ask_count(...)` directly - the exact same proven pattern
`MissionPlayer.show_stage()` already uses for `dialog.ask_narrative()`.
**A deliberate, narrow exception to "`MissionRuntime` has no scene/UI
access"** - Show Stage/Remove Object avoided touching the scene
specifically because nothing needed to branch on their outcome; a Test
can't use that trick, and the alternative is the less reliable option per
Godot's own known limitations here.

**`_run_test(effect, hero_name)`** - the actual mechanism: builds a prompt
("`<hero>`: perform a `<attribute>` test - how many successes?" or, with no
`hero_name` in context, just "Perform a `<attribute>` test - how many
successes?" - NEVER interpolating `required_successes`), `await`s
`dialog.ask_count(prompt, 0, 99)`, then independently: accumulates if
`accumulate_variable_name` is set, and/or compares-and-branches if
`pass_effects`/`fail_effects` isn't both empty. `hero_name` (new, optional,
default `""`) threads all the way down from `fire_prop_action()` (its one
real caller, `PlayerInteractionController._offer_actions()`, always has
one) through every intermediate function purely so the prompt can address
the acting player by name - blank when there's no acting player in context
(a checkpoint-driven `MissionTrigger`'s effects, for instance).

**Referencing a specific instance** — `InteractableEntry.reference_name`
(optional, e.g. "front_door") lets one prop's trigger react to another
named one's state ("if front_door is open, spawn a monster"). No special
resolution mechanism needed - variable names are already free-form strings,
so this is purely an authoring convention: the door's own "open" PropAction
writes a variable named e.g. "front_door.open", and anything else's
Condition just reads that same string. reference_name should be unique per
mission when set - not yet validated in-editor.

**`MissionTrigger`** (reworked - previously a fixed TriggerType enum
[ON_ENTER_REGION/ON_DOOR_OPENED/ON_MONSTER_GROUP_DEFEATED/ON_INTERACT/
ON_MANUAL] plus a free-text `effect_notes` "formal effect system comes
later" field) — now: `checkpoint` (RoundCheckpoint.Checkpoint, NONE if
event-driven instead) XOR `event_id` (non-empty = fires live the instant
that event happens - currently only a PropAction's action_id, but the same
mechanism covers future event sources like "a player dies"/"a monster dies",
deliberately left out of the loop for now), `conditions`, `effects`,
`priority` (int - tie-break among triggers sharing a checkpoint/event, lower
fires first; matters when one trigger's effect writes a variable another's
condition depends on), `one_shot`, `already_fired` (both carried over
unchanged).

**`MissionObjective`** (reworked 2026-09-12 from a flat, checkpoint-keyed
list into a **DAG** — `MissionData.objectives` now holds the DAG's ROOTS,
plural roots allowed, e.g. a main quest tree plus an independent "all
players died" LOSE fail-safe root that isn't nested under anything).
**There is no separate "is this the first objective" flag** - being a
root (an entry in `mission.objectives`) IS what makes a node active from
round 1, per `MissionRuntime._init()`'s own seeding (one independently-
watched group per root - see that method's own entry below). Root
membership is an ENFORCED INVARIANT, not something authored directly -
`ObjectivesDialog.gd`'s `_reconcile_root()` (new 2026-09-18, see that
script's own entry under **Creator tooling**) keeps "no incoming
connections" and "is a root" in permanent lock-step: connecting something
into a node un-roots it automatically, disconnecting its last remaining
parent re-roots it. Before this, a node could end up BOTH a root and
reachable as someone's child (silently double-evaluated) if it was
connected without ever being removed from `mission.objectives` - the
Creator's own "Add Node" button (renamed from "Add Root Objective" the
same day) is the only way to create a node at all, so every node starts
as a root simply because it starts with no incoming connections yet, not
because of anything special about the button. A
node has `conditions` (implicit AND, its own "achieved" check), `effects`
(applied once when achieved), `priority` (tie-break among SIBLINGS - nodes
sharing a `children` array, or among the mission's own roots), `children`
(DAG edges - **may be shared**: two different parents' `children` can
reference the exact same instance, since `Resource`s are reference types,
letting branches converge back together), `optional_objectives` (side
objectives valid only while this node is the active one - see
`MissionRuntime` below for what "active" means), and `already_achieved`
(runtime bookkeeping, mirrors `MissionTrigger.already_fired`).
"Final objective" is no longer a separate flag - it's simply a node with
an empty `children` array, and its `outcome` (WIN/LOSE) is only meaningful
there. Reaching one for real actually ends the game - **not cosmetic**:
failing a leaf (a paired LOSE-outcome sibling, or a round-limit baked
straight into a leaf's own `conditions`) is how a branch is lost, not just
won. `checkpoint` was **removed** from this class - see `MissionRuntime`'s
continuous-re-check design below for why a per-node "only check me at this
one checkpoint" restriction became redundant.

**Branch semantics, confirmed with the user during design**: exclusive,
not concurrent. When a node's conditions resolve and it has children, ALL
of them become "current" (watched) candidates, but the FIRST one (by
`priority`) whose OWN conditions later hold wins, and its siblings are
dropped entirely - no per-node "closed" flag needed, see `MissionRuntime.
_check_current_objectives()`. An "and do this too before proceeding" need
is already expressible via `Condition`'s own implicit-AND array on one
node, so no separate join/concurrent-branch concept was added - explicitly
rejected as unneeded complexity for what this project actually needs.
Optional objectives are evaluated **before** the main objective's own
check each tick, so a same-tick "also did the side thing" still counts
right up to the moment the main objective closes it off - the classic
example: main objective "find a way to the cellar", optional "steal a nice
item" - once the cellar is found, the item is no longer stealable (the
door traps the players), and this needs zero special "expiry" code: once
traversal moves past a node, that node just stops being evaluated, so its
optional objectives naturally become unreachable.

**`MissionRuntime` (new 2026-09-11, `scripts/MissionRuntime.gd`)** — the
runtime container `MissionData`'s own class doc used to say didn't exist
yet. `class_name MissionRuntime extends RefCounted` - the first *stateful*
`RefCounted` in the project (`RoundCheckpoint`/`MissionIO` are both
stateless namespaces); `Resource` would be wrong since this is explicitly
ephemeral per-playthrough state, and it has no business as a Node in the
scene tree. Constructed once by `MissionPlayer._ready()` from the loaded
`MissionData`, never persisted/saved back. Holds every variable's live
value in one flat `Dictionary` - both `MissionData.custom_variables`
(seeded from `default_value` at construction, each coerced against its
declared `type`, mismatches `push_warning()` + fall back to that type's
zero value - the validation `MissionVariable.default_value`'s own doc
promised but nothing implemented before this) and the built-ins
`round_number`/`player_count` (kept in sync via `sync_builtins()`, called
by `MissionPlayer` whenever round/roster changes) live in the same dict,
evaluated identically by every `Condition`/`Effect`.
- `evaluate_condition()`/`evaluate_conditions()` (implicit AND, empty →
  true) - look up the variable's declared type (`_declared_type()`: a
  small `BUILTIN_TYPES` const first, else linear search
  `custom_variables`), coerce `Condition.value` against it
  (`_coerce()` - exact `typeof()` match for BOOL/INT/STRING, FLOAT
  additionally accepts and widens a plain `TYPE_INT` so typing `5` instead
  of `5.0` into a float field doesn't spuriously warn), `push_warning()` +
  `false` on an unknown variable or a genuine type mismatch (a null/unset
  `value` falls through this same path automatically - `typeof(null)`
  never matches any declared type, no special-casing needed) - else
  compares the live value against the (coerced) target via
  `Condition.operator`. Now `print()`s every evaluation (variable,
  operator, target, current value, result) - added 2026-09-14 while
  chasing a real "conditional action never becomes available" report, see
  `_declared_type()`'s own entry below for what that turned out to need
  hardening against.
- **`_declared_type(name) -> int`** (changed 2026-09-14 from `-> Variant`)
  - `MissionVariable.Type`, or **`-1`** (was `null`) if `name` isn't
  declared. `Type.BOOL` is enum value `0` - `round_number`/`player_count`
  are both `Type.INT` (`1`), so a caller checking `declared == null`
  had literally never been exercised against a `0` result until a real
  custom `BOOL` variable was declared for the first time 2026-09-14 (once
  `MissionVariablesDialog.gd` made that possible at all). Whether
  `0 == null` actually misbehaves in this Godot version was never
  conclusively confirmed - fixed defensively to an unambiguous int
  sentinel rather than confirm-then-fix, given this project already hit
  ONE real GDScript cross-type `==` bug this same day (see Hard-won
  lessons: `PlayerDialog._on_button_pressed()`'s `int == String`). Same
  defensive treatment applied to `_coerce()`'s own `null`-means-failure
  return (a genuinely-coerced `false`/`0`/`""`/`0.0` is indistinguishable
  from "failed" under `== null`) - every caller now checks
  `typeof(x) == TYPE_NIL` instead.
- `first_available_action(entry: InteractableEntry) -> PropAction` (new
  2026-09-14, nullable) - the first action in `entry.actions` (declared
  order - `PropAction` has no priority field) whose own `conditions`
  currently `evaluate_conditions()` true, or null if none do. Cheap
  EXISTENCE check - `PlayerInteractionController._interactable_at()` uses
  it to decide whether a prop is interactable at all, not which action
  wins.
- `available_actions(entry: InteractableEntry) -> Array[PropAction]` (new
  2026-09-14) - every action in `entry.actions` whose `conditions`
  currently hold, same order, for when the CALLER needs the full
  candidate list rather than just "is there one" - the actual picker UI
  (new 2026-09-14, a real multi-action choice at last - see
  `PlayerInteractionController`'s own entry) reads this.
- `apply_effect(effect, hero_name = "")`/`apply_effects(effects, hero_name = "")` -
  **checks `evaluate_conditions(effect.conditions)` FIRST, before anything
  else (new 2026-09-18)** - an `Effect` whose own conditions don't
  currently hold is skipped entirely, applying to all seven `Effect.Type`
  kinds uniformly since this happens before the type branch below (see
  `Effect.conditions`' own doc and **Story layer**'s `Effect` entry -
  requested directly: "can we make effects also conditional... only
  execute the effect if its condition holds"). THEN
  branches on `effect.type` (new 2026-09-14, before any of the
  variable-name logic below, which would otherwise misfire on a
  SHOW_STAGE/REMOVE_OBJECT/RUN_TEST effect's blank `variable_name`): a
  SHOW_STAGE effect just appends `target_group_id` to
  `_pending_stage_reveals` (this class has no scene/UI access to show a
  dialog or touch `LayeredMap` itself - see **Story layer**'s "Show
  Stage" entry) and returns; a REMOVE_OBJECT effect (new 2026-09-14, same
  branch structure, checked right alongside SHOW_STAGE) just appends
  `target_object_id` to `_pending_object_removals` and returns, for the
  same reason - it can't call `LayeredMap.remove_node()` itself; a
  MOVE_OBJECT effect (new 2026-09-18, same branch structure) appends
  `{"id": target_object_id, "cell": target_cell}` to a new
  `_pending_object_moves: Array[Dictionary]` and returns - see **Story
  layer**'s `MOVE_OBJECT` entry for the full mechanism; a MATH effect
  (same day) synchronously `_apply_math(effect)`s and returns - see that
  method's own entry below and **Story layer**'s `MATH` entry for the
  full mechanism; a
  RUN_TEST effect (same day, see **Story layer**'s "Test" entry for the
  full mechanism) `await`s `_run_test(effect, hero_name)` - this is what
  makes `apply_effect()`/`apply_effects()` (and everything that calls
  them) genuinely asynchronous now, unlike the other queued/synchronous
  branches.
  Everything else (a SET_VARIABLE effect, the common case) keeps the SAME
  coercion/warning discipline as conditions, plus one extra rule: writing
  a `BUILTIN_TYPES` key is rejected (`push_warning()` + skip) -
  `round_number`/`player_count` are runtime-owned, never author-writable
  via an `Effect`. `hero_name` (new, optional) threads through purely for
  a nested RUN_TEST's dialog prompt - see **Story layer**'s "Test" entry.
- `_apply_math(effect)`/`_resolve_math_operand(is_variable, literal_value, variable_name)`
  (both new 2026-09-18) - `Effect.Type.MATH`'s own mechanism, see **Story
  layer**'s `MATH` entry for the full authoring-side picture.
  `_resolve_math_operand()` returns a plain literal int verbatim, or (if
  `is_variable`) a declared **INT** variable's current value from
  `_variables` - `null` (checked via `typeof(x) == TYPE_NIL`, same
  established convention `_coerce()`/`_declared_type()` already use, see
  **Hard-won lessons**' `int == String`/`0 == null` entries for why a
  genuine `0` must never be confused with this failure sentinel) if the
  name is undeclared or declared but not `INT`. `_apply_math()` resolves
  both operands (bailing on either's failure), applies `math_operator`
  via GDScript's own native `int` `/`/`%` (confirmed by direct headless
  computation that these truncate toward zero, same as most C-family
  languages - not assumed), explicitly guards `DIVIDE`/`MODULO` by zero
  (`push_warning()` + skip - GDScript's own `int / 0` is a hard runtime
  error, not a graceful `INF`), then writes the result through the EXACT
  SAME `_declared_type()`/`_coerce()` discipline `apply_effect()`'s own
  `SET_VARIABLE` body already uses (rejects an undeclared/built-in
  target, widens an int result into a FLOAT-declared one same as
  `_coerce()` already does for any other value).
- `_format_message(template, variable_names) -> String` (new 2026-09-19) -
  `Effect.Type.SHOW_MESSAGE`'s own `$1`/`$2`/... substitution, see
  **Story layer**'s `message_variables` entry for the full authoring-side
  picture. Walks every `\$(\d+)` match in `template` via a real `RegEx`
  (confirmed by direct headless computation that this correctly handles
  multi-digit indices like `$10` without `$1` matching first and
  corrupting the following digit - not assumed) and substitutes each
  with `str(_variables.get(variable_names[index]))` (plain `str()` - a
  bool/int/float/string all read naturally in narrative text). An index
  with no corresponding list entry becomes NOTHING (an empty string, not
  the literal `$N` text - "if it references a position outside the list,
  just show nothing") and `push_warning()`s, so the authoring mistake is
  still visible to whoever's testing the mission, just not the table.
- `drain_pending_stage_reveals() -> Array[String]` (new 2026-09-14) -
  clears and returns `_pending_stage_reveals`. `MissionPlayer` calls this
  right after anything that can apply effects (`evaluate_checkpoint()`
  via `_advance_to()`, a fired `PropAction` via
  `_on_objectives_progressed()`) and `await`s `show_stage()` for each -
  same "return a value, let the caller decide" shape
  `_check_current_objectives()` already uses for ending the game.
  `drain_pending_object_removals() -> Array[String]` (new 2026-09-14,
  same day, identical shape) - clears and returns
  `_pending_object_removals`; `MissionPlayer` calls this right alongside
  the stage-reveal drain (same two call sites) and calls
  `layered_map.remove_node()` for each - no `await` needed, unlike a
  stage reveal there's no dialog to show.
  `drain_pending_object_moves() -> Array[Dictionary]` (new 2026-09-18,
  same shape again) - clears and returns `_pending_object_moves`;
  `MissionPlayer` drains it at the same two call sites, converting each
  entry's still-AUTHORED tile-square `cell` to a real fine `origin_cell`
  via `FootprintRegistry.tile_square_to_fine_far_corner()` right before
  calling `layered_map.move_node(id, fine_cell)` - this class itself
  never needs to know that conversion exists.
- `evaluate_checkpoint(checkpoint) -> MissionObjective` (nullable, now
  `await`ed by its caller - see **Story layer**'s "Test" entry for why) -
  gathers `mission.triggers` whose `checkpoint` matches (a plain `for`
  loop into an explicitly-typed local `Array[MissionTrigger]`, not
  `.filter()` - matches the existing manual-loop convention in
  `MissionData.get_level_links_from()`, sidesteps relying on typed-array
  `.filter()`'s return-typing), `await`s `_fire_triggers()`, then returns
  `await _check_current_objectives()` - triggers fire before objectives
  are checked, so an objective can depend on a variable a trigger at the
  same checkpoint just wrote. No `hero_name` to thread through - a
  checkpoint transition has no acting player in context.
- `fire_event(event_id, hero_name = "")` - same gather-and-fire, filtered
  by `event_id` instead of checkpoint, THEN also calls
  `_check_current_objectives()` - **overturned 2026-09-12**: objectives
  used to only ever be checked at a checkpoint, never live on an event;
  that broke the moment "found the item" needed to be something a player
  REPORTS (a `PropAction` firing), not something that waits for the next
  round-loop checkpoint to be noticed. `MissionTrigger`'s own event/
  checkpoint split is unaffected - this change is objective-specific.
  `hero_name` (new 2026-09-14) just passes through to both calls below it.
- `fire_prop_action(action, hero_name)` - `await apply_effects(action.effects, hero_name)`
  THEN `await fire_event(action.action_id, hero_name)` (now also
  nullable-`MissionObjective`-returning, propagated through this too) -
  both halves fire per `PropAction`'s own doc ("firing one applies its
  effects immediately - the event-driven half of the trigger system").
  `hero_name` (new 2026-09-14, REQUIRED - its one caller,
  `PlayerInteractionController._offer_actions()`, always has one) is the
  player who performed the action, threaded through purely so a RUN_TEST
  effect anywhere downstream can address them by name.
- `_fire_triggers(candidates, hero_name = "")` - sorts by `priority` ascending, then fires
  **sequentially, not as a pre-filtered batch**: skip if `one_shot and
  already_fired`, re-run `evaluate_conditions()` against the CURRENT live
  `_variables` state for each trigger as you go (not a snapshot taken
  before the loop) - this is exactly what `MissionTrigger.priority`'s own
  doc comment is for ("matters when one trigger's effect writes a variable
  another trigger's condition depends on") - only makes sense if
  conditions are re-checked live as effects apply, in priority order. If
  conditions hold: `apply_effects(trigger.effects)`, then
  `trigger.already_fired = true` - mutating the loaded `MissionTrigger`
  resource instance directly is safe, since `MissionIO.load_mission()`
  already uses `CACHE_MODE_IGNORE` for a fresh instance never saved back.
- **`_check_current_objectives(hero_name = "") -> MissionObjective`**
  (nullable, new 2026-09-12, replaces the old flat
  `_check_objectives(checkpoint)`; `hero_name` new 2026-09-14, passed
  through to `apply_effects()` for the same RUN_TEST-dialog-prompt reason
  as everywhere else - see **Story layer**'s "Test" entry) - the
  DAG traversal engine. `_current_groups: Array[Array[MissionObjective]]`
  tracks which node(s) are "current": each entry is a set of mutually
  exclusive candidates (starts as one singleton group per root in
  `mission.objectives`, seeded in `_init()`). Per group, per tick: every
  candidate's `optional_objectives` are checked FIRST (fire once, mark
  `already_achieved`) for every candidate still in the group, not just the
  eventual winner - a side objective stays completable for as long as its
  node is still a live possibility. THEN each candidate's own `conditions`
  are checked in `priority` order; the first to hold wins - its `effects`
  apply, and the WHOLE group is replaced by its `children` (a fresh group
  of new candidates) if any, or returned immediately as the game-ending
  leaf if `children.is_empty()`. Losing siblings are never explicitly
  "closed" - they simply stop being reachable once their group is
  replaced, no per-node bookkeeping needed. Deliberately does **not**
  recurse into a freshly-installed group the same tick (new candidates get
  their first real evaluation on the NEXT call) - keeps this non-recursive
  and incidentally makes an accidentally-authored cycle harmless (see
  `_warn_on_cycles()` below).
- **`_warn_on_cycles()`** (new 2026-09-12) - a DFS from every root at
  construction time, `push_warning()` per back-edge found. Purely
  informational, nothing is stripped: `_check_current_objectives()`'s
  "don't recurse same tick" rule already means a cycle can't infinite-loop
  at runtime - at worst it loops the player back through an earlier group
  on some LATER tick, which might even be an intentional "retry this
  chapter" design, not necessarily a mistake. A DAG (not a strict tree) is
  wanted specifically so branches can converge - cheap structurally (see
  `children` above), this is just the authoring-mistake safety net.
- **`get_current_objective_descriptions() -> Array[String]`** (new
  2026-09-14) - flattens `_current_groups` (every candidate across every
  watched group - already exactly the "what's live right now" traversal
  frontier `_check_current_objectives()` maintains), collecting each
  node's non-empty `description`. What `MissionPlayer.gd` shows the table
  (see that script's own entry below) - reading this instead of
  `mission.objectives` directly is what stops the Player from spoiling a
  DAG branch/leaf nobody has actually reached yet.

**`MissionPlayer.gd` now actually fires triggers/checks objectives at
every checkpoint transition** (Player phase ↔ Darkness phase, round
counter, see that script's own entry above), replacing the five
TODO-commented stubs that used to sit in `_run_darkness_and_loop()`. The
old one-line `_set_checkpoint(checkpoint)` setter is now
`_advance_to(checkpoint) -> bool` (async): updates `current_checkpoint`,
calls `_runtime.evaluate_checkpoint(checkpoint)`, refreshes the objective
label (`_refresh_objective_label()`, see below - a group can be replaced
by its children without reaching a leaf, so this runs regardless of
whether the game just ended), and if an objective
fires, `await`s the shared `_handle_game_over(objective)` (factored out
2026-09-12, see below) and returns `false` so every call site (`if not
await _advance_to(X): return`) stops advancing the round loop rather than
continuing underneath the still-open win/loss dialog. Deliberately **not**
a signal (`objective_reached.emit()` + a connected async handler) -
GDScript signal emission only runs a connected handler synchronously up to
ITS first `await`, then returns control to the emitter regardless of
whether the handler finished, so the round loop would keep advancing
(incrementing `current_round`, re-entering Player phase) while the dialog
was still on screen. The synchronous-computation + bool-returning-
coroutine pattern isn't new here either - it's the same "caller awaits and
branches on the return value" style `embark_dialog.ask_roster()`/
`dialog.ask_yes_no()` already use throughout this file. `current_round`'s
builtin variable is re-synced (`_runtime.sync_builtins()`) immediately
after incrementing, so the next checkpoint's triggers/objectives see the
updated value.

**`_handle_game_over(objective)`** (factored out 2026-09-12) - disables
the End Phase button, shows "Victory!"/"Defeat." + the objective's
description via `dialog.ask_ok()`, then returns to the main menu. Shared
by TWO call sites with deliberately DIFFERENT calling conventions:
`_advance_to()` above (synchronous return-value-checked, to avoid the
signal race described there) and the new
`_on_game_over_requested(objective)` - connected in `_ready()` to
`PlayerInteractionController.game_over_requested`, a genuine signal this
time. **This asymmetry is intentional, not an inconsistency**: a signal is
safe for the event-driven path specifically because nothing in
`PlayerInteractionController` continues an internal loop after
`_end_drag()` that would need to wait on the handler finishing, unlike
`_run_darkness_and_loop()`'s round-advancing chain.

**Still not designed/built**: any authoring UI for triggers/variables
beyond `ObjectivesDialog.gd`'s DAG editor (see **Creator tooling** below
- `Objectives…` in `CreatorSaveLoad.gd` replaced the old single-LineEdit
`%ObjectiveLineEdit` 2026-09-12) and `PropActionsDialog.gd`'s action list
(new 2026-09-13, `Actions…` in `CreatorPropertiesPanel.gd` - see that
entry below) - both cover their own inline condition/effect editors, but
expect new UI surfaces still, e.g. a real
`MissionTrigger` authoring list (nothing edits those yet at all). Custom
variables CAN now be declared - `MissionVariablesDialog.gd` (new
2026-09-14, see **Creator tooling** below) - and a `Condition`/`Effect`'s
`variable_name` field is a real dropdown now too (same day,
`_build_variable_name_option()` in both `ObjectivesDialog.gd` and
`PropActionsDialog.gd` - see those entries below), listing built-ins
(`round_number`/`player_count`) plus every declared
`MissionData.custom_variables` name - no more free-text typo risk for
THIS field specifically; "asked" questions specifically (nothing in the data model yet
marks a
`MissionVariable` as table-answered - `PlayerDialog.ask_yes_no()`/
`ask_count()` exist as the UI primitives, but nothing wires a question's
answer into a variable automatically at some checkpoint, that needs the
authoring UI above first); player count (2-6,
not the physical box's 4 - all 6 playable characters should be usable,
kept as a later difficulty-scaling input, not yet asked for anywhere) and
action economy (3 actions/turn, 1 must be move - the app doesn't need to
enforce this, the physical game already does, move is a "dummy action"
the app can ignore); combat/monster AI (explicitly out of scope for the
first working version).

**Autoloads** (`autoload/`):

- `FootprintRegistry` — the single source of truth for shape/rotation/layer-classification
  math. Key pieces:
  - `FOOTPRINTS` — hand-authored shapes in **tile-square units** (not fine cells),
	keyed by exact mesh item name. Currently has: `1a`/`1b`/`2a`/`2b` (2×3 rectangle,
	origin = bottom-right corner), `7a`/`7b` (plus/cross shape, origin = a specific
	marked cell), `stair` (3×2, origin = the low point), `tall`/`mini`/`medium`
	(pillars — see the calibration note below, **not** `Vector3i.ZERO`), `gate` (2×1,
	single column, origin cell unmarked/assumed), `archway` (4×1, single column),
	`tree` (1×1, listed explicitly for
	visibility even though it's the same as the unlisted default),
	`water`/`acid`/`lava`/`spikes` — the underlay hazard planes (all four share one
	identical 5×4 rectangle — these are hand-authored meshes we control ourselves,
	not measured physical parts, so the pivot was deliberately placed on the
	convention-matching far corner and never needs pivot correction).
  - `CELLS_PER_TILE = 2` — GridMap's cell_size was halved from the tile-square scale
	to support sub-tile pillar placement; this constant bridges "authored in
	tile-squares" to "actual fine GridMap cells."
  - `get_tile_square_footprint()` → raw authored offsets. `expand_footprint()` →
	converts to fine cells. **Critical convention**: an offset represents a square's
	**far corner**, extending backward toward -X/-Z by a full `CELLS_PER_TILE` — this
	took many iterations to nail down, see "Hard-won lessons" below.
  - `rotate_footprint()` / `_rotate_cell_90()` — rotates at **tile-square granularity,
	before expansion** (rotating after expansion rotates around the wrong pivot). The
	single-step rotation includes a `-1` correction because it's rotating a *region*
	(min-corner + extent), not a bare point.
  - `get_layer(mesh_name)` → `"floor"`/`"underlay"`/`"prop"` — the single
	source of truth for which GridMap a mesh belongs in (all three GridMaps share
	**one** MeshLibrary, so nothing else distinguishes them). Tile faces
	auto-detected by name pattern (`^\d+[ab]$`); `water`/`acid`/`lava`/`spikes` are
	explicit `MESH_LAYER` overrides routing to `"underlay"` (no shared naming
	convention to auto-detect from); everything else defaults to
	`"prop"` unless overridden.
  - `LOGICAL_DEFAULTS` (prefix-based) / `LOGICAL_OVERRIDES` (exact-name) — auto-fill
	walkable/blocks_los from mesh naming convention.
  - `mark_occupied()` / `clear_occupied()` — occupancy bookkeeping helpers,
	writing to `MissionData.occupied_cells` (props only — `floor_occupied_cells`/
	`underlay_occupied_cells` stay single-owner, untouched by this).
	**Reworked 2026-09-13 to support overlapping props generically** (was:
	single-owner-per-cell, last-write-wins on `mark_occupied()`, and
	`clear_occupied()` only ever erased a cell's single owner rather than
	restoring a previous one — confirmed as the root cause of a real bug
	where placing an archway over a gate permanently shadowed the gate from
	every cell-based lookup in both Creator and Player, and erasing the
	archway afterward didn't bring the gate back either, since there was no
	concept of "restore the previous owner"). Now each cell maps to an
	Array of every prop origin currently covering it: `mark_occupied()`
	appends (guarded against duplicates) instead of overwriting,
	`clear_occupied()` removes only the clearing prop's own entry from each
	cell's owner list (erasing the cell key entirely only once the list is
	empty) — so two (or more) props can freely overlap, and erasing one
	never disturbs another's claim on shared cells. See
	`MissionData.occupied_cells`/`get_interactable_at()`/`prop_owners_at()`/
	`resolve_prop_priority()` above for how a single "the" prop gets
	resolved back out of a multi-owner cell, and
	`CreatorController._find_prop_origin()` for the Creator-side raycast
	counterpart.
- `ComponentInventory` — tracks physical piece counts so the Creator can block designs
  that need more copies of a tile/pillar than physically exist. `MESH_TO_GROUP` groups
  both faces of a double-sided tile (`1a`/`1b`) into one shared count pool (they're one
  physical object) — the underlay hazard cards are double-sided the same way:
  `water`/`spikes` share one physical card (group `card_water_spikes`, max 4), and
  `lava`/`acid` share another (`card_lava_acid`, max 4) — these are **real, confirmed
  counts**, unlike the rest of `MAX_COUNTS` which is still placeholder numbers pending
  the actual physical component list. **`MONSTER_COUNTS`** (new 2026-09-19,
  real counts from the physical box: Bandit 4, Berserker 4, Blood Sister 4,
  Centurion 1, Doomcaller 2, Fae 2, Golem 2, Harbinger 4, Legionnaire 4,
  Mercenary 4, Reanimate 4, Salamander 2, Specter 2, Vampire 2, Wight 4,
  Wolf 3, Zealot 4) with `get_monster_count(folder)` (-1 = unlisted/
  unlimited, same convention as `get_max_count()`) - keyed by
  `MonsterDisplay.REAL_MONSTERS`' lowercase `folder` field, and kept
  SEPARATE from `MAX_COUNTS` since monsters aren't MeshLibrary items, so
  the mesh-name-keyed `get_group()`/`get_max_count()` don't apply. Data
  only for now - nothing consumes it yet (no monster spawn authoring or
  combat exists, see Open item #3). Alongside it,
  **`COLOR_INDICATOR_COUNTS`**/`get_color_indicator_count(color)` (same
  day): the physical clip-on color tabs that mark a monster's base notch
  (see **Base-disc color-tab gap detection**) - 4 each of yellow, green,
  purple, orange. Also data only.
- `GameState` — trivial: holds `current_mission_path` to pass between scenes (menu →
  player) since `change_scene_to_file()` takes no parameters.
- **`CreatorSettings`** (new 2026-09-10, renamed from `EditorSettings` the
  same day after the autoload silently failed to register — Godot 4 has
  its own **built-in engine class also called `EditorSettings`**, part of
  the real editor's own settings/preferences API, and the custom autoload
  collided with that global identifier. See the naming-collision note
  under **Hard-won lessons** below) — persisted Creator preferences,
  currently just the autosave/backup system (see `CreatorAutosave.gd`
  under **Creator tooling** below). Six plain fields: `enabled` (bool,
  **defaults to false** — an opt-in safety net shouldn't start writing
  files before the user has actually opened the settings dialog once,
  even though every other field has a live-with-it default),
  `backup_location` (`String`, default `"user://missions/backup"`),
  `copies`/`save_interval_minutes` (the frequent/shallow "recent" tier,
  defaults 10/1), `checkpoint_copies`/`checkpoint_interval_minutes` (the
  infrequent/deeper "checkpoint" tier, defaults 2/15). `load_settings()`/
  `save_settings()` round-trip through a `ConfigFile` at
  `user://configuration/editor-settings.cfg` — **not** `res://`, even
  though the original request asked for `res://configuration/...`: this
  project's Creator ships as an exported Windows `.exe` (see **CI /
  Release** below), and `res://` is packed into a read-only `.pck` in an
  exported build - writes there work from inside the Godot editor but
  silently fail (or are undefined) from the actual shipped tool. `user://`
  is Godot's dedicated writable-everywhere location for exactly this -
  see `OfficialAssetOverrides`'s own entry above for the existing
  precedent in this project. `save_settings()` emits `settings_changed`
  so anything live (`CreatorAutosave.gd`) picks up new values immediately,
  no scene reload needed.

**Core logic** (`map/`, root of the reusable scene):

- `LayeredMap.gd` — attached to `LayeredMapCore.tscn`'s root. Owns `floor_grid`/
  `prop_grid`/`underlay_grid` (@onready refs to child GridMaps) and
  `mission`. `_ready()` positions the non-floor layers relative to floor: `prop_grid`
  sits `+floor_thickness` above (so props render on top of the floor surface);
  `underlay_grid` stays at the SAME Y as floor (`Vector3.ZERO`, not offset below it)
  — it's meant to show through exactly where the floor doesn't cover it, not sit
  hidden beneath. Two directions of sync:
  - **Read** (painting → data): `sync_prop_cell(origin, new_parent_id: String = "")`,
	`rebuild_floor_tiles(new_placement_parent_id: String = "")`, and
	`rebuild_underlay_tiles(new_placement_parent_id: String = "")` walk the
	painted GridMap cells and populate `MissionData`. Underlay is a
	deliberately SEPARATE rebuild pass from floor (not a third case folded
	into `rebuild_floor_tiles()`) — see the `underlay_placements` note
	above for why. **`new_parent_id`/`new_placement_parent_id`** (new
	2026-09-14) is `CreatorController.working_group_id` threaded through
	from `_sync_after_edit()` — only ever consulted for a genuinely NEW
	placement (no previous entry at that origin to carry `parent_id`
	forward from, see the carry-over fix just below), so a designer's
	current working group is what a freshly-drawn object/tile lands in
	instead of always defaulting to the mission root. Safe under the
	full-rebuild design because exactly one new origin cell appears per
	rebuild call triggered by a single placement — every other origin
	already matches something in that function's own `old_by_cell` lookup
	and takes the carry-over branch instead. All existing callers
	(`DebugSync.gd`, `erase_at_cursor()` — erasing never mints a new entry,
	so the param is simply unused there) keep working via the `""` default.
	- **Hard-won lesson, 2026-09-10**: `sync_prop_cell()` always erases
	  whatever `InteractableEntry` was at that origin cell and constructs a
	  brand-new one, even when "erasing" is really just a repaint (mesh or
	  orientation correction) of the same logical object. Once
	  `InteractableEntry` gained an `id`/`parent_id` (see **Creator outline
	  tree** below), this would have silently orphaned an object's outline-
	  tree identity and group membership on every such repaint. Fixed by
	  explicitly carrying `id`/`parent_id`/`reference_name`/`props`/
	  `actions` over from the entry that was just there before
	  constructing the replacement — see this function's own comment. The
	  kind of bug this project has been bitten by before (see the tile-
	  square snapping off-by-one below) — an erase-then-recreate pattern
	  silently dropping state nobody was watching for.
  - `signal mission_objects_changed` — fires whenever `mission.interactables`
	or `mission.groups` changes shape (from `sync_prop_cell()`,
	`apply_mission()`, or `notify_objects_changed()` — the last one for
	callers, like `CreatorOutline.gd`'s group CRUD, that mutate `groups`
	directly without going through GridMap painting at all). The Creator
	outline tree's only signal to listen to for "go rebuild".
  - **Write** (data → painting): `apply_mission(mission, respect_visibility: bool = false)`
	clears and repaints all four GridMaps from a loaded `MissionData` —
	used identically by both the Player (to render a loaded mission) and
	the Creator (to open an existing mission for continued editing). The
	actual per-entry paint loop now lives in a separate `_paint_all()`
	(new 2026-09-14, factored out so it can be re-run without re-clearing
	first — see `repaint_visible_entries()` below). `respect_visibility`
	defaults `false`, so every pre-existing call site (Creator,
	`DebugSync.gd`) is unaffected — only `MissionPlayer._ready()` passes
	`true`: GridMap has no per-cell hide, so making `MissionGroup.visible`
	cascade for real (see **Story layer**'s "Show Stage" entry) means
	`_paint_all()` simply never calls `set_cell_item()` for an entry that
	isn't currently `MissionData.is_effectively_visible()` — "invisible"
	means "never painted", not hidden after the fact. `_respect_visibility`
	is the new instance var this gets stored in.
  - `repaint_visible_entries()` (new 2026-09-14) — call after mutating a
	group/node's `visible` elsewhere (`MissionPlayer.show_stage()`) so the
	GridMaps catch up; a no-op unless `apply_mission()` was called with
	`respect_visibility` (the Creator never needs this). Just re-runs the
	WHOLE `_paint_all()` pass rather than diffing "what's newly visible" —
	re-painting an already-correctly-painted cell is harmless
	(`set_cell_item()` just sets the same item again), so a full rescan is
	simplest-first correct with no per-entry "was this hidden" bookkeeping.
  - `remove_node(id)` (new 2026-09-14) — the Player-runtime counterpart to
	Creator's `erase_at_cursor()`: erases a placed prop or floor/underlay
	tile from its GridMap and `MissionData`, by `OutlineNode.id`, resolved
	via `MissionData.find_node_by_id()`. Fired by an authored
	`Effect.Type.REMOVE_OBJECT` — see **Story layer**'s `Effect` entry and
	`MissionRuntime.apply_effect()`'s own entry for the full mechanism. A
	prop (`InteractableEntry`) resyncs incrementally via the existing
	`sync_prop_cell()` (erase the GridMap cell first, THEN call it, so it
	takes its own "cell already erased" branch instead of the carry-over
	repaint branch — same sequence `erase_at_cursor()` already uses); a
	floor/underlay tile (`TilePlacement`) has no incremental single-cell
	sync (same as `CreatorController._sync_after_edit()`'s existing
	routing for those two layers), so it goes through a full
	`rebuild_floor_tiles()`/`rebuild_underlay_tiles()` instead — branches
	on `node is InteractableEntry`/`is TilePlacement` (with an explicit
	`as` cast either way, since GDScript doesn't narrow a variable's
	static type after an `is` check — confirmed against this project's
	own existing `CreatorPropertiesPanel.gd` precedent before assuming
	it). Composes correctly with the same day's earlier overlapping-props
	fix for free: erasing a door that shares cells with something else
	(a gate under an archway) only clears the door's own
	`occupied_cells` claim via `FootprintRegistry.clear_occupied()`.
	Removing a floor tile makes that cell unwalkable
	(`MissionData.is_walkable()` already returns false once
	`get_tile(cell)` is null) — not a new rule, just newly reachable from
	an effect instead of only a Creator-side erase.
  - `move_node(id, new_origin) -> bool` (new 2026-09-18) — the Creator-side
	counterpart to `remove_node()` above, driving `CreatorController`'s new
	Move mode (`M` key, see **Creator tooling** below). Relocates a placed
	prop or floor/underlay tile to `new_origin`, PRESERVING its outline-
	tree identity (id/parent_id/reference_name/visible/props/actions) —
	mesh and orientation stay exactly as they were, only `origin_cell`
	changes. Returns `false` (nothing touched) if `id` doesn't resolve, if
	`new_origin` equals the current origin, or if `new_origin`'s GridMap
	cell is already occupied by something else — deliberately conservative
	(matches `place_at_cursor()`'s own existing looseness about NOT
	checking full footprint-level collision, just origin-cell collision).
	Props (`InteractableEntry`) are handled directly rather than through
	`sync_prop_cell()` — that function always erases-then-recreates
	whatever it finds at ONE cell (see its own doc above), which would
	mint a FRESH id at the new origin and orphan the original's identity,
	the exact bug class `sync_prop_cell()`'s own carry-over fix exists to
	prevent. Mutating the SAME `InteractableEntry` object's `origin_cell`
	in place (after `FootprintRegistry.clear_occupied()`/`mark_occupied()`
	at the old/new cells respectively — the footprint's own relative
	offsets don't change, only which origin they're anchored to)
	sidesteps that entirely — nothing is erased/recreated, so there's
	nothing to orphan. Floor/underlay (`TilePlacement`) take a different,
	simpler route that needed no new carry-over logic at all: mutate the
	placement's own `origin_cell` to the NEW cell BEFORE calling the
	normal full-rebuild sync (`rebuild_floor_tiles()`/
	`rebuild_underlay_tiles()`) — their `old_by_cell` lookup is built by
	reading each placement's CURRENT `origin_cell` right before the
	rebuild clears and rescans everything, so pointing that field at the
	new cell first makes the EXISTING carry-over logic re-adopt this exact
	placement under its new key for free, same object, same id, zero
	duplicated logic.
  - `find_item_id(grid, mesh_name)` — MeshLibrary name→id lookup (public, used by
	`CreatorController` too).
  - `set_spawn_overlay_cells(cells)` / `set_spawn_overlay_visible(bool)` — the
	yellow player-spawn-area overlay (see `MissionData.player_spawn_cells`),
	a filled-quad `ImmediateMesh` (same corner-based box-building approach as
	`CreatorController`'s occupancy overlay, but triangles not lines). Lives
	here rather than duplicated in `CreatorController`/`MissionPlayer` since
	both instance this same scene and both need to show it - Creator while
	drawing it, Player before round 1.
- `MissionIO` (`scripts/MissionIO.gd`) — static `save_mission()`/`load_mission()`
  wrapping `ResourceSaver`/`ResourceLoader`. Verified round-trip correctness including
  nested Resources, typed arrays, and Vector3i-keyed dictionaries.

**Creator tooling** (`creator/`):

- `CreatorController.gd` — the in-game paint tool (mimics Godot's own GridMap panel,
  but as a runtime game feature). Public API (`select_mesh`, `cycle_mesh`,
  `select_layer`) is deliberately the only thing that touches selection state, and it
  emits `layer_changed`/`mesh_changed` signals whenever that state actually changes
  (from either keyboard input or `CreatorPalette` calling these same methods) — this
  is what keeps the two paths from ever drifting out of sync.
  - **`working_group_id`** (new 2026-09-14, `set_working_group(group_id)` +
	`signal working_group_changed(group_id)`, same plain-tool-state
	convention as `draw_mode`/`spawn_paint_mode`) — the group any NEW
	placement's `parent_id` gets set to (`""` = mission root, same as
	before this feature existed), threaded through `place_at_cursor()` ->
	`_sync_after_edit()` -> `LayeredMap`'s sync functions (see that
	script's own entry above). Lets a designer focus on filling in one
	room at a time without manually re-parenting every object afterward
	via the outline tree's "Move to…" menu — the UI is the persistent
	toolbar's "Working group:" dropdown (`CreatorToolbar.gd`, moved there
	2026-09-14 from the Outline tab so it stays reachable while actually
	drawing in the Palette tab - see **Creator tooling** below), not owned
	here; this script only holds the state and fires the signal.
  - **`show_unavailable_meshes`** (new 2026-09-14, `set_show_unavailable_meshes(enabled)`
	+ `signal show_unavailable_meshes_changed(enabled)`, same convention) —
	whether `CreatorPalette`'s mesh grid shows exhausted meshes (greyed out,
	click-to-locate) or leaves them out entirely. Moved here from a private
	`CreatorPalette` var so the toolbar checkbox that controls it
	(`CreatorToolbar.gd`) and the palette that reads it stay decoupled -
	same "controller emits, UI listens" reasoning as `working_group_id`
	above. **Moved back into the Palette 2026-10-31**: the "Show unavailable"
	`CheckBox` now sits under the mesh grid in `CreatorPalette` (hidden with
	the grid on the Misc tab, kept in step with this state by the signal) and
	is gone from the toolbar (the toolbar paragraph below describes the
	original 2026-09-14 layout). The palette also shows a **"copies left"
	badge** (bottom-right of the button, tooltip "N of M left") on every
	limited piece (`CreatorController.copies_left()` -> `{left, max}`, -1 =
	untracked) EXCEPT floor tiles (a tile's a/b faces are one physical tile, a
	count says nothing); props, pillars, hazards show it even with a single copy.
	Headless-checked; not seen on screen.
  - **`show_grid_overlay`** (new 2026-10-31, `set_grid_overlay()` /
	`grid_overlay_changed`, View menu > "Grid", default on) - the reference grid
	drawn around the hovered square can be switched off; `_update_grid_overlay()`
	hides it. Not persisted between sessions (like the other View toggles).
- **`CreatorToolbar.gd`** (new 2026-09-14, attached to `Toolbar`, a plain
  `HBoxContainer` sibling of `MenuBar` under `MainLayout` — see
  **Scene structure** below) — the Creator's persistent, always-visible
  toolbar: a "Working group:" `Label` + `OptionButton` on the left, a
  `Control` spacer (`size_flags_horizontal = SIZE_EXPAND_FILL`) pushing
  the rest right, then a "Show unavailable (click to locate)" `CheckBox`.
  Both controls used to live inside a specific `SidePanel` tab
  (`CreatorOutline.gd`'s tree, `CreatorPalette`'s mesh grid respectively) -
  moved out the same day they were added, once it became clear a designer
  actually wants to reach both regardless of which tab happens to be
  active (working group while drawing in the Palette tab; show-unavailable
  while browsing the Outline tab). Built entirely in code in `_ready()`,
  same pattern as every other dynamic Creator UI piece. Talks to
  `CreatorController` ONLY through its public API/signals -
  `working_group_id`/`set_working_group()`/`working_group_changed` and
  `show_unavailable_meshes`/`set_show_unavailable_meshes()`/
  `show_unavailable_meshes_changed` (both entries above) - same
  "controller emits, UI listens" convention as `CreatorPalette`.
  `_rebuild_working_group_option()` duplicates the same small "Root +
  groups" list-building loop `CreatorOutline.gd`'s own near-identical
  builders (the "Move to…" submenu, `CreatorPropertiesPanel.gd`'s
  batch-move dropdown) already use, rather than sharing it - matches this
  project's established convention of each UI piece owning its own
  near-identical widget-building code. Coalesces `layered_map.
  mission_objects_changed` (fires once per painted cell during a drag
  stroke) into a single deferred rebuild, same pattern as `CreatorOutline.
  gd`'s `refresh()`/`_do_refresh()`.
  **Tool buttons (2026-11-05)**: the left end of the toolbar has Select (pointer) / Draw (pencil) / Move (cross of arrows) / Rotate (arrow in a circle) (`_build_tool_buttons()`; icon-only, drawn as SVG text in `TOOL_ICONS` and rasterised with `Image.load_svg_from_string()`, no image files). Select, Draw and Move show the editor mode (`draw_mode` / `move_mode`; Select is lit when no mode and no paint tool - Player Start, Monster Spawn, LOS Blocker - is active; they follow the S (select_mode()) / D / M keys and the Palette (S and D are ignored while the right mouse button is held, since WASD flies the camera; Ctrl+S stays Save) through the controller's `*_mode_changed` signals); Select turns every mode off; Rotate calls `rotate_selection()` (R: the ghost in Draw mode, else the selected piece / stage). Buttons take no keyboard focus so they never swallow the arrow keys. **One Draw for everything (2026-11-05)**: Draw (button / D) draws whatever `CreatorController.draw_target` (`DrawTarget` MESH / PLAYER_START / MONSTER_SPAWN / LOS_BLOCKER) says - the four paint modes still exist underneath (P still toggles Player Start) and turning one on sets the target; `is_drawing()`, `start_drawing(target)`, `set_draw_target()` (only remembers it while not drawing), `toggle_draw_mode()` (stop = `select_mode()`, start = the target). The Palette's Misc tab headings Player Start / Monster Spawn / LOS Blocker are now the target choice (pressing one starts drawing it; the Misc tab remembers the last one); the 'Draw / erase tiles / squares' buttons (Palette and the spawn / blocker properties) are gone - the properties panel just says 'Press Draw (D)'. Clicking a spawn / blocker in the outline or in the 3D view makes it the target (when not already drawing). **Misc tab simplified (2026-11-05)**: the dropdowns and 'New spawn / New blocker' buttons are gone; the tab is three picture buttons (`EditorIcons`, `scripts/EditorIcons.gd`: SVG-drawn icons shared with the toolbar - flag, skull, crossed eye): Player Start continues the start area, Monster Spawn / LOS Blocker start a NEW area / blocker each click (an empty still-active one is reused). Existing ones are edited by selecting them and pressing Draw. **Spawns and blockers are selectable**: click (also over open ground with no floor - `_overlay_entity_at_ground()`), Ctrl+click toggles, Alt+click skips them to reach the floor tile beneath, and box select (`pieces_in_screen_rect()`) takes every spawn / blocker with a square whose middle is in the box. Headless-checked the switching and the box; the Misc tab was looked at in a real window (click selection not tried with a real mouse). Headless-checked (mode switching, lit state); toolbar min width 797 px; looked at in a real 1152x648 window (the pencil is the smallest of the four - enlarge its SVG if it reads too small).
- **`CreatorStatusBar.gd`** (new 2026-09-18, `extends Label`, a direct
  `CanvasLayer` child in `MissionMap.tscn`, anchored to the bottom-left
  corner rather than living inside `MainLayout`'s `VBoxContainer` flow —
  it needs to float over the 3D viewport's own empty bottom-left corner,
  not stack in the menu/toolbar column) — a small requested convenience:
  shows the tile-square ("game unit") coordinate the mouse currently
  hovers, e.g. `"Tile: (4, 0, -2)"`, blank when there's no hover (camera
  missing, mesh library not loaded, or the hover raycast missed - same
  conditions `CreatorController._update_hover()` already tracks via its
  own `_has_hover`). **Deliberately NOT the raw fine GridMap cell** - the
  first version showed that directly, corrected the same day ("print game
  units not grid units") - `CreatorController.get_hovered_cell()` now
  converts through `FootprintRegistry.fine_cell_to_tile_square()` (the
  same conversion the spawn-cell paint mode already uses) before
  returning, so a designer sees the unit they actually think/author in,
  not GridMap's twice-as-fine internal resolution. Reads
  `CreatorController.get_hovered_cell()`/`has_hover()` (two new one-line
  getters wrapping the existing private `_hovered_cell`/`_has_hover` vars)
  every `_process()` tick - **polled, not signaled**, deliberate departure
  from this project's usual "controller emits, UI listens" signal
  convention (`draw_mode_changed`, `working_group_changed`, ...): those are
  discrete toggle events, this is a continuously-changing value while the
  mouse moves, which reads more naturally as polled state - the same way
  `CreatorController` itself recomputes `_hovered_cell` every `_process()`
  tick rather than only on change. **Unverified in-editor** (registered
  cleanly via a headless `--import` pass, same as every new `class_name`
  this session, but not visually confirmed rendered/positioned correctly)
  - worth a quick look to confirm the label sits clear of the toolbar/side
  panel and doesn't get clipped.
- **`CanvasLayer/MainLayout`** (`MissionMap.tscn`) — the Creator's overall
  shell, a full-rect `VBoxContainer`: a top-spanning `MenuBar` (see
  `CreatorSaveLoad.gd` below), a persistent `Toolbar` (`CreatorToolbar.gd`,
  see its own entry above) beneath it, then an `EditorArea` `HBoxContainer`
  holding the 3D view's space on the left and `SidePanel` on the right —
  the redesign requested 2026-09-10 to replace the ad-hoc toolbar row (see
  Open item #12). **Not a real `HSplitContainer`** — that only splits
  between two `Control`s, and the 3D scene renders straight to the main
  viewport rather than through a `Control`/`SubViewport`, so there's no
  second `Control` to split against without a much bigger refactor
  (`SubViewportContainer` + `SubViewport`, which would also change
  `CreatorController`'s screen-space mouse-ray math). Took the fallback the
  request itself offered instead: `SidePanel` gets a static
  `custom_minimum_size` (260px) and the left side is just an empty
  `ViewportSpacer` `Control` that reserves layout width — the 3D content
  itself isn't inside it at all, it's simply visible through/behind the
  CanvasLayer wherever no opaque 2D Control covers it.
  - **Critical, and a repeat of the `CreatorPalette` mouse_filter lesson
	below**: `MainLayout`, `EditorArea`, and `ViewportSpacer` all
	explicitly set `mouse_filter = MOUSE_FILTER_IGNORE`. Left at the
	default `STOP`, any one of them — being full-rect or full-height
	Controls sitting directly over what used to be uncovered screen space —
	would silently swallow every click/drag meant for `FreeLookCamera` and
	`CreatorController`'s paint/erase input, the same way `CreatorPalette`'s
	background once did. Only `MenuBar` and `SidePanel` keep the default
	`STOP` (desired — clicks on the menu bar or the palette/properties tabs
	should NOT fall through to the 3D world).
- **`SidePanel`** (`CanvasLayer/MainLayout/EditorArea/SidePanel`) — a plain
  `TabContainer`, no script, now one level deeper than before (nested in
  `EditorArea` rather than anchored directly to `CanvasLayer`). Two tabs
  (title = child node name, Godot's own `TabContainer` default): `Palette`
  (the existing `CreatorPalette` — see the correction below, its
  self-anchoring code was NOT actually inert) and `Outline` (was called
  `Properties`, renamed 2026-09-10 once it grew the object-browser tree —
  see its own entry below).
- `CreatorPalette.gd` (attached to `MissionMap.tscn`'s
  `CanvasLayer/MainLayout/EditorArea/SidePanel/Palette`) — the real palette UI: clickable layer tabs
  (Floor/Prop/Underlay, plus a 4th "Misc" tab - see below) plus a
  scrollable icon grid for whichever mesh layer is active, replacing blind
  `,`/`.` cycling as the primary way to pick a mesh
  (keyboard cycling still works side by side). Built entirely at runtime in
  `_ready()`/`_build_ui()` rather than hand-authored as child nodes in the
  `.tscn` — same pattern `CreatorController` already uses for its
  ghost/grid/origin/occupancy overlays, and the mesh grid's contents are dynamic
  (depend on `MeshLibrary` contents) so couldn't be static `.tscn` content anyway.
  Icons come from `MeshLibrary.get_item_preview()` (Godot auto-generates these per
  item) rather than hand-made icon assets.
  - **Correction, 2026-09-10**: `_build_ui()` used to also call
	`set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)` on itself,
	on the assumption (stated in earlier revisions of this doc, and never
	actually verified in-editor) that `TabContainer` would harmlessly
	override it once `CreatorPalette` became a tab child. **It did not** —
	confirmed in-editor: `PRESET_RIGHT_WIDE` spans the full height from
	y=0, ignoring the tab bar's own height, so this row rendered on top of
	and ate clicks meant for `SidePanel`'s own Palette/Outline tab labels
	(the user couldn't switch tabs at all). Removed — a `TabContainer`
	child with `layout_mode = 2` should never also self-anchor; the
	`custom_minimum_size` hint alone (still kept) is enough. Worth
	remembering as a "hard-won lesson": manual anchor-setting code on a
	Container-managed child isn't reliably harmless just because the
	Container usually wins — verify, don't assume.
  - **Correction, 2026-09-10**: availability (which meshes show as
	greyed/hidden once `ComponentInventory`'s physical limit is hit) used
	to only refresh on a layer switch or the "Show unavailable" checkbox -
	painting the SAME mesh repeatedly (e.g. several floor tiles in a row
	without switching mesh, a very common way to paint) never triggered
	`_rebuild_mesh_grid()` at all, so an exhausted mesh stayed shown as
	available until something else forced a refresh. Fixed by listening
	to `LayeredMap.mission_objects_changed` too (now fires for floor/
	underlay edits as well as props, see that signal's own entry above),
	routed through a `call_deferred()`-coalescing `_queue_mesh_grid_rebuild()`
	wrapper (same pattern/reasoning as `CreatorOutline.refresh()`) since
	that signal can fire once per painted cell during a fast drag stroke.
  - **"Misc" tab** (requested 2026-09-10, replacing an earlier "put D/P on
	a second toolbar" idea) — a 4th tab button alongside the three mesh
	layers, for tools that aren't mesh-library-backed at all and so don't
	belong in the Floor/Prop/Underlay grid. Not a
	`CreatorController.PaintLayer` — purely a `CreatorPalette` presentation
	concept, `CreatorController` has no idea this tab exists. Clicking it
	(`_on_misc_tab_pressed()`) hides the mesh grid/"Show unavailable"
	checkbox, shows `_misc_container`, and turns `draw_mode` off — **bug
	fix, 2026-09-10**: that last part was missing at first, so the green
	mesh-placement ghost stayed visible after switching here (nothing had
	told `CreatorController` the previously-selected mesh no longer
	applies; `_update_ghost_transform()` already hides the ghost whenever
	`draw_mode` is false, it just needed something to actually flip that
	on this specific transition). Deliberately does NOT touch
	`spawn_paint_mode` - Player Start lives IN this tab, so merely
	switching here shouldn't turn its own tool off. `_misc_container` is a
	plain `VBoxContainer` of tool entries — built that way specifically so
	more can be appended later without restructuring anything, per the
	user's own framing ("in the future we might need some similar things
	like player start"). Holds
	one entry so far: a **Player Start** toggle button
	(`_on_player_start_tool_pressed()`), the discoverable counterpart to
	the `P` hotkey (`spawn_paint_mode` — see `CreatorController`'s own
	entry above) — clicking it calls `set_spawn_paint_mode(true)` and
	`set_draw_mode(false)`, mirroring how picking a mesh/layer calls
	`set_draw_mode(true)` and `set_spawn_paint_mode(false)`, so the two
	tools stay mutually exclusive regardless of which one you engage from.
	The button's own pressed state stays synced to `spawn_paint_mode_changed`
	so it reflects reality even when toggled via the `P` hotkey instead.
  - **Two display modes**, via `CreatorController.show_unavailable_meshes`
	(the checkbox itself moved to the persistent toolbar 2026-09-14 - see
	`CreatorToolbar.gd` under **Creator tooling** - this palette just reacts
	to the controller-owned state now, `creator_controller.show_unavailable_meshes_changed`
	queues a mesh-grid rebuild the same way `mission_objects_changed` does):
	default hides any mesh
	that's hit its `ComponentInventory` physical limit entirely (the palette only
	shows what you can currently draw). Checked, it shows everything and greys out
	exhausted ones — clicking a greyed entry doesn't select it (there's nothing left
	to place), it instead calls `CreatorController.locate_mesh()`, which finds the
	first placed instance in the mission and calls `FreeLookCamera.jump_to()` to
	snap the camera there. `jump_to()` deliberately updates the camera's internal
	`_yaw`/`_pitch` too, not just `rotation` directly — otherwise the next
	right-click-drag would compute rotation from the stale stored values and the
	camera would snap back to its pre-jump orientation.
  - **Critical design point**: the *destination* GridMap for a placement is always
	derived from `FootprintRegistry.get_layer(selected_mesh)` (via `_target_grid()`),
	**never** from the UI's current layer filter (`current_layer`/`L` key) — the
	filter only controls which meshes `cycle_mesh()` offers to browse. This was a real
	bug once (props landing in FloorGridMap) and is now structurally prevented.
  - Placement: raycast/plane-intersection based hover picking, ghost mesh preview,
	rotation (`R`), physical-limit checking before placing (`ComponentInventory`).
  - Erase: **real physics raycast** against GridMap collision (not plane math) —
	translates the hit cell back to the actual painted origin via
	`occupied_cells`/`floor_occupied_cells`/`underlay_occupied_cells`, with a
	column-fallback (match X/Z, ignore Y) for meshes taller than one cell (e.g. the
	`tall` pillar). Floor/underlay resolve through `_find_origin()` (single-owner
	dictionary walk); props go through a separate `_find_prop_origin()`
	(2026-09-13, once `occupied_cells` became multi-owner — see
	`MissionData.occupied_cells`'s own entry above) which resolves an
	overlapping cell via `MissionData.resolve_prop_priority()`, the same
	smallest-footprint-wins rule the Player uses — so selecting/erasing a
	gate sitting inside an archway now works correctly from either app.
  - Debug overlays, all toggleable: ghost preview, reference grid lines, world-origin
	axis gizmo, an occupancy overlay (`O` key) that draws wireframe boxes of what
	`floor_occupied_cells`/`occupied_cells`/`underlay_occupied_cells` actually think is
	covered — built assuming GridMap's **Center X/Y/Z are OFF** (map_to_local returns
	a cell's corner, not center) — this was essential for diagnosing the footprint
	bugs — and a tile-name-label overlay (`N` key, `_rebuild_tile_labels()`) that
	shows every placed item's `mesh_item_name` as a `Label3D` at its origin cell.
	Rebuilt on toggle and after edits (via `_sync_after_edit()`), NOT every frame
	like the occupancy overlay — that one's cheap `ImmediateMesh` geometry, but this
	creates real `Label3D` scene nodes, too costly to tear down/recreate 60x/sec.
	Mainly useful now that many floor tile faces share one generic material
	(flagstone/grass/dirt/wood planks) and can no longer be told apart by looks
	alone.
  - **Selection highlight** (`highlight_footprint()`/
	`clear_selection_highlight()`, called by `CreatorOutline.gd` — see
	that script's own entry — requested 2026-09-10) — a white outline
	around the actual SHAPE of whatever's currently selected, not a
	bounding box: `_footprint_boundary_edges()` traces the true perimeter
	of a multi-cell footprint (an edge belongs on the boundary whenever
	the footprint does NOT also contain the cell on the other side of it
	— the standard "outline a set of grid cells" trick), so an irregular
	piece like `18a` reads correctly instead of just showing a rectangle
	around it. Deliberately NOT one edge per cell the way the occupancy
	overlay above draws (that's meant to show every individual cell,
	internal lines and all) — this is meant to read as one clean shape.
	Same `ImmediateMesh` + `MeshInstance3D` + flat unshaded material
	pattern as every other overlay here, `PRIMITIVE_LINES` with the edges
	in any order (independent segments, not a connected loop — no
	ordering needed). Lifted above the surface it sits on to avoid
	z-fighting — `floor_thickness + 0.02` for `floor_grid`/`underlay_grid`
	(both sit at floor level, unlike `prop_grid` which
	`LayeredMap._ready()` already raises `+floor_thickness`), `0.02`
	otherwise — mirrors `LayeredMap.get_tile_square_world_corners()`'s
	identical lift for the spawn overlay. Static for now, no
	marching-ants animation — offered as a possible follow-on if a plain
	outline ever feels too flat, not attempted here.
  - **Draw mode** (`draw_mode`, `D` key toggles, `draw_mode_changed(enabled)`
	signal, requested 2026-09-10) — starts OFF (**Select mode**). In Draw
	mode, Left-click/Shift+Left-click place/erase as below, and the
	placement ghost preview shows. In Select mode, Left-click instead
	calls `select_at_cursor()`: raycasts (reusing `erase_at_cursor()`'s
	exact hit-cell resolution, now factored into a shared
	`_raycast_hit_cell()` + `_origin_for_hit()`) and emits
	`object_picked(kind, id)` (`kind`: `"object"`/`"floor"`/`"underlay"`,
	WALL silently skipped) rather than painting/erasing anything —
	`CreatorOutline.gd` listens and selects + scrolls to the matching tree
	item, without re-jumping the camera (see that script's
	`_on_object_picked()`). This is the "controller emits, UI listens"
	convention again — `CreatorController` doesn't know `CreatorOutline`
	exists. `CreatorPalette.gd` also flips Draw mode automatically, both
	directions (requested 2026-09-10): forces it OFF
	(`creator_controller.set_draw_mode(false)`) whenever `SidePanel`
	switches away from the `Palette` tab (listens to its parent
	`TabContainer`'s own `tab_changed` signal) — draw mode only makes
	sense while the tool that picks WHAT gets painted is actually on
	screen, and Select mode naturally pairs with switching to `Outline`
	to browse/select objects instead. And forces it ON
	(`set_draw_mode(true)`) from `_on_layer_tab_pressed()`/
	`_on_mesh_button_pressed()` - picking a layer or a mesh is a clear "I
	want to paint" signal. Deliberately NOT on the "Show unavailable"
	checkbox (a display filter, not paint intent) or
	`_on_locate_mesh_button_pressed()` (clicking an exhausted mesh to jump
	to it, not something you can select to paint) - and deliberately NOT
	a generic click-anywhere-in-the-Palette handler on the root Control,
	since a `Button`'s default `mouse_filter = STOP` would consume the
	click before it ever reached a parent's `_gui_input()` anyway, so
	that wouldn't actually fire for the buttons/checkbox inside it -
	hooking the specific press handlers was the only approach that works.
  - **`spawn_paint_mode`** (`P` key toggles, `spawn_paint_mode_changed(enabled)`
	signal, same setter/signal treatment as `draw_mode` above) got the
	exact same "housed where you'd actually use it" treatment 2026-09-10,
	in place of an earlier idea to give both `D`/`P` their own toolbar row
	— the user's call: `D` is fine left as just a hotkey + the Palette's
	own click-to-engage behavior above (advanced users learn the hotkey,
	everyone else discovers it by clicking a mesh), but `P` (Player Start)
	isn't mesh-library-backed at all, so it doesn't belong among the
	Floor/Prop/Underlay tabs - see `CreatorPalette.gd`'s own "Misc"
	tab entry below for where it actually landed. `draw_mode`,
	`spawn_paint_mode`, and `move_mode` (new 2026-09-18, see that entry
	below) are kept MUTUALLY EXCLUSIVE - **changed 2026-09-18** from being
	the CALLER's responsibility (the Palette's click handlers explicitly
	set both flags together, e.g. picking a mesh/layer turned Player Start
	off) to being enforced INSIDE `set_draw_mode()`/`set_spawn_paint_mode()`/
	`set_move_mode()` themselves (whichever one turns on turns the other
	two off) - safe to assume a caller manages every combination stopped
	holding once a THIRD overlapping tool-mode bool existed reachable from
	a bare hotkey with no caller in the loop at all (`M`, same as `D`/`P`
	always were). The Palette's own explicit calls still work unchanged
	(now redundant, not wrong - the second call in each pair just becomes
	a no-op).
  - Controls: `D` toggle Draw/Select mode, Left-click place (Draw mode) /
	select (Select mode), Shift+Left-click erase (Draw mode only), `,`/`.` cycle mesh (not Tab —
	conflicts with UI focus once real Buttons exist), `R` rotate, `L` cycle layer
	filter (Floor → Prop → Underlay), PageUp/PageDown change level, `M` toggle Move
	mode (new 2026-09-18, see its own entry below), `O` toggle
	occupancy overlay (also `set_occupancy_overlay()`/`occupancy_overlay_changed`
	signal, and a `View` menu checkbox — no longer keyboard-only "magic",
	requested 2026-09-10, see `CreatorViewMenu.gd` below), `N` toggle tile
	name labels (same treatment - `set_tile_labels()`/`tile_labels_changed`,
	also in the `View` menu) — one `Label3D` per placed
	piece showing a direction arrow plus its `mesh_item_name` (e.g. "↑ 18a"),
	centered on the piece's actual footprint rather than pinned to its origin
	cell — it reuses the same rotate/expand-footprint calculation
	`occupied_cells` is built from (`FootprintRegistry.get_footprint()` +
	`rotate_footprint()` against the real `GridMap.get_cell_item_basis()`) and
	averages the covered cells, since the origin cell is only ever one tiny
	fine-cell-sized far corner of the shape (per the far-corner convention) —
	anchoring anything there for a piece bigger than 1×1 reads as floating off
	to the side instead of sitting on it (this bit both the name and, briefly,
	a separately-positioned direction arrow — now folded into the one
	correctly-centered label instead of a second independently-placed node),
	`P` toggle player-spawn PAINT mode — left-click TOGGLES the hovered
	tile-square in/out of `MissionData.player_spawn_cells`, independent of
	the normal mesh paint/erase (no mesh needs to be selected; hover is
	computed against `floor_grid` directly rather than `_target_grid()`,
	then snapped fine-cell→tile-square, since spawn cells aren't tied to
	whatever layer/mesh happens to be selected). The yellow overlay itself
	(see `LayeredMap.gd` above) is always visible whenever spawn cells
	exist, not gated behind `P` - only whether clicking edits it is. Hides
	the normal mesh ghost preview while active (unrelated tool/hover
	target, confusing to see both) and shows its own hover ghost instead -
	a single tile-square quad in `ghost_color` (same green) at whatever
	cell would be toggled if clicked right now, via
	`LayeredMap.get_tile_square_world_corners()` - the exact same method
	the actually-placed overlay uses, so the preview can never show a
	different square than the one that actually gets toggled. Also
	reachable from `CreatorPalette`'s "Misc" tab now (`Player Start`
	button, requested 2026-09-10) - see that entry below and `draw_mode`'s
	entry above for the mutual-exclusivity reasoning.
  - **`move_mode`** (new 2026-09-18, `M` key or `set_move_mode()`/
	`toggle_move_mode()`, `move_mode_changed` signal - same "controller
	emits, UI listens" convention as `draw_mode`/`spawn_paint_mode` above)
	- requested as "a 'move' mode... you must be able to select items and
	drag them so they move over the grid." Left-click-**drag** an
	already-placed prop/floor/underlay tile to relocate it, rather than
	delete-and-repaint: mouse-down raycasts for whatever's under the
	cursor (`_start_move_drag()`, reusing the exact same
	raycast+origin-cell resolution `erase_at_cursor()`/`select_at_cursor()`
	already use, factored out into a new shared `_resolve_placed_at(hit_grid,
	origin) -> {"kind", "id"}` helper both `select_at_cursor()` and this
	now call), remembers its kind/id/grid/mesh/orientation, and shows a
	ghost preview of that SAME mesh (`_move_ghost`, a solid preview like
	the normal draw-mode `_ghost`, not a flat quad like the spawn-cell
	ghost) following the cursor every frame while held
	(`_update_move_hover()`/`_update_move_ghost()`, driven from
	`_process()` same as every other tool's overlay). Mouse-up
	(`_finish_move_drag()`) commits the move via the new
	`LayeredMap.move_node(id, new_cell)` (see that method's own entry
	below), wrapped in `operation_history.record("Move", ...)` - a move is
	one undo step, same as a paint/erase stroke. **The original is never
	touched until release** - dragging is pure preview, exactly the same
	"don't touch real data before a real click" discipline
	`place_at_cursor()`'s own ghost already follows; a drag that ends over
	an invalid or already-occupied target (`move_node()`'s own refusal
	cases) just leaves everything exactly where it was, no partial state.
	Hover/snapping during a drag reuses `_snap_to_tile_square_far_corner()`
	(tile-square resolution, except pillars) exactly like normal
	placement, keyed off the DRAGGED item's own mesh name rather than
	whatever's currently selected for painting - and resolves against
	`current_level` (the same `PageUp`/`PageDown`-controlled Y normal
	placement uses), so changing level mid-drag doubles as a way to move
	something between levels, free of any extra mechanism.
	**Unverified in-editor** (registered/compiled cleanly via a headless
	`--import` pass plus a `--check-only --script` spot-check confirming
	no syntax errors before the known autoload-resolution wall - same
	verification level as every other new Creator UI piece this session)
	- worth a real drag-and-drop pass once available: picking up a
	multi-cell footprint piece, moving something to a different level via
	PageUp/PageDown mid-drag, and confirming a drop onto an occupied cell
	correctly cancels rather than silently overwriting.
  - **Game positions (new 2026-09-19)** - the internal fine cell / 1-BASED
	tile-square index means nothing to the game (the first tile read (1, 0,
	1)). The status bar ("Position: (x, y, z)"), the outline properties
	panel ("Position:" instead of "Cell:") and the monster spawn tile list
	now show a **game position**: the first tile square starts at 0, 0, and
	a piece's position is the near corner of the cells it really covers
	(`FootprintRegistry.placed_game_position(origin, footprint)`), so it
	doesn't change when rotated; half units only occur for pillars. Display
	only - stored data is unchanged, and `Effect.target_cell` (Move Object)
	is STILL a 1-based tile-square index (not yet aligned). **Unverified
	in-editor.**
  - **R rotates a placed piece (new 2026-09-19)**: `rotate_selection()` -
	in Draw mode R still rotates the placement ghost; otherwise it calls
	`rotate_selected_placed()`, which turns the piece selected in the
	outline (`selected_placed_id`, set by `CreatorOutline` whenever exactly
	one prop/tile is selected) a quarter turn: 1x1 pieces in place
	(origin' = origin + shift(old) - shift(new)), other footprints around
	their origin as before. One undo step, identity carried over via
	`_carry_identity()`. **Unverified in-editor.**
  - **In-place rotation of 1x1 pieces (new 2026-09-19)** - a piece's origin
	cell is a pivot on the far corner of its tile, so rotating (`R`) used
	to swing the mesh and its occupied cells around that corner into the
	neighbouring tiles while the origin stayed put. For pieces whose
	footprint is a single tile square (props like `tree`/tokens AND
	pillars) `CreatorController` now shifts the origin by
	`_origin_shift_1x1(mesh, basis)` (rotated footprint's lowest x/z minus
	the unrotated one's, computed from `rotate_footprint(get_footprint())`,
	no hand-derived offsets) so the piece rotates IN PLACE. Used by
	`_placement_origin()` (ghost + `place_at_cursor()`) and
	`_move_target_origin()` (Move mode ghost + drop). Occupancy math is
	untouched - still origin + rotated footprint, just a different origin;
	rotation 0 has shift 0, and saved missions keep their stored origins.
	Verified headlessly for tree/tall/mini/medium/exploration: the occupied
	cell set is identical at all four rotations. Re-placing the SAME mesh
	over its own tile with another rotation now lands on a different origin
	cell, so `place_at_cursor()` explicitly replaces the old piece and
	copies its identity over (`_carry_identity()`: id/parent/name/visible/
	props/actions). Larger footprints are NOT shifted (unsure yet).
	The shift lives in `FootprintRegistry.origin_shift_1x1()` (shared): the
	MOVE_OBJECT effect (`MissionPlayer._apply_object_move()`) applies it too,
	so a rotated 1x1 piece lands IN the target tile-square (target far corner
	minus the shift) instead of swinging into a neighbour.
	**Unverified in-editor** - test placing/rotating/moving 1x1 pieces.
  - **`monster_spawn_paint_mode`** (new 2026-09-19, reworked the same day,
	"Monster Spawn" button in `CreatorPalette`'s Misc tab,
	`monster_spawn_paint_mode_changed` signal, no hotkey) - draws
	`MonsterSpawn` tiles. Reuses the player-start tool's hover/ghost
	machinery; the ghost takes the ACTIVE spawn's colour. Which spawn a
	click edits is `active_monster_spawn_id` (`set_active_monster_spawn()`
	+ `active_monster_spawn_changed`; tool state, not undo-tracked, a stale
	id after an undo just reads as none): the Palette's Misc tab has an
	"Active spawn" dropdown (colour swatch + "name (N tiles)") plus a "New
	spawn" button (`create_monster_spawn()`, one undo step, new spawn goes
	in the current working group), and selecting a spawn in the outline
	tree also activates it. `_toggle_monster_spawn_cell_at_cursor()`:
	clicking a tile toggles it in the active spawn (append = next number,
	remove = the rest renumber); a tile already owned by ANOTHER spawn is
	refused (`push_warning`); with no active spawn one is created first.
	Mutual exclusivity with draw/spawn/move is enforced in all four
	setters. The overlay (`LayeredMap.refresh_monster_spawn_overlay()`) draws
	every spawn's tiles in that spawn's colour
	(`MONSTER_SPAWN_PALETTE`, by list index; active spawn more opaque)
	with a `Label3D` tile number on each; it's rebuilt at `_ready()` and in
	`apply_mission()` (Load/New/undo/redo) but **only when
	`respect_visibility` is false**, so the Player never reveals spawn
	tiles. **Unverified in-editor** (headless `--import` clean only).
- **Creator outline tree** (`CreatorOutline.gd`, attached to
  `SidePanel/Outline/Split/OutlineTree`, a `Tree`) — a scene-graph-style
  object browser: every placed `InteractableEntry` (prop/door/hazard/
  level-link) plus every `floor_placements` and every `underlay_placements`
  entry (floor/underlay tiles joined 2026-09-10, at the user's own prompting
  — "they are pretty unique on their own" — each is its own distinct placed
  instance too), plus optional, purely organizational `MissionGroup` nodes
  the designer can create to group related objects (e.g. "everything in
  this room"), requested 2026-09-10 as the "select a placed object"
  prerequisite Open item #13 had been waiting on.
  - Floor/underlay tiles reuse the exact same `id`/`parent_id` machinery as
	interactables even though `rebuild_floor_tiles()`/
	`rebuild_underlay_tiles()` do a full clear-and-rebuild rather than
	interactables' incremental single-cell sync (`sync_prop_cell()`) — both
	rebuild functions now build a lookup of the PREVIOUS placements (keyed
	by origin_cell) before clearing, and carry an old
	placement's `id`/`parent_id` forward when the new rebuild finds a match
	at the same key, only minting a fresh id when there's no match. Mirrors
	`sync_prop_cell()`'s own field-carry-over fix (see that function's
	entry above) — same problem, just solved once per whole-layer rebuild
	instead of once per cell.
  - Built at runtime like every other dynamic-content Creator UI piece
	(`CreatorPalette`, ...). Full rebuild on every `LayeredMap.
	mission_objects_changed` signal (emitted from `sync_prop_cell()`,
	`rebuild_floor_tiles()`, `rebuild_underlay_tiles()`, `apply_mission()`,
	and the group-CRUD methods below via
	`LayeredMap.notify_objects_changed()`) rather than incremental
	`TreeItem` patching — same simplicity tradeoff `CreatorPalette.
	_rebuild_mesh_grid()` already makes. `refresh()` coalesces repeated
	calls into one `call_deferred()`-scheduled rebuild rather than
	rebuilding immediately per call — the "simplest first" approach
	initially skipped this, but floor/underlay edits happen much more
	often than prop edits while actively painting a level (a full-layer
	rebuild fires on every single cell), and calling `Tree.clear()`/
	`create_item()` too rapidly back-to-back turned out to intermittently
	return null mid-rebuild — see the "hard-won lesson" below.
  - Node labels: an object or tile shows `reference_name` if set else
	`mesh_item_name` (both are `OutlineNode` fields now, see the data
	layer section above — floor/underlay tiles didn't have
	`reference_name` before 2026-09-10, so these commonly repeat when
	unset, e.g. several "1a" entries — expected); a group shows its own
	`reference_name` (falls back to "(unnamed group)", not a mesh name -
	groups have none); the always-present root item shows
	`mission.mission_name` (or "Untitled Mission"). Pre-existing saved
	missions have interactables/floor/underlay entries with `id == ""` —
	lazily adopted into the id system the first time the tree sees them
	(`refresh()`'s migration step), so old missions
	don't need a one-off conversion.
  - `SelectionType` has a fourth case, `TILE`, for floor/underlay entries
	(distinct from `OBJECT`/`InteractableEntry`, since `TilePlacement` is a
	different Resource with different fields — no `reference_name`/
	`actions`/`props`). Selecting emits `signal selection_changed(items: Array)`
	(reworked 2026-09-14 from a singular `selected(type, id)` — see
	**Multi-select** below) — `CreatorPropertiesPanel.gd` (below) is the
	only listener, same "talk only through public API + signals" convention
	as `CreatorPalette`/`CreatorController`. Selecting a single placed
	OBJECT or TILE also jumps the camera to it via
	`CreatorController.jump_to_cell(origin_cell, grid)` (the precise,
	per-instance counterpart to `locate_mesh()`, which only finds the
	first instance of a mesh name — not precise enough once several
	props/tiles share a mesh; `grid` defaults to `prop_grid` for an
	OBJECT, and is passed explicitly as `floor_grid`/`underlay_grid` for a
	TILE, tagged in that tree item's own metadata at build time so no
	re-lookup is needed) — the "find object back" half of this feature's
	purpose. A rebuild re-selects EVERY id that was selected before it and
	still exists (falls back to root only if NONE survived, e.g. everything
	selected just got erased — see **Multi-select** below for why this
	changed from reselecting just one item) — and deliberately does NOT
	re-jump the camera on a rebuild-driven reselection, only on an actual
	click, so painting elsewhere on the map while an object happens to be
	selected doesn't keep yanking the camera back to it.
  - **Multi-select** (new 2026-09-14, `select_mode = Tree.SELECT_MULTI` —
	confirmed via the Godot 4 docs that this gives native ctrl+click-toggle/
	shift+click-range selection for free, no custom input handling needed,
	but changes which signal fires: `item_selected` is replaced by
	`multi_selected(item, column, selected)`, firing once per toggled item,
	with no direct "get the whole selection" property — enumerated via
	`get_next_selected(from)` chaining from `null`) — added specifically so
	several already-placed objects can be **batch-moved into a group at
	once**, the "fix things after the fact" half of the working-group
	feature below (drawing INTO the right group from the start is the
	other half). `_selected_ids: Array[String]` tracks the FULL current
	selection, recomputed from scratch via `_recompute_selected_ids()`
	every time (matches this project's existing "simplest first, full
	rebuild over incremental patching" convention) rather than patched
	from each `multi_selected` toggle's own params. `_emit_selection_changed()`
	is the one chokepoint that builds `items` from `_selected_ids` and
	emits `selection_changed` — highlight/camera-jump only apply when
	`items.size() == 1` (a multi-selection has no single "the" object to
	outline or jump to; `_emit_selection_changed()` clears the highlight
	instead). Right-click (context menu) and a 3D-world-click pick (see
	"The reverse direction" below) both force a single-item selection
	first via a small `_select_only(item)` helper (`deselect_all()` +
	`item.select(0)`) — batch operations only ever happen through
	`CreatorPropertiesPanel.gd`'s multi-select panel, never the per-item
	context menu.
	- **Confirmed in-editor bug, worked around, 2026-09-14**: a plain
	  (no Ctrl/Shift) left-click doesn't reliably clear Tree's own prior
	  SELECT_MULTI selection on its own — intermittently leaves a stale
	  item selected alongside the newly-clicked one (keyboard nav, arrows
	  + space, doesn't have this problem — the user's own comparison is
	  what pinned it down to mouse clicks specifically). See **Hard-won
	  lessons** below for the fix (`_on_left_click()`, a post-hoc
	  `_select_only()` correction via `gui_input`).
  - **Selection highlight** (requested 2026-09-10 — "a whitish ticker
	line of the shape outline... is that feasible?", landed as a static
	outline, no animation for v1): every selection change (tree click,
	world click, or a rebuild-driven reselection - unlike the camera jump,
	this is NOT gated on `jump_camera`, since the shape/position could
	have changed even when nothing should re-jump the camera, e.g. after
	an undo) calls `CreatorController.highlight_footprint(origin_cell,
	footprint, grid)` for an OBJECT/TILE, or `clear_selection_highlight()`
	for ROOT/GROUP (no spatial footprint to show). See
	`CreatorController`'s own entry below for how the outline itself is
	drawn.
  - **The reverse direction** (world → tree, not tree → world): also
	listens to `CreatorController.object_picked` — a Select-mode left-click
	in the 3D view (see `CreatorController`'s Draw mode entry above) picks
	whatever's under the cursor, and `_on_object_picked()` selects +
	`scroll_to_item()`s the matching tree item, deliberately WITHOUT
	jumping the camera (it's already exactly where the user clicked) —
	the tree-driven selection path above jumps the camera, this one
	doesn't, that's the only difference between them.
  - Right-click context menu (root → New Group; group → New Subgroup/
	Rename Group/Delete Group/Move to…; object/tile → Move to… only) —
	groups are fully managed from the tree since they have no GridMap
	presence at all to conflict with. **Delete Group promotes its direct
	children (groups, objects, AND floor/underlay tiles) to the deleted
	group's own parent** rather than deleting them — a group is purely
	organizational, deleting one should never silently destroy placed
	objects — and if the deleted group WAS the current working group,
	`creator_controller.set_working_group(group.parent_id)` resets it to
	the same place its children just got promoted to (not undo-tracked:
	`working_group_id` is tool state on `CreatorController`, not
	`MissionData`, so it was never part of the `operation_history`
	snapshot to begin with). "Move to…" is guarded against creating a parent cycle (a
	group can't be moved into its own descendant — objects/tiles are never
	parents themselves, so this only matters for moving a group) via
	`is_valid_move_target(source_type, source_id, target_group_id)` —
	made public and parameterized 2026-09-14 (was a private
	`_is_valid_move_target(target_group_id)` reading instance state) so
	`CreatorPropertiesPanel.gd`'s batch move (below) can reuse the exact
	same cycle check per selected item, not just this single-target
	context menu. Group rename is inline-editable (double-click, or via the
	menu triggering `Tree.edit_selected()`), same native Tree UX as a file
	explorer.
  - **"Working group:" dropdown lived here briefly (2026-09-14), now lives
	on the persistent toolbar** (`CreatorToolbar.gd`, see **Creator
	tooling** below) — moved the same day it was added, once it became
	clear a designer actually wants to change it while on the Palette tab
	(where drawing happens), not the Outline tab. `_delete_group()` above
	still resets `creator_controller.working_group_id` when it deletes the
	current working group, since that state lives on `CreatorController`
	regardless of which script's UI currently exposes it.
  - **Object/tile rename/delete are deliberately NOT available from this
	tree** — rename borders on the property editing the user explicitly
	deferred to a later pass ("modify their properties in a later stage"),
	and delete would need to mirror `erase_at_cursor()`'s GridMap-clear
	path. Both stay exclusively available via the existing 3D-viewport
	paint/erase tools. True drag-and-drop reparenting (vs. the "Move to…"
	menu) is a possible follow-on, not attempted here.
  - **Unverified in-editor**, same caveat as everything else built this
	session without the ability to launch Godot and see it rendered.
- `CreatorPropertiesPanel.gd` (attached to `SidePanel/Outline/Split/
  Inspector`) — switches between the existing mission-level fields
  (`PropertiesFields` — Objective/player-count, still fully owned/
  read-written by `CreatorSaveLoad.gd` at Save/Load/New time, completely
  unchanged, this script only ever toggles their visibility) when the
  outline tree's ROOT is selected, and — **expanded 2026-09-10 from a
  read-only summary to real editing** — an editable form (`Name:` LineEdit
  + `Visible` CheckBox, plus a read-only Type/Mesh/Cell info line) for
  `reference_name`/`visible` when an object, tile, or group is selected.
  Feasible in one generic form rather than three per-type ones only
  because those two fields now live on the shared `OutlineNode` base (see
  the data layer section above) — `_resolve_node()` returns whichever
  concrete `InteractableEntry`/`TilePlacement`/`MissionGroup` matches the
  selected id, typed as `OutlineNode`, and the edit handlers
  (`_on_name_committed()`/`_on_visible_toggled()`) write straight to it
  with no type-specific branching. Both go through
  `operation_history.record()` (undo/redo) then
  `layered_map.notify_objects_changed()`, same pattern as everywhere else
  - the name field commits on Enter/focus-lost rather than per keystroke,
  same reasoning as `CreatorSaveLoad`'s objective field. The LineEdit's
  placeholder text shows the actual fallback value (mesh name, or
  "(unnamed group)") so it matches exactly what the outline tree would
  display if left blank. Doesn't need its own `mission_objects_changed`
  listener to stay in sync with edits from elsewhere (an undo/redo, the
  tree's own inline group rename) - `CreatorOutline` already re-emits
  `selection_changed` for whatever's currently selected on every rebuild,
  not just on an actual selection change, so this form's own listener
  catches it for free. Talks to `CreatorOutline` only through its
  `selection_changed` signal, same convention as above.
  - **Multi-select batch panel** (new 2026-09-14, `_multi_fields`, a THIRD
	sibling of `mission_fields`/`_object_fields`) — shown whenever
	`selection_changed` carries more than one item (`CreatorOutline.gd`'s
	tree is `SELECT_MULTI` now, see that script's own entry above).
	`_on_selection_changed(items)` is the new dispatcher, replacing the old
	`_on_outline_selected(type, id)`: `items.size() > 1` ->
	`_show_multi_selection()`, empty or a single ROOT item ->
	`_show_root()`, else `_show_single()` (today's existing single-object
	behavior, unchanged). Deliberately minimal per the request that
	motivated it ("properties view can be frozen, only the add to group
	action should be visible") — just a "N items selected" label, a
	group-picker `OptionButton` (own independent copy of the same
	"(none - root)" + `mission.groups` flat-list pattern
	`CreatorOutline`'s working-group dropdown and "Move to…" submenu both
	build too — kept as three separate small builders rather than one
	shared helper, matching this project's existing convention of each
	dialog owning its own near-identical widget-building code, e.g.
	`PropertiesDialog`/`ObjectivesDialog`/`PropActionsDialog` each have
	their own value-editor), and a "Move to Group" button. The button
	resolves every selected item (skipping ROOT, and skipping — with a
	`push_warning()` — any GROUP for which
	`creator_outline.is_valid_move_target()` says the chosen target would
	create a cycle) to its `OutlineNode` via the EXISTING `_resolve_node()`
	(already generic across `InteractableEntry`/`TilePlacement`/
	`MissionGroup` since `parent_id` lives on the shared `OutlineNode`
	base), then does ONE `operation_history.record()` reparenting all of
	them together — a single undo step for the whole batch, same "several
	related edits, one Operation" reasoning `CreatorSaveLoad`'s
	player-count fields already establish.
  - **`InteractableEntry.props`** (free-form dict, OBJECT only) has no editor for custom keys any more (the "Custom Properties…" button
	and `PropertiesDialog` were removed 2026-11-03: nothing read any key but two). The two keys that exist have a tick each in the
	properties panel, one undo step each: **"Interactible"** (`props["interactible"]`, default true = key absent; unticking stores
	`false`, ticking erases the key) and **"Show name to players"** (`props["show_name"]`, default false). Other keys already saved in
	a mission stay in the file untouched.
  - **`InteractableEntry.actions`** (`Array[PropAction]` - what a player
	can report doing to this prop, e.g. "push" this lever, and the
	`Effect`s that fire when they do, see **Story layer**'s `PropAction`
	entry) gets its own **"Actions…" button** (new 2026-09-13, OBJECT
	selections only) opening
	`PropActionsDialog` (new, `scripts/PropActionsDialog.gd`). Same
	code-built, one-instance-reused-via-`open_for(entry)` pattern as
	`PropertiesDialog` - `operation_history`/`layered_map` assigned
	directly after `.new()`, no `.tscn` node. Simpler than
	`ObjectivesDialog`'s DAG editor since a `PropAction` has no
	children/branching - just a flat scrollable list, one `PanelContainer`
	block per action (Action id / Description LineEdits, a "Single shot"
	`CheckBox` new 2026-09-14 writing `PropAction.single_shot` - see that
	field's own entry above, `already_used` itself has no authoring UI
	since it's pure runtime state - a Conditions
	list new 2026-09-14 - see `PropAction.conditions`' own entry above,
	gates whether this action is currently OFFERED to players at all -
	and a nested Effects list with its own Add/Remove - each effect row's
	leading `Effect.Type` picker toggles Set Variable / Show Stage /
	Remove Object / Test exactly the same way `ObjectivesDialog`'s own
	effect rows do (including the same `effects_list: Array[Effect]`
	signature and nested "Edit Test…" window, `_test_editor`/
	`_test_editor_container`/`_open_test_editor()` - own copy, not shared
	code, same convention as everything else here), see that script's own
	entry above), plus an "Add Action" button.
	Each block's condition/effect rows and value-type editor
	(`_build_condition_row()`/`_build_effect_row()`/`_build_value_editor()`,
	plus `_build_variable_name_option()`/`_known_variable_names()` -
	`variable_name`'s dropdown, new 2026-09-14, see `ObjectivesDialog`'s
	own entry for the full reasoning)
	are its own copies of `ObjectivesDialog`'s
	near-identical helpers rather than shared code - those are typed to a
	`MissionObjective` holder there, and every dialog in this project
	already owns its row-builder helpers independently (`PropertiesDialog`
	has its own too), so this follows that same convention rather than
	introducing a shared base class for three call sites. Rebuilds the
	whole row list on every add/remove via `queue_free()` (not immediate
	`free()`) - deliberately matching `PropertiesDialog.gd`'s identically-
	shaped row list rather than `ObjectivesDialog._rebuild_graph()`'s
	immediate-`free()` pattern: that one was forced by a DIFFERENT bug
	(`GraphEdit`'s internal children plus same-frame `add_child()` name
	collisions, see **Hard-won lessons**) that doesn't apply to a plain,
	unnamed `VBoxContainer` list - `queue_free()` is safe here specifically
	because a remove button's own click handler is still on the call stack
	when the rebuild it triggers frees that button's own ancestry.
	**`Effect.conditions`/"Move Object"/"Conditions…" (new 2026-09-18)** -
	this file's `_build_effect_row()`/`_build_condition_row()` got the
	SAME additions as `ObjectivesDialog.gd`'s own copies the same day: a
	"Move Object" `Effect.Type` entry (reusing the existing object-picker
	`OptionButton` REMOVE_OBJECT already had, plus three new X/Y/Z
	`SpinBox`es for `target_cell`), and a universal "Conditions…" button
	on every effect row (always visible, any type) opening a fourth
	single-instance-reused nested `Window`
	(`_effect_conditions_editor`/`_open_effect_conditions_editor()`) for
	`Effect.conditions` - see `ObjectivesDialog.gd`'s own entry below for
	the full reasoning on both (own copies here, same "each dialog owns
	its own row-builder helpers" convention as everything else in this
	file). `_build_condition_row()` here took the same signature refactor
	too (`holder: PropAction` -> `conditions_list: Array[Condition]` +
	`on_changed: Callable`) - this file's copy didn't have the stray
	`popup_centered()` bug `ObjectivesDialog.gd`'s own `_open_test_editor()`
	turned out to have (see that entry), nothing to fix here.
	**"Math" (new 2026-09-18, same session)** - a further same-shape
	addition: a "Math" `Effect.Type` entry revealing a `math_box`
	(operator `OptionButton` + two operand mini-editors, see
	`ObjectivesDialog.gd`'s own `MATH`/`_build_math_operand_editor()`
	entries for the full reasoning) - own copies of
	`_known_int_variable_names()`/`_build_math_operand_editor()` here,
	same convention as everything else in this file.
	**"Variables…" (new 2026-09-19)** - a FIFTH nested editor,
	`_message_variables_editor`/`_open_message_variables_editor()`, own
	copy of `ObjectivesDialog.gd`'s identical addition for
	`Effect.message_variables`' `$1`/`$2`/... list - see that script's own
	entry for the full reasoning, including why reordering swaps by INDEX
	rather than reusing `_move_in_array()`.
	**Unverified in-editor**, same caveat as everything else built this
	session without the ability to launch Godot and see it rendered.
- **`TriggersDialog`** (`scripts/TriggersDialog.gd`, new 2026-10-06) - the authoring UI for `MissionData.triggers` that was missing
  (the runtime already fired them): the Creator's **"Triggers…"** button (`%TriggersButton`, next to Objectives/Variables in `PropertiesFields`,
  opened by `CreatorSaveLoad`). A flat list of blocks like `PropActionsDialog`; each trigger has **When** (a round checkpoint - Before/At/After the
  player phase, Before/At/After the monster phase - OR an event = the action id of any prop's `PropAction`, listed from the mission), **priority**
  (lower fires first), **One shot** (untick for a repeating trigger, e.g. "every round before the monster phase"), **Conditions** and **Effects**
  (the shared `EffectEditor` rows). Every edit is an undo step. Unlike an objective (reached once) a trigger can repeat. Smoke-tested headlessly
  (button resolves, a trigger can be added and switched to event mode); look not seen. **"Or" events (2026-10-30)**: an event trigger can listen to several events - `MissionTrigger.extra_event_ids` next to the main `event_id` (`watches(event)`, `event_list()`; `MissionRuntime.fire_event()` uses `watches()`), so "the lever is pulled OR the door is kicked in" is one shared trigger; the Triggers dialog shows an "or" row (picker + remove) per extra event and a "+ or another event" button, and switching the trigger to a round checkpoint clears the extras; older triggers simply have none. Checked headlessly (fires on the two listed events only, a repeating trigger counted 3); the dialog look not seen. Not built: reordering triggers (priority decides),
  firing events other than prop actions.
- **`EffectEditor`** (`scripts/EffectEditor.gd`, new 2026-10-06, a `RefCounted`) - **the shared Condition/Effect editor widgets.
  SUPERSEDES every "own copy per dialog / each dialog owns its own row-builder helpers" remark in the entries below** (those described
  the situation before this refactor): the condition row, the effect row (all eight `Effect.Type` widget groups), the value-type picker,
  the variable-name pickers, the MATH operand editor and the nested windows ("Edit Test…", an effect's "Conditions…", message
  "Variables…", spawn "Monsters…" + `MonsterPropertiesDialog`) used to be copied into `ObjectivesDialog` and `PropActionsDialog` (functionally
  identical, ~900 lines each). Now each dialog owns ONE `EffectEditor`: `_editor.setup(self, _commit_field)` in `_ready()` (host = the dialog
  Window the nested windows are added to, commit = the dialog's `_commit_field(label, mutate)` that records the undo step), `_editor.mission = ...`
  in `open_for()`, then `_editor.build_condition_row(list, condition, on_changed)` / `build_effect_row(list, effect, on_changed)`. Behaviour is
  unchanged (verified with a throwaway scene: every effect type's row builds, a row's remove goes through the commit callable, all nested editors open,
  both dialogs load). `TriggersDialog` uses it too.
- **`ObjectivesDialog.gd`** (new 2026-09-12, `class_name ObjectivesDialog
  extends Window`) - the DAG editor for `MissionData.objectives`, opened
  via `CreatorSaveLoad.gd`'s **"Objectives…"** button (`%ObjectivesButton`,
  replacing the old single win-objective `%ObjectiveLineEdit` - see that
  script's own entry below). Same "built entirely in code, one instance
  created by the opener and reused via `open_for(mission)`" pattern as
  `PropertiesDialog`/`CreatorSettingsDialog` - `operation_history`/
  `layered_map` assigned directly, not `@export`/`NodePath`.
  - **Layout**: an `HSplitContainer` - a `GraphEdit` canvas on the left (an
	"Add Node" button - **renamed 2026-09-18 from "Add Root Objective"**,
	see the **root/non-root invariant** entry below for why - in its own
	`HBoxContainer` toolbar row above
	it - a bare `Button` as a direct `VBoxContainer` child stretches to the
	full container width and looks oversized, `SIZE_SHRINK_BEGIN` in an
	`HBoxContainer` keeps it sized to its own content), a properties panel
	(`ScrollContainer` > `VBoxContainer`) on the right showing whichever
	node is currently selected - matches the "DAG editor + side properties
	view, selection-driven" shape requested during design.
  - **Root/non-root invariant, enforced automatically (new 2026-09-18)** -
	replaces a real design flaw the user caught: "there is no option to
	indicate the first objective... design wise it is a bit flaky that you
	need to add nodes as root and that they become unrooted when they are
	connected." Landed as: **"Add Node"** (renamed from "Add Root
	Objective" - `_on_add_node_pressed()`, was `_on_add_root_pressed()`)
	still just appends to `mission.objectives` under the hood, since a
	freshly-created node genuinely has no incoming connections yet and so
	naturally starts as a root anyway - the name was only ever exposing an
	implementation detail, not a real designer choice ("as there is no
	button to create non root nodes I now understand why"). The actual
	fix is `_reconcile_root(objective)`, called from inside
	`_on_connection_request()`'s and `_on_disconnection_request()`'s own
	`operation_history.record()` mutate `Callable`s (not after - `record()`
	snapshots its "after" state the instant `mutate.call()` returns, so a
	mutation made afterward would silently fall outside the undo
	snapshot): connecting something INTO a node removes it from
	`mission.objectives` if it was still there; disconnecting a node's
	LAST remaining incoming edge adds it back, so it never goes silently
	unreachable. Scans every node currently in the graph
	(`_node_by_name.values()`) rather than just the edge's own two
	endpoints, since a DIFFERENT node could also still connect into the
	same target - it only stops "having incoming connections" once EVERY
	parent is gone. **This also closes a real latent correctness bug**,
	not just a UX gap: under the OLD behavior, a node that was still a
	root AND reachable as someone's child would be evaluated TWICE by
	`MissionRuntime` (once as its own independently-watched root group -
	see `_init()`'s `for root in mission.objectives` seeding - once again
	via its parent's own traversal). **Deliberately NOT applied on node
	delete** (`_on_node_close_requested()`) - that function's "an orphaned
	subtree simply disappears rather than getting re-rooted" is its own
	pre-existing, documented, deliberate cascade-delete behavior;
	reconciling roots there would silently turn it into "preserve every
	orphan as its own new root" instead, a bigger behavior change than was
	asked for. `_rebuild_graph()` also runs an equivalent one-time
	migration pass over every node it just BFS'd (`visited`, since
	`_node_by_name` isn't populated yet at that point) to retroactively
	fix any PRE-EXISTING mission saved under the old behavior, the same
	"lazily migrate on first touch" convention the outline tree's own
	`id == ""` adoption already uses - silent, not
	`operation_history`-tracked, matching that same precedent.
  - **Root visual indicator** (new 2026-09-18, same request) -
	`_summary_text()` now prefixes `"★ Root\n"` whenever
	`_mission.objectives.has(objective)`, so a root reads as one at a
	glance instead of only being distinguishable by "no arrow points into
	it" (easy to miss with several roots on screen). Always reflects the
	CURRENT enforced state (see the invariant entry above) - never
	something that can drift stale, since both connect and disconnect
	explicitly `_refresh_graph_node()` the target end of the edge
	afterward (the SOURCE end was already refreshed for its own
	Leaf/Branch status - this is the same call, now also covering the
	target's possible root-status change).
  - **Graph population** (`_rebuild_graph()`): BFS from every root in
	`mission.objectives`, visiting each unique `MissionObjective` once even
	though it's a DAG (a node reachable from more than one parent still
	only gets ONE `GraphNode` - `_node_by_name`/`_name_by_node`/
	`_graph_node_by_objective` dictionaries map both directions, since
	`GraphEdit`'s own signals only ever hand back node NAMES or the `Node`
	itself, never the `MissionObjective` resource). Each `GraphNode` shows
	a one-line summary (`_summary_text()` - "Leaf (WIN/LOSE)" or "Branch",
	plus condition/optional counts, plus the "★ Root" prefix above when
	applicable) and has one slot with both an input and
	output port always enabled, so any node can be dragged into a
	connection either direction (a root's input just stays unused). A
	never-before-opened node's `editor_position` is still `Vector2.ZERO`,
	so it's placed at a fixed `(60, 80)` base margin plus a BFS-order
	horizontal fan-out instead of literal `(0, 0)` - confirmed in-editor
	that `GraphEdit` draws its own built-in zoom/minimap controls floating
	over the canvas's top-left corner, so a node placed at the true origin
	renders (and is clickable) underneath them; a real (even manually-
	dragged-back-near-origin) position is left alone.
  - **Confirmed in-editor bug, fixed**: `_rebuild_graph()`'s cleanup step
	used to `queue_free()` every `Node` `GraphEdit.get_children()` returned
	- but `GraphEdit.get_children()` incorrectly includes its own internal
	`_connection_layer` node even with `include_internal` at its default
	(a confirmed Godot engine bug, not a mistake on this project's part -
	see godotengine/godot#91857 upstream). Freeing that layer left
	`GraphEdit.gui_input()` hard-erroring on every subsequent click
	("connections_layer is missing") and silently broke node dragging
	entirely (while connection-dragging partially still worked, since it
	apparently follows a different internal code path) - one bug
	explaining two reported symptoms at once. Fixed by only freeing
	children that are actually `is GraphElement` (what this dialog itself
	ever adds), leaving `GraphEdit`'s own internal nodes alone - see the
	Hard-won lessons entry below for the general rule this is an instance
	of. **That fix used `queue_free()`, which turned out to be its own,
	second bug** - `queue_free()` defers actual removal to end of frame,
	so a SECOND `_rebuild_graph()` within the same frame (e.g. clicking
	"Add Root Objective" twice) tried to `add_child()` a new `GraphNode`
	under the same name as one still technically present (queued, not yet
	gone), and Godot silently discarded the requested name in favor of its
	own auto-generated placeholder instead of erroring - breaking every
	later name-keyed lookup for that node with no error anywhere. Fixed by
	switching to immediate `remove_child()` + `free()` - see Hard-won
	lessons below for the general rule.
  - **Connections ARE the DAG edges**: `GraphEdit.connection_request()`/
	`disconnection_request()` resolve both ends back to `MissionObjective`s
	via `_node_by_name`, `operation_history.record()` the
	`children.append()`/`erase()`, then call `_graph.connect_node()`/
	`disconnect_node()` to actually draw/remove it - `GraphEdit` never
	auto-connects on its own, the request signals are just permission to
	do so after validating (rejects a self-loop or an already-existing
	edge). Requires `_graph.add_valid_connection_type(0, 0)` (called once
	in `_ready()`) - `GraphEdit` won't even emit `connection_request`
	for a port-type pair that isn't explicitly whitelisted, even when both
	ports share the identical type (see Hard-won lessons below - a real
	bug hit and fixed in-editor 2026-09-12, not a hypothetical).
  - **Delete is a full node delete, not a single-edge removal** (edge-only
	removal is what dragging a connection off already does) - a plain
	"Delete Node" `Button` child on each `GraphNode` (confirmed in-editor
	that `GraphNode.show_close`/`close_request` don't exist on this Godot
	version - same manual "×"-button pattern used for every other remove
	action in this dialog, instead of relying on a built-in close affordance)
	removes the node from EVERY parent's `children` that references it
	(and from `mission.objectives` if it was a root) in one
	`operation_history` entry, then rebuilds the graph. Any subtree ONLY
	reachable through the
	deleted node simply won't appear in the rebuilt graph - nothing else
	references it, so it's freed like any other unreferenced `Resource`,
	no explicit cascade-delete needed.
  - **Properties panel** (rebuilt per selection): Description (`LineEdit`),
	Outcome (`OptionButton` WIN/LOSE, `disabled` whenever `children` isn't
	empty - only meaningful on a leaf), Priority (`SpinBox`), then
	Conditions and Effects as small inline list editors
	(`_build_condition_row()`/`_build_effect_row()` + `_build_value_editor()`
	- a type picker [String/Bool/Int/Float, defaulted from
	`typeof(current_value)`] plus the one matching value widget, same
	reasoning as `PropertiesDialog`'s own per-type widgets: a
	`Condition`/`Effect.value` is a loosely-typed `Variant`, only checked
	against its target variable's DECLARED type at evaluation time by
	`MissionRuntime._coerce()`, not enforced here - `variable_name` is a
	dropdown now (new 2026-09-14, `_build_variable_name_option()`/
	`_known_variable_names()` - built-ins plus every declared
	`MissionData.custom_variables` name, shared by both
	`_build_condition_row()` and `_build_effect_row()` within this one
	file; selects nothing/blank rather than silently picking the first
	entry if the currently-set name isn't among them, e.g. authored before
	the variable was declared). `_build_effect_row()` also gained a leading `Effect.Type` `OptionButton`
	("Set Variable"/"Show Stage"/"Remove Object"/"Test", the last two new
	2026-09-14) that toggles between FOUR widget groups (same "build them
	all, toggle `.visible`" trick `_build_value_editor()` already uses for
	its own type picker): the variable_name+value widgets above for
	SET_VARIABLE, a group-picker `OptionButton` (`mission.groups`, no
	"(root)" entry) writing `effect.target_group_id` for SHOW_STAGE, an
	object-picker `OptionButton` (every entry in `mission.interactables` +
	`floor_placements` + `underlay_placements`, labeled
	`"<name> (<origin_cell>)"` - the cell disambiguates entries sharing a
	mesh name, e.g. several "gate"s or every plain "1a" floor tile, unlike
	the group picker which doesn't need it since groups are already
	uniquely named) writing `effect.target_object_id` for REMOVE_OBJECT, an
	"Edit Test…" button for RUN_TEST (see below - its editor doesn't fit
	one row the way the other three do), and (new 2026-09-17, see **Story
	layer**'s own `SHOW_MESSAGE` entry) a plain message `LineEdit` writing
	`effect.message` for SHOW_MESSAGE - the simplest of the five widget
	groups, no separate editor needed. `_build_effect_row()`'s signature
	changed the same day from a typed `holder: MissionObjective` (used only
	for `holder.effects.erase(effect)`) to a plain `effects_list: Array[Effect]`
	parameter - a bare array reference works identically whether it's an
	objective's own `.effects`, an optional objective's `.effects`, or a
	RUN_TEST effect's nested `.pass_effects`/`.fail_effects`, which is what
	lets this same row-builder recurse into a Test's own branches.
	**Reordering, new 2026-09-17** ("could we fix the UI so that effects
	and conditions can easily be moved up and down... its kinda shitty
	having to delete all because you want to add something in the
	beginning") - `_build_condition_row()`/`_build_effect_row()` both
	gained "↑"/"↓" buttons alongside the existing "×" remove button,
	swapping the row's own Condition/Effect with its neighbor via a new
	`_move_in_array(array, item, delta)` helper (own copy, same
	convention as this dialog's other row-builder helpers -
	`PropActionsDialog.gd` has an identical copy) - takes a plain `Array`
	rather than a typed one, since a typed `Array[Condition]`/`Array[Effect]`
	is still a real Array object underneath in GDScript, so mutating it
	through an untyped parameter still affects the caller's actual array.
	Each button disables itself when the item is already at that end (no
	point offering a no-op move), recomputed correctly on every reorder
	since the SAME `on_changed` callback that already rebuilds the row
	list after add/remove runs after a move too - no separate refresh
	path needed. This mattered because implicit-AND conditions and an
	ordered effects list (priority-sensitive - see `MissionTrigger.priority`'s
	own doc for why effect ORDER matters, e.g. one effect writing a
	variable another reads) previously had no way to reorder at all short
	of deleting and re-adding everything from scratch.
	**Nested "Edit Test…" window** (`_test_editor`/`_test_editor_container`,
	built once via `_build_test_editor()`, repopulated via
	`_open_test_editor(effect)` - same single-instance-reused pattern as
	`_optional_editor` immediately below): an Attribute `OptionButton`
	(Intelligence/Will/Agility/Strength) writing `effect.test_attribute`; a
	Required Successes `SpinBox` (labeled "never shown to the player")
	writing `effect.required_successes`; an Accumulate Variable dropdown
	(`_build_variable_name_option()`'s underlying name list plus a leading
	"(none)" entry, since accumulation is optional unlike a `Condition`/
	`Effect`'s `variable_name`) writing `effect.accumulate_variable_name`;
	and Pass Effects / Fail Effects, each its own list of
	`_build_effect_row(effect.pass_effects, ...)`/`(effect.fail_effects, ...)`
	rows plus an Add button - reusing the row-builder recursively, so a
	Test's own branches can contain any effect type, including another
	Test. And Optional Objectives as a list of rows each with an "Edit…" button
	opening a small **nested** `Window` (`_open_optional_editor()` -
	description + its own Conditions/Effects list, reusing the exact same
	row-builder helpers) - the "a dialog opens a smaller dialog" pattern
	`PropertiesDialog`'s own Add-Property `ConfirmationDialog` already
	established. Every edit goes through `_commit_field()` (a thin wrapper
	around `operation_history.record()` + `layered_map.notify_objects_changed()`).
	**Fixed again 2026-11-04: the optional objective's "Edit…" button did nothing** - `_open_optional_editor()` had lost its final `popup_centered()` (it was probably removed together with the stray one described next), so an optional objective could be added but never edited. It now pops up (only when not already open, so the add/remove rebuilds do not move it). The runtime was fine (an optional objective's effects apply once when its conditions hold, while its parent node is current).

**Optional objectives that appear only when a condition holds (2026-11-15)**: `MissionObjective.appear_conditions` (implicit AND, empty = shown from the moment its node is active, as before; edited in the optional objective's window under "Appears only when", "Add Appear Condition"). While they do not hold the objective is not listed in the objective label / quest log and cannot be completed, even when its achieve conditions hold (`MissionRuntime.optional_is_available()`, used by `_check_current_objectives()` and `get_current_optional_objectives()`). Not sticky: it is hidden again if the condition stops holding, except once achieved, which stays listed with its tick. No popup announces the appearance (the label just gains the line, refreshed after every checkpoint, action and defeat). Headless-checked (hidden, completion blocked while hidden, appears, completes, stays after hiding); the editor section was not seen on screen.

**Phase label (2026-11-04)**: the round-1 text "Players spawn. Place your tokens, then play." is gone (the label says "Player phase" like every round) and `MissionPlayer._place_phase_label()` keeps the label right under the objective label however many lines that has (it overlapped once the optional objectives made the objective label longer). **Optional objectives in the Player (2026-11-04)**: the objective label gets an "Optional:" section under the current objective, listing the optional objectives (with a description) of the CURRENT node(s): "• text" until done, "✓ text" in green once achieved; they vanish when the story moves past their node (that is when they expire). When one is completed (`MissionRuntime._check_current_objectives()` queues it, `drain_pending_optional_completions()`) `MissionPlayer._show_optional_completions()` - called after every checkpoint and after every action / defeat (`_advance_to()`, `_on_objectives_progressed()`) - shows a popup "Optional objective completed: <text>" and logs it to the quest log ("Optional objective"; with a debug fast start only the log entry). The quest log's current objectives list adds "<text> (optional)" (+ " ✓" when done). `MissionRuntime.get_current_optional_objectives()` is the query. Translated (es, nl). Verified in a headless Player (label before / after, the popup text, the journal entry); an optional objective WITHOUT conditions counts as achieved at the first check, so give it one. Not seen on screen.

	**Confirmed bug, found and fixed 2026-09-18 while adding the feature
	below**: `_open_test_editor()`'s body ended with BOTH
	`_test_editor.popup_centered()` AND a stray, leftover
	`_optional_editor.popup_centered()` right after it (no other `func`
	line separated them, so both statements were genuinely part of the
	same function) - almost certainly a copy-paste leftover from using
	`_open_optional_editor()` as this function's own starting point,
	never cleaned up. Every "Edit Test…" click was popping up the Optional
	Objective editor window too, unconditionally. Fixed by deleting the
	stray line - found incidentally while adding a THIRD nested editor
	with the same `popup_centered()` shape (see the Conditions entry
	right below) and reading this function's true end carefully rather
	than assuming its boundary from the surrounding comments.
	**Effect-level Conditions (new 2026-09-18)** - requested directly:
	"can we make effects also conditional? Only execute the effect if its
	condition holds. If no conditions specified we should execute." A new
	`Effect.conditions: Array[Condition]` field (implicit AND, empty =
	always fires, same convention as every other conditions list in this
	project) applies UNIFORMLY to all six `Effect.Type` kinds, checked
	once at the very top of `MissionRuntime.apply_effect()` before it
	branches on `type` at all - see that method's own entry below.
	Doesn't fit in the main effect row (six existing widget groups already
	crowd it), so - same "doesn't fit one row, open a small nested Window"
	shape as "Edit Test…" - every effect row now also has a "Conditions…"
	button (**always visible**, unlike the type-gated widget groups,
	since conditions apply regardless of type) opening a FOURTH nested
	editor, `_effect_conditions_editor`/`_open_effect_conditions_editor(effect)`,
	built the same single-instance-reused way as `_optional_editor`/
	`_test_editor`. This needed `_build_condition_row()` itself refactored
	first: its signature changed from a typed `holder: MissionObjective`
	(used only for `holder.conditions.find()`/`.erase()`) to a plain
	`conditions_list: Array[Condition]` parameter plus an `on_changed:
	Callable` - the EXACT same refactor `_build_effect_row()`'s own
	`effects_list` parameter already went through on 2026-09-14, for the
	identical reason: a bare array reference works identically whether
	it's an objective's own `.conditions`, an optional objective's
	`.conditions`, or - now - an `Effect`'s own `.conditions`, which isn't
	a `MissionObjective` at all. Both existing call sites (the main
	properties panel, `_open_optional_editor()`) updated to pass
	`.conditions` directly; the new editor is the third call site.
	**"Math" (new 2026-09-18, same session, see **Story layer**'s own
	`MATH` entry for the full authoring/runtime picture)** - a further
	widget group in `_build_effect_row()`: a `math_box` (operator
	`OptionButton` - `+`/`−`/`×`/`÷`/`mod` - plus two operand
	mini-editors), visible only when `type == Effect.Type.MATH`, reusing
	the existing `var_option` target-variable picker (now visible for
	`SET_VARIABLE` OR `MATH`, both write `variable_name`). Two new
	helpers: `_known_int_variable_names()` (like `_known_variable_names()`
	but filtered to `MissionVariable.Type.INT` - built-ins
	`round_number`/`player_count` plus any INT-typed `custom_variables`
	entry - "filtered to the ones of type int" per the request), and
	`_build_math_operand_editor(effect, prefix)` - ONE function for both
	operand A and B (`prefix` is `"math_operand_a_"`/`"math_operand_b_"`)
	via `Object.get()`/`.set()` dynamic property access rather than two
	near-identical copies, since the three fields each operand reads/
	writes only differ by that prefix - a "Var" `CheckBox` toggles between
	a literal `SpinBox` and a variable `OptionButton` sourced from
	`_known_int_variable_names()`.
	**"Variables…" (new 2026-09-19, same session, see **Story layer**'s
	`message_variables` entry for the full picture)** - a FIFTH nested
	editor, `_message_variables_editor`/`_open_message_variables_editor()`,
	opened by a button next to the SHOW_MESSAGE `message_edit` `LineEdit`
	(the message text itself stays inline - only the growing `$1`/`$2`/...
	variable list needed its own Window). Lists each `$N:` entry with a
	variable dropdown (the unfiltered `_build_variable_name_option()` -
	unlike `MATH`'s operands, any declared type is valid narrative text),
	reorder ↑/↓, and a remove button, plus "Add Variable". Reordering
	swaps by INDEX directly rather than reusing `_move_in_array()` - that
	helper resolves its target by VALUE (`array.find(item)`), which
	silently breaks for an `Array[String]` that can legitimately repeat
	the same variable name (unlike every other reorderable list here,
	which holds unique `Resource` references) - `.find()` would always
	hit the FIRST matching entry regardless of which row was clicked.
  - **Canvas layout is NOT undo-tracked** - `editor_position` is pure
	authoring metadata, saved directly to each node when the dialog closes
	(`_on_close_requested()`), not wrapped in `operation_history.record()`,
	so rearranging nodes doesn't clutter the undo stack.
  - **Actively verified in-editor 2026-09-12** (unlike most of this
	session's other work) - node dragging and connection-making both hit
	real `GraphEdit` engine gotchas along the way (see Hard-won lessons:
	the `_connection_layer`-in-`get_children()` bug and the
	`add_valid_connection_type()` requirement), both since fixed. Still
	worth a full pass once available: multi-parent (DAG-converging) delete
	behavior, the nested optional-objective editor, and the
	condition/effect value-type editors haven't specifically been exercised
	yet.
- **`MissionVariablesDialog.gd`** (new 2026-09-14, `class_name
  MissionVariablesDialog extends Window`) - editor for
  `MissionData.custom_variables`, built specifically to close the gap
  that caused a real "my conditional action never becomes available" bug
  report (see **Story layer**'s "One variable registry" entry for the
  full story) - before this dialog, nothing anywhere in the Creator could
  actually DECLARE a `MissionVariable`, so any `Condition`/`Effect`
  referencing an undeclared name was silently a no-op. Opened via
  `CreatorSaveLoad.gd`'s **"Variables…" button** (`%VariablesButton`,
  same `PropertiesFields` location as `%ObjectivesButton`, mission-level
  not per-object). Same code-built, one-instance-reused-via-`open_for(mission)`
  pattern as `ObjectivesDialog`/`PropActionsDialog` -
  `operation_history`/`layered_map` assigned directly after `.new()`.
  Flat scrollable list, one `PanelContainer` block per variable (Name
  LineEdit, Type `OptionButton` [Bool/Int/Float/String], one matching
  Default-value widget) - same shape as `PropActionsDialog`'s action
  list. Unlike `_build_value_editor()`'s own internal type picker
  elsewhere (a per-FIELD guess defaulted from `typeof(current_value)`),
  this dialog's Type picker IS the variable's actual declared type, so
  switching it also resets `default_value` to that type's zero value
  (`false`/`0`/`0.0`/`""`) rather than leaving a stale mismatched value
  sitting there - `_zero_default()` duplicates `MissionRuntime._zero_value()`'s
  exact shape rather than reusing it (that lives on a live-playthrough
  `MissionRuntime` instance, not a static utility this Creator-only
  dialog has any business constructing one of just to reach a 4-line
  helper). No duplicate-name or blank-name validation - matches this
  project's existing "not yet validated in-editor" precedent for
  `reference_name` uniqueness. **Unverified in-editor**, same caveat as
  everything else built this session without the ability to launch Godot
  and see it rendered.
- `CreatorSaveLoad.gd` — attached to `MenuBar/File`, a `PopupMenu` under the
  top-spanning `MenuBar` (`CanvasLayer/MainLayout/MenuBar`, see
  `MainLayout`'s entry above) - New/Save/Load/Back are menu items now
  (added via `add_item()` in `_ready()`, dispatched through one
  `id_pressed` handler), not standalone Buttons in a toolbar row.
  New/Save/Load also carry REAL keyboard accelerators (Ctrl+N/Ctrl+S/
  Ctrl+O, `add_item()`'s 3rd `accel` param, requested 2026-09-10) -
  Godot's own `MenuBar` accelerator-forwarding makes these work globally
  even while the menu is closed, not just a visual hint. Safe to bind
  natively here specifically because none of these three keys are ALSO
  handled manually anywhere else in the Creator (unlike Ctrl+Z or bare
  `O`/`N`, which `CreatorController._unhandled_input()` already owns —
  those stay inline-text-only hints instead, see `OperationHistory.gd`/
  `CreatorViewMenu.gd` below, to avoid a keypress firing twice through
  two separate bindings). Also has a **"Settings…"** item (requested
  2026-09-10) opening `CreatorSettingsDialog` (built once in `_ready()`,
  reused across opens, same pattern as `CreatorPropertiesPanel.gd`'s
  `PropertiesDialog`) - see that entry and `CreatorAutosave.gd`'s below.
  Holds a
  child `FileDialog` (**Access = User Data**, not File System - not
  Resources either, since 2026-09-11: `missions_dir` moved from
  `res://missions` to `user://missions`, same read-only-in-an-exported-
  build reasoning as `CreatorSettings`/`CreatorAutosave` below, just
  applied to normal manual Save/Load - `res://` silently can't be written
  to from the shipped `.exe`, so plain Save was broken there too, not
  just the autosave system). Reuses `MissionIO` + `LayeredMap.apply_mission()`.
  Also owns `%ObjectivesButton`, `%VariablesButton`, and
  `%MinPlayersSpinBox`/`%MaxPlayersSpinBox`
  - those live in `SidePanel/Outline/Split/Inspector/PropertiesFields`
  (see `CreatorPropertiesPanel.gd`'s entry above), not this script's own
  node. **`%ObjectivesButton` replaced `%ObjectiveLineEdit` 2026-09-12**
  (see `ObjectivesDialog.gd`'s own entry below for the DAG editor it
  opens) - unlike the old LineEdit, there's no local widget state to keep
  synced or flush at Save time, since the dialog edits
  `layered_map.mission.objectives` directly and rebuilds itself fresh from
  the mission every time it's opened (same as `PropertiesDialog` editing
  `InteractableEntry.props` directly). **`%VariablesButton`** (new
  2026-09-14, sibling of `%ObjectivesButton`) opens `MissionVariablesDialog`
  the same way - see that script's own entry above. The player-count `SpinBox`es remain
  **live-synced** (2026-09-10, for undo/redo, see `OperationHistory.gd`
  below) - each wraps `operation_history.record()` on `value_changed`;
  `_apply_player_count_fields()` is still called once more at Save time as
  a harmless safety net (catches a value typed but never committed before
  Save was clicked). `_on_mission_objects_changed()` (listens for
  `LayeredMap.mission_objects_changed`, Load/New/undo/redo) now only
  refreshes the player-count fields - the equivalent objective-field
  refresh is gone along with the LineEdit it used to serve. The old
  `_ready()` that pinned the toolbar row's right
  edge against `CreatorPalette.PANEL_WIDTH` (a stopgap for the row
  overlapping the palette) is gone - moot now that there's no toolbar row
  to overlap anything, see Open item #12.
- **`CreatorAutosave.gd`** (new node, sibling of `CreatorController`/
  `DebugSync`) — two-tier autosave/backup driver, requested 2026-09-10
  ("one of the most frustrating things in editors is that you can lose
  data"). Settings come from the `CreatorSettings` autoload (see that
  entry above); this script just drives two `Timer`s (built in code in
  `_ready()`, same as every other dynamic node in this project) off them.
  **STATELESS rotation**: rather than tracking a rotation index in memory
  (confusing across app restarts), each backup is named
  `<mission_name>_<tier>_<timestamp>.tres` (`tier`: `autosave`/
  `checkpoint`; timestamp zero-padded `YYYYMMDD-HHMMSS`, hand-formatted
  via `Time.get_datetime_dict_from_system()` rather than
  `get_datetime_string_from_system()`'s default `HH:MM:SS` - a literal
  `:` isn't valid in a Windows filename, and this project's Creator ships
  as a Windows `.exe`). After writing a new one, the whole backup
  directory is rescanned for files matching that mission+tier's own
  prefix, sorted (zero-padding makes lexicographic sort == chronological
  sort), and the oldest deleted until back at the configured count -
  simple, self-healing, works the same on the first save of a session or
  the fiftieth. Reuses `MissionIO.save_mission()` (already exists,
  already verified round-trip correctness) for the actual write - no new
  save logic, just a scheduled call to the same path a manual Save uses,
  targeting a different file each time. `apply_settings()` (called once
  at `_ready()`, and again whenever `CreatorSettings.settings_changed`
  fires) is the ONE place "do nothing if not enabled" actually lives -
  stops both `Timer`s entirely when disabled, rather than leaving them
  running and skipping the save inside the callback, so disabled really
  means no background ticking at all, not a checked-but-still-running one.
- **`CreatorSettingsDialog.gd`** (new, `extends Window`, instantiated once
  by `CreatorSaveLoad.gd`'s `_ready()`, opened via its "Settings…" menu
  item) — the settings form: an Enabled checkbox, a Backup Location
  `LineEdit`, and four `SpinBox`es (copies/interval-minutes × two tiers,
  all `min_value = 1` matching the request's own "int > 0" constraint).
  Same code-built-dialog pattern as `PropertiesDialog.gd`. `open()` reads
  current `CreatorSettings` values into the form; the Save button writes
  them back and calls `CreatorSettings.save_settings()` (which persists to
  disk and emits `settings_changed` - `CreatorAutosave.gd` is the only
  current listener, no direct coupling between the dialog and the
  autosave driver). Closing via the window's own X button discards
  whatever was typed, same as any other unsaved form - no separate
  Cancel button needed.
  - **Unverified in-editor**, same caveat as everything else built this
	session - especially worth confirming: toggling `enabled` off in the
	dialog actually stops both timers (no new files appear after Save);
	rotation actually deletes the oldest file once over the configured
	count, independently per tier; a mission with an empty `mission_name`
	still autosaves under `untitled_*` without erroring.
- **`OperationHistory.gd`** (attached to `MenuBar/Edit`, a `PopupMenu`
  sibling of `MenuBar/File`) — undo/redo for the Creator, requested
  2026-09-10 ("I think this means we need to store a stack of relevant
  changes done"). **Design**: rather than separate do()/undo() logic per
  mutation kind, every recorded `Operation` stores a deep-duplicated
  `MissionData` snapshot (`.duplicate(true)`) from immediately before and
  after the change; undo/redo is then just
  `LayeredMap.apply_mission(snapshot.duplicate(true))` (duplicated again
  on the way OUT, so the live mission is never the same object instance
  sitting in the history stack - Resources are reference types, a later
  edit would otherwise corrupt the stored snapshot) for every mutation
  kind uniformly - painting, erasing, group CRUD, property edits all just
  become "mission was A, now it's B." `apply_mission()` already emits
  `mission_objects_changed`, so `CreatorOutline`'s tree,
  `CreatorPalette`'s availability grid, and now `CreatorSaveLoad`'s
  fields all refresh after any undo/redo with zero extra wiring. Trades
  memory (a full mission snapshot per operation, capped at
  `MAX_OPERATIONS = 50`) for never needing per-mutation-kind reverse
  logic - "simplest first", missions here are modest in size.
  - `func record(label: String, mutate: Callable) -> void` - the API
	every mutation site calls, wrapping its EXISTING mutation code in a
	`Callable` rather than being restructured: `CreatorController.gd`
	(paint/erase/spawn-cell-toggle), `CreatorOutline.gd` (group create/
	rename/delete/move), `CreatorSaveLoad.gd` (objective/player-count, see
	that script's entry above). Melds into the top-of-stack `Operation`
	instead of pushing a new one when the label matches and it's within
	`MELD_WINDOW_MSEC` (1.5s) - the user's own example ("pressing the
	player count button 6 times should be one operation") - which also
	naturally makes a whole paint/erase drag stroke one undo step, since
	every cell painted during one continuous drag shares the "Paint"/
	"Erase" label.
  - **Reentrancy**: one recorded mutation's side effect can trigger
	ANOTHER recorded mutation - e.g. `CreatorSaveLoad`'s min-players field
	clamping max-players when min gets dragged above it, which fires
	max's own `value_changed` → `record()` call mid-`mutate.call()` of the
	outer one. `record()` tracks whether it's already inside a `mutate`
	call and, if so, just runs the nested `mutate` directly without its
	own before/after/push-or-meld bookkeeping - the outer call's own
	`after` snapshot naturally absorbs the nested change, so what the user
	experienced as one action stays one `Operation`.
  - **Ctrl+Z/Ctrl+Shift+Z are handled in `CreatorController._unhandled_input()`,
	NOT on this script's own node** - `OperationHistory` is attached to a
	`PopupMenu` (a `Window`-derived node), and whether a `Window`'s
	`_unhandled_input()` fires reliably while closed/invisible is
	genuinely uncertain without being able to run the editor to check.
	Reusing `CreatorController`'s own `_unhandled_input()` (already proven
	reliable this session for every other keyboard shortcut) was the
	lower-risk choice - it just calls `undo()`/`redo()` directly, same as
	the Undo/Redo menu items' own `id_pressed` handler does. The menu
	items themselves grey out via `set_item_disabled()` whenever there's
	nothing to undo/redo. Labels read "Undo (Ctrl+Z)"/"Redo
	(Ctrl+Shift+Z)" (requested 2026-09-10, "show the hotkey") - plain
	inline text, deliberately NOT a real `set_item_accelerator()` binding
	the way `CreatorSaveLoad.gd`'s New/Save/Load got, since Ctrl+Z is
	already bound manually above - a second, native binding on top of
	that would risk firing twice per keypress.
  - **Unverified in-editor**, same caveat as everything else built this
	session without the ability to launch Godot and see it rendered -
	especially worth confirming: a paint stroke → undo reverts GridMap +
	tree + palette together; rapid SpinBox clicks → one undo reverts all
	of them; undoing past a group delete → members reattach to the group,
	not left orphaned at root.
- `CreatorViewMenu.gd` (attached to `MenuBar/View`, sibling of `File`/
  `Edit`) — exposes `O`/`N` as checkable menu items ("Occupancy Overlay
  (O)"/"Tile Name Labels (N)"), requested 2026-09-10 so they're no longer
  keyboard-only "magic" toggles nobody would discover without reading this
  file. The hotkeys still work exactly as before (still handled directly
  in `CreatorController._unhandled_input()`) - both paths now route
  through the same `CreatorController.set_occupancy_overlay()`/
  `set_tile_labels()`, which emit `occupancy_overlay_changed`/
  `tile_labels_changed` that this menu listens to, so the checkmark here
  can never drift out of sync with whichever path actually toggled it.
  Same reasoning as `OperationHistory.gd`'s entry above for why these are
  inline-text hints rather than real accelerators - `O`/`N` are already
  bound manually, a second native binding risks double-firing.
  **Unverified in-editor.**
- **`CreatorContextMenu`** (`scripts/CreatorContextMenu.gd`, a node under `MainLayout` in `MissionMap.tscn`, branch `feature/editor-context-menu`, 2026-10-31) - the 3D view's right-click menu. `FreeLookCamera` only starts looking around once the mouse has moved more than `CLICK_SLOP` (4 px) with the right button down, and a right-click that never did emits `context_requested` instead (so a plain click no longer hides/captures the cursor). On a piece (`CreatorController.pick_at_cursor()`) it selects it like a Select-mode click - unless it already belongs to the selection - and offers **Actions…** and **Properties…** (props only; `CreatorPropertiesPanel.current_prop()/open_actions()/open_properties()`), **Move to stage** (submenu: root + every group; puts every selected piece under it, one undo step) , **Rotate** and **Delete** (the selection). On empty ground: Select / Draw / Move mode and Level up / down. Checked headlessly (click vs drag, menu contents, Actions dialog opens, stage move, delete) and the menus in a real window; the real right-click on the board not tried by hand. **Visible** (2026-10-31): a check item toggling `OutlineNode.visible` of the selected pieces (all visible -> hide, else show; one undo step; groups are not pickable so not covered). **Mission menu** (`CreatorSaveLoad._build_mission_menu()`, top-level, after View): Objectives… / Variables… / Characters… / Triggers… press the same buttons as the root's properties panel (added deferred, the menu bar is still setting up its children in `_ready()`). **View > Grid** (`show_grid_overlay`) hides the hover reference grid.
- `FreeLookCamera.gd` — editor-style navigation: right-click-drag to look, WASD to
  move while dragging, scroll wheel to dolly (not while the pointer is over a Control, so scrolling a side panel never zooms the 3D view), Shift to boost speed. Its
  `_input()` bails out on a right-click that's over a `Control`
  (`get_viewport().gui_get_hovered_control() != null`) before engaging -
  otherwise it captures the mouse out from under any UI that also wants a
  right-click (e.g. `CreatorOutline`'s context menu) - see "Hard-won
  lessons" below.
- `debug/DebugSync.gd` — temporary manual test harness. Keys **1/2/3/4** (deliberately
  *not* F5-F8, which are Godot's own Run/Run Scene/Pause/Stop shortcuts and get
  intercepted by the editor): 1 = sync+dump MissionData to Output, 2 = clear
  everything, 3 = save, 4 = load-and-dump-separately (for comparing round-trips).

**App shell** (`ui/`, `player/`):

- **Main menu restyle (2026-10-22, branch `experiment/menu-restyle`, from the designer's mockup)**: `MainMenu` builds its pages in code now (`MainMenu.tscn` only keeps Background, Dim and the two FileDialogs): logo top left with an "Unofficial App" subtitle and the entries centred under it - Load game / New game / Editor (second page: Mission editor, Campaign editor, Play one mission, Load a mission save, Back) / Quit -, the cog (Options) and a **Community** button bottom left (the mockup says "Collection"; mapped to Community, rename if wanted), Credits + What's new + version bottom right. `MenuStyle` (`scripts/MenuStyle.gd`, static) = the look: **Cinzel** (`fonts/Cinzel.ttf`, OFL, variable weight, lowercase renders as small caps) for entries with an outline, an ornament divider under each (`models/ui/menu_divider.png`, keyed out of the mockup screenshot: white, alpha) and `StyleBoxTexture` framed buttons (`models/ui/menu_button_square.png` = the cog, gear included, `menu_button_wide.png`, drawn whole - their aspect already matches the buttons). **All of this is the designer's REAL art (2026-10-26)**: he delivered a folder of finished pieces (Button_ARROW / PREVIOUS-NEXT / OPTIONS / COLLECTION / INSTALL / BEGIN-CAMPAIGN, Label_CAMPAIGN-NAME plaque, Banner_TEXT divider, language flag and book / quest icons, card frame images, Texture_ROCK / Background_CAMPAIGN, logo, first-screen illustration) and they live in `models/ui/` under short names (`back_arrow`, `nav_arrow`, `options`, `collection`, `button_install`, `button_begin`, `plaque`, `divider`, `flag_en/es/fr`, `icon_campaign`, `icon_mission`, `icon_dash`, `card_frame`, `card_gradient`, `bg_rock.jpg`, `bg_detail.jpg`; `icon_clock.png` is the one piece he did not deliver, taken from his Illustrator file `MockupASCENT.ai`). `MenuStyle.texture_button()` shows a picture as a button (the lettering of Collection / Install / Begin campaign is part of the picture; the Collection button is not used), `plaque_button()` puts text on his blue plaque, `gear_button()` is the options picture. The hand extraction from the .ai file (PDF renders over black and white, matted) was only a stop-gap and is gone. Not used yet: Logo_ASCENT (it carries the typo "UNOFICCIAL"), Illustration_FIRSTSCREN (the menu background is the same art), Gradient.png (its recipe is baked into Background_CAMPAIGN) and Image_CAMPAIGN (cover example). **"Game assets" is a tab of the Options dialog now** (`AssetImportPanel`, was `AssetImportDialog`; `VoiceSettingsDialog` tabs: General, Voice, AI, Game assets) - the main menu button is gone. Compile-checked and screenshotted in a real 1152x648 window (main, Options > Game assets, editors page); button hover looks and the Community button label not judged.
- `MainMenu` — **revamped 2026-10-07: the main page is about playing campaigns** - (no "Continue" - removed again) "New Campaign" and "Load Campaign" (both open the campaign screen on the matching page; Load is disabled without save games), "Editors & Tools" and "Exit". "Editors & Tools" is a second page
  of the same scene (`%MainPanel`/`%EditorsPanel`) for authors/testers: Mission Editor, Campaign Editor, Play a Single
  Mission (a `FileDialog` over `user://missions/`, loads `MissionPlayer.tscn` with the chosen path via `GameState`),
  Load a Mission Save (`user://saves/`) and Back. Mission folder history: it moved from `res://missions` to
  `user://missions` 2026-09-11 - same `res://` is read-only in an exported
  build reasoning as `CreatorSettings`/`CreatorAutosave` (see **Hard-won
  lessons**), just applied to the Creator's own manual Save/Load this time,
  not just the autosave system. Both dialogs use `FileDialog.access = ACCESS_USERDATA` with `current_dir` set on each open.
  The old `res://missions/*.tres` dev/test fixtures were deleted the same day.
- `MissionPlayer.gd` — loads the mission via `MissionIO`, calls
  `%LayeredMap.apply_mission(mission, true)` (the `true` is new 2026-09-14 -
  `respect_visibility`, see `LayeredMap.gd`'s own entry above). `%InfoLabel`
  used to always show a debug overlay (mission name + tile/interactable/
  underlay counts) - **removed 2026-09-23**, it now stays hidden and is only
  ever shown (and only ever set) for the "Failed to load mission" error
  case. Runs
  the basic round loop (see **Story layer**'s `RoundCheckpoint.Checkpoint`
  and `MissionRuntime`): round 1 first shows the spawn area (if authored,
  see below) and waits for confirmation, then Player phase → "All players
  done" button → walks every remaining checkpoint, actually firing
  triggers/checking objectives at each one via `_advance_to()` → Darkness
  phase (a flat `darkness_phase_duration` (2 s) timed pause standing in for real
  world-effect resolution + monster AI, neither built yet) → loops back to
  Player phase, round incremented. `%DarknessOverlay` (a full-rect
  `ColorRect`, `mouse_filter = IGNORE` so it darkens without blocking
  clicks) is the only phase-change visual so far.
  **`%EndPhaseButton` hidden AND disabled until the first real Player phase
  (new 2026-09-23)** - it used to be visible and enabled (Godot's own
  `Button` defaults) from the moment the scene loaded, all through embark
  and spawn placement - normally hidden from view behind those full-screen
  modal scrims, but a real functional gap underneath: `_voice_end_phase()`
  only checks `.disabled` before firing the button's `pressed` signal, so
  the voice/typed "end phase" command could skip straight to darkness phase
  before the table had even placed a figure, in whatever brief window
  wasn't covered by a modal (e.g. a mission with no spawn cells authored,
  where `_show_spawn_area_and_confirm()` shows no dialog at all). `_ready()`
  now sets both `.visible = false` and `.disabled = true` up front;
  `_enter_player_phase()` (the only place that used to just flip `.disabled`)
  now sets both back to their normal values, same as it always has for
  every LATER round's player phase too.
  **First pass at a real HUD layout (new 2026-09-23)**, toward mockup
  screenshots the user supplied (Quest/Threat icons top-right, a Gear/
  Party icon pair bottom-left each popping a small stacked menu above
  itself, End Phase bottom-right, portraits bottom-center - confirmed
  with the user that End Phase stays bottom-RIGHT, matching the mockups,
  not bottom-left as an earlier note of theirs suggested). The new pieces
  (Quest/Threat, Gear/Party + their popup menus) are `PlayerHud.gd` (see
  its own entry below) - a new `hud: PlayerHud`, built in `_ready()` and
  added early (right after `apply_mission()`) so it's present under the
  embark/spawn modal scrims like everything else already is. **A round
  counter was tried the same day and then removed again, same-day
  follow-up request** ("remove all round indicator") - both the mockup's
  own top-right round card (`PlayerHud`'s short-lived `set_round()`/
  `_round_value_label`) and the round number `%PhaseLabel` used to embed
  in its own text ("Round %d - player phase", etc.) are gone; `phase_label`
  still shows the phase itself ("Player phase", "Darkness phase...",
  "Players spawn. Place your tokens, then play.") - only the round NUMBER
  was the thing asked to go, not the phase status text around it.
  `current_round` itself is untouched (still drives `round_number` via
  `_runtime.sync_builtins()`) - only ever DISPLAYED nowhere now. The
  EXISTING pieces (`%ObjectiveLabel`, `%PhaseLabel`, `%EndPhaseButton`)
  stayed `MissionPlayer.tscn`'s own nodes, just repositioned/restyled there -
  `%ObjectiveLabel` is now a `RichTextLabel` (was `Label`; `bbcode_enabled`,
  `fit_content`, `scroll_active = false`) so `_refresh_objective_label()`
  can show a two-tone header ("Current Objective:" in accent colour) +
  body in one control (`[lb]`-escaping any literal `[` in a mission-
  authored description, so it can't be misread as a BBCode tag).
  **`%ObjectiveLabel` hidden until the spawn-placement dialog closes, same
  day, follow-up request** ("hide the objective till after the players
  spawn dialog") - same "hide until after embark + initial positioning"
  treatment `%EndPhaseButton` already got above, applied here too:
  `_ready()` sets `objective_label.visible = false` up front (right
  alongside `end_phase_button`'s own hide), and `objective_label.visible =
  true` is set right after `await _show_spawn_area_and_confirm()` returns
  - correct either way that call behaves: it shows a real confirmation
  dialog and awaits it when the mission has spawn cells authored, or is a
  same-frame no-op when it doesn't (see that function's own doc) - the
  objective reveals exactly when the table would first actually look at
  the board either way. `_refresh_objective_label()`'s own first call
  (right after `_runtime` is constructed, well before this point) is
  unaffected - it still sets the text immediately, just onto a still-
  hidden label, so there's nothing left to compute once the label
  actually becomes visible.
  `%EndPhaseButton` gets a flat red `StyleBoxFlat` theme (`_style_end_phase_button()`,
  called once from `_ready()`) - including its own `disabled` style,
  since a `StyleBoxFlat` override doesn't otherwise change the disabled
  look, and this button is genuinely disabled/re-enabled across the round
  loop (see the entry just above). **The old standalone `%BackButton` is
  gone** - "the back to main menu is in the menu" - `MissionPlayer.
  _on_back_button_pressed` (unchanged) is now wired as `hud.back_to_menu`,
  called from the new Gear menu's "Back to Menu" item instead. Deliberately
  NO copyrighted art anywhere in this pass (this project ships zero of
  that, see **Official asset overrides**) - every new icon is a flat
  coloured circle/square with plain text, same "generated placeholder, not
  a real asset" approach `HeroCatalog`'s own dummy portraits use; the
  fantasy parchment/stone-carved look in the reference screenshots is the
  real shipped game's own UI art and was never a goal to literally
  reproduce, only the LAYOUT (what exists, where, mocked vs. wired) was.
  `_refresh_objective_label()` (renamed 2026-09-14 from `_show_objective()`)
  shows only the objective(s) `MissionRuntime.get_current_objective_descriptions()`
  currently considers active, NOT `mission.objectives` (the DAG's static
  roots) directly - reading the roots unconditionally used to spoil any
  branch/leaf the players hadn't actually reached yet. Its first call
  moved from early in `_ready()` (info-label section) to right after
  `_runtime` is actually constructed, since it now needs the runtime to
  exist; re-called from `_advance_to()` (every checkpoint transition) and
  via `PlayerInteractionController.objectives_progressed` (every prop
  action - handled by the new `_on_objectives_progressed()`, see that
  script's own entry below), since either can advance
  the DAG frontier mid-game, not just once at mission start.
  **`show_stage(group_id)`** (new 2026-09-14) - the "Show Stage" effect's
  actual orchestrator (see **Story layer**'s own entry for the full
  design): no-ops if the group is unknown or already `visible` (so a
  duplicate detection result or a re-fired trigger can't show the setup
  dialog twice); otherwise flips `group.visible = true` FIRST (so
  `MissionData.is_effectively_visible()`'s ancestor walk sees this group,
  and its now-reachable descendants, correctly when
  `_format_stage_pages(group, mission.get_stage_requirements(group_id))`
  computes what to show), `await`s `dialog.ask_narrative()` with the
  result (skipped if there's nothing to list), then
  `layered_map.repaint_visible_entries()`. Called from THREE places, all
  draining/awaiting the exact same way: `_ready()` (once, for
  `mission.find_starting_group_ids()` - before players are placed, tell
  them what the starting room needs, THEN show the "put players" dialog,
  matching the request this was built from), `_advance_to()` (drains
  `_runtime.drain_pending_stage_reveals()` right after
  `evaluate_checkpoint()`, alongside the `_refresh_objective_label()`
  call), and the new `_on_objectives_progressed()` (same drain, after a
  fired `PropAction`). Both of those same two call sites also drain
  `_runtime.drain_pending_object_removals()` (new 2026-09-14, same day as
  `Effect.Type.REMOVE_OBJECT` itself) right alongside the stage-reveal
  drain, calling `layered_map.remove_node(id)` for each - no `await`
  needed, unlike a stage reveal there's no dialog to show. Still **no
  actual movement/LOS/player-position tracking** — the app never tracks
  real positions (see **Story layer**), which is why "players spawn" is
  just a highlighted area + a confirmation dialog, not anything the app
  verifies. **`_frame_camera_on_spawn_area()`** (new 2026-09-14, called
  from `_show_spawn_area_and_confirm()` right after the yellow overlay
  goes visible) - the scene's own starting `Camera3D` transform is just
  wherever it happened to be left in the editor, which could easily leave
  the spawn area out of frame, or sitting too close to actually tell
  where it is relative to the rest of the map. Jumps
  `camera` (`@onready var camera: FreeLookCamera = $Camera3D` - a direct
  child of the root, no unique name needed) to the spawn cells' own
  centroid via `FreeLookCamera.jump_to()` (already existed, reused
  unchanged from the Creator's own "locate a placed instance" features),
  with a distance scaled to the spawn area's bounding radius
  (`SPAWN_VIEW_MIN_DISTANCE`/`SPAWN_VIEW_RADIUS_MULTIPLIER`) rather than
  one fixed distance regardless of size - a small authored area doesn't
  get an unnecessarily distant view, a large one still fits. Corner
  positions come from `LayeredMap.get_tile_square_world_corners()`, the
  same method the spawn overlay's own geometry is built from.
- **`PlayerHud.gd`** (new 2026-09-23, `class_name PlayerHud extends Control`)
  — the new HUD chrome pieces from **`MissionPlayer.gd`**'s own "First pass
  at a real HUD layout" entry above: two circular "Quest"/"Threat" icon
  buttons top-right, and a Gear/Party icon pair bottom-left (a top-right
  round-counter card was also built the same day, then removed again the
  same day - see that entry's own note). Built entirely in code and added as a plain child by
  `MissionPlayer._ready()` (same "runtime-constructed object, plain var,
  no `@export`/`NodePath`" pattern `PropertiesDialog`/`ObjectivesDialog`
  use) rather than a `.tscn` node, since its content is fully generated and
  it needs `dialog`/`back_to_menu`/`show_map`/`show_monsters` wired in
  right after construction.
  - **The top-right "Quest"/"Threat" icons are view switches, not mocks
	(new 2026-09-23, same day, follow-up request)** - "Quest" ->
	`show_map.call()`, "Threat" -> `show_monsters.call()`, both `Callable`s
	MissionPlayer wires to `_set_monster_display_visible.bind(false)`/
	`.bind(true)` - the exact same swap the `M` key and the "show map"/
	"show monsters" voice/typed commands already drive (see
	`MissionPlayer._set_monster_display_visible()`'s own doc above).
	`_round_icon_button()`'s signature changed to take an
	`on_pressed: Callable` per button instead of always wiring the generic
	mock handler, so these two are real while everything else built from
	the same helper (nothing else currently is, but the helper itself no
	longer assumes "mock" the way it originally did).
  - **Every menu item is a pure mock EXCEPT "Back to Menu"** - per the
	user's own framing ("we can make mocks for all menu items, we will
	implement them one by one"): the Gear menu ("Back to Menu", "Line of
	Sight", "Options", "Rules Reference", "Save") and Party menu ("Quest
	Log", "Campaign Log", "Feats", "Heroes", "Inventory") are `GEAR_ITEMS`/
	`PARTY_ITEMS` consts, each just a plain `Button`; clicking one calls
	`_on_mock_item_pressed(item_name)`, which shows
	`dialog.ask_ok("<item> - not yet implemented.")` and does nothing
	else - EXCEPT `"Back to Menu"`, prepended separately (not part of
	`GEAR_ITEMS`, see the array-typing note below), which instead calls
	the `back_to_menu: Callable` MissionPlayer wires to its own (unchanged)
	`_on_back_button_pressed` - the one real, relocated piece of
	functionality this pass moved rather than mocked. **"Options" and
	"Rules Reference" are also real now, same-day follow-up requests** -
	`_build_popup_menu()`'s per-item wiring is a `match` now, not a plain
	if/else: `"Options"` -> `_on_options_pressed()` -> `open_voice_settings.
	call()` (a `Callable` MissionPlayer wires to the new
	`VoiceSettingsDialog.open` - see that script's own entry below), and
	`"Rules Reference"` -> `_on_rules_reference_pressed()` -> `OS.
	shell_open(RULES_REFERENCE_URL)`, Fantasy Flight's own hosted rulebook
	PDF, opened in the system browser - nothing fetched/embedded here.
  - **The two `["Back to Menu"] + GEAR_ITEMS` build confirmed a real
	GDScript typing gotcha**: `+` between an untyped array LITERAL and a
	`const Array[String]` produces a plain untyped `Array`, not
	`Array[String]` - `_build_popup_menu(items: Array[String])` then hard
	runtime-errors ("does not have the same element type as the expected
	typed array argument"), caught by an actual headless scene test, not
	just reasoned about. Fixed by building the typed array explicitly
	(`var gear_items: Array[String] = ["Back to Menu"]; gear_items.
	append_array(GEAR_ITEMS)`) instead of concatenating with `+`.
  - **`_build_popup_menu(items) -> VBoxContainer`** is the one genuinely
	reusable piece: a `VBoxContainer` pinned by its BOTTOM-left corner,
	positioned just above the toggle-button row, starting empty
	(`offset_top == offset_bottom`, zero height) and hidden. Setting
	`grow_vertical = Control.GROW_DIRECTION_BEGIN` is what makes it
	actually grow UPWARD as its buttons give it a real minimum size
	(Godot's own default would grow it downward/both instead) - this is
	the entire mechanism behind "a menu that stacks above the icon that
	opened it," no manual height math needed anywhere.
  - **Toggle behaviour**: `_on_gear_pressed()`/`_on_party_pressed()` each
	close the OTHER menu first, then flip their own - mutually exclusive,
	matching the mockup (only one popup showing at a time). No
	click-outside-to-close in this first pass (a reasonable simplification
	given everything behind it is a mock anyway) - clicking the SAME
	toggle button again is the only way to close one without picking an
	item.
  - **No copyrighted art** - every icon is a flat coloured circle/square
	`StyleBoxFlat` with a short plain-text label (`"Quest"`/`"Threat"`, a
	gear/group Unicode glyph for the two toggle buttons) - same "generated
	placeholder, not a real asset" approach `HeroCatalog`'s own dummy
	portraits use (see that class's own entry above). The mockup's own
	parchment/carved-stone art style is the real shipped game's UI art and
	was never a goal to literally reproduce here - only the LAYOUT
	(what exists, where, and which pieces are wired vs. mocked) was.
  - Verified headlessly in a scene (not just compiled): both menus build
	the expected item count, both start hidden, gear/party toggling is
	mutually exclusive and
	closes on a second press of the same button, `back_to_menu` actually
	fires (and closes the menu) on "Back to Menu," a mock item press
	with `dialog == null` is a safe no-op rather than an error, and
	`_on_quest_pressed()`/`_on_threat_pressed()` invoke `show_map`/
	`show_monsters` exactly once each (also a safe no-op when unset).
	**Not visually confirmed in-editor.**
- `PlayerDialog.gd` (`%Dialog` in `MissionPlayer.tscn`) — reusable async
  dialog, built at runtime (same reasoning as `CreatorPalette` - content/
  buttons vary per call): `ask_ok(text, dim = true)` (`dim = false` hides the scrim so the scene behind stays visible), `ask_yes_no(text) -> bool`,
  `ask_count(text, min, max) -> int`, `ask_narrative(pages) -> void`
  (OK/NEXT/BACK through multiple pages), `ask_choice(text, option_labels, option_disabled: Array[bool] = []) -> int`
  (new 2026-09-14, nullable-by-convention via `-1` - one button per
  `option_labels` entry, result = that entry's index, plus a trailing
  "Cancel" button, result `-1`, always present - reuses the exact same
  `_set_buttons(specs)`/`_closed` mechanism every other `ask_*` method
  does). `option_disabled` (same day, second addition - an exhausted
  `PropAction.single_shot` action, see that class's own entry above) greys
  out that option's button instead of omitting it, so the player can see
  it exists but can't be chosen again; a shorter (or empty, the default)
  array just leaves the remaining options enabled. `_set_buttons(specs)`
  reads a `spec.get("disabled", false)` key to drive this - every other
  `ask_*` method's specs simply don't set that key, so they're unaffected.
  **Modal** while visible - the root
  Control is a full-screen dim scrim (`mouse_filter = STOP`, deliberately
  relying on the same STOP-blocks-everything-behind-it mechanism
  `CreatorPalette`'s background bug worked through earlier this session,
  rather than working around it) so nothing else (camera, the End Phase/Back
  buttons, the world) is reachable until answered; the actual visible box
  (text + buttons) is a child centered near the top, not the root itself.
  This is the mechanism **Story layer**'s "asked" variables (things the app
  can't compute, only ask - "is a player on tile 2a") are meant to use once
  the evaluator exists; not wired to variables yet. `ask_narrative()` got
  its first real caller 2026-09-14 - `MissionPlayer.show_stage()`'s
  board-setup pages (see **Story layer**'s "Show Stage" entry).
  `ask_choice()`'s first (and so far only) caller is
  `PlayerInteractionController._offer_actions()`'s multi-action picker -
  see that script's own entry below.
  - **Confirmed bug, fixed same day**: `_on_button_pressed(result: Variant)`
	(every button from every `ask_*()` call funnels through this one
	handler) checked `result == "_next"`/`"_back"` (the `ask_narrative()`
	page-nav sentinels) unconditionally - once `ask_choice()` started
	passing `int` results (an option's index, or `-1` for Cancel),
	comparing those against a `String` literal threw `Invalid operands
	'int' and 'String' in operator '=='` at runtime rather than just
	returning `false` - GDScript's `==` isn't defined for every
	Variant type pair, see **Hard-won lessons** below. Fixed by guarding
	both string comparisons behind `typeof(result) == TYPE_STRING` first.
- `HeroCatalog.gd` — never instantiated, just a shared namespace (same
  pattern as `RoundCheckpoint`) for the SLOT_COUNT (6) party roster:
  `slot_name(i)`/`slot_color(i)`/`slot_portrait(i)` (new 2026-09-23, see
  below). **Real hero names now** (`HERO_NAMES` = Chance/Galaden/Brynn/
  Vaerix/Kehli/Syrus) - names alone aren't copyrighted content (just
  labels), unlike the actual portrait art. Shared between `EmbarkDialog`
  and `PlayerInteractionController` so both always agree on what slot N
  looks like.
  **Hero portraits, first UI-polish pass (new 2026-09-23)** - this project
  now ships DUMMY placeholder portraits (`models/heroes_<name>.png`,
  256x256 RGBA - matches the real official portraits' own size, generated
  once via a throwaway Pillow script: each hero's `HeroCatalog.slot_color()`
  hue as the background, a thin ring border, and the name in bold text -
  "same size, just put the name on it") and swaps in a user's own official
  portrait when present, same **Official asset overrides** mechanism every
  other asset in this project already uses - never ships/redistributes the
  real art. `slot_portrait(index) -> Texture2D` calls the new
  `OfficialAssetOverrides.texture_for(placeholder_path)` (see that
  autoload's own entry below) with `PORTRAIT_PATHS[index]`. `OfficialAssetMap.MAP`
  gained the 6 `heroes_<name>.png -> <Name>` entries (the official Unity
  asset's plain `m_Name`, confirmed by inspecting the game's own dump - no
  prefix/suffix, unlike the floor/underlay names). `EmbarkDialog`'s party-
  select grid and `PlayerInteractionController`'s portrait dock both now
  show the actual portrait texture (a `TextureRect`, `STRETCH_KEEP_ASPECT_COVERED`)
  instead of a flat colour swatch - see those scripts' own entries below for
  the layout details (a border-only stylebox for EmbarkDialog's selection
  state, since a flat `bg_color` style would just be painted over by the
  portrait icon; an outlined name-caption `Label` overlay for the dock,
  since real art has no text baked in the way the placeholder does).
  **The dock portrait's flat colour background was removed entirely, same
  day, follow-up request** ("remove the color behind the player... the new
  image replaces it") - `_make_portrait()`'s `Panel` now uses a
  `StyleBoxEmpty` instead of a `StyleBoxFlat` with `HeroCatalog.slot_color()`
  as `bg_color` - the portrait texture already fully covers the panel, so
  that colour was only ever visible as a stray tint/sliver around the
  texture's edges, not an intentional fallback worth keeping.
  **`PORTRAIT_SIZE` bumped 56 -> 96, same day, follow-up request** ("too
  small") - now matches `EmbarkDialog`'s own portrait cell size; both
  `_row`'s layout and `_make_portrait()`'s `custom_minimum_size` already
  derived from the constant, so nothing else needed touching. Verified
  headlessly in a scene (autoloads unavailable in `-s` script mode): every
  slot's portrait loads at 256x256, `EmbarkDialog` builds all 6 buttons with
  a non-null icon, `PlayerInteractionController._make_portrait()` returns a
  `TextureRect` + `Label`, and dropping a fake file at
  `user://official_assets/Chance.png` makes `slot_portrait(0)` return THAT
  texture instead of the placeholder - the override path actually works,
  not just compiles. **Not visually confirmed in-editor.**
- `PlayerAttribute.gd` (new 2026-09-14) — same never-instantiated shared-
  namespace pattern as `RoundCheckpoint`/`HeroCatalog`: the `Attribute` enum
  (`INTELLIGENCE`/`WILL`/`AGILITY`/`STRENGTH`) a "Test" is rolled against -
  see **Story layer**'s "Test" entry and `Effect.Type.RUN_TEST`. The engine
  never computes a hero's actual dice pool or bonuses (some heroes have
  positive/negative bonuses on different attributes, all baked into the
  number the table reports), so this enum exists purely to label which
  attribute a Test is about - `attribute_name(attribute) -> String` is the
  one static helper, used to build dialog prompts and Creator dropdown
  labels.
- `EmbarkDialog.gd` (`%Embark` in `MissionPlayer.tscn`) — shown once right
  after a mission loads, before anything else (round 1, spawn confirmation,
  all of it) - the table picks which `HeroCatalog` slots are playing.
  `ask_roster(mission) -> Array[int]` returns the selected slot indices in
  slot order (which player number is which character, not just a count).
  Enforces `MissionData.min_players`/`max_players` (both default to the
  full 1-6 range, so a mission with nothing authored stays unrestricted):
  once `max_players` are selected, every remaining unselected slot greys
  out (`Button.disabled`, not hidden) until one gets freed up again; Start
  stays disabled below `min_players`. Authored in the Creator via
  `%MinPlayersSpinBox`/`%MaxPlayersSpinBox` next to the objective field in
  `CreatorSaveLoad.gd`, same "only read at save/load time" pattern as the
  objective `LineEdit`. Equipment selection is explicitly deferred - "for
  now we focus on adding players." **Modal** - same full-screen scrim
  mechanism as `PlayerDialog` (see that entry above), especially important
  here since nothing else in the Player scene should be reachable before a
  party even exists.
  **Party-select grid now shows portraits (new 2026-09-23)** - each cell is a
  `VBoxContainer` (toggle `Button` + a name `Label` below it), not a single
  flat-colour toggle button - `btn.icon = HeroCatalog.slot_portrait(i)` +
  `expand_icon = true` fills the button with the portrait, and selection
  state is shown via `_slot_style()` (a border-only `StyleBoxFlat`, `normal`/
  `disabled` invisible, `hover` a thin white border, `pressed` a
  `HeroCatalog.slot_color()`-tinted border) since a flat `bg_color` style
  (the old approach) would just be painted over by the portrait icon and
  never show. **Confirmed left-aligned with dead whitespace down the right
  side, same day** - the smaller 96px portrait cells (vs. the old 100x60
  flat buttons) no longer fill `background`'s fixed 360px minimum width,
  and `GridContainer`'s default `SIZE_FILL` just reports its own smaller
  natural width rather than stretching/centering into the extra space, so
  the grid sat flush left inside the `VBoxContainer`. Fixed with
  `grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER`. Verified
  headlessly (not just reasoned about): a scene test measured the grid's
  actual global rect against its containing panel's - 32px on both sides,
  not a left/right split. **Both page titles are bold, same day** -
  `_bold_title(label)` (new) wraps the default theme font in a
  `FontVariation` with `variation_embolden = 1.0` rather than bundling an
  actual bold font file - Godot 4's own synthetic-bold knob, confirmed
  working headlessly (the override resolves to a real `FontVariation` with
  a non-null `base_font` even before the Label enters the tree).
- `PlayerInteractionController.gd` (`%InteractionDock` in `MissionPlayer.tscn`)
  — drag-to-interact UI, matching the original companion app's own gesture:
  drag a hero portrait onto the world to interact with something. First pass
  only (see Open items): `set_roster(roster)` (called once by
  `MissionPlayer._ready()` after `EmbarkDialog` resolves) rebuilds the
  portrait row from the actual chosen party - dock position and
  `HeroCatalog` slot aren't the same thing once the roster isn't slots
  0..N-1 in order (e.g. `[0, 2, 5]`), so drag state tracks the dock
  position and looks up the real slot for anything shown to the user.
  Dragging a portrait draws a `Line2D` toward the cursor, hovering an
  `InteractableEntry` with `props["interactible"]` not explicitly false
  AND at least one action whose own `conditions` currently hold (new
  2026-09-14, see **Story layer**'s `PropAction` entry - previously just
  checked `actions` non-empty) highlights its footprint
  cells (filled quads, same corner-math style as every other overlay in
  this project) - `_resolve_action(entry)` (new 2026-09-14) is the cheap
  EXISTENCE check `_interactable_at()`'s highlight test uses, wrapping
  `MissionRuntime.first_available_action()` with a null-entry-safe,
  mission_runtime-not-ready fallback (plain `entry.actions[0]` - shouldn't
  normally happen once the game has actually started).
  **Releasing over one now presents a real choice** (2026-09-14, replacing
  the earlier "always fires `entry.actions[0]`" behavior once
  `PropAction.conditions` made more than one simultaneously-available
  action possible - "eg an action is only available if certain variable
  is in place... interact with a tree that has actions: pick fruit,
  climb... the choice must be presented after the drag, and cancel is
  always an option"): `_end_drag()` resets all drag visuals FIRST (the
  drag line/highlight shouldn't sit around under the modal picker - the
  drag gesture itself is complete the moment the mouse releases,
  choosing/firing is a separate follow-up step), then `await`s the new
  `_offer_actions(hero_name, entry)`, which re-resolves the FULL candidate
  list via `MissionRuntime.available_actions(entry)` (re-resolved rather
  than trusting `_interactable_at()`'s last hover check, in case
  conditions changed between hover and release) and presents every one of
  them as a choice via `dialog.ask_choice()` (`PlayerDialog.gd`'s new
  primitive - a real `dialog: PlayerDialog` export now, wired to `%Dialog`
  in `MissionPlayer.tscn` alongside the existing `layered_map` one,
  `mission_runtime` stays a plain post-construction `var` since it has no
  scene node to NodePath to) - Cancel (`-1`) is always included alongside
  them, picking it (or a zero-candidate entry, which
  `_interactable_at()` already excludes from being a valid drop target)
  does nothing. Firing then works exactly as before -
  `await mission_runtime.fire_prop_action(action, hero_name)` (`await` new
  2026-09-14, once `Effect.Type.RUN_TEST` made this a genuine coroutine -
  see **Story layer**'s "Test" entry; `hero_name` threaded through the
  same day so a RUN_TEST effect anywhere downstream can address the acting
  player by name in its dialog prompt) - `mission_runtime`
  is a plain `var` assigned by `MissionPlayer._ready()` right after
  constructing its `MissionRuntime`, same "runtime-constructed object, no
  Inspector slot to `@export` through" pattern `PropertiesDialog`'s own
  cross-references use). **Can end the game live** (2026-09-12, once
  `MissionObjective` became a DAG re-checked on every event, not just
  checkpoints - see **Story layer**): if `fire_prop_action()` returns a
  non-null `MissionObjective`, emits this script's own `signal
  game_over_requested(objective)`, which `MissionPlayer._ready()` connects
  to `_on_game_over_requested()` - a genuine signal here, safe unlike
  `MissionPlayer._advance_to()`'s deliberate avoidance of one, since
  nothing below continues an internal loop after `_offer_actions()` that
  would need to wait on the connected handler finishing. Also emits a second,
  unconditional `signal objectives_progressed` (new 2026-09-14) right
  after every `fire_prop_action()` call regardless of outcome -
  `MissionPlayer._refresh_objective_label()` listens (see that script's
  own entry above) since a DAG group can be replaced by its children
  (changing which objective is "active") without that resolving all the
  way to a leaf, which `game_over_requested` alone wouldn't cover.
  Deliberately skips
  Godot's built-in Control drag-and-drop
  (`_get_drag_data`/`_drop_data`) - the drop target is a 3D world position
  found by raycasting, not another Control, so manual mouse tracking (a
  global `_input()` once a drag starts, not just `gui_input`) is simpler
  than fighting that system to reach underneath it. Hit-testing reuses
  `CreatorController.erase_at_cursor()`'s real physics-raycast-against-
  GridMap-collision technique (not the flat-plane approximation
  `_update_hover()` uses for painting, which assumes a fixed editing level -
  irrelevant here) plus the already-existing `MissionData.get_interactable_at()`.
  The game's own rule ("only interact with what you're physically adjacent
  to") isn't enforced - that needs real player-position tracking, which
  doesn't exist. **Unverified in-editor.**
- **`MonsterDisplay.gd`** (new 2026-09-15, `%MonsterDisplay` in
  `MissionPlayer.tscn`) — a **temporary visual mockup**, not a real feature
  yet: the first step toward "combat" (see Open items) is deciding what it
  should even look like to switch the Player into a monster-facing view
  while keeping every persistent UI element exactly as it is. Confirmed
  feasible cheaply because `MissionPlayer.tscn`'s `CanvasLayer` (holding
  `InteractionDock`/`Dialog`/labels/buttons) was ALREADY a sibling of the 3D
  world content (`LayeredMap`/`Camera3D`/`DirectionalLight3D`), not nested
  inside it — it renders independently on top regardless of what's in the
  3D scene, so swapping "the scene" needed zero UI changes. `MonsterDisplay`
  is a second, parallel Node3D sibling (`visible = false` by default),
  building its own `camera: FreeLookCamera` (own `var`, not a scene node -
  same right-click-drag/WASD navigation the world view already uses,
  **changed 2026-09-16 from a fixed static-angle `Camera3D`** - "it's hard
  to tell what's wrong" with a mesh's orientation/scale from one locked
  angle, fair - `camera.jump_to(center, 8.0)` for the initial framing, NOT
  a manual `position`/`look_at()`, specifically because `jump_to()` also
  updates `FreeLookCamera`'s own internal `_yaw`/`_pitch` - skip that and
  the first right-click-drag computes rotation from stale zeros and snaps
  back, same gotcha that method's own doc already warns about) and a grid
  of 4 "stands" (`REAL_MONSTERS` below) in `_ready()` (own "build dynamic
  content in code" convention this project already uses everywhere) - each
  stand is a flat dark box (a plastic-miniature-base stand-in) with a
  figure on top. Reuses the scene's existing `DirectionalLight3D` (not
  position-dependent, already lights this grid the same as `LayeredMap`) -
  no dedicated light needed. The monster camera's own `_input()`/
  `_unhandled_input()` are explicitly disabled right after creation (a
  node's input processing defaults ON regardless of visibility - without
  this, dragging in the WORLD view before "M" is ever pressed would
  silently rotate this hidden camera too, so it'd already be facing
  somewhere unexpected the first time it's actually shown).
  `MissionPlayer._set_monster_display_visible(shown)` is the actual
  swap: toggles `.visible` on `monster_display`/`layered_map` (mutually
  exclusive), which `Camera3D` is `current`, AND (since both views now use
  `FreeLookCamera`) `set_process_input()`/`set_process_unhandled_input()`
  on BOTH cameras - whichever one isn't currently shown gets its input
  paused (a `FreeLookCamera`'s `_input()` fires unconditionally regardless
  of visibility, per this doc's own Hard-won lessons entry - no point
  letting an off-screen one react to input, and per the note above,
  actively harmful not to). Wired to a **TEMPORARY "M" key**
  in `MissionPlayer._unhandled_input()` purely so this mockup can actually
  be seen in a running Player - there's no real combat trigger to switch
  views on its own yet, remove/replace once one exists. Nothing about
  interaction (dragging a hero portrait onto a monster) is wired up yet -
  **Reworked 2026-09-19: the M view now shows only the LIVE monsters**
  (`refresh_monsters(MissionRuntime.monsters)`, one stand each in a grid,
  camera re-framed on every rebuild; the old all-types roster test grid
  and its per-index test chip colours are gone - the notch marker is the
  monster's real chip colour, and `standalone` holders (the spawn-placement
  step) only draw a marker when given a chip colour). Empty until something
  spawns. this is visuals only, see Open items for what's still ahead.
  **Real-asset proof of concept, 2026-09-16, extended from 1 -> 4 -> all 18
  monster types the same day** (1 to confirm the approach, 4 to compare
  orientation fixes across different meshes, then all 18 once
  `import_monster_meshes.py` made re-running the whole pipeline cheap - see
  **Mesh conversion** below): every stand now uses an actual extracted mesh
  + texture instead of a cube - `REAL_MONSTERS` (a const Array of
  `{name, folder, extra_rotation_degrees, pitch_correction_degrees}` dicts,
  now one entry per monster type found under `assets/d3/enemies/` -
  bandit/berserker/blood sister/centurion/doomcaller/dragon/fae/golem/
  harbinger/legionnaire/mercenary/reanimate/salamander/specter/vampire/
  wight/wolf/zealot) replaces the old single-monster constants,
  `_build_real_figure()` is now the ONLY path every stand goes through
  (branching on array index is gone), falling back to
  `_build_placeholder_figure()` (the unchanged cube-building code, just
  factored out under that name) if a monster's `.tres` is missing. `GRID_COLUMNS`
  bumped `2 -> 5` (18 monsters at 5 wide -> 4 rows, roughly square) and the
  camera's initial framing distance now scales with the grid's own
  diagonal instead of a flat `8.0` (sized for the original 2x2 grid, would
  have left most of an 18-monster grid out of frame). This array is now
  the SINGLE SOURCE OF TRUTH for which monsters get extracted/converted at
  all, not just which ones the grid shows - `import_monster_meshes.py`
  (see **Mesh conversion** below and `tools/asset_import/README.md`) reads
  it directly, so adding a monster here is the only step needed before
  re-running that tool to fetch it. Sourced from each monster's own
  `assets/d3/enemies/<folder>/prefabs/"<folder> plastic pool.prefab"` (the
  3D-miniature-style mesh - each monster has this plus a flat/card-style
  alternative, see **Official asset overrides** below) - `.obj`/`.png`
  pairs land in `user://monster_assets/<folder>/` (never committed, same
  as every other official asset) via the automated tool now, not by hand.
  Auto-scales every mesh via its own `Mesh.get_aabb()` to
  `TARGET_FIGURE_HEIGHT` (replacing an earlier single hand-picked scale
  constant that made Centurion look oddly large next to a placeholder cube
  - "the centaur is a bit different as it is bigger", confirmed real, not
  imagined: nothing guarantees different monsters' source meshes share a
  consistent scale) and lifts each by its own AABB's lowest point (not a
  flat guess) so feet sit AT the base's top surface rather than floating/
  sinking. `extra_rotation_degrees` (Y-axis yaw) defaults to 0 for every
  monster now - see **Mesh conversion: Godot's own native importer, not a
  hand-rolled parser** below for why an earlier version of this field
  carried four DIFFERENT test values instead; the field itself stays, as
  a genuine per-monster authoring knob (a specific model's own sculpted
  facing direction) rather than something this rework needed to remove.
  `_build_real_figure()` loads via a plain
  `ResourceLoader.load("user://monster_assets/<folder>/mesh.tres")` - see
  that section below for how the `.tres` gets there and why.
  **`pitch_correction_degrees` (X-axis, new 2026-09-16, a SEPARATE bug from
  everything in the "Mesh conversion" section below)**: after the native-
  import rework fixed orientation/shading in general, the user reported 3
  of 4 monsters "tipped over to the front (lying on their belly)," only
  Zealot standing correctly. Diagnosed from data, not guessed - a headless
  `Mesh.get_aabb()` dump of all 4 converted meshes showed Zealot's height
  genuinely running along local Y (its largest dimension, as expected),
  while Centurion/Doomcaller/Fae all have Y as their SMALLEST dimension
  and Z as their largest - i.e. those three are lying face-down, with
  their "height" baked along local Z instead of Y. **Not a coordinate-
  system/handedness bug** (that class of bug was already ruled out and
  fixed - see **Mesh conversion** below) - a per-monster AUTHORING
  inconsistency in the original game's own Unity assets (each monster
  prefab apparently bakes a different rest-pose rotation into its mesh
  data), same category as this project's own pillar-mesh pivot quirk (see
  `FootprintRegistry`'s calibration note under **Hard-won lessons**), just
  a different axis and a different asset source. Fixed via
  `figure.rotation_degrees.x = pitch_correction_degrees` (-90 for the
  three affected monsters, 0 for Zealot - `Rx(-90)` maps local Z into
  world Y, verified by hand against Godot's own rotation-matrix
  convention). Since `Mesh.get_aabb()` reports LOCAL-space bounds,
  unaffected by whatever rotation the `MeshInstance3D` node gets
  afterward, `_build_real_figure()`'s scale/lift math now reads
  `aabb.size.z`/`aabb.position.z` instead of `.y` whenever a monster's
  `pitch_correction_degrees` is non-zero - using `.y` there would keep
  computing a scale factor from the wrong (tiny, "depth while lying down")
  axis even after the rotation fix. **Confirmed working in-editor** ("the
  flipping seemed to have helped") - the data-derived -90 sign was right,
  no monster came out upside-down.

  **Horizontal centering (new 2026-09-16, same day, a separate follow-up
  bug report - "model 2 is off center")**: fixing the pitch didn't fix
  centering - a mesh whose own local origin isn't centered under its
  geometry (on the two HORIZONTAL axes) sits visibly off to one side of
  its stand, independent of the pitch/height fix above. `_build_real_figure()`
  now computes a `pivot_local: Vector3` - the local-space point that
  should map onto the stand's own origin: the AABB's CENTER on the two
  horizontal axes, but its MIN on the height axis (exactly `height_min`
  from above - swap which local axis counts as "up" under
  `pitch_correction`, never swap min-vs-center). Rather than hand-deriving
  a separate rotated-offset formula per case (the same trap that burned
  time throughout the "Mesh conversion" saga below), this reads
  `figure.basis` AFTER `.scale`/`.rotation_degrees` are both set on the
  `MeshInstance3D` and multiplies `pivot_local` through it directly -
  confirmed via a throwaway headless check (`Node3D.basis`, read after
  setting scale then rotation_degrees, correctly composes both: a scale-2x
  + `Rx(-90°)` node's `basis * Vector3(1,3,5)` produced the hand-computed
  expected `(2, 10, -6)` exactly) that this correctly captures rotation
  AND scale with no separate axis-swap logic to get wrong. Final position:
  `origin + Vector3(0, BASE_SIZE.y, 0) - figure.basis * pivot_local`. Also
  sanity-checked numerically against all 4 real converted meshes before
  landing (small, finite offsets, Y positions all near `BASE_SIZE.y` as
  expected - no NaN/blown-up values).

  **Extended to all 18 monsters, same day, once `import_monster_meshes.py`
  existed** (see **Mesh conversion** below) - re-running the pitch
  diagnosis by hand for 14 more monsters one at a time wasn't going to
  scale, so it was generalized into a `ratio = size.y / max(size.x, size.z)`
  classifier instead of eyeballing each dump: `ratio < 0.85` -> `-90`,
  otherwise `0` - the threshold sat well clear of every case already
  confirmed correct in-editor on either side (Zealot 1.84; Centurion/
  Doomcaller/Fae 0.73/0.60/0.49).

  **The ratio heuristic turned out to be insufficient on its own, confirmed
  2026-09-17**: Legionnaire (ratio 0.867), Salamander (1.159), and Vampire
  (1.085) all scored "OK" - comfortably above the 0.85 cutoff, in
  Salamander/Vampire's case not even close - yet were STILL lying
  face-down in-editor. A large-enough horizontal bounding box doesn't
  guarantee Y is genuinely the mesh's own height axis - it can just mean
  the mesh is ALSO wide/deep as well as mis-oriented, which a single
  Y-vs-max(X,Z) ratio can't distinguish from "correctly tall." All three
  fixed to `-90` once the user reported them directly.

  **Wolf went through THREE values before landing on the right one** -
  worth recording in full, it's a clean example of narrowing in on a fix
  with real data instead of guessing again each time. First tried `-90`
  (the ratio heuristic's own guess, since Wolf's ratio of 0.675 fell well
  under the 0.85 cutoff) - reported as still wrong. Second tried `+90`
  ("needs the same rotation as Vampire/Salamander/Legionnaire but in the
  other way around") - this uncovered a REAL, separate bug in
  `_build_real_figure()` along the way: `height_min` (which local-Z
  extreme counts as "feet") was computed as `aabb.position.z`
  unconditionally whenever `pitch_correction != 0.0`, which only happens
  to be correct for `-90`. `Rx(-90)` maps `world_y = +local_z` (so the
  local Z MINIMUM is the lowest point), but `Rx(+90)` maps
  `world_y = -local_z` (NEGATED - the local Z MAXIMUM becomes the lowest
  point instead) - caught by hand-deriving the rotation matrix again
  rather than assuming the existing `-90`-only logic would generalize,
  fixed by branching on the SIGN of `pitch_correction`, not just whether
  it's zero (this fix stays in the code even though nothing currently
  uses `+90` - it's correctness insurance for the next monster that
  does). **But `+90` was STILL wrong** - the user's next report gave an
  exact, unambiguous symptom instead of just "still broken": "bottom part
  pointing to -Z axis" (with the coordinate convention stated explicitly:
  X=left/right, Y=up/down, Z=toward viewer). That's precise enough to
  back-derive the actual fix BY HAND instead of guessing a third
  direction: `Rx(90) * D_raw ≈ (0,0,-1)` (the reported symptom) only
  holds if the RAW, uncorrected mesh's own local "down" is already
  `≈(0,-1,0)` - meaning Wolf was CORRECTLY ORIENTED FROM THE START, and
  `0` (no pitch correction at all) is the only value that doesn't rotate
  an already-right mesh into a wrong one - confirmed by direct
  computation (`Rx(0) * (0,-1,0) = (0,-1,0)`, exactly straight down), not
  just inferred. Final value: `0.0`. Exactly the "elongated quadruped body
  naturally longer than tall even when standing correctly" case flagged
  as low-confidence in the very first diagnosis pass - the ratio
  heuristic wasn't just less reliable for that shape, here it was
  actively wrong, and the fix was to trust a precise report over the
  heuristic entirely rather than split the difference.

  **Dragon was dropped from the roster entirely** ("not a model we need")
  - one line removed from `REAL_MONSTERS`, its now-unused `user://`
  assets deleted too. **Every value currently in `REAL_MONSTERS` is either
  visually confirmed, or was never flagged as wrong** - the borderline/
  low-confidence framing from the first pass is gone now that real
  feedback landed; nothing is a live open question anymore except
  whatever the user hasn't actually looked at yet.

  **Scaling reworked 2026-09-17, the last request in this whole saga**
  ("all these monsters are more or less the same size in real live, but
  they are not scaled like that, can you fix that?"). Every prior fix
  scaled a mesh so its HEIGHT (Y, or the orientation-corrected equivalent)
  matched a fixed target - mathematically guarantees identical HEIGHTS,
  but leaves WIDTH/DEPTH completely unconstrained. Confirmed as the actual
  root cause via direct computation, not guessed: with height-only
  scaling, Wolf (a naturally wide/long quadruped) and Vampire (a slender
  humanoid) land on the exact same forced height by construction, yet
  Wolf's rendered width (0.945) and depth (1.483) came out meaningfully
  bigger than Vampire's (0.648/1.084) - same height, genuinely different
  overall bulk, exactly matching "the wolf is just a lot bigger than the
  vampire." Fixed by switching to the mesh's OVERALL BOUNDING-BOX DIAGONAL
  (`aabb.size.length()`, `sqrt(x²+y²+z²)`) as the scale reference instead
  of a single axis - rotation-invariant (doesn't care which local axis
  `pitch_correction` maps to "up", so unlike `height_min`'s positioning
  math, no per-branch axis selection needed here) and captures TRUE
  overall size regardless of whether a creature is naturally tall-thin or
  short-wide, rather than forcing every body type into an identical
  silhouette height while bulk drifts freely. `TARGET_FIGURE_HEIGHT`
  (a `const`, `FIGURE_SIZE.y`) is now `target_figure_diagonal` (a plain
  `var`, computed once in `_ready()` as `FIGURE_SIZE.length()`) - **not
  left as a `const`**, confirmed via a real parse error
  ("Assigned value... isn't a constant expression") that `Vector3.length()`
  isn't constant-foldable in GDScript, unlike the plain `.y` access it
  replaced.

  **`size_units` (new the same day)**: mid-fix, the user supplied the
  actual calibration fact needed to get the multiplier right, not just
  the axis: "centaur is actually 2 times as big, so all monsters occupy
  one game unit, centurion is 4 units square" - Centurion is a REAL,
  intentional exception to "same size" in the game's own rules (2x linear
  scale, a 2x2 = 4-square footprint), not mesh-scale noise to normalize
  away like everything else in this saga turned out to be. Added as a new
  `"size_units"` field on each `REAL_MONSTERS` entry (`1.0` default, `2.0`
  for Centurion only) multiplying directly into the target diagonal -
  everyone else stays exactly matched to each other, Centurion alone
  renders at 2x. Verified numerically before landing: every `size_units:
  1.0` monster (all 16 others, Wolf and Vampire included) renders at the
  identical diagonal (`1.3115`), Centurion at exactly double (`2.6230`) -
  not just no-NaN, the actual intended equalization confirmed directly.
  Also threaded through the placeholder cube (`_build_placeholder_figure()`
  now takes a `size_units` param, scales `FIGURE_SIZE` by it) and the
  floating name label's vertical offset (a rough `FIGURE_SIZE.y * size_units`
  approximation, not exact geometry - reasonable given labels are a minor
  detail, but worth revisiting if a real design pass ever reaches this
  view).

  **Follow-up report, same day - "the centurion is not centered anymore"**:
  worth recording since the actual math was NOT the bug, and re-verifying
  that (rather than assuming the report meant a math error) is what found
  the real cause. Direct computation of every AABB corner's world position
  confirmed Centurion's mesh IS exactly centered on its stand's origin
  (world X/Z center = `(0, -0)`, corner-to-corner) - the centering formula
  itself was untouched by the scaling rework and stayed correct. The real
  issue: `BASE_SIZE` (the stand/plinth) was deliberately left NOT scaling
  with `size_units` when this section was first written (see the
  now-superseded note this replaces) - a `size_units=2.0` figure standing
  on a still-1-unit-sized base visibly dwarfs/overflows a base far too
  small to contain it, which reads as "off center" to the eye even though
  it never was mathematically. Fixed by scaling the base's FOOTPRINT
  (X/Z) by `size_units` too in `_build_stand()` (thickness/Y stays
  constant - only the game's own real "bigger monster, bigger footprint"
  concept should scale, not how tall the plinth itself is). Re-verified
  the grid-overlap risk this was originally deferred to avoid - a plain
  Python re-implementation of the AABB overlap test confirmed NO pair of
  stands overlaps anywhere in the current 17-monster/5-column grid (a
  0.2-unit clearance on each side of Centurion specifically, its one
  `size_units != 1` case) - not just assumed safe, actually checked
  against every pair.

## Base-disc color-tab gap detection

New 2026-09-17, a genuinely different kind of feature from every fix
above - not correcting a bug, but pulling a new piece of information
(where the physical color-tab plastic piece slots into a monster's base)
purely out of raw mesh geometry that was never explicitly labeled as such.
Requested for a future combat feature (each monster miniature's real base
has a small notch where a colored plastic piece clips in, to mark which
player/color it belongs to) - the question asked first was just "can we
detect this at all," answered with a feasibility check before any code
was written into the actual project.

**The feasibility check** (`models/original/_check_floor_gap.gd`, a
throwaway script, deleted once answered - same one-off-script convention
as every other diagnostic this session): extract a mesh's REAL vertex
positions (not just `Mesh.get_aabb()` this time -
`mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]`), rotate them by the same
`pitch_correction`/`extra_rotation_degrees` the real figure gets, filter
to whichever vertices sit within 2% of the rotated floor height, then look
at their angular distribution around the XZ centroid. Tested on three
different meshes covering both rotation cases (Centurion pitched, Zealot
upright) and found a striking, consistent, non-coincidental result: the
single largest angular span with NO floor vertices in it landed at
essentially the same angle (Centurion 88°, Zealot 91°, Fae 89°, all from
the local +X axis) despite being completely unrelated geometry - visually
confirmed correct by the user ("indeed the indicator sits in the front to
it checks out") against a generated diagram (3-panel top-down scatter,
built from the exact same computed numbers rather than hand-transcribed,
and visually verified in the browser tool before being shown, per this
project's own "verify before delivering" habit).

**`scripts/BaseGapDetector.gd`** (new, `class_name BaseGapDetector extends
RefCounted`, never instantiated - a static-method utility, same pattern as
`FootprintRegistry`'s math helpers) turns that feasibility check into a
real, reusable detector: `detect_gap_quad(mesh, basis) -> Dictionary`.
Goes one step further than the original diagnostic - rather than just
reporting the gap's angular RANGE, it finds the actual GEOMETRY that
covers it:
1. Same floor-vertex/angle analysis as the feasibility check, but this
   time keeping track of actual vertex INDICES, not just positions -
   confirmed the converted meshes ARE indexed (`ARRAY_INDEX` non-null,
   e.g. Centurion: 6637 vertices / 10974 triangles), not assumed.
2. Identifies the two floor-level vertices immediately bordering the
   detected gap (`outer_a`/`outer_b` in the returned Dictionary).
3. Builds a full triangle-adjacency map from the index buffer (which
   vertex indices share a triangle edge with which others), then for each
   outer vertex, walks its neighbors to find whichever one sits a little
   bit HIGHER once rotated (smallest y above the floor cutoff, i.e. the
   very next point up the notch's back wall - not some unrelated point
   further up the figure's own body) - these become `inner_a`/`inner_b`.
   Searches EVERY vertex index at that same position, not just one - these
   meshes have duplicate vertices at hard-edge normal seams (confirmed via
   the earlier saga's own raw-data dumps), and the "real" wall-neighbor
   connection could live on any one of them.
4. Returns all 4 corners in the mesh's own UNTOUCHED LOCAL SPACE (not
   rotated/scaled) - deliberately, so a caller can just parent a new node
   built from these points directly onto the SAME `MeshInstance3D` the
   real figure already uses and inherit its whole transform chain for
   free, no separate position/rotation/scale bookkeeping needed.
   Returns an empty Dictionary (never throws) if there aren't enough floor
   vertices to trace a ring, or a boundary vertex has no higher neighbor -
   same "return empty, let the caller skip gracefully" convention as a
   missing mesh file elsewhere in this script.

Verified against real data at each step, not just written and trusted:
the outer-to-inner distance came out small and near-IDENTICAL on both
sides of the gap for all three test monsters (e.g. Zealot: 0.049449 vs
0.049432, a coincidence-defying match) - exactly what a real symmetric
notch should produce. Then run across the FULL 17-monster roster
end-to-end (mesh load -> detect -> build the actual `SurfaceTool` quad
mesh, the same steps `MonsterDisplay._build_gap_marker()` performs) - 17/17
produced a valid marker with no crashes.

**Two follow-on ideas were tried the same day and BOTH reverted** - worth
recording why, since the lesson (don't trust numeric "sanity" metrics over
actual user-visible results) is more durable than either attempt itself:
1. The user pointed out the base is actually an ANNULUS (hollow - an
   outer rim wall + a separate inner platform), and that the simplest
   "wall vertex" search (1-hop, smallest-y-above-floor) sometimes jumps
   straight across the hollow gap to an inner-circle vertex instead of
   climbing the outer wall - a real, correctly-diagnosed bug. The FIX
   (radius-awareness, a widened height search, then a hop-limited BFS
   after a first pass wandered sideways around the ring) was verified at
   each step by numeric metrics (outer-to-inner distance, left/right
   symmetry) that all looked like genuine improvements - but direct
   follow-up feedback on the actual RENDERED result was still negative
   ("it got a lot worse, are the vertices you use even connected to each
   other? the height tolerance is to high and we dont use the outer
   circle for many"). The numbers this session was using to "verify" each
   version did NOT reliably predict what looked right on screen.
2. Reframed the problem to avoid per-mesh detection entirely: since the
   physical notch is the SAME real-world shape on every monster's base
   ("the plastic notch is the same on all models"), one monster's result
   (Wight's, picked as "looks best") was hardcoded and reused everywhere,
   converted into an offset from each stand's own known feet-position via
   the same scale/rotation/pivot-centering transform
   `_build_real_figure()` uses. Verified to produce byte-identical marker
   geometry across every `size_units == 1.0` monster (the correct,
   intended behavior for a real standardized part) - but STILL judged
   wrong once rendered ("its not a good approach").

**Reverted back to the ORIGINAL, simplest per-mesh search** (1-hop,
smallest-y-above-floor - `BaseGapDetector._find_wall_neighbor()`, and
`MonsterDisplay._build_gap_marker(figure, mesh, index)` parented to
`figure` again, called from `_build_real_figure()`), confirmed by the user
to be the best-looking of everything tried so far, byte-identical to the
version that first produced the "indeed the indicator sits in the front to
it checks out" confirmation. The annulus limitation is real and still
unfixed - logged as an explicit open TODO (see Open Items list) rather
than another blind guess. Both reverted approaches' full reasoning stays
in git history / this file's own edit history if a future attempt wants
the detail; `BaseGapDetector.gd`'s own class doc carries a condensed
version of the same story inline. The likely correct direction for a REAL
fix, per the user's own framing ("the other is probably the correct way
forward"): probably something closer to walking DOWN from a known-good
inner-platform or upper reference point rather than climbing UP from the
floor and guessing when to stop before crossing the hollow gap -
deliberately not attempted now.

**`FLOOR_TOLERANCE_PCT` tightened 0.02 -> 0.005, same day, a follow-up
report on the reverted version above** ("the vertices are really close to
the floor, they are fine for most but the reanimate is not ok, the vertex
bottom right is not close enough to the floor there is one underneath").
Confirmed by direct data dump, not guessed: Reanimate's genuine floor ring
sits entirely under ~0.22% of the mesh's total height, but the loose 2%
tolerance also let in a handful of unrelated vertices elsewhere on the
mesh (a robe/leg point that happens to sit low, not part of the base disc
at all) as high as 1.4-2.0% - and one of those false floor vertices
happened to sit right at the angle where the real gap boundary should have
been, so the gap search picked IT instead of the genuinely floor-level
vertex sitting immediately next to it (confirmed by proximity: a real
floor vertex only 0.010 units away, at 0.15% instead of 1.49%). Tightening
to 0.005 (0.5%) excludes every false vertex found on Reanimate while
keeping a wide margin above its highest genuine floor vertex (0.22%) -
verified safe across the WHOLE roster before landing, not just Reanimate:
every monster still has 37+ genuine floor vertices at this tolerance (the
function only needs 5), and `detect_gap_quad()` re-run end-to-end still
produces a valid quad for all 17, with Zealot's own result byte-identical
to its previously-confirmed-good value (unaffected, as expected - the
user's own report was specifically that this tolerance was fine "for
most"). This is a narrower, more targeted fix than the two reverted
annulus-fix attempts above - it only changes WHICH vertices count as
"floor" at all, not how the wall-neighbor search walks from them, so it
doesn't reintroduce the earlier rejected approach. At the time this
tightening landed, the annulus limitation itself (Open Items #16, now
resolved differently - see below) was still real and unfixed by this
alone - it only removed one source of bad floor-vertex candidates, it
didn't add the radius-awareness needed to stop the wall-neighbor search
from ever crossing the hollow gap in the first place.

**The wall-neighbor SEARCH itself was replaced entirely, same day, closing
out Open Items #16 for real** ("make a polygon from them by creating two
new vertices slightly above them... use the same x, z coordinate just make
a small bump in Y"). Rather than another attempt at fixing the search (the
two prior attempts both made things worse despite passing their own
verification, per the saga above), `BaseGapDetector.detect_gap_quad()` now
SYNTHESIZES `inner_a`/`inner_b` directly from `outer_a`/`outer_b` - same
local X/Z, Y bumped up by a new `GAP_WALL_HEIGHT_PCT` constant (0.03,
3% of the mesh's own total height, so it scales consistently across
monsters of very different raw mesh scale - same reasoning as
`FLOOR_TOLERANCE_PCT`). This sidesteps the annulus bug at the root rather
than working around it: since the inner corners are never found by walking
the mesh's own triangle adjacency, there's no longer anything for the
search to accidentally jump across - the old adjacency-map/duplicate-
vertex-matching machinery (`_add_adjacency()`/`_find_wall_neighbor()`/
`DUPLICATE_EPSILON`) was deleted outright, not just bypassed. `detect_gap_quad()`
gained an optional `wall_height_pct` parameter (defaulting to the constant)
specifically so a height can be tried without editing the file - this is
explicitly a VISUAL tuning knob, not something derived from mesh geometry,
since the physical color-tab notch's real depth isn't recoverable from
these meshes at all (the notch is empty space, not modeled geometry).
Before picking 3% as the shipped default, a quick radial "unrolled ring"
scatter (angle vs. height%, same generated-diagram-then-eyeball-it habit
as the original feasibility check) was built for 4 representative monsters
(Reanimate/Zealot/Centurion/Wight) to check for a natural rim-height
signal - it showed a distinct dense edge-loop band around 5-9% on most of
them, but that's very likely the base disc's own decorative rim/lip
(consistent across the whole ring, not specific to the notch), not the
notch depth itself - so it wasn't used to size the bump, and 3% was kept
as a modest, easily-adjustable starting point instead. Verified the
implementation itself is sound before landing: re-ran the full 17-monster
roster at three candidate heights (1%/3%/5%) and confirmed every stand
produces a correctly-lifted quad (positive height in rotated space, no
NaN/empty results) at all three - the actual height is now purely a "does
it look right in the Player" question for the user to answer, not
something this environment can verify further on its own.

**Two more follow-ups, same day, from actual visual review in the Player**
("i would say double it, can we make it a a mesh by extruding it backward
a bit?"):
1. `GAP_WALL_HEIGHT_PCT` doubled from 0.03 to 0.06 - the first picked
   value read too short once actually seen rendered, exactly the "adjust
   the knob after looking at it" workflow this constant (and its optional
   `wall_height_pct` override) was built for.
2. `MonsterDisplay._build_gap_marker()` no longer builds a flat
   zero-thickness 2-triangle quad - it extrudes the same 4 corners into a
   genuine 6-face box (front + back + 4 side walls, via a new
   `_add_quad_face()` helper that gives each face its own flat-shaded
   normal). The extrude direction is the panel's own computed face normal
   (from the front triangle's winding) - `BaseGapDetector` never promised
   a specific outward/inward winding (see its own doc), so this doesn't
   assume one either, it only needs SOME consistent direction to push a
   back copy of the quad into, and the panel's own normal is the natural
   choice. Depth is `GAP_MARKER_DEPTH_RATIO` (0.5) of the panel's OWN
   height (outer-to-inner distance), not a fixed world-space number - same
   "scale proportionally per-monster, not a flat constant" reasoning as
   `GAP_WALL_HEIGHT_PCT`. Verified across the full 17-monster roster before
   landing: every stand's marker mesh comes out with exactly 36 vertices
   (6 faces x 6 verts, unshared so each face keeps its own flat normal),
   no NaN vertices, and no degenerate (near-zero-length) face normals -
   confirms the extrusion math holds up across meshes of very different
   scale/orientation, not just the specific monster that prompted the
   request. `CULL_DISABLED` is kept on the material even though a real
   enclosed box no longer strictly needs it - cheap insurance against a
   degenerate/inverted face on some future mesh's geometry, not load-
   bearing the way it was for the old flat quad.

**Two more direct-review adjustments, same day** ("extrude in the other
direction, double the extrusion size"): `_build_gap_marker()`'s
`back_offset` flipped from `-normal` to `+normal` (the extrude direction
was never derived from which way is physically "into" the model -
`BaseGapDetector` doesn't promise a specific winding, see its own doc - so
there was never a "correct" sign to begin with, only whichever one reads
right once rendered), and `GAP_MARKER_DEPTH_RATIO` doubled from 0.5 to
1.0. Re-verified across a spot-check of 5 monsters (Bandit/Reanimate/
Wolf/Zealot/Centurion, covering both pitch-correction cases and a range of
mesh scales) that the extrusion still produces a sane 36-vertex box with
no NaN/degenerate normals after both changes - the box's topology doesn't
care which side `back_offset` points toward, `_add_quad_face()` computes
each face's outward normal fresh from its own actual vertex positions
either way.

**Wall height switched from a per-mesh percentage to one shared world-space
value, same day** ("ok the doomcaller height is fine, make that the height
for all"). Every earlier version of the wall height (`GAP_WALL_HEIGHT_PCT`,
0.03 then 0.06) was a fraction of EACH mesh's OWN raw height - correct in
the abstract (it scales with the mesh), but once several monsters were
compared side-by-side in the Player, a fixed percentage read inconsistently
because monsters aren't all proportioned the same way (Doomcaller's
6%-based result looked right; nothing established that every OTHER
monster's own 6% would look equally right for its own body shape).
Resolved by picking ONE monster's already-good-looking result (Doomcaller)
and making its actual GAME-SPACE height the shared target for everyone,
rather than trying to find a percentage that works for every body type at
once:
- `BaseGapDetector.detect_gap_quad()`'s third parameter changed from
  `wall_height_pct` (a fraction of THIS mesh's height, with a default) to
  `wall_height_local` (an absolute LOCAL-space length, no default - always
  supplied by the caller now). The function itself doesn't compute a
  percentage of anything anymore; it just bumps by exactly the length it's
  given. **A real latent bug was found and fixed in the same edit**: the
  local "up" direction (`basis.inverse() * Vector3.UP`) was never actually
  a unit vector when `basis` carries a uniform scale (every real caller
  passes `figure.basis`, which does) - the OLD code's correctness relied on
  that non-unit length canceling out algebraically against the
  percentage-of-(scaled)-height multiplication it was paired with. Once the
  height term was replaced by a caller-supplied absolute value, that
  cancellation no longer applied, which would have silently produced a bump
  roughly `1/scale_factor` too small. Caught by working through the algebra
  by hand rather than assuming the old formula would generalize (the same
  "verify, don't assume" discipline this project's other rotation-math fixes
  already follow) - fixed by explicitly `.normalized()`-ing the up vector,
  which removes any dependency on whatever scale happens to be baked into
  `basis`.
- `MonsterDisplay.GAP_WALL_HEIGHT_WORLD` (0.05357) is the new shared
  target, in game/world space - calculated once directly from Doomcaller's
  PREVIOUS 6%-based result (raw mesh height x 0.06 x Doomcaller's own
  scale_factor), not eyeballed. `_build_gap_marker()` now takes
  `scale_factor` as a parameter (the same value `_build_real_figure()`
  already computed for that monster) and converts the shared world target
  back into this specific mesh's own local units via
  `GAP_WALL_HEIGHT_WORLD / scale_factor` before calling
  `detect_gap_quad()`.
- Verified end-to-end across the full 17-monster roster before landing,
  not just Doomcaller: every monster's marker - regardless of raw mesh
  scale (`scale_factor` ranged from 0.37 to 59.7 across the roster) or
  `size_units` (Centurion's footprint is 2x everyone else's, unrelated to
  this) - renders the EXACT SAME world-space wall height, 0.053570, bit
  for bit. This is a stronger, more direct guarantee than the percentage
  approach ever gave: instead of hoping proportional scaling produces
  similar-looking results, every monster now provably gets the identical
  physical marker size.

**`FLOOR_TOLERANCE_PCT` tightened a second time, same day, 0.005 -> 0.002**
("the lower vertices of wight are not correct, can we check"). Investigated
rather than guessed: a per-vertex dump of Wight's floor ring showed its two
gap-boundary vertices sitting at 0.25-0.28% of the mesh's own height, while
every OTHER vertex in the ring sat under 0.02% - the exact same class of
bug already fixed for Reanimate, just smaller in magnitude, small enough
to have snuck past the 0.5% tolerance the first fix landed on. Including
those two elevated vertices in the ring narrowed the detected notch to
67.7 degrees instead of a much more plausible ~81 degrees once excluded (a
gap consistent with the ~62-83 degree range every other monster in the
roster already shows at this tolerance).

A fancier per-mesh statistical filter was tried FIRST and rejected: instead
of one global percentage, exclude floor candidates whose height is a
robust outlier relative to that mesh's OWN ring (median + MAD - median
absolute deviation - so it adapts per-mesh rather than assuming one
fraction fits every monster). It DID fix Wight, but it also nudged several
already-good monsters' detected gap angle by a few degrees each as a side
effect with no clear connection to the actual bug (Fae ~12 degrees,
Doomcaller ~6 degrees plus a notable drop in its own floor-candidate
count, 37 -> 23) - a smaller-scale but structurally identical version of
the "looks like a real improvement, quietly breaks something you weren't
testing" pattern this project's own annulus-fix saga already burned real
time on. Given that lesson, a second, purely mechanical tightening of the
SAME already-shipped, already-understood knob was preferred over a new
mechanism with more moving parts - verified safer by actually re-running
every candidate value (0.005/0.0023/0.002/0.0015/0.001) across the full
17-monster roster before picking one: 0.002 is the tightest tolerance
where every OTHER monster's gap angle and outer_a/outer_b heights stay
stable or improve (move to an even lower, more genuinely-floor-level
percentage - e.g. Reanimate's own outer_b dropped further, from 0.2152%
to 0.0336%), while 0.0015 already destabilizes Vampire (gap jumps to 97.8
degrees, floor count collapses to 14) and 0.001 breaks it outright (empty
result, below the 5-vertex minimum). Re-verified `detect_gap_quad()`
end-to-end across all 17 monsters at the new tolerance before landing -
still 17/17 valid quads, and Zealot's own result came out byte-identical
to its previously-confirmed-good value, confirming the tightening didn't
disturb a case that was already correct.

**A second, DIFFERENT bug on Wight surfaced right after that, same day, and
the width-normalization fix it prompted was TRIED AND REVERTED** - worth
recording in full, since it's another direct instance of this section's
own recurring lesson (trust the rendered result over a numeric-looking
justification). A screenshot showed Wight's marker spanning nearly the
whole base and hanging below it. Investigated properly rather than guessed
at: a top-down scatter plot of Wight's own floor ring (built the same
"generate a diagram, actually look at it before touching code" way as the
original feasibility check) confirmed the detected gap sits at the correct
angular position (the same "front" location, ~90 degrees from local +X,
already confirmed on every other monster) and is a GENUINE absence of
floor-level vertices across that span, not a filtering bug - so tightening
`FLOOR_TOLERANCE_PCT` further wouldn't have touched it. Checking the
detected notch's WORLD-SPACE chord width across the full 17-monster roster
then turned up what looked like solid supporting evidence for a fix: 16 of
them clustered tightly between 0.259 and 0.361 world units, with Wight
alone at 0.510 - a clear singular outlier - and its own next-largest
candidate gaps were all much SMALLER than the good range (0.08-0.11)
rather than a plausible middle value, so there wasn't an obviously better
raw gap to fall back to either. Applying the same fix philosophy as
`GAP_WALL_HEIGHT_WORLD` (a single shared `GAP_WIDTH_WORLD`, the 16-monster
average, re-centering each detected gap's own midpoint/tangent onto a
fixed width) DID make every monster converge on the identical numeric
target, verified end-to-end across the roster before landing - but direct
review in the Player found it made every monster's marker look WORSE, not
just failing to fix Wight ("its still bad and all others look worse now").
**Reverted in full**: `GAP_WIDTH_WORLD` removed, `_build_gap_marker()` back
to using `detect_gap_quad()`'s own raw `outer_a`/`outer_b` directly, no
width re-centering at all. Wight's real problem is still unresolved -
whatever is actually wrong with its rendered marker isn't captured by
either "the gap position is wrong" (ruled out - confirmed correct
angularly) or "the width is inconsistent with other monsters" (ruled out
as the actual fix - looked justified numerically, wasn't once rendered).
This needs a real look at Wight's own base mesh (e.g. in Blender) or
further live inspection in the Player, not another guess from this
environment - logged as unresolved rather than patched over again.

**`BaseGapDetector.detect_gap_quad()` was rewritten from scratch by the
user, same day, replacing the whole angular-largest-gap algorithm above
with a much simpler heuristic** - not an iteration on the old approach,
a full swap: gather floor-level vertices (within a tolerance of rotated
min Y, same idea as before), then just pick whichever floor vertex has
the highest Z among `x < 0` (`outer_a`) and among `x > 0` (`outer_b`) -
no angle sorting, no gap-width search, no adjacency at all. Landed with
three real bugs, all found and fixed the same day from direct user
reports rather than guessed at:
1. **`max_z` started at `0.0` with no failure check** - for every
   monster with `pitch_correction_degrees == 0` (Berserker/Blood
   Sister/Golem/Specter/Wolf/Zealot, confirmed via direct roster-wide
   data, not assumed), the ENTIRE floor ring sits at Z <= 0 in local
   space, so the "find highest Z > 0" search found nothing on either
   side, leaving both indices at `-1` - and `positions[-1]` is a SILENT
   success in GDScript (negative array indexing resolves to the last
   element), not an error, so it returned some totally unrelated vertex
   as `outer_a`/`outer_b` instead of failing gracefully. This is what
   produced the giant, badly-placed marker report. Fixed: `max_z` starts
   at `-INF`, and `if gap_before_idx == -1 or gap_after_idx == -1: return
   {}` guards the indexing.
2. **The floor tolerance was a fixed absolute local-space number
   (`0.01`)**, but this project's monster meshes vary in raw local scale
   by ~150x (confirmed from each monster's own `scale_factor`
   calibration elsewhere in this file) - `0.01` covered anywhere from
   0.4% to 69% of a given mesh's own total height depending on which
   monster it was. Fixed: `FLOOR_TOLERANCE_PCT`, a fraction of THIS
   mesh's own height, same reasoning as the original algorithm's own
   tolerance constant.
3. **The `x</x>0` quadrant split was measured against the mesh's raw
   local origin, not the floor ring's own center** - fixing bug #1 alone
   stopped the crash but not the real problem: for the same 6
   `pitch_correction == 0` monsters, this made the search pick whichever
   floor vertex was merely LEAST far back (still Z<0), not anywhere near
   the actual notch - confirmed by direct user report after rendering
   ("i think that the ones that are fixed look bad"). Fixed by computing
   the floor ring's own centroid (`cx`/`cz`, same average-of-floor-
   vertices approach the original algorithm used for its own centroid)
   and splitting/comparing against THAT instead of raw `(0,0)`.
   **Verified this actually lands in the right place, not just "doesn't
   crash"**: Zealot's `outer_a`/`outer_b` came out BYTE-IDENTICAL to its
   own value from the very original angular-based algorithm, confirmed
   correct by direct user review months earlier in this same saga
   ("indeed the indicator sits in the front to it checks out") - and all
   6 previously-broken monsters now produce a consistent ~0.72-unit
   chord width, matching the same magnitude as every already-good large-
   scale monster instead of the earlier hodgepodge of small/negative
   values. All three fixes verified end-to-end across the full
   17-monster roster before landing (0 empty, 0 NaN, 0 crashes each
   time) - not just spot-checked on the monsters that prompted each fix.

**The rewrite also silently undid the "extrude in the other direction"
fix, same day** ("ok it looks good finally, but i think we lost the
extrude in other direction part") - confirmed by direct computation, not
just re-flipped and hoped: the rewritten `detect_gap_quad()` returns
`outer_a`/`outer_b` in the OPPOSITE order from before (Zealot's new
`outer_a` is the old `outer_b` and vice versa - `x < cx` vs `x > cx`
labeling is an arbitrary, never-promised convention, and it happened to
land the other way round after the rewrite). `MonsterDisplay._build_gap_marker()`'s
extrude normal is computed as `(outer_b - outer_a).cross(...)`, which is
linear in its first operand, so swapping which point is A and which is B
exactly NEGATES the result - verified numerically (dot product between
the old and new normals: exactly -1.0), not assumed. That silently
reversed what the file's own `+normal` sign meant, undoing the earlier
fix without anyone touching that line. Fixed by flipping the sign back to
`-normal` in `MonsterDisplay.gd` (the rendering side, not
`BaseGapDetector` - that script never promised a specific outer_a/outer_b
handedness, so the fix belongs wherever the assumption about it actually
lives). Re-verified across the full 17-monster roster after the fix: all
17 still produce a sane 36-vertex box with no NaN/degenerate normals.

## Mesh conversion: Godot's own native importer, not a hand-rolled parser

`MonsterDisplay.gd`'s real monster meshes (Centurion/Zealot/Doomcaller/Fae,
see that script's own entry above) went through a full rework 2026-09-16
after a hand-rolled runtime OBJ parser (`ObjMeshLoader.gd`, now DELETED)
proved impossible to get right by hand. Worth recording the actual saga,
since it's a direct instance of this doc's own "check against a reference
implementation instead of re-deriving coordinate math by hand" lesson (see
Hard-won lessons below) - and because it took four sequential fix attempts,
several explicitly contradicted by the user's own direct tests, before that
lesson was actually applied:

1. **Attempt 1**: negated Z on positions/normals + reversed triangle winding,
   reasoned from "Unity is left-handed, Godot is right-handed." Partial
   result ("2 monster is oriented correctly, i do think the normals are
   flipped though") - root-caused by inspecting `UnityPy.export.MeshExporter
   .export_mesh_obj()`'s own source directly: it ALREADY performs a complete
   Unity -> right-handed conversion (negates X, already reverses winding) -
   this fix double-applied on top of that, a wash for handedness while
   accidentally canceling UnityPy's own correct winding fix back to a no-op.
2. **Attempt 2**: reverted to fully literal loading, no transform at all.
   Still wrong ("it still looks like shit, did you flip the polygons
   normals?"). Verified empirically via a Python script (cross-product-
   implied-normal vs explicit-normal agreement: 98.7% across 2000 triangles
   on the RAW untouched file) that the geometry itself was never a winding/
   normal-consistency problem.
3. **Attempt 3**: axis remap `(x, y, z) -> (x, z, -y)`, derived from the
   user's own clue about what BLENDER'S importer needs ("z is up and x is
   forward"). A real, confirmed fact about Blender - but the wrong
   explanation for what GODOT needed: **directly contradicted by the user's
   own next test** - "if i import the model in godot it looks fine" (Godot's
   native `res://` OBJ importer, same file, no adjustment at all).
4. **The user's actual instruction, repeated and explicit** ("please flip
   the normals as i asked 4 times already") settled positions back to fully
   literal and normals to unconditionally negated - matching what the
   Godot-native-import test had just proven for positions, while trusting
   the user's own direct report for normals rather than re-deriving it.

That fix worked for orientation, but the user's final verdict on the parser
itself was blunt ("i dont know what your object loader does but its crap") -
prompting the actual architectural fix, not another patch: **stop hand-
rolling OBJ parsing at all, and let Godot's own native importer (already
proven correct by the user's own test above) do the real conversion work.**
A local Godot 4.7.2 CLI binary was found at
`C:\Users\piete\godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe`
(confirmed matching this project's CI-pinned version via `--version`), which
can drive the editor's own import pipeline headlessly - documented via
Godot's own command-line tutorial, not guessed:
`godot --headless --path <project> --import` forces a full resource-import
pass; `godot --path <project> -s <script.gd>` runs a `SceneTree`-extending
GDScript headlessly (`_init()` as entry point, must call `quit()`).

**First done as a manual one-off** (copy `.obj` files into a temp `res://`
folder, run `--import` by hand, run a throwaway `convert.gd`, verify output,
delete the temp folder) to prove the approach worked before investing in
tooling - once confirmed (`mesh.tres` files 500KB-1MB each, correctly
oriented once `pitch_correction_degrees` also landed, see
`MonsterDisplay.gd`'s own entry above), **automated into a real,
re-runnable tool the same day**: `tools/asset_import/import_monster_meshes.py`
+ `tools/asset_import/convert_staged_meshes.gd` (see
`tools/asset_import/README.md`'s own "Monster meshes" section for full
usage). The pipeline itself is unchanged, just no longer hand-run:
1. `import_monster_meshes.py` reads which monsters to fetch straight from
   `MonsterDisplay.REAL_MONSTERS` (never hand-duplicated - same
   "read the source of truth" convention `import_official_assets.py`
   already uses for `OfficialAssetMap.gd`'s `MAP` dict), finds each one's
   "`<folder>` plastic pool.prefab" Mesh + diffuse Texture2D by CONTAINER
   PATH (mesh/texture internal names aren't consistent across monsters -
   e.g. Zealot's own mesh is literally named `"default"` - but every
   plastic-pool asset's container path follows
   `assets/d3/enemies/<folder>/prefabs/"<folder> plastic pool.prefab"`,
   confirmed against the 4 monsters already wired in), and stages each
   `.obj` into a TEMPORARY, gitignored `res://` location
   (`models/original/monster_staging/<folder>/mesh.obj` - reusing the
   existing `/models/original/` `.gitignore` entry, same "local reference
   only, never committed" rule as every other official asset); textures
   are saved straight to their FINAL
   `user://monster_assets/<folder>/diffuse.png` in this same step, no
   Godot needed for those (loaded via `Image.load_from_file()` at
   runtime, same as `OfficialAssetOverrides`).
2. The same Python script then shells out to a Godot executable PATH it's
   given on the command line (subprocess, headless, twice): first
   `--import` so the staged `.obj` files go through Godot's own native
   import pipeline, then `-s res://tools/asset_import/convert_staged_meshes.gd`
   - a PERMANENT, checked-in conversion script (replacing the deleted
   one-off `convert.gd`) that scans the staging folder (rather than a
   hardcoded monster list, since the Python step controls which folders
   actually got staged) and, per folder, `load()`s the now-natively-
   imported `.obj` and `ResourceSaver.save()`s it as
   `user://monster_assets/<folder>/mesh.tres`.
3. The Python script deletes the staging folder again once conversion
   finishes - nothing from step 1 is left behind in the actual project
   tree.
4. `MonsterDisplay._build_real_figure()` just `ResourceLoader.load()`s the
   resulting `.tres` directly - zero custom OBJ parsing left in the
   runtime path.

**Genuinely different from `tools/asset_import/`'s other two scripts**:
this one needs a real local Godot 4.7.2 executable, not just Python -
worth calling out explicitly in the README, since the other two are
pure-Python/UnityPy tools with no such dependency. Verified end-to-end
with a synthetic staged mesh (not just read over) before being considered
done - confirmed `convert_staged_meshes.gd`'s directory-scan logic
(`DirAccess.list_dir_begin()`/`get_next()`/`current_is_dir()`) actually
finds and converts a staged folder, not merely written to look plausible.
`ObjMeshLoader.gd` stays fully deleted (script + `.uid`) - nothing in the
runtime path parses OBJ text at all anymore.

## Campaign layer (new 2026-10-07, branch work on master, uncommitted)

**Concept (agreed in conversation)** - missions are chapters of a campaign: a **Campaign** has ordered **Acts**; an act is a
**path of chapters** (possibly branching) from a start chapter to an **act finale**; players must play the mission of each
chapter on their way. Each act has a **map** (an image the campaign author supplies - never shipped) with the chapters
pinned on it as a visual representation. Decisions: branching paths built so a linear path is just a graph without
branches; a chapter holds ONE fixed mission (a "pick one of N" pool comes later); a lost mission is **retried by default**,
or leads to an authored "on lose" branch; the campaign lives in ONE FOLDER with its missions and map images inside
(`user://campaigns/<name>/campaign.tres`), so it is shareable and every mission stays self-contained. **Planned, not built** (the campaign player below is done; see it for what exists):
the party's level making missions more challenging (monster scaling already has a `level` input - the plan is a level offset passed
into `MonsterTemplate.resolve()` when a mission is started from the campaign), attachments owned by the party being what embark offers,
campaign variables missions can read/write, a mission reporting its
outcome (win/lose + which leaf objective) and rewards, **points of interest on the map** where gold/materials earned in missions
are spent on weapon parts/upgrades, the **campaign player** (main menu "Campaign" -> act map -> embark with the saved party ->
play the mission -> back to the map) - built, see below.

**Data** (Resources, `scripts/`): `Campaign` (`campaign_name`, `intro`, `cover_image` = the book cover file name in the campaign folder - `CampaignIO.import_cover_image()` trims any image (centred) to the 2:3 portrait ratio and scales it to `COVER_SIZE` 400x600 as `cover.png`; the editor has "Book cover…" / "Clear cover" on the Campaign tab with a 120x180 preview of the trimmed cover below, `CampaignIO.image_texture()` loads map and cover images -, `acts`, `next_chapter_number` -> `new_chapter_id()` "ch_N",
never reused), `CampaignAct` (`act_name`, `intro`, `map_image` file name, `start_chapter_id`, `chapters`; `find_chapter()`,
`reachable_ids()`, `problems(mission_files)` = no chapters / no start / chapter without or with a missing mission / link to a
removed chapter / unreachable chapter / no reachable finale), `CampaignChapter` (`id`, `title`, `mission_file` = file NAME inside the
campaign folder, `story_before`/`story_after`, `map_position` = fraction 0..1 of the map image, `is_finale`, `links`),
`CampaignLink` (`target_id`, `outcome` WIN/LOSE/ANY - "on win"/"on lose"/"always"; no link for an outcome = replay the chapter;
campaign-variable conditions come later). `CampaignIO` (static): `key_for(name)` folder-safe key, `folder_names()`,
`save_campaign()`/`load_campaign()`, `mission_files(folder)`, `import_mission()` (copies a mission file into the campaign folder),
`import_map_image()` (copies an image in as `map_<act>.<ext>`), `map_texture()`.

**Editor** (`ui/CampaignEditor.tscn` -> `CampaignEditor.gd`, built in code; main menu button "Campaign Editor"): a **File menu** like the mission editor's (File: New Ctrl+N, Open > submenu of the campaigns, Save Ctrl+S, Back to Menu; Save is disabled without a campaign; status text right of the menu bar) instead of the old button bar; **Layout (2026-10-07): the map comes first and takes all spare room (stretch 4, min 400x300); the controls are squeezed into a `TabContainer` on the RIGHT (360 px min) with three tabs like the mission editor's side panel (**restructured 2026-10-20**, `TAB_GENERAL`/`TAB_ACTS`/`TAB_SELECTION`): "General" with the sections Campaign (name, introduction), Book (cover preview next to its buttons) and Story (Writing workspace, Variables, Starting equipment, Characters, Markets pay %), "Acts" (the acts list and the selected act's name, introduction, start XP and map image) and "Selection"; **Problems are no longer in the panel**: a "Problems (N)" button on the right of the menu bar (orange with a count, green "No problems") opens a dialog listing them (`_update_problems()` fills `_problem_lines`); **materials** (a chapter's / side quest's "Materials won", an offer's cost) are a row of picture chips with an "Edit…" button opening `LootDialog` (`scripts/MaterialsDialog.gd`: inventory-style tiles via `ItemTile` with a counter under each, edits the dictionary in place; replaced the 17 spin boxes of `_materials_grid()`); **the Selection tab is grouped into sections** (`_section()` headings; 2026-10-20): a chapter has Mission (title, type, mission file / story button, start of act, act finale), Variables (give to / take over from the mission, mission chapters only), Links (arrows, add link, wait-for-all, choice), Before mission (story) and After mission (story, when won / when lost effects, Loot = XP, gold, materials); a side quest has Mission, Variables, Offered (chapters + conditions), Before mission and After mission; the helper sections `_build_mapping_section()` / `_build_effects_section()` use `_sub_heading()` instead of a separator; a small toolbar above the map holds "Add chapter" and "Add place" and "Selection" (the chapter or place panel); selecting a pin on the map or adding a chapter/place switches to the Selection tab.** **Edit menu: Undo (Ctrl+Z) / Redo (Ctrl+Shift+Z)** (2026-10-07) - snapshot based like the mission editor's `OperationHistory`: `_baseline` = a `duplicate(true)` copy of the campaign as of the last edit, `_mark_dirty()` pushes the previous baseline on the undo stack (max 50; edits < 1.5 s apart share one step, so typing/dragging a pin is one undo), undo/redo swap `_campaign` for a snapshot, re-find the selected chapter/place by id and refresh; stacks reset when a campaign is opened; look not seen; (old note: top bar New…/Open/Save/
Back (switching campaign or leaving auto-saves unsaved changes; edits are not undo-tracked); left: campaign name/intro, the acts list
(add/remove/reorder), act name/intro, "Map image…"/"Clear map", "Add chapter", and the live **Problems** list; centre:
`CampaignMapView` (the act's map image or a grid, a pin per chapter - drag to move, click to select; gold = start, purple = finale -
and arrows for links: green on win, red on lose, grey always); right: the selected chapter (title, mission picker + "Add mission…"
which copies a mission from `user://missions`, start/finale checkboxes, story before/after, links, delete). Smoke-tested headlessly
(model round trip through the files, problem detection incl. unreachable/missing mission/finale, chapter delete removing links, the
editor driven through its own actions); the layout/drag feel was not seen.

**Ctrl+click multi-select in the 3D view (2026-10-24)**: in Select mode, Ctrl (Cmd on macOS) + left-click on a prop / tile adds it to the selection, or removes it when it is already in (`CreatorController.select_at_cursor()` emits `object_toggled` instead of `object_picked`; `CreatorOutline._on_object_toggled()` toggles the tree row, so the batch panel, arrow-key move and R turn work on it like a Ctrl+click in the tree). Every selected prop / tile gets its own white outline (`highlight_footprints()`; a single selection still uses `highlight_footprint()`). Clicking an empty spot with Ctrl held changes nothing, and a plain click still replaces the selection. **Box select**: in Select mode a left-button DRAG (more than `BOX_DRAG_THRESHOLD` = 6 px) draws a translucent blue rectangle (`_update_box_select()`, a `Panel` on its own `CanvasLayer`) and on release selects every prop / floor tile / hazard tile whose middle projects inside it, on every level (`pieces_in_screen_rect()`; `objects_boxed` -> `CreatorOutline._on_objects_boxed()`); Ctrl held on release adds to the selection, otherwise it replaces it, and an empty box clears it to the root row. Because a click and a drag start the same way, the single-piece pick (`select_at_cursor()`) now fires when the button is RELEASED without a drag, not on press. **Delete** (and Backspace on macOS only) removes the selected props and tiles as ONE undo step (`CreatorController.delete_selection()`; since 2026-11-04 it also removes selected monster spawn areas and LOS blockers - the outline's right-click menu has "Delete Monster Spawn" / "Delete LOS Blocker" too; deleting a spawn area that effects use asks first (`MissionData.spawn_use_count()`, `CreatorController.confirm_then()`), and the Problems checker reports a Spawn Monsters effect with no area or whose area no longer exists (`no_spawn_area` / `missing_spawn_area` errors, also for a Wake Monsters effect that names a missing area; `MissionData.all_effects()` walks every effect); groups keep their own context-menu Delete). Scene-tested with signals and calls (toggle on/off, root row fallback, highlight shown, box finds 3 of 3 pieces / 0 in an empty corner, replace vs add, delete + undo restores props and floor tile); the real mouse drag, the look of the rectangle and of several outlines not seen. Not built: boxing monster spawns / blockers / groups.

**Test: pass/fail on the accumulated total (2026-10-25)**: `Effect.compare_accumulated` - a checkbox under the accumulate variable in the Test editor (disabled while no accumulate variable is chosen): when ticked `MissionRuntime._run_test()` judges pass/fail by the variable's value AFTER this roll was added instead of the roll alone, so a test repeated toward a goal (20 successes to put out a fire) passes once the running total reaches `required_successes` with no extra effects after it; the same switch decides the fail branch. Headless-checked (rolls 3, 1, 2 against a goal of 5: passes on the third roll at total 6).

**Original game props (EXPERIMENT, branch `experiment/original-props`, 2026-10-25)**: the game ships its own models for the props under `assets/d3/terrain/<name>/`. Each prefab has a textured body, a black "card edge" (a second submesh, or - for the .obj based props - a separate mesh of the same size), a "...Outline" selection glow, transparent fade copies, shadow/reflection planes and sometimes flame attachments; `tools/asset_import/import_original_props.py` (a step of `asset_importer.py`; **`ORIGINAL_PROPS` is the mapping table, our item name -> game prefab**) walks the prefab's MeshFilter/MeshRenderer pairs, drops the extras (`SKIP_WORDS`), and stages `props/<name>/mesh.obj` (+ `edge.obj`), surfaces named "body"/"edge" from the materials, UVs kept, plus `user://original_props/<name>/diffuse.png`. **Mapping**: fence <- gate (the game's "gate" is the see-through fence), gate <- door, archway, tree, well, chest, cart <- wagon, table <- stone table, small-table <- round table, barricade <- spiked barricade, big-ladder <- ladder/medium, small-ladder <- ladder/short, stair <- staircase, tall/medium/mini <- pillar tall/medium/short, bridge; pot <- cauldron; **new items** (not in the shipped library): altar (bookstand), bell, bloodshrine, bookshelf, dragonarch, dragonhead, fire, statue, statue2 (the same prefab holds two statue models; `ORIGINAL_PROPS` takes a `(prefab, mesh name part)` pair to pick one). Not mapped: tokens (they keep our own models) and the flames. **Platform & Vault (added 2026-11-28)**: one physical 9x9 piece used either way up, so two new items, `vault` and `platform`, sharing ONE copy (`ComponentInventory` group `vault_platform`, max 1). Both come from the same game model (`platform&vault/vault.prefab` / `platform.prefab`; the game's platform prefab turns the model over in a transform the export loses, so `OriginalPropsLibrary.TILTS` turns it 180 degrees around X), 9x9 footprint (`FootprintRegistry`), stretched to exactly 2 levels high (`OriginalPropsLibrary.FIT_LEVELS` / `LEVEL_UNITS` 3.6; the model is 2.1 game units, a bit under 2 levels) so tokens / tiles on top sit at a level-2 floor's height. The game's own grid confirms the size: 9x9 spaces, the platform all at height 2, the vault's 32 border spaces on the wall tops at height 2 and a 7x7 room at the ground (the author first remembered 11x11 / 9x9 inside). Rules (`BuildRules.TERRAIN_FLOORS` / `TERRAIN_RISE` 2 / `terrain_floor_cells()` / `ring_cells()`): it is its own floor everywhere a floor tile is - platform: its whole top at base + 2 (the block itself is solid); vault: the room at its own height (nothing needed under it) and the wall tops (outer ring) at base + 2, the walls solid (`solid_offsets` / `solid_cells_from_footprint` = the ring) - read by `MapPlanValidator._run_checks()` (terrain cells join the floor after the standing check, so a vault cannot stand on its own room; props / figures stand on top, the tops connect only by ladder or stair), `MissionSight.build()`, `SightLine.prepare()` and so `MonsterMovement`; `SUPPORT_RISES` [2] (a floor tile can rest on the platform top / the vault's wall tops), `STANDS_ON_GROUND`, never blocks sight, `describe()` mentions both. Headless-checked (starts on top, under it, in the room / on a wall, a ladder joining them, a chest on top vs floating, both pieces = over limit, squares 81 + 32 at height 2 and 49 at 0) and rendered in a real window (both models, palette picture). Not in `MapPieceCatalog` (the AI generator does not offer it), tokens in the vault room sit ~0.2 into its bottom plate (they use the floor height), not tried in the editor by hand; importer `PROTOCOL` 7 on both sides, because an installed older import tool would not export the piece. At the end of the in-app import `AssetImporter` calls `OriginalPropsLibrary.build()`: it copies the SHIPPED `res://descent-meshes.res` item by item (ids, names, shapes, previews), replaces the mapped items and appends the new ones, and saves `user://original_props/descent-meshes.res` - static data, collision included (`create_trimesh_shape()`, backface collision on), so nothing is computed at startup and no game art is in the repo. Per model `_fit()`: **stood upright** (`_upright()`: the .fbx models use other up axes - chest Z, pillars X - found as the one axis whose range starts/ends at 0 while the others are centred, and up points the way the box lies from that pivot - so a cauldron/round table with y from -0.8 to 0, a bookshelf/door/dragon arch with z below 0 and the short pillar are turned the right way up; the OBJ exporter mirrors X, which is already in the sign of the centre), scaled x3.2 (the game draws 1 tile square = 1 unit, ours 3.2), **turned 90 degrees** when its long side differs from the shipped item's (or, for a new item, from its own rounded size), and moved so the centre of its BASE (the box of its lowest vertices - a tree's branches reach further than its trunk) sits on the footprint centre (the shipped mesh's box centre when we have the item - that is what keeps pillars/stairs on their pivots) with the lowest vertex (not the corner of the turned box - matters for tilted models) on y = 0. Sizes then match our shipped meshes closely (stairs, pillars, bridge, archway, well...), see `OriginalPropsLibrary.report` (printed in the import log). New items need a `FootprintRegistry.FOOTPRINTS` entry (added: altar, bloodshrine, fire 1x1, bookshelf 2x1, bell 1x4, dragonhead 2x3, statue 2x3, statue2 2x3, dragonarch 6x3; rounded from the model sizes - tune by eye). `LayeredMap._ready()` swaps the generated library into the three grids when `PlayerSettings.use_original_props` (Options > General, default on, greyed out until imported) and the file exists, else the shipped one. Checked: built from the real game files (26 props, 76 items), contact-sheet renders in a real window show every model upright and textured, the editor scene loads the library and places a new prop with the right footprint. **Palette pictures**: `OriginalPropsLibrary._render_previews()` renders a 128 px picture of every replaced / new item (an off-screen `SubViewport`, perspective camera from front-right above framed on the mesh's box, transparent background, ambient + one directional light) and stores it with `MeshLibrary.set_item_preview()`, so the saved library carries it and the palette (`library.get_item_preview()`) shows it; this needs a renderer, so `build()` is now a coroutine (`await`ed by `AssetImporter`) and a headless build (`DisplayServer` = headless) keeps the old pictures and has none for new items. **The floor tile faces, hazards and every other item that was not replaced (the 3 tokens) get a picture too (49 of them), with the official textures on**: `build()` makes copies of their meshes, runs `OfficialAssetOverrides.apply_overrides()` on a temporary library of those copies (so nothing is baked into the saved meshes and the shipped library's materials stay untouched - checked) and renders them from higher up (flat tiles); without imported official textures they are rendered with the placeholders. Checked in a real window: 75 of 75 rendered (26 props + 46 tiles + 3 tokens), contact sheets look right (the flagstone texture is just very high-contrast and reads noisy at 128 px). **Properties of the new props (decided by the author 2026-10-25)**: bookshelf 2x1, solid, blocks line of sight; bell 4x1 - its two END squares are solid (block walking), its MIDDLE two squares block line of sight but not walking (the opposite of the archway: `BuildRules.POSTED` = archway + bell share the end-post logic, `sight_offsets()` / `sight_cells_from_footprint()` give the bell its middle); altar 1x1, solid, no sight block; blood shrine 1x1, solid, blocks sight; fire 1x1, solid, no sight block; dragon arch 6x3, solid, no sight block (the game model is ~7 squares, so `OriginalPropsLibrary.FIT_LONG_SIDE` scales it uniformly to 6 long = 6.0 x 2.96); dragon head 2x3 (the author's call once it was turned: the model is 1.7 x 2.8 squares), solid, no sight block. The statue (2x3, solid) blocks line of sight too (confirmed); the second statue (`statue2`) has the same properties (assumed the same as the first). Sight is decided by hand for these in `BuildRules.SIGHT_RULE` (not by height; the gate is in it too - the author confirmed it blocks line of sight although the original door model is only 1.8 high, its `PIECE_HEIGHTS` stays 2.76 so the sight-line test still treats it as tall); the author also confirmed that the ladders, the archway and the cart stay as they are (the cart overhangs its 2x1 footprint like the real wagon would); heights are in `PIECE_HEIGHTS`. `MapPlanValidator.known_meshes()` also lists the original library's items (before, a placed altar/statue/... was reported as `unknown_mesh` in the editor's Problems list). **Component limits (author 2026-10-25)** in `ComponentInventory.MAX_COUNTS`: tree 3, gate 4, fence 2, archway 2, bridge 1, big ladder 2, small ladder 2, chest 4, pot 1, well 1, small table 3, (big) table 3, cart 1, barricade 2, bookshelf 4, bell 1, altar 1, blood shrine 2, fire 3, statue 1, statue2 1, and the dragon arch + dragon head share ONE copy (`dragon_set`); the tokens are unlimited; the old placeholders (tall 8, medium 8, mini 16, stair 6) are unchanged and unverified. Still defaults, not decided: logical flags (walkable, no sight block - like the other furniture), not in `MapPieceCatalog` (the AI stage generator does not offer them), and the heights of the REPLACED props (original ladders, gate...) are still the shipped values. The dragon head is placed by the centre of its whole model (`CENTRE_BY_MODEL`; the base rule would push a lying head out of its footprint). **Bridge**: it was already a library item (2x6 squares along Z, 1 high) but had NO footprint entry, so it counted as 1x1; it now has a 2x6 footprint (x -1..0, z -5..0) and the original model fits it exactly (x 6.4, z 19.1, same as the shipped one); **Bridge rules (author 2026-10-25)**: 2 wide x 6 long, `xxyyxx` along its length - the outer 2 squares at each end (x) are ramps that must rest on floor at the bridge's own height (or on the bare ground at height 0), the 2 middle squares (y) are a walkable deck `BuildRules.BRIDGE_RISE` = 1 unit higher that may span hazards or open space; it is walkable (`PASSABLE`, never solid), joins the floors at its ends (`_check_connected`), is a deck a figure can stand on and a ceiling with only 1 unit of headroom under it (`_check_creatures`: a start under the deck is `no_headroom`), and does not block sight (height 1). The ends rule is the `floating_prop` error for a bridge; the AI piece notes (`MapPieceCatalog`) and `BuildRules.describe()` mention it. Checked with four plans (ends on ground, floating ends at height 1, starts under / on the deck, two floors joined only by the bridge). **For line of sight the bridge counts as a floor tile** (the author's call): `MissionSight.build()` and `SightLine.prepare()` add its two ramp ends as floor at its own height and its deck as floor one unit higher, so ranges and sight cross a gap by it, a figure can stand on the deck, and the deck blocks views through it from below like any floor (checked: across a gap range 10 with the bridge, none without; the deck is seen from the start square). Hand-tuned nudges live in `OriginalPropsLibrary.SHIFTS` (tree: 1/6 tile square toward -Z). Hand-tuned turns live in `OriginalPropsLibrary.TILTS` (degrees x/y/z, applied after the upright step: barricade 45 around Z, stair 180 around Y (it came out flipped relative to our own stair); dragon head -60 around X (it stood with the horns straight up; -90 was the author's pick, then tilted 30 degrees the other way, the author's second variant, snout pointing more down); flip the sign if it turns the wrong way). **Known gaps / to tune by eye**: facing (yaw) of each model is untuned (no per-prop override table yet), the up-axis rule is a heuristic (dragonhead looks doubtful), `MapPlanValidator`/`BuildRules`/`MapPieceCatalog` still describe the shipped meshes (original ladders are shorter: 6.1/4.1 vs 12.8/6.4, the gate 6.4 vs 9.95), the cart (2.6x1.8 squares) is bigger than its 2x1 footprint, no component limits or logical defaults for the new items, and the CLI route (`import_all.py`) does not run the new step.

**Prop descriptions and auto-applied actions (2026-10-25)**: (1) `InteractableEntry.description` - optional text for a prop, edited in the properties panel (a `ProseEdit` with AI help, one undo step); in the Player a plain left click on a prop that has one shows it in a dialog (`PlayerInteractionController.show_description_at()`, called by `MissionPlayer._unhandled_input()`; not while the line-of-sight tool, the monster view or a dialog is up; logged to the quest log under the prop's name, read aloud when narration is on). (2) `PropAction.auto_apply` ("Apply automatically" checkbox in the Actions editor): when a hero is dragged onto the prop (or a voice command interacts with it) those actions fire at once, with no choice dialog - an exploration token. Nothing detects anyone walking next to the prop: the table still tells the engine with the usual interaction drag. Exhausted single-shot auto actions are skipped; any non-auto actions the prop also has are still offered as a choice afterwards. Headless-checked (description commit/undo, an auto action fires without a dialog and is marked used); the click-to-read dialog was not tried in a running Player.

**Hidden props do not block interaction (2026-10-25)**: the Player's drag hit-test (`PlayerInteractionController._interactable_at()`) asked `MissionData.get_interactable_at()` which picks the smallest/most recent prop on a square - so a hidden ladder placed on top of a token won the pick and the token could not be used. It now passes `only_visible = true`: props that are not shown (own flag or stage hidden) are ignored, so the token works until a Show Object effect reveals the ladder (then the ladder wins the tie again, as for any two overlapping props). Headless-checked.

**Hide a prop's name from the players (2026-11-01)**: the name (`reference_name`) is the author's handle in the editor, but the Player also showed it - on the floating interaction label, in the "X: interact with 'name'" choice dialog and as the title of the click-to-read description. `InteractableEntry.props["show_name"]` (default true, absent = true; the "Show name to players" checkbox under the Name field of a selected prop, one undo step, the key is erased again when ticked) switches that off, and `InteractableEntry.player_name()` (name when set and allowed, else the generic piece name - what an unnamed prop gets) is now what `InteractionLabels`, `PlayerInteractionController._offer_actions()` and `show_description_at()` use. The prop's label keeps working for voice control under its piece name ("exploration two"). Stage (group) names are not covered: "Setting up <stage>" still shows a group's name. Compile-checked only; not seen on screen.

**Changed 2026-11-02: the label is opt-in.** `props["show_name"]` now defaults to FALSE: no floating `Label3D` is made for a prop unless "Show name to players" is ticked (`InteractionLabels.refresh()` still numbers every interactable prop for voice commands, labelled or not); the tick stores `show_name = true`, unticking erases the key. Dialog titles use `player_name()` (the name only when ticked, else the piece name). Existing props with an explicit `false` keep it; the ones with no key lose their label.

**Hover highlight in the Player (2026-11-02)**: without dragging, moving the mouse over a prop a hero can interact with lights up its footprint with the same overlay the drag uses (`PlayerInteractionController._input()` -> `_update_hover_highlight()`; off while the pointer is over UI, a dialog is open or the monster view is up). Also `sync_prop_cell()` now carries a prop's description over a repaint. Compile-checked only.

**Swap a token's type (2026-10-25)**: select an exploration / interact / umbra token in the outline and the properties panel shows a "Token type" dropdown; choosing another type changes the mesh in place (`LayeredMap.swap_prop_mesh()`, one undo step) and keeps everything else - id, group, name, visibility, custom properties, actions, position and turn - so a mistake while placing tokens costs nothing. `LayeredMap.TOKEN_MESHES` lists the swappable meshes (same 1x1 footprint). Headless-checked (data kept, grid repainted with the same orientation, undo); not seen on screen.

**Outline tree keeps its shape (2026-10-25)**: the tree is rebuilt from scratch on every edit, which used to expand everything again; `CreatorOutline` now remembers which rows were collapsed (`_collapsed_ids`, by id, captured at the start of each rebuild) and re-collapses them. Forgotten when another mission is loaded or started (`LayeredMap.reset_editor_view()` / `editor_view_reset`, which also clears the hidden stages). The scroll position is still reset by a rebuild. Headless-checked.

**Hide stages in the editor (2026-10-25)**: every group row in the outline tree has an eye button (open/closed, 16x16 icons drawn in code by `CreatorOutline._draw_eye()`); clicking it hides/shows the whole stage in the Creator (`LayeredMap.set_group_editor_hidden()`): its floor, hazard and prop pieces are not painted, its monster spawn tiles and LOS blockers are not drawn, and its rows (and everything under it) are dimmed in the tree. **View state only**: `LayeredMap.editor_hidden_groups` is never saved, never touches `MissionGroup.visible` (that one decides whether the Player has revealed the stage) and is cleared on New/Load (`CreatorSaveLoad`); it survives undo/redo (`_paint_all()` skips `is_editor_hidden()` pieces). Hidden pieces stay in `MissionData`: because `rebuild_floor_tiles()`/`rebuild_underlay_tiles()` rebuild the data by scanning the painted grid, they now re-add the pieces of hidden stages themselves (`_register_floor_cells()`), unless something was painted on their origin cell meanwhile. Hidden pieces cannot be clicked in the 3D view, and `StageTransform` (arrow keys / R) skips them because it only moves pieces that are painted. Headless-checked (hide/show, a rebuild keeps the hidden floor and its occupancy, apply_mission keeps it hidden, the eye click); the icons and dimming not seen on screen.

**Edit mission from the campaign editor (2026-10-24)**: the mission file row of a chapter and of a side quest has an **"Edit…"** button next to "Add mission…" (`CampaignEditor._edit_mission_button()`; disabled for a release campaign, no mission or a missing file). It saves the campaign if dirty, then opens the mission editor on that file: `GameState.edit_mission_path` (consumed by `CreatorSaveLoad._ready()`, which loads it) and `GameState.edit_mission_return_folder` (makes the File menu's last item read "Back to Campaign Editor" and go back through `campaign_editor_folder`, so the campaign reopens). **Back now asks about unsaved changes** (both "Back to Menu" and "Back to Campaign Editor"): `OperationHistory.is_dirty()` / `mark_saved()` / `mark_dirty()` (the newest applied operation + a stamp that changes on a meld; saved after a save, a load and New, and kept through the Play round trip in `export_state()`) tell `CreatorSaveLoad._confirm_leave()` whether to show a Save and leave / Discard changes / Stay dialog (a mission without a file offers "Save as…" and stays). Back AND closing the game window (or Cmd+Q) ask (2026-11-11: `CreatorSaveLoad` turns off `auto_accept_quit` while the editor is in the tree, listens to the root window's `close_requested` / `NOTIFICATION_WM_CLOSE_REQUEST`, asks with the same dialog and quits afterwards; a mission without a file offers "Save as…" and quits once it is saved); New and Load still replace the mission without asking (open item 6). Dirty logic headless-checked (fresh, edit, save, meld, undo past save, redo, forced, export/import); the dialog and the campaign editor round trip not seen in a running editor.

**Narration with Piper (2026-10-08, branch `feature/piper-tts`)** - "it's a lot cooler if the story tells itself". Same on-demand model as the speech recognition: nothing ships in releases; `PiperInstaller`
(`scripts/PiperInstaller.gd`, extends the new shared `Downloader` base that `VoiceInstaller` now extends too - `_fetch()`/`progress` moved there) downloads, on a click in Options ("Set up narration (downloads about 90 MB)"), the Piper
engine (MIT, `rhasspy/piper` release 2023.11.14-2: Windows zip ~22 MB, Linux tar.gz ~26 MB - unpacked with ZIPReader / the system `tar`) and one voice (`en_US-lessac-medium`, ~63 MB + its .json, from
`rhasspy/piper-voices` on Hugging Face) into `user://piper/`. **no checksums pinned** (unlike the Whisper models). **Verified for real 2026-10-08** with the user's permission: the in-game installer downloaded and unpacked the real engine + voice into `user://piper/` (layout
`piper/piper/piper.exe`, `piper/voices/en_US-lessac-medium.onnx(+.json)`, as `PiperInstaller.engine_path()` expects), and `Narrator.speak()` ran the real engine: **0.7 s to first sound for a short line, 1.2 s for a 12-second paragraph**
(real-time factor ~0.07) - so the sentence-by-sentence idea is not needed. The audio was checked to be real speech (rms ~4800, 22.05 kHz) and sent to the user to listen to; not heard by me, and not played through a real audio
device (headless uses the dummy driver). `Narrator` (autoload `autoload/Narrator.gd`): `speak(text)` cancels what is going on, flattens the text to ONE line (piper writes one wav per run and reads one
utterance per line), runs `OS.execute_with_pipe(piper, --model ... --output_file ...)` in a worker thread (text on stdin, then close = EOF), and plays the wav (`AudioStreamWAV.load_from_file`); `stop()` kills the process;
`speaking`/`speaking_changed`. Silent unless `PlayerSettings.narration_enabled` (default on; "Read the story aloud" in the Options dialog's new Narration section) AND installed. `PlayerDialog.ask_ok/ask_choice/ask_narrative`
got a `narrate` parameter (every page of a narrative is read as it is shown) and any dialog closing stops the narration; callers using it: the campaign narrative chapters (`CampaignPlayer._play_narrative()`) and the mission
Show Message effect. The microphone ignores the narrator (`VoiceListener._hands_free_step()` skips while `Narrator.speaking`; pressing push to talk calls `Narrator.stop()`). `Narrator.command_override` is a test seam
(a stub engine). Verified headlessly: install from a local server (zip layout, voice files), speak -> plays -> clears, the text reaches the engine as one line, stop() cancels a slow run, a new speak() replaces the old one,
disabled = silent. Not done: choosing another voice/speed, per-chapter narrators, the Options dialog look.

**Voices, characters and the story teller (2026-10-08, branch `feature/piper-tts`)** - "more exotic English voices, linked to dialogs, one story teller as a user setting". **Catalogue**: `NarratorVoices`
(static) - a VOICE = Piper model + speaker number (multi-speaker models carry many voices): the BASE voice `lessac` (installed with the engine) and 84 EXTRA accent voices (23 first, **+61 more speakers of the same VCTK model added 2026-10-20** because a campaign (Army of the Damned, ~21 character tags) ran out of distinct voices - no extra download, labels from the VCTK speaker notes: unverified by ear; the English/American/Canadian ones are flagged `plain`) (Irish, Scottish, Indian, Welsh, South African,
Australian, NZ, Yorkshire, and Arabic/Hindi/Korean/Mandarin/Spanish/Vietnamese-accented English) from five models (`vctk`, `arctic`, `l2arctic`, `alba`, `jenny_dioco`). **One optional download** for all extras
(`PiperInstaller.install_extras()`, "Download extra voices - accents (about 340 MB)" in Options, appears once narration works; `extras_base_url` overridable). The accent/gender LABELS come from the corpora's speaker notes
(remembered, not measured) - verify by ear. **Story teller** = a PLAYER setting (`PlayerSettings.storyteller_voice`, Options dialog "Story teller" picker over the installed voices + a play button), reads everything no
character speaks. **Characters** (`NarratorCharacter`: name, `voice_id`, color) live on the campaign (`Campaign.characters`, "Characters..." button on the campaign editor's Campaign tab) and on the mission
(`MissionData.characters`, a "Characters..." button added in code next to Variables... in the mission editor, undoable) - edited in `CharactersDialog` (name, voice dropdown incl. "(not installed)" ones, a play button, color).
**Tags**: `[Name]...[/Name]` in a text hands those words to the character (`NarrationMarkup.segments()/plain()`; exact name and case; EVERY matching `[X]...[/X]` pair is a tag and is stripped from the shown text, a bracket without a closing tag stays literal). The dialog shows
the text without the tags (`PlayerDialog.characters`, set by `CampaignPlayer` / `MissionPlayer`; the quest/campaign logs get the stripped text too). **Narrator** now speaks in pieces: one wav per piece made in order by the
worker thread while the main thread plays the pieces as they arrive (first sound after the first piece only); a character whose voice is the story teller's, or isn't installed, gets another installed voice instead (characters
never sound like the story teller; `Narrator._character_voice()`); `Narrator.speak_voice(id, text)` = a voice sample. **Editors**: the narrative step text box colors each character's tagged text in their color
(`NarrationSyntaxHighlighter` - a custom highlighter; `CodeHighlighter` regions can't be used, their keys must be pure symbols) and has a legend row of colored buttons that wrap the selected text (or insert an empty pair of
tags at the caret) (`NarrationHighlight`). Question and reply are colored `TextEdit`s too (a legend row each); only the mission Show Message line is still a plain `LineEdit` (tags work, not colored). **Throwaway characters (no setup needed)**: a tag whose name no character defines is a throwaway - colored by a color made from the name hash, and read in a voice picked from the name (`Narrator._random_voice()`: `name.hash() % pool`, pool = available voices except the story teller's), so the same guard sounds the same all story long. A defined character can also be set to "Random (from the name)" (`NarratorVoices.RANDOM_ID` = "", the default of a new `NarratorCharacter`). `CharactersDialog` is therefore only for choosing the voice/colour of recurring characters; its "Add characters used in the texts" button pins every unknown tag as a character. Verified headlessly: markup
parsing, the highlighter's colors (also across lines), the legend wrap, the order/models/`--speaker` ids of the pieces with the stub engine, the storyteller swap, stop() mid-way, the extras installer against a local server
(its fake files removed again), and the REAL engine reading a text with a tagged character in 3 pieces (4.4 s total). **Real extras tested (2026-10-08)**: the 340 MB are installed on this machine (24/24 voices); the user's "Late arrival" text (read-only) narrated through the real engine in 2 pieces, throwaway Bryn/Guard got Indian-man/Hindi-accent voices from their names. Accent/gender LABELS are unverified by ear. Without the extras characters fall back to the base voice. Not done: colored
text in the player's dialog (plain Label), characters shared between the campaign and its missions (a mission uses its own list), speed per character.

**Hero voices and reserved voices (2026-10-08, branch `feature/piper-tts`)** - the six heroes are predefined characters of every campaign (`HeroCatalog.hero_characters()`, `[Chance]...[/Chance]`; the editors color them and list them in the legend). When a campaign starts (or the first resume with narration installed) `CampaignPlayer._ensure_hero_voices()` opens `HeroVoicesDialog` (a voice per hero, a voice goes to one hero only - greyed out in the others' lists -, the story teller's voice isn't offered, "Random (from the name)" when there are fewer installed voices than heroes); the answer is `CampaignState.hero_voices` (hero name -> voice id), saved with the playthrough; heroes are assumed static. `CampaignState.speakers(characters)` = a campaign's/mission's characters + the heroes with these voices (`PlayerDialog.characters` in `CampaignPlayer` and in `MissionPlayer` when it runs inside a campaign). `NarratorCharacter.is_hero` is runtime only. **Narrator rules**: a non-hero character whose voice is a hero's gets another voice picked from its name; a throwaway/random voice avoids the story teller, then every voice a character has chosen (`taken`), then (if nothing else is installed) at least the heroes' (`Narrator._random_voice()`). **Unverified**: the dialog on screen and the flow in a running Campaign player (compile-checked only; a scene test was stopped at the user's request).

**Standard voices + Options in the main menu (2026-10-08)** - "rather listen to proper English": a second optional download, `NarratorVoices.STANDARD` (plain voices: American Amy/Kristin/Ryan/John, British Alan/Cori and since 2026-10-08 a Northern man, a Southern woman and the four moods of the semaine model (Prudence calm, Poppy cheerful, Spike aggressive, Obadiah gloomy; ~580 MB in all); `STANDARD_MODEL_PATHS`, ~63 MB each, `PiperInstaller.install_standard()`, an extra "Download more voices - plain English (about 580 MB)" button in Options; the URLs were checked to exist with HEAD requests, nothing downloaded; gender labels from memory). Voices carry `plain: true`; `Narrator._random_voice()` prefers plain voices over accented ones for throwaway characters, and `all()` lists base, standard, then accents (so the hero-voice defaults are plain too). `MainMenu` has an **Options** button opening the same `VoiceSettingsDialog` with `live = false` (an unstarted `VoiceListener` only answers "what is installed"; toggles are saved to `PlayerSettings` and apply when a mission starts). Compile-checked only, not seen.

**Spoken answers + (asides) (2026-10-08)** - a chosen narrative answer is spoken when its text has voice tags (`[Chance](Lie) No, I have not seen that man.[/Chance]`, normally a hero's tag); an untagged answer stays silent (`CampaignPlayer._speak_answer()` waits until it is said, so the reply/next page doesn't cut it off). The answer text in the campaign editor is a coloured `TextEdit` with the legend like the reply. **Anything between round brackets is never spoken** (`Narrator._without_asides()`, applied to every spoken piece, nested brackets innermost first) - it is an acting hint for the reader, still shown in the text. Compile-checked only.

**Real weapon data export (2026-10-10)** - the game's own weapon data is readable: `WeaponModel` (18: Warhammer, Hammer, Sword, Dual Blades, Gauntlet, Spear, Staff, Wand, Warbell, Bow, Crossbow, Throwing Knives + 6 global rune/Dragonsbane ones; `Class`, `RangeApproximation` 0 melee/1 reach/2 ranged, `IsGlobal`, `StartingWeaponParts`), `WeaponPartsModel` (410: slot 0 = A blade/head carries `Damage` + `Traits` (damage type enum, not decoded: sword [1], warhammer [0], Ancestral Blade [1,7]) + `Ability`; slots 1/2 = B guard/haft and C hilt/pommel add nothing; every part has a `+` upgraded twin via `IsUpgrade`/`BaseItemId`) and `WeaponAbilityModel` (382, text keys only; rule text is in the localization). `tools/asset_import/import_weapon_data.py` (step 4 of `import_all.py`, no Godot needed) writes `user://weapon_data/weapons.json` (all fields minus curves, references resolved to `_id`s) and `localization_en.json` (1140 `WEAPON*` texts) for the user's own install; nothing is committed. **Wired into the model (2026-10-10)** - `WeaponData` (`scripts/WeaponData.gd`, static, reads the export from `user://weapon_data/`) maps our weapon TYPES (`WeaponCatalog.HERO_WEAPON_TYPES`: each hero's Weapon 1 / Weapon 2 slot is fixed to a type) to the game's weapon model (`TYPE_TO_GAME_WEAPON`, e.g. Gloves = Clawed Gauntlet, War Bell = Warbell, Wand = Wand of Winds; Spear/Dual Blades are mapped too but no hero has them). **A weapon part card has three parts**: **A = the weapon itself** (name, `Damage`, damage-type `Traits`, its own ability; `WeaponCatalog.weapons_of_type()` returns every A part - base and upgraded `+` - as a `Weapon`, with the new `ability_name`/`ability_text` shown in the weapon-choice screen), and **B (guard/haft) and C (hilt/pommel) = the two second-level parts**, which are exactly our two attachment slots: `WeaponData.attachments_for_type()` returns them as `WeaponAttachment`s with `part_slot` "B"/"C" and their ability text (chance 0 - information for the table, the engine doesn't apply it; the starter B0/C0 parts have no ability and count as "none"). `WeaponCatalog.weapons_of_type()` uses the real data when the export exists and falls back to the invented placeholder weapons otherwise. **The invented attachments are gone (2026-10-10)**: `AttachmentCatalog` is now only the real B/C parts (no export = no attachments), and an attachment is identified by its game part id (`WeaponAttachment.part_id`, e.g. `WEAPON_PART_B_SWORD_1`; display names aren't unique - "Spiked Grip") - `CampaignOffer.attachment` and `CampaignState.owned_attachments` hold part ids, the campaign editor's offer picker lists all 240 as "Name (Sword, part B)" (`AttachmentCatalog.label()`), and the embark pickers only offer the owned ones inside a campaign. Campaign files saved with the old invented attachment names show "(unknown)" and are flagged in the Problems list (no migration). `WeaponAttachment` lost the old invented chance/condition mechanism; it now holds the part's real `chance` (see below). the embark loadout has a "Part B" and a "Part C" picker per weapon (tooltip = rule text). `Traits` -> `Vulnerability.Kind`: 0 crush, 1 slash, 2 pierce, 4 wind (Wing Blade+), 6 earth (Rebound Hammer+), 7 light (Ancestral Blade), 8 SHADOW = new `Vulnerability.Kind.UMBROS` (Relentless Gauntlet+), 9 LIFE = new `VIGOS` (Dragonsbane+) 10 dead (Life-Drinking Gauntlet+) 3 fire (Sunburst+) and 11 DECAY = new `TOXOS` (Warping Wand+) are CONFIRMED; 5 water (Ice Storm) - so every game damage number is now confirmed; Fortunos (luck) is a game icon that does not apply to weapons, so it is not a kind of ours. Umbros, Vigos and Toxos got generated placeholder icons (`models/icons/damage_<kind>.png`) mapped to `Icons_<Kind>` in `OfficialAssetMap` (re-run the asset import to fetch the real one); 9-11 (Hungry, Dragonsbane, Life Drinking, Warping) have no kind of ours and are skipped. Reach/range: the game data only says melee/reach/ranged (`RangeApproximation` per weapon type); a real distance is NOT in anything we can read (searched all MonoBehaviours for range fields - only monsters have `Range` -, the localization, the part pictures and the weapon display prefabs), so ranged weapons get 4 (`WeaponData.RANGED_RANGE`) with a hand-kept exception table `RANGE_BY_PART` (Oakroot Wand 5, the non-upgraded True Aim Crossbow 3, the non-upgraded Dualpower Crossbow 3, Elfweave and Kickback Crossbow 3 (both versions), the upgraded Longsight Crossbow 5, Rune of Blades 3, the non-upgraded Sunburst rune 3). Add more exceptions there as they are found. **Runes (2026-10-10)**: the 6 global weapons (Dragonsbane, Grasp of Fear, Ice Storm, Lightning Strike, Rune of Blades, Sunburst) belong to no hero and have their B and C part FIXED (not chosen): `WeaponData.runes()` returns each (base, then the `+` A versions) as a `Weapon` with its two fixed parts already in `attachments`; Rune of Blades has range 3 (`RANGE_BY_PART`), Dragonsbane is a reach poleaxe. **Weapon part abilities, B and C (2026-10-10)** - part A is NOT calculated by the app: the table enters the successes it
rolled (including whatever A added) and marks A's conditions in the combat dialog itself. The app calculates the
abilities of the equipped parts B and C (`PartEffectRunner`, `scripts/PartEffectRunner.gd`). Per attack, after the roll is
confirmed: (1) `plan()` - each part rolls its real `Chance` (the ability's own value in the game data, `WeaponAttachment.
chance`; the "+" side has its own; +10 points against a Dazed monster, the existing Dazed rule, also when an earlier part
made it Dazed; a part flagged `always_if_weak` - Biting Tail - always triggers when the monster is weak to the attack)
and the triggered parts, B then C, apply the effects that change the attack (extra conditions, damage types, weapon
damage, successes, weakness bonus, defense, new weaknesses); questions about the hero (injury, fatigue) and a choice of
another monster are asked here (the combat view is paused for them, `PlayerDialog.pause_combat_view()`); (2)
`MissionRuntime.resolve_attack(..., modifiers)` works the damage out (new `modifiers`: extra damage types, damage delta,
doubling, extra successes, weakness bonus extra, ignore defense; the defense roll uses `RuntimeMonster.effective_defense()`);
(3) `finish()` applies what comes after the damage (direct damage, permanent reductions, spreading statuses...); (4) the
outcome panel lists what the app did per part (`part_lines`), the parts that did not trigger, and "At the table:" with the
full ability text of every triggered part (what the app cannot do - hero cards, healing, positions - the table does; the
text is shown in full even for parts the app handled, so nothing is hidden). Later parts see the state the earlier ones
left (conditions, damage types), and "already <condition>" / "for each status" use the monster as it is after part A's
conditions. **What each part does** is data: `data/weapon_part_effects.json` (77 parts; keyed by the base part id,
`upgraded_effects` for the "+" side when its text differs), generated from the table in `tools/part_effects/
gen_part_effects.py` (needs the weapon-data export only to turn part names into ids) - 15 effect kinds, each written from
the ability text. A part with no entry just shows its text. **New state**: `MonsterArchetype.tags` ("Large", "Uthuk",
"Dragonkind", "Dragon" - spelled like the ability texts, free text edited in the monster template editor, merged into
`RuntimeMonster.tags`), `RuntimeMonster.defense_round_penalty` (cleared when the monster phase ends),
`MissionRuntime.part_trigger_counts` and `affliction_bonus_round` (saved in `SaveGame`). Permanent changes
(`attack_power`, `defense`, new weaknesses) stay on the monster until it dies. Verified with a scene test against the
real parts (conditions, damage types, weapon damage, successes, weakness, counters, execute, strip/spread, copy, defense
round, forced trigger, immunity, and the question paths with a stub dialog); the dialog flow in a running Player was
not run.
**Read with an interpretation (check these)**: "Increase weaknesses damage by N" adds N to the weakness bonus only when
the attack has one; "doubled" doubles the weapon's own damage before bonuses are added; "becomes weak" sticks, adds the
weakness to the monster and reveals it; "random status" picks distinct conditions the monster neither has nor is immune
to; Leonx Offhand counts other live monsters with MORE CURRENT hitpoints than the target; "the same damage" is what
the attack dealt to the target after the defense roll; "each enemy" includes the target (it gets the condition before the
damage, the others after); direct damage ignores defense and weakness (like `damage_monster()`); the "every 5th time"
counter is per card (base part id) per mission and counts the current trigger; Silken String's "less than 7" is checked
after the damage; Nightsky Wrap asks for the fatigue number; "Spiked Grip+/Cruel Bracers+: if no statuses, apply a
random status" is decided after the per-status damage is counted; Thrumming String's receiver is a random other
monster (immunity is reported).
**Loot parts (2026-10-10)**: Forgik Haft, Shadow-Weave Gloves and Goldbloom Lacing ("the enemy drops a small amount of loot", same text on the "+" side) use the new `drop_loot` effect (post phase): while the enemy is still alive it drops `n` = 1 random material unit NOW (`MissionRuntime.drop_loot()`; goes to `collected_loot` like a defeat's loot and is taken off the monster so a later defeat doesn't give it twice); if the hit defeats it, everything dropped anyway. **Interpretation to check: "small amount" = 1 material.** Salvager Haft ("if the enemy is defeated, gain more loot", "significantly more" on the "+" side) uses `loot_times` (judged after every other effect, only if the enemy ends up defeated): the loot counts x2 (base) / x3 (+) - `MissionRuntime.multiply_loot()` hands the remaining loot over again `n - 1` times, **for GOLD and the COMMON materials only, not the essences** (they are worth 5-6x as much). **Amounts given by the user (2x / 3x).** A loot item can carry gold (`LootItem.gold`, "Gold" spin in the template editor): it is kept under the key `LootMaterials.GOLD` in `collected_loot` and paid to the campaign's gold when the mission is won (`CampaignState._take_loot()`); the drop parts (Forgik etc.) drop materials only.
**Message parts (2026-10-10)**: Tinker's Grip, Mothwing Ornament and Duskstrike Belt (they involve positions, contractions, companions and umbra tokens, which the app doesn't track) use the `message` effect: when the part triggers a dialog tells the table "<part> triggered!" with the ability text; the players check whether it applies and carry it out themselves (a condition can be applied from the monster screen or on the board). Their text is then not repeated under "At the table:" in the outcome. Compile-checked only. The companion / umbra token / contraption pieces themselves are NOT modelled (see Hero-specific board pieces).
**Decided and implemented (2026-10-10, rules given by the user)**: Eastrider Guard = weapon damage +50% (+100% on "+"), rounded down, only if the monster has not been attacked by a hero yet this round (`RuntimeMonster.attacked_this_round`, set by `resolve_attack()`, cleared when the monster phase ends); Watchtower Haft = flat extra damage of half the round number (the full round number on "+"), rounded down, added to the attack before the defense roll (`modifiers.bonus_damage`); Roiling Haft = every enemy (target included) takes direct damage equal to how often the part has triggered, the current trigger counts; Wildbloom Belt = after the attack, half the enemies in play rounded UP, picked at random, take 10 (15) direct damage; Excoriation = direct damage of 25% of the target's CURRENT hitpoints (after the attack's damage), rounded down, and a dialog tells the attacker to scar 1 card; Drakewing Gloves = max hitpoints -10% (reduction rounded up, min 1), current hitpoints only drop if above the new maximum; Shadowstone Bracers = for the rest of the round (`shadowed_heroes`, cleared with the monster phase) half the time the monster's target pick of that hero moves to another hero (`MonsterTargeting.choose_target()`), the "+" also tells the hero to shift 1; Remembrance Hilt = `MissionRuntime.wound_health_override` (1, or 4 on "+"): the first wound reported after it triggers shows "set health to N instead" and clears it; it is also cleared when the monster phase ends (saved in `SaveGame`); a "dragon" tag counts as "dragonkind" (`RuntimeMonster.has_tag()`), "dragon" only matches a dragon. Inventor's Haft and Majestic Haft use the `message` effect (see Message parts). Tested headlessly (damage numbers, trigger counts, half-the-enemies, percent health, max health, targeting ~25% for a shadowed hero out of two, tag matching, round reset, dict round trip); the dialogs are not seen.
**Magpie's Grip (2026-10-10)**: when it triggers a dialog tells the hero to equip a random consumable ("potion") - picked from the game's consumables in the user's item export (`ItemData.random_consumable()`, `user://item_data/`; 24 base, an upgraded "+" one on the "+" side; hero limits ignored as the user said "just pick a random one"); without the export it only shows the ability text. Consumables are NOT tracked by the app (the table equips it). Compile-checked and the lookup run against the real export; the dialog not seen.
**Defense abilities, step 1 (2026-10-10)**: `MonsterAbility.game_key` (a game defense key, e.g. `ENEMY_DEFEND_GOLEM`; the template editor's defense ability rows have a "Game ability" picker listing the 50 abilities with text found in the user's export, `ItemData.defense_abilities()`), `shown_text()` / `shows_after_attack()`. `RuntimeMonster.defense_ability_text(after)` joins the texts; `PlayerInteractionController.attack()` puts them in the combat view's ability box (cfg `ability_text`) while attacking, or in the outcome (`post_cfg`, `CombatView.show_outcome()` updates the box) when the game's `ShowDefenseAfterAttack` says so. Nothing is automated yet - the text is shown to the table (step 2 = app-side behaviours). **Spiral Bolts** sets `RuntimeMonster.defense_ability_off` (1 = deactivated for the next attack, 2 = until the end of the round on "+"; cleared when the monster phase ends, saved), the ability box then says "Defense ability deactivated."; **Star Metal Offhand+** also ignores the ability in that attack (part line; nothing is automated yet so it only tells). Verified headlessly (50 abilities load, cleaned texts "[damage]"/"[success]" icons, text split before/after, dict round trip, editor builds); the combat view box and the picker not seen.
**Defense abilities, step 2 (2026-10-10)**: `DefenseRules` (`scripts/DefenseRules.gd`, a hand-written table keyed by game defense key; the texts stay in the user's export) = what the app carries out itself, all skipped while the ability is deactivated (`modifiers.defense_ability_active`, set by `PartEffectRunner.Plan.ability_active`): status immunities (`RuntimeMonster.is_condition_immune()` / `all_condition_immunities()` replace direct `condition_immunities` checks), `defense_after` (+1 after EVERY attack until the monster phase ends: Shadowstep, Golem, Golem Baronial (+1 to one random other enemy too), Runebound, Navoth +2; Vampire / Named Vampire -1 per attack, reset when the monster phase ends), Doomcaller (after every attack one random stat of damage/defense/range/speed +1 until round end: `damage_round_bonus`/`defense_round_bonus`/`range_round_bonus`/`speed_round_bonus`), Berserker Anger (damage +1 for good after every attack on it), Salamander (defense +2 during an attack when no damage type of the attack is a weakness), Rune Zealot (no damage from slash), Specter (B/C part chance x0.5, Runemarked x0), Mercenary Duelist (targets the last attacker first), **once only, the first time it is attacked** (`defense_ability_fired`): Animus defense +1 for good, Zealot Martyr (a random enemy, itself included, adds 2 damage to its next activation: `next_activation_damage`, shown in and used up by that monster's next attack dialog), Crimson Zealot Sacrifice (a random OTHER enemy recovers 10% of its max health, rounded down, min 1, and adds 2 damage), Boss Zealot (a random enemy becomes afflicted and adds 3). The outcome lists these as "Defense ability: ..." lines. Effective defense is shown in the combat view. Effects clear with `end_monster_phase_conditions()`. Tested headlessly for each rule (Golem x2 attacks = defense +2, deactivated = immunity and bonus stop, Vampire -1 per attack, Berserker +1, Salamander, Rune Zealot slash 0 damage, Sacrifice once, Doomcaller random stat, Specter factors, Duelist, reset, save round trip); the dialogs/combat view not seen. **TODO: Martyr / Sacrifice timing** - the game data does not say when they fire (we fire once at the first attack on the monster; the user thinks Martyr = a random monster does +2 damage in the monster phase, Sacrifice can happen in the hero phase, "not sure exactly") - revisit.
**Activation abilities, step 4 (2026-10-10)**: the base template's existing "Attack abilities" rows now have the same "Game ability" picker as the defense ones (`ItemData.attack_abilities()`: the 36 `ENEMY_ACTIVATION_*` texts that read "Name: what it does", from the user's export; `import_item_data.py` now also exports the `ENEMY_ACTIVATION_` texts). `MonsterAbility.shown_text(monster, hero, level)` fills the placeholders (`ItemData.fill_activation()`): `{0}` = the monster, `{1}` = the target hero, except (decided with the user) Mend / Stitched `{1}` = 3 x the monster's level (health recovered), Undeath `{0}` = 5 x level (percent) and `{1}` = the monster, the Levirax texts `{0}` = the target hero. The monster attack dialog (`MissionPlayer._monster_attack()`) lists these texts per attack (built inside the attack loop now that the hero is known), with the old behaviour suffix. Text only - nothing is automated (the user asked for none; Mend's heal could be). Not seen in a running Player.
**Step 6: tactics and the Time passes step (2026-10-10)**: `MonsterTactic` (`scripts/MonsterTactic.gd`: name, speed, damage offset (the tactic's Damage minus the normal activation's, added to the monster's level damage), range, own hint / activation texts that win over the game's keys `hint_key` / `activation_key` / `pass_key` / `fail_key` / `reaction_key` / `time_passes_key`) on a BASE template (`MonsterArchetype.tactics`, "Tactics" list in the editor, filled by "Import the game's monsters..." from the manual activations: 178 tactics over the 63 templates, key patterns tried: `<id>_HINT`, `<id>_ACTIVATION`, `ENEMY_ACTIVATION_<family>_<name>`, `_PASS/_FAIL`, `_PREEMPTIVE_DEFENSE`, `TACTIC_PHASE_DESCRIPTION_<name>`; `import_item_data.py` now exports every `*TACTIC*` text; placeholders by `ItemData.fill_tactic()`: an index written "the {N}" = the monster, the lowest other = the hero, the rest "[number]"). Flow in `MissionPlayer._run_darkness_and_loop()`: (1) **Time passes** (`_run_time_passes()`, right after the Monster Phase banner): a dialog "Resolve infection and terror. Each hero may discard 1 fatigue." - the game's own wording from a prepared tactic (Dark Prayer: 0 fatigue) replaces it, `MissionRuntime.time_passes_notes` lets abilities add lines (shown once) - the user's design; (2) the monsters act as before; a monster with a PREPARED tactic does it instead of its normal activation (`_monster_tactic()`: same dialog with the tactic's speed/range/damage and activation text, afterwards - when the tactic has a test - "Did <hero> pass the test?" and the pass or fail text); (3) **Tactics** (`_run_tactics_step()`, last step): unless a tactic is already waiting, ONE random monster with tactics that is not Confused prepares a random one (`RuntimeMonster.prepared_tactic`, saved) and the table gets its HINT in a "Tactics" dialog (never the tactic's name); while it is prepared `RuntimeMonster.tactic_reaction_text()` (the game's "preemptive defense") joins the defense ability text in the combat view. The tests in tactics (Zealot Incantation, Bandit Shatter, Reanimate Rattle Cry) are a plain yes/no pass/fail question (the required number is not in the data: "[number]"). Rules chosen by the user: random monster, one per round, replaces the normal activation, damage = the same rule as normal. Imported and tested headlessly (text filling, test/time/reaction keys found, editor builds); the dialogs/flow not run in a Player. **Tactic placeholders (2026-11-22)**: `ItemData.fill_tactic(text, monster, hero, key, number, damage)` - the usual rule ("the {N}" = monster, lowest other index = hero, the rest a number) is overridden per text by `ItemData.TACTIC_SLOTS` (Bubble Trouble hint {0} = the Fae; Deep Breath {1} dropped, {2} = number; Riposte reactions and Golem Tantrum {N} = the tactic damage; Zealot Incantation {1} = number; Harbinger Acid Belch, Specter Amalgamate continue, Parry trigger), checked against the English text. A number the data does not give comes from `MonsterTactic.number` (0 = not set, shows "[number]"; saved in `to_dict()`, so in the library signature and synced to missions), edited as "Number" in the template editor's tactic row, which only appears when `MonsterTactic.needs_number()` (Incantation = the test's difficulty, Deep Breath = cards to terrify, for the imported templates). The text methods take the tactic damage (`MissionPlayer` passes the dialog's damage, `RuntimeMonster.tactic_reaction_text()` its attack power + offset). Headless-checked on the real library; existing templates show "[number]" until a number is set.
**Step 5: the game's monsters as base templates (2026-10-10)**: `tools/asset_import/import_monster_data.py` (step 6 of `import_all.py`) writes `user://monster_data/monsters.json` (per enemy: name, family type, size, ALL tiers - 7-8 of them, not 3 -, activations with speed/damage/range/range type/ability text key, weaknesses, resistance, defense key, loot); the template editor's **"Import the game's monsters..."** button (`MonsterGameImport.run()`) builds one BASE template per activation of every non-story enemy of the families we have figures for (63 templates; a second activation = "Ranged X" when it is ranged, else "X (2)"; a name already used in the batch gets the enemy id added), never overwriting an existing template, and shows/stores a report (`user://monster_data/import_report.txt`: created, skipped because they exist, created without an activation ability text). Mapping decided with the user: tier N = level N row of the hitpoints / defense / attack tables, attack damage = the activation's Damage + the tier's BaseAttack, speed from the activation (one row for all levels), range = the activation's Range when its range type is not 0, weaknesses = entries `[v, 1, 0]` and the resistance = `[v, -1, 2]` (v = the weapon damage-type numbers, user-confirmed), the defense ability and the activation's ability text as game-key abilities, tag "Large" for size 2, loot from the loot tables. Immunities (bitmask, only partly decoded) and the trait bitmasks are NOT imported (the defense abilities give the immunities; tags by hand). Activation ability texts are found by trying the activation id, then without its trailing `_N`. Family numbers: 0 berserker, 1 bandit, 2 zealot, 3 golem, 4 fae, 5 wolf, 6 specter, 7 wight, 8 harbinger, 9 centurion, 10 blood sister, 11 doomcaller, 12 dragons (skipped, no figure), 13 salamander, 14 vampire, 15 reanimate, 16 legionnaire (Viper), 17 mercenary. Tested by building the 63 templates headlessly (values for Wolf, Zealot, Centurion, Animus, Vampire + Ranged Vampire); nothing was saved to the library yet, the button was not clicked.
**Activation abilities that the app carries out (2026-10-10)**: `ActivationRules` (`scripts/ActivationRules.gd`, table keyed by the game's activation key) applied once at the start of a monster's activation in `MissionPlayer._monster_attack()` (not when it is Confused), the results shown in the attack dialog as "Activation: ...": Mend (`ENEMY_ACTIVATION_ZEALOT_BASIC`) heals level x 3, Stitched (`..._ZEALOT_DREAD_BASIC`) the same and removes all its statuses, Undeath (`..._WIGHT_BASIC_2`) heals (level x 5)% of its max health (rounded down, min 1) - the numbers are the user's choice, the texts have none (the user's note "undeath skilk level x 5" was read as level x 5 percent); Furious Sentinel (`..._GOLEM_RAGESTONE_1`) damage +1 for good at every activation; Bloodlust (`..._BERSERKER_BASIC`): after its first attack the table is asked "Can X attack a second hero?" and a yes gives a second attack on a DIFFERENT hero. Tested headlessly (heal amounts, statuses cleared, permanent damage); the dialog flow not run in a Player. The other 31 activation texts stay text for the table.
**On defeat text (2026-10-10, step 3, kept simple on purpose)**: a BASE template has a free text `defeat_text` ("On defeat text" box in the template editor, `{name}` = the monster's name; nothing taken over from the game's ~30 defeat texts, which are mostly boss story text and hero consequences - see the notes). `MonsterTemplate.resolve()` -> `RuntimeMonster.defeat_text` (saved); `MissionRuntime.monster_defeated` (emitted by `release_monster()`, i.e. every way a monster is defeated) -> `MissionPlayer._on_monster_defeated()` waits until no dialog has been open for 3 frames (so the combat outcome is closed first) and shows a "Defeated" dialog for EVERY defeated monster (2026-10-11): "<name> has been defeated.", "Loot for the party: ..." (everything the monster dropped, collected from `MissionRuntime.loot_collected` in `MissionPlayer._loot_notes`, incl. an early drop of a weapon part and a Salvager Haft bonus) and, when its base template has one, the on defeat text; several in a row one after the other. The affliction dialog no longer repeats the loot. Not seen in a running Player.
**Not implemented - waiting**: nothing in the weapon part list; defense ability behaviours (step 2), defeat texts (step 3), activation abilities (step 4), real tier numbers (step 5), tactics (step 6).
**Table only, by design**: everything about hero cards (prepare, focus, shroud, flip, stress, scar, fatigue), healing,
shifting / placing heroes, moving enemies, token swaps (Inscribed Haft, Engraved Haft), and chained attacks (Nightlace
String, Reloading Stock, Cobrastrike Belt, Triumphant Hilt, Hawk-Cry Arrow) - the ability text is shown when the part
triggers. **Cards, not versions (2026-10-10)**: a weapon (or B/C part, rune) and its upgraded "+" side are ONE physical card. `WeaponData.weapons_for_type()/attachments_for_type()/runes()` and `AttachmentCatalog.for_weapon()/WeaponCatalog.weapons_of_type()` return BASE versions only unless `include_upgrades = true`; `WeaponData.upgraded_weapon()/upgraded_attachment()` give the "+" side (`Weapon.base_part_id` = the card's base id, used for ownership and rune uniqueness). Embark: in a **campaign** (`restrict_to_owned`) the pickers list the cards and a read-only "+" box next to each picker (weapon, part B, part C) shows whether that card is UPGRADED - the campaign decides (see below), the table cannot flip it; in a **plain mission** everything is listed (base and +, no boxes) so the table can use whatever it wants. A rune held by one hero is greyed out (disabled) in every other picker until that slot picks something else (`_refresh_rune_availability()`; replaces the old reset-the-later-picker behaviour). **Campaign starting set (2026-10-10)**: a campaign setting - `Campaign.starting_weapons / starting_attachments / starting_runes` (base part ids): what the party owns at mission 0, copied into `CampaignState.owned_weapons / owned_attachments / owned_runes` when a new game starts (`ensure_started()`). Edited with the campaign editor's **"Starting equipment…"** button (`StartingSetDialog`: checkboxes per weapon type, B/C parts, runes; "Fill with the basic set" ticks the first card of every hero type). `Campaign.starting_set_problems()` lists a Problems line for every hero weapon type (`WeaponData.hero_types()`, 10 of them) without a starting weapon - every hero needs at least one for Weapon 1 and 2 (existing campaigns show these until they get a set; no migration). In a campaign the embark weapon pickers now list only OWNED weapon cards (`EmbarkDialog.owned_weapons`; if none of a type is owned everything of that type stays offered so the mission stays playable); shop offers can give a weapon card too (`CampaignOffer.weapon`, "Weapon card:" picker, shown in the shop and as "Owned weapons"). Verified: problems/basic set/state init in a headless run, scenes load clean; dialog and embark UI not seen. **Part pictures (2026-10-10)**: `Weapon.icon_path` / `WeaponAttachment.icon_path` hold the part's game icon path (`TextureAssetPath`); `WeaponData.icon_for()` loads the picture from the user's export (`user://weapon_data/images/`, lower case, without `d3/`; cached; null when missing) and `EmbarkDialog._add_item()` shows it in the weapon and part pickers (28 px on the button, 48 px in the list - tune `icon_max_width` after a look). All 374 weapons/parts/runes resolve to a picture. Not shown elsewhere yet (weapon-choice screen, starting set dialog, shop). **Upgraded cards (2026-10-10)**: which cards are flipped to their "+" side is campaign progress: `Campaign.starting_upgrades` (the starting set dialog has a "+" box next to every ticked card, enabled only while it is owned) -> `CampaignState.upgraded_cards` (base ids, permanent); a shop offer marked "Upgraded (+)" (`CampaignOffer.upgraded`, box next to the "Weapon card:" picker) adds the card(s) it gives to `upgraded_cards` - buying one for an owned card upgrades it. Embark (`EmbarkDialog.upgraded_cards`) ticks the read-only "+" boxes from that list and `ask_loadouts()` hands out the upgraded side. Verified compile/scene load only. **Runes in play (2026-10-10)**: a rune is a replacement for Weapon 1 or Weapon 2 of ANY hero (the user's rule) - `EmbarkDialog.ask_loadouts()` appends the runes to every weapon slot's picker after the type's own weapons ("Rune: Ice Storm (damage 2, ...)", tooltip = ability + fixed B/C parts); picking one resets and disables that slot's Part B/C pickers (they are fixed, already in `Weapon.attachments`), and a rune can only be in one hero's hands (`_keep_runes_distinct()`, a later duplicate goes back to the first weapon). `Weapon` gained `part_id` (all real weapons) and `is_rune`; the weapon-choice subtitle says "Rune - ..." and a rune in slot N still shows the hero's Weapon N art (the slot position decides the art). **Campaign**: `CampaignOffer.rune` (A part id, picker "Rune: ..." next to the attachment picker in the shop editor), `CampaignState.owned_runes`, `EmbarkDialog.owned_runes` - inside a campaign only owned runes are offered, outside one all 12. Rune B/C abilities are applied by the part effect system below. Verified: scenes load clean; the embark UI itself was not run. The data also holds crafting recipes (`RECIPE_WEAPON_PART_*` MonoBehaviours, materials/costs per part) - not exported yet, a candidate for the campaign shop prices. Rule markup is cleaned (term icons become "[fatigue]", "[success]"...). Not done: the real abilities are not applied by the engine, unique parts (Ancestral Blade) are not treated specially, rune/global weapons are not used, saved games embed the weapons as they were. Verified: ran against the real export (sword/warhammer/wand/gloves lists, sword B and C parts); the embark picker UI is compile-checked only. It also exports every weapon image (427 PNGs, ~13 MB total: part icon / armory / promo pictures and the part icon sheet) to `weapon_data/images/weapon parts/<weapon>/<part>/...`, the game's container path minus `assets/d3/` and lower case (a part's `TextureAssetPath`/`ArmoryAssetPath`/`PromoAssetPath` match it case-insensitively). Weapon 3D display prefabs are not exported (hero weapon meshes come from `import_hero_meshes.py`). Verified: ran against the real install (18/410/382/1140 + 427 images), references resolve.

**Gender prefix for throwaway voices (2026-10-08)** - a throwaway character (or a character set to Random) whose name starts with a capital **M** gets a male voice, one starting with **F** a female voice (`MGuard`, `FInnkeeper`); any other name any voice. `NarratorVoices.gender()` reads it from the label ("man", "woman", "(F)"; accent voices that don't say have none); if no voice of that gender is available the old order applies. The rule is literal, so names such as Mary or Frank follow their first letter too. Compile-checked only.

**Narrative chapters (2026-10-07)** - "a chapter that is not a long mission: background story with questions". `CampaignChapter.is_narrative` + `steps: Array[NarrativeStep]`
(`text`, optional `question`, `answers: Array[NarrativeAnswer]` = `text`, optional `reply`, `effects`). **Answers reach the campaign through the effects of the chosen answer**
(Set Variable / Math over the campaign variables, the same effect rows as win/lose effects) - no mission variable bridge needed. Player (`CampaignPlayer._play_narrative()`): the
mission player's own `PlayerDialog` is reused (added as a child; voice answers come with it): a step without answers = a story page (`ask_narrative`), with answers =
`ask_choice(text + question, answers, [], allow_cancel = false)` (new `allow_cancel` parameter), then the optional reply. The chosen answers' effects are applied TOGETHER at the end
(quitting halfway changes nothing, and a later step can't depend on an earlier answer yet), what was read and chosen goes in the campaign log, and the chapter counts as won
(`apply_result`, so XP/gold/materials, win effects and links work as for a mission; lose effects/mission links don't apply). Editor: a "Type" picker (Mission / Narrative) in the
chapter panel; narrative = a steps editor (text, question, answers with reply and "Choosing it sets:" effects, reorder/delete) instead of the mission picker and mission variable
mappings; `CampaignAct.problems()` flags a narrative without steps or an answer without text. **On the map a narrative chapter is a speech bubble instead of a round pin**
(editor and player) so players know it is a short Q&A. **Conditions and early end (2026-10-07)**: `NarrativeStep.conditions` (step shown only while they hold) and `NarrativeAnswer.conditions` (answer offered only while they hold; a step
whose answers are all unavailable is shown as a plain page), both over the campaign variables INCLUDING what was answered earlier in the same story (the player applies the chosen
effects to a scratch copy of the save while reading, `CampaignState.duplicate(true)`, and to the real save at the end); `NarrativeAnswer.ends_narrative` ("Ends the story") skips every
step after it. Editor: shared `_build_conditions_section()` (also used by side quests). Not built: showing variables in the text (`$1` like the mission message effect), narrative side quests. Headless-checked (editor panel builds, a scripted play-through sets the variable, completes the chapter and logs it).

**Story window layout (2026-10-17)**: it now covers the whole game window (`_show_full_screen()`: borderless, unresizable, at 0,0, sized to `root.get_visible_rect()` - NOT `root.size`: with the project's stretch mode `canvas_items` a maximized 1920x1080 window is a 1152x648 area for embedded windows, and sizing to the pixels pushed the buttons off screen; follows `size_changed`); the step's Move up / Move down / Delete step buttons live in a fixed `_header` ABOVE the scrolling detail (so they never fall off; banner titles clip with an ellipsis instead of pushing buttons away); the condition and effect rows from `EffectEditor` (`build_condition_row` / `build_effect_row`) are `HFlowContainer`s now (they wrap instead of running off the right - this affects every dialog that uses them), the detail scrolls sideways only if something is still wider. Measured in a real 1100x650 window: header buttons end at 1092, the answer's delete button inside the scroll area; not looked at on screen.

**Full-screen story editor (2026-10-08)** - the narrative steps no longer live in the cramped side panel: the chapter panel shows "Story: N step(s), M answer(s)" and an "Edit story…" button opening `NarrativeWindow` (`scripts/NarrativeWindow.gd`, ~97% of the screen, non-exclusive so the dialogs the condition/effect rows open still work). Left: the list of steps (summary, `?N` = answers, selected one marked); right: the selected step under clear headings - a coloured STEP banner (move up/down, delete), then numbered sections "1 · Story", "2 · Question" (+ the voices legend), "3 · Show this step only when…", "4 · Answers"; every answer is a framed block with its own ANSWER banner and sub-headings (what the players choose, reply + legend, offered only when…, choosing it… with the effects and "Ends the story"). Reuses the campaign editor's own condition/effect rows via callables (`_build_conditions_section()`/`_build_effects_section()` gained a `rebuild` callable and an optional heading; creating a variable there refreshes the window). The campaign editor hides the window when the selection or the campaign changes (undo/redo) and refreshes it when something it shows changes (characters). Compile-checked only, not seen.

**Branching: "Go to step" (2026-10-08)** - an answer can continue the story elsewhere. `NarrativeStep.id` (from `CampaignChapter.new_step_id()`, never reused; `ensure_step_ids()` gives older steps one when the story editor opens) and `NarrativeAnswer.goto_step_id`; the editor's "After this answer" picker per answer: Continue with the next step / Go to step… (+ target) / End the story (`ends_narrative`; never both). `CampaignPlayer._play_narrative()` is now a position loop: after the answer (and reply) it jumps to the target step (conditions of the target still apply; a skipped step moves on to the next one), loops are allowed but capped at `MAX_NARRATIVE_STEPS` (200) shown steps. Deleting a step resets answers that pointed at it; `CampaignAct.problems()` flags a dangling target. Chosen effects of a revisited answer apply again. Compile-checked only.

**Spell check (2026-10-08)** - "I suck at English": an offline spell checker in the story text boxes (every `TextEdit` set up with `NarrationHighlight.apply()` - story, question, answer, reply). `SpellChecker` (`scripts/SpellChecker.gd`, static) uses `data/words_en.txt` (121k words: the Hunspell en_US dictionary from wooorm/dictionaries, SCOWL size 60, expanded with its affix rules by a one-off script; licence file `data/words_en.LICENSE.txt`; American spelling, so "colour" is flagged - add it). `export_presets.cfg` include_filter is now `data/*` for the word list to ship. Misspelled words get a red WAVY UNDERLINE (`SpellUnderline`, `scripts/SpellUnderline.gd`: a transparent overlay child of the TextEdit drawing squiggles at `get_rect_at_line_column()` positions, one per visual row for wrapped words, redrawn on text/scroll/resize; a Godot highlighter can only colour text, and colouring red clashed with the character colours - so the highlighter doesn't touch spelling); the text box's right-click menu gets up to six suggestions (edit distance 1, then 2, in the word's capitalisation) and "Add to the dictionary" (saved in `user://spelling/custom_words.txt`). It skips tag names, ALL CAPS, words touching digits, capitalised words in the middle of a sentence (assumed names), and always accepts character and hero names. Spelling only - no grammar. Checked on a sample line (waht -> what, buisness -> business, recieve -> receive); the menu and colours are not seen. Not covered: single-line fields (the mission Show Message line, titles).

**Fan-out / fan-in (2026-10-07)**: links alone make the targets playable as soon as ONE incoming link is followed, so a join (1 -> 2 and 3 in any order -> 4) needs `CampaignChapter.wait_for_all` ("Wait for all chapters that lead here" in the editor): a link into it is only followed once every chapter of the act linking to it (`CampaignAct.predecessors()`) is won (`CampaignState._predecessors_done()`). Opt-in (the default is "the first link followed opens it"); `CampaignAct.problems()` flags a join whose predecessor is unreachable. Headless-checked with the 4-chapter case.

**Choice (xor) (2026-10-07)**: `CampaignChapter.exclusive_links` ("Its links are a choice") - once the party has won one chapter a choice chapter linked to, the others it opened close for good (`CampaignState._close_alternatives()`, run after a win; stateless - derived from the completed chapters). 1 -> 2 xor 3 -> 4 = a choice on 1 and a plain (not `wait_for_all`) link from 2 and 3 into 4. A `wait_for_all` join ignores predecessors a choice has closed (`_is_closed()`), so the two can be mixed safely and the join opens once the branch that was taken is won. Headless-checked.

**Join / choice markers (2026-10-07)**: in the editor the map pins carry a small "ALL" tag (waits for all) and "XOR" tag (links are a choice) (`CampaignMapView._draw_badge()`, not in the player), and the chapter panel only offers "Wait for all..." where 2+ chapters link into it and "Its links are a choice" where it has 2+ links (a ticked box always stays visible so it can be unticked). Headless-checked; look not seen.

**Delete confirmations (2026-10-07)**: deleting a chapter or removing an act asks first (`CampaignEditor._confirm()`, one shared `ConfirmationDialog`); side quests and places still delete immediately. Also fixed: removing the last act no longer errors (an untyped `[]` in a ternary was assigned to the typed `side_quests` array - `_no_quests()`).

**Experience counter (2026-10-07, replaces the first "hero model")** - the game has no real XP system and no modelled abilities, so what
carries over between missions is ONE party-wide counter: `CampaignState.experience` (int, default 0). It goes up by the chapter's `reward_xp` (authored per chapter in the editor, default 0 since 2026-10-18 - experience is rare; wins show "no reward" unless they give XP, gold or materials)
for every WON chapter (a loss gives nothing), and an act can force it to a number when it begins (`CampaignAct.start_experience`, -1 = keep;
"levels the board again" - applied by `_begin_act()`, so also at the start of the first act and after the last chapter of the previous one).
It is always visible in the campaign screen's top bar ("XP: N | Gold: ..."), the chapter panel shows the reward, and the result dialog says
"+1 XP (now N)". Nothing reads the counter yet (planned: scaling the missions' monsters). **Removed as obsolete**: `HeroProgression` (XP
thresholds/ability slots), `HeroAbility`, `AbilityCatalog`, `HeroState`, `CampaignHeroesDialog` (the "Heroes..." button), per-hero XP,
`Campaign.progression` and `party_level()` (old campaign files just ignore the removed properties). The campaign
save (`CampaignState`: `campaign_folder`, `current_act`, `completed_chapters`, `available_chapters`, `experience`, `gold`, `materials`,
`owned_attachments`, `purchased_offers`) is stored by `CampaignIO.save_state()`/`load_state(folder, key)` as `user://campaign_saves/<campaign folder>/<save key>.tres` - **several save games per campaign (2026-10-07)**: `CampaignState.save_name` (display name) -> `CampaignIO.save_key()` (file name), `save_keys(folder)`, `delete_state()`; progress is written after every change, so a save game is always resumable; `GameState.campaign_save` carries the key to the Player and back (MissionPlayer reads the owned attachments from that save).
The editor has a "XP when the act begins (-1 = keep)" spin box per act. Compile-checked only (the logic is a counter; not run in a scene).

**Campaign player (2026-10-07)** - main menu **"Campaign"** -> `ui/CampaignPlayer.tscn` (`CampaignPlayer.gd`, built in code): a small **wizard (2026-10-07)** of three pages instead of a menu: **New Campaign** = the LIBRARY, every campaign as a "book" (cover image or a generated dummy cover - a coloured 2:3 panel with the title - over the title) in an `HFlowContainer` grid, a click asks a save game name and starts it; **Load Campaign** = every save game of every campaign (small cover, name, campaign, act, XP, gold, Resume / Delete with confirmation); then the PLAY page (top bar "‹ Main menu", the XP counter and gold; there is no restart - start a new game instead). `GameState.campaign_screen` ("new"/"load") picks the opening page, a finished mission hands its save game back directly; the current act's map (`CampaignMapView` in `read_only` mode: green pin = available, grey
"✓" = won; **only the chapters that can be played now are shown (2026-10-07, "we are in a book")** - not-yet-reached chapters AND passed ones are gone from the map, with no arrows; reading back is what the **Campaign Log** is for) and a side panel for the selected chapter (status, reward, the
story before, "Play this chapter"; the story after once won). Opening a NEW campaign shows the campaign + act intro; an existing one continues its
`CampaignState` (`CampaignIO.load_state()`), which is written after every change. **Playing a chapter**: `GameState.campaign_folder/
campaign_chapter_id` + `current_mission_path` (the mission file in the campaign folder) are set and the normal `MissionPlayer` runs (its embark picks
the heroes and weapons as usual). **When the mission ends** `MissionPlayer._exit_mission()` (called by `_handle_game_over()` with
`{won, roster, chapter_id}`, or with `{}` for Back to Menu = abandoned) stores `GameState.campaign_result` and returns to the campaign screen instead of the
main menu; the screen reopens that campaign, applies the result and clears the context (a mission started from the main menu - Play Mission/Load
Game - clears any campaign context). **Rules** (`CampaignState.apply_result()`, the same logic the screen uses): the party is at a FRONTIER
(`available_chapters`; the start chapter at first). A WIN completes the chapter, raises the XP counter by the chapter's `reward_xp` (default 0) and gives `reward_gold` to the party
(per-chapter field, default 0, set in the editor's chapter panel), and replaces the chapter in the frontier by the targets of its "on win"/
"always" links (several = the table chooses); winning a **finale** (or a chapter with nowhere to go) completes the act and starts the next one, after the
last act the campaign is complete. A LOSS: an "on lose"/"always" link replaces the chapter, otherwise the chapter is simply offered again (no XP/gold on a
loss). A result is ignored for a chapter that is not in the frontier. After a mission the screen tells the outcome: XP/gold, the story
after, act/campaign completion and what is available now. `CampaignAct.problems()` also flags a non-finale chapter
without a way forward on win. **Not built**: the XP counter scaling the monsters, resuming a half-played mission inside a campaign (a mission saved with the Gear menu
loses its campaign context; loading it from the main menu ends at the main menu). (Points of interest, owned attachments and material rewards: see the next paragraph.) Smoke-tested headlessly: the frontier logic (branching, losses with/without links, finale -> next act ->
campaign complete, unknown chapter ignored), the player screen applying a result coming back through `GameState`, the side panel and the heroes dialog;
the full mission -> campaign scene change itself was not run (headless can't play a mission).

**Side quest notices (2026-10-20)**: the result popup after a chapter/side quest lists only the side quests that CAME UP with that result ("New side quest: ...", compared with the quests on offer before; quests already on offer are not repeated); `CampaignState.vanishing_chapter(campaign, quest)` gives the chapter whose win would end a quest's offer (offered at exactly one playable chapter and that chapter's win/any links do not lead to another chapter of the quest; conditions ignored) - unless the quest's `warn_when_ending` (default true, a checkbox in the editor's side quest panel) is off, such a quest gets a red "ENDING" tag on its map star (`CampaignMapView.ending_quest_ids`) and an "Ending soon" line in its panel. Logic run against the real campaign; the tag was not seen on screen.

**Built-in trigger events (2026-11-14)** - besides a prop action's id, a trigger can listen to the game's own events (`MissionRuntime.BUILTIN_EVENTS`: `hero_wounded`, `monster_defeated`; the Triggers editor lists them first as "A hero is wounded" / "A monster is defeated", also usable as an "or" event). `MissionPlayer._apply_wound()` fires `hero_wounded` (with the hero's name for a Test's prompt) after the wound dialog and Horn of Courage, then re-checks the objectives; the third wound ends the game first, so it does not fire it. Headless-checked (a repeating trigger counted two wounds, ignored a defeat); not played in a real mission.

**Built-in variable `party_wounds` (2026-11-14)** - read-only INT in `MissionRuntime.BUILTIN_TYPES`, in every variable picker: the wounds of all heroes added up (`sync_wound_count()` after every wound, a loaded variables state and a resumed save). Usable in conditions, messages and `$N` texts like the other built-ins. "Sneaky creatures that only attack when the party is in bad shape" = a Spawn Monsters effect with Unaware: yes and the wake condition `party_wounds >= N` (the wake conditions are checked at the start of every monster phase and right after a wound, so they wake the moment the wound happens); untick "wake when attacked" if they should stay asleep even when hit. Headless-checked (counts, condition holds at 2, resumed save).

**Monster cards on the side of the map view (2026-11-14, branch `feature/monster-sidebar`)** - like the original game, the Player's map view lists the monsters on the board as cards under the Quest / Threat icons (`MonsterSidebar`, owned by `PlayerHud.monster_sidebar`, fed from `MissionRuntime.monsters_changed` and after a resume; hidden in the monster view and during hero selection). A `MonsterTabCard` is built from the game's own "EnemyTab" art (found in the dump: `EnemyTab_BG` stone, `EnemyTab_Frame`, `EnemyTab_Chip` = the colour bar, `EnemyTab_Level` = the round badge, `EnemyTab_Healthbar`; dummy placeholders in `models/ui/enemytab_*.png`, mapped in `OfficialAssetMap`, so the next "Game assets" import fetches the real ones - they were also copied by hand into this machine's `user://official_assets/`) plus the monster's own `<Monster>_Tab` picture: the chip colour as a bar on the left edge, a health bar along the bottom, the level in the badge, a dimmed picture for an unaware monster; type + chip colour is unique on the board (registry rule), so the card names the figure exactly. Up to `MAX_VISIBLE` (5) cards fit; with more the column SCROLLS with the mouse wheel while the pointer is over it (`_gui_input()`, `scroll_by()`; the column's mouse filter is PASS only while there is something to scroll, so clicks and drops still reach the game below, while the camera - which leaves the wheel alone over a control - does not zoom there): the card in the middle is in front, the ones at the ends lean away and fade on the side where more is hidden, with a small up / down arrow (an automatic rotation was tried first and replaced). **Interaction**: a card is the monster itself - dropping a dragged hero portrait on a card attacks that monster (`PlayerInteractionController.monster_sidebar`, `_end_drag()`; the card under the dragged hero gets a gold outline, `set_hovered()`), and a plain click on a card opens the monster manage dialog (`MissionPlayer._unhandled_input()`), exactly like in the monster view; `MonsterSidebar.monster_at()` is the hit test (scale and turning taken into account). The cards do not take the mouse themselves, so everything else passes through. **Tactic highlight**: a monster with a prepared tactic (`RuntimeMonster.prepared_tactic >= 0`, set / used up in `_run_tactics_step()` / `_monster_tactic()`, which now emit `monsters_changed`) shows the game's ornate `EnemyTab_FrameUnique` frame and a slow red pulse. Rendered in a real 1152x648 window with the real art (4 monsters, 8 monsters at the top and the bottom of the scroll); not seen inside a running mission, the layout of the frame / bar / badge is my guess from one screenshot - tune the constants in `MonsterTabCard` after a look. **Only over the map (2026-11-22)**: `MonsterSidebar.covered_provider` (set by `MissionPlayer._map_covered()`: the combat view `PlayerDialog.combat_view_shown()`, the table setup sheet, the camera calibration page, the embark screen) is checked every frame; the column hides while any of them is up, besides the monster view and hero selection as before.

**Episodic releases: "coming soon" chapters and a feedback link (2026-11-13)** - a campaign can be released episode by episode. `CampaignChapter.coming_soon` (+ `coming_soon_texts` / `coming_soon_text`, a text-only teaser, never a date) announces a chapter that is not made yet: it needs no mission and no way forward (`CampaignAct.problems()` and `SaveUpdater.check()` skip it), shows on the map dimmed with a "SOON" badge (`CampaignMapView`), and in the player its panel shows "Coming soon" + the teaser (or a default "not ready yet" text) and no Play button (`_play()` refuses it as well). When a win only leads to coming-soon chapters the result popup is followed by a "To be continued" notice with their teasers, "your progress is saved, install the new version and update your save game" and a "Send feedback…" button; "Available now" lists playable chapters only. **Author rule: keep the chapter id when the chapter becomes playable in a later release** - a save sitting on it then moves over with the usual `SaveUpdater` (a COPY, originals untouched). `Campaign.feedback_url` (General tab "Feedback link", a red hint when invalid) is opened from the Gear menu ("Send feedback", `CampaignHud.feedback_button`, only shown with a link), the coming-soon panel and the notice; only a plain `https://` address without spaces, at most 300 characters, is ever opened (`Campaign.valid_feedback_url()` / `safe_feedback_url()`, since the campaign is data from somebody else). The release dialog notes how many chapters are coming soon and a bad feedback link. **After installing a newer release from the New game page** (`LibraryPage.package_installed`) `CampaignPlayer` offers to move the save games of the older versions over (`SaveUpdater.saves_to_update()` / `update_all()`: each one checked, blocked ones stay, a summary is shown). Headless-checked (url rules, problems, update check with a save sitting on a coming-soon chapter, the player panel / notice, the editor checkbox + teaser + feedback field); the map badge and the dialogs were not looked at on screen. New texts are `tr()`-wrapped but not translated yet (English fallback).

**Story cards (2026-11-25)** - the game's quest card look (black body, ring-cornered frame with BLACK lines (the user's choice; the game draws them grey), white Cinzel title, orange subtitle, orange button) is shared: `StoryCard` (`scripts/StoryCard.gd`, static) - `build()` -> {root, content} (a NinePatchRect of the game's `9Slice_1`, placeholder `models/ui/card_frame.png`, mapped in `OfficialAssetMap`; the art is one white picture, `frame_texture()` splits it at run time - what survives eroding away the thin lines and is connected to the middle = the dark body, the rest = the lines (`LINE_COLOR`); cached), `title()`, `subtitle()`, `text()`, `heading()`, `button()` / `style_button()` (the monster turn screen's orange `Button1_Small` button; `art_scale` draws a scaled copy of the art - its 9-slice corners alone are ~45 px high - so dialogs use 0.44 (12 pt) and the card's Prepare 0.5 (13 pt); no outline on the letters; `MonsterTurnView._button()` now uses it). **`PlayerDialog` uses it for every in-game text box** (the frame instead of the theme panel, its row buttons orange; the list-style choice answers keep the theme button). **Campaign map**: a chapter or side quest no longer opens the "Chapter" popup but a `QuestCard` (`scripts/QuestCard.gd`, fixed 360 x up to 440, centred, click outside / Esc closes): title, "Main Quest" / "Story" (narrative) / "Side Quest" / "Coming soon", the story before (scrolls), "Reward:" + the reward in light blue, the ending-soon warning, playtest buttons, Read aloud, and the orange **Prepare** (mission) / **Begin** (narrative) button. Places (shops) keep the popup (`_detail_dialog`). `CampaignPlayer._hide_details()` closes both. The game's card also lists required heroes - we have no such data. **Drawing (smooth at any window size)**: frame and buttons are drawn by `CardFrameStyle` (`scripts/CardFrameStyle.gd`, a StyleBox subclass with its own `_draw()`: the 9 pieces of the FULL-resolution, mipmapped art via `RenderingServer.canvas_item_add_texture_rect_region`, corners shrunk by `frame_scale`, `modulate_color` for the button states, canvas filter set to linear-with-mipmaps). A NinePatchRect / StyleBoxTexture draws corners at their pixel size, so smaller corners needed a pre-shrunk picture, which the window's canvas stretch (base 1152x648) blew up again - jagged when maximized (the user's report). `StoryCard.build()` is now a PanelContainer with that style. **Halo** (same day, after "the dialogs still come out bad on the black"): the game's `9Slice_1_Glow` (the same frame 5 art px bigger on every side with a soft light glow outside it; placeholder `models/ui/card_frame_glow.png`, mapped in `OfficialAssetMap`) is drawn first, behind the frame (`CardFrameStyle.glow`, `StoryCard.glow_texture()` keeps only its light pixels, `GLOW_COLOR`), so the frame lines stand out on a dark background. Sizes were brought down after "too Fisher-Price" feedback: the frame is drawn at `FRAME_SCALE` 0.62, card title 20 pt, subtitle 13, text 14 (dialog text 15), headings 12. Rendered in a real 1152x648 window (card, a yes/no dialog); not seen inside a running campaign / mission. Copy `9Slice_1.png` comes with the next "Game assets" import.

**The story card is the default dialog of the mission and campaign player (2026-11-25)** - besides `PlayerDialog` and the chapter card: `CardPopup` (`scripts/CardPopup.gd`, a modal Control replacing Godot's AcceptDialog / ConfirmationDialog in the player: `open(title, body, buttons [[label, result]...], width, dismiss_result, own_body)`, `await closed` -> the result string, Esc / click outside = `dismiss_result`; the body is a text or any Control and SCROLLS once taller than `MAX_HEIGHT_SHARE` 0.86 of the window, `refit()` after changing a Control body while open) is used for the campaign screen's notices (`_say()` / `_announce()`: the result after a mission now has "Victory!" / "Defeat." as its title), its confirmations (`_ask()`, awaits the answer), a place's (shop's) panel (`_detail_dialog`, 660 wide, `_side` as the body, refit after a purchase), the Heroes screen's buy / feat-order confirmations and "Feat completed" notice (`HeroGrowthDialog._confirmed()`), and the embark screen's Armor / Consumables lists. The player's own full windows (quest / campaign log, heroes, monster manage, inventory, hero growth, embark pages) keep their layout but get the card frame as their panel (`StoryCard.panel_style()`, a StyleBoxTexture of the frame), the card title look (`StoryCard.style_title()`) and an orange Close button. **Scrolling**: `PlayerDialog` puts its text in a ScrollContainer sized by `_fit_text()` (after every `_set_buttons()`, two frames later) to the text up to the room left in 0.86 of the window (a choice question at most 0.35 of it, the answers list scrolls on its own, `_fit_choice_list()`); the large layout fills the screen as before. The chapter card scrolls its story (QuestCard). Not converted: the Options dialog (also the main menu's), the combat / monster turn / table setup screens (their own look), the narrative chapters' answers list (theme buttons). Rendered in a real window (long text scrolling, a result notice, a confirmation, the quest log); not seen inside a running campaign.

**Button width rule (2026-11-25, the user's)**: in the player a button is as wide as its text - never stretched over its whole box - but at least as wide as the word "Cancel" in its own font, size and language: `StoryCard.fit_button(button)` (sets `SIZE_SHRINK_CENTER` when the button had the default FILL flag - buttons told to expand, like the choice-list answers, keep that - and the minimum width once the button is in the tree and its theme is known). Applied by `StoryCard.style_button()` (every orange button), `CampaignPlayer._button()`, `HeroGrowthDialog._button()`, and the buttons that used to span a whole window (embark Start x2 - now orange -, table setup Continue, calibration "Turn the map", Options Close). Meant-to-be-wide lists (HUD popup menus, log entries, the market's buy / sell pair under a tile) are left alone. Use `fit_button()` for new player buttons. **Dialog buttons** have one size (`StoryCard.dialog_button()` / `style_dialog_button()`: `BUTTON_FONT` 16 - a bit bigger than the 14-15 pt body text -, `BUTTON_HEIGHT` 32, `BUTTON_ART_SCALE` 0.55; the text one pixel lower than the middle because Cinzel sits high); the chapter card's Prepare is one step bigger. **Embark weapons page** (same day): full screen (`_loadout_panel` a MarginContainer, 10 px) with the heroes in a grid - two columns from four heroes on, the name above each hero's two weapon columns (min 150 wide, 13 pt pickers) and the trinket -, so all six fit a 1152x648 window without scrolling (the scroll area stays for smaller windows); its title has the card look.

**Campaign log (2026-10-07)** - "players might want to read back": `CampaignState.log_entries` (`Array[Dictionary]` of `{title, pages}`, saved with the save game,
`add_log()`) is written by the rules code itself: the campaign introduction when a new game starts (`ensure_started()`), every act's name + introduction when
it begins (`_begin_act()`), a won chapter (its title, `story_before`, `story_after` and a "Won: +N XP, N gold" line) and "The end" when the last act is
done. The play page's top bar has a **Campaign Log** button opening a `LogDialog` (the former `QuestLogDialog`, generalised - `heading`, `current_label`,
`entries_provider`, `objectives_provider`; the mission player's Quest Log uses the same dialog over `Journal.entries`, which carry a round): "You can play: <available
chapters>" on top, then the entries newest first, click one to re-read it. Compile-checked + a headless check of the log writes.

**Side quests (2026-10-07)** - optional extras. `CampaignSideQuest` (`scripts/CampaignSideQuest.gd`, id "sq_N" from `Campaign.new_side_quest_id()`) lives in
`Campaign.side_quests` - NOT in an act, never part of the path, no links between quests (yet). Like a chapter it has a `mission_file`, `story_before/after`,
`map_position`, `reward_xp` (0) / `reward_gold` / `reward_materials`; in addition `chapter_ids` (the chapters it is offered at) and `conditions`
(`Array[Condition]`). **Visible** (`CampaignState.is_side_quest_visible()`): not won (`completed_side_quests`), the party can play one of its chapters now
(`available_chapters`) AND its conditions hold - so it disappears when the party moves on. **Conditions** reuse the mission editor's condition rows (`EffectEditor.build_condition_row()` with `campaign_variables` set to
`Campaign.all_variables()`) over the campaign variables (next paragraph); evaluation is `CampaignState.conditions_hold()` = `MissionRuntime.evaluate_conditions()`
over a runtime built from the save game. **Map**: an orange star
(`CampaignMapView.side_quests`, signals `side_quest_selected/moved`); the editor shows the quests linked to the act's chapters plus the unlinked ones; the player
only the visible ones. **Editor**: "Add side quest" in the map toolbar (linked to the selected chapter if one is selected); its Selection-tab panel has title, mission
(+ "Add mission…"), rewards, stories, a checkbox per chapter of every act, conditions ("Add condition") and delete; `Campaign.side_quest_problems()` feeds the Problems
list (no mission / missing file / not linked / link to a removed chapter). **Player**: selecting a star shows "Side quest (optional)", its reward and story and
"Play this side quest"; the mission is run like a chapter (`GameState.campaign_chapter_id` holds the quest id) and `apply_side_quest_result()` applies the result: a win
completes it and gives XP/gold/materials and a "Side quest: <title>" campaign log entry, a loss changes nothing (try again). Headless-checked only.

**Campaign variables (2026-10-07)** - "define them on the campaign so the UI can offer them, no typos". `Campaign.variables` (`Array[MissionVariable]`, edited with the
**Variables…** button on the editor's Campaign tab - `MissionVariablesDialog`, generalised to `open_for_list(variables, commit)` besides the mission's `open_for()`)
declares them; the values live in `CampaignState.variables` (defaults copied when a new game starts, a variable added later falls back to its default). Always there in
addition: the built-ins `experience`, `gold` (writable) and `act_number` (1-based, read-only) - `Campaign.BUILTIN_VARIABLES`, `all_variables()`, `writable_variables()`.
**Effects**: `CampaignChapter` and `CampaignSideQuest` have `win_effects` / `lose_effects` (`Array[Effect]`, only **Set Variable** and **Math** - `EffectEditor.
allowed_effect_types` filters the type dropdown; the variable dropdowns list the campaign's variables) shown as "When won, set:" / "When lost, set:" sections with
"Add effect" in the Selection tab. **Mechanism**: `CampaignState._runtime(campaign)` builds a throwaway `MissionRuntime` over a `MissionData` whose `custom_variables` are
`all_variables()` (values from the save game), so conditions and effects use the mission rules instead of a second copy; `apply_effects()` runs the effects and copies the
values back (experience, gold, variables) - it is a coroutine, so `apply_result()` / `apply_side_quest_result()` are too (`CampaignPlayer._apply_result()` awaits them).
Effects are applied after the rewards, before the links are followed; loss effects fire on a loss. Also fixed: the result summary's "xp" is now the counter AFTER the win.
`MissionRuntime` no longer prints a "seeded" line per variable. Headless-checked (a win sets a flag and gold, a side quest conditioned on the flag appears).

**Mission -> campaign bridge (2026-10-07)** - "if an optional objective in the mission kills person A, a side quest that needs A must never appear". When a mission
ends, `MissionPlayer._handle_game_over()` puts the mission's final variable values in the result (`mission_variables`, win or lose; abandoning gives `{}` so nothing is
applied). A chapter or side quest has `mission_outputs` (`Array[MissionVariableMap]`: `mission_variable` -> `campaign_variable`); `CampaignState.apply_mission_outputs()`
copies each value as a plain Set Variable effect (so type checks and the counters behave like any effect) right after the rewards and BEFORE the win/lose effects, so
everything after can use the campaign variable (math, side quest conditions, other chapters' effects). Editor: a "Take over from the mission:" section in the
Selection tab (before the effects) - the mission variable dropdown is filled by reading the mission file in the campaign folder (`CampaignIO.mission_variables()`),
the campaign variable dropdown only offers writable variables of the SAME type; `CampaignIO.mission_link_problems()` feeds the Problems list (variable no longer
declared by the mission / campaign variable gone / different types).
**The other direction (2026-10-07)**: `mission_inputs` (same `MissionVariableMap`, read the other way) - "give to the mission when it starts": `CampaignPlayer._play_mission()`
reads the current campaign values (`CampaignState.variable_values()`, incl. experience / gold / act_number) into `GameState.campaign_mission_inputs` (mission variable name ->
value) and `MissionPlayer` presets them with `MissionRuntime.preset_variable()` (same type check as an effect, unknown names / mismatches skipped with a warning) on a FRESH
mission only - a resumed mission save keeps its own variables. Editor: the same section builder `_build_mapping_section()` for both ("Give to the mission when it starts:" =
any campaign variable -> a mission variable of the same type; "Take over from the mission when it ends:"), `CampaignIO.mission_link_problems()` checks both lists.

**Points of interest (2026-10-07)** - places on an act's map where the party spends what it earns. `CampaignPlace` (id "place_N", `title`,
`description`, `map_position` like a chapter's, `unlocked_by_chapter` = the chapter that must be won before it shows ("" = from the start of the act),
`offers`) lives in `CampaignAct.places`; `CampaignOffer` (id "offer_N", `title`, `description`, `cost_gold`, `cost_materials` name -> count,
`attachment` = the weapon attachment it gives - the campaign's "weapon part / upgrade", other reward kinds can follow - and `once`) in a place's
`offers` (`Campaign.new_place_id()`/`new_offer_id()` counters, never reused). **Materials**: chapters can reward them (`CampaignChapter.reward_materials`,
a "Materials won: iron:2, leather:1" field in the editor; `CampaignState.parse_materials()`/`format_materials()` read/write that text) and
`apply_result()` adds them with the XP/gold. **Shopping** (`CampaignState`): `is_place_unlocked()`, `can_buy()` (enough gold and materials, a once-only offer not
bought yet - `purchased_offers` ids), `buy()` (pays, the attachment goes to `owned_attachments`; owning two copies is allowed but copies are not tracked at embark).
**Editor**: "Add place" next to "Add chapter"; a place is a teal diamond on the map (drag to move, click to select); its panel has the name, description,
"Opens when this chapter is won" and a list of offers (title, description, gold, materials, the attachment it gives from `AttachmentCatalog`, "Only once",
×) plus "Delete place"; deleting a chapter clears the unlock of places that used it. `CampaignAct.problems()` also flags an offer that gives nothing or an
unknown attachment, a place unlocked by a missing chapter, and a place unlocked by a **finale** (winning it ends the act, so it could never be visited).
`CampaignMapView` now handles both kinds (`place_selected`/`place_moved` signals; `hidden_place_ids` in the player). **Player**: places appear on the map
once unlocked; selecting one shows its description, what the party has, and each offer with its cost, what it gives and a Buy button (disabled when it
can't be afforded, "Bought" for a finished once-only offer); the status line shows gold and materials; the result dialog lists materials won. The shop only
exists on the map of its own act - when the act ends the next act's map takes over. **The embark of a campaign mission offers only owned attachments**
(`EmbarkDialog.restrict_to_owned`/`owned_attachments`, set by `MissionPlayer` from the campaign save; outside a campaign every fitting attachment is
offered as before). Smoke-tested headlessly (the shop rules incl. unlocking, once-only, poverty, materials; the embark filter; the editor adding/selecting/
deleting places and saving; the player's locked/unlocked shop panel and a purchase persisted to the save); look/drag feel not seen.

## Game item data: materials, crafting, loot, potions, armor (2026-10-10, research + data only)

`tools/asset_import/import_item_data.py` (step 5 of `import_all.py`, no Godot needed) exports, from the user's own install, to
`%APPDATA%\Godot\app_userdata\Descent-Engine\item_data\` (never committed): `items.json` (materials, recipes with their
ingredients resolved to material ids, consumables, armors, trinkets, per-enemy loot tables) and `localization_en.json` (names/texts).
Nothing reads it in the engine yet.

**Materials (17)**: 7 COMMON (rarity 1, value 5): Bone, Cloth, Curios, Herbs, Leather, Metal, Minerals; 10 ESSENCES (rarity 2,
value 25-30), one per damage type: Anemos, Aquos, Fortunos, Ignos, Lumos, Mortos, Terros, Toxos, Umbros, Vigos (`LootMaterials`).
**Recipes (387)** = what crafting/buying an item costs (2-5 ingredient kinds, each with a quantity): 308 weapon parts, 27 armors,
32 potions, 20 trinkets (137 base / 250 upgraded "+" versions). Total quantity over ALL recipes (the order of magnitude of loot
needed): Metal 1052, Minerals 909, Curios 901, Leather 890, Cloth 888, Herbs 871, Bone 860; essences 98-124 each (Terros 124,
Lumos 117, Fortunos 114, Anemos 114, Aquos 109, Ignos 105, Toxos 104, Mortos 102, Umbros 101, Vigos 98). Per category: weapon
parts need mostly commons (Metal 898, Leather 757, Cloth 727, Bone 720, Minerals 701, Curios 680, Herbs 490) plus ~70-94 of each
essence; armor mostly Cloth 158, Metal 130, Leather 92, Minerals 89; potions mostly Herbs 291, Curios 81, Minerals 69; trinkets
mostly Bone 88, Curios 85, Minerals 50. 4 ingredient references could not be resolved (a material in a bundle not loaded).
**Enemy loot**: each enemy (122) has `DefaultLoot` = 0-6 loot tables (usually 4), 48 distinct tables ("a Corroded Blade", "some
Fireweed"...): each has up to 2 common + 2 uncommon (always essences) materials, a `Traits` bit mask (meaning unknown, probably
which monster traits make it drop) and `NoRandom` (2 tables). **The drop rules (which table drops, how many materials, whether the
two essences are alternatives) are NOT in anything read so far - do not invent them.** The monster template has a data-only `loot`
list for this: `LootItem` (name + `common_materials` + `essences`, `LootMaterials` keys), on `MonsterArchetype.loot` (any kind,
edited in `MonsterTemplateEditor` "Loot"), merged over base + additive templates by `MonsterTemplate.resolve()` -> `RuntimeMonster.loot`
(saved). **Defeat = the party gets the loot (2026-10-10)**: `MissionRuntime.release_monster()` (the one place every defeat goes
through: attack, manage dialog, affliction, part effects) calls `_collect_loot()` - EVERY material of every `LootItem` the monster
carries is added to `MissionRuntime.collected_loot` (key -> count; since the real drop rules are unknown, everything listed drops),
`loot_collected` is emitted (quest log entry "Loot"), and the attack result / affliction dialog say "Loot for the party: ...".
`collected_loot` is saved in `SaveGame`; the mission result carries it as `"loot"` and `CampaignState.apply_result()` /
`apply_side_quest_result()` add it to the party's `materials` ONLY WHEN THE MISSION IS WON (a loss is replayed; abandoning gives
nothing - change this if losses should keep the loot). Campaign **materials rewards** (chapter / side quest `reward_materials`) and
offer costs are edited in the campaign editor with a counter per material (`_materials_grid()`, `LootMaterials` keys: 7 common +
10 essences) instead of the old free-text field (`parse_materials()` removed; older campaigns with free-text material names show
no counters for them). Materials are displayed as "2x Metal". Not yet verified on screen: the editor counters, the "Loot for the
party" lines in the dialogs.

**Monster defense abilities in the game data (2026-10-10, research only)**: every enemy (124) has a `DefensiveKey` (a localization key, e.g. `ENEMY_DEFEND_GOLEM`; 74 distinct, ~20 of them without text for story monsters) and `ShowDefenseAfterAttack` (the ability text is shown after the attack roll instead of during it); `tools/asset_import/import_item_data.py` now writes both (`enemy_loot[].defensive_key/show_defense_after_attack`, the texts in `localization_en.json`). The rules glossary says "Each enemy has a defense ability that can modify the effects of a hero's attack... some defense abilities are applied by the app automatically." Per our monster types (from the export): Bandit - Smokebomb (after the attack shifts 2 away); Bandit Baronial - Sound the Alarm (shifts; another enemy shifts toward); Bandit Shadowalk - Shadowstep (shift 3 away and its DEFENSE +1 until the end of the round); Berserker - Anger (damage permanently +1); Blood Sister - Price to Pay (subtract 1 success or each hero within 3 scars 1 card); Centurion - Poison Tailspike (no surge rolled: infect 1 card); Doomcaller - Toll for Thee (immune to doom; damage, defense, range or speed +1 until round end); Fae - Otherworldly (suffer 1 per converted die); Golem - Resilience (immune to affliction, DEFENSE +1 until the end of the round, i.e. it grows with every attack); Golem Baronial (own and another enemy's defense +1), Golem Runebound (immune to all statuses, defense +1); Harbinger - Opportunist (another enemy adjacent: scar 1 card); Mercenary - Duelist (targets the last hero who attacked it this round - our RETALIATE rule); Reanimate - Overlapping Defense (adjacent Reanimate: remove 1 success); Salamander - Hardened Scales (not weak to the weapon's damage types: defense +2 during the attack); Specter - Ephemeral (weapon secondary effects half as likely - i.e. our B/C part chance halved; Runemarked: cannot occur); Vampire - Vampiric Reflexes (increased defense, immune to enfeeble and slow, after the attack its defense -1 until round end); Wight - Indomitable (not defeated: the hero terrifies 1 card); Wolf - Feral (shifts 1 toward you, adjacent: you suffer 1); Zealot - Martyr (a random enemy adds 2 to its next activation); Zealot Crimson (another enemy recovers 10% health). There is NO "Legionnaire" enemy in the data. **No trigger/timing field exists for a defense ability**: the enemy record only has `DefensiveKey` (the text) and `ShowDefenseAfterAttack` (a flag: show the text after the attack roll instead of while attacking); when an ability happens is only in its wording ("During this attack", "After the attack", or a plain statement such as Zealot's Martyr / Crimson's Sacrifice "a random enemy adds 2 to its next activation / recovers 10%" - not stated when; the names hint at on defeat, to be confirmed by the user). Each enemy also has `Tiers` (per tier: StartingHealth, Defense, BaseAttack - the real per-level numbers), `Activations` (what it does on its turn: Speed, Damage, Aim, Attack, Range, Healing, Shield, Initiative, RangeType, NextActivation chain; their texts are `ENEMY_ACTIVATION_*` keys, e.g. Golem's "Sentinel: Before this activation...") and `ManualActivations` (the "tactic" cards, `<ENEMY>_TACTIC_*` texts). **The real Darkness phase and enemy "tactics" (from the game's glossary, 2026-10-10)**: four steps - 1. Time Passes (infected / terrified effects, each hero may discard 1 fatigue), 2. Enemy Activation (the app activates every enemy one at a time: gain movement = speed, determine target by its priority, move, attack; each enemy has an activation ability that modifies it, e.g. Zealot "Mend: recovers health", Golem "Sentinel"), 3. Quest (quest prompts), 4. **Tactics**: "the app will select an enemy to perform a special tactic activation in the FOLLOWING round" and show a HINT text about its intentions; "when an enemy has a tactic activation prepared, it may also gain additional effects or abilities in response to hero attacks or interactions" (e.g. `BANDIT_TACTIC_RIPOSTE_PREEMPTIVE_DEFENSE`). `ManualActivations` = those tactics: an activation record like the basic ones (Speed, Damage, Attack, Range, Healing, Shield, Initiative, RangeType, DisplayTarget) with texts `<ENEMY>_TACTIC_<NAME>_HINT` (shown in the tactics step), `ENEMY_ACTIVATION_<ENEMY>_<NAME>` or `<ENEMY>_TACTIC_<NAME>_ACTIVATION` (the activation text), sometimes `..._PREEMPTIVE_DEFENSE` and `TACTIC_PHASE_DESCRIPTION_<NAME>` (replaces the "Time Passes" text). ~181 tactic texts exist; Zealot has Cracked Flesh (all heroes in range attacked, then it is afflicted...), Dark Prayer (a droning prayer: heroes may discard 0 fatigue in Time Passes), Incantation (a test: pass -> it attacks; fail -> terrify + stress), plus Bloodbond, Summon Shadow, Vendetta on other variants. Which enemy gets a tactic and when is NOT in the data (the `Zealot Logic.prefab` GameObject / app code). Also 31 `ENEMY_DEFEAT_*` texts = what happens when an enemy is defeated (e.g. Pale Zealot: test insight or a new foe rises). So the Zealot heal the user remembered is the activation ability "Mend", not the defense ability. What the APP could automate: defense bonuses until round end (Shadowstep, Golem, Doomcaller, Vampire, Navoth, Salamander), condition immunities (affliction, doom, daze, enfeeble, slow, all statuses), Berserker's permanent damage, the Specter chance change, Zealot's heal; everything else (shifts, scars, stress, terrify, infect, damage to heroes) is table text. Not built: `MonsterAbility` still only has a name and the `ATTACK_AGAIN_ON_DAMAGE` behaviour; Spiral Bolts / Star Metal Offhand+ ("deactivate the defensive ability") wait for a decision on modelling these.

**Armor (listed only, nothing built)**: 27 base armors, each with a "+" upgrade: Act I (value 200 unless noted): Duskplate, Plate of
the Bloodstone, Skykeepers (600), Memorium, Dawnwalker Plate, Wayfarers Leather, Stormring Mail, Undertaker's Coat (600), Slayer
Leather, Stalwart Mail (600), Sieging Doublet (600), Noble Attire, Sinister Robe, Seven Button Vest (600), Imperceptible Cape,
Robe of Camaraderie, Tarianor Tunic, Cloak of Sorrow; Act II (200): Monument Plate, Spire, Lightkeeper's Cuirass, Deep Elf Cowl,
Scholar's Robe, Glimmer Hood, Crossroads, Delver's Chain, Scout's Leathers.
**Potions / consumables (listed only, nothing built)**: 24 base, each with a "+" version (`unique` = one per party, hero limits in
brackets): Antidote Potion, Caution Serum (unique), Crimson Potion [Vaerix, Galaden], Efficacious Elixir [Syrus, Kehli], Endurance
Potion (unique), Fire Grenade, Focus Potion, Glitterdust Bomb, Guardian Potion [Kehli, Brynn], Invisibility Potion (unique), Knack
Juice (unique), Mage Dust [Syrus, Vaerix], Miasma Grenade, Mud Potion (unique), Mutation Potion (unique), Phoenix Ash Potion
(unique), Rabbitfoot Potion, Rogue Sweat [Chance, Kehli], Slayer Potion (unique), Smoke Bomb [Chance, Syrus], Stalwart Incense
[Brynn, Vaerix], Vigor Potion, Warrior Breath [Brynn, Galaden], Whirlwind Grenade [Chance, Galaden].
**Trinkets (extra, listed only)**: 20 (each with "+"): Bloodthirsty Bracers, Brew Basket, Dead Man's Compass, Horn of Courage, Ironbound
Rune, Lucky Charm, Mana Weave, Shadow Bracers, Stormbound Pendant, Undying Skull, Wanderer's Stone, War Rune, Bolt of Blood, Cracked
Mirror, Fae Crystal, Heart Thorn Root, Mage-Sight Goggles, Prescient Charm, Rusted Nail, Tarnished Brooch.
The item rule texts are in the localization export; not read/modelled yet.

## Hero data export: skills, legends, feats (2026-11-07, data only)

`tools/asset_import/import_hero_data.py` (step 9 of `asset_importer.STEPS` = "Hero data", step 8 of `import_all.py`; `PROTOCOL` 5 on both sides, in `build_importer.MODULES`;
panel label "hero skills and feats", folder `hero_data` in `AssetImporter.OUTPUT_FOLDERS`) writes to `user://hero_data/`: `heroes.json`
({heroes, skills, legends, feats, companions}, the game's own fields, references replaced by `_id`s) and `localization_<code>.json` for all 13 game languages
(HERO_/SKILL_/LEGEND_/FEAT_/VIRTUE_/COMPANION_ texts plus the TERM_EXPERIENCE*, TERM_FEAT*, UI_FEAT* glossary/UI texts). Nothing in the app reads it yet. Run for real against the
game: 6 heroes, 66 skills, 36 legends, 120 feats, 1 companion (Indris, Syrus), no unresolved feat rewards.
- **Skills**: 11 per hero (`Hero` index 0 Brynn, 1 Chance, 2 Galaden, 3 Kehli, 4 Syrus, 5 Vaerix), `XPCost` 1-3, `_act` 0 (skills 1-7) / 1 (8-11); a skill's text is only its NAME, "Side A / Side B"
  (two card sides). **The rule text of skills and legends is in no text table** (card pictures only), like the injuries. A hero's full set costs about 18 XP. **Legends**: 3 per hero, two sides (`FlipId`), `XPCost`.
- **XP in the game is an equip limit, not a currency**: "XP is never lost or permanently expended"; the total `XPCost` of the skills/companion/legend cards a hero equips for a quest may not exceed the hero's XP
  (TERM_EXPERIENCE_DESC_*); all heroes gain XP at the same rate, also those not used in a quest. (This corrects the older note that the game has no XP system - our campaign `experience` counter already behaves like the cap.)
- **Skills are earned two ways**: the story/campaign unlocks them, or a feat reward. Per hero 5 of the 11 are feat rewards (skill 11 always; the others differ per hero), the other 6 (cost 1,1,2,1,2,2) come from the story.
- **Feats**: 20 per hero. `Goal` (1-8 events, a few grinds of 25-144), `Timing` (when progress is checked; raw: 1 attack, 2 enemy activation, 3 hero wounded, 4 defeat, 5 interaction, 6 recipe/material gain,
  7 end of round, 8 end of quest, 9 / 10 other - inferred from the descriptions), many `{Enable, Value}` filters (weapon class, enemy types, prop type, minimum damage, statuses, first attack of the round,
  hero injured...), `AmountCompletedRequired` (0/4/8/12/14 feats the hero must already have completed), `PrerequisiteFeats` (30 feats chain on an earlier one), `Rewards` (one each: 5 skills + 15 recipes per hero,
  90 recipes overall - weapon parts B/C, potions, trinkets, armor upgrades, rune upgrades). The game: one active feat per hero at a time, progress carries between quests, replace the active feat with one of
  two offered (limited shared pool, +1 per quest, progress lost), completed feats are never replaced.
- **Reader: `HeroData`** (`scripts/HeroData.gd`, static like `WeaponData`/`TrinketData`; reads `user://hero_data/` in the content language via `ItemData.text_language()` / `load_texts()` and rebuilds when the
  language changes; empty without the export, `available()`). Hero ids are the game's ("HERO_CHANCE", `id_for_slot(slot)` / `slot_for_id()` map HeroCatalog slots). `heroes()` / `hero()` / `hero_name()` ({id, name, virtues,
  starting_weapons, starting_feat, color_light/dark}); `skills_of()` / `skill()` / `skill_name()` / `skill_cost()` / `total_skill_cost()` / `skill_feat()` (the feat that rewards it, "" = story) with entries
  {id, hero, number, name "A / B", name_a, name_b, xp, act, feat}; `legends_of()` (a CARD per number, "LEGEND_CHANCE_1", with both sides folded together); `feats_of()` / `feat()` ({title, description, goal, timing, act,
  completed_required, prerequisites, rewards, reward, reward_kind "skill"|"recipe"}, the "<b>Title</b>: text" description is split); `feat_offered(id, completed_ids)` / `feats_offered(hero, completed_ids)` = the game's unlock
  rule (not done yet, `completed_required` feats finished, all prerequisites finished); `term_text(key)` for the game's own glossary/UI texts. Names with a slash are split with or without spaces (Chinese has none). Reading is
  only data (what owns / earns skills is the "Hero growth in the save" bullet below). `ItemData.clean_markup()` was added as the public markup cleaner. Scene-tested against the real export (6 heroes; 11 skills / 18 XP, 3 legend cards,
  20 feats each; 30 skill + 90 recipe rewards; unlock rule gives 6 feats at the start and the right set after four finished; es / zh / ko / de names).
- **Skill tree, authored part (2026-11-07)**: the campaign decides how skills are bought. `SkillTree` (`scripts/SkillTree.gd`) holds 14 `SkillTreeNode` slots (the 11 skills and, as slots 12-14, the three LEGEND cards of a hero - a legend is a skill like any other: `HeroData.skills_of()` returns 14 entries, `HeroData.slot_id(hero, number)` gives the card id, `legends_of()` entries have `number` 12-14 and `legend_number` 1-3) (`number`, `cost`, `parents` = skill numbers of which owning ANY ONE opens the
  slot, none = a starting point; `conditions` = `Array[Condition]`, implicit AND, none by default) shared by every hero (slot N = skill N of each hero), plus `points_per_feat` (default 1) and `starting_points` (skill points every hero
  has at the start, default 0). **Holding a skill back is a regular condition** over the campaign's variables, e.g. `act_number >= 2` for "from the second act of this campaign" (`act_number` is the read-only built-in = `CampaignState.current_act + 1`; any
  campaign variable works) - the game's own acts are not used. `Campaign.skill_tree` (null = the default; `effective_skill_tree()`, `skill_tree_problems()` into the Problems list) is only stored once edited, so older campaigns need no
  migration and packages carry it as plain Resource data (checked against `SharePackage.validate_resource_text`). **Defaults** (`SkillTree.default_tree()`): the costs are the game's (verified equal for all 66 skills: 1-4 cost 1, 5-7 cost 2,
  8/9/10 = 1/2/2, 11 = 3, the legends 12/13/14 = 1/2/3 - verified for all 84 entries; a slot's `cost` is editable per slot, so some skills cost more than 1 point and it is the same for every hero); the shape is ours because the game has no skill-to-skill links: starting points 1-4 and 8, 5<-1|2, 6<-2|3, 7<-3|4, 9 and 10 <- 8|5|6|7, 11 <- 9|10, the legends as a chain 12 <- 5|6|7, 13 <- 12, 14 <- 13 (authors usually put conditions on them), no conditions, one skill point per feat, none at the start.
  API: `can_learn(number, owned, conditions_hold)` (`conditions_hold` = a Callable(conditions) -> bool, normally `CampaignState.conditions_hold(campaign, conditions)`), `learnable(owned, conditions_hold)`, `reachable()`, `roots()`, `layers()` (rows
  for drawing, each slot below all its parents), `total_cost()`, `is_default()`, `problems(known_variables)` (slot missing/doubled, parent missing or itself, negative cost, no starting point, a slot nothing leads to, a condition on a variable the
  campaign does not have - it would never hold). Editor: General tab "Skill tree…" -> `SkillTreeDialog` (picture `SkillTreePreview`; per slot cost / "needs any of" check boxes / the campaign editor's own condition rows - `_build_conditions_section`
  is passed in; points per feat, starting points, "Reset to the default tree", a hero picker that only shows that hero's names via `HeroData`); while it is open the campaign holds the tree (the condition rows edit the nodes in place), closing it drops
  it again when it is still exactly the default, so a campaign only keeps one it changed; edits go through the editor's `_mark_dirty()` (undo + Problems); locked for releases like every other control. Tested through the real campaign editor
  (default tree, reachability, a full purchase order, a condition on `act_number` blocking skill 9 in act 1 and opening it in act 2, unknown-variable problem, drop-when-default, save round trip, package validator); the dialog was looked at in a
  real window. **Not built**: skill points and owned skills in `CampaignState`, per-hero tree shapes, feat -> skill-point rewards per feat tier.
- **Hero growth in the save (2026-11-07)**: `Campaign.parallel_feats` (default 1 = the game's one active feat per hero, 1-20; editor: General tab "Feats active at once (per hero)") and, in `CampaignState`, `hero_progress: Array[HeroProgress]`
  (`HeroProgress` = `hero_id`, `skill_points`, `skills` (numbers 1-14), `active_feats` {feat id -> progress}, `completed_feats`); a record is made the first time a hero is looked at (`hero_state()`, starting points from the campaign's tree), so
  older saves just start fresh; `SaveUpdater`'s deep copy carries it. The six heroes grow separately (`hero_ids()`, ids like "HERO_CHANCE"; heroes not used in a mission keep their progress). Rules (all take the `Campaign`):
  **a feat is live** - it keeps its progress between missions and quests until it is completed or pushed out of the first places of the hero's feat list (see "The feat list" below; the old equip / replace / drop design was replaced 2026-11-08). A feat may enter the list when it is the hero's and
  `HeroData.feat_offered()` (not completed, enough other feats completed, prerequisites completed) says yes. `add_feat_progress(hero, feat, amount)` counts events (negative
  allowed, floor 0; {} for a feat that is not active); reaching `HeroData.feat(id)["goal"]` completes it: it leaves the list (the next one starts), `points_per_feat` skill points are paid, a RECIPE reward is learned by the party (`owned_recipes`, removed from
  the shops) - the original game's SKILL rewards are not given, the points replace them - and it returns {completed, title, points, recipe, started}. Skills: `can_buy_skill()` / `buy_skill()` (the campaign tree opens it - parent owned, conditions hold
  via `conditions_hold` - and the points cover its cost), `grant_skill()` (free story reward, ignores the tree), `grant_skill_points()`. No log entry is written on completion (the result dict is for the UI). A hero does NOT start with the
  game's `starting_feat` equipped. Tested headlessly against the real feat data (35 checks: slots, locked / foreign feats, progress kept through a save and a deep copy, replace / unequip lose progress, completion pays points and the recipe,
  the unlock chain, buying with parents / cost / an `act_number` condition, heroes separate). **Rewards and screens (2026-11-07)**: a chapter / side quest has `reward_skill_points` (to EVERY hero) and `skill_grants: Array[SkillGrant]` (`SkillGrant` = `hero_id`, "" = every hero, and `number` 1-11; free, ignores the tree), applied on a
  win next to the other rewards (`_give_skill_rewards()`, noted in the result popup's items as "Skill points: +N" and "Hero: skill name"; a loss gives nothing); `CampaignCombine` adds the points and joins the grants; campaign editor: "Skill points
  (every hero)" and "Add skill reward" rows under Loot in the chapter and side quest panels. **Heroes screen**: Party menu > Heroes opens `HeroGrowthDialog` (modal like the Inventory; a button per hero, tabs Skills / Feats): Skills = the skill points and
  the tree drawn in rows (`SkillTree.layers()`), a skill button is owned (green) / buyable (click, confirm, `buy_skill()`) / locked (tooltip says why: not enough points, needs one of..., a condition); Feats = the active feats (title, description, goal,
  reward, a progress bar with "n / goal", **+ and - to mark progress BY HAND, shown only while playtesting from the campaign editor** (`HeroGrowthDialog.manual_marking`, set by `CampaignPlayer._in_playtest()`; in real play the progress comes from the missions, see the automatic tracker below) - a completion popup with the points and recipe; the list can be reordered on the map - see "The feat list" below), and the completed ones. Every change calls the owner's `on_changed` (CampaignPlayer saves the state). Skills are NOT chosen or equipped at embark
  (decided with the user: skills are not specified at embark time - an equip limit and an embark picker were built for a moment and removed); owning a skill is all the app tracks, the table plays the cards. Texts are translated in Spanish and
  Dutch (`HeroGrowthDialog` is in `tools/i18n/player_files.txt`); all 13 UI languages are translated (the other 11 on 2026-11-08, `tools/i18n/<lang>_3.txt` - machine-made, a native speaker should review; feat / skill words follow the game's own glossary, Czech has no game glossary). Tested headlessly + in a real window (buy a skill, complete a feat by hand, start / change /
  drop, hero switch, rewards from a chapter and a side quest, the editor rows, save round trip, package validator, the combine merge). **Not built**: a log entry when a feat completes, the game's `starting_feat` equipped automatically.
- (The idea of feats earning skill points that are spent on a skill roster is what the skill tree, hero growth and Heroes screen above implement; skill rewards of feats became points.)

- **The feat list - ORDER decides what is active (2026-11-08, replaces "equip / replace / cost per change")** - each hero has an ordered list of feats (`HeroProgress.feat_queue`) that is **filled by default with ALL the hero's feats in the
  game's own order** (`HeroData.feats_of()`, done once per hero by `_normalize_feats()`, flag `HeroProgress.feat_list_ready`; a feat the player takes off stays off) and the FIRST `Campaign.parallel_feats` of it that the game OFFERS are active from the very
  start (nothing to set up; feats whose requirements are not met are in the list but "locked" and skipped for activation, `feat_window()` / `feat_unlocked()`; unlocking never displaces an active feat, it starts when a place frees up). Originally: the FIRST `parallel_feats` of
  it are active (`active_feats` {feat id -> progress} is always a subset of the list, kept in step by `CampaignState._fill_active_feats()` / `_normalize_feats()`, which `hero_state()` runs: a save from before the list gets its active feats at the
  front, and a raised `parallel_feats` fills up at the next look; a lowered one never removes an active feat). **When a feat is completed it leaves the list and the next entry starts by itself** (progress 0; `add_feat_progress()` returns
  `started` = the titles, shown in the mission popup as "Next feat: ..." and in the Heroes screen; the old "choose a new feat" popup after a completion is gone). **During a mission nothing can be changed** (`set_feat_list(..., in_mission = true)`
  refuses; `HeroGrowthDialog.in_mission` shows the list read-only). **On the campaign map**: `set_feat_list(campaign, hero, new_list)` replaces the whole list - every feat must be the hero's, not completed and either already in the list or offered by
  `HeroData.feat_offered()`; `queue_feat()` appends one. **Cost**: only a REARRANGEMENT is charged (`feat_list_change_costs(old, new)`: anything except feats added at the END), ONCE per `set_feat_list()` call however many entries moved, as the single campaign
  setting says: `Campaign.feat_change_mode` FREE / NOT_ALLOWED (the order is fixed) / GOLD (`feat_change_amount` gold per rearrangement) / PER_HERO (that many rearrangements per hero for the whole campaign, counted in
  `CampaignState.feat_changes`); editor: General tab "Rearranging a hero's feat list". `feat_change_problem()` / `feat_change_note()` give the refusal / cost text. A costly rearrangement makes the active feats pushed out of the first places (or removed) lose
  ALL their progress (`feats_lost_by()`); feats that stay in the first places keep theirs, even when reordered among themselves. Removed from the old design: `equip_feat` / `start_feat` / `replace_feat` / `unequip_feat` / `can_equip_feat`, the per-mission and
  per-mission/per-campaign counters, the separate in-mission and map settings (`map_feat_change_*`; this was never released, so there is no migration). **Heroes screen > Feats**: the list with a number per entry (ALL the hero's feats, locked ones marked "Locked - needs: ..."), the active ones framed and tinted orange with an
  "ACTIVE" tag and their progress bar, the others dim ("Waiting" / locked); on the map each entry has up / down buttons that edit a DRAFT order (nothing is saved or paid), a bar shows the cost ("This change is free." / the gold / the
  rearrangements left) with "Apply the new order" (a confirmation lists the progress that would be lost) and "Revert". There is NO "available feats" / add / take-off UI (removed 2026-11-08 - the list always holds every feat, only the order changes;
  `set_feat_list()` / `queue_feat()` / `startable_feats()` still allow removal and appending at the API level). Headless-checked (list order, auto-advance on completion, reordering with
  gold paid once for several moves, refusal when poor / not allowed / limit reached / in a mission, free appends, a legacy save, a raised limit, save round trip, the dialog built on the map and in a mission); the dialog was not looked at in a real window.
- **Party menu in a campaign mission (2026-11-07)**: the mission HUD's Party menu items "Campaign Log", "Feats" and "Inventory" (mocks before) open the campaign player's own screens: a `LogDialog` over `CampaignState.log_entries`,
  `InventoryDialog`, and `HeroGrowthDialog` on its Feats tab (`open(1)`; the same `CampaignState` object the feat tracker uses, so a feat started or a skill bought there is counted / saved at once; hand-marking buttons only while playtesting).
  `MissionPlayer._load_campaign_context()` loads the campaign and its save when `GameState.campaign_folder` is set (`_campaign_ref` / `_campaign_state`); a plain mission shows "Only available in a campaign." The inventory shows what the party had
  when the mission started (loot gained meanwhile is applied when the mission is won). Tested: the HUD items call the owner's callables; the dialogs were not opened inside a running mission.
- **One campaign save object per mission (2026-11-08)** - `MissionPlayer._live_campaign_state()` is THE save game of a campaign mission (`_campaign_state`, loaded by `_load_campaign_context()`): the feat tracker, the Heroes screen and the brooch / skull / language /
  difficulty updates all use it, instead of each loading its own copy from disk and saving it back (a stale copy saved last used to overwrite what another part had just written, e.g. feat progress). Feat progress is flushed to the save after every event and is read back
  by the campaign screen when the mission ends; checked headlessly that progress survives save / load / re-save. Before the mission's own copy exists (the embark screen) the helper reads from disk.
- **Automatic feat tracking (2026-11-07)** - `FeatTracker` (`scripts/FeatTracker.gd`, built by `MissionPlayer._setup_feat_tracker()` in a campaign mission with the hero data export) counts what happens in the mission towards
  the active feats of the heroes in the party. **Data driven**: a feat is the game's own rule record - `HeroData.feat()["timing"]` (when it is checked), `goal`, and `filters` (the enabled `{Enable, Value}` fields, decoded from the data and
  cross-checked with the descriptions) - so one evaluator covers all 120 feats (`FeatTracker.is_tracked()` is true for all). Timing: 1 attack, 2 enemy activation, 3 hero wounded, 4 defeat, 5 interaction, 6 item gained, 7 end of round,
  8 end of quest, 9 first action of a round (attack OR interaction), 10 attacks on one enemy. Filters decoded: `WeaponClasses` (the game's weapon class numbers 0 hammer, 1 crossbow, 2 sword, 3 warhammer, 4 warbell, 5 spear, 6 wand, 7 staff,
  8 gauntlet, 9 knives, 10 dual blades, 11 bow, 12 rune - `WeaponData.class_of_part()`), `EnemyTypes` (family numbers; `FAMILY_OF_FOLDER`: golem = 3 = the ANIMUS, harbinger/centurion/doomcaller/dragon/salamander = dragonkind),
  `EnemyConditions` bits (2 enfeebled, 16 exposed, 64 confused), `InteractableType` (1 chest, 2 shelf = bookshelf, 3 lectern = altar, 4 well, 5 cauldron = pot, 6 door/gate = gate + fence, 7 SIGHT TOKEN = our exploration token,
  8 bell, 9 shrine = bloodshrine, 10 fire, 12 statue, 13 wagon = cart - confirmed by the user), `ItemType` (0 materials, 1 consumable, 5 recipe), `HeroInjured` (wound count; Escape Notice is hard-wired), `StatusCount`, `MinimumDamage`,
  `GoalIsTotalDamage` / `WeaknessDamage` / `ExcessWeaknessDamage` (the amounts counted), round patterns (`AmountOfTimeDuringRound`, `SameEnemy`, `AttackWithBothWeapons`: counted once per round when complete; `ForAmountOfRounds`: consecutive
  rounds) and the "first / not before" flags. **Events** come from `PlayerInteractionController` (`snapshot()` before and `on_attack()` after `MissionRuntime.resolve_attack()`; `on_interaction()` after a prop action's effects ran and
  before the queues are drained - "removed" and "spawned" are read from `MissionRuntime.pending_removal_ids()` / `has_pending_spawns()`; `begin_action()` / `end_action()` credit loot to the acting hero) and `MissionPlayer` (`on_wound()`,
  `on_affliction_defeats()`, `activation_start()` / `activation_end()` around each monster activation, `on_round_end()` after the tactics step, `on_quest_end()` after the outcome dialog). `MissionRuntime` gained the `items_gained(materials,
  consumables, recipes)` signal (monster loot, Loot effects, looted usable consumables), `RuntimeMonster.base_template_name` (saved), and `resolve_attack()` now also returns `weakness_damage`, `hitpoints_before` and `overkill`
  (damage past zero; excess weakness damage = min(weakness damage, overkill)). **Campaign setting "Feat monsters…"** (`Campaign.dragon_templates` / `animus_templates`, `FeatMonstersDialog`): library BASE templates that count as a dragon /
  an animus besides the game's families (a dragon has no figure; a custom template may wear another). Progress is added through `CampaignState.add_feat_progress()` and the campaign state is saved after every event that changed something, so a
  feat keeps its progress between missions. **A completed feat is announced in the mission** (popup with the points and recipe, logged as "Feat completed") **and the next feat of that hero's list starts by itself** (the popup says "Next feat: ..."; since 2026-11-08, no choice is offered) - also at the end of the quest, before leaving. Only heroes in the party count; per-round records and "attacked before" memory are not saved, so they start
  afresh when a saved mission is resumed; damage numbers are the app's (part A abilities and table adjustments are not in them). Tested headlessly against the real feat data (49 scenarios: damage with enemy families, minimum damage, weapon
  class, N different enemies / the same enemy in a round, first action of the round, wounds, round-end and quest-end feats, chest opening needing the removal, the sight token, first-time interactions, materials / recipe / consumable gains,
  consecutive rounds, weakness damage and overkill through the real `resolve_attack()`, animus / dragonkind mapping, affliction deaths, activations, single-handed kills, statuses). **Not run in a real mission** (the hooks in
  `PlayerInteractionController` / `MissionPlayer` compile and were reviewed, but no Player session ran them). **Not decided**: renaming our exploration token to "sight token" everywhere (it is only mapped now; renaming the mesh item
  would break saved missions and the mesh library).

## Position tracking and monster movement (branch `feature/position-tracking`, started 2026-11-17)

**Goal (agreed with the user)**: an OPTIONAL game mode - a **campaign option, off by default**, because it is "a different kind of game" - in which the app knows where the heroes are and therefore moves the monsters itself (the rulebook's monster movement is open to interpretation and often not clever). Only HERO positions come in; the app decides where monsters go and the table moves the figures. Build order: (1) position model + manual input (hero tokens dragged onto squares, confirmed once per round before the monster phase) + monster movement AI; (2) a camera feasibility test on the user's own photos (kept out of the repo); (3) the camera as a suggestion that prefills the confirm step; (4) live tracking. Camera plan: a phone-as-webcam app + a downloadable OpenCV helper (no custom phone app first), heroes told apart by coloured paper discs under their bases, printed corner markers, the phone in a cardboard cradle on the stacked game boxes.

**Built so far: the movement engine only (step 1, pure logic, nothing calls it yet).** `MonsterMovement` (`scripts/MonsterMovement.gd`, static, no scene nodes):
- `build_board(mission, held_back)` -> the board as plain data, from `MissionSight.build()` plus what moving needs: `squares` (floor; **stair squares count as floor**, also on bare ground), `blocked` (a square is blocked when solid pieces cover at least HALF of it, so a pillar on the corner between four squares leaves them free - my assumption, to confirm), `room` (free height above; figures need 2, a large monster 6, like the validator), `hazard` per square (where an underlay shows with no floor tile over it: water / spikes / acid = poison / lava = ember), `links` (stairs 1 both ways, ladder up 2 / down 1; `MissionSight.step_links()` now returns the kind as a third element and `cells_of()` is public), `columns`, `near_barricade` / `near_fire`.
- `plan(board, monster, position, size, heroes, others, context, rng)` -> `{target, attack, path, end, moves, events, damage_bonus, note}` for ONE activation; it changes nothing (the caller moves the token, applies the hazard `events` and runs the attack). Positions are squares (x, height, z) in 0-based game units; a large monster's position is the corner of its 2x2 base with the lowest x and z.
- Also `can_place()` (for dragging tokens), `damage_bonus(board, attacker squares, defender squares)` and `block(anchor, size)`.

**The rules as implemented (final, agreed 2026-11-17)**: an activation is TWO ACTIONS - move + attack when an attack position is reachable with one move, otherwise two moves and no attack (even when the second ends in range). **Target**: the template's target rules among the heroes attackable THIS activation ("always try to attack"), else among the reachable heroes, else all (it gets as close as it can); new `TargetRule.Kind.NEAREST` (appended) and nearest is the last fallback when positions are tracked (`MonsterTargeting` context keys `distances` and `prefer`; without them nothing changed); a hero next to a barricade wins ties. **Attack position**: within range (melee 1 = touching, diagonals too, at most one level apart - the height limit is my addition; reach 2; ranged = `effective_attack_range()`; counted like the line-of-sight tool, `MissionSight.routes()`) and in line of sight (`SightLine`, the Options sight rule). **Moving**: speed points per move action; a move that starts next to a hero is IMPEDED (1 point); ENTERING a square next to a hero (diagonals too, at most one level apart) ends that move, the rest of its points are lost, and a monster impeded on its FIRST move attacks with its second action when a hero is in range (impeded on the second move = it just stops; added 2026-11-20 after monsters were seen walking past heroes; flying monsters, shifts and the Wight's Blade Sweep tactic (`MonsterMovement.UNIMPEDED_TACTICS` / `tactic_unimpeded()`, plan() stats `unimpeded`; the dragons' Trample too, but dragons have no figure) are not impeded at all; Confused moves are); eight directions, not diagonally between two blocked squares; not into squares without floor, solid pieces or heroes; other monsters may be passed but not stopped on; monsters cannot open gates / fences / barricades; water costs 2 to enter, stepping off an edge to a lower floor 1 (any height, no damage). **Hazards**: spikes = 2 damage + impeded + entering ends that move (the next move action then has 1 point), poison = Enfeebled, ember = Doomed + Afflicted (the engine only reports them as events); spikes / poison / ember are walked around and crossed only when NO hazard-free route to the target exists, even at the cost of an attack. **Ranged** monsters take the attack position farthest from every hero. **Large** (2x2): one point = choose a square next to the base and land the base anywhere over it (up to two squares per point); every landing needs room for the whole base, so a hero in a 2-wide hallway blocks it. **Barricade / fire**: a figure next to a barricade takes +1 damage, an attacker next to a fire does +1 (both directions); monsters avoid ending next to a barricade and prefer attack squares next to a fire. Unaware monsters do not move; the eight built-in Confused actions are to run automatically and author-typed ones to be skipped in this mode.

Headless-checked (29 cases on built boards: two moves vs move + attack, reach, speed 0, passing / not stopping on monsters, a hero blocking a corridor, water cost, ember detour and forced crossing, spikes ending the move, ranged backing off, impeded, fire / barricade preference and bonus, the tie preference, the large monster blocked in a 2-wide hallway and its two squares per point, jumping down, no climbing without a stair, the ladder cost, nearest; plus a board built from `finished_fork.tres`: 78 squares, a plan in 13 ms). **Not built yet**: the campaign option itself, positions in `MissionRuntime` / the save, hero and monster tokens on the map and dragging them, the round's "where are the heroes" confirmation, wiring `plan()` into the monster phase (path shown on the map, hazard effects applied, the +1 bonuses in hero and monster attacks), automatic Confused actions, tactics and ability texts that move figures, and every camera step. **Open points**: none - the user confirmed (2026-11-17) the half-covered-square rule for pillars, the one-level limit for melee, and that a large monster on a stair must have its WHOLE base on stair squares (the steps' own height differences are ignored; `_can_pass()` enforces it). **Step 1 done (2026-11-17)**: the switch is a PLAYER choice per game, like the difficulty (moved out of the campaign editor the same day): `CampaignState.track_positions` (default false, saved), chosen on the campaign setup page ("Monster movement" section, "The app moves the monsters"; `CampaignSetupPage.confirmed` carries it) and changeable on the embark screen before every campaign mission (`EmbarkDialog.offer_track_positions` / `track_positions`, a check box under the difficulty, hidden for single missions; `MissionPlayer._store_track_positions()` writes it back to the save) -> `GameState.campaign_track_positions` (set by `CampaignPlayer._play_mission()` from the save, cleared by `clear_campaign()`) -> `MissionRuntime.track_positions` (only inside a campaign; single missions never track). `MissionRuntime.hero_positions` (slot -> square), `set_hero_position(slot, square_or_null)`, `set_monster_position(monster, square)`, `occupied_squares(skip)`, `hero_positions_state()` / `load_hero_positions()`, signal `positions_changed`. `RuntimeMonster.position` / `placed` / `size` (2 for a figure whose `MonsterDisplay.size_units` >= 2) in `to_dict()` / `from_dict()` (older saves: not placed, size 1). `SaveGame.track_positions` / `hero_positions`, saved and restored by `MissionPlayer`. A monster spawned while tracking gets its square from its spawn tile in `_run_monster_spawn()` (1-based far corner -> 0-based lowest corner); the Tarnished Brooch monster is NOT placed yet. Headless-checked (occupied squares, monster and save-file round trips, old saves, campaign option saved, the editor checkbox; every script loads). **Step 2 done (2026-11-17)**: `PositionBoard` (`scripts/PositionBoard.gd`, a Node3D under `layered_map`, built by `MissionPlayer` only when `_runtime.track_positions`; `MissionPlayer.position_board`): a flat disc per hero (`HeroCatalog.arrow_color`) and per placed monster (`MonsterChip.color`, 2x2 for a large one) with a billboard name, rebuilt on `positions_changed` / `monsters_changed`. Left-press on a token picks it up (any square of a large base; the grab offset is kept), a green / red square follows the mouse (`MonsterMovement.can_place()` against `occupied_squares(skip)`), release drops it or sends it back; it works on every level (the ray is tried against each height) and is off while the line-of-sight tool or the monster view is on (`blocked_provider`); a modal dialog's scrim already eats the clicks, a dimless one lets them through. `place_heroes_on(roster, start_cells, replace)` puts heroes without a square on free start squares in order; `_show_spawn_area_and_confirm(new_table)` calls it (also in a debug fast start) and its dialog then says to place the figures on the squares of their tokens; a Table switch passes `new_table = true` (everyone back on the new Table's starts). Before every monster phase (`_run_darkness_and_loop()`, skipped in a debug fast start) a dimless "Where are the heroes? Drag each hero token..." dialog waits. Headless-checked on `finished_fork.tres` (heroes on distinct start squares, tokens drawn, drops on a monster / off the board refused, a valid drop, monster picked by its base, replace) and rendered in a real window (screenshot: discs, names, the Centurion 2x2, the green drop square). **Not done**: the Tarnished Brooch monster only gets a square when its spawn area has a tile left (it takes the next tile after the effect's own monsters; it is not part of the spawn batch, so it is awake in a surprise spawn), a monster with no square has no way onto the board yet (old saves, the brooch), the new texts are not translated, the real mouse drag was not tried. **Monster movement when playing from the editor (2026-11-18, branch `feature/play-with-tracking`)**: the mission editor's Play menu has a check item "The app moves the monsters" next to Fast start (`DebugSession.track()` / `set_track()`, `user://debug/settings.cfg` key `track_positions`, off by default); a debug session of a single mission then plays with position tracking (`MissionPlayer`: `_runtime.track_positions`), the embark screen offers the same switch (it writes the setting back), and a snapshot loads with the menu's choice - heroes without a position are put on the start squares; monsters restored without a position keep the text-only turn. Headless-checked (fast start with the remembered party: tracking on, board built, hero on a start square); not played. Fix (same day): with Fast start the spawn dialogs are skipped and so was giving the spawned monsters their squares; `_set_spawn_positions()` now runs before that skip (checked: three monsters spawned with Fast start all get a token). **Tile 19 is limited too (2026-11-18)**: `19a`/`19b` were missing from `ComponentInventory.MESH_TO_GROUP` / `MAX_COUNTS`, so tile 19 could be placed any number of times; now `tile_19`, 1 copy like every other tile. The only untracked library items left are the three tokens (unlimited on purpose). The Summoning Cave uses tile 19 three times. **Table area in the mission editor (2026-11-18, branch `feature/table-size-overlay`)**: View > "Table Area" draws the outline of the real table top around the map being built (`TableAreaOverlay`, `scripts/TableAreaOverlay.gd`, created by `CreatorViewMenu` under the layered map): sized from `CreatorSettings.table_width_cm` / `table_depth_cm` and `square_cm` (one tile square on the table: 3.2 cm, measured by the author), long side along the map's long side, centred on the bounding box of the floors / underlays / props of the Table being worked in (`working_table_id()`), green when the map fits and red when not, with a label "Table W x D cm / Map W x D cm (n x m squares)". Settings: File > Settings (dialog now "Editor Settings") has a Table section with presets (`CreatorSettings.TABLE_PRESETS`: Large 175 x 95, Medium 120 x 90, Small 120 x 75) or custom sizes; stored in `editor-settings.cfg` section `[table]`, on by default (Large). Checked in a real window on The Ominous Bridge (81 x 102 cm map: fits Large, not Small). **Table needed at embark (same day)**: the party page of the embark screen shows "Table needed: about W x D cm (n x m squares). Fits a small / medium / large table (...)" or "Bigger than a large table" (`EmbarkDialog.table_text()`), from `MissionData.board_size()` = the biggest Table of the mission (each Table is set up on its own; `table_bounds(table_id)` is shared with the editor outline) and `CreatorSettings.smallest_table_for()`; translated in all 13 languages (ids 937-941). Seen in a real window (The Summoning Cave: 132 x 81 cm, large table). **Doors on stairs and bridges (2026-11-17, the user)**: a piece (a door) may stand on the high end of a stair or anywhere on a bridge, at the terrain's own height or one up (`BuildRules.standing_cells()` - the WHOLE squares of the stair's high end, since `stair_high_end()` only gives its outermost fine-cell row); in movement a solid piece standing one level above a stair / bridge / statue square blocks that square (`MonsterMovement.build_board()`). Fiendish Hecklers' gate on top of its stair is valid now. **Game rules for sight, diagonals and statues (2026-11-17, the user: "follow the game rules")**: read from the game's own glossary (TERM_* texts in the localization tables of the bundles; only a few are in our exports). (1) **Sight** (`SightLine.FLAT` = true): heights are ignored ("imagine all map tiles on the same level"), a blocking piece stops a line at any height, floors hide nothing, and a line may only run over spaces - a column with a floor, underlay, stair or statue space at any height (`context_from(..., spaces)` builds `columns`; leaving the map / crossing a hole stops it). What blocks is `BuildRules.SIGHT_BLOCKING` = gate (door), tree, bookshelf (shelves), archway (end posts only), dragonarch + dragonhead (the game's "Dragon Statue" - which one is not known, so both); pillars never block (on the lines between squares), nor do statues, bells, shrines, fences, furniture, stairs, ladders, bridges (the old height rule, `SIGHT_RULE`, `SEE_THROUGH` and the bell's middle are gone). The 3D code stays behind `FLAT = false`. (2) **Diagonals**: figures may move diagonally between two squares with 3D terrain (`MonsterMovement._square_steps()` no longer refuses it). (3) **Statues have spaces** ("spaces on terrain"; the game's Climb interaction puts a hero on one): `BuildRules.RAISED_SPACES` [column, row, level] per statue in its own frame (row 0 = the tall back = farthest from the origin along the long side, column 0 = far side along the short side; the user's drawings, checked on renders): statue2 two spaces at level 1, statue one at level 1, two at level 2 and one on top of the back at level 3. `raised_spaces()` turns them into squares for any rotation (squares ordered by distance from the origin), `raised_squares()` keeps a level-L space at base + L - 1 like a stair square (its surface is just under level L: `RAISED_SURFACE` 0.93 / 1.89 / 2.84 levels, measured from the model). Movement treats them as stair squares (level-1 spaces are not solid), `MissionSight.step_links()` links each space to the 8 squares around it one level up (a step of less than a level), tokens stand on the ledge (`PositionBoard.stair_tops()`), and the validator lets props and figures stand on them at their walking height or one up (`BuildRules.standing_cells()`, which also covers the bridge). Headless-checked (spaces at 4 rotations rendered with tokens, links, diagonal step, sight over a hole / over a lower floor / past a statue / through a tree, the Summoning Cave's token on the statue's top now valid); not played in a mission. **Underlays are ground to stand on (2026-11-17, the user)**: in the validator a hazard card counts as floor for props and figures placed on it (`_run_checks()`: `ground` = floor + underlay cells, used by `_check_props_on_floor()` and `_check_creatures()`); it does NOT join the walkable floor in `_check_connected()` (water under a bridge would otherwise show up as a separate, unreachable floor group). **Pillar on a tile corner is a WARNING (2026-11-17, the user)**: `pillar_on_tile_corner` (below) was an error and is now a warning, like a pillar overlapping another prop (`prop_overlap`, a warning already). **The bridge is two stairs (2026-11-17)**: for walking, standing and sight a bridge is two stairs placed against each other, high ends touching in the middle (the user's rule): all six squares are walked at the bridge's own height, the height of its steps does not matter, like a stair. `MissionSight.build()` / `SightLine.prepare()` put all six squares in as floor at its own height (before: ends at its height, the deck one unit higher, which left no way UP from a ramp onto the deck), `MonsterMovement.build_board()` marks them as stair squares (no headroom check on them, a 2x2 monster needs its whole base on them, a hazard card under it does not count), `step_links()` links the deck squares to a floor one unit up beside them (a stair's high end), the validator lets figures stand on any bridge square at its height and treats the bridge as a ceiling for anyone below, and `PositionBoard.stair_tops()` puts tokens (and the line-of-sight numbers) on the bridge mesh's surface. Headless-checked: a monster walks across a bridge over a gap and attacks (also a 2x2 one), ranges cross it, a spawn on its middle validates. Not seen in a running mission. **Bridge ends and the deck height (same day, found on The Ominous Bridge)**: only the OUTERMOST square at each end must rest on floor (`BuildRules.bridge_foot_cells()`), so a bridge spans a gap of up to 4 squares (before: both ramp squares, which called a correctly built bridge floating, and a floating bridge joined nothing, so the map also got a 'separate floor groups' error); pieces and figures may stand on a bridge at its height OR one unit up (`BuildRules.bridge_standing_cells()`: the editor puts a token / spawn tile on the deck at that level), and `MonsterMovement.settle()` turns a deck spawn tile into the bridge square under it when a monster spawns with positions tracked. The Ominous Bridge draft now has only its pillar-on-a-tile-corner error. **Pillars never on a tile corner (2026-11-17)**: floor tiles only have cut-outs for pillars along their EDGES, so a pillar may not touch an inner or outer corner of any floor tile at any height it reaches (the floor it stands on up to the highest floor it can hold, `BuildRules.support_rises()`). `MapPlanValidator._check_pillar_corners()` (error `pillar_on_tile_corner`, in the Problems list and for AI plans) via the shared static `pillar_tile_corner(cells, rises, owners)`: per floor tile the pillar's four cells at each height may be 0 (not touching), 2 side by side (an edge: cut-out) or 4 (standing on it); 1 (outer corner), 3 (inner corner) or 2 diagonal are errors. The AI build rules (`BuildRules.describe()`) and piece notes say so. Existing missions moved again (second backup `user://pillar_fix_backup_2026-11-17_corners/`): 38 pillars went to the nearest corner within two squares that touches no tile corner, collides with nothing, is fully on its floor and still holds the same floors; six hold two floors and have no such spot nearby, left for the author (Fiendish Hecklers: medium -0.5, 8.5; mini 5.5, 23.5 height 3; tall 26.5, 27.5. The Ominous Bridge: tall -3.5, -18.5; tall -6.5, -21.5; mini -1.5, -23.5 height 2). The editor does not stop you placing a pillar on a tile corner; the Problems list reports it. **Leap, flying, pushes and tactics (2026-11-17)**: with positions tracked a prepared TACTIC also moves the monster (`MissionPlayer._tracked_tactic()`: `MonsterMovement.plan()` with `stats` = the tactic's speed and range, `MissionRuntime.plan_activation(..., stats)`; the tactic's text, damage and pass / fail test as before; `_carry_out_move()` is shared with the normal turn). Tactics that move figures: **Prey on the Weak** (Harbinger, the LEAP: the table answers "Which hero has the most fatigue?" - fatigue is not tracked - and the monster is placed on the free square touching that hero nearest to where it stood, `MonsterMovement.leap_spot()`; that hero is the target) and **Thrust** (Mercenary: after the attack the target is pushed 1 space away, 2 when the mercenary moved, `_push_hero()` = `MonsterMovement.shift()` for a hero: monsters block, other heroes are passed, never into spikes / poison / ember; the hero token moves). **Flying** (activation abilities `ENEMY_ACTIVATION_FAE_BASIC`, `ENEMY_ACTIVATION_HARBINGER_VANGUARD`, `MonsterMovement.FLYING_KEYS` / `is_flying()`): while moving it steps to any floor of the eight columns around at any height for 1 point, passes over solid pieces, ignores underlays (no cost, no effect) and is never impeded; it still cannot pass through heroes and must end on a free square. Not done: Harbinger **Fetch** (its target spot "closer to {1}" cannot be read from the data; text only), the dragons' **Tail Slap** (no dragon figure). Headless-checked (the leap lands next to the hero chosen in the dialog, Thrust pushes the target, a flier crosses spikes without effect while a walker takes them). **Pillars on square corners (2026-11-17)**: pillars (tall / medium / mini) stand where four tile squares meet - the floor tiles have cut-outs at the square corners for them - so they move in WHOLE squares on a grid shifted half a square (before, the Creator let them sit on any fine cell, also in the middle of a square or an edge). `FootprintRegistry.nearest_square_corner()` / `pillar_origin_at_corner()` / `on_square_corner()` / `footprint_min()`; the Creator snaps a pillar to the corner nearest the mouse when placing and in Move mode (`CreatorController._update_hover()` / `_update_move_hover()`; the reference grid for pillars shows the square edges, the pillar sits on their crossings), the Move Object effect puts a pillar on the far corner of the target square (`MissionPlayer._apply_object_move()`), and the map plan validator / AI catalog require pillar positions ending in .5 (`MapPlanValidator._read_piece()`, `MapPieceCatalog`). The validator's creature check now uses the same rule as monster movement: a square is blocked only when solid pieces cover at least half of it (a corner pillar covers a quarter of four squares). **Existing missions were moved once** (a throwaway script; backup of missions / campaigns / saves in `user://pillar_fix_backup_2026-11-17/`): 71 pillars in DemoMission2 (both copies), test.tres, Fiendish Hecklers, The Ominous Bridge, The Summoning Cave (draft + release v1.1.1) and two Summoning Cave save games; each pillar went to the neighbouring corner that collides with nothing, is fully on its floor, and keeps holding the floors above. Three pillars on a raised floor's edge (Fiendish Hecklers: "Marked Wall" at 1.5, 17.5 and a medium at -4.5, 18.5, height 3; The Ominous Bridge: a mini at -1.5, -23.5, height 2) have no corner fully on floor and now overhang - left for the author to check. No migration code in the project. **Default target (2026-11-17)**: when no target rule of the template decides, the monster now picks a RANDOM hero among those it can attack this activation (was: the nearest, which made every monster pile on the front hero - imported templates have no target rules, so the fallback decided every time). `MonsterTargeting.choose_target()`; the Nearest rule still exists for templates that should gang up; the barricade preference now only breaks ties inside rules. **Shifting defense abilities + attacking tokens (2026-11-17)**: with positions tracked, the defense abilities that SHIFT figures are carried out by the app (`DefenseRules` rule `shift`, run from `after_attack(runtime, monster, hero_slot)` after every hero attack while the ability is active and the monster alive; the lines go to the outcome's defense lines): Smokebomb (bandit, 2 away), Sound the Alarm (bandit baronial, 1 away, then the other monster nearest to it 2 toward the hero), Shadowstep (3 away), Revenge (Hoary Fox: 1 away when next to the hero, else 1 toward), Rally Cry (Nazgesh: the farthest other monster 2 toward it), Wing Lieutenant (Xain: 1 away, nearest other 1 toward the hero), and the four wolf abilities (1 toward, then "is now next to / is not next to" so the table applies the rest of the text). **A shift = the game's keyword: a move of N movement points (water and ladders cost as usual) that being next to a hero does NOT cut short** (`MonsterMovement.shift()`: never into spikes / poison / ember, never ending on a figure; "nearest other" = nearest to this monster - my reading). Without tracking the text stays for the table. **Water follows the game's rule now**: the extra point is paid to move OUT of a water space (`_step_cost()`), not into it. **Attacking a token**: dropping a dragged hero portrait on a monster token on the map attacks that monster (`PlayerInteractionController.position_board`, `PositionBoard.monster_at()`, the base lights up gold while dragged over: `set_target()`). Headless-checked (smokebomb 1 -> 3 squares away, feral 3 -> 2, no move without tracking, water cost, token picked, hero token ignored); the drag itself and the outcome screen not seen. **Stairs (2026-11-17)**: a token on a stair square stands on the step: `PositionBoard._stair_surface()` casts a ray straight down through the painted stair mesh (prop grid transform x mesh item transform) over the middle of every stair square and keeps the highest hit (`_stair_tops`, rebuilt with the board by `_update_board()`); `centre_of()` uses it (tokens, the drag ghost, monster paths), and `_square_under()` picks a stair square on its step instead of the floor plane under it (clicks on the middle and first step used to land on the square behind). Checked on a stair added to `finished_fork.tres`: first step 1.4, middle 2.6, top 3.6 world height (floors at 0.2 and 3.8), all six squares picked by a click, a screenshot with three tokens on the steps. The height and the click picking are shared static helpers (`PositionBoard.stair_tops()` / `square_under()` / `flat_centre()` / `column_of()`) that the line-of-sight tool uses too: a click on a step starts there and the range numbers on stair squares sit on the steps (checked: a click on the middle step gives X there, numbers at 1.4 / 2.6 / 3.6). **Step 3 done (2026-11-17)**: in a tracking campaign a monster that stands on the board, with a hero on the board, takes its turn through the engine (`MissionPlayer._tracks_turn()` / `_tracked_monster_turn()`; otherwise the old text-only flow): `MissionRuntime.plan_activation()` (= `MonsterMovement.plan()` with the placed heroes of the roster, the other placed monsters and `targeting_context()`), the path is drawn on the map (`PositionBoard.show_path()`: a smooth Catmull-Rom line of orange dots, an orange square where it ends, and an arrow head that travels along the line at `ARROW_SPEED` and stays at the end - `ANIMATE_PATH` false = it sits at the end at once; `clear_path()`), the camera looks at it (`_frame_path()`, only with "auto camera"), and the monster dialog is shown WITHOUT the dim (`PlayerDialog.ask_monster_attack()` reads `cfg["dim"]`) saying "moves and attacks X / attacks X / moves towards X (it cannot attack this round) / stays where it is", damage incl. the fire / barricade bonus, and the hazards on the way. Continue = the token moves (`set_monster_position`), `record_targeted()`, the hazards it walked through apply in order (`MissionRuntime.apply_hazard()`: spikes 2 direct damage - can kill it, then a "defeated" dialog and the turn ends -, poison Enfeebled, ember Doomed + Afflicted; immunity respected) and the attack is logged. Interrupt (`_tracked_dialog()`) works as before and the turn is PLANNED AGAIN afterwards (heroes may have been dragged). Follow-up attacks (`_follow_up_attacks()`): Bloodlust picks another hero and "attack again on damage" asks the table as before, but only heroes `MonsterMovement.attackable_from()` the current square count (no extra movement). Hero attacks get the same +1 (`PlayerInteractionController._position_bonus()` adds to `modifiers["bonus_damage"]`, listed in the outcome's part lines as "Fire / barricade"). **Confused monsters** (`_tracked_confused()`): only the built-in actions are picked (`MonsterAction.builtin` = retreat / stare / gate / tree / wander / friendly_fire / lunge / cover, set in `defaults()`, saved in `to_dict`; `builtin_kind()` also recognises lists filled before by the English name; `MissionRuntime.pick_confused_action()` skips an author's own actions while tracking) and carried out by the app: `MonsterMovement.confused_move()` = one move of up to its speed, never into spikes/poison/ember (retreat = farthest from the heroes, wander = a random square, lunge = next to the nearest hero without attacking, gate / tree / cover = next to the nearest gate / tree / pillar - `build_board()` now has `near_gate` / `near_tree` / `near_pillar`), Friendly fire hits the nearest other placed monster (`nearest_monster()`) for its attack damage. Headless-checked in a MissionPlayer instance on `finished_fork.tres` (a wolf 4 squares away moves and attacks, path drawn and cleared, logged, hazards, retreat / lunge / wander / stare, old-name recognition, own actions skipped, friendly fire 3 damage) and the path rendered in a real window (screenshots); not played through a full round. **Not done**: tactics still text only (they do not move the monster), the Tarnished Brooch monster only gets a square when its spawn area has a tile left (it takes the next tile after the effect's own monsters; it is not part of the spawn batch, so it is awake in a surprise spawn), a monster with no square has no way onto the board, a monster with no hero on the board falls back to the old flow, new texts not translated, the dialog box can still cover the end of a long path.

**Feature flags + the table camera is OFF (2026-11-20)**: the user's real test showed the marker-free hero finder right less than half the time, so the whole table camera is hidden behind a feature flag, kept in the code. `FeatureFlags` (`scripts/FeatureFlags.gd`, static) reads `user://feature_flags.json` once per run (a JSON object, flag -> true/false; missing file / flag / anything not `true` = OFF, so players never see it). Flag `table_camera`: off = no Options > Table camera tab, no Gear > Table camera item, and `TableCamera.is_configured()` is false, so the setup sheet's camera section, the photo in the "Where are the heroes?" step and the new-stage photo are all skipped (the table setup sheet itself stays - it is useful without a camera). To work on it: put `{"table_camera": true}` in that file and restart. New unfinished features can get their own flag in the same file.

**Table camera, connection (2026-11-19, branch `feature/table-camera`)**: a phone in a holder behind the table can photograph the board for the position-tracking mode. The phone side is a separate Android app, **Ascent Camera** (own repository `github.com/pieterjanpintens/ascent-camera`, local copy next to this project, Kotlin + CameraX, built with Android Studio): a camera foreground service that keeps the screen off and opens the camera only for each photo, plus a tiny HTTP server on port 8765 (`/hello`, `/status`, `/photo`; pairing code in header `X-Key`; `/photo` returns a JPEG and `X-Rotation` = degrees clockwise to turn it upright; protocol 1, described in that repository's README). Engine side: `TableCamera` (`scripts/TableCamera.gd`, a Node: `base_url()`, `is_configured()`, `await check()` -> {ok, device, version}, `await take_photo()` -> {ok, image (already upright), seconds}; non-threaded HTTPRequest, one request at a time, readable errors for timeout / unreachable / wrong code / busy) and `TableCameraPanel` = the **Table camera** tab of Options (in every mode, also from a mission: address and pairing code saved at once in `PlayerSettings.table_camera_address` / `table_camera_code`, section `[camera]`; "Test the connection", "Take a test photo" with a fixed-size preview, "Open the full photo" saves `user://camera/last_photo.jpg` and opens it). Translated in all 13 languages (ids 942-967). Tested for real against the user's Samsung SM-A546B in its 3D-printed holder: about 3.5 s per photo, 3060 x 4080 upright, lava-room squares about 90 px wide. **Not built yet**: detecting the heroes' paper squares, using it in the "Where are the heroes?" step, the setup sheet (where to build the start stage and put the camera on the table).

**Table camera, calibration (2026-11-20, same branch)**: `CameraCalibration` (`scripts/CameraCalibration.gd`, pure math): from 4+ clicked photo points on known square corners of the GROUND level (board coordinates in squares, x = board x, y = board z) it fits a homography (normalised DLT, least squares for more than 4 points) and derives the camera from it (focal length from the two board axes being perpendicular and equally long, square pixels, lens centre = photo centre; fallback 0.6 x the photo diagonal; then rotation and position, "up" chosen so the camera is above the table). `project(Vector3(x, level, z))` gives the photo pixel of a board point at a height level: the ground through the homography (exact), other levels add the camera model's difference (`LEVEL_IN_SQUARES` = 1.125 squares per level, about 3.6 cm with 3.2 cm squares - NOT confirmed: the user can measure a raised floor's height above the table). `best_rectangle()` picks what to click: the rectangle of ground floor squares (underlay cards count, they are flat cards with grid lines) with the best score = area x shorter side x (1 + corner points: an outer corner of the floor 2, a corner on a straight floor edge 1, inside the floor 0), because a room's corner is easy to find on a photo and a point inside a big floor is not. `to_dict()` / `from_dict()` keep only the clicked points. Checked with a synthetic camera (focal length recovered exactly, ground and raised points within 0.01 px) and on a real photo of the Summoning Cave (lava room corners read off the photo: the lava room and the orange room 6-8 squares further back fit the tiles; the water strip, walkway and raised back room sat 1-2 squares off because they were built differently on the table than in the mission - **a real limit: players do not build exactly to the mission**). `CameraCalibrationDialog` (full-screen page): the photo with clicked corners (numbered, draggable, a 3x magnifier in a corner), a small map of the board (floor squares shaded by level, hazard cards coloured, the rectangle orange with corners 1-4, the next one pulsing; "Turn the map" quarter turns), status text, New photo / Start over / Use this calibration / Cancel; after 4 corners every visible floor square is drawn over the photo (cyan ground, purple raised) so a bad fit shows at once; `await run(squares, camera, existing, photo, cards)` -> CameraCalibration or null; `hazard_cards()` builds the map's card colours. Mission player: Gear menu > **Table camera** (`PlayerHud.open_table_camera` -> `MissionPlayer._open_table_camera()`: asks to set up Options first when there is no address / code, takes a photo, calibrates on the board as it is on the table now); kept per Table in `_camera_calibrations` and in `SaveGame.camera_calibrations`. Translated (ids 968-977). The dialog flow was run with simulated clicks in a real window (grid of 414 squares drawn, result saved and loaded); not yet clicked by hand.

**Table setup sheet (2026-11-20, same branch)**: "Set up the table" (`TableSetupSheet`, full-screen page; the plan is `TableSetup.plan()`, pure data). Problem it solves: at the start only the first stage is shown, but the player must know where on the real table to build it so every later stage fits, and where a table camera must stand to see it all. It draws the player's table from above (long side across; the player's side at the bottom) with the WHOLE map of the active Table on it (`TableSetup.table_squares()`: floor and hazard cards of every stage, also unrevealed ones), turned a quarter when the map's long side would otherwise cross the table, centred; the start area (`start_area()`: the floors under `find_starting_group_ids()`, or the visible floor of a mission without stages) in orange with dashed measurements to the nearer short edge and to the player's edge ("Build the orange start area first: 30 cm from the right edge ... and 28 cm from your edge"); whether the map fits. With a table camera set up (`TableCamera.is_configured()`): the camera in the middle of the short side nearest the start, `camera_back_cm` behind the edge at `camera_height_cm`, tilted so the map's nearest and farthest points sit equally far from the picture's middle; the part of the table it sees is drawn (rays through the picture corners hitting the table), and the verdict checks the map's convex outline against the picture with a 4% margin ("sees the whole map" / "raise it to at least N cm", searching 15-200 cm). Field of view: from the active Table's calibration when there is one (half the image size / focal), else `DEFAULT_TAN_ACROSS` 0.433 / `DEFAULT_TAN_ALONG` 0.578 (measured from the user's phone, portrait). Table size (presets Large / Medium / Small from `CreatorSettings.TABLE_PRESETS`, or custom), camera height and distance behind the edge are edited on the sheet and saved at once in `PlayerSettings` (`table_width_cm`, `table_depth_cm`, `camera_height_cm`, `camera_back_cm`, `show_table_setup`, section `[table]`). Shown by itself before the first stage of a fresh mission and before a new Table's pieces after a Table switch (`MissionPlayer._show_table_setup(true)`; not when "Show this before every mission" is off, not in a debug fast start), and from Gear menu > **Table setup**. Checked in a real window on the Summoning Cave (115 x 83 cm fits a large table; a camera 10 cm behind the right edge needs at least 67 cm). Translated (ids 978-1006; Large / Medium / Small are in `tools/i18n/extra_msgids.txt`). Not done: the start squares as they lie on the physical table can differ (players do not build exactly to the mission), the sheet does not know where the player really put the camera. **Less detail (2026-11-22, the user: it spoiled the map)**: the map of the other stages is no longer drawn square by square - only a dashed "Space for the whole map" rectangle (the bounding box of every floor / hazard square of the Table) with the orange start area squares in it; rendered in a real window.

**Finding the heroes without markers (2026-11-20, same branch)**: coloured paper markers failed on the user's photo (random pale papers wash out under the lamp: the purple paper measured saturation 0.06, as pale as the grey stone, so a colour detector, `HeroDetector` (`scripts/HeroDetector.gd`, kept for coloured markers / printed holders later, NOT wired in), matched the stone floor everywhere). Shapes were rejected too (mostly covered by the base, squashed by perspective, ~30 px squares on the work copy). Instead `FigureTracker` (`scripts/FigureTracker.gd`, one per Table and calibration, memory only): (1) a background picture of the board empty, per square - `learn(photo, squares, heroes, monsters, learn_looks)` copies every square nobody stands on and no figure in front of it covers; the calibration photo starts it (heroes' looks not learned then), every confirmed round adds to it; `add_new_squares()` learns a just-built stage from a photo taken right after its setup pages (assumes nobody stands on it yet; squares that came on the board without a photo are not judged). (2) `propose(photo, squares, last, monsters)`: squares nearest the camera first; a square is occupied when >= 30% of its floor differs from the background (a channel difference > 0.16; never seen empty = compared with the last confirmed photo), unless it is >= 50% covered in the picture by a figure already found in front of it or by a monster (a figure = a box FIGURE_LEVELS 1.15 levels high over 70% of its square, projected with the calibration); a hero whose last square is covered that way is kept there, marked unsure. (3) Who is who: an exhaustive search for the cheapest assignment of heroes to occupied squares (cost = 0.08 per square moved since the last confirmed position + the look distance = 1 - histogram intersection of the figure box's colours, 12 hue + 4 grey bins, learned per hero from confirmed photos; leaving a hero out costs 1.2 and it keeps its square); a hero is unsure when swapping with another hero costs less than 0.15 extra, or it was not found. Work copy 1000 px wide: a learn or a propose takes about 0.15 s. Mission player: the "Where are the heroes?" step (`_camera_suggestion()`) takes a photo when the active Table has a tracker (= was calibrated in this session) and a camera is set up, moves the found heroes' tokens and says "The camera has put the hero tokens where it sees the figures ... Not sure about: X"; the player drags and confirms as before; `_camera_confirmed()` then learns from the photo. Gear > Table camera makes the tracker (`_trackers`), `show_stage()` ends with `_camera_new_squares()`. Checked on the real photo: with no movement C and D found and sure, B (hidden behind C) found and unsure; a synthetic move of D two squares (its figure copied in the picture, its old square filled with empty floor) found D at the new square, sure. **Not tried with two real photos** (a hero really moved), nor in a running mission; lighting changes, hands over the table and players building away from the mission's layout will cause wrong or unsure guesses - the player always confirms. Not saved: after loading a save the camera must be calibrated again. Translated (ids 1007-1011).

## Hero-specific board pieces (concepts defined by the user 2026-10-10, NOT built yet)

Needed by weapon parts that need a "system" (Mothwing Ornament, Tinker's Grip, Duskstrike Belt) and by hero abilities in general:
- **Companion**: a player-controlled puppet unit on the board. Syrus has one (his prefab also holds the bird meshes "Bird" / "Bird.Flame",
  see `import_hero_meshes.py`, which deliberately skips them).
- **Umbra token**: a token Chance can spawn with some abilities. Very much like the exploration token we already have (a placeable
  token prop, `umbra` mesh exists with an official texture), but linked to Chance and the abilities he has.
- **Contraption**: like an umbra token but linked to Kehli; NOT a token but a physical 1-cell object that can be STACKED in the same cell
  as other things (so the occupancy has to allow several on one cell - props are already multi-owner, see `MissionData.occupied_cells`).
More concepts (and the rules: how they are placed, moved, removed, what their abilities do) are to be defined by the user before any
of this is modelled.

## Mission debugging (2026-10-11, branch `feature/mission-debug`)

Goal: test one part of a mission quickly - get there, snapshot, try, roll back, tweak the mission in the editor, come back and load
the snapshot onto the CHANGED mission. Plain missions only (not campaign chapters).

**Flow.** The Creator has a **Play** menu (`CreatorPlayMenu`, `MenuBar/Play`): *Play* (Ctrl+Enter) starts the Player on the editor's
mission as it is NOW (unsaved tweaks included, nothing is written to the file), *Play from snapshot* lists the slots, plus the *Fast start* switch and
*Forget the remembered party*. Playing = a **debug session** (`GameState.debug_session`): `CreatorSaveLoad.start_play()` parks the editor's live
`MissionData`, its file path, the undo history (`OperationHistory.export_state()`) and the camera (`FreeLookCamera.export_view()`) in `GameState`
(`editor_*`), the Creator scene is freed, and `MissionPlayer` plays a **copy** (`duplicate(true)`) - the parked mission never changes. In the
Player: **F9** snapshot into the "quick" slot, **F10** roll back to it, **Ctrl+E** (Gear menu > "Back to editor") back to the Creator, which
`_restore_from_play()` takes everything back from `GameState` (mission, path, undo stack, camera) and clears the debug state. Leaving by game over
or by the Gear menu does the same. Gear menu > **Debug** opens `DebugPanel`: the 7 slots (quick, auto, 1-5) with Take / Roll back, *set a variable*
(`MissionRuntime.preset_variable()` / `set_variable()` for the writable builtin), *reveal a group* (`show_stage()`), Fast start, forget party, back to editor.
The Creator's **Save** now writes straight to the file the mission came from / was last saved to (`CreatorSaveLoad.current_path`; **Save As...** Ctrl+Shift+S asks).

**Snapshots hold progress, not a mission** (`SaveGame.mission == null`, `SaveGame.progress`, `camera_view`; files `user://debug/<key>/<slot>.tres`, key =
`DebugSession.mission_key()` = file name of the mission, else its name; the same `SaveGame` class as a normal save, which still embeds the mission).
`MissionProgress` (static): `capture()` = triggers fired (`MissionTrigger.id`, or `#index` for old missions without ids), prop actions used (prop id + action id),
objectives achieved (`MissionObjective.id`, optional ones too) - read from the flags the runtime sets - plus the **world log**
(`MissionRuntime.world_log`: `{op: reveal|remove|move, id, name, cell}` entries written in `MissionPlayer.show_stage()`, `_remove_object()`,
`_apply_object_move()`; logged rather than diffed because a diff against a baseline goes stale when a snapshot is itself started from a snapshot).
`apply_before_paint()` sets the flags and reveals groups, `apply_after_paint()` replays removals/moves through `LayeredMap` (so grid and data stay together); both
fill an `outcome` {report, world}: what the edited mission no longer has is skipped and listed, the entries that applied become the new world log.
Variables go through `MissionRuntime.restore_variables_checked()` (declared + same type = restored, new = default, gone/retyped = reported),
the objective frontier through `load_current_objective_ids()` (now returns how many ids were gone). Monsters, wounds, loot, round etc. restore as in a normal
resume - **live monsters keep the stats they were spawned with** (they are runtime entities; template edits only reach monsters spawned later). A non-empty
report shows once as a dialog "The snapshot was put on the edited mission, but: ..." (and in the quest log); a clean load only toasts.

**Snapshots are allowed** where a normal save is: player phase, no dialog open (`MissionPlayer._snapshot_allowed()`) - a resume always continues in the player phase.
**Rolling back** = `GameState.load_save_path = slot` + `reload_current_scene()`: it works whatever dialog or await is pending (it all dies with the scene) and takes about a second.
The *auto* slot is taken quietly whenever the Player hands over to the editor, if allowed.

**Fast start** (`DebugSession.fast()`, default on, `user://debug/settings.cfg`, `DebugSession.skipping()` = a debug session AND fast): the embark
screens are skipped with the party of the last debug embark (`DebugSession.save_party()`, `user://debug/party.tres`; asked again when the edited mission's
min/max players don't fit it); the stage setup pages, spawn-area confirmation, monster placement dialogs (a toast says how many spawned), phase banners
(not awaited) and narration (`Narrator.is_enabled()`) are skipped - the state changes themselves still happen.

**Verified headlessly** (throwaway scenes, deleted): the real DemoMission2 - play, change variables / reveal a group / mark a trigger and an action / remove a prop, snapshot,
roll back onto the same mission (everything back, editor mission untouched), load onto an edited mission (a deleted trigger, prop action, removed variable and a retyped one
are reported, a new variable keeps its default); the whole Creator -> Player -> snapshot -> Creator -> Play from "auto" round trip (mission, path, undo history kept); the Debug panel,
the HUD menu items, and that a normal save still embeds the mission and resumes without the debug machinery. **Not seen on screen**: the Play menu, the panel layout, the toasts, the
hotkeys in a real window. **Not built (later)**: the live inspector (variables, trigger/objective state, a log of fired effects), snapshots in the monster phase, re-resolving live
monsters from edited templates.

**UI rework from the designer's mockup (branch `feature/ui-rework`, 2026-10-26)**: the mockup is `MockupASCENT.ai` (Illustrator, PDF-compatible; 5 screens at 1024x768: main menu, list rows, "Load game" carousel, detail page + Install, detail + Begin Campaign). Main menu: see the restyle paragraph (real frames + divider). **New game = `LibraryPage`** (`scripts/LibraryPage.gd`, built by `CampaignPlayer` instead of the old book grid; signals `back_pressed` / `begin_campaign(folder)` / `play_mission(path)`): a carousel of `CampaignCard`s (`scripts/CampaignCard.gd`, a custom-drawn hexagon in the proportions of his `card_frame.png` (439x1138): cover cropped into it, his frame over it, the blue plaque with the title, language flags, clock + play time, book / sword icon for campaign / single mission) with his previous / next arrow (flipped for next), his white back arrow and a detail page (cover, title, author + version, the campaign's introduction, icon + flags + play time, his gold *Begin campaign* / blue *Install* buttons; a single mission gets the plaque with *Play mission*; the page sits on `bg_rock.jpg` MULTIPLIED by `bg_gradient_blue.jpg` (a `CanvasItemMaterial` with `BLEND_MODE_MUL`; checked numerically against his mockup: rock x gradient reproduces its background, so the gradient is a multiply, not an alpha mask), the detail page on `bg_detail.jpg` = the same recipe baked). Shown: installed community releases and your own releases (`CommunityLibrary.installed()`), your drafts ("in development" tag) and - after pressing the white **refresh icon** in the header (`models/ui/icon_refresh.png`, generated in the style of the book / sword icons; it spins while the list downloads; nothing goes online before that; the catalog address is the same as in the Community dialog) - the catalog entries you do not have yet, dimmed, whose detail page installs them with the same checked download + `SharePackage.read` + `CommunityLibrary.install()` as the Community dialog (without its review popup) and then turns into the installed campaign's page. Installed single missions (community packages of type mission) get a sword card and *Play mission*. **Languages and play time**: `Campaign.languages` (codes, `CampaignInfo.LANGUAGES`) and `Campaign.duration_minutes`, edited on the campaign editor's General tab, copied into the package manifest (`languages`, `duration_minutes`), the catalog entry and the installed registry; a single mission gets them in the release dialog. The community repository's `tools/build_index.py` must copy the two manifest fields into `index.json` entries (not done there yet). Flags exist for en / es / fr (`models/ui/flag_*.png`), other languages show their code. **Captions are drawn, not baked (2026-10-28, for translation)**: the designer delivered caption-free art - `Label_CAMPAIGN-NAME` (byte-identical to our blue `plaque.png`, used for Install, Play mission and Start game) and `Button_BEGINCAMPAIGN-NOTEXT` (now `models/ui/button_gold.png`); the lettered `button_install.png` / `button_begin.png` are deleted. `MenuStyle.gold_button(text, size, font_size, on_pressed)` and `plaque_button(text, size, on_pressed, font_size)` draw the caption as a shadowed Cinzel label that shrinks to 80% of the button width (`fit_font_size()`), so a longer translation still fits; `LibraryPage` passes `tr("Install")` / `tr("Begin Campaign")` / `tr("Play mission")`. Checked in a real window in English, Spanish and Dutch. Still lettered art: none known (the arrows, cog and delete button have no text). **Not done**: a cover picture for catalog entries (a coloured placeholder is shown; plan: an optional `cover_url` in the catalog), the mockup's list view, the Load game page and the rest of the app's screens (campaign map, mission player HUD, editors). Lesson: a texture loaded inside `_draw()` and not kept in a variable is freed before the renderer draws it (white squares) - keep draw textures in a static cache (`CampaignCard._texture()`). Checked in a real 1152x648 window with fake data (carousel, detail of an installed and a catalog entry); the install download itself was not run.

**Cover-flow carousel (2026-10-27, v0.0.42)**: `LibraryPage`'s card row is a plain `Control` with a faked-3D cover-flow instead of a paged `HBoxContainer`: one animated float `_focus` (a `Tween` via `_go_to()`, `FOCUS_SECONDS` 0.5, cubic ease-out) decides every card's x position, scale, horizontal squash (`SIDE_SQUASH`), brightness and z-index in `_update_cards()`; cards >= 3.2 away are hidden, beyond 2.2 they fade. Click a side card = bring it to the middle, click the focused card = open the detail page (`_on_card_clicked()`); drag with flick inertia, mouse wheel, ui_left/right and ui_accept all go through `_on_row_input()` / `_unhandled_input()`; the arrows step one card. `CampaignCard` now emits `pressed` on mouse RELEASE inside it (not accepted, so the row sees the same events for dragging; `MOUSE_FILTER_PASS`). Checked in a real 1152x648 window with fake cards; drag/flick feel and real cover art not tried. Real perspective (SubViewport + shader) was left as an optional step 2. **Options > General "original props" checkbox** refreshes itself: `AssetImportPanel.import_finished` -> `VoiceSettingsDialog._refresh_props_check()` (also on `open()`), so it unlocks after an import without a restart.

**Restart offer after an import (2026-10-27)**: the running app keeps the imported models, pictures and game data in static caches / the resource cache, so a restart is needed to see them; when at least one step of an import worked `AssetImportPanel._offer_restart()` asks "Restart now / Later" (inside a mission it warns the mission will be closed) and `_restart_app()` does `OS.set_restart_on_exit(true, OS.get_cmdline_args())` + `quit()`. The helper logic was checked headlessly; the dialog and the real restart were not tried.

**Options trimmed outside the main menu (2026-10-27)**: `VoiceSettingsDialog` only shows what affects playing when it is opened from a mission (`live = true`) or the campaign player (`main_menu = false`, set by `CampaignPlayer`): the tabs General (camera, line-of-sight rule) and Voice. The Game assets, Community and AI tabs and the "original props" and update-check boxes are main menu only (`menu_only = main_menu and not live`). Checked headlessly (tabs and checkbox counts for the three modes); not seen on screen.

**App-wide theme (2026-10-27, branch `feature/app-theme`, step 1)**: `AppTheme` (`scripts/AppTheme.gd`, static) is the look of the whole app in the menu's spirit - a dark violet palette (`BG_*`, `BORDER*`), an orange accent, and **Cinzel for headings and buttons only** (body text, text boxes, check boxes, dropdowns and popup menu items keep the normal font). `populate(theme)` fills a Theme with styles for Button (framed, hover/pressed/disabled), MenuBar, TabContainer/TabBar, Panel/PanelContainer, AcceptDialog/PopupPanel, Window (title font + embedded border, copied from the default style so the title bar margins survive), LineEdit/TextEdit, Tree/ItemList, PopupMenu, ProgressBar, separators, our own check box pictures (`_check_icon()`; the default ones vanished on dark panels) and the label variations `HeadingLabel` (Cinzel, light blue), `TitleLabel` and `CaptionLabel`; anything it does not mention falls back to Godot's default theme, and a hand-made override in a script still wins. **It is the PROJECT theme**: `project.godot` has `gui/theme/custom="res://theme/app_theme.tres"` (an empty stub) and the `AppThemeSetup` autoload fills `ThemeDB.get_project_theme()` at startup - a theme set on the root window does NOT reach controls under a non-Control parent such as a CanvasLayer (the Creator and the mission HUD), the project theme does (found by a probe: a Button under a plain Node got size 16 instead of the theme's 14). Cinzel is wider than the normal font, so buttons are 13 px with 8 px side margins (at 12 px margins the Creator palette's Floor/Prop/Underlay/Misc row pushed the side panel off a 1152 window). Section headings in the editors/dialogs use `theme_type_variation = &"HeadingLabel"` (`CampaignEditor._section`, `NarrativeWindow._section`, the `_heading()` helpers of BriefWindow/PlanWindow/ManuscriptWindow/StageDialog/CommunityPanel/DebugPanel) and the dialog titles `TitleLabel` (Options, Embark, the log dialogs). `AppTheme.heading(label)` is the helper for new code. **The editors keep the normal Godot look (user decision, same day)**: the theme is for the play parts and everything reachable from the main menu (menu, New game, Options, Community, campaign player, mission player and its dialogs). `AppTheme.classic()` builds a theme that gives every item the app theme defines its default value back (copied from `ThemeDB.get_default_theme()`, the Cinzel variations get the normal font), and `AppTheme.apply_classic(control)` sets it on a control: `CampaignEditor._ready()` does it on its root and the Creator scene has an `EditorLook` node (`scripts/EditorLook.gd`) under `CanvasLayer/MainLayout`; windows opened by an editor inherit it, so the editors' own dialogs stay classic too (a theme on a control reaches its children and child windows only, which is why it is not set on the root window). New editor-side screens must do the same (add an `EditorLook` child to the top control). Checked in a real 1152x648 window: the campaign editor (and a dialog opened from it) and the Creator are back to the default grey look, the main menu and a dialog opened from it stay violet; the earlier checks of Options and the mission embark screen still apply; all 201 scripts loaded clean before this change. Not done: scrollbars (still the default look), the plain grey clear colour behind the 2D editors (`rendering/environment/defaults/default_clear_color`, would also tint the 3D views), the hand-styled HUD pieces (combat view, End Phase, HUD popups) and the designer's art in dialog frames (step 2/3).

**Dialog rules (user decision 2026-10-27): dialogs are plain, not fancy.** The game runs full screen, so a dialog is just a panel on the screen: (1) **static** - a fixed size, no resizing and no moving (no draggable title bars, no resize handles; for a `Window` dialog that means `unresizable` and nothing that invites dragging), no animation or decoration beyond the app theme; (2) **the size never depends on what is shown** - switching a tab, a status text or a list growing must not make the dialog jump: build the body as a fixed-size `Control` (`custom_minimum_size`, `clip_contents = true`), put the `TabContainer` / content in it anchored full rect, and let every page scroll inside (a container whose minimum size follows its content, like a TabContainer that takes the largest or the current page, is what made the Options dialog change size per tab); (3) one plain Close / OK row at the bottom, standard controls only. **Options (`VoiceSettingsDialog`) is the first one reworked**: `BODY_SIZE` 700x440 for the tab area, the dialog is 716x539 on every tab (measured: General, Voice, AI, Game assets, Community), the Community page (677 px wide content) scrolls inside it. It was already a plain `Control` over a scrim, so it never was movable. The other dialogs (embark, monster dialogs, the editors' windows...) follow these rules as they are reworked, one by one.

**Campaign setup page (2026-10-27, branch `feature/app-theme`)**: *Begin campaign* no longer opens a name dialog and, after it, a hero voices dialog - it opens ONE full-screen page, `CampaignSetupPage` (`scripts/CampaignSetupPage.gd`), in the style of the begin campaign page (the designer's `bg_detail.jpg`, back arrow, shadowed title, the plaque Start button). It is the place for everything chosen once per game and is built from SECTIONS (`_section(column, title, width, hint)` + controls, two columns: save game on the left, hero voices on the right, room for more under them). Now: the language, the difficulty (below), the save game name (prefilled with the date and time, live check: empty or already used = red message and Start disabled, Enter starts) and - only when narration is installed - the voice of each hero (`HeroVoicesPicker`, `scripts/HeroVoicesPicker.gd`, the voice rows factored out of `HeroVoicesDialog`; defaults are filled in, so Start is always one click). `confirmed(save_name, hero_voices, language, difficulty)` -> `CampaignPlayer._on_setup_confirmed()` creates the save game (`_begin()`), stores `hero_voices` and goes on with the campaign / act introductions; `cancelled` (back arrow) returns to the library page, nothing is created before Start. `HeroVoicesDialog` (now a thin `unresizable` window around the same picker) is only used by `_ensure_hero_voices()` for a save game that has no voices yet because narration was installed later. The old `_name_dialog` / `_name_edit` of `CampaignPlayer` are gone. Checked in a real 1152x648 window (two columns fit without scrolling) and with a scene test: a taken name and an empty name block Start, a fresh name creates the save game with the six default voices and removes the page.

**Difficulty (2026-10-31)** - a number 1-4 with a name (`Difficulty`, `scripts/Difficulty.gd`, an enum namespace): 1 Apprentice, 2 Adventurer (the default, the game as designed), 3 Veteran, 4 Nightmare. **Chosen** on the campaign setup page (a Difficulty section; the start value is the player's last choice, `PlayerSettings.mission_difficulty`), stored in `CampaignState.difficulty` (older saves = 2), and **changeable only at embark time, before each mission** (`EmbarkDialog.difficulty` picker on the party page, for campaign missions AND single missions; MissionPlayer sets it before `ask_roster()` and `_store_difficulty()` keeps the answer in the campaign save plus `PlayerSettings.mission_difficulty`, so the next mission, single mission or new campaign suggests the last choice). Not changeable during a mission. A mission outside a campaign uses `PlayerSettings.mission_difficulty`; a campaign mission gets `GameState.campaign_difficulty` (set by `CampaignPlayer._play_mission()`); a debug fast start or a resumed save skips the embark screen and uses the stored value / the saved variable. **Effects**: (1) the **variable `difficulty`** (1-4) is a built-in INT of every mission (`MissionRuntime.BUILTIN_TYPES`, read-only, in all the variable pickers; saved with the other variables) AND of the campaign (`Campaign.BUILTIN_VARIABLES`, read-only via `READ_ONLY_VARIABLES`, so chapter conditions, side quest conditions and narrative conditions can read it, and `mission_inputs` can hand it to a mission variable); e.g. a monster spawn condition `difficulty >= 3`; (2) **monster level**: `MissionRuntime.register_monster()` spawns every monster at `template.shifted_level(monster_level_shift(template))` (never below 1) and `MonsterTemplate.resolve(level_shift)` reads the base and additive level tables at that level. The shift is a **formula** (`LevelFormula`, `scripts/LevelFormula.gd`): `MissionData.level_formula` is the mission's default ("" = `LevelFormula.DEFAULT` = `difficulty - 2`, i.e. -1/0/+1/+2), `MonsterTemplate.level_formula` overrides it per monster ("" = the mission's, `0` = ignore the difficulty). The formula can use `difficulty`, `player_count`, `round_number`, `level` (the monster's authored level) and the mission's INT variables, plus min/max/clamp/abs/sign/floor/ceil/round/pow/sqrt; it returns a number that is rounded down and clamped to +-20; `/` between whole numbers is a whole division. The text runs through Godot's `Expression`, but only after `LevelFormula.check()` has verified every character and name against a whitelist (no `.`, strings, brackets, or other calls), so a formula inside a shared mission cannot call anything else; a broken formula shifts nothing and warns. Editing: Mission menu > "Monster levels…" (the mission default) and a monster's properties > "Level shift…" (use the mission's formula or its own), both in `LevelFormulaDialog` (presets, a check of the text, and a preview of the shift per difficulty and party size); each change is one undo step. Headless-checked (formulas, malicious texts rejected, mission default with a custom variable, monster override, broken formula, clamp at level 1, dialog builds); the dialog was not seen on screen, so a monster is weaker/stronger through the tables the author already made (a table without rows is unaffected; `RuntimeMonster.level`, and so level-based ability numbers such as Mend, use the shifted level). Monsters already on the board keep their numbers. Headless-checked (levels 2/3/4/5 and hitpoints for difficulty 1-4, 9 clamps to 4, a condition on the variable, the campaign variable, setup page result, embark picker); not seen on screen. Not done: a mission-authored per-difficulty text, difficulty-dependent loot/XP.

**Monster groups (2026-10-31)** - a reusable, NAMED list of monsters of a mission, so the same encounter can spawn at two spots without being built twice. `MonsterGroup` (`scripts/MonsterGroup.gd`: `id`, `group_name`, `monsters` in spawn-tile order) lives in `MissionData.monster_groups`; a Spawn Monsters effect points at one with `Effect.spawn_group_id`. **An effect uses EITHER its own list (`spawn_monsters`) OR one group, never both**: choosing a group clears the own list, going back to "own list" gives an independent deep copy of the group's monsters. `MissionData.monsters_for(effect)` returns the list that applies (used by `MissionRuntime.apply_effect()`), `find_monster_group()`, `group_use_count()` (counts effects incl. Test branches and monsters' defeat effects), and `collect_monster_templates()` includes the groups' monsters so library template updates reach them. Editing: the effect row's "Monsters…" window (`EffectEditor._open_spawn_monsters_editor()`) has a source picker (own list / Group: name), "Make a reusable group of this list" (moves the list into a new group "Group N"), the group's name field, "Used by N spawn effects - changing this list changes all of them", "Duplicate group" and "Remove group (keep monsters here)" (only while no other effect uses it); the row's button then reads "Group: <name>…". Every change is one undo step. Headless-checked (make a group, two effects at two spawns spawn it, uses count, duplicate/remove availability, leaving a group copies independently); the window was not seen on screen.

**Surprises: unaware monsters (2026-10-31)** - a group of monsters can spawn UNAWARE: the players see them (position, hitpoints, conditions) and can attack them, but they are skipped in the monster phase - no attack, no tactic (`MissionPlayer._run_monster_attacks()` / `_run_tactics_step()` leave out `RuntimeMonster.unaware`; affliction and condition clean-up still run). **Authoring**: a Spawn Monsters effect has an "Unaware: no/yes…" button (`EffectEditor._open_surprise_editor()`) with `Effect.spawn_unaware`, `spawn_wake_on_attack` and `spawn_wake_on_status` (both default on) and `spawn_wake_conditions` (the shared condition list). **Group** = everything one Spawn Monsters effect firing created (`RuntimeMonster.spawn_batch`, set by `MissionRuntime.mark_spawn_batch()` from `_run_monster_spawn()`; also `spawn_group_id` = the MonsterGroup and `spawn_area_id` = the MonsterSpawn it came from); the whole group wakes together (`MissionRuntime.wake_monsters(seeds, reason)`, one `monsters_woke` signal). **Wake-up set**: (1) the wake conditions hold (`check_wake_conditions()`: at the start of every monster phase, before anyone acts, and after every player action in `_on_objectives_progressed()`); (2) any attack on one of them (`resolve_attack()`, also manual damage from the monster manage dialog) when `wake_on_attack`; (3) a status condition put on one of them (an attack that applies one, `add_condition()`) when `wake_on_status`; (4) the **Wake Monsters** effect (`Effect.Type.WAKE_MONSTERS`, appended): all unaware monsters, those of one monster group (`spawn_group_id`) or those spawned at one spawn area (`target_object_id`); plus (5) a "Wake up" button in the monster manage dialog. No attack bonus on a surprised monster. The table is told by a "The monsters wake up!" dialog with the reason once no dialog is open (`_on_monsters_woke()`; the monster phase waits for the notices); the M view labels a surprised monster "Unaware". Saved (`RuntimeMonster.to_dict()`: unaware, wake rules, batch, group, area). Headless-checked (spawn unaware, attack wakes only its own group, conditions, status with attack waking off, the Wake effect in its three forms, save round trip, manual damage, the editor rows); the monster-phase skipping and the wake dialog were not run in a Player.

**Condition / Set Variable values follow the variable's type (2026-11-01)** - found in the Summoning Cave: two spawn effects were gated by a condition on a BOOL variable with `value = null`; the value editor showed null as an empty String field and the runtime rejects it as a type mismatch, so the condition was false for good and nothing spawned. `EffectEditor.build_condition_row()` / `build_effect_row()` (Set Variable) now start an unset value at the variable's zero value (`_declared_type_of()`, `_zero_for_type()`), reset it when another variable of a different type is picked (and rebuild the row, deferred), and `_build_value_editor()` stores a value of the newly picked type at once instead of only changing the visible widget. Existing files with a null value are fixed silently when the row is built. Headless-checked (null -> false for a bool variable, picking Bool stores false); not seen on screen.

**`ASK_QUESTION` (new 2026-11-01)** - a twelfth `Effect.Type` (appended): a yes/no question to the table, for facts the app cannot see ("is a hero on tile 4 at the start of the monster phase?"; the wording is the author's, the question is open). Like a Test but with no roll and no accumulation: the question text is `Effect.message` (so it is translatable and takes `message_variables` `$1`/`$2`, same message box + "Variables…" button as Show Message), "Yes" applies `pass_effects`, "No" applies `fail_effects` (any effects, incl. Wake Monsters, Spawn Monsters or another question). `MissionRuntime._run_question()` -> `dialog.ask_yes_no()` then `apply_effects()`; fired from a trigger at a round checkpoint (e.g. Before the monster phase) it makes the "wake the monsters if a hero is there" flow. Editor: "Ask Question" in the type picker, "Edit answers…" opens `EffectEditor._open_question_editor()` (Yes / No effect lists). Headless-checked with a stub dialog (both answers, `$1` filled, editor row + window build); the dialog was not seen on screen, and the question is not written to the quest log.

**Multiple languages (branch `feature/multi-language`, 2026-10-28, phases 1-2 of the plan; phase 3 on is NOT built)**. Goal: campaigns and missions in several languages, and the app's own texts translated. Decisions: editors stay English (their own UI), a campaign game's language is chosen when it starts and never changed (logs would mix), first app languages English + Spanish (+ Dutch for testing), narration per language where voices exist, voice control English-only for now, the baked button lettering is reused for all languages. **Authored text = a map `{language code -> text}`** (`LText`, `scripts/LText.gd`): each of ~30 text fields (campaign / act / chapter / side quest / offer / place titles and stories, narrative step text and question, answer text and reply, mission name, objective / prop action / prop description, Show Message and loot title / text, monster custom name / prefix / postfix / defeat text, monster action and tactic texts) keeps its name and its String type for READING and is stored as `<name>_texts: Dictionary`: `var title: String` is a computed property (`get` = `LText.pick(title_texts)`, `set` = `LText.put(title_texts, value)`), so no reader changed. **Old files load unchanged**: a plain `title = "..."` line in a file runs through the setter, and while `LText.loading` is true (set by `LText.load_file()`, which `CampaignIO` / `MissionIO` / `MonsterArchetypeLibrary` loads use) it is filed under `LEGACY_LANGUAGE` "en"; it becomes a map the next time the file is saved (verified against the real campaigns, missions and a package). **Reading order** (`LText.reading_order()`): `LText.preferred` (the player's list, or for a campaign game the save game's language first) -> `LText.fallback_language` (the content's `default_language`, set by `CampaignPlayer._apply_language()` and `MissionPlayer`) -> "en" -> any text. **Writing** goes to `LText.write_language()` = `edit_language` ("" = fallback_language) - the editors will set it in phase 3; today they write the default language. Identifiers are NOT translated: ids, `reference_name`, variable names, file names, mesh names, character names (the `[Name]` tags stay identical in every language). Things that copy text by hand must copy the maps: `MonsterArchetype.deep_copy()` / `signature()` and `MonsterAction` / `MonsterTactic.copy_full()` do, `CampaignCombine._join_texts()` joins per language, `CommunityLibrary._with_version_in_name()` adds " (vX)" to every language of the name (and still handles the old plain line). New fields: `Campaign.default_language`, `MissionData.default_language` ("en"), `Campaign.offered_languages()` / `best_language(preferred)`, `CampaignState.language` (""= a save game from before; the player's list decides). **Setting**: `PlayerSettings.preferred_languages` (ordered, never empty, default = the OS language then English, section `[language]`), edited in Options > General (`LanguageListEditor`: up / down / remove / add), applied to `LText.preferred` at startup and on change; `MainMenu._ready()` resets the reading order after a campaign game. **Setup page**: a Language section (a picker of the campaign's `offered_languages()`, starting with the best match of the player's list; one language = just its name) says it cannot be changed once the game has started; `CampaignPlayer._begin(folder, name, language)` stores it in the save game and applies it before the introduction is logged. The library cards list `offered_languages()`. Headless-checked: pick order, setter / put / duplicate, legacy loading of the real campaigns and missions, saving and reloading the new format, archetype / tactic / action copies and signature, the version suffix on map and plain files, a package build + read + install round trip with a Dutch text, the settings list; the setup page and Options screens were looked at in a real 1152x648 window. **Phase 3, authoring UI (2026-10-28)**: both editors have a `LanguageBar` (`scripts/LanguageBar.gd`: a picker with the default marked plus ONE "Languages" menu button (Manage languages…, Translate…) - the campaign editor's menu bar row and the mission editor's `CreatorToolbar`, where only the picker stays and the menu became the top-level **Languages** menu of the MenuBar, next to a new top-level **AI** menu holding "Generate stage…" (`CreatorToolbar._build_top_menus()`, `LanguageBar.menu_in_bar = false`; checked in a real window); the first version had a label and two buttons and made the toolbar ~1093 px wide, which broke the menu bars - now the whole toolbar needs 959 px, measured in a real 1152x648 window). Choosing a language calls `LText.use_for_editing()` (stored in `GameState.editor_language` so it survives a debug play round trip; MainMenu clears it) and refreshes the panels: every text field shows the editing language's text, or the default language's while that has none, and `LText.put()` refuses to write the unchanged fallback back as a fake translation. `LanguagesDialog` (`scripts/LanguagesDialog.gd`, fixed 700x600, undo-tracked through the editor's commit): per language the completeness ("N of M texts"), Edit in this language, Make default, "Fill empty texts with the default's", "Move texts to…" (content filed under the wrong code, e.g. old plain text that was loaded as "en"), Remove (with its texts), add a language, export / import ALL texts as CSV (`TextWalker.to_csv` / `from_csv`, keyed by object path + field; unknown keys are counted and skipped). `TranslationWindow` (`scripts/TranslationWindow.gd`, full-screen like the story window): every text next to the original in the reading language, missing ones first and marked, edit in place, optional AI draft ("Translate from X" through `AiClient`; nothing applied without a click); **"Translate all missing" runs `PARALLEL_REQUESTS` (4) workers at once** - each with its own `AiClient` (one request per client; `AiClient` work files are named per instance), taking the next text from a shared queue; Stop cancels the requests on their way, 3 failures before any success stop the batch, a result is only applied when the `[Name]` tags survived. Checked with a stub client (9 texts, peak 4 at once, 1.5 s instead of 4.5 s); not tried against the real API / Claude Code. **All texts view (2026-12-05)**: Languages > "All texts…" (mission editor top menu, campaign editor's Languages button; `LanguageBar.all_texts_pressed`) opens the same `TranslationWindow` with `open_all(language)`: every text of the mission / campaign in ONE language (picker = the editing language at first), no translation side and no AI, a list with where it is used + its first line ("(empty in X)" when that language has none) and an editable box. The ORIGINAL is now editable in the translate view too: `_commit_current()` writes the original box into the source language and the translation box into the target language (one undo step, "Edit text" / "Translate"); when an original that has translations changes, the status line says once which translations to check. Both views have a "Search…" field (every word must be in the text in any language or in the last two steps of its path). **Fits the screen**: the header was 1297 units wide (wider than the 1152 game window), which pushed Close off the screen; the header is now an `HFlowContainer` that wraps onto a second row with Close kept at the top right outside it, the list / location label minimum widths are 300, and the status line wraps (a long AI error widened the window too) - measured: 910 x 472 minimum in a 1152 x 720 window. Headless-checked (edit the original, both boxes in one commit, the warning, search); not seen on screen. `TextWalker` (`scripts/TextWalker.gd`) finds every `*_texts` map by reflection (embedded monster archetypes are skipped: they are translated in the monster template library), and is the only place that knows the data shape. `LanguageListEditor` is the ordered preferred-languages list in Options. `Campaign.languages` / `MissionData.languages` stay in step with the texts through the dialog. Headless-checked with the real campaigns and DemoMission2 (add / remove / rename / copy, CSV round trip, completeness) and looked at in real 1152x648 windows (campaign editor, mission editor toolbar, dialogs). **Not done**: per-language manuscripts / AI plan and briefs, a per-field "translate" AI button, per-language spell check dictionaries beyond English (`SpellChecker.is_active()` just switches the check off for other languages). **Still to do** (plan): phase 4 the app's own texts (about 950 literal strings, zero `tr()` today: wrap with `tr()`, gettext `.po` files in `translations/`, named placeholders, a check script for unwrapped strings and placeholder mismatches, ids separated from display text, the game-data export per language, fonts for non-Latin scripts, game-made texts such as condition names and part effect lines); phase 5 narration per language (Piper voices and the story teller / hero voices per language; Whisper `small.en` and the voice-command parser stay English); phase 6 polish (library cards highlight playable languages, a warning when none of the preferred ones exist, a mid-session language switch later).

**More UI languages (2026-11-04, branch `feature/more-languages`)**: the app's own texts are also translated into French, German, Italian, Portuguese (Brazil), Polish, Czech, Hungarian, Russian, Korean, Simplified (`zh`) and Traditional (`zh-TW`, locale `zh_TW`, file `translations/zh-TW.po`) Chinese - the game's 13 languages minus nothing (all of them; Dutch is ours only). Source files `tools/i18n/<lang>_1.txt` (`N|text`, edit BY ID - ids have gaps - and keep placeholder order); `build.py` knows `LANGS` and `PLURALS` (pl/ru/cs 3 forms, ko/zh/zh-TW 1 form, the rest 2) and `P` lines need one form per plural form; `python tools/i18n/register.py` writes every built .po into `project.godot` and `PlayerSettings.UI_LANGUAGES`. Key terms (conditions, damage types, materials, injuries, trinket/weapon names, game title) come from the game's own glossary tables (`TERM_*` in the localization export); Czech has almost no game glossary, Hungarian/Korean only partly, so those use our own wording. **All translations are machine-made - a native speaker should review them.** `CampaignInfo.LANGUAGES` (content languages, `MAX_LANGUAGES` 14) lists the same languages; `CampaignInfo.canonical(code)` normalises case (`zh-tw` -> `zh-TW`) and is what `LText.clean_codes`, `clean_languages` and the CSV import use. The OS language default maps zh_TW/HK/MO to `zh-TW`. Cinzel has no Cyrillic/CJK: Godot falls back to a system font (the main menu was screenshotted in ru, ko, zh-TW and looks fine). Plurals checked headlessly for cs/ru/pl/zh/ko; long German/Russian/Polish strings in dialogs and the Options dialog were not checked for overflow, and narration/voice control stay English (Spanish/Dutch have narration packs).

**The app's own texts are translated (Phase 4, 2026-10-29, branch `feature/multi-language`)**: the player-facing scripts (the list is `tools/i18n/player_files.txt`; a name followed by `tr` means "only explicit `tr()` calls are extracted from this file") use Godot's translation system. English literals are the msgids (there is no en file); `translations/es.po` and `nl.po` (generated, ~730 texts + 5 plural entries each) are registered in `project.godot` `[internationalization]`. Plain label / button / tooltip / title text translates by itself when it exactly matches a msgid; every sentence that is formatted (`"... %s" % x`) or glued is wrapped: `tr("...") % x` in a node, `TranslationServer.translate("...")` in static functions and data classes (`tr()` cannot be used in a `const`, so those became functions), `tr_n(singular, plural, n)` / `translate_plural` for plurals (the .po files carry `Plural-Forms: nplurals=2`). Multi-line source strings are written with `
` now. Texts built from lists or run-time names (damage kinds, materials, weapon types, conditions, `Wounded` ...) are in `tools/i18n/extra_msgids.txt`. **UI language** = the first of `PlayerSettings.preferred_languages` that the app is translated into (`PlayerSettings.UI_LANGUAGES` = en / es / nl; add a code there when a new .po is added), applied by `apply_ui_language()` at startup and whenever the list changes (`TranslationServer.set_locale`). **Editors stay English**: `AppTheme.apply_classic()` sets `auto_translate_mode = DISABLED` on the editor roots. Language pickers show the native name (`CampaignInfo.native_name()`: "Español"). Voice prompts / hints stay English (`tools/i18n/ignore.txt`). **Workflow when a player-facing text changes**: run `python tools/i18n/check.py` (lists formatted/glued sentences without `tr()`, then runs `extract.py` and lists texts without a translation in each language), add the missing lines to `tools/i18n/<lang>_N.txt` (`N|text`, `PN|singular|plural`; the numbers are stable, kept in `tools/i18n/ids.txt`, new texts get the next number) and run `python tools/i18n/build.py` (writes the .po files, keeps leading / trailing spaces and `
`, and reports placeholder mismatches). **Switching the language while screens are open**: text put into a widget with `tr()` keeps the language it was built in (a label with a literal English text re-translates by itself, a `tr()` result does not), so `PlayerSettings.ui_language_changed` is emitted when the UI locale changes and `MainMenu` (`_rebuild_for_language()`) and `VoiceSettingsDialog` (`_rebuild()`, keeps tab and visibility) build themselves again; other screens (campaign player pages, mission HUD, open dialogs) show the new language the next time they are built. A new language = a new `<code>_*.txt` set, `LANGS` in `build.py`, the .po path in project.godot and `UI_LANGUAGES`. Checked: all 212 scripts load, lookups / plurals / static lookups / the editor opt-out run headless, main menu, Options and the Load page looked at in a real 1152x648 window in Spanish and Dutch. **Translations are my own (machine) work - a native speaker should review them.** **Not done**: the editors, AI prompts, debug and import-tool text, texts that come from the user's game-data export (stay English), the gameplay screens (HUD, combat view, campaign map) not looked at in another language, weapon / monster / recipe names from the game data, narration per language (phase 5), voice commands in other languages, a check that the .po files are included in an exported build (add `translations/*` to the export include filters if they are missing).

**Logs are stored per language (branch `feature/language-switching`, 2026-10-29, step 1 of switching language mid-game)**: so that the quest log / campaign log never mix languages and a later language switch can show the whole log in the new language, a log entry is written ONCE but stored for EVERY language of the content. `LogText` (`scripts/LogText.gd`): `LogText.of(builder)` runs a builder (a Callable that returns the text) once per recording language - each time with `TranslationServer` set to that language's UI locale (English when the app has no translation for it) and `LText.preferred = [code]` - and returns a language map `{code: text}` (the same shape as authored texts). `LogText.languages` (set by `CampaignPlayer._apply_language()` = the campaign's `offered_languages()`, by `MissionPlayer` = the mission's, reset by `MainMenu`; the language being read is always included). `Journal.add(title, pages)` and `CampaignState.add_log(title, pages)` take a msgid / Callable / map for the title and Callables / maps / finished Strings for the pages and store the maps; `LogDialog` shows `LogText.show(value)` = `LText.pick(map)`, i.e. the language the game is read in NOW (a plain String from an older save is shown as it is, titles of old entries still go through `tr()`); `SaveGame.journal_entries` and `CampaignState.log_entries` keep their `Array[Dictionary]` shape, the values are maps now. `PlayerDialog.ask_ok(text, ..., log_title, ...)` accepts a Callable as `text` and as `log_title` (it shows the text built in the current language and logs the builder), `ask_narrative(..., log_pages)` and `ask_attack_outcome(log_text, log_title)` likewise. **A builder runs several times, so it may only FORMAT** (read state, `tr()`, pick texts): dice, `pick_random()`, `give_injury()` and the like are done once BEFORE the builder and captured (see `_apply_wound()`, `_run_time_passes()`, `_horn_of_courage()`). Converted: monster attack / action / tactic / interrupt lines (`MissionPlayer._who()`), affliction, defeat + loot (`MissionRuntime.loot_collected` now carries Callables, `loot_summary()` is the pure text of some loot), wound, Horn of Courage, Brew Basket, Tarnished Brooch, Undying Skull, objective changes, stage setup pages, time passes, tactics, game over, Show Message effects, the attack outcome, monster manage dialog lines, campaign log entries (chapters, side quests, acts, narrative chapters, save moves). **Not yet language-proof (still plain strings written in the language of that moment)**: the part / trinket effect lines of `PartEffectRunner` inside the attack outcome and Fae Crystal popup (`part_lines`, `part_notes`), monster names and defeat texts that were copied into `RuntimeMonster` at spawn, the current-objective label, and every OTHER screen's widget texts (they rebuild from `ui_language_changed` only where that was wired). **Switching the language of a game (2026-10-29)**: `CampaignState.language` is changeable now. `VoiceSettingsDialog` has `game_languages` / `game_language` / `game_language_changed` (set by its owner before `open()`): when the game has several languages the General tab offers "Language of this game" (native names). `CampaignPlayer._set_game_language()` stores it in the save game, runs `_apply_language()` and redraws the page (`_refresh_view()`, the open popup); `MissionPlayer._set_game_language()` changes the reading order, stores it in the campaign save (a plain mission just keeps it for the session), redraws the objective label and the monster view; both also redraw on `ui_language_changed`. The setup page says the language can be changed later in Options. This is only reachable where Options is reachable, i.e. when the game can be saved. The logs re-read their entries in the new language when opened. **The game's own texts follow the content language (2026-10-29)**: the game ships its localization tables in 13 languages (English, Spanish, French, German, Italian, Portuguese, Polish, Czech, Hungarian, Russian, Korean, Chinese simplified + traditional; NOT Dutch; same keys everywhere, the 4th csv column is named after the language). `import_item_data.py` and `import_weapon_data.py` now write one `localization_<code>.json` per language (`user_data.LANGUAGE_CODES`: en es fr de it pt pl cs ru hu ko zh zh-TW) next to the English one, so the user must RE-RUN the asset import (importer PROTOCOL bumped to 3 on both sides, so an installed older tool is replaced). `ItemData.text_stamp()` = the language(s) the texts are read in (the first language of `LText.reading_order()` that has a file in the item / weapon export folder, English otherwise; `load_texts()` fills keys missing in that language from English). `ItemData`, `WeaponData`, `ArmorData`, `TrinketData`, `ConsumableData` and `RecipeData` compare that stamp in their `_load()` with the one their cache was built for and read everything again when it changed, so weapon / part / ability / armor / trinket / potion names and rule texts follow a language switch (static classes must NOT call each other in a loop: an `ItemData` -> `WeaponData` -> `ItemData` reference crashed the script VM - hence the stamp instead of a reset call). Checked headlessly: English, Spanish, Dutch falling back to French (second in the list) and back. Monster / activation / tactic texts imported into monster templates (`import_monster_data.py`, `MonsterGameImport`) are still English copies. **Spanish terms follow the game's own glossary (2026-10-29)**: the game's glossary tables (`TERM_*` keys, 202 term names in 13 languages) were compared with `es.po`: trinket = *Accesorio* (was Baratija), Dazed = *Conmocionado* (was Aturdido), Feats = *Proezas* (was Hazañas), conditions = *Estados* (was Condiciones; the game says Estados for heroes and "Estados de los enemigos" for enemy statuses) and ability = *Capacidad* (was Habilidad; *Habilidades* are the game's Skills). Everything else that overlaps already matched (Afligido, Confundido, Condenado, Debilitado, Expuesto, Ralentizado, Interrumpir, Misión, Oro...). Use the same table (`TERM_*` in the GlossaryLocalization asset, columns Spanish/French/German/Italian...) as the reference when adding fr / de / it. **Narration per language (2026-10-29, branch `feature/narration-languages`, Spanish and Dutch)**: Piper has voices for 12 of the game's 13 languages (+ Dutch); narration reads in the voices of the language the game is read in (`NarratorVoices.reading_language()` = first of `LText.reading_order()`, so a campaign game's own language; `Narrator.language()`). Every voice has a `lang` (English when absent); each other language is ONE downloadable PACK in `NarratorVoices.PACKS` (`voices` with a pitch-checked `gender`, `paths` model -> folder in the voices repository, `size_text`/`size_mb`) - **Spanish: Davefx (m), Sharvard man + woman (one 2-speaker model), Claude Mexico (f) ~200 MB; Dutch: Nathalie (f), Rdh (m), Pim (m), an audiobook speaker of the 'mls' model (f, speaker 3) ~270 MB** (genders confirmed by median pitch of a synthesized sentence; quality not judged by ear except that the user heard them and said the sound is fine). To add a language: a `PACKS` entry (+ a `LANGUAGES` code, sample lines, a story teller default = the first voice, `PlayerSettings.UI_LANGUAGES` is separate). `PiperInstaller.install_pack(lang)` downloads the engine when it is missing (a Spanish-only player never gets the English voice; `is_installed()` now means engine + any voice) and then the pack's models. **Story teller per language**: `PlayerSettings.storyteller_for(lang)` / `set_storyteller_for()` (English keeps `storyteller_voice`, others `storyteller_voice_<code>` in the config). **Hero voices per language per save**: `CampaignState.hero_voices` is `{lang: {hero: voice id}}` (an older flat dictionary counts as English) via `hero_voices_for()` / `set_hero_voices_for()`; the setup page's hero voice rows follow the chosen game language (`_fill_voices()`), `_ensure_hero_voices()` asks again when a game is resumed in a language it has none for and voices exist. **Characters**: an authored voice of another language is not used - the character gets a voice of the game's language picked from the name, of the same gender as the chosen one (`Narrator._character_voice()` -> `_random_voice(..., gender_hint)`; the M/F name prefix still wins). **No voice for the language** (none installed, or a language without a pack): `Narrator.speak()` stays silent, emits `language_unavailable` and shows a small hint at the bottom of the screen once per language per session; Options and the setup page say so too. **Options > Voice**: a 'Voices for:' language picker (starts at the game's language) drives the story teller picker, the sample sentence (`NarratorVoices.teller_sample_line()` / `sample_line()`, written per language, not through the UI language) and the 'Download <language> voices' button; Standard/Extras buttons are English only. Checked: both packs downloaded for real through `install_pack()` (names/paths right), pitch measured per voice, selection logic, hero voices legacy form, the setup page and Options built headlessly. **German and French packs added 2026-11-04** (each ~205 MB, 4 voices, genders confirmed by median pitch with the installed Piper): German = Thorsten (m, medium), Ramona (f, low), and two speakers of the 'mls' model (speaker 12 f 225 Hz, speaker 1 m 109 Hz; speaker 0 was slow/odd); French = Siwis (f), Tom (m), and the two speakers of 'upmc' (Jessica 0 f, Pierre 1 m); all `plain`, first voice is the default story teller. Run through the real `Narrator` headless (all voices speak, story teller path too); sound not judged by ear. Not done: the other 8 languages (data only, add `PACKS` entries; check which voices the rhasspy/piper-voices repository has per language first), asking for hero voices when the language is switched mid-game (they are picked from the name until then), Traditional Chinese (Piper only has Mandarin simplified voices), voice control and dictation stay English (`small.en`). **Still to do**: those monster template texts.

**Load game page (2026-10-28, from the designer's `Load Game screen.pdf`)**: `LoadPage` (`scripts/LoadPage.gd`, built by `CampaignPlayer._show_load()` from one entry per save game: {folder, key, group, campaign, progress, tag, texture, newer}) is a list of wide `SaveRow`s (`scripts/SaveRow.gd`: the campaign's cover cropped behind a dark left-to-right gradient, the save game's (group) name small and grey above the campaign name big and white, a small progress line, then the play button and his new delete button (`models/ui/button_delete.png`, from `Button_DELETECAMPAIGN.png`); **play = `nav_arrow.png` flipped, the same arrow the New game page uses** - there is no separate play art; an "Update to vX…" button shows left of them when a newer release exists). The rows turn like the New game carousel but vertically (`_focus` float, a tween, rows squash and dim away from the middle): the row height is the stage height / `VISIBLE_ROWS` (3.3), so about three rows are fully visible whatever the window height; drag with flick, mouse wheel, up/down keys, the up/down arrows (the nav arrow turned) and clicking a row above or below bring a row to the middle, Enter / the play button resume it, delete asks first (`CampaignPlayer._on_delete_save_pressed()`). The page uses the begin campaign page's backdrop (`bg_detail.jpg`). The old plain row list (`_save_row`, `_cover`) is gone. Checked in a real 1152x648 window with fake and with real save games (rows, long names, scrolled state, empty state); drag/flick feel not tried.

**Importer fixes (2026-10-27, v0.0.41)**: the packaged import tool had no "Original props" step - `build_importer.MODULES` (the hidden imports PyInstaller cannot see) lacked `import_original_props`, so the step failed in the downloaded tool and `user://original_props/descent-meshes.res` was never made (the "original props" option stayed greyed out). `build_importer.py` now refuses to build when a module of `asset_importer.STEPS` is missing from `MODULES`. `PROTOCOL` went 1 -> 2 (app `AssetImporter.PROTOCOL` and tool `asset_importer.PROTOCOL`): an installed tool is reused only when its protocol equals the app's, so **bump both whenever the steps or the manifest change**, otherwise older installed tools are kept. Not run against a real packaged build yet.

**Community moved into Options (2026-10-26)**: the main menu has no Community / Collection button any more - only the cog. `CommunityDialog` became `CommunityPanel` (`scripts/CommunityPanel.gd`, a VBoxContainer) shown as the **Community tab** of the Options dialog (`VoiceSettingsDialog`, only when `live = false`, i.e. from the main menu - not in a mission): the installed shared packages (Play / Open campaigns / Fork to edit / Remove), "Install by hand" (a package file or an https address, with the review popup that shows author, size and picture rights before anything is installed) and the address of the community list. The Browse online tab is gone: browsing and installing from the catalog is the New game screen's refresh icon + Install button (which skips the review popup - TODO: show the same summary there before installing). The dialog re-emits `play_mission` / `open_campaigns` for the main menu. 

**Newest version only (2026-10-26)**: when several versions of one package are installed side by side, the New game carousel shows only the newest (`LibraryPage._build_items()`, `CommunityLibrary.compare_versions()`); the community list likewise shows only its newest version per package, and only when it is newer than what is installed (so it appears as an update). Older installed versions stay on disk (save games on them keep working; the Community tab in Options still lists and removes them).

**Release dialog fits the screen (2026-10-26)**: `PackageExportDialog`'s form sits in a `ScrollContainer` and opens with `popup_centered_clamped(580x620, 0.9)` (also when re-opened after a form problem, `_reopen()`), so on a small window it scrolls instead of running off the screen (checked at 1152x648: it ends at y 619).

**Community list cache + auto fill (2026-10-26)**: `LibraryPage.auto_load_catalog()` (called by `CampaignPlayer._show_library()`) fetches the community list by itself when the page opens unless the cached one is younger than an hour (`CATALOG_MAX_AGE_SEC`); the spinner turns meanwhile and the refresh icon only forces an update (no extra setting yet - it contacts the catalog address each hour of use; offline it keeps the cached list). `LibraryPage` keeps the last community list in `user://community/catalog_cache.json` ({saved, entries}, re-checked with `CommunityService._clean_entry()` on load): it is shown at once (dimmed cards; no date line any more, 2026-10-27) without going online, and a fetch replaces it. *Begin campaign* still asks for a save game name, now prefilled with "Game YYYY-MM-DD HH:MM" (selected, so Enter starts it).

**Main menu look + credits (2026-10-12, updated 2026-10-16)**: the main menu has a background picture (`models/menu_background.png`, since 2026-10-16 the Brynn-at-the-campfire art; the first one, a
crop of a photo of a screen, was `menu_background.jpg`) under a 50% dark `ColorRect`, and a **logo** (`models/logo.png`, "ASCENT" in orange lettering, 1403x344, shown as a `TextureRect` named `Title` of the menu column at 480x118
instead of the old "Descent Engine" text), and a **Credits** page (`MainMenu.CREDITS`, a list of [role, name] pairs built into a third page of the menu column by `_build_credits_panel()`): Created by Arutha, "2D art - logo and main
menu background" by Ikkante (the user's "2D content guy"; the background and logo credit is assumed to be Ikkante for both new pictures - correct it if not). Add a line to `CREDITS` to credit someone.

## Community sharing (2026-10-13, branch `feature/community-sharing`, not merged - to be tested by the user)

**Publishing from the app (2026-10-13, same branch)** - the catalog side was manual (host the file yourself, paste an entry into `index.json` by pull request); now a
contributor publishes with one button and players still need no account. **App**: `GitHubClient` (`scripts/GitHubClient.gd`, a Node) = GitHub's **device flow** sign-in
(`begin_sign_in()` asks `github.com/login/device/code` for a short code, the player types it on github.com, `finish_sign_in()` polls `login/oauth/access_token`; handles
pending / slow_down / expired / denied / `cancel()`) + `call_json()` (JSON API calls; `as_form` for the two sign-in endpoints); the token is kept in
`user://community/github.json` ({token, login}, plain text), `sign_out()` deletes it. `CLIENT_ID` is the project's OAuth App (created by the user 2026-10-13, device flow enabled; the id is public by design, the device flow has no secret; the
app's callback URL is a dummy, the flow never redirects) - with an empty id the dialog says publishing is not switched on. Asking the REAL GitHub for a code with it works
(checked: a 9-character code, github.com/login/device, 5 s interval). Scope `public_repo` (GitHub has nothing narrower for "pull request from a fork"). `CommunityPublisher`
**Publisher fixes (2026-10-13)**: the repository owner can't fork their own repo, so when the signed-in login is the owner of the community repository the branch is made in that repository itself (no fork, no merge-upstream). The file is put on the branch with the git data calls (blob, tree, commit, branch update) instead of the one-call contents API - the contents call failed for the owner with `409 Repository rule violation ... timed out validating the rule` - and every call is tried once more after 4 s on a 409 or a 5xx (`_commit_file()`, `_call_again()`). Tested against a local mock of those endpoints (incl. a first 409); not against real GitHub, so the 409 may still come back if it is a real rule on the repository.
(extends it): `publish(path)` -> checks the package (`SharePackage.read`), refuses a version that is already listed, forks `pieterjanpintens/descent-engine-community` into the
player's account (waits until the fork exists, `merge-upstream` so an old fork is current), makes branch `submit/<id>-<version>` (reset if it exists), uploads the one file to
`packages/<id>/<id>-<version>.descentpkg` (contents API, base64; 45 MB cap `MAX_PUBLISH_BYTES`) and opens the pull request (a second publish of the same version updates the open
one and returns its URL). `PublishDialog` (AcceptDialog: package summary, sign-in with the big code + "Open github.com", Publish, the request's link, Sign out) opens from the
release result ("Publish to the community…" button in `PackageExportDialog`'s message; the old "paste this catalog entry" text is gone). The Community page's old
"Publish a package file…" button was removed 2026-10-15 - that page is for getting packages only. **Package ids need an author (2026-10-15)**: a release made with an empty author got the id
`anonymous.<name>` (a published file name `anonymous.finding-the-lost-scroll-1.0.1.descentpkg`) - not related to being signed in, the author field of the Release dialog decides it. Now the dialog
refuses an empty author, prefills it from the last author name or else the saved GitHub login, re-derives a remembered `anonymous.` id as soon as there is an author (`_id_for()`; a real remembered id stays
fixed so every version is the same package), the suggested version follows the author/name fields until the player types one, and `CommunityPublisher.publish()` refuses `anonymous.` ids. The manual import (choose a file / paste an https address) moved from the bottom of
the Installed tab to its own third tab, **Import**, after Browse online (`_build_import_tab()`); installing still jumps back to the Installed tab.
**Community repository** (`pieterjanpintens/descent-engine-community`, cloned next to this project; branch `in-app-publishing` there, not pushed): packages live IN the repository;
`tools/build_index.py` + workflow `build-index.yml` (on push to main) regenerate `index.json` (url = raw.githubusercontent, sha256, size) and `owners.json` (id -> the GitHub login that
first published it, taken from the merged pull request); `tools/check_submission.py` + workflow `check-submission.yml` (on `pull_request`: read-only token, no secrets, scripts taken
from the base branch) allow a pull request only to ADD `packages/<id>/<id>-<version>.descentpkg` files whose manifest matches, by the id's owner; a second job runs the app's own check
in the godot-ci container: **`tools/community/validate_packages.tscn`** in THIS project (`godot --headless --path <project> res://tools/community/validate_packages.tscn -- <folder>`;
a scene, not `-s`, because the data classes need the autoloads; exit 1 when a package is refused or its file name isn't `<id>-<version>.descentpkg`). `external.json` (optional) lists
packages hosted elsewhere. Moderation = the maintainer merges the pull request.
**Verified**: the whole sign-in + publish sequence against a fake GitHub server (form-encoded device calls, polling, fork wait, branch, upload byte-identical, pull request, the
re-publish path); the validator on a good package, a wrongly named one and a non-zip; the two Python tools in a throwaway git repository (good submission, wrong owner, edits to
other files / existing packages, rebuild keeps the first owner). **Not verified**: anything against the real GitHub (needs the OAuth App and an account - sign-in, fork, the 45 MB
upload limit, the pull request), the two workflows in GitHub Actions, the dialogs on screen. The validate job checks out this project's default branch, so it only works once this
branch is merged.

Sharing missions and campaigns as **packages** (design agreed earlier, see the memory note): nothing is updated in place, a package is only data, and
everything is checked as plain text BEFORE anything is loaded from it.

**Package** (`SharePackage`, `scripts/SharePackage.gd`, static): a `.descentpkg` = a zip with `manifest.json` (`format` 1, `type` mission|campaign, `id` = stable
`<author>.<name>` slug, `name`, `author`, `description`, `version` "1.0.0", `rights_confirmed` (the author states they may share the pictures), `files` {name: sha256})
plus the files: a mission = `mission.tres` only; a campaign = `campaign.tres`, the mission `.tres` files and the pictures (png/jpg/webp) of the campaign folder (flat).
`SharePackage.read(path)` verifies it all and returns `{ok, errors, manifest, files}`; nothing touches the disk. **What it checks**: the zip's central
directory is read by hand (`_zip_index`) so the UNPACKED sizes are known before anything is decompressed (zip-bomb safe; no zip64, no encryption); file names (flat, no `..`,
allowed extensions only: tres/json(manifest)/images), counts and sizes (64 MB package, 160 MB total, 8 MB per .tres, 16 MB per picture, 200 files), the manifest (valid id/version, every
file listed with a matching sha256, nothing unlisted), pictures (magic bytes, really decodes, <= 8192 px) and - the important part - each `.tres` as TEXT
(`validate_resource_text`): the file header must be `Resource` with the expected `script_class` (MissionData / Campaign), `ext_resource`s may only be `Script`s under
`res://scripts/` that exist and extend `Resource` (the app's own data classes), `sub_resource`s only `type="Resource"`, no other section (`[node]`...), no `resource_path`/`script/source`
property, and only plain-data constructors in values (`ALLOWED_CALLS`: Vector3i, Color, Array, ExtResource, ...; so `Object(...)` and `Resource("path")`, which could load code or other
files, are refused). Strings are blanked first (`_blank_strings`, same length) so story text with `[Name]` tags or header-looking lines can't fool or false-trigger the check - headers are
found by character offset. Real files (DemoMission2, both campaigns) pass. `build_mission(mission, meta, out)` / `build_campaign(folder, meta, out)` write a package and then run
`read()` on it, so an exported package is always importable.

**Installing** (`CommunityLibrary`, static): side by side, every version its own copy - mission -> `user://missions/community/<key>.tres`, campaign -> `user://campaigns/<key>/`
(`key` = id and version with dots as `_`; it shows in the campaign library like any campaign); " (v1.0.0)" is added to `mission_name` / `campaign_name` inside the file (text edit
after the checks) so versions can be told apart. Registry `user://community/installed.json` (entries whose files were deleted by hand are dropped when read). Same id + same version
= "already installed"; a higher version is just another copy. `remove()` only deletes inside the places it installs to (a campaign's save games go too). `compare_versions()`.
No in-place update, no migration.

**Getting packages** (`CommunityService`, a `Downloader`): `fetch_catalog(url)` reads a catalog `index.json` (`{format 1, packages: [{id, type, name, author, description, version,
url, sha256, size_bytes}]}`; entries that aren't valid or have no https url / sha256 are skipped; 2 MB cap) - the default catalog is `index.json` of the SEPARATE repository `pieterjanpintens/descent-engine-community`
(raw.githubusercontent.com `main`, `CommunityService.DEFAULT_CATALOG_URL`, changed by pull request so somebody looks at additions; its README explains how to submit; a local copy of it
lives in `../descent-engine-community`, created 2026-10-13 - the remote repo has to be created and pushed before the URL works; the
catalog address is editable in the dialog and kept in `PlayerSettings.community_catalog_url`); `download_package(url, sha256)` fetches a package (only https, a GitHub `blob` link is turned
into the raw link, 64 MB cap through `Downloader._fetch(..., max_bytes)` = `HTTPRequest.body_size_limit`, checksum from the catalog verified). A catalog package must also have the
id/version the catalog promised. Nothing is fetched without a click; no account, no server of ours.

**UI**: main menu **Community** button -> `CommunityDialog` (modal): *Installed* tab (rows with Play / Open campaigns / Remove, "Import a package file…" (native file dialog) and a paste-an-https-address
import) and *Browse online* tab (catalog address + Refresh, rows with Install / "Installed" / "Install this version (you have vX)"). Every import shows a summary first (what, author, size, picture
rights statement, other installed versions) and installs only on OK; a refused package shows why. Export: **File > Release…** (earlier called Export package) in the mission editor (the mission as it is in the editor,
no need to save) and the campaign editor (saves first) -> `PackageExportDialog` (name, author - remembered in `PlayerSettings.community_author` -, version, description, and for packages with pictures
the required "I made them / may share them" checkbox; name/version/description remembered per mission/campaign in `user://community/export_memory.json`), then a save-file dialog; the result
dialog shows a ready-made catalog entry (sha256, size; copied to the clipboard) to paste into that `index.json`.



**Releases, drafts and forks - play mode vs develop mode (2026-10-14, branch `feature/release-modes`)** - "an installed version must never change, and a bug in a
campaign must not strand a player's save". **Release** = anything in the `CommunityLibrary` registry (installed community packages AND the player's own releases,
registry `source: "own"`); **draft** = every other campaign folder / mission file (all older work is automatically a draft, no migration). `CampaignIO.is_release(folder)` /
`CommunityLibrary.entry_for_path(path)` answer "is it frozen?". **Read-only is enforced at the I/O layer**: `CampaignIO.save_campaign()` / `import_mission()` / `import_map_image()` /
`import_cover_image()` and `MissionIO.save_mission()` refuse a release; the editors only explain it. **Release** (File > "Release…" in both editors, `PackageExportDialog`, now the release dialog):
packs the draft (`SharePackage.build_*`, which re-reads it), checks it and installs it side by side (`CommunityLibrary.release_campaign()/release_mission()`); the package file is kept in
`user://community/releases/<key>.descentpkg` so "Save package file…" / "Publish to the community…" ship exactly what was released. The version is always suggested one patch above the
highest release of that package id (id remembered per draft in `user://campaigns/<key>/draft.json` or the export memory) and an existing version is refused. **Read-only editors**: opening a release in the
campaign editor shows a banner, locks the map (`CampaignMapView.locked`), switches every control in the side panel off (re-applied twice a second) and disables Save/Release; the Open menu lists
drafts, then a "Releases (read-only)" heading with the releases (`_open_folders` has "" for the heading). **Fixed 2026-10-15**: after a fork (or opening any draft after a release) the editor stayed locked - the controls switched off by `_lock_controls()` were never switched back on, and the map toolbar's Add buttons were never locked at all; now `_locked_state` remembers each control's previous value (`_lock_all()`/`_unlock_all()`, covering the side tabs AND the map toolbar) so a draft restores exactly. Headless-checked: release 13/13 + 3/3 controls locked, after fork 0 locked. The mission editor does the same for files in `user://missions/community/`
(`CreatorSaveLoad.read_only`, banner in the Toolbar, controller input off). **Fork** (`CampaignIO.fork()`, `CommunityLibrary.fork_mission()`; banner button, "Fork to edit" in the Community dialog): copies
the release into a NEW draft (no save games, " (v1.0.0)" stripped from the name, `draft.json` {forked_from_id/version}). **Play mode**: `CampaignPlayer`'s library has a shelf of releases and a
separate "In development" shelf of drafts; `CampaignState.campaign_id/campaign_version` record what a save was started on; saves on drafts are tagged "[playtest]" in the Load list.
**Dangerous operations**: (1) a save is bound to an immutable release folder, so editing can't reach it; (2) **`SaveUpdater`**: a newer release of the same package id makes the Load list show "Update to vX…":
`check()` blocks (errors: completed/available chapter, act or mission file missing in the new version) or warns (variables dropped/added, purchases/side quests gone), and `apply()` writes an updated
COPY ("<name> (vX)") next to the new release - the original save is never touched, so there is nothing to undo; (3) `CampaignIO.save_state()` writes to `_tmp/` and moves into place, keeps the previous
state in `_backups/<key>.tres`, and `load_state()` falls back to it when the save can't be read (the `_tmp`/`_backups`/`_removed` sub-folders are never listed as saves); (4) `CommunityLibrary.remove()` moves a
campaign's saves to `user://campaign_saves/_removed/<folder>/` instead of deleting them and the dialog says how many. **Verified** headlessly in a throwaway user folder (31 logic checks: release, double release refused,
write-to-release refused with byte-identical file, fork, atomic save + corrupt-save fallback, update check/copy/original untouched, removal archives, mission release/fork; and scene checks: editor read-only + fork, library shelves,
load page, release dialog suggests the next version, community dialog, mission editor read-only + fork). **Not seen on screen**: banners, the Open menu headings, the shelves, the update confirm text. **Not built**: a "restore previous
state" button for `_backups` (it only kicks in automatically for an unreadable save), moving a save back to an OLDER version, a manifest field recording what a fork came from.

**Verified headlessly** (throwaway scenes, deleted): export + read + install + load + remove of the real campaign and mission, side-by-side versions, ~15 hostile files (Object(, Resource(path),
other scripts/scenes/user:// scripts, embedded GDScript, [node], resource_path, wrong class, zip-slip names, folders, executables, bad/missing checksums, bad id, fake picture, non-zip), text
that only LOOKS like headers inside strings, the dialog flows (review, already installed, refusal, catalog mismatch, remove), catalog entry cleaning, downloads from a local server (checksum,
size cap, no leftovers), the export dialog writing a valid package, and the main menu / campaign editor / mission editor opening the new dialogs. **Not verified**: the dialogs on screen, the native
file dialogs, the real GitHub catalog URL (until the community repository exists on GitHub it is a 404), downloading from a real GitHub release. **Not built**: "new version available" hints
(the browse tab only shows what you have vs the listed version), signing/author identity (a package's author is just text), sharing monster templates separately (they are embedded in missions).

## In-editor tutorials (branch `feature/tutorial`, 2026-11-03)

Guided tutorials inside the mission Creator (**Help** menu: "Tutorial: build a mission…", "Start from the beginning", "Peek at the finished tutorial mission"). `TutorialRunner` (`scripts/TutorialRunner.gd`, a node of `MissionMap.tscn`) shows the current step in a fixed-size panel at the bottom left (chapter, title, bbcode text, Back / Do it for me / Next, Skip step, Peek, Close) and frames the controls a step is about (`TutorialHighlight`, a pulsing frame on its own CanvasLayer that never takes the mouse). **Steps are data**: `data/tutorials/<id>.json` (`TutorialRunner.TUTORIALS` lists them) with `chapter`, `title`, `text`, optional `tab` (the side tab to show), `highlight` (target ids), `done` and `assist`. **A step is done when the mission reaches a state** (`TutorialChecks.check()`: camera turned/moved since the step began, stage + working group, floors n / in_stage / connected, an operation label or undo seen since the step began, saved, props, named prop, starts, players fit) - never a particular click - so steps can be done in any order, an undo takes one back, and an already-true step shows done at once. **"Do it for me"** (`TutorialAssists`) does the step through the editor's own code (same undo steps and limits): stage, a room of three tiles (19a first, 1a and 2a right below it; falls back to scanning for a spot touching the user's floor), rotate, move, undo twice, chest + tree, name the chest, four start squares, set Max players. New small public pieces for it: `CreatorController.place_mesh_at_tile_square()` (a click on a tile square), `OperationHistory` signals `recorded(label)` / `undone` / `redone`, and `tutorial_target(id)` on `CreatorPalette`, `CreatorToolbar` and `CreatorPropertiesPanel` (stable ids instead of node paths: palette_floor / palette_prop / palette_misc / palette_grid / palette_player_start, toolbar_working_group / toolbar_problems, name_field / max_players; the runner itself knows menu_bar, viewport, side_tabs, outline_tree). **The panel can be moved and shrunk**: drag its header (the chapter line) to move it; "Shrink" turns it into a small "Tutorial n/25" icon (click it to open the panel again, drag it to move it; a drag is not a click, `DRAG_SLOP`); the position is kept as an offset from the bottom left corner and clamped into whichever window holds the overlay. **The middle part scrolls (2026-11-09)**: title, text and note sit in a `ScrollContainer` (`_scroll`) whose height is the text's height but at most what the window has room for (`_fit_scroll()`, run on every refresh and one frame after a step change; `MIN_SCROLL_HEIGHT` 60), so on a short window header and buttons stay inside the window and only the text scrolls (checked in a real window at 520 px high). **Dialogs stay clear of the panel (2026-11-09)**: a dialog that opens over the panel (the macro capture / apply forms, the macro manager, any non-full-screen Window of the editor) is moved once to the right of it (`_keep_dialogs_clear()`, run from `_follow_window()` on the refresh timer; `_placed_dialogs` remembers which are already placed so the user can drag them afterwards; nothing moves while the panel is shrunk). Progress (step index), the shrunk state and the position are kept in `user://configuration/tutorial.cfg`. **Peek**: `data/tutorials/finished_mission.tres` (a shipped mission; regenerate it by running the assists in order in a scratch scene and `MissionIO.save_mission()`) is played through a debug session (`CreatorSaveLoad.start_peek()`, `GameState.peek_mission_path`, `MissionPlayer` loads it instead of the editor's mission, snapshot key "tutorial_peek"); the editor's own mission is parked as for any Play and Ctrl+E brings it back, and the tutorial reopens where it was (`GameState.resume_tutorial`). **The tutorial "Build a mission" has 25 steps**: welcome, camera, stages, tiles (place, room, rotate, move, undo, save), props (place, name), start squares, the Problems checker, then monsters (a base template - the game import or a simple one - and a spawn area), a LOS blocker, variables (monster_dead, chest_looted), the chest's Search action (Loot + Set Variable), a trigger that spawns the monster before the first player phase, the monster's "When defeated" effect, the two objectives (defeat the monster, then loot the lair = Win; objectives come last because they read the variables), and playing it (Play menu; "Play it now"). Its "do it for me" for those: `make_template` (saves "Tutorial monster" into the user's template library ONLY when it has no base template), `add_spawn_area`, `add_blocker`, `add_variables`, `add_chest_action`, `add_spawn_trigger`, `add_defeat_effect`, `add_objectives`, `play_now`; checks `template`, `monster_spawn`, `los_blocker`, `variables`, `chest_action`, `spawn_trigger`, `defeat_effect`, `objectives`. **Highlight ids** also accept `button:<exact button text>` (e.g. `button:Add Node`): any visible button of the editor or its windows is found by its text, which is how steps point into dialogs without those dialogs exposing anything. **The panel follows the big editor windows**: while a window that covers the whole game window (Objectives, Actions, Triggers, templates) is open, `TutorialRunner._follow_window()` reparents its CanvasLayer (panel + frames) into that window so it stays on top; frames are only drawn for controls of the window the overlay is in. Not in a dialog the tutorial can point at: menu ITEMS (it frames the whole menu bar). **Planned**: separate in-depth tutorials (monster templates, stages that reveal each other), a first-run offer, a per-dialog "?" help with reference pages. Headless-checked: every step's assist makes its check true (camera and save steps are skip-only), the finished mission has no Problems and, on a real `MissionRuntime`, spawns the monster, wins through the two objectives after the defeat effect and the chest search, and loads in the Player; the panel was screenshotted in the main window and inside the Objectives window. Not seen: the panel with a real mouse session, the Help menu click, Peek then Ctrl+E round trip, an exported build (the `data/*` include filter should carry the json and the mission).

**Tutorial 2, "The fork" (2026-11-04, branch `feature/tutorial-2`)** - carries on from the first one: the cave gets two ways to a hidden Lair, a **door** (north corridor, a gate: action "Open the door" = Remove Object **Self**, Show Stage Lair, Spawn Monsters at the Lair's spawn area with a condition `encounter_started = false`, Set Variable `encounter_started`, Wake Monsters) and a **side passage** (east path, an exploration token: action "Sneak in", Apply automatically, single shot, action condition `encounter_started = false`, effects Show Stage, Spawn Monsters of the SAME monster group but **unaware**, Set Variable), plus a trigger "round_number >= 5, before the player phase: Wake Monsters". The guards are a reusable **monster group** "Lair guards" (two monsters, the second with the spawn condition `player_count >= 3`). Steps (22, `data/tutorials/fork.json`; step 18 "Reinforcements" added 2026-11-08: a repeating trigger before the monster phase with `round_number mod = 0 3` and `monsters_on_the_map < 3` that fires a Spawn Random Monsters (count 1) from the guards' group at the Lair - check `reinforcements`, assist `add_reinforcements`, `TutorialAssists.reinforcement_trigger()`, also added to `finished_fork.tres`; headless: round 3 queues one spawn, round 4 none): starting point (continue from your own mission, or **Load the example** = `data/tutorials/finished_mission.tres`, loaded as an untitled mission by `CreatorSaveLoad.load_example()`, asking first when dirty), the plan, hidden Lair stage, Lair floor, the two paths, the door, variable (+ the built-ins round_number / player_count / difficulty), spawn area, the door's action field by field, its effects, spawn + built-in variables, effect conditions, monster group, token, token action (action conditions), token effects (unaware), wake from the door, restless trigger, Problems, play both routes with F9 / F10, done. Everything has a "Do it for me" except the reading and play steps. `TutorialRunner.TUTORIALS` now carries `finished` (what Peek plays) and `start` (what "Load the example" loads) per tutorial; the Help menu lists "Tutorial n: ...", "Start tutorial n from the beginning" and "Peek at the finished mission of tutorial n" for each; progress is per tutorial id. The fork layout is fixed relative to the example cave (the top-left square of its 19a: Lair 17a at (12,-3), north path 3a (0,-3) + 15a (4,-3), east path 6a (6,2) + 21a (10,2), gate at (8,-1), token at (11,3)); with another cave the assists say so and the user places the tiles. `data/tutorials/finished_fork.tres` (generated by running the assists on the example) validates with no problems and, on a real `MissionRuntime`, behaves right: door first (2 guards, 1 with two players, aware), token first (unaware; the door then wakes them and spawns nothing), the restless trigger at round 5. Checks added to `TutorialChecks` (ready, hidden_stage, lair_floor, fork_floors, door, encounter_variable, lair_spawn, door_action, door_stage_effects, door_spawn, spawn_guard, monster_group, token, token_action, token_effects, door_wake, restless, no_errors). Not seen: the steps with a real mouse, the Help menu click, a Peek round trip of tutorial 2.

## Scene structure (post-refactor)

Split into a minimal reusable piece plus two separate wrappers, specifically so
Play mode doesn't inherit Creator-only tooling (this was a real bug that got fixed):

- **`map/LayeredMapCore.tscn`** — just `LayeredMap.gd` + the three GridMaps
  (FloorGridMap/PropGridMap/UnderlayGridMap, sharing one MeshLibrary and
  identical cell_size). Instanced by both of the below. A `WallGridMap`
  existed earlier but was removed 2026-09-11 (Open item #14, done) - the
  game has no wall concept, it was never used in real missions.
- **`map/MissionMap.tscn`** (the Creator) — instances `LayeredMapCore` as `%LayeredMap`,
  plus `Camera3D` (FreeLookCamera), `DirectionalLight3D`, `DebugSync`,
  `CreatorController`, `CreatorAutosave` (two-tier backup timer, see
  **Creator tooling** below), and a `CanvasLayer/MainLayout` shell: a top-spanning
  `MenuBar` (File → New/Save/Load/Back/Settings…, `CreatorSaveLoad.gd`,
  New/Save/Load also bound to Ctrl+N/Ctrl+S/Ctrl+O; Edit → Undo/Redo,
  `OperationHistory.gd`; View → Occupancy Overlay/Tile Name Labels,
  `CreatorViewMenu.gd` - see **Creator tooling** below for all four), a
  persistent `Toolbar` (`CreatorToolbar.gd`, new 2026-09-14 - "Working
  group:" dropdown + "Show unavailable" checkbox, full width, see that
  script's own entry under **Creator tooling**) beneath the menu bar, above
  an `EditorArea` splitting the 3D view's space (left, just an empty
  input-transparent spacer - the 3D content isn't a `Control`) from
  `SidePanel` (right, `Palette`/`Outline` tabs — `Outline` itself splits,
  via a `VSplitContainer`, into the object-browser `Tree`
  (`CreatorOutline.gd`) on top and the mission/object properties panel
  (`CreatorPropertiesPanel.gd`) below - a real drag-resizable split, since
  unlike `EditorArea` both panes here are plain 2D Controls) - see the `MainLayout`
  entry under **Creator tooling** above for why this isn't a real
  `HSplitContainer`. Also a `StatusBar` `Label` (`CreatorStatusBar.gd`, new
  2026-09-18 - see **Creator tooling** above), a direct `CanvasLayer` child
  (NOT inside `MainLayout`) anchored to the screen's bottom-left corner -
  the current hovered cell's coordinates.
- **`player/MissionPlayer.tscn`** — instances `LayeredMapCore` as `%LayeredMap`, plus
  its own separate `Camera3D`/`DirectionalLight3D`, and a `CanvasLayer` with an info
  `Label` (hidden except on a load failure, see `MissionPlayer.gd`'s own
  entry above) and the new `PlayerHud.gd` chrome (also that same entry) -
  no standalone Back button anymore, that's a Gear-menu item now. No
  editing tools at all. Also a `%MonsterDisplay`
  (new 2026-09-15, `MonsterDisplay.gd`, `visible = false` by default) - a second,
  parallel 3D view sibling to `LayeredMap`/`Camera3D`, toggled with `CanvasLayer`
  left completely untouched - see that script's own entry above for the full
  mechanism (still a placeholder mockup, not real combat).
- **`ui/MainMenu.tscn`** — the app's actual entry point (set as Project Settings →
  Main Scene).

Autoloads registered in Project Settings: `FootprintRegistry`, `GameState`,
`ComponentInventory`.

**App icon (2026-11-20)**: `icon.png` (512 px) and `icon.ico` (16-256 px) at the project root are the Ascent Camera Android
app's launcher "A" (`ascent-camera/app/src/main/res/drawable-nodpi/ic_launcher_foreground.png`) on its `bg_window` colour
#16112E, in a rounded square. Used by `config/icon` (window / Linux / dock), `config/windows_native_icon`, the Windows
export preset (`application/icon` + console wrapper; `icon.ico` is in that preset's include filter) and the macOS preset
(`application/icon` = the png; Godot makes the icns). The old Godot `icon.svg` is gone. Checked: a local Windows export
carries the icon in the exe; the macOS and Linux exports were not built.

**Root-level source scenes** (`floors.tscn`, `pilars.tscn`, `stair.tscn`) — not part
of the app itself and not referenced by any other scene or by Project Settings.
These are the source scenes used to build/populate the shared `MeshLibrary` that all
three GridMaps (Floor/Prop/Underlay) consume — keep them around as the mesh-authoring
source of truth, don't treat them as dead/orphaned files to delete.

## Tooling

`tools/scan_extraction/` — a small Python (OpenCV) pipeline that turns a raw
physical-tile scan (`models/scans/*.png`, one photo of several tile faces on a
white background) into the composed textures in `models/floor/`. It auto-detects
and crops each piece and auto-rotates it upright where possible, but orientation
(0 vs 180) and irregular-shape rotation fits still need a human eye per piece —
not a one-shot batch command. See `tools/scan_extraction/README.md` for the actual
workflow and known limitations (touching pieces, near-circular/zigzag shapes
confusing the rotation fit).

`tools/asset_import/` — three tools that let a user who owns the real
"Descent: Legends of the Dark" companion app unlock its actual art
locally, without this project ever shipping or redistributing that
copyrighted content — see **Official asset overrides** below for the full
mechanism. All three are run once pointed at your own game install;
nothing any of them produces ever gets committed. `import_official_assets.py`
— the narrow one, pulls only the exact textures `OfficialAssetMap.gd`
already has names for. **Hero portraits needed a real fix here, 2026-09-23**
(not just new map entries) - every hero has AT LEAST two Texture2D/Sprite
objects sharing its bare name ("Chance"), one per game act
(`assets/d3/heroes/<name>/acti/<name>.png` and `.../actii/<name>.png`), so
matching by name alone (fine for every other entry - floor/underlay/token
names are genuinely unique) could silently grab either act's art depending
on Unity's own object iteration order. Confirmed as a real bug, not a
hypothetical, by dumping the full manifest and cross-checking against the
6 portrait files a human had already picked by eye: the picks are a genuine
MIX, not "always act N" (Chance/Galaden are Act II, Brynn/Vaerix/Kehli/Syrus
are Act I). Fixed with a new `HERO_PORTRAIT_CONTAINERS` dict (hand-recorded
per hero, once, from the dumped manifest - not derivable from `HeroCatalog.gd`,
which has no reason to know Unity's own folder layout) requiring an exact
CONTAINER PATH match in addition to the name, for these 6 names only -
every other wanted name keeps matching by name alone, unchanged. Verified
against the actual dumped manifest (not just reasoned about): re-running the
fixed matching logic on all 6 heroes reproduces the exact hand-picked file
for 3, and for the other 3 (where two same-container objects - a Texture2D
AND a Sprite - both legitimately match, so which one wins is still
iteration-order dependent) confirmed BYTE-IDENTICAL pixels between the
object the fix would grab and the one originally hand-picked (a Texture2D
and a Sprite sharing one container render identically - Syrus's own
hand-picked file IS the Sprite, not the Texture2D, confirmed the same way) -
so the fix is correct regardless of which same-container duplicate the
Unity iteration order happens to hit. `dump_all_assets.py` (new 2026-09-16) — the broad,
exploratory one: dumps EVERY `Mesh` as `.obj` (no built-in Godot importer
reads these at RUNTIME either, though the editor's own `res://` import
pipeline does - see **Mesh conversion: Godot's own native importer, not a
hand-rolled parser** below for how that gap actually gets bridged), every
`Texture2D`/`Sprite` as `.png`, and a full manifest (type/name/container
path) of every object of every type - built to go looking for monster
meshes with nothing yet named/mapped for them (see Open item #3). Run
against the real game once already: 214k objects scanned, 453 meshes/2139
textures exported; monsters turned out to be cleanly organized under
`assets/d3/enemies/<name>/prefabs/` (18 types found - bandit, berserker,
blood sister, centurion, doomcaller, dragon, fae, golem, harbinger,
legionnaire, mercenary, reanimate, salamander, specter, vampire, wight,
wolf, zealot), each with a `"<name> flat.prefab"` (flat card/standee mesh)
and a `"<name> plastic pool.prefab"` (the 3D-miniature-style mesh, sharing
two `EnemyPlastic_LightBake`/`EnemyPlastic_NoLightBake` materials across
all monsters) - see `MonsterDisplay.gd`'s own entry, now wired to all 18
of them (not just the original 4-monster proof of concept).
`import_monster_meshes.py` (new 2026-09-16, THIS one genuinely
needs a real Godot 4.7.2 executable too, not just Python - see **Mesh
conversion** below and `tools/asset_import/README.md`'s own "Monster
meshes" section) — the automated, re-runnable replacement for the manual
copy-.obj/run-`--import`/run-a-throwaway-script sequence that first proved
this approach worked: reads which monsters to fetch straight from
`MonsterDisplay.REAL_MONSTERS`, finds each one's mesh/texture by
container path, and shells out to Godot itself (headless, twice) to
produce the final `.tres` files `MonsterDisplay.gd` actually loads.

`tools/footprint_extraction/` — derives `FootprintRegistry.FOOTPRINTS` entries
directly from `models/floors.glb`'s mesh geometry instead of hand-typing ASCII
art — see **Footprint extraction from mesh geometry** below.

## Footprint extraction from mesh geometry

`tools/footprint_extraction/extract_footprints.py` reads `models/floors.glb`
(a standard glTF binary, one named node per tile face - `"1a"`, `"18b"`, etc.,
matching `FootprintRegistry.FOOTPRINTS`'s keys exactly) and computes each
tile's footprint by sampling every candidate tile-square cell's center point
against the mesh's actual triangles (XZ-projected; floor tiles are flat), then
converts that into the same "raw, pre-`_apply_pivot_correction()`" storage
form the hand-authored entries use - see the script's own docstrings for the
exact offset<->world-space mapping and the pivot-correction round-trip math.
No third-party deps; parses the GLB/glTF container by hand (good enough for
this one-shot use, not a general glTF library).

Two safety checks gate its output:
- **Calibration**: every tile already hand-authored in `FOOTPRINTS` is
  re-derived from the mesh and compared byte-for-byte against the existing
  entry before the script will print anything for NEW tiles. If any known
  tile doesn't match exactly, it refuses to run rather than risk silently
  wrong data.
- **Pivot validity**: checks the actual invariant the whole rotate/expand
  pipeline depends on (cells along the origin's own row/column extend in only
  ONE direction - see the pivot-correction note under "Hard-won lessons"
  below) rather than a naive bounding-box-corner check, since shapes like
  tile 7's cross legitimately bulge past the origin's row/column elsewhere in
  the piece. A tile whose Blender pivot sits genuinely in the shape's
  interior (found for `21a`/`21b` - see **Current data authored so far**)
  fails this check and is excluded from the output with a warning, since no
  uniform correction can fix it - the mesh's origin needs moving to an actual
  corner in Blender and re-exporting.

Run it with `python tools/footprint_extraction/extract_footprints.py` from the
repo root any time new tile faces are added to `floors.glb`; it prints an
ASCII-art preview of every new tile (same style as the hand-authored comments
in `FootprintRegistry.gd`, for eyeballing that `a`/`b` faces are proper
mirror images etc.) plus ready-to-paste `Vector3i` entries.

## Official asset overrides

Same pattern [OpenMW](https://openmw.org/) uses for Morrowind: this project ships
zero copyrighted game art, only placeholder textures — the real look only ever
appears locally, for a user who separately owns the official game and runs
`tools/asset_import/import_official_assets.py` against their own install.

- `OfficialAssetMap` (autoload) — hand-maintained `Dictionary` mapping a shipped
  **placeholder texture's `res://` path** (e.g.
  `"res://models/floors_flagstone.png"`) to the official game's internal asset name
  (e.g. `"W1_Tiles_Flagstone"`). Keyed by texture path rather than mesh/item name
  **deliberately**: many floor tile faces share the exact same placeholder texture
  (that's the whole point of the flagstone/grass/dirt/wood-planks material system),
  so matching by texture means one map entry covers every tile face using that
  look, instead of needing one entry per tile face all pointing at the same
  texture. Works identically for the underlay hazards too, since each of those
  already has its own uniquely-named placeholder. The names don't follow any
  shared convention — confirmed by actually inspecting the game's Unity
  AssetBundles — so this can never be derived automatically, only hand-authored.
  Currently covers all 8 confirmed so far: the four underlay hazards
  (`water`/`acid`/`lava`/`spikes`) and the four floor materials
  (flagstone/grass/dirt/wood planks).
- `OfficialAssetOverrides` (autoload) — `apply_overrides(mesh_library)`, called
  once from `LayeredMap._ready()` (all four GridMaps share one MeshLibrary, so one
  call covers everything). Scans **every** item (not just specially-named ones,
  since matching is texture-based now) — for each, reads its current
  `surface_get_material(0).albedo_texture.resource_path`, looks that path up in
  `OfficialAssetMap`, and if `user://official_assets/<OfficialName>.png` exists,
  swaps it onto that item's material. Leaves the shipped placeholder untouched
  otherwise. Always **duplicates** the material before touching it — never mutates
  in place, so every item ends up with its own independent material even though
  many floor tile faces started out sharing the same one.
  - **Only handles single-surface meshes right now** (`surface_get_material(0)`).
	Verified true for every current `OfficialAssetMap`-matched item by inspecting
	`descent-meshes.res` directly, but NOT true project-wide — the `"medium"`/
	`"mini"` pillar meshes have multiple surfaces/materials each (their own
	original sculpts, not part of this system, but proof the assumption doesn't
	hold everywhere). If a future mapped texture turns out to be used on a
	multi-surface item, this needs to loop surfaces instead of hardcoding index 0.
  - **`texture_for(placeholder_path) -> Texture2D`** (new 2026-09-23) - the
	general-purpose counterpart to `apply_overrides()`/`_apply_to_item()`
	above, for a placeholder that ISN'T a MeshLibrary item's material - a
	plain `Texture2D` a `Control` uses directly (its first caller,
	`HeroCatalog.slot_portrait()` - see that class's own entry above). Same
	`OfficialAssetMap` lookup + `user://official_assets/<OfficialName>.png`
	check as the mesh path, reusing the same private `_load_override_texture()`
	helper, but returns the loaded SHIPPED placeholder itself (`load(placeholder_path)`)
	when there's no override, rather than leaving something untouched -
	there's no existing material to leave alone here, the caller needs an
	actual texture back either way.
- Props like `gate`/`archway`/`tree` and the pillars/`stair` are the user's own
  original sculpted models (not derived from the official game at all), so they're
  intentionally absent from `OfficialAssetMap` — there's no "official" version to
  swap in for those.
- Token props (`exploration`/`interact`/`umbra`, from `models/tokens.glb`) ARE
  mapped, unlike the props above — each token type has its own unique official
  texture (`Token_Explore`/`Token_Interact`/`Token_Umbra`), no sharing like the
  floor materials. These represent an event/interaction system that doesn't
  exist yet (see Open Items) - for now they're just placed props, classified as
  `"prop"` layer via `get_layer()`'s default (not yet given their own layer -
  may get one later once the event system exists, not decided).

## CI / Release

**Animated flat figures (2026-11-05, branch `experiment/animated-figures`)**: the flat monster / hero models are skinned meshes (skeleton + vertex weights) and the game ships an idle `AnimationClip` for each (found through the Animator's controller; e.g. Wolf_Idle, a 2 s loop). `tools/asset_import/import_flat_rigs.py <bundles> <target...>` (at most 8 targets per run; `run_flat_rigs.py <bundles> [log]` does all 29 - 17 monsters + 6 heroes x 2 weapon slots - in groups of 8, one process per group with a pause) writes `<mesh basename>_rig.json` beside the static mesh (`flat_0_rig.json` for monsters, `weapon_<0|1>_rig.json` for heroes) plus the textures it needs (`*_rig_<n>.png`): the whole transform hierarchy under the Animator (local rest TRS), the pieces (a SkinnedMeshRenderer, or a plain MeshRenderer skinned rigidly to its own transform; pieces whose mesh / texture name looks like an effect - smoke, glow, particle ... - are left out, which also drops Bandit's "Object001" smoke quad that the static import kept) with bind poses, weights and one surface per submesh, and the idle clip sampled at 30 fps. The compiled clip is decoded by hand (streamed frames of (time, curve index, 4 cubic coefficients), checked: channel count = streamed + constant). Most bones are stored as **Euler** rotations: **the order is Z*Y*X (`EULER_ORDER = "zyx"`)** - NOT Unity's Quaternion.Euler order; found by trying all six orders and checking the first frame against the prefab's rest pose (rms 0.000 only for zyx); with the wrong order about 5 figures came out rotated by ~90 degrees. Everything is mirrored along X like UnityPy's OBJ export. `FlatRig` (`scripts/FlatRig.gd`) builds one wrapper + Skeleton3D + skinned MeshInstance3D per piece and one looping AnimationPlayer; `CombatMeshPreview.show_meshes()` uses it whenever `<first mesh>_rig.json` exists (`FlatRig.enabled` = kill switch), so the combat view, the weapon choice screen and the monster attack dialog show the animated figure. **The figure is shown exactly as the game poses it**: its own pose is already upright (the clips stand up the figures whose static mesh lies down), so the static meshes' rotation corrections are NOT applied (`_root.rotation_degrees` is reset) and the framing uses the bounds of the animation's FIRST frame (`_first_frame_aabb()`, bone chain multiplied by hand - a Skeleton3D outside the scene tree does not update its global poses). Checked in a real window on contact sheets of all 17 monsters and 12 hero meshes (static row above, animated row below): same orientation, size and colours; Harbinger's idle pose differs from its static (tilted) pose; the motion itself was only seen as different poses per frame, not judged live. Confirmed good by the author in a live viewer window (all monsters, both hero weapon poses - weapon slot N uses `weapon_<N>_rig.json`, the same acti/actii split as the static meshes). **It is the import step "Animated figures"** (`asset_importer.STEPS`, `PROTOCOL` 4 both sides, in `build_importer.MODULES` and `import_all.py` step 7; with no targets `import_flat_rigs.py` exports all 29 figures with the bundles loaded once, no Godot needed); the M-view stands still use the static plastic-pool meshes, and only the idle clip is used (Centurion Shimmer, Golem Glow, Syrus GlowFlicker, Chance EarTwitch clips are not).

**Setup Assistant (2026-11-05)**: `SetupAssistant` (`scripts/SetupAssistant.gd`, a code-built modal like Options, fixed 720x430 body, each page scrolls inside, Close / Back / Next(or skip)) walks through Language (`LanguageListEditor` -> `PlayerSettings.set_preferred_languages()`), Game assets (embeds `AssetImportPanel`), Narration (Piper pack for a chosen language + enable + story teller, same calls as Options), Voice commands (`VoiceInstaller`, mic picker, push to talk; an unstarted `VoiceListener` only answers "installed?"), AI writing help (`AiSettingsPanel`, the old Options AI section moved into its own class so both share it) and a closing page. Nothing is required. It opens from the "Setup Assistant" flat button at the bottom right of the main menu (next to Credits / What's new) and by itself once: `PlayerSettings.setup_assistant_shown` is set the moment it opens (even if closed early); on an update the changelog opens first and the assistant waits for the next start; `MainMenu._rebuild_for_language()` keeps it alive when the language page changes the app language (the wizard rebuilds itself on `ui_language_changed`). Texts are `tr()`-wrapped and translated into all 13 languages (`tools/i18n/es_12.txt`, `nl_12.txt`, `<lang>_2.txt` for the rest - machine-made, a native speaker should review). Pages rendered in a real 1152x648 window (screenshots); the downloads were not run from the wizard.
**Reading language default (2026-11-05)**: `PlayerSettings._default_languages()` is now just `["en"]` (it used to be the OS language + English, which switched some players to Hungarian after an update). Earlier versions stored that guess as if it were a choice, so `LANGUAGE_DEFAULTS_VERSION` (2) makes `load_settings()` drop a stored list that has no `defaults_version` once (`language_defaults_reset`); players who chose languages deliberately have to pick them again.

**In-app asset import (2026-10-12, branch `feature/in-app-asset-import`)** - main menu **"Game assets"** -> `AssetImportDialog` (what is imported so far, the game folder -
found by `AssetImporter.find_game()` in the usual Steam/GOG/Epic places per platform, or chosen with a native folder dialog; any folder above `bundles` works -, one
"Import game assets" button, progress, a per-step result and "restart the app"). `AssetImporter` (`scripts/AssetImporter.gd`, a `Downloader`): (1) gets the import TOOL - the
Python import tools packaged with PyInstaller (`tools/asset_import/asset_importer.py` = all six steps in one process; `build_importer.py` builds
`Descent-Engine-importer-<windows-x86_64.zip|linux-x86_64.tar.gz|macos-arm64.tar.gz>`; release job `build-importer`, a matrix over ubuntu-22.04 / windows-latest / macos-15 with
`continue-on-error` so a broken platform can't block a release) - downloaded on demand from `releases/latest/download/` into `user://importer/` (like Piper/Whisper; nothing of
the game is downloaded); a `--protocol` number (`PROTOCOL` on both sides) makes an incompatible installed tool get replaced. **Run from the project with
`tools/asset_import/.venv` present it runs the Python source instead - no download** (`use_project_source`; `command_override` is the test seam). (2) writes a manifest
(official asset names from `OfficialAssetMap.MAP`, monster folders, hero names - the tools otherwise parse the project's .gd files, which an export doesn't have) and runs the
tool with `--bundles --out <OS.get_user_data_dir()> --manifest --staging`; the tools take these from env vars (`DESCENT_USER_DIR`, `DESCENT_IMPORT_MANIFEST`,
`DESCENT_STAGING_DIR`, see `user_data.py`); the tool prints `##STEP n/6 label`, `##RESULT label|ok|failed`, `##DONE` (stderr is merged into stdout so an unread pipe can't block it),
read by a thread. (3) converts the staged `.obj` files itself: **`ObjMeshBuilder`** (`scripts/ObjMeshBuilder.gd`) - an exported game has no editor importers, so this mimics
Godot's .obj importer (positions/normals as written, V flipped, the first two corners of every triangle swapped, fan triangulation, a surface per `usemtl` ONLY - `g`/`o` don't
split -, tangents, index). **Checked against the editor-converted meshes for all 49 game meshes: same surface count, vertex and triangle counts, bounds, winding-vs-normal
facing and tangents** (the only difference: an unnamed surface is called "Mesh" by the editor). The old route (`import_all.bat/.sh` + a Godot editor) still works unchanged.
**Verified on this Mac for real**: from source (33 s for everything, 6/6 steps, 49 meshes) and with the PyInstaller build downloaded from a local server into an emptied
user folder (61 textures, 72 monster files, 24 hero files, 427 weapon images - so image decoding works packaged; `--collect-all fmod_toolkit` is what it needed: UnityPy loads
its audio library even to decode images, without it every image export fails silently). The dialog was opened headlessly (texts, bad-folder message). **Not verified**: the
dialog on screen, the Windows and Linux builds of the tool (first built by CI at the next release), the real GitHub download URL (no release carries the tool yet), an
exported app running it, Intel Macs (no build: the dialog says to use the asset tools), an app/tool version mismatch beyond the protocol number.

**Asset tools on macOS / Linux (2026-10-12)**: `tools/asset_import/import_all.sh` is the counterpart of `import_all.bat` - it makes a `.venv` next to itself
(gitignored; a Homebrew Python refuses a system-wide `pip install`), installs UnityPy there and runs `import_all.py`. Every import tool now gets the app's user folder from
`tools/asset_import/user_data.py` (`user_data_dir()`: `%APPDATA%\Godot\...` on Windows, `~/Library/Application Support/Godot/...` on macOS, `~/.local/share/godot/...` on Linux) instead of a
hard-coded `%APPDATA%`; `import_all.py` lost its Windows-only check, looks for the game per platform (the macOS Steam folder is "Legends of the Dark", without "Descent"; the bundles are in
`<game>.app/Contents/Resources/Data/StreamingAssets/bundles`) and for Godot per platform (`/Applications/Godot.app/Contents/MacOS/Godot`; a `.app` given as argument is accepted).
**Run for real on this Mac** (Apple silicon, Python 3.15, Steam install): all six steps ok - 61/61 textures, 17/17 monsters, 6/6 heroes (12 meshes), weapon/item/monster data.
Linux paths are untested. On this Mac Godot is `/Applications/Godot.app/Contents/MacOS/Godot` (4.7.2, not on the PATH).

**Asset tools bundle (2026-10-11)**: every release also carries `Descent-Engine-asset-tools.zip` (job `package-asset-tools` in `release.yml`, built by
`tools/package_asset_tools.py`, ~60 KB): a MINIMAL Godot project - a generated `project.godot` named "Descent-Engine" (the name decides the user folder the
tools write into), the three scripts the tools parse as text (`autoload/OfficialAssetMap.gd`, `scripts/MonsterDisplay.gd`, `scripts/HeroCatalog.gd`, in folders with a `.gdignore`
so Godot does not compile them) and `tools/asset_import/` (minus the dev-only `generate_shield_icons.py`) with `START-HERE.txt`. The two Godot steps (monster/hero meshes)
run headless against that project folder. Verified locally: the bundle imports clean, the real `convert_staged_meshes.gd` converted a staged OBJ into the app's user folder,
and the Python tools parse the bundled scripts (17 monsters, 61 official names, 6 heroes). Not run against the real game files.

`.github/workflows/release.yml` builds and publishes a GitHub Release automatically.

- **Trigger**: pushing a tag matching `v*.*.*` (e.g. `v1.0.0`), or manually via the
  Actions tab (`workflow_dispatch`).
- **Build**: `export-windows` and `export-linux` (new 2026-09-15) both run in the
  `barichello/godot-ci:4.7.2` Docker image (bundles Godot 4.7.2 + matching export
  templates — keep this pinned version in sync with the project's actual Godot
  minor version, `config/features` in `project.godot`), each exporting its own
  preset from `export_presets.cfg` headlessly (`"Windows Desktop"` → `.exe`/`.pck`,
  `"Linux"` → a `.x86_64` binary/`.pck`, both preset names case-sensitive and must
  match `export_presets.cfg` exactly), zips the result, and uploads it as its own
  named build artifact (`windows-build`/`linux-build`) — same job shape, just a
  different preset name/output extension/artifact name each time.
- **Release**: a third job (`needs: [export-windows, export-linux]`) downloads
  every artifact into one `dist/` folder (`actions/download-artifact@v4` with
  `path: dist` + `merge-multiple: true` — new 2026-09-15, replacing the old
  single-named-artifact download once there was more than one to gather) and
  creates a GitHub Release (via `softprops/action-gh-release`, `files: dist/*`)
  with auto-generated release notes and every zip attached. Uses the default
  `GITHUB_TOKEN` — no extra secrets needed. **If any `export-*` job fails, no
  release is created at all** (`needs` requires every listed job to succeed) —
  worth remembering before adding a new platform job: a broken/incomplete one
  would silently block releases for every OTHER platform too, not just itself.
- **Checksums + license (2026-10-11)**: the release job writes `SHA256SUMS.txt` (`sha256sum *` over every file in `dist/`) and attaches it; the builds are deliberately
  NOT code-signed (the user's decision: no paid certificates) - the README explains the SmartScreen / Gatekeeper warnings and how to verify a download. The project is **MIT** (`LICENSE`, the
  user: "redistributable and free use, no claims towards me"); third-party parts (words_en list, ambientCG floor, Godot, git plugin) keep their own terms, noted in the README.
- **macOS (2026-10-11)**: the `export-macos` job runs in the same `barichello/godot-ci:4.7.2` image as the others (Godot can export macOS from Linux) and
  exports the `"macOS"` preset (`export_presets.cfg`, created in the editor: universal Intel + Apple silicon, bundle id
  `github.com.pieterjanpintens.descent-engine`, `include_filter="data/*"` for the spell-check word list, a microphone usage text) straight to
  `Descent-Engine-macos.zip` (a `.app` inside; the artifact is that zip, no re-zipping). **Ad-hoc signed** by Godot's built-in signer (`codesign/codesign=1`, empty identity) and
  **not notarized** (no Apple developer account): macOS shows "unidentified developer" on the first launch - right-click > Open. The project setting
  `textures/vram_compression/import_etc2_astc=true` (needed for the Apple silicon build, the `.import` files list the extra `etc2` format) is part of this. Verified with a real local
  export (86 MB zip, `_CodeSignature` present, `data/` included); the only warning is the editor-only git plugin having no template library, same as the other platforms.
  Not run in CI yet; the exported `.app` itself has not been started on a Mac (the project runs in the editor's Godot on one).
- **v0.0.16 confirmed by the user on a Mac with an emptied user folder (2026-10-12)**: the released app starts, the in-app asset import works (the import tool is
  downloaded from the real GitHub release), and the voice downloads work. So the `sign-macos` job, the real download URL and the macOS import tool are proven in an exported
  app. **Windows was tested by the user too and worked** (the import tool there included). The Mac build asks for microphone permission as it should (so the usage text alone is enough without the hardened runtime). Not reported
  yet: a spoken command being recognised and narration being heard in the Mac build; anything on Linux (the import tool, and the narration SIGPIPE fix).
- **Auto-update (2026-10-15, branch `feature/auto-update`)** - a released build updates itself with one click. The release workflow stamps the tag into `project.godot`
  (`config/version`, "dev" for a manual run; step "Stamp the version" in the three export jobs), `AppUpdater.current_version()` reads it (editor / dev builds have none = no checks, no banner).
  `AppUpdater` (extends `Downloader`): `check()` asks `api.github.com/repos/<repo>/releases/latest` once per run (`last_check`, only when `PlayerSettings.check_updates`, default on, Options
  checkbox) and gives `{tag, notes, page, assets, newer, blocked}`; `download_and_stage()` fetches `Descent-Engine-<windows|linux|macos>.zip` and `SHA256SUMS.txt`, verifies the zip's hash
  (integrity only - the builds are not signed) and unpacks it to `user://updates/<tag>/staged` (macOS via `ditto`, which keeps the bundle intact); `apply()` writes a helper script (`update.bat` /
  `update.sh`) that waits for this process to exit, copies the old files to `user://updates/backup`, copies the new ones over (restoring the backup if that fails) and starts the app again, and the
  app quits. `cannot_install_reason()`: editor build, renamed executable, not an .app bundle, or an unwritable install folder (e.g. Program Files) -> `blocked`, and the `UpdateDialog` then only offers
  the release page. Main menu: bottom-right "Version x" label and an "Update available: vX" button opening `UpdateDialog` (notes, "Install and restart", "Release page"); `clean_up()` removes old staging.
  **Verified headlessly on Windows** with a local test server and a fake install folder: check, checksum parsing/refusal, staging, and the REAL `update.bat` swapping files, keeping the backup and starting the
  app; the dialogs build. **Confirmed by the user on Windows (2026-10-15)**: a real v0.0.19 -> v0.0.20 update through GitHub worked end to end (so the release workflow's version stamp works too).
  **Confirmed by the user on macOS too (2026-10-16)**: the update works there (the `ditto` + `update.sh` bundle swap), and an updated app **does not trigger the Gatekeeper "unidentified developer" approval again** - expected, because the zip is downloaded by the app itself (`HTTPRequest`, no browser) and unpacked with `ditto`, so the files never get the `com.apple.quarantine` attribute that a browser download adds; only the very first manual install needs the right-click > Open step.
  **The "What's new" popup after an update also worked (user, 2026-10-16).**
  **Not verified**: the Linux helper script, an install in a protected folder (Program Files).
  **One download at a time + bad-connection fix (2026-10-17)** - reported: the Wi-Fi dropped, the user started the download again, it succeeded, progress of the FIRST one kept
  coming in, and the restart hung. Causes: closing and reopening the dialog reset `_busy`, so a second `download_and_stage()` ran next to the stalled first one (both writing the same
  `.part` file), and the stalled request was THREADED - `cancel_request()` and freeing a threaded `HTTPRequest` (which quitting the app does) block until its stuck socket read returns,
  so the app never exited and `update.sh`/`update.bat` gave up after 90 s. Fixes, all in `Downloader` (so voice/narration/importer/community downloads get them too): requests are no
  longer threaded (`use_threads = false`, 1 MB `download_chunk_size`; a local 100 MB file still took 0.9 s), a download that receives nothing for `stall_timeout_sec` (30 s) is stopped
  with "stopped receiving data - check the connection", a static `_active_parts` set refuses a second download of the same file, and `cancel_downloads()` (also run from `_exit_tree()`)
  stops them. `AppUpdater.download_and_stage()` refuses while another updater is staging (static `_staging`). `UpdateDialog`: reopening while it works just shows it again, the cancel
  button reads "Cancel download" while downloading and closing the dialog cancels it, and every download is cancelled before `apply()` and quitting. Verified headlessly against a local
  server that stalls (stopped after the timeout, a concurrent second download refused, cancel returns at once, a retry succeeds). Not tried with a real dropping Wi-Fi or on Windows.
- **Changelog in the game (2026-10-15)** - `data/changelog.md` (hand-written, newest first: `## <version> - <date>` then `- ` bullets; shipped because every export preset includes `data/*`)
  is shown by `ChangelogDialog` (`ChangelogDialog.entries()` parses it) from a "What's new" button at the bottom right of the main menu (also on development builds). A versioned build opens it once by itself
  after an update (`PlayerSettings.last_seen_version`; a fresh install with no stored version just records it, no popup). **Add an entry to the file with every release** - it is not generated from git.
  Headless-checked (parsing, dialog and menu build); not seen on screen.
- **macOS signing fixed (2026-10-12, branch `fix/macos-signing`)** - the v0.0.14 and v0.0.15 Mac builds did not start at all: macOS killed them at launch
  (SIGKILL, exit 137, no output, no crash report). Cause, proven by comparing releases on a Mac: Godot's built-in signer always sets the hardened-runtime flag, and an app
  it signs WITH entitlements (the three added for voice control) is killed; v0.0.13 (same signer, no entitlements) starts, and the same app re-signed with Apple's
  `codesign` (with or without those entitlements) starts. Fix: the three entitlements are off again in the preset, and a new release job **`sign-macos`** (macos-15 runner; was macos-14 until GitHub dropped that image 2026-11-07)
  re-signs the export with Apple's tool - `codesign --force --deep --sign -`, plain ad-hoc, NO hardened runtime - and re-zips it with `ditto`; without the hardened runtime
  the microphone (usage text only) and loading the downloaded speech library need no entitlements. `export-macos` now uploads `Descent-Engine-macos-unsigned.zip` (artifact
  `macos-unsigned`), which the release job deletes before publishing. Verified locally: the v0.0.13 export re-signed, zipped and unzipped that way starts. The job itself has
  not run in CI yet; microphone and speech library in the exported app are untested. **Do not turn entitlements on in the preset again.**
- **Voice control and narration on macOS (2026-10-12)** - both installers now handle macOS (`is_supported_platform()`).
  **Whisper**: the addon zip holds a universal `.framework` folder; `VoiceInstaller._wanted_library()` now gets the path below `bin/` and
  extracts every file of `libgodot_whisper.macos.template_release.universal.framework/`. **Piper**: the upstream macOS release is broken - both
  `piper_macos_*.tar.gz` hold the same Intel program without its three libraries (libespeak-ng, libpiper_phonemize, libonnxruntime) - so
  `PiperInstaller` also downloads `piper-phonemize_macos_x64.tar.gz` (rhasspy/piper-phonemize 2023.11.14-4, ~27 MB) and unpacks its `lib/` next to the
  program (`tar --strip-components 2`); `engine_path()` only counts the engine as installed when `libespeak-ng.1.dylib` is there. The program has no
  rpath, so it needs `DYLD_LIBRARY_PATH`; on Apple silicon it runs under Rosetta (`needs_rosetta()` tells the player the `softwareupdate
  --install-rosetta` command when it is missing). **`PiperInstaller.command()`** is what `Narrator` runs now: on Linux AND macOS a `/bin/sh -c` line
  (`UNIX_LAUNCH`) that sets the library path and sends the engine's output to /dev/null - found on the Mac: Narrator closes the pipe after sending the
  text, the engine then prints the wav name and died of SIGPIPE (exit 13), so every piece was skipped; **the same must have happened on Linux**
  (never tested there; Windows has no SIGPIPE). (The entitlements first added to the macOS preset for this were removed again - see the signing fix above.) **Verified on this Mac (Apple silicon, Godot 4.7.2 editor binary,
  headless) with the real downloads**: Piper installed by the game's installer and `Narrator.speak()` made and played two pieces (~3 s incl. Rosetta
  start); Whisper installed (201 MB on disk), the extension loaded at runtime, and a Piper-spoken "Hey DM, hero two attack the green bandit" was
  transcribed in 0.57 s (Metal) and parsed as an attack by hero 2. **Not verified**: a real microphone (macOS asks for permission), the Options
  dialog buttons on screen, an exported `.app`, an Intel Mac, sound through a real device (headless = dummy driver).

- **macOS menus and shortcuts (2026-10-12)**: both editor menu bars set `prefer_global_menu = false` (`map/MissionMap.tscn`, `CampaignEditor.gd`), so the menus sit in the
  window like on Windows instead of in the macOS system menu bar. Menu accelerators use `KEY_MASK_CMD_OR_CTRL` and the manual key checks `is_command_or_control_pressed()`
  (undo/redo in `CreatorController`, Cmd+E in `MissionPlayer`, Cmd+click in `CreatorOutline`): Cmd on macOS, Ctrl elsewhere; the "Undo (Cmd+Z)" / Debug panel hints follow.
  Scripts load clean; not tried in a window.

## Hard-won Godot 4 / GDScript lessons

These cost real debugging time — worth not re-learning them:

- **A Container resets the `scale` (and rotation) of its children every time it lays them out** (`fit_child_in_rect`) - a scale set in code on a child of an `HBoxContainer` etc. is wiped at the first layout (found 2026-11-12: the highlighted view icon of the Player HUD was normal-sized at the start). Put the child in a plain `Control` holder of the same size and scale the child inside the holder (`PlayerHud._build_top_right()`).
- **A threaded `HTTPRequest` (`use_threads = true`) can't be cancelled while its connection is stuck**: `cancel_request()`, freeing it and quitting the app all
  wait for the thread, which sits in a blocking socket read until data comes - on a dead Wi-Fi connection effectively forever (found 2026-10-17, the update restart hung on
  it). Use non-threaded requests with a big `download_chunk_size`, plus our own no-progress timeout.
- **`--headless --import` is NOT a complete compile check for scripts nothing has loaded yet** (found 2026-10-07): it catches parse
  errors (bad indentation, unknown identifiers) when global classes are registered, but type-INFERENCE errors (`var x := <untyped
  expression>`, e.g. from `event.position` on an untyped `InputEvent`) only surface once the script is actually analysed/loaded - a
  new `CampaignMapView` shipped one through a clean import and was only caught by a scene test that instantiated it. For new
  scripts, run a throwaway scene that `load()`s every script under `res://scripts` and `res://autoload` (a loop over
  `DirAccess.get_files_at()`) and **grep the output for `SCRIPT ERROR`** (`load()` still returns a script object when it fails to compile,
  so checking for null is not enough - a failing script only shows as `Nonexistent function 'new'` when instantiated); the last full
  run (2026-10-07, 106 scripts + the four main scenes) was clean.
- **A "the model looks rotated/wrong" report against imported mesh data
  can have several unrelated root causes that look similar - don't keep
  re-deriving coordinate math by hand, check against a REFERENCE
  implementation instead, and know when to stop theorizing and just do
  what's being asked.** Confirmed 2026-09-16 - see **Mesh conversion:
  Godot's own native importer, not a hand-rolled parser** above for the
  full saga and its actual resolution (the hand-rolled `ObjMeshLoader.gd`
  parser this lesson was originally caught in has since been DELETED
  entirely, once it became clear "check a reference implementation" meant
  Godot's own native importer could just DO the real conversion, rather
  than informing yet another hand-patch of the custom parser) - a real
  rotated-monster report led to FOUR diagnoses in sequence, only the last
  one landed. #1 - correctly knew "Unity is left-handed, Godot is right-
  handed" and patched for it, but had NOT actually inspected what
  `UnityPy`'s own OBJ exporter does internally - it already performs
  that exact conversion itself, so the fix double-applied it (negating
  two axes is a proper rotation, not a reflection - looked plausible,
  fixed nothing, and broke the mesh's own already-correct winding on the
  way). Actually reading the EXPORTER'S SOURCE (not its docstring) caught
  this. #2 - reverting to loading the file completely literally still
  looked wrong; direct computation (checking winding-implied normals
  against the file's own explicit normals across 2000 triangles) proved
  the geometry itself was never a handedness/winding problem. #3 - the
  user reported what axis setting they needed in a completely independent
  tool (Blender's OBJ importer, "Up: Z, Forward: X" instead of Blender's
  own default) - a real, confirmed fact about what BLENDER needed, so it
  got implemented as an axis remap - but turned out to be the wrong
  explanation for what GODOT needed: the single most direct test
  available (importing the SAME file through Godot's own native `res://`
  OBJ importer, no adjustment) looked correct, directly contradicting
  that remap. #4 - at that point continuing to theorize about
  coordinates was no longer productive; the user asked directly to flip
  the normals, so that's what happened - a plain negation, no further
  coordinate-math justification attempted. General rules this leaves
  behind: for this class of bug (import looks mirrored/rotated/inside-
  out), prefer checking a known-working reference tool's required
  settings or a library's actual source code over re-deriving cross-
  product/handedness math from scratch more than once - each re-
  derivation is a fresh chance to make the same kind of confident,
  plausible-sounding, wrong guess; and once a user has asked for a
  specific concrete change more than once, do that change rather than
  continuing to investigate alternatives they didn't ask for.
- **`GraphEdit` requires port-type pairs to be explicitly whitelisted via
  `add_valid_connection_type(from_type, to_type)` before it will ever emit
  `connection_request`** - even for two ports of the IDENTICAL type (e.g.
  both `0`, the default `set_slot()` type used everywhere in this
  project). Type compatibility is checked before the signal fires, not
  after, so without registering a type pair a drag visually snaps to a
  valid-looking target port (that's just `GraphEdit`'s own drag-preview
  feedback, unconditional) but is silently discarded on release - no
  signal reaches your handler, no error prints anywhere. Confirmed
  in-editor 2026-09-12 in `ObjectivesDialog.gd` - fixed with a single
  `_graph.add_valid_connection_type(0, 0)` once, in `_ready()`.
- **`Tree.select_mode = SELECT_MULTI`'s own native mouse click handling
  doesn't reliably clear the previous selection on a plain (no Ctrl/Shift)
  left-click** - confirmed in-editor 2026-09-14 in `CreatorOutline.gd`:
  a plain click could intermittently leave a stale item selected
  alongside the newly-clicked one, making `CreatorPropertiesPanel.gd`'s
  "N items selected" batch panel appear for a selection the user never
  actually made. Keyboard navigation (arrow keys + space) did NOT have
  this problem - comparing the two symptoms (native click path acting up,
  Tree's other native selection path behaving correctly) was what
  actually pinned this down to mouse click handling specifically, rather
  than a bug in this project's own `_recompute_selected_ids()` (which
  just reads whatever Tree's `get_next_selected()` reports - garbage in,
  garbage out). No Godot bug report was tracked down for this one (unlike
  the `GraphEdit`/`_connection_layer` issue above, which has an upstream
  issue number) - fixed defensively rather than by identifying the exact
  root cause: `gui_input` fires AFTER Tree's own built-in click handling
  has already run for the same event (the signal, not a virtual override
  you can pre-empt), so a plain-click handler there can't prevent
  whatever Tree just did, only correct it immediately after - call
  `_select_only(item)` (`deselect_all()` + `item.select(0)`)
  unconditionally on every plain click, leaving Ctrl/Shift-held clicks
  untouched (that's the native toggle/range-select actually working).
  General rule: don't assume a `SELECT_MULTI` Control's native mouse
  click semantics exactly match its keyboard semantics - verify the
  mouse path specifically (or just take explicit control of it, as here)
  rather than trusting docs/convention for something this fiddly.
- **GDScript's `==` throws a runtime error for some mismatched Variant
  type pairs (e.g. `int == String`) instead of just returning `false`** -
  confirmed in-editor 2026-09-14 in `PlayerDialog._on_button_pressed()`:
  every button press from every `ask_*()` method funnels through this one
  handler, which checked `result == "_next"`/`"_back"` (string sentinels
  `ask_narrative()`'s own Next/Back buttons pass) unconditionally. That
  was silently fine while every OTHER `ask_*()` method's results were
  `null`/`bool` - but the moment `ask_choice()` (new the same day) started
  passing `int` results (an option's index, or `-1` for Cancel), the very
  next button press anywhere in the app hit `Invalid operands 'int' and
  'String' in operator '=='` - a hard runtime error, not a false
  comparison. Fixed by guarding the string comparisons behind
  `typeof(result) == TYPE_STRING` first. General rule: a `Variant`-typed
  equality check against a literal of one specific type (a string
  sentinel, a specific enum value, ...) needs a `typeof()`/type guard
  first if the variable could ever hold a genuinely incompatible type -
  don't assume `==` degrades gracefully to `false` the way it does in
  more dynamically-typed languages. **Follow-up, same day**: applied the
  same defensive treatment to `MissionRuntime._declared_type()`/
  `_coerce()`, which both used `null` as a "not found"/"failed" sentinel
  compared via `== null` - but their SUCCESS values can legitimately be
  `0`/`false`/`""`/`0.0` (a `MissionVariable.Type.BOOL` is enum value
  `0`; `round_number`/`player_count`, the only types ever actually
  exercised before `MissionVariablesDialog.gd` existed, are both
  `Type.INT` = `1`, so `0` had literally never reached this comparison
  before). Whether `0 == null`/`false == null` actually misbehaves here
  was NOT conclusively confirmed (unlike the `int == String` case above,
  which had a hard reproducible error) - fixed proactively rather than
  root-cause-confirmed, given the same project had just hit one real
  instance of this exact category of bug hours earlier.
  `_declared_type()` now returns a plain `int` with `-1` as an
  unambiguous "not found" sentinel (never a valid enum value) instead of
  `Variant`/`null`; `_coerce()`'s callers check `typeof(x) == TYPE_NIL`
  instead of `x == null`.
- **`Node.add_child()` silently discards a colliding requested name and
  falls back to Godot's own auto-generated placeholder (`@ClassName@N`)
  instead of erroring or suffixing it** - and `queue_free()` being
  DEFERRED (only actually removing the node at end of frame) is exactly
  what creates that collision in any "clear everything, then re-add fresh
  copies with the same computed names" rebuild pattern. Found 2026-09-13
  in `ObjectivesDialog.gd`: `_rebuild_graph()` used to `queue_free()` the
  old `GraphNode`s before re-adding new ones keyed by the same
  `MissionObjective.id`-derived names - a SECOND rebuild within the same
  frame (e.g. clicking "Add Root Objective" twice) re-added a node named
  `"obj_obj_1"` while the OLD `"obj_obj_1"` was still technically present
  (queued, not yet removed), so Godot silently renamed the NEW one to
  `@GraphNode@642` instead - breaking every later name-keyed lookup
  (`_node_by_name.get()` for that node) with no error anywhere, since
  from `add_child()`'s perspective nothing went wrong. Manifested as
  `connection_request` firing correctly but resolving one endpoint to
  `null` and silently no-op'ing. Fixed by using immediate `remove_child()`
  + `free()` instead of `queue_free()` when a rebuild is about to re-add
  replacements under the same names in the same call. General rule: never
  `queue_free()` something you're about to synchronously replace with a
  same-named sibling - use immediate `free()` (after `remove_child()`) so
  the old node is actually gone before the new one claims its name.
- **`GraphEdit.get_children()` returns its own internal `_connection_layer`
  node, even though internal children are supposed to be excluded by
  default** - a confirmed upstream Godot engine bug
  (godotengine/godot#91857), not something this project got wrong. Found
  2026-09-12 in `ObjectivesDialog.gd`: `_rebuild_graph()`'s "clear
  everything and rebuild" step used to `queue_free()` every child
  `get_children()` returned, which destroyed that internal layer along
  with the real `GraphNode`s - `GraphEdit.gui_input()` then hard-errored
  on every subsequent click ("connections_layer is missing", a `<C++
  Error>` pointing at `graph_edit.cpp`'s own `gui_input()`), which
  manifested as node-dragging silently not working at all while
  connection-dragging partially still did (apparently a different
  internal code path). Fixed by filtering to `if child is GraphElement`
  before freeing - the general rule: **never blindly clear/free every
  child of a Godot container Control that manages its own internal
  children** (`GraphEdit`, and plausibly others like `Tree`/`TabContainer`)
  - filter by type/ownership to only touch nodes your own code actually
  added.
- **`res://` is read-only in an exported build; `user://` is the
  writable-everywhere location for anything a running game/tool needs to
  write itself** (settings, save files, backups, logs). Inside the Godot
  editor `res://` maps to the real project folder and writes happily,
  which makes this easy to get away with during development and only
  fail once actually shipped - this project's Creator ships as an
  exported Windows `.exe` (see **CI / Release** below), so anything it
  writes at runtime (`CreatorSettings`'s settings file,
  `CreatorAutosave.gd`'s backups) has to target `user://`, matching the
  precedent `OfficialAssetOverrides` already set for the same reason. A
  request that explicitly asks for `res://` for something the tool itself
  will write at runtime is worth double-checking against this before
  building it as asked.
- **A custom autoload/class name can silently collide with a Godot
  built-in of the same name.** The autosave settings autoload was
  originally named `EditorSettings` — which is also the name of a
  **built-in Godot 4 engine class** (the real editor's own preferences
  singleton, part of the editor API). Registering a custom autoload under
  that identifier in `project.godot` doesn't error at save/load time, but
  the global name resolves ambiguously and the custom autoload doesn't
  show up/work as expected ("EditorSettings seems to be something from
  core, i dont see it appear" — caught by the user in-editor, not by
  review). Fixed by renaming to `CreatorSettings` (and its dialog,
  `EditorSettingsDialog` → `CreatorSettingsDialog`, for consistency, even
  though only the autoload's own name actually collided). Before naming a
  new autoload or `class_name`, worth a quick check against Godot's own
  built-in class list, especially for generic-sounding names
  (`EditorSettings`, `ProjectSettings`, `Input`, etc.) — this project's
  existing autoloads/classes all use a `Creator`/`Mission`/project-specific
  prefix precisely to avoid this category of clash, and this is the one
  case that didn't follow that convention.
- A `Container`-managed child (`layout_mode = 2`, e.g. a `TabContainer`
  tab) should **never also call `set_anchors_and_offsets_preset()`/set
  `offset_*` on itself** in code. It's tempting to assume the Container
  will harmlessly override it, but confirmed in-editor that's not
  reliable: `CreatorPalette._build_ui()` called
  `set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)` on itself
  (a leftover from before it became a `TabContainer` tab), which spans
  full height from y=0 regardless of the tab bar's own height — it
  rendered on top of and ate clicks meant for `SidePanel`'s own tab
  labels, making tabs unswitchable. Verify, don't assume, when a Control
  gains a Container parent it didn't originally have.
- `Node._input(event)` fires on **every** node that defines it, for
  **every** input event, unconditionally — BEFORE Godot's own GUI system
  gets a chance to route the event to whatever `Control` is under the
  cursor. Confirmed in-editor 2026-09-10: `FreeLookCamera._input()`
  engages right-click-drag camera-look (which captures/hides the mouse)
  regardless of what the click was actually over, so right-clicking
  `CreatorOutline`'s `Tree` for its context menu ALSO engaged the camera,
  capturing the mouse out from under the menu (looked like the mouse
  "froze" and the menu appeared re-centered mid-screen — it was reading
  the just-recaptured cursor position). Fixed by checking
  `get_viewport().gui_get_hovered_control() != null` at the top of the
  right-click handler and bailing out if so — any future raw `_input()`
  handler in this project that reacts to a mouse button needs the same
  guard once UI can plausibly be under the cursor at the same time.
- **Windows' filesystem is case-insensitive; Godot's resource/class
  registration is not.** Found 2026-09-10: `map/LayeredMapCore.tscn` and
  three mission `.tres` files had `res://scripts/Tileplacement.gd`
  (lowercase `p`) baked into old `ext_resource` entries — a stale
  authoring-time typo that loaded fine for a long time (Windows doesn't
  care) until Godot's global class registration started treating it as a
  SECOND script independently declaring `class_name TilePlacement`,
  producing a baffling "Class 'TilePlacement' hides a global script
  class" parse error pointing at the correctly-cased file's own
  declaration line. If a `class_name` error ever again points at a
  script's own declaration line rather than anywhere it's used, grep the
  project for a differently-cased version of that script's filename
  before assuming the code itself is wrong.
- `Tree.clear()` followed by `Tree.create_item()` (the standard "rebuild
  this Tree from scratch" idiom, used by `CreatorOutline._rebuild_tree()`)
  is **not safe to call at high frequency, back-to-back** — confirmed
  in-editor 2026-09-10: with `LayeredMap.mission_objects_changed` firing
  once per painted floor cell, dragging to paint several cells in one
  stroke called `refresh()`/`_rebuild_tree()` many times in quick
  succession, and `create_item()` intermittently returned null mid-rebuild
  ("Cannot call method 'set_text' on a null value"). Fixed by having
  `refresh()` coalesce repeated calls into a single `call_deferred()`-
  scheduled rebuild instead of one immediate rebuild per call — cheap
  insurance for any future UI that rebuilds a `Tree` (or likely other
  from-scratch-rebuilt controls) in response to a signal that can fire
  many times per frame/stroke.
- `Basis.from_orthogonal_index()` / `Basis.get_orthogonal_index()` are **not exposed
  to GDScript**. Use `GridMap.get_cell_item_basis(cell)` (read) and
  `GridMap.get_orthogonal_index_from_basis(basis)` (write) instead — both are instance
  methods on GridMap, so borrow any GridMap node purely for the calculation.
- All three GridMaps (Floor/Prop/Underlay) intentionally **share one
  MeshLibrary** — you cannot tell "this is a floor tile" from "this is a pillar" by
  which grid's library you query. `FootprintRegistry.get_layer()` is the actual
  source of truth.
- This project's GridMaps have **Center X/Y/Z all OFF** — `map_to_local()` returns a
  cell's *corner*, not its center. Any code building world positions from cell indices
  needs to account for this explicitly.
- `F5`/`F6`/`F7`/`F8` are Godot's own Run Project / Run Scene / Pause / Stop shortcuts
  and get intercepted by the editor even during a running scene — never bind in-game
  debug hotkeys to these. Similarly, `Tab` is `ui_focus_next` and stops reaching
  `_unhandled_input` once real `Control`/`Button` nodes exist in a scene.
- `FileDialog.access` must be **`Resources`** or **`User Data`** (whichever
  matches the actual `res://`/`user://` path you're browsing -
  `CreatorSaveLoad.gd`/`MainMenu.gd`'s mission dialogs use `User Data` +
  `root_subfolder = "user://missions/"`, `CreatorSettingsDialog`'s backup
  location field is a plain `user://`-prefixed `String`, not a `FileDialog`
  at all), never `File System` — the latter returns absolute OS paths that
  don't resolve the same way as `res://`/`user://` paths for `ResourceLoader`.
- Cross-script type inference (`:=`) can fail for a method's return type when that
  method lives on a different custom `class_name` script — use explicit type
  annotations (`var x: int = ...`) as a reliable workaround.
- `@onready` vars resolve in scene-tree sibling order (depth-first) — a sibling node's
  script can run its own `_ready()` *before* another sibling has populated its
  `@onready` vars, if it happens to sit earlier in the tree. `await
  get_tree().process_frame` at the top of `_ready()` makes code order-independent
  instead of accidentally depending on node arrangement.
- GridMap only stores an item at a multi-cell placement's **origin cell** — every
  other cell it visually covers is empty as far as GridMap itself is concerned. Any
  "what's at this cell" query (erase, movement, LOS) needs an occupancy dictionary
  (`occupied_cells` / `floor_occupied_cells`) to translate back to the real origin.
- **Rotating a multi-cell footprint must happen at tile-square granularity, before
  expanding to fine cells** — rotating an already-expanded, corner-anchored block
  rotates around the wrong pivot and silently produces a shape that "looks right
  unrotated, wrong once rotated."
- Rotating a "min-corner + extent" offset (a region, not a bare point) needs an extra
  correction term beyond naive point-rotation, to account for the region's own extent
  also needing to rotate.
- Individual mesh assets can have inconsistent pivot placement relative to each other
  — the pillar meshes needed their own specific calibrated offset
  (`Vector3i(1, 0, 0)`, not the naive `Vector3i.ZERO`) because their real pivot sits
  on a different corner convention than the floor tiles/stairs use. When something
  still looks wrong after fixing the general math, check whether it's an
  asset-specific quirk rather than a shared bug.
- Follow-up to the above: the pivot-corner mismatch is now **auto-detected and
  corrected** (`FootprintRegistry._apply_pivot_correction()`), instead of hand-fixing
  each affected tile's offsets. Every mesh's Blender pivot sits on a genuine corner of
  its own geometry, so cells adjacent to the origin along one axis only ever extend in
  a single direction — never both. `expand_footprint()` assumes that direction is
  always -X/-Z; if a mesh's authored data shows the origin's own row (`z == 0`)
  extending toward +X, or its own column (`x == 0`) extending toward +Z, that means
  its real pivot sits on the opposite edge, and every offset needs a uniform `+1` on
  that axis to compensate. This is checked automatically from the raw `FOOTPRINTS`
  data now (discovered via `3a`/`3b`, where `3b`'s origin sits at the shape's own
  leftmost column — pure `x >= 0` throughout — while `3a`'s doesn't). It only works
  when there's a second offset to compare against, so a 1×1 footprint (the pillars)
  can't be auto-corrected this way and still needs its manual offset — see the note
  by the pillar entries in `FOOTPRINTS`.

## Current data authored so far

- Floor tiles: `1a`/`1b`, `2a`/`2b` (2×3 rectangle), `3a`/`3b` (notched rectangle,
  mirrored faces), `4a`/`4b`/`5a`/`5b` (stepped/L-shape, mirrored faces — tile 5
  shares tile 4's shape), `6a`/`6b` (notched rectangle), `7a`/`7b` (plus/cross),
  `8a`/`8b` (small cross/T notch), `9a`/`9b` (large irregular slanted shape,
  mirrored), `10a`/`10b` (notched rectangle), `11a`/`11b` (irregular slanted
  shape, mirrored), `12a`/`12b` (notched rectangle), `13a`/`13b` (large notched
  shape, symmetric), `14a`/`14b` (irregular stepped shape, mirrored), `15a`/`15b`
  (wide notched rectangle, symmetric), `16a`/`16b` (large irregular shape),
  `17a`/`17b` (notched rectangle, symmetric), `18a`/`18b` (large 7×7 octagon-ish
  shape, 36 cells), `19a`/`19b` (small solid rectangle), `20a`/`20b` (staggered
  zigzag), `21a`/`21b` (small 4×4 cross) — all of these except `9a`/`9b`,
  `13a`/`13b`, and `21a`/`21b` were derived from mesh geometry rather than
  hand-typed ASCII art, see **Footprint extraction from mesh geometry** below.
  - `6a`/`6b` and `19a`/`19b` were modeled from memory at first; the author fixed and verified them
	(2026-11-10), so nothing is open for them any more.
  - `9a`/`9b`, `13a`/`13b`, and `21a`/`21b` were hand-authored from ASCII art
	instead of extracted (their footprints in `FootprintRegistry` are the source of truth).
  - `bridge.001` and `stair.001` are also present in `floors.glb` but aren't
	tile-face names and are deliberately skipped by the extraction tool - the
	user has flagged these as unexpected/leftover, not (yet) real tiles.
  - Remaining tile numbers beyond what's listed here still need their meshes
	added to `floors.glb` (or shapes measured/entered by hand) and re-run
	through the tool.
- `stair` — 3×2 shape entered; the low/high point distinction and `LEVEL_LINK` wiring
  (which cells it actually connects, and across how many levels) is **not yet done** —
  that's mission-instance-specific data, not something the mesh shape alone defines.
- Pillars `tall`/`mini`/`medium` — 1×1 tile-square, correctly calibrated.
- `ComponentInventory.MAX_COUNTS` — placeholder numbers throughout, needs real counts
  from the physical component list.
- Underlay hazard layer (`water`/`acid`/`lava`/`spikes`) — fully wired up and
  paintable: 4th GridMap, `FootprintRegistry` shapes, `ComponentInventory` card
  grouping (`water`/`spikes` share one physical card, `lava`/`acid` share another,
  max 4 each — real confirmed counts), mesh items present in `descent-meshes.res`,
  sourced from `underlays.tscn` (root-level, same role as `floors.tscn`/
  `pilars.tscn`/`stair.tscn` — the mesh-authoring source, not dead/orphaned).
- Furniture props `cart`, `chest`, `pot`, `table`, `well` (added 2026-10-16, `furniture.tscn` / `models/furniture.glb`, merged into `descent-meshes.res`
  as items 58-62): `cart` and `table` are 2x1 tile squares along X, the other three 1x1 (`FootprintRegistry.FOOTPRINTS`); no logical overrides, no component limits.
- Furniture props `small-table` (1x1) and `barricade` (2x1 along X, like `table`) (added 2026-10-18, same `furniture.tscn` / `models/furniture.glb`): registered in `FootprintRegistry.FOOTPRINTS`; they only become paintable once the two meshes are added to `descent-meshes.res` (the mesh library) - no logical overrides, no component limits.
- Props `big-ladder` and `small-ladder` (added 2026-10-20, 1x1, same `furniture.tscn` / `models/furniture.glb`; the meshes are items 65/66 of `descent-meshes.res`): registered in `FootprintRegistry.FOOTPRINTS`, paintable in the Prop tab - no logical overrides (plain props), no component limits. Pivot/orientation not checked in the editor.
- Prop `fence` (added 2026-10-16) — the see-through variant of the gate: same 2×1 footprint
  and same walkable/non-LOS-blocking defaults (`FootprintRegistry`); mesh comes from `props.tscn`.
- Props `gate` (2×1 column, origin unmarked/assumed at the bottom cell — worth
  double-checking in-game), `archway` (4×1 column), `tree` (1×1) — shapes entered,
  mesh items present. `gate`/`archway` default to walkable/non-LOS-blocking
  (treated as openings); `tree` defaults to blocking movement + LOS like a pillar.
  These are naming-convention *defaults* only — unverified in-game.
  **Gates in archways are a confirmed, supported real case** (a real mission
  placed a gate inside an archway, footprints fully overlapping) — occupancy
  now supports this generically for any overlapping props, not just this
  pair, see `MissionData.occupied_cells`'s entry above.
- Token props `exploration`/`interact`/`umbra` (1×1 each, `models/tokens.glb`; **2026-11-05: the exploration token is white and the interact token blue - the two placeholder PNGs and their `OfficialAssetMap` entries were swapped, so `tokens_Exploration.png` is now the white one and maps to `Token_Interact`; the palette pictures stored in an already built `user://original_props/descent-meshes.res` stay the old colours until the asset import is run again**) —
  shapes entered, mesh items present, official-asset-mapped (see **Official
  asset overrides** above). Currently just placed props (`"prop"` layer,
  walkable/non-LOS-blocking naming-convention default) with no logic behind
  them yet - the event/interaction system they're meant to key into doesn't
  exist, see Open Items.

## Open items / natural next steps

1. Finish authoring the remaining floor tile shapes not yet in `FootprintRegistry`
   (see **Current data authored so far** above for exactly which numbers) - most of
   these can now go through `tools/footprint_extraction/` instead of hand-typed
   ASCII art once their mesh exists in `floors.glb` with a correct corner pivot.
2. ~~Real palette UI~~ — done, see `CreatorPalette.gd`, including the "jump to a
   placed instance" follow-up (via the "Show unavailable" mode + `locate_mesh()`).
   **Unverified in-editor** (built without visual feedback — I have no way to launch
   the Godot editor and see it rendered); worth confirming the layout/icons/jump
   behavior actually work before trusting it.
3. Monster spawns — data model exists, no authoring workflow, no combat/AI yet.
   **Combat exploration started 2026-09-15** - the first question was
   whether the Player could switch to a monster-facing view without
   disturbing the persistent UI at all; confirmed cheap (see
   `MonsterDisplay.gd`'s own entry above) since `CanvasLayer` was already
   a sibling of the 3D world content, not nested inside it. What exists so
   far is a **pure visual mockup** - a hard-coded grid of 4 placeholder
   cube "monsters" (base + figure, no real assets), toggled with a
   temporary hotkey, no interaction wired up.
   **Real monster art confirmed findable, same day** - "we might need to
   dig into the assets of the original game again" turned into
   `tools/asset_import/dump_all_assets.py` (see that tool's own entry
   above): 18 monster types found, cleanly organized, each with a real
   3D-miniature-style mesh. **The grid now wires all 18 to real meshes**
   (started as 4 - Centurion/Zealot/Doomcaller/Fae - then automated and
   expanded to the full roster the same day, see below), auto-scaled
   per-mesh via each one's own bounding box rather than a hand-picked
   constant (Centurion initially looked oddly large next to the others),
   and viewed through a real `FreeLookCamera` instead of a fixed angle
   (easier to tell what's actually wrong with a mesh by orbiting it - see
   `MonsterDisplay.gd`'s own entry). **Handedness/shading resolved
   2026-09-16** after a rocky path through a hand-rolled OBJ parser (four
   sequential fix attempts, several contradicted by the user's own direct
   tests - see **Mesh conversion: Godot's own native importer, not a
   hand-rolled parser** above for the full saga) - the actual fix was
   abandoning that parser entirely in favor of a one-off conversion
   through Godot's own native `res://` OBJ importer, re-saved as a
   portable `.tres` per monster, with zero per-monster YAW hacks
   (`extra_rotation_degrees` defaults to 0 across the board). **A second,
   unrelated orientation bug turned up right after that fix landed**: 3 of
   4 monsters (Centurion/Doomcaller/Fae) were lying face-down, only Zealot
   standing correctly - diagnosed via a headless `Mesh.get_aabb()` dump as
   a per-monster AUTHORING inconsistency in the original game's Unity
   assets, not a coordinate-system bug. Fixed via a new
   `pitch_correction_degrees` (X-axis) field, **confirmed working
   in-editor** on those 4 - see `MonsterDisplay.gd`'s own entry above for
   the full diagnosis and fix. **A third bug, same day, follow-up report**
   ("model 2 is off center") - fixing the pitch didn't fix horizontal
   centering, a separate concern (a mesh's own local origin not being
   centered under its geometry). Fixed via a `figure.basis`-based
   world-space pivot offset (rotation AND scale composed correctly via
   Godot's own `Basis`, not a hand-derived per-axis formula) - see that
   same entry above.
   **The pipeline itself got automated and the roster expanded to all 18
   monster types found in the game, same day** ("can we also update our
   importer python script... we want people to run that"):
   `tools/asset_import/import_monster_meshes.py` +
   `tools/asset_import/convert_staged_meshes.gd` replace the manual
   copy/`--import`/one-off-script sequence entirely (see **Mesh
   conversion** above and `tools/asset_import/README.md`'s "Monster
   meshes" section) - run for real against the actual game install and
   verified end-to-end (18/18 converted, sane non-NaN scale/position
   values for every one). Initial `pitch_correction_degrees` values came
   from generalizing the original 4's diagnosis into a
   `ratio = size.y / max(size.x, size.z) < 0.85` threshold rather than
   eyeballing 14 more dumps by hand - **that heuristic then got corrected
   against real user feedback the same day** ("Legionnaire, Vampire and
   Salamander are on their belly again... wolf needs the same rotation...
   but in the other way around... dragon is not a model we need, remove
   it") - three monsters the ratio had called "OK" were fixed to `-90`;
   Wolf took three rounds (`-90` -> `+90` -> finally `0`, back-derived by
   hand from a precise "bottom points to -Z" report once that got
   specific enough to compute rather than guess - it was correctly
   oriented all along, see `MonsterDisplay.gd`'s own entry above for the
   full derivation), and along the way surfaced a real sign-dependent bug
   in the vertical-lift math that stays fixed in the code regardless.
   Dragon was dropped from the roster entirely (17 monsters now, not 18).
   `MonsterDisplay.REAL_MONSTERS`
   lists all of them (`GRID_COLUMNS` bumped `2 -> 5` to stay roughly
   square, camera framing distance now scales with grid size). **Scaling
   itself reworked the same day too, the last request in this saga** -
   ("all these monsters are more or less the same size in real live, but
   they are not scaled like that") every prior fix scaled to match HEIGHT
   only, which left width/bulk totally unconstrained (confirmed as the
   actual cause: Wolf and Vampire landed on the identical forced height
   yet Wolf rendered visibly wider/deeper) - switched to scaling by the
   mesh's OVERALL BOUNDING-BOX DIAGONAL instead (rotation-invariant, no
   per-axis branching needed), plus a new per-monster `size_units` field
   (`1.0` default, `2.0` for Centurion - "centurion is 4 units square,"
   a REAL game-design fact, not scale noise) - see `MonsterDisplay.gd`'s
   own entry above for the full diagnosis, and its "Scaling reworked" note
   for the verified result (every 1-unit monster renders at an identical
   diagonal, Centurion at exactly double). **Still
   only the monsters the user has actually looked at are confirmed** -
   whichever weren't specifically called out as broken could still have an
   issue nobody's spotted yet; same iterative "check it, report what's
   wrong, fix it" process as everything else in this saga. Still fully
   open beyond that: reading
   `MissionData.monster_spawns` instead of hard-coded data (no authoring
   UI for it exists either),
   deciding what triggers entering this view at all (a checkpoint? an
   authored effect, the same "queue an id, `MissionPlayer` acts on it"
   shape `SHOW_STAGE`/`REMOVE_OBJECT` already established?), and extending
   `PlayerInteractionController`'s drag-and-drop so a drop target resolves
   against whichever monster card/stand a drag ends over instead of (or
   alongside) the 3D world raycast it does today - combat/monster AI
   itself remains explicitly out of scope beyond that.
   ~~The story layer (triggers/objectives/variables/prop actions) has a
   designed data model ... but no variable registry, no trigger/objective
   evaluator~~ - the evaluator (`MissionRuntime`, see **Story layer**) is
   done 2026-09-11 and wired into both the round loop and prop-action
   reporting; ~~only one field of authoring UI exists (the objective
   description)~~ - `ObjectivesDialog.gd`'s DAG editor (2026-09-12, see
   **Creator tooling**) covers objectives/conditions/effects/optional
   objectives now, and `PropActionsDialog.gd` (2026-09-13, same section)
   covers `InteractableEntry.actions`/`PropAction` editing.
   ~~`MissionVariable` declarations have no authoring UI, so a
   `Condition`/`Effect` referencing an undeclared name is silently
   inert~~ - done 2026-09-14, `MissionVariablesDialog.gd` (see **Creator
   tooling**), built specifically off a real bug report this exact gap
   caused. (`MissionTrigger` authoring: done, see `TriggersDialog`) and a `custom_variables` name dropdown
   for `Condition`/`Effect` rows (currently plain free-text everywhere,
   though at least checkable against `MissionVariablesDialog` now).
   The `exploration`/`interact`/`umbra` token props are placeable meshes
   with `actions`/behavior now authorable via `PropActionsDialog.gd`
   (nothing stops it now that the evaluator exists - still nobody has
   actually authored any on a real token yet).
4. Movement + line-of-sight in the Player — `MissionData.is_walkable()`/`blocks_los()`
   exist and are correct, but nothing calls them yet. The Player now runs the
   basic round loop (see **Story layer** and `MissionPlayer.gd`'s entry above)
   but still has no actual player tokens/movement on the map itself.
5. Wire up `LEVEL_LINK` stairs properly once needed (per-instance `link_from_cell`/
   `link_to_cell`, set when a specific stairs piece is placed in a specific mission).
6. `CreatorSaveLoad`'s New button has no unsaved-changes confirmation.
7. `ComponentInventory` limit warnings only `push_warning()` to the Output panel —
   needs on-screen UI feedback once there's any kind of HUD.
8. Fill in real `ComponentInventory.MAX_COUNTS` from the actual physical box contents.
9. ~~Decide which floor tile faces should use which shared floor material~~ — done
   (Blender remap assigns each tile face one of flagstone/grass/dirt/wood planks),
   and `OfficialAssetMap`/`OfficialAssetOverrides` now cover floor tiles the same
   way they cover the underlay hazards. **Unverified**: confirm in-editor that all
   8 override textures actually apply correctly across every tile face, not just
   the ones spot-checked so far.
10. ~~Snap floor/prop painting to tile-square granularity~~ — done.
	`CreatorController._update_hover()` now snaps `_hovered_cell` to the
	far-corner fine cell of its containing tile-square
	(`_snap_to_tile_square_far_corner()`, reusing
	`FootprintRegistry.fine_cell_to_tile_square()`) for every mesh except
	pillars (`FootprintRegistry.allows_fine_placement()`, exact-name lookup,
	currently just tall/mini/medium) - pillars genuinely place at
	tile-square intersections, everything else only ever made sense at
	whole-tile-square resolution. One snap point fixes placement, the ghost
	preview, and the grid overlay reference all at once, since they all read
	`_hovered_cell`. The reference grid overlay (`_update_grid_overlay()`)
	now also steps at tile-square spacing for the same non-pillar case
	(fine-cell spacing only for pillars) - previously fine-cell spacing for
	everyone. `_snap_to_tile_square_far_corner()` originally had an
	off-by-one (`ts*CELLS_PER_TILE - 1` instead of `ts*CELLS_PER_TILE`),
	caught and fixed by hand-verifying against `expand_footprint()`'s actual
	occupied-cell output rather than trusting the first derivation - the
	wrong version silently shifted every newly-placed non-pillar mesh one
	fine cell off from where the (already-correct)
	`get_tile_square_world_corners()`/spawn-overlay math expected it, which
	is what made the spawn overlay look shifted relative to freshly-placed
	tiles. **Unverified in-editor** - built without visual feedback, worth
	confirming placement across a few different tile shapes (not just
	pillars) before trusting it fully.
11. Player drag-to-interact (`PlayerInteractionController.gd`) - UI, hover
	highlight, and drop-detection are in (see that script's entry above).
	~~Dropping only `print()`s - nothing actually happens yet, needs the
	trigger/effect evaluator~~ - done 2026-09-11, see **Story layer**'s
	`MissionRuntime` entry and `PlayerInteractionController.gd`'s own entry
	above. ~~a picker UI once a prop can offer more than one action~~ -
	done 2026-09-14: `PropAction.conditions` gates which actions are even
	offered, and dropping now always presents a `PlayerDialog.ask_choice()`
	picker (Cancel always included) over whichever ones currently qualify -
	see **Story layer**'s `PropAction` entry and this script's own above.
	The game's own
	adjacency rule (interact only with what you're physically near) is NOT
	enforced and not wanted - like the real game, the table keeps track of
	positions (decided 2026-10-06); still needed: hiding the
	portrait dock during Darkness phase (currently stays up the whole
	time). ~~A real hero roster instead of hardcoded placeholder
	portraits~~ - done, see `EmbarkDialog`/`HeroCatalog` above (still
	placeholder names/art, but a real per-session party now, not a fixed
	count).
12. ~~The Creator's UI has been growing one field/button at a time...~~ —
	the requested 2026-09-10 redesign is done: a top-spanning `MenuBar`
	(File → New/Save/Load/Back) over an `EditorArea` splitting the 3D
	view's space from `SidePanel` - see `MainLayout`'s entry above. **Not**
	a real `HSplitContainer` (the offered fallback was taken instead) -
	`SidePanel` is a static 260px width, since a genuine drag-resizable
	split would need the 3D view rendered through a `SubViewportContainer`
	(it currently renders straight to the main viewport, not through any
	`Control`), which would also touch `CreatorController`'s screen-space
	mouse-ray math - a bigger refactor than this pass, and not yet decided
	whether it's worth doing. Revisit if a static-width panel actually
	proves cramped in practice.
13. ~~`SidePanel/Properties` is an empty placeholder...~~ — the "select a
	placed object" half is done, requested 2026-09-10: `SidePanel/Outline`
	(renamed from `Properties`) now has a real object-browser `Tree`
	(`CreatorOutline.gd`) plus group nodes for organizing placed objects -
	see **Creator outline tree** above and `MissionGroup`/`InteractableEntry.
	id`/`parent_id` in the data layer section. Still remaining: the actual
	per-object PROPERTY EDITING content - `reference_name`/`visible` are
	now real editable fields, and `InteractableEntry.props` (the free-form
	custom dict, including its one well-known `interactible` key) has a
	full add/edit/remove UI via `PropertiesDialog` (`CreatorPropertiesPanel.gd`'s
	"Custom Properties…" button, requested 2026-09-10, see that entry
	above), and `actions`/`PropAction`s (what a player can report doing to
	a prop, and the effects that fire) now has one too - `PropActionsDialog`
	(new 2026-09-13, see **Creator tooling** below), opened via the same
	panel's "Actions…" button, sibling of "Custom Properties…".
	**Organizing objects INTO groups got a lot easier 2026-09-14** (the
	prerequisite the exploration/visibility-cascade goal below was
	actually blocked on): `CreatorController.working_group_id` auto-
	parents newly-DRAWN objects/tiles into a designer-chosen group (the
	persistent toolbar's "Working group:" dropdown, `CreatorToolbar.gd`),
	and the outline tree's new
	multi-select (`SELECT_MULTI`, ctrl+click/shift+click) + `CreatorPropertiesPanel.gd`'s
	"N items selected" panel batch-moves several already-placed objects
	into a group at once, in one undo step - see **Creator outline tree**
	and that panel's own entries above. True drag-and-drop reparenting (a
	"Move to…" context-menu item, and now the batch panel, do the same job
	without it) is still a possible, lower-priority follow-on. **The
	visibility cascade itself is done too, 2026-09-14** - `MissionGroup.visible`/
	`InteractableEntry.visible`/`TilePlacement.visible` now feed
	`MissionData.is_effectively_visible()`, consulted by `LayeredMap`'s
	Player-only paint pass (`apply_mission(mission, respect_visibility)`) -
	see **Story layer**'s "Show Stage" entry for the full mechanism (a new
	`Effect.Type.SHOW_STAGE` reveals a group both in data and on screen,
	fired automatically for the starting room and authorable via
	`PropAction`/`MissionObjective` effects). This closes out the "rooms
	behind a door aren't visible until discovered" exploration mechanic
	this whole grouping-tooling pass was building toward.
14. ~~Wall painting isn't actually used in real missions~~ — done, removed
	2026-09-11 (the user's own words, "the game has no such concept").
	Removed entirely: `WallGridMap` (from `map/LayeredMapCore.tscn`),
	`LayeredMap.wall_grid`, `CreatorController.PaintLayer.WALL` (and its
	`_current_grid()`/`_grid_for_mesh()` branches), `CreatorPalette`'s
	"Wall" tab, `TilePlacement.Layer.WALL` (enum renumbered to
	`{ FLOOR, UNDERLAY }` — the two saved test missions with underlay
	placements, `missions/underlays.tres` and `missions/test_mission.tres`,
	had their `layer = 2` fields migrated to `layer = 1` to match), the
	dead `wall_`-prefix handling in `FootprintRegistry`
	(`LOGICAL_DEFAULTS`/`get_layer()` — no mesh asset ever actually used
	that prefix), and `CreatorOutline.gd`'s WALL-skipping filter (now
	moot - `floor_placements` only ever holds FLOOR entries). Also
	simplified `LayeredMap.rebuild_floor_tiles()`/`apply_mission()`, which
	used to key/branch on `(layer, origin_cell)` specifically to
	distinguish floor from wall on a shared GridMap cell coordinate - now
	keyed by `origin_cell` alone, same as `rebuild_underlay_tiles()`
	already did.
15. **NOT PLANNED (decided 2026-10-06): hero hit points/damage stay physical, like the real game - this effect is not needed.**
	(Original note:) **A "told-target" / all-players negation effect** (new 2026-09-14,
	explicitly deferred by the user the same day "Test" itself was built -
	see **Story layer**'s "Test" entry, scenario 3) - e.g. "a pillar
	collapses, all players take 8 damage, an agility test negates" (roll 6
	successes, only take 2 damage). NOT a "Test" in this codebase's sense:
	no pass/fail branching, and the required number IS told to the table
	up front (the opposite of `Effect.Type.RUN_TEST`'s "never expose the
	target" rule) - the roll's raw number instead needs to feed an
	arithmetic formula against a separately-applied numeric effect (like
	damage), and it applies independently per player in the roster, not
	once. Blocked on damage not existing yet either way. Likely its own
	`Effect.Type` once damage is designed, reusing `PlayerAttribute` but
	otherwise a fundamentally different shape from `RUN_TEST` - not a
	variant of it.
16. ~~`BaseGapDetector.gd`'s wall-vertex search doesn't correctly handle
	the base's real shape~~ - **resolved 2026-09-17** by removing the
	search entirely rather than fixing it (see **Base-disc color-tab gap
	detection** above for the full saga): the base being an ANNULUS
	(hollow, an outer rim wall + a separate inner platform) made any
	mesh-adjacency-based search fundamentally fragile (it could always
	jump across the hollow gap for a short-walled mesh), so
	`detect_gap_quad()` now SYNTHESIZES the inner two corners directly
	above the outer ones (same X/Z, `GAP_WALL_HEIGHT_PCT` of the mesh's
	own height higher) instead of searching for them - there's no longer
	any adjacency walk that could cross the gap at all. Still an open,
	lower-priority follow-up: `GAP_WALL_HEIGHT_PCT` (0.03 default) is a
	visual tuning knob, not derived from geometry - `detect_gap_quad()`'s
	optional `wall_height_pct` parameter makes it easy to try other values,
	but the actual "does this look right" call still needs the user's own
	eyes on the rendered result in the Player, not another guess from this
	environment.
17. ~~Wight's gap marker is still visibly wrong, cause unidentified~~ -
	**resolved 2026-09-17**, though not by finding Wight's own specific
	root cause - the whole detection approach it was built on got
	replaced the same day (see **Base-disc color-tab gap detection**
	above): the user rewrote `detect_gap_quad()` from scratch with a
	simpler quadrant/max-Z heuristic, which needed three real bugs fixed
	(a silent `-1`-index fallback, an absolute-vs-percentage floor
	tolerance, and a not-centered-on-the-ring's-own-centroid quadrant
	split) plus one knock-on fix (the outer_a/outer_b labeling swap that
	silently undid the earlier "extrude in the other direction" call) -
	all confirmed by direct computation, not guessed, and all verified
	end-to-end across the full 17-monster roster. Confirmed working by
	direct review in the Player ("ok it looks good finally" / "ok it
	looks better"), Wight included. See item #18 for the deliberately
	deferred follow-up (an exact notch outline instead of this
	still-approximate quadrant heuristic).
18. **Calculate the exact outline of the notch, instead of approximating
	it with a quadrant/max-Z heuristic** (new 2026-09-17, explicitly
	deferred by the user - "ideally we somehow can calculate the exact
	outline of the notch but for now this is more than good enough...
	add that to our todo list as an optional improvement") - the current
	`detect_gap_quad()` picks a single floor vertex per side (highest Z
	relative to the floor ring's own centroid, split by X sign) and
	`MonsterDisplay` synthesizes a fixed-size rectangular panel from those
	two points; it doesn't trace the notch's own actual boundary/shape at
	all. Good enough for the current test-marker purpose, but a truly
	exact outline would need to actually walk the notch's real edge
	geometry (something closer to the annulus-aware approaches tried and
	reverted earlier in this same saga - see that section above for why
	those didn't pan out) rather than approximating it with one
	rectangle. Low priority, optional - not blocking anything.
19. ~~create variables in place~~ **DONE 2026-10-08 (compile-checked only)**: every variable picker built by `EffectEditor` ends in a "+ New variable…" entry (`_wire_variable_option()`: Condition/Effect rows, Set Variable, message "Variables…", Math operands - type locked to INT -, and the Test's accumulate picker - INT). It opens a small create dialog (`EffectEditor.ask_new_variable()`: name, type, default; blank/duplicate names refused), adds the variable as ONE undo step to `MissionData.custom_variables` or, in campaign mode (`campaign_mode`/`campaign_target`, set by `CampaignEditor._bind_variable_editor()`), `Campaign.variables`, selects it in the picker and calls `variables_changed` (the campaign editor rebuilds its panel; the mission dialogs only refill the picker you used, the others update on their next rebuild). The campaign editor's mission-variable mappings offer it on their campaign side (type locked to the mission variable's). Narrative step/answer conditions and effects use the same rows, so they have it too.
20. **Weapon part abilities**: all done, a message dialog, or table-only (2026-10-10). Still open around them: the defense ability behaviours (step 2: defense +1 until round end, status immunities, Berserker damage, Specter chance...), defeat texts (31), activation abilities, the game's real tier numbers, enemy tactics - see the notes under "Monster defense abilities in the game data". The combat dialog flow with part abilities was not run in a Player session.
21. **Loot, crafting and items**: the game's drop rules are unknown (see **Game item data**) - find out / decide how a defeated
	monster's `loot` becomes materials, then add: material inventory in the campaign state, crafting/shop prices from the recipes
	(387 recipes exported), potions (consumables with once-per-mission use, hero limits, "+"), armor (27 + "+"), trinkets (20 + "+").
	Armor and potions are only LISTED so far.
23. **TODO (user, 2026-10-16): rebrand the app as "Ascent" and give it a subtitle.** The logo already says ASCENT, but everything else still says "Descent Engine" (window title / `config/name`, the export name
	`Descent-Engine` and so the release file names + the user data folder, README, in-app texts, the OfficialAssetMap/asset-tools bundle that relies on the project name). Renaming `config/name` also changes the
	**user data folder** (`user://` lives under the project name), which would orphan every player's saves, imported assets, voices and settings - needs a migration or keeping the old folder name via `config/use_custom_user_dir`
	with `custom_user_dir_name`; and the auto-updater matches release files by `Descent-Engine-<platform>.zip`. A subtitle (e.g. under the logo on the main menu) still has to be chosen. Not started - the user wants to focus on more props first.
24. **Campaign shop (designed with the user 2026-10-16; first version BUILT 2026-10-17, see the end of this item)** - follows the original game: a **market** (buy AND sell materials for gold, at the game's material `Value`: 5 common, 25-30 essences; buying at the full value; selling at a campaign setting `sell_percent` 0-100, default 50, rounded down per unit, 0 = no selling - chosen with the user 2026-10-16), a **recipe shop** (buy recipes at the recipe `Value`: 120 base, 150 upgrade, a few 200-300) and a **smithy** (forge an item from an OWNED recipe + materials). Upgrades ARE recipes (`IsUpgrade`, `BaseItemId`, `CraftedItemId`, own ingredients; forging one flips our `upgraded_cards`, only for an owned base item). `XPRequiredForDrop` (4-7, or 99 = story only) is read as "available once the party XP is that high" (interpretation); the game's act of a recipe is ignored (kept in the data, could still identify which physical box a piece belongs to). New party state: `owned_recipes`. The recipe shop **rotates but is predictable**: one rotation step per WON chapter or side quest (not on a loss/replay); every recipe that appears stays at least N steps (default 3, configurable per shop), then some leave at random and new ones are drawn from the eligible pool (not owned, XP requirement met, right act); the stock comes from a per-shop seed + step counter kept in the save (no rerolling by reloading), the shop marks what "leaves after the next chapter", and shows a vague HINT about the next arrival ("a shipment of light armor", "a sword recipe" - category from the item kind / weapon type, true because the next draw is already determined by the seed). Authors: stock size, min stay, pinned recipes, story recipes unlocked by a campaign condition. Potions, armor and trinkets come after weapons work end to end. Today's authored `CampaignOffer`s stay as a simple option. The party starts with the campaign's starting equipment set and NO recipes (recipes are only bought; user 2026-10-16). Open: whether the data has an armor class for "light armor" hints.
	**Built (2026-10-17, weapon recipes only, headless-tested logic, UI not seen):** `RecipeData` (static; the 308 weapon-part recipes from `user://item_data/items.json`: 121 new cards, 187 upgrades; label/hint helpers), `LootMaterials.VALUES` (gold value per material), `ShopRotation` (pure rotation: decisions one step ahead - `stock` entries with `leaving`, and `incoming` ids - seeded per shop, so the "leaves after the next chapter" marks and the rumour are always true), `ShopListedRecipe` (a hand-listed recipe, always on sale or after a chapter), `CampaignPlace.kind` (`OFFERS`/`MARKET`/`RECIPE_SHOP`/`SMITHY`) + `stock_size` (4) / `min_stay` (3) / `respect_game_requirements` (XP counter >= `XPRequiredForDrop`, 99 = never random; the recipe's game act is deliberately NOT used - campaigns have their own acts, 2026-10-19) / `listed_recipes`, `Campaign.sell_percent` (50), and in `CampaignState`: `owned_recipes`, `shop_steps`, `shop_state` (place id -> {seed, stock, incoming}), `advance_shops()` (called after a WON chapter or side quest; rotates the recipe shops of the current act), `shop_view()`, `buy_recipe()`, `forgeable_recipes()`/`can_forge()`/`forge()`, `buy_material()`/`sell_material()`/`sell_price()`. A recipe is only in the pool while it has something to make (a new card the party lacks, or an upgrade of an owned card that is not upgraded). The player shows a different panel per place kind (`CampaignPlayer._build_market_panel()` etc.); the campaign editor has a place-kind picker, the recipe shop settings and a "Markets pay (% of value)" field on the Campaign tab. **Map pins are the game's marker art (2026-11-04)**: `CampaignMapView` draws a mission chapter as `Icon_StoryQuest` (the gold "!" marker), a narrative chapter as `Icon_WorldEvent` (the blue star badge) and a side quest as `Icon_SideQuest` (the dark "!" marker) - mapped in `OfficialAssetMap` from dummy placeholders `models/ui/map_pin_story.png` / `map_pin_event.png` / `map_pin_side.png` (blue shield, speech bubble, orange shield), so a normal asset import fetches them and without it the placeholders show. Art 58 px tall, shrunk once to a cached 2x texture; start / finale chapters (editor) get a gold / purple ring, the selected pin a white ring; labels sit below the marker; the hit radius grew to 28. The marker under the mouse grows 14% (a glow was tried and dropped), and the cursor becomes a hand (`_set_hover()`, editor and player; reset on `NOTIFICATION_MOUSE_EXIT`; not while dragging). Places use the game's city badges by kind (`CampaignMapView.PLACE_ICONS`): market and recipe shop = `CityIcon_Shop` (the same badge, the labels tell them apart), smithy = `CityIcon_Armory`, alchemist = `CityIcon_Crafting`, an authored place with offers = `CityIcon_Person`; placeholders `models/ui/map_pin_shop/smithy/crafting/person.png`. Other candidates in the bundles: `Icon_Consumables`, `Icon_Materials`, `Icon_Armor`, `Icon_Coins` (white item silhouettes), `Icon_Fiction`, `Icon_Important`. **Table background (2026-11-04)**: `CampaignMapView` (editor and player) draws a wooden table (`models/ui/bg_campaign_table.jpg`, the author's picture, cropped to cover the whole control) under the map image, which gets a soft drop shadow; with no map image the grid sits on the wood. **Campaign player look (2026-10-19, branch `feature/campaign-player-redesign`)**: the play page is no longer a toolbar + map + sidebar: the map (`CampaignMapView`) fills the whole screen (image fitted and centred) and `CampaignHud` (`scripts/CampaignHud.gd`, mouse-transparent) floats over it in the mission player's style - Gear / Party toggles bottom-left with upward popup menus (Gear: Back to Menu, Options = the shared `VoiceSettingsDialog` with `live = false`, Rules Reference; Party: Campaign Log, Inventory), campaign name + act (and save name) top-left, XP and gold top-right, and, when a draft is played from the editor, "Back to Editor" in the Gear menu in the place of "Back to Menu" (moved there 2026-10-20). The sidebar is gone: clicking a pin (`_on_map_item_selected()`) fills `_side` and opens it in `_detail_dialog` (an `AcceptDialog`; closing it deselects the pin; `_say()`, `_play*()` and `_apply_result()` hide it first because two exclusive popups cannot be open). Nothing is selected = no popup (the act intro is only in the Campaign Log). A real-window test at 1280x720 shows the layout and the market popup; the Gear/Party menus were not clicked.
**Smithy stock + popup size (2026-10-19)**: the smithy lists the party's materials as a strip of `ItemTile.stock_chip()`s (picture + amount) above the recipes, and the ingredient chips of a recipe card read "have/needed" (green enough, red short). The place popup (`_on_map_item_selected()`) is a FIXED width of 640 (max 660) and 90% of the window height (max 94%) so content grows downwards and scrolls, never sideways (embedded windows are measured in the stretched 1152x648-style canvas, not in screen pixels). **Recipe cards (2026-10-19)**: the recipe shop and the smithy list each recipe as a card (`CampaignPlayer._recipe_card()`: an `ItemTile` of what it makes on the left; right: "Recipe/Upgrade - tier N" (or "Story recipe"), a note such as "Leaves after the next chapter!", an armor's rule text, the needed materials as `ItemTile.ingredient_chip()`s - red when the party has fewer - and the Buy recipe / Forge button). Checked in a real window with real data. **Market as tiles (2026-10-19)**: the shared tile builder `ItemTile` (`scripts/ItemTile.gd`: picture or placeholder, name, "+" badge, count, optional controls under the name) is used by the inventory and by `CampaignPlayer._build_market_panel()` - one tile per material with the party's count and Buy / Sell buttons (with prices) under it; the popup is 620 wide so five tiles fit a row. Checked in a real window. **Recipe tiers (2026-10-19)**: the game's `XPRequiredForDrop` is shown as a TIER (`RecipeData.tier()`: 4 XP = tier 1, 5 = tier 2, ... 8 = tier 5; 99 = tier 0 = story only), a recipe shop draws its rotating stock by a CHANCE PER TIER, `CampaignPlace.tier_weights` (relative numbers, index 0 = tier 1, default 50/30/15/4/1, 0 = never; editor: "Chance per tier"): every recipe weighs its tier's weight shared by the recipes of that tier in the pool (`CampaignState._recipe_weights()`), and `ShopRotation._shuffled()` is a weighted shuffle, so the share of a tier follows its weight whatever the number of recipes in it (checked: 50/50 gave 199/201 over 400 draws) - a shop has a bit of everything and sometimes a rare one. A tier with no eligible recipe (e.g. upgrades of cards the party does not own) is skipped and the party's XP counter and the game's act are NOT used any more (this replaces `respect_game_requirements` and the XP rule described under item 24 - at 0 XP every shop was empty). Story-only recipes only via the hand-listed recipes. The shop panel shows "Tier N" on each recipe. Counts: tier 1 = 31 recipes, 2 = 207, 3 = 20, 4 = 12, 5 = 1, story 91 (of the weapon/armor ones). **Narration in the campaign player (2026-10-19)**: `_announce(message, title, narrate)` reads the campaign introduction, each act introduction and the story after a won chapter aloud through `Narrator` (`_speak()` - only when `Narrator.is_enabled()`, with `_speakers()` = the campaign's characters + the heroes with their chosen voices); chapter / side quest story texts get a "Read aloud" button (`_add_story()`); the voice tags are stripped from every notice and story text (`NarrationMarkup.plain()`); the narration stops when the notice or the detail popup closes. Narrative chapters were already narrated. **Act introduction popup (2026-10-19)**: `CampaignPlayer._announce_act()` shows the act's name and introduction in the notice dialog at the start of every act - after the campaign introduction in a new game (`_on_new_name_confirmed()`), at a fresh playtest, and after the result summary of the chapter that finished the previous act (`_apply_result()`); `_announce()` waits until the notice is closed so popups can follow each other; not shown when a save game is resumed. **Item pictures (2026-10-19)**: `import_item_data.py` now also exports the armor, crafting material, consumable and trinket pictures to `user://item_data/images/` (container path minus `assets/d3/`, lower case; run for real: 88 pictures); `ItemData.image_for()` / `material_image()`, `ArmorData.image()`, `WeaponData.part_icon()` and `RecipeData.card_image()` load them (null when missing). The inventory is a grid of tiles (`InventoryDialog._tile()`: picture, name, "+" badge, material count; a coloured placeholder without a picture) - checked in a real window with the real data. **Inventory dialog (2026-10-19)**: `InventoryDialog` (`scripts/InventoryDialog.gd`, modal like `LogDialog`, opened by the campaign player's "Inventory" button): gold in the header, tabs Weapons (weapon cards, runes, B/C parts, "+" = upgraded) / Armor / Consumables (empty - campaigns have no consumable state yet) / Recipes / Materials (all 17 with counts). The top bar only shows XP and gold now and the shop panels no longer list "Owned ...". **Pop-up places**: `CampaignPlace.closes_after_chapter` (editor: "Closes when this chapter is won") closes a place once that chapter is won, and `reopens_after_chapter` (editor: "Opens again when this chapter is won", 2026-10-19) opens it again - a shop that is gone during a mid-act fight keeps its stock and rotation (a closed shop does not rotate); place names are only labels, the id is unique, so two places may share a name too; changing a place's type in the editor deletes its authored offers and hand-listed recipes after a confirmation (`_change_place_kind()`), the type picker lists Market first (ids = the saved enum values) and a NEW place starts as a Market (the saved default stays Offers so older campaigns load unchanged); `CampaignState.is_place_open()` = unlocked and not closed (a closed recipe shop stops rotating). **A bought recipe is removed from every shop** at once (stock and announced arrivals, `_remove_from_shops()`); the emptied slot refills at the next rotation, and different shops may offer the same recipe. **Armor (2026-10-17)**: `ArmorData` (27 base armors from the export: name, class Heavy/Medium/Light read from the card text, rule text and "+" text, `Value` = price, XP/act). Armor effects are resolved at the table (no embark equipping, nothing automated); the app tracks ownership only: `CampaignState.owned_armors` (base ids), the "+" side in `upgraded_cards`, `Campaign.starting_armors` (an "Armor" section in the Starting equipment dialog), `CampaignOffer.armor` (an authored offer can give an armor, with the Upgraded (+) box). The 27 armor upgrades are recipes in `RecipeData` (made at the smithy); base armors have no recipe in the data, so each is a DIRECT entry `BUY_<armor id>` in the rotating stock (`recipe["direct"]`): buying it gives the card at once for its `Value`. Rumour hints use the class: "a shipment of light armor", "a light armor upgrade". Not built: potions/trinkets, shop prices for rune recipes (they only have upgrades), the "light armor" style hint (hints name the weapon type and card kind only), selling items.
25. **AI writing help (branch `feature/ai-support`, 2026-10-17, first version)** - OPTIONAL and off by default: the author's OWN Anthropic API key (`PlayerSettings.ai_enabled` / `ai_api_key` / `ai_model`, section `[ai]` of the player settings in the user folder, plain text like the GitHub token; never in a package, save or release). Set in the Options dialog (the "AI" tab of `VoiceSettingsDialog`, also from the main menu; **Options has three tabs since 2026-10-17: General (gameplay camera, update check), Voice (voice control + narration), AI**; each tab is a scrolling page built by `_tab()`): enable box, secret key field, model picker (Sonnet 5.5 default, Haiku 5.5, Opus 5.5), "Test the key". `AiClient` (`scripts/AiClient.gd`, a Node, the only code that talks to the provider - `ask(system, user, max_tokens, model, key) -> {ok, text, error, status, cancelled}`, POST `https://api.anthropic.com/v1/messages`, non-threaded `HTTPRequest`, one request at a time, `cancel()`, readable errors for 401/403/429/5xx/no connection/odd answers; `api_url` is the test seam). `AiAssist` (`scripts/AiAssist.gd`, a Node child of a `TextEdit`, added with `AiAssist.attach(edit, context_callable, characters)` right after `NarrationHighlight.apply()` - so far only in `NarrativeWindow._text_edit()` = the story, question, answer and reply boxes): an "AI" menu in the box corner, visible only when `AiClient.is_configured()`; actions Fix spelling and grammar / Improve / Shorter / More dramatic / Continue the story (appends) / "Do something else…" (free instruction); works on the selection or the whole box; the box is read-only while the answer is on its way (Cancel button). The prompt carries the context (campaign, chapter, current step), the character names and the house rules (keep `[Name]...[/Name]` tags and `(asides)`, reply with the text only). `AiPreviewDialog` shows original vs result (editable) with Apply / Try again / Discard - nothing is applied without Apply, which is ONE undo step (`begin/end_complex_operation`); `AiAssist.tag_problem()` warns when the answer changed the character tags, `clean_answer()` strips code fences / wrapping quotes. **Bug found by the user (2026-10-17): the AI button never appeared** - `AiAssist.attach()` runs before the text box is in the tree, so `_ready()` ran while the box was still setting up its children and `edit.add_child(_row)` was refused (a busy parent); the row is now added with `call_deferred` and anchored by hand, and a real-window test checks that each button sits inside its box. The earlier mock tests attached to a box that was already in the tree, which hid this. **Second bug found by the user: the suggestion dialog's buttons were off screen** - a wrapping `Label` (autowrap) with no minimum width counts every letter as a line in its first layout, so the dialog (an `AcceptDialog` that sizes itself to its content) came out 1100-2500 px tall; fixed with `custom_minimum_size.x` on the wrapping labels, small minimum heights for the text boxes (they grow when there is room) and `popup_centered_clamped(..., 0.9)`; measured on a fresh dialog in three window sizes (the buttons end at y 552 of 648). General rule: give every autowrap label a minimum width. Verified headlessly against a local mock server (success, 401, 429, junk, empty answer, cancel, busy, headers/body, selection/whole/append, one undo step, tag warning, hidden when off, Options and story window build); NOT tried with the real API or seen on screen. **Second provider (2026-10-17): Claude Code on this PC** (`PlayerSettings.ai_provider` = `"claude_code"`, `ai_claude_path` = an optional path override; Options has a provider picker): `AiClient._ask_cli()` runs `claude -p --tools "" --system-prompt-file ... --model haiku|sonnet|opus --output-format text --no-session-persistence --disable-slash-commands` through a generated `.bat`/`.sh` in `user://ai/work/` (prompts in via files and stdin redirect, answer out via a file, exit code in a file; run from that empty folder so no project settings or CLAUDE.md are read; no tools = text only; Cancel kills the process tree with `taskkill /T`; 180 s limit; temp files removed). Uses the author's own Claude sign-in - no key, nothing paid per request, counts towards their plan. **The author must install it themselves: `npm install -g @anthropic-ai/claude-code`, then `claude auth login` once** (documented in Options and the README). `AiClient.claude_executable()` only looks at the optional path setting and `claude` on the PATH - deliberately nothing else (the Claude desktop app's own copy is in a packaged-app folder invisible to normal programs and is not signed in; the `claude.exe` in `WindowsApps` is the desktop app, not Claude Code). `claude_status()` runs `claude auth status --json` (no tokens). Tested headlessly with stub programs (prompt through stdin incl. quotes/symbols, not-signed-in text, failure, args, busy, cancel, no temp files left); run for real by the user only as far as installing the CLI. Terms question not settled: running the user's own CLI on their own PC is fine for personal use; check Anthropic's terms before recommending it to others. Not built: the mission Show Message line (a LineEdit), "Suggest answers"/"Write the reply" actions, campaign/mission skeleton generation, a chat assistant that edits the mission, a local-model provider behind `ask()`.
26. **AI workspace: creative mode + design mode (designed with the user 2026-10-17, NOT built)** - builds on item 25. **Creative mode**: a `notes/` folder inside each campaign folder with plain markdown (bible, style, characters, locations, outline, glossary) and the MANUSCRIPT, one file per act with chapters as `##` headings (decided), written in a big plain-text editor in the game or any editor (Claude Code too); the AI is a writing partner here and never touches game data. Notes are private: never packaged. **Design mode** (a wizard): (1) the AI reads manuscript + notes and produces a PLAN, a todo list of acts, chapters (mission/narrative), links, characters+voices, variables, places/shops and mission briefs; stored as JSON, shown as an editable checklist (decided); (2) the author accepts/rejects/edits items; (3) the app builds the accepted items item by item from validated structured data (one undo step each; narrative steps prefilled from the text with `[Character]` tags); missions get a brief/checklist and objectives/variables, never map geometry. **Correlation**: every plan item and created object carries a link to its manuscript section plus a fingerprint, kept in a private sidecar file in `notes/` keyed by the existing chapter/step ids; changed manuscript -> linked chapter shows "manuscript changed since" with a diff and an update suggestion, edited chapter -> manuscript marked stale, never overwritten without confirmation. **Context**: the app assembles the context pack itself (style+bible, notes of the characters mentioned, neighbouring steps, size-limited, shown as "Context used" with per-file switches) so both providers work; Claude Code could later run read-only inside the workspace (agent mode). Order: (1) notes folder + manuscript editor + context builder, (2) plan generation + review list, (3) data-only builder (acts, chapters, narrative steps, characters, variables, links), (4) links and drift detection, (5) mission briefs.
	**Groundwork (branch `feature/ai-workspace`, 2026-10-18, no UI yet):** `CampaignNotes` (`scripts/CampaignNotes.gd`, static) = the `notes/` folder of a campaign (`user://campaigns/<folder>/notes/`): `ensure()` makes it with six template notes (style, bible, characters, locations, outline, glossary; never overwrites), `list_files()`, `read()`/`write()` (flat `.md` names only, 1 MB cap, refused for a release), `manuscript_file(act)` = `manuscript_act_NN.md`, `sections()` splits a text at `## ` headings with a layout-insensitive `fingerprint()` (the basis for drift detection). `notes/` is a sub-folder, so packages (top-level files only) and forks leave it out by themselves. `AiContext` (`scripts/AiContext.gd`, static) = the context pack builder: style guide + bible in whole, only the character/location/glossary sections whose title the focus text mentions, optional extra files, a character budget; returns the text plus a list of parts (label, size, included, reason) for a "Context used" display; a note that is still only its template counts as empty. Headless-checked (templates, validation, sections, fingerprints, context with mention filter / switched-off / budget); nothing calls them yet, no AI involved. `AiContext.build()` also takes `exclude_files`. **Manuscript window (2026-10-18):** `ManuscriptWindow` (`scripts/ManuscriptWindow.gd`), opened by the campaign editor's left-panel button "Writing workspace…" (hidden/saved when another campaign is opened; read-only for a release, which has no notes folder): full screen like `NarrativeWindow` (visible-rect size, borderless), left = the files (notes, then manuscripts) with "+ Manuscript for the next act" (next number; the act's chapter titles become the `##` headings) and "+ New note…", and the `##` sections of the open file (click = jump); right = a big wrapping `TextEdit` with the character colouring/spell check (`NarrationHighlight`) and `AiAssist` attached, a word count, "Saved/Unsaved" and a line "AI background from your notes: ..." (the `AiContext` parts for the text). Autosaves 1.5 s after typing stops, when another file is opened and when the window closes. The AI's context for the box is the campaign, the file and the `AiContext` pack (the open file left out). Headless-checked (open, new manuscript, typing -> saved on disk, sections, context line follows the characters note, AI attached, read-only writes nothing, the editor builds with the button) and run in a real 1280x720 window with a screenshot (layout fits, nothing off screen). Not done: a per-part switch for the context ("Context used"), deleting/renaming notes, the plan wizard. **Plan generation, step 2 (2026-10-18):** `CampaignPlan` (`scripts/CampaignPlan.gd`, static) = the plan as a plain Dictionary (acts > chapters {key, title, kind narrative|mission, summary, manuscript section + fingerprint, start/finale, links {to, outcome win|lose|any}, accepted, exists, built}, characters, variables) kept in `notes/plan.json` (private, `load_plan`/`save_plan`, refused for a release). **`parse_answer()` is the gate for everything the AI says**: finds the JSON in the text (fences/sentences around it are fine), checks and cleans every field, limits sizes (12 acts, 30 chapters per act, 60 characters/variables), drops what is unusable and reports it (`dropped`), makes links point only at chapters of the same act, guarantees one start and one finale per act, character names usable as `[Name]` tags, variable names snake_case with a default of the right type, links chapters to the manuscript `##` section by heading/title, and marks items the campaign already has (`exists`, not accepted by default). `PlanGenerator` (`scripts/PlanGenerator.gd`, a Node) builds the prompt (rules + JSON shape, the `AiContext` notes + outline, all manuscripts up to 60 000 characters, what the campaign already contains), asks through `AiClient` (300 s timeout, 8000 tokens) and returns the parsed plan with the manuscript fingerprints as `sources`; `client` can be replaced (tests). `PlanWindow` (`scripts/PlanWindow.gd`) = the review list, opened by the "Plan…" button of the writing workspace (which saves the manuscript first): Generate (confirms before replacing a plan; disabled without AI help / for a release; Cancel while waiting), then per act a name + intro, per chapter a tick box, Narrative/Mission picker, title, summary, next-chapter links and the manuscript section, characters and variables (type, default, purpose) with tick boxes, Accept all new / Reject all, counts; edits autosave to `plan.json`. The Build button is a disabled placeholder. Headless/stub-checked: parser on a good fenced answer and a junk one (dropped list, link/start/finale repair, existing items, variable coercion), save/reload identical, the generator with a stub client (prompt contains the notes, the manuscript and the existing chapters; template-only notes skipped; no manuscript = clear error), and the window in a real 1280x720 window with a screenshot. **Not run against a real AI.** Not done: a per-part context switch, partial regeneration (one act), drift detection, step 3 (building the accepted items). **Step 3, the builder (2026-10-18):** `PlanBuilder` (`scripts/PlanBuilder.gd`, static, no AI) turns the ACCEPTED, not-yet-built, not-existing items of a plan into campaign objects: characters (random voice, palette colour; a hero's name is skipped with a note), variables (typed, with the default), acts (an act of the plan goes into the campaign act with the same name, else the first act without chapters - a new campaign's empty act, which then takes the plan's name -, else a new act; its intro is filled only when empty) and chapters (`new_chapter_id()`, narrative or mission, finale flag, start chapter when the act has none, links resolved through the plan keys to chapters built now, built before or already in the campaign by title, pins laid out left to right by story depth: `PlanBuilder._layout()` = the longest way from the start along the links, retry loops (a lose link back) ignored, chapters of one layer spread over the height). **Narrative steps are made from the manuscript section** the chapter is linked to (`paginate()`: whole paragraphs joined to pages of about 500 characters, max 40, `[Name]` tags kept), else from the plan's summary as one draft page. **Mission chapters get no mission file and no brief in the story text** - the summary stays in the plan (the Problems list says 'has no mission'; briefs/objectives are step 5). The plan items get `built` = the new id, so building again makes no copies; the plan window shows them as 'built' with the box disabled and the counts only cover what is still undecided. `PlanWindow` has "Build accepted items" (disabled when nothing would be made, confirm dialog with the counts) and calls `on_changed` = the campaign editor's `_mark_dirty()` + `_refresh_all()` (ManuscriptWindow/PlanWindow got an `on_changed` callable): the campaign is changed in memory as ONE undo step and saved with the editor's Save; undo/redo swaps the campaign object, so the editor now hides the workspace window then (like the story window). Checked headlessly + in a real window (acts/chapters/links/steps/characters/variables, second build adds nothing, preview counts, editor dirty, undo returns to 0 chapters, screenshot of the 'built' list). Not done: step 4 (links between manuscript and chapters kept up to date: the plan already stores the section file/title/fingerprint and the built id), step 5 (mission briefs), building when the AI proposed a mission file/map.
	**Step 4, the sync check (2026-10-18):** `PlanSync` (`scripts/PlanSync.gd`, static, no AI) compares each BUILT chapter of the plan with the manuscript: the plan chapter remembers what the section and the chapter's story text looked like when they were last in step (`section_fp` + `synced_text`, `built_fp` + `built_text`; set by `PlanBuilder` at build time via `PlanSync.remember()`, kept in `plan.json`, fingerprints ignore layout). `check()` returns per chapter a state: in_sync / manuscript_changed / chapter_changed / both_changed / section_missing (heading deleted or renamed) / chapter_missing; a mission chapter only has its manuscript side tracked, and a chapter built before this step has no chapter baseline until marked reviewed once. **Nothing is ever changed by itself**: `SyncWindow` (opened by the writing workspace's "Sync" button, which shows "Sync (N)" in orange when N chapters are out of step; the sections list marks drifted sections with a dot) lists the chapters (out-of-step first) and for the selected one shows a word-level comparison against the last in-step state (`TextDiff`, LCS over words, red removed / green added, too-long texts fall back to the text itself) and the safe choices: **update the chapter from the manuscript** (only when the chapter has plain pages - no questions/answers/conditions, which would be lost; asks first, replaces the steps with the section's pages), **update the manuscript from the chapter** (asks first; `CampaignNotes.replace_section()` swaps the section body, heading kept), **mark as reviewed** (accept both as they are, new baseline), and **stop tracking / forget** (for a missing section/chapter; forgetting a deleted chapter clears its built id so it can be built again). When both sides changed only 'mark as reviewed' is offered. A chapter change goes through `on_changed` (the campaign editor's undo step + refresh), a manuscript change reloads the open file. Checked headlessly (each state, the update actions, edge cases of `replace_section`, diff output) and in a real window with a screenshot. Not done: re-linking a renamed section, a diff for steps with questions/answers, an AI suggestion for how to merge a change.
	**Step 5, mission briefs (2026-10-18):** a mission chapter of the plan gets a BRIEF (`MissionBrief`, `scripts/MissionBrief.gd`, static; kept in `chapter_plan["brief"]` so in `notes/plan.json`): goal, objectives (win / lose / optional), variables, monsters {name, count, notes}, map notes (words only, never geometry), key moments, `built_file`. The plan window shows a **Brief…** button ("Brief ✓" once there is one) on mission chapters, opening `BriefWindow` (`scripts/BriefWindow.gd`): editable fields, **Write the brief with AI** (`BriefGenerator`, one chapter at a time: prompt = notes pack, the act's chapter list, the chapter's summary and manuscript section, the campaign variables; answer only read through `MissionBrief.parse_answer()` which cleans every field, limits sizes, drops unusable parts and adds the goal as a win objective when the AI gave none; brief variables may not use the names reserved for the skeleton) and **Create the mission file** (`BriefBuilder`, no AI). That makes an EMPTY skeleton `MissionData` in the campaign folder (file named from the chapter title, never overwriting; `chapter.mission_file` set; refused for a narrative chapter, a release or a chapter that already has a mission): the win objectives as a chain (the last one the WIN leaf), each lose objective its own LOSE root, the optional ones on the first win objective, every objective waiting on its own bool variable (`objective_N_done`, `failure_N`, `optional_N_done`, default false - an objective without a condition would count as reached at once) and the brief's own variables declared; **no map**: the author opens it in the mission editor, draws the map and wires the variables (prop action / trigger). Creating it is one campaign change (`on_changed`: undo step + refresh). Checked headlessly: the parser (junk, empty, dropped parts, goal-only), the generator with a stub (prompt contents), plan save/reload keeps the brief, the skeleton mission loaded back and played through the real `MissionRuntime` (nothing reached until the variables are set, objective chain advances, the last win ends the mission with WIN), and the window in a real run with a screenshot. Not run against a real AI; the Creator opening a skeleton mission was not tried. **Combining chapters (2026-10-18):** in the plan window every not-yet-built chapter has a "combine" tick; "Combine selected (N)" (needs 2+ chapters of ONE act - ticking in another act starts a new selection) asks for a title and calls `CampaignPlan.combine(act, keys, title)`: the chapters become ONE (the first one's key and place are kept, kind = mission if any was, summaries joined, start/finale flags or-ed, `MissionBrief.merge()` for the briefs - goals/map notes after each other, objectives/monsters/key moments appended with repeats dropped, variables united), links inside the group vanish, outgoing links are kept (deduplicated) and links from other chapters to any of them are pointed at the combined chapter; built or already-existing chapters cannot be combined. The manuscript link becomes several sections: `extra_sections` [{file, title}] next to `section_file`/`section_title`, `CampaignPlan.section_refs()` / `section_text()` give them in order and are what `PlanBuilder` (narrative pages), `BriefGenerator` and `PlanSync` (one fingerprint over the joined text; any missing section = section_missing; a chapter that comes from several sections cannot be written back into the manuscript, `entry["single_section"]`; drift markers mark every section) use. The brief limits were raised (24 objectives, 40 variables/monsters/moments) because a combined brief is bigger than one chapter's. The intro/outro of a big combined mission are simply the neighbouring narrative chapters (the Army of the Damned act 5 = intro narrative, one combined mission, outro narrative). Checked headlessly on that act (5 chapters -> 1: links, merged brief, 6-step win chain in the skeleton mission after a save/reload, no Problems) and a narrative combination with the sync check; screenshot of the tick boxes and the button. Not done: un-combining, picking which texts to keep, combining across acts.
	**Campaign playtest (2026-10-18):** File > "Playtest from the start" (Ctrl/Cmd+Enter) / "Continue playtest" in the campaign editor saves the campaign if needed and opens `CampaignPlayer` on the throwaway save game "Playtest" (`GameState.campaign_playtest`/`campaign_playtest_fresh`; fresh deletes the old Playtest save, continue opens it or starts one; no name dialog, no intro, no hero-voice question). `GameState.campaign_from_editor` stays true (also across a mission played from the campaign) until the player's "Back to editor" (`campaign_editor_folder`, the editor reopens that campaign in `_ready()`) or "Main menu". **Playtest tools exist only in playtest mode** (`CampaignPlayer._in_playtest()` = a draft opened from the campaign editor, `GameState.campaign_from_editor`; a draft played from the main menu is played normally, 2026-10-20): (the "Auto-win missions" switch that used to sit in a top bar was removed 2026-10-20 - the Count as won / lost buttons do the same per chapter) every chapter/side quest panel starts with "Playtest: Count as won / Count as lost" - both go through `_apply_result()`, i.e. the normal rules (rewards, win/lose effects, links incl. the lose branch, act end). A win also sets the yes/no campaign variables the chapter takes over from its mission (`mission_outputs` to a BOOL campaign variable become true) because the mission that would set them was not played. Checked headlessly (start, cheat win/lose incl. the lose branch, variables, continue vs fresh, editor reopening, menu items) and in a window with a screenshot. Not done: setting arbitrary campaign variables by hand, jumping to any chapter, the mission editor's debug tools inside a campaign mission.
	**Combining BUILT chapters (2026-10-18):** the combine tick is also available on chapters already built into the campaign (built and unbuilt ones cannot be mixed in one combination). `CampaignCombine` (`scripts/CampaignCombine.gd`, static) does it in the campaign, `CampaignPlan.combine(..., allow_built = true)` makes the plan follow (the first chapter keeps its built id, its baselines are taken again with `PlanSync.remember()`, `brief.built_file` = the new mission file; the old plan is kept first via `backup_plan()` so 'Previous plan' undoes the plan side). The chapters of one act become the first of them in the act: narrative steps follow each other with NEW step ids (`goto_step_id` answers re-pointed), story_before/after joined, rewards summed (xp, gold, materials), win/lose effects and mission variable mappings taken along, finale/wait_for_all/exclusive flags or-ed, outgoing links kept and deduplicated, links from other chapters to any of them (and the act's `start_chapter_id`, places' `unlocked_by_chapter`/`closes_after_chapter`, side quests' `chapter_ids`) pointed at the combined chapter. Mission rules (`CampaignCombine.problem()`): narrative only with narrative, missions only with missions; a mission with a drawn map or events (`has_content()`: floor/underlay/props/spawns/triggers) cannot be merged, so with SEVERAL mission files they must all still be empty skeletons - they are replaced by ONE new skeleton made from the merged brief and the old files are MOVED to `<campaign folder>/_combined/` (not deleted); with exactly one mission file that one is kept. Nothing changes when a check fails. The campaign editor's undo (one step via `on_changed`) restores the chapters but not the moved mission files (move them back from `_combined` by hand). Checked on a scratch copy of the Army of the Damned campaign: a map blocks it, then 5 built chapters -> 1 (links, merged skeleton with 17 variables, 5 files moved, no Problems, act 5 plays through the campaign rules, plan in step) and a narrative combination with a re-pointed goto. Existing saves (playtests) that contain a removed chapter id keep the stale id.
	**Plan safety net (2026-10-18, after a real loss):** pressing Generate on a campaign whose chapters were all built made the AI answer with NO acts (everything exists), which replaced the whole plan with a tiny one (4 characters + 1 variable) - the plan, its built ids, sync baselines and briefs were gone. Now: (1) an answer with no acts while the current plan has acts does NOT replace it - `CampaignPlan.add_missing_items()` only adds the new characters/variables and a note says so; (2) every real replacement first keeps the old plan as `notes/plan.previous.json` (`CampaignPlan.backup_plan()`), and the plan window's **Previous plan** button swaps the two (`swap_with_backup()`, press again to go forward). The confirm text says the old plan is kept. Checked with a stub client (no-acts answer keeps the plan and adds new items, a new plan keeps a backup, previous/forward swap). The lost plan of the Army of the Damned campaign was rebuilt from the original data (matched to the chapters by title, baselines taken from the current state).
	Not done: showing the brief inside the mission editor (it lives in the plan window only), several briefs at once, monsters turned into spawn effects, objectives with conditions other than the placeholder variable.
27. **Dictation in the story text boxes (2026-10-20, branch `feature/dictation`)** - a "Dictate" button in the corner of the story / question / answer / reply boxes of `NarrativeWindow` and the big manuscript box of `ManuscriptWindow` (`SpeechDictation.attach(edit, characters)` next to `AiAssist.attach()`): click, speak, click again - the words are typed in at the caret (over a selection) as ONE undo step, with a space added when needed. It uses the Player's voice setup (Options > Voice: the Whisper engine + a model; the button only shows when that is installed, `DictationEngine.is_available()`, a cheap check remembered for 5 s). `DictationEngine` (`scripts/DictationEngine.gd`, ONE shared Node under the tree root, `DictationEngine.instance()`) owns the microphone (the same muted "Record" bus the Player uses, the mic only runs while recording) and the Whisper node; a recording is transcribed ONCE on a worker thread when you stop (max 180 s, min 0.4 s, a recording that never got louder than `LOUD_PEAK` is refused because Whisper invents text from silence); the box's characters go in as a sentence-style initial prompt so names are spelled right. `TextBoxCorner.row(edit)` is the new shared top-right row of helper buttons (the AI menu now uses it too, and hides its own button instead of the row). `VoiceListener.model_path()/load_model()/strip_noise_markers()` became static for the reuse. Verified headlessly with the REAL Whisper model: speech made by Piper, fed in as the recording, came out as the right sentence inserted after the existing text in 0.26 s, undo removed it in one step, silence was refused, the three corner controls (status, Dictate, AI) sit side by side inside the box. **Not tried with a real microphone** (headless has none: the recording itself, the "● Stop" state, microphone permission on macOS and the Windows mic level). Not done: dictation in single-line fields (the mission Show Message line, titles), a spoken "Describe the mission" wizard, hands-free dictation.
28. **Map plan validator + 3D build rules (experiment, branch `experiment/ai-map-generation`, 2026-10-21, no AI yet)** - groundwork for an AI that designs maps: a plain-data MAP PLAN is checked before anything is built. `BuildRules` (`scripts/BuildRules.gd`, static) = the HARD-CODED fit rules, given by the user and checked against the mesh heights (one height unit is about 3.6 mesh units: stair 3.4, mini 4.6, medium 8.0, tall 13.8, gate 9.95): the map is a 3D grid, floors are flat and "at height h" (0 = ground); **supports** (rises are RELATIVE to the floor the supporting piece stands on): mini pillar 1, medium 1 or 2, tall 1/2/3, stair only its high 2x1 end (the row farthest from the origin; verified against the stair mesh's top surface) 1, archway top 3 (the gate and the fence are not supports, 2026-10-22); **ceilings**: archway top only (base + 3; the gate is not a ceiling, 2026-10-22); **figures** 2 units tall, the Centurion 6 and 2x2 squares, never under a bridge/floor/gateway; **climbing**: small ladder +1, big ladder +1 or +2 (the upper floor must touch the ladder's square, any side); **passability**: most pieces are SOLID (no standing, no walking through); passable = stairs and the tokens (exploration/interact/umbra); gates and fences are solid but remove themselves when interacted with and barricades get destroyed (`BuildRules.REMOVABLE`, drawn as `x`): they only block placing a figure - NO walking check takes solid pieces into account (a room walled off for good would be pointless); the archway is 1x4 - its two end squares solid, the two middle squares the passage. **vision** (2026-10-21, user-confirmed): `PIECE_HEIGHTS` = every piece's height above its floor in height units (measured: mesh height / 3.6); a piece blocks sight when it is TALLER than a standing figure (2 units): tree 3.96, tall pillar 3.83, archway 3.83 (only its two end posts), gate 2.76, medium pillar 2.22; NOT: fence 1.96 (see-through by design), well 1.83, mini 1.28, stairs, furniture, tokens, and ladders (open frames, `SEE_THROUGH`); a floor above blocks sight from below. `BuildRules.blocks_sight()/sight_offsets()`, per-piece `sight_cells` in the validator result and `MapPlanValidator.sight_blockers(result)` (fine cell (x, base height, z) -> top height) are plain data for a 3D sight check - **the Player's `LineOfSightMode` does NOT use them yet** (it still only shows walking routes) and `FootprintRegistry`'s own `blocks_los` flags (tree/tall/medium/mini true, the rest false) disagree (mini should not block; gate and archway posts should) - not changed. **`SightLine`** (`scripts/SightLine.gd`, static, plain data - the Player's tool can use the same code): the author's rule is CORNER TO CORNER - squares see each other if a line can be drawn between ANY corner of one and ANY corner of the other (16 pairs, `can_see(context, from_square, from_height, to_square, to_height)`, `visible_from()`, `render()`; `prepare(result)` builds the context from a validator result). The line runs at figure height (2) above each figure's floor and is stopped by (a) a blocking piece whose top is above the line at that point, walked cell by cell on the fine grid (a line grazing a piece's edge passes, but a line between two touching blockers does not), (b) a FLOOR: opaque, no limit up or down, but never through one - closed tiles, so edges count - a figure directly under/over a floor is not visible. Consequences the author confirmed: a medium pillar blocks figures on its own floor, not from 1 up; a tall one blocks from the ground and 1 up but not from a floor at height 2; the archway blocks on the outside (end posts), its middle two squares are open; the fence is see-through. Tested against a wall of trees / mini / medium / tall / fences / gates, a wall with a gap, an archway, platforms at height 1-2, and bridges (under, over, beside, far away). **The Player's line-of-sight tool now uses it (2026-10-21, `LineOfSightMode` rewritten, not seen in a running Player)**: a click on a floor square on ANY level (the ray is tried against every level's plane, the nearest hit wins) marks a figure standing there; every square it can SEE gets the number it had before - the route length in steps, i.e. the range (stairs and ladders count as one step up, holes are walked around, solid pieces are not in the way) - and squares WITHOUT line of sight get NO number. `MissionSight` (`scripts/MissionSight.gd`, static, no scene nodes) builds the data from a loaded `MissionData`: a placed piece's LEVEL (`origin_cell.y`) is its height (a level is 3.6 mesh units = one height unit - to be confirmed in the editor), only revealed pieces (`is_effectively_visible`, and not `LayeredMap.held_back`) count, `build()` -> {sight (SightLine context), squares, links (stair high end / ladder steps)}, `routes(data, start)` = the BFS. Squares are 0-based game units there; the layered map's own tile squares count from 1, so the tool converts (+1) only for label placement. `BuildRules.sight_cells_from_footprint()` / `stair_high_end()` give the sight blockers and a stair's high end for an already-placed piece (the stair's origin is its low point). Verified: for four plans (tree wall with a gap, archway/gate/mini/tall, a bridge, stair + platform) turned into a real `MissionData`, the mission-based sight answers equal the plan-based ones for every pair of squares (0 mismatches); routes up a stair (4-6 steps) and a ladder (2-5), hidden groups and held-back pieces blocking nothing. `describe()` gives all of it as text for an AI prompt. `MapPlanValidator` (`scripts/MapPlanValidator.gd`, static) `validate(plan)` -> {ok, errors, warnings, pieces (normalised, with fine cells / support cells / solid cells), starts, spawns, usage, bounds, heights}; plan = `{pieces: [{mesh, x, z, rotation, height, name}], player_start: [{x, z, height}], spawns: [{x, z, height, creature: figure|centaur}]}`; x/z are the Creator's game units (near corner of the covered cells, whole numbers except pillars on halves), `height` = the walking surface of a floor, or the floor a prop stands on (a plan with the old `level` key is refused). Checks: unknown mesh, positions, rotation, no two floors/hazards in the same cell at the same height (a floor ABOVE another = a bridge is fine), props fully on floor at their height, a floor above ground needs a support reaching exactly its height under at least one square (the support must itself stand on floor), room for every start/spawn (floor there, not inside a solid piece, headroom 2 or 6), the walkable floor in one group (solid pieces ignored; a part nobody can reach is a design flaw = an ERROR) - heights connect only through stairs (high end touches/holds the upper floor) and ladders, box counts (`ComponentInventory`), duplicate names; a prop entirely inside another (gate in an archway) is not an overlap. `format_issues()` = lines for a person or to hand back to an AI, `render_ascii(result, height)` / `render_stack(result)` = text pictures per height ('.' floor, '#' solid, 'x' gate/fence/barricade (solid but removable), 'g' archway passage, 'o' stairs/tokens, 'S' start, 'M' spawn, 'C' Centurion). Tested headlessly (supports at each height incl. wrong ones, stacked floors, stair + platform, ladders, headroom, Centurion cases, every piece solid/passable, archway posts vs passage, solid pieces cutting the floor); nothing uses it yet. **Assumptions to confirm**: one support is enough to hold a floor (no minimum count); ladders count as solid; a `bridge` prop mesh exists in the library (2x6 squares, 1 unit high) but has no footprint entry - not modelled; `FootprintRegistry`'s own `walkable` flags (used by the game's pathing) still say most props are walkable and are NOT changed by this. Not built: turning a validated plan into a mission, mapping height units to the editor's levels, the piece catalog with descriptions, any AI.
	**Validator on real missions, start squares, win condition and the Problems button (2026-10-21):** `MapPlanValidator.validate_mission(mission)` checks a loaded `MissionData` with the same shared core (`_run_checks(pieces, creatures, heroes, result)`) as plans (`validate`): pieces = floor/underlay placements and props (height = `origin_cell.y`), creatures = `player_spawn_cells` (starts) and every `MonsterSpawn` tile; each piece in the result has `node_id`, `fine_origin`, `layer`. New rules for both: **start squares are required** (`no_start`, and `too_few_starts` when fewer than the most heroes that may play - `mission.max_players`, a plan's optional `max_players`, default 6), and for missions a **win condition is required** (`_check_objectives`: `no_win_condition` when there are no objectives or no branch ends in a WIN leaf (optional objectives don't count), `win_at_once` warning when a win has no conditions on the way, `undeclared_variable` error for an objective condition on a variable that is not declared). Run for real over the six DemoMission2 copies in the campaign folders (3-4 ms each): 4 errors + 3 warnings, all genuine - three `mini` pillars at x -24..-23 and an archway whose two end posts stand over cells with no floor (floor starts at x -20), and monster-spawn tiles sharing squares with player starts. **Mission editor: a Problems button** at the right of `CreatorToolbar` (`⚠ Problems (N)`, red when there are errors, amber for only warnings, green "No problems") opening an `AcceptDialog` list (errors then warnings, wrapping labels) with a **Show** button per piece-related issue: selects the piece in the outline (`CreatorOutline.select_id()`, switching to the Outline tab) and moves the camera to it (`CreatorController.jump_to_cell`). Re-checked 0.6 s after `mission_objects_changed` and by a 2 s watch timer on a cheap signature (piece counts, start squares, spawns, `max_players`, objectives, variables) because some edits fire no signal. `CreatorToolbar` got an `@export creator_outline`. Verified in a headless run of `MissionMap.tscn` (empty map = 2 problems, DemoMission2 = 7, Show selected the piece); not seen on screen. Messages print whole numbers without `.0` (`_num`). **Decided (user, 2026-10-21, corrected 2026-10-22): pillars, stairs, archways and fences need no floor under them** - `BuildRules.STANDS_ON_GROUND` (mini/medium/tall, stair, archway, fence; NOT the gate) may stand on bare ground at height 0 (the validator counts them as standing, so they still hold floors up); above height 0 they still need a floor at their own height. DemoMission2 is now 0 errors, 3 warnings. **Mesh library is a BINARY `.res` (2026-10-21):** `descent-meshes.res` replaced `descent-meshes.tres` (a 69 MB text file that took ~5.6 s to parse every time the Creator or Player opened; the binary copy is 43 MB and loads in ~30 ms; checked identical: 67 items, names, meshes, bounds, shapes, transforms, materials). It is a `MeshLibrary` like before: edit it in the Godot editor / re-run Convert to MeshLibrary with "Merge with existing" into `res://descent-meshes.res` after changing `floors.tscn` etc. The old text file is gone from the repo (git history has it). Exported builds convert text resources to binary anyway, so the slowness was an editor/dev-run cost. **Sight strictness experiment (branch `experiment/los-strictness`, 2026-10-21):** `SightLine.mode` (`Mode.CORNER_TO_CORNER` = the Descent 2 rule above, `CENTER_TO_CORNER` = middle of the viewer's square to any corner of the target, `CENTER_TO_CENTER` = one line) - the Player's line-of-sight tool cycles it with **L** and redraws the last click (the start square's label names the active rule). Default is still corner to corner; compile-checked and counted on a synthetic floor (14 / 13 / 12 visible squares), not seen in the Player. **Sight rule is now an Options setting (2026-10-21):** `PlayerSettings.sight_rule` (General tab, default 1 = centre to corner; 0 corner to corner, 2 centre to centre); `LineOfSightMode` sets `SightLine.mode` from it on every click (the L-key experiment is gone). **Range numbers ignore height:** `MissionSight.routes()` is a BFS over columns with 8 neighbours (diagonals cost 1: every square touching the start is 1, a circle expanding) (holes walked around, stairs/ladders not needed); every level of a column gets the column's number (another level in the viewer's own column = 1). Earlier the BFS counted stair/ladder links as steps, which made climbing add to the range (a bug). **LOS blockers (2026-10-21):** `LosBlocker` (`scripts/LosBlocker.gd`, an `OutlineNode` entity like `MonsterSpawn`, `MissionData.los_blockers`) = virtual walls that block LINE OF SIGHT ONLY: `cells` are tile squares (1-based, y ignored), each an infinitely high wall on every level, even over open space - drawn only where shots across open space must not happen. **Bound to a stage**: a blocker put in a `MissionGroup` is only in force (`MissionData.is_effectively_visible()`) once that stage is revealed - it neither blocks sight nor shows its outline before, so it does not give the level design away. **Blockers may overlap**: the same square can belong to several (a wall seen from two sides, each side in its own stage, revealed in any order) - every visible one counts, hidden ones are ignored, so the order stages appear in does not matter. Creator: the Palette's Misc tab has a **LOS Blocker** dropdown + **New blocker** (like Monster Spawn; choosing one engages `CreatorController.los_blocker_paint_mode`, which shares the spawn tools' hover ghost, is mutually exclusive with the other tools, toggles the clicked square in the active blocker, one undo step per click; a new blocker lands in the current working group); blockers appear in the outline tree (`SelectionType.LOS_BLOCKER`; selecting one makes it active and highlights its squares; context menu Move to… and Delete LOS Blocker; deleting a group promotes its blockers; the properties panel lists the squares with × buttons and has the usual name/visible fields). The Creator draws ALL blockers as a violet fill (`LayeredMap.refresh_blocker_overlay()`, the active one more opaque). `MissionSight.build()` adds the squares of every blocker in force to the sight blockers as a (-1000, 1000) height span, so the Player's line-of-sight tool respects them; walking, placing and range numbers ignore them. The Player draws the outer edge of the squares in force as a hand-drawn CHARCOAL line (`LayeredMap.refresh_blocker_lines()`: near-black ribbons lying on the floor, wobbly path, uneven thickness and opacity, a thinner grainy second pass and a very faint pale dust smudge underneath so it still reads on a dark floor; straight runs are merged into one stroke, adjacent/overlapping squares into one outline; all randomness comes from a hash of the wall's position so it never shimmers; tuned by the `CHARCOAL_*` / `BLOCKER_*_COLOR` constants; refreshed by `apply_mission()` and `repaint_visible_entries()`, i.e. when a stage is revealed; looked at in a real-window render over the placeholder floor, not yet over the official floor textures). Headless-checked (overlapping blockers with one in a hidden stage, reveal, lines, tool, outline item); not seen on screen. Not done: switching a blocker on/off by an effect other than a stage reveal, the plan validator knowing about blockers, outline text shown for held-back stage pieces (lines appear at the first repaint of a reveal, not page by page).
29. **Stage generation from a description (branch `experiment/stage-generation`, 2026-10-22, first small step)** - the mission editor's toolbar has a **Generate stage...** button (`StageDialog`, `scripts/StageDialog.gd`): describe ONE area in words ("a crossroad, on each end a staircase with a door"), optionally tick "the heroes start here", press Generate. `StageGenerator` (`scripts/StageGenerator.gd`, a Node like `BriefGenerator`, uses `AiClient`) sends a system prompt made of the rules (`BuildRules.describe()`) and a piece catalog (`MapPieceCatalog.describe(used)`: every free floor tile face as a picture of its squares, taken from the validator itself, the other pieces with size and role, which way the stair climbs per rotation; copies already used elsewhere in the mission are left out) and gets a MAP PLAN back (`MapPlanValidator` format). **Every answer is validated** (`MapPlanValidator.validate(plan, options)`; new `options`: `require_start` = false for a stage without heroes, `used` = copies the rest of the mission already uses); on errors the AI gets its own plan back with the exact problems and the picture of what it built, up to 4 attempts (`MAX_ATTEMPTS`); the best attempt is shown even when errors remain, but Build only works on an error-free plan. The dialog shows the picture (`render_stack`) and the issues. **Build** (`StageBuilder.build()`, one undo step) creates a `MissionGroup` (the stage) and paints the pieces through the real GridMaps + `rebuild_floor_tiles/underlay` + `sync_prop_cell` (so occupancy, ids, orientation come from the editor's own code), puts the new floor/hazard/prop nodes in the group, uses the plan's names as reference names and, when ticked, adds the start squares to `player_spawn_cells`; the stage's top-left corner goes to the typed x/z (default `StageBuilder.free_spot()` = just right of the existing map). A new validator check `shared_anchor`: the board grid holds ONE piece per anchor cell and layer, and a piece's anchor is a corner of the area it covers, so a gate and a stair that touch side by side can share an anchor in some rotations - the editor (and the Creator itself) silently keeps only one; the validator now reports it ("move one of them one square away, turn one") so neither the AI nor the builder runs into it. Headless-checked with a stub AI (non-JSON answer, an invalid plan, then a good crossroad = 3 attempts; the repair prompt carries issues + picture), the build (group membership, names, round trip: `validate_mission` of the built mission gives the same cells and the same picture as the plan), start squares (right coordinates) and the dialog inside the real `MissionMap` (generate, build, undo removes everything). **Not tried against a real AI.** Not built: monster spawns, effects/conditions ("this door reveals that stage"), linking a stage to a campaign chapter/brief, moving a whole group, a solver that picks real tiles for a drawn outline (the fallback if the AI tiles badly). **Moving and turning a stage (2026-10-22)**: `StageTransform` (`scripts/StageTransform.gd`, static) moves or turns a SELECTION as one rigid body - a group (subgroups included), several things, or one piece. `plan()` works out the new cells (and refuses when something would land on a piece that is not selected), `apply()` repaints through the GridMaps, keeps ids/groups (floor tiles by pointing `origin_cell` at the new cell before the rebuild's own carry-over), redoes prop occupancy, and also moves the tiles of monster spawns and LOS blockers inside the selection and - for a whole stage - the hero start squares lying on its floor. A turn is a quarter turn (the same direction as R on one piece) around the middle of the selection rounded to a tile-square corner, so the tile grid stays aligned; repeated turns can shift the stage a tile (the pivot is recomputed). `CreatorController`: `selected_ids` (set by `CreatorOutline` for the whole outline selection), `move_selection(step)` / `turn_selection()` (one undo step each, repeats meld), `_arrow_step()` (arrow up = away from the camera, snapped to a board axis) and `_input()`: the ARROW KEYS move the selection while the pointer is over the 3D view and no text box has the focus (with the pointer over the outline or a panel the arrows keep their normal job there, e.g. walking the tree); `R` outside Draw mode turns one selected piece in place as before, and any other selection (a stage, several things) as a body. A selected stage is outlined (`StageTransform.outline_cells()`) and its properties panel says so. Headless-checked: moving keeps the validator's picture identical, turning equals the picture rotated, four turns return to the start, starts/spawn/blocker travel with the stage, occupancy stays consistent, an arrow key through the real editor scene moves the stage along the camera's right and undo restores it. Not seen on screen.
22. **Cap loot by its real gold worth** (partly done: the Salvager Haft multiplier skips the essences): the remaining part is a real upper bound on what a monster's loot / a mission may be worth in gold - materials are not equal (essences Anemos/Aquos/Ignos/Terros 25, Fortunos/Lumos/Mortos/Toxos/Umbros/Vigos 30 gold in the game data vs 5 for Bone/Cloth/Curios/Herbs/Leather/Metal/Minerals). Needs a value per material (`LootMaterials`, from `item_data` `Value`) and a cap rule, to decide with the drop rules (open item 21).
30. **TODO (maybe a non-issue, to check): campaign text that equals an app text may get translated by the UI language.** Godot's auto-translate looks up every Label / Button text as a msgid, so a campaign-authored text that is EXACTLY one of the app's own texts (a chapter called "Gold", "Campaign", "Weapons"...) would show in the UI language instead of the campaign's language; `LogDialog` also calls `tr(entry["title"])` on log titles, which can contain campaign text. Not seen in practice. Possible fix: set `auto_translate_mode = DISABLED` on the labels that show campaign / mission text and drop the `tr()` around authored titles. The campaign language itself (picked on the setup page, like dubbed vs subtitled) never touches the UI language - only `LText`'s reading order.
