-- SS.Tailor and the plan it leaves behind, on the fifteen odd builds of test_any_vehicle.lua: luajit tests/test_tailor_fleet.lua
local src = io.open("tests/test_any_vehicle.lua"):read("*a")
local cut = src:find("local Mo = dofile", 1, true)
local modifiers = {}
duplicator = { RegisterEntityModifier = function(name, fn) modifiers[name] = fn end, StoreEntityModifier = function(e, name, data) e.EntityMods = e.EntityMods or {} e.EntityMods[name] = data end,
	ClearEntityModifier = function(e, name) if e.EntityMods then e.EntityMods[name] = nil end end }
assert(loadstring(src:sub(1, cut - 1)))() -- its stand-in entities and FLEET
local fails, checks = 0, 0
local function ok(c, m) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. m) end end
SS.TailorTries = tonumber(arg and arg[1]) or 100
local SSMath = dofile("lua/smarter_suspension/math.lua") local LIMIT = SSMath.STEP_Q + 0.001
local MOD = "SmarterSuspensionOwn"
local function with(cfg, more) local c = {} for k, v in pairs(cfg) do c[k] = v end for k, v in pairs(more or {}) do c[k] = v end return c end
-- which way a wheel moves on its two ropes, worked out from their ends alone
local function pathOf(st, up)
	local A, B = st.arms[1], st.arms[2]
	local u = (B - A):GetNormalized()
	local r = st.centerL - A
	local s = u:Cross(r - u * r:Dot(u)):GetNormalized()
	return s:Dot(up) < 0 and -s or s
end
-- every spring carries its wheel's load where that wheel is built, and the loads carry the vehicle exactly where its weight is
local function carries(p, name)
	local W, mx, my, off = 0, 0, 0, 0
	for _, st in ipairs(p.stations) do
		local d, a = st.springL - st.centerL, pathOf(st, p.up)
		off = math.max(off, math.abs((st.constant * st.preload - (st.stop and st.stop.k * st.stop.p or 0)) * d:Dot(a) / d:Length() / a:Dot(p.up) / st.load - 1))
		local e = st.centerL - p.comL W, mx, my = W + st.load, mx + st.load * e:Dot(p.forward), my + st.load * e:Dot(p.right)
	end
	local all = p.mass * 600
	ok(math.abs(W / all - 1) < 1e-3 and math.abs(mx / all) < 0.05 and math.abs(my / all) < 0.05, name .. ": carries the weight exactly where it is")
	ok(off < 1e-3, ("%s: every spring holds its wheel at the height asked for (%.4f off)"):format(name, off))
end
local made, seen = 0, {}
-- FLEET_PART=k/n runs every n-th vehicle, to share the work out; the parts' `key` lines must then all differ
local part, of = (os.getenv("FLEET_PART") or "1/1"):match("(%d+)/(%d+)") part, of = tonumber(part), tonumber(of)
for index, f in ipairs(FLEET) do if (index - part) % of == 0 then
	local name, b, ws = f[1], f[2], f[3]
	local cfg = { advanced = 0, firmness = 50, axles = 1, travel_angle = 10, tune_mass = 1 }
	math.randomseed(tonumber(arg and arg[2]) or 5)
	local t0 = os.clock()
	local before = SS.Plan(b, ws, cfg)
	local fig, other = SS.Tailor(b, ws, cfg)
	local took = os.clock() - t0
	local p = SS.Plan(b, ws, cfg)
	ok(p, name .. ": still plans")
	if not fig then
		print(("%-17s ordinary springs: %s"):format(name, tostring(other)))
		ok(type(other) == "string" and not p.tailored and math.abs(p.stations[1].constant - before.stations[1].constant) < 1e-9 and not (b.EntityMods and b.EntityMods[MOD]), name .. ": unsuited, so nothing changes")
	else
		made = made + 1
		print(("%-17s %4.1f s  hull turns %5.1f deg/s, ordinary %5.1f | lean %.1f / %.1f | step %.2f | %d constraints | wheels %.0f kg"):format(name, took, fig.rate, other.rate,
			fig.leanSide, fig.leanFore, fig.step, fig.constraints, p.stations[1].wheelMass))
		ok(p.tailored and p.stations[1].arms, name .. ": the plan uses it")
		carries(p, name)
		ok(#p.warnings <= #before.warnings, name .. ": adds no warning (" .. tostring(p.warnings[1]) .. ")")
		local key = ("%.1f %.1f %.1f"):format(p.stations[1].springL.x, p.stations[1].springL.z, p.stations[1].constant) ok(not seen[key], name .. ": its own suspension") seen[key] = true print("key " .. key)
		ok(not SS.Plan(b, ws, with(cfg, { use_optimized = 0 })).tailored, name .. ": the tick box hands back ordinary springs")
		-- Firmness and Steady in reverse work without searching again; every position is built on the wheels it was tested with, whatever was built before it
		local real, worst, leans = {}, 0, {}
		for i, w in ipairs(ws) do local po = w:GetPhysicsObject() real[i] = { po, po.GetMass } end
		for l = 0, 100, 25 do for q = 0, 100, 25 do
			local c = with(cfg, { firmness = l, ride_reverse = q })
			local x = SS.Plan(b, ws, c) ok(x.tailored and x.setWheelMass, name .. ": every dial position is a found suspension")
			worst, leans[l] = math.max(worst, x.stepQ), x.tailored.lean
			for i, st in ipairs(x.stations) do local m = st.wheelMass real[i][1].GetMass = function() return m end end -- as if it was built
			local again = SS.Plan(b, ws, c) ok(again.tailored == x.tailored and math.abs(again.stepQ - x.stepQ) < 1e-9, name .. ": and stays the same one after building it")
		end end
		ok(worst <= LIMIT, ("%s: no dial position passes the step limit after others were built (%.2f)"):format(name, worst))
		ok(leans[100] <= leans[50] + 1e-9 and leans[50] <= leans[0] + 1e-9, ("%s: firmer leans less (%.2f, %.2f, %.2f)"):format(name, leans[0], leans[50], leans[100]))
		for _, r in ipairs(real) do r[1].GetMass = r[2] end
		local own = SS.Plan(b, ws, with(cfg, { tune_mass = 0 }))
		ok(not own.setWheelMass and own.stations[1].wheelMass == ws[1]:GetPhysicsObject():GetMass(), name .. ": unticking the wheel weight box leaves the wheels their weight")
		ok(not own.tailored or own.stepQ <= LIMIT, name .. ": and the springs are worked out again for it")
		-- Ride height: the same suspension, holding the hull where the slider says
		for _, h in ipairs({ -4, 6 }) do
			local x = SS.Plan(b, ws, with(cfg, { ride_offset = h }))
			if x.tailored then
				carries(x, name .. (" at %+d"):format(h))
				ok(math.abs((p.stations[1].centerL - x.stations[1].centerL):Dot(p.up) - h) < 1e-6, ("%s: rides %+d"):format(name, h))
			else ok(type(x.notes[1]) == "string", name .. ": says why not") end
		end
		-- a dupe: nothing but the record comes along, and the same vehicle gets the same suspension without a search
		local record = b.EntityMods[MOD].s
		SS.ForgetTailor(b) ok(not SS.Plan(b, ws, cfg).tailored and not b.EntityMods[MOD], name .. ": can be forgotten")
		modifiers[MOD](nil, b, { s = record })
		local y = SS.Plan(b, ws, cfg)
		ok(y and y.tailored and math.abs(y.stations[1].constant / p.stations[1].constant - 1) < 0.02 and (y.stations[1].springL - p.stations[1].springL):Length() < 0.5
			and math.abs(y.tailored.rate / p.tailored.rate - 1) < 0.01, name .. ": a dupe keeps it")
		if y and y.tailored then carries(y, name .. ", dupe") end
		SS.ForgetTailor(b)
	end
end end
if part == 1 then -- by default the player's wheels keep their weight
	local b, ws = FLEET[3][2], FLEET[3][3] math.randomseed(5)
	local cfg = { advanced = 0, firmness = 50, axles = 1, travel_angle = 10 }
	local fig, other = SS.Tailor(b, ws, cfg) local p, kept = SS.Plan(b, ws, cfg), true
	for i, st in ipairs(p.stations) do if st.wheelMass ~= ws[i]:GetPhysicsObject():GetMass() then kept = false end end
	print("own weights kept: " .. (fig and ("%.1f against %.1f"):format(fig.rate, other.rate) or other)) ok(kept and not p.setWheelMass, "wheels keep their weight by default")
	ok(fig, "and get a suspension of their own")
	if fig then
		local keep = {} for i, w in ipairs(ws) do local po = w:GetPhysicsObject() keep[i] = po.GetMass po.GetMass = function() return keep[i](po) * 0.5 end end
		local light = SS.Plan(b, ws, cfg)
		ok(light.stepQ <= LIMIT, "lighter wheels: worked out again, inside the step limit")
		if light.tailored then for _, st in ipairs(light.stations) do ok(st.damping <= SSMath.wheelDamping(0, st.wheelMass, 1 / 66) / 0.3, "and no wheel gets more damping than it can take") end end
		for i, w in ipairs(ws) do w:GetPhysicsObject().GetMass = keep[i] end
		-- a built vehicle settles: its wheels stand up to a few units from where they were tested
		for _, w in ipairs(ws) do w.Constraints[#w.Constraints + 1] = { Type = "Elastic", Ent1 = w, Ent2 = b } end
		local old, up = b.WorldToLocal, p.up
		b.WorldToLocal = function(s, v) local r = old(s, v) for i, w in ipairs(ws) do if (p.stations[i].centerL - r):Length() < 1e-6 then return r + up * 5 end end return r end
		local s = SS.Plan(b, ws, cfg) ok(s.tailored and (s.stations[1].centerL - p.stations[1].centerL):Length() < 1e-6, "a settled vehicle keeps its suspension, made from the tested places")
		b.WorldToLocal = old
		for _, w in ipairs(ws) do w.Constraints[#w.Constraints] = nil end
		-- what cannot be kept says why
		local function why(c, list) local x = SS.Plan(b, list or ws, with(cfg, c)) return not x.tailored and x.notes[1] or "used" end
		ok(why({ axles = 0 }):find("car wheels", 1, true), "car wheels: " .. why({ axles = 0 }))
		ok(why({ advanced = 1, manual = "override_constant", override_constant = 20000 }):find("a spring setting is open", 1, true), "a hand-set spring: " .. why({ advanced = 1, manual = "override_constant", override_constant = 20000 }))
		ok(why({}, { ws[1], ws[2], ws[4], ws[5] }):find("other wheels are picked", 1, true), "fewer wheels: " .. why({}, { ws[1], ws[2], ws[4], ws[5] }))
		ok(why({ advanced = 1, manual = "direction", flip_front = 1 }):find("front direction has changed", 1, true), "turned round: " .. why({ advanced = 1, manual = "direction", flip_front = 1 }))
		-- a record made up by someone else never breaks anything
		local good = b.EntityMods[MOD].s
		math.randomseed(9)
		for n = 1, 300 do
			local at = math.random(#good)
			local bad = n % 3 == 0 and good:sub(1, at) or good:sub(1, at - 1) .. ({ "9", "-", " ", ";", "e9", "nan", "" })[math.random(7)] .. good:sub(at + 1 + math.random(0, 3))
			local copy = setmetatable({ EntityMods = { [MOD] = { s = bad } } }, { __index = b }) copy.GetPhysicsObject = b.GetPhysicsObject
			local fine, x = pcall(SS.Plan, copy, ws, cfg)
			local sound = fine and x and x.stepQ == x.stepQ and x.stepQ <= LIMIT
			if sound and x.tailored then for _, st in ipairs(x.stations) do
				if not (st.constant > 0 and st.constant < 1e6 and st.damping >= 0 and st.preload > 0 and st.springL:Length() < 5000 and st.arms[1]:Length() < 5000) then sound = false end end end
			ok(sound, "a damaged record: " .. tostring(x and type(x) == "string" and x or x and x.stepQ))
		end
		for _, odd in ipairs({ { s = 5 }, { s = ("1 "):rep(40000) }, {}, "text" }) do modifiers[MOD](nil, setmetatable({}, { __index = b }), odd) checks = checks + 1 end
	end
	ok(SS.WantsTuning(SS.Plan(b, ws, with(cfg, { tune_mass = 1 })), with(cfg, { tune_mass = 1 })), "letting the tool set the wheel weight is worth another search")
end
ok(of > 1 or made >= 8, "most of the fleet gets its own suspension, got " .. made)
print(("test_tailor_fleet: %d of %d tailored, %d checks, %d failures"):format(made, #FLEET, checks, fails))
os.exit(fails == 0 and 0 or 1)
