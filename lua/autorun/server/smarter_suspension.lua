-- Loads the Smarter Suspension server core (the toolgun file lives in weapons/gmod_tool/stools)
-- and ships the client visuals.
include("smarter_suspension/sv_core.lua")
AddCSLuaFile("smarter_suspension/cl_fx.lua")
AddCSLuaFile("smarter_suspension/math.lua") -- the menu preview plans and animates on the client
AddCSLuaFile("smarter_suspension/motion.lua")
