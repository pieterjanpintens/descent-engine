class_name WallPieces
extends RefCounted

## A pillar can also stand IN a square as a piece of wall: the same physical piece (it shares the pillar's copies, ComponentInventory) as a plain
## 1x1 prop that blocks movement, and sight unless it is the smallest (BuildRules.SIGHT_BLOCKING). It holds no floor up (that is the pillar's
## job, on the corner between four squares). The items are not stored in a mesh library: add_to() makes them from the pillar's own mesh when a
## library is put to use, so both the shipped library and the one with the game's models have them. Never instantiated.

## Item name -> the pillar it is made of.
const PILLAR_OF := {"tall-wall": "tall", "medium-wall": "medium", "mini-wall": "mini"}


static func is_wall(mesh_name: String) -> bool:
	return PILLAR_OF.has(mesh_name)


## Adds the wall items to `library` (those it does not have yet). The pillar's mesh covers the squares of ITS footprint; the copy is shifted
## to cover the wall's one.
static func add_to(library: MeshLibrary, cell_size: Vector3) -> void:
	if library == null:
		return
	for wall: String in PILLAR_OF:
		var pillar: String = PILLAR_OF[wall]
		var source := library.find_item_by_name(pillar)
		if source == -1 or library.find_item_by_name(wall) != -1:
			continue
		var id := 0
		for used in library.get_item_list():
			if not LayeredMap.is_raised_item(used):
				id = maxi(id, used + 1)
		var squares := FootprintRegistry.get_tile_square_footprint(wall)[0] - FootprintRegistry.get_tile_square_footprint(pillar)[0]
		var shift := Vector3(squares) * cell_size * FootprintRegistry.CELLS_PER_TILE
		library.create_item(id)
		library.set_item_name(id, wall)
		library.set_item_mesh(id, _shifted(library.get_item_mesh(source), shift))
		library.set_item_mesh_transform(id, library.get_item_mesh_transform(source))
		library.set_item_mesh_cast_shadow(id, library.get_item_mesh_cast_shadow(source))
		var shapes := library.get_item_shapes(source)  # [shape, transform, shape, transform...]
		for index in range(1, shapes.size(), 2):
			shapes[index] = Transform3D(Basis.IDENTITY, shift) * (shapes[index] as Transform3D)
		library.set_item_shapes(id, shapes)
		library.set_item_preview(id, library.get_item_preview(source))


static func _shifted(mesh: Mesh, shift: Vector3) -> Mesh:
	var result := ArrayMesh.new()
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for index in vertices.size():
			vertices[index] += shift
		arrays[Mesh.ARRAY_VERTEX] = vertices
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(surface, mesh.surface_get_material(surface))
	return result
