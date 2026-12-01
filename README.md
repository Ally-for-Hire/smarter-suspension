<p align="center">
  <img src="docs/images/banner.png" alt="Smarter Suspension" width="100%">
</p>

<p align="center">
  <a href="#install"><b>INSTALL</b></a> &nbsp;·&nbsp;
  <a href="#how-to-use"><b>HOW TO USE</b></a> &nbsp;·&nbsp;
  <a href="#settings"><b>SETTINGS</b></a> &nbsp;·&nbsp;
  <a href="#tuning"><b>TUNING</b></a> &nbsp;·&nbsp;
  <a href="#troubleshooting"><b>TROUBLESHOOTING</b></a> &nbsp;·&nbsp;
  <a href="../../releases/latest"><b>DOWNLOAD</b></a>
</p>

**Smarter Suspension** is a Garry's Mod toolgun mode. Put your wheels exactly where you want them, click the
baseplate, click the wheels, and deploy. The tool reads the real masses of your contraption and builds a level,
damped suspension that holds that exact ride height, with the minimum number of constraints.

It looks and sounds like it shipped with Half-Life 2: HEV amber, rounded black HUD boxes, weapon-select slots,
corner brackets and the stock suit sounds. No custom content, nothing to download for players.

<p align="center">
  <img src="docs/images/ingame-brackets.png" alt="In game: HEV corner brackets on a tank's wheels and baseplate" width="70%"><br>
  <sub>In game: the selected baseplate (BASE) and numbered wheels, framed by their real shape.</sub>
</p>

## Features

- **Reads real masses.** Everything physically constrained to the baseplate counts; parented props are ignored
  (they carry no physical weight). Each wheel's load is split around the true centre of mass.
- **Holds your ride height.** Springs are preloaded so the hull settles where you built it, level.
- **Four constraints per wheel.** One axle bearing, two locating arms, one spring. Optional bump stop and droop
  ropes. Rebuilding replaces the old links between that wheel and the baseplate.
- **Stable by design.** Automatic damping is capped below the point where VPhysics starts to shake light wheels,
  and the HUD tells you when that happens.
- **Shows, not tells.** Corner brackets on what you selected, a gravity-gun beam per spring, and the rest of a
  wheel's geometry only when you aim at it. Numbers live in one card beside the crosshair.
- **AdvDupe2 safe.** Axles and preload survive copying and pasting, rotated pastes included.
- **Works with ACF.** ACF baseplates are fine as the baseplate.

## Install

<p align="center"><img src="docs/images/install.png" alt="Install path" width="90%"></p>

1. Download `smarter_suspension.zip` from the [latest release](../../releases/latest).
2. Open your Garry's Mod addons folder:
   `Steam\steamapps\common\GarrysMod\garrysmod\addons\`
   (Steam: right click Garry's Mod > Manage > Browse local files, then open `garrysmod\addons`.)
3. Extract the zip there. You should end up with
   `addons\smarter_suspension\addon.json` and `addons\smarter_suspension\lua\`.
   If you get `addons\smarter_suspension\smarter_suspension\...`, move the inner folder up one level.
4. Restart Garry's Mod. The tool is under **Spawn menu > Tools > Constraints > Smarter Suspension**.

**With git** (easy updates with `git pull`):

```
cd "C:\Program Files (x86)\Steam\steamapps\common\GarrysMod\garrysmod\addons"
git clone https://github.com/Ally-for-Hire/smarter-suspension.git smarter_suspension
```

Keep the folder name lowercase with no spaces. The clone also contains `tests`, `tools` and `docs`; Garry's Mod
ignores them.

**Servers:** install it on the server only. Players receive the Lua automatically; there are no models,
materials or sounds to download (everything used is stock Half-Life 2).

**Update:** replace the folder with the new release (or `git pull`). **Uninstall:** delete the folder.

## How to use

<p align="center"><img src="docs/images/steps.png" alt="How to use: baseplate, wheels, deploy" width="100%"></p>

1. **Place the wheels exactly where you want them.** That position is the ride height the suspension will hold.
2. **Right click** the baseplate (the hull).
3. **Left click** every wheel, two or more. Click a wheel again to deselect it.
4. **E + right click** to deploy (or press **Build suspension** in the tool menu).

| Input | Action |
| --- | --- |
| Right click | Select the baseplate |
| Left click | Select or deselect a wheel |
| E + right click | Build the suspension |
| Reload | Clear the selection |
| E + reload | Remove the suspension from the selected wheels |

Aim at a wheel or its spring to see the rest of what will be built and read its numbers (stiffness, damping,
preload, carried mass, bounce rate). Aim at the baseplate to see the centre of mass the loads are split around.

## What it builds

<p align="center"><img src="docs/images/physics.png" alt="What each wheel gets" width="100%"></p>

| Constraint (per wheel) | Purpose |
| --- | --- |
| AdvBallsocket, rotation only | the wheel spins about its axle and nothing else |
| 2 rigid ropes (1000 long by default) | hold the wheel in place but let it travel along the spring |
| Elastic along the travel axis | spring and damper, preloaded to your ride height |
| Rope (optional) | bump stop |
| Rope (optional) | droop limit |

The maths: each wheel's load is the least-norm split that balances the total weight and both moments about the
sprung centre of mass. Spring `k = m (2 pi f)^2`, damping `c = 2 zeta sqrt(k m)`, preload
`load cos(angle) / k + ride offset`.

## Settings

All settings are in the tool menu, which has a live side-view preview of one wheel bouncing on your current
settings. Right click any slider to reset it.

| Setting | Default | What it does |
| --- | --- | --- |
| **Ride** | | |
| Bounce frequency (Hz) | 1.5 | Lower is softer and floatier, higher is firmer with less lean |
| Damping ratio | 0.7 | 0.7 settles a bump in about one bounce |
| Relative damping | 1.0 | Extra damping of all relative wheel and hull motion |
| Front stiffness bias | 0 | + stiffens the front and softens the rear; the hull stays level either way |
| Equal spring constants | off | Off: every wheel bounces at the same rate. On: same constant everywhere |
| **Geometry** | | |
| Travel angle | 0 | Wheels move backwards as they rise, like trailing arms |
| Set travel angle from bump height | off | Derives the angle from the bump height and wheel radius |
| Design bump height | 12 | Bump the angle is designed for |
| Wheel radius | 0 (auto) | Override the measured radius |
| Ride height offset | 0 | Raise (+) or lower (-) the hull from where you built it |
| Arm length | 1000 | Length of the invisible locating ropes; longer gives straighter travel |
| Spring length | 100 | Length of the spring constraint |
| Flip front / Swap axes | off | Fix the direction if the tool reads the hull sideways or backwards |
| No-collide wheels with baseplate | on | |
| **Travel limits** | | |
| Bump stop | 0 (off) | Maximum up travel, adds one rope per wheel |
| Cap up travel at the mass centre | off | |
| Droop | 0 (off) | Maximum down travel, adds one rope per wheel |
| **Manual overrides** | | Spring constant, damping and preload for all wheels (0 or -1 = automatic) |
| **Display** | | Lines, aim card, ghost wheels, sounds, Half-Life crosshair, HUD size |

## Tuning

- **Start with the defaults** (1.5 Hz, 0.7). Most tanks are happy between 1.3 and 2.0 Hz.
- **Leans too much in turns or feels like a car:** raise the bounce frequency (try 2.0 Hz).
- **Crashes over bumps:** lower the frequency, or add a bump stop.
- **Rocks back and forth after a bump:** raise the damping ratio toward 0.7.
- **"Damper limited" on the HUD:** your wheels are too light for the damping you asked for. VPhysics shakes a
  wheel once its damping passes roughly `0.8 x wheel mass x tickrate`, so the tool caps it at 0.62 of that. Use
  heavier wheels or a lower damping ratio. Manual damping overrides are not capped.
- **Pitches nose-up or nose-down at rest with a travel angle:** a known limit, about 0.08 degrees of tilt per degree
  of travel angle. Vertical travel (the default) is level.

## Dupes

Axles and preload depend on the pose the constraints were made in. The tool records it, and **AdvDupe2** restores
it on paste, rotated pastes included. The stock GMod duplicator does not, so use AdvDupe2.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| The tool is not in the menu | Check the folder is `addons/smarter_suspension/lua/...`, not nested twice, then restart |
| "wheel(s) roll about an axis ... off the axle line" | The wheel is rotated so it does not roll along the hull. Re-angle it and rebuild |
| "damper(s) limited to stay stable on light wheels" | See [Tuning](#tuning): heavier wheels or a lower damping ratio |
| "Centre of mass is outside the wheels" | Some wheels would lift. Move wheels outward or move weight inward |
| "Preload is close to the spring length" | Raise Spring length in Geometry |
| Hull sits lower than built | Something heavy was added after building. Rebuild (E + right click again) |
| Wheels shake | Lower the damping ratio, or make the wheels heavier |
| Hull is light but sags anyway | Parented props weigh nothing physically; welded ones do. The HUD shows the mass it read |

## Development

- `luajit tests/test_math.lua` checks the maths (80 checks).
- `luajit tests/test_fx_smoke.lua` runs every client draw path against a strict stub of the GMod API.
- `selftest/zz_ss_selftest` holds physics self-tests for a dedicated server. They only run when the server's
  `data/ss_selftest/` folder holds a marker file (`run.txt`, `run_drive.txt` or `run_pivot.txt`), so the folder
  is safe to leave installed.
- `python tools/make_art.py` redraws every image in `docs/images` (needs Pillow and Trebuchet MS).
- [`DESIGN.md`](DESIGN.md) lists the visual rules.

## License

[MIT](LICENSE)
