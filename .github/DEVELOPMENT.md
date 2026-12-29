# Development

## Development alongside a release

Install the production addon normally as `TheArtfulDodgersLedger`. Link this checkout into the same client's `Interface\AddOns` directory as `TheArtfulDodgersLedgerDev`; the folder name must match `TheArtfulDodgersLedgerDev.toc`. For example, on Windows:

```powershell
New-Item -ItemType Junction -Path '<WoW client>\Interface\AddOns\TheArtfulDodgersLedgerDev' -Target '<repository path>'
```

If the existing production-named folder is a link to this checkout, remove that link (not the checkout) before installing the production release. Do not replace an existing real addon folder without backing it up first. Restart WoW to discover the new addon.

At character select, enable **The Artful Dodger's Ledger [DEV]** and disable the production addon for testing; reverse the selection for gameplay. If both are enabled, DEV stays inactive and reports why after login. Its TOC, chat prefix, window, and settings identify it as DEV. The dev build uses `ArtfulDodgerDevDB`, saved in `TheArtfulDodgersLedgerDev.lua`, independently of production's `ArtfulDodgerDB` and `TheArtfulDodgersLedger.lua`.

Back up production saved variables before changing installations or configuring synchronization. Sync only the production file between devices, exit WoW on one device and let synchronization finish before playing on the other. The dev database starts empty; it is not synchronized or merged with production.

## Lua linting

Install [Luacheck](https://github.com/lunarmodules/luacheck), for example with `brew install luacheck` on macOS, then run `luacheck .` from the repository root. To check a single file, pass its path instead of `.`.

The configuration uses Lua 5.1 globals and explicitly lists the WoW and addon globals used by this project. Add newly used WoW globals to `.luacheckrc` rather than disabling undefined-global warnings. Unused and shadowed `self` arguments are ignored; other unused arguments and shadowed variables are reported. Existing warnings make Luacheck exit nonzero.

Linting does not verify that an API exists on every supported client or replace in-game validation.

## Performance profiling

`/adl profile on` logs a baseline, then a sample every 5 seconds. `/adl profile off` logs a whole-run summary. `/adl profile` opens the log (latest 200 lines) in a window for copying. Nothing is saved across reloads.

- **Memory** is this addon's Lua memory. Periodic samples include garbage not yet collected. `on` and `off` force a collection first, so the final "since start" value is retained memory; close the map before `off` to check that map resources are released. It also includes the profile log itself.
- **Operation lines** are the CPU measure. They time map rebuilds and layout. "map refresh (total)" includes the haunt pin, mark pin, and haunt layout lines. It also counts refreshes that exit early, such as when pins are disabled.

Sampling has its own cost, mainly the memory scan and the forced collections. Each sample reports how long its memory scan took.

## Database migrations

When changing the saved database schema, increment `DB_VERSION` and add a function to `MIGRATIONS` in [ArtfulDodger_Database.lua](../ArtfulDodger_Database.lua), keyed by the target version. Each function receives the database from the previous version; migrations run in order, and the version advances only after each function succeeds. Make migrations safe to retry: a failed function can leave partial changes in memory. Databases newer than the running addon are rejected rather than replaced. Schemas older than version 4 are not supported.
