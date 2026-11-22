extends Node2D

const Weather := preload("res://scripts/scene_weather.gd")
const ART := {
	"neon_city": preload("res://assets/scenery/night-city.png"),
	"industrial": preload("res://assets/scenery/industrial-panorama.png"),
	"garden": preload("res://assets/scenery/garden-panorama.png"),
}
const Architecture := preload("res://scripts/street_facades.gd")
const FACADE_SEPARATION := 218.0
const STREET_START := 545.0
const BLEND := 72.0
const SKY_TOP := -65.0
const SKY_HEIGHT := 363.0

var _camera: Camera2D
var _sky := Node2D.new()
var _mid := Node2D.new()
var _rain := Weather.new()
var _district_surfaces: Array[Rect2]
var _sections: Array[Dictionary] = []
var _dressing: Array[Dictionary] = []
var _right := 1662.0
var _dressing_band := -1

func configure(camera: Camera2D, district_surfaces: Array[Rect2]) -> void:
	_camera = camera
	_district_surfaces = district_surfaces
	_sky.z_index = -6
	_mid.z_index = -2
	for layer in [_sky, _mid, _rain]:
		add_child(layer)
	_sky.draw.connect(_draw_sky)
	_mid.draw.connect(_draw_facades)

func set_layout(sections: Array[Dictionary], walkways: Array[Rect2], edge: float) -> void:
	_sections = sections
	_right = edge
	_dressing.clear()
	var weather_marks: Array[Dictionary] = [{"x": STREET_START, "weather": "rain"}]
	var wet_surfaces := _district_surfaces.duplicate()
	wet_surfaces.append_array(walkways)
	var last := 1500.0
	for section in sections:
		var environment: Dictionary = section.environment
		weather_marks.append({"x": section.start, "weather": environment.weather})
		var tint := Color("#a1b0bc").lerp(Color.html(environment.accent), 0.16)
		var choices: Array = {"neon_city": [0, 1, 2], "industrial": [1, 2, 0], "garden": [3, 1, 0]}[environment.theme]
		var count := 0
		for surface: Rect2 in section.surfaces:
			wet_surfaces.append(surface)
			if surface.size.x < 96.0:
				continue
			var x := surface.get_center().x
			if x - last < FACADE_SEPARATION:
				continue
			var index: int = choices[count % choices.size()]
			var height := 86.0 if index == 1 else (52.0 if index == 3 else 70.0)
			var size := Architecture.dimensions(index, height, minf(surface.size.x - 28.0, 124.0))
			_dressing.append({"floor": Vector2(x, surface.position.y), "facade": index, "size": size, "tint": tint})
			count += 1
			last = x
	_mid.queue_redraw()
	_rain.configure(_camera, Rect2(STREET_START, SKY_TOP, edge - STREET_START, SKY_HEIGHT), wet_surfaces, "rain")
	_rain.set_weather_sections(weather_marks, BLEND)

func _process(_delta: float) -> void:
	_sky.queue_redraw()
	var band := floori(_camera.get_screen_center_position().x / 96.0)
	if band != _dressing_band:
		_dressing_band = band
		_mid.queue_redraw()

func _draw_sky() -> void:
	var center := _camera.get_screen_center_position().x
	var half_width := get_viewport_rect().size.x * 0.5 + 4.0
	var left := maxf(STREET_START, floorf(center - half_width))
	var right := minf(_right, ceilf(center + half_width))
	if right <= left:
		return
	_draw_panorama("neon_city", left, right, center, Color("#b6d5e5"))
	for index in range(_sections.size()):
		var section := _sections[index]
		var start := float(section.start)
		var end := float(_sections[index + 1].start) + BLEND if index + 1 < _sections.size() else _right
		if start - BLEND >= right or end <= left:
			continue
		var theme: String = section.environment.theme
		var tint := Color("#a6beca").lerp(Color.html(section.environment.accent), 0.12)
		if theme == "neon_city":
			tint = Color("#b6d5e5")
		var fade_end := start + BLEND
		var start_band := maxi(0, floori((left - (start - BLEND)) / 6.0))
		for band in range(start_band, ceili(BLEND * 2.0 / 6.0)):
			var x := start - BLEND + band * 6.0
			if x >= right:
				break
			var fade := smoothstep(start - BLEND, fade_end, x + 3.0)
			_draw_panorama(theme, maxf(left, x), minf(right, minf(fade_end, x + 6.0)), center, Color(tint, fade))
		_draw_panorama(theme, maxf(left, fade_end), minf(right, end), center, tint)

func _draw_panorama(theme: String, left: float, right: float, center: float, tint: Color) -> void:
	var texture: Texture2D = ART[theme]
	var height := 875.0 if theme == "neon_city" else float(texture.get_height())
	var source_y := 28.0 if theme == "neon_city" else 0.0
	var scale_x := 1.6 if theme == "neon_city" else height / SKY_HEIGHT
	var width := float(texture.get_width()) / scale_x
	var phase := (center - STREET_START) * 0.73 + STREET_START - 90.0
	var x := left
	while x < right:
		var tile := floori((x - phase) / width)
		var edge := phase + (tile + 1) * width
		var span := minf(right, edge) - x
		if span <= 0.00001:
			x = edge + 0.00001
			continue
		var offset := (x - phase - tile * width) * scale_x
		if posmod(tile, 2) == 1:
			_sky.draw_set_transform(Vector2(x * 2.0 + span, 0.0), 0.0, Vector2(-1.0, 1.0))
			offset = float(texture.get_width()) - offset - span * scale_x
		_sky.draw_texture_rect_region(texture, Rect2(x, SKY_TOP, span, SKY_HEIGHT),
			Rect2(offset, source_y, span * scale_x, height), tint)
		_sky.draw_set_transform(Vector2.ZERO)
		x += span

func _draw_facades() -> void:
	var center := _camera.get_screen_center_position().x
	var half_width := get_viewport_rect().size.x * 0.5
	for facade in _dressing:
		if absf(facade.floor.x - center) <= half_width + 185.0:
			Architecture.draw(_mid, facade.floor, facade.facade, facade.size, facade.tint)
