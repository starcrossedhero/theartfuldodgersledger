# The Artful Dodger's Ledger

The Artful Dodger's Ledger is a World of Warcraft addon for Rogues. It keeps an account of pilfered goods, then organizes the take into in-game reports and tables with a bit of the rogue's own voice.

## Features

- Records pickpocket attempts, copper, and items, with creature, difficulty, and location statistics.
- Shows pickpocket status, estimated refresh timers, and optional loot summaries in unit tooltips.
- Adds optional badges to target frames and nameplates, with configurable placement and size.
- Displays pickpocket statistics on the world map.
- Tracks lockbox and junkbox openings and provides an optional movable opener button.
- Keeps persistent history and a separate summary for the current play session.
- Builds a heist chronicle in the report from lifetime records and current-session totals, including the most profitable marks, busiest haunts, and common finds when available.
- Where unit identity is restricted, target-specific indicators are omitted; eligible loot is recorded anonymously on a best-effort basis.

## Install

Download the ZIP from a release and extract it into the Retail AddOns directory:
Download the ZIP from a release and extract it into the AddOns directory for your WoW client, for example:
The addon only activates for Rogue characters. Supported client versions are listed in the TOC.

```text
World of Warcraft/_retail_/Interface/AddOns/
```

The extracted folder should be named `TheArtfulDodgersLedger` and contain `TheArtfulDodgersLedger.toc`. Restart the game or enable the addon from the character-select AddOns menu.

## Development alongside a release

Install the production addon normally as `TheArtfulDodgersLedger`. Link this checkout into the same client's `Interface\AddOns` directory as `TheArtfulDodgersLedgerDev`; the folder name must match `TheArtfulDodgersLedgerDev.toc`. For example, on Windows:

```powershell
New-Item -ItemType Junction -Path '<WoW client>\Interface\AddOns\TheArtfulDodgersLedgerDev' -Target '<repository path>'
```

If the existing production-named folder is a link to this checkout, remove that link (not the checkout) before installing the production release. Do not replace an existing real addon folder without backing it up first. Restart WoW to discover the new addon.

At character select, enable **The Artful Dodger's Ledger [DEV]** and disable the production addon for testing; reverse the selection for gameplay. If both are enabled, DEV stays inactive and reports why after login. Its TOC, chat prefix, window, and settings identify it as DEV. The dev build uses `ArtfulDodgerDevDB`, saved in `TheArtfulDodgersLedgerDev.lua`, independently of production's `ArtfulDodgerDB` and `TheArtfulDodgersLedger.lua`.

Back up production saved variables before changing installations or configuring synchronization. Sync only the production file between devices, exit WoW on one device and let synchronization finish before playing on the other. The dev database starts empty; it is not synchronized or merged with production.

## Commands

| Command | Description |
| --- | --- |
| `/adl help` | Show available commands. |
| `/adl history` | Print lifetime totals and open the addon window. |
| `/adl session` | Print current-session totals. |
| `/adl toggle` | Open or close the addon window. |
| `/adl debug` | Toggle debug logging; use `/adl debug on` or `/adl debug off` to set it explicitly. |
| `/adl inspect on` | Open a scrollable capture window and record every hovered unit. Use `/adl inspect off` or **Exit Inspect** to stop. |
| `/adl reset session` | Reset current-session statistics. |
| `/adl reset history` | Clear all recorded history and reset the session. |

The main window can also be opened or closed from **The Artful Dodger's Ledger** entry in the AddOn Compartment or from its optional minimap button.

The ledger uses a dark leather-and-brass treatment with highlighted tabs and sort columns. Tables expand with the window and can be scrolled horizontally when needed. Possible Take shows the three most common drops; use the plus button to see the rest. Its Chronicle remains selectable as plain text for copying.

Display options are available under **Settings > AddOns > The Artful Dodger's Ledger**. The addon only activates for Rogue characters; supported client versions are listed in the TOC.

Badge positions default to Auto for new installations. Auto follows known default UI elements and falls back to the frame when those elements are unavailable. Existing position settings are preserved, and Auto can be selected in the display options.

EllesmereUI target frames and nameplates are supported; use the badge position and offset settings to adjust their placement.

## Mark census

The addon includes a default seed list of NPCs known to have pockets, but treats the data it records itself as the source of truth.
An optional display setting marks unknown hostile NPCs of all creature types as possible marks; it is off by default.

## License

The original addon code is licensed under the MIT License; see [LICENSE](LICENSE). Addon distribution must also comply with [Blizzard's UI Add-On Development Policy](https://us.forums.blizzard.com/en/wow/t/ui-add-on-development-policy/24534), including its requirement that addons be distributed free of charge. The license does not grant rights to Blizzard trademarks or game assets.