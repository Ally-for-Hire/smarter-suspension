-- Headless check of the tool menu (run: luajit tests/test_stool_panel.lua from the repo root). Loads the stool's
-- client half with a recording stand-in for cl_fx.lua and checks both menus: simple (the default) is the preview, Build,
-- Firmness / Ride height / Travel angle and the wheel choice with one line of text; advanced shows every setting, and
-- the checkbox rebuilds the panel in place.
local Mo = dofile("lua/smarter_suspension/motion.lua")

local cv = { smarter_suspension_advanced = 0, smarter_suspension_show_labels = 1 }
GetConVar = function(n)
	return { GetBool = function() return (cv[n] or 0) ~= 0 end, GetFloat = function() return cv[n] or 0 end }
end
local callbacks = {}
cvars = { AddChangeCallback = function(name, fn) callbacks[name] = fn end }
SERVER, CLIENT = false, true
IsValid = function(x) return x ~= nil end
language = { Add = function() end }
net = { Receive = function() end }
notification = { AddLegacy = function() end }
TOOL = {}

local log -- every control the panel adds, in order: { kind, label, cvar, lo, hi, describe }
local function rec(kind) return function(_, label, cvar, lo, hi, dec, describe) log[#log + 1] = { kind, label, cvar, lo, hi, describe } end end
SmarterSuspensionFX = {
	Motion = Mo, Header = rec("header"), Section = rec("section"), Button = rec("button"), Check = rec("check"),
	Slider = rec("slider"), Note = rec("note"),
}
local panel = { ClearControls = function() log = {} end }
controlpanel = { Get = function(mode) return mode == "smarter_suspension" and panel or nil end }

dofile("lua/weapons/gmod_tool/stools/smarter_suspension.lua")

local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end

local function sliders()
	local out = {}
	for _, e in ipairs(log) do if e[1] == "slider" then out[#out + 1] = e end end
	return out
end

-- every setting the server reads exists as a client convar, including the two new ones
for _, k in ipairs({ "advanced", "firmness", "frequency", "ride_offset" }) do ok(TOOL.ClientConVar[k] ~= nil, "convar " .. k) end
ok(TOOL.ClientConVar.advanced == "0" and TOOL.ClientConVar.firmness == "50", "menu starts simple, balanced")

-- simple: show, don't tell. Three ride sliders (each describes itself live), one line of steps, no Hz anywhere
log = {}
TOOL.BuildCPanel(panel)
local simple = sliders()
ok(#simple == 3 and simple[1][3] == "smarter_suspension_firmness" and simple[2][3] == "smarter_suspension_ride_offset"
	and simple[3][3] == "smarter_suspension_travel_angle", "simple menu: exactly Firmness, Ride height, Travel angle")
local notes, buttons, displayBox = 0, 0, false
for _, e in ipairs(log) do
	if e[1] == "note" then notes = notes + 1 end
	if e[1] == "button" then buttons = buttons + 1 end
	if e[1] == "check" and e[3] == "smarter_suspension_sounds" then displayBox = true end
end
ok(notes <= 1, ("simple menu has at most one line of text: %d notes"):format(notes))
ok(buttons == 2 and not displayBox, "simple menu: Build and Remove only, no Display section")
ok(TOOL.ClientConVar.wheel_ratio == "0", "wheel mass ratio starts off (keeps the wheels' own masses)")
local hasBox = false
for _, e in ipairs(log) do
	if e[1] == "check" and e[3] == "smarter_suspension_advanced" then hasBox = true end
	ok(not (e[2] or ""):find("Hz"), "simple menu never says Hz: " .. tostring(e[2]))
end
ok(hasBox, "simple menu offers the advanced checkbox")
-- both menus: the Wheels choice (car 0 / tank 1 / linked 2) and an opening note that names the ball socket
local function wheelChoices()
	local got, said = {}, false
	for _, e in ipairs(log) do
		if e[1] == "check" and e[3] == "smarter_suspension_axles" then got[e[4]] = e[2] end
		if e[1] == "note" and (e[2] or ""):find("ball socket", 1, true) then said = true end
	end
	return got, said
end
local wc, said = wheelChoices()
ok(wc[0] and wc[1] and wc[2] and wc[0]:find("Car") and wc[2]:find("linked"), "simple menu: car, tank and linked choices")
ok(not said, "simple menu leaves the ball-socket explanation to the advanced menu")
ok(TOOL.ClientConVar.axles == "1", "wheels default: tank bearings")
-- the Firmness description is short, live and names the lean
local say = simple[1][6]
for v = 0, 100, 10 do
	local t = say(v)
	ok(#t <= 40 and t:find("leans"), ("firmness %d says %q"):format(v, t))
end

-- advanced: every ride and geometry setting, built by ticking the checkbox (callback rebuilds the same panel)
cv.smarter_suspension_advanced = 1
ok(callbacks.smarter_suspension_advanced ~= nil, "checkbox has a rebuild callback")
callbacks.smarter_suspension_advanced()
local adv = sliders()
local names = {}
for _, e in ipairs(adv) do names[e[3]:gsub("smarter_suspension_", "")] = true end
for _, k in ipairs({ "frequency", "damping_ratio", "rdamping", "bias", "travel_angle", "ride_offset", "arm_length", "wheel_ratio",
	"spring_length", "up_limit", "droop_limit", "override_constant", "override_damping", "override_preload" }) do
	ok(names[k], "advanced menu has " .. k)
end
ok(not names.firmness, "advanced menu drops Firmness")
wc, said = wheelChoices()
ok(wc[0] and wc[1] and wc[2] and said, "advanced menu: the same three wheel choices and the ball-socket note")
ok(#adv > #simple + 10, ("advanced has many more sliders: %d vs %d"):format(#adv, #simple))

print(("%d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
