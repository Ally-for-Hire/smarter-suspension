-- Smarter Suspension's only autorun file: it loads the addon and does nothing else.
-- The toolgun file lives in weapons/gmod_tool/stools and is loaded by the tool gun.
if SERVER then
	AddCSLuaFile("smarter_suspension/cl_fx.lua")
	AddCSLuaFile("smarter_suspension/math.lua") -- the menu preview plans and animates on the client
	AddCSLuaFile("smarter_suspension/motion.lua")
	AddCSLuaFile("smarter_suspension/handling.lua")
	AddCSLuaFile("smarter_suspension/copies.lua")
	AddCSLuaFile("smarter_suspension/wheel_shape.lua") -- ghosts of the generated wheels
	AddCSLuaFile("smarter_suspension/lang.lua")
	AddCSLuaFile("smarter_suspension/lang/es.lua")
	AddCSLuaFile("smarter_suspension/lang/ru.lua")
	AddCSLuaFile("smarter_suspension/lang/zh.lua")
	include("smarter_suspension/sv_core.lua")
else
	include("smarter_suspension/cl_fx.lua")
end
include("smarter_suspension/copies.lua")
