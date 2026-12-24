-- Grip measurement for Smarter Suspension's handling readout (dedicated server only, needs data/ss_selftest/run_grip.txt).
-- handling.lua assumes two touching surfaces' friction multiply (tyre 1.337 x ground 0.8 = 1.07). This measures it:
-- blocks of jeeptire, rubbertire and default slide on the map's ground from 300 units/s; a sliding block slows at
-- friction x gravity, so friction = deceleration / gravity. Each result is set beside the surfaces' product, smaller
-- value and mean, and the closest rule is reported. A block cannot roll, so all of its stopping is sliding friction.
-- Output: data/ss_selftest/grip.json and "SS_GRIP" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_grip.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_GRIP " .. string.format(fmt, ...)) end
local MATERIALS = { "jeeptire", "rubbertire", "default" }
local V0 = 300

local function friction(mat)
	local d = util.GetSurfaceData(util.GetSurfaceIndex(mat))
	return d and d.friction
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local G = -physenv.GetGravity().z
	local out = { gravity = G, cases = {} }
	local blocks = {}
	for i, mat in ipairs(MATERIALS) do
		local x, y = -9000 + (i - 1) * 2400, -6000
		local tr = util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY })
		local groundMat = util.GetSurfacePropName(tr.SurfaceProps)
		local e = ents.Create("prop_physics")
		e:SetModel("models/hunter/blocks/cube1x1x05.mdl")
		e:SetPos(tr.HitPos + Vector(0, 0, 12))
		e:SetAngles(Angle(0, 0, 0))
		e:Spawn()
		construct.SetPhysProp(nil, e, 0, nil, { GravityToggle = true, Material = mat })
		e:GetPhysicsObject():SetMass(200)
		blocks[i] = { e = e, mat = mat, ground = groundMat, samples = {} }
	end
	-- let them settle, then push and watch them slow
	timer.Simple(2, function()
		for _, b in ipairs(blocks) do b.e:GetPhysicsObject():SetVelocity(Vector(V0, 0, 0)) b.t0 = CurTime() end
		hook.Add("Think", "SSGripTest", function()
			local done = true
			for _, b in ipairs(blocks) do
				local v = b.e:GetPhysicsObject():GetVelocity():Length2D()
				local t = CurTime() - b.t0
				-- the steady part of the slowdown: between 85% and 25% of the push
				if v < V0 * 0.85 and v > V0 * 0.25 then b.samples[#b.samples + 1] = { t = t, v = v } end
				if v > 5 and t < 6 then done = false end
			end
			if not done then return end
			hook.Remove("Think", "SSGripTest")
			for _, b in ipairs(blocks) do
				local s = b.samples
				local decel = #s >= 2 and (s[1].v - s[#s].v) / math.max(s[#s].t - s[1].t, 1e-3) or 0
				local mu = decel / G
				local a, g = friction(b.mat), friction(b.ground)
				local rules = { product = a * g, smaller = math.min(a, g), mean = (a + g) / 2 }
				local best, bestErr
				for name, val in pairs(rules) do
					local err = math.abs(val - mu)
					if not bestErr or err < bestErr then best, bestErr = name, err end
				end
				log("%s on %s: measured %.3f; product %.3f, smaller %.3f, mean %.3f -> closest: %s",
					b.mat, b.ground, mu, rules.product, rules.smaller, rules.mean, best)
				out.cases[#out.cases + 1] = { tyre = b.mat, ground = b.ground, measured = mu, rules = rules, closest = best }
			end
			file.Write("ss_selftest/grip.json", util.TableToJSON(out, true))
			log("done")
		end)
	end)
end

hook.Add("InitPostEntity", "SSGripTest", function() timer.Simple(2, run) end)
