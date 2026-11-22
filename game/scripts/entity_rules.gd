extends RefCounted

const LightRules := preload("res://scripts/lighting_rules.gd")
var lighting := LightRules.new()
var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/entities.json"))

func valid(entity: Variant) -> bool:
	if not entity is Dictionary or not entity.get("name") is String:
		return false
	if entity.name.strip_edges().is_empty() or entity.name.length() > 40 or not entity.get("appearance") is String:
		return false
	if not manifest.appearances.has(entity.appearance) or not lighting.read_integer(entity.get("version"), int(manifest.version), int(manifest.version)):
		return false
	var atlas: bool = entity.appearance == "atlas"
	if entity.size() != (5 if atlas else 4):
		return false
	if atlas:
		var search: Variant = entity.get("search")
		if not search is String or search.length() > 80 or RegEx.create_from_string("^[a-zA-Z0-9 '-]*[a-zA-Z][a-zA-Z0-9 '-]*$").search(search) == null:
			return false
	var components: Variant = entity.get("components")
	if not components is Dictionary or components.is_empty():
		return false
	for component in components:
		if not manifest.components.has(component):
			return false
		var rules: Dictionary = manifest.components[component]
		var parameters: Variant = components[component]
		if not parameters is Dictionary or parameters.size() != rules.fields.size():
			return false
		if not components.has(rules.get("requires", component)):
			return false
		for field in rules.fields:
			var rule: Dictionary = rules.fields[field]
			var value: Variant = parameters.get(field)
			if rule.type == "int":
				if not lighting.read_integer(value, int(rule.min), int(rule.max)):
					return false
			elif not value is String or value.length() != 7 or not value.begins_with("#") or not Color.html_is_valid(value):
				return false
	return true

func price(entity: Dictionary) -> int:
	var total := int(manifest.base_cost)
	for component in entity.components:
		var rules: Dictionary = manifest.components[component]
		total += int(rules.base_cost)
		for field in rules.fields:
			var rule: Dictionary = rules.fields[field]
			if rule.type == "int":
				var value := int(entity.components[component][field])
				var amount := int(rule.max) - value if rule.get("lower_is_stronger", false) else value - int(rule.min)
				total += ceili(float(amount) / float(rule.step)) * int(rule.unit_cost)
	return total

func normalize(entity: Dictionary) -> Dictionary:
	var copy := entity.duplicate(true)
	copy.version = int(entity.version)
	for component in copy.components:
		for field in manifest.components[component].fields:
			if manifest.components[component].fields[field].type == "int":
				copy.components[component][field] = int(copy.components[component][field])
	return copy
