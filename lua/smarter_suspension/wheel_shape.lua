-- Generated wheels, shared by the server (spawning) and the client (ghosts). A generated wheel is an ordinary prop
-- whose physics is a sphere of the planned radius, made exactly as the Make Spherical tool makes it and stored in its
-- dupe format: a sphere is the cheapest shape for the physics engine and rolls without bumps, and builders put Tank
-- Track Tool tracks over it for the look. Its model is only its look: the stock tyre nearest the planned size, turned
-- so the tyre's axle lies across the hull.
local M = {}

M.R_MIN, M.R_MAX = 1, 200 -- Make Spherical's own limits on a sphere's radius
M.SPHERE_MOD = "MakeSphericalCollisions" -- Make Spherical's dupe modifier; its data format is kept exactly
M.MARK_MOD = "SmarterSuspensionWheel" -- marks the wheels this tool made, so deploying again can replace them
-- Stock tyres and wheels (Garry's Mod's own PHX and Half-Life 2 content) with their diameter and axle (1 x, 2 y, 3 z), read off the
-- models in the game. Written down because measuring them means loading all ten from disk: 1.4 s in one tick on a dedicated server.
M.MODELS = {
	{ "models/props_phx/wheels/moped_tire.mdl", 38.4, 3 }, { "models/props_phx/smallwheel.mdl", 19.3, 3 },
	{ "models/props_phx/normal_tire.mdl", 34.1, 3 }, { "models/props_phx/wheels/drugster_front.mdl", 34.2, 3 },
	{ "models/props_phx/wheels/drugster_back.mdl", 49.6, 3 }, { "models/props_vehicles/tire001c_car.mdl", 28.5, 1 },
	{ "models/props_phx/wheels/trucktire.mdl", 49.8, 3 }, { "models/props_phx/wheels/trucktire2.mdl", 49.9, 3 },
	{ "models/props_vehicles/apc_tire001.mdl", 64.6, 1 }, { "models/props_phx/wheels/monster_truck.mdl", 125.6, 3 },
}

function M.clampRadius(r)
	r = tonumber(r) or 0
	if r ~= r then r = 0 end
	return math.max(M.R_MIN, math.min(M.R_MAX, r))
end

-- A round model's axle is its thinnest axis (1 x, 2 y, 3 z); its diameter is the larger of the other two extents.
function M.axleOf(mins, maxs)
	local ext = { maxs.x - mins.x, maxs.y - mins.y, maxs.z - mins.z }
	local axle = 1
	for k = 2, 3 do if ext[k] < ext[axle] then axle = k end end
	local d = 0
	for k = 1, 3 do if k ~= axle then d = math.max(d, ext[k]) end end
	return axle, d
end

-- Turn (pitch, yaw, roll) that brings the model's axle onto the wheel's y axis (across the hull).
function M.turnFor(axle)
	if axle == 1 then return 0, 90, 0 end
	if axle == 3 then return 0, 0, 90 end
	return 0, 0, 0
end

-- The model nearest a diameter that the game has, and its axle. has(model) loads it, so only the likely ones are asked for.
function M.pick(d, has)
	local order = {}
	for i, m in ipairs(M.MODELS) do order[i] = { math.abs(math.log(m[2] / d)), i } end -- nearest by ratio: 30 vs 40 as near as 300 vs 400
	table.sort(order, function(a, b) return a[1] < b[1] end)
	for _, o in ipairs(order) do
		local m = M.MODELS[o[2]]
		if has(m[1]) then return m[1], m[3] end
	end
	return M.MODELS[1][1], M.MODELS[1][3]
end

-- Make Spherical's dupe data for a sphere of radius r and mass m (its format, field for field).
function M.sphereData(r, m, obbcenter, noradius)
	return { enabled = true, radius = M.clampRadius(r), mass = m, isrenderoffset = 0, renderoffset = Vector(0, 0, 0),
		obbcenter = obbcenter or Vector(0, 0, 0), noradius = noradius or r }
end

return M
