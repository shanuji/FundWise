# BasktIQ — Product & Functional Specification
Version: 1.0
Platform: Android (Flutter)
Product direction: Offline-first Indian equity basket and portfolio manager
Visual identity: Arctic Glass

## 1. Product decisions
Unless changed by the owner, the first release uses:
- Independent holdings per basket. Each basket maintains its own quantities and cost basis; the same security may be held independently in multiple baskets. Selling from one basket cannot consume another basket's shares. The shared wallet remains a single cash pool.
- One shared cash pool. Cash is counted once; basket-level cash attribution is informational.
- Manual execution only. BasktIQ prepares and records trade plans; it does not place broker orders in the initial release.
- Local-first storage. Core features do not require an account or cloud connection.

## 2. Core navigation
Dashboard — overall portfolio value, invested capital, realised/unrealised P&L, returns, basket summaries, quote freshness, concentration and attention items.
Baskets — separate named baskets, target constituents, weights, holdings, drift and minimum investment.
Portfolio — basket performance cards, consolidated holdings and transaction history. Do not foreground a shared-wallet card; retain cash accounting internally for reconciliation.
Rebalance — calculate, review, approve and record actual fills.
Activity — imports, reconciliation exceptions, corporate actions and audit history.
Settings — theme, quote source, backup/restore, import preferences and privacy.

## 3. Basket lifecycle
- Create manually, from OCR, or from a supported file.
- OCR extracts candidate names, tickers and weights from an uploaded screenshot. The user reviews the extracted constituent list before calculation. Each row shows target percentage and equivalent whole-share quantity; editing either recalculates the other.
- In a rebalance screenshot, the current target is authoritative; a negative change does not mean delete the stock.
- Partial screenshots update only identified constituents; unmentioned constituents retain prior targets. Full replacement requires separate confirmation.
- Target weights must be positive and total 100% within a small rounding tolerance. Any cash reserve is modelled separately and must not be hidden inside the target-weight total.
- Keep target versions and effective dates. Editing targets must not rewrite historical transactions.
- Archiving a basket must preserve its history.

## 4. Independent basket holdings and shared cash
- Physical holdings are maintained once by security/ISIN and exchange.
- Each basket may hold a virtual allocation; unallocated quantity is explicit.
- Sum of virtual allocations across baskets must never exceed physical quantity.
- Buys may be assigned to a basket or left unallocated. Sells reduce a selected allocation or unallocated quantity and cannot exceed available quantity.
- Basket-to-basket transfers change virtual attribution only; they are not trades or tax events.
- Portfolio market value is calculated from physical holdings only. Basket values are views over those holdings, not extra assets.
- Shared cash is counted once; basket cash attribution reconciles to the shared pool.

## 5. Rebalancing
Modes: Full rebalance (buys and sells), Buy-only (cash/new contribution), and Manual (user-edited quantities).
Inputs distinguish new money, existing shared cash, intended basket value and optional cash reserve.
Preview each security's current basket quantity, target weight and equivalent target quantity, quote and timestamp, buy/sell/hold quantity, estimated value, post-trade weight, deviation and warnings. The review must include add, increase, reduce and full-exit cases.
- Whole shares only for cash equities.
- Never exceed available cash plus explicitly included new money and estimated sell proceeds.
- Show estimated transaction costs separately and label them estimates.
- Show residual cash and allocation error; never imply exact matching where whole-share constraints prevent it.
- Minimum to own one share of every constituent differs from minimum to reach a chosen tracking-error tolerance.
- A proposal is not an executed trade.

Execution: Calculate → Review → Approve proposal → Place orders externally → Enter/import actual fills → Reconcile. Only actual fills update holdings and cash. Partial/unfilled orders remain pending.

## 6. Price and market data
Every quote stores source, fetched time, exchange timestamp if supplied, and status: live, delayed, end-of-day, manual or stale/unknown.
Never label a quote live unless provider terms and returned metadata support it. Display stale prices conspicuously. Manual overrides require confirmation and an audit record. Failed refreshes must not replace valid prices with zero or older quotes. Verify provider coverage and licensing before production use.

## 7. Imports and reconciliation
- Import Zerodha tradebook/contract-note files with a preview before commit. Reconstruct dated transactions from the selected investment start date, assign trades to a basket, update that basket's holdings automatically, and recompute realised/unrealised performance from the transaction history.
- Detect duplicates by trade ID where possible and a stable composite key otherwise.
- Show skipped, ambiguous, unsupported and invalid rows with counts and explanations; never silently discard them.
- Match by ISIN first, then exchange and symbol. Ambiguous securities require user resolution.
- Reconcile imported trades against opening holdings and positions. Flag sells without sufficient opening inventory, missing trades, symbol changes and unexplained differences.
- Import is idempotent. Re-importing the same file must not duplicate transactions.
- Preserve source filename, import date, row number and raw values for audit.

## 8. Accounting and performance
- Maintain a transaction ledger; holdings derive from opening balances, buys, sells and verified corporate actions.
- Keep brokerage, taxes and charges separate from gross trade value.
- Show invested amount, current value, realised and unrealised P&L, absolute return, percentage return and XIRR separately. Disclose accounting method and data gaps. XIRR must use dated external cash flows and a current portfolio valuation.
- Handle external cash flows correctly. Do not label a simple percentage change as XIRR.
- Dividends, splits, bonus, rights, mergers and demergers are explicit events requiring reconciliation, not silent quantity edits.

## 9. Security master and search
Search Indian listed companies as the user types. Store exchange, symbol, company name and ISIN separately. Prevent duplicate securities while allowing NSE/BSE listings to be distinguished. Fuzzy matches must be reviewable, never silently assumed.

## 10. Overview, analytics and alerts
Show portfolio value, cost, cash, realised/unrealised P&L and return. Basket cards show target vs actual allocation, drift and last update. Surface concentration, sector exposure and overlapping holdings. Alert on target drift, stale prices, failed imports and unresolved reconciliation. Provide export and local backup/restore; restore must be previewed.

## 11. Visual and interaction system
Arctic Glass: deep navy, glacier blue, cyan highlights, restrained violet/green accents, frosted surfaces and subtle motion. Maintain high contrast for amounts, percentages, tables and warnings. Glass effects must not reduce readability. Added/positive = green; reduced/negative = red; unchanged = neutral. Support light/dark themes and Android font scaling. Confirm destructive actions and provide undo where safe.

## 12. Privacy and reliability
Core data stays on-device by default. No broker credentials required; never store broker passwords in preferences. Backups are user-controlled; encrypted export is required before production. Database migrations must preserve user data. Every write affecting cash, physical holdings, virtual allocations or transactions must be atomic and auditable.

## 13. Release gates
A production release requires passing unit/widget tests, Android debug/release builds, import idempotency, partial-fill, corporate-action and reconciliation tests, backup/restore and migration tests, quote freshness verification, and real-device QA for OCR, file import, offline use and restart persistence.

## 14. Implementation sequence
A — Foundation: durable local database, migrations, security master, settings and app shell.
B — Basket management: multiple baskets, target versions, OCR review, manual editing and minimum capital.
C — Portfolio ledger: opening balances, transactions, virtual allocations, shared cash and reconciliation.
D — Rebalancing: full/buy-only/manual proposals, whole-share optimiser, review and actual-fill recording.
E — Data and analytics: provider verification, quote status, performance, overlap, alerts and exports.
F — Hardening: corporate actions, backup/restore, accessibility, CI release and device QA.

The existing prototype's saved target baskets and allocation preview are not yet equivalent to the complete portfolio ledger and execution workflow above.