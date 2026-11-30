class_name TilePlacement
extends OutlineNode

## Unlike TileEntry (the flattened, per-cell logical result), this records
## the actual paint action: which mesh, at which origin cell, at what
## orientation. Needed to repaint FloorGridMap when loading a saved mission
## - TileEntry alone doesn't carry enough info to know WHICH origin cell to
## paint at, since multiple covered cells share one entry.
##
## id/parent_id/reference_name/visible come from OutlineNode - see that
## script's own comments. Both FLOOR and UNDERLAY placements appear in the
## outline tree (requested 2026-09-10). A WALL layer/GridMap existed
## earlier but was removed 2026-09-11 - the game has no wall concept, it
## was never used in real missions.

enum Layer { FLOOR, UNDERLAY }

@export var layer: Layer = Layer.FLOOR
@export var origin_cell: Vector3i = Vector3i.ZERO
@export var mesh_item_name: String = ""
@export var orientation: int = 0
## Floor tiles only (a lift): may lie on top of another floor tile, or on a platform / the vault's wall tops, at its level - it is then drawn
## one tile thickness higher (LayeredMap._update_raised()). Where nothing lies under it (held by a pillar) it is drawn like any floor tile.
@export var stacked: bool = false


static var _bases: Array[Basis] = []  ## GridMap orientation index -> basis


## The absolute fine cells the tile covers. Unlike MissionData.floor_occupied_cells (one owner per cell) this is also complete for a tile with
## a stacked tile on top of it.
func cells() -> Array[Vector3i]:
	if _bases.is_empty():
		var grid := GridMap.new()  # the orientation table is only exposed on an instance
		for index in 24:
			_bases.append(grid.get_basis_with_orthogonal_index(index))
		grid.free()
	var found: Array[Vector3i] = []
	for offset in FootprintRegistry.rotate_footprint(FootprintRegistry.get_footprint(mesh_item_name), _bases[clampi(orientation, 0, 23)]):
		found.append(origin_cell + offset)
	return found
