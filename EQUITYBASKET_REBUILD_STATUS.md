# BasktIQ rebuild status

## Project
BasktIQ is the Android-first Indian equity basket builder and portfolio manager built from the existing Flutter equity-basket application.

## Branches
- Feature branch: `basktiq-product-build`
- Parent development branch: `basktiq-v1`
- Original `main` remains untouched.

## Product baseline
The implementation contract is `docs/BASKTIQ_PRODUCT_SPEC.md`.
Default product decisions: shared physical holdings with virtual basket allocations, one shared cash pool, manual trade execution, and local-first storage.

## Existing foundation (preserved)
- Existing manual transaction ledger, per-basket transaction records, holdings calculations, CSV import/export, performance reports and tax-estimate screens remain in the repository.
- Basket target creation, screenshot OCR review, NSE name lookup, saved target baskets, whole-share allocation preview and theoretical one-share-per-constituent minimum are present in the current prototype.
- Tradebook parsing and FIFO-oriented position reconstruction exist as an initial import foundation.

## This product-build increment
- Added the product/functional specification and phased release gates.
- Added a custom Arctic Glass BasktIQ Android launcher icon (adaptive and legacy resources).
- Retained the existing app identity and original development branch history.

## Known gaps (do not describe as production-ready)
- The current saved basket flow is not yet a durable portfolio ledger with physical holdings, virtual allocations and shared cash.
- OCR extraction is a candidate parser; every row requires review and real screenshots need device QA.
- The tradebook parser is not yet a full contract-note import/reconciliation workflow with idempotency and exception resolution.
- Rebalance output is currently an allocation calculation, not a full holdings-aware buy/sell execution workflow.
- Quote adapter uses an unofficial public source in the current UI; it must not be represented as guaranteed live or exchange-authorised. Provider terms, coverage, timestamps and rate limits require verification.
- Backup/restore, data-preserving migration tests, corporate actions, actual-fill reconciliation and release-device QA remain required.

## Next implementation milestones
1. Durable local database and data-preserving migrations.
2. Multiple basket target versions and OCR review workflow.
3. Physical holdings ledger plus virtual basket allocation and shared cash invariants.
4. Holdings-aware full rebalance, buy-only and manual proposals.
5. Zerodha tradebook/contract-note preview, duplicate detection and reconciliation.
6. Quote provider verification, timestamp/status UI and safe stale-price handling.
7. Backup/restore, performance analytics, corporate actions and device QA.
