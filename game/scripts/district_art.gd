extends Node2D
## Original, procedural district scenery. Coordinates match the 480×270 game world.

var geometry: Array[Rect2] = []
const Architecture := preload("res://scripts/street_facades.gd")
const SERVICE_DOOR := preload("res://assets/scenery/street-facade-1.png")
const STREET_BAYS := [
	{"floor": Vector2(617, 220), "facade": 0, "height": 72.0, "width": 108.0},
	{"floor": Vector2(1014, 220), "facade": 1, "height": 99.0, "width": 112.0},
	{"floor": Vector2(1463, 220), "facade": 2, "height": 78.0, "width": 126.0},
]

func configure(rectangles: Array[Rect2]) -> void:
	geometry = rectangles.duplicate()
	queue_redraw()

func _draw() -> void:
	_draw_conduit()
	_draw_street()
	_draw_platforms()

func _draw_conduit() -> void:
	# Recessed panels, cables and pipes give the dark opening depth without
	# creating silhouettes that can be confused with the walkable floor.
	draw_rect(Rect2(0, -60, 545, 330), Color("101722"))
	draw_rect(Rect2(0, 20, 545, 171), Color("151f29"))
	for x in range(0, 550, 68):
		draw_rect(Rect2(x + 3, 33, 60, 139), Color("1b2932"))
		draw_rect(Rect2(x + 7, 37, 52, 131), Color("131d26"))
		draw_rect(Rect2(x + 1, 24, 3, 169), Color("263541"))
		draw_rect(Rect2(x + 3, 44, 57, 2), Color("293942"))
		draw_rect(Rect2(x + 3, 164, 57, 2), Color("0d151d"))
	draw_rect(Rect2(0, 12, 545, 8), Color("34424a"))
	draw_rect(Rect2(0, 20, 545, 3), Color("090f16"))
	draw_rect(Rect2(0, 181, 545, 9), Color("283840"))
	draw_rect(Rect2(0, 190, 545, 3), Color("0a1118"))
	for x in range(20, 545, 95):
		draw_rect(Rect2(x, 15, 5, 11), Color("151e25"))
		draw_rect(Rect2(x + 2, 184, 16, 2), Color("53615b"))
	for x in [48, 271, 429]:
		draw_texture_rect(SERVICE_DOOR, Rect2(x, 75, 69, 124), false, Color("#7f858c"))
		draw_rect(Rect2(x + 7, 187, 57, 8), Color("#25353b"))
		draw_rect(Rect2(x + 11, 188, 6, 1), Color("#5f8c81"))
	for x in [129, 360]:
		draw_line(Vector2(x, 27), Vector2(x, 168), Color("#213235"), 4.0)
		draw_line(Vector2(x + 2, 27), Vector2(x + 2, 168), Color("#536366"))
		draw_rect(Rect2(x - 7, 132, 19, 17), Color("#26353c"))
		draw_rect(Rect2(x - 5, 134, 15, 3), Color("#526b68"))
	draw_polyline(PackedVector2Array([Vector2(31, 41), Vector2(89, 52), Vector2(149, 50), Vector2(230, 32),
		Vector2(328, 47), Vector2(391, 44), Vector2(482, 29)]), Color("#101921"), 2)
	# A warm warning lamp marks the transition to the street.
	draw_rect(Rect2(493, 65, 29, 47), Color("0c141c"))
	draw_rect(Rect2(496, 68, 23, 3), Color("a35e45"))
	for y in range(75, 104, 7):
		draw_rect(Rect2(498, y, 19, 2), Color("6a463c"))
	draw_rect(Rect2(531, 0, 14, 220), Color("29363c"))
	draw_rect(Rect2(538, 0, 4, 220), Color("47504a"))

func _draw_street() -> void:
	draw_rect(Rect2(545, 151, 1117, 47), Color(0.11, 0.25, 0.34, 0.17))
	draw_rect(Rect2(545, 202, 1117, 18), Color("202d37"))
	for x in range(550, 1670, 42):
		draw_rect(Rect2(x, 207, 24, 2), Color("354650"))
	for bay in STREET_BAYS:
		var size := Architecture.dimensions(bay.facade, bay.height, bay.width)
		Architecture.draw(self, bay.floor, bay.facade, size, Color("#c5cdd4"))
	for index in range(3):
		var a := Vector2(584 + index * 350, 40 + index % 2 * 15)
		var b := a + Vector2(221, 9)
		draw_polyline(PackedVector2Array([a, a.lerp(b, 0.32) + Vector2(0, 6),
			a.lerp(b, 0.73) + Vector2(0, 9), b]), Color("#15232d"), 2)
		draw_line(b, b + Vector2(0, 23), Color("#31434d"), 2)
	# Low horizontal glints read as wet paving rather than new platforms.
	for i in range(42):
		var px := 552 + (i * 137 % 1100)
		var py := 211 + (i * 17 % 8)
		var pc := Color(0.39, 0.55, 0.57, 0.38) if i % 4 != 0 else Color(0.71, 0.37, 0.49, 0.32)
		draw_rect(Rect2(px, py, 3 + (i * 7 % 19), 1), pc)
	for bay in STREET_BAYS:
		var floor_point: Vector2 = bay.floor
		var reflection: Color = Architecture.LIGHTS[bay.facade]
		for tooth in range(4):
			var offset := Vector2(-19 + (tooth * 11 % 26), -6 + tooth % 3)
			draw_rect(Rect2(floor_point + offset, Vector2(5 + tooth * 4, 1)), Color(reflection, 0.34))

func _draw_platforms() -> void:
	for rect in geometry:
		if rect.size.x <= 0.0 or rect.size.y <= 0.0:
			continue
		var conduit := rect.position.x + rect.size.x * 0.5 < 545.0
		var base := Color("26343b") if conduit else Color("303c45")
		var edge := Color("63716a") if conduit else Color("73838a")
		draw_rect(rect, base)
		draw_rect(Rect2(rect.position, Vector2(rect.size.x, minf(4.0, rect.size.y))), edge)
		if rect.size.y > 7.0:
			draw_rect(Rect2(rect.position + Vector2(0, 4), Vector2(rect.size.x, 3)), Color("121d27"))
		for offset in range(8, int(rect.size.x), 32):
			draw_rect(Rect2(rect.position + Vector2(offset, 1), Vector2(8, 1)), Color("9aa9a2"))
