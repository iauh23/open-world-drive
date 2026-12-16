# Open World Drive — Playtest Findings & Release Report

Method: two 150 s drive-bot runs (`OWD_PLAYTEST=1`, pure-pursuit on the road
centreline, 0.25 s telemetry, 25 shots each) from the editor, plus manual
keybd_event injection (W/A/D/Space/C), plus a launch test of the final
standalone exe. Hardware: Intel Iris Xe, renderer gl_compatibility (OpenGL
3.3), window 1294×758.

Artifacts: `telemetry.csv` + `events.csv` + shots per run; gearbox events
cross-checked against yaw rate, `grounded`, and `on_road`.

## Release state

| Artifact | Size | Notes |
| --- | --- | --- |
| `export\OpenWorldDrive.exe` | 180 MB | single exe, pck embedded, gl_compatibility |
| `OpenWorldDrive-v1.0-win64.zip` | 109 MB | the exe alone — playable release |
| `OpenWorldDrive-v1.0-source.zip` | 79 MB | repo mirror; PLAY.bat works from extraction |
| git | 3 commits on `master` | `0665aff` review pass · `2f523d1` export preset · `92918ac` gearbox fix |

Exe launch test: window up in ~1 s, world build 277 ms (11930 road samples,
30.9 km, 9 chunks, 91249 far-terrain verts), 20 s of held W drove the car up
the causeway, stderr clean.

## Fixed during the playtest phase

1. **Reverse engaged at 92–163 km/h — four times** (run 1, t≈22/99/121/139).
   Every episode: off-road, airborne, yaw sweeping hundreds of degrees,
   brakes held. `speed_ms` is the signed dot with the car's forward axis, so
   it collapses toward zero mid-spin and the gate `absf(speed_ms) < 1.6`
   passed at full speed. The downshift path already had an alignment
   honesty check; both reverse gates now also require
   `linear_velocity.length() < REVERSE_TOTAL_SPEED_MAX (4.0)`. → `92918ac`.
2. **Export failed twice** — second cause was `export\` not existing
   ("Prepare Template: The given export path doesn't exist"). Directory
   created; export exits 0.
3. **Run-1 late upshift explained** (see anomaly below): the 91-vs-56 km/h
   1→2 shift was not a gearbox decision bug — both runs shifted at implied
   8000 rpm. The rpm *mapping* was one gear taller in run 1.

## Open findings (what is wrong, what can be fixed)

### Performance — the big one
- Avg **27 fps**, min 8, max 40 (run 2, 531 samples). F3 overlay:
  cpu 62–128 ms/frame, **3.7 M triangles** at the forest end of the loop.
- The 18 fps hitch at t≈8.6–9.4 (run 1) and the 8 fps floor are the only
  per-run variance observed; everything else reproduced.
- Iris Xe + gl_compatibility is CPU-bound on draw calls. Levers, in order:
  triangle/instance count in the forest biome, chunk instance batching,
  far-terrain LOD. The Quality knob (added this pass) should be exercised
  with F2 to confirm it moves the needle.

### Gearbox
- **RPM one-gear-taller anomaly (run 1):** needle slope 87.6 rpm per km/h
  vs run 2's 142.6 — ratio **0.614 = 3.30/5.40**, exactly one gear. The
  slope was sustained over 2.6 s of full-throttle acceleration (a needle
  *lag* would only distort the transient), so run 1's speed→rpm mapping was
  reading a second-gear-equivalent slope while the gear column said 1.
  Both runs shifted 1→2 at implied 8000, so the auto-shift decision path is
  self-consistent. Only difference between runs: run 1's 18 fps hitch at
  t≈8.6–9.4. **Repro check:** re-run the bot on the fixed build and watch
  the first launch; if the late shift returns it is deterministic, if not it
  is hitch-coupled.
- **Downshifts at 0–1 km/h while on the roof** (run 2, t≈120.5–122.7,
  4→3→2→1): the auto-shift runs regardless of `grounded`/up-down state.
  Cosmetic but noisy — gate shift decisions on `grounded` and
  `up_direction.dot(Vector3.UP) > 0`.

### Vehicle / world
- **Roof flips are easy** — 3 in run 2 (mountain area), 2 in run 1. The 2.5 s
  hysteretic flip recovery works, but the mountain shoulders catch the car
  and roll it. Suspension/stabiliser tuning candidate.
- **Car sinks below sea level off the causeway ends** before the `y < −6`
  respawn fires (run 1: y −5.7 at t=23.8, respawn at 1.3 km/h). The rule is
  correct; a water-line trigger (respawn when y < sea level + margin while
  off-road) would fire earlier and look intentional.
- **"reset, no road index" ×2** (run 1, t=125.2): the nearest-road lookup
  failed after a flip. Needs a fallback (last-known-good index or a coarse
  global search) so `R` never dead-ends.
- **Trees clip the chase camera** in the forest biome (run 2 shot_024, the
  108 m-elevation road — note the y=108.9 ending is a *legitimate* mountain
  road, not a respawn glitch). Camera collision or near-camera tree cull.

### Visual / HUD
- **Brake/tail lights at full glow in broad daylight** while *accelerating*
  (exe launch test, run 2 shot_019): the rear light bar emits regardless of
  brake input. Scale emission by `brake_input` (and keep a dim running-light
  base) — currently it reads as brake-lighting at full throttle.
- **2D steering wheel is a quarter-arc clipped at the screen corner**
  (every screenshot, bottom-right). Inset the anchor so the full wheel is
  visible.
- **Weather cycles every ~15 s** in both 150 s runs — a full cycle in 25 s
  of driving is a demo pace, not a weather system. And the dust storm at
  t≈120 shows wind 35 m/s under a **clear blue sky**: the storm visuals and
  the sky state are not coupled.

### Process
- **Run-1 window vanished after shot 07** (handbrake + C) with no crash
  output on stdout/stderr. Shots 08–15 (C cameras, T, F3, F2, R) never
  captured. Needs the second-half key-injection re-run with a window-liveness
  poll to see whether the C cinematic camera or the manual phase kills it.

## Suggested next steps

1. Re-run the 150 s bot on the fixed build — verifies the reverse gate and
   settles the rpm anomaly (deterministic vs hitch-coupled).
2. Second-half key run (C/T/F3/F2/R) with liveness polling; covers the
   tuning menu and camera modes for the first time.
3. Perf pass on the forest biome (3.7 M tris) + Quality-knob check.
4. Small-fix batch: brake-light emission by input, 2D wheel inset,
   grounded/up-down gate on auto-shift, water-line respawn, camera-tree clip.