-- Loaded on both realms by lua/autorun/smarter_suspension.lua.
-- Two copies of Smarter Suspension at once (the Workshop item and a folder in garrysmod/addons, such as a dev checkout
-- or the GitHub zip) mix their files: each file comes from whichever copy the engine picks. Say so once, with the fix.
local WSID = "3849234832"

local function otherCopy()
	local workshop = false
	for _, a in ipairs(engine.GetAddons()) do
		if tostring(a.wsid) == WSID and a.mounted then workshop = true break end
	end
	if not workshop then return nil end
	local _, dirs = file.Find("addons/*", "MOD")
	for _, d in ipairs(dirs or {}) do
		if file.Exists("addons/" .. d .. "/lua/smarter_suspension/sv_core.lua", "MOD") then return d end
	end
end

timer.Simple(0, function()
	local ok, folder = pcall(otherCopy)
	if not (ok and folder) then return end
	MsgC(Color(255, 170, 40), ("[Smarter Suspension] The Workshop copy and addons/%s are both loaded, so their files mix. "
		.. "Keep one: untick the Workshop copy in the Addons menu (you stay subscribed) or remove the folder.\n"):format(folder))
end)
