-- Handling maths (lua/smarter_suspension/handling.lua): grip, skid-steer, climbing and turning at speed, checked
-- against cases worked out by hand (luajit tests/test_handling.lua).
local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end
local function near(a, b, tol) return math.abs(a - b) <= (tol or 1e-9) * math.max(1, math.abs(b)) end

local H = dofile("lua/smarter_suspension/handling.lua")
local Lay = dofile("lua/smarter_suspension/layout.lua")
local G = 600

-- n wheels a side, evenly over span S, track B, total mass W shared evenly
local function veh(n, S, B, W, r)
	local v = { mass = W, stations = {} }
	for side = -1, 1, 2 do
		for i = 1, n do
			local x = n > 1 and -S / 2 + (i - 1) * S / (n - 1) or 0
			v.stations[#v.stations + 1] = { x = x, y = side * B / 2, r = r or 20, m = W / (2 * n) }
		end
	end
	return v
end
local flat = { tipLat = 5, tipLong = 5 } -- a vehicle that slides long before it tips

-- grip is what run_friction.txt measured on a dedicated server (within 2% for every pair it tried above product 0.1)
local measured = { { 1, 0.8, 0.7266 }, { 0.8, 0.8, 0.5802 }, { 0.5, 0.5, 0.2288 }, { 0.25, 0.8, 0.1829 },
	{ 1.337, 0.25, 0.3066 }, { 1.337, 0.8, 0.9068 }, { 3, 1, 0.9067 }, { 0.1, 1, 0.0906 } }
local fits = true
for _, m in ipairs(measured) do fits = fits and math.abs(H.combine(m[1], m[2]) / m[3] - 1) < 0.02 end
ok(fits, "grip matches the game's measured slowdowns within 2%")
ok(near(H.combine(1.337, 0.8), H.combine(0.8, 1.337)) and H.combine(5, 0.8) == H.combine(1.337, 0.8) and H.combine(0, 0.8) == 0,
	"tyre and ground count the same, grip stops rising at product 1, and no friction is no grip")
ok(near(H.unitsPerSecond(36), 10 / 0.0254), "36 km/h is 10 m/s, 393.7 units/s")

-- grip does not care how many wheels share the load or how big they are (dry friction: friction x load)
local many = H.analyse(veh(40, 200, 120, 2000, 8), flat, { mu = 1.337, G = G })
local few = H.analyse(veh(2, 100, 120, 2000, 60), flat, { mu = 1.337, G = G })
ok(near(many.corner, few.corner) and near(many.corner, H.combine(1.337, H.GROUND)), "same cornering grip with 40 small or 2 big wheels")

-- skid-steer: a continuous track of length L and track B pivots with ratio 2B/L (mean distance L/4); 400 wheels
-- spread over L stand in for it
local track = H.analyse(veh(400, 200, 120, 2000), flat, { mu = 1, G = G })
ok(near(track.steer, 2 * 120 / 200, 0.01), ("a track: steering ratio 2B/L = 1.2 (got %.3f)"):format(track.steer))
-- friction cancels out of steering: the same vehicle on more or less grip steers the same
local slick = H.analyse(veh(400, 200, 120, 2000), flat, { mu = 0.3, G = G })
ok(near(slick.steer, track.steer), "steering ratio does not depend on grip")
-- two wheels a side at the row's ends resist turning twice as hard as the track: ratio halves
local ends = H.analyse(veh(2, 200, 120, 2000), flat, { mu = 1, G = G })
ok(near(ends.steer, track.steer / 2, 0.01), ("two wheels at the ends steer at half the track's ratio (%.3f)"):format(ends.steer))
-- placed by layout.trackSpan they come back near the track
local s2 = Lay.trackSpan(2)
local placed = H.analyse(veh(2, s2 * 200, 120, 2000), flat, { mu = 1, G = G })
ok(placed.steer / track.steer > 0.8, ("two wheels placed to act like a track steer at %.0f%% of it"):format(100 * placed.steer / track.steer))
-- an uneven load (weight at the back) counts by load, not by wheel
local heavy = veh(2, 200, 120, 2000)
heavy.stations[1].m, heavy.stations[3].m, heavy.stations[2].m, heavy.stations[4].m = 200, 200, 800, 800
ok(near(H.analyse(heavy, flat, { mu = 1, G = G }).steer, (120 / 2) / 100), "steering weighs each wheel by its load")

-- climbing: r (1 - 1/sqrt(1 + mu^2)), so twice the wheel climbs twice the step
local c20 = H.analyse(veh(4, 200, 120, 2000, 20), flat, { mu = 1.337, G = G })
local c40 = H.analyse(veh(4, 200, 120, 2000, 40), flat, { mu = 1.337, G = G })
local mu = H.combine(1.337, H.GROUND)
ok(near(c20.climb, 20 * (1 - 1 / math.sqrt(1 + mu * mu))) and near(c40.climb, 2 * c20.climb), "climb grows with wheel radius")

-- turning at speed: v^2 / R stays under the corner push
for _, t in ipairs(many.turns) do
	local v = H.unitsPerSecond(t.kmh)
	ok(near(v * v / t.radius, many.corner * G), ("at %d km/h the turn uses exactly the grip"):format(t.kmh))
end
ok(many.turns[2].radius > many.turns[1].radius * 3.9, "twice the speed needs four times the turn")
-- a tall, narrow vehicle tips before it slides: the corner push is its tipping push, and it says so
local tall = H.analyse(veh(4, 200, 60, 2000), { tipLat = 0.5, tipLong = 2 }, { mu = 1.337, G = G })
ok(near(tall.corner, 0.5) and not tall.slidesFirst and H.words(tall).corner == "TIPS FIRST" and H.words(tall).turn == "TIPS",
	"tips before it slides: limited by tipping, said in words")

-- words
ok(H.words(track).steer == "HEAVY" and H.words(ends).steer == "WON'T PIVOT", "steering words: 1.2 heavy, 0.6 won't pivot")
ok(H.words(H.analyse(veh(400, 100, 120, 2000), flat, { mu = 1, G = G })).steer == "EASY", "a short wide tank steers easily")
ok(H.words(track, true).steer == "STEERED", "a car is steered, not skid-steered")
ok(H.words(c40).climb == "STAIRS" and H.words(H.analyse(veh(4, 200, 120, 2000, 10), flat, { mu = 1.337, G = G })).climb == "LOW",
	"climb words: map stairs are 8 units a step")

print(("handling test: %d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
