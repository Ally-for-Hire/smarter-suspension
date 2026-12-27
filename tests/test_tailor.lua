-- The per-vehicle search (tailor.lua) and its ride model (ride.lua), offline: luajit tests/test_tailor.lua
function include(p) return dofile("lua/" .. p) end
local S = dofile("lua/smarter_suspension/tailor.lua")
local R, checks, fails = S.Ride, 0, 0
local function ok(c, name) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. name) end end
local function car(mass, xs, T, h, r, ox, oy, len, wid)
	local H = { mass = mass, Ip = mass * (len ^ 2 + 9) / 12, Ir = mass * (wid ^ 2 + 9) / 12, axles = #xs, wheels = {}, mwlo = mass * 0.02, mwhi = mass * 0.12,
		box = { -len / 2 - ox, len / 2 - ox, -1.5, wid / 2 } }
	for s = -1, 1, 2 do for i, x in ipairs(xs) do H.wheels[#H.wheels + 1] = { x = x - ox, y = s * T - oy, z = -h, r = r, m = mass * 0.06, ax = i } end end
	return H
end
local Hs = { scout = car(350, { -60, 0, 60 }, 50, 10, 16, 0, 0, 142, 95), heavy = car(2800, { -105, -52, 0, 52, 105 }, 66, 22, 24, 0, 0, 237, 95),
	off = car(1400, { -85, -28, 28, 85 }, 58, 30, 20, 18, 14, 190, 95) }
local function backwards(v)
	local o = { mass = v.mass, Ip = v.Ip, Ir = v.Ir, box = { -v.box[2], -v.box[1], v.box[3], v.box[4] }, wheels = {} }
	local function turn(p) return { -p[1], p[2], p[3] } end
	for i, w in ipairs(v.wheels) do local e = w.e[1]
		o.wheels[i] = { x = -w.x, y = w.y, z = w.z, r = w.r, m = w.m, a = { turn(w.a[1]), turn(w.a[2]) }, e = { { a = turn(e.a), k = e.k, c = e.c, p = e.p, stop = e.stop } } } end
	return o
end
local function over(v, road) -- how a drive over a road of tall bumps ends: did it fall over, did it get across
	R.setcourse(road, 1, v)
	local tr, dead = R.run(v, road, road.speed, { sub = 2 })
	return dead, not dead and tr[#tr][4] >= road.len - 260
end
local tries = tonumber(arg and arg[1]) or 200
local seen = {}
for name, H in pairs(Hs) do
	math.randomseed(3)
	local t0 = os.clock()
	local choices, plain = S.search(H, {}, tries)
	ok(choices, name .. ": finds layouts (" .. tostring(plain) .. ")")
	if choices then
		local fig = S.pick(choices, 1e9, 0)
		print(("%-6s %.1f s: %d choices, hull turns %.1f deg/s at its smoothest, best ordinary springs %.1f; lean %.1f to %.1f"):format(name, os.clock() - t0, #choices, fig.rate,
			math.min(plain[1].rate, plain[2].rate, plain[3].rate), fig.lean, S.pick(choices, 0, 0).lean))
		ok(#plain == 3 and fig.move < math.min(plain[1].move, plain[2].move, plain[3].move), name .. ": steadier than ordinary springs on roads it did not practise on")
		local usual = S.straight(H, 2, 0.7)
		local bar = S.standard(H, usual)
		local most = S.MAX_BACK * S.ride(H, usual, {}, { free = true, tall = bar }).back
		ok(bar.must, name .. ": ordinary springs cross some height of tall bumps")
		for i, c in ipairs(choices) do
			local v, sum, mx, my, safe = S.build(H, c.P), 0, 0, 0, true
			for _, w in ipairs(v.wheels) do
				sum, mx, my = sum + w.Q, mx + w.Q * w.x, my + w.Q * w.y
				local A, B = w.a[1], w.a[2]
				local up, push = R.margin(w)
				if math.sqrt((A[1] - B[1]) ^ 2 + (A[2] - B[2]) ^ 2 + (A[3] - B[3]) ^ 2) / 2 < 59.9 or not w.e[1].stop and (up < 30 or push < 2.5) then safe = false end
			end
			local flat = { lumps = {}, hills = {}, slow = { 1e9, 1e9 }, len = 2500 } R.setcourse(flat, 1, v)
			local tilt = 0 for _, q in ipairs((R.run(v, flat, 300, {}))) do tilt = math.max(tilt, math.abs(q[1]), math.abs(q[2])) end
			ok(c.step <= S.TICK_LIMIT and c.constraints <= 50 and c.lean <= S.MAX_LEAN and c.back <= most + 1e-6 and c.stuck == 0, name .. ": choice " .. i .. " is inside every limit")
			for _, u in ipairs({ v, backwards(v) }) do
				local fell, across = over(u, bar.road)
				ok(not fell and across, name .. ": choice " .. i .. " crosses the tall bumps that ordinary springs cross, both ways")
				ok(not bar.full or not over(u, bar.full), name .. ": choice " .. i .. " does not fall over where ordinary springs only hang")
			end
			ok(math.abs(sum / (H.mass * 600) - 1) < 1e-6 and math.abs(mx / sum) < 1e-6 and math.abs(my / sum) < 1e-6, name .. ": preloads balance the true centre of mass")
			ok(safe and tilt < 0.2, name .. ": ropes spread wide, no wheel near snapping through, level on flat ground")
		end
		-- the dials: Firmness is a limit on the lean that is kept whenever the vehicle can be that flat, and allowing more lean never
		-- makes the ride worse; the reverse dial never makes reverse worse
		local all = choices choices = {} for _, c in ipairs(all) do if (c.P[1].hold or 0) == 0 then choices[#choices + 1] = c end end
		local flat = 1e9 for _, c in ipairs(choices) do flat = math.min(flat, c.lean) end
		for q = 0, 10 do local a, b
			for x = 0, 10 do
				local c, d = S.pick(choices, x * 0.4, q / 10), S.pick(choices, q * 0.4, x / 10)
				ok(c.lean <= 1.1 * math.max(x * 0.4, flat), name .. ": leans no more than asked")
				ok(q > 0 or not a or c.move <= a.move, name .. ": more lean allowed is never rougher") ok(not b or d.back <= b.back, name .. ": steadier in reverse is steadier in reverse")
				a, b = c, d end end
		for _, c in ipairs(choices) do
			ok(fig.move <= c.move and S.pick(choices, 1e9, 1).back <= c.back * 1.001, name .. ": the ends are the best there is") end
		for i, P in ipairs({ S.straight(H, 1.4, 1), S.straight(H, 2, 0.7), S.straight(H, 3, 0.45) }) do -- those that keep the search's own limits
			ok(not S.ride(H, P, {}, { tall = bar, most = most }) or S.pick(choices, plain[i].lean, 0).move <= plain[i].move + 1e-9, name .. ": never rougher than ordinary springs that lean as much") end
		for _, x in ipairs({ 0 / 0, 1e300, -1e300 }) do ok(S.pick(choices, x, x), name .. ": a silly dial value still picks") end
		for q = 0, 10 do local c = S.pick(all, q * 0.4, 0.5, false) ok((c.P[1].hold or 0) == 0, name .. ": the box off, no held springs")
			c = S.pick(all, q * 0.4, 0.5, true) ok((c.P[1].hold or 0) == 0 or c.lean <= 1.25 * math.max(q * 0.4, flat), name .. ": held springs keep to the lean asked for") end
		seen[#seen + 1] = { H, fig.P }
	end
end
-- how different two built suspensions are, axles matched front to rear: springs, damping and preload by ratio, the ends of ropes and springs by distance
local function apart(a, b)
	local va, vb, d, n = S.build(a[1], a[2]), S.build(b[1], b[2]), 0, 0
	local function wheel(v, axles, i) local ax = math.floor((i - 1) / 2 * (axles - 1) + 1.5) for _, w in ipairs(v.wheels) do if w.ax == ax and w.s > 0 then return w end end end
	for i = 1, 3 do local p, q = wheel(va, a[1].axles, i), wheel(vb, b[1].axles, i)
		for _, k in ipairs({ "k", "c", "p" }) do d, n = d + math.abs(math.log(p.e[1][k] / q.e[1][k])), n + 1 end
		for _, e in ipairs({ { p.a[1], q.a[1] }, { p.a[2], q.a[2] }, { p.e[1].a, q.e[1].a } }) do local l = 0
			for k, o in ipairs({ "x", "y", "z" }) do l = l + (e[1][k] - p[o] - e[2][k] + q[o]) ^ 2 end d, n = d + math.sqrt(l) / 100, n + 1 end end
	return d / n
end
for i = 1, 3 do local a, b = seen[i], seen[i % 3 + 1] ok(a and b and apart(a, b) > 0.25, ("no two vehicles get the same suspension (%.2f apart)"):format(a and b and apart(a, b) or 0)) end
do -- a dupe's record keeps ordinary springs as they are, even firmer or less damped than the search itself goes
	local M, V = dofile("lua/smarter_suspension/record.lua"), function(x, y, z) return setmetatable({ x = x, y = y, z = z }, { __index = { Dot = function(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end } }) end
	local P, plain = S.straight(Hs.scout, 5.43, 0.08), {}
	P[1].f = 0.62 P[1].hold = 0.55
	for i = 1, 5 do plain[i] = { rate = 1, back = 1, lean = 1, move = 1 } end
	local rec = { free = 0, settings = { 0 }, frame = { V(1, 0, 0), V(0, 0, 1), V(0, 1, 0) }, mass = 350, comL = V(0, 0, 0), plain = plain, axles = #P, stations = {}, choices = { { P = P, move = 57.2089 } } }
	for i, w in ipairs(Hs.scout.wheels) do rec.stations[i] = { centerL = V(w.x, w.y, w.z), radius = w.r, wheelMass = w.m } end
	local got, why = M.unpack(M.pack(rec, S.KEPT), S.KEPT, S.LEAST, S.MOST, V)
	local same = got ~= nil for i, p in ipairs(got and got.choices[1].P or {}) do for _, k in ipairs(S.KEPT) do P[i].hold = P[i].hold or 0 same = same and math.abs(p[k] - P[i][k]) <= 1e-3 * math.max(1, math.abs(P[i][k])) end end
	ok(same, "a dupe keeps ordinary springs as they are: " .. tostring(why))
	M.round(rec.choices[1]) ok(got and got.choices[1].move == rec.choices[1].move, "and the original goes by the same figures")
end
do -- stopping early hands over the best so far
	local H, calls, last = Hs.scout, 0, 0
	math.randomseed(4)
	local t0 = os.clock()
	local choices, plain = S.search(H, {}, 5000, function(share, found)
		if not share then return end
		ok(share >= last and share <= 1, "progress only goes forward") calls, last = calls + 1, share
		return #found >= 8
	end)
	ok(choices and #plain == 3 and last == 1 and os.clock() - t0 < 60, "stopped early: still an answer, with the ordinary springs beside it")
	-- and a second search goes on from the first
	for _, lean in ipairs({ 0.2, 0.55, 3 }) do
		local had = S.pick(choices, lean, 0.5)
		local more = S.search(H, { from = { had.P } }, 20)
		ok(S.rough(S.pick(more, lean, 0.5), 0.5) <= S.rough(had, 0.5) * 1.0001, ("searching again never ends up rougher (%.2f deg)"):format(lean))
	end
end
do -- held springs: still on flat ground until a push beats the squeeze, one constraint more a wheel, refused where the engine showed them failing
	local H = car(500, { -120, -60, 0, 60, 120 }, 78, -4, 30, 0, 0, 260, 150) H.mwlo = nil
	for _, w in ipairs(H.wheels) do w.m = 25 end
	local held, plain = S.build(H, S.held(H, 0.4, 0.5)), S.build(H, S.straight(H, 2, 0.5))
	local step, _, _, _, n = S.checks(H, held)
	ok(step <= S.TICK_LIMIT and n == 50, ("ten wheels, held: %d constraints, step %.2f"):format(n, step))
	local function most(v, g) return math.max(R.lean(v, g, { react = 0 })) end
	ok(most(held, 0.3) < 0.2 and most(held, 0.3) < most(plain, 0.3) / 2, ("held stands still in a 0.3 g turn: %.2f against %.2f degrees"):format(most(held, 0.3), most(plain, 0.3)))
	for _, w in ipairs(held.wheels) do local e = w.e[1] ok(math.abs((e.k * e.p - e.stop.k * e.stop.p) / w.Q - 1) < 1e-9, "at rest spring and stop together carry the wheel's load") end
	for _, w in ipairs(H.wheels) do w.m = 6 end
	ok(select(2, S.build(H, S.held(H, 0.4, 0.5))) == "wheels too light for held springs", "wheels too light: refused")
	local big = car(15000, { -105, -52, 0, 52, 105 }, 66, 30, 24, 0, 0, 237, 95) big.mwlo = nil for _, w in ipairs(big.wheels) do w.m = 700 end
	ok(select(2, S.build(big, S.held(big, 0.4, 0.5))) == "too heavy for held springs", "a 15 t hull: refused")
	local a, b = { P = { { hold = 0.4 } }, move = 20, back = 20, lean = 0.6 }, { P = { { hold = 0 } }, move = 10, back = 10, lean = 0.5 }
	ok(S.pick({ a, b }, 0.5, 0, true) == a and S.pick({ a, b }, 0.5, 0) == b and S.pick({ a, b }, 0.3, 0, true) == a and S.pick({ { P = a.P, move = 1, back = 1, lean = 2 }, b }, 0.5, 0, true) == b, "the box picks held springs that are flat enough")
end
-- the measured failures must stay refused
do -- a wall no vehicle gets over: the drive ends early, and says so
	local H = Hs.scout
	local v, c = S.build(H, S.straight(H, 2, 0.7)), S.tall(H, 150)
	local fell, across = over(v, c)
	ok(not across, "a 150 high bump is not crossed")
	local flat = { lumps = {}, hills = {}, slow = { 1e9, 1e9 }, len = 2500 } R.setcourse(flat, 1, v)
	local tr = R.run(v, flat, 300, {})
	ok(tr[#tr][4] >= 2290, "a vehicle that keeps moving is never taken for a stuck one")
end
local w = { x = 0, y = 50, z = -10, r = 16, m = 7, a = { { 60, -30, -33 }, { -60, -30, -33 } }, e = { { a = { -13, 95, 50 }, k = 5176, c = 700, p = 10.9 } } }
R.prepare({ wheels = { w } })
ok((R.margin(w)) < 30, "a short slanted spring is seen as able to snap through")
local line = { mass = 500, Ip = 1e6, Ir = 1e6, axles = 1, wheels = { { x = 0, y = -40, z = -10, r = 16, m = 20, ax = 1 }, { x = 0, y = 40, z = -10, r = 16, m = 20, ax = 1 } } }
math.randomseed(1) local P2, why2 = S.search(line, {}, 20) ok(P2 == nil and why2, "two wheels in one line: refused with a reason")
do -- the stability check is the true worst motion of the hull, also when one axle is much stiffer than the others
	local H = car(900, { -60, 0, 60 }, 14, 12, 18, 0, 0, 100, 95) H.mwlo = nil -- narrow: on wide hulls roll decides alone
	local P = S.straight(H, 1.2, 0.3) P[3].f, P[3].z = 3, 0.9 -- one stiff axle: heave and pitch then move together
	local v = S.build(H, P) local step = S.checks(H, v)
	local rows, alone = {}, { 0, 0, 0 } -- how far each spring moves for a unit of every mass's motion: hull up, roll, pitch, then each wheel
	for i, w in ipairs(v.wheels) do
		local s = math.sqrt(2 * w.cw * S.STEP + w.kw * S.STEP ^ 2)
		local r = { s / math.sqrt(H.mass), s * w.y / math.sqrt(H.Ir), s * w.x / math.sqrt(H.Ip) }
		for k = 1, 3 do alone[k] = alone[k] + r[k] ^ 2 end
		for j = 1, #v.wheels do r[3 + j] = j == i and -s * w.flat / math.sqrt(w.m) or 0 end
		rows[i] = r
	end
	local function push(u) local a, l = 0, 0 for _, x in ipairs(u) do l = l + x * x end
		for _, r in ipairs(rows) do local d = 0 for k, x in ipairs(u) do d = d + r[k] * x end a = a + d * d end return a / l end
	math.randomseed(2)
	local u = {} for k = 1, 3 + #v.wheels do u[k] = math.random() - .5 end
	local top = push(u)
	for n = 1, 20000 do local x, size = {}, 0.5 * 0.9995 ^ n
		for k, a in ipairs(u) do x[k] = a + (math.random() - .5) * size end
		local p = push(x) if p > top then top, u = p, x end end
	ok(top <= step * 1.002 and top > step * 0.99, ("worst motion found by search %.3f, by the check %.3f"):format(top, step))
	ok(math.max(alone[1], alone[2], alone[3]) < step * 0.98, "heave, roll and pitch taken one by one read too low here")
end
do -- the simulator against drives on a dedicated server: ordinary springs on the bump lanes of gm_genesis at 300 units/s
	local half, lift = { 16, 16, 32 }, { { 4, 8 }, { 10, 16 }, { 12, 24 } }
	local function drive(H, f, z, kind, gap, n)
		local c = { lumps = {}, hills = {}, bumps = {}, slow = { 1e9, 1e9 } }
		for i = 0, n - 1 do c.bumps[i + 1] = { 2, 700 + i * gap, half[kind], lift[kind][1], lift[kind][2] } end
		c.sect, c.len = { { "", 600, 700 + (n - 1) * gap + 200 } }, 700 + (n - 1) * gap + 600
		local v = S.build(H, S.straight(H, f, z)) v.react = 0 R.setcourse(c, 1, v)
		return R.score((R.run(v, c, 300, {})), c.sect, R.TICK)[1][2]
	end
	local light = { mass = 500, Ip = 1001107, Ir = 266742, axles = 5, wheels = {} }
	local heavy = { mass = 3000, Ip = 5183447, Ir = 1763744, axles = 5, wheels = {} }
	for s = -1, 1, 2 do for i = 1, 5 do
		light.wheels[#light.wheels + 1] = { x = (i - 3) * 59.9, y = s * 78.1, z = 4.4, r = 30, m = 25, ax = i }
		heavy.wheels[#heavy.wheels + 1] = { x = (i - 3) * 37.65 + 1.6, y = s * 62.5, z = -2.4, r = 18.5, m = 150, ax = i } end end
	local off, n = 0, 0
	for _, q in ipairs({ { light, 1.41, 1, 128, 6, 16 }, { light, 1.41, 1, 64, 11, 26 }, { light, 1.41, 2, 128, 6, 19 }, { light, 1.41, 3, 256, 6, 21 }, { light, 1.41, 3, 128, 11, 22 },
		{ heavy, 1.8, 1, 128, 6, 19 }, { heavy, 1.8, 1, 64, 11, 22 }, { heavy, 1.8, 2, 128, 6, 27 }, { heavy, 1.8, 3, 256, 6, 52 }, { heavy, 1.8, 3, 128, 11, 24 } }) do
		local got = drive(q[1], q[2], 0.45, q[3], q[4], q[5]) n, off = n + 1, off + math.abs(math.log(got / q[6]))
		ok(math.abs(math.log(got / q[6])) < 0.3, ("bump %d every %d: engine %d deg/s, simulator %.0f"):format(q[3], q[4], q[6], got))
	end
	print(("simulator against the engine: %.0f%% off on average over %d drives"):format(100 * off / n, n))
end
print(("test_tailor: %d checks, %d failures"):format(checks, fails))
os.exit(fails == 0 and 0 or 1)
