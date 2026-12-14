# BasktIQ

BasktIQ is an Android-first, local-first smallcase-style equity basket builder and portfolio tracker.

## Implemented foundation

- Financial dashboard with invested cost, indicative market value, unrealised P&L and return summaries, plus per-basket breakdowns.
- Settings page showing local database status, the absence of a configured BasktIQ server or broker connection, and a live test of the public Yahoo Finance quote source.
- Shared wallet deposit and withdrawal controls with reserved-cash protection.
- Multiple baskets with independently tracked holdings and cost basis.
- One shared cash wallet, with reservations to prevent proposed plans from spending the same cash twice.
- Versioned basket target allocations and basket archiving that preserves ledger history.
- Screenshot OCR for constituent names and weights; extracted values remain editable and require user review.
- NSE symbol suggestions and whole-share allocation for a user-entered investment amount.
- Theoretical minimum investment estimate to acquire at least one share of each constituent at the entered prices.
- Full and buy-only rebalance previews, including visible liquidation rows for holdings removed from the target. Rebalance proposals can now be saved locally with an immutable snapshot of exchange-qualified lines, reference prices, quantities and projected values; saving a proposal does not change holdings or wallet cash.
- Indicative quote refresh through unofficial Yahoo Finance NSE (.NS) and BSE (.BO) endpoints. Quotes are keyed by exchange plus symbol so same-named NSE/BSE listings are never mixed. The Rebalance screen now requests exchange-specific quotes and calculates NSE/BSE holdings independently, including when the same symbol exists on both exchanges. This is not an exchange-licensed or guaranteed real-time feed; verify every quote in the broker app before trading.
- CSV and XLSX tradebook parsing in basket creation and portfolio reconciliation (NSE/BSE), with multi-worksheet header detection, timestamp/currency header aliases, duplicate broker trade-reference detection (scoped by exchange, symbol and trade date), stable same-time fill ordering, FIFO position reconstruction and row-level diagnostics. Known derivatives segments (NFO/BFO/CDS/MCX etc.) are flagged rather than imported as equity holdings; imports with skipped rows are blocked for review.
- Basket Builder accepts NSE and BSE tradebooks and keeps the exchange attached to each constituent, quote and ledger entry. Same-symbol listings on different exchanges remain separate. New basket creation, target creation and imported trade history are committed in one SQLite transaction. A failed import cannot leave a partially created basket. Missing per-trade charges trigger an aggregate charge prompt, allocated by turnover as an estimate.
- Basket Builder offers separate **Edit by weights** and **Edit by quantity** modes. In weight mode, edited weights are protected and the remaining percentage is redistributed across untouched constituents. In quantity mode, edited share counts are protected and the remaining budget is allocated across untouched constituents. Imported tradebook quantities are preserved when switching modes; OCR constituents initialise missing quantities from their weights and prices. Protected rows are labelled in the constituent list. Changing the budget or refreshing prices recalculates only unlocked quantities in quantity mode; locked share counts remain unchanged. Displayed weights are rounded to two decimals while calculations retain full precision.
- Tradebook import preview that blocks commit when candidate rows are skipped; confirmed imports atomically replace the selected basket's holdings and trade history. Before replacement, every manually tracked rebalance fill must match exactly one broker row by unique broker trade ID, exchange, symbol, side, quantity, price and trade date. Matching execution records are relinked to the rebuilt transaction IDs; missing, ambiguous or mismatched rows abort the transaction without changing holdings.
- Per-trade charges where available; otherwise a user-entered contract-note total is allocated across fills by turnover (an estimate per fill).
- Local SQLite ledger for trades, wallet movements, basket holdings and target history.

## Important accounting and data notes

- A rebalance calculation is a proposal only. Saved proposals are durable local snapshots and do not post trades or reserve/spend wallet cash. Broker-confirmed fills are entered manually; partial fills, per-fill charges, unique broker references, cancellation of unfilled quantities and tradebook relinking are supported. BasktIQ does not place broker orders.
- Holdings are isolated by basket; the same security may be held independently in more than one basket.
- Cash is shared across baskets. Reservations are deducted from available cash.
- Ledger holdings and tradebook position summaries use aggregate weighted-average cost for the visible remaining holding cost basis; partial sells do not change that average. The performance engine and tradebook realised-P&L calculation separately reconstruct FIFO lots. The ledger checks imported quantities and weighted-average costs against the replayed fills before replacing a basket. This is not a substitute for a broker tax-lot statement.
- Internal basket transfers preserve source cost basis and move FIFO lots without creating realised P&L or changing portfolio-level XIRR. Transfer references are idempotent only when both matching OUT/IN ledger rows exist with the same baskets, exchange, symbol, quantity and timestamp; incomplete or conflicting references are rejected.
- A tradebook import is a full-history replacement for the selected basket, not an incremental append: upload the complete history from the first acquisition date. Other baskets and shared cash are left unchanged. The ledger replacement is one SQLite transaction, and failed imports roll back without leaving partial holdings or trade rows.
- Before replacing a basket, the ledger replays the imported BUY/SELL fills and verifies that the supplied open-position quantities match the replayed net quantities for each exchange and symbol. Duplicate transaction IDs, fractional quantities and mismatched position summaries are rejected before existing data is cleared.
- Aggregate contract-note charges are allocated by turnover when per-trade charges are unavailable; per-fill allocation is approximate. Importing a CSV/XLSX tradebook is supported; Zerodha contract-note PDF parsing is not yet implemented.
- Imported FIFO realised P&L and charge-adjusted cost basis are estimates from the available trade rows. Reconcile against the broker's contract notes and tax reports before relying on them.
- OCR output, ticker matches and prices must be checked before trading.
- Yahoo Finance NSE/BSE quotes are unofficial and may be delayed, unavailable or rate-limited. BSE support depends on Yahoo having a matching .BO listing. Verify prices in your broker app.
- Portfolio XIRR is withheld when any holding lacks a usable quote; realised FIFO P&L remains available. This avoids presenting a partial market valuation as a complete return.
- The app does not yet connect to a broker for order placement.
- User data is stored locally on the device. Keep an independent backup before changing devices or reinstalling.
- The legacy basket-reset helper refuses to clear a basket that has tracked broker-confirmed rebalance fills. Use the full tradebook reconciliation flow so plan execution history is not orphaned.

## Build and test

```sh
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
flutter build apk --release
```

## Downloading a CI build

GitHub Actions builds the release APK on the `basktiq-product-build` branch. Open the successful workflow run, download the `BasktIQ-Release-APK` artifact ZIP, extract it, and install `app-release.apk`.


Rebalance execution is manual and broker-confirmed: BasktIQ does not place orders. Fill records support partial executions, per-fill charges, idempotent broker references, and completion only after every proposed buy and sell quantity is filled. Saved proposals show cumulative filled and remaining quantities plus the recorded broker references. Users can cancel the unfilled remainder; already recorded fills, holdings, transactions and cash entries are retained and never reversed by cancellation. Proposal creation alone never changes holdings or cash. When a broker tradebook is imported later, every manually tracked fill must match exactly one row by unique broker trade ID, exchange, symbol, side, quantity, price and trade date; the plan's execution record is relinked to the rebuilt transaction. Missing, ambiguous or mismatched rows block the rebuild before holdings are changed.
