# BasktIQ

BasktIQ is an Android-first equity basket builder and portfolio tracker.

## Current foundation
- Target-weight basket builder with manual constituent entry and on-device screenshot OCR.
- NSE ticker suggestions and review before an investment plan is calculated.
- Whole-share allocation with budget enforcement, actual deployed weights, and cash remaining.
- Locally saved target baskets with editable planned quantities.
- Zerodha Console tradebook import from CSV or XLSX with on-device FIFO position reconstruction.
- Separate broker holdings and virtual basket allocations, with over-allocation warnings after re-import.
- Portfolio and virtual basket valuation using available market quotes.
- Versioned JSON backup and restore for saved baskets, imported holdings, virtual allocations and persisted manual price overrides.

## Market-price provider architecture

Basket construction and portfolio valuation depend on the `MarketPriceProvider` contract rather than a specific quote vendor. The current Yahoo Finance NSE adapter is unofficial and may be delayed, unavailable or rate-limited. A manual override provider supports explicit user-entered prices. Portfolio holdings lets users set or clear a per-stock manual price; overrides are persisted locally, take priority over Yahoo quotes in both portfolio and basket refreshes, and are included in version 2 backups. Version 1 backups remain restorable. Missing symbols fall through to the next provider. Screens accept an injected provider, allowing deterministic tests and future NSE Bhavcopy or broker-backed adapters without changing valuation logic.

## Market data and limitations
- Yahoo Finance's public NSE chart endpoint is used for indicative quotes. It is unofficial, may be delayed, unavailable or rate-limited, and is not an exchange-licensed feed.
- When a quote is unavailable, existing manually entered prices are not overwritten. Review all prices before placing orders.
- Screenshot OCR is a convenience, not verified data. Review every company name, NSE symbol and percentage.
- FIFO realised P&L is an estimate based on tradebook executions and excludes brokerage, taxes and other charges. It is not a tax report.
- Data is stored locally unless the user exports a backup.

## Build
Run `flutter pub get`, `flutter test`, and `flutter build apk --release`.
