-- Smarter Suspension native self-test (test servers only; never ship this folder).
-- Builds three vehicles on gm_flatgrass, lets VPhysics run, and writes
-- data/ss_selftest/result.json plus "SS_SELFTEST" console lines.
--   A: yaw 0, symmetric, vertical travel.
--   B: yaw 37, welded front ballast (sprung), 1000 kg parented prop (must be ignored),
--      20 deg travel angle, front bias, cap-at-COM bump stop and droop limit.
--      Its wheels (95 across, 80 apart) overlap their neighbours; before 1.4.0 they rubbed and tilted every angled lane
--      about 1.2-1.7 degrees tail-down (ss_drifttest.lua). The build sets them to no-collide all now. pitch_still and
--      pitch_coasting are read with the +600 kg still on the base, which tilts a front-ballasted B on its own.
--   C: AdvDupe2 copy of B, pasted 120 deg further round (checks preload and axles survive).
--   B_angle_only / B_bias_only: B's two tuning changes isolated.
-- Each: settle 8 s (ride height, level), +600 kg on the base (travel direction), push (rolling).
local WHEEL = "models/hunter/tubes/circle2x2.mdl"
local BASE = "models/hunter/plates/plate4x4.mdl"
local BALLAST = "models/hunter/blocks/cube1x1x1.mdl"
local result = { vehicles = {}, notes = {} }
local runIndex = 0

-- Mirror the improved-weight addon so pasted masses survive (it is not on test servers). Only while this test runs:
-- the tool registers its own when none exists, and ss_masstest.lua checks that one.
if file.Exists("ss_selftest/run.txt", "DATA") and not duplicator.EntityModifiers.mass then
	duplicator.RegisterEntityModifier("mass", function(_, ent, data)
		local phys = ent:GetPhysicsObject()
		if data and data.Mass and IsValid(phys) then phys:SetMass(data.Mass) end
		duplicator.StoreEntityModifier(ent, "mass", data)
	end)
end

local function log(fmt, ...) print("SS_SELFTEST " .. string.format(fmt, ...)) end

local function ground(x, y)
	local tr = util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY })
	return tr.HitPos.z
end

local function prop(model, pos, ang, mass)
	local e = ents.Create("prop_physics")
	e:SetModel(model) e:SetPos(pos) e:SetAngles(ang) e:Spawn() e:Activate()
	local p = e:GetPhysicsObject()
	p:EnableMotion(false)
	if mass then
		p:SetMass(mass)
		duplicator.StoreEntityModifier(e, "mass", { Mass = mass })
	end
	return e
end

local function spawnVehicle(x, y, yaw, opts)
	local tmp = prop(WHEEL, Vector(x, y, 5000), Angle(), 1)
	local size = tmp:OBBMaxs() - tmp:OBBMins()
	local R = math.max(size.x, size.y, size.z) / 2
	tmp:Remove()
	local yawAng = Angle(0, yaw, 0)
	local fwd, right = yawAng:Forward(), yawAng:Right()
	local origin = Vector(x, y, ground(x, y) + R + 20.5)
	local v = { base = prop(BASE, origin, yawAng, opts.baseMass), wheels = {}, extras = {}, radius = R }
	for _, side in ipairs({ -1, 1 }) do
		for _, xo in ipairs({ 80, 0, -80 }) do
			local ang = Angle(0, yaw, 0)
			ang:RotateAroundAxis(ang:Forward(), 90) -- disc face normal (local z) along the axle
			local w = prop(WHEEL, origin + fwd * xo + right * side * 112 - Vector(0, 0, 20), ang, 88)
			v.wheels[#v.wheels + 1] = w
		end
	end
	if opts.ballast then
		local b = prop(BALLAST, origin + fwd * 70 + Vector(0, 0, 26), yawAng, opts.ballast)
		constraint.Weld(b, v.base, 0, 0, 0, true)
		v.extras[#v.extras + 1] = b
	end
	if opts.parented then
		local p = prop(BALLAST, origin - fwd * 60 + Vector(0, 0, 26), yawAng, opts.parented)
		p:SetParent(v.base)
		v.extras[#v.extras + 1] = p
	end
	return v
end

local function countTypes(created)
	local t = {}
	for _, c in ipairs(created) do t[c.Type or "?"] = (t[c.Type or "?"] or 0) + 1 end
	return t
end

local function frame(v)
	local b = v.base
	return b:LocalToWorld(v.fwdL) - b:GetPos(), b:LocalToWorld(v.rightL) - b:GetPos(), b:LocalToWorld(v.upL) - b:GetPos()
end

local function snapshot(v)
	local s = { pos = v.base:GetPos(), ang = v.base:GetAngles(), wheels = {} }
	for i, w in ipairs(v.wheels) do s.wheels[i] = v.base:WorldToLocal(w:GetPos()) end
	return s
end

local function unfreeze(v)
	for _, e in ipairs(v.all) do
		if IsValid(e) and not IsValid(e:GetParent()) then
			local p = e:GetPhysicsObject()
			p:EnableMotion(true) p:Wake()
		end
	end
end

local function register(name, v, plan, created)
	v.name = name
	v.fwdL, v.rightL, v.upL = plan.forward, plan.right, plan.up
	v.all = { v.base }
	for _, w in ipairs(v.wheels) do v.all[#v.all + 1] = w end
	for _, e in ipairs(v.extras) do v.all[#v.all + 1] = e end
	v.r = { name = name, constraints = created and countTypes(created) or nil, planMass = plan.mass,
		parts = plan.parts, parented = plan.parented, angle = plan.angle, warnings = plan.warnings,
		stations = {} }
	for i, st in ipairs(plan.stations) do
		v.r.stations[i] = { k = st.constant, c = st.damping, p = st.preload, load_kg = st.massShare,
			up = st.upLimit, droop = st.droopLimit }
	end
	result.vehicles[#result.vehicles + 1] = v.r
end

local function settleMetrics(v)
	local built, samples = v.built, v.samples
	local dz, pitch, roll, lateral, n = 0, 0, 0, 0, 0
	local zs = {}
	for _, s in ipairs(samples) do
		if s.t >= 6 then
			local d = s.pos.z - built.pos.z
			zs[#zs + 1] = d
			dz = dz + d
			local da = s.ang - built.ang
			pitch = math.max(pitch, math.abs(math.NormalizeAngle(da.p)))
			roll = math.max(roll, math.abs(math.NormalizeAngle(da.r)))
			for i, w in ipairs(s.wheels) do
				local d = w - built.wheels[i]
				lateral = math.max(lateral, math.abs(d:Dot(v.rightL)), math.abs(d:Dot(v.fwdL) + 0))
			end
			n = n + 1
		end
	end
	dz = dz / math.max(n, 1)
	local var = 0
	for _, z in ipairs(zs) do var = var + (z - dz) ^ 2 end
	local last = samples[#samples]
	local rise = {}
	for i, w in ipairs(last.wheels) do rise[i] = math.Round((w - built.wheels[i]):Dot(v.upL), 2) end
	return { wheel_rise = rise, mean_dz = dz, std_dz = math.sqrt(var / math.max(#zs, 1)), max_pitch_dev = pitch,
		max_roll_dev = roll, max_wheel_side_or_fore_shift = lateral }
end

local function axleAlignment(v)
	local _, rightW = frame(v)
	local worst = 0
	for _, w in ipairs(v.wheels) do
		local cos = math.abs(w:GetUp():Dot(rightW:GetNormalized()))
		worst = math.max(worst, math.deg(math.acos(math.min(1, cos))))
	end
	return worst
end

local function run()
	runIndex = runIndex + 1
	result = { map = game.GetMap(), run = runIndex, vehicles = {}, notes = {} }
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	result.gravity = physenv.GetGravity().z
	local A = spawnVehicle(7000, 7000, 0, { baseMass = 1060 })
	local B = spawnVehicle(7000, 4000, 37, { baseMass = 860, ballast = 200, parented = 1000 })
	local BA = spawnVehicle(4000, 4000, 37, { baseMass = 860, ballast = 200 })
	local BB = spawnVehicle(4000, 1000, 37, { baseMass = 860, ballast = 200 })
	local cfgA = { frequency = 1.5, damping_ratio = 0.7, travel_angle = 0 }
	local cfgB = { frequency = 1.8, damping_ratio = 0.7, travel_angle = 20, bias = 0.2, cap_com = 1, droop_limit = 30 }
	local planA, createdA = SmarterSuspension.Build(nil, A.base, A.wheels, cfgA)
	local planB, createdB = SmarterSuspension.Build(nil, B.base, B.wheels, cfgB)
	if not planA or not planB then
		result.fatal = "build failed: " .. tostring(createdA) .. " / " .. tostring(createdB)
		return
	end
	local planBA, createdBA = SmarterSuspension.Build(nil, BA.base, BA.wheels, { frequency = 1.8, damping_ratio = 0.7, travel_angle = 20 })
	local planBB, createdBB = SmarterSuspension.Build(nil, BB.base, BB.wheels, { frequency = 1.8, damping_ratio = 0.7, bias = 0.2 })
	-- Axis check: one wheel with 25 degrees of camber must be flagged, the aligned vehicles must not.
	local T = spawnVehicle(1000, 7000, 0, { baseMass = 1060 })
	local tilt = T.wheels[1]:GetAngles()
	tilt:RotateAroundAxis(Vector(1, 0, 0), 25)
	T.wheels[1]:SetAngles(tilt)
	local planT = SmarterSuspension.Plan(T.base, T.wheels, cfgA)
	local function axisWarn(plan)
		for _, w in ipairs(plan.warnings) do if w:find("axle line", 1, true) then return w end end
	end
	log("AXIS aligned_A=%s aligned_B=%s tilted=%s", axisWarn(planA) or "none", axisWarn(planB) or "none", axisWarn(planT) or "none")
	T.base:Remove() for _, w in ipairs(T.wheels) do w:Remove() end
	register("A", A, planA, createdA)
	register("B", B, planB, createdB)
	register("B_angle_only", BA, planBA, createdBA)
	register("B_bias_only", BB, planBB, createdBB)
	local vehicles = { A, B, BA, BB }

	-- C: AdvDupe2 copy of B (frozen, as built) pasted elsewhere, rotated a further 120 degrees.
	if AdvDupe2 and AdvDupe2.duplicator and AdvDupe2.duplicator.Copy then
		local bot = player.CreateNextBot("ss_selftest_bot")
		local ents_, consts = AdvDupe2.duplicator.Copy(bot, B.base, {}, {}, B.base:GetPos())
		local frames = 0
		for _, c in pairs(consts) do
			if (c.Type == "Elastic" or c.Type == "AdvBallsocket") and c.BuildDupeInfo then frames = frames + 1 end
		end
		local gz = ground(4000, 7000)
		local pastePos = Vector(4000, 7000, gz + (B.base:GetPos().z - ground(7000, 4000)))
		local created = AdvDupe2.duplicator.Paste(bot, table.Copy(ents_), table.Copy(consts), pastePos, Angle(0, 120, 0), nil, true)
		local C = { base = created[B.base:EntIndex()], wheels = {}, extras = {}, radius = B.radius }
		for i, w in ipairs(B.wheels) do C.wheels[i] = created[w:EntIndex()] end
		for i, e in ipairs(B.extras) do C.extras[i] = created[e:EntIndex()] end
		local planC = SmarterSuspension.Plan(C.base, C.wheels, cfgB) -- frame and expectations only; nothing rebuilt
		register("C", C, planC, nil)
		C.r.copied_frames = frames
		local n = 0
		for _, w in ipairs(C.wheels) do
			for _, con in pairs(w.Constraints or {}) do if IsValid(con) and (con.Ent1 == C.base or con.Ent2 == C.base) then n = n + 1 end end
		end
		C.r.pasted_wheel_links = n
		vehicles[#vehicles + 1] = C
	else
		result.notes[#result.notes + 1] = "AdvDupe2 not mounted: paste test skipped"
	end

	for _, v in ipairs(vehicles) do
		v.built = snapshot(v)
		v.samples = {}
		v.r.axle_misalignment_built_deg = axleAlignment(v)
		unfreeze(v)
	end

	local t0 = CurTime()
	local stage = 0
	hook.Add("Think", "SS_SelfTest", function()
		local t = CurTime() - t0
		for _, v in ipairs(vehicles) do
			if (v.nextSample or 0) <= t then
				v.nextSample = t + 0.1
				local s = snapshot(v)
				s.t = t
				v.samples[#v.samples + 1] = s
			end
		end
		if stage == 0 and t >= 8 then
			stage = 1
			for _, v in ipairs(vehicles) do
				v.r.settle = settleMetrics(v)
				v.r.axle_misalignment_settled_deg = axleAlignment(v)
				v.loadBefore = snapshot(v)
				local p = v.base:GetPhysicsObject()
				p:SetMass(p:GetMass() + 600)
				p:Wake()
			end
		elseif stage == 1 and t >= 13 then
			stage = 2
			for _, v in ipairs(vehicles) do
				local after = snapshot(v)
				local fwdL, upL = v.fwdL, v.upL
				local angles, sink = {}, 0
				for i in ipairs(v.wheels) do
					local d = after.wheels[i] - v.loadBefore.wheels[i]
					-- Wheel moving up relative to the hull; positive angle = wheel moved backwards.
					angles[i] = math.deg(math.atan2(-d:Dot(fwdL), d:Dot(upL)))
					sink = sink + d:Dot(upL)
				end
				table.sort(angles)
				v.r.load = { mean_wheel_rise = sink / #v.wheels, travel_angle_median = angles[math.ceil(#angles / 2)],
					travel_angle_min = angles[1], travel_angle_max = angles[#angles] }
				local fwdW = frame(v):GetNormalized()
				v.pushDir = fwdW
				v.prePush = snapshot(v)
				for _, e in ipairs(v.all) do
					if IsValid(e) and not IsValid(e:GetParent()) then e:GetPhysicsObject():SetVelocity(fwdW * 150) end
				end
			end
		elseif stage == 2 and t >= 15 then
			stage = 3
			for _, v in ipairs(vehicles) do
				local vel = v.base:GetVelocity()
				local _, rightW = frame(v)
				local axleShare = 1
				for _, w in ipairs(v.wheels) do
					local av = w:GetPhysicsObject():GetAngleVelocity() -- local space, deg/s
					local len = av:Length()
					if len > 1 then axleShare = math.min(axleShare, math.abs(av.z) / len) end
				end
				local pitchNow = math.NormalizeAngle((v.base:GetAngles() - v.built.ang).p)
				local pitchStill = math.NormalizeAngle((v.prePush.ang - v.built.ang).p)
				v.r.roll = { pitch_still = pitchStill, pitch_coasting = pitchNow, speed_along = vel:Dot(v.pushDir), speed_side = math.abs(vel:Dot(rightW:GetNormalized())),
					min_axle_share_of_spin = axleShare }
				v.r.axle_misalignment_rolling_deg = axleAlignment(v)
			end
			hook.Remove("Think", "SS_SelfTest")
			file.CreateDir("ss_selftest")
			file.Write("ss_selftest/result.json", util.TableToJSON(result, true))
			for _, r in ipairs(result.vehicles) do
				log("%s mass=%.0f parts=%d parented=%d dz=%.2f std=%.3f pitch=%.2f roll=%.2f side=%.2f load_angle=%.1f roll_speed=%.0f axle=%.2f",
					r.name, r.planMass, r.parts, r.parented, r.settle.mean_dz, r.settle.std_dz, r.settle.max_pitch_dev,
					r.settle.max_roll_dev, r.settle.max_wheel_side_or_fore_shift, r.load.travel_angle_median,
					r.roll.speed_along, r.axle_misalignment_rolling_deg)
			end
			log("DONE")
		end
	end)
end

local function start()
	timer.Simple(3, function()
		local ok, err = pcall(run)
		if not ok then
			result.fatal = tostring(err)
			file.CreateDir("ss_selftest")
			file.Write("ss_selftest/result.json", util.TableToJSON(result, true))
			log("FATAL %s", tostring(err))
		end
	end)
end

-- Never runs in a normal game: only on a dedicated server whose data folder has the run marker.
if game.IsDedicated() and file.Exists("ss_selftest/run.txt", "DATA") then
	hook.Add("InitPostEntity", "SS_SelfTest", function()
		file.Delete("ss_selftest/run.txt")
		start()
	end)
	concommand.Add("ss_selftest_run", function(ply) if not IsValid(ply) then start() end end)
end
