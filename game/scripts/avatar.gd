extends CharacterBody2D

const RecipeBuffs := preload("res://scripts/recipe_buffs.gd")
var recipe_buffs := RecipeBuffs.new()

signal acted(action: StringName)

const RUN_SPEED := 132.0
const JUMP_SPEED := 250.0
const GRAVITY := 690.0
const DASH_SPEED := 350.0
const DASH_TIME := 0.118
const DASH_GUARD := 0.095
const DASH_BUFFER := 0.10
const BLADE_BUFFER := 0.11
const COYOTE_TIME := 0.09
const JUMP_BUFFER := 0.115
const JUMP_CORNER_CORRECTION := 4
const WALL_SLIDE_SPEED := 64.0
const WALL_JUMP_SPEED := 258.0
const WALL_PUSH_SPEED := 152.0
const WALL_PUSH_TIME := 0.11
const WALL_GRACE := 0.085
const PARRY_START := 0.024
const PARRY_END := 0.175
const GUARD_RECOIL_TIME := 0.09
const GUARD_RECOIL_SPEED := 86.0
const GUARD_IMPACT_POSE := 0.12
const GUARD_HAND := Vector2(7, -24)
const GUARD_ANGLE := 1.24
const ATTACK_START := 0.065
const ATTACK_END := 0.145

var facing := 1
var input_locked := false
var gravity_scale := 1.0
var speed_scale := 1.0
var buff_speed_scale := 1.0
var fall_scale := 1.0
var jump_scale := 1.0
var damage_reduction := 0.0
var max_health := 4
var health := 4.0
var shield_points := 0.0
var shield_until := 0.0
var air_jumps := 0
var unlimited_air_jumps := false
var invincible_until := 0.0
var extra_dash_guard := 0.0
var clock := 0.0
var guard_started := -20.0
var guard_window_start := PARRY_START
var guard_window_end := PARRY_END
var guard_recoil_left := 0.0
var guard_recoil_direction := 0.0
var guard_recoil_speed := GUARD_RECOIL_SPEED
var guard_recoil_duration := GUARD_RECOIL_TIME
var guard_impact_until := -20.0
var buff_jump_scale := 1.0
var attack_started := -20.0
var hurt_started := -20.0
var landed_at := -20.0
var landing_speed := 0.0
var dash_left := 0.0
var dash_available := true
var dash_buffer_left := 0.0
var attack_buffer_left := 0.0
var parry_buffer_left := 0.0
var dash_visual_until := -20.0
var jump_left := 0.0
var ground_grace := 0.0
var jumps_remaining := 0
var trail_clock := 0.0
var strikes_landed := false
var hit_stop := 0.0
var cut_started := false
var cut_step_left := 0.0
var wall_sliding := false
var wall_side := 0
var wall_grace_side := 0
var wall_grace_left := 0.0
var wall_push_left := 0.0
var wall_push_direction := 0
var last_kick_side := 0
var _jump_collision := KinematicCollision2D.new()

func _ready() -> void:
	collision_layer = 2
	collision_mask = 1
	floor_snap_length = 1.0
	var collision := CollisionShape2D.new()
	var body_shape := RectangleShape2D.new()
	body_shape.size = Vector2(12, 23)
	collision.shape = body_shape
	collision.position.y = -11.5
	add_child(collision)
	z_index = 10

func _physics_process(delta: float) -> void:
	if input_locked:
		return
	if hit_stop <= 0.0:
		jump_left = maxf(0.0, jump_left - delta)
		dash_buffer_left = maxf(0.0, dash_buffer_left - delta)
	if Input.is_action_just_pressed("attack"):
		attack_buffer_left = BLADE_BUFFER
	if Input.is_action_just_pressed("parry"):
		parry_buffer_left = BLADE_BUFFER
	if Input.is_action_just_pressed("dash"):
		dash_buffer_left = DASH_BUFFER
	if Input.is_action_just_pressed("jump"):
		jump_left = JUMP_BUFFER
	if hit_stop > 0.0:
		hit_stop = maxf(0.0, hit_stop - delta)
		return
	clock += delta
	_read_actions(delta)
	if attacking() and not cut_started:
		cut_started = true
		cut_step_left = 0.052
		acted.emit(&"draw_cut")
	var was_dashing := dash_left > 0.0
	if was_dashing:
		dash_left = maxf(0.0, dash_left - delta)
		velocity = Vector2(DASH_SPEED * facing, 0.0)
	else:
		_move_standard(delta)
		if guard_recoil_left > 0.0:
			velocity.x = guard_recoil_direction * guard_recoil_speed * (guard_recoil_left / guard_recoil_duration)
			guard_recoil_left = maxf(0.0, guard_recoil_left - delta)
	var grounded_before_move := is_on_floor()
	var dropping := not grounded_before_move and velocity.y > 105.0
	var drop_speed := velocity.y
	if velocity.y < 0.0:
		_correct_jump_corner(delta)
	move_and_slide()
	if dropping and is_on_floor():
		landed_at = clock
		landing_speed = drop_speed
		acted.emit(&"land")
	if not grounded_before_move and is_on_floor():
		acted.emit(&"ground_contact")
	_update_wall_contact()
	if is_on_wall():
		dash_left = 0.0
	if was_dashing and dash_left <= 0.0:
		var speed_limit := RUN_SPEED * speed_scale * buff_speed_scale
		velocity.x = clampf(velocity.x, -speed_limit, speed_limit)
		acted.emit(&"dash_end")
	if absf(velocity.x) > 10.0 and is_on_floor():
		trail_clock += delta * 12.5
	queue_redraw()

func _update_wall_contact() -> void:
	var slid := wall_sliding
	wall_side = 0
	wall_sliding = false
	if is_on_floor():
		last_kick_side = 0
		wall_grace_left = 0.0
		return
	if not is_on_wall_only() or absf(get_wall_normal().x) < 0.8:
		return
	wall_side = -1 if get_wall_normal().x > 0.0 else 1
	wall_grace_side = wall_side
	wall_grace_left = WALL_GRACE
	var direction := Input.get_axis("move_left", "move_right")
	wall_sliding = direction * wall_side > 0.05 and velocity.y > 0.0
	if wall_sliding:
		velocity.y = minf(velocity.y, WALL_SLIDE_SPEED)
		if not slid:
			acted.emit(&"wall_slide")

func can_wall_kick() -> bool:
	return not is_on_floor() and ground_grace <= 0.0 and wall_grace_left > 0.0 and last_kick_side != wall_grace_side

func _wall_kick() -> void:
	last_kick_side = wall_grace_side
	wall_push_direction = -wall_grace_side
	wall_push_left = WALL_PUSH_TIME
	wall_grace_left = 0.0
	wall_sliding = false
	jump_left = 0.0
	facing = wall_push_direction
	velocity = Vector2(wall_push_direction * WALL_PUSH_SPEED, -WALL_JUMP_SPEED * jump_scale * buff_jump_scale)
	acted.emit(&"wall_kick")
	acted.emit(&"jump")

func _correct_jump_corner(delta: float) -> void:
	var upward := Vector2(0.0, velocity.y * delta)
	if not test_move(global_transform, upward, _jump_collision) or _jump_collision.get_normal().y < 0.8:
		return
	var motion := velocity * delta
	for distance in range(1, JUMP_CORNER_CORRECTION + 1):
		for side in [facing, -facing]:
			var shift := Vector2(distance * side, 0.0)
			if test_move(global_transform, shift):
				continue
			if not test_move(global_transform.translated(shift), motion):
				global_position += shift
				return

func _read_actions(delta: float) -> void:
	wall_grace_left = maxf(0.0, wall_grace_left - delta)
	ground_grace = COYOTE_TIME if is_on_floor() else maxf(0.0, ground_grace - delta)
	if is_on_floor() and dash_left <= 0.0:
		dash_available = true
		jumps_remaining = air_jumps
	var direction := Input.get_axis("move_left", "move_right")
	if absf(direction) > 0.05 and dash_left <= 0.0 and wall_push_left <= 0.0 and guard_recoil_left <= 0.0 and clock - attack_started > ATTACK_END:
		facing = 1 if direction > 0.0 else -1
	if dash_buffer_left > 0.0 and dash_available and dash_left <= 0.0:
		dash_buffer_left = 0.0
		attack_buffer_left = 0.0
		parry_buffer_left = 0.0
		dash_available = false
		dash_visual_until = clock + DASH_TIME + 0.09
		dash_left = DASH_TIME
		guard_recoil_left = 0.0
		wall_push_left = 0.0
		wall_grace_left = 0.0
		guard_started = -20.0
		attack_started = -20.0
		cut_step_left = 0.0
		set_invincibility(DASH_GUARD + extra_dash_guard)
		acted.emit(&"dash")
	elif dash_left <= 0.0 and parry_buffer_left > 0.0 and clock - guard_started > 0.29:
		parry_buffer_left = 0.0
		attack_buffer_left = 0.0
		guard_started = clock
		attack_started = -20.0
		cut_step_left = 0.0
		acted.emit(&"parry")
	elif dash_left <= 0.0 and attack_buffer_left > 0.0 and clock - attack_started > 0.34:
		attack_buffer_left = 0.0
		parry_buffer_left = 0.0
		attack_started = clock
		guard_started = -20.0
		strikes_landed = false
		cut_started = false
		acted.emit(&"attack")
	attack_buffer_left = maxf(0.0, attack_buffer_left - delta)
	parry_buffer_left = maxf(0.0, parry_buffer_left - delta)

func _move_standard(delta: float) -> void:
	var direction := Input.get_axis("move_left", "move_right")
	var acceleration := 1900.0 if is_on_floor() else 1250.0
	if absf(direction) < 0.05:
		acceleration = 2400.0 if is_on_floor() else 850.0
	elif direction * velocity.x < -1.0:
		acceleration = 2600.0 if is_on_floor() else 1600.0
	velocity.x = move_toward(velocity.x, direction * RUN_SPEED * speed_scale * buff_speed_scale, acceleration * delta)
	if cut_step_left > 0.0:
		cut_step_left = maxf(0.0, cut_step_left - delta)
		velocity.x = facing * (176.0 if is_on_floor() else 123.0)
	if jump_left > 0.0 and can_wall_kick():
		_wall_kick()
	elif jump_left > 0.0 and (ground_grace > 0.0 or unlimited_air_jumps or jumps_remaining > 0):
		if ground_grace <= 0.0 and not unlimited_air_jumps:
			jumps_remaining -= 1
		ground_grace = 0.0
		jump_left = 0.0
		velocity.y = -JUMP_SPEED * jump_scale * buff_jump_scale
		acted.emit(&"jump")
	if wall_push_left > 0.0:
		wall_push_left = maxf(0.0, wall_push_left - delta)
		velocity.x = wall_push_direction * WALL_PUSH_SPEED
	if not is_on_floor() or velocity.y < 0.0:
		var gravity := GRAVITY
		if velocity.y < 0.0 and not Input.is_action_pressed("jump"):
			gravity *= 2.15
		elif velocity.y >= 0.0:
			gravity *= 1.32 * fall_scale
		elif absf(velocity.y) < 38.0:
			gravity *= 0.9
		velocity.y = minf(velocity.y + gravity * gravity_scale * delta, 430.0)

func recoil_from_projectile(direction: float, speed: float = GUARD_RECOIL_SPEED, duration: float = GUARD_RECOIL_TIME) -> void:
	guard_recoil_direction = signf(direction)
	guard_recoil_duration = duration
	guard_recoil_speed = speed
	guard_recoil_left = duration
	queue_redraw()

func guarding() -> bool:
	var elapsed := clock - guard_started
	return elapsed >= guard_window_start and elapsed <= guard_window_end

func register_guard_impact(world_y: float) -> Vector2:
	guard_impact_until = clock + GUARD_IMPACT_POSE
	var blade := Vector2.from_angle(GUARD_ANGLE)
	var height := to_local(Vector2(global_position.x, world_y)).y - GUARD_HAND.y
	var point := GUARD_HAND + blade * clampf(height / blade.y, 5.0, 24.0)
	queue_redraw()
	return to_global(Vector2(point.x * float(facing), point.y))

func attacking() -> bool:
	var elapsed := clock - attack_started
	return elapsed >= ATTACK_START and elapsed <= ATTACK_END and not strikes_landed

func set_invincibility(duration: float) -> void:
	invincible_until = maxf(invincible_until, clock + duration)

func apply_damage_shield(points: float, seconds: float) -> void:
	if clock >= shield_until or shield_points < points:
		shield_points = points
		shield_until = clock + seconds
	elif shield_points == points:
		shield_until = maxf(shield_until, clock + seconds)
	queue_redraw()

func modify_health(amount: float) -> void:
	health = clampf(health + amount, 0.0, float(max_health))

func hurt() -> bool:
	if clock < invincible_until or health <= 0 or recipe_buffs.magnitude("invulnerable", clock) > 0:
		return false
	var defense := float(recipe_buffs.magnitude("defense", clock)) * 0.15
	var damage := 1.0 - maxf(defense, damage_reduction)
	if clock < shield_until and shield_points > 0.0:
		var absorbed := minf(shield_points, damage)
		shield_points = maxf(0.0, shield_points - absorbed)
		damage -= absorbed
		acted.emit(&"shield_hit")
		if damage <= 0.0001:
			return false
	modify_health(-damage)
	hurt_started = clock
	set_invincibility(0.54)
	velocity.y = -94.0
	hit_stop = 0.055
	if health > 0.0:
		acted.emit(&"hurt_taken")
	return true

func reset_at(where: Vector2) -> void:
	recipe_buffs.clear()
	global_position = where
	velocity = Vector2.ZERO
	health = max_health
	shield_points = 0.0
	shield_until = 0.0
	dash_left = 0.0
	dash_available = true
	dash_buffer_left = 0.0
	attack_buffer_left = 0.0
	parry_buffer_left = 0.0
	dash_visual_until = -20.0
	jump_left = 0.0
	ground_grace = 0.0
	guard_started = -20.0
	attack_started = -20.0
	hurt_started = -20.0
	landed_at = -20.0
	landing_speed = 0.0
	guard_recoil_left = 0.0
	guard_impact_until = -20.0
	wall_side = 0
	wall_sliding = false
	wall_grace_left = 0.0
	wall_push_left = 0.0
	wall_push_direction = 0
	last_kick_side = 0
	hit_stop = 0.0
	cut_step_left = 0.0
	set_invincibility(0.65)

func pixel(box: Rect2, color: Color) -> void:
	draw_rect(box, color)

func _draw() -> void:
	if clock < shield_until and shield_points > 0.0:
		draw_arc(Vector2(0, -13), 16.0, -2.2, 2.2, 16, Color(0.30, 0.90, 0.85, 0.65), 1.0)
		draw_rect(Rect2(-2, -34, 4, 1), Color("#9beddf"))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(facing, 1.0))
	var ink := Color("#121526")
	var coat := Color("#393753")
	var sleeve := Color("#64566c")
	var trim := Color("#df705f")
	var visor := Color("#9ff4e8")
	# Deliberate silhouettes leave the hood and visor readable at speed.
	var dash_glow := clampf((dash_visual_until - clock) / 0.09, 0.0, 1.0)
	if dash_glow > 0.0:
		for i in range(2, 0, -1):
			var offset := -float(i) * 9.0
			var ghost := Color(0.34, 0.82, 0.80, dash_glow * (0.10 if i == 2 else 0.19))
			draw_rect(Rect2(offset - 5, -21, 10, 7), ghost)
			draw_rect(Rect2(offset - 6, -14, 12, 9), ghost)
			draw_rect(Rect2(offset - 6, -6, 4, 5), ghost)
			draw_rect(Rect2(offset + 2, -6, 4, 5), ghost)
			draw_rect(Rect2(offset + 1, -19, 6, 1), Color(0.68, 1.0, 0.94, ghost.a * 2.0))
	var pace := int(trail_clock) % 4
	var air := not is_on_floor()
	var attack_age := clock - attack_started
	var slash := attack_age >= 0.0 and attack_age < 0.32
	var guard_pressure := clampf((guard_impact_until - clock) / GUARD_IMPACT_POSE, 0.0, 1.0)
	var parry := clock - guard_started < guard_window_end + 0.015 or (guard_pressure > 0.0 and not slash and dash_left <= 0.0)
	var dash := dash_left > 0.0
	var bob := 1.0 if pace == 1 or pace == 3 else 0.0
	if absf(velocity.x) < 12.0 or air:
		bob = 0.0
	var lean := 2.0 if dash else (1.0 if absf(velocity.x) > 80.0 else 0.0)
	if parry and guard_pressure > 0.0:
		lean = -roundf(3.0 * guard_pressure)
		bob += roundf(2.0 * guard_pressure)
	var brace := wall_sliding and not dash
	if brace:
		lean = -2.0
	var landing := not air and clock - landed_at < 0.105
	if landing:
		bob += 1.0 if landing_speed < 170.0 else 3.0
	if slash:
		if attack_age < ATTACK_START:
			bob += 2.0
			lean -= 1.0
		elif attack_age < ATTACK_END + 0.035:
			lean += 3.0
	if clock - hurt_started < 0.11:
		coat = Color("#e4afaf")
		sleeve = Color("#f9d7d0")
	var rear_step := -4.0
	var front_step := 4.0
	var rear_up := 0.0
	var front_up := 0.0
	if brace:
		rear_step = -4.0
		front_step = 4.0
		rear_up = 2.0
		front_up = 6.0
	elif air:
		rear_step = -8.0 if velocity.y < 0.0 else -5.0
		front_step = 5.0 if velocity.y < 0.0 else 3.0
		rear_up = 4.0 if velocity.y < 0.0 else 1.0
		front_up = 2.0 if velocity.y < 0.0 else 4.0
	elif landing:
		rear_step = -7.0
		front_step = 6.0
	elif parry and guard_pressure > 0.0:
		rear_step = -7.0
		front_step = 5.0
	elif absf(velocity.x) >= 12.0:
		rear_step += [0.0, -3.0, 1.0, 4.0][pace]
		front_step += [0.0, 2.0, -1.0, -4.0][pace]
		rear_up = 1.0 if pace == 1 else 0.0
		front_up = 1.0 if pace == 3 else 0.0
	# Split coat tails and a moving scarf make velocity readable at pixel scale.
	var cloth := -3.0 if air or absf(velocity.x) > 40.0 else -1.0
	pixel(Rect2(-8 + lean + cloth, -12 + bob, 5, 5), ink)
	pixel(Rect2(-7 + lean + cloth, -11 + bob, 4, 3), coat)
	pixel(Rect2(-6 + lean, -14 + bob, 12, 7), ink)
	pixel(Rect2(rear_step, -8 - rear_up, 5, 7), ink)
	pixel(Rect2(front_step - 2, -8 - front_up, 4, 7), sleeve)
	pixel(Rect2(rear_step + 1, -5 - rear_up, 2, 3), Color("#566075"))
	pixel(Rect2(front_step - 1, -5 - front_up, 2, 3), Color("#9b8391"))
	pixel(Rect2(rear_step - 1, -3 - rear_up, 7, 2), Color("#272a43"))
	pixel(Rect2(front_step - 2, -3 - front_up, 6, 2), ink)
	pixel(Rect2(-6 + lean, -16 + bob, 10, 9), coat)
	pixel(Rect2(-6 + lean, -16 + bob, 3, 8), sleeve)
	pixel(Rect2(-3 + lean, -9 + bob, 9, 2), trim)
	pixel(Rect2(-6 + lean, -21 + bob, 12, 6), ink)
	pixel(Rect2(-4 + lean, -24 + bob, 9, 4), ink)
	pixel(Rect2(-4 + lean, -23 + bob, 7, 2), sleeve)
	pixel(Rect2(1 + lean, -20 + bob, 7, 2), visor)
	pixel(Rect2(3 + lean, -18 + bob, 3, 2), Color("#6c8592"))
	pixel(Rect2(-8 + lean, -15 + bob, 4, 2), trim)
	pixel(Rect2(-10 + lean + cloth, -16 + bob, 5, 1), Color("#a44753"))
	if brace and not slash and not parry:
		draw_line(Vector2(1, -14), Vector2(5, -19), sleeve, 3.0)
		pixel(Rect2(4, -20, 2, 3), Color("#efc8b4"))
	elif not slash and not parry:
		var arm_swing := (pace - 1) if not air and absf(velocity.x) > 12.0 else (-2 if air else 0)
		pixel(Rect2(3 + lean + arm_swing, -15 + bob, 3, 6), sleeve)
		pixel(Rect2(4 + lean + arm_swing, -10 + bob, 2, 2), Color("#d5aaa0"))
	# The scabbard stays at the hip throughout the draw and recovery.
	var mouth := Vector2(-2 + lean, -11 + bob)
	var sheath_tip := Vector2(-19 + lean, -4 + bob)
	draw_line(mouth, sheath_tip, ink, 4.0)
	draw_line(mouth + Vector2(0, -1), sheath_tip + Vector2(1, -1), Color("#777080"), 1.0)
	draw_line(mouth, mouth + Vector2(-2, 2), trim, 2.0)
	if slash:
		var hand: Vector2
		var angle: float
		if attack_age < ATTACK_START:
			# Crouched anticipation: hand reaches for the sheathed hilt.
			var t := attack_age / ATTACK_START
			hand = Vector2(3 + lean - t * 3, -13 + bob + t * 2)
			angle = -0.48
			draw_line(Vector2(1 + lean, -15 + bob), hand, sleeve, 3.0)
			draw_line(hand, hand + Vector2(5, -2), trim, 2.0)
		else:
			if attack_age < ATTACK_END:
				var t := (attack_age - ATTACK_START) / (ATTACK_END - ATTACK_START)
				hand = Vector2(2 + lean + t * 9, -12 + bob)
				angle = lerpf(0.09, -0.06, t)
			else:
				var t := clampf((attack_age - ATTACK_END) / 0.175, 0.0, 1.0)
				hand = Vector2(11 + lean, -12 + bob).lerp(Vector2(0 + lean, -11 + bob), t)
				angle = lerpf(-0.06, -0.48, t)
				draw_line(Vector2(1 + lean, -15 + bob), hand, sleeve, 3.0)
			_draw_katana(hand, angle)
			_draw_grip(hand, angle, lean, bob, sleeve)
			if attack_age < ATTACK_END + 0.05:
				var fade := 1.0 - clampf((attack_age - ATTACK_END) / 0.05, 0.0, 1.0)
				# Waist-high bands show a fast, level cut.
				draw_colored_polygon(PackedVector2Array([Vector2(5, -15), Vector2(43, -14), Vector2(38, -9), Vector2(8, -9)]), Color(0.97, 0.40, 0.37, 0.35 * fade))
				draw_line(Vector2(8, -12), Vector2(42, -12), Color(1.0, 0.83, 0.70, 0.9 * fade), 2.0)
				draw_line(Vector2(14, -9), Vector2(36, -9), Color(0.55, 0.94, 0.89, 0.7 * fade), 1.0)
	elif parry:
		var settle := clampf((clock - guard_started) / guard_window_start, 0.0, 1.0)
		var hand := Vector2(2, -15).lerp(GUARD_HAND, settle) + Vector2(lean, bob)
		var flex := guard_pressure * (0.30 + 0.16 * cos((1.0 - guard_pressure) * TAU))
		var angle := lerpf(0.2, GUARD_ANGLE, settle) + flex
		_draw_katana(hand, angle, guard_pressure * guard_pressure)
		_draw_grip(hand, angle, lean, bob, sleeve)
	else:
		draw_line(mouth, mouth + Vector2(5, -2), trim, 2.0)
	if dash:
		pixel(Rect2(-5 + lean, -24 + bob, 10, 1), Color("#7895a0"))
		pixel(Rect2(1 + lean, -20 + bob, 7, 2), Color("#c7fff2"))
		draw_line(Vector2(-11, -17), Vector2(-28, -17), visor, 1.0)
		draw_line(Vector2(-15, -10), Vector2(-38, -10), Color("#527988"), 2.0)

func _draw_katana(hand: Vector2, angle: float, flash: float = 0.0) -> void:
	var direction := Vector2.from_angle(angle)
	var normal := Vector2(-direction.y, direction.x)
	var guard := hand + direction * 4.0
	var shoulder := hand + direction * 20.0
	var tip := hand + direction * 28.0 - normal * 1.5
	# Dark grip, perpendicular guard, narrow blade and curved single cutting edge.
	draw_line(hand - direction * 3.0, guard, Color("#332d3d"), 2.0)
	draw_line(guard - normal * 3.0, guard + normal * 3.0, Color("#e29b77"), 2.0)
	draw_line(guard, shoulder, Color("#96aab1"), 2.0)
	draw_line(shoulder, tip, Color("#d6e2db"), 1.5)
	draw_line(guard - normal, tip, Color("#fff0d9").lerp(Color.WHITE, flash), 1.0 + flash)

func _draw_grip(hand: Vector2, angle: float, lean: float, bob: float, sleeve: Color) -> void:
	var direction := Vector2.from_angle(angle)
	var rear_hand := hand - direction * 2.5
	var front_hand := hand + direction * 1.0
	draw_line(Vector2(-3 + lean, -16 + bob), rear_hand, Color("#393753"), 3.0)
	draw_line(Vector2(2 + lean, -16 + bob), front_hand, sleeve, 3.0)
	draw_rect(Rect2(rear_hand.round() - Vector2(1, 1), Vector2(3, 3)), Color("#d5aaa0"))
	draw_rect(Rect2(front_hand.round() - Vector2(1, 1), Vector2(3, 3)), Color("#efc8b4"))
