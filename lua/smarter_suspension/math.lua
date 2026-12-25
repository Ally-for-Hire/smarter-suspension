-- Smarter Suspension: pure spring and load math.
-- No GMod API is used here, so tests/test_math.lua can run it under plain LuaJIT.
--
-- Model (one station per wheel, sprung mass = everything physically constrained to the hull):
--   * Static loads F_i: the most even distribution that satisfies total force and both moments
--     about the sprung centre of mass with every wheel pushing (a wheel cannot pull the ground).
--     The preloads hold exactly these loads, so the hull sits level wherever its weight is.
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

-- The most even loads (least sum of squares) that carry a unit weight with every wheel at `floor` or more, or nil when
-- no such loads exist. basis[a](i): force and moment rows; start: multipliers to begin from. The optimum has the form
-- f_i = max(floor, lambda . a_i), so only lambda (at most 3 numbers) is searched: Newton's method on the convex dual.
local function boundedLoads(basis, n, floor, start)
	local m, lam = #basis, {}
	for a = 1, m do lam[a] = start[a] end
	local function eval(l)
		local D, g, H, f = -l[1], {}, {}, {}
		for a = 1, m do g[a], H[a] = a == 1 and -1 or 0, {} for b = 1, m do H[a][b] = a == b and 1e-6 or 0 end end
		for i = 1, n do
			local t = 0
			for a = 1, m do t = t + l[a] * basis[a](i) end
			f[i] = max(floor, t)
			D = D + (t > floor and t * t / 2 or floor * t - floor * floor / 2)
			for a = 1, m do
				g[a] = g[a] + f[i] * basis[a](i)
				if t > floor then for b = 1, m do H[a][b] = H[a][b] + basis[a](i) * basis[b](i) end end
			end
		end
		return D, g, H, f
	end
	local D, g, H, f = eval(lam)
	for _ = 1, 60 do
		local err = 0
		for a = 1, m do err = max(err, abs(g[a])) end
		if err < 1e-7 then return f end
		local step = solve(H, g, m)
		if not step then return nil end
		local slope, t, moved = 0, 1, false
		for a = 1, m do slope = slope + g[a] * step[a] end
		while t > 1e-6 and not moved do
			local try = {}
			for a = 1, m do try[a] = lam[a] - t * step[a] end
			local D2, g2, H2, f2 = eval(try)
			if D2 <= D - 1e-4 * t * slope + 1e-15 then lam, D, g, H, f, moved = try, D2, g2, H2, f2, true end
			t = t / 2
		end
		if not moved then return nil end
	end
	return nil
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

	-- Weight far off the middle asks the far wheels to pull. Share the load again with every wheel pushing: at least 5% of
	-- an even share, or 0.5% when the weight is almost over the outer wheels. Only weight truly outside them has no answer.
	local low = math.huge
	for i = 1, n do
		local f = 0
		for a = 1, #basis do f = f + lambda[a] * basis[a](i) end
		low = min(low, f)
	end
	if low < 0.05 * weight / n then
		local start = {}
		for a = 1, #basis do start[a] = lambda[a] / weight end
		local f = boundedLoads(basis, n, 0.05 / n, start) or boundedLoads(basis, n, 0.005 / n, start)
		if f then
			for i = 1, n do f[i] = f[i] * weight end
			return f, false
		end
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

-- Can one physics step follow the built suspension? A spring and its damper push hull and wheel once a step, so what
-- counts is the fastest motion of the whole vehicle on them: hull up, rolling or pitching against its wheels. Per step dt
-- every wheel's spring gives a push of q = 2 c dt + k dt^2; the worst motion's push on the masses it moves, Q, must stay
-- under 4, or each step overshoots by more than the last. That is proved for the semi-implicit step Source takes. Measured on a
-- dedicated server: hulls on six wheels in free fall follow it to three digits (a knock dies out at Q 3.9 and grows at 4.2), and
-- vehicles driven over bumps got smoother with more damping up to 4.2 and flew apart at 4.6.
-- Taking hull and wheel one at a time reads too low: they move against each other, so with equal wheels their shares add up.
-- st[i] = { k, c } per wheel (totals); xs, ys about the centre of mass; wms: wheel masses; mass, Iroll, Ipitch: the rigid
-- hull. Returns Q, what moves most in that motion, and the parts of Q that come from stiffness and (half) from damping.
M.STEP_Q = 3.5
-- The most damping one wheel can take with springs of stiffness k: three quarters of that, the rest is for the hull in the same motion.
function M.wheelDamping(k, wm, dt)
	dt = max(dt, 1e-4)
	return max(0.1 * wm / dt, (0.75 * M.STEP_Q * wm / dt - k * dt) / 2)
end
function M.stepCheck(st, xs, ys, wms, mass, Iroll, Ipitch, dt)
	local n, a, q = #st, {}, {}
	local sm, sr, sp = 1 / sqrt(max(mass, 1e-6)), 1 / sqrt(max(Iroll, 1e-6)), 1 / sqrt(max(Ipitch, 1e-6))
	for i = 1, n do
		local s = sqrt(max(2 * st[i][2] * dt + st[i][1] * dt * dt, 0))
		q[i], a[i] = s, { s * sm, s * ys[i] * sr, s * xs[i] * sp, s / sqrt(max(wms[i] or 1, 1e-6)) }
	end
	local worst, which, wh, wb = -1, "heave", 0, 0
	for start = 1, 4 do -- the largest eigenvalue by repeated steps, from each kind of motion: up, roll, pitch, one wheel
		local u1, u2, u3, w = start == 1 and 1 or 0, start == 2 and 1 or 0, start == 3 and 1 or 0, {}
		for i = 1, n do w[i] = -0.3 * a[i][4] * (start < 4 and a[i][start] or 1) end
		local top = 0
		for _ = 1, 25 do -- reads 0.1% low at most
			local h1, h2, h3, s = 0, 0, 0, 0
			for i = 1, n do
				local e = a[i]
				local r = e[1] * u1 + e[2] * u2 + e[3] * u3 - e[4] * w[i]
				h1, h2, h3 = h1 + e[1] * r, h2 + e[2] * r, h3 + e[3] * r
				w[i] = -e[4] * r
				s = s + w[i] * w[i]
			end
			top = sqrt(s + h1 * h1 + h2 * h2 + h3 * h3)
			if top < 1e-12 then break end
			u1, u2, u3 = h1 / top, h2 / top, h3 / top
			for i = 1, n do w[i] = w[i] / top end
		end
		if top > worst + 1e-9 then
			local wheels, h2, b = 0, 0, 0
			for i = 1, n do
				local e = a[i]
				local r = (e[1] * u1 + e[2] * u2 + e[3] * u3 - e[4] * w[i]) / max(q[i], 1e-9) -- how far this spring moves in it
				wheels, h2, b = wheels + w[i] * w[i], h2 + st[i][1] * dt * dt * r * r, b + st[i][2] * dt * r * r
			end
			worst, which, wh, wb = top, "wheel", h2, b
			local most = wheels
			for name, x in pairs({ heave = u1 * u1, roll = u2 * u2, pitch = u3 * u3 }) do if x > most then most, which = x, name end end
		end
	end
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

-- Wheels held clear of the ground the others stand on (raised sprockets and idlers) carry nothing. bottoms: height of
-- each wheel's lowest point. Returns the loads, unsupported and lifted (set of indices, nil when every wheel carries).
-- When the lower wheels alone could not carry the weight, the height differences are just an uneven build: all share.
function M.groundLoads(xs, ys, weight, bottoms, radii)
	local n, low = #xs, math.huge
	for i = 1, n do low = min(low, bottoms and bottoms[i] or 0) end
	local at, gx, gy, lifted = {}, {}, {}, {}
	for i = 1, n do
		if bottoms and bottoms[i] - low > max(4, 0.25 * radii[i]) then lifted[i] = true
		else at[#at + 1], gx[#gx + 1], gy[#gy + 1] = i, xs[i], ys[i] end
	end
	if #at < n and #at >= 3 and spread(gx) > 1 and spread(gy) > 1 then
		local some, un = M.distributeLoads(gx, gy, weight)
		if not un then
			local loads = {}
			for i = 1, n do loads[i] = 0 end
			for j, i in ipairs(at) do loads[i] = some[j] end
			return loads, false, lifted
		end
	end
	local loads, un = M.distributeLoads(xs, ys, weight)
	return loads, un, nil
end

-- p fields: xs, ys, bottoms and radii (optional, see groundLoads), wheelMasses (optional), sprungMass, gravity, frequency, dampingRatio, mode, bias, travelAngle,
-- rideOffset, overrideConstant (<= 0 = auto), overrideDamping (<= 0 = auto), overridePreload (< 0 = auto).
function M.plan(p)
	local n = #p.xs
	local g = p.gravity
	local weight = p.sprungMass * g
	local loads, unsupported, lifted = M.groundLoads(p.xs, p.ys, weight, p.bottoms, p.radii)
	local omega2 = (2 * pi * p.frequency) ^ 2
	local cosT = cos(rad(p.travelAngle or 0))
	local _, xReach = spread(p.xs)
	local out = { weight = weight, unsupported = unsupported, lifted = lifted, stations = {} }

	for i = 1, n do
		local load = loads[i]
		local up = lifted and lifted[i]
		local m = up and p.sprungMass / n or load / g -- a raised wheel is sprung like an average one, for when it does touch
		local k = (p.mode == M.MODE_STIFFNESS) and (p.sprungMass / n) * omega2 or m * omega2
		if xReach > 0 then k = k * max(0.05, 1 + (p.bias or 0) * p.xs[i] / xReach) end
		if (p.overrideConstant or 0) > 0 then k = p.overrideConstant end
		-- the stiffest a wheel can really be (GMod's per-spring cap x the springs allowed): ask for more and the springs
		-- are this soft anyway, so plan the preload and damping on what is delivered
		if p.kMax and k > p.kMax then k, out.limited = p.kMax, true end

		local c = 2 * (p.dampingRatio or 0.7) * sqrt(k * m)
		if (p.overrideDamping or 0) > 0 then c = p.overrideDamping end

		local preload = load * cosT / k + (p.rideOffset or 0) / cosT
		if up then preload = -(p.wheelMasses and p.wheelMasses[i] or 0) * g * cosT / k end -- the spring only holds the wheel up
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
