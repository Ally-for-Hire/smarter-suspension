-- Headless smoke test for cl_fx.lua: stubs the GMod client API (fonts are strict: drawing with a font that
-- was never created fails, like the real game) and runs every draw path, with and without the HL2 scheme fonts.
local calls = setmetatable({}, { __index = function() return 0 end })
local function stubfn(name) return function() calls[name] = calls[name] + 1 return 1, 1 end end
local function stubtbl(prefix, names)
	local t = {}
	for _, n in ipairs(names) do t[n] = stubfn(prefix .. n) end
	return t
end
local T = 0
RealTime = function() return T end
FrameTime = function() return 0.016 end
ScrW = function() return 1920 end
ScrH = function() return 1080 end
CurTime = RealTime
Color = function(r, g, b, a) return { r = r, g = g, b = b, a = a or 255 } end
Material = function() return {} end
include = function(path) return dofile("lua/" .. path) end
local VM = {}
VM.__index = VM
function VM:AngleEx() return {} end
function VM:Dot(o) return self.x * o.x + self.y * o.y + self.z * o.z end
function VM:Cross(o) return setmetatable({ x = self.y * o.z - self.z * o.y, y = self.z * o.x - self.x * o.z, z = self.x * o.y - self.y * o.x }, VM) end
function VM:Length() return math.sqrt(self:Dot(self)) end
function VM:GetNormalized() local l = self:Length() if l == 0 then l = 1 end return setmetatable({ x = self.x / l, y = self.y / l, z = self.z / l }, VM) end
function VM:Distance(o) return (self - o):Length() end
function VM:ToScreen() return { x = 960 + self.x, y = 540 + self.y, visible = true } end
VM.__add = function(a, b) return setmetatable({ x = a.x + b.x, y = a.y + b.y, z = a.z + b.z }, VM) end
VM.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, VM) end
VM.__unm = function(a) return setmetatable({ x = -a.x, y = -a.y, z = -a.z }, VM) end
VM.__mul = function(a, b)
	if type(a) == "number" then return setmetatable({ x = a * b.x, y = a * b.y, z = a * b.z }, VM) end
	return setmetatable({ x = a.x * b, y = a.y * b, z = a.z * b }, VM)
end
Vector = function(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, VM) end
Angle = function() return {} end
math.Clamp = function(v, a, b) return v < a and a or (v > b and b or v) end
TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, TEXT_ALIGN_RIGHT, TEXT_ALIGN_TOP, TEXT_ALIGN_BOTTOM = 0, 1, 2, 3, 4
CHAN_STATIC, RENDERGROUP_OTHER = 6, 7
color_black = Color(0, 0, 0)

local hooks = {}
hook = { Add = function(ev, id, fn) hooks[ev .. "/" .. id] = fn end }
-- advanced cases: the dropdowns these tests turn are open (closed ones would be worked out automatically)
local convars = { show_motion = 0, manual = "frequency damping_ratio equal_stiffness bias override_constant override_damping", bump_height = 12, reduce_motion = 0, frequency = 1.5, damping_ratio = 0.7, equal_stiffness = 0, bias = 0,
	override_constant = 0, override_damping = 0 }
GetConVar = function(n)
	local key = n:gsub("^smarter_suspension_", "")
	return {
		GetBool = function() local v = convars[key] return v == nil or v ~= 0 end,
		GetFloat = function() return convars[key] or 1 end,
		GetString = function() local v = convars[key] return v == nil and "" or tostring(v) end,
		GetDefault = function() return "1" end,
	}
end

local fonts, schemeFonts = {}, { Default = true, HudNumbers = true, HudNumbersGlow = true }
local function needFont(f) assert(fonts[f] or schemeFonts[f], "'" .. tostring(f) .. "' isn't a valid font") end
surface = stubtbl("surface.", { "SetDrawColor", "DrawRect", "DrawLine", "DrawOutlinedRect", "DrawPoly", "SetMaterial",
	"DrawTexturedRect", "SetAlphaMultiplier", "PlaySound" })
local fontSize = {}
surface.CreateFont = function(name, data) fonts[name] = true fontSize[name] = data and data.size end
surface.SetFont = needFont
surface.GetTextSize = function(s) return #s * 7, 14 end
draw = {
	NoTexture = stubfn("NoTexture"),
	RoundedBox = stubfn("RoundedBox"),
	SimpleText = function(s, f) needFont(f) return #tostring(s) * 8, 14 end,
	SimpleTextOutlined = function(s, f) needFont(f) return #tostring(s) * 8, 14 end,
}
render = stubtbl("render.", { "SetMaterial", "DrawBeam", "DrawQuadEasy", "DrawSprite", "StartBeam", "AddBeam", "EndBeam",
	"SetColorMaterial", "DrawQuad", "DrawSphere", "DrawWireframeSphere", "MaterialOverride", "SetColorModulation", "SetBlend" })
cam = { IgnoreZ = stubfn("IgnoreZ") }
halo = { Add = stubfn("halo.Add") }
local panels = {}
local function noop() end
vgui = { Create = function()
	local p = { SetTooltip = function(self, t) self.tip = t end, SetPos = noop, SetSize = noop, SetTall = function(self, h) self.h = h end, GetTall = function(self) return self.h or 0 end, SetCursor = noop,
		GetWide = function() return 330 end, GetParent = function() return nil end, IsHovered = function() return true end,
		CursorPos = function() return 120, 10 end, MouseCapture = noop, InvalidateLayout = noop,
		SetVisible = function(self, v) self.visible = v end }
	panels[#panels + 1] = p
	return p
end }
local lastCmd, cmdCount = nil, 0
RunConsoleCommand = function(c, v) lastCmd, cmdCount = { c, v }, cmdCount + 1 end
MOUSE_LEFT, MOUSE_RIGHT = 107, 108
EyePos = function() return Vector(0, 0, 100) end
EyeAngles = function() return { Right = function() return Vector(0, 1, 0) end, Forward = function() return Vector(0, 0, -1) end } end
util = { TraceLine = function(t) return { Hit = true, HitPos = t.start - Vector(0, 0, 40) } end }

local ent = {}
ent.__index = ent
function ent:IsValid() return true end
function ent:IsWorld() return false end
function ent:IsPlayer() return false end
function ent:EntIndex() return self.idx or 5 end
function ent:OBBMins() return Vector(-20, -20, -20) end
function ent:OBBMaxs() return Vector(20, 20, 20) end
function ent:WorldSpaceCenter() return Vector(10, 0, 0) end
function ent:BoundingRadius() return 40 end
function ent:LocalToWorld(v) return v end
function ent:GetPos() return Vector(0, 0, 0) end
function ent:GetAngles() return {} end
function ent:GetModel() return "models/hunter/tubes/circle2x2.mdl" end
function ent:SetPos() end
function ent:SetAngles() end
function ent:SetupBones() end
function ent:SetNoDraw() end
function ent:DrawModel() calls.DrawModel = calls.DrawModel + 1 end
function ent:GetModelBounds() return Vector(-20, -20, -6), Vector(20, 20, 6) end
function ent:EnableMatrix() calls.EnableMatrix = calls.EnableMatrix + 1 end
local mt = { Rotate = function() end, Scale = function() end, Translate = function() end }
Matrix = function() return setmetatable({}, { __index = mt }) end
Angle = Angle or function() return {} end
LocalToWorld = LocalToWorld or function(v, a, pos, ang) return pos, ang end
function ent:Remove() calls.GhostRemoved = calls.GhostRemoved + 1 end
IsValid = function(e) return e ~= nil and e ~= false end
Entity = function(i) return setmetatable({ idx = i }, ent) end
ClientsideModel = function() return setmetatable({}, ent) end
EYE_IDX = 3
local weapon = { GetClass = function() return "gmod_tool" end, GetMode = function() return "smarter_suspension" end }
LocalPlayer = function()
	return { EmitSound = stubfn("EmitSound"), GetActiveWeapon = function() return weapon end,
		GetEyeTrace = function() return { Entity = Entity(EYE_IDX) } end }
end

local function load()
	hooks = {}
	dofile("lua/smarter_suspension/cl_fx.lua")
	return SmarterSuspensionFX
end

local function station(i, cL)
	return { e = i, cL = cL, k = 15700, c = 2430, p = i * 3, m = 300 + i * 50, f = 1.5, z = 0.7, wm = 88 }
end
local function plan(stations)
	return { wheels = { 1, 2, 3 }, base = 9, fwd = Vector(1, 0, 0), up = Vector(0, 0, 1), right = Vector(0, 1, 0),
		travelL = Vector(0, 0, 1), armL = Vector(1, 0, 0), angle = 20, comL = Vector(0, 0, 5), baseComL = Vector(0, 0, 0),
		mass = 1060, parts = 4, parented = 1, ratio = 2.1, wheelMass = 264, springLength = 100, rdamping = 1,
		warnings = { "1 wheel(s) roll about an axis up to 25 deg off the axle line: they will fight the bearing when driven. Re-angle them." },
		stations = stations }
end
local full = plan({ station(1, Vector(-80, 40, 0)), station(2, Vector(0, 40, 0)), station(3, Vector(80, -40, 0)),
	station(4, Vector(80, 40, 0)), station(5, Vector(-80, -40, 0)) })
full.stations[2].ul, full.stations[2].dl = 14, 22
local line2 = plan({ station(1, Vector(-80, 40, 0)), station(2, Vector(80, 40, 0)) })
local outside = plan({ station(1, Vector(-80, 40, 0)), station(2, Vector(-80, -40, 0)), station(3, Vector(-60, 0, 0)) })
outside.comL = Vector(200, 0, 5)

local views = {
	{},
	{ wheels = {}, base = 0 },
	{ wheels = { 1 }, base = 9 },
	{ wheels = { 1, 2 }, base = 9, error = "Not enough distinct wheel positions to level the hull." },
	full, line2, outside,
}

local function runAll(FX, label)
	local function frame(v)
		T = T + 0.016
		hooks["HUDPaint/SmarterSuspensionFX"]()
		hooks["HUDPaint/SmarterSuspensionFX_World2D"]()
		hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
		hooks["Think/SmarterSuspensionFX"]()
		FX.ToolScreen(256, 256)
		if v.base then FX.DrawHUD(v) FX.DrawLabels(v) end
	end
	for _, v in ipairs(views) do
		FX.SetView(v)
		for _ = 1, 40 do frame(v) end
	end
	FX.SetView(full)
	FX.Notify("Suspension built: 4 wheels, 16 constraints (0 old wheel links replaced).", 4)
	FX.Notify("You do not own every selected prop.", 1)
	FX.Notify("A hint that is quite long and must wrap onto a second line inside the toast panel ok.", 3)
	FX.Notify("Plain note", 0)
	for _ = 1, 700 do frame(full) end -- past banner, toast and bounce lifetimes
	assert(#FX.toasts == 0, label .. ": toasts should expire")
	assert(#FX.pulses == 0, label .. ": pulses should expire")
	-- Menu: header, preview painter, section bar.
	local first = #panels
	FX.Header({ AddItem = function() end })
	assert(panels[first + 2].tip and panels[first + 3].tip, "the preview and its numbers explain themselves on hover")
	-- the game's tooltip never wraps: every line must fit, and no word may be lost
	for _, src in ipairs({ panels[first + 3].tip, ("word "):rep(90) }) do
		local p = vgui.Create()
		FX.Tip(p, src)
		for line in p.tip:gmatch("[^\n]+") do assert(surface.GetTextSize(line) <= 380, "tooltip line too wide: " .. line) end
		assert(p.tip:find("\n", 1, true) and select(2, p.tip:gsub("%S+", "")) == select(2, src:gsub("%S+", "")), "tooltip wraps and keeps every word")
	end
	-- Chinese has no spaces: it still wraps, loses nothing, and no line starts with closing punctuation
	local zh, p = dofile("lua/smarter_suspension/lang/zh.lua"), vgui.Create()
	for _, src in pairs(zh) do
		FX.Tip(p, src)
		for line in p.tip:gmatch("[^\n]+") do
			assert(surface.GetTextSize(line) <= 380, "Chinese line too wide: " .. line)
			for _, c in ipairs({ "，", "。", "、", "：", "；", "！", "？", "）", "”" }) do
				assert(line:sub(1, #c) ~= c or src:sub(1, #c) == c, "a line starts with punctuation: " .. line)
			end
			assert(not line:find("（$") and not line:find("“$"), "a line ends with an opening mark: " .. line)
		end
		assert(p.tip:gsub("%s", "") == src:gsub("%s", ""), "Chinese wrapping lost text: " .. src)
	end
	FX.Section({ AddItem = function() end }, "01", "Ride")
	for _, p in ipairs(panels) do if p.Paint then p.Paint(p, 330, 132) p.Paint(p, 330, 34) end end
	-- Accessibility: every menu text colour pair passes WCAG AA (4.5:1); text is never tiny.
	do
		local function lum(c)
			local function ch(v) v = v / 255 return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
			return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b)
		end
		for _, pair in ipairs(FX.TEXT_PAIRS) do
			local a, b = lum(pair[1]), lum(pair[2])
			local ratio = (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05)
			assert(ratio >= 4.5, ("%s: contrast %.2f for %d,%d,%d on %d,%d,%d"):format(label, ratio, pair[1].r, pair[1].g, pair[1].b, pair[2].r, pair[2].g, pair[2].b))
		end
		for _, f in ipairs({ "SSHL_MenuTitle", "SSHL_MenuSub", "SSHL_MenuNote" }) do assert(fontSize[f] >= 16, label .. ": menu font " .. f) end
		for _, f in ipairs({ "SSHL_Label", "SSHL_LabelSm", "SSHL_Text", "SSHL_Key" }) do assert(fontSize[f] >= 13, label .. ": HUD font " .. f) end
		local said
		local sl = FX.Slider({ AddItem = function() end }, "Bounce frequency (Hz)", "smarter_suspension_frequency", 0.5, 4, 2, function(v) said = v return "Medium" end)
		assert(sl:GetTall() == 70, label .. ": a described slider makes room for its line")
		sl.Paint(sl, 330, 70)
		assert(said == 1.5, label .. ": the description sees the live value")
	end
	-- Motion preview: every scene, example tank and a real selection, animated and still, tab clicks, tipping.
	do
		local prev = FX.previewPanel
		assert(prev and prev:GetTall() == FX.PREVIEW_H, label .. ": preview panel")
		local function finite(x) return x == x and x > -1e6 and x < 1e6 end
		for _, src in ipairs({ { wheels = {}, base = 0 }, full }) do
			FX.SetView(src)
			T = T + 1
			local c = FX.MotionData()
			assert(c.real == (src == full), label .. ": preview source")
			assert(#c.frames == 3 and #c.side >= 2 and #c.rear >= 2, label .. ": preview scenes and columns")
			for _, F in ipairs(c.frames) do
				for _, fr in ipairs(F) do assert(finite(fr.z) and finite(fr.th) and finite(fr.ph) and finite(fr.dist), label .. ": finite frames") end
			end
			for _ = 1, 3 * 280 do T = T + 0.016 prev.Paint(prev, 330, FX.PREVIEW_H) end
		end
		prev.CursorPos = function() return 300, 10 end
		prev:OnMousePressed(MOUSE_LEFT)
		assert(FX.motion.pinned and FX.motion.scene == 3, label .. ": tab click holds the scene")
		T = T + 20 prev.Paint(prev, 330, FX.PREVIEW_H)
		assert(FX.motion.scene == 3, label .. ": held scene does not advance")
		prev:OnMousePressed(MOUSE_LEFT)
		assert(not FX.motion.pinned, label .. ": second click resumes cycling")
		prev.CursorPos = function() return 120, 10 end
		convars.reduce_motion = 1
		local before = FX.motion.scene
		for _ = 1, 50 do T = T + 0.1 prev.Paint(prev, 330, FX.PREVIEW_H) end
		assert(FX.motion.scene == before, label .. ": still pictures do not cycle")
		convars.reduce_motion = 0
		-- weird wheels: four radius-40 wheels only 30 apart under a high hull; it must say so and draw the roll-over
		local weird = plan({ station(1, Vector(-60, -15, 0)), station(2, Vector(60, -15, 0)), station(3, Vector(-60, 15, 0)),
			station(4, Vector(60, 15, 0)) })
		for _, st in ipairs(weird.stations) do st.r = 40 end
		weird.comL = Vector(0, 0, 40)
		FX.SetView(weird)
		T = T + 1
		local cw = FX.MotionData()
		assert(cw.real and cw.metrics.tip < 0.5 and cw.words.tip == "TOPPLES", label .. ": weird wheels topple")
		local rolled = 0
		for _, fr in ipairs(cw.frames[2]) do rolled = math.max(rolled, fr.tip) end
		assert(rolled > 0.5, label .. ": the turn scene rolls it over")
		FX.motion.scene, FX.motion.pinned, FX.motion.t0 = 2, true, T
		for _ = 1, 240 do T = T + 0.016 prev.Paint(prev, 330, FX.PREVIEW_H) end
		FX.motion.pinned = false
		-- a picked vehicle with no wheel it can animate (none carries weight, or positions that are not numbers): the example tank
		for name, set in pairs({ ["no weight"] = function(st) st.m = 0 end, ["no position"] = function(st) st.cL = Vector(0 / 0, 0 / 0, 0 / 0) end }) do
			local none = plan({ station(1, Vector(-60, -40, 0)), station(2, Vector(60, -40, 0)), station(3, Vector(60, 40, 0)) })
			for _, st in ipairs(none.stations) do set(st) end
			FX.SetView(none)
			T = T + 1
			assert(not FX.MotionData().real, label .. ": " .. name .. " shows the example tank")
			for i = 1, 3 do
				FX.motion.scene, FX.motion.pinned, FX.motion.t0 = i, true, T -- held by a click on its tab: an empty scene is not skipped
				for _ = 1, 20 do T = T + 0.016 prev.Paint(prev, 330, FX.PREVIEW_H) end
			end
		end
		FX.motion.pinned = false
		FX.SetView({ wheels = {}, base = 0 })
		convars.override_constant = 50 -- far too soft: the hull tips, the readout says so
		T = T + 1
		local c = FX.MotionData()
		assert(c.words.lean == "TIPS OVER", label .. ": tipping is reported")
		for _, F in ipairs(c.frames) do for _, fr in ipairs(F) do assert(finite(fr.z) and finite(fr.ph), label .. ": tipping stays finite") end end
		prev.Paint(prev, 330, FX.PREVIEW_H)
		convars.override_constant = 0
		-- simple mode: the example tank's springs come from Firmness alone (frequency is ignored), firmer leans less
		convars.advanced, convars.firmness, convars.frequency = 0, 50, 0.6
		T = T + 1
		local s50 = FX.MotionData()
		assert(math.abs(s50.metrics.lean - FX.Motion.targetLean(50)) < 0.02, label .. ": simple mode hits its lean")
		assert(s50.metrics.freq > 2.5 and s50.metrics.freq < 3.5, label .. ": firmness 50 is about 3 Hz")
		convars.firmness = 100
		T = T + 1
		local s100 = FX.MotionData()
		assert(s100.metrics.lean < s50.metrics.lean, label .. ": firmer leans less")
		prev.Paint(prev, 330, FX.PREVIEW_H)
		convars.advanced, convars.firmness, convars.frequency = nil, nil, 1.5
	end
	-- Geometry sits exactly where Build puts it: spring anchor = centre + travel * spring length,
	-- arm anchor = centre + (arm * side + right) * R / sqrt 2.
	FX.SetView(full)
	T = T + 1
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	local rig, n = FX.Rig()
	assert(n == #full.stations * 5, label .. ": five lines per wheel, got " .. n)
	local sp = rig[1]
	assert(sp.kind == "spring" and sp.a.x == -80 and sp.a.y == 40 and math.abs(sp.b.z - 100) < 1e-9, label .. ": spring endpoints")
	local k = math.min(1000 / math.sqrt(2), 45)
	local arm = rig[2]
	assert(arm.kind == "arm" and math.abs(arm.b.x - (-80 - k)) < 1e-6 and math.abs(arm.b.y - (40 + k)) < 1e-6, label .. ": arm anchor")
	assert(rig[5].kind == "travel" and math.abs(rig[5].b.z - 12) < 1e-9, label .. ": design bump height")
	assert(math.abs(rig[10].b.z - 14) < 1e-9 and math.abs(rig[10].a.z + 22) < 1e-9, label .. ": real stops on wheel 2")
	-- Idle: only the five spring beams are drawn; nothing else until you aim at a wheel.
	EYE_IDX = 99
	FX.DrawLabels(full)
	local b0 = calls["render.DrawBeam"]
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	assert(calls["render.DrawBeam"] - b0 == #full.stations, label .. ": idle view must draw springs only, got " .. (calls["render.DrawBeam"] - b0))
	-- Aim at wheel 2's body: its arms (2), axle (1) and travel (line + 2 caps) appear as well, nothing else.
	EYE_IDX = 2
	FX.DrawLabels(full)
	assert(FX.hoverStation == 2, label .. ": aiming at the wheel selects it")
	b0 = calls["render.DrawBeam"]
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	assert(calls["render.DrawBeam"] - b0 == #full.stations + 6, label .. ": aimed wheel adds 6 beams, got " .. (calls["render.DrawBeam"] - b0))
	-- Wheels setting: car draws no axle line; linked adds a wheel-to-hub line shown while aiming at either end.
	full.axles = 0
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	local _, nCar = FX.Rig()
	assert(nCar == #full.stations * 4, label .. ": car wheels draw no axle, got " .. nCar)
	full.axles, full.links = 2, { { 1, 2 } }
	b0 = calls["render.DrawBeam"]
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	local rigL, nL = FX.Rig()
	assert(nL == #full.stations * 5 + 1 and rigL[nL].kind == "link" and rigL[nL].hub == 2, label .. ": one link line to the hub")
	assert(calls["render.DrawBeam"] - b0 == #full.stations + 7, label .. ": aiming at the hub shows its link too")
	full.axles, full.links = nil, nil
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	assert(FX.Rig()[1].hub == nil, label .. ": reused rig lines forget their hub")
	-- The centre-of-mass reticle shows only while aiming at the baseplate.
	EYE_IDX = 9
	FX.DrawLabels(full)
	assert(FX.baseHover, label .. ": aiming at the baseplate")
	local l1 = calls["surface.DrawLine"]
	hooks["HUDPaint/SmarterSuspensionFX_World2D"]()
	local withReticle = calls["surface.DrawLine"] - l1
	FX.baseHover = false -- same frame, same aim, but not on the baseplate: only the reticle may differ
	l1 = calls["surface.DrawLine"]
	hooks["HUDPaint/SmarterSuspensionFX_World2D"]()
	assert(withReticle > calls["surface.DrawLine"] - l1, label .. ": reticle draws only when aiming at the baseplate")
	EYE_IDX = 3
	-- Aiming at a line selects it; away from every line selects nothing.
	local aim = plan({ station(1, Vector(0, 0, 0)), station(2, Vector(300, 300, 0)) })
	FX.SetView(aim)
	T = T + 1
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	FX.DrawLabels(aim)
	assert(FX.hover and FX.Rig()[FX.hover].st == 1, label .. ": crosshair on wheel 1 should select its line")
	local away = plan({ station(1, Vector(400, 400, 0)), station(2, Vector(-400, 400, 0)) })
	FX.SetView(away)
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	FX.DrawLabels(away)
	assert(FX.hover == nil, label .. ": nothing under the crosshair")
	-- "Show the constraint lines" off: lines go, selection glow and click effects stay.
	convars.show_geometry = 0
	FX.SetView(full)
	local l0 = calls["surface.DrawLine"]
	FX.Built("test")
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	hooks["HUDPaint/SmarterSuspensionFX_World2D"]()
	assert(select(2, FX.Rig()) == 0, label .. ": no rig when lines are off")
	assert(#FX.pulses > 0 and calls["surface.DrawLine"] > l0, label .. ": click effects must stay on (2D rings)")
	T = T + 10 -- let the click rings expire so only the brackets can account for new drawing
	hooks["HUDPaint/SmarterSuspensionFX_World2D"]()
	local l0b = calls["surface.DrawLine"]
	hooks["HUDPaint/SmarterSuspensionFX_World2D"]()
	assert(calls["surface.DrawLine"] - l0b >= 24 * (1 + #full.wheels), label .. ": selection brackets (24 edge ticks each) must stay on when lines are off")
	convars.show_geometry = nil
	-- Crosshair: the stock one is hidden while the tool is out, ours draws 4 ticks (shadow + colour = 8 bars).
	assert(hooks["HUDShouldDraw/SmarterSuspensionFX_Crosshair"]("CHudCrosshair") == false, label .. ": stock crosshair hidden")
	assert(hooks["HUDShouldDraw/SmarterSuspensionFX_Crosshair"]("CHudHealth") == nil, label .. ": other HUD parts untouched")
	T = T + 10
	local r0 = calls["surface.DrawRect"]
	hooks["HUDPaint/SmarterSuspensionFX_World2D"]()
	assert(calls["surface.DrawRect"] - r0 >= 8, label .. ": crosshair draws")
	convars.crosshair = 0
	assert(hooks["HUDShouldDraw/SmarterSuspensionFX_Crosshair"]("CHudCrosshair") == nil, label .. ": stock crosshair returns when ours is off")
	convars.crosshair = nil
	-- Menu controls: HEV slider, check, button, dropdown (paint, drag, click, reset, re-layout, show/hide rows).
	local pn = #panels
	local cp = { AddItem = noop, InvalidateLayout = noop }
	FX.Slider(cp, "Bounce frequency (Hz)", "smarter_suspension_frequency", 0.5, 4, 2)
	FX.Check(cp, "Equal spring constants (instead of equal bounce rate) and a label long enough to wrap", "smarter_suspension_nocollide")
	FX.Button(cp, "Build suspension", "smarter_suspension_build", true)
	FX.Knob(cp, "frequency", "Bounce frequency")
	local sl, ck, bt, kn = panels[pn + 1], panels[pn + 2], panels[pn + 3], panels[pn + 4]
	kn:SetKids({ sl })
	for _, p in ipairs({ sl, ck, bt, kn }) do
		if p.PerformLayout then p:PerformLayout() end
		p.Paint(p, 330, p:GetTall())
	end
	assert(ck:GetTall() > 24, label .. ": check grows to fit wrapped text")
	assert(kn.open == true and sl.visible == true, label .. ": an open dropdown (listed in manual) shows its rows")
	local savedManual = convars.manual
	convars.manual = "bias"
	kn:Think()
	assert(kn.open == false and sl.visible == false, label .. ": a closed dropdown hides its rows")
	kn.Paint(kn, 330, kn:GetTall())
	kn:OnMousePressed(MOUSE_LEFT)
	assert(lastCmd and lastCmd[1] == "smarter_suspension_knob" and lastCmd[2] == "frequency", label .. ": clicking a dropdown toggles it")
	convars.manual = savedManual
	kn:Think()
	sl:OnMousePressed(MOUSE_LEFT) -- cursor at x=120 of 330 -> (110/310) of 0.5..4 = 1.74
	assert(lastCmd and lastCmd[1] == "smarter_suspension_frequency" and lastCmd[2] == "1.74", label .. ": slider sets the convar, got " .. tostring(lastCmd and lastCmd[2]))
	sl:OnMouseReleased()
	sl:OnMousePressed(MOUSE_RIGHT)
	assert(lastCmd[2] == "1", label .. ": right click resets to the default")
	ck:OnMousePressed(MOUSE_LEFT)
	assert(lastCmd[1] == "smarter_suspension_nocollide" and lastCmd[2] == "0", label .. ": check toggles (was on -> off)")
	bt:OnMousePressed(MOUSE_LEFT)
	assert(lastCmd[1] == "smarter_suspension_build", label .. ": button runs its command")
	-- Ghosts are cleaned up once the tool stops drawing them.
	T = T + 5
	hooks["Think/SmarterSuspensionFX"]()
	assert(next(FX.ghosts) == nil, label .. ": ghost models should be removed")
end

-- Idle cost: with another weapon out and a stale view still set, the per-frame hooks draw nothing at all. The same
-- frames with the tool out must draw, so a hook that stopped working cannot pass as "idle".
local function idleCost(FX)
	local COUNTED = { "render.DrawBeam", "surface.DrawRect", "surface.DrawLine", "DrawModel", "RoundedBox" }
	local function hundred()
		FX.SetView(full)
		EYE_IDX = 2
		hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false) -- builds the rig to aim at
		FX.DrawLabels(full) -- aiming at a wheel, so ghosts and the travel lines are due; the aim goes stale too
		T = T + 10 -- past every banner, toast and click ring
		local before = {}
		for _, k in ipairs(COUNTED) do before[k] = calls[k] end
		for _ = 1, 100 do
			T = T + 0.016
			hooks["HUDPaint/SmarterSuspensionFX"]()
			hooks["HUDPaint/SmarterSuspensionFX_World2D"]()
			hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
			hooks["Think/SmarterSuspensionFX"]()
			hooks["HUDShouldDraw/SmarterSuspensionFX_Crosshair"]("CHudCrosshair")
		end
		local drawn = {}
		for _, k in ipairs(COUNTED) do drawn[k] = calls[k] - before[k] end
		return drawn, hooks["HUDShouldDraw/SmarterSuspensionFX_Crosshair"]("CHudCrosshair")
	end
	local out, hidden = hundred()
	assert(out["render.DrawBeam"] > 0 and out["surface.DrawRect"] > 0 and out.DrawModel > 0 and hidden == false,
		("idle control: with the tool out 100 frames drew %d beams, %d bars, %d ghosts"):format(
			out["render.DrawBeam"], out["surface.DrawRect"], out.DrawModel))
	local held = weapon.GetClass
	weapon.GetClass = function() return "weapon_physgun" end
	local idle, crosshair = hundred()
	weapon.GetClass = held
	EYE_IDX = 3
	for _, k in ipairs(COUNTED) do assert(idle[k] == 0, "idle cost: " .. k .. " ran " .. idle[k] .. " times with the tool away") end
	assert(crosshair == nil, "idle cost: the stock crosshair stays hidden with the tool away")
	print(("idle cost ok: tool out %d beams, %d bars, %d ghosts; tool away 0 draws in 100 frames"):format(
		out["render.DrawBeam"], out["surface.DrawRect"], out.DrawModel))
end

-- Generated wheels (only a baseplate picked) and the ghost hull. The hull box puts its front-right bottom corner at
-- the screen centre (ToScreen here is x, y + the centre), so the Hull height gauge is what the crosshair is on.
local function genChecks(FX)
	local g = plan({ station(0, Vector(-80, -30, -10)), station(0, Vector(-30, -30, -10)), station(0, Vector(-80, -90, -10)),
		station(0, Vector(-30, -90, -10)) })
	for _, st in ipairs(g.stations) do st.r = 18 end
	g.wheels = {}
	g.gen = { model = "models/props_phx/normal_tire.mdl", n = 2, d = 36, w = 36, height = 22, gap = 2, row = 90, ground = -42, x0 = -100, x1 = 0, y0 = -60, y1 = 0, z0 = -20, z1 = 20 }
	FX.SetView(g)
	T = T + 1
	local m0, q0, x0 = calls.DrawModel, calls["render.DrawQuad"], calls["render.DrawWireframeSphere"]
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	assert(calls.DrawModel - m0 == #g.stations, "generated: a ghost tyre per planned wheel, got " .. (calls.DrawModel - m0))
	assert(calls["render.DrawWireframeSphere"] - x0 == #g.stations, "generated: each wheel shows its physics sphere")
	assert(calls["render.DrawQuad"] - q0 == 2, "generated: the ground plate is drawn (both faces)")
	local rig, n = FX.Rig()
	local kinds = {}
	for i = 1, n do kinds[rig[i].kind] = rig[i] end
	assert(kinds.height and math.abs(kinds.height.a.z - (-20)) < 1e-9 and math.abs(kinds.height.b.z - (-42)) < 1e-9,
		"generated: the Hull height gauge runs from the hull bottom to the ground")
	assert(kinds.track and math.abs(kinds.track.a.z - (-42)) < 1e-9, "generated: the track gauge lies on the ground")
	-- idle: springs and the two gauges (each a line and two end caps), nothing else
	EYE_IDX = 99
	local b0 = calls["render.DrawBeam"]
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	local want = #g.stations + 2 * 3 + 4 -- springs, two capped gauges, the ground plate's outline
	assert(calls["render.DrawBeam"] - b0 == want, ("generated idle draws %d beams, got %d"):format(want, calls["render.DrawBeam"] - b0))
	FX.DrawLabels(g)
	assert(FX.cardSeg and FX.cardSeg.kind == "height", "generated: the crosshair on the gauge selects it")
	local said = {}
	local real = draw.SimpleText
	draw.SimpleText = function(t, f, ...) said[#said + 1] = tostring(t) return real(t, f, ...) end
	FX.cardA = 1
	FX.DrawLabels(g)
	draw.SimpleText = real
	local text = table.concat(said, "|")
	assert(text:find("HULL HEIGHT", 1, true) and not text:find("WHEEL 0", 1, true) and text:find("22", 1, true),
		"generated: the gauge's card names it, without a wheel number, with its value: " .. text)
	-- the ghost hull: twelve edges, labelled with the scene and its motion factor
	convars.show_motion = 1
	b0 = calls["render.DrawBeam"]
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	assert(calls["render.DrawBeam"] - b0 == want + 12, "ghost hull adds its twelve edges, got " .. (calls["render.DrawBeam"] - b0 - want))
	assert(FX.motionLabel and FX.motionLabel.scene and FX.motionLabel.scene.exag, "ghost hull carries its scene label")
	said = {}
	draw.SimpleText = function(t, f, ...) said[#said + 1] = tostring(t) return real(t, f, ...) end
	hooks["HUDPaint/SmarterSuspensionFX_World2D"]()
	draw.SimpleText = real
	text = table.concat(said, "|")
	assert(text:find("MOTION x", 1, true), "ghost hull's enlarged motion is labelled in the world: " .. text)
	convars.show_motion = 0
	hooks["PostDrawTranslucentRenderables/SmarterSuspensionFX"](false, false)
	assert(FX.motionLabel == nil, "ghost hull off: no label")
	EYE_IDX = 3
	print("generated wheels and ghost hull ok")
end

-- 1) scheme HUD fonts present, 2) absent (fallback fonts), 3) ghosts + sounds off
local first = load()
runAll(first, "scheme fonts")
genChecks(first)
idleCost(first)
schemeFonts = { Default = true }
fonts = {}
runAll(load(), "fallback fonts")
convars.show_ghosts, convars.sounds = 0, 0
fonts = {}
runAll(load(), "ghosts/sounds off")
print(("fx smoke ok: %d beams, %d bracket bars, %d ghost draws, %d rounded boxes"):format(
	calls["render.DrawBeam"], calls["surface.DrawRect"], calls.DrawModel, calls["RoundedBox"]))
