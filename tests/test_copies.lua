-- Headless check of lua/autorun/smarter_suspension_copies.lua (run: luajit tests/test_copies.lua from the repo root):
-- it warns only when the Workshop copy is mounted and a garrysmod/addons folder holds the tool too.
local said, addons, dirs, has
engine = { GetAddons = function() return addons end }
file = {
	Find = function(pattern, path) assert(pattern == "addons/*" and path == "MOD") return {}, dirs end,
	Exists = function(p, path) assert(path == "MOD") return has[p] == true end,
}
timer = { Simple = function(_, fn) fn() end }
Color = function() return {} end
MsgC = function(_, text) said = text end

local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end
local function run(a, d, h)
	said, addons, dirs, has = nil, a, d, h or {}
	dofile("lua/autorun/smarter_suspension_copies.lua")
	return said
end
local dev = { ["addons/smarter_suspension/lua/smarter_suspension/sv_core.lua"] = true }
local ws = { { wsid = "3849234832", mounted = true } }

ok(run(ws, { "smarter_suspension", "wire" }, dev):find("addons/smarter_suspension", 1, true), "both copies: warns, names the folder")
ok(run({ { wsid = "3849234832", mounted = false } }, { "smarter_suspension" }, dev) == nil, "Workshop copy unticked: quiet")
ok(run({}, { "smarter_suspension" }, dev) == nil, "not subscribed: quiet")
ok(run(ws, { "wire" }, {}) == nil, "Workshop only: quiet")
ok(run({ { wsid = 3849234832, mounted = true } }, { "zip_copy" },
	{ ["addons/zip_copy/lua/smarter_suspension/sv_core.lua"] = true }):find("zip_copy", 1, true), "numeric wsid, any folder name")
engine.GetAddons = function() error("no addons API") end
said = nil
dofile("lua/autorun/smarter_suspension_copies.lua")
ok(said == nil, "an engine error stays quiet")

print(("%d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
