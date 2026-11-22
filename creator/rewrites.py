"""Validation, pricing and bounded downgrades for opt-in rewrite plans."""
import json
import re
from pathlib import Path
from copy import deepcopy

from . import diy, entities, lighting, maps, recipes

RULES = json.loads((Path(__file__).resolve().parents[1] / 'game/rules/rewrites.json').read_text())
STATS = RULES['stats']
STAT_NAMES = {
    'lower_gravity': '自身重力', 'jump_height': '起跳速度', 'air_jump': '空中跳跃',
    'unlimited_air_jump': '无限空中跳跃', 'move_speed': '移速', 'health': '生命',
    'defense': '防御', 'dash_guard': '冲刺无敌', 'attack_power': '刀伤', 'attack_reach': '斩击距离',
}


CLIENT_CAPABILITIES = {
    'spawn_events': (),
    'screen_lights': (),
    'spawn_modes': ('spawn_events',),
    'challenge_content': (),
    'interactive_trials': ('challenge_content',),
    'combat_trials': ('challenge_content',),
    'linked_trials': ('interactive_trials', 'combat_trials'),
    'combat_spawns': ('spawn_modes',),
    'impact_spawns': ('combat_spawns',),
    'terrain_spawns': ('spawn_modes',),
    'bridge_devices': ('challenge_content',),
    'wall_trials': ('challenge_content',),
    'entity_patches': (),
    'pet_skins': ('entity_patches',),
    'diy_patches': (),
    'recipes': (),
    'recipe_effect_graph': ('recipes',),
    'recipe_area_fields': ('recipe_effect_graph',),
    'recipe_buffs': ('recipe_effect_graph',),
    'recipe_vfx': ('recipe_effect_graph',),
    'recipe_visual_layers': ('recipe_area_fields',),
    'recipe_deliveries': ('recipes',),
    'unlimited_air_jump': (),
    'expanded_air_jumps': (),
    'map_patches': ('linked_trials',),
    'world_maps': ('map_patches',),
}


def validate_context(value):
    if (not isinstance(value, dict) or set(value) - {'opened', 'owned'} - CLIENT_CAPABILITIES.keys()
            or type(value.get('opened')) is not bool):
        raise ValueError('invalid rewrite context')
    owned = value.get('owned')
    if not isinstance(owned, dict) or set(owned) - set(STATS):
        raise ValueError('invalid owned stats')
    flags = {name: value.get(name, False) for name in CLIENT_CAPABILITIES}
    if any(type(enabled) is not bool for enabled in flags.values()):
        raise ValueError('invalid event capability')
    for name, prerequisites in CLIENT_CAPABILITIES.items():
        if flags[name] and not all(flags[required] for required in prerequisites):
            raise ValueError('invalid event capability')
    supported_stats = stats_for_client(flags)
    for stat, steps in owned.items():
        if stat not in supported_stats or type(steps) is not int or not 0 <= steps <= supported_stats[stat]['max']:
            raise ValueError('invalid owned stat steps')
    return {'opened': value['opened'], 'owned': dict(owned), **flags}

def validate_spawn(spawn, allow_modes=False, allow_damage=False, allow_impacts=False, allow_terrain=False):
    rules = RULES['event_light']
    required = {'trigger', 'search', 'radius', 'color', 'duration'}
    optional = ({'motion', 'random'} if allow_modes else set()) | ({'damage'} if allow_damage else set())
    if allow_impacts:
        optional.add('slow')
    if allow_terrain:
        optional.update(('width', 'placement'))
    if not isinstance(spawn, dict) or not required.issubset(spawn) or set(spawn) - required - optional:
        raise ValueError('invalid event light fields')
    if spawn['trigger'] not in (rules['triggers'] if allow_modes else ('jump', 'dash', 'parry')):
        raise ValueError('invalid event light trigger')
    search = lighting.plain_text(spawn['search'], 80)
    color = spawn['color']
    if not re.fullmatch(r"[a-zA-Z0-9 '-]+", search) or not isinstance(color, str) or not re.fullmatch(r'#[0-9a-fA-F]{6}', color):
        raise ValueError('invalid event light appearance')
    motion, randomized = spawn.get('motion', 'static'), spawn.get('random', False)
    motions = ['static', 'forward']
    if allow_impacts:
        motions.append('trap')
    if allow_terrain:
        motions.append('platform')
    if motion not in motions or type(randomized) is not bool:
        raise ValueError('invalid event light variation')
    combat = 'damage' in spawn or 'slow' in spawn
    duration_rules = rules[motion] if motion in ('trap', 'platform') else rules
    if motion == 'platform':
        if combat or spawn['trigger'] not in duration_rules['triggers'] or not {'width', 'placement'} <= spawn.keys():
            raise ValueError('invalid platform trigger or fields')
        if spawn['placement'] not in ('ahead', 'below'):
            raise ValueError('invalid platform placement')
    elif 'width' in spawn or 'placement' in spawn:
        raise ValueError('platform parameters require platform motion')
    max_duration = rules['projectile']['max_duration'] if combat and motion == 'forward' else duration_rules['max_duration']
    if (combat and motion == 'static') or (motion == 'trap' and not combat):
        raise ValueError('impact effects require a forward projectile or a trap')
    result = {'trigger': spawn['trigger'], 'search': search, 'color': color.lower(),
              'radius': lighting.integer(spawn['radius'], rules['min_radius'], rules['max_radius']),
              'duration': lighting.integer(spawn['duration'], duration_rules['min_duration'], max_duration)}
    if motion != 'static':
        result['motion'] = motion
    if randomized:
        result['random'] = True
    if motion == 'platform':
        result['width'] = lighting.integer(spawn['width'], duration_rules['min_width'], duration_rules['max_width'])
        result['placement'] = spawn['placement']
    if 'damage' in spawn:
        result['damage'] = lighting.integer(spawn['damage'], 1, rules['projectile']['max_damage'])
    if 'slow' in spawn:
        effect = spawn['slow']
        config = rules['impact_slow']
        if not isinstance(effect, dict) or set(effect) != {'strength', 'seconds'}:
            raise ValueError('invalid impact slow')
        result['slow'] = {'strength': lighting.integer(effect['strength'], 1, config['max_strength']),
                          'seconds': lighting.integer(effect['seconds'], 1, config['max_seconds'])}
    return result


def validate_challenge(challenge, allow_rules=False, allow_bridges=False, allow_climb=False):
    rules = RULES['challenge']
    required = {'name', 'seconds', 'steps'}
    optional = ({'rules'} if allow_rules else set()) | ({'bridges'} if allow_bridges else set())
    if not isinstance(challenge, dict) or not required.issubset(challenge) or set(challenge) - required - optional:
        raise ValueError('invalid challenge fields')
    name = lighting.plain_text(challenge['name'], 40)
    seconds = lighting.integer(challenge['seconds'], rules['min_seconds'], rules['max_seconds'])
    steps = challenge['steps']
    if not isinstance(steps, list) or not rules['min_steps'] <= len(steps) <= rules['max_steps']:
        raise ValueError('invalid challenge steps')
    checked, cumulative = [], 0
    for step in steps:
        if not isinstance(step, dict):
            raise ValueError('invalid challenge step')
        climb = allow_climb and set(step) == {'gap', 'rise', 'climb'} and step['climb'] is True
        if set(step) != {'gap', 'rise'} and not climb:
            raise ValueError('invalid challenge step fields')
        bounds = rules['climb'] if climb else rules
        gap = lighting.integer(step['gap'], rules['min_gap'], bounds['max_gap'])
        rise = lighting.integer(step['rise'], bounds['min_rise'], bounds['max_rise'])
        cumulative += rise
        if not rules['min_total_rise'] <= cumulative <= rules['max_total_rise']:
            raise ValueError('challenge rise out of bounds')
        checked.append({'gap': gap, 'rise': rise, **({'climb': True} if climb else {})})
    result = {'name': name, 'seconds': seconds, 'steps': checked}
    hooks = validate_trial_rules(checked, challenge.get('rules', []))
    if hooks:
        result['rules'] = hooks
    bridges = challenge.get('bridges', [])
    if not isinstance(bridges, list) or len(bridges) > rules['max_bridges']:
        raise ValueError('invalid bridge list')
    seen = set()
    for bridge in bridges:
        if not isinstance(bridge, dict) or set(bridge) != {'at', 'activation'}:
            raise ValueError('invalid bridge fields')
        index = lighting.integer(bridge['at'], 0, len(steps) - 1)
        if index in seen or bridge['activation'] not in ('interact', 'strike'):
            raise ValueError('invalid bridge switch')
        seen.add(index)
    if bridges:
        result['bridges'] = [dict(bridge) for bridge in bridges]
    return result


def validate_trial_rules(steps, hooks):
    rules = RULES['challenge']
    if not isinstance(hooks, list) or len(hooks) > rules['max_rules']:
        raise ValueError('invalid challenge rules')
    used, shifts, checked, total_bonus = set(), {}, [], 0
    for hook in hooks:
        if not isinstance(hook, dict) or set(hook) != {'after', 'effect', 'amount'}:
            raise ValueError('invalid challenge rule fields')
        after = lighting.integer(hook['after'], 1, len(steps) - 1)
        effect = hook['effect']
        if effect not in ('extend_time', 'shift_next') or (after, effect) in used:
            raise ValueError('invalid or repeated challenge rule')
        used.add((after, effect))
        if effect == 'extend_time':
            amount = lighting.integer(hook['amount'], 1, rules['max_time_bonus'])
            total_bonus += amount
            if total_bonus > rules['max_total_bonus']:
                raise ValueError('challenge time bonus out of bounds')
        else:
            amount = lighting.integer(hook['amount'], -rules['max_shift'], rules['max_shift'])
            if amount == 0:
                raise ValueError('challenge platform shift must move the platform')
            shifts[after] = amount
        checked.append({'after': after, 'effect': effect, 'amount': amount})
    height = 0
    for i, step in enumerate(steps):
        rise = step['rise']
        height += rise
        shift = shifts.get(i, 0)
        previous = shifts.get(i - 1, 0)
        if not rules['min_total_rise'] <= height + shift <= rules['max_total_rise']:
            raise ValueError('shifted challenge platform height out of bounds')
        bounds = rules['climb'] if step.get('climb') else rules
        if any(not bounds['min_rise'] <= possible <= bounds['max_rise'] for possible in (rise + shift, rise - previous, rise + shift - previous)):
            raise ValueError('shifted challenge platform creates an unsafe climb or drop')
    return checked


def validate_combat(challenge):
    rules = RULES['combat_trial']
    if set(challenge) != {'name', 'seconds', 'waves'}:
        raise ValueError('invalid combat trial fields')
    name = lighting.plain_text(challenge['name'], 40)
    seconds = lighting.integer(challenge['seconds'], rules['min_seconds'], rules['max_seconds'])
    waves = challenge['waves']
    if not isinstance(waves, list) or not 1 <= len(waves) <= rules['max_waves']:
        raise ValueError('invalid number of waves')
    total = 0
    for wave in waves:
        if not isinstance(wave, dict) or set(wave) != {'marksmen', 'rushers'}:
            raise ValueError('invalid wave fields')
        count = sum(lighting.integer(count, 0, rules['max_per_wave']) for count in wave.values())
        if not 1 <= count <= rules['max_per_wave']:
            raise ValueError('invalid wave size')
        total += count
    if total > rules['max_enemies']:
        raise ValueError('too many enemies')
    return {'name': name, 'seconds': seconds, 'waves': [dict(wave) for wave in waves]}


def validate_linked(challenge, allow_bridges=False, allow_climb=False):
    rules = RULES['linked_trial']
    if set(challenge) != {'name', 'stages'}:
        raise ValueError('invalid linked trial fields')
    name = lighting.plain_text(challenge['name'], 40)
    stages = challenge['stages']
    if not isinstance(stages, list) or not rules['min_stages'] <= len(stages) <= rules['max_stages']:
        raise ValueError('invalid number of linked trial stages')
    checked = []
    duration = 0
    for stage in stages:
        if not isinstance(stage, dict):
            raise ValueError('invalid linked trial stage')
        entry = validate_combat(stage) if 'waves' in stage else validate_challenge(stage, allow_rules=True, allow_bridges=allow_bridges, allow_climb=allow_climb)
        duration += entry['seconds'] + sum(hook['amount'] for hook in entry.get('rules', []) if hook['effect'] == 'extend_time')
        checked.append(entry)
    if duration > rules['max_seconds']:
        raise ValueError('linked trial duration exceeds limit')
    return {'name': name, 'stages': checked}


def challenge_cost(challenge):
    if 'environment' in challenge:
        return maps.cost(challenge, challenge_cost)
    if 'stages' in challenge:
        stages = challenge['stages']
        return sum(challenge_cost(stage) for stage in stages) - RULES['linked_trial']['stage_discount'] * (len(stages) - 1)
    if 'waves' in challenge:
        rules = RULES['combat_trial']
        return rules['base_cost'] + sum(wave['marksmen'] * rules['marksman_cost']
                                        + wave['rushers'] * rules['rusher_cost'] for wave in challenge['waves'])
    rules = RULES['challenge']
    return (rules['base_cost'] + rules['step_cost'] * len(challenge['steps'])
            + rules['rule_cost'] * len(challenge.get('rules', []))
            + rules['bridge_cost'] * len(challenge.get('bridges', []))
            + rules['climb']['cost'] * sum(step.get('climb', False) for step in challenge['steps']))


def stats_for_client(options):
    result = {}
    for name, spec in STATS.items():
        if 'capability' in spec and not options.get(spec['capability']):
            continue
        maximum = spec['max']
        if 'expanded_capability' in spec and not options.get(spec['expanded_capability']):
            maximum = spec['legacy_max']
        result[name] = {'cost': spec['cost'], 'max': maximum}
    return result


def validate_for_client(candidate, options):
    return validate(candidate, allow_spawns=options['spawn_events'], allow_modes=options['spawn_modes'],
                    allow_challenges=options['challenge_content'], allow_trial_rules=options['interactive_trials'],
                    allow_combat=options['combat_trials'], allow_linked=options['linked_trials'],
                    allow_damage=options['combat_spawns'], allow_impacts=options['impact_spawns'], allow_terrain=options['terrain_spawns'],
                    allow_bridges=options['bridge_devices'], allow_climb=options['wall_trials'], allow_entity=options['entity_patches'],
                    allow_maps=options['map_patches'], allow_pet_skins=options['pet_skins'],
                    allow_diy=options['diy_patches'], allow_screen=options['screen_lights'], allow_recipes=options['recipes'], allow_effect_graph=options['recipe_effect_graph'], allow_area_fields=options['recipe_area_fields'], allow_visual_layers=options['recipe_visual_layers'], allow_vfx=options['recipe_vfx'], allow_buffs=options['recipe_buffs'], allowed_stats=stats_for_client(options))


def validate(candidate, allow_spawns=False, allow_modes=False, allow_challenges=False, allow_trial_rules=False,
             allow_combat=False, allow_linked=False, allow_damage=False, allow_impacts=False, allow_terrain=False,
             allow_bridges=False, allow_climb=False, allow_entity=False, allow_maps=False, allow_pet_skins=False, allow_diy=False, allow_screen=False, allow_recipes=False, allow_effect_graph=False, allow_area_fields=False, allow_visual_layers=False, allow_vfx=False, allow_buffs=False, allowed_stats=None):
    if not isinstance(candidate, dict):
        raise ValueError('expected a structured proposal')
    if candidate.get('kind') != 'rewrite':
        return lighting.validate(candidate, allow_screen)
    required = {'kind', 'name', 'light', 'stats', 'buffs'}
    optional = ({'spawns'} if allow_spawns else set()) | ({'challenge'} if allow_challenges else set())
    if allow_entity:
        optional.add('entity')
    if allow_diy:
        optional.add('diy')
    if allow_recipes:
        optional.add('recipe')
    if not required.issubset(candidate) or set(candidate) - required - optional:
        raise ValueError('invalid rewrite fields')
    light = candidate['light']
    if light is not None:
        light = lighting.validate(light, allow_screen)
        if light['kind'] != 'light':
            raise ValueError('invalid rewrite light')
    stats, buffs = candidate['stats'], candidate['buffs']
    if not isinstance(stats, list) or len(stats) > RULES['max_stats']:
        raise ValueError('invalid stat list')
    if not isinstance(buffs, list) or len(buffs) > RULES['max_buffs']:
        raise ValueError('invalid buff list')
    checked_stats, seen = [], set()
    if allowed_stats is None:
        allowed_stats = stats_for_client({})
    for item in stats:
        if not isinstance(item, dict) or set(item) != {'stat', 'steps'}:
            raise ValueError('invalid stat')
        stat, steps = item['stat'], item['steps']
        if not isinstance(stat, str) or stat not in allowed_stats or stat in seen:
            raise ValueError('unknown or repeated stat')
        if type(steps) is not int or not 1 <= steps <= (1 if stat == 'unlimited_air_jump' else 100):
            raise ValueError('invalid stat steps')
        checked_stats.append({'stat': stat, 'steps': steps})
        seen.add(stat)
    if {'air_jump', 'unlimited_air_jump'} <= seen:
        raise ValueError('unlimited air jump already includes finite air jumps')
    checked_buffs = []
    for item in buffs:
        if not isinstance(item, dict) or set(item) != {'trigger', 'target', 'effect', 'strength', 'duration', 'interval'}:
            raise ValueError('invalid buff')
        trigger, target, effect = item['trigger'], item['target'], item['effect']
        if trigger not in ('parry', 'dash', 'interval') or target not in ('player', 'enemy'):
            raise ValueError('invalid buff trigger or target')
        if (effect, target) not in (('haste', 'player'), ('invulnerable', 'player'), ('slow', 'enemy')):
            raise ValueError('invalid buff effect or target')
        if trigger in ('dash', 'interval') and target != 'player':
            raise ValueError('invalid buff trigger target')
        strength, duration, interval = item['strength'], item['duration'], item['interval']
        if type(strength) is not int or not 1 <= strength <= 3 or type(duration) is not int or not 1 <= duration <= 4:
            raise ValueError('invalid buff strength or duration')
        if type(interval) is not int or (trigger == 'interval' and not max(4, duration * 2 + 2) <= interval <= 16) or (trigger != 'interval' and interval != 0):
            raise ValueError('invalid buff interval')
        checked_buffs.append(dict(item))
    spawns = candidate.get('spawns', [])
    if not isinstance(spawns, list) or len(spawns) > RULES['max_spawns']:
        raise ValueError('invalid event light list')
    checked_spawns = [validate_spawn(spawn, allow_modes, allow_damage, allow_impacts, allow_terrain) for spawn in spawns]
    combat_triggers = [spawn['trigger'] for spawn in checked_spawns if 'damage' in spawn or 'slow' in spawn]
    if len(set(combat_triggers)) != len(combat_triggers):
        raise ValueError('only one combat object per trigger')
    platform_triggers = [spawn['trigger'] for spawn in checked_spawns if spawn.get('motion') == 'platform']
    if len(set(platform_triggers)) != len(platform_triggers):
        raise ValueError('only one platform per trigger')
    challenge = None
    if 'challenge' in candidate:
        content = candidate['challenge']
        if allow_maps and isinstance(content, dict) and 'environment' in content:
            def check_room(room):
                return (validate_combat(room) if 'waves' in room else
                        validate_challenge(room, allow_trial_rules, allow_bridges, allow_climb))
            challenge = maps.validate(content, check_room)
        elif allow_linked and isinstance(content, dict) and 'stages' in content:
            challenge = validate_linked(content, allow_bridges, allow_climb)
        elif allow_combat and isinstance(content, dict) and 'waves' in content:
            challenge = validate_combat(content)
        else:
            challenge = validate_challenge(content, allow_trial_rules, allow_bridges, allow_climb)
    entity = entities.validate(candidate['entity'], allow_pet_skins) if 'entity' in candidate else None
    patch = diy.validate(candidate['diy']) if 'diy' in candidate else None
    recipe = recipes.validate(candidate['recipe'], allow_effect_graph, allow_area_fields, allow_visual_layers, allow_vfx, allow_buffs) if 'recipe' in candidate else None
    if recipe is None and patch is None and entity is None and light is None and not checked_stats and not checked_buffs and not checked_spawns and challenge is None:
        raise ValueError('empty rewrite')
    result = {'kind': 'rewrite', 'name': lighting.plain_text(candidate['name'], 48), 'light': light,
              'stats': checked_stats, 'buffs': checked_buffs}
    if checked_spawns:
        result['spawns'] = checked_spawns
    if entity is not None:
        result['entity'] = entity
    if patch is not None:
        result['diy'] = patch
    if recipe is not None:
        result['recipe'] = recipe
    if challenge is not None:
        result['challenge'] = challenge
    return result


def cost(plan):
    if plan['kind'] == 'light':
        return lighting.cost(plan)
    amount = lighting.cost(plan['light']) if plan['light'] else 0
    if 'recipe' in plan:
        amount += recipes.cost(plan['recipe'])
    amount += sum(STATS[item['stat']]['cost'] * item['steps'] for item in plan['stats'])
    for buff in plan['buffs']:
        amount += (RULES['buff_base_cost'] + buff['duration'] * RULES['buff_duration_cost']
                   + buff['strength'] * RULES['buff_strength_cost']
                   + (RULES['buff_special_cost'] if buff['trigger'] == 'interval' or buff['effect'] == 'invulnerable' else 0))
    rules = RULES['event_light']
    for spawn in plan.get('spawns', []):
        step = rules['radius_per_point']
        amount += rules['base_cost'] + spawn['duration'] + (spawn['radius'] - rules['min_radius'] + step - 1) // step
        amount += rules['forward_cost'] if spawn.get('motion') == 'forward' else 0
        amount += rules['random_cost'] if spawn.get('random') else 0
        amount += rules['projectile']['damage_cost'] * spawn.get('damage', 0)
        if spawn.get('motion') == 'trap':
            amount += rules['trap']['base_cost']
        if spawn.get('motion') == 'platform':
            platform = rules['platform']
            step = platform['width_per_point']
            amount += platform['base_cost'] + (spawn['width'] - platform['min_width'] + step - 1) // step
        if 'slow' in spawn:
            amount += rules['impact_slow']['unit_cost'] * (spawn['slow']['strength'] + spawn['slow']['seconds'])
    if plan.get('challenge'):
        amount += challenge_cost(plan['challenge'])
    if 'entity' in plan:
        amount += entities.cost(plan['entity'])
    if 'diy' in plan:
        amount += diy.cost(plan['diy'])
    return amount


def can_open(plan):
    return bool((plan.get('recipe') and recipes.can_open(plan['recipe'])) or (plan.get('diy') and diy.can_open(plan['diy'])) or lighting.opens_gate(plan['light']) or 'glow' in plan.get('entity', {}).get('components', {}) or any(spawn['trigger'] in RULES['event_light']['opening_triggers']
                                     for spawn in plan.get('spawns', [])))


def _trim_wave(waves):
    final_wave = waves[-1]
    if sum(final_wave.values()) > 1:
        final_wave['rushers' if final_wave['rushers'] > 0 else 'marksmen'] -= 1
        return True
    if len(waves) > 1:
        waves.pop()
        return True
    return False


def _trim_stage(stage):
    if 'waves' in stage:
        return _trim_wave(stage['waves'])
    if stage.get('rules'):
        stage['rules'].pop()
        if not stage['rules']:
            del stage['rules']
        return True
    if stage.get('bridges'):
        stage['bridges'].pop()
        if not stage['bridges']:
            del stage['bridges']
        return True
    if len(stage['steps']) > RULES['challenge']['min_steps']:
        stage['steps'].pop()
        return True
    return False


def fit_budget(plan, balance, context):
    """Enforce cumulative stat caps, then remove effects to fit available points."""
    if plan['kind'] == 'light':
        available = balance if context['opened'] or lighting.opens_gate(plan) else max(0, balance - RULES['light_reserve'])
        return lighting.fit_budget(plan, available)
    choice = {'kind': 'rewrite', 'name': plan['name'], 'light': dict(plan['light']) if plan['light'] else None,
              'stats': [dict(x) for x in plan['stats']], 'buffs': [dict(x) for x in plan['buffs']]}
    if 'spawns' in plan:
        choice['spawns'] = deepcopy(plan['spawns'])
    if 'entity' in plan:
        choice['entity'] = deepcopy(plan['entity'])
    if 'recipe' in plan:
        choice['recipe'] = deepcopy(plan['recipe'])
    if 'diy' in plan:
        choice['diy'] = deepcopy(plan['diy'])
    changes = []
    if plan.get('challenge'):
        if context['opened']:
            choice['challenge'] = deepcopy(plan['challenge'])
        else:
            changes.append('挑战需要先开启第一道门，已移除挑战')
    supported_stats = stats_for_client(context)
    for item in choice['stats']:
        if item['stat'] == 'air_jump' and context['owned'].get('unlimited_air_jump'):
            item['steps'] = 0
            changes.append('已拥有无限空中跳跃')
            continue
        remaining = supported_stats[item['stat']]['max'] - context['owned'].get(item['stat'], 0)
        if item['steps'] > remaining:
            item['steps'] = remaining
            changes.append('已拥有无限空中跳跃' if item['stat'] == 'unlimited_air_jump'
                           else f"{STAT_NAMES[item['stat']]}按累计上限调整")
    choice['stats'] = [item for item in choice['stats'] if item['steps']]
    available = balance
    if not context['opened'] and not can_open(choice):
        available = max(0, balance - RULES['light_reserve'])
    if choice.get('challenge', {}).get('environment'):
        challenge = choice['challenge']
        stages = challenge['stages']
        for room in reversed(stages):
            while challenge_cost(challenge) > available:
                route = room.get('route')
                if route is not None:
                    if len(route) <= maps.RULES['min_segments']:
                        break
                    route.pop()
                elif not _trim_stage(room):
                    break
                changes.append('缩短地图路线或精简房间内的机关和敌人')
        while challenge_cost(challenge) > available and len(stages) > 1:
            stages.pop()
            changes.append('减少地图房间数量，保留区域风格')
        if challenge_cost(challenge) > available:
            return None, changes + ['异常值不足以生成可通行的地图']
    elif choice.get('challenge', {}).get('stages'):
        challenge = choice['challenge']
        for stage in reversed(challenge['stages']):
            while challenge_cost(challenge) > available and _trim_stage(stage):
                changes.append('减少组合挑战中的机关、路线或敌人，保留关卡顺序')
        if challenge_cost(challenge) > available:
            return None, changes + ['异常值不足以保留组合挑战的全部关卡']
    elif choice.get('challenge', {}).get('waves'):
        challenge = choice['challenge']
        while challenge_cost(challenge) > available and _trim_wave(challenge['waves']):
            changes.append('减少战斗挑战中的敌人以降低费用')
        if challenge_cost(challenge) > available:
            return None, changes + ['异常值不足以生成至少一名敌人']
    elif choice.get('challenge'):
        challenge = choice['challenge']
        rules = RULES['challenge']
        while cost(choice) > available and len(challenge['steps']) > rules['min_steps']:
            challenge['steps'].pop()
            for field, key in (('rules', 'after'), ('bridges', 'at')):
                if field in challenge:
                    challenge[field] = [entry for entry in challenge[field] if entry[key] < len(challenge['steps'])]
                    if not challenge[field]:
                        del challenge[field]
            changes.append('缩短挑战路线以降低费用')
        while challenge_cost(challenge) > available and _trim_stage(challenge):
            changes.append('精简跑酷机关或路线以降低费用')
        if challenge_cost(challenge) > available:
            del choice['challenge']
            changes.append('移除挑战以降低费用')
    # Reduce an effect before dropping it, keeping the stated trigger and target.
    for buff in reversed(choice['buffs']):
        original = (buff['strength'], buff['duration'])
        while cost(choice) > available and (buff['strength'] > 1 or buff['duration'] > 1):
            field = 'strength' if buff['strength'] > 1 else 'duration'
            buff[field] -= 1
        if (buff['strength'], buff['duration']) != original:
            changes.append('降低一项状态的强度或持续时间')
    while cost(choice) > available and choice['buffs']:
        choice['buffs'].pop()
        changes.append('移除一个增益效果以降低费用')
    for spawn in reversed(choice.get('spawns', [])):
        if cost(choice) > available:
            rules = RULES['event_light']
            original_light = (spawn['radius'], spawn['duration'])
            spawn['radius'] = rules['min_radius']
            if cost(choice) > available:
                motion = spawn.get('motion')
                duration_rules = rules[motion] if motion in ('trap', 'platform') else rules
                spawn['duration'] = duration_rules['min_duration']
            if (spawn['radius'], spawn['duration']) != original_light:
                changes.append('缩小造物的照明范围或存在时间')
    for spawn in reversed(choice.get('spawns', [])):
        if cost(choice) > available and spawn.get('motion') == 'platform':
            config = RULES['event_light']['platform']
            if spawn['width'] > config['min_width']:
                spawn['width'] = config['min_width']
                changes.append('缩短临时平台，保留落脚点')
        if cost(choice) > available and spawn.get('damage', 0) > 1:
            spawn['damage'] = 1
            changes.append('将攻击造物的伤害降至 1，保留命中效果')
        if 'slow' in spawn:
            effect = spawn['slow']
            for field in ('seconds', 'strength'):
                while cost(choice) > available and effect[field] > 1:
                    effect[field] -= 1
                    changes.append('减弱或缩短命中减速，保留减速效果')
    for item in reversed(choice['stats'][:]):
        if item['stat'] == 'unlimited_air_jump':
            continue
        original_steps = item['steps']
        while cost(choice) > available and item['steps']:
            item['steps'] -= 1
        if item['steps'] != original_steps:
            if item['stat'] == 'air_jump':
                owned = context['owned'].get('air_jump', 0)
                exact_cost = cost(choice) + (original_steps - item['steps']) * STATS['air_jump']['cost']
                changes.append(f"原方案需 {exact_cost} 点，已将 {owned + original_steps + 1} 段跳降为 "
                               f"{owned + item['steps'] + 1} 段跳")
            else:
                changes.append(f"降低{STAT_NAMES[item['stat']]}的改动幅度")
        if item['steps'] == 0:
            choice['stats'].remove(item)
    if 'recipe' in choice and cost(choice) > available:
        rule_budget = available - (cost(choice) - recipes.cost(choice['recipe']))
        if recipes.fit_shield_duration(choice['recipe'], rule_budget):
            changes.append('保留护盾触发间隔和吸收量，缩短每次持续时间')
        minimum_damage = recipes.GRAPH['operations']['area_damage']['fields']['damage_milli'][0]
        if recipes.fit_effect_strength(choice['recipe'], rule_budget, 'area_damage', 'damage_milli', minimum_damage):
            changes.append('保留范围、发光和触发频率，降低每次范围伤害')
        if recipes.fit_effect_strength(choice['recipe'], rule_budget, 'damage_target', 'damage_milli', minimum_damage):
            changes.append('保留 Buff 连锁与触发频率，降低目标伤害')
        if recipes.fit_effect_strength(choice['recipe'], rule_budget, 'apply_buff', 'strength', 1):
            changes.append('保留 Buff 的目标、周期和到期效果，降低强度')
    if 'entity' in choice and cost(choice) > available:
        original = entities.cost(choice['entity'])
        entities.downgrade(choice['entity'])
        if entities.cost(choice['entity']) < original:
            changes.append('降低随从组件的强度，保留外观与全部行为')
    if 'diy' in choice and cost(choice) > available:
        original = diy.cost(choice['diy'])
        diy.downgrade(choice['diy'])
        if diy.cost(choice['diy']) < original:
            changes.append('降低DIY效果强度，保留事件与动作链')
    if choice['light'] and cost(choice) > available:
        other_cost = cost(choice) - lighting.cost(choice['light'])
        adjusted, light_changes = lighting.fit_budget(choice['light'], available - other_cost)
        if adjusted is None:
            return None, changes
        choice['light'] = adjusted
        changes.extend(light_changes)
    if cost(choice) > available and any(item['stat'] == 'unlimited_air_jump' for item in choice['stats']):
        required = cost(choice)
        label = '无限空中跳跃' if required == STATS['unlimited_air_jump']['cost'] else '无限空中跳跃组合至少'
        return None, changes + [f'{label}需要 {required} 点异常值，当前可用 {available} 点']
    if cost(choice) > available or (not choice['light'] and not choice['stats'] and not choice['buffs'] and not choice.get('spawns') and not choice.get('challenge') and not choice.get('entity') and not choice.get('diy') and not choice.get('recipe')):
        return None, changes
    return choice, list(dict.fromkeys(changes))
