extends RefCounted

const SOURCES := {"projectile_hit": "projectile", "pickup": "spawn_pickup", "field_tick": "spawn_field",
	"buff_applied": "apply_buff", "buff_tick": "apply_buff", "buff_expired": "apply_buff"}
const SPRITE_OPERATIONS := ["projectile", "spawn_pickup"]
const PATH := "res://rules/recipes.json"
var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PATH))
var operations: Dictionary = catalog.operations.merged(catalog.effect_graph.operations)
var id_pattern := RegEx.create_from_string("^[a-z][a-z0-9_]{0,23}$")
var vfx_id_pattern := RegEx.create_from_string("^[0-9a-f]{64}$")
var search_pattern := RegEx.create_from_string("^[A-Za-z0-9 '-]{1,80}$")
var color_pattern := RegEx.create_from_string("^#[0-9a-fA-F]{6}$")

func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and int(value) == value

func valid(recipe: Variant) -> bool:
	if not recipe is Dictionary or recipe.size() != 3 or not _integer(recipe.get("version"), 1, int(catalog.effect_graph.version)):
		return false
	if not recipe.get("id") is String or id_pattern.search(recipe.id) == null:
		return false
	var graph: bool = recipe.version == catalog.effect_graph.version
	var builtin: bool = recipe.id == catalog.default.id
	var rules: Variant = recipe.get("rules")
	var max_rules := int(catalog.effect_graph.max_rules) if graph else 4
	if not rules is Array or rules.is_empty() or rules.size() > (1 if builtin else max_rules):
		return false
	var guard_action_count: int = catalog.default.rules[0].actions.size()
	var guard_ops: Array = catalog.default.rules[0].actions.map(func(action): return action.op)
	var emitted := {}
	var referenced := {}
	var layer_ids := {}
	var vfx_ids := {}
	var enemy_actions := []
	var buffs: Dictionary = catalog.effect_graph.buff_rules
	for index in range(rules.size()):
		var rule: Variant = rules[index]
		if not rule is Dictionary or not rule.get("event") is String:
			return false
		if rule.event not in catalog.events and (not graph or (rule.event not in catalog.effect_graph.events and rule.event not in buffs.events and rule.event not in buffs.lifecycle)):
			return false
		var source: bool = SOURCES.has(rule.event)
		if rule.has("condition") and (not graph or rule.condition not in buffs.conditions or rule.event in ["install", "guard_confirmed"]):
			return false
		if rule.size() != (4 if source else 3) + int(rule.has("condition")) or (rule.event == "guard_confirmed") != builtin:
			return false
		var timer: Array = [0, 0] if builtin or source or rule.event == "install" else (catalog.effect_graph.timer_ms if graph else [900, 6000])
		if not _integer(rule.get("cooldown_ms"), int(timer[0]), int(timer[1])):
			return false
		var actions: Variant = rule.get("actions")
		var max_actions := int(catalog.effect_graph.max_actions) if graph else 3
		if not actions is Array or actions.is_empty() or actions.size() > (guard_action_count if builtin else max_actions):
			return false
		var applied := {}
		for action in actions:
			if not _valid_action(action, graph) or (action.op in guard_ops) != builtin:
				return false
			applied[action.op] = true
			for layer in action.get("layers", []):
				if layer_ids.has(layer.id):
					return false
				layer_ids[layer.id] = true
			if action.op == "apply_buff" and action.target == "area" and rule.event != "field_tick":
				return false
			if action.op == "apply_buff" and (action.effect not in buffs.targets[action.target] or
					(action.every_ms > 0 and (action.every_ms < buffs.minimum_tick_ms or action.every_ms >= action.ms))):
				return false
			if action.op == "damage_target" or (action.op == "apply_buff" and action.target == "enemy"):
				enemy_actions.append(rule)
			if action.op == "play_vfx":
				if vfx_ids.has(action.id) or vfx_ids.size() >= int(catalog.effect_graph.max_vfx):
					return false
				vfx_ids[action.id] = true
			if rule.event == "install" and action.op not in ["spawn_pickup", "spawn_field"]:
				return false
			if action.op == "area_damage" and rule.event != "field_tick":
				return false
			if action.op in SOURCES.values():
				if emitted.has(action.id) or (not graph and source):
					return false
				emitted[action.id] = {"action": action, "rule_index": index}
			if action.op in ["spawn_pickup", "spawn_field"] and (action.ms == 0) != (rule.event == "install"):
				return false
			if action.op == "status" and action.effect == "slow" and rule.event != "projectile_hit":
				return false
		if builtin and applied.size() != guard_action_count:
			return false
		if source:
			if not rule.get("source") is String:
				return false
			var binding: String = "%s/%s" % [rule.event, rule.source]
			if referenced.has(binding):
				return false
			referenced[binding] = index
	for id in layer_ids:
		if emitted.has(id):
			return false
	for id in vfx_ids:
		if emitted.has(id) or layer_ids.has(id):
			return false
	var parents := {}
	for index in referenced.values():
		var rule: Dictionary = rules[index]
		var producer: Dictionary = emitted.get(rule.source, {})
		if producer.is_empty() or producer.action.op != SOURCES[rule.event]:
			return false
		if rule.event == "buff_tick" and producer.action.every_ms == 0:
			return false
		parents[index] = producer.rule_index
	for rule in enemy_actions:
		if rule.event not in ["hit", "projectile_hit"] and (rule.event not in buffs.lifecycle or
				emitted[rule.source].action.target not in ["enemy", "area"]):
			return false
	for rule_index in parents:
		var index: int = rule_index
		var seen := {}
		while parents.has(index):
			if seen.has(index):
				return false
			seen[index] = true
			index = parents[index]
	return true

func _valid_action(action: Variant, graph: bool) -> bool:
	var definitions: Dictionary = operations if graph else catalog.operations
	if not action is Dictionary or not definitions.has(action.get("op")):
		return false
	var fields: Dictionary = operations[action.op].fields
	var layered: bool = action.op == "spawn_field" and action.has("layers")
	if action.size() != fields.size() + 1 + int(layered):
		return false
	if layered:
		var config: Dictionary = catalog.effect_graph.visual_layers
		if not action.layers is Array or action.layers.is_empty() or action.layers.size() > int(config.max_layers):
			return false
		for layer in action.layers:
			if not layer is Dictionary or layer.size() != config.fields.size() or not _valid_fields(layer, config.fields):
				return false
	return _valid_fields(action, fields)

func _valid_fields(action: Dictionary, fields: Dictionary) -> bool:
	for field in fields:
		var spec: Variant = fields[field]
		var value: Variant = action.get(field)
		if spec is Array:
			if spec[0] is String:
				if value not in spec:
					return false
			elif not _integer(value, int(spec[0]), int(spec[1])):
				return false
		else:
			var pattern: RegEx = {"id": id_pattern, "search": search_pattern, "color": color_pattern}[spec]
			if not value is String or value.strip_edges().is_empty() or pattern.search(value) == null:
				return false
	return true

func normalize(recipe: Dictionary) -> Dictionary:
	var copy := recipe.duplicate(true)
	copy.version = int(copy.version)
	for rule in copy.rules:
		rule.cooldown_ms = int(rule.cooldown_ms)
		for action in rule.actions:
			var fields: Dictionary = operations[action.op].fields
			for field in fields:
				if fields[field] is Array and fields[field][0] is float:
					action[field] = int(action[field])
			for layer in action.get("layers", []):
				for field in catalog.effect_graph.visual_layers.fields:
					var type_spec: Variant = catalog.effect_graph.visual_layers.fields[field]
					if type_spec is Array and type_spec[0] is float:
						layer[field] = int(layer[field])
	return copy

func price(recipe: Dictionary) -> int:
	var total := 0
	var pricing: Dictionary = catalog.effect_graph.pricing
	var producers := {}
	for rule in recipe.rules:
		for action in rule.actions:
			if action.op in SOURCES.values():
				producers[action.id] = {"rule": rule, "action": action}
	for rule in recipe.rules:
		var origin: Dictionary = rule
		while origin.has("source") and origin.event not in ["field_tick", "buff_tick"]:
			origin = producers[origin.source].rule
		var period := float(producers[origin.source].action.every_ms) if origin.event in ["field_tick", "buff_tick"] else float(origin.cooldown_ms)
		for action in rule.actions:
			total += int(operations[action.op].cost)
			match action.op:
				"status":
					total += int(action.strength) + ceili(float(action.ms) / 500.0) - 1
				"apply_buff":
					var buff_pricing: Dictionary = catalog.effect_graph.buff_rules.pricing
					total += int(action.strength) * ceili(float(action.ms) / float(buff_pricing.duration_step))
					if period > 0.0:
						var weight := float(buff_pricing.uptime_weight) * (2.0 if action.effect == "invulnerable" else 1.0)
						total += ceili(minf(float(action.ms), period) * weight / period)
				"damage_target":
					total += ceili(float(action.damage_milli) / 250.0)
					if period > 0.0:
						total += ceili(float(action.damage_milli) * float(pricing.area_rate) / period)
				"absorb_damage":
					total += int(action.points) * int(pricing.shield_per_point)
					if period > 0.0:
						total += ceili(float(action.points) * float(pricing.shield_rate_ms) / period)
						total += ceili(minf(float(action.ms), period) * float(pricing.shield_uptime) / period)
				"spawn_field":
					total += action.get("layers", []).size() * int(catalog.effect_graph.visual_layers.cost)
					var step := float(pricing.field_radius_step)
					total += ceili(float(action.radius) / step) + ceili(float(action.light_radius) / step)
					if action.ms == 0:
						total += int(pricing.field_permanent)
				"area_damage":
					var amount := float(action.damage_milli)
					var radius := float(producers[rule.source].action.radius)
					total += ceili(amount * float(pricing.area_rate) / period)
					total += ceili(amount / float(pricing.area_strength_step))
					total += ceili(radius * radius / float(pricing.area_size_step))
				"modify_health":
					total += int(action.amount) * int(pricing.health_per_point)
					if period > 0.0:
						total += ceili(float(action.amount) * float(pricing.healing_rate_ms) / period)
	return total

func can_open(recipe: Dictionary) -> bool:
	for rule in recipe.rules:
		if rule.event == "install" and rule.actions.any(func(action): return action.op == "spawn_field" and action.light_radius > 0):
			return true
	return false

func valid_assets(recipe: Dictionary, assets: Variant) -> bool:
	if not assets is Dictionary:
		return false
	var expected := 0
	for rule in recipe.rules:
		for action in rule.actions:
			if action.op in SPRITE_OPERATIONS:
				expected += 1
				if not _integer(assets.get(action.id), 0, 1409403):
					return false
			if action.op == "play_vfx":
				expected += 1
				if not valid_vfx_asset(assets.get(action.id)):
					return false
			for layer in action.get("layers", []):
				expected += 1
				if not _integer(assets.get(layer.id), 0, 1409403):
					return false
	return assets.size() == expected

func valid_vfx_asset(asset: Variant) -> bool:
	if not asset is Dictionary or asset.size() != 8 or not asset.get("id") is String or vfx_id_pattern.search(asset.id) == null:
		return false
	for field in ["width", "height"]:
		if not _integer(asset.get(field), 1, 256):
			return false
	if not _integer(asset.get("frames"), 1, 64) or not _integer(asset.get("columns"), 1, int(asset.frames)) or asset.get("fps") != 16:
		return false
	return _integer(asset.get("x"), 0, int(asset.width)) and _integer(asset.get("y"), 0, int(asset.height)) and (
		float(asset.width) * float(asset.columns) <= 2048 and float(asset.height) * ceilf(float(asset.frames) / float(asset.columns)) <= 2048)
