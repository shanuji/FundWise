import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'portfolio_allocation.dart';
import 'portfolio_backup.dart';
import 'tradebook_importer.dart';
import 'basket_models.dart';
import 'market_data/market_price_provider.dart';
import 'market_data/yahoo_nse_price_provider.dart';
import 'portfolio_valuation.dart';

const _navy = Color(0xFF0B1B35);
const _blue = Color(0xFF126A91);
const _green = Color(0xFF168A68);
const _red = Color(0xFFCF4354);

class _Holding {
  final String symbol;
  final String isin;
  final double quantity;
  final double averageCost;
  final double costValue;
  final double realisedPnl;

  const _Holding({
    required this.symbol,
    required this.isin,
    required this.quantity,
    required this.averageCost,
    required this.costValue,
    required this.realisedPnl,
  });

  Map<String, Object?> toJson() => {
    'symbol': symbol, 'isin': isin, 'quantity': quantity,
    'averageCost': averageCost, 'costValue': costValue,
    'realisedPnl': realisedPnl,
  };

  factory _Holding.fromJson(Map<String, Object?> json) => _Holding(
    symbol: json['symbol'] as String,
    isin: (json['isin'] as String?) ?? '',
    quantity: (json['quantity'] as num).toDouble(),
    averageCost: (json['averageCost'] as num).toDouble(),
    costValue: (json['costValue'] as num).toDouble(),
    realisedPnl: (json['realisedPnl'] as num).toDouble(),
  );
}

class _Basket {
  final String id;
  final String name;
  const _Basket(this.id, this.name);
}

class PortfolioHoldingsPage extends StatefulWidget {
  final MarketPriceProvider? priceProvider;

  const PortfolioHoldingsPage({super.key, this.priceProvider});

  @override
  State<PortfolioHoldingsPage> createState() => _PortfolioHoldingsPageState();
}

class _PortfolioHoldingsPageState extends State<PortfolioHoldingsPage> {
  static const _holdingsKey = 'basktiq_portfolio_holdings_v1';
  static const _allocationsKey = 'basktiq_portfolio_allocations_v1';
  static const _basketsKey = 'basktiq_saved_target_baskets';

  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  final _holdings = <_Holding>[];
  late final MarketPriceProvider _priceProvider;
  final _quotes = <String, BasketPrice>{};
  final _staleQuoteSymbols = <String>{};
  DateTime? _quotesUpdatedAt;
  final _baskets = <_Basket>[];
  PortfolioAllocationBook _book = PortfolioAllocationBook();
  bool _busy = false;
  String? _notice;
  String? _error;
  DateTime? _importedAt;
  DateTime? _fromDate;
  DateTime? _toDate;
  int _tradeCount = 0;

  @override
  void dispose() {
    _priceProvider.close();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _priceProvider = widget.priceProvider ?? PersistedManualPriceProvider(
      fallback: YahooNsePriceProvider(),
    );
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final rawHoldings = jsonDecode(prefs.getString(_holdingsKey) ?? '[]') as List;
      final rawBaskets = jsonDecode(prefs.getString(_basketsKey) ?? '[]') as List;
      final rawBook = jsonDecode(prefs.getString(_allocationsKey) ?? '{}');
      final holdings = rawHoldings.map((e) => _Holding.fromJson(Map<String, Object?>.from(e as Map))).toList();
      final baskets = rawBaskets.map((e) {
        final map = Map<String, Object?>.from(e as Map);
        return _Basket(map['id'] as String, map['name'] as String);
      }).toList();
      if (!mounted) return;
      setState(() {
        _holdings..clear()..addAll(holdings);
        _baskets..clear()..addAll(baskets);
        _book = PortfolioAllocationBook.fromJson(rawBook);
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Saved portfolio data could not be read. Re-import the tradebook if needed.');
    }
  }

  Future<void> _refreshBaskets() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonDecode(prefs.getString(_basketsKey) ?? '[]') as List;
    final baskets = raw.map((e) {
      final map = Map<String, Object?>.from(e as Map);
      return _Basket(map['id'] as String, map['name'] as String);
    }).toList();
    if (mounted) setState(() { _baskets..clear()..addAll(baskets); });
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_holdingsKey, jsonEncode(_holdings.map((h) => h.toJson()).toList()));
    await prefs.setString(_allocationsKey, jsonEncode(_book.toJson()));
  }


  Future<void> _createBackup() async {
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final bytes = await PortfolioBackup.create();
      final stamp = DateFormat('yyyyMMdd-HHmm').format(DateTime.now());
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save BasktIQ backup',
        fileName: 'BasktIQ-backup-$stamp.json',
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: bytes,
      );
      if (mounted) {
        setState(() {
          _busy = false;
          _notice = path == null ? 'Backup cancelled.' : 'Backup saved successfully.';
        });
      }
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = 'Backup failed: $e'; });
    }
  }

  Future<void> _restoreBackup() async {
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['json'], withData: true,
      );
      if (picked == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final bytes = picked.files.single.bytes;
      if (bytes == null) throw const FormatException('Could not read the selected backup file.');
      // Validate every section before asking the user to confirm replacement.
      // This keeps malformed backups from triggering a destructive confirmation.
      PortfolioBackup.validate(bytes);
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Restore BasktIQ backup?'),
          content: const Text('This replaces the saved baskets, portfolio holdings, basket allocations and manual price overrides on this device. This cannot be undone unless you first create a backup of the current data.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Replace data')),
          ],
        ),
      );
      if (confirmed != true) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      await PortfolioBackup.restore(bytes);
      _quotes.clear();
      _staleQuoteSymbols.clear();
      _quotesUpdatedAt = null;
      await _load();
      if (mounted) setState(() { _busy = false; _notice = 'Backup restored. Saved baskets, holdings, allocations and manual prices have been reloaded.'; });
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = 'Restore failed: $e'; });
    }
  }

  Future<void> _importTradebook() async {
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['csv', 'xlsx'], withData: true,
      );
      if (picked == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final file = picked.files.single;
      final bytes = file.bytes;
      if (bytes == null) throw const FormatException('Could not read the selected file.');
      final imported = file.extension?.toLowerCase() == 'csv'
          ? TradebookImport.parseCsv(bytes)
          : TradebookImport.parseXlsx(bytes);
      if (imported.skippedRowCount > 0) {
        if (!mounted) return;
        final proceed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Incomplete tradebook detected'),
            content: Text(
              '${imported.skippedRowCount} executed buy/sell rows could not be imported because a symbol, date, quantity or price was missing or invalid. Replacing the current portfolio may therefore produce incorrect holdings and FIFO cost basis. Fix the source file and re-import, or explicitly continue with this incomplete snapshot.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel import'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Import anyway'),
              ),
            ],
          ),
        );
        if (proceed != true) {
          if (mounted) setState(() { _busy = false; _notice = 'Import cancelled. Existing portfolio was left unchanged.'; });
          return;
        }
      }
      final holdings = imported.positions
          .where((p) => p.netQuantity > 0)
          .map((p) => _Holding(
            symbol: p.symbol, isin: p.isin, quantity: p.netQuantity,
            averageCost: p.averageCost, costValue: p.costValue,
            realisedPnl: p.realisedPnl,
          )).toList()
        ..sort((a, b) => a.symbol.compareTo(b.symbol));
      if (!mounted) return;
      final shortPositions = imported.positions.where((p) => p.netQuantity < 0).length;
      final closedPositions = imported.positions.where((p) => p.netQuantity == 0).length;
      setState(() {
        // A complete tradebook is a replacement snapshot. Even when every
        // position is closed, clear the previous holdings rather than leaving
        // stale quantities and valuations on screen.
        _holdings..clear()..addAll(holdings);
        _quotes.clear();
        _staleQuoteSymbols.clear();
        _quotesUpdatedAt = null;
        _tradeCount = imported.trades.length;
        _fromDate = imported.fromDate;
        _toDate = imported.toDate;
        _importedAt = DateTime.now();
        _busy = false;
        _notice = (imported.skippedRowCount == 0
            ? 'Imported complete tradebook: '
            : 'Imported incomplete tradebook snapshot: ') +
            '${holdings.length} open long holdings from ' +
            imported.trades.length.toString() + ' valid executed trades. ' +
            'Existing basket allocations were preserved.' +
            (shortPositions > 0
                ? ' ${shortPositions} net short positions are not included in this long-only holdings view.'
                : '') +
            (closedPositions > 0
                ? ' ${closedPositions} symbols have no remaining position.'
                : '') +
            (imported.skippedRowCount > 0
                ? ' WARNING: ${imported.skippedRowCount} buy/sell rows were skipped because symbol, date, quantity or price was missing or invalid. Check the source file.'
                : '');
      });
      await _persist();
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = 'Tradebook import failed: ' + e.toString(); });
    }
  }

  Future<void> _refreshPrices() async {
    if (_holdings.isEmpty) {
      setState(() => _error = 'Import a tradebook before refreshing market prices.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = 'Fetching latest available NSE quotes…'; });
    try {
      final quotes = await _priceProvider.fetchQuotes(_holdings.map((h) => h.symbol).toList());
      if (!mounted) return;
      setState(() {
        // Keep the last known price visible when a provider temporarily fails,
        // but mark it stale so it cannot be mistaken for a fresh quote.
        _staleQuoteSymbols
          ..clear()
          ..addAll(_quotes.keys.where((symbol) => !quotes.containsKey(symbol)));
        _quotes.addAll(quotes);
        _quotesUpdatedAt = _latestQuoteTimestamp;
        _busy = false;
        final missing = _holdings.length - quotes.length;
        final sources = quotes.values.map((quote) => quote.source).toSet().join(', ');
        _notice = quotes.isEmpty
            ? 'No new quotes returned. Previous prices remain visible but are marked stale; check provider availability.'
            : 'Updated ${quotes.length} of ${_holdings.length} holdings from $sources. ${missing > 0 ? '$missing holdings did not return a new quote; any previous price is marked stale.' : 'All holdings returned a quote.'} Verify prices before trading.';
      });
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = 'Price refresh failed: $e'; });
    }
  }

  Future<void> _editManualPrice(_Holding holding) async {
    final savedOverrides = await PersistedManualPriceProvider.loadOverrides();
    if (!mounted) return;
    final currentPrice = _quotes[holding.symbol.toUpperCase()]?.price ??
        savedOverrides[holding.symbol.toUpperCase()];
    final controller = TextEditingController(
      text: currentPrice?.toStringAsFixed(2) ?? '',
    );
    final formKey = GlobalKey<FormState>();
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Manual price · ${holding.symbol}'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Price per share',
              prefixText: '₹ ',
              helperText: 'This override is saved on this device and takes priority over online quotes.',
            ),
            validator: (value) {
              final price = double.tryParse((value ?? '').trim());
              return price == null || !price.isFinite || price <= 0
                  ? 'Enter a positive valid price'
                  : null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'cancel'),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'clear'),
            child: const Text('Clear override'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(dialogContext, 'save');
              }
            },
            child: const Text('Save price'),
          ),
        ],
      ),
    );
    if (action == 'save') {
      try {
        final price = double.parse(controller.text.trim());
        await PersistedManualPriceProvider.saveOverride(holding.symbol, price);
        if (mounted) {
          setState(() {
            _quotes[holding.symbol.toUpperCase()] = BasketPrice(
              symbol: holding.symbol.toUpperCase(),
              price: price,
              fetchedAt: DateTime.now(),
              source: 'Manual override',
              isDelayed: null,
            );
            _staleQuoteSymbols.remove(holding.symbol.toUpperCase());
            _quotesUpdatedAt = _latestQuoteTimestamp;
            _notice = 'Manual price saved for ${holding.symbol}. It will take priority on future refreshes.';
            _error = null;
          });
        }
      } catch (e) {
        if (mounted) setState(() => _error = 'Could not save manual price: $e');
      }
    } else if (action == 'clear') {
      await PersistedManualPriceProvider.removeOverride(holding.symbol);
      if (mounted) {
        setState(() {
          _quotes.remove(holding.symbol.toUpperCase());
          _staleQuoteSymbols.remove(holding.symbol.toUpperCase());
          _quotesUpdatedAt = _latestQuoteTimestamp;
          _notice = 'Manual price cleared for ${holding.symbol}. Refresh prices to use the online provider.';
        });
      }
    }
    controller.dispose();
  }

  Future<void> _editAllocation(_Holding holding) async {
    await _refreshBaskets();
    if (_baskets.isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Save at least one basket in Build basket before allocating holdings.')),
      );
      return;
    }
    final existing = _book.allocationsFor(holding.symbol);
    final alreadyAssigned = existing.values.fold<int>(0, (sum, value) => sum + value);
    final unallocated = (holding.quantity.floor() - alreadyAssigned).clamp(0, holding.quantity.floor());
    // On the first allocation, preselect the full unallocated broker holding
    // in the first basket. The field remains editable and users can split it.
    final controllers = <String, TextEditingController>{
      for (var i = 0; i < _baskets.length; i++)
        _baskets[i].id: TextEditingController(
          // Keep previous assignments, then place any still-unallocated
          // shares in the first basket. The user can freely edit the split.
          text: ((existing[_baskets[i].id] ?? 0) +
                  (i == 0 ? unallocated : 0))
              .toString(),
        ),
    };
    final formKey = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Allocate ' + holding.symbol),
        content: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Broker holding: ' + holding.quantity.toStringAsFixed(0) +
                  ' shares. Enter the shares assigned to each virtual basket.'),
              const SizedBox(height: 12),
              for (final basket in _baskets)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextFormField(
                    controller: controllers[basket.id],
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: basket.name, suffixText: 'shares'),
                    validator: (value) {
                      final n = int.tryParse((value ?? '').trim());
                      return n == null || n < 0 ? 'Enter zero or a positive whole number' : null;
                    },
                  ),
                ),
              const Text('Total assigned shares cannot exceed the broker holding.', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () {
            if (formKey.currentState?.validate() ?? false) Navigator.pop(dialogContext, true);
          }, child: const Text('Save allocation')),
        ],
      ),
    );
    if (accepted == true) {
      final next = <String, int>{
        for (final entry in controllers.entries) entry.key: int.parse(entry.value.text.trim()),
      };
      try {
        _book.setAllocations(
          symbol: holding.symbol,
          holdingQuantity: holding.quantity.floor(),
          basketQuantities: next,
        );
        await _persist();
        if (mounted) setState(() { _error = null; _notice = 'Updated ' + holding.symbol + ' basket allocations.'; });
      } catch (e) {
        if (mounted) setState(() => _error = e.toString().replaceFirst('Invalid argument(s): ', ''));
      }
    }
    for (final controller in controllers.values) {
      controller.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalCost = _holdings.fold<double>(0, (sum, h) => sum + h.costValue);
    final valuation = PortfolioValuation.calculate(_holdings.map((h) => PortfolioValuationInput(
      symbol: h.symbol, quantity: h.quantity, costValue: h.costValue,
      marketPrice: _quotes[h.symbol.toUpperCase()]?.price,
    )).toList());
    final totalAssigned = _holdings.fold<int>(0, (sum, h) => sum + _book.allocatedQuantity(h.symbol));
    return Scaffold(
      backgroundColor: const Color(0xFFEAF5FF),
      appBar: AppBar(
        backgroundColor: Colors.white.withValues(alpha: .78),
        foregroundColor: _navy,
        title: const Text('Portfolio holdings', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(tooltip: 'Refresh saved baskets', onPressed: _refreshBaskets, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Card(child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('ZERODHA TRADEBOOK', style: TextStyle(fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: Color(0xFF58738B))),
              const SizedBox(height: 8),
              const Text('Import your executed trades', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: _navy)),
              const SizedBox(height: 5),
              const Text('Import the complete Zerodha Console tradebook in CSV or XLSX format. Holdings and FIFO cost basis are reconstructed on-device.', style: TextStyle(fontSize: 12, height: 1.4, color: Color(0xFF58738B))),
              const SizedBox(height: 12),
              FilledButton.icon(onPressed: _busy ? null : _importTradebook, icon: const Icon(Icons.upload_file_rounded), label: const Text('Import tradebook CSV / Excel')),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy || _holdings.isEmpty ? null : _refreshPrices,
                    icon: const Icon(Icons.show_chart_rounded, size: 17),
                    label: const Text('Refresh prices'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _createBackup,
                    icon: const Icon(Icons.backup_outlined, size: 17),
                    label: const Text('Backup data'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _restoreBackup,
                    icon: const Icon(Icons.restore_rounded, size: 17),
                    label: const Text('Restore backup'),
                  ),
                ],
              ),
              if (_busy) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator()),
              if (_importedAt != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    'Imported ' + _tradeCount.toString() + ' trades • ' +
                    (_fromDate == null ? '' : DateFormat('dd MMM yyyy').format(_fromDate!)) + ' – ' +
                    (_toDate == null ? '' : DateFormat('dd MMM yyyy').format(_toDate!)) + ' • ' +
                    DateFormat('dd MMM yyyy, hh:mm a').format(_importedAt!),
                    style: const TextStyle(fontSize: 11, color: Color(0xFF58738B)),
                  ),
                ),
            ]),
          )),
          if (_notice != null) _message(_notice!, _blue),
          if (_error != null) _message(_error!, _red),
          if (_holdings.isEmpty)
            Padding(
              padding: const EdgeInsets.all(28),
              child: Column(children: [
                const Icon(Icons.account_balance_wallet_outlined, size: 44, color: _blue),
                const SizedBox(height: 10),
                Text(
                  _importedAt == null ? 'No portfolio imported yet' : 'No open long holdings',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _navy),
                ),
                const SizedBox(height: 5),
                Text(
                  _importedAt == null
                      ? 'Import a Zerodha tradebook to see holdings and allocate shares to baskets.'
                      : 'The latest complete tradebook contains no remaining long positions. Your previous holdings snapshot has been cleared.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xFF58738B)),
                ),
              ]),
            )
          else ...[
            Card(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('PORTFOLIO SNAPSHOT', style: TextStyle(fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: Color(0xFF58738B))),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: _metric('Open holdings', _holdings.length.toString())),
                  Expanded(child: _metric('Cost value', _money.format(totalCost))),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: _metric('Market value', _money.format(valuation.marketValue))),
                  Expanded(child: _metric('Unrealised P&L', _money.format(valuation.unrealisedPnl))),
                ]),
                const SizedBox(height: 8),
                Text(_baskets.length.toString() + ' saved baskets available for allocation', style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
                const SizedBox(height: 5),
                Text(valuation.unpricedCount == _holdings.length ? 'Market prices not loaded' : '${valuation.pricedCount} of ${_holdings.length} holdings priced • P&L on priced holdings only', style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
                if (_quotesUpdatedAt != null) Text('Latest quote ${DateFormat('dd MMM, hh:mm a').format(_quotesUpdatedAt!)} • ${_quotes.values.map((quote) => quote.source).toSet().join(', ')}', style: const TextStyle(fontSize: 10, color: Color(0xFF7891A3))),
              ]),
            )),
            if (_baskets.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Text('VIRTUAL BASKET PERFORMANCE', style: TextStyle(fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: Color(0xFF58738B))),
              const SizedBox(height: 8),
              for (final basket in _baskets) _basketPerformanceCard(basket),
            ],
            const SizedBox(height: 10),
            const Text('BROKER HOLDINGS', style: TextStyle(fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: Color(0xFF58738B))),
            const SizedBox(height: 8),
            for (final holding in _holdings) _holdingCard(holding),
          ],
        ],
      ),
    );
  }



  Widget _basketPerformanceCard(_Basket basket) {
    final valuation = PortfolioBasketValuation.calculate(_holdings.map((holding) {
      final allocated = _book.allocationsFor(holding.symbol)[basket.id] ?? 0;
      return PortfolioBasketHoldingInput(
        allocatedQuantity: allocated,
        averageCost: holding.averageCost,
        marketPrice: _quotes[holding.symbol.toUpperCase()]?.price,
      );
    }).toList());
    final pnlColor = valuation.unrealisedPnl >= 0 ? _green : _red;
    final hasOverallocated = _holdings.any((holding) =>
        _book.allocatedQuantity(holding.symbol) > holding.quantity.floor());
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(basket.name, style: const TextStyle(fontWeight: FontWeight.w800, color: _navy)),
          const SizedBox(height: 8),
          if (valuation.allocatedShares == 0)
            const Text('No shares allocated to this basket yet.', style: TextStyle(fontSize: 11, color: Color(0xFF7891A3)))
          else ...[
            Row(children: [
              Expanded(child: _metric('Allocated shares', valuation.allocatedShares.toString())),
              Expanded(child: _metric('Market value', _money.format(valuation.marketValue))),
              Expanded(child: _metric('Unrealised P&L', _money.format(valuation.unrealisedPnl))),
            ]),
            const SizedBox(height: 5),
            Text(
              valuation.unpricedPositions == 0
                  ? '${valuation.pricedPositions} positions priced'
                  : '${valuation.pricedPositions} of ${valuation.pricedPositions + valuation.unpricedPositions} positions priced • P&L excludes unpriced positions',
              style: TextStyle(fontSize: 10, color: pnlColor),
            ),
            if (hasOverallocated)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('Warning: broker holdings are over-allocated. Reduce assigned shares; this basket value may exceed the actual position.', style: TextStyle(fontSize: 10, color: _red)),
              ),
          ],
        ]),
      ),
    );
  }

  DateTime? get _latestQuoteTimestamp {
    if (_quotes.isEmpty) return null;
    return _quotes.values
        .map((quote) => quote.fetchedAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
  }

  List<Widget> _holdingValuationWidgets(_Holding holding) {
    final quote = _quotes[holding.symbol.toUpperCase()];
    if (quote == null) {
      return [const Text('Market price unavailable • refresh to value this holding', style: TextStyle(fontSize: 11, color: Color(0xFF7891A3)))];
    }
    final value = PortfolioValuation.calculate([PortfolioValuationInput(
      symbol: holding.symbol, quantity: holding.quantity,
      costValue: holding.costValue, marketPrice: quote.price,
    )]);
    final pnlColor = value.unrealisedPnl >= 0 ? _green : _red;
    return [
      Wrap(spacing: 14, runSpacing: 6, children: [
        Text('LTP ' + _money.format(quote.price), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _navy)),
        Text('Market value ' + _money.format(value.marketValue), style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
        Text('Unrealised P&L ' + _money.format(value.unrealisedPnl), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: pnlColor)),
      ]),
      const SizedBox(height: 3),
      Text(
        'Quote: ${DateFormat('dd MMM yyyy, hh:mm a').format(quote.fetchedAt)} • ${quote.source}',
        style: const TextStyle(fontSize: 9, color: Color(0xFF7891A3)),
      ),
      if (_staleQuoteSymbols.contains(holding.symbol.toUpperCase()))
        const Padding(
          padding: EdgeInsets.only(top: 3),
          child: Text(
            'STALE PRICE • latest refresh did not return a newer quote',
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: _red),
          ),
        ),
      const SizedBox(height: 7),
    ];
  }

  Widget _holdingCard(_Holding holding) {
    final qty = holding.quantity.floor();
    final assigned = _book.allocatedQuantity(holding.symbol);
    final unallocated = qty - assigned;
    final allocations = _book.allocationsFor(holding.symbol);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(holding.symbol, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _navy)),
              if (holding.isin.isNotEmpty) Text(holding.isin, style: const TextStyle(fontSize: 10, color: Color(0xFF7891A3))),
            ])),
            Text(qty.toString() + ' shares', style: const TextStyle(fontWeight: FontWeight.w800, color: _navy)),
          ]),
          const SizedBox(height: 8),
          ..._holdingValuationWidgets(holding),
          Wrap(spacing: 14, runSpacing: 6, children: [
            Text('Avg cost ' + _money.format(holding.averageCost), style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
            Text('Cost value ' + _money.format(holding.costValue), style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
            Text('Realised P&L ' + _money.format(holding.realisedPnl), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: holding.realisedPnl >= 0 ? _green : _red)),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: Text('Unallocated: ' + unallocated.toString() + ' / ' + qty.toString(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: unallocated < 0 ? _red : _green))),
            OutlinedButton.icon(onPressed: () => _editManualPrice(holding), icon: const Icon(Icons.edit_note_rounded, size: 16), label: const Text('Price')),
            OutlinedButton.icon(onPressed: () => _editAllocation(holding), icon: const Icon(Icons.account_tree_outlined, size: 16), label: const Text('Allocate')),
          ]),
          if (allocations.isNotEmpty) ...[
            const Divider(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final entry in allocations.entries)
                Chip(visualDensity: VisualDensity.compact, label: Text(_basketName(entry.key) + ': ' + entry.value.toString())),
            ]),
          ],
          if (unallocated < 0)
            const Text('Over-allocated: reduce basket assignments to match the latest broker holding.', style: TextStyle(color: _red, fontSize: 11)),
        ]),
      ),
    );
  }

  String _basketName(String id) {
    for (final basket in _baskets) {
      if (basket.id == id) return basket.name;
    }
    return 'Archived basket';
  }

  Widget _metric(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF58738B))),
      const SizedBox(height: 4),
      Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _navy)),
    ],
  );

  Widget _message(String text, Color color) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: color.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
    child: Text(text, style: TextStyle(color: color, fontSize: 12)),
  );
}
