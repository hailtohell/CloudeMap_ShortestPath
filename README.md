# CloudeMap: Shortest Path

> **AI disclaimer:** this plugin's code, its icon and this README were written with an AI
> assistant (Claude, by Anthropic), directed, tested and reviewed in game by a human. Expect the
> occasional rough edge; use it at your own risk.

A plugin for [CloudeMap](https://github.com/hailtohell/CloudeMap) that shows
[Shortest Path Forever](https://github.com/cjber/shortest-path-forever) on CloudeMap's map.
Both addons are required, and CloudeMap must be newer than 0.19.9 (the version that brought its
plugin interface).

## Features

- **Your journey, drawn like Shortest Path draws it:** walks as dotted breadcrumbs in the route
  colour you picked there, the walk you're on along the arrow's path and later walks along the
  planner's own line; flights along their flight paths, boats and zeppelins along the ships'
  routes, portals straight, all in Shortest Path's colours.
- **Destination pin:** its tooltip lists each step with its time and the time left.
- **Plan journeys right on CloudeMap:** Ctrl+right-click anywhere on the map and Shortest Path
  routes you there, even in a fight.
- **Transports:** boats, zeppelins, lifts, the Deeprun Tram and portals as pins, on every map and
  at every zoom. Hover a dock to see where it goes, its route, and when it next leaves once
  Shortest Path has seen that ship. The other faction's routes and portals follow Shortest Path's
  own settings.
- **Seamless sea lanes:** boat and zeppelin routes are drawn round the land, also across the sea
  between Kalimdor and the Eastern Kingdoms, never through a continent.
- Each part has its own toggle in CloudeMap's Pins list, under Other addons.

## For addon authors

Other CloudeMap plugins can share this plugin's data and route shapes instead of carrying copies,
through the read-only global `CloudeMap_ShortestPath` (version 1): `TRANSIT` and `LANES` (the
transport and sea-lane data), `ShipPath(leg)` and `FlightPath(leg)` (a Shortest Path leg as flat
canvas lists), `Drawn()` (copies of the journey's drawn lines), `OnDrawn(fn)` (called when they
change), and `ShowRoute(owner, route, opts)` / `HideRoute(owner)`: draws your own route (a Shortest
Path `PlanRoute` answer) the way this plugin draws journeys (walks as dots in your colour, flights
along their flight paths, ships along their routes, later legs faded) and right beside the journey
where both are the same leg. Call `ShowRoute` again whenever your route changes. List
`CloudeMap_ShortestPath` under OptionalDeps and check for the global before use.

## Credits

From Shortest Path Forever by cjber (GPL-3.0-or-later):

- the transport and flight path data, which it builds from wago.tools DB2, CMaNGOS classic-db and,
  for flight times, InFlight (MIT);
- the dot texture for walks, used from its own folder;
- the sea lanes, routed on its walking grid;
- half of the icon: CloudeMap's icon and Shortest Path's, split diagonally.

## License

GNU General Public License v3 or later, see `LICENSE`.
