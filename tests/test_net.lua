-- The preview is sent as fixed fields (no net.WriteTable): what the server writes, the client reads back unchanged.
-- Also checks who may use the tool (CAMI, smarter_suspension_access) and whose props (CPPI, else the creator).
-- Runs the real tool file twice, as server and as client, on a minimal GMod stub (luajit tests/test_net.lua).
local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end
local PATH = "lua/weapons/gmod_tool/stools/smarter_suspension.lua"

local function vec(x, y, z) return { x = x, y = y, z = z } end
Vector = vec
FCVAR_ARCHIVE, FCVAR_NOTIFY, IN_USE = 128, 256, 32
function IsValid(e) return e ~= nil and e ~= false end
function CurTime() return 0 end
local accessLevel = 0
function CreateConVar(name) return { GetInt = function() return name == "smarter_suspension_access" and accessLevel or 24 end } end
util = { AddNetworkString = function() end, TableToJSON = function() return tostring({}) end }

-- a net library that records every write and plays them back in order
local wire, rd, receivers, sent = {}, 0, {}, {}
local function W(v) wire[#wire + 1] = v end
local function R() rd = rd + 1 return wire[rd] end
net = {
	Start = function() wire, rd = {}, 0 end, Send = function() sent[#sent + 1] = wire end,
	Receive = function(name, fn) receivers[name] = fn end,
	WriteUInt = function(v, bits) assert(v >= 0 and v < 2 ^ bits and v % 1 == 0, "uint out of range") W(v) end,
	WriteDouble = function(v) assert(type(v) == "number", "double is " .. type(v)) W(v) end,
	WriteBool = function(v) W(v and true or false) end, WriteString = function(v) assert(type(v) == "string") W(v) end,
	ReadUInt = R, ReadDouble = R, ReadBool = R, ReadString = R,
	WriteTable = function() error("net.WriteTable used") end, ReadTable = function() error("net.ReadTable used") end,
}

-- server side
SERVER, CLIENT = true, false
TOOL = { ClientConVar = {} }
local f = assert(loadfile(PATH))
local loaded, err = pcall(f)
if not loaded and not TOOL.Think then error(err) end
local SV = TOOL

local view = {
	base = 41, wheels = { 50, 51, 52, 53 },
	fwd = vec(1, 0, 0), up = vec(0, 0, 1), right = vec(0, -1, 0), travelL = vec(-0.1736, 0, 0.9848),
	armL = vec(0.9848, 0, 0.1736), comL = vec(3.5, -0.2, 12.1), baseComL = vec(0, 0, 4),
	angle = 10, mass = 2210, parts = 14, parented = 3, swing = 0, ratio = 2.25, wheelMass = 400, springLength = 120,
	rdamping = 1, armLength = 1000, armSide = -1, axles = 2,
	warnings = { "First warning.", "Second, with numbers 0.43 and 3 Hz." },
	notes = { "Damping eased to 37%." },
	links = { { 1, 2 }, { 3, 4 } },
	gen = { n = 2, d = 36.5, w = 12, height = 22, gap = -4, row = 170, ground = -42, x0 = -100, x1 = 100, y0 = -50, y1 = 50, match = 0.684, nextGain = 0.175,
		z0 = -20, z1 = 20, model = "models/props_phx/normal_tire.mdl" },
	mu = 1.337, feel = { 12.4, 17.5, 1.8, 1.2, 1.8, 31.5 }, kept = false, weighs = true,
	stations = {},
}
for i = 1, 4 do
	view.stations[i] = { e = 49 + i, cL = vec(i * 40, i % 2 == 0 and 50 or -50, -10), k = 49854 + i, c = 2100.5, p = 6.25,
		m = 552, f = 3.07, z = 0.45, wm = 100, r = 24.5, ul = i == 1 and 8 or nil, dl = i == 2 and 4.5 or nil }
end
local t = setmetatable({ GetOwner = function() return {} end, SSView = function() return view end }, { __index = SV })
t.SSForce = true
t:Think()
ok(#sent == 1, "Think sent the preview once, sent " .. #sent)

-- client side reads it back
local got
SERVER, CLIENT = false, true
language = { Add = function() end }
SmarterSuspensionFX = { SetView = function(v) got = v end }
TOOL = { ClientConVar = {} }
f = assert(loadfile(PATH))
pcall(f)
ok(receivers.SmarterSuspension_View, "client listens for the preview")
wire, rd = sent[1], 0
receivers.SmarterSuspension_View()
ok(rd == #wire, ("client read %d of %d fields"):format(rd, #wire))

local function same(a, b, path)
	if type(a) ~= type(b) then ok(false, path .. ": " .. type(a) .. " vs " .. type(b)) return end
	if type(a) ~= "table" then ok(a == b, path .. ": " .. tostring(a) .. " vs " .. tostring(b)) return end
	for k, v in pairs(a) do same(v, b[k], path .. "." .. tostring(k)) end
	for k in pairs(b) do if a[k] == nil then ok(false, path .. "." .. tostring(k) .. " appeared") end end
end
same(view, got or {}, "view")

-- a view with no plan (no wheels yet, or an error) is short and still round-trips
SERVER, CLIENT = true, false
sent = {}
local short = { base = 0, wheels = {}, error = "Pick a baseplate." }
local t2 = setmetatable({ GetOwner = function() return {} end, SSView = function() return short end }, { __index = SV })
t2.SSForce = true
t2:Think()
wire, rd = sent[1], 0
receivers.SmarterSuspension_View()
same(short, got or {}, "short view")

-- who may use it, and on whose props
local notes = {}
net.WriteString = function(s) notes[#notes + 1] = s end
local function ent(fields)
	fields.IsPlayer = function() return false end
	fields.IsWorld = function() return false end
	fields.GetParent = function() end
	return fields
end
local function try(ply, e)
	local tt = setmetatable({ GetOwner = function() return ply end }, { __index = SV })
	return tt:LeftClick({ Entity = e })
end
local me, them = { IsAdmin = function() return false end, IsSuperAdmin = function() return false end },
	{ IsAdmin = function() return true end, IsSuperAdmin = function() return false end }
CPPI = nil
ok(try(me, ent({})) == true, "no prop protection: a world prop can be picked")
ok(try(me, ent({ GetCreator = function() return me end })) == true, "no prop protection: your own prop can be picked")
ok(try(me, ent({ GetCreator = function() return them end })) == false, "no prop protection: someone else's prop is refused")
CPPI = {}
ok(try(me, ent({ CPPICanTool = function(_, p, mode) return p == me and mode == "smarter_suspension" end })) == true,
	"CPPI: CPPICanTool decides (yes, with this tool's mode)")
ok(try(me, ent({ CPPICanTool = function() return false end, GetCreator = function() return me end })) == false,
	"CPPI: CPPICanTool decides (no)")
CPPI = nil

accessLevel = 1
notes = {}
ok(try(me, ent({})) == false and notes[#notes]:find("does not let you", 1, true), "access 1 refuses a player, with a notice")
ok(try(them, ent({})) == true, "access 1 lets an admin")
accessLevel = 2
ok(try(them, ent({})) == false, "access 2 refuses an admin who is not a superadmin")
accessLevel = 0
CAMI = { PlayerHasAccess = function(p, priv) assert(priv == "Smarter Suspension") return p == them end }
ok(try(me, ent({})) == false and try(them, ent({})) == true, "CAMI decides when an admin mod answers")
CAMI.PlayerHasAccess = function() return nil end
ok(try(me, ent({})) == true, "CAMI with no answer falls back to smarter_suspension_access")
-- ULib: answers only through the callback and errors without one
CAMI.PlayerHasAccess = function(p, priv, cb) cb(p == them, "ulib") end
ok(try(me, ent({})) == false and try(them, ent({})) == true, "CAMI answering through the callback (ULib) decides, with no error")
CAMI.PlayerHasAccess = function() error("admin mod broke") end
ok(try(me, ent({})) == true, "an admin mod that errors falls back to smarter_suspension_access")
CAMI = nil

print(("net test: %d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
