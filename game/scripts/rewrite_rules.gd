extends RefCounted

const RecipeRules := preload("res://scripts/recipe_rules.gd")
const DiyRules := preload("res://scripts/diy_rules.gd")
const EntityRules := preload("res://scripts/entity_rules.gd")
const LightRules := preload("res://scripts/lighting_rules.gd")
var lighting := LightRules.new()
var entities := EntityRules.new()
var recipe_rules := RecipeRules.new()
var diy := DiyRules.new()
var maps: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/maps.json"))
var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/rewrites.json"))

func valid(plan: Variant, owned: Dictionary) -> bool:
	if not plan is Dictionary:
		return false
	if plan.get("kind") == "light":
		return lighting.valid(plan)
	var required_fields := 5 + int(plan.has("spawns")) + int(plan.has("challenge")) + int(plan.has("entity")) + int(plan.has("diy")) + int(plan.has("recipe"))
	if plan.get("kind") != "rewrite" or plan.size() != required_fields:
		return false
	if not plan.get("name") is String or plan.name.is_empty() or plan.name.length() > 48:
		return false
	if not plan.has("light") or (plan.light != null and not lighting.valid(plan.light)):
		return false
	if not plan.get("stats") is Array or plan.stats.size() > 4 or not plan.get("buffs") is Array or plan.buffs.size() > 3:
		return false
	var spawns: Variant = plan.get("spawns", [])
	var challenge: Variant = plan.get("challenge")
	if plan.has("challenge") and not valid_challenge(challenge):
		return false
	if plan.has("entity") and not entities.valid(plan.entity):
		return false
	if plan.has("recipe") and not recipe_rules.valid(plan.recipe):
		return false
	if plan.has("diy") and not diy.valid(plan.diy):
		return false
	if not spawns is Array or spawns.size() > int(catalog.max_spawns):
		return false
	if plan.light == null and plan.stats.is_empty() and plan.buffs.is_empty() and spawns.is_empty() and challenge == null and not plan.has("entity") and not plan.has("diy") and not plan.has("recipe"):
		return false
	var seen := {}
	for entry in plan.stats:
		if not entry is Dictionary or entry.size() != 2 or not entry.get("stat") is String:
			return false
		if not catalog.stats.has(entry.stat) or seen.has(entry.stat):
			return false
		var bound := int(catalog.stats[entry.stat].max) - int(owned.get(entry.stat, 0))
		if not lighting.read_integer(entry.get("steps"), 1, bound):
			return false
		seen[entry.stat] = true
	for buff in plan.buffs:
		if not _valid_buff(buff):
			return false
	var combat_triggers := {}
	var platform_triggers := {}
	for spawn in spawns:
		if not _valid_spawn(spawn):
			return false
		if is_combat_spawn(spawn):
			if combat_triggers.has(spawn.trigger):
				return false
			combat_triggers[spawn.trigger] = true
		if spawn.get("motion") == "platform":
			if platform_triggers.has(spawn.trigger):
				return false
			platform_triggers[spawn.trigger] = true
	return true

func valid_challenge(challenge: Variant) -> bool:
	if not challenge is Dictionary:
		return false
	if challenge.has("environment"):
		return _valid_map(challenge)
	if not challenge.has("stages"):
		return _valid_trial_stage(challenge)
	var config: Dictionary = catalog.linked_trial
	var name: Variant = challenge.get("name")
	var stages: Variant = challenge.stages
	if challenge.size() != 2 or not name is String or name.is_empty() or name.length() > 40:
		return false
	if not stages is Array or stages.size() < int(config.min_stages) or stages.size() > int(config.max_stages):
		return false
	var duration := 0
	for stage in stages:
		if not stage is Dictionary or not _valid_trial_stage(stage):
			return false
		duration += int(stage.seconds)
		for hook in stage.get("rules", []):
			if hook.effect == "extend_time":
				duration += int(hook.amount)
	return duration <= int(config.max_seconds)

func _valid_map(spec: Dictionary) -> bool:
	if spec.size() != 3 or not spec.get("name") is String or spec.name.is_empty() or spec.name.length() > 40:
		return false
	var env: Variant = spec.environment
	if not env is Dictionary or env.size() != 4 or env.get("theme") not in maps.themes or env.get("weather") not in maps.weather:
		return false
	if not lighting.read_integer(env.get("version"), int(maps.version), int(maps.version)):
		return false
	var accent: Variant = env.get("accent")
	if not accent is String or not accent.begins_with("#") or accent.length() != 7 or not Color.html_is_valid(accent):
		return false
	var rooms: Variant = spec.get("stages")
	if not rooms is Array or rooms.is_empty() or rooms.size() > int(maps.max_rooms):
		return false
	for room in rooms:
		if not room is Dictionary:
			return false
		if room.has("route"):
			if not _valid_route(room):
				return false
		elif not _valid_trial_stage(room):
			return false
	return true

func _valid_route(room: Dictionary) -> bool:
	var route: Variant = room.route
	if room.size() != 2 or not room.get("name") is String or room.name.is_empty() or room.name.length() > 40:
		return false
	if not route is Array or route.size() < int(maps.min_segments) or route.size() > int(maps.max_segments):
		return false
	var height := 0
	for segment in route:
		if not segment is Dictionary or segment.size() != 3:
			return false
		for field in ["gap", "rise", "width"]:
			if not lighting.read_integer(segment.get(field), int(maps[field][0]), int(maps[field][1])):
				return false
		height += int(segment.rise)
		if height < int(maps.cumulative_rise[0]) or height > int(maps.cumulative_rise[1]):
			return false
	return true

func _valid_trial_stage(challenge: Dictionary) -> bool:
	if challenge.has("waves"):
		return _valid_combat_trial(challenge)
	if challenge.size() != 3 + int(challenge.has("rules")) + int(challenge.has("bridges")):
		return false
	var rules: Dictionary = catalog.challenge
	var name: Variant = challenge.get("name")
	var steps: Variant = challenge.get("steps")
	if not name is String or name.is_empty() or name.length() > 40:
		return false
	if not lighting.read_integer(challenge.get("seconds"), int(rules.min_seconds), int(rules.max_seconds)):
		return false
	if not steps is Array or steps.size() < int(rules.min_steps) or steps.size() > int(rules.max_steps):
		return false
	var height := 0
	for step in steps:
		if not step is Dictionary:
			return false
		var climb: bool = step.get("climb") is bool and step.get("climb")
		if step.size() != (3 if climb else 2):
			return false
		var bounds: Dictionary = rules.climb if climb else rules
		if not lighting.read_integer(step.get("gap"), int(rules.min_gap), int(bounds.max_gap)) or not lighting.read_integer(step.get("rise"), int(bounds.min_rise), int(bounds.max_rise)):
			return false
		height += int(step.rise)
		if height < int(rules.min_total_rise) or height > int(rules.max_total_rise):
			return false
	return _valid_challenge_rules(steps, challenge.get("rules", [])) and _valid_bridges(steps.size(), challenge.get("bridges", []))

func _valid_bridges(step_count: int, bridges: Variant) -> bool:
	if not bridges is Array or bridges.size() > int(catalog.challenge.max_bridges):
		return false
	var used := {}
	for bridge in bridges:
		if not bridge is Dictionary or bridge.size() != 2 or bridge.get("activation") not in ["interact", "strike"]:
			return false
		if not lighting.read_integer(bridge.get("at"), 0, step_count - 1) or used.has(int(bridge.at)):
			return false
		used[int(bridge.at)] = true
	return true

func _valid_combat_trial(challenge: Dictionary) -> bool:
	var config: Dictionary = catalog.combat_trial
	var name: Variant = challenge.get("name")
	var waves: Variant = challenge.get("waves")
	if challenge.size() != 3 or not name is String or name.is_empty() or name.length() > 40:
		return false
	if not lighting.read_integer(challenge.get("seconds"), int(config.min_seconds), int(config.max_seconds)):
		return false
	if not waves is Array or waves.is_empty() or waves.size() > int(config.max_waves):
		return false
	var total := 0
	for wave in waves:
		if not wave is Dictionary or wave.size() != 2:
			return false
		var limit := int(config.max_per_wave)
		if not lighting.read_integer(wave.get("marksmen"), 0, limit) or not lighting.read_integer(wave.get("rushers"), 0, limit):
			return false
		var count := int(wave.marksmen) + int(wave.rushers)
		if count < 1 or count > limit:
			return false
		total += count
	return total <= int(config.max_enemies)

func _valid_challenge_rules(steps: Array, hooks: Variant) -> bool:
	var config: Dictionary = catalog.challenge
	if not hooks is Array or hooks.size() > int(config.max_rules):
		return false
	var seen := {}
	var shifts := {}
	var total_bonus := 0
	for hook in hooks:
		if not hook is Dictionary or hook.size() != 3 or not lighting.read_integer(hook.get("after"), 1, steps.size() - 1):
			return false
		var after := int(hook.after)
		var effect: Variant = hook.get("effect")
		if effect not in ["extend_time", "shift_next"] or seen.has([after, effect]):
			return false
		seen[[after, effect]] = true
		var amount: Variant = hook.get("amount")
		if effect == "extend_time":
			if not lighting.read_integer(amount, 1, int(config.max_time_bonus)):
				return false
			total_bonus += int(amount)
			if total_bonus > int(config.max_total_bonus):
				return false
		else:
			if not lighting.read_integer(amount, -int(config.max_shift), int(config.max_shift)) or amount == 0:
				return false
			shifts[after] = int(amount)
	var height := 0
	for i in range(steps.size()):
		var rise := int(steps[i].rise)
		height += rise
		var shift := int(shifts.get(i, 0))
		var previous := int(shifts.get(i - 1, 0))
		if height + shift < int(config.min_total_rise) or height + shift > int(config.max_total_rise):
			return false
		var bounds: Dictionary = config.climb if steps[i].get("climb", false) else config
		for possible in [rise + shift, rise - previous, rise + shift - previous]:
			if possible < int(bounds.min_rise) or possible > int(bounds.max_rise):
				return false
	return true

func challenge_reward(challenge: Dictionary) -> int:
	if challenge.has("environment"):
		return int(maps.base_reward) + int(maps.room_reward) * challenge.stages.size()
	if challenge.has("stages"):
		var reward := 0
		for stage in challenge.stages:
			reward += challenge_reward(stage)
		return reward - int(catalog.linked_trial.stage_reward_discount) * (challenge.stages.size() - 1)
	if challenge.has("waves"):
		var total := 0
		for wave in challenge.waves:
			total += int(wave.marksmen) + int(wave.rushers)
		return int(catalog.combat_trial.base_reward) + int(catalog.combat_trial.enemy_reward) * total
	return int(catalog.challenge.base_reward) + int(catalog.challenge.step_reward) * challenge.steps.size()

func _challenge_price(challenge: Dictionary) -> int:
	if challenge.has("environment"):
		var total := int(maps.base_cost)
		for room in challenge.stages:
			total += _challenge_price(room)
		return total
	if challenge.has("route"):
		return int(maps.room_cost) + int(maps.segment_cost) * challenge.route.size()
	if challenge.has("stages"):
		var price := 0
		for stage in challenge.stages:
			price += _challenge_price(stage)
		return price - int(catalog.linked_trial.stage_discount) * (challenge.stages.size() - 1)
	if challenge.has("waves"):
		var rules: Dictionary = catalog.combat_trial
		var total := int(rules.base_cost)
		for wave in challenge.waves:
			total += int(rules.marksman_cost) * int(wave.marksmen) + int(rules.rusher_cost) * int(wave.rushers)
		return total
	var climb_cost := 0
	for step in challenge.steps:
		if step.get("climb", false):
			climb_cost += int(catalog.challenge.climb.cost)
	return int(catalog.challenge.base_cost) + int(catalog.challenge.step_cost) * challenge.steps.size() + int(catalog.challenge.rule_cost) * challenge.get("rules", []).size() + int(catalog.challenge.bridge_cost) * challenge.get("bridges", []).size() + climb_cost

func is_combat_spawn(spawn: Dictionary) -> bool:
	return spawn.has("damage") or spawn.has("slow")

func _valid_spawn(spawn: Variant) -> bool:
	if not spawn is Dictionary or spawn.size() < 5 or spawn.size() > 10:
		return false
	for field in spawn:
		if field not in ["trigger", "search", "radius", "color", "duration", "motion", "random", "damage", "slow", "width", "placement"]:
			return false
	var motion: Variant = spawn.get("motion", "static")
	if motion not in ["static", "forward", "trap", "platform"] or not spawn.get("random", false) is bool:
		return false
	var rules: Dictionary = catalog.event_light
	if spawn.get("trigger") not in rules.triggers or not spawn.get("search") is String or spawn.search.length() > 80:
		return false
	var color: Variant = spawn.get("color")
	if not color is String or color.length() != 7 or not color.begins_with("#") or not Color.html_is_valid(color):
		return false
	var combat := is_combat_spawn(spawn)
	if (combat and motion == "static") or (motion == "trap" and not combat):
		return false
	if spawn.has("damage") and not lighting.read_integer(spawn.damage, 1, int(rules.projectile.max_damage)):
		return false
	if spawn.has("slow"):
		var slow: Variant = spawn.slow
		if not slow is Dictionary or slow.size() != 2:
			return false
		if not lighting.read_integer(slow.get("strength"), 1, int(rules.impact_slow.max_strength)) or not lighting.read_integer(slow.get("seconds"), 1, int(rules.impact_slow.max_seconds)):
			return false
	var durations: Dictionary = rules[motion] if motion in ["trap", "platform"] else rules
	if motion == "platform":
		if combat or spawn.trigger not in durations.triggers or spawn.get("placement") not in ["ahead", "below"]:
			return false
		if not lighting.read_integer(spawn.get("width"), int(durations.min_width), int(durations.max_width)):
			return false
	elif spawn.has("width") or spawn.has("placement"):
		return false
	var max_duration := int(rules.projectile.max_duration) if combat and motion == "forward" else int(durations.max_duration)
	return lighting.read_integer(spawn.get("radius"), int(rules.min_radius), int(rules.max_radius)) and lighting.read_integer(spawn.get("duration"), int(durations.min_duration), max_duration)


func _valid_buff(buff: Variant) -> bool:
	if not buff is Dictionary or buff.size() != 6:
		return false
	if buff.get("trigger") not in ["parry", "dash", "interval"] or buff.get("effect") not in ["haste", "slow", "invulnerable"]:
		return false
	var applicable_target := "enemy" if buff.effect == "slow" else "player"
	if buff.get("target") != applicable_target or (applicable_target == "enemy" and buff.trigger != "parry"):
		return false
	if not lighting.read_integer(buff.get("strength"), 1, 3) or not lighting.read_integer(buff.get("duration"), 1, 4):
		return false
	if buff.trigger == "interval":
		return lighting.read_integer(buff.get("interval"), maxi(4, 2 * int(buff.duration) + 2), 16)
	return lighting.read_integer(buff.get("interval"), 0, 0)

func price(plan: Dictionary) -> int:
	if plan.kind == "light":
		return lighting.cost(plan)
	var sum := 0
	if plan.light != null:
		sum += lighting.cost(plan.light)
	for entry in plan.stats:
		sum += int(catalog.stats[entry.stat].cost) * int(entry.steps)
	for buff in plan.buffs:
		sum += int(catalog.buff_base_cost) + int(buff.duration) * int(catalog.buff_duration_cost) + int(buff.strength) * int(catalog.buff_strength_cost)
		if buff.trigger == "interval" or buff.effect == "invulnerable":
			sum += int(catalog.buff_special_cost)
	var rules: Dictionary = catalog.event_light
	for spawn in plan.get("spawns", []):
		sum += int(rules.base_cost) + int(spawn.duration) + ceili((float(spawn.radius) - float(rules.min_radius)) / float(rules.radius_per_point))
		if spawn.get("motion") == "forward":
			sum += int(rules.forward_cost)
		if spawn.get("random", false):
			sum += int(rules.random_cost)
		sum += int(spawn.get("damage", 0)) * int(rules.projectile.damage_cost)
		if spawn.get("motion") == "trap":
			sum += int(rules.trap.base_cost)
		elif spawn.get("motion") == "platform":
			var config: Dictionary = rules.platform
			sum += int(config.base_cost) + ceili((float(spawn.width) - float(config.min_width)) / float(config.width_per_point))
		if spawn.has("slow"):
			sum += int(rules.impact_slow.unit_cost) * (int(spawn.slow.strength) + int(spawn.slow.seconds))
	if plan.has("challenge"):
		sum += _challenge_price(plan.challenge)
	if plan.has("entity"):
		sum += entities.price(plan.entity)
	if plan.has("diy"):
		sum += diy.price(plan.diy)
	if plan.has("recipe"):
		sum += recipe_rules.price(plan.recipe)
	return sum

func light_for(plan: Dictionary) -> Variant:
	return plan if plan.kind == "light" else plan.light

func can_light_opening(plan: Dictionary) -> bool:
	if plan.has("recipe") and recipe_rules.can_open(plan.recipe):
		return true
	if plan.has("diy") and diy.can_open(plan.diy):
		return true
	if lighting.opens_gate(light_for(plan)) or (plan.has("entity") and plan.entity.components.has("glow")):
		return true
	for spawn in plan.get("spawns", []):
		if spawn.trigger in catalog.event_light.opening_triggers:
			return true
	return false

func normalize(plan: Dictionary) -> Dictionary:
	var copy := plan.duplicate(true)
	var light: Variant = light_for(copy)
	if light != null:
		for field in ["radius", "idle_radius", "duration"]:
			light[field] = int(light[field])
		if light.mode == "screen":
			light.position.x_pct = int(light.position.x_pct)
			light.position.y_pct = int(light.position.y_pct)
	if copy.kind == "rewrite":
		if copy.has("recipe"):
			copy.recipe = recipe_rules.normalize(copy.recipe)
		if copy.has("diy"):
			copy.diy = diy.normalize(copy.diy)
		if copy.has("entity"):
			copy.entity = entities.normalize(copy.entity)
		for entry in copy.stats:
			entry.steps = int(entry.steps)
		for effect in copy.buffs:
			for field in ["strength", "duration", "interval"]:
				effect[field] = int(effect[field])
		for spawn in copy.get("spawns", []):
			for field in ["radius", "duration"]:
				spawn[field] = int(spawn[field])
			if spawn.has("width"):
				spawn.width = int(spawn.width)
			if spawn.has("damage"):
				spawn.damage = int(spawn.damage)
			if spawn.has("slow"):
				spawn.slow.strength = int(spawn.slow.strength)
				spawn.slow.seconds = int(spawn.slow.seconds)
		if copy.has("challenge"):
			if copy.challenge.has("environment"):
				copy.challenge.environment.version = int(copy.challenge.environment.version)
			for stage in copy.challenge.get("stages", [copy.challenge]):
				_normalize_stage(stage)
	return copy

func _normalize_stage(stage: Dictionary) -> void:
	if stage.has("route"):
		for segment in stage.route:
			for field in ["gap", "rise", "width"]:
				segment[field] = int(segment[field])
		return
	stage.seconds = int(stage.seconds)
	for wave in stage.get("waves", []):
		wave.marksmen = int(wave.marksmen)
		wave.rushers = int(wave.rushers)
	for step in stage.get("steps", []):
		step.gap = int(step.gap)
		step.rise = int(step.rise)
	for bridge in stage.get("bridges", []):
		bridge.at = int(bridge.at)
	for hook in stage.get("rules", []):
		hook.after = int(hook.after)
		hook.amount = int(hook.amount)
