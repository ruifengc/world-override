extends Node2D

signal room_finished(entry: Dictionary, success: bool)

const Explore := preload("res://scripts/exploration_room.gd")
const Combat := preload("res://scripts/combat_arena.gd")
const Beacons := preload("res://scripts/challenge_arena.gd")
const START := Vector2(1662, 220)
const BASELINE := 220.0

var active: Dictionary = {}
var rooms: Array[Dictionary] = []
var _maps := {}
var _edge := START
var _terminal: StaticBody2D
var _decks: Array[Rect2] = []
var _painter := Node2D.new()
var _runner: CharacterBody2D
var _radial: Texture2D
var _recipes: RefCounted

func configure(player: CharacterBody2D, radial: Texture2D, recipes: RefCounted) -> void:
	_runner = player
	_radial = radial
	_recipes = recipes
	_painter.z_index = 2
	add_child(_painter)
	_painter.draw.connect(_draw_decks)

func append_map(record: Dictionary) -> void:
	if _maps.has(record.id):
		return
	_maps[record.id] = true
	if is_instance_valid(_terminal):
		_terminal.collision_layer = 0
		_terminal.queue_free()
		_decks.pop_back()
	for index in range(record.spec.stages.size()):
		var entry := {"id": record.id, "index": index, "spec": record.spec.stages[index],
			"environment": record.spec.environment, "title": record.spec.name,
			"cleared": index < int(record.get("completed_rooms", 0))}
		entry.origin = _connect_to_baseline()
		_build_room(entry)
		rooms.append(entry)
		_edge = entry.edge
	var deck := Rect2(_edge, Vector2(54, 22))
	_decks.append(deck)
	_terminal = StaticBody2D.new()
	_terminal.collision_mask = 0
	add_child(_terminal)
	_add_collider(_terminal, deck)
	_add_collider(_terminal, Rect2(_edge.x + 54, -320, 12, 650))
	_painter.queue_redraw()

func _connect_to_baseline() -> Vector2:
	for i in range(4):
		var x := _edge.x + i * 24.0
		var y := lerpf(_edge.y, BASELINE, float(i + 1) * 0.25)
		var deck := Rect2(x, y, 24.0, 22.0)
		_decks.append(deck)
		var body := StaticBody2D.new()
		body.collision_mask = 0
		add_child(body)
		_add_collider(body, deck)
	return Vector2(_edge.x + 96.0, BASELINE)

func _build_room(entry: Dictionary) -> void:
	var node: Node2D
	var entrance_y: float
	if entry.spec.has("waves"):
		node = Combat.new()
		node.recipes = _recipes
		entrance_y = Combat.FLOOR
	elif entry.spec.has("steps"):
		node = Beacons.new()
		entrance_y = Beacons.ENTRY_FLOOR
	else:
		node = Explore.new()
		entrance_y = Explore.ENTRY_FLOOR
	node.connected_to_world = true
	node.environment = entry.environment
	node.position = Vector2(entry.origin.x, BASELINE - entrance_y)
	add_child(node)
	node.configure(entry.spec.merged({"environment": entry.environment}), _runner, _radial)
	node.set_physics_process(false)
	entry.node = node
	entry.edge = node.world_exit()
	node.finished.connect(_on_room_finished.bind(entry, node), CONNECT_DEFERRED)
	if not entry.has("barrier"):
		var barrier := StaticBody2D.new()
		barrier.collision_mask = 0
		add_child(barrier)
		_add_collider(barrier, Rect2(entry.edge.x + 5, -330, 7, 665))
		entry.barrier = barrier
	entry.barrier.collision_layer = 0 if entry.cleared else 1
	if entry.cleared:
		node.restore_world_clearance()

func _add_collider(body: StaticBody2D, rectangle: Rect2) -> void:
	var shape := RectangleShape2D.new()
	shape.size = rectangle.size
	var collider := CollisionShape2D.new()
	collider.shape = shape
	collider.position = rectangle.get_center()
	body.add_child(collider)

func right_bound() -> int:
	return int(_edge.x + 54.0) if not rooms.is_empty() else int(START.x)

func walkways() -> Array[Rect2]:
	return _decks.duplicate()

func visual_sections() -> Array[Dictionary]:
	var sections: Array[Dictionary] = []
	var last_edge := START.x
	for entry in rooms:
		if sections.is_empty() or sections[-1].id != entry.id:
			sections.append({"id": entry.id, "start": last_edge, "environment": entry.environment, "surfaces": []})
		var surfaces: Array = sections[-1].surfaces
		var node: Node2D = entry.node
		if node is Combat:
			surfaces.append(Rect2(node.to_global(Vector2(0, Combat.FLOOR)), Vector2(480, 1)))
		else:
			for rect: Rect2 in node.platform_rects:
				surfaces.append(Rect2(node.to_global(rect.position), rect.size))
		last_edge = entry.edge.x
	return sections

func _room_at(x: float) -> Dictionary:
	for room in rooms:
		if x >= room.origin.x + 10 and x < room.edge.x + 15:
			return room
		if not room.cleared:
			break
	return {}

func update_activity(paused: bool, reach: float) -> Node2D:
	var entry := _room_at(_runner.global_position.x) if not paused else {}
	if entry.get("cleared", true):
		entry = {}
	if entry != active:
		if not active.is_empty() and is_instance_valid(active.node):
			active.node.set_physics_process(false)
		active = entry
	if active.is_empty():
		return null
	var node: Node2D = active.node
	node.set_physics_process(true)
	if node is Beacons:
		node.blade_reach = reach
	return node

func pause() -> void:
	update_activity(true, 0.0)

func _on_room_finished(success: bool, entry: Dictionary, source: Node2D) -> void:
	if entry.node == source and not entry.cleared and not source.is_queued_for_deletion():
		room_finished.emit(entry, success)

func clear_room(entry: Dictionary) -> void:
	entry.cleared = true
	entry.barrier.collision_layer = 0
	entry.node.set_physics_process(false)
	_painter.queue_redraw()

func reset_room(entry: Dictionary) -> void:
	entry.node.queue_free()
	_build_room(entry)
	_runner.reset_at(entry.node.spawn_position())

func recover() -> void:
	var point := START - Vector2(40, 4)
	for room in rooms:
		if _runner.global_position.x >= room.origin.x:
			point = room.node.spawn_position()
		if not room.cleared:
			break
	_runner.reset_at(point)

func _draw_decks() -> void:
	for rect in _decks:
		_painter.draw_rect(rect, Color("#253640"))
		_painter.draw_rect(Rect2(rect.position, Vector2(rect.size.x, 3)), Color("#75878a"))
		_painter.draw_rect(Rect2(rect.position + Vector2(0, 4), Vector2(rect.size.x, 3)), Color("#18262f"))
		_painter.draw_rect(Rect2(rect.position + Vector2(5, 10), Vector2(rect.size.x - 10, 5)), Color("#344952"))
		for x in range(7, int(rect.size.x) - 2, 7):
			_painter.draw_rect(Rect2(rect.position + Vector2(x, 11), Vector2(2, 2)), Color("#536772"))
		if posmod(roundi(rect.position.x), 48) < 24:
			_painter.draw_rect(Rect2(rect.position + Vector2(11, 20), Vector2(6, 50)), Color("#18242e"))
			_painter.draw_rect(Rect2(rect.position + Vector2(10, 20), Vector2(2, 46)), Color("#344752"))
	for entry in rooms:
		if not entry.cleared:
			var point := Vector2(entry.edge.x + 8, entry.edge.y)
			_painter.draw_line(point - Vector2(0, 40), point, Color("#e99979"), 2.0)
			_painter.draw_rect(Rect2(point - Vector2(5, 38), Vector2(10, 4)), Color("#ffd0a0"))
