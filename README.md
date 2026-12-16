# BasktIQ

BasktIQ is an Android-first smallcase-style equity basket builder and portfolio tracker.

## Current foundation
- Existing portfolio ledger, basket holdings, CSV tradebook import/export, performance reporting and tax-estimate screens retained from the EquityBasket rebuild.
- Target-weight basket builder with manual constituent entry.
- On-device screenshot text recognition to extract company/percentage rows for user review.
- Whole-share investment allocation with cash remaining shown separately.
- Locally saved target baskets.

- Zerodha Console tradebook import from CSV or XLSX with on-device FIFO position reconstruction.
- Portfolio holdings are stored separately from virtual basket allocations; assigned quantities cannot exceed the imported broker holding.
- Unassigned shares remain visible and can be distributed across multiple saved baskets.
- Versioned JSON backup and restore for saved baskets, imported holdings and virtual basket allocations; restore validates the complete file before replacing local data.

## Important data notes
- Screenshot OCR is a convenience, not verified data. Review every company name, NSE symbol and percentage before calculating.
- The initial basket builder accepts manually entered share prices. It does not claim live quotes.
- All user data remains on the device unless the user exports it.
- Market-data integration is a separate adapter and needs a deployed HTTPS endpoint.

## Build
Run `flutter pub get`, `flutter test`, and `flutter build apk --release`.
