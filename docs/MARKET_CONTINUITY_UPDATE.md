# Market continuity and manual session update

Baseline: Optimization Patch 1 full project. Apply replacement ZIP to that baseline; full ZIP includes Patch 1.

- Regenerated all 78 minute histories using a bounded stochastic bridge; daily anchors and daily OHLCV remain unchanged. Native Android/iOS price changes now use persistent short-lived directional regimes and smaller tick caps, subject to minimum tick size and circuit constraints.
- SQLite chart cache schema version 2 adds latest quotes (LTP, prior LTP, previous close, timestamp) and market settings. Existing observed bars retained. Accepted ticks are persisted asynchronously in batches; restored quotes retain their original timestamps and are used as validated native subscription seeds. Recent minute closes are restored for sparklines. Restored quotes are display-only for normal immediate/stream execution until a fresh native tick.
- Dashboard session chip and Profile > Trading & App > Market session share Automatic, Open, Closed modes. Selection persists locally. Manual open allows simulated quotes outside regular hours; manual close stops the shared feed and ordinary order matching. Existing expiry, intraday cutoff, bulk-exit and other regular-session financial safety rules remain unchanged. Automatic uses existing IST calendar (including configured holidays). No real-market API.
- Dashboard and Watchlist price sparklines have minimum scale and padding; fund chart and comparison chart scale padded. No fictional two-point Dashboard trend on clean installation: history appears as observations accumulate. Price changes are not hidden by artificial interpolation in UI.
- Startup recovery screen uses saved theme and black background with readable text in dark mode; financial verification is retained.

## Verification
- Existing Python fixture validator passed 78 histories, 28,607 daily and 468,000 minute candles; 1,248 daily sessions reconciled; indicator/reference tests passed.
- Existing observed-history SQLite regression and new latest quote SQL reference checks passed.
- Added Dart manual session test, not executed. Dart/Flutter unavailable; formatting, analyzer, native builds, device tests and profiling not executed.

## Limits
- Background writes are asynchronous while app runs; native feed pauses when app is backgrounded. No OS background service and no ticks generated when terminated. Last in-flight batch may be lost on abrupt process termination. Existing v1 candle data is retained but quote restoration begins with new v2 observations; no fabricated quote timestamp or missing OHLC data.
- Restores quote fields and observed OHLCV, not complete transient market-depth, OI, IV, or native random-state snapshots. Existing catalogue reference close and expiry rules remain authoritative. Manual mode does not override contract expiry or intraday cutoff. Real discontinuities and deliberate gaps remain possible; scale padding is not a guarantee against every rescale. No visual smoothing of executable prices.
- Apply while app is stopped, do not uninstall or clear storage. Verify both platforms and themes, session switch, restarts, chart periods, and order/ledger consistency before release.
