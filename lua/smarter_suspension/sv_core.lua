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
--   0 car: no bearing; the builder's own steering/axle constraints hold the angle.
--   1 tank (default): the bearing above, every wheel spins on its own.
--   2 linked: the bearing, plus per side one AdvBallsocket with all rotation locked and free movement from each
--     wheel to a hub wheel (middle wheel if the side has an odd count, rearmost if even), so the whole side spins
--     together like a track while each wheel still travels on its own spring. Drive the hub wheel.
local SS = SmarterSuspension or {}
SmarterSuspension = SS
local SSMath = include("smarter_suspension/math.lua")
local SSMotion = include("smarter_suspension/motion.lua")
local SSLayout = include("smarter_suspension/layout.lua")
local SSTailor = include("smarter_suspension/tailor.lua")
local SSRecord = include("smarter_suspension/record.lua")
local SSShape = include("smarter_suspension/wheel_shape.lua")
local SSHandling = include("smarter_suspension/handling.lua")
-- Generated wheels' surface. Grip = 0.907 x min(tyre x ground, 1) (handling.lua, measured): jeeptire (1.337) on any
-- ground of 0.75 or more already grips the most a tyre can, and on slippery ground it beats rubber.
SS.WHEEL_MATERIAL = "jeeptire"
SS.Math = SSMath

local IsValid, Vector, Angle = IsValid, Vector, Angle
local math_cos, math_sin, math_rad, math_max, math_min, math_abs =
	math.cos, math.sin, math.rad, math.max, math.min, math.abs

SS.Defaults = {
	advanced = 1, firmness = 50, -- callers that pass no mode keep full control; the tool menu starts simple
	axles = 1, -- 0 car (no bearings), 1 tank (bearings), 2 linked (bearings + each side spins together)
	wheel_ratio = 0, tune_mass = 0, use_optimized = 1, hold_flat = 1, ride_reverse = 50, -- 0 keeps the wheel masses; > 0 gives every wheel (hull mass / wheel count) / wheel_ratio on build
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
-- Ropes, springs and hydraulics tie two parts together but hold neither in place: a turret with elevation or stop ropes to the
-- hull still turns. They are followed last, so a real joint always decides what a part belongs to.
local LOOSE = { Rope = true, Elastic = true, Winch = true, Pulley = true, Hydraulic = true, Muscle = true,
	WireHydraulic = true, WireWinch = true }
function SS.CollectSprung(base, wheelSet, upW)
	local FIXED = {}
	local assigned, childSeen = { [base] = FIXED }, { [base] = true }
	local fixedQ, groupQ, looseQ, groups = { base }, {}, {}, {}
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
	while #fixedQ > 0 or #groupQ > 0 or #looseQ > 0 do
		-- everything held rigidly to the base first, so a part also welded to the hull is never taken for a turret part
		local ent, grp
		if #fixedQ > 0 then
			ent, grp = table.remove(fixedQ), FIXED
		else
			local item = table.remove(#groupQ > 0 and groupQ or looseQ)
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
							if LOOSE[con.Type] then
								looseQ[#looseQ + 1] = { other, grp }
							elseif pivot then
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
	advanced = { 0, 1 }, flip_front = { 0, 1 }, swap_axes = { 0, 1 }, nocollide = { 0, 1 }, cap_com = { 0, 1 }, hold_flat = { 0, 1 },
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
	{ "gen_gap", auto = { gen_gap = 2 } }, { "gen_row", auto = { gen_row = 0 } },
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

-- A surface property's friction (scripts/surfaceproperties.txt), or nil when the game cannot say.
function SS.SurfaceFriction(mat)
	if not (mat and util and util.GetSurfaceIndex and util.GetSurfaceData) then return nil end
	local data = util.GetSurfaceData(util.GetSurfaceIndex(mat))
	return data and tonumber(data.friction)
end

-- Builds the full plan without touching anything. Returns plan or nil, reason. opts (optional): exclude = set of
-- entities that are not part of the hull (old generated wheels about to go), frame = { forward, up, right } to use
-- instead of finding it from the wheel layout (generated wheels know the hull's own).
-- A wheel's own rolling axis in world space (nil if it has no clear axis, like a sphere).
-- The rolling axis is the principal axis whose moment of inertia stands out from the other two
-- (the symmetry axis of a disc, tyre or cylinder). A wheel that is off the axle fights the bearing
-- as soon as it is driven, while looking perfectly calm at rest.
local function rollAxis(wheel)
	local ok, axis = pcall(function()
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
		return axisW:GetNormalized()
	end)
	return ok and axis or nil
end

-- Degrees between a wheel's rolling axis and the axle line (nil if it has no clear axis).
local function axisError(wheel, axleW)
	local axis = rollAxis(wheel)
	return axis and math.deg(math.acos(math_min(1, math_abs(axis:Dot(axleW)))))
end

-- Do the wheels stand in two straight rows along dir (base-local, level)? Returns the largest distance from a wheel to
-- its row, or nil when a side has fewer than two wheels.
local function rowError(centersL, dir, up)
	local side = dir:Cross(up)
	local lo, hi = math.huge, -math.huge
	for _, c in ipairs(centersL) do local y = c:Dot(side) lo, hi = math_min(lo, y), math_max(hi, y) end
	local nlo, nhi, err = 0, 0, 0
	for _, c in ipairs(centersL) do
		local y = c:Dot(side)
		if y - lo < hi - y then nlo, err = nlo + 1, math_max(err, y - lo) else nhi, err = nhi + 1, math_max(err, hi - y) end
	end
	if nlo < 2 or nhi < 2 then return nil end
	return err
end

-- The baseplate may be tilted, turned or placed anywhere against the wheels, so SS.Frame's axes (the baseplate's own)
-- are only the first guess. Here the wheels correct them:
--   up: square to the ground the wheels stand on, when their lowest points share a plane more than 2 degrees off;
--   right: along the axles, when every wheel that has a rolling axis agrees on one more than 2 degrees off; wheels
--   without one (spheres) give it by their two straight rows, when the baseplate's axes do not line up with those.
-- A square build keeps the baseplate's exact axes. keepForward: the player set the direction by hand.
function SS.Align(base, wheels, centersL, radii, fwd, up, right, keepForward)
	local n, rsum = #centersL, 0
	for _, r in ipairs(radii) do rsum = rsum + r end
	local up0, tilted = up, false
	if n >= 3 then
		local u = up
		for _ = 1, 4 do -- the lowest points move a little as the plane tilts
			local mx, my, mz = 0, 0, 0
			local P = {}
			for i, c in ipairs(centersL) do
				local p = c - u * radii[i]
				P[i] = { p:Dot(fwd), p:Dot(right), p:Dot(up0) }
				mx, my, mz = mx + P[i][1] / n, my + P[i][2] / n, mz + P[i][3] / n
			end
			local xx, xy, yy, xz, yz = 0, 0, 0, 0, 0
			for _, p in ipairs(P) do
				local x, y, z = p[1] - mx, p[2] - my, p[3] - mz
				xx, xy, yy, xz, yz = xx + x * x, xy + x * y, yy + y * y, xz + x * z, yz + y * z
			end
			local det = xx * yy - xy * xy
			if det < 1e-3 * (xx + yy) ^ 2 then u = up0 break end -- all in one line: no plane
			local a, b = (xz * yy - yz * xy) / det, (yz * xx - xz * xy) / det
			local worst = 0
			for _, p in ipairs(P) do worst = math_max(worst, math_abs(p[3] - mz - a * (p[1] - mx) - b * (p[2] - my))) end
			if worst > math_max(1, 0.1 * rsum / n) then u = up0 break end -- not one plane (raised wheels, rough build)
			u = (up0 - fwd * a - right * b):GetNormalized()
		end
		if u:Dot(up0) < math_cos(math_rad(2)) then up, tilted = u, true end
	end

	local axle
	if not keepForward then
		local sum, axes = nil, {}
		for _, w in ipairs(wheels) do
			local a = rollAxis(w)
			if a then
				a = localDir(base, a)
				a = a - up * a:Dot(up)
				if a:Length() > 0.5 then
					a = a:GetNormalized()
					if sum and a:Dot(sum) < 0 then a = -a end
					sum = sum and sum + a or a
					axes[#axes + 1] = a
				end
			end
		end
		if #axes >= 2 then
			axle = sum:GetNormalized()
			for _, a in ipairs(axes) do if a:Dot(axle) < math_cos(math_rad(6)) then axle = nil break end end
		end
		if not axle and #axes == 0 and n >= 4 then
			local tol = math_max(1, 0.1 * rsum / n)
			local e1, e2 = rowError(centersL, fwd, up), rowError(centersL, right, up)
			if (e1 or math.huge) > tol and (e2 or math.huge) > tol then
				local best = 0
				for i = 1, n do
					for j = i + 1, n do
						local d = centersL[j] - centersL[i]
						d = d - up * d:Dot(up)
						local len = d:Length()
						if len > 1 then
							d = d / len
							local e = rowError(centersL, d, up)
							-- both ways round a rectangle fits: rows run the long way, as in SS.Frame
							if e and e <= tol and len > best + 0.5 then best, axle = len, d:Cross(up):GetNormalized() end
						end
					end
				end
			end
		end
		if axle and math_abs(axle:Dot(right)) > math_cos(math_rad(2)) then axle = nil end
	end
	if not axle and not tilted then return fwd, up, right end
	axle = axle or right
	axle = (axle - up * axle:Dot(up)):GetNormalized()
	local forward = up:Cross(axle)
	-- which end is the front: the one nearer the first guess, or the baseplate's own positive end when it is square to it
	local toward = forward:Dot(fwd)
	if math_abs(toward) < 0.1 then toward = forward.x + forward.y + forward.z end
	if toward < 0 then forward = -forward end
	return forward, up, forward:Cross(up)
end

-- "No-collide all", as a right click of the stock No Collide tool sets it: the prop touches the world and nothing else. It is a setting on
-- the prop, not a constraint, and dupes keep it.
local function passesProps(wheel) return wheel.GetCollisionGroup and wheel:GetCollisionGroup() == COLLISION_GROUP_WORLD end
-- Switches it on, or back to what it was before this tool did.
local function noCollideAll(wheel, on)
	if on and not passesProps(wheel) then
		wheel.SmarterSuspensionGroup = wheel:GetCollisionGroup()
		wheel:SetCollisionGroup(COLLISION_GROUP_WORLD)
	elseif not on and wheel.SmarterSuspensionGroup then
		wheel:SetCollisionGroup(wheel.SmarterSuspensionGroup)
		wheel.SmarterSuspensionGroup = nil
	end
end

-- Wheel pairs close enough to meet, as index pairs { {i, j}, ... }: bounding spheres within the larger wheel's radius
-- of each other, since travel, flex and steering bring neighbours together while driving.
-- Touching wheels push each other apart. With vertical travel the arms take that push; with an angled travel axis a
-- sin(angle) share of it lands on the springs, unloading the front wheels and loading the rear (measured natively, on
-- 95-unit discs 80 apart at 20 degrees: 1.2 degrees tail-down, level once the wheels were no-collided; selftest
-- ss_drifttest.lua). So the build no-collides every wheel (noCollideAll), and with that off it
-- warns about the pairs that touch. Over rough ground neighbours came up to one radius closer than built (measured natively), so pairs up
-- to a radius from touching are listed, and next neighbours on one side (ys: how far each wheel is out to the side) up to two.
function SS.Touching(centers, radii, ys)
	local out = {}
	local function apart(i, j) return (centers[i] - centers[j]):Length() end
	local function neighbours(i, j, d)
		for k = 1, #centers do
			if k ~= i and k ~= j and apart(i, k) < d and apart(j, k) < d then return false end
		end
		return true
	end
	for i = 1, #centers do
		for j = i + 1, #centers do
			local d, big = apart(i, j), math_max(radii[i], radii[j])
			local gap = d - radii[i] - radii[j]
			if gap < big then
				out[#out + 1] = { i, j }
			elseif ys and gap < 2 * big and math_abs(ys[i] - ys[j]) < big and neighbours(i, j, d) then
				out[#out + 1] = { i, j, far = true }
			end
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

-- Which end is the front: +1 when the vehicle's ACF guns point along fwd (base-local), -1 when they point the other way,
-- 0 when there are none or they do not say. Guns on parts held to the hull and on anything parented to those count.
function SS.GunFront(base, fwd)
	local seen, queue, vote, dir = { [base] = true }, { base }, 0, worldDir(base, fwd):GetNormalized()
	local function add(e) if IsValid(e) and not seen[e] and not e:IsWorld() then seen[e] = true queue[#queue + 1] = e end end
	local i = 0
	while i < #queue and i < 2000 do
		i = i + 1
		local e = queue[i]
		if e.GetClass and e:GetClass() == "acf_gun" then
			local d = e:GetForward():Dot(dir)
			if math_abs(d) > 0.7 then vote = vote + (d > 0 and 1 or -1) end
		end
		for _, c in ipairs(e.GetChildren and e:GetChildren() or {}) do add(c) end
		for _, con in pairs(e.Constraints or {}) do
			if IsValid(con) and con.Type ~= "NoCollide" then add(con.Ent1) add(con.Ent2) end
		end
	end
	return vote > 0 and 1 or vote < 0 and -1 or 0
end

function SS.Plan(base, wheels, cfg, opts)
	local auto
	cfg, auto = SS.Effective(cfg or {})
	local solveF, solveB = auto and auto.frequency, auto and auto.bias
	if not IsValid(base) or not IsValid(base:GetPhysicsObject()) then return nil, "Select a baseplate (right click)." end
	if IsValid(base:GetParent()) then return nil, "The baseplate is parented; pick the physical baseplate." end
	local list, wheelSet = {}, {}
	for _, w in ipairs(wheels) do
		if IsValid(w) and w ~= base and not wheelSet[w] and IsValid(w:GetPhysicsObject()) then
			if IsValid(w:GetParent()) then return nil, ("A selected wheel is parented (entity %d): pick wheels that are physical props."):format(w:EntIndex()) end
			wheelSet[w] = true
			list[#list + 1] = w
		end
	end
	if #list < 2 then return nil, "Select at least two wheels (left click)." end

	local centersL = {}
	for i, w in ipairs(list) do
		centersL[i] = opts and opts.at and opts.at[w] or base:WorldToLocal(w:GetPhysicsObject():LocalToWorld(wheelCenterLocal(w)))
	end
	local radiusSetting = num(cfg, "radius")
	local radii, radiusSum = {}, 0
	for i, w in ipairs(list) do
		radii[i] = radiusSetting > 0 and radiusSetting or wheelRadius(w)
		radiusSum = radiusSum + radii[i]
	end
	local fwd, up, right
	if opts and opts.frame then
		fwd, up, right = opts.frame[1], opts.frame[2], opts.frame[3]
	else
		local swap = num(cfg, "swap_axes") ~= 0
		fwd, up, right = SS.Frame(base, centersL, false, swap)
		fwd, up, right = SS.Align(base, list, centersL, radii, fwd, up, right, swap)
		if (num(cfg, "flip_front") ~= 0) ~= (SS.GunFront(base, fwd) < 0) then fwd, right = -fwd, -right end
	end
	local notHull = wheelSet
	if opts and opts.exclude then
		notHull = {}
		for e in pairs(wheelSet) do notHull[e] = true end
		for e in pairs(opts.exclude) do notHull[e] = true end
	end
	local read = opts and opts.read -- an earlier plan's plan.read: the hull as it was then, wherever it is now
	if not read then
		local m, comW, n, kids, b = SS.CollectSprung(base, notHull, worldDir(base, up):GetNormalized())
		-- the last three: the rigid hull's own mass and inertia, how hard one physics step may push it (SSMath.stepCheck)
		read = { m, base:WorldToLocal(comW), n, kids, b, SS.HullInertia(b.rigid, comW, worldDir(base, fwd):GetNormalized(),
			worldDir(base, right):GetNormalized()) }
	end
	local mass, comL, parts, parented, body, rigidM, Iroll, Ipitch = unpack(read, 1, 8)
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
	-- a suspension worked out for exactly this vehicle (SS.Tailor), while its wheels, weight and settings are unchanged
	local fit, unused
	if not (opts and opts.plain) then fit, unused = SS.TailorFor(base, list, centersL, mass, comL, cfg, radii, wheelMasses, fwd, opts) end
	if fit then -- as they were tested: where the wheels stood (a built suspension moves them) and, if it may set it, their weight
		centersL = {}
		for i, w in ipairs(list) do centersL[i], wheelMasses[i] = fit.at[w].centerL, fit.at[w].wheelMass or wheelMasses[i] end
	end

	local angle = num(cfg, "travel_angle")
	if num(cfg, "auto_angle") ~= 0 then angle = SSMath.bumpAngle(radiusSum / #list, num(cfg, "bump_height")) end
	angle = math_max(-45, math_min(45, angle))

	local xs, ys, bottoms = {}, {}, {}
	for i, c in ipairs(centersL) do
		local d = c - comL
		xs[i], ys[i], bottoms[i] = d:Dot(fwd), d:Dot(right), d:Dot(up) - radii[i]
	end
	local _, _, lifted = SSMath.groundLoads(xs, ys, mass, bottoms, radii)
	local frequency, firmLimited = math_max(0.1, num(cfg, "frequency")), false
	if solveF or solveB then
		-- the frequency that gives the chosen hard-turn lean on this vehicle's own geometry, and the firmest rear
		-- that costs no ride (motion.lua M.simpleTune), each unless the player set it; cached, since the tool re-plans
		-- every 0.4 s while held
		local tick = (engine and engine.TickInterval and engine.TickInterval()) or (1 / 66)
		local fixF, fixB = not solveF and frequency or nil, not solveB and num(cfg, "bias") or nil
		local zs, wms, key = {}, {}, { ("%.0f|%.0f|%g|%.3f|%g|%g|%s|%s|%.3g|%.3g|%.3g"):format(mass, swing, num(cfg, "firmness"), tick,
			num(cfg, "damping_ratio"), num(cfg, "mode"), tostring(fixF), tostring(fixB), rigidM, Iroll, Ipitch) }
		for i, w in ipairs(list) do
			zs[i], wms[i] = (centersL[i] - comL):Dot(up), wheelMasses[i]
			key[#key + 1] = ("%.0f,%.0f,%.0f,%.0f,%.0f"):format(xs[i], ys[i], zs[i], radii[i], wms[i])
		end
		key = table.concat(key, ";")
		local hit = SS.TuneCache[key]
		if not hit then
			local function build(f, b)
				if opts and opts.pause then opts.pause() end
				local p = SSMath.plan({ xs = xs, ys = ys, bottoms = bottoms, radii = radii, sprungMass = mass, gravity = gravity, frequency = f,
					dampingRatio = num(cfg, "damping_ratio"), mode = num(cfg, "mode"), bias = b, travelAngle = 0, rideOffset = 0,
					overrideConstant = 0, overrideDamping = 0, overridePreload = -1, kMax = SS.SpringMax * SS.MaxSprings() })
				local veh, st = { mass = mass, h = 0, swing = swing, stations = {} }, {}
				for i, s in ipairs(p.stations) do st[i] = { s.constant, math_min(s.damping, SSMath.wheelDamping(s.constant, wms[i], tick)) } end
				local _, ease = SSMath.stabilize(st, xs, ys, wms, rigidM, Iroll, Ipitch, tick) -- the damping it will really get
				for i, s in ipairs(p.stations) do
					veh.stations[#veh.stations + 1] = not (lifted and lifted[i]) and { x = xs[i], y = ys[i], z = zs[i], r = radii[i],
						k = s.constant, m = s.mass, wm = wms[i],
						c = st[i][2] * ease } or nil -- raised wheels do not hold the hull up
				end
				return veh
			end
			local f, b = SSMotion.simpleTune(build, num(cfg, "firmness"), fixF, fixB)
			hit = { f = f, b = b }
			SS.TuneCacheSize = SS.TuneCacheSize + 1
			if SS.TuneCacheSize > 64 then SS.TuneCache, SS.TuneCacheSize = {}, 1 end
			SS.TuneCache[key] = hit
			for i = 0, opts and opts.pause and #list or -1 do
				if not IsValid(list[i] or base) then return nil, "The baseplate was removed." end
			end
		end
		frequency, cfg.bias = hit.f, hit.b
		firmLimited = solveF and frequency >= SSMotion.SIMPLE.fmax - 1e-6 and num(cfg, "firmness") > 0
	end
	local result = SSMath.plan({
		xs = xs, ys = ys, bottoms = bottoms, radii = radii, wheelMasses = wheelMasses, sprungMass = mass, gravity = gravity,
		frequency = frequency, dampingRatio = num(cfg, "damping_ratio"),
		mode = num(cfg, "mode"), bias = num(cfg, "bias"), travelAngle = angle,
		rideOffset = num(cfg, "ride_offset"),
		overrideConstant = num(cfg, "override_constant"), overrideDamping = num(cfg, "override_damping"),
		overridePreload = num(cfg, "override_preload"), kMax = SS.SpringMax * SS.MaxSprings(),
	})

	local tickDt = (engine and engine.TickInterval and engine.TickInterval()) or (1 / 66)

	local cosA, sinA = math_cos(math_rad(angle)), math_sin(math_rad(angle))
	-- Travel axis tilts backwards as the wheel rises; e1 is the arm direction in the plane
	-- perpendicular to it.
	local travelL = up * cosA - fwd * sinA
	local armL = fwd * cosA + up * sinA
	local baseComL = base:GetPhysicsObject():GetMassCenter()

	local plan = {
		base = base, wheels = list, read = read, forward = fwd, up = up, right = right, angle = angle,
		comL = comL, baseComL = baseComL, mass = mass, parts = parts, parented = parented, swing = swing,
		turrets = body.groups, hull = body.hull, inertia = { rigidM, Iroll, Ipitch },
		gravity = gravity, unsupported = result.unsupported, lifted = result.lifted, warnings = {}, notes = {}, stations = {}, simple = auto ~= nil, auto = auto,
		frequency = frequency, bias = num(cfg, "bias"),
		travelL = travelL, armL = armL, wheelRatio = wheelRatio,
		armLength = math_max(50, num(cfg, "arm_length")),
		springLength = math_max(10, num(cfg, "spring_length")),
		rdamping = math_max(0, num(cfg, "rdamping")),
		nocollide = num(cfg, "nocollide") ~= 0,
		axles = math_max(0, math_min(2, math.floor(num(cfg, "axles") + 0.5))),
	}
	-- Two kinds of message. warnings: the vehicle will misbehave and only the player can fix it (shown on the HUD). notes:
	-- what the tool worked around or what a choice costs (shown only with "Show tuning notes" ticked). Anything the tool
	-- has already dealt with is a note: a sound build shows no warnings.
	local function warn(text) plan.warnings[#plan.warnings + 1] = text end
	local function note(text) plan.notes[#plan.notes + 1] = text end
	if unused then note(unused) end -- it was tuned, and this is why that is not what Build will make now
	if plan.lifted then
		local up_ = 0
		for _ in pairs(plan.lifted) do up_ = up_ + 1 end
		note(("%d wheel(s) sit clear of the ground: they are held where you built them and carry no weight."):format(up_))
	end
	if plan.axles == 0 then
		note("No axle bearings (car wheels): only your own constraints (steering, axles) hold each wheel's angle. Without them the wheels flop over.")
	elseif plan.axles == 2 then
		plan.links, plan.hubs = SS.Links(xs, ys)
		local loose = #list - #plan.links - #plan.hubs
		if loose > 0 then
			note(("%d wheel(s) sit on the centre line and are not linked to either side."):format(loose))
		end
	end
	plan.touching = SS.Touching(centersL, radii, ys)
	local close = 0
	for _, pr in ipairs(plan.touching) do
		if not pr.far and not (passesProps(list[pr[1]]) or passesProps(list[pr[2]])) then close = close + 1 end
	end
	if close > 0 and not plan.nocollide then
		warn(("%d pair(s) of wheels touch each other: they push apart, and with a travel angle "
			.. "that tilts the hull. Turn on No-collide."):format(close))
	end
	if result.unsupported then
		warn("Centre of mass is outside the wheels: some wheels would lift.")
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
		-- The step check below keeps the whole vehicle inside what one physics step can follow. This cap only keeps one light
		-- wheel from costing all the others their damping.
		if num(cfg, "override_damping") <= 0 then
			local cmax = SSMath.wheelDamping(s.constant, wm, tickDt)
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
				warn("A wheel centre is already at/above the baseplate mass centre; cap skipped.")
			else
				limit = limit and math_min(limit, cap) or cap
			end
		end
		-- a very soft hand-set spring on a heavy hull asks for a preload longer than any map: stop at 10000 units
		s.preload = math_min(s.preload, 10000)
		plan.stations[i] = {
			wheel = w, centerL = centersL[i], radius = radii[i], wheelMass = wm,
			ratio = s.mass / math_max(wm, 1e-6),
			load = s.load, massShare = s.mass, constant = s.constant, damping = s.damping, springs = SS.SpringCount(s.constant, s.damping),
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
	if fit then
		plan.tailored, plan.ordinary, preloadTight, capped = fit.figures, fit.plain, false, 0
		plan.setWheelMass = fit.setsMass
		for _, st in ipairs(plan.stations) do
			local t = fit.at[st.wheel]
			st.arms, st.springL, st.stop, st.load = t.arms, t.springL, t.stop, t.load
			st.constant, st.damping, st.preload = t.constant, t.damping, t.preload
			st.springs, st.massShare = SS.SpringCount(t.constant, t.damping), t.load / gravity
			st.frequency, st.zeta, st.ratio = t.frequency, t.zeta, st.massShare / math_max(st.wheelMass, 1e-6)
		end
	end
	if preloadTight then
		warn("Preload is close to the spring length, so the spring has little room to move: raise Spring length.")
	end
	-- Physics-step stability (SSMath.stepCheck): a light hull on stiff, well damped springs can rattle itself apart.
	-- Automatic values are brought back under the limit (damping first); values the player set are kept and warned about.
	local stepMass = {}
	local function stepState()
		local st = {}
		for i, p in ipairs(plan.stations) do
			local t, u, rise = fit and fit.at[p.wheel], 1, 1
			if t then -- its spring acts along its arm's path, and a wheel on a slanted path is as hard to lift as a heavier one
				rise = math_max(t.path:Dot(up), 0.2)
				u = (t.springL - t.centerL):GetNormalized():Dot(t.path) / rise
			end
			st[i], stepMass[i] = { p.constant * u * u, p.damping * u * u }, wheelMasses[i] / (rise * rise)
		end
		return st
	end
	local q, qMode = SSMath.stepCheck(stepState(), xs, ys, stepMass, rigidM, Iroll, Ipitch, tickDt)
	plan.stepQ, plan.stepMode = q, qMode
	if q > SSMath.STEP_Q and not fit then -- a tailored layout keeps its own limit (tailor.lua)
		local ownK, ownC = num(cfg, "override_constant") > 0, num(cfg, "override_damping") > 0
		if ownK or ownC then
			warn(("Too stiff for one physics step on this hull (%s): it may rattle. Lower Spring constant or Damping."):format(qMode))
		else
			local sk, sd = SSMath.stabilize(stepState(), xs, ys, stepMass, rigidM, Iroll, Ipitch, tickDt)
			local cosT = math_max(cosA, 0.2)
			local ride = num(cfg, "ride_offset") / cosT
			for _, p in ipairs(plan.stations) do
				p.constant, p.damping = p.constant * sk, p.damping * sd
				p.springs = SS.SpringCount(p.constant, p.damping)
				if num(cfg, "override_preload") < 0 then p.preload = (p.preload - ride) / sk + ride end
				p.frequency = math.sqrt(p.constant / math_max(p.massShare, 1e-6)) / (2 * math.pi)
				p.zeta = p.damping / (2 * math.sqrt(p.constant * math_max(p.massShare, 1e-6)))
				if auto and auto.spring_length then plan.springLength = math_max(plan.springLength, math.ceil(p.preload / 0.7)) end
			end
			if sk < 1 then plan.frequency = plan.frequency * math.sqrt(sk) end
			plan.stepScale = { sk, sd }
			plan.stepQ = SSMath.stepCheck(stepState(), xs, ys, stepMass, rigidM, Iroll, Ipitch, tickDt)
			-- The limit does not depend on the hull's weight: springs, dampers and (with the Wheel mass slider) the wheels all
			-- scale with it. Roll and pitch are set by how far the wheels sit from the middle against how far the weight
			-- spreads (radius of gyration): each spring turns the hull (spread / gyration)^2 times harder than it lifts it.
			local function spread(ds, inertia)
				local s2 = 0
				for _, d in ipairs(ds) do s2 = s2 + d * d end
				local out, gyr = math.sqrt(s2 / math_max(#ds, 1)), math.sqrt(inertia / math_max(rigidM, 1e-6))
				return out, gyr, (out / math_max(gyr, 1e-6)) ^ 2
			end
			local eased = sd * (capped > 0 and cappedShare or 1) * 100
			local txt
			if qMode == "roll" then
				local out, gyr, x = spread(ys, Iroll)
				txt = sk < 1
					and ("Softened to %.1f Hz to stay stable in roll: the wheels sit %.0f out to each side and the weight spreads only %.0f, so the springs roll the hull %.0fx harder than they lift it. Weight on the baseplate does not change that; wheels closer in, or heavy parts further out, allow firmer."):format(plan.frequency, out, gyr, x)
					or ("Damping eased to %.0f%% to stay stable in roll: the wheels sit %.0f out to each side and the weight spreads only %.0f, so the springs roll the hull %.0fx harder than they lift it. Weight on the baseplate does not change that; wheels closer in, or heavy parts further out, allow more."):format(eased, out, gyr, x)
			elseif qMode == "pitch" then
				local out, gyr, x = spread(xs, Ipitch)
				txt = sk < 1
					and ("Softened to %.1f Hz to stay stable in pitch: the wheels sit %.0f fore and aft and the weight spreads only %.0f, so the springs pitch the hull %.0fx harder than they lift it. Weight on the baseplate does not change that; wheels closer together, or heavy parts further out, allow firmer."):format(plan.frequency, out, gyr, x)
					or ("Damping eased to %.0f%% to stay stable in pitch: the wheels sit %.0f fore and aft and the weight spreads only %.0f, so the springs pitch the hull %.0fx harder than they lift it. Weight on the baseplate does not change that; wheels closer together, or heavy parts further out, allow more."):format(eased, out, gyr, x)
			elseif qMode == "wheel" then
				txt = sk < 1
					and ("Softened to %.1f Hz to stay stable: the wheels are light for their springs. Heavier wheels (a lower Wheel mass slider) allow firmer."):format(plan.frequency)
					or ("Damping eased to %.0f%% to stay stable: the wheels are light for their springs. Heavier wheels (a lower Wheel mass slider) allow more."):format(eased)
			else
				txt = sk < 1
					and ("Softened to %.1f Hz to stay stable: one physics step cannot follow firmer springs on this hull. Lower Firmness."):format(plan.frequency)
					or ("Damping eased to %.0f%% to stay stable: one physics step cannot follow more on this hull. Lower Firmness."):format(eased)
			end
			note(txt)
		end
	end
	if firmLimited then
		note(("Firmness is at its limit for this build (%g Hz): the weight is high for how far apart the wheels are. Wider-set wheels or a lower hull make it flatter."):format(SSMotion.SIMPLE.fmax))
	end
	if result.limited then
		plan.springLimited = true
		note(("Springs at GMod's limit (%d of 50000 a wheel): this build is softer than asked. More wheels or less weight make it firmer."):format(SS.MaxSprings()))
	end
	-- after the physics-step guard eased damping, every wheel is under its own cap and that warning already gives the share
	if capped > 0 and not (plan.stepScale and plan.stepScale[2] < 1) then
		-- Why: a damper pushes its wheel by (damping x speed) every physics step, and past SSMath.wheelDamping that push
		-- overshoots and the wheel shakes. Only name controls the open menu has: the Wheel mass slider is in both.
		local fix
		if wheelRatio > 0 then
			fix = "Lower the Wheel mass slider (heavier wheels) or soften Firmness."
		elseif mass / #list / 2 > cappedMass * 1.2 then -- the slider at 2 would add mass to the lightest wheel
			fix = "Set the Wheel mass slider above 0 (about 2 to start) and Build will give every wheel more mass, or use heavier wheels."
		else
			fix = "Use heavier wheels, or soften Firmness."
		end
		note(("%d wheel(s) can only take %.0f%% of the damping this build wants: the lightest, %.0f kg, would shake with more. The ride is a little bouncier than planned. %s")
			:format(capped, cappedShare * 100, cappedMass, fix))
	end
	-- A tilted travel axis takes sin(angle) of each wheel's driving and braking force on the spring: scrubbing in turns
	-- then pumps it (measured with real ACF drive: front-wheel spin jitter in a turn about 3x at 45 deg, 2x at 20, vs 0).
	if math_abs(angle) > 20 and not fit then
		note(("Travel angle %.0f deg puts %.0f%% of each wheel's driving and braking force on its spring, so driven wheels shake in turns. 0 to 20 deg drives smoother.")
			:format(math_abs(angle), math_abs(sinA) * 100))
	end
	if offAxis > 0 and plan.axles > 0 then
		warn(("%d wheel(s) roll about an axis up to %.0f deg off the axle line: they will fight the bearing when driven. Re-angle them."):format(offAxis, worstAxis))
	end

	local ratio = (mass / #list) / math_max(wheelMassSum / #list, 1e-6)
	plan.ratio = ratio
	if ratio < 1 then
		note(("Wheels outweigh their share of hull (%.1f:1): steady, but bumps shove the hull. Raise the Wheel mass slider to 1 or more, or use lighter wheels."):format(ratio))
	end

	-- Whole-vehicle tip-over from the real geometry (any wheel size or placement): how hard a sideways or fore-aft push
	-- must be to roll it over its outer wheels. Below the tyres' grip (plan.grip, at most 0.907 g) a hard turn can flip it.
	if plan.axles > 0 then
		local mounts = 0
		for _, w in ipairs(list) do mounts = mounts + hullMounts(w, base, plan.hull) end
		if mounts > 0 then
			plan.hullMounts = mounts
			note(("Build replaces %d wheel mount%s on other hull parts (old axles or arms)."):format(
				mounts, mounts == 1 and "" or "s"))
		end
	end

	-- the tyres' surface friction (mean over the wheels), for the handling readout (handling.lua)
	local fsum, fn = 0, 0
	for _, st in ipairs(plan.stations) do
		local po = st.wheel:GetPhysicsObject()
		local f = SS.SurfaceFriction(IsValid(po) and po.GetMaterial and po:GetMaterial())
		if f then fsum, fn = fsum + f, fn + 1 end
	end
	plan.mu = fn > 0 and fsum / fn or nil
	-- the most sideways or fore-aft push the tyres can give, in g (measured: handling.lua); a vehicle that needs more than
	-- that to tip cannot be rolled by turning or braking on flat ground
	plan.grip = SSHandling.combine(plan.mu or 1, SSHandling.GROUND)
	local veh = { mass = mass, wheelMass = wheelMassSum, swing = swing, stations = {}, h = 0, Iroll = Iroll, Ipitch = Ipitch }
	for i, st in ipairs(plan.stations) do
		local z = (centersL[i] - comL):Dot(up)
		veh.h = veh.h - z / #list
		if not (lifted and lifted[i]) then
			veh.stations[#veh.stations + 1] = { x = xs[i], y = ys[i], z = z, r = st.radius, k = st.constant, c = st.damping,
				m = st.massShare, wm = st.wheelMass }
		end
	end
	plan.vehicle = veh -- what motion.lua judges: the wheels that carry the hull
	local tip = SSMotion.tipping(veh)
	plan.tipLat, plan.tipLong = tip.lat, tip.long
	local worst = math_min(tip.lat, tip.long)
	if worst < plan.grip then
		local sideways = tip.lat <= tip.long
		local tell = worst < SSMotion.HARD and warn or note -- flips in an ordinary hard turn, or only at the tyres' limit
		tell(("Can flip %s at %.2f g, and the tyres grip up to %.2f g: the weight sits %.0f above the ground, the wheels reach only %.0f %s. Wider-set wheels or lower weight fix it; springs barely help."):format(
			sideways and "sideways" or "end over end", worst, plan.grip, tip.H, sideways and tip.side or tip.ends, sideways and "to each side" or "fore and aft"))
	end
	-- Weight ahead of the wheels' middle keeps a tracked vehicle turning after the steering is released (measured with
	-- selftest ss_steertest.lua: weight 21 ahead kept turning ~100 deg, centred ~69, 21 behind ~46; springs change it
	-- by ~10%). Tell the builder when it is more than 15% of the half wheelbase.
	local xmin, xmax, xsum = math.huge, -math.huge, 0
	for _, x in ipairs(xs) do xmin, xmax, xsum = math_min(xmin, x), math_max(xmax, x), xsum + x end
	local ahead, half = -xsum / #xs, (xmax - xmin) / 2
	plan.weightAhead = ahead
	if half > 1 and ahead > 0.15 * half then
		note(("The weight sits %.0f ahead of the middle of the wheels, so it keeps turning after you let go of the steering. Wheels further forward (or weight further back) make turns stop sooner."):format(ahead))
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

-- homeW: where the wheel's centre belongs (nil: where it is now). The game takes the rope's length from this call.
local function rope(base, wheel, centerLocal, anchorW, addLength, rigid, homeW)
	local lpos = base:WorldToLocal(anchorW)
	local length = anchorW:Distance(homeW or wheel:GetPhysicsObject():LocalToWorld(centerLocal))
	return constraint.Rope(base, wheel, 0, 0, lpos, centerLocal, length, addLength, 0, 0, "cable/cable", rigid)
end

-- A phys_spring (every Elastic) delivers at most SPRING_MAX of stiffness, whatever constant it is given: measured
-- natively (selftest ss_stiffprobe.lua), 40000 is delivered in full and 60000 or 150000 give 50000, for wheels of 50 to
-- 400 kg and hulls of 1100 to 4400 kg. A stiffer wheel gets several springs side by side, each under the cap; they add
-- up, and they are plain Elastics, so a dupe works the same on a server without this tool. Its damping stops the same way
-- at DAMPER_MAX: one spring asked for 20000 gave 10000, for loads of 300 and 760 kg.
-- Each spring is an entity (one edict) but cheap to simulate: measured natively (selftest ss_springcost.lua) about
-- 0.23 us per spring per physics step, awake. smarter_suspension_max_springs caps the springs per wheel (default 10:
-- 500000 per wheel, about 17 t on 12 wheels at 3 Hz or 38 t at 2 Hz; a 12-wheel tank adds at most 108 edicts).
local SPRING_MAX, DAMPER_MAX = 50000, 10000
SS.SpringMax = SPRING_MAX
local maxSprings = CreateConVar and CreateConVar("smarter_suspension_max_springs", "10", { FCVAR_ARCHIVE, FCVAR_NOTIFY },
	"Smarter Suspension: most springs side by side on one wheel (each phys_spring gives at most 50000 of stiffness)", 1, 50)
function SS.MaxSprings()
	local n = maxSprings and maxSprings.GetInt and tonumber(maxSprings:GetInt())
	return (n and n >= 1) and math.floor(n) or 10
end
function SS.SpringCount(k, c) -- the springs side by side that deliver this much stiffness and damping
	local need = math_max((tonumber(k) or 0) / SPRING_MAX, (tonumber(c) or 0) / DAMPER_MAX)
	return math_min(SS.MaxSprings(), math_max(1, math.ceil(need - 1e-9)))
end

local function spring(plan, st, centerLocal, travelW)
	local base, wheel = plan.base, st.wheel
	local isW = wheel:GetPhysicsObject():LocalToWorld(centerLocal)
	local centerW = st.springL and base:LocalToWorld(st.centerL) or isW -- a tailored one is made at the place it was tested at
	local anchorL = st.springL or base:WorldToLocal(centerW + travelW * plan.springLength)
	if st.springL then travelW = (base:LocalToWorld(anchorL) - centerW):GetNormalized() end -- a tailored spring may slant
	-- Natural length = built length + preload: create it with the wheel pulled away from the
	-- anchor by the preload, then put the wheel back where the player placed it.
	local tmpPos = wheel:GetPos() + (centerW - isW) - travelW * st.preload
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
-- The stop of a held spring (tailor.lua): made with the wheel moved towards the anchor, so that it pulls at the built height.
local function stopSpring(plan, st, centerLocal)
	local base, wheel = plan.base, st.wheel
	local isW, centerW = wheel:GetPhysicsObject():LocalToWorld(centerLocal), base:LocalToWorld(st.centerL)
	local towards = (base:LocalToWorld(st.springL) - centerW):GetNormalized()
	return withPoses(wheel, wheel:GetPos() + (centerW - isW) + towards * st.stop.p, wheel:GetAngles(), base, base:GetPos(), base:GetAngles(), function()
		return constraint.Elastic(wheel, base, 0, 0, centerLocal, st.springL, st.stop.k, st.stop.c, 0, "cable/cable", 0, true)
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
	rope = 50, link = 50, mass = 5,
}
SS.PaceBudget, SS.PaceCost = PACE_BUDGET, COST

-- Runs fn in the next tick. A delay of 0 is not enough: inside a tick the game's clock stands still, so such a timer is already due
-- and can fire again in the same tick. Measured on a dedicated server: a search that rests between slices ran 6596 slices in one
-- tick, 42 seconds; with any delay at all, one a tick.
function SS.NextTick(fn) timer.Simple(0.001, fn) end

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

local function putBack(masses)
	for _, om in ipairs(masses) do
		if IsValid(om[1]) then
			om[1]:GetPhysicsObject():SetMass(om[2])
			if duplicator then duplicator.StoreEntityModifier(om[1], "mass", { Mass = om[2] }) end
		end
	end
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
	local oldMasses, regrouped = job.oldMasses, {}
	if plan.wheelRatio > 0 or plan.setWheelMass then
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
		spend(plan.axles > 0 and COST.posed or COST.mass)
		alive()
		if passesProps(wheel) ~= plan.nocollide then
			noCollideAll(wheel, plan.nocollide)
			if plan.nocollide then regrouped[#regrouped + 1] = wheel end
		end
		if plan.axles > 0 then keep(bearing(plan, st)) end
		local pieces = { { COST.rope, 1 }, { COST.rope, -1 }, { COST.posed + ((st.springs or 1) - 1) * COST.spring, "spring" } }
		if st.stop then pieces[#pieces + 1] = { COST.posed, "stop" } end
		if st.upLimit then pieces[#pieces + 1] = { COST.rope, "up" } end
		if st.droopLimit then pieces[#pieces + 1] = { COST.rope, "droop" } end
		for _, pc in ipairs(pieces) do
			spend(pc[1])
			alive()
			local travelW = worldDir(base, plan.travelL):GetNormalized()
			local centerLocal = wheelCenterLocal(wheel)
			local centerW = st.arms and base:LocalToWorld(st.centerL) or wheel:GetPhysicsObject():LocalToWorld(centerLocal)
			local kind = pc[2]
			if kind == "spring" then
				for _, c in ipairs(spring(plan, st, centerLocal, travelW) or {}) do keep(c) end
			elseif kind == "stop" then
				keep(stopSpring(plan, st, centerLocal))
			elseif kind == "up" then
				keep(rope(base, wheel, centerLocal, centerW - travelW * R, st.upLimit, false, centerW))
			elseif kind == "droop" then
				keep(rope(base, wheel, centerLocal, centerW + travelW * R, st.droopLimit, false, centerW))
			else
				local armW = worldDir(base, plan.armL):GetNormalized()
				local rightW = worldDir(base, plan.right):GetNormalized()
				keep(rope(base, wheel, centerLocal, st.arms and base:LocalToWorld(st.arms[kind == 1 and 1 or 2])
					or centerW + (armW * side + rightW * kind) * (R / math.sqrt(2)), 0, true, centerW))
			end
		end
	end
	for _, l in ipairs(plan.links or {}) do
		spend(COST.link)
		alive()
		keep(link(plan.stations[l[1]].wheel, plan.stations[l[2]].wheel, plan.nocollide))
	end
	-- What a later SS.Swap puts in this build's place. The player pressed Build once, so one undo takes back whichever stands.
	plan.entry = job.entry or { parts = {}, masses = {} }
	if job.entry then
		plan.entry.parts = created
		for _, om in ipairs(oldMasses) do table.insert(plan.entry.masses, 1, om) end -- the oldest is put back last
		if IsValid(ply) then for _, c in ipairs(created) do ply:AddCleanup("constraints", c) end end
	elseif IsValid(ply) then
		local entry = plan.entry
		undo.Create("Smarter Suspension")
		undo.AddFunction(function()
			for _, c in ipairs(entry.parts) do if IsValid(c) then c:Remove() end end
			putBack(entry.masses)
			return #entry.parts > 0
		end)
		for _, c in ipairs(created) do
			undo.AddEntity(c)
			ply:AddCleanup("constraints", c)
		end
		for _, e in ipairs(job.spawned or {}) do undo.AddEntity(e) end -- generated wheels: one undo takes it all
		if #regrouped > 0 then
			undo.AddFunction(function()
				for _, r in ipairs(regrouped) do if IsValid(r) then noCollideAll(r, false) end end
			end)
		end
		if #oldMasses > 0 then
			undo.AddFunction(function() putBack(oldMasses) end)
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
	putBack(job.oldMasses)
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
		SS.NextTick(drive)
		return
	end
	local left = {}
	for _, job in ipairs(jobs) do
		if step(job) then left[#left + 1] = job end
	end
	jobs = left
	if #jobs > 0 then
		driving = true
		SS.NextTick(drive)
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
function SS.Build(ply, base, wheels, cfg, onBuilt, onFailed, opts)
	local plan, err = SS.Plan(base, wheels, cfg, opts)
	if not plan then return nil, err end
	SS.CancelBuild(base)
	local gone = {}
	for _, st in ipairs(plan.stations) do SS.RemoveLinks(st.wheel, base, plan.axles == 0, gone, plan.hull) end
	if plan.links then SS.RemoveWheelLinks(plan.wheels, gone) end
	plan.removed, plan.created, plan.ticks, plan.sliceMs, plan.cfg = #gone, 0, 0, {}, cfg
	for _, e in ipairs(opts and opts.gone or {}) do gone[#gone + 1] = e end -- old generated wheels: wait until gone
	local spawned = opts and opts.spawned
	local function failed(p, reason) -- a generated build that fails takes its new wheels with it
		for _, e in ipairs(spawned or {}) do if IsValid(e) then e:Remove() end end
		if onFailed then onFailed(p, reason) end
	end
	local job = { base = base, plan = plan, created = {}, oldMasses = {}, onBuilt = onBuilt, onFailed = failed,
		spawned = spawned, entry = opts and opts.entry }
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
		SS.NextTick(drive)
	end
	return plan, {}
end

-- Puts the suspension worked out for this vehicle (SS.Tailor) in the place of the one `plan` built: same wheels, same settings,
-- same way forward, same undo. Returns nil when there is none it can use; what stands is not touched then.
function SS.Swap(ply, plan, onBuilt, onFailed)
	local wheels = {}
	for i, st in ipairs(plan.stations) do wheels[i] = st.wheel end
	local opts = { frame = { plan.forward, plan.up, plan.right }, standing = true, entry = plan.entry }
	local new, err = SS.Plan(plan.base, wheels, plan.cfg, opts)
	if not new or not new.tailored then return nil, err end
	return SS.Build(ply, plan.base, wheels, plan.cfg, onBuilt, onFailed, opts)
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

-- Generated wheels ---------------------------------------------------------------------------------------------
-- With only a baseplate picked, the tool makes the wheels itself (layout.lua says where, how big and how heavy). The
-- preview plans stand-in wheels at those spots through the same SS.Plan as a real build, so what the HUD and the world
-- show is exactly what deploying makes; deploying spawns real wheels there and builds on them.

-- Make a prop's physics a sphere of radius r and mass m, exactly as the Make Spherical tool does, and store its dupe
-- data, so the wheel pastes as a sphere wherever Make Spherical (or this addon, below) is installed. When Make Spherical
-- is installed its own function does it.
function SS.MakeSpherical(ent, r, m)
	local data = SSShape.sphereData(r, m, ent:OBBCenter(), r)
	if MakeSpherical and MakeSpherical.ApplySphericalCollisions then
		MakeSpherical.ApplySphericalCollisions(nil, ent, data)
		return
	end
	local po = ent:GetPhysicsObject()
	local mat = IsValid(po) and po:GetMaterial() or "default"
	local moving = not IsValid(po) or po:IsMoveable()
	ent:PhysicsInitSphere(data.radius, mat)
	ent:SetCollisionBounds(Vector(-data.radius, -data.radius, -data.radius), Vector(data.radius, data.radius, data.radius))
	po = ent:GetPhysicsObject()
	if IsValid(po) then
		po:SetMass(data.mass)
		po:EnableMotion(moving)
		po:Wake()
	end
	duplicator.StoreEntityModifier(ent, SSShape.SPHERE_MOD, data)
end

-- Dupes: without Make Spherical installed, this addon applies its dupe data itself (the same steps; it registers only
-- if Make Spherical has not, and Make Spherical loading later replaces it with its own). The marker is kept as it is.
if duplicator and duplicator.RegisterEntityModifier then
	if not (duplicator.EntityModifiers and duplicator.EntityModifiers[SSShape.SPHERE_MOD]) then
		duplicator.RegisterEntityModifier(SSShape.SPHERE_MOD, function(_, ent, data)
			if not (IsValid(ent) and type(data) == "table" and data.enabled) then return end
			local mass = tonumber(data.mass)
			SS.MakeSpherical(ent, data.radius, mass and mass > 0 and mass or ent:GetPhysicsObject():GetMass())
		end)
	end
	duplicator.RegisterEntityModifier(SSShape.MARK_MOD, function(_, ent, data)
		duplicator.StoreEntityModifier(ent, SSShape.MARK_MOD, { generated = true })
	end)
end

-- The stock tyre nearest a diameter, and its axle.
function SS.WheelModel(d) return SSShape.pick(d, util.IsValidModel) end

-- A wheel that is not there yet: just what SS.Plan reads from a wheel (where it is, its size, mass and inertia).
local Stand, StandPhys = {}, {}
Stand.__index, StandPhys.__index = Stand, StandPhys
function Stand:IsValid() return true end
function Stand:GetParent() return nil end
function Stand:EntIndex() return 0 end
function Stand:GetPos() return self.pos end
function Stand:GetAngles() return self.ang end
function Stand:LocalToWorld(v) return (LocalToWorld(v, Angle(0, 0, 0), self.pos, self.ang)) end
function Stand:OBBMins() return Vector(-self.r, -self.w / 2, -self.r) end
function Stand:OBBMaxs() return Vector(self.r, self.w / 2, self.r) end
function Stand:GetPhysicsObject() return self.phys end
function StandPhys:IsValid() return true end
function StandPhys:GetMassCenter() return Vector(0, 0, 0) end
function StandPhys:LocalToWorld(v) return self.wheel:LocalToWorld(v) end
function StandPhys:GetMass() return self.wheel.m end
function StandPhys:GetMaterial() return SS.WHEEL_MATERIAL end -- what deploying gives it (construct.SetPhysProp below)
function StandPhys:GetInertia() return Vector(SSLayout.inertia(self.wheel.r, self.wheel.m)) end
function SS.StandIn(pos, ang, r, w, m)
	local s = setmetatable({ pos = pos, ang = ang, r = r, w = w, m = m, standIn = true }, Stand)
	s.phys = setmetatable({ wheel = s }, StandPhys)
	return s
end

-- Generated wheels this baseplate already has (directly constrained to it), as a list and a set.
function SS.GeneratedWheels(base)
	local list, set = {}, {}
	for _, con in pairs(base.Constraints or {}) do
		if IsValid(con) then
			for i = 1, 4 do
				local e = con["Ent" .. i]
				if IsValid(e) and e ~= base and not set[e] and e.EntityMods and e.EntityMods[SSShape.MARK_MOD] then
					set[e] = true
					list[#list + 1] = e
				end
			end
		end
	end
	return list, set
end

-- The box corners of a set of props, base-local, and how far such points reach along three base-local axes.
local function corners(base, ents)
	local out = {}
	for _, e in ipairs(ents) do
		local mn, mx = e:OBBMins(), e:OBBMaxs()
		for c = 0, 7 do
			local corner = Vector(c % 2 == 0 and mn.x or mx.x, c % 4 < 2 and mn.y or mx.y, c < 4 and mn.z or mx.z)
			out[#out + 1] = base:WorldToLocal(e:LocalToWorld(corner))
		end
	end
	return out
end
local function extent(points, fwd, right, up)
	local box = { x0 = math.huge, x1 = -math.huge, y0 = math.huge, y1 = -math.huge, z0 = math.huge, z1 = -math.huge }
	for _, p in ipairs(points) do
		local x, y, z = p:Dot(fwd), p:Dot(right), p:Dot(up)
		box.x0, box.x1 = math_min(box.x0, x), math_max(box.x1, x)
		box.y0, box.y1 = math_min(box.y0, y), math_max(box.y1, y)
		box.z0, box.z1 = math_min(box.z0, z), math_max(box.z1, z)
	end
	return box
end

-- Everything that makes up the hull's shape: the baseplate, every prop physically held to it and everything parented
-- to any of those (parented armour has no physical weight but is the hull's real outline).
local function hullShape(base, hull)
	local out, seen = {}, {}
	local function add(e)
		if seen[e] or not IsValid(e) then return end
		seen[e] = true
		out[#out + 1] = e
		for _, child in ipairs(e:GetChildren()) do add(child) end
	end
	add(base)
	for e in pairs(hull) do add(e) end
	return out
end

-- The generated suspension for this baseplate, planned but not made: layout, frame, hull box and stand-in wheels.
function SS.Generate(base, cfg)
	local auto
	cfg, auto = SS.Effective(cfg or {})
	-- Automatic: five a side (11 props with the baseplate). On four plates from 500 to 3000 kg four a side that turn as easily were
	-- rougher. Wheels of a size the player set: as many as fit.
	if (tonumber(cfg.gen_wheels) or 0) < 1 and (tonumber(cfg.gen_diameter) or 0) <= 0 then cfg = setmetatable({ gen_wheels = 5 }, { __index = cfg }) end
	if not IsValid(base) or not IsValid(base:GetPhysicsObject()) then return nil, "Select a baseplate (right click)." end
	if IsValid(base:GetParent()) then return nil, "The baseplate is parented; pick the physical baseplate." end
	local old, oldSet = SS.GeneratedWheels(base)
	local up = nearestAxis(localDir(base, Vector(0, 0, 1)))
	local mass, comW, _, _, body = SS.CollectSprung(base, oldSet, worldDir(base, up):GetNormalized())
	local shape = corners(base, hullShape(base, body.hull))
	-- forward: the hull's longer flat axis (the wheel rows run along it); Front direction flips or swaps it as usual
	local flat = {}
	for _, a in ipairs(AXES) do
		if math_abs(a:Dot(up)) < 0.5 and a.x + a.y + a.z > 0 then flat[#flat + 1] = a end
	end
	local probe = extent(shape, flat[1], flat[2], up)
	local fwd = (probe.y1 - probe.y0 > probe.x1 - probe.x0) and flat[2] or flat[1]
	if num(cfg, "swap_axes") ~= 0 then fwd = fwd == flat[1] and flat[2] or flat[1] end
	fwd = Vector(fwd)
	if (num(cfg, "flip_front") ~= 0) ~= (SS.GunFront(base, fwd) < 0) then fwd = -fwd end
	local right = fwd:Cross(up)
	local box = extent(shape, fwd, right, up)
	-- With the gap automatic, the rows stand beside the parts that carry the weight (the baseplate and the props held
	-- to it), tucked under parented armour: each spring rolls the hull by (wheel spread / weight spread)^2 times what
	-- it lifts, so wheels out past wide armour leave the step guard nothing but soft springs and little damping.
	-- The tip-over widening in the layout still pushes them out when the hull needs it. Length and height keep the
	-- full outline (the ghost hull and Hull height are measured from it).
	local layBox = box
	if auto ~= nil and auto.gen_gap then
		local held = { base }
		for e in pairs(body.hull) do if IsValid(e) then held[#held + 1] = e end end
		local core = extent(corners(base, held), fwd, right, up)
		if core.y1 > core.y0 and (core.y0 > box.y0 or core.y1 < box.y1) then
			layBox = { x0 = box.x0, x1 = box.x1, y0 = math_max(box.y0, core.y0), y1 = math_min(box.y1, core.y1),
				z0 = box.z0, z1 = box.z1 }
		end
	end
	local comL = base:WorldToLocal(comW)
	local grip = SSHandling.combine(SS.SurfaceFriction(SS.WHEEL_MATERIAL) or 1.337, SSHandling.GROUND)
	local lay = SSLayout.layout(layBox, cfg, mass, { com = { x = comL:Dot(fwd), y = comL:Dot(right), z = comL:Dot(up) },
		grip = grip, autoGap = auto ~= nil and auto.gen_gap == true })
	local angW = worldDir(base, fwd):AngleEx(worldDir(base, up)) -- wheel x along the hull, axle (y) across it
	local upW = worldDir(base, up):GetNormalized()
	local wheels, buried = {}, 0
	for i, slot in ipairs(lay.slots) do
		local centerL = fwd * slot.x + right * slot.y + up * slot.z
		local c = base:LocalToWorld(centerL)
		wheels[i] = SS.StandIn(c, angW, slot.r, 2 * slot.r, lay.mass)
		-- How deep the wheel would sit in the map: the hull is held at Hull height above a ground the wheels define, so
		-- a hull resting on the floor puts them in it, and the physics would throw the vehicle when they appear.
		if util and util.TraceLine then
			local tr = util.TraceLine({ start = c + upW * 2 * slot.r, endpos = c - upW * (slot.r + 1), mask = MASK_SOLID_BRUSHONLY })
			if tr and tr.Hit and not tr.StartSolid then
				buried = math_max(buried, (tr.HitPos - (c - upW * slot.r)):Dot(upW))
			end
		end
	end
	local model, axle = SS.WheelModel(lay.d)
	return { lay = lay, box = box, frame = { fwd, up, right }, wheels = wheels, old = old, oldSet = oldSet, mass = mass,
		buried = buried, model = model, axle = axle }
end

-- Generated wheels already stand where Ride height puts the hull (layout.lua adds it to Hull height), so the springs
-- must not add it again: the plan and the build get the settings with it at 0.
local function heldAsPlaced(cfg)
	local c = {}
	for k, v in pairs(cfg or {}) do c[k] = v end
	c.ride_offset = 0
	return c
end

-- Plan for the preview: the same SS.Plan a build runs, on the stand-in wheels.
function SS.PlanGenerated(base, cfg)
	local gen, err = SS.Generate(base, cfg)
	if not gen then return nil, err end
	local plan, perr = SS.Plan(base, gen.wheels, heldAsPlaced(cfg), { exclude = gen.oldSet, frame = gen.frame })
	if not plan then return nil, perr end
	plan.gen = gen
	if gen.buried > 0.5 then table.insert(plan.warnings, 1, SS.BuriedText(gen.buried)) end
	local lay = gen.lay
	if lay.widened > 0.5 then
		plan.notes[#plan.notes + 1] = ("Wheels set %.0f further out than the gap asks, so it slides before it can tip (the weight is %.0f above the ground)."):format(lay.widened, lay.comH)
	end
	if lay.n % 2 == 0 then
		plan.notes[#plan.notes + 1] = ("%d wheels a side turn exactly like %d (same spread from the middle): one fewer is lighter for the same driving."):format(lay.n, lay.n - 1)
	end
	if lay.n > SSLayout.MAX_PER_SIDE then
		plan.notes[#plan.notes + 1] = ("%d wheels a side act %.0f%% like a track, %d act %.0f%%: the extra %d props and their springs cost the server for little."):format(
			lay.n, lay.match * 100, SSLayout.optimalCount(), SSLayout.trackMatch(SSLayout.optimalCount()) * 100, 2 * (lay.n - SSLayout.optimalCount()))
	end
	return plan
end

-- The wheels already hung on this baseplate by an earlier build (they carry the tool's axle bearing), so a finished
-- vehicle can be tuned again from its baseplate alone.
function SS.WheelsOf(base)
	local out, seen = {}, {}
	for _, con in pairs(base.Constraints or {}) do
		if IsValid(con) and isBearing(con) then
			local w = con.Ent1 == base and con.Ent2 or con.Ent1
			if IsValid(w) and w ~= base and not seen[w] then seen[w], out[#out + 1] = true, w end
		end
	end
	return out
end

-- The physical prop a click on any part of a vehicle means: up the parents from the part that was hit, and from a wheel
-- this tool hung to the baseplate it hangs on.
function SS.FindBase(ent)
	for _ = 1, 64 do
		local parent = ent:GetParent()
		if not IsValid(parent) then break end
		ent = parent
	end
	if #SS.WheelsOf(ent) >= 2 then return ent end
	for _, con in pairs(ent.Constraints or {}) do
		if IsValid(con) and isBearing(con) then
			local other = con.Ent1 == ent and con.Ent2 or con.Ent1
			if IsValid(other) and #SS.WheelsOf(other) >= 2 then return other end
		end
	end
	return ent
end

-- Is this prop a wheel? Driven by an ACF gearbox, made spherical, or round: as wide as it is tall, standing upright, and
-- either called a wheel or filling its box like a cylinder (pi / 4 = 0.785; a square plate fills it all).
local function looksLikeWheel(e, upW)
	if next(e.ACF_Gearboxes or {}) ~= nil then return true end
	local sphere = e.EntityMods and e.EntityMods[SSShape.SPHERE_MOD]
	if sphere and sphere.enabled ~= false then return true end
	local mn, mx = e:OBBMins(), e:OBBMaxs()
	local size, axle, d = mx - mn, SSShape.axleOf(mn, mx)
	local flat = {}
	for i, s in ipairs({ size.x, size.y, size.z }) do if i ~= axle then flat[#flat + 1] = s end end
	if d < 6 or math_min(flat[1], flat[2]) < 0.9 * d then return false end
	local axisW = worldDir(e, axle == 1 and Vector(1, 0, 0) or axle == 2 and Vector(0, 1, 0) or Vector(0, 0, 1))
	if math_abs(axisW:GetNormalized():Dot(upW)) > 0.5 then return false end -- lying flat: a turret ring, a hatch
	local model = string.lower(e:GetModel() or "")
	if model:find("wheel", 1, true) or model:find("tire", 1, true) or model:find("tyre", 1, true) then return true end
	local volume = e:GetPhysicsObject():GetVolume()
	local fill = volume and volume / math_max(size.x * size.y * size.z, 1e-6) or 0
	return fill > 0.68 and fill < 0.85
end

-- The wheels a player placed for this baseplate, so nobody has to click each one: the ones an earlier build hung on it,
-- else every loose wheel in or beside the hull. Left out: parented and welded props, wheels that belong to another
-- vehicle, and wheels that do not reach the ground row (sprockets, idlers, return rollers).
-- allowed(ent) (optional) says which props the player may use.
function SS.FindWheels(base, allowed)
	local function mine(e) return not allowed or allowed(e) end
	local hung = {}
	for _, w in ipairs(SS.WheelsOf(base)) do if mine(w) then hung[#hung + 1] = w end end
	if #hung >= 2 then return hung end
	local up = nearestAxis(localDir(base, Vector(0, 0, 1)))
	local upW = worldDir(base, up):GetNormalized()
	local _, _, _, _, body = SS.CollectSprung(base, {}, upW)
	local lo, hi
	for _, e in ipairs(hullShape(base, body.hull)) do
		local a, b = e:WorldSpaceAABB()
		lo = lo and Vector(math_min(lo.x, a.x), math_min(lo.y, a.y), math_min(lo.z, a.z)) or a
		hi = hi and Vector(math_max(hi.x, b.x), math_max(hi.y, b.y), math_max(hi.z, b.z)) or b
	end
	local function ours(e) -- held to this hull, or to nothing at all; never by a weld
		local free = true
		for _, con in pairs(e.Constraints or {}) do
			if IsValid(con) and con.Type ~= "NoCollide" then
				if con.Type == "Weld" then return false end
				free = false
			end
		end
		return free or body.hull[e] == true
	end
	local found, bottoms = {}, {}
	local pad = Vector(40, 40, 40)
	for _, e in ipairs(ents.FindInBox(lo - pad, hi + pad)) do
		if e ~= base and not e:IsPlayer() and not e:IsWorld() and not IsValid(e:GetParent())
			and IsValid(e:GetPhysicsObject()) and ours(e) and looksLikeWheel(e, upW) and mine(e) then
			local r = wheelRadius(e)
			local low = e:LocalToWorld(wheelCenterLocal(e)):Dot(upW) - r
			found[#found + 1] = { e = e, low = low, r = r }
			bottoms[#bottoms + 1] = low
		end
	end
	table.sort(bottoms)
	local ground = bottoms[math.ceil(#bottoms / 2)]
	local out = {}
	for _, w in ipairs(found) do
		if math_abs(w.low - ground) <= 0.35 * w.r then out[#out + 1] = w.e end
	end
	return out
end

-- One suspension for one vehicle (tailor.lua): rope ends, spring ends, springs, damping, preload and wheel mass worked out
-- for this hull's weight, balance and wheels, for every lean that Firmness can ask for. Kept on the baseplate, dupes included
-- (record.lua). The springs are worked out again whenever the vehicle or its ride height changes; when none of the layouts
-- suits it any more, the plan falls back to ordinary springs and says why.
SS.TailorTries = 300
SS.TailorHand = { "frequency", "damping_ratio", "bias", "mode", "auto_angle", "arm_length", "spring_length",
	"override_constant", "override_damping", "override_preload" } -- springs set by hand in the advanced menu
local OWN_MOD = "SmarterSuspensionOwn"
local FREE = { "own", "asked" } -- who let the search set the wheels' weight: the tool made the wheels, or the player ticked the box
local tailored = setmetatable({}, { __mode = "k" })

-- Ordinary springs on the same test drive, at the player's Firmness: between the two nearest of the five that were driven.
local function ordinaryAt(plain, firmness)
	local x = math_max(0, math_min(100, firmness)) / 25
	local i = math_min(3, math.floor(x))
	local a, b, out = plain[i + 1], plain[i + 2], {}
	for _, k in ipairs(SSRecord.PLAIN) do out[k] = a[k] + (b[k] - a[k]) * (x - i) end
	return out
end
-- The two ride dials choose among the layouts. It may lean as much as Firmness asks, or as ordinary springs do there if they cannot be
-- that flat: so it is not rougher than they are at the same Firmness. Firmer never leans more, even where the ordinary springs would.
local function pickFor(choices, cfg, plain)
	local F, most = num(cfg, "firmness"), math.huge
	local function allow(f) most = math_min(most, math_max(SSMotion.targetLean(f), plain and ordinaryAt(plain, f).lean or 0)) end
	for f = 0, F, 25 do allow(f) end
	allow(F)
	return SSTailor.pick(choices, most, num(cfg, "ride_reverse") / 100, num(cfg, "hold_flat") ~= 0)
end

-- The vehicle as the simulator sees it. own: the wheels' weight is free. offset: how much higher than built the hull should ride.
local function inputsOf(base, plan, own, offset)
	local n = #plan.stations
	local H = { mass = plan.mass, wheels = {}, axles = 0, kmax = SS.SpringMax * SS.MaxSprings(), tick = engine.TickInterval() }
	if own then H.mwlo, H.mwhi = math_max(3, plan.mass * 0.16 / n), math_max(6, plan.mass * 0.8 / n) end
	H.Ir, H.Ip = math_max(plan.inertia[2], 1), math_max(plan.inertia[3], 1)
	local order = {}
	for i, st in ipairs(plan.stations) do
		local d = st.centerL - plan.comL
		H.wheels[i] = { x = d:Dot(plan.forward), y = d:Dot(plan.right), z = d:Dot(plan.up) - offset, r = math.floor(st.radius * 2 + 0.5) / 2, m = st.wheelMass, Q = st.load }
		order[i] = H.wheels[i]
	end
	table.sort(order, function(a, b) return a.x < b.x end)
	local last
	for _, w in ipairs(order) do -- wheels side by side share one layout, mirrored
		if not last or w.x - last > 0.5 * w.r then H.axles, last = H.axles + 1, w.x end
		w.ax = H.axles
	end
	local lo, hi = base:OBBMins(), base:OBBMaxs()
	local b = { math.huge, -math.huge, math.huge, 0 }
	for i = 0, 7 do
		local c = Vector(i % 2 < 1 and lo.x or hi.x, i % 4 < 2 and lo.y or hi.y, i < 4 and lo.z or hi.z) - plan.comL
		local x, y, z = c:Dot(plan.forward), c:Dot(plan.right), c:Dot(plan.up)
		b[1], b[2], b[3], b[4] = math_min(b[1], x), math_max(b[2], x), math_min(b[3], z), math_max(b[4], math_abs(y))
	end
	H.box = b
	local extra, now = #(plan.links or {}), 0
	for _, st in ipairs(plan.stations) do now = now + 3 + st.springs end
	return H, extra, now + extra
end
local function refusal(plan) -- vehicles that keep ordinary springs
	if plan.axles == 0 then return "Car wheels keep ordinary springs: your own steering holds them." end
	if plan.lifted then return "Ordinary springs suit this vehicle: some wheels sit clear of the ground." end
	if plan.unsupported then return "Ordinary springs suit this vehicle: its weight is outside the wheels." end
	if plan.gravity ~= 600 then return "Ordinary springs suit this map: its gravity is not the usual one." end
end

-- what each wheel gets from layout c, worked out once
local function madeOf(fit, c)
	if fit.ready[c] then return fit.ready[c] end
	local origin, fwd, up, rgt = fit.comL, fit.frame[1], fit.frame[2], fit.frame[3]
	local function at(p) return origin + fwd * p[1] + rgt * p[2] + up * p[3] end
	local out = {}
	for i, w in ipairs(c.vehicle.wheels) do
		local e, g = w.e[1], w.g
		out[i] = { path = fwd * (g[7] / g[10]) + rgt * (g[8] / g[10]) + up * (g[9] / g[10]), centerL = fit.stations[i].centerL - up * fit.offset,
			wheelMass = fit.own and w.m or nil, arms = { at(w.a[1]), at(w.a[2]) }, springL = at(e.a), stop = e.stop, constant = e.k, damping = e.c, preload = e.p, load = w.Q,
			frequency = c.P[w.ax].f, zeta = w.cw / (2 * math.sqrt(w.kw * math_max(w.Q / fit.gravity, 1e-3))) }
	end
	fit.ready[c] = out
	return out
end

local function weighed(P, H) -- a layout with its wheels at a weight this vehicle allows
	local out = { mw = P.mw and H.mwlo and math_max(H.mwlo, math_min(H.mwhi, P.mw)) or nil }
	for ax, p in ipairs(P) do out[ax] = p end
	return out
end

-- The same layouts on the vehicle as it is now: every spring worked out again from its weight, balance, wheels and ride height, and
-- only the layouts that still keep the search's own limits.
local function refit(base, old, list, stations, cfg, opts, own, offset)
	local at = {}
	for i, w in ipairs(list) do at[w] = stations[i].centerL end
	local plan, err = SS.Plan(base, list, cfg, { plain = true, at = at, frame = old.frame, exclude = opts and opts.exclude })
	if not plan then return nil, err end
	local no = refusal(plan)
	if no then return nil, no end
	local H, extra, now = inputsOf(base, plan, own, offset)
	if H.axles ~= old.axles then return nil, "Build tunes this vehicle again: its wheels stand in other rows now." end
	local choices = {}
	for _, c in ipairs(old.layouts) do
		local P = weighed(c.P, H)
		local v = SSTailor.build(H, P)
		local step, count, _ = 1e9, 0, nil
		if v then step, _, _, _, count = SSTailor.checks(H, v) end
		if step <= SSTailor.TICK_LIMIT and count + extra <= math_max(SSTailor.MAX_CONSTRAINTS, now) then
			local e = { P = P, vehicle = v, constraints = count }
			for _, k in ipairs(SSRecord.FIGURES) do e[k] = c[k] end
			local side, fore = SSTailor.Ride.lean(v, SSMotion.HARD, { react = 0 })
			e.lean, e.leanSide, e.leanFore, e.step = math_max(side, fore), side, fore, step
			if e.lean <= SSTailor.MAX_LEAN then choices[#choices + 1] = e end
		end
	end
	if #choices == 0 then return nil, "Build tunes this vehicle again: it has changed too much." end
	local fit = { free = old.free, own = own, frame = old.frame, count = #list, axles = old.axles, mass = plan.mass, searched = old.searched, comL = plan.comL, gravity = plan.gravity,
		cfg = old.cfg, stations = {}, layouts = old.layouts, choices = choices, plain = old.plain, offset = offset, kmax = H.kmax, ready = {} }
	for i, st in ipairs(plan.stations) do fit.stations[i] = { centerL = st.centerL, radius = st.radius, wheelMass = st.wheelMass } end
	return fit
end

-- the record a dupe or save brought along, checked and unpacked once
local function restore(base)
	local data = base.EntityMods and base.EntityMods[OWN_MOD]
	if not data then return nil end
	local rec = type(data) == "table" and SSRecord.unpack(data.s, SSTailor.KEPT, SSTailor.LEAST, SSTailor.MOST, Vector)
	if not rec or #rec.settings ~= #SS.TailorHand then duplicator.ClearEntityModifier(base, OWN_MOD) return nil end
	local fit = { free = FREE[rec.free], frame = rec.frame, count = #rec.stations, axles = rec.axles, mass = -1, searched = rec.mass, comL = rec.comL, -- mass -1: work the springs out first
		cfg = {}, stations = rec.stations, layouts = rec.choices, plain = rec.plain, offset = 0, ready = {} }
	for i, k in ipairs(SS.TailorHand) do fit.cfg[k] = rec.settings[i] end
	tailored[base] = fit
	return fit
end
local function store(base, fit)
	if not (duplicator and duplicator.StoreEntityModifier) then return end
	local s = {}
	for i, k in ipairs(SS.TailorHand) do s[i] = fit.cfg[k] end
	duplicator.StoreEntityModifier(base, OWN_MOD, { s = SSRecord.pack({ free = fit.free == "own" and 1 or fit.free and 2 or 0, settings = s, frame = fit.frame,
		mass = fit.mass, comL = fit.comL, plain = fit.plain, axles = fit.axles, stations = fit.stations, choices = fit.layouts }, SSTailor.KEPT) })
end
if duplicator and duplicator.RegisterEntityModifier then
	duplicator.RegisterEntityModifier(OWN_MOD, function(_, ent, data) -- only keep it here, if it is small and of the right kind; restore() checks the rest
		local ok = type(data) == "table" and type(data.s) == "string" and #data.s <= SSRecord.BYTES
		duplicator.ClearEntityModifier(ent, OWN_MOD)
		if ok then duplicator.StoreEntityModifier(ent, OWN_MOD, { s = data.s }) end
	end)
end


local function sprung(w, base) -- it has a suspension, so it may hang or stand away from where the player put it
	for _, con in pairs(w.Constraints or {}) do
		if IsValid(con) and con.Type == "Elastic" and (con.Ent1 == base or con.Ent2 == base) then return true end
	end
	return false
end

-- The baseplate's own suspension on the vehicle as it stands: what each wheel gets; or nil and, when it has one that cannot be used, why.
-- fwd: the way the plan takes to be forward. opts: as in SS.Plan (a frame there means wheels the tool is about to make).
function SS.TailorFor(base, list, centersL, mass, comL, cfg, radii, masses, fwd, opts)
	local fit = tailored[base] or restore(base)
	if not fit or num(cfg, "use_optimized") == 0 then return nil end
	if num(cfg, "axles") == 0 then return nil, "Ordinary springs: car wheels are held by your own steering." end
	for _, k in ipairs(SS.TailorHand) do if math_abs(num(cfg, k) - fit.cfg[k]) > 1e-6 then
		return nil, "Ordinary springs: a spring setting is open in the advanced menu. Close it for a tuned ride." end end
	if fit.count ~= #list then return nil, "Build tunes this vehicle again: other wheels are picked." end
	if fwd:Dot(fit.frame[1]) < 0.9 then return nil, "Build tunes this vehicle again: the front direction has changed." end
	local offset = num(cfg, "ride_offset")
	-- the wheels keep a weight the player sets, or does not let the tool change
	local own = fit.free ~= nil and num(cfg, "wheel_ratio") == 0 and (fit.free == "own" or num(cfg, "tune_mass") ~= 0)
	local same = math_abs(mass - fit.mass) <= 0.02 * fit.mass and (comL - fit.comL):Length() <= 1.5 and offset == fit.offset and own == fit.own
		and fit.kmax == SS.SpringMax * SS.MaxSprings()
	local stations, used, up = {}, {}, fit.frame[2]
	for i, w in ipairs(list) do -- by place, not by prop: the tool's own wheels do not exist yet when they are worked out
		local near, off, rise
		for j, t in ipairs(fit.stations) do
			local d = centersL[i] - t.centerL
			local r = math_abs(d:Dot(up))
			local side = math.sqrt(math_max(0, d:Dot(d) - r * r))
			if not used[j] and side <= t.radius and r <= 2 * t.radius + 40 and (not off or side < off) then near, off, rise = j, side, r end
		end
		if not near then return nil, "Build tunes this vehicle again: the wheels have moved." end
		used[near] = true
		local t = fit.stations[near]
		local moved = off > 1.5 + rise
		if opts and opts.frame and not opts.standing or not sprung(w, base) then moved = (centersL[i] - t.centerL):Length() > 0.05 end -- it stands where it should be
		if moved or math_abs(radii[i] - t.radius) > 0.05 * t.radius or not own and math_abs(masses[i] - t.wheelMass) > 0.02 * t.wheelMass then same = false end
		stations[i] = { centerL = moved and centersL[i] or t.centerL, of = near }
	end
	local order = {}
	if same then
		for i, s in ipairs(stations) do order[i] = s.of end
	else
		local new, why = refit(base, fit, list, stations, cfg, opts, own, offset)
		if not new then return nil, why end
		tailored[base], fit = new, new
		for i in ipairs(list) do order[i] = i end
	end
	local pick, at = pickFor(fit.choices, cfg, fit.plain), {}
	local mine = madeOf(fit, pick)
	for i, w in ipairs(list) do at[w] = mine[order[i]] end
	return { at = at, setsMass = own or nil, figures = pick, plain = ordinaryAt(fit.plain, num(cfg, "firmness")) }
end
function SS.ForgetTailor(base)
	tailored[base] = nil
	if duplicator and duplicator.ClearEntityModifier then duplicator.ClearEntityModifier(base, OWN_MOD) end
end

-- Works out the suspension. cfg: the settings the build will use. pause(share, best, ordinary) spreads the work over ticks and may
-- return true to stop looking and take the best so far (its figures and those of ordinary springs come along; without arguments it is
-- only a chance to rest). Returns the figures and those of ordinary springs at the same Firmness, or nil and why not.
-- opts (optional): exclude and frame as in SS.Plan, tries, own = the tool makes these wheels (it sets their mass).
local function keep(base, fit) tailored[base] = fit store(base, fit) end
function SS.Tailor(base, wheels, cfg, pause, opts)
	opts = opts or {}
	local plan, err = SS.Plan(base, wheels, cfg, { plain = true, exclude = opts.exclude, frame = opts.frame })
	if not plan then return nil, err end
	local no = refusal(plan)
	if no then return nil, no end
	local free = opts.own and "own" or num(cfg, "tune_mass") ~= 0 and "asked" or nil
	local own = free ~= nil and num(cfg, "wheel_ratio") == 0
	local H, extra, now = inputsOf(base, plan, own, 0)
	-- the springs it gets otherwise, from Firmness 0 to 100. The vehicle may drive off while these are worked out, so they go by what
	-- the plan above read.
	local ordinary, at = {}, {}
	for _, st in ipairs(plan.stations) do at[st.wheel] = st.centerL end
	local seen = { plain = true, exclude = opts.exclude, frame = { plan.forward, plan.up, plan.right }, at = at, read = plan.read, pause = pause and function() pause() end }
	for k = 1, 5 do
		local c = {}
		for key, v in pairs(cfg) do c[key] = v end
		c.firmness = (k - 1) * 25
		local p = SS.Plan(base, wheels, c, seen) or plan
		ordinary[k] = SSTailor.straight(H, 1, 1)
		for i, w in ipairs(H.wheels) do ordinary[k][w.ax].f, ordinary[k][w.ax].z = p.stations[i].frequency, p.stations[i].zeta end
	end
	-- what it has already, at each Firmness: searching again goes on from there and never ends up rougher
	local old, from = tailored[base] or restore(base), {}
	for k = 1, old and old.axles == H.axles and 5 or 0 do
		from[k] = weighed(pickFor(old.layouts, { firmness = (k - 1) * 25, ride_reverse = cfg.ride_reverse, hold_flat = 0 }, old.plain).P, H)
	end
	local use = { ordinary = ordinary, extra = extra, now = now, from = from }
	local choices, plain = SSTailor.search(H, use, opts.tries or SS.TailorTries, pause and function(share, found)
		if not share then return pause() end
		return pause(share, #found > 0 and pickFor(found, cfg) or nil, use.usual)
	end)
	if not IsValid(base) then return nil, "The baseplate was removed." end
	for _, list in ipairs(choices and { choices, plain } or {}) do for _, m in ipairs(list) do SSRecord.round(m) end end
	-- worth keeping when, somewhere on the Firmness dial, it is calmer than ordinary springs that lean as much
	local both, gain = num(cfg, "ride_reverse") / 100, 0
	for i, p in ipairs(choices and plain or {}) do
		local c = SSTailor.pick(choices, math_max(p.lean, SSMotion.targetLean((i - 1) * 25)), both)
		gain = math_max(gain, 1 - SSTailor.rough(c, both) / SSTailor.rough(p, both))
	end
	for _, c in ipairs(choices or {}) do if (c.P[1].hold or 0) > 0 then gain = 1 end end -- it stands still on flat ground, which ordinary springs do not
	if gain < 0.05 then return nil, "Ordinary springs suit this vehicle: nothing the tool tried was steadier." end
	local fig, other = pickFor(choices, cfg, plain), ordinaryAt(plain, num(cfg, "firmness"))
	local fit = { free = free, own = own, frame = { plan.forward, plan.up, plan.right }, count = #plan.stations, axles = H.axles, mass = plan.mass, searched = plan.mass, comL = plan.comL, gravity = plan.gravity,
		cfg = {}, stations = {}, layouts = choices, choices = choices, plain = plain, offset = 0, kmax = H.kmax, ready = {} }
	local eff = SS.Effective(cfg)
	for _, k in ipairs(SS.TailorHand) do fit.cfg[k] = num(eff, k) end
	for i, st in ipairs(plan.stations) do fit.stations[i] = { centerL = st.centerL, radius = st.radius, wheelMass = st.wheelMass } end
	keep(base, fit)
	return fig, other
end

-- The same for wheels the tool makes, whose weight the search sets too. Returns the figures, or nil and why not.
-- gen: as in SS.BuildGenerated.
function SS.TailorGenerated(base, cfg, pause, gen)
	local err
	if not gen then gen, err = SS.Generate(base, cfg) end
	if not gen then return nil, err end
	return SS.Tailor(base, gen.wheels, heldAsPlaced(cfg), pause, { exclude = gen.oldSet, frame = gen.frame, own = true })
end

-- When Build should have a vehicle tuned (the tool does, in the background). A look is what the search depends on.
function SS.Look(plan, cfg)
	local look = { mass = plan.mass, comL = plan.comL, forward = plan.forward, stations = {},
		weigh = num(cfg, "tune_mass") ~= 0 and num(cfg, "wheel_ratio") == 0 }
	for i, st in ipairs(plan.stations) do look.stations[i] = { centerL = st.centerL, radius = st.radius, wheelMass = st.wheelMass } end
	return look
end
function SS.SameLook(a, b) -- wheels 5 units off still count: a built vehicle settles
	if #a.stations ~= #b.stations or a.weigh ~= b.weigh or math_abs(a.mass - b.mass) > 0.02 * a.mass or (a.comL - b.comL):Length() > 1.5
		or a.forward:Dot(b.forward) < 0.9 then return false end
	for i, s in ipairs(a.stations) do
		local o = b.stations[i]
		if (s.centerL - o.centerL):Length() > 5 or math_abs(s.radius - o.radius) > 0.05 * s.radius
			or math_abs(s.wheelMass - o.wheelMass) > 0.02 * s.wheelMass then return false end
	end
	return true
end
local ordinaryIsBest = setmetatable({}, { __mode = "k" }) -- searched, and nothing was steadier: not searched again until it changes
function SS.KeepOrdinary(base, look) ordinaryIsBest[base] = look end
function SS.KeepsOrdinary(plan, cfg)
	local look = ordinaryIsBest[plan.base]
	return look ~= nil and SS.SameLook(look, SS.Look(plan, cfg))
end
local HAND = { "frequency", "damping_ratio", "bias", "equal_stiffness", "bump_angle", "arm_length", "spring_length",
	"override_constant", "override_damping", "override_preload" } -- the dropdowns behind SS.TailorHand
SS.TUNE_AGAIN = 0.25 -- a guess: past this share of weight gained or lost, layouts found for the old weight are worth another search
function SS.WantsTuning(plan, cfg)
	if num(cfg, "use_optimized") == 0 or refusal(plan) or SS.KeepsOrdinary(plan, cfg) then return false end
	local _, auto = SS.Effective(cfg)
	for _, name in ipairs(HAND) do if not (auto and auto[name]) then return false end end -- the player sets the springs
	if not plan.tailored then return true end
	local fit = tailored[plan.base]
	return SS.Look(plan, cfg).weigh and not fit.free or math_abs(plan.mass - fit.searched) > SS.TUNE_AGAIN * fit.searched
end

-- Can the player have `extra` more props? Sandbox's own rule (Player:CheckLimit) asked about the last of them: the
-- PlayerCheckLimit hook (admin mods exempt people there) decides first, then sbox_maxprops (below 0: no limit).
local function roomFor(ply, extra)
	if extra <= 0 or (game and game.SinglePlayer and game.SinglePlayer()) then return true end
	local max = cvars and cvars.Number and cvars.Number("sbox_maxprops", 0) or 0
	local count = (ply.GetCount and ply:GetCount("props") or 0) + extra - 1
	local verdict = hook and hook.Run and hook.Run("PlayerCheckLimit", ply, "props", count, max)
	if verdict ~= nil then return verdict == true end
	return max < 0 or count < max
end

function SS.BuriedText(depth)
	return ("The wheels would sit %.0f into the ground: lift the hull at least that much (freeze it in the air) or lower Hull height."):format(depth)
end

-- ACF links (gearbox -> wheel) survive a redeploy: each new wheel is linked to the gearboxes that drove the old wheel
-- nearest to it on the same side of the hull, and keeps that wheel's set torque axis. So a side that had every wheel
-- driven stays fully driven at any new count, and one driven sprocket stays one driven wheel at that end. Read before
-- the old wheels go (removing a wheel unlinks it). Without ACF there is nothing to carry.
local function acfLinksOf(old, base, fwd, right)
	local out = {}
	for _, w in ipairs(old) do
		local boxes = {}
		for box in pairs(w.ACF_Gearboxes or {}) do
			if IsValid(box) and box.Link then boxes[#boxes + 1] = box end
		end
		if #boxes > 0 then
			local p = base:WorldToLocal(w:GetPos())
			out[#out + 1] = { x = p:Dot(fwd), y = p:Dot(right), boxes = boxes,
				axis = w.EntityMods and w.EntityMods.ACF_TorqueAxis }
		end
	end
	return out
end

local function nearestOf(carried, base, pos, fwd, right) -- what the old wheel nearest to pos, on the same side, had
	local p = base:WorldToLocal(pos)
	local x, y = p:Dot(fwd), p:Dot(right)
	local best, bestD
	for _, c in ipairs(carried) do
		if (c.y >= 0) == (y >= 0) then
			local d = math_abs(c.x - x)
			if not bestD or d < bestD then best, bestD = c, d end
		end
	end
	return best
end

-- The look survives a redeploy too: colour, transparency, material and skin, with the dupe data the tools stored for them.
local LOOK_MODS = { "colour", "material", "submaterial" }
local function looksOf(old, base, fwd, right)
	local out = {}
	for i, w in ipairs(old) do
		local p = base:WorldToLocal(w:GetPos())
		local look = { x = p:Dot(fwd), y = p:Dot(right), color = w:GetColor(), mode = w:GetRenderMode(), fx = w:GetRenderFX(),
			material = w:GetMaterial(), skin = w:GetSkin(), model = w:GetModel(), subs = {}, mods = {} }
		for k = 0, #(w:GetMaterials() or {}) - 1 do
			local m = w:GetSubMaterial(k)
			if m and m ~= "" then look.subs[k] = m end
		end
		for _, name in ipairs(LOOK_MODS) do look.mods[name] = w.EntityMods and w.EntityMods[name] end
		out[i] = look
	end
	return out
end
local function wear(e, look)
	e:SetRenderMode(look.mode)
	e:SetRenderFX(look.fx)
	e:SetColor(look.color)
	e:SetMaterial(look.material)
	if e:GetModel() == look.model then -- skins and parts belong to a model
		e:SetSkin(look.skin or 0)
		for k, m in pairs(look.subs) do e:SetSubMaterial(k, m) end
	end
	for name, data in pairs(look.mods) do duplicator.StoreEntityModifier(e, name, table.Copy(data)) end
end

local function carryAcfLinks(carried, spawned, standIns, base, fwd, right)
	if #carried == 0 then return 0 end
	local made = 0
	for i, e in ipairs(spawned) do
		local best = nearestOf(carried, base, standIns[i].pos, fwd, right)
		if best then
			if best.axis and ACF and ACF.SetWheelTorqueAxis then pcall(ACF.SetWheelTorqueAxis, e, best.axis.Axis, best.axis.Sign) end
			for _, box in ipairs(best.boxes) do
				if IsValid(box) then
					local okCall, linked = pcall(box.Link, box, e)
					if okCall and linked then made = made + 1 end
				end
			end
		end
	end
	return made
end

-- Deploy: replace this baseplate's old generated wheels with new ones and build on them. ply may be nil (self-test).
-- gen (optional): SS.Generate's answer for this baseplate and these settings, when it was asked in this same tick.
-- Returns what SS.Build returns. Spawning stops, takes back what it made and says so if the player hits a prop limit.
function SS.BuildGenerated(ply, base, cfg, onBuilt, onFailed, gen)
	local err
	if not gen then gen, err = SS.Generate(base, cfg) end
	if not gen then return nil, err end
	if gen.buried > 0.5 then return nil, SS.BuriedText(gen.buried) end
	if IsValid(ply) and not roomFor(ply, #gen.wheels - #gen.old) then
		if ply.LimitHit then ply:LimitHit("props") end
		return nil, ("Your prop limit has no room for %d more wheels."):format(#gen.wheels - #gen.old)
	end
	local tp, ty, tr = SSShape.turnFor(gen.axle) -- the model's look: its axle turned across the hull
	local fwdL, rightL = gen.frame[1], gen.frame[3]
	local looks = looksOf(gen.old, base, fwdL, rightL)
	local spawned = {}
	for _, stand in ipairs(gen.wheels) do
		local e = ents.Create("prop_physics")
		if not IsValid(e) then
			for _, made in ipairs(spawned) do made:Remove() end
			return nil, "The wheel could not be created."
		end
		e:SetModel(gen.model)
		e:SetPos(stand.pos)
		local _, ang = LocalToWorld(Vector(0, 0, 0), Angle(tp, ty, tr), stand.pos, stand.ang)
		e:SetAngles(ang)
		e:Spawn()
		e:Activate()
		SS.MakeSpherical(e, stand.r, stand.m)
		construct.SetPhysProp(nil, e, 0, nil, { GravityToggle = true, Material = SS.WHEEL_MATERIAL }) -- tyre grip, kept in dupes
		local po = e:GetPhysicsObject()
		if IsValid(po) then -- frozen until the player frees the vehicle, like any prop spawned frozen
			po:EnableMotion(false)
			if IsValid(ply) and ply.AddFrozenPhysicsObject then ply:AddFrozenPhysicsObject(e, po) end
		end
		local look = nearestOf(looks, base, stand.pos, fwdL, rightL)
		if look then wear(e, look) end
		duplicator.StoreEntityModifier(e, SSShape.MARK_MOD, { generated = true })
		if IsValid(ply) then
			if e.SetCreator then e:SetCreator(ply) end
			if e.CPPISetOwner then e:CPPISetOwner(ply) end
			if ply.AddCount then ply:AddCount("props", e) end
			if ply.AddCleanup then ply:AddCleanup("props", e) end
		end
		spawned[#spawned + 1] = e
	end
	local carried = acfLinksOf(gen.old, base, fwdL, rightL)
	local relinked = carryAcfLinks(carried, spawned, gen.wheels, base, fwdL, rightL)
	for _, e in ipairs(gen.old) do
		-- removed entities only go at the end of the frame: stop them touching the new wheels right now
		local po = e:GetPhysicsObject()
		if IsValid(po) then po:EnableCollisions(false) end
		e:SetNotSolid(true)
		e:Remove()
	end
	local function built(p, r)
		if relinked > 0 and p and p.warnings then
			table.insert(p.warnings, 1, ("Kept the ACF links: %d gearbox links moved to the new wheels."):format(relinked))
		end
		if onBuilt then return onBuilt(p, r) end
	end
	local plan, res = SS.Build(ply, base, spawned, heldAsPlaced(cfg), built, onFailed,
		{ exclude = gen.oldSet, frame = gen.frame, spawned = spawned, gone = gen.old })
	if not plan then
		for _, e in ipairs(spawned) do if IsValid(e) then e:Remove() end end
		return nil, res
	end
	plan.gen = gen
	return plan, res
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
