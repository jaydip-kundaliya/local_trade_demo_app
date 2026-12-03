# Market display and Fund sheet fix
Baseline: Market Continuity Full + Fund Sheet Fix. Overlay this patch at project root.
- Dashboard and Watchlist use one LiveMarketIndices widget and the existing shared manager's recent prices. Core UI now declares existing core_data and get_it dependencies (no new external dependency versions). Individual Watchlist mini charts share the same painter.
- Minimum sparkline range is four instrument ticks plus 20% padding, rather than 0.5% of nominal price. Real unchanged quotes remain flat; no fabricated samples. The manager retains 60 samples, restores observed minute closes, and is not modified here.
- Public quote values, OHLC, indicators, market depth, option chain, related instruments and order-ticket LTP stay visible. Personal holdings, balances, reports, actual trade markers and financial actions remain subject to existing privacy controls. Hypothetical strategy payoff remains masked in privacy mode; public unit premiums remain visible.
- Fund modal explicitly uses black54 barrier and a background tap target behind the draggable content. Single handle and prior snap points preserved.
- Verification: archive integrity, changed-file comparison, source inspection. Flutter/Dart SDK unavailable; added tests not run. Run flutter pub get, dart format, flutter analyze, flutter test; verify modal tap/drag on device in both themes.
