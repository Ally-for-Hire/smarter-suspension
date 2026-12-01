-- Wheels-setting and rebuild test for Smarter Suspension (dedicated server only, needs
-- data/ss_selftest/run_wheels.txt). Uses the tool's own SS.Build on the 1060 kg hull with 100 kg sphere wheels
-- (radius 21, gm_ps_metaltire) of ss_steertest.lua.
--   air lanes (hull frozen in the air, wheels hanging on their springs): torque on the hub wheels only, then an
--     upward push on one non-hub wheel. Linked: the side spins with its hub and the pushed wheel still travels on
--     its own spring. Separate: only the hubs spin. Car / tank: a yaw torque on the front wheels; car wheels turn
--     inside the builder's own steering socket, tank bearings hold them.
--   ground lanes: hub-only drive (linked against separate), and every wheel driven after a live rebuild.
--   rebuilds: again 0.3 s later on a live vehicle, as a player does (deploying twice in one tick is not possible).
-- What earlier runs of this file found, and the reason SS.Build defers a rebuild:
--   * A rebuild made in one go (old constraints removed and new ones created in the same tick) came out seized:
--     a bearing that would not spin, a wheel that would not travel, links that passed no drive (hub 300 deg/s,
--     the rest 0; hub-only drive 1-30 u/s instead of ~290; every-wheel drive 216-240 u/s instead of 298). Same
--     whether the rebuild came in the same tick as the first build or 0.3 s later, for tank and linked builds.
--     GMod deletes removed constraints only at the end of the tick.
--   * Removing first and building once the old constraints are really gone works (SS.Build does that now); so did
--     every first build. A fresh constraint system, a different link axis, a +-1 degree lock or a friction clutch made
--     no difference to the seizing. Constraints created and removed within one tick also seize what is built on those
--     props afterwards; only a script can do that, so these lanes do every second step 0.3 s in.
-- Output: data/ss_selftest/wheels.json and "SS_WHEELS" log lines.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_wheels.txt", "DATA")) then return end

local function log(fmt, ...) print("SS_WHEELS " .. string.format(fmt, ...)) end

local HULL, WHEELM, R = 1060, 100, 21
local L6 = { Vector(-41.25, 72, -6), Vector(-41.25, 0, -6), Vector(-41.25, -72, -6),
	Vector(41.25, 72, -6), Vector(41.25, 0, -6), Vector(41.25, -72, -6) }
local L8 = { Vector(-41.25, 108, -6), Vector(-41.25, 36, -6), Vector(-41.25, -36, -6), Vector(-41.25, -108, -6),
	Vector(41.25, 108, -6), Vector(41.25, 36, -6), Vector(41.25, -36, -6), Vector(41.25, -108, -6) }
local L4 = { Vector(-41.25, 72, -6), Vector(-41.25, -72, -6), Vector(41.25, 72, -6), Vector(41.25, -72, -6) }
local CFG = { frequency = 3, damping_ratio = 0.45 }

-- twice: "later" = built again 0.3 s in, on the live vehicle. ownSockets: tank build first; 0.3 s in the builder adds
-- their own steering sockets and rebuilds as car wheels.
local CASES = {
	{ name = "linked6_air", off = L6, axles = 2, air = true, test = "spin" },
	{ name = "separate6_air", off = L6, axles = 1, air = true, test = "spin", drive = { 2, 5 } },
	{ name = "linked8_air", off = L8, axles = 2, air = true, test = "spin" },
	{ name = "linked6_later_air", off = L6, axles = 2, air = true, test = "spin", twice = "later" },
	{ name = "tank6_later_air", off = L6, axles = 1, air = true, test = "spin", drive = { 2, 5 }, twice = "later" },
	{ name = "car4_air", off = L4, axles = 0, air = true, test = "steer", ownSockets = true },
	{ name = "tank4_air", off = L4, axles = 1, air = true, test = "steer" },
	{ name = "linked6_drive", off = L6, axles = 2, test = "drive" },
	{ name = "separate6_drive", off = L6, axles = 1, test = "drive", drive = { 2, 5 } },
	{ name = "linked8_drive", off = L8, axles = 2, test = "drive", twice = "later" },
	{ name = "tank6_later_all", off = L6, axles = 1, test = "drive", all = true, twice = "later" },
	{ name = "tank6_once_all", off = L6, axles = 1, test = "drive", all = true },
	{ name = "car4_drive", off = L4, axles = 0, test = "drive", ownSockets = true, drive = { 2, 4 } },
}
local ACC = 300 -- governor acceleration cap, rad/s^2 (a firm but not brutal engine)

local function ground(x, y)
	return util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
end

local function newProp(model, pos, ang)
	local e = ents.Create("prop_physics")
	e:SetModel(model) e:SetPos(pos) e:SetAngles(ang) e:Spawn() e:Activate()
	return e
end

local function spawn(x, y, off, lift)
	local origin = Vector(x, y, ground(x, y) + R + 6 + 0.5 + (lift or 0))
	local hull = newProp("models/hunter/plates/plate1x1.mdl", origin, Angle(0, 90, 0))
	hull:PhysicsInitBox(Vector(-72, -36, -1), Vector(72, 36, 1))
	hull:GetPhysicsObject():SetMass(HULL)
	hull:GetPhysicsObject():EnableMotion(false)
	local wheels = {}
	for i, o in ipairs(off) do
		local w = newProp("models/hunter/misc/sphere1x1.mdl", origin + o, Angle(0, 0, 0))
		w:PhysicsInitSphere(R, "gm_ps_metaltire")
		w:GetPhysicsObject():SetMass(WHEELM)
		w:GetPhysicsObject():EnableMotion(false)
		wheels[i] = w
	end
	return { hull = hull, wheels = wheels }
end

-- The builder's own car steering: rotation only, spin and steer free, camber locked. Ragdoll limits act on world
-- axes at creation; with these unrotated props the axle is world X, and (measured) the constraint's Y limit is the
-- steer axis and Z the camber axis here.
local function ownSocket(w, hull)
	return constraint.AdvBallsocket(w, hull, 0, 0, Vector(), hull:WorldToLocal(w:GetPos()), 0, 0,
		-180, -35, -0.001, 180, 35, 0.001, 0, 0, 0, 1, 0)
end

local function count(v, pred)
	local n, seen = 0, {}
	for _, e in ipairs({ v.hull, unpack(v.wheels) }) do
		for _, c in pairs(e.Constraints or {}) do
			if IsValid(c) and not seen[c] then
				seen[c] = true
				if pred(c) then n = n + 1 end
			end
		end
	end
	return n
end
local function isWheelPair(v, c) return c.Ent1 ~= v.hull and c.Ent2 ~= v.hull end
local function locked(c)
	return c.Type == "AdvBallsocket" and math.abs(c.xmin) < 0.01 and math.abs(c.ymin) < 0.01 and math.abs(c.zmin) < 0.01
end
local function bearingShape(c) return c.Type == "AdvBallsocket" and c.xmin <= -179 and math.abs(c.zmin) < 0.01 end

local function spinOf(w, axle) -- deg/s about the axle
	local p = w:GetPhysicsObject()
	return p:LocalToWorldVector(p:GetAngleVelocity()):Dot(axle)
end

local function run()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	local live, out = {}, { cases = {}, acc = ACC }
	for lane, c in ipairs(CASES) do
		local x = -9100 + ((lane - 1) % 5) * 3200
		local y = -9000 + math.floor((lane - 1) / 5) * 6000
		local v = spawn(x, y, c.off, c.air and 400 or 0)
		v.c, v.res = c, { name = c.name, axles = c.axles }
		local cfg = table.Copy(CFG)
		cfg.axles = c.axles
		if c.ownSockets then cfg.axles = 1 end -- a tank build first, so the car build has an old bearing to replace
		local plan, err = SmarterSuspension.Build(nil, v.hull, v.wheels, table.Copy(cfg))
		if not plan then log("FATAL build %s: %s", c.name, tostring(err)) return end
		if c.ownSockets then
			cfg.axles = 0
			plan = SmarterSuspension.Plan(v.hull, v.wheels, table.Copy(cfg))
		end
		v.plan, v.cfg = plan, cfg
		v.hubs = plan.hubs and table.Copy(plan.hubs) or c.drive or {}
		local r = v.res
		r.hubs, r.hub_y = v.hubs, {}
		for _, h in ipairs(v.hubs) do r.hub_y[#r.hub_y + 1] = c.off[h].y end
		r.warnings = plan.warnings
		v.roll, v.pitch = {}, {}
		live[#live + 1] = v
		out.cases[#out.cases + 1] = r
	end

	local t0, tick = CurTime(), engine.TickInterval()
	local SPIN = 300 / R -- rad/s
	local unfrozen, counted = false, false
	local function drive(w, right)
		local p = w:GetPhysicsObject()
		local acc = math.Clamp(40 * (SPIN - spinOf(w, right) * math.pi / 180), -ACC, ACC)
		p:ApplyTorqueCenter(right * (p:GetInertia().z * acc))
	end
	hook.Add("Think", "SS_WheelTest", function()
		local t = CurTime() - t0
		if t >= 0.1 and not unfrozen then -- a tick after the builds, so deferred rebuilds exist
			unfrozen = true
			for _, v in ipairs(live) do
				for _, w in ipairs(v.wheels) do w:GetPhysicsObject():EnableMotion(true) w:GetPhysicsObject():Wake() end
				if not v.c.air then v.hull:GetPhysicsObject():EnableMotion(true) v.hull:GetPhysicsObject():Wake() end
			end
		end
		for _, v in ipairs(live) do
			if (v.c.twice == "later" or v.c.ownSockets) and t >= 0.3 and not v.rebuilt then
				v.rebuilt = true
				if v.c.ownSockets then
					v.own = {}
					for i, w in ipairs(v.wheels) do v.own[i] = ownSocket(w, v.hull) end
				end
				SmarterSuspension.Build(nil, v.hull, v.wheels, table.Copy(v.cfg), function(p)
					log("%-18s rebuilt live: removed %d, created %d a tick later", v.c.name, p.removed, p.created)
				end)
			end
		end
		if t >= 1 and not counted then
			counted = true
			for _, v in ipairs(live) do
				local r = v.res
				r.links = count(v, function(k) return isWheelPair(v, k) and locked(k) end)
				r.bearings = count(v, function(k) return not isWheelPair(v, k) and bearingShape(k) end)
				r.nocollides = count(v, function(k) return k.Type == "NoCollide" end)
				if v.own then
					local alive = 0
					for _, k in ipairs(v.own) do if IsValid(k) then alive = alive + 1 end end
					r.own_sockets_alive = alive
				end
				log("%-18s built: hubs %s (y %s)  links %d  bearings %d  nocollides %d%s", v.c.name, table.concat(v.hubs, ","),
					table.concat(r.hub_y, ","), r.links, r.bearings, r.nocollides,
					v.own and ("  own sockets alive " .. r.own_sockets_alive .. "/" .. #v.own) or "")
			end
		end
		for _, v in ipairs(live) do
			local c, hull, r = v.c, v.hull, v.res
			local right, up, fwd = hull:GetRight(), hull:GetUp(), hull:GetForward()
			if c.test == "spin" then
				if t >= 2 and t < 5 then for _, h in ipairs(v.hubs) do drive(v.wheels[h], right) end end
				if t >= 4.9 and not r.spin then
					r.spin = {}
					for i, w in ipairs(v.wheels) do r.spin[i] = math.Round(spinOf(w, right)) end
				end
				local push
				for i = 1, #v.wheels do if not table.HasValue(v.hubs, i) then push = i break end end
				local hub = v.hubs[1]
				local function h(i) return (v.wheels[i]:GetPos() - hull:GetPos()):Dot(up) end
				if t >= 5.5 and not v.h0 then v.h0 = { h(push), h(hub) } end
				if t >= 5.5 and t < 7 then
					local p = v.wheels[push]:GetPhysicsObject()
					p:ApplyForceCenter(up * (10 * p:GetMass() * 600 * tick))
				end
				if t >= 6.9 and not r.push then
					r.push = { wheel = push, rose = math.Round(h(push) - v.h0[1], 2), hub_rose = math.Round(h(hub) - v.h0[2], 2) }
				end
			elseif c.test == "steer" then
				if t >= 2 and t < 4 then
					for _, i in ipairs({ 1, #v.wheels / 2 + 1 }) do
						local p = v.wheels[i]:GetPhysicsObject()
						p:ApplyTorqueCenter(up * (p:GetInertia().z * 60))
					end
				end
				if t >= 3.9 and not r.steer then
					r.steer, r.camber = {}, {}
					for i, w in ipairs(v.wheels) do
						local a = w:GetForward() -- the axle at spawn
						r.steer[i] = math.Round(math.deg(math.atan2(a:Dot(fwd), a:Dot(right))), 1)
						r.camber[i] = math.Round(math.deg(math.asin(math.Clamp(a:Dot(up), -1, 1))), 1)
					end
				end
			elseif c.test == "drive" and t >= 2 then
				if c.all then for _, w in ipairs(v.wheels) do drive(w, right) end
				else for _, h in ipairs(v.hubs) do drive(v.wheels[h], right) end end
				local a = hull:GetAngles()
				v.roll[#v.roll + 1], v.pitch[#v.pitch + 1] = a.r, a.p
				if t >= 4.9 and not r.speed_at_3s then
					r.speed_at_3s = math.Round(hull:GetPhysicsObject():GetVelocity():Length())
					r.spin = {}
					for i, w in ipairs(v.wheels) do r.spin[i] = math.Round(spinOf(w, right)) end
				end
			end
		end
		if t >= 8 then
			hook.Remove("Think", "SS_WheelTest")
			for _, v in ipairs(live) do
				local r, c = v.res, v.c
				if c.test == "drive" then
					local function spread(t2)
						local lo, hi = math.huge, -math.huge
						for i = math.floor(#t2 / 3), #t2 do lo, hi = math.min(lo, t2[i]), math.max(hi, t2[i]) end
						return math.Round(hi - lo, 2)
					end
					r.speed_end = math.Round(v.hull:GetPhysicsObject():GetVelocity():Length())
					r.roll_spread, r.pitch_spread = spread(v.roll), spread(v.pitch)
					r.upright = v.hull:GetUp().z > 0.9
					log("%-18s drive: speed 3s %s  end %d u/s  roll spread %.2f  pitch spread %.2f  upright %s  spin %s", c.name,
						tostring(r.speed_at_3s), r.speed_end, r.roll_spread, r.pitch_spread, tostring(r.upright),
						table.concat(r.spin or {}, " "))
				elseif c.test == "spin" then
					log("%-18s spin (deg/s) %s   push wheel %d rose %.2f, hub %.2f", c.name, table.concat(r.spin or {}, " "),
						r.push and r.push.wheel or -1, r.push and r.push.rose or 0, r.push and r.push.hub_rose or 0)
				else
					log("%-18s steer %s  camber %s", c.name, table.concat(r.steer or {}, " "), table.concat(r.camber or {}, " "))
				end
				-- Remove: only the tool's constraints go (counted a moment later, once they are really gone)
				r.remove_removed = SmarterSuspension.Remove(v.hull, v.wheels)
			end
			timer.Simple(0.2, function()
				for _, v in ipairs(live) do
					local left, seen = {}, {}
					for _, e in ipairs({ v.hull, unpack(v.wheels) }) do
						for _, k in pairs(e.Constraints or {}) do
							if IsValid(k) and not seen[k] then
								seen[k] = true
								left[k.Type] = (left[k.Type] or 0) + 1
							end
						end
					end
					v.res.left_after_remove = left
					local parts = {}
					for k, n in pairs(left) do parts[#parts + 1] = k .. "=" .. n end
					log("%-18s remove: %d removed, left %s", v.c.name, v.res.remove_removed,
						#parts > 0 and table.concat(parts, " ") or "nothing")
				end
				file.CreateDir("ss_selftest")
				file.Write("ss_selftest/wheels.json", util.TableToJSON(out, true))
				log("DONE")
			end)
		end
	end)
end

hook.Add("InitPostEntity", "SS_WheelTest", function()
	file.Delete("ss_selftest/run_wheels.txt")
	timer.Simple(3, function()
		local ok, err = pcall(run)
		if not ok then log("FATAL %s", tostring(err)) end
	end)
end)
