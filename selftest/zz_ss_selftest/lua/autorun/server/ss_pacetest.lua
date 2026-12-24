-- Build pacing test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_pace.txt).
-- SS.Build spends a fixed budget of EXPECTED cost per tick (SS.PaceBudget, SS.PaceCost) and carries big builds over
-- to later ticks. This measures what that costs for real and checks the paced result:
--   * real microseconds per constraint type (bearing and spring include posing both props), next to the estimates;
--   * a 6-wheel tank builds inside the click; a 24-wheel linked tank spreads over ticks; each slice's real time;
--   * two 24-wheel builds started in the same tick share the budget;
--   * a rebuild started mid-build leaves exactly one suspension; the paced 24-wheel tank settles level at its height.
-- Output: data/ss_selftest/pace.json and "SS_PACE" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_pace.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_PACE " .. string.format(fmt, ...)) end
local R = 21

local function ground(x, y)
	return util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
end
local function newProp(model, pos, ang)
	local e = ents.Create("prop_physics")
	e:SetModel(model) e:SetPos(pos) e:SetAngles(ang) e:Spawn() e:Activate()
	return e
end
-- n wheels in two rows, 50 apart along the hull (spheres of radius 21 do not touch), hull 30 kg per wheel... per side
local function spawn(x, y, n, hullMass)
	local per = n / 2
	local len = (per - 1) * 50
	local origin = Vector(x, y, ground(x, y) + R + 6 + 0.5)
	local hull = newProp("models/hunter/plates/plate1x1.mdl", origin, Angle(0, 0, 0))
	hull:PhysicsInitBox(Vector(-len / 2 - 30, -40, -1), Vector(len / 2 + 30, 40, 1))
	hull:GetPhysicsObject():SetMass(hullMass)
	hull:GetPhysicsObject():EnableMotion(false)
	local wheels = {}
	for i = 1, n do
		local side = i <= per and -1 or 1
		local k = (i - 1) % per
		local w = newProp("models/hunter/misc/sphere1x1.mdl", origin + Vector(len / 2 - k * 50, side * 66, -6), Angle(0, 0, 0))
		w:PhysicsInitSphere(R, "gm_ps_metaltire")
		w:GetPhysicsObject():SetMass(100)
		w:GetPhysicsObject():EnableMotion(false)
		wheels[i] = w
	end
	return { hull = hull, wheels = wheels }
end
local function liveCount(v)
	local n, seen = 0, {}
	for _, w in ipairs(v.wheels) do
		for _, c in pairs(w.Constraints or {}) do
			if IsValid(c) and not seen[c] and c.Type ~= "NoCollide" then n = n + 1 end
			seen[c] = true
		end
	end
	return n
end
local function unfreeze(v)
	for _, e in ipairs({ v.hull, unpack(v.wheels) }) do
		local po = e:GetPhysicsObject()
		po:EnableMotion(true) po:Wake()
	end
end
local function fmtList(t) local o = {} for i, x in ipairs(t) do o[i] = string.format("%.2f", x) end return table.concat(o, " ") end

-- real time of each constraint call, by kind
local timing, real = {}, {}
for _, k in ipairs({ "AdvBallsocket", "Rope", "Elastic", "NoCollide" }) do
	real[k] = constraint[k]
	constraint[k] = function(...)
		local t0 = SysTime()
		local c = real[k](...)
		local us = (SysTime() - t0) * 1e6
		local slot = timing[k] or { n = 0, sum = 0, max = 0 }
		slot.n, slot.sum, slot.max = slot.n + 1, slot.sum + us, math.max(slot.max, us)
		timing[k] = slot
		return c
	end
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local out = { cases = {}, pass = true, budget = SmarterSuspension.PaceBudget, cost = SmarterSuspension.PaceCost }
	local function check(cond, fmt, ...)
		local msg = string.format(fmt, ...)
		log("%s %s", cond and "PASS" or "FAIL", msg)
		out.cases[#out.cases + 1] = { pass = cond and true or false, msg = msg }
		if not cond then out.pass = false end
	end
	log("budget %d expected us per tick; tick interval %.1f ms", SmarterSuspension.PaceBudget, engine.TickInterval() * 1000)

	local six = spawn(-9000, -9000, 6, 1060)
	local big = spawn(-6000, -9000, 24, 3000)
	local twinA = spawn(-3000, -9000, 24, 3000)
	local twinB = spawn(0, -9000, 24, 3000)
	local re = spawn(3000, -9000, 24, 3000)
	local plans = {}

	timer.Simple(1, function()
		local t0 = SysTime()
		local p6, m6 = SmarterSuspension.Build(nil, six.hull, six.wheels, { axles = 1 })
		local ms6 = (SysTime() - t0) * 1000
		-- a wheel gets a bearing, two arm ropes and as many springs as the plan gives it (heavy wheels get several)
		local want = 0
		for _, st in ipairs(p6 and p6.stations or {}) do want = want + 3 + (st.springs or 1) end
		want = want + 4 -- a no-collide between neighbours: 2 pairs on each side of 3 wheels
		check(p6 and not p6.deferred and want >= 28 and #m6 == want,
			"6 wheels built inside the click: %d constraints of %d planned in %.2f ms", #m6, want, ms6)
		out.six_ms = ms6
	end)
	timer.Simple(1.5, function()
		big.builtPos, big.builtAng = big.hull:GetPos(), big.hull:GetAngles()
		plans.big = SmarterSuspension.Build(nil, big.hull, big.wheels, { axles = 2 }, function(p)
			check(true, "24 linked: done over %d ticks, slices ms: %s", p.ticks, fmtList(p.sliceMs))
		end)
	end)
	timer.Simple(2, function()
		plans.a = SmarterSuspension.Build(nil, twinA.hull, twinA.wheels, { axles = 1 })
		plans.b = SmarterSuspension.Build(nil, twinB.hull, twinB.wheels, { axles = 1 })
	end)
	timer.Simple(2.5, function()
		-- 24 linked wheels never fit in one tick: interrupt right after the click's first slice
		local first = SmarterSuspension.Build(nil, re.hull, re.wheels, { axles = 2 }, function() re.firstDone = true end)
		re.mid, re.firstDeferred = liveCount(re), first.deferred
		plans.re = SmarterSuspension.Build(nil, re.hull, re.wheels, { axles = 1 })
	end)
	timer.Simple(4, function()
		local p = plans.big
		-- 22 links to the hubs, and no-collides for the 22 neighbour pairs less the 2 that a hub link already covers
		check(p and p.ticks > 1 and p.created == 24 * 4 + 22 + 20 and liveCount(big) == 24 * 4 + 22,
			"24 linked: %d constraints over %d ticks", p and p.created or -1, p and p.ticks or -1)
		local worst = 0
		for _, ms in ipairs(p.sliceMs) do worst = math.max(worst, ms) end
		out.big = { ticks = p.ticks, slices = p.sliceMs, worst = worst }
		check(worst < engine.TickInterval() * 1000 * 0.5, "24 linked: worst slice %.2f ms (under half a tick)", worst)
		local a, b = plans.a, plans.b
		check(a and b and b.deferred and a.created == 96 + 22 and b.created == 96 + 22,
			"two 24-wheel builds in one tick: second waits (%s), both finish (%d, %d), ticks %d and %d",
			tostring(b and b.deferred), a.created, b.created, a.ticks, b.ticks)
		out.twins = { a = a.sliceMs, b = b.sliceMs }
		check(re.firstDeferred and re.mid > 0 and not re.firstDone and liveCount(re) == 96,
			"rebuild mid-build: %d made when interrupted, first never finished, exactly %d after", re.mid or -1, liveCount(re))
		unfreeze(big)
	end)
	timer.Simple(9, function()
		local dz = big.hull:GetPos().z - big.builtPos.z
		local ang = big.hull:GetAngles()
		local tilt = math.max(math.abs(math.NormalizeAngle(ang.p)), math.abs(math.NormalizeAngle(ang.r)))
		check(math.abs(dz) < 3 and tilt < 1, "paced 24-wheel tank settles at its height: dz %.2f, tilt %.2f deg", dz, tilt)
		out.settle = { dz = dz, tilt = tilt }
		out.timing = {}
		for k, s in pairs(timing) do
			out.timing[k] = { n = s.n, mean_us = s.sum / s.n, max_us = s.max }
			log("timing %-13s n %4d mean %7.1f us max %7.1f us", k, s.n, s.sum / s.n, s.max)
		end
		file.Write("ss_selftest/pace.json", util.TableToJSON(out, true))
		log("DONE pass=%s", tostring(out.pass))
	end)
end

hook.Add("InitPostEntity", "SS_PaceTest", function() timer.Simple(2, run) end)
