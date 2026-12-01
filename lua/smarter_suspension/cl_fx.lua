-- Smarter Suspension client visuals, Half-Life 2 style.
-- Rules (full list in DESIGN.md): look like the base game's HEV HUD (amber, rounded black boxes, weapon-selection slots,
-- HEV corner brackets), one shape language in the HUD and the menu, nothing that reads as a stock GMod tool (no hint panel,
-- stock crosshair, halo or Derma widgets), show physical things instead of numbers and keep exact numbers behind "aim at it".
-- Presentation only: it reads the preview the server sends.
local FX = {}
SmarterSuspensionFX = FX

local RealTime, FrameTime, ScrW, ScrH = RealTime, FrameTime, ScrW, ScrH
local mclamp, mmin, mmax, mfloor, msin, mcos, mexp, msqrt, mabs =
	math.Clamp, math.min, math.max, math.floor, math.sin, math.cos, math.exp, math.sqrt, math.abs
local TAU = math.pi * 2

-- Palette: HL2 HUD amber, caution red, physcannon blue ---------------------------------------
local AMBER = Color(255, 208, 64)
local ORANGE = Color(255, 120, 0)
local RED = Color(255, 48, 0)
local WHITE = Color(235, 235, 235)
local BLUE = Color(120, 190, 255)
local BOX = Color(0, 0, 0, 76)
local KIND_COL = { [0] = AMBER, [1] = RED, [3] = AMBER, [4] = AMBER }

local ring, ringI = {}, 0
for i = 1, 48 do ring[i] = Color(0, 0, 0) end
local function ca(c, a) -- colour with alpha, no allocation
	ringI = ringI % 48 + 1
	local o = ring[ringI]
	o.r, o.g, o.b, o.a = c.r, c.g, c.b, mclamp(a, 0, 255)
	return o
end
local function outCubic(t) t = 1 - mclamp(t, 0, 1) return 1 - t * t * t end

-- Settings ------------------------------------------------------------------------------------
local cvCache = {}
local function cvBool(name)
	local cv = cvCache[name]
	if cv == nil then
		cv = GetConVar("smarter_suspension_" .. name) or false
		if cv then cvCache[name] = cv end
	end
	if not cv then return true end
	return cv:GetBool()
end
local function cvNum(name, default)
	local cv = GetConVar("smarter_suspension_" .. name)
	return cv and cv:GetFloat() or default
end

-- HL2 interface sounds (all base game).
local function snd(name, pitch, vol)
	if not cvBool("sounds") then return end
	local ply = LocalPlayer()
	if IsValid(ply) then ply:EmitSound(name, 70, pitch or 100, vol or 0.5, CHAN_STATIC) end
end

-- Fonts ---------------------------------------------------------------------------------------
-- The client scheme's own HUD fonts (HudNumbers + glow) when present; otherwise our own.
local function schemeFont(name, fallback)
	if pcall(surface.SetFont, name) then return name end
	return fallback
end
FX.scale = 1
local function S(v) return mfloor(v * FX.scale + 0.5) end

-- HUD size: one setting scales every HUD element and font together (readability option).
if CreateClientConVar then CreateClientConVar("smarter_suspension_ui_scale", "1", true, false, "HUD size multiplier", 0.7, 1.6) end

local function buildFonts()
	local s = mclamp(ScrH() / 1080, 0.7, 2) * mclamp(cvNum("ui_scale", 1), 0.7, 1.6)
	FX.scale = s
	local function mk(name, size, weight, extra)
		local d = { font = "Trebuchet MS", size = mmax(9, mfloor(size * s + 0.5)), weight = weight, antialias = true, extended = true }
		for k, v in pairs(extra or {}) do d[k] = v end
		surface.CreateFont(name, d)
	end
	mk("SSHL_Label", 13, 700)
	mk("SSHL_LabelSm", 11, 700)
	mk("SSHL_Text", 15, 600)
	mk("SSHL_Key", 13, 800)
	mk("SSHL_Slot", 20, 700)
	mk("SSHL_Big", 34, 800)
	mk("SSHL_BigGlow", 34, 800, { blursize = 6, additive = true })
	mk("SSHL_Msg", 30, 800)
	mk("SSHL_MsgGlow", 30, 800, { blursize = 6, additive = true })
	FX.fNum = schemeFont("HudNumbers", "SSHL_Big")
	FX.fNumGlow = schemeFont("HudNumbersGlow", "SSHL_BigGlow")
	-- Fixed sizes for the tool gun screen and the spawn menu.
	surface.CreateFont("SSHL_ScrBig", { font = "Trebuchet MS", size = 64, weight = 800, antialias = true, extended = true })
	surface.CreateFont("SSHL_ScrSub", { font = "Trebuchet MS", size = 22, weight = 700, antialias = true, extended = true })
	surface.CreateFont("SSHL_MenuTitle", { font = "Trebuchet MS", size = 25, weight = 800, antialias = true, extended = true })
	surface.CreateFont("SSHL_MenuSub", { font = "Trebuchet MS", size = 18, weight = 800, antialias = true, extended = true })
	surface.CreateFont("SSHL_MenuNote", { font = "Trebuchet MS", size = 16, weight = 700, antialias = true, extended = true })
end
buildFonts()
hook.Add("OnScreenSizeChanged", "SmarterSuspensionFX", buildFonts)
if cvars and cvars.AddChangeCallback then
	cvars.AddChangeCallback("smarter_suspension_ui_scale", function() buildFonts() end, "SmarterSuspensionFX")
end

-- Small 2D helpers ----------------------------------------------------------------------------
local function box(x, y, w, h, a, col)
	draw.RoundedBox(6, x, y, w, h, col or BOX)
	if a then
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, a)
		surface.DrawOutlinedRect(x, y, w, h, 1)
	end
end

local function shadowText(text, font, x, y, col, ax, ay)
	draw.SimpleText(text, font, x + 1, y + 1, ca(color_black, col.a * 0.7), ax, ay)
	return draw.SimpleText(text, font, x, y, col, ax, ay)
end

local wrapCache, wrapCount = {}, 0
local function wrap(text, font, maxw)
	local key = font .. "\1" .. maxw .. "\1" .. text
	local hit = wrapCache[key]
	if hit then return hit end
	if wrapCount > 96 then wrapCache, wrapCount = {}, 0 end
	surface.SetFont(font)
	local lines, cur = {}, ""
	for word in string.gmatch(text, "%S+") do
		local try = cur == "" and word or (cur .. " " .. word)
		if surface.GetTextSize(try) > maxw and cur ~= "" then
			lines[#lines + 1] = cur
			cur = word
		else
			cur = try
		end
	end
	if cur ~= "" then lines[#lines + 1] = cur end
	wrapCache[key], wrapCount = lines, wrapCount + 1
	return lines
end

-- The HL2 "[ KEY ]" capsule.
local function keyCap(x, cy, label, col)
	surface.SetFont("SSHL_Key")
	local tw, th = surface.GetTextSize(label)
	local w, h = tw + S(12), th + S(4)
	draw.RoundedBox(4, x, cy - h / 2, w, h, ca(color_black, 150))
	surface.SetDrawColor(col.r, col.g, col.b, col.a)
	surface.DrawOutlinedRect(x, cy - h / 2, w, h, 1)
	draw.SimpleText(label, "SSHL_Key", x + w / 2, cy, col, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	return w
end

local shown = {}
local function smooth(key, target) -- eased value for numbers that change
	local v = shown[key]
	if not v then shown[key] = target return target end
	v = v + (target - v) * mmin(1, FrameTime() * 10)
	if mabs(target - v) < 0.05 then v = target end
	shown[key] = v
	return v
end

-- State ---------------------------------------------------------------------------------------
FX.view = {}
FX.hudSeen, FX.openAt = 0, 0
FX.pulses, FX.toasts = {}, {}
FX.msgAt, FX.msgText = -100, ""
FX.stepAt = -100
FX.ghosts = {}

local function pulse(pos, s0, s1, dur, col, normal)
	local list = FX.pulses
	if #list > 48 then table.remove(list, 1) end
	list[#list + 1] = { pos = pos, s0 = s0, s1 = s1, t0 = RealTime(), dur = dur, col = col, normal = normal }
end

local function stepOf(v)
	if not v.base or v.base == 0 then return 1 end
	if #(v.wheels or {}) < 2 or v.error then return 2 end
	return 3
end

function FX.SetView(new)
	local old = FX.view or {}
	FX.view = new
	FX.hover, FX.hoverStation, FX.cardSeg = nil, nil, nil -- aim state refers to the old plan
	local now = RealTime()

	local had = {}
	for _, idx in ipairs(old.wheels or {}) do had[idx] = true end
	local added, has = 0, {}
	for _, idx in ipairs(new.wheels or {}) do
		has[idx] = true
		if not had[idx] then
			added = added + 1
			local w = Entity(idx)
			if IsValid(w) then pulse(w:WorldSpaceCenter(), w:BoundingRadius() * 4, w:BoundingRadius() * 2, 0.4, AMBER) end
		end
	end
	local removed = 0
	for idx in pairs(had) do if not has[idx] then removed = removed + 1 end end
	if added > 0 then snd("common/wpn_moveselect.wav", 100, 0.45) end
	if removed > 0 and #(new.wheels or {}) > 0 then snd("common/wpn_hudoff.wav", 100, 0.4) end
	if new.base ~= old.base then
		if new.base and new.base ~= 0 then
			local b = Entity(new.base)
			if IsValid(b) then pulse(b:WorldSpaceCenter(), 20, b:BoundingRadius() * 2.2, 0.7, ORANGE) end
			snd("common/wpn_select.wav", 100, 0.5)
		elseif old.base and old.base ~= 0 then
			snd("common/wpn_hudoff.wav", 80, 0.4)
		end
	end
	if new.error and new.error ~= old.error then snd("common/wpn_denyselect.wav", 100, 0.5) end

	if stepOf(new) ~= stepOf(old) then FX.stepAt = now end

	if new.stations and not old.stations then snd("player/suit_sprint.wav", 100, 0.25) end
end

-- Notifications: HL2 pickup-history rows on the right, and a centre message on build ----------
function FX.Notify(text, kind)
	kind = kind or 0
	local list = FX.toasts
	table.insert(list, 1, { text = text, kind = kind, t0 = RealTime(), life = kind == 3 and 7 or 5 })
	while #list > 5 do table.remove(list) end
	if kind == 1 then
		snd("player/suit_denydevice.wav", 100, 0.5)
	elseif kind == 4 then
		FX.Built(text)
	else
		snd("common/wpn_select.wav", kind == 3 and 80 or 100, 0.4)
	end
end

function FX.Built(sub)
	local now = RealTime()
	FX.msgAt, FX.msgText = now, sub or ""
	snd("items/suitchargeok1.wav", 100, 0.55)
	snd("weapons/physcannon/energy_sing_flyby1.wav", 130, 0.3)
	local v = FX.view
	local base = Entity(v.base or 0)
	if not IsValid(base) or not v.stations then return end
	local up = base:LocalToWorld(v.up) - base:GetPos()
	for i, st in ipairs(v.stations) do
		local c = base:LocalToWorld(st.cL)
		pulse(c, 6, 120, 0.8 + i * 0.05, AMBER, up)
		pulse(c, 3, 60, 0.55 + i * 0.05, WHITE, up)
	end
end

local function drawToasts(now)
	local list = FX.toasts
	for i = #list, 1, -1 do
		if now - list[i].t0 > list[i].life then table.remove(list, i) end
	end
	local x1, y = ScrW() - S(24), ScrH() * 0.3
	for _, t in ipairs(list) do
		local age = now - t.t0
		local a = mmin(outCubic(age / 0.25), mclamp((t.life - age) / 0.5, 0, 1))
		local col = KIND_COL[t.kind] or AMBER
		local lines = wrap(t.text, "SSHL_Text", S(300))
		local w = S(300) + S(20)
		local h = #lines * S(18) + S(14)
		local x = x1 - w + (1 - a) * S(40)
		surface.SetAlphaMultiplier(a)
		box(x, y, w, h)
		local ly = y + S(7)
		for _, line in ipairs(lines) do
			shadowText(line, "SSHL_Text", x + S(10), ly, col, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
			ly = ly + S(18)
		end
		y = y + (h + S(5)) * a
	end
	surface.SetAlphaMultiplier(1)
end

local function drawMessage(now)
	local age = now - FX.msgAt
	if age < 0 or age > 3 then return end
	local a = mmin(outCubic(age / 0.2), mclamp((3 - age) / 0.6, 0, 1))
	surface.SetAlphaMultiplier(a)
	local cx, cy = ScrW() / 2, ScrH() * 0.27
	draw.SimpleText("SUSPENSION ONLINE", "SSHL_MsgGlow", cx, cy, ca(AMBER, 200 * a), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	shadowText("SUSPENSION ONLINE", "SSHL_Msg", cx, cy, AMBER, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 160)
	local half = outCubic(age / 0.5) * S(170)
	surface.DrawRect(cx - half, cy + S(22), half * 2, 1)
	surface.SetAlphaMultiplier(1)
end

hook.Add("HUDPaint", "SmarterSuspensionFX", function()
	local now = RealTime()
	drawMessage(now)
	drawToasts(now)
end)

-- HUD: weapon-selection style steps, two HL2 stat boxes, hints ---------------------------------
local STEPS = { "BASEPLATE", "WHEELS", "DEPLOY" }

local function statBox(x, y, w, label, value, col)
	local h = S(46)
	box(x, y, w, h)
	local num = tostring(value)
	draw.SimpleText(num, FX.fNumGlow, x + S(10), y + h / 2 + S(1), ca(col, 110), TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	draw.SimpleText(num, FX.fNum, x + S(10), y + h / 2 + S(1), col, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	draw.SimpleText(label, "SSHL_LabelSm", x + w - S(8), y + h - S(7), ca(col, 190), TEXT_ALIGN_RIGHT, TEXT_ALIGN_BOTTOM)
end

local function hintLine(y, parts, a)
	-- parts: list of { "key", "RMB" } or { "text", "to build" }
	local w = S(16)
	for _, p in ipairs(parts) do
		if p[1] == "key" then
			surface.SetFont("SSHL_Key")
			w = w + surface.GetTextSize(p[2]) + S(12) + S(6)
		else
			surface.SetFont("SSHL_Text")
			w = w + surface.GetTextSize(p[2]) + S(6)
		end
	end
	local x = ScrW() / 2 - w / 2
	surface.SetAlphaMultiplier(a)
	box(x, y, w, S(30))
	x = x + S(8)
	for _, p in ipairs(parts) do
		if p[1] == "key" then
			x = x + keyCap(x, y + S(15), p[2], AMBER) + S(6)
		else
			x = x + shadowText(p[2], "SSHL_Text", x, y + S(15), WHITE, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER) + S(6)
		end
	end
	surface.SetAlphaMultiplier(1)
end

function FX.DrawHUD(view)
	if not view.base then return end
	local now = RealTime()
	if now - FX.hudSeen > 0.25 then FX.openAt = now end
	FX.hudSeen = now
	local open = outCubic((now - FX.openAt) / 0.35)
	local step = stepOf(view)
	surface.SetAlphaMultiplier(open)

	-- Weapon-selection style slots.
	local x0 = S(24) - (1 - open) * S(40)
	local y0 = ScrH() * 0.34
	local sw, sh = S(190), S(40)
	for i = 1, 3 do
		local y = y0 + (i - 1) * (sh + S(5))
		local cur, done = i == step, i < step
		local grow = cur and mmin(1, (now - FX.stepAt) / 0.2) or 0
		local w = sw + grow * S(14)
		local pulseA = cur and (0.8 + 0.2 * msin(now * 5)) or 1
		box(x0, y, w, sh, cur and 200 or (done and 70 or nil), BOX)
		if cur then draw.RoundedBox(6, x0, y, w, sh, ca(AMBER, 24)) end
		local col = ca(AMBER, cur and 255 * pulseA or (done and 200 or 90))
		draw.SimpleText(tostring(i), "SSHL_LabelSm", x0 + S(8), y + S(6), col, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
		draw.SimpleText(STEPS[i], "SSHL_Slot", x0 + w / 2, y + sh / 2 + S(1), col, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
		if done then
			surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 220)
			surface.DrawRect(x0 + w - S(14), y + S(10), S(6), S(6))
		end
	end
	local y = y0 + 3 * (sh + S(5)) + S(4)

	-- Two stat boxes: the only numbers on the HUD.
	if view.stations then
		local half = (sw - S(5)) / 2
		statBox(x0, y, half, "WHEELS", #view.wheels, AMBER)
		statBox(x0 + half + S(5), y, half, "KG", mfloor(smooth("mass", view.mass or 0) + 0.5), AMBER)
	elseif step >= 2 then
		statBox(x0, y, sw, "WHEELS", #(view.wheels or {}), AMBER)
	end

	-- Hints and warnings, centre-bottom like HL2 hints.
	local hy = ScrH() * 0.66
	if view.error then
		local lines = wrap(view.error, "SSHL_Text", S(420))
		local h = #lines * S(18) + S(14)
		surface.SetAlphaMultiplier(open * (0.7 + 0.3 * msin(now * 8)))
		box(ScrW() / 2 - S(220), hy, S(440), h, 200, ca(color_black, 150))
		for i, l in ipairs(lines) do
			shadowText(l, "SSHL_Text", ScrW() / 2, hy + S(7) + (i - 1) * S(18), RED, TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP)
		end
		surface.SetAlphaMultiplier(open)
		hy = hy + h + S(6)
	end
	if step == 1 then
		hintLine(hy, { { "key", "RMB" }, { "text", "the baseplate (physical prop, not parented)" } }, open)
	elseif step == 2 and not view.error then
		hintLine(hy, { { "key", "LMB" }, { "text", "each wheel  (2 or more)" } }, open)
	elseif view.stations then
		for _, w in ipairs(view.warnings or {}) do
			local lines = wrap(w, "SSHL_Text", S(420))
			local h = #lines * S(18) + S(14)
			box(ScrW() / 2 - S(220), hy, S(440), h)
			for i, l in ipairs(lines) do
				shadowText(l, "SSHL_Text", ScrW() / 2, hy + S(7) + (i - 1) * S(18), AMBER, TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP)
			end
			hy = hy + h + S(5)
		end
		hintLine(hy, { { "key", "E" }, { "text", "+" }, { "key", "RMB" }, { "text", "deploy suspension" } }, open)
	end
	surface.SetAlphaMultiplier(1)
end

local function toolActive()
	local ply = LocalPlayer()
	if not IsValid(ply) then return false end
	local wep = ply:GetActiveWeapon()
	return IsValid(wep) and wep:GetClass() == "gmod_tool" and wep.GetMode and wep:GetMode() == "smarter_suspension"
end
FX.ToolActive = toolActive

-- Ghost wheels: the wheel's own model, drawn translucent at positions it will really reach -------
local matGhost = Material("models/wireframe") -- HL2 hologram look
local function ghostFor(key, model)
	local g = FX.ghosts[key]
	if g and IsValid(g.ent) and g.model == model then
		g.seen = RealTime()
		return g.ent
	end
	if g and IsValid(g.ent) then g.ent:Remove() end
	local e = ClientsideModel(model, RENDERGROUP_OTHER)
	if not IsValid(e) then return nil end
	e:SetNoDraw(true)
	FX.ghosts[key] = { ent = e, model = model, seen = RealTime() }
	return e
end

local function clearGhosts()
	for k, g in pairs(FX.ghosts) do
		if IsValid(g.ent) then g.ent:Remove() end
		FX.ghosts[k] = nil
	end
end
FX.ClearGhosts = clearGhosts

hook.Add("Think", "SmarterSuspensionFX", function()
	local now = RealTime()
	for k, g in pairs(FX.ghosts) do
		if now - g.seen > 1 or not IsValid(g.ent) then
			if IsValid(g.ent) then g.ent:Remove() end
			FX.ghosts[k] = nil
		end
	end
end)
hook.Add("ShutDown", "SmarterSuspensionFX", clearGhosts)
hook.Add("PreCleanupMap", "SmarterSuspensionFX", clearGhosts)

local function drawGhost(key, wheel, pos, col, alpha)
	local e = ghostFor(key, wheel:GetModel())
	if not e then return end
	e:SetPos(pos)
	e:SetAngles(wheel:GetAngles())
	e:SetupBones()
	render.MaterialOverride(matGhost)
	render.SetColorModulation(col.r / 255, col.g / 255, col.b / 255)
	render.SetBlend(alpha)
	e:DrawModel()
	render.SetBlend(1)
	render.SetColorModulation(1, 1, 1)
	render.MaterialOverride(nil)
end

-- World rig: the exact constraints Build will create, at their real coordinates --------------------
-- Modelled on the stock tools. Like the constraint remover: plain lines between the real attachment points,
-- and the line under your crosshair lights up and says what it is. Like Precision Alignment: the wheel's own
-- model as a ghost where it will land (only for the wheel you are aiming at). Nothing here is decoration.
local function bw(pos, k) -- constant on-screen thickness, bolder than the stock tools
	return mclamp(EyePos():Distance(pos) / 110, 1.2, 30) * (k or 1)
end

local function dir(base, v) return base:LocalToWorld(v) - base:GetPos() end

-- Each line type wears the material of an HL2 effect: gravity-gun energy beam for springs, laser beams for
-- arms and travel, the Combine blue laser for the axle. tile = world units per texture repeat.
local KIND = {
	spring = { name = "SPRING", col = AMBER, w = 3.2, mat = Material("sprites/physbeam"), tile = 48, scroll = -1.6 },
	arm = { name = "LOCATING ARM", col = ORANGE, w = 0.45, mat = false, tile = 160, scroll = 0 }, -- flat solid line
	axle = { name = "AXLE", col = BLUE, w = 2.0, mat = Material("effects/bluelaser1"), tile = 64, scroll = 0 },
	travel = { name = "TRAVEL", col = WHITE, w = 0.55, mat = false, tile = 96, scroll = 0 },
}
local ARM_STUB = 45
local rig, rigN = {}, 0
local stCenter, stTravel = {}, {}

local function addSeg(st, kind, a, b)
	rigN = rigN + 1
	local s = rig[rigN]
	if not s then s = {} rig[rigN] = s end
	s.st, s.kind, s.a, s.b, s.hb = st, kind, a, b, b
	return s
end

-- Same formulas as SS.Build: spring anchor = wheel centre + travel * spring length; arms anchored at
-- centre + (arm * side +/- right) * R / sqrt 2; the bearing leaves the axle line free; travel runs along the spring.
local function buildRig(view, base)
	rigN = 0
	local tW = dir(base, view.travelL):GetNormalized()
	local rW = dir(base, view.right):GetNormalized()
	local aW = dir(base, view.armL):GetNormalized()
	local R = view.armLength or 1000
	local side = view.armSide or -1
	local k = R / msqrt(2)
	local springLen = view.springLength or 100
	local bump = mmax(cvNum("bump_height", 12), 4)
	for i, st in ipairs(view.stations) do
		local c = base:LocalToWorld(st.cL)
		local wheel = Entity(st.e)
		local rad = IsValid(wheel) and wheel:BoundingRadius() or 20
		local up, dn = st.ul or bump, st.dl or mmax(st.p or 0, 3)
		stCenter[i] = c
		addSeg(i, "spring", c, c + tW * springLen)
		local d1, d2 = aW * side + rW, aW * side - rW
		-- Arms show their direction as short stubs; the real ropes are R long and would stab through the floor.
		addSeg(i, "arm", c, c + d1 * mmin(k, ARM_STUB))
		addSeg(i, "arm", c, c + d2 * mmin(k, ARM_STUB))
		addSeg(i, "axle", c - rW * (rad * 1.1), c + rW * (rad * 1.1))
		stTravel[i] = addSeg(i, "travel", c - tW * dn, c + tW * up)
	end
end

local function drawRig(view, base, now)
	local hs = FX.hoverStation
	if hs and not view.stations[hs] then hs = nil end
	local fW = dir(base, view.fwd):GetNormalized()
	for idx = 1, rigN do
		local s = rig[idx]
		if s.kind == "spring" or s.st == hs then -- everything else stays hidden until you aim at that wheel
			local def = KIND[s.kind]
			if def.mat then render.SetMaterial(def.mat) else render.SetColorMaterial() end
			local t0 = now * def.scroll
			local t1 = t0 + s.a:Distance(s.b) / def.tile
			local isHov = idx == FX.hover
			local col = isHov and WHITE or def.col
			render.DrawBeam(s.a, s.b, bw(s.a, def.w * (isHov and 1.5 or 1)), t0, t1, ca(col, 255))
			if s.kind == "travel" then -- end caps; red where a real bump stop / droop rope exists
				local st = view.stations[s.st]
				render.DrawBeam(s.b - fW * 6, s.b + fW * 6, bw(s.b, 0.55), 0, 1, ca(st.ul and RED or col, 255))
				render.DrawBeam(s.a - fW * 6, s.a + fW * 6, bw(s.a, 0.55), 0, 1, ca(st.dl and RED or col, 255))
			end
		end
	end
	FX.com = base:LocalToWorld(view.comL) -- drawn as a 2D reticle only while you aim at the baseplate
	-- Optional ghost of the aimed wheel at both ends of its travel (the wheel's own model).
	if hs and cvBool("show_ghosts") then
		local st, tr, c = view.stations[hs], stTravel[hs], stCenter[hs]
		local wheel = Entity(st.e)
		if tr and IsValid(wheel) then
			local wp = wheel:GetPos()
			drawGhost("hi", wheel, wp + (tr.b - c), AMBER, 0.9)
			drawGhost("lo", wheel, wp + (tr.a - c), AMBER, 0.9)
		end
	end
end

function FX.Rig() return rig, rigN end -- for the headless test

function FX.DrawWorld(view)
	local now = RealTime()
	local base = Entity(view.base or 0)
	if view.stations and IsValid(base) and cvBool("show_geometry") then
		buildRig(view, base)
		drawRig(view, base, now)
	else
		rigN = 0
	end
end

hook.Add("PostDrawTranslucentRenderables", "SmarterSuspensionFX", function(depth, sky)
	if depth or sky then return end
	local v = FX.view
	if v and v.base and toolActive() then
		FX.DrawWorld(v)
	else
		rigN = 0
		FX.com = nil
	end
end)

-- Aim to inspect (HUD pass): the line under the crosshair lights up; its numbers appear only then ----
local function distSeg(px, py, ax, ay, bx, by)
	local dx, dy = bx - ax, by - ay
	local l2 = dx * dx + dy * dy
	local t = l2 > 0 and mclamp(((px - ax) * dx + (py - ay) * dy) / l2, 0, 1) or 0
	return msqrt((px - (ax + t * dx)) ^ 2 + (py - (ay + t * dy)) ^ 2)
end

local function cardRows(view, s)
	local st = view.stations[s.st]
	if s.kind == "spring" then
		return { { "STIFFNESS", ("%d"):format(st.k or 0) }, { "DAMPING", ("%d"):format(st.c or 0) },
			{ "PRELOAD", ("%.1f"):format(st.p or 0) }, { "CARRIES", ("%d kg"):format(st.m or 0) },
			{ "BOUNCE", ("%.2f Hz"):format(st.f or 0) } }
	elseif s.kind == "arm" then
		return { { "ROPE", "rigid" }, { "LENGTH", ("%d"):format(view.armLength or 1000) },
			{ "HOLDS", "wheel in place" } }
	elseif s.kind == "axle" then
		return { { "SPINS FREELY", "about this line" }, { "OTHER ROTATION", "locked" } }
	end
	return { { "BUMP", st.ul and ("%.1f  stop"):format(st.ul) or "design only" },
		{ "DROOP", st.dl and ("%.1f  stop"):format(st.dl) or ("%.1f  spring free"):format(st.p or 0) },
		{ "TRAVEL ANGLE", ("%.0f deg"):format(view.angle or 0) } }
end

function FX.DrawLabels(view)
	if not view.stations or rigN == 0 then
		FX.hover, FX.hoverStation, FX.cardA, FX.baseHover = nil, nil, 0, false
		return
	end
	local cx, cy = ScrW() / 2, ScrH() / 2
	local prev = FX.hoverStation
	local bestD, best = S(18), nil
	for idx = 1, rigN do
		local s = rig[idx]
		if s.kind == "spring" or s.st == prev then -- hidden lines cannot be aimed at until their wheel is
			local A, B = s.a:ToScreen(), s.hb:ToScreen()
			if A.visible and B.visible then
				local d = distSeg(cx, cy, A.x, A.y, B.x, B.y)
				if d < bestD then bestD, best = d, idx end
			end
		end
	end
	FX.hover = best
	local st = best and rig[best].st
	local ent = LocalPlayer():GetEyeTrace().Entity
	if not st and IsValid(ent) then -- or aim at the wheel itself
		for i, sd in ipairs(view.stations) do
			if sd.e == ent:EntIndex() then st = i break end
		end
	end
	if st and st ~= prev then snd("common/wpn_moveselect", 118, 0.18) end -- the weapon-select tick, once per wheel
	FX.hoverStation = st
	FX.baseHover = IsValid(ent) and ent:EntIndex() == view.base
	FX.cardA = (FX.cardA or 0) + ((st and 1 or 0) - (FX.cardA or 0)) * mmin(1, FrameTime() * 14)
	if st then FX.cardSeg = best and rig[best] or { st = st, kind = "spring" } end

	local seg = FX.cardSeg
	if (FX.cardA or 0) < 0.03 or not seg or not view.stations[seg.st] then return end
	local rows = cardRows(view, seg)
	local w, h = S(210), S(30) + #rows * S(15)
	local x, y = cx + S(30), cy - h / 2
	surface.SetAlphaMultiplier(FX.cardA)
	box(x, y, w, h, 140)
	draw.SimpleText(("WHEEL %d  -  %s"):format(seg.st, KIND[seg.kind].name), "SSHL_LabelSm", x + S(10), y + S(7),
		ca(AMBER, 230), TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
	for i, r in ipairs(rows) do
		local ry = y + S(24) + (i - 1) * S(15)
		draw.SimpleText(r[1], "SSHL_LabelSm", x + S(10), ry, ca(AMBER, 150), TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
		draw.SimpleText(r[2], "SSHL_Label", x + w - S(10), ry, AMBER, TEXT_ALIGN_RIGHT, TEXT_ALIGN_TOP)
	end
	surface.SetAlphaMultiplier(1)
end

-- 2D indicators for points in the world (Precision Alignment style) ---------------------------------
-- Crisp HUD shapes anchored to the real world position; their size follows the distance so they still behave
-- like objects in the world. They draw over everything, so nothing is hidden behind the hull.
local function ring2d(x, y, r, col)
	surface.SetDrawColor(col.r, col.g, col.b, col.a)
	local px, py = x + r, y
	for i = 1, 24 do
		local a = i / 24 * TAU
		local nx, ny = x + mcos(a) * r, y + msin(a) * r
		surface.DrawLine(px, py, nx, ny)
		px, py = nx, ny
	end
end

local function pxRadius(pos, worldR) -- true perspective radius in pixels
	local a = pos:ToScreen()
	local b = (pos + EyeAngles():Right() * worldR):ToScreen()
	return msqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2), a
end

local function sizeAt(pos) return S(1) * mclamp(520 / EyePos():Distance(pos), 0.75, 1.6) end

-- HL2 style reticle: a ring with four detached ticks.
local function reticle2d(x, y, k, col)
	local r = S(8) * k
	ring2d(x, y, r, col)
	surface.SetDrawColor(col.r, col.g, col.b, col.a)
	local g, l = r + S(3) * k, S(6) * k
	surface.DrawLine(x - g - l, y, x - g, y)
	surface.DrawLine(x + g, y, x + g + l, y)
	surface.DrawLine(x, y - g - l, x, y - g)
	surface.DrawLine(x, y + g, x, y + g + l)
end

-- HEV corner brackets around props (instead of the stock GMod halo) --------------------------------
-- Drawn on the prop's real oriented bounding box: at each of its 8 corners, three short ticks run along the box's own
-- edges, so tilted, long or flat props are framed by their actual shape from any angle (a screen-aligned rectangle
-- around the projection misrepresents them). Ticks are clipped at the camera near plane so they stay when you are close.
-- A new target snaps in from a larger box, like an HL2 scanner lock.
FX.seenT = {}
local NEAR = 4
local function nearClip(a, b, eye, fwd)
	local da, db = (a - eye):Dot(fwd), (b - eye):Dot(fwd)
	if da < NEAR and db < NEAR then return nil end
	if da < NEAR then
		a = a + (b - a) * ((NEAR - da) / (db - da))
	elseif db < NEAR then
		b = a + (b - a) * ((NEAR - da) / (db - da))
	end
	return a, b
end

local function tick(a, b, eye, fwd, th)
	a, b = nearClip(a, b, eye, fwd)
	if not a then return end
	local p, q = a:ToScreen(), b:ToScreen()
	local dx, dy = q.x - p.x, q.y - p.y
	local l = msqrt(dx * dx + dy * dy)
	if l < 0.5 then return end
	local nx, ny = -dy / l, dx / l
	for k = 0, th - 1 do
		local o = k - (th - 1) / 2
		surface.DrawLine(p.x + nx * o, p.y + ny * o, q.x + nx * o, q.y + ny * o)
	end
end

local function bracket2d(ent, col, label, now, key)
	local mins, maxs = ent:OBBMins(), ent:OBBMaxs()
	local t0 = FX.seenT[key] or now
	FX.seenT[key] = t0
	local grow = 1 + (1 - outCubic((now - t0) / 0.22)) * 0.45
	local c = (mins + maxs) * 0.5
	local hx, hy, hz = (maxs.x - mins.x) * 0.5 * grow + 1.5, (maxs.y - mins.y) * 0.5 * grow + 1.5, (maxs.z - mins.z) * 0.5 * grow + 1.5
	local lx, ly, lz = mclamp(hx * 0.5, 1.5, 36), mclamp(hy * 0.5, 1.5, 36), mclamp(hz * 0.5, 1.5, 36)
	local eye, fwd = EyePos(), EyeAngles():Forward()
	local th = mmax(2, S(2))
	surface.SetDrawColor(col.r, col.g, col.b, col.a)
	local labelX, labelY
	for i = 0, 7 do
		local sx, sy, sz = (i % 2 == 0) and -1 or 1, (i % 4 < 2) and -1 or 1, i < 4 and -1 or 1
		local px, py, pz = c.x + sx * hx, c.y + sy * hy, c.z + sz * hz
		local corner = ent:LocalToWorld(Vector(px, py, pz))
		tick(corner, ent:LocalToWorld(Vector(px - sx * lx, py, pz)), eye, fwd, th)
		tick(corner, ent:LocalToWorld(Vector(px, py - sy * ly, pz)), eye, fwd, th)
		tick(corner, ent:LocalToWorld(Vector(px, py, pz - sz * lz)), eye, fwd, th)
		if label then
			local sp = corner:ToScreen()
			if sp.visible and (not labelY or sp.y < labelY) then labelX, labelY = sp.x, sp.y end
		end
	end
	if labelY then draw.SimpleText(label, "SSHL_LabelSm", labelX + S(3), labelY - S(4), col, TEXT_ALIGN_LEFT, TEXT_ALIGN_BOTTOM) end
end

local function drawBrackets(view, now)
	local seen = {}
	local base = view.base ~= 0 and Entity(view.base) or nil
	if base and IsValid(base) then
		seen.base = true
		bracket2d(base, ca(ORANGE, 255), "BASE", now, "base")
	end
	local order = {}
	for i, st in ipairs(view.stations or {}) do order[st.e] = i end
	local sel = {}
	for n, idx in ipairs(view.wheels or {}) do
		sel[idx] = true
		local e = Entity(idx)
		if IsValid(e) then
			seen[idx] = true
			bracket2d(e, ca(AMBER, 255), ("%d"):format(order[idx] or n), now, idx)
		end
	end
	-- What the next click would act on: white, or red when it would deselect.
	local e = LocalPlayer():GetEyeTrace().Entity
	if IsValid(e) and not e:IsWorld() and not e:IsPlayer() and e:EntIndex() ~= view.base then
		local idx = e:EntIndex()
		local key = "hover" .. idx
		seen[key] = true
		bracket2d(e, sel[idx] and ca(RED, 255) or ca(WHITE, 160 + 95 * msin(now * 6)), nil, now, key)
	end
	for k in pairs(FX.seenT) do if not seen[k] then FX.seenT[k] = nil end end
end

hook.Add("HUDPaint", "SmarterSuspensionFX_World2D", function()
	local now = RealTime()
	local v = FX.view
	if v and v.base and toolActive() then drawBrackets(v, now) else FX.seenT = {} end
	-- Click and build rings: expanding circles at their world point, in perspective.
	local list = FX.pulses
	local n = 0
	for i = 1, #list do
		local p = list[i]
		local t = (now - p.t0) / p.dur
		if t < 1 then
			n = n + 1
			list[n] = p
			local r, sp = pxRadius(p.pos, (p.s0 + (p.s1 - p.s0) * outCubic(t)) * 0.5)
			if sp.visible then
				local c = ca(p.col, 255 * (1 - t))
				ring2d(sp.x, sp.y, r, c)
				ring2d(sp.x, sp.y, r + 1, c)
			end
		end
	end
	for i = #list, n + 1, -1 do list[i] = nil end

	if FX.com and FX.baseHover and toolActive() then
		local sp = FX.com:ToScreen()
		if sp.visible then reticle2d(sp.x, sp.y, sizeAt(FX.com), ca(WHITE, 235)) end
	end
	if toolActive() and cvBool("crosshair") then FX.DrawCrosshair(now) end
end)

-- Crosshair: the stock tool-gun crosshair is the loudest "this is a GMod tool" tell, so while the tool is
-- out it is replaced by an HEV-style one: four amber ticks round a dot. It closes and turns white when the
-- aim is on something the tool can use (white = focus, same as the aimed line and the corner brackets).
hook.Add("HUDShouldDraw", "SmarterSuspensionFX_Crosshair", function(name)
	if name == "CHudCrosshair" and cvBool("crosshair") and toolActive() then return false end
end)

function FX.DrawCrosshair()
	local ply = LocalPlayer()
	local tr = IsValid(ply) and ply:GetEyeTrace()
	local ent = tr and tr.Entity
	local on = (IsValid(ent) and not ent:IsPlayer() and not ent:IsWorld()) or FX.hover ~= nil
	local want = on and S(4) or S(9)
	FX.xhGap = (FX.xhGap or want) + (want - (FX.xhGap or want)) * mmin(1, FrameTime() * 16)
	local gap, len = FX.xhGap, S(7)
	local cx, cy = mfloor(ScrW() / 2), mfloor(ScrH() / 2)
	local col = on and WHITE or AMBER
	local a = on and 255 or 190
	for pass = 1, 2 do -- pass 1: black drop shadow, pass 2: colour
		local o = pass == 1 and 1 or 0
		if pass == 1 then surface.SetDrawColor(0, 0, 0, 170) else surface.SetDrawColor(col.r, col.g, col.b, a) end
		surface.DrawRect(cx - gap - len + o, cy + o, len, 2)
		surface.DrawRect(cx + gap + o, cy + o, len, 2)
		surface.DrawRect(cx + o, cy - gap - len + o, 2, len)
		surface.DrawRect(cx + o, cy + gap + o, 2, len)
	end
end

-- Tool gun screen -------------------------------------------------------------------------------
function FX.ToolScreen(w, h)
	local now = RealTime()
	local v = FX.view or {}
	surface.SetDrawColor(0, 0, 0, 255)
	surface.DrawRect(0, 0, w, h)
	local step = stepOf(v)
	local big, sub, col = "1", "BASEPLATE", AMBER
	if step == 2 and not v.error then
		big, sub = tostring(#(v.wheels or {})), "WHEELS"
	elseif v.error then
		big, sub, col = "!", "CHECK HUD", RED
	elseif step == 3 then
		big, sub = "OK", "E + RMB TO DEPLOY"
	end
	draw.SimpleText("SMARTER SUSPENSION", "SSHL_ScrSub", w / 2, 24, ca(AMBER, 200), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 90)
	surface.DrawRect(16, 44, w - 32, 1)
	local a = 0.8 + 0.2 * msin(now * 4)
	draw.SimpleText(big, "SSHL_ScrBig", w / 2, h / 2 + 4, ca(col, 255 * a), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	draw.SimpleText(sub, "SSHL_ScrSub", w / 2, h / 2 + 58, ca(col, 200), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	for i = 1, 3 do
		local on = i <= step
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, on and (i == step and 255 * a or 255) or 50)
		surface.DrawRect(16 + (i - 1) * ((w - 32 - 12) / 3 + 6), h - 22, (w - 32 - 12) / 3, 8)
	end
	surface.SetDrawColor(0, 0, 0, 60)
	for yy = 0, h, 3 do surface.DrawRect(0, yy, w, 1) end
end

-- The spawn menu can be translucent, so menu boxes are solid: translucent black turns grey over it and the amber text washes out.
local MENU_BG, MENU_DIM = Color(10, 8, 4, 255), Color(78, 64, 20, 255)
local MENU_TXT = Color(255, 236, 160, 255) -- labels and notes: brighter than the amber used for values

-- Spawn menu: a live demo of the suspension you are tuning --------------------------------------
-- Side view of one wheel on the current sliders: the bounce uses the real frequency and damping
-- ratio, the rail leans back by the travel angle, and the trace on the right is the step response.
local function paintPreview(_, w, h)
	local now = RealTime()
	draw.RoundedBox(6, 0, 0, w, h, MENU_BG)
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 90)
	surface.DrawOutlinedRect(0, 0, w, h, 1)
	local f = mclamp(cvNum("frequency", 1.5), 0.3, 6)
	local z = mclamp(cvNum("damping_ratio", 0.7), 0.05, 1.5)
	local ang = math.rad(mclamp(cvNum("travel_angle", 0), 0, 45))
	local bump = mclamp(cvNum("bump_height", 12), 4, 40) * 0.9
	local period = 3.2
	local t = now % period
	local wn = TAU * f
	local function stepAt(tt)
		if z < 1 then
			local wd = wn * msqrt(1 - z * z)
			return 1 - mexp(-z * wn * tt) * (mcos(wd * tt) + z / msqrt(1 - z * z) * msin(wd * tt))
		end
		return 1 - mexp(-wn * tt) * (1 + wn * tt)
	end
	-- The wheel is kicked up by `bump` and settles back: displacement = bump * (1 - step).
	local d = bump * (1 - stepAt(t))
	local gx, gy, gw = 14, h - 26, w * 0.58
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 80)
	surface.DrawRect(gx, gy, gw - 14, 1)
	local cx = gx + (gw - 14) / 2
	local hullY = gy - 74
	draw.RoundedBox(3, cx - 52, hullY - 12, 104, 14, ca(AMBER, 55))
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 200)
	surface.DrawOutlinedRect(cx - 52, hullY - 12, 104, 14, 1)
	local tx, ty = -msin(ang), -mcos(ang) -- screen direction of "wheel rises" (up and back)
	local restX, restY = cx, gy - 18
	local wx, wy = restX + tx * d, restY + ty * d
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 120)
	surface.DrawLine(restX - tx * 10, restY - ty * 10, restX + tx * bump * 1.3, restY + ty * bump * 1.3)
	-- coil and damper from the hull bracket down to the wheel
	local ax, ay = restX + tx * 44, restY + ty * 44
	local turns, px, py = 7, ax, ay
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 255)
	for i = 1, turns * 2 do
		local u = i / (turns * 2)
		local sx = ax + (wx - ax) * u + ((i % 2 == 0) and 5 or -5) * (i < turns * 2 and 1 or 0)
		local sy = ay + (wy - ay) * u
		surface.DrawLine(px, py, sx, sy)
		px, py = sx, sy
	end
	local mx, my = ax + (wx - ax) * 0.5 + 12, ay + (wy - ay) * 0.5
	surface.SetDrawColor(WHITE.r, WHITE.g, WHITE.b, 200)
	surface.DrawLine(ax + 12, ay, mx, my)
	surface.DrawLine(mx, my, wx + 12, wy)
	-- wheel
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 255)
	local px2, py2 = wx + 17, wy
	for i = 1, 20 do
		local a = i / 20 * TAU
		local nx, ny = wx + mcos(a) * 17, wy + msin(a) * 17
		surface.DrawLine(px2, py2, nx, ny)
		px2, py2 = nx, ny
	end
	local spin = now * 5
	for k = 0, 2 do
		surface.DrawLine(wx, wy, wx + mcos(spin + k * 2.09) * 14, wy + msin(spin + k * 2.09) * 14)
	end
	-- step response trace
	local tx0, tw, ty0, th = w * 0.62, w * 0.34, 14, h - 30
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 60)
	surface.DrawRect(tx0, ty0 + th * 0.5, tw, 1)
	local lx, ly
	for i = 0, 60 do
		local y = ty0 + th * 0.5 - (stepAt(i / 60 * period) - 1) * th * 0.28 - th * 0.22
		local x = tx0 + i / 60 * tw
		if lx then
			surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 220)
			surface.DrawLine(lx, ly, x, y)
		end
		lx, ly = x, y
	end
	surface.SetDrawColor(WHITE.r, WHITE.g, WHITE.b, 180)
	surface.DrawRect(tx0 + (t / period) * tw, ty0, 1, th)
	draw.SimpleText("STEP RESPONSE", "SSHL_MenuSub", tx0, h - 14, ca(AMBER, 235), TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
end

function FX.Header(cp)
	local head = vgui.Create("DPanel")
	head:SetTall(40)
	head.Paint = function(_, w, h)
		draw.RoundedBox(6, 0, 0, w, h, MENU_BG)
		draw.SimpleText("SMARTER SUSPENSION", "SSHL_MenuTitle", 12, h / 2, AMBER, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 90)
		surface.DrawOutlinedRect(0, 0, w, h, 1)
	end
	cp:AddItem(head)
	local prev = vgui.Create("DPanel")
	prev:SetTall(132)
	prev.Paint = paintPreview
	cp:AddItem(prev)
end

function FX.Section(cp, tag, title)
	local p = vgui.Create("DPanel")
	p:SetTall(28)
	p.Paint = function(_, w, h)
		draw.RoundedBox(4, 0, 2, w, h - 4, MENU_BG)
		draw.SimpleText(tag, "SSHL_MenuSub", 10, h / 2, ca(AMBER, 230), TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		draw.SimpleText(string.upper(title), "SSHL_MenuSub", 36, h / 2, AMBER, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	end
	cp:AddItem(p)
	return p
end

-- Menu controls, painted like the HEV suit instead of stock Derma -------------------------------------
-- One shape language everywhere: rounded black boxes with a thin amber outline, amber text, white for
-- focus. Sliders are segmented meters like the suit's AUX POWER bar; right click resets to the default.
local function hoverOf(self)
	local want = (self:IsHovered() or self.drag) and 1 or 0
	self.hov = (self.hov or 0) + (want - (self.hov or 0)) * mmin(1, FrameTime() * 12)
	return self.hov
end

local function hevBox(w, h, hov, fillA)
	draw.RoundedBox(6, 0, 0, w, h, MENU_BG)
	if fillA and fillA > 0 then draw.RoundedBox(6, 0, 0, w, h, ca(AMBER, fillA)) end
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 70 + hov * 110)
	surface.DrawOutlinedRect(0, 0, w, h, 1)
end

function FX.Button(cp, label, cmd, primary)
	local p = vgui.Create("DPanel")
	p:SetTall(38)
	p:SetCursor("hand")
	p.flash = 0
	function p:OnMousePressed(code)
		if code ~= MOUSE_LEFT then return end
		RunConsoleCommand(cmd)
		self.flash = 1
		snd("common/wpn_select", 100, 0.3)
	end
	p.Paint = function(self, w, h)
		local hov = hoverOf(self)
		self.flash = mmax(0, self.flash - FrameTime() * 4)
		hevBox(w, h, hov, (primary and 34 or 0) + hov * 26 + self.flash * 90)
		draw.SimpleText(string.upper(label), "SSHL_MenuSub", w / 2, h / 2, hov > 0.5 and WHITE or MENU_TXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	end
	cp:AddItem(p)
	return p
end

function FX.Check(cp, label, cvar)
	local p = vgui.Create("DPanel")
	p:SetTall(28)
	p:SetCursor("hand")
	local function on() local cv = GetConVar(cvar) return cv and cv:GetBool() end
	function p:OnMousePressed(code)
		if code ~= MOUSE_LEFT then return end
		local was = on()
		RunConsoleCommand(cvar, was and "0" or "1")
		snd(was and "common/wpn_hudoff" or "common/wpn_select", 100, 0.25)
	end
	function p:PerformLayout()
		local h = mmax(28, #wrap(label, "SSHL_MenuSub", self:GetWide() - 46) * 21 + 13)
		if self:GetTall() ~= h then self:SetTall(h) local par = self:GetParent() if par then par:InvalidateLayout() end end
	end
	p.Paint = function(self, w, h)
		local hov = hoverOf(self)
		draw.RoundedBox(6, 0, 1, w, h - 2, MENU_BG)
		local bx, by = 10, 7
		draw.RoundedBox(3, bx, by, 14, 14, MENU_BG)
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 90 + hov * 140)
		surface.DrawOutlinedRect(bx, by, 14, 14, 1)
		if on() then
			surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 255)
			surface.DrawRect(bx + 3, by + 3, 8, 8)
		end
		local col = hov > 0.5 and WHITE or MENU_TXT
		for i, l in ipairs(wrap(label, "SSHL_MenuSub", w - 46)) do
			draw.SimpleText(l, "SSHL_MenuSub", 34, 6 + (i - 1) * 21, col, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
		end
	end
	cp:AddItem(p)
	return p
end

function FX.Slider(cp, label, cvar, lo, hi, dec)
	local SEGS = 32
	local p = vgui.Create("DPanel")
	p:SetTall(50)
	p:SetCursor("hand")
	p.seg = -1
	local function get() local cv = GetConVar(cvar) return cv and cv:GetFloat() or lo end
	function p:Apply()
		local x = self:CursorPos()
		local f = mclamp((x - 10) / mmax(1, self:GetWide() - 20), 0, 1)
		local m = 10 ^ (dec or 0)
		local v = mfloor((lo + f * (hi - lo)) * m + 0.5) / m
		if v ~= get() then RunConsoleCommand(cvar, tostring(v)) end
		local seg = mfloor(f * SEGS)
		if seg ~= self.seg then
			self.seg = seg
			snd("common/wpn_moveselect", 88 + seg * 1.2, 0.1)
		end
	end
	function p:OnMousePressed(code)
		if code == MOUSE_RIGHT then -- reset to the default
			local cv = GetConVar(cvar)
			if cv then RunConsoleCommand(cvar, cv:GetDefault()) end
			snd("common/wpn_hudoff", 100, 0.25)
			return
		end
		self.drag = true
		self:MouseCapture(true)
		self:Apply()
	end
	function p:OnMouseReleased() self.drag = false self:MouseCapture(false) end
	function p:OnCursorMoved() if self.drag then self:Apply() end end
	p.Paint = function(self, w, h)
		local hov = hoverOf(self)
		hevBox(w, h, hov)
		local v = get()
		draw.SimpleText(label, "SSHL_MenuSub", 10, 6, hov > 0.5 and WHITE or MENU_TXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
		draw.SimpleText(("%." .. (dec or 0) .. "f"):format(v), "SSHL_MenuSub", w - 10, 6, AMBER, TEXT_ALIGN_RIGHT, TEXT_ALIGN_TOP)
		local frac = hi > lo and mclamp((v - lo) / (hi - lo), 0, 1) or 0
		local gap = 2
		local sw = (w - 20 - (SEGS - 1) * gap) / SEGS
		for i = 0, SEGS - 1 do
			local lit = (i + 0.5) / SEGS <= frac or (i == 0 and frac > 0)
			if lit then surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 255) else surface.SetDrawColor(MENU_DIM.r, MENU_DIM.g, MENU_DIM.b, 255) end
			surface.DrawRect(10 + i * (sw + gap), h - 16, mmax(1, sw), 8)
		end
	end
	cp:AddItem(p)
	return p
end

function FX.Note(cp, text)
	local p = vgui.Create("DPanel")
	p:SetTall(20)
	function p:PerformLayout()
		local h = #wrap(text, "SSHL_MenuNote", self:GetWide() - 26) * 20 + 12
		if self:GetTall() ~= h then self:SetTall(h) local par = self:GetParent() if par then par:InvalidateLayout() end end
	end
	p.Paint = function(_, w, h)
		draw.RoundedBox(6, 0, 1, w, h - 2, MENU_BG)
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 140)
		surface.DrawRect(4, 6, 3, h - 12)
		for i, l in ipairs(wrap(text, "SSHL_MenuNote", w - 26)) do
			draw.SimpleText(l, "SSHL_MenuNote", 14, 6 + (i - 1) * 20, MENU_TXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
		end
	end
	cp:AddItem(p)
	return p
end
