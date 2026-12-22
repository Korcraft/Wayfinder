# Wayfinder

A directional HUD compass for WoW Forever, plus shared party waypoints, quest/flight/location tracking, and quick map pings.

## Compass HUD

An FPS-style compass strip across the top of the screen, scrolling cardinal letters and tick marks as you turn. Anything relevant on your current map shows up as an icon at its real bearing:

- **Party members** — portrait or class-color dot, your choice
- **Quest objectives** — every quest Blizzard attached position data to in your current zone. If your focused (super-tracked) quest is somewhere else, the compass shows its zone name instead of nothing — and if it's on the other continent, a quest icon points due west or east toward it, plus a live distance readout in yards once you're in the right zone
- **Flight points** — grey boot if you've already discovered it, green if you haven't
- **Auction houses, banks, mailboxes, innkeepers** — shown once you're within a configurable distance, since these are permanent fixtures in nearly every zone (mailboxes show only the nearest one, to avoid clutter in cities with several)
- **Your own corpse** — a gravestone icon pointing the way back during a corpse run, visible only while you're a ghost
- **Your shared waypoints** — see below

Width, height, field of view, colors, and icon sizes are all configurable per element. An optional **Dynamic Icons** setting shrinks and fades icons the further they are from dead-center, down to a configurable floor at the exact edge of the field of view.

## Shared Waypoints

Mark a spot on the world map and it's automatically shared with your party:

- **Shift-click** the map — temporary waypoint (expires after 15 minutes, shared with your party)
- **Alt+click** the map — permanent waypoint (stays until you remove it, only on your map)
- **Shift-click** one of your waypoints (on the map, minimap or compass) — remove it
- The same clicks work on the **minimap**: Shift-click for a temporary waypoint, Alt+click for a permanent one

Waypoints show on both the world map and the compass HUD, for you and everyone in your party.

## Connections

See friends outside your party. Right-click a player and pick **Add to Wayfinder** (or `/wf fav First Surname`). When they accept, you're connected both ways: you see each other on the world map wherever they are, and on the compass when you're in the same zone. A connection covers your whole account, so all your characters and all of theirs, whichever one is online. Both players need Wayfinder, the same faction and the same ruleset; different layers are fine. Manage connections in the Connections section of the settings.

Want to stay private? Right-click the Wayfinder minimap button (its ring turns from green to red), or turn off **Share my location** in the settings (People tab, Privacy): your connections see you online with your location hidden, and you still see theirs.

**Private characters** (invisible rather than just hiding your location). `/wf private` on a character makes it private: while you're on it, Wayfinder tells your connections nothing, so they can't see it (and you won't see them on it), and your other characters never share it. A private character says so in chat when you log in. `/wf private off` shares it again. Your other characters can be made private from the settings, and **New characters start private** does it for every character you create. Connections on an older Wayfinder simply see a private character as offline; on this version their Wayfinder also forgets it and never contacts it. Private settings are kept per computer, so mark a character on each PC you play it on.

**Forgetting characters.** Wayfinder can forget characters it hasn't seen for 7, 15 or 30 days (or never, the default): yours stop being shared, and your connections' ones are dropped. A forgotten character is found again as soon as it logs in.

Play on more than one computer? Each one keeps its own list, so the first time you log in on another PC you're asked once whether to show that connection there too. **Not on this PC** keeps the connection on your other computers.

Wayfinder keeps its messages to a minimum. It sends your position every few seconds only to connections in your zone (for the compass) and only while you move. Battle.net friends are seen coming online without any messages; everyone else gets one hello when you log in.

## Pings

Quick, MOBA-style "look here" markers — `/wf ping` flashes a marker at your current position for your party to see for a few seconds, then it's gone. Nothing is saved.

## Settings

A full settings panel under **Options > AddOns > Wayfinder**, with independent Compass and Map sections — colors, opacity, icon sizes, and a show/hide toggle for every category of marker, on each surface separately.

## Slash Commands

```
/wf settings       - open the settings panel
/wf compass        - toggle the HUD compass
/wf quests         - toggle showing quest objectives
/wf ping           - send a ping at your current position
/wf wp temp        - add a 15-minute waypoint at your current position
/wf wp remove <name> - remove one of your waypoints by name
/wf wp clear       - remove all of your own waypoints
/wf wp wipeall     - remove every waypoint, including ones received from party
/wf list           - list every active waypoint, yours and your party's
/wf fav <name>     - add someone to Wayfinder (or /wf fav with them targeted)
/wf fav remove <name> - remove a Wayfinder connection
/wf fav list       - list your connections
/wf flightcount    - list the flight points you have and don't have on each continent
```

A few `/wf ...check` commands print diagnostic info for quests/flight points/locations/your corpse if something doesn't seem to be showing up right.

## Install

Drop the `Wayfinder` folder into `Interface/AddOns`.
