class_name WorldSpec
extends Resource
## Tunable description of the world. Everything is derived from `world_seed`,
## so the same seed always rebuilds the same map, roads and prop layout.

@export_group("Seed")
@export var world_seed: int = 20261212

@export_group("Layout")
@export var world_size: float = 8192.0
@export var chunk_size: float = 256.0
@export_range(2, 12) var view_radius: int = 4
@export_range(3, 14) var unload_radius: int = 6
@export var lod_resolutions: PackedInt32Array = PackedInt32Array([65, 33, 17])
@export var lod_distances: PackedFloat32Array = PackedFloat32Array([420.0, 900.0, 1600.0])

@export_group("Terrain")
@export var height_scale: float = 480.0
@export var sea_level: float = 0.0
@export var hill_frequency: float = 0.00042
@export var ridge_frequency: float = 0.00066
@export var detail_frequency: float = 0.00750
@export var warp_frequency: float = 0.00018
@export var warp_amplitude: float = 260.0

@export_group("Roads")
@export var road_sample_step: float = 2.4
@export var road_width: float = 7.6
@export var road_shoulder: float = 2.8
## Width of the graded verge either side of the carriageway. The ground inside
## this distance is clamped into a cone of `road_shelf_degrees`, which is what
## makes leaving the road a descent onto a ramp instead of off a cliff.
@export var road_shelf: float = 62.0
@export var road_shelf_degrees: float = 24.0
## How far past the shelf the cone fades back into the natural terrain field.
@export var road_shelf_fade: float = 46.0
@export var max_bank_degrees: float = 7.0
@export var road_raise: float = 0.10

@export_group("Props")
@export var tree_density: float = 1.0
@export var rock_density: float = 1.0
@export var grass_density: float = 1.0

@export_group("Background")
## Static low-resolution terrain and distant peaks, so the horizon reads as a
## continent rather than ending where the streamed chunks stop.
@export var far_step: float = 40.0
@export var far_pad: float = 1500.0
## Fragments of the background plate nearer than this to the player are
## discarded, which hands the near field entirely to the streamed chunks.
@export var far_cull_radius: float = 1300.0
@export var far_peak_inner: float = 3600.0
@export var far_peak_outer: float = 6200.0
@export_range(32, 512) var far_peak_segments: int = 384
@export var far_peak_base: float = -60.0
@export var far_peak_height: float = 520.0

func create_sampler() -> TerrainSampler:
	return TerrainSampler.new(
		world_seed,
		height_scale,
		world_size,
		sea_level,
		hill_frequency,
		ridge_frequency,
		detail_frequency,
		warp_frequency,
		warp_amplitude
	)

func half_size() -> float:
	return world_size * 0.5

func lod_count() -> int:
	return lod_resolutions.size()

func resolution_for(lod: int) -> int:
	return lod_resolutions[clampi(lod, 0, lod_resolutions.size() - 1)]
