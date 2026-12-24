-- The README and the Workshop description make claims about the code. This checks them against the code so they cannot
-- drift apart (run: luajit tests/test_docs.lua from the repo root; needs git for the file lists).
local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end

local function read(path)
	local f = assert(io.open(path, "rb"), "cannot read " .. path)
	local s = f:read("*a"):gsub("\r\n", "\n")
	f:close()
	return s
end
local function files(dir)
	local out, p = {}, assert(io.popen("git ls-files -co --exclude-standard " .. dir))
	for line in p:lines() do out[#out + 1] = (line:gsub("\r", "")) end
	p:close()
	assert(#out > 0, "git listed nothing under " .. dir)
	return out
end

local readme, shop = read("README.md"), read("docs/workshop_description.txt")
local PAGES = { { "README", readme }, { "Workshop description", shop } }

-- size of what ships
local lua, bytes, code = files("lua"), 0, {}
for _, path in ipairs(lua) do
	code[path] = read(path)
	bytes = bytes + #code[path]
end
ok(bytes < 450000, "the shipped Lua is " .. bytes .. " bytes, not under 450 KB")
for _, page in ipairs(PAGES) do ok(page[2]:find("under 450 KB", 1, true), page[1] .. " says 'under 450 KB'") end

-- server limits quoted on the pages
local all = {}
for _, src in pairs(code) do all[#all + 1] = src end
all = table.concat(all, "\n")
for _, cvar in ipairs({ "smarter_suspension_max_wheels", "smarter_suspension_max_springs" }) do
	local def = all:match('CreateConVar%("' .. cvar .. '", "(%d+)"')
	ok(def, cvar .. " has a CreateConVar line")
	for _, page in ipairs(PAGES) do
		local said = page[2]:match(cvar .. "`? %(default (%d+)")
		ok(said == def, ("%s says %s defaults to %s, the code says %s"):format(page[1], cvar, tostring(said), tostring(def)))
	end
end

-- "nothing runs after building": no server file hooks or repeats anything (the client drawing file does, as a control)
for path, src in pairs(code) do
	if path ~= "lua/smarter_suspension/cl_fx.lua" and not path:find("^lua/autorun/client/") then
		ok(not src:find("hook%.Add") and not src:find("timer%.Create"), path .. " adds a server hook or repeating timer")
	end
end
ok(code["lua/smarter_suspension/cl_fx.lua"]:find("hook%.Add"), "control: the hook pattern finds the client hooks")

-- a new player's first instructions must work: only Shift + right click makes wheels (tests/test_abuse.lua)
for _, p in ipairs({ "README.md", "docs/workshop_description.txt" }) do
	local h = io.open(p) local text = h:read("*a") h:close()
	ok((text:find("Shift + right click", 1, true) or 1e9) < 1800, p .. " opens with Shift + right click")
	ok(not text:lower():find("deploy", 1, true), p .. " says build, not deploy")
end

-- the Development section names every test, and every test and self-test marker it names exists
local dev = readme:match("\n## Development\n(.-)\n## ") or ""
ok(#dev > 0, "README has a Development section")
local named, exists = {}, {}
for name in dev:gmatch("tests/([%w_]+%.lua)") do named[name] = true end
for _, path in ipairs(files("tests")) do
	local name = path:match("^tests/([%w_]+%.lua)$")
	if name then
		exists[name] = true
		ok(named[name], "README Development does not name tests/" .. name)
	end
end
for name in pairs(named) do ok(exists[name], "README names tests/" .. name .. ", which does not exist") end
local selftest = {}
for _, path in ipairs(files("selftest")) do selftest[#selftest + 1] = read(path) end
selftest = table.concat(selftest, "\n")
local markers = 0
for marker in dev:gmatch("run[_%w]*%.txt") do
	markers = markers + 1
	ok(selftest:find(marker, 1, true), "README names the marker " .. marker .. ", which no self-test reads")
end
ok(markers > 0, "README names the self-test markers")

print(("docs test: %d bytes of Lua, %d checks, %d failures"):format(bytes, checks, fails))
if fails > 0 then os.exit(1) end
