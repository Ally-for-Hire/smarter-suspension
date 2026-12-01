# Smarter Suspension: visual design rules

Goal: clearly Half-Life 2, but refined, and nothing that reads as a stock Garry's Mod tool. It should feel ported, like
an addition that shipped with the game. Keep the signature elements, refine the execution, and stay consistent across
every part of the tool.

## Keep (identity)
- HEV amber, rounded black boxes, weapon-selection slots, HEV corner brackets, Trebuchet text, `HudNumbers` digits when the
  client scheme has them, stock HL2 sounds (`common/wpn_*`, `items/suitchargeok1`, `player/suit_*`).
- Sparse by default. The world shows selection brackets and one spring beam per wheel; everything else is on demand
  (aim at it). Numbers live in one card beside the crosshair, never floating.

## Refine (execution)
- **One shape language.** Rounded boxes (radius 4 to 6) with a thin amber outline for every panel, in the HUD and in the
  menu alike. Sharp brackets and ticks are the only angular motif, and they only mark things in the world. Never mix in
  stock Derma widgets.
- **Fixed colour meaning.** Amber = information and wheels, orange = baseplate, white = focus (what you are aiming at),
  red = warning or a real stop, blue = physical axle. Do not use a colour for decoration.
- **Motion has a job.** Ease-out for arrivals (`outCubic`), a short grow on the current slot, a tick sound when aim
  lands on a new wheel. No idle pulsing beyond the current step.
- **Show, do not tell.** Prefer a physical thing in the world (rail, bracket, beam) to a number; add a number only behind
  aim.
- **Readable.** One `HUD size` setting (`smarter_suspension_ui_scale`) scales all HUD elements and fonts together. Menu
  boxes are solid, because the spawn menu itself can be translucent.

## Never (the GMod tells)
- Stock tool-gun hint panel, stock crosshair, stock halo glow, stock Derma sliders/checkboxes/buttons, rope-material
  markers, or the generic laser material on everything.

## Where it lives
`lua/smarter_suspension/cl_fx.lua` (HUD, world, menu controls), `tests/test_fx_smoke.lua` (headless checks),
`tools/make_art.py` (README and Workshop art, drawn with the same palette and shapes).
