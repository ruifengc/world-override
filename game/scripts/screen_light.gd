extends Node2D

var anchor: Vector2
var tint: Color
var duration: float
var age := 0.0
var sun: bool
var halo: Sprite2D
var ornament: Sprite2D

func configure(spec: Dictionary, icon: Texture2D, radial: Texture2D) -> void:
	anchor = Vector2(spec.position.x_pct, spec.position.y_pct) / 100.0
	tint = Color.html(spec.color)
	duration = float(spec.duration)
	sun = "sun" in String(spec.search).to_lower().split(" ", false)
	halo = Sprite2D.new()
	halo.texture = radial
	halo.scale = Vector2.ONE * float(spec.radius) / 64.0
	halo.show_behind_parent = true
	add_child(halo)
	ornament = Sprite2D.new()
	ornament.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(ornament)
	set_icon(icon)
	get_viewport().size_changed.connect(_update_position)
	_update_position()

func set_icon(icon: Texture2D) -> void:
	ornament.texture = icon
	queue_redraw()

func _update_position() -> void:
	position = (get_viewport_rect().size * anchor).round()

func _process(delta: float) -> void:
	age += delta
	if duration > 0.0 and age >= duration:
		queue_free()
		return
	halo.modulate = Color(tint, 0.48 + sin(age * 2.3) * 0.08)

func _draw() -> void:
	if sun:
		draw_rect(Rect2(-6, -3, 12, 6), tint)
		draw_rect(Rect2(-4, -5, 8, 10), tint)
		draw_rect(Rect2(-2, -6, 4, 12), tint)
		draw_rect(Rect2(-3, -3, 6, 4), tint.lerp(Color.WHITE, 0.72))
		draw_rect(Rect2(-1, -4, 3, 3), Color.WHITE)
		for i in range(8):
			var direction := Vector2.RIGHT.rotated(TAU * i / 8.0)
			var tip := 11.0 if i % 2 == 0 else 9.0
			draw_line((direction * 8.0).round(), (direction * tip).round(), tint, 1.0)
	elif ornament != null and ornament.texture == null:
		draw_rect(Rect2(-3, -3, 6, 6), tint)
		draw_rect(Rect2(-1, -1, 2, 2), Color.WHITE)
