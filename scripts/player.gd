class_name Player
extends CharacterBody2D

## Joust-style movement: unlimited flapping, gravity, and heavy momentum.
## Speed builds slowly, barely bleeds off in the air, and carries into
## wall bounces and the dash.

signal flapped(flap_type: StringName)
signal dashed(dash_type: StringName)
signal landed(impact_speed: float)
signal health_changed(health: float, max_health: float)
signal died
signal respawned
signal dodged

const BLOOD_BURST_SCENE := preload("res://scenes/prefabs/blood_burst.tscn")

@export_group("Death")
## Time spent frozen and flashing before the burst.
@export var death_flash_time: float = 0.35
## Time spent gone before respawning.
@export var respawn_delay: float = 0.6
## Time after respawning when hazards can't kill you. The player blinks.
@export var respawn_invulnerability: float = 1.0
@export var death_color: Color = Color(1.0, 0.25, 0.25)

var is_dead: bool = false
var _invulnerable_timer: float = 0.0
var _base_modulate: Color
var _base_layer: int

@export_group("Horizontal")
@export var max_speed: float = 400.0
@export var ground_acceleration: float = 900.0
## Low air acceleration makes turning around in the air slow and committed.
@export var air_acceleration: float = 350.0
@export var ground_friction: float = 700.0
## Very low: speed carries through the air. Lower this for more momentum.
@export var air_friction: float = 25.0

@export_group("Flight")
@export var gravity: float = 700.0
## Upward speed added by each flap. Tap as fast as you like.
@export var flap_impulse: float = 260.0
@export var max_rise_speed: float = -380.0
@export var max_fall_speed: float = 500.0

@export_group("Bounce")
## Fraction of speed kept when you hit a wall (0 = stop, 1 = perfect bounce).
@export_range(0.0, 1.0) var wall_bounce: float = 0.6
@export_range(0.0, 1.0) var ceiling_bounce: float = 0.3

@export_group("Dash")
## Dash speed. A faster current speed in the same direction is kept.
@export var dash_speed: float = 650.0
## Gravity is off while dashing, so the dash travels straight.
@export var dash_duration: float = 0.15
@export var dash_cooldown: float = 0.8
## Max time between two taps of the same direction to count as a dash.
@export var double_tap_window: float = 0.25
## Seconds at the start of a dash when incoming hits miss. Keep it shorter than dash_duration.
@export var dash_invulnerability: float = 0.15
## Window between dash and enemy attack. Increases multiplier for next hit.
@export var counter_window: float = 10.0
@export var counter_damage_multiplier: float = 1.5

@export_group("Input")
@export var input_left: StringName = &"move_left"
@export var input_right: StringName = &"move_right"
@export var input_flap: StringName = &"jump"

@export_group("Combat")
@export var max_health: float = 100.0
## Knockback velocity added away from the damage source, scaled by damage taken.
@export var damage_knockback: float = 25.0

@export_group("Screen wrap")
@export var wrap_horizontal: bool = true
@export var wrap_vertical: bool = false
## How far past the edge the player must be before wrapping, in pixels.
@export var wrap_margin: float = 8.0
## Leave empty to wrap at the camera view. Set a Rect2 (in world pixels) to wrap
## at fixed arena bounds instead, for example (0, 0, 480, 288).
@export var custom_wrap_bounds: Rect2 = Rect2()

@export var death_tile_layer: TileMapLayer

var facing: float = 1.0
var is_dashing: bool = false
var dash_direction: float = 1.0
var respawn_position: Vector2

var _dash_timer: float = 0.0
var _dash_cooldown_timer: float = 0.0
var _health: float = 0.0

var _last_tap_dir: float = 0.0
var _tap_timer: float = 0.0
var _counter_timer: float = 0.0
var _dash_iframes: float = 0.0

func _ready() -> void:
	respawn_position = global_position
	_health = max_health
	health_changed.emit(_health, max_health)
	for action in [input_left, input_right, input_flap]:
		if not InputMap.has_action(action):
			push_warning("%s: input action '%s' doesn't exist in the Input Map" % [name, action])
	_base_modulate = modulate
	_base_layer = collision_layer

func _physics_process(delta: float) -> void:
	if is_dead:
		return
	if _invulnerable_timer > 0.0:
		_update_invulnerability(delta)
	var direction: float = Input.get_axis(input_left, input_right)
	var was_grounded: bool = is_on_floor()
	if direction != 0.0:
		facing = direction

	# Dash timers and start.
	_dash_cooldown_timer = maxf(_dash_cooldown_timer - delta, 0.0)
	_dash_iframes = maxf(_dash_iframes - delta, 0.0)
	_counter_timer = maxf(_counter_timer - delta, 0.0)
	if is_dashing:
		_dash_timer -= delta
		if _dash_timer <= 0.0:
			is_dashing = false
			
	_tap_timer = maxf(_tap_timer - delta, 0.0)
	var tap_dir: float = _read_double_tap()
	if tap_dir != 0.0 and _dash_cooldown_timer == 0.0 and not is_dashing:
		_start_dash(tap_dir)
	
	_move_horizontal(direction, was_grounded, delta)

	# Gravity (off during a dash) and flap.
	if not is_dashing:
		velocity.y += gravity * delta
	if Input.is_action_just_pressed(input_flap):
		velocity.y -= flap_impulse
		flapped.emit(&"neutral")
	velocity.y = clampf(velocity.y, max_rise_speed, max_fall_speed)

	var before: Vector2 = velocity
	move_and_slide()

	# Keep momentum when hitting walls and ceilings instead of stopping dead.
	if is_on_wall() and absf(before.x) > 40.0 and before.x * get_wall_normal().x < 0.0:
		velocity.x = signf(get_wall_normal().x) * absf(before.x) * wall_bounce
	if is_on_ceiling() and before.y < 0.0:
		velocity.y = -before.y * ceiling_bounce
	if is_on_floor() and not was_grounded:
		landed.emit(before.y)

	_check_death_tiles()
	_wrap_around_screen()


## Accelerates toward the held direction up to max_speed, but never clips speed
## that is already higher (dash, wall bounce). Speed bleeds off through friction.
func _move_horizontal(direction: float, grounded: bool, delta: float) -> void:
	var accel: float = ground_acceleration if grounded else air_acceleration
	var friction: float = ground_friction if grounded else air_friction

	if direction != 0.0 and (signf(velocity.x) != direction or absf(velocity.x) < max_speed):
		velocity.x = move_toward(velocity.x, direction * max_speed, accel * delta)
	if direction == 0.0 or absf(velocity.x) > max_speed:
		velocity.x = move_toward(velocity.x, 0.0, friction * delta)


func _start_dash(direction: float) -> void:
	dash_direction = direction if direction != 0.0 else facing
	is_dashing = true
	_dash_timer = dash_duration
	_dash_cooldown_timer = dash_cooldown
	velocity.x = dash_direction * maxf(dash_speed, absf(velocity.x) if signf(velocity.x) == dash_direction else 0.0)
	velocity.y = 0.0
	dashed.emit(&"horizontal")
	_dash_iframes = dash_invulnerability


## Reduces health and knocks the player away from the damage source.
## Respawns (and refills health) when health reaches zero.
func take_damage(damage: float, source_position: Vector2) -> void:
	if is_dead or _invulnerable_timer > 0.0:
		return
	if damage <= 0.0:
		return
	if _dash_iframes > 0.0:
		_counter_timer = counter_window
		dodged.emit()
		return
	_health = maxf(_health - damage, 0.0)
	DamageNumber.spawn(damage, global_position + Vector2(0.0, -24.0))
	_spawn_blood(damage, source_position)
	health_changed.emit(_health, max_health)
	var away := signf(global_position.x - source_position.x)
	velocity.x += away * minf(damage * damage_knockback, 400.0)
	velocity.y = minf(velocity.y, -120.0)
	if _health <= 0.0:
		die()


func _check_death_tiles() -> void:
	if is_dead or _invulnerable_timer > 0.0:
		return
	for i in get_slide_collision_count():
		var collider := get_slide_collision(i).get_collider() as Node
		if collider != null and (collider == death_tile_layer or collider.is_in_group("death")):
			die()
			return

func die() -> void:
	if is_dead:
		return
	is_dead = true
	is_dashing = false
	_dash_iframes = 0.0
	_counter_timer = 0.0
	velocity = Vector2.ZERO
	collision_layer = 0   # opponents' spears pass through you while you're dead
	died.emit()

	# Freeze in place and flash.
	var step: float = death_flash_time / 8.0
	var tween := create_tween()
	for i in 4:
		tween.tween_property(self, "modulate", death_color, step)
		tween.tween_property(self, "modulate", _base_modulate, step)
	await tween.finished
	if not is_inside_tree():
		return

	# Burst and vanish.
	_spawn_burst()
	visible = false
	await get_tree().create_timer(respawn_delay).timeout
	if not is_inside_tree():
		return

	# Respawn with full health.
	global_position = respawn_position
	velocity = Vector2.ZERO
	_dash_cooldown_timer = 0.0
	_health = max_health
	health_changed.emit(_health, max_health)
	collision_layer = _base_layer
	visible = true
	is_dead = false
	_invulnerable_timer = respawn_invulnerability
	respawned.emit()


## True while the player can't be hurt (post-respawn invulnerability).
func is_invulnerable() -> bool:
	return _invulnerable_timer > 0.0

func _update_invulnerability(delta: float) -> void:
	_invulnerable_timer = maxf(_invulnerable_timer - delta, 0.0)
	var blinking: bool = _invulnerable_timer > 0.0 and int(_invulnerable_timer * 16.0) % 2 == 0
	modulate.a = 0.35 if blinking else _base_modulate.a


## Sprays blood away from the hit's source. Used for stabs and thrown spears.
func _spawn_blood(damage: float, source_position: Vector2) -> void:
	var blood: BloodBurst = BLOOD_BURST_SCENE.instantiate()
	get_parent().add_child(blood)
	var away: Vector2 = (global_position - source_position).normalized()
	if away == Vector2.ZERO:
		away = Vector2.UP
	blood.global_position = global_position - away * 6.0
	blood.play(away, damage)


func _spawn_burst() -> void:
	var burst := CPUParticles2D.new()
	get_parent().add_child(burst)
	burst.global_position = global_position
	burst.one_shot = true
	burst.explosiveness = 1.0
	burst.amount = 24
	burst.lifetime = 0.6
	burst.direction = Vector2.UP
	burst.spread = 180.0
	burst.gravity = Vector2.ZERO
	burst.initial_velocity_min = 80.0
	burst.initial_velocity_max = 200.0
	burst.scale_amount_min = 2.0
	burst.scale_amount_max = 4.0
	burst.color = death_color
	burst.emitting = true
	get_tree().create_timer(burst.lifetime + 0.2).timeout.connect(burst.queue_free)


func _wrap_around_screen() -> void:
	var view: Rect2 = custom_wrap_bounds
	if view.size == Vector2.ZERO:
		var viewport: Viewport = get_viewport()
		view = viewport.get_canvas_transform().affine_inverse() * viewport.get_visible_rect()

	if wrap_horizontal:
		if global_position.x < view.position.x - wrap_margin:
			global_position.x = view.end.x + wrap_margin
		elif global_position.x > view.end.x + wrap_margin:
			global_position.x = view.position.x - wrap_margin
	if wrap_vertical:
		if global_position.y < view.position.y - wrap_margin:
			global_position.y = view.end.y + wrap_margin
		elif global_position.y > view.end.y + wrap_margin:
			global_position.y = view.position.y - wrap_margin
			
## Returns -1 or 1 on the second tap of the same direction inside the window,
## otherwise 0. Holding a direction doesn't count: each tap is a new press.
func _read_double_tap() -> float:
	var tapped: float = 0.0
	if Input.is_action_just_pressed(input_left):
		tapped = -1.0
	elif Input.is_action_just_pressed(input_right):
		tapped = 1.0
	if tapped == 0.0:
		return 0.0
	if tapped == _last_tap_dir and _tap_timer > 0.0:
		_last_tap_dir = 0.0
		_tap_timer = 0.0
		return tapped
	_last_tap_dir = tapped
	_tap_timer = double_tap_window
	return 0.0

func take_counter_bonus() -> float:
	if _counter_timer > 0.0:
		_counter_timer = 0.0
		return counter_damage_multiplier
	return 1.0
