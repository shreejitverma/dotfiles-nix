---
name: ismet
description: Get market data, trading calendars, and reference data through ismet, the owner's typed async Python market interface - quotes, order books, historical bars, venue open/close and holiday sessions, settlement dates, and its order journal and kill switch. Use when a task needs a live or historical price, OHLC bars, whether an exchange is open, a trading or settlement calendar (NYSE, NSE, LSE, ...), a MIC venue code, or work on code that calls ismet; also before anything that touches an ismet order journal or kill switch.
---

# ismet

ismet (`~/github/ismet`, the owner's own repo) is one typed, async interface to market data, trading calendars, reference data, and orders.
It is installed as an editable uv tool from that clone (`~/.local/bin/ismet`), so the daily fleet sync's pull is live at once; never `pip install ismet` into another environment to use the CLI.
It is **alpha**: the order path has never been tested against a real broker's order entry.
`~/github/ismet/README.md` and `docs/GAP_MATRIX.md` state what is built and what is proven; read them before relying on a capability.

## 0. Check the installation

```sh
ismet doctor       # configuration, extras, calendar data horizons (no secret values shown)
ismet providers    # installed providers; `ismet providers <name>` for its venues and capabilities
```

Providers are chosen by `ISMET_PROVIDERS` (or the config file): `coinbase` and `binance` serve public spot data with no account, and `mock` is deterministic.
Symbols are `SYMBOL@MIC`, for example `BTC-USD@ZCBS` (Coinbase) or a stock at `XNYS`.

## 1. Read-only commands, run whenever they help

```sh
ISMET_PROVIDERS=coinbase ismet quote BTC-USD@ZCBS
ISMET_PROVIDERS=coinbase ismet book BTC-USD@ZCBS --depth 5
ISMET_PROVIDERS=coinbase ismet bars BTC-USD@ZCBS --interval 1h --start 2026-12-01
ismet calendar                     # list venues
ismet calendar XNYS --on 2026-11-27  # one session (early close, holiday)
ismet calendar XNSE --next-open
ismet journal verify PATH          # check an order journal's hash chain (also: orders, export)
ismet kill status --journal PATH   # read the kill switch in a journal
```

In Python, prefer the library over shelling out: `IsmetClient` (async) or `IsmetSyncClient` (blocking, notebooks), and `get_calendar("XNYS")` for sessions, `is_open`, and `settlement_date`.
Dataframes need the `pandas` or `polars` extra; without it `to_pandas()` raises `ConfigError`, so add the extra to the project that needs it rather than to the tool.

## 2. Safety rules

- Never place, amend, or cancel an order, and never point ismet at a live venue or broker account, unless the user asked for exactly that in this session; use `mock` or the simulated venue (`ismet.testing.simvenue`, venue `ZSIM`) for anything that exercises the order path.
- `ismet kill engage|release` and `ismet position adjust` change journal state: run them only on the user's explicit instruction, naming the journal.
- Never print, log, or commit credentials (`ISMET_*_API_KEY`, `SECRET`, `TOKEN`, `PASSWORD`, `PASSPHRASE`); `ismet doctor` reports what is configured without values.
  Exception causes can carry URLs with query authentication, so never paste a raw exception chain into a shared log or issue.
- A price is only as good as its flags: report `book_state`, the quote's `flags`, and a trade's `quality` alongside any number you hand on, and say when data is stale or simulated.

## 3. Calendar horizon

Every venue's bundled data ends somewhere, and some end within weeks: `ismet doctor` warns 90 days ahead, and `ismet calendar VENUE` (its `data_covers` line) or a calendar's `last_date` gives the exact end.
Read it from the installed ismet rather than from memory, because releases move it (a release can bundle an exchange's newly published holiday list, and `ismet/calendars/data/extensions.json` holds those).
Past a venue's end, sessions are not known until a release extends it or it is extended from the exchange's holiday circular with `extended_through` (`docs/OPERATIONS.md`): never treat such a date as an ordinary trading day, and say the calendar does not cover it.
