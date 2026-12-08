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

-- keep the dupe "mass" modifier the file registers, to feed it hostile dupe data below
local modifiers = {}
duplicator = { RegisterEntityModifier = function(n, f) modifiers[n] = f end, StoreEntityModifier = function() end }

dofile("lua/smarter_suspension/sv_core.lua")
local SS = SmarterSuspension
local Mo = dofile("lua/smarter_suspension/motion.lua")



-- Hostile settings: a player can type any value into the tool's console variables (smarter_suspension_ride_offset 1e30,
-- nan, inf). Whatever arrives, SS.Plan must not raise, and a plan it returns must hold only finite, buildable numbers
-- (run: luajit tests/test_hostile.lua from the repo root).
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
local VEHICLES = { { "testbed", 1060, 100, 6, 150 }, { "light car", 80, 10, 4, 60 }, { "heavy tank", 40000, 600, 10, 400 } }
local NAMES = { "firmness", "ride_offset", "travel_angle", "wheel_ratio", "frequency", "damping_ratio", "rdamping", "bias",
	"arm_length", "spring_length", "up_limit", "droop_limit", "override_constant", "override_damping", "override_preload",
	"radius", "axles", "advanced", "nocollide", "cap_com", "equal_stiffness", "auto_angle", "flip_front", "swap_axes" }
local BAD = { { "nan", 0 / 0 }, { "+inf", math.huge }, { "-inf", -math.huge }, { "1e30", 1e30 }, { "-1e30", -1e30 },
	{ "-1", -1 }, { "1e-300", 1e-300 } }
local LIMIT = { constant = 5e7, length = 1e5 } -- far above anything a slider can ask for, far below what breaks physics
local function finite(x) return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge end
local allKnobs = {}
for _, k in ipairs(SS.Knobs) do allKnobs[#allKnobs + 1] = k[1] end

local total, raised, nonfinite, absurd, shown = 0, 0, 0, 0, 0
local function report(kind, msg)
	shown = shown + 1
	if shown <= 12 then print(kind .. " " .. msg) end
end
for _, v in ipairs(VEHICLES) do
	for _, name in ipairs(NAMES) do
		for _, bad in ipairs(BAD) do
			for adv = 0, 1 do
				total = total + 1
				local b, ws = vehicle(v[2], v[3], v[4], v[5])
				local cfg = { advanced = adv, manual = adv == 1 and table.concat(allKnobs, " ") or "" }
				cfg[name] = bad[2]
				local key = ("%s %s=%s %s"):format(v[1], name, bad[1], adv == 1 and "advanced" or "simple")
				local okc, plan = pcall(SS.Plan, b, ws, cfg)
				if not okc then
					raised = raised + 1
					report("RAISED", key .. ": " .. tostring(plan):sub(1, 120))
				elseif plan then
					local badField, big
					for _, k in ipairs({ "frequency", "springLength", "armLength", "mass" }) do
						if plan[k] ~= nil and not finite(plan[k]) then badField = k end
					end
					for _, k in ipairs({ "springLength", "armLength" }) do
						if finite(plan[k]) and math.abs(plan[k]) > LIMIT.length then big = k .. "=" .. plan[k] end
					end
					for _, st in ipairs(plan.stations) do
						for _, k in ipairs({ "constant", "damping", "preload", "wheelMass", "frequency", "zeta" }) do
							if not finite(st[k]) then badField = "station." .. k end
						end
						if finite(st.constant) and (st.constant <= 0 or st.constant > LIMIT.constant) then big = "constant=" .. st.constant end
						if finite(st.preload) and math.abs(st.preload) > LIMIT.length then big = "preload=" .. st.preload end
					end
					if badField then nonfinite = nonfinite + 1 report("NONFINITE", key .. " -> " .. badField) end
					if big then absurd = absurd + 1 report("ABSURD", key .. " -> " .. big) end
				end
			end
		end
	end
end
-- positive control: ordinary settings still plan, with finite values (a fix that refuses everything must fail here)
local sane = 0
for _, v in ipairs(VEHICLES) do
	for adv = 0, 1 do
		local b, ws = vehicle(v[2], v[3], v[4], v[5])
		local plan = SS.Plan(b, ws, { advanced = adv, manual = "" })
		if plan and finite(plan.frequency) and #plan.stations == v[4] then sane = sane + 1 end
	end
end
-- the "mass" dupe modifier takes a number from a player-written file: a non-finite one is ignored, a normal one applies
local function dupeMass(m)
	local set
	modifiers.mass(nil, { GetPhysicsObject = function() return { SetMass = function(_, v) set = v end } end }, { Mass = m })
	return set
end
local massBad = 0
for _, m in ipairs({ 0 / 0, math.huge, -math.huge, "nan", "inf" }) do
	local set = dupeMass(m)
	if set ~= nil then massBad = massBad + 1 print("FAIL dupe mass " .. tostring(m) .. " reached SetMass as " .. tostring(set)) end
end
if dupeMass(25) ~= 25 then massBad = massBad + 1 print("FAIL dupe mass 25 was not applied") end

-- the softest spring the slider allows on the heaviest vehicle: legal input, and the preload still has to stay buildable
do
	local b, ws = vehicle(40000, 600, 10, 400)
	local plan = SS.Plan(b, ws, { advanced = 1, manual = table.concat(allKnobs, " "), override_constant = 1 })
	for _, st in ipairs(plan.stations) do
		if st.preload > LIMIT.length or plan.springLength > LIMIT.length then
			massBad = massBad + 1
			print(("FAIL spring constant 1 on a heavy tank: preload %.0f, spring length %.0f"):format(st.preload, plan.springLength))
			break
		end
	end
end

print(("hostile settings: %d plans, %d raised, %d non-finite, %d absurd; ordinary plans %d of %d")
	:format(total, raised, nonfinite, absurd, sane, #VEHICLES * 2))
if massBad + raised + nonfinite + absurd > 0 or sane ~= #VEHICLES * 2 then os.exit(1) end
