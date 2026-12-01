-- Smarter Suspension server core: reads the contraption, plans every wheel station and builds
-- the constraints. The tool (stools/smarter_suspension.lua) and the self-test both call into here.
--
-- Per wheel it builds the minimum native constraint set (all standard GMod types, so dupes paste
-- on servers without this addon):
--   1 AdvBallsocket, rotation-only: the wheel may spin about its axle and nothing else.
--   2 rigid Ropes to far-away hull points: the wheel centre may only travel along the travel axis.
--   1 Elastic along the travel axis: the spring and damper, with preload.
--   (+1 Rope per optional bump stop / droop limit.)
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

-- Everything physically constrained to the baseplate, stopping at the wheels (unsprung) and
-- skipping parented props (they add no physics mass). No-collides are not physical links.
function SS.CollectSprung(base, wheelSet)
	local seen, queue = { [base] = true }, { base }
	local mass, moment, parts, parented = 0, Vector(0, 0, 0), 0, 0
	local function countChildren(ent)
		for _, child in ipairs(ent:GetChildren()) do
			if not seen[child] then
				seen[child] = true
				parented = parented + 1
				countChildren(child)
			end
		end
	end
	while #queue > 0 do
		local ent = table.remove(queue)
		countChildren(ent)
		if IsValid(ent:GetParent()) then
			parented = parented + 1
		else
			for i = 0, ent:GetPhysicsObjectCount() - 1 do
				local phys = ent:GetPhysicsObjectNum(i)
				if IsValid(phys) then
					local m = phys:GetMass()
					mass = mass + m
					moment = moment + phys:LocalToWorld(phys:GetMassCenter()) * m
				end
			end
			parts = parts + 1
		end
		-- Read the constraint entities directly (constraint.GetTable deep-copies every table,
		-- which adds up when the preview re-plans a large contraption).
		for _, con in pairs(ent.Constraints or {}) do
			if IsValid(con) and con.Type ~= "NoCollide" then
				for i = 1, 4 do
					local other = con["Ent" .. i]
					if IsValid(other) and not other:IsWorld() and not seen[other] and not wheelSet[other] then
						seen[other] = true
						queue[#queue + 1] = other
					end
				end
			end
		end
	end
	return mass, moment / math_max(mass, 1e-6), parts, parented
end

local function num(cfg, key)
	local v = cfg[key]
	if v == nil then v = SS.Defaults[key] end
	return tonumber(v) or SS.Defaults[key]
end

-- Simple mode (advanced = 0): only firmness and ride_offset come from the player. Everything else takes the tested
-- value; the frequency is solved per vehicle in SS.Plan and the spring grows to fit its preload.
SS.TuneCache, SS.TuneCacheSize = {}, 0 -- simple-mode frequency and bias per vehicle geometry + firmness

local SIMPLE_FIXED = {
	damping_ratio = SSMotion.SIMPLE.zeta, mode = 1, bias = 0, rdamping = 1, travel_angle = 0, auto_angle = 0,
	arm_length = 1000, spring_length = 100, radius = 0, nocollide = 1, up_limit = 0, cap_com = 0, droop_limit = 0,
	override_constant = 0, override_damping = 0, override_preload = -1,
}
function SS.Effective(cfg)
	if num(cfg, "advanced") ~= 0 then return cfg, false end
	local out = {}
	for k, v in pairs(cfg) do out[k] = v end
	for k, v in pairs(SIMPLE_FIXED) do out[k] = v end
	return out, true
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

function SS.Plan(base, wheels, cfg)
	local simple
	cfg, simple = SS.Effective(cfg or {})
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
	local mass, comW, parts, parented = SS.CollectSprung(base, wheelSet)
	local comL = base:WorldToLocal(comW)
	local gravity = math_max(1, -physenv.GetGravity().z)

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
	if simple then
		-- the frequency that gives the chosen hard-turn lean on this vehicle's own geometry, and the firmest rear
		-- that costs no ride (motion.lua M.simpleTune); cached, since the tool re-plans every 0.4 s while held
		local tick = (engine and engine.TickInterval and engine.TickInterval()) or (1 / 66)
		local zs, wms, key = {}, {}, { ("%.0f|%g|%.3f"):format(mass, num(cfg, "firmness"), tick) }
		for i, w in ipairs(list) do
			zs[i], wms[i] = (centersL[i] - comL):Dot(up), w:GetPhysicsObject():GetMass()
			key[#key + 1] = ("%.0f,%.0f,%.0f,%.0f,%.0f"):format(xs[i], ys[i], zs[i], radii[i], wms[i])
		end
		key = table.concat(key, ";")
		local hit = SS.TuneCache[key]
		if not hit then
			local function build(f, b)
				local p = SSMath.plan({ xs = xs, ys = ys, sprungMass = mass, gravity = gravity, frequency = f,
					dampingRatio = num(cfg, "damping_ratio"), mode = 1, bias = b, travelAngle = 0, rideOffset = 0,
					overrideConstant = 0, overrideDamping = 0, overridePreload = -1 })
				local veh = { mass = mass, h = 0, stations = {} }
				for i, s in ipairs(p.stations) do
					veh.stations[i] = { x = xs[i], y = ys[i], z = zs[i], r = radii[i], k = s.constant, m = s.mass,
						c = math_min(s.damping, 0.62 * wms[i] / math_max(tick, 1e-4)) }
				end
				return veh
			end
			local f, b = SSMotion.simpleTune(build, num(cfg, "firmness"))
			hit = { f = f, b = b }
			SS.TuneCacheSize = SS.TuneCacheSize + 1
			if SS.TuneCacheSize > 64 then SS.TuneCache, SS.TuneCacheSize = {}, 1 end
			SS.TuneCache[key] = hit
		end
		frequency, cfg.bias = hit.f, hit.b
		firmLimited = frequency >= SSMotion.SIMPLE.fmax - 1e-6 and num(cfg, "firmness") > 0
	end
	local result = SSMath.plan({
		xs = xs, ys = ys, sprungMass = mass, gravity = gravity,
		frequency = frequency, dampingRatio = num(cfg, "damping_ratio"),
		mode = num(cfg, "mode"), bias = num(cfg, "bias"), travelAngle = angle,
		rideOffset = num(cfg, "ride_offset"),
		overrideConstant = num(cfg, "override_constant"), overrideDamping = num(cfg, "override_damping"),
		overridePreload = num(cfg, "override_preload"),
	})

	local cosA, sinA = math_cos(math_rad(angle)), math_sin(math_rad(angle))
	-- Travel axis tilts backwards as the wheel rises; e1 is the arm direction in the plane
	-- perpendicular to it.
	local travelL = up * cosA - fwd * sinA
	local armL = fwd * cosA + up * sinA
	local baseComL = base:GetPhysicsObject():GetMassCenter()

	local plan = {
		base = base, wheels = list, forward = fwd, up = up, right = right, angle = angle,
		comL = comL, baseComL = baseComL, mass = mass, parts = parts, parented = parented,
		gravity = gravity, unsupported = result.unsupported, warnings = {}, stations = {}, simple = simple,
		frequency = frequency, bias = num(cfg, "bias"),
		travelL = travelL, armL = armL,
		armLength = math_max(50, num(cfg, "arm_length")),
		springLength = math_max(10, num(cfg, "spring_length")),
		rdamping = math_max(0, num(cfg, "rdamping")),
		nocollide = num(cfg, "nocollide") ~= 0,
	}
	if result.unsupported then
		plan.warnings[#plan.warnings + 1] = "Centre of mass is outside the wheels: some wheels would lift."
	end

	local upLimit = num(cfg, "up_limit")
	local droop = num(cfg, "droop_limit")
	local wheelMassSum, offAxis, worstAxis, capped = 0, 0, 0, 0
	local axleW = (base:LocalToWorld(right) - base:GetPos()):GetNormalized()
	for i, w in ipairs(list) do
		local s = result.stations[i]
		local axisErr = axisError(w, axleW)
		if axisErr and axisErr > 6 then
			offAxis = offAxis + 1
			worstAxis = math_max(worstAxis, axisErr)
		end
		local wm = w:GetPhysicsObject():GetMass()
		wheelMassSum = wheelMassSum + wm
		-- Stability cap: a damper pushes the wheel by c * velocity every physics tick. Measured natively, an 88 kg
		-- wheel shakes violently once c * tick / wheel mass passes about 0.8 (0.54 and 0.69 were fine), so keep 0.62.
		if num(cfg, "override_damping") <= 0 then
			local tick = (engine and engine.TickInterval and engine.TickInterval()) or (1 / 66)
			local cmax = 0.62 * wm / math_max(tick, 1e-4)
			if s.damping > cmax then
				s.zeta = s.zeta * cmax / s.damping
				s.damping = cmax
				capped = capped + 1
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
		plan.stations[i] = {
			wheel = w, centerL = centersL[i], radius = radii[i], wheelMass = wm,
			ratio = s.mass / math_max(wm, 1e-6),
			load = s.load, massShare = s.mass, constant = s.constant, damping = s.damping,
			preload = s.preload, frequency = s.frequency, zeta = s.zeta,
			upLimit = limit, droopLimit = droop > 0 and droop or nil,
		}
		if simple then
			-- simple mode never asks for a spring length: it grows to keep the preload under 70% of it
			plan.springLength = math_max(plan.springLength, math.ceil(s.preload / 0.7))
		elseif s.preload > plan.springLength * 0.8 then
			plan.warnings[#plan.warnings + 1] = "Preload is close to the spring length; raise Spring length."
		end
	end
	plan.wheelMass = wheelMassSum
	if firmLimited then
		plan.warnings[#plan.warnings + 1] = ("Firmness is at its limit for this build (%g Hz): the weight is high for how far apart the wheels are. Wider-set wheels or a lower hull make it flatter."):format(SSMotion.SIMPLE.fmax)
	end
	if capped > 0 then
		plan.warnings[#plan.warnings + 1] = ("%d damper(s) limited to stay stable on light wheels. Use heavier wheels or a lower damping ratio."):format(capped)
	end
	if offAxis > 0 then
		plan.warnings[#plan.warnings + 1] = ("%d wheel(s) roll about an axis up to %.0f deg off the axle line: they will fight the bearing when driven. Re-angle them."):format(offAxis, worstAxis)
	end

	local ratio = (mass / #list) / math_max(wheelMassSum / #list, 1e-6)
	plan.ratio = ratio
	if ratio < 1 then
		plan.warnings[#plan.warnings + 1] = ("Wheels outweigh their share of hull (%.1f:1): steady, but bumps shove the hull."):format(ratio)
	elseif ratio > 5 then
		plan.warnings[#plan.warnings + 1] = ("Wheels are very light for this hull (%.1f:1): may chatter or bounce."):format(ratio)
	end

	-- Whole-vehicle tip-over from the real geometry (any wheel size or placement): how hard a sideways or fore-aft push
	-- must be to roll it over its outer wheels. Wheels grip at about 1 g, so below that a hard turn or a jolt can flip it.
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
	if IsValid(con) then
		-- AdvDupe2 restores this creation frame when pasting, so preload and bearing axes
		-- survive copies, including rotated pastes.
		con.BuildDupeInfo = { Ent1Pos = pos1, Ent1Ang = ang1, Ent2Ang = ang2, EntityPos = pos1 - pos2 }
	end
	return con
end

-- Removes every constraint directly between wheel and base except no-collides.
function SS.RemoveLinks(wheel, base)
	local removed = 0
	local list = {}
	for _, con in pairs(wheel.Constraints or {}) do list[#list + 1] = con end
	for _, con in ipairs(list) do
		if IsValid(con) and con.Type ~= "NoCollide"
			and ((con.Ent1 == wheel and con.Ent2 == base) or (con.Ent1 == base and con.Ent2 == wheel)) then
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

local function rope(base, wheel, centerLocal, anchorW, addLength, rigid)
	local lpos = base:WorldToLocal(anchorW)
	local length = anchorW:Distance(wheel:GetPhysicsObject():LocalToWorld(centerLocal))
	return constraint.Rope(base, wheel, 0, 0, lpos, centerLocal, length, addLength, 0, 0, "cable/cable", rigid)
end

local function spring(plan, st, centerLocal, travelW)
	local base, wheel = plan.base, st.wheel
	local centerW = wheel:GetPhysicsObject():LocalToWorld(centerLocal)
	local anchorL = base:WorldToLocal(centerW + travelW * plan.springLength)
	-- Natural length = built length + preload: create it with the wheel pulled away from the
	-- anchor by the preload, then put the wheel back where the player placed it.
	local tmpPos = wheel:GetPos() - travelW * st.preload
	return withPoses(wheel, tmpPos, wheel:GetAngles(), base, base:GetPos(), base:GetAngles(), function()
		return constraint.Elastic(wheel, base, 0, 0, centerLocal, anchorL,
			st.constant, st.damping, plan.rdamping, "cable/cable", 0, false)
	end)
end

-- Builds (or rebuilds) the suspension. ply may be nil (self-test). Returns plan, constraints or nil, reason.
function SS.Build(ply, base, wheels, cfg)
	local plan, err = SS.Plan(base, wheels, cfg)
	if not plan then return nil, err end
	local created, removed = {}, 0
	local travelW = worldDir(base, plan.travelL):GetNormalized()
	local armW = worldDir(base, plan.armL):GetNormalized()
	local rightW = worldDir(base, plan.right):GetNormalized()
	local function keep(c) if IsValid(c) then created[#created + 1] = c end return c end

	for _, st in ipairs(plan.stations) do
		local wheel = st.wheel
		removed = removed + SS.RemoveLinks(wheel, base)
		local centerLocal = wheelCenterLocal(wheel)
		local centerW = wheel:GetPhysicsObject():LocalToWorld(centerLocal)
		local R = plan.armLength
		keep(bearing(plan, st))
		-- Two rigid arms 90 degrees apart in the plane perpendicular to travel: the wheel centre
		-- can only move along the travel axis (arc radius ~0.7 R, so travel is nearly straight).
		-- With an angled travel axis the arms carry load * sin(angle) along armW at rest; anchor
		-- them on the side that keeps that static share in tension (the native self-test showed
		-- no measurable difference either way, so this is a conservative default).
		local side = plan.angle >= 0 and -1 or 1
		keep(rope(base, wheel, centerLocal, centerW + (armW * side + rightW) * (R / math.sqrt(2)), 0, true))
		keep(rope(base, wheel, centerLocal, centerW + (armW * side - rightW) * (R / math.sqrt(2)), 0, true))
		keep(spring(plan, st, centerLocal, travelW))
		if st.upLimit then keep(rope(base, wheel, centerLocal, centerW - travelW * R, st.upLimit, false)) end
		if st.droopLimit then keep(rope(base, wheel, centerLocal, centerW + travelW * R, st.droopLimit, false)) end
	end

	if IsValid(ply) then
		undo.Create("Smarter Suspension")
		for _, c in ipairs(created) do
			undo.AddEntity(c)
			ply:AddCleanup("constraints", c)
		end
		undo.SetPlayer(ply)
		undo.Finish()
	end
	plan.removed = removed
	plan.created = #created
	return plan, created
end

function SS.Remove(base, wheels)
	local removed = 0
	if not IsValid(base) then return 0 end
	for _, w in ipairs(wheels) do
		if IsValid(w) then removed = removed + SS.RemoveLinks(w, base) end
	end
	return removed
end
