class_name TerrainSampler
extends RefCounted
## Deterministic height field for the whole map.
##
## One instance is created per worker thread, so `height()` is safe to call
## concurrently. Every chunk, road and prop uses this single function, which is
## what keeps LODs, collisions and the road surface perfectly aligned.

var world_seed: int
var height_scale: float
var world_size: float
var sea_level: float

var _n_hill: FastNoiseLite
var _n_ridge: FastNoiseLite
var _n_detail: FastNoiseLite
var _n_warp: FastNoiseLite
var _n_temp: FastNoiseLite
var _n_moist: FastNoiseLite
var _warp_freq := 0.0
var _warp_amp := 0.0

func _init(
	p_seed: int,
	p_height_scale: float,
	p_world_size: float,
	p_sea_level: float,
	hill_freq: float,
	ridge_freq: float,
	detail_freq: float,
	warp_freq: float,
	warp_amp: float
) -> void:
	world_seed = p_seed
	height_scale = p_height_scale
	world_size = p_world_size
	sea_level = p_sea_level
	_warp_freq = warp_freq
	_warp_amp = warp_amp

	_n_hill = FastNoiseLite.new()
	_n_hill.seed = p_seed
	_n_hill.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_hill.frequency = hill_freq
	_n_hill.fractal_type = FastNoiseLite.FRACTAL_FBM
	_n_hill.fractal_octaves = 5
	_n_hill.fractal_lacunarity = 2.02
	_n_hill.fractal_gain = 0.5

	_n_ridge = FastNoiseLite.new()
	_n_ridge.seed = p_seed + 7717
	_n_ridge.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_ridge.frequency = ridge_freq
	_n_ridge.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_n_ridge.fractal_octaves = 3

	_n_detail = FastNoiseLite.new()
	_n_detail.seed = p_seed + 1291
	_n_detail.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_n_detail.frequency = detail_freq
	_n_detail.fractal_type = FastNoiseLite.FRACTAL_FBM
	_n_detail.fractal_octaves = 3

	_n_warp = FastNoiseLite.new()
	_n_warp.seed = p_seed + 5501
	_n_warp.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_warp.frequency = warp_freq
	_n_warp.fractal_type = FastNoiseLite.FRACTAL_FBM
	_n_warp.fractal_octaves = 2

	# Climate runs at a much lower frequency than the terrain itself: biomes are
	# meant to read as regions kilometres across, not as noise in the ground.
	_n_temp = FastNoiseLite.new()
	_n_temp.seed = p_seed + 8803
	_n_temp.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_temp.frequency = 0.00021
	_n_temp.fractal_type = FastNoiseLite.FRACTAL_FBM
	_n_temp.fractal_octaves = 3
	_n_temp.fractal_gain = 0.45

	_n_moist = FastNoiseLite.new()
	_n_moist.seed = p_seed + 3307
	_n_moist.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_moist.frequency = 0.00028
	_n_moist.fractal_type = FastNoiseLite.FRACTAL_FBM
	_n_moist.fractal_octaves = 3

## Raw continent shape before roads or vegetation are considered.
func height(x: float, z: float) -> float:
	var wx := _n_warp.get_noise_2d(x, z) * _warp_amp
	var wz := _n_warp.get_noise_2d(x + 913.0, z - 477.0) * _warp_amp
	var px := x + wx
	var pz := z + wz

	var hills := _n_hill.get_noise_2d(px, pz)
	var ridge := 1.0 - absf(_n_ridge.get_noise_2d(px * 1.9, pz * 1.9))
	ridge = pow(clampf(ridge, 0.0, 1.0), 2.0)
	var detail := _n_detail.get_noise_2d(x, z)

	var h := hills * 0.66 + (ridge - 0.40) * 0.46 + detail * 0.03
	h *= height_scale

	# Calmer centre so the starting area is drivable, wilder towards the coast.
	var r := Vector2(x, z).length() / maxf(world_size * 0.5, 1.0)
	h *= clampf(0.28 + smoothstep(0.05, 0.62, r), 0.3, 1.0)

	# Sink the rim below sea level to form an island.
	h -= smoothstep(0.76, 1.02, r) * 280.0
	return h + sea_level

## Temperature and moisture, both 0..1, at one point. Two independent low
## frequency fields give broad bands instead of a checkerboard.
func climate(x: float, z: float) -> Vector2:
	var t := _n_temp.get_noise_2d(x, z) * 0.5 + 0.5
	var m := _n_moist.get_noise_2d(x, z) * 0.5 + 0.5
	# Fractal noise clusters hard around 0.5, which would leave every biome a
	# pale average of itself. Stretch the field away from the mean so deserts
	# and rainforest actually occur.
	t = clampf(0.5 + (t - 0.5) * 1.9, 0.0, 1.0)
	m = clampf(0.5 + (m - 0.5) * 1.9, 0.0, 1.0)
	return Vector2(t, m)

func slope_normal(x: float, z: float) -> Vector3:
	var e := 1.5
	var hl := height(x - e, z)
	var hr := height(x + e, z)
	var hd := height(x, z - e)
	var hu := height(x, z + e)
	return Vector3(hl - hr, 2.0 * e, hd - hu).normalized()

func is_land(x: float, z: float, margin: float = 1.0) -> bool:
	return height(x, z) > sea_level + margin
