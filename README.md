# DE Sniper

A World of Warcraft addon for **WoW Forever** (client 1.60.1, interface 16001).
It finds auction house gear that is worth more disenchanted than it costs,
buys it one key press at a time inside the limits you set, disenchants it,
and keeps track of what that really earned.

- **Sniper window** at the auction house: every candidate valued from live
  enchanting material prices (after the 5% AH cut), all priced in one
  query first on every visit, with how each price was taken one hover away; minimum
  margin, minimum profit and price cap, most profitable first, a live check
  before every purchase, colours when a price climbs, Accept and Skip under
  the item being bought (only when they apply), a right-click menu on every
  row to skip an item for now or ignore it permanently (and a window to undo
  either), the latest purchases. A Salvager column shows each item's profit
  when disenchanted at an Arcane Salvager, which adds to the dust and
  essence of green items only: each stack can come one larger, by how much
  on average measured for armor and weapons apart, and by your own
  disenchants there once you have 100 of a kind.
- **Auto refresh**: quick checks of everything on the list, background full
  scans whose pages update the list as they arrive, material prices
  refreshed before they go stale, and a line showing how fast the auction
  house answers.
- **Disenchant window**: one key per item for what is in your bags (bought
  items first), and a record of what every disenchant gave, however it was
  cast. It sees the Arcane Salvager's buff (Boosted Disenchanting) by
  itself, and warns when the buff ends while there is still something to
  disenchant.
- **Statistics**: real profit from what the disenchants gave against what
  was paid, per kind of item and per material, and a measured Arcane
  Salvager bonus. The disenchant tables are Classic's, corrected where real
  results differ from the usual tables (green weapons of item level 21-30
  give Greater Magic Essence, not Astral).
- **When to sell**: what you bought and have not disenchanted, its
  materials' lowest asks then and now, an alert at the auction house when
  they are up, and which hours of the day your materials sell for most. In
  the auction house's Sell tab (and Auctionator's Selling tab), for the
  material being sold: whether to sell now, a suggested price (one click
  puts it in the price box), and whether three lesser essences fetch more
  as one greater; the listings, usual price and best hours on hover.
- **Item tooltips**: what any item disenchants into, each material with its
  chance, quantity and price, and the expected value, like Disenchantry's.
- **A log** of what the auction house answers (timings, timeouts and what
  the client did with a query that got no answer, each material's price)
  and what the addon did, kept in the saved variables to look at
  afterwards.
- **Minimap button** to open all of it.

The in-game guide is [DESniper/README.txt](DESniper/README.txt).

## Install

Copy the `DESniper` folder into your WoW Forever `Interface/AddOns` folder
(or unzip a release zip there) and `/reload`. Settings are kept between
versions.

## Development

Requires Python 3 and [lupa](https://pypi.org/project/lupa/) (Lua 5.1).

```sh
pip install -r requirements-dev.txt
python3 tests/run.py        # scenario tests against a simulated client
python3 tests/measure.py    # freshness, query and CPU measurements
python3 tools/package.py    # builds dist/DESniper-<version>.zip
```

| Path | What it is |
|---|---|
| `DESniper/` | the addon |
| `tests/mock.lua` | a stand-in for the WoW client: frames, events, timers, item info, an auction house with a throttle, bags, spells and loot |
| `tests/run.lua`, `tests/run.py` | scenario tests; the runner also lists reads of undefined globals |
| `tests/measure.lua`, `tests/measure.py` | timings in the simulated auction house |
| `tools/package.py` | the release zip |
