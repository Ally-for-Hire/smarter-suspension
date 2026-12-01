-- Steady lean test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_lean.txt).
-- A steady turn pushes every part of the vehicle sideways; a sideways part of gravity does the same, so this tilts
-- gravity by 0.3 g and measures how far each hull leans, against the motion model (motion.lua M.static):
--   * "hull only": the lever is the hull's mass x its height above the ground (the model before 1.7.1);
--   * "with wheels": plus each wheel's mass x its axle height (wheels lean with the hull).
-- Three tanks with the same 1500 kg hull and six wheels: 200 kg wheels and 25 kg wheels at 1.5 Hz (the two models
-- disagree most here), and 200 kg wheels at 2.5 Hz. Sliding sideways would spoil the reading, so it is reported.
-- Output: data/ss_selftest/lean.json and "SS_LEAN" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_lean.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_LEAN " .. string.format(fmt, ...)) end
local R, G_LAT = 21, 0.3
local SSMotion = include("smarter_suspension/motion.lua")

local function ground(x, y)
	return util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
end
local function newProp(model, pos)
	local e = ents.Create("prop_physics")
	e:SetModel(model) e:SetPos(pos) e:SetAngles(Angle(0, 0, 0)) e:Spawn() e:Activate()
	return e
end
-- six wheels, three a side 70 apart, 60 either side of the middle; the hull's weight 14 above the wheel centres
local function spawn(x, y, wheelKg)
	local origin = Vector(x, y, ground(x, y) + R + 14)
	local hull = newProp("models/hunter/plates/plate1x1.mdl", origin)
	hull:PhysicsInitBox(Vector(-90, -45, -3), Vector(90, 45, 3))
	hull:GetPhysicsObject():SetMass(1500)
	hull:GetPhysicsObject():EnableMotion(false)
	local wheels = {}
	for _, side in ipairs({ -1, 1 }) do
		for k = -1, 1 do
			local w = newProp("models/hunter/misc/sphere1x1.mdl", origin + Vector(k * 70, side * 60, -14))
			w:PhysicsInitSphere(R, "gm_ps_metaltire")
			w:GetPhysicsObject():SetMass(wheelKg)
			w:GetPhysicsObject():EnableMotion(false)
			wheels[#wheels + 1] = w
		end
	end
	return { hull = hull, wheels = wheels, wheelKg = wheelKg, rolls = {} }
end
local function vehFromPlan(p, withWheels)
	local veh = { mass = p.mass, stations = {} }
	for i, st in ipairs(p.stations) do
		local d = st.centerL - p.comL
		veh.stations[i] = { x = d:Dot(p.forward), y = d:Dot(p.right), z = d:Dot(p.up), r = st.radius, k = st.constant,
			c = st.damping, m = st.massShare, wm = withWheels and st.wheelMass or 0 }
	end
	return veh
end
local function rollOf(v)
	-- the hull's lean: how far its right axis (the plan's, in world space) tilts out of level (degrees)
	local right = (v.hull:LocalToWorld(v.plan.right) - v.hull:GetPos()):GetNormalized()
	return math.deg(math.asin(math.Clamp(right.z, -1, 1)))
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local out = { cases = {}, pass = true, g = G_LAT }
	local rigs = {
		{ name = "heavy wheels 1.5 Hz", f = 1.5, v = spawn(-6000, -6000, 200) },
		{ name = "light wheels 1.5 Hz", f = 1.5, v = spawn(-3000, -6000, 25) },
		{ name = "heavy wheels 2.5 Hz", f = 2.5, v = spawn(0, -6000, 200) },
	}
	local gravity0 = physenv.GetGravity()
	timer.Simple(1, function()
		for _, rig in ipairs(rigs) do
			local cfg = { advanced = 1, manual = "frequency", frequency = rig.f, firmness = 50, axles = 1 }
			rig.v.plan = SmarterSuspension.Build(nil, rig.v.hull, rig.v.wheels, cfg)
		end
	end)
	timer.Simple(2.5, function()
		for _, rig in ipairs(rigs) do
			for _, e in ipairs({ rig.v.hull, unpack(rig.v.wheels) }) do
				local po = e:GetPhysicsObject() po:EnableMotion(true) po:Wake()
			end
		end
	end)
	local function wake() -- sleeping objects ignore a gravity change: keep every part awake while it is tilted
		for _, rig in ipairs(rigs) do
			for _, e in ipairs({ rig.v.hull, unpack(rig.v.wheels) }) do
				if IsValid(e) then e:GetPhysicsObject():Wake() end
			end
		end
	end
	local function sample(key)
		wake()
		for _, rig in ipairs(rigs) do
			local list = rig.v.rolls[key] or {}
			list[#list + 1] = rollOf(rig.v)
			rig.v.rolls[key] = list
		end
	end
	local function mean(t) local s = 0 for _, x in ipairs(t) do s = s + x end return s / math.max(#t, 1) end
	-- level: average 5.5-6.5 s; then tilt gravity sideways (world -y) and average 10.5-11.5 s
	timer.Simple(5.5, function() timer.Create("SSLeanA", 0.05, 20, function() sample("level") end) end)
	timer.Simple(6.6, function()
		for _, rig in ipairs(rigs) do rig.v.pos0 = rig.v.hull:GetPos() end
		physenv.SetGravity(Vector(0, -G_LAT * -gravity0.z, gravity0.z))
		wake()
		timer.Create("SSLeanWake", 0.1, 38, wake)
		log("gravity now %s", tostring(physenv.GetGravity()))
	end)
	timer.Simple(10.5, function() timer.Create("SSLeanB", 0.05, 20, function() sample("push") end) end)
	timer.Simple(11.7, function()
		physenv.SetGravity(gravity0)
		local a = G_LAT * SSMotion.G
		for _, rig in ipairs(rigs) do
			local v, p = rig.v, rig.v.plan
			local lean = math.abs(mean(v.rolls.push) - mean(v.rolls.level))
			local _, _, phOld = SSMotion.static(vehFromPlan(p, false), 0, a)
			local _, _, phNew = SSMotion.static(vehFromPlan(p, true), 0, a)
			local old, new = math.deg(math.abs(phOld or 0)), math.deg(math.abs(phNew or 0))
			local slid = (v.hull:GetPos() - v.pos0):Length2D()
			local c = { name = rig.name, measured = lean, hullOnly = old, withWheels = new, slid = slid,
				wheelKg = v.wheelKg, freq = p.frequency, sprung = p.mass }
			out.cases[#out.cases + 1] = c
			log("%-20s measured %.3f deg | model hull only %.3f, with wheels %.3f | slid %.1f u | sprung %.0f kg, %.2f Hz",
				rig.name, lean, old, new, slid, p.mass, p.frequency)
			if slid > 20 then out.pass = false log("FAIL %s slid %.1f u: the reading is not a steady lean", rig.name, slid) end
		end
		local h, l = out.cases[1], out.cases[2]
		out.wheelsMatter = h.measured / math.max(l.measured, 1e-6)
		log("heavy / light measured lean ratio %.2f (hull-only model %.2f, with-wheels model %.2f)", out.wheelsMatter,
			h.hullOnly / math.max(l.hullOnly, 1e-6), h.withWheels / math.max(l.withWheels, 1e-6))
		file.Write("ss_selftest/lean.json", util.TableToJSON(out, true))
		log("DONE pass=%s", tostring(out.pass))
	end)
end

hook.Add("InitPostEntity", "SS_LeanTest", function() timer.Simple(2, run) end)
