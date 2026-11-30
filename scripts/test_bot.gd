extends Node

## Scripted two-player test harness. Drives BOTH players through their real
## InputMap actions (p1_*/p2_*), exercises movement, mutual combat, damage
## scaling, thrown spears, screen wrap, knockback, and death/respawn, then
## prints a PASS/FAIL summary and quits with exit code 0 (all passed) or 1
## (failures). Run the TestMain scene (instances pro2.tscn + this bot).

const STAB_TIME_FRAMES := 30  # thrust_duration 0.24s @ 60fps
const COOLDOWN_FRAMES := 20
## Floor height observed where players rest in pro2.tscn.
const GROUND_Y := 22.43
## Damage falls as 50 / (1 + rel_speed / 90).
const DAMAGE_FALLOFF := 90.0

var _p1: CharacterBody2D
var _p2: CharacterBody2D
var _p1_health: float = 0.0
var _p2_health: float = 0.0
var _p1_min_health: float = INF
var _p2_min_health: float = INF
var _spear_a: Node
var _spear_b: Node
var _passes: int = 0
var _failures: int = 0


func _ready() -> void:
	# Let the scene settle one frame so players exist.
	await get_tree().physics_frame
	_p1 = get_parent().get_node("Game/Player") as CharacterBody2D
	_p2 = get_parent().get_node("Game/Player2") as CharacterBody2D
	if _p1 == null or _p2 == null:
		push_error("TestBot: could not find Player/Player2 under scene root")
		get_tree().quit(1)
		return
	_p1.health_changed.connect(func(health: float, _max: float) -> void:
		_p1_health = health
		_p1_min_health = minf(_p1_min_health, health)
	)
	_p2.health_changed.connect(func(health: float, _max: float) -> void:
		_p2_health = health
		_p2_min_health = minf(_p2_min_health, health)
	)
	_p1_health = _p1.max_health
	_p2_health = _p2.max_health
	_run_tests()


func _run_tests() -> void:
	await _settle(10)
	await _test_move_both_directions()
	await _test_no_pass_through()
	await _test_flap_both()
	await _test_dash_both()
	await _test_mutual_stab_stationary()
	await _test_chase_stab()
	await _test_head_on_stab()
	await _test_damage_number()
	await _test_throw_duel()
	await _test_simultaneous_throws()
	await _test_spear_wrap()
	await _test_player_wrap()
	await _test_knockback_both()
	await _test_death_respawn_both()
	_release_all()
	_report()


# --- Tests ---------------------------------------------------------------


## P1 runs right while P2 runs left at the same time.
func _test_move_both_directions() -> void:
	await _place_both(120.0, 320.0)
	var x1 := _p1.global_position.x
	var x2 := _p2.global_position.x
	Input.action_press(&"p1_right")
	Input.action_press(&"p2_left")
	await _settle(25)
	var dx1 := _p1.global_position.x - x1
	var dx2 := _p2.global_position.x - x2
	var vx1 := _p1.velocity.x
	var vx2 := _p2.velocity.x
	_release_all()
	_check("both players move in their held directions",
		dx1 > 25.0 and dx2 < -25.0 and vx1 > 100.0 and vx2 < -100.0,
		"p1 dx=%.1f vx=%.1f | p2 dx=%.1f vx=%.1f" % [dx1, vx1, dx2, vx2])
	await _settle(COOLDOWN_FRAMES)


## While approaching, the two bodies must collide instead of overlapping.
func _test_no_pass_through() -> void:
	await _place_both(140.0, 260.0)
	Input.action_press(&"p1_right")
	Input.action_press(&"p2_left")
	await _settle(30)
	_release_all()
	var gap: float = absf(_p2.global_position.x - _p1.global_position.x)
	_check("player bodies collide (no pass-through)", gap > 15.0 and gap < 60.0,
		"gap=%.1f" % gap)


func _test_flap_both() -> void:
	await _place_both(120.0, 320.0)
	Input.action_press(&"p1_jump")
	Input.action_press(&"p2_jump")
	await _settle(2)
	_release_all()
	_check("both players flap upward",
		_p1.velocity.y < -100.0 and _p2.velocity.y < -100.0,
		"p1 vy=%.1f p2 vy=%.1f" % [_p1.velocity.y, _p2.velocity.y])
	await _settle(STAB_TIME_FRAMES)


func _test_dash_both() -> void:
	await _place_both(100.0, 340.0)
	Input.action_press(&"p1_right")
	Input.action_press(&"p2_left")
	Input.action_press(&"p1_dash")
	Input.action_press(&"p2_dash")
	await _settle(3)
	_release_all()
	_check("both players dash at high speed",
		_p1.is_dashing and _p2.is_dashing
		and _p1.velocity.x > 800.0 and _p2.velocity.x < -800.0,
		"p1 dashing=%s vx=%.1f | p2 dashing=%s vx=%.1f" % [
			_p1.is_dashing, _p1.velocity.x, _p2.is_dashing, _p2.velocity.x])
	await _settle(50)  # let the dashes (0.5s) finish


## Both stab from a standstill: relative speed 0 -> max damage both ways.
func _test_mutual_stab_stationary() -> void:
	await _place_both(230.0, 300.0)
	_reset_health_mins()
	var before1 := _p1_health
	var before2 := _p2_health
	# Face each other explicitly: facings persist from earlier movement
	# (including bounce reversals) and would otherwise point outward.
	await _face(_p1, &"p1_right")
	await _face(_p2, &"p2_left")
	Input.action_press(&"p1_attack")
	Input.action_press(&"p2_attack")
	await _settle(2)
	_release_all()
	var hit1 := await _wait_until(func() -> bool:
		return _p1_health != before1, 90)
	var hit2 := await _wait_until(func() -> bool:
		return _p2_health != before2, 90)
	var dmg1 := before1 - _p1_min_health
	var dmg2 := before2 - _p2_min_health
	_check("mutual stationary stabs deal max damage (~50) both ways",
		hit1 and hit2 and absf(dmg1 - 50.0) <= 3.0 and absf(dmg2 - 50.0) <= 3.0,
		"p1 took %.1f, p2 took %.1f" % [dmg1, dmg2])
	await _settle(STAB_TIME_FRAMES + COOLDOWN_FRAMES)


## P2 flees at full speed, P1 matches its speed and stabs from behind:
## matched velocities -> near-zero relative speed -> near-max damage.
func _test_chase_stab() -> void:
	await _place_both(100.0, 140.0)
	_reset_health_mins()
	var before1 := _p1_health
	var before2 := _p2_health
	Input.action_press(&"p1_right")
	Input.action_press(&"p2_right")
	await _settle(40)  # both reach max speed, 40px gap is kept
	Input.action_press(&"p1_attack")
	await _settle(2)
	Input.action_release(&"p1_attack")
	var hurt := await _wait_until(func() -> bool:
		return _p2_min_health < before2 - 40.0, 120)
	Input.action_release(&"p1_right")
	Input.action_release(&"p2_right")
	_check("matched-speed chase stab deals near-max damage (>=40)",
		hurt, "p2 took %.1f" % (before2 - _p2_min_health))
	_check("chase attacker takes no damage",
		is_equal_approx(_p1_health, before1),
		"p1 health=%.1f (expected %.1f)" % [_p1_health, before1])
	await _settle(STAB_TIME_FRAMES + COOLDOWN_FRAMES)


## Both charge head-on and stab at the moment of contact. Velocities are
## Both charge head-on and stab mid-flight. Velocities are set directly
## with an upward component so they stay airborne (no ground friction)
## and the relative speed at impact is a known ~800 px/s -> ~5 damage.
func _test_head_on_stab() -> void:
	await _place_both(140.0, 240.0)
	_reset_health_mins()
	await _face(_p1, &"p1_right")
	await _face(_p2, &"p2_left")
	var before1 := _p1_health
	var before2 := _p2_health
	_p1.velocity = Vector2(400.0, -150.0)
	_p2.velocity = Vector2(-400.0, -150.0)
	Input.action_press(&"p1_attack")
	Input.action_press(&"p2_attack")
	await _settle(2)
	_release_all()
	var hit1 := await _wait_until(func() -> bool:
		return _p1_health != before1, 120)
	var hit2 := await _wait_until(func() -> bool:
		return _p2_health != before2, 120)
	var dmg1 := before1 - _p1_min_health
	var dmg2 := before2 - _p2_min_health
	_check("head-on stabs at max closing speed deal ~5 damage both ways",
		hit1 and hit2 and dmg1 >= 3.5 and dmg1 <= 7.0
		and dmg2 >= 3.5 and dmg2 <= 7.0,
		"p1 took %.1f, p2 took %.1f" % [dmg1, dmg2])
	await _settle(STAB_TIME_FRAMES + COOLDOWN_FRAMES)


func _test_damage_number() -> void:
	# The popup only lives ~0.7s, so stab and poll in the same window.
	await _place_both(230.0, 300.0)
	await _face(_p1, &"p1_right")
	var before := _p2_health
	Input.action_press(&"p1_attack")
	await _settle(2)
	Input.action_release(&"p1_attack")
	var damaged := await _wait_until(func() -> bool:
		return _p2_health != before, 90)
	var found := await _wait_until(_find_damage_label, 30)
	_check("damage number popup appears", damaged and found,
		"damaged=%s text=%s" % [damaged, _last_label_text])
	await _settle(STAB_TIME_FRAMES + COOLDOWN_FRAMES)


## P1 throws at P2 (verifying thrower immunity on the way), then P2 throws
## back. Also checks the spear's gravity is small and it despawns on hit.
func _test_throw_duel() -> void:
	await _place_both(130.0, 300.0)
	_reset_health_mins()
	Input.action_press(&"p1_right")
	await _settle(2)
	Input.action_release(&"p1_right")
	var before2 := _p2_health
	Input.action_press(&"p1_throw")
	await _settle(2)
	Input.action_release(&"p1_throw")
	var spear := _thrown_spear_from(_p1)
	_check("throw spawns a spear projectile", spear != null, "")
	if spear == null:
		return
	# Spear gravity must be small: barely any downward drift in 20 frames.
	var vy0: float = spear.velocity.y
	await _settle(20)
	var vy1: float = spear.velocity.y if is_instance_valid(spear) else 0.0
	_check("thrown spear gravity is small", vy0 < 5.0 and vy1 < 40.0,
		"vy %.2f -> %.2f" % [vy0, vy1])
	# Thrower immunity: teleport the thrower into the spear's path; the
	# spear must pass through without hurting them.
	var before1 := _p1_health
	_p1.velocity = Vector2.ZERO
	_p1.global_position = Vector2(250.0, GROUND_Y)
	var passed := await _wait_until(func() -> bool:
		return not is_instance_valid(_spear_a) or _spear_a.global_position.x > 270.0, 90)
	_check("spear passes through its thrower harmlessly",
		passed and is_equal_approx(_p1_health, before1),
		"passed=%s p1 health=%.1f" % [passed, _p1_health])
	var hit2 := await _wait_until(func() -> bool:
		return _p2_health != before2, 120)
	_check("thrown spear damages the target",
		hit2 and absf((before2 - _p2_min_health) - 6.5) <= 2.5,
		"p2 took %.1f" % (before2 - _p2_min_health))
	var gone := await _wait_until(func() -> bool:
		return not is_instance_valid(_spear_a), 60)
	_check("thrown spear despawns after impact", gone, "")
	await _settle(COOLDOWN_FRAMES)

	# P2 throws back at the (closer) P1.
	await _place_both(130.0, 300.0)
	Input.action_press(&"p2_left")
	await _settle(2)
	Input.action_release(&"p2_left")
	var before1b := _p1_health
	Input.action_press(&"p2_throw")
	await _settle(2)
	Input.action_release(&"p2_throw")
	var hit1 := await _wait_until(func() -> bool:
		return _p1_health != before1b, 120)
	_check("return throw from P2 damages P1",
		hit1 and (before1b - _p1_min_health) > 0.0,
		"p1 took %.1f" % (before1b - _p1_min_health))
	await _settle(COOLDOWN_FRAMES)


## Both throw at once: the two spears must pass through each other in the
## air and each must damage the opposing player.
func _test_simultaneous_throws() -> void:
	await _place_both(130.0, 300.0)
	Input.action_press(&"p1_right")
	Input.action_press(&"p2_left")
	await _settle(2)
	_release_all()
	var before1 := _p1_health
	var before2 := _p2_health
	Input.action_press(&"p1_throw")
	Input.action_press(&"p2_throw")
	await _settle(2)
	_release_all()
	var spear1 := _thrown_spear_from(_p1)
	var spear2 := _thrown_spear_from(_p2)
	_spear_a = spear1
	_spear_b = spear2
	_check("both players throw spears", spear1 != null and spear2 != null, "")
	var crossed := await _wait_until(func() -> bool:
		return is_instance_valid(_spear_a) and is_instance_valid(_spear_b) \
			and _spear_a.global_position.x > _spear_b.global_position.x, 60)
	_check("spears pass through each other mid-air", crossed, "")
	var hit1 := await _wait_until(func() -> bool:
		return _p1_health != before1, 120)
	var hit2 := await _wait_until(func() -> bool:
		return _p2_health != before2, 120)
	_check("mutual throws damage both players", hit1 and hit2,
		"p1 took %.1f, p2 took %.1f" % [before1 - _p1_min_health,
		before2 - _p2_min_health])


## Simulates the natural case: drifting past the RIGHT view edge while
## moving right must reappear at the left edge.
func _test_spear_wrap() -> void:
	await _place_both(300.0, 340.0)
	Input.action_press(&"p1_throw")
	await _settle(2)
	Input.action_release(&"p1_throw")
	await _settle(2)
	var spear := _thrown_spear_from(_p1)
	if spear == null:
		_check("spear wrap: spear exists", false, "no spear thrown")
		return
	var view := _view_rect(spear)
	spear.velocity = Vector2(200.0, 0.0)
	spear.global_position = Vector2(view.end.x + 20.0, GROUND_Y)
	await _settle(4)
	var expected := view.position.x - 8.0
	_check("spear wraps around the screen edge",
		absf(spear.global_position.x - expected) < 15.0,
		"x=%.1f expected~%.1f" % [spear.global_position.x, expected])


## The player must wrap the same way the spear does.
func _test_player_wrap() -> void:
	var view := _view_rect(_p2)
	_p2.velocity = Vector2(300.0, 0.0)
	_p2.global_position = Vector2(view.end.x + 20.0, GROUND_Y)
	await _settle(4)
	var expected := view.position.x - 8.0
	_p2.velocity = Vector2.ZERO
	_check("player wraps around the screen edge",
		absf(_p2.global_position.x - expected) < 15.0,
		"x=%.1f expected~%.1f" % [_p2.global_position.x, expected])


func _test_knockback_both() -> void:
	await _place_both(150.0, 300.0)
	# Hit each player from their left: both must be pushed right.
	var v1 := _p1.velocity
	_p1.take_damage(10.0, _p1.global_position + Vector2(-100.0, 0.0))
	var v2 := _p2.velocity
	_p2.take_damage(10.0, _p2.global_position + Vector2(-100.0, 0.0))
	await _settle(2)
	_check("knockback pushes both players away from the source",
		_p1.velocity.x - v1.x > 50.0 and _p2.velocity.x - v2.x > 50.0,
		"p1 dvx=%.1f p2 dvx=%.1f" % [
			_p1.velocity.x - v1.x, _p2.velocity.x - v2.x])


func _test_death_respawn_both() -> void:
	_p1.take_damage(9999.0, _p1.global_position)
	_p2.take_damage(9999.0, _p2.global_position)
	# Death is asynchronous: flash (~0.35s), vanish, respawn delay (~0.6s).
	# Health and position only settle once the respawn finishes.
	var ok1 := await _wait_until(func() -> bool:
		return is_equal_approx(_p1_health, _p1.max_health) \
			and _p1.global_position.distance_to(_p1.respawn_position) < 2.0, 90)
	var ok2 := await _wait_until(func() -> bool:
		return is_equal_approx(_p2_health, _p2.max_health) \
			and _p2.global_position.distance_to(_p2.respawn_position) < 2.0, 90)
	_check("death resets health and respawns both players", ok1 and ok2,
		"p1 ok=%s p2 ok=%s" % [ok1, ok2])


# --- Helpers -------------------------------------------------------------


func _check(test_name: String, ok: bool, detail: String) -> void:
	if ok:
		_passes += 1
		print("[PASS] ", test_name)
	else:
		_failures += 1
		print("[FAIL] ", test_name, ("  (" + detail + ")") if detail != "" else "")


## Waits n physics frames.
func _settle(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame


## Returns true if the condition became true within the frame budget.
func _wait_until(condition: Callable, timeout_frames: int) -> bool:
	for i in timeout_frames:
		if condition.call():
			return true
		await get_tree().physics_frame
	return condition.call()


func _release_all() -> void:
	for action in [
		&"p1_left", &"p1_right", &"p1_jump", &"p1_dash", &"p1_attack", &"p1_throw",
		&"p2_left", &"p2_right", &"p2_jump", &"p2_dash", &"p2_attack", &"p2_throw",
	]:
		Input.action_release(action)


## Places both players at fixed x positions on the floor, inside the camera
## view (teleporting outside it would trigger their screen wrap).
func _place_both(p1_x: float, p2_x: float) -> void:
	_release_all()
	# A player killed in an earlier test respawns asynchronously and is
	# invulnerable afterwards; wait that out so damage tests measure real hits.
	await _wait_alive()
	_p1.velocity = Vector2.ZERO
	_p2.velocity = Vector2.ZERO
	_p1.global_position = Vector2(p1_x, GROUND_Y)
	_p2.global_position = Vector2(p2_x, GROUND_Y)
	await _settle(8)


func _wait_alive() -> void:
	await _wait_until(func() -> bool:
		return not _p1.is_dead and not _p2.is_dead \
			and not _p1.is_invulnerable() and not _p2.is_invulnerable(), 180)


func _reset_health_mins() -> void:
	_p1_min_health = _p1_health
	_p2_min_health = _p2_health


## Nudges a player's spear facing by briefly holding a direction (the
## spear picks its facing up from the input axis while idle).
func _face(player: CharacterBody2D, direction_action: StringName) -> void:
	Input.action_press(direction_action)
	await _settle(2)
	Input.action_release(direction_action)
	await _settle(1)


func _view_rect(node: Node2D) -> Rect2:
	var viewport := node.get_viewport()
	return viewport.get_canvas_transform().affine_inverse() * viewport.get_visible_rect()


## Finds the thrown spear owned by the given player (both players share
## the same parent node, so ownership must be checked explicitly).
func _thrown_spear_from(owner: Node2D) -> Node:
	for child in owner.get_parent().get_children():
		if child is ThrownSpear and child.thrower == owner:
			return child
	return null


var _last_label_text := ""


func _find_damage_label() -> bool:
	var root := get_tree().current_scene
	if root == null:
		return false
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Label:
			var text := (node as Label).text
			if text.is_valid_int():
				_last_label_text = text
				return true
		for child in node.get_children():
			stack.append(child)
	return false


func _report() -> void:
	print("")
	print("=== TestBot summary: %d passed, %d failed ===" % [_passes, _failures])
	get_tree().quit(1 if _failures > 0 else 0)
