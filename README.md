<p align="center">
  <img src="docs/images/banner.gif" alt="Smarter Suspension: a tank rolling over a bump on the default settings" width="100%">
</p>

<p align="center">
  <a href="https://github.com/Ally-for-Hire/smarter-suspension/actions/workflows/tests.yml"><img src="https://github.com/Ally-for-Hire/smarter-suspension/actions/workflows/tests.yml/badge.svg" alt="Tests"></a>
  <a href="https://github.com/Ally-for-Hire/smarter-suspension/releases/latest"><img src="https://img.shields.io/github/v/release/Ally-for-Hire/smarter-suspension" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/Ally-for-Hire/smarter-suspension" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://steamcommunity.com/sharedfiles/filedetails/?id=3849234832"><b>Steam Workshop</b></a> &nbsp;·&nbsp;
  <a href="docs/GUIDE.md"><b>Player guide</b></a> &nbsp;·&nbsp;
  <a href="docs/DEVELOPMENT.md"><b>Development</b></a> &nbsp;·&nbsp;
  <a href="CHANGELOG.md"><b>Changelog</b></a>
</p>

**Smarter Suspension** is a Garry's Mod tool that builds a working suspension for any vehicle a player makes. It reads the
vehicle's real masses, works out every spring, damper and arm, and shows how the vehicle will drive before anything is built.

Shift + right click a vehicle, then right click it again: the tool makes the wheels and holds the hull level at the height
shown. A plain right click uses wheels the player already placed.

<p align="center">
  <img src="docs/images/ingame.gif" alt="In game: building the suspension on a six-wheel tank, then driving and turning it" width="80%">
</p>

## What it does

- **Two clicks to a level, damped suspension**, with the player's own wheels or wheels the tool makes.
- **A live preview** of the vehicle going over a bump, through a hard turn and into a hard stop, on the settings being dragged.
- **A few sliders for a new player**, and every setting behind one tick box for an expert.
- **A suspension worked out for one vehicle, behind the scenes.** Build works at once; in the background the tool test drives several
  hundred layouts and swaps the best one in while the vehicle stands still. Firmness and Steady in reverse then choose between the
  good ones, without another search.
- **Plain game constraints.** Nothing keeps running on the server after a build. With the player's own wheels, a finished vehicle
  also works on servers without the tool.
- **English, Spanish, Russian and Simplified Chinese.**

<p align="center">
  <img src="docs/images/ride.gif" alt="The same baseplate over the same bumps: on ordinary springs it leaves the ground, on the tuned suspension the hull stays level while the wheels follow the bumps" width="100%"><br>
  <sub>Recorded in the game: one 1200 kg baseplate on ordinary springs and on the suspension the tool worked out for it.</sub>
</p>

## How it works

```mermaid
flowchart LR
    M["Read masses,<br>balance and wheels"] --> S["Solve springs<br>and damping"] --> P["Preview<br>in the menu"] --> B["Build ropes,<br>springs and bearings"] --> T["Search with a driving<br>simulator, then swap"]
```

- **Springs come from the vehicle.** Each wheel's load is solved from the total weight and the balance point. Stiffness
  comes from how far the hull may lean in a hard turn, and preload keeps the hull at the height it was built.
- **The physics step is a hard limit.** The game's engine moves in steps of about 15 ms, and a spring or damper too strong for
  one step shakes the vehicle apart. The tool knows that limit exactly, proved for any number of wheels and matched by the game to
  three digits, so it can use 2.6 times the damping it used to and still stay under it.
- **The search drives before it swaps.** A simulator written in plain Lua runs each layout over bumps, obstacles and hills,
  forwards and in reverse. Layouts that would shake, collapse, lean far or fall over are thrown out.
- **The simulator is checked against the game.** Over 778 recorded drives of four vehicles on a dedicated server its
  figure for the hull's rotation followed the real one with a correlation of 0.95, within 1% on average and 15% off per drive.
- **Big builds do not freeze the server.** Building and searching are spread over many ticks, each with a small time budget.

### Measured in the game

Four player-built vehicles, driven over rows of bumps 8 to 40 units high on gm_genesis, on a dedicated server, at up to 300 units/s
and Firmness 50. The number is how fast the hull rotates, in degrees per second (root mean square), on the eight rows that every
version got over: lower is steadier.

| Vehicle | As its player saved it | Ordinary springs | **Tuned** | Wheels the tool makes | **The same, tuned** |
| --- | --- | --- | --- | --- | --- |
| 1 | 19.7 | 25.8 | **19.2** | 52.3 | **29.6** |
| 2 | 41.4 | 50.3 | **38.3** | 44.6 | **29.4** |
| 3 | 31.0 | 36.0 | **23.5** | 58.4 | **37.6** |
| 4 | **29.2** | 35.1 | 30.5 | 58.5 | **35.8** |
| Rows passed, of 48 | 42 | 46 | 45 | 32 | 39 |

These were driven with **Stand still on flat ground** off. The calm costs some pace: tuned vehicles crossed the bumps up to 20% slower than on ordinary springs. Vehicle 4 stands on very
small wheels, and there the suspension its player saved is still a little better.

Six old tanks with heavy guns on an axis gave a result on the same map, gun forward and gun sideways. Four shook 20 to 46% less
once tuned; two gained nothing.

**Level like a plain Axis, calm over bumps.** An Axis on every wheel is the most level suspension on flat ground, and the roughest off it.
With **Stand still on flat ground** on (the default), the tool squeezes each spring past the load it carries, against a second spring that
stops the wheel at its built height. Nothing moves until a push beats the squeeze; over a bump one wheel gives way and the others hold
the hull. The same four vehicles on flat ground, the most the hull tipped in degrees:

| | Plain Axis | **Stand still on** | Off |
| --- | --- | --- | --- |
| Driving straight | 0.00 to 0.01 | **0.00 to 0.03** | 0.02 to 0.11 |
| Weaving hard | 0.05 to 0.11 | **0.10 to 0.30** | 0.38 to 0.65 |
| Braking | 0.03 to 0.08 | **0.07 to 0.26** | 0.20 to 0.64 |

Over the bumps that both got across they shook 25 to 43% less than on the Axis, and got stuck less often. Off is calmer still over bumps
for most vehicles. Hulls of 12 tons and more on light wheels ride the same either way: there the squeezed springs dipped more under braking,
so the tool does not use them. At Firmness 50 it uses them on three of these four; the fourth leans too far on them there, and gets them
at a lower Firmness.

Against a plain Axis on each wheel, on eight of the rows, two light hulls shook 42 to 51% less once tuned (Stand still off) and two heavy old tanks
15 to 19% less. Very light wheels do soften an Axis, but only where it also leans: at 1/64 of the weight they carry, three of four hulls
leaned 7 to 10 degrees in a hard turn and got stuck on some rows.

## Tests

Every push runs the offline tests on GitHub, and a release cannot reach the Steam Workshop unless they pass. They cover the
maths against cases worked by hand, every menu setting at its extremes, hostile input, ownership checks, network messages,
translations and the claims in these documents. A second set runs inside a dedicated server and measures the real physics.
[Development](docs/DEVELOPMENT.md) lists them all.

```
luajit tests/test_math.lua
```

## Install

Subscribe on the [Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3849234832), or download the
[latest release](https://github.com/Ally-for-Hire/smarter-suspension/releases/latest) into `garrysmod/addons`. The tool is under
**Spawn menu > Tools > Constraints > Smarter Suspension**. The [player guide](docs/GUIDE.md) covers every setting,
[tuning](docs/GUIDE.md#tuning), [server options](docs/GUIDE.md#server-owners) and [troubleshooting](docs/GUIDE.md#troubleshooting).

## How it was made

I design this tool and test it in game on my own tanks. The code is written with Claude, an AI coding helper, working to my direction. Every release must pass the automated tests on GitHub before it can upload to the Steam Workshop, and physics changes are measured on a dedicated server first. If something breaks, open an issue or comment on the Workshop page and I'll fix it.

## License

[MIT](LICENSE)
