class_name DamageNumber
extends RefCounted

## Floating damage number popup. Call DamageNumber.spawn(amount, position)
## to show a number at a world position; it pops in, drifts upward, fades
## out, then frees itself. Pure static utility — no scene needed.

## How far (px) the number drifts upward.
const RISE_DISTANCE := 42.0
## Seconds until the number fully fades and despawns.
const LIFETIME := 0.7
## Font size of the number.
const FONT_SIZE := 22


static func spawn(amount: float, world_position: Vector2) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.current_scene == null:
		return
	var label := Label.new()
	label.text = str(int(roundf(amount)))
	label.z_index = 100
	label.add_theme_font_size_override(&"font_size", FONT_SIZE)
	label.add_theme_color_override(&"font_color", Color(1.0, 0.35, 0.25))
	label.add_theme_color_override(&"font_outline_color", Color(0.1, 0.05, 0.05))
	label.add_theme_constant_override(&"outline_size", 6)
	tree.current_scene.add_child(label)
	# Center the label on the impact point after its size is known.
	label.position = world_position - label.size * 0.5
	label.pivot_offset = label.size * 0.5
	label.scale = Vector2(0.4, 0.4)

	var tween := label.create_tween()
	tween.tween_property(label, "scale", Vector2.ONE, 0.12) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(label, "position:y",
		label.position.y - RISE_DISTANCE, LIFETIME) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(label, "modulate:a", 0.0, LIFETIME * 0.55) \
		.set_delay(LIFETIME * 0.45)
	tween.tween_callback(label.queue_free)
