extends RefCounted

const Rules := preload("res://scripts/recipe_rules.gd")

var schema := Rules.new()
var _profiles := {}
var _player: CharacterBody2D
var _subscriptions := {}
var _ready_at := {}
var _timer_at := {}

func restore(purchases: Array) -> void:
	var builtin: Dictionary = schema.catalog.default
	_profiles = {builtin.id: {"recipe": builtin, "assets": {}, "revision": "builtin"}}
	for purchase in purchases:
		var recipe: Variant = purchase.plan.get("recipe")
		var assets: Variant = purchase.get("recipe_sprites")
		if schema.valid(recipe) and schema.valid_assets(recipe, assets):
			_profiles[recipe.id] = {"recipe": recipe, "assets": assets, "revision": purchase.id}
	var revisions: Array = _profiles.values().map(func(profile): return profile.revision)
	for timer_key in _timer_at.keys():
		if timer_key.get_slice("/", 0) not in revisions:
			_timer_at.erase(timer_key)
	_subscriptions.clear()
	for id in _profiles:
		var entry: Dictionary = _profiles[id]
		for index in range(entry.recipe.rules.size()):
			var rule: Dictionary = entry.recipe.rules[index]
			if not _subscriptions.has(rule.event):
				_subscriptions[rule.event] = []
			_subscriptions[rule.event].append({"id": id, "index": index, "rule": rule, "assets": entry.assets})

func reset() -> void:
	_ready_at.clear()
	_timer_at.clear()

func snapshot() -> Array:
	var result := []
	for entry in _profiles.values():
		result.append(schema.normalize(entry.recipe))
	return result

func revision(id: String) -> String:
	return _profiles[id].revision

func is_current(id: String, revision_id: String) -> bool:
	return _profiles.has(id) and _profiles[id].revision == revision_id

func allows(recipe: Dictionary) -> bool:
	return _profiles.has(recipe.id) or _profiles.size() < int(schema.catalog.max_active) + 1

func dispatch(event: String, clock: float, context: Dictionary, execute: Callable) -> void:
	for binding in _subscriptions.get(event, []):
		var rule: Dictionary = binding.rule
		if not _condition_met(rule.get("condition", "")):
			continue
		var key := "%s/%d" % [binding.id, binding.index]
		if Rules.SOURCES.has(event):
			if binding.id != context.recipe_id or rule.source != context.source or not is_current(binding.id, context.revision):
				continue
		elif event == "install":
			if not is_current(binding.id, context.revision):
				continue
		elif event == "interval":
			var timer_key := "%s/%s" % [revision(binding.id), key]
			var period := float(rule.cooldown_ms) / 1000.0
			if not _timer_at.has(timer_key):
				_timer_at[timer_key] = clock + period
			if clock + 0.00001 < float(_timer_at[timer_key]):
				continue
			_timer_at[timer_key] = maxf(clock, float(_timer_at[timer_key])) + period
		elif clock < float(_ready_at.get(key, 0.0)):
			continue
		elif rule.cooldown_ms > 0:
			_ready_at[key] = clock + float(rule.cooldown_ms) / 1000.0
		for action in rule.actions:
			execute.call(action, context, binding.id, binding.assets)

func has_pickup_effect(recipe_id: String, source: String, effect: String) -> bool:
	for binding in _subscriptions.get("pickup", []):
		if binding.id == recipe_id and binding.rule.source == source:
			return binding.rule.actions.all(func(action): return action.op == effect)
	return false

func _condition_met(condition: String) -> bool:
	if not condition.is_empty() and not is_instance_valid(_player):
		return false
	match condition:
		"grounded": return _player.is_on_floor()
		"airborne": return not _player.is_on_floor()
		"health_below_half": return _player.health * 2.0 < _player.max_health
	return true

func configure_player(player: CharacterBody2D) -> void:
	_player = player
	for action in _profiles.perfect_parry.recipe.rules[0].actions:
		if action.op == "guard_window":
			player.guard_window_start = float(action.start_ms) / 1000.0
			player.guard_window_end = float(action.end_ms) / 1000.0
			return

func guard(player: CharacterBody2D, shot: Dictionary) -> Dictionary:
	var result := {}
	var direction := signf(shot.get("speed", 0.0))
	dispatch("guard_confirmed", player.clock, {}, func(action, _context, _id, _assets):
		match action.op:
			"reflect":
				if not shot.is_empty():
					shot.reflected = true
					shot.speed = -direction * float(action.speed)
			"recoil":
				if direction != 0.0:
					player.recoil_from_projectile(direction, float(action.speed), float(action.ms) / 1000.0)
			"invulnerable":
				player.set_invincibility(float(action.ms) / 1000.0)
			"slow_time", "expose":
				result[action.op] = float(action.ms) / 1000.0
	)
	return result
