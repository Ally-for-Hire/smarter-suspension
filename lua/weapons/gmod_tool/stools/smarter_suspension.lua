-- Smarter Suspension tool: right click any part of the vehicle (the tool finds its baseplate and wheels), right click it
-- again to build. Left click adds or removes a wheel; E + right click builds too.
-- Shift + right click the baseplate instead and the tool makes the wheels itself (generated wheels).
-- All maths and constraint building live in lua/smarter_suspension/ (server only).
TOOL.Category = "Constraints"
TOOL.Name = "#tool.smarter_suspension.name"
TOOL.Command = nil
TOOL.ConfigName = ""
-- the tool gun's top-left help box: one line per control (without this list it prints "#tool.<mode>.0")
TOOL.Information = {
	{ name = "right" }, { name = "right_shift" }, { name = "left" }, { name = "right_use" }, { name = "reload" }, { name = "reload_use" },
}

TOOL.ClientConVar = {
	advanced = "0", firmness = "50", axles = "1", wheel_ratio = "0", tune_mass = "0", use_optimized = "1", hold_flat = "1", ride_reverse = "50",
	frequency = "3", damping_ratio = "0.45", equal_stiffness = "0", bias = "0", rdamping = "1",
	travel_angle = "0", auto_angle = "0", bump_height = "12", ride_offset = "0",
	arm_length = "1000", spring_length = "100", radius = "0", flip_front = "0", swap_axes = "0", nocollide = "1",
	up_limit = "0", cap_com = "0", droop_limit = "0",
	override_constant = "0", override_damping = "0", override_preload = "-1",
	manual = "", -- the advanced dropdowns the player opened (space separated); every other setting is automatic
	show_labels = "1", show_geometry = "1", show_ghosts = "0", sounds = "1", crosshair = "1", show_motion = "1", show_notes = "0",
	-- generated wheels (only a baseplate picked): 0 = the tool decides (layout.lua)
	gen_length = "0", gen_wheels = "0", gen_diameter = "0", gen_height = "0", gen_gap = "2", gen_row = "0",
}

local MODE = "smarter_suspension"
local SETTINGS = {
	"advanced", "firmness", "axles", "wheel_ratio", "tune_mass", "use_optimized", "hold_flat", "ride_reverse", "frequency", "damping_ratio", "bias", "rdamping", "travel_angle", "auto_angle", "bump_height",
	"ride_offset", "arm_length", "spring_length", "radius", "flip_front", "swap_axes", "nocollide", "up_limit",
	"cap_com", "droop_limit", "override_constant", "override_damping", "override_preload",
	"gen_length", "gen_wheels", "gen_diameter", "gen_height", "gen_gap", "gen_row",
}

-- Notification kinds (same values as the client NOTIFY_* enums, plus 4 = suspension built).
local N_GENERIC, N_ERROR, N_HINT, N_BUILT = 0, 1, 3, 4

-- The preview's fields, in the order they are sent (see writeView and readView).
local VIEW_VECS = { "fwd", "up", "right", "travelL", "armL", "comL", "baseComL" }
local VIEW_NUMS = { "angle", "mass", "parts", "parented", "swing", "ratio", "wheelMass", "springLength", "rdamping",
	"armLength", "armSide", "axles", "mu" }
local STATION_NUMS = { "k", "c", "p", "m", "f", "z", "wm", "r" }
-- generated wheels: the layout (layout.lua) and the hull box, in the hull frame (x forward, y right, z up)
local GEN_NUMS = { "n", "d", "w", "height", "gap", "row", "ground", "x0", "x1", "y0", "y1", "z0", "z1", "match", "nextGain" }
local writeView

if SERVER then
	util.AddNetworkString("SmarterSuspension_View")
	util.AddNetworkString("SmarterSuspension_Notify")
	util.AddNetworkString("SmarterSuspension_Search")

	-- Server owners: who may use the tool. An admin mod that speaks CAMI (ULX, SAM, sAdmin, ...) decides through the
	-- "Smarter Suspension" privilege; without one, this setting does.
	local access = CreateConVar("smarter_suspension_access", "0", { FCVAR_ARCHIVE, FCVAR_NOTIFY },
		"Smarter Suspension: who may use the tool when no CAMI admin mod is installed (0 everyone, 1 admins, 2 superadmins)", 0, 2)
	local PRIVILEGE = "Smarter Suspension"
	if CAMI then
		CAMI.RegisterPrivilege({ Name = PRIVILEGE, MinAccess = "user", Description = "Use the Smarter Suspension tool" })
	end

	-- Server owners: cap the wheels one build may take (each wheel gets up to 4 constraints). 0 = no cap.
	local maxWheels = CreateConVar("smarter_suspension_max_wheels", "24", { FCVAR_ARCHIVE, FCVAR_NOTIFY },
		"Smarter Suspension: most wheels one build may take (0 = no limit)", 0, 1024)

	local function notify(ply, text, kind)
		net.Start("SmarterSuspension_Notify")
		net.WriteString(text)
		net.WriteUInt(kind or N_GENERIC, 3)
		net.Send(ply)
	end

	local function allowed(ply)
		if not IsValid(ply) then return false end
		if CAMI and CAMI.PlayerHasAccess then
			-- Always pass a callback: ULib calls it unconditionally (and errors without one); most admin mods call it
			-- before returning, some only return the answer. An answer that comes later (or never) falls back to
			-- smarter_suspension_access below, and an admin mod that errors cannot break the tool.
			local answer
			local okCall, ret = pcall(CAMI.PlayerHasAccess, ply, PRIVILEGE, function(has) answer = has end)
			if okCall and answer == nil then answer = ret end
			if answer ~= nil then return answer == true end
		end
		local need = access:GetInt()
		if need >= 2 then return ply:IsSuperAdmin() end
		if need == 1 then return ply:IsAdmin() end
		return true
	end

	local function refuse(ply)
		if allowed(ply) then return false end
		notify(ply, "This server does not let you use Smarter Suspension.", N_ERROR)
		return true
	end

	-- A prop protection addon (CPPI) has the final say, with its own rules for buddies and admins. Without one, a prop
	-- someone else spawned is theirs.
	local function canUse(ply, ent)
		if not IsValid(ent) or ent:IsPlayer() or ent:IsWorld() then return false end
		if CPPI and ent.CPPICanTool then return ent:CPPICanTool(ply, MODE) == true end
		local owner
		if CPPI and ent.CPPIGetOwner then owner = ent:CPPIGetOwner() elseif ent.GetCreator then owner = ent:GetCreator() end
		if IsValid(owner) and owner ~= ply then return false end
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
		if cfg.advanced == 0 then cfg.use_optimized, cfg.travel_angle = 1, 0 end -- their controls are in the advanced menu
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

	-- a build made on frozen props hangs in the air until the player frees them
	local function frozen(e)
		local po = IsValid(e) and e.GetPhysicsObject and e:GetPhysicsObject()
		return IsValid(po) and not po:IsMoveable()
	end
	local function anyFrozen(stations)
		for _, st in ipairs(stations) do if frozen(st.wheel) then return true end end
		return false
	end

	-- Build puts a working suspension under the vehicle at once, then the tool works out this vehicle's own (sv_core.lua SS.Tailor) in
	-- the background and swaps it in by itself. That takes minutes, in small slices: every search on the server together gets
	-- SEARCH_TIME of a 15 ms tick. A player's vehicles are searched one after the other.
	local SEARCH_TIME = 0.004
	local queues, running = {}, 0 -- player -> jobs still to search, the first at work
	local tuning = setmetatable({}, { __mode = "k" }) -- baseplate -> its job, until it is delivered or dropped
	local function drop(job)
		job.dead = true
		if tuning[job.base] == job then tuning[job.base] = nil end
	end
	local function tellSearch(ply, share) -- to the owner's screen; below 0: it is over
		net.Start("SmarterSuspension_Search")
		net.WriteFloat(share)
		net.Send(ply)
	end

	-- the vehicle as Build left it: nothing undone, removed or handed to someone else
	local function standing(job)
		if job.dead or not job.plan or not IsValid(job.ply) or not IsValid(job.base) or not allowed(job.ply) or not canUse(job.ply, job.base) then return false end
		for _, c in ipairs(job.parts) do if not IsValid(c) then return false end end
		for _, st in ipairs(job.plan.stations) do if not canUse(job.ply, st.wheel) then return false end end
		return true
	end
	-- Rolling slowly counts too: stock tyres that are not spheres creep on flat ground by themselves, on a plain Axis as well (14 to 34
	-- units/s measured on a dedicated server), so such a vehicle never stands still.
	local CREEP = 40
	local function resting(base)
		local po = base:GetPhysicsObject()
		if not IsValid(po) then return false end
		local v = po:GetVelocity()
		return not po:IsMoveable() or v:Length() < CREEP and math.abs(v.z) < 5 and po:GetAngleVelocity():Length() < 5
	end
	-- swaps it in once the vehicle has rested for a second: changing springs on a moving one would kick it
	local function deliver(job)
		if not job.building then
			if not standing(job) then return drop(job) end
			job.still = resting(job.base) and (job.still or 0) + 1 or 0
			if job.still == 0 and not job.asked then
				job.asked = true
				notify(job.ply, "Your tuned suspension is ready. Stop for a second and it swaps in.", N_HINT)
			end
			if job.still >= 4 then
				drop(job)
				SmarterSuspension.Swap(job.ply, job.plan, function(p)
					if not IsValid(job.ply) then return end
					local calmer = 100 * (1 - p.tailored.rate / p.ordinary.rate)
					notify(job.ply, calmer >= 3 and ("Ride tuned: rough ground shakes it %.0f%% less, and it leans %.1f deg in hard turns."):format(calmer, p.tailored.lean)
						or p.stations[1].stop and "Ride tuned: it stands still on flat ground now, and the wheels still give way over bumps."
						or "Ride tuned. At this Firmness it rides about as before: lower Firmness and build again for a calmer ride.", N_BUILT)
				end, function(_, reason)
					if IsValid(job.ply) then notify(job.ply, "Build stopped: " .. reason .. ". Nothing was left half built.", N_ERROR) end
				end)
				return
			end
		end
		timer.Simple(0.25, function() deliver(job) end)
	end

	-- one slice of a search; true while it has work left
	local function slice(job)
		job.began = SysTime()
		local okRun, fig, why = coroutine.resume(job.co)
		if okRun and coroutine.status(job.co) ~= "dead" then return true end
		job.found = okRun and fig ~= nil and fig ~= false
		if not okRun then ErrorNoHalt("Smarter Suspension: " .. tostring(fig) .. "\n") end
		if not job.found and IsValid(job.base) then
			SmarterSuspension.KeepOrdinary(job.base, job.look)
			if job.told and okRun and IsValid(job.ply) then notify(job.ply, why, N_HINT) end
		end
		return false
	end
	local function work(ply)
		local list = queues[ply]
		while list[1] and list[1].dead do table.remove(list, 1) end
		local job = list[1]
		if not job or not IsValid(ply) then
			for _, left in ipairs(list) do drop(left) end -- the player left
			queues[ply], running = nil, running - 1
			if IsValid(ply) then tellSearch(ply, -1) end
			return
		end
		if slice(job) then
			if CurTime() >= (job.tell or 0) then
				job.tell = CurTime() + 0.3
				tellSearch(ply, job.share)
			end
		else
			table.remove(list, 1)
			if job.found then deliver(job) else drop(job) end
		end
		SmarterSuspension.NextTick(function() work(ply) end)
	end

	-- The job that tunes what Build is about to make, or nil when it needs none. Called before the build, so the search reads the
	-- vehicle as the player placed it. Building again carries on with the same search unless the vehicle has changed.
	-- Second: the layout of the wheels the tool is about to make (SS.Generate), so that Build need not work it out again.
	local function tune(ply, base, wheels, cfg)
		local list
		if #wheels > 0 then list = {} for i, w in ipairs(wheels) do list[i] = w end end
		local plan
		if list then plan = SmarterSuspension.Plan(base, list, cfg) else plan = SmarterSuspension.PlanGenerated(base, cfg) end
		if not plan then return end
		local gen = plan.gen
		local look, old = SmarterSuspension.Look(plan, cfg), tuning[base]
		local wants = SmarterSuspension.WantsTuning(plan, cfg)
		if old then
			if wants and not old.found and SmarterSuspension.SameLook(old.look, look) then return old, gen end
			drop(old)
		end
		if not wants then return nil, gen end
		local job = { ply = ply, base = base, look = look, share = 0 }
		local function rest(share)
			job.share = share or job.share
			if SysTime() - job.began > SEARCH_TIME / math.max(1, running) then coroutine.yield() end
			return job.dead
		end
		job.co = coroutine.create(function()
			if list then return SmarterSuspension.Tailor(base, list, cfg, rest) end
			return SmarterSuspension.TailorGenerated(base, cfg, rest, gen)
		end)
		if not slice(job) then return nil, gen end -- settled at once: Build uses what it found
		tuning[base] = job
		if queues[ply] then
			table.insert(queues[ply], job)
		else
			queues[ply], running = { job }, running + 1
			SmarterSuspension.NextTick(function() work(ply) end)
		end
		return job, gen
	end

	function TOOL:SSBuild()
		local ply = self:GetOwner()
		if refuse(ply) or throttled(ply) then return false end
		if not self:SSCheckOwnership() then
			notify(ply, "You do not own every selected prop.", N_ERROR)
			return false
		end
		-- a rebuild, or a build too big for one tick, finishes on later ticks (see SS.Build), so report from the callback.
		-- With only a baseplate picked, the tool makes the wheels itself (sv_core.lua SS.BuildGenerated).
		if not IsValid(self.SSBase) then
			notify(ply, "Right click your vehicle first (any part of it).", N_HINT)
			return false
		end
		local wheels = self:SSWheels()
		if #wheels == 0 and not self.SSGen then
			notify(ply, "Left click the wheels first, or Shift + right click the baseplate to have the tool make them.", N_HINT)
			return false
		end
		local cfg = self:SSSettings()
		local job, gen = tune(ply, self.SSBase, wheels, cfg)
		local build = #wheels == 0 and function(c, done, failed) return SmarterSuspension.BuildGenerated(ply, self.SSBase, c, done, failed, gen) end
			or function(...) return SmarterSuspension.Build(ply, self.SSBase, wheels, ...) end
		if job then job.building, job.plan, job.parts = true, nil, nil end
		local plan, result = build(cfg, function(p, parts)
			if job then job.building, job.plan, job.parts = false, p, parts end
			if not IsValid(ply) then return end
			notify(ply, (p.tailored and "Tuned suspension built: %d wheels, %d constraints (%d old wheel links replaced)%s."
				or "Suspension built: %d wheels, %d constraints (%d old wheel links replaced)%s.")
				:format(#p.stations, p.created, p.removed, p.ticks > 2 and (", spread over %d ticks to spare the server"):format(p.ticks) or ""), N_BUILT)
			if frozen(self.SSBase) or anyFrozen(p.stations) then
				notify(ply, "Unfreeze it: hold the physgun, look at the hull and press R. Grabbing it frees only the part you grab.", N_HINT)
			end
			if job and not job.dead and not job.told then
				job.told = true
				notify(ply, "Drive it now. The tool tunes the ride for this vehicle in the background (a few minutes) and swaps it in by itself.", N_HINT)
			end
			if p.links then
				notify(ply, "Wheels linked: each side spins with its hub wheel (the middle one, or the rearmost when the side "
					.. "has an even count). Drive the hub wheels.", N_HINT)
			end
			if p.wheelRatio > 0 and p.stations[1] and not p.setWheelMass then
				notify(ply, ("Wheel masses set to %.0f kg each (hull to wheel %g:1). Undo puts the old masses back.")
					:format(p.stations[1].wheelMass, p.wheelRatio), N_HINT)
			end
			for _, w in ipairs(p.warnings) do notify(ply, w, N_HINT) end
			self.SSForce = true
		end, function(_, reason)
			if job then drop(job) end
			if IsValid(ply) then notify(ply, "Build stopped: " .. reason .. ". Nothing was left half built.", N_ERROR) end
		end)
		if not plan then
			if job then drop(job) end
			notify(ply, result, N_ERROR)
			return false
		end
		return true
	end

	function TOOL:SSRemove()
		local ply = self:GetOwner()
		if refuse(ply) or throttled(ply) then return false end
		if not self:SSCheckOwnership() then
			notify(ply, "You do not own every selected prop.", N_ERROR)
			return false
		end
		if IsValid(self.SSBase) and tuning[self.SSBase] then drop(tuning[self.SSBase]) end
		local wheels = self:SSWheels()
		if #wheels == 0 and IsValid(self.SSBase) then -- only the baseplate: take its generated wheels away
			local gone = SmarterSuspension.GeneratedWheels(self.SSBase)
			SmarterSuspension.CancelBuild(self.SSBase)
			if #gone == 0 then
				notify(ply, "No wheels made by this tool here. Left click your wheels, then remove.", N_HINT)
				return false
			end
			for _, w in ipairs(gone) do w:Remove() end
			notify(ply, ("Removed %d generated wheels and their suspension."):format(#gone))
			self.SSForce = true
			return true
		end
		local removed = SmarterSuspension.Remove(self.SSBase, wheels)
		notify(ply,("Removed %d suspension constraints (wheel to baseplate and wheel to wheel)."):format(removed))
		self.SSForce = true
		return removed > 0
	end

	function TOOL:SSClear()
		self.SSBase = nil
		self.SSGen = false
		self.SSFound = false
		self.SSList = {}
		self.SSForce = true
	end

	local function round(v, d)
		local m = 10 ^ (d or 2)
		if isvector(v) then return Vector(math.Round(v.x * m) / m, math.Round(v.y * m) / m, math.Round(v.z * m) / m) end
		return math.Round(v * m) / m
	end

	-- The preview travels as a fixed sequence of fields (readView on the client reads the same order), never as a table.
	local function wNum(v) net.WriteDouble(v or 0) end
	local function wVec(v) wNum(v.x) wNum(v.y) wNum(v.z) end
	local function wOpt(v) net.WriteBool(v ~= nil) if v ~= nil then wNum(v) end end
	writeView = function(v)
		net.WriteUInt(v.base, 16)
		net.WriteUInt(#v.wheels, 16)
		for _, e in ipairs(v.wheels) do net.WriteUInt(e, 16) end
		net.WriteBool(v.error ~= nil)
		if v.error then net.WriteString(v.error) end
		net.WriteBool(v.fwd ~= nil)
		if not v.fwd then return end
		for _, k in ipairs(VIEW_VECS) do wVec(v[k]) end
		for _, k in ipairs(VIEW_NUMS) do wNum(v[k]) end
		net.WriteUInt(#v.warnings, 16)
		for _, w in ipairs(v.warnings) do net.WriteString(w) end
		net.WriteUInt(#v.notes, 16)
		for _, w in ipairs(v.notes) do net.WriteString(w) end
		net.WriteBool(v.links ~= nil)
		if v.links then
			net.WriteUInt(#v.links, 16)
			for _, l in ipairs(v.links) do net.WriteUInt(l[1], 16) net.WriteUInt(l[2], 16) end
		end
		net.WriteBool(v.gen ~= nil)
		if v.gen then
			for _, k in ipairs(GEN_NUMS) do wNum(v.gen[k]) end
			net.WriteString(v.gen.model or "")
		end
		net.WriteBool(v.feel ~= nil) -- the vehicle's own suspension: how the one these dials pick rides
		if v.feel then for i = 1, 6 do wNum(v.feel[i]) end end
		net.WriteBool(v.kept or false) -- the search found ordinary springs best here
		net.WriteBool(v.weighs or false) -- Build sets the wheel weight the search chose
		net.WriteUInt(#v.stations, 16)
		for _, st in ipairs(v.stations) do
			net.WriteUInt(st.e, 16)
			wVec(st.cL)
			for _, k in ipairs(STATION_NUMS) do wNum(st[k]) end
			wOpt(st.ul) wOpt(st.dl)
			net.WriteBool(st.a1 ~= nil) -- a tailored layout: where its two ropes and its spring end on the hull
			if st.a1 then wVec(st.a1) wVec(st.a2) wVec(st.sL) end
		end
	end

	-- Compact, rounded preview for the owner's HUD; only sent when it changes.
	function TOOL:SSView()
		local wheels = self:SSWheels()
		local view = { wheels = {}, base = IsValid(self.SSBase) and self.SSBase:EntIndex() or 0 }
		for i, w in ipairs(wheels) do view.wheels[i] = w:EntIndex() end
		if view.base == 0 or #wheels == 1 or (#wheels == 0 and not self.SSGen) then return view end
		local plan, err
		if #wheels == 0 then -- only a baseplate: preview the wheels the tool would make
			plan, err = SmarterSuspension.PlanGenerated(self.SSBase, self:SSSettings())
		else
			plan, err = SmarterSuspension.Plan(self.SSBase, wheels, self:SSSettings())
		end
		if not plan then view.error = err return view end
		view.mu = plan.mu and round(plan.mu, 3) or 0 -- the wheels' tyre friction (handling.lua); 0: unknown
		if plan.gen then
			local g, b = plan.gen.lay, plan.gen.box
			view.gen = { n = g.n, d = round(g.d, 1), w = round(g.w, 1), height = round(g.height, 1), gap = round(g.gap, 1),
				row = round(g.row, 1), ground = round(g.ground, 1), x0 = round(b.x0, 1), x1 = round(b.x1, 1),
				y0 = round(b.y0, 1), y1 = round(b.y1, 1), z0 = round(b.z0, 1), z1 = round(b.z1, 1), model = plan.gen.model }
		end
		view.fwd, view.up, view.right = plan.forward, plan.up, plan.right
		view.travelL, view.armL = round(plan.travelL, 4), round(plan.armL, 4)
		view.angle, view.comL, view.baseComL = round(plan.angle, 1), round(plan.comL, 1), round(plan.baseComL, 1)
		view.mass, view.parts, view.parented = round(plan.mass, 0), plan.parts, plan.parented
		view.swing = round(plan.swing or 0, 0)
		view.ratio, view.wheelMass = round(plan.ratio, 2), round(plan.wheelMass, 0)
		view.springLength, view.rdamping = plan.springLength, round(plan.rdamping, 2)
		view.armLength, view.armSide = plan.armLength, plan.angle >= 0 and -1 or 1
		view.warnings, view.notes = plan.warnings, plan.notes
		view.axles, view.links = plan.axles, plan.links
		local own = plan.tailored
		view.feel = own and { round(own.rate, 1), round(own.back, 1), round(own.lean, 1), round(own.leanSide, 1), round(own.leanFore, 1), round(plan.ordinary.rate, 1) } or nil
		view.kept = not own and SmarterSuspension.KeepsOrdinary(plan, self:SSSettings())
		view.weighs = plan.setWheelMass or false
		view.stations = {}
		for i, st in ipairs(plan.stations) do
			view.stations[i] = {
				e = st.wheel:EntIndex(), cL = round(st.centerL, 1),
				k = round(st.constant, 0), c = round(st.damping, 0), p = round(st.preload, 2),
				m = st.load > 0 and round(st.massShare, 0) or 0, f = round(st.frequency, 2), z = round(st.zeta, 2),
				wm = round(st.wheelMass, 0), r = round(st.radius, 1), ul = st.upLimit and round(st.upLimit, 1),
				dl = st.droopLimit and round(st.droopLimit, 1),
				a1 = st.arms and round(st.arms[1], 1), a2 = st.arms and round(st.arms[2], 1), sL = st.springL and round(st.springL, 1),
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
		writeView(view)
		net.Send(self:GetOwner())
	end

	function TOOL:LeftClick(trace)
		local ent, ply = trace.Entity, self:GetOwner()
		if refuse(ply) or not canUse(ply, ent) then return false end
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
		if #wheels == 0 and not IsValid(self.SSBase) then
			notify(ply, "Picked as a wheel. If that is the hull, left click it again and right click it instead.", N_HINT)
		end
		wheels[#wheels + 1] = ent
		self.SSGen = false -- picking wheels by hand: no generated ones
		self.SSForce = true
		return true
	end

	function TOOL:RightClick(trace)
		local ply = self:GetOwner()
		if ply:KeyDown(IN_USE) then return self:SSBuild() end
		local ent = trace.Entity
		if refuse(ply) or not canUse(ply, ent) then return false end
		-- any part of the vehicle will do: the hull a noob sees is parented armour, the baseplate hides inside it
		ent = SmarterSuspension.FindBase(ent)
		if not canUse(ply, ent) then return false end
		local wheels, shift = self:SSWheels(), ply:KeyDown(IN_SPEED)
		local ready = self.SSGen or #wheels >= 2
		if ent == self.SSBase and ready and (self.SSGen or not shift) then
			if CurTime() < (self.SSPicked or 0) + 0.4 then return false end -- a double click only picks
			return self:SSBuild()
		end
		for i = #wheels, 1, -1 do
			-- wheels the tool found for another vehicle go with it; hand-picked ones stay
			if wheels[i] == ent or (self.SSFound and ent ~= self.SSBase) then table.remove(wheels, i) end
		end
		self.SSBase, self.SSFound, self.SSPicked = ent, self.SSFound and #wheels > 0, CurTime()
		self.SSForce = true
		-- Shift: the tool makes this baseplate's wheels (generated). Plain: it finds the player's own, unless picked by hand
		self.SSGen = shift or (#wheels == 0 and #SmarterSuspension.GeneratedWheels(ent) > 0)
		if self.SSGen then
			if #wheels > 0 then
				notify(ply, ("Your %d picked wheels were let go: the tool makes its own here. To use yours, press R, then right click the vehicle without Shift."):format(#wheels), N_HINT)
			end
			for i = #wheels, 1, -1 do table.remove(wheels, i) end
			notify(ply, "The tool makes these wheels. Right click again to build.", N_HINT)
			return true
		end
		if #wheels > 0 then return true end
		local own = SmarterSuspension.FindWheels(ent, function(e) return canUse(ply, e) end)
		local cap = maxWheels:GetInt()
		if #own < 2 then
			notify(ply, "No wheels found on it. Shift + right click and the tool makes them, or left click your own.", N_HINT)
		elseif cap > 0 and #own > cap then
			notify(ply, ("This server allows at most %d wheels per suspension."):format(cap), N_ERROR)
		else
			self.SSList, self.SSFound = own, true
			notify(ply, ("Found your %d wheels. Right click again to build. Wrong wheel? Left click it."):format(#own), N_HINT)
		end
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
	local L = SmarterSuspensionFX and SmarterSuspensionFX.L or function(t) return t end -- translations (lang.lua)
	language.Add("tool.smarter_suspension.name", L("Smarter Suspension"))
	language.Add("tool.smarter_suspension.desc", L("Builds a level, damped elastic suspension from your contraption's real masses"))
	language.Add("tool.smarter_suspension.right", L("Pick your vehicle (any part of it). Again: build"))
	language.Add("tool.smarter_suspension.right_shift", L("Shift: pick it and let the tool make the wheels"))
	language.Add("tool.smarter_suspension.left", L("Add or remove a wheel"))
	language.Add("tool.smarter_suspension.right_use", L("Build the suspension"))
	language.Add("tool.smarter_suspension.reload", L("Clear the selection"))
	language.Add("tool.smarter_suspension.reload_use", L("Remove the suspension from the selected wheels"))

	-- All drawing lives in lua/smarter_suspension/cl_fx.lua (global SmarterSuspensionFX).
	local function fx() return SmarterSuspensionFX end
	local view = {}
	local function rNum() return net.ReadDouble() end
	local function rVec() return Vector(rNum(), rNum(), rNum()) end
	local function rOpt() if net.ReadBool() then return rNum() end end
	local function readView()
		local v = { base = net.ReadUInt(16), wheels = {} }
		for i = 1, net.ReadUInt(16) do v.wheels[i] = net.ReadUInt(16) end
		if net.ReadBool() then v.error = net.ReadString() end
		if not net.ReadBool() then return v end
		for _, k in ipairs(VIEW_VECS) do v[k] = rVec() end
		for _, k in ipairs(VIEW_NUMS) do v[k] = rNum() end
		v.warnings = {}
		for i = 1, net.ReadUInt(16) do v.warnings[i] = net.ReadString() end
		v.notes = {}
		for i = 1, net.ReadUInt(16) do v.notes[i] = net.ReadString() end
		if net.ReadBool() then
			v.links = {}
			for i = 1, net.ReadUInt(16) do v.links[i] = { net.ReadUInt(16), net.ReadUInt(16) } end
		end
		if net.ReadBool() then
			v.gen = {}
			for _, k in ipairs(GEN_NUMS) do v.gen[k] = rNum() end
			v.gen.model = net.ReadString()
		end
		if net.ReadBool() then v.feel = { rNum(), rNum(), rNum(), rNum(), rNum(), rNum() } end
		v.kept, v.weighs = net.ReadBool(), net.ReadBool()
		v.stations = {}
		for i = 1, net.ReadUInt(16) do
			local st = { e = net.ReadUInt(16), cL = rVec() }
			for _, k in ipairs(STATION_NUMS) do st[k] = rNum() end
			st.ul, st.dl = rOpt(), rOpt()
			if net.ReadBool() then st.a1, st.a2, st.sL = rVec(), rVec(), rVec() end
			v.stations[i] = st
		end
		return v
	end
	net.Receive("SmarterSuspension_View", function()
		view = readView()
		if fx() then fx().SetView(view) end
	end)
	net.Receive("SmarterSuspension_Search", function()
		local s = { share = net.ReadFloat(), at = RealTime() }
		if fx() then fx().search = s.share >= 0 and s or nil end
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
	local function manual(name) -- is this advanced dropdown open?
		local cv = GetConVar("smarter_suspension_manual")
		return cv and (" " .. cv:GetString() .. " "):find(" " .. name .. " ", 1, true) ~= nil
	end
	-- Generated wheels: 0 means automatic, and the slider says what the tool chose (the server's plan of the hull you
	-- picked) or, with nothing picked yet, how it will choose.
	local function gen() local v = fx() and fx().view return v and v.gen end
	-- how the suspension worked out for this vehicle rides at the dials' present setting: forward, reverse, lean
	local function feel() local v = fx() and fx().view return v and not v.error and v.feel end
	local function idle() local v = fx() and fx().view return v and v.kept and "Ordinary springs suit this vehicle" or "Works once the ride is tuned" end
	local function ownWheels() local v = fx() and fx().view return v and not v.gen and v.wheels and #v.wheels > 0 end
	local SAY = {
		gen_length = function(v)
			local g = gen()
			if v <= 0 then return g and ("Auto: %d long, under the weight"):format(g.row) or "Auto: 85% of the hull, steady" end
			return ("Track %d long on the ground"):format(v)
		end,
		gen_wheels = function(v)
			local g = gen()
			local m = g and g.match and (" %d%% like a track"):format(g.match * 100 + 0.5) or ""
			if v < 1 then return g and ("Auto: %d a side,"):format(g.n) .. m or "Auto: 5 when they fit" end
			return ("%d a side,"):format(v) .. m
		end,
		gen_diameter = function(v)
			local g = gen()
			if v <= 0 then return g and ("Auto: %d across"):format(g.d) or "Auto: from the hull's size" end
			return ("%d across"):format(v)
		end,
		gen_height = function(v)
			local g = gen()
			if v <= 0 then return g and ("Auto: hull %d above ground"):format(g.height) or "Auto: from the wheel size" end
			return ("Hull bottom %d above ground"):format(v)
		end,
		gen_gap = function(v)
			if v >= 0 then return ("Wheels %d out from the hull sides"):format(v) end
			return ("Wheels %d under the hull"):format(-v)
		end,
		gen_row = function(v)
			if v <= 0 then return "Auto: matches a track's turning" end
			return ("Wheels span %d%% of the hull length"):format(v)
		end,
		ride_reverse = function()
			local f = feel()
			return f and ("Reverse %.0f\194\176/s, forward %.0f\194\176/s"):format(f[2], f[1]) or idle()
		end,
		firmness = function(v)
			local f = feel()
			if f then return ("Leans %.1f\194\176, shakes %.0f\194\176/s (was %.0f)"):format(f[3], f[1], f[6]) end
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
			if feel() then return "Set by the tuned suspension" end
			if manual("bump_angle") then return "Set from the design bump height" end
			if v <= 0 then return "Straight up and down" end
			if v > 20 then return "Steep: driven wheels shake" end
			return v < 15 and "Rises slightly backwards" or "Rises backwards (trailing arms)"
		end,
		bump_height = function()
			return manual("bump_angle") and "Used for the travel angle" or "Used by the preview's bump only"
		end,
		radius = function(v) return v <= 0 and "Auto: measured from each wheel" or "Same radius for every wheel" end,
		wheel_ratio = function(v)
			local view = fx() and fx().view or {}
			if v <= 0 then
				if view.weighs and view.stations and view.stations[1] then return ("Tuning chose %d kg each"):format(view.stations[1].wm) end
				local st = view.gen and view.stations and view.stations[1]
				return st and st.wm and ("Auto: %d kg each"):format(st.wm) or "Off: keeps your wheel masses"
			end
			if view.mass and view.wheels and #view.wheels > 0 then
				local kg = math.max(1, view.mass / #view.wheels / v)
				if v > 5 then return ("%.0f kg each: light, less damping"):format(kg) end
				if v < 1 then return ("%.0f kg each: heavy, shoves the hull"):format(kg) end
				return ("Sets each wheel to %.0f kg"):format(kg)
			end
			if v > 5 then return "Very light wheels: less damping" end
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
		local say = SAY[name]
		if name:sub(1, 4) == "gen_" then -- these shape only the wheels the tool makes
			say = function(v) return ownWheels() and "Not used with your own wheels" or SAY[name](v) end
		end
		return slider(cp, label, "smarter_suspension_" .. name, lo, hi, dec, say)
	end

	local function check(cp, label, cvar)
		if fx() then return fx().Check(cp, label, cvar) end
		return cp:CheckBox(label, cvar)
	end

	-- Explanations live in each control's hover tooltip, never as text blocks in the menu.
	local function tip(p, text)
		if not (p and p.SetTooltip and text) then return p end
		if fx() and fx().Tip then fx().Tip(p, text) else p:SetTooltip(text) end
		p.ssTip = true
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
		tip(check(cp, "Ghost hull plays the motion preview", "smarter_suspension_show_motion"),
			"A see-through copy of your hull bumps, leans and dives in place on your settings, like the menu preview.")
		tip(check(cp, "Show tuning notes", "smarter_suspension_show_notes"),
			"What the tool worked around for you, like eased damping or old axles it will replace. Problems you need to fix "
			.. "always show.")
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

	-- Two menus. Simple (the default): the preview, Build, the levers for the ride and the wheel choice; each slider says what
	-- it does live and explains itself on hover. Advanced: the same, plus every other setting as a dropdown that stays
	-- automatic until opened. Ticking the box rebuilds the panel; opening a dropdown only shows its rows.
	function TOOL.BuildCPanel(cp)
		cp:ClearControls() -- a panel is only ever one menu: building it again replaces the first
		if fx() then fx().Header(cp) end
		local cv = GetConVar("smarter_suspension_advanced")
		local advanced = cv and cv:GetBool()
		tip(button(cp, "Build suspension", "smarter_suspension_build", true),
			"No wheels yet: Shift + right click the baseplate, then press this (or E + right click). The tool makes the wheels "
			.. "you see in the world and builds the suspension, even in midair. Your own wheels: right click the vehicle, "
			.. "check the wheels it found, then press this; they stay where they are. Mass is read from everything physically constrained to the baseplate; "
			.. "parented props are ignored. Drive at once: the tool then tunes the ride for this vehicle alone in the background, and swaps it in while you stand still. Dupe with AdvDupe2.")
		tip(button(cp, "Remove suspension", "smarter_suspension_remove"),
			"Takes this tool's constraints off the selected wheels and puts back their old masses (or E + Reload). With only "
			.. "the baseplate picked, removes the wheels the tool made for it.")

		section(cp, "01", "Ride")
		tip(rideSlider(cp, "Firmness", "firmness", 0, 100, 0),
			"How far the hull may lean in a hard turn or stop. Firmer stays flatter and feels the bumps more. 50 is a good start.")
		tip(rideSlider(cp, "Steady in reverse", "ride_reverse", 0, 100, 0),
			"Works on a tuned vehicle: move it, then Build. Left: the smoothest ride forwards, rougher in reverse. "
			.. "Right: as smooth in reverse as this vehicle can be.")
		tip(rideSlider(cp, "Ride height", "ride_offset", -20, 20, 1), "Raise (+) or lower (-) the hull from where you built it.")
		tip(check(cp, "Stand still on flat ground", "smarter_suspension_hold_flat"),
			"Works on a tuned vehicle: tick it, then Build. On: where the vehicle allows it, the hull stands as still on flat ground as on a plain Axis, and the wheels still give way over bumps. "
			.. "Off: calmer over bumps, and over more of the tallest ones. Very heavy hulls on light wheels ride the same either way.")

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
			"0 keeps your wheel masses (wheels the tool makes get a fitting one). Above 0, Build gives every wheel the hull's weight per wheel divided by this ratio: "
			.. "2 to 5 rides best, above 5 they can hold less damping, below 1 bumps shove the hull. Undo puts the old "
			.. "masses back.")
		tip(check(cp, "The tool may change wheel weight", "smarter_suspension_tune_mass"),
			"Off: your wheels keep their weight and the tool gets the most out of them. On: tuning also picks the wheels' weight, which can be the biggest single gain.")

		-- Shift + right click the baseplate and the tool makes the wheels: these set them (0 = automatic).
		section(cp, "03", "Wheels the tool makes")
		tip(rideSlider(cp, "Track length", "gen_length", 0, 1500, 0),
			"Shift + right click the baseplate to use these. The length of track the tool's wheels stand in for, on "
			.. "the ground; the wheels go where they drive like that track. 0: 85% of the hull, centred under the weight and "
			.. "set so it cannot tip before it slides.")
		tip(rideSlider(cp, "Wheels per side", "gen_wheels", 0, 18, 0),
			"Wheels along the track. More act more like a real track, with quickly shrinking returns: 3 a side act 86% like "
			.. "it, 5 act 91%, 7 act 93%, 9 act 95%. An even count drives exactly like the odd count below it. 0: the "
			.. "fewest that act like the track (5 when they fit).")
		tip(rideSlider(cp, "Wheel size", "gen_diameter", 0, 400, 0),
			"Diameter of the wheels the tool makes (spheres, like the Make Spherical tool), 8 to 400. Bigger climbs higher "
			.. "steps (about a quarter of the radius); grip is the same at any size. 0: about half the hull's height.")
		tip(rideSlider(cp, "Hull height", "gen_height", 0, 150, 0),
			"How high the hull's bottom stands above the ground on the wheels the tool makes. 0: from the wheel size.")

		tip(check(cp, "Show every setting (advanced)", "smarter_suspension_advanced"),
			"Every other setting as a dropdown. Closed, the tool works it out; open one to set it yourself.")
		if not advanced then return end

		section(cp, "04", "Springs")
		tip(check(cp, "Tune the ride for this vehicle", "smarter_suspension_use_optimized"),
			"On: after Build the tool works out this vehicle's own suspension and swaps it in. Off: ordinary springs, so you can feel the difference. "
			.. "Opening a spring setting below also keeps ordinary springs, set your way.")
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

		section(cp, "05", "Geometry")
		tip(rideSlider(cp, "Travel angle (deg)", "travel_angle", 0, 45, 1),
			"0: the wheels move straight up and down. Above 0 they rise backwards, like trailing arms, climb steps "
			.. "more easily and kick a gun less. Driven backwards it kicks more: use 0 if you reverse a lot.")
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
			"Automatic: where the guns point, else found from the wheel layout. Open only if the yellow arrow on the baseplate points the wrong way.",
			function()
				return check(cp, "Flip front direction", "smarter_suspension_flip_front"),
					check(cp, "Swap forward/side axes (if the arrow points sideways)", "smarter_suspension_swap_axes")
			end)
		knob(cp, "nocollide", "No-collide",
			"Automatic: on, so wheels never snag on the hull or rub each other (rubbing tilts a hull with a travel angle). "
			.. "Open to turn it off when wheels must touch the hull.",
			function() return check(cp, "No-collide wheels with baseplate and each other", "smarter_suspension_nocollide") end)
		knob(cp, "gen_gap", "Wheel gap",
			"How far the wheels the tool makes sit out from the hull's sides. Automatic: 2 out from the baseplate and the props held to it, under parented armour. Open: from the full outline, armour included; below 0 they tuck under the hull.",
			function() return rideSlider(cp, "", "gen_gap", -60, 60, 0) end)
		knob(cp, "gen_row", "Row length",
			"How much of the hull's length the wheels the tool makes cover, front wheel to back wheel. Automatic: spaced "
			.. "so they resist turning and tipping as much as a track along 85% of the hull would (README: Handling).",
			function() return rideSlider(cp, "", "gen_row", 30, 120, 0) end)

		section(cp, "06", "Travel limits (+1 rope each)")
		knob(cp, "bump_stop", "Bump stop",
			"Automatic: off. Stops a wheel rising past a height; limits only stop the extremes, not the ride in between.",
			function()
				return rideSlider(cp, "", "up_limit", 0, 100, 1),
					tip(check(cp, "Cap up travel at the baseplate's mass centre", "smarter_suspension_cap_com"),
						"Stops wheels rising past the hull's centre of mass, so it cannot sit on its belly.")
			end)
		knob(cp, "droop", "Droop", "Automatic: off. Limits how far a wheel can drop.",
			function() return rideSlider(cp, "", "droop_limit", 0, 100, 1) end)

		section(cp, "07", "Manual overrides (all wheels)")
		knob(cp, "override_constant", "Spring constant", "Automatic: from the mass and bounce rate. Open for the same spring on every wheel.",
			function() return rideSlider(cp, "", "override_constant", 0, 200000, 0) end)
		knob(cp, "override_damping", "Damper", "Automatic: from the mass and damping, capped so light wheels do not shake. Open: not capped.",
			function() return rideSlider(cp, "", "override_damping", 0, 30000, 0) end)
		knob(cp, "override_preload", "Preload", "Automatic: holds your ride height. A fixed preload may change it.",
			function() return rideSlider(cp, "", "override_preload", -1, 50, 1) end)

		display(cp, "08")
	end

	local buildPanel = TOOL.BuildCPanel
	cvars.AddChangeCallback("smarter_suspension_advanced", function()
		local cp = controlpanel and controlpanel.Get(MODE)
		if not IsValid(cp) or not cp:GetInitialized() then return end -- not opened yet: the game builds it on opening
		buildPanel(cp)
	end, "SmarterSuspensionMenu")
end
