extends Node2D

signal finished(success: bool)

const Weather := preload("res://scripts/scene_weather.gd")
const ENTRY_FLOOR := 214.0
var connected_to_world := false
var environment: Dictionary = {}
var elapsed_time := 0.0
var collected := 0
var target_count := 1
var platform_rects: Array[Rect2] = []
var _runner: CharacterBody2D
var _exit := Vector2.ZERO
var _extent := 480.0
var _accent: Color
var _live := true

func configure(spec: Dictionary, player: CharacterBody2D, _radial: Texture2D) -> void:
	_runner = player
	environment = spec.environment
	_accent = Color.html(environment.accent)
	var start := Rect2(0, ENTRY_FLOOR, 111, 32)
	_add_platform(start)
	var x := start.end.x
	var y := start.position.y
	for entry in spec.route:
		x += float(entry.gap)
		y -= float(entry.rise)
		var platform := Rect2(x, y, float(entry.width), 16)
		_add_platform(platform)
		x = platform.end.x
	_exit = Vector2(x - 20, y)
	_extent = maxf(480.0, x + 45.0)
	queue_redraw()

func _add_platform(rect: Rect2) -> void:
	platform_rects.append(rect)
	var body := StaticBody2D.new()
	body.position = rect.get_center()
	var collider := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = rect.size
	collider.shape = shape
	body.add_child(collider)
	add_child(body)

func spawn_position() -> Vector2:
	return to_global(Vector2(43, 210))

func right_bound() -> float:
	return to_global(Vector2(_extent, 0)).x

func world_exit() -> Vector2:
	var final: Rect2 = platform_rects.back()
	return to_global(Vector2(final.end.x, final.position.y))

func restore_world_clearance() -> void:
	_live = false
	collected = target_count

func _physics_process(delta: float) -> void:
	if not _live:
		return
	elapsed_time += delta
	var player := to_local(_runner.global_position)
	if player.y > 315.0:
		_live = false
		finished.emit(false)
	elif (absf(player.x - _exit.x) < 14.0 or (connected_to_world and player.x >= _exit.x)) and absf(player.y - _exit.y) < 16.0:
		_live = false
		collected = 1
		finished.emit(true)

func _draw() -> void:
	if platform_rects.is_empty():
		return
	if not connected_to_world:
		Weather.backdrop(self, Rect2(-16, -65, _extent + 32, 368), environment.theme, _accent)
		draw_rect(Rect2(-16, 184, _extent + 32, 121), Color(0.04, 0.08, 0.13, 0.30))
	for rect in platform_rects:
		draw_rect(rect, Color("#263b48"))
		draw_rect(Rect2(rect.position, Vector2(rect.size.x, 3)), _accent.lightened(0.42))
		draw_rect(Rect2(rect.position + Vector2(0, 3), Vector2(rect.size.x, 2)), Color("#172632"))
		for x in range(7, int(rect.size.x) - 4, 21):
			draw_rect(Rect2(rect.position + Vector2(x, 7), Vector2(9, 3)), Color("#385969"))
	draw_rect(Rect2(_exit - Vector2(11, 35), Vector2(22, 35)), Color("#19313d"))
	draw_rect(Rect2(_exit - Vector2(8, 29), Vector2(16, 29)), Color("#0f1f2d"))
	draw_rect(Rect2(_exit - Vector2(8, 32), Vector2(16, 2)), _accent)
	draw_line(_exit - Vector2(5, 16), _exit + Vector2(5, -16), _accent)
	draw_line(_exit + Vector2(2, -20), _exit + Vector2(5, -16), _accent)
	draw_line(_exit + Vector2(2, -12), _exit + Vector2(5, -16), _accent)
