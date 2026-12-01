# Changelog

## 1.3.0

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
