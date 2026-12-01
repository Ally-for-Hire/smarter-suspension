-- Steer-release test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_steer.txt).
-- Question: does front/rear stiffness bias (or firmness, damping) change how far a tank keeps turning after the
-- driver lets go of the steering key? Same tracked layout as ss_pivottest.lua: 144x72 hull of 1060 kg, six 100 kg
-- sphere wheels of radius 21 (gm_ps_metaltire), each side's wheels spin-locked together.
-- Two scenarios per setting, each wheel driven by a speed governor (like an engine holding revs):
--   "drive": 4 s straight at ~300 u/s, 1.5 s turning right (left side faster, like holding D), then straight again.
--   "pivot": 3 s pivot in place (sides opposite), then the governor holds every wheel at zero spin (brakes on).
-- After the release: degrees the hull keeps turning (until yaw rate < 2 deg/s), time to settle, and any swing back.
-- Output: data/ss_selftest/steer.json and "SS_STEER" log lines. The marker's content is the governor's torque
-- multiplier (empty = 200).
if not (game.IsDedicated() and file.Exists("ss_selftest/run_steer.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_STEER " .. string.format(fmt, ...)) end

local HULL, WHEELM, R = 1060, 100, 21
local OFF = { Vector(-41.25, 51, -6), Vector(-41.25, -21, -6), Vector(-41.25, -93, -6),
	Vector(41.25, 51, -6), Vector(41.25, -21, -6), Vector(41.25, -93, -6) }

local SETTINGS = {
	{ name = "3Hz_bias-0.5", cfg = { frequency = 3, damping_ratio = 0.45, bias = -0.5 } },
	{ name = "3Hz_bias-0.25", cfg = { frequency = 3, damping_ratio = 0.45, bias = -0.25 } },
	{ name = "3Hz_bias0", cfg = { frequency = 3, damping_ratio = 0.45, bias = 0 } },
	{ name = "3Hz_bias+0.25", cfg = { frequency = 3, damping_ratio = 0.45, bias = 0.25 } },
	{ name = "3Hz_bias+0.5", cfg = { frequency = 3, damping_ratio = 0.45, bias = 0.5 } },
	{ name = "1.5Hz_z0.7", cfg = { frequency = 1.5, damping_ratio = 0.7, bias = 0 } },
	{ name = "5Hz_z0.45", cfg = { frequency = 5, damping_ratio = 0.45, bias = 0 } },
	{ name = "welded", weld = true },
}
local SCEN = { "drive", "pivot" }

-- Set 2 (marker "2"): is it bias itself or where the weight sits? Three wheel layouts relative to the hull (and so to
-- its centre of mass): the original (weight 21 ahead of the wheels' middle), centred, and weight 21 behind; equal
-- spring constants; stronger rear bias; repeats; and reversing.
local L_FWD = OFF
local L_MID = { Vector(-41.25, 72, -6), Vector(-41.25, 0, -6), Vector(-41.25, -72, -6),
	Vector(41.25, 72, -6), Vector(41.25, 0, -6), Vector(41.25, -72, -6) }
local L_REAR = { Vector(-41.25, 93, -6), Vector(-41.25, 21, -6), Vector(-41.25, -51, -6),
	Vector(41.25, 93, -6), Vector(41.25, 21, -6), Vector(41.25, -51, -6) }
local function c3(bias, mode) return { frequency = 3, damping_ratio = 0.45, bias = bias, mode = mode or 1 } end
local SET2 = {
	{ name = "fwd_bias-1.0", off = L_FWD, cfg = c3(-1.0) }, { name = "fwd_bias-0.75", off = L_FWD, cfg = c3(-0.75) },
	{ name = "fwd_bias-0.5_rep", off = L_FWD, cfg = c3(-0.5) }, { name = "fwd_bias0_rep", off = L_FWD, cfg = c3(0) },
	{ name = "fwd_equalk", off = L_FWD, cfg = c3(0, 2) },
	{ name = "mid_bias-0.5", off = L_MID, cfg = c3(-0.5) }, { name = "mid_bias-0.25", off = L_MID, cfg = c3(-0.25) },
	{ name = "mid_bias0", off = L_MID, cfg = c3(0) }, { name = "mid_bias+0.25", off = L_MID, cfg = c3(0.25) },
	{ name = "mid_bias+0.5", off = L_MID, cfg = c3(0.5) },
	{ name = "rear_bias-0.5", off = L_REAR, cfg = c3(-0.5) }, { name = "rear_bias0", off = L_REAR, cfg = c3(0) },
	{ name = "rear_bias+0.5", off = L_REAR, cfg = c3(0.5) },
	{ name = "mid_bias-0.5_rev", off = L_MID, cfg = c3(-0.5), scen = "reverse" },
	{ name = "mid_bias0_rev", off = L_MID, cfg = c3(0), scen = "reverse" },
	{ name = "mid_bias+0.5_rev", off = L_MID, cfg = c3(0.5), scen = "reverse" },
}
-- Set 3 (marker "3"): the real simple-mode build (auto frequency and bias) against plain 3 Hz bias 0 and the
-- a hand-tuned advanced setting (4 Hz, 0.45, bias +0.5).
local SIMPLE50 = { advanced = 0, firmness = 50 }
local USER = { frequency = 4, damping_ratio = 0.45, bias = 0.5 }
local SET3 = {
	{ name = "fwd_simple50", off = L_FWD, cfg = SIMPLE50 }, { name = "fwd_3Hz_b0", off = L_FWD, cfg = c3(0) },
	{ name = "fwd_user4Hz_b+0.5", off = L_FWD, cfg = USER },
	{ name = "mid_simple50", off = L_MID, cfg = SIMPLE50 }, { name = "mid_3Hz_b0", off = L_MID, cfg = c3(0) },
	{ name = "mid_user4Hz_b+0.5", off = L_MID, cfg = USER },
	{ name = "rear_simple50", off = L_REAR, cfg = SIMPLE50 }, { name = "rear_3Hz_b0", off = L_REAR, cfg = c3(0) },
}
local SET = 1
local SPIN = 300 / R -- rad/s for ~300 u/s
local STEER = 0.6 * SPIN -- extra/less spin on each side while turning

local function ground(x, y)
	return util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
end

local function newProp(model, pos, ang)
	local e = ents.Create("prop_physics")
	e:SetModel(model) e:SetPos(pos) e:SetAngles(ang) e:Spawn() e:Activate()
	return e
end

local function spawn(x, y, off)
	off = off or OFF
	local gz = ground(x, y)
	local origin = Vector(x, y, gz + R + 6 + 0.5)
	local hull = newProp("models/hunter/plates/plate1x1.mdl", origin, Angle(0, 90, 0))
	hull:PhysicsInitBox(Vector(-72, -36, -1), Vector(72, 36, 1))
	hull:GetPhysicsObject():SetMass(HULL)
	hull:GetPhysicsObject():EnableMotion(false)
	local wheels = {}
	for i, o in ipairs(off) do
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

local MULT = 200

-- target spin (rad/s, forward positive) for the left and right wheels at time t
local function targets(scen, t)
	if scen == "drive" or scen == "reverse" then
		local s = scen == "drive" and 1 or -1
		if t < 4 then return 0, 0 end
		if t >= 8 and t < 9.5 then return s * SPIN + STEER, s * SPIN - STEER end -- holding D
		return s * SPIN, s * SPIN
	end
	if t >= 6 and t < 9 then return SPIN, -SPIN end -- pivot right
	return 0, 0
end
local RELEASE = { drive = 9.5, reverse = 9.5, pivot = 9 }

local function caseList()
	if SET == 2 or SET == 3 then
		local out = {}
		for _, c in ipairs(SET == 2 and SET2 or SET3) do out[#out + 1] = { scen = c.scen or "drive", c = c } end
		return out
	end
	local out = {}
	for _, scen in ipairs(SCEN) do
		for _, c in ipairs(SETTINGS) do out[#out + 1] = { scen = scen, c = c } end
	end
	return out
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local live, out = {}, { cases = {}, multiplier = MULT }
	local lane = 0
	for _, item in ipairs(caseList()) do
		local scen, c = item.scen, item.c
		do
			lane = lane + 1
			local x = -9100 + ((lane - 1) % 8) * 2600
			local y = (lane <= 8) and -9000 or (scen == "pivot" and 6000 or 0)
			local v = spawn(x, y, c.off)
			v.scen, v.name = scen, c.name
			v.res = { name = c.name, scenario = scen }
			if c.weld then
				for _, w in ipairs(v.wheels) do constraint.Weld(v.hull, w, 0, 0, 0, true, false) end
			else
				local plan, err = SmarterSuspension.Build(nil, v.hull, v.wheels, table.Copy(c.cfg))
				if not plan then log("FATAL build %s: %s", c.name, tostring(err)) return end
				local k = {}
				for i, st in ipairs(plan.stations) do k[i] = math.Round(st.constant) end
				v.res.k = k
				v.res.plan_hz, v.res.plan_bias = plan.frequency, plan.bias
				log("%-18s built at %.2f Hz, bias %g", c.name, plan.frequency or -1, plan.bias or 0)
			end
			lockSides(v)
			v.t, v.yaw, v.head, v.roll, v.pitch, v.slip = {}, {}, {}, {}, {}, {}
			for _, e in ipairs({ v.hull, unpack(v.wheels) }) do e:GetPhysicsObject():EnableMotion(true) e:GetPhysicsObject():Wake() end
			live[#live + 1] = v
			out.cases[#out.cases + 1] = v.res
		end
	end
	local t0 = CurTime()
	hook.Add("Think", "SS_SteerTest", function()
		local t = CurTime() - t0
		for _, v in ipairs(live) do
			local b = v.hull
			local right = b:GetRight()
			local tl, tr = targets(v.scen, t)
			if t >= 4 then
				for i, w in ipairs(v.wheels) do
					local p = w:GetPhysicsObject()
					local spin = -p:LocalToWorldVector(p:GetAngleVelocity()):Dot(right) * math.pi / 180 -- forward roll, rad/s
					local want = (i <= 3) and tl or tr
					local acc = math.Clamp(40 * (want - spin), -14 * MULT, 14 * MULT)
					p:ApplyTorqueCenter(-right * (p:GetInertia().z * acc))
				end
				local a = b:GetAngles()
				local vel = b:GetPhysicsObject():GetVelocity()
				local fwd = b:GetForward()
				v.t[#v.t + 1] = t
				v.yaw[#v.yaw + 1] = b:GetPhysicsObject():GetAngleVelocity().z
				v.head[#v.head + 1] = a.y
				v.roll[#v.roll + 1] = a.r
				v.pitch[#v.pitch + 1] = a.p
				local sp = vel:Length2D()
				v.slip[#v.slip + 1] = sp > 50 and math.deg(math.asin(math.Clamp((vel.x * fwd.y - vel.y * fwd.x) / sp, -1, 1))) or 0
			end
		end
		if t >= 15 then
			hook.Remove("Think", "SS_SteerTest")
			for _, v in ipairs(live) do
				local r = v.res
				local tr = RELEASE[v.scen]
				local i0
				for i, x in ipairs(v.t) do if x >= tr then i0 = i break end end
				local yaw0 = v.yaw[i0]
				local sgn = yaw0 >= 0 and 1 or -1
				-- heading turned after release until the yaw rate first drops under 2 deg/s
				local turned, settle, back = 0, nil, 0
				for i = i0 + 1, #v.t do
					local d = math.AngleDifference(v.head[i], v.head[i - 1])
					if not settle then
						turned = turned + d * sgn
						if math.abs(v.yaw[i]) < 2 then settle = v.t[i] - tr end
					else
						back = math.max(back, -v.yaw[i] * sgn)
					end
				end
				local rollPk, slipPk = 0, 0
				for i = 1, #v.t do
					if v.t[i] >= tr - 1.5 and v.t[i] < tr + 3 then
						rollPk = math.max(rollPk, math.abs(v.roll[i] - v.roll[1]))
						slipPk = math.max(slipPk, math.abs(v.slip[i]))
					end
				end
				r.yaw_at_release_dps = math.abs(yaw0)
				r.turned_after_release_deg = turned
				r.settle_s = settle or -1
				r.swing_back_dps = back
				r.roll_peak_deg, r.slip_peak_deg = rollPk, slipPk
				log("%-6s %-14s yaw@release=%5.1f dps  kept turning %5.1f deg in %.2fs  swing back %4.1f dps  roll pk %.2f  slip pk %.1f",
					v.scen, v.name, math.abs(yaw0), turned, settle or -1, back, rollPk, slipPk)
			end
			file.CreateDir("ss_selftest")
			file.Write(("ss_selftest/steer%s.json"):format(SET == 1 and "" or SET), util.TableToJSON(out, true))
			log("DONE set %d x%g", SET, MULT)
		end
	end)
end

hook.Add("InitPostEntity", "SS_SteerTest", function()
	-- marker content: "" or "1" = set 1, "2" = set 2 (torque multiplier stays 200)
	local want = tonumber(string.Trim(file.Read("ss_selftest/run_steer.txt", "DATA") or ""))
	SET = (want == 2 or want == 3) and want or 1
	file.Delete("ss_selftest/run_steer.txt")
	timer.Simple(3, function()
		local ok, err = pcall(run)
		if not ok then log("FATAL %s", tostring(err)) end
	end)
end)
