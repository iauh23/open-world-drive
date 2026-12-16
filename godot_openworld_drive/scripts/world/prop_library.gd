class_name PropLibrary
extends RefCounted
## Procedural meshes for vegetation and rocks plus the scatter rules that the
## terrain jobs use to populate each chunk.

const FOLIAGE_SHADER := preload("res://shaders/foliage.gdshader")

var meshes := {}
var material: ShaderMaterial

func _init() -> void:
	material = ShaderMaterial.new()
	material.shader = FOLIAGE_SHADER
	meshes["pine"] = _make_pine()
	meshes["oak"] = _make_oak()
	meshes["palm"] = _make_palm()
	meshes["cactus"] = _make_cactus()
	meshes["rock"] = _make_rock()
	meshes["bush"] = _make_bush()
	meshes["grass"] = _make_grass()
	meshes["wildflower"] = _make_wildflower()
	meshes["fallen_log"] = _make_fallen_log()
	meshes["road_post"] = _make_road_post()
	meshes["fence"] = _make_fence()

func get_mesh(key: String) -> ArrayMesh:
	return meshes.get(key, null)

## Per-type placement rules. `cell` is the jittered grid spacing in metres,
## `chance` the keep probability, `slope` the maximum 1 - normal.y, and `biomes`
## the per-biome density multiplier (absent means the type never grows there).
static func scatter_rules() -> Array:
	return [
		{"key": "pine", "cell": 12.0, "chance": 0.42, "min_h": 3.0, "max_h": 235.0,
			"slope": 0.55, "road_clear": 4.0, "lod": 2, "range": 1100.0,
			"scale_min": 0.75, "scale_max": 1.55,
			"biomes": {"forest": 1.0, "alpine": 0.55, "steppe": 0.12}},
		{"key": "oak", "cell": 15.0, "chance": 0.34, "min_h": 4.0, "max_h": 150.0,
			"slope": 0.48, "road_clear": 4.5, "lod": 2, "range": 1100.0,
			"scale_min": 0.8, "scale_max": 1.5,
			"biomes": {"forest": 1.0, "steppe": 0.22, "coastal": 0.18}},
		{"key": "palm", "cell": 17.0, "chance": 0.46, "min_h": 1.5, "max_h": 16.0,
			"slope": 0.34, "road_clear": 5.0, "lod": 2, "range": 900.0,
			"scale_min": 0.8, "scale_max": 1.35,
			"biomes": {"coastal": 1.0}},
		{"key": "cactus", "cell": 15.0, "chance": 0.40, "min_h": 1.0, "max_h": 210.0,
			"slope": 0.48, "road_clear": 4.0, "lod": 2, "range": 900.0,
			"scale_min": 0.7, "scale_max": 1.35,
			"biomes": {"desert": 1.0, "steppe": 0.15}},
		{"key": "rock", "cell": 27.0, "chance": 0.30, "min_h": 1.0, "max_h": 320.0,
			"slope": 0.9, "road_clear": 4.0, "lod": 2, "range": 1000.0,
			"scale_min": 0.6, "scale_max": 2.4,
			"biomes": {"alpine": 1.0, "desert": 0.55, "steppe": 0.35, "forest": 0.22,
				"coastal": 0.25}},
		{"key": "bush", "cell": 9.5, "chance": 0.34, "min_h": 2.5, "max_h": 180.0,
			"slope": 0.5, "road_clear": 3.0, "lod": 1, "range": 420.0,
			"scale_min": 0.6, "scale_max": 1.3,
			"biomes": {"forest": 0.85, "steppe": 0.75, "desert": 0.35, "coastal": 0.5,
				"alpine": 0.15}},
		{"key": "grass", "cell": 4.6, "chance": 0.46, "min_h": 2.0, "max_h": 150.0,
			"slope": 0.38, "road_clear": 2.4, "lod": 0, "range": 190.0,
			"scale_min": 0.7, "scale_max": 1.4,
			"biomes": {"forest": 1.0, "steppe": 0.9, "coastal": 0.5, "alpine": 0.12,
				"desert": 0.06}},
		{"key": "wildflower", "cell": 7.5, "chance": 0.28, "min_h": 1.0, "max_h": 115.0,
			"slope": 0.28, "road_clear": 2.0, "lod": 0, "range": 165.0,
			"scale_min": 0.8, "scale_max": 1.35,
			"biomes": {"forest": 0.52, "steppe": 0.8, "coastal": 0.45, "alpine": 0.12}},
		{"key": "fallen_log", "cell": 37.0, "chance": 0.13, "min_h": 2.5, "max_h": 130.0,
			"slope": 0.42, "road_clear": 6.0, "lod": 1, "range": 340.0,
			"scale_min": 0.75, "scale_max": 1.5,
			"biomes": {"forest": 1.0, "alpine": 0.5, "steppe": 0.08}},
		{"key": "road_post", "cell": 24.0, "chance": 0.60, "min_h": 0.0, "max_h": 260.0,
			"slope": 0.45, "road_clear": 0.8, "max_road_dist": 13.0, "lod": 1, "range": 480.0,
			"scale_min": 0.92, "scale_max": 1.08,
			"biomes": {"forest": 1.0, "alpine": 1.0, "steppe": 1.0, "desert": 1.0, "coastal": 1.0}},
		{"key": "fence", "cell": 7.0, "chance": 0.44, "min_h": 0.0, "max_h": 220.0,
			"slope": 0.34, "road_clear": 1.2, "max_road_dist": 10.5, "align_road": true,
			"lod": 1, "range": 360.0, "scale_min": 0.85, "scale_max": 1.05,
			"biomes": {"forest": 0.70, "alpine": 0.42, "steppe": 0.78, "coastal": 0.40}},
	]

## How densely a prop type grows in a biome, 0 when it does not grow there.
static func biome_weight(rule: Dictionary, biome: String) -> float:
	var table: Dictionary = rule.get("biomes", {})
	return float(table.get(biome, 0.0))

static func visibility_range(key: String) -> float:
	for rule in scatter_rules():
		if rule["key"] == key:
			return rule["range"]
	return 300.0

# ------------------------------------------------------------------- meshes

static func _bark() -> Color:
	return Color(0.23, 0.17, 0.12, 0.12)

static func _make_pine() -> ArrayMesh:
	var b := MeshBuilder.new()
	var needle := Color(0.09, 0.22, 0.12)
	b.add_cylinder(Vector3.ZERO, 0.25, 0.13, 6.2, 9, _bark())
	# Branch whorls break up the old stacked-cone silhouette and catch sunlight
	# at many different angles, while staying one instanced mesh per species.
	for tier in range(1, 7):
		var y := 0.65 + float(tier) * 0.72
		var reach := 1.8 * (1.0 - float(tier) / 8.2)
		for branch in 6:
			var angle := TAU * float(branch) / 6.0 + float(tier % 2) * 0.38
			var dir := Vector3(cos(angle), 0.0, sin(angle))
			# The branch sweep is represented by tapered needle boughs, layered
			# over a finer crown rather than a single flat-sided cone.
			b.add_cone(Vector3(0.0, y, 0.0) + dir * reach * 0.56, reach * 0.40, 1.05, 8,
				MeshBuilder.shade(needle, 0.88 + float(branch % 3) * 0.12))
	b.add_cone(Vector3(0, 1.4, 0), 1.9, 3.8, 10, needle)
	b.add_cone(Vector3(0, 3.7, 0), 1.25, 3.1, 10, MeshBuilder.shade(needle, 1.18))
	b.add_cone(Vector3(0, 5.6, 0), 0.68, 2.5, 9, MeshBuilder.shade(needle, 1.34))
	return b.to_mesh()

static func _make_oak() -> ArrayMesh:
	var b := MeshBuilder.new()
	var leaf := Color(0.14, 0.29, 0.12)
	b.add_cylinder(Vector3.ZERO, 0.26, 0.18, 2.4, 6, _bark())
	for branch in 7:
		var angle := TAU * float(branch) / 7.0
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		b.add_cylinder(Vector3(0, 1.35, 0) + dir * 0.32, 0.11, 0.045, 1.55, 6, _bark())
		var crown := Vector3(0, 2.65 + float(branch % 3) * 0.24, 0) + dir * 1.18
		b.add_sphere(crown, 0.9 + float(branch % 2) * 0.18, 7, 12,
			MeshBuilder.shade(leaf, 0.82 + float(branch % 4) * 0.12))
	b.add_sphere(Vector3(0, 3.25, 0), 1.15, 7, 12, leaf)
	return b.to_mesh()

## Coastal palm: a bare tapering trunk with a crown of drooping fronds. The
## fronds are flat triangles, which the foliage shader backlights nicely.
static func _make_palm() -> ArrayMesh:
	var b := MeshBuilder.new()
	var trunk := Color(0.37, 0.30, 0.21)
	b.add_cylinder(Vector3.ZERO, 0.26, 0.16, 6.4, 7, trunk)
	var leaf := Color(0.17, 0.36, 0.13)
	var crown := Vector3(0, 6.4, 0)
	b.add_sphere(crown, 0.28, 3, 6, Color(0.31, 0.25, 0.15))
	for i in 8:
		var angle := TAU * float(i) / 8.0
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		var side := Vector3(-dir.z, 0.0, dir.x) * 0.26
		var near := crown + dir * 0.30
		var mid := crown + dir * 1.55 + Vector3(0, 0.62, 0)
		var tip := crown + dir * 3.05 + Vector3(0, -0.42, 0)
		var n := Vector3(0, 1, 0)
		b.add_tri(near + side, near - side, mid, n, leaf)
		b.add_tri(near - side, tip, mid, n, MeshBuilder.shade(leaf, 1.18))
		b.add_tri(tip, near + side, mid, n, MeshBuilder.shade(leaf, 0.88))
	return b.to_mesh()

## Desert saguaro: trunk plus two arms, assembled from axis-aligned boxes and
## short cylinders so it stays a single cheap mesh.
static func _make_cactus() -> ArrayMesh:
	var b := MeshBuilder.new()
	var skin := Color(0.24, 0.38, 0.20)
	b.add_cylinder(Vector3.ZERO, 0.35, 0.31, 2.7, 8, skin)
	b.add_sphere(Vector3(0, 2.7, 0), 0.31, 3, 8, MeshBuilder.shade(skin, 1.08))
	for side in [-1.0, 1.0]:
		var s := float(side)
		b.add_box(Vector3(s * 0.52, 1.42, 0.0), Vector3(0.66, 0.28, 0.28),
			MeshBuilder.shade(skin, 0.92))
		b.add_cylinder(Vector3(s * 0.74, 1.42, 0.0), 0.17, 0.15, 0.85, 6,
			MeshBuilder.shade(skin, 1.02))
		b.add_sphere(Vector3(s * 0.74, 2.27, 0.0), 0.16, 3, 6, MeshBuilder.shade(skin, 1.1))
	return b.to_mesh()

static func _make_rock() -> ArrayMesh:
	var b := MeshBuilder.new()
	var stone := Color(0.33, 0.33, 0.35, 0.0)
	b.add_sphere(Vector3(0, 0.12, 0), 1.05, 8, 16, stone)
	b.add_sphere(Vector3(0.5, -0.12, 0.35), 0.68, 6, 12, MeshBuilder.shade(stone, 1.12))
	b.add_sphere(Vector3(-0.52, -0.22, -0.30), 0.58, 6, 12, MeshBuilder.shade(stone, 0.78))
	var squash := Transform3D(Basis().scaled(Vector3(1.35, 0.8, 1.1)), Vector3(0, 0.62, 0))
	b.apply_transform(squash)
	return b.to_mesh()

static func _make_bush() -> ArrayMesh:
	var b := MeshBuilder.new()
	var leaf := Color(0.13, 0.27, 0.13)
	b.add_sphere(Vector3(0, 0.55, 0), 0.72, 5, 8, leaf)
	b.add_sphere(Vector3(0.45, 0.42, 0.2), 0.5, 5, 8, MeshBuilder.shade(leaf, 1.2))
	b.add_sphere(Vector3(-0.4, 0.38, -0.25), 0.45, 5, 8, MeshBuilder.shade(leaf, 0.88))
	b.add_sphere(Vector3(0.0, 0.34, 0.44), 0.38, 4, 7, MeshBuilder.shade(leaf, 1.08))
	return b.to_mesh()

static func _make_grass() -> ArrayMesh:
	var b := MeshBuilder.new()
	var base := Color(0.19, 0.32, 0.13)
	var tip := Color(0.36, 0.47, 0.20)
	for i in 3:
		var angle := TAU * float(i) / 3.0
		var dir := Vector3(cos(angle), 0, sin(angle)) * 0.32
		var up := Vector3(0, 0.75, 0)
		var lean := Vector3(cos(angle + 1.1), 0, sin(angle + 1.1)) * 0.12
		b.add_tri(-dir, dir, up + lean, Vector3.UP, base, Vector2(0, 0), Vector2(1, 0), Vector2(0.5, 1))
		b.add_tri(-dir * 0.8, dir * 0.8, up * 0.62 + lean * 0.5, Vector3.UP, tip,
			Vector2(0, 0), Vector2(1, 0), Vector2(0.5, 1))
	return b.to_mesh()

static func _make_wildflower() -> ArrayMesh:
	var b := MeshBuilder.new()
	var stem := Color(0.16, 0.31, 0.12)
	var petals := [Color(0.92, 0.76, 0.34), Color(0.84, 0.82, 0.68), Color(0.70, 0.43, 0.62)]
	for i in 5:
		var angle := TAU * float(i) / 5.0
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		var height := 0.34 + float(i % 3) * 0.12
		b.add_cylinder(Vector3.ZERO, 0.025, 0.012, height, 4, stem)
		var center := dir * 0.055 + Vector3(0, height, 0)
		b.add_sphere(center, 0.075, 3, 6, petals[i % petals.size()])
		b.add_sphere(center + Vector3(0.0, 0.015, 0.0), 0.026, 3, 5, Color(0.88, 0.62, 0.18))
	return b.to_mesh()

static func _make_fallen_log() -> ArrayMesh:
	var b := MeshBuilder.new()
	var bark := Color(0.24, 0.15, 0.085, 0.0)
	b.add_cylinder(Vector3.ZERO, 0.27, 0.21, 2.25, 10, bark)
	b.add_sphere(Vector3(0, 2.25, 0), 0.22, 4, 8, Color(0.55, 0.39, 0.22))
	var axis := Basis(Vector3.FORWARD, PI * 0.5)
	b.apply_transform(Transform3D(axis, Vector3(0.0, 0.42, 0.0)))
	return b.to_mesh()

static func _make_road_post() -> ArrayMesh:
	var b := MeshBuilder.new()
	b.add_cylinder(Vector3(0, 0.0, 0), 0.105, 0.075, 0.92, 8, Color(0.82, 0.79, 0.66, 0.0))
	b.add_box(Vector3(0, 0.65, 0.0), Vector3(0.16, 0.18, 0.045), Color(0.95, 0.84, 0.34, 0.0))
	b.add_box(Vector3(0, 0.65, -0.027), Vector3(0.10, 0.11, 0.012), Color(0.95, 0.98, 0.94, 0.0))
	return b.to_mesh()

static func _make_fence() -> ArrayMesh:
	var b := MeshBuilder.new()
	var timber := Color(0.34, 0.24, 0.14, 0.0)
	var rail_size := Vector3(3.4, 0.13, 0.13)
	b.add_box(Vector3(0.0, 0.57, 0.0), rail_size, timber)
	b.add_box(Vector3(0.0, 0.91, 0.0), Vector3(3.4, 0.11, 0.12), MeshBuilder.shade(timber, 1.2))
	for x in [-1.62, 0.0, 1.62]:
		b.add_box(Vector3(x, 0.48, 0.0), Vector3(0.16, 0.95, 0.18), MeshBuilder.shade(timber, 0.84))
	return b.to_mesh()
