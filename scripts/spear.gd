class_name MomentumSpear
extends Node2D

## Godot 4: attach as a child of the CharacterBody2D player.
## Per-player attack action = stab (thrust). Holding the throw action
## charges a throw; releasing it hurls a ThrownSpear whose speed and damage
## scale with how long it was held. Damage is inversely proportional to the
## relative speed between the attack and the target: landing a hit on a
## target moving with you hurts most; head-on clashes barely scratch.
const THROWN_SPEAR_SCENE := preload("res://scenes/thrown_spear.tscn")

@export var length: float = 68.0
@export var thickness: float = 10.0
@export var thrust_distance: float = 34.0
@export var thrust_duration: float = 0.24
@export var attack_cooldown: float = 0.12
## Damage dealt when the target's relative speed is zero.
@export var max_damage: float = 50.0
## Relative speed at which damage has fallen to one tenth of max_damage
## (tuned so a head-on clash at full speed deals ~5).
@export var speed_falloff: float = 90.0
## Physics layers the spear can hit: 1 = world props, 2 = hittables.
@export var collision_mask: int = 3

@export_group("Throw charge")
## Seconds of holding throw needed to reach full power.
@export var max_charge_time: float = 1.0
## Throw speed multiplier for a quick tap (no charge).
@export var min_throw_power: float = 0.45
## Throw speed multiplier at full charge.
@export var max_throw_power: float = 1.6
## Damage multiplier for a quick tap (no charge).
@export var min_throw_damage_scale: float = 0.6
## Damage multiplier at full charge.
@export var max_throw_damage_scale: float = 1.5
## How far (px) the spear pulls back while charging, at full charge.
@export var charge_pullback: float = 10.0
## Spear tint at full charge. It blends from white as the charge builds.
@export var charge_full_color: Color = Color(1.0, 0.4, 0.25)

@export_group("Input")
## Attack action (stab). Set to the owning player's action, e.g. p1_attack.
@export var input_attack: StringName = &"p1_attack"
## Throw action. Set to the owning player's action, e.g. p1_throw.
@export var input_throw: StringName = &"p1_throw"

var _player: CharacterBody2D
var _hit_area: Area2D
var _hit_shape: CollisionShape2D
var _mode: String = ""
var _elapsed: float = 0.0
var _duration: float = 0.0
var _cooldown: float = 0.0
var _facing: float = 1.0
var _already_hit: Dictionary = {}
var _sprite: Sprite2D
var _sprite_base: Vector2
var _charging: bool = false
var _charge_time: float = 0.0

func _ready() -> void:
	_player = get_parent() as CharacterBody2D
	if _player == null:
		push_error("MomentumSpear must be a child of CharacterBody2D")
		set_physics_process(false)
		return
	for action in [input_attack, input_throw]:
		if not InputMap.has_action(action):
			push_warning("MomentumSpear: input action '%s' doesn't exist in the Input Map" % action)
	_hit_area = Area2D.new()
	_hit_area.name = "HitArea"
	_hit_area.collision_layer = 0
	_hit_area.collision_mask = collision_mask
	_hit_area.monitoring = true
	_hit_area.monitorable = false
	add_child(_hit_area)
	_hit_shape = CollisionShape2D.new()
	var rectangle := RectangleShape2D.new()
	rectangle.size = Vector2(length, thickness)
	_hit_shape.shape = rectangle
	_hit_shape.position.x = length * 0.5
	_hit_area.add_child(_hit_shape)
	_hit_area.body_entered.connect(_on_body_entered)
	_hit_area.area_entered.connect(_on_area_entered)
	_hit_shape.disabled = true
	_sprite = get_node_or_null("Sprite2D") as Sprite2D
	if _sprite:
		_sprite_base = _sprite.position

func _physics_process(delta: float) -> void:
	_cooldown = maxf(0.0, _cooldown - delta)
	if _mode == "" and _cooldown <= 0.0 and not _charging:
		if Input.is_action_just_pressed(input_attack):
			_start_attack("stab")
		elif Input.is_action_just_pressed(input_throw):
			_start_charge()
	if _charging:
		_charge_time = minf(_charge_time + delta, max_charge_time)
		if not Input.is_action_pressed(input_throw):
			_release_throw()

	if _mode == "":
		var direction := Input.get_axis(
			_player.input_left,
			_player.input_right
		)
		if direction != 0.0:
			_facing = direction
		elif absf(_player.velocity.x) > 25.0:
			_facing = signf(_player.velocity.x)

		rotation = 0.0 if _facing > 0.0 else PI

		_hit_area.position = Vector2.ZERO
		_hit_shape.set_deferred("disabled", true)
	else:
		_elapsed += delta
		var progress: float = minf(_elapsed / _duration, 1.0)
		if _mode == "stab":
			#makes momentum the direction of stab (remove for player direction)
			#rotation = 0.0 if _facing > 0.0 else PI
			_hit_area.position.x = thrust_distance * sin(progress * PI)
		if progress >= 1.0:
			_finish_attack()

	_update_sprite()

func _start_attack(attack_type: String) -> void:
	_mode = attack_type
	_elapsed = 0.0
	_duration = thrust_duration
	_already_hit.clear()
	if absf(_player.velocity.x) > 25.0:
		_facing = signf(_player.velocity.x)
	_hit_shape.set_deferred("disabled", false)

func _finish_attack() -> void:
	_mode = ""
	_cooldown = attack_cooldown
	_hit_shape.set_deferred("disabled", true)

## Starts charging a throw. The throw fires when the action is released.
func _start_charge() -> void:
	_charging = true
	_charge_time = 0.0


## Returns charge progress from 0 (just pressed) to 1 (fully charged).
func get_charge_ratio() -> float:
	if not _charging or max_charge_time <= 0.0:
		return 0.0
	return clampf(_charge_time / max_charge_time, 0.0, 1.0)


## Spawns a ThrownSpear at the tip, aimed in the facing direction. Speed and
## damage scale with the charge. Inherits half the player's horizontal
## velocity so throwing while dashing or falling throws harder.
func _release_throw() -> void:
	var charge: float = get_charge_ratio()
	_charging = false
	_charge_time = 0.0
	_cooldown = attack_cooldown
	var power: float = lerpf(min_throw_power, max_throw_power, charge)
	var thrown_spear: ThrownSpear = THROWN_SPEAR_SCENE.instantiate()
	thrown_spear.thrower = _player
	thrown_spear.damage_scale = lerpf(min_throw_damage_scale, max_throw_damage_scale, charge)
	thrown_spear.velocity = Vector2(
		_facing * thrown_spear.throw_speed * power + _player.velocity.x * 0.5,
		_player.velocity.y * 0.25
	)
	thrown_spear.global_position = _tip_world_position()
	_player.get_parent().add_child(thrown_spear)

func _tip_world_position() -> Vector2:
	return _hit_area.to_global(Vector2(length, 0.0)) if _hit_area != null else global_position

func _on_body_entered(body: Node2D) -> void:
	_try_hit(body)

func _on_area_entered(area: Area2D) -> void:
	_try_hit(area)

func _try_hit(target: Node2D) -> void:
	if _mode == "" or target == _player or _player.is_ancestor_of(target):
		return
	var receiver: Node = target
	if not receiver.has_method("take_damage") and target.get_parent() != null and target.get_parent().has_method("take_damage"):
		receiver = target.get_parent()
	if not receiver.has_method("take_damage"):
		return
	var key: int = receiver.get_instance_id()
	if _already_hit.has(key):
		return

	var target_velocity := Vector2.ZERO
	if receiver is CharacterBody2D:
		target_velocity = (receiver as CharacterBody2D).velocity
	elif receiver is RigidBody2D:
		target_velocity = (receiver as RigidBody2D).linear_velocity
	var relative_velocity := _player.velocity - target_velocity
	var forward := Vector2.RIGHT.rotated(global_rotation)
	var impact_speed := maxf(0.0, relative_velocity.dot(forward))
	# Defence scales with relative speed: the faster the target moves
	# relative to the attack, the less damage gets through. 50 at zero
	# relative speed, ~5 at max-speed head-on contact. The player's
	# velocity is used, not the tip's — the thrust animation is not
	# momentum.
	_already_hit[key] = true
	var damage: float = max_damage / (1.0 + impact_speed / speed_falloff)
	if _player.has_method("take_counter_bonus"):
		damage *= _player.take_counter_bonus()
	receiver.call("take_damage", damage, global_position)

## Moves and tints the spear art to match the stab and the throw charge.
func _update_sprite() -> void:
	if _sprite == null:
		return
	# Follow the thrust, since the hit area slides forward during a stab.
	# Facing left rotates the node 180 degrees, which would put the art
	# upside down and mirror any vertical offset, so correct both.
	# While charging, pull the spear back and tint it toward the charge color;
	# at full charge it pulses so players can tell it's maxed out.
	var charge: float = get_charge_ratio()
	_sprite.position = Vector2(
		_sprite_base.x + _hit_area.position.x - charge * charge_pullback,
		_sprite_base.y * _facing
	)
	_sprite.flip_v = _facing < 0.0
	var tint: Color = Color.WHITE.lerp(charge_full_color, charge)
	if charge >= 1.0 and posmod(Time.get_ticks_msec(), 160) < 80:
		tint = Color.WHITE
	_sprite.modulate = tint
