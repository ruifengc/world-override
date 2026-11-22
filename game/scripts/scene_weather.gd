extends Node2D

const CITY := preload("res://assets/scenery/night-city.png")
const SCENE_COLORS := {"neon_city": "#afdbed", "industrial": "#999994", "garden": "#83cbb5"}
const WEATHER_AMOUNT := {"clear": 0, "drizzle": 36, "rain": 84, "storm": 132}
var _camera: Camera2D
var _bounds: Rect2
var _surfaces: Array[Rect2] = []
var _density := 0
var _time := 0.0
var _wind := 1.0
var _weather_sections: Array[Dictionary] = []
var _weather_transition := 0.0

func configure(camera: Camera2D, bounds: Rect2, surfaces: Array[Rect2], weather: String) -> void:
	_camera = camera
	_bounds = bounds
	_surfaces = surfaces
	_density = WEATHER_AMOUNT.get(weather, 0)
	_wind = 1.65 if weather == "storm" else 1.0
	z_index = 13
	set_process(_density > 0)
	queue_redraw()

func set_weather_sections(marks: Array[Dictionary], transition: float) -> void:
	_weather_sections = marks
	_weather_transition = transition
	_density = 0
	for mark in marks:
		_density = maxi(_density, WEATHER_AMOUNT[mark.weather])
	set_process(_density > 0)
	queue_redraw()

func _weather_at(x: float) -> Vector2:
	if _weather_sections.is_empty():
		return Vector2(_density, _wind)
	var value := Vector2.ZERO
	for section in _weather_sections:
		if x < float(section.x) - _weather_transition:
			break
		var target := Vector2(WEATHER_AMOUNT[section.weather], 1.65 if section.weather == "storm" else 1.0)
		value = value.lerp(target, smoothstep(float(section.x) - _weather_transition,
			float(section.x) + _weather_transition, x))
	return value

static func backdrop(canvas: CanvasItem, bounds: Rect2, theme: String, accent: Color) -> void:
	var tint := Color.html(SCENE_COLORS.get(theme, SCENE_COLORS.neon_city)).lerp(accent, 0.1)
	canvas.draw_texture_rect(CITY, bounds, false, tint)
	if theme == "industrial":
		var y := bounds.position.y + bounds.size.y * 0.25
		for x in range(int(bounds.position.x), int(bounds.end.x), 115):
			canvas.draw_rect(Rect2(x, y - 30, 12, 161), Color("#17232b"))
			canvas.draw_line(Vector2(x, y), Vector2(x + 114, y - 29), Color("#35464b"), 3)
		canvas.draw_rect(Rect2(bounds.position.x, y + 3, bounds.size.x, 7), Color("#22323b"))
	elif theme == "garden":
		for x in range(int(bounds.position.x) + 38, int(bounds.end.x), 105):
			var p := Vector2(x, bounds.position.y + bounds.size.y * 0.74)
			canvas.draw_line(p + Vector2(0, 16), p + Vector2(5, -48), Color("#24453c"), 3)
			for branch in range(3):
				var tip := p + Vector2(-21 + branch * 22, -18 - branch * 12)
				canvas.draw_line(p - Vector2(0, branch * 10), tip, Color("#355d49"), 2)
				canvas.draw_circle(tip, 7 - branch, Color("#325744"))

func _process(delta: float) -> void:
	_time += delta
	queue_redraw()

func _draw() -> void:
	if _density == 0 or not is_instance_valid(_camera):
		return
	var center := _camera.get_screen_center_position()
	var left := maxf(center.x - 258.0, _bounds.position.x)
	var right := minf(center.x + 258.0, _bounds.end.x)
	if right < left:
		return
	var top := center.y - 147.0
	# Two depths use different lengths, speeds and wind angles.
	for i in range(_density):
		var near := i % 4 == 0
		var speed := (220.0 if near else 130.0) + float(i * 19 % 55)
		var length := (9.0 if near else 4.0) + float(i % 4)
		var x := center.x - 257 + fposmod(i * 137.3 - _time * speed * _wind * 0.21, 514.0)
		if x < left or x > right:
			continue
		var weather := _weather_at(x)
		var opacity := clampf(weather.x - i, 0.0, 1.0)
		if opacity <= 0.0:
			continue
		var y := top + fposmod(i * 67.13 + _time * speed, 293.0)
		var p := Vector2(floorf(x), floorf(y))
		var color := Color(0.64, 0.83, 0.94, (0.38 if near else 0.19) * opacity)
		draw_line(p, p + Vector2(-length * weather.y * 0.26, length), color, 1)
	for surface in _surfaces:
		var a := maxf(surface.position.x, left)
		var b := minf(surface.end.x, right)
		if b - a <= 10.0 or surface.position.y < top or surface.position.y > top + 290:
			continue
		var density := _weather_at((a + b) * 0.5).x
		if density < 1.0:
			continue
		for index in range(4 if density > 70 else 2):
			var cycle := _time * (1.25 + index * 0.19) + index * 0.327
			var age := fposmod(cycle, 1.0)
			if age > 0.29:
				continue
			var point := Vector2(roundf(a + fposmod(index * 17.0 + floorf(cycle) * 59.0, b - a)), surface.position.y - 1)
			var radius := age * 13.0
			var tint := Color(0.66, 0.83, 0.93, 0.50 * minf(density / 36.0, 1.0) * (1.0 - age / 0.29))
			draw_line(point - Vector2(radius, 0), point + Vector2(radius, 0), tint)
			draw_rect(Rect2(point + Vector2(-1, -ceilf(2.0 + radius)), Vector2(1, 1)), tint)
