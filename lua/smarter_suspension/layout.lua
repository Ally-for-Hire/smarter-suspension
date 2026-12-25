-- Generated wheels: how many, how big, where and how heavy, from the hull alone. Pure Lua, shared by the server (it
-- plans and spawns them) and the tests. Everything is in the hull's frame: x forward, y right, z up, in units, with
-- box = { x0, x1, y0, y1, z0, z1 } the hull's extent (the baseplate and everything physically held to it).
--
-- The rule the build already follows still holds: a wheel's position is the ride height. So the wheels are placed
-- where the hull should stand, and the springs are preloaded to hold it exactly there, wherever the hull is now.
local M = {}

M.MAX_PER_SIDE = 8
M.FILL = 1.1   -- wheel spacing over diameter when the tool picks the count: neighbours 10% of a diameter apart
M.RATIO = 2.2  -- hull weight per wheel over wheel weight when Wheel mass is 0 (README Limits: about 2 to 2.5)

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

M.TRACK = 0.85 -- the track a generated row stands in for: 85% of the hull's length

-- Mean distance of n evenly spread wheels from the row's middle, over half the row (1 for two wheels, 1/2 for many).
function M.spreadFactor(n)
	if n < 2 then return 0 end
	local sum = 0
	for i = 0, n - 1 do sum = sum + math.abs(-1 + 2 * i / (n - 1)) end
	return sum / n
end

-- Where n wheels should sit to behave like a continuous track of length T (README: Handling). Two things set by where
-- the wheels touch cannot be fixed by springs:
--   turning: a skid-steered hull must slide its wheels sideways, so it resists turning by friction x load x distance
--            from the middle; a track spreads that evenly (mean distance T/4), n wheels over a span S at S/2 x f(n).
--   tipping end over end: about the end wheels (S/2) instead of the track's ends (T/2).
-- With s = S / T the two ratios to the track are 2 s f and s. Few wheels cannot match both, so s minimises the sum of
-- their squared errors: d/ds [(2sf - 1)^2 + (s - 1)^2] = 8f^2 s - 4f + 2s - 2 = 0 gives s = (2f + 1) / (4f^2 + 1).
-- Many wheels (f -> 1/2) give s = 1, the track itself; two wheels give s = 3/5.
function M.trackSpan(n)
	local f = M.spreadFactor(n)
	return (2 * f + 1) / (4 * f * f + 1), f
end
-- A setting as a number: typed console values and dupe data can be anything, NaN included.
local function num(v, default)
	v = tonumber(v)
	if not v or v ~= v or v == math.huge or v == -math.huge then return default end
	return v
end

-- How closely n wheels behave like the continuous track they stand in for (1 = exactly), with trackSpan's spacing:
-- the root mean square of the turning and end-over-end errors, (2sf - 1) and (s - 1). It rises fast and then flattens:
-- 2 wheels 0.68, 3 0.86, 5 0.91, 7 0.93, 9 0.95. An even count turns exactly like the odd count below it (4 like 3: its
-- mean distance from the middle is the same), so it buys nothing but a heavier contraption.
function M.trackMatch(n)
	if n < 2 then return 0 end
	local s, f = M.trackSpan(n)
	return 1 - math.sqrt(((2 * s * f - 1) ^ 2 + (s - 1) ^ 2) / 2)
end
M.WORTH = 0.03 -- the automatic count stops where two more wheels would bring the match up by less than this
-- The automatic count: odd, and the first where two more wheels add less than WORTH (5), within what fits.
function M.optimalCount(maxFit)
	local n = 3
	while n + 2 <= M.MAX_PER_SIDE and M.trackMatch(n + 2) - M.trackMatch(n) >= M.WORTH do n = n + 2 end
	return math.max(2, math.min(n, maxFit or n))
end

-- The whole layout from three choices, each optional (0 = the tool decides), plus the hull and its weight:
--   gen_length    the track's length on the ground (default 85% of the hull's). The wheels go where they act most like
--                 that track (trackSpan), so the physics is the track's, not the wheel count's.
--   gen_wheels    wheels along it, each side (default optimalCount: as few as act like the track, 5 when they fit)
--   gen_diameter  wheel size (default: about half the hull's height, as big as fits that many along the track)
-- and two that stay as they were: gen_height (hull bottom to ground) and gen_gap (wheel to hull side).
-- Stability is not a setting: when the length is left automatic, the wheels' middle goes under the weight and their
-- span is held between what keeps it from tipping end over end and what still pivots easily; when the gap is
-- automatic, the track is widened until a sideways push tips it only at M.STABLE x the tyres' grip. Anything the
-- player sets is used as set, and the plan warns if it can tip or will not pivot.
-- opts (optional): com = { x, y, z } (the weight's centre, hull frame), grip (g, default 0.907), autoGap.
M.STABLE = 1.25 -- automatic layouts tip only at 1.25 x the tyres' grip: a hard turn, a jolt or a slope cannot roll them
M.SMALLEST = 0.2 -- an automatic wheel is at least this share of the hull long: 18 units across stuck on 11 unit lumps (dedicated server)
M.EASY = 1.5    -- skid-steer ratio for an easy pivot (handling.words)
M.GAP_MAX = 0.6 -- automatic widening stops this far (x the hull's width) outside the hull
M.MAX_COUNT = 18 -- most wheels a side the player may ask for (the tank track tool's limit)
function M.layout(box, s, hullMass, opts)
	opts = opts or {}
	local L, W, H = box.x1 - box.x0, box.y1 - box.y0, box.z1 - box.z0
	local xc, yc = (box.x0 + box.x1) / 2, (box.y0 + box.y1) / 2
	local setLength = num(s.gen_length, 0) > 0
	local setRow = not setLength and num(s.gen_row, 0) > 0 -- older setting: wheels spread evenly over % of the hull
	local row = setLength and clamp(num(s.gen_length, 0), 16, 8000)
		or (setRow and clamp(num(s.gen_row, 0), 30, 120) / 100 * L or M.TRACK * L)
	local n = num(s.gen_wheels, 0) >= 1 and clamp(math.floor(num(s.gen_wheels, 0) + 0.5), 2, M.MAX_COUNT) or nil
	local d = num(s.gen_diameter, 0) > 0 and clamp(num(s.gen_diameter, 0), 8, 400) or nil
	local auto = { wheels = n == nil, size = d == nil }
	if not n then
		-- as many as fit at the size asked for (or the natural size), then the optimal count within that
		local dd = d or clamp(0.55 * H, 0.12 * L, 0.3 * L) -- the natural size, before fitting
		n = M.optimalCount(math.max(2, math.floor(row / (M.FILL * dd)) + 1))
	end
	-- Diameter: about half the hull's height (road wheels are about half a tank's hull height), kept between a fifth
	-- and a third of its length so a thin plate still gets real wheels, and no bigger than lets n wheels stand along the
	-- track's span a tenth of a diameter apart
	if not d then
		local span0 = M.trackSpan(n) * row
		d = clamp(math.min(clamp(0.55 * H, M.SMALLEST * L, 0.3 * L), n > 1 and span0 / ((n - 1) * M.FILL) or row), 8, 400)
	end
	local w = d -- the wheels are spheres (wheel_shape.lua): as wide as they are tall
	-- hull bottom to ground: Hull height (or 0.6 of the wheel size), raised or lowered by Ride height, so both sliders
	-- move the ghost wheels and the ground, and the build stands the hull exactly there
	local height = num(s.gen_height, 0) > 0 and clamp(num(s.gen_height, 0), 1, 2000) or 0.6 * d
	height = clamp(height + clamp(num(s.ride_offset, 0), -100, 100), 1, 2100)
	local ratio = num(s.wheel_ratio, 0) > 0 and num(s.wheel_ratio, 0) or M.RATIO
	local ground = box.z0 - height
	local com = opts.com or { x = xc, y = yc, z = (box.z0 + box.z1) / 2 }
	local grip = num(opts.grip, 0.907)
	local Hc = math.max(1, com.z - ground) -- the weight's height above the ground
	local need = M.STABLE * grip * Hc -- reach each way from the weight the outer wheels need so it slides before it tips
	local gap = clamp(num(s.gen_gap, 2), -500, 500)
	local half = W / 2 + gap + w / 2
	local function side() return math.min(yc + half - com.y, com.y - (yc - half)) end
	local widened = 0
	if opts.autoGap and side() < need then
		widened = math.min(need - side(), math.max(0, M.GAP_MAX * W - gap))
		gap = gap + widened
		half = W / 2 + gap + w / 2
	end
	local f = M.spreadFactor(n)
	local span = setRow and math.max(0, row - d) or math.max(M.trackSpan(n) * row, (n - 1) * d)
	local mid = xc
	if not setLength and not setRow then
		local lo, hi = 2 * need, f > 0 and 2 * side() / (M.EASY * f) or math.huge
		span = math.max(math.min(span, hi), lo, (n - 1) * d)
		span = math.min(span, math.max(1.5 * L, (n - 1) * d)) -- never far past the hull's own length
		local a, b = box.x0 + span / 2 - d / 2, box.x1 - span / 2 + d / 2
		mid = a <= b and clamp(com.x, a, b) or xc -- under the weight, the row not more than a wheel past either end
	end
	local out = {
		n = n, d = d, w = w, height = height, gap = gap, row = row, span = span, half = half,
		ground = ground, z = ground + d / 2, y = half,
		mass = clamp((hullMass or 0) / (2 * n) / ratio, 1, 50000),
		need = need, comH = Hc, grip = grip, mid = mid, widened = widened, auto = auto,
		match = M.trackMatch(n), nextGain = M.trackMatch(n + 2 - n % 2) - M.trackMatch(n),
		slots = {},
	}
	for side_ = -1, 1, 2 do
		for i = 1, n do
			local x = n > 1 and mid - span / 2 + (i - 1) * span / (n - 1) or mid
			out.slots[#out.slots + 1] = { x = x, y = yc + side_ * half, z = out.z, r = d / 2, side = side_ }
		end
	end
	return out
end

-- Moment of inertia of a solid sphere wheel (radius r, mass m): the same about every axis, so it has no axle of its
-- own; the build's rotation-only bearing gives it one, across the hull.
function M.inertia(r, m)
	local i = 2 / 5 * m * r * r
	return i, i, i
end

return M
