extends Node2D

const Weather := preload("res://scripts/scene_weather.gd")
var environment: Dictionary = {}
var connected_to_world := false

const RecipeRuntime := preload("res://scripts/recipe_runtime.gd")
const ImpactSlow := preload("res://scripts/impact_slow.gd")
const CreatedLight := preload("res://scripts/created_light.gd")

signal finished(success: bool)
signal feedback(kind: String, where: Vector2)
signal enemy_struck(scope: Dictionary)

const LEFT := 16.0
const RIGHT := 464.0
const FLOOR := 210.0
const SPAWN_POINTS := [46.0, 108.0, 172.0, 236.0, 300.0, 364.0, 430.0]

var time_left := 0.0
var elapsed_time := 0.0
var collected := 0
var target_count := 0
var wave_number := 0
var wave_count := 0

var _runner: CharacterBody2D
var _waves: Array
var _enemies: Array[Dictionary] = []
var _shots: Array[Dictionary] = []
var _wave_delay := 0.45
var _slow := 0.0
var _live := true
var buff_resistance := 0.0
var recipes := RecipeRuntime.new()

func configure(spec: Dictionary, player: CharacterBody2D, radial: Texture2D) -> void:
	if recipes.snapshot().is_empty():
		recipes.restore([])
	_runner = player
	_waves = spec.waves
	wave_count = _waves.size()
	time_left = float(spec.seconds)
	for wave in _waves:
		target_count += int(wave.marksmen) + int(wave.rushers)
	if connected_to_world:
		_add_wall(Rect2(0, FLOOR, 480, 33))
	else:
		_add_wall(Rect2(LEFT - 8, -190, 8, 430))
		_add_wall(Rect2(RIGHT, -190, 8, 430))
		_add_wall(Rect2(LEFT, FLOOR, RIGHT - LEFT, 33))
	_add_lamp(radial, Vector2(103, 158), Color("#f0a076"))
	_add_lamp(radial, Vector2(379, 158), Color("#91baf8"))

func _add_lamp(radial: Texture2D, anchor: Vector2, tint: Color) -> void:
	var light := PointLight2D.new()
	light.texture = radial
	light.texture_scale = 1.8
	light.color = tint
	light.energy = 0.62
	light.position = anchor
	add_child(light)

func _add_wall(rect: Rect2) -> void:
	var body := StaticBody2D.new()
	var collider := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = rect.size
	collider.shape = shape
	body.position = rect.get_center()
	body.add_child(collider)
	add_child(body)

func spawn_position() -> Vector2:
	return to_global(Vector2(76, FLOOR - 3))

func right_bound() -> float:
	return to_global(Vector2(480, 0)).x

func world_exit() -> Vector2:
	return to_global(Vector2(480, FLOOR))

func restore_world_clearance() -> void:
	_live = false
	collected = target_count

func tick(delta: float, reach: float, damage: int, enemy_speed: float) -> void:
	if not _live:
		return
	elapsed_time += minf(delta, time_left)
	time_left = maxf(0.0, time_left - delta)
	if time_left <= 0.0 or _runner.health <= 0.0:
		_finish(false)
		return
	if _enemies.is_empty():
		_wave_delay -= delta
		if _wave_delay <= 0.0:
			_spawn_wave()
		queue_redraw()
		return
	_slow = maxf(0.0, _slow - delta)
	var step := delta * enemy_speed * (0.29 if _slow > 0.0 else 1.0)
	var player := to_local(_runner.global_position)
	_strike(player, reach, damage)
	if _enemies.is_empty():
		queue_redraw()
		return
	_update_shots(player, step)
	for enemy in _enemies:
		_update_enemy(enemy, player, step * enemy.impact_slow.speed(elapsed_time, _runner.clock), delta)
	queue_redraw()

func _spawn_wave() -> void:
	var wave: Dictionary = _waves[wave_number]
	var player_x := to_local(_runner.global_position).x
	var start_side := 1.0 if player_x < 240.0 else -1.0
	var remaining := SPAWN_POINTS.duplicate()
	for kind in ["marksmen", "rushers"]:
		for i in range(int(wave[kind])):
			var index := _enemies.size()
			var side := start_side if index % 2 == 0 else -start_side
			var x := _pick_spawn(remaining, player_x, side)
			remaining.erase(x)
			var marksman: bool = kind == "marksmen"
			var status := ImpactSlow.new()
			status.buffs.resistance = buff_resistance
			_enemies.append({"x": x, "marksman": marksman, "hp": 3 if marksman else 1,
				"cooldown": 0.71 + index * 0.34, "windup": 0.0, "direction": -1.0 if x > player_x else 1.0,
				"exposed": 0.0, "flash": 0.0, "impact_slow": status})
	wave_number += 1
	feedback.emit("ready", to_global(Vector2(240, FLOOR)))

func _pick_spawn(remaining: Array, player_x: float, side: float) -> float:
	var best := INF
	var selected := 0.0
	for point: float in remaining:
		var distance := point - player_x
		if absf(distance) < 74.0:
			continue
		var score := absf(absf(distance) - 126.0)
		if distance * side < 0.0:
			score += 70.0
		if score < best:
			best = score
			selected = point
	return selected

func _strike(player: Vector2, reach: float, damage: int) -> void:
	if not _runner.attacking() or absf(player.y - FLOOR) >= 26.0:
		return
	var nearest := reach
	var target := -1
	for i in range(_enemies.size()):
		var dx := float(_enemies[i].x) - player.x
		if absf(dx) < nearest and dx * _runner.facing >= -3.0:
			nearest = absf(dx)
			target = i
	if target < 0:
		return
	_runner.strikes_landed = true
	var enemy := _enemies[target]
	var executed := float(enemy.exposed) > 0.0
	feedback.emit("execute" if executed else "hit", to_global(Vector2(enemy.x, FLOOR - 16)))
	_damage_enemy(target, float(enemy.hp) if executed else damage)
	enemy_struck.emit(_buff_scope(enemy))

func _buff_scope(enemy: Dictionary) -> Dictionary:
	var state: RefCounted = enemy.impact_slow.buffs
	return {"state": state, "point": to_global(Vector2(enemy.x, FLOOR - 15.0)),
		"alive": func(): return _live and float(enemy.hp) > 0.0,
		"damage": func(amount: float):
			for index in range(_enemies.size()):
				if _enemies[index].impact_slow.buffs == state:
					_damage_enemy(index, amount)
					break}

func buff_targets() -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	if _live:
		for enemy in _enemies:
			targets.append(_buff_scope(enemy))
	return targets

func combat_targets() -> Array[Vector2]:
	var targets: Array[Vector2] = []
	if _live:
		for enemy in _enemies:
			targets.append(to_global(Vector2(enemy.x, FLOOR - 15.0)))
	return targets

func damage_area(origin: Vector2, radius: float, damage: float, visible: Callable) -> bool:
	if not _live:
		return false
	var reach := radius * radius
	var hit := false
	for index in range(_enemies.size() - 1, -1, -1):
		var enemy: Dictionary = _enemies[index]
		var point := to_global(Vector2(enemy.x, FLOOR - 15))
		if origin.distance_squared_to(point) <= reach and visible.call(origin, point):
			_damage_enemy(index, damage)
			feedback.emit("area_hit", point)
			hit = true
	queue_redraw()
	return hit

func hit_spawn(from: Vector2, to: Vector2, spec: Dictionary, on_hit: Callable = Callable()) -> Variant:
	if not _live:
		return null
	var start := to_local(from)
	var end := to_local(to)
	var nearest := INF
	var target := -1
	var hit_position := Vector2.ZERO
	for i in range(_enemies.size()):
		var bounds := Rect2(float(_enemies[i].x) - 13.0, FLOOR - 29.0, 26.0, 29.0)
		var contact: Variant = CreatedLight.flight_contact(start, end, bounds)
		if contact != null and start.distance_squared_to(contact) < nearest:
			nearest = start.distance_squared_to(contact)
			target = i
			hit_position = contact
	if target < 0:
		return null
	var enemy := _enemies[target]
	var status: ImpactSlow = enemy.impact_slow
	status.apply(spec.get("slow", {}), elapsed_time)
	var damage := int(spec.get("damage", 0))
	if damage > 0:
		_damage_enemy(target, damage)
	if on_hit.is_valid():
		on_hit.call(to_global(hit_position), func(slow): status.apply(slow, elapsed_time), _buff_scope(enemy))
	queue_redraw()
	return to_global(hit_position)

func _damage_enemy(target: int, damage: float) -> void:
	var enemy := _enemies[target]
	var vulnerability: int = enemy.impact_slow.buffs.magnitude("vulnerable", _runner.clock)
	enemy.hp = float(enemy.hp) - damage * (1.0 + float(vulnerability) * 0.20)
	enemy.flash = 0.1
	if enemy.hp > 0:
		return
	_enemies.remove_at(target)
	collected += 1
	if _enemies.is_empty():
		_shots.clear()
		_wave_delay = 0.7
		if wave_number == wave_count:
			_finish(true)

func _update_enemy(enemy: Dictionary, player: Vector2, step: float, delta: float) -> void:
	enemy.flash = maxf(0.0, float(enemy.flash) - delta)
	enemy.exposed = maxf(0.0, float(enemy.exposed) - delta)
	if enemy.exposed > 0.0:
		return
	if enemy.windup > 0.0:
		enemy.windup -= step
		if enemy.windup <= 0.0:
			var origin := Vector2(enemy.x, FLOOR - 15)
			if enemy.marksman:
				origin.x += float(enemy.direction) * 17.0
				_shots.append({"point": origin, "speed": float(enemy.direction) * 232.0,
					"source": enemy, "reflected": false})
				feedback.emit("shot", to_global(origin))
			elif absf(player.y - FLOOR) < 23.0 and absf(player.x - float(enemy.x)) <= 27.0 and (player.x - enemy.x) * enemy.direction >= -4.0:
				_threat(enemy, origin, player)
			enemy.cooldown = 1.08 if enemy.marksman else 0.58
		return
	var distance := player.x - float(enemy.x)
	enemy.direction = -1.0 if distance < 0.0 else 1.0
	enemy.cooldown -= step
	if not enemy.marksman and absf(distance) > 19.0:
		enemy.x = clampf(move_toward(enemy.x, player.x, step * 82.0), LEFT + 11.0, RIGHT - 11.0)
	if enemy.cooldown <= 0.0 and (enemy.marksman or absf(distance) <= 24.0):
		enemy.windup = 0.39 if enemy.marksman else 0.30
		feedback.emit("aim", to_global(Vector2(enemy.x, FLOOR - 24)))

func _update_shots(player: Vector2, step: float) -> void:
	var center := player + Vector2(0, -12)
	for i in range(_shots.size() - 1, -1, -1):
		var shot := _shots[i]
		var before: Vector2 = shot.point
		shot.point.x += float(shot.speed) * step * (2.0 if shot.reflected else 1.0)
		var start := minf(before.x, shot.point.x)
		var end := maxf(before.x, shot.point.x)
		if shot.reflected:
			if start <= float(shot.source.x) + 8.0 and end >= float(shot.source.x) - 8.0:
				feedback.emit("ricochet", to_global(shot.point))
				_shots.remove_at(i)
				continue
		elif absf(shot.point.y - center.y) < 13.0:
			var guard: bool = _runner.guarding() and (before.x - player.x) * _runner.facing > -6.0
			if guard and start <= player.x + 25.0 and end >= player.x - 25.0:
				_perfect(shot.source, shot.point, shot)
				continue
			if start <= player.x + 7.0 and end >= player.x - 7.0 and absf(shot.point.y - center.y) < 11.0:
				_hurt(center)
				_shots.remove_at(i)
				continue
		if shot.point.x < LEFT or shot.point.x > RIGHT:
			_shots.remove_at(i)

func _threat(enemy: Dictionary, point: Vector2, player: Vector2) -> void:
	if _runner.guarding() and (point.x - player.x) * _runner.facing >= -5.0:
		_perfect(enemy, point)
	else:
		_hurt(player + Vector2(0, -12))

func _hurt(point: Vector2) -> void:
	if _runner.hurt():
		feedback.emit("hurt", to_global(point))

func _perfect(enemy: Dictionary, point: Vector2, shot: Dictionary = {}) -> void:
	var timing := recipes.guard(_runner, shot)
	enemy.exposed = maxf(float(enemy.exposed), timing.expose)
	enemy.windup = 0.0
	enemy.cooldown = maxf(0.52, float(enemy.cooldown))
	_slow = maxf(_slow, timing.slow_time)
	feedback.emit("perfect", to_global(point))

func _finish(success: bool) -> void:
	_live = false
	finished.emit(success)

func _draw() -> void:
	if not connected_to_world and not environment.is_empty():
		Weather.backdrop(self, Rect2(-30, -65, 540, 420), environment.theme, Color.html(environment.accent))
	elif not connected_to_world:
		draw_rect(Rect2(-30, -60, 540, 380), Color("#172331"))
		for x in range(22, 460, 44):
			var height := 58 + (x * 17) % 80
			draw_rect(Rect2(x, 193 - height, 37, height + 10), Color("#233544"))
			for y in range(207 - height, 187, 18):
				draw_rect(Rect2(x + 7, y, 4, 3), Color("#406272"))
				draw_rect(Rect2(x + 23, y, 8, 3), Color("#34515c"))
	# Gantry above the deck. Leave the combat lane clear for tells.
	draw_rect(Rect2(16, 81, 448, 8), Color("#253744"))
	draw_rect(Rect2(16, 82, 448, 2), Color("#4d6574"))
	for x in range(22, 440, 25):
		draw_line(Vector2(x, 87), Vector2(x + 21, 65), Color("#2d4653"), 2)
	draw_rect(Rect2(17, 64, 446, 2), Color("#3b5564"))
	for x in [103, 379]:
		var tint := Color("#f7a579") if x == 103 else Color("#9fcbfc")
		draw_rect(Rect2(x - 2, 88, 4, 58), Color("#354656"))
		draw_rect(Rect2(x - 13, 140, 26, 9), Color("#314454"))
		draw_rect(Rect2(x - 10, 147, 20, 2), tint)
		draw_colored_polygon(PackedVector2Array([Vector2(x - 10, 149), Vector2(x + 10, 149),
			Vector2(x + 29, FLOOR), Vector2(x - 29, FLOOR)]), Color(tint, 0.08))
	var floor_left := 0.0 if connected_to_world else LEFT
	var floor_width := 480.0 if connected_to_world else RIGHT - LEFT
	draw_rect(Rect2(floor_left, FLOOR, floor_width, 42), Color("#2a3e4b"))
	draw_rect(Rect2(floor_left, FLOOR, floor_width, 3), Color("#849598"))
	for x in range(22, 460, 26):
		draw_rect(Rect2(x, 215, 12, 2), Color("#4c6270"))
	for x in [24, 426]:
		for offset in range(0, 26, 6):
			draw_line(Vector2(x + offset, 210), Vector2(x + offset + 3, 213), Color("#e5a65e"), 2)
	if not connected_to_world:
		for x in [LEFT - 5, RIGHT]:
			draw_rect(Rect2(x, 44, 5, 168), Color("#6a4e53"))
			for y in range(49, 207, 17):
				draw_rect(Rect2(x + 1, y, 2, 5), Color("#ba765e"))
	for shot in _shots:
		var point: Vector2 = shot.point.round()
		var shade := Color("#8dfaeb") if shot.reflected else Color("#ff895c")
		draw_line(point, point - Vector2(signf(shot.speed) * 17.0, 0), shade, 1.0)
		draw_rect(Rect2(point - Vector2(2, 1), Vector2(5, 2)), Color("#fff0c5"))
	for enemy in _enemies:
		_draw_enemy(enemy)

func _draw_enemy(enemy: Dictionary) -> void:
	var p := Vector2(roundf(enemy.x), FLOOR)
	var direction: float = enemy.direction
	var marksman: bool = enemy.marksman
	var shell := Color("#837a9c") if marksman else Color("#a66b66")
	var eye := Color("#ff9b7d")
	if enemy.exposed > 0.0:
		shell = Color("#649a94")
		eye = Color("#c9fff3")
	elif enemy.flash > 0.0 or enemy.windup > 0.0:
		eye = Color("#fff1aa")
		if enemy.flash > 0.0:
			shell = Color("#ffd1b7")
	var height := 27.0 if marksman else 21.0
	if enemy.impact_slow.speed(elapsed_time, _runner.clock) < 1.0:
		draw_line(p + Vector2(-10, 2), p + Vector2(10, 2), Color("#78e3ff"), 1.0)
		draw_rect(Rect2(p + Vector2(-14, -height + 4), Vector2(2, 3)), Color("#8acbff"))
		draw_rect(Rect2(p + Vector2(12, -height + 9), Vector2(2, 3)), Color("#8acbff"))
	draw_rect(Rect2(p + Vector2(-11, -height), Vector2(22, height - 5)), Color("#252338"))
	draw_rect(Rect2(p + Vector2(-8, -height - 2), Vector2(16, 12)), shell)
	draw_rect(Rect2(p + Vector2(-9, -5), Vector2(7, 4)), shell)
	draw_rect(Rect2(p + Vector2(3, -5), Vector2(7, 4)), shell)
	draw_rect(Rect2(p + Vector2(direction * 4.0 - 4, -height + 3), Vector2(8, 2)), eye)
	var tip := p + Vector2(direction * 17.0, -15)
	draw_line(p + Vector2(3 * direction, -14), tip, shell, 3)
	if enemy.windup > 0.0:
		if marksman:
			draw_line(tip, Vector2(RIGHT if direction > 0 else LEFT, tip.y), Color(1.0, 0.42, 0.36, 0.38), 1)
		else:
			draw_arc(p + Vector2(6 * direction, -13), 17, -1.15 if direction > 0 else 2.0,
				1.15 if direction > 0 else 4.3, 7, eye, 1)
	elif enemy.exposed > 0.0:
		draw_rect(Rect2(p + Vector2(-3, -height - 9), Vector2(6, 2)), eye)
