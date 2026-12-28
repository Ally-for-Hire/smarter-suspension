-- Any vehicle: fifteen odd builds (weight off centre, tilted and turned baseplates, raised sprockets, a trike, 30 kg to
-- 40 t) through SS.Plan, then Build itself: it builds, tunes in the background and swaps the result in. Entities have real rotations here.
SysTime = os.clock
-- luajit tests/test_any_vehicle.lua
local fails, checks = 0, 0
local function ok(c, msg) checks = checks + 1 if not c then fails = fails + 1 print("FAIL " .. msg) end end
local V = {} V.__index = V
function Vector(x,y,z) if type(x)=="table" then return setmetatable({x=x.x,y=x.y,z=x.z},V) end return setmetatable({x=x or 0,y=y or 0,z=z or 0},V) end
V.__add=function(a,b) return Vector(a.x+b.x,a.y+b.y,a.z+b.z) end V.__sub=function(a,b) return Vector(a.x-b.x,a.y-b.y,a.z-b.z) end
V.__unm=function(a) return Vector(-a.x,-a.y,-a.z) end
V.__mul=function(a,b) if type(a)=="number" then a,b=b,a end return Vector(a.x*b,a.y*b,a.z*b) end
V.__div=function(a,b) return Vector(a.x/b,a.y/b,a.z/b) end V.__eq=function(a,b) return a.x==b.x and a.y==b.y and a.z==b.z end
function V:Dot(b) return self.x*b.x+self.y*b.y+self.z*b.z end
function V:Cross(b) return Vector(self.y*b.z-self.z*b.y,self.z*b.x-self.x*b.z,self.x*b.y-self.y*b.x) end
function V:Length() return math.sqrt(self:Dot(self)) end
function V:GetNormalized() local l=self:Length() return l>0 and self/l or Vector() end
Angle=function() return {} end isvector=function(v) return getmetatable(v)==V end
local noop=setmetatable({}, {__call=function(s) return s end,__index=function(s) return s end})
setmetatable(_G,{__index=function() return noop end}) SERVER,CLIENT=true,false
IsValid=function(x) return x~=nil and x~=false and x~=noop and not (type(x)=="table" and rawget(x,"removed")) end
include=function(p) return dofile("lua/"..p) end
physenv={GetGravity=function() return Vector(0,0,-600) end}
engine={TickInterval=function() return 1/66 end,TickCount=function() return 1 end} SmarterSuspension=nil
local I3={Vector(1,0,0),Vector(0,1,0),Vector(0,0,1)}
function rot(yaw,pitch) local y,p=math.rad(yaw or 0),math.rad(pitch or 0) local cy,sy,cp,sp=math.cos(y),math.sin(y),math.cos(p),math.sin(p)
 return {Vector(cp*cy,cp*sy,-sp),Vector(-sy,cy,0),Vector(sp*cy,sp*sy,cp)} end
-- box prop: mass, pos, full size, rotation, inertia vector optional
function prop(m,pos,sz,R,disc) R=R or I3 local e={pos=pos,Constraints={}}
 local function l2w(_,v) return pos+R[1]*v.x+R[2]*v.y+R[3]*v.z end
 local function w2l(_,v) local d=v-pos return Vector(d:Dot(R[1]),d:Dot(R[2]),d:Dot(R[3])) end
 local s=sz*0.0254 local I=Vector(m*(s.y^2+s.z^2)/12,m*(s.x^2+s.z^2)/12,m*(s.x^2+s.y^2)/12)
 if disc then I=Vector(m*s.x^2/16*1.05,m*s.x^2/8,m*s.x^2/16*1.05) end
 local ang={Forward=function() return R[1] end,Right=function() return -R[2] end,Up=function() return R[3] end}
 local po={GetMass=function() return m end,GetMassCenter=function() return Vector() end,LocalToWorld=l2w,GetInertia=function() return I end,GetAngles=function() return ang end,IsMotionEnabled=function() return true end,EnableMotion=function() end}
 e.GetPhysicsObject=function() return po end e.GetPhysicsObjectNum=function() return po end e.GetPhysicsObjectCount=function() return 1 end
 e.GetParent=function() end e.GetChildren=function() return {} end e.GetPos=function() return pos end e.GetAngles=function() return ang end e.LocalToWorld=l2w e.WorldToLocal=w2l
 e.OBBMins=function() return sz*-0.5 end e.OBBMaxs=function() return sz*0.5 end e.IsWorld=function() return false end e.IsPlayer=function() return false end e.EntIndex=function() return 1 end
 return e end
function weld(a,b) local c={Type="Weld",Ent1=a,Ent2=b} a.Constraints[#a.Constraints+1]=c b.Constraints[#b.Constraints+1]=c end
function wheels(list,m,r,R) local o={} for _,p in ipairs(list) do o[#o+1]=prop(p[4] or m,Vector(p[1],p[2],p[3] or -15),Vector(2*(p[5] or r),(p[5] or r)*.6,2*(p[5] or r)),R,true) end return o end
function rows(n,L,W,z) local o={} for s=-1,1,2 do for i=0,n-1 do o[#o+1]={-L/2+i*L/(n-1),s*W/2,z} end end return o end
dofile("lua/smarter_suspension/sv_core.lua") SS=SmarterSuspension
local function base(m,x,y,z,R) return prop(m,Vector(),Vector(x,y,z or 6),R) end
local function hull(b,m,pos,sz) weld(b,prop(m,pos,sz)) return b end
FLEET={
 {"car 4w",base(900,150,70),wheels(rows(2,110,80),40,18)},
 {"tank 6x2 heavy",hull(base(1000,220,90),12000,Vector(0,0,25),Vector(200,90,30)),wheels(rows(6,200,110),150,20)},
 {"light plate 6w",base(1060,142,95),wheels({{-71,-53},{4,-53},{79,-53},{-71,53},{4,53},{79,53}},100,21)},
 {"wide wheels",base(1000,144,84),wheels(rows(5,150,186),50,10)},
 {"weight 30% fwd",hull(base(500,220,90),3000,Vector(35,0,20),Vector(60,60,30)),wheels(rows(6,200,110),150,20)},
 {"weight 50% fwd",hull(base(300,220,90),4000,Vector(54,0,20),Vector(60,60,30)),wheels(rows(6,200,110),150,20)},
 {"weight fwd+side",hull(base(300,220,90),4000,Vector(50,18,20),Vector(50,40,30)),wheels(rows(5,200,110),150,20)},
 {"base off centre",prop(2000,Vector(),Vector(120,70,6)),wheels({{-30,-60},{40,-60},{110,-60},{-30,60},{40,60},{110,60}},150,20)},
 {"trike",base(500,110,60),wheels({{60,0},{-40,-35},{-40,35}},30,16)},
 {"raised sprockets",hull(base(1000,240,90),5000,Vector(0,0,20),Vector(180,80,30)),wheels({{-110,-55,2},{-70,-55},{-25,-55},{25,-55},{70,-55},{110,-55,2},{-110,55,2},{-70,55},{-25,55},{25,55},{70,55},{110,55,2}},120,20)},
 {"base pitched 25",base(2000,150,70,6,rot(0,25)),wheels(rows(3,140,90),120,18)},
 {"base yawed 30",base(2000,120,120,6,rot(30,0)),wheels(rows(3,140,90),120,18)},
 {"tiny rc",base(30,30,16,2),wheels(rows(2,24,18,-4),2,4)},
 {"monster 40t",hull(base(5000,400,160),35000,Vector(0,0,40),Vector(350,150,60)),wheels(rows(8,380,190,-30),800,35)},
 {"tall narrow",hull(base(500,120,40),3000,Vector(0,0,80),Vector(60,40,80)),wheels(rows(2,90,50),60,18)},
}
function balance(p) local W,mx,my=0,0,0 for _,s in ipairs(p.stations) do local d=s.wheel:GetPos()-p.base:LocalToWorld(p.comL) W=W+s.load mx=mx+s.load*d.x my=my+s.load*d.y end
 return W/(p.mass*600),mx/(p.mass*600),my/(p.mass*600) end

local Mo = dofile("lua/smarter_suspension/motion.lua")
local function worldOf(b, v) return b:LocalToWorld(v) - b:GetPos() end
for _, f in ipairs(FLEET) do
	local name, b, ws = f[1], f[2], f[3]
	local p, err = SS.Plan(b, ws, { advanced = 0, firmness = 50 })
	ok(p, name .. " plans: " .. tostring(err))
	local W, mx, my = balance(p)
	ok(math.abs(W - 1) < 1e-3 and math.abs(mx) < 0.01 and math.abs(my) < 0.01,
		("%s: the loads carry the weight exactly where it is (%.4f, off by %.3f, %.3f)"):format(name, W, mx, my))
	ok(worldOf(b, p.travelL).z > 0.9999, name .. ": wheels travel square to the ground")
	ok(math.abs(worldOf(b, p.right).y) > 0.9999, name .. ": the axle line runs along the axles")
	ok(math.abs(p.right:Dot(p.up)) < 1e-6 and (p.forward:Cross(p.up) - p.right):Length() < 1e-6, name .. ": square frame")
	ok(#p.warnings == (name == "tall narrow" and 1 or 0), name .. ": warns only when it will really flip, got " .. #p.warnings)
end
for _, f in ipairs(FLEET) do
	if f[1] == "raised sprockets" then
		local p, up = SS.Plan(f[2], f[3], { advanced = 0 }), 0
		for _, s in ipairs(p.stations) do if s.load == 0 then up = up + 1 ok(s.preload < 0 and s.constant > 0, "a raised wheel is held up by its spring") end end
		ok(up == 4 and #p.vehicle.stations == 8, "four raised sprockets carry nothing, eight wheels hold the hull")
	end
end
-- the gun model: ranks the hand-measured tank's settings as the native drives did (soft beats 50 beats 100), an undamped
-- suspension is worst, and flat ground with no turn would leave nothing to correct
do
	local function tank(k, c)
		local v = { mass = 500, h = 0, Iroll = 454500, Ipitch = 881000, wheelMass = 250, stations = {} }
		for s = -1, 1, 2 do for i = -2, 2 do v.stations[#v.stations + 1] = { x = i * 60, y = s * 78, z = -1.6, r = 30, k = k, c = c, m = 50, wm = 25 } end end
		return v
	end
	local f30, f50, f100, loose = Mo.gun(tank(4090, 364)), Mo.gun(tank(7918, 331)), Mo.gun(tank(14341, 195)), Mo.gun(tank(7918, 33))
	ok(f30 < f50 and f50 < f100, ("gun wander grows with firmness: %.2f %.2f %.2f"):format(f30, f50, f100))
	ok(loose > f50 * 1.3, ("no damping is clearly worse: %.2f against %.2f"):format(loose, f50))
end
-- spheres have no axle of their own: a turned baseplate is found from the two rows
do
	local ws = wheels(rows(3, 140, 90), 120, 18)
	for _, w in ipairs(ws) do local po = w:GetPhysicsObject() po.GetInertia = function() return Vector(5, 5, 5) end end
	local b = prop(2000, Vector(), Vector(120, 120, 6), rot(30, 0))
	local p = SS.Plan(b, ws, { advanced = 0 })
	ok(math.abs(worldOf(b, p.right).y) > 0.9999, "sphere wheels on a turned baseplate: axle line from the rows")
	local flipped = SS.Plan(b, ws, { advanced = 1, manual = "direction", flip_front = 1 })
	ok(flipped.forward:Dot(p.forward) < -0.9999, "Flip front direction still flips it")
end

-- the guns say which end is the front; Flip front direction turns whatever was found
do
	local b, ws = FLEET[3][2], FLEET[3][3]
	local plain = SS.Plan(b, ws, { advanced = 0 }).forward
	local dir = -worldOf(b, plain)
	local gun = { IsValid = function() return true end, IsWorld = function() return false end, GetClass = function() return "acf_gun" end, GetForward = function() return dir end, GetChildren = function() return {} end }
	local old = b.GetChildren
	b.GetChildren = function() return { gun } end
	ok(SS.GunFront(b, plain) == -1, "a gun pointing the other way is seen")
	b.GetChildren = old
	ok(SS.GunFront(b, plain) == 0, "no gun: nothing to say")
	dir = worldOf(b, SS.Plan(b, ws, { advanced = 0 }).right)
	b.GetChildren = function() return { gun } end
	ok(SS.GunFront(b, plain) == 0, "a gun pointing sideways does not count")
	b.GetChildren = old
end

-- one press: Build builds at once, the tool tunes the vehicle in the background and swaps the result in when it stands still
local queue, notes, cmds, now, tick = {}, {}, {}, 0, 0
timer = { Simple = function(d, fn) queue[#queue + 1] = { now + d, fn } end }
CurTime = function() return now end
engine.TickCount = function() return tick end
local function run(ticks, done) -- the server's ticks, until done() or for so many; returns how many it took
	for n = 1, ticks do
		if done and done() then return n end
		tick, now = tick + 1, now + 0.015
		local again, rounds = true, 0
		while again do -- a timer that is due again at once can fire again in the same tick (seen in the engine)
			again, rounds = false, rounds + 1
			if rounds > 50 then error("a timer holds the server in one tick") end
			local due = queue queue = {}
			for _, q in ipairs(due) do if q[1] <= now then again = true q[2]() else queue[#queue + 1] = q end end
		end
	end
	return done and done() and ticks or nil
end
CPPI, CAMI = false, false
CreateConVar = function(name) return { GetInt = function() return name:find("max_wheels") and 24 or 0 end } end
local shares, first = {}, nil -- how far a search says it is
net = { Start = function(n) first = n == "SmarterSuspension_Search" end, WriteString = function(s) notes[#notes + 1] = s end, WriteUInt = function() end,
	WriteFloat = function(v) if first then shares[#shares + 1] = v first = false end end, Send = function() end }
util = { AddNetworkString = function() end }
TOOL = {}
dofile("lua/weapons/gmod_tool/stools/smarter_suspension.lua")
IsValid = function(x) return x ~= nil and x ~= false and x ~= noop and not (type(x) == "table" and (rawget(x, "removed") or rawget(x, "gone"))) end
local function player() return { AddCleanup = function() end, ConCommand = function(_, c) cmds[#cmds + 1] = c end } end
local function tool(b, ws, ply, set)
	ply = ply or player()
	return setmetatable({ SSBase = b, SSList = ws, GetOwner = function() return ply end, GetClientNumber = function(_, k) return set and set[k] or tonumber(TOOL.ClientConVar[k]) end,
		GetClientInfo = function(_, k) return set and set[k] or TOOL.ClientConVar[k] end }, { __index = TOOL })
end
V.Angle = function() return {} end -- poses nobody reads here
V.Distance = function(a, b) return (a - b):Length() end V.IsZero = function(a) return a:Length() == 0 end
WorldToLocal = function(p, a) return p, a end LocalToWorld = WorldToLocal
local function ready(f) -- a vehicle of the fleet with nothing worked out yet, standing still
	local b, ws = f[2], f[3]
	SS.ForgetTailor(b) SS.KeepOrdinary(b, nil) b.Constraints = {}
	b.speed = 0
	for _, e in ipairs({ b, unpack(ws) }) do
		e.GetCreator = function() end e.SetCollisionGroup = function(s, g) s.group = g end e.GetCollisionGroup = function(s) return s.group or 0 end
		local po = e:GetPhysicsObject()
		e.SetPos, e.SetAngles, po.Wake = function() end, function() end, function() end
		po.IsMoveable = function() return true end po.SetMass = function() end
		po.GetVelocity = function() return Vector(b.speed, 0, 0) end po.GetAngleVelocity = function() return Vector() end
	end
	return b, ws
end
local built, realBuild = {}, SS.Build
SS.Build = function(ply, base, ...) built[#built + 1] = base return realBuild(ply, base, ...) end
local parts = {} -- every constraint made
local function con() local c = { Remove = function(s) s.removed = true end } parts[#parts + 1] = c return c end
constraint = setmetatable({}, { __index = function() return function() return con() end end })
ents = { Create = function() return noop end }
local undos = {}
undo = { Create = function() undos[#undos + 1] = { ents = {}, fns = {} } end, AddEntity = function(e) table.insert(undos[#undos].ents, e) end,
	AddFunction = function(fn) table.insert(undos[#undos].fns, fn) end, SetPlayer = function() end, Finish = function() end }
local function said(text) return table.concat(notes, "\n"):find(text, 1, true) ~= nil end
local function reset() notes, cmds, shares, built, undos, parts = {}, {}, {}, {}, {}, {} now = now + 1 end

ok(TOOL.SSOptimize == nil, "there is no Optimize any more")
ok(tool(nil):SSBuild() == false and said("Right click your vehicle first"), "no vehicle: says what to do")

SS.TailorTries = 60
math.randomseed(5)
do -- the whole journey, on a vehicle that is being driven when its suspension is ready
	reset()
	local b, ws = ready(FLEET[2])
	ok(tool(b, ws):SSBuild() == true, "one press builds")
	run(20, function() return said("Suspension built") end)
	ok(#built == 1 and said("Suspension built") and said("Drive it now"), "it stands at once, and the player is told the rest comes by itself: " .. table.concat(notes, " // "))
	b.speed = 200
	local ticks = run(40000, function() return said("Stop for a second") end)
	ok(ticks and ticks > 5, "the search is spread over ticks: " .. tostring(ticks))
	run(400)
	ok(#built == 1 and not said("Ride tuned"), "nothing is swapped under a moving vehicle")
	b.speed = 34 -- as slow as it gets on tyres that creep by themselves
	run(40)
	ok(#built == 1, "nor the moment it slows down")
	run(400, function() return said("Ride tuned") end)
	ok(#built == 2 and said("Ride tuned"), "it is swapped in once it stands still or only creeps: " .. table.concat(notes, " // "))
	ok(#cmds == 0, "no lever of the player's was moved: " .. table.concat(cmds, "; "))
	ok(#shares > 5 and shares[#shares] == -1, "the screen is told how far it is, and when it ends")
	for i = 2, #shares - 1 do ok(shares[i] >= shares[i - 1] and shares[i] <= 1, "progress goes forward") end
	local p = SS.Plan(b, ws, { advanced = 0, firmness = 50, axles = 1 })
	ok(p.tailored and #p.warnings == 0, "what Build makes now is that suspension")
	-- one press, one undo: it takes back what stands now
	ok(#undos == 1, "the swap adds no undo of its own")
	local alive = 0
	for _, c in ipairs(parts) do if IsValid(c) then alive = alive + 1 end end
	for _, fn in ipairs(undos[1].fns) do fn() end
	for _, e in ipairs(undos[1].ents) do if IsValid(e) then e:Remove() end end
	for _, c in ipairs(parts) do if IsValid(c) then alive = -1 end end
	ok(alive > 0, "undo takes the swapped suspension away")
	-- moving a lever and building again uses it at once, without another search
	reset()
	ok(tool(b, ws, nil, { firmness = 80 }):SSBuild() == true, "builds again with another Firmness")
	run(400)
	ok(#built == 1 and said("Tuned suspension built") and not said("Drive it now") and #shares == 0, "tuned from the start, nothing left to search: " .. table.concat(notes, " // "))
end
do -- building again while it is being tuned carries on with the same search, and what comes in has the newest levers
	reset() SS.TailorTries = 60
	local b, ws = ready(FLEET[3]) local ply = player()
	tool(b, ws, ply):SSBuild() run(100)
	tool(b, ws, ply, { firmness = 20 }):SSBuild()
	local before = #shares
	run(40000, function() return said("Ride tuned") or said("Ordinary springs suit") end)
	local ends = 0 for _, s in ipairs(shares) do if s == -1 then ends = ends + 1 end end
	ok(#built == 3 and ends == 1 and before >= 1, ("two presses, one search, one swap: %d builds, %d searches"):format(#built, ends))
end
do -- undone or removed before it is ready: nothing comes back
	reset()
	local b, ws = ready(FLEET[2])
	tool(b, ws):SSBuild() run(20)
	for _, c in ipairs(parts) do c:Remove() end
	run(40000, function() return shares[#shares] == -1 end) run(200)
	ok(#built == 1 and not said("Ride tuned"), "an undone suspension is not put back")
	reset()
	b, ws = ready(FLEET[2]) local t = tool(b, ws)
	t:SSBuild() run(100) t:SSRemove()
	ok(run(2000, function() return shares[#shares] == -1 end) and #built == 1, "Remove stops the search too")
end
do -- a player's vehicles wait for each other, two players share the time, and a search ends when its player leaves
	reset() SS.TailorTries = 100000
	local one, two = player(), player()
	local b, ws = ready(FLEET[2]) tool(b, ws, one):SSBuild() now = now + 1
	local b3, ws3 = ready(FLEET[4]) tool(b3, ws3, one):SSBuild()
	local b2, ws2 = ready(FLEET[3]) tool(b2, ws2, two):SSBuild()
	run(100)
	ok(#built == 3 and #queue == 2, "three vehicles of two players: two searches at a time, got " .. #queue)
	one.gone = true run(10)
	ok(#queue == 1, "a search ends when its player leaves")
	reset() SS.TailorTries = 60
	tool(b, ws, two):SSBuild() two.gone = true run(10)
	ok(#queue == 0, "and nothing is left running")
	local three = player() now = now + 1
	tool(b2, ws2, three):SSBuild()
	ok(run(40000, function() return said("Ride tuned") or said("Ordinary springs suit") end), "someone else can have the same vehicle tuned afterwards")
end
do -- where nothing is steadier the build stays, says so once, and is not searched again
	reset() SS.TailorTries = 60
	local b, ws = ready(FLEET[9])
	tool(b, ws):SSBuild()
	run(40000, function() return said("Ordinary springs suit") end)
	ok(#built == 1 and said("Ordinary springs suit"), "the build stays as it is: " .. table.concat(notes, " // "))
	run(5) reset() tool(b, ws):SSBuild() run(100)
	ok(#built == 1 and #shares == 0 and not said("Drive it now"), "building it again starts no search")
end
do -- no search where the player set the springs or holds the wheels
	local b, ws = ready(FLEET[3])
	for name, set in pairs({ ["car wheels"] = { axles = 0 }, ["a spring set by hand"] = { advanced = 1, manual = "frequency" }, ["the box off"] = { advanced = 1, use_optimized = 0 } }) do
		reset() tool(b, ws, nil, set):SSBuild() run(100)
		ok(#built == 1 and #shares == 0, name .. ": no search")
	end
	reset() tool(b, ws, nil, { use_optimized = 0 }):SSBuild() run(100)
	ok(#shares > 0, "the box is in the advanced menu, so it does nothing while that is closed")
	ok(tool(b, ws, nil, { travel_angle = 45 }):SSSettings().travel_angle == 0, "so is Travel angle: one left at 45 does not tilt a simple build")
	ok(tool(b, ws, nil, { advanced = 1, travel_angle = 45 }):SSSettings().travel_angle == 45, "with the advanced menu open it counts")
end

print(("any vehicle: %d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
