class_name WheelConfig
extends Resource
## Geometry and spring settings for one corner of the car.

@export var label := "FL"
@export var mount := Vector3.ZERO
@export var radius := 0.33
@export var width := 0.24
@export var spring_rate := 38000.0
@export var damper_rate := 3400.0
@export var rest_length := 0.24
@export var max_travel := 0.20
@export var bump_rate := 190000.0
@export var anti_roll := 11000.0
@export var is_front := false
@export var is_steering := false
@export var is_driven := false
@export var brake_share := 0.5
