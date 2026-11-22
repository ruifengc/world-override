extends RefCounted

const PATH := "res://rules/lighting.json"

var catalog: Dictionary

func _init() -> void:
	catalog = JSON.parse_string(FileAccess.get_file_as_string(PATH))

func read_integer(value: Variant, minimum: int, maximum: int) -> bool:
	return (value is int or value is float) and value >= minimum and value <= maximum and int(value) == value

func valid(recipe: Variant) -> bool:
	if not recipe is Dictionary:
		return false
	for field in ["kind", "name", "search", "mode", "radius", "idle_radius", "color", "duration"]:
		if not recipe.has(field):
			return false
	var screen: bool = recipe.mode == "screen"
	if recipe.size() != (9 if screen else 8):
		return false
	if recipe.kind != "light" or not recipe.mode is String or (not screen and not catalog.modes.has(recipe.mode)):
		return false
	if not recipe.name is String or recipe.name.length() < 1 or recipe.name.length() > 48:
		return false
	if not recipe.search is String or recipe.search.length() < 1 or recipe.search.length() > 80:
		return false
	if not recipe.color is String or recipe.color.length() != 7 or not recipe.color.begins_with("#") or not Color.html_is_valid(recipe.color):
		return false
	if not read_integer(recipe.radius, catalog.radius_min, catalog.radius_max):
		return false
	if not read_integer(recipe.idle_radius, int(recipe.radius), catalog.radius_max):
		return false
	if screen:
		var anchor: Variant = recipe.get("position")
		if recipe.radius != recipe.idle_radius or not anchor is Dictionary or anchor.size() != 2:
			return false
		for axis in ["x_pct", "y_pct"]:
			if not read_integer(anchor.get(axis), int(catalog.screen.position_min), int(catalog.screen.position_max)):
				return false
	return read_integer(recipe.duration, 0, 0) or read_integer(recipe.duration, catalog.duration_min, catalog.duration_max)

func opens_gate(recipe: Variant) -> bool:
	return recipe != null and recipe.mode != "screen"

func cost(recipe: Dictionary) -> int:
	var reach := ceili((float(recipe.idle_radius) - float(catalog.radius_min)) / float(catalog.radius_per_point))
	var lifespan := int(catalog.permanent_cost) if recipe.duration == 0 else floori((float(recipe.duration) - 1.0) / float(catalog.seconds_per_point))
	var base := int(catalog.screen.cost if recipe.mode == "screen" else catalog.modes[recipe.mode])
	return base + reach + lifespan

func fallback() -> Dictionary:
	return {"kind": "light", "name": "维修灯", "search": "maintenance lantern", "mode": "attached", "radius": 74, "idle_radius": 74, "color": "#ffbd75", "duration": 0}
