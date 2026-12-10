# BasktIQ rebuild status

## Project
BasktIQ is the Android-first Indian equity basket builder and portfolio manager built from the existing Flutter equity-basket application.

## Branches
- Feature branch: `basktiq-product-build`
- Parent development branch: `basktiq-v1`
- Original `main` remains untouched.

## Product baseline
The implementation contract is `docs/BASKTIQ_PRODUCT_SPEC.md`.
Default product decisions: independent holdings and cost basis per basket, one shared cash pool, manual trade execution, and local-first storage.

## Existing foundation (preserved)
- Existing manual transaction ledger, per-basket transaction records, holdings calculations, CSV import/export, performance reports and tax-estimate screens remain in the repository.
- Basket target creation, screenshot OCR review, NSE name lookup, saved target baskets, whole-share allocation preview and theoretical one-share-per-constituent minimum are present in the current prototype.
- Tradebook import now accepts CSV/XLSX, detects common timestamp and INR-formatted headers, displays skipped-row diagnostics before import, applies per-trade or estimated aggregate charges, separates NSE/BSE holdings and rebuilds the selected basket with rollback protection.

## This product-build increment
- Added the product/functional specification and phased release gates.
- Added a custom Arctic Glass BasktIQ Android launcher icon (adaptive and legacy resources).
- Retained the existing app identity and original development branch history.

## Known gaps (do not describe as production-ready)
- The SQLite ledger and basket-specific tradebook reconstruction are implemented, but the ledger is not yet wired through every legacy screen.
- OCR extraction is a candidate parser; every row requires review and real screenshots need device QA.
- Zerodha contract-note PDF parsing, broker-side actual-fill reconciliation and an import exception resolution workflow remain incomplete. CSV/XLSX tradebook import is available; incomplete candidate rows block import and show diagnostics.
- Rebalance output is currently an allocation calculation, not a full holdings-aware buy/sell execution workflow.
- Quote adapter uses an unofficial public source in the current UI; it must not be represented as guaranteed live or exchange-authorised. Provider terms, coverage, timestamps and rate limits require verification.
- Backup/restore is implemented as a local JSON envelope but is not encrypted. Data-preserving migration tests, corporate actions, actual-fill reconciliation, quote-provider verification and release-device QA remain required.

## Next implementation milestones
1. Durable local database and data-preserving migrations.
2. Multiple basket target versions and OCR review workflow.
3. Independent basket holdings ledger, shared cash and atomic trade posting.
4. Holdings-aware full rebalance, buy-only and manual proposals.
5. Zerodha tradebook/contract-note preview, duplicate detection and reconciliation.
6. Quote provider verification, timestamp/status UI and safe stale-price handling.
7. Backup/restore, performance analytics, corporate actions and device QA.
