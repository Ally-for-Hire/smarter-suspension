-- How Source physics really combines two surfaces' friction (dedicated server only, needs data/ss_selftest/run_friction.txt).
-- Every tyre material slides on every ground material; nothing else slows it: air drag and damping are off, the
-- ground is a frozen flat plate of the ground material, and the slider is a thin plate (it cannot tip, even at
-- friction 3). Sliding friction slows it at a constant rate, friction x gravity, so friction = slope of a straight
-- line fitted to its whole slowdown / gravity. Controls: a frictionless ground (should not slow at all), two speeds
-- and two masses (friction should depend on neither), and a sphere held from rolling (point contact, as a sphere
-- wheel sliding sideways) against a flat face. Output: data/ss_selftest/friction.json, "SS_FRIC" log lines.
-- Fitting rules to the numbers is left to whoever reads the JSON.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_friction.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_FRIC " .. string.format(fmt, ...)) end
local TYRES = { "friction_10", "friction_25", "glass", "default", "rubbertire", "jeeptire", "gm_ps_metaltire", "phx_tire_normal" }
local GROUNDS = { "friction_10", "friction_25", "glass", "default", "rubbertire" }
local SPEED, MASS = 200, 100
local LANE = 90 -- lanes across a ground plate

local function friction(mat)
	local d = util.GetSurfaceData(util.GetSurfaceIndex(mat))
	return d and d.friction
end

local function prop(model, pos, mat, frozen)
	local e = ents.Create("prop_physics")
	e:SetModel(model)
	e:SetPos(pos)
	e:SetAngles(Angle(0, 0, 0))
	e:Spawn()
	construct.SetPhysProp(nil, e, 0, nil, { GravityToggle = true, Material = mat })
	local po = e:GetPhysicsObject()
	if frozen then po:EnableMotion(false) end
	return e, po
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local G = -physenv.GetGravity().z
	local floor = util.TraceLine({ start = Vector(0, 0, 8000), endpos = Vector(0, 0, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
	local sliders = {}
	local function slider(groundIndex, lane, tyre, ground, opts)
		opts = opts or {}
		local gx, gy = -9000 + (groundIndex - 1) * 1600, -8000 + lane * LANE
		local top = floor + 410 -- dropped onto the ground plate from a few units up, then left to settle
		local e, po
		if opts.sphere then
			e, po = prop("models/hunter/plates/plate1x1.mdl", Vector(gx - 600, gy, top + 30), tyre)
			e:PhysicsInitSphere(12, tyre)
			e:SetCollisionBounds(Vector(-12, -12, -12), Vector(12, 12, 12))
			po = e:GetPhysicsObject()
			po:SetMaterial(tyre)
			po:SetInertia(Vector(1e9, 1e9, 1e9)) -- held from rolling: its one contact point slides
			e:SetPos(Vector(gx - 600, gy, top + 14))
		else
			e, po = prop("models/hunter/plates/plate1x1.mdl", Vector(gx - 600, gy, top + 2), tyre)
		end
		po:EnableDrag(false)
		po:SetDamping(0, 0)
		po:SetMass(opts.mass or MASS)
		sliders[#sliders + 1] = { e = e, po = po, tyre = tyre, ground = ground, speed = opts.speed or SPEED,
			mass = opts.mass or MASS, sphere = opts.sphere or false, samples = {} }
	end
	-- the grounds: a frozen plate of each material, high above the map floor so nothing else is touched
	for gi, g in ipairs(GROUNDS) do
		prop("models/hunter/plates/plate32x32.mdl", Vector(-9000 + (gi - 1) * 1600, -8000 + 8 * LANE, floor + 400), g, true)
		for ti, t in ipairs(TYRES) do slider(gi, ti, t, g) end
	end
	-- controls, on the default ground (index 4): speed, mass, sphere contact
	slider(4, 10, "jeeptire", "default", { speed = 100 })
	slider(4, 11, "jeeptire", "default", { speed = 300 })
	slider(4, 12, "jeeptire", "default", { mass = 25 })
	slider(4, 13, "jeeptire", "default", { mass = 400 })
	slider(4, 14, "jeeptire", "default", { sphere = true })
	slider(4, 15, "default", "default", { sphere = true })
	-- a frictionless ground: anything that slows here is not friction
	prop("models/hunter/plates/plate32x32.mdl", Vector(-9000 + 5 * 1600, -8000 + 8 * LANE, floor + 400), "friction_00", true)
	slider(6, 1, "jeeptire", "friction_00")
	slider(6, 2, "default", "friction_00")

	timer.Simple(3, function() -- settled: push each along +x and watch it slow
		for _, s in ipairs(sliders) do s.po:SetVelocity(Vector(s.speed, 0, 0)) s.po:SetAngleVelocity(Vector(0, 0, 0)) s.t0 = CurTime() end
		hook.Add("Think", "SSFrictionTest", function()
			local busy = false
			for _, s in ipairs(sliders) do
				local t = CurTime() - s.t0
				local v = s.po:GetVelocity().x
				-- from the third tick (contact settled) until it has nearly stopped, for at most 2.5 s; a frictionless
				-- control keeps sampling at full speed, so its line is flat
				if t > 2.5 * engine.TickInterval() and t < 2.5 and v > 0.15 * s.speed then s.samples[#s.samples + 1] = { t, v } end
				if v > 0.1 * s.speed and t < 2.6 then busy = true end
			end
			if busy then return end
			hook.Remove("Think", "SSFrictionTest")
			local out = { gravity = G, cases = {} }
			for _, s in ipairs(sliders) do
				-- least-squares line v = a + b t; friction = -b / G
				local n, st, sv, stt, stv = #s.samples, 0, 0, 0, 0
				for _, p in ipairs(s.samples) do st, sv, stt, stv = st + p[1], sv + p[2], stt + p[1] ^ 2, stv + p[1] * p[2] end
				local b = n >= 3 and (n * stv - st * sv) / math.max(n * stt - st * st, 1e-9) or 0
				local resid = 0
				for _, p in ipairs(s.samples) do resid = math.max(resid, math.abs(p[2] - (sv / n + b * (p[1] - st / n)))) end
				local ang = s.e:GetAngles()
				local c = { tyre = s.tyre, ground = s.ground, tyreF = friction(s.tyre), groundF = friction(s.ground),
					speed = s.speed, mass = s.mass, sphere = s.sphere, measured = -b / G, samples = n,
					worstOffLine = resid, tilt = math.max(math.abs(math.NormalizeAngle(ang.p)), math.abs(math.NormalizeAngle(ang.r))) }
				out.cases[#out.cases + 1] = c
				log("%-15s on %-11s %s v%d m%d: %.3f (%d samples, off line %.1f, tilt %.1f)", c.tyre, c.ground,
					c.sphere and "sphere" or "plate", c.speed, c.mass, c.measured, n, resid, c.tilt)
			end
			file.Write("ss_selftest/friction.json", util.TableToJSON(out, true))
			log("done")
		end)
	end)
end

hook.Add("InitPostEntity", "SSFrictionTest", function() timer.Simple(2, run) end)
