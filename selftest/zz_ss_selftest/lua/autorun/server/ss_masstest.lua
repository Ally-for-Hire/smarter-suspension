-- Wheel mass ratio test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_mass.txt).
-- Uses the tool's own SS.Build on the 1060 kg hull with 100 kg sphere wheels of ss_wheeltest.lua.
--   * ratio 0 leaves the wheel masses alone; ratios 0.5 / 2 / 8 set every wheel to (hull / 6) / ratio, and the hull
--     still settles level at its built height (rest window 4-6 s).
--   * a build by a bot player gets an undo entry; undoing it puts the old masses back.
--   * dupes keep the new mass: the stock duplicator (copy one wheel, create it, apply modifiers) and AdvDupe2 if
--     mounted. Logs which file registered the "mass" entity modifier.
-- Two traps: the stock-duplicator check must copy EntityMods onto the created entity before ApplyEntityModifiers
-- (duplicator.Paste does), and the AdvDupe2 paste adds its own undo entry, so the "Smarter Suspension" entry is
-- picked by name.
-- Output: data/ss_selftest/mass.json and "SS_MASS" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_mass.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_MASS " .. string.format(fmt, ...)) end

local HULL, WHEELM, R = 1060, 100, 21
local L6 = { Vector(-41.25, 72, -6), Vector(-41.25, 0, -6), Vector(-41.25, -72, -6),
	Vector(41.25, 72, -6), Vector(41.25, 0, -6), Vector(41.25, -72, -6) }
local CASES = {
	{ name = "ratio0", ratio = 0 },
	{ name = "ratio0.5", ratio = 0.5 },
	{ name = "ratio2", ratio = 2 },
	{ name = "ratio8", ratio = 8 },
	{ name = "ratio2_simple", ratio = 2, simple = true },
	{ name = "ratio2_undo", ratio = 2, undo = true },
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
	local origin = Vector(x, y, ground(x, y) + R + 6 + 0.5)
	local hull = newProp("models/hunter/plates/plate1x1.mdl", origin, Angle(0, 90, 0))
	hull:PhysicsInitBox(Vector(-72, -36, -1), Vector(72, 36, 1))
	hull:GetPhysicsObject():SetMass(HULL)
	hull:GetPhysicsObject():EnableMotion(false)
	local wheels = {}
	for i, o in ipairs(L6) do
		local w = newProp("models/hunter/misc/sphere1x1.mdl", origin + o, Angle(0, 0, 0))
		w:PhysicsInitSphere(R, "gm_ps_metaltire")
		w:GetPhysicsObject():SetMass(WHEELM)
		w:GetPhysicsObject():EnableMotion(false)
		wheels[i] = w
	end
	return { hull = hull, wheels = wheels }
end

local function masses(v)
	local out = {}
	for i, w in ipairs(v.wheels) do out[i] = IsValid(w) and w:GetPhysicsObject():GetMass() or -1 end
	return out
end
local function allNear(list, want, tol)
	for _, m in ipairs(list) do if math.abs(m - want) > (tol or 0.01) then return false end end
	return #list > 0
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
	local modFn = duplicator.EntityModifiers.mass
	local src = modFn and debug.getinfo(modFn, "S").short_src or "none"
	log("mass modifier registered by %s", src)
	out.modifier_source = src

	local bot = player.CreateNextBot("ss_mass_bot")
	local live, built, failedBuild = {}, 0, false
	-- builds are paced over ticks (SS.Build carries big or same-tick builds over), so start all six, then check
	-- once every one has reported done
	for lane, c in ipairs(CASES) do
		local v = spawn(-9100 + ((lane - 1) % 3) * 3200, -9000 + math.floor((lane - 1) / 3) * 6000)
		v.c = c
		local cfg = c.simple and { advanced = 0, firmness = 50, wheel_ratio = c.ratio }
			or { frequency = 3, damping_ratio = 0.45, wheel_ratio = c.ratio }
		v.builtPos, v.builtAng = v.hull:GetPos(), v.hull:GetAngles()
		local plan, err = SmarterSuspension.Build(c.undo and bot or nil, v.hull, v.wheels, cfg,
			function() built = built + 1 end, function(_, why) failedBuild = why end)
		if not plan then check(false, "%s builds: %s", c.name, tostring(err)) return end
		v.plan = plan
		live[#live + 1] = v
	end
	local function checkCases()
	for _, v in ipairs(live) do
		local c, plan = v.c, v.plan
		local want = c.ratio > 0 and HULL / 6 / c.ratio or WHEELM
		local now = masses(v)
		check(allNear(now, want), "%s: wheel masses %.2f (want %.2f), plan ratio %.2f", c.name, now[1], want, plan.ratio)
		local planned = true
		for _, st in ipairs(plan.stations) do planned = planned and math.abs(st.wheelMass - want) < 0.01 end
		check(planned, "%s: the plan's wheel masses match what was set", c.name)
		local capped = false
		for _, w in ipairs(plan.warnings) do capped = capped or w:find("damper(s) limited", 1, true) ~= nil end
		log("   %s: damping %.0f, zeta %.2f, capped warning %s", c.name, plan.stations[1].damping, plan.stations[1].zeta,
			tostring(capped))
		if c.ratio == 0 then
			local mods = 0
			for _, w in ipairs(v.wheels) do if w.EntityMods and w.EntityMods.mass then mods = mods + 1 end end
			check(mods == 0, "ratio0: no mass modifier stored on the wheels")
		end
	end

	-- dupes: stock duplicator on one wheel of the ratio 2 vehicle
	local r2 = live[3]
	local data = duplicator.CopyEntTable(r2.wheels[1])
	local okCopy, copy = pcall(duplicator.CreateEntityFromTable, bot, data)
	if okCopy and IsValid(copy) then
		copy.EntityMods = table.Copy(data.EntityMods) -- what duplicator.Paste does before applying modifiers
		duplicator.ApplyEntityModifiers(bot, copy)
		local cm = copy:GetPhysicsObject():GetMass()
		check(math.abs(cm - HULL / 12) < 0.01, "stock duplicator copy keeps the wheel mass: %.2f", cm)
		copy:Remove()
	else
		check(false, "stock duplicator could not create the copy: %s", tostring(copy))
	end
	if AdvDupe2 and AdvDupe2.duplicator and AdvDupe2.duplicator.Copy then
		local ents_, consts = AdvDupe2.duplicator.Copy(bot, r2.hull, {}, {}, r2.hull:GetPos())
		local created = AdvDupe2.duplicator.Paste(bot, table.Copy(ents_), table.Copy(consts),
			r2.hull:GetPos() + Vector(0, 0, 1500), Angle(0, 0, 0), nil, true)
		local pm, n = {}, 0
		local hullCopy = created and created[r2.hull:EntIndex()]
		for _, e in pairs(created or {}) do
			if IsValid(e) and e ~= hullCopy then n = n + 1 pm[#pm + 1] = e:GetPhysicsObject():GetMass() end
		end
		check(n == 6 and allNear(pm, HULL / 12), "AdvDupe2 paste keeps all 6 wheel masses (%d wheels, first %.2f)", n,
			pm[1] or -1)
		for _, e in pairs(created or {}) do if IsValid(e) then e:Remove() end end
	else
		log("AdvDupe2 not mounted: paste check skipped")
		out.advdupe2 = "not mounted"
	end

	-- undo the bot's build: masses back to 100
	local ul = undo.GetTable()[bot:UniqueID()]
	local uv = live[6]
	if ul and #ul > 0 then
		local last -- the suspension's own entry (the AdvDupe2 paste above made one too)
		for _, u in pairs(ul) do if u.Name == "Smarter Suspension" then last = u end end
		last = last or ul[#ul]
		log("undo entries %d; last: %s, %d entities, %d functions, owner valid %s", #ul, tostring(last.Name),
			table.Count(last.Entities or {}), table.Count(last.Functions or {}), tostring(IsValid(last.Owner)))
		local okU, ret = pcall(undo.Do_Undo, last)
		log("Do_Undo ok=%s returned %s", tostring(okU), tostring(ret))
		local m = masses(uv)
		check(allNear(m, WHEELM), "undo restores the wheel masses: %.2f", m[1])
		local mod = uv.wheels[1].EntityMods and uv.wheels[1].EntityMods.mass
		check(mod ~= nil and math.abs(mod.Mass - WHEELM) < 0.01, "undo restores the stored dupe mass too")
		uv.undone = true
		timer.Simple(0.2, function()
			local left = 0
			for _, w in ipairs(uv.wheels) do
				for _, cc in pairs(w.Constraints or {}) do if IsValid(cc) then left = left + 1 end end
			end
			check(left == 0, "undo also removed the constraints (%d left)", left)
		end)
	else
		check(false, "the bot's build made no undo entry")
	end

	-- settle: level and at built height
	local t0 = CurTime()
	timer.Simple(0.5, function()
		for _, v in ipairs(live) do
			if not v.undone then
				for _, e in ipairs({ v.hull, unpack(v.wheels) }) do
					e:GetPhysicsObject():EnableMotion(true) e:GetPhysicsObject():Wake()
				end
			end
		end
	end)
	local acc = {}
	hook.Add("Think", "SSMassTest", function()
		local t = CurTime() - t0
		if t > 4 and t < 6 then
			for i, v in ipairs(live) do
				if not v.undone then
					local a = acc[i] or { n = 0, dz = 0, pitch = 0, roll = 0 }
					acc[i] = a
					local d = v.hull:GetAngles() - v.builtAng
					a.dz = a.dz + (v.hull:GetPos() - v.builtPos).z
					a.pitch = a.pitch + math.NormalizeAngle(d.p)
					a.roll = a.roll + math.NormalizeAngle(d.r)
					a.n = a.n + 1
				end
			end
		elseif t >= 6 then
			hook.Remove("Think", "SSMassTest")
			for i, v in ipairs(live) do
				local a = acc[i]
				if a then
					local dz, p, r = a.dz / a.n, a.pitch / a.n, a.roll / a.n
					local m = masses(v)
					check(math.abs(p) < 0.2 and math.abs(r) < 0.2 and math.abs(dz) < 1.5,
						"%s settles level at built height: dz %.2f pitch %.3f roll %.3f (wheels still %.1f kg)", v.c.name, dz,
						p, r, m[1])
				end
			end
			log("RESULT %s", out.pass and "ALL PASS" or "FAILURES")
			file.Write("ss_selftest/mass.json", util.TableToJSON(out, true))
			log("DONE")
		end
	end)
	end -- checkCases
	timer.Create("SSMassWait", 0.05, 200, function()
		if failedBuild then timer.Remove("SSMassWait") check(false, "a build stopped: %s", failedBuild) return end
		if built < #CASES then return end
		timer.Remove("SSMassWait")
		log("all %d builds done", built)
		checkCases()
	end)
end

hook.Add("InitPostEntity", "SSMassTest", function() timer.Simple(2, run) end)
