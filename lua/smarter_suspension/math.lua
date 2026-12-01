-- Smarter Suspension: pure spring and load math.
-- No GMod API is used here, so tests/test_math.lua can run it under plain LuaJIT.
--
-- Model (one station per wheel, sprung mass = everything physically constrained to the hull):
--   * Static loads F_i: the least-norm distribution that satisfies total force and both
--     moments about the sprung centre of mass. This is also the exact equilibrium of a rigid
--     hull on equal springs, so the hull sits level in every spring mode below.
--   * Spring rate k_i from the target bounce frequency f: k = m * (2*pi*f)^2.
--   * Damping c_i = 2 * zeta * sqrt(k_i * m_i) (zeta ~0.73 matches the tested MT-8 setup).
--   * Preload p_i (extra natural length along the travel axis) holds the built ride height:
--     k_i * p_i = F_i * cos(travel angle), plus the ride-height offset.
local M = {}

local abs, sqrt, max, min, cos, rad, deg, acos, pi =
	math.abs, math.sqrt, math.max, math.min, math.cos, math.rad, math.deg, math.acos, math.pi

M.MODE_FREQUENCY = 1 -- every wheel bounces at the same rate (stiffness follows its load)
M.MODE_STIFFNESS = 2 -- every wheel has the same spring constant (preload follows its load)

-- Gaussian elimination with partial pivoting for an n x n system (n <= 3).
local function solve(G, r, n)
	local a = {}
	for i = 1, n do
		a[i] = {}
		for j = 1, n do a[i][j] = G[i][j] end
		a[i][n + 1] = r[i]
	end
	for col = 1, n do
		local piv = col
		for row = col + 1, n do
			if abs(a[row][col]) > abs(a[piv][col]) then piv = row end
		end
		if abs(a[piv][col]) < 1e-9 then return nil end
		a[col], a[piv] = a[piv], a[col]
		for row = col + 1, n do
			local f = a[row][col] / a[col][col]
			for k = col, n + 1 do a[row][k] = a[row][k] - f * a[col][k] end
		end
	end
	local x = {}
	for row = n, 1, -1 do
		local s = a[row][n + 1]
		for k = row + 1, n do s = s - a[row][k] * x[k] end
		x[row] = s / a[row][row]
	end
	return x
end

local function spread(t)
	local lo, hi = math.huge, -math.huge
	for i = 1, #t do lo = min(lo, t[i]) hi = max(hi, t[i]) end
	return hi - lo, max(abs(lo), abs(hi))
end

-- xs, ys: station positions relative to the sprung centre of mass (x forward, y lateral).
-- Returns loads (same units as weight) and whether the centre of mass lies outside the support.
function M.distributeLoads(xs, ys, weight)
	local n = #xs
	local basis = { function() return 1 end }
	local sx, lx = spread(xs)
	local sy, ly = spread(ys)
	-- Normalised coordinates keep the matrix well conditioned; a direction with no spread
	-- (all wheels in one line) carries no moment information and is dropped.
	if sx > 1 then basis[#basis + 1] = function(i) return xs[i] / lx end end
	if sy > 1 then basis[#basis + 1] = function(i) return ys[i] / ly end end

	local lambda
	while not lambda do
		local m = #basis
		local G, r = {}, {}
		for a = 1, m do
			G[a] = {}
			for b = 1, m do
				local s = 0
				for i = 1, n do s = s + basis[a](i) * basis[b](i) end
				G[a][b] = s
			end
			r[a] = (a == 1) and weight or 0
		end
		lambda = solve(G, r, m)
		if not lambda then basis[#basis] = nil end
	end

	local loads, unsupported = {}, false
	local floor = 0.05 * weight / n
	for i = 1, n do
		local f = 0
		for a = 1, #basis do f = f + lambda[a] * basis[a](i) end
		if f < floor then unsupported = true f = floor end
		loads[i] = f
	end
	return loads, unsupported
end

-- Can one physics step follow the built suspension? Each motion (the hull bouncing, rolling and pitching on its
-- springs, and each wheel on its own spring) with stiffness K, damping C and mass (or inertia) m takes, per step dt,
-- h = sqrt(K/m) dt and b = C dt / m. A semi-implicit step (Source's) is stable while h^2 + 2b < 4; measured natively
-- (selftest ss_stiffprobe.lua: a 1100 kg hull rattles from about 4.5 on this estimate, 2200 kg hulls stay steady at
-- 3.2), so plans keep every motion at or under M.STEP_Q. st[i] = { k, c } per wheel (totals); xs, ys about the centre
-- of mass; wms: wheel masses; mass, Iroll, Ipitch: the rigid hull. Returns the worst Q, its motion, h^2 and b.
M.STEP_Q = 3.2
function M.stepCheck(st, xs, ys, wms, mass, Iroll, Ipitch, dt)
	local Kz, Cz, Kr, Cr, Kp, Cp = 0, 0, 0, 0, 0, 0
	local worst, which, wh, wb = -1, "heave", 0, 0
	local function consider(K, C, m, name)
		m = max(m, 1e-6)
		local h2, b = K / m * dt * dt, C * dt / m
		if h2 + 2 * b > worst then worst, which, wh, wb = h2 + 2 * b, name, h2, b end
	end
	for i = 1, #st do
		local k, c, y2, x2 = st[i][1], st[i][2], ys[i] ^ 2, xs[i] ^ 2
		Kz, Cz, Kr, Cr, Kp, Cp = Kz + k, Cz + c, Kr + k * y2, Cr + c * y2, Kp + k * x2, Cp + c * x2
		consider(k, c, wms[i] or 1, "wheel")
	end
	consider(Kz, Cz, mass, "heave")
	consider(Kr, Cr, Iroll, "roll")
	consider(Kp, Cp, Ipitch, "pitch")
	return worst, which, wh, wb
end

-- Scales of stiffness (sk) and damping (sd) that bring every motion to M.STEP_Q or under: damping goes first (it costs
-- only some settling), stiffness only when the springs alone use most of the margin. Returns sk, sd (1, 1 = untouched).
function M.stabilize(st, xs, ys, wms, mass, Iroll, Ipitch, dt)
	local sk, sd = 1, 1
	local cur = {}
	for i = 1, #st do cur[i] = { st[i][1], st[i][2] } end
	for _ = 1, 30 do
		local q, _, h2, b = M.stepCheck(cur, xs, ys, wms, mass, Iroll, Ipitch, dt)
		if q <= M.STEP_Q + 1e-9 then break end
		local fk, fd = 1, 1
		if h2 <= 0.6 * M.STEP_Q then
			fd = max(0.02, (M.STEP_Q - h2) / (2 * max(b, 1e-9)) * 0.999)
		else
			fk = 0.6 * M.STEP_Q / h2
			fd = sqrt(fk) -- c = 2 zeta sqrt(k m): softer springs, proportionally less damping
		end
		sk, sd = sk * fk, sd * fd
		for i = 1, #cur do cur[i][1], cur[i][2] = cur[i][1] * fk, cur[i][2] * fd end
	end
	return sk, sd
end

-- Travel angle that lines the travel axis up with the push from a bump of the given height
-- (the contact force points from the bump edge to the wheel centre).
function M.bumpAngle(radius, bumpHeight)
	if radius <= 0 or bumpHeight <= 0 then return 0 end
	return deg(acos(max(0, min(1, (radius - bumpHeight) / radius))))
end

-- p fields: xs, ys, sprungMass, gravity, frequency, dampingRatio, mode, bias, travelAngle,
-- rideOffset, overrideConstant (<= 0 = auto), overrideDamping (<= 0 = auto), overridePreload (< 0 = auto).
function M.plan(p)
	local n = #p.xs
	local g = p.gravity
	local weight = p.sprungMass * g
	local loads, unsupported = M.distributeLoads(p.xs, p.ys, weight)
	local omega2 = (2 * pi * p.frequency) ^ 2
	local cosT = cos(rad(p.travelAngle or 0))
	local _, xReach = spread(p.xs)
	local out = { weight = weight, unsupported = unsupported, stations = {} }

	for i = 1, n do
		local load = loads[i]
		local m = load / g
		local k = (p.mode == M.MODE_STIFFNESS) and (p.sprungMass / n) * omega2 or m * omega2
		if xReach > 0 then k = k * max(0.05, 1 + (p.bias or 0) * p.xs[i] / xReach) end
		if (p.overrideConstant or 0) > 0 then k = p.overrideConstant end
		-- the stiffest a wheel can really be (GMod's per-spring cap x the springs allowed): ask for more and the springs
		-- are this soft anyway, so plan the preload and damping on what is delivered
		if p.kMax and k > p.kMax then k, out.limited = p.kMax, true end

		local c = 2 * (p.dampingRatio or 0.7) * sqrt(k * m)
		if (p.overrideDamping or 0) > 0 then c = p.overrideDamping end

		local preload = load * cosT / k + (p.rideOffset or 0) / cosT
		if (p.overridePreload or -1) >= 0 then preload = p.overridePreload end

		out.stations[i] = {
			load = load,
			mass = m,
			constant = k,
			damping = c,
			preload = preload,
			frequency = sqrt(k / m) / (2 * pi),
			zeta = c / (2 * sqrt(k * m)),
		}
	end
	return out
end

return M
