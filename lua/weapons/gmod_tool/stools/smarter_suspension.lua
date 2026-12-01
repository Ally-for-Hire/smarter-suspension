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

	function TOOL:SSBuild()
		local ply = self:GetOwner()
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
		local removed = SmarterSuspension.Remove(self.SSBase, self:SSWheels())
		notify(self:GetOwner(), ("Removed %d suspension constraints (wheel to baseplate and wheel to wheel)."):format(removed))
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
				return ("Sets each wheel to %.0f kg"):format(math.max(1, view.mass / #view.wheels / v))
			end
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

	local function note(cp, text)
		if fx() then return fx().Note(cp, text) end
		return cp:Help(text)
	end

	local function display(cp, n)
		section(cp, n, "Display")
		check(cp, "Aim at a wheel to read its numbers", "smarter_suspension_show_labels")
		check(cp, "Show the constraint lines", "smarter_suspension_show_geometry")
		note(cp, "Corner brackets, click rings and the aim card stay on either way.")
		check(cp, "Ghost wheels at the travel limits", "smarter_suspension_show_ghosts")
		check(cp, "Interface sounds", "smarter_suspension_sounds")
		check(cp, "Half-Life style crosshair while this tool is out", "smarter_suspension_crosshair")
		if fx() then check(cp, "Still pictures instead of the moving preview", "smarter_suspension_reduce_motion") end
		if fx() then slider(cp, "HUD size", "smarter_suspension_ui_scale", 0.7, 1.6, 2) end
	end

	-- One option of a setting with a few named values (a radio row; stock button if cl_fx failed to load).
	local function choice(cp, label, cvar, value)
		if fx() then return fx().Check(cp, label, cvar, value) end
		return cp:Button(label, cvar, tostring(value))
	end

	-- What holds each wheel's angle. Shown in both menus: it changes which constraints get built.
	local function wheels(cp, n)
		section(cp, n, "Wheels")
		choice(cp, "Tank: each wheel spins on its own", "smarter_suspension_axles", 1)
		choice(cp, "Tank: each side spins together (linked wheels)", "smarter_suspension_axles", 2)
		choice(cp, "Car: no axle bearings (I steer or axle them myself)", "smarter_suspension_axles", 0)
		note(cp, "Tank builds an axle bearing on every wheel: a ball socket to the baseplate that lets the wheel spin "
			.. "and nothing else. Linked also ball-sockets each wheel to a hub wheel on its side (the middle one, or the "
			.. "rearmost when the side has an even count), so the side turns as one: drive the hub. Going back from "
			.. "linked to separate: press Remove first (links you made yourself are never touched by a Tank build). "
			.. "Car skips the bearing, so your own steering or axle constraints must hold the wheel upright.")
		rideSlider(cp, "Wheel mass: hull to wheel ratio (0 = keep)", "wheel_ratio", 0, 10, 1)
		note(cp, "0 keeps the masses your wheels have. Above 0 the build sets every wheel to the hull's weight per wheel "
			.. "divided by this. About 2 to 2.5 is the sweet spot: lighter wheels (higher numbers) have their damping cut "
			.. "so they do not shake, and chatter above 5; heavier ones (below 1) let bumps shove the hull. Undo puts "
			.. "the old masses back.")
	end

	-- Two menus. Simple (the default): Firmness, Ride height and Travel angle; the tool works out the rest from the vehicle.
	-- Advanced: every setting. Ticking the box rebuilds the panel in place.
	function TOOL.BuildCPanel(cp)
		if fx() then fx().Header(cp) end
		local cv = GetConVar("smarter_suspension_advanced")
		local advanced = cv and cv:GetBool()
		note(cp, "Builds on every wheel: an axle bearing (a ball socket to the baseplate, so the wheel can only spin), "
			.. "2 locating ropes and 1 spring. Tank builds replace any other constraints between those wheels and the "
			.. "baseplate (no-collides stay). Car wheels with their own steering: pick Car under Wheels, which skips "
			.. "the bearing and keeps your constraints.")
		if advanced then
			note(cp, "1. Right click the baseplate.  2. Left click every wheel.  3. Press Build (or E + right click).\n"
				.. "Place the wheels exactly where you want them first: the suspension holds that ride height. "
				.. "Mass is read from everything physically constrained to the baseplate; parented props are ignored. "
				.. "Dupe with AdvDupe2 to keep preload.")
		else
			note(cp, "1. Right click the baseplate.  2. Left click every wheel.  3. Press Build.\n"
				.. "Put the wheels where you want them first: the suspension holds that height. Dupe with AdvDupe2.")
		end
		button(cp, "Build suspension", "smarter_suspension_build", true)
		button(cp, "Remove suspension from selected wheels", "smarter_suspension_remove")
		button(cp, "Clear selection", "smarter_suspension_clear")
		check(cp, "Show every setting (advanced)", "smarter_suspension_advanced")

		if not advanced then
			section(cp, "01", "Ride")
			rideSlider(cp, "Firmness", "firmness", 0, 100, 0)
			note(cp, "Soft soaks up bumps but leans in turns; firm stays flat. 50 suits most maps; go softer (30-40) for "
				.. "rough ground, firmer (60-80) for flat maps and aiming on the move. The springs, damping and front/rear "
				.. "balance are worked out from your vehicle (rear a little firmer, so turns stop when you let go).")
			rideSlider(cp, "Ride height", "ride_offset", -20, 20, 1)
			note(cp, "Raise or lower the hull from where you built it.")
			rideSlider(cp, "Travel angle (deg)", "travel_angle", 0, 45, 1)
			note(cp, "0 moves the wheels straight up and down. Above 0 they rise backwards, like trailing arms, and ride "
				.. "up kerbs and steps more easily. Shared with the advanced menu.")
			wheels(cp, "02")
			display(cp, "03")
			return
		end

		section(cp, "01", "Ride")
		rideSlider(cp, "Bounce frequency (Hz)", "frequency", 0.5, 6, 2)
		note(cp, "How fast the hull bounces. Higher leans and dives less but rides harder. Watch LEAN and DIVE above.")
		rideSlider(cp, "Damping ratio", "damping_ratio", 0.1, 1.5, 2)
		note(cp, "How quickly a bounce dies out. Watch SETTLES above while you drag.")
		rideSlider(cp, "Relative damping", "rdamping", 0, 1, 2)
		rideSlider(cp, "Front stiffness bias", "bias", -0.5, 0.5, 2)
		note(cp, "The hull stays level either way. A firmer front can calm a tank that turns in too eagerly.")
		check(cp, "Equal spring constants (instead of equal bounce rate)", "smarter_suspension_equal_stiffness")
		note(cp, "Off: every wheel bounces at the same rate. On: same spring everywhere, preload follows the load.")

		wheels(cp, "02")

		section(cp, "03", "Geometry")
		rideSlider(cp, "Travel angle (deg)", "travel_angle", 0, 45, 1)
		note(cp, "Wheels that rise backwards ride up kerbs and steps more easily.")
		check(cp, "Set travel angle from bump height", "smarter_suspension_auto_angle")
		rideSlider(cp, "Design bump height", "bump_height", 0, 40, 1)
		rideSlider(cp, "Wheel radius (0 = auto)", "radius", 0, 200, 1)
		rideSlider(cp, "Ride height offset", "ride_offset", -20, 20, 1)
		rideSlider(cp, "Arm length", "arm_length", 100, 3000, 0)
		note(cp, "The two invisible ropes that hold each wheel in place. 1000 is tested.")
		rideSlider(cp, "Spring length", "spring_length", 20, 400, 0)
		check(cp, "Flip front direction", "smarter_suspension_flip_front")
		check(cp, "Swap forward/side axes (if the yellow arrow points sideways)", "smarter_suspension_swap_axes")
		note(cp, "Use these two only if the arrow on the baseplate points the wrong way.")
		check(cp, "No-collide wheels with baseplate and each other", "smarter_suspension_nocollide")
		note(cp, "Keeps wheels from snagging on the hull or rubbing on each other (rubbing wheels tilt a hull with a travel angle). Leave it on unless wheels must touch the hull.")

		section(cp, "04", "Travel limits (+1 rope each)")
		rideSlider(cp, "Bump stop: max up travel (0 = off)", "up_limit", 0, 100, 1)
		check(cp, "Cap up travel at the baseplate's mass centre", "smarter_suspension_cap_com")
		note(cp, "Stops wheels rising past the hull's centre of mass, so it cannot sit on its belly.")
		rideSlider(cp, "Droop: max down travel (0 = off)", "droop_limit", 0, 100, 1)
		note(cp, "Limits only stop the extremes; they do not change how the ride feels in between.")

		section(cp, "05", "Manual overrides (all wheels)")
		note(cp, "Leave these on auto unless you know the exact numbers you want.")
		rideSlider(cp, "Spring constant (0 = auto)", "override_constant", 0, 200000, 0)
		rideSlider(cp, "Damping (0 = auto)", "override_damping", 0, 30000, 0)
		rideSlider(cp, "Preload (-1 = auto)", "override_preload", -1, 50, 1)

		display(cp, "06")
	end

	local buildPanel = TOOL.BuildCPanel
	cvars.AddChangeCallback("smarter_suspension_advanced", function()
		local cp = controlpanel and controlpanel.Get(MODE)
		if not IsValid(cp) then return end
		cp:ClearControls()
		buildPanel(cp)
	end, "SmarterSuspensionMenu")
end
