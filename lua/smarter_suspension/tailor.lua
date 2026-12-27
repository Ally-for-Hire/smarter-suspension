-- Works out one suspension for one vehicle: for every axle, where the two ropes and the spring end on the hull, how stiff
-- and how damped it is, and for every wheel the preload that holds its true share of the weight. It test drives layouts with the
-- ride model (ride.lua) over a short practice road: first some built from a few knobs that each mean something (S.shape), then the
-- best of those changed axle by axle. It keeps every layout that works and that no other beats in every way, so the player can
-- choose between them (S.pick). Pure Lua. Vehicle H: mass, Ip, Ir (pitch and roll inertia), h (centre of mass above the wheel centres),
-- wheels = { { x, y, z, r, m, ax, Q } } from the centre of mass (forward, right, up; ax = axle number, rear first; Q = the
-- weight it carries, nil: worked out here),
-- axles (how many), box = { rear, front, bottom, half width }, tick (the server's physics step in seconds, nil: 1/66).
local R = include("smarter_suspension/ride.lua")
local SSMath = include("smarter_suspension/math.lua")
local S = { Ride = R }
local G, TICK = R.G, R.TICK
local sin, cos, rad, max, min, abs, sqrt, floor, random = math.sin, math.cos, math.rad, math.max, math.min, math.abs, math.sqrt, math.floor, math.random

-- Limits, each from an engine measurement (dedicated server, 66 ticks):
S.STEP = 1 / 66 -- seconds a physics step takes, unless the server says otherwise
S.TICK_LIMIT = SSMath.STEP_Q -- the most one step may push the vehicle's worst motion
S.MIN_SPREAD = 60 -- rope ends from the middle: 15 let a wheel fold under braking (16 degrees of dive), 30 and up held
S.MIN_RISE, S.MIN_PUSH = 30, 2.5 -- a wheel must rise this far with its spring still pushing harder, up to this many times
-- its load. Layouts that lost their push after 5 to 10 units snapped through and stayed collapsed.
S.MIN_CORNER = 37 -- degrees between a wheel's two ropes, seen from the wheel: at 19 it folded under braking, at 37 it held
S.MAX_CONSTRAINTS = 50
S.MAX_LEAN = 4 -- degrees at a steady 0.5 g: past this no layout is offered
S.MAX_BACK = 1.5 -- how rough it may be in reverse against ordinary springs before it is refused
-- Held springs: each spring is squeezed past the load it carries, against a second spring that only pulls and stops the wheel at its
-- built height. Nothing moves until a push beats the squeeze, so on flat ground the hull stands as still as on plain axles; over a bump
-- one wheel gives way and the others still hold the hull. Measured on a dedicated server, four vehicles of 500 to 3000 kg against a
-- plain Axis on every wheel: as level on flat ground to a few tenths of a degree, and 38 to 53% less shake over bumps. The searched
-- layouts clear the tallest bumps more often, so the player chooses (S.pick, still).
S.HOLDS = { 0.4, 0.55 } -- the sideways push, in g, that they stand still against
S.HOLD_SPARE = 0.08 -- squeezed this much further (a share of the load)
S.HOLD_FREQ = { 0.5, 0.8, 1.2 } -- soft is calmest, firm leans less and gets over more of the tallest bumps
S.HOLD_RATIO = 4.5 -- the most hull weight on the wheels, against their own: 4.5 was still level, 6 and 9 dipped more than ordinary springs
S.HOLD_SAG = 1.5 -- units a stop may stretch at rest: on hulls of 12 to 15 t one spring stretches 9, and the hull rocks on it
S.TOUCH, S.TIP = 0.8, 0.5 -- what a unit less air under the hull, and a degree more tipping, than ordinary springs have costs a layout

S.KEYS = { "f", "z", "inn", "fw", "up", "yaw", "sp", "sx", "sy", "sz" }
-- f, z: frequency and damping ratio. inn, fw, up: the middle of the ropes' ends from the wheel (inward, forward, up).
-- hold (S.KEPT only): the push in g a held spring stands still against, 0 or nil: an ordinary spring. The search never changes it.
-- yaw: which way the line between them runs (0 along the hull, 90 or -90 across it). sp: half their distance.
-- sx, sy, sz: the spring's end from the wheel (forward, outward, up).
S.KEPT = { "hold" } for i, k in ipairs(S.KEYS) do S.KEPT[i + 1] = k end -- what a dupe keeps of a layout
S.LO = { hold = 0, f = 0.9, z = 0.2, inn = -90, fw = -1000, up = -1000, yaw = -90, sp = S.MIN_SPREAD, sx = -300, sy = -100, sz = 60 }
S.HI = { hold = 0, f = 4, z = 1.5, inn = 1000, fw = 1000, up = 1000, yaw = 90, sp = 1000, sx = 300, sy = 100, sz = 300 }
-- what a kept layout may be: ordinary springs sit beside the found ones, and can be softer, firmer or less damped than the search goes
S.LEAST, S.MOST = setmetatable({ f = 0.4, z = 0.01 }, { __index = S.LO }), setmetatable({ hold = 1, f = 8 }, { __index = S.HI })
S.SIZE = { f = 3, z = 1.2, inn = 90, fw = 180, up = 50, yaw = 90, sp = 80, sx = 120, sy = 90, sz = 240 } -- of a usual change

-- The knobs a layout is built from: name, least, most, and whether steps count as a share of the value.
-- f, z: how soft and how well damped. bias: firmer in front (+) or behind (-).
-- roll: how much of a turn's sideways push the arms carry past the centre of mass. 0: all of it leans the hull, 1: none, so it stays
-- level on soft springs, more: it leans into the turn. dive: the same for braking.
-- back: how far the wheels give way backwards as they rise. reach: how long the arms are (long ones keep the wheel's path straight).
-- Each knob: its range, whether it is spread by ratio, and the narrower range that good layouts come from.
S.KNOBS = { { "f", 0.9, 3.4, true, 0.9, 1.6 }, { "z", 0.3, 1.2, false, 0.3, 0.9 }, { "bias", -0.3, 0.3, false, -0.15, 0.15 }, { "roll", 0, 1.5, false, 0.6, 1.2 },
	{ "dive", 0, 0.6, false, 0.15, 0.5 }, { "back", -0.1, 0.5, false, -0.05, 0.2 }, { "reach", 90, 700, true, 250, 600 } }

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
-- free: also with springs stiffer than one wheel can get.
function S.build(H, P, free)
	local v = { mass = H.mass, Ip = H.Ip, Ir = H.Ir, box = H.box, wheels = {} }
	for i, w in ipairs(H.wheels) do v.wheels[i] = { x = w.x, y = w.y, z = w.z, r = w.r, m = P.mw or w.m, ax = w.ax, Q = w.Q, s = w.y < 0 and -1 or 1 } end
	if not H.wheels[1].Q and not loads(H, v.wheels) then return nil, "the wheels are in one line" end
	local least = 0.15 * H.mass / #v.wheels -- a wheel that carries next to nothing still gets a spring
	for _, w in ipairs(v.wheels) do
		local p, s = P[w.ax], w.s
		local cx, cy, cz = w.x + p.fw, w.y - s * p.inn, w.z + p.up
		local ax, ay = cos(rad(p.yaw)) * p.sp, s * sin(rad(p.yaw)) * p.sp -- mirrored from side to side
		w.a = { { cx + ax, cy + ay, cz }, { cx - ax, cy - ay, cz } }
		w.e = { { a = { w.x + p.sx, w.y + s * p.sy, w.z + p.sz }, k = 1, c = 0, p = 0 } }
	end
	R.prepare(v)
	local xx, yy, tall, own, dt = 0, 0, 0, 0, H.tick or S.STEP
	for _, w in ipairs(v.wheels) do xx, yy, tall, own = xx + w.x ^ 2, yy + w.y ^ 2, tall + (w.r - w.z) / #v.wheels, own + w.m end
	for _, w in ipairs(v.wheels) do
		local g, p, e = w.g, P[w.ax], w.e[1]
		local ux, uy, uz = w.a[1][1] - w.x, w.a[1][2] - w.y, w.a[1][3] - w.z
		local vx, vy, vz = w.a[2][1] - w.x, w.a[2][2] - w.y, w.a[2][3] - w.z
		local corner = (ux * vx + uy * vy + uz * vz) / sqrt((ux * ux + uy * uy + uz * uz) * (vx * vx + vy * vy + vz * vz))
		if abs(corner) > cos(rad(S.MIN_CORNER)) then return nil, "ropes too close to one line to hold the wheel" end
		if g[10] < 15 or w.flat < 0.7 then return nil, "arm too short or too flat" end
		if abs(g[6]) + 16 > 0.9 * w.A then return nil, "arm runs out of travel" end
		local tx, ty, tz = g[7] / g[10], g[8] / g[10], g[9] / g[10]
		local dx, dy, dz = e.a[1] - w.x, e.a[2] - w.y, e.a[3] - w.z
		local l = sqrt(dx * dx + dy * dy + dz * dz)
		local along = (dx * tx + dy * ty + dz * tz) / l
		if along < 0.5 then return nil, "spring across the arm" end
		local ratio, m = along / tz, max(w.Q / G, least)
		local kw = m * (2 * math.pi * p.f) ^ 2
		local cw = min(2 * p.z * sqrt(kw * m), SSMath.wheelDamping(kw, w.m / w.flat ^ 2, H.tick or S.STEP))
		e.k, e.c, e.p = kw / ratio ^ 2, cw / ratio ^ 2, w.Q * ratio / kw
		local hold = p.hold or 0
		if hold > 0 then
			if H.mass > S.HOLD_RATIO * own then return nil, "wheels too light for held springs" end
			local spare = hold * tall * abs(w.y) / yy * H.mass / m + S.HOLD_SPARE -- the load a push of `hold` moves onto this wheel, and a bit
			-- as stiff as one physics step can follow for the mass it moves, and no more than one spring gives
			local me = 1 / (1 / w.m + 1 / min(H.mass / #v.wheels, H.Ir / max(yy, 1), H.Ip / max(xx, 1)))
			local ks = min(50000, 1.8 * me / dt ^ 2)
			e.stop = { k = ks, c = min(10000, 0.35 * me / dt), p = spare * m * G / ks }
			if e.stop.p > S.HOLD_SAG then return nil, "too heavy for held springs" end
			e.p = e.p + spare * m * G / kw * ratio
		end
		e.n = l + e.p
		w.kw, w.cw = kw, cw
		if e.k > (H.kmax or 500000) and not free then return nil, "needs stiffer springs than one wheel can get" end
		if e.p > 0.85 * l then return nil, "spring too short" end
		local up, push = R.margin(w) -- a held spring starts past its load: it cannot lose its push
		if hold == 0 and (up < S.MIN_RISE or push < S.MIN_PUSH) then return nil, "could snap through" end
	end
	for _ = 1, 6 do -- damping that one physics step cannot follow is eased, on every wheel alike
		local q, _, stiff, half = S.checks(H, v)
		if q <= S.TICK_LIMIT then break end
		if stiff > 0.8 * S.TICK_LIMIT then return free and v or nil, "too stiff for one physics step" end
		local ease = 0.999 * (S.TICK_LIMIT - stiff) / (2 * half)
		for _, w in ipairs(v.wheels) do
			w.cw, w.e[1].c = w.cw * ease, w.e[1].c * ease
			if w.e[1].stop then w.e[1].stop.c = w.e[1].stop.c * ease end
		end
	end
	return v
end

-- What one physics step does to it (SSMath.stepCheck, for the server's own step), and last the constraints it needs. A wheel on a
-- slanted path also has to move forwards or sideways, which makes it as heavy as a bigger one that moves straight up.
function S.checks(H, v)
	local st, xs, ys, ms, n = {}, {}, {}, {}, 0
	for i, w in ipairs(v.wheels) do
		local stop = w.e[1].stop
		st[i], xs[i], ys[i], ms[i] = { w.kw + (stop and stop.k or 0), w.cw + (stop and stop.c or 0) }, w.x, w.y, w.m / w.flat ^ 2
		if stop then n = n + 1 end
		n = n + 3 + math.ceil(max(w.e[1].k / 50000, w.e[1].c / 10000) - 1e-9) -- what one spring can give (SS.SpringCount)
	end
	local q, which, stiff, half = SSMath.stepCheck(st, xs, ys, ms, H.mass, H.Ir, H.Ip, H.tick or S.STEP)
	return q, which, stiff, half, n
end

-- the same vehicle driven backwards
local function reversed(v)
	local o = { mass = v.mass, Ip = v.Ip, Ir = v.Ir, box = { -v.box[2], -v.box[1], v.box[3], v.box[4] }, wheels = {} }
	for i, w in ipairs(v.wheels) do
		local a, b, e = w.a[1], w.a[2], w.e[1]
		o.wheels[i] = { x = -w.x, y = w.y, z = w.z, r = w.r, m = w.m, a = { { -a[1], a[2], a[3] }, { -b[1], b[2], b[3] } },
			e = { { a = { -e.a[1], e.a[2], e.a[3] }, k = e.k, c = e.c, p = e.p, stop = e.stop } } }
	end
	return o
end

-- Bumps taller than the air under the hull, together and left-right: h high, or 1.6 times that air. On gm_genesis these are what
-- throws a hull about, tips it over or leaves it hanging on its belly; how a layout does on low bumps says little about them.
function S.tall(H, h)
	local rest, from, to = -1e9, 1e9, -1e9
	for _, w in ipairs(H.wheels) do rest, from, to = max(rest, w.r - w.z), min(from, w.x), max(to, w.x) end
	h = h or max(16, min(44, 1.6 * (rest + H.box[3])))
	local c = { lumps = {}, hills = {}, bumps = {}, sect = {}, speed = 280, lanes = { 1 }, slow = { 1e9, 1e9 }, high = h }
	local gap = max(90, min(220, 0.85 * (to - from)))
	for i = 0, 4 do c.bumps[#c.bumps + 1] = { 2, 700 + i * gap, 30, 0.6 * h, h } end
	for i = 0, 5 do c.bumps[#c.bumps + 1] = { i % 2, 700 + (5.4 + 0.7 * i) * gap, 30, 0.6 * h, h } end
	c.sect[1] = { "tall", 600, 1050 + 8.9 * gap }
	c.len = c.sect[1][3] + 400
	return c
end
-- One drive over road c: the least air under the hull, the most it tips, its unsteadiness (degrees, degrees a second), whether
-- it got to the end upright and whether it fell over.
local function cross(v, c, pause)
	R.setcourse(c, 1, v, pause)
	local tr, dead, _, room = R.run(v, c, c.speed, { sub = 2, scrub = 0.05, pause = pause })
	local tip, q = 0, R.score(tr, c.sect, TICK)[1] or { 20, 200 }
	for _, p in ipairs(tr) do tip = max(tip, abs(p[1]), abs(p[2])) end
	return { air = max(-40, min(room, 40)), tip = tip, angle = q[1], rate = q[2], fell = dead, ok = not dead and #tr > 0 and tr[#tr][4] >= c.len - 260 }
end
-- What layout P (ordinary springs) manages on such roads, both ways, and how it goes there. Whether a hull just clears a tall row or hangs
-- on it is partly luck, so what counts is a height it clears together with the next one up: every layout offered must clear the lower of
-- the two as well (if P clears no two: nobody has to). full: the road at its full height when P does not fall over there, so that no
-- layout may.
function S.standard(H, P, pause)
	local v = S.build(H, P, true)
	if not v then return nil end
	local u, full, h, f, g, c, last, must = reversed(v), nil, nil, nil, nil, nil, false, false
	for i = 1, 9 do
		c = S.tall(H, h)
		f, g = cross(v, c, pause), cross(u, c, pause)
		if i == 1 and not (f.fell or g.fell) then full = c end
		local clears = f.ok and g.ok
		must = clears and last
		if must then break end
		last, h = clears, c.high * 0.88
	end
	return { road = c, must = must, full = full, f, g }
end

-- What a driver notices about layout P on these roads, or nil and why it is refused. use: extra = constraints the build adds
-- besides these, now = what the ordinary build needs (a heavy vehicle may already be past the limit), free = judge a setup
-- past the limits too, ordinary = the layout the search compares its result with (what the vehicle would get otherwise).
-- move: how unsteady the hull is. rate: the same in degrees a second. back: degrees a second in reverse. lean: at 0.5 g.
function S.ride(H, P, roads, use, drop)
	local v, why = S.build(H, P, use.free)
	if not v then return nil, why end
	local step, _, _, _, n = S.checks(H, v)
	local all = n + (use.extra or 0)
	if all > max(S.MAX_CONSTRAINTS, use.now or 0) and not use.free then return nil, "too many constraints" end
	local side, fore = R.lean(v, 0.5, { react = 0, pause = use.pause })
	if max(side, fore) > S.MAX_LEAN and not use.free then return nil, "leans too far" end
	-- the tall bumps first: they are the shortest drive and refuse the most
	local u, tall, high = reversed(v), use.tall, {}
	for i, w in ipairs(tall and { v, u } or {}) do
		high[i] = cross(w, tall.road, use.pause)
		if not use.free then
			if tall.must and not high[i].ok then return nil, "does not get over bumps that ordinary springs get over" end
			if tall.full and cross(w, tall.full, use.pause).fell then return nil, "falls over on tall bumps" end
		end
	end
	local rate, ang, sq, cnt, low, clear, stuck = 0, 0, 0, 0, 1, 1e9, 0
	local first
	for k, c in ipairs(roads) do for _, lane in ipairs(c.lanes) do
		if k == 2 and not first then
			first = rate / cnt
			if drop and drop(first) then return nil, "rough" end
		end
		R.setcourse(c, lane, v, use.pause)
		local tr, dead, grip, room = R.run(v, c, c.speed, { sub = 2, scrub = 0.05, pause = use.pause })
		if dead and not use.free then return nil, "fell over" end
		if #tr == 0 or tr[#tr][4] < c.len - 260 then
			stuck = stuck + 1
			if not use.free then return nil, "gets stuck" end
		end
		local sc = R.score(tr, c.sect, TICK)
		for i = 1, #c.sect do
			local q, share = sc[i] or { 20, 200 }, c.sect[i][4] or 1
			rate, ang, sq, cnt = rate + q[2] * share, ang + q[1] * share, sq + q[2] ^ 2 * share, cnt + share
		end
		low, clear = min(low, grip), min(clear, room)
	end end
	local worse, back, parts = 0, 0, #S.BACK.sect
	if tall then -- a quarter of the score, and the same share of the reverse one as each of its other grounds
		local share = cnt / 3
		for i, q in ipairs(high) do
			local o = tall[i]
			worse = worse + S.TOUCH * max(0, min(3, o.air) - q.air) + S.TIP * max(0, q.tip - o.tip)
			if i == 1 then
				rate, ang, sq, cnt = rate + q.rate * share, ang + q.angle * share, sq + q.rate ^ 2 * share, cnt + share
			else
				back, parts = q.rate, parts + 1
			end
		end
	end
	rate, ang, sq, back = rate / cnt, ang / cnt, sqrt(sq / cnt), back / parts
	local b = S.BACK
	R.setcourse(b, 1, u, use.pause)
	local tr, dead = R.run(u, b, b.speed, { sub = 2, scrub = 0.05, pause = use.pause })
	if dead and not use.free then return nil, "falls over in reverse" end
	local sc = R.score(tr, b.sect, TICK)
	for i = 1, #b.sect do back = back + (sc[i] and sc[i][2] or 200) / parts end
	if back > (use.most or 1e9) and not use.free then return nil, "too rough in reverse" end
	return { move = 0.5 * rate + 0.5 * sq + 2 * ang + worse + max(0, 0.6 - low) * 40, rate = rate, back = back, angle = ang,
		leanSide = side, leanFore = fore, lean = max(side, fore), step = step, first = first, constraints = n, clear = clear, stuck = stuck, vehicle = v }
end

-- A short road with every kind of ground: even bumps, long waves, left-right bumps, mixed obstacles, two hills, a stop.
-- tall: how high the tall bumps get.
function S.road(seed, speed, lanes, tall)
	local st = seed
	local function rnd() st = (st * 16807) % 2147483647 return st / 2147483647 end
	local c = { lumps = {}, hills = {}, bumps = {}, sect = {}, speed = speed, lanes = lanes }
	local y = 600
	local function sect(n, len, share) c.sect[#c.sect + 1] = { n, y, y + len, share } y = y + len + 80 end
	local y0, gap = y, 60 + rnd() * 30
	for i = 0, 6 do c.lumps[#c.lumps + 1] = { 2, y0 + i * gap, 5 } end sect("washboard", 600)
	y0, gap = y, 190 + rnd() * 60
	for i = 0, 3 do c.lumps[#c.lumps + 1] = { 2, y0 + i * gap, 9 } end sect("long waves", 900)
	y0, gap = y, 90 + rnd() * 40
	for i = 0, 6 do c.lumps[#c.lumps + 1] = { i % 2, y0 + i * gap, 7 } end sect("left-right", 850)
	y0 = y
	for i = 0, 6 do c.lumps[#c.lumps + 1] = { min(2, floor(rnd() * 3)), y0 + i * 130 + rnd() * 60, 4 + rnd() * 8 } end sect("obstacles", 1000)
	c.hills[1], c.hills[2] = { y + 220, 17 }, { y + 700, 23 } sect("hills", 1000)
	-- tall bumps with sloped sides, across both tracks and then left and right in turn
	local high = tall or 20
	local half = 16 + rnd() * 16
	gap, y0 = half * 2 * (1.6 + rnd() * 1.6), y + 60
	for i = 0, 3 do local h = high * (0.6 + rnd() * 0.4) c.bumps[#c.bumps + 1] = { 2, y0 + i * gap, half, h * 0.55, h } end sect("tall bumps", 4 * gap + 160, 0.6)
	half = 16 + rnd() * 16
	gap, y0 = half * 2 * (1.3 + rnd() * 1.2), y + 60
	for i = 0, 5 do local h = high * (0.6 + rnd() * 0.4) c.bumps[#c.bumps + 1] = { i % 2, y0 + i * gap, half, h * 0.55, h } end sect("tall left-right", 6 * gap + 160, 0.6)
	c.slow = { y, y + 250 } sect("stop-go", 700)
	c.len = y + 400
	return c
end
do -- the reverse road: the low bumps and waves of another road
	local c = S.road(16, 250, { 1 })
	c.sect, c.len, c.hills, c.bumps, c.slow = { c.sect[1], c.sect[2], c.sect[3] }, c.sect[3][3] + 300, {}, {}, { 1e9, 1e9 }
	S.BACK = c
end

-- ordinary springs: wheels moving straight up and down
function S.straight(H, f, z, mw)
	local P = { mw = mw }
	for i = 1, H.axles do P[i] = { f = f, z = z, inn = 90, fw = 0, up = 0, yaw = 0, sp = 90, sx = 0, sy = 0, sz = 100 } end
	return P
end

-- held springs: wheels moving straight up and down on long arms, under a soft spring that is squeezed hard
function S.held(H, hold, f, mw)
	local P = { mw = mw }
	for i = 1, H.axles do P[i] = { hold = hold, f = f, z = 0.6, inn = 0, fw = -700, up = 0, yaw = 90, sp = 700, sx = 0, sy = 0, sz = 300 } end
	return P
end

-- The layout that knobs q (S.KNOBS by name, mw = one wheel's mass) give this vehicle. Each axle's wheels rise along a line that slants
-- outwards and backwards by just what roll, dive and back ask for there; the ropes stand square to that line and the spring lies in it.
function S.shape(H, q)
	local axles, P, xx = {}, { mw = q.mw }, 0
	for _, w in ipairs(H.wheels) do
		local a = axles[w.ax] or { 0, 0, 0, 0 }
		axles[w.ax] = a
		a[1], a[2], a[3], a[4] = a[1] + w.x, a[2] + abs(w.y), a[3] + w.r - w.z, a[4] + 1
	end
	for i, a in ipairs(axles) do for k = 1, 3 do a[k] = a[k] / a[4] end xx = xx + a[1] ^ 2 / #axles end
	xx = max(xx, 100)
	for i, a in ipairs(axles) do
		local out = q.roll * a[3] / max(a[2], 10) -- a[3]: how high the centre of mass is above the ground there
		local back = q.back - q.dive * a[3] * a[1] / xx
		local slant = max(1e-4, sqrt(out * out + back * back))
		if slant > 0.9 then out, back, slant = out * 0.9 / slant, back * 0.9 / slant, 0.9 end -- 42 degrees
		local c = 1 / sqrt(1 + slant * slant)
		local x, y = back / slant, out / slant -- the way the wheel moves over the ground as it rises
		P[i] = { f = max(S.LO.f, min(S.HI.f, q.f * (1 + q.bias * a[1] / sqrt(xx)))), z = q.z, inn = y * q.reach, fw = x * q.reach, up = slant * q.reach,
			yaw = math.deg(math.atan2(x, y)), sp = q.reach, sx = -back * c * 100, sy = out * c * 100, sz = c * 100 }
	end
	return P
end

local function still(c) return (c.P and c.P[1].hold or 0) > 0 end
-- a is no worse than b in anything a driver notices (what stands still on flat ground is only compared with its own kind)
local function beats(a, b) return still(a) == still(b) and a.move <= b.move and a.lean <= b.lean and a.back <= b.back end
local function best(list) -- those that nothing else beats
	local out = {}
	table.sort(list, function(a, b) return a.move < b.move end)
	for _, a in ipairs(list) do
		local lost = false
		for _, b in ipairs(out) do if beats(b, a) then lost = true break end end
		if not lost then out[#out + 1] = a end
	end
	return out
end

-- how different two layouts feel
local function feel(m)
	if not m.feel then m.feel = { 1.5 * math.log(max(m.move, 1)), math.log(max(m.lean, 0.3)), math.log(max(m.back, 1)) } end
	return m.feel
end
local function apart(a, b)
	a, b = feel(a), feel(b)
	return abs(a[1] - b[1]) + abs(a[2] - b[2]) + abs(a[3] - b[3])
end
-- `count` of these layouts, spread evenly from the smoothest to the most level and the smoothest in reverse
local function spread(list, count)
	if #list <= count then return list end
	local out, gap = {}, {}
	local function take(m)
		out[#out + 1], gap[m] = m, -1
		for _, q in ipairs(list) do gap[q] = min(gap[q] or 1e9, apart(m, q)) end
	end
	for _, k in ipairs({ "move", "lean", "back" }) do
		local top = list[1]
		for _, m in ipairs(list) do if m[k] < top[k] then top = m end end
		if gap[top] ~= -1 then take(top) end
	end
	while #out < count do
		local far
		for _, m in ipairs(list) do if gap[m] > 0 and (not far or gap[m] > gap[far]) then far = m end end
		if not far then break end
		take(far)
	end
	return out
end

-- How rough a layout is, all in all. both, 0 to 1: how much calm in reverse counts beside calm forwards (0: not at all, 1: alone).
function S.rough(c, both)
	both = both > 0 and min(1, both) or 0
	return c.move * (1 - both) + 0.6 * both * c.back -- reverse is slower: its figures run lower
end
-- The choice for a player's two dials. lean: how many degrees it may lean in a steady 0.5 g turn or stop (what Firmness asks of any
-- springs: SSMotion.targetLean). There always is an answer, because a vehicle that cannot be that flat gets the flattest it can be.
-- hold: held springs where one of them leans no more than that (a quarter more, as it leans in hard turns only); without it they are left out.
function S.pick(choices, lean, both, hold)
	local flat, out, least = 1e9, nil, nil
	for _, c in ipairs(choices) do if not still(c) then flat = min(flat, c.lean) end end
	if lean > flat or flat == 1e9 then flat = lean end
	for _, held in ipairs(hold and { true, false } or { false }) do
		for _, c in ipairs(choices) do if still(c) == held and c.lean <= (held and 1.25 or 1.1) * flat then -- so little more is nothing anyone can see
			local all = S.rough(c, both)
			if not least or all < least then out, least = c, all end
		end end
		if out then return out end
	end
	return choices[1] -- only held springs, and none that flat
end

-- Searches `tries` layouts. Each place in the pool wants something else (how much lean it accepts, how much it minds reverse), so
-- one search finds the whole range. H.mwlo, H.mwhi: the wheel masses it may use (nil: the wheels keep theirs).
-- use.ordinary: ordinary springs for this vehicle, softest first (nil: three guesses); the middle ones say which bumps it must get over.
-- use.from: layouts it already has. They are tried first and sit the exam again, so the answer is never rougher than they are.
-- pause(share, found) is called often, to spread the work: share is how much is done, found the layouts so far; when it returns true
-- the search stops looking and offers the best of those. Without arguments it is only a chance to rest.
-- Returns the layouts worth choosing between, each with its figures on roads it did not practise on, and the figures of the
-- ordinary springs there, in their order; or nil and why.
S.LEANS, S.BACKS = { 0.35, 0.6, 1.1, 2.2 }, { 0.05, 0.2, 0.6 }
S.BROAD, S.CLOSE = 0.6, 0.85 -- the share of the tries after which it goes from the knobs to single axles, and from those to filling gaps
function S.search(H, use, tries, pause)
	local small = 1e9
	for _, w in ipairs(H.wheels) do small = min(small, w.r) end
	local tall = min(26, 1.8 * small) -- a wheel of radius 10 climbed 24 in the engine
	local train = { S.road(11, 300, { 1 }, tall), S.road(12, 450, { 2 }, tall) }
	local n, why, found, places = 0, nil, {}, #S.LEANS * #S.BACKS
	use.pause = pause
	local plain = use.ordinary or { S.straight(H, 1.4, 1), S.straight(H, 2, 0.7), S.straight(H, 3, 0.45) }
	local usual = plain[floor(#plain / 2) + 1]
	use.tall = S.standard(H, usual, pause)
	local o = S.ride(H, usual, train, { free = true, tall = use.tall, pause = pause })
	if not o then return nil, "the wheels are in one line" end
	use.most, use.usual = S.MAX_BACK * o.back, o
	local enough = false
	local function tell(share) if pause and pause(share, found) then enough = true end end
	local function want(i) return S.LEANS[(i - 1) % #S.LEANS + 1], S.BACKS[floor((i - 1) / #S.LEANS) % #S.BACKS + 1] end
	local function cost(m, i)
		if not m then return 1e6 end
		local lean, mind = want(i)
		return m.move + 12 * max(0, m.lean / lean - 1) + 0.4 * m.lean + mind * m.back
	end
	local pool = {}
	local function try(P)
		local m, w = S.ride(H, P, train, use, #pool > 0 and function(m1) -- hopeless after the first road: stop there
			for i = 1, places do if m1 < pool[i].m1 * 1.25 then return false end end
			return true
		end)
		if m then m.P = P found[#found + 1] = m end
		n, why = n + (m and 1 or 0.25), w or why -- a refused shape costs less time
		if #found > 400 then found = best(found) end
		tell(0.8 * min(1, n / tries))
		return m
	end
	-- Differential evolution on layouts written as rows of numbers: each place mixes itself with two others and leans towards the best of
	-- its kind; what suits a place better stays. make turns a row into a layout, size is a usual change of each number.
	local function evolve(from, lo, hi, size, make, chance, till)
		pool = {}
		for i = 1, places * 2 do -- every place starts from what suits it best, then from the rest
			local top = from[(i - 1) % #from + 1]
			if i <= places then for _, q in ipairs(from) do if cost(q.m, i) < cost(top.m, i) then top = q end end end
			pool[i] = { x = top.x, m = top.m, m1 = top.m and top.m.first or 1e9 }
		end
		while n < tries * till and not enough do
			for i = 1, #pool do
				local a, b, top = pool[random(#pool)].x, pool[random(#pool)].x, pool[(i - 1) % places + 1].x
				local x, F = {}, 0.3 + random() * 0.6
				for k, v in ipairs(pool[i].x) do
					if random() < chance then
						v = v + F * (a[k] - b[k]) + 0.4 * random() * (top[k] - v)
						if random() < 0.25 then v = v + (random() - 0.5) * 0.15 * max(size[k], abs(v)) end
					end
					x[k] = max(lo[k], min(hi[k], v))
				end
				local m = try(make(x))
				if m then
					local q = { x = x, m = m, m1 = m.first }
					if cost(m, i) <= cost(pool[i].m, i) then pool[i] = q end
					for j = 1, places do if cost(m, j) < cost(pool[j].m, j) then pool[j] = q end end
				end
				if n >= tries * till or enough then break end
			end
		end
	end
	for _, P in ipairs(use.from or {}) do try(P) end
	for _, P in ipairs(plain) do try(P) end
	-- Layouts built from the knobs, then the better ones mixed. Half of them are spread over the whole ranges, half over the part where every
	-- good layout has been so far: sloped arms that hold the hull level, soft springs and light wheels.
	local mlo, mhi = H.mwlo and math.log(H.mwlo), H.mwlo and math.log(H.mwhi)
	local lo, hi, size, first, from, to = {}, {}, {}, {}, {}, {}
	for k, q in ipairs(S.KNOBS) do
		local u, v = q[5], k == 1 and not mlo and 2.4 or q[6] -- wheels that keep their weight can need firmer springs
		if q[4] then lo[k], hi[k], from[k], to[k] = math.log(q[2]), math.log(q[3]), math.log(u), math.log(v) else lo[k], hi[k], from[k], to[k] = q[2], q[3], u, v end
	end
	lo[#lo + 1], hi[#hi + 1], from[#from + 1], to[#to + 1] = mlo, mhi, mlo, mlo and (mlo + mhi) / 2
	for k = 1, #lo do size[k] = hi[k] - lo[k] end
	local function knobs(x)
		local q = { mw = mlo and math.exp(x[#lo]) or nil }
		for k, d in ipairs(S.KNOBS) do q[d[1]] = d[4] and math.exp(x[k]) or x[k] end
		return S.shape(H, q)
	end
	local shift, primes = {}, { 2, 3, 5, 7, 11, 13, 17, 19 }
	for k = 1, #lo do shift[k] = random() end
	for i = 1, max(8, min(36, floor(tries * 0.15))) do
		if enough and #found >= 3 then break end
		local x = {}
		for k = 1, #lo do -- Halton's sequence: no two alike, no gaps
			local u, part, j = shift[k], 1, i
			while j > 0 do part = part / primes[k] u, j = u + part * (j % primes[k]), floor(j / primes[k]) end
			local a, b = lo[k], hi[k]
			if i % 2 == 0 then a, b = from[k], to[k] end
			x[k] = a + (u % 1) * (b - a)
		end
		first[i] = { x = x, m = try(knobs(x)) }
	end
	if not enough then evolve(first, lo, hi, size, knobs, 0.6, S.BROAD) end
	if #found == 0 then return nil, why or "no layout held up" end
	-- then every axle by itself
	lo, hi, size, first = {}, {}, {}, {}
	for ax = 1, H.axles do for _, k in ipairs(S.KEYS) do lo[#lo + 1], hi[#hi + 1], size[#size + 1] = S.LO[k], S.HI[k], S.SIZE[k] end end
	lo[#lo + 1], hi[#hi + 1], size[#size + 1] = mlo, mhi, mlo and mhi - mlo
	local function row(P)
		local x = {}
		for ax = 1, H.axles do for _, k in ipairs(S.KEYS) do x[#x + 1] = P[ax][k] end end
		if mlo then x[#x + 1] = P.mw and math.log(P.mw) or mhi end
		return x
	end
	local function axles(x)
		local P = { mw = mlo and math.exp(x[#lo]) or nil }
		for ax = 1, H.axles do P[ax] = {} for j, k in ipairs(S.KEYS) do P[ax][k] = x[(ax - 1) * #S.KEYS + j] end end
		return P
	end
	for i, m in ipairs(found) do first[i] = { x = row(m.P), m = m } end
	if not enough then evolve(first, lo, hi, size, axles, 0.35, S.CLOSE) end
	-- fill the gaps: a layout between two neighbours that feel far apart
	while n < tries and not enough do
		found = best(found)
		if pause then pause() end
		local a, b, wide = nil, nil, 0
		for i, m in ipairs(found) do
			local next, far = nil, 1e9
			for j, q in ipairs(found) do if j ~= i and (q.lean > m.lean or q.back > m.back) then local d = apart(m, q) if d < far then next, far = q, d end end end
			if pause then pause() end
			if next then
				far = far / (1 + (m.tried or 0))
				if far > wide then a, b, wide = m, next, far end
			end
		end
		if not a or random() < 0.3 then a, b = found[random(#found)], found[random(#found)] end
		a.tried = (a.tried or 0) + 0.5
		local x, y, t = row(a.P), row(b.P), 0.2 + random() * 0.6
		for k = 1, #x do
			x[k] = x[k] + t * (y[k] - x[k])
			if random() < 0.2 then x[k] = x[k] + (random() - 0.5) * 0.12 * max(size[k], abs(x[k])) end
			x[k] = max(lo[k], min(hi[k], x[k]))
		end
		try(axles(x))
	end
	-- the exam: other roads, other speeds. Only what holds up there is offered.
	local exam = { S.road(13, 220, { 1 }, tall), S.road(14, 400, { 1, 2 }, tall), S.road(15, 500, { 1 }, tall) }
	local list = spread(best(found), max(6, min(36, floor(n / 12))))
	for _, P in ipairs(use.from or {}) do list[#list + 1] = { P = P } end
	for _, hold in ipairs(S.HOLDS) do for _, f in ipairs(S.HOLD_FREQ) do -- held springs have nothing to search for: they go straight to the exam
		if not H.mwlo then list[#list + 1] = { P = S.held(H, hold, f) }
		else for _, x in ipairs({ 2, 4 }) do list[#list + 1] = { P = S.held(H, hold, f, max(H.mwlo, min(H.mwhi, H.mass / #H.wheels / x))) } end end
	end end
	local passed = {}
	for i, m in ipairs(list) do
		local e, w = S.ride(H, m.P, exam, use)
		if e then e.P = m.P passed[#passed + 1] = e else why = w end
		tell(0.8 + 0.2 * i / #list)
	end
	-- the ordinary springs sit the same exam, so what is offered is never worse than they are
	local out = {}
	for i, P in ipairs(plain) do
		local e = S.ride(H, P, exam, use)
		if e then e.P = P passed[#passed + 1] = e end
		out[i] = e or S.ride(H, P, exam, { free = true, tall = use.tall, pause = pause }) or o
	end
	for i = #passed, 1, -1 do -- standing still on flat ground must not cost calm over bumps
		if still(passed[i]) and passed[i].rate > out[floor(#out / 2) + 1].rate then table.remove(passed, i) end
	end
	if #passed == 0 then return nil, why or "nothing stayed upright on every road" end
	return best(passed), out
end

return S
