-- Headless check of the server plan (sv_core.lua SS.Plan) in simple and advanced mode (run: luajit
-- tests/test_plan_simple.lua from the repo root). Entities are stand-ins at the world origin with no rotation, so
-- local = world. Checks that simple mode ignores the advanced settings, solves the frequency from Firmness on the real
-- geometry, grows the spring to fit its preload, and warns when Firmness hits its ceiling.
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

-- anything else GMod provides at load time is a harmless no-op
local noop = setmetatable({}, { __call = function(self) return self end, __index = function(self) return self end })
setmetatable(_G, { __index = function() return noop end })
SERVER, CLIENT = true, false
IsValid = function(x) return x ~= nil and x ~= false and x ~= noop end
include = function(p) return dofile("lua/" .. p) end
physenv = { GetGravity = function() return Vector(0, 0, -600) end }
engine = { TickInterval = function() return 1 / 66 end }
SmarterSuspension = nil

local function phys(mass, centre)
	return {
		GetMass = function() return mass end, GetMassCenter = function() return Vector(0, 0, 0) end,
		LocalToWorld = function(_, v) return v + centre end, GetInertia = function() return Vector(1, 1, 1) end,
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

-- the user's testbed 5: 1060 kg hull, six 100 kg wheels of radius 21, centres 11 below the weight
local base = ent(1060, Vector(0, 0, 0), 20)
local wheels = {}
for _, p in ipairs({ { -71, -53 }, { 4, -53 }, { 79, -53 }, { -71, 53 }, { 4, 53 }, { 79, 53 } }) do
	wheels[#wheels + 1] = ent(100, Vector(p[1], p[2], -11), 21)
end

local junk = { frequency = 0.6, damping_ratio = 1.4, bias = 0.5, travel_angle = 30, arm_length = 200, up_limit = 5,
	override_constant = 50, override_damping = 9000, ride_offset = 3 }
local function cfg(t) local c = {} for k, v in pairs(junk) do c[k] = v end for k, v in pairs(t) do c[k] = v end return c end

-- simple mode: Firmness 50 on testbed 5 is about 3 Hz and leans the target amount; the junk advanced values are ignored
local plan, err = SS.Plan(base, wheels, cfg({ advanced = 0, firmness = 50 }))
ok(plan ~= nil, "simple plan builds: " .. tostring(err))
if plan then
	ok(plan.simple and math.abs(plan.frequency - 3.0) < 0.1, ("simple frequency about 3 Hz: %.2f"):format(plan.frequency))
	ok(plan.angle == 0 and plan.armLength == 1000, "simple ignores travel angle and arm length")
	-- auto bias: one of the candidates, never firmer at the front; with a rear bias the rear wheels bounce faster
	ok(plan.bias <= 0 and plan.bias >= -0.75, ("auto bias in range: %g"):format(plan.bias))
	if plan.bias < 0 then
		ok(plan.stations[1].frequency > plan.stations[3].frequency, "rear (x=-71) firmer than front (x=79)")
	end
	for i, st in ipairs(plan.stations) do
		local want = plan.frequency * math.sqrt(math.max(0.05, 1 + plan.bias * ({ -71, 4, 79, -71, 4, 79 })[i] / 79))
		ok(math.abs(st.frequency - want) < 0.05, ("wheel %d bounces at the biased rate: %.2f vs %.2f"):format(i, st.frequency, want))
		ok(st.constant ~= 50 and st.upLimit == nil, "simple ignores the overrides and limits " .. i)
		ok(st.zeta <= Mo.SIMPLE.zeta + 1e-6, "simple damping is at most 0.45 (capped on light wheels) " .. i)
		ok(st.preload < plan.springLength * 0.7 + 1e-6, "spring fits its preload " .. i)
	end
	local ride = false
	for _, st in ipairs(plan.stations) do ride = ride or st.preload > 600 / (2 * math.pi * plan.frequency) ^ 2 end
	ok(ride, "ride height offset still applies in simple mode")
end
local soft, firm = SS.Plan(base, wheels, cfg({ advanced = 0, firmness = 0 })), SS.Plan(base, wheels, cfg({ advanced = 0, firmness = 100 }))
ok(soft.frequency < plan.frequency and plan.frequency < firm.frequency, "firmness raises the frequency")

-- advanced mode: the player's numbers are used as given
local adv = SS.Plan(base, wheels, cfg({ advanced = 1 }))
ok(not adv.simple and adv.frequency == 0.6 and adv.angle == 30 and adv.stations[1].constant == 50, "advanced uses every setting")
-- callers that send no mode at all (old scripts) keep full control
local legacy = SS.Plan(base, wheels, { frequency = 2 })
ok(not legacy.simple and math.abs(legacy.stations[1].frequency - 2) < 1e-6, "no mode given = advanced")

-- the tall, narrow build on big wheels runs into the ceiling and says so
local tall = ent(900, Vector(0, 0, 0), 20)
local tw = {}
for _, p in ipairs({ { 58, -26 }, { -58, -26 }, { 58, 26 }, { -58, 26 } }) do tw[#tw + 1] = ent(240, Vector(p[1], p[2], -18), 36) end
local tp = SS.Plan(tall, tw, { advanced = 0, firmness = 80 })
local warned = false
for _, w in ipairs(tp.warnings) do warned = warned or w:find("Firmness is at its limit") ~= nil end
ok(tp.frequency == Mo.SIMPLE.fmax and warned, "tall narrow build: firmness limit warning")

-- weight well ahead of the wheels' middle: a hint that it will keep turning after the steering is released
local function hasWarn(p, s) for _, w in ipairs(p.warnings) do if w:find(s, 1, true) then return true end end return false end
ok(not hasWarn(plan, "ahead of the middle of the wheels"), "testbed 5 (weight 4 behind) gets no turn hint")
local nose = {}
for _, p in ipairs({ { 51, -41 }, { -21, -41 }, { -93, -41 }, { 51, 41 }, { -21, 41 }, { -93, 41 } }) do
	nose[#nose + 1] = ent(100, Vector(p[1], p[2], -6), 21)
end
local np = SS.Plan(ent(1060, Vector(0, 0, 0), 20), nose, { advanced = 0, firmness = 50 })
ok(hasWarn(np, "ahead of the middle of the wheels") and math.abs(np.weightAhead - 21) < 0.5, "weight 21 ahead gets the turn hint")
ok(np.bias <= -0.5, ("weight ahead gets a strong rear bias: %g"):format(np.bias))

print(("%d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
