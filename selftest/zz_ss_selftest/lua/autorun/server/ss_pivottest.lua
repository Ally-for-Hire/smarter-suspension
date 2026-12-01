-- Pivot-turn test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_pivot.txt).
-- A small tracked layout: 144x72 hull of 1060 kg (box physics), six 100 kg sphere wheels of radius 21 with the
-- gm_ps_metaltire material, each side's wheels spin-locked together (a common track setup).
-- A pivot turn (left wheels forward, right wheels backward, like pressing A or D alone) is applied to stiff and
-- gentle settings, a variant without the wheel-to-wheel locks, and a welded no-suspension baseline.
-- The marker file's content is a drive-torque multiplier (empty = 1). Torque 1 is too weak to scrub
-- high-friction wheels sideways; real engines need roughly 50 to 500.
-- Output: data/ss_selftest/pivot_<multiplier>.json and "SS_PIVOT" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_pivot.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_PIVOT " .. string.format(fmt, ...)) end

local HULL, WHEELM, R = 1060, 100, 21
-- wheel centre offsets from the hull centre in world axes (the hull faces +y): x = side, y = along the hull
local OFF = { Vector(-41.25, 51, -6), Vector(-41.25, -21, -6), Vector(-41.25, -93, -6),
	Vector(41.25, 51, -6), Vector(41.25, -21, -6), Vector(41.25, -93, -6) }
local LEFT = { 1, 2, 3 }  -- x < 0 side

local CASES = {
	{ name = "f3.0_z0.37", cfg = { frequency = 3.0, damping_ratio = 0.37 }, locks = true },
	{ name = "f3.0_nolocks", cfg = { frequency = 3.0, damping_ratio = 0.37 }, locks = false },
	{ name = "f2.0_z0.7", cfg = { frequency = 2.0, damping_ratio = 0.7 }, locks = true },
	{ name = "f1.5_z0.7", cfg = { frequency = 1.5, damping_ratio = 0.7 }, locks = true },
	{ name = "welded_baseline", weld = true, locks = true },
}

local function ground(x, y)
	return util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
end

local function newProp(model, pos, ang)
	local e = ents.Create("prop_physics")
	e:SetModel(model) e:SetPos(pos) e:SetAngles(ang) e:Spawn() e:Activate()
	return e
end

local function spawn(x, y)
	local gz = ground(x, y)
	local origin = Vector(x, y, gz + R + 6 + 0.5)
	local hull = newProp("models/hunter/plates/plate1x1.mdl", origin, Angle(0, 90, 0))
	hull:PhysicsInitBox(Vector(-72, -36, -1), Vector(72, 36, 1))
	hull:GetPhysicsObject():SetMass(HULL)
	hull:GetPhysicsObject():EnableMotion(false)
	local wheels = {}
	for i, o in ipairs(OFF) do
		local w = newProp("models/hunter/misc/sphere1x1.mdl", origin + o, Angle(0, 0, 0))
		w:PhysicsInitSphere(R, "gm_ps_metaltire")
		local p = w:GetPhysicsObject()
		p:SetMass(WHEELM)
		p:EnableMotion(false)
		wheels[i] = w
	end
	return { hull = hull, wheels = wheels, gz = gz }
end

local function lockSides(v)
	local function lock(a, b)
		constraint.AdvBallsocket(a, b, 0, 0, Vector(), Vector(), 0, 0,
			-0.001, -0.001, -0.001, 0.001, 0.001, 0.001, 0, 0, 0, 1, 0)
	end
	lock(v.wheels[2], v.wheels[1]) lock(v.wheels[2], v.wheels[3])
	lock(v.wheels[5], v.wheels[4]) lock(v.wheels[5], v.wheels[6])
end

local function mean(t, i0, i1)
	local m, n = 0, 0
	for i = i0, i1 do m = m + t[i] n = n + 1 end
	return n > 0 and m / n or 0
end

local function jitter(series, i0, i1, win)
	local s, n = 0, 0
	for i = i0 + win, i1 - win do
		local m = mean(series, i - win, i + win)
		s = s + (series[i] - m) ^ 2 n = n + 1
	end
	return n > 0 and math.sqrt(s / n) or 0
end

local MULT = 1

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local live, out = {}, { cases = {} }
	for idx, c in ipairs(CASES) do
		local v = spawn(7000, 7000 - (idx - 1) * 1200)
		v.name = c.name
		v.res = { name = c.name }
		if c.weld then
			for _, w in ipairs(v.wheels) do constraint.Weld(v.hull, w, 0, 0, 0, true, false) end
		else
			local plan, created = SmarterSuspension.Build(nil, v.hull, v.wheels, table.Copy(c.cfg))
			if not plan then log("FATAL build %s: %s", c.name, tostring(created)) return end
			v.res.ratio = plan.ratio
			v.res.k, v.res.c = {}, {}
			for i, st in ipairs(plan.stations) do v.res.k[i], v.res.c[i] = math.Round(st.constant), math.Round(st.damping) end
			log("%-16s k=%s c=%s", c.name, table.concat(v.res.k, "/"), table.concat(v.res.c, "/"))
		end
		if c.locks then lockSides(v) end
		v.t, v.yaw, v.roll, v.pitch, v.z = {}, {}, {}, {}, {}
		v.rel0 = {}
		for _, e in ipairs({ v.hull, unpack(v.wheels) }) do e:GetPhysicsObject():EnableMotion(true) e:GetPhysicsObject():Wake() end
		live[#live + 1] = v
		out.cases[#out.cases + 1] = v.res
	end
	local t0 = CurTime()
	hook.Add("Think", "SS_PivotTest", function()
		local t = CurTime() - t0
		for _, v in ipairs(live) do
			local b = v.hull
			local right = b:GetRight()
			-- 6-12 s pivot: left wheels forward, right wheels backward, until a wheel spins at 10 rad/s.
			if t >= 6 and t < 12 then
				for i, w in ipairs(v.wheels) do
					local p = w:GetPhysicsObject()
					local sign = (i <= 3) and 1 or -1
					local spin = p:LocalToWorldVector(p:GetAngleVelocity()):Dot(right) * math.pi / 180 -- rad/s about the axle
					if (-spin * sign) < 10 then
						p:ApplyTorqueCenter(-right * (p:GetInertia().z * 14 * MULT * sign))
					end
				end
			end
			if t >= 4 then
				local a = b:GetAngles()
				local bp = b:GetPhysicsObject()
				v.t[#v.t + 1] = t
				v.yaw[#v.yaw + 1] = bp:GetAngleVelocity().z
				v.roll[#v.roll + 1] = a.r
				v.pitch[#v.pitch + 1] = a.p
				v.z[#v.z + 1] = b:GetPos().z - v.gz
				if t >= 6 then
					for i, w in ipairs(v.wheels) do
						local rel = b:WorldToLocal(w:GetPos())
						v.rel0[i] = v.rel0[i] or rel
						local d = rel - v.rel0[i]
						v.maxSide = math.max(v.maxSide or 0, math.abs(d.y))
						v.maxFore = math.max(v.maxFore or 0, math.abs(d.x))
						v.minDrop = math.min(v.minDrop or 1e9, rel.z)
					end
				end
			end
		end
		if t >= 18 then
			hook.Remove("Think", "SS_PivotTest")
			for _, v in ipairs(live) do
				local function idx(ts)
					for i, x in ipairs(v.t) do if x >= ts then return i end end
					return #v.t
				end
				local r = v.res
				local p0, p1 = idx(6), idx(12)
				local rest0, rest1 = idx(4.5), idx(5.9)
				local rollRest, pitchRest, zRest = mean(v.roll, rest0, rest1), mean(v.pitch, rest0, rest1), mean(v.z, rest0, rest1)
				local peakYaw, rollPk, pitchPk, zMin, zMax = 0, 0, 0, 1e9, -1e9
				for i = p0, p1 do
					peakYaw = math.max(peakYaw, math.abs(v.yaw[i]))
					rollPk = math.max(rollPk, math.abs(v.roll[i] - rollRest))
					pitchPk = math.max(pitchPk, math.abs(v.pitch[i] - pitchRest))
					zMin, zMax = math.min(zMin, v.z[i]), math.max(zMax, v.z[i])
				end
				-- how fast the yaw rate builds: seconds from torque start to 90% of its peak
				local t90
				for i = p0, p1 do
					if math.abs(v.yaw[i]) >= 0.9 * peakYaw then t90 = v.t[i] - 6 break end
				end
				r.peak_yaw_dps = peakYaw
				r.mean_yaw_dps_last2s = math.abs(mean(v.yaw, idx(10), p1))
				r.t90_s = t90
				r.roll_peak_deg, r.pitch_peak_deg = rollPk, pitchPk
				r.hull_height_rest = zRest
				r.hull_height_range = { zMin - zRest, zMax - zRest }
				r.yaw_jitter_dps = jitter(v.yaw, p0, p1, 4)
				r.wheel_side, r.wheel_fore, r.wheel_min_rel_z = v.maxSide, v.maxFore, v.minDrop
				log("%-16s yaw peak=%.0f dps (90%% in %.2fs, last2s mean=%.0f) | roll pk=%.2f pitch pk=%.2f | hull dz=[%.1f,%.1f] | yaw jitter=%.1f | wheel side=%.1f fore=%.1f",
					v.name, peakYaw, t90 or -1, r.mean_yaw_dps_last2s, rollPk, pitchPk, zMin - zRest, zMax - zRest, r.yaw_jitter_dps, v.maxSide or 0, v.maxFore or 0)
			end
			out.torque_multiplier = MULT
			file.CreateDir("ss_selftest")
			file.Write(("ss_selftest/pivot_%g.json"):format(MULT), util.TableToJSON(out, true))
			log("DONE torque x%g", MULT)
		end
	end)
end

hook.Add("InitPostEntity", "SS_PivotTest", function()
	MULT = tonumber(string.Trim(file.Read("ss_selftest/run_pivot.txt", "DATA") or "")) or 1
	file.Delete("ss_selftest/run_pivot.txt")
	timer.Simple(3, function()
		local ok, err = pcall(run)
		if not ok then log("FATAL %s", tostring(err)) end
	end)
end)
