-- Build and Remove are console commands a player can bind or script: they must be rate limited per player and Remove must
-- check ownership like Build does. Runs the real tool file with a minimal GMod stub (luajit tests/test_abuse.lua).
local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end

SERVER, CLIENT = true, false
FCVAR_ARCHIVE, FCVAR_NOTIFY = 128, 256
local now = 100
function CurTime() return now end
function CreateConVar() return { GetInt = function() return 24 end } end
util = { AddNetworkString = function() end }
local notes = {}
net = { Start = function() end, WriteString = function(s) notes[#notes + 1] = s end, WriteUInt = function() end,
	Send = function() end, Receive = function() end, WriteTable = function() end }
function IsValid(e) return e ~= nil and e ~= false end
CPPI = {}
local builds, removes = 0, 0
SmarterSuspension = {
	Build = function() builds = builds + 1 return {} end,
	Remove = function() removes = removes + 1 return 4 end,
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

print(("abuse test: %d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
