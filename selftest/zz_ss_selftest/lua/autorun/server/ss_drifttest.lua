-- Tilted-travel pitch test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_drift.txt).
-- Uses the tool's own SS.Build. "disc" lanes copy ss_selftest.lua vehicle B: plate4x4 base, six 88 kg circle2x2 wheels
-- (95 across) 80 apart, so neighbours on a side overlap; "sphere" lanes use the 1060 kg hull and 100 kg sphere wheels of
-- ss_wheeltest.lua, which do not touch.
-- What it found (the "0.08 degrees of tail-down per degree of travel angle" recorded since 1.0):
--   * Touching wheels push each other apart. With vertical travel the arms take that push; with an angled axis a
--     sin(angle) share lands on the springs, unloading the front and loading the rear. disc20 sat 1.2 degrees tail-down
--     (front travel -1.8, rear +1.8), -20 the mirror image, 10 degrees half; 1/k with frequency; the same on
--     frictionless wheels, with car wheels and with arm length 1000. Frozen wheels, wheels spaced 100, spheres that do
--     not touch, or a no-collide between the wheels: level (0.01 degrees). With the hull frozen the overlapping
--     discs still rubbed each other round (front -280 degrees, rear +270 over 6 s).
--   * The self-test's "pitch_still" is read after +600 kg is added at the base centre, behind a front-ballasted
--     vehicle's mass centre, so it also holds a load tilt that has nothing to do with the angle (0.56 degrees at 0).
-- SS.Build now sets every wheel to no-collide all when No-collide is on; the *_nocollide_off lanes keep the old behaviour.
-- At rest (5-7 s) and after +600 kg on the base at 8 s (12-14 s) it logs the hull pitch against the built pose and each
-- wheel's travel; also the settle drift and wheel spin up to 7 s.
-- Output: data/ss_selftest/drift.json and "SS_DRIFT" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_drift.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_DRIFT " .. string.format(fmt, ...)) end

local HULL, WHEELM, R = 1060, 100, 21
local L6 = { Vector(-41.25, 72, -6), Vector(-41.25, 0, -6), Vector(-41.25, -72, -6),
	Vector(41.25, 72, -6), Vector(41.25, 0, -6), Vector(41.25, -72, -6) }

-- disc = ss_selftest.lua vehicle B geometry (plate4x4 base, circle2x2 wheels at +-80 / +-112, 200 kg ballast welded
-- 70 ahead and 26 up), at its BA tuning (1.8 Hz, damping 0.7). Every lane: rest window 5-7 s, then +600 kg on the
-- base at 8 s (as ss_selftest.lua does before "pitch_still"), loaded window 12-14 s.
local CASES = {
	{ name = "disc20", disc = true, angle = 20 },
	{ name = "discm20", disc = true, angle = -20 },
	{ name = "disc20_ballast", disc = true, ballast = 200, angle = 20 },
	{ name = "disc20_nocollide_off", disc = true, angle = 20, nocollide = 0 },
	{ name = "disc0_nocollide_off", disc = true, angle = 0, nocollide = 0 },
	{ name = "disc20_spaced100_nocollide_off", disc = true, angle = 20, spacing = 100, nocollide = 0 },
	{ name = "disc20_linked", disc = true, angle = 20, axles = 2 },
	{ name = "sphere20", angle = 20 },
}

local function ground(x, y)
	return util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
end

local function newProp(model, pos, ang)
	local e = ents.Create("prop_physics")
	e:SetModel(model) e:SetPos(pos) e:SetAngles(ang) e:Spawn() e:Activate()
	return e
end

local function spawn(x, y, c)
	if c.disc then
		local WHEEL = "models/hunter/tubes/circle2x2.mdl"
		local tmp = newProp(WHEEL, Vector(x, y, 5000), Angle())
		local size = tmp:OBBMaxs() - tmp:OBBMins()
		local Rd = math.max(size.x, size.y, size.z) / 2
		if c.sphere then Rd = c.sphere end
		tmp:Remove()
		local yawAng = Angle(0, c.yaw or 0, 0)
		local fwd, right = yawAng:Forward(), yawAng:Right()
		local origin = Vector(x, y, ground(x, y) + Rd + 20.5)
		local hull = newProp("models/hunter/plates/plate4x4.mdl", origin, yawAng)
		hull:GetPhysicsObject():SetMass(c.ballast and 860 or 1060)
		hull:GetPhysicsObject():EnableMotion(false)
		local wheels, extras = {}, {}
		for _, side in ipairs({ -1, 1 }) do
			local sp = c.spacing or 80
			for _, xo in ipairs({ sp, 0, -sp }) do
				local ang = Angle(0, c.yaw or 0, 0)
				ang:RotateAroundAxis(ang:Forward(), 90)
				local w = newProp(WHEEL, origin + fwd * xo + right * side * 112 - Vector(0, 0, 20), ang)
				if c.sphere then w:PhysicsInitSphere(Rd, "gm_ps_metaltire") end
				if c.ice then w:GetPhysicsObject():SetMaterial("friction_00") end
				w:GetPhysicsObject():SetMass(88)
				w:GetPhysicsObject():EnableMotion(false)
				wheels[#wheels + 1] = w
			end
		end
		if c.ballast then
			local b = newProp("models/hunter/blocks/cube1x1x1.mdl", origin + fwd * 70 + Vector(0, 0, 26), yawAng)
			b:GetPhysicsObject():SetMass(c.ballast)
			b:GetPhysicsObject():EnableMotion(false)
			constraint.Weld(b, hull, 0, 0, 0, true)
			extras[#extras + 1] = b
		end
		return { hull = hull, wheels = wheels, extras = extras }
	end
	local dz = c.low and 20 or 6
	local rw = c.rw or R
	local origin = Vector(x, y, ground(x, y) + rw + dz + 0.5)
	local hull = newProp("models/hunter/plates/plate1x1.mdl", origin, Angle(0, 90, 0))
	hull:PhysicsInitBox(Vector(-72, -36, -1), Vector(72, 36, 1))
	hull:GetPhysicsObject():SetMass(HULL)
	hull:GetPhysicsObject():EnableMotion(false)
	local wheels = {}
	for i, o in ipairs(L6) do
		local w = newProp("models/hunter/misc/sphere1x1.mdl", origin + (c.rw and Vector(o.x * 1.5, o.y * 1.5, o.z) or o) + Vector(0, 0, 6 - dz), Angle(0, 0, 0))
		w:PhysicsInitSphere(rw, "gm_ps_metaltire")
		w:GetPhysicsObject():SetMass(WHEELM)
		w:GetPhysicsObject():EnableMotion(false)
		wheels[i] = w
	end
	return { hull = hull, wheels = wheels, extras = {} }
end

local function find(w, typ)
	local out = {}
	for _, c in pairs(w.Constraints or {}) do
		if IsValid(c) and c.Type == typ then out[#out + 1] = c end
	end
	return out
end

local WINDOWS = { rest = { 5, 7 }, loaded = { 12, 14 } }

local function sample(v, a)
	local h, p = v.hull, v.plan
	local dAng = h:GetAngles() - v.builtAng
	a.pitch = a.pitch + math.NormalizeAngle(dAng.p)
	a.roll = a.roll + math.NormalizeAngle(dAng.r)
	for i, st in ipairs(p.stations) do
		local w = st.wheel
		local cW = w:GetPhysicsObject():LocalToWorld(w:GetPhysicsObject():GetMassCenter())
		local d = h:WorldToLocal(cW) - v.builtL[i]
		local ww = a.wheels[i] or { t = 0, a = 0 }
		a.wheels[i] = ww
		ww.t = ww.t + d:Dot(p.travelL) ww.a = ww.a + d:Dot(p.armL)
	end
	a.n = a.n + 1
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local live, out = {}, { cases = {} }
	for lane, c in ipairs(CASES) do
		local x = -9100 + ((lane - 1) % 4) * 3200
		local y = -9000 + math.floor((lane - 1) / 4) * 6000
		local v = spawn(x, y, c)
		local cfg = c.disc and { frequency = 1.8, damping_ratio = 0.7, travel_angle = c.angle }
			or { frequency = 3, damping_ratio = 0.45, travel_angle = c.angle }
		if c.arm then cfg.arm_length = c.arm end
		if c.freq then cfg.frequency = c.freq end
		if c.nocollide then cfg.nocollide = c.nocollide end
		if c.axles then cfg.axles = c.axles end
		local plan, err = SmarterSuspension.Build(nil, v.hull, v.wheels, cfg)
		if not plan then log("FATAL build %s: %s", c.name, tostring(err)) return end
		v.c, v.plan = c, plan
		local warns = {}
		for _, wtext in ipairs(plan.warnings) do if wtext:find("touch each other", 1, true) then warns[#warns + 1] = "touch-warning" end end
		v.note = ("touching=%d %s"):format(#(plan.touching or {}), table.concat(warns, " "))
		v.builtAng = v.hull:GetAngles()
		v.builtL = {}
		for i, st in ipairs(plan.stations) do
			local w = st.wheel
			v.builtL[i] = v.hull:WorldToLocal(w:GetPhysicsObject():LocalToWorld(w:GetPhysicsObject():GetMassCenter()))
		end
		v.acc = {}
		v.builtPos = v.hull:GetPos()
		v.wheelPos, v.spin = {}, {}
		for i, w in ipairs(v.wheels) do v.wheelPos[i] = w:GetPos() v.spin[i] = 0 end
		live[#live + 1] = v
	end

	local t0 = CurTime()
	local unfrozen, loaded, done = false, false, false
	local v0done = false
	hook.Add("Think", "SSDriftTest", function()
		local t = CurTime() - t0
		if not unfrozen and t > 0.5 then
			unfrozen = true
			for _, v in ipairs(live) do
				if not v.c.hullFrozen then
					for _, e in ipairs({ v.hull, unpack(v.extras) }) do e:GetPhysicsObject():EnableMotion(true) e:GetPhysicsObject():Wake() end
				end
				if not v.c.frozen then
					for _, w in ipairs(v.wheels) do w:GetPhysicsObject():EnableMotion(true) w:GetPhysicsObject():Wake() end
				end
			end
		end
		if not loaded and t > 8 then
			loaded = true
			for _, v in ipairs(live) do
				local hp = v.hull:GetPhysicsObject()
				hp:SetMass(hp:GetMass() + 600) hp:Wake()
			end
		end
		if unfrozen and t < 7 then
			local dt = engine.TickInterval()
			for _, v in ipairs(live) do
				local rightW = (v.hull:LocalToWorld(v.plan.right) - v.hull:GetPos()):GetNormalized()
				for i, w in ipairs(v.wheels) do
					local ph = w:GetPhysicsObject()
					v.spin[i] = v.spin[i] + ph:LocalToWorldVector(ph:GetAngleVelocity()):Dot(rightW) * dt
				end
			end
		end
		if t > 7 and not v0done then
			v0done = true
			for _, v in ipairs(live) do
				local fwdW = (v.hull:LocalToWorld(v.plan.forward) - v.hull:GetPos()):GetNormalized()
				v.hullShift = (v.hull:GetPos() - v.builtPos):Dot(fwdW)
				v.hullDrop = (v.hull:GetPos() - v.builtPos).z
				v.wheelShift = {}
				for i, w in ipairs(v.wheels) do v.wheelShift[i] = (w:GetPos() - v.wheelPos[i]):Dot(fwdW) end
			end
		end
		for wname, win in pairs(WINDOWS) do
			if t > win[1] and t < win[2] then
				for _, v in ipairs(live) do
					v.acc[wname] = v.acc[wname] or { n = 0, pitch = 0, roll = 0, wheels = {} }
					sample(v, v.acc[wname])
				end
			end
		end
		if t > 14.2 and not done then
			done = true
			hook.Remove("Think", "SSDriftTest")
			for _, v in ipairs(live) do
				local p = v.plan
				local r = { name = v.c.name, angle = v.c.angle, com_fwd = 0, wheels = {} }
				local xs = {}
				for i in ipairs(p.stations) do xs[i] = (v.builtL[i] - p.comL):Dot(p.forward) end
				r.com_fwd_of_wheel_mid = -(math.max(unpack(xs)) + math.min(unpack(xs))) / 2
				for wname in pairs(WINDOWS) do
					local a = v.acc[wname]
					r[wname] = { pitch = a.pitch / a.n, roll = a.roll / a.n, travel = {} }
					for i in ipairs(p.stations) do r[wname].travel[i] = a.wheels[i].t / a.n end
				end
				out.cases[#out.cases + 1] = r
				local function tr(list)
					local s = {}
					for i, x in ipairs(list) do s[i] = ("%.0f:%.2f"):format(xs[i], x) end
					return table.concat(s, " ")
				end
				r.note = v.note
				log("%s angle=%d comfwd=%.1f rest_pitch=%.3f loaded_pitch=%.3f %s", r.name, r.angle, r.com_fwd_of_wheel_mid,
					r.rest.pitch, r.loaded.pitch, v.note)
				log("   rest travel x:t %s", tr(r.rest.travel))
				log("   load travel x:t %s", tr(r.loaded.travel))
				log("   settle: hull fwd %.2f drop %.2f | wheel fwd %s | spin deg %s", v.hullShift, v.hullDrop, tr(v.wheelShift), tr(v.spin))
				r.hull_fwd, r.hull_drop, r.wheel_fwd, r.spin = v.hullShift, v.hullDrop, v.wheelShift, v.spin
			end
			file.Write("ss_selftest/drift.json", util.TableToJSON(out, true))
			log("DONE")
		end
	end)
end

hook.Add("InitPostEntity", "SSDriftTest", function() timer.Simple(2, run) end)
