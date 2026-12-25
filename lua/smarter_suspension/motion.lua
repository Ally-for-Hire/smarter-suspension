-- Smarter Suspension: motion preview model. Pure Lua (no GMod API), shared by the client menu preview (cl_fx.lua),
-- tests/test_motion.lua and the README animations (tools/make_art.py runs it through tools/motion_dump.lua).
--
-- Model: a rigid hull of mass m on linear springs and dampers, one per wheel, with three degrees of freedom:
-- heave z (up), pitch th (nose up) and roll ph (right side up). The wheel at (x forward, y right) of the centre of
-- mass moves by d = z + x*th + y*ph and its spring pushes F = -k (d - u) - c (d' - u'), where u is the road under
-- that wheel. Each wheel is held on a straight travel line with its tilt locked to the hull (a sliding pillar), so
-- the hull leans about the tyres' contact with the ground, not about the axles: with the weight H above the ground
-- (M.arm), tilting adds m*g*H*angle (it wants to tip further) and a turn or stop adds m*a*H, the tyres' grip acting at
-- the ground. The wheels lean with the hull (their tilt is locked to it), so each wheel's own weight adds wm*r to that
-- lever, its centre r above the ground: M.moment is the sum, and heavy road wheels lean a hull noticeably harder. Wheels follow the road (no wheel hop). Hull inertia is estimated from the
-- wheel footprint, so the motion is a close approximation, not a replay of VPhysics. A physical turret (parts behind a
-- yaw joint) is built level at its average position; veh.swing (kg x units) is how far its weight can swing off that,
-- and the hard-turn and hard-stop leans count it swung the worst way.
local M = {}

local abs, sqrt, max, min, cos, pi, floor = math.abs, math.sqrt, math.max, math.min, math.cos, math.pi, math.floor

M.G = 600          -- Garry's Mod default gravity, units/s^2
M.HARD = 0.5       -- a hard turn or a hard stop, in g
M.SPEED = 260      -- bump test speed, units/s (about 24 km/h)
M.FPS = 60
M.KMH = 0.09144    -- units/s to km/h (1 unit = 1 inch)

-- veh = { mass, h, stations = { { x, y, k, c, ul } ... }, radius }

-- The lever the hull leans on: height of the sprung weight above the tyres' contact with the ground (average over the
-- wheels). veh.h is the weight's height above the wheel centres; station z (wheel centre height) and r override it.
function M.arm(veh)
	local n, sum = #veh.stations, 0
	for _, s in ipairs(veh.stations) do sum = sum + (s.r or veh.radius or 20) - (s.z or -veh.h) end
	return max(0, n > 0 and sum / n or veh.h)
end
-- The whole lever in kg*units: the hull's mass times its height above the ground plus every wheel's mass times its
-- centre's height (station wm, else veh.wheelMass shared evenly). A turn or stop of a units/s^2 pushes M.moment * a.
function M.moment(veh)
	local n = #veh.stations
	local w = veh.mass * M.arm(veh)
	for _, s in ipairs(veh.stations) do
		w = w + (s.wm or (veh.wheelMass or 0) / max(n, 1)) * (s.r or veh.radius or 20)
	end
	return w
end
function M.inertia(veh)
	local x0, x1, y0, y1 = 1e9, -1e9, 1e9, -1e9
	for _, s in ipairs(veh.stations) do
		x0, x1, y0, y1 = min(x0, s.x), max(x1, s.x), min(y0, s.y), max(y1, s.y)
	end
	local r = veh.radius or 20
	local lx, ly = (x1 - x0) + 2 * r, max(y1 - y0, 2 * r)
	local hh = max(12, 0.3 * ly)
	return veh.mass * (lx * lx + hh * hh) / 12, veh.mass * (ly * ly + hh * hh) / 12, x0, x1, y0, y1
end

local function solve3(A, b)
	local m = { { A[1][1], A[1][2], A[1][3], b[1] }, { A[2][1], A[2][2], A[2][3], b[2] }, { A[3][1], A[3][2], A[3][3], b[3] } }
	for c = 1, 3 do
		local p = c
		for r = c + 1, 3 do if abs(m[r][c]) > abs(m[p][c]) then p = r end end
		m[c], m[p] = m[p], m[c]
		if abs(m[c][c]) < 1e-12 then return nil end
		for r = 1, 3 do
			if r ~= c then
				local f = m[r][c] / m[c][c]
				for k = c, 4 do m[r][k] = m[r][k] - f * m[c][k] end
			end
		end
	end
	return { m[1][4] / m[1][1], m[2][4] / m[2][2], m[3][4] / m[3][3] }
end

-- Steady state under a constant braking (aLong > 0 = slowing) and cornering (aLat > 0 = turning left) acceleration.
-- Returns z, pitch (rad, nose up +), roll (rad, right side up +), or nil when the hull would tip over.
function M.static(veh, aLong, aLat)
	local K = { { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 } }
	for _, s in ipairs(veh.stations) do
		local v = { 1, s.x, s.y }
		for i = 1, 3 do for j = 1, 3 do K[i][j] = K[i][j] + s.k * v[i] * v[j] end end
	end
	local W = M.moment(veh)
	local mgh = M.G * W
	K[2][2], K[3][3] = K[2][2] - mgh, K[3][3] - mgh
	-- the springs must out-stiffen the tipping term in every direction (positive definite, Sylvester) or the hull falls over
	local d2 = K[1][1] * K[2][2] - K[1][2] * K[2][1]
	local d3 = K[1][1] * (K[2][2] * K[3][3] - K[2][3] * K[3][2]) - K[1][2] * (K[2][1] * K[3][3] - K[2][3] * K[3][1])
		+ K[1][3] * (K[2][1] * K[3][2] - K[2][2] * K[3][1])
	if K[1][1] <= 0 or d2 <= 0 or d3 <= 0 then return nil end
	-- braking: inertia pushes the centre of mass forward, nose goes down; turning left: it pushes right, right side down
	local q = solve3(K, { 0, -(aLong or 0) * W, -(aLat or 0) * W })
	if not q then return nil end
	return q[1], q[2], q[3]
end

local function bumpAt(s, height, len)
	if s <= 0 or s >= len then return 0, 0 end
	local a = 2 * pi / len
	return height * 0.5 * (1 - cos(a * s)), height * 0.5 * a * math.sin(a * s)
end
M.bumpAt = bumpAt -- road height (and slope) at distance s into the bump, for drawing

local function ramp(t, t0, t1, rise)
	if t < t0 or t > t1 + rise then return 0 end
	if t < t0 + rise then return (t - t0) / rise end
	if t > t1 then return 1 - (t - t1) / rise end
	return 1
end

-- Whole-vehicle tip-over. The vehicle rolls over its outermost wheels when the sideways push times the height of
-- the weight above the ground beats gravity times the distance from the weight to that wheel line. Big wheels raise
-- the weight; wheels close together shorten the distance; soft springs let the hull lean out and shorten it further.
-- Station fields used: x, y (from the sprung centre of mass), z (wheel centre height, default -veh.h), r (radius).
-- Returns the push (in g) that tips it sideways and over the front or rear, plus the geometry used.
function M.tipping(veh)
	local n = #veh.stations
	local m, mw = veh.mass, veh.wheelMass or 0
	local x0, x1, y0, y1, ground = 1e9, -1e9, 1e9, -1e9, 1e9
	for _, s in ipairs(veh.stations) do
		x0, x1, y0, y1 = min(x0, s.x), max(x1, s.x), min(y0, s.y), max(y1, s.y)
		ground = min(ground, (s.z or -veh.h) - (s.r or veh.radius or 20))
	end
	-- height of the whole vehicle's weight (hull and wheels) above the ground
	local wz = 0
	for _, s in ipairs(veh.stations) do wz = wz + ((s.z or -veh.h) - ground) * mw / n end
	local H = max(1, (m * -ground + wz) / (m + mw))
	local frac = m / (m + mw) -- only the hull leans on the springs
	local _, _, ph1 = M.static(veh, 0, 1)
	local _, th1 = M.static(veh, 1, 0)
	local out = { H = H, side = min(-y0, y1), ends = min(-x0, x1), front = x1, right = y1, frac = frac }
	if not ph1 or not th1 then out.lat, out.long = 0, 0 return out end
	local lean = M.arm(veh) * frac * M.G -- outward shift of the weight per g, per radian of lean per unit push
	out.lat = max(0, out.side / (H + lean * abs(ph1)))
	out.long = max(0, out.ends / (H + lean * abs(th1)))
	return out
end

-- One scene. kind: "bump" | "turn" | "brake". Returns frames at M.FPS with z, th, ph, a (0-1: how much of the
-- hard turn or stop is applied), per-wheel road u, spring compression (positive = squashed) and tip (radians the
-- whole vehicle has rolled over its outer wheels in a turn, or over its front wheels when braking; 0 = on all wheels).
function M.scene(veh, kind, opts)
	opts = opts or {}
	local dt, sub = 1 / M.FPS, 8
	local h = dt / sub
	local Ith, Iph, x0, x1 = M.inertia(veh)
	local m, G, n = veh.mass, M.G, #veh.stations
	local arm, W = M.arm(veh), M.moment(veh)
	local bumpH = max(opts.bump or 12, 1)
	local bumpLen = max(2.2 * (veh.radius or 20), 24)
	local speed = opts.speed or M.SPEED
	local a = (opts.g or M.HARD) * G
	local lead = 0.35 * speed -- the bump reaches the front wheel 0.35 s in
	-- "rough": a train of opts.count bumps every opts.spacing units; opts.stagger (0-1) shifts the right-hand side's
	-- bumps by that fraction of the spacing, so the hull rocks as well as pitches (uneven ground)
	local count, spacing = opts.count or 8, max(opts.spacing or 120, bumpLen)
	local shift = (opts.stagger or 0) * spacing
	local dur = kind == "bump" and (lead + (x1 - x0) + bumpLen) / speed + 2.0
		or (kind == "rough" and (lead + (x1 - x0) + count * spacing + shift) / speed + 1.5 or 3.6)
	local z, th, ph, vz, vth, vph = 0, 0, 0, 0, 0, 0
	local frames = { kind = kind, dur = dur, bump = bumpH, bumpLen = bumpLen, speed = speed, lead = lead, front = x1 }
	-- rollover about the outer (turn) or front (brake) wheel line: psi >= 0, inertia of the vehicle about that line
	local tp = kind ~= "bump" and M.tipping(veh) or nil
	local psi, vpsi = 0, 0
	local dist0 = tp and (kind == "turn" and tp.right or tp.front) or 0
	local mt = m + (veh.wheelMass or 0)
	local Ip = tp and mt * (dist0 * dist0 + tp.H * tp.H) * 1.3 or 1
	local u, ud = {}, {}
	local steps = floor(dur * M.FPS + 0.5)
	for f = 0, steps do
		for _ = 1, (f == 0 and 1 or sub) do
			local t = f * dt
			local aLong = kind == "brake" and a * ramp(t, 0.3, 2.0, 0.25) or 0
			local aLat = kind == "turn" and a * ramp(t, 0.3, 2.0, 0.25) or 0
			local Fz, Mth, Mph = 0, -aLong * W + G * W * th, -aLat * W + G * W * ph
			for i = 1, n do
				local s = veh.stations[i]
				if kind == "bump" then u[i], ud[i] = bumpAt(speed * t - lead - (x1 - s.x), bumpH, bumpLen)
					ud[i] = ud[i] * speed
				elseif kind == "rough" then
					local sd = speed * t - lead - (x1 - s.x) - (s.y > 0 and shift or 0)
					if sd > 0 and sd < count * spacing then u[i], ud[i] = bumpAt(sd % spacing, bumpH, bumpLen)
					else u[i], ud[i] = 0, 0 end
					ud[i] = ud[i] * speed
				else u[i], ud[i] = 0, 0 end
				local d = z + s.x * th + s.y * ph
				local dv = vz + s.x * vth + s.y * vph
				local F = -s.k * (d - u[i]) - s.c * (dv - ud[i])
				Fz, Mth, Mph = Fz + F, Mth + s.x * F, Mph + s.y * F
			end
			if f > 0 then
				vz, vth, vph = vz + Fz / m * h, vth + Mth / Ith * h, vph + Mph / Iph * h
				z, th, ph = z + vz * h, th + vth * h, ph + vph * h
				-- a hull that tips over stops at a clearly visible angle instead of running off to infinity
				if abs(th) > 0.5 then th, vth = th > 0 and 0.5 or -0.5, 0 end
				if abs(ph) > 0.5 then ph, vph = ph > 0 and 0.5 or -0.5, 0 end
				if abs(z) > 200 then z, vz = z > 0 and 200 or -200, 0 end
				if tp then
					-- the hull's lean moves the weight toward the wheel line it would tip over (turn left: right side;
					-- braking: front), shortening the lever that keeps it down
					local acc = kind == "turn" and aLat or aLong
					local shift = (kind == "turn" and -ph or -th) * arm * tp.frac
					local d = dist0 - shift
					local cp, sp = cos(psi), math.sin(psi)
					local tau = mt * (acc * (d * sp + tp.H * cp) - G * (d * cp - tp.H * sp))
					if psi > 0 or tau > 0 then
						vpsi = vpsi + tau / Ip * h
						psi = psi + vpsi * h
						if psi <= 0 then psi, vpsi = 0, 0 end
						if psi >= 1.4 then psi, vpsi = 1.4, 0 end -- on its side
					end
				end
			end
		end
		local t = f * dt
		local fr = { t = t, z = z, th = th, ph = ph, u = {}, comp = {}, a = kind == "bump" and 0 or ramp(t, 0.3, 2.0, 0.25), tip = psi }
		for i = 1, n do
			local s = veh.stations[i]
			fr.u[i] = u[i] or 0
			fr.comp[i] = (u[i] or 0) - (z + s.x * th + s.y * ph)
		end
		frames[#frames + 1] = fr
	end
	return frames
end

-- Plain-language numbers for the readout.
function M.metrics(veh, opts)
	local out = {}
	local fsum, zsum, n = 0, 0, #veh.stations
	for _, s in ipairs(veh.stations) do
		local mi = max(s.m or veh.mass / n, 1e-3)
		fsum = fsum + sqrt(s.k / mi) / (2 * pi)
		zsum = zsum + s.c / (2 * sqrt(s.k * mi))
	end
	out.freq, out.zeta = fsum / n, zsum / n
	-- a physical turret swung to the outside of the turn (or over the front) adds G x swing to the push's a x W
	local a = M.HARD * M.G + M.G * (veh.swing or 0) / max(M.moment(veh), 1e-6)
	local _, _, roll = M.static(veh, 0, a)
	local _, pitch = M.static(veh, a, 0)
	out.tips = roll == nil or pitch == nil
	out.lean = roll and abs(roll) * 180 / pi or 90
	out.dive = pitch and abs(pitch) * 180 / pi or 90
	local tp = M.tipping(veh)
	out.tipLat, out.tipLong = tp.lat, tp.long
	out.tip = min(tp.lat, tp.long) -- the push, in g, that rolls the whole vehicle over (sideways or end over end)
	out.tipSide = tp.lat <= tp.long
	-- settling after the bump: from the moment the last wheel leaves it
	local fr = M.scene(veh, "bump", opts)
	local _, _, x0, x1 = M.inertia(veh)
	local tEnd = (fr.lead + (x1 - x0) + fr.bumpLen) / fr.speed
	local half = (x1 - x0) / 2
	local peak, peakZ, peakComp = 0, 0, 0
	for _, f in ipairs(fr) do
		peak = max(peak, abs(f.z) + abs(f.th) * half)
		peakZ = max(peakZ, abs(f.z))
		for i = 1, n do peakComp = max(peakComp, f.comp[i]) end
	end
	-- a bounce is a swing past rest of more than 10% of the hull's own peak motion; settled = within 5% of it
	local thrZ, thrR = 0.1 * peakZ, 0.05 * peak
	local settle, crossings, last = 0, 0, nil
	for _, f in ipairs(fr) do
		if f.t >= tEnd then
			if abs(f.z) + abs(f.th) * half > thrR then settle = f.t - tEnd end
			if abs(f.z) > thrZ then
				local sgn = f.z > 0
				if last ~= nil and sgn ~= last then crossings = crossings + 1 end
				last = sgn
			end
		end
	end
	out.settle = settle
	out.bounces = crossings
	out.peak = peak
	out.peakComp = peakComp
	return out
end

-- How well a gun on this hull holds its aim: drives the hull over uneven ground (lumps and low rises, different under
-- each side) with a hard turn and a hard stop on the way, and lets a gun drive that turns at most M.GUN_SLEW deg/s and
-- sees the hull one tick late chase the tilt. Returns the RMS aim error in degrees, averaged over every direction the
-- gun can face, and the RMS tilt rate in deg/s. veh.Iroll, veh.Ipitch: the hull's real inertia about its centre of mass
-- (kg units^2); without them the wheel footprint's estimate is used. Checked against native drives of one tank over
-- the same kind of ground: it ranks the settings as measured, close up to Firmness 50 and too harsh above it.
M.GUN_SLEW = 10
local ROAD_STEP, ROAD_LEN = 2, 2800
local roads, roadCount = {}, 0
local function gunRoad(r)
	local key = floor(r + 0.5)
	if roads[key] then return roads[key] end
	if roadCount >= 16 then roads, roadCount = {}, 0 end
	r = max(key, 2)
	local n, scale, seed = floor(ROAD_LEN / ROAD_STEP), min(1, r / 30), 7
	local function rnd() seed = (seed * 16807) % 2147483647 return seed / 2147483647 end
	local out = {}
	for side = 1, 2 do
		local ground = {}
		for i = 0, n do ground[i] = 0 end
		local y = side == 1 and 150 or 400
		while y < ROAD_LEN - 300 do -- rises 376 long
			local slope = (2.5 + 3 * rnd()) * pi / 180 * scale
			for i = floor((y - 188) / ROAD_STEP), floor((y + 188) / ROAD_STEP) do
				if i >= 0 and i <= n then ground[i] = max(ground[i], (188 - abs(i * ROAD_STEP - y)) * slope) end
			end
			y = y + 420 + 260 * rnd()
		end
		y = side == 1 and 100 or 160
		while y < ROAD_LEN - 100 do -- lumps 12 long
			local h = (2 + 8 * rnd()) * scale
			for i = floor((y - 6) / ROAD_STEP), floor((y + 6) / ROAD_STEP) do ground[i] = max(ground[i], h) end
			y = y + 70 + 170 * rnd()
		end
		-- the wheel's centre rides over the ground's highest contact, not down into every gap
		local path, reach = {}, floor(r / ROAD_STEP)
		for i = 0, n do
			local u = ground[i]
			for k = -reach, reach do
				local g = ground[i + k]
				if g and g > 0 then u = max(u, g + sqrt(max(0, r * r - (k * ROAD_STEP) ^ 2)) - r) end
			end
			path[i] = u
		end
		out[side] = path
	end
	roads[key], roadCount = out, roadCount + 1
	return out
end

function M.gun(veh)
	local n, G, m = #veh.stations, M.G, veh.mass
	local Ith, Iph, x0, x1 = M.inertia(veh)
	Ith, Iph = max(veh.Ipitch or Ith, 1e-3), max(veh.Iroll or Iph, 1e-3)
	local W, tick, sub, speed = M.moment(veh), 1 / 66, 8, 400
	local h = tick / sub
	local path, prev = {}, {}
	for i, s in ipairs(veh.stations) do path[i], prev[i] = gunRoad(s.r or veh.radius or 20)[s.y > 0 and 2 or 1], 0 end
	local z, th, ph, vz, vth, vph = 0, 0, 0, 0, 0, 0
	local eth, eph, lth, lph = 0, 0, 0, 0 -- the gun's error now and as it saw it last tick
	local slew = M.GUN_SLEW * pi / 180 * tick
	local err, rate, count = 0, 0, floor(6 / tick)
	for f = 1, count do
		local t = f * tick
		local aLat, aLong = M.HARD * G * ramp(t, 1.5, 2.8, 0.25), M.HARD * G * ramp(t, 4.2, 5.2, 0.25)
		local oth, oph = th, ph
		for q = 1, sub do
			local at = speed * (t - tick + q * h) - x1
			local Fz, Mth, Mph = 0, W * (G * th - aLong), W * (G * ph - aLat)
			for i = 1, n do
				local s = veh.stations[i]
				local p = max(0, at + s.x) / ROAD_STEP
				local k = floor(p)
				local lo, hi = path[i][k] or 0, path[i][k + 1] or 0
				local u = lo + (hi - lo) * (p - k)
				local F = -s.k * (z + s.x * th + s.y * ph - u) - s.c * (vz + s.x * vth + s.y * vph - (u - prev[i]) / h)
				prev[i] = u
				F = max(F, -(s.m or m / n) * G) -- a wheel cannot pull on the ground
				Fz, Mth, Mph = Fz + F, Mth + s.x * F, Mph + s.y * F
			end
			vz, vth, vph = vz + Fz / m * h, vth + Mth / Ith * h, vph + Mph / Iph * h
			z, th, ph = z + vz * h, th + vth * h, ph + vph * h
			if abs(th) > 0.5 then th, vth = th > 0 and 0.5 or -0.5, 0 end
			if abs(ph) > 0.5 then ph, vph = ph > 0 and 0.5 or -0.5, 0 end
		end
		local dth, dph = th - oth, ph - oph
		local gth, gph = max(-slew, min(slew, lth)), max(-slew, min(slew, lph))
		lth, lph = eth, eph
		eth, eph = eth + dth - gth, eph + dph - gph
		err, rate = err + (eth * eth + eph * eph) / 2, rate + (dth * dth + dph * dph) / 2
	end
	return sqrt(err / count) * 180 / pi, sqrt(rate / count) / tick * 180 / pi
end

-- One number for how good a setup is, lower is better (sv_core.lua SS.Optimize): how far a gun on it wanders off its aim.
-- The hard turn and stop in M.gun are what keep the springs from going too soft. Returns it, the metrics and the wander.
function M.score(veh)
	local mt, gun = M.metrics(veh, { bump = 12 }), M.gun(veh)
	return (mt.tips and 100 or 0) + gun, mt, gun
end

-- Words for the numbers (shared by the menu, the HUD and the README art).
M.GRIP = 0.907 -- the most grip any tyre gets in Garry's Mod, in g (measured: handling.lua)
function M.words(mt, grip)
	grip = grip or M.GRIP
	local w = {}
	w.freq = mt.freq < 2.2 and "SOFT" or (mt.freq <= 3.5 and "MEDIUM" or "FIRM")
	w.lean = mt.tips and "TIPS OVER" or (mt.lean < 0.75 and "FLAT" or (mt.lean < 1.5 and "SOME LEAN" or "LEANS A LOT"))
	w.dive = mt.tips and "TIPS OVER" or (mt.dive < 0.75 and "FLAT" or (mt.dive < 1.5 and "SOME DIVE" or "DIVES A LOT"))
	-- the tyres grip at most `grip` g, so a vehicle that needs more than that to tip cannot be tipped by turning alone
	w.tip = mt.tip == nil and "" or (mt.tip < 0.6 and "TOPPLES" or (mt.tip < grip and "RISKY" or "STABLE"))
	w.bounce = mt.bounces == 0 and "NO BOUNCE" or (mt.bounces == 1 and "ONE BOUNCE" or (mt.bounces .. " BOUNCES"))
	return w
end

-- Simple mode: one Firmness slider (0 soft .. 100 firm) sets how far the hull may lean in a hard turn, and the bounce
-- frequency that gives that lean is solved from the vehicle's own weight, height and wheel spread. The same Hz feels
-- flat on a wide, low tank and floppy on a tall, narrow one, so players pick the feel and the tool picks the Hz.
-- Firmness 50 = 0.55 degrees, what heavy tanks tuned by feel settled on (3 Hz on 1000 kg, 32 high, 106 wide).
M.SIMPLE = { soft = 3, mid = 0.55, firm = 0.2, fmin = 1, fmax = 5, zeta = 0.45 }

function M.targetLean(firmness)
	local S = M.SIMPLE
	local v = min(100, max(0, firmness or 50))
	if v <= 50 then return S.soft * (S.mid / S.soft) ^ (v / 50) end
	return S.mid * (S.firm / S.mid) ^ ((v - 50) / 50)
end

-- veh1: the vehicle with its springs planned at 1 Hz (every k grows with f^2). Solves the steady hard-turn and
-- hard-stop lean (a W + g S) / (f^2 R - g W) = target for f (W = M.moment, S = veh.swing, a physical turret's
-- worst-case moment), takes the firmer of the two, and clamps to [fmin, fmax].
function M.solveFrequency(veh1, leanDeg)
	local W = M.moment(veh1)
	local R, P = 0, 0
	for _, s in ipairs(veh1.stations) do
		R, P = R + s.k * s.y * s.y, P + s.k * s.x * s.x
	end
	local need = (M.HARD * M.G * W + M.G * (veh1.swing or 0)) / (max(leanDeg, 0.01) * pi / 180) + M.G * W
	local f2 = 0
	if R > 1e-6 then f2 = need / R end
	if P > 1e-6 then f2 = max(f2, need / P) end
	return min(M.SIMPLE.fmax, max(M.SIMPLE.fmin, sqrt(f2)))
end

-- Simple mode's front/rear balance. Measured on a dedicated server (selftest ss_steertest.lua): after a hard turn
-- while driving forward, a tank keeps turning less when its rear springs are firmer (weight ahead of the wheels'
-- middle: 101 deg at bias 0, 95 at -0.5, 89 at -1.0; centred: 69 / 65; weight behind: no change). So pick the
-- firmest rear that costs no ride: try bias -0.75, -0.5, -0.25 and keep the first whose single bump adds no bounce
-- and dives and settles within 10% of bias 0. build(f, bias) returns the vehicle planned at that frequency and bias.
-- Returns frequency, bias.
M.SIMPLE.biases = { -0.75, -0.5, -0.25 }
function M.simpleTune(build, firmness, fixF, fixB)
	local lean = M.targetLean(firmness)
	local function at(b)
		local f = fixF or M.solveFrequency(build(1, b), lean)
		return f, build(f, b)
	end
	if fixB then return (at(fixB)), fixB end -- the player set the bias: only the frequency is solved
	local f0, v0 = at(0)
	local base = M.metrics(v0, { bump = 12 })
	for _, b in ipairs(M.SIMPLE.biases) do
		local f, v = at(b)
		local mt = M.metrics(v, { bump = 12 })
		if not mt.tips and mt.bounces <= base.bounces and mt.dive <= base.dive * 1.1 + 0.02
			and mt.settle <= base.settle * 1.1 + 0.02 then
			return f, b
		end
	end
	return f0, 0
end

-- An example tank for previews before anything is selected: 6 wheels, 1500 kg hull, 100 kg wheels of radius 20 whose
-- centres sit 10 below the hull's centre of mass, the hull between the two rows of wheels.
function M.example(plan, cfg)
	local xs, ys = { 72, 0, -72, 72, 0, -72 }, { -52, -52, -52, 52, 52, 52 }
	local mass = 1500
	local p = plan({ xs = xs, ys = ys, sprungMass = mass, gravity = M.G, frequency = cfg.frequency, dampingRatio = cfg.damping_ratio,
		mode = cfg.mode, bias = cfg.bias, travelAngle = 0, rideOffset = 0, overrideConstant = cfg.override_constant,
		overrideDamping = cfg.override_damping, overridePreload = -1 })
	local veh = { mass = mass, h = 10, radius = 20, wheelMass = 600, stations = {}, example = true,
		hull = { x0 = -86, x1 = 86, y0 = -40, y1 = 40, z0 = -8, z1 = 16 } }
	local cmax = 3400 -- what one physics step can follow on this tank (SSMath.stepCheck)
	for i = 1, 6 do
		local s = p.stations[i]
		local c = s.damping
		if (cfg.override_damping or 0) <= 0 then c = min(c, cmax) end
		veh.stations[i] = { x = xs[i], y = ys[i], z = -10, r = 20, k = s.constant, c = c, m = s.mass }
	end
	return veh
end

return M
