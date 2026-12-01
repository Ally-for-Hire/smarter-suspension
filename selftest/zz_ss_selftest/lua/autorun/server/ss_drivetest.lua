-- Driving test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_drive.txt).
-- Powers every wheel with real torque (straight, then a hard pivot turn, then coasting) and measures how
-- much the hull rolls, how long the roll rings after the turn, and how much the wheels shake.
-- Output: data/ss_selftest/drive.json and "SS_DRIVE" log lines. Cases are listed in CASES below.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_drive.txt", "DATA")) then return end

local BASE = "models/hunter/plates/plate4x4.mdl"
local WHEEL = "models/hunter/tubes/circle2x2.mdl"
local function log(fmt, ...) print("SS_DRIVE " .. string.format(fmt, ...)) end

-- 1060 kg hull on 88 kg wheels (a typical small tank); variants differ only in tool settings.
local CASES = {
	{ name = "f2.0_z0.7", cfg = { frequency = 2.0, damping_ratio = 0.7 } },
	{ name = "f2.0_z1.2_capped", cfg = { frequency = 2.0, damping_ratio = 1.2 } },
	{ name = "f2.5_z0.9_capped", cfg = { frequency = 2.5, damping_ratio = 0.9 } },
	{ name = "f2.0_z1.2_manual", cfg = { frequency = 2.0, damping_ratio = 1.2, override_damping = 5328 } },
}
local HULL, WHEELM = 1060, 88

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

local function spawn(x, y)
	local tmp = prop(WHEEL, Vector(x, y, 5000), Angle(), 1)
	local size = tmp:OBBMaxs() - tmp:OBBMins()
	local R = math.max(size.x, size.y, size.z) / 2
	tmp:Remove()
	local origin = Vector(x, y, ground(x, y) + R + 20.5)
	local v = { base = prop(BASE, origin, Angle(), HULL), wheels = {}, R = R }
	for _, side in ipairs({ -1, 1 }) do
		for _, xo in ipairs({ 80, 0, -80 }) do
			local ang = Angle(0, 0, 0)
			ang:RotateAroundAxis(ang:Forward(), 90)
			v.wheels[#v.wheels + 1] = prop(WHEEL, origin + Vector(xo, -side * 112, -20), ang, WHEELM)
		end
	end
	return v
end

local function mean(t, i0, i1)
	local m, n = 0, 0
	for i = i0, i1 do m = m + t[i] n = n + 1 end
	return n > 0 and m / n or 0
end

local function rmsAbout(t, i0, i1, m)
	local s, n = 0, 0
	for i = i0, i1 do s = s + (t[i] - m) ^ 2 n = n + 1 end
	return n > 0 and math.sqrt(s / n) or 0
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

local function zeroCrossings(t, i0, i1, m)
	local c, prev = 0, nil
	for i = i0, i1 do
		local s = t[i] - m > 0
		if prev ~= nil and s ~= prev then c = c + 1 end
		prev = s
	end
	return c
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local live, out = {}, { cases = {} }
	for idx, c in ipairs(CASES) do
		local v = spawn(7000, 7000 - (idx - 1) * 1200)
		local cfg = table.Copy(c.cfg)
		local plan, created = SmarterSuspension.Build(nil, v.base, v.wheels, cfg)
		if not plan then log("FATAL build %s: %s", c.name, tostring(created)) return end
		v.name = c.name
		v.res = { name = c.name, ratio = plan.ratio, k = plan.stations[1].constant, c = plan.stations[1].damping }
		v.t, v.roll, v.pitch, v.rel = {}, {}, {}, {}
		for i = 1, #v.wheels do v.rel[i] = {} end
		for _, e in ipairs({ v.base, unpack(v.wheels) }) do e:GetPhysicsObject():EnableMotion(true) e:GetPhysicsObject():Wake() end
		live[#live + 1] = v
		out.cases[#out.cases + 1] = v.res
	end
	local t0 = CurTime()
	hook.Add("Think", "SS_DriveTest", function()
		local t = CurTime() - t0
		for _, v in ipairs(live) do
			local b = v.base
			local right = b:GetRight()
			-- 6-11 s accelerate straight, 11-15 s carve at speed (one side pulls harder), then coast.
			for i, w in ipairs(v.wheels) do
				local p = w:GetPhysicsObject()
				local inertia = p:GetInertia()
				local k = 1
				if t >= 11 and t < 15 then k = i <= 3 and 1.7 or 0.3 end
				if t >= 6 and t < 15 and b:GetVelocity():Dot(b:GetForward()) < 450 * (k > 1 and 1.3 or 1) then
					p:ApplyTorqueCenter(-right * (inertia.z * 14 * k))
				end
				if t >= 4 then
					local rel = b:WorldToLocal(w:GetPos())
					v.rel[i][#v.rel[i] + 1] = rel.z
					if t >= 6 then
						v.rel0 = v.rel0 or {}
						v.rel0[i] = v.rel0[i] or rel
						local d = rel - v.rel0[i]
						v.maxSide = math.max(v.maxSide or 0, math.abs(d.y))
						v.maxFore = math.max(v.maxFore or 0, math.abs(d.x))
					end
				end
			end
			if t >= 4 then
				local a = b:GetAngles()
				v.t[#v.t + 1] = t
				v.roll[#v.roll + 1] = a.r
				v.pitch[#v.pitch + 1] = a.p
			end
		end
		if t >= 26 then
			hook.Remove("Think", "SS_DriveTest")
			for _, v in ipairs(live) do
				local function idx(ts) -- first sample index at or after time ts
					for i, x in ipairs(v.t) do if x >= ts then return i end end
					return #v.t
				end
				local s0, s1 = idx(7), idx(11)
				local t0i, t1i = idx(11), idx(15)
				local r0, r1 = idx(16.5), idx(26)
				local rollStraight = mean(v.roll, s0, s1)
				local peakTurn, minTurn = -1e9, 1e9
				for i = t0i, t1i do
					peakTurn = math.max(peakTurn, v.roll[i] - rollStraight)
					minTurn = math.min(minTurn, v.roll[i] - rollStraight)
				end
				local restMean = mean(v.roll, r0, r1)
				local wj = 0
				for i = 1, #v.wheels do wj = math.max(wj, jitter(v.rel[i], idx(7), idx(15), 4)) end
				local r = v.res
				r.roll_jitter_straight = jitter(v.roll, s0, s1, 4)
				r.roll_jitter_turn = jitter(v.roll, t0i, t1i, 4)
				r.roll_lean_turn_deg = math.max(math.abs(peakTurn), math.abs(minTurn))
				r.ring_rms = rmsAbout(v.roll, r0, r1, restMean)
				r.ring_crossings = zeroCrossings(v.roll, r0, r1, restMean)
				r.wheel_jitter = wj
				r.max_wheel_side_shift, r.max_wheel_fore_shift = v.maxSide, v.maxFore
				log("%-18s k=%.0f c=%.0f | roll jitter straight=%.3f turn=%.3f | lean in turn=%.2f deg | ringing after turn rms=%.3f crossings=%d | wheel jitter=%.3f side=%.2f fore=%.2f",
					v.name, r.k, r.c, r.roll_jitter_straight, r.roll_jitter_turn, r.roll_lean_turn_deg, r.ring_rms, r.ring_crossings, wj, v.maxSide or 0, v.maxFore or 0)
			end
			file.CreateDir("ss_selftest")
			file.Write("ss_selftest/drive.json", util.TableToJSON(out, true))
			log("DONE")
		end
	end)
end

hook.Add("InitPostEntity", "SS_DriveTest", function()
	file.Delete("ss_selftest/run_drive.txt")
	timer.Simple(3, function()
		local ok, err = pcall(run)
		if not ok then log("FATAL %s", tostring(err)) end
	end)
end)
