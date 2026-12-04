-- CloudeMap_ShortestPath: Shortest Path Forever on CloudeMap's map.
--
-- The journey is read through Shortest Path's public API (ShortestPathForever.API: Journey,
-- Guidance, Subscribe, WalkPath) and drawn through CloudeMap's (CloudeMap.Map and the pin
-- registry); neither addon's frames or functions are touched. The transports come from a copy of
-- Shortest Path's data (Transit.lua), since its own tables are private.
--
--   the walk under way follows the arrow's own path, later walks their bends (WalkPath), both as
--   breadcrumb dots; flights follow their flight paths, boats and zeppelins the ships' paths, in
--   Shortest Path's colours; the destination gets its pin (tooltip: the steps and their times)
--   a journey to a spot: CloudeMap's map pin (Ctrl+right-click), which Shortest Path routes to itself
--   docks (boats, zeppelins, lifts, the tram) and portals as pins; hovering a dock shows its route
--
-- Read when the journey changes (Shortest Path's Subscribe), drawn again when the map zooms or
-- changes zone: no timer of its own.
local _, ns = ...

local CAT = "spf"
local s = { polys = {}, hover = {}, lines = {}, shown = 0 }
ns.state = s

-- Shortest Path's own colours (UI/Route.lua): the walk in the colour picked in its settings
local WALK = { gold = { 1, 0.82, 0 }, white = { 1, 1, 1 }, cyan = { 0.2, 0.9, 1 }, green = { 0.3, 1, 0.35 }, magenta = { 1, 0.35, 1 } }
local MODE = {
    flight = { 0.2, 1, 0.35 }, boat = { 0, 0.75, 1 }, zeppelin = { 1, 0.35, 0.1 }, lift = { 1, 0.5, 0.25 },
    tram = { 1, 0.5, 0.25 }, portal = { 0.85, 0.35, 1 }, passage = { 0.85, 0.35, 1 }, teleport = { 0.85, 0.35, 1 },
}
-- the pins never smaller than this on screen, however far out the map is zoomed: half the
-- player's arrow (32)
local MIN_PIN = 16
local LATER = 0.45              -- legs after the one under way recede, as on Shortest Path's map
local STEP = 4                  -- screen pixels between the points of a drawn line
local MAX_LINES = 1500
-- walks are round breadcrumbs, as on Shortest Path's own map: a coloured dot over a slightly larger
-- dark one, evenly spaced along the walk's bends
local DOT = "Interface\\AddOns\\ShortestPathForever\\media\\Dot"
local DOT_SIZE, DOT_RIM, DOT_GAP = 6, 9, 11     -- screen pixels: dot, its dark rim, centre to centre
local MAX_DOTS = 1200            -- a longer walk spaces its dots further apart
-- another plugin's route (ShowRoute): its walks in its own colour, its other legs in Shortest Path's
-- colour for their kind tinted towards it; set beside the journey wherever both are the same leg
local ROUTE = { 0.1, 0.45, 1 }                  -- (FlowUp's way: told from the journey's gold)
local ROUTE_TINT, ROUTE_TINT_BY = { 0.1, 0.35, 1 }, 0.35
local TOUCH = 5                  -- screen pixels between two lines beside each other: their outlines touch
local SHARED = 3                 -- screen pixels: this close to the walk under way, running its way, is shared
local SAME = 1.5                 -- canvas units: a route leg ending this near a journey leg's ends is that leg
local CELL = 16                  -- screen pixels: the walk under way's grid, for finding the route along it

local function Map() local cm = rawget(_G, "CloudeMap"); return cm and cm.Map end
local function CM() return rawget(_G, "CloudeMap") end
local function API()
    local t = rawget(_G, "ShortestPathForever")
    local api = type(t) == "table" and rawget(t, "API")
    if type(api) == "table" and type(api.Journey) == "function" then return api end
end
local function SPDB()
    local db = rawget(_G, "ShortestPathForeverDB")
    return type(db) == "table" and db or {}
end
local function WalkColour() return WALK[SPDB().routeColor or "gold"] or WALK.gold end

local function Canvas(place)
    if type(place) ~= "table" then return end
    local M = Map()
    if M then return M.ToCanvas(place.map, place.x, place.y) end
end

---------------------------------------------------------------------------
-- Lines: polylines in canvas units, laid on CloudeMap's pin layer at its zoom
---------------------------------------------------------------------------
local Dots                      -- (a walk's breadcrumbs, below)
local function Poly(colour, alpha)
    local p = { colour[1], colour[2], colour[3], alpha }
    if not s.detached then s.polys[#s.polys + 1] = p end    -- (detached: built for another plugin)
    return p
end
local function Add(p, place)
    local x, y = Canvas(place)
    if x then p[#p + 1] = x; p[#p + 1] = y end
end

local function Line(i)
    local l = s.lines[i]
    if not l then
        l = { o = s.frame:CreateLine(nil, "ARTWORK", nil, 1), c = s.frame:CreateLine(nil, "ARTWORK", nil, 2) }
        l.o:SetThickness(5)
        l.c:SetThickness(2.5)
        s.lines[i] = l
    end
    return l
end

local function Dot(i)
    s.dots = s.dots or {}
    local d = s.dots[i]
    if not d then
        d = { o = s.frame:CreateTexture(nil, "ARTWORK", nil, 1), c = s.frame:CreateTexture(nil, "ARTWORK", nil, 2) }
        d.o:SetTexture(DOT); d.o:SetSize(DOT_RIM, DOT_RIM)
        d.c:SetTexture(DOT); d.c:SetSize(DOT_SIZE, DOT_SIZE)
        s.dots[i] = d
    end
    return d
end

-- a walk's breadcrumbs, from its start, one every DOT_GAP pixels along its bends (wider apart on a
-- walk too long for MAX_DOTS at this zoom); returns how many dots are in use
function Dots(p, layer, sc, used)
    local n, total = #p, 0
    for i = 7, n, 2 do total = total + math.sqrt((p[i] - p[i - 2]) ^ 2 + (p[i + 1] - p[i - 1]) ^ 2) end
    total = total * sc
    local gap = math.max(DOT_GAP, total / math.max(1, MAX_DOTS - used))
    local carry = 0                     -- screen distance into the current segment of the next dot
    for i = 7, n, 2 do
        local ax, ay, bx, by = p[i - 2] * sc, p[i - 1] * sc, p[i] * sc, p[i + 1] * sc
        local len = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
        local at = carry
        while at <= len and used < MAX_DOTS do
            local t = len > 0 and at / len or 0
            used = used + 1
            local d = Dot(used)
            local x, y = ax + (bx - ax) * t, ay + (by - ay) * t
            d.o:ClearAllPoints(); d.o:SetPoint("CENTER", layer, "TOPLEFT", x, -y)
            d.c:ClearAllPoints(); d.c:SetPoint("CENTER", layer, "TOPLEFT", x, -y)
            d.o:SetVertexColor(0, 0, 0, 0.7 * p[4])
            d.c:SetVertexColor(p[1], p[2], p[3], p[4])
            d.o:Show(); d.c:Show()
            at = at + gap
        end
        carry = at - len
    end
    return used
end

-- The journey's walk under way in screen pixels (y up), by CELL-pixel cells: built once per
-- journey and scale, for finding where a route's walk runs along it.
local function Cells(sc)
    local g = s.guide
    if not g then return nil end
    local c0 = s.cells
    if c0 and c0.guide == g and c0.sc == sc then return c0.cells end
    local cells = {}
    for i = 5, #g - 3, 2 do
        local ax, ay, bx, by = g[i] * sc, -g[i + 1] * sc, g[i + 2] * sc, -g[i + 3] * sc
        local len = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
        local seg = { ax, ay, bx, by, len }
        local steps = math.min(4000, math.floor(len / CELL) + 1)
        local seen = {}
        for k = 0, steps do
            local t = steps > 0 and k / steps or 0
            local key = math.floor((ax + (bx - ax) * t) / CELL) .. ":" .. math.floor((ay + (by - ay) * t) / CELL)
            if not seen[key] then
                seen[key] = true
                cells[key] = cells[key] or {}
                table.insert(cells[key], seg)
            end
        end
    end
    s.cells = { guide = g, sc = sc, cells = cells }
    return cells
end

-- whether a screen point running (dx, dy) lies on the walk under way, running its way too
local function OnGuide(cells, x, y, dx, dy)
    local cx, cy = math.floor(x / CELL), math.floor(y / CELL)
    for i = -1, 1 do
        for j = -1, 1 do
            for _, seg in ipairs(cells[(cx + i) .. ":" .. (cy + j)] or {}) do
                local ax, ay, bx, by, len = seg[1], seg[2], seg[3], seg[4], seg[5]
                if len > 0 then
                    local ux, uy = (bx - ax) / len, (by - ay) / len
                    local t = math.max(0, math.min(len, (x - ax) * ux + (y - ay) * uy))
                    local px, py = ax + ux * t - x, ay + uy * t - y
                    if px * px + py * py <= SHARED * SHARED and math.abs(dx * ux + dy * uy) > 0.7 then return true end
                end
            end
        end
    end
    return false
end

-- whether a route's leg is a leg of the journey too: the same kind, to the same place, from the
-- same place (the first legs: both start where the player was)
local function SameLeg(p)
    if not p.fx then return false end
    local function Near(ax, ay, bx, by) return (ax - bx) ^ 2 + (ay - by) ^ 2 <= SAME * SAME end
    for _, leg in ipairs(s.jlegs or {}) do
        if leg.mode == p.mode and Near(p.tx, p.ty, leg.tx, leg.ty)
            and (Near(p.fx, p.fy, leg.fx, leg.fy) or (leg.first and p.first)) then
            return true
        end
    end
    return false
end

-- one line of another plugin's route onto the screen: thinned to a point every STEP pixels, set
-- beside the journey by both lines' width (two dots' rims, two lines' outlines) where it is the
-- same, then as dots or lines; returns the lines and dots now in use
local function PlaceRoute(p, layer, sc, cells, used, dots)
    local n = #p
    if n < 8 then return used, dots end
    local xs, ys = { p[5] * sc }, { -p[6] * sc }
    for i = 7, n - 1, 2 do
        local bx, by = p[i] * sc, -p[i + 1] * sc
        if i + 1 == n or (bx - xs[#xs]) ^ 2 + (by - ys[#ys]) ^ 2 >= STEP * STEP then
            xs[#xs + 1], ys[#ys + 1] = bx, by
        end
    end
    if #xs > 1 and (s.jlegs or s.guide) then
        local whole = SameLeg(p)
        local touch = p.dots and DOT_RIM or TOUCH
        local ox, oy = {}, {}
        for k = 1, #xs do
            local k0, k1 = math.max(1, k - 1), math.min(#xs, k + 1)
            local dx, dy = xs[k1] - xs[k0], ys[k1] - ys[k0]
            local d = math.sqrt(dx * dx + dy * dy)
            if d > 0 and (whole or (cells and p.dots and OnGuide(cells, xs[k], ys[k], dx / d, dy / d))) then
                ox[k], oy[k] = -dy / d * touch, dx / d * touch
            end
        end
        for k = 1, #xs do
            if ox[k] then xs[k], ys[k] = xs[k] + ox[k], ys[k] + oy[k] end
        end
    end
    if p.dots then
        local total = 0
        for k = 2, #xs do total = total + math.sqrt((xs[k] - xs[k - 1]) ^ 2 + (ys[k] - ys[k - 1]) ^ 2) end
        local gap = math.max(DOT_GAP, total / math.max(1, MAX_DOTS - dots))
        local carry = 0
        for k = 2, #xs do
            local ax, ay, bx, by = xs[k - 1], ys[k - 1], xs[k], ys[k]
            local len = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
            local at = carry
            while at <= len and dots < MAX_DOTS do
                local t = len > 0 and at / len or 0
                dots = dots + 1
                local d = Dot(dots)
                local x, y = ax + (bx - ax) * t, ay + (by - ay) * t
                d.o:ClearAllPoints(); d.o:SetPoint("CENTER", layer, "TOPLEFT", x, y)
                d.c:ClearAllPoints(); d.c:SetPoint("CENTER", layer, "TOPLEFT", x, y)
                d.o:SetVertexColor(0, 0, 0, 0.7 * p[4])
                d.c:SetVertexColor(p[1], p[2], p[3], p[4])
                d.o:Show(); d.c:Show()
                at = at + gap
            end
            carry = at - len
        end
    else
        for k = 2, #xs do
            if used >= MAX_LINES then break end
            used = used + 1
            local l = Line(used)
            local ax, ay, bx, by = xs[k - 1], ys[k - 1], xs[k], ys[k]
            l.o:SetStartPoint("TOPLEFT", layer, ax, ay); l.o:SetEndPoint("TOPLEFT", layer, bx, by)
            l.c:SetStartPoint("TOPLEFT", layer, ax, ay); l.c:SetEndPoint("TOPLEFT", layer, bx, by)
            l.o:SetColorTexture(0, 0, 0, 0.7 * p[4])
            l.c:SetColorTexture(p[1], p[2], p[3], p[4])
            l.o:Show(); l.c:Show()
        end
    end
    return used, dots
end

local function Draw()
    local M = Map()
    if not M then return end
    local view, layer, sc, level = M.View()
    if not view then return end
    if not s.frame then
        s.frame = CreateFrame("Frame", nil, view)
        s.frame:SetAllPoints(view)
        s.frame:SetFrameLevel(level)            -- under the pins
        s.frame:EnableMouse(false)
    end
    local used, dots = 0, 0
    for li = 1, 2 do
        for _, p in ipairs(li == 1 and s.polys or s.hover) do
          if p.dots then
            dots = Dots(p, layer, sc, dots)
          else
            local ax, ay = p[5], p[6]
            local n = #p
            for i = 7, n, 2 do
                local bx, by = p[i], p[i + 1]
                local dx, dy = (bx - ax) * sc, (by - ay) * sc
                if i + 1 == n or dx * dx + dy * dy >= STEP * STEP then
                    if used >= MAX_LINES then break end
                    used = used + 1
                    local l = Line(used)
                    l.o:SetStartPoint("TOPLEFT", layer, ax * sc, -ay * sc); l.o:SetEndPoint("TOPLEFT", layer, bx * sc, -by * sc)
                    l.c:SetStartPoint("TOPLEFT", layer, ax * sc, -ay * sc); l.c:SetEndPoint("TOPLEFT", layer, bx * sc, -by * sc)
                    l.o:SetColorTexture(0, 0, 0, 0.7 * p[4])
                    l.c:SetColorTexture(p[1], p[2], p[3], p[4])
                    l.o:Show(); l.c:Show()
                    ax, ay = bx, by
                end
            end
          end
        end
    end
    if s.routes and next(s.routes) then
        local cells = Cells(sc)
        local owners = {}
        for owner in pairs(s.routes) do owners[#owners + 1] = owner end
        table.sort(owners)
        for _, owner in ipairs(owners) do
            for _, p in ipairs(s.routes[owner]) do used, dots = PlaceRoute(p, layer, sc, cells, used, dots) end
        end
    end
    for i = used + 1, s.shown do s.lines[i].o:Hide(); s.lines[i].c:Hide() end
    for i = dots + 1, s.dotsShown or 0 do s.dots[i].o:Hide(); s.dots[i].c:Hide() end
    s.shown, s.dotsShown, s.scale = used, dots, sc
end

---------------------------------------------------------------------------
-- Ship paths on the seamless map. Shortest Path's paths are the transports' own recorded
-- positions, one continent at a time: a crossing that has a loading screen jumps from one
-- continent's sea to the other's. Here both continents lie on one map, so the jump is bridged by
-- a smooth curve over the sea that leaves the way the ship was heading and arrives the way it
-- goes on. The tram runs inside its own instance, which has no place on the map: a straight
-- line between its two stations.
---------------------------------------------------------------------------
local BRIDGE_STEPS = 24

-- a route's sea lanes (Lanes.lua, by route ID): drawn round the land at its jumps
local laneOf
local function Lanes(r)
    if not laneOf then
        laneOf = {}
        for id, route in pairs(ns.TRANSIT.routes) do laneOf[route] = ns.LANES and ns.LANES[id] or false end
    end
    return laneOf[r] or nil
end

-- the route's points on the canvas (nil where the game cannot place one), worked out once. A lane
-- { from, to, continent, x, y, ... } is drawn after path point from and takes the place of the
-- points between from and to (going round), the stretch where the ship heads away from it.
local function RoutePoints(r)
    if r.cv then return r.cv end
    local M, pts, cv, lanes = Map(), r[5], {}, Lanes(r)
    local n, skip, after = #pts / 4, {}, {}
    for _, lane in ipairs(lanes or {}) do
        after[lane[1]] = lane
        local k = lane[1] % n + 1
        while k ~= lane[2] do skip[k], k = true, k % n + 1 end
    end
    for k = 1, n do
        if not skip[k] then
            local i = k * 4 - 3
            local x, y = M.WorldToCanvas(pts[i], pts[i + 1], pts[i + 2])
            cv[#cv + 1] = { x = x, y = y, c = pts[i], t = pts[i + 3] }
            local lane = after[k]
            for q = 3, lane and #lane or 0, 3 do
                local lx, ly = M.WorldToCanvas(lane[q], lane[q + 1], lane[q + 2])
                cv[#cv + 1] = { x = lx, y = ly, c = lane[q], lane = true }
            end
        end
    end
    r.cv = cv
    return cv
end

-- a cubic curve from a to b, leaving a along (a - before) and reaching b along (after - b); across
-- the strait between two lanes the pull is the strait's width only, so the curve stays over the sea
local function Bridge(poly, before, a, b, after)
    local dx, dy = b.x - a.x, b.y - a.y
    local len = math.sqrt(dx * dx + dy * dy)
    if len == 0 then return end
    local function Dir(p, q)
        if not (p and q and p.x and q.x) then return dx / len, dy / len end
        local ux, uy = q.x - p.x, q.y - p.y
        local l = math.sqrt(ux * ux + uy * uy)
        if l == 0 then return dx / len, dy / len end
        return ux / l, uy / l
    end
    local ax, ay = Dir(before, a)
    local bx, by = Dir(b, after)
    local k = (a.lane and b.lane) and math.abs(dx) * 0.35 or len * 0.35
    local p1x, p1y = a.x + ax * k, a.y + ay * k
    local p2x, p2y = b.x - bx * k, b.y - by * k
    for i = 1, BRIDGE_STEPS do
        local t = i / BRIDGE_STEPS
        local u = 1 - t
        poly[#poly + 1] = u * u * u * a.x + 3 * u * u * t * p1x + 3 * u * t * t * p2x + t * t * t * b.x
        poly[#poly + 1] = u * u * u * a.y + 3 * u * u * t * p1y + 3 * u * t * t * p2y + t * t * t * b.y
    end
end

-- the route from path point i to j (going round; i == j: the whole loop) as polylines
local function Trace(r, i, j, alpha)
    local cv = RoutePoints(r)
    local n = #cv
    if n < 2 then return {} end
    local colour = MODE[r[1]] or WALK.gold
    local out, cur, prev, prevAt = {}, nil, nil, nil
    local at, steps = i, 0
    while true do
        local p = cv[at]
        if p.x then
            if not cur then
                cur = { colour[1], colour[2], colour[3], alpha }
                out[#out + 1] = cur
                cur[5], cur[6] = p.x, p.y
            elseif prev.c ~= p.c then
                Bridge(cur, cv[(prevAt - 2) % n + 1], prev, p, cv[at % n + 1])
            else
                cur[#cur + 1] = p.x
                cur[#cur + 1] = p.y
            end
            prev, prevAt = p, at
        else
            cur, prev = nil, nil                -- a point the game cannot place: a gap
        end
        if steps > 0 and at == j then break end
        if steps > n then break end
        at, steps = at % n + 1, steps + 1
    end
    return out
end

-- the path point where the route calls at a stop (its arrival time)
local function StopPoint(r, arrive)
    for k, p in ipairs(RoutePoints(r)) do if p.t == arrive then return k end end
end

local function Dist(ax, ay, bx, by) return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) end

-- a boat or zeppelin leg of the journey along the ship's own path: the route and its two calls
-- nearest the leg's ends
local function LegPath(leg, alpha)
    local data = ns.TRANSIT
    if not (data and (leg.mode == "boat" or leg.mode == "zeppelin")) then return end
    local fx, fy = Canvas(leg.from)
    local tx, ty = Canvas(leg.to)
    if not (fx and tx) then return end
    local M, best, bestScore, bi, bj = Map(), nil, nil, nil, nil
    for _, r in pairs(data.routes) do
        if r[1] == leg.mode then
            local st = r[4]
            for a = 1, #st, 3 do
                for b = 1, #st, 3 do
                    local da, db = data.docks[st[a]], data.docks[st[b]]
                    if a ~= b and da and db then
                        local ax, ay = M.WorldToCanvas(da[1], da[2], da[3])
                        local bx, by = M.WorldToCanvas(db[1], db[2], db[3])
                        if ax and bx then
                            local score = Dist(fx, fy, ax, ay) + Dist(tx, ty, bx, by)
                            if not bestScore or score < bestScore then
                                best, bestScore, bi, bj = r, score, st[a + 1], st[b + 1]
                            end
                        end
                    end
                end
            end
        end
    end
    -- (not this route at all when its calls lie well away from the leg's ends)
    if not best or bestScore > 0.25 * Dist(fx, fy, tx, ty) then return end
    local i, j = StopPoint(best, bi), StopPoint(best, bj)
    if not (i and j) then return end
    return Trace(best, i, j, alpha)
end

---------------------------------------------------------------------------
-- Flights along their paths. Shortest Path's flight paths (copied into Transit.lua) run between
-- neighbouring flight points; a flight leg's own hops are private, so they are found again here
-- the way its planner finds them: the quickest chain of paths from the flight point at the leg's
-- start to the one at its end, landing only at points this character knows (Shortest Path's
-- per-character record) and of its faction and class.
---------------------------------------------------------------------------
local FLIGHT_BOARDING = 3       -- seconds Shortest Path adds to a flight leg for boarding
local MAX_HOPS = 8               -- flight paths in one chain, at most

local function TaxiCanvas()
    local data, M = ns.TRANSIT, Map()
    if s.taxi or not (data and data.taxiNodes and M) then return s.taxi end
    local nodes, out = {}, {}
    for id, n in pairs(data.taxiNodes) do
        local x, y = M.WorldToCanvas(n[1], n[2], n[3])
        if x then nodes[id] = { x = x, y = y, faction = n[4], class = n[5] } end
    end
    for i, t in ipairs(data.taxiPaths or {}) do
        out[t[1]] = out[t[1]] or {}
        table.insert(out[t[1]], i)
    end
    s.taxi = { nodes = nodes, out = out, cv = {} }
    return s.taxi
end

-- a path's points on the canvas, worked out once
local function TaxiPoints(i)
    local tx = s.taxi
    if not tx.cv[i] then
        local M, pts, cv = Map(), ns.TRANSIT.taxiPaths[i][4], {}
        for k = 1, #pts, 3 do
            local x, y = M.WorldToCanvas(pts[k], pts[k + 1], pts[k + 2])
            if x then cv[#cv + 1] = x; cv[#cv + 1] = y end
        end
        tx.cv[i] = cv
    end
    return tx.cv[i]
end

local function NearestNode(tx, x, y)
    local best, bd
    for id, n in pairs(tx.nodes) do
        local d = (n.x - x) ^ 2 + (n.y - y) ^ 2
        if not bd or d < bd then best, bd = id, d end
    end
    return best
end

local function FlightPath(leg, alpha)
    local tx = leg.mode == "flight" and TaxiCanvas()
    if not tx then return end
    local fx, fy = Canvas(leg.from)
    local gx, gy = Canvas(leg.to)
    if not (fx and gx) then return end
    local start, goal = NearestNode(tx, fx, fy), NearestNode(tx, gx, gy)
    if not (start and goal) or start == goal then return end
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    local _, class = UnitClass("player")
    local char = rawget(_G, "ShortestPathForeverCharDB")
    local known = type(char) == "table" and type(char.taxi) == "table" and char.taxi or nil
    local function Lands(id)
        local n = tx.nodes[id]
        if not n or (n.faction and n.faction ~= faction) or (n.class and n.class ~= class) then return false end
        return n.class ~= false and n.class == class or not known or known[id] and true or false
    end
    local paths = ns.TRANSIT.taxiPaths
    local function Secs(i) return math.max(1, paths[i][3] or 0) end
    -- the quickest chain (Dijkstra on the paths' flight times; a handful of flight points, a plain scan)
    local cost, via, done = { [start] = 0 }, {}, {}
    while true do
        local u, uc
        for id, c in pairs(cost) do
            if not done[id] and (not uc or c < uc) then u, uc = id, c end
        end
        if not u or u == goal then break end
        done[u] = true
        for _, i in ipairs(tx.out[u] or {}) do
            local v, c = paths[i][2], uc + Secs(i)
            if Lands(v) and (not cost[v] or c < cost[v]) then cost[v], via[v] = c, i end
        end
    end
    if not via[goal] then return end
    local chain, id = {}, goal
    while id ~= start do
        local i = via[id]
        table.insert(chain, 1, i)
        id = paths[i][1]
    end
    -- Shortest Path's leg time is its hops' flight times plus boarding (Planner.lua: BOARDING, 3 s), so
    -- of the chains not much slower than the quickest, the one whose time is nearest the leg's wins
    local want = tonumber(leg.seconds)
    if want then
        want = want - FLIGHT_BOARDING
        local quickest = cost[goal]
        local limit = math.max(want, quickest) * 1.25 + 30
        local best, bestOff = chain, math.abs(quickest - want)
        local stack, onWay = {}, { [start] = true }
        local function Walk(u, t, depth)
            if u == goal then
                local off = math.abs(t - want)
                if off < bestOff - 0.5 then best, bestOff = { unpack(stack) }, off end
                return
            end
            if depth >= MAX_HOPS then return end
            for _, i in ipairs(tx.out[u] or {}) do
                local v, c = paths[i][2], t + Secs(i)
                if c <= limit and not onWay[v] and Lands(v) then
                    onWay[v] = true; stack[#stack + 1] = i
                    Walk(v, c, depth + 1)
                    stack[#stack] = nil; onWay[v] = nil
                end
            end
        end
        Walk(start, 0, 0)
        chain = best
    end
    local p = Poly(MODE.flight, alpha)
    p[#p + 1] = fx; p[#p + 1] = fy
    for _, i in ipairs(chain) do
        local cv = TaxiPoints(i)
        for k = 1, #cv do p[#p + 1] = cv[k] end
    end
    p[#p + 1] = gx; p[#p + 1] = gy
    return p
end

---------------------------------------------------------------------------
-- Later walks along their bends. The journey names only a walk's two ends. Shortest Path's
-- PlanRoute plans the same journey again and gives each walk's line as its planner draws it (roads
-- preferred, the other faction's towns avoided): a walk whose ends match one of the plan's takes
-- its line. A walk the plan doesn't match (the plan differs, or an older Shortest Path without
-- PlanRoute) asks WalkPath for a plain walking line instead. Both answer in their own time, one
-- request at a time, so a walk is drawn straight until then; answers are kept until the walking
-- data changes.
---------------------------------------------------------------------------
local Read                      -- (the journey, below)
local WALK_OWNER, PLAN_OWNER = "CloudeMap_ShortestPath", "CloudeMap_ShortestPath:plan"
local MATCH = 1.5                -- canvas units within which a plan's walk ends are the journey's

local function WalkKey(leg)
    local a, b = leg.from, leg.to
    return ("%s:%.4f:%.4f>%s:%.4f:%.4f"):format(tostring(a.map), a.x or 0, a.y or 0, tostring(b.map), b.x or 0, b.y or 0)
end

local function Redrawn()
    local M = Map()
    if M and M.View() then Read() else s.dirty = true end
end

local function NextWalk()
    local api = API()
    if s.walkAsked or s.planAsked or not (api and type(api.WalkPath) == "function") then return end
    local want = table.remove(s.walkQueue or {}, 1)
    if not want then return end
    s.walkAsked = want.key
    local function Answer(path)
        s.walkAsked = nil
        local w = type(path) == "table" and type(path.waypoints) == "table" and #path.waypoints > 1 and path.waypoints
        s.walks[want.key] = w or false          -- (false: no path found, stays straight)
        Redrawn()
        NextWalk()
    end
    local ok = pcall(api.WalkPath, WALK_OWNER, { map = want.from.map, x = want.from.x, y = want.from.y },
        { map = want.to.map, x = want.to.x, y = want.to.y }, Answer)
    if not ok then s.walkAsked = nil; s.walks[want.key] = false end
end

-- asks Shortest Path to plan this journey again, once per journey (its goal and legs' ends)
local function AskPlan(api, j, key)
    if s.planKey == key then return end
    s.planKey, s.plan, s.planAsked = key, nil, nil
    if type(api.PlanRoute) ~= "function" then s.plan = false return end
    s.planAsked = key
    local ok = pcall(api.PlanRoute, PLAN_OWNER, "player", { map = j.goal.map, x = j.goal.x, y = j.goal.y },
        function(route)
            if s.planKey ~= key then return end
            s.planAsked = nil
            s.plan = {}
            for _, leg in ipairs(type(route) == "table" and type(route.legs) == "table" and route.legs or {}) do
                if type(leg) == "table" and leg.mode == "walk" and leg.from and leg.to
                    and type(leg.waypoints) == "table" and #leg.waypoints > 1 then
                    local ax, ay = Canvas(leg.from)
                    local bx, by = Canvas(leg.to)
                    if ax and bx then s.plan[#s.plan + 1] = { ax = ax, ay = ay, bx = bx, by = by, w = leg.waypoints } end
                end
            end
            Redrawn()
        end)
    if not ok then s.planAsked, s.plan = nil, false end
end

-- the walk's bends when known; asks for them otherwise
local function WalkBends(leg)
    local api = API()
    if not api then return end
    local version = type(api.NavVersion) == "function" and select(2, pcall(api.NavVersion)) or ""
    if s.walksVersion ~= version or not s.walks then s.walks, s.walksVersion = {}, version end
    if s.planAsked then return end                  -- (the plan first: its lines are the planner's own)
    if s.plan then
        local ax, ay = Canvas(leg.from)
        local bx, by = Canvas(leg.to)
        for _, w in ipairs(ax and bx and s.plan or {}) do
            if Dist(ax, ay, w.ax, w.ay) <= MATCH and Dist(bx, by, w.bx, w.by) <= MATCH then return w.w end
        end
    end
    if type(api.WalkPath) ~= "function" then return end
    local key = WalkKey(leg)
    local known = s.walks[key]
    if known ~= nil then return known or nil end
    if s.walkAsked ~= key then
        s.walkQueue = s.walkQueue or {}
        for _, q in ipairs(s.walkQueue) do if q.key == key then return end end
        s.walkQueue[#s.walkQueue + 1] = { key = key, from = leg.from, to = leg.to }
    end
end

---------------------------------------------------------------------------
-- The journey
---------------------------------------------------------------------------
local GoalEnter, GoalLeave                   -- (the goal pin's tooltip, further down)

-- tells the plugins listening through CloudeMap_ShortestPath.OnDrawn that Drawn() has changed
local function Changed()
    for _, fn in ipairs(s.listeners or {}) do pcall(fn) end
end

local function Clear()
    if #s.polys > 0 or s.goalKey then
        s.polys, s.goalKey, s.guide, s.jlegs = {}, nil, nil, nil
        CM().SetPins(CAT, {})
        Draw()
        Changed()
    end
end

local function Time(secs)
    return SecondsToTime and SecondsToTime(secs) or (math.floor(secs) .. " s")
end

function Read()
    local api, cm = API(), CM()
    if not (api and cm and cm.cats[CAT] and cm.IsEnabled(CAT)) then Clear() return end
    local okJ, j = pcall(api.Journey)
    if not (okJ and type(j) == "table" and type(j.goal) == "table") then Clear() return end
    s.polys, s.guide, s.jlegs = {}, nil, {}
    local walk, legs = WalkColour(), type(j.legs) == "table" and j.legs or {}
    for i, leg in ipairs(legs) do          -- (for setting another plugin's route beside them)
        if type(leg) == "table" and type(leg.from) == "table" and type(leg.to) == "table" then
            local fx, fy = Canvas(leg.from)
            local tx, ty = Canvas(leg.to)
            if fx and tx then
                s.jlegs[#s.jlegs + 1] = { mode = leg.mode, fx = fx, fy = fy, tx = tx, ty = ty, first = i == 1 }
            end
        end
    end
    local first = legs[1]               -- (the legs start at the one under way)
    local skipFirst
    if first and first.mode == "walk" then
        local okG, g = pcall(api.Guidance)
        local w = okG and type(g) == "table" and g.waypoints
        if type(w) == "table" and #w > 0 then
            local p = Poly(walk, 1)
            p.dots, p.mode = true, "walk"
            for i = math.max(1, (tonumber(g.index) or 1) - 1), #w do Add(p, w[i]) end
            s.guide = p
            skipFirst = true
        end
    end
    local ends = { tostring(j.goal.map), ("%.4f:%.4f"):format(j.goal.x or 0, j.goal.y or 0) }
    for _, leg in ipairs(legs) do
        if type(leg) == "table" and leg.mode == "walk" and leg.from and leg.to then ends[#ends + 1] = WalkKey(leg) end
    end
    AskPlan(api, j, table.concat(ends, "|"))
    local steps = {}
    s.walkQueue = {}                    -- (only the walks of this journey are still wanted)
    for i, leg in ipairs(legs) do
        if type(leg) == "table" then
            if not (i == 1 and skipFirst) and leg.from and leg.to then
                local alpha = i == 1 and 1 or LATER
                local ship = LegPath(leg, alpha)
                local flight
                if ship and #ship > 0 then
                    for _, p in ipairs(ship) do p.mode = leg.mode; s.polys[#s.polys + 1] = p end
                else
                    flight = FlightPath(leg, alpha)
                    if flight then flight.mode = "flight" end
                end
                if not (ship and #ship > 0) and not flight then
                    local p = Poly(leg.mode == "walk" and walk or MODE[leg.mode] or walk, alpha)
                    p.mode = leg.mode
                    local bends = leg.mode == "walk" and WalkBends(leg)
                    if bends then
                        for _, w in ipairs(bends) do Add(p, w) end
                    else
                        Add(p, leg.from); Add(p, leg.to)
                    end
                    p.dots = leg.mode == "walk" or nil
                end
            end
            if type(leg.text) == "string" and #steps < 12 then
                local secs = tonumber(leg.seconds)
                steps[#steps + 1] = leg.text
            end
        end
    end
    local _, _, gm, gx, gy = Map().ToCanvas(j.goal.map, j.goal.x, j.goal.y)
    local key = gm and ("%d:%.4f:%.4f:%s:%s:%s"):format(gm, gx, gy, table.concat(steps, "|"), tostring(j.owner), tostring(j.secondsLeft))
    if key ~= s.goalKey then
        s.goalKey = key
        local left = tonumber(j.secondsLeft)
        cm.SetPins(CAT, gm and { { map = gm, x = gx, y = gy, steps = steps, left = left and left > 0 and Time(left) or nil,
            name = type(j.goal.title) == "string" and j.goal.title or "Destination",
            onEnter = GoalEnter, onLeave = GoalLeave } } or {})
    end
    Draw()
    Changed()
    NextWalk()
end

---------------------------------------------------------------------------
-- For other plugins (CloudeMap_FlowUp): the transport data and the shapes this plugin draws, read
-- only. Shapes are flat canvas lists x1, y1, x2, y2, ... (CloudeMap.Map's canvas units); a leg is a
-- Shortest Path leg as Journey() or PlanRoute() gives it (mode, from, to, seconds).
---------------------------------------------------------------------------
local function Flat(p)
    local out = {}
    for k = 5, #p do out[#out + 1] = p[k] end
    return out
end

CloudeMap_ShortestPath = {
    version = 1,
    -- Transit.lua and Lanes.lua as loaded (shared, not copies: don't change them)
    TRANSIT = ns.TRANSIT,
    LANES = ns.LANES,
    -- a boat or zeppelin leg along the ship's path: a list of flat lists (a gap where the game can't
    -- place a point splits it), or nil when no route fits
    ShipPath = function(leg)
        if type(leg) ~= "table" or not Map() then return end
        local ok, polys = pcall(LegPath, leg, 1)
        if not (ok and polys and #polys > 0) then return end
        local out = {}
        for _, p in ipairs(polys) do out[#out + 1] = Flat(p) end
        return out
    end,
    -- a flight leg along its flight paths: one flat list, or nil when no chain fits
    FlightPath = function(leg)
        if type(leg) ~= "table" or not Map() then return end
        s.detached = true
        local ok, p = pcall(FlightPath, leg, 1)
        s.detached = nil
        if ok and p then return Flat(p) end
    end,
    -- what is drawn for the journey now, as fresh copies: { mode, dots, points = flat list }, in order
    Drawn = function()
        local out = {}
        for _, p in ipairs(s.polys) do
            out[#out + 1] = { mode = p.mode, dots = p.dots and true or false, points = Flat(p) }
        end
        return out
    end,
    -- Draws another plugin's route as the journey is drawn: route is a PlanRoute answer ({ legs = {
    -- { mode, from, to, seconds, waypoints } } }); opts (all optional): colour = { r, g, b } for its
    -- walks, tint = { r, g, b } and tintBy (0..1) for its other legs' Shortest Path colours (tint =
    -- false: untinted), full = how many legs from the start are drawn full (1), later = the others'
    -- alpha. Placed beside the journey where both are the same leg. A new call replaces the owner's
    -- route; the plugin keeps it following the player by calling again as its route changes.
    ShowRoute = function(owner, route, opts)
        if owner == nil or type(route) ~= "table" or type(route.legs) ~= "table" then return false end
        opts = type(opts) == "table" and opts or {}
        local walkC = type(opts.colour) == "table" and opts.colour or ROUTE
        local tint = opts.tint == nil and ROUTE_TINT or opts.tint
        local by = tonumber(opts.tintBy) or ROUTE_TINT_BY
        local full, later = tonumber(opts.full) or 1, tonumber(opts.later) or LATER
        local polys = {}
        local function Keep(p, leg, i, colour, alpha)
            p[1], p[2], p[3], p[4] = colour[1], colour[2], colour[3], alpha
            p.mode, p.first = leg.mode, i == 1
            p.fx, p.fy = Canvas(leg.from)
            p.tx, p.ty = Canvas(leg.to)
            if #p >= 8 then polys[#polys + 1] = p end
        end
        s.detached = true
        local ok = pcall(function()
            for i, leg in ipairs(route.legs) do
                if type(leg) == "table" and type(leg.from) == "table" and type(leg.to) == "table" then
                    local alpha = i <= full and 1 or later
                    if leg.mode == "walk" then
                        local p = { 0, 0, 0, 0 }
                        p.dots = true
                        local w = type(leg.waypoints) == "table" and #leg.waypoints > 1 and leg.waypoints
                        if w then for _, pt in ipairs(w) do Add(p, pt) end else Add(p, leg.from); Add(p, leg.to) end
                        Keep(p, leg, i, walkC, alpha)
                    else
                        local base = MODE[leg.mode] or walkC
                        local c = tint and { base[1] * (1 - by) + tint[1] * by, base[2] * (1 - by) + tint[2] * by,
                            base[3] * (1 - by) + tint[3] * by } or base
                        local ship = LegPath(leg, alpha)
                        if ship and #ship > 0 then
                            for _, p in ipairs(ship) do Keep(p, leg, i, c, alpha) end
                        else
                            local p = FlightPath(leg, alpha)
                            if not p then p = { 0, 0, 0, 0 }; Add(p, leg.from); Add(p, leg.to) end
                            Keep(p, leg, i, c, alpha)
                        end
                    end
                end
            end
        end)
        s.detached = nil
        if not ok then return false end
        s.routes = s.routes or {}
        s.routes[owner] = polys
        Draw()
        return true
    end,
    HideRoute = function(owner)
        if s.routes and s.routes[owner] then
            s.routes[owner] = nil
            Draw()
        end
    end,
    -- fn() is called whenever Drawn() has changed (each time the journey is read or cleared)
    OnDrawn = function(fn)
        if type(fn) ~= "function" then return end
        s.listeners = s.listeners or {}
        s.listeners[#s.listeners + 1] = fn
    end,
}

---------------------------------------------------------------------------
-- Tooltips, worded as Shortest Path words them on the game's map (UI/Map.lua, UI/StopPin.lua)
---------------------------------------------------------------------------
local WHITE, GOLD, GREY = { 1, 1, 1 }, { 1, 0.82, 0 }, { 0.5, 0.5, 0.5 }
local function Title(text, right)
    -- (GameTooltip_SetTitle's colour: white)
    if right then GameTooltip:AddDoubleLine(text, right, 1, 1, 1, 1, 1, 1)
    else GameTooltip:AddLine(text, 1, 1, 1) end
end
local function TipLine(text, c) GameTooltip:AddLine(text, (c or GOLD)[1], (c or GOLD)[2], (c or GOLD)[3], true) end
-- the goal pin: its title and the time left, the steps when there is more than one
function GoalEnter(frame, pin)
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    Title(pin.name, pin.left)
    if #pin.steps > 1 then
        for i, step in ipairs(pin.steps) do TipLine(step, i == 1 and WHITE or GOLD) end
    end
    GameTooltip:Show()
end
function GoalLeave() GameTooltip:Hide() end

---------------------------------------------------------------------------
-- Transports, from the copy of Shortest Path's data: a pin per dock (landings too close to tell
-- apart share one), its routes drawn while it is hovered. Shortest Path's settings decide, as on
-- its map: boats and zeppelins, lifts and the tram, portals, the other faction's routes. Departure
-- times are worked out from the sightings Shortest Path saves (ShortestPathForeverDB.anchors), as
-- its timetable does.
---------------------------------------------------------------------------
local ATLAS = { boat = "flightmasterferry", lift = "poi-door-arrow-up", tram = "poi-door-arrow-down",
    portal = "TaxiNode_Continent_Neutral" }
local ZEPPELIN = "Interface\\AddOns\\ShortestPathForever\\media\\Zeppelin"
local TO = { boat = "Boat to %s", zeppelin = "Zeppelin to %s", lift = "Lift to %s", tram = "Tram to %s" }
local KINDS = { boat = "Boats", zeppelin = "Zeppelins", lift = "Lifts", tram = "Deeprun Tram" }
local ORDER = { "boat", "zeppelin", "lift", "tram" }
local HERE = { boat = "docked", zeppelin = "docked", lift = "here", tram = "boarding" }
local LANDING = { boat = "%s pier", zeppelin = "%s tower", lift = "%s landing", tram = "%s station" }
local COMPASS = { "east", "northeast", "north", "northwest", "west", "southwest", "south", "southeast" }
local FILTER = { boat = "pins", zeppelin = "pins", lift = "transit", tram = "transit" }
local t = { built = false, zones = {} }

local function Named(map)
    local info = map and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
    return info and info.name or UNKNOWN or "?"
end
local function RouteShown(r)
    local db = SPDB()
    return db[FILTER[r[1]]] ~= false and (db.otherFaction or not r[2] or r[2] == (UnitFactionGroup and UnitFactionGroup("player")))
end
-- where a dock is shown: its pier, or a tram station's entrance
local function DockAt(id)
    local d = ns.TRANSIT.docks[id]
    if d then return Map().WorldToCanvas(d[6], d[7], d[8]) end
end
local function DockZone(id)
    if t.zones[id] == nil then
        local _, _, map = DockAt(id)
        t.zones[id] = map and Named(map) or false
    end
    return t.zones[id] or UNKNOWN or "?"
end
-- a dock as a destination: a lift's landing or a tram station by name, a pier by its zone
local function DockLabel(id)
    local d = ns.TRANSIT.docks[id]
    return d and d[5] or DockZone(id)
end

-- the server's time in ms, steady between whole seconds (Shortest Path's NowMs)
local offset
local function NowMs()
    local lead = GetServerTime() - GetTime()
    if not offset or lead > offset or offset - lead > 2 then offset = lead end
    return (GetTime() + offset) * 1000
end
local function Countdown(ms)
    local sec = math.max(0, math.ceil(ms / 1000))
    return ("%d:%02d"):format(math.floor(sec / 60), sec % 60)
end
-- the next call at a stop: docked now (leaves in), or arrives in and leaves in (Model.Visit)
local function Visit(period, arrive, depart, phase)
    local stay = (depart - arrive) % period
    local since = (phase - arrive) % period
    if since < stay then return true, nil, stay - since end
    local arriveIn = (arrive - phase) % period
    return false, arriveIn, arriveIn + stay
end

-- what leaves a dock, one line per destination, soonest first (Timetable.ByDestination)
local function Departures(id)
    local data, anchors = ns.TRANSIT, SPDB().anchors
    anchors = type(anchors) == "table" and anchors or {}
    local list, now, serverNow = {}, NowMs(), GetServerTime()
    for routeID, r in pairs(data.routes) do
        if RouteShown(r) then
            local st = r[4]
            local n = #st / 3
            for i = 0, n - 1 do
                if st[i * 3 + 1] == id then
                    local to, seen = {}, { [id] = true }
                    for o = 1, n - 1 do
                        local dock = st[((i + o) % n) * 3 + 1]
                        if not seen[dock] then to[#to + 1] = dock; seen[dock] = true end
                    end
                    local dep = { route = routeID, kind = r[1], to = to, known = false }
                    local a = anchors[routeID]
                    if type(a) == "table" and type(a.epoch) == "number" then
                        dep.known = true
                        dep.docked, dep.arriveIn, dep.departIn = Visit(r[3], st[i * 3 + 2], st[i * 3 + 3], (now - a.epoch) % r[3])
                        dep.seen = serverNow - (a.seen or serverNow)
                    end
                    list[#list + 1] = dep
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.known ~= b.known then return a.known end
        return (a.departIn or 0) < (b.departIn or 0) or (a.departIn == b.departIn and a.route < b.route)
    end)
    local merged, first = {}, {}
    for _, dep in ipairs(list) do
        local labels = {}
        for _, to in ipairs(dep.to) do labels[#labels + 1] = DockLabel(to) end
        local key = table.concat(labels, ",")
        local lead = first[key]
        if not lead then
            first[key] = dep
            merged[#merged + 1] = dep
        elseif lead.known and dep.known and not lead.thenIn then
            lead.thenIn = dep.departIn
        end
    end
    return merged
end
local function Destination(dep)
    local text
    for _, to in ipairs(dep.to) do text = text and (text .. ", then " .. DockLabel(to)) or DockLabel(to) end
    return text or ""
end
local function Status(dep)
    if not dep.known then return "no sighting yet" end
    local leaves = dep.thenIn and ("leaves %s, then %s"):format(Countdown(dep.departIn), Countdown(dep.thenIn))
        or ("leaves %s"):format(Countdown(dep.departIn))
    if dep.docked then return HERE[dep.kind] .. " · " .. leaves end
    return ("arrives %s · %s"):format(Countdown(dep.arriveIn), leaves)
end

-- which of a pin's docks this is: a landing by name (with its site where sites differ), else its
-- zone, and which way it lies from the pin where the zones are the same
local function LandingName(pin, dock, kind)
    local data = ns.TRANSIT.docks
    local d = data[dock.id]
    if d[4] then
        for _, other in ipairs(pin.docks) do
            if data[other.id][4] ~= d[4] then return d[4] .. ", " .. d[5] end
        end
        return d[5]
    end
    local zone, shared = DockZone(dock.id), false
    for _, other in ipairs(pin.docks) do shared = shared or (other ~= dock and DockZone(other.id) == zone) end
    if not shared then return zone end
    local angle = math.atan2(pin.cy - dock.cy, dock.cx - pin.cx)
    local name = LANDING[kind]:format(COMPASS[math.floor(angle / (2 * math.pi) * 8 + 0.5) % 8 + 1])
    return #pin.docks > 2 and (zone .. ", " .. name) or (name:gsub("^%l", string.upper))
end

local function DockTooltip(pin)
    local all, groups = {}, {}
    for _, dock in ipairs(pin.docks) do
        local deps = Departures(dock.id)
        if #deps > 0 then
            groups[#groups + 1] = { dock = dock, deps = deps }
            for _, dep in ipairs(deps) do all[#all + 1] = dep end
        end
    end
    if #all == 1 then
        local dep = all[1]
        Title((TO[dep.kind] or "%s"):format(Destination(dep)))
        TipLine((Status(dep):gsub("^%l", string.upper)), dep.known and WHITE or GREY)
    else
        local titles = {}
        for _, kind in ipairs(ORDER) do if pin.kinds[kind] then titles[#titles + 1] = KINDS[kind] end end
        Title(table.concat(titles, " & "))
        for _, g in ipairs(groups) do
            if #groups > 1 then TipLine(LandingName(pin, g.dock, g.deps[1].kind), WHITE) end
            for _, dep in ipairs(g.deps) do
                local c = dep.known and WHITE or GREY
                GameTooltip:AddDoubleLine("to " .. Destination(dep), Status(dep), GOLD[1], GOLD[2], GOLD[3], c[1], c[2], c[3])
            end
        end
    end
    local freshest
    for _, dep in ipairs(all) do
        if dep.known and (not freshest or dep.seen < freshest.seen) then freshest = dep end
    end
    if freshest then
        local ago = SecondsToTime and SecondsToTime(math.max(freshest.seen, 60), true, false, 1) or (math.floor(freshest.seen / 60) .. " min")
        TipLine(("Last seen %s ago"):format(ago), GREY)
    end
end

-- the route under a hovered dock, and its countdowns ticking (a frame of this plugin's own that
-- runs only while a dock is hovered)
local ticker = CreateFrame("Frame")
ticker:Hide()
ticker:SetScript("OnUpdate", function(self, elapsed)
    self.acc = (self.acc or 0) + elapsed
    if self.acc < 1 then return end
    self.acc = 0
    if not (self.pin and GameTooltip:IsOwned(self.owner)) then self:Hide() return end
    GameTooltip:ClearLines()
    DockTooltip(self.pin)
    GameTooltip:Show()
end)

-- a hovered dock's routes: the ship's whole loop, the tram between its stations
local function RoutePolys(r)
    if r.polys then return r.polys end
    if r[1] == "tram" then
        local st, colour = r[4], MODE.tram
        local p = { colour[1], colour[2], colour[3], 0.9 }
        for a = 1, #st, 3 do
            local x, y = DockAt(st[a])
            if x then p[#p + 1] = x; p[#p + 1] = y end
        end
        r.polys = { p }
    else
        r.polys = Trace(r, 1, 1, 0.9)
    end
    return r.polys
end

local function DockEnter(frame, pin)
    s.hover = {}
    for _, r in pairs(pin.routes) do
        for _, p in ipairs(RoutePolys(r)) do if #p >= 8 then s.hover[#s.hover + 1] = p end end
    end
    Draw()
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    DockTooltip(pin)
    GameTooltip:Show()
    ticker.pin, ticker.owner, ticker.acc = pin, frame, 0
    ticker:Show()
end
local function DockLeave()
    ticker.pin = nil
    ticker:Hide()
    if #s.hover > 0 then s.hover = {}; Draw() end
    GameTooltip:Hide()
end

local function PortalEnter(frame, pin)
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    Title(pin.name)
    TipLine(("to %s"):format(pin.to))
    GameTooltip:Show()
end

local function Filters()
    local db = SPDB()
    return ("%s%s%s%s"):format(tostring(db.otherFaction), tostring(db.portals), tostring(db.pins), tostring(db.transit))
end

local OVERLAP = 0.0008          -- landings closer than this on the canvas (a lift's floors) share a pin

local function BuildTransit()
    local data, M, cm = ns.TRANSIT, Map(), CM()
    if not (data and M and cm) then return end
    local db, pins, docksShown = SPDB(), {}, {}
    for _, r in pairs(data.routes) do
        if RouteShown(r) then
            local st = r[4]
            for i = 1, #st, 3 do docksShown[st[i]] = docksShown[st[i]] or {}; docksShown[st[i]][r] = true end
        end
    end
    for id, routes in pairs(docksShown) do
        local cx, cy, m, x, y = DockAt(id)
        if m then
            local pin
            for _, other in ipairs(pins) do
                if math.abs(other.cx - cx) < OVERLAP and math.abs(other.cy - cy) < OVERLAP then pin = other break end
            end
            if not pin then
                pin = { map = m, x = x, y = y, cx = cx, cy = cy, docks = {}, kinds = {}, routes = {},
                    onEnter = DockEnter, onLeave = DockLeave }
                pins[#pins + 1] = pin
            end
            pin.docks[#pin.docks + 1] = { id = id, cx = cx, cy = cy }
            for r in pairs(routes) do pin.routes[r] = r; pin.kinds[r[1]] = true end
        end
    end
    for _, pin in ipairs(pins) do
        -- the icon of the first kind in Shortest Path's order; a lift's or the tram's arrows drawn smaller
        for _, kind in ipairs(ORDER) do
            if pin.kinds[kind] then
                if kind == "zeppelin" then pin.texture = ZEPPELIN else pin.atlas = ATLAS[kind] end
                pin.size = (kind == "lift" or kind == "tram") and 15 or 20
                break
            end
        end
    end
    local portals, mine = {}, UnitFactionGroup and UnitFactionGroup("player")
    if db.portals ~= false then
        for _, p in ipairs(data.portals) do
            -- (portals only: the tram's entrances already show as tram pins)
            if p[2] == "portal" and (not p[3] or p[3] == mine) then
                local _, _, m, x, y = M.WorldToCanvas(p[4], p[5], p[6])
                if m then
                    local _, _, tm = M.WorldToCanvas(p[7], p[8], p[9])
                    portals[#portals + 1] = { map = m, x = x, y = y, name = p[1], atlas = ATLAS.portal,
                        to = tm and Named(tm) or (UNKNOWN or "?"), onEnter = PortalEnter, onLeave = GoalLeave }
                end
            end
        end
    end
    if #pins == 0 and #portals == 0 then return end         -- (CloudeMap's map is not built yet)
    t.built, t.key = true, Filters()
    cm.SetPins(CAT .. "docks", pins)
    cm.SetPins(CAT .. "portals", portals)
end

---------------------------------------------------------------------------
-- Hooking up, once both addons are there
---------------------------------------------------------------------------
local function Redraw(scale)
    if (#s.polys > 0 or #s.hover > 0) and scale ~= s.scale then Draw() end
    if s.dirty then s.dirty = nil; Read() end
    if not t.built or t.key ~= Filters() then BuildTransit() end
end

local function Hook()
    local api, cm, M = API(), CM(), Map()
    if s.hooked or not (api and type(api.Subscribe) == "function" and cm and M and M.version >= 1) then return end
    cm.RegisterCategory(CAT, { name = "Shortest Path: journey", addon = "ShortestPathForever", order = 430, minScale = 0,
        size = 26, minSize = MIN_PIN, always = true, texture = "Interface\\AddOns\\ShortestPathForever\\media\\Pin" })
    cm.RegisterCategory(CAT .. "docks", { name = "Shortest Path: boats, zeppelins, lifts, tram", addon = "ShortestPathForever",
        order = 431, minScale = 0, size = 20, minSize = MIN_PIN, always = true })
    cm.RegisterCategory(CAT .. "portals", { name = "Shortest Path: portals", addon = "ShortestPathForever",
        order = 432, minScale = 0, size = 20, minSize = MIN_PIN, always = true })
    M.OnRedraw(Redraw)
    M.OnToggle(function(id) if id == CAT then Read() end end)
    M.Status(function()
        return ("Shortest Path: %d lines, transports %s"):format(s.shown or 0,
            t.built and "shown" or "not built yet")
    end)
    s.hooked = pcall(api.Subscribe, function()
        if M.View() then Read() else s.dirty = true end
    end)
    s.dirty = true
    Read()
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(self)
    pcall(Hook)
    self:UnregisterAllEvents()
end)
