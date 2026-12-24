-- Translations, client side. Every sentence the tool shows passes through L just before it is measured or drawn.
-- Numbers are lifted out first and put back unchanged, so one entry covers a sentence whatever its numbers:
-- "Settled: 2 bounces" looks up "Settled: {1} bounces". A sentence with no entry is shown in English.
-- The language follows Garry's Mod's own setting (gmod_language); only the part before the dash counts, so es-ES is es
-- and both zh-CN and zh-TW get the Simplified Chinese. To add one: lang/<code>.lua, a line in LANGS and an
-- AddCSLuaFile in autorun/smarter_suspension.lua.
local LANGS = {
	es = include("smarter_suspension/lang/es.lua"),
	ru = include("smarter_suspension/lang/ru.lua"),
	zh = include("smarter_suspension/lang/zh.lua"),
}
local NUM = "%-?%d+%.?%d*"

local Lang = { record = SS_LANG_RECORD } -- a test can set the global SS_LANG_RECORD to a table to collect every key
local cache, size, cachedFor = {}, 0, nil

local function current()
	local cv = GetConVar and GetConVar("gmod_language")
	return cv and cv:GetString():lower():match("^%a+") or "en"
end

function Lang.key(s)
	local nums = {}
	local key = s:gsub(NUM, function(n)
		local dot = n:sub(-1) == "." and "." or "" -- "3." ending a sentence: the dot is punctuation, not a decimal
		if dot ~= "" then n = n:sub(1, -2) end
		nums[#nums + 1] = n
		return "{" .. #nums .. "}" .. dot
	end)
	return key, nums
end

function Lang.L(s)
	if type(s) ~= "string" or s == "" then return s end
	if Lang.record then Lang.record[(Lang.key(s))] = true end
	local code = current()
	local dict = LANGS[code]
	if not dict then return s end
	if cachedFor ~= code then cache, size, cachedFor = {}, 0, code end
	local hit = cache[s]
	if hit then return hit end
	local key, nums = Lang.key(s)
	local t = dict[key]
	local out = t and (t:gsub("{(%d+)}", function(i) return nums[tonumber(i)] or "" end)) or s
	if size > 1024 then cache, size = {}, 0 end
	cache[s], size = out, size + 1
	return out
end

-- string.upper only knows ASCII; this also capitalises Cyrillic and accented Latin letters (UTF-8).
function Lang.upper(s)
	return (s:upper():gsub("\208([\176-\191])", function(c) return "\208" .. string.char(c:byte() - 32) end)
		:gsub("\209([\128-\143])", function(c) return "\208" .. string.char(c:byte() + 32) end)
		:gsub("\209\145", "\208\129")
		:gsub("\195([\160-\182\184-\190])", function(c) return "\195" .. string.char(c:byte() - 32) end))
end

Lang.LANGS = LANGS
return Lang
