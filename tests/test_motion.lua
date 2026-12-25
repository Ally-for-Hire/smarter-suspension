-- Checks for lua/smarter_suspension/motion.lua (run: luajit tests/test_motion.lua from the repo root).
local Mo = dofile("lua/smarter_suspension/motion.lua")
local Ma = dofile("lua/smarter_suspension/math.lua")

local fails, checks = 0, 0
local function ok(cond, msg)
	checks = checks + 1
	if not cond then fails = fails + 1 print("FAIL " .. msg) end
end
local function near(a, b, tol, msg) ok(math.abs(a - b) <= tol, ("%s: %g vs %g"):format(msg, a, b)) end

local function tank(f, zeta, h)
	local cfg = { frequency = f, damping_ratio = zeta, mode = 1, bias = 0, override_constant = 0, override_damping = 0 }
	local v = Mo.example(Ma.plan, cfg)
	if h then -- move the weight: wheel centres sit h below it
		v.h = h
		for _, s in ipairs(v.stations) do s.z = -h end
	end
	return v
end

-- 1. Steady lean on a symmetric tank matches the closed form a W / (sum k y^2 - g W), W = m H + sum(wm r): H = h + r is
--    the hull weight's height above the ground and each wheel's weight sits r up. The wheels' tilt is locked to the
--    hull, so it leans about the tyres' contact and the wheels' own weight leans it too.
do
	local v = tank(1.5, 0.7, 10)
	local a = Mo.HARD * Mo.G
	local z, th, ph = Mo.static(v, 0, a)
	local ky2 = 0
	for _, s in ipairs(v.stations) do ky2 = ky2 + s.k * s.y * s.y end
	local H = v.h + v.radius
	near(Mo.arm(v), H, 1e-9, "lever is the weight's height above the ground")
	local W = v.mass * H + v.wheelMass * v.radius
	near(Mo.moment(v), W, 1e-9, "lever: hull mass x height plus wheel mass x axle height")
	local want = a * W / (ky2 - Mo.G * W)
	near(math.abs(ph), want, 1e-9, "closed-form lean")
	-- the wheels' share: the same tank with weightless wheels leans less, by the ratio of the levers
	local light = tank(1.5, 0.7, 10)
	light.wheelMass = 0
	local _, _, phl = Mo.static(light, 0, a)
	near(math.abs(phl), a * v.mass * H / (ky2 - Mo.G * v.mass * H), 1e-9, "weightless wheels: hull lever only")
	ok(math.abs(ph) > 1.2 * math.abs(phl), ("100 kg wheels lean the 1500 kg example noticeably harder: %.2f vs %.2f deg")
		:format(math.deg(math.abs(ph)), math.deg(math.abs(phl))))
	near(z, 0, 1e-6, "no heave in a symmetric turn")
	near(th, 0, 1e-9, "no pitch in a symmetric turn")
	ok(ph < 0, "turning left leans the right side down")
	local _, th2 = Mo.static(v, a, 0)
	ok(th2 < 0, "braking dips the nose")
end

-- 2. A weight down at ground level (and weightless wheels) does not lean at all; bigger wheels (weight higher off the
--    ground) lean more.
do
	local low = tank(1.5, 0.7, -20)
	low.wheelMass = 0
	local _, _, ph = Mo.static(low, 0, 300)
	near(ph, 0, 1e-12, "weight at the ground gives no lean")
	local small, big = tank(1.5, 0.7), tank(1.5, 0.7)
	for _, s in ipairs(big.stations) do s.r = 40 end
	local _, _, p1 = Mo.static(small, 0, 300)
	local _, _, p2 = Mo.static(big, 0, 300)
	ok(math.abs(p2) > 1.4 * math.abs(p1), ("bigger wheels lean more: %.4f > %.4f"):format(p2, p1))
	-- what players felt: a heavy tank at 1.5 Hz leans a lot in a hard turn, at 3 Hz it is flat
	ok(Mo.words(Mo.metrics(tank(1.5, 0.7))).lean == "LEANS A LOT", "1.5 Hz leans a lot")
	ok(Mo.words(Mo.metrics(tank(3, 0.45))).lean == "FLAT", "3 Hz is flat")
end

-- 3. Stiffer springs lean less; a very soft, tall hull tips over (static solve reports it).
do
	local soft, firm = Mo.metrics(tank(1.0, 0.7)), Mo.metrics(tank(2.5, 0.7))
	ok(firm.lean < soft.lean, "firmer leans less")
	ok(firm.dive < soft.dive, "firmer dives less")
	local wobbly = tank(0.3, 0.7, 400)
	local mt = Mo.metrics(wobbly)
	ok(mt.tips or mt.lean > 20, "very soft and tall tips over or leans hugely")
	local limp = Mo.example(Ma.plan, { frequency = 1.5, damping_ratio = 0.7, mode = 1, bias = 0, override_constant = 50, override_damping = 0 })
	ok(Mo.static(limp, 0, 300) == nil and Mo.metrics(limp).tips, "springs weaker than the tipping term report a tip-over")
	local fr = Mo.scene(limp, "turn")
	ok(math.abs(fr[#fr].ph) <= 0.5 + 1e-9, "a tipping hull stays bounded")
end

-- 4. More damping never adds bounces and settles no slower; the bump scene returns to rest.
do
	local lo, mid, hi = Mo.metrics(tank(1.5, 0.2)), Mo.metrics(tank(1.5, 0.5)), Mo.metrics(tank(1.5, 0.9))
	ok(lo.bounces >= mid.bounces and mid.bounces >= hi.bounces, ("bounces fall with damping: %d %d %d"):format(lo.bounces, mid.bounces, hi.bounces))
	ok(lo.settle >= hi.settle, ("settle time falls with damping: %.2f %.2f"):format(lo.settle, hi.settle))
	ok(lo.bounces >= 2, "zeta 0.2 bounces at least twice")
	local fr = Mo.scene(tank(1.5, 0.7), "bump", { bump = 12 })
	local last = fr[#fr]
	ok(math.abs(last.z) < 0.6 and math.abs(last.th) < 0.005, "bump scene ends near rest")
	local pk = 0
	for _, f in ipairs(fr) do pk = math.max(pk, math.abs(f.z)) end
	ok(pk > 1 and pk < 12 * 1.6, ("bump heave is visible but bounded: %.2f"):format(pk))
	ok(#fr == math.floor(fr.dur * Mo.FPS + 0.5) + 1, "frame count matches duration")
end

-- 5. Turn and brake scenes reach the static answer while held, and recover after release.
do
	local v = tank(2.0, 0.7)
	local _, th, ph = Mo.static(v, 0, Mo.HARD * Mo.G)
	local fr = Mo.scene(v, "turn")
	local held = fr[math.floor(1.9 * Mo.FPS)]
	near(held.ph, ph, math.abs(ph) * 0.08, "turn scene settles to the static lean")
	ok(math.abs(fr[#fr].ph) < math.abs(ph) * 0.15, "lean recovers after the turn")
	local _, thb = Mo.static(v, Mo.HARD * Mo.G, 0)
	local frb = Mo.scene(v, "brake")
	near(frb[math.floor(1.9 * Mo.FPS)].th, thb, math.abs(thb) * 0.08, "brake scene settles to the static dive")
	ok(th == 0 or math.abs(th) < 1e-9, "turn has no pitch")
end

-- 6. Whole-vehicle tip-over: closed form on stiff springs, a tall narrow vehicle topples, the example tank does not.
do
	local function custom(side, r, zc, f)
		local xs, ys = { 60, -60, 60, -60 }, { -side, -side, side, side }
		local p = Ma.plan({ xs = xs, ys = ys, sprungMass = 1000, gravity = Mo.G, frequency = f, dampingRatio = 0.7, mode = 1,
			bias = 0, travelAngle = 0, rideOffset = 0, overrideConstant = 0, overrideDamping = 0, overridePreload = -1 })
		local v = { mass = 1000, h = -zc, radius = r, wheelMass = 0, stations = {} }
		for i = 1, 4 do v.stations[i] = { x = xs[i], y = ys[i], z = zc, r = r, k = p.stations[i].constant, c = p.stations[i].damping, m = p.stations[i].mass } end
		return v
	end
	-- very stiff springs barely lean, so the push to tip approaches half track / height = 40 / 30
	local flat = Mo.tipping(custom(40, 30, 0, 30))
	near(flat.lat, 40 / 30, 0.01, "tip push on rigid springs")
	-- softer springs let the weight lean out, so it tips sooner; stiffer ones approach the rigid value
	local soft, stiff = Mo.tipping(custom(40, 30, -15, 0.8)), Mo.tipping(custom(40, 30, -15, 4))
	ok(soft.lat < stiff.lat and stiff.lat < 40 / 45 + 1e-9, ("softer tips sooner: %.3f < %.3f"):format(soft.lat, stiff.lat))
	-- big wheels close together: tips in a 0.5 g turn and the turn scene shows it rolling over
	local tall = custom(18, 40, -20, 2)
	local mt = Mo.metrics(tall)
	ok(mt.tip < 0.5 and Mo.words(mt).tip == "TOPPLES", ("big close wheels topple: %.2f g"):format(mt.tip))
	local fr = Mo.scene(tall, "turn")
	local pk = 0
	for _, f in ipairs(fr) do pk = math.max(pk, f.tip) end
	ok(pk > 1, ("turn scene rolls it over: %.2f rad"):format(pk))
	-- the example tank stays on its wheels
	local ex = tank(1.5, 0.7)
	local fe = Mo.scene(ex, "turn")
	local pe = 0
	for _, f in ipairs(fe) do pe = math.max(pe, f.tip) end
	ok(pe == 0 and Mo.words(Mo.metrics(ex)).tip == "STABLE", "example tank stays on its wheels")
	-- wheel centres above the weight (huge wheels, hull slung low) are handled: lean is a pendulum, not a tip
	local slung = custom(40, 60, 20, 1.5)
	local _, _, ph = Mo.static(slung, 0, 300)
	ok(ph ~= nil and Mo.tipping(slung).lat > 0, "hull slung below the axles is stable")
end

-- 7. The example tank uses the planner and the damper cap.
do
	local v = tank(3.0, 1.2)
	for _, s in ipairs(v.stations) do ok(s.c <= 3400 + 1e-6, "example damping is what a physics step can follow") end
	local w = Mo.words({ freq = 3, lean = 1, dive = 0.5, bounces = 1 })
	ok(w.freq == "MEDIUM" and w.lean == "SOME LEAN" and w.dive == "FLAT" and w.bounce == "ONE BOUNCE", "words")
end

-- 8. Simple mode: Firmness picks a hard-turn lean and the frequency is solved from the vehicle's own geometry.
do
	local S = Mo.SIMPLE
	near(Mo.targetLean(0), S.soft, 1e-9, "firmness 0 = soft lean")
	near(Mo.targetLean(50), S.mid, 1e-9, "firmness 50 = tuned-by-feel lean")
	near(Mo.targetLean(100), S.firm, 1e-9, "firmness 100 = firm lean")
	ok(Mo.targetLean(-20) == S.soft and Mo.targetLean(150) == S.firm, "firmness is clamped")
	local prev = 1e9
	for v = 0, 100, 5 do
		local l = Mo.targetLean(v)
		ok(l < prev, "firmer always leans less")
		prev = l
	end
	local function car(xs, ys, mass, z, r, f)
		local p = Ma.plan({ xs = xs, ys = ys, sprungMass = mass, gravity = Mo.G, frequency = f, dampingRatio = S.zeta, mode = 1,
			bias = 0, travelAngle = 0, rideOffset = 0, overrideConstant = 0, overrideDamping = 0, overridePreload = -1 })
		local v = { mass = mass, h = -z, radius = r, wheelMass = 0, stations = {} }
		for i = 1, #xs do v.stations[i] = { x = xs[i], y = ys[i], z = z, r = r, k = p.stations[i].constant, c = p.stations[i].damping, m = p.stations[i].mass } end
		return v
	end
	local function solved(xs, ys, mass, z, r, firm)
		local f = Mo.solveFrequency(car(xs, ys, mass, z, r, 1), Mo.targetLean(firm))
		return f, Mo.metrics(car(xs, ys, mass, z, r, f))
	end
	-- the user's testbed 5 layout: firmness 50 lands on the 3 Hz they tuned by feel, and on the target lean exactly
	local tbx, tby = { -71, 4, 79, -71, 4, 79 }, { -53, -53, -53, 53, 53, 53 }
	local f5, m5 = solved(tbx, tby, 1060, -11, 21, 50)
	near(f5, 3.0, 0.1, "testbed 5 at firmness 50 is about 3 Hz")
	near(m5.lean, S.mid, 0.01, "solved lean hits the target")
	-- same feel, different builds: a low, wide tank needs softer springs than a tall one
	local fLow = solved({ 80, -80, 80, -80 }, { -70, -70, 70, 70 }, 2000, 0, 15, 50)
	local fTall = solved({ 60, -60, 60, -60 }, { -40, -40, 40, 40 }, 1000, -20, 30, 50)
	ok(fLow < f5 and f5 < fTall, ("low wide < testbed 5 < tall: %.2f %.2f %.2f"):format(fLow, f5, fTall))
	-- the tall, narrow build on big wheels runs into the ceiling; a very wide one into the floor
	near(solved({ 58, -58, 58, -58 }, { -26, -26, 26, 26 }, 900, -18, 36, 75), S.fmax, 1e-9, "tall narrow build clamps at fmax")
	near(solved({ 80, -80, 80, -80 }, { -70, -70, 70, 70 }, 2000, 0, 15, 0), S.fmin, 1e-9, "very wide soft build clamps at fmin")
	-- a physical turret: its worst-case swing (kg x units) adds a moment g S to the hard turn's a W. Solved with it, the
	-- lean with the turret swung out hits the target; without it, the same springs lean less
	local function swung(v, S) v.swing = S return v end
	local fS = Mo.solveFrequency(swung(car(tbx, tby, 1060, -11, 21, 1), 3600), Mo.targetLean(50))
	ok(fS > f5 + 0.05, ("a swinging turret takes firmer springs: %.2f vs %.2f Hz"):format(fS, f5))
	near(Mo.metrics(swung(car(tbx, tby, 1060, -11, 21, fS), 3600)).lean, S.mid, 0.01, "turret swung out: lean hits the target")
	ok(Mo.metrics(car(tbx, tby, 1060, -11, 21, fS)).lean < S.mid, "same springs, no turret: leans less")
	local Wm = Mo.moment(car(tbx, tby, 1060, -11, 21, 3))
	local _, _, rSw = Mo.static(car(tbx, tby, 1060, -11, 21, 3), 0, Mo.HARD * Mo.G + Mo.G * 3600 / Wm)
	near(Mo.metrics(swung(car(tbx, tby, 1060, -11, 21, 3), 3600)).lean, math.abs(math.deg(rSw)), 1e-9,
		"metrics: the swing is a push of g S / W on top of the hard turn")

	-- auto bias (the firmest rear that costs no ride), on the layouts measured natively in ss_steertest.lua:
	-- weight ahead of the wheels' middle takes a strong rear bias, weight behind at most a slight one
	local function tune(xs, firm)
		local ys = { -41, -41, -41, 41, 41, 41 }
		local function build(f, b)
			local p = Ma.plan({ xs = xs, ys = ys, sprungMass = 1060, gravity = Mo.G, frequency = f, dampingRatio = S.zeta, mode = 1,
				bias = b, travelAngle = 0, rideOffset = 0, overrideConstant = 0, overrideDamping = 0, overridePreload = -1 })
			local v = { mass = 1060, h = 6, radius = 21, wheelMass = 600, stations = {} }
			local st, wms = {}, {}
			for i, s in ipairs(p.stations) do st[i], wms[i] = { s.constant, math.min(s.damping, Ma.wheelDamping(s.constant, 100, 1 / 66)) }, 100 end
			local _, ease = Ma.stabilize(st, xs, ys, wms, 1060, 1060 * 95 ^ 2 / 12, 1060 * 190 ^ 2 / 12, 1 / 66) -- a 190 x 95 plate
			for i = 1, 6 do
				local s = p.stations[i]
				v.stations[i] = { x = xs[i], y = ys[i], z = -6, r = 21, k = s.constant, c = st[i][2] * ease, m = s.mass }
			end
			return v
		end
		return Mo.simpleTune(build, firm)
	end
	local fA, bA = tune({ 51, -21, -93, 51, -21, -93 }, 50)
	local _, bB = tune({ 93, 21, -51, 93, 21, -51 }, 50)
	ok(bA <= -0.5, ("weight ahead: strong rear bias (%g)"):format(bA))
	ok(bB >= -0.25 and bB > bA, ("weight behind: at most a slight bias (%g)"):format(bB))
	ok(fA >= S.fmin and fA <= S.fmax, "tuned frequency in range")
end

-- 9. Rough ground: a row of staggered bumps rocks and pitches the hull, stays bounded, settles after, and softer
--    springs ride it more steadily (the trade-off against lean).
do
	local function wobble(f)
		local F = Mo.scene(tank(f, 0.45), "rough", { bump = 6, speed = 300, spacing = 60, count = 10, stagger = 0.5 })
		local s, n, rolled = 0, 0, 0
		for _, fr in ipairs(F) do
			s, n = s + fr.th ^ 2 + fr.ph ^ 2, n + 1
			rolled = math.max(rolled, math.abs(fr.ph))
		end
		return math.sqrt(s / n), rolled, F
	end
	local soft, rs, F = wobble(1.5)
	local firm = wobble(5)
	ok(rs > 0, "staggered bumps roll the hull")
	ok(soft < firm, ("softer rides a bump row more steadily: %.4f < %.4f"):format(soft, firm))
	ok(math.abs(F[#F].th) < 0.003 and math.abs(F[#F].ph) < 0.003, "hull settles after the bumps")
end

print(("%d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
