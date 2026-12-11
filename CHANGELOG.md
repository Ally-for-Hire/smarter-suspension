# Changelog

## Unreleased

- **The menu no longer shows twice.** Changing "Show every setting" before the tool menu was first opened built the
  menu once early and the game built it again on opening, stacking two copies (preview and all settings). A menu is now
  built once, and building it again replaces it.

## 1.9.0

- **Wheel mass is a slider in both menus.** It sits under Wheels: 0 keeps your masses, above 0 Build sets every wheel
  to the hull's weight per wheel divided by that ratio, and the slider shows the kg as you drag it. It used to hide in
  an advanced dropdown and was ignored by the simple menu.
- **Warnings always say why and what you can do, using only controls the open menu has.** The damping warning gives
  the share of damping the wheels can take and the lightest wheel's mass, and points at the Wheel mass slider (it used
  to say "lower the damping ratio", a control the simple menu lacks); it no longer suggests a slider setting that would
  make your wheels lighter. The two wheel-weight warnings and the preload warning name their fix too, and the preload
  warning no longer repeats once per wheel. The Wheel mass slider warns as you drag when wheels would be too light or
  too heavy.
- A new sweep test (`tests/test_combinations.lua`) plans over six vehicles, both menus, every dropdown open or closed
  and the extreme of every slider (1300+ plans): no errors, no NaN, sane values, one sentence per warning, and no
  warning that names a control the menu does not have.
- **The advanced menu no longer says everything twice.** A slider under a dropdown no longer repeats the dropdown's
  name; its line of plain words takes the label's place.
- **Typed settings are checked.** A console variable set to something that is not a number, or far outside its slider,
  now falls back to the default or the nearest allowed value, and a dupe file with a broken wheel mass is ignored. A
  very soft hand-set spring on a heavy hull no longer asks for a preload longer than the map.
- **Build and Remove are rate limited,** one per player every half second, and Remove now refuses props you do not
  own, as Build already did.
- A new test shows the tool draws nothing while you hold something else.
- **The page says what the code does.** Stability, server cost, build pacing and download size are reworded, and a
  test checks the README and Workshop claims against the code.
- The tests now run on GitHub on every change, and the Workshop upload cannot run if one fails.

## 1.8.0

- **Heavy tanks get the springs they ask for.** A GMod Elastic gives at most 50000 of stiffness, whatever constant it
  is given (measured: 60000 and 150000 both act as 50000). Most real tanks need more, so they leaned and sagged more
  than the HUD said. Each wheel now gets several springs side by side, each under the cap (up to
  `smarter_suspension_max_springs`, default 10), and past that the plan uses the stiffness it can really deliver and
  says so. Measured: 150000 asked, 149854 delivered.
- **No rattling on light hulls.** Very stiff, well damped springs on a light baseplate can be more than one physics
  step can follow. The plan checks the hull's real mass and inertia and eases the damping first, the stiffness only if
  it must, and says so.
- **Old physical builds.** A physical turret (props behind a vertical axis or ball socket) now counts at the middle of
  its swing: the hull is built level for the turret's average position and tilts the same small amount whichever way
  it turns, and Firmness allows for the turret swung out. Wheels axled to a side plate or old arm welded to the hull
  are freed so they ride the new springs (before, the old axle held them rigid); the HUD says how many.
- **Lean matches the game better.** The lean model now counts the wheels' weight: they lean with the hull, so heavy
  wheels add to the lean. Before, a vehicle with heavy wheels leaned noticeably more than the HUD and preview said,
  and the simple menu picked springs that were too soft for it. Such vehicles now get firmer springs for the same
  Firmness. Measured on a dedicated server: heavy wheels leaned 1.38 times as far as light ones (the model now says
  1.47; before, 1.00).
- If the Workshop copy and a copy in `garrysmod/addons` (a checkout or the GitHub zip) are both loaded, the console
  says so and how to keep one: their files would otherwise mix.

## 1.7.0

- **Advanced settings are dropdowns, automatic until you open them.** The advanced menu keeps the simple one and adds
  every other setting as a dropdown. Closed (AUTO), the tool works it out exactly as in the simple menu; open (SET),
  your value is used. Change only what you care about and leave the rest to the tool. Frequency and front/rear
  balance are each still solved when only the other is set.
- **No text blocks in the menu.** Every control explains itself in a hover tooltip.
- The simple menu now always keeps the wheels' own masses; the wheel mass ratio applies only while its dropdown is
  open.

## 1.6.0

- **A much shorter simple menu.** It now has the preview, Build and Remove, Firmness, Ride height, Travel angle
  and the Wheels choice, with one line of text: every slider says what it does as you drag it. The ball-socket
  explanation, the wheel mass ratio, Clear selection (Reload does it) and the Display settings moved to the
  advanced menu, whose notes that only repeated a slider's own description are gone too.
- **Travel angle in the simple menu.** Ride height and travel angle are shared with the advanced menu, and a simple
  build now uses the travel angle (it used to be forced to 0).

## 1.5.1

- Fixed: the tool gun's top-left help box showed `#tool.smarter_suspension.0`. It now lists the controls with the
  usual mouse and E icons: right click baseplate, left click wheels, E + right click build, reload clear,
  E + reload remove.
- The README and Workshop page show the tool in game, and their animations loop without pausing.

## 1.5.0

- **Server setting `smarter_suspension_max_wheels`** (default 24, 0 = no limit): the most wheels one build may take,
  so one click cannot spawn thousands of constraints on a public server.
- **Building never stalls the server.** Constraints are made against a fixed per-tick budget of expected cost,
  shared by every build on the server: a typical tank still builds inside the click, a 24-wheel linked tank takes
  3 ticks (about 45 ms; the worst tick spent 2.4 ms natively), and several players building at once take turns.
  Rebuilding or removing while a build is still running replaces it cleanly; a prop deleted mid-build stops the
  build and takes off what it had made.
- Steam Workshop: publishing a GitHub release also updates the Workshop item once it exists (until then the
  upload is skipped with a notice).

## 1.4.0

- **Wheel mass slider, in both menus (optional).** A hull to wheel ratio r: 0 (the default) keeps the wheels' own
  masses; above 0 the build sets every wheel to (hull mass / number of wheels) / r, and the slider shows the kg. The
  plan, damping cap, HUD and preview use the new masses before you build. Undo restores the old masses, and dupes
  keep the new ones (the shared `mass` modifier, registered when no weight tool has). About 2 to 2.5 lets full
  damping work at about 3 Hz.
- **Fixed: a travel angle tilted the hull tail-down at rest** (nose-down with a negative angle), recorded since 1.0 as a
  "known limit" of about 0.08 degrees per degree. The cause was wheels touching their neighbours: they push each other
  apart, and an angled travel axis turns part of that push into spring load, unloading the front springs and loading
  the rear. Measured natively on 95-unit wheels 80 apart at 20 degrees: 1.2 degrees, 0.01 once the wheels no longer
  collide. With No-collide on (the default) the build now no-collides wheels that touch each other; with it off it warns.
- **Fixed: building again over an existing suspension left it partly seized.** The new constraints were made while
  the old ones were still being deleted (GMod deletes them only at the end of the tick), and came out stuck: wheels
  that would not spin or travel on their springs, and a tank that drove noticeably slower (216 u/s instead of 298 in
  the native test). A rebuild now takes the old suspension off, waits until it is really gone, then builds; the
  "Suspension built" message comes a moment later. Suspensions built since 1.0 by deploying more than once on the
  same wheels: deploy once more with this version (or Remove and deploy).
- **Wheels setting, in both menus:** Tank (each wheel spins on its own, as before), Tank with each side linked, or Car.
  - **Linked:** each wheel also gets a ball socket to a hub wheel on its side, every rotation locked and movement free,
    so the side spins as one like a track while each wheel keeps its own spring. The hub is the middle wheel on a side
    with an odd count, the rearmost on an even count; drive the hub wheels. Rebuilding replaces the old links.
  - **Car:** no axle bearings (a no-collide instead), for wheels that steer or already have their own axles. Rebuilding
    keeps the builder's own constraints and replaces only what the tool made.
- The menu now says up front that every wheel gets an axle bearing (a rotation-only ball socket to the baseplate) and
  that building replaces other wheel-to-baseplate constraints. The HUD draws the wheel links and no axle for Car.
- Remove now takes off only what the tool builds (ropes, springs, its bearing and wheel links) and leaves other
  constraints alone.

## 1.3.0

- **A simple menu by default: Firmness and Ride height.** Firmness sets how far the hull may lean in a hard turn, and
  the tool solves the bounce frequency from the vehicle's own weight, height and wheel spread, so a tall build gets
  firmer springs than a low, wide one for the same feel (Firmness 50 is about 3 Hz on a heavy tank). Damping, travel
  and spring length are set automatically; the HUD says when a build is too tall and narrow to get any firmer.
  **Show every setting (advanced)** opens the full menu, whose values apply only while it is ticked.
- Simple mode also sets the front/rear balance: the firmest rear that adds no bounce, dive or settling time. Measured
  natively, a firmer rear stops a tracked vehicle turning sooner after the steering is released (about 9% less on a
  weight-forward tank; a firmer front makes it worse). A new HUD hint says when the weight sits well ahead of the
  wheels, which matters far more (weight 21 units ahead: ~100 degrees of extra turn, 21 behind: ~46).
- The motion model has a "rough" scene (a row of bumps, optionally staggered left and right) for terrain studies.
- README: a Limits section with the physics behind the trade-offs (damping vs firmness on light wheels, the softest
  spring that still holds the hull up, why lean depends on the build).
- The lean and dive figures were about three times too small. Each wheel travels on a straight line with its tilt
  locked to the hull, so the hull leans about the tyres' grip on the ground, not about the axles: the lever is the
  weight's full height above the ground, wheel radius included. LEAN, DIVE, the turn and brake scenes and the
  tip-over check all use it now. Big wheels lean more.
- New defaults from tanks tuned by feel: 3.0 Hz bounce frequency, 0.45 damping ratio (was 1.5 Hz, 0.7). Heavy tanks
  lean hard below about 2 Hz. Saved settings are kept; right click a slider to take the new default.
- The frequency slider goes up to 6 Hz (was 4), and its words, SPRINGS and the LEAN and DIVE grades are recalibrated:
  FLAT under 0.75 degrees, SOME up to 1.5, then A LOT.

## 1.2.0

- Tip-over check for any wheel layout: the plan works out how hard a sideways or end-over-end push must be to roll
  the whole vehicle over its wheels, from the real wheel sizes and heights and the suspension's lean. The HUD warns
  below 1 g and the menu shows TIPS AT with STABLE, RISKY or TOPPLES.
- The motion preview draws the real hull box and wheel sizes and heights (big wheels, wheels above the weight, hulls
  slung between the wheels), and the TURN and BRAKE scenes show the vehicle rolling over when it would.
- README: a "weird wheels" animation.

## 1.1.0

- Motion preview in the tool menu: your selected vehicle (or an example tank) drives over a bump, through a hard turn
  and into a hard stop on the current settings, with SPRINGS, SETTLES, LEAN and DIVE written underneath in plain words.
  Click a tab to hold a scene.
- Every slider now says what its value will do as you drag it; every setting has a short explanation.
- Accessibility: larger HUD label text, all menu text meets WCAG AA contrast, and a "still pictures" option replaces
  the animation with fixed frames.
- README: animated banner, a soft / default / firm comparison and the menu preview, drawn from the tool's own model.

## 1.0.0

First public release.

- Builds a level, damped suspension from the contraption's real masses: one axle bearing, two locating ropes and one
  elastic per wheel, with optional bump stop and droop ropes.
- Load split around the true centre of mass; equal-bounce or equal-constant springs; front stiffness bias; travel angle
  (manual or from bump height); ride height offset.
- Automatic damping is capped below the VPhysics shake limit for light wheels, with a HUD warning.
- Warns about wheels whose rolling axis is off the axle line, a centre of mass outside the wheels, and light or heavy
  wheels for the hull.
- AdvDupe2 restores axles and preload on paste, rotated pastes included.
- Half-Life 2 style interface: HEV HUD slots and hints, corner brackets on the real shape of selected props, a
  gravity-gun beam per spring, aim-to-inspect cards, an HEV crosshair, an HEV-painted tool menu with a live preview,
  stock HL2 sounds, and a HUD size setting. No custom content.
