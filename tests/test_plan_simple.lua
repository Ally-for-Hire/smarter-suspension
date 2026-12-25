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

-- the user's testbed 5: 1060 kg hull, six 100 kg wheels of radius 21, centres 11 below the weight
local base = ent(1060, Vector(0, 0, 0), 20)
local wheels = {}
for _, p in ipairs({ { -71, -53 }, { 4, -53 }, { 79, -53 }, { -71, 53 }, { 4, 53 }, { 79, 53 } }) do
	wheels[#wheels + 1] = ent(100, Vector(p[1], p[2], -11), 21)
end

local junk = { frequency = 0.6, damping_ratio = 1.4, bias = 0.5, travel_angle = 30, arm_length = 200, up_limit = 5,
	override_constant = 50, override_damping = 9000, ride_offset = 3 }
local function cfg(t) local c = {} for k, v in pairs(junk) do c[k] = v end for k, v in pairs(t) do c[k] = v end return c end

-- simple mode: Firmness 50 on testbed 5 is about 3 Hz and leans the target amount; the junk advanced values are ignored,
-- except ride height and travel angle, which both menus set
local plan, err = SS.Plan(base, wheels, cfg({ advanced = 0, firmness = 50 }))
ok(plan ~= nil, "simple plan builds: " .. tostring(err))
if plan then
	-- heavy wheels (600 kg on a 1060 kg hull) add to the lean lever, so holding the target lean takes firmer springs
	ok(plan.simple and math.abs(plan.frequency - 3.55) < 0.1, ("simple frequency about 3.55 Hz: %.2f"):format(plan.frequency))
	ok(plan.angle == 30 and plan.armLength == 1000, "simple uses the travel angle, ignores arm length")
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

-- advanced dropdowns: closed = automatic (same as the simple menu), open = the player's value, one setting at a time
local none = SS.Plan(base, wheels, cfg({ advanced = 1, manual = "", firmness = 50 }))
ok(none.simple and math.abs(none.frequency - plan.frequency) < 1e-9 and none.bias == plan.bias and none.armLength == 1000,
	"advanced with every dropdown closed builds exactly what the simple menu builds")
local onlyF = SS.Plan(base, wheels, cfg({ advanced = 1, manual = "frequency", firmness = 50 }))
ok(onlyF.frequency == 0.6 and onlyF.stations[1].constant ~= 50 and onlyF.armLength == 1000 and onlyF.stations[1].upLimit == nil,
	"opening Bounce frequency uses it and leaves the rest automatic")
local onlyB = SS.Plan(base, wheels, cfg({ advanced = 1, manual = "bias", firmness = 50 }))
ok(onlyB.bias == 0.5 and math.abs(onlyB.frequency - plan.frequency) < 0.1 and onlyB.frequency ~= 0.6,
	("opening the bias uses it; the frequency is still solved for it: %.2f Hz"):format(onlyB.frequency))
local many = SS.Plan(base, wheels, cfg({ advanced = 1, manual = "arm_length bump_stop override_constant", firmness = 50 }))
ok(many.armLength == 200 and many.stations[1].constant == 50 and many.stations[1].upLimit ~= nil
	and math.abs(many.frequency - plan.frequency) < 1e-9, "several open dropdowns each apply, the closed ones stay automatic")
local bumpAngle = SS.Plan(base, wheels, cfg({ advanced = 1, manual = "bump_angle", bump_height = 12, travel_angle = 0 }))
ok(bumpAngle.angle > 0, ("opening Travel angle from bump height sets the angle: %.1f deg"):format(bumpAngle.angle))
local simpleIgnores = SS.Plan(base, wheels, cfg({ advanced = 0, manual = "frequency arm_length", firmness = 50 }))
ok(math.abs(simpleIgnores.frequency - plan.frequency) < 1e-9 and simpleIgnores.armLength == 1000,
	"the simple menu ignores dropdowns left open in the advanced menu")

-- Physical parts (old builds weld or pivot heavy props instead of parenting them). A stand-in constraint joins a and b.
local function join(kind, a, b, extra)
	local c = { Type = kind, Ent1 = a, Ent2 = b, Remove = function(self) self.removed = true end }
	for k, v in pairs(extra or {}) do c[k] = v end
	a.Constraints[#a.Constraints + 1], b.Constraints[#b.Constraints + 1] = c, c
	return c
end
local function testbed()
	local ws = {}
	for _, p in ipairs({ { -71, -53 }, { 4, -53 }, { 79, -53 }, { -71, 53 }, { 4, 53 }, { 79, 53 } }) do
		ws[#ws + 1] = ent(100, Vector(p[1], p[2], -11), 21)
	end
	return ws
end
-- an 800 kg hull with a 200 kg turret ring on a vertical Axis at the middle and a 60 kg gun welded to the ring
local function turretRig(gunX, opts)
	opts = opts or {}
	local hull, ring, gun = ent(800, Vector(0, 0, 0), 20), ent(200, Vector(0, 0, 20), 20), ent(60, Vector(gunX, 0, 25), 5)
	if opts.hinge then -- an elevation hinge instead: the axis lies along y
		join("Axis", ring, hull, { LPos1 = Vector(0, -10, 20), LPos2 = Vector(0, 10, 20) })
	else
		join("Axis", ring, hull, { LPos1 = Vector(0, 0, 10), LPos2 = Vector(0, 0, 30) })
	end
	join("Weld", gun, ring)
	if opts.welded then join("Weld", gun, hull) end
	return hull, testbed()
end
local tH, tW = turretRig(60)
local tur = SS.Plan(tH, tW, { advanced = 0, firmness = 50 })
ok(tur and math.abs(tur.mass - 1060) < 1e-6 and tur.turrets == 1 and math.abs(tur.swing - 3600) < 1e-6,
	("turret: 1060 kg sprung, one swinging group of 60 kg x 60 = 3600: %s kg, %s groups, swing %s"):format(
		tur and tur.mass, tur and tur.turrets, tur and tur.swing))
ok(tur and math.abs(tur.comL.x) < 1e-6, ("turret: built level for the turret's average position (com x %.2f, not 3.40)"):format(tur and tur.comL.x or 0/0))
local cH, cW = turretRig(0)
local centred = SS.Plan(cH, cW, { advanced = 0, firmness = 50 })
ok(centred.swing == 0 and tur.frequency > centred.frequency + 0.05,
	("turret: an offset gun gets firmer springs than a centred one (%.2f vs %.2f Hz)"):format(tur.frequency, centred.frequency))
local wH, wW = turretRig(60, { welded = true })
local welded = SS.Plan(wH, wW, { advanced = 0, firmness = 50 })
ok(welded.swing == 0 and welded.turrets == 0 and math.abs(welded.comL.x - 60 * 60 / 1060) < 1e-6,
	"turret also welded to the hull: fixed, counted where it is")
-- old tanks: elevation ropes from the gun straight to the hull, beside the vertical Axis. A rope holds nothing in place, so
-- the turret still turns, whichever joint was made first
for _, first in ipairs({ true, false }) do
	local hull, ring, gun = ent(800, Vector(0, 0, 0), 20), ent(200, Vector(0, 0, 20), 20), ent(60, Vector(60, 0, 25), 5)
	local function ropes() for _ = 1, 4 do join("Rope", gun, hull) end join("WireHydraulic", gun, hull) end
	if first then ropes() end
	join("Axis", ring, hull, { LPos1 = Vector(0, 0, 10), LPos2 = Vector(0, 0, 30) })
	join("Axis", gun, ring, { LPos1 = Vector(60, -5, 25), LPos2 = Vector(60, 5, 25) })
	if not first then ropes() end
	local r = SS.Plan(hull, testbed(), { advanced = 0, firmness = 50 })
	ok(r.turrets == 1 and math.abs(r.swing - 3600) < 1e-6 and math.abs(r.mass - 1060) < 1e-6,
		("gun roped to the hull is still a turret (ropes made %s): %s groups, swing %s"):format(first and "first" or "last", r.turrets, r.swing))
end
local rH, rL = ent(800, Vector(0, 0, 0), 20), ent(60, Vector(60, 0, 25), 5)
join("Rope", rL, rH)
local roped = SS.Plan(rH, testbed(), { advanced = 0, firmness = 50 })
ok(roped.swing == 0 and math.abs(roped.mass - 860) < 1e-6, "a part held only by ropes still counts as weight on the hull")
local hH, hW = turretRig(60, { hinge = true })
local hinge = SS.Plan(hH, hW, { advanced = 0, firmness = 50 })
ok(hinge.swing == 0 and math.abs(hinge.comL.x - 60 * 60 / 1060) < 1e-6, "a horizontal hinge (gun elevation) is not a turret")

-- wheels axled to a side plate welded to the hull (common on old builds): the build takes those mounts off too
local sHull, sWheels = ent(900, Vector(0, 0, 0), 20), testbed()
local plate = ent(100, Vector(0, -60, 0), 10)
join("Weld", plate, sHull)
local axle = join("Axis", sWheels[1], plate, { LPos1 = Vector(-71, -53, -11), LPos2 = Vector(-71, -70, -11) })
local track = join("Rope", sWheels[1], plate)
local sp = SS.Plan(sHull, sWheels, { advanced = 0, firmness = 50 })
local said = false
for _, w in ipairs(sp.notes) do said = said or w:find("replaces 1 wheel mount") ~= nil end
ok(sp.hullMounts == 1 and said and sp.hull[plate], "side plate: the plan finds the wheel's axle on it and says so")
ok(SS.RemoveLinks(sWheels[1], sHull, true, nil, sp.hull) == 0 and not axle.removed, "car wheels keep their own axles")
ok(SS.RemoveLinks(sWheels[1], sHull, false, nil, sp.hull) == 1 and axle.removed and not track.removed,
	"side plate: the axle comes off, a rope stays")
local carPlan = SS.Plan(sHull, testbed(), { advanced = 0, firmness = 50, axles = 0 })
ok(carPlan.hullMounts == nil, "car wheels: no mount warning")

-- GMod's phys_spring gives at most 50000 of stiffness: stiffer wheels get several springs side by side, up to the
-- server's smarter_suspension_max_springs (default 10); past that the plan uses what is delivered and says so
ok(SS.SpringMax == 50000 and SS.SpringCount(40000) == 1 and SS.SpringCount(50000) == 1 and SS.SpringCount(50001) == 2
	and SS.SpringCount(1e9) == 10, "spring count: one per 50000, at most 10")
ok(SS.SpringCount(40000, 10000) == 1 and SS.SpringCount(40000, 10001) == 2 and SS.SpringCount(160000, 15000) == 4 and SS.SpringCount(1, 1e9) == 10,
	"spring count: also one per 10000 of damping")
local heavyHull, heavyWheels = ent(40000, Vector(0, 0, 0), 20), testbed()
local hv = SS.Plan(heavyHull, heavyWheels, { advanced = 1, manual = "frequency", frequency = 3 })
local hvSaid = false
for _, w in ipairs(hv.notes) do hvSaid = hvSaid or w:find("Springs at GMod's limit") ~= nil end
local hvOk = hvSaid and hv.springLimited
for _, st in ipairs(hv.stations) do
	hvOk = hvOk and st.constant <= 500000 + 1e-6 and st.springs == 10
		and math.abs(st.preload - st.load / st.constant) < 1e-6 -- the preload holds the ride height on the real springs
end
ok(hvOk, ("40 t on 6 wheels at 3 Hz: capped at 10 springs (500000) a wheel, preload on the delivered stiffness (k %.0f)"):format(
	hv.stations[1].constant))
local lightOk = true
for _, st in ipairs(plan.stations) do lightOk = lightOk and st.springs == SS.SpringCount(st.constant) and st.springs < 10 end
ok(lightOk and not plan.springLimited, "testbed 5: a few springs a wheel (more on the firmer rear), no limit warning")

-- the tall, narrow build on big wheels runs into the ceiling and says so
local tall = ent(900, Vector(0, 0, 0), 20)
local tw = {}
for _, p in ipairs({ { 58, -26 }, { -58, -26 }, { 58, 26 }, { -58, 26 } }) do tw[#tw + 1] = ent(240, Vector(p[1], p[2], -18), 36) end
local tp = SS.Plan(tall, tw, { advanced = 0, firmness = 80 })
local warned = false
for _, w in ipairs(tp.notes) do warned = warned or w:find("Firmness is at its limit") ~= nil end
ok(tp.frequency == Mo.SIMPLE.fmax and warned, "tall narrow build: firmness limit warning")

-- weight well ahead of the wheels' middle: a hint that it will keep turning after the steering is released
local function hasNote(p, s) for _, w in ipairs(p.notes) do if w:find(s, 1, true) then return true end end return false end
local function hasWarn(p, s) for _, w in ipairs(p.warnings) do if w:find(s, 1, true) then return true end end return false end
ok(not hasNote(plan, "ahead of the middle of the wheels"), "testbed 5 (weight 4 behind) gets no turn hint")
local nose = {}
for _, p in ipairs({ { 51, -41 }, { -21, -41 }, { -93, -41 }, { 51, 41 }, { -21, 41 }, { -93, 41 } }) do
	nose[#nose + 1] = ent(100, Vector(p[1], p[2], -6), 21)
end
local np = SS.Plan(ent(1060, Vector(0, 0, 0), 20), nose, { advanced = 0, firmness = 50 })
ok(hasNote(np, "ahead of the middle of the wheels") and math.abs(np.weightAhead - 21) < 0.5, "weight 21 ahead gets the turn hint")
ok(np.bias <= -0.5, ("weight ahead gets a strong rear bias: %g"):format(np.bias))

-- Wheels setting ------------------------------------------------------------------------------------------------
-- hub choice: odd count per side -> the middle wheel, even -> the rearmost; centre-line wheels join neither side
local links, hubs = SS.Links({ 79, 4, -71, 79, 4, -71 }, { -53, -53, -53, 53, 53, 53 })
ok(#links == 4 and #hubs == 2, "3 per side: 4 links, 2 hubs")
for _, l in ipairs(links) do ok(l[2] == 2 or l[2] == 5, "3 per side: hub is the middle wheel " .. l[1]) end
links, hubs = SS.Links({ 90, 30, -30, -90, 90, 30, -30, -90 }, { -50, -50, -50, -50, 50, 50, 50, 50 })
ok(#links == 6, "4 per side: 6 links")
for _, l in ipairs(links) do ok(l[2] == 4 or l[2] == 8, "4 per side: hub is the rearmost wheel " .. l[1]) end
links, hubs = SS.Links({ 60, -60, 60, -60, 0 }, { -50, -50, 50, 50, 0 })
ok(#links == 2 and #hubs == 2, "a centre-line wheel is left out")

ok(SS.Plan(base, wheels, {}).axles == 1 and SS.Plan(base, wheels, {}).links == nil, "default: bearings, no links")
local car = SS.Plan(base, wheels, { axles = 0 })
ok(car.axles == 0 and hasNote(car, "No axle bearings"), "car: no bearings, says so")
local lp = SS.Plan(base, wheels, { advanced = 0, axles = 2 })
ok(lp.axles == 2 and #lp.links == 4, "linked survives simple mode")

-- Build against a recording stand-in for GMod's constraint library
local function unreg(e, c)
	for k, v in pairs(e.Constraints) do if v == c then e.Constraints[k] = nil end end
end
local function mk(t, e1, e2, extra)
	local c = extra or {}
	c.Type, c.Ent1, c.Ent2 = t, e1, e2
	-- as in the game: a removed joint that no-collided its pair turns the pair's collisions back on, under any NoCollide left
	c.Remove = function(self)
		self.removed = true unreg(e1, self) unreg(e2, self)
		if self.nocollide == 1 then
			for _, o in pairs(e1.Constraints) do
				if o.Type == "NoCollide" and (o.Ent1 == e2 or o.Ent2 == e2) then o.off = true end
			end
		end
	end
	c.Input = function(self, what) self.off = what == "EnableCollisions" end
	e1.Constraints[#e1.Constraints + 1] = c
	e2.Constraints[#e2.Constraints + 1] = c
	return c
end
constraint = {
	AdvBallsocket = function(e1, e2, _, _, _, _, _, _, xmin, ymin, zmin, xmax, ymax, zmax, _, _, _, rot, nc)
		return mk("AdvBallsocket", e1, e2, { xmin = xmin, ymin = ymin, zmin = zmin, xmax = xmax, ymax = ymax, zmax = zmax,
			onlyrotation = rot, nocollide = nc })
	end,
	Rope = function(e1, e2) return mk("Rope", e1, e2) end,
	Elastic = function(e1, e2) return mk("Elastic", e1, e2) end,
	NoCollide = function(e1, e2) return mk("NoCollide", e1, e2) end,
	Find = function(e1, e2, t)
		for _, c in pairs(e1.Constraints) do
			if c.Type == t and ((c.Ent1 == e1 and c.Ent2 == e2) or (c.Ent1 == e2 and c.Ent2 == e1)) then return c end
		end
	end,
}
function V:Angle() return {} end
local queued = {}
timer = { Simple = function(_, fn) queued[#queued + 1] = fn end }
-- one server tick: the pacing budget starts over, then the timers queued last tick run
local function tick() tickN = tickN + 1 local q = queued queued = {} for _, fn in ipairs(q) do fn() end end
-- runs ticks until no build is left pending, then starts a fresh tick (a quiet server)
local function settle() for _ = 1, 500 do if #queued == 0 then break end tick() end tick() end
WorldToLocal = function(p, a) return Vector(p), a end
LocalToWorld = function(p, a) return Vector(p), a end
function V:Distance(b) return (self - b):Length() end
for _, e in ipairs({ base, unpack(wheels) }) do
	e.GetAngles = function() return {} end
	e.SetPos, e.SetAngles = function() end, function() end
	local po = e:GetPhysicsObject()
	po.Wake = function() end
end
-- constraints a build makes: per wheel a bearing, two arm ropes, its springs (stiff wheels get several, each under
-- the phys_spring cap) and any limit ropes; plus the wheel links and the no-collides between wheels that can meet
local function expected(p, links)
	local n = (links or 0) + (p.nocollide and #(p.touching or {}) or 0)
	for _, st in ipairs(p.stations) do
		n = n + 3 + (st.springs or 1) + (st.upLimit and 1 or 0) + (st.droopLimit and 1 or 0)
	end
	return n
end
local function count(pred)
	local n, seen = 0, {}
	for _, e in ipairs({ base, unpack(wheels) }) do
		for _, c in pairs(e.Constraints) do
			if not seen[c] and pred(c) then n = n + 1 end
			seen[c] = true
		end
	end
	return n
end
local function isLink(c) return c.Type == "AdvBallsocket" and c.Ent1 ~= base and c.Ent2 ~= base end
local function isBearing(c) return c.Type == "AdvBallsocket" and (c.Ent1 == base or c.Ent2 == base) and c.xmin == -180 end

local bp, made = SS.Build(nil, base, wheels, { axles = 2 })
local want6 = expected(bp, 4)
ok(bp and #made == want6 and bp.stations[1].springs == 2,
	("linked build: 6 wheels with 2 springs each (k %.0f over the cap) + 4 links = %d of %d"):format(bp.stations[1].constant,
		made and #made or -1, want6))
ok(count(isLink) == 4 and count(isBearing) == 6, "linked build: 4 wheel links and 6 bearings")
local hubbed = true
for _, c in pairs(wheels[1].Constraints) do if isLink(c) then hubbed = hubbed and (c.Ent2 == wheels[2]) end end
ok(hubbed, "front left links to the middle left wheel")
-- a rebuild removes now and builds on the next tick (new constraints made beside not-yet-deleted ones seize natively)
local built
bp, made = SS.Build(nil, base, wheels, { axles = 2 }, function(p, c) built = c end)
ok(bp.removed == want6 and bp.deferred and #made == 0 and count(isLink) == 0 and not built, "rebuild: old taken off, nothing new yet")
tick()
ok(built and #built == want6 and bp.created == want6 and count(isLink) == 4, "rebuild: next tick builds it, links never doubled")

-- car wheels: the builder's own steering socket (yaw free) survives, the bearing goes, a no-collide takes its place
local steer = constraint.AdvBallsocket(wheels[1], base, 0, 0, 0, 0, 0, 0, -0.001, -35, -0.001, 0.001, 35, 0.001, 0, 0, 0, 1, 0)
bp, made = SS.Build(nil, base, wheels, { axles = 0 })
tick()
ok(not steer.removed, "car rebuild keeps the builder's own steering socket")
ok(count(isBearing) == 0 and count(isLink) == 4, "car rebuild removes the bearings (links are left alone)")
local function hullNoCollides() return count(function(c) return c.Type == "NoCollide" and (c.Ent1 == base or c.Ent2 == base) and not c.off end) end
ok(hullNoCollides() == 6, "car: one no-collide per wheel instead of the bearing")
SS.Build(nil, base, wheels, { axles = 0 })
tick()
ok(hullNoCollides() == 6, "car rebuild does not stack no-collides")
-- remove takes only the tool's own constraints
local removedN = SS.Remove(base, wheels)
ok(not steer.removed and count(isLink) == 0 and count(function(c) return c.Type == "Rope" or c.Type == "Elastic" end) == 0,
	("remove: ropes, springs and links gone, own socket kept (%d removed)"):format(removedN))

-- touching wheels (95-unit discs 80 apart, as in the native drift test) are no-collided pair by pair
local tbase = ent(1060, Vector(0, 0, 0), 20)
local tws = {}
for _, p in ipairs({ { 80, -112 }, { 0, -112 }, { -80, -112 }, { 80, 112 }, { 0, 112 }, { -80, 112 } }) do
	tws[#tws + 1] = ent(88, Vector(p[1], p[2], -20), 47.5)
end
for _, e in ipairs({ tbase, unpack(tws) }) do
	e.GetAngles = function() return {} end
	e.SetPos, e.SetAngles = function() end, function() end
	e:GetPhysicsObject().Wake = function() end
end
local function ncPairs()
	local n, seen = 0, {}
	for _, w in ipairs(tws) do
		for _, c in pairs(w.Constraints) do
			if not seen[c] and c.Type == "NoCollide" and c.Ent1 ~= tbase and c.Ent2 ~= tbase then n = n + 1 end
			seen[c] = true
		end
	end
	return n
end
local tpl = SS.Plan(tbase, tws, {})
ok(#tpl.touching == 4 and #SS.Touching({ Vector(0, 0, 0), Vector(100, 0, 0) }, { 47.5, 47.5 }) == 1
	and #SS.Touching({ Vector(0, 0, 0), Vector(150, 0, 0) }, { 47.5, 47.5 }) == 0,
	("touching: 4 neighbour pairs, 5 apart counts (can meet), a radius apart is clear (%d)"):format(#tpl.touching))
settle() -- a quiet server: builds share one budget per tick
SS.Build(nil, tbase, tws, { axles = 1 })
ok(ncPairs() == 4, "tank build no-collides the 4 touching pairs")
SS.Build(nil, tbase, tws, { axles = 1 })
tick()
ok(ncPairs() == 4, "a rebuild does not stack wheel no-collides")
for _, w in ipairs(tws) do w.Constraints = {} end
tbase.Constraints = {}
SS.Build(nil, tbase, tws, { axles = 2 })
ok(ncPairs() == 0, "linked: the links already no-collide every touching pair")
-- a pair keeps its own no-collide through a change of wheel type, and it must still work afterwards
local function working()
	local n, seen = 0, {}
	for _, w in ipairs(tws) do
		for _, c in pairs(w.Constraints) do if not seen[c] and c.Type == "NoCollide" and not c.off then n = n + 1 end seen[c] = true end
	end
	return n
end
for _, e in ipairs({ tbase, unpack(tws) }) do e.Constraints = {} end
settle() SS.Build(nil, tbase, tws, { axles = 1 }) settle()
SS.Build(nil, tbase, tws, { axles = 2 }) settle()
SS.Remove(tbase, tws)
ok(ncPairs() == 4 and working() < 4, "control: removing the links switches the pairs' collisions back on")
SS.Build(nil, tbase, tws, { axles = 1 }) settle()
ok(ncPairs() == 4 and working() == 4, ("tank, linked, Remove, tank: all 4 pairs no-collided again (%d of %d)"):format(working(), ncPairs()))
-- next neighbours on one side get room to move; wheels across the hull do not
local row = { Vector(0, 0, 0), Vector(38, 0, 0), Vector(76, 0, 0), Vector(0, 38, 0) }
ok(#SS.Touching(row, { 10, 10, 10, 10 }, { 0, 0, 0, 38 }) == 2 and #SS.Touching(row, { 10, 10, 10, 10 }) == 0,
	"touching: neighbours 1.8 radii apart count, the wheel across the hull does not")
local off = SS.Plan(tbase, tws, { nocollide = 0 })
ok(hasWarn(off, "touch each other"), "no-collide off: touching wheels get a warning")

-- wheel mass ratio: 0 keeps the wheels' masses; 2 gives every wheel half the hull's weight per wheel, and undo restores
local mbase = ent(1060, Vector(0, 0, 0), 20)
local mws, setTo, stored = {}, {}, {}
for i, p in ipairs({ { -71, -53 }, { 4, -53 }, { 79, -53 }, { -71, 53 }, { 4, 53 }, { 79, 53 } }) do
	local w = ent(100 + i, Vector(p[1], p[2], -11), 21)
	local po = w:GetPhysicsObject()
	local m = 100 + i
	po.GetMass = function() return m end
	po.SetMass = function(_, v) m = v setTo[w] = v end
	po.Wake = function() end
	w.GetAngles = function() return {} end
	w.SetPos, w.SetAngles = function() end, function() end
	mws[i] = w
end
mbase.GetAngles = function() return {} end
mbase.SetPos, mbase.SetAngles = function() end, function() end
mbase:GetPhysicsObject().Wake = function() end
duplicator = { StoreEntityModifier = function(e, name, data) stored[e] = name == "mass" and data.Mass end }
local undoFns = {}
undo = { Create = function() end, AddEntity = function() end, SetPlayer = function() end, Finish = function() end,
	AddFunction = function(fn) undoFns[#undoFns + 1] = fn end }
local ply = { AddCleanup = function() end }

local keepPlan = SS.Plan(mbase, mws, {})
ok(keepPlan.wheelRatio == 0 and keepPlan.stations[1].wheelMass == 101 and keepPlan.stations[6].wheelMass == 106,
	"ratio 0: the plan uses each wheel's own mass")
settle()
SS.Build(nil, mbase, mws, {})
ok(next(setTo) == nil, "ratio 0: the build leaves wheel masses alone")
local share = 1060 / 6 / 2
local rp = SS.Plan(mbase, mws, { wheel_ratio = 2 })
local same = true
for _, st in ipairs(rp.stations) do same = same and math.abs(st.wheelMass - share) < 1e-6 end
ok(same and math.abs(rp.ratio - 2) < 1e-6, ("ratio 2: every wheel planned at %.1f kg, plan ratio %.2f"):format(share, rp.ratio))
ok(SS.Plan(mbase, mws, { advanced = 0, wheel_ratio = 2 }).wheelRatio == 2, "the simple menu applies the wheel mass slider")
ok(SS.Plan(mbase, mws, { advanced = 1, manual = "", wheel_ratio = 2 }).wheelRatio == 2,
	"the advanced menu applies it with every dropdown closed")
for _, w in ipairs(mws) do w.Constraints = {} end
mbase.Constraints = {}
settle()
SS.Build(ply, mbase, mws, { wheel_ratio = 2 })
local allSet = true
for _, w in ipairs(mws) do allSet = allSet and math.abs((setTo[w] or 0) - share) < 1e-6 and math.abs((stored[w] or 0) - share) < 1e-6 end
ok(allSet, "ratio 2: the build sets every wheel's mass and stores it for dupes")
ok(#undoFns == 1, "the build's undo carries a mass restore")
if undoFns[1] then undoFns[1]() end
local restored = true
for i, w in ipairs(mws) do restored = restored and setTo[w] == 100 + i and stored[w] == 100 + i end
ok(restored, "undo puts every wheel's old mass back")
ok(SS.Plan(mbase, mws, { wheel_ratio = 1e-9 }).stations[1].wheelMass == 50000, "a tiny ratio is clamped to 50000 kg")
duplicator, undo = nil, nil

-- Build pacing: constraint work is spread over ticks against a fixed expected-cost budget shared by every build
local function rig(n)
	local b = ent(3000, Vector(0, 0, 0), 20)
	local ws = {}
	for i = 1, n do
		local side = i <= n / 2 and -1 or 1
		local k = (i - 1) % (n / 2)
		ws[i] = ent(100, Vector((n / 2 - 1) * 30 - k * 60, side * 70, -11), 21) -- centred on the hull's weight
	end
	for _, e in ipairs({ b, unpack(ws) }) do
		e.GetAngles = function() return {} end
		e.SetPos, e.SetAngles = function() end, function() end
		e:GetPhysicsObject().Wake = function() end
	end
	return b, ws
end
local function live(ws)
	local n, seen = 0, {}
	for _, w in ipairs(ws) do
		for _, c in pairs(w.Constraints) do if not seen[c] and not c.removed then n = n + 1 end seen[c] = true end
	end
	return n
end
-- expected cost of each constraint made, per tick, read back from what the stand-in library records
local C, spentAt = SS.PaceCost, {}
local real = {}
for k, fn in pairs(constraint) do real[k] = fn end
local function charge(c)
	if c.Type == "Elastic" or (c.Type == "AdvBallsocket" and c.xmin == -180) then return C.posed end
	if c.Type == "Rope" then return C.rope end
	if c.Type == "NoCollide" then return C.nocollide end
	return C.link
end
for _, k in ipairs({ "AdvBallsocket", "Rope", "Elastic", "NoCollide" }) do
	constraint[k] = function(...)
		local c = real[k](...)
		spentAt[tickN] = (spentAt[tickN] or 0) + charge(c)
		return c
	end
end

settle()
local bigBase, big = rig(24)
local doneP, doneC, calls = nil, nil, 0
local bp24, made24 = SS.Build(nil, bigBase, big, { axles = 2 }, function(p, c) doneP, doneC, calls = p, c, calls + 1 end)
local first = tickN
ok(bp24 and bp24.deferred and #made24 == 0 and calls == 0 and live(big) > 0,
	("24 wheels: starts in the click, carries on later (%d made now)"):format(live(big)))
settle()
local want = expected(bp24, 22)
ok(calls == 1 and doneC and #doneC == want and live(big) == want and doneP.created == want,
	("24 wheels: finishes with every constraint, reports once (%d of %d, %d calls)"):format(doneC and #doneC or -1, want, calls))
local worst, slices = 0, 0
for t = first, tickN do
	if spentAt[t] then slices = slices + 1 worst = math.max(worst, spentAt[t]) end
end
ok(slices > 1 and worst <= SS.PaceBudget and bp24.ticks == slices,
	("24 wheels: %d ticks, at most %d of %d expected us in any tick"):format(slices, worst, SS.PaceBudget))

-- a typical 6-wheel tank fits in one click
settle()
local sixBase, six = rig(6)
local sp, sm = SS.Build(nil, sixBase, six, { axles = 1 })
ok(not sp.deferred and #sm == expected(sp) and sp.stations[1].springs > 1,
	("6 wheels: built inside the click, %d springs a wheel (%d constraints)"):format(sp.stations[1].springs, #sm))
-- builds in the same tick share that tick's budget: two 12-wheel tanks do not both fit
settle()
local twA, twAw = rig(12)
local twB, twBw = rig(12)
local pa = SS.Build(nil, twA, twAw, { axles = 1 })
local pb = SS.Build(nil, twB, twBw, { axles = 1 })
ok(pb.deferred and live(twBw) < 48, ("a second build in the same tick waits (first deferred: %s)"):format(tostring(pa.deferred)))
settle()
ok(live(twAw) == expected(pa) and live(twBw) == expected(pb), "and both finish")

-- rebuilding while a build is still running takes the half-built one off first: no doubles
settle()
local rb, rws = rig(24)
local firstDone = false
local rp = SS.Build(nil, rb, rws, { axles = 2 }, function() firstDone = true end)
local partial = live(rws)
local rp2 = SS.Build(nil, rb, rws, { axles = 1 })
settle()
ok(rp.deferred and partial > 0 and not firstDone and live(rws) == expected(rp2),
	("rebuild mid-build: the first never finishes, one clean suspension (%d after, %d mid-build)"):format(live(rws), partial))

-- a wheel deleted mid-build: the build stops, takes off what it made and says why
settle()
local fb, fws = rig(24)
local why
local fp = SS.Build(nil, fb, fws, { axles = 2 }, nil, function(_, reason) why = reason end)
ok(fp.deferred, "24 linked wheels do not fit in one tick")
fws[24].removed = true
settle()
ok(why and why:find("removed while building", 1, true) and live(fws) == 0,
	("prop deleted mid-build: stopped and cleaned up (%s, %d left)"):format(tostring(why), live(fws)))
for k, fn in pairs(real) do constraint[k] = fn end

-- A steep travel angle warns (its share of drive force lands on the spring); 20 degrees and under does not. No
-- physics-step warning blames the hull's weight: the limit scales out of it.
local function hasNote(p, needle)
	for _, w in ipairs(p and p.notes or {}) do if w:find(needle, 1, true) then return true end end
	return false
end
local steep = SS.Plan(base, wheels, cfg({ advanced = 0, firmness = 50, travel_angle = 45 }))
local mild = SS.Plan(base, wheels, cfg({ advanced = 0, firmness = 50, travel_angle = 20 }))
ok(hasNote(steep, "Travel angle 45 deg puts 71%"), "45 deg travel angle is noted with its share of drive force")
ok(not hasNote(mild, "Travel angle"), "20 deg travel angle does not warn")
-- wheels set far outside the plate (its weight spreads about 26 to each side) trip the roll limit at any weight
local wide = {}
for _, p in ipairs({ { -71, -130 }, { 4, -130 }, { 79, -130 }, { -71, 130 }, { 4, 130 }, { 79, 130 } }) do
	wide[#wide + 1] = ent(100, Vector(p[1], p[2], -11), 21)
end
local qs = {}
for _, m in ipairs({ 300, 1060, 4000 }) do
	local light = ent(m, Vector(0, 0, 0), 20)
	local lp = SS.Plan(light, wide, cfg({ advanced = 0, firmness = 100, wheel_ratio = 1 }))
	ok(#lp.warnings == 0, m .. " kg: what the tool handled itself is not a warning")
	ok(lp and hasNote(lp, "to stay stable in roll: the wheels sit 130 out to each side"), m .. " kg: wide wheels name the roll limit's real cause")
	qs[#qs + 1] = lp and lp.stepScale and ("%.3f/%.3f"):format(lp.stepScale[1], lp.stepScale[2]) or "none"
	ok(lp and not hasNote(lp, "More weight"), m .. " kg: no warning tells the player to add weight")
	ok(lp and not (hasNote(lp, "to stay stable") and hasNote(lp, "can only take")), m .. " kg: no damping-cap warning next to the step guard's")
end
do -- light wheels hit their own damping cap first; once the step guard eases damping further, only its warning shows
	local lp = SS.Plan(ent(1060, Vector(0, 0, 0), 20), wide, cfg({ advanced = 0, firmness = 100, wheel_ratio = 3 }))
	ok(lp and lp.stepScale and lp.stepScale[2] < 1, "light wheels on the wide rig: the step guard eases damping")
	ok(lp and hasNote(lp, "to stay stable") and not hasNote(lp, "can only take"), "light wheels: the stale damping-cap warning is not shown")
end
ok(qs[1] == qs[2], "the physics-step easing is the same at 300 and 1060 kg (" .. qs[1] .. " vs " .. qs[2] .. ")")

print(("turret rig: offset gun %.2f Hz, centred %.2f Hz"):format(tur.frequency, centred.frequency))
print(("%d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
