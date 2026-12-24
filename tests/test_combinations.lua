local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end

-- a small Vector
local V = {}
V.__index = V
function Vector(x, y, z)
	if type(x) == "table" then return setmetatable({ x = x.x, y = x.y, z = x.z }, V) end
	return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, V)
end
V.__add = function(a, b) return Vector(a.x + b.x, a.y + b.y, a.z + b.z) end
V.__sub = function(a, b) return Vector(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__unm = function(a) return Vector(-a.x, -a.y, -a.z) end
V.__mul = function(a, b)
	if type(a) == "number" then a, b = b, a end
	return Vector(a.x * b, a.y * b, a.z * b)
end
V.__div = function(a, b) return Vector(a.x / b, a.y / b, a.z / b) end
V.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
function V:Dot(b) return self.x * b.x + self.y * b.y + self.z * b.z end
function V:Cross(b) return Vector(self.y * b.z - self.z * b.y, self.z * b.x - self.x * b.z, self.x * b.y - self.y * b.x) end
function V:Length() return math.sqrt(self:Dot(self)) end
function V:GetNormalized() local l = self:Length() return l > 0 and self / l or Vector() end
Angle = function() return {} end
isvector = function(v) return getmetatable(v) == V end

-- anything else GMod provides at load time is a harmless no-op
local noop = setmetatable({}, { __call = function(self) return self end, __index = function(self) return self end })
setmetatable(_G, { __index = function() return noop end })
SERVER, CLIENT = true, false
IsValid = function(x) return x ~= nil and x ~= false and x ~= noop and not (type(x) == "table" and rawget(x, "removed")) end
include = function(p) return dofile("lua/" .. p) end
physenv = { GetGravity = function() return Vector(0, 0, -600) end }
local tickN = 1
engine = { TickInterval = function() return 1 / 66 end, TickCount = function() return tickN end }
SmarterSuspension = nil

local function phys(mass, centre)
	return {
		GetMass = function() return mass end, GetMassCenter = function() return Vector(0, 0, 0) end,
		LocalToWorld = function(_, v) return v + centre end,
		-- a 180 x 90 x 6 unit plate (4.57 x 2.29 x 0.15 m), in kg m^2 like PhysObj:GetInertia
		GetInertia = function()
			local a, b, c = 4.57, 2.29, 0.15
			return Vector(mass * (b * b + c * c) / 12, mass * (a * a + c * c) / 12, mass * (a * a + b * b) / 12)
		end,
		IsMotionEnabled = function() return true end, EnableMotion = function() end,
	}
end
local function ent(mass, pos, half)
	local e = { pos = pos, Constraints = {} }
	local po = phys(mass, pos)
	e.GetPhysicsObject = function() return po end
	e.GetPhysicsObjectNum = function() return po end
	e.GetPhysicsObjectCount = function() return 1 end
	e.GetParent = function() return nil end
	e.GetChildren = function() return {} end
	e.GetPos = function() return Vector(0, 0, 0) end
	e.WorldToLocal = function(_, v) return Vector(v) end
	e.LocalToWorld = function(_, v) return Vector(v) end
	e.OBBMins = function() return Vector(-half, -half, -half) end
	e.OBBMaxs = function() return Vector(half, half, half) end
	e.IsWorld = function() return false end
	e.IsPlayer = function() return false end
	return e
end

dofile("lua/smarter_suspension/sv_core.lua")
local SS = SmarterSuspension
local Mo = dofile("lua/smarter_suspension/motion.lua")


-- Sweeps SS.Plan over vehicles x menus x dropdown states x extreme values and checks the player is never left with a
-- crash, a NaN, an absurd number, or a warning that names a control the open menu does not have (run: luajit
-- tests/test_combinations.lua from the repo root).
local Knobs = {}
for _, k in ipairs(SS.Knobs) do Knobs[#Knobs + 1] = k[1] end

local function vehicle(hullKg, wheelKg, n, span)
	local base = ent(hullKg, Vector(0, 0, 0), 20)
	local ws = {}
	for i = 1, n do
		local side = (i % 2 == 1) and -1 or 1
		local row = math.floor((i - 1) / 2)
		ws[i] = ent(wheelKg, Vector(-span / 2 + row * span / math.max(1, math.ceil(n / 2) - 1), side * 53, -11), 21)
	end
	return base, ws
end
local VEHICLES = {
	{ "testbed", 1060, 100, 6, 150 }, { "light car", 80, 10, 4, 60 }, { "heavy tank", 40000, 600, 10, 400 },
	{ "tiny hull heavy wheels", 30, 400, 4, 80 }, { "two wheels", 500, 50, 2, 100 }, { "odd wheels", 700, 60, 5, 120 },
}
local SLIDERS = {
	firmness = { 0, 50, 100 }, ride_offset = { -20, 0, 20 }, travel_angle = { 0, 45 }, wheel_ratio = { 0, 0.1, 1, 2, 5, 10 },
	frequency = { 0.5, 6 }, damping_ratio = { 0.1, 1.5 }, rdamping = { 0, 1 }, bias = { -0.5, 0.5 },
	arm_length = { 100, 3000 }, spring_length = { 20, 400 }, up_limit = { 0, 100 }, droop_limit = { 0, 100 },
	override_constant = { 0, 200000 }, override_damping = { 0, 30000 }, override_preload = { -1, 50 }, radius = { 0, 200 },
}
-- controls that exist only in the advanced menu: a warning in the simple menu must not tell the player to use them
local ADVANCED_ONLY = { "Damping ratio", "damping ratio", "Spring constant", "Spring length", "Bounce frequency", "Relative damping",
	"Preload", "Arm length", "Damper", "dropdown", "Front stiffness" }

local function finite(x) return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge end
local seed = 12345
local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648 return seed % n + 1 end

-- fixed order: pairs() order differs per run, which would change what the random mixes try
local names = {}
for name in pairs(SLIDERS) do names[#names + 1] = name end
table.sort(names)

local runs, built = 0, 0
local function check(vname, cfg)
	runs = runs + 1
	local label = vname .. " " .. (cfg.advanced == 1 and "adv[" .. cfg.manual .. "]" or "simple")
	local b, ws
	for _, v in ipairs(VEHICLES) do if v[1] == vname then b, ws = vehicle(v[2], v[3], v[4], v[5]) end end
	local okc, plan, err = pcall(SS.Plan, b, ws, cfg)
	if not okc then ok(false, label .. ": Plan raised " .. tostring(plan)) return end
	if not plan then ok(type(err) == "string" and #err > 10, label .. ": refusal gives a reason: " .. tostring(err)) return end
	built = built + 1
	ok(finite(plan.frequency) and plan.frequency > 0, label .. ": frequency sane " .. tostring(plan.frequency))
	ok(finite(plan.springLength) and plan.springLength > 0, label .. ": spring length sane")
	local seen, said = {}, {}
	for _, w in ipairs(plan.warnings) do said[#said + 1] = w end
	for _, w in ipairs(plan.notes) do said[#said + 1] = w end
	for _, w in ipairs(said) do
		ok(type(w) == "string" and #w > 15 and not seen[w], label .. ": warning is a unique sentence: " .. tostring(w))
		seen[w] = true
		if cfg.advanced == 0 then
			for _, bad in ipairs(ADVANCED_ONLY) do
				ok(not w:find(bad, 1, true), label .. ": simple-menu warning names an advanced-only control (" .. bad .. "): " .. w)
			end
		end
	end
	-- the damper warning's advice must help: following "Set the Wheel mass slider" raises the damping share
	for _, w in ipairs(plan.notes) do
		local share = w:match("can only take (%d+)%% of the damping")
		if share and w:find("Set the Wheel mass slider", 1, true) then
			local c2 = {}
			for k, v in pairs(cfg) do c2[k] = v end
			c2.wheel_ratio = 2
			local p2 = SS.Plan(b, ws, c2)
			local after = 100
			for _, w2 in ipairs(p2 and p2.notes or {}) do after = tonumber(w2:match("can only take (%d+)%% of the damping")) or after end
			ok(after > tonumber(share), ("%s: setting the slider to 2 helps (%s%% -> %s%%)"):format(label, share, after))
		end
	end
	for i, st in ipairs(plan.stations) do
		for _, k in ipairs({ "constant", "damping", "preload", "wheelMass", "frequency", "zeta" }) do
			ok(finite(st[k]), ("%s: wheel %d %s is finite (%s)"):format(label, i, k, tostring(st[k])))
		end
		ok(st.constant > 0 and st.damping >= 0 and st.wheelMass >= 1, ("%s: wheel %d positive values"):format(label, i))
		ok(st.preload <= plan.springLength + 1e-6 or cfg.override_preload ~= nil, label .. ": preload fits spring")
		ok(plan.wheelRatio == 0 or math.abs(st.wheelMass - plan.mass / #plan.stations / plan.wheelRatio) < 1e-3
			or st.wheelMass == 1 or st.wheelMass == 50000, label .. ": wheel mass follows the slider")
	end
end

-- every vehicle x both menus x each slider at each extreme (others at their defaults)
for _, v in ipairs(VEHICLES) do
	for adv = 0, 1 do
		check(v[1], { advanced = adv, manual = adv == 1 and table.concat(Knobs, " ") or "" })
		for _, name in ipairs(names) do
			local vals = SLIDERS[name]
			for _, val in ipairs(vals) do
				for _, manual in ipairs(adv == 1 and { "", table.concat(Knobs, " "), name } or { "" }) do
					check(v[1], { advanced = adv, manual = manual, [name] = val })
				end
			end
		end
	end
end
-- random mixes of everything at once
for _ = 1, 400 do
	local cfg = { advanced = rnd(2) - 1, manual = "" }
	local open = {}
	for _, k in ipairs(Knobs) do if rnd(2) == 1 then open[#open + 1] = k end end
	cfg.manual = table.concat(open, " ")
	for _, name in ipairs(names) do cfg[name] = SLIDERS[name][rnd(#SLIDERS[name])] end
	cfg.axles, cfg.equal_stiffness, cfg.nocollide, cfg.cap_com = rnd(3) - 1, rnd(2) - 1, rnd(2) - 1, rnd(2) - 1
	check(VEHICLES[rnd(#VEHICLES)][1], cfg)
end

print(("%d plans (%d built), %d checks, %d failures"):format(runs, built, checks, fails))
if fails > 0 then os.exit(1) end
