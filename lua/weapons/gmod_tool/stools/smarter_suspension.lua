-- Smarter Suspension tool: right click the baseplate, left click the wheels, E + right click to build.
-- All maths and constraint building live in lua/smarter_suspension/ (server only).
TOOL.Category = "Constraints"
TOOL.Name = "#tool.smarter_suspension.name"
TOOL.Command = nil
TOOL.ConfigName = ""

TOOL.ClientConVar = {
	frequency = "1.5", damping_ratio = "0.7", equal_stiffness = "0", bias = "0", rdamping = "1",
	travel_angle = "0", auto_angle = "0", bump_height = "12", ride_offset = "0",
	arm_length = "1000", spring_length = "100", radius = "0", flip_front = "0", swap_axes = "0", nocollide = "1",
	up_limit = "0", cap_com = "0", droop_limit = "0",
	override_constant = "0", override_damping = "0", override_preload = "-1",
	show_labels = "1", show_geometry = "1", show_ghosts = "0", sounds = "1", crosshair = "1",
}

local MODE = "smarter_suspension"
local SETTINGS = {
	"frequency", "damping_ratio", "bias", "rdamping", "travel_angle", "auto_angle", "bump_height",
	"ride_offset", "arm_length", "spring_length", "radius", "flip_front", "swap_axes", "nocollide", "up_limit",
	"cap_com", "droop_limit", "override_constant", "override_damping", "override_preload",
}

-- Notification kinds (same values as the client NOTIFY_* enums, plus 4 = suspension built).
local N_GENERIC, N_ERROR, N_HINT, N_BUILT = 0, 1, 3, 4

if SERVER then
	util.AddNetworkString("SmarterSuspension_View")
	util.AddNetworkString("SmarterSuspension_Notify")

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
		local plan, result = SmarterSuspension.Build(ply, self.SSBase, self:SSWheels(), self:SSSettings())
		if not plan then
			notify(ply, result, N_ERROR)
			return false
		end
		notify(ply, ("Suspension built: %d wheels, %d constraints (%d old wheel links replaced).")
			:format(#plan.stations, plan.created, plan.removed), N_BUILT)
		for _, w in ipairs(plan.warnings) do notify(ply, w, N_HINT) end
		self.SSForce = true
		return true
	end

	function TOOL:SSRemove()
		local removed = SmarterSuspension.Remove(self.SSBase, self:SSWheels())
		notify(self:GetOwner(), ("Removed %d wheel-to-baseplate constraints."):format(removed))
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
		view.stations = {}
		for i, st in ipairs(plan.stations) do
			view.stations[i] = {
				e = st.wheel:EntIndex(), cL = round(st.centerL, 1),
				k = round(st.constant, 0), c = round(st.damping, 0), p = round(st.preload, 2),
				m = round(st.massShare, 0), f = round(st.frequency, 2), z = round(st.zeta, 2),
				wm = round(st.wheelMass, 0), ul = st.upLimit and round(st.upLimit, 1),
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
	local function slider(cp, label, cvar, lo, hi, dec)
		if fx() then return fx().Slider(cp, label, cvar, lo, hi, dec) end
		return cp:NumSlider(label, cvar, lo, hi, dec)
	end

	local function check(cp, label, cvar)
		if fx() then return fx().Check(cp, label, cvar) end
		return cp:CheckBox(label, cvar)
	end

	local function note(cp, text)
		if fx() then return fx().Note(cp, text) end
		return cp:Help(text)
	end

	function TOOL.BuildCPanel(cp)
		if fx() then fx().Header(cp) end
		note(cp, "1. Right click the baseplate.  2. Left click every wheel.  3. Press Build (or E + right click).\n"
			.. "Place the wheels exactly where you want them first: the suspension holds that ride height. "
			.. "Mass is read from everything physically constrained to the baseplate; parented props are ignored. "
			.. "Each wheel gets 4 constraints (axle bearing, 2 locating arms, 1 spring). Dupe with AdvDupe2 to keep preload.")
		button(cp, "Build suspension", "smarter_suspension_build", true)
		button(cp, "Remove suspension from selected wheels", "smarter_suspension_remove")
		button(cp, "Clear selection", "smarter_suspension_clear")

		section(cp, "01", "Ride")
		slider(cp, "Bounce frequency (Hz)", "smarter_suspension_frequency", 0.5, 4, 2)
		note(cp, "Lower = softer and floatier, higher = firmer with less lean. 1.3-1.8 suits most tanks.")
		slider(cp, "Damping ratio", "smarter_suspension_damping_ratio", 0.1, 1.5, 2)
		note(cp, "0.7 settles a bump in about one bounce. Very high values can jitter in VPhysics.")
		slider(cp, "Relative damping", "smarter_suspension_rdamping", 0, 1, 2)
		note(cp, "Extra damping of all relative wheel/hull motion. 1.0 is what the tested MT-8 used.")
		slider(cp, "Front stiffness bias", "smarter_suspension_bias", -0.5, 0.5, 2)
		note(cp, "+ stiffens the front and softens the rear (calms oversteer). The hull stays level either way.")
		check(cp, "Equal spring constants (instead of equal bounce rate)", "smarter_suspension_equal_stiffness")
		note(cp, "Off: every wheel bounces at the same rate. On: same constant everywhere, preload follows the load.")

		section(cp, "02", "Geometry")
		slider(cp, "Travel angle (deg)", "smarter_suspension_travel_angle", 0, 45, 1)
		note(cp, "Wheels move backwards as they rise, like a tank's trailing arms. Helps on bumps and curbs.")
		check(cp, "Set travel angle from bump height", "smarter_suspension_auto_angle")
		slider(cp, "Design bump height", "smarter_suspension_bump_height", 0, 40, 1)
		slider(cp, "Wheel radius (0 = auto)", "smarter_suspension_radius", 0, 200, 1)
		slider(cp, "Ride height offset", "smarter_suspension_ride_offset", -20, 20, 1)
		note(cp, "Raise (+) or lower (-) the hull from where you built it.")
		slider(cp, "Arm length", "smarter_suspension_arm_length", 100, 3000, 0)
		note(cp, "Length of the two invisible locating arms. Longer = straighter travel. 1000 is tested.")
		slider(cp, "Spring length", "smarter_suspension_spring_length", 20, 400, 0)
		check(cp, "Flip front direction", "smarter_suspension_flip_front")
		check(cp, "Swap forward/side axes (if the yellow arrow points sideways)", "smarter_suspension_swap_axes")
		check(cp, "No-collide wheels with baseplate", "smarter_suspension_nocollide")

		section(cp, "03", "Travel limits (+1 rope each)")
		slider(cp, "Bump stop: max up travel (0 = off)", "smarter_suspension_up_limit", 0, 100, 1)
		check(cp, "Cap up travel at the baseplate's mass centre", "smarter_suspension_cap_com")
		slider(cp, "Droop: max down travel (0 = off)", "smarter_suspension_droop_limit", 0, 100, 1)

		section(cp, "04", "Manual overrides (all wheels)")
		slider(cp, "Spring constant (0 = auto)", "smarter_suspension_override_constant", 0, 200000, 0)
		slider(cp, "Damping (0 = auto)", "smarter_suspension_override_damping", 0, 30000, 0)
		slider(cp, "Preload (-1 = auto)", "smarter_suspension_override_preload", -1, 50, 1)

		section(cp, "05", "Display")
		check(cp, "Aim at a wheel to read its numbers", "smarter_suspension_show_labels")
		check(cp, "Show the constraint lines", "smarter_suspension_show_geometry")
		note(cp, "Corner brackets, click rings and the aim card stay on either way.")
		check(cp, "Ghost wheels at the travel limits", "smarter_suspension_show_ghosts")
		check(cp, "Interface sounds", "smarter_suspension_sounds")
		check(cp, "Half-Life style crosshair while this tool is out", "smarter_suspension_crosshair")
		if fx() then slider(cp, "HUD size", "smarter_suspension_ui_scale", 0.7, 1.6, 2) end
	end
end
