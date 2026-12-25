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
- **Three sliders for a new player**, and every setting behind one tick box for an expert.
- **A suspension worked out for one vehicle.** One button searches several hundred layouts for the one that keeps the
  hull and its gun steadiest over rough ground.
- **Plain game constraints.** Nothing keeps running on the server after a build. With the player's own wheels, a finished vehicle
  also works on servers without the tool.
- **English, Spanish, Russian and Simplified Chinese.**

<p align="center">
  <img src="docs/images/compare.gif" alt="The same tank on soft, default and firm settings, over a bump, in a hard turn and in a hard stop" width="100%"><br>
  <sub>Soft, default and firm on the same tank, drawn from the tool's own motion model with the vertical motion enlarged.</sub>
</p>

## How it works

```mermaid
flowchart LR
    V["Vehicle in the game"] --> M["Masses, balance and wheels"]
    M --> S["Spring and damping maths"]
    S --> P["Preview in the menu"]
    S --> T["Search with a driving simulator"]
    T --> B["Ropes, springs and bearings"]
    S --> B
    B --> V
```

- **Springs come from the vehicle.** Each wheel's load is solved from the total weight and the balance point. Stiffness
  comes from how far the hull may lean in a hard turn, and preload keeps the hull at the height it was built.
- **The physics step is a hard limit.** The game's engine moves in steps of about 15 ms, and a spring or damper too strong for
  one step shakes the vehicle apart. The tool works out that limit and stays under it.
- **The search drives before it builds.** A simulator written in plain Lua runs each layout over bumps, obstacles and hills,
  forwards and in reverse. Layouts that would shake, collapse, lean far or fall over are thrown out.
- **The simulator is checked against the game.** Over 73 recorded runs on a dedicated server it put two suspensions in the right
  order 88% of the time. It reads the hull's rotation about a quarter low.
- **Big builds do not freeze the server.** Building and searching are spread over many ticks, each with a small time budget.

### Measured in the game

Four player-built vehicles, driven over the same rough course on a dedicated server at 350 units/s. The number is how fast the hull
rotates, in degrees per second (root mean square): lower is steadier.

| Vehicle | Its builder's suspension | Tool, same wheels | Tool, its own wheels |
| --- | --- | --- | --- |
| 1 | 41.5 | 23.0 | **12.4** |
| 2 | 13.9 | **9.1** | 13.7 |
| 3 | 16.9 | **11.7** | 13.5 |
| 4 | **13.7** | 14.4 to 23.3 | **13.7** |

Vehicle 4 has very small wheels on a suspension its builder tuned by hand. With those wheels the tool does not beat it, and in one run
it got stuck on the obstacles.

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
