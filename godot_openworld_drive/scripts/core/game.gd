extends Node
## Global runtime state shared by the world, the vehicle and the HUD.

enum Quality { LOW, MEDIUM, HIGH }

var quality: int = Quality.HIGH

# UI / debug switches toggled from main.gd.
var hud_visible := true
var debug_visible := false
var time_paused := false

# Handles filled in by main.gd so any node can reach them.
var player: Node3D = null
var world: Node3D = null
var road_network = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func kmh(meters_per_second: float) -> float:
	return meters_per_second * 3.6

func mph(meters_per_second: float) -> float:
	return meters_per_second * 2.2369363

func format_time(hours: float) -> String:
	var h := int(floor(hours)) % 24
	var m := int((hours - floor(hours)) * 60.0)
	return "%02d:%02d" % [h, m]
