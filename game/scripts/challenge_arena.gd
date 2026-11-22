extends Node2D

const Weather := preload("res://scripts/scene_weather.gd")
var environment: Dictionary = {}
var connected_to_world := false
## Standalone timed beacon course. Place the arena, then call configure once.

signal finished(success: bool)
signal beacon_collected(where: Vector2)
signal rule_fired(effect: String, amount: int, where: Vector2)
signal bridge_deploying(where: Vector2)

const ENTRY_FLOOR := 210.0
const BRIDGE_SECONDS := 0.24
const SWITCH_OFFSET := Vector2(-16, -16)
const CONTROL_DISTANCE := 25.0

var time_left := 0.0
var elapsed_time := 0.0
var collected := 0
var target_count := 0
var platform_rects: Array[Rect2] = []
var blade_reach := 38.0

var _player: CharacterBody2D
var _beacons: Array[Dictionary] = []
var _platform_bodies: Array[AnimatableBody2D] = []
var _rules: Array[Dictionary] = []
var _destinations: Array[float] = []
var _motion: Array[Tween] = []
var _bridges: Dictionary = {}
var _climbing_platforms: Array[int] = []
var _extension_total := 0
var _live := false
var _built := false
var _emitted := false
var _end_x := 0.0
var _pulse := 0.0
var _foreground := Node2D.new()

func configure(spec: Dictionary, player: CharacterBody2D, radial: Texture2D) -> void:
	if _built or player == null:
		push_error("Challenge arena must be configured once with a player")
		return
	_built = true
	_player = player
	time_left = clampf(float(spec.get("seconds", 18)), 8.0, 28.0)
	var steps: Array = spec.get("steps", []) if spec.get("steps", []) is Array else []
	var start := Rect2(0, ENTRY_FLOOR, 90, 30)
	_add_platform(start)
	var edge := start.end.x
	var height := start.position.y
	for index in range(mini(steps.size(), 5)):
		if not steps[index] is Dictionary:
			continue
		var step: Dictionary = steps[index]
		var climb: bool = step.get("climb", false)
		var gap := clampi(int(step.get("gap", 30)), 20, 38 if climb else 49)
		var rise := clampi(int(step.get("rise", 0)), 34 if climb else -16, 46 if climb else 22)
		height = clampf(height - rise, 100.0, 238.0)
		var platform := Rect2(edge + gap, height, 68, rise + 14 if climb else 15)
		_add_platform(platform)
		if climb:
			_climbing_platforms.append(platform_rects.size() - 1)
		edge = platform.end.x
		var point := Vector2(platform.get_center().x, platform.position.y - 18)
		var light: PointLight2D
		if radial != null:
			light = PointLight2D.new()
			light.texture = radial
			light.texture_scale = 0.65
			light.color = Color("87deda")
			light.energy = 0.8
			light.position = point
			add_child(light)
		_beacons.append({"point": point, "active": true, "light": light})
	_end_x = edge + 76.0
	# Retain the platform-edge values for camera and wall placement by the caller.
	target_count = _beacons.size()
	var rules: Variant = spec.get("rules", [])
	if rules is Array:
		for rule in rules:
			if not rule is Dictionary:
				continue
			var after_value: Variant = rule.get("after")
			var effect: Variant = rule.get("effect")
			var amount_value: Variant = rule.get("amount")
			if not _whole_number(after_value) or not _whole_number(amount_value) or not effect is String:
				continue
			var after := int(after_value)
			var amount := int(amount_value)
			if after < 1 or after > target_count or effect not in ["extend_time", "shift_next"]:
				continue
			if effect == "shift_next" and after >= target_count:
				continue
			if effect == "extend_time" and (amount < 1 or amount > 4):
				continue
			if effect == "shift_next" and (amount == 0 or amount < -12 or amount > 12):
				continue
			_rules.append({"after": after, "effect": effect, "amount": amount, "fired": false})
	for bridge in spec.get("bridges", []):
		var index := int(bridge.at)
		if index >= 0 and index < target_count:
			_bridges[index] = {"activation": bridge.activation, "progress": -1.0}
	_foreground.z_index = 4
	_foreground.draw.connect(_draw_beacons)
	add_child(_foreground)
	_live = target_count > 0
	queue_redraw()
	if not _live:
		call_deferred("_finish", false)

func _whole_number(value: Variant) -> bool:
	return value is int or (value is float and is_finite(value) and floorf(value) == value)

func _add_platform(rect: Rect2) -> void:
	platform_rects.append(rect)
	_destinations.append(rect.position.y)
	_motion.append(null)
	var body := AnimatableBody2D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.position = rect.get_center()
	var collider := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = rect.size
	collider.shape = shape
	body.add_child(collider)
	add_child(body)
	_platform_bodies.append(body)

func spawn_position() -> Vector2:
	return to_global(Vector2(45, 207))

func right_bound() -> float:
	return to_global(Vector2(_end_x, 0)).x

func world_exit() -> Vector2:
	var final: Rect2 = platform_rects.back()
	return to_global(Vector2(final.end.x, final.position.y))

func restore_world_clearance() -> void:
	_live = false
	_emitted = true
	collected = target_count
	for index in range(_beacons.size()):
		var beacon: Dictionary = _beacons[index]
		beacon.active = false
		if is_instance_valid(beacon.light):
			beacon.light.queue_free()
		_fire_rules(index + 1, beacon.point)

func _physics_process(delta: float) -> void:
	if not _live:
		return
	elapsed_time += minf(delta, time_left)
	time_left = maxf(0.0, time_left - delta)
	if not is_instance_valid(_player) or to_local(_player.global_position).y > 305.0 or time_left <= 0.0:
		_finish(false)
		return
	_update_bridges(delta)
	var player_point := to_local(_player.global_position) + Vector2(0, -11)
	for index in range(_beacons.size()):
		var beacon: Dictionary = _beacons[index]
		if beacon.active and player_point.distance_to(beacon.point) <= 19.0:
			beacon.active = false
			collected += 1
			if is_instance_valid(beacon.light):
				beacon.light.queue_free()
			beacon_collected.emit(to_global(beacon.point))
			_fire_rules(index + 1, beacon.point)
	if collected >= target_count:
		_finish(true)

func _switch_position(index: int) -> Vector2:
	var rectangle := platform_rects[index]
	return rectangle.position + Vector2(rectangle.size.x, 0) + SWITCH_OFFSET

func _switch_in_range(activation: String, reach: float) -> int:
	var player := to_local(_player.global_position) - Vector2(0, 12)
	for index: int in _bridges:
		var entry: Dictionary = _bridges[index]
		if entry.activation != activation or entry.progress >= 0.0:
			continue
		var offset := _switch_position(index) - player
		if absf(offset.y) >= 22.0 or absf(offset.x) > reach:
			continue
		if activation == "strike" and offset.x * _player.facing < -3.0:
			continue
		return index
	return -1

func bridge_hint() -> String:
	if not _live:
		return ""
	if _switch_in_range("interact", CONTROL_DISTANCE) >= 0:
		return "E 展开桥面"
	if _switch_in_range("strike", blade_reach) >= 0:
		return "朝控制器按 J　斩开桥锁"
	return ""

func activate_bridge() -> bool:
	if not _live:
		return false
	return _deploy_bridge(_switch_in_range("interact", CONTROL_DISTANCE))

func _deploy_bridge(index: int) -> bool:
	if index < 0:
		return false
	_bridges[index].progress = 0.0
	bridge_deploying.emit(to_global(_switch_position(index)))
	return true

func _update_bridges(delta: float) -> void:
	if _bridges.is_empty():
		return
	if _player.attacking() and _deploy_bridge(_switch_in_range("strike", blade_reach)):
		_player.strikes_landed = true
	for index: int in _bridges:
		var entry: Dictionary = _bridges[index]
		if entry.progress < 0.0 or entry.progress >= 1.0:
			continue
		entry.progress = minf(1.0, float(entry.progress) + delta / BRIDGE_SECONDS)
		if entry.progress >= 1.0:
			var deck := _bridge_rect(index)
			var collider := CollisionShape2D.new()
			var shape := RectangleShape2D.new()
			shape.size = deck.size
			collider.shape = shape
			collider.position = deck.get_center() - platform_rects[index].get_center()
			collider.one_way_collision = true
			_platform_bodies[index].add_child(collider)
		queue_redraw()

func _bridge_rect(index: int) -> Rect2:
	var from := platform_rects[index]
	var next := platform_rects[index + 1]
	return Rect2(from.end.x - 1.0, from.position.y, next.position.x - from.end.x + 2.0, 7.0)

func _fire_rules(after: int, where: Vector2) -> void:
	for rule in _rules:
		if rule.fired or rule.after != after:
			continue
		rule.fired = true
		var effect: String = rule.effect
		var amount: int = rule.amount
		if effect == "extend_time":
			amount = mini(amount, 10 - _extension_total)
			_extension_total += amount
			time_left += amount
		else:
			# Beacon N maps to platform N; after N moves platform N+1.
			var platform_index := after + 1
			var old_y := platform_rects[platform_index].position.y
			var previous_target := _destinations[platform_index]
			var new_y := clampf(previous_target - amount, 100.0, 238.0)
			amount = int(round(previous_target - new_y))
			_destinations[platform_index] = new_y
			if is_instance_valid(_motion[platform_index]):
				_motion[platform_index].kill()
			var tween := create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
			_motion[platform_index] = tween
			tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
			tween.tween_method(_move_platform.bind(platform_index), old_y, new_y, 0.18)
		rule_fired.emit(effect, amount, to_global(where))

func _move_platform(y: float, platform_index: int) -> void:
	var rect := platform_rects[platform_index]
	rect.position.y = y
	platform_rects[platform_index] = rect
	_platform_bodies[platform_index].position = rect.get_center()
	var beacon: Dictionary = _beacons[platform_index - 1]
	beacon.point = Vector2(rect.get_center().x, y - 18)
	if is_instance_valid(beacon.light):
		beacon.light.position = beacon.point
	queue_redraw()
	_foreground.queue_redraw()

func _process(delta: float) -> void:
	if _live:
		_pulse += delta * 4.0
		_foreground.queue_redraw()

func _finish(success: bool) -> void:
	if not _built or _emitted:
		return
	_live = false
	_emitted = true
	finished.emit(success)

func _draw() -> void:
	if not connected_to_world and not environment.is_empty():
		Weather.backdrop(self, Rect2(-30, -65, _end_x + 80, 370), environment.theme, Color.html(environment.accent))
	elif not connected_to_world:
		# A quieter distant layer leaves the route's bright edges easy to read.
		draw_rect(Rect2(-30, -50, _end_x + 80, 340), Color("111d29"))
		draw_rect(Rect2(-30, 40, _end_x + 80, 136), Color("182938"))
		for i in range(int(_end_x / 95.0) + 2):
			var x := i * 95 - 15
			var h := 50 + i * 29 % 65
			draw_rect(Rect2(x, 176 - h, 70, h + 28), Color("203343"))
			draw_rect(Rect2(x + 4, 180 - h, 62, 2), Color("354c59"))
			for row in range(3):
				for col in range(3):
					if (i + col * 3 + row) % 4 != 0:
						draw_rect(Rect2(x + 10 + col * 18, 190 - h + row * 17, 5, 7), Color("3a5360"))
		draw_rect(Rect2(-30, 177, _end_x + 80, 28), Color(0.31, 0.43, 0.46, 0.12))
	# Repeated segmented lines suggest suspended rails, not walkable ground.
	for x in range(0, int(_end_x), 42):
		draw_rect(Rect2(x, 257, 27, 1), Color("35505c"))
		draw_rect(Rect2(x + 8, 265, 12, 1), Color("273f4c"))
	for rect in platform_rects:
		draw_rect(rect, Color("263a46"))
		draw_rect(Rect2(rect.position, Vector2(rect.size.x, 3)), Color("a4c4bd"))
		draw_rect(Rect2(rect.position + Vector2(0, 3), Vector2(rect.size.x, 3)), Color("131f2a"))
		for offset in range(8, int(rect.size.x) - 4, 20):
			draw_rect(Rect2(rect.position + Vector2(offset, 1), Vector2(8, 1)), Color("e0dbba"))
			draw_rect(Rect2(rect.position + Vector2(offset + 2, 8), Vector2(8, 2)), Color("3c5860"))
	for index in _climbing_platforms:
		var wall := platform_rects[index]
		draw_rect(Rect2(wall.position + Vector2(1, 6), Vector2(5, wall.size.y - 6)), Color("#465561"))
		for y in range(10, int(wall.size.y) - 3, 9):
			draw_rect(Rect2(wall.position + Vector2(2, y), Vector2(2, 4)), Color("#db9c76"))
	for index: int in _bridges:
		_draw_bridge(index)
	# The terminal is attached to the final platform, with its base on the deck.
	draw_rect(Rect2(15, 198, 22, 3), Color("577980"))
	var last: Rect2 = platform_rects.back()
	var terminal := Vector2(last.end.x - 22, last.position.y - 42)
	draw_rect(Rect2(terminal, Vector2(15, 42)), Color("233d49"))
	draw_rect(Rect2(terminal + Vector2(3, 5), Vector2(9, 25)), Color("101d29"))
	draw_rect(Rect2(terminal + Vector2(5, 10), Vector2(5, 2)), Color("7ed5ce"))
	draw_rect(Rect2(terminal + Vector2(5, 16), Vector2(4, 2)), Color("4d9f9e"))

func _draw_bridge(index: int) -> void:
	var entry: Dictionary = _bridges[index]
	var deck := _bridge_rect(index)
	var control := _switch_position(index)
	var online: bool = entry.progress >= 0.0
	var accent := Color("#ffad6b") if entry.activation == "strike" else Color("#94ecdf")
	draw_rect(Rect2(control - Vector2(5, 0), Vector2(10, 16)), Color("#203340"))
	draw_rect(Rect2(control - Vector2(4, 1), Vector2(8, 5)), accent if not online else Color("#699d95"))
	draw_rect(Rect2(control - Vector2(2, 0), Vector2(4, 2)), Color("#faf0d1"))
	draw_rect(Rect2(deck.end.x - 2, deck.position.y + 1, 2, 6), Color("#6d9092"))
	if not online:
		draw_line(deck.position + Vector2(0, 5), Vector2(deck.end.x, deck.position.y + 5),
			Color(accent, 0.22), 1.0)
		return
	deck.size.x = floorf(deck.size.x * float(entry.progress))
	draw_rect(deck, Color("#365661"))
	draw_rect(Rect2(deck.position, Vector2(deck.size.x, 2)), accent)
	for x in range(3, int(deck.size.x) - 3, 8):
		draw_rect(Rect2(deck.position + Vector2(x, 4), Vector2(4, 1)), Color("#77a3aa"))

func _draw_beacons() -> void:
	for beacon in _beacons:
		var point: Vector2 = beacon.point
		if not beacon.active:
			_foreground.draw_rect(Rect2(point + Vector2(-3, 11), Vector2(6, 2)), Color("526c6b"))
			continue
		var flicker := 1.0 + 0.12 * sin(_pulse + point.x * 0.03)
		_foreground.draw_circle(point, 9.0 * flicker, Color(0.38, 0.85, 0.82, 0.12))
		_foreground.draw_rect(Rect2(point + Vector2(-1, -10), Vector2(2, 20)), Color("3e8f92"))
		_foreground.draw_colored_polygon(PackedVector2Array([point + Vector2(0, -8), point + Vector2(6, 0), point + Vector2(0, 8), point + Vector2(-6, 0)]), Color("78d9d3"))
		_foreground.draw_colored_polygon(PackedVector2Array([point + Vector2(0, -5), point + Vector2(3, 0), point + Vector2(0, 5), point + Vector2(-3, 0)]), Color("f0f3dd"))
