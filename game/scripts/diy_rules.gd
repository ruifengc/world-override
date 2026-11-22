extends RefCounted

const LightRules := preload("res://scripts/lighting_rules.gd")
var _lighting := LightRules.new()
var schema: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/diy.json"))
var _handle := RegEx.create_from_string("^[a-z][a-z0-9_]{0,15}$")
var _search := RegEx.create_from_string("^[A-Za-z0-9 '-]*[A-Za-z][A-Za-z0-9 '-]*$")

func valid(patch: Variant) -> bool:
	if not patch is Dictionary or patch.size() != 2 or not _lighting.read_integer(patch.get("version"), 1, 1):
		return false
	var rules: Variant = patch.get("rules")
	if not rules is Array or rules.is_empty() or rules.size() > int(schema.max_rules):
		return false
	for rule in rules:
		if not _valid_rule(rule):
			return false
	return true

func _valid_rule(rule: Variant) -> bool:
	if not rule is Dictionary or rule.size() != 4 or rule.get("event") not in schema.events or rule.get("condition") not in schema.conditions:
		return false
	if not _lighting.read_integer(rule.get("cooldown_ms"), int(schema.cooldown_ms[0]), int(schema.cooldown_ms[1])):
		return false
	var actions: Variant = rule.get("actions")
	if not actions is Array or actions.is_empty() or actions.size() > int(schema.max_actions):
		return false
	var handles := {}
	var animated := {}
	for action in actions:
		if not _valid_action(action):
			return false
		match action.op:
			"spawn":
				if handles.has(action.id):
					return false
				handles[action.id] = action.duration_ms
			"scale_over_time":
				if not handles.has(action.target) or animated.has(action.target) or action.duration_ms >= handles[action.target]:
					return false
				animated[action.target] = true
			"player_buff":
				if rule.cooldown_ms < action.duration_ms * 4:
					return false
	return true

func _valid_action(action: Variant) -> bool:
	if not action is Dictionary or not schema.operations.has(action.get("op")):
		return false
	var fields: Dictionary = schema.operations[action.op].fields
	if action.size() != fields.size() + 1:
		return false
	for field in fields:
		var spec: Array = fields[field]
		var value: Variant = action.get(field)
		match spec[0]:
			"int":
				if not _lighting.read_integer(value, int(spec[1]), int(spec[2])):
					return false
			"enum":
				if value not in spec.slice(1):
					return false
			"search":
				if not value is String or value.length() > 80 or _search.search(value) == null:
					return false
			"handle", "reference":
				if not value is String or _handle.search(value) == null:
					return false
			"color":
				if not value is String or not value.begins_with("#") or value.length() != 7 or not Color.html_is_valid(value):
					return false
	return true

func normalize(patch: Dictionary) -> Dictionary:
	var copy := patch.duplicate(true)
	copy.version = int(copy.version)
	for rule in copy.rules:
		rule.cooldown_ms = int(rule.cooldown_ms)
		for action in rule.actions:
			for field in schema.operations[action.op].fields:
				if schema.operations[action.op].fields[field][0] == "int":
					action[field] = int(action[field])
	return copy

func matches_assets(patch: Dictionary, sprites: Variant) -> bool:
	if not sprites is Array or sprites.size() != patch.rules.size():
		return false
	for index in range(sprites.size()):
		var expected := 0
		for action in patch.rules[index].actions:
			expected += int(action.op == "spawn")
		var row: Variant = sprites[index]
		if not row is Array or row.size() != expected:
			return false
		for sprite in row:
			if not _lighting.read_integer(sprite, 0, 1409403):
				return false
	return true

func price(patch: Dictionary) -> int:
	var total := 0
	for rule in patch.rules:
		for action in rule.actions:
			total += int(schema.operations[action.op].cost)
			match action.op:
				"spawn": total += ceili(float(action.radius) / 16.0) + ceili(float(action.duration_ms) / 1000.0) - 1
				"scale_over_time": total += maxi(0, ceili((float(action.end_pct) - 100.0) / 50.0))
				"player_buff": total += int(action.strength) + ceili(float(action.duration_ms) / 500.0) - 1
	return total

func can_open(patch: Dictionary) -> bool:
	for rule in patch.rules:
		if rule.event in ["attack", "jump", "dash"]:
			for action in rule.actions:
				if action.op == "spawn" and action.radius > 0:
					return true
	return false
