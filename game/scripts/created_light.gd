extends Node2D

signal flight_step(source: Node2D, from: Vector2, to: Vector2)
signal trap_scan(source: Node2D, center: Vector2)

var runner: CharacterBody2D
var recipe: Dictionary
var emitter: PointLight2D
var ornament: Sprite2D
var launch := Vector2.ZERO
var facing := 1.0
var age := 0.0
var scale_curve: Dictionary = {}
var tracked_radius := 44.0

static func radial_texture() -> Texture2D:
	const SIZE := 96
	var image := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	for y in range(SIZE):
		for x in range(SIZE):
			var distance := Vector2(x - 47.5, y - 47.5).length() / 47.5
			var alpha := pow(maxf(0.0, 1.0 - distance), 1.45)
			image.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))
	return ImageTexture.create_from_image(image)

static func flight_contact(from: Vector2, to: Vector2, bounds: Rect2) -> Variant:
	if from.y < bounds.position.y or from.y > bounds.end.y:
		return null
	if minf(from.x, to.x) > bounds.end.x or maxf(from.x, to.x) < bounds.position.x:
		return null
	return Vector2(clampf(from.x, bounds.position.x, bounds.end.x), from.y)

func configure(player: CharacterBody2D, spec: Dictionary, icon: Texture2D, radial: Texture2D, origin: Vector2) -> void:
	runner = player
	recipe = spec.duplicate()
	launch = origin
	facing = runner.facing
	global_position = origin
	z_index = 11
	tracked_radius = float(recipe.radius)
	emitter = PointLight2D.new()
	emitter.texture = radial
	emitter.enabled = float(recipe.radius) > 0.0
	emitter.color = Color.html(recipe.color).lerp(Color.WHITE, 0.35)
	emitter.energy = 2.3
	emitter.texture_scale = tracked_radius / 48.0
	add_child(emitter)
	ornament = Sprite2D.new()
	ornament.texture = icon
	ornament.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ornament.modulate = Color.WHITE
	if recipe.mode == "attached":
		ornament.scale = Vector2.ONE * 0.5
	elif recipe.mode == "trap":
		ornament.scale = Vector2.ONE * 0.65
	add_child(ornament)

func set_icon(icon: Texture2D) -> void:
	ornament.texture = icon

func set_scale_curve(start: float, finish: float, seconds: float) -> void:
	scale_curve = {"start": start, "finish": finish, "seconds": seconds}
	ornament.scale = Vector2.ONE * start
	queue_redraw()

func _physics_process(delta: float) -> void:
	if emitter == null or runner.input_locked or ((recipe.has("projectile_speed") or recipe.mode == "trap") and runner.hit_stop > 0.0):
		return
	age += delta
	var lifetime := float(recipe.duration)
	if lifetime > 0.0 and age >= lifetime:
		queue_free()
		return
	var anchored := false
	match String(recipe.mode):
		"follow":
			var near_player := runner.global_position + Vector2(-18 * runner.facing, -37 + sin(age * 4.0) * 5.0)
			position = near_player if position.distance_to(near_player) > 210.0 else position.lerp(near_player, minf(delta * 7.0, 1.0))
		"attached":
			position = runner.global_position + Vector2(-2 * runner.facing, -13)
		"placed", "trap":
			position = launch
			anchored = true
			if recipe.mode == "trap" and age >= float(recipe.arm_delay):
				trap_scan.emit(self, global_position)
		"flying":
			var speed := float(recipe.get("projectile_speed", 0.0))
			if speed > 0.0:
				var before := global_position
				global_position = launch + Vector2(age * speed * facing, 0.0)
				flight_step.emit(self, before, global_position)
			else:
				position = launch + Vector2(age * 156.0 * facing, sin(age * 15.0) * 2.0)
		"thrown":
			var fraction := clampf(age / 0.53, 0.0, 1.0)
			position = launch + Vector2(facing * fraction * 105.0, -sin(fraction * PI) * 37.0)
			anchored = fraction >= 1.0
	var still := anchored or absf(runner.velocity.x) < 7.0
	var target_radius: float = recipe.idle_radius if still else recipe.radius
	tracked_radius = move_toward(tracked_radius, target_radius, delta * 108.0)
	emitter.texture_scale = tracked_radius / 48.0
	if not scale_curve.is_empty():
		var progress := clampf(age / float(scale_curve.seconds), 0.0, 1.0)
		ornament.scale = Vector2.ONE * lerpf(scale_curve.start, scale_curve.finish, progress)
	if recipe.get("twinkle", false):
		var fade := clampf((lifetime - age) / 0.30, 0.0, 1.0)
		emitter.energy = (2.1 + sin(age * 11.0) * 0.34) * fade
		ornament.modulate.a = fade
	if recipe.radius <= 0:
		emitter.enabled = false
	queue_redraw()

func _draw() -> void:
	if emitter == null:
		return
	var tint := Color.html(recipe.color)
	if recipe.mode == "trap":
		var armed := age >= float(recipe.arm_delay)
		draw_rect(Rect2(-7, 2, 14, 4), Color("#26353f"))
		draw_line(Vector2(-5, 1), Vector2(5, 1), tint if armed else Color("#827c76"), 2.0)
		if armed:
			var span := float(recipe.trap_range)
			draw_line(Vector2(-span, 6), Vector2(span, 6), Color(tint, 0.38), 1.0)
	if recipe.has("projectile_speed"):
		draw_line(Vector2(-14 * facing, 0), Vector2.ZERO, Color(tint, 0.38), 3.0)
		draw_line(Vector2(-9 * facing, 0), Vector2.ZERO, tint, 1.0)
	if recipe.radius > 0:
		draw_circle(Vector2.ZERO, 6.0 + sin(age * 4.8), Color(tint, 0.24))
	if ornament.texture == null:
		draw_rect(Rect2(-3, -3, 6, 6), tint)
		draw_rect(Rect2(-1, -1, 2, 2), Color.WHITE)
