# Player guide

Everything about using Smarter Suspension. For a short overview, see the [README](../README.md).

- [Install](#install)
- [How to use](#how-to-use)
- [See it move](#see-it-move)
- [What it builds](#what-it-builds)
- [Settings](#settings)
- [Handling](#handling)
- [Tuning](#tuning)
- [Limits](#limits)
- [Server owners](#server-owners)
- [Troubleshooting](#troubleshooting)

## Install

<p align="center"><img src="images/install.png" alt="Install path" width="90%"></p>

**Easiest:** subscribe on the [Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3849234832) and restart Garry's Mod (or your server). Updates arrive on
their own.

**Or by hand** (servers without Workshop content, or to try a version early):

1. Download `smarter_suspension.zip` from the [latest release](https://github.com/Ally-for-Hire/smarter-suspension/releases/latest).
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

<p align="center"><img src="images/steps.png" alt="How to use: right click your vehicle, look at the wheels, right click again to build" width="100%"></p>

**The tool makes the wheels (no wheels needed):**

1. **Shift + right click** your vehicle, any part of it. It can be frozen in midair. (A plain right click looks for
   wheels you placed yourself.)
2. Look at the ghost wheels, the ground and the ghost hull in the world; move **Track length**, **Wheels per side**,
   **Wheel size**, **Hull height** or **Ride height** (or nothing: 0 lets the tool decide).
3. **Right click it again** to build (or E + right click anywhere, or **Build suspension** in the tool menu). Unfreeze it (physgun in hand, look
   at the hull, press **R**; grabbing it frees only the part you grab): it settles on
   the new wheels at exactly the hull height shown.
4. Link the wheels to your ACF gearboxes once. Building again (new count, size or height) moves those links to the new
   wheels: each takes the links of the old wheel nearest it on the same side.

**Your own wheels:**

1. **Place the wheels exactly where you want them.** That position is the ride height the suspension will hold.
2. **Right click** your vehicle, any part of it, parented armour included. The tool finds the baseplate and your wheels:
   round or spherical props and ACF-driven wheels in or beside the hull that reach the ground row. Welded and parented
   props, other vehicles' wheels, sprockets and idlers are left out. **Left click** a wheel to add it or leave it out.
3. **Right click it again** to build, then unfreeze it the same way: your wheels are frozen too.

**Then just drive.** Build puts a working suspension under the vehicle at once. In the background the tool then test drives
hundreds of suspensions on a model of your vehicle, and swaps the best one in by itself while you stand still for a second. One undo
takes it all back.

Too much lean or too bumpy? Move **Firmness** in the tool menu and build again; the preview shows the change first.

| Input | Action |
| --- | --- |
| Shift + right click | Select the vehicle and let the tool make the wheels |
| Right click | Select the vehicle and find the wheels you placed |
| Right click it again | Build the suspension |
| Left click | Select or deselect a wheel |
| E + right click | Build the suspension (aim anywhere) |
| Reload | Clear the selection |
| E + reload | Remove the suspension from the selected wheels |

Aim at a wheel or its spring to see the rest of what will be built and read its numbers (stiffness, damping,
preload, carried mass, bounce rate). Aim at the baseplate to see the centre of mass the loads are split around.

## See it move

You should not have to build, drive and guess. The tool menu shows how your suspension will move **before** you
build it: your selected vehicle (or an example tank) rolls over a bump, takes a hard turn and brakes hard, on the
settings you are dragging, with what you will feel written underneath.

<p align="center">
  <img src="images/compare.gif" alt="The same tank on soft, default and firm settings, over a bump, in a hard turn and in a hard stop" width="100%"><br>
  <sub>Soft, default and firm on the same tank. Every frame comes from the tool's motion model; vertical motion is
  enlarged by the labelled factor so small differences are visible.</sub>
</p>

<table>
<tr>
<td width="45%"><img src="images/motion-preview.gif" alt="The tool menu's motion preview cycling bump, turn and brake" width="100%"></td>
<td>

**In the tool menu**

- **BUMP**: side view over a bump. Watch the hull pitch and count the bounces.
- **TURN**: rear view in a hard left turn. The hull leans onto its outside springs.
- **BRAKE**: side view of a hard stop. The nose dips.
- Springs turn from amber to red as they squash, and their coils bunch up.
- **SPRINGS / SETTLES / LEAN / DIVE** say it in words: `MEDIUM`, `ONE BOUNCE`, `FLAT`.
- **TIPS AT** says how hard a push has to be to roll the whole vehicle over its wheels.
- Click a tab to hold that scene. *Still pictures* in Display (advanced menu) freezes it.
- Every slider says what its value does as you drag it.

</td>
</tr>
</table>

### Weird wheels welcome

<table>
<tr>
<td>

Huge wheels, wheels set close together, a hull slung between or below the axles: the preview draws **your** hull
and wheels at their real sizes and heights, and only the motion is enlarged.

Big wheels lift the weight off the ground and close-set wheels give it little to lean on, so some builds want to
flip no matter how the springs are tuned. **TIPS AT** tells you how hard a sideways or end-over-end push has to be to
roll it over:

- **STABLE** (at least the tyres' grip, at most 0.907 g in Garry's Mod): the tyres slide first, so turning alone
  cannot flip it.
- **RISKY** (0.6 g to the tyres' grip): a hard turn, a slope or a jolt can.
- **TOPPLES** (under 0.6 g): it rolls over in an ordinary hard turn, and the TURN scene shows it.

The HUD warns below 0.5 g. Springs barely change this: wider-set wheels or lower weight do.

</td>
<td width="45%"><img src="images/weird-wheels.gif" alt="A top-heavy build on big, close-set wheels rolling over in a hard turn" width="100%"></td>
</tr>
</table>

## What it builds

<p align="center"><img src="images/physics.png" alt="What each wheel gets" width="100%"></p>

**Generated wheels** are stock props made spherical exactly as the Make Spherical tool does it: their physics is a
sphere of the planned radius (the cheapest shape for the physics engine, and it rolls without bumps), with tyre grip
(`jeeptire`) and the planned mass, and they carry Make Spherical's own dupe data. So they paste as spheres on any
server with Make Spherical or this addon (without either they paste as ordinary props), and Tank Track Tool tracks go
over them for the look. Each wears the stock tyre model nearest its size, turned with its axle across the hull. The
bearing gives the sphere its axle. They count as props for the player's prop limit and cleanup, and one undo takes
the wheels and their suspension together. Placement, from the hull's box (the baseplate, everything physically held
to it and everything parented to those): the rows run along its longer side, a gap (default 2) out from its sides;
their centres sit one radius above a ground that is Hull height below the hull's bottom; front to back they are spaced
to act like a track of the Track length (default 85% of the hull; see Handling). Each wheel weighs its share of the
hull divided by 2.2 (or the Wheel mass ratio).

Three choices define the whole drivetrain, each optional:

| Choice | Range | Automatic | What it changes |
|---|---|---|---|
| Track length | 16 to 8000 | 85% of the hull, centred under the weight | how it turns and tips end over end, like a track that long |
| Wheels per side | 2 to 18 | the optimal count (5 when they fit) | how closely it acts like that track; props and springs cost |
| Wheel size | 8 to 400 | half the hull's height, no bigger than fits | how high a step it climbs (about a quarter of the radius) |

Grip does not depend on any of them (dry friction). The wheel count has sharply shrinking returns: 2 a side act 68%
like the track, 3 act 86%, 5 act 91%, 7 act 93%, 9 act 95%, and an even count acts exactly like the odd count below it
(4 turns like 3), so the automatic count is the first where two more wheels add less than 3%.

**Stability is solved, not tuned.** Left automatic, the track length is centred under the weight (even loads, and turns
stop when you let go) and kept long enough that braking cannot tip it end over end, yet short enough that it still
pivots easily; the wheel gap widens until a sideways push must reach 1.25 x the tyres' grip to roll it, so it slides
first. Anything you set is used as set, and the plan warns when it can tip or will not pivot.

**Every wheel gets an axle bearing: a rotation-only ball socket (AdvBallsocket) to the baseplate.** It lets the wheel
spin about its axle and nothing else, which is what a tank's road wheels want. Wheels that steer, or that already have
their own axles, should pick **Car** under **Wheels** in the tool menu: then no bearing is built.

| Constraint (per wheel) | Purpose |
| --- | --- |
| AdvBallsocket, rotation only (the axle bearing; not with Car) | the wheel spins about its axle and nothing else |
| 2 rigid ropes (1000 long by default) | hold the wheel in place but let it travel along the spring |
| Elastic along the travel axis (1 to 10 side by side) | spring and damper, preloaded to your ride height. One Elastic gives at most 50000 of stiffness however high its constant is set, so a stiffer wheel gets several, each under that |
| Rope (optional) | bump stop |
| Rope (optional) | droop limit |

With **No-collide** on (the default) the build also sets every wheel to *no-collide all*, as a right click with the stock No Collide tool
does. It is a setting on the prop, not a constraint, and dupes keep it. The wheels then touch the map and nothing else: not the hull, not
each other, and **not props either**, so they sink through ramps and bridges made of props. Turn No-collide off for those.

**Wheels** (both menus) picks what holds each wheel's angle:

| Choice | What gets built |
| --- | --- |
| Tank: each wheel spins on its own (default) | the bearing on every wheel |
| Tank: each side spins together | the bearing, plus one ball socket from each wheel to a **hub wheel** on its side, every rotation locked and movement free: the side turns as one, like a track, while each wheel still rides its own spring. The hub is the middle wheel when a side has an odd count (3 or 5) and the rearmost when even (2 or 4). Drive the hub wheels |
| Car: no axle bearings | no bearing: your own steering or axle constraints must hold the wheel upright, or it flops over |

Wheels the tool makes start frozen, like the hull, until you unfreeze the vehicle. When you build again, the new ones take the colour,
transparency and material of the old wheel nearest on the same side.

Rebuilding replaces what the tool built before, with one exception: the default Tank choice leaves wheel-to-wheel
links alone, so track links you made yourself survive. To go from linked back to separate wheels, press **Remove
suspension** first. Tank choices also clear any other constraints between those wheels
and the baseplate (no-collides stay), so a stray weld cannot lock a spring, and the wheels' axles, welds and springs
on any other part of the hull (a side plate welded to it, an old suspension arm); ropes stay. A note says how many
it will replace. Car keeps your own constraints and replaces
only the ropes, springs and the tool's bearing. **Remove** takes off only what the tool builds, including the wheel
links.

The maths: each wheel's load is the most even split that balances the total weight and both moments about the
sprung centre of mass with every wheel pushing (raised wheels carry nothing; a physical turret's parts counted on its axis). Spring `k = m (2 pi f)^2`, damping `c = 2 zeta sqrt(k m)`, preload
`load cos(angle) / k + ride offset`.

## Settings

All settings are in the tool menu, under the motion preview (see [See it move](#see-it-move)). There is no text to
read: each slider shows what its value will do as you drag it, and every control explains itself when you hover over
it. Right click any slider to reset it.

**The menu starts simple:** the preview, Build, Remove, the levers for the ride and the Wheels choice.
Everything else is under **Show every setting**.

| Setting | Default | What it does |
| --- | --- | --- |
| Firmness | 50 | How far the hull may lean in a hard turn: 0 about 3°, 50 about 0.55°, 100 about 0.2°. Firmer stays flatter and feels the bumps more |
| Steady in reverse | 50 | Works on a tuned vehicle: 0 is smoothest forwards, 100 is as smooth in reverse as your vehicle can be (see [Tuning](#tuning)) |
| Ride height | 0 | Raise (+) or lower (-) the hull from where you built it |
| Stand still on flat ground | On | Works on a tuned vehicle: the hull stays level on flat ground until a push is hard enough (see [Tuning](#tuning)) |
| The tool may change wheel weight | Off | On: tuning also picks the wheels' weight |
| Track length | 0 | Length of track the generated wheels stand in for (16 to 8000); 0 = 85% of the hull, centred under the weight |
| Wheels per side | 0 | Wheels along it on each side (2 to 18); 0 = the optimal count (5 when they fit) |
| Wheel size | 0 | Diameter of the wheels the tool makes (8 to 400); 0 = about half the hull's height |
| Hull height | 0 | Hull bottom to the ground on the wheels the tool makes; 0 = 0.6 of the wheel size |

You pick the feel; the tool works out the springs. Firmness sets how far the hull may lean in a hard turn, and the
bounce frequency that gives that lean is solved from **your** vehicle's weight, height and wheel spread, wheels
included (they lean with the hull): a low, wide tank gets softer springs than a tall, narrow one for the same feel.
Firmness 50 gives about 3 to 3.5 Hz on a typical heavy tank, more with heavy wheels. Damping is 0.45 (capped on light wheels), wheels travel straight up and down unless you set a Travel angle in the advanced menu, and the
spring is sized to fit.
The front/rear balance is automatic too: the rear is made as firm as it can be without costing ride (an extra bounce,
more dive), because a firmer rear stops a tracked vehicle turning sooner when you let go of the steering.

Under them, **Wheels** picks Tank (each wheel on its own), Tank with each side linked, or Car (no axle bearings); see
[What it builds](#what-it-builds). A **Wheel mass** slider (in both menus) sets a hull to wheel
ratio r:

| Wheel mass (hull to wheel ratio) | What happens on build |
| --- | --- |
| 0 (default) | Wheels keep the masses you gave them |
| above 0 | Every wheel is set to (hull mass / number of wheels) / r. The slider shows the kg as you drag it, and the HUD and preview already use it |

2 to 5 rides best (four vehicles in the tool's model). Higher numbers mean lighter wheels, which can hold less damping
(see [Limits](#limits)), so the hull bounces a little longer. They do not chatter as long as the tool sets the damping: on a
dedicated server 25 kg wheels under a 3000 kg hull (12:1) shook it 5 to 22% more over bumps than 50 kg ones, and that was all.
Below 1 the wheels outweigh their share of hull and bumps shove it around. Undoing the build restores the old masses;
**Remove** leaves the masses as they are. Dupes keep the new masses through the shared `mass` modifier, which the
tool registers when no weight tool has.

**Show every setting (advanced)** keeps the simple menu and adds every other setting as a dropdown. A closed
dropdown says **AUTO**: the tool works that setting out, exactly as the simple menu does. Click it to open it (**SET**)
and set it yourself; close it again to hand it back. So you change only what you care about and the rest stays
automatic. With every dropdown closed, a build is the same as a simple-menu build.

| Dropdown | Automatic (closed) | Open: you set |
| --- | --- | --- |
| **Springs** | | |
| Bounce frequency | Solved from Firmness for your vehicle | Bounce rate in Hz (replaces Firmness) |
| Damping | 0.45 | Damping ratio |
| Relative damping | 1.0 | Extra damping of relative wheel and hull motion |
| Front / rear balance | Firmest rear that costs no ride | Front stiffness bias (+ front firmer); the hull stays level either way |
| Spring rule | Same bounce rate on every wheel | Tick for the same spring constant everywhere |
| **Geometry** | | |
| Travel angle (a plain slider) | 0. It counts only while this menu is open, and only for ordinary springs: a tuned suspension brings its own | 0 = wheels move straight up and down; above 0 they rise backwards, like trailing arms, and climb kerbs and steps more easily. Above 20 a tilted axis puts part of the driving force on the springs and driven wheels shake in turns (the tool warns) |
| Travel angle from bump height | Off: the Travel angle slider is used | Design bump height; the angle is derived from it and the wheel radius |
| Wheel radius | Measured from each wheel | One radius for every wheel |
| Arm length | 1000 | Length of the invisible locating ropes; shorter swings the wheel in an arc |
| Spring length | Sized to fit the preload | Length of the spring constraint |
| Front direction | Found from the wheel layout | Flip front / swap axes, if the arrow on the baseplate is wrong |
| No-collide | On: the wheels touch only the map | Turn it off when wheels must touch the hull, or drive on props |
| **Travel limits** | | |
| Bump stop | Off | Maximum up travel (one rope per wheel); optionally capped at the hull's mass centre |
| Droop | Off | Maximum down travel (one rope per wheel) |
| **Manual overrides** | | |
| Spring constant / Damper / Preload | From mass, bounce rate and ride height | The same value on every wheel |
| **Generated wheels** (in Geometry) | | |
| Wheel gap | 2 | Wheel's inner face to the hull side; automatic, it is measured from the baseplate and the props held to it (under parented armour); open, from the full outline, and below 0 the wheels tuck under the hull |
| Row length | Spaced to act like a track along 85% of the hull (Handling) | Share of the hull's length the wheels cover, evenly |

**Display** (advanced menu only): lines, aim card, ghost wheels, the ghost hull playing the motion preview in the
world, sounds, Half-Life crosshair, still pictures instead of the moving preview, HUD size.

## Handling

The preview's readout adds what the tyres' grip lets the vehicle do (`lua/smarter_suspension/handling.lua`):

| Row | What it is |
| --- | --- |
| GRIP | How hard it can corner or brake, in g, before it slides or tips (whichever comes first) |
| STEERING | Skid-steer: the sides' push over the turning resistance. Above 1 it can pivot; 1.5 and up turns briskly |
| CLIMBS | The highest step a driven wheel climbs (map stairs are 8 units a step) |
| AT 10 to 40 KM/H | The tightest turn at that speed, in units, and whether it then slides or tips |

How it is worked out, and why wheel count and size matter:

- **Grip does not depend on how many wheels or how big.** Dry friction lets each wheel push sideways with friction x
  its load, so the vehicle corners at friction x gravity whatever shares the load. Friction is the tyre's surface
  friction combined with the ground's (0.8 for concrete, dirt, grass and the default ground). How the game combines
  them was measured on a dedicated server (`run_friction.txt`, 40 tyre and ground pairs): grip = 0.907 x the product of
  the two, capped at product 1. Every pair fits within 2% (except near-frictionless pairs, product under 0.1). So on
  ordinary ground the generated jeeptire wheels already grip the most any tyre can, 0.91 g; stickier tyre materials
  only help on slippery ground such as ice.
- **Steering does.** A skid-steered hull turns by sliding every wheel sideways, which resists with friction x load x
  its distance from the middle. Each side can push with friction x its load, so it pivots if half the track is more
  than the load-weighted mean distance of the wheels from the middle. Friction cancels: ice or tarmac, the same
  vehicle steers the same. A continuous track has a ratio of 2 x track / length; two wheels at its ends have half that.
- **So generated wheels are spaced to act like a track.** n wheels over a span S sit a mean f(n) x S/2 from the middle
  (f = 1 for two, falling to 1/2 for many), against a track's L/4; and they tip end over end about S/2 instead of L/2.
  Few wheels cannot match both, so the spacing s = S/L minimises the two squared errors together:
  s = (2f + 1) / (4f^2 + 1). Two a side: s = 0.6 (turning 1.2x a track, tipping 0.6x); eight: 0.93 (1.06x, 0.93x);
  many: 1, the track itself. Springs are solved separately, so ride, lean and dive stay the same either way.
- **Climbing grows with wheel size.** A driven wheel against a step edge climbs while the edge's push stays inside the
  friction cone: up to r (1 - 1 / sqrt(1 + friction^2)), about 0.26 r on jeeptire. Many small wheels climb less, as on
  a real tank.
- **Turning at speed.** At speed v the tightest turn is v^2 / (grip x gravity); one unit is an inch, as on the Sandbox
  speedometer. The table assumes both sides are driven (Tank, linked sides, or every wheel driven).

## Tuning

- **It happens by itself.** After Build the tool works out a suspension for that vehicle alone: where both ropes and
  the spring of every axle end, how stiff and how damped each one is, and the preload that holds each wheel's true share of
  the weight. It test drives some hundreds of layouts in a model checked against a dedicated server, forwards and in reverse,
  over bumps, obstacles, waves and hills, and refuses any that could shake, collapse, lean far or fall over. That takes two
  to five minutes for most vehicles while you drive on ordinary springs (it uses about 4 ms of each server tick, and a player's
  vehicles take turns). Then it waits until the vehicle has stood still for a second (slow creeping counts) and swaps the springs. It never moves a lever
  of yours. Building again carries on with the same search; changing the wheels or the weight starts a new one. No two
  vehicles get the same suspension, and it travels with an AdvDupe2 dupe.
- **Two sliders then choose, without another search.** The tool keeps a list of suspensions that all passed its test drive.
  Move a slider, read the figures under it, then Build.
  - **Firmness** says how far the hull may lean in a hard turn, exactly as it does for ordinary springs. You get the calmest
    suspension within that. In the tool's model it is never rougher than ordinary springs at the same Firmness. Where even
    ordinary springs cannot be that flat (a heavy turret up high), it may lean as far as the model expects of them: the figure
    under the slider says how far.
  - **Steady in reverse** (starts at 50): left lets the wheels lean back as they rise, so they give way to a bump instead of
    climbing it. That smooths the ride forwards and roughens it in reverse. Right is as smooth in reverse as the vehicle can be.
  - **What soft buys, and what it costs.** Four tanks in the tool's model at Firmness 0 against 50: 25 to 40% calmer over rows of
    bumps, but 10 to 46% rougher on long waves, single obstacles and hills, and a deeper nod after braking. Go soft for a field
    of small bumps, stay near 50 for everything else.
- **If ordinary springs are as good, it says so** and leaves what you built. To feel ordinary springs at any time, untick **Tune the
  ride for this vehicle** in the advanced menu and build. Setting a spring there by hand keeps ordinary springs too.
- **Stand still on flat ground** (on): the hull stays as level on flat ground as on a plain Axis, to a few tenths of a degree, and the
  wheels still give way over bumps. Each spring is squeezed past the load it carries, against a second spring that only pulls and stops
  the wheel at its built height, so nothing moves until a push beats the squeeze. That is one constraint more a wheel: 50 for a tank with
  ten wheels. Off is calmer over bumps for most vehicles and gets over more of the tallest ones (30 to 40 units). No new search is needed:
  change it, then Build. The tool leaves these springs out where they do not help: a hull more than 4.5 times as heavy as its wheels,
  very heavy hulls, or a Firmness they cannot meet. There the box changes nothing.
- **Your wheels keep their weight** unless you tick **The tool may change wheel weight**; then tuning sets it. Light wheels shake
  the hull least: when it may choose, the search takes wheels of about 2 to 5% of the hull each. A heavier baseplate rides
  better mostly when the wheels are heavy for it. In the tool's model, with 50 kg wheels, hulls of 300, 600, 1200 and 2400 kg
  turned 30, 25, 18 and 15 degrees a second over the same ground; with the wheels' weight free, all four came to 15 to 19.
- **With wheels the tool makes** it chooses their weight too. Wheels per side, Track length and Wheel size stay as you set them; on
  0 it takes five a side, close enough together that the vehicle still turns easily on the spot. Four tank hulls driven over rows of
  bumps on a dedicated server shook 34 to 43% less than on ordinary springs and got over 39 of 48 rows instead of 32, at 10 to 14% less
  speed over the bumps. The higher a hull stands on small wheels, the less there is to win: in the tool's model a 1200 kg plate
  gained half at the automatic height and a fifth with the hull at 35 units.
  - **Reach or turning, your choice.** The same four hulls on four wheels a side, spread over nine tenths of the hull, got over 46 of the
    48 rows, about 9% faster, and three of them shook 10 to 27% less again. But at part throttle they hardly turned on the spot: 20 to
    320 degrees in 4 seconds instead of 440 to 740. To try it, set Wheels per side to 4, drag Track length until the ghost wheels
    nearly reach the hull's ends, and build again.
- **For a gun, softer than you would think.** One 10-wheel tank driven over the same rough ground on a dedicated server:
  a stabilised gun wandered least at Firmness 10 to 30, about 20% more at 50 and about twice as much at 100, where
  little room is left for damping. Wheels that rise backwards help too, but only driving forwards: at 20 degrees the
  gun was steadier going forwards and clearly worse the wrong way round, so check the front arrow, and use 0 if you
  fight in reverse.
- **Most builds: drag Firmness and watch LEAN in the preview.** Leans too much: firmer. Crashes over bumps: softer.
- **There is no single best setting, only a trade-off.** Softer springs keep the hull steadier over a run of bumps;
  firmer ones keep it flat in turns and under braking. In the tool's model, over rows of 6-unit bumps at 150 to 500
  units/s, the hull wobbles about 1.2 degrees at 1.5 Hz, 1.55 at 3 Hz and 1.75 at 5 Hz, while a hard turn leans it
  3.5, 0.8 and 0.3 degrees. Most of the lean is gone by 3 Hz, so going firmer buys little and costs bump comfort:
  **Firmness 50 (about 3 Hz) is the general-use choice**, 30 to 40 for rough ground, 60 to 80 for flat maps.
- **Bumps in a row:** the worst rows are the ones whose spacing matches the wheel spacing, and they shake every
  setting about the same. Driving a little faster or slower over them helps more than any spring.
- **Keeps turning after you let go of the steering:** measured on a 1060 kg tracked test rig, the weight's position
  matters most. With the weight 21 units ahead of the middle of the wheels it kept turning about 100 degrees after a
  hard turn at speed; centred about 69; 21 behind about 46. Springs change it by about 10%: a firmer rear (the simple
  menu does this for you) and firmer springs both help, a firmer front makes it worse. A tuning note says when the
  weight sits well ahead of the wheels. A gentler steering rate (gearbox or controller) helps most of all.
- **Advanced: start from 3.0 Hz, 0.45.** Heavy tanks feel right between 2.5 and 4 Hz. Below about 2 Hz they
  lean hard in turns: each wheel is held on a straight line with its tilt locked, so the hull leans about the
  ground, and the wheel radius adds to the lever.
- **Tune by watching, not by guessing.** Drag a slider and watch the preview and its four words change.
- **Leans too much in turns or feels like a car:** raise the bounce frequency (try 3.5 Hz). Big wheels lean more.
- **Crashes over bumps:** lower the frequency, or add a bump stop.
- **Rocks back and forth after a bump:** raise the damping ratio toward 0.6 (light wheels may cap it, see below).
- **"can only take N% of the damping" in the tuning notes:** your wheels are too light for the damping you asked for. VPhysics
  shakes a wheel that one physics step pushes too far, so the tool stops at about `1.3 x wheel mass x tickrate`, less on stiff
  springs. Use heavier wheels or a lower damping ratio. Manual damping overrides are not capped.
- **Pitches nose-up or nose-down at rest with a travel angle:** the wheels are rubbing on each other. Overlapping
  neighbours push apart, and an angled travel axis turns part of that push into spring load (about 1.2 degrees at 20
  degrees on 95-unit wheels 80 apart). With No-collide on the wheels pass through each other; the tool warns when it is
  off. Vertical travel is level either way.

## Limits

What the physics allows, whichever menu you use (f = bounce frequency, H = height of the weight above the ground,
w = half the distance between the outer wheels, r = hull weight per wheel / wheel mass):

- **Firmer springs get less damping.** A wheel can hold a damping ratio of at most about `6.9 / (f x r) - 0.024 f` at 66 tick.
  With 100 kg wheels under 250 kg of hull each, that is 0.85 at 3 Hz but 0.43 at 5 Hz. Heavier wheels raise it.
- **Too soft falls over on its own springs** below about `sqrt(600 H) / (2 pi w)` Hz: 0.4 Hz for a typical tank,
  over 1 Hz for a tall build on close-set wheels. The preview says TIPS OVER.
- **Lean depends on the build, not just on Hz:** about `a H / (4 pi^2 f^2 w^2 - 600 H)` radians in a turn of
  `a` units/s². That is why Firmness solves the Hz per vehicle. Simple mode stays between 1 and 5 Hz; a note says when
  Firmness cannot go further.
- **Tipping over is geometry.** How hard a push rolls the whole vehicle is mostly `w / H`; springs barely change it.
- **One Elastic is at most 50000 stiff and 10000 damped**, whatever it is given (measured: 60000 and 150000 both act as
  50000). The tool puts up to 10 side by side on a wheel (server setting below): 500000 a wheel, about 17 t on 12
  wheels at 3 Hz or 38 t at 2 Hz. Heavier builds come out softer than asked and a note says so.
- **A light hull cannot take very stiff, well damped springs.** The physics step can only follow motion up to a point:
  past it the hull rattles itself apart (measured: a 1100 kg plate on 150000 a wheel did; the same on 2200 kg did not).
  With step `dt`, a spring of stiffness `k` and damping `c` pushes `2 c dt + k dt²` a step, and what all springs do together
  to the hull and wheels in their worst motion must stay under 4. That limit is proved for any number of wheels and
  matched the game to three digits in free fall. The tool keeps to 3.5: it checks the hull's real mass and inertia, eases
  the damping first, the stiffness only if it must, and says by how much and why. Each spring turns the hull `(wheel spread / weight spread)^2` times harder than it lifts
  it, so wheels set far outside a hull whose weight sits in the middle (a thin plate, parented armour) reach the limit
  first, in roll. Because the tool sizes the springs (and, with the Wheel mass slider, the wheels) to the weight, more
  weight does not change this; wheels closer in, heavy parts further out or a lower Firmness do. With Gap automatic,
  generated wheels stand beside the baseplate and the props held to it, tucked under parented armour; open Gap in the
  advanced menu and set it below 0 to tuck them further in, or above to keep them outside the armour. Hand-set spring
  constants are not sized to the weight, so there more weight does help.
- **A physical turret tilts the hull** by about its weight x its reach from the axis, over the springs' roll stiffness
  (measured on a 400 kg gun 70 out on a 2200 kg tank at 4.3 Hz: 0.17 degrees either way, as the model says).

## Server owners

- Lua only (under 550 KB, a third of it translations), no content, no dependencies. Once a vehicle is tuned nothing runs on the server: a suspension is plain
  stock constraints, counted under each player's constraints for cleanup and undo, and a generated wheel has no
  server-side per-tick code.
- Generated wheels count toward each player's prop limit (`sbox_maxprops`, admin mods' exemptions included); a
  build that would go over it makes nothing and says so.
- It only works on props the player may tool: with a prop protection addon (CPPI) that addon decides, buddies and
  admins included; without one, props another player spawned are refused.
- Who may use it: with an admin mod that speaks CAMI (ULX, SAM, sAdmin and others), grant or deny the
  `Smarter Suspension` privilege (every user has it by default). Without one, `smarter_suspension_access` (default 0)
  decides: 0 everyone, 1 admins, 2 superadmins.
- `smarter_suspension_max_wheels` (default 24, 0 = no limit) caps the wheels one build may take.
- `smarter_suspension_max_springs` (default 10, 1 to 50) caps the springs side by side on one wheel. Each is one
  entity (an edict); measured, they cost about 0.23 us each per physics step, so the limit is about entity counts:
  a 12-wheel tank at the default adds at most 108.
- Built suspensions are plain stock constraints: with the player's own wheels, dupes paste and drive the same on a
  server without this addon. Generated wheels carry Make Spherical's dupe data: they paste as spheres where Make
  Spherical or this addon is installed, and as ordinary props elsewhere.
- Building is paced: constraint work is spread over ticks against a fixed budget (about 4 ms of expected work per tick,
  shared by everyone building at once), so a typical tank builds inside the click and a big one takes a few ticks
  instead of a hitch.

## Troubleshooting

The HUD shows only problems you need to fix. What the tool worked around by itself is a note: tick **Show tuning notes**
(advanced menu, Display) to read them.

| Problem | Fix |
| --- | --- |
| The tool is not in the menu | Check the folder is `addons/smarter_suspension/lua/...`, not nested twice, then restart |
| Console: "The Workshop copy and addons/... are both loaded" | Two copies mix their files. Untick the Workshop copy in the Addons menu (you stay subscribed) or delete the folder |
| "wheel(s) roll about an axis ... off the axle line" | The wheel is rotated so it does not roll along the hull. Re-angle it and rebuild |
| Car wheels will not steer after building | The axle bearing locks every turn except the spin. Pick **Car** under Wheels and rebuild |
| "No axle bearings (car wheels)" | Expected with Car. Your own steering or axle constraints must hold each wheel upright |
| "wheel(s) sit on the centre line and are not linked" | Linked wheels pair up by side; a wheel in the middle belongs to neither. Drive it separately or move it to a side |
| Linked side does not move | Only the hub wheel needs power: the middle wheel (odd count) or the rearmost (even count) of each side |
| "wheel(s) can only take N% of the damping this build wants" | The wheels are light for their share of the hull, and full damping would make them shake. Set the Wheel mass slider above 0 (about 2), use heavier wheels, or soften Firmness. It is only a note: the build still works, a little bouncier |
| "Centre of mass is outside the wheels" | The weight really is past the outer wheels, so some would lift. Move wheels outward or weight inward |
| "Preload is close to the spring length" | Raise Spring length in Geometry (advanced; the simple menu sizes the spring itself) |
| "The weight sits ... ahead of the middle of the wheels" | It will keep turning after you let go of the steering. Move the wheels forward or the weight back |
| "Firmness is at its limit for this build" | The weight is high for how far apart the wheels are. Set the wheels wider or carry weight lower |
| "Can flip sideways (or end over end) at ... g" | The weight sits high for how far out the wheels reach. Set the wheels wider or carry weight lower; stiffer springs barely help |
| Hull sits lower than built | Something heavy was added after building. Rebuild (E + right click again) |
| Wheels shake | Lower the damping ratio, or make the wheels heavier (Wheel mass slider about 2) |
| Wheels are on a plain Axis | Nothing to remove first: Build takes the Axis off the hull and hangs the wheel on its suspension. Keep the wheel weight normal; very light wheels are only needed to make an Axis give |
| Hull is light but sags anyway | Parented props weigh nothing physically; welded ones do. The HUD shows the mass it read |
| "Your prop limit has no room for ... more wheels" | The server's prop limit is reached. Remove some props, or use fewer wheels (Wheels per side) |
| Generated wheels point the wrong way along the hull | The rows run along the hull's longer side. Open Front direction (advanced) and swap the axes |
