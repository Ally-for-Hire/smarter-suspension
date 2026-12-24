-- Bearing smoothness test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_axis.txt).
-- Drives a generated-style rig (sphere wheels whose local y is the axle) the way ACF-3 does: torque along each wheel's
-- own local axis. Phase 1 drives straight over frozen ridges at a target speed; phase 2 pivots in place (one side
-- forward, the other back). Lanes differ only in what holds the wheel's angle:
--   bearing   the tool's AdvBallsocket (x free -180..180, y and z locked to +-0.001), with the tool's arms and spring
--   axis      a rigid Axis hinge and nothing else (no suspension): the "real axle" reference
-- Found by an earlier version of this test: on flat ground the two are equally smooth (spin ripple 0.001 each), and a
-- y/z lock of exactly 0 makes the engine delete the props.
-- Output: data/ss_selftest/axis.json and "SS_AXIS" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_axis.txt", "DATA")) then return end

local BASE = "models/hunter/plates/plate3x6.mdl"
local WHEEL = "models/hunter/plates/plate1x1.mdl"
local RIDGE = "models/hunter/blocks/cube025x6x025.mdl"
local HULL, WHEELM, R = 1060, 100, 21
local STRAIGHT0, STRAIGHT1, PIVOT1 = 4, 10, 14 -- seconds after release: measure straight, then pivot
local function log(fmt, ...) print("SS_AXIS " .. string.format(fmt, ...)) end

local CASES = {
	{ name = "bearing_300", kind = "bearing", speed = 300, gap = 100 },
	{ name = "axis_300", kind = "axis", speed = 300, gap = 100 },
	-- the real tool build at the generator's spacing (a tenth of a diameter between neighbours), with its wheel-to-wheel
	-- no-collides, and with them stripped (what the 1-unit touching rule left: no pair no-collided at this gap)
	{ name = "tool_gen", kind = "tool", speed = 300, gap = 2.2 * R },
	{ name = "tool_gen_old", kind = "tool_old", speed = 300, gap = 2.2 * R },
	-- hand-placed wheels turned a few degrees: ACF-3 drives along the wheel's own axis, the bearing spins it on the hull's
	{ name = "tool_yaw0", kind = "tool", speed = 300, gap = 100 },
	{ name = "tool_yaw4", kind = "tool", speed = 300, gap = 100, yaw = 4 },
	{ name = "tool_yaw10", kind = "tool", speed = 300, gap = 100, yaw = 10 },
}

local function ground(x, y)
	return util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
end

local function prop(model, pos, ang, mass)
	local e = ents.Create("prop_physics")
	e:SetModel(model) e:SetPos(pos) e:SetAngles(ang) e:Spawn() e:Activate()
	local p = e:GetPhysicsObject()
	p:EnableMotion(false)
	if mass then p:SetMass(mass) duplicator.StoreEntityModifier(e, "mass", { Mass = mass }) end
	return e
end

local function spawn(x, y, gap, yaw)
	local origin = Vector(x, y, ground(x, y) + R + 24)
	local v = { base = prop(BASE, origin, Angle(), HULL), wheels = {}, side = {} }
	for _, side in ipairs({ -1, 1 }) do
		for _, xo in ipairs({ gap, 0, -gap }) do
			local w = prop(WHEEL, origin + Vector(xo, side * 100, -24), Angle(0, yaw or 0, 0), 1)
			SmarterSuspension.MakeSpherical(w, R, WHEELM)
			w:GetPhysicsObject():EnableMotion(false)
			v.wheels[#v.wheels + 1] = w
			v.side[#v.wheels] = side -- +1 = world +y = the hull's left
		end
	end
	-- ridges across the lane, 6 units high (a quarter-block lying flat), every 450 units ahead of the start
	for rx = x + 450, x + 6000, 450 do
		prop(RIDGE, Vector(rx, y, ground(rx, y) - 3), Angle()) -- long axis (local y) across the lane
	end
	return v
end

-- The tool's bearing, posed the same way (base right on world x while it is made).
local function bearing(base, wheel)
	local rot = Angle(0, 90, 0) -- base at yaw 90: its right lies on world +x
	local bp, ba, wp, wa = base:GetPos(), base:GetAngles(), wheel:GetPos(), wheel:GetAngles()
	local lp, la = WorldToLocal(wp, wa, bp, ba)
	local tp, ta = LocalToWorld(lp, la, bp, rot)
	base:SetAngles(rot) wheel:SetPos(tp) wheel:SetAngles(ta)
	local c = constraint.AdvBallsocket(wheel, base, 0, 0, Vector(0, 0, 0), lp, 0, 0,
		-180, -0.001, -0.001, 180, 0.001, 0.001, 0, 0, 0, 1, 1)
	base:SetAngles(ba) wheel:SetPos(wp) wheel:SetAngles(wa)
	return c
end

local function mean(t, i0, i1)
	local m, n = 0, 0
	for i = i0, i1 do m = m + t[i] n = n + 1 end
	return n > 0 and m / n or 0
end

-- High-frequency content: deviation from a centred moving average.
local function jitter(series, i0, i1, win)
	local s, n = 0, 0
	for i = i0 + win, i1 - win do
		local m = mean(series, i - win, i + win)
		s = s + (series[i] - m) ^ 2 n = n + 1
	end
	return n > 0 and math.sqrt(s / n) or 0
end

local live, t0 = {}, nil

local function finish()
	local out = { cases = {} }
	for _, v in ipairs(live) do
		local function idx(ts)
			for i, x in ipairs(v.t) do if x >= ts then return i end end
			return #v.t
		end
		local s0, s1, p0, p1 = idx(STRAIGHT0 + 1), idx(STRAIGHT1), idx(STRAIGHT1 + 1), #v.t
		local r = { name = v.name, kind = v.kind, target = v.target }
		r.speed_mean = mean(v.speed, s0, s1)
		r.speed_jitter = jitter(v.speed, s0, s1, 4)
		r.ridge_pitch_jitter = jitter(v.pitch, s0, s1, 4)
		r.ridge_roll_jitter = jitter(v.roll, s0, s1, 4)
		r.ridge_z_jitter = jitter(v.z, s0, s1, 4)
		r.pivot_yaw_rate = mean(v.yaw, p0, p1)
		r.pivot_yaw_jitter = jitter(v.yaw, p0, p1, 4)
		r.pivot_roll_jitter = jitter(v.roll, p0, p1, 4)
		r.pivot_pitch_jitter = jitter(v.pitch, p0, p1, 4)
		r.pivot_wheel_side_shift = v.maxSide or 0
		r.wheel_hits, r.wheel_pairs_nocollided = v.hits, v.pairsNC
		out.cases[#out.cases + 1] = r
		log("%-12s ridges: speed %.0f/%d jit %.2f pitch %.3f roll %.3f z %.3f | pivot: yaw %.0f dps jit %.2f roll %.3f pitch %.3f wheel side shift %.2f | wheel-wheel hits %d (pairs no-collided by the build %s)",
			r.name, r.speed_mean, r.target, r.speed_jitter, r.ridge_pitch_jitter, r.ridge_roll_jitter, r.ridge_z_jitter,
			r.pivot_yaw_rate, r.pivot_yaw_jitter, r.pivot_roll_jitter, r.pivot_pitch_jitter, r.pivot_wheel_side_shift,
			r.wheel_hits, tostring(r.wheel_pairs_nocollided))
	end
	file.CreateDir("ss_selftest")
	file.Write("ss_selftest/axis.json", util.TableToJSON(out, true))
	log("DONE")
end

local function think()
	local t = CurTime() - t0
	for i = #live, 1, -1 do
		local v = live[i]
		local whole = IsValid(v.base)
		for _, w in ipairs(v.wheels) do whole = whole and IsValid(w) end
		if not whole then log("LOST %s (a prop was removed)", v.name) table.remove(live, i) end
	end
	for _, v in ipairs(live) do
		local b = v.base
		local fwd = b:GetForward()
		local speed = b:GetVelocity():Dot(fwd)
		local yawRate = b:GetPhysicsObject():GetAngleVelocity().z
		local pivot = t >= STRAIGHT1
		for wi, w in ipairs(v.wheels) do
			local p = w:GetPhysicsObject()
			-- ACF-3 drives along a wheel-local axis. Local y is world +y (the hull's left); spin about +y rolls toward +x.
			local axle = p:LocalToWorldVector(Vector(0, 1, 0))
			local dir = pivot and v.side[wi] or 1 -- pivot: right side (-1) back, left side forward: turns right
			local want = pivot and math.abs(yawRate) < 60 or (not pivot and t >= 2 and speed < v.target)
			if want then p:ApplyTorqueCenter(axle * (p:GetInertia().y * (pivot and 120 or 30) * dir)) end
			if pivot and t >= STRAIGHT1 + 1 then
				local rel = b:WorldToLocal(w:GetPos())
				v.rel0 = v.rel0 or {}
				v.rel0[wi] = v.rel0[wi] or rel
				v.maxSide = math.max(v.maxSide or 0, math.abs(rel.y - v.rel0[wi].y))
			end
		end
		if t >= STRAIGHT0 then
			local a = b:GetAngles()
			v.t[#v.t + 1] = t
			v.speed[#v.speed + 1] = speed
			v.yaw[#v.yaw + 1] = yawRate
			v.pitch[#v.pitch + 1] = a.p
			v.roll[#v.roll + 1] = a.r
			v.z[#v.z + 1] = b:GetPos().z
		end
	end
	if t >= PIVOT1 then
		hook.Remove("Think", "SS_AxisTest")
		finish()
	end
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	-- every lane side by side, facing +x, so no lane drives into another
	for i, c in ipairs(CASES) do
		local v = spawn(-7200, 7000 - (i - 1) * 700, c.gap, c.yaw)
		v.name, v.kind, v.target = c.name, c.kind, c.speed
		v.t, v.speed, v.yaw, v.pitch, v.roll, v.z = {}, {}, {}, {}, {}, {}
		v.hits = 0
		local set = {}
		for _, w in ipairs(v.wheels) do set[w] = true end
		for _, w in ipairs(v.wheels) do
			w:AddCallback("PhysicsCollide", function(_, data) if set[data.HitEntity] and t0 then v.hits = v.hits + 1 end end)
		end
		if c.kind == "tool" or c.kind == "tool_old" then
			local plan, err = SmarterSuspension.Build(nil, v.base, v.wheels, { frequency = 3, damping_ratio = 0.45 })
			if not plan then log("FATAL build %s: %s", c.name, tostring(err)) return end
			v.pairsNC = #(plan.touching or {})
		elseif c.kind == "bearing" then
			-- car mode: arms and springs, no bearing; the bearing is added in a later tick
			local plan, err = SmarterSuspension.Build(nil, v.base, v.wheels, { axles = 0, frequency = 3, damping_ratio = 0.45 })
			if not plan then log("FATAL build %s: %s", c.name, tostring(err)) return end
		end
		live[#live + 1] = v
	end
	-- constraints made in the same tick as others on these props can come out seized (ss_wheeltest.lua): wait
	timer.Simple(0.3, function()
		for _, v in ipairs(live) do
			for _, w in ipairs(v.wheels) do
				if v.kind == "bearing" then bearing(v.base, w)
				elseif v.kind == "tool_old" then
					for _, con in ipairs(constraint.FindConstraints(w, "NoCollide")) do
						local other = con.Ent1 == w and con.Ent2 or con.Ent1
						if other ~= v.base and IsValid(con.Constraint) then con.Constraint:Remove() end
					end
				elseif v.kind == "axis" then
					local c = w:GetPos()
					constraint.Axis(w, v.base, 0, 0, Vector(0, 0, 0), v.base:WorldToLocal(c + v.base:GetRight() * 10), 0, 0, 0, 1)
				end
			end
		end
		timer.Simple(0.3, function()
			for _, v in ipairs(live) do
				for _, e in ipairs({ v.base, unpack(v.wheels) }) do
					local p = e:GetPhysicsObject()
					p:EnableMotion(true) p:Wake()
				end
			end
			t0 = CurTime()
			hook.Add("Think", "SS_AxisTest", think)
		end)
	end)
end

hook.Add("InitPostEntity", "SS_AxisTest", function()
	file.Delete("ss_selftest/run_axis.txt")
	timer.Simple(3, function()
		local ok, err = pcall(run)
		if not ok then log("FATAL %s", tostring(err)) end
	end)
end)
