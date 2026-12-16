class_name PropBatch
extends RefCounted
## Flat instance lists for one prop type inside one chunk.

var key := ""
var positions := PackedVector3Array()
var yaws := PackedFloat32Array()
var scales := PackedFloat32Array()

func _init(p_key: String = "") -> void:
	key = p_key

func size() -> int:
	return positions.size()
