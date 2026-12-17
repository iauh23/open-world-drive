# Open World Drive — Godot 4

<p align="center">
  <img src="docs/screenshots/storm_night.png" width="32.5%" alt="Night storm: headlights on a rain-soaked road at 01:55, 68% grip">
  <img src="docs/screenshots/dust_storm_desert.png" width="32.5%" alt="Dust storm in the desert biome, 38 m/s crosswind">
  <img src="docs/screenshots/fog_forest.png" width="32.5%" alt="Fog rolling through the forest biome under an overcast sky">
</p>

A complete, runnable open-world driving sandbox for **Godot 4.8**: a procedurally
generated 8 km island, 30.9 km of banked roads carved through five biomes, a
raycast-suspension AWD supercar with Pacejka tyres, and a feel-tuned steering model
— all code-built, zero addons, Compatibility renderer so it runs on integrated
graphics.

**[▶ Play on Windows](../../releases)** &nbsp;·&nbsp;
[Playtest report](PLAYTEST_REPORT.md) &nbsp;·&nbsp;
[Source](godot_openworld_drive/)

All game logic is GDScript against Godot's built-in nodes — no third-party runtime
code; the only binary game assets are a CC0 Poly Haven ground texture set and a CC0 car GLB.
It defaults to the Compatibility renderer, which avoids a first-frame Vulkan crash
observed on Intel Iris Xe; Forward+ can be selected in Project Settings on systems where
Vulkan is stable:

| Requirement | How it is implemented | Where |
|---|---|---|
| Scenery | Biome-classified island heightfield (desert / steppe / forest / alpine / coast), 11 prop types scattered per chunk with slope/altitude/road/biome masks | `scripts/world/terrain_sampler.gd`, `terrain_palette.gd`, `terrain_job.gd`, `prop_library.gd` |
| Roads | Closed Catmull-Rom loops, height-smoothed, curvature-driven banking, lane markings + verges, own collision ribbon | `scripts/world/road_network.gd`, `road_builder.gd` |
| Dynamic weather | 7 presets, day/night cycle, rain/snow/dust/fog/lightning, accumulating wetness and a blended snow-cover visual, crosswind | `scripts/weather/weather_manager.gd` |
| Air resistance | Air-density-corrected drag per body axis, crosswind side force at the centre of pressure, speed² downforce split front/rear | `scripts/vehicle/vehicle_body.gd` |
| Open-world streaming | Threaded chunk jobs, 3 LODs, skirts to hide seams, sync chunk under the car, budgets per frame | `scripts/world/chunk_streamer.gd` |
| Horizon | Static whole-map background mesh + distant peak ring to ~6 km, view-clipped under the streamed ring | `scripts/world/far_terrain.gd` |
| Custom vehicle physics | Raycast suspension + springs/dampers/anti-roll + slip-based Pacejka tyres + friction circle + 7-speed gearbox | `scripts/vehicle/vehicle_body.gd` |
| The car | Mid-engine all-wheel-drive supercar: 720 Nm, 8500 rpm, speed-dependent aero downforce | `scripts/vehicle/vehicle_body.gd` |

Everything is generated from a single integer seed: terrain, roads, props and the
starting grid position all rebuild identically, so nothing has to be saved.

## Run it

**Easiest:** download `OpenWorldDrive-0.1.0-win64.zip` from the
[releases page](../../releases), unzip, and run `OpenWorldDrive.exe` — no
install, no dependencies.

**From source:**

1. Get a Godot 4.8 Windows editor and put it at
   `tools/Godot_v4.8-stable_win64.exe` (the `tools/` folder is gitignored) —
   or install [Godot 4.8](https://godotengine.org/download) anywhere and
   adjust `PLAY.bat`.
2. Double-click `PLAY.bat` in the repo root — or open the folder
   `godot_openworld_drive/` in the editor and press **F5**.

A road loop is generated, the car is placed on it, and the surrounding 9×9
chunks stream in over the first second.

The scene file is deliberately a single node — `main.gd` builds the world, car,
camera and HUD in code, so there are no editor-authored resources to break.

## Controls

| Key | Action |
|---|---|
| W / S | throttle / brake + reverse |
| A / D | steer |
| Space | handbrake (cuts rear grip — use it to rotate the car) |
| E / Q | shift up / down (manual mode) |
| G | toggle automatic gearbox |
| C | camera: chase → hood → cockpit → cinematic |
| T | cycle weather preset |
| L | headlights (auto at night) |
| R | respawn on the nearest road |
| P | freeze the day/night cycle |
| N | jump between midday and midnight |
| F1 / F3 | toggle HUD / telemetry overlay |
| F2 | live car tuning menu (writes `VehicleBody` exports while you drive) |

Gamepad: left stick steers, triggers drive, B is the handbrake, Y respawns.

## Architecture

```
scripts/core/main.gd            builds lighting, world, car, camera, HUD
scripts/core/game.gd            autoload: global state + formatting helpers
scripts/core/input_setup.gd     autoload: registers every action at runtime

scripts/world/world_spec.gd     all tunables (seed, size, LOD distances, road width…)
scripts/world/terrain_sampler.gd  the single height function the world is built from
scripts/world/terrain_palette.gd  biome classification + ground colour, shared by both meshes
scripts/world/far_terrain.gd    static background terrain + distant peaks
scripts/world/road_network.gd   road centreline, banking, spatial hash, queries
scripts/world/road_builder.gd   ribbon + verge mesh with UVs for the road shader
scripts/world/road_carver.gd    shared cut-and-fill corridor applied to streamed terrain chunks
scripts/world/terrain_job.gd    one chunk of work (runs on a worker thread)
scripts/world/chunk_streamer.gd LOD ring, job queue, collision, unloading
scripts/world/mesh_builder.gd   procedural mesh primitives with auto winding
scripts/world/prop_library.gd   tree/rock/grass meshes + scatter rules
scripts/world/prop_batch.gd     instance lists for one prop type

scripts/vehicle/vehicle_body.gd  suspension, tyres, engine, aero, visuals
scripts/vehicle/wheel_config.gd  per-corner spring/geometry data
scripts/camera/chase_camera.gd   4 camera modes, obstacle avoidance in chase mode
scripts/ui/hud.gd                speedo, gear, weather readout, minimap
scripts/ui/tuning_menu.gd        F2 live tuning overlay for VehicleBody exports
scripts/audio/driving_audio.gd   procedural engine, wind and tyre audio

shaders/terrain.gdshader   vertex-colour ground + noise detail + wetness/snow
shaders/road.gdshader      asphalt grain, wheel tracks, lane paint, puddles
shaders/foliage.gdshader   vertex-colour props + wind sway
shaders/water.gdshader     animated normals, fresnel ocean
```

### Why one height function

`TerrainSampler.height(x, z)` is a pure function of the seed. The terrain job, the
road builder, the background mesh and the prop scatterer all sample it. That is what
makes

* LOD meshes agree at their shared edges,
* collisions match the visible surface,
* roads sit exactly on the ground that is generated around them,
* the background plate line up with the streamed chunks at the seam,

without storing anything on disk.

### Biomes

Two extra low-frequency noise fields give every point a temperature and a moisture
value (`TerrainSampler.climate`). `TerrainPalette` turns that pair plus altitude and
slope into one of five biomes, and both the streamed chunks and the background mesh
call the same function — that is why the seam between them changes colour smoothly.

| Biome | Rule | Ground | Props |
|---|---|---|---|
| alpine | above the snow line, or above 170 m | grey rock, snow on the tops | rocks, sparse pines |
| coast | below 10 m, moist | sand | palms, bushes |
| desert | hot and dry | tan sand | cacti, rocks |
| steppe | dry | olive grass | bushes, grass, sparse oaks |
| forest | otherwise | deep green | pines, oaks, bushes, grass |

The snow line itself moves with temperature (`lerp(210 m, 430 m)`), the biome border is
jittered at ~240 m scale so it reads as bays and spurs rather than a contour line, and
prop density is *scaled* per biome instead of switched — a pine forest thins out into
steppe rather than stopping at a wall.

Measured mix over the island: forest 51 %, steppe 27 %, desert 9 %, alpine 9 %, coast 5 %.

### Road ↔ terrain integration

Roads are closed Catmull-Rom loops. Their control-point heights come from the
terrain field and are then **smoothed twice with a circular moving average**, which
turns noise into gentle grades (a raw 320 m noise field would give 1:3 slopes).

Each chunk's heights are then cut and filled around the ribbon by the shared
`RoadCarver`:

```
d ≤ half_width         → flat at road_height − 0.24
d > half_width         → clamp into a cone of ± (d − half_width) · tan(24°)
d > half_width + 62 m  → lerp back to the natural field over 46 m (smoothstep)
```

The road mesh is drawn at `road_height + 0.10` and carries its own trimesh
collision, so the tyres ride the ribbon rather than the coarse terrain triangles
underneath it. The stamping happens inside `RoadCarver.apply()`, which only the
streamed chunks call — `far_terrain.gd` samples the raw height function, so the
distant plate shows the *un-carved* terrain and the carved shelf only matters
where the car actually drives.

### Streaming

```
view_radius 4  →  9×9 chunk ring, ~69 eligible chunks after the circular mask
LOD 0: 65×65 verts,  LOD 1: 33×33,  LOD 2: 17×17
lod_distances = [420, 900, 1600] m
```

* Jobs run on `WorkerThreadPool`; only the `ArrayMesh` build happens on the main
  thread (2 per frame) so GPU uploads never hitch.
* Every chunk and its 5×5 neighbourhood within `collision_radius` (2) get a
  `ConcavePolygonShape3D`. The chunk directly under the car is generated
  **synchronously** if it is missing — a single frame of missing ground would
  drop the car through the world.
* Each terrain mesh has a 16 m skirt so neighbouring LODs cannot show sky through
  their T-junctions.
* Chunks beyond `unload_radius` (6) are freed; because generation is deterministic
  they come back identical.

### Vehicle physics

Suspension, per wheel, every physics tick (60 Hz):

```
ray from mount along the chassis -Y, length = rest_length + radius
compression = ray_length - hit_distance
F_spring = k·x − c·v_up  (+ bump stop beyond max_travel)
F_spring += anti_roll · (x_left − x_right)
apply_force(up · F_spring, mount)
```

Tyres use a Pacejka magic formula on the slip angle with load sensitivity, then a
friction circle limits the combined longitudinal + lateral force to `μ·Fz`:

```
α   = atan2(v_lateral, max(|v_longitudinal|, 1.4))
Fy  = μ·Fz · sin(C·atan(Bα − E(Bα − atan(Bα))))
Fx  = drive_force − brake_force          (brakes are a velocity servo, not a constant)
|F| ≤ μ·Fz
```

Because both are applied **at the contact patch**, weight transfer, body roll and
lift-off oversteer appear on their own. `μ` comes from
`Weather.grip_multiplier` (wetness, snow, temperature) and drops to 62 % off the
road; the handbrake cuts rear `μ` by 55 % to break traction.

### Steering feel

The rack is not a `move_toward` — a Forza-style stack sits on top of it, and every
stage is probe-verified headlessly (wind-in 9.8° → 27.0° with a decaying rate,
return 27.0° → 0.000°, no jitter through either transition):

1. **Tyre relaxation length** — the contact patch's slip angle catches up over
   ~0.45 m of travel (per-wheel first-order lag) instead of snapping into Pacejka.
2. **Exponentially eased rack** — wind-in and return are proportional to the
   remaining angle (gains 7.0 / 5.5 s⁻¹, floors 24°/s in and 16°/s out; the old
   constant slew rates are now caps). Fast off the mark, soft into lock, no dead
   stop on release.
3. **Soft-knee speed sensitivity** — the lock falloff exponent is 1.35: full lock
   is held close to standstill and only drops away past half the 85 m/s reference.
4. **Camera lead** — the chase camera's look point swings toward the turn inside
   (up to 0.55 m at full lock, speed-gated, low-passed with the rack) and chase
   stiffness gets a +3.5/s boost while the wheel is turned.
5. **Damped yaw assist** — the stability assist is PD on yaw error with a clamped D
   term, so it resists over-rotation without fighting the driver.

All of it is exposed live in the F2 tuning menu.

**Rest and gradients.** An automatic car left alone must not roll away. Two separate
mechanisms handle it: `RoadNetwork.choose_start()` picks the flattest, straightest sample
of the whole network for the starting grid (sample 0 happened to sit on a 10° grade, and
the car reached 38 km/h without a single key press), and `_apply_hill_hold()` pins the car
whenever no pedal is pressed and speed is under 2.2 m/s — braking down to rest, then
holding, with vertical motion and pitch/roll left free so the suspension still settles.
It releases the instant throttle or brake is applied, so nothing feels held back.

### Aerodynamics (the air-resistance part of the brief)

```
ρ   = 1.225 · (1 − 2.25577e-5·altitude)^4.2559 · 288.15/(273.15 + T)
v_air = velocity − Weather.wind              ← crosswind included
q   = ½·ρ·|v_air|

drag_body = −q · (A_side·v_x,  A_top·v_y,  A_front·v_z)   in body space
downforce = ½·ρ·C_L·A·v_forward²   split 44 % front / 56 % rear
F_side applied at the centre of pressure, not the centre of mass
```

That last line is what makes a crosswind *weathervane* the car instead of just
pushing it sideways. Defaults: `A_front = 0.80 m²`, `A_side = 1.35 m²`,
`C_L·A = 2.10 m²` → ~1.8 kN of drag and ~4.8 kN of downforce at 220 km/h, so top
speed emerges from the torque curve instead of being clamped.

### Weather coupling

`Weather` (autoload) is the single source of truth. Nothing polls the shaders:

| Consumer | Reads |
|---|---|
| `VehicleBody` | `air_density`, `wind`, `grip_multiplier`, `is_night()` |
| road / terrain / foliage shaders | `wetness`, `snow_cover`, `rain_amount`, `wind_dir`, `wind_strength` (pushed once per frame to every registered material) |
| HUD | preset name, clock, temperature, wind, grip % |

Wetness integrates rain over time and dries out with sun and wind, so a storm
leaves the road slippery for a while after it stops — grip goes 100 % → 66 %.

## Tuning

All knobs live in `WorldSpec` (world), the `@export` blocks of `VehicleBody`
(car), and the per-corner `WheelConfig` objects the car builds in
`_make_wheel_configs()` (spring rates, anti-roll, geometry). The ones worth
touching first:

| Parameter | Default | Effect |
|---|---|---|
| `world_seed` | 20261212 | completely different island + roads |
| `world_size` | 8192 m | map extent; roads scale with it |
| `height_scale` | 480 m | mountain severity (also changes road grades) |
| `view_radius` | 4 | draw distance in chunks; 5–6 for a longer horizon |
| `lod_distances` | 420 / 900 / 1600 | where LOD 1 and 2 kick in |
| `far_step` | 40 m | background mesh resolution; lower is sharper and slower to build |
| `far_cull_radius` | 1300 m | how much of the background mesh is clipped away under the streamed ring |
| `far_peak_height` | 520 m | height of the distant coast range |
| `road_shelf` | 62 m | width of the graded shelf either side of the carriageway |
| `road_shelf_degrees` | 24° | steepness of the cone the terrain is clamped into |
| `downforce_area` | 2.10 | aero grip (`C_L·A`, m²); raise toward 3.5 for a race car |
| `drag_area_front` | 0.80 | top speed |
| `spring_rate` | 54 / 62 kN/m | per corner (front / rear) in `WheelConfig`; body control vs. comfort |
| `pacejka_b` | 10.2 | how sharp the grip peak is (higher = more abrupt) |
| `auto_shift` | true | `G` switches to manual |

## Plugins

The world here is generated from a seed at runtime, which the suggested plugins
cannot work with:

| Plugin | Why it is not used |
|---|---|
| **ProtonScatter** | `@tool` editor plugin: it bakes MultiMeshes from sources placed in the editor. The island does not exist until the game runs, so there is nothing for it to scatter. `TerrainJob._scatter()` is the runtime equivalent. It was removed from the repo after the Terrain3D migration; a fresh clone does not need it — re-add it from AssetLib if you want to experiment. |
| **Road-generator plugins** | Same editor-time model: they flatten a terrain resource around a `Path3D` you drew by hand. Roads here are generated loops carved into a pure height function. |

## Background terrain and horizon

The streamed ring ends at `unload_radius × chunk_size ≈ 1.5 km`, which used to be a hard
edge with sky behind it. `FarTerrain` builds one static mesh for the whole map at 40 m
resolution (91 k verts, ~264 ms on a worker thread) plus a ring of peaks out to 6.2 km,
and never rebuilds it.

Two details make it sit behind the streamed terrain instead of fighting it:

* the plate is laid slightly below the analytic surface, and
* the terrain shader discards its fragments within `far_cull_radius` (1300 m) of the car,

so the streamed chunks always own the near field and the two can never z-fight. The
background material is a *clone* of the terrain material carrying the clip radius — the
chunk material keeps `cull_radius = 0.0` and is never clipped.

## Performance notes

Measured on the development machine (Intel Iris Xe, Compatibility renderer).
The two headline numbers are different measurements and should be read
separately: **CPU cost** (headless, no GPU) and **frame rate** (windowed
1080p, GPU included):

* Headless CPU timing: frame CPU **6.9 ms** (~145 fps) with 69 chunks, ~16 k
  prop instances and the background mesh loaded.
* Windowed 1080p on the same machine (Iris Xe, Compatibility): **156–249 draw
  calls, 0.7–3.5 M triangles, 248 MB VRAM, 32–67 ms CPU** (24–55 fps) — draws and
  VRAM are comfortable; CPU frame time is the binding constraint.
* Chunk generation: **~21 ms** per chunk on a worker thread; 2 dispatched and 2
  committed per frame, so the main thread never blocks on it.
* Background terrain: **91 k verts in ~264 ms**, once, on a worker thread at startup.
* Terrain cost is dominated by `TerrainSampler.height()` (4 noise calls/vertex) plus
  `climate()` (2 more) for the colour. LOD 0 chunks are ~4.2 k vertices.
* Prop instances are `MultiMesh` per species per chunk, with
  `visibility_range_end` so grass disappears past 190 m and trees past 1.1 km.
* Grass only exists at LOD 0, which also means it pops when a chunk is upgraded —
  the price of not keeping a second instance buffer around.
* If you raise `view_radius` past 6, lower `budget_commits` to 1 and expect a
  longer initial fill.
* Press **F3** in game for live draw calls, triangles, VRAM, frame/physics ms, average
  chunk build time, biome under the car and background-mesh cost.

## Known limits

* Roads are two non-intersecting loops, so there are no junctions. Adding a
  corridor graph means extending `RoadNetwork` with a junction pass (cut the
  loops, weld the centreline samples at the seam) — the terrain blend already
  handles overlapping influence correctly because it keeps the *nearest* target.
* No tunnels or bridges: a road always follows the smoothed ground.
* The chase camera's avoidance raycasts hit terrain only (layer 1), so the
  camera can clip through trees.
* Rain and snow are camera-attached particle volumes; they do not interact with
  the car's aero beyond the wind vector.

## Credits and license

* Ground textures: [Poly Haven](https://polyhaven.com) (CC0), 2K.
* Car model: [Red Sports Car by Mint](https://mint.gg/free-3d-models/red-sports-car) (CC0),
  textures embedded in the GLB.
* Everything else — terrain, roads, props, shaders, UI, minimap — is
  generated in code at runtime.
* Code: MIT, see [LICENSE](LICENSE).
