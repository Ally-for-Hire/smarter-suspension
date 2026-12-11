-- Smarter Suspension tool: right click the baseplate, left click the wheels, E + right click to build.
-- All maths and constraint building live in lua/smarter_suspension/ (server only).
TOOL.Category = "Constraints"
TOOL.Name = "#tool.smarter_suspension.name"
TOOL.Command = nil
TOOL.ConfigName = ""
-- the tool gun's top-left help box: one line per control (without this list it prints "#tool.<mode>.0")
TOOL.Information = {
	{ name = "right" }, { name = "left" }, { name = "right_use" }, { name = "reload" }, { name = "reload_use" },
}

TOOL.ClientConVar = {
	advanced = "0", firmness = "50", axles = "1", wheel_ratio = "0",
	frequency = "3", damping_ratio = "0.45", equal_stiffness = "0", bias = "0", rdamping = "1",
	travel_angle = "0", auto_angle = "0", bump_height = "12", ride_offset = "0",
	arm_length = "1000", spring_length = "100", radius = "0", flip_front = "0", swap_axes = "0", nocollide = "1",
	up_limit = "0", cap_com = "0", droop_limit = "0",
	override_constant = "0", override_damping = "0", override_preload = "-1",
	manual = "", -- the advanced dropdowns the player opened (space separated); every other setting is automatic
	show_labels = "1", show_geometry = "1", show_ghosts = "0", sounds = "1", crosshair = "1",
}

local MODE = "smarter_suspension"
local SETTINGS = {
	"advanced", "firmness", "axles", "wheel_ratio", "frequency", "damping_ratio", "bias", "rdamping", "travel_angle", "auto_angle", "bump_height",
	"ride_offset", "arm_length", "spring_length", "radius", "flip_front", "swap_axes", "nocollide", "up_limit",
	"cap_com", "droop_limit", "override_constant", "override_damping", "override_preload",
}

-- Notification kinds (same values as the client NOTIFY_* enums, plus 4 = suspension built).
local N_GENERIC, N_ERROR, N_HINT, N_BUILT = 0, 1, 3, 4

if SERVER then
	util.AddNetworkString("SmarterSuspension_View")
	util.AddNetworkString("SmarterSuspension_Notify")

	-- Server owners: cap the wheels one build may take (each wheel gets up to 4 constraints). 0 = no cap.
	local maxWheels = CreateConVar("smarter_suspension_max_wheels", "24", { FCVAR_ARCHIVE, FCVAR_NOTIFY },
		"Smarter Suspension: most wheels one build may take (0 = no limit)", 0, 1024)

	local function notify(ply, text, kind)
		net.Start("SmarterSuspension_Notify")
		net.WriteString(text)
		net.WriteUInt(kind or N_GENERIC, 3)
		net.Send(ply)
	end

	local function canUse(ply, ent)
		if not IsValid(ent) or ent:IsPlayer() or ent:IsWorld() then return false end
		if CPPI and ent.CPPIGetOwner then
			local owner = ent:CPPIGetOwner()
			if IsValid(owner) and owner ~= ply then return false end
		end
		return true
	end

	function TOOL:SSWheels()
		local list, kept = self.SSList or {}, {}
		for _, w in ipairs(list) do
			if IsValid(w) then kept[#kept + 1] = w end
		end
		self.SSList = kept
		return kept
	end

	function TOOL:SSSettings()
		local cfg = {}
		for _, k in ipairs(SETTINGS) do cfg[k] = self:GetClientNumber(k) end
		cfg.mode = self:GetClientNumber("equal_stiffness") ~= 0 and 2 or 1
		cfg.manual = self:GetClientInfo("manual") or ""
		return cfg
	end

	function TOOL:SSCheckOwnership()
		local ply = self:GetOwner()
		if IsValid(self.SSBase) and not canUse(ply, self.SSBase) then return false end
		for _, w in ipairs(self:SSWheels()) do
			if not canUse(ply, w) then return false end
		end
		return true
	end

	-- Build and Remove are console commands, so they can be bound or scripted: one accepted call per player per half
	-- second, checked before any work. A refused call says so at most once a second.
	local nextAct, nextTold = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
	local function throttled(ply)
		local now = CurTime()
		if now >= (nextAct[ply] or 0) then
			nextAct[ply] = now + 0.5
			return false
		end
		if now >= (nextTold[ply] or 0) then
			nextTold[ply] = now + 1
			notify(ply, "Slow down: one build or remove every half second.", N_HINT)
		end
		return true
	end

	function TOOL:SSBuild()
		local ply = self:GetOwner()
		if throttled(ply) then return false end
		if not self:SSCheckOwnership() then
			notify(ply, "You do not own every selected prop.", N_ERROR)
			return false
		end
		-- a rebuild, or a build too big for one tick, finishes on later ticks (see SS.Build), so report from the callback
		local plan, result = SmarterSuspension.Build(ply, self.SSBase, self:SSWheels(), self:SSSettings(), function(p)
			if not IsValid(ply) then return end
			notify(ply, ("Suspension built: %d wheels, %d constraints (%d old wheel links replaced)%s.")
				:format(#p.stations, p.created, p.removed, p.ticks > 2 and (", spread over %d ticks to spare the server"):format(p.ticks) or ""), N_BUILT)
			if p.links then
				notify(ply, "Wheels linked: each side spins with its hub wheel (the middle one, or the rearmost when the side "
					.. "has an even count). Drive the hub wheels.", N_HINT)
			end
			if p.wheelRatio > 0 and p.stations[1] then
				notify(ply, ("Wheel masses set to %.0f kg each (hull to wheel %g:1). Undo puts the old masses back.")
					:format(p.stations[1].wheelMass, p.wheelRatio), N_HINT)
			end
			for _, w in ipairs(p.warnings) do notify(ply, w, N_HINT) end
			self.SSForce = true
		end, function(_, reason)
			if IsValid(ply) then notify(ply, "Build stopped: " .. reason .. ". Nothing was left half built.", N_ERROR) end
		end)
		if not plan then
			notify(ply, result, N_ERROR)
			return false
		end
		return true
	end

	function TOOL:SSRemove()
		local ply = self:GetOwner()
		if throttled(ply) then return false end
		if not self:SSCheckOwnership() then
			notify(ply, "You do not own every selected prop.", N_ERROR)
			return false
		end
		local removed = SmarterSuspension.Remove(self.SSBase, self:SSWheels())
		notify(ply,("Removed %d suspension constraints (wheel to baseplate and wheel to wheel)."):format(removed))
		self.SSForce = true
		return removed > 0
	end

	function TOOL:SSClear()
		self.SSBase = nil
		self.SSList = {}
		self.SSForce = true
	end

	local function round(v, d)
		local m = 10 ^ (d or 2)
		if isvector(v) then return Vector(math.Round(v.x * m) / m, math.Round(v.y * m) / m, math.Round(v.z * m) / m) end
		return math.Round(v * m) / m
	end

	-- Compact, rounded preview for the owner's HUD; only sent when it changes.
	function TOOL:SSView()
		local wheels = self:SSWheels()
		local view = { wheels = {}, base = IsValid(self.SSBase) and self.SSBase:EntIndex() or 0 }
		for i, w in ipairs(wheels) do view.wheels[i] = w:EntIndex() end
		if view.base == 0 or #wheels < 2 then return view end
		local plan, err = SmarterSuspension.Plan(self.SSBase, wheels, self:SSSettings())
		if not plan then view.error = err return view end
		view.fwd, view.up, view.right = plan.forward, plan.up, plan.right
		view.travelL, view.armL = round(plan.travelL, 4), round(plan.armL, 4)
		view.angle, view.comL, view.baseComL = round(plan.angle, 1), round(plan.comL, 1), round(plan.baseComL, 1)
		view.mass, view.parts, view.parented = round(plan.mass, 0), plan.parts, plan.parented
		view.swing = round(plan.swing or 0, 0)
		view.ratio, view.wheelMass = round(plan.ratio, 2), round(plan.wheelMass, 0)
		view.springLength, view.rdamping = plan.springLength, round(plan.rdamping, 2)
		view.armLength, view.armSide = plan.armLength, plan.angle >= 0 and -1 or 1
		view.warnings = plan.warnings
		view.axles, view.links = plan.axles, plan.links
		view.stations = {}
		for i, st in ipairs(plan.stations) do
			view.stations[i] = {
				e = st.wheel:EntIndex(), cL = round(st.centerL, 1),
				k = round(st.constant, 0), c = round(st.damping, 0), p = round(st.preload, 2),
				m = round(st.massShare, 0), f = round(st.frequency, 2), z = round(st.zeta, 2),
				wm = round(st.wheelMass, 0), r = round(st.radius, 1), ul = st.upLimit and round(st.upLimit, 1),
				dl = st.droopLimit and round(st.droopLimit, 1),
			}
		end
		return view
	end

	function TOOL:Think()
		local now = CurTime()
		if not self.SSForce and (self.SSNext or 0) > now then return end
		self.SSNext = now + 0.4
		self.SSForce = nil
		local view = self:SSView()
		local key = util.TableToJSON(view)
		if key == self.SSLastKey then return end
		self.SSLastKey = key
		net.Start("SmarterSuspension_View")
		net.WriteTable(view)
		net.Send(self:GetOwner())
	end

	function TOOL:LeftClick(trace)
		local ent, ply = trace.Entity, self:GetOwner()
		if not canUse(ply, ent) then return false end
		if ent == self.SSBase then
			notify(ply, "That is the baseplate. Left click wheels only.", N_HINT)
			return false
		end
		local wheels = self:SSWheels()
		for i, w in ipairs(wheels) do
			if w == ent then
				table.remove(wheels, i)
				self.SSForce = true
				return true
			end
		end
		local cap = maxWheels:GetInt()
		if cap > 0 and #wheels >= cap then
			notify(ply, ("This server allows at most %d wheels per suspension."):format(cap), N_ERROR)
			return false
		end
		wheels[#wheels + 1] = ent
		self.SSForce = true
		return true
	end

	function TOOL:RightClick(trace)
		local ply = self:GetOwner()
		if ply:KeyDown(IN_USE) then return self:SSBuild() end
		local ent = trace.Entity
		if not canUse(ply, ent) then return false end
		if IsValid(ent:GetParent()) then
			notify(ply, "That prop is parented. Pick the physical baseplate.", N_ERROR)
			return false
		end
		local wheels = self:SSWheels()
		for i = #wheels, 1, -1 do
			if wheels[i] == ent then table.remove(wheels, i) end
		end
		self.SSBase = ent
		self.SSForce = true
		return true
	end

	function TOOL:Reload()
		if self:GetOwner():KeyDown(IN_USE) then return self:SSRemove() end
		self:SSClear()
		return true
	end

	function TOOL:Holster()
		self.SSLastKey = nil -- resend the preview when the tool comes back out
	end

	local function withTool(fn)
		return function(ply)
			if not IsValid(ply) then return end
			local tool = ply:GetTool(MODE)
			if tool then fn(tool) end
		end
	end
	concommand.Add("smarter_suspension_build", withTool(function(t) t:SSBuild() end))
	concommand.Add("smarter_suspension_remove", withTool(function(t) t:SSRemove() end))
	concommand.Add("smarter_suspension_clear", withTool(function(t) t:SSClear() end))
end

if CLIENT then
	language.Add("tool.smarter_suspension.name", "Smarter Suspension")
	language.Add("tool.smarter_suspension.desc", "Builds a level, damped elastic suspension from your contraption's real masses")
	language.Add("tool.smarter_suspension.right", "Pick the baseplate (a physical prop, not parented)")
	language.Add("tool.smarter_suspension.left", "Add or remove a wheel")
	language.Add("tool.smarter_suspension.right_use", "Build the suspension")
	language.Add("tool.smarter_suspension.reload", "Clear the selection")
	language.Add("tool.smarter_suspension.reload_use", "Remove the suspension from the selected wheels")

	-- All drawing lives in lua/smarter_suspension/cl_fx.lua (global SmarterSuspensionFX).
	local function fx() return SmarterSuspensionFX end
	local view = {}
	net.Receive("SmarterSuspension_View", function()
		view = net.ReadTable()
		if fx() then fx().SetView(view) end
	end)
	net.Receive("SmarterSuspension_Notify", function()
		local text, kind = net.ReadString(), net.ReadUInt(3)
		if fx() then
			fx().Notify(text, kind)
		else
			notification.AddLegacy(text, kind == N_BUILT and N_GENERIC or kind, kind == N_HINT and 7 or 5)
		end
	end)

	function TOOL:DrawHUD()
		if not fx() or not view.base then return end
		fx().DrawHUD(view)
		if GetConVar("smarter_suspension_show_labels"):GetBool() then fx().DrawLabels(view) else fx().hover = nil end
	end

	function TOOL:DrawToolScreen(w, h)
		if fx() then fx().ToolScreen(w, h) end
	end

	function TOOL:LeftClick(trace) return IsValid(trace.Entity) and not trace.Entity:IsPlayer() end
	function TOOL:RightClick(trace) return IsValid(trace.Entity) and not trace.Entity:IsPlayer() end
	function TOOL:Reload() return true end

	local function section(cp, num, title)
		if fx() then return fx().Section(cp, num, title) end
		cp:Help(title)
	end

	local function button(cp, label, cmd, primary)
		if fx() then return fx().Button(cp, label, cmd, primary) end
		return cp:Button(label, cmd)
	end

	-- Menu controls are painted by cl_fx.lua (HEV style); stock Derma only if that file failed to load.
	local function slider(cp, label, cvar, lo, hi, dec, describe)
		if fx() then return fx().Slider(cp, label, cvar, lo, hi, dec, describe) end
		return cp:NumSlider(label, cvar, lo, hi, dec)
	end

	-- What each value will do, in a few plain words (shown live under the slider). Keep each under ~34 characters.
	local function on(name) local cv = GetConVar("smarter_suspension_" .. name) return cv and cv:GetBool() end
	local SAY = {
		firmness = function(v)
			local mo = fx() and fx().Motion
			local tail = mo and (": leans %.1f\194\176 in hard turns"):format(mo.targetLean(v)) or ""
			if v < 20 then return "Floaty" .. tail end
			if v < 40 then return "Soft" .. tail end
			if v <= 60 then return "Balanced" .. tail end
			if v <= 80 then return "Firm" .. tail end
			return "Rock hard" .. tail
		end,
		frequency = function(v)
			if v < 1.3 then return "Very soft: floats and leans a lot" end
			if v < 2.2 then return "Soft: leans hard in turns" end
			if v <= 3.5 then return "Medium: flat, right for most tanks" end
			if v <= 4.5 then return "Firm: very flat, a little harsh" end
			return "Very firm: crashes on bumps"
		end,
		damping_ratio = function(v)
			if v < 0.3 then return "Bouncy: keeps rocking after bumps" end
			if v < 0.55 then return "Lively: a bounce or two" end
			if v <= 0.9 then return "Settled: about one bounce" end
			if v <= 1.1 then return "Tight: no bounce at all" end
			return "Stiff: slow to recover, may jitter"
		end,
		rdamping = function(v)
			if v <= 0 then return "Off" end
			return v < 0.5 and "Light extra calming" or "Calms wheel and hull wobble"
		end,
		bias = function(v)
			if math.abs(v) < 0.05 then return "Even: front and rear alike" end
			return v > 0 and "Firmer front, softer rear" or "Firmer rear, softer front"
		end,
		travel_angle = function(v)
			if on("auto_angle") then return "Set from the design bump height" end
			if v <= 0 then return "Straight up and down" end
			return v < 15 and "Rises slightly backwards" or "Rises backwards (trailing arms)"
		end,
		bump_height = function()
			return on("auto_angle") and "Used for the travel angle" or "Used by the preview's bump only"
		end,
		radius = function(v) return v <= 0 and "Auto: measured from each wheel" or "Same radius for every wheel" end,
		wheel_ratio = function(v)
			if v <= 0 then return "Off: keeps your wheel masses" end
			local view = fx() and fx().view or {}
			if view.mass and view.wheels and #view.wheels > 0 then
				local kg = math.max(1, view.mass / #view.wheels / v)
				if v > 5 then return ("%.0f kg each: light, may chatter"):format(kg) end
				if v < 1 then return ("%.0f kg each: heavy, shoves the hull"):format(kg) end
				return ("Sets each wheel to %.0f kg"):format(kg)
			end
			if v > 5 then return "Very light wheels: may chatter" end
			if v < 1 then return "Wheels heavier than the hull share" end
			return ("Each wheel: 1/%g of its hull share"):format(v)
		end,
		ride_offset = function(v)
			if v == 0 then return "Hull sits where you built it" end
			return ("Hull sits %g units %s"):format(math.abs(v), v > 0 and "higher" or "lower")
		end,
		arm_length = function(v) return v < 500 and "Short: wheels swing in an arc" or "Long: nearly straight travel" end,
		spring_length = function() return "Must be longer than the preload" end,
		up_limit = function(v) return v <= 0 and "Off" or ("Wheels rise at most %g units"):format(v) end,
		droop_limit = function(v) return v <= 0 and "Off" or ("Wheels drop at most %g units"):format(v) end,
		override_constant = function(v) return v <= 0 and "Auto: from mass and bounce rate" or "Same spring on every wheel" end,
		override_damping = function(v) return v <= 0 and "Auto: from mass and damping ratio" or "Not capped: light wheels may shake" end,
		override_preload = function(v) return v < 0 and "Auto: holds your ride height" or "Fixed: ride height may change" end,
	}
	local function rideSlider(cp, label, name, lo, hi, dec)
		return slider(cp, label, "smarter_suspension_" .. name, lo, hi, dec, SAY[name])
	end

	local function check(cp, label, cvar)
		if fx() then return fx().Check(cp, label, cvar) end
		return cp:CheckBox(label, cvar)
	end

	-- Explanations live in each control's hover tooltip, never as text blocks in the menu.
	local function tip(p, text)
		if p and p.SetTooltip and text then p:SetTooltip(text) p.ssTip = true end
		return p
	end

	-- Opens or closes one advanced dropdown: toggles its name in smarter_suspension_manual.
	concommand.Add("smarter_suspension_knob", function(_, _, args)
		local name, list, found = args[1], {}, false
		if not name then return end
		local cv = GetConVar("smarter_suspension_manual")
		for k in ((cv and cv:GetString()) or ""):gmatch("[%w_]+") do
			if k == name then found = true else list[#list + 1] = k end
		end
		if not found then list[#list + 1] = name end
		RunConsoleCommand("smarter_suspension_manual", table.concat(list, " "))
	end)

	-- One advanced setting as a dropdown. Closed (AUTO): the tool works it out, as in the simple menu. Open: the rows
	-- that build(cp) adds are the player's. build returns those rows' panels.
	local function knob(cp, name, label, text, build)
		local head
		if fx() and fx().Knob then
			head = fx().Knob(cp, name, label)
		else
			head = cp:Button(label .. " (toggle: set it yourself)", "smarter_suspension_knob", name)
		end
		tip(head, text)
		local kids = { build(cp) }
		for _, k in ipairs(kids) do if not k.ssTip then tip(k, text) end end -- rows explain themselves like their header
		if head and head.SetKids then head:SetKids(kids) end
	end

	local function display(cp, n)
		section(cp, n, "Display")
		tip(check(cp, "Aim at a wheel to read its numbers", "smarter_suspension_show_labels"),
			"A card next to the wheel you aim at: its load, spring, damping and travel.")
		tip(check(cp, "Show the constraint lines", "smarter_suspension_show_geometry"),
			"The springs, arms and axle bearings drawn on your vehicle. Corner brackets, click rings and the aim card stay on either way.")
		tip(check(cp, "Ghost wheels at the travel limits", "smarter_suspension_show_ghosts"),
			"A see-through copy of the aimed wheel at the top and bottom of its travel.")
		tip(check(cp, "Interface sounds", "smarter_suspension_sounds"), "Half-Life menu clicks and beeps.")
		tip(check(cp, "Half-Life style crosshair while this tool is out", "smarter_suspension_crosshair"),
			"Swaps the crosshair for a Half-Life style one while this tool is out.")
		if fx() then
			tip(check(cp, "Still pictures instead of the moving preview", "smarter_suspension_reduce_motion"),
				"Freezes the preview on each scene's biggest moment.")
			tip(slider(cp, "HUD size", "smarter_suspension_ui_scale", 0.7, 1.6, 2), "Scales the on-screen menu and cards.")
		end
	end

	-- One option of a setting with a few named values (a radio row; stock button if cl_fx failed to load).
	local function choice(cp, label, cvar, value)
		if fx() then return fx().Check(cp, label, cvar, value) end
		return cp:Button(label, cvar, tostring(value))
	end

	-- Two menus. Simple (the default): the preview, Build, three ride sliders and the wheel choice; each slider says what
	-- it does live and explains itself on hover. Advanced: the same, plus every other setting as a dropdown that stays
	-- automatic until opened. Ticking the box rebuilds the panel; opening a dropdown only shows its rows.
	function TOOL.BuildCPanel(cp)
		cp:ClearControls() -- a panel is only ever one menu: building it again replaces the first
		if fx() then fx().Header(cp) end
		local cv = GetConVar("smarter_suspension_advanced")
		local advanced = cv and cv:GetBool()
		tip(button(cp, "Build suspension", "smarter_suspension_build", true),
			"Right click the baseplate, left click every wheel, then press this (or E + right click). Place the wheels "
			.. "where you want them first: the suspension holds that height. Mass is read from everything physically "
			.. "constrained to the baseplate; parented props are ignored. Dupe with AdvDupe2.")
		tip(button(cp, "Remove suspension from selected wheels", "smarter_suspension_remove"),
			"Takes this tool's constraints off the selected wheels and puts back their old masses (or E + Reload).")

		section(cp, "01", "Ride")
		tip(rideSlider(cp, "Firmness", "firmness", 0, 100, 0),
			"How far the hull may lean in a hard turn. Soft soaks up bumps, firm stays flat for aiming on the move. The "
			.. "springs, damping and front/rear balance are solved from your vehicle's weight, height and wheel spread.")
		tip(rideSlider(cp, "Ride height", "ride_offset", -20, 20, 1), "Raise (+) or lower (-) the hull from where you built it.")
		tip(rideSlider(cp, "Travel angle (deg)", "travel_angle", 0, 45, 1),
			"0: the wheels move straight up and down. Above 0 they rise backwards, like trailing arms, and climb kerbs and "
			.. "steps more easily.")

		section(cp, "02", "Wheels")
		tip(choice(cp, "Tank", "smarter_suspension_axles", 1),
			"Every wheel gets an axle bearing: a ball socket to the baseplate that lets it spin and nothing else. Other "
			.. "constraints between these wheels and the baseplate are replaced (no-collides stay).")
		tip(choice(cp, "Tank, linked sides", "smarter_suspension_axles", 2),
			"Like Tank, and each side is joined to a hub wheel (the middle one, or the rearmost when the side has an even "
			.. "count) so the side turns as one: drive the hub. Going back to separate wheels: press Remove first.")
		tip(choice(cp, "Car (your own steering)", "smarter_suspension_axles", 0),
			"No axle bearings: your own steering or axle constraints must hold each wheel upright.")

		tip(rideSlider(cp, "Wheel mass", "wheel_ratio", 0, 10, 1),
			"0 keeps your wheel masses. Above 0, Build gives every wheel the hull's weight per wheel divided by this ratio: "
			.. "about 2 to 2.5 is the sweet spot, above 5 they chatter, below 1 bumps shove the hull. Undo puts the old "
			.. "masses back.")

		tip(check(cp, "Show every setting (advanced)", "smarter_suspension_advanced"),
			"Every other setting as a dropdown. Closed, the tool works it out; open one to set it yourself.")
		if not advanced then return end

		section(cp, "03", "Springs")
		knob(cp, "frequency", "Bounce frequency",
			"Open to set the bounce rate yourself instead of from Firmness. Higher leans and dives less but rides harder: "
			.. "watch LEAN and DIVE in the preview.",
			function() return rideSlider(cp, "", "frequency", 0.5, 6, 2) end)
		knob(cp, "damping_ratio", "Damping", "How quickly a bounce dies out (automatic: 0.45). Watch SETTLES in the preview.",
			function() return rideSlider(cp, "", "damping_ratio", 0.1, 1.5, 2) end)
		knob(cp, "rdamping", "Relative damping", "Extra damping of all relative wheel and hull motion (automatic: 1).",
			function() return rideSlider(cp, "", "rdamping", 0, 1, 2) end)
		knob(cp, "bias", "Front / rear balance",
			"Automatic: the rear is made as firm as it can be without costing ride, so turns stop when you let go of the "
			.. "steering. The hull stays level either way.",
			function() return rideSlider(cp, "", "bias", -0.5, 0.5, 2) end)
		knob(cp, "equal_stiffness", "Spring rule",
			"Automatic: every wheel bounces at the same rate. Ticked: the same spring on every wheel, preload follows the load.",
			function() return check(cp, "Equal spring constants", "smarter_suspension_equal_stiffness") end)

		section(cp, "04", "Geometry")
		knob(cp, "bump_angle", "Travel angle from bump height",
			"Open to replace the Travel angle slider with the angle that clears this bump height for your wheel size.",
			function() return rideSlider(cp, "", "bump_height", 0, 40, 1) end)
		knob(cp, "radius", "Wheel radius", "Automatic: measured from each wheel.",
			function() return rideSlider(cp, "", "radius", 0, 200, 1) end)
		knob(cp, "arm_length", "Arm length",
			"The two invisible ropes that hold each wheel in place (automatic: 1000, tested). Short arms swing the wheel in an arc.",
			function() return rideSlider(cp, "", "arm_length", 100, 3000, 0) end)
		knob(cp, "spring_length", "Spring length", "Automatic: sized to fit the preload. Must be longer than the preload.",
			function() return rideSlider(cp, "", "spring_length", 20, 400, 0) end)
		knob(cp, "direction", "Front direction",
			"Automatic: found from the wheel layout. Open only if the yellow arrow on the baseplate points the wrong way.",
			function()
				return check(cp, "Flip front direction", "smarter_suspension_flip_front"),
					check(cp, "Swap forward/side axes (if the arrow points sideways)", "smarter_suspension_swap_axes")
			end)
		knob(cp, "nocollide", "No-collide",
			"Automatic: on, so wheels never snag on the hull or rub each other (rubbing tilts a hull with a travel angle). "
			.. "Open to turn it off when wheels must touch the hull.",
			function() return check(cp, "No-collide wheels with baseplate and each other", "smarter_suspension_nocollide") end)

		section(cp, "05", "Travel limits (+1 rope each)")
		knob(cp, "bump_stop", "Bump stop",
			"Automatic: off. Stops a wheel rising past a height; limits only stop the extremes, not the ride in between.",
			function()
				return rideSlider(cp, "", "up_limit", 0, 100, 1),
					tip(check(cp, "Cap up travel at the baseplate's mass centre", "smarter_suspension_cap_com"),
						"Stops wheels rising past the hull's centre of mass, so it cannot sit on its belly.")
			end)
		knob(cp, "droop", "Droop", "Automatic: off. Limits how far a wheel can drop.",
			function() return rideSlider(cp, "", "droop_limit", 0, 100, 1) end)

		section(cp, "06", "Manual overrides (all wheels)")
		knob(cp, "override_constant", "Spring constant", "Automatic: from the mass and bounce rate. Open for the same spring on every wheel.",
			function() return rideSlider(cp, "", "override_constant", 0, 200000, 0) end)
		knob(cp, "override_damping", "Damper", "Automatic: from the mass and damping, capped so light wheels do not shake. Open: not capped.",
			function() return rideSlider(cp, "", "override_damping", 0, 30000, 0) end)
		knob(cp, "override_preload", "Preload", "Automatic: holds your ride height. A fixed preload may change it.",
			function() return rideSlider(cp, "", "override_preload", -1, 50, 1) end)

		display(cp, "07")
	end

	local buildPanel = TOOL.BuildCPanel
	cvars.AddChangeCallback("smarter_suspension_advanced", function()
		local cp = controlpanel and controlpanel.Get(MODE)
		if not IsValid(cp) or not cp:GetInitialized() then return end -- not opened yet: the game builds it on opening
		buildPanel(cp)
	end, "SmarterSuspensionMenu")
end
