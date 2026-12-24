-- Handling: what the tyres' grip lets the vehicle do, from where its wheels touch and what each carries. Pure Lua,
-- shared by the menu readout and the tests. Inputs are motion.lua's vehicle (wheels at x forward, y right of the
-- weight, each carrying m kg) and its metrics (tipping push, in g).
--
-- Dry friction does not care how many wheels share the load or how big they are: each wheel can push across the
-- ground with friction x its load, so the whole vehicle can corner or brake at friction (in g) until it would tip.
-- What wheel count, size and spacing do change: how hard it is to skid-steer (sideways sliding at each wheel, times
-- its distance from the middle), how high a step a wheel can climb, and where it tips. Those are computed here.
local M = {}

M.GROUND = 0.8 -- surfaceproperties.txt: concrete, dirt and the default ground are all 0.8
M.UNIT_M = 0.0254 -- one unit is an inch (the Sandbox speedometer and ACF count it so)
M.SPEEDS = { 10, 20, 30, 40 } -- km/h shown in the turning table

-- How much grip two touching surfaces really give, measured in the game (selftest run_friction.txt: 8 tyre x 5 ground
-- materials, drag and damping off, a line fitted to each whole slowdown). The engine multiplies the two surfaces'
-- friction, caps the result at 1, and the slide then slows at 0.907 of that x gravity:
--   grip = 0.907 x min(tyre x ground, 1)
-- Swapping tyre and ground gives the same; speed (100 to 300 units/s) and mass (25 to 400 kg) change nothing; a
-- frictionless ground gives exactly 0. All 32 pairs with product 0.1 or more fit within 2%; below 0.1 (ice on ice)
-- the game gives up to 9% less. The cap means any tyre on ordinary 0.8 ground with friction 1.25 or more grips the
-- same, 0.907 g: jeeptire (1.337) is already there, and stickier tyres only help on slippery ground.
M.SCALE, M.CAP = 0.907, 1
function M.combine(tyre, ground)
	return M.SCALE * math.min(math.max(0, tyre * ground), M.CAP)
end

function M.unitsPerSecond(kmh) return kmh / 3.6 / M.UNIT_M end

-- veh: motion.lua vehicle; mt: motion.lua metrics; opts: mu (the tyres' surface friction), G (gravity, units/s^2).
function M.analyse(veh, mt, opts)
	local mu = M.combine(opts.mu or 1, M.GROUND)
	local W, moment, yl, wl, yr, wr, rsum = 0, 0, 0, 0, 0, 0, 0
	local n = #veh.stations
	for _, st in ipairs(veh.stations) do
		local N = st.m or veh.mass / n
		W, moment, rsum = W + N, moment + N * math.abs(st.x), rsum + (st.r or 0)
		if st.y < 0 then yl, wl = yl + N * st.y, wl + N else yr, wr = yr + N * st.y, wr + N end
	end
	local out = { mu = mu }
	-- the corner / brake push, in g, before it slides or tips (whichever comes first)
	out.corner = math.min(mu, mt.tipLat or math.huge)
	out.slidesFirst = mu <= (mt.tipLat or math.huge)
	-- Skid-steer, turning in place with both sides driven: each side can push with friction x its load, so the sides
	-- make a turning moment of friction x W x B/2 (B: between the sides' load centres). Every wheel has to slide
	-- sideways as the hull turns, resisting with friction x load x its distance from the middle. Friction cancels: a
	-- tank pivots if (B/2) / (load-weighted mean distance) > 1, whatever the ground.
	local B = (wr > 0 and yr / wr or 0) - (wl > 0 and yl / wl or 0)
	out.steer = W > 0 and moment > 0 and (B / 2) / (moment / W) or math.huge
	-- A driven wheel against a step edge climbs it while the edge's push stays inside the friction cone: up to
	-- r (1 - 1 / sqrt(1 + friction^2)). Bigger wheels climb more, as on real tanks.
	local r = n > 0 and rsum / n or 0
	out.climb = r * (1 - 1 / math.sqrt(1 + mu * mu))
	-- tightest turn at each speed: v^2 / R may not pass the corner push
	out.turns = {}
	for i, kmh in ipairs(M.SPEEDS) do
		local v = M.unitsPerSecond(kmh)
		out.turns[i] = { kmh = kmh, radius = v * v / math.max(out.corner * opts.G, 1e-6) }
	end
	return out
end

-- Words, like motion.lua's. Steering: 1 is the bare minimum to pivot (the sides' push only just beats the sliding);
-- 1.5 leaves a third of the push spare to get it turning briskly. Climb: Source maps step stairs 8 units at a time.
function M.words(h, car)
	return {
		corner = h.slidesFirst and "SLIDES FIRST" or "TIPS FIRST",
		steer = car and "STEERED" or (h.steer >= 1.5 and "EASY" or (h.steer >= 1 and "HEAVY" or "WON'T PIVOT")),
		climb = h.climb >= 8 and "STAIRS" or "LOW",
		turn = h.slidesFirst and "SLIDES" or "TIPS",
	}
end

return M
