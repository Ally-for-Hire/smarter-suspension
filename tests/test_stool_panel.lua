-- Headless check of the tool menu (run: luajit tests/test_stool_panel.lua from the repo root). Loads the stool's
-- client half with a recording stand-in for cl_fx.lua and checks both menus. Simple (the default): the preview, Build,
-- Firmness / Ride height / Travel angle, the wheel choice and the Wheel mass slider. Advanced: the same plus a dropdown for every setting the
-- server can work out (sv_core.lua SS.Knobs), automatic until opened. Neither menu has text blocks: every control
-- explains itself in a hover tooltip.
local Mo = dofile("lua/smarter_suspension/motion.lua")

local cv = { smarter_suspension_advanced = 0, smarter_suspension_show_labels = 1, smarter_suspension_manual = "" }
GetConVar = function(n)
	return { GetBool = function() return (tonumber(cv[n]) or 0) ~= 0 end, GetFloat = function() return tonumber(cv[n]) or 0 end,
		GetString = function() return tostring(cv[n] or "") end }
end
RunConsoleCommand = function(n, v) cv[n] = v end
RealTime = function() return 100 end
local callbacks, commands = {}, {}
cvars = { AddChangeCallback = function(name, fn) callbacks[name] = fn end }
concommand = { Add = function(name, fn) commands[name] = fn end }
SERVER, CLIENT = false, true
IsValid = function(x) return x ~= nil end
language = { Add = function() end }
net = { Receive = function() end }
notification = { AddLegacy = function() end }
TOOL = {}

local log -- every control the panel adds, in order: { kind, label, cvar, lo, hi, describe, panel = fake panel }
local function rec(kind)
	return function(_, label, cvar, lo, hi, dec, describe)
		if type(label) == "function" then label = label() end -- a button that says how far it is
		local p = { SetTooltip = function(self, t) self.tip = t end, SetKids = function(self, k) self.kids = k end }
		log[#log + 1] = { kind, label, cvar, lo, hi, describe, panel = p }
		return p
	end
end
SmarterSuspensionFX = {
	Motion = Mo, Header = rec("header"), Section = rec("section"), Button = rec("button"), Check = rec("check"),
	Slider = rec("slider"), Knob = rec("knob"),
}
-- like the game's ControlPanel: it is "initialized" once the game has filled it (spawnmenu.ActivateTool)
local panel = { init = false, ClearControls = function() log = {} end, GetInitialized = function(self) return self.init end }
controlpanel = { Get = function(mode) return mode == "smarter_suspension" and panel or nil end }

dofile("lua/weapons/gmod_tool/stools/smarter_suspension.lua")

local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end
local function of(kind)
	local out = {}
	for _, e in ipairs(log) do if e[1] == kind then out[#out + 1] = e end end
	return out
end
local function allTipped(menu)
	for _, e in ipairs(log) do
		if e[1] ~= "header" and e[1] ~= "section" then
			ok(type(e.panel.tip) == "string" and #e.panel.tip > 10, ("%s: %s %q has a hover tooltip"):format(menu, e[1], e[2] or ""))
		end
	end
end

ok(TOOL.ClientConVar.advanced == "0" and TOOL.ClientConVar.firmness == "50", "menu starts simple, balanced")
ok(TOOL.ClientConVar.manual == "", "every advanced dropdown starts closed (automatic)")
ok(TOOL.ClientConVar.wheel_ratio == "0", "wheel mass ratio starts off (keeps the wheels' own masses)")

-- simple
log = {}
-- the game opens the tool: it fills an empty panel once and marks it initialized
panel.init = true
TOOL.BuildCPanel(panel)
local simple = of("slider")
ok(#simple == 9 and simple[2][3] == "smarter_suspension_ride_reverse", "simple menu: the reverse dial stands under Firmness")
-- after Optimize they show how the suspension they pick rides
local firm, back = simple[1][6], simple[2][6]
ok(back(50) == "Used once you press Optimize" and firm(50):find("^Balanced"), "before Optimize: the reverse dial says it does nothing yet, Firmness speaks for ordinary springs")
SmarterSuspensionFX.view = { kept = true }
ok(back(0) == "Ordinary springs suit this vehicle", "and when Optimize kept ordinary springs")
SmarterSuspensionFX.view = { feel = { 12.4, 17.5, 1.8, 1.2, 1.8, 31.5 }, weighs = true, stations = { { wm = 40 } } }
ok(firm(50) == "Leans 1.8\194\176, shakes 12\194\176/s (was 32)", "Firmness shows lean, shake and what ordinary springs would do: " .. firm(50))
ok(back(50) == "Reverse 18\194\176/s, forward 12\194\176/s", "the reverse dial shows both ways: " .. back(50))
ok(simple[4][6](10) == "Set by the optimized suspension" and simple[5][6](0) == "Optimize chose 40 kg each", "Travel angle and Wheel mass say what Optimize set")
ok(#firm(50) <= 40 and #back(50) <= 40, "these fit the slider")
SmarterSuspensionFX.view = nil
table.remove(simple, 2)
ok(#simple == 8 and simple[1][3] == "smarter_suspension_firmness" and simple[2][3] == "smarter_suspension_ride_offset"
	and simple[3][3] == "smarter_suspension_travel_angle" and simple[4][3] == "smarter_suspension_wheel_ratio"
	and simple[5][3] == "smarter_suspension_gen_length" and simple[6][3] == "smarter_suspension_gen_wheels"
	and simple[7][3] == "smarter_suspension_gen_diameter" and simple[8][3] == "smarter_suspension_gen_height",
	"simple menu: Firmness, Ride height, Travel angle, Wheel mass, then Track length, Wheels per side, Wheel size, Hull height")
-- the Optimize button says how far it is while a search runs
ok(of("button")[2][2] == "Optimize suspension for baseplate", "at rest it says what it does")
SmarterSuspensionFX.search = { share = 0.42, at = 99 }
TOOL.BuildCPanel(panel)
ok(of("button")[2][2] == "Optimizing 42%: press to finish now", "while it works it says how far it is: " .. of("button")[2][2])
SmarterSuspensionFX.search = { share = 0.42, at = 90 } -- the server went quiet
TOOL.BuildCPanel(panel)
ok(of("button")[2][2] == "Optimize suspension for baseplate", "a search that went quiet is not shown for ever")
SmarterSuspensionFX.search = nil
-- the generated-wheel sliders say what 0 (automatic) chose, from the server's plan of the picked hull
SmarterSuspensionFX.view = { gen = { n = 5, d = 48, w = 17, height = 29, row = 170, match = 0.909 } }
ok(simple[5][6](0) == "Auto: 170 long, under the weight" and simple[6][6](0) == "Auto: 5 a side, 91% like a track"
	and simple[7][6](0) == "Auto: 48 across" and simple[8][6](0) == "Auto: hull 29 above ground",
	"automatic generated-wheel sliders name the tool's choice")
ok(simple[5][6](300) == "Track 300 long on the ground" and simple[6][6](3) == "3 a side, 91% like a track" and simple[7][6](60) == "60 across",
	"set values say what they make")
SmarterSuspensionFX.view = nil
ok(simple[6][6](0) == "Auto: 5 when they fit" and simple[5][6](0) == "Auto: 85% of the hull, steady",
	"with no hull picked, automatic says how it will choose")
SmarterSuspensionFX.view = { wheels = { 1, 2 } }
ok(simple[5][6](300) == "Not used with your own wheels", "wheel sliders say when they do nothing")
SmarterSuspensionFX.view = { gen = {}, wheels = {}, stations = { { wm = 90 } } }
ok(simple[4][6](0) == "Auto: 90 kg each", "wheel mass at 0 names the mass the tool's own wheels get")
SmarterSuspensionFX.view = nil
ok(of("button")[1].panel.tip:find("Shift + right click", 1, true), "Build says how to have the wheels made")
ok(#of("note") == 0 and #of("knob") == 0, "simple menu: no text blocks, no dropdowns")
ok(#of("button") == 3 and of("button")[2][3] == "smarter_suspension_optimize", "simple menu: Build, Optimize and Remove")
local wc, hasBox, sockets = {}, false, false
for _, e in ipairs(log) do
	if e[1] == "check" and e[3] == "smarter_suspension_axles" then wc[e[4]] = e[2] end
	if e[1] == "check" and e[3] == "smarter_suspension_advanced" then hasBox = true end
	if e[1] == "check" and e[3] == "smarter_suspension_sounds" then ok(false, "simple menu has no Display section") end
	if (e.panel.tip or ""):find("ball socket", 1, true) then sockets = true end
	ok(not (e[2] or ""):find("Hz"), "simple menu never says Hz: " .. tostring(e[2]))
end
ok(wc[0] and wc[1] and wc[2] and wc[0]:find("Car") and wc[2]:find("linked"), "simple menu: car, tank and linked choices")
ok(sockets, "hovering Tank says it builds a ball socket")
ok(hasBox, "simple menu offers the advanced checkbox")
allTipped("simple")
for v = 0, 100, 10 do
	local t = simple[1][6](v)
	ok(#t <= 40 and t:find("leans"), ("firmness %d says %q"):format(v, t))
end

-- the Wheel mass slider warns about its own extremes while you drag
local wm = simple[4][6]
SmarterSuspensionFX.view = { mass = 1000, wheels = { 1, 2 } }
ok(wm(0):find("keeps your wheel masses") and wm(2):find("Sets each wheel") and wm(8):find("less damping") and wm(0.5):find("shoves"),
	"Wheel mass slider describes off, sweet spot, too light and too heavy")
SmarterSuspensionFX.view = nil
ok(#wm(8) <= 40 and #wm(0.5) <= 40, "Wheel mass descriptions fit the slider")

-- advanced: a dropdown for every knob the server knows, each with rows to show once opened
local knobs = {}
local src = io.open("lua/smarter_suspension/sv_core.lua"):read("*a")
for name in src:match("SS%.Knobs = (%b{})"):gmatch('{ "([%w_]+)"') do knobs[#knobs + 1] = name end
ok(#knobs >= 14, ("found the server's knobs: %d"):format(#knobs))
cv.smarter_suspension_advanced = 1
ok(callbacks.smarter_suspension_advanced ~= nil, "checkbox has a rebuild callback")
callbacks.smarter_suspension_advanced()
local menuKnobs = {}
for _, e in ipairs(of("knob")) do
	menuKnobs[e[2]] = e
	ok(e.panel.kids and #e.panel.kids >= 1, "dropdown " .. e[2] .. " has rows to show")
end
for _, name in ipairs(knobs) do ok(menuKnobs[name] ~= nil, "advanced menu has a dropdown for " .. name) end
ok(#of("knob") == #knobs, ("one dropdown per knob: %d vs %d"):format(#of("knob"), #knobs))
ok(#of("note") == 0, "advanced menu: no text blocks")
ok(menuKnobs.wheel_ratio == nil, "wheel mass is a plain slider, not a dropdown")
-- a slider under a dropdown header leaves its label blank: the header already names it
for _, e in ipairs(of("slider")) do
	local inKnob = false
	for _, k in ipairs(of("knob")) do for _, kid in ipairs(k.panel.kids or {}) do if kid == e.panel then inKnob = true end end end
	ok(inKnob == (e[2] == ""), "slider " .. e[3] .. (inKnob and " under a dropdown has no repeated label" or " outside dropdowns keeps its label"))
end
local names = {}
for _, e in ipairs(of("slider")) do names[e[3]:gsub("smarter_suspension_", "")] = true end
for _, k in ipairs({ "firmness", "frequency", "damping_ratio", "rdamping", "bias", "travel_angle", "ride_offset", "arm_length",
	"wheel_ratio", "spring_length", "up_limit", "droop_limit", "override_constant", "override_damping", "override_preload" }) do
	ok(names[k], "advanced menu has " .. k)
end
allTipped("advanced")

-- opening and closing dropdowns
commands.smarter_suspension_knob(nil, nil, { "frequency" })
commands.smarter_suspension_knob(nil, nil, { "bias" })
ok(cv.smarter_suspension_manual == "frequency bias", "opening two dropdowns lists both: " .. cv.smarter_suspension_manual)
commands.smarter_suspension_knob(nil, nil, { "frequency" })
ok(cv.smarter_suspension_manual == "bias", "closing one leaves the other: " .. cv.smarter_suspension_manual)

-- One menu, never two stacked: the game fills a tool's panel once; our rebuild callback must not fill a panel the game has
-- not filled yet (the game would then fill it again on top), and a second fill replaces the first.
panel.init = false
log = {}
cv.smarter_suspension_advanced = 1
callbacks.smarter_suspension_advanced()
ok(#log == 0, "changing the setting before the menu is first opened builds nothing (the game builds it on opening)")
panel.init = true
TOOL.BuildCPanel(panel)
TOOL.BuildCPanel(panel)
ok(#of("header") == 1, "building the same panel twice leaves one header, got " .. #of("header"))
ok(#of("button") == 3, "building the same panel twice leaves one Build, one Optimize and one Remove, got " .. #of("button"))
cv.smarter_suspension_advanced = 0
callbacks.smarter_suspension_advanced()
ok(#of("header") == 1 and #of("button") == 3, "ticking the box on an open menu replaces it, not adds to it")

print(("%d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
