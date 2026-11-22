extends Node2D

const THICKNESS := 6.0
const FADE_TIME := 0.55

var _runner: CharacterBody2D
var _width := 0.0
var _time_left := 0.0
var _tint := Color.WHITE
var _icon: Sprite2D
var _glow: PointLight2D

func configure(runner: CharacterBody2D, spec: Dictionary, icon: Texture2D, radial: Texture2D, top: Vector2) -> void:
	_runner = runner
	_width = float(spec.width)
	_time_left = float(spec.duration)
	_tint = Color.html(spec.color)
	global_position = top
	z_index = 5

	var body := StaticBody2D.new()
	var collider := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = Vector2(_width, THICKNESS)
	collider.shape = shape
	collider.position.y = THICKNESS * 0.5
	collider.one_way_collision = true
	collider.one_way_collision_margin = 2.0
	body.add_child(collider)
	add_child(body)

	_glow = PointLight2D.new()
	_glow.texture = radial
	_glow.enabled = float(spec.radius) > 0.0
	_glow.texture_scale = float(spec.radius) / 48.0
	_glow.energy = 0.85
	_glow.color = _tint
	add_child(_glow)
	_icon = Sprite2D.new()
	_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_icon.position = Vector2(0, 5)
	_icon.scale = Vector2(0.48, 0.38)
	add_child(_icon)
	set_icon(icon)

func set_icon(icon: Texture2D) -> void:
	_icon.texture = icon

func _physics_process(delta: float) -> void:
	if _runner.input_locked or is_queued_for_deletion():
		return
	_time_left -= delta
	if _time_left <= 0.0:
		queue_free()
		return
	if _time_left <= FADE_TIME:
		var fade := _time_left / FADE_TIME
		modulate.a = 0.25 + 0.75 * fade
		_glow.energy = fade * 0.85
		queue_redraw()

func _draw() -> void:
	var left := -_width * 0.5
	var body_color := _tint.darkened(0.63)
	var edge_color := _tint.lerp(Color.WHITE, 0.47)
	draw_rect(Rect2(left, 0, _width, THICKNESS), body_color)
	draw_rect(Rect2(left, 0, _width, 2), edge_color)
	for offset in range(2, int(_width) - 3, 7):
		draw_rect(Rect2(left + offset, 3, 4, 1), _tint)
	draw_rect(Rect2(left, 6, 3, 2), edge_color)
	draw_rect(Rect2(left + _width - 3, 6, 3, 2), edge_color)
	if _time_left < FADE_TIME:
		draw_rect(Rect2(left, 0, _width * _time_left / FADE_TIME, 1), Color.WHITE)
