class_name ControlsScreen
extends CanvasLayer

## Full-screen controls reference shown at the start of a match.
## Freezes the game in place until the player presses any key, then removes
## itself so play begins clean.

func _ready() -> void:
	get_tree().paused = true


func _input(event: InputEvent) -> void:
	var key_event := event as InputEventKey
	if key_event == null or not key_event.pressed or key_event.echo:
		return
	# Consume the key so it does not leak into the game as a game action.
	get_viewport().set_input_as_handled()
	# Unpause on the next frame so the dismissing press is not read as a
	# game action (for example, a flap) by the players.
	get_tree().create_timer(0.0, true).timeout.connect(_dismiss)


func _dismiss() -> void:
	get_tree().paused = false
	queue_free()
