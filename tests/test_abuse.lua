-- Build and Remove are console commands a player can bind or script: they must be rate limited per player and Remove must
-- check ownership like Build does. Runs the real tool file with a minimal GMod stub (luajit tests/test_abuse.lua).
local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end

SERVER, CLIENT = true, false
FCVAR_ARCHIVE, FCVAR_NOTIFY = 128, 256
local now = 100
function CurTime() return now end
function CreateConVar(name) return { GetInt = function() return name == "smarter_suspension_access" and 0 or 24 end } end
util = { AddNetworkString = function() end }
local notes = {}
net = { Start = function() end, WriteString = function(s) notes[#notes + 1] = s end, WriteUInt = function() end,
	Send = function() end, Receive = function() end, WriteTable = function() end }
function IsValid(e) return e ~= nil and e ~= false end
CPPI = {}
local builds, removes = 0, 0
local generated = 0
SmarterSuspension = {
	Build = function() builds = builds + 1 return {} end,
	BuildGenerated = function() generated = generated + 1 return {} end,
	Remove = function() removes = removes + 1 return 4 end,
	FindBase = function(e) return e.root or e end,
	FindWheels = function(b) return b.wheels or {} end,
	GeneratedWheels = function() return {} end,
	Plan = function() end, PlanGenerated = function() end, -- nothing to tune
}
TOOL = { ClientConVar = {} }
local f = assert(loadfile(arg[1] or "lua/weapons/gmod_tool/stools/smarter_suspension.lua"))
local loaded, err = pcall(f)
if not loaded and not TOOL.SSRemove then error(err) end

local function ent(owner)
	return { IsPlayer = function() return false end, IsWorld = function() return false end, GetParent = function() end,
		CPPIGetOwner = function() return owner end }
end
local function tool(ply, owner)
	local t = setmetatable({ GetOwner = function() return ply end, GetClientNumber = function() return 0 end,
		GetClientInfo = function() return "" end }, { __index = TOOL })
	t.SSBase, t.SSList = ent(owner), { ent(owner), ent(owner) }
	return t
end

-- 20 builds in one tick: one gets through, and the player is told once, not 19 times
local alice, bob = {}, {}
local mine = tool(alice, alice)
for _ = 1, 20 do mine:SSBuild() end
ok(builds == 1, "20 build calls in one tick reached the build " .. builds .. " times")
ok(#notes == 1, "refused calls sent " .. #notes .. " notices in one tick")
-- Build and Remove share the limit
for _ = 1, 20 do mine:SSRemove() end
ok(removes == 0 and #notes == 1, ("remove right after a build ran %d times, %d notices"):format(removes, #notes))
now = now + 0.5
mine:SSBuild()
ok(builds == 2, "a build is allowed again after 0.5 s, builds " .. builds)
now = now + 0.5
mine:SSRemove()
ok(removes == 1, "your own suspension can be removed, removes " .. removes)

-- the limit is per player, not per server
local before = builds
tool(bob, bob):SSBuild()
ok(builds == before + 1, "another player is not blocked by the first one")

-- Remove on another player's props is refused like Build
now = now + 5
local theirs = tool(bob, alice)
removes, notes = 0, {}
ok(theirs:SSRemove() == false and removes == 0, "remove on another player's props ran " .. removes .. " times")
ok(notes[1] == "You do not own every selected prop.", "remove refusal says why: " .. tostring(notes[1]))


-- generated wheels only on Shift + right click: a plain pick of the baseplate waits for wheels picked by hand
IN_USE, IN_SPEED = 32, 131072
now = now + 5
local carol = {}
local function keys(held) carol.KeyDown = function(_, k) return held[k] == true end end
local gen = tool(carol, carol)
gen.SSList = {}
local plate = ent(carol)
keys({})
gen:RightClick({ Entity = plate })
local before2 = generated
gen:SSBuild()
ok(not gen.SSGen and generated == before2, "plain right click on the baseplate: Build does not generate wheels")
now = now + 1
keys({ [IN_SPEED] = true })
gen:RightClick({ Entity = plate })
keys({})
gen:SSBuild()
ok(gen.SSGen and generated == before2 + 1, "Shift + right click: Build makes the wheels")
gen:LeftClick({ Entity = ent(carol) })
ok(not gen.SSGen, "picking a wheel by hand leaves generated mode")
-- Remove with only a baseplate that has no wheels from this tool: says what to do instead of "Removed 0"
SmarterSuspension.GeneratedWheels, SmarterSuspension.CancelBuild = function() return {} end, function() end
now, notes = now + 5, {}
local bare = tool(carol, carol)
bare.SSList = {}
ok(bare:SSRemove() == false and notes[1]:find("Left click your wheels", 1, true), "remove with nothing to remove: " .. tostring(notes[1]))

-- What a new player does by mistake must be answered (seen in the game: selftest run_player.txt)
local dan, sent = {}, function(s) for _, n in ipairs(notes) do if n:find(s, 1, true) then return true end end return false end
dan.KeyDown = function(_, k) return dan.held == k end
local new = tool(dan, dan)
new.SSBase, new.SSList, notes = nil, {}, {}
new:LeftClick({ Entity = ent(dan) })
ok(sent("If that is the hull"), "left click with no baseplate: asks whether it is the hull")
notes = {}
new:LeftClick({ Entity = ent(dan) })
ok(#notes == 0, "the next wheels are picked without a word")
new:SSBuild()
ok(sent("Right click your vehicle first"), "build with wheels but no baseplate: names the first step")
notes, dan.held = {}, IN_SPEED
new:RightClick({ Entity = ent(dan) })
ok(sent("Your 2 picked wheels were let go"), "Shift + right click says the picked wheels were let go")
notes = {}
new:RightClick({ Entity = ent(dan) })
ok(not sent("let go"), "nothing to let go: nothing said about it")
local function part(moves) local e = ent(dan) e.GetPhysicsObject = function() return { IsMoveable = function() return moves end } end return e end
local function built(baseMoves, wheelMoves)
	now, notes = now + 5, {}
	new.SSBase = part(baseMoves)
	SmarterSuspension.BuildGenerated = function(_, _, _, done)
		done({ stations = { { wheel = part(wheelMoves) } }, created = 4, removed = 0, ticks = 1, wheelRatio = 0, warnings = {} })
		return {}
	end
	new:SSBuild()
	return sent("Unfreeze it")
end
ok(built(false, true), "built on a frozen hull: says how to unfreeze it")
ok(built(true, false), "built with frozen wheels: says how to unfreeze them")
ok(not built(true, true), "nothing frozen: no unfreeze hint")
-- two right clicks on any part of the vehicle: the first finds hull and wheels, the second builds
local eve = { KeyDown = function() return false end }
local two = tool(eve, eve)
two.SSBase, two.SSList = nil, {}
local hullE, armour = ent(eve), ent(eve)
hullE.wheels, armour.root = { ent(eve), ent(eve), ent(eve), ent(eve) }, hullE
now, notes, before = now + 5, {}, builds
two:RightClick({ Entity = armour })
ok(two.SSBase == hullE and #two:SSWheels() == 4 and builds == before, "first click on parented armour finds the hull and 4 wheels")
ok(sent("Found your 4 wheels"), "says what it found and what to do next")
two:RightClick({ Entity = armour })
ok(builds == before, "a double click does not build")
now = now + 1
two:RightClick({ Entity = hullE })
ok(builds == before + 1, "the second click builds")
local other = ent(eve)
now, notes = now + 1, {}
two:RightClick({ Entity = other })
ok(two.SSBase == other and #two:SSWheels() == 0 and sent("No wheels found"), "another vehicle: the found wheels are not dragged along")
local foreign = ent(eve) foreign.root = ent(alice)
two:RightClick({ Entity = foreign })
ok(two.SSBase == other, "a part of someone else's vehicle picks nothing")
print(("abuse test: %d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
