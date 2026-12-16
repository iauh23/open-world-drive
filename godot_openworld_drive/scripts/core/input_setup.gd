extends Node
## Registers every gameplay action at runtime.
##
## Keeping the bindings in code means the project runs correctly no matter how
## project.godot was edited or which device is plugged in. Autoloads are created
## before the main scene, so all actions exist before any `_ready()` runs.

const KEY_ACTIONS := {
	"accelerate": [KEY_W, KEY_UP],
	"brake": [KEY_S, KEY_DOWN],
	"steer_left": [KEY_A, KEY_LEFT],
	"steer_right": [KEY_D, KEY_RIGHT],
	"handbrake": [KEY_SPACE],
	"shift_up": [KEY_E],
	"shift_down": [KEY_Q],
	"toggle_gearbox": [KEY_G],
	"reset_car": [KEY_R],
	"camera_mode": [KEY_C],
	"cycle_weather": [KEY_T],
	"toggle_hud": [KEY_F1],
	"toggle_debug": [KEY_F3],
	"pause_time": [KEY_P],
	"headlights": [KEY_L],
	"toggle_day_night": [KEY_N],
	"toggle_tuning": [KEY_F2],
}

const PAD_BUTTONS := {
	"handbrake": [JOY_BUTTON_B],
	"reset_car": [JOY_BUTTON_Y],
	"camera_mode": [JOY_BUTTON_BACK],
	"shift_up": [JOY_BUTTON_RIGHT_SHOULDER],
	"shift_down": [JOY_BUTTON_LEFT_SHOULDER],
	"cycle_weather": [JOY_BUTTON_DPAD_UP],
	"toggle_hud": [JOY_BUTTON_DPAD_DOWN],
}

# action -> [axis, axis_value]
const PAD_AXES := {
	"accelerate": [JOY_AXIS_TRIGGER_RIGHT, 1.0],
	"brake": [JOY_AXIS_TRIGGER_LEFT, 1.0],
	"steer_left": [JOY_AXIS_LEFT_X, -1.0],
	"steer_right": [JOY_AXIS_LEFT_X, 1.0],
}

func _enter_tree() -> void:
	for action in KEY_ACTIONS:
		_ensure_action(action)
		for key in KEY_ACTIONS[action]:
			# Two bindings per key: one by physical position (layout independent,
			# what a QWERTY player expects to press) and one by key label, so an
			# AZERTY or QWERTZ keyboard still drives with the letters it prints.
			var physical := InputEventKey.new()
			physical.physical_keycode = int(key)
			InputMap.action_add_event(action, physical)
			var labelled := InputEventKey.new()
			labelled.keycode = int(key)
			InputMap.action_add_event(action, labelled)

	for action in PAD_BUTTONS:
		_ensure_action(action)
		for button in PAD_BUTTONS[action]:
			var ev := InputEventJoypadButton.new()
			ev.button_index = int(button)
			InputMap.action_add_event(action, ev)

	for action in PAD_AXES:
		_ensure_action(action)
		var axis_data: Array = PAD_AXES[action]
		var motion := InputEventJoypadMotion.new()
		motion.axis = int(axis_data[0])
		motion.axis_value = float(axis_data[1])
		InputMap.action_add_event(action, motion)

func _ensure_action(action: String) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.18)
