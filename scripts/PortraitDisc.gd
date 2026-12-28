class_name PortraitDisc
extends Control

## A round picture as a thick coin that sways slowly: an allied character in the combat view, who has no model of its own (CombatView, cfg "hero_disc").
## Never drawn bigger than the picture itself, counted in real screen pixels (the canvas is scaled up on a big window, which would blur it).
## Drawn flat in 2D: seen without perspective a turned coin is only a squashed picture, and this way it stays sharp.

const MAX_PIXELS := float(Ally.PICTURE_SIZE)
const MAX_WIDTH := 0.52  ## of this control, so the coin stays clear of the ability text box
const SWAY := Vector2(0.42, 0.13)  ## how far it turns left / right and up / down (radians)
const SWAY_SPEED := Vector2(0.9, 0.6)
const BOB_PIXELS := 4.0
const THICKNESS := 0.07  ## of the coin's diameter
const EDGE_COLOR := Color(0.5, 0.42, 0.36)  ## multiplies the picture's own rim

var texture: Texture2D:
	set(value):
		texture = value
		visible = texture != null
		_time = 0.0
		queue_redraw()

var _time := 0.0


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS


func _process(delta: float) -> void:
	if is_visible_in_tree():
		_time += delta
		queue_redraw()


## The coin's diameter in canvas units.
func diameter() -> float:
	return minf(minf(texture.get_width(), MAX_PIXELS) / _screen_scale(), size.x * MAX_WIDTH)


func _screen_scale() -> float:
	return maxf(get_viewport().get_final_transform().get_scale().x, 0.01)


func _draw() -> void:
	if texture == null:
		return
	var yaw := sin(_time * SWAY_SPEED.x) * SWAY.x
	var pitch := sin(_time * SWAY_SPEED.y) * SWAY.y
	var across := Vector2(cos(yaw), sin(yaw) * sin(pitch))
	var down := Vector2(0.0, cos(pitch))
	var backwards := Vector2(-sin(yaw), cos(yaw) * sin(pitch))  # where the coin's back lies as seen on the screen
	var side := diameter()
	var middle := size / 2.0 + Vector2(0.0, sin(_time * 1.3) * BOB_PIXELS / _screen_scale())
	var rect := Rect2(-side / 2.0, -side / 2.0, side, side)
	var depth := backwards * side * THICKNESS
	var layers := maxi(ceili(depth.length() * _screen_scale()), 1)  # one per pixel, so the edge has no steps
	for i in range(layers, 0, -1):
		draw_set_transform_matrix(Transform2D(across, down, middle + depth * i / layers))
		draw_texture_rect(texture, rect, false, EDGE_COLOR)
	draw_set_transform_matrix(Transform2D(across, down, middle))
	var light := 1.0 - 0.18 * (0.5 + 0.5 * yaw / SWAY.x)  # a little darker when turned away from the light
	draw_texture_rect(texture, rect, false, Color(light, light, light))
