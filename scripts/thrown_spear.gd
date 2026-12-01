class_name ThrownSpear
extends Area2D

## A spear projectile thrown by a player. Flies in a straight line with
## light gravity, damages the first thing it touches (damage falls off
## as relative speed rises), then despawns.

signal despawned

## Throw speed added on top of half the thrower's horizontal velocity.
@export var throw_speed: float = 600.0
## Gravity applied while in flight. Set to 0 for a perfectly straight throw.
@export var flight_gravity: float = 20.0
## Seconds before the spear despawns on its own.
@export var lifetime: float = 3.0
## Damage dealt when the target's relative speed is zero.
@export var max_damage: float = 50.0
## Relative speed at which damage has fallen to one tenth of max_damage
## (tuned so a head-on clash at full speed deals ~5).
@export var speed_falloff: float = 90.0
## Physics layers the spear collides with: 1 = world props and players.
@export var collision_mask_override: int = 1

@export_group("Screen wrap")
@export var wrap_horizontal: bool = true
@export var wrap_vertical: bool = false
## How far past the edge the spear must be before wrapping, in pixels.
@export var wrap_margin: float = 8.0

## The player that threw the spear. Never damaged by its own spear.
var thrower: Node2D
## Full launch velocity. Set by the thrower before the spear enters the tree.
var velocity: Vector2 = Vector2.ZERO
## Damage multiplier from the throw charge. Set by the thrower.
var damage_scale: float = 1.0

var _elapsed: float = 0.0


func _ready() -> void:
	collision_layer = 0
	collision_mask = collision_mask_override
	body_entered.connect(_on_body_entered)
	area_entered.connect(_on_area_entered)
	# Start outside the thrower's body so it can't clip them on frame one.
	global_position += velocity.normalized() * 20.0


func _physics_process(delta: float) -> void:
	velocity.y += flight_gravity * delta
	global_position += velocity * delta
	rotation = velocity.angle()
	_wrap_around_screen()
	_elapsed += delta
	if _elapsed >= lifetime:
		_despawn()


## Matches the player's wrap behavior: teleport to the opposite edge when
## the spear leaves the visible view (or custom bounds, if ever set).
func _wrap_around_screen() -> void:
	var view := Rect2()
	var viewport := get_viewport()
	if viewport != null:
		view = viewport.get_canvas_transform().affine_inverse() * viewport.get_visible_rect()
	if view.size == Vector2.ZERO:
		return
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


func _on_body_entered(body: Node2D) -> void:
	_try_hit(body)


func _on_area_entered(area: Area2D) -> void:
	_try_hit(area)


## Damages a target with take_damage() based on relative impact speed, then
## despawns on anything it touches (including walls and the ground).
func _try_hit(target: Node2D) -> void:
	if thrower != null and (target == thrower or thrower.is_ancestor_of(target)):
		return
	var receiver: Node = target
	if not receiver.has_method("take_damage") and target.get_parent() != null and target.get_parent().has_method("take_damage"):
		receiver = target.get_parent()
	if not receiver.has_method("take_damage"):
		_despawn()
		return

	var target_velocity := Vector2.ZERO
	if receiver is CharacterBody2D:
		target_velocity = (receiver as CharacterBody2D).velocity
	elif receiver is RigidBody2D:
		target_velocity = (receiver as RigidBody2D).linear_velocity
	var relative_velocity: Vector2 = velocity - target_velocity
	var heading: Vector2 = velocity.normalized()
	var impact_speed: float = maxf(0.0, relative_velocity.dot(heading))
	# Defence scales with relative speed: the faster the target moves
	# relative to the spear, the less damage gets through. 50 at zero
	# relative speed, ~5 at max-speed head-on contact.
	var damage: float = max_damage / (1.0 + impact_speed / speed_falloff) * damage_scale
	receiver.call("take_damage", damage, global_position)
	_despawn()


func _despawn() -> void:
	despawned.emit()
	queue_free()
