-- An optimized suspension as text, so it can ride on the baseplate through a dupe. Only the layouts are kept (11 numbers an axle,
-- relative to each wheel) with what they were worked out for. Springs, rope ends and wheel weights are never kept: they are worked
-- out again from the vehicle that is there. Dupe files are player-written, so unpack trusts nothing: every count and number is checked.
local M = {}
M.VERSION, M.MOST, M.WHEELS, M.BYTES = 2, 60, 40, 32768
M.FIGURES = { "move", "rate", "back", "lean", "leanSide", "leanFore", "step" }
M.PLAIN = { "rate", "back", "lean", "move" } -- of ordinary springs, at five Firmness settings

local function num(x) return (("%.4g"):format(x):gsub("e%+?(%-?)0*", "e%1")) end
local function line(t) local o = {} for i, x in ipairs(t) do o[i] = num(x) end return table.concat(o, " ") end
local function vec(v) return v.x, v.y, v.z end
-- Figures as the record keeps them. The original goes by these too: of two layouts that ride alike, a dupe then takes the same one.
function M.round(m) for _, k in ipairs(M.FIGURES) do m[k] = m[k] and tonumber(num(m[k])) end end

-- rec: free (0 the wheels keep their weight, 1 the tool's own, 2 the player allowed it), settings (numbers, in the caller's order), frame
-- { fwd, up, right }, mass, comL, plain (five sets of figures), axles, stations { centerL, radius, wheelMass }, choices { P, figures }
function M.pack(rec, KEYS)
	local fwd, up, right = rec.frame[1], rec.frame[2], rec.frame[3]
	local out = { line({ M.VERSION, rec.free, #rec.stations, rec.axles, #rec.choices, #rec.settings, rec.mass }), line(rec.settings) }
	local f = { rec.comL.x, rec.comL.y, rec.comL.z, fwd.x, fwd.y, fwd.z, up.x, up.y, up.z, right.x, right.y, right.z }
	out[3] = line(f)
	local plain = {}
	for i = 1, 5 do for _, k in ipairs(M.PLAIN) do plain[#plain + 1] = rec.plain[i][k] end end
	out[4] = line(plain)
	for _, s in ipairs(rec.stations) do out[#out + 1] = line({ s.centerL.x, s.centerL.y, s.centerL.z, s.radius, s.wheelMass }) end
	for _, c in ipairs(rec.choices) do
		local t = { c.P.mw or 0 }
		for _, k in ipairs(M.FIGURES) do t[#t + 1] = c[k] or 0 end
		for _, p in ipairs(c.P) do for _, k in ipairs(KEYS) do t[#t + 1] = p[k] or 0 end end
		out[#out + 1] = line(t)
	end
	return table.concat(out, ";")
end

-- Returns the same record, or nil and why. LO, HI: the least and most a layout may hold, per key.
function M.unpack(text, KEYS, LO, HI, vector)
	if type(text) ~= "string" or #text > M.BYTES then return nil, "not a record" end
	local rows = {}
	for part in (text .. ";"):gmatch("([^;]*);") do
		if #rows > M.MOST + M.WHEELS + 4 then return nil, "too long" end
		local r = {}
		for w in part:gmatch("%S+") do
			local x = tonumber(w)
			if not x or x ~= x or x > 1e7 or x < -1e7 or #r > 400 then return nil, "not a number" end
			r[#r + 1] = x
		end
		rows[#rows + 1] = r
	end
	local h = rows[1]
	if not h or #h ~= 7 or h[1] ~= M.VERSION then return nil, "another version" end
	local free, wheels, axles, layouts, settings = h[2], h[3], h[4], h[5], h[6]
	local function whole(x, lo, hi) return x == math.floor(x) and x >= lo and x <= hi end
	if not (whole(free, 0, 2) and whole(wheels, 2, M.WHEELS) and whole(axles, 1, wheels) and whole(layouts, 1, M.MOST) and whole(settings, 1, 60)) then return nil, "wrong counts" end
	if #rows ~= 4 + wheels + layouts or #rows[2] ~= settings or #rows[3] ~= 12 or #rows[4] ~= 5 * #M.PLAIN or h[7] <= 0 then return nil, "wrong size" end
	local f = rows[3]
	local rec = { free = free, settings = rows[2], mass = h[7], plain = {}, axles = axles, stations = {}, choices = {},
		comL = vector(f[1], f[2], f[3]), frame = { vector(f[4], f[5], f[6]), vector(f[7], f[8], f[9]), vector(f[10], f[11], f[12]) } }
	for i = 1, 5 do
		rec.plain[i] = {}
		for j, k in ipairs(M.PLAIN) do rec.plain[i][k] = math.max(0.1, math.min(1e4, rows[4][(i - 1) * #M.PLAIN + j])) end
	end
	for i, a in ipairs(rec.frame) do -- three directions at right angles
		local b = rec.frame[i % 3 + 1]
		if math.abs(a:Dot(a) - 1) > 0.01 or math.abs(a:Dot(b)) > 0.01 then return nil, "not a frame" end
	end
	for i = 1, wheels do
		local r = rows[4 + i]
		if #r ~= 5 or r[4] <= 0 or r[5] <= 0 then return nil, "not a wheel" end
		rec.stations[i] = { centerL = vector(r[1], r[2], r[3]), radius = r[4], wheelMass = r[5] }
	end
	for i = 1, layouts do
		local r = rows[4 + wheels + i]
		if #r ~= 1 + #M.FIGURES + axles * #KEYS or r[1] < 0 then return nil, "not a layout" end
		local c = { P = { mw = r[1] > 0 and r[1] or nil } }
		for j, k in ipairs(M.FIGURES) do c[k] = math.max(0.01, math.min(1e4, r[1 + j])) end
		for ax = 1, axles do
			local p = {}
			for j, k in ipairs(KEYS) do p[k] = math.max(LO[k], math.min(HI[k], r[1 + #M.FIGURES + (ax - 1) * #KEYS + j])) end
			c.P[ax] = p
		end
		rec.choices[i] = c
	end
	return rec
end

return M
