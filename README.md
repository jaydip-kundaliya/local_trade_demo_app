# 📈 021 Trade — Local Trade Demo App

**An offline-first, multi-package Flutter paper-trading application with simulated Indian equity and F&O markets, native live-price generation, order execution, portfolio tracking, virtual funds, and trading analytics.**

**Project/package:** `local_trade_demo_app` · **App version:** `1.0.0+1` · **Platforms:** Android and iOS · **Currency:** INR (₹)

> [!IMPORTANT]
> **Educational simulation only.** Every quote, index, candle, depth level, company disclosure, order, account balance, bank entry, fee, and report is simulated or fictional. This application does **not** connect to NSE/BSE, a broker, a real bank, or a live trading API. Do not use its figures for financial decisions. No real money or securities are traded.

> [!NOTE]
> **Documentation baseline — 3 December 2026.** This README documents functionality present in the inspected `local_trade_demo_app-master.zip` source. Runtime builds and device tests were not performed during this documentation review.

## 📚 Contents

- [✨ Overview](#-overview)
- [🧰 Project tech stack & versions](#-project-tech-stack--versions)
- [🚀 Quick start — run the project](#-quick-start--run-the-project)
- [🧩 Complete feature and functionality catalogue](#-complete-feature-and-functionality-catalogue)
  - [01 · Foundation and project setup](#01--foundation-and-project-setup)
  - [02 · Native simulated market streamer](#02--native-simulated-market-streamer)
  - [03 · Pulse themes and shared UI](#03--pulse-themes-and-shared-ui)
  - [04 · Dashboard](#04--dashboard)
  - [05 · Navigation and application shell](#05--navigation-and-application-shell)
  - [06 · Watchlists](#06--watchlists)
  - [07 · Profile, settings and security](#07--profile-settings-and-security)
  - [08 · Instrument search](#08--instrument-search)
  - [09 · Instrument and fund details](#09--instrument-and-fund-details)
  - [10 · Financial ledger and execution engine](#10--financial-ledger-and-execution-engine)
  - [11 · Buy, sell and basket orders](#11--buy-sell-and-basket-orders)
  - [12 · Order book and trade book](#12--order-book-and-trade-book)
  - [13 · Portfolio and positions](#13--portfolio-and-positions)
  - [14 · Virtual wallet and account funds](#14--virtual-wallet-and-account-funds)
  - [15 · Advanced market charts](#15--advanced-market-charts)
  - [16 · Futures-and-options analytics](#16--futures-and-options-analytics)
  - [17 · Reports and trading analytics](#17--reports-and-trading-analytics)
- [🏗️ Architecture and packages](#-architecture-and-packages)
- [🧪 Mock market data](#-mock-market-data)
- [💾 Data storage and consistency](#-data-storage-and-consistency)
- [🛠️ Getting started](#-getting-started)
- [🧪 Verification and tests](#-verification-and-tests)
- [🔐 Privacy and safety](#-privacy-and-safety)
- [🤝 Contributing and references](#-contributing-and-references)

## ✨ Overview

021 Trade is a **local, fully simulated trading environment** for exploring quotes, charts, watchlists, orders, a paper portfolio, and account reporting. It combines a shared Dart market-data pipeline with **native Kotlin and Swift ticker implementations** and a locally persisted financial state. It is a demo trading application, **not** a mutual-fund investment platform; the code uses “fund” as a generic name for an instrument/details feature.

| Area | Implementation in this repository |
|---|---|
| 📱 Experience | Flutter app, five primary tabs, modal/full-page instrument details, cross-feature navigation |
| 📊 Instruments | Equities, equity futures, and equity options; NSE/BSE equity listings where bundled |
| ⚡ Price feed | Simulated native Kotlin/Swift ticks, roughly one batch per second while active |
| 📉 Market intelligence | Market indices, heat map, screeners, live five-level depth, charting, option chain |
| 🧾 Paper execution | Cash-funded long-only fills, pending/partial orders, simulated fees, local order history |
| 💼 Account | Product-aware long inventory, virtual wallet, fictional banks, committed cash audit |
| 🔒 Personalization | Pulse Light/Dark themes, privacy masking, PIN/biometrics, preferences, alerts |
| 📈 Analytics | Position/closed-cycle statistics, trading journal, P&L calendar, CSV exports |
| ☁️ Backend | **None required** for these workflows; no broker auth, remote account, or real-time exchange API |

### Primary navigation

| Bottom tab | What it opens | Principal follow-on destinations |
|---|---|---|
| 🏠 **Dashboard** | Market overview and personalized dashboard | Search, Fund Details, Orders, Funds, Portfolio |
| ⭐ **Watchlist** | Saved instrument lists and live monitoring | Search/Add Instruments, Fund Details, Buy/Sell |
| 🧾 **Orders** | Open/closed orders and executed trades | Order Details, Modify/Cancel, Reorder, New Order |
| 💼 **Portfolio** | Holdings, positions, closed cycles and analytics | Position Details, Bulk Exit, Buy/Sell, Reports |
| 👤 **Profile** | Account, preferences, app security and support | Virtual Funds, Reports, Licence, App Lock |

**Global routes beyond the tabs:** `/order-entry`, `/search`, `/fund-details`, `/related-instruments`, `/account-funds`, `/reports`, and `/licence`. Route declarations live in [`lib/app/router/app_router.dart`](lib/app/router/app_router.dart).

## 🧰 Project tech stack & versions

| Technology | Version |
|---|---|
| Flutter | Stable · `>=3.47.0` lockfile minimum |
| Dart | `^3.14.0` |
| Kotlin | `2.4.20` |
| Java / JVM target | `17` |
| Swift | `5.0` |

## 🚀 Quick start — run the project

Extract the ZIP and open a terminal in the project root (the directory containing `pubspec.yaml`). Start an Android emulator or connect a device. For iOS, use macOS with Xcode and an available simulator/device.

```bash
flutter --version
flutter doctor
flutter pub get
flutter devices
flutter run
```

**Using FVM** (if a compatible Flutter SDK is already configured):

```bash
fvm flutter --version
fvm flutter doctor
fvm flutter pub get
fvm flutter devices
fvm flutter run
```

For a specific device, use `flutter run -d <device-id>` (or `fvm flutter run -d <device-id>`). Generated code is included; regeneration is not required for a normal first run. No backend credentials or API keys are needed. See [Getting started](#-getting-started) below for full setup and code-generation instructions.

## 🧩 Complete feature and functionality catalogue

The following tables summarize the application’s existing features and user-facing functionality. All market data, financial operations and analytics are simulated.

### 01 · Foundation and project setup

| Feature | Functionality |
|---|---|
| Architecture | Monolithic multi-package architecture with MVVM-style feature separation. |
| State management | BLoC and Cubit. |
| Dependency injection | GetIt and Injectable. |
| Navigation | Centralized navigation using AutoRoute. |
| Data management | Shared repositories, local persistence and offline-first operation. |
| Error handling | Centralized error handling, loading, empty, offline and retry states. |
| Optimization | Lazy loading, selective UI updates and efficient live market subscriptions. |
| Notifications | Local notifications with permission management. |
| Shared UI | Reusable components, consistent design and responsive layouts. |

### 02 · Native simulated market streamer

| Feature | Functionality |
|---|---|
| Live market feed | Native Android (Kotlin) and iOS (Swift) simulated price updates, approximately every second while active. |
| Market coverage | Equity, futures, options and market indices. |
| Live quotes | Last traded price (LTP), price change, percentage change and movement direction. |
| Market behaviour | Variable price movements, tick sizes and simulated circuit limits. |
| Market session | Automatic IST market hours, manual Open and Closed modes. |
| Live market data | Synchronized quotes, OHLC, market depth and recent price trends across screens. |
| Session continuity | Pause/resume with app lifecycle and restore last recorded quotes. |

### 03 · Pulse themes and shared UI

| Feature | Functionality |
|---|---|
| Themes | J · Pulse Light, Dark and System modes. |
| Accent colours | Pulse, Violet and Amber. |
| Typography | Poppins font and consistent typography. |
| Market visuals | Gain/loss colours, live price highlights and sparklines. |
| Personalization | Compact display density, text scaling and high contrast. |
| Privacy | Mask sensitive personal and financial information. |
| Shared experience | Consistent cards, controls, input fields and loading/error states. |
| Formatting | INR currency, percentage and quantity formatting. |

### 04 · Dashboard

| Feature | Functionality |
|---|---|
| Market overview | Live NIFTY 50, BANK NIFTY and SENSEX, market session status and market breadth. |
| Portfolio preview | Account summary and quick access to Portfolio. |
| Quick actions | Instrument search, Orders and Funds. |
| Featured content | Rotating promotional banners. |
| Sector performance | Sector-wise market movement. |
| Heat map | Interactive market heat map with expanded view and instrument navigation. |
| Market screener | Browse equities, futures and options by category, subcategory and exchange. |
| Recently viewed | Up to eight recently viewed instruments. |
| Market news | Fictional market news and updates. |
| Personalization | Reorder, show/hide and reset dashboard sections; save layout preferences. |

### 05 · Navigation and application shell

| Feature | Functionality |
|---|---|
| Bottom navigation | Dashboard, Watchlist, Orders, Portfolio and Profile. |
| Default screen | Choose the preferred landing tab. |
| Feature navigation | Access instrument search, details, orders, funds, reports and related instruments across the app. |
| Instrument details | Open as a draggable sheet or full page. |
| Order navigation | Open Buy/Sell for the selected instrument and exchange. |
| Navigation experience | Preserve tab navigation, back navigation and optional haptic feedback. |

### 06 · Watchlists

| Feature | Functionality |
|---|---|
| Watchlist management | Create up to five watchlists, rename, delete and switch between them. |
| Instrument management | Add, remove, bulk remove and manually reorder instruments. |
| Sorting | Sort by name, price, percentage change or sample volume; ascending/descending and optional live sorting. |
| Display options | Compact or comfortable rows, optional sparklines and custom groups. |
| Live monitoring | LTP, price change, market indices and advancing/declining/unchanged counts. |
| Price alerts | Set, clear and receive one-time above/below price alerts while the app observes quotes. |
| Quick actions | Open details, Buy/Sell, group or remove instruments. |
| Backup and restore | Copy and restore watchlists using JSON. |
| Saved preferences | Retain lists, ordering, groups, display options and alerts. |

### 07 · Profile, settings and security

| Feature | Functionality |
|---|---|
| Profile | Edit name, email, phone and profile photo; view demo client ID. |
| Account | Access virtual funds, demo banks, reports and trading segment preferences. |
| Trading preferences | Set market session, default order side, type and product. |
| Display preferences | Choose theme, accent, text size, contrast, density and price-change format. |
| Privacy mode | Hide sensitive account, portfolio and report information. |
| Notifications and feedback | Manage order/price alerts, notification permissions and haptics. |
| App preferences | Choose default landing tab. |
| PIN security | Create, change or disable a six-digit PIN with protected storage and attempt throttling. |
| Biometric security | Unlock using supported device biometrics. |
| App lock | Manual lock and automatic lock after inactivity or backgrounding; configurable timeout. |
| Session information | View local device session information. |
| Help and information | FAQ, trading terminology, local issue reporting, app version and demo licence information. |
| Privacy and terms | In-app local-data notice and paper-trading terms. |

### 08 · Instrument search

| Feature | Functionality |
|---|---|
| Search | Find instruments by symbol or company name. |
| Categories | Equity, Futures and Options. |
| Filters | Exchange, sector, expiry and strike price; apply or clear filters. |
| Recent searches | Reuse or clear up to eight recent queries. |
| Explore | Browse popular and all instruments. |
| Search results | View instrument identity and quote; open or select an instrument. |
| Watchlist integration | Select multiple instruments or add individual results to a watchlist. |
| Trading shortcut | Start an order directly from search results. |

### 09 · Instrument and fund details

| Feature | Functionality |
|---|---|
| Instrument overview | Company/symbol, exchange, instrument type, live LTP and price change. |
| Presentation | Draggable bottom sheet or full-page view with fixed Buy/Sell actions. |
| Watchlist | Add or manage the instrument in watchlists. |
| Charts | Interactive live and historical price charts with expanded view. |
| Market depth | Exactly five live bid and ask levels with order count, quantity, price, spread and buy/sell imbalance. |
| Market statistics | OHLC, volume, day range, available 52-week range and simulated circuit limits. |
| Historical performance | Price returns for 1W, 1M, 3M, 6M, 1Y and 2Y where data is available. |
| Company fundamentals | Market cap, P/E, P/B, EPS, ROE, ROCE, dividend yield and debt-to-equity. |
| Financial disclosures | Quarterly results, income statement, balance sheet and cash flow. |
| Shareholding | Promoter, FII, DII, public and other ownership breakdown. |
| Corporate actions | Dividend, split, bonus and rights information. |
| Company news and peers | Fictional company news and same-sector comparisons. |
| Derivatives | Futures/option contract details, expiry, lot size, strike, option chain and underlying instruments. |
| Margin information | Illustrative margin and collateral estimates. |
| Account activity | Holdings, available sell quantity, open orders and recent activity. |
| Related instruments | Browse related instruments and contracts. |
| Company details | Company identity, contacts, address and leadership; displayed last. |

### 10 · Financial ledger and execution engine

| Feature | Functionality |
|---|---|
| Paper trading | Cash-funded Buy and owned-inventory Sell for supported equities, futures and options. |
| Order types | Market, Limit, Stop-loss and SL-M; DAY and IOC validity where eligible. |
| Order lifecycle | Open, trigger-pending, partially filled, executed, rejected and cancelled orders. |
| Order matching | Simulated quote-based execution, pending order matching and partial fills. |
| Execution pricing | Tick-aligned prices, simulated liquidity and slippage. |
| Validation | Funds, sell inventory, price, lot size, session, expiry and quote freshness checks. |
| Charges | Simulated brokerage and taxes recorded per fill. |
| Cash management | Available funds, reservations and releases; illustrative margin preview. |
| Financial consistency | Local financial ledger, duplicate submission protection, transaction recovery and reconciliation. |
| Session and expiry | DAY order expiry, eligible intraday square-off and supported cash-funded long derivative settlement. |
| Audit | Committed financial transactions and account balance verification. |

### 11 · Buy, sell and basket orders

| Feature | Functionality |
|---|---|
| Order ticket | Buy/Sell selection, instrument, exchange and current quote. |
| Trading products | Delivery, Intraday and Overnight for eligible cash-funded positions. |
| Order configuration | Market, Limit, Stop-loss and SL-M; DAY/IOC, price and trigger controls. |
| Quantity | Units or derivative lots, available quantity and maximum affordable size. |
| Order preview | Estimated order value, charges, liquidity, cash requirement and illustrative margin. |
| Review and validation | Order confirmation and funds, inventory, price, lot, session and expiry checks. |
| Order recovery | Saved drafts, retry and submission result with order access. |
| Reorder | Start a new order using a previous order. |
| Basket orders | Add, edit, remove and reorder up to eight cash-funded Buy/owned Sell legs. |
| Basket review | Per-leg validation, cash and illustrative margin preview. |
| Basket execution | Sequential leg submission with individual outcomes, saved drafts and recovery of unresolved legs. |

### 12 · Order book and trade book

| Feature | Functionality |
|---|---|
| Order book | Open and Closed orders with status, side, product, type and fill progress. |
| Trade book | Executed fills with price, quantity and time. |
| Search and filters | Symbol, company, order ID, status, side, segment and date. |
| Order details | IDs, prices, quantities, validity, charges and execution details. |
| Order timeline | Order events and fill history. |
| Order management | Modify eligible orders, cancel individual or multiple open orders, and recover unfinished changes. |
| Trading actions | New order and reorder. |
| Financial audit | View committed financial records. |
| Export | Save or copy order and trade CSV files. |
| Privacy | Protect sensitive quantities, financial records and exports. |

### 13 · Portfolio and positions

| Feature | Functionality |
|---|---|
| Portfolio views | Holdings, Positions, Closed and Analytics. |
| Open inventory | Product- and exchange-aware long holdings with quantity, average price, cost and reservations. |
| Live valuation | Market value, invested value, realised/unrealised P&L, indicative day P&L and charges. |
| Search and filters | Search by symbol/name, filter by segment/product and sort by name, value or P&L. |
| Position details | View position cost, quote, reservations and fill history. |
| Trading actions | Buy more, exit individual positions or bulk exit eligible positions with per-position results. |
| Closed trades | Completed long trade cycles, including partial closes and eligible expiry settlement. |
| Allocation | Segment, product, instrument concentration and long exposure. |
| Performance | Realised P&L history, cost-based return and recorded session-close equity and transfer-adjusted changes. |
| Reports | Access trading analytics and reports. |

### 14 · Virtual wallet and account funds

| Feature | Functionality |
|---|---|
| Account overview | Virtual balance, settled, spendable and withdrawable cash, reservations, inventory cost and charges. |
| Transfers | Add or withdraw virtual funds, ₹0.01–₹10,000 per transfer. |
| Bank management | Add, edit, remove and select default fictional bank accounts with masked identifiers. |
| Transfer history | Status, dates, reference details and type/date/status filters. |
| Transfer recovery | Retry or dismiss unfinished requests. |
| Account transactions | Deposits, withdrawals, trades, charges and order reservations/releases. |
| Ledger and reconciliation | Committed financial records, transaction details and balance verification. |
| Margin overview | Illustrative margin and collateral estimates. |
| Account reset | Confirmed reset for eligible accounts with audit preservation. |

### 15 · Advanced market charts

| Feature | Functionality |
|---|---|
| Chart views | Embedded chart and expanded full-screen view with trading shortcuts. |
| Periods | 1D, 1W, 1M, 3M, 6M, 1Y and All. |
| Intervals | 1, 5, 15, 30 and 60 minutes. |
| Chart styles | Candlestick, Line, Area and OHLC. |
| Market data | Live candles, historical OHLCV and optional volume. |
| Indicators | SMA, EMA, Bollinger Bands, RSI and MACD with supported indicator settings. |
| Interaction | Pinch zoom, pan, crosshair, candle inspection and return to live view. |
| Trade markers | Optional order and fill annotations. |
| Comparison | Compare multiple instruments using normalized price performance. |
| Drawing tools | Horizontal/vertical lines, trend lines, rectangles and Fibonacci; edit, delete, undo and save drawings. |
| Landscape | Landscape mode in expanded chart. |
| Preferences and history | Save chart settings and recorded historical candles. |

### 16 · Futures-and-options analytics

| Feature | Functionality |
|---|---|
| Contract information | Futures and options details, underlying, expiry, strike, lot size and premium. |
| Option chain | Expiry selection, listed call/put strikes, live premiums, OI, OI change, IV and Greeks. |
| Option pricing | Theoretical Black–Scholes price, implied volatility, Delta, Gamma, Theta, Vega and Rho. |
| Open interest | Call/put OI distribution, recorded OI/IV history and prior-session comparison where available. |
| Market analytics | Put-call ratio, max pain for listed strikes and expiry countdown. |
| Strategy builder | Create hypothetical strategies with up to eight CE/PE Buy/Sell legs. |
| Strategy presets | Long Call, Long Put, Bull Call Spread, Bear Put Spread, Straddle, Strangle, Iron Condor and Butterfly. |
| Payoff analysis | Net premium, maximum profit/loss, break-even, unlimited outcomes and payoff graph. |
| Scenario analysis | Spot, time and IV adjustments, aggregate Greeks and estimated charges. |
| Expiry | Supported cash-funded long contract settlement. |

### 17 · Reports and trading analytics

| Feature | Functionality |
|---|---|
| Report views | Overview, Calendar, Trades, Journal and Statements. |
| Date and trade filters | Today, Week, Month, All, custom dates, segment and product. |
| P&L summary | Gross/net realised P&L, charges, buy/sell turnover and cash flow. |
| Trade statistics | Closing-fill wins/losses, best/worst and average outcomes. |
| Completed trade analytics | Round-trip count, win rate, profit factor, average holding time and expectancy. |
| Performance breakdown | Realised P&L by segment, product and symbol. |
| P&L calendar | Monthly gain/loss/flat/no-trade calendar with day details and month navigation. |
| Trade history | Search and sort executions, view costs and fill details. |
| Trading journal | Save and edit notes per execution. |
| Statements and exports | Demo execution statements, per-fill recap, CSV clipboard and local file export. |
| Account analytics | Cash, reservations, inventory cost, transfers and financial audit. |
| Equity performance | Recorded close-equity, exposure, utilisation, observed returns and drawdown where data is available. |
| Privacy | Mask financial details and protect exports. |

---

## 🏗️ Architecture and packages

### Design principles

- **Monolithic multi-package workspace:** one deployable Flutter application, with local Dart/Flutter packages for features, reusable infrastructure and navigation.
- **Feature boundaries:** screens and BLoCs/Cubits depend on their own domain contracts and on shared foundation services. A central navigation contract handles cross-feature destinations.
- **Single source of market truth:** quote producers flow through the shared market snapshot/lease pipeline. Feature screens should **not** create independent price timers or random prices.
- **Single owner for financial mutations:** cash, fills, reservations and position changes are executed by shared data services, not edited directly by view widgets.
- **Simulation-first:** fixtures, generated market ticks and financial operations are entirely local. Remote broker/bank integration is deliberately absent.

```text
                  ┌─────────────────────────────────┐
                  │  Flutter app (lib/app, main.dart)│
                  │  AutoRoute + five-tab main shell │
                  └───────────────┬─────────────────┘
                                  │
              ┌───────────────────▼──────────────────────┐
              │           Feature packages               │
              │ Dashboard · Watchlist · Search · Fund    │
              │ Orders · Orderbook · Portfolio · Profile │
              │ Account Funds · Reports                  │
              └─────────┬─────────────────────┬──────────┘
                        │                     │
           ┌────────────▼───────────┐  ┌──────▼───────────────┐
           │ foundation/core_ui     │  │ navigation_contract │
           │ material_ui, tokens,   │  │ AppNavigator, typed │
           │ components and themes  │  │ route destinations  │
           └────────────┬───────────┘  └──────────────────────┘
                        │
              ┌─────────▼────────────────────────────────┐
              │           foundation/core_data           │
              │ instrument catalog · quote/stream leases │
              │ execution · SQLite · wallet · history    │
              │ preferences · security · notifications   │
              └─────────┬────────────────────┬───────────┘
                        │                    │
             ┌──────────▼─────────┐  ┌───────▼─────────────┐
             │ Native ticker       │  │ Device-local storage│
             │ Kotlin / Swift      │  │ SQLite, preferences,│
             │ channels            │  │ secure storage, JSON│
             └─────────────────────┘  └─────────────────────┘
```

### Repository layout

```text
local_trade_demo_app-master/
├── android/                         # Flutter Android app + native Kotlin ticker
├── ios/                             # Flutter iOS app + native Swift ticker
├── lib/
│   ├── main.dart                    # Entry point, startup and recovery
│   └── app/
│       ├── app.dart
│       ├── router/                   # AutoRoute definitions and adapters
│       ├── shell/                    # Five-tab application shell
│       ├── navigation/
│       ├── theme/
│       ├── preference/
│       └── connectivity/
├── packages/
│   ├── foundation/
│   │   ├── core_data/               # Fixtures, shared repositories, engine, DB
│   │   └── core_ui/                 # Reusable material_ui widgets and tokens
│   ├── navigation/
│   │   └── navigation_contract/     # Cross-feature route interfaces
│   └── features/
│       ├── dashboard/
│       ├── watchlist/
│       ├── search/
│       ├── fund/                    # Instrument details, charts, F&O analytics
│       ├── orders/                  # Order ticket, previews and baskets
│       ├── orderbook/               # Orders, trades, order details
│       ├── portfolio/
│       ├── account_funds/
│       ├── reports/
│       └── profile/
├── test/                             # Root navigation / integration-style tests
├── tool/verify_optimization.ps1     # Windows/PowerShell verification helper
├── tools/                            # Python chart fixture generator/validator
├── docs/                             # Delivered optimization/continuity notes
├── pubspec.yaml
└── README.md
```

### Package responsibility matrix

| Package | Responsibility | Selected dependencies / integrations |
|---|---|---|
| `core_data` | Instrument fixtures, market quotes, streamer orchestration, orders, wallet, ledger, portfolio projections, chart history, preferences, security and notifications | `sqflite`, `flutter_secure_storage`, `flutter_local_notifications`, `get_it`, `injectable` |
| `core_ui` | Pulse theme, design tokens, typography, shared cards, buttons, dialogs and components | `material_ui`, `google_fonts` |
| `navigation_contract` | Typed and abstract navigation entry points | App-level AutoRoute adapter |
| `dashboard` | Home dashboard, market indices, movers, overview, screeners and layout | Shared quotes, preferences, navigator |
| `watchlist` | Lists, list membership, grouping, editing and live instrument rows | Watchlist repository and market leases |
| `search` | Query, search result filters, recent searches and selection | Shared instrument catalogue |
| `fund` | Instrument detail page/sheet, disclosures, charts, option chain, F&O tools | Quotes, historical candles and analytics models |
| `orders` | Buy/sell ticket, validation, estimates, drafts, cash-funded basket review | Shared order execution service |
| `orderbook` | Orders/trades, detail, modification, cancellation and history | Persisted order store and fills |
| `portfolio` | Positions, holdings, bulk exits, P&L and observed account valuation | Committed orders and market marks |
| `account_funds` | Virtual deposits/withdrawals, demo banks, balances and ledger history | Shared financial state |
| `reports` | Trade and cost statistics, journal, calendar, demo statements and CSV | Fill journal, wallet and portfolio snapshots |
| `profile` | Profile, settings, account/security preferences, licences and support | Preferences/security and root navigation |

> **Naming note:** “Fund” in the source refers to the instrument discovery/details feature. Equity instruments are company shares, not mutual-fund products.

## 🧪 Mock market data

### Bundled dataset

The app loads bundled JSON rather than querying an exchange. Counts below are based on the data present in the inspected source archive and do not represent live exchange coverage.

| Asset / category | Bundled coverage | Notes |
|---|---|---|
| Instrument catalogue | **68** base instruments | 10 equities, 20 futures, 38 options |
| Cash-equity listings | **10** additional exchange listings | Cross-listed NSE/BSE equity views where provided |
| Supported market keys / history files | **78** instrument/exchange combinations | One chart-history fixture per combination |
| Market indices | **3** index definitions | Simulated market summary, not official index feed |
| Equity daily history | **730** completed weekday-market observations per equity fixture | Respect fixture dates, configured simulated holidays and retention rules |
| Intraday history | Bundled minute-level seed history | Seed includes warm-up history for chart indicators |
| History generation | `tools/generate_chart_history.py` | Developer utility; may regenerate/differ from committed assets |
| History validation | `tools/validate_chart_history.py` | Validates fixture integrity and reference chart calculations |

**Primary assets:** [`packages/foundation/core_data/assets/mock/trading_mock_dataset.json`](packages/foundation/core_data/assets/mock/trading_mock_dataset.json) and [`packages/foundation/core_data/assets/mock/chart_history/`](packages/foundation/core_data/assets/mock/chart_history/).

### Demo instrument examples

| Equity | Example identifier | Type |
|---|---|---|
| Reliance Industries | `RELIANCE` | Equity |
| Tata Consultancy Services | `TCS` | Equity |
| Infosys | `INFY` | Equity |
| HDFC Bank | `HDFCBANK` | Equity |
| ICICI Bank | `ICICIBANK` | Equity |
| State Bank of India | `SBIN` | Equity |
| ITC | `ITC` | Equity |
| Larsen & Toubro | `LT` | Equity |
| Bharti Airtel | `BHARTIARTL` | Equity |
| Axis Bank | `AXISBANK` | Equity |

**Fixture chronology:** the seed catalogue and chart assets have their own fixed historical dates. The app can also record **observed simulation updates** on the device. A displayed fixture history is not evidence of a real historical trade. Expired contracts can remain available for historical inspection even when new orders are blocked.

## 💾 Data storage and consistency

| State or record | Source of truth | Expected persistence and safeguards |
|---|---|---|
| Instrument master | Bundled catalogue | Immutable application fixture unless new assets shipped |
| Live quote snapshots | Shared market pipeline + local observation store | Restore recent observations; mark stale quotes appropriately |
| Completed observed candles | Instrument/exchange/interval history store | Merge/deduplicate with seed candles; do not invent missing market sessions |
| Watchlists, recent searches and UI settings | Local preferences/repositories | Device-local, available after restart |
| PIN/biometric preferences | Local protected credential/preference services | PIN verifier is hashed/salted; biometrics delegated to platform |
| Orders and fills | Shared order store and SQLite financial records | Stable IDs, serialized mutations and recoverable requests |
| Cash balance and reservations | Committed financial journal/projections | Audit/reconcile against recorded movements; no widget-level balance edits |
| Position inventory | Order/fill-derived data | Product- and instrument-aware; subject to supported long-only risk rules |
| Virtual bank accounts and transfers | Local wallet repository | Fictional institutions/identifiers; never actual banking |
| Trading journal and reports | Local fill-based calculations, notes and observed snapshots | Historic limits disclosed; exports app-private |
| Mock company disclosures | Local fixed fixtures/services | Fictional fundamentals, shareholding, news and corporate actions |

### Financial and simulation invariants

1. **Use one shared order/financial mutation flow:** UI views display projections and submit requests; they should not directly change cash, positions or fills.
2. **Treat money as integer paise** in authoritative financial calculations. Observe tick-size and lot constraints for supported instruments.
3. **Identify instruments by instrument + exchange**, adding product/contract identity where the operation requires it.
4. **Do not duplicate execution on retry or restart:** request IDs, immutable fill IDs and journal auditing protect simulated activity, within the simulated execution model.
5. **Separate three data classes:** fixed mock fixtures, locally *observed* simulated ticks and hypothetical analysis outputs. Only the first two can contribute to chart observations; hypothetical payoffs are not trades.
6. **Never substitute a made-up value for missing data:** use unavailable/stale/gap indicators and keep incomplete returns or short-leg risk estimates labelled.

The local execution architecture is substantial, but **not a production brokerage accounting or margin engine**. In particular, do not enable genuine short exposure or leverage merely because a strategy preview or margin estimate is visible.

## 🛠️ Getting started

### Prerequisites

| Requirement | Guidance |
|---|---|
| Flutter SDK | Install a stable Flutter release whose bundled Dart satisfies **`^3.14.0`** (Dart 3.14.x); verify with `flutter --version` |
| Flutter version manager | Optional [FVM](https://fvm.app/), configured locally to a compatible Flutter release; no version pin is bundled in this archive |
| Android | Android Studio / Android SDK; Android minimum SDK **24**, compile SDK **37**, Java **17** toolchain |
| iOS | macOS with Xcode, command-line tools, simulator/device and required CocoaPods setup; project target **iOS 15.0+** |
| IDE | Android Studio or Visual Studio Code with Flutter/Dart plugins |
| Backend/API keys | **None** required for simulated quotes, accounts, search, orders or reports |

> Flutter SDK and Dart SDK are bundled together by Flutter; **do not install a mismatched standalone Dart version to satisfy `pubspec.yaml`**. A compatible Flutter toolchain is required. If your currently selected SDK is older, choose a compatible version using FVM or your Flutter installation instead of silently lowering the source's constraint.

### 1. Obtain the project

Extract the project ZIP (or clone your own Git repository) and open the directory containing `pubspec.yaml`:

```bash
cd local_trade_demo_app-master
```

### 2. Resolve application dependencies

```bash
flutter --version
flutter doctor
flutter pub get
```

The workspace uses local `path:` dependencies. Most packages resolve transitively from the root, but run `flutter pub get` inside an individual package if developing or testing that package independently. A generator update may require compatible `get_it` / `injectable` / `injectable_generator` versions across affected packages; don't mix incompatible DI versions.

### 3. Regenerate code when changing DI or routes

```bash
# Run from the root for root AutoRoute-generated code.
dart run build_runner build --delete-conflicting-outputs

# Run the equivalent command inside a package if that package owns
# generated Injectable/Freezed code and its pubspec declares the generator.
```

Generated files are already present in the inspected archive. Avoid unnecessarily overwriting generated files as part of a basic README-only change.

### 4. Run the application

```bash
flutter devices
flutter run
```

For a known device:

```bash
flutter run -d <device-id>
```

For Windows with FVM configured, replace `flutter` / `dart` with `fvm flutter` / `fvm dart` where appropriate, for example:

```powershell
fvm flutter pub get
fvm flutter run
```

**First-run behavior:** the app loads local fixtures, initializes preferences and security settings, restores eligible market observations, and opens the five-tab shell after its financial consistency/startup checks. Quotes advance through the native simulator while required instruments are subscribed. No login or real brokerage account is required.

### 5. Suggested functional smoke test

| Step | Action | Expected behavior |
|---:|---|---|
| 1 | Launch Dashboard | Five-tab navigation, market overview, mock index and stock data |
| 2 | Search an instrument | Search results by matching ticker/name; select an exchange listing |
| 3 | Open Fund Details | Live quote, chart, five-level depth, applicable details and actions |
| 4 | Add it to a Watchlist | Saved row follows current local quote; membership survives restart |
| 5 | Open virtual Funds | Add a demo deposit; verify cash and journal change |
| 6 | Place a supported cash-funded Buy | Ticket validation, review, simulated order and any fills |
| 7 | Open Orders and Portfolio | Confirm order/trade state and derived inventory/P&L |
| 8 | Place supported Sell/exit | Close eligible long quantity without opening a short |
| 9 | Open Reports | Fills, cost/P&L summaries, journal and CSV operations |
| 10 | Restart app and toggle theme/privacy | Persisted financial state, applicable preferences and safe masking |

Do not assume that a newly placed order will always fill immediately: market session, execution type, liquidity, price limits and current demo risk rules may leave it pending or rejected.

## 🧪 Verification and tests

The repository includes automated Dart/Flutter tests, market/financial scenario tests, native integration source and Python fixture validation. **This README was produced from a static source review; Flutter commands, device builds, integration tests and iOS/Android runtime tests were not executed during documentation generation.**

### Standard commands

From project root:

```bash
flutter pub get
flutter analyze
flutter test
```

Run package tests separately when shared code or a feature changes:

```bash
cd packages/foundation/core_data
flutter pub get
flutter analyze
flutter test
```

Repeat for relevant packages under `packages/features/`. Some test dependencies and code-generation tasks are package-specific.

### PowerShell verification helper (Windows)

```powershell
# From project root: checks version, package pub get, formatting, analyze and tests.
.\tool\verify_optimization.ps1

# If you use FVM:
.\tool\verify_optimization.ps1 -UseFvm

# Opt in to automatically running dart format on source files:
.\tool\verify_optimization.ps1 -Format
```

The helper walks the root and package `pubspec.yaml` files. Its `-Format` option **modifies source formatting**, so omit it if you want a verification-only pass. 

### Optional fixture and chart checks

```bash
python -m pip install numpy pandas
python tools/validate_chart_history.py
```

The Python checks validate bundled fixture relationships, generated candle shapes, and reference indicator math. **They do not compile Flutter or replace actual widget/device tests.** `tools/generate_chart_history.py` is a fixture generator, not a required app startup step; running it can change seeded data, so review the generated diff before committing changes.

### Test domains present in the repository

| Coverage area | Example focus |
|---|---|
| Navigation | Router contracts, shell and feature destination behavior |
| Dashboard/search/watchlist | Query/filter logic, lists, market quotes, heat map |
| Fund details | Sections, fundamental disclosures, company order, period returns |
| Charts | Indicators, observed history, comparison/drawing, candle aggregation |
| F&O | Option chain assembly, model calculations, strategy scenarios, margin policy |
| Orders | Validations, execution preview, cash ledger, basket draft recovery |
| Orderbook/positions | Order lifecycle, positions, product inventory, bulk exits |
| Wallet | Transfer requests, journal events and reconciliation |
| Reports | Period handling, report totals and historical valuation constraints |
| Profile/security | Preference and theme persistence, market display/privacy |

### Testing and release readiness

Test both light/dark themes, privacy mode, background/foreground recovery, Android/iOS behavior, order retries, partial fills, session/expiry boundaries, migration/restart, chart history gaps, and CSV safety. For money-affecting changes, compare displayed balances and report totals to the committed local journal. **Do not claim passes until the matching tests actually run in your environment.**

## 🔐 Privacy and safety

| Topic | Existing behavior |
|---|---|
| Privacy mode | Mask balances and sensitive trading/account figures; block new sensitive exports when enabled |
| App lock | PIN and supported biometric authentication are local controls |
| Data | User profiles, watched instruments, mock financial entries and reports are primarily on-device; uninstalling/resetting may remove local data |
| Simulation label | Demo/simulation labels in account, market, order and statement contexts |
| Bank details | Fictional demo bank identities only |
| Error reporting | Local diagnostic collection |
| Legal/compliance | No broker or financial-data licensing implied. Do not present simulated statements or ratios as verified exchange records |

## 🤝 Contributing and references

### Suggested contribution workflow

1. Create a focused feature/fix branch and identify the owning package above.
2. Keep business rules and financial mutations in shared repositories/services; use the feature package for presentation and local UI behavior.
3. Preserve simulation notices, privacy masking, existing route contracts, and compatibility with the established `material_ui` theme.
4. Add tests for happy paths, validation failures, lifecycle/restarts and simulated financial invariants.
5. Run `flutter analyze`, relevant package tests, and Android/iOS UI smoke tests when platform behavior changes.
6. Submit a pull request with **scope, changed packages, data migration risks, tests actually run, screenshots for UI changes **.

### Useful project references

| Resource | Use |
|---|---|
| [`docs/OPTIMIZATION_REPORT.md`](docs/OPTIMIZATION_REPORT.md) | Dashboard/render optimization notes |
| [`docs/MARKET_CONTINUITY_UPDATE.md`](docs/MARKET_CONTINUITY_UPDATE.md) | Restored simulated quote/candle observations and session continuity |
| [`docs/MARKET_DISPLAY_FIX.md`](docs/MARKET_DISPLAY_FIX.md) | Market display and privacy handling notes |
| [`tool/verify_optimization.ps1`](tool/verify_optimization.ps1) | Multi-package verification script |
| [`tools/validate_chart_history.py`](tools/validate_chart_history.py) | Seed history and indicator consistency check |
| [Flutter documentation](https://docs.flutter.dev/) | SDK installation, platform setup and testing |
| [Dart documentation](https://dart.dev/) | Language, pub/package and build tooling |
| [GitHub README guidance](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-readmes) | Repository overview and README discoverability |
| [GitHub Markdown](https://docs.github.com/en/get-started/writing-on-github/getting-started-with-writing-and-formatting-on-github/basic-writing-and-formatting-syntax) | Headings, links, admonitions, syntax and tables |

---

**021 Trade** · `local_trade_demo_app` · Flutter educational market simulator · **README snapshot: 3 December 2026**
