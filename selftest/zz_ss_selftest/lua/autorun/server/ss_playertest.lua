-- First-time player test for Smarter Suspension (dedicated server only, needs data/ss_selftest/run_player.txt).
-- A bot holds the real tool gun and presses real keys (Shift, E, both mouse buttons, R): the engine traces and fires.
-- It follows the instructions, then makes the mistakes a new player makes. Every click records what it hit, every
-- message the tool sent back and the state behind the HUD, so the words can be compared with what happens.
-- A bot has no client: its settings are the tool's defaults, kept in a table here. Nothing is drawn.
-- Output: data/ss_selftest/player.json and "SS_PLAYER" log lines. About 6 minutes with the server start.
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

local heard, swaps = {}, {} -- everything the tool said; baseplate -> how far its swap moved it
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
	net.WriteString = function(s) if name == "SmarterSuspension_Notify" then said[#said + 1] = s heard[#heard + 1] = s end return str(s) end
	hook.Add("StartCommand", "ss_player", function(p, cmd)
		if p ~= bot then return end
		cmd:ClearMovement()
		cmd:SetButtons(buttons)
		cmd:SetViewAngles(aim)
	end)
end

-- every swap, watched tick by tick for two seconds
local function watchSwaps()
	SmarterSuspension.TailorTries = 25 -- a short search: this is about the journey, not the ride
	local swap = SmarterSuspension.Swap
	function SmarterSuspension.Swap(ply, plan, onBuilt, ...)
		local base = plan.base
		local w = { frozen = not base:GetPhysicsObject():IsMoveable(), z = base:GetPos().z, up = base:GetUp(), v = base:GetVelocity(), hop = 0, tilt = 0, speed = 0, ends = CurTime() + 2 }
		local id = "ss_swap_" .. base:EntIndex()
		hook.Add("Tick", id, function()
			if not IsValid(base) or CurTime() > w.ends then hook.Remove("Tick", id) return end
			w.hop = math.max(w.hop, math.abs(base:GetPos().z - w.z))
			w.tilt = math.max(w.tilt, math.deg(math.acos(math.min(1, base:GetUp():Dot(w.up)))))
			w.speed = math.max(w.speed, (base:GetVelocity() - w.v):Length())
		end)
		return swap(ply, plan, function(p, ...) w.plan = p swaps[base] = w return onBuilt(p, ...) end, ...)
	end
end

-- the longest tick from the first click on (loading the map is not ours): the background search must never hold the server up
local longest, last, timing = 0, nil, false
hook.Add("Tick", "ss_player_ticks", function()
	local t = SysTime()
	if last and timing then
		longest = math.max(longest, t - last)
		if t - last > 0.3 then log("long tick: %.2f s at %.1f s, during: %s", t - last, CurTime(), journey) end
	end
	last = t
end)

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
	duplicator.StoreEntityModifier(e, "mass", { Mass = mass }) -- as the Weight tool does: without it a dupe forgets the weight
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
	-- the player's tyres here are not spheres: they creep at up to 34 units/s on flat ground, on a plain Axis too
	check(h > l.lo and tilt < 3 and speed < 40 and math.abs(l.e:GetVelocity().z) < 5, "%s: stands %.1f above the ground, tilted %.2f deg, moving %.1f", l.name, h, tilt, speed)
end
local function has(step, text) return table.concat(step.said, " "):lower():find(text, 1, true) ~= nil end

local function story()
	bot:SetMoveType(MOVETYPE_NOCLIP)
	bot:Give("gmod_tool")
	bot:SelectWeapon("gmod_tool")
	wait(1)
	check(bot:GetActiveWeapon():GetClass() == "gmod_tool" and bot:GetActiveWeapon():GetMode() == MODE, "the bot holds the tool")
	timing = true
	local later = {}
	local function settle(name, e, g, lo) later[#later + 1] = { name = name, e = e, g = g, lo = lo or 5 } end

	journey = "follows the page"
	local e1, _, _, g1 = plate(80)
	onPlate("Shift + right click the plate", e1, IN_ATTACK2, IN_SPEED)
	local s = onPlate("E + right click", e1, IN_ATTACK2, IN_USE)
	check(has(s, "suspension built"), "following the page builds")
	check(has(s, "unfreeze"), "after building, the player is told to unfreeze the hull")
	local loose = 0
	for _, w in ipairs(SmarterSuspension.GeneratedWheels(e1)) do if w:GetPhysicsObject():IsMotionEnabled() then loose = loose + 1 end end
	check(loose == 0, "the made wheels are frozen too (%d are not)", loose)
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
	check(has(s, "suspension constraints") and not has(s, "removed 0 "), "remove finds and frees the built wheels from the plate alone")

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

	-- one press, then nothing: the tool tunes the vehicle in the background and swaps the result in
	journey = "own wheels, tuned in the background"
	local e8, x8, y8, g8 = plate(36)
	local w8 = wheelsFor(x8, y8, g8)
	clear(e8)
	onPlate("right click the plate", e8, IN_ATTACK2)
	s = press("Build button", "smarter_suspension_build", 0.8)
	check(has(s, "suspension built") and has(s, "in the background"), "the Build button builds and says the rest comes by itself")
	unfreezeAll(e8)
	settle("own wheels, tuned", e8, g8)
	journey = "made wheels, tuned in the background"
	SmarterSuspension.TailorTries = 100 -- long enough to stand on its wheels before it is ready
	local e9, _, _, g9 = plate(80)
	clear(e9)
	onPlate("Shift + right click the plate", e9, IN_ATTACK2, IN_SPEED)
	press("Build button", "smarter_suspension_build", 0.8)
	unfreezeAll(e9)
	settle("made wheels, tuned", e9, g9)
	local made = SmarterSuspension.GeneratedWheels(e9)
	local from = CurTime()
	for _ = 1, 420 do if swaps[e8] and swaps[e9] then break end wait(1) end -- the vehicles before these are tuned first
	log("both swapped after %.0f s", CurTime() - from)
	wait(3)
	for _, l in ipairs({ { "own wheels", e8 }, { "made wheels", e9 } }) do
		local w = swaps[l[2]]
		check(w ~= nil, "%s: swapped in by itself", l[1])
		if w then
			check(not w.frozen and w.hop < 1.5 and w.tilt < 1.5 and w.speed < 25, "%s: the swap moves the hull %.2f units, tilts it %.2f deg, changes its speed by %.1f units/s at most", l[1], w.hop, w.tilt, w.speed)
			log("%s: held springs %s, %d constraints", l[1], tostring(w.plan.stations[1].stop ~= nil), w.plan.created)
			check(w.plan.tailored ~= nil, "%s: with its own suspension", l[1])
		end
	end
	local kept = #made > 0
	for _, w in ipairs(made) do kept = kept and IsValid(w) end
	check(kept, "the %d made wheels are the same props after the swap", #made)
	for _, h in ipairs(heard) do log("heard: %s", h) end

	journey = "dupes the tuned vehicle"
	local e10, pasted -- AdvDupe2: the stock duplicator does not turn the bearings the way they were made
	if AdvDupe2 and AdvDupe2.duplicator and AdvDupe2.duplicator.Copy then
		local list, links = AdvDupe2.duplicator.Copy(bot, e8, {}, {}, e8:GetPos())
		pasted = AdvDupe2.duplicator.Paste(bot, table.Copy(list), table.Copy(links), e8:GetPos() + Vector(900, 0, 40), Angle(0, 0, 0), nil, true)
		for _, e in pairs(pasted) do
			if e:GetModel() == PLATE then e10 = e end
			local po = e:GetPhysicsObject()
			po:EnableMotion(true) po:Wake()
		end
	end
	check(IsValid(e10), "the paste has a baseplate")
	wait(4)
	if IsValid(e10) then
		measure({ name = "the pasted tuned vehicle", e = e10, g = g8, lo = 5 })
		check(math.abs((e10:GetPos().z - g8) - (e8:GetPos().z - g8)) < 1.5, "it stands as high as the one it was copied from: %.1f against %.1f", e10:GetPos().z - g8, e8:GetPos().z - g8)
		local own = {}
		for _, e in pairs(pasted) do if e ~= e10 then own[#own + 1] = e end end
		local p = SmarterSuspension.Plan(e10, own, { advanced = 0, firmness = 50, travel_angle = 10 })
		check(p and p.tailored and not SmarterSuspension.WantsTuning(p, { advanced = 0, firmness = 50 }), "and it is tuned already: nothing to search again")
	end

	journey = "undoes the tuned build"
	local list, mine = undo.GetTable()[bot:UniqueID()] or {}, nil
	for _, u in pairs(list) do
		for _, w in ipairs(made) do if table.HasValue(u.Entities or {}, w) then mine = u end end
	end
	check(mine ~= nil, "the made vehicle has its undo")
	if mine then
		undo.Do_Undo(mine)
		wait(0.5)
		local left = 0
		for _, w in ipairs(made) do if IsValid(w) then left = left + 1 end end
		check(left == 0 and #SmarterSuspension.GeneratedWheels(e9) == 0, "one undo takes back wheels and tuned suspension (%d wheels left)", left)
		for k, l in ipairs(later) do if l.e == e9 then table.remove(later, k) break end end
	end

	journey = "changes a setting on the standing vehicle"
	cv[MODE .. "_gen_wheels"] = 3
	clear(e1)
	for _, w in ipairs(SmarterSuspension.GeneratedWheels(e1)) do
		w:SetRenderMode(RENDERMODE_TRANSALPHA) w:SetColor(Color(200, 30, 30, 90)) w:SetMaterial("phoenix_storms/stripes")
	end
	e1:GetPhysicsObject():EnableMotion(false) -- three bigger wheels a side need more room under the hull
	bot:AddFrozenPhysicsObject(e1, e1:GetPhysicsObject())
	e1:SetPos(e1:GetPos() + Vector(0, 0, 40))
	onPlate("Shift + right click the plate", e1, IN_ATTACK2, IN_SPEED)
	s = onPlate("E + right click", e1, IN_ATTACK2, IN_USE)
	check(has(s, "suspension built: 6 wheels"), "a lifted vehicle rebuilds with the new wheel count")
	local alike, new = 0, SmarterSuspension.GeneratedWheels(e1)
	for _, w in ipairs(new) do
		local c = w:GetColor()
		if c.r == 200 and c.g == 30 and c.a == 90 and w:GetRenderMode() == RENDERMODE_TRANSALPHA and w:GetMaterial() == "phoenix_storms/stripes" then alike = alike + 1 end
	end
	check(#new == 6 and alike == 6, "%d of %d new wheels keep the colour, transparency and material of the old ones", alike, #new)
	unfreezeAll(e1)

	wait(5)
	for _, l in ipairs(later) do measure(l) end
	check(longest < 1.5, "the longest server tick was %.2f s", longest)
	journey = "takes it apart"
	s = onPlate("E + R", e1, IN_RELOAD, IN_USE)
	check(has(s, "removed 6"), "E + R takes the made wheels away")
end

hook.Add("InitPostEntity", "ss_player", function() timer.Simple(3, function()
	for _, e in ipairs(ents.FindByClass("prop_physics")) do e:Remove() end
	bot = player.CreateNextBot("ss_player_bot")
	for k, v in pairs(weapons.GetStored("gmod_tool").Tool[MODE].ClientConVar) do cv[MODE .. "_" .. k] = v end
	hookPlayer()
	watchSwaps()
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
