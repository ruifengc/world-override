extends Node2D

signal creator_sync_finished

const Avatar := preload("res://scripts/avatar.gd")
const DistrictArt := preload("res://scripts/district_art.gd")
const CreatedPlatform := preload("res://scripts/created_platform.gd")
const SummonedCompanion := preload("res://scripts/summoned_companion.gd")
const CreatedLight := preload("res://scripts/created_light.gd")
const ScreenLight := preload("res://scripts/screen_light.gd")
const LightingRules := preload("res://scripts/lighting_rules.gd")
const RewriteRules := preload("res://scripts/rewrite_rules.gd")
const RecipeField := preload("res://scripts/recipe_field.gd")
const RecipePickup := preload("res://scripts/recipe_pickup.gd")
const RecipeRuntime := preload("res://scripts/recipe_runtime.gd")
const RewriteRuntime := preload("res://scripts/rewrite_runtime.gd")
const SaveStore := preload("res://scripts/save_store.gd")
const CreatorClient := preload("res://scripts/creator_client.gd")
const DistrictUi := preload("res://scripts/district_ui.gd")
const ImpactSlow := preload("res://scripts/impact_slow.gd")
const CombatArena := preload("res://scripts/combat_arena.gd")
const ExplorationRoom := preload("res://scripts/exploration_room.gd")
const WorldScenery := preload("res://scripts/world_scenery.gd")
const WorldExtension := preload("res://scripts/world_extension.gd")
const SceneWeather := preload("res://scripts/scene_weather.gd")
const ChallengeArena := preload("res://scripts/challenge_arena.gd")
const CUT_SHEET := preload("res://assets/vfx/district-cut.png")
const CUT_DURATION := 7.0 / 25.0

const ARENA_START := 1145.0
const ENEMY_POSITION := Vector2(1335, 220)
const EXIT_POSITION := 1490.0
const MAP_DOOR_X := 1560.0

var runner: CharacterBody2D
var lighting := LightingRules.new()
var rewrite_rules := RewriteRules.new()
var rewrites := RewriteRuntime.new()
var recipes := RecipeRuntime.new()
var pickups: Array[Node2D] = []
var recipe_fields := {}
var saves := SaveStore.new()
var creator := CreatorClient.new()
var hud := DistrictUi.new()
var radial: Texture2D
var companion: Node2D
var diy_rules: Array[Dictionary] = []
var diy_ready := {}
var paint: Node2D
var steel: Node2D
var ambient: CanvasModulate
var gate: StaticBody2D
var camera: Camera2D
var effects: AudioStreamPlayer
var guard_audio: AudioStreamPlayer
var sounds := {}
var lights: Array[Node2D] = []
var screen_lights := CanvasLayer.new()
var event_lights: Array[Node2D] = []
var star_icon: Texture2D
var light_effects: Array[Dictionary] = []
var projectile_effects := {}
var projectile_ready_at := 0.0
var platform_effects := {}
var platforms: Array[Node2D] = []
var platform_ready_at := 0.0
var sprites := {}
var pending_sprite_ids := {}
var run_id := ""
var creator_history: Array = []
var creator_trials: Array = []
var syncing_creator := false
var active_offer: Dictionary = {}
var last_offer: Variant
var last_request := {}
var request_busy := false
var invoke_generation := 0
var offline := false
var authenticated := false
var auth_attempt := 0
var combat_active := false
var enemy_health := 3.0
var enemy_impact_slow := ImpactSlow.new()
var shot_timer := 1.32
var slow_time := 0.0
var execution_time := 0.0
var hit_flash := 0.0
var impact_pause := 0.0
var camera_kick := 0.0
var camera_kick_direction := 0.0
var shot_recoil := 0.0
var aim_direction := -1.0
var aiming := false
var bullets: Array[Dictionary] = []
var sparks: Array[Dictionary] = []
var shockwaves: Array[Dictionary] = []
var cuts: Array[Dictionary] = []
var rng := RandomNumberGenerator.new()
var checkpoint := Vector2(76, 218)
var fight_notice := ""
var end_shown := false
var exit_seen := false
var challenge: Node2D
var active_challenge_id := ""
var active_attempt_id := ""
var challenge_title := ""
var challenge_stages: Array = []
var challenge_stage := 0
var challenge_elapsed := 0.0
var challenge_count := 0
var map_environment: Dictionary = {}
var latest_map_id := ""
var world := WorldExtension.new()
var scenery := WorldScenery.new()
var world_entrance: StaticBody2D
var incoming_challenges: Array[Dictionary] = []
var checking_deliveries := false
var challenge_rule_notice := ""
var challenge_rule_notice_left := 0.0
var challenge_return := Vector2.ZERO
var challenge_health := 4.0
var notice_for_challenge := ""
var notice_left := 0.0

func _ready() -> void:
	_register_input()
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	offline = "--offline" in OS.get_cmdline_user_args()
	saves.memory_only = "--fresh" in OS.get_cmdline_user_args()
	saves.load_game()
	exit_seen = bool(saves.data.get("exit_seen", false))
	run_id = saves.ensure_run_id()
	radial = CreatedLight.radial_texture()
	star_icon = _star_texture()
	var rectangles: Array[Rect2] = [
		Rect2(-24, 220, 230, 60), Rect2(238, 206, 158, 80), Rect2(427, 220, 261, 65),
		Rect2(716, 197, 110, 90), Rect2(853, 220, 809, 68), Rect2(955, 181, 73, 8),
		Rect2(1045, 150, 74, 8), Rect2(1430, 169, 91, 8)
	]
	for rectangle in rectangles:
		_make_surface(rectangle)
	_make_surface(Rect2(-24, -30, 24, 310))
	world_entrance = _make_surface(Rect2(1662, -330, 24, 665))

	var art := DistrictArt.new()
	add_child(art)
	ambient = CanvasModulate.new()
	ambient.color = Color("#404a60")
	add_child(ambient)
	runner = Avatar.new()
	add_child(runner)
	_restore_rewrites()
	_restore_checkpoint()
	runner.acted.connect(_action_feedback)

	camera = Camera2D.new()
	camera.position = Vector2(68, -78)
	camera.limit_left = 0
	camera.limit_right = 1662
	camera.limit_top = 0
	camera.limit_bottom = 270
	camera.position_smoothing_enabled = true
	camera.position_smoothing_speed = 9.0
	runner.add_child(camera)
	camera.make_current()
	art.configure(rectangles)
	add_child(scenery)
	scenery.configure(camera, rectangles)
	add_child(world)
	world.configure(runner, radial, recipes)
	world.room_finished.connect(_world_room_finished)
	_restore_world_maps()

	paint = Node2D.new()
	paint.z_index = 9
	add_child(paint)
	paint.draw.connect(_draw_gameplay)
	steel = Node2D.new()
	steel.z_index = 12
	var steel_material := CanvasItemMaterial.new()
	steel_material.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	steel.material = steel_material
	add_child(steel)
	steel.draw.connect(_draw_cuts)
	_add_fixed_light(Vector2(77, 191), Color("#c9956b"), 29.0, 0.45)
	_add_fixed_light(Vector2(515, 142), Color("#f29577"), 68.0, 1.1)
	for x in [660.0, 920.0, 1170.0, 1420.0, 1570.0]:
		_add_fixed_light(Vector2(x, 167), Color("#a6b0ed") if x < 1150 else Color("#f8838e"), 110.0, 0.42)

	if not bool(saves.data.get("opened", false)):
		gate = _make_surface(Rect2(181, 125, 11, 96))
	_make_audio()
	add_child(creator)
	screen_lights.layer = 1
	add_child(screen_lights)
	hud.layer = 2
	add_child(hud)
	hud.preview_requested.connect(_submit_offer)
	hud.confirm_requested.connect(_confirm_offer)
	hud.retry_requested.connect(_retry_offer)
	hud.fallback_requested.connect(_fallback_offer)
	hud.key_submitted.connect(_login)
	hud.offline_requested.connect(_enable_offline)
	hud.log_requested.connect(_fetch_creator_log)
	hud.closed.connect(_close_console)
	hud.restart_requested.connect(_restart)
	hud.menu_closed.connect(func(): runner.input_locked = end_shown)
	hud.restart_prompted.connect(func(): _report_state("restart_prompted"))
	hud.continue_requested.connect(_continue_exploring)
	hud.challenge_chosen.connect(_start_challenge)
	hud.challenge_list_closed.connect(func(): runner.input_locked = false)
	_update_challenge_inventory()
	var delivery_poll := Timer.new()
	delivery_poll.wait_time = 12.0
	delivery_poll.autostart = true
	delivery_poll.timeout.connect(_refresh_deliveries)
	add_child(delivery_poll)
	_restore_lights()
	_update_hud()
	_begin_session()

func _input(event: InputEvent) -> void:
	if not authenticated:
		return
	if event.is_action_pressed("ui_cancel") and not event.is_echo():
		_cancel_or_menu()
		get_viewport().set_input_as_handled()
		return
	if hud.console_open() or hud.menu_open():
		return
	if hud.challenge_list_open():
		if not event.is_echo() and event.is_action_pressed("challenge"):
			hud.close_challenge_list()
			get_viewport().set_input_as_handled()
		return
	if is_instance_valid(challenge):
		if challenge is ChallengeArena and event.is_action_pressed("rewrite") and not event.is_echo():
			if challenge.activate_bridge():
				get_viewport().set_input_as_handled()
		return
	if not world.active.is_empty() and not world.active.node is ExplorationRoom:
		if world.active.node is ChallengeArena and event.is_action_pressed("rewrite") and not event.is_echo():
			if world.active.node.activate_bridge():
				get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("challenge") and not event.is_echo() and not combat_active and not end_shown:
		_start_challenge()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("rewrite") and not event.is_echo() and not combat_active and not end_shown:
		if _at_map_door():
			_start_challenge(latest_map_id)
		else:
			_open_console()
		get_viewport().set_input_as_handled()

func _cancel_or_menu() -> void:
	if hud.menu_open():
		hud.close_menu()
	elif hud.console_open():
		hud.close_console()
	elif hud.challenge_list_open():
		hud.close_challenge_list()
	elif is_instance_valid(challenge):
		_finish_challenge(false)
	elif end_shown:
		_continue_exploring()
	else:
		_open_menu()

func _open_menu() -> void:
	if not authenticated or hud.console_open() or hud.challenge_list_open() or is_instance_valid(challenge) or end_shown:
		return
	runner.input_locked = true
	hud.show_menu()
	_report_state("menu_opened")

func _report_state(event: String) -> void:
	if offline or not authenticated:
		return
	creator.report_state(run_id, {
		"event": event, "stage": int(saves.data.stage), "opened": bool(saves.data.opened),
		"x": roundi(runner.global_position.x), "y": roundi(runner.global_position.y),
		"combat": combat_active, "locked": runner.input_locked, "ending": end_shown,
	})

func _physics_process(delta: float) -> void:
	if runner == null or not authenticated or hud.console_open() or hud.challenge_list_open() or hud.menu_open() or end_shown:
		world.pause()
		return
	if is_instance_valid(challenge):
		world.pause()
		challenge_rule_notice_left = maxf(0.0, challenge_rule_notice_left - delta)
		if challenge is CombatArena and impact_pause > 0.0:
			impact_pause = maxf(0.0, impact_pause - delta)
		else:
			_tick_rewrites(delta)
			if challenge is CombatArena:
				challenge.tick(delta, 38.0 + rewrites.count("attack_reach") * 8.0, 1 + rewrites.count("attack_power"), rewrites.enemy_speed())
		_update_visuals(delta)
		_update_hud()
		return
	notice_left = maxf(0.0, notice_left - delta)
	if impact_pause > 0.0:
		impact_pause = maxf(0.0, impact_pause - delta)
		_tick_camera(delta)
		paint.queue_redraw()
		steel.queue_redraw()
		return
	_tick_rewrites(delta)
	if _tick_world(delta):
		_update_visuals(delta)
		_update_hud()
		return
	if runner.global_position.y > 302.0:
		_respawn()
		return
	if int(saves.data.stage) < 1 and runner.position.x > 549:
		_save_checkpoint(1, Vector2(552, 217))
	if int(saves.data.stage) < 2 and runner.position.x > 1086:
		_save_checkpoint(2, Vector2(1088, 217))
	if enemy_health > 0 and runner.position.x >= ARENA_START and not combat_active:
		combat_active = true
		fight_notice = "等弹丸靠近，按 K 弹反，靠近按 J 接刀。"
		_play("ready")
	if combat_active:
		_update_combat(delta)
	if enemy_health <= 0 and runner.position.x > EXIT_POSITION and not exit_seen:
		end_shown = true
		runner.input_locked = true
		hud.show_end()
		_report_state("ending_opened")
	_update_visuals(delta)
	_update_hud()

func _tick_rewrites(delta: float) -> void:
	rewrites.tick(delta)
	_advance_recipe_buffs(runner.recipe_buffs, {})
	for enemy in _enemy_buff_targets():
		if enemy.alive.call():
			_advance_recipe_buffs(enemy.state, enemy)
	recipes.dispatch("interval", runner.clock, {}, _execute_recipe_action)
	runner.buff_speed_scale = 1.0 + float(maxi(rewrites.magnitude("haste"), runner.recipe_buffs.magnitude("haste", runner.clock))) * 0.16
	runner.buff_jump_scale = 1.0 + float(maxi(rewrites.magnitude("jump"), runner.recipe_buffs.magnitude("jump", runner.clock))) * 0.12

func _register_input() -> void:
	var actions := {
		"move_left": [KEY_A, KEY_LEFT], "move_right": [KEY_D, KEY_RIGHT],
		"jump": [KEY_SPACE, KEY_W], "dash": [KEY_SHIFT],
		"parry": [KEY_K], "attack": [KEY_J], "rewrite": [KEY_E, KEY_TAB],
		"challenge": [KEY_R],
	}
	var pad := {
		"move_left": JOY_BUTTON_DPAD_LEFT, "move_right": JOY_BUTTON_DPAD_RIGHT,
		"jump": JOY_BUTTON_A, "dash": JOY_BUTTON_X, "parry": JOY_BUTTON_LEFT_SHOULDER,
		"attack": JOY_BUTTON_B, "rewrite": JOY_BUTTON_Y,
		"challenge": JOY_BUTTON_RIGHT_SHOULDER,
	}
	for action in actions:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for code in actions[action]:
			var key_event := InputEventKey.new()
			key_event.physical_keycode = code
			InputMap.action_add_event(action, key_event)
		var pad_event := InputEventJoypadButton.new()
		pad_event.button_index = pad[action]
		InputMap.action_add_event(action, pad_event)
	for action in ["move_left", "move_right"]:
		var axis := InputEventJoypadMotion.new()
		axis.axis = JOY_AXIS_LEFT_X
		axis.axis_value = -1.0 if action == "move_left" else 1.0
		InputMap.action_add_event(action, axis)

func _make_surface(rectangle: Rect2) -> StaticBody2D:
	var body := StaticBody2D.new()
	var collider := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = rectangle.size
	collider.shape = shape
	body.position = rectangle.get_center()
	body.add_child(collider)
	add_child(body)
	return body

func _add_fixed_light(where: Vector2, color: Color, radius: float, energy: float) -> void:
	var light := PointLight2D.new()
	light.texture = radial
	light.position = where
	light.texture_scale = radius / 48.0
	light.color = color
	light.energy = energy
	add_child(light)

func _restore_checkpoint() -> void:
	match int(saves.data.stage):
		1: checkpoint = Vector2(552, 217)
		2: checkpoint = Vector2(1088, 217)
		3:
			checkpoint = Vector2(1434, 217)
			enemy_health = 0
	runner.reset_at(checkpoint)

func _save_checkpoint(stage: int, position: Vector2) -> void:
	var next: Dictionary = saves.data.duplicate(true)
	next.stage = stage
	if saves.update(next):
		checkpoint = position

func _respawn() -> void:
	bullets.clear()
	sparks.clear()
	shockwaves.clear()
	cuts.clear()
	slow_time = 0.0
	execution_time = 0.0
	shot_timer = 1.32
	aiming = false
	shot_recoil = 0.0
	impact_pause = 0.0
	camera_kick = 0.0
	rewrites.reset()
	recipes.reset()
	combat_active = false
	enemy_health = 0 if int(saves.data.stage) == 3 else 3
	fight_notice = ""
	runner.reset_at(checkpoint)
	for light in lights:
		if is_instance_valid(light):
			light.queue_free()
	lights.clear()
	_clear_event_lights()
	projectile_ready_at = 0.0
	platform_ready_at = 0.0
	enemy_impact_slow.clear()
	_restore_lights()
	camera.reset_smoothing()

func _update_combat(delta: float) -> void:
	slow_time = maxf(0.0, slow_time - delta)
	execution_time = maxf(0.0, execution_time - delta)
	var enemy_delta := delta * rewrites.enemy_speed() * (0.29 if slow_time > 0.0 else 1.0)
	if execution_time <= 0.0:
		shot_timer -= enemy_delta * enemy_impact_slow.speed(rewrites.clock, runner.clock)
		if shot_timer <= 0.36 and not aiming:
			aim_direction = -1.0 if runner.position.x < ENEMY_POSITION.x else 1.0
			aiming = true
			_play("aim")
		if shot_timer <= 0.0:
			_fire_projectile()
			shot_timer = 1.24
			aiming = false
	_update_projectiles(enemy_delta)

	var strike := ENEMY_POSITION - runner.position
	var reach := 38.0 + rewrites.count("attack_reach") * 8.0
	if runner.attacking() and absf(strike.x) < reach and absf(strike.y) < 26.0 and strike.x * runner.facing >= -3.0:
		runner.strikes_landed = true
		var executed := execution_time > 0.0
		var vulnerability: int = enemy_impact_slow.buffs.magnitude("vulnerable", runner.clock)
		enemy_health = 0 if executed else enemy_health - (1.0 + rewrites.count("attack_power")) * (1.0 + float(vulnerability) * 0.20)
		_impact(ENEMY_POSITION + Vector2(0, -19), Color("#ffb576"), 0.092 if executed else 0.046, 7.0 if executed else 3.0)
		_sparks_at(ENEMY_POSITION + Vector2(0, -18), Color("#ffe0a7"), 31 if executed else 15)
		_on_recipe_enemy_struck(_district_enemy_scope())
		_play("finish" if executed else "hit")
		hit_flash = 0.095 if executed else 0.05
		if enemy_health <= 0 and combat_active:
			_complete_fight()
	if runner.health <= 0:
		_respawn()

func _fire_projectile() -> void:
	var origin := ENEMY_POSITION + Vector2(aim_direction * 22.0, -15.0)
	bullets.append({"point": origin, "speed": aim_direction * 245.0, "reflected": false})
	shot_recoil = 0.12
	_sparks_at(origin, Color("#ff9a69"), 11)
	_play("shot")

func _update_projectiles(delta: float) -> void:
	for i in range(bullets.size() - 1, -1, -1):
		var shot: Dictionary = bullets[i]
		var before: Vector2 = shot.point
		var reflected: bool = shot.get("reflected", false)
		shot.point.x += float(shot.speed) * (delta if not reflected else delta * 2.0)
		var start := minf(before.x, shot.point.x)
		var end := maxf(before.x, shot.point.x)
		if reflected:
			if start <= ENEMY_POSITION.x + 8.0 and end >= ENEMY_POSITION.x - 8.0:
				_sparks_at(ENEMY_POSITION + Vector2(0, -16), Color("#84f0e7"), 13)
				bullets.remove_at(i)
			elif shot.point.x < 1060 or shot.point.x > 1645:
				bullets.remove_at(i)
			continue
		var center := runner.position + Vector2(0, -12)
		var facing_shot: bool = (before.x - center.x) * runner.facing > -6.0
		if runner.guarding() and facing_shot and start <= center.x + 26.0 and end >= center.x - 26.0 and absf(shot.point.y - center.y) < 13.0:
			_on_perfect_parry(shot.point, shot)
		elif start <= center.x + 7.0 and end >= center.x - 7.0 and absf(shot.point.y - center.y) < 11.0:
			if runner.hurt():
				_sparks_at(center, Color("#fa7b86"), 13)
				_play("hurt")
			bullets.remove_at(i)
		elif shot.point.x < 1060 or shot.point.x > 1645:
			bullets.remove_at(i)

func _on_perfect_parry(point: Vector2, shot: Dictionary = {}) -> void:
	var timing := recipes.guard(runner, shot)
	slow_time = maxf(slow_time, timing.slow_time)
	execution_time = maxf(execution_time, timing.expose)
	fight_notice = "完美弹反　靠近按 J 处决"
	rewrites.trigger("parry")
	_emit_event_lights("parry", point)
	_guard_contact_feedback(point)
	hit_flash = 0.075

func _complete_fight() -> void:
	combat_active = false
	bullets.clear()
	execution_time = 0.0
	fight_notice = ""
	var next: Dictionary = saves.data.duplicate(true)
	next.stage = 3
	next.balance = int(next.balance) + 24
	saves.update(next)
	_update_world_bounds()

func _update_visuals(delta: float) -> void:
	var target := Color("#404a60").lerp(Color("#b8b8cc"), smoothstep(474.0, 615.0, runner.position.x))
	ambient.color = ambient.color.lerp(target, minf(delta * 5.0, 1.0))
	hit_flash = maxf(0.0, hit_flash - delta)
	shot_recoil = maxf(0.0, shot_recoil - delta)
	_tick_camera(delta)
	for i in range(shockwaves.size() - 1, -1, -1):
		shockwaves[i].life -= delta
		if shockwaves[i].life <= 0.0:
			shockwaves.remove_at(i)
	for i in range(cuts.size() - 1, -1, -1):
		cuts[i].life -= delta
		if cuts[i].life <= 0.0:
			cuts.remove_at(i)
	for i in range(sparks.size() - 1, -1, -1):
		var spark: Dictionary = sparks[i]
		spark.life -= delta
		if spark.life <= 0.0:
			sparks.remove_at(i)
		else:
			spark.point += spark.velocity * delta
			spark.velocity.y += delta * 110.0
	paint.queue_redraw()
	steel.queue_redraw()

func _draw_cuts() -> void:
	for cut in cuts:
		var frame := clampi(floori((CUT_DURATION - float(cut.life)) * 25.0), 0, 6)
		var row := floori(float(frame) / 3.0)
		var source := Rect2((frame % 3) * 96, row * 48, 96, 48)
		steel.draw_set_transform(Vector2(cut.point).round(), 0.0, Vector2(float(cut.facing) * float(cut.scale), 1.0))
		steel.draw_texture_rect_region(CUT_SHEET, Rect2(-16, -24, 96, 48), source)
	steel.draw_set_transform(Vector2.ZERO)
	for burst in shockwaves:
		if not burst.has("guard_side"):
			continue
		var point: Vector2 = burst.point.round()
		var side: float = burst.guard_side
		var strength := clampf((float(burst.life) - 0.05) / 0.12, 0.0, 1.0)
		var radius := lerpf(20.0, 8.0, strength)
		var blade_light := Color("#eafff5")
		var flare := Color("#ffe399")
		steel.draw_line(point, (point + Vector2(side * radius, -radius * 0.55)).round(), Color(flare, strength), 2.0)
		steel.draw_line(point, (point + Vector2(side * radius * 0.8, radius * 0.26)).round(), Color(flare, strength), 1.0)
		steel.draw_line(point - Vector2(0, 4), point + Vector2(0, 4), Color(blade_light, strength), 2.0)
		steel.draw_rect(Rect2(point - Vector2(2, 1), Vector2(5, 3)), Color(blade_light, strength))

func _draw_gameplay() -> void:
	if not latest_map_id.is_empty() and int(saves.data.stage) == 3:
		var door := Vector2(MAP_DOOR_X, 220)
		paint.draw_rect(Rect2(door - Vector2(14, 43), Vector2(28, 43)), Color("#1f3441"))
		paint.draw_rect(Rect2(door - Vector2(9, 37), Vector2(18, 37)), Color("#122532"))
		paint.draw_rect(Rect2(door - Vector2(11, 39), Vector2(22, 2)), Color("#9ef0df"))
		paint.draw_line(door - Vector2(6, 19), door + Vector2(6, -19), Color("#9ef0df"))
	if is_instance_valid(gate):
		paint.draw_rect(Rect2(181, 126, 11, 95), Color("#6d535d"))
		paint.draw_rect(Rect2(184, 128, 2, 92), Color("#e78569"))
		for offset in range(134, 218, 11):
			paint.draw_rect(Rect2(188, offset, 4, 3), Color("#997157"))
	if enemy_health > 0:
		_draw_enemy()
	for shot in bullets:
		var start: Vector2 = shot.point
		var reflected: bool = shot.get("reflected", false)
		var shade := Color("#83f6ea") if reflected else Color("#ff7955")
		paint.draw_line(start.round(), (start - Vector2(signf(shot.speed) * 21.0, 0.0)).round(), Color(shade, 0.35), 3.0)
		paint.draw_line(start.round(), (start - Vector2(signf(shot.speed) * 13.0, 0.0)).round(), shade, 1.0)
		paint.draw_rect(Rect2(start.round() - Vector2(2, 1), Vector2(5, 2)), Color("#fff2c9"))
	for wave in shockwaves:
		var progress := 1.0 - float(wave.life) / 0.17
		var center: Vector2 = wave.point
		var tint := Color(wave.tint, 1.0 - progress)
		var radius := lerpf(4.0, float(wave.radius), progress)
		paint.draw_arc(center, radius, -2.2, 0.8, 8, tint, 1.0)
		var diagonal := Vector2(radius * 0.9, -radius * 0.57)
		paint.draw_line(center - diagonal, center + diagonal, tint, 1.0 + float(progress < 0.20))
		if progress < 0.16:
			paint.draw_line(center - Vector2(0, 5), center + Vector2(0, 5), Color("#fff9e9"), 1.0)
	for spark in sparks:
		var point: Vector2 = spark.point
		paint.draw_rect(Rect2(point.round(), Vector2(spark.size, 1)), Color(spark.tint, minf(1.0, spark.life * 7.0)))

func _draw_enemy() -> void:
	var base := ENEMY_POSITION - Vector2(aim_direction * roundf(shot_recoil * 37.0), 0.0)
	var shell := Color("#575064")
	var face := Color("#ff827d")
	var charge := combat_active and aiming and execution_time <= 0.0
	if charge:
		face = Color("#fff2ae")
	if execution_time > 0.0:
		shell = Color("#527c80")
		face = Color("#c7fff6")
	elif hit_flash > 0.0:
		shell = Color("#f2ad9a")
	paint.draw_rect(Rect2(base + Vector2(-14, -17), Vector2(29, 12)), Color("#252337"))
	paint.draw_rect(Rect2(base + Vector2(-11, -27), Vector2(22, 17)), shell)
	paint.draw_rect(Rect2(base + Vector2(-8, -29), Vector2(16, 3)), Color("#898092"))
	paint.draw_rect(Rect2(base + Vector2(-9, -23), Vector2(18, 5)), Color("#302b45"))
	paint.draw_rect(Rect2(base + Vector2(-7, -22), Vector2(13, 2)), face)
	paint.draw_rect(Rect2(base + Vector2(-13, -6), Vector2(9, 5)), shell)
	paint.draw_rect(Rect2(base + Vector2(5, -6), Vector2(10, 5)), shell)
	if enemy_impact_slow.speed(rewrites.clock, runner.clock) < 1.0:
		paint.draw_line(base + Vector2(-13, 1), base + Vector2(13, 1), Color("#78e3ff"), 1.0)
		paint.draw_rect(Rect2(base + Vector2(-15, -26), Vector2(2, 3)), Color("#8acbff"))
	var direction := aim_direction if aiming or shot_recoil > 0.0 else (-1.0 if runner.position.x < base.x else 1.0)
	var muzzle := base + Vector2(direction * 22.0, -15.0)
	paint.draw_rect(Rect2(base + Vector2(direction * 15.0 - 10, -17), Vector2(20, 5)), Color("#272938"))
	if charge:
		var guide := muzzle + Vector2(direction * 118.0, 0.0)
		paint.draw_line(muzzle, guide, Color(1.0, 0.33, 0.27, lerpf(0.22, 0.56, 1.0 - shot_timer / 0.36)), 1.0)
		paint.draw_rect(Rect2(muzzle - Vector2(2, 1), Vector2(4, 3)), face)
	if shot_recoil > 0.073:
		paint.draw_line(muzzle - Vector2(0, 4), muzzle + Vector2(0, 4), Color("#ffa76c"), 2.0)
		paint.draw_line(muzzle, muzzle + Vector2(direction * 11.0, 0.0), Color("#fff2ba"), 2.0)
	if execution_time > 0.0:
		paint.draw_rect(Rect2(base + Vector2(-3, -38), Vector2(6, 3)), face)
		paint.draw_rect(Rect2(base + Vector2(-1, -35), Vector2(2, 2)), face)

func _sparks_at(point: Vector2, tint: Color, amount: int) -> void:
	for i in range(amount):
		var speed := rng.randf_range(22.0, 126.0)
		var velocity := Vector2.from_angle(rng.randf_range(TAU * 0.5, TAU)) * speed
		sparks.append({"point": point, "velocity": velocity, "tint": tint, "life": rng.randf_range(0.09, 0.29), "size": rng.randi_range(1, 3)})

func _impact(point: Vector2, tint: Color, pause: float, kick: float, direction: float = 0.0) -> void:
	impact_pause = maxf(impact_pause, pause)
	runner.hit_stop = maxf(runner.hit_stop, pause)
	if kick >= camera_kick:
		camera_kick = kick
		camera_kick_direction = direction
	shockwaves.append({"point": point, "tint": tint, "life": 0.17, "radius": 12.0 + kick * 3.0})

func _guard_contact_feedback(incoming: Vector2) -> void:
	var point: Vector2 = runner.register_guard_impact(incoming.y)
	var side := float(runner.facing)
	_impact(point, Color("#a2fff0"), 0.046, 5.7, -side)
	shockwaves.back()["guard_side"] = side
	for i in range(19):
		var direction := Vector2(side, rng.randf_range(-1.35, 0.40)).normalized()
		var tint := Color("#fff1b7") if i % 3 != 0 else Color("#9fefeb")
		sparks.append({"point": point, "velocity": direction * rng.randf_range(60.0, 182.0),
			"tint": tint, "life": rng.randf_range(0.09, 0.23), "size": rng.randi_range(1, 3)})
	guard_audio.play()

func _tick_camera(delta: float) -> void:
	camera_kick = move_toward(camera_kick, 0.0, delta * 39.0)
	if camera_kick > 0.0:
		var jitter := Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.6, 0.6))
		if camera_kick_direction != 0.0:
			jitter = jitter * 0.3 + Vector2(camera_kick_direction * 0.73, 0.0)
		camera.offset = jitter * camera_kick
	else:
		camera.offset = Vector2.ZERO

func _make_audio() -> void:
	effects = AudioStreamPlayer.new()
	effects.max_polyphony = 6
	effects.volume_db = -14.0
	add_child(effects)
	guard_audio = AudioStreamPlayer.new()
	guard_audio.stream = _steel_contact()
	guard_audio.volume_db = -8.5
	guard_audio.max_polyphony = 2
	add_child(guard_audio)
	sounds = {
		"dash": _sound(175.0, -98.0, 0.16, 0.34), "attack": _sound(670.0, -270.0, 0.059, 0.13),
		"draw_cut": _sound(335.0, -250.0, 0.15, 0.53),
		"parry": _sound(510.0, -290.0, 0.07, 0.41),
		"shield_hit": _sound(730.0, -170.0, 0.11, 0.20),
		"shot": _sound(195.0, -121.0, 0.11, 0.4), "hit": _sound(145.0, -80.0, 0.17, 0.42),
		"finish": _sound(84.0, -53.0, 0.33, 0.30), "hurt": _sound(128.0, -70.0, 0.16, 0.58),
		"ready": _sound(190.0, 112.0, 0.23, 0.05), "light": _sound(305.0, 480.0, 0.33, 0.04),
		"aim": _sound(530.0, 260.0, 0.14, 0.08), "jump": _sound(225.0, 105.0, 0.09, 0.12),
		"wall_slide": _sound(230.0, -90.0, 0.10, 0.62),
		"wall_kick": _sound(143.0, 175.0, 0.105, 0.46),
		"land": _sound(106.0, -57.0, 0.10, 0.26),
	}

func _steel_contact() -> AudioStreamWAV:
	const RATE := 32000
	const LENGTH := 0.24
	const MODES := [812.0, 1471.0, 2317.0, 3139.0, 4513.0]
	const WEIGHT := [0.18, 0.26, 0.16, 0.12, 0.08]
	var clip := AudioStreamWAV.new()
	clip.mix_rate = RATE
	clip.format = AudioStreamWAV.FORMAT_16_BITS
	var pcm := PackedByteArray()
	var count := roundi(RATE * LENGTH)
	pcm.resize(count * 2)
	var noise := RandomNumberGenerator.new()
	noise.seed = 641
	var previous := 0.0
	for i in range(count):
		var t := float(i) / RATE
		var sample := noise.randf_range(-1.0, 1.0)
		var contact := (sample - previous) * 0.37 * exp(-t * 385.0)
		previous = sample
		var body := sin(TAU * (218.0 * t - 355.0 * t * t)) * 0.44 * exp(-t * 64.0)
		var ring := 0.0
		for mode in range(MODES.size()):
			ring += sin(TAU * MODES[mode] * t) * WEIGHT[mode] * exp(-t * (23.0 + mode * 16.0))
		var echo := maxf(0.0, t - 0.018)
		ring += sin(TAU * 2683.0 * echo) * 0.14 * exp(-echo * 94.0)
		var envelope := minf(1.0, t * 2200.0) * minf(1.0, (LENGTH - t) * 120.0)
		pcm.encode_s16(i * 2, roundi(tanh((contact + body + ring) * 1.15) * envelope * 31000.0))
	clip.data = pcm
	return clip

func _sound(frequency: float, slide: float, length: float, noise: float) -> AudioStreamWAV:
	const RATE := 22050
	var clip := AudioStreamWAV.new()
	clip.mix_rate = RATE
	clip.format = AudioStreamWAV.FORMAT_16_BITS
	var count := roundi(length * RATE)
	var pcm := PackedByteArray()
	pcm.resize(count * 2)
	var phase := 0.0
	for i in range(count):
		var percent := float(i) / float(count)
		phase += (frequency + slide * percent) * TAU / RATE
		var content := sin(phase) * (1.0 - noise) + rng.randf_range(-noise, noise)
		content += sin(phase * 0.46) * noise * 0.52 + sin(phase * 2.17) * 0.12 * (1.0 - percent)
		var envelope := minf(percent * 33.0, 1.0) * pow(1.0 - percent, 2.0)
		pcm.encode_s16(i * 2, roundi(content * envelope * 26000.0))
	clip.data = pcm
	return clip

func _action_feedback(action: StringName) -> void:
	_play(action)
	if action == &"shield_hit":
		_sparks_at(runner.global_position - Vector2(0, 13), Color("#85efdb"), 11)
	elif action == &"dash":
		rewrites.trigger("dash")
		_sparks_at(runner.position + Vector2(0, -9), Color("#76b7c2"), 6)
	elif action == &"land":
		var puff := 9 if runner.landing_speed >= 170.0 else 4
		_sparks_at(runner.position + Vector2(0, -1), Color(0.62, 0.72, 0.74, 0.46), puff)
	elif action in [&"wall_slide", &"wall_kick"]:
		var side: int = runner.wall_side if action == &"wall_slide" else runner.last_kick_side
		_sparks_at(runner.position + Vector2(side * 6, -8), Color("#a5d2d4"), 4 if action == &"wall_slide" else 8)
	elif action == &"draw_cut":
		cuts.append({"point": runner.position + Vector2(4 * runner.facing, -13), "life": CUT_DURATION, "facing": runner.facing, "scale": 1.0 + rewrites.count("attack_reach") * 0.13})
		steel.queue_redraw()
		_sparks_at(runner.position + Vector2(-3 * runner.facing, -12), Color("#efa574"), 4)
		_emit_event_lights("attack")
	if action in [&"jump", &"dash", &"dash_end", &"shield_hit", &"wall_kick", &"hurt_taken", &"ground_contact"]:
		var event := {"hurt_taken": "hurt", "ground_contact": "land"}.get(String(action), String(action)) as String
		_emit_event_lights(event)
	if action == &"jump":
		_try_platform("jump")
	elif action == &"dash_end":
		_try_platform("dash")

func _play(name: StringName) -> void:
	if sounds.has(name):
		effects.stream = sounds[name]
		effects.play()

func _update_hud() -> void:
	var goal := "找到能照亮通道的东西"
	var hint := "A / D 移动   空格 跳跃   E 规则骇入"
	if int(saves.data.stage) == 3:
		goal = "巡逻执行机已停机" if exit_seen else "前往出口"
		hint = "E 规则骇入" if exit_seen else "通道认证解除"
	elif combat_active:
		goal = "击败巡逻执行机"
		hint = fight_notice if execution_time > 0.0 else "J 出刀   K 弹反   Shift 冲刺"
	elif saves.data.opened:
		goal = "穿过维护通道" if int(saves.data.stage) == 0 else "穿过封锁街面"
		hint = "空格 跳跃   Shift 空中冲刺   E 规则骇入"
	if is_instance_valid(challenge):
		var timer_title := challenge_title
		if challenge_stages.size() > 1:
			timer_title = "%d/%d %s" % [challenge_stage + 1, challenge_stages.size(), challenge_stages[challenge_stage].name]
		if challenge is CombatArena:
			goal = "%s　波次 %d/%d　击败 %d/%d　%.1f 秒" % [timer_title, maxi(1, challenge.wave_number), challenge.wave_count, challenge.collected, challenge.target_count, challenge.time_left]
			hint = "J 拔刀   K 弹反   Esc 返回街区"
		elif challenge is ExplorationRoom:
			goal = "%s　前往右侧出口" % timer_title
			hint = "A / D 移动   空格 跳跃   Shift 冲刺   Esc 返回街区"
		else:
			goal = "%s　信标 %d/%d　%.1f 秒" % [timer_title, challenge.collected, challenge.target_count, challenge.time_left]
			hint = "空格 跳跃   Shift 空中冲刺   Esc 返回街区"
			if runner.wall_sliding and runner.can_wall_kick():
				hint = "贴墙按空格反蹬   Esc 返回街区"
			var bridge_hint: String = challenge.bridge_hint()
			if not bridge_hint.is_empty():
				hint = bridge_hint + "   Esc 返回街区"
		if challenge_rule_notice_left > 0.0:
			hint = challenge_rule_notice
	elif not combat_active and notice_left > 0.0:
		hint = notice_for_challenge
	elif not combat_active and not incoming_challenges.is_empty():
		hint += "   R 新投递 ×%d" % incoming_challenges.size()
	elif not combat_active and challenge_count > 0:
		hint += "   R 挑战档案" if challenge_count > 1 else "   R 进入挑战"
	if not is_instance_valid(challenge) and not combat_active and runner.wall_sliding and runner.can_wall_kick():
		hint = "贴墙按空格反蹬"
	if not is_instance_valid(challenge) and _at_map_door():
		hint = "E 进入旧地图副本   R 挑战档案"
	if not is_instance_valid(challenge) and not world.rooms.is_empty() and runner.global_position.x >= WorldExtension.START.x:
		goal = "街区扩建区"
		hint = "向右探索   E 规则骇入   R 挑战档案"
		if not world.active.is_empty():
			var room: Node2D = world.active.node
			goal = "%s · %s" % [world.active.title, world.active.spec.name]
			if room is CombatArena or room is ChallengeArena:
				goal += "　%d/%d　%.1f 秒" % [room.collected, room.target_count, room.time_left]
				hint = "J 出刀   K 弹反" if room is CombatArena else room.bridge_hint()
				if hint.is_empty():
					hint = "收集信标   空格 跳跃   Shift 冲刺"
				if challenge_rule_notice_left > 0.0:
					hint = challenge_rule_notice
		if notice_left > 0.0:
			hint = notice_for_challenge
	var cooldown := -1.0 if projectile_effects.is_empty() else maxf(0.0, projectile_ready_at - runner.clock)
	hud.set_hud(int(saves.data.balance), ceili(runner.health), goal, hint, cooldown)

func _at_map_door() -> bool:
	return not latest_map_id.is_empty() and int(saves.data.stage) == 3 and runner.global_position.x < WorldExtension.START.x and absf(runner.global_position.x - MAP_DOOR_X) < 27.0

func _update_challenge_inventory() -> void:
	var records := _challenge_records()
	challenge_count = records.size()
	latest_map_id = ""
	for record in records:
		if record.spec.has("environment"):
			latest_map_id = record.id
			return

func _challenge_records() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var records: Variant = saves.data.get("challenges", [])
	if not records is Array:
		return entries
	for index in range(records.size() - 1, -1, -1):
		var record: Variant = records[index]
		if not record is Dictionary or not record.get("id") is String or not rewrite_rules.valid_challenge(record.get("spec")):
			continue
		var completed: bool = record.get("completed", false) == true
		var description := _challenge_description(record.spec)
		description += "  ·  自由重玩" if completed else "  ·  首通 +%d 异常值" % rewrite_rules.challenge_reward(record.spec)
		entries.append({"id": record.id, "spec": record.spec, "completed": completed, "description": description})
	return entries

func _challenge_description(spec: Dictionary) -> String:
	var parts: PackedStringArray = []
	for stage in spec.get("stages", [spec]):
		if stage.has("route"):
			parts.append("探索")
		else:
			parts.append("%s %ds" % ["战斗" if stage.has("waves") else "跑酷", int(stage.seconds)])
	var route := " → ".join(parts)
	return _map_environment_text(spec.environment) + "  ·  " + route if spec.has("environment") else route

func _map_environment_text(env: Dictionary) -> String:
	var themes := {"neon_city": "霓虹城区", "industrial": "工业设施", "garden": "屋顶花园"}
	var weather := {"clear": "晴", "drizzle": "细雨", "rain": "雨", "storm": "暴雨"}
	return "%s · %s" % [themes[env.theme], weather[env.weather]]

func _start_challenge(id: String = "") -> void:
	if not authenticated or is_instance_valid(challenge) or combat_active or end_shown or hud.console_open():
		return
	if not runner.is_on_floor():
		notice_for_challenge = "落地后按 R 接入挑战。"
		notice_left = 2.0
		return
	if not id.is_empty():
		for incoming in incoming_challenges:
			if incoming.id == id:
				_claim_delivery(incoming)
				return
	var records := _challenge_records()
	if id.is_empty() and (not incoming_challenges.is_empty() or records.size() != 1 or not saves.data.opened):
		runner.input_locked = true
		_show_challenge_archive("正在检查投递……" if records.is_empty() and incoming_challenges.is_empty() and not offline else "")
		_refresh_deliveries()
		return
	if not saves.data.opened:
		hud.set_challenge_status("照亮第一道闸门后即可进入。")
		return
	for record in records:
		if id.is_empty() or record.id == id:
			if hud.challenge_list_open():
				hud.close_challenge_list()
			_enter_challenge(record)
			return

func _show_challenge_archive(status: String = "") -> void:
	var entries := incoming_challenges.duplicate()
	entries.append_array(_challenge_records())
	hud.open_challenge_list(entries, status)

func _refresh_deliveries() -> void:
	if offline or not authenticated or checking_deliveries:
		return
	checking_deliveries = true
	if not syncing_creator and not saves.data.get("creator_pending", []).is_empty():
		_sync_creator_run()
	var result: Dictionary = await creator.deliveries(run_id, _rules_context())
	checking_deliveries = false
	if offline or not is_inside_tree():
		return
	if result.get("state") != "deliveries" or not result.get("deliveries") is Array:
		if hud.challenge_list_open() and incoming_challenges.is_empty() and challenge_count == 0:
			hud.set_challenge_status("暂时无法检查投递。")
		return
	var known := {}
	for record in _challenge_records():
		known[record.id] = true
	for purchase in saves.data.get("rewrites", []):
		known[purchase.id] = true
	var arrivals: Array[Dictionary] = []
	var id_format := RegEx.create_from_string("^[a-f0-9]{32}$")
	for item in result.deliveries:
		if not item is Dictionary or not item.get("id") is String or id_format.search(item.id) == null:
			continue
		if known.has(item.id):
			continue
		known[item.id] = true
		var offered: Variant = item.get("rewrite")
		if _valid_recipe_delivery(offered):
			arrivals.append({"id": item.id, "spec": {"name": offered.plan.name}, "incoming": true,
				"rewrite": offered, "description": "规则配方投递 · 查看完整预览"})
		elif rewrite_rules.valid_challenge(item.get("spec")):
			arrivals.append({"id": item.id, "spec": item.spec, "incoming": true,
				"description": "造物者投递  ·  " + _challenge_description(item.spec)})
	var changed := arrivals != incoming_challenges
	incoming_challenges = arrivals
	if hud.challenge_list_open():
		if changed or (arrivals.is_empty() and challenge_count == 0):
			_show_challenge_archive()
	elif not is_instance_valid(challenge):
		_update_hud()

func _valid_recipe_delivery(offer: Variant) -> bool:
	if not offer is Dictionary or offer.get("source") != "delivery" or offer.get("cost") != 0:
		return false
	var plan: Variant = offer.get("plan")
	return rewrite_rules.valid(plan, rewrites.counts) and plan.kind == "rewrite" and plan.has("recipe") and (
		plan.size() == 6 and plan.light == null and plan.stats.is_empty() and plan.buffs.is_empty()) and (
		recipes.schema.valid_assets(plan.recipe, offer.get("recipe_sprites")))

func _claim_delivery(incoming: Dictionary) -> void:
	if incoming.has("rewrite"):
		hud.close_challenge_list()
		_open_console()
		active_offer = incoming.rewrite.merged({"request_id": incoming.id, "balance": int(saves.data.balance),
			"version": int(lighting.catalog.version), "changes": [], "remaining": -1})
		_show_offer()
		return
	var state: Dictionary = saves.data.duplicate(true)
	if not state.has("challenges"):
		state.challenges = []
	var record := {"id": incoming.id, "spec": incoming.spec, "completed": false}
	state.challenges.append(record)
	if not state.has("creator_pending"):
		state.creator_pending = []
	state.creator_pending.append(incoming.id)
	if not saves.update(state):
		hud.set_challenge_status("写入存档失败，请重试。")
		return
	incoming_challenges.erase(incoming)
	_update_challenge_inventory()
	_sync_creator_run()
	if saves.data.opened:
		hud.close_challenge_list()
		_enter_challenge(record)
	else:
		_show_challenge_archive("已领取。照亮第一道闸门后即可进入。")

func _enter_challenge(record: Dictionary) -> void:
	challenge_return = runner.global_position
	challenge_health = runner.health
	active_challenge_id = record.id
	active_attempt_id = Crypto.new().generate_random_bytes(16).hex_encode()
	challenge_title = record.spec.name
	map_environment = record.spec.get("environment", {})
	challenge_stages = record.spec.get("stages", [record.spec])
	challenge_stage = 0
	challenge_elapsed = 0.0
	_start_challenge_stage()

func _start_challenge_stage() -> void:
	_clear_event_lights()
	var spec: Dictionary = challenge_stages[challenge_stage]
	var combat := spec.has("waves")
	var explore := spec.has("route")
	var health: float = runner.health
	challenge_rule_notice = "第 %d/%d 段　%s" % [challenge_stage + 1, challenge_stages.size(), spec.name]
	challenge_rule_notice_left = 1.3 if challenge_stages.size() > 1 else 0.0
	challenge = CombatArena.new() if combat else (ExplorationRoom.new() if explore else ChallengeArena.new())
	if combat:
		challenge.recipes = recipes
	challenge.position.x = maxf(1900.0, world.right_bound() + 480.0)
	if not explore:
		challenge.environment = map_environment
	else:
		spec = spec.merged({"environment": map_environment})
	add_child(challenge)
	challenge.configure(spec, runner, radial)
	if not map_environment.is_empty():
		_configure_map_weather(challenge)
	if combat:
		challenge.feedback.connect(_combat_trial_feedback)
		challenge.enemy_struck.connect(_on_recipe_enemy_struck)
	elif not explore:
		challenge.blade_reach = 38.0 + rewrites.count("attack_reach") * 8.0
		challenge.bridge_deploying.connect(_bridge_deploying)
		challenge.beacon_collected.connect(_challenge_pickup)
		challenge.rule_fired.connect(_challenge_rule_fired)
	challenge.finished.connect(_challenge_stage_finished.bind(challenge), CONNECT_DEFERRED)
	camera.limit_left = int(challenge.position.x)
	camera.limit_right = int(challenge.right_bound())
	runner.reset_at(challenge.spawn_position())
	runner.health = health
	impact_pause = 0.0
	camera.reset_smoothing()
	_play("ready")

func _configure_map_weather(room: Node2D) -> void:
	var surfaces: Array[Rect2] = []
	if room is CombatArena:
		surfaces.append(Rect2(room.global_position + Vector2(CombatArena.LEFT, CombatArena.FLOOR), Vector2(CombatArena.RIGHT - CombatArena.LEFT, 1)))
	else:
		for rectangle: Rect2 in room.platform_rects:
			surfaces.append(Rect2(room.to_global(rectangle.position), rectangle.size))
	var weather := SceneWeather.new()
	room.add_child(weather)
	weather.global_position = Vector2.ZERO
	var left := room.global_position.x
	weather.configure(camera, Rect2(left, -65, room.right_bound() - left, 370), surfaces, map_environment.weather)

func _challenge_stage_finished(success: bool, arena: Node2D) -> void:
	if not is_instance_valid(challenge) or challenge != arena:
		return
	if success and challenge_stage + 1 < challenge_stages.size():
		challenge_elapsed += challenge.elapsed_time
		challenge_stage += 1
		challenge.queue_free()
		_start_challenge_stage()
		return
	_finish_challenge(success)

func _combat_trial_feedback(kind: String, where: Vector2) -> void:
	match kind:
		"perfect":
			rewrites.trigger("parry")
			_emit_event_lights("parry", where)
			_guard_contact_feedback(where)
			challenge_rule_notice = "完美弹反　敌人暴露，靠近按 J"
			challenge_rule_notice_left = 1.35
		"hit", "execute":
			var executed := kind == "execute"
			_impact(where, Color("#ffb576"), 0.092 if executed else 0.046, 7.0 if executed else 3.0)
			_sparks_at(where, Color("#ffe0a7"), 31 if executed else 15)
			if executed:
				_play("finish")
				return
		"area_hit":
			_sparks_at(where, Color("#ffb274"), 6)
			return
		"shot", "hurt":
			_sparks_at(where, Color("#ff9a69") if kind == "shot" else Color("#fa7b86"), 11)
		"ricochet":
			_sparks_at(where, Color("#84f0e7"), 13)
			return
		"ready":
			challenge_rule_notice = "第 %d 波接入" % _combat_room().wave_number
			challenge_rule_notice_left = 0.7
	_play(kind)

func _bridge_deploying(where: Vector2) -> void:
	challenge_rule_notice = "桥面展开中"
	challenge_rule_notice_left = ChallengeArena.BRIDGE_SECONDS
	_sparks_at(where, Color("#98fedd"), 8)
	_play("ready")

func _challenge_pickup(where: Vector2) -> void:
	_sparks_at(where, Color("#98fedd"), 12)
	_play("light")

func _challenge_rule_fired(effect: String, amount: int, where: Vector2) -> void:
	var label := "时间 +%d 秒" % amount if effect == "extend_time" else "下一块平台%s %d 像素" % ["升高" if amount > 0 else "下降", absi(amount)]
	challenge_rule_notice = (challenge_rule_notice + "  ·  " + label) if challenge_rule_notice_left > 1.4 else label
	challenge_rule_notice_left = 1.5
	_sparks_at(where, Color("#f9d68d"), 9)

func _finish_challenge(success: bool) -> void:
	if not is_instance_valid(challenge):
		return
	if challenge_stages.size() == 1:
		success = success or challenge.collected == challenge.target_count
	var state: Dictionary = saves.data.duplicate(true)
	var reward := 0
	if success:
		for record in state.get("challenges", []):
			if record.id == active_challenge_id and not record.get("completed", false):
				reward = rewrite_rules.challenge_reward(record.spec)
				record.completed = true
				state.balance = int(state.balance) + reward
				break
	if not offline:
		var pending: Array = state.get("trial_pending", [])
		var completed_units: int = challenge.collected
		if challenge_stages.size() > 1 or not map_environment.is_empty():
			completed_units = challenge_stage + int(success or challenge.collected == challenge.target_count)
		pending.append({"request_id": active_challenge_id, "attempt_id": active_attempt_id,
			"cleared": success, "collected": completed_units,
			"elapsed_ms": mini(86400000, roundi((challenge_elapsed + challenge.elapsed_time) * 1000.0))})
		state.trial_pending = pending
	var saved_reward := saves.update(state)
	if not saved_reward:
		reward = 0
	if reward > 0:
		notice_for_challenge = "挑战通过  ·  +%d 异常值" % reward
	elif success:
		notice_for_challenge = "挑战通过  ·  可继续练习" if saved_reward else "挑战通过，存档未写入，可重试。"
	else:
		notice_for_challenge = "已返回街区  ·  按 R 重试挑战"
	notice_left = 4.5
	challenge.queue_free()
	challenge = null
	map_environment = {}
	_clear_event_lights()
	impact_pause = 0.0
	active_challenge_id = ""
	active_attempt_id = ""
	camera.limit_left = 0
	camera.limit_right = world.right_bound()
	runner.reset_at(challenge_return)
	runner.health = challenge_health
	camera.reset_smoothing()
	_play("finish" if success else "hurt")
	if not offline and saved_reward:
		_sync_creator_run()

func _continue_exploring() -> void:
	var state: Dictionary = saves.data.duplicate(true)
	state.exit_seen = true
	saves.update(state)
	exit_seen = true
	end_shown = false
	runner.input_locked = false
	hud.close_end()
	_report_state("ending_closed")

func _open_console() -> void:
	if not authenticated:
		return
	hud.open_console(bool(saves.data.opened))
	_apply_creator_log(creator_history)
	runner.input_locked = true
	if offline:
		hud.show_error("离线练习模式可使用本地维修灯。", false, true)

func _close_console() -> void:
	invoke_generation += 1
	request_busy = false
	active_offer = {}
	last_offer = null
	last_request = {}
	runner.input_locked = false

func _begin_session() -> void:
	if offline:
		authenticated = true
		return
	runner.input_locked = true
	hud.show_login(creator.key)
	if not creator.key.is_empty():
		_login(creator.key)

func _login(value: String) -> void:
	auth_attempt += 1
	var attempt := auth_attempt
	hud.login_status("正在验证 Key……", true)
	var result: Dictionary = await creator.check_key(value)
	if attempt != auth_attempt:
		return
	if result.has("error"):
		if result.error == "invalid_key":
			creator.forget_key()
			hud.show_login()
			hud.login_status("Key 无效或已过期。", false)
		else:
			hud.login_status("造物者暂时无法连接，可以重试。", false)
		return
	if not OS.has_environment("WORLD_OVERRIDE_KEY"):
		creator.remember_key()
	authenticated = true
	hud.close_login()
	runner.input_locked = false
	for purchase in saves.data.get("rewrites", []):
		_preload_recipe_vfx(purchase.get("recipe_sprites"))
	if is_instance_valid(companion) and companion.sprite_id != null:
		_load_light_icon(companion, int(companion.sprite_id))
	_report_state("session_started")
	_fetch_creator_log()
	_refresh_deliveries()

func _enable_offline() -> void:
	auth_attempt += 1
	offline = true
	authenticated = true
	hud.close_login()
	runner.input_locked = false

func _player_snapshot() -> Dictionary:
	var light_plans: Array = []
	for entry in saves.data.lights:
		if entry is Dictionary and lighting.valid(entry.get("plan")) and light_plans.size() < 6:
			light_plans.append(rewrite_rules.normalize(entry.plan))
	var spawns: Array = projectile_effects.values() + platform_effects.values()
	spawns.append_array(light_effects.slice(-12))
	var normalized := rewrite_rules.normalize({"kind": "rewrite", "light": null, "stats": [],
		"buffs": rewrites.buffs.slice(-12), "spawns": spawns.slice(0, 12).map(func(entry): return entry.spec)})
	var snapshot := {
		"attributes": {
			"stage": int(saves.data.stage), "hp_milli": roundi(runner.health * 1000.0), "max_health": runner.max_health,
			"speed_pct": roundi(runner.speed_scale * runner.buff_speed_scale * 100.0),
			"gravity_pct": roundi(runner.gravity_scale * 100.0), "jump_pct": roundi(runner.jump_scale * runner.buff_jump_scale * 100.0),
			"air_jumps": runner.air_jumps, "damage_reduction_pct": roundi(runner.damage_reduction * 100.0),
			"blade_damage": 1 + rewrites.count("attack_power"), "blade_reach": 38 + rewrites.count("attack_reach") * 8,
			"dash_invulnerable_ms": roundi((Avatar.DASH_GUARD + runner.extra_dash_guard) * 1000.0),
		},
		"lights": light_plans, "spawns": normalized.spawns, "buffs": normalized.buffs,
		"active_buffs": rewrites.active_snapshot(), "recipes": recipes.snapshot(),
	}
	var running_buffs: Array = runner.recipe_buffs.snapshot(runner.clock)
	if not running_buffs.is_empty():
		snapshot.running_recipe_buffs = running_buffs
	if is_instance_valid(companion):
		snapshot.entity = rewrite_rules.entities.normalize(companion.spec)
	var patches: Array = []
	for purchase in saves.data.get("rewrites", []).slice(-16):
		var patch: Variant = purchase.plan.get("diy")
		if rewrite_rules.diy.valid(patch):
			patches.append(rewrite_rules.diy.normalize(patch))
	if not patches.is_empty():
		snapshot.diy = patches.slice(-4)
	var extensions: Array = []
	for record in saves.data.get("world_maps", []).slice(-6):
		if record is Dictionary and rewrite_rules.valid_challenge(record.get("spec")) and record.spec.has("environment"):
			extensions.append({"name": record.spec.name, "theme": record.spec.environment.theme,
				"rooms": record.spec.stages.size(), "completed": int(record.get("completed_rooms", 0))})
	if not extensions.is_empty():
		snapshot.world_maps = extensions
	return snapshot

func _rules_context() -> Dictionary:
	return {"opened": bool(saves.data.opened), "owned": rewrites.counts.duplicate(), "spawn_events": true, "spawn_modes": true, "challenge_content": true, "interactive_trials": true, "combat_trials": true, "linked_trials": true, "combat_spawns": true, "impact_spawns": true, "terrain_spawns": true, "bridge_devices": true, "wall_trials": true, "entity_patches": true, "pet_skins": true, "map_patches": true, "world_maps": true, "diy_patches": true, "screen_lights": true, "recipes": true, "recipe_effect_graph": true, "recipe_area_fields": true, "unlimited_air_jump": true, "expanded_air_jumps": true, "recipe_deliveries": true, "recipe_visual_layers": true, "recipe_vfx": true, "recipe_buffs": true}

func _submit_offer(prompt: String) -> void:
	if offline:
		hud.show_error("离线练习模式可使用本地维修灯。", false, true)
		return
	if not hud.console_open() or combat_active or request_busy:
		return
	if creator.key.is_empty():
		hud.show_error("输入试玩 Key 后提交。", false, false)
		return
	last_request = {
		"prompt": prompt.strip_edges(),
		"request_id": Crypto.new().generate_random_bytes(16).hex_encode(),
		"balance": int(saves.data.balance),
		"previous": last_offer,
		"player": _player_snapshot(),
		"context": _rules_context(),
	}
	_request_offer(last_request)

func _retry_offer() -> void:
	if not request_busy and not last_request.is_empty():
		_request_offer(last_request)

func _request_offer(request: Dictionary) -> void:
	request_busy = true
	active_offer = {}
	invoke_generation += 1
	var generation := invoke_generation
	hud.show_pending()
	if not saves.data.get("creator_pending", []).is_empty() or not saves.data.get("trial_pending", []).is_empty():
		await _sync_creator_run()
	if generation != invoke_generation:
		return
	var response: Dictionary = await creator.preview(request.prompt, request.balance, request.request_id, request.previous, request.context, run_id, request.player)
	if generation != invoke_generation:
		return
	request_busy = false
	if response.get("history") is Array:
		_apply_creator_log(response.history, response.get("trials", creator_trials))
	if response.has("error"):
		match response.error:
			"invalid_key":
				creator.forget_key()
				hud.close_console()
				authenticated = false
				runner.input_locked = true
				hud.show_login()
				hud.login_status("Key 已失效，请输入新的试玩 Key。", false)
			"quota_exhausted": hud.show_error("这枚试玩 Key 的额度已用完。", false, false)
			"request_pending": hud.show_error("上一条指令仍在处理，可以重试。", true, false)
			"quote_timeout": hud.show_error("这次报价未能在时限内完成，试玩额度已退回。可以重试。", true, false)
			"gateway_unavailable", "creator_unavailable": hud.show_error("造物者暂时无法连接。可重试或使用基础维修灯。", true, true)
			_: hud.show_error("无法读取这份覆写。请重新描述需要的效果。", false, false)
		return
	if response.get("state") == "declined":
		var reason: String = str(response.get("reason", "当前无法完成这次覆写。"))
		hud.show_error(reason, false, false)
		return
	var plan: Variant = response.get("plan")
	if response.get("state") != "preview" or response.get("request_id") != request.request_id or response.get("version") != lighting.catalog.version or not rewrite_rules.valid(plan, rewrites.counts):
		hud.show_error("收到的覆写方案无效，请重新提交。", false, false)
		return
	if response.get("balance") != saves.data.balance or response.get("cost") != rewrite_rules.price(plan):
		hud.show_error("余额或报价已变更，请重新提交。", false, false)
		return
	last_offer = rewrite_rules.normalize(plan)
	active_offer = response
	for entry in response.get("event_sprites", []):
		var assets: Array = entry if entry is Array else [entry]
		for asset_id in assets:
			if lighting.read_integer(asset_id, 0, 1409403):
				_load_light_icon(null, int(asset_id))
	_show_offer()
	var pet_icon: Variant = response.get("entity_sprite_id")
	if lighting.read_integer(pet_icon, 0, 1409403):
		await _load_light_icon(null, int(pet_icon))
		if generation == invoke_generation and active_offer.get("request_id") == request.request_id:
			hud.set_preview_icon(sprites.get(int(pet_icon)))

func _apply_creator_log(history: Array, trials: Variant = null) -> void:
	creator_history = history
	if trials is Array:
		creator_trials = trials
	var area := "维护通道" if int(saves.data.stage) == 0 else "封锁街面"
	hud.set_creator_log("存档 %s  ·  %s  ·  %d 异常值" % [run_id.right(8), area, int(saves.data.balance)], creator_history, creator_trials)

func _fetch_creator_log() -> void:
	if offline or not authenticated:
		return
	await _sync_creator_run()
	var result: Dictionary = await creator.run_history(run_id)
	if result.get("history") is Array and is_inside_tree():
		_apply_creator_log(result.history, result.get("trials", creator_trials))

func _sync_creator_run() -> void:
	while syncing_creator:
		await creator_sync_finished
	syncing_creator = true
	var queue: Array = saves.data.get("creator_pending", []).duplicate()
	for id in queue:
		var result: Dictionary = await creator.confirm_run(run_id, String(id))
		if result.get("state") == "accepted" or result.get("error") in ["quote_not_found", "quote_declined"]:
			var state: Dictionary = saves.data.duplicate(true)
			state.creator_pending.erase(id)
			saves.update(state)
			if result.get("history") is Array:
				_apply_creator_log(result.history, result.get("trials", creator_trials))
		else:
			break
	if saves.data.get("creator_pending", []).is_empty():
		var trials: Array = saves.data.get("trial_pending", []).duplicate()
		for trial in trials:
			var result: Dictionary = await creator.record_trial(run_id, trial)
			if result.get("state") != "trial_recorded" and result.get("error") not in ["quote_not_found", "invalid_trial", "trial_mismatch"]:
				break
			var state: Dictionary = saves.data.duplicate(true)
			state.trial_pending = state.trial_pending.filter(func(entry): return entry.attempt_id != trial.attempt_id)
			saves.update(state)
			if result.get("history") is Array:
				_apply_creator_log(result.history, result.get("trials", creator_trials))
	syncing_creator = false
	creator_sync_finished.emit()

func _fallback_offer() -> void:
	var plan := lighting.fallback()
	var price := lighting.cost(plan)
	if int(saves.data.balance) < price:
		hud.show_error("异常值不足，维修灯需要 %d 点。" % price, false, false)
		return
	active_offer = {
		"request_id": Crypto.new().generate_random_bytes(16).hex_encode(),
		"balance": int(saves.data.balance), "plan": plan, "cost": price, "changes": [],
		"sprite_id": null, "remaining": -1,
	}
	_show_offer()

func _preload_recipe_vfx(assets: Variant) -> void:
	if assets is Dictionary:
		for asset in assets.values():
			if asset is Dictionary:
				creator.effect_sheet(asset)

func _show_offer() -> void:
	_preload_recipe_vfx(active_offer.get("recipe_sprites"))
	var plan: Dictionary = active_offer.plan
	var details: PackedStringArray = []
	var light: Variant = rewrite_rules.light_for(plan)
	if light != null:
		details.append(_light_detail(light))
	if plan.kind == "rewrite":
		var stats: PackedStringArray = []
		for entry in plan.stats:
			stats.append(_stat_detail(entry))
		if not stats.is_empty():
			details.append(" · ".join(stats))
		var buffs: PackedStringArray = []
		for buff in plan.buffs:
			buffs.append(_buff_detail(buff))
		if not buffs.is_empty():
			details.append("；".join(buffs))
		for spawn in plan.get("spawns", []):
			var labels := {"jump": "每次起跳", "dash": "每次冲刺", "parry": "每次完美弹反", "attack": "每次拔刀", "hit": "每次斩击命中"}
			var effect := "随机生成发光物件" if spawn.get("random", false) else "生成发光物件"
			if spawn.get("motion") == "forward":
				effect += "并向前飞行"
			elif spawn.get("motion") == "trap":
				effect = "放置地面陷阱（附近有地面时）"
			if spawn.get("motion") == "platform":
				var position_label := "前方" if spawn.placement == "ahead" else "脚下"
				var when := "冲刺结束时" if spawn.trigger == "dash" else "每次起跳"
				var text := "%s在%s生成可踩平台 · 宽 %d 像素 · %d 秒" % [when, position_label, int(spawn.width), int(spawn.duration)]
				text += " · 需有空间 · 共用 %.2f 秒冷却" % float(rewrite_rules.catalog.event_light.platform.cooldown)
				if platform_effects.has(spawn.trigger):
					text += "\n替换同一动作已绑定的平台"
				details.append(text)
				continue
			var detail := "%s%s · 范围 %d · %d 秒" % [labels[spawn.trigger], effect, int(spawn.radius), int(spawn.duration)]
			if rewrite_rules.is_combat_spawn(spawn):
				if spawn.has("damage"):
					detail += " · 命中伤害 %d" % int(spawn.damage)
				if spawn.has("slow"):
					detail += " · 减速 %d%% / %d 秒" % [int(spawn.slow.strength) * 20, int(spawn.slow.seconds)]
				detail += " · 共用 %.2f 秒冷却" % float(rewrite_rules.catalog.event_light.projectile.cooldown)
				if projectile_effects.has(spawn.trigger):
					detail += "\n替换同一动作已绑定的攻击造物"
			details.append(detail)
		if plan.has("challenge"):
			var trial: Dictionary = plan.challenge
			details.append("%s · 首通奖励 %d 异常值" % [trial.name, rewrite_rules.challenge_reward(trial)])
			if trial.has("environment"):
				details.append(_map_environment_text(trial.environment) + " · 直接接到当前街区右端")
			for stage in trial.get("stages", [trial]):
				if trial.has("stages"):
					details.append(stage.name)
				details.append_array(_stage_details(stage))
			details.append("确认后，探索时按 R 进入挑战。")
		if plan.has("entity"):
			var entity: Dictionary = plan.entity
			var components: Dictionary = entity.components
			var appearances := {"angel": "天使", "drone": "无人机", "wisp": "游灵", "penguin": "企鹅", "atlas": "像素图鉴"}
			details.append("%s · 常驻跟随 · %s" % [entity.name, appearances[entity.appearance]])
			if components.has("glow"):
				details.append("持续照明 · 半径 %d 像素" % int(components.glow.radius))
			if components.has("auto_attack"):
				var attack: Dictionary = components.auto_attack
				details.append("自动攻击 · 伤害 %d · 间隔 %.1f 秒 · 距离 %d" % [int(attack.damage), float(attack.interval_ms) / 1000.0, int(attack.range)])
			if components.has("slow_on_hit"):
				details.append("命中减速 %d%% · 持续 %d 秒" % [20 * int(components.slow_on_hit.strength), int(components.slow_on_hit.seconds)])
			if is_instance_valid(companion):
				details.append("将替换当前随从")
		if plan.has("recipe"):
			var event_names := {"guard_confirmed": "格挡成功", "parry": "完美弹反", "jump": "跳跃",
				"dash": "冲刺", "attack": "拔刀", "hit": "刀命中", "projectile_hit": "指定造物命中",
				"install": "确认后召唤一次", "interval": "定时触发", "pickup": "拾取后触发", "field_tick": "范围每次生效",
				"land": "落地", "dash_end": "冲刺结束", "wall_kick": "反蹬", "hurt": "受到伤害", "shield_hit": "护盾吸收伤害",
				"buff_applied": "Buff 生效", "buff_tick": "Buff 周期触发", "buff_expired": "Buff 到期"}
			for rule in plan.recipe.rules:
				var actions := PackedStringArray()
				for action in rule.actions:
					actions.append(_recipe_description(action))
					for layer in action.get("layers", []):
						var feedback: String = {"none": "", "tick": " · 脉冲时闪亮", "hit": " · 命中时闪亮"}[layer.flash]
						actions.append("%d 个「%s」 · 每秒旋转 %d°%s" % [int(layer.count),
							layer.search, int(layer.spin_deg_s), feedback])
				var heading: String = event_names[rule.event]
				if rule.has("source"):
					heading += "（%s）" % rule.source
				elif rule.event == "interval":
					heading = "每 %.2f 秒" % (float(rule.cooldown_ms) / 1000.0)
				if rule.has("condition"):
					var conditions := {"grounded": "在地面", "airborne": "在空中", "health_below_half": "生命低于一半"}
					heading += " · " + String(conditions[rule.condition])
				details.append("%s · %s" % [heading, "、".join(actions)])
		if plan.has("diy"):
			for rule in plan.diy.rules:
				var events := {"attack": "出刀", "hit": "命中", "jump": "跳跃", "dash": "冲刺", "parry": "弹反"}
				var conditions := {"always": "", "airborne": " · 空中", "grounded": " · 地面"}
				details.append("%s%s · 冷却 %.1f 秒" % [events[rule.event], conditions[rule.condition], rule.cooldown_ms / 1000.0])
				for action in rule.actions:
					match action.op:
						"spawn":
							details.append("生成 %s · %.1f 秒" % [action.search, action.duration_ms / 1000.0])
						"scale_over_time":
							details.append("外观从 %d%% 变到 %d%% · %.1f 秒" % [int(action.start_pct), int(action.end_pct), action.duration_ms / 1000.0])
						"player_buff":
							details.append("自身%s · %.2f 秒" % ["加速" if action.effect == "haste" else "无敌", action.duration_ms / 1000.0])
						"platform":
							details.append("生成 %d 像素落脚点 · %.1f 秒" % [int(action.width), action.duration_ms / 1000.0])
	var change := "、".join(PackedStringArray(active_offer.get("changes", [])))
	hud.show_preview(plan.name, "\n".join(details), int(active_offer.cost), change, int(active_offer.get("remaining", -1)))

func _stage_details(stage: Dictionary) -> PackedStringArray:
	var details: PackedStringArray = []
	if stage.has("route"):
		details.append("探索路线 · %d 段地形 · 走到出口" % stage.route.size())
	elif stage.has("waves"):
		var waves: PackedStringArray = []
		for wave in stage.waves:
			var enemies: PackedStringArray = []
			if wave.marksmen > 0:
				enemies.append("枪兵 ×%d" % int(wave.marksmen))
			if wave.rushers > 0:
				enemies.append("突进兵 ×%d" % int(wave.rushers))
			waves.append(" + ".join(enemies))
		details.append("%d 秒 · %s" % [int(stage.seconds), " → ".join(waves)])
	else:
		details.append("%d 秒收集 %d 枚信标" % [int(stage.seconds), stage.steps.size()])
		for hook in stage.get("rules", []):
			var what := "加 %d 秒" % int(hook.amount) if hook.effect == "extend_time" else "下一块平台%s %d 像素" % ["升高" if hook.amount > 0 else "下降", absi(int(hook.amount))]
			details.append("拾取第 %d 枚信标后：%s" % [int(hook.after), what])
		for index in range(stage.steps.size()):
			var step: Dictionary = stage.steps[index]
			if step.get("climb", false):
				details.append("第 %d 段 · 高墙 %d 像素，可贴墙反蹬" % [index + 1, int(step.rise)])
		for bridge in stage.get("bridges", []):
			var location := "起点" if int(bridge.at) == 0 else "第 %d 枚信标所在平台" % int(bridge.at)
			var control := "靠近按 E" if bridge.activation == "interact" else "按 J 斩开桥锁"
			details.append("%s · %s，展开下一段桥" % [location, control])
	return details

func _light_detail(plan: Dictionary) -> String:
	if plan.mode == "screen":
		var anchor: Dictionary = plan.position
		var location := "固定在屏幕右上角" if anchor.x_pct >= 75 and anchor.y_pct <= 25 else "固定在屏幕"
		var lifetime := "持续发光" if plan.duration == 0 else "发光 %d 秒" % int(plan.duration)
		return "%s（横向 %d%%，纵向 %d%%） · %s" % [location, int(anchor.x_pct), int(anchor.y_pct), lifetime]
	var modes := {"attached": "附着在身上", "follow": "跟随你", "placed": "原地放置", "thrown": "向前投掷"}
	var reach := "%d 像素" % int(plan.radius)
	if int(plan.idle_radius) != int(plan.radius):
		reach += " · 静止 %d" % int(plan.idle_radius)
	var lifespan := "持续照明" if plan.duration == 0 else "持续 %d 秒" % int(plan.duration)
	return "%s · %s · 范围 %s" % [modes[plan.mode], lifespan, reach]

func _stat_detail(entry: Dictionary) -> String:
	var steps := int(entry.steps)
	match String(entry.stat):
		"lower_gravity": return "自身重力 −%d%%" % (steps * 12)
		"jump_height": return "起跳速度 +%d%%" % (steps * 10)
		"unlimited_air_jump": return "空中跳跃次数无限"
		"air_jump": return "空中跳跃 +%d 次" % steps
		"move_speed": return "移速 +%d%%" % (steps * 10)
		"health": return "生命上限 +%d" % steps
		"defense": return "伤害减免 +%d%%" % (steps * 16)
		"dash_guard": return "冲刺无敌 +%d 毫秒" % (steps * 45)
		"attack_power": return "刀伤 +%d" % steps
		"attack_reach": return "斩击距离 +%d 像素" % (steps * 8)
	return ""

func _buff_detail(buff: Dictionary) -> String:
	var when: String = {"parry": "完美弹反后", "dash": "冲刺时", "interval": "每 %d 秒" % int(buff.interval)}[buff.trigger]
	var what: String = {"haste": "自身加速 %d%%" % (int(buff.strength) * 16), "slow": "敌人减速 %d%%" % (int(buff.strength) * 20), "invulnerable": "自身无敌"}[buff.effect]
	return "%s%s %d 秒" % [when, what, int(buff.duration)]

func _confirm_offer() -> void:
	if active_offer.is_empty() or combat_active or not hud.console_open() or request_busy:
		return
	var offer := active_offer
	var plan: Dictionary = offer.plan
	var recipe: Variant = rewrite_rules.light_for(plan)
	var balance := int(saves.data.balance)
	var available: int = balance if rewrite_rules.can_light_opening(plan) or saves.data.opened else balance - int(rewrite_rules.catalog.light_reserve)
	var delivery: bool = offer.get("source") == "delivery" and _valid_recipe_delivery(offer)
	if not rewrite_rules.valid(plan, rewrites.counts) or (not delivery and (
			balance != int(offer.balance) or rewrite_rules.price(plan) != int(offer.cost) or int(offer.cost) > available)):
		hud.show_error("方案或余额已变更，请重新提交。", false, false)
		return
	if plan.has("challenge") and not saves.data.opened:
		hud.show_error("先照亮维护通道，再接入挑战。", false, false)
		return
	var known_ids: Array = saves.data.lights.map(func(item): return item.id)
	known_ids.append_array(saves.data.get("rewrites", []).map(func(item): return item.id))
	if offer.request_id in known_ids:
		return
	var sprite_id: Variant = offer.get("sprite_id")
	if sprite_id != null and not lighting.read_integer(sprite_id, 0, 1409403):
		hud.show_error("素材编号无效，请重新提交。", false, false)
		return
	var entity_sprite_id: Variant = offer.get("entity_sprite_id")
	if plan.get("entity", {}).get("appearance") == "atlas" and not lighting.read_integer(entity_sprite_id, 0, 1409403):
		hud.show_error("宠物素材编号无效，请重新提交。", false, false)
		return
	var sprite_ids: Variant = offer.get("event_sprites", [])
	if not sprite_ids is Array or sprite_ids.size() != plan.get("spawns", []).size():
		hud.show_error("触发光源的素材无效，请重新提交。", false, false)
		return
	for i in range(sprite_ids.size()):
		if not _valid_event_asset(sprite_ids[i], plan.spawns[i].get("random", false)):
			hud.show_error("触发光源的素材编号无效。", false, false)
			return
	var recipe_sprites: Variant = offer.get("recipe_sprites")
	if plan.has("recipe") and (not recipes.allows(plan.recipe) or not recipes.schema.valid_assets(plan.recipe, recipe_sprites)):
		hud.show_error("规则数量已达上限，或方案素材已变更。", false, false)
		return
	var diy_sprites: Variant = offer.get("diy_sprites")
	if plan.has("diy") and not rewrite_rules.diy.matches_assets(plan.diy, diy_sprites):
		hud.show_error("DIY 素材与方案不匹配，请重新提交。", false, false)
		return
	var next: Dictionary = saves.data.duplicate(true)
	if recipe != null and next.lights.size() >= 6:
		hud.show_error("当前存档已保存六件照明造物。", false, false)
		return
	var point := runner.global_position + Vector2(12 * runner.facing, -12)
	var entry := {"id": offer.request_id, "plan": recipe, "sprite_id": sprite_id, "x": point.x, "y": point.y}
	if recipe != null:
		next.lights.append(entry)
	if lighting.opens_gate(recipe) or (plan.has("entity") and plan.entity.components.has("glow")) or (
			plan.has("recipe") and recipes.schema.can_open(plan.recipe)):
		next.opened = true
	if plan.kind == "rewrite":
		if not next.has("rewrites"):
			next.rewrites = []
		var purchase := {"id": offer.request_id, "plan": plan, "event_sprites": sprite_ids}
		if entity_sprite_id != null:
			purchase.entity_sprite_id = int(entity_sprite_id)
		if plan.has("recipe"):
			purchase.recipe_sprites = recipe_sprites
			if plan.recipe.rules.any(func(rule): return rule.event == "install"):
				purchase.installed_origin = [point.x, point.y]
		if plan.has("diy"):
			purchase.diy_sprites = diy_sprites
		next.rewrites.append(purchase)
	var world_map := {}
	if plan.has("challenge"):
		if plan.challenge.has("environment"):
			world_map = {"id": offer.request_id, "spec": plan.challenge, "completed_rooms": 0, "elapsed_ms": 0}
			var extensions: Array = next.get("world_maps", [])
			extensions.append(world_map)
			next.world_maps = extensions
		else:
			if not next.has("challenges"):
				next.challenges = []
			next.challenges.append({"id": offer.request_id, "spec": plan.challenge, "completed": false})
	next.balance = balance - int(offer.cost)
	var should_sync := offer.has("version") and not offline
	if should_sync:
		if not next.has("creator_pending"):
			next.creator_pending = []
		next.creator_pending.append(offer.request_id)
	if not saves.update(next):
		hud.show_error("写入存档失败，未扣异常值。", false, false)
		return
	if delivery:
		incoming_challenges = incoming_challenges.filter(func(item): return item.id != offer.request_id)
	_restore_rewrites()
	if not world_map.is_empty():
		_mount_world_map(world_map)
		_update_world_bounds()
	elif plan.has("challenge"):
		_update_challenge_inventory()
	if recipe != null:
		_spawn_light(entry)
	if next.opened and is_instance_valid(gate):
		gate.queue_free()
	_sparks_at(point, Color.html(recipe.color) if recipe != null else Color("#b4ffcf"), 16)
	_play("light")
	paint.queue_redraw()
	hud.close_console()
	_update_hud()
	if should_sync:
		_sync_creator_run()

func _restore_rewrites() -> void:
	var purchases: Array = saves.data.get("rewrites", [])
	rewrites.restore(runner, purchases.map(func(entry): return entry.plan))
	recipes.restore(purchases)
	recipes.configure_player(runner)
	_restore_recipe_objects(purchases)
	diy_rules.clear()
	for entry in purchases:
		var patch: Variant = entry.plan.get("diy")
		var assets: Variant = entry.get("diy_sprites")
		if not rewrite_rules.diy.valid(patch) or not rewrite_rules.diy.matches_assets(patch, assets):
			continue
		for index in range(patch.rules.size()):
			diy_rules.append({"id": "%s/%d" % [entry.id, index], "rule": patch.rules[index], "assets": assets[index]})
	light_effects.clear()
	projectile_effects.clear()
	platform_effects.clear()
	for entry in purchases:
		var effects: Array = entry.plan.get("spawns", [])
		var asset_ids: Array = entry.get("event_sprites", [])
		for i in range(effects.size()):
			var spec: Dictionary = effects[i]
			var effect := {"spec": spec, "sprite_id": asset_ids[i] if i < asset_ids.size() else null}
			if spec.get("motion") == "platform":
				platform_effects[spec.trigger] = effect
			elif rewrite_rules.is_combat_spawn(spec):
				projectile_effects[spec.trigger] = effect
			else:
				light_effects.append(effect)

	var active: Dictionary = {}
	var active_sprite_id: Variant = null
	for entry in purchases:
		var entity: Variant = entry.plan.get("entity")
		if rewrite_rules.entities.valid(entity):
			var icon_id: Variant = entry.get("entity_sprite_id")
			if entity.appearance == "atlas" and not lighting.read_integer(icon_id, 0, 1409403):
				continue
			active = entity
			active_sprite_id = int(icon_id) if icon_id != null else null
	if is_instance_valid(companion) and (companion.spec != active or companion.sprite_id != active_sprite_id):
		companion.queue_free()
		companion = null
	if not active.is_empty() and not is_instance_valid(companion):
		companion = SummonedCompanion.new()
		add_child(companion)
		companion.configure(runner, active, radial, _companion_attack)
		companion.sprite_id = active_sprite_id
		if active_sprite_id != null:
			if sprites.has(active_sprite_id):
				companion.set_icon(sprites[active_sprite_id])
			else:
				_load_light_icon.call_deferred(companion, int(active_sprite_id))

func _companion_attack(origin: Vector2, components: Dictionary) -> Variant:
	var targets: Array[Vector2] = []
	var combat_room := _combat_room()
	if is_instance_valid(combat_room):
		targets = combat_room.combat_targets()
	elif not is_instance_valid(challenge) and combat_active and enemy_health > 0:
		targets.append(ENEMY_POSITION - Vector2(0, 15))
	var attack: Dictionary = components.auto_attack
	var distance := float(attack.range) * float(attack.range)
	var selected: Variant = null
	for target in targets:
		var estimate := origin.distance_squared_to(target)
		if estimate <= distance and _terrain_between(origin, target).is_empty():
			distance = estimate
			selected = target
	if selected == null:
		return null
	var effect := {"damage": int(attack.damage), "slow": components.get("slow_on_hit", {})}
	var hit: Variant = _hit_spawn(selected, selected, effect)
	if hit != null:
		_sparks_at(hit, Color("#f4e1ad"), 9)
		_play("hit")
	return hit

func _valid_event_asset(asset: Variant, randomized: bool) -> bool:
	if not randomized:
		return asset == null or lighting.read_integer(asset, 0, 1409403)
	if not asset is Array or asset.size() > rewrite_rules.catalog.event_light.random_pool.size():
		return false
	for id in asset:
		if not lighting.read_integer(id, 0, 1409403):
			return false
	return true

func _choose_event_asset(effect: Dictionary) -> Variant:
	var asset: Variant = effect.sprite_id
	if not asset is Array:
		return asset
	if asset.is_empty():
		return null
	if asset.size() == 1:
		return asset[0]
	var candidates: Array = asset.filter(func(id): return id != effect.get("last_sprite"))
	var chosen: Variant = candidates[rng.randi_range(0, candidates.size() - 1)]
	effect.last_sprite = chosen
	return chosen

func _star_texture() -> Texture2D:
	var strokes := ["...#...", "...#...", "..###..", "#######", "..###..", "...#...", "...#..."]
	var image := Image.create_empty(7, 7, false, Image.FORMAT_RGBA8)
	for y in range(7):
		for x in range(7):
			if strokes[y][x] == "#":
				image.set_pixel(x, y, Color("#fff3bd") if x == 3 and y == 3 else Color("#efbd6e"))
	return ImageTexture.create_from_image(image)

func _emit_event_lights(trigger: String, event_point: Variant = null, enemy: Dictionary = {}) -> void:
	_run_diy_rules(trigger)
	var context := {"enemy": enemy}
	if event_point is Vector2:
		context.point = event_point
	recipes.dispatch(trigger, runner.clock, context, _execute_recipe_action)
	for effect in light_effects:
		if effect.spec.trigger == trigger:
			_spawn_event_object(effect)
	if projectile_effects.has(trigger) and runner.clock >= projectile_ready_at:
		if _spawn_event_object(projectile_effects[trigger]):
			projectile_ready_at = runner.clock + float(rewrite_rules.catalog.event_light.projectile.cooldown)

func _recipe_description(action: Dictionary) -> String:
	match action.op:
		"guard_window": return "弹反窗口 %d–%d 毫秒" % [int(action.start_ms), int(action.end_ms)]
		"reflect": return "反射弹丸，速度 %d" % int(action.speed)
		"recoil": return "震退，力度 %d" % int(action.speed)
		"invulnerable": return "无敌 %d 毫秒" % int(action.ms)
		"slow_time": return "子弹时间 %d 毫秒" % int(action.ms)
		"expose": return "处决窗口 %d 毫秒" % int(action.ms)
		"projectile": return "发射 %s，速度 %d" % [action.search, int(action.speed)]
		"spawn_pickup":
			var label := "生成一次性物品 %s" % action.search
			return label + ("，等待拾取" if action.ms == 0 else "，保留 %.2f 秒" % (float(action.ms) / 1000.0))
		"spawn_field":
			var shapes := {"flame": "火焰圆环", "mist": "雾环", "energy": "能量环"}
			var lifetime := "持续存在" if action.ms == 0 else "持续 %.2f 秒" % (float(action.ms) / 1000.0)
			var anchor := "围绕角色" if action.anchor == "player" else "留在原地"
			return "%s · %s · 半径 %d · 发光范围 %d · 每 %.2f 秒生效 · %s" % [
				shapes[action.style], anchor, int(action.radius), int(action.light_radius), float(action.every_ms) / 1000.0, lifetime]
		"apply_buff":
			var effects := {"haste": "加速", "jump": "跳跃强化", "invulnerable": "无敌",
				"defense": "减伤", "slow": "减速", "vulnerable": "易伤"}
			var target := {"player": "自身", "enemy": "被命中的敌人", "area": "范围内敌人"}
			return "%s获得%s · %.2f 秒" % [target[action.target], effects[action.effect], float(action.ms) * 0.001]
		"damage_target": return "目标受到 %.2f 点伤害" % (float(action.damage_milli) * 0.001)
		"play_vfx": return "播放像素特效 %s · %s · %d 像素" % [action.effect, action.color, int(action.size)]
		"area_damage": return "范围内每个敌人受到 %.2f 点伤害" % (float(action.damage_milli) / 1000.0)
		"modify_health": return "恢复 %d 生命" % int(action.amount)
		"absorb_damage": return "吸收 %d 点伤害，最多持续 %.2f 秒" % [int(action.points), float(action.ms) / 1000.0]
		"status":
			var labels := {"slow": "敌人减速", "haste": "自身加速", "jump": "自身跳高"}
			return "%s（强度 %d，%d 毫秒）" % [labels[action.effect], int(action.strength), int(action.ms)]
	return ""

func _execute_recipe_action(action: Dictionary, context: Dictionary, recipe_id: String, assets: Dictionary) -> void:
	match action.op:
		"apply_buff":
			_apply_recipe_buff(action, context, recipe_id)
		"damage_target":
			var enemy: Dictionary = context.get("enemy", {})
			if not enemy.is_empty() and enemy.alive.call():
				enemy.damage.call(float(action.damage_milli) * 0.001)
		"play_vfx":
			_play_recipe_vfx(action, context, recipe_id, assets[action.id])
		"spawn_field":
			_spawn_recipe_field(action, context, recipe_id, assets)
		"area_damage":
			if _deal_area_damage(context.point, float(context.radius), float(action.damage_milli) / 1000.0):
				context.field.mark_damage_hit()
		"absorb_damage":
			runner.apply_damage_shield(float(action.points), float(action.ms) / 1000.0)
		"modify_health":
			var before: float = runner.health
			runner.modify_health(float(action.amount))
			if runner.health > before:
				_sparks_at(runner.global_position - Vector2(0, 11), Color("#9ce6a5"), 13)
				_play("light")
		"spawn_pickup":
			_spawn_recipe_pickup(action, context, recipe_id, int(assets[action.id]))
		"status":
			var seconds := float(action.ms) / 1000.0
			if action.effect == "slow":
				context.apply_slow.call({"strength": action.strength, "seconds": seconds})
			else:
				rewrites.apply_recipe_status(action.effect, int(action.strength), seconds)
		"projectile":
			if runner.clock < projectile_ready_at:
				return
			projectile_ready_at = runner.clock + float(rewrite_rules.catalog.event_light.projectile.cooldown)
			_prune_event_objects()
			var item := CreatedLight.new()
			add_child(item)
			var asset_id: int = int(assets[action.id])
			var origin := runner.global_position + Vector2(runner.facing * 17, -12)
			var spec := {"mode": "flying", "radius": 18, "idle_radius": 18, "color": action.color,
				"duration": float(action.ms) / 1000.0, "projectile_speed": action.speed, "twinkle": true}
			item.configure(runner, spec, sprites.get(asset_id), radial, origin)
			var revision := recipes.revision(recipe_id)
			var on_hit := func(point: Vector2, slow: Callable, enemy: Dictionary):
				recipes.dispatch("projectile_hit", runner.clock,
					{"recipe_id": recipe_id, "revision": revision, "source": action.id, "point": point, "apply_slow": slow, "enemy": enemy}, _execute_recipe_action)
			item.flight_step.connect(_projectile_step.bind(spec, on_hit))
			event_lights.append(item)
			if not sprites.has(asset_id):
				_load_light_icon(item, asset_id)

func _district_enemy_scope() -> Dictionary:
	return {"state": enemy_impact_slow.buffs, "point": ENEMY_POSITION - Vector2(0, 15),
		"alive": func(): return combat_active and enemy_health > 0.0,
		"damage": _damage_district_enemy}

func _on_recipe_enemy_struck(enemy: Dictionary) -> void:
	_emit_event_lights("hit", enemy.point, enemy)

func _enemy_buff_targets() -> Array:
	var room := _combat_room()
	if is_instance_valid(room):
		return room.buff_targets()
	if not is_instance_valid(challenge) and combat_active and enemy_health > 0:
		return [_district_enemy_scope()]
	return []

func _apply_recipe_buff(action: Dictionary, context: Dictionary, recipe_id: String) -> void:
	var targets: Array = [{}]
	if action.target == "enemy":
		var enemy: Dictionary = context.get("enemy", {})
		targets = [] if enemy.is_empty() else [enemy]
	elif action.target == "area":
		var radius := float(context.radius)
		var origin: Vector2 = context.point
		targets = _enemy_buff_targets().filter(func(enemy):
			return origin.distance_squared_to(enemy.point) <= radius * radius and _visible_to_field(origin, enemy.point))
	for enemy in targets:
		if not enemy.is_empty() and not enemy.alive.call():
			continue
		var state: RefCounted = runner.recipe_buffs if enemy.is_empty() else enemy.state
		var revision := recipes.revision(recipe_id)
		if state.apply(action, recipe_id, revision, runner.clock):
			_dispatch_buff_event("buff_applied", {"recipe_id": recipe_id, "revision": revision, "source": action.id}, enemy)

func _advance_recipe_buffs(state: RefCounted, enemy: Dictionary) -> void:
	var events: Array = state.advance(runner.clock, recipes.is_current)
	for scheduled in events:
		if not enemy.is_empty() and not enemy.alive.call():
			return
		_dispatch_buff_event(scheduled.event, scheduled.entry, enemy)

func _dispatch_buff_event(event: String, entry: Dictionary, enemy: Dictionary) -> void:
	var context := {"recipe_id": entry.recipe_id, "revision": entry.revision, "source": entry.source,
		"point": enemy.get("point", runner.global_position - Vector2(0, 12))}
	if not enemy.is_empty():
		context.enemy = enemy
	recipes.dispatch(event, runner.clock, context, _execute_recipe_action)

func _play_recipe_vfx(action: Dictionary, context: Dictionary, recipe_id: String, asset: Dictionary) -> void:
	var revision := recipes.revision(recipe_id)
	var anchor: Vector2 = runner.global_position - Vector2(0, 12)
	if action.anchor == "event":
		anchor = context.get("point", anchor)
	var started := Time.get_ticks_msec()
	var texture: Texture2D = await creator.effect_sheet(asset)
	if texture == null or not is_inside_tree() or not recipes.is_current(recipe_id, revision):
		return
	var initial := floori(float(Time.get_ticks_msec() - started) * float(asset.fps) / 1000.0)
	var last := int(asset.frames) - 1
	if initial > last:
		return
	var effect := Sprite2D.new()
	effect.texture = texture
	effect.hframes = int(asset.columns)
	effect.vframes = ceili(float(asset.frames) / float(asset.columns))
	effect.frame = initial
	effect.centered = false
	effect.offset = -Vector2(float(asset.x), float(asset.y))
	effect.scale = Vector2.ONE * float(action.size) / maxf(float(asset.width), float(asset.height))
	effect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	effect.z_index = 11
	var material := CanvasItemMaterial.new()
	material.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	effect.material = material
	add_child(effect)
	effect.global_position = anchor
	var track := effect.create_tween()
	track.tween_method(func(frame): effect.frame = floori(frame), float(initial), float(last) + 0.999,
		float(last + 1 - initial) / float(asset.fps))
	track.tween_callback(effect.queue_free)

func _restore_recipe_objects(purchases: Array) -> void:
	var claimed: Array = saves.data.get("claimed_recipe_pickups", [])
	for key in recipe_fields.keys():
		var active_field: Variant = recipe_fields[key]
		if not is_instance_valid(active_field):
			recipe_fields.erase(key)
		elif not recipes.is_current(active_field.get_meta("recipe_id"), active_field.get_meta("revision")):
			active_field.queue_free()
			recipe_fields.erase(key)
	for item in pickups:
		if is_instance_valid(item) and item.persistent and (
				not recipes.is_current(item.get_meta("recipe_id"), item.get_meta("revision")) or item.object_key in claimed):
			item.queue_free()
	for purchase in purchases:
		if not purchase.has("installed_origin"):
			continue
		var anchor: Array = purchase.installed_origin
		recipes.dispatch("install", runner.clock,
			{"revision": purchase.id, "point": Vector2(float(anchor[0]), float(anchor[1]))}, _execute_recipe_action)

func _spawn_recipe_field(action: Dictionary, context: Dictionary, recipe_id: String, assets: Dictionary) -> void:
	var registered_revision := recipes.revision(recipe_id)
	var key := "%s/%s" % [registered_revision, action.id]
	var point: Vector2 = context.get("point", runner.global_position - Vector2(0, 12))
	var existing: Variant = recipe_fields.get(key)
	if is_instance_valid(existing) and not existing.is_queued_for_deletion():
		if not existing.persistent:
			existing.renew(point)
		return
	var aura := RecipeField.new()
	add_child(aura)
	aura.global_position = point
	var source: String = action.id
	aura.set_meta("recipe_id", recipe_id)
	aura.set_meta("revision", registered_revision)
	aura.configure(runner, action, radial, func(center: Vector2, radius: float):
		recipes.dispatch("field_tick", runner.clock,
			{"recipe_id": recipe_id, "revision": registered_revision, "source": source, "point": center, "radius": radius, "field": aura},
			_execute_recipe_action)
	)
	recipe_fields[key] = aura
	for layer in action.get("layers", []):
		_load_light_icon(aura, int(assets[layer.id]), layer.id)

func _deal_area_damage(origin: Vector2, radius: float, damage: float) -> bool:
	var combat_room := _combat_room()
	if is_instance_valid(combat_room):
		return combat_room.damage_area(origin, radius, damage, _visible_to_field)
	if is_instance_valid(challenge) or not combat_active or enemy_health <= 0:
		return false
	var target := ENEMY_POSITION - Vector2(0, 15)
	if origin.distance_squared_to(target) > radius * radius or not _visible_to_field(origin, target):
		return false
	_damage_district_enemy(damage)
	return true

func _damage_district_enemy(damage: float) -> void:
	if enemy_health <= 0.0 or not combat_active:
		return
	var vulnerability: int = enemy_impact_slow.buffs.magnitude("vulnerable", runner.clock)
	enemy_health -= damage * (1.0 + float(vulnerability) * 0.20)
	hit_flash = 0.075
	_sparks_at(ENEMY_POSITION - Vector2(0, 15), Color("#ffb274"), 6)
	if enemy_health <= 0:
		_complete_fight()

func _visible_to_field(from: Vector2, to: Vector2) -> bool:
	return from.distance_squared_to(to) < 0.01 or _terrain_between(from, to).is_empty()

func _spawn_recipe_pickup(action: Dictionary, context: Dictionary, recipe_id: String, asset_id: int) -> void:
	var revision_id := recipes.revision(recipe_id)
	var key := "%s/%s" % [revision_id, action.id]
	var persistent: bool = action.ms == 0
	pickups = pickups.filter(func(item): return is_instance_valid(item) and not item.is_queued_for_deletion())
	if persistent:
		if key in saves.data.get("claimed_recipe_pickups", []) or pickups.any(func(item): return item.object_key == key):
			return
	else:
		var temp := pickups.filter(func(item): return not item.persistent)
		if temp.size() >= 8:
			temp[0].queue_free()
	var item := RecipePickup.new()
	add_child(item)
	item.global_position = context.get("point", runner.global_position + Vector2(runner.facing * 18, -8))
	item.object_key = key
	item.set_meta("recipe_id", recipe_id)
	item.set_meta("revision", revision_id)
	item.configure(runner, sprites.get(asset_id), action,
		_collect_recipe_pickup.bind(item, recipe_id, revision_id, String(action.id)))
	pickups.append(item)
	if not sprites.has(asset_id):
		_load_light_icon(item, asset_id)

func _collect_recipe_pickup(item: Node2D, recipe_id: String, revision_id: String, source: String) -> bool:
	if not recipes.is_current(recipe_id, revision_id):
		return true
	if runner.health >= runner.max_health and recipes.has_pickup_effect(recipe_id, source, "modify_health"):
		return false
	if item.persistent:
		var next: Dictionary = saves.data.duplicate(true)
		var claims: Array = next.get("claimed_recipe_pickups", [])
		if item.object_key in claims:
			return true
		claims.append(item.object_key)
		next.claimed_recipe_pickups = claims
		if not saves.update(next):
			return false
	recipes.dispatch("pickup", runner.clock,
		{"recipe_id": recipe_id, "revision": revision_id, "source": source, "point": item.global_position}, _execute_recipe_action)
	return true

func _run_diy_rules(trigger: String) -> void:
	for binding in diy_rules:
		var rule: Dictionary = binding.rule
		if rule.event != trigger or runner.clock < float(diy_ready.get(binding.id, 0.0)):
			continue
		var on_ground: bool = runner.is_on_floor()
		if (rule.condition == "airborne" and on_ground) or (rule.condition == "grounded" and not on_ground):
			continue
		diy_ready[binding.id] = runner.clock + float(rule.cooldown_ms) / 1000.0
		var spawned := {}
		var asset_index := 0
		for action in rule.actions:
			var time := float(action.duration_ms) / 1000.0
			match action.op:
				"spawn":
					var resource: int = int(binding.assets[asset_index])
					asset_index += 1
					spawned[action.id] = _make_diy_object(action, resource, time)
					if action.radius > 0:
						_open_gate_with_spawn(trigger)
				"scale_over_time":
					var object: Variant = spawned.get(action.target)
					if is_instance_valid(object):
						object.set_scale_curve(float(action.start_pct) / 100.0, float(action.end_pct) / 100.0, time)
				"player_buff":
					rewrites.apply_diy_buff(action.effect, int(action.strength), time)
				"platform":
					if runner.clock >= platform_ready_at:
						_place_platform({"width": action.width, "placement": action.placement,
							"radius": 0, "color": action.color, "duration": time}, null)

func _make_diy_object(action: Dictionary, resource: int, time: float) -> Node2D:
	_prune_event_objects()
	var object := CreatedLight.new()
	add_child(object)
	var flying: bool = action.motion == "forward"
	var origin: Vector2 = runner.global_position + Vector2(runner.facing * (21 if flying else 14), -13)
	object.configure(runner, {"mode": "flying" if flying else "placed", "radius": action.radius,
		"idle_radius": action.radius, "color": action.color, "duration": time, "twinkle": true},
		sprites.get(resource), radial, origin)
	event_lights.append(object)
	if not sprites.has(resource):
		_load_light_icon(object, resource)
	_sparks_at(origin, Color.html(action.color), 4)
	return object

func _try_platform(trigger: String) -> void:
	if not platform_effects.has(trigger) or runner.clock < platform_ready_at:
		return
	var effect: Dictionary = platform_effects[trigger]
	if _place_platform(effect.spec, _choose_event_asset(effect)):
		_open_gate_with_spawn(trigger)

func _place_platform(spec: Dictionary, asset: Variant) -> bool:
	var config: Dictionary = rewrite_rules.catalog.event_light.platform
	platforms = platforms.filter(func(item): return is_instance_valid(item) and not item.is_queued_for_deletion())
	if platforms.size() >= int(config.max_active):
		return false
	var width := float(spec.width)
	var x_offset := 36 * int(runner.facing) if spec.placement == "ahead" else 0
	var base: Vector2 = runner.global_position + Vector2(x_offset, 0)
	var probe := PhysicsShapeQueryParameters2D.new()
	var shape := RectangleShape2D.new()
	shape.size = Vector2(width, CreatedPlatform.THICKNESS)
	probe.shape = shape
	probe.collision_mask = 1
	var space := get_world_2d().direct_space_state
	for offset in [6.0, 12.0, -7.0, -15.0]:
		var top := base + Vector2(0, offset)
		probe.transform = Transform2D(0.0, top + Vector2(0, CreatedPlatform.THICKNESS * 0.5))
		if not space.intersect_shape(probe, 1).is_empty():
			continue
		var platform := CreatedPlatform.new()
		add_child(platform)
		platform.configure(runner, spec, sprites.get(asset), radial, top)
		platforms.append(platform)
		platform_ready_at = runner.clock + float(config.cooldown)
		if asset != null and not sprites.has(asset):
			_load_light_icon(platform, int(asset))
		_sparks_at(top, Color.html(spec.color), 7)
		return true
	return false

func _prune_event_objects() -> void:
	event_lights = event_lights.filter(func(item): return is_instance_valid(item) and not item.is_queued_for_deletion())
	if event_lights.size() >= 8:
		var oldest: Node2D = event_lights.pop_front()
		oldest.queue_free()

func _spawn_event_object(effect: Dictionary) -> bool:
	var spec: Dictionary = effect.spec
	var forward: bool = spec.get("motion") == "forward"
	var trap: bool = spec.get("motion") == "trap"
	var combat := rewrite_rules.is_combat_spawn(spec)
	var offset := 4 if combat else (17 if forward else -5)
	var point: Vector2 = runner.global_position + Vector2(runner.facing * offset, -12)
	if trap:
		var probe: Vector2 = runner.global_position + Vector2(-7 * runner.facing, -5)
		var surface := _terrain_between(probe, probe + Vector2(0, 21))
		if surface.is_empty() or Vector2(surface.normal).y > -0.7:
			return false
		point = Vector2(surface.position) - Vector2(0, 7)
	_prune_event_objects()
	var item := CreatedLight.new()
	add_child(item)
	var recipe := {"mode": "trap" if trap else ("flying" if forward else "placed"), "radius": spec.radius, "idle_radius": spec.radius,
		"duration": spec.duration, "color": spec.color, "twinkle": true}
	if trap:
		var config: Dictionary = rewrite_rules.catalog.event_light.trap
		recipe.arm_delay = config.arm_delay
		recipe.trap_range = config.range
		item.trap_scan.connect(_trap_scan.bind(spec))
	elif combat:
		recipe.projectile_speed = rewrite_rules.catalog.event_light.projectile.speed
		item.flight_step.connect(_projectile_step.bind(spec))
	var asset_id: Variant = _choose_event_asset(effect)
	item.configure(runner, recipe, sprites.get(asset_id, star_icon if "star" in String(spec.search).to_lower() else null), radial, point)
	event_lights.append(item)
	if asset_id != null and not sprites.has(asset_id):
		_load_light_icon(item, int(asset_id))
	_sparks_at(point, Color.html(spec.color), 5)
	_open_gate_with_spawn(spec.trigger)
	return true

func _open_gate_with_spawn(trigger: String) -> void:
	if is_instance_valid(gate) and trigger in rewrite_rules.catalog.event_light.opening_triggers:
		var next: Dictionary = saves.data.duplicate(true)
		next.opened = true
		if saves.update(next):
			gate.queue_free()

func _terrain_between(from: Vector2, to: Vector2) -> Dictionary:
	var query := PhysicsRayQueryParameters2D.create(from, to, 1)
	query.hit_from_inside = true
	return get_world_2d().direct_space_state.intersect_ray(query)

func _projectile_step(source: Node2D, from: Vector2, to: Vector2, spec: Dictionary, on_hit: Callable = Callable()) -> void:
	if source.is_queued_for_deletion():
		return
	var wall := _terrain_between(from, to)
	var end: Vector2 = wall.get("position", to)
	var contact: Variant = _hit_spawn(from, end, spec, on_hit)
	if contact != null:
		_spawn_impact(source, contact, spec)
	elif not wall.is_empty():
		_sparks_at(end, Color.html(spec.color), 7)
		source.queue_free()

func _trap_scan(source: Node2D, center: Vector2, spec: Dictionary) -> void:
	var reach := float(rewrite_rules.catalog.event_light.trap.range)
	for sign_value in [source.facing, -source.facing]:
		var edge := center + Vector2(reach * sign_value, 0)
		var wall := _terrain_between(center, edge)
		var contact: Variant = _hit_spawn(center, wall.get("position", edge), spec)
		if contact != null:
			_spawn_impact(source, contact, spec)
			return

func _hit_spawn(from: Vector2, to: Vector2, spec: Dictionary, on_hit: Callable = Callable()) -> Variant:
	var combat_room := _combat_room()
	if is_instance_valid(combat_room):
		return combat_room.hit_spawn(from, to, spec, on_hit)
	if is_instance_valid(challenge) or not combat_active or enemy_health <= 0:
		return null
	var bounds := Rect2(ENEMY_POSITION - Vector2(13, 29), Vector2(26, 29))
	var contact: Variant = CreatedLight.flight_contact(from, to, bounds)
	if contact != null:
		enemy_impact_slow.apply(spec.get("slow", {}), rewrites.clock)
		if int(spec.get("damage", 0)) > 0:
			_damage_district_enemy(float(spec.damage))
		if on_hit.is_valid():
			on_hit.call(contact, func(slow): enemy_impact_slow.apply(slow, rewrites.clock), _district_enemy_scope())
	return contact

func _spawn_impact(source: Node2D, where: Vector2, spec: Dictionary) -> void:
	var tint := Color.html(spec.color)
	_sparks_at(where, tint.lightened(0.4), 17)
	_impact(where, tint, 0.024, 2.4)
	_play("hit")
	source.queue_free()

func _clear_event_lights() -> void:
	for key in recipe_fields.keys():
		var aura: Variant = recipe_fields[key]
		if not is_instance_valid(aura) or not aura.persistent:
			if is_instance_valid(aura):
				aura.queue_free()
			recipe_fields.erase(key)
	for item in pickups:
		if is_instance_valid(item) and not item.persistent:
			item.queue_free()
	pickups = pickups.filter(func(item): return is_instance_valid(item) and item.persistent)
	for light in event_lights:
		if is_instance_valid(light):
			light.queue_free()
	event_lights.clear()
	for platform in platforms:
		if is_instance_valid(platform):
			platform.queue_free()
	platforms.clear()

func _restore_world_maps() -> void:
	for record in saves.data.get("world_maps", []):
		if record is Dictionary and record.get("id") is String and rewrite_rules.valid_challenge(record.get("spec")) and record.spec.has("environment"):
			_mount_world_map(record)
	_update_world_bounds()

func _mount_world_map(record: Dictionary) -> void:
	var first := world.rooms.size()
	world.append_map(record)
	for entry in world.rooms.slice(first):
		_wire_world_room(entry.node)

func _wire_world_room(room: Node2D) -> void:
	if room is CombatArena:
		room.feedback.connect(_combat_trial_feedback)
		room.enemy_struck.connect(_on_recipe_enemy_struck)
	elif room is ChallengeArena:
		room.bridge_deploying.connect(_bridge_deploying)
		room.beacon_collected.connect(_challenge_pickup)
		room.rule_fired.connect(_challenge_rule_fired)

func _update_world_bounds() -> void:
	world_entrance.collision_layer = 0 if int(saves.data.stage) == 3 and not world.rooms.is_empty() else 1
	camera.limit_right = world.right_bound()
	scenery.set_layout(world.visual_sections(), world.walkways(), float(world.right_bound()))

func _combat_room() -> Node2D:
	if challenge is CombatArena:
		return challenge
	if not world.active.is_empty() and world.active.node is CombatArena:
		return world.active.node
	return null

func _tick_world(delta: float) -> bool:
	var reach := 38.0 + rewrites.count("attack_reach") * 8.0
	var room := world.update_activity(false, reach)
	if world.rooms.is_empty() or runner.global_position.x < WorldExtension.START.x:
		return false
	notice_left = maxf(0.0, notice_left - delta)
	challenge_rule_notice_left = maxf(0.0, challenge_rule_notice_left - delta)
	if runner.global_position.y > 302.0 or runner.health <= 0:
		if world.active.is_empty():
			world.recover()
		else:
			_retry_world_room(world.active)
	elif room is CombatArena:
		room.tick(delta, reach, 1 + rewrites.count("attack_power"), rewrites.enemy_speed())
	return true

func _retry_world_room(entry: Dictionary) -> void:
	_clear_event_lights()
	world.reset_room(entry)
	_wire_world_room(entry.node)
	camera.reset_smoothing()
	_play("hurt")

func _world_room_finished(entry: Dictionary, success: bool) -> void:
	if not success:
		_retry_world_room(entry)
		return
	var state: Dictionary = saves.data.duplicate(true)
	for record in state.get("world_maps", []):
		if record.id != entry.id or int(record.completed_rooms) != entry.index:
			continue
		record.completed_rooms = entry.index + 1
		record.elapsed_ms = int(record.elapsed_ms) + roundi(entry.node.elapsed_time * 1000.0)
		var last_room: bool = record.completed_rooms == record.spec.stages.size()
		if last_room:
			var reward := rewrite_rules.challenge_reward(record.spec)
			state.balance = int(state.balance) + reward
			if not offline:
				var pending: Array = state.get("trial_pending", [])
				pending.append({"request_id": entry.id, "attempt_id": Crypto.new().generate_random_bytes(16).hex_encode(),
					"cleared": true, "collected": record.completed_rooms, "elapsed_ms": mini(86400000, record.elapsed_ms)})
				state.trial_pending = pending
			notice_for_challenge = "扩建区探索完成  ·  +%d 异常值" % reward
		else:
			notice_for_challenge = "路线已接通，继续向右"
		if saves.update(state):
			world.clear_room(entry)
			notice_left = 4.5
			_play("finish")
			if last_room and not offline:
				_sync_creator_run()
		else:
			_retry_world_room(entry)
		return

func _restore_lights() -> void:
	for entry in saves.data.lights:
		if entry is Dictionary and lighting.valid(entry.get("plan")):
			_spawn_light(entry)

func _spawn_light(entry: Dictionary) -> void:
	var sprite_id: Variant = entry.get("sprite_id")
	var item: Node2D
	if entry.plan.mode == "screen":
		var fixed_light := ScreenLight.new()
		screen_lights.add_child(fixed_light)
		fixed_light.configure(entry.plan, sprites.get(sprite_id), radial)
		item = fixed_light
	else:
		var world_light := CreatedLight.new()
		add_child(world_light)
		var point := Vector2(float(entry.x), float(entry.y))
		world_light.configure(runner, entry.plan, sprites.get(sprite_id), radial, point)
		item = world_light
	lights.append(item)
	if sprite_id != null and not sprites.has(sprite_id):
		_load_light_icon(item, int(sprite_id))

func _load_light_icon(item: Node2D, sprite_id: int, layer_id: String = "") -> void:
	if sprites.has(sprite_id):
		_apply_sprite(item, layer_id, sprites[sprite_id])
		return
	var waiting: bool = pending_sprite_ids.has(sprite_id)
	if not waiting:
		pending_sprite_ids[sprite_id] = []
	if is_instance_valid(item):
		pending_sprite_ids[sprite_id].append({"target": weakref(item), "layer": layer_id})
	if waiting:
		return
	var icon: Texture2D = await creator.icon(sprite_id)
	var subscribers: Array = pending_sprite_ids[sprite_id]
	pending_sprite_ids.erase(sprite_id)
	if icon == null:
		return
	sprites[sprite_id] = icon
	for subscriber in subscribers:
		var target: Variant = subscriber.target.get_ref()
		if is_instance_valid(target):
			_apply_sprite(target, subscriber.layer, icon)

func _apply_sprite(item: Node2D, layer_id: String, icon: Texture2D) -> void:
	if not is_instance_valid(item):
		return
	if layer_id.is_empty():
		item.set_icon(icon)
	else:
		item.set_layer_texture(layer_id, icon)

func _restart() -> void:
	if saves.update({"balance": SaveStore.STARTING_BALANCE, "lights": [], "opened": false, "stage": 0}):
		get_tree().reload_current_scene()
	else:
		hud.show_restart_error()
		_report_state("restart_save_failed")
