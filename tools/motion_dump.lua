-- Prints the tool's motion preview data as JSON, so tools/make_art.py draws the README animations from the exact
-- model the in-game menu uses. Run from the repo root:
--   luajit tools/motion_dump.lua 1.5:0.7 1.0:0.4 ...      (bounce frequency : damping ratio per case)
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

local cases = {}
for _, a in ipairs(arg) do
	local f, z = a:match("^([%d%.]+):([%d%.]+)$")
	assert(f, "bad case " .. a)
	local veh = Mo.example(Ma.plan, { frequency = tonumber(f), damping_ratio = tonumber(z), mode = 1, bias = 0,
		override_constant = 0, override_damping = 0 })
	local mt = Mo.metrics(veh, { bump = 12 })
	local _, _, x0, x1, y0, y1 = Mo.inertia(veh)
	local c = { frequency = tonumber(f), zeta = tonumber(z), metrics = mt, words = Mo.words(mt),
		geom = { x0 = x0, x1 = x1, y0 = y0, y1 = y1, r = veh.radius, stations = {} }, scenes = {} }
	for i, s in ipairs(veh.stations) do c.geom.stations[i] = { x = s.x, y = s.y } end
	for _, kind in ipairs({ "bump", "turn", "brake" }) do
		local F = Mo.scene(veh, kind, { bump = 12 })
		local frames = {}
		for i, fr in ipairs(F) do frames[i] = { t = fr.t, z = fr.z, th = fr.th, ph = fr.ph, a = fr.a, u = fr.u, comp = fr.comp } end
		c.scenes[kind] = { dur = F.dur, speed = F.speed, lead = F.lead, bump = F.bump, bumpLen = F.bumpLen, frames = frames }
	end
	cases[#cases + 1] = c
end
io.write(enc(cases))
