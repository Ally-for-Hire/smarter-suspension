-- First-time player test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_player.txt).
-- A bot holds the real tool gun and presses real keys (Shift, E, both mouse buttons, R): the engine traces and fires.
-- It follows the instructions, then makes the mistakes a new player makes. Every click records what it hit, every
-- message the tool sent back and the state behind the HUD, so the words can be compared with what happens.
-- A bot has no client: its settings are the tool's defaults, kept in a table here. Nothing is drawn.
-- Output: data/ss_selftest/player.json and "SS_PLAYER" log lines. Under 5 minutes with the server start.
if not (game.IsDedicated() and file.Exists("ss_selftest/run_player.txt", "DATA")) then return end
local Shape = include("smarter_suspension/wheel_shape.lua")
local function log(fmt, ...) print("SS_PLAYER " .. string.format(fmt, ...)) end

local MODE, TYRE, PLATE = "smarter_suspension", "models/props_phx/smallwheel.mdl", "models/hunter/plates/plate2x4.mdl"
local out = { pass = true, checks = {}, steps = {} }
local function check(cond, fmt, ...)
	local msg = string.format(fmt, ...)
	log("%s %s", cond and "PASS" or "FAIL", msg)
	out.checks[#out.checks + 1] = { pass = cond and true or false, msg = msg }
	if not cond then out.pass = false end
end

local bot, buttons, aim, cv, said, journey = nil, 0, Angle(), { gmod_toolmode = MODE }, {}, ""

local function hookPlayer()
	local meta = FindMetaTable("Player")
	local info, num, con = meta.GetInfo, meta.GetInfoNum, meta.ConCommand
	function meta:GetInfo(k) if self == bot then return tostring(cv[k] or "") end return info(self, k) end
	function meta:GetInfoNum(k, d) if self == bot then return tonumber(cv[k]) or d end return num(self, k, d) end
	function meta:ConCommand(s)
		if self ~= bot then return con(self, s) end
		local k, v = s:match('^(%S+) "(.*)"$')
		if k then cv[k] = v end
	end
	local start, str, name = net.Start, net.WriteString, nil
	net.Start = function(n, ...) name = n return start(n, ...) end
	net.WriteString = function(s) if name == "SmarterSuspension_Notify" then said[#said + 1] = s end return str(s) end
	hook.Add("StartCommand", "ss_player", function(p, cmd)
		if p ~= bot then return end
		cmd:ClearMovement()
		cmd:SetButtons(buttons)
		cmd:SetViewAngles(aim)
	end)
end

local wait = coroutine.yield -- seconds
local function tool() return bot:GetTool(MODE) end

-- stand at "from", look at "at", hold the modifier, click, let go
local function click(what, from, at, button, held)
	said = {}
	aim = (at - from):Angle()
	bot:SetPos(from - bot:GetViewOffset())
	bot:SetEyeAngles(aim)
	buttons = held or 0
	wait(0.1)
	local hit = bot:GetEyeTrace().Entity
	buttons = bit.bor(held or 0, button)
	wait(0.06)
	buttons = held or 0
	wait(0.1)
	buttons = 0
	wait(0.55) -- past the tool's one build per half second
	local v = tool():SSView()
	local step = { journey = journey, did = what, hit = IsValid(hit) and hit:GetModel() or "world", said = said,
		view = { base = v.base, wheels = #v.wheels, error = v.error, warnings = v.warnings, gen = v.gen ~= nil,
			stations = v.stations and #v.stations or 0, mass = v.mass } }
	out.steps[#out.steps + 1] = step
	log("[%s] %s | hit %s | base %d wheels %d gen %s | said: %s%s", journey, what, step.hit, v.base, #v.wheels, tostring(v.gen ~= nil),
		#said > 0 and table.concat(said, " // ") or "(nothing)", v.error and (" | HUD error: " .. v.error) or "")
	return step
end
local function press(what, cmd, seconds) -- a menu button
	said = {}
	concommand.Run(bot, cmd, {}, "")
	wait(seconds or 0.6)
	local v = tool():SSView()
	out.steps[#out.steps + 1] = { journey = journey, did = what, said = said, view = { base = v.base, wheels = #v.wheels, error = v.error,
		warnings = v.warnings, gen = v.gen ~= nil, stations = v.stations and #v.stations or 0, mass = v.mass } }
	log("[%s] %s | said: %s", journey, what, #said > 0 and table.concat(said, " // ") or "(nothing)")
	return out.steps[#out.steps]
end

local function prop(model, pos, ang, mass)
	local e = ents.Create("prop_physics")
	e:SetModel(model) e:SetPos(pos) e:SetAngles(ang) e:Spawn() e:Activate()
	e:SetCreator(bot)
	e:GetPhysicsObject():SetMass(mass)
	e:GetPhysicsObject():EnableMotion(false)
	bot:AddFrozenPhysicsObject(e, e:GetPhysicsObject())
	return e
end
local lane = 0
local function plate(up)
	lane = lane + 1
	local x, y = -7200, 7000 - (lane - 1) * 700
	local g = util.TraceLine({ start = Vector(x, y, 8000), endpos = Vector(x, y, -16000), mask = MASK_SOLID_BRUSHONLY }).HitPos.z
	local e = prop(PLATE, Vector(x, y, g + up), Angle(0, 90, 0), 1000)
	return e, x, y, g
end
local function wheelsFor(x, y, g)
	local probe = ents.Create("prop_physics")
	probe:SetModel(TYRE)
	local mn, mx = probe:OBBMins(), probe:OBBMaxs()
	probe:Remove()
	local wheelAng = Angle(Shape.turnFor(Shape.axleOf(mn, mx)))
	local r = math.max(mx.x - mn.x, mx.y - mn.y, mx.z - mn.z) / 2
	local list = {}
	for side = -1, 1, 2 do for i = -1, 1 do list[#list + 1] = prop(TYRE, Vector(x + i * 70, y + side * 64, g + r + 0.1), wheelAng, 60) end end
	return list
end
local function above(e) return e:GetPos() + Vector(-60, 0, 110) end
local function onPlate(what, e, button, held) return click(what, above(e), e:GetPos(), button, held) end
local function onWheel(what, w, e, button)
	local side = w:GetPos().y > e:GetPos().y and 1 or -1
	return click(what, w:GetPos() + Vector(0, side * 100, 15), w:GetPos(), button)
end
local function clear(e) return onPlate("R (clear)", e, IN_RELOAD) end
local function unfreezeAll(e) -- R with the physgun in hand, looking at the plate
	bot:SetPos(above(e) - bot:GetViewOffset())
	aim = (e:GetPos() - above(e)):Angle()
	bot:SetEyeAngles(aim)
	wait(0.1)
	return bot:PhysgunUnfreeze()
end
local function stands(e, g)
	local bottom = e:GetPos().z - 1.75 - g
	local tilt = math.deg(math.acos(math.min(1, e:GetUp():Dot(Vector(0, 0, 1)))))
	return bottom, tilt, e:GetVelocity():Length()
end
local function measure(l)
	local h, tilt, speed = stands(l.e, l.g)
	check(h > l.lo and tilt < 3 and speed < 5, "%s: stands %.1f above the ground, tilted %.2f deg, moving %.1f", l.name, h, tilt, speed)
end
local function has(step, text) return table.concat(step.said, " "):lower():find(text, 1, true) ~= nil end

local function story()
	bot:SetMoveType(MOVETYPE_NOCLIP)
	bot:Give("gmod_tool")
	bot:SelectWeapon("gmod_tool")
	wait(1)
	check(bot:GetActiveWeapon():GetClass() == "gmod_tool" and bot:GetActiveWeapon():GetMode() == MODE, "the bot holds the tool")
	local later = {}
	local function settle(name, e, g, lo) later[#later + 1] = { name = name, e = e, g = g, lo = lo or 5 } end

	journey = "follows the page"
	local e1, _, _, g1 = plate(80)
	onPlate("Shift + right click the plate", e1, IN_ATTACK2, IN_SPEED)
	local s = onPlate("E + right click", e1, IN_ATTACK2, IN_USE)
	check(has(s, "suspension built"), "following the page builds")
	check(has(s, "unfreeze"), "after building, the player is told to unfreeze the hull")
	check(unfreezeAll(e1) > 0, "R with the physgun frees it")
	settle("follows the page", e1, g1)

	journey = "forgets Shift"
	local e2, _, _, g2 = plate(80)
	clear(e2)
	onPlate("right click the plate", e2, IN_ATTACK2)
	s = onPlate("E + right click", e2, IN_ATTACK2, IN_USE)
	check(has(s, "shift + right click"), "without Shift: told to use it")
	onPlate("Shift + right click the plate", e2, IN_ATTACK2, IN_SPEED)
	s = onPlate("E + right click", e2, IN_ATTACK2, IN_USE)
	check(has(s, "suspension built"), "then it builds")
	unfreezeAll(e2)
	settle("forgets Shift", e2, g2)

	journey = "plate lying on the ground"
	local e3, _, _, g3 = plate(2)
	clear(e3)
	onPlate("Shift + right click the plate", e3, IN_ATTACK2, IN_SPEED)
	s = onPlate("E + right click", e3, IN_ATTACK2, IN_USE)
	check(has(s, "lift"), "on the ground: told to lift the hull")
	e3:SetPos(e3:GetPos() + Vector(0, 0, 80))
	s = onPlate("lifts it, E + right click", e3, IN_ATTACK2, IN_USE)
	check(has(s, "suspension built"), "lifted, it builds")
	unfreezeAll(e3)
	settle("plate lying on the ground", e3, g3)

	journey = "builds with nothing picked"
	local e4 = plate(80)
	clear(e4)
	s = onPlate("E + right click", e4, IN_ATTACK2, IN_USE)
	check(has(s, "right click your vehicle first"), "nothing picked: told to pick the baseplate")

	journey = "left clicks the plate first"
	clear(e4)
	s = onPlate("left click the plate", e4, IN_ATTACK)
	check(#s.said > 0, "left click on the hull with no baseplate: the tool says something")
	s = onPlate("E + right click", e4, IN_ATTACK2, IN_USE)
	check(has(s, "right click your vehicle first"), "then told how to pick the baseplate")

	journey = "one wheel only"
	local e5, x5, y5, g5 = plate(36)
	local w5 = wheelsFor(x5, y5, g5)
	clear(e5)
	for i = 2, 6 do w5[i]:SetPos(w5[i]:GetPos() + Vector(0, 0, 2000)) end -- out of reach: only one to find
	s = onPlate("right click the plate", e5, IN_ATTACK2)
	check(has(s, "no wheels found"), "one wheel: told how to get wheels")
	onWheel("left click a wheel", w5[1], e5, IN_ATTACK)
	s = onPlate("E + right click", e5, IN_ATTACK2, IN_USE)
	check(has(s, "two wheels"), "one wheel: told to pick another")
	for i = 2, 6 do w5[i]:SetPos(w5[i]:GetPos() - Vector(0, 0, 2000)) end

	journey = "own wheels"
	clear(e5)
	s = onPlate("right click the plate", e5, IN_ATTACK2)
	check(has(s, "found your 6 wheels"), "finds the player's own wheels")
	wait(0.5)
	s = onPlate("right click it again", e5, IN_ATTACK2)
	check(has(s, "suspension built: 6 wheels"), "own wheels build on the second click")
	e5:GetPhysicsObject():EnableMotion(true) -- grabs only the plate with the physgun and lets go
	e5:GetPhysicsObject():Wake()
	wait(0.2)
	local held = 0
	for _, w in ipairs(w5) do if not w:GetPhysicsObject():IsMoveable() then held = held + 1 end end
	check(held == 0 or has(s, "unfreeze"), "after grabbing only the plate, %d of 6 wheels are still frozen", held)
	log("R with the physgun then frees %d more", unfreezeAll(e5))
	wait(5) -- measured now: the next journey takes this suspension off again
	measure({ name = "own wheels", e = e5, g = g5, lo = 5 })

	journey = "removes with only the plate picked"
	clear(e5)
	onPlate("right click the plate", e5, IN_ATTACK2)
	s = onPlate("E + R", e5, IN_RELOAD, IN_USE)
	check(has(s, "removed 30 suspension"), "remove finds and frees the built wheels from the plate alone")

	journey = "picks wheels, then Shift clicks the plate"
	local e6, x6, y6, g6 = plate(36)
	local w6 = wheelsFor(x6, y6, g6)
	clear(e6)
	for i = 1, 6 do onWheel("left click wheel " .. i, w6[i], e6, IN_ATTACK) end
	s = onPlate("Shift + right click the plate", e6, IN_ATTACK2, IN_SPEED)
	check(has(s, "let go"), "the tool says what happened to the wheels picked by hand")

	journey = "right clicks parented armour"
	local e7 = plate(80)
	local a7 = prop("models/hunter/plates/plate2x2.mdl", e7:GetPos() + Vector(0, 0, 20), Angle(), 50)
	a7:SetParent(e7)
	clear(e7)
	s = click("Shift + right click the armour", a7:GetPos() + Vector(-60, 0, 110), a7:GetPos(), IN_ATTACK2, IN_SPEED)
	check(has(s, "makes these wheels"), "parented armour: the baseplate under it is picked")

	journey = "optimize, then build"
	local e8, _, _, g8 = plate(80)
	clear(e8)
	s = press("Optimize button, nothing picked", "smarter_suspension_optimize")
	check(has(s, "right click"), "optimize with nothing picked: told what to do")
	onPlate("right click the plate", e8, IN_ATTACK2)
	s = press("Optimize button", "smarter_suspension_optimize", 1.5)
	check(has(s, "optimized"), "optimize works from a plain right click")
	s = press("Build button", "smarter_suspension_build", 0.8)
	check(has(s, "suspension built"), "the Build button builds")
	unfreezeAll(e8)
	settle("optimize, then build", e8, g8)

	journey = "changes a setting on the standing vehicle"
	cv[MODE .. "_gen_wheels"] = 3
	clear(e1)
	onPlate("Shift + right click the plate", e1, IN_ATTACK2, IN_SPEED)
	s = onPlate("E + right click", e1, IN_ATTACK2, IN_USE)
	check(has(s, "suspension built: 6 wheels"), "a standing vehicle rebuilds with the new wheel count")

	wait(5)
	for _, l in ipairs(later) do measure(l) end
	journey = "takes it apart"
	s = onPlate("E + R", e1, IN_RELOAD, IN_USE)
	check(has(s, "removed 6"), "E + R takes the made wheels away")
end

hook.Add("InitPostEntity", "ss_player", function() timer.Simple(3, function()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	bot = player.CreateNextBot("ss_player_bot")
	for k, v in pairs(weapons.GetStored("gmod_tool").Tool[MODE].ClientConVar) do cv[MODE .. "_" .. k] = v end
	hookPlayer()
	local co, due = coroutine.create(story), CurTime() + 1
	hook.Add("Tick", "ss_player", function()
		if CurTime() < due then return end
		local okRun, t = coroutine.resume(co)
		if okRun and coroutine.status(co) ~= "dead" then due = CurTime() + (t or 0) return end
		hook.Remove("Tick", "ss_player")
		if not okRun then check(false, "the test stopped: %s", tostring(t)) end
		log("RESULT %s", out.pass and "PASS" or "FAIL")
		file.Write("ss_selftest/player.json", util.TableToJSON(out, true))
	end)
end) end)
