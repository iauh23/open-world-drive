# LinkedIn post draft — Open World Drive

---

Shipped a full code-review + perf pass on my open-world driving game built in Godot 4.8, and then packaged it for release. A few things I'm happy with:

**The game**
An open-world driving sandbox: procedural terrain streamed in chunks, roads carved through it in real time, an ocean that wraps the map, a day/night cycle with weather and lightning, and a drivable car with RPM-driven gearbox feel. F2 opens a tuning menu that writes live to the vehicle config.

**The perf pass**
- Cut the far-terrain build from ~280 ms to ~264 ms (91k verts) and shrank the ocean plane from 7.5× to 2× the world size — no visible change, much less overdraw.
- Killed a per-tick audio-node leak (5 players now torn down properly in `_exit_tree()`).
- Gated all the expensive bits (glow, SSAO, GI, split shadows) behind Quality levels so it runs on an integrated GPU.
- Fixed a `chunk_of` floori bug that was silently misplacing chunks at negative grid coordinates.

**The architecture**
- 44 GDScript scripts, 7 custom shaders, zero addons after migrating off Terrain3D (58 MB of dead weight removed).
- Everything code-built: the 3D steering wheel, the tuning menu, even the brake-disc glow.
- gl_compatibility renderer throughout, so it doesn't crash on Intel Iris Xe.

**The release**
- Git: local repo, 94 files, one clean initial commit.
- Two zips: a standalone Windows .exe (pck embedded, one double-click to play) and a source/editor bundle with the Godot 4.8 editor included so you can open it and tweak.

Sometimes the most valuable work is the boring pass: the grep for magic numbers, the "why is this here" audit, the dead-addon removal. That's what made the difference.

#GodotEngine #GameDev #GDScript #OpenWorld #PerformanceOptimization

---

## Shorter variant (if you prefer a tighter post)

Spent the week doing a code-review + perf pass on my Godot 4.8 open-world driving game, then shipped it.

Highlights:
- Terrain chunk streaming now builds 91k verts in ~264 ms; ocean plane cut from 7.5× to 2× world size.
- Fixed a silent chunk-placement bug at negative coordinates and an audio-node leak that grew every drive.
- Removed Terrain3D (58 MB) — now zero addons, all code-built.
- Quality levels gate glow/SSAO/GI so it runs on integrated graphics.
- Shipped as a standalone .exe plus a source+editor bundle.

44 scripts, 7 shaders, one clean repo. The boring work — greps, audits, dead-code removal — is where the wins were.

#GodotEngine #GameDev #GDScript

---

## Suggested media
- Screenshot: driving shot with the 3D cockpit wheel visible, brake discs glowing.
- Optional second image: the F2 tuning menu over the world.
- Optional clip: 10–15 s drive through a weather shift (lightning flash) — the flash now copies the sun rotation, so it reads well on camera.