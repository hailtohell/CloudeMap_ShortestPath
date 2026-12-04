# CloudeMap_ShortestPath — notes for Claude

A WoW Forever addon (Interface 16001, the Midnight client) that shows Shortest Path Forever on
CloudeMap's seamless world map. Owner: Andy (GitHub `hailtohell`). CloudeMap itself lives in
`hailtohell/CloudeMap`. The plugin was split out of CloudeMap so the map's core stays free of it.

## Working rules (Andy's, keep them)

- **Self-contained:** never touch other addons' or Blizzard's frames or functions: no hooks,
  no replacing functions, no reparenting, no SetFrameLevel on foreign frames. Read public APIs and
  SavedVariables only. This is the most important rule.
- **No extra runners:** no permanent OnUpdate or tickers. Work on events and callbacks; a frame
  that runs only while something is hovered is fine.
- **Build only on "build it"** (or "test build"). Otherwise only change the working files.
- **Versions:** the number goes up only when Andy says push or ship. Test builds add `-N`
  (`0.1.0-1`, `0.1.0-2`, …). On push: last number if `/reload` is enough, middle number if a full
  game restart is needed (new files in the TOC, new SavedVariables, new addon).
- **"Ship it"** = push plus a release build zip plus a changelog for Andy to paste on sites.
- **README:** update it only when pushing or shipping, not for test builds; keep it in line with
  the features.
- **Push only to `main`**, commit as `hailtohell` / `hailtohell@users.noreply.github.com` (never
  Andy's real email). Andy makes the GitHub releases himself.
- **Replies:** don't recap earlier points.
- The ship changelog (for GitHub and CurseForge) is raw Markdown in a code box, for that one version
  only: first line `CloudeMap_ShortestPath x.y.z` (plain, no heading or date), then its bullets; no
  `# Changelog` title, no older versions.

## How it works

- `ShortestPath.lua`: all logic. `Transit.lua`: generated data (don't edit by hand).
- **Journey:** read through `ShortestPathForever.API` (Journey, Guidance, Subscribe, WalkPath,
  NavVersion), drawn like Shortest Path draws on its own map and on OpenMap:
  - the walk under way follows Guidance's waypoints. **Later walks:** once per journey (goal plus
    walk ends, `s.planKey`) the plugin asks `PlanRoute(owner "CloudeMap_ShortestPath:plan", "player",
    goal)`; a plan walk whose ends lie within `MATCH` (1.5 canvas units) of a journey walk's ends
    gives that walk the planner's own line (roads preferred, the other faction's towns avoided).
    Walks wait (straight) while the plan is out. A walk the plan doesn't match, or a Shortest Path
    without `PlanRoute`, asks `WalkPath` (owner `"CloudeMap_ShortestPath"`, one at a time) for a plain
    walking line, cached by the leg's ends until `NavVersion()` changes; no path: straight for good
    (cached `false`). `Read` resets the queue to the current journey's walks; answers call `Read` (or
    set `s.dirty` with the map closed).
  - **walks are breadcrumb dots** (Shortest Path's `media\Dot`, a 6 px dot over a 9 px dark rim,
    every 11 px), capped at `MAX_DOTS` (1200) by widening the gap; other legs are lines.
  - **flights** follow Shortest Path's flight paths (`Transit.lua` `taxiNodes`/`taxiPaths`, copied
    from its `Data/Taxi.lua`), from the flight point nearest the leg's start to the one nearest its
    end, landing only at points of the player's faction/class that `ShortestPathForeverCharDB.taxi`
    marks known (all, if that table is missing). The chain: of those within 1.25× (+30 s) of the
    quickest, the one whose flight seconds come nearest the leg's `seconds` minus
    `FLIGHT_BOARDING` (3 s, Planner.lua's BOARDING); at most `MAX_HOPS` (8). No chain: straight.
  - boat and zeppelin legs follow the ship's recorded path (`LegPath`: the route and stop pair
    nearest the leg's ends). Other legs (portals, teleports, lifts, tram) are drawn straight. The goal pin's tooltip is like Shortest Path's StopPin goal: title plus time left and
  the steps (current in white).
- **No Shift+click of our own** (removed after 0.1.2): CloudeMap's Ctrl+right-click places the game's
  map pin, and Shortest Path (1.48+, setting "Route to your map pin", on by default) starts a journey
  to it by itself, also holding it through a fight. So the plugin never calls `Navigate`/`Cancel`:
  no click handler, no fight queue, no "Shift-click to plan" tooltip hint, no right-click to clear.
- **Transports:** Shortest Path's docks, routes and portals are private (its addon namespace), so
  they are copied into `Transit.lua` by `tools/gen_transit.py`. Tooltips copy Shortest Path's
  `UI/Map.lua` wording. Departure times come from Shortest Path's saved sightings
  (`ShortestPathForeverDB.anchors[routeID] = { epoch = serverMs, seen = serverSec }`) with its
  timetable maths (`Visit`, as in `Transport/Model.lua`). Filters follow its settings: `pins`
  (boats/zeppelins), `transit` (lifts/tram), `portals`, `otherFaction`, `journeyHint`.
- **Seamless ship paths:** the recorded paths jump between continents at loading screens, and the
  Grom'gol–Undercity zeppelin jumps across the Eastern Kingdoms mid-air. Each such jump has a **sea
  lane** in `Lanes.lua` (generated by `tools/gen_lanes.py`, don't edit by hand) routed round the
  land on Shortest Path's walking grid. A lane between continents runs on each side to the strait
  (east of all Kalimdor land, west of all Eastern Kingdoms land); the two ends are joined by
  `Bridge`'s cubic curve with its pull limited to the strait's width, so it stays over the sea. A lane
  may replace the stretch where a ship heads away from it (Darkshore's boats sail west before the
  loading screen): `{ from, to, ... }` drops the path points between from and to, never a call.
  Jumps without a lane (instance 2991's zeppelins) keep the plain `Bridge`. The tram runs in
  instance 369, which has no map position, so it's a straight line between stations.
- All three categories are `always = true`: drawn from every map and at every zoom, not only on the
  zone in focus (Andy's ask: transports were vanishing past zoom ×3).
- Pins never shrink below `MIN_PIN` (16, half the player arrow) via the category's `minSize`.
- Drawn lines are CloudeMap-style `CreateLine` pairs (dark outline plus colour) on the plugin's
  own frame at the pins' level, anchored to CloudeMap's pin layer. They are redrawn on zoom; pans
  move with the layer for free.

## Our interface for other plugins (`CloudeMap_ShortestPath`, version 1)

A read-only global for plugins such as CloudeMap_FlowUp (which lists us under OptionalDeps), so
they share our data and shapes instead of carrying copies. Additive: it changes nothing we draw.
- `version` (1) · `TRANSIT`, `LANES`: the loaded tables themselves (shared, documented read-only).
- `ShipPath(leg)` → list of flat canvas lists (x1, y1, ...; a gap splits it), or nil: `LegPath`
  without colour. `FlightPath(leg)` → one flat list, or nil: `FlightPath` run with `s.detached`
  set, so `Poly` doesn't add it to the drawn journey. `leg` is a Journey()/PlanRoute() leg.
- `Drawn()` → fresh copies of the journey's drawn lines, in order: `{ mode, dots, points }` (each
  journey poly is tagged `p.mode` in `Read`). `OnDrawn(fn)`: `fn()` after each journey read or clear
  (`Changed()`), not on zoom (canvas units don't change) or dock hovers.
- `ShowRoute(owner, route, opts)` / `HideRoute(owner)`: draws another plugin's route (a PlanRoute
  answer, `route.legs` with waypoints for walks) with our own code, into `s.routes[owner]`: walks as
  dots in `opts.colour` (default FlowUp blue `ROUTE`), other legs in `MODE` tinted towards `opts.tint`
  by `opts.tintBy` (`ROUTE_TINT`, 0.35; `tint = false`: untinted), flights/ships via `FlightPath`/
  `LegPath` (detached), the first `opts.full` (1) legs full, the rest at `opts.later` (`LATER`). At
  Draw (`PlaceRoute`, ported from CloudeMap_FlowUp 0.3.1's Place): thinned every `STEP`, then set
  beside the journey by `TOUCH` (5 px, lines) or `DOT_RIM` (dots), to the left of travel in y-up
  screen space, where the whole leg is a journey leg (`SameLeg`: same mode, ends within `SAME` 1.5;
  first legs: same end only, `s.jlegs` from `Read`) or a route walk runs along the walk under way
  (`OnGuide` within `SHARED` 3 px, same direction, on `Cells`: `s.guide` in 16 px cells, cached per
  guide and scale). Lines and dots share the journey's pools and caps. **The owner keeps it
  following the player** (calls ShowRoute again as its route changes): Andy's call, so this plugin
  keeps no OnUpdate of its own. Owners are drawn in sorted order.
Bump `version` only for a change that breaks a user of it; additions keep it.

## CloudeMap's plugin interface (`CloudeMap.Map`, version 1, in CloudeMap's Bridge.lua)

`View()` → view, layer, scale, level · `ToCanvas(uiMapID, x, y)` → cx, cy, map, x, y ·
`WorldToCanvas(continent, wx, wy)` · `MapAt(cx, cy)` → uiMapID, x, y · `Hero()` ·
`OnRedraw(fn(scale))` · `OnClick(fn(btn, cx, cy, shift, ctrl, alt) → handled)` ·
`OnToggle(fn(id, on))` · `Status(fn → string)` for `/cmap status` · `AfterFight(fn, key)` (runs fn now
out of a fight, else when it ends; a key keeps only the newest) · `Waiting()` → how many are held.
`AfterFight`/`Waiting` are additive (still version 1) and so far only in CloudeMap's working files:
check for them before use.
Pins go through `CloudeMap.RegisterCategory` / `SetPins` (category fields include `minSize`,
`always`, `absolute`; pin fields include `onEnter(frame, pin)`, `onLeave`, `onClick(pin, btn)`,
`atlas`, `texture`, `size`). A view point is `ox + cx*scale, oy + cy*scale`, y down.

**This interface first exists in CloudeMap after 0.19.9** (test build 0.19.9-3). Until CloudeMap
ships it, the plugin needs that test build.

## Lua limits (WoW is Lua 5.1)

At most 200 locals in a chunk and 60 upvalues per function. `and`/`or` truncate multiple returns
(`local a, b = x and F()` gives only one value): assign explicitly. Guard secret values (Midnight)
with `issecretvalue`.

## Tools

- `tools/gen_transit.py` (needs `pip install lupa`): run from inside an unpacked Shortest Path
  Forever folder: `python3 -I gen_transit.py . ../path/to/Transit.lua 1.50.4`, with the
  version it was taken from.
- `tools/gen_lanes.py` (needs `pip install lupa numpy scikit-image`, pillow for a preview): run
  from inside an unpacked Shortest Path Forever folder:
  `python3 -I gen_lanes.py . ../path/to/Transit.lua ../path/to/Lanes.lua 1.43.11 [preview-dir]`.
  Rerun it whenever `Transit.lua` is regenerated (lanes are keyed by route ID and path point index).
  It reads nav grid formats 1–4 (4 came with Shortest Path's 1.60 bake: a palette of value*256+moves).
  It prints `land crossings: N`, which must be 0; the preview draws each continent's land mask, lanes
  in green and the strait's edge in magenta.
- `tools/check_journey.py` (needs `pip install lupa`): runs the plugin files against a stand-in
  CloudeMap.Map and Shortest Path API: a walk, a Stormwind–Lakeshire flight and a later walk. Steps:
  PlanRoute's line taken, WalkPath asked when the plan doesn't match, the dot cap, the flight chain
  picked by the leg's time (212 s: via node 12; 81 s: direct), straight when Lakeshire is unknown,
  and the `CloudeMap_ShortestPath` interface (shared tables, detached shapes, Drawn copies, OnDrawn,
  ShowRoute beside the journey by 5 px, HideRoute restoring the map).
- `tools/mock/`: a Lua mock of the game. Needs CloudeMap's folder:
  `PLUGIN_DIR=<this repo> python3 -I tools/mock/run_mock.py <CloudeMap folder> xy tools/mock/mock_plugin.lua`.
  It prints the journey, dock tooltips, ship legs, the pin minimum size and `/cmap status`; any
  `LUA ERROR` line is a failure. Position lookups are stand-ins, so shapes need checking in game.

## Open items

- The mock is behind CloudeMap 0.21.3 (stops at Bridge.lua's `BlobCount`); `tools/check_journey.py`
  covers the journey drawing meanwhile.
- **Not yet checked in game:** the sea lanes on CloudeMap's real canvas (checked only on an
  approximate one), places in caves/micro maps landing right, long walks zoomed out, live departure countdowns,
  later walks' bends, flight paths and walk dots (checked only in `tools/check_journey.py`).
- **Ask Andy:** should "Other addons" in CloudeMap's Pins list open on click like Pings? (CloudeMap's
  side.)
- **Released:** 0.1.6 (`ShowRoute`/`HideRoute` for other plugins' routes beside the journey; the
  rest of the `CloudeMap_ShortestPath` interface; `Transit.lua` from Shortest Path 1.50.4). Needs
  CloudeMap after 0.19.9.
