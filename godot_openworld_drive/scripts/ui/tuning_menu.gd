class_name TuningMenu
extends CanvasLayer
## F2 chassis tuning panel. Sliders write live into the car's per-wheel
## WheelConfig resources; Reset restores the values the car was built with.

const PANEL_WIDTH := 460.0

var vehicle: VehicleBody
var _defaults: Dictionary = {}
var _sliders: Dictionary = {}
var _value_labels: Dictionary = {}
var _formats: Dictionary = {}
var _syncing := false

func setup(car: VehicleBody) -> void:
	vehicle = car
	layer = 5
	_build_panel()
	_defaults = _vehicle_values()
	_sync_sliders()
	visible = false

func toggle() -> void:
	visible = not visible
	if visible:
		_sync_sliders()

# -------------------------------------------------------------------- values

func _vehicle_values() -> Dictionary:
	var values := {
		"spring_front": 0.0,
		"spring_rear": 0.0,
		"arb_front": 0.0,
		"arb_rear": 0.0,
		"damper": 0.0,
		"stability": vehicle.stability_assist,
		"steer_windup_gain": vehicle.steer_windup_gain,
		"steer_return_gain": vehicle.steer_return_gain,
		"steer_rate_up": vehicle.steer_rate_up,
		"steer_rate_down": vehicle.steer_rate_down,
		"tyre_relaxation": vehicle.tyre_relaxation_length,
	}
	for w in vehicle.wheels:
		if w.config.is_front:
			values["spring_front"] = w.config.spring_rate
			values["arb_front"] = w.config.anti_roll
		else:
			values["spring_rear"] = w.config.spring_rate
			values["arb_rear"] = w.config.anti_roll
		values["damper"] = w.config.damper_rate
	return values

func _apply(key: String, value: float) -> void:
	match key:
		"spring_front", "spring_rear", "arb_front", "arb_rear":
			var front := key.ends_with("front")
			var prop := "spring_rate" if key.begins_with("spring") else "anti_roll"
			for w in vehicle.wheels:
				if w.config.is_front == front:
					w.config.set(prop, value)
		"damper":
			for w in vehicle.wheels:
				w.config.damper_rate = value
		"stability":
			vehicle.stability_assist = value
		"steer_windup_gain":
			vehicle.steer_windup_gain = value
		"steer_return_gain":
			vehicle.steer_return_gain = value
		"steer_rate_up":
			vehicle.steer_rate_up = value
		"steer_rate_down":
			vehicle.steer_rate_down = value
		"tyre_relaxation":
			vehicle.tyre_relaxation_length = value

# ------------------------------------------------------------------ ui state

func _set_slider(key: String, value: float) -> void:
	var slider: HSlider = _sliders[key]
	slider.value = value
	_value_labels[key].text = _formats[key] % value

func _sync_sliders() -> void:
	if vehicle == null:
		return
	_syncing = true
	var values := _vehicle_values()
	for key in _sliders:
		_set_slider(key, values[key])
	_syncing = false

func _on_slider(value: float, key: String, value_label: Label, fmt: String) -> void:
	value_label.text = fmt % value
	if _syncing or vehicle == null:
		return
	_apply(key, value)

func _reset() -> void:
	_syncing = true
	for key in _defaults:
		_set_slider(key, _defaults[key])
	_syncing = false
	for key in _defaults:
		_apply(key, _defaults[key])

# -------------------------------------------------------------------- layout

func _build_panel() -> void:
	var panel := PanelContainer.new()
	panel.name = "TuningPanel"
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.04, 0.06, 0.72)
	style.border_color = Color(0.14, 0.16, 0.19, 0.95)
	style.set_border_width_all(1)
	style.set_content_margin_all(16.0)
	panel.add_theme_stylebox_override("panel", style)

	var vbox := VBoxContainer.new()
	vbox.custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	vbox.add_theme_constant_override("separation", 8)

	var title := Label.new()
	title.text = "CHASSIS TUNING"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color(0.96, 0.50, 0.16))
	vbox.add_child(title)

	var sub := Label.new()
	sub.text = "Changes apply live · F2 closes"
	sub.add_theme_color_override("font_color", Color(0.62, 0.66, 0.72))
	vbox.add_child(sub)
	vbox.add_child(HSeparator.new())

	_add_row(vbox, "Front spring rate", "spring_front", 30000.0, 80000.0, 500.0, "%.0f N/m")
	_add_row(vbox, "Rear spring rate", "spring_rear", 30000.0, 80000.0, 500.0, "%.0f N/m")
	_add_row(vbox, "Front anti-roll bar", "arb_front", 4000.0, 40000.0, 250.0, "%.0f N/m")
	_add_row(vbox, "Rear anti-roll bar", "arb_rear", 4000.0, 40000.0, 250.0, "%.0f N/m")
	_add_row(vbox, "Damper rate (all corners)", "damper", 1500.0, 12000.0, 100.0, "%.0f N·s/m")
	_add_row(vbox, "Stability assist", "stability", 0.0, 1.0, 0.05, "%.2f")
	_add_row(vbox, "Tyre relaxation length", "tyre_relaxation", 0.10, 1.20, 0.05, "%.2f m")
	_add_row(vbox, "Steering wind-in gain", "steer_windup_gain", 1.5, 20.0, 0.5, "%.1f /s")
	_add_row(vbox, "Steering return gain", "steer_return_gain", 1.5, 20.0, 0.5, "%.1f /s")
	_add_row(vbox, "Steering wind-in cap", "steer_rate_up", 60.0, 280.0, 5.0, "%.0f °/s")
	_add_row(vbox, "Steering return cap", "steer_rate_down", 80.0, 360.0, 5.0, "%.0f °/s")

	var reset := Button.new()
	reset.text = "Reset to defaults"
	reset.pressed.connect(_reset)
	vbox.add_child(reset)

	panel.add_child(vbox)
	panel.position = Vector2(24.0, 24.0)
	add_child(panel)

func _add_row(vbox: VBoxContainer, title: String, key: String, lo: float, hi: float, step: float, fmt: String) -> void:
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 2)

	var head := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var value := Label.new()
	value.text = fmt % lo
	value.add_theme_color_override("font_color", Color(0.96, 0.50, 0.16))
	head.add_child(label)
	head.add_child(value)
	row.add_child(head)

	var slider := HSlider.new()
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size = Vector2(PANEL_WIDTH - 32.0, 0.0)
	slider.value_changed.connect(_on_slider.bind(key, value, fmt))
	row.add_child(slider)

	vbox.add_child(row)
	_sliders[key] = slider
	_value_labels[key] = value
	_formats[key] = fmt