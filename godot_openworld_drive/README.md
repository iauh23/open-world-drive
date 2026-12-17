# Open World Drive — Godot project

This is the Godot 4 project folder. The project is opened from here, so press
**F5** in the editor or run `PLAY.bat` from the repository root.

**All documentation lives in the [root README](../README.md)** — controls,
architecture, world/vehicle tuning parameters, the road ↔ terrain integration,
performance notes and credits. The playtest record is in
[`PLAYTEST_REPORT.md`](../PLAYTEST_REPORT.md).

Layout, briefly:

```
project.godot        project configuration and autoloads (the only editor-authored file)
main.tscn            the minimal entry scene — one node; main.gd builds the world,
                     car, camera and HUD at runtime
scripts/             core, world, vehicle, camera, ui, audio (see root README)
shaders/             terrain, road, foliage, water, atmosphere
assets/              vehicle GLB + Poly Haven ground textures (each has its own README)
```

A road loop is generated from the seed at startup, the car is placed on it, and
the surrounding 9×9 chunks stream in over the first second. Nothing is saved to
disk: the whole world is a pure function of the seed.