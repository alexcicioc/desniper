DE Sniper 0.16.1 - for WoW Forever (client 1.60.1)

Finds auction house gear that is worth more disenchanted than it costs, and
buys it one key press at a time, inside the margin you set.

INSTALL
  Replace the DESniper folder in your AddOns folder (the one that holds your
  other Forever addons) and /reload. Your settings are kept.

MINIMAP BUTTON
  The disenchant icon on the edge of the minimap opens everything:
    Left-click     the sniper window at the auction house, the disenchant
                   window anywhere else
    Shift-click    the disenchant window (middle-click too)
    Right-click    the profit statistics
  Drag it around the minimap to move it. /des minimap hides or shows it.
  Its tooltip also says how many items you bought are waiting to be
  disenchanted, and how their materials have moved since.
  The windows come to the front when opened or clicked, so they can overlap.

THE WINDOW
  Scan            reads the whole auction house now (Shift-click also
                  re-prices the materials)
  Buy             buys the item shown as READY. One press buys one item.
                  When nothing is ready it rescans, or says why it did nothing.
                  A purchase is normally confirmed within a second. With no
                  answer after 3 seconds the window says so and the item is
                  read again; press Buy once it is READY. If that purchase
                  went through after all, it is still recorded, once.
  Accept / Skip   open in the list, under the item being bought. Skip,
                  while an item is up, passes on it for now. Accept shows
                  only when buying stops to ask - a price jump, an unusual
                  number of copies, a row you picked that is over your
                  limits - and buys it anyway. See "Confirmations".
  Min margin %    smallest expected profit as a percentage of the price, after
                  the AH cut. 10 means a 10s item must be worth at least 11s.
  Min profit      smallest expected profit per item, e.g. 1s, 50c, 1g 20s
  Auto refresh    keep looking by itself, every N seconds (see below)
  Arcane Salvager buy as if you disenchant at an Arcane Salvager (see
                  ARCANE SALVAGER)
  Purchases       show or hide the latest purchases under the list
  Disenchant      the disenchant window (see below)
  Statistics      profit from what your disenchants really gave (see below)
  Ignored         what you skipped or ignored, each with Undo (see IGNORED
                  AND SKIPPED ITEMS)

  Changing Min margin or Min profit takes effect at once: greyed rows that
  now pass become candidates, without a rescan.

  /des key F      binds Buy to F while the window is open (any key name works,
                  for example MOUSEWHEELDOWN). Or use a macro:
                      /click DESniperBuyButton
                  DESniperSkipButton and DESniperAcceptButton work the same way
                  whenever their button would, shown or not.

THE LIST
  Click a column header to sort by it; click again to reverse. Items you can
  buy always stay on top, and buying always takes the first one.

  The order is kept up to date while you buy. After every purchase the item
  you bought shows the price of its next listing and the list is sorted
  again, so if that next listing is dearer, whatever is now more profitable
  moves up and is bought next. The same happens when a live check or a
  quick check finds a price different from the one listed.

  Salvager    the profit when you disenchant the item at an Arcane
              Salvager. Light blue where it makes more than the Profit
              column, grey where the Salvager adds nothing (blue and epic
              items). Click its header to buy the best of those first.
  Change      how the price compares with the last one you paid for an item
              of the same kind (same disenchant results) within the hour.
              The Price column and the READY line take the same colour:
                pale yellow   up, under 1%
                orange        up 1-5%
                red           up 5% or more
                green         cheaper
              The highlight on the item up for purchase turns orange or red
              too. It is a warning only: it does not stop buying while the
              item still meets your limits.

  Status
    candidate          under your margin by its listed price, not yet checked
                       against the live listings
    ready (x3)         a live listing passes; x3 = three copies do
    below margin       worth more than it costs, but by less than Min margin.
                       Greyed, never bought by the Buy key.
    profit too small   passes the margin, but the profit is under Min profit
    check item, price jump    only with confirmations on, see "Confirmations"

  Bought, sold and skipped items leave the list. Closing the auction house
  empties it.

  Left-click a row     check it now and make it the next purchase (one
                       purchase; after it the list order decides again). If
                       it is below your margin the addon says so, and
                       Accept (it opens under the row) buys that one
                       listing anyway.
  Right-click a row    a menu: Skip for now, Ignore permanently, and the
                       window where either is undone (see below)
  Hover                materials, chances, value, margin, and why not bought
  Hover the top line   every material price behind the values, and how it
                       was taken (see MATERIAL PRICES)

IGNORED AND SKIPPED ITEMS
  Right-click any row in the list for its menu:
    Skip for now         the item leaves the list for an hour, or until a
                         listing cheaper than the one you skipped turns up.
                         The same as Skip under the item being bought, for
                         any row. Leaving the auction house keeps it;
                         /reload or /des forget clears every skip.
    Ignore permanently   the item is never listed or bought again, on any
                         visit and any character, until you undo it.

  The Ignored button (or /des ignored) opens a window with both: skipped
  items first, with the price you skipped and the minutes left, then
  ignored items, with the day you ignored them. Hover one for its tooltip.
  Undo puts it back:
  * a skipped item returns to the list at once, at the price the last scan
    found (checked live before it is bought, as always). If the auction
    house was closed since, or a scan no longer finds it, it returns with
    the next scan that does.
  * an ignored item returns with the next scan.
  /des ignore <item link or id> and /des unignore <...> still work.

LATEST PURCHASES
  Under the list: the last purchases, newest first, with the time, what you
  paid, the expected disenchant value and profit, and "vs last" - the
  difference from the purchase of the same kind just before it, coloured like
  the Change column. Scroll it with the mouse wheel; hover a line for the
  item. "by hand" marks a purchase you accepted over your limits, "Salv."
  one valued with the Arcane Salvager counted, "DE'd +5s" one you have
  disenchanted, with its real profit at today's material prices.

  Every purchase also keeps the material prices of the moment. Hover a line
  to see them next to today's; /des log prints them too. The Purchases button (or
  /des panel) hides it. /des log prints more of it in chat.

ARCANE SALVAGER
  Not every item gains from it. From disenchants of green items at a
  Salvager:
  * A stack of dust or essence can come one larger than without it, never
    two: Strange Dust 2-3 becomes 2-4, Soul Dust 1-2 becomes 1-3, Strange
    Dust 4-6 becomes 4-7. How much that adds on average is measured, armor
    and weapons apart: 0.43 of a unit on each stack from armor (+29% on a
    1-2 stack, +9% on 4-6) and 0.14 on each stack from a weapon (+9% on
    1-2): weapons' essence mostly comes single.
  * Those are the starting figures, from the author's disenchants. Once you
    have disenchanted 100 green armor items at a Salvager, armor counts by
    what yours gave instead; weapons the same, from their own 100. The
    statistics say which figure each goes by (see STATISTICS).
  * Shards never gain: every shard came alone, from greens and blues alike.
    Blue items (one shard, or a Nexus Crystal now and then) and epics make
    the same with or without it.
  * Which material you get is not changed, only how many.
  The Salvager column shows each item's profit at a Salvager, worked out
  that way; hovering a row shows the sizes (e.g. "x1-2 (1-3 at a
  Salvager)") and the value there.

  Tick Arcane Salvager to buy by it: values and limits then count it,
  values that include it show in light blue, and an item that passes your
  limits only because of it says "Salv." in its Status and on the READY
  line. Untick it when you will not be disenchanting at a Salvager.
  /des salvager on|off
  /des salvager warn on|off - the warning when its buff ends (see
  DISENCHANT WINDOW)

  How far to trust it: the armor figure comes from 626 disenchants
  (December 2026) and is good to about 0.05 of a unit. The weapon one comes
  from 49, 32 of them one kind of wand, and is good only to about 0.15.
  Disenchanting green weapons at a Salvager is what would settle it: from
  your 100th, yours counts.

DISENCHANT WINDOW (replaces Disenchantry)
  Open it with the Disenchant button or /des de. It lists what in your bags
  can be disenchanted: what you bought with DE Sniper first (with the price
  you paid, oldest purchase first), the most profitable first, then the rest.
  * Press N (or click Disenchant) to disenchant the item shown at the top.
    /des dekey F changes the key; the key only exists while the window is
    open. Autoloot makes it one press per item.
  * Left-click a row to do that one next. Right-click to keep an item: it is
    never offered again (/des keep lists them, /des unkeep <item> undoes it).
  * Soulbound items are left out unless you tick "Soulbound items too".
  * Items above your Enchanting skill go to the bottom and are skipped.
  * "At an Arcane Salvager" ticks itself while you have Boosted
    Disenchanting, the buff you get near a Salvager, and unticks when it
    ends, so every disenchant is marked right for the statistics. Tick it by
    hand only if your Salvager's buff is not recognised; it unticks itself
    once the buff shows.
  * When Boosted Disenchanting ends (you walked away, or it ran out) while
    you still have items to disenchant, a warning in the middle of the
    screen says so, with a sound while sounds are on: go back to the
    Salvager before you disenchant more. With nothing left to disenchant,
    a line in chat. A gap of a few seconds, or combat, does not count.
    /des salvager warn off turns it off.
  * When to sell (top right): what you bought, its materials then and now,
    and the hours they sell for most (see WHEN TO SELL).
  Items you buy arrive in your mailbox first; take them out to see them here.

  Every disenchant is recorded with what it gave - from this window, the
  spellbook, a macro or another addon. Each record keeps the material prices
  of that moment and is tied to the purchase it came from (the oldest one of
  that item not disenchanted yet). The window shows the last five, with what
  they are worth now and the real profit.

ITEM TOOLTIPS (like Disenchantry's)
  Every item that can be disenchanted - in your bags, at the auction house,
  in a chat link - shows what it disenchants into on its tooltip:

    Possible materials (approximate chances)
    [icon] Soul Dust                 1-2x 75% 6s 29c
    [icon] Greater Astral Essence    1-2x 20% 29s 20c
    [icon] Large Glimmering Shard       1x 5% 85s 86c

    Expected disenchant value                 19s 12c

  * Each price is one of that material, at the price the sniper uses (see
    MATERIAL PRICES). "no price" means it has not been looked up yet: open
    the auction house once.
  * The expected value is the sniper's DE value for that item: after the 5%
    AH cut, so a little lower than an addon with no fee shows. A greyed line
    (the Nexus Crystal on level 56+ blues) is a long shot left out of it;
    /des longshots on counts it. With the Arcane Salvager counted, the value
    includes its bonus and the tooltip says so.
  * The rows of the sniper and disenchant windows keep their own breakdown.
  /des tooltip off hides it; /des tooltip on brings it back.

STATISTICS
  Open with the Statistics button or /des stats. Today, 7 days, 30 days or
  all. The summary at the top is a table; hover a line for what it counts.
  Its columns: Items, Paid, Expected (what the addon expected them to be
  worth when bought), Got (what the materials they gave are worth today),
  vs avg, and Profit (got minus paid). Its lines:
  * Bought: everything bought in the period.
  * Bought and disenchanted: the ones of those you disenchanted, with the
    real profit; the line under it is the same at the prices of the day.
  * Waiting to disenchant: bought in the last 30 days, not done yet.
  * Other disenchants: items not bought with DE Sniper.
  * Arcane Salvager: the dust and essence of green items disenchanted at a
    Salvager against the tables' average (vs avg), next to what the addon
    counts for it, armor and weapons apart, with whose figure each is
    counted by: the starting one, or yours once you have 100 of that kind.
    While it is the starting one, close together means the Salvager column
    is fair for you.
  vs avg says whether your disenchants gave more or less than the tables the
  addon values items with. A few dozen disenchants are mostly luck; over
  hundreds, a kind or a material that stays far off means the table is
  wrong for WoW Forever. That is how green weapons of item level 26-30 were
  found to give Greater Magic Essence, not Greater Astral Essence. Classic
  players saw the same in 2019, for weapons of item level 21-25 too (Greater
  Magic, not Lesser Astral): green weapons of 21-30 are valued with Greater
  Magic Essence now. Under the summary: the same by kind of item and by
  material.
  Worth is the lowest AH price after the 5% cut. Deposits and the undercut
  you may need to sell are not counted, and prices are as old as your last
  visit to the auction house (the bottom line says how old).
  /des stats chat prints the summary in chat.

WHEN TO SELL
  Open it with the When to sell button (in the disenchant and statistics
  windows) or /des sell. It has two parts.
  * Bought and not disenchanted yet: the items you bought with DE Sniper
    that are in your bags, by material - how many each gives on average,
    its lowest ask on the day you bought them, today's, the change, and
    what it all fetches now. Under it, the total then and now, after the
    5% cut. Purchases from before 0.11.0 compare with the price they were
    valued at, which can be a little under that day's lowest ask.
  * Prices by hour of day: for each hour, how the lowest asks compared
    with the median of that day's hours, on average over the days you were
    at the auction house then (the last 28 days, your time; a day runs from
    06:00 to 06:00). Green sells for more, red for less. The top row is
    your materials together, each counted by what your items in hand and
    your last 30 days of disenchants give; a row per material under it
    (scroll with the wheel). Grey: fewer than 3 days at that hour so far.
    The line under it names the best and weakest hours.
  Prices by the hour are only taken while you are at the auction house,
  from this version on, so the table fills in as you play at different
  times. Hours you never play stay empty.

  The alert: at the auction house, once the materials of the items you
  hold have prices from this visit, DE Sniper tells you when those items
  are worth 10% and 50s more than when you bought them: in the middle of
  the screen, and in chat with the materials that rose and, once it knows,
  how this hour usually goes. A sound too (/des sound off silences it). At
  most once an hour, unless they rise another 10%. While the window is
  open at the auction house, those materials are looked up again every 10
  minutes, so it can tell.
  /des alert 15 1g     alert at 15% and 1g more
  /des alert off|on    turn it off or on; /des alert alone: where it stands
  /des sell chat       the same in chat

  In the auction house's Sell tab: put an enchanting material in the slot
  and the space under Create Auction says whether to sell it now and what
  to ask, with a "Use this price" button. Hover that space for the rest.
  With Auctionator, its Selling tab shows the same right of the item's
  name: what to do (for an essence worth combining or splitting, that
  first), the suggested price and "Use this price"; hover it for the rest.
  * Whether to sell now: above its usual price (a good time), below it
    (hold it if you can), or usually a few % higher at another hour (worth
    waiting). Its usual price is the median of its hourly prices of the
    last 7 days, so this gets better as you play at different times.
  * Suggested price: 1c under the cheapest listing (1s where the auction
    house takes no copper). When the very cheapest are a few units far
    under the rest, 1c under the rest instead: those sell first anyway.
    When your own listing is already in front, the same price as yours.
    With nobody else selling, its usual or last seen price. What you get
    each after the 5% cut is in the tooltip. "Use this price" puts it in
    the price box; you still choose how many and press Create Auction (or
    Post, in Auctionator).
  * In the tooltip: who sells it for how much right now, its usual price,
    its best hours. For essences, whether three lesser fetch more as one
    greater (or one greater as three lesser) shows under the price too:
    combine or split them first.
  It reads the listings Blizzard's window asks for when the item goes in:
  it sends no query of its own. What you post goes in the log.

TIMING
  The bottom line of the window shows how fast this auction house answers:
  the average query time, how long a quick check of how many items takes
  and how often, how long the last full scan took and over how many pages,
  and timeouts if any. If quick checks do not work on this client it says
  so. /des timing prints the details per kind of query.

  Now and then the auction house ignores a query: no answer at all. Asked
  one at a time, about one material in five was ignored, and the one after
  a retry usually was too, so pricing them on opening could take two
  minutes. So all the materials go in one query of the kind quick checks
  use, which was never ignored. A material missing from its answer is
  still asked on its own: again after 2 seconds if ignored, and the next
  one 2 seconds after that.

SHARING THE AUCTION HOUSE
  The auction house answers one query at a time, with a limit on how fast,
  and Blizzard's window shows the results of whatever was queried last -
  yours or the addon's. So DE Sniper gives way:
  * Closing its window (the X) stops everything at once: no scan, no
    material re-pricing, not a single query until you open it again. The
    list is kept; opening the window again checks the best item live.
    Closing the auction house clears everything.
  * When you search yourself (Blizzard's window, Auctionator, another
    addon), DE Sniper pauses: a scan that was paging through results is
    dropped, and nothing is sent until 10 seconds after the last search.
    The status line counts it down. Pressing Buy, clicking a row, Accept,
    Skip or Scan goes on at once.
  * Blizzard's Auctions tab reloading your auctions and bids (it does after
    every purchase while it is open) is not a search: no pause.
  * After the auction house opens, auto refresh waits 4 seconds before its
    first scan, and longer while the auction house loads your favorites.
  If another addon keeps searching on its own (a second sniper, say), DE
  Sniper stays paused while it does.

AUTO REFRESH
  With Auto refresh ticked the addon keeps looking while its window is open.
  It never buys by itself: a sound plays and the item waits as READY.

  Quick check, every N seconds (10 is the fastest; 10-15 keeps the list
  closest to the auction house): it asks about everything on the list -
  what is profitable, every greyed near miss - and the items in the index
  (below), 50 per query, up to 150 items.
  Full scan, every 2 minutes (/des full 120) whatever is on the list: items
  never seen before only turn up this way. If quick checks do not work on
  this client, full scans run at the quick check interval instead.

  Scans write into the list as they go: a bargain on the first page is on
  the list, and READY, seconds after the scan starts, not when it ends. An
  item a full scan no longer sees (sold) leaves the list when it finishes.
  The item you are on is never changed under you: if a scan or quick check
  sees a different price for it (cheaper, or its listing was sold), it is
  read again live in the background.

  While you press Buy, scan work goes out in the short gap right after each
  purchase, so the list keeps updating and your next press never waits
  behind it.

  The READY item is read live again every 20 seconds while it waits, and an
  item's live listings older than 20 seconds are read again before they are
  bought from. It stays READY during that re-read: the key keeps working.

  The index: every item that turns up profitable is remembered per realm,
  with a count (buying it counts double). The most frequent ones are what the
  quick check asks about, so recurring bargains are found without reading the
  whole auction house. /des hot shows it, /des hot clear empties it. Entries
  not seen for 14 days drop out.

  Note: the auction house Browse tab shows whatever was last queried, so with
  auto refresh on it will keep showing the addon's queries.

CONFIRMATIONS
  Once a Min margin or Min profit is set, whatever meets it is simply
  buyable with the Buy key: no questions.

  Only while both are 0 does buying stop to ask (Accept or Skip) in two
  cases, because then nothing else is holding it back:
    * Price jump: the next listing costs more than 25% above the price the
      list showed, or above what you last paid for that item. (/des jump 25)
    * Too good to be true: 5 or more copies of one item are under your limit.
      Accept trusts that item for good. (/des bulk 5, /des untrust <id>)

  /des confirm always   ask in those two cases even with a minimum set
  /des confirm never    never ask
  /des confirm auto     the default described above

  Without the second check, the only guard against an item that cannot be
  disenchanted is the exclusion list below; right-click a row and choose
  Ignore permanently if you meet one.

  A greyed row you click yourself (below your margin) still needs Accept:
  that is how you buy one listing that does not meet your minimum.

NEVER CANDIDATES
  Shirts, tabards, thrown weapons, and the wands that enchanters craft
  (Lesser Magic Wand up to Dreambough, Eternal and Brilliant Wand).

MATERIAL PRICES
  Everything on the list is valued from material prices, so they are kept
  current and cautious:

  * Each material is valued at its lowest asking price right now, your own
    listings included: that is the price you would have to undercut.
    (/des depth 10 values it ten units into the market instead.)
  * Nothing is bought on material prices older than 2 minutes
    (/des matrefresh 120). They are looked up again before that - after 90
    seconds, the READY item's materials first, and as soon as an item is
    armed if its are due - so a press does not have to wait for them. Buy
    only waits if they could not be looked up in time. When new prices mean
    an item no longer passes, it drops off by itself.
  * Each time you open the auction house, the first scan prices every
    material before it reads a single listing (the status line counts them
    down), so nothing is listed, let alone bought, on prices from an
    earlier visit. Later scans read the listings first and keep the
    materials behind them fresh. Shift-click on Scan prices them all again.
  * All of them are asked in one query, which answers with each one's
    lowest price - about a second for the lot. A material missing from its
    answer is looked up on its own, and so is every material with
    /des depth over 1, which needs each one's listings. /des timing says
    which way they go.
  * Answers take about a tenth of a second. A lookup with no answer after
    2 seconds is asked again at once; with none after that, or an answer
    with nothing listed, it is not a fresh price. That material is asked
    for again after 20 seconds, and Buy does not buy on its old price in
    the meantime: it says which material it is waiting for. An answer that
    does come late is still used. After three empty answers in a row a
    material counts as "not listed now" and keeps its last price.
  * The window's top line says how the prices are taken ("materials: lowest
    ask") and how old they are, in red when well past due. Hover it for
    every material behind the list: its price and how it was taken - the
    lowest ask and when, the median (with today's lowest ask), set by hand,
    through the other essence, not listed now, or no answer from the
    auction house. Hovering a row of the list notes the same next to each
    of its materials that is not simply today's lowest ask.
  * With "conservative" on (default) a sudden rise is ignored: the lower of
    today's price and the recent median is used.
  * Drops under 1% chance are not counted (/des longshots on to count them).
    That is the Nexus Crystal from level 56+ blues: one in 200, so the value
    shown is what the shards alone bring.
  * Three lesser essences count as one greater (/des convert off to disable).
  * A material with no price counts as zero; affected values show a "?".

  /des mats                       the prices in use, how each was taken and when
  /des price <material> 12s       fix a price by hand (... clear to undo)
  /des cut 5                      AH cut on what you sell

OTHER COMMANDS
  /des                 show or hide the window
  /des help            all commands
  /des settings        current settings
  /des margin 10, /des minprofit 1s, /des cap 50s, /des reserve 5g
  /des auto on|off|30, /des full 120, /des sound on|off
  /des near off        hide the greyed "below margin" rows
  /des quality green|blue|epic on|off
  /des stats           the statistics window (/des stats chat: in chat)
  /des sell            when to sell (/des sell chat: in chat)
  /des alert 10 50s    the selling alert (/des alert off)
  /des de              the disenchant window; /des dekey N sets its key
  /des minimap         show or hide the minimap button
  /des tooltip on|off  what items disenchant into, on their tooltips
  /des timing          how fast the auction house answers here
  /des keep <item>     never offer it for disenchanting (/des unkeep undoes)
  /des ignored         what you skipped or ignored, to undo it
  /des log             what was paid for each of the last 15 purchases,
                       with the change on the one before (/des log 50)
  /des panel on|off    the latest purchases under the list
  /des debug on|off    the log (see THE LOG)

THE LOG
  DE Sniper keeps a log of what it asks the auction house and what comes
  back: how long each answer took, timeouts, each material's price (in
  copper; for one looked up on its own, how many listings and units it has
  and its cheapest few), the pages a
  scan reads, what the buyer gets ready and buys, and what each disenchant
  gave. For a query or purchase that got no answer (and on each purchase's
  line) it also notes what the game client did meanwhile: queued, sent,
  answered, dropped. It shows how this auction house really behaves, and
  why a price was what it was. It is on by default and keeps the newest 6,000 to 8,000
  lines (several hours of play).
  The game writes it into WTF/Account/<your account>/SavedVariables/
  DESniper.lua when you log out or /reload: send that file along with a
  question or a problem report.
  /des debug on|off    keep the log or not
  /des debug dump      its last 30 lines in chat
  /des debug clear     empty it

GOOD TO KNOW
  * Disenchanting is random. The value shown is the long-run average, so a
    single item can come out worse; the margin applies to the average.
  * Values are after the 5% AH cut. An addon that shows value with no fee
    will show a slightly higher value and margin for the same item.
  * The game allows one purchase per key press or click, and limits how fast
    the auction house can be queried. The addon waits for both.
