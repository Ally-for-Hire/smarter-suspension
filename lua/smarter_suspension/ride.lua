-- Predicts how a vehicle rides over rough ground: a rigid hull on wheels with their own mass, each wheel swinging on the
-- circle its two ropes allow, its springs pushing between their real end points. Pure Lua, used by tailor.lua.
-- Checked against the engine on a dedicated server, on the bump lanes of gm_genesis (bumps 8 to 40 high, four vehicles,
-- ordinary and searched layouts, 778 drives): the two agree at a correlation of 0.95, it reads 1% low, and one drive is off by 15%.
local R = {}
local sqrt, max, min, abs, floor, sin, cos, rad, deg = math.sqrt, math.max, math.min, math.abs, math.floor, math.sin, math.cos, math.rad, math.deg
R.G, R.STEP, R.TICK = 600, 2, 0.015
-- height of a wheel of radius r rolling over ground heights g[0..n] (every STEP units)
-- pause (optional): called often, for a caller that spreads the work
function R.envelope(g, n, r, pause)
	local e, reach, drop = {}, floor(r / R.STEP), {}
	for k = 0, reach do drop[k] = sqrt(max(0, r * r - (k * R.STEP) ^ 2)) - r end
	local flat = true
	for i = 0, n do
		local u = g[i] or 0
		for k = -reach, reach do local h = g[i + k] if h and h > 0 then u = max(u, h + drop[k < 0 and -k or k]) end end
		e[i] = max(u, 0)
		if pause and i % 100 == 99 then pause() end
	end
	return e
end
function R.course(c, lane, r, pause)
	local n = floor(c.len / R.STEP) local out, raw = {}, {}
	for side = 1, 2 do -- 1 left, 2 right
		local g = {} for i = 0, n do g[i] = 0 end
		local parity = side == 2 and lane % 2 or (lane - 1) % 2
		for _, l in ipairs(c.lumps) do if l[1] == 2 or l[1] == parity then
			for i = floor((l[2] - 5.93) / R.STEP) + 1, floor((l[2] + 5.93) / R.STEP) do g[i] = max(g[i] or 0, l[3]) end end end
		for _, h in ipairs(c.hills) do local w = sqrt(190 * 190 - h[2] ^ 2)
			for i = floor((h[1] - w) / R.STEP), floor((h[1] + w) / R.STEP) do g[i] = max(g[i] or 0, h[2] * (1 - abs(i * R.STEP - h[1]) / w)) end end
		for _, b in ipairs(c.bumps or {}) do if b[1] == 2 or b[1] == side - 1 then -- { side (0 left, 1 right, 2 both), middle, half length, height at the shoulder, height }
			for i = floor((b[2] - b[3]) / R.STEP), floor((b[2] + b[3]) / R.STEP) do
				local u = abs(i * R.STEP - b[2]) / b[3]
				local h = u >= 1 and 0 or u > 0.75 and b[4] * (1 - u) * 4 or u > 0.25 and b[4] + (b[5] - b[4]) * (0.75 - u) * 2 or b[5]
				g[i] = max(g[i] or 0, h) end end end
		out[side], raw[side] = R.envelope(g, n, r, pause), g
	end
	return out, n, raw
end
-- v: mass, Ip, Ir, react, wheels = { { x, y, z (from the centre of mass: forward, right, up), r, m, a = { A1, A2 } rope ends,
-- e = { { a = end, k, c, p (natural length minus built length), stop } } } }: one spring a wheel. Each wheel swings on the circle its two
-- ropes allow. stop = { k, c, p (built length minus natural length) }: a second spring between the same ends that only pulls.
function R.prepare(v)
	for _, w in ipairs(v.wheels) do
		local A, B = w.a[1], w.a[2]
		local ux, uy, uz = B[1] - A[1], B[2] - A[2], B[3] - A[3] local l = sqrt(ux * ux + uy * uy + uz * uz) ux, uy, uz = ux / l, uy / l, uz / l
		local d = (w.x - A[1]) * ux + (w.y - A[2]) * uy + (w.z - A[3]) * uz
		local cx, cy, cz = A[1] + ux * d, A[2] + uy * d, A[3] + uz * d
		local rx, ry, rz = w.x - cx, w.y - cy, w.z - cz
		local sx, sy, sz = uy * rz - uz * ry, uz * rx - ux * rz, ux * ry - uy * rx
		if sz < 0 then sx, sy, sz = -sx, -sy, -sz end -- turning this way lifts the wheel
		w.g = { cx, cy, cz, rx, ry, rz, sx, sy, sz, sqrt(rx * rx + ry * ry + rz * rz) }
		w.A = sqrt(rz * rz + sz * sz)
		w.cD, w.sD = rz / w.A, sz / w.A
		w.flat = sz / w.g[10] -- 1: moves straight up
		for _, e in ipairs(w.e) do e.n = sqrt((e.a[1] - w.x) ^ 2 + (e.a[2] - w.y) ^ 2 + (e.a[3] - w.z) ^ 2) + e.p end
		local e = w.e[1]
		w.E = { x = e.a[1], y = e.a[2], z = e.a[3], n = e.n, k = e.k, c = e.c }
		if e.stop then w.E.ks, w.E.cs, w.E.ns = e.stop.k, e.stop.c, e.n - e.p - e.stop.p end
	end
end
function R.run(v, course, speed, opt)
	opt = opt or {}
	R.prepare(v)
	local W, G, sub = v.wheels, R.G, opt.sub or 2
	local dt, N = R.TICK / sub, #v.wheels
	local mt = v.mass for _, w in ipairs(W) do mt = mt + w.m end
	local Ip, Ir, m = v.Ip, v.Ir, v.mass
	local z, vz, th, wth, ph, wph, y, vy, lat, vlat = 0, 0, 0, 0, 0, 0, 300, speed, 0, 0
	local wy, wv, gyo, fso, spin = {}, {}, {}, {}, {}
	for i = 1, N do wy[i], wv[i], gyo[i], fso[i], spin[i] = 0, 0, 0, 0, speed end
	local tr, t, slow, mu, scrub = {}, 0, course.slow, opt.mu or 1, opt.scrub or 0.05
	local contact, cn, room, box, mark = 0, 0, 1e9, v.box, y
	local pause, count = opt.pause, 0 -- pause (optional): called often, for a caller that spreads the work
	local rest = 0 for i = 1, N do rest = max(rest, W[i].r - W[i].z) end -- centre of mass above flat ground
	local ax, ay, az, ath, aph = 0, 0, 0, 0, 0
	local ground = {} for i = 1, N do ground[i] = course.path[W[i].r][W[i].y > 0 and 2 or 1] end
	while y < course.len - 200 and t < (opt.time or course.len / speed * 1.5 + 6) do
		if opt.shove and t > 0.5 then ax, ay = opt.shove[1] * G, opt.shove[2] * G end -- a steady push on the hull, forward and right
		local want = (y > slow[1] and y < slow[2]) and 80 or speed
		local push = max(-0.6, min(0.6, (want - vy) * 3 / G - ax / G)) * mt * G / N
		for _ = 1, sub do
			local Fz, Mp, Mr, Fy, Flat, mz, my, mr = 0, 0, 0, 0, 0, m, Ip, Ir
			for i = 1, N do
				local w = W[i] local g = w.g
				local hz, hv = z + w.x * th + w.y * ph, vz + w.x * wth + w.y * wph
				-- where on its circle the wheel is
				local rise = max(-0.995, min(0.995, (wy[i] - hz + w.z - g[3]) / w.A))
				local flat = sqrt(1 - rise * rise)
				local ca, sa = w.cD * rise + w.sD * flat, w.sD * rise - w.cD * flat -- its turn from the built place, by cosine and sine
				if ca < 0.0707 then ca, sa = 0.0707, sa < 0 and -0.9975 or 0.9975 end -- 86 degrees at most
				local px, py, pz = g[1] + g[4] * ca + g[7] * sa, g[2] + g[5] * ca + g[8] * sa, g[3] + g[6] * ca + g[9] * sa
				local tx, ty, tz = (g[7] * ca - g[4] * sa) / g[10], (g[8] * ca - g[5] * sa) / g[10], max(0.1, (g[9] * ca - g[6] * sa) / g[10])
				local sp = (wv[i] - hv) / tz
				local E = w.E
				local dx, dy, dz = E.x - px, E.y - py, E.z - pz local l = sqrt(dx * dx + dy * dy + dz * dz)
				local along = (dx * tx + dy * ty + dz * tz) / l
				local S = (E.k * (E.n - l) + E.c * along * sp) * along
				if E.ks and l > E.ns then S = S - (E.ks * (l - E.ns) - E.cs * along * sp) * along end
				local ah = az + w.x * ath + w.y * aph -- the hull's own acceleration here, a moment ago
				local q = (y + px + vy * dt) / R.STEP local ia = floor(q) -- the ground it meets at the end of this step
				local e0, e1 = ground[i][ia] or 0, ground[i][ia + 1] or 0 local e = e0 + (e1 - e0) * (q - ia)
				local slope = (e1 - e0) / R.STEP
				-- the wheel can only move along its path: push along it, then the speed up that gives
				local free = sp + ((gyo[i] * tx + fso[i] * ty - S) / w.m - G * tz - tz * ah) * dt
				local hn = hv + ah * dt
				-- a path that leans back carries the wheel away from a rise as it climbs: facing is how squarely it meets it
				local facing = max(0.25, tz - slope * tx)
				local meet, Nf = ((e - wy[i]) / dt - hn) / facing, 0
				if free < meet then
					Nf = min((meet - free) / dt * w.m / facing, 30 * (m / N + w.m) * G)
					free, contact = meet, contact + 1
				end
				local nv = hn + tz * free
				local ny = wy[i] + nv * dt
				cn = cn + 1
				-- grip runs along the slope, so on a steep face it also pulls the wheel up: more push, and more grip from it
				-- a wheel in the air spins up and spends that spin as grip when it lands (its rim moves like 0.4 of its mass)
				local rim, tract = 0.4 * w.m, 0
				if Nf > 0 then
					local ask = push + rim * (spin[i] - vy) / dt
					local steep = 1 + slope * slope
					local hold = mu * Nf * steep
					tract = max(-hold / max(0.2, 1 - mu * slope), min(hold / max(0.2, 1 + mu * slope), ask * sqrt(steep)))
				end
				spin[i] = max(-600, min(1500, spin[i] + (push - tract) * dt / rim))
				local gy = tract - Nf * slope
				local vs = vlat - wph * (pz - w.r) + ty * sp -- right is positive, as for y and ty
				local fs = Nf > 0 and max(-mu * Nf, min(mu * Nf, -vs * Nf * scrub)) or 0
				wy[i], wv[i], gyo[i], fso[i] = ny, nv, tract, fs
				-- what reaches the hull: the ground's push less what it takes to move the wheel along its path
				local along2 = gy * tx + fs * ty + Nf * tz - S - w.m * G * tz
				local carried = w.m * (1 - tz * tz) -- the part of the wheel a slanted path makes the hull carry
				mz, my, mr = mz + carried, my + carried * w.x ^ 2, mr + carried * w.y ^ 2
				local hx, hs = gy - along2 * tx, fs - along2 * ty
				local F = (S - hx * tx - hs * ty) / tz
				Fz, Fy, Flat = Fz + F, Fy + gy, Flat + fs
				Mp = Mp + px * F - pz * hx + (v.react ~= 0 and w.r * tract or 0) - pz * F * th
				Mr = Mr + py * F - pz * hs + w.r * fs - pz * F * ph
			end
			az, ath, aph = (Fz - m * G) / mz, Mp / my, Mr / mr
			vz, wth, wph = vz + az * dt, wth + ath * dt, wph + aph * dt
			vy, vlat = vy + (Fy / mt + ax) * dt, vlat + (Flat / mt + ay - (opt.shove and 0 or lat * 0.5)) * dt
			z, th, ph, y, lat = z + vz * dt, th + wth * dt, ph + wph * dt, y + vy * dt, lat + vlat * dt
		end
		t = t + R.TICK
		count = count + 1
		if pause and count % 40 == 0 then pause() end
		if count % 200 == 0 and speed > 0 then -- three seconds without getting anywhere: it hangs
			if y - mark < 20 then break end
			mark = y
		end
		if box and course.raw then for e = 1, 5 do local bx = box[1] + (box[2] - box[1]) * (e - 1) / 4
			for sd = 1, 2 do local g = course.raw[sd] local top, at = 0, floor((y + bx) / R.STEP) for q = at - 3, at + 3 do if (g[q] or 0) > top then top = g[q] end end
				room = min(room, rest + z + box[3] + bx * th + (sd == 2 and box[4] or -box[4]) * ph - top) end end end
		if abs(th) > 0.78 or abs(ph) > 0.78 or z ~= z or abs(z) > 200 then return tr, true, contact / cn, room end
		if y > 500 or opt.shove then tr[#tr + 1] = { deg(th), deg(ph), z, y, vy } end
	end
	return tr, false, contact / max(cn, 1), room
end
-- how far a steady push of g tips the hull: worst sideways, worst fore-aft (degrees); the largest swing on the way there
function R.lean(v, g, opt)
	local keep = v.react if opt and opt.react then v.react = opt.react end
	local c, out = { lumps = {}, hills = {}, slow = { 1e9, 1e9 }, len = 4000 }, { 0, 0 } R.setcourse(c, 1, v, opt and opt.pause)
	for i, d in ipairs { { 0, g }, { 0, -g }, { g, 0 }, { -g, 0 } } do
		local tr, dead = R.run(v, c, 0, { sub = opt and opt.sub or 2, scrub = opt and opt.scrub or 0.05, time = 2.5, shove = d, pause = opt and opt.pause }) local k = i <= 2 and 1 or 2
		if dead then out[k] = 99 end
		for _, q in ipairs(tr) do out[k] = max(out[k], abs(q[i <= 2 and 2 or 1])) end
	end
	v.react = keep
	return out[1], out[2]
end
function R.setcourse(c, lane, v, pause) -- the ground under each wheel size, worked out once per lane
	c.known = c.known or {}
	local known = c.known[lane] or {} c.known[lane], c.path = known, known
	for _, w in ipairs(v.wheels) do if not known[w.r] then known[w.r], known.n, known.raw = R.course(c, lane, w.r, pause) end end
	c.raw = known.raw
	return c
end
function R.score(tr, sect, tick)
	local out = {}
	for s, q in ipairs(sect) do
		local n, sp, sr, s2p, s2r, d2, cnt = 0, 0, 0, 0, 0, 0, 0
		local lp, lr
		for i = 1, #tr do local a = tr[i] if a[4] >= q[2] and a[4] <= q[3] then
			n, sp, sr, s2p, s2r = n + 1, sp + a[1], sr + a[2], s2p + a[1] * a[1], s2r + a[2] * a[2]
			if lp then d2, cnt = d2 + (a[1] - lp) ^ 2 + (a[2] - lr) ^ 2, cnt + 1 end
			lp, lr = a[1], a[2] end end
		if n > 0 then out[s] = { sqrt(max(0, s2p / n - (sp / n) ^ 2 + s2r / n - (sr / n) ^ 2)), sqrt(d2 / max(cnt, 1)) / tick } end
	end
	return out
end
-- how far a wheel can rise before its spring's push stops growing, and that peak push against the weight it carries
function R.margin(w)
	local g, e = w.g, w.e[1]
	local function at(a) local ca, sa = cos(a), sin(a)
		local px, py, pz = g[1] + g[4] * ca + g[7] * sa, g[2] + g[5] * ca + g[8] * sa, g[3] + g[6] * ca + g[9] * sa
		local tx, ty, tz = (g[7] * ca - g[4] * sa) / g[10], (g[8] * ca - g[5] * sa) / g[10], (g[9] * ca - g[6] * sa) / g[10]
		local dx, dy, dz = e.a[1] - px, e.a[2] - py, e.a[3] - pz local l = sqrt(dx * dx + dy * dy + dz * dz)
		return pz - w.z, tz > 0.05 and e.k * (e.n - l) * (dx * tx + dy * ty + dz * tz) / l / tz or nil end
	local _, F0 = at(0) local up, last, peak = 0, F0, F0
	for i = 1, 400 do local z, F = at(i * 0.004) if not F or F < last then break end up, last, peak = z, F, F end
	return up, peak / F0
end
return R
