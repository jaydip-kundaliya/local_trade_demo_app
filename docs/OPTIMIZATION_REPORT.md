# 021 Trade — Optimization patch 1

Baseline: `new_code (1).zip`. This is a partial implementation of the approved 20-task roadmap, not a completed or runtime-certified optimization release.

| Task | Status | Changes / remaining work |
|---|---|---|
| 1 Formatting | Pending SDK | Dart ^3.14 constraint retained; PowerShell formatter/check runner supplied. No official formatter run. |
| 2 Decomposition | Partial | Chart painters, frame, header, comparison picker; fund sections; Watchlist quote and painter; startup gate split. Remaining large classes need dedicated refactoring. |
| 3 Architecture | Partial | Preserve library privacy using Dart parts and keep existing package boundaries. Domain/data separation audit pending. |
| 4 BLoC | Partial | Watchlist quote selectors and fund stats value-record selector. Other features pending. |
| 5 Rebuild isolation | Partial | Watchlist structure skips unrelated ticks when live sorting, charts and alerts are inactive and direction summary is unchanged. Other modes remain conservative. |
| 6 State/events | Partial | Search ignores repeated query, avoids late lease acquisition on close, reports stream errors. Debouncing and broad event audit pending. |
| 7 Lifecycle | Partial | Search closure guard and lease close in finally. Full lifecycle audit pending. |
| 8 Native streamer | Partial | Dart manager skips empty native calls and reports stream/queue failures. Native Kotlin/Swift unchanged; reconnection and subscription reconciliation pending. |
| 9 Charts | Partial | Painter extraction and comparison repaint equality. Incremental indicator and crosshair work pending. |
| 10 Lists | Partial | Lazy comparison-picker list. Other large lists pending. |
| 11 Errors | Partial | Shared AppErrorReporter and targeted boundary logging; typed failure contracts and full mapping pending. |
| 12 Global errors | Partial | FlutterError, PlatformDispatcher, BlocObserver and bootstrap error UI; financial recovery remains blocking. Deduplication and rendering fallback pending. |
| 13 Logging | Partial | Local structured operation/type/stack diagnostics without exception message or raw payload. Rate limiting and wider adoption pending. |
| 14 UI states | Partial | Safe search failure message and startup fallback; other screens unchanged. |
| 15 Database | Partial | Observed chart history write failures reported. No schema or financial transaction changes; profiling/index review pending. |
| 16 DI/navigation | Pending | Existing registrations and routes unchanged; ownership audit pending. |
| 17 Startup | Partial | Extracted financial startup gate and added bootstrap error handling; no startup speed claim. |
| 18 Rendering/memory | Partial | Comparison and sparkline repaint equality; lifecycle audit pending. |
| 19 Lints/docs | Partial | Added lifecycle/context lint rules to root inherited configuration; verification script and documentation. Packages without inherited config remain to be reviewed. |
| 20 Testing | Partial | Quote equality test added; source/archive integrity checks only. Flutter tests and profiling not run. |

## Deliberate constraints
- No dependency upgrades, native platform changes, database migrations, order formula changes or application identifier changes.
- Dart parts were selected to preserve private widget/painter symbols and existing imports while splitting source files; these are not independent Dart libraries.
- Watchlist retains broader builds for live sorting, charts and alerts. Sign changes legitimately rebuild the aggregate summary. This is not a guarantee that every unrelated widget never rebuilds.
- Existing financial engine background operations retain original catch/recovery behavior, with diagnostics added; no new financial recovery policy is implied.
- Existing native subscription state is still not transactionally reconciled if platform operations fail. Do not consider reconnect behavior fixed.
- AppErrorReporter is local only; no external telemetry or third-party dependency. Stack traces can include implementation paths; avoid adding user data to operation names.

## Verification
No Dart/Flutter/FVM executable was available in the patch environment. Do not treat the ZIP as a verified build. Run on Windows with the project-compatible Flutter/Dart SDK:

```powershell
powershell -ExecutionPolicy Bypass -File tool/verify_optimization.ps1 -UseFvm -Format
```

The script formats non-generated lib/test/integration_test Dart files and checks dependencies, analysis and tests in root and each package. It stops on the first failure. Generated files remain unchanged. Run package generators separately if needed. Inspect lint findings rather than suppressing them wholesale.

Device checks: compare Watchlist row rebuilds with DevTools track widget builds; exercise live sorting, alerts, grouping, sparklines and navigation. Verify chart comparisons and crosshair, startup success and recovery retry, search navigation while loading, native stream interruption, order submission and ledger integrity. Collect profile-mode before/after frame timings, CPU, memory and startup metrics on the same physical device and dataset. No performance measurements have been collected.

## Static checks performed
- All original files retained; manifests, lockfiles and native sources byte-identical.
- Relative Dart part files exist and new part ownership matches.
- ZIP integrity checked after creation. These checks do not establish Dart syntax or runtime correctness.

## Changed/new files
- `analysis_options.yaml`
- `docs/OPTIMIZATION_REPORT.md`
- `lib/app/startup/financial_startup_gate.dart`
- `lib/main.dart`
- `packages/features/fund/lib/src/fund_details/presentation/widgets/chart/candlestick_painter.dart`
- `packages/features/fund/lib/src/fund_details/presentation/widgets/chart/chart_comparison_picker.dart`
- `packages/features/fund/lib/src/fund_details/presentation/widgets/chart/chart_ohlc_header.dart`
- `packages/features/fund/lib/src/fund_details/presentation/widgets/chart/chart_paint_frame.dart`
- `packages/features/fund/lib/src/fund_details/presentation/widgets/chart/comparison_painter.dart`
- `packages/features/fund/lib/src/fund_details/presentation/widgets/chart/fund_live_chart.dart`
- `packages/features/fund/lib/src/fund_details/presentation/widgets/fund_instrument_header.dart`
- `packages/features/fund/lib/src/fund_details/presentation/widgets/fund_market_depth_widgets.dart`
- `packages/features/fund/lib/src/fund_details/presentation/widgets/fund_sections.dart`
- `packages/features/fund/lib/src/fund_details/presentation/widgets/fund_supporting_sections.dart`
- `packages/features/orders/lib/src/order_placement/presentation/bloc/order_placement_bloc.dart`
- `packages/features/search/lib/src/fund_search/presentation/bloc/search_bloc.dart`
- `packages/features/watchlist/lib/src/root/presentation/widgets/watchlist_content.dart`
- `packages/features/watchlist/lib/src/root/presentation/widgets/watchlist_live_quote.dart`
- `packages/features/watchlist/lib/src/root/presentation/widgets/watchlist_sparkline.dart`
- `packages/foundation/core_data/lib/core_data.dart`
- `packages/foundation/core_data/lib/src/error/app_error_reporter.dart`
- `packages/foundation/core_data/lib/src/live_price/stream/live_price_stream_manager.dart`
- `packages/foundation/core_data/lib/src/order_execution/order_execution_engine.dart`
- `packages/foundation/core_data/lib/src/trading/api/observed_chart_history.dart`
- `test/optimization_quote_test.dart`
- `tool/verify_optimization.ps1`
