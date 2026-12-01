-- Spring stiffness probe for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_stiff.txt).
-- Does a built suspension deliver the spring constants it was given? A 2200 kg hull on six 100 kg wheels is built at
-- 1.5, 2.5, 3.5 and 4.3 Hz (advanced, Bounce frequency open); after it settles a 300 kg block is welded on, either at
-- the middle (the hull sinks: heave) or 40 units to the side (it rolls). Measured sink and roll against the springs'
-- own constants: delivered / nominal stiffness = nominal deflection / measured deflection.
-- Output: data/ss_selftest/stiff.json and "SS_STIFF" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_stiff.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_STIFF " .. string.format(fmt, ...)) end
local R, G = 21, 600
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
local function rig(x, y, f, side, wheelKg, hullKg, kSet)
	wheelKg, hullKg = wheelKg or 100, hullKg or 2200
	local o = Vector(x, y, 0) o.z = ground(x, y) + R + 14
	local r = { f = f, side = side, wheelKg = wheelKg, hullKg = hullKg, kSet = kSet,
		hull = box(o, Vector(-90, -45, -3), Vector(90, 45, 3), hullKg), wheels = {} }
	for _, s in ipairs({ -1, 1 }) do
		for k = -1, 1 do
			local w = box(o + Vector(k * 70, s * 60, -14), nil, nil, 100, "models/hunter/misc/sphere1x1.mdl")
			w:PhysicsInitSphere(R, "gm_ps_metaltire") w:GetPhysicsObject():SetMass(wheelKg) w:GetPhysicsObject():EnableMotion(false)
			r.wheels[#r.wheels + 1] = w
		end
	end
	r.block = box(o + Vector(0, side, 30), Vector(-10, -10, -10), Vector(10, 10, 10), 300)
	return r
end
local function tiltAndZ(r)
	local o = r.hull:GetPos()
	local right = (r.hull:LocalToWorld(r.plan.right) - o):GetNormalized()
	local gap = 0 -- mean tyre height above the ground: how far the tyres sink into it under load
	for _, w in ipairs(r.wheels) do local p = w:GetPos() gap = gap + (p.z - R - ground(p.x, p.y)) / #r.wheels end
	return math.deg(math.asin(math.Clamp(right.z, -1, 1))), o.z, gap
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local rigs, out = {}, { cases = {} }
	-- one spring constant (150000, above the suspected cap) on different wheel and hull masses, heave only
	for i, m in ipairs({ { 50, 2200 }, { 100, 2200 }, { 200, 2200 }, { 400, 2200 }, { 100, 1100 }, { 100, 4400 } }) do
		rigs[#rigs + 1] = rig(-6000 + (i - 1) * 1200, -6000, 0, 0, m[1], m[2], 150000)
	end
	rigs[#rigs + 1] = rig(-6000, -4500, 0, 0, 100, 2200, 40000)
	rigs[#rigs + 1] = rig(-4800, -4500, 0, 0, 100, 2200, 60000)
	-- where a stiff suspension stops being stable: light and heavy hulls on stiffer and stiffer springs (the plan's
	-- omega x tick is logged next to whether the hull rattles)
	-- the plan's stability guard (automatic values only): light hulls asked for stiff springs must come out steady
	local guarded = { { "auto 4.6 Hz", 4.6, 1100 }, { "auto 5.5 Hz", 5.5, 1100 }, { "auto 4.6 Hz", 4.6, 2200 },
		{ "auto 6 Hz, 50 kg wheels", 6, 1100, 50 } }
	for i, v in ipairs(guarded) do
		local r = rig(-3600 + (i - 1) * 1200, -3000, 0, 0, v[4] or 100, v[3], 1)
		r.label, r.extra = v[1], { manual = "frequency", frequency = v[2], override_constant = 0 }
		rigs[#rigs + 1] = r
	end
	timer.Simple(1, function()
		for _, r in ipairs(rigs) do
			local cfg = { advanced = 1, manual = "override_constant", override_constant = r.kSet, axles = 1 }
			if r.extra and r.extra.frequency then r.kSet = nil end
			for k, v in pairs(r.extra or {}) do cfg[k] = v end
			r.plan = SmarterSuspension.Build(nil, r.hull, r.wheels, cfg)
		end
	end)
	timer.Simple(2.5, function()
		for _, r in ipairs(rigs) do
			for _, e in ipairs({ r.hull, unpack(r.wheels) }) do local po = e:GetPhysicsObject() po:EnableMotion(true) po:Wake() end
		end
	end)
	-- a sleeping object stops where it is, inside a dead band as big as these deflections: keep everything awake
	timer.Create("SSStiffWake", 0.05, 0, function()
		for _, r in ipairs(rigs) do
			if r.plan then for _, e in ipairs({ r.hull, r.block, unpack(r.wheels) }) do if IsValid(e) then e:GetPhysicsObject():Wake() end end end
		end
	end)
	local function avg(key)
		for _, r in ipairs(rigs) do r[key] = { 0, 0, 0 } end
		timer.Create("SSStiff" .. key, 0.05, 20, function()
			for _, r in ipairs(rigs) do
				local t, z, g = tiltAndZ(r)
				r[key][1], r[key][2], r[key][3] = r[key][1] + t / 20, r[key][2] + z / 20, r[key][3] + g / 20
				r[key][4], r[key][5] = math.min(r[key][4] or 1e9, z), math.max(r[key][5] or -1e9, z) -- jitter
			end
		end)
	end
	timer.Simple(6, function() avg("before") end)
	timer.Simple(7.2, function()
		for _, r in ipairs(rigs) do
			-- drop the block straight onto its spot: weld where it hangs, then let it go
			local tgt = r.hull:LocalToWorld(Vector(0, r.side, 13))
			r.block:SetPos(tgt) r.block:SetAngles(r.hull:GetAngles())
			constraint.Weld(r.block, r.hull, 0, 0, 0, true)
			local po = r.block:GetPhysicsObject() po:EnableMotion(true) po:Wake()
			r.hull:GetPhysicsObject():Wake()
		end
	end)
	timer.Simple(12, function() avg("after") end)
	timer.Simple(13.5, function()
		for _, r in ipairs(rigs) do
			local K, Kr, sumk = 0, 0, 0
			for _, st in ipairs(r.plan.stations) do
				local y = (st.centerL - r.plan.comL):Dot(r.plan.right)
				sumk, Kr = sumk + st.constant, Kr + st.constant * y * y
			end
			local dz = r.before[2] - r.after[2]
			local sinkGround = r.before[3] - r.after[3]
			if sinkGround > 0.02 then log("  tyres sank %.3f u into the ground", sinkGround) end
			local droll = r.after[1] - r.before[1]
			local c = { f = r.f, side = r.side, k = r.plan.stations[1].constant }
			if r.extra and r.extra.frequency then
				local range = r.after[5] - r.after[4]
				local sk = r.plan.stepScale and r.plan.stepScale[1] or 1
				local sd = r.plan.stepScale and r.plan.stepScale[2] or 1
				c.label, c.range, c.q, c.sk, c.sd = r.label, range, r.plan.stepQ, sk, sd
				log("%-24s hull %4d kg, wheels %3d kg: built %.2f Hz, k %.0f x%d, damper %.0f (stiffness x%.2f, damping x%.2f, Q %.2f); sink %.3f u, z range %.2f u %s",
					r.label, r.hullKg, r.wheelKg, r.plan.frequency, r.plan.stations[1].constant, r.plan.stations[1].springs,
					r.plan.stations[1].damping, sk, sd, r.plan.stepQ or -1, dz, range, range > 0.5 and "UNSTABLE" or "steady")
			elseif r.kSet then
				local eff = 300 * G / (6 * math.max(dz, 1e-6))
				c.wheelKg, c.hullKg, c.kSet, c.kEff = r.wheelKg, r.hullKg, r.kSet, eff
				local range = r.after[5] - r.after[4]
				c.omegaDt, c.mode, c.range = r.plan.omegaDt, r.plan.omegaMode, range
				log("%-24s wheel %3d kg, hull %4d kg, k set %6d (%d springs): sink %.3f u -> effective k %.0f (%.2f); omega dt %.2f (%s), damper %.0f; z range %.2f u %s",
					r.label or "", r.wheelKg, r.hullKg, r.kSet, r.plan.stations[1].springs, dz, eff, eff / r.kSet, r.plan.omegaDt or -1,
					tostring(r.plan.omegaMode), r.plan.stations[1].damping, range, range > 0.5 and "UNSTABLE" or "steady")
			elseif r.side == 0 then
				c.nominal, c.measured = 300 * G / sumk, dz
				log("%.1f Hz heave: sink %.3f u, springs say %.3f -> delivered %.2f of nominal (k %.0f)", r.f, dz, c.nominal,
					c.nominal / math.max(dz, 1e-6), c.k)
			else
				-- the block's moment about the hull (g m y) on the roll stiffness, less the tipping term g W (W ~ m H)
				local W = (2200 + 300) * 20 + 600 * R
				c.nominal, c.measured = math.deg(300 * G * r.side / (Kr - G * W)), math.abs(droll)
				log("%.1f Hz roll: %.3f deg, springs say %.3f -> delivered %.2f of nominal (k %.0f)", r.f, c.measured, c.nominal,
					c.nominal / math.max(c.measured, 1e-6), c.k)
			end
			if c.measured then c.ratio = c.nominal / math.max(c.measured, 1e-6) end
			out.cases[#out.cases + 1] = c
		end
		timer.Remove("SSStiffWake")
		file.Write("ss_selftest/stiff.json", util.TableToJSON(out, true))
		log("DONE")
	end)
end

hook.Add("InitPostEntity", "SS_StiffProbe", function() timer.Simple(2, run) end)
