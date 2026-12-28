# Development

## Layout

| Path | What it holds |
| --- | --- |
| `lua/smarter_suspension/math.lua` | Spring, damping and preload maths, and the split of the load over the wheels |
| `lua/smarter_suspension/motion.lua` | The motion model behind the menu's preview |
| `lua/smarter_suspension/ride.lua` | The driving simulator that scores a suspension over rough ground |
| `lua/smarter_suspension/tailor.lua` | The search for one vehicle's own suspension, and the limits it must keep |
| `lua/smarter_suspension/layout.lua`, `wheel_shape.lua` | Where generated wheels go, how big they are and how they are made |
| `lua/smarter_suspension/handling.lua` | Grip, steering, climbing and tipping |
| `lua/smarter_suspension/sv_core.lua` | The server side: reads the vehicle, plans, builds and removes |
| `lua/smarter_suspension/cl_fx.lua` | The client side: HUD, world overlay and menu drawing |
| `lua/smarter_suspension/lang/` | Spanish, Russian and Simplified Chinese |
| `lua/weapons/gmod_tool/stools/` | The toolgun mode and its menu |
| `tests/` | Offline tests, run on every push |
| `selftest/` | Physics tests that run inside a dedicated server |
| `tools/` | Art and Workshop scripts |

## Offline tests

They need only LuaJIT. Run every one from the repository's root:

```
for f in tests/*.lua; do luajit "$f" || break; done
```

- `luajit tests/test_copies.lua` checks that warning.
- `luajit tests/test_math.lua` checks the maths.
- `luajit tests/test_motion.lua` checks the motion preview model against closed-form answers.
- `luajit tests/test_fx_smoke.lua` runs every client draw path against a strict stub of the GMod API.
- `luajit tests/test_stool_panel.lua` checks both menus (simple and advanced) and the switch between them.
- `luajit tests/test_plan_simple.lua` runs the server plan in both modes on stand-in entities.
- `luajit tests/test_tailor.lua` searches a suspension for three very different vehicles and checks every limit it must keep.
- `luajit tests/test_tailor_fleet.lua` does the same through the tool's own planning on fifteen odd vehicles.
- `luajit tests/test_any_vehicle.lua` plans fifteen odd vehicles (weight off centre, tilted and turned
  baseplates, raised sprockets, a trike, 30 kg to 40 t) and presses Build on stand-ins: tuned in the background, swapped in
  when the vehicle stands still, undone, built again, two players at once.
- `luajit tests/test_wheel_cap.lua` checks the server wheel cap (`smarter_suspension_max_wheels`).
- `luajit tests/test_combinations.lua` plans every menu and slider extreme on six vehicles and checks values and warnings.
- `luajit tests/test_hostile.lua` feeds the plan and the dupe mass data values no slider can send.
- `luajit tests/test_abuse.lua` checks the Build and Remove rate limit and the ownership check.
- `luajit tests/test_lang.lua` checks every sentence the code can show has an entry in every language (Spanish, Russian, Chinese) that keeps its numbers.
  Translations live in `lua/smarter_suspension/lang/`: each file maps an English sentence, with its numbers written
  `{1}`, `{2}`..., to the translation. To add a language, add a file there, a line in `lang.lua` and an `AddCSLuaFile` line in
  `lua/autorun/smarter_suspension.lua`.
- `luajit tests/test_generate.lua` checks generated wheels: the layout's sizes and positions, the hull frame, that the
  preview plans exactly what Build makes, spawning, replacing old wheels, the prop limit and cleanup on failure.
- `luajit tests/test_handling.lua` checks the handling maths against cases worked by hand: grip the same for any wheel
  count, a track's 2B/L steering, two wheels at the ends at half of it, climbing, turns at speed, tipping first.
- `luajit tests/test_net.lua` checks the preview survives the trip to the client field for field (no `net.WriteTable`),
  and who may use the tool on whose props (CAMI, `smarter_suspension_access`, CPPI, the prop's creator).
- `luajit tests/test_docs.lua` checks what the guide and the Workshop page claim against the code, and every link in these pages.

## Physics tests on a server

- `selftest/zz_ss_selftest` holds physics self-tests for a dedicated server. They only run when the server's
  `data/ss_selftest/` folder holds a marker file (`run.txt`, `run_drive.txt`, `run_pivot.txt`, `run_steer.txt`,
  `run_wheels.txt`, `run_drift.txt`, `run_mass.txt`, `run_pace.txt`, `run_lean.txt`, `run_heavy.txt`, `run_stiff.txt`,
  `run_springcost.txt`, `run_gen.txt`, `run_grip.txt`, `run_friction.txt`, `run_any.txt`, `run_player.txt` or `run_axis.txt`; one at a time, since each clears the map's props), so the folder is safe to leave installed. `run_steer.txt` (content `1`, `2` or `3`) measures how
  far a tracked rig keeps turning after the steering is released, across bias, firmness, weight position and the
  simple menu. `run_wheels.txt` checks the Wheels choices (linked sides spin together and drive from the hub, car
  wheels keep the builder's own constraints) and live rebuilds. `run_drift.txt` measures the hull's pitch at rest with
  a travel angle, with and without touching wheels. `run_mass.txt` checks the Wheel mass ratio (masses set, level
  settle, undo restores them, stock and AdvDupe2 pastes keep them). `run_pace.txt` times real constraint creation and
  checks paced builds (one click for a small tank, a 24-wheel tank over a few ticks, builds sharing a tick, a rebuild
  mid-build, and the paced tank settling level). `run_lean.txt` tilts gravity sideways by 0.3 g and compares each
  tank's steady lean with the motion model, for heavy and light wheels. `run_heavy.txt` builds a tank with a physical
  turret (turned four ways, tilt against the model) and one with wheels axled to welded side plates (axles freed,
  wheels move). `run_stiff.txt` measures delivered spring stiffness (the 50000 per Elastic cap, springs side by side)
  and the stability guard on light hulls. `run_springcost.txt` times the physics step and counts edicts with 1 to 24
  springs a wheel. `run_gen.txt` generates wheels on hulls frozen 400 units up, drops them and checks each rests at its
  Hull height, level, every wheel on the ground; then a set count and height, dupes keeping a wheel's size and mass,
  one undo removing everything, and building again replacing the wheels; a top-heavy hull (1500 kg block on the plate)
  and the plain one are shoved sideways at 400 units/s and must slide, not roll. `run_player.txt` gives a bot the real tool gun and real
  key presses, follows the instructions and then makes a new player's mistakes, and checks each is answered. It also waits for
  the background tuning and measures how far the swap moves the hull. `run_any.txt` builds and
  drives six odd vehicles (turned and pitched baseplates, weight off centre, raised wheels) and checks they rest as
  built and roll straight. `run_grip.txt` slides blocks of tyre
  materials on the map's ground and measures their friction against the product, smaller and mean of the two
  surfaces; handling.lua uses what it measured. `run_friction.txt` is the full experiment: eight tyre materials
  (friction 0.1 to 3) on five ground materials (0.1 to 1), drag and damping off, a line fitted to each whole
  slowdown, with a frictionless control ground, two speeds, two masses and a sphere held from rolling.

## Working on it

- **Developing while subscribed:** keep the Workshop subscription, but untick Smarter Suspension in Garry's Mod's
  Addons menu (it lands in `cfg/addonnomount.txt` as `"3849234832" "1"`) and put your checkout in
  `garrysmod/addons/smarter_suspension`. Only the checkout loads. With both loaded, each file comes from whichever
  copy the engine picks, so the addon warns in the console.
- `python tools/make_art.py` redraws every image and animation in `docs/images` (needs Pillow, Trebuchet MS and
  LuaJIT; the animations run the tool's own `motion.lua`).
- [`DESIGN.md`](DESIGN.md) lists the visual rules.
- Publishing a GitHub release also uploads the addon to the Steam Workshop ([`.github/workflows/workshop.yml`](../.github/workflows/workshop.yml));
  setup and manual runs in [`.github/WORKSHOP.md`](../.github/WORKSHOP.md).
