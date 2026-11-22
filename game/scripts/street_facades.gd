extends RefCounted

const ART := [
	preload("res://assets/scenery/neon-noodle-bar.png"),
	preload("res://assets/scenery/neon-clinic.png"),
	preload("res://assets/scenery/neon-arcade.png"),
	preload("res://assets/scenery/greenhouse-planter.png"),
]
const LIGHTS := [Color("#f391b7"), Color("#8fdcd4"), Color("#b987de"), Color("#91d99b")]

static func dimensions(index: int, height: float, maximum_width: float) -> Vector2:
	var texture: Texture2D = ART[index]
	var aspect := float(texture.get_width()) / texture.get_height()
	var width := minf(height * aspect, maximum_width)
	return Vector2(roundf(width), roundf(width / aspect))

static func draw(canvas: CanvasItem, floor_center: Vector2, index: int, size: Vector2, tint: Color) -> void:
	var base := floor_center.round()
	var top_left := Vector2(roundf(base.x - size.x * 0.5), base.y - size.y + 1.0)
	canvas.draw_rect(Rect2(top_left.x - 3, base.y - 4, size.x + 6, 4), Color("#121923"))
	canvas.draw_texture_rect(ART[index], Rect2(top_left, size), false, tint)
	var glow: Color = LIGHTS[index]
	for i in range(3):
		var span := minf(size.x * (0.55 - i * 0.13), 56.0)
		canvas.draw_rect(Rect2(roundf(base.x - span * 0.5), base.y - 1.0 - float(i), roundf(span), 1.0),
			Color(glow, 0.25 - float(i) * 0.05))
