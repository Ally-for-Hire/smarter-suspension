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
local tries = tonumber(arg and arg[1]) or 900
local seen = {}
for name, H in pairs(Hs) do
	math.randomseed(3)
	local t0 = os.clock()
	local P, fig, plain = S.search(H, { lean = 4 }, tries)
	ok(P, name .. ": finds a layout (" .. tostring(fig) .. ")")
	if P then
		print(("%-6s %.1f s: hull turns %.1f deg/s, best ordinary springs %.1f; lean %.1f / %.1f; step %.2f; %d constraints"):format(name, os.clock() - t0, fig.rate,
			plain and plain.rate or -1, fig.leanSide, fig.leanFore, fig.step, fig.constraints))
		ok(plain and fig.rate < plain.rate, name .. ": steadier than ordinary springs on roads it did not practise on")
		ok(fig.step <= S.TICK_LIMIT and fig.constraints <= 50 and fig.leanSide <= 6 and fig.leanFore <= 6, name .. ": inside every limit")
		local v, sum, mx, my, safe = S.build(H, P), 0, 0, 0, true
		for _, w in ipairs(v.wheels) do
			sum, mx, my = sum + w.Q, mx + w.Q * w.x, my + w.Q * w.y
			local A, B = w.a[1], w.a[2]
			local up, push = R.margin(w)
			if math.sqrt((A[1] - B[1]) ^ 2 + (A[2] - B[2]) ^ 2 + (A[3] - B[3]) ^ 2) / 2 < 59.9 or up < 30 or push < 2.5 then safe = false end
		end
		ok(math.abs(sum / (H.mass * 600) - 1) < 1e-6 and math.abs(mx / sum) < 1e-6 and math.abs(my / sum) < 1e-6, name .. ": preloads balance the true centre of mass")
		ok(safe, name .. ": ropes spread wide, no wheel near snapping through")
		local flat = { lumps = {}, hills = {}, slow = { 1e9, 1e9 }, len = 2500 } R.setcourse(flat, 1, v)
		local tilt = 0 for _, q in ipairs((R.run(v, flat, 300, {}))) do tilt = math.max(tilt, math.abs(q[1]), math.abs(q[2])) end
		ok(tilt < 0.05, name .. ": level on flat ground")
		seen[#seen + 1] = P
	end
end
-- how different two layouts are: the mean change of every number, as a share of its range (axles matched front to rear)
local function apart(P, Q)
	local d, n = 0, 0
	for i = 1, 3 do local p, q = P[math.floor((i - 1) / 2 * (#P - 1) + 1.5)], Q[math.floor((i - 1) / 2 * (#Q - 1) + 1.5)]
		for _, k in ipairs(S.KEYS) do d, n = d + math.abs(p[k] - q[k]) / (S.HI[k] - S.LO[k]), n + 1 end end
	return d / n
end
for i = 1, 3 do local a, b = seen[i], seen[i % 3 + 1] ok(a and b and apart(a, b) > 0.05, ("no two vehicles get the same suspension (%.2f apart)"):format(a and b and apart(a, b) or 0)) end
-- the measured failures must stay refused
local w = { x = 0, y = 50, z = -10, r = 16, m = 7, a = { { 60, -30, -33 }, { -60, -30, -33 } }, e = { { a = { -13, 95, 50 }, k = 5176, c = 700, p = 10.9 } } }
R.prepare({ wheels = { w } })
ok((R.margin(w)) < 30, "a short slanted spring is seen as able to snap through")
local line = { mass = 500, Ip = 1e6, Ir = 1e6, axles = 1, wheels = { { x = 0, y = -40, z = -10, r = 16, m = 20, ax = 1 }, { x = 0, y = 40, z = -10, r = 16, m = 20, ax = 1 } } }
math.randomseed(1) local P2, why2 = S.search(line, { lean = 4 }, 20) ok(P2 == nil and why2, "two wheels in one line: refused with a reason")
print(("test_tailor: %d checks, %d failures"):format(checks, fails))
os.exit(fails == 0 and 0 or 1)
