-- Smarter Suspension client visuals, Half-Life 2 style.
-- Rules (full list in docs/DESIGN.md): look like the base game's HEV HUD (amber, rounded black boxes, weapon-selection slots,
-- HEV corner brackets), one shape language in the HUD and the menu, nothing that reads as a stock GMod tool (no hint panel,
-- stock crosshair, halo or Derma widgets), show physical things instead of numbers and keep exact numbers behind "aim at it".
-- Presentation only: it reads the preview the server sends.
local FX = {}
SmarterSuspensionFX = FX

local RealTime, FrameTime, ScrW, ScrH = RealTime, FrameTime, ScrW, ScrH
local mclamp, mmin, mmax, mfloor, msin, mcos, msqrt, mabs =
	math.Clamp, math.min, math.max, math.floor, math.sin, math.cos, math.sqrt, math.abs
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
-- Is this advanced dropdown open (the player sets it)? Closed ones, and all of them in the simple menu, are automatic.
local function manualOpen(name)
	if cvNum("advanced", 0) == 0 then return false end
	local cv = GetConVar("smarter_suspension_manual")
	local list = cv and cv:GetString() or ""
	return (" " .. list .. " "):find(" " .. name .. " ", 1, true) ~= nil
end

-- HL2 interface sounds (all base game).
local function snd(name, pitch, vol)
	if not cvBool("sounds") then return end
	local ply = LocalPlayer()
	if IsValid(ply) then ply:EmitSound(name, 70, pitch or 100, vol or 0.5, CHAN_STATIC) end
end

-- Text: every string is translated (lang.lua) before it is measured or drawn, so layout fits the language shown.
local Lang = include("smarter_suspension/lang.lua")
local L, upper = Lang.L, Lang.upper
FX.L = L
local function simpleText(text, ...) return draw.SimpleText(L(text), ...) end
local function textSize(text) return surface.GetTextSize(L(text)) end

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
	mk("SSHL_Label", 14, 700)
	mk("SSHL_LabelSm", 13, 700) -- smallest HUD text: 13 px at 1080p, scaled by HUD size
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
	simpleText(text, font, x + 1, y + 1, ca(color_black, col.a * 0.7), ax, ay)
	return simpleText(text, font, x, y, col, ax, ay)
end

-- Chinese has no spaces: a line may break between any two of its characters, but not before closing punctuation or
-- after an opening mark. Returns the pieces of one word that must stay whole.
local STICKS, OPENS = {}, { ["（"] = true, ["“"] = true }
for c in ("，。、：；！？）”"):gmatch("[\194-\244][\128-\191]*") do STICKS[c] = true end
local function pieces(word)
	if not word:find("[\227-\239]") then return { word } end
	local out, last, lastWide = {}, nil, false
	for c in word:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		local wide = c:byte() >= 227
		if last and (STICKS[c] or OPENS[last] or not (wide or lastWide or STICKS[last] or OPENS[c])) then out[#out] = out[#out] .. c
		else out[#out + 1] = c end
		last, lastWide = c, wide
	end
	return out
end

local wrapCache, wrapCount = {}, 0
local function wrap(text, font, maxw)
	text = L(text)
	local key = font .. "\1" .. maxw .. "\1" .. text
	local hit = wrapCache[key]
	if hit then return hit end
	if wrapCount > 96 then wrapCache, wrapCount = {}, 0 end
	surface.SetFont(font)
	local lines, cur = {}, ""
	for word in string.gmatch(text, "%S+") do
		for i, piece in ipairs(pieces(word)) do
			local try = cur == "" and piece or (cur .. (i == 1 and " " or "") .. piece)
			if surface.GetTextSize(try) > maxw and cur ~= "" then
				lines[#lines + 1] = cur
				cur = piece
			else
				cur = try
			end
		end
	end
	if cur ~= "" then lines[#lines + 1] = cur end
	wrapCache[key], wrapCount = lines, wrapCount + 1
	return lines
end

-- Hover text. The game's tooltip never breaks a line, so a long one runs off the screen: break it here.
function FX.Tip(p, text) p:SetTooltip(table.concat(wrap(text, "Default", 380), "\n")) end

-- The HL2 "[ KEY ]" capsule.
local function keyCap(x, cy, label, col)
	surface.SetFont("SSHL_Key")
	local tw, th = textSize(label)
	local w, h = tw + S(12), th + S(4)
	draw.RoundedBox(4, x, cy - h / 2, w, h, ca(color_black, 150))
	surface.SetDrawColor(col.r, col.g, col.b, col.a)
	surface.DrawOutlinedRect(x, cy - h / 2, w, h, 1)
	simpleText(label, "SSHL_Key", x + w / 2, cy, col, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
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
	if v.gen and not v.error then return 3 end -- only a baseplate: the tool makes the wheels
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
	simpleText("SUSPENSION ONLINE", "SSHL_MsgGlow", cx, cy, ca(AMBER, 200 * a), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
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
local STEPS = { "BASEPLATE", "WHEELS", "BUILD" }

local function statBox(x, y, w, label, value, col)
	local h = S(46)
	box(x, y, w, h)
	local num = tostring(value)
	simpleText(num, FX.fNumGlow, x + S(10), y + h / 2 + S(1), ca(col, 110), TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	simpleText(num, FX.fNum, x + S(10), y + h / 2 + S(1), col, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	simpleText(label, "SSHL_LabelSm", x + w - S(8), y + h - S(7), ca(col, 190), TEXT_ALIGN_RIGHT, TEXT_ALIGN_BOTTOM)
end

local function hintLine(y, parts, a)
	-- parts: list of { "key", "RMB" } or { "text", "to build" }
	local w = S(16)
	for _, p in ipairs(parts) do
		if p[1] == "key" then
			surface.SetFont("SSHL_Key")
			w = w + textSize(p[2]) + S(12) + S(6)
		else
			surface.SetFont("SSHL_Text")
			w = w + textSize(p[2]) + S(6)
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

-- the other way in, for a player who has not placed any wheels
local function noWheels(y, a)
	hintLine(y, { { "text", "No wheels?" }, { "key", "SHIFT" }, { "text", "+" }, { "key", "RMB" },
		{ "text", "your vehicle: the tool makes them" } }, a)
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
		simpleText(tostring(i), "SSHL_LabelSm", x0 + S(8), y + S(6), col, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
		simpleText(STEPS[i], "SSHL_Slot", x0 + w / 2, y + sh / 2 + S(1), col, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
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
	local job = FX.search
	if job and now - job.at < 3 then -- Optimize at work: how far, and what it has found
		local w, h, x = S(440), S(job.best > 0 and 52 or 34), ScrW() / 2
		box(x - w / 2, hy, w, h)
		shadowText(("Test driving suspensions: %d%%"):format(job.share * 100), "SSHL_Text", x, hy + S(6), AMBER, TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP)
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 50)
		surface.DrawRect(x - S(210), hy + S(25), S(420), S(3))
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 230)
		surface.DrawRect(x - S(210), hy + S(25), S(420) * smooth("search", job.share * 100) / 100, S(3))
		if job.best > 0 then
			shadowText(("Shakes %.0f\194\176/s so far, ordinary springs %.0f\194\176/s"):format(smooth("best", job.best), job.usual), "SSHL_Text", x, hy + S(31), WHITE, TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP)
		end
		hy = hy + h + S(6)
	end
	if step == 1 then
		hintLine(hy, { { "key", "RMB" }, { "text", "your vehicle (any part of it)" } }, open)
		noWheels(hy + S(36), open)
	elseif step == 2 and not view.error then
		hintLine(hy, { { "key", "LMB" }, { "text", "each wheel  (2 or more)" } }, open)
		if #(view.wheels or {}) == 0 then noWheels(hy + S(36), open) end
	elseif view.stations then
		local function message(w, col)
			local lines = wrap(w, "SSHL_Text", S(420))
			local h = #lines * S(18) + S(14)
			box(ScrW() / 2 - S(220), hy, S(440), h)
			for i, l in ipairs(lines) do
				shadowText(l, "SSHL_Text", ScrW() / 2, hy + S(7) + (i - 1) * S(18), col, TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP)
			end
			hy = hy + h + S(5)
		end
		for _, w in ipairs(view.warnings or {}) do message(w, AMBER) end
		if cvNum("show_notes", 0) ~= 0 then for _, w in ipairs(view.notes or {}) do message(w, WHITE) end end
		hintLine(hy, { { "key", "RMB" }, { "text", view.gen and "again: make these wheels and build" or "again: build the suspension" } }, open)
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
	link = { name = "WHEEL LINK", col = BLUE, w = 0.8, mat = false, tile = 96, scroll = 0 }, -- linked wheels: to the hub
	travel = { name = "TRAVEL", col = WHITE, w = 0.55, mat = false, tile = 96, scroll = 0 },
	-- generated wheels: settings that are distances, drawn as the distance itself (always shown, aim for the number)
	height = { name = "HULL HEIGHT", col = WHITE, w = 0.55, mat = false, tile = 96, scroll = 0, whole = true },
	track = { name = "TRACK", col = WHITE, w = 0.55, mat = false, tile = 96, scroll = 0, whole = true },
}
local ARM_STUB = 45
local rig, rigN = {}, 0
local stCenter, stTravel = {}, {}

local function addSeg(st, kind, a, b)
	rigN = rigN + 1
	local s = rig[rigN]
	if not s then s = {} rig[rigN] = s end
	s.st, s.kind, s.a, s.b, s.hb, s.hub = st, kind, a, b, b, nil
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
		local rad = st.r or (IsValid(wheel) and wheel:BoundingRadius()) or 20
		local up, dn = st.ul or bump, st.dl or mmax(st.p or 0, 3)
		stCenter[i] = c
		addSeg(i, "spring", c, st.sL and base:LocalToWorld(st.sL) or c + tW * springLen)
		local d1, d2 = aW * side + rW, aW * side - rW
		if st.a1 then -- a tailored layout: the real ends, or a stub toward them when they are far off
			d1, d2 = base:LocalToWorld(st.a1) - c, base:LocalToWorld(st.a2) - c
			if d1:Length() > 200 then d1 = d1:GetNormalized() * ARM_STUB end
			if d2:Length() > 200 then d2 = d2:GetNormalized() * ARM_STUB end
			addSeg(i, "arm", c, c + d1)
			addSeg(i, "arm", c, c + d2)
		else
			-- Arms show their direction as short stubs; the real ropes are R long and would stab through the floor.
			addSeg(i, "arm", c, c + d1 * mmin(k, ARM_STUB))
			addSeg(i, "arm", c, c + d2 * mmin(k, ARM_STUB))
		end
		if view.axles ~= 0 then addSeg(i, "axle", c - rW * (rad * 1.1), c + rW * (rad * 1.1)) end
		stTravel[i] = addSeg(i, "travel", c - tW * dn, c + tW * up)
	end
	for _, l in ipairs(view.links or {}) do -- shown while you aim at either wheel
		local a, b = view.stations[l[1]], view.stations[l[2]]
		if a and b then addSeg(l[1], "link", base:LocalToWorld(a.cL), base:LocalToWorld(b.cL)).hub = l[2] end
	end
	local g = view.gen
	if g then
		local function P(x, y, z) return base:LocalToWorld(view.fwd * x + view.right * y + view.up * z) end
		-- Hull height: the front corner of the hull straight down to the ground it will stand on
		addSeg(0, "height", P(g.x1, g.y1, g.z0), P(g.x1, g.y1, g.ground))
		-- Track: across the ground between the two rows' wheel centres, under the front wheels
		local yc, half, xf = (g.y0 + g.y1) / 2, (g.y1 - g.y0) / 2 + g.gap + g.w / 2, -1e9
		for _, st in ipairs(view.stations) do xf = mmax(xf, st.cL:Dot(view.fwd)) end
		addSeg(0, "track", P(xf, yc - half, g.ground), P(xf, yc + half, g.ground))
	end
end

local function drawRig(view, base, now)
	local hs = FX.hoverStation
	if hs and not view.stations[hs] then hs = nil end
	local fW = dir(base, view.fwd):GetNormalized()
	for idx = 1, rigN do
		local s = rig[idx]
		if s.kind == "spring" or KIND[s.kind].whole or s.st == hs or (s.kind == "link" and s.hub == hs) then -- everything else stays hidden until you aim at that wheel
			local def = KIND[s.kind]
			if def.mat then render.SetMaterial(def.mat) else render.SetColorMaterial() end
			local t0 = now * def.scroll
			local t1 = t0 + s.a:Distance(s.b) / def.tile
			local isHov = idx == FX.hover
			local col = isHov and WHITE or def.col
			render.DrawBeam(s.a, s.b, bw(s.a, def.w * (isHov and 1.5 or 1)), t0, t1, ca(col, 255))
			if KIND[s.kind].whole then -- end caps across the hull, so the gauge reads as a measured distance
				render.DrawBeam(s.a - fW * 6, s.a + fW * 6, bw(s.a, 0.55), 0, 1, ca(col, 255))
				render.DrawBeam(s.b - fW * 6, s.b + fW * 6, bw(s.b, 0.55), 0, 1, ca(col, 255))
			end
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

-- Generated wheels: the wheels deploying will make, at their place: the tyre model they will wear (its look) and, as a
-- wire sphere, the physics sphere that will touch the ground (wheel_shape.lua); and the ground the hull will stand on
-- (Hull height is the gap between them).
local Shape = include("smarter_suspension/wheel_shape.lua")
local function drawGenerated(view, base)
	local g = view.gen
	local fW, rW, uW = dir(base, view.fwd):GetNormalized(), dir(base, view.right):GetNormalized(), dir(base, view.up):GetNormalized()
	local ang = fW:AngleEx(uW)
	local model = g.model ~= "" and g.model or Shape.MODELS[1]
	for i, st in ipairs(view.stations) do
		local pos = base:LocalToWorld(st.cL)
		local col = FX.hoverStation == i and WHITE or AMBER
		local e = ghostFor("gen" .. i, model)
		if e then
			if e.ssTurn == nil then
				local mn, mx = e:GetModelBounds()
				e.ssTurn = mn and Angle(Shape.turnFor((Shape.axleOf(mn, mx)))) or Angle(0, 0, 0)
			end
			local _, a = LocalToWorld(Vector(0, 0, 0), e.ssTurn, pos, ang)
			e:SetPos(pos)
			e:SetAngles(a)
			e:SetupBones()
			render.MaterialOverride(matGhost)
			render.SetColorModulation(col.r / 255, col.g / 255, col.b / 255)
			render.SetBlend(0.6)
			e:DrawModel()
			render.SetBlend(1)
			render.SetColorModulation(1, 1, 1)
			render.MaterialOverride(nil)
		end
		render.DrawWireframeSphere(pos, st.r, 16, 10, ca(col, 110), true)
	end
	-- the ground: a faint plate under the whole vehicle at the height the wheels will hold it
	local yc, half = (g.y0 + g.y1) / 2, (g.y1 - g.y0) / 2 + g.gap + g.w + 8
	local function P(x, y) return base:LocalToWorld(view.fwd * x + view.right * y + view.up * g.ground) end
	local a, b, c, d = P(g.x0 - 8, yc - half), P(g.x1 + 8, yc - half), P(g.x1 + 8, yc + half), P(g.x0 - 8, yc + half)
	render.SetColorMaterial()
	render.DrawQuad(a, b, c, d, ca(AMBER, 14))
	render.DrawQuad(d, c, b, a, ca(AMBER, 14))
	for _, edge in ipairs({ { a, b }, { b, c }, { c, d }, { d, a } }) do
		render.DrawBeam(edge[1], edge[2], bw(edge[1], 0.35), 0, 1, ca(AMBER, 90))
	end
	return fW, rW, uW
end

-- The ghost hull: a see-through copy of the hull box playing the menu's motion preview in place (bump, turn, brake),
-- so the settings that are not distances (Firmness, damping, balance, Wheel mass) show what they do on the real
-- vehicle. Each point moves by z + x * pitch + y * roll (motion.lua), enlarged by the scene's labelled factor.
local function drawMotionHull(view, base)
	local c, sc, fr = FX.CurrentFrame(RealTime())
	if not (c and c.real and fr and c.hull) then FX.motionLabel = nil return end
	local fW, rW, uW = dir(base, view.fwd):GetNormalized(), dir(base, view.right):GetNormalized(), dir(base, view.up):GetNormalized()
	local com, hb, E = base:LocalToWorld(view.comL), c.hull, sc.exag
	local function P(x, y, z) return com + fW * x + rW * y + uW * (z + E * (fr.z + x * fr.th + y * fr.ph)) end
	local pts = {}
	for i = 0, 7 do
		pts[i] = P(i % 2 == 0 and hb.x0 or hb.x1, i % 4 < 2 and hb.y0 or hb.y1, i < 4 and hb.z0 or hb.z1)
	end
	local col = (fr.tip or 0) > 0.03 and RED or AMBER
	render.SetColorMaterial()
	for _, e in ipairs({ { 0, 1 }, { 2, 3 }, { 4, 5 }, { 6, 7 }, { 0, 2 }, { 1, 3 }, { 4, 6 }, { 5, 7 }, { 0, 4 }, { 1, 5 }, { 2, 6 }, { 3, 7 } }) do
		render.DrawBeam(pts[e[1]], pts[e[2]], bw(pts[e[1]], 0.45), 0, 1, ca(col, 150))
	end
	FX.motionLabel = { pos = P((hb.x0 + hb.x1) / 2, (hb.y0 + hb.y1) / 2, hb.z1 + 6), scene = sc, tip = (fr.tip or 0) > 0.03 }
end

function FX.Rig() return rig, rigN end -- for the headless test

function FX.DrawWorld(view)
	local now = RealTime()
	local base = Entity(view.base or 0)
	if view.stations and view.gen and IsValid(base) then drawGenerated(view, base) end
	if view.stations and IsValid(base) and cvBool("show_geometry") then
		buildRig(view, base)
		drawRig(view, base, now)
	else
		rigN = 0
	end
	if view.stations and IsValid(base) and cvBool("show_motion") then drawMotionHull(view, base) else FX.motionLabel = nil end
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
	local g = view.gen
	if s.kind == "height" and g then
		return { { "ABOVE GROUND", ("%d"):format(g.height) }, { "WHEELS", ("%d a side"):format(g.n) } }
	elseif s.kind == "track" and g then
		return { { "TRACK", ("%d"):format(g.y1 - g.y0 + 2 * g.gap + g.w) }, { "GAP", ("%d"):format(g.gap) },
			{ "WHEEL SIZE", ("%d"):format(g.d) } }
	end
	local st = view.stations[s.st]
	if s.kind == "spring" then
		return { { "STIFFNESS", ("%d"):format(st.k or 0) }, { "DAMPING", ("%d"):format(st.c or 0) },
			{ "PRELOAD", ("%.1f"):format(st.p or 0) }, { "CARRIES", ("%d kg"):format(st.m or 0) },
			{ "BOUNCE", ("%.2f Hz"):format(st.f or 0) } }
	elseif s.kind == "arm" then
		return { { "ROPE", "rigid" }, { "LENGTH", ("%d"):format(st.a1 and (st.a1 - st.cL):Length() or view.armLength or 1000) },
			{ "HOLDS", "wheel in place" } }
	elseif s.kind == "axle" then
		return { { "SPINS FREELY", "about this line" }, { "OTHER ROTATION", "locked" } }
	end
	return { { "BUMP", st.ul and ("%.1f  stop"):format(st.ul) or "design only" },
		{ "DROOP", st.dl and ("%.1f  stop"):format(st.dl) or ("%.1f  spring free"):format(st.p or 0) },
		not st.a1 and { "TRAVEL ANGLE", ("%.0f deg"):format(view.angle or 0) } or nil }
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
		if s.kind == "spring" or KIND[s.kind].whole or s.st == prev then -- hidden lines cannot be aimed at until their wheel is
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
	local whole = seg and KIND[seg.kind] and KIND[seg.kind].whole
	if (FX.cardA or 0) < 0.03 or not seg or not (whole or view.stations[seg.st]) then return end
	local rows = cardRows(view, seg)
	local w, h = S(210), S(30) + #rows * S(15)
	local x, y = cx + S(30), cy - h / 2
	surface.SetAlphaMultiplier(FX.cardA)
	box(x, y, w, h, 140)
	simpleText(whole and KIND[seg.kind].name or ("WHEEL %d  -  %s"):format(seg.st, KIND[seg.kind].name), "SSHL_LabelSm", x + S(10), y + S(7),
		ca(AMBER, 230), TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
	for i, r in ipairs(rows) do
		local ry = y + S(24) + (i - 1) * S(15)
		simpleText(r[1], "SSHL_LabelSm", x + S(10), ry, ca(AMBER, 210), TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
		simpleText(r[2], "SSHL_Label", x + w - S(10), ry, AMBER, TEXT_ALIGN_RIGHT, TEXT_ALIGN_TOP)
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
	if labelY then simpleText(label, "SSHL_LabelSm", labelX + S(3), labelY - S(4), col, TEXT_ALIGN_LEFT, TEXT_ALIGN_BOTTOM) end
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
	local ml = FX.motionLabel -- the ghost hull's enlarged motion is always labelled, like the menu preview
	if ml and toolActive() then
		local sp = ml.pos:ToScreen()
		if sp.visible then
			shadowText(ml.tip and "ROLLING OVER" or ml.scene.tab, "SSHL_LabelSm", sp.x, sp.y - S(8), ml.tip and RED or AMBER,
				TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM)
			shadowText(("MOTION x%d"):format(ml.scene.exag), "SSHL_LabelSm", sp.x, sp.y + S(6), ca(AMBER, 200),
				TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM)
		end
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
		big, sub = "OK", "RMB AGAIN TO BUILD"
	end
	simpleText("SMARTER SUSPENSION", "SSHL_ScrSub", w / 2, 24, ca(AMBER, 200), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 90)
	surface.DrawRect(16, 44, w - 32, 1)
	local a = 0.8 + 0.2 * msin(now * 4)
	simpleText(big, "SSHL_ScrBig", w / 2, h / 2 + 4, ca(col, 255 * a), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	simpleText(sub, "SSHL_ScrSub", w / 2, h / 2 + 58, ca(col, 200), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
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
local MENU_ON = Color(40, 32, 8, 255) -- a lit row
-- Every text/background pair the menu draws, for the contrast check in tests/test_fx_smoke.lua.
FX.TEXT_PAIRS = { { MENU_TXT, MENU_BG }, { AMBER, MENU_BG }, { AMBER, MENU_ON }, { MENU_TXT, MENU_ON }, { MENU_BG, AMBER },
	{ WHITE, MENU_BG }, { RED, MENU_BG } }

-- Spawn menu: how the suspension will actually move ---------------------------------------------------
-- A looping animation of the selected vehicle (or an example tank before anything is selected) on the current
-- settings, from motion.lua: over a bump (side view), through a hard turn (rear view) and under a hard stop
-- (side view). Underneath, the four things that matter in plain words. Vertical motion is enlarged by a fixed,
-- labelled factor per scene so settings stay comparable. Click a tab to hold that scene; click it again to cycle.
local SSMath = include("smarter_suspension/math.lua")
local Motion = include("smarter_suspension/motion.lua")
local Handling = include("smarter_suspension/handling.lua")
if CreateClientConVar then
	CreateClientConVar("smarter_suspension_reduce_motion", "0", true, false, "Show the menu motion preview as still pictures", 0, 1)
end

local SCENES = {
	{ kind = "bump", tab = "BUMP", idle = "DRIVING OVER A BUMP", exag = 2 },
	{ kind = "turn", tab = "TURN", idle = "DRIVING STRAIGHT", active = "HARD LEFT TURN", exag = 5 },
	{ kind = "brake", tab = "BRAKE", idle = "ROLLING", active = "HARD STOP", exag = 5 },
}
FX.motion = { scene = 1, pinned = false, t0 = 0 }
local TAB_H, ANIM_H, ROW_H, FOOT_H, TURN_H = 32, 150, 26, 26, 20
FX.PREVIEW_H = TAB_H + 6 + ANIM_H + 8 + 8 * ROW_H + 4 + #Handling.SPEEDS * TURN_H + FOOT_H

-- The selected vehicle in the model's frame: x forward, y right, z up, all from the sprung centre of mass. Wheel
-- heights and radii are real, so big wheels, wheels above the hull or a hull slung low all draw and behave as built.
local function axisRange(mn, mx, ax)
	local lo, hi = 0, 0
	for _, k in ipairs({ "x", "y", "z" }) do
		local p, q = ax[k] * mn[k], ax[k] * mx[k]
		lo, hi = lo + mmin(p, q), hi + mmax(p, q)
	end
	return lo, hi
end

local function vehicleFromView(v)
	local veh = { mass = v.mass or 1000, wheelMass = v.wheelMass or 0, swing = v.swing or 0, stations = {} }
	local hsum, rsum = 0, 0
	local x0, x1, y0, y1, zs = 1e9, -1e9, 1e9, -1e9, 0
	for i, s in ipairs(v.stations) do
		local d = s.cL - v.comL
		local st = { x = d:Dot(v.fwd), y = d:Dot(v.right), z = d:Dot(v.up), r = s.r or 20, k = s.k, c = s.c, m = s.m, wm = s.wm }
		if (s.m or 1) > 0 then veh.stations[#veh.stations + 1] = st end -- 0: held clear of the ground, carries nothing
		hsum, rsum = hsum - st.z, rsum + st.r
		x0, x1, y0, y1, zs = mmin(x0, st.x - st.r), mmax(x1, st.x + st.r), mmin(y0, st.y), mmax(y1, st.y), zs + st.z
	end
	local n = #v.stations
	veh.h = hsum / n -- may be negative: wheel centres above the weight
	veh.radius = mmax(4, rsum / n)
	-- hull: the baseplate's own box when the client has it, otherwise a plain box between the wheel rows
	local base = Entity and Entity(v.base or 0)
	if IsValid(base) and base.OBBMins then
		local mn, mx, c0 = base:OBBMins(), base:OBBMaxs(), v.comL
		local a0, a1 = axisRange(mn, mx, v.fwd)
		local b0, b1 = axisRange(mn, mx, v.right)
		local c0lo, c0hi = axisRange(mn, mx, v.up)
		local cx, cy, cz = c0:Dot(v.fwd), c0:Dot(v.right), c0:Dot(v.up)
		veh.hull = { x0 = a0 - cx, x1 = a1 - cx, y0 = b0 - cy, y1 = b1 - cy, z0 = c0lo - cz, z1 = c0hi - cz }
	else
		local r = veh.radius
		veh.hull = { x0 = x0, x1 = x1, y0 = y0 + 0.4 * r, y1 = y1 - 0.4 * r, z0 = zs / n - 0.1 * r, z1 = zs / n + 1.1 * r }
		if veh.hull.y1 - veh.hull.y0 < r then veh.hull.y0, veh.hull.y1 = y0, y1 end
	end
	return veh
end

-- The example tank's settings: each one the player's if its dropdown is open, else automatic (sv_core.lua SS.Knobs).
local function exampleSettings()
	local f = manualOpen("frequency") and mclamp(cvNum("frequency", 3), 0.1, 10) or nil
	local b = manualOpen("bias") and cvNum("bias", 0) or nil
	return f, b, manualOpen("damping_ratio") and cvNum("damping_ratio", 0.45) or Motion.SIMPLE.zeta,
		manualOpen("equal_stiffness") and cvNum("equal_stiffness", 0) ~= 0 and SSMath.MODE_STIFFNESS or SSMath.MODE_FREQUENCY,
		manualOpen("override_constant") and cvNum("override_constant", 0) or 0,
		manualOpen("override_damping") and cvNum("override_damping", 0) or 0
end

local function exampleKey()
	local f, b, z, mode, oc, od = exampleSettings()
	return ("%g|%s|%s|%g|%g|%g|%g"):format(cvNum("firmness", 50), tostring(f), tostring(b), z, mode, oc, od)
end

-- The example tank on the current settings. Frequency and bias are solved from Firmness exactly as the server does for
-- a real vehicle (sv_core.lua SS.Plan) unless their dropdowns are open, so the preview matches what Build will make.
local function exampleVehicle()
	local f, b, z, mode, oc, od = exampleSettings()
	local function build(ff, bb)
		return Motion.example(SSMath.plan, { frequency = ff, damping_ratio = z, mode = mode, bias = bb,
			override_constant = oc, override_damping = od })
	end
	if f and b then return build(f, b) end
	return build(Motion.simpleTune(build, cvNum("firmness", 50), f, b))
end
FX.Motion = Motion -- the menu's Firmness description reads the target lean from it

-- One wheel per column for each view: the near (right) side for the side view, the rearmost for the rear view.
local function columns(veh, axis, pick)
	local best = {}
	for i, s in ipairs(veh.stations) do
		local key = mfloor(s[axis] / 4 + 0.5)
		if not best[key] or pick(s, veh.stations[best[key]]) then best[key] = i end
	end
	local out = {}
	for _, i in pairs(best) do out[#out + 1] = i end
	table.sort(out, function(a, b) return veh.stations[a][axis] < veh.stations[b][axis] end)
	return out
end

local cache = {}
local function motionData()
	local v = FX.view
	local real = (v and v.stations and #v.stations >= 2 and v.comL ~= nil and v.fwd ~= nil) and true or false
	local bump = mclamp(cvNum("bump_height", 12), 4, 40)
	local key = (real and tostring(v) or exampleKey()) .. "|" .. bump
	local now = RealTime()
	if key == cache.key or (cache.key and now - cache.at < 0.12) then return cache end -- rebuild at most ~8 times a second
	local veh = real and vehicleFromView(v) or exampleVehicle()
	local c = { key = key, at = now, veh = veh, real = real, bump = bump, frames = {}, peak = {} }
	c.metrics = Motion.metrics(veh, { bump = bump })
	if v.feel then c.metrics.lean, c.metrics.dive = v.feel[4], v.feel[5] end -- the driving simulator knows the slanted ropes, this model does not
	-- handling: grip, skid-steer, climbing, turns at speed (handling.lua); the tyres' friction comes from the server,
	-- the example tank wears the generated wheels' jeeptire (1.337)
	local car = real and (v.axles or 1) == 0
	c.handling = Handling.analyse(veh, c.metrics, { mu = real and (v.mu or 0) > 0 and v.mu or 1.337, G = Motion.G })
	c.hwords = Handling.words(c.handling, car)
	c.words = Motion.words(c.metrics, c.handling.mu) -- RISKY: tips before the tyres slide
	local _, _, x0, x1, y0, y1 = Motion.inertia(veh)
	c.x0, c.x1, c.y0, c.y1, c.r = x0, x1, y0, y1, veh.radius or 20
	local hb = veh.hull or { x0 = x0 - c.r, x1 = x1 + c.r, y0 = y0, y1 = y1, z0 = -0.5 * c.r, z1 = 0.5 * c.r }
	c.hull = hb
	c.ground, c.top = 1e9, hb.z1
	c.ax0, c.ax1, c.ay0, c.ay1 = hb.x0, hb.x1, hb.y0, hb.y1
	for _, s in ipairs(veh.stations) do
		s.z, s.r = s.z or -veh.h, s.r or c.r
		c.ground = mmin(c.ground, s.z - s.r)
		c.top = mmax(c.top, s.z + 1.6 * s.r)
		c.ax0, c.ax1 = mmin(c.ax0, s.x - s.r), mmax(c.ax1, s.x + s.r)
		c.ay0, c.ay1 = mmin(c.ay0, s.y - 0.35 * s.r), mmax(c.ay1, s.y + 0.35 * s.r)
	end
	c.top = c.top + bump -- headroom for the enlarged bump
	c.front, c.right = x1, y1
	c.side = columns(veh, "x", function(a, b) return a.y > b.y end)
	c.rear = columns(veh, "y", function(a, b) return a.x < b.x end)
	for i, sc in ipairs(SCENES) do
		local F = Motion.scene(veh, sc.kind, { bump = bump })
		c.bumpLen = c.bumpLen or F.bumpLen
		local dist, best, bestV = 0, 1, -1
		for fi, fr in ipairs(F) do
			-- distance travelled (wheel spin, road scroll); braking slows the scroll
			dist = dist + F.speed / Motion.FPS * (sc.kind == "brake" and (1 - 0.9 * fr.a) or 1)
			fr.dist = dist
			if sc.kind == "bump" then fr.bx = x1 - (F.speed * fr.t - F.lead) end
			local reach = mabs(fr.z) + mabs(fr.th) * (x1 - x0) / 2 + mabs(fr.ph) * (y1 - y0) / 2
			if reach > bestV then best, bestV = fi, reach end
		end
		c.frames[i] = F
		c.peak[i] = sc.kind == "bump" and best or mmin(#F, mfloor(1.9 * Motion.FPS))
	end
	cache = c
	return c
end
FX.MotionData = motionData -- for the headless test

-- The preview's clock, shared by the menu and the ghost hull in the world, so both play the same scene at the same
-- moment: scenes cycle unless one is held (click its tab), Still pictures shows each scene's biggest moment.
function FX.CurrentFrame(now)
	local ms, c = FX.motion, motionData()
	local still = cvNum("reduce_motion", 0) ~= 0
	local F = c.frames[ms.scene]
	local t = now - ms.t0
	if not still and t > F.dur + 0.6 then
		if not ms.pinned then ms.scene = ms.scene % #SCENES + 1 end
		ms.t0, t = now, 0
		F = c.frames[ms.scene]
	end
	return c, SCENES[ms.scene], F[still and c.peak[ms.scene] or mmin(#F, mfloor(t * Motion.FPS) + 1)], t, F, still
end

-- Drawing helpers (no allocation) --------------------------------------------------------------------
local function mix(a, b, t, alpha)
	t = mclamp(t, 0, 1)
	local o = ca(a, alpha or 255)
	o.r, o.g, o.b = a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t
	return o
end

local function ringLine(x, y, r, seg)
	local px, py = x + r, y
	for i = 1, seg do
		local a = i / seg * TAU
		local nx, ny = x + mcos(a) * r, y + msin(a) * r
		surface.DrawLine(px, py, nx, ny)
		px, py = nx, ny
	end
end

-- A coil spring from (ax, ay) to (bx, by): it visibly bunches up as it compresses.
local function coil(ax, ay, bx, by, wd, turns)
	local dx, dy = bx - ax, by - ay
	local len = msqrt(dx * dx + dy * dy)
	if len < 1 then return end
	local nx, ny = -dy / len * wd, dx / len * wd
	local px, py = ax, ay
	for i = 1, turns * 2 do
		local u = i / (turns * 2)
		local side = i < turns * 2 and ((i % 2 == 0) and 1 or -1) or 0
		local x, y = ax + dx * u + nx * side, ay + dy * u + ny * side
		surface.DrawLine(px, py, x, y)
		surface.DrawLine(px + 1, py, x + 1, y)
		px, py = x, y
	end
end

local POLY = { { x = 0, y = 0 }, { x = 0, y = 0 }, { x = 0, y = 0 }, { x = 0, y = 0 } }
local function springCol(comp, E, restUnits)
	-- squashed springs heat from amber to red (their coils also bunch up, so colour is never the only cue)
	local t = comp * E / restUnits * 1.6
	local o = mix(AMBER, RED, t)
	surface.SetDrawColor(o.r, o.g, o.b, 255)
end

-- two arrowheads pointing along sgn (-1 = left)
local function chevron(x, y, sz, sgn, a)
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, a)
	for k = 0, 1 do
		local ox = x + k * sz * 0.9 * sgn
		surface.DrawLine(ox, y, ox - sz * 0.6 * sgn, y - sz * 0.6)
		surface.DrawLine(ox, y, ox - sz * 0.6 * sgn, y + sz * 0.6)
		surface.DrawLine(ox + 1, y, ox + 1 - sz * 0.6 * sgn, y - sz * 0.6)
		surface.DrawLine(ox + 1, y, ox + 1 - sz * 0.6 * sgn, y + sz * 0.6)
	end
end

-- Views. Real proportions: the hull box, wheel sizes and heights come from the vehicle (or the example tank); only
-- the motion is enlarged. pos(a, z) maps a position across the view (x in the side view, y in the rear view) and a
-- height from the weight to the screen; T() then turns the whole picture about the wheel line when it rolls over.
local VS, VCX, VGY, VG = 1, 0, 0, 0 -- scale, screen x of a = 0, screen y of the ground, ground height
local TPX, TPY, TPC, TPS = 0, 0, 1, 0
local function pos(a, z) return VCX + a * VS, VGY - (z - VG) * VS end
local function T(x, y)
	local dx, dy = x - TPX, y - TPY
	return TPX + dx * TPC - dy * TPS, TPY + dx * TPS + dy * TPC
end

local function fitView(c, X, Y, W, H, a0, a1)
	VG = c.ground
	VS = mmin(W * 0.84 / mmax(1, a1 - a0), (H - 44) / mmax(1, c.top - VG))
	VCX = X + W / 2 - (a0 + a1) / 2 * VS
	VGY = Y + H - 16
end

local function setTip(fr, pivotA)
	local psi = mmin(fr.tip or 0, 1.0)
	TPX, TPY = pos(pivotA, VG)
	TPC, TPS = mcos(psi), msin(psi)
end

local function lineT(x1, y1, x2, y2)
	local a, b = T(x1, y1)
	local c2, d = T(x2, y2)
	surface.DrawLine(a, b, c2, d)
end

-- A box from four screen corners (clockwise from top left), turned by T; fill alpha 0 = outline only.
local function boxT(x1, y1, x2, y2, x3, y3, x4, y4, fillCol, lineA, thick)
	POLY[1].x, POLY[1].y = T(x1, y1)
	POLY[2].x, POLY[2].y = T(x2, y2)
	POLY[3].x, POLY[3].y = T(x3, y3)
	POLY[4].x, POLY[4].y = T(x4, y4)
	if fillCol then
		draw.NoTexture()
		surface.SetDrawColor(fillCol.r, fillCol.g, fillCol.b, fillCol.a)
		surface.DrawPoly(POLY)
	end
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, lineA)
	for i = 1, 4 do
		local p, q = POLY[i], POLY[i % 4 + 1]
		surface.DrawLine(p.x, p.y, q.x, q.y)
		if thick then surface.DrawLine(p.x + 1, p.y, q.x + 1, q.y) end
	end
end

-- The hull box with its rest pose as a dim ghost. disp(a) = enlarged hull movement (pixels, up +) at view position a.
local HULL_FILL = Color(AMBER.r, AMBER.g, AMBER.b, 50)
local function hullView(a0, a1, z0, z1, d0, d1)
	local lx, ty = pos(a0, z1)
	local rx, by = pos(a1, z0)
	boxT(lx, ty, rx, ty, rx, by, lx, by, nil, 50)
	boxT(lx, ty - d0, rx, ty - d1, rx, by - d1, lx, by - d0, HULL_FILL, 240, true)
end

local function wheelSide(sx, sy, R, spin)
	local x, y = T(sx, sy)
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 255)
	ringLine(x, y, R, 28)
	ringLine(x, y, R - 1, 28)
	for q = 0, 2 do
		local a = -spin + q * 2.094
		surface.DrawLine(x, y, x + mcos(a) * R * 0.8, y + msin(a) * R * 0.8)
	end
	surface.SetDrawColor(BLUE.r, BLUE.g, BLUE.b, 255)
	ringLine(x, y, mmax(2, R * 0.18), 10)
end

-- A strut: coil from the wheel up to its anchor on the hull, heating red as it squashes.
local function strut(hx, hy, ax, ay, comp, E, rest, wd)
	springCol(comp, E, rest)
	local a, b = T(hx, hy)
	local c2, d = T(ax, ay)
	coil(a, b, c2, d, mmax(3, wd), 6)
end

-- Side view (front to the right): road, hull, near-side wheels and their struts.
local function drawSide(c, fr, E, X, Y, W, H)
	fitView(c, X, Y, W, H, c.ax0, c.ax1)
	setTip(fr, c.front) -- a hard stop can tip it over the front wheels
	local k = VS * E
	local _, gy = pos(0, VG)
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 210)
	local px, py
	for i = 0, 48 do
		local sx = X + 4 + (W - 8) * i / 48
		local u = fr.bx and Motion.bumpAt((sx - VCX) / VS - fr.bx, c.bump, c.bumpLen) or 0
		local sy = gy - u * k
		if px then surface.DrawLine(px, py, sx, sy) surface.DrawLine(px, py + 1, sx, sy + 1) end
		px, py = sx, sy
	end
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 70)
	local off = (fr.dist * VS) % 16
	for hx = X + 12 - off, X + W - 6, 16 do surface.DrawLine(hx, gy + 4, hx - 5, gy + 10) end
	local hb = c.hull
	hullView(hb.x0, hb.x1, hb.z0, hb.z1, (fr.z + hb.x0 * fr.th) * k, (fr.z + hb.x1 * fr.th) * k)
	for _, i in ipairs(c.side) do
		local st = c.veh.stations[i]
		local R = st.r * VS
		local sx, sy = pos(st.x, st.z)
		local wy = sy - fr.u[i] * k
		local ax, ay = pos(st.x, st.z + 1.3 * st.r)
		ay = ay - (fr.z + st.x * fr.th + st.y * fr.ph) * k
		wheelSide(sx, wy, R, fr.dist / st.r)
		strut(sx, wy, ax, ay, fr.comp[i], E, 1.3 * st.r, R * 0.3)
	end
end

-- Rear view (right side on the right): hull, tyres seen from behind, struts.
local function drawRear(c, fr, E, X, Y, W, H)
	fitView(c, X, Y, W, H, c.ay0, c.ay1)
	setTip(fr, c.right) -- a hard left turn can roll it over the right-hand wheels
	local k = VS * E
	local _, gy = pos(0, VG)
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 210)
	surface.DrawRect(X + 4, gy, W - 8, 2)
	local hb = c.hull
	hullView(hb.y0, hb.y1, hb.z0, hb.z1, (fr.z + hb.y0 * fr.ph) * k, (fr.z + hb.y1 * fr.ph) * k)
	for _, i in ipairs(c.rear) do
		local st = c.veh.stations[i]
		local R = st.r * VS
		local tw = mmax(6, 0.6 * R)
		local sx, sy = pos(st.y, st.z)
		boxT(sx - tw / 2, sy - R, sx + tw / 2, sy - R, sx + tw / 2, sy + R, sx - tw / 2, sy + R, MENU_BG, 255, true)
		local step = mmax(4, R * 0.4)
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 110)
		for ty = sy - R + (fr.dist * VS) % step, sy + R - 2, step do lineT(sx - tw / 2 + 3, ty, sx + tw / 2 - 3, ty) end
		-- seen from behind the spring stands on the tyre's top, so it never covers the tyre
		local ax, ay = pos(st.y, st.z + 1.6 * st.r)
		ay = ay - (fr.z + st.x * fr.th + st.y * fr.ph) * k
		strut(sx, sy - R, ax, ay, fr.comp[i], E, 0.6 * st.r, tw * 0.4)
	end
	-- turning left: chevrons point the way the hull is going, its weight swings to the right
	if fr.a > 0.02 then chevron(X + 14, Y + 40, 10, -1, 255 * fr.a) end
end

local function paintPreview(self, w, h)
	local now = RealTime()
	local ms = FX.motion
	draw.RoundedBox(6, 0, 0, w, h, MENU_BG)
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 90)
	surface.DrawOutlinedRect(0, 0, w, h, 1)
	local c, sc, fr, t, F, still = FX.CurrentFrame(now)

	-- scene tabs, HEV weapon-slot style
	local tw = (w - 12) / #SCENES
	for i, s2 in ipairs(SCENES) do
		local tx, act = 6 + (i - 1) * tw, i == ms.scene
		draw.RoundedBox(4, tx + 2, 5, tw - 4, TAB_H - 6, act and AMBER or MENU_BG)
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, act and 255 or 120)
		surface.DrawOutlinedRect(tx + 2, 5, tw - 4, TAB_H - 6, 1)
		simpleText(s2.tab, "SSHL_MenuSub", tx + tw / 2, 5 + (TAB_H - 6) / 2, act and MENU_BG or MENU_TXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
		if act and (ms.pinned or still) then -- held: a pause mark
			surface.SetDrawColor(MENU_BG.r, MENU_BG.g, MENU_BG.b, 255)
			surface.DrawRect(tx + tw - 20, 11, 3, TAB_H - 18)
			surface.DrawRect(tx + tw - 14, 11, 3, TAB_H - 18)
		end
	end

	-- the animation
	local X, Y, W, H = 6, TAB_H + 4, w - 12, ANIM_H
	surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 50)
	surface.DrawOutlinedRect(X, Y, W, H, 1)
	if sc.kind == "turn" then drawRear(c, fr, sc.exag, X, Y, W, H) else drawSide(c, fr, sc.exag, X, Y, W, H) end
	local live = sc.active and fr.a > 0.05
	local rolling = (fr.tip or 0) > 0.03
	simpleText(rolling and "ROLLING OVER" or (live and sc.active or sc.idle), "SSHL_MenuNote", X + 8, Y + 6,
		rolling and RED or (live and AMBER or MENU_TXT), TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
	simpleText(("MOTION x%d"):format(sc.exag), "SSHL_MenuNote", X + W - 8, Y + 6, MENU_TXT, TEXT_ALIGN_RIGHT, TEXT_ALIGN_TOP)
	if not still then
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 160)
		surface.DrawRect(X + 1, Y + H - 3, (W - 2) * mclamp(t / F.dur, 0, 1), 2)
	end

	-- the readout: what you will feel, in words, lit for the scene that shows it
	local m, wd = c.metrics, c.words
	local tips = m.tips
	local rows = {
		{ "SPRINGS", ("%.1f Hz"):format(m.freq), wd.freq, true },
		{ "SETTLES", ("%.1f s"):format(m.settle), wd.bounce, sc.kind == "bump" },
		{ "LEAN", tips and "--" or ("%.1f\194\176"):format(m.lean), wd.lean, sc.kind == "turn" },
		{ "DIVE", tips and "--" or ("%.1f\194\176"):format(m.dive), wd.dive, sc.kind == "brake" },
		{ "TIPS AT", ("%.1f g"):format(m.tip), wd.tip, sc.kind ~= "bump" and m.tip < 1 },
		{ "GRIP", ("%.2f g"):format(c.handling.corner), c.hwords.corner, sc.kind ~= "bump" },
		{ "STEERING", c.hwords.steer == "STEERED" and "--" or ("%.1f"):format(c.handling.steer), c.hwords.steer, sc.kind == "turn" },
		{ "CLIMBS", ("%d u"):format(c.handling.climb), c.hwords.climb, sc.kind == "bump" },
	}
	local ry = Y + H + 6
	for _, row in ipairs(rows) do
		local on = row[4]
		draw.RoundedBox(4, 6, ry, w - 12, ROW_H - 3, on and MENU_ON or MENU_BG)
		if on then surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 255) surface.DrawRect(6, ry + 4, 3, ROW_H - 11) end
		local cy = ry + (ROW_H - 3) / 2
		local bad = row[3] == "TIPS OVER" or row[3] == "TOPPLES" or row[3] == "RISKY" or row[3] == "TIPS FIRST"
			or row[3] == "WON'T PIVOT"
		simpleText(row[1], "SSHL_MenuSub", 16, cy, MENU_TXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		simpleText(row[2], "SSHL_MenuSub", 112, cy, AMBER, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER) -- own column: never touches the word
		simpleText(row[3], "SSHL_MenuSub", w - 14, cy, bad and RED or AMBER, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
		ry = ry + ROW_H
	end
	-- the tightest turn at each speed before it slides (or tips), in units
	ry = ry + 4
	for _, tr in ipairs(c.handling.turns) do
		local cy = ry + TURN_H / 2
		simpleText(("AT %d KM/H"):format(tr.kmh), "SSHL_MenuNote", 16, cy, MENU_TXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		simpleText(("RADIUS %d u"):format(tr.radius), "SSHL_MenuNote", 112, cy, sc.kind == "turn" and AMBER or MENU_TXT,
			TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		simpleText(c.hwords.turn, "SSHL_MenuNote", w - 14, cy, c.handling.slidesFirst and MENU_TXT or RED, TEXT_ALIGN_RIGHT,
			TEXT_ALIGN_CENTER)
		ry = ry + TURN_H
	end
	local foot = c.real and ("YOUR VEHICLE: %d WHEELS, %d KG"):format(#c.veh.stations, c.veh.mass)
		or "EXAMPLE TANK UNTIL YOU PICK YOURS"
	simpleText(foot, "SSHL_MenuNote", w / 2, h - FOOT_H / 2 - 2, MENU_TXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
end

function FX.Header(cp)
	local head = vgui.Create("DPanel")
	head:SetTall(40)
	head.Paint = function(_, w, h)
		draw.RoundedBox(6, 0, 0, w, h, MENU_BG)
		simpleText("SMARTER SUSPENSION", "SSHL_MenuTitle", 12, h / 2, AMBER, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, 90)
		surface.DrawOutlinedRect(0, 0, w, h, 1)
	end
	cp:AddItem(head)
	local prev = vgui.Create("DPanel")
	prev:SetTall(FX.PREVIEW_H)
	prev:SetCursor("hand")
	prev.Paint = paintPreview
	function prev:OnMousePressed(code)
		if code ~= MOUSE_LEFT then return end
		local x, y = self:CursorPos()
		if y > TAB_H + 2 then return end
		local i = mclamp(mfloor((x - 6) / ((self:GetWide() - 12) / #SCENES)) + 1, 1, #SCENES)
		local ms = FX.motion
		if ms.pinned and ms.scene == i then ms.pinned = false else ms.pinned, ms.scene, ms.t0 = true, i, RealTime() end
		snd("common/wpn_moveselect", 100, 0.3)
	end
	-- the readout explains itself on hover; its own panel, so the tooltip never covers the animation or the tabs
	local rows = vgui.Create("DPanel", prev)
	rows.Paint = function() end
	FX.Tip(prev, "Your settings, played on your vehicle. Click a tab to hold one scene, again to play all three.")
	FX.Tip(rows, "SPRINGS: how fast the hull bounces. SETTLES: how long a bounce takes to die out. LEAN and DIVE: how far it tilts "
		.. "in a hard turn and a hard stop. TIPS AT: the push, in g, that rolls it over. GRIP: the hardest turn "
		.. "the tyres hold. STEERING: how easily it turns on the spot; 1 or more pivots. CLIMBS: the highest step it "
		.. "drives up. RADIUS: the tightest turn at that speed. u = game units, one inch each.")
	function prev:PerformLayout(w, h)
		local top = TAB_H + 4 + ANIM_H
		rows:SetPos(0, top)
		rows:SetSize(w or self:GetWide(), (h or self:GetTall()) - top)
	end
	cp:AddItem(prev)
	FX.previewPanel = prev
end

function FX.Section(cp, tag, title)
	local p = vgui.Create("DPanel")
	p:SetTall(28)
	p.Paint = function(_, w, h)
		draw.RoundedBox(4, 0, 2, w, h - 4, MENU_BG)
		simpleText(tag, "SSHL_MenuSub", 10, h / 2, ca(AMBER, 230), TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		simpleText(upper(L(title)), "SSHL_MenuSub", 36, h / 2, AMBER, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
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
		simpleText(upper(L(type(label) == "function" and label() or label)), "SSHL_MenuSub", w / 2, h / 2, hov > 0.5 and WHITE or MENU_TXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	end
	cp:AddItem(p)
	return p
end

-- With value: one option of a radio group (lit while the convar equals value; clicking selects it).
function FX.Check(cp, label, cvar, value)
	local p = vgui.Create("DPanel")
	p:SetTall(28)
	p:SetCursor("hand")
	local function on()
		local cv = GetConVar(cvar)
		if value ~= nil then return cv and cv:GetInt() == value end
		return cv and cv:GetBool()
	end
	function p:OnMousePressed(code)
		if code ~= MOUSE_LEFT then return end
		local was = on()
		if value ~= nil then
			if not was then RunConsoleCommand(cvar, tostring(value)) snd("common/wpn_select", 100, 0.25) end
			return
		end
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
			simpleText(l, "SSHL_MenuSub", 34, 6 + (i - 1) * 21, col, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
		end
	end
	cp:AddItem(p)
	return p
end

-- An advanced dropdown header. Closed: AUTO, the tool works the setting out. Click: the setting becomes the player's
-- (SET) and the rows given to SetKids show under it. Toggling goes through smarter_suspension_knob (the stool).
function FX.Knob(cp, name, label)
	local p = vgui.Create("DPanel")
	p:SetTall(30)
	p:SetCursor("hand")
	p.kids = {}
	local tri = { { x = 0, y = 0 }, { x = 0, y = 0 }, { x = 0, y = 0 } } -- reused every frame
	function p:Sync()
		local open = manualOpen(name)
		if open == self.open then return end
		self.open = open
		for _, k in ipairs(self.kids) do
			if IsValid(k) then
				local row = k:GetParent() -- DForm wraps each item in a padded row: hide the row, not just the control
				if IsValid(row) and row ~= cp then row:SetVisible(open) else k:SetVisible(open) end
			end
		end
		cp:InvalidateLayout()
	end
	function p:SetKids(kids) self.kids, self.open = kids, nil self:Sync() end
	p.Think = p.Sync
	function p:OnMousePressed(code)
		if code ~= MOUSE_LEFT then return end
		snd(self.open and "common/wpn_hudoff" or "common/wpn_select", 100, 0.25)
		RunConsoleCommand("smarter_suspension_knob", name)
	end
	p.Paint = function(self, w, h)
		local hov = hoverOf(self)
		local open = self.open
		hevBox(w, h, hov, open and 22 or 0)
		local cx, cy = 16, h / 2
		if open then -- pointing down
			tri[1].x, tri[1].y, tri[2].x, tri[2].y, tri[3].x, tri[3].y = cx - 5, cy - 3, cx + 5, cy - 3, cx, cy + 4
		else -- pointing right
			tri[1].x, tri[1].y, tri[2].x, tri[2].y, tri[3].x, tri[3].y = cx - 3, cy - 5, cx + 4, cy, cx - 3, cy + 5
		end
		draw.NoTexture()
		surface.SetDrawColor(AMBER.r, AMBER.g, AMBER.b, open and 255 or 150)
		surface.DrawPoly(tri)
		simpleText(upper(L(label)), "SSHL_MenuSub", 30, cy, hov > 0.5 and WHITE or MENU_TXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		simpleText(open and "SET" or "AUTO", "SSHL_MenuNote", w - 10, cy, open and AMBER or ca(AMBER, 110),
			TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
	end
	cp:AddItem(p)
	return p
end

-- describe(value) -> a short plain sentence of what the value will do, shown live under the label.
function FX.Slider(cp, label, cvar, lo, hi, dec, describe)
	local SEGS = 32
	local p = vgui.Create("DPanel")
	local bare = label == nil or label == "" -- under a dropdown header that already names it
	p:SetTall(describe and not bare and 70 or 50)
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
		if not bare then simpleText(label, "SSHL_MenuSub", 10, 6, hov > 0.5 and WHITE or MENU_TXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP) end
		simpleText(("%." .. (dec or 0) .. "f"):format(v), "SSHL_MenuSub", w - 10, 6, AMBER, TEXT_ALIGN_RIGHT, TEXT_ALIGN_TOP)
		if describe then
			local text = describe(v)
			if text then simpleText(text, "SSHL_MenuNote", 10, bare and 8 or 28, AMBER, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP) end
		end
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
