# The Artful Dodger's Ledger

The Artful Dodger's Ledger is a World of Warcraft addon for Rogues. It keeps an account of pilfered goods, then organizes the take into in-game reports and tables with a bit of the rogue's own voice.

## Features

- Records pickpocket attempts, copper, and items, with creature, difficulty, and location statistics.
- Shows possible take as icons sorted by item rarity and drop rate; hover for quantities and rates.
- Shows observed locations for each good; click to open the map, or hover for up to three marks ranked by their best overall drop rates by difficulty, across all locations. Mark-to-location links are recorded from new lifts.
- Search table tabs by displayed text, item names, or recorded locations. Matching text and item icons are highlighted, and expandable rows with matching contents are marked. Search follows you between table tabs, but other tooltip details are not searched.
- In Marks and The Take, combine text with filters like `class:rare elite` or `diff:heroic`; classification words can be reversed or joined. Use `class:unknown`, `diff:unknown`, or `diff:world` for unclassified marks, missing difficulty, or the open world. Filtered totals cover matching identified marks or recent jobs; ordinary text searches retain the unfiltered totals.
- Calculates each good's Odds from recorded lifts of NPCs that have dropped it, across difficulties; anonymous lifts are excluded from the rate.
- Shows pickpocket status, estimated refresh timers, and optional loot summaries in unit tooltips.
- Adds optional badges to target frames and nameplates, with configurable placement and size.
- Displays optional pickpocket and in-world lockbox statistics on the world map. Click a Haunts row or a Goods or Lockboxes location to open its map and highlight its pin when map statistics are enabled.
- Tracks inventory lockboxes and junkboxes, plus in-world lockboxes opened with Pick Lock. In-world boxes with the same name are grouped in the ledger; an optional movable button opens inventory boxes.
- Records locations for newly opened in-world lockboxes, combining boxes by name and area. Pins show the average player position; inventory box locations are not tracked.
- Keeps persistent history and a separate summary for the current play session.
- Keeps the latest 10,000 jobs in The Take, with sortable columns and totals for those jobs; the chronicle shows the latest 15.
- Select jobs in The Take with clicks, Ctrl-click, or Shift-click to delete them or resolve suggested marks in bulk. Deletion removes their recorded contributions from statistics when the necessary details are available; older records may only be partially corrected, with a warning.
- Builds a heist chronicle in the report from lifetime records and current-session totals, including the most profitable marks, busiest haunts, and common finds when available.
- Where unit identity is restricted, target-specific indicators are omitted; loot attribution is best-effort and may require review.

## Install

Download the ZIP from a release and extract it into the AddOns directory for your WoW client, for example:

```text
World of Warcraft/_retail_/Interface/AddOns/
```

The extracted folder should be named `TheArtfulDodgersLedger` and contain `TheArtfulDodgersLedger.toc`. Restart the game or enable the addon from the character-select AddOns menu. The addon only activates for Rogue characters; supported client versions are listed in the TOC.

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

Display options are available under **Settings > AddOns > The Artful Dodger's Ledger**.

Badge placement can be adjusted in the display options, including when using EllesmereUI target frames and nameplates.

## Mark census

The addon remembers which NPCs have pockets. An optional display setting marks unknown hostile NPCs as possible marks; it is off by default.

## License

The original addon code is licensed under the MIT License; see [LICENSE](LICENSE). Addon distribution must also comply with [Blizzard's UI Add-On Development Policy](https://us.forums.blizzard.com/en/wow/t/ui-add-on-development-policy/24534), including its requirement that addons be distributed free of charge. The license does not grant rights to Blizzard trademarks or game assets.