# BasktIQ

BasktIQ is an Android-first, local-first smallcase-style equity basket builder and portfolio tracker.

## Implemented foundation

- Financial dashboard with invested cost, indicative market value, unrealised P&L and return summaries, plus per-basket breakdowns.
- Shared wallet deposit and withdrawal controls with reserved-cash protection.
- Multiple baskets with independently tracked holdings and cost basis.
- One shared cash wallet, with reservations to prevent proposed plans from spending the same cash twice.
- Versioned basket target allocations and basket archiving that preserves ledger history.
- Screenshot OCR for constituent names and weights; extracted values remain editable and require user review.
- NSE symbol suggestions and whole-share allocation for a user-entered investment amount.
- Theoretical minimum investment estimate to acquire at least one share of each constituent at the entered prices.
- Full and buy-only rebalance previews, including visible liquidation rows for holdings removed from the target.
- Indicative quote refresh through an unofficial Yahoo Finance NSE endpoint. This is not an exchange-licensed or guaranteed real-time feed.
- XLSX tradebook parsing with multi-worksheet header detection, FIFO snapshot calculations and row-level import diagnostics.
- Local SQLite ledger for trades, wallet movements, basket holdings and target history.

## Important accounting and data notes

- A rebalance calculation is a proposal only. BasktIQ does not place broker orders.
- Holdings are isolated by basket; the same security may be held independently in more than one basket.
- Cash is shared across baskets. Reservations are deducted from available cash.
- Ledger holdings currently use aggregate weighted-average cost, not FIFO tax lots. The tradebook snapshot parser calculates FIFO estimates separately.
- Saving a basket created from a tradebook seeds its current open positions as opening balances. It does not yet replay every historical trade into the basket ledger or reconcile realised P&L/XIRR.
- Tradebook imports do not include broker charges unless the source file provides them; do not treat the snapshot P&L as a final tax or contract-note figure.
- OCR output, ticker matches and prices must be checked before trading.
- Yahoo Finance quotes are unofficial and may be delayed, unavailable or rate-limited. Verify prices in your broker app.
- The app does not yet connect to a broker for order placement.
- User data is stored locally on the device. Keep an independent backup before changing devices or reinstalling.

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
