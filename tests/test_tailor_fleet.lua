-- SS.Tailor and the plan it leaves behind, on the fifteen odd builds of test_any_vehicle.lua: luajit tests/test_tailor_fleet.lua
local src = io.open("tests/test_any_vehicle.lua"):read("*a")
local cut = src:find("local Mo = dofile", 1, true)
assert(loadstring(src:sub(1, cut - 1)))() -- its stand-in entities and FLEET
local fails, checks = 0, 0
local function ok(c, m) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. m) end end
SS.TailorTries = tonumber(arg and arg[1]) or 250
local made, seen = 0, {}
for _, f in ipairs(FLEET) do
	local name, b, ws = f[1], f[2], f[3]
	local cfg = { advanced = 0, firmness = 50, axles = 1, travel_angle = 10, tune_mass = 1 }
	math.randomseed(5)
	local t0 = os.clock()
	local before = SS.Plan(b, ws, cfg)
	local fig, why = SS.Tailor(b, ws, cfg)
	local p = SS.Plan(b, ws, cfg)
	ok(p, name .. ": still plans")
	if not fig then
		print(("%-17s ordinary springs: %s"):format(name, tostring(why)))
		ok(type(why) == "string" and not p.tailored and math.abs(p.stations[1].constant - before.stations[1].constant) < 1e-9, name .. ": unsuited, so nothing changes")
	else
		made = made + 1
		print(("%-17s %4.1f s  hull turns %5.1f deg/s, ordinary %5.1f | lean %.1f / %.1f | step %.2f | %d constraints | wheels %.0f kg"):format(name, os.clock() - t0, fig.rate, fig.plain or -1,
			fig.leanSide, fig.leanFore, fig.step, fig.constraints, p.stations[1].wheelMass))
		ok(p.tailored and p.stations[1].arms, name .. ": the plan uses it")
		local W, mx, my = balance(p)
		ok(math.abs(W - 1) < 1e-3 and math.abs(mx) < 0.05 and math.abs(my) < 0.05, name .. ": carries the weight exactly where it is")
		ok(#p.warnings <= #before.warnings, name .. ": adds no warning (" .. tostring(p.warnings[1]) .. ")")
		local soft = SS.Plan(b, ws, { advanced = 0, firmness = 20, axles = 1, travel_angle = 10 })
		ok(not soft.tailored and not soft.stations[1].arms, name .. ": moving a slider hands back the ordinary springs")
		local key = ("%.1f %.1f %.1f"):format(p.stations[1].springL.x, p.stations[1].springL.z, p.stations[1].constant) ok(not seen[key], name .. ": its own suspension") seen[key] = true
		SS.ForgetTailor(b) ok(not SS.Plan(b, ws, cfg).tailored, name .. ": can be forgotten")
	end
end
do -- by default the player's wheels keep their weight
	local b, ws = FLEET[3][2], FLEET[3][3] math.randomseed(5)
	local cfg = { advanced = 0, firmness = 50, axles = 1, travel_angle = 10 }
	local fig, why = SS.Tailor(b, ws, cfg) local p, kept = SS.Plan(b, ws, cfg), true
	for i, st in ipairs(p.stations) do if st.wheelMass ~= ws[i]:GetPhysicsObject():GetMass() then kept = false end end
	print("own weights kept: " .. (fig and ("%.1f against %.1f"):format(fig.rate, fig.plain or -1) or why)) ok(kept and not p.setWheelMass, "wheels keep their weight by default")
	local r = SS.Optimize(b, ws, cfg) ok(r.set.wheel_ratio == 0, "and Optimize leaves the Wheel mass slider alone")
end
ok(made >= 8, "most of the fleet gets its own suspension, got " .. made)
print(("test_tailor_fleet: %d of %d tailored, %d checks, %d failures"):format(made, #FLEET, checks, fails))
os.exit(fails == 0 and 0 or 1)
