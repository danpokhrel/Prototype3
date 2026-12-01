class_name BloodBurst
extends CPUParticles2D

## One-shot blood spray shown when a player is stabbed or hit by a thrown
## spear. Instance blood_burst.tscn, add it to the tree, then call play();
## it frees itself once the particles finish. Bigger hits spray more blood.

## Damage that produces the scene's base amount and speed.
@export var reference_damage: float = 25.0
## Upper limit on particles, so huge hits stay cheap.
@export var max_particles: int = 70


## Sprays blood toward spray_direction. Particle count and speed scale with
## damage.
func play(spray_direction: Vector2, damage: float) -> void:
	var strength: float = clampf(damage / reference_damage, 0.4, 2.5)
	amount = clampi(roundi(amount * strength), 6, max_particles)
	initial_velocity_min *= sqrt(strength)
	initial_velocity_max *= sqrt(strength)
	direction = spray_direction
	emitting = true
	get_tree().create_timer(lifetime + 0.3).timeout.connect(queue_free)
