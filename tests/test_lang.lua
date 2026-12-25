-- Translations (lua/smarter_suspension/lang.lua and lang/*.lua). Checks that every sentence the code can show has an
-- entry in each language, that no entry drops or invents a number, and that lookups put the numbers back.
-- luajit tests/test_lang.lua
local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end

local lang = "ru"
GetConVar = function(name) return name == "gmod_language" and { GetString = function() return lang end } or nil end
include = function(path) return dofile("lua/" .. path) end
local Lang = dofile("lua/smarter_suspension/lang.lua")
local L = Lang.L

-- Text that stays English on purpose: console and admin-mod text, names, and the pieces of sentences that are only
-- ever shown joined (each joined form has its own entry; see JOINED below).
local ENGLISH = {
	["Smarter Suspension"] = true, ["SMARTER SUSPENSION"] = true, ["Constraints"] = true, ["Trebuchet MS"] = true,
	["Think"] = true, ["MOD"] = true, ["addons/*"] = true, ["Axis"] = true, ["Ballsocket"] = true, ["Ent"] = true,
	["Rope"] = true, ["Elastic"] = true, ["Weld"] = true, ["Default"] = true, ["HUD size multiplier"] = true, ["Use the Smarter Suspension tool"] = true,
	["Show the menu motion preview as still pictures"] = true, [" (toggle: set it yourself)"] = true, [" direction "] = true,
}
local PIECES = {
	", spread over {1} ticks to spare the server", "Build stopped: ", ". Nothing was left half built.",
	"the baseplate was removed while building", "a wheel was removed while building", "the old suspension did not go away",
	"Suspension built: {1} wheels, {2} constraints ({3} old wheel links replaced){4}.", "WHEEL {1}  -  {2}",
	"Optimized suspension built: {1} wheels, {2} constraints ({3} old wheel links replaced){4}.",
	"Hull sits {1} units {2}", "Build replaces {1} wheel mount{2} on other hull parts (old axles or arms).",
	"Can flip {1} at {2} g, and the tyres grip up to {3} g: the weight sits {4} above the ground, the wheels reach only {5} {6}. Wider-set wheels or lower weight fix it; springs barely help.",
	"end over end", "to each side", "fore and aft",
	"Too stiff for one physics step on this hull ({1}): it may rattle. Lower Spring constant or Damping.",
	"Softened to {1} Hz to stay stable: the hull is light for these springs ({2}). More weight on the baseplate allows firmer.",
	"Damping eased to stay stable: the hull is light for these springs ({1}). More weight on the baseplate allows more.",
	"{1} wheel(s) can only take {2}% of the damping this build wants: the lightest, {3} kg, would shake with more. The ride is a little bouncier than planned. {4}",
	"Lower the Wheel mass slider (heavier wheels) or soften Firmness.",
	"Set the Wheel mass slider above {1} (about {2} to start) and Build will give every wheel more mass, or use heavier wheels.",
	"Use heavier wheels, or soften Firmness.", ": leans {1}\194\176 in hard turns", " BOUNCES", " {1}% like a track",
}
for _, p in ipairs(PIECES) do ENGLISH[p] = true end
-- Joined sentences, as the code builds them (one per way of joining), and single words the scan below skips.
local JOINED = {
	"Suspension built: 6 wheels, 26 constraints (0 old wheel links replaced).",
	"Suspension built: 6 wheels, 26 constraints (2 old wheel links replaced), spread over 3 ticks to spare the server.",
	"Optimized suspension built: 6 wheels, 26 constraints (0 old wheel links replaced).",
	"Optimized suspension built: 6 wheels, 26 constraints (2 old wheel links replaced), spread over 3 ticks to spare the server.",
	"Build stopped: the baseplate was removed while building. Nothing was left half built.",
	"Build stopped: a wheel was removed while building. Nothing was left half built.",
	"Build stopped: the old suspension did not go away. Nothing was left half built.",
	"WHEEL 3  -  SPRING", "WHEEL 3  -  LOCATING ARM", "WHEEL 3  -  AXLE", "WHEEL 3  -  WHEEL LINK", "WHEEL 3  -  TRAVEL",
	"Hull sits 4 units higher", "Hull sits 4 units lower",
	"Build replaces 1 wheel mount on other hull parts (old axles or arms).",
	"Build replaces 2 wheel mounts on other hull parts (old axles or arms).",
	"Can flip sideways at 0.8 g, and the tyres grip up to 0.9 g: the weight sits 40 above the ground, the wheels reach only 30 to each side. Wider-set wheels or lower weight fix it; springs barely help.",
	"Can flip end over end at 0.8 g, and the tyres grip up to 0.9 g: the weight sits 40 above the ground, the wheels reach only 30 fore and aft. Wider-set wheels or lower weight fix it; springs barely help.",
	"Floaty: leans 3.1\194\176 in hard turns", "Soft: leans 1.2\194\176 in hard turns", "Balanced: leans 0.6\194\176 in hard turns",
	"Firm: leans 0.3\194\176 in hard turns", "Rock hard: leans 0.2\194\176 in hard turns", "3 BOUNCES",
	"Auto: 5 a side, 91% like a track", "7 a side, 93% like a track",
	"locked", "rigid", "2.5 s",
}
for _, mode in ipairs({ "wheel", "heave", "roll", "pitch" }) do
	JOINED[#JOINED + 1] = ("Too stiff for one physics step on this hull (%s): it may rattle. Lower Spring constant or Damping."):format(mode)
end
-- the physics-step guard's sentences, as shown (numbers filled in)
for _, s in ipairs({
	"Softened to 3.8 Hz to stay stable in roll: the wheels sit 93 out to each side and the weight spreads only 40, so the springs roll the hull 5x harder than they lift it. Weight on the baseplate does not change that; wheels closer in, or heavy parts further out, allow firmer.",
	"Damping eased to 12% to stay stable in roll: the wheels sit 93 out to each side and the weight spreads only 40, so the springs roll the hull 5x harder than they lift it. Weight on the baseplate does not change that; wheels closer in, or heavy parts further out, allow more.",
	"Softened to 3.8 Hz to stay stable in pitch: the wheels sit 60 fore and aft and the weight spreads only 45, so the springs pitch the hull 2x harder than they lift it. Weight on the baseplate does not change that; wheels closer together, or heavy parts further out, allow firmer.",
	"Damping eased to 50% to stay stable in pitch: the wheels sit 60 fore and aft and the weight spreads only 45, so the springs pitch the hull 2x harder than they lift it. Weight on the baseplate does not change that; wheels closer together, or heavy parts further out, allow more.",
	"Softened to 2.4 Hz to stay stable: the wheels are light for their springs. Heavier wheels (a lower Wheel mass slider) allow firmer.",
	"Damping eased to 70% to stay stable: the wheels are light for their springs. Heavier wheels (a lower Wheel mass slider) allow more.",
	"Softened to 2.4 Hz to stay stable: one physics step cannot follow firmer springs on this hull. Lower Firmness.",
	"Damping eased to 70% to stay stable: one physics step cannot follow more on this hull. Lower Firmness.",
	"Travel angle 45 deg puts 71% of each wheel's driving and braking force on its spring, so driven wheels shake in turns. 0 to 20 deg drives smoother.",
}) do JOINED[#JOINED + 1] = s end
local DAMP = "2 wheel(s) can only take 60% of the damping this build wants: the lightest, 80 kg, would shake with more. The ride is a little bouncier than planned. "
JOINED[#JOINED + 1] = DAMP .. "Lower the Wheel mass slider (heavier wheels) or soften Firmness."
JOINED[#JOINED + 1] = DAMP .. "Set the Wheel mass slider above 0 (about 2 to start) and Build will give every wheel more mass, or use heavier wheels."
JOINED[#JOINED + 1] = DAMP .. "Use heavier wheels, or soften Firmness."

-- The string literals in the shipped Lua (literals joined with .. count as one).
local function literals(src)
	local out, i, n = {}, 1, #src
	local function readQuoted(q)
		local j, buf = i + 1, {}
		while src:sub(j, j) ~= q do
			local c = src:sub(j, j)
			if c == "\\" then
				local e = src:sub(j + 1, j + 1)
				if e:match("%d") then local d = src:match("^%d%d?%d?", j + 1) buf[#buf + 1] = string.char(tonumber(d)) j = j + 1 + #d
				else buf[#buf + 1] = ({ n = "\n", t = "\t" })[e] or e j = j + 2 end
			else buf[#buf + 1] = c j = j + 1 end
		end
		return table.concat(buf), j + 1
	end
	local last
	while i <= n do
		local c = src:sub(i, i)
		if src:sub(i, i + 1) == "--" then
			local eq = src:match("^%-%-%[(=*)%[", i)
			if eq then i = select(2, src:find("]" .. eq .. "]", i, true)) + 1
			else i = (src:find("\n", i, true) or n) + 1 end
		elseif c == '"' or c == "'" then
			local s, after = readQuoted(c)
			if last and src:sub(last.stop, i - 1):match("^%s*%.%.%s*$") then last.text = last.text .. s
			else last = { text = s } out[#out + 1] = last end
			last.stop, i = after, after
		else
			i = i + 1
		end
	end
	return out
end
-- A literal as the key it is looked up by once shown: each format specifier stands in for a number.
local function shownKey(text)
	text = text:gsub("%%%%", "\4"):gsub("%%[-+ #0]*%d*%.?%d*[dfgisxq]", "\0")
	local out = text:gsub("%z", "\5"):gsub("\5", "0\6")
	local k = Lang.key(out)
	return (k:gsub("{(%d+)}\6", "{%1}"):gsub("\4", "%%"))
end
local UI = function(t)
	if not t:find("%a%a") then return false end
	if t:match("^[%l%d_%./#:%-]+$") then return false end -- identifiers, console variables, paths
	if t:match("^[%w_]+$") and not (t:match("^%u%u+$") or t:match("^%u%l+$")) then return false end
	for _, p in ipairs({ "SSHL_", "SmarterSuspension", "models/", "sprites/", "effects/", "common/", "items/", "player/", "Hud",
		"CHud", "tool.", "Smarter Suspension: ", "[Smarter Suspension]" }) do
		if t:sub(1, #p) == p then return false end
	end
	return true
end
local FILES = { "lua/smarter_suspension/cl_fx.lua", "lua/weapons/gmod_tool/stools/smarter_suspension.lua",
	"lua/smarter_suspension/sv_core.lua", "lua/smarter_suspension/motion.lua", "lua/smarter_suspension/copies.lua",
	"lua/smarter_suspension/handling.lua" }

for code, dict in pairs(Lang.LANGS) do
	-- every entry keeps exactly the numbers of its English sentence
	local entries = 0
	for en, tr in pairs(dict) do
		entries = entries + 1
		local a, b = {}, {}
		for p in en:gmatch("{%d+}") do a[p] = true end
		for p in tr:gmatch("{%d+}") do b[p] = true end
		local same = true
		for p in pairs(a) do same = same and b[p] end
		for p in pairs(b) do same = same and a[p] end
		ok(same, ("%s: %q keeps the numbers of %q"):format(code, tr, en))
	end
	-- every sentence in the code has an entry
	lang = code
	local scanned = 0
	for _, path in ipairs(FILES) do
		local f = assert(io.open(path, "rb"))
		local src = f:read("*a")
		f:close()
		for _, lit in ipairs(literals(src)) do
			if UI(lit.text) then
				local k = shownKey(lit.text)
				if not ENGLISH[k] then
					scanned = scanned + 1
					ok(dict[k] ~= nil, ("%s has no %s entry for %q"):format(path, code, k))
				end
			end
		end
	end
	for _, s in ipairs(JOINED) do ok(dict[(Lang.key(s))] ~= nil, ("%s: no entry for the joined sentence %q"):format(code, s)) end
	ok(scanned > 200, code .. ": the scan found only " .. scanned .. " sentences")
	print(("%s: %d entries, %d sentences in the code, %d joined"):format(code, entries, scanned, #JOINED))
end

-- lookups
lang = "ru"
ok(L("Suspension built: 6 wheels, 26 constraints (0 old wheel links replaced).")
	== "Подвеска собрана: колёс 6, ограничений 26 (заменено старых связей колёс: 0).", "numbers go back in order")
ok(L("Wheel masses set to 120 kg each (hull to wheel 2.5:1). Undo puts the old masses back."):find("120 кг", 1, true)
	and L("Wheel masses set to 120 kg each (hull to wheel 2.5:1). Undo puts the old masses back."):find("2.5:1", 1, true),
	"decimals survive")
ok(L("Not a sentence the tool has.") == "Not a sentence the tool has.", "unknown text stays English")
ok(L(42) == 42 and L("") == "", "non-text passes through")
ok(Lang.upper("Доп. демпфирование ёж") == "ДОП. ДЕМПФИРОВАНИЕ ЁЖ" and Lang.upper("abc") == "ABC", "upper knows Cyrillic")
ok(Lang.upper("Ángulo de recorrido, pequeño") == "ÁNGULO DE RECORRIDO, PEQUEÑO", "upper knows accents")
for code, want in pairs({ ["es-ES"] = "CALMA", ["es-es"] = "CALMA", ["zh-CN"] = "平稳", ["zh-TW"] = "平稳", ["ru"] = "КАЧКА", ["en-PT"] = "SETTLES" }) do
	lang = code
	ok(L("SETTLES") == want, "Garry's Mod's language " .. code .. " shows " .. want)
end
-- every language file reaches the players
local boot = assert(io.open("lua/autorun/smarter_suspension.lua")):read("*a")
for code in pairs(Lang.LANGS) do ok(boot:find('AddCSLuaFile("smarter_suspension/lang/' .. code .. '.lua")', 1, true), code .. " is sent to clients") end
lang = "de"
ok(L("SETTLES") == "SETTLES", "a language with no file shows English")
lang = "ru"
ok(L("SETTLES") == "КАЧКА", "switching back to Russian works (cache follows the language)")
local k, nums = Lang.key("Raised 3. Then 4.5 and -2")
ok(k == "Raised {1}. Then {2} and {3}" and nums[1] == "3" and nums[2] == "4.5" and nums[3] == "-2",
	"a dot ending a sentence is not a decimal: " .. k)

print(("lang test: %d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
