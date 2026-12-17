# LinkedIn post draft — Open World Drive (steering + photorealism release)

## Media plan

- **Images:** carousel of 4, coast first (hook): `02_coast.jpg`,
  `01_forest_valley.jpg`, `03_forest_hillside.jpg`, `04_forest_pass.jpg`
- **Video:** `open-world-drive.mp4` (720p, ~50 s drive) — attach in the post if
  the composer allows images + video together; otherwise video + repo link go in
  the **first comment**
- **Repo link:** in the post body *and* repeated in the first comment
- Posting window: Tue–Thu morning

---

## Post text

Godot's VehicleBody3D gives you a steering rack. It doesn't give you feel.

So I rebuilt the steering from first principles — and then wrote a headless
probe that drives the car for me to prove it feels better.

The feel stack, all new this week:
→ Tyre relaxation length: the contact patch's slip angle catches up over
  ~0.45 m of travel the way a real tyre does, instead of snapping instantly
→ Exponentially eased rack: wind-in and return are proportional to the
  remaining angle — fast off the mark, soft into lock, no dead stop
→ Soft-knee speed sensitivity: full lock at a standstill, vagueness only
  creeping in past ~120 km/h
→ Damped yaw assist (PD control, clamped D term)
→ A chase camera that leads the turn and stiffens while the wheel is turned

"Feels better" isn't a measurement, though. So the probe: headless, scripted
inputs, 10 Hz sampling of steer angle, yaw rate and tyre slip.
Wind-in: 9.8° → 27.0° with a decaying rate. Return: 27.0° → 0.000°.
Two clean exponential curves, zero jitter.

Second pass on the same build — photorealism:
→ Reworked Compatibility-safe terrain shader + 2K CC0 Poly Haven textures
→ Minimap re-baked from the terrain: biome colours, hillshading, cased
  roads, circular mask, compass
→ Two-layer sky (cirrus + puffy clouds with sun-scatter rim), horizon haze

A telemetry bot and a windowed "tour" mode (teleport to 4 stops, screenshot
each) verify it all. 8 km island, 30.9 km of road, 248 MB VRAM and 32-67 ms
CPU at 1080p on integrated graphics.

Repo + a playable Windows build + the full playtest report:
https://github.com/<OWNER>/open-world-drive

#GodotEngine #GameDev #IndieDev #VehiclePhysics #OpenWorld

---

## First comment

Playable Windows build + full playtest report (probe numbers, tour shots,
frame data): https://github.com/<OWNER>/open-world-drive