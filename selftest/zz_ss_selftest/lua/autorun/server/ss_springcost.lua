-- Spring cost probe for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_springcost.txt).
-- A phys_spring delivers at most 50000 of stiffness, so a stiff wheel gets several springs side by side. What does
-- each extra spring cost the server? Four 12-wheel tanks are rebuilt with 1, 4, 8, 16 and 24 springs per wheel (48 to
-- 1152 springs); for each, the physics step's CPU time (physenv.GetLastSimulationTime) is averaged over 3 s once settled, and
-- the edict count is read. A baseline is taken with the tanks frozen and unbuilt.
-- Output: data/ss_selftest/springcost.json and "SS_SCOST" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_springcost.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_SCOST " .. string.format(fmt, ...)) end
local R = 21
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
local function tank(x, y)
	local o = Vector(x, y, 0) o.z = ground(x, y) + R + 14
	local t = { hull = box(o, Vector(-200, -60, -4), Vector(200, 60, 4), 30000), wheels = {} }
	for _, s in ipairs({ -1, 1 }) do
		for k = 0, 5 do
			local w = box(o + Vector(-175 + k * 70, s * 75, -14), nil, nil, 500, "models/hunter/misc/sphere1x1.mdl")
			w:PhysicsInitSphere(R, "gm_ps_metaltire") w:GetPhysicsObject():SetMass(500) w:GetPhysicsObject():EnableMotion(false)
			t.wheels[#t.wheels + 1] = w
		end
	end
	return t
end

-- the CPU time of the last physics step (what the springs cost), in ms
local function frameMs() return (physenv.GetLastSimulationTime and physenv.GetLastSimulationTime() or 0) * 1000 end
local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local tanks = {}
	for i = 0, 3 do tanks[#tanks + 1] = tank(-6000 + i * 1000, -6000) end
	local out = { states = {} }
	local function measure(name, after)
		local sum, n = 0, 0
		timer.Create("SSScost", 0.05, 60, function()
			sum, n = sum + frameMs(), n + 1
			if n == 60 then
				local springs = #ents.FindByClass("phys_spring")
				local st = { name = name, frameMs = sum / n, springs = springs, edicts = ents.GetEdictCount(), ents = ents.GetCount() }
				out.states[#out.states + 1] = st
				log("%-12s physics step %.3f ms | phys_spring %4d | edicts %d | entities %d", name, st.frameMs, springs, st.edicts, st.ents)
				if after then after() end
			end
		end)
	end
	-- a driving tank never sleeps: keep every part awake so the step's cost is the awake cost
	timer.Create("SSScostWake", 0.05, 0, function()
		for _, t in ipairs(tanks) do
			for _, e in ipairs({ t.hull, unpack(t.wheels) }) do if IsValid(e) then e:GetPhysicsObject():Wake() end end
		end
	end)
	local counts, idx = { 1, 4, 8, 16, 24 }, 0
	local function nextState()
		idx = idx + 1
		local n = counts[idx]
		if not n then
			local b = out.states[1]
			for i = 2, #out.states do
				local s = out.states[i]
				s.usPerSpring = (s.frameMs - out.states[2].frameMs) * 1000 / math.max(s.springs - out.states[2].springs, 1)
			end
			timer.Remove("SSScostWake")
			file.Write("ss_selftest/springcost.json", util.TableToJSON(out, true))
			log("DONE")
			return
		end
		for _, t in ipairs(tanks) do
			SmarterSuspension.Build(nil, t.hull, t.wheels, { advanced = 1, manual = "override_constant", override_constant = n * 49000, axles = 1 })
		end
		timer.Simple(0.5, function()
			for _, t in ipairs(tanks) do
				for _, e in ipairs({ t.hull, unpack(t.wheels) }) do local po = e:GetPhysicsObject() po:EnableMotion(true) po:Wake() end
			end
		end)
		timer.Simple(3, function() measure(n .. " a wheel", nextState) end)
	end
	timer.Simple(2, function() measure("baseline", nextState) end)
end

hook.Add("InitPostEntity", "SS_SpringCost", function() timer.Simple(2, run) end)
