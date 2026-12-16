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
- Tradebook import also accepts password-protected, text-based Zerodha contract-note PDFs. The Annexure A parser handles older gross-rate and newer brokerage/net-rate layouts, uses the execution price rather than brokerage, and routes aggregate charges through the explicit review step. A daily PDF appends its fills atomically to the existing basket; it never replaces full history. Repeated rows are idempotent and conflicting references abort the whole batch. Scanned/image-only PDFs are not yet supported.

## This product-build increment
- Added the product/functional specification and phased release gates.
- Added a custom Arctic Glass BasktIQ Android launcher icon (adaptive and legacy resources).
- Retained the existing app identity and original development branch history.

## Known gaps (do not describe as production-ready)
- The SQLite ledger and basket-specific tradebook reconstruction are implemented, but the ledger is not yet wired through every legacy screen.
- OCR extraction is a candidate parser; every row requires review and real screenshots need device QA.
- Guided CSV/XLSX exception resolution now retains malformed cash-equity source rows, opens an editable row-level correction flow, validates symbol/date/exchange/side/whole-share quantity/price/charges, checks broker-reference conflicts, and shows a final corrected-trade preview before commit. Recognised non-equity rows and exact duplicates remain reviewable; ambiguous/conflicting rows still block import. Text-based Zerodha PDF imports retain their conservative parser diagnostics; scanned/image-only PDFs are not supported. Broker-confirmed fills are entered manually and are reconciled/relinked during full tradebook rebuilds.
- Rebalance now calculates holdings-aware full and buy-only proposals, includes liquidations for holdings removed from the target, and keeps NSE/BSE positions separate even when the ticker is identical. Saved proposals persist an immutable local snapshot of lines, reference prices, quantities and projected values. Saving never mutates holdings or wallet cash. Broker-confirmed fills can now be entered manually against saved proposals. Each fill is committed atomically to the execution record, transaction ledger, basket holding and shared wallet; partial fills are supported, duplicate broker references are idempotent, and a plan becomes EXECUTED only when every proposed quantity is filled. Saved proposals show filled and remaining quantities and retain broker fill references. Users can cancel the unfilled remainder without reversing posted fills. Tradebook rebuilds now reconcile every tracked fill against a unique broker trade ID and matching exchange, symbol, side, quantity, price and trade date; missing or ambiguous matches abort before holdings are changed, and matched plan fills are relinked to the rebuilt transaction IDs. Historical trade imports treat exact repeats as no-ops but reject reused broker references with changed details. Fallback references for rows without broker IDs include a stable source-row index, preventing same-timestamp collisions. ISO trade dates are validated strictly, and portfolio XIRR uses the latest quote-refresh timestamp. The legacy basket-reset helper also refuses to clear a basket with tracked fills, preventing execution history from being orphaned.
- Quote adapter uses an unofficial public source in the current UI; it must not be represented as guaranteed live or exchange-authorised. Quotes without a Yahoo source timestamp are now rejected rather than stamped with the device clock. The dashboard shows each holding's source timestamp, flags timestamps older than 24 hours, and uses the oldest returned quote timestamp for portfolio/basket XIRR valuation. Provider terms, coverage and rate limits still require verification.
- Settings now supports password-protected local backups using PBKDF2-HMAC-SHA256 key derivation and AES-256-GCM authenticated encryption. Restore decrypts and validates the SQLite image, checks integrity/schema and previews basket, holding, transaction and wallet counts before explicit replacement confirmation. The ledger keeps a recoverable pre-restore database until the replacement opens successfully. Schema version 5 adds the missing cash-reservation migration for databases upgraded from version 4. Device-level backup/restore QA, corporate actions, quote-provider verification and release-device QA remain required.

## Next implementation milestones
1. Complete device QA for the new corrected-row import flow and encrypted backup/restore, including wrong-password, damaged-file and interrupted-restore scenarios.
2. Verify quote-provider terms, coverage, NSE/BSE symbol coverage and rate limits before describing quotes as live; the UI continues to label this feed unofficial and indicative.
3. Add corporate-action processing for splits, bonuses, rights issues, mergers and dividend cash events, with auditable ledger adjustments.
4. Complete release-device QA on Android, including fresh install, upgrade, offline use, CSV/XLSX import, password-protected PDF import, backup/restore and basket rebalance workflows.
