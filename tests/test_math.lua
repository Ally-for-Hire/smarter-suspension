-- Offline checks for lua/smarter_suspension/math.lua. Run: luajit tests/test_math.lua (from the repo root)
package.path = "./lua/?.lua;" .. package.path
local M = require("smarter_suspension.math")

local failures, checks = 0, 0
local function near(a, b, tol, what)
	checks = checks + 1
	if math.abs(a - b) > tol then
		failures = failures + 1
		print(("FAIL %s: got %.4f expected %.4f (tol %g)"):format(what, a, b, tol))
	end
end
local function truthy(v, what)
	checks = checks + 1
	if not v then failures = failures + 1 print("FAIL " .. what) end
end

local function sum(t, f) local s = 0 for i = 1, #t do s = s + f(t[i], i) end return s end
local g = 600
-- 3 wheels per side, 80 units apart, 60 units either side of the centre line.
local xs6 = { 80, 0, -80, 80, 0, -80 }
local ys6 = { -60, -60, -60, 60, 60, 60 }

local function base(over)
	local p = { xs = xs6, ys = ys6, sprungMass = 1060, gravity = g, frequency = 1.5, dampingRatio = 0.73,
		mode = M.MODE_FREQUENCY, bias = 0, travelAngle = 0, rideOffset = 0 }
	for k, v in pairs(over or {}) do p[k] = v end
	return p
end

-- 1. Symmetric hull reproduces the hand-worked numbers (1060 kg, 1.5 Hz, zeta 0.73).
do
	local r = M.plan(base())
	for i, s in ipairs(r.stations) do
		near(s.mass, 1060 / 6, 1e-6, "symmetric mass share " .. i)
		near(s.constant, 15693, 1, "symmetric constant " .. i)
		near(s.damping, 2431, 1, "symmetric damping " .. i)
		near(s.preload, 6.755, 0.01, "symmetric preload " .. i)
		near(s.frequency, 1.5, 1e-9, "symmetric frequency " .. i)
	end
	truthy(not r.unsupported, "symmetric hull is supported")
end

-- 2. MT-8 calibration: 20000 / 3000 on 1265.262 kg over six stations is ~1.55 Hz, zeta ~0.73, sag ~6.33.
do
	local r = M.plan(base({ sprungMass = 1265.262, overrideConstant = 20000, overrideDamping = 3000 }))
	local s = r.stations[1]
	near(s.frequency, 1.55, 0.01, "MT-8 frequency")
	near(s.zeta, 0.73, 0.01, "MT-8 damping ratio")
	near(s.preload, 6.33, 0.01, "MT-8 sag")
end

-- 3. Off-centre centre of mass: force and both moments balance, front carries more, hull stays level.
do
	local xs, ys = {}, {}
	for i = 1, 6 do xs[i] = xs6[i] - 25 ys[i] = ys6[i] + 7 end -- COM 25 forward, 7 left of geometry
	for _, mode in ipairs({ M.MODE_FREQUENCY, M.MODE_STIFFNESS }) do
		local r = M.plan(base({ xs = xs, ys = ys, mode = mode }))
		local st = r.stations
		near(sum(st, function(s) return s.load end), r.weight, 1e-6, "total force mode " .. mode)
		near(sum(st, function(s, i) return s.load * xs[i] end), 0, 1e-6, "pitch moment mode " .. mode)
		near(sum(st, function(s, i) return s.load * ys[i] end), 0, 1e-6, "roll moment mode " .. mode)
		truthy(st[1].load > st[3].load, "front wheel carries more than rear, mode " .. mode)
		-- Spring force at the built height equals each wheel's load, so no wheel moves: level hull.
		for i, s in ipairs(st) do near(s.constant * s.preload, s.load, 1e-6, "level force wheel " .. i) end
		if mode == M.MODE_STIFFNESS then
			near(st[1].constant, st[3].constant, 1e-9, "equal stiffness mode has equal constants")
			truthy(st[1].preload > st[3].preload, "equal stiffness mode: heavy end gets more preload")
		else
			near(st[1].preload, st[3].preload, 1e-9, "equal frequency mode has equal preload")
		end
	end
end

-- 4. Wheels in one line (no lateral spread) must not produce NaN or a singular solve.
do
	local r = M.plan(base({ xs = { 60, 0, -60 }, ys = { 0, 0, 0 }, sprungMass = 300 }))
	for i, s in ipairs(r.stations) do truthy(s.constant == s.constant and s.constant > 0, "inline wheel " .. i) end
	near(sum(r.stations, function(s) return s.load end), 300 * g, 1e-6, "inline total force")
end

-- 5. Travel angle: preload scales with cos(angle), ride offset is added along the travel axis.
do
	local a = M.plan(base({ travelAngle = 30 })).stations[1]
	local b = M.plan(base()).stations[1]
	near(a.preload, b.preload * math.cos(math.rad(30)), 1e-9, "angled preload")
	local c = M.plan(base({ rideOffset = 5 })).stations[1]
	near(c.preload, b.preload + 5, 1e-9, "ride offset adds preload")
end

-- 6. Front bias stiffens the front, softens the rear, and still levels the hull.
do
	local r = M.plan(base({ bias = 0.25 }))
	local st = r.stations
	near(st[1].constant / st[2].constant, 1.25, 1e-9, "front bias +25%")
	near(st[3].constant / st[2].constant, 0.75, 1e-9, "rear bias -25%")
	for i, s in ipairs(st) do near(s.constant * s.preload, s.load, 1e-6, "biased level force " .. i) end
end

-- 7. Centre of mass outside the wheels is flagged, never a negative load.
do
	local xs = {}
	for i = 1, 6 do xs[i] = xs6[i] - 200 end
	local r = M.plan(base({ xs = xs }))
	truthy(r.unsupported, "COM outside support is flagged")
	for i, s in ipairs(r.stations) do truthy(s.load > 0, "load stays positive " .. i) end
end

-- 8. Bump angle: a 12 unit bump on a 42 radius wheel pushes ~44 degrees back; no bump = vertical.
near(M.bumpAngle(42, 12), 44.4, 0.1, "bump angle r42 h12")
near(M.bumpAngle(42, 0), 0, 1e-9, "no bump, no angle")

-- Physics-step stability, on the rigs measured natively (selftest ss_stiffprobe.lua): six 100 kg wheels at x -70/0/70,
-- y +-60, 150000 a wheel with the damper capped at 4092, on a 180 x 90 x 6 plate. 1100 kg rattled, 2200 kg stayed steady.
do
	local xs, ys, wms = { -70, 0, 70, -70, 0, 70 }, { -60, -60, -60, 60, 60, 60 }, { 100, 100, 100, 100, 100, 100 }
	local function plate(m) -- roll and pitch inertia of the plate, kg in^2
		local a, b, c = 180, 90, 6
		return m * (b * b + c * c) / 12, m * (a * a + c * c) / 12
	end
	local function rigSt(k, c) local st = {} for i = 1, 6 do st[i] = { k, c } end return st end
	local dt = 1 / 66
	local Ir1, Ip1 = plate(1100)
	local q1, m1 = M.stepCheck(rigSt(150000, 4092), xs, ys, wms, 1100, Ir1, Ip1, dt)
	local Ir2, Ip2 = plate(2200)
	local q2 = M.stepCheck(rigSt(150000, 4092), xs, ys, wms, 2200, Ir2, Ip2, dt)
	local q3 = M.stepCheck(rigSt(130000, 4092), xs, ys, wms, 1100, Ir1, Ip1, dt)
	truthy(q1 > 4 and m1 == "roll", ("1100 kg at 150000 is past what a step can follow, in roll: Q %.2f"):format(q1))
	truthy(q2 < 4, ("2200 kg at 150000 is under it: Q %.2f"):format(q2))
	truthy(q3 > M.STEP_Q, ("1100 kg at 130000 (steady natively, Q %.2f) is still past the safety margin"):format(q3))
	local sk, sd = M.stabilize(rigSt(150000, 4092), xs, ys, wms, 1100, Ir1, Ip1, dt)
	local st = rigSt(150000 * sk, 4092 * sd)
	truthy(sk == 1 and sd < 1 and M.stepCheck(st, xs, ys, wms, 1100, Ir1, Ip1, dt) <= M.STEP_Q + 1e-6,
		("stabilize: damping eased first (sk %.2f, sd %.2f), then inside the limit"):format(sk, sd))
	local hk, hd = M.stabilize(rigSt(600000, 4092), xs, ys, wms, 1100, Ir1, Ip1, dt)
	truthy(hk < 1 and M.stepCheck(rigSt(600000 * hk, 4092 * hd), xs, ys, wms, 1100, Ir1, Ip1, dt) <= M.STEP_Q + 1e-6,
		("stabilize: springs alone past the margin are softened too (sk %.2f)"):format(hk))
	local ok1, ok2 = M.stabilize(rigSt(150000, 4092), xs, ys, wms, 2200, Ir2, Ip2, dt)
	truthy(ok1 == 1 and ok2 > 0.85, ("stabilize only takes the safety margin from a build that was steady (%.2f)"):format(ok2))
	ok1, ok2 = M.stabilize(rigSt(120000, 3500), xs, ys, wms, 2200, Ir2, Ip2, dt)
	truthy(ok1 == 1 and ok2 == 1, "stabilize leaves a build inside the margin alone")
end

print(("%d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
