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
- Rebalance now calculates holdings-aware full and buy-only proposals, includes liquidations for holdings removed from the target, and keeps NSE/BSE positions separate even when the ticker is identical. Saved proposals persist an immutable local snapshot of lines, reference prices, quantities and projected values. Saving never mutates holdings or wallet cash. Broker-confirmed fills can now be entered manually against saved proposals. Each fill is committed atomically to the execution record, transaction ledger, basket holding and shared wallet; partial fills are supported, duplicate broker references are idempotent, and a plan becomes EXECUTED only when every proposed quantity is filled.
- Quote adapter uses an unofficial public source in the current UI; it must not be represented as guaranteed live or exchange-authorised. Provider terms, coverage, timestamps and rate limits require verification.
- Backup/restore is implemented as a local JSON envelope but is not encrypted. Data-preserving migration tests, corporate actions, actual-fill reconciliation, quote-provider verification and release-device QA remain required.

## Next implementation milestones
1. Add a dedicated plan detail / fill-entry screen so users can review the proposal and enter actual broker-confirmed fills without using the generic trade-entry workflow.
2. Add manual broker-confirmed fill entry, including partial fills, per-fill charges, idempotent references and safe plan completion/cancellation. Never post holdings from a proposal alone.
3. Add migration and restore regression coverage for the growing local schema.
4. Improve quote timestamp/staleness presentation and verify provider coverage/terms.
5. Add Zerodha contract-note PDF parsing and a guided exception-resolution workflow.
6. Add corporate actions, encrypted backup and release-device QA.
