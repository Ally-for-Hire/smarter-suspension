-- Generated wheels test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_gen.txt).
-- Uses the tool's own SS.BuildGenerated, with no wheels placed by hand:
--   * a hull frozen 400 units in the air gets 2 x n wheels: stock props with sphere physics of the layout's radius and
--     mass, tyre grip and Make Spherical's dupe data; unfrozen, it drops,
--     and at rest (8-10 s) its bottom stands Hull height above the ground, level, every wheel on the ground.
--   * a set Hull height and wheel count are what get built.
--   * deploying again replaces the generated wheels (the count stays 2 x n, the old ones are gone).
--   * the stock duplicator copy of a generated wheel is a sphere of the same radius and mass again.
--   * a bot's generated build makes one undo entry; undoing it removes the wheels and their constraints.
--   * the automatic layout keeps a top-heavy hull (a 1500 kg block welded high on the plate) from tipping: at rest it
--     is shoved sideways at 400 units/s, about 25 km/h, and must slide to a stop on its wheels (roll under 30 deg),
--     not roll over. The plain hull gets the same shove.
-- Output: data/ss_selftest/gen.json and "SS_GEN" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_gen.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_GEN " .. string.format(fmt, ...)) end

local HULL = 1060
local CASES = {
	{ name = "auto", cfg = { advanced = 0, firmness = 50 } },
	{ name = "set", cfg = { advanced = 0, firmness = 50, gen_wheels = 4, gen_height = 30 } },
	{ name = "undo", cfg = { advanced = 0, firmness = 50 }, undo = true },
	{ name = "tall", cfg = { advanced = 0, firmness = 50 }, tall = true },
}

local function ground(x, y)
	return util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
end

local function hull(x, y, tall)
	local e = ents.Create("prop_physics")
	e:SetModel("models/hunter/plates/plate2x4.mdl")
	e:SetPos(Vector(x, y, ground(x, y) + 400))
	e:SetAngles(Angle(0, 0, 0))
	e:Spawn()
	e:Activate()
	e:GetPhysicsObject():SetMass(HULL)
	e:GetPhysicsObject():EnableMotion(false)
	if tall then -- a heavy block standing on the plate: the weight sits high, as under a turret
		local b = ents.Create("prop_physics")
		b:SetModel("models/hunter/blocks/cube1x1x1.mdl")
		b:SetPos(e:GetPos() + Vector(0, 0, 26))
		b:SetAngles(Angle(0, 0, 0))
		b:Spawn()
		b:GetPhysicsObject():SetMass(1500)
		constraint.Weld(e, b, 0, 0, 0, true)
	end
	return e
end

local function bottom(e) return e:LocalToWorld(Vector(0, 0, e:OBBMins().z)).z end
local function radius(w) local d = w.EntityMods and w.EntityMods.MakeSphericalCollisions return d and d.radius or 0 end
local function isSphere(w) -- collision bounds a cube of the radius (as PhysicsInitSphere leaves them)
	local mn, mx = w:OBBMins(), w:OBBMaxs()
	return math.abs(mx.x - mx.z) < 0.01 and math.abs(mx.y - mx.z) < 0.01 and math.abs(mn.x + mx.x) < 0.01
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
	local bot = player.CreateNextBot("ss_gen_bot")
	local live, built = {}, 0
	for lane, c in ipairs(CASES) do
		local x, y = -9100 + (lane - 1) * 3200, -9000
		local v = { c = c, hull = hull(x, y, c.tall), x = x, y = y }
		local plan, err = SmarterSuspension.BuildGenerated(c.undo and bot or nil, v.hull, c.cfg,
			function() built = built + 1 end, function(_, why) check(false, "%s build failed: %s", c.name, tostring(why)) end)
		if not plan then check(false, "%s builds: %s", c.name, tostring(err)) return end
		v.plan, v.lay = plan, plan.gen.lay
		v.wheels = {}
		for _, st in ipairs(plan.stations) do v.wheels[#v.wheels + 1] = st.wheel end
		live[#live + 1] = v
	end

	local function afterBuild()
		for _, v in ipairs(live) do
			local c, lay = v.c, v.lay
			local fine = #v.wheels == 2 * lay.n
			for _, w in ipairs(v.wheels) do
				fine = fine and IsValid(w) and w:GetClass() == "prop_physics" and isSphere(w)
					and math.abs(radius(w) - lay.d / 2) < 0.01 and math.abs(w:OBBMaxs().z - lay.d / 2) < 0.01
					and math.abs(w:GetPhysicsObject():GetMass() - lay.mass) < 0.01
					and w:GetPhysicsObject():GetMaterial() == "jeeptire"
			end
			check(fine, "%s: %d spheres of %.1f across, %.1f kg each, jeeptire", c.name, #v.wheels, lay.d, lay.mass)
			if c.cfg.gen_wheels then check(lay.n == c.cfg.gen_wheels, "%s: %d a side as set", c.name, lay.n) end
			if c.cfg.gen_height then check(lay.height == c.cfg.gen_height, "%s: Hull height %g as set", c.name, lay.height) end
		end
		-- dupe: the stock duplicator copy of a generated wheel is made a sphere again from Make Spherical's data
		local w1 = live[1].wheels[1]
		local data = duplicator.CopyEntTable(w1)
		local okCopy, copy = pcall(duplicator.CreateEntityFromTable, bot, data)
		if okCopy and IsValid(copy) then
			copy.EntityMods = table.Copy(data.EntityMods)
			duplicator.ApplyEntityModifiers(bot, copy)
			check(isSphere(copy) and math.abs(copy:OBBMaxs().z - radius(w1)) < 0.01,
				"dupe copy is a sphere of the same radius: %.1f (MakeSpherical installed: %s)", copy:OBBMaxs().z, tostring(MakeSpherical ~= nil))
			check(math.abs(copy:GetPhysicsObject():GetMass() - w1:GetPhysicsObject():GetMass()) < 0.01,
				"dupe copy keeps the wheel's mass: %.2f", copy:GetPhysicsObject():GetMass())
			copy:Remove()
		else
			check(false, "stock duplicator could not create the copy: %s", tostring(copy))
		end
		-- undo the bot's generated build: wheels and constraints go
		local uv = live[3]
		local entry
		for _, u in pairs(undo.GetTable()[bot:UniqueID()] or {}) do if u.Name == "Smarter Suspension" then entry = u end end
		if entry then
			pcall(undo.Do_Undo, entry)
			uv.undone = true
			timer.Simple(0.3, function()
				local left = 0
				for _, w in ipairs(uv.wheels) do if IsValid(w) then left = left + 1 end end
				check(left == 0, "undo removes the generated wheels (%d left)", left)
			end)
		else
			check(false, "the bot's generated build made no undo entry")
		end
		-- drop the others and measure where they come to rest
		for _, v in ipairs(live) do
			if not v.undone then v.hull:GetPhysicsObject():EnableMotion(true) v.hull:GetPhysicsObject():Wake() end
		end
		local t0, acc = CurTime(), {}
		hook.Add("Think", "SSGenTest", function()
			local t = CurTime() - t0
			if t > 8 and t < 10 then
				for i, v in ipairs(live) do
					if not v.undone then
						local a = acc[i] or { n = 0, h = 0, pitch = 0, roll = 0, low = 0 }
						acc[i] = a
						local ang = v.hull:GetAngles()
						a.h = a.h + bottom(v.hull) - ground(v.hull:GetPos().x, v.hull:GetPos().y)
						a.pitch, a.roll = a.pitch + math.abs(math.NormalizeAngle(ang.p)), a.roll + math.abs(math.NormalizeAngle(ang.r))
						local worst = 0
						for _, w in ipairs(v.wheels) do
							local p = w:GetPos()
							worst = math.max(worst, math.abs(p.z - ground(p.x, p.y) - radius(w)))
						end
						a.low = math.max(a.low, worst)
						a.n = a.n + 1
					end
				end
			elseif t >= 10 then
				hook.Remove("Think", "SSGenTest")
				for i, v in ipairs(live) do
					local a = acc[i]
					if a and a.n > 0 then
						local h = a.h / a.n
						check(math.abs(h - v.lay.height) < 2, "%s: dropped from 400, rests with its bottom %.1f above ground (Hull height %.1f)",
							v.c.name, h, v.lay.height)
						check(a.pitch / a.n < 0.5 and a.roll / a.n < 0.5, "%s: level at rest (pitch %.2f, roll %.2f deg)",
							v.c.name, a.pitch / a.n, a.roll / a.n)
						check(a.low < 2, "%s: every wheel on the ground (worst %.1f off)", v.c.name, a.low)
					end
				end
				-- shove the plain and the top-heavy hull sideways and watch them slide, not roll
				local shoved = {}
				for _, v2 in ipairs(live) do
					if not v2.undone and (v2.c.name == "set" or v2.c.tall) then -- not "auto": it is redeployed now
						-- the suspension's own sideways axis (plan.right, in the hull's frame), not the prop's GetRight:
						-- a 2x4 plate's long side is its local y, so GetRight points along the wheel rows (rolling)
						local right = (v2.hull:LocalToWorld(v2.plan.right) - v2.hull:GetPos()):GetNormalized()
						-- the hull, its wheels and the block: the table is keyed by entity, so pairs
						for e in pairs(constraint.GetAllConstrainedEntities(v2.hull)) do
							local po = IsValid(e) and e:GetPhysicsObject()
							if IsValid(po) then po:Wake() po:SetVelocity(po:GetVelocity() + right * 400) end
						end
						shoved[#shoved + 1] = { v = v2, worst = 0, from = v2.hull:GetPos(), right = right,
							fwd = (v2.hull:LocalToWorld(v2.plan.forward) - v2.hull:GetPos()):GetNormalized(),
							peak = 0, roll = 0, spin = 0, n = 0, samples = {} }
					end
				end
				local s0 = CurTime()
				hook.Add("Think", "SSGenShove", function()
					for _, sh in ipairs(shoved) do
						local ang = sh.v.hull:GetAngles()
						sh.worst = math.max(sh.worst, math.abs(math.NormalizeAngle(ang.r)), math.abs(math.NormalizeAngle(ang.p)))
						local vs = sh.v.hull:GetVelocity():Dot(sh.right)
						sh.peak = math.max(sh.peak, vs)
						local t = CurTime() - s0
						if vs > 40 and vs < 0.9 * 400 then sh.samples[#sh.samples + 1] = { t, vs } end
						-- how the wheels turn while sliding: about the hull's forward axis (rolling sideways, which the
						-- bearing should forbid) and about the axle (free)
						for _, w in ipairs(sh.v.wheels) do
							local po = IsValid(w) and w:GetPhysicsObject()
							if IsValid(po) then
								local wv = w:LocalToWorld(po:GetAngleVelocity()) - w:GetPos() -- deg/s, world axes
								sh.roll = sh.roll + math.abs(wv:Dot(sh.fwd))
								sh.spin = sh.spin + math.abs(wv:Dot(sh.right))
								sh.n = sh.n + 1
							end
						end
					end
					if CurTime() - s0 > 3 then
						hook.Remove("Think", "SSGenShove")
						for _, sh in ipairs(shoved) do
							local lay = sh.v.lay
							-- sliding from 400 u/s at about 0.9 g (540 u/s^2) stops in about 150 units; the shove must have
							-- really happened (it moved and reached speed) for the roll to mean anything
							local moved = (sh.v.hull:GetPos() - sh.from):Dot(sh.right)
							check(sh.peak > 250 and moved > 60, "%s: the shove took: peak %.0f u/s sideways, slid %.0f units", sh.v.c.name, sh.peak, moved)
							-- the slowdown as a straight line fitted to the slide, in g; the tyres' grip says about 0.9
							local n, st, sv, stt, stv = #sh.samples, 0, 0, 0, 0
							for _, p in ipairs(sh.samples) do st, sv, stt, stv = st + p[1], sv + p[2], stt + p[1] ^ 2, stv + p[1] * p[2] end
							local b = n >= 3 and (n * stv - st * sv) / math.max(n * stt - st * st, 1e-9) or 0
							local gSide = -b / -physenv.GetGravity().z
							log("SLIDE %s: %.3f g sideways over %d samples; wheels turn %.0f deg/s about the forward axis, %.0f about the axle",
								sh.v.c.name, gSide, n, sh.roll / math.max(sh.n, 1), sh.spin / math.max(sh.n, 1))
							out.slide = out.slide or {}
							out.slide[sh.v.c.name] = { g = gSide, rollDegS = sh.roll / math.max(sh.n, 1), spinDegS = sh.spin / math.max(sh.n, 1), slid = moved }
							check(gSide > 0.6, "%s: sliding sideways it slows at %.2f g (tyres grip about 0.9); wheels roll sideways at %.0f deg/s",
								sh.v.c.name, gSide, sh.roll / math.max(sh.n, 1))
							check(sh.worst < 30, "%s: shoved sideways at 400 u/s it slides, worst roll %.1f deg (weight %.0f up, wheels %.0f out, needs %.0f)",
								sh.v.c.name, sh.worst, lay.comH, lay.half, lay.need)
						end
					end
				end)
				-- deploy again on the first: its generated wheels are replaced, not added to
				local v = live[1]
				local before = #SmarterSuspension.GeneratedWheels(v.hull)
				SmarterSuspension.BuildGenerated(nil, v.hull, v.c.cfg, function()
					timer.Simple(0.3, function()
						local alive = 0
						for _, w in ipairs(v.wheels) do if IsValid(w) then alive = alive + 1 end end
						local now = #SmarterSuspension.GeneratedWheels(v.hull)
						check(alive == 0 and now == before, "deploying again replaces the wheels (%d old left, %d now, %d before)",
							alive, now, before)
						timer.Simple(3.5, function() -- after the shove has been judged
							file.Write("ss_selftest/gen.json", util.TableToJSON(out, true))
							log("done: %s", out.pass and "ALL PASS" or "FAILURES")
						end)
					end)
				end)
			end
		end)
	end
	local waited = 0
	timer.Create("SSGenWait", 0.1, 100, function()
		waited = waited + 1
		if built >= #CASES or waited >= 100 then
			timer.Remove("SSGenWait")
			check(built >= #CASES, "all %d generated builds finished (%d)", #CASES, built)
			afterBuild()
		end
	end)
end

hook.Add("InitPostEntity", "SSGenTest", function() timer.Simple(2, run) end)
