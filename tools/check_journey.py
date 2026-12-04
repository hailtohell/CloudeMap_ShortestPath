# A quick check of the journey drawing without the game or CloudeMap: the plugin files run against a
# stand-in CloudeMap.Map and Shortest Path API. It prints the drawn polylines (walks as dots), the
# WalkPath requests and the dot cap. Needs: pip install lupa. Run: python3 -I tools/check_journey.py
import sys, lupa.lua51 as l
import os
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
L=l.LuaRuntime(unpack_returned_tuples=True)
L.execute(r'''
-- frames that remember what is drawn
local function Region()
  local r = { shown = false }
  function r:SetThickness() end function r:SetColorTexture(...) self.col = {...} end
  function r:SetStartPoint(_, _, x, y) self.a = {x, y} end function r:SetEndPoint(_, _, x, y) self.b = {x, y} end
  function r:SetTexture(t) self.tex = t end function r:SetSize() end function r:ClearAllPoints() end
  function r:SetPoint(_, _, _, x, y) self.at = {x, y} end function r:SetVertexColor(...) self.col = {...} end
  function r:Show() self.shown = true end function r:Hide() self.shown = false end
  return r
end
LINES, DOTS = {}, {}
function CreateFrame()
  local f = {}
  function f:SetAllPoints() end function f:SetFrameLevel() end function f:EnableMouse() end function f:Hide() end function f:Show() end
  function f:RegisterEvent() end function f:UnregisterAllEvents() end function f:SetScript(n, fn) if n == "OnEvent" then self.onEvent = fn end end
  function f:CreateLine() local r = Region(); LINES[#LINES + 1] = r; return r end
  function f:CreateTexture() local r = Region(); DOTS[#DOTS + 1] = r; return r end
  FRAMES = FRAMES or {}; FRAMES[#FRAMES + 1] = f
  return f
end
function UnitFactionGroup() return "Alliance" end
function UnitClass() return "Warrior", "WARRIOR" end
function InCombatLockdown() return false end
GameTooltip = setmetatable({}, { __index = function() return function() end end })
SecondsToTime = function(s) return s .. "s" end
-- CloudeMap: world -> canvas is linear per continent; uiMap places are already "canvas/1000"
local view = {}
CloudeMap = { cats = {}, pins = {} }
function CloudeMap.RegisterCategory(id, c) CloudeMap.cats[id] = c end
function CloudeMap.SetPins(id, p) CloudeMap.pins[id] = p end
function CloudeMap.IsEnabled() return true end
CloudeMap.Map = { version = 1,
  View = function() return view, view, SCALE or 1, 5 end,
  ToCanvas = function(map, x, y) return x * 1000, y * 1000, map, x, y end,
  WorldToCanvas = function(c, wx, wy) if c ~= 0 and c ~= 1 then return nil end return (c == 1 and 0 or 3000) - wy / 10, -wx / 10 end,
  OnRedraw = function(fn) REDRAW = fn end, OnToggle = function() end, Status = function() end,
}
-- Shortest Path: a journey that walks, flies Stormwind -> Lakeshire, then walks
CALLS, PLANS = {}, {}
ShortestPathForever = { API = {
  Journey = function() return JOURNEY end,
  Guidance = function() return { index = 1, waypoints = { { map = 1, x = 0.1, y = 0.1 }, { map = 1, x = 0.2, y = 0.1 } } } end,
  Subscribe = function(fn) SUB = fn end,
  NavVersion = function() return "nav1" end,
  WalkPath = function(owner, from, to, cb) CALLS[#CALLS + 1] = { owner = owner, from = from, to = to, cb = cb } return function() end end,
  PlanRoute = function(owner, from, to, cb) PLANS[#PLANS + 1] = { owner = owner, from = from, to = to, cb = cb } return function() end end,
} }
ShortestPathForeverDB = { routeColor = "gold" }
ShortestPathForeverCharDB = { taxi = { [2] = true, [4] = true, [5] = true } }
''')
ns=L.eval('{}')
for f in ('Transit.lua','Lanes.lua','ShortestPath.lua'):
    L.execute('local f, ns = ...; assert(loadstring(f))(nil, ns)', open(f'{REPO}/{f}').read(), ns)
G=L.globals()
def W2C(c,wx,wy): return ((0 if c==1 else 3000)-wy/10, -wx/10)
# Stormwind (node 2) -> Lakeshire (node 4); leg places given as canvas/1000 "uiMap" fractions
sw=W2C(0,-8832.77,478.623); lk=W2C(0,-10628.5,1040.1)
L.execute(f'''
JOURNEY = {{ goal = {{ map = 1, x = 0.9, y = 0.9, title = "Goal" }}, secondsLeft = 300, legs = {{
  {{ mode = "walk", text = "Walk", seconds = 10, from = {{ map = 1, x = 0.1, y = 0.1 }}, to = {{ map = 1, x = {sw[0]/1000}, y = {sw[1]/1000} }} }},
  {{ mode = "flight", text = "Fly", seconds = 80, from = {{ map = 1, x = {sw[0]/1000}, y = {sw[1]/1000} }}, to = {{ map = 1, x = {lk[0]/1000}, y = {lk[1]/1000} }} }},
  {{ mode = "walk", text = "Walk on", seconds = 60, from = {{ map = 1, x = {lk[0]/1000}, y = {lk[1]/1000} }}, to = {{ map = 1, x = 0.9, y = 0.9 }} }},
}} }}''')
for f in list(G.FRAMES.values()):
    if f.onEvent: f.onEvent(f, 'PLAYER_LOGIN')
st=ns.state
def report(tag):
    polys=list(st.polys.values())
    lines=sum(1 for r in G.LINES.values() if r.shown)
    dots=sum(1 for r in G.DOTS.values() if r.shown)
    print(f'{tag}: polys', [(p.dots and 'dots' or 'line', (len(p)-4)//2) for p in polys], '| lines', lines,
          '| dot textures', dots, '| plan asks', len(G.PLANS), '| walk asks', len(G.CALLS))
later = lambda x, y: '{map=1,x=%f,y=%f}' % (x, y)
report('1 first read (plan asked, walks wait for it)')
print('  plan asked by', G.PLANS[1].owner, 'from', G.PLANS[1]['from'], 'to', (G.PLANS[1].to.x, G.PLANS[1].to.y))
# the plan answers with the later walk's line (5 points, planner's own)
G.PLANS[1].cb(L.eval('{ legs = { { mode = "flight" }, { mode = "walk", from = %s, to = %s, waypoints = { %s, {map=1,x=0.4,y=0.98}, {map=1,x=0.6,y=0.97}, {map=1,x=0.8,y=0.93}, %s } } } }'
    % (later(lk[0]/1000, lk[1]/1000), later(0.9, 0.9), later(lk[0]/1000, lk[1]/1000), later(0.9, 0.9))))
report('2 plan answered (later walk takes its 5-point line, no WalkPath)')
# a replan to a new goal: the plan has no matching walk, so WalkPath is asked
L.execute('JOURNEY.goal = { map = 1, x = 0.95, y = 0.95, title = "Goal 2" }; JOURNEY.legs[3].to = { map = 1, x = 0.95, y = 0.95 }')
G.SUB(L.eval('{}')); report('3 new journey (plan asked again)')
G.PLANS[2].cb(L.eval('{ legs = {} }')); report('4 plan without that walk (WalkPath asked)')
c=G.CALLS[1]; print('  WalkPath asked by', c.owner)
c.cb(L.eval('{ waypoints = { %s, {map=1,x=0.5,y=0.99}, {map=1,x=0.95,y=0.95} } }' % later(lk[0]/1000, lk[1]/1000)))
report('5 WalkPath answered (3-point line)')
G.SCALE=200; G.REDRAW(200); report('6 zoomed x200 (dot cap)')
G.SCALE=1
# flights: the quickest chain is the direct path (78 s); a leg of 212 s is the chain through node 12 (209 s + 3)
G.ShortestPathForeverCharDB.taxi=None
L.execute('JOURNEY.legs[2].seconds = 212')
G.SUB(L.eval('{}')); report('7 flight leg of 212 s (chain via node 12)')
L.execute('JOURNEY.legs[2].seconds = 81')
G.SUB(L.eval('{}')); report('8 flight leg of 81 s (direct path)')
G.ShortestPathForeverCharDB.taxi=L.eval('{ [2] = true, [5] = true }')
G.SUB(L.eval('{}')); report('9 Lakeshire unknown (straight)')
# the read-only interface for other plugins (CloudeMap_FlowUp)
I = G.CloudeMap_ShortestPath
same = L.eval('function(a, b) return rawequal(a, b) end')
print('interface: version', I.version, '| TRANSIT shared', same(I.TRANSIT, ns.TRANSIT), '| LANES shared', same(I.LANES, ns.LANES))
G.ShortestPathForeverCharDB.taxi = L.eval('{ [2] = true, [4] = true, [5] = true }')
L.execute('HEARD = 0; CloudeMap_ShortestPath.OnDrawn(function() HEARD = HEARD + 1 end)')
before = len(st.polys)
fl = I.FlightPath(L.eval('JOURNEY.legs[2]'))
print('  FlightPath: points', len(fl) // 2, '| drawn polys unchanged', len(st.polys) == before)
d5, d6 = ns.TRANSIT.docks[5], ns.TRANSIT.docks[6]
a, b = W2C(d5[1], d5[2], d5[3]), W2C(d6[1], d6[2], d6[3])
boat = L.eval('function(ax, ay, bx, by) return { mode = "boat", from = { map = 1, x = ax, y = ay }, to = { map = 1, x = bx, y = by } } end')(a[0]/1000, a[1]/1000, b[0]/1000, b[1]/1000)
sp = I.ShipPath(boat)
print('  ShipPath Menethil-Theramore (continents differ, dock positions are stand-ins):', sp and [len(p) // 2 for p in sp.values()], '| drawn polys unchanged', len(st.polys) == before)
print('  ShipPath of a walk:', I.ShipPath(L.eval('JOURNEY.legs[1]')))
G.SUB(L.eval('{}'))
dr = I.Drawn()
print('  Drawn:', [(p.mode, p.dots, len(p.points) // 2) for p in dr.values()], '| OnDrawn heard', G.HEARD)
dr[1].points[1] = -1
print('  Drawn gives copies:', I.Drawn()[1].points[1] != -1)
# a second route for another plugin (ShowRoute / HideRoute)
G.SCALE = 1; G.REDRAW(1)
def shown():
    return sum(1 for r in G.LINES.values() if r.shown), sum(1 for r in G.DOTS.values() if r.shown)
base = shown()
# the journey's own flight leg as the route's second leg: drawn beside it (shifted by the line width)
route = L.eval('{ legs = { JOURNEY.legs[2], { mode = "walk", from = JOURNEY.legs[3].from, to = { map = 1, x = 0.3, y = 0.95 }, waypoints = { JOURNEY.legs[3].from, { map = 1, x = 0.3, y = 0.95 } } } } }')
print('ShowRoute:', I.ShowRoute('FlowUp', route, L.eval('{ colour = { 0.1, 0.45, 1 } }')), '| lines, dots before', base, 'after', shown())
rp = list(st.routes['FlowUp'].values())
print('  route polys:', [(p.mode, bool(p.dots), (len(p) - 4) // 2, round(p[4], 2), tuple(round(p[k], 2) for k in (1, 2, 3))) for p in rp])
# the flight's first segment: the journey's line vs the route's (route shifted beside it)
jl = [r for r in G.LINES.values() if r.shown]
j0 = next(r for r in jl if r.col and abs(r.col[2] - 1) < 0.01 and r.col[1] < 0.3)   # (Shortest Path's flight green)
r0 = next(r for r in jl if r.col and r.col[3] > 0.5 and r.col[2] < 0.9 and r.col[1] < 0.2)
dx, dy = r0.a[1] - j0.a[1], r0.a[2] - j0.a[2]
print('  flight start, journey vs route: offset %.1f px (TOUCH 5)' % ((dx * dx + dy * dy) ** 0.5))
I.HideRoute('FlowUp'); print('HideRoute: lines, dots', shown(), '| back to before', shown() == base)
print('ShowRoute without legs:', I.ShowRoute('FlowUp', L.eval('{}')))
