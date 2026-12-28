-- Generated wheels (layout.lua, sv_core.lua SS.Generate / PlanGenerated / BuildGenerated) on stand-in entities at the
-- world origin with no rotation, so local = world (luajit tests/test_generate.lua). Checks where the wheels go and how
-- big they are, that the preview plans exactly what deploying builds, and that deploying spawns, replaces, respects the
-- prop limit and cleans up after itself.
local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end
local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

local V = {}
V.__index = V
function Vector(x, y, z)
	if type(x) == "table" then return setmetatable({ x = x.x, y = x.y, z = x.z }, V) end
	return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, V)
end
V.__add = function(a, b) return Vector(a.x + b.x, a.y + b.y, a.z + b.z) end
V.__sub = function(a, b) return Vector(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__unm = function(a) return Vector(-a.x, -a.y, -a.z) end
V.__mul = function(a, b) if type(a) == "number" then a, b = b, a end return Vector(a.x * b, a.y * b, a.z * b) end
V.__div = function(a, b) return Vector(a.x / b, a.y / b, a.z / b) end
V.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
function V:Dot(b) return self.x * b.x + self.y * b.y + self.z * b.z end
function V:Cross(b) return Vector(self.y * b.z - self.z * b.y, self.z * b.x - self.x * b.z, self.x * b.y - self.y * b.x) end
function V:Length() return math.sqrt(self:Dot(self)) end
function V:GetNormalized() local l = self:Length() return l > 0 and self / l or Vector() end
function V:AngleEx() return { identity = true } end
Angle = function() return { identity = true } end
LocalToWorld = function(v, a, pos) return v + pos, a end -- every angle in this test is the identity
isvector = function(v) return getmetatable(v) == V end

local noop = setmetatable({}, { __call = function(self) return self end, __index = function(self) return self end })
setmetatable(_G, { __index = function() return noop end })
SERVER, CLIENT = true, false
IsValid = function(x)
	if x == nil or x == false or x == noop then return false end
	if type(x) == "table" and rawget(x, "removed") then return false end
	if type(x) == "table" and x.IsValid and getmetatable(x) and getmetatable(x).__index and rawget(x, "standIn") then return x:IsValid() end
	return true
end
include = function(p) return dofile("lua/" .. p) end
physenv = { GetGravity = function() return Vector(0, 0, -600) end }
engine = { TickInterval = function() return 1 / 66 end, TickCount = function() return 1 end }
util = { IsValidModel = function() return true end }
game = { SinglePlayer = function() return false end }
local maxProps = 100
cvars = { Number = function(name, d) if name == "sbox_maxprops" then return maxProps end return d end }
hook = { Run = function() return nil end }
SmarterSuspension = nil
MakeSpherical = false -- not installed (this harness answers every unknown global, so say so)

-- a box-shaped prop: half sizes hx, hy, hz, its centre at pos (no rotation)
local function prop(mass, pos, hx, hy, hz, class)
	local e = { pos = pos, Constraints = {}, class = class or "prop_physics" }
	local po = {
		GetMass = function() return e.mass or mass end, GetMassCenter = function() return Vector(0, 0, 0) end,
		SetMass = function(_, m) e.mass = m end, LocalToWorld = function(_, v) return v + e.pos end,
		GetInertia = function() return Vector(mass, mass, mass) end, IsMotionEnabled = function() return true end,
		EnableMotion = function(_, on) e.motion = on end, Wake = function() e.woken = true end,
		EnableCollisions = function(_, on) e.collides = on end,
	}
	e.GetPhysicsObject = function() return po end
	e.GetPhysicsObjectNum = function() return po end
	e.GetPhysicsObjectCount = function() return 1 end
	e.GetParent = function() return nil end
	e.GetChildren = function() return {} end
	e.GetPos = function() return e.pos end
	e.GetAngles = function() return Angle() end
	e.WorldToLocal = function(_, v) return v - e.pos end
	e.LocalToWorld = function(_, v) return v + e.pos end
	e.OBBMins = function() return Vector(-hx, -hy, -hz) end
	e.OBBMaxs = function() return Vector(hx, hy, hz) end
	e.IsWorld = function() return false end
	e.IsPlayer = function() return false end
	e.GetClass = function() return e.class end
	e.EntIndex = function() return 7 end
	e.Remove = function() e.removed = true end
	e.SetNotSolid = function(_, v) e.notSolid = v end
	e.look = { color = "white", mode = 0, fx = 0, material = "", skin = 0, subs = {} }
	for name, key in pairs({ Color = "color", RenderMode = "mode", RenderFX = "fx", Material = "material", Skin = "skin" }) do
		e["Get" .. name] = function() return e.look[key] end
		e["Set" .. name] = function(_, v) e.look[key] = v end
	end
	e.GetModel = function() return e.model end
	e.GetMaterials = function() return { "tyre", "rim" } end
	e.GetSubMaterial = function(_, i) return e.look.subs[i] or "" end
	e.SetSubMaterial = function(_, i, m) e.look.subs[i] = m end
	return e
end

-- ents.Create makes a prop that remembers what the generator did to it (model, sphere physics, modifiers)
local created = {}
local MODELS = { ["models/props_phx/smallwheel.mdl"] = 19.3, ["models/props_phx/normal_tire.mdl"] = 34.1,
	["models/props_vehicles/apc_tire001.mdl"] = 64.6 } -- diameters of the stand-in models this game "has"
ents = { Create = function(class)
	local w = prop(1, Vector(0, 0, 0), 1, 1, 1, class)
	w.EntityMods = nil
	w.SetModel = function(_, m)
		w.model = m
		local d = MODELS[m] or 20
		w.OBBMins = function() return Vector(-d / 2, -d / 6, -d / 2) end -- a tyre: thin along y
		w.OBBMaxs = function() return Vector(d / 2, d / 6, d / 2) end
	end
	w.SetPos = function(_, p) w.pos = p end
	w.SetAngles = function() end
	w.Spawn = function() w.spawned = true end
	w.Activate = function() end
	w.OBBCenter = function() return Vector(0, 0, 0) end
	w.PhysicsInitSphere = function(_, r, mat) w.sphere, w.mat = r, mat end
	w.SetCollisionBounds = function(_, mn, mx) w.OBBMins = function() return mn end w.OBBMaxs = function() return mx end end
	w.GetPhysicsObject().GetMaterial = function() return w.physmat or "rubber" end
	w.GetPhysicsObject().IsMoveable = function() return true end
	w.GetPhysicsObject().GetInertia = function()
		local a = dofile("lua/smarter_suspension/layout.lua").inertia(w.sphere or 1, w.mass or 1)
		return Vector(a, a, a)
	end
	created[#created + 1] = w
	return w
end }
local loads = 0 -- asking about a model loads it from disk
util.IsValidModel = function(m) loads = loads + 1 return MODELS[m] ~= nil end
duplicator = { StoreEntityModifier = function(e, name, data) e.EntityMods = e.EntityMods or {} e.EntityMods[name] = data end,
	EntityModifiers = {}, RegisterEntityModifier = function(name, fn) duplicator.EntityModifiers[name] = fn end }
construct = { SetPhysProp = function(_, e, _, _, data) e.physmat = data.Material end }
local Lay = dofile("lua/smarter_suspension/layout.lua")
dofile("lua/smarter_suspension/sv_core.lua")
local SS = SmarterSuspension

-- 1. layout maths ---------------------------------------------------------------------------------------------------
local box = { x0 = -100, x1 = 100, y0 = -50, y1 = 50, z0 = -20, z1 = 20 }
local l = Lay.layout(box, { gen_gap = 2, gen_row = 85 }, 2000)
ok(l.n >= 2 and l.n <= Lay.MAX_PER_SIDE and #l.slots == 2 * l.n, ("auto count %d a side, %d slots"):format(l.n, #l.slots))
ok(math.abs(l.d - math.min(Lay.SMALLEST * 200, Lay.trackSpan(l.n) * 170 / ((l.n - 1) * Lay.FILL))) < 1e-9, ("a thin hull still gets wheels a fifth of its length, or as big as fit: %.1f"):format(l.d))
ok(math.abs(l.ground - (box.z0 - l.height)) < 1e-9 and math.abs(l.z - (l.ground + l.d / 2)) < 1e-9,
	"wheel centres sit one radius above the ground, the hull bottom Hull height above it")
for _, s in ipairs(l.slots) do
	ok(math.abs(s.y) - l.w / 2 >= 50 + 2 - 1e-9, ("gap 2: wheel inner face %.1f is outside the hull side 50"):format(math.abs(s.y) - l.w / 2))
	ok(s.x - l.d / 2 >= -85 - 1e-9 and s.x + l.d / 2 <= 85 + 1e-9, "wheels stay inside the row (85% of 200)")
end
ok(math.abs(l.slots[1].x + l.slots[l.n].x) < 1e-9 and l.slots[1].y == -l.slots[l.n + 1].y, "rows are centred and mirrored")
ok(math.abs(l.mass - 2000 / (2 * l.n) / Lay.RATIO) < 1e-9, "wheel mass: hull weight per wheel over 2.2")
ok(l.w == l.d, "the wheels are spheres: as wide as they are tall")
local set = Lay.layout(box, { gen_wheels = 5, gen_gap = -10, gen_height = 30, wheel_ratio = 4 }, 2000)
ok(set.n == 5 and math.abs(set.d - math.min(math.max(0.55 * 40, Lay.SMALLEST * 200), Lay.trackSpan(5) * 170 / (4 * Lay.FILL))) < 1e-9,
	("5 a side: half the hull's height, no bigger than fits along the track: %.1f"):format(set.d))
ok(set.height == 30 and math.abs(set.y - (50 - 10 + set.d / 2)) < 1e-9 and set.mass == 2000 / 10 / 4,
	"Hull height, a gap below 0 (under the hull) and Wheel mass are used as given")
-- automatic Row length: spaced to act like a track along 85% of the hull (layout.trackSpan)
for _, n in ipairs({ 2, 3, 6, 8 }) do
	local t = Lay.layout(box, { gen_wheels = n }, 2000)
	local sp, f = Lay.trackSpan(n)
	local turn, tip = 2 * (t.span / t.row) * f, t.span / t.row
	local best = math.huge
	for k = 0, 200 do -- the chosen spacing is the best compromise of the two errors, checked by brute force
		local s2 = k / 200
		best = math.min(best, (2 * s2 * f - 1) ^ 2 + (s2 - 1) ^ 2)
	end
	ok(math.abs(((2 * sp * f - 1) ^ 2 + (sp - 1) ^ 2) - best) < 1e-4, ("%d a side: spacing minimises the two errors"):format(n))
	ok(t.span >= (n - 1) * t.d - 1e-9, ("%d a side: wheels never overlap (span %.1f)"):format(n, t.span))
	if n == 8 then ok(turn > 0.97 and turn < 1.08 and tip > 0.85, ("8 a side is close to a track: turning x%.2f, tipping x%.2f"):format(turn, tip)) end
end
local even = Lay.layout(box, { gen_wheels = 3, gen_row = 85 }, 2000)
ok(math.abs(even.span - (170 - even.d)) < 1e-9, "a set Row length spreads the wheels evenly over it")
for _, bad in ipairs({ { gen_wheels = 1e9, gen_diameter = -5 }, { gen_wheels = -3, gen_diameter = 1e9 },
	{ gen_row = 0 / 0, gen_height = -1 }, { gen_wheels = 0 / 0, gen_gap = 1e6 } }) do
	local b = Lay.layout(box, bad, 0)
	local fine = b.n >= 2 and b.n <= Lay.MAX_COUNT and finite(b.d) and b.d >= 8 and b.d <= 400 and finite(b.mass)
	for _, s in ipairs(b.slots) do fine = fine and finite(s.x) and finite(s.y) and finite(s.z) end
	ok(fine, "extreme settings give a sane layout")
end
-- the optimal count: diminishing returns, odd counts only
local m = {}
for n = 2, 12 do m[n] = Lay.trackMatch(n) end
local rising, evenSame = true, true
for n = 3, 12 do rising = rising and m[n] >= m[n - 1] - 1e-12 end
for n = 4, 12, 2 do evenSame = evenSame and math.abs(m[n] - m[n - 1]) < 1e-12 end
ok(rising and evenSame, "more wheels never act less like a track, and an even count acts exactly like the odd one below")
ok(m[3] - m[2] > 0.15 and m[5] - m[3] > Lay.WORTH and m[7] - m[5] < Lay.WORTH, "returns shrink: +17% then +5% then +2%")
ok(Lay.optimalCount() == 5 and Lay.optimalCount(3) == 3 and Lay.optimalCount(1) == 2, "optimal: 5 a side, fewer when fewer fit")
local plate = Lay.layout({ x0 = -95, x1 = 95, y0 = -47, y1 = 47, z0 = -1.5, z1 = 1.5 }, { gen_gap = 2 }, 1060)
ok(plate.d >= 0.12 * 190 - 1e-9, ("a thin plate (3 tall) still gets real wheels, an eighth of its length: %.1f"):format(plate.d))
local auto = Lay.layout(box, { gen_gap = 2 }, 2000)
ok(auto.n == 5 and auto.auto.wheels and auto.auto.size, ("a plain hull gets the optimal 5 a side (%d)"):format(auto.n))
-- stability: wheels centred under the weight, wide and long enough that it slides before it tips, still pivots
local tall = { x0 = -100, x1 = 100, y0 = -40, y1 = 40, z0 = 0, z1 = 70 }
local com = { x = 15, y = 0, z = 50 }
local st = Lay.layout(tall, { gen_gap = 2 }, 2000, { com = com, grip = 0.907, autoGap = true })
local side = st.half - 0
local mean = 0
for i = 1, st.n do mean = mean + math.abs(st.slots[i].x - st.mid) end
mean = mean / st.n
ok(math.abs(st.mid - 15) < 1e-9, ("the wheels' middle sits under the weight (%.1f)"):format(st.mid))
ok(side >= st.need - 1e-6 and st.span / 2 >= st.need - 1e-6,
	("tall hull: reach %.0f sideways and %.0f fore-aft, both at least %.0f (1.25 x grip x height)"):format(side, st.span / 2, st.need))
ok(side / mean >= Lay.EASY - 1e-6 or st.span / 2 <= st.need + 1e-6, ("still pivots easily (ratio %.2f) unless tipping needs the length"):format(side / mean))
local fixed = Lay.layout(tall, { gen_gap = 2 }, 2000, { com = com, grip = 0.907, autoGap = false })
ok(fixed.widened == 0 and math.abs(fixed.gap - 2) < 1e-9, "a gap the player set is kept (the plan warns instead)")
local long = Lay.layout(box, { gen_length = 300, gen_wheels = 7 }, 2000, { com = com })
ok(math.abs(long.span - math.max(Lay.trackSpan(7) * 300, 6 * long.d)) < 1e-9 and long.mid == 0,
	"a Track length the player set is used as set: track spacing over it, centred on the hull")
local up = Lay.layout(box, { gen_gap = 2, gen_height = 30, ride_offset = 12 }, 2000)
local down = Lay.layout(box, { gen_gap = 2, gen_height = 30, ride_offset = -12 }, 2000)
ok(up.height == 42 and down.height == 18 and math.abs(up.ground - (box.z0 - 42)) < 1e-9 and up.slots[1].z < down.slots[1].z,
	"Ride height raises or lowers the hull on generated wheels: the ground and the wheels move")
local i1, i2, i3 = Lay.inertia(20, 50)
ok(i1 == i2 and i2 == i3 and math.abs(i1 - 0.4 * 50 * 400) < 1e-9, "a sphere wheel: 2/5 m r^2 about every axis")

-- 2. the hull frame and the preview plan ------------------------------------------------------------------------------
-- a hull longer along y than x: the rows must run along y
local long = prop(2200, Vector(0, 0, 0), 40, 110, 18)
local gen = SS.Generate(long, { gen_gap = 2, gen_row = 85 })
ok(gen and math.abs(gen.frame[1].y) == 1, "forward is the hull's longer flat axis (y here)")
ok(gen and #gen.wheels == 2 * gen.lay.n, "one stand-in per slot")
local swapped = SS.Generate(long, { advanced = 1, manual = "direction", swap_axes = 1 })
ok(swapped and math.abs(swapped.frame[1].x) == 1, "Front direction (swap) turns the rows across")
-- the rest on a 2200 kg hull longer along x (these stand-ins cannot rotate, so the hull's frame must be the world's)
local base = prop(2200, Vector(0, 0, 0), 110, 40, 18)
local plan, err = SS.PlanGenerated(base, { gen_gap = 2, gen_row = 85 })
ok(plan ~= nil, "the preview plans the generated wheels: " .. tostring(err))
if plan then
	ok(#plan.stations == 2 * plan.gen.lay.n, "a station per generated wheel")
	local fine = true
	for _, st in ipairs(plan.stations) do
		fine = fine and finite(st.constant) and finite(st.damping) and finite(st.preload) and st.constant > 0
		fine = fine and math.abs(st.radius - plan.gen.lay.d / 2) < 1e-9 and math.abs(st.wheelMass - plan.gen.lay.mass) < 1e-9
	end
	ok(fine, "every generated station has finite springs, the layout's radius and mass")
	local off = false
	for _, w in ipairs(plan.warnings) do off = off or w:find("roll about an axis", 1, true) ~= nil end
	ok(not off, "sphere stand-ins raise no off-axis warning (the bearing gives them their axle)")
	ok(math.abs(plan.forward.x) == 1, "the plan uses the hull's frame")
end
-- two wheels a side on a short row: wider apart across than along, so a frame guessed from the wheels would turn the
-- vehicle sideways; the generated plan keeps the hull's own
local short = SS.PlanGenerated(base, { gen_wheels = 2, gen_row = 30 })
local guessed = short and SS.Frame(base, (function()
	local c = {}
	for i, st in ipairs(short.stations) do c[i] = st.centerL end
	return c
end)())
ok(short and guessed and math.abs(guessed.y) == 1 and math.abs(short.forward.x) == 1,
	"wheels alone would point it sideways; the hull's frame keeps it forward")
ok(SS.PlanGenerated(nil, {}) == nil, "no baseplate: no plan")
-- wide parented armour over a narrow baseplate: with the gap automatic the rows stand beside the baseplate (under the
-- armour), with the gap opened they keep to the outline; the ghost hull is the full outline either way
local armoured = prop(2200, Vector(0, 0, 0), 110, 40, 18)
local skirt = prop(1, Vector(0, 0, 0), 110, 70, 18)
skirt.GetParent = function() return armoured end
armoured.GetChildren = function() return { skirt } end
local tucked = SS.Generate(armoured, { advanced = 0 })
local outside = SS.Generate(armoured, { advanced = 1, manual = "gen_gap", gen_gap = 2 })
local function inner(g) return g.lay.half - g.lay.gap - g.lay.w / 2 end
ok(tucked and math.abs(inner(tucked) - 40) < 1e-6, ("automatic gap: rows measured from the baseplate side 40 (%.1f)"):format(tucked and inner(tucked) or -1))
ok(outside and math.abs(inner(outside) - 70) < 1e-6, ("opened gap: rows measured from the armour side 70 (%.1f)"):format(outside and inner(outside) or -1))
ok(tucked and tucked.box.y1 == 70 and tucked.box.y0 == -70, "the ghost hull keeps the armour's outline")
local bare = SS.Generate(base, { advanced = 0 })
ok(bare and math.abs(inner(bare) - 40) < 1e-6, "no armour: the automatic gap measures from the hull as before")

-- 3. deploying -------------------------------------------------------------------------------------------------------
-- The constraint-making half of SS.Build needs the game's angle maths; it runs in the dedicated-server self-tests
-- (selftest run_gen.txt and the others). Here SS.Build plans for real, records what it was handed and reports success.
local realBuild, handed = SS.Build, nil
SS.Build = function(ply_, base_, wheels_, cfg_, onBuilt, onFailed, opts)
	handed = { wheels = wheels_, opts = opts }
	local plan, err = SS.Plan(base_, wheels_, cfg_, opts)
	if not plan then return nil, err end
	if onBuilt then onBuilt(plan, {}) end
	return plan, {}
end
local ply = { GetCount = function() return 10 end, AddCount = function() end, AddCleanup = function() end,
	LimitHit = function(self) self.hit = true end, IsValid = function() return true end }
created = {}
local built = SS.BuildGenerated(ply, base, { gen_gap = 2, gen_row = 85 })
ok(built ~= nil and #created == 2 * built.gen.lay.n, ("deploy spawns one wheel per slot: %d"):format(#created))
local sizes = true
for _, w in ipairs(created) do
	local sd = w.EntityMods and w.EntityMods.MakeSphericalCollisions
	sizes = sizes and w.class == "prop_physics" and w.spawned and math.abs(w.sphere - built.gen.lay.d / 2) < 1e-9
		and math.abs(w.mass - built.gen.lay.mass) < 1e-9 and w.physmat == "jeeptire"
		and sd and sd.enabled == true and math.abs(sd.radius - w.sphere) < 1e-9 and sd.mass == w.mass and sd.isrenderoffset == 0
		and w.EntityMods.SmarterSuspensionWheel and w.EntityMods.SmarterSuspensionWheel.generated
end
ok(sizes, "spawned wheels: stock props, sphere physics of the layout's radius and mass, tyre grip, Make Spherical's dupe data")
local nearest, gapBest
for m, d in pairs(MODELS) do
	local gap = math.abs(math.log(d / built.gen.lay.d))
	if not gapBest or gap < gapBest then nearest, gapBest = m, gap end
end
ok(built.gen.model == nearest, ("the look: the stock tyre nearest %.1f across (%s)"):format(built.gen.lay.d, tostring(built.gen.model)))
loads = 0
SS.WheelModel(34)
ok(loads == 1, "picking a tyre loads that one from disk, not all of them: " .. loads)
-- a dupe pasted without Make Spherical: this addon's own modifier makes the sphere again from the stored data
local paste = ents.Create("prop_physics")
paste:SetModel("models/props_phx/normal_tire.mdl")
duplicator.EntityModifiers.MakeSphericalCollisions(nil, paste, created[1].EntityMods.MakeSphericalCollisions)
ok(paste.sphere == created[1].sphere and paste.mass == created[1].mass, "dupe data alone rebuilds the sphere and mass")
-- with Make Spherical installed, its own function makes the sphere
local usedTheirs = false
MakeSpherical = { ApplySphericalCollisions = function(_, e, data) usedTheirs = data.radius > 0 e.sphere = data.radius end }
SS.MakeSpherical(ents.Create("prop_physics"), 20, 50)
MakeSpherical = false
ok(usedTheirs, "when Make Spherical is installed, its own function makes the sphere")
ok(handed and handed.wheels == handed.opts.spawned and #handed.opts.spawned == 2 * built.gen.lay.n and handed.opts.frame,
	"the build gets the spawned wheels (for its undo and cleanup) and the hull's frame")

-- deploying again replaces the generated wheels already on this baseplate (constrained to it), and only those
local old = created[1]
local mine = prop(50, Vector(0, 0, 0), 5, 5, 5) -- an ordinary prop, not marked as generated
local con = { Ent1 = base, Ent2 = old, Type = "Elastic", IsValid = function() return true end }
local con2 = { Ent1 = base, Ent2 = mine, Type = "Weld", IsValid = function() return true end }
base.Constraints = { con, con2 }
created = {}
SS.BuildGenerated(ply, base, { gen_gap = 2, gen_row = 85 })
ok(old.removed and not mine.removed, "the old generated wheel goes, a prop welded to the hull stays")
ok(handed.opts.gone[1] == old and handed.opts.exclude[old], "the build waits for the old wheel to go and does not weigh it as hull")

ok(old.collides == false and old.notSolid, "the old wheel stops colliding at once (it only goes at the end of the frame)")

-- ACF links survive a redeploy: each new wheel goes to the gearboxes of the nearest old wheel on its side
local function box(name) return { name = name, got = {}, Link = function(self, w) self.got[#self.got + 1] = w return true end } end
local boxL, boxR = box("left"), box("right")
local n0 = built.gen.lay.n
local function oldWheel(slot, b)
	local w = prop(10, built.gen.wheels[slot].pos, 5, 5, 5)
	w.EntityMods = { SmarterSuspensionWheel = { generated = true } }
	w.ACF_Gearboxes = { [b] = true }
	return w
end
local oldL, oldR = oldWheel(1, boxL), oldWheel(n0 + 1, boxR)
base.Constraints = { { Ent1 = base, Ent2 = oldL, Type = "Elastic", IsValid = function() return true end },
	{ Ent1 = base, Ent2 = oldR, Type = "Elastic", IsValid = function() return true end } }
created = {}
local notes
SS.BuildGenerated(ply, base, { gen_gap = 2, gen_row = 85 }, function(p) notes = p.warnings end)
local sideOf = {}
for i, w in ipairs(created) do sideOf[w] = i <= n0 and "L" or "R" end
local right = #boxL.got == n0 and #boxR.got == n0
for _, w in ipairs(boxL.got) do right = right and sideOf[w] == "L" end
for _, w in ipairs(boxR.got) do right = right and sideOf[w] == "R" end
ok(right, ("redeploy keeps the ACF links: %d and %d new wheels linked to each side's gearbox"):format(#boxL.got, #boxR.got))
ok(notes and tostring(notes[1]):find("Kept the ACF links"), "the player is told the links were kept")

-- new wheels stay frozen: the player frees the vehicle when it is ready
created = {}
local done = false
base.Constraints = {}
SS.BuildGenerated(ply, base, { gen_gap = 2, gen_row = 85 }, function() done = true end)
local frozen = #created > 0
for _, w in ipairs(created) do frozen = frozen and w.motion == false end
ok(done and frozen, "the wheels are still frozen once the suspension stands")

-- building again: each new wheel looks like the old one nearest to it on its side
do
	table.Copy = table.Copy or function(t) local c = {} for k, v in pairs(t) do c[k] = type(v) == "table" and table.Copy(v) or v end return c end
	local old = created
	base.Constraints = {}
	for i, w in ipairs(old) do
		local side = w.pos.y > 0 and "R" or "L"
		w.look = { color = side, mode = 4, fx = 1, material = "models/" .. side, skin = 1, subs = { [1] = "rim" .. i } }
		w.EntityMods.colour = { Color = side, RenderMode = 4 }
		base.Constraints[i] = { Ent1 = w, Ent2 = base, Type = "Rope", Remove = function(s) s.removed = true end }
	end
	for _, n in ipairs({ #old / 2, 2 }) do -- the same number of wheels, then fewer
		created = {}
		SS.BuildGenerated(ply, base, { gen_gap = 2, gen_row = 85, gen_wheels = n })
		local same, dupes, rims = #created == 2 * n, true, {}
		for _, w in ipairs(created) do
			local side = w.pos.y > 0 and "R" or "L"
			same = same and w.look.color == side and w.look.mode == 4 and w.look.fx == 1 and w.look.material == "models/" .. side
			dupes = dupes and w.EntityMods.colour and w.EntityMods.colour.Color == side and w.EntityMods.colour ~= old[1].EntityMods.colour
			if w.look.subs[1] then rims[w.look.subs[1]] = true end
		end
		ok(same, ("%d a side: new wheels keep the colour, transparency and material of the old ones on their side"):format(n))
		ok(dupes, ("%d a side: and a dupe keeps it"):format(n))
		if n == #old / 2 then local c = 0 for _ in pairs(rims) do c = c + 1 end ok(c == #old, "each wheel takes after its own predecessor, " .. c) end
		for _, w in ipairs(old) do w.removed = nil end
	end
	base.Constraints = {}
end

-- a hull resting on the floor would put its wheels in the ground: the preview warns, deploying refuses
util.TraceLine = function(t)
	return { Hit = true, StartSolid = false, HitPos = Vector(t.start.x, t.start.y, base.pos.z - 25) } -- floor 25 under the centre
end
local low = SS.PlanGenerated(base, { gen_gap = 2, gen_row = 85 })
ok(low and low.warnings[1]:find("into the ground", 1, true), "preview warns the wheels would be in the ground: "
	.. tostring(low and low.warnings[1]))
created = {}
local p4, e4 = SS.BuildGenerated(ply, base, { gen_gap = 2, gen_row = 85 })
ok(p4 == nil and #created == 0 and e4:find("lift the hull", 1, true), "deploying refuses and says how to fix it")
util.TraceLine = function(t) return { Hit = true, HitPos = t.endpos - Vector(0, 0, 50) } end -- floor far below
ok(SS.PlanGenerated(base, { gen_gap = 2, gen_row = 85 }).gen.buried == 0, "a hull frozen in midair: nothing buried")
util.TraceLine = nil

-- the prop limit: 100 allowed, 95 used, so 2 x n new wheels do not fit and nothing is spawned
created = {}
local tight = { GetCount = function() return 95 end, AddCount = function() end, AddCleanup = function() end,
	LimitHit = function(self) self.hit = true end, IsValid = function() return true end }
base.Constraints = {}
local p2, e2 = SS.BuildGenerated(tight, base, { gen_gap = 2, gen_row = 85 })
ok(p2 == nil and #created == 0 and tight.hit and e2:find("prop limit", 1, true), "over the prop limit: refused, nothing made")
maxProps = -1
p2 = SS.BuildGenerated(tight, base, { gen_gap = 2, gen_row = 85 })
ok(p2 ~= nil, "sbox_maxprops below 0 means no limit")
maxProps = 100
hook.Run = function(name) if name == "PlayerCheckLimit" then return true end end
created = {}
p2 = SS.BuildGenerated(tight, base, { gen_gap = 2, gen_row = 85 })
ok(p2 ~= nil, "an admin mod that answers PlayerCheckLimit yes lifts the limit")
hook.Run = function() return nil end

-- a build that cannot plan takes its new wheels back
SS.Build = function() return nil, "planned to fail" end
created = {}
local p3, e3 = SS.BuildGenerated(ply, base, { gen_gap = 2, gen_row = 85 })
local allGone = #created > 0
for _, w in ipairs(created) do allGone = allGone and w.removed end
ok(p3 == nil and e3 == "planned to fail" and allGone, "a failed build removes the wheels it spawned")
SS.Build = realBuild

-- the full search on a bare baseplate: count, spacing and weight chosen too, and both the preview and the build use it
do
	local b = prop(1200, Vector(0, 0, 200), 90, 45, 3)
	local J = 0.0254 ^ 2 / 12 * 1200 -- a real plate's resistance to turning
	b.GetPhysicsObject().GetInertia = function() return Vector((90 ^ 2 + 36) * J, (180 ^ 2 + 36) * J, (180 ^ 2 + 90 ^ 2) * J) end
	local cfg = { advanced = 0, firmness = 50, axles = 1, travel_angle = 10, gen_height = 15, ride_offset = 5 }
	SS.TailorTries = 100 math.randomseed(5)
	local before = #created
	local fig, other = SS.TailorGenerated(b, cfg)
	ok(fig, "searches made wheels: " .. tostring(other))
	ok(#created == before, "searching spawns no wheels")
	if fig then
		local p, err = SS.PlanGenerated(b, cfg)
		ok(p and p.tailored, "the preview plans the found suspension: " .. tostring(err))
		print(("made wheels: %d a side, %.0f kg each, %d constraints, %.1f against %.1f deg/s"):format(p.gen.lay.n, p.stations[1].wheelMass, fig.constraints, fig.rate, other.rate))
		ok(fig.move < other.move, "steadier than ordinary springs on the same wheels")
		ok(#p.stations <= 10 and fig.constraints <= 50, "at most 11 physical props and 50 constraints")
		ok(p.gen.lay.height == 20, "hull height and ride height stay the player's, got " .. p.gen.lay.height)
		for i, st in ipairs(p.stations) do
			local d, A = st.springL - st.centerL, st.arms[1]
			local u = (st.arms[2] - A):GetNormalized()
			local r = st.centerL - A
			local path = u:Cross(r - u * r:Dot(u)):GetNormalized() -- which way the wheel moves on its two ropes
			local held = (st.constant * st.preload - (st.stop and st.stop.k * st.stop.p or 0)) * d:Dot(path) / d:Length() / path:Dot(p.up)
			ok(math.abs(held / st.load - 1) < 0.02, ("wheel %d carries its load at the height asked for: %.0f of %.0f"):format(i, held, st.load))
		end
		ok(p.gen.lay.n == 5, "automatic: five a side on the automatic row")
		ok(2 * p.gen.lay.half / (p.gen.lay.span * Lay.spreadFactor(5)) >= Lay.EASY - 1e-6, "which turns easily on the spot")
		cfg.gen_wheels = 3
		ok(not SS.PlanGenerated(b, cfg).tailored, "another wheel count hands back ordinary springs")
		cfg.gen_length = 120 SS.TailorTries = 20
		local f3 = SS.TailorGenerated(b, cfg)
		local p3 = SS.PlanGenerated(b, cfg)
		ok(f3 and cfg.gen_wheels == 3 and cfg.gen_length == 120 and #p3.stations == 6 and p3.tailored, "Wheels and Track length set by the player stay as they are")
	end
end

print(("generate test: %d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
