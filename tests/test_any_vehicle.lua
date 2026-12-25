-- Any vehicle: fifteen odd builds (weight off centre, tilted and turned baseplates, raised sprockets, a trike, 30 kg to
-- 40 t) through SS.Plan and SS.Optimize, then the Optimize button itself. Entities have real rotations here.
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
	-- optimize: settings the plan really uses, no worse than the defaults by the same score
	local r = SS.Optimize(b, ws, { advanced = 1, manual = "frequency direction", frequency = 0.5, travel_angle = 45, firmness = 0 })
	ok(r and r.set.travel_angle == SS.OPTIMAL_ANGLE and r.set.manual == "direction", name .. ": optimize clears hand tuning, keeps the set direction")
	ok((Mo.score(r.plan.vehicle)) <= Mo.score(p.vehicle) * 1.06, name .. ": the gun is no less steady than on the defaults")
	local again = SS.Plan(b, ws, { advanced = 0, firmness = r.set.firmness, wheel_ratio = r.set.wheel_ratio, travel_angle = r.set.travel_angle })
	ok(math.abs(again.stations[1].constant - r.plan.stations[1].constant) < 1e-6, name .. ": Build with those settings makes the same springs")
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

-- the button: finds the wheels an earlier build hung on the baseplate, spreads its tries over ticks, fills the menu
local queue, notes, cmds, now = {}, {}, {}, 0
timer = { Simple = function(_, fn) queue[#queue + 1] = fn end }
CurTime = function() return now end
CPPI, CAMI = false, false
CreateConVar = function(name) return { GetInt = function() return name:find("max_wheels") and 24 or 0 end } end
local shares, first = {}, nil -- how far a search says it is
net = { Start = function(n) first = n == "SmarterSuspension_Search" end, WriteString = function(s) notes[#notes + 1] = s end, WriteUInt = function() end,
	WriteFloat = function(v) if first then shares[#shares + 1] = v first = false end end, Send = function() end }
util = { AddNetworkString = function() end }
TOOL = {}
dofile("lua/weapons/gmod_tool/stools/smarter_suspension.lua")
local function player() return { ConCommand = function(_, c) cmds[#cmds + 1] = c end } end
local function tool(b)
	local ply = player()
	return setmetatable({ SSBase = b, GetOwner = function() return ply end, GetClientNumber = function(_, k) return tonumber(TOOL.ClientConVar[k]) end,
		GetClientInfo = function(_, k) return TOOL.ClientConVar[k] end }, { __index = TOOL })
end
ok(tool(nil):SSOptimize() == false and notes[#notes]:find("baseplate first", 1, true), "no baseplate: says what to do")
local b, ws = FLEET[2][2], FLEET[2][3]
for _, w in ipairs(ws) do
	w.GetCreator = function() end
	b.Constraints[#b.Constraints + 1] = { Type = "AdvBallsocket", Ent1 = w, Ent2 = b, onlyrotation = 1, xmin = -180, xmax = 180,
		ymin = -0.001, ymax = 0.001, zmin = -0.001, zmax = 0.001 }
end
b.GetCreator = function() end
local t = tool(b)
SS.TailorTries = 60
math.randomseed(5)
ok(t:SSOptimize() == true and #t.SSList == #ws and not t.SSGen, "built vehicle: its wheels are picked up from the baseplate alone")
local ticks = 0
while #queue > 0 do ticks, now = ticks + 1, now + 0.015 table.remove(queue, 1)() end
ok(ticks > 5, "the tries are spread over ticks: " .. ticks)
local all = table.concat(cmds, "\n")
ok(all:find('smarter_suspension_wheel_ratio "0"', 1, true) == nil and all:find('smarter_suspension_manual ""', 1, true) and all:find('smarter_suspension_use_optimized "1"', 1, true)
	and not all:find("firmness", 1, true), "it is switched on, hand-set springs are closed and the player's Firmness stays: " .. all:gsub("\n", "; "))
local said = table.concat(notes, "\n")
ok(said:find("Test driving suspensions", 1, true) and said:find("Optimized: rough ground shakes it %d+%% less than ordinary springs"), "and the player is told: " .. said)
ok(#shares > 5 and shares[#shares] == -1, "the screen is told how far it is, and when it ends")
for i = 2, #shares - 1 do ok(shares[i] >= shares[i - 1] and shares[i] <= 1, "progress goes forward") end
local p = SS.Plan(b, ws, { advanced = 0, firmness = 50, axles = 1 })
ok(p.tailored and #p.warnings == 0, "what Build makes now is that suspension")

-- a second press takes the best so far, also from another tool gun of the same player; two players' searches share the time
SS.ForgetTailor(b) SS.TailorTries, cmds, notes, shares = 100000, {}, {}, {}
local b2, ws2 = FLEET[3][2], FLEET[3][3]
for _, w in ipairs(ws2) do w.GetCreator = function() end end b2.GetCreator = function() end
local one, two = tool(b), tool(b2)
one.SSList, two.SSList = ws, ws2
ok(one:SSOptimize() and two:SSOptimize() and #queue == 2, "two players search at once")
for _ = 1, 60 do now = now + 0.015 table.remove(queue, 1)() end
ok(#queue == 2, "both are still at it")
now = now + 1
local again = tool(b2) again.GetOwner = one.GetOwner again.SSList = ws2
ok(again:SSOptimize() == true and #queue == 2, "a second press starts no second search")
local left = 0
while #queue > 0 and left < 20000 do left, now = left + 1, now + 0.015 table.remove(queue, 1)() if #queue == 1 then break end end
said = table.concat(notes, "\n")
ok(#queue == 1 and said:find("Taking the best suspension found so far", 1, true) and (said:find("Optimized", 1, true) or said:find("Ordinary springs suit", 1, true)), "it ends with the best so far: " .. said)
two.GetOwner().gone = true
IsValid = function(x) return x ~= nil and x ~= false and x ~= noop and not (type(x) == "table" and (rawget(x, "removed") or rawget(x, "gone"))) end
while #queue > 0 and left < 20000 do left = left + 1 table.remove(queue, 1)() end
ok(#queue == 0, "a search ends when its player leaves")

print(("any vehicle: %d checks, %d failures"):format(checks, fails))
if fails > 0 then os.exit(1) end
