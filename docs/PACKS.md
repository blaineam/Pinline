# Pinline packs

Optional one-time packs. Core stays free; nothing here is consumable, timed, ad-funded or pay-to-win.
Template: Tilebreak `game-packs`; Player Won via `_shared/MillerSuite`.

## Products (non-consumable, $1.99, family shareable)

| Pack | Product id | Kind | Contents |
|---|---|---|---|
| Bow Finishes | `com.blainemiller.pinline.pack.finishes` | gear | Walnut, Carbon, Gold, Teal, Copper riser finishes |
| Vanes | `...pack.vanes` | gear | Orange, Teal, Pink, Gold, Cyan vane colours |
| Distance Ladder | `...pack.ladder` | range | 18 to 50 m in nine rungs, calm |
| Crosswind Course | `...pack.crosswind` | range | 30 m, wind swinging both ways, building |
| Nightfall | `...pack.nightfall` | range | forest at night, four distances |
| 3D Trail | `...pack.trail` | range | foam animals; adult-verified only |

Free forever (unchanged): 4 scenes, Olympic + 3D Animals modes, vanes white/amber/green/red/blue/purple, the bow following the vanes, every leaderboard.

## Access (`PinlineCore/Packs`, pure and unit-tested)

`unlocked = bundleActive (Player Won) || owned || freeClaim`.

- **Free pick:** `FreeClaimLedger` over keychain + iCloud key-value store; once, never changed, not wasted on an owned pack, self-healing across stores.
- **Grandfathering:** `AppTransaction.originalAppVersion < PackAccess.firstPaidBuild` is recorded (`PackStore.isLegacyBuyer`) but unlocks no pack: every existing feature stays free, every new pack costs everyone. **Set `firstPaidBuild` = highest ASC build + 1 before release.**
- **Multiplayer:** only the creator is checked (`PackAccess.canStartMatch`, in `GameSession.effectiveRange`/`rangeForNewMatch`). `Match.rangePack` travels with the match; joiners and incoming iMessage/Game Center/friend matches are never gated. Unknown slugs fall back to the random range.
- **Leaderboards:** a range match has `countsForGlobalBoards == false`: no Game Center, no cumulative stats; local best per pack and format (`GameSession.rangeBests`).
- **Animals:** `3D Trail` follows the existing adult gate (`ContentGate.sanitizedRange`, `isMatchPlayable`).
- **Gear fallback:** a locked saved vane/finish falls back (white / match vanes) without overwriting the choice (`GearCatalog`). `PackUnlockCache` (UserDefaults) lets match creation and the iMessage extension read the set without StoreKit. Random opponent colours are always free ones.

## App layer

`Pinline/Store`: `PackStore` (StoreKit 2, offline cache, `Transaction.updates`, refresh on foreground), `PlayerWonBridge` (MillerSuite `SuiteAccess`, bundled Apple Root CA G3, keychain group `8ZVSPZYSVF.com.blainemiller.suite`), `FreeClaimStorages`. UI: `UI/Store/PackSheet.swift`, range chips in `MainMenuView`, gear rows and a Packs row in `SettingsView`. Support note (`SuiteCopy.supportNote`) is in all 9 locales. Local StoreKit config: `Pinline.storekit` (packs only; Player Won products come from ASC).

## Adding a pack

Append a `PackID` case, a `RangeCatalog`/`GearCatalog` definition, a title/detail/symbol in `PackSheet.swift`, strings in the 9 locales, a `.storekit` product, an ASC product via `create-iap.mjs`. The validator test (`RangeCatalogTests`) checks distances, wind and animal flags.

## Testing

`core` (PackTests), `unit-ios` (PackStoreTests, FletchingColorTests), `ui-iphone`/`ui-ipad` (PackUITests, hermetic mode runs unlocked, `-PinlineUITestFree 1` shows the free app), `l10n`.

## Release checklist (not done in this branch)

IAP creation, `firstPaidBuild`, iCloud key-value capability on the App ID, suite subscription products in ASC, store copy labelling paid features (2.3.2), then rocket submit + `rocket price pinline free` together. CloudKit sharing of the Player Won entitlement is not wired (needs the shared container entitlement); keychain-group sharing is.
