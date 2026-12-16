import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_pdf_text/flutter_pdf_text.dart';

import 'data/basktiq_ledger.dart';
import 'market_data/yahoo_nse_price_provider.dart';
import 'trade_performance_engine.dart';
import 'tradebook_importer.dart';
import 'nse_symbol_lookup.dart';

const _ink = Color(0xFF0B1B35);
const _blue = Color(0xFF126A91);
const _green = Color(0xFF168A68);
const _red = Color(0xFFCF4354);

String _quoteKey(String exchange, String symbol) =>
    '${exchange.trim().toUpperCase()}::${symbol.trim().toUpperCase()}';

class PortfolioPage extends StatefulWidget {
  const PortfolioPage({super.key});

  @override
  State<PortfolioPage> createState() => _PortfolioPageState();
}

class _PortfolioPageState extends State<PortfolioPage> {
  final _ledger = BasktIqLedger.instance;
  final _priceProvider = YahooNsePriceProvider();
  List<Map<String, Object?>> _baskets = [];
  double _wallet = 0;
  double _available = 0;
  final Map<String, List<Map<String, Object?>>> _holdings = {};
  final Map<String, List<Map<String, Object?>>> _transactions = {};
  final Map<String, List<Map<String, Object?>>> _targets = {};
  final Map<String, bool> _showChanges = {};
  final Map<String, double> _prices = {};
  final Map<String, DateTime> _quoteTimes = {};
  bool _loading = true;
  bool _quotesLoading = false;
  String? _error;
  DateTime? _quotesUpdatedAt;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _priceProvider.close();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() { _loading = true; _error = null; });
    try {
      final wallet = await _ledger.sharedWalletBalance();
      final available = await _ledger.availableSharedCash();
      final baskets = await _ledger.listBaskets();
      final holdings = <String, List<Map<String, Object?>>>{};
      final transactions = <String, List<Map<String, Object?>>>{};
      final targets = <String, List<Map<String, Object?>>>{};
      final symbolsByExchange = <String, Set<String>>{};
      for (final basket in baskets) {
        final id = basket['id'] as String;
        final lines = await _ledger.basketHoldings(id);
        holdings[id] = lines;
        transactions[id] = await _ledger.basketTransactions(id);
        targets[id] = await _ledger.basketTargets(id);
        for (final line in lines) {
          final exchange = (line['exchange']?.toString() ?? 'NSE').toUpperCase();
          (symbolsByExchange[exchange] ??= <String>{})
              .add(line['symbol'].toString().toUpperCase());
        }
      }
      if (mounted) {
        setState(() {
          _baskets = baskets;
          _wallet = wallet;
          _available = available;
          _holdings
            ..clear()
            ..addAll(holdings);
          _transactions
            ..clear()
            ..addAll(transactions);
          _targets
            ..clear()
            ..addAll(targets);
          _loading = false;
          _quotesLoading = true;
        });
      }
      if (symbolsByExchange.values.any((symbols) => symbols.isNotEmpty)) {
        final quotes = await _priceProvider.fetchQuotesByExchange({
          for (final entry in symbolsByExchange.entries)
            entry.key: entry.value.toList(),
        });
        if (!mounted) return;
        final quoteTimes = <String, DateTime>{
          for (final entry in quotes.entries)
            entry.key: entry.value.fetchedAt,
        };
        final valuationTimestamp = quoteTimes.isEmpty
            ? null
            : quoteTimes.values.reduce(
                (oldest, value) => value.isBefore(oldest) ? value : oldest,
              );
        setState(() {
          _prices
            ..clear()
            ..addAll({
              for (final entry in quotes.entries)
                entry.key: entry.value.price,
            });
          _quoteTimes
            ..clear()
            ..addAll(quoteTimes);
          _quotesUpdatedAt = valuationTimestamp;
          _quotesLoading = false;
        });
      } else if (mounted) {
        setState(() => _quotesLoading = false);
      }
    } catch (e) {
      if (mounted) setState(() { _loading = false; _quotesLoading = false; _error = e.toString(); });
    }
  }

  Future<void> _reassignShares({
    required String toBasketId,
    required String toBasketName,
    required String symbol,
    required String exchange,
  }) async {
    final normalizedExchange = exchange.trim().toUpperCase();
    final sources = _baskets.where((basket) =>
        basket['id'] != toBasketId &&
        (_holdings[basket['id']] ?? const []).any((row) =>
            row['symbol'].toString().toUpperCase() == symbol.toUpperCase() &&
            (row['exchange']?.toString().toUpperCase() ?? 'NSE') == normalizedExchange &&
            (row['quantity'] as num).toInt() > 0)).toList();
    if (sources.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No other basket currently holds $symbol on $normalizedExchange.')),
      );
      return;
    }
    String sourceId = sources.first['id'] as String;
    final quantity = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, update) =>
        AlertDialog(
          title: Text('Move $symbol ($normalizedExchange) into $toBasketName'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              value: sourceId,
              decoration: const InputDecoration(labelText: 'Move shares from'),
              items: sources.map((basket) => DropdownMenuItem(
                value: basket['id'] as String,
                child: Text(basket['name'] as String),
              )).toList(),
              onChanged: (value) { if (value != null) update(() => sourceId = value); },
            ),
            TextField(
              controller: quantity,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Quantity to move',
                helperText: 'Available: ${(_holdings[sourceId] ?? const []).firstWhere((row) => row['symbol'].toString().toUpperCase() == symbol.toUpperCase() && (row['exchange']?.toString().toUpperCase() ?? 'NSE') == normalizedExchange)['quantity']} shares',
              ),
            ),
            const SizedBox(height: 6),
            const Text('This is an internal basket reassignment. It does not create a market buy/sell or change cash.', style: TextStyle(fontSize: 12)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Move shares')),
          ],
        )),
    );
    final qty = int.tryParse(quantity.text.trim());
    quantity.dispose();
    if (accepted != true) return;
    final source = (_holdings[sourceId] ?? const []).firstWhere(
      (row) => row['symbol'].toString().toUpperCase() == symbol.toUpperCase() &&
          (row['exchange']?.toString().toUpperCase() ?? 'NSE') == normalizedExchange);
    final available = (source['quantity'] as num).toInt();
    if (qty == null || qty <= 0 || qty > available) {
      if (mounted) setState(() => _error = 'Enter a whole-share quantity from 1 to $available.');
      return;
    }
    try {
      await _ledger.transferAllocation(
        transferId: 'MOVE-${DateTime.now().microsecondsSinceEpoch}',
        fromBasketId: sourceId,
        toBasketId: toBasketId,
        symbol: symbol,
        exchange: normalizedExchange,
        quantity: qty,
        transferredAt: DateTime.now(),
      );
      await _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not reassign $symbol: $error');
    }
  }

  Future<List<ImportedTrade>?> _correctSkippedTradeRows(
    List<TradebookCorrectionCandidate> candidates,
  ) async {
    final corrected = <ImportedTrade>[];
    for (final candidate in candidates) {
      final symbol = TextEditingController(text: candidate.symbol);
      final isin = TextEditingController(text: candidate.isin);
      final date = TextEditingController(text: candidate.tradeDate);
      final exchange = TextEditingController(text: candidate.exchange.isEmpty ? 'NSE' : candidate.exchange);
      final side = TextEditingController(text: candidate.side);
      final quantity = TextEditingController(text: candidate.quantity);
      final price = TextEditingController(text: candidate.price);
      final charges = TextEditingController(text: candidate.charges);
      final error = ValueNotifier<String?>(null);
      final result = await showDialog<ImportedTrade>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, updateDialog) => AlertDialog(
            title: Text('Correct ${candidate.sheetName} · row ${candidate.rowNumber}'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Review the source row and correct its cash-equity fields. The row will not be imported until it passes validation.', style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 8),
                    Text(candidate.diagnostic, style: const TextStyle(color: _red, fontSize: 11)),
                    const SizedBox(height: 10),
                    TextField(controller: symbol, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Trading symbol')),
                    const SizedBox(height: 8),
                    TextField(controller: isin, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'ISIN (optional)')),
                    const SizedBox(height: 8),
                    TextField(controller: date, decoration: const InputDecoration(labelText: 'Trade date', helperText: 'YYYY-MM-DD or DD/MM/YYYY')),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(child: TextField(controller: exchange, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Exchange'))),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: side, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Buy / Sell'))),
                    ]),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(child: TextField(controller: quantity, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Quantity'))),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Execution price'))),
                    ]),
                    const SizedBox(height: 8),
                    TextField(controller: charges, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Charges (optional)', helperText: 'Leave blank if you will enter aggregate charges later.')),
                    ValueListenableBuilder<String?>(
                      valueListenable: error,
                      builder: (context, message, _) => message == null ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: Alignment.centerLeft, child: Text(message, style: const TextStyle(color: _red, fontSize: 12)))),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel import')),
              FilledButton(
                onPressed: () {
                  final parsedDate = parseTradebookCorrectionDate(date.text);
                  final parsedQuantity = double.tryParse(quantity.text.trim());
                  final parsedPrice = double.tryParse(price.text.trim());
                  final chargeText = charges.text.trim();
                  final parsedCharges = chargeText.isEmpty ? 0.0 : double.tryParse(chargeText);
                  final normalizedExchange = exchange.text.trim().toUpperCase();
                  final normalizedSide = switch (side.text.trim().toLowerCase()) {
                    'b' || 'buy' => 'buy',
                    's' || 'sell' => 'sell',
                    _ => '',
                  };
                  if (symbol.text.trim().isEmpty || parsedDate == null ||
                      !['NSE', 'BSE'].contains(normalizedExchange) ||
                      normalizedSide.isEmpty || parsedQuantity == null ||
                      !parsedQuantity.isFinite || parsedQuantity <= 0 ||
                      parsedQuantity != parsedQuantity.roundToDouble() ||
                      parsedPrice == null || !parsedPrice.isFinite || parsedPrice <= 0 ||
                      parsedCharges == null || !parsedCharges.isFinite || parsedCharges < 0) {
                    error.value = 'Enter a valid symbol, date, NSE/BSE exchange, side, whole-share quantity, positive price and non-negative charges.';
                    updateDialog(() {});
                    return;
                  }
                  DateTime? executionTime;
                  final executionText = candidate.executionTime.trim();
                  if (executionText.isNotEmpty) {
                    executionTime = DateTime.tryParse(executionText);
                    if (executionTime == null) {
                      final timeParts = executionText.split(':').map(int.tryParse).toList();
                      if (timeParts.length >= 2 && timeParts[0] != null && timeParts[1] != null) {
                        final hour = timeParts[0]!;
                        final minute = timeParts[1]!;
                        final second = timeParts.length > 2 ? (timeParts[2] ?? 0) : 0;
                        if (hour < 24 && minute < 60 && second < 60) {
                          executionTime = DateTime(parsedDate.year, parsedDate.month, parsedDate.day, hour, minute, second);
                        }
                      }
                    }
                  }
                  Navigator.pop(dialogContext, ImportedTrade(
                    symbol: symbol.text.trim().toUpperCase(),
                    isin: isin.text.trim().toUpperCase(),
                    tradeDate: parsedDate,
                    exchange: normalizedExchange,
                    segment: candidate.segment.trim().isEmpty ? 'EQ' : candidate.segment.trim().toUpperCase(),
                    series: candidate.series.trim().isEmpty ? 'EQ' : candidate.series.trim().toUpperCase(),
                    side: normalizedSide,
                    quantity: parsedQuantity,
                    price: parsedPrice,
                    charges: parsedCharges,
                    tradeId: candidate.tradeId.trim(),
                    orderId: candidate.orderId.trim(),
                    executionTime: executionTime,
                  ));
                },
                child: const Text('Apply correction'),
              ),
            ],
          ),
        ),
      );
      for (final controller in [symbol, isin, date, exchange, side, quantity, price, charges]) {
        controller.dispose();
      }
      error.dispose();
      if (result == null) return null;
      corrected.add(result);
    }
    return corrected;
  }
  Future<void> _importIntoBasket(String basketId, String basketName) async {
    try {
      final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'csv', 'pdf'], withData: true);
      if (picked == null) return;
      final bytes = picked.files.single.bytes;
      final extension = picked.files.single.extension?.toLowerCase();
      late TradebookImport imported;
      if (extension == 'pdf') {
        final path = picked.files.single.path;
        if (path == null || path.isEmpty) {
          throw const FormatException(
            'Could not access the selected PDF file on this device.',
          );
        }
        final passwordController = TextEditingController();
        final password = await showDialog<String>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Zerodha contract note password'),
            content: TextField(
              controller: passwordController,
              autofocus: true,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'PDF password',
                helperText: 'Enter the password supplied by Zerodha. Leave blank for an unprotected PDF.',
              ),
              onSubmitted: (value) => Navigator.pop(dialogContext, value),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(
                  dialogContext,
                  passwordController.text,
                ),
                child: const Text('Read PDF'),
              ),
            ],
          ),
        );
        passwordController.dispose();
        if (password == null) return;
        final document = await PDFDoc.fromPath(path, password: password);
        final extractedText = await document.text;
        imported = TradebookImport.parseZerodhaContractNoteText(extractedText);
      } else if (extension == 'csv') {
        if (bytes == null) {
          throw const FormatException('Could not read the selected CSV file.');
        }
        imported = TradebookImport.parseCsv(bytes);
      } else if (extension == 'xlsx') {
        if (bytes == null) {
          throw const FormatException('Could not read the selected Excel file.');
        }
        imported = TradebookImport.parseXlsx(bytes);
      } else {
        throw const FormatException('Choose a CSV, Excel or Zerodha contract-note PDF.');
      }
      final isContractNotePdf = extension == 'pdf';
      if (imported.skippedRows > 0 && imported.correctionCandidates.isNotEmpty) {
        final corrections = await _correctSkippedTradeRows(imported.correctionCandidates);
        if (corrections == null) return;
        imported = imported.withCorrections(corrections);
        final confirmedCorrections = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Review corrected trades'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${corrections.length} corrected cash-equity rows are ready for import. Check the final values before continuing.'),
                    const SizedBox(height: 10),
                    SelectableText(corrections.map((trade) =>
                      '${trade.tradeDate.toIso8601String().split('T').first} · ${trade.exchange}:${trade.symbol} · ${trade.side.toUpperCase()} ${trade.quantity.toStringAsFixed(0)} @ ₹${trade.price.toStringAsFixed(2)} · ID ${trade.tradeId.isEmpty ? 'not supplied' : trade.tradeId}'
                    ).join('\n')),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel import')),
              FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Confirm corrected rows')),
            ],
          ),
        );
        if (confirmedCorrections != true) return;
      }
      if (imported.skippedRows > 0) {
        // Only known non-equity rows and exact duplicate rows are safe to
        // ignore. Any remaining malformed or conflicting row blocks import.
        final safeSkippedRows = areTradebookSkippedRowsSafeToIgnore(
          imported.skippedRowDetails,
        );
        final proceedWithValidRows = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text('Import review · ${imported.skippedRows} skipped rows'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${imported.trades.length} valid cash-equity fills were parsed.'),
                    const SizedBox(height: 8),
                    Text(safeSkippedRows
                        ? 'These rows are recognised non-equity entries or exact duplicates. They do not need to be added to the cash-equity ledger.'
                        : 'At least one row may be a malformed equity trade. Importing a partial full-history file could produce incorrect holdings and P&L, so correct the source file before continuing.'),
                    const SizedBox(height: 10),
                    SelectableText(imported.skippedRowDetails.join('\n')),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel import'),
              ),
              if (safeSkippedRows)
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Continue with valid fills'),
                ),
            ],
          ),
        );
        if (proceedWithValidRows != true) return;
      }
      final ignoredRows = imported.skippedRows;
      if (!imported.hasPerTradeCharges) {
        final chargesController = TextEditingController();
        final totalCharges = await showDialog<double>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Add contract-note charges'),
            content: TextField(
              controller: chargesController,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Total brokerage + taxes (₹)',
                helperText: 'Enter the total for this tradebook period. It will be allocated across fills by turnover.',
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  final value = double.tryParse(chargesController.text.trim());
                  if (value != null && value.isFinite && value >= 0) {
                    Navigator.pop(dialogContext, value);
                  }
                },
                child: const Text('Apply charges'),
              ),
            ],
          ),
        );
        chargesController.dispose();
        if (totalCharges == null) return;
        imported = imported.withTotalCharges(totalCharges);
      }
      if (!isContractNotePdf &&
          imported.positions.any((p) => p.netQuantity < -0.000001)) {
        throw const FormatException('Net short positions are not supported for long-only basket reconciliation. No data was changed.');
      }
      if (imported.trades.any((t) => t.quantity != t.quantity.roundToDouble())) {
        throw const FormatException('Fractional share quantities are not supported. No data was changed.');
      }
      final importedCharges = imported.trades.fold<double>(
        0, (sum, trade) => sum + trade.charges);
      final importedRealisedPnl = imported.positions.fold<double>(
        0, (sum, position) => sum + position.realisedPnl);
      final periodLabel = imported.fromDate == null || imported.toDate == null
          ? 'Date range unavailable'
          : '${imported.fromDate!.toLocal().toString().split(' ').first} to ${imported.toDate!.toLocal().toString().split(' ').first}';
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(isContractNotePdf ? 'Review contract note import' : 'Review tradebook import'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(isContractNotePdf
                  ? 'Add these single-day contract-note fills to "$basketName" and retain all existing holdings and history?'
                  : 'Replace all holdings and transaction history in "$basketName" with this complete tradebook?'),
              const SizedBox(height: 12),
              Text('Period: $periodLabel'),
              Text('Trade fills: ${imported.trades.length}'),
              if (!isContractNotePdf)
                Text('Open positions: ${imported.positions.where((p) => p.netQuantity > 0).length}'),
              Text('Estimated charges included: ₹${importedCharges.toStringAsFixed(2)}'),
              if (!isContractNotePdf)
                Text('FIFO realised P&L estimate: ₹${importedRealisedPnl.toStringAsFixed(2)}'),
              const SizedBox(height: 10),
              Text(isContractNotePdf
                  ? 'This adds the contract-note trades only. Existing holdings, previous transactions, other baskets and shared cash are retained.'
                  : 'Use the full tradebook from the first acquisition date, not a one-day contract note. Other baskets and shared cash remain unchanged.'),
              const SizedBox(height: 8),
              Text(
                isContractNotePdf
                    ? 'Daily PDF imports are paused when this basket has saved rebalance fills. Use a complete CSV/XLSX tradebook to reconcile those executions safely.'
                    : 'If this basket has manually recorded rebalance fills, every one must match a unique broker trade ID, exchange, symbol, side, quantity, price and trade date in this file. Missing or mismatched fills will stop the rebuild without changing holdings.',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF9B5B20)),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Replace and import')),
          ],
        ),
      );
      if (accepted != true) return;
      // The parser already applies date/time ordering with source-row order as a stable tie-breaker.
      final trades = [...imported.trades];
      final simulated = <String, int>{};
      if (isContractNotePdf) {
        final existingHoldings = await _ledger.basketHoldings(basketId);
        for (final holding in existingHoldings) {
          final key = (holding['exchange']?.toString() ?? 'NSE').toUpperCase() +
              '::' + holding['symbol'].toString().toUpperCase();
          simulated[key] = (holding['quantity'] as num).toInt();
        }
      }
      for (final trade in trades) {
        final symbol = trade.symbol.toUpperCase();
        final exchange = trade.exchange.isEmpty ? 'NSE' : trade.exchange.toUpperCase();
        final securityKey = '$exchange::$symbol';
        final qty = trade.quantity.round();
        final current = simulated[securityKey] ?? 0;
        if (trade.side == 'sell' && current < qty) {
          throw StateError('History for $symbol sells shares before enough buys are present. Upload the complete history from the first acquisition.');
        }
        simulated[securityKey] = trade.side == 'buy' ? current + qty : current - qty;
      }
      final ledgerTrades = <Map<String, Object?>>[];
      for (var i = 0; i < trades.length; i++) {
        final trade = trades[i];
        final symbol = trade.symbol.toUpperCase();
        final exchange = trade.exchange.isEmpty ? 'NSE' : trade.exchange.toUpperCase();
        final company = await NseSymbolLookup.nameForSymbol(symbol) ?? symbol;
        final ref = buildTradebookSourceReference(
          basketId: basketId,
          trade: trade,
          sourceRowIndex: i,
        );
        ledgerTrades.add({
          'transaction_id': buildTradebookTransactionId(
            basketId: basketId,
            trade: trade,
            sourceRowIndex: i,
            singleDayContractNote: isContractNotePdf,
          ),
          'source_trade_id': ref,
          'broker_trade_id': trade.tradeId.trim(),
          'symbol': symbol,
          'exchange': exchange,
          'side': trade.side,
          'quantity': trade.quantity.round(),
          'price': trade.price,
          'charges': trade.charges,
          'executed_at': trade.executionTime ?? trade.tradeDate,
          'company_name': company,
          'isin': trade.isin.isEmpty ? null : trade.isin,
        });
      }
      final positions = imported.positions.map((position) => <String, Object?>{
        'symbol': position.symbol,
        'exchange': position.exchange,
        'quantity': position.netQuantity.round(),
        'average_cost': position.averageCost,
        'company_name': position.symbol,
        'isin': position.isin.isEmpty ? null : position.isin,
      }).toList();

      if (isContractNotePdf) {
        // Daily contract notes are appended, never treated as a complete
        // history replacement. If manually tracked plan fills exist, require
        // the complete tradebook path so those fills can be reconciled safely.
        final existingReconciliation = await _ledger
            .previewTradebookReconciliation(basketId: basketId, trades: []);
        if ((existingReconciliation['tracked_fills'] as int) > 0) {
          throw StateError(
            'This basket has saved rebalance fills. Import a complete CSV/XLSX tradebook instead so every saved fill can be reconciled before rebuilding.',
          );
        }
        final importedCount = await _ledger.importHistoricalTrades(
          basketId: basketId,
          trades: ledgerTrades,
        );
        await _refresh();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Added $importedCount contract-note fills to $basketName. Existing history was retained.${ignoredRows > 0 ? ' $ignoredRows recognised non-equity/duplicate rows were ignored.' : ''}',
              ),
            ),
          );
        }
        return;
      }

      // Preflight all manually recorded rebalance fills before the atomic
      // rebuild. This is read-only; the transaction below repeats the same
      // checks while holding the database write transaction.
      final reconciliation = await _ledger.previewTradebookReconciliation(
        basketId: basketId,
        trades: ledgerTrades,
      );
      final trackedFills = reconciliation['tracked_fills'] as int;
      final matchedFills = reconciliation['matched_fills'] as int;
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Reconciliation preflight'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Saved rebalance fills: $trackedFills'),
              Text('Unique broker matches: $matchedFills'),
              const SizedBox(height: 10),
              Text(trackedFills == 0
                  ? 'No saved rebalance fills need relinking.'
                  : 'Every saved rebalance fill has one exact broker trade match.'),
              const SizedBox(height: 8),
              const Text('No holdings or transaction records have been changed yet. The final rebuild is atomic and will repeat these checks before committing.'),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Confirm rebuild')),
          ],
        ),
      );
      if (proceed != true) return;
      final importedCount = await _ledger.replaceBasketFromTradebook(
        basketId: basketId,
        trades: ledgerTrades,
        positions: positions,
      );
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
            'Rebuilt $basketName from $importedCount fills. Holdings now match the uploaded tradebook quantities.${ignoredRows > 0 ? ' $ignoredRows recognised non-equity/duplicate rows were ignored.' : ''}',
          ),
        ));
      }
    } catch (error) {
      // replaceBasketFromTradebook is one SQLite transaction and rolls back
      // internally. Avoid exporting/restoring the entire database here:
      // a post-commit UI error must never undo a successful import.
      if (mounted) setState(() => _error = 'Could not reconcile $basketName: $error');
      await _refresh();
    }
  }
  Future<void> _backupData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final dbBytes = await _ledger.exportDatabaseBytes();
      final envelope = <String, Object?>{
        'format': 'basktiq-backup',
        'version': 1,
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'database_base64': base64Encode(dbBytes),
        'preferences': {'basktiq_saved_target_baskets': prefs.getString('basktiq_saved_target_baskets')},
      };
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(envelope)));
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: 'Save BasktIQ backup',
        fileName: 'BasktIQ-Backup.json',
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: bytes,
      );
      if (saved != null && mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('BasktIQ backup saved.')));
    } catch (error) {
      if (mounted) setState(() => _error = 'Backup failed: $error');
    }
  }

  Future<void> _restoreData() async {
    try {
      final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['json'], withData: true);
      if (picked == null) return;
      final bytes = picked.files.single.bytes;
      if (bytes == null) throw const FormatException('Could not read the backup file.');
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map || decoded['format'] != 'basktiq-backup' || decoded['version'] != 1 || decoded['database_base64'] is! String) {
        throw const FormatException('This is not a supported BasktIQ backup.');
      }
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Restore backup?'),
          content: const Text('Restoring replaces the current BasktIQ data on this device. Export a backup first if you may need the current data.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Restore')),
          ],
        ),
      );
      if (accepted != true) return;
      await _ledger.restoreDatabaseBytes(base64Decode(decoded['database_base64'] as String));
      final prefs = await SharedPreferences.getInstance();
      final saved = decoded['preferences'];
      if (saved is Map && saved['basktiq_saved_target_baskets'] is String) {
        await prefs.setString('basktiq_saved_target_baskets', saved['basktiq_saved_target_baskets'] as String);
      } else {
        await prefs.remove('basktiq_saved_target_baskets');
      }
      await _refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Backup restored successfully.')));
    } catch (error) {
      if (mounted) setState(() => _error = 'Restore failed: $error');
    }
  }
  Future<void> _cashMovement(bool deposit) async {
    final amount = TextEditingController();
    final note = TextEditingController();
    final form = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(deposit ? 'Add shared cash' : 'Withdraw shared cash'),
        content: Form(
          key: form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount (₹)'),
              validator: (value) {
                final parsed = double.tryParse(value ?? '');
                if (parsed == null || !parsed.isFinite || parsed <= 0) return 'Enter a valid amount';
                if (!deposit && parsed > _available + 0.000001) return 'Exceeds available unreserved cash';
                return null;
              },
            ),
            const SizedBox(height: 8),
            TextField(controller: note, decoration: const InputDecoration(labelText: 'Note (optional)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () {
            if (form.currentState?.validate() ?? false) Navigator.pop(dialogContext, true);
          }, child: const Text('Confirm')),
        ],
      ),
    );
    if (accepted == true) {
      final amountValue = double.parse(amount.text) * (deposit ? 1 : -1);
      try {
        final id = DateTime.now().microsecondsSinceEpoch.toString();
        await _ledger.recordCashMovement(
          entryId: 'MANUAL-CASH-$id',
          externalReference: 'MANUAL-CASH-$id',
          amount: amountValue,
          effectiveAt: DateTime.now(),
          note: note.text.trim().isEmpty
              ? (deposit ? 'Manual deposit' : 'Manual withdrawal')
              : note.text.trim(),
        );
        await _refresh();
      } catch (error) {
        if (mounted) setState(() => _error = error.toString());
      }
    }
    amount.dispose();
    note.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 32),
        children: [
          const Text('Dashboard', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: _ink)),
          const SizedBox(height: 4),
          const Text('Your portfolio at a glance', style: TextStyle(color: Color(0xFF58738B))),
          const SizedBox(height: 18),
          _portfolioSummary(),
          const SizedBox(height: 22),
          Row(children: [
            const Expanded(child: Text('Your baskets', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: _ink))),
            IconButton(tooltip: 'Backup data', onPressed: _backupData, icon: const Icon(Icons.backup_outlined)),
            IconButton(tooltip: 'Restore data', onPressed: _restoreData, icon: const Icon(Icons.restore_rounded)),
            IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh_rounded)),
          ]),
          if (_loading) const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator())),
          if (_error != null) Text(_error!, style: const TextStyle(color: _red)),
          if (!_loading && _baskets.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('No baskets saved yet. Build and save your first basket to see it here.'))),
          ..._baskets.map(_basketCard),
          const SizedBox(height: 8),
          Text(
            _quotesLoading
                ? 'Refreshing indicative quotes…'
                : _quotesUpdatedAt == null
                    ? 'No quote refresh has completed. Market value and profit are not estimated without prices.'
                    : 'Indicative Yahoo Finance NSE/BSE prices (unofficial). Valuation uses the oldest source quote timestamp: ${_quotesUpdatedAt!.toLocal().toString().substring(0, 16)}. Quotes older than 24 hours are flagged; verify prices with your broker.',
            style: const TextStyle(fontSize: 11, color: Color(0xFF58738B), height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _walletCard() => const SizedBox.shrink();

  /* Widget _legacyWalletCard() => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('SHARED CASH WALLET', style: TextStyle(fontSize: 11, letterSpacing: 1.1, fontWeight: FontWeight.w800, color: Color(0xFF58738B))),
        const SizedBox(height: 5),
        Text(_money(_wallet), style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900, color: _ink)),
        const SizedBox(height: 3),
        Text('Available after reservations  ${_money(_available)}', style: const TextStyle(color: _green, fontWeight: FontWeight.w700, fontSize: 12)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: FilledButton.icon(onPressed: () => _cashMovement(true), icon: const Icon(Icons.add), label: const Text('Deposit'))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton.icon(onPressed: () => _cashMovement(false), icon: const Icon(Icons.south_west), label: const Text('Withdraw'))),
        ]),
        const SizedBox(height: 7),
        const Text('One wallet is shared across baskets. Active plan reservations are deducted from available cash.', style: TextStyle(fontSize: 11, color: Color(0xFF58738B), height: 1.35)),
      ]),
    ),
  );

  */

  Widget _portfolioSummary() {
    double invested = 0;
    double? marketValue = 0;
    for (final basket in _baskets) {
      final lines = _holdings[basket['id']] ?? const <Map<String, Object?>>[];
      for (final line in lines) {
        final quantity = (line['quantity'] as num).toDouble();
        final cost = (line['average_cost'] as num).toDouble();
        invested += quantity * cost;
        final price = _prices[_quoteKey((line['exchange']?.toString() ?? 'NSE'), line['symbol'].toString())];
        if (price == null) {
          marketValue = null;
        } else if (marketValue != null) {
          marketValue = marketValue! + quantity * price;
        }
      }
    }
    final pnl = marketValue == null ? null : marketValue - invested;
    final pnlPercent = pnl == null || invested == 0 ? null : pnl / invested * 100;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('TOTAL PORTFOLIO', style: TextStyle(fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: Color(0xFF58738B))),
          const SizedBox(height: 6),
          Text(marketValue == null ? 'Value unavailable' : _money(marketValue), style: const TextStyle(fontSize: 29, fontWeight: FontWeight.w900, color: _ink)),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: _metric('Invested cost', _money(invested))),
            Expanded(child: _metric('Unrealised P&L', pnl == null ? '—' : _money(pnl), color: pnl == null ? null : pnl >= 0 ? _green : _red)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _metric('Return', pnlPercent == null ? '—' : '${pnlPercent.toStringAsFixed(2)}%', color: pnlPercent == null ? null : pnlPercent >= 0 ? _green : _red)),
            Expanded(child: _metric('Baskets', '${_baskets.length}')),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _metric('Realised P&L', _money(_portfolioPerformance(marketValue).realisedPnl))),
            Expanded(child: _metric('Trade XIRR', _portfolioPerformance(marketValue).xirrPercent == null ? '—' : '${_portfolioPerformance(marketValue).xirrPercent!.toStringAsFixed(2)}%')),
          ]),
          const SizedBox(height: 8),
          const Text('Trade XIRR is based on dated buys, sells and current holdings value. It excludes external deposits/withdrawals and charges not included in the imported tradebook.', style: TextStyle(fontSize: 11, color: Color(0xFF58738B), height: 1.35)),
        ]),
      ),
    );
  }

  Widget _basketCard(Map<String, Object?> basket) {
    final id = basket['id'] as String;
    final lines = _holdings[id] ?? const <Map<String, Object?>>[];
    double invested = 0;
    double market = 0;
    var allPricesAvailable = true;
    for (final line in lines) {
      final quantity = (line['quantity'] as num).toDouble();
      final cost = (line['average_cost'] as num).toDouble();
      invested += quantity * cost;
      final price = _prices[_quoteKey((line['exchange']?.toString() ?? 'NSE'), line['symbol'].toString())];
      if (price == null) {
        allPricesAvailable = false;
      } else {
        market += quantity * price;
      }
    }
    final pnl = allPricesAvailable ? market - invested : null;
    final percent = pnl == null || invested == 0 ? null : pnl / invested * 100;
    final count = basket['constituent_count'] ?? 0;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        leading: const CircleAvatar(backgroundColor: Color(0xFFDDF1FB), child: Icon(Icons.donut_small_rounded, color: _blue)),
        title: Text(basket['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800, color: _ink)),
        subtitle: Text('$count target constituents • ${lines.length} holdings'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: _metric('Invested', _money(invested))),
                Expanded(child: _metric('Current value', allPricesAvailable ? _money(market) : 'Price missing')),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: _metric('Unrealised P&L', pnl == null ? '—' : _money(pnl), color: pnl == null ? null : pnl >= 0 ? _green : _red)),
                Expanded(child: _metric('Realised P&L', _money(_performance(id, allPricesAvailable ? market : null).realisedPnl), color: _performance(id, market).realisedPnl >= 0 ? _green : _red)),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: _metric('Unrealised return', percent == null ? '—' : '${percent.toStringAsFixed(2)}%', color: percent == null ? null : percent >= 0 ? _green : _red)),
                Expanded(child: _metric('Trade XIRR', _performance(id, allPricesAvailable ? market : null).xirrPercent == null ? '—' : '${_performance(id, allPricesAvailable ? market : null).xirrPercent!.toStringAsFixed(2)}%')),
              ]),
              const SizedBox(height: 10),
              Text('Trade XIRR uses dated buys, sells and current value; it excludes deposits, withdrawals and broker charges not present in the tradebook.', style: TextStyle(fontSize: 11, color: Color(0xFF58738B))),
              Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
                onPressed: () => _importIntoBasket(id, basket['name'] as String),
                icon: const Icon(Icons.file_upload_outlined),
                label: const Text('Import / update tradebook'),
              )),
              const Divider(height: 22),
              Row(children: [
                const Expanded(child: Text('Constituents', style: TextStyle(fontWeight: FontWeight.w800, color: _ink))),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                  segments: const [
                    ButtonSegment(value: false, label: Text('Weight')),
                    ButtonSegment(value: true, label: Text('Change')),
                  ],
                  selected: {_showChanges[id] ?? false},
                  onSelectionChanged: (value) => setState(() => _showChanges[id] = value.first),
                ),
              ]),
              const SizedBox(height: 6),
              if (lines.isEmpty)
                const Text('No shares recorded in this basket yet.')
              else ...[
                const Divider(height: 1),
                ...lines.map((line) {
                  final symbol = line['symbol'].toString();
                  final quantity = (line['quantity'] as num).toInt();
                  final exchange = (line['exchange']?.toString() ?? 'NSE').toUpperCase();
                  // Exchange is part of the quote key; NSE and BSE symbols
                  // remain isolated even when their ticker text is identical.
                  final quoteKey = _quoteKey(exchange, symbol);
                  final price = _prices[quoteKey];
                  final quoteAt = _quoteTimes[quoteKey];
                  final quoteIsStale = quoteAt == null ||
                      DateTime.now().difference(quoteAt) > const Duration(hours: 24);
                  final cost = (line['average_cost'] as num).toDouble();
                  final allBasketPricesAvailable = lines.every((row) =>
                    _prices[_quoteKey((row['exchange']?.toString() ?? 'NSE'), row['symbol'].toString())] != null);
                  final totalValue = lines.fold<double>(0, (sum, row) {
                    final q = (row['quantity'] as num).toDouble();
                    return sum + q * (_prices[_quoteKey((row['exchange']?.toString() ?? 'NSE'), row['symbol'].toString())] ?? 0);
                  });
                  final currentWeight = !allBasketPricesAvailable ||
                          price == null || totalValue <= 0
                      ? null
                      : price * quantity / totalValue * 100;
                  final matchingTargets = (_targets[id] ?? const <Map<String, Object?>>[])
                      .where((row) => row['symbol'].toString().toUpperCase() == symbol.toUpperCase() &&
                          (row['exchange']?.toString().toUpperCase() ?? 'NSE') == exchange);
                  final target = matchingTargets.isEmpty ? null : matchingTargets.first;
                  final targetWeight = target == null ? null : (target['target_weight'] as num).toDouble();
                  final delta = currentWeight == null || targetWeight == null
                      ? null : currentWeight - targetWeight;
                  final showChange = _showChanges[id] ?? false;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Row(children: [
                      Expanded(flex: 6, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${line['company_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _blue, fontWeight: FontWeight.w700)),
                        Text('$symbol • $exchange • Avg ${_money(cost)} • LTP ${price == null ? '—' : _money(price)}', style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
                        if (price != null)
                          Text(
                            quoteAt == null
                                ? 'Quote timestamp unavailable'
                                : 'Source time: ${quoteAt.toLocal().toString().substring(0, 16)}${quoteIsStale ? ' · older than 24h' : ''}',
                            style: TextStyle(
                              fontSize: 10,
                              color: quoteIsStale ? const Color(0xFF9B5B20) : const Color(0xFF71869A),
                            ),
                          ),
                      ])),
                      SizedBox(width: 42, child: Text('$quantity', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
                      SizedBox(width: 64, child: Text(
                        showChange
                          ? (delta == null ? '—' : '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(2)}%')
                          : (currentWeight == null ? '—' : '${currentWeight.toStringAsFixed(2)}%'),
                        textAlign: TextAlign.end,
                        style: TextStyle(fontWeight: FontWeight.w700, color: showChange && delta != null ? (delta.abs() < 0.005 ? _green : delta > 0 ? _green : _red) : _ink),
                      )),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Move shares from another basket',
                        onPressed: () => _reassignShares(toBasketId: id, toBasketName: basket['name'] as String, symbol: symbol, exchange: exchange),
                        icon: const Icon(Icons.swap_horiz_rounded, color: _blue, size: 20),
                      ),
                    ]),
                  );
                }),
              ],
              Text('Target allocation: ${(basket['target_weight_total'] as num).toStringAsFixed(2)}%', style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
            ]),
          ),
        ],
      ),
    );
  }

  TradePerformance _portfolioPerformance(double? marketValue) =>
      TradePerformanceEngine.calculate(
        transactions: _transactions.values.expand((rows) => rows).toList(),
        endingMarketValue: marketValue,
        valuationDate: _quotesUpdatedAt ?? DateTime.now(),
      );

  TradePerformance _performance(String basketId, double? marketValue) =>
      TradePerformanceEngine.calculate(
        transactions: _transactions[basketId] ?? const [],
        endingMarketValue: marketValue,
        valuationDate: _quotesUpdatedAt ?? DateTime.now(),
      );

  Widget _metric(String label, String value, {Color? color}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
      const SizedBox(height: 3),
      Text(value, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: color ?? _ink)),
    ],
  );

  String _money(double value) => '₹${value.toStringAsFixed(2)}';
}
