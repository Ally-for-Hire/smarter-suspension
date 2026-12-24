-- Generated wheels, shared by the server (spawning) and the client (ghosts). A generated wheel is an ordinary prop
-- whose physics is a sphere of the planned radius, made exactly as the Make Spherical tool makes it and stored in its
-- dupe format: a sphere is the cheapest shape for the physics engine and rolls without bumps, and builders put Tank
-- Track Tool tracks over it for the look. Its model is only its look: the stock tyre nearest the planned size, turned
-- so the tyre's axle lies across the hull.
local M = {}

M.R_MIN, M.R_MAX = 1, 200 -- Make Spherical's own limits on a sphere's radius
M.SPHERE_MOD = "MakeSphericalCollisions" -- Make Spherical's dupe modifier; its data format is kept exactly
M.MARK_MOD = "SmarterSuspensionWheel" -- marks the wheels this tool made, so deploying again can replace them
-- Stock tyres and wheels (Garry's Mod's own PHX and Half-Life 2 content); ones a game lacks are skipped.
M.MODELS = {
	"models/props_phx/wheels/moped_tire.mdl", "models/props_phx/smallwheel.mdl", "models/props_phx/normal_tire.mdl",
	"models/props_phx/wheels/drugster_front.mdl", "models/props_phx/wheels/drugster_back.mdl",
	"models/props_vehicles/tire001c_car.mdl", "models/props_phx/wheels/trucktire.mdl",
	"models/props_phx/wheels/trucktire2.mdl", "models/props_vehicles/apc_tire001.mdl",
	"models/props_phx/wheels/monster_truck.mdl",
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

-- The model nearest a diameter. bounds(model) gives its mins, maxs (nil if the game does not have it).
function M.pick(d, bounds)
	local best, bestGap
	for _, m in ipairs(M.MODELS) do
		local mn, mx = bounds(m)
		if mn then
			local _, md = M.axleOf(mn, mx)
			local gap = math.abs(math.log(math.max(md, 1e-3) / d)) -- nearest by ratio: 30 vs 40 as near as 300 vs 400
			if not bestGap or gap < bestGap then best, bestGap = m, gap end
		end
	end
	return best or M.MODELS[1]
end

-- Make Spherical's dupe data for a sphere of radius r and mass m (its format, field for field).
function M.sphereData(r, m, obbcenter, noradius)
	return { enabled = true, radius = M.clampRadius(r), mass = m, isrenderoffset = 0, renderoffset = Vector(0, 0, 0),
		obbcenter = obbcenter or Vector(0, 0, 0), noradius = noradius or r }
end

return M
