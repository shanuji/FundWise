# BasktIQ rebuild status

## Project
BasktIQ is the Android-first smallcase basket builder and portfolio manager being developed from the existing Flutter equity-basket application.

## Working branch
Development branch: `basktiq-v1`
Base: `equitybasket-rebuild`
The original `main` branch remains untouched.

## Preserved functionality
The existing equity-basket app's manual transaction ledger, per-basket transaction records, holdings calculations, CSV import/export, performance reports, and tax-estimate screens are retained as the foundation.

## First implementation slice
- BasktIQ app title and Android launcher label.
- Typed basket constituent, price, allocation-line, and allocation result models.
- Whole-share basket allocation engine with a cash bucket in the optimisation objective.
- Theoretical one-share-per-constituent minimum investment calculation.
- Unit tests for budget safety, minimum capital calculation, and missing prices.
- Provider interface and adapter for the community Indian Stock Market API.

## Market-data integration status
The community API adapter expects a deployed HTTPS base URL. A GitHub repository containing API source code is not itself a hosted quote endpoint. The adapter records source and timestamps and does not assert that upstream Yahoo Finance data is exchange-authorised or guaranteed real-time.

## Next milestones
1. Wire basket creation, screenshot review, and allocation preview into the Flutter UI.
2. Add OCR-assisted constituent import with explicit user review.
3. Persist basket versions and target weights independently of the transaction ledger.
4. Add Invest More and buy/sell rebalance proposal screens.
5. Configure a deployed market-data endpoint and test quote coverage/freshness.
6. Run Flutter tests and Android release build in GitHub Actions.
