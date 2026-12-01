-- Heavy physical parts test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_heavy.txt).
-- Old builds weld or pivot heavy props instead of parenting them. Two rigs, built with the simple menu (Firmness 50):
--   A. a physical turret: a 300 kg ring on a vertical Axis and a 400 kg gun welded to it 70 units off the axis. The
--      build should be level for the turret's AVERAGE position, so turned forward, left, back and right (locked each
--      time with a weld made after the build) the hull tilts by equal and opposite amounts, the size the model says.
--   B. wheels axled to side plates welded to the hull: the build must take those axles off, and the wheels must then
--      move on their springs when the hull is pushed down.
-- Output: data/ss_selftest/heavy.json and "SS_HEAVY" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_heavy.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_HEAVY " .. string.format(fmt, ...)) end
local R = 21
local SSMotion = include("smarter_suspension/motion.lua")

local function ground(x, y)
	return util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
end
local function box(pos, mins, maxs, kg, model)
	local e = ents.Create("prop_physics")
	e:SetModel(model or "models/hunter/plates/plate1x1.mdl") e:SetPos(pos) e:SetAngles(Angle(0, 0, 0)) e:Spawn() e:Activate()
	if mins then e:PhysicsInitBox(mins, maxs) end
	e:GetPhysicsObject():SetMass(kg)
	e:GetPhysicsObject():EnableMotion(false)
	return e
end
local function wheel(pos)
	local w = box(pos, nil, nil, 100, "models/hunter/misc/sphere1x1.mdl")
	w:PhysicsInitSphere(R, "gm_ps_metaltire")
	w:GetPhysicsObject():SetMass(100)
	w:GetPhysicsObject():EnableMotion(false)
	return w
end
local function sixWheels(origin)
	local ws = {}
	for _, side in ipairs({ -1, 1 }) do
		for k = -1, 1 do ws[#ws + 1] = wheel(origin + Vector(k * 70, side * 60, -14)) end
	end
	return ws
end
local function all(rig)
	local t = { rig.hull }
	for _, e in ipairs(rig.wheels) do t[#t + 1] = e end
	for _, e in ipairs(rig.extra or {}) do t[#t + 1] = e end
	return t
end
local function release(rig)
	for _, e in ipairs(all(rig)) do local po = e:GetPhysicsObject() po:EnableMotion(true) po:Wake() end
end
local function tilt(rig) -- roll (right side up +) and pitch (nose up +), degrees, from the plan's axes in world space
	local o = rig.hull:GetPos()
	local r = (rig.hull:LocalToWorld(rig.plan.right) - o):GetNormalized()
	local f = (rig.hull:LocalToWorld(rig.plan.forward) - o):GetNormalized()
	return -math.deg(math.asin(math.Clamp(r.z, -1, 1))), math.deg(math.asin(math.Clamp(f.z, -1, 1)))
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local out = { pass = true, turret = {}, plates = {} }
	local function fail(fmt, ...) out.pass = false log("FAIL " .. fmt, ...) end

	-- A: physical turret
	local oA = Vector(-6000, -6000, 0) oA.z = ground(oA.x, oA.y) + R + 14
	local A = { hull = box(oA, Vector(-90, -45, -3), Vector(90, 45, 3), 1500) }
	A.wheels = sixWheels(oA)
	local pivot = oA + Vector(0, 0, 12)
	local ring = box(pivot, Vector(-20, -20, -6), Vector(20, 20, 6), 300)
	local gun = box(pivot + Vector(70, 0, 10), Vector(-40, -5, -5), Vector(40, 5, 5), 400)
	A.extra = { ring, gun }
	constraint.Axis(ring, A.hull, 0, 0, Vector(0, 0, 0), A.hull:WorldToLocal(pivot + Vector(0, 0, 20)), 0, 0, 0, 1)
	constraint.Weld(gun, ring, 0, 0, 0, true)

	-- B: wheels axled to side plates welded to the hull
	local oB = Vector(-3000, -6000, 0) oB.z = ground(oB.x, oB.y) + R + 14
	local B = { hull = box(oB, Vector(-90, -45, -3), Vector(90, 45, 3), 1200) }
	B.wheels = sixWheels(oB)
	local plates = {}
	for _, side in ipairs({ -1, 1 }) do
		local p = box(oB + Vector(0, side * 30, -10), Vector(-110, -2, -8), Vector(110, 2, 8), 100)
		constraint.Weld(p, B.hull, 0, 0, 0, true)
		plates[#plates + 1] = p
	end
	B.extra = plates
	for _, w in ipairs(B.wheels) do
		local side = w:GetPos().y > oB.y and 2 or 1
		local c = w:GetPos()
		constraint.Axis(w, plates[side], 0, 0, Vector(0, 0, 0), plates[side]:WorldToLocal(c + Vector(0, side == 2 and -20 or 20, 0)), 0, 0, 0, 1)
	end

	timer.Simple(1, function()
		local cfg = { advanced = 0, firmness = 50, axles = 1 }
		A.plan = SmarterSuspension.Build(nil, A.hull, A.wheels, cfg)
		B.plan = SmarterSuspension.Build(nil, B.hull, B.wheels, cfg)
		log("A: sprung %.0f kg, swing %.0f kg u (want 400 x 70 = 28000), %d turret group(s), %.2f Hz", A.plan.mass,
			A.plan.swing or -1, A.plan.turrets or -1, A.plan.frequency)
		log("B: %s wheel mounts on hull parts, warnings: %s", tostring(B.plan.hullMounts), table.concat(B.plan.warnings, " | "))
		out.turret.swing, out.turret.freq, out.plates.mounts = A.plan.swing, A.plan.frequency, B.plan.hullMounts
		if math.abs((A.plan.swing or 0) - 28000) > 1500 then fail("A: swing %.0f, expected about 28000", A.plan.swing or -1) end
		if B.plan.hullMounts ~= 6 then fail("B: expected 6 wheel mounts on the side plates, got %s", tostring(B.plan.hullMounts)) end
	end)
	timer.Simple(2.5, function() release(A) release(B) end)
	timer.Simple(3, function()
		local left = 0
		for _, w in ipairs(B.wheels) do
			for _, c in pairs(w.Constraints or {}) do
				if IsValid(c) and c.Type == "Axis" then left = left + 1 end
			end
		end
		out.plates.axlesLeft = left
		log("B: %d old axles left after the build (want 0)", left)
		if left > 0 then fail("B: %d old axles still hold wheels to the side plates", left) end
	end)

	-- turret headings: rotate ring and gun about the axis (in the hull's frame), lock with a weld, settle, sample
	local ringL, gunL = {}, {}
	timer.Simple(2.4, function()
		ringL.p, ringL.a = WorldToLocal(ring:GetPos(), ring:GetAngles(), A.hull:GetPos(), A.hull:GetAngles())
		gunL.p, gunL.a = WorldToLocal(gun:GetPos(), gun:GetAngles(), A.hull:GetPos(), A.hull:GetAngles())
	end)
	local pivotL = Vector(0, 0, 12)
	local lock
	local headings = { 0, 90, 180, 270 }
	local function turnTo(h)
		if IsValid(lock) then lock:Remove() end
		local turn = Angle(0, h, 0)
		for _, pr in ipairs({ { ring, ringL }, { gun, gunL } }) do
			local rp, ra = WorldToLocal(pr[2].p, pr[2].a, pivotL, Angle(0, 0, 0))
			local lp, la = LocalToWorld(rp, ra, pivotL, turn)
			local wp, wa = LocalToWorld(lp, la, A.hull:GetPos(), A.hull:GetAngles())
			pr[1]:SetPos(wp) pr[1]:SetAngles(wa)
			local po = pr[1]:GetPhysicsObject()
			po:SetVelocity(A.hull:GetPhysicsObject():GetVelocity()) po:Wake()
		end
		lock = constraint.Weld(ring, A.hull, 0, 0, 0, true)
	end
	for i, h in ipairs(headings) do
		local t0 = 4 + (i - 1) * 4
		timer.Simple(t0, function() turnTo(h) end)
		timer.Simple(t0 + 3, function()
			local rs, ps, n = 0, 0, 0
			timer.Create("SSHeavyS" .. i, 0.05, 15, function()
				local r, p = tilt(A)
				rs, ps, n = rs + r, ps + p, n + 1
				if n == 15 then
					out.turret[h] = { roll = rs / n, pitch = ps / n }
					log("A: turret at %3d deg: roll %+.3f, pitch %+.3f", h, rs / n, ps / n)
					-- where the give is: each wheel's travel against the hull (from rest at heading 0), the moment the
					-- springs push back with, the ring's tilt against the hull, and each tyre's height above the ground
					local sm, parts = 0, {}
					for j, st in ipairs(A.plan.stations) do
						local c = A.hull:WorldToLocal(st.wheel:GetPos())
						A.z0 = A.z0 or {}
						if h == 0 then A.z0[j] = c end
						local dz = (c - A.z0[j]):Dot(A.plan.up)
						local y = (st.centerL - A.plan.comL):Dot(A.plan.right)
						sm = sm + st.constant * dz * y
						local gz = st.wheel:GetPos().z - R - ground(st.wheel:GetPos().x, st.wheel:GetPos().y)
						parts[#parts + 1] = ("w%d y%+.0f dz%+.2f gap%+.2f"):format(j, y, dz, gz)
					end
					local _, ra = WorldToLocal(Vector(), ring:GetAngles(), Vector(), A.hull:GetAngles())
					log("A:   %s", table.concat(parts, " | "))
					log("A:   spring moment %.3g (turret moment g S = %.3g); ring vs hull p%+.2f r%+.2f", sm,
						SSMotion.G * (A.plan.swing or 0), ra.p, ra.r)
				end
			end)
		end)
	end

	-- B: push the hull down and watch a wheel move against it
	timer.Simple(10, function()
		local w = B.wheels[1]
		local z0 = B.hull:WorldToLocal(w:GetPos()).z
		local most = 0
		B.hull:GetPhysicsObject():SetVelocity(B.hull:GetPhysicsObject():GetVelocity() + Vector(0, 0, -120))
		timer.Create("SSHeavyB", 0.02, 50, function()
			most = math.max(most, math.abs(B.hull:WorldToLocal(w:GetPos()).z - z0))
		end)
		timer.Simple(1.1, function()
			out.plates.travel = most
			log("B: wheel moved %.2f u against the hull when pushed (want > 1)", most)
			if most <= 1 then fail("B: the wheel did not move on its spring (%.2f u)", most) end
		end)
	end)

	timer.Simple(21, function()
		local t = out.turret
		if t[0] and t[90] and t[180] and t[270] then
			-- model: the turret's moment g S at 90 deg is a sideways push of g S / W on the built springs
			local veh = { mass = A.plan.mass, wheelMass = 600, stations = {} }
			for i, st in ipairs(A.plan.stations) do
				local d = st.centerL - A.plan.comL
				veh.stations[i] = { x = d:Dot(A.plan.forward), y = d:Dot(A.plan.right), z = d:Dot(A.plan.up), r = st.radius,
					k = st.constant, c = st.damping, m = st.massShare, wm = st.wheelMass }
			end
			local W = SSMotion.moment(veh)
			local push = SSMotion.G * (A.plan.swing or 0) / W
			local _, _, ph = SSMotion.static(veh, 0, push)
			local _, th = SSMotion.static(veh, push, 0)
			local roll90, pitch0 = math.abs(math.deg(ph or 0)), math.abs(math.deg(th or 0))
			local rollSym = (t[90].roll + t[270].roll) / 2 -- left and right should cancel: what is left is the build's offset
			local pitchSym = (t[0].pitch + t[180].pitch) / 2
			local rollSwing = (t[90].roll - t[270].roll) / 2
			local pitchSwing = (t[0].pitch - t[180].pitch) / 2
			out.turret.offsetRoll, out.turret.offsetPitch = rollSym, pitchSym
			out.turret.swingRoll, out.turret.swingPitch = rollSwing, pitchSwing
			out.turret.modelRoll, out.turret.modelPitch = roll90, pitch0
			log("A: roll left/right %+.3f / %+.3f -> offset %+.3f, swing %.3f (model %.3f)", t[90].roll, t[270].roll, rollSym,
				math.abs(rollSwing), roll90)
			log("A: pitch front/back %+.3f / %+.3f -> offset %+.3f, swing %.3f (model %.3f)", t[0].pitch, t[180].pitch, pitchSym,
				math.abs(pitchSwing), pitch0)
			if math.abs(pitchSym) > 0.35 * math.abs(pitchSwing) then
				fail("A: the hull is not level for the turret's average position (pitch offset %.3f vs swing %.3f)", pitchSym, pitchSwing)
			end
		else
			fail("A: missing turret samples")
		end
		file.Write("ss_selftest/heavy.json", util.TableToJSON(out, true))
		log("DONE pass=%s", tostring(out.pass))
	end)
end

hook.Add("InitPostEntity", "SS_HeavyTest", function() timer.Simple(2, run) end)
