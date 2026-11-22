extends Node2D

var persistent := false
var radius := 0.0
var _player: CharacterBody2D
var _action: Dictionary
var _receive_tick: Callable
var _expires := 0.0
var _tick_at := 0.0
var _phase := 0.0
var _tint: Color
var _visual_clock := 0.0
var _flash_tick := 0.0
var _flash_hit := 0.0
var _layer_images := {}

func set_layer_texture(id: String, texture: Texture2D) -> void:
	_layer_images[id] = texture
	queue_redraw()

func mark_damage_hit() -> void:
	_flash_hit = 0.15

func configure(player: CharacterBody2D, action: Dictionary, radial: Texture2D, receive_tick: Callable) -> void:
	_player = player
	_action = action
	_receive_tick = receive_tick
	persistent = action.ms == 0
	radius = float(action.radius)
	_tint = Color.html(action.color)
	renew(global_position)
	_tick_at = player.clock
	z_index = 8
	if action.light_radius > 0:
		var emitter := PointLight2D.new()
		emitter.texture = radial
		emitter.texture_scale = float(action.light_radius) / 48.0
		emitter.color = _tint.lerp(Color.WHITE, 0.30)
		emitter.energy = 1.35
		add_child(emitter)

func renew(point: Vector2) -> void:
	global_position = point
	_expires = _player.clock + float(_action.ms) / 1000.0
	_follow_player()

func _follow_player() -> void:
	if _action.anchor == "player":
		global_position = _player.global_position - Vector2(0, 12)

func _physics_process(_delta: float) -> void:
	if _player.input_locked or _player.health <= 0.0:
		return
	_follow_player()
	var clock: float = _player.clock
	if not persistent and clock >= _expires:
		queue_free()
		return
	if clock >= _tick_at:
		_tick_at = clock + float(_action.every_ms) / 1000.0
		_flash_tick = 0.15
		_receive_tick.call(global_position, radius)

func _process(delta: float) -> void:
	_visual_clock += delta
	_flash_tick = maxf(0.0, _flash_tick - delta)
	_flash_hit = maxf(0.0, _flash_hit - delta)
	_phase = fposmod(_phase + delta * 3.3, TAU)
	queue_redraw()

func _draw() -> void:
	draw_circle(Vector2.ZERO, radius, Color(_tint, 0.065))
	draw_arc(Vector2.ZERO, radius, 0, TAU, 40, Color(_tint, 0.38), 1.0)
	var flame: bool = _action.style == "flame"
	var mist: bool = _action.style == "mist"
	for i in range(20):
		var a := _phase + TAU * float(i) / 20.0
		var direction := Vector2.from_angle(a)
		var flicker := sin(_phase * 2.3 + float(i) * 2.1)
		var point := (direction * (radius + flicker * 1.5)).round()
		var shade := _tint.lerp(Color("#fff3bc"), 0.27 + flicker * 0.18)
		if flame:
			draw_rect(Rect2(point - Vector2(1, 2 + absf(flicker) * 3.0), Vector2(3, 5.0)), shade)
			draw_rect(Rect2(point + Vector2(0, -2), Vector2(1, 2)), Color("#ffecd0"))
			if i % 3 == 0:
				draw_rect(Rect2(point + Vector2(-2, -7), Vector2.ONE), Color(shade, 0.65))
		elif mist:
			draw_circle(point, 3.0 + flicker, Color(shade, 0.30))
		else:
			draw_line(point - direction.orthogonal() * 3.0, point + direction.orthogonal() * 3.0, shade, 2.0)
	_draw_layers()


func _draw_layers() -> void:
	for layer in _action.get("layers", []):
		var sprite: Texture2D = _layer_images.get(layer.id)
		var spin := fposmod(deg_to_rad(float(layer.spin_deg_s)) * _visual_clock, TAU)
		var reach := radius * float(layer.radius_pct) * 0.01
		var flash := _flash_hit if layer.flash == "hit" else (_flash_tick if layer.flash == "tick" else 0.0)
		var tint := Color.html(layer.tint).lerp(Color.WHITE, flash * 4.0)
		var size := Vector2.ONE * float(layer.size) * (1.0 + flash * 1.6)
		var count := int(layer.count)
		for i in range(count):
			var point := (Vector2.from_angle(spin + TAU * float(i) / float(count)) * reach).round()
			if sprite != null:
				draw_texture_rect(sprite, Rect2((point - size * 0.5).round(), size.round()), false, tint)
			else:
				draw_rect(Rect2(point - Vector2.ONE, Vector2(3, 3)), tint)
