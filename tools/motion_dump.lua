-- Prints the tool's motion preview data as JSON, so tools/make_art.py draws the README animations from the exact
-- model the in-game menu uses. Run from the repo root:
--   luajit tools/motion_dump.lua 1.5:0.7 1.0:0.4 weird ...
-- "f:z" is the example tank at that bounce frequency and damping ratio; "weird" is a top-heavy build on big wheels
-- set close together (it tips over in a hard turn).
local Mo = dofile("lua/smarter_suspension/motion.lua")
local Ma = dofile("lua/smarter_suspension/math.lua")

local function enc(v)
	local t = type(v)
	if t == "number" then
		if v ~= v or v == math.huge or v == -math.huge then return "0" end
		return string.format("%.5g", v)
	elseif t == "boolean" then return tostring(v)
	elseif t == "string" then return string.format("%q", v)
	elseif t == "table" then
		if #v > 0 or next(v) == nil then
			local out = {}
			for i = 1, #v do out[i] = enc(v[i]) end
			return "[" .. table.concat(out, ",") .. "]"
		end
		local out = {}
		for k, x in pairs(v) do
			if type(x) ~= "function" then out[#out + 1] = string.format("%q", tostring(k)) .. ":" .. enc(x) end
		end
		return "{" .. table.concat(out, ",") .. "}"
	end
	return "null"
end

local function weird()
	local xs, ys = { 58, -58, 58, -58 }, { -26, -26, 26, 26 }
	local p = Ma.plan({ xs = xs, ys = ys, sprungMass = 900, gravity = Mo.G, frequency = 1.5, dampingRatio = 0.7, mode = 1,
		bias = 0, travelAngle = 0, rideOffset = 0, overrideConstant = 0, overrideDamping = 0, overridePreload = -1 })
	local veh = { mass = 900, h = 18, radius = 36, wheelMass = 240, stations = {},
		hull = { x0 = -74, x1 = 74, y0 = -22, y1 = 22, z0 = -8, z1 = 26 } }
	for i = 1, 4 do
		local s = p.stations[i]
		veh.stations[i] = { x = xs[i], y = ys[i], z = -18, r = 36, k = s.constant, c = s.damping, m = s.mass }
	end
	return veh, 1.5, 0.7
end

local cases = {}
for _, a in ipairs(arg) do
	local veh, f, z
	if a == "weird" then
		veh, f, z = weird()
	else
		f, z = a:match("^([%d%.]+):([%d%.]+)$")
		assert(f, "bad case " .. a)
		f, z = tonumber(f), tonumber(z)
		veh = Mo.example(Ma.plan, { frequency = f, damping_ratio = z, mode = 1, bias = 0, override_constant = 0, override_damping = 0 })
	end
	local mt = Mo.metrics(veh, { bump = 12 })
	local _, _, x0, x1, y0, y1 = Mo.inertia(veh)
	local c = { frequency = f, zeta = z, metrics = mt, words = Mo.words(mt),
		geom = { x0 = x0, x1 = x1, y0 = y0, y1 = y1, r = veh.radius, hull = veh.hull, stations = {} }, scenes = {} }
	for i, s in ipairs(veh.stations) do c.geom.stations[i] = { x = s.x, y = s.y, z = s.z, r = s.r } end
	for _, kind in ipairs({ "bump", "turn", "brake" }) do
		local F = Mo.scene(veh, kind, { bump = 12 })
		local frames = {}
		for i, fr in ipairs(F) do
			frames[i] = { t = fr.t, z = fr.z, th = fr.th, ph = fr.ph, a = fr.a, tip = fr.tip, u = fr.u, comp = fr.comp }
		end
		c.scenes[kind] = { dur = F.dur, speed = F.speed, lead = F.lead, bump = F.bump, bumpLen = F.bumpLen, frames = frames }
	end
	cases[#cases + 1] = c
end
io.write(enc(cases))
