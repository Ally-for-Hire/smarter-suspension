-- Works out one suspension for one vehicle: for every axle, where the two ropes and the spring end on the hull, how stiff
-- and how damped it is, and for every wheel the preload that holds its true share of the weight. It searches with the
-- ride model (ride.lua) over a short practice road, then picks the layout with the best worst case on roads it did not
-- practise on. Pure Lua. Vehicle H: mass, Ip, Ir (pitch and roll inertia), h (centre of mass above the wheel centres),
-- wheels = { { x, y, z, r, m, ax, Q } } from the centre of mass (forward, right, up; ax = axle number, rear first; Q = the
-- weight it carries, nil: worked out here),
-- axles (how many), box = { rear, front, bottom, half width }.
local R = include("smarter_suspension/ride.lua")
local S = { Ride = R }
local G, TICK = R.G, R.TICK
local sin, cos, rad, max, min, abs, sqrt, floor, random = math.sin, math.cos, math.rad, math.max, math.min, math.abs, math.sqrt, math.floor, math.random

-- Limits, each from an engine measurement (dedicated server, 66 ticks):
S.TICK_LIMIT = 3 -- per-tick push of springs and dampers: nothing under 3.6 shook apart, everything over 5 did
S.MIN_SPREAD = 60 -- rope ends from the middle: 15 let a wheel fold under braking (16 degrees of dive), 30 and up held
S.MIN_RISE, S.MIN_PUSH = 30, 2.5 -- a wheel must rise this far with its spring still pushing harder, up to this many times
-- its load. Layouts that lost their push after 5 to 10 units snapped through and stayed collapsed.
S.MAX_CONSTRAINTS = 50

S.KEYS = { "f", "z", "inn", "fw", "up", "yaw", "sp", "sx", "sy", "sz" }
-- f, z: frequency and damping ratio. inn, fw, up: the middle of the ropes' ends from the wheel (inward, forward, up).
-- yaw: which way the line between them runs (0 along the hull, 90 across it). sp: half their distance.
-- sx, sy, sz: the spring's end from the wheel (forward, outward, up).
S.LO = { f = 0.9, z = 0.2, inn = 0, fw = -1000, up = -1000, yaw = 0, sp = S.MIN_SPREAD, sx = -300, sy = -45, sz = 60 }
S.HI = { f = 4, z = 1.5, inn = 90, fw = 1000, up = 1000, yaw = 90, sp = 700, sx = 300, sy = 45, sz = 300 }
-- the part of that random starts are drawn from, and the size of a small change (long arms take bigger ones)
S.NEAR_LO = { f = 0.9, z = 0.3, inn = 0, fw = -90, up = -25, yaw = 0, sp = S.MIN_SPREAD, sx = -60, sy = -45, sz = 60 }
S.NEAR_HI = { f = 4, z = 1.5, inn = 90, fw = 90, up = 25, yaw = 90, sp = 140, sx = 60, sy = 45, sz = 300 }

-- layouts that rode well in the engine, rear axle to front, for the search to start from
S.KNOWN = {
	{ mw = 0.02, { f = 1.37, z = 1.05, inn = 0, fw = 38, up = 24, yaw = 90, sp = 68, sx = -60, sy = 18, sz = 283 }, { f = 1.45, z = 0.3, inn = 35, fw = -90, up = -25, yaw = 90, sp = 60, sx = 60, sy = 45, sz = 245 }, { f = 0.94, z = 0.36, inn = 2, fw = -77, up = -8, yaw = 67, sp = 81, sx = 60, sy = -4, sz = 300 } },
	{ mw = 0.02, { f = 1.61, z = 0.31, inn = 68, fw = -47, up = 2, yaw = 5, sp = 99, sx = 17, sy = 8, sz = 202 }, { f = 1.12, z = 1.38, inn = 60, fw = -27, up = 4, yaw = 2, sp = 72, sx = -55, sy = -17, sz = 260 }, { f = 1.63, z = 0.61, inn = 85, fw = 46, up = -3, yaw = 0, sp = 78, sx = -32, sy = -5, sz = 257 }, { f = 0.9, z = 0.58, inn = 71, fw = 90, up = -2, yaw = 15, sp = 86, sx = 60, sy = -22, sz = 140 }, { f = 0.9, z = 0.56, inn = 85, fw = 90, up = 25, yaw = 0, sp = 90, sx = -41, sy = 9, sz = 188 } },
	{ mw = 0.02, { f = 2.19, z = 0.44, inn = 78, fw = 43, up = -5, yaw = 14, sp = 60, sx = -60, sy = 42, sz = 143 }, { f = 2.27, z = 0.46, inn = 82, fw = 39, up = 12, yaw = 2, sp = 100, sx = -6, sy = 17, sz = 300 }, { f = 1.71, z = 0.42, inn = 89, fw = -53, up = -20, yaw = 7, sp = 83, sx = 57, sy = -9, sz = 126 }, { f = 0.91, z = 1.37, inn = 43, fw = -90, up = 15, yaw = 5, sp = 60, sx = 55, sy = 25, sz = 172 } },
}

local function loads(H, W) -- the wheel loads that balance the true centre of mass, as even as they can be
	local a = { { 0, 0, 0, H.mass * G }, { 0, 0, 0, 0 }, { 0, 0, 0, 0 } }
	for _, w in ipairs(W) do
		local v = { 1, w.x, w.y }
		for i = 1, 3 do for j = 1, 3 do a[i][j] = a[i][j] + v[i] * v[j] end end
	end
	for i = 1, 3 do
		if abs(a[i][i]) < 1e-6 then return false end -- every wheel in one line
		for j = 1, 3 do if i ~= j then
			local q = a[j][i] / a[i][i]
			for k = 1, 4 do a[j][k] = a[j][k] - q * a[i][k] end
		end end
	end
	for _, w in ipairs(W) do w.Q = a[1][4] / a[1][1] + a[2][4] / a[2][2] * w.x + a[3][4] / a[3][3] * w.y end
	return true
end

-- The layout P (one set of KEYS per axle; mw = one wheel mass, nil keeps the wheels' own) on this vehicle, or nil and why not.
function S.build(H, P)
	local v = { mass = H.mass, Ip = H.Ip, Ir = H.Ir, box = H.box, wheels = {} }
	for i, w in ipairs(H.wheels) do v.wheels[i] = { x = w.x, y = w.y, z = w.z, r = w.r, m = P.mw or w.m, ax = w.ax, Q = w.Q, s = w.y < 0 and -1 or 1 } end
	if not H.wheels[1].Q and not loads(H, v.wheels) then return nil, "the wheels are in one line" end
	local least = 0.15 * H.mass / #v.wheels -- a wheel that carries next to nothing still gets a spring
	for _, w in ipairs(v.wheels) do
		local p, s = P[w.ax], w.s
		local cx, cy, cz = w.x + p.fw, w.y - s * p.inn, w.z + p.up
		local ax, ay = cos(rad(p.yaw)) * p.sp, sin(rad(p.yaw)) * p.sp
		w.a = { { cx + ax, cy + ay, cz }, { cx - ax, cy - ay, cz } }
		w.e = { { a = { w.x + p.sx, w.y + s * p.sy, w.z + p.sz }, k = 1, c = 0, p = 0 } }
	end
	R.prepare(v)
	for _, w in ipairs(v.wheels) do
		local g, p, e = w.g, P[w.ax], w.e[1]
		if g[10] < 15 or w.flat < 0.7 then return nil, "arm too short or too flat" end
		if abs(g[6]) + 16 > 0.9 * w.A then return nil, "arm runs out of travel" end
		local tx, ty, tz = g[7] / g[10], g[8] / g[10], g[9] / g[10]
		local dx, dy, dz = e.a[1] - w.x, e.a[2] - w.y, e.a[3] - w.z
		local l = sqrt(dx * dx + dy * dy + dz * dz)
		local along = (dx * tx + dy * ty + dz * tz) / l
		if along < 0.5 then return nil, "spring across the arm" end
		local ratio, m = along / tz, max(w.Q / G, least)
		local kw = m * (2 * math.pi * p.f) ^ 2
		local cw = min(2 * p.z * sqrt(kw * m), 0.62 * w.m / TICK / w.flat ^ 2) -- the cap is along the path
		e.k, e.c, e.p = kw / ratio ^ 2, cw / ratio ^ 2, w.Q * ratio / kw
		w.kw, w.cw = kw, cw
		if e.p > 0.85 * l then return nil, "spring too short" end
		local up, push = R.margin(w)
		if up < S.MIN_RISE or push < S.MIN_PUSH then return nil, "could snap through" end
	end
	return v
end

-- the per-tick push of the worst motion (heave, pitch or roll, with the wheel), and the constraints it needs
function S.checks(H, v)
	local n, heave, roll, pitch, own = 0, 0, 0, 0, 0
	for _, w in ipairs(v.wheels) do
		local a = 2 * w.cw * TICK + w.kw * TICK ^ 2
		n = n + 3 + math.ceil(w.e[1].k / 50000 - 1e-9)
		heave, roll, pitch, own = heave + a / H.mass, roll + a * w.y ^ 2 / H.Ir, pitch + a * w.x ^ 2 / H.Ip, max(own, a * w.flat ^ 2 / w.m)
	end
	return max(heave, roll, pitch) + own, n
end

-- the same vehicle driven backwards
local function reversed(v)
	local o = { mass = v.mass, Ip = v.Ip, Ir = v.Ir, box = { -v.box[2], -v.box[1], v.box[3], v.box[4] }, wheels = {} }
	for i, w in ipairs(v.wheels) do
		local a, b, e = w.a[1], w.a[2], w.e[1]
		o.wheels[i] = { x = -w.x, y = w.y, z = w.z, r = w.r, m = w.m, a = { { -a[1], a[2], a[3] }, { -b[1], b[2], b[3] } },
			e = { { a = { -e.a[1], e.a[2], e.a[3] }, k = e.k, c = e.c, p = e.p } } }
	end
	return o
end

-- How unsteady the hull is on these roads (lower is better), or a big number and why. use: lean = the most lean wanted at
-- 0.5 g, extra = constraints the build adds besides these, now = what the ordinary build needs (a heavy
-- vehicle may already be past the limit), free = judge a setup past the limits too,
-- forward = it hardly ever reverses, so a path that would trip it backwards is allowed, ordinary = the layout search compares
-- its result with (what the vehicle would get otherwise).
function S.cost(H, P, roads, use, detail)
	local v, why = S.build(H, P)
	if not v then return 1e6, why end
	local stab, n = S.checks(H, v)
	if n + (use.extra or 0) > max(S.MAX_CONSTRAINTS, use.now or 0) and not use.free then return 1e5 + n, "too many constraints" end
	if stab > S.TICK_LIMIT and not use.free then return 5e4 + stab * 100, "too stiff for one physics step" end
	local lr, lp = R.lean(v, 0.5, { react = 0, pause = use.pause })
	if max(lr, lp) > use.lean * 1.5 then return 3e4 + 100 * max(lr, lp), "leans too far" end
	local pen = (use.free and 0 or max(0, stab - 2.5) * 20 + max(0, n + (use.extra or 0) - S.MAX_CONSTRAINTS)) + max(0, lr - use.lean) * 6 + max(0, lp - use.lean) * 6
	local rate, ang, sq, cnt, low, clear = 0, 0, 0, 0, 1, 1e9
	for _, c in ipairs(roads) do for _, lane in ipairs(c.lanes) do
		R.setcourse(c, lane, v)
		local tr, dead, grip, room = R.run(v, c, c.speed, { sub = 2, scrub = 0.05, pause = use.pause })
		if dead then return 1e4 + 1000 - #tr / 10, "fell over" end
		local sc = R.score(tr, c.sect, TICK)
		for i = 1, #c.sect do
			local q = sc[i] or { 20, 200 }
			rate, ang, sq, cnt = rate + q[2], ang + q[1], sq + q[2] ^ 2, cnt + 1
		end
		low, clear = min(low, grip), min(clear, room)
	end end
	rate, ang, sq = rate / cnt, ang / cnt, sqrt(sq / cnt)
	-- in reverse a path that leans back digs into every lump: it must stay upright there too, and rides rough at a price
	local b, back = S.BACK, 0
	local u = reversed(v)
	R.setcourse(b, 1, u)
	local tr, dead = R.run(u, b, b.speed, { sub = 2, scrub = 0.05, pause = use.pause })
	if dead and not use.free and not use.forward then return 9e3 - #tr / 10, "falls over in reverse" end
	local sc = R.score(tr, b.sect, TICK)
	for i = 1, #b.sect do back = back + (sc[i] and sc[i][2] or 200) / #b.sect end
	if back > 60 and not use.free and not use.forward then return 8e3 + back, "too rough in reverse" end
	local cost = 0.5 * rate + 0.5 * sq + 4 * ang + pen + max(0, 0.75 - low) * 60 + max(0, 4 - clear) * 4 + (use.forward and 0 or 0.15 * back)
	if detail then return cost, { rate = rate, back = back, falls = dead, angle = ang, leanSide = lr, leanFore = lp, step = stab, constraints = n, clear = clear, vehicle = v } end
	return cost
end

-- A short road with every kind of ground: even bumps, long waves, left-right bumps, mixed obstacles, two hills, a stop.
function S.road(seed, speed, lanes)
	local st = seed
	local function rnd() st = (st * 16807) % 2147483647 return st / 2147483647 end
	local c = { lumps = {}, hills = {}, sect = {}, speed = speed, lanes = lanes }
	local y = 600
	local function sect(n, len) c.sect[#c.sect + 1] = { n, y, y + len } y = y + len + 80 end
	local y0, gap = y, 60 + rnd() * 30
	for i = 0, 6 do c.lumps[#c.lumps + 1] = { 2, y0 + i * gap, 5 } end sect("washboard", 600)
	y0, gap = y, 190 + rnd() * 60
	for i = 0, 3 do c.lumps[#c.lumps + 1] = { 2, y0 + i * gap, 9 } end sect("long waves", 900)
	y0, gap = y, 90 + rnd() * 40
	for i = 0, 6 do c.lumps[#c.lumps + 1] = { i % 2, y0 + i * gap, 7 } end sect("left-right", 850)
	y0 = y
	for i = 0, 6 do c.lumps[#c.lumps + 1] = { min(2, floor(rnd() * 3)), y0 + i * 130 + rnd() * 60, 4 + rnd() * 8 } end sect("obstacles", 1000)
	c.hills[1], c.hills[2] = { y + 220, 17 }, { y + 700, 23 } sect("hills", 1000)
	c.slow = { y, y + 250 } sect("stop-go", 700)
	c.len = y + 400
	return c
end
do -- the reverse road: the bumps and waves of another road
	local c = S.road(16, 350, { 1 })
	c.sect, c.len, c.hills, c.slow = { c.sect[1], c.sect[2] }, c.sect[2][3] + 300, {}, { 1e9, 1e9 }
	S.BACK = c
end

local function clone(P)
	local o = { mw = P.mw }
	for i, p in ipairs(P) do o[i] = {} for k, v in pairs(p) do o[i][k] = v end end
	return o
end

-- wheels on long ropes, moving in a straight line that leans back by some degrees as they rise: they give way to a lump
-- instead of climbing it. Measured on a dedicated server on a 1000 kg hull with 50 kg wheels: 45 degrees 13.7 deg/s, straight up 22.9.
function S.leaning(H, f, z, degrees, mw)
	local P, s, c = { mw = mw }, sin(rad(degrees)), cos(rad(degrees))
	for i = 1, H.axles do P[i] = { f = f, z = z, inn = 0, fw = 700 * c, up = 700 * s, yaw = 90, sp = 700, sx = -100 * s, sy = 0, sz = 100 * c } end
	return P
end

-- ordinary springs: wheels moving straight up and down
function S.straight(H, f, z, mw)
	local P = { mw = mw }
	for i = 1, H.axles do P[i] = { f = f, z = z, inn = 90, fw = 0, up = 0, yaw = 0, sp = 90, sx = 0, sy = 0, sz = 100 } end
	return P
end

function S.starts(H)
	local out = { S.straight(H, 1.4, 1, H.mwlo), S.straight(H, 1.4, 1), S.straight(H, 2, 0.7), S.straight(H, 3, 0.45),
		S.straight(H, 1.2, 0.5, H.mwlo), S.straight(H, 1, 0.3, H.mwlo), S.straight(H, 1.8, 0.3, H.mwlo),
		S.leaning(H, 2.5, 0.54, 44), S.leaning(H, 1.7, 0.6, 44), S.leaning(H, 1.7, 0.6, 44, H.mwlo), S.leaning(H, 1.4, 0.5, 30, H.mwlo), S.leaning(H, 1.7, 0.6, 20), S.leaning(H, 1.2, 0.3, 15, H.mwlo) }
	for _, K in ipairs(S.KNOWN) do
		local P = { mw = H.mwlo }
		for i = 1, H.axles do
			P[i] = {}
			for k, v in pairs(K[floor((i - 1) / max(H.axles - 1, 1) * (#K - 1) + 1.5)]) do P[i][k] = v end
		end
		out[#out + 1] = P
	end
	return out
end

-- Searches `tries` layouts: two thirds mixing good shapes, the rest fitting the winner to this vehicle. H.mwlo, H.mwhi: the wheel masses it may use (nil: the wheels keep theirs). pause(done) is
-- called after each one, to spread the work. Returns the best layout, its figures and the figures of the best ordinary
-- springs, both on roads no stage practised on; or nil and why.
function S.search(H, use, tries, pause)
	local train = { S.road(11, 300, { 1 }), S.road(12, 500, { 2 }) }
	local check = { S.road(13, 220, { 1 }), S.road(14, 400, { 1, 2 }), S.road(15, 500, { 1 }) }
	local n, why, pool = 0, nil, {}
	use.pause = pause
	local function add(P)
		local c, w = S.cost(H, P, train, use)
		n, why = n + (c < 3e4 and 1 or 0.04), w or why -- a shape that cannot be built costs almost no time
		if pause then pause(n) end
		return { P = P, c = c }
	end
	for _, P in ipairs(S.starts(H)) do pool[#pool + 1] = add(P) end
	for _ = 1, 7 do
		local P = S.straight(H, 1.4, 1, H.mwlo and H.mwlo * (H.mwhi / H.mwlo) ^ random())
		for ax, p in ipairs(P) do
			for _ = 1, 60 do -- draw this axle until it can be built at all (the other axles still ordinary)
				local one = S.straight(H, 1.4, 1, P.mw)
				for _, k in ipairs(S.KEYS) do p[k] = S.NEAR_LO[k] + random() * (S.NEAR_HI[k] - S.NEAR_LO[k]) end
				one[ax] = p
				if S.build(H, one) then break end
			end
		end
		pool[#pool + 1] = add(P)
	end
	while n < tries * 0.65 do -- differential evolution: mix good layouts, keep what rides better
		for i = 1, #pool do
			local a, b, best = pool[random(#pool)].P, pool[random(#pool)].P, pool[1]
			for _, q in ipairs(pool) do if q.c < best.c then best = q end end
			local P, F = clone(pool[i].P), 0.4 + random() * 0.5
			for ax, p in ipairs(P) do for _, k in ipairs(S.KEYS) do if random() < 0.35 then
				p[k] = max(S.LO[k], min(S.HI[k], p[k] + F * (a[ax][k] - b[ax][k]) + 0.5 * (best.P[ax][k] - p[k]) * random()))
			end end end
			if H.mwlo and random() < 0.5 then P.mw = max(H.mwlo, min(H.mwhi, (P.mw or H.mwhi) * math.exp((random() - 0.5) * 0.4))) end
			local q = add(P)
			if q.c <= pool[i].c then pool[i] = q end
		end
	end
	table.sort(pool, function(a, b) return a.c < b.c end)
	if pool[1].c >= 1e4 then return nil, why or "no layout held up" end
	local top, topC
	for i = 1, min(14, #pool) do
		local w = pool[i].c
		for _, c in ipairs(check) do w = max(w, (S.cost(H, pool[i].P, { c }, use))) if pause then pause(n) end end
		if not topC or w < topC then top, topC = pool[i].P, w end
	end
	if topC >= 1e4 then return nil, "nothing stayed upright on every road" end
	-- the finish: nudge every number of the winner for this vehicle, on every road so far, and keep what rides better
	local all = { train[1], train[2], check[1], check[2], check[3] }
	local cost, step = S.cost(H, top, all, use), 0.12
	for i = 1, floor(tries * 0.35 / 3) do -- one try here drives about three times the road
		local P = clone(top)
		for _, p in ipairs(P) do for _, k in ipairs(S.KEYS) do if random() < 0.3 then
			p[k] = max(S.LO[k], min(S.HI[k], p[k] + (random() + random() + random() - 1.5) * step * max(S.NEAR_HI[k] - S.NEAR_LO[k], abs(p[k]))))
		end end end
		if H.mwlo and random() < 0.3 then P.mw = max(H.mwlo, min(H.mwhi, (P.mw or H.mwhi) * math.exp((random() - 0.5) * 0.3))) end
		local c = S.cost(H, P, all, use)
		if c < cost then top, cost, step = P, c, min(0.2, step * 1.3) else step = max(0.02, step * 0.98) end
		if pause then pause(n + i * 3) end
	end
	local fresh = { S.road(21, 300, { 1, 2 }), S.road(22, 450, { 1, 2 }) }
	local _, fig = S.cost(H, top, fresh, use, true)
	if type(fig) ~= "table" then return nil, fig end
	local plain, loose = nil, { lean = 99, extra = 0, free = true, pause = pause }
	for _, P in ipairs(use.ordinary and { use.ordinary } or { S.straight(H, 1.4, 1), S.straight(H, 2, 0.7), S.straight(H, 3, 0.45) }) do
		local c, d = S.cost(H, P, fresh, loose, true)
		if type(d) == "table" and (not plain or c < plain.cost) then plain = d plain.cost = c end
		if pause then pause(tries) end
	end
	return top, fig, plain
end

return S
