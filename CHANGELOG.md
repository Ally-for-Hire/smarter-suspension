# Changelog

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
