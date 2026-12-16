extends Node

## Autoload singleton. Add as "FootprintRegistry" in
## Project Settings > Autoload (script path: res://autoload/FootprintRegistry.gd).
##
## Maps a MeshLibrary item name to the exact set of cells it covers, relative
## to its GridMap origin cell. Footprints are NOT assumed to be rectangular -
## Descent's floor tiles and several props are irregular shapes (L-pieces,
## notched rectangles, crosses...), so a footprint is just a flat list of
## Vector3i offsets. The origin cell itself (Vector3i.ZERO) should always be
## included in the list.
##
## This same table is used across the floor, underlay, and prop layers
## - floor tiles are multi-cell items exactly like stairs/bookshelves/hazard
## planes, just painted into a different GridMap.

## >>> Add every mesh item name here with its unrotated cell layout (as if
## >>> painted at orientation 0). Anything not listed defaults to a single
## >>> cell at the origin, i.e. [Vector3i.ZERO].
##
## Example - an L-shaped 3-cell tile occupying its origin, one cell to the
## +X, and one cell to the +Z:
##   "tile_01a": [Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(0, 0, 1)],
const FOOTPRINTS: Dictionary = {
	# Tile 1 - 2x3 solid rectangle. Origin is the BOTTOM-RIGHT cell, so all
	# offsets are <= 0.
	"1a": [
		Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	"1b": [
		Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# Tile 2 - same shape as tile 1
	"2a": [
		Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	"2b": [
		Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# Tile 3 - notched rectangle, 3 rows x 4 cols. Origin is the marked cell:
	#   xx..   <- 3a
	#   xxxx
	#   xxxy   <- origin (row 3, col 4)
	"3a": [
		Vector3i(-3, 0, -2), Vector3i(-2, 0, -2),
		Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# 3b - the other face, same physical piece mirrored left/right:
	#   ..xx
	#   xxxx
	#   yxxx   <- origin (row 3, col 1)
	"3b": [
		Vector3i(2, 0, -2), Vector3i(3, 0, -2),
		Vector3i(0, 0, -1), Vector3i(1, 0, -1), Vector3i(2, 0, -1), Vector3i(3, 0, -1),
		Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(2, 0, 0), Vector3i(3, 0, 0),
	],
	# Tile 4 - stepped/L-shaped, 4 rows x 4 cols. Origin is the marked cell:
	#   xx..   <- 4a
	#   xx..
	#   xxxx
	#   yxxx   <- origin (row 4, col 1)
	"4a": [
		Vector3i(0, 0, -3), Vector3i(1, 0, -3),
		Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(0, 0, -1), Vector3i(1, 0, -1), Vector3i(2, 0, -1), Vector3i(3, 0, -1),
		Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(2, 0, 0), Vector3i(3, 0, 0),
	],
	# 4b - the other face, same physical piece mirrored left/right:
	#   ..xx
	#   ..xx
	#   xxxx
	#   xxxy   <- origin (row 4, col 4)
	"4b": [
		Vector3i(-1, 0, -3), Vector3i(0, 0, -3),
		Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# Tile 5 - same shape as tile 4
	"5a": [
		Vector3i(0, 0, -3), Vector3i(1, 0, -3),
		Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(0, 0, -1), Vector3i(1, 0, -1), Vector3i(2, 0, -1), Vector3i(3, 0, -1),
		Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(2, 0, 0), Vector3i(3, 0, 0),
	],
	"5b": [
		Vector3i(-1, 0, -3), Vector3i(0, 0, -3),
		Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# Tile 7 - plus/cross shape, 4 rows x 6 cols:
	#   ..xx..
	#   xxxxxx
	#   xxxxxy   <- origin is the marked cell (row 3, col 6, 1-indexed)
	#   ..xx..
	"7a": [
		Vector3i(-3, 0, -2), Vector3i(-2, 0, -2),
		Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-3, 0, 1), Vector3i(-2, 0, 1),
	],
	"7b": [
		Vector3i(-3, 0, -2), Vector3i(-2, 0, -2),
		Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-3, 0, 1), Vector3i(-2, 0, 1),
	],
	# Tile 18 - large irregular octagon-ish shape, 7 rows x 7 cols. Origin is
	# the marked cell:
	#   00xx000
	#   0xxxx00
	#   xxxxxx0
	#   xxxxxxx
	#   xxxxxxx
	#   xxxxxx0
	#   0xxxy00   <- 18a origin (row 7, col 5)
	"18a": [
		Vector3i(-2, 0, -6), Vector3i(-1, 0, -6),
		Vector3i(-3, 0, -5), Vector3i(-2, 0, -5), Vector3i(-1, 0, -5), Vector3i(0, 0, -5),
		Vector3i(-4, 0, -4), Vector3i(-3, 0, -4), Vector3i(-2, 0, -4), Vector3i(-1, 0, -4), Vector3i(0, 0, -4), Vector3i(1, 0, -4),
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3), Vector3i(2, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2), Vector3i(2, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# 18b - the other face:
	#   000xx00
	#   00xxxx0
	#   0xxxxxx
	#   xxxxxxx
	#   xxxxxxx
	#   0xxxxxx
	#   00xxxy0   <- origin (row 7, col 6)
	"18b": [
		Vector3i(-2, 0, -6), Vector3i(-1, 0, -6),
		Vector3i(-3, 0, -5), Vector3i(-2, 0, -5), Vector3i(-1, 0, -5), Vector3i(0, 0, -5),
		Vector3i(-4, 0, -4), Vector3i(-3, 0, -4), Vector3i(-2, 0, -4), Vector3i(-1, 0, -4), Vector3i(0, 0, -4), Vector3i(1, 0, -4),
		Vector3i(-5, 0, -3), Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3),
		Vector3i(-5, 0, -2), Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# Tiles 6/8/10/11/12/14/15/16/17/19/20 - derived from mesh geometry
	# (tools/footprint_extraction/extract_footprints.py), not hand-typed ASCII
	# art - see that script's docstring for how (calibrated/validated against
	# every tile above before trusting it on these). Comments below are that
	# same tool's ASCII-preview output, kept for the same "eyeball it" purpose
	# the hand-authored comments elsewhere serve.
	#
	# Tile 6 - notched rectangle, 4 rows x 4 cols. UNVERIFIED - the user
	# authored this mesh from memory on holiday, without the physical box or a
	# scan to check against, so double-check this shape against the real tile
	# before relying on it for a real mission:
	#   .xx.
	#   xxxx
	#   xxxx
	#   xxxy   <- 6a origin (row 4, col 4)
	"6a": [
		Vector3i(-2, 0, -3), Vector3i(-1, 0, -3),
		Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# 6b - the other face. UNVERIFIED, same caveat as 6a above:
	#   .xx.
	#   xxxx
	#   xxxx
	#   xxxx
	"6b": [
		Vector3i(1, 0, -3), Vector3i(2, 0, -3),
		Vector3i(0, 0, -2), Vector3i(1, 0, -2), Vector3i(2, 0, -2), Vector3i(3, 0, -2),
		Vector3i(0, 0, -1), Vector3i(1, 0, -1), Vector3i(2, 0, -1), Vector3i(3, 0, -1),
		Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(2, 0, 0), Vector3i(3, 0, 0),
	],
	# Tile 8 - small cross/T notch, 4 rows x 6 cols:
	#   ..xx..
	#   xxxxxx
	#   xxxxxy   <- 8a origin (row 3, col 6)
	#   ..xx..
	"8a": [
		Vector3i(-2, 0, -2), Vector3i(-1, 0, -2),
		Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-3, 0, 1), Vector3i(-2, 0, 1),
	],
	# 8b - the other face:
	#   .xx...
	#   xxxxxx
	#   xxxxxy   <- origin (row 3, col 6)
	#   ..xx..
	"8b": [
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2),
		Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-3, 0, 1), Vector3i(-2, 0, 1),
	],
	# Tile 9 - large irregular slanted shape, mirrored faces. Hand-authored
	# from ASCII art (not extracted - see the note by tile 21 above; 9's mesh
	# in floors.glb has the same interior-pivot problem, a 72-cell solid
	# rectangle):
	#   ....xx
	#   .xxxxx
	#   xxxxx.
	#   yxx...   <- 9a origin (row 4, col 1)
	"9a": [
		Vector3i(4, 0, -3), Vector3i(5, 0, -3),
		Vector3i(1, 0, -2), Vector3i(2, 0, -2), Vector3i(3, 0, -2), Vector3i(4, 0, -2), Vector3i(5, 0, -2),
		Vector3i(0, 0, -1), Vector3i(1, 0, -1), Vector3i(2, 0, -1), Vector3i(3, 0, -1), Vector3i(4, 0, -1),
		Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(2, 0, 0),
	],
	# 9b - the other face, mirrored:
	#   xx....
	#   xxxxx.
	#   .xxxxx
	#   ...xxy   <- origin (row 4, col 6)
	"9b": [
		Vector3i(-5, 0, -3), Vector3i(-4, 0, -3),
		Vector3i(-5, 0, -2), Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# Tile 10 - notched rectangle, 5 rows x 6 cols:
	#   xx..xx
	#   xxxxxx
	#   xxxxxx
	#   .xxxy.
	#   ..xx..   <- 10a origin (row 4, col 5)
	"10a": [
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-2, 0, 1), Vector3i(-1, 0, 1),
	],
	# 10b - the other face (identical shape to 10a):
	"10b": [
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-2, 0, 1), Vector3i(-1, 0, 1),
	],
	# Tile 11 - irregular slanted shape, 5 rows x 6 cols, mirrored faces:
	#   ..xx..
	#   .xxxx.
	#   .xxxxx
	#   xxxxxx
	#   xxxy..   <- 11a origin (row 5, col 4)
	"11a": [
		Vector3i(-1, 0, -4), Vector3i(0, 0, -4),
		Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3),
		Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2), Vector3i(2, 0, -2),
		Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1), Vector3i(2, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# 11b - the other face, mirrored:
	#   ..xx..
	#   .xxxx.
	#   xxxxx.
	#   xxxxxx
	#   .yxxxx   <- origin (row 5, col 2)
	"11b": [
		Vector3i(0, 0, -4), Vector3i(1, 0, -4),
		Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3), Vector3i(2, 0, -3),
		Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2), Vector3i(2, 0, -2),
		Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1), Vector3i(2, 0, -1), Vector3i(3, 0, -1),
		Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(2, 0, 0), Vector3i(3, 0, 0),
	],
	# Tile 12 - notched rectangle, 6 rows x 6 cols:
	#   ..xx..
	#   xxxxxx
	#   xxxxxx
	#   xxxxxx
	#   .xxxy.
	#   ..xx..   <- 12a origin (row 5, col 5)
	"12a": [
		Vector3i(-2, 0, -4), Vector3i(-1, 0, -4),
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-2, 0, 1), Vector3i(-1, 0, 1),
	],
	# 12b - the other face (identical shape to 12a):
	"12b": [
		Vector3i(-2, 0, -4), Vector3i(-1, 0, -4),
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-2, 0, 1), Vector3i(-1, 0, 1),
	],
	# Tile 14 - irregular stepped shape, 6 rows x 7 cols, mirrored faces:
	#   ..xx...
	#   ..xx...
	#   ..xxxxx
	#   ..xxxxx
	#   xxxx...
	#   xxxy...   <- 14a origin (row 6, col 4)
	"14a": [
		Vector3i(-1, 0, -5), Vector3i(0, 0, -5),
		Vector3i(-1, 0, -4), Vector3i(0, 0, -4),
		Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3), Vector3i(2, 0, -3), Vector3i(3, 0, -3),
		Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2), Vector3i(2, 0, -2), Vector3i(3, 0, -2),
		Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# 14b - the other face, mirrored:
	#   xxxx...
	#   xxxx...
	#   ..xxxxx
	#   ..xxxxx
	#   ..xx...
	#   ..xy...   <- origin (row 6, col 3)
	"14b": [
		Vector3i(-3, 0, -5), Vector3i(-2, 0, -5), Vector3i(-1, 0, -5), Vector3i(0, 0, -5),
		Vector3i(-3, 0, -4), Vector3i(-2, 0, -4), Vector3i(-1, 0, -4), Vector3i(0, 0, -4),
		Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3), Vector3i(2, 0, -3), Vector3i(3, 0, -3),
		Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2), Vector3i(2, 0, -2), Vector3i(3, 0, -2),
		Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# Tile 13 - large notched shape, 6 rows x 6 cols. Hand-authored from ASCII
	# art (not extracted - see the note by tile 21 above; 13's mesh in
	# floors.glb has the same interior-pivot problem). Symmetric - both faces
	# identical:
	#   ..xx..
	#   xxxxxx
	#   xxxxxx
	#   .xxxx.
	#   .xxxy.   <- origin (row 5, col 5)
	#   ..xx..
	"13a": [
		Vector3i(-2, 0, -4), Vector3i(-1, 0, -4),
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-2, 0, 1), Vector3i(-1, 0, 1),
	],
	"13b": [
		Vector3i(-2, 0, -4), Vector3i(-1, 0, -4),
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(1, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-2, 0, 1), Vector3i(-1, 0, 1),
	],
	# Tile 15 - wide notched rectangle, 3 rows x 8 cols (symmetric - both faces
	# identical, unlike most double-sided tiles):
	#   xx....xx
	#   xxxxxxxx
	#   xxxxxxxy   <- origin (row 3, col 8)
	"15a": [
		Vector3i(-7, 0, -2), Vector3i(-6, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-7, 0, -1), Vector3i(-6, 0, -1), Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-7, 0, 0), Vector3i(-6, 0, 0), Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	"15b": [
		Vector3i(-7, 0, -2), Vector3i(-6, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-7, 0, -1), Vector3i(-6, 0, -1), Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-7, 0, 0), Vector3i(-6, 0, 0), Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# Tile 16 - large irregular shape, 6 rows x 7 cols:
	#   ...xx..
	#   xxxxxx.
	#   xxxxxxx
	#   .xxxxxx
	#   .xxxxy.   <- 16a origin (row 5, col 6)
	#   .xx....
	"16a": [
		Vector3i(-2, 0, -4), Vector3i(-1, 0, -4),
		Vector3i(-5, 0, -3), Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3),
		Vector3i(-5, 0, -2), Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1),
		Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-4, 0, 1), Vector3i(-3, 0, 1),
	],
	# 16b - the other face:
	#   .xx....
	#   .xxxxx.
	#   .xxxxxx
	#   xxxxxxx
	#   xxxxxy.   <- origin (row 5, col 6)
	#   ...xx..
	"16b": [
		Vector3i(-4, 0, -4), Vector3i(-3, 0, -4),
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1),
		Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
		Vector3i(-2, 0, 1), Vector3i(-1, 0, 1),
	],
	# Tile 17 - notched rectangle, 5 rows x 6 cols (symmetric - both faces
	# identical):
	#   xx..xx
	#   xxxxxx
	#   xxxxxx
	#   xxxxxx
	#   xxxxxy   <- origin (row 5, col 6)
	"17a": [
		Vector3i(-5, 0, -4), Vector3i(-4, 0, -4), Vector3i(-1, 0, -4), Vector3i(0, 0, -4),
		Vector3i(-5, 0, -3), Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3),
		Vector3i(-5, 0, -2), Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	"17b": [
		Vector3i(-5, 0, -4), Vector3i(-4, 0, -4), Vector3i(-1, 0, -4), Vector3i(0, 0, -4),
		Vector3i(-5, 0, -3), Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3),
		Vector3i(-5, 0, -2), Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# Tile 19 - small solid rectangle, 3 rows x 4 cols. UNVERIFIED - the user
	# authored this mesh from memory on holiday, without the physical box or a
	# scan to check against, so double-check this shape against the real tile
	# before relying on it for a real mission. Identical shape both faces:
	#   xxxx
	#   xxxx
	#   .xy.   <- origin (row 3, col 3)
	"19a": [
		Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1),
		Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	"19b": [
		Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1),
		Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# Tile 20 - staggered zigzag, 5 rows x 4 cols. Origin's pivot sits on the
	# shape's own OPPOSITE edge for the "b" face (same already-handled case as
	# 3b/4a/5a - see _apply_pivot_correction() below), so (0,0) itself isn't
	# actually covered for 20b - that's expected, not a bug:
	#   xxx.
	#   xxx.
	#   .xx.
	#   .xxx
	#   .xxy   <- 20a origin (row 5, col 3)
	"20a": [
		Vector3i(-3, 0, -4), Vector3i(-2, 0, -4), Vector3i(-1, 0, -4),
		Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3),
		Vector3i(-2, 0, -2), Vector3i(-1, 0, -2),
		Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# 20b - the other face:
	#   .xxx
	#   .xxx
	#   .xx.
	#   xxx.
	#   xxx.   <- origin sits one cell right of this shape's near corner (see note above)
	"20b": [
		Vector3i(1, 0, -4), Vector3i(2, 0, -4), Vector3i(3, 0, -4),
		Vector3i(1, 0, -3), Vector3i(2, 0, -3), Vector3i(3, 0, -3),
		Vector3i(1, 0, -2), Vector3i(2, 0, -2),
		Vector3i(0, 0, -1), Vector3i(1, 0, -1), Vector3i(2, 0, -1),
		Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(2, 0, 0),
	],
	# Tile 21 - small cross, 4 rows x 4 cols. Hand-authored from ASCII art
	# (not extracted from floors.glb like 8/15/16/17/20 above) - the mesh
	# geometry currently in floors.glb for "21a"/"21b" is a ~56-cell solid
	# rectangle with the pivot in its interior, nothing like this shape, so
	# it's not just a pivot-correction case (see extract_footprints.py's
	# pivot validity check) - the mesh itself needs fixing/replacing in
	# Blender before extraction would work for this one. Both faces reduce
	# to the SAME stored offsets below (verified) - same as 1/2/7/18, the
	# filled cells are identical between faces, only the origin marker cell
	# printed on the card differs, and pivot-correction normalizes that away:
	#   .xx.
	#   xxxx
	#   xxxx
	#   .xy.   <- 21a origin (row 4, col 3)
	#   .yx.   <- 21b origin (row 4, col 2) - same filled cells as above
	"21a": [
		Vector3i(-1, 0, -3), Vector3i(0, 0, -3),
		Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2),
		Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1),
		Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	"21b": [
		Vector3i(0, 0, -3), Vector3i(1, 0, -3),
		Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(1, 0, -2), Vector3i(2, 0, -2),
		Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(1, 0, -1), Vector3i(2, 0, -1),
		Vector3i(0, 0, 0), Vector3i(1, 0, 0),
	],
	# Pillars - 1x1 tile-square each. Asset geometry: pivot at (0,0,0),
	# mesh extends to (1,0,-1) - i.e. +1 tile-square in X, but the pivot
	# is already at the correct Z edge (0, not -1). This offset makes
	# expand_footprint's shared "forward corner is pivot" convention land
	# on the correct cells for this specific asset's actual pivot placement.
	# NOTE: this is a hand-correction, not something _apply_pivot_correction()
	# can derive - a 1x1 footprint has no second offset to read direction
	# from. If the pillar mesh's pivot is ever moved in Blender to the
	# quadrant that extends -X/-Z instead, this should become Vector3i.ZERO.
	"tall": [Vector3i(1, 0, 0)],
	"mini": [Vector3i(1, 0, 0)],
	"medium": [Vector3i(1, 0, 0)],
	# The pillars standing IN a square as a wall (WallPieces): plain 1x1 props.
	"tall-wall": [Vector3i.ZERO],
	"medium-wall": [Vector3i.ZERO],
	"mini-wall": [Vector3i.ZERO],
	# Stairs - low point (marked Y) is origin, 3 rows x 2 cols, all occupied:
	#   xx   <- high point
	#   xx
	#   xy   <- origin (low point)
	"stair": [
		Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	# Gate - single column, 2x1 tile-squares. Origin cell wasn't explicitly
	# marked - assumed to be the bottom cell, consistent with every other
	# footprint (including archway right below) always anchoring at one end:
	#   x
	#   x   <- assumed origin (bottom)
	"gate": [Vector3i(0, 0, -1), Vector3i(0, 0, 0)],
	# Fence - the see-through variant of the gate: identical footprint.
	"fence": [Vector3i(0, 0, -1), Vector3i(0, 0, 0)],
	# Furniture (models/furniture.glb). Meshes measured: pivot on the far corner
	# like everything else, extending toward -X/-Z. Cart, table and barricade are
	# 2x1 tile squares along X (R rotates them); chest, pot, well and small-table
	# are 1x1 (the default, listed for visibility), as are the two ladders.
	# Props that only exist in the library built from the game's own models (OriginalPropsLibrary, Game assets import) -
	# without that import these names have no mesh. Sizes in tile squares from the game models.
	"altar": [Vector3i.ZERO],
	"bloodshrine": [Vector3i.ZERO],
	"fire": [Vector3i.ZERO],
	"bookshelf": [Vector3i(-1, 0, 0), Vector3i(0, 0, 0)],
	"bell": [Vector3i(0, 0, -3), Vector3i(0, 0, -2), Vector3i(0, 0, -1), Vector3i(0, 0, 0)],
	"dragonhead": [Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(-1, 0, 0), Vector3i(0, 0, 0)],
	"statue": [Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(-1, 0, 0), Vector3i(0, 0, 0)],
	"statue2": [Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(-1, 0, 0), Vector3i(0, 0, 0)],
	"dragonarch": [Vector3i(-5, 0, -2), Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0)],
	# Bridge (the mesh was already in the library, 2 x 6 squares along Z, but had no footprint entry = it counted as 1x1)
	"bridge": [Vector3i(-1, 0, -5), Vector3i(0, 0, -5), Vector3i(-1, 0, -4), Vector3i(0, 0, -4), Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(-1, 0, 0), Vector3i(0, 0, 0)],
	# The game's Platform & Vault: one physical 9x9 piece, 2 levels high, used either way up (see BuildRules.TERRAIN_FLOORS).
	"vault": [Vector3i(-8, 0, -8), Vector3i(-7, 0, -8), Vector3i(-6, 0, -8), Vector3i(-5, 0, -8), Vector3i(-4, 0, -8), Vector3i(-3, 0, -8), Vector3i(-2, 0, -8), Vector3i(-1, 0, -8), Vector3i(0, 0, -8), Vector3i(-8, 0, -7), Vector3i(-7, 0, -7), Vector3i(-6, 0, -7), Vector3i(-5, 0, -7), Vector3i(-4, 0, -7), Vector3i(-3, 0, -7), Vector3i(-2, 0, -7), Vector3i(-1, 0, -7), Vector3i(0, 0, -7), Vector3i(-8, 0, -6), Vector3i(-7, 0, -6), Vector3i(-6, 0, -6), Vector3i(-5, 0, -6), Vector3i(-4, 0, -6), Vector3i(-3, 0, -6), Vector3i(-2, 0, -6), Vector3i(-1, 0, -6), Vector3i(0, 0, -6), Vector3i(-8, 0, -5), Vector3i(-7, 0, -5), Vector3i(-6, 0, -5), Vector3i(-5, 0, -5), Vector3i(-4, 0, -5), Vector3i(-3, 0, -5), Vector3i(-2, 0, -5), Vector3i(-1, 0, -5), Vector3i(0, 0, -5), Vector3i(-8, 0, -4), Vector3i(-7, 0, -4), Vector3i(-6, 0, -4), Vector3i(-5, 0, -4), Vector3i(-4, 0, -4), Vector3i(-3, 0, -4), Vector3i(-2, 0, -4), Vector3i(-1, 0, -4), Vector3i(0, 0, -4), Vector3i(-8, 0, -3), Vector3i(-7, 0, -3), Vector3i(-6, 0, -3), Vector3i(-5, 0, -3), Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(-8, 0, -2), Vector3i(-7, 0, -2), Vector3i(-6, 0, -2), Vector3i(-5, 0, -2), Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(-8, 0, -1), Vector3i(-7, 0, -1), Vector3i(-6, 0, -1), Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(-8, 0, 0), Vector3i(-7, 0, 0), Vector3i(-6, 0, 0), Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0)],
	"platform": [Vector3i(-8, 0, -8), Vector3i(-7, 0, -8), Vector3i(-6, 0, -8), Vector3i(-5, 0, -8), Vector3i(-4, 0, -8), Vector3i(-3, 0, -8), Vector3i(-2, 0, -8), Vector3i(-1, 0, -8), Vector3i(0, 0, -8), Vector3i(-8, 0, -7), Vector3i(-7, 0, -7), Vector3i(-6, 0, -7), Vector3i(-5, 0, -7), Vector3i(-4, 0, -7), Vector3i(-3, 0, -7), Vector3i(-2, 0, -7), Vector3i(-1, 0, -7), Vector3i(0, 0, -7), Vector3i(-8, 0, -6), Vector3i(-7, 0, -6), Vector3i(-6, 0, -6), Vector3i(-5, 0, -6), Vector3i(-4, 0, -6), Vector3i(-3, 0, -6), Vector3i(-2, 0, -6), Vector3i(-1, 0, -6), Vector3i(0, 0, -6), Vector3i(-8, 0, -5), Vector3i(-7, 0, -5), Vector3i(-6, 0, -5), Vector3i(-5, 0, -5), Vector3i(-4, 0, -5), Vector3i(-3, 0, -5), Vector3i(-2, 0, -5), Vector3i(-1, 0, -5), Vector3i(0, 0, -5), Vector3i(-8, 0, -4), Vector3i(-7, 0, -4), Vector3i(-6, 0, -4), Vector3i(-5, 0, -4), Vector3i(-4, 0, -4), Vector3i(-3, 0, -4), Vector3i(-2, 0, -4), Vector3i(-1, 0, -4), Vector3i(0, 0, -4), Vector3i(-8, 0, -3), Vector3i(-7, 0, -3), Vector3i(-6, 0, -3), Vector3i(-5, 0, -3), Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3), Vector3i(-8, 0, -2), Vector3i(-7, 0, -2), Vector3i(-6, 0, -2), Vector3i(-5, 0, -2), Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2), Vector3i(-8, 0, -1), Vector3i(-7, 0, -1), Vector3i(-6, 0, -1), Vector3i(-5, 0, -1), Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1), Vector3i(-8, 0, 0), Vector3i(-7, 0, 0), Vector3i(-6, 0, 0), Vector3i(-5, 0, 0), Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0)],
	"cart": [Vector3i(-1, 0, 0), Vector3i(0, 0, 0)],
	"table": [Vector3i(-1, 0, 0), Vector3i(0, 0, 0)],
	"barricade": [Vector3i(-1, 0, 0), Vector3i(0, 0, 0)],
	"chest": [Vector3i.ZERO],
	"pot": [Vector3i.ZERO],
	"well": [Vector3i.ZERO],
	"small-table": [Vector3i.ZERO],
	"big-ladder": [Vector3i.ZERO],
	"small-ladder": [Vector3i.ZERO],
	# Archway - single column, 4x1 tile-squares. Origin is the marked cell:
	#   x
	#   x
	#   x
	#   y   <- origin (bottom)
	"archway": [
		Vector3i(0, 0, -3), Vector3i(0, 0, -2), Vector3i(0, 0, -1), Vector3i(0, 0, 0),
	],
	# Tree - single tile-square. No explicit entry is actually needed (anything
	# not listed already defaults to [Vector3i.ZERO]), but it's listed here for
	# visibility alongside the other props.
	"tree": [Vector3i.ZERO],
	# Event/interaction tokens (exploration/interact/umbra) - single tile-square
	# each, same "listed for visibility" reasoning as tree above. Currently
	# classified as props (get_layer() default) rather than their own layer -
	# may get a dedicated layer later, not decided yet.
	"exploration": [Vector3i.ZERO],
	"interact": [Vector3i.ZERO],
	"umbra": [Vector3i.ZERO],
	# Underlay hazard planes - always a plain 5x4 tile-square rectangle, same
	# shape for every hazard type since we author these meshes ourselves
	# rather than measuring a physical part. Pivot deliberately placed at
	# the far corner (matching every other footprint's convention) so this
	# never needs pivot correction. Origin is arbitrarily the "5-wide"
	# corner - if it turns out rotated 90 from the physical paper piece,
	# use the Creator's R key rather than re-deriving this list. These mesh
	# names have no shared prefix (unlike tile faces), so get_layer()
	# below classifies them via an explicit MESH_LAYER entry instead.
	"water": [
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	"acid": [
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	"lava": [
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
	"spikes": [
		Vector3i(-4, 0, -3), Vector3i(-3, 0, -3), Vector3i(-2, 0, -3), Vector3i(-1, 0, -3), Vector3i(0, 0, -3),
		Vector3i(-4, 0, -2), Vector3i(-3, 0, -2), Vector3i(-2, 0, -2), Vector3i(-1, 0, -2), Vector3i(0, 0, -2),
		Vector3i(-4, 0, -1), Vector3i(-3, 0, -1), Vector3i(-2, 0, -1), Vector3i(-1, 0, -1), Vector3i(0, 0, -1),
		Vector3i(-4, 0, 0), Vector3i(-3, 0, 0), Vector3i(-2, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 0),
	],
}

## Naming-convention defaults used to auto-fill TileEntry / InteractableEntry
## logical flags from a mesh item's name. Keyed by prefix (checked with
## begins_with), first match wins - order matters.
const LOGICAL_DEFAULTS: Array = [
	{"prefix": "pillar_", "walkable": false, "blocks_los": true},
	{"prefix": "door_", "walkable": true, "blocks_los": false},
	{"prefix": "hazard_", "walkable": true, "blocks_los": false},
	{"prefix": "floor_", "walkable": true, "blocks_los": false},
	{"prefix": "tile_", "walkable": true, "blocks_los": false},
]

## Exact-name overrides, checked BEFORE the prefix table above. Use this for
## items whose real MeshLibrary name doesn't follow (and you don't want to
## force it into) the prefix convention - e.g. these pillars are literally
## named "tall"/"mini"/"medium" in the palette, not "pillar_tall" etc.
const LOGICAL_OVERRIDES: Dictionary = {
	"tall": {"walkable": false, "blocks_los": true},
	"mini": {"walkable": false, "blocks_los": true},
	"medium": {"walkable": false, "blocks_los": true},
	"tall-wall": {"walkable": false, "blocks_los": true},
	"medium-wall": {"walkable": false, "blocks_los": true},
	"mini-wall": {"walkable": false, "blocks_los": false},
	"stair": {"walkable": true, "blocks_los": false},
	# Gate/archway are openings - same defaults as door_/hazard_ prefixed
	# items would get, just spelled out here since these names don't follow
	# that prefix convention.
	"gate": {"walkable": true, "blocks_los": false},
	"fence": {"walkable": true, "blocks_los": false},
	"archway": {"walkable": true, "blocks_los": false},
	# Tree blocks movement and sightline like a pillar.
	"tree": {"walkable": false, "blocks_los": true},
}


## How many GridMap cells make up one physical tile-square. FOOTPRINTS below
## is authored in tile-square units (matching the game's own artwork/ASCII
## layout) - get_footprint() expands each square into this many sub-cells
## automatically, since pillars need finer-than-one-tile positioning and so
## the actual GridMap grid runs at this finer resolution.
##
## >>> Set this to match whatever you divided your GridMap cell_size by.
const CELLS_PER_TILE: int = 2

## Returns the RAW, unrotated, unexpanded tile-square offsets for a mesh
## item name - exactly as authored in FOOTPRINTS. Rotate this BEFORE
## expanding (see expand_footprint) - the true physical pivot lives at
## tile-square granularity, not at whatever fine-cell corner CELLS_PER_TILE
## happens to expand it to.
func get_tile_square_footprint(mesh_item_name: String) -> Array[Vector3i]:
	var raw: Array = FOOTPRINTS.get(mesh_item_name, [Vector3i.ZERO])
	var typed: Array[Vector3i] = []
	typed.assign(raw)
	return _apply_pivot_correction(typed)


## The Blender pivot always sits on a physical corner of the tile-square
## containing the origin - so cells adjacent to the origin along a given
## axis only ever extend in ONE direction, never both. expand_footprint()
## assumes that direction is always -X/-Z (the "far corner" convention).
## When a mesh's number/label pivot happens to sit on the opposite edge
## instead, the origin's own row/column will read the opposite sign, and
## every offset in the footprint needs a uniform +1 nudge on that axis to
## land on the correct fine cells - this detects that case automatically
## from the authored data instead of hand-correcting each affected tile's
## offsets (as had to be done for tile 3b/4a/5a).
##
## Only works when there's a second offset to read direction from - a
## single-cell footprint (e.g. a manually pre-corrected pillar, see
## FOOTPRINTS above) has nothing to compare against and is left untouched.
func _apply_pivot_correction(footprint: Array[Vector3i]) -> Array[Vector3i]:
	if footprint.size() <= 1:
		return footprint
	var needs_x := false
	var needs_z := false
	for offset in footprint:
		if offset.z == 0 and offset.x > 0:
			needs_x = true
		if offset.x == 0 and offset.z > 0:
			needs_z = true
	if not needs_x and not needs_z:
		return footprint
	var correction := Vector3i(1 if needs_x else 0, 0, 1 if needs_z else 0)
	var corrected: Array[Vector3i] = []
	for offset in footprint:
		corrected.append(offset + correction)
	return corrected


## Expands a tile-square-unit footprint (already rotated, if rotation is
## needed) into fine-grained GridMap cell offsets. Each offset is treated
## as the square's FAR corner, extending backward toward -X/-Z by a full
## CELLS_PER_TILE - e.g. Vector3i.ZERO with CELLS_PER_TILE=2 expands to
## (-1,-1), (-1,-2), (-2,-1), (-2,-2). Verified against real in-game
## mismatches: an earlier attempt at this correction (shifting by
## CELLS_PER_TILE - 1) closed most but not all of a uniform +1 tile-square
## error seen across every shape - this closes the remaining one-fine-cell
## gap in the same direction.
func expand_footprint(square_footprint: Array[Vector3i]) -> Array[Vector3i]:
	var expanded: Array[Vector3i] = []
	for square_offset in square_footprint:
		var base_x: int = square_offset.x * CELLS_PER_TILE - CELLS_PER_TILE
		var base_z: int = square_offset.z * CELLS_PER_TILE - CELLS_PER_TILE
		for dx in CELLS_PER_TILE:
			for dz in CELLS_PER_TILE:
				expanded.append(Vector3i(base_x + dx, square_offset.y, base_z + dz))
	return expanded


## Inverse of expand_footprint()'s far-corner convention, at a single-cell
## level: converts one FINE GridMap cell to the tile-square ("game unit")
## cell that contains it. Same "+1" far-corner offset math derived for
## tools/footprint_extraction/extract_footprints.py (see that script's
## module docstring for the full derivation/calibration) - a tile-square
## offset ts corresponds to world/fine-cell range (ts-1)*CELLS_PER_TILE up
## to (not including) ts*CELLS_PER_TILE, so converting the other way needs
## the same +1.
## Used wherever something needs to snap a raycast-hovered fine cell to
## tile-square granularity instead of the GridMap's own finer resolution -
## e.g. CreatorController's player-spawn paint mode (spawn areas are
## authored in tile-squares/"game units", not individual fine cells).
func fine_cell_to_tile_square(fine_cell: Vector3i) -> Vector3i:
	return Vector3i(
		floori(float(fine_cell.x) / CELLS_PER_TILE) + 1,
		fine_cell.y,
		floori(float(fine_cell.z) / CELLS_PER_TILE) + 1,
	)


## The other direction of fine_cell_to_tile_square() above - a tile-square
## coordinate's own FAR CORNER fine cell (the same corner
## expand_footprint()'s far-corner convention anchors everything to, and
## the exact math CreatorController._snap_to_tile_square_far_corner()
## already duplicates for its own hover-snapping purposes). NOT a true
## round-trip inverse of fine_cell_to_tile_square() for every fine cell in
## that tile square (only its far corner one) - this is for the opposite
## direction: an ALREADY-KNOWN tile-square index (e.g. authored by a
## designer as a plain integer coordinate, like Effect.Type.MOVE_OBJECT's
## target_cell) that needs converting to a real GridMap origin_cell, not a
## raw raycast hover needing to be rounded down. For a pillar the result is
## the far CORNER of the square (pillar_origin_at_corner() turns it into the
## pillar's origin) - pillars stand where four squares meet.
func tile_square_to_fine_far_corner(tile_square: Vector3i) -> Vector3i:
	return Vector3i(
		tile_square.x * CELLS_PER_TILE,
		tile_square.y,
		tile_square.z * CELLS_PER_TILE,
	)


## ---- "Game position": the coordinate a designer sees ----
## Internally everything is a GridMap fine cell or a 1-BASED tile-square
## index (tile square 1 covers fine cells 0..CELLS_PER_TILE-1), which means
## nothing to the game (the first tile used to read (1, 0, 1)). What the
## Creator SHOWS is a plain position in game units: the first tile square
## starts at (0, 0), and a piece's position is the NEAR corner of the cells
## it actually covers, so it doesn't change when the piece is rotated. Half
## units (0.5 = one fine cell) only occur for pillars, which sit at fine-cell
## resolution. Y (the painting level) is passed through unchanged. Display
## only - nothing is stored in this form, and Effect.target_cell (Move
## Object) is still a 1-based tile-square index.

## A 1-based tile-square index -> game position (its near corner).
func tile_square_to_game_position(tile_square: Vector3i) -> Vector3:
	return Vector3(tile_square.x - 1, tile_square.y, tile_square.z - 1)


## Near corner of a placed piece's covered cells, in game units.
## `footprint` = its rotation-adjusted fine offsets relative to `fine_origin`
## (InteractableEntry.footprint, or rotate_footprint(get_footprint(mesh),
## basis)).
func placed_game_position(fine_origin: Vector3i, footprint: Array[Vector3i]) -> Vector3:
	if footprint.is_empty():
		return Vector3(float(fine_origin.x) / CELLS_PER_TILE, fine_origin.y, float(fine_origin.z) / CELLS_PER_TILE)
	var min_x := footprint[0].x
	var min_z := footprint[0].z
	for offset in footprint:
		min_x = mini(min_x, offset.x)
		min_z = mini(min_z, offset.z)
	return Vector3(
		float(fine_origin.x + min_x) / CELLS_PER_TILE,
		fine_origin.y,
		float(fine_origin.z + min_z) / CELLS_PER_TILE,
	)


## "0", "0.5", "-1.5" - String.num() drops a trailing ".0".
func format_game_position(position: Vector3) -> String:
	return "(%s, %s, %s)" % [String.num(position.x), String.num(position.y), String.num(position.z)]


## How far the origin cell must move (fine cells, x/z only) for a
## single-tile-square piece (props, tokens, pillars) of `mesh_name`, rotated
## by `basis`, to keep its near corner where the unrotated piece would be -
## i.e. to rotate IN PLACE instead of swinging around its pivot corner.
## Computed from the real rotated footprint. Zero for anything that isn't a
## single tile square (unsure how larger shapes should behave) and for
## rotation 0. Shared by CreatorController (placement/rotation/move mode)
## and MissionPlayer (the Move Object effect).
func origin_shift_1x1(mesh_name: String, basis: Basis) -> Vector3i:
	if mesh_name == "" or get_tile_square_footprint(mesh_name).size() != 1:
		return Vector3i.ZERO
	var base := get_footprint(mesh_name)
	var rotated := rotate_footprint(base, basis)
	var base_min_x: int = base[0].x
	var base_min_z: int = base[0].z
	for offset in base:
		base_min_x = mini(base_min_x, offset.x)
		base_min_z = mini(base_min_z, offset.z)
	var rot_min_x: int = rotated[0].x
	var rot_min_z: int = rotated[0].z
	for offset in rotated:
		rot_min_x = mini(rot_min_x, offset.x)
		rot_min_z = mini(rot_min_z, offset.z)
	return Vector3i(rot_min_x - base_min_x, 0, rot_min_z - base_min_z)


## Where the anchor goes when a piece of `mesh_name` anchored at `origin` and turned by `old_basis` is turned a quarter further to
## `new_basis` (`turn_index` = the old turn, 0-3): the piece turns around the MIDDLE of the box around the cells it covers, so it stays where
## it is. A box with sides of the same parity in squares (1x1, 2x2, 3x3, 2x6) keeps exactly the same middle; one with an even and an odd side
## (2x1, 1x4, 2x3) cannot stay on the grid with the same middle, so it shifts half a square, back and forth: it only ever takes two places
## (lying the one way, lying the other way) and is back exactly at its start after two turns of the same kind. The grid alignment of the piece is kept (squares for most pieces, square corners for pillars). Only x / z change.
func turned_origin(mesh_name: String, origin: Vector3i, old_basis: Basis, new_basis: Basis, turn_index: int) -> Vector3i:
	var base := get_footprint(mesh_name)
	if base.is_empty():
		return origin
	var old_cells := rotate_footprint(base, old_basis)
	var new_cells := rotate_footprint(base, new_basis)
	var old_min := Vector2i(origin.x + old_cells[0].x, origin.z + old_cells[0].z)
	var old_max := old_min
	for offset in old_cells:
		old_min = Vector2i(mini(old_min.x, origin.x + offset.x), mini(old_min.y, origin.z + offset.z))
		old_max = Vector2i(maxi(old_max.x, origin.x + offset.x), maxi(old_max.y, origin.z + offset.z))
	var new_off_min := Vector2i(new_cells[0].x, new_cells[0].z)
	for offset in new_cells:
		new_off_min = Vector2i(mini(new_off_min.x, offset.x), mini(new_off_min.y, offset.z))
	var w := old_max.x - old_min.x + 1
	var h := old_max.y - old_min.y + 1
	# the turned box is h wide and w deep; keep its middle: new min = old min + (old size - new size) / 2
	var new_min := Vector2i(old_min.x + (w - h) / 2, old_min.y + (h - w) / 2)
	# a nudge of half a square (one fine cell) when that would leave the grid alignment, back and forth: the piece only ever takes two places
	# (the two flat ones are the same squares, the two upright ones too)
	const NUDGE_X := [1, -1, 1, -1]
	const NUDGE_Z := [1, -1, 1, -1]
	var k := posmod(turn_index, 4)
	if posmod(new_min.x - old_min.x, CELLS_PER_TILE) != 0:
		new_min.x += NUDGE_X[k]
	if posmod(new_min.y - old_min.y, CELLS_PER_TILE) != 0:
		new_min.y += NUDGE_Z[k]
	return Vector3i(new_min.x - new_off_min.x, origin.y, new_min.y - new_off_min.y)


## The anchor of a piece of `mesh_name` turned `quarter_turns` times, for a piece that would be anchored at `anchor_unturned` without a turn -
## i.e. what turning it in place that many times gives (placement and Move mode use it, so a piece turns around its middle under the mouse).
func origin_for_turns(mesh_name: String, anchor_unturned: Vector3i, quarter_turns: int) -> Vector3i:
	var origin := anchor_unturned
	for k in posmod(quarter_turns, 4):
		origin = turned_origin(mesh_name, origin, Basis(Vector3.UP, deg_to_rad(90.0 * k)), Basis(Vector3.UP, deg_to_rad(90.0 * (k + 1))), k)
	return origin


## Full convenience pipeline for the UNROTATED case: raw tile-square
## offsets, expanded to fine cells. Do NOT use this if you also need to
## rotate - call get_tile_square_footprint() -> rotate_footprint() ->
## expand_footprint() in that order instead (see LayeredMap for the actual
## call sites). Rotating an already-expanded footprint rotates around a
## fine-cell CORNER instead of the tile-square's true pivot, which breaks
## anything not perfectly symmetric about that corner - this was the cause
## of pillars visually landing correctly but their registered occupied
## cells jumping to the wrong quadrant after rotation.
func get_footprint(mesh_item_name: String) -> Array[Vector3i]:
	return expand_footprint(get_tile_square_footprint(mesh_item_name))


## Rotates every offset in a footprint to match a cell's orientation Basis
## (get this from GridMap.get_cell_item_basis(cell) - GDScript can't
## reconstruct a Basis from a raw orientation int on its own, so always
## pass the real one). Only the four flat Y-axis quarter turns are
## supported, which covers everything GridMap's default paint controls do.
func rotate_footprint(footprint: Array[Vector3i], basis: Basis) -> Array[Vector3i]:
	var quarter_turns := _quarter_turns_from_basis(basis)
	var rotated: Array[Vector3i] = footprint.duplicate()
	for i in quarter_turns:
		for j in rotated.size():
			rotated[j] = _rotate_cell_90(rotated[j])
	return rotated


func _quarter_turns_from_basis(basis: Basis) -> int:
	var forward := basis * Vector3.FORWARD
	if forward.z < -0.5:
		return 0
	elif forward.x < -0.5:
		return 1
	elif forward.z > 0.5:
		return 2
	else:
		return 3


## Rotates a MIN-CORNER tile-square offset by 90 degrees around the origin.
## This is NOT just rotating a point - each offset represents a full unit
## square extending +1 in X and Z from that corner, so rotating the SQUARE
## as a region (not just its corner) requires an extra -1 correction on
## the new axis its extension direction rotated into. Without this, a
## rotated shape's reference corners move but its extent doesn't rotate
## with them, which is what caused rotated pillars/tiles to register the
## wrong occupied cells even though the visual mesh looked fine.
##
## Verified by construction: applying this 4 times returns the original
## offset exactly (correct order-4 rotation group behavior). Rotation
## DIRECTION (this vs. the mirrored alternative) still needs confirming
## against a real asymmetric shape in-game - if a rotated tile/pillar
## lands in the mirror-image quadrant of where it visually should, swap
## which axis gets the "-1" and which gets negated.
func _rotate_cell_90(cell: Vector3i) -> Vector3i:
	return Vector3i(cell.z, cell.y, -cell.x - 1)


func get_logical_defaults(mesh_item_name: String) -> Dictionary:
	if LOGICAL_OVERRIDES.has(mesh_item_name):
		return LOGICAL_OVERRIDES[mesh_item_name]
	for entry in LOGICAL_DEFAULTS:
		if mesh_item_name.begins_with(entry.prefix):
			return entry
	return {"walkable": true, "blocks_los": false}


## Exact-name overrides for which physical layer a mesh belongs to.
## Anything not listed falls through to the automatic rules in get_layer().
const MESH_LAYER: Dictionary = {
	"tall": "prop",
	"mini": "prop",
	"medium": "prop",
	"stair": "prop",
	"water": "underlay",
	"acid": "underlay",
	"lava": "underlay",
	"spikes": "underlay",
}

## Returns "floor", "underlay", or "prop" for a mesh item name - this is
## the SINGLE source of truth for which GridMap a mesh belongs in. All
## three GridMaps share one MeshLibrary, so nothing else distinguishes
## "this is a floor tile" from "this is a pillar" except this classification
## - callers (CreatorController, LayeredMap) should always derive the
## destination grid from this rather than from separately-tracked UI state,
## so it's structurally impossible to paint a prop into the floor layer by
## mistake.
func get_layer(mesh_item_name: String) -> String:
	if MESH_LAYER.has(mesh_item_name):
		return MESH_LAYER[mesh_item_name]
	if _looks_like_tile_face(mesh_item_name):
		return "floor"
	# Most physical components in this game (pillars, stairs, tables,
	# bookshelves, chests, doors...) are props, not floor tiles - only 18
	# named tile faces are actually floor pieces. Prop is the safer default
	# for anything unrecognized.
	return "prop"


## The PILLARS: they stand where four tile squares meet (the floor tiles
## have small cut-outs at the square corners for them), so they move in
## WHOLE squares on a grid shifted half a square - see
## pillar_origin_at_corner() / on_square_corner(). (Before 2026-11-17 they
## could be put on any fine cell, i.e. also in the middle of a square or of
## an edge - wrong.) That's the actual reason CELLS_PER_TILE subdivides GridMap's
## cell_size below the tile-square scale in the first place - everything
## else painting at that same fine resolution was always incidental, not
## intended, which is what let floor tiles/props end up at
## physically-meaningless half-tile offsets before CreatorController's
## hover snapping (see _update_hover()) started enforcing this.
const FINE_PLACEMENT_MESH_NAMES: Dictionary = {
	"tall": true,
	"mini": true,
	"medium": true,
}


func allows_fine_placement(mesh_item_name: String) -> bool:
	return FINE_PLACEMENT_MESH_NAMES.has(mesh_item_name)


## The smallest x and z (as x, y of a Vector2i) of a footprint's offsets.
func footprint_min(footprint: Array[Vector3i]) -> Vector2i:
	if footprint.is_empty():
		return Vector2i.ZERO
	var low := Vector2i(footprint[0].x, footprint[0].z)
	for offset in footprint:
		low = Vector2i(mini(low.x, offset.x), mini(low.y, offset.z))
	return low


## The square corner nearest `local_point` (a point in a grid's own local space, fine cells of `cell_size`), as a fine coordinate on
## level `level` (x and z are multiples of CELLS_PER_TILE).
func nearest_square_corner(local_point: Vector3, cell_size: Vector3, level: int) -> Vector3i:
	return Vector3i(
		roundi(local_point.x / (cell_size.x * CELLS_PER_TILE)) * CELLS_PER_TILE,
		level,
		roundi(local_point.z / (cell_size.z * CELLS_PER_TILE)) * CELLS_PER_TILE,
	)


## The UNROTATED origin that centres a pillar of `mesh_name` on the square corner `corner` (from nearest_square_corner()); a rotated pillar
## is placed through origin_shift_1x1() as usual, which keeps it on the same spot.
func pillar_origin_at_corner(mesh_name: String, corner: Vector3i) -> Vector3i:
	var low := footprint_min(get_footprint(mesh_name))
	var half := CELLS_PER_TILE / 2
	return Vector3i(corner.x - half - low.x, corner.y, corner.z - half - low.y)


## True when a pillar with this origin and (rotated) footprint stands on a square corner.
func on_square_corner(fine_origin: Vector3i, footprint: Array[Vector3i]) -> bool:
	var low := footprint_min(footprint)
	var half := CELLS_PER_TILE / 2
	return posmod(fine_origin.x + low.x, CELLS_PER_TILE) == half and posmod(fine_origin.z + low.y, CELLS_PER_TILE) == half


## Tile faces are named like "7a" / "12b" - one or more digits followed by
## a single a/b letter. Matching that shape means we don't need a manual
## MESH_LAYER entry for every one of the ~22 tiles.
func _looks_like_tile_face(mesh_item_name: String) -> bool:
	if mesh_item_name.length() < 2:
		return false
	var last_char := mesh_item_name[mesh_item_name.length() - 1]
	if last_char != "a" and last_char != "b":
		return false
	var digits := mesh_item_name.substr(0, mesh_item_name.length() - 1)
	return digits.is_valid_int()


## Marks every cell `entry` covers (its origin_cell + its rotated footprint) as occupied by it, alongside any other prop on the same
## cell(s) - props CAN overlap (a gate inside an archway, a hidden ladder on a token), so the entry's id is appended to that cell's
## owner list. Owners are prop IDS (not origin cells: two props may share an origin cell since 2026-12-15, see
## LayeredMap's prop layers). See MissionData.occupied_cells / resolve_prop_priority().
func mark_occupied(mission: MissionData, entry: InteractableEntry) -> void:
	if entry.id == "":
		entry.id = mission.allocate_object_id()
	for offset in entry.footprint:
		var cell: Vector3i = entry.origin_cell + offset
		var owners := mission.prop_owners_at(cell)
		if not owners.has(entry.id):
			owners.append(entry.id)
		mission.occupied_cells[cell] = owners


## Clears every cell `entry` covers (as it is NOW - call before changing its origin / footprint) of its own claim, without touching
## any other prop's claim on the same cells (deleting the archway leaves the gate in it selectable).
func clear_occupied(mission: MissionData, entry: InteractableEntry) -> void:
	for offset in entry.footprint:
		var cell: Vector3i = entry.origin_cell + offset
		var owners := mission.prop_owners_at(cell)
		owners.erase(entry.id)
		if owners.is_empty():
			mission.occupied_cells.erase(cell)
		else:
			mission.occupied_cells[cell] = owners
