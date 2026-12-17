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
[Technical details](TECHNICAL_DETAILS.md) &nbsp;·&nbsp;
[Source](godot_openworld_drive/)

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

## What you get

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

## Contents

- [Controls](#controls)
- [Run it](#run-it)
- [Architecture](#architecture)
- [Deep dives](TECHNICAL_DETAILS.md) — biomes, road ↔ terrain integration, streaming, vehicle physics, steering feel, aerodynamics, weather coupling
- [Tuning](#tuning)
- [Background terrain and horizon](#background-terrain-and-horizon)
- [Plugins](#plugins)
- [Performance notes](#performance-notes)
- [Known limits](#known-limits)
- [Credits and license](#credits-and-license)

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

## Deep dives

The formulas, defaults and measurements live in
[TECHNICAL_DETAILS.md](TECHNICAL_DETAILS.md). In one line each:

* **Biomes** — two climate noise fields + altitude and slope classify five biomes;
  the border is jittered at ~240 m and prop density is scaled, not switched.
* **Road ↔ terrain integration** — Catmull-Rom loops with double-smoothed heights,
  cut into the terrain by a shared 24°-cone `RoadCarver`; the road ribbon carries
  its own collision.
* **Streaming** — a 9×9 ring (~69 eligible chunks), 3 LODs, jobs on a worker pool,
  the chunk under the car generated synchronously, 5×5 collision neighbourhood.
* **Vehicle physics** — per-wheel raycast suspension with anti-roll, Pacejka tyres
  with load sensitivity and a friction circle; weight transfer and body roll emerge
  on their own.
* **Steering feel** — a five-stage stack (tyre relaxation length, exponentially
  eased rack, soft-knee speed sensitivity, camera lead, damped yaw assist), each
  stage probe-verified headlessly.
* **Aerodynamics** — air-density-corrected per-axis drag, crosswind side force at
  the centre of pressure, and speed² downforce split 44 % / 56 %.
* **Weather coupling** — one autoload is the single source of truth; shaders are
  pushed to once per frame and nothing polls.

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

## Plugins

The world here is generated from a seed at runtime, which the suggested plugins
cannot work with:

| Plugin | Why it is not used |
|---|---|
| **ProtonScatter** | `@tool` editor plugin: it bakes MultiMeshes from sources placed in the editor. The island does not exist until the game runs, so there is nothing for it to scatter. `TerrainJob._scatter()` is the runtime equivalent. It was removed from the repo after the Terrain3D migration; a fresh clone does not need it — re-add it from AssetLib if you want to experiment. |
| **Road-generator plugins** | Same editor-time model: they flatten a terrain resource around a `Path3D` you drew by hand. Roads here are generated loops carved into a pure height function. |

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