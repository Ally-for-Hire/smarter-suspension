-- Any-vehicle test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_any.txt).
-- Six builds side by side, each tuned by SS.Optimize and built by SS.Build with what it returned:
--   square (control), a baseplate turned 30 deg under its wheels (tyres, and spheres), one pitched 20 deg, a block of
--   three times the plate's weight far off centre, and raised end wheels.
-- At rest (6 s) each hull must keep the angle (1 deg) and height (2 units) it was built at. Then every wheel gets the
-- same torque about the axle line for 2 s: the vehicle must roll forward, straight, without its hull shaking.
-- Output: data/ss_selftest/any.json and "SS_ANY" log lines. Takes about 12 s.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_any.txt", "DATA")) then return end
local Shape = include("smarter_suspension/wheel_shape.lua")
local function log(fmt, ...) print("SS_ANY " .. string.format(fmt, ...)) end

local TYRE = "models/props_phx/smallwheel.mdl"
local CASES = {
	{ name = "square" }, { name = "turned", yaw = 30 }, { name = "turned spheres", yaw = 30, sphere = true },
	{ name = "pitched", pitch = 20, up = 45 }, { name = "off centre", block = Vector(45, 18, 0) }, { name = "raised", raised = true },
}
local function prop(model, pos, ang, mass)
	local e = ents.Create("prop_physics")
	e:SetModel(model) e:SetPos(pos) e:SetAngles(ang) e:Spawn() e:Activate()
	local po = e:GetPhysicsObject()
	po:SetMass(mass) po:EnableMotion(false)
	return e
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local out = { cases = {}, pass = true }
	local function check(cond, fmt, ...)
		local msg = string.format(fmt, ...)
		log("%s %s", cond and "PASS" or "FAIL", msg)
		out.cases[#out.cases + 1] = { pass = cond and true or false, msg = msg }
		if not cond then out.pass = false end
	end
	local live = {}
	for lane, c in ipairs(CASES) do
		local x, y = -7200, 7000 - (lane - 1) * 700
		local g = util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
		local probe = ents.Create("prop_physics")
		probe:SetModel(TYRE)
		local mn, mx = probe:OBBMins(), probe:OBBMaxs()
		probe:Remove()
		local r = math.max(mx.x - mn.x, mx.y - mn.y, mx.z - mn.z) / 2
		local tp, ty, tr = Shape.turnFor(Shape.axleOf(mn, mx))
		-- plate2x4 is longer along its local y: turn it so the long side runs along world x, then by the case's angle
		local hull = prop("models/hunter/plates/plate2x4.mdl", Vector(x, y, g + r + (c.up or 12)), Angle(0, 90 + (c.yaw or 0), 0), 1000)
		if c.pitch then
			local a = hull:GetAngles()
			a:RotateAroundAxis(Vector(0, 1, 0), c.pitch)
			hull:SetAngles(a)
		end
		if c.block then
			local b = prop("models/hunter/blocks/cube075x075x075.mdl", hull:GetPos() + c.block + Vector(0, 0, 20), Angle(0, 0, 0), 3000)
			constraint.Weld(hull, b, 0, 0, 0, true)
		end
		local wheels = {}
		for side = -1, 1, 2 do
			for i = -2, 2 do
				local lift = c.raised and math.abs(i) == 2 and 12 or 0
				local w = prop(TYRE, Vector(x + i * 40, y + side * 62, g + r + 0.1 + lift), Angle(tp, ty, tr), 60)
				if c.sphere then
					SmarterSuspension.MakeSpherical(w, r, 60)
					w:GetPhysicsObject():EnableMotion(false)
				end
				wheels[#wheels + 1] = w
			end
		end
		local best, err = SmarterSuspension.Optimize(hull, wheels, { advanced = 0, firmness = 50 })
		if not best then check(false, "%s: optimize: %s", c.name, tostring(err)) else
			local cfg = table.Copy(best.set)
			cfg.advanced = 0
			local v = { c = c, hull = hull, wheels = wheels, z0 = hull:GetPos().z, up0 = hull:GetUp(), g = g, r = r }
			local plan, why = SmarterSuspension.Build(nil, hull, wheels, cfg, function()
				v.built = true
				for _, e in ipairs(ents.FindInBox(Vector(x - 340, y - 340, g - 50), Vector(x + 340, y + 340, g + 400))) do
					local po = e:GetClass() == "prop_physics" and e:GetPhysicsObject()
					if IsValid(po) then po:EnableMotion(true) po:Wake() end
				end
			end)
			v.plan = plan
			check(plan, "%s: builds (%s), Firmness %d, wheel mass %g, %d warnings", c.name, tostring(why and "ok"), best.set.firmness,
				best.set.wheel_ratio, plan and #plan.warnings or -1)
			if plan then live[#live + 1] = v end
		end
	end

	timer.Simple(6, function()
		for _, v in ipairs(live) do
			local tilt = math.deg(math.acos(math.min(1, v.hull:GetUp():Dot(v.up0))))
			local dz = v.hull:GetPos().z - v.z0
			check(v.built and tilt < 1, "%s: rests %.2f deg from the angle it was built at", v.c.name, tilt)
			check(math.abs(dz) < 2, "%s: rests %.2f units from its built height", v.c.name, dz)
			if v.c.raised then
				local low = math.huge
				for i, st in ipairs(v.plan.stations) do
					if st.load == 0 then low = math.min(low, v.wheels[i]:GetPhysicsObject():LocalToWorld(v.wheels[i]:GetPhysicsObject():GetMassCenter()).z - v.r - v.g) end
				end
				check(low > 9 and low < 15, "%s: the raised wheels hang %.1f above the ground (built 12.1)", v.c.name, low)
			end
			v.p1, v.yaw1 = v.hull:GetPos(), v.hull:GetAngles().y
			v.rate, v.n = 0, 0
		end
		local t0 = CurTime()
		hook.Add("Tick", "ss_any_drive", function()
			for _, v in ipairs(live) do
				for _, w in ipairs(v.wheels) do
					local po = w:GetPhysicsObject()
					-- torque about world y (every axle line here); 0.35 g worth of push, in kg m^2 deg/s like ss_axistest.lua
					po:ApplyTorqueCenter(Vector(0, 1, 0) * (v.plan.mass / #v.wheels) * 0.35 * 600 * v.r * 0.0254 ^ 2 * 57.3 * engine.TickInterval())
				end
				local av = v.hull:GetPhysicsObject():GetAngleVelocity()
				v.rate, v.n = v.rate + av:LengthSqr(), v.n + 1
			end
			if CurTime() - t0 < 2 then return end
			hook.Remove("Tick", "ss_any_drive")
			for _, v in ipairs(live) do
				local d = v.hull:GetPos() - v.p1
				local yaw = math.abs(math.AngleDifference(v.hull:GetAngles().y, v.yaw1))
				local rms = math.sqrt(v.rate / v.n)
				check(math.abs(d.x) > 30 and math.abs(d.y) < 0.1 * math.abs(d.x) and yaw < 5,
					"%s: driven, rolls %.0f forward, %.1f sideways, turns %.1f deg", v.c.name, d.x, d.y, yaw)
				check(rms < 15, "%s: hull turn rate while driving %.1f deg/s RMS", v.c.name, rms)
			end
			log("RESULT %s", out.pass and "PASS" or "FAIL")
			file.Write("ss_selftest/any.json", util.TableToJSON(out, true))
		end)
	end)
end
hook.Add("InitPostEntity", "ss_any", function() timer.Simple(3, run) end)
