# Technical details

Deep dives for [the README](README.md): the formulas, defaults and measurements
behind the terrain, roads, streaming, vehicle physics, steering, aerodynamics and
weather. Everything here is code-built at runtime from a single integer seed.

## Contents

- [Why one height function](#why-one-height-function)
- [Biomes](#biomes)
- [Road ↔ terrain integration](#road--terrain-integration)
- [Streaming](#streaming)
- [Vehicle physics](#vehicle-physics)
- [Steering feel](#steering-feel)
- [Aerodynamics](#aerodynamics)
- [Weather coupling](#weather-coupling)

## Why one height function

`TerrainSampler.height(x, z)` is a pure function of the seed. The terrain job, the
road network's control-point heights, the background mesh and the prop scatterer
all sample it (`RoadBuilder` itself works from the already-generated road-network
points, never the sampler directly). That is what makes

* LOD meshes agree at their shared edges,
* collisions match the visible surface,
* roads sit exactly on the ground that is generated around them,
* the background plate line up with the streamed chunks at the seam,

without storing anything on disk.

## Biomes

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

The snow line itself moves with temperature (`lerp(210 m, 430 m)`), and prop density
is *scaled* per biome instead of switched — a pine forest thins out into steppe rather
than stopping at a wall. The ~240 m wobble only perturbs the climate lookup inside
`TerrainPalette.ground_color()`, so it breaks up the *visual colour* borders into bays
and spurs; the biome classification used for rules and props (`classify()`) sees the
un-jittered climate.

Measured mix over the island (rounded, so it adds to 101 %): forest 51 %,
steppe 27 %, desert 9 %, alpine 9 %, coast 5 %.

## Road ↔ terrain integration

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

## Streaming

```
view_radius 4  →  9×9 chunk ring, exactly 69 eligible chunks after the circular mask
                 (cutoff r² + r = 20 excludes the 12 corner cells)
LOD 0: 65×65 verts,  LOD 1: 33×33,  LOD 2: 17×17
lod_distances = [420, 900, 1600] m
```

* Jobs run on `WorkerThreadPool`; only the `ArrayMesh` build happens on the main
  thread (2 per frame) so GPU uploads never hitch.
* Every chunk and its 5×5 neighbourhood within `collision_radius` (2) get a
  `ConcavePolygonShape3D`. The chunk directly under the car is generated
  **synchronously** if it is missing, and `prime()` blocks on a 3×3 area of
  chunks at spawn — a single frame of missing ground would drop the car
  through the world.
* Each terrain mesh has a 16 m skirt so neighbouring LODs cannot show sky through
  their T-junctions.
* Chunks beyond `unload_radius` (6) are freed; because generation is deterministic
  they come back identical.

## Vehicle physics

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
`Weather.grip_multiplier` (wetness, snow, temperature) and drops to
`0.92 / 1.32 ≈ 70 %` off the road; the handbrake cuts rear `μ` by 55 % to break
traction.

Per-corner spring rates live in the `WheelConfig` objects the car builds in
`_make_wheel_configs()`: 54 kN/m front, 62 kN/m rear, anti-roll 16 / 12 kN·m/rad.

## Steering feel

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

The F2 tuning menu exposes the parts worth live-tuning — spring rates, both
anti-roll bars, damper, stability assist, tyre relaxation length, and the four
rack gains/caps (11 sliders); the speed-falloff exponent and camera lead stay
in code.

**Rest and gradients.** An automatic car left alone must not roll away. Two separate
mechanisms handle it: `RoadNetwork.choose_start()` picks the flattest, straightest sample
of the whole network for the starting grid (sample 0 happened to sit on a 10° grade, and
the car reached 38 km/h without a single key press), and `_apply_hill_hold()` pins the car
whenever no pedal is pressed and speed is under 2.2 m/s — braking down to rest, then
holding, with vertical motion and pitch/roll left free so the suspension still settles.
It releases the instant throttle or brake is applied, so nothing feels held back.

## Aerodynamics

```
ρ   = 1.225 · (1 − 2.25577e-5·altitude)^4.2559 · 288.15/(273.15 + T)
v_air = velocity − Weather.wind              ← crosswind included
k   = ½·ρ·|v_air|                            (speed-weighted coefficient)

drag_body = −k · (A_side·v_x,  A_top·v_y,  A_front·v_z)   in body space
downforce = ½·ρ·C_L·A·v_forward²   split 44 % front / 56 % rear
F_side applied at the centre of pressure, not the centre of mass
```

`k` is deliberately *not* the conventional ½ρ|v|²: each axis' force ends up as
`½·ρ·A_axis·|v_air|·v_axis`, i.e. the ordinary quadratic drag per component, with
the speed magnitude factored out once and shared by all three axes.

The centre-of-pressure line is what makes a crosswind *weathervane* the car
instead of just pushing it sideways. Defaults: `A_front = 0.80 m²`,
`A_side = 1.35 m²`, `A_top = 1.10 m²`, `C_L·A = 2.10 m²` → at sea level, 23 °C,
220 km/h in still air that is **1.78 kN of frontal drag** and **4.67 kN of
downforce**, so top speed emerges from the torque curve instead of being clamped.

## Weather coupling

`Weather` (autoload) is the single source of truth. Nothing polls the shaders:

| Consumer | Reads |
|---|---|
| `VehicleBody` | `air_density`, `wind`, `grip_multiplier`, `is_night()` |
| road / terrain / foliage shaders | `wetness`, `snow_cover`, `rain_amount`, `wind_dir`, `wind_strength` (pushed once per frame to every registered material) |
| HUD | preset name, clock, temperature, wind, grip % |

Wetness integrates rain over time and dries out with sun and wind, so a storm
leaves the road slippery for a while after it stops — grip goes 100 % → 66 %.
`snow_cover` is different: a smooth visual value that blends the ground toward
white, driven by the preset and altitude, not an accumulator.