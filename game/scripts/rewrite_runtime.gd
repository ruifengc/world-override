extends RefCounted

var counts := {}
var buffs: Array[Dictionary] = []
var active_until := {}
var next_pulse := {}
var diy_buffs := {}
var clock := 0.0
var runner: CharacterBody2D

func restore(player: CharacterBody2D, purchases: Array) -> void:
	runner = player
	counts.clear()
	buffs.clear()
	reset()
	for plan in purchases:
		if not plan is Dictionary:
			continue
		for entry in plan.get("stats", []):
			counts[entry.stat] = count(entry.stat) + int(entry.steps)
		for buff in plan.get("buffs", []):
			buffs.append(buff)
			if buff.trigger == "interval":
				next_pulse[buffs.size() - 1] = clock + float(buff.interval)
	runner.gravity_scale = maxf(0.55, 1.0 - count("lower_gravity") * 0.12)
	runner.jump_scale = 1.0 + count("jump_height") * 0.10
	runner.speed_scale = 1.0 + count("move_speed") * 0.10
	runner.air_jumps = count("air_jump")
	runner.unlimited_air_jumps = count("unlimited_air_jump") > 0
	runner.extra_dash_guard = count("dash_guard") * 0.045
	runner.damage_reduction = minf(0.64, count("defense") * 0.16)
	var intended_health := 4 + count("health")
	runner.health = clampf(runner.health + intended_health - runner.max_health, 1.0, intended_health)
	runner.max_health = intended_health

func count(key: String) -> int:
	return int(counts.get(key, 0))

func reset() -> void:
	clock = 0.0
	next_pulse.clear()
	active_until.clear()
	diy_buffs.clear()
	if runner != null:
		runner.buff_speed_scale = 1.0
		runner.buff_jump_scale = 1.0
	for i in range(buffs.size()):
		if buffs[i].trigger == "interval":
			next_pulse[i] = float(buffs[i].interval)

func tick(delta: float) -> void:
	clock += delta
	for i in next_pulse:
		if clock >= float(next_pulse[i]):
			_activate(i)
			next_pulse[i] = clock + float(buffs[i].interval)
	runner.buff_speed_scale = 1.0 + magnitude("haste") * 0.16
	runner.buff_jump_scale = 1.0 + magnitude("jump") * 0.12

func trigger(event: String) -> void:
	for i in range(buffs.size()):
		if buffs[i].trigger == event:
			_activate(i)

func _activate(i: int) -> void:
	var buff := buffs[i]
	active_until[i] = clock + float(buff.duration)
	if buff.effect == "invulnerable":
		runner.set_invincibility(float(buff.duration))

func apply_diy_buff(effect: String, strength: int, seconds: float) -> void:
	if clock < float(diy_buffs.get(effect, {}).get("ready", 0.0)):
		return
	diy_buffs[effect] = {"strength": strength, "until": clock + seconds, "ready": clock + seconds * 4.0}
	if effect == "invulnerable":
		runner.set_invincibility(seconds)

func apply_recipe_status(effect: String, strength: int, seconds: float) -> void:
	var previous: Dictionary = diy_buffs.get(effect, {})
	var ending := float(previous.get("until", 0.0))
	if ending > clock:
		strength = maxi(strength, int(previous.strength))
	diy_buffs[effect] = {"strength": strength, "until": maxf(ending, clock + seconds),
		"ready": maxf(float(previous.get("ready", 0.0)), clock + seconds)}

func magnitude(effect: String) -> int:
	var external: Dictionary = diy_buffs.get(effect, {})
	var best := int(external.get("strength", 0)) if float(external.get("until", 0.0)) > clock else 0
	for i in active_until:
		if float(active_until[i]) > clock and buffs[i].effect == effect:
			best = maxi(best, int(buffs[i].strength))
	return best

func active_snapshot() -> Array:
	var effects := {}
	for index in active_until:
		var remaining := clampi(roundi((float(active_until[index]) - clock) * 1000.0), 0, 4000)
		if remaining <= 0:
			continue
		var effect: Dictionary = buffs[index]
		var strength := int(effect.strength)
		var old: Dictionary = effects.get(effect.effect, {"strength": 0, "remaining_ms": 0})
		if strength > old.strength or (strength == old.strength and remaining > old.remaining_ms):
			effects[effect.effect] = {"effect": effect.effect, "strength": strength, "remaining_ms": remaining}
	for effect: String in diy_buffs:
		var external: Dictionary = diy_buffs[effect]
		var remaining := roundi((float(external.until) - clock) * 1000.0)
		if remaining <= 0:
			continue
		var previous: Dictionary = effects.get(effect, {"strength": 0, "remaining_ms": 0})
		if external.strength > previous.strength or (external.strength == previous.strength and remaining > previous.remaining_ms):
			effects[effect] = {"effect": effect, "strength": external.strength, "remaining_ms": remaining}
	return effects.values()

func enemy_speed() -> float:
	return 1.0 - magnitude("slow") * 0.20
