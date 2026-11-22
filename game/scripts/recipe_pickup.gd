extends Node2D

var persistent := false
var object_key := ""
var _player: CharacterBody2D
var _texture: Texture2D
var _tint: Color
var _expires := 0.0
var _collect: Callable

func configure(player: CharacterBody2D, texture: Texture2D, action: Dictionary, collect: Callable) -> void:
	_player = player
	_texture = texture
	_tint = Color.html(action.color)
	persistent = action.ms == 0
	_expires = player.clock + float(action.ms) / 1000.0
	_collect = collect
	z_index = 8
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	queue_redraw()

func set_icon(texture: Texture2D) -> void:
	_texture = texture
	queue_redraw()

func _physics_process(_delta: float) -> void:
	if _player.input_locked or _player.health <= 0.0:
		return
	if (not persistent and _player.clock >= _expires) or (
			(_player.global_position - Vector2(0, 8)).distance_squared_to(global_position) < 200.0 and _collect.call()):
		queue_free()

func _draw() -> void:
	draw_circle(Vector2.ZERO, 9, Color(_tint, 0.14))
	if _texture != null:
		draw_texture_rect(_texture, Rect2(-7, -7, 14, 14), false)
	else:
		draw_rect(Rect2(-4, -3, 8, 7), _tint)
		draw_rect(Rect2(0, -5, 3, 2), Color("#9cce87"))
