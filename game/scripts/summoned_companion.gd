extends Node2D

const FEATHERS := preload("res://assets/vfx/companion-feathers.png")
const FEATHER_SECONDS := 10.0 / 16.0

var spec: Dictionary
var _runner: CharacterBody2D
var _attack: Callable
var _clock := 0.0
var _cooldown := 0.15
var _flash := 0.0
var _target := Vector2.ZERO
var _accent := Color("#9de4ee")
var _glow: PointLight2D
var _icon: Texture2D
var sprite_id: Variant

func configure(player: CharacterBody2D, recipe: Dictionary, radial: Texture2D, attack: Callable) -> void:
	_runner = player
	spec = recipe
	_attack = attack
	global_position = _follow_point()
	z_index = 11
	if spec.components.has("glow"):
		var light: Dictionary = spec.components.glow
		_accent = Color.html(light.color)
		_glow = PointLight2D.new()
		_glow.texture = radial
		_glow.texture_scale = float(light.radius) / 48.0
		_glow.color = _accent.lerp(Color.WHITE, 0.30)
		_glow.energy = 1.25
		add_child(_glow)
	queue_redraw()

func set_icon(icon: Texture2D) -> void:
	_icon = icon
	queue_redraw()

func _follow_point() -> Vector2:
	if spec.appearance == "penguin":
		var fast := absf(_runner.velocity.x) >= 12.0
		var bob := absf(sin(_clock * 13.0)) * 2.0 if fast else 0.0
		return _runner.global_position + Vector2(-19 * _runner.facing, -8 - bob)
	return _runner.global_position + Vector2(-22 * _runner.facing, -31 + sin(_clock * 4.7) * 3.0)

func _physics_process(delta: float) -> void:
	if _runner.input_locked or is_queued_for_deletion():
		return
	_clock += delta
	_flash = maxf(0.0, _flash - delta)
	_cooldown = maxf(0.0, _cooldown - delta)
	var destination := _follow_point()
	if global_position.distance_to(destination) > 105.0:
		global_position = destination
		_flash = 0.0
	else:
		global_position = global_position.lerp(destination, minf(1.0, delta * 9.0))
	if _glow != null:
		_glow.energy = 1.24 + 0.10 * sin(_clock * 5.0) + _flash * 0.6
	if _cooldown <= 0.0 and spec.components.has("auto_attack"):
		var hit: Variant = _attack.call(global_position, spec.components)
		if hit != null:
			_target = hit
			_flash = FEATHER_SECONDS
			_cooldown = float(spec.components.auto_attack.interval_ms) / 1000.0
		else:
			_cooldown = 0.12
	queue_redraw()

func _draw() -> void:
	if spec.is_empty():
		return
	var dark := Color("#293647")
	var bright := _accent.lerp(Color.WHITE, 0.68)
	match spec.appearance:
		"angel":
			var flap := roundf(sin(_clock * 11.0) * 3.0)
			for sign_value in [-1, 1]:
				draw_set_transform(Vector2.ZERO, 0.0, Vector2(sign_value, 1))
				draw_colored_polygon(PackedVector2Array([Vector2(3, -3), Vector2(9, -9 + flap), Vector2(15, -7 + flap),
					Vector2(12, -2 + flap), Vector2(10, -3 + flap), Vector2(7, 3), Vector2(4, 4)]), bright)
				draw_line(Vector2(5, 1), Vector2(12, -5 + flap), _accent.darkened(0.25), 1.0)
			draw_set_transform(Vector2.ZERO)
			draw_rect(Rect2(-6, -13, 12, 1), _accent)
			draw_rect(Rect2(-3, -8, 6, 7), dark)
			draw_rect(Rect2(-2, -6, 4, 2), bright)
			draw_colored_polygon(PackedVector2Array([Vector2(-3, -2), Vector2(3, -2), Vector2(5, 8), Vector2(-5, 8)]), dark)
			draw_rect(Rect2(-2, -1, 4, 7), bright)
		"drone":
			draw_rect(Rect2(-8, -3, 16, 6), dark)
			draw_rect(Rect2(-5, -5, 10, 10), bright)
			draw_rect(Rect2(-3, -2, 6, 3), dark)
			draw_rect(Rect2(-2, -1, 4, 1), _accent)
			draw_rect(Rect2(-6, 5, 12, 1), _accent)
		"penguin":
			_draw_penguin()
		"atlas":
			if _icon != null:
				draw_texture(_icon, Vector2(-8, -8))
			else:
				draw_circle(Vector2.ZERO, 4.0, Color(_accent, 0.32))
		_:
			draw_colored_polygon(PackedVector2Array([Vector2(0,-9), Vector2(6,-1), Vector2(3,5), Vector2(0,8), Vector2(-3,5), Vector2(-6,-1)]), dark)
			draw_circle(Vector2(0,-1), 4.0, bright)
			draw_rect(Rect2(-2,-3,4,3), _accent)
	if _flash <= 0.0:
		return
	var elapsed := FEATHER_SECONDS - _flash
	var target := to_local(_target)
	if elapsed < 0.13:
		draw_line(Vector2.ZERO, target, Color(_accent, 0.45), 4.0)
		draw_line(Vector2.ZERO, target, bright, 1.0)
	if spec.appearance == "angel":
		var frame := mini(9, floori(elapsed * 16.0))
		var source := Rect2(frame % 5 * 80, floori(float(frame) / 5.0) * 80, 80, 80)
		draw_texture_rect_region(FEATHERS, Rect2(target - Vector2(40, 30), Vector2(80, 80)), source)

func _draw_penguin() -> void:
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(_runner.facing, 1))
	var black := Color("#202b3a")
	var charcoal := Color("#314457")
	var white := Color("#edf3ea")
	var orange := Color("#edaa57")
	draw_rect(Rect2(-5, 7, 10, 1), Color(0.05, 0.15, 0.19, 0.57))
	draw_rect(Rect2(-4, -7, 8, 13), black)
	draw_rect(Rect2(-3, -8, 6, 2), charcoal)
	draw_rect(Rect2(-5, -2, 10, 7), black)
	draw_rect(Rect2(-2, -3, 5, 8), white)
	draw_rect(Rect2(0, -5, 3, 4), white)
	draw_rect(Rect2(2, -5, 1, 1), black)
	draw_rect(Rect2(4, -3, 3, 2), orange)
	draw_rect(Rect2(-6, 0, 2, 4), charcoal)
	var stride := int(_clock * 13.0) % 2 if absf(_runner.velocity.x) > 12.0 else 0
	draw_rect(Rect2(-4 - stride, 6, 3, 2), orange)
	draw_rect(Rect2(1 + stride, 6, 4, 2), orange)
	draw_set_transform(Vector2.ZERO)
