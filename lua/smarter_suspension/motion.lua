-- Smarter Suspension: motion preview model. Pure Lua (no GMod API), shared by the client menu preview (cl_fx.lua),
-- tests/test_motion.lua and the README animations (tools/make_art.py runs it through tools/motion_dump.lua).
--
-- Model: a rigid hull of mass m on linear springs and dampers, one per wheel, with three degrees of freedom:
-- heave z (up), pitch th (nose up) and roll ph (right side up). The wheel at (x forward, y right) of the centre of
-- mass moves by d = z + x*th + y*ph and its spring pushes F = -k (d - u) - c (d' - u'), where u is the road under
-- that wheel. The centre of mass sits h above the wheel centres, so tilting it adds m*g*h*angle (it wants to tip
-- further) and accelerating adds m*a*h. Wheels follow the road (no wheel hop). Hull inertia is estimated from the
-- wheel footprint, so the motion is a close approximation, not a replay of VPhysics.
local M = {}

local abs, sqrt, max, min, cos, pi, floor = math.abs, math.sqrt, math.max, math.min, math.cos, math.pi, math.floor

M.G = 600          -- Garry's Mod default gravity, units/s^2
M.HARD = 0.5       -- a hard turn or a hard stop, in g
M.SPEED = 260      -- bump test speed, units/s (about 24 km/h)
M.FPS = 60
M.KMH = 0.09144    -- units/s to km/h (1 unit = 1 inch)

-- veh = { mass, h, stations = { { x, y, k, c, ul } ... }, radius }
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
	local mgh = veh.mass * M.G * veh.h
	K[2][2], K[3][3] = K[2][2] - mgh, K[3][3] - mgh
	-- the springs must out-stiffen the tipping term in every direction (positive definite, Sylvester) or the hull falls over
	local d2 = K[1][1] * K[2][2] - K[1][2] * K[2][1]
	local d3 = K[1][1] * (K[2][2] * K[3][3] - K[2][3] * K[3][2]) - K[1][2] * (K[2][1] * K[3][3] - K[2][3] * K[3][1])
		+ K[1][3] * (K[2][1] * K[3][2] - K[2][2] * K[3][1])
	if K[1][1] <= 0 or d2 <= 0 or d3 <= 0 then return nil end
	-- braking: inertia pushes the centre of mass forward, nose goes down; turning left: it pushes right, right side down
	local q = solve3(K, { 0, -veh.mass * (aLong or 0) * veh.h, -veh.mass * (aLat or 0) * veh.h })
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

-- One scene. kind: "bump" | "turn" | "brake". Returns frames at M.FPS with z, th, ph, a (0-1: how much of the
-- hard turn or stop is applied), per-wheel road u and spring compression (positive = squashed).
function M.scene(veh, kind, opts)
	opts = opts or {}
	local dt, sub = 1 / M.FPS, 8
	local h = dt / sub
	local Ith, Iph, x0, x1 = M.inertia(veh)
	local m, G, n = veh.mass, M.G, #veh.stations
	local bumpH = max(opts.bump or 12, 1)
	local bumpLen = max(2.2 * (veh.radius or 20), 24)
	local speed = opts.speed or M.SPEED
	local a = (opts.g or M.HARD) * G
	local lead = 0.35 * speed -- the bump reaches the front wheel 0.35 s in
	local dur = kind == "bump" and (lead + (x1 - x0) + bumpLen) / speed + 2.0 or 3.6
	local z, th, ph, vz, vth, vph = 0, 0, 0, 0, 0, 0
	local frames = { kind = kind, dur = dur, bump = bumpH, bumpLen = bumpLen, speed = speed, lead = lead, front = x1 }
	local u, ud = {}, {}
	local steps = floor(dur * M.FPS + 0.5)
	for f = 0, steps do
		for _ = 1, (f == 0 and 1 or sub) do
			local t = f * dt
			local aLong = kind == "brake" and a * ramp(t, 0.3, 2.0, 0.25) or 0
			local aLat = kind == "turn" and a * ramp(t, 0.3, 2.0, 0.25) or 0
			local Fz, Mth, Mph = 0, -m * aLong * veh.h + m * G * veh.h * th, -m * aLat * veh.h + m * G * veh.h * ph
			for i = 1, n do
				local s = veh.stations[i]
				if kind == "bump" then u[i], ud[i] = bumpAt(speed * t - lead - (x1 - s.x), bumpH, bumpLen)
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
			end
		end
		local t = f * dt
		local fr = { t = t, z = z, th = th, ph = ph, u = {}, comp = {}, a = kind == "bump" and 0 or ramp(t, 0.3, 2.0, 0.25) }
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
	local a = M.HARD * M.G
	local _, _, roll = M.static(veh, 0, a)
	local _, pitch = M.static(veh, a, 0)
	out.tips = roll == nil or pitch == nil
	out.lean = roll and abs(roll) * 180 / pi or 90
	out.dive = pitch and abs(pitch) * 180 / pi or 90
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

-- Words for the numbers (shared by the menu, the HUD and the README art).
function M.words(mt)
	local w = {}
	w.freq = mt.freq < 1.2 and "SOFT" or (mt.freq <= 2.2 and "MEDIUM" or "FIRM")
	w.lean = mt.tips and "TIPS OVER" or (mt.lean < 1.5 and "FLAT" or (mt.lean < 4 and "SOME LEAN" or "LEANS A LOT"))
	w.dive = mt.tips and "TIPS OVER" or (mt.dive < 1.5 and "FLAT" or (mt.dive < 4 and "SOME DIVE" or "DIVES A LOT"))
	w.bounce = mt.bounces == 0 and "NO BOUNCE" or (mt.bounces == 1 and "ONE BOUNCE" or (mt.bounces .. " BOUNCES"))
	return w
end

-- An example tank for previews before anything is selected: 6 wheels, 1500 kg hull, 100 kg wheels.
function M.example(plan, cfg)
	local xs, ys = { 72, 0, -72, 72, 0, -72 }, { -52, -52, -52, 52, 52, 52 }
	local mass = 1500
	local p = plan({ xs = xs, ys = ys, sprungMass = mass, gravity = M.G, frequency = cfg.frequency, dampingRatio = cfg.damping_ratio,
		mode = cfg.mode, bias = cfg.bias, travelAngle = 0, rideOffset = 0, overrideConstant = cfg.override_constant,
		overrideDamping = cfg.override_damping, overridePreload = -1 })
	local veh = { mass = mass, h = 10, radius = 20, stations = {}, example = true }
	local cmax = 0.62 * 100 * 66
	for i = 1, 6 do
		local s = p.stations[i]
		local c = s.damping
		if (cfg.override_damping or 0) <= 0 then c = min(c, cmax) end
		veh.stations[i] = { x = xs[i], y = ys[i], k = s.constant, c = c, m = s.mass }
	end
	return veh
end

return M
