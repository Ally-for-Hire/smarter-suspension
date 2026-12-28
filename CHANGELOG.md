# Changelog

## 1.11.0

- **No Optimize button any more: it happens by itself.** Build puts a working suspension under the vehicle at once, the tool tunes it in
  the background while you drive, and swaps the result in the next time you stand still (or only creep) for a second. One undo takes it all back, and
  no slider of yours is moved. The console command smarter_suspension_optimize is gone. Travel angle moved to the advanced menu,
  and counts only while that menu is open.
- **No more lag spike when you build.** The first wheels the tool made loaded ten tyre models from disk to pick one (1.4 seconds in
  one tick on a dedicated server); it now loads the one it uses. The click itself does less, and the tuning rests between slices.
- **Wheels keep their look.** Build again and the new wheels take the colour, transparency, material and skin of the old ones
  nearest to them, in dupes too.
- **Wheels the tool makes stay frozen** until you unfreeze the vehicle, also when the hull was not frozen.
- **The motion preview no longer errors** on a picked vehicle none of whose wheels it can animate: it shows the example tank.
- **A suspension worked out for your vehicle alone.** The tool works out where every
  rope and spring ends, how stiff and how damped each one is, and the preload, by test driving hundreds of layouts in a model of
  your vehicle, forwards and in reverse. It takes a few minutes while you play on. On a dedicated server four player-built vehicles shook 15 to 35% less over bumps than on ordinary
  springs at Firmness 50, and hulls on wheels the tool makes 34 to 43% less, at up to 20% less speed over the bumps.
- **Firmness and Steady in reverse choose afterwards,** without another search. Every position is another suspension that passed the
  test drive, and the figures under the sliders say how far the hull leans and how much it shakes. Firmer never leans more. An
  AdvDupe2 dupe keeps them all.
- **As level as a plain Axis on flat ground, and calmer off it.** With the new tick box *Stand still on flat ground* (on), a tuned hull
  hardly moves until a turn or stop is hard enough, while each wheel still gives way to a bump. On a dedicated server four vehicles
  of 500 to 3000 kg tipped 0.03 degrees at most driving straight, and over bumps shook 25 to 43% less than on an Axis.
- **Up to 2.6 times the damping, for ordinary springs too.** The limit past which a spring or damper shakes the vehicle apart is now
  exact instead of a rule of thumb (player guide, Limits).
- **The tool may change wheel weight** (new tick box, off): off, your wheels keep the weight you gave them. Before, Optimize
  could set the Wheel mass slider without asking.
- **Wheels the tool makes** get their weight from the search too. Wheels per side, Track length and Wheel size stay as you set them; on
  automatic there are five a side. On thin baseplates the automatic wheels are bigger: the old ones got stuck on low obstacles.
- **The warning about very light wheels is gone.** It was wrong: on a dedicated server 25 kg wheels under a 3000 kg hull did not chatter.
  They shook it 5 to 22% more over bumps than 50 kg ones, depending on the damping.
- **Wheels no longer hit each other after changing the wheel type.** Going from linked sides to Remove and back to separate wheels left
  the wheels colliding, and going from Car to Tank and back left them grinding on the hull: the game turns collisions back on when
  a bearing or link is removed, and the tool took the old no-collide for a working one.
- **No-collide costs no constraints any more.** The build sets the wheels to no-collide all, like a right click with the stock No Collide
  tool, instead of a constraint for every pair of neighbours: 8 fewer on a tank with ten wheels. Such wheels also pass through props, so
  turn No-collide off to drive on ramps or bridges made of props. Undo gives the wheels their collisions back.
- **The front is where the guns point.** On a vehicle with ACF guns the yellow arrow follows them. Flip front direction still
  turns it round.

## 1.10.0

- **Spanish and Simplified Chinese.** Every menu, HUD and message text, chosen by Garry's Mod's language setting like Russian.
  Traditional Chinese players get the Simplified text. Two sentences that still showed in English in Russian are fixed (wheels
  per side, and the flip note with the tyres' grip).
- **Readable tooltips.** Long hover texts ran off the screen as one line; they now wrap. The motion preview has one too.
- **Two right clicks, on any part of the vehicle.** The first finds the baseplate (parented armour is no longer refused)
  and the wheels you placed on it; the second builds. Left click still adds or leaves out a wheel, Shift + right click
  still has the tool make the wheels, and E + right click still builds.
- **Speaks up where new players got stuck.** After building on frozen props it says how to unfreeze them. Left clicking the
  hull first, building with no baseplate, and Shift + right clicking after picking wheels by hand are now answered.
- **Clearer for a first-time player.** The HUD, the Build tooltip, the Workshop page and the README now say that
  Shift + right click is what makes the wheels; they said a plain right click was enough. The last step is called Build
  everywhere. The sliders for wheels the tool makes have their own section and say when they are not used. The preview's
  climb and turn numbers have a unit, and hovering them explains every row. Remove says what to do when a baseplate has
  no wheels made by this tool.
- **Optimize suspension for baseplate.** A new button under Build: right click the baseplate, press it, build. It tries
  the whole Firmness range on your vehicle, with its own wheel masses and with wheels at half their share of the hull,
  plans each try exactly as Build does, and sets the menu to what holds a gun steadiest over rough ground, a hard turn
  and a hard stop (Firmness, and Travel angle 10).
  Everything else goes back to automatic; ride height, wheel type, wheel size and hull height stay yours. It also finds
  the wheels of a suspension you already built. Console: `smarter_suspension_optimize`.
- **Warnings only when you must act.** What the tool already worked around (eased damping, softened springs, old axles
  it replaces and so on) is now a note, hidden unless you tick Show tuning notes (advanced, Display). The flip warning
  shows when a hard turn (0.5 g) would tip the vehicle; between that and the tyres' grip it is a note.
- **Weight anywhere between the wheels sits level.** With the weight more than about a third of the way out, the far
  wheels were given a minimum load that no longer balanced, so the hull tilted and the tool said the weight was outside
  the wheels. Loads are now solved with every wheel pushing, and that warning only shows when it is true.
- **Tilted and turned baseplates.** Wheel travel and the axle line now come from the wheels (the ground they stand on,
  the axles they share, or their two rows), not from the baseplate's edges. Trikes no longer get their axles sideways.
- **Raised sprockets and idlers** more than a quarter radius off the ground stay where you put them and carry nothing.
- **Generated wheels tuck under armour.** With Wheel gap automatic (the simple menu), the rows stand beside the
  baseplate and the props held to it instead of outside parented armour, which carries no weight. Wheels far outside
  the weight made each spring roll the hull many times harder than it lifted it, so the stability guard had to soften
  the springs and cut damping on armoured hulls. The ghost hull and Hull height still use the full outline, and the
  tip-over widening still pushes the rows out when the hull needs it. An opened Gap keeps measuring from the outline.
- **Stability warnings name the real cause.** When the physics-step guard softens springs or eases damping, the
  warning now says why: how far out the wheels sit against how far the hull's weight spreads, and how many times
  harder the springs roll (or pitch) the hull than they lift it. It no longer advises adding weight, which never
  helped (springs and, with the Wheel mass slider, wheels scale with it). Wheel and bounce limits name their own fix.
- **No stale damping warning.** The "can only take N% of the damping" warning no longer shows next to a stability
  warning that already eased the damping further.
- **Steep travel angle warning.** Above 20 degrees the plan warns that part of each wheel's driving force lands on its
  spring, which makes driven wheels shake in turns.
- **Neighbouring wheels no-collided.** With No-collide on, wheels whose spheres come within one wheel radius of each
  other are no-collided, not only ones already touching, so neighbours that meet over bumps or while turning do not
  rub. Generated wheels (a tenth of a diameter apart) are now all no-collided along each side.
- **ACF links kept on redeploy.** Deploying generated wheels again moves each old wheel's ACF gearbox links (and any
  set torque axis) to the new wheel nearest it on the same side, so a fully driven side stays fully driven at any new
  wheel count and nothing has to be relinked.
- **Generated wheels on Shift + right click.** A plain right click picks the baseplate for wheels you place; Shift +
  right click picks it and the tool makes the wheels. Ride height now moves generated wheels too (the ghost wheels,
  the ground and the build), on top of Hull height.
- **Fixed: errors with ULib.** The access check called CAMI without a callback, which ULib requires; every click
  printed a Lua error. It now passes one, takes the answer either way, and falls back to smarter_suspension_access if
  an admin mod errors or answers late.
- **Three choices, stability solved.** Generated wheels come from Track length, Wheels per side (2 to 18) and Wheel
  size, each optional. The automatic count is the optimal one: wheels act 68/86/91/93/95% like a track at 2/3/5/7/9 a
  side and an even count turns exactly like the odd one below, so it stops at 5. Automatic layouts centre the wheels
  under the weight, keep the span between tipping end over end and pivoting easily, and widen the track until it can
  only tip at 1.25 x the tyres' grip. The plan notes when it widened them and warns about even or excessive counts.
- **Tipping judged against real grip.** RISKY and the flip warning now use the tyres' measured grip (at most 0.907 g)
  instead of 1 g.
- **The tool makes the wheels.** Pick only the baseplate and deploy: wheels sized, spaced and weighed for the hull are
  made and suspended, even with the hull frozen in midair, and it settles at the hull height shown. Wheels per side,
  Wheel size and Hull height in the menu (0 = automatic), Wheel gap and Row length as advanced dropdowns. The wheels
  are stock props made spherical exactly as Make Spherical does (cheap, smooth sphere physics, tyre grip), carrying its
  dupe data, so they paste wherever Make Spherical or this addon is installed; each wears the stock tyre nearest its
  size, ready for Tank Track Tool tracks. Deploying again replaces them; Remove with only the baseplate picked takes
  them away; one undo removes wheels and suspension; they count toward the prop limit. Picking your own wheels works
  as before.
- **Spaced to act like a track.** With Row length automatic, generated wheels sit where they best match a continuous
  track's resistance to turning and to tipping end over end; few big wheels behave as close to many small ones as
  their count allows (README: Handling).
- **Handling readout.** Grip (g, and whether it slides or tips first), skid-steer ratio, the step it climbs, and the
  tightest turn at 10, 20, 30 and 40 km/h, from the wheels' real loads, positions and tyre friction. Grip is what a
  dedicated server measured (jeeptire on 0.8 ground: 0.88 g), not an assumed rule.
- **The preview is the build.** Generated wheels are planned through the same code as a real build, on stand-in
  wheels, so the HUD numbers, warnings and lines before deploying are exactly what deploying makes.
- **Every setting in the world.** Ghost wheels at their exact size and place, the ground plate, Hull height and track
  as measured lines (aim at them for the number), and a ghost hull playing the menu's bump, turn and brake on the real
  vehicle, labelled with its motion factor (Display: Ghost hull plays the motion preview). The menu and the world share
  one preview clock.
- New tests: `tests/test_generate.lua`, `tests/test_handling.lua`, more checks in the smoke, panel and net tests, and a dedicated-server self-test
  (`run_gen.txt`) that drops generated hulls from 400 units and measures where they rest, plus `run_grip.txt`, which
  measures how the game combines tyre and ground friction, and `run_friction.txt`, the full experiment (40 pairs,
  controls for speed, mass and drag), which found the rule the handling readout now uses:
  grip = 0.907 x min(tyre x ground, 1).
- **Russian.** Every menu, HUD and message text follows Garry's Mod's language setting; set it to Russian and the tool
  speaks Russian. Numbers stay exact (one entry covers a sentence whatever its numbers), the layout was checked to fit
  the longer words, and a new test (`tests/test_lang.lua`) fails if a sentence is added without a translation.
- **Server owners can restrict the tool.** Admin mods that speak CAMI (ULX, SAM, sAdmin and others) get a
  `Smarter Suspension` privilege, held by every user by default. Without one, `smarter_suspension_access` sets who may
  use it: 0 everyone (default), 1 admins, 2 superadmins.
- **Ownership is checked without prop protection too.** With a CPPI prop protection addon, its own tool rules decide
  (buddies, admins). Without one, a prop another player spawned can no longer be picked.
- **One autorun file.** `lua/autorun/smarter_suspension.lua` loads everything; the copies check moved to
  `lua/smarter_suspension/copies.lua`.
- **The preview is sent as fixed fields** instead of `net.WriteTable`, and a new test (`tests/test_net.lua`) checks
  it arrives unchanged.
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
