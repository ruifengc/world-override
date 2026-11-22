extends RefCounted

var resistance := 0.0
var _active := {}

func apply(action: Dictionary, recipe_id: String, revision: String, clock: float) -> bool:
	var duration := float(action.ms) * 0.001 * (1.0 - clampf(resistance, 0.0, 1.0))
	if duration <= 0.0:
		return false
	var key := "%s/%s" % [revision, action.id]
	var existing: Dictionary = _active.get(key, {})
	if not existing.is_empty() and float(existing.until) > clock:
		existing.until = maxf(float(existing.until), clock + duration)
		return false
	var period := float(action.every_ms) * 0.001
	_active[key] = {"recipe_id": recipe_id, "revision": revision, "source": action.id,
		"effect": action.effect, "strength": int(action.strength), "until": clock + duration,
		"period": period, "next": clock + period}
	return true

func advance(clock: float, is_current: Callable) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	for key in _active.keys():
		var entry: Dictionary = _active[key]
		if not is_current.call(entry.recipe_id, entry.revision):
			_active.erase(key)
		elif clock >= float(entry.until):
			_active.erase(key)
			events.append({"event": "buff_expired", "entry": entry})
		elif float(entry.period) > 0.0 and clock >= float(entry.next):
			entry.next = maxf(float(entry.next) + float(entry.period), clock + 0.00001)
			events.append({"event": "buff_tick", "entry": entry})
	return events

func magnitude(effect: String, clock: float) -> int:
	var amount := 0
	for entry in _active.values():
		if entry.effect == effect and float(entry.until) > clock:
			amount = maxi(amount, int(entry.strength))
	return amount

func snapshot(clock: float) -> Array:
	var result := []
	for entry in _active.values():
		var remaining := roundi((float(entry.until) - clock) * 1000.0)
		if remaining > 0:
			result.append({"id": entry.source, "effect": entry.effect, "strength": entry.strength,
				"remaining_ms": remaining})
	return result.slice(-12)

func clear() -> void:
	_active.clear()
