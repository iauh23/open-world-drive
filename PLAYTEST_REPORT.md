# Open-World Drive — Automated Playtest Report

**Run:** 150 s, 1500+ physics frames, 531 telemetry rows, 25 screenshots, 60+ events.
**Method:** temporary autoload bot (`tools/playtest/playtest_bot.gd`, gated on `OWD_PLAYTEST`)
injecting real input actions, driving pure-pursuit along the road centerline, logging
`telemetry.csv` / `events.csv` every 0.25 s. All findings cross-checked against
`scripts/vehicle/vehicle_body.gd`, `road_network.gd`, and the screenshots.

---

## TL;DR

| # | Severity | Finding |
|---|----------|---------|
| 1 | **Critical** | Gearbox engages **reverse at up to 156 km/h** (4× in one run) — the reverse gate and the downshift logic read the *forward velocity projection*, which collapses to ~0 mid-spin |
| 2 | **High** | **Gears 4–7 are dead code** — 3rd-gear upshift point (179 km/h) sits 0.9 % above the car's drag-limited top speed (177.8 km/h); the car is effectively a 3-speed |
| 3 | **High** | **Flip recovery is defeated by the throttle** — the 2.5 s roof-respawn timer resets whenever the car moves, so a roof-crawling car held at 2.9 m/s never respawns (10+ s on its roof) |
| 4 | Medium | **1st-gear torque snap causes 52 km/h rollovers** — a legitimate 3→2→1 downshift chain at ~50 km/h on a bank, then full throttle in 1st (12.1:1) breaks traction and the car tumbles |
| 5 | Medium | R→forward gate has **no speed bound** — re-engages 1st gear at 86 km/h (t=102, t=122) |
| 6 | Low | Reverse pedal coupling: in R the *brake* pedal drives and *throttle* brakes the wheels — brake+R = 9.2:1 "reverse throttle" |
| 7 | Low | Level design: the causeway at (2180, 2000) is a spin trap — all 4 phantom reverses and 2 cliff falls happened on the same 200 m of road |
| — | Info | Perf: avg 30 fps (21–40) on Iris Xe, 1.5 M tris, 204 draws, 314 ms background-terrain hitch |

## Finding status (2026-12-17)

What the 2026-12-16 fixes resolved, what was fixed since, and what still needs eyes:

| Finding | Status |
|---|---|
| 1. Phantom reverse at speed | **Fixed + verified** — zero R rows in the 150 s re-run; the 12-17 bot run also never saw a phantom R (the R it did hit at −137 km/h was the *spin* itself) |
| 2. Gears 4–7 dead | **Fixed (ratios rescaled) + verified** — 4 engages at 135.7 km/h, 5 at 185.0 km/h (both measured, 12-17); 6–7 need 330 km/h, dead by design. *See the formula correction in Bug 2* |
| 3. Roof-crawl defeats flip recovery | **Fixed** — hysteretic 2.5 s timer (no speed condition); re-verified: roof at t=120.55 → respawned by t=125 |
| 4. 52 km/h rollover from 3→1 | **Fixed (0.25 s shift torque cut) + verified** — no flip across the 12-17 cascade rows |
| 5. R→forward gate has no speed bound | **Fixed + verified** — `absf(speed_ms) < 4.0` guard; only low-speed 2→1/4→1 remain |
| 6. Reverse pedal coupling | **Documented** — convention noted in class header + both call sites; re-mapping is an option, not a bug |
| 7. Causeway spin trap | **Open (level design)** — the 12-17 bot spun there too; widening/guardrails still a candidate |
| RPM one-gear-taller anomaly | **Corrected** — not an anomaly: the report's check used the *target* gear's ratio; upshifts match `8000/(27.285 × current_ratio × 3.55)` exactly (1→2 at 50.3, 3→4 at 135.7, 4→5 at 185.0 km/h). See Bug 2 |
| Downshifts on the roof at 0–1 km/h | **Fixed** — downshift branch requires `up_direction.dot(Vector3.UP) > FLIP_RECOVER_DOT` |
| Sinks below sea level before respawn | **Fixed** — recovery fires below `sea_level − 0.5 m` |
| "Reset, no road index" after a flip | **Fixed** — last-known-good road index fallback in `_on_respawn` |
| Roof flips easy in the mountains | **Open** — suspension/stabiliser tuning candidate |
| Trees clip the chase camera | **Open** — camera collision or near-camera tree cull; needs a windowed F5 to confirm |
| Brake lights glow in daylight while accelerating | **Open** — verify emission is now scaled by `brake_input` |
| 2D steering wheel clipped at the corner | **Open** — verify the inset anchor visually |
| Weather/sky decoupling (dust under clear sky) | **Open** |
| Iris Xe forest perf (27 fps, 3.7 M tris) | **Open** — headless runs don't measure GPU; needs windowed/export testing |
| Run-1 window vanished after shot 07 | **Open** — process artifact; re-run with liveness polling |

---

## Bug 1 — Reverse at 156 km/h (the big one)

### The complete story, from telemetry (t = 21.6 → 24.0)

```
t=21.64  163.3 km/h  gear 3  steer 1.00  brake 1.00  on_road=FALSE  road_dist 4.2  yaw 126°
t=21.90  160.6 km/h  gear 3  rpm 4422 (tach)  yaw 91°   grounded 0
t=22.18  160.1 km/h  gear 1  rpm 1765               yaw 53°   ← 3→2→1 phantom chain
t=22.44  155.9 km/h  gear -1 rpm 6024               yaw 22°   ← REVERSE AT 156 km/h
t=22.71  143.3 km/h  gear -1  yaw -1°  (falling off causeway: y 2.0 → 0.6 → -1.0)
t=23.76  134.8 km/h  gear -1  yaw -144° (y = -5.7, road_dist 28.6)
t=24.03    2.9 km/h  gear 1   y 5.6  on_road  road_dist 0.0  ← RESPAWN (y < -6 gate)
```

The car leaves the narrow causeway mid-spin. `speed_ms = linear_velocity.dot(fwd)`
(**signed forward projection**, line 284) collapses toward 0 as yaw passes 90°.
Three code paths then fire in sequence, all reading that same collapsed value:

1. **Downshift** (line 367): `implied = _rpm_for_gear(gear)` → at 160 km/h actual but
   ~0° projection, implied rpm in 3rd reads ~0 < 2900 → 3→2, then 2→1, two 0.104 s steps.
2. **Reverse gate** (line 345): `brake_input > 0.6 and throttle < 0.1 and speed_ms < 1.6`
   — all true (the bot brakes off-road; the projection is ~0 mid-spin) → held 0.25 s → **R at 156 km/h**.
3. In R, the drive pedal is `brake_input` (line 426) with ratio 2.60 × 3.55 = **9.2:1** —
   the bot's brake pedal becomes a reverse throttle. The car decelerates hard *and*
   slides off the causeway, falls below y = −6, and `_check_recovery` (line 646) respawns it.

The event log's `-1 -> 1 @ 3 km/h` was **not** the R→forward gate — it was `respawn_at()`
(line 678) emitting `gear_changed`.

### All four occurrences in the 150 s run

| t | actual speed at R-engagement | outcome |
|---|------------------------------|---------|
| 22.44 | **156 km/h** | falls off causeway → respawn |
| 99.49 | **123 km/h** | R→1 gate re-engages at **86 km/h** (no speed bound, line 338) |
| 120.89 | **92 km/h** | R→1 gate re-engages at **86 km/h** |
| 139.69 | **141 km/h** | same causeway, same fall → respawn at 141.03 |

The t=81.24/81.78 pair (3→2 @ 80, 2→1 @ 56) is the *legitimate* version of the chain —
real deceleration. The bug is specifically **projection collapse at high speed**.

### Fix

```gdscript
# line 345 — gate reverse on ACTUAL speed, not the projection:
if gear == 1 and brake_input > 0.6 and throttle < 0.1 \
        and linear_velocity.length() < 1.6:

# line 338 — require the car to be actually (nearly) stopped to leave R:
if gear == -1 and throttle > 0.15 and speed_ms > -0.4 \
        and absf(speed_ms) < 4.0:

# lines 362-370 — don't trust the implied rpm while the car is sideways:
var aligned := absf(speed_ms) > 0.6 * linear_velocity.length()
...
elif gear > 1 and implied < shift_down_rpm and aligned:
    gear -= 1
```

(Upshifts are safe — a collapsed projection only *lowers* implied rpm, so it can never
phantom-upshift. Only the downshift and reverse gates need the alignment guard.)

---

## Bug 2 — Gears 4–7 never engage

Constants: `wheel_radius 0.35`, `final_drive 3.55`, `shift_up_rpm 8000`, redline 8500.
Implied rpm per m/s per gear: 1st = 331, 2nd = 221, **3rd = 161**, 4th = 124 … 7th = 69.

- 3rd-gear upshift point: 8000 / 160.8 = **49.75 m/s = 179.1 km/h**
- Car's drag-limited top speed: **177.8 km/h** (49.4 m/s) — telemetry at t=132.6:
  174.5 km/h, 3rd, 7807 rpm, throttle 0.00 (coasting at the wall)

The car misses its own 4th gear by **0.35 m/s (0.9 %)**. Gears 4–7 (ratios 1.28 → 0.71)
are never reached; theoretical 7th-gear redline is 445 km/h. The headline "177.8 km/h
despite the bot's 52 km/h target" is therefore *both* the bot's unit bug **and** the
game's true top speed — they coincidentally match at ~52 (m/s vs km/h).

> **Addendum (2026-12-17).** The per-gear rpm table and the 179.1 km/h figure were
> computed from the *pre-fix* 3rd-gear ratio. The 12-17 bot run's upshifts — 3→4 at
> **135.7 km/h** and 4→5 at **185.0 km/h** — match
> `8000 / (27.285 × current_gear_ratio × 3.55)` exactly. (An earlier correction of this
> report recomputed them with the *target* gear's ratio and concluded the formula was
> one gear off — it isn't; the report's own formula was always right, only its 3rd-gear
> ratio was stale.) With the rescaled ratios, gears 1–5 all engage; 6–7 are dead by
> design (5→6 needs 330 km/h, past the drag wall).

### Fix — two options

**One-line stopgap:** 3rd gear 1.66 → **1.85** puts the upshift at 160.6 km/h, below the
wall. Car gets a 4th; 5–7 stay dead.

**Proper rescale** (formula: `ratio = shift_up_rpm / (27.285 × v_upshift × final_drive)`),
targeting upshifts at 55 / 90 / 135 / 185 / 250 / 330 km/h:

```
gear_ratios = [5.40, 3.30, 2.20, 1.61, 1.19, 0.90, 0.72]
```

Gives a usable 1-2-3-4 with 5–7 as overdrive; 1st redline drops to 58 km/h (currently 92),
so also consider raising `shift_up_rpm` or shortening 1st slightly if launch feel matters.

---

## Bug 3 — Roof-crawl defeats flip recovery (t = 35 → 41+)

`_check_recovery` (line 636): `up.dot(UP) < 0.2 and linear_velocity.length() < 3.0`
→ 2.5 s timer → respawn. The car lands on its roof at 39.93 s moving 0.7 km/h — the
timer *should* fire by ~41 s. But the bot (and any player) holding throttle in 1st
creeps the car at 2.9–4.3 km/h, **hovering right at the 3.0 m/s reset boundary**, so the
timer resets over and over. Telemetry: 10+ seconds on the roof, `grounded 0/4` (wheel
rays pointing at the sky), throttle 1.00, road 15 m away.

The three flip *edges* (35.14 / 36.19 / 37.79) are the tumbling crossing the threshold
repeatedly — each one also zeroed the timer via the `else` branch.

### Fix — hysteresis: count while flipped, reset only when right-side-up

```gdscript
func _check_recovery(delta: float) -> void:
    var up_dot := global_transform.basis.y.dot(Vector3.UP)
    if up_dot < 0.2:
        _flip_timer += delta              # no speed condition — a roof-crawler still counts
        if _flip_timer > 2.5:
            _flip_timer = 0.0
            request_respawn.emit()
    elif up_dot > 0.5:
        _flip_timer = 0.0                 # only a genuinely upright car clears it
```

---

## Bug 4 — The 52 km/h rollover (t = 34.1 → 36.5)

```
34.09  126.4 km/h  3rd  steer -1  THROTTLE 1.00  grounded 0   ← cresting a hill, airborne
34.34  125.6       steer -1  brake 1.00  on_road=FALSE  yaw 173°
34.86  110.8       steer +1  yaw 96°   (sliding down a bank, y 5.8 → 8.4)
35.14   51.8 km/h  gear 1   rpm 2770   yaw 35°   ← 3→2→1 chain (legit: real decel) + FLIP
35.41→36.19  46→40 km/h  yaw oscillates 35→83→119→88→38  ← tumbling down the slope
36.48   25.6 km/h  rpm 951 (idle)  grounded 0  — on the roof, bot flooring 1st
```

The downshift chain itself was *correct* (110 → 52 km/h of real deceleration). The killer
is what follows: full throttle in **1st gear, 12.14:1 total ratio, on a sloped surface** —
2.06× the torque multiplication of 3rd, with `stability_assist` (0.45) doing nothing
because it only fights **yaw**, only when `grounded >= 3` (line 557). Rear tires break,
the car spins and rolls. Second rollover at t=65.40 is the same 3→1 @ 112 → flip pattern.

### Fix (tuning, pick one or more)

- **Traction cut during shifts:** `_drive_force_per_wheel` already returns 0 while
  `shift_timer > 0`, but 0.104 s is too short. On multi-gear jumps, use
  `shift_timer = maxf(shift_timer, 0.25)` so the torque actually lands after the tires settle.
- **Downshift limiting at low speed:** don't allow 3→1 below ~60 km/h unless the handbrake
  is applied (real sequential boxes don't throw a 3→1 at 50 km/h either).
- Optionally add a roll-axis damping term to the stability assist when `grounded >= 2`
  and `abs(yaw_rate)` is high.

---

## Bug 5 — R→forward gate has no speed bound

Line 338: `gear == -1 and throttle > 0.15 and speed_ms > -0.4`. At t=102.13 and 122.48
the car, still in R at **86 km/h** with the spin arrested (projection recovered), slams
back into 1st gear — implied 1st-gear rpm ~7900, then the bot's off-road brake drags it
to 2 km/h in 1.4 s. Fixed by the `absf(speed_ms) < 4.0` guard in Bug 1.

## Bug 6 — Reverse pedal coupling (low)

Line 426: `pedal = brake_input if gear < 1 else throttle`, and the wheel-brake side
(line 534) uses `brake_pedal = throttle` in R. Net effect: **S = reverse throttle,
W = reverse wheel brake** — but the *drive* pedal in R is the brake key, so holding
brake in R at speed = 9.2:1 reverse thrust (this is what stopped the 156 km/h car).
Coherent once you know the convention, but worth a comment or a re-mapping so R uses
throttle as a signed pedal.

---

## Bot artifacts (looked like bugs, weren't)

| Symptom | Explanation |
|---------|-------------|
| `3 -> 1` logged as one event | Bot polls gear at 0.25 s; the 3→2→1 chain takes 0.21 s (0.104 s × 2) → aliased into one line. The t=81 and t=139 chains were slow enough to log as two events |
| 177.8 km/h "despite 52 km/h cap" | **Bot unit bug:** `target_speed` is km/h (11–52) but compared against `linear_velocity.length()` in **m/s** → bot only braked above 52 *m/s* (187 km/h). Fix: `car.linear_velocity.length() * 3.6` |
| 25.6 % off-road | Pure pursuit at 160+ km/h on a narrow causeway; the bot's brake only engaged via the `off and speed > 20` (m/s) branch |
| 27 reverse rows in telemetry | The 4 phantom-R windows + roof-crawl creep |
| 3× "flip" events per rollover | Edge-triggered detector; the tumbling crossed the threshold 3× |
| `-1 -> 1 @ 3 km/h` | `respawn_at()` emitting `gear_changed`, not the gearbox |

## Level design note

**The causeway at (2180, 2000)** — narrow, water both sides (shot_002) — produced all
4 phantom reverses, 2 of the cliff falls (y −5.7 before respawn), and the t=139 spin.
Four separate high-speed excursions in 150 s on the same 200 m. Candidates: widen it,
add guardrail/catch geometry, or a rumble strip at the edges.

## Performance

Iris Xe (integrated), 1600×900, Compatibility renderer:
- **30 fps avg** (21–40 range); per-weather: Clear 35 / Overcast 30 / Rain 28 / Storm 29 / Dust 26 / Fog 33
- 1.49 M triangles, 204 draw calls, 85 chunks, 12 K props, 45 K instances peak
- One **314 ms background-terrain build hitch**; streaming otherwise healthy (pending ≤ 6)
- Weather is the main fps tax (−20 %); quality gating from the earlier fix is working

---

## Revert status

- `project.godot` — restored to committed state (`git checkout`; PlaytestBot autoload
  removed, the `physics_ticks_per_second=60` line Godot's rewrite had dropped is back)
- `playtest_bot.gd` + `.uid` — moved to `tools/playtest/` (outside the game, gitignored)
- Playtest data — `%TEMP%\opencode\playtest\` (telemetry.csv, events.csv, shot_000–024.png, stdout.log)
- Re-run recipe:
  ```powershell
  $env:OWD_PLAYTEST="1"; $env:OWD_PLAYTEST_SECONDS="150"; $env:OWD_PLAYTEST_OUT="<dir>"
  # re-register autoload in project.godot, or point the bot copy at the project
  tools\Godot_v4.8-stable_win64.exe --path "<inner project>" res://scenes/main.tscn
  ```
  (The console exe is a truncated 205 KB file — error 193. The editor exe only runs the
  project with a scene as **positional arg**, no `-e`.)
## Post-fix verification run (2026-12-16, 150 s, same bot)

Re-armed the bot as a 4th autoload and re-ran the identical 150 s route. Telemetry: 531 rows, 25 screenshots, no R gear ever engaged.

| Bug | Original evidence | Post-fix evidence |
|---|---|---|
| 1. Phantom R at speed | R engaged at 156/123/92/141 km/h on the causeway | zero R rows all run; max speed 180 km/h |
| 2. Gears 4-7 dead | 4 never engaged, topped out in 3 | 4 engages at 136-138 km/h (5+ need 185/250/330, past the ~180 km/h drag wall — by design) |
| 3. Roof-crawl | stuck on roof until manual reset | flip at t=120.55, on its roof 3x, respawned by t=125 and driving away from 1st |
| 4. 52 km/h rollover from 3->1 | torque snap rolled the car at 52 km/h | 4->3->2->1 cascades at 43/39/32 and 19/16/14 km/h, 0.25 s torque cut per shift, no flip |
| 5. R->forward gate | W out of R at 100+ km/h engaged 1st | only low-speed downshifts remain (2->1 at 3-5 km/h, 4->1 at 1.3 km/h — both legitimate) |
| 6. Reverse pedal coupling | convention undocumented | S=R-throttle / W=R-brake documented in class header + both call sites |

Bot reverted: playtest_bot.gd removed from the project, project.godot autoload restored. Only vehicle_body.gd remains modified.
## Steering feel rework (2026-12-16)

Forza-style smooth steering, all of it in `vehicle_body.gd` unless noted:

1. **Tyre relaxation length** - per-wheel first-order lag (`alpha_relaxed`, time constant
   `tyre_relaxation_length = 0.45` m) between the contact-patch slip angle and the Pacejka
   input; zeroed while airborne or below 0.35 m/s so it can't wind up at a standstill.
2. **Exponentially eased wheel** - `_update_steering` is no longer a constant-rate
   `move_toward`: rate is proportional to the remaining angle
   (`steer_windup_gain = 7.0 /s`, `steer_return_gain = 5.5 /s`) with per-direction floors
   (24 deg/s in, 16 deg/s out) and the old slew rates demoted to caps (return cap scaled by
   1 + 0.8*speed). A key press now eases into lock and a release unwinds with the same
   decay instead of stopping dead.
3. **Soft-knee lock curve** - speed falloff exponent 0.75 -> 1.35: full lock is held close
   to standstill and the drop-away only begins past half the 85 m/s reference.
4. **Chase-camera lead** (`chase_camera.gd`) - look point swings toward the turn inside
   (up to 0.55 m at full lock, gated by speed), low-passed with the rack; chase stiffness
   gets a +3.5/s boost while the wheel is turned.
5. **Damped yaw assist** - assist became PD on yaw error with a clamped D term
   (`ASSIST_YAW_DAMP = 0.10`, rate clamp +/-6 rad/s).
6. **F2 tuning rows** - tyre relaxation length, wind-in/return gains, and both caps.
7. `respawn_at` resets `_prev_yaw_err` and every wheel's `alpha_relaxed`.

### Probe verification (headless `--script`, 10 Hz sampling)

| Phase | Result |
|---|---|
| Wind-in (A @ ~56 km/h) | 9.8 -> 18.6 -> 23.2 -> 26.2 -> 27.2 -> settles 27.0 deg, rate decaying (exponential, not linear) |
| Return (release) | 27.0 -> 22.9 -> 19.6 -> ... -> 0.6 -> 0.1 -> 0.000 deg, clean decay, no dead stop |
| Opposite lock (D) | -19.2 -> -16.0 -> ... -> -0.3 -> 0.0 deg, same curve mirrored; sign convention A=+ / D=- holds |
| Lock vs speed | ~27 deg at 70 km/h (predicted 27.8 deg from the 1.35 curve) |
| Relaxation | `alpha_relaxed` lags the rack ~0.15 s and catches up; resets to 0 airborne/stopped |
| Yaw assist | yaw ramps 0.18 -> 1.24 rad/s smoothly, no jitter through either transition |

### Photorealism pass + tour

Windowed tour (`OWD_PLAYTEST_TOUR=1`, 4 road-fraction stops x 14 s settle) produced
shot_000-003: forest valley, coast (sand + ocean + distant range), two forest sections.
Circular minimap with bezel, compass N and orange chevron all render; cirrus + puffy
cloud layers and horizon haze visible; terrain biome colours read correctly.

Frame data from the HUD overlay at 1080p (Iris Xe, Compatibility): 156-249 draws,
655k-3.5M tris, 248 MB VRAM, 32-67 ms CPU (24-55 fps) - draw calls and VRAM are
comfortable; CPU frame time is the binding constraint.

### Revert status (steering pass)

- `playtest_bot.gd` + `.uid` and `probe.gd` removed from the project; `tools/playtest/playtest_bot.gd` already identical (tour version)
- `project.godot` autoload line removed (file matches HEAD again)
- Final headless boot: clean, no script errors, no bot
- Modified, uncommitted: `vehicle_body.gd`, `chase_camera.gd`, `tuning_menu.gd`, `hud.gd`,
  `terrain.gdshader`, `atmosphere.gdshader`, 9 terrain jpgs, terrain README

---

## Open findings (consolidated from the second playtest phase)

The findings below came from a later drive-bot phase (two 150 s runs, manual
keybd injection, plus a launch test of the standalone exe; Intel Iris Xe,
gl_compatibility, 1294×758). Items already resolved by the fixes above are not
repeated.

### Performance
- Avg **27 fps**, min 8, max 40 (531 samples). F3 overlay: cpu 62–128 ms/frame,
  **3.7 M triangles** at the forest end of the loop. The 18 fps hitch at
  t≈8.6–9.4 (run 1) and the 8 fps floor are the only per-run variance
  observed; everything else reproduced.
- Iris Xe + gl_compatibility is CPU-bound on draw calls. Levers, in order:
  triangle/instance count in the forest biome, chunk instance batching,
  far-terrain LOD. The Quality knob (added this pass) should be exercised
  with F2 to confirm it moves the needle.

### Gearbox
- **RPM one-gear-taller anomaly:** needle slope 87.6 rpm per km/h vs the other
  run's 142.6 — ratio **0.614 = 3.30/5.40**, exactly one gear, sustained over
  2.6 s of full throttle (a needle lag would only distort the transient).
  Both runs shifted 1→2 at implied 8000 rpm, so the auto-shift decision path
  is self-consistent. The only difference between the runs was the 18 fps
  hitch, so it may be hitch-coupled rather than deterministic. Repro: re-run
  the bot on the fixed build and watch the first launch.
- **Downshifts at 0–1 km/h while on the roof:** the auto-shift runs regardless
  of `grounded`/up-down state. Cosmetic but noisy — gate shift decisions on
  `grounded` and `up_direction.dot(Vector3.UP) > 0`.
  *Fixed after the report: the downshift branch now also requires
  `up_direction.dot(Vector3.UP) > FLIP_RECOVER_DOT`.*

### Vehicle / world
- **Roof flips are easy** (3 in one 150 s run, mountain area). The 2.5 s
  hysteretic flip recovery works, but the mountain shoulders catch the car and
  roll it. Suspension/stabiliser tuning candidate.
- **Car sinks below sea level off the causeway ends** before the `y < −6`
  respawn fires. A water-line trigger (respawn when `y < sea level + margin`
  while off-road) would fire earlier and look intentional.
  *Fixed after the report: the recovery check respawns once the body sinks
  below `sea_level − 0.5 m` (wired from `WorldSpec.sea_level`).*
- **"Reset, no road index":** the nearest-road lookup failed after a flip.
  Needs a fallback (last-known-good index or a coarse global search) so `R`
  never dead-ends.
  *Fixed after the report: `_on_respawn` remembers the last successful road
  hit and falls back to it before the spawn point.*
- **Trees clip the chase camera** in the forest biome. Camera collision or
  near-camera tree cull.

### Visual / HUD
- **Brake/tail lights at full glow in broad daylight** while *accelerating*:
  the rear light bar emits regardless of brake input. Scale emission by
  `brake_input` (keep a dim running-light base).
- **2D steering wheel is a quarter-arc clipped at the screen corner** (every
  screenshot, bottom-right). Inset the anchor so the full wheel is visible.
- **Weather cycles every ~15 s** at the demo pace. And a dust storm showed
  wind 35 m/s under a **clear blue sky**: the storm visuals and the sky state
  are not coupled.

### Process
- **Run-1 window vanished after shot 07** (handbrake + C) with no crash
  output. The second-half key injection (C cameras, T, F3, F2, R) never
  captured; needs a re-run with window-liveness polling.

## Release state (at consolidation)

| Artifact | Size | Notes |
| --- | --- | --- |
| `OpenWorldDrive-0.1.0-win64.zip` | 109 MB | the exe alone — playable release |
| source zip | 79 MB | repo mirror; PLAY.bat works from extraction |
| git | 12+ commits on `master` | initial commit → gearbox fix → export preset → playtest → photorealism + steering rework |

Exe launch test: window up in ~1 s, world build 277 ms (11930 road samples,
30.9 km, 9 chunks, 91249 far-terrain verts), 20 s of held W drove the car up
the causeway, stderr clean.

## Suggested next steps

1. Re-run the 150 s bot on the fixed build — settles the rpm anomaly
   (deterministic vs hitch-coupled).
2. Second-half key run (C/T/F3/F2/R) with liveness polling; covers the
   tuning menu and camera modes for the first time.
3. Perf pass on the forest biome (3.7 M tris) + Quality-knob check.
4. Small-fix batch: brake-light emission by input, 2D wheel inset,
   grounded/up-down gate on auto-shift, water-line respawn, camera-tree clip.

## 0–100 / top-speed bot run (2026-12-17)

A second, purpose-built bot (`tools/playtest/accel_bot.gd`, gated on `OWD_ACCEL`,
logged every 0.25 s to `accel.csv` + `stdout.log`) re-armed as a temporary autoload,
run headless from spawn: full throttle, no steering, no brakes. 7957 telemetry rows.

**Measured results:**

- **0–100 km/h: 2.66 s** (100 km/h = 27.8 m/s, reached at t = 2.66 s from the log).
- **195.9 km/h observed peak — but this is a crash speed, not the drag wall.** The
  CSV shows the peak at t = 10.49 s with on_road = 1, brake = 0, and rpm still
  *climbing*; two seconds later the car is at −137 km/h in 1st gear at 950 rpm —
  it spun, and the spin/respawn cycle repeats every ~16 s (the un-steered bot
  wanders off the road and flips on the causeway shoulders, the known
  "roof flips are easy" finding). The honest claim is therefore:
  *"0–100 in 2.66 s; 195.9 km/h before it spun."* 5th gear at the peak reads
  6181 rpm — nowhere near the 8000-rpm 5→6 shift (330 km/h), and the run never
  reaches the 150 s run's ~178 km/h "coasting at the wall" signature because the
  bot spins first.
- **Gearbox confirmation:** 1→2 at 50.3 km/h, 3→4 at 135.7, 4→5 at 185.0 — all
  match `8000 / (27.285 × current_ratio × 3.55)` (see the Bug 2 addendum). Gears
  1–5 engage; 6–7 are overdrive, dead by design.

**Re-arm recipe (headless, no window):**

```powershell
# 1. copy the bot into the inner project and register it as an autoload
Copy-Item tools\playtest\accel_bot.gd godot_openworld_drive\tools\accel_bot.gd
#    project.godot [autoload]: AccelBot="*res://tools/accel_bot.gd"
# 2. run
$env:OWD_ACCEL="1"; $env:OWD_ACCEL_OUT="<out dir>"
tools\Godot_v4.8-stable_win64.exe --headless --path godot_openworld_drive res://scenes/main.tscn
# 3. revert: delete the inner tools/ dir + the autoload line (file returns to HEAD)
```

Benign exit note: the run ends with a 10-instance leak warning and exit code 1 —
the bot's timers outlive the scene; no in-run errors.