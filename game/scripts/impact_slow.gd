extends RefCounted

const RecipeBuffs := preload("res://scripts/recipe_buffs.gd")
var buffs := RecipeBuffs.new()
var _until := {}

func apply(effect: Dictionary, now: float) -> void:
	if effect.is_empty():
		return
	var strength := int(effect.strength)
	_until[strength] = maxf(float(_until.get(strength, 0.0)), now + float(effect.seconds))

func speed(now: float, recipe_clock: float = -1.0) -> float:
	var strongest := buffs.magnitude("slow", recipe_clock) if recipe_clock >= 0.0 else 0
	for strength: int in _until:
		if float(_until[strength]) > now:
			strongest = maxi(strongest, strength)
	return 1.0 - 0.20 * strongest

func clear() -> void:
	_until.clear()
	buffs.clear()
