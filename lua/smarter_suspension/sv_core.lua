-- Smarter Suspension server core: reads the contraption, plans every wheel station and builds
-- the constraints. The tool (stools/smarter_suspension.lua) and the self-test both call into here.
--
-- Per wheel it builds the minimum native constraint set (all standard GMod types, so dupes paste
-- on servers without this addon):
--   1 AdvBallsocket, rotation-only: the axle bearing, the wheel may spin about its axle and nothing else.
--   2 rigid Ropes to far-away hull points: the wheel centre may only travel along the travel axis.
--   1 Elastic along the travel axis: the spring and damper, with preload.
--   (+1 Rope per optional bump stop / droop limit.)
-- The "axles" setting picks what holds the wheel's angle:
--   0 car: no bearing (a NoCollide instead); the builder's own steering/axle constraints hold the angle.
--   1 tank (default): the bearing above, every wheel spins on its own.
--   2 linked: the bearing, plus per side one AdvBallsocket with all rotation locked and free movement from each
--     wheel to a hub wheel (middle wheel if the side has an odd count, rearmost if even), so the whole side spins
--     together like a track while each wheel still travels on its own spring. Drive the hub wheel.
local SS = SmarterSuspension or {}
SmarterSuspension = SS
local SSMath = include("smarter_suspension/math.lua")
local SSMotion = include("smarter_suspension/motion.lua")
SS.Math = SSMath

local IsValid, Vector, Angle = IsValid, Vector, Angle
local math_cos, math_sin, math_rad, math_max, math_min, math_abs =
	math.cos, math.sin, math.rad, math.max, math.min, math.abs

SS.Defaults = {
	advanced = 1, firmness = 50, -- callers that pass no mode keep full control; the tool menu starts simple
	axles = 1, -- 0 car (no bearings), 1 tank (bearings), 2 linked (bearings + each side spins together)
	wheel_ratio = 0, -- 0 keeps the wheel masses; > 0 gives every wheel (hull mass / wheel count) / wheel_ratio on build
	frequency = 3, damping_ratio = 0.45, mode = 1, bias = 0, rdamping = 1,
	travel_angle = 0, auto_angle = 0, bump_height = 12, ride_offset = 0,
	arm_length = 1000, spring_length = 100, radius = 0, flip_front = 0, swap_axes = 0, nocollide = 1,
	up_limit = 0, cap_com = 0, droop_limit = 0,
	override_constant = 0, override_damping = 0, override_preload = -1,
}

local AXES = {
	Vector(1, 0, 0), Vector(-1, 0, 0), Vector(0, 1, 0),
	Vector(0, -1, 0), Vector(0, 0, 1), Vector(0, 0, -1),
}

local function localDir(ent, worldDir)
	return ent:WorldToLocal(ent:GetPos() + worldDir)
end

local function worldDir(ent, localVec)
	return ent:LocalToWorld(localVec) - ent:GetPos()
end

local function nearestAxis(v)
	local best, bestDot = AXES[1], -math.huge
	for _, a in ipairs(AXES) do
		local d = a:Dot(v)
		if d > bestDot then best, bestDot = a, d end
	end
	return Vector(best)
end

-- Wheel centre in its own physics space (mass centre: symmetric wheels spin true about it).
local function wheelCenterLocal(wheel)
	return wheel:GetPhysicsObject():GetMassCenter()
end

local function wheelRadius(wheel)
	local size = wheel:OBBMaxs() - wheel:OBBMins()
	return math_max(size.x, size.y, size.z) * 0.5
end

-- Wheel rows run front to back, so along the forward axis the wheels take more distinct
-- positions (3 per side) than across it (2 sides). Ties (4 wheels) go to the longer spread.
local function axisScore(centersL, a)
	local vals, mean, var = {}, 0, 0
	for i, c in ipairs(centersL) do vals[i] = c:Dot(a) mean = mean + vals[i] end
	mean = mean / #vals
	for _, v in ipairs(vals) do var = var + (v - mean) ^ 2 end
	table.sort(vals)
	local distinct = 1
	for i = 2, #vals do
		if vals[i] - vals[i - 1] > 4 then distinct = distinct + 1 end
	end
	return distinct, var
end

-- Base-local frame snapped to the baseplate's own axes: up is the axis closest to world up,
-- forward is the in-plane axis the wheel rows run along (see axisScore).
function SS.Frame(base, centersL, flip, swap)
	local up = nearestAxis(localDir(base, Vector(0, 0, 1)))
	local candidates = {}
	for _, a in ipairs(AXES) do
		if math_abs(a:Dot(up)) < 0.5 and a.x + a.y + a.z > 0 then candidates[#candidates + 1] = a end
	end
	local a, b = candidates[1], candidates[2]
	local da, va = axisScore(centersL, a)
	local db, vb = axisScore(centersL, b)
	local forward = (db > da or (db == da and vb > va)) and b or a
	if swap then forward = (forward == a) and b or a end
	forward = Vector(forward)
	if flip then forward = -forward end
	return forward, up, forward:Cross(up)
end

-- A joint that lets what is behind it turn about the hull's up axis (a physical turret): an Axis whose axis is within
-- 45 degrees of upW, a Ballsocket, or an AdvBallsocket free over 20 degrees or more about world z (its limits are on
-- the world axes it was made in, and turrets are made upright). Returns the pivot in world space, or nil.
local function yawPivot(con, upW)
	local t = con.Type
	if t ~= "Axis" and t ~= "Ballsocket" and t ~= "AdvBallsocket" then return nil end
	local e1, e2 = con.Ent1, con.Ent2
	local l2 = con.LPos2 or con.LPos
	local p1 = IsValid(e1) and not e1:IsWorld() and isvector(con.LPos1) and e1:LocalToWorld(con.LPos1) or nil
	local p2 = IsValid(e2) and not e2:IsWorld() and isvector(l2) and e2:LocalToWorld(l2) or nil
	if t == "Axis" then
		if not (p1 and p2) then return nil end
		local d = p2 - p1
		if d:Length() < 0.5 or math.abs(d:GetNormalized():Dot(upW)) < 0.7 then return nil end
		return p1
	elseif t == "AdvBallsocket" and (tonumber(con.zmax) or 0) - (tonumber(con.zmin) or 0) < 20 then
		return nil
	end
	return p1 or p2
end
SS.YawPivot = yawPivot

-- Mass and moments of inertia (about the world axes rollW and pitchW through comW) of the bodies held rigidly to the
-- base: what the springs shake when the hull rattles on them. Each body's own inertia (principal, in its local axes)
-- plus its mass times its distance from the axis.
function SS.HullInertia(rigid, comW, rollW, pitchW)
	local M, Ir, Ip = 0, 0, 0
	for _, b in ipairs(rigid) do
		local po, m, d = b[1], b[2], b[3] - comW
		-- GetInertia is in kg m^2 (measured: ss_stiffprobe.lua); positions are in units (inches)
		local I = (po.GetInertia and po:GetInertia() or Vector(0, 0, 0)) * (1 / 0.0254) ^ 2
		local function about(a)
			local own
			if po.GetAngles then
				local ang = po:GetAngles()
				local ex, ey, ez = ang:Forward(), -ang:Right(), ang:Up()
				own = I.x * a:Dot(ex) ^ 2 + I.y * a:Dot(ey) ^ 2 + I.z * a:Dot(ez) ^ 2
			else
				own = (I.x + I.y + I.z) / 3
			end
			return own + m * (d:Dot(d) - d:Dot(a) ^ 2)
		end
		M, Ir, Ip = M + m, Ir + about(rollW), Ip + about(pitchW)
	end
	return M, Ir, Ip
end

-- Everything physically constrained to the baseplate, stopping at the wheels (unsprung) and skipping parented props
-- (they add no physics mass). No-collides are not physical links. With upW (the hull's up, world space), parts behind a
-- yaw joint (a physical turret and its gun) count at the centre of their swing circle, on the joint's vertical axis:
-- the hull is built level for the turret's average position and tilts the same small amount whichever way it turns.
-- Returns mass, centre of mass (world), parts, parented and { swing = worst-case turret moment (kg x units, every
-- group swung the same way), groups = yaw groups that swing, hull = set of the physical bodies other than the base }.
function SS.CollectSprung(base, wheelSet, upW)
	local FIXED = {}
	local assigned, childSeen = { [base] = FIXED }, { [base] = true }
	local fixedQ, groupQ, groups = { base }, {}, {}
	local mass, moment, parts, parented = 0, Vector(0, 0, 0), 0, 0
	local hull, rigid = {}, {}
	local function countChildren(ent)
		for _, child in ipairs(ent:GetChildren()) do
			if not childSeen[child] then
				childSeen[child] = true
				parented = parented + 1
				countChildren(child)
			end
		end
	end
	while #fixedQ > 0 or #groupQ > 0 do
		-- everything held rigidly to the base first, so a part also welded to the hull is never taken for a turret part
		local ent, grp
		if #fixedQ > 0 then
			ent, grp = table.remove(fixedQ), FIXED
		else
			local item = table.remove(groupQ)
			if assigned[item[1]] == nil then assigned[item[1]] = item[2] end
			if assigned[item[1]] == item[2] then ent, grp = item[1], item[2] end
		end
		if ent then
			countChildren(ent)
			if IsValid(ent:GetParent()) then
				if not childSeen[ent] then childSeen[ent], parented = true, parented + 1 end
			else
				if ent ~= base then hull[ent] = true end
				for i = 0, ent:GetPhysicsObjectCount() - 1 do
					local phys = ent:GetPhysicsObjectNum(i)
					if IsValid(phys) then
						local m = phys:GetMass()
						local c = phys:LocalToWorld(phys:GetMassCenter())
						if grp == FIXED then rigid[#rigid + 1] = { phys, m, c } end
						if grp ~= FIXED then
							local onAxis = grp.pivot + upW * (c - grp.pivot):Dot(upW)
							grp.moment = grp.moment + (c - onAxis) * m
							c = onAxis
						end
						mass = mass + m
						moment = moment + c * m
					end
				end
				parts = parts + 1
			end
			-- Read the constraint entities directly (constraint.GetTable deep-copies every table,
			-- which adds up when the preview re-plans a large contraption).
			for _, con in pairs(ent.Constraints or {}) do
				if IsValid(con) and con.Type ~= "NoCollide" then
					local pivot = upW and grp == FIXED and yawPivot(con, upW)
					for i = 1, 4 do
						local other = con["Ent" .. i]
						if IsValid(other) and not other:IsWorld() and not wheelSet[other] and assigned[other] == nil then
							if pivot then
								local g = { pivot = pivot, moment = Vector(0, 0, 0) }
								groups[#groups + 1] = g
								groupQ[#groupQ + 1] = { other, g }
							elseif grp == FIXED then
								assigned[other] = FIXED
								fixedQ[#fixedQ + 1] = other
							else
								assigned[other] = grp
								groupQ[#groupQ + 1] = { other, grp }
							end
						end
					end
				end
			end
		end
	end
	local swing, used = 0, 0
	for _, g in ipairs(groups) do
		local s = g.moment:Length()
		if s > 0.5 then swing, used = swing + s, used + 1 end
	end
	return mass, moment / math_max(mass, 1e-6), parts, parented, { swing = swing, groups = used, hull = hull, rigid = rigid }
end

-- Every numeric setting comes in through num(). Players type the tool's convars and scripts pass anything, so a value that
-- is not finite becomes the default and the rest is clamped. Each range holds its menu slider with room to spare.
local BOUNDS = {
	advanced = { 0, 1 }, flip_front = { 0, 1 }, swap_axes = { 0, 1 }, nocollide = { 0, 1 }, cap_com = { 0, 1 },
	auto_angle = { 0, 1 }, axles = { 0, 2 }, mode = { 1, 2 },
	firmness = { 0, 100 }, ride_offset = { -100, 100 }, travel_angle = { -45, 45 }, wheel_ratio = { 0, 100 },
	frequency = { 0.1, 20 }, damping_ratio = { 0, 5 }, rdamping = { 0, 10 }, bias = { -1, 1 }, bump_height = { 0, 200 },
	radius = { 0, 1000 }, arm_length = { 50, 10000 }, spring_length = { 10, 5000 }, up_limit = { 0, 1000 },
	droop_limit = { 0, 1000 }, override_damping = { 0, 1e6 }, override_preload = { -1, 1000 },
	override_constant = { 0, 5e6, off = 1 }, -- below 1 is "off": a near-zero spring would ask for an endless preload
}
local function num(cfg, key)
	local v = tonumber(cfg[key])
	if not v or v ~= v or v == math.huge or v == -math.huge then return SS.Defaults[key] end
	local b = BOUNDS[key]
	if not b then return v end
	if b.off and v < b.off then return 0 end
	return math_max(b[1], math_min(b[2], v))
end

-- Automatic unless the player opens it. Every setting of the advanced menu is a dropdown (a "knob"): closed, the tool
-- works it out (the same values as the simple menu); open, the player's value is used. cfg.manual lists the open
-- knobs ("frequency bias ..."); the simple menu (advanced = 0) opens none. Firmness, ride_offset, travel_angle,
-- wheel_ratio and axles are always the player's. Frequency and bias are solved per vehicle in SS.Plan, the spring length grows to fit
-- its preload. Callers that send advanced = 1 and no manual list (old scripts) keep every value as given.
SS.TuneCache, SS.TuneCacheSize = {}, 0 -- solved frequency and bias per vehicle geometry + firmness
SS.Knobs = {
	{ "frequency" }, { "damping_ratio", auto = { damping_ratio = SSMotion.SIMPLE.zeta } },
	{ "rdamping", auto = { rdamping = 1 } }, { "bias" }, { "equal_stiffness", auto = { mode = 1 } },
	{ "bump_angle", auto = { auto_angle = 0 }, open = { auto_angle = 1 } },
	{ "radius", auto = { radius = 0 } }, { "arm_length", auto = { arm_length = 1000 } }, { "spring_length" },
	{ "bump_stop", auto = { up_limit = 0, cap_com = 0 } }, { "droop", auto = { droop_limit = 0 } },
	{ "override_constant", auto = { override_constant = 0 } }, { "override_damping", auto = { override_damping = 0 } },
	{ "override_preload", auto = { override_preload = -1 } },
	{ "direction", auto = { flip_front = 0, swap_axes = 0 } }, { "nocollide", auto = { nocollide = 1 } },
}
-- Returns the settings to build with and the set of automatic knobs (nil: every value as given).
function SS.Effective(cfg)
	local advanced = num(cfg, "advanced") ~= 0
	if advanced and type(cfg.manual) ~= "string" then return cfg, nil end
	local open = {}
	if advanced then for k in cfg.manual:gmatch("[%w_]+") do open[k] = true end end
	local out, auto = {}, {}
	for k, v in pairs(cfg) do out[k] = v end
	for _, knob in ipairs(SS.Knobs) do
		local name = knob[1]
		local set = open[name] and knob.open or not open[name] and knob.auto
		if not open[name] then auto[name] = true end
		for k, v in pairs(set or {}) do out[k] = v end
	end
	return out, auto
end

-- Builds the full plan without touching anything. Returns plan or nil, reason.
-- Degrees between a wheel's own rolling axis and the axle line (nil if it has no clear axis).
-- The rolling axis is the principal axis whose moment of inertia stands out from the other two
-- (the symmetry axis of a disc, tyre or cylinder). A wheel that is off the axle fights the bearing
-- as soon as it is driven, while looking perfectly calm at rest.
local function axisError(wheel, axleW)
	local ok, deg = pcall(function()
		local I = wheel:GetPhysicsObject():GetInertia()
		local m = { I.x, I.y, I.z }
		local best, bestGap = nil, 0
		for i = 1, 3 do
			local a, b = m[i % 3 + 1], m[(i + 1) % 3 + 1]
			local gap = math.abs(m[i] - (a + b) / 2) / math.max(m[i], (a + b) / 2, 1e-6)
			if math.abs(a - b) / math.max(a, b, 1e-6) < 0.15 and gap > bestGap then best, bestGap = i, gap end
		end
		if not best or bestGap < 0.15 then return nil end
		local local_axis = best == 1 and Vector(1, 0, 0) or (best == 2 and Vector(0, 1, 0) or Vector(0, 0, 1))
		local axisW = wheel:LocalToWorld(local_axis) - wheel:GetPos()
		return math.deg(math.acos(math.min(1, math.abs(axisW:GetNormalized():Dot(axleW)))))
	end)
	return ok and deg or nil
end

-- Wheel pairs whose bounding spheres touch, with 1 unit to spare for suspension travel, as index pairs { {i, j}, ... }.
-- Touching wheels push each other apart. With vertical travel the arms take that push; with an angled travel axis a
-- sin(angle) share of it lands on the springs, unloading the front wheels and loading the rear (measured natively, on
-- 95-unit discs 80 apart at 20 degrees: 1.2 degrees tail-down, level once the wheels were no-collided; selftest
-- ss_drifttest.lua). So the build no-collides them.
function SS.Touching(centers, radii)
	local out = {}
	for i = 1, #centers do
		for j = i + 1, #centers do
			if (centers[i] - centers[j]):Length() < radii[i] + radii[j] + 1 then out[#out + 1] = { i, j } end
		end
	end
	return out
end

-- Linked wheels: splits the wheels into left and right by their side offset ys and, per side, picks the hub wheel
-- the others link to: the middle wheel when the side has an odd count, the rearmost (lowest xs) when even. Wheels
-- within 5% of the track width of the centre line belong to neither side. Returns links { {wheel, hub}, ... } and
-- hubs { hub, ... } as indices into xs/ys.
function SS.Links(xs, ys)
	local ymin, ymax = math.huge, -math.huge
	for _, y in ipairs(ys) do ymin, ymax = math_min(ymin, y), math_max(ymax, y) end
	local mid, eps = (ymin + ymax) / 2, math_max(1, 0.05 * (ymax - ymin))
	local sides = { {}, {} }
	for i, y in ipairs(ys) do
		if y > mid + eps then sides[1][#sides[1] + 1] = i elseif y < mid - eps then sides[2][#sides[2] + 1] = i end
	end
	local links, hubs = {}, {}
	for _, s in ipairs(sides) do
		if #s > 0 then
			table.sort(s, function(a, b) return xs[a] > xs[b] end) -- front to back
			local hub = (#s % 2 == 1) and s[(#s + 1) / 2] or s[#s]
			hubs[#hubs + 1] = hub
			for _, i in ipairs(s) do
				if i ~= hub then links[#links + 1] = { i, hub } end
			end
		end
	end
	return links, hubs
end

-- Constraints that mount a wheel on the hull (an axle, a weld, an old spring or arm pivot). Ropes, winches and pulleys
-- are left alone: they cannot hold a wheel in place, and they may be a track or a tow line.
SS.MountTypes = { Axis = true, Ballsocket = true, AdvBallsocket = true, Weld = true, Slider = true, Elastic = true,
	Hydraulic = true, Muscle = true, Motor = true }
-- How many mounts the wheel has on hull parts other than the base (a side plate welded to the hull, an old physical
-- arm). A build replaces them along with the base links: left on, they would hold the wheel rigidly to the hull.
local function hullMounts(wheel, base, hull)
	local n = 0
	for _, con in pairs(wheel.Constraints or {}) do
		if IsValid(con) and SS.MountTypes[con.Type] then
			local other = con.Ent1 == wheel and con.Ent2 or con.Ent1
			if other ~= base and hull[other] then n = n + 1 end
		end
	end
	return n
end

function SS.Plan(base, wheels, cfg)
	local auto
	cfg, auto = SS.Effective(cfg or {})
	local solveF, solveB = auto and auto.frequency, auto and auto.bias
	if not IsValid(base) or not IsValid(base:GetPhysicsObject()) then return nil, "Select a baseplate (right click)." end
	if IsValid(base:GetParent()) then return nil, "The baseplate is parented; pick the physical baseplate." end
	local list, wheelSet = {}, {}
	for _, w in ipairs(wheels) do
		if IsValid(w) and w ~= base and not wheelSet[w] and IsValid(w:GetPhysicsObject()) then
			if IsValid(w:GetParent()) then return nil, "A selected wheel is parented: " .. tostring(w) end
			wheelSet[w] = true
			list[#list + 1] = w
		end
	end
	if #list < 2 then return nil, "Select at least two wheels (left click)." end

	local centersL = {}
	for i, w in ipairs(list) do
		centersL[i] = base:WorldToLocal(w:GetPhysicsObject():LocalToWorld(wheelCenterLocal(w)))
	end
	local fwd, up, right = SS.Frame(base, centersL, num(cfg, "flip_front") ~= 0, num(cfg, "swap_axes") ~= 0)
	local mass, comW, parts, parented, body = SS.CollectSprung(base, wheelSet, worldDir(base, up):GetNormalized())
	local comL = base:WorldToLocal(comW)
	local swing = body.swing
	local gravity = math_max(1, -physenv.GetGravity().z)
	-- Wheel masses the build will use: as they are, or (wheel_ratio > 0) the same on every wheel, the hull's weight per
	-- wheel divided by the ratio. The plan, damping cap and HUD all use these, so the preview matches what is built.
	local wheelRatio = math_max(0, num(cfg, "wheel_ratio"))
	local wheelMasses = {}
	for i, w in ipairs(list) do
		wheelMasses[i] = wheelRatio > 0 and math_max(1, math_min(50000, mass / #list / wheelRatio))
			or w:GetPhysicsObject():GetMass()
	end

	local radiusSetting = num(cfg, "radius")
	local radii, radiusSum = {}, 0
	for i, w in ipairs(list) do
		radii[i] = radiusSetting > 0 and radiusSetting or wheelRadius(w)
		radiusSum = radiusSum + radii[i]
	end
	local angle = num(cfg, "travel_angle")
	if num(cfg, "auto_angle") ~= 0 then angle = SSMath.bumpAngle(radiusSum / #list, num(cfg, "bump_height")) end
	angle = math_max(-45, math_min(45, angle))

	local xs, ys = {}, {}
	for i, c in ipairs(centersL) do
		local d = c - comL
		xs[i], ys[i] = d:Dot(fwd), d:Dot(right)
	end
	local frequency, firmLimited = math_max(0.1, num(cfg, "frequency")), false
	if solveF or solveB then
		-- the frequency that gives the chosen hard-turn lean on this vehicle's own geometry, and the firmest rear
		-- that costs no ride (motion.lua M.simpleTune), each unless the player set it; cached, since the tool re-plans
		-- every 0.4 s while held
		local tick = (engine and engine.TickInterval and engine.TickInterval()) or (1 / 66)
		local fixF, fixB = not solveF and frequency or nil, not solveB and num(cfg, "bias") or nil
		local zs, wms, key = {}, {}, { ("%.0f|%.0f|%g|%.3f|%g|%g|%s|%s"):format(mass, swing, num(cfg, "firmness"), tick,
			num(cfg, "damping_ratio"), num(cfg, "mode"), tostring(fixF), tostring(fixB)) }
		for i, w in ipairs(list) do
			zs[i], wms[i] = (centersL[i] - comL):Dot(up), wheelMasses[i]
			key[#key + 1] = ("%.0f,%.0f,%.0f,%.0f,%.0f"):format(xs[i], ys[i], zs[i], radii[i], wms[i])
		end
		key = table.concat(key, ";")
		local hit = SS.TuneCache[key]
		if not hit then
			local function build(f, b)
				local p = SSMath.plan({ xs = xs, ys = ys, sprungMass = mass, gravity = gravity, frequency = f,
					dampingRatio = num(cfg, "damping_ratio"), mode = num(cfg, "mode"), bias = b, travelAngle = 0, rideOffset = 0,
					overrideConstant = 0, overrideDamping = 0, overridePreload = -1, kMax = SS.SpringMax * SS.MaxSprings() })
				local veh = { mass = mass, h = 0, swing = swing, stations = {} }
				for i, s in ipairs(p.stations) do
					veh.stations[i] = { x = xs[i], y = ys[i], z = zs[i], r = radii[i], k = s.constant, m = s.mass, wm = wms[i],
						c = math_min(s.damping, 0.62 * wms[i] / math_max(tick, 1e-4)) }
				end
				return veh
			end
			local f, b = SSMotion.simpleTune(build, num(cfg, "firmness"), fixF, fixB)
			hit = { f = f, b = b }
			SS.TuneCacheSize = SS.TuneCacheSize + 1
			if SS.TuneCacheSize > 64 then SS.TuneCache, SS.TuneCacheSize = {}, 1 end
			SS.TuneCache[key] = hit
		end
		frequency, cfg.bias = hit.f, hit.b
		firmLimited = solveF and frequency >= SSMotion.SIMPLE.fmax - 1e-6 and num(cfg, "firmness") > 0
	end
	local result = SSMath.plan({
		xs = xs, ys = ys, sprungMass = mass, gravity = gravity,
		frequency = frequency, dampingRatio = num(cfg, "damping_ratio"),
		mode = num(cfg, "mode"), bias = num(cfg, "bias"), travelAngle = angle,
		rideOffset = num(cfg, "ride_offset"),
		overrideConstant = num(cfg, "override_constant"), overrideDamping = num(cfg, "override_damping"),
		overridePreload = num(cfg, "override_preload"), kMax = SS.SpringMax * SS.MaxSprings(),
	})

	-- the rigid hull's own mass and inertia, for the physics-step stability check after the stations are made
	local rigidM, Iroll, Ipitch = SS.HullInertia(body.rigid, comW, worldDir(base, fwd):GetNormalized(),
		worldDir(base, right):GetNormalized())
	local tickDt = (engine and engine.TickInterval and engine.TickInterval()) or (1 / 66)

	local cosA, sinA = math_cos(math_rad(angle)), math_sin(math_rad(angle))
	-- Travel axis tilts backwards as the wheel rises; e1 is the arm direction in the plane
	-- perpendicular to it.
	local travelL = up * cosA - fwd * sinA
	local armL = fwd * cosA + up * sinA
	local baseComL = base:GetPhysicsObject():GetMassCenter()

	local plan = {
		base = base, wheels = list, forward = fwd, up = up, right = right, angle = angle,
		comL = comL, baseComL = baseComL, mass = mass, parts = parts, parented = parented, swing = swing,
		turrets = body.groups, hull = body.hull, inertia = { rigidM, Iroll, Ipitch },
		gravity = gravity, unsupported = result.unsupported, warnings = {}, stations = {}, simple = auto ~= nil, auto = auto,
		frequency = frequency, bias = num(cfg, "bias"),
		travelL = travelL, armL = armL, wheelRatio = wheelRatio,
		armLength = math_max(50, num(cfg, "arm_length")),
		springLength = math_max(10, num(cfg, "spring_length")),
		rdamping = math_max(0, num(cfg, "rdamping")),
		nocollide = num(cfg, "nocollide") ~= 0,
		axles = math_max(0, math_min(2, math.floor(num(cfg, "axles") + 0.5))),
	}
	if plan.axles == 0 then
		plan.warnings[#plan.warnings + 1] = "No axle bearings (car wheels): only your own constraints (steering, axles) hold each wheel's angle. Without them the wheels flop over."
	elseif plan.axles == 2 then
		plan.links, plan.hubs = SS.Links(xs, ys)
		local loose = #list - #plan.links - #plan.hubs
		if loose > 0 then
			plan.warnings[#plan.warnings + 1] = ("%d wheel(s) sit on the centre line and are not linked to either side."):format(loose)
		end
	end
	-- touching wheels (a linked pair with no-collide already has it on its link)
	local linked = {}
	if plan.nocollide then
		for _, l in ipairs(plan.links or {}) do linked[math_min(l[1], l[2]) .. ":" .. math_max(l[1], l[2])] = true end
	end
	plan.touching = {}
	for _, pr in ipairs(SS.Touching(centersL, radii)) do
		if not linked[pr[1] .. ":" .. pr[2]] then plan.touching[#plan.touching + 1] = pr end
	end
	if #plan.touching > 0 and not plan.nocollide then
		plan.warnings[#plan.warnings + 1] = ("%d pair(s) of wheels touch each other: they push apart, and with a travel angle "
			.. "that tilts the hull. Turn on No-collide."):format(#plan.touching)
	end
	if result.unsupported then
		plan.warnings[#plan.warnings + 1] = "Centre of mass is outside the wheels: some wheels would lift."
	end

	local upLimit = num(cfg, "up_limit")
	local droop = num(cfg, "droop_limit")
	local wheelMassSum, offAxis, worstAxis, capped = 0, 0, 0, 0
	local cappedMass, cappedShare = math.huge, 1 -- lightest capped wheel (kg) and the smallest share of the wanted damping it got
	local preloadTight = false
	local axleW = (base:LocalToWorld(right) - base:GetPos()):GetNormalized()
	for i, w in ipairs(list) do
		local s = result.stations[i]
		local axisErr = axisError(w, axleW)
		if axisErr and axisErr > 6 then
			offAxis = offAxis + 1
			worstAxis = math_max(worstAxis, axisErr)
		end
		local wm = wheelMasses[i]
		wheelMassSum = wheelMassSum + wm
		-- Stability cap: a damper pushes the wheel by c * velocity every physics tick. Measured natively, an 88 kg
		-- wheel shakes violently once c * tick / wheel mass passes about 0.8 (0.54 and 0.69 were fine), so keep 0.62.
		if num(cfg, "override_damping") <= 0 then
			local tick = (engine and engine.TickInterval and engine.TickInterval()) or (1 / 66)
			local cmax = 0.62 * wm / math_max(tick, 1e-4)
			if s.damping > cmax then
				cappedShare = math_min(cappedShare, cmax / s.damping)
				s.zeta = s.zeta * cmax / s.damping
				s.damping = cmax
				capped = capped + 1
				cappedMass = math_min(cappedMass, wm)
			end
		end
		local limit = upLimit > 0 and upLimit or nil
		if num(cfg, "cap_com") ~= 0 then
			local cap = (baseComL - centersL[i]):Dot(up) / math_max(cosA, 0.2)
			if cap <= 0.5 then
				plan.warnings[#plan.warnings + 1] = "A wheel centre is already at/above the baseplate mass centre; cap skipped."
			else
				limit = limit and math_min(limit, cap) or cap
			end
		end
		-- a very soft hand-set spring on a heavy hull asks for a preload longer than any map: stop at 10000 units
		s.preload = math_min(s.preload, 10000)
		plan.stations[i] = {
			wheel = w, centerL = centersL[i], radius = radii[i], wheelMass = wm,
			ratio = s.mass / math_max(wm, 1e-6),
			load = s.load, massShare = s.mass, constant = s.constant, damping = s.damping, springs = SS.SpringCount(s.constant),
			preload = s.preload, frequency = s.frequency, zeta = s.zeta,
			upLimit = limit, droopLimit = droop > 0 and droop or nil,
		}
		if auto and auto.spring_length then
			-- an automatic spring length grows to keep the preload under 70% of it
			plan.springLength = math_max(plan.springLength, math.ceil(s.preload / 0.7))
		elseif s.preload > plan.springLength * 0.8 then
			preloadTight = true
		end
	end
	plan.wheelMass = wheelMassSum
	if preloadTight then
		plan.warnings[#plan.warnings + 1] = "Preload is close to the spring length, so the spring has little room to move: raise Spring length."
	end
	-- Physics-step stability (SSMath.stepCheck): a light hull on stiff, well damped springs can rattle itself apart.
	-- Automatic values are brought back under the limit (damping first); values the player set are kept and warned about.
	local function stepState()
		local st = {}
		for i, p in ipairs(plan.stations) do st[i] = { p.constant, p.damping } end
		return st
	end
	local q, qMode = SSMath.stepCheck(stepState(), xs, ys, wheelMasses, rigidM, Iroll, Ipitch, tickDt)
	plan.stepQ, plan.stepMode = q, qMode
	if q > SSMath.STEP_Q then
		local ownK, ownC = num(cfg, "override_constant") > 0, num(cfg, "override_damping") > 0
		if ownK or ownC then
			plan.warnings[#plan.warnings + 1] = ("Too stiff for one physics step on this hull (%s): it may rattle. Lower Spring constant or Damping."):format(qMode)
		else
			local sk, sd = SSMath.stabilize(stepState(), xs, ys, wheelMasses, rigidM, Iroll, Ipitch, tickDt)
			local cosT = math_max(cosA, 0.2)
			local ride = num(cfg, "ride_offset") / cosT
			for _, p in ipairs(plan.stations) do
				p.constant, p.damping = p.constant * sk, p.damping * sd
				p.springs = SS.SpringCount(p.constant)
				if num(cfg, "override_preload") < 0 then p.preload = (p.preload - ride) / sk + ride end
				p.frequency = math.sqrt(p.constant / math_max(p.massShare, 1e-6)) / (2 * math.pi)
				p.zeta = p.damping / (2 * math.sqrt(p.constant * math_max(p.massShare, 1e-6)))
				if auto and auto.spring_length then plan.springLength = math_max(plan.springLength, math.ceil(p.preload / 0.7)) end
			end
			if sk < 1 then plan.frequency = plan.frequency * math.sqrt(sk) end
			plan.stepScale = { sk, sd }
			plan.stepQ = SSMath.stepCheck(stepState(), xs, ys, wheelMasses, rigidM, Iroll, Ipitch, tickDt)
			plan.warnings[#plan.warnings + 1] = sk < 1
				and ("Softened to %.1f Hz to stay stable: the hull is light for these springs (%s). More weight on the baseplate allows firmer."):format(plan.frequency, qMode)
				or ("Damping eased to stay stable: the hull is light for these springs (%s). More weight on the baseplate allows more."):format(qMode)
		end
	end
	if firmLimited then
		plan.warnings[#plan.warnings + 1] = ("Firmness is at its limit for this build (%g Hz): the weight is high for how far apart the wheels are. Wider-set wheels or a lower hull make it flatter."):format(SSMotion.SIMPLE.fmax)
	end
	if result.limited then
		plan.springLimited = true
		plan.warnings[#plan.warnings + 1] = ("Springs at GMod's limit (%d of 50000 a wheel): this build is softer than asked. More wheels or less weight make it firmer."):format(SS.MaxSprings())
	end
	if capped > 0 then
		-- Why: a damper pushes a wheel by (damping x speed) every physics tick; past about 0.62 x the wheel's mass per
		-- tick that push overshoots and the wheel shakes. So wheels that are light for their share of the hull cannot take
		-- the full damping. Only name controls the open menu has: the Wheel mass slider is in both.
		local fix
		if wheelRatio > 0 then
			fix = "Lower the Wheel mass slider (heavier wheels) or soften Firmness."
		elseif mass / #list / 2 > cappedMass * 1.2 then -- the slider at 2 would add mass to the lightest wheel
			fix = "Set the Wheel mass slider above 0 (about 2 to start) and Build will give every wheel more mass, or use heavier wheels."
		else
			fix = "Use heavier wheels, or soften Firmness."
		end
		plan.warnings[#plan.warnings + 1] = ("%d wheel(s) can only take %.0f%% of the damping this build wants: the lightest, %.0f kg, would shake with more. The ride is a little bouncier than planned. %s")
			:format(capped, cappedShare * 100, cappedMass, fix)
	end
	if offAxis > 0 and plan.axles > 0 then
		plan.warnings[#plan.warnings + 1] = ("%d wheel(s) roll about an axis up to %.0f deg off the axle line: they will fight the bearing when driven. Re-angle them."):format(offAxis, worstAxis)
	end

	local ratio = (mass / #list) / math_max(wheelMassSum / #list, 1e-6)
	plan.ratio = ratio
	if ratio < 1 then
		plan.warnings[#plan.warnings + 1] = ("Wheels outweigh their share of hull (%.1f:1): steady, but bumps shove the hull. Raise the Wheel mass slider to 1 or more, or use lighter wheels."):format(ratio)
	elseif ratio > 5 then
		plan.warnings[#plan.warnings + 1] = ("Wheels are very light for this hull (%.1f:1): they may chatter or bounce. Set the Wheel mass slider to about 2, or use heavier wheels."):format(ratio)
	end

	-- Whole-vehicle tip-over from the real geometry (any wheel size or placement): how hard a sideways or fore-aft push
	-- must be to roll it over its outer wheels. Wheels grip at about 1 g, so below that a hard turn or a jolt can flip it.
	if plan.axles > 0 then
		local mounts = 0
		for _, w in ipairs(list) do mounts = mounts + hullMounts(w, base, plan.hull) end
		if mounts > 0 then
			plan.hullMounts = mounts
			plan.warnings[#plan.warnings + 1] = ("Build replaces %d wheel mount%s on other hull parts (old axles or arms)."):format(
				mounts, mounts == 1 and "" or "s")
		end
	end

	local veh = { mass = mass, wheelMass = wheelMassSum, stations = {}, h = 0 }
	for i, st in ipairs(plan.stations) do
		local z = (centersL[i] - comL):Dot(up)
		veh.h = veh.h - z / #list
		veh.stations[i] = { x = xs[i], y = ys[i], z = z, r = st.radius, k = st.constant, c = st.damping, m = st.massShare }
	end
	local tip = SSMotion.tipping(veh)
	plan.tipLat, plan.tipLong = tip.lat, tip.long
	local worst = math_min(tip.lat, tip.long)
	if worst < 1 then
		local sideways = tip.lat <= tip.long
		plan.warnings[#plan.warnings + 1] = ("Can flip %s at %.1f g: the weight sits %.0f above the ground, the wheels reach only %.0f %s. Wider-set wheels or lower weight fix it; springs barely help."):format(
			sideways and "sideways" or "end over end", worst, tip.H, sideways and tip.side or tip.ends, sideways and "to each side" or "fore and aft")
	end
	-- Weight ahead of the wheels' middle keeps a tracked vehicle turning after the steering is released (measured with
	-- selftest ss_steertest.lua: weight 21 ahead kept turning ~100 deg, centred ~69, 21 behind ~46; springs change it
	-- by ~10%). Tell the builder when it is more than 15% of the half wheelbase.
	local xmin, xmax, xsum = math.huge, -math.huge, 0
	for _, x in ipairs(xs) do xmin, xmax, xsum = math_min(xmin, x), math_max(xmax, x), xsum + x end
	local ahead, half = -xsum / #xs, (xmax - xmin) / 2
	plan.weightAhead = ahead
	if half > 1 and ahead > 0.15 * half then
		plan.warnings[#plan.warnings + 1] = ("The weight sits %.0f ahead of the middle of the wheels, so it keeps turning after you let go of the steering. Wheels further forward (or weight further back) make turns stop sooner."):format(ahead)
	end
	return plan
end

-- Temporarily pose ent1/ent2 (frozen) while fn creates a constraint, then restore them.
-- This is exactly what AdvDupe2 does when it rebuilds a constraint from BuildDupeInfo.
local function withPoses(ent1, pos1, ang1, ent2, pos2, ang2, fn)
	local p1, p2 = ent1:GetPhysicsObject(), ent2:GetPhysicsObject()
	local o1, a1, m1 = ent1:GetPos(), ent1:GetAngles(), p1:IsMotionEnabled()
	local o2, a2, m2 = ent2:GetPos(), ent2:GetAngles(), p2:IsMotionEnabled()
	p1:EnableMotion(false)
	p2:EnableMotion(false)
	ent2:SetPos(pos2) ent2:SetAngles(ang2)
	ent1:SetPos(pos1) ent1:SetAngles(ang1)
	local ok, con = pcall(fn)
	ent1:SetPos(o1) ent1:SetAngles(a1)
	ent2:SetPos(o2) ent2:SetAngles(a2)
	p1:EnableMotion(m1)
	p2:EnableMotion(m2)
	if m1 then p1:Wake() end
	if m2 then p2:Wake() end
	if not ok then error(con, 2) end
	-- AdvDupe2 restores this creation frame when pasting, so preload and bearing axes
	-- survive copies, including rotated pastes. fn may return one constraint or a list.
	local list = (type(con) == "table" and not IsValid(con)) and con or { con }
	for _, c in ipairs(list) do
		if IsValid(c) then c.BuildDupeInfo = { Ent1Pos = pos1, Ent1Ang = ang1, Ent2Ang = ang2, EntityPos = pos1 - pos2 } end
	end
	return con
end

-- Shapes of the AdvBallsockets this tool makes, read back from the constraint's stored table (GMod's
-- constraint.AdvBallsocket keeps xmin..zmax and onlyrotation on the entity, dupes included).
local function tiny(v) return math_abs(tonumber(v) or 1) < 0.01 end
local function isBearing(con) -- spin free on one axis, the other two locked
	return con.Type == "AdvBallsocket" and tonumber(con.onlyrotation) == 1 and tiny(con.ymin) and tiny(con.ymax)
		and tiny(con.zmin) and tiny(con.zmax) and (tonumber(con.xmin) or 0) <= -179
end
local function isWheelLink(con) -- every axis locked, movement free
	return con.Type == "AdvBallsocket" and tonumber(con.onlyrotation) == 1 and tiny(con.xmin) and tiny(con.xmax)
		and tiny(con.ymin) and tiny(con.ymax) and tiny(con.zmin) and tiny(con.zmax)
end

-- Removes the constraints directly between wheel and base except no-collides. With ownOnly (car wheels) it removes
-- only what this tool builds (ropes, the spring, its bearing) and keeps the builder's own steering or axle constraints.
-- With hull (the plan's set of other hull bodies, never with ownOnly) it also removes the wheel's mounts on those
-- (SS.MountTypes: axles on a welded side plate, old arms), which would otherwise hold the wheel rigidly to the hull.
function SS.RemoveLinks(wheel, base, ownOnly, gone, hull)
	local removed = 0
	local list = {}
	for _, con in pairs(wheel.Constraints or {}) do list[#list + 1] = con end
	for _, con in ipairs(list) do
		local other = IsValid(con) and (con.Ent1 == wheel and con.Ent2 or con.Ent1)
		if IsValid(con) and con.Type ~= "NoCollide"
			and (not ownOnly or con.Type == "Rope" or con.Type == "Elastic" or isBearing(con))
			and (other == base or (hull and not ownOnly and hull[other] and SS.MountTypes[con.Type])) then
			if gone then gone[#gone + 1] = con end
			con:Remove()
			removed = removed + 1
		end
	end
	return removed
end

local function bearing(plan, st)
	local base, wheel = plan.base, st.wheel
	-- Native ragdoll-constraint limits act on WORLD axes at creation. Build it while the pair is
	-- rotated so the axle (base right) lies on world X, which makes X the free spin axis.
	local _, rotBase = WorldToLocal(Vector(0, 0, 0), Angle(0, 0, 0), Vector(0, 0, 0), plan.right:Angle())
	local wPos, wAng = WorldToLocal(wheel:GetPos(), wheel:GetAngles(), base:GetPos(), base:GetAngles())
	local tmpWheelPos, tmpWheelAng = LocalToWorld(wPos, wAng, base:GetPos(), rotBase)
	return withPoses(wheel, tmpWheelPos, tmpWheelAng, base, base:GetPos(), rotBase, function()
		return constraint.AdvBallsocket(wheel, base, 0, 0, Vector(0, 0, 0), wPos, 0, 0,
			-180, -0.001, -0.001, 180, 0.001, 0.001, 0, 0, 0, 1, plan.nocollide and 1 or 0)
	end)
end

-- Wheel to hub wheel: all rotation locked, movement free. Each wheel keeps its own spring travel but the pair turns
-- as one, so driving the hub drives the whole side (measured natively: selftest ss_wheeltest.lua). Locked on every
-- axis, so the creation pose does not matter.
local function link(wheel, hub, nocollide)
	return constraint.AdvBallsocket(wheel, hub, 0, 0, Vector(0, 0, 0), Vector(0, 0, 0), 0, 0,
		-0.001, -0.001, -0.001, 0.001, 0.001, 0.001, 0, 0, 0, 1, nocollide and 1 or 0)
end

-- Removes the wheel-to-wheel links (all-locked, free-movement AdvBallsockets) among these wheels.
function SS.RemoveWheelLinks(wheels, gone)
	local set, done, removed = {}, {}, 0
	for _, w in ipairs(wheels) do if IsValid(w) then set[w] = true end end
	for w in pairs(set) do
		local list = {}
		for _, con in pairs(w.Constraints or {}) do list[#list + 1] = con end
		for _, con in ipairs(list) do
			-- a link sits in both wheels' lists, and a removed entity stays valid until the tick ends: count it once
			if IsValid(con) and not done[con] and isWheelLink(con) and con.Ent1 ~= con.Ent2
				and set[con.Ent1] and set[con.Ent2] then
				done[con] = true
				if gone then gone[#gone + 1] = con end
				con:Remove()
				removed = removed + 1
			end
		end
	end
	return removed
end

local function rope(base, wheel, centerLocal, anchorW, addLength, rigid)
	local lpos = base:WorldToLocal(anchorW)
	local length = anchorW:Distance(wheel:GetPhysicsObject():LocalToWorld(centerLocal))
	return constraint.Rope(base, wheel, 0, 0, lpos, centerLocal, length, addLength, 0, 0, "cable/cable", rigid)
end

-- A phys_spring (every Elastic) delivers at most SPRING_MAX of stiffness, whatever constant it is given: measured
-- natively (selftest ss_stiffprobe.lua), 40000 is delivered in full and 60000 or 150000 give 50000, for wheels of 50 to
-- 400 kg and hulls of 1100 to 4400 kg. A stiffer wheel gets several springs side by side, each under the cap; they add
-- up, and they are plain Elastics, so a dupe works the same on a server without this tool.
-- Each spring is an entity (one edict) but cheap to simulate: measured natively (selftest ss_springcost.lua) about
-- 0.23 us per spring per physics step, awake. smarter_suspension_max_springs caps the springs per wheel (default 10:
-- 500000 per wheel, about 17 t on 12 wheels at 3 Hz or 38 t at 2 Hz; a 12-wheel tank adds at most 108 edicts).
local SPRING_MAX = 50000
SS.SpringMax = SPRING_MAX
local maxSprings = CreateConVar and CreateConVar("smarter_suspension_max_springs", "10", { FCVAR_ARCHIVE, FCVAR_NOTIFY },
	"Smarter Suspension: most springs side by side on one wheel (each phys_spring gives at most 50000 of stiffness)", 1, 50)
function SS.MaxSprings()
	local n = maxSprings and maxSprings.GetInt and tonumber(maxSprings:GetInt())
	return (n and n >= 1) and math.floor(n) or 10
end
function SS.SpringCount(k)
	return math_min(SS.MaxSprings(), math_max(1, math.ceil((tonumber(k) or 0) / SPRING_MAX - 1e-9)))
end

local function spring(plan, st, centerLocal, travelW)
	local base, wheel = plan.base, st.wheel
	local centerW = wheel:GetPhysicsObject():LocalToWorld(centerLocal)
	local anchorL = base:WorldToLocal(centerW + travelW * plan.springLength)
	-- Natural length = built length + preload: create it with the wheel pulled away from the
	-- anchor by the preload, then put the wheel back where the player placed it.
	local tmpPos = wheel:GetPos() - travelW * st.preload
	local n = st.springs or 1
	return withPoses(wheel, tmpPos, wheel:GetAngles(), base, base:GetPos(), base:GetAngles(), function()
		local made = {}
		for i = 1, n do
			made[i] = constraint.Elastic(wheel, base, 0, 0, centerLocal, anchorL,
				st.constant / n, st.damping / n, plan.rdamping, "cable/cable", 0, false)
		end
		return made
	end)
end

-- Build pacing. Constraint work is spread over server ticks against a fixed budget of EXPECTED cost (the server's
-- rate and frame times are not measured): each piece of work has an estimated cost in microseconds, and all builds on
-- the server together spend at most PACE_BUDGET per tick. A normal build fits in the first slice, so it finishes
-- inside the click; a big one (or several players building at once) carries on over the next ticks.
-- Costs are about 1.5x what selftest ss_pacetest.lua measured on an idle 66-tick server (rope 31 us, spring 30 us plus
-- posing, bearing 49 us plus posing; a whole slice ~52 us per constraint), leaving room for busier physics scenes.
local PACE_BUDGET = 4000 -- expected us of constraint work per tick, every build together (~25% of a 66-tick frame)
local COST = {
	posed = 100, -- bearing or spring: freeze and pose both props, build, put them back
	spring = 45, -- each extra spring made in the same pose (a stiff wheel's springs side by side)
	rope = 50, link = 50, nocollide = 25, mass = 5,
}
SS.PaceBudget, SS.PaceCost = PACE_BUDGET, COST

local paceUsed, paceTick = 0, nil
local function tickNow() return engine.TickCount and engine.TickCount() or nil end
-- Pays for the next piece of work, yielding to a later tick when this tick's budget is spent. The first piece of a
-- tick always runs, so a piece bigger than the budget still makes progress.
local function spend(cost)
	while true do
		local t = tickNow()
		if t ~= paceTick then paceTick, paceUsed = t, 0 end
		if paceUsed == 0 or paceUsed + cost <= PACE_BUDGET then break end
		coroutine.yield()
	end
	paceUsed = paceUsed + cost
end

local function create(ply, plan, job)
	local base = plan.base
	local created = job.created
	local function keep(c) if IsValid(c) then created[#created + 1] = c end return c end
	local function alive()
		if not IsValid(base) then error("the baseplate was removed while building", 0) end
		for _, st in ipairs(plan.stations) do
			if not IsValid(st.wheel) then error("a wheel was removed while building", 0) end
		end
	end
	local oldMasses = job.oldMasses
	if plan.wheelRatio > 0 then
		for _, st in ipairs(plan.stations) do
			spend(COST.mass)
			alive()
			local po = st.wheel:GetPhysicsObject()
			oldMasses[#oldMasses + 1] = { st.wheel, po:GetMass() }
			po:SetMass(st.wheelMass)
			-- AdvDupe2 and the duplicator re-apply this on paste (see the "mass" modifier at the end of this file)
			if duplicator then duplicator.StoreEntityModifier(st.wheel, "mass", { Mass = st.wheelMass }) end
		end
	end
	-- Two rigid arms 90 degrees apart in the plane perpendicular to travel: the wheel centre
	-- can only move along the travel axis (arc radius ~0.7 R, so travel is nearly straight).
	-- With an angled travel axis the arms carry load * sin(angle) along armW at rest; anchor
	-- them on the side that keeps that static share in tension (the native self-test showed
	-- no measurable difference either way, so this is a conservative default).
	local side = plan.angle >= 0 and -1 or 1
	local R = plan.armLength
	for _, st in ipairs(plan.stations) do
		local wheel = st.wheel
		-- every piece pays before it runs; a pause may let the props move, so directions are re-read after it
		spend(plan.axles > 0 and COST.posed or COST.nocollide)
		alive()
		if plan.axles > 0 then
			keep(bearing(plan, st))
		elseif plan.nocollide and not IsValid(constraint.Find(wheel, base, "NoCollide", 0, 0)) then
			keep(constraint.NoCollide(wheel, base, 0, 0)) -- the bearing normally carries the no-collide
		end
		local pieces = { { COST.rope, 1 }, { COST.rope, -1 }, { COST.posed + ((st.springs or 1) - 1) * COST.spring, "spring" } }
		if st.upLimit then pieces[#pieces + 1] = { COST.rope, "up" } end
		if st.droopLimit then pieces[#pieces + 1] = { COST.rope, "droop" } end
		for _, pc in ipairs(pieces) do
			spend(pc[1])
			alive()
			local travelW = worldDir(base, plan.travelL):GetNormalized()
			local centerLocal = wheelCenterLocal(wheel)
			local centerW = wheel:GetPhysicsObject():LocalToWorld(centerLocal)
			local kind = pc[2]
			if kind == "spring" then
				for _, c in ipairs(spring(plan, st, centerLocal, travelW) or {}) do keep(c) end
			elseif kind == "up" then
				keep(rope(base, wheel, centerLocal, centerW - travelW * R, st.upLimit, false))
			elseif kind == "droop" then
				keep(rope(base, wheel, centerLocal, centerW + travelW * R, st.droopLimit, false))
			else
				local armW = worldDir(base, plan.armL):GetNormalized()
				local rightW = worldDir(base, plan.right):GetNormalized()
				keep(rope(base, wheel, centerLocal, centerW + (armW * side + rightW * kind) * (R / math.sqrt(2)), 0, true))
			end
		end
	end
	for _, l in ipairs(plan.links or {}) do
		spend(COST.link)
		alive()
		keep(link(plan.stations[l[1]].wheel, plan.stations[l[2]].wheel, plan.nocollide))
	end
	if plan.nocollide then
		for _, pr in ipairs(plan.touching or {}) do
			spend(COST.nocollide)
			alive()
			local a, b = plan.stations[pr[1]].wheel, plan.stations[pr[2]].wheel
			if not IsValid(constraint.Find(a, b, "NoCollide", 0, 0)) then keep(constraint.NoCollide(a, b, 0, 0)) end
		end
	end
	if IsValid(ply) then
		undo.Create("Smarter Suspension")
		for _, c in ipairs(created) do
			undo.AddEntity(c)
			ply:AddCleanup("constraints", c)
		end
		if #oldMasses > 0 then
			undo.AddFunction(function()
				for _, om in ipairs(oldMasses) do
					if IsValid(om[1]) then
						om[1]:GetPhysicsObject():SetMass(om[2])
						duplicator.StoreEntityModifier(om[1], "mass", { Mass = om[2] })
					end
				end
			end)
		end
		undo.SetPlayer(ply)
		undo.Finish()
	end
	plan.created = #created
	return created
end

-- Builds still running, oldest first, and the one per baseplate.
local jobs, jobOf, driving = {}, {}, false

-- Stops an unfinished build: takes off what it made so far and puts changed wheel masses back.
local function cancel(job)
	if job.done then return end
	job.done = true
	if jobOf[job.base] == job then jobOf[job.base] = nil end
	for _, c in ipairs(job.created) do if IsValid(c) then c:Remove() end end
	for _, om in ipairs(job.oldMasses) do
		if IsValid(om[1]) then
			om[1]:GetPhysicsObject():SetMass(om[2])
			if duplicator then duplicator.StoreEntityModifier(om[1], "mass", { Mass = om[2] }) end
		end
	end
end

-- Runs one slice of a build. Returns true while it still has work left.
local function step(job)
	if job.done then return false end
	job.plan.ticks = job.plan.ticks + 1
	local t0 = type(SysTime) == "function" and SysTime()
	local ok, err = coroutine.resume(job.co)
	if t0 then job.plan.sliceMs[#job.plan.sliceMs + 1] = (SysTime() - t0) * 1000 end -- real time of each slice
	if not ok then
		cancel(job)
		if job.onFailed then job.onFailed(job.plan, tostring(err)) end
		return false
	end
	if coroutine.status(job.co) == "dead" then
		job.done = true
		if jobOf[job.base] == job then jobOf[job.base] = nil end
		-- outside the coroutine: an error in the callback must not take the finished suspension apart, nor stop the
		-- driver that other players' builds are waiting on
		if job.onBuilt then
			local okCb, cbErr = pcall(job.onBuilt, job.plan, job.result)
			if not okCb then ErrorNoHalt("Smarter Suspension: " .. tostring(cbErr) .. "\n") end
		end
		return false
	end
	return true
end

local function drive()
	driving = false
	if not engine.TickCount then paceUsed = 0 end -- no tick counter (unit tests): every drive is a new tick
	local t = tickNow()
	if t ~= nil and t == paceTick and paceUsed > 0 then
		-- a click already spent this tick's budget (the timer can fire within the same tick): wait for a fresh one
		driving = true
		timer.Simple(0, drive)
		return
	end
	local left = {}
	for _, job in ipairs(jobs) do
		if step(job) then left[#left + 1] = job end
	end
	jobs = left
	if #jobs > 0 then
		driving = true
		timer.Simple(0, drive)
	end
end

-- Stops the build still running on this baseplate, if any (a new build or a Remove on it replaces it).
function SS.CancelBuild(base)
	local job = jobOf[base]
	if job then cancel(job) end
end

-- Builds (or rebuilds) the suspension. ply may be nil (self-test). Returns plan, constraints or nil, reason; calls
-- onBuilt(plan, constraints) once every constraint exists, or onFailed(plan, reason) if a prop vanished meanwhile.
-- When the build is not done inside this call, plan.deferred is set and the returned list is empty.
-- A rebuild takes the old suspension off first and builds the new one only once the old constraints are really gone.
-- GMod deletes removed entities at the end of a frame, and new constraints made while the old are still there come
-- out seized (a bearing that will not spin, a wheel that will not travel, links that pass no drive), however long
-- after the first build it happens. Measured natively in selftest ss_wheeltest.lua.
function SS.Build(ply, base, wheels, cfg, onBuilt, onFailed)
	local plan, err = SS.Plan(base, wheels, cfg)
	if not plan then return nil, err end
	SS.CancelBuild(base)
	local gone = {}
	for _, st in ipairs(plan.stations) do SS.RemoveLinks(st.wheel, base, plan.axles == 0, gone, plan.hull) end
	if plan.links then SS.RemoveWheelLinks(plan.wheels, gone) end
	plan.removed, plan.created, plan.ticks, plan.sliceMs = #gone, 0, 0, {}
	local job = { base = base, plan = plan, created = {}, oldMasses = {}, onBuilt = onBuilt, onFailed = onFailed }
	job.co = coroutine.create(function()
		local tries = 0
		if #gone > 0 then coroutine.yield() end -- removed entities go at the end of the frame: never build in it
		while true do
			local waiting = false
			for _, c in ipairs(gone) do if IsValid(c) then waiting = true break end end
			if not waiting then break end
			tries = tries + 1
			if tries >= 100 then error("the old suspension did not go away", 0) end
			coroutine.yield()
		end
		job.result = create(ply, plan, job)
	end)
	jobOf[base] = job
	if not step(job) then return plan, job.result or {} end
	plan.deferred = true
	jobs[#jobs + 1] = job
	if not driving then
		driving = true
		timer.Simple(0, drive)
	end
	return plan, {}
end

function SS.Remove(base, wheels)
	SS.CancelBuild(base)
	local removed = 0
	if not IsValid(base) then return 0 end
	for _, w in ipairs(wheels) do
		if IsValid(w) then removed = removed + SS.RemoveLinks(w, base, true) end
	end
	return removed + SS.RemoveWheelLinks(wheels)
end

-- Wheel masses set by the build ride along in dupes as the common "mass" modifier (the weight tools use the same name).
-- Register it only when nothing else has, so a weight addon loaded later still wins with the same behaviour.
if duplicator and duplicator.RegisterEntityModifier and not (duplicator.EntityModifiers or {}).mass then
	duplicator.RegisterEntityModifier("mass", function(_, ent, data)
		local po = IsValid(ent) and ent:GetPhysicsObject()
		local m = data and tonumber(data.Mass)
		if not m or m ~= m or m == math.huge or m == -math.huge then return end -- dupe files are player-written
		if IsValid(po) then po:SetMass(math_max(0.001, math_min(50000, m))) end
		duplicator.StoreEntityModifier(ent, "mass", data)
	end)
end
