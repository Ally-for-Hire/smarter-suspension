-- Checks the server wheel cap (smarter_suspension_max_wheels) on the real tool file with a minimal GMod stub.
-- luajit tests/test_wheel_cap.lua
SERVER, CLIENT = true, false
FCVAR_ARCHIVE, FCVAR_NOTIFY = 128, 256
local cap = 2
local made
function CreateConVar(name, def, flags, help, lo, hi)
	if name == "smarter_suspension_access" then return { GetInt = function() return 0 end } end
	made = { name = name, def = def, lo = lo, hi = hi }
	return { GetInt = function() return cap end } end
util = { AddNetworkString = function() end }
local notes = {}
net = { Start = function() end, WriteString = function(s) notes[#notes + 1] = s end, WriteUInt = function() end,
	Send = function() end, Receive = function() end, WriteTable = function() end }
function IsValid(e) return e ~= nil and e ~= false and (type(e) ~= "table" or not e.invalid) end
local function ent() return { IsPlayer = function() return false end, IsWorld = function() return false end,
	GetParent = function() end } end
CPPI = nil
TOOL = { ClientConVar = {} }
local f = assert(loadfile(arg[1] or "lua/weapons/gmod_tool/stools/smarter_suspension.lua"))
local ok, err = pcall(f)
if not ok and not TOOL.LeftClick then error(err) end
assert(made and made.name == "smarter_suspension_max_wheels" and made.def == "24", "cvar not created")
local t = setmetatable({ GetOwner = function() return {} end }, { __index = TOOL })
assert(t:LeftClick({ Entity = ent() }) == true)
assert(t:LeftClick({ Entity = ent() }) == true)
assert(t:LeftClick({ Entity = ent() }) == false, "third wheel should be refused")
assert(#t.SSList == 2 and notes[#notes]:find("at most 2 wheels"), "no notice")
cap = 0
assert(t:LeftClick({ Entity = ent() }) == true and #t.SSList == 3, "0 should mean no limit")
print("cap test ok: cvar " .. made.name .. " default " .. made.def .. ", 3rd wheel refused at cap 2, unlimited at 0")
