import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'basket_models.dart';
import 'data/basktiq_ledger.dart';
import 'rebalance_engine.dart';
import 'market_data/yahoo_nse_price_provider.dart';
import 'nse_symbol_lookup.dart';

const _navy = Color(0xFF0B1B35);
const _blue = Color(0xFF126A91);
const _green = Color(0xFF168A68);
const _red = Color(0xFFCF4354);

class RebalancePage extends StatefulWidget {
  const RebalancePage({super.key});

  @override
  State<RebalancePage> createState() => _RebalancePageState();
}

class _RebalancePageState extends State<RebalancePage> {
  final _ledger = BasktIqLedger.instance;
  final _engine = const RebalanceEngine();
  final _priceProvider = YahooNsePriceProvider();
  final _cash = TextEditingController(text: '0');
  final Map<String, TextEditingController> _prices = {};
  final Map<String, TextEditingController> _shareQuantities = {};
  List<Map<String, Object?>> _baskets = [];
  List<Map<String, Object?>> _targets = [];
  List<Map<String, Object?>> _holdings = [];
  List<Map<String, Object?>> _savedPlans = [];
  String? _basketId;
  RebalanceMode _mode = RebalanceMode.full;
  bool _showShares = false;
  String _weightingMode = 'Custom weighted';
  RebalancePlan? _plan;
  String? _savedPlanId;
  bool _loading = true;
  String? _error;
  String? _note;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _priceProvider.close();
    _cash.dispose();
    for (final c in _prices.values) { c.dispose(); }
    for (final c in _shareQuantities.values) { c.dispose(); }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final baskets = await _ledger.listBaskets();
      if (!mounted) return;
      setState(() {
        _baskets = baskets;
        _basketId ??= baskets.isEmpty ? null : baskets.first['id'] as String;
      });
      if (_basketId != null) await _loadBasket(_basketId!);
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.toString(); });
    }
  }

  String _rowKey(Map<String, Object?> row) => RebalanceEngine.keyFor(
        (row['exchange'] as String?) ?? 'NSE',
        row['symbol'] as String,
      );

  Future<void> _loadBasket(String id) async {
    final targets = await _ledger.basketTargets(id);
    final holdings = await _ledger.basketHoldings(id);
    final savedPlans = await _ledger.rebalancePlans(id);
    final symbols = <String>{
      ...targets.map(_rowKey),
      ...holdings.map(_rowKey),
    };
    for (final stale in _prices.keys.where((key) => !symbols.contains(key)).toList()) {
      _prices.remove(stale)?.dispose();
    }
    for (final symbol in symbols) {
      _prices.putIfAbsent(symbol, () => TextEditingController());
      _shareQuantities.putIfAbsent(symbol, () => TextEditingController());
    }
    if (!mounted) return;
    for (final controller in _shareQuantities.values) { controller.clear(); }
    setState(() {
      _targets = targets;
      _holdings = holdings;
      _savedPlans = savedPlans;
      _plan = null;
      _savedPlanId = null;
      _error = null;
      _note = 'Enter a verified price for every target and existing holding. Prices are not assumed live.';
    });
  }

  Future<void> _refreshQuotes() async {
    final symbolsByExchange = <String, List<String>>{};
    for (final row in [..._targets, ..._holdings]) {
      final exchange = ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
      symbolsByExchange.putIfAbsent(exchange, () => <String>[]);
      symbolsByExchange[exchange]!.add((row['symbol'] as String).trim().toUpperCase());
    }
    if (symbolsByExchange.keys.any((exchange) => exchange != 'NSE' && exchange != 'BSE')) {
      setState(() => _error = 'Only NSE and BSE cash-equity quotes are supported.');
      return;
    }
    final requested = symbolsByExchange.values.fold<int>(0, (sum, rows) => sum + rows.toSet().length);
    if (requested == 0) return;
    setState(() { _loading = true; _error = null; _note = 'Fetching unofficial NSE/BSE quotes…'; });
    try {
      final quotes = await _priceProvider.fetchQuotesByExchange(symbolsByExchange);
      if (!mounted) return;
      setState(() {
        for (final entry in quotes.entries) {
          _prices[entry.key]?.text = entry.value.price.toStringAsFixed(2);
        }
        _loading = false;
        _note = quotes.isEmpty
            ? 'No quotes returned. Enter verified prices manually; no values were assumed.'
            : 'Updated ${quotes.length}/${requested} exchange-specific Yahoo Finance quotes (unofficial). Verify timestamps and prices before trading.';
      });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = 'Quote refresh failed: $e'; });
    }
  }


  Future<void> _importTargetScreenshot() async {
    setState(() { _loading = true; _error = null; _note = 'Reading target weights from screenshot…'; _plan = null; });
    try {
      final picked = await FilePicker.platform.pickFiles(type: FileType.image);
      if (picked == null || picked.files.single.path == null) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      try {
        final image = InputImage.fromFilePath(picked.files.single.path!);
        final result = await recognizer.processImage(image);
        final lines = <TextLine>[for (final block in result.blocks) ...block.lines]
          ..sort((a, b) => a.boundingBox.center.dy.compareTo(b.boundingBox.center.dy));
        final pattern = RegExp(r'([0-9]{1,3}(?:[.,][0-9]+)?)\s*%');
        final extracted = <Map<String, Object?>>[];
        final seen = <String>{};
        for (final line in lines) {
          final match = pattern.firstMatch(line.text);
          if (match == null) continue;
          final weight = double.tryParse(match.group(1)!.replaceAll(',', '.'));
          if (weight == null || weight <= 0 || weight > 100) continue;
          var company = line.text.substring(0, match.start).trim();
          company = company.replaceAll(RegExp(r'^[^A-Za-z0-9]+'), '').trim();
          if (company.length < 3) continue;
          final symbol = NseSymbolLookup.knownSymbol(company) ?? await NseSymbolLookup.resolve(company);
          if (symbol == null || !seen.add(symbol)) continue;
          extracted.add({'symbol': symbol, 'company_name': company, 'target_weight': weight});
        }
        if (!mounted) return;
        if (extracted.isEmpty) {
          setState(() { _loading = false; _error = 'No stock rows with readable percentage weights were found. Try a clearer constituent table screenshot.'; });
          return;
        }
        final holdings = await _ledger.basketHoldings(_basketId!);
        final savedTargets = await _ledger.basketTargets(_basketId!);
        final extractedSymbols = extracted.map((r) => (r['symbol'] as String).toUpperCase()).toSet();
        final extractedWeight = extracted.fold<double>(
          0, (sum, row) => sum + (row['target_weight'] as num).toDouble());
        final retained = savedTargets.where((row) =>
          !extractedSymbols.contains((row['symbol'] as String).toUpperCase())).toList();
        final retainedWeight = retained.fold<double>(
          0, (sum, row) => sum + (row['target_weight'] as num).toDouble());
        if (extractedWeight > 100.0001 ||
            (retained.isNotEmpty && extractedWeight >= 100)) {
          throw StateError('Imported rows leave no allocation for other saved constituents.');
        }
        final merged = <Map<String, Object?>>[
          ...extracted,
          if (retained.isNotEmpty && retainedWeight > 0)
            ...retained.map((row) => <String, Object?>{
              'symbol': row['symbol'],
              'exchange': row['exchange'] ?? 'NSE',
              'company_name': row['company_name'] ?? row['symbol'],
              'target_weight': (row['target_weight'] as num).toDouble() *
                (100 - extractedWeight) / retainedWeight,
            }),
        ];
        final symbols = <String>{
          ...merged.map(_rowKey),
          ...holdings.map(_rowKey),
        };
        for (final symbol in symbols) {
          _prices.putIfAbsent(symbol, () => TextEditingController());
          _shareQuantities.putIfAbsent(symbol, () => TextEditingController());
        }
        setState(() {
          _targets = merged;
          _holdings = holdings;
          _loading = false;
          _plan = null;
          _note = 'Read ${extracted.length} constituents. Unmentioned saved constituents were retained and their weights scaled proportionally to keep the 100% target total. Review all rows before calculating.';
        });
      } finally {
        await recognizer.close();
      }
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = 'Screenshot import failed: $e'; });
    }
  }

  void _calculate() {
    try {
       final targetLines = _targets.map((row) => BasketConstituent(
        symbol: row['symbol'] as String,
        name: row['company_name'] as String,
        targetWeight: (row['target_weight'] as num).toDouble(),
        exchange: (row['exchange'] as String?) ?? 'NSE',
      )).toList();
      final quantities = <String, int>{};
      for (final row in _holdings) {
        quantities[_rowKey(row)] = (row['quantity'] as num).toInt();
      }
      final symbols = <String>{
        ...targetLines.map((e) => e.allocationKey),
        ...quantities.keys,
      };
      final prices = <String, double>{};
      for (final symbol in symbols) {
        final value = double.tryParse(_prices[symbol]?.text.trim() ?? '');
        if (value == null || !value.isFinite || value <= 0) {
          throw StateError('Enter a valid price for $symbol.');
        }
        prices[symbol] = value;
      }
      final cash = double.tryParse(_cash.text.trim());
      if (cash == null || !cash.isFinite || cash < 0) {
        throw StateError('Enter valid additional cash.');
      }
      final plan = _engine.calculate(
        targets: targetLines,
        currentQuantities: quantities,
        prices: prices,
        additionalCash: cash,
        mode: _mode,
      );
      setState(() { _plan = plan; _savedPlanId = null; _error = null; _note = 'Proposal only. No orders have been placed and holdings have not changed.'; });
    } catch (e) {
      setState(() { _plan = null; _error = e.toString(); });
    }
  }


  Future<void> _saveProposal() async {
    final plan = _plan;
    final basketId = _basketId;
    if (plan == null || basketId == null || _loading) return;
    final planId = 'RB-$basketId-${DateTime.now().microsecondsSinceEpoch}';
    setState(() { _loading = true; _error = null; });
    try {
      await _ledger.saveRebalanceProposal(
        planId: planId,
        basketId: basketId,
        mode: plan.mode == RebalanceMode.full ? 'full' : 'buy-only',
        startingHoldingsValue: plan.startingHoldingsValue,
        additionalCash: plan.additionalCash,
        sellProceeds: plan.sellProceeds,
        buyValue: plan.buyValue,
        cashRemaining: plan.cashRemaining,
        createdAt: DateTime.now(),
        lines: plan.lines.map((line) {
          final exchange = line.constituent.exchange.toUpperCase();
          final symbol = line.constituent.symbol.toUpperCase();
          final key = RebalanceEngine.keyFor(exchange, symbol);
          final price = double.parse(_prices[key]!.text.trim());
          return <String, Object?>{
            'symbol': symbol,
            'exchange': exchange,
            'company_name': line.constituent.name,
            'target_weight': line.constituent.targetWeight,
            'reference_price': price,
            'current_quantity': line.currentQuantity,
            'target_value': line.targetValue,
            'proposed_buy': line.proposedBuy,
            'proposed_sell': line.proposedSell,
            'projected_quantity': line.projectedQuantity,
            'projected_value': line.projectedValue,
          };
        }).toList(),
      );
      final savedPlans = await _ledger.rebalancePlans(basketId);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _savedPlanId = planId;
        _savedPlans = savedPlans;
        _note = 'Proposal saved locally. Holdings and cash are unchanged; record broker-confirmed fills separately.';
      });
    } catch (e) {
      if (mounted) setState(() {
        _loading = false;
        _error = 'Could not save rebalance proposal: $e';
      });
    }
  }


  Future<void> _recordPlanFill(
    Map<String, Object?> plan,
    Map<String, Object?> line,
    String side,
  ) async {
    final quantity = TextEditingController();
    final price = TextEditingController(text: (line['reference_price'] as num).toStringAsFixed(2));
    final charges = TextEditingController(text: '0');
    final reference = TextEditingController();
    final allowed = (line[side == 'BUY' ? 'proposed_buy' : 'proposed_sell'] as num).toInt();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Record broker-confirmed $side'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${line['symbol']} · ${line['exchange']}  |  Up to $allowed shares'),
            const SizedBox(height: 12),
            TextField(controller: quantity, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Filled quantity')),
            TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Average execution price (₹)')),
            TextField(controller: charges, keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Brokerage + taxes (₹)')),
            TextField(controller: reference,
              decoration: const InputDecoration(labelText: 'Unique broker trade reference (not order ID)')),
            const SizedBox(height: 8),
            const Text('Enter only an executed fill from your broker. This does not place an order.',
              style: TextStyle(fontSize: 11, color: Color(0xFF58738B))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, {
            'quantity': quantity.text.trim(), 'price': price.text.trim(),
            'charges': charges.text.trim(), 'reference': reference.text.trim(),
          }), child: const Text('Save fill')),
        ],
      ),
    );
    quantity.dispose();
    price.dispose();
    charges.dispose();
    reference.dispose();
    if (result == null) return;
    final qty = int.tryParse(result['quantity'] ?? '');
    final fillPrice = double.tryParse(result['price'] ?? '');
    final fillCharges = double.tryParse(result['charges'] ?? '');
    final sourceRef = result['reference'] ?? '';
    if (qty == null || fillPrice == null || fillCharges == null || sourceRef.isEmpty) {
      setState(() => _error = 'Enter a whole-share quantity, valid price, charges and broker reference.');
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final txId = 'RBF-${DateTime.now().microsecondsSinceEpoch}';
      await _ledger.recordRebalanceFill(
        transactionId: txId,
        sourceTradeId: sourceRef,
        planId: plan['id'] as String,
        symbol: line['symbol'] as String,
        exchange: line['exchange'] as String,
        side: side,
        quantity: qty,
        price: fillPrice,
        charges: fillCharges,
        executedAt: DateTime.now(),
      );
      await _loadBasket(_basketId!);
      if (mounted) setState(() {
        _loading = false;
        _note = 'Broker-confirmed $side fill saved. Holdings, transaction history and wallet cash were updated.';
      });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = 'Could not record fill: $e'; });
    }
  }

  Future<void> _cancelPlan(Map<String, Object?> plan) async {
    final planId = plan['id'] as String;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel remaining trades?'),
        content: const Text(
          'This stops further fills against this proposal. Any fills already recorded remain in your holdings, transaction history and cash ledger; they will not be reversed.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep plan')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cancel remaining')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() { _loading = true; _error = null; });
    try {
      await _ledger.cancelRebalancePlan(planId);
      await _loadBasket(_basketId!);
      if (mounted) setState(() {
        _loading = false;
        _note = 'Remaining trades cancelled. Previously recorded fills were retained.';
      });
    } catch (e) {
      if (mounted) setState(() {
        _loading = false;
        _error = 'Could not cancel proposal: $e';
      });
    }
  }

  Future<Map<String, Object?>> _planSnapshot(String planId) async {
    final results = await Future.wait([
      _ledger.rebalancePlanLines(planId),
      _ledger.rebalancePlanFills(planId),
    ]);
    return {'lines': results[0], 'fills': results[1]};
  }

  int? _targetQuantity(Map<String, Object?> row) {
    var total = double.tryParse(_cash.text.trim()) ?? 0;
    for (final holding in _holdings) {
      final symbol = _rowKey(holding);
      final price = double.tryParse(_prices[symbol]?.text.trim() ?? '');
      if (price == null || price <= 0) return null;
      total += (holding['quantity'] as num).toDouble() * price;
    }
    final symbol = _rowKey(row);
    final price = double.tryParse(_prices[symbol]?.text.trim() ?? '');
    if (price == null || price <= 0 || total <= 0) return null;
    final weight = (row['target_weight'] as num).toDouble();
    return (total * weight / 100 / price).floor();
  }

  Future<void> _saveTargetWeights() async {
    if (_basketId == null || _targets.isEmpty) return;
    final total = _targets.fold<double>(
      0, (sum, row) => sum + (row['target_weight'] as num).toDouble());
    if ((total - 100).abs() > 0.05) {
      setState(() => _error = 'Target weights must total 100%. Current total: ${total.toStringAsFixed(2)}%.');
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      for (final row in _targets) {
        await _ledger.upsertSecurity(
          symbol: (row['symbol'] as String).toUpperCase(),
          exchange: ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase(),
          companyName: (row['company_name'] as String?) ?? (row['symbol'] as String),
        );
      }
      final version = await _ledger.saveBasketTargets(
        basketId: _basketId!,
        targets: _targets.map((row) => <String, Object?>{
          'symbol': (row['symbol'] as String).toUpperCase(),
          'exchange': ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase(),
          'target_weight': (row['target_weight'] as num).toDouble(),
        }).toList(),
        effectiveAt: DateTime.now(),
      );
      await _loadBasket(_basketId!);
      if (mounted) setState(() {
        _loading = false;
        _note = 'Saved target allocation as version $version. Existing versions are retained.';
      });
    } catch (error) {
      if (mounted) setState(() { _loading = false; _error = 'Could not save target allocation: $error'; });
    }
  }

  double _targetPortfolioValue() {
    var total = double.tryParse(_cash.text.trim()) ?? 0;
    for (final holding in _holdings) {
      final symbol = (holding['symbol'] as String).toUpperCase();
      final price = double.tryParse(_prices[symbol]?.text.trim() ?? '');
      if (price == null || price <= 0) return 0;
      total += (holding['quantity'] as num).toDouble() * price;
    }
    return total;
  }

  String _rupees(double v) => '₹${v.toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 32),
        children: [
          const Text('Rebalance', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: _navy)),
          const SizedBox(height: 4),
          const Text('Preview buys and sells before you place any orders', style: TextStyle(color: Color(0xFF58738B))),
          const SizedBox(height: 18),
          if (_loading) const Center(child: CircularProgressIndicator()),
          if (!_loading && _baskets.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('Create and save a basket first.'))),
          if (_baskets.isNotEmpty) ...[
            DropdownButtonFormField<String>(
              value: _basketId,
              decoration: const InputDecoration(labelText: 'Basket'),
              items: _baskets.map((b) => DropdownMenuItem(value: b['id'] as String, child: Text(b['name'] as String))).toList(),
              onChanged: (id) async { if (id == null) return; setState(() => _basketId = id); await _loadBasket(id); },
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _loading ? null : _importTargetScreenshot,
              icon: const Icon(Icons.image_search_rounded),
              label: const Text('Upload target-weight screenshot'),
            ),
            const SizedBox(height: 12),
            SegmentedButton<RebalanceMode>(
              segments: const [
                ButtonSegment(value: RebalanceMode.full, label: Text('Full rebalance'), icon: Icon(Icons.sync_alt_rounded)),
                ButtonSegment(value: RebalanceMode.buyOnly, label: Text('Buy only'), icon: Icon(Icons.add_shopping_cart_rounded)),
              ],
              selected: {_mode},
              onSelectionChanged: (v) => setState(() { _mode = v.first; _plan = null; }),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _cash,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Additional cash (₹)', helperText: 'This is cash allocated to this proposal, not an automatic wallet withdrawal.'),
              onChanged: (_) => setState(() => _plan = null),
            ),
            const SizedBox(height: 16),
            Row(children: [
              const Expanded(child: Text('Target allocation', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _navy))),
              PopupMenuButton<String>(
                tooltip: 'Weighting method',
                initialValue: _weightingMode,
                onSelected: (value) {
                  if (value == 'Market cap weighted') {
                    setState(() => _note = 'Market-cap weighting needs verified market-cap data. It is not enabled yet; choose equal or custom weights.');
                    return;
                  }
                  setState(() {
                    _weightingMode = value;
                    if (value == 'Equi-weighted' && _targets.isNotEmpty) {
                      final each = 100.0 / _targets.length;
                      for (final row in _targets) {
                        row['target_weight'] = each;
                      }
                    }
                    _plan = null;
                  });
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(value: 'Equi-weighted', child: Text('Equi-weighted')),
                  const PopupMenuItem(value: 'Market cap weighted', enabled: false, child: Text('Market cap weighted (coming later)')),
                  const PopupMenuItem(value: 'Custom weighted', child: Text('Custom weighted')),
                ],
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(_weightingMode, style: const TextStyle(color: _blue, fontWeight: FontWeight.w700)),
                  const Icon(Icons.arrow_drop_down),
                ]),
              ),
            ]),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Weights')),
                ButtonSegment(value: true, label: Text('Shares')),
              ],
              selected: {_showShares},
              onSelectionChanged: (value) => setState(() {
              _showShares = value.first;
              if (_showShares) {
                for (final row in _targets) {
                  final symbol = _rowKey(row);
                  _shareQuantities[symbol]?.text = (_targetQuantity(row) ?? 0).toString();
                }
              }
            }),
            ),
            const SizedBox(height: 8),
            ..._targets.asMap().entries.map((entry) {
              final row = entry.value;
              final symbol = row['symbol'] as String;
              final quantity = _targetQuantity(row);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  Expanded(flex: 5, child: Text('${row['company_name']}\n$symbol · ${(row['exchange'] as String?) ?? 'NSE'}', style: const TextStyle(fontWeight: FontWeight.w700, color: _navy))),
                  SizedBox(width: 88, child: _showShares
                    ? TextField(
                        controller: _shareQuantities[_rowKey(row)],
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(suffixText: 'qty', isDense: true),
                        onChanged: (value) {
                          final shares = int.tryParse(value);
                          if (shares == null || shares < 0) return;
                          final values = <String, double>{};
                          var totalValue = 0.0;
                          for (final target in _targets) {
                            final targetSymbol = _rowKey(target);
                            final price = double.tryParse(_prices[targetSymbol]?.text.trim() ?? '');
                            if (price == null || !price.isFinite || price <= 0) return;
                            final quantity = targetSymbol == _rowKey(row)
                                ? shares
                                : int.tryParse(_shareQuantities[targetSymbol]?.text.trim() ?? '') ??
                                    _targetQuantity(target) ?? 0;
                            final value = quantity * price;
                            values[targetSymbol] = value;
                            totalValue += value;
                          }
                          if (totalValue <= 0) return;
                          setState(() {
                            for (final target in _targets) {
                              final targetSymbol = _rowKey(target);
                              target['target_weight'] = values[targetSymbol]! / totalValue * 100;
                            }
                            // Keep the displayed allocation at exactly 100% despite rounding drift.
                            final sum = _targets.fold<double>(
                              0, (total, target) => total + (target['target_weight'] as num).toDouble());
                            if (_targets.isNotEmpty) {
                              _targets.last['target_weight'] =
                                  (_targets.last['target_weight'] as num).toDouble() + 100 - sum;
                            }
                            _plan = null;
                            _weightingMode = 'Custom weighted';
                          });
                        },
                      )
                    : TextFormField(
                        key: ValueKey('weight-$symbol-${row['target_weight']}'),
                        initialValue: (row['target_weight'] as num).toStringAsFixed(2),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(suffixText: '%', isDense: true),
                        onChanged: (value) {
                          final weight = double.tryParse(value);
                          if (weight == null || weight <= 0 || weight > 100) return;
                          setState(() { row['target_weight'] = weight; _plan = null; _weightingMode = 'Custom weighted'; });
                        },
                      )),
                  const SizedBox(width: 10),
                  Expanded(flex: 3, child: Text(quantity == null ? '— shares' : (_showShares ? 'Target qty' : '$quantity shares'), textAlign: TextAlign.end, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _blue))),
                ]),
              );
            }),
            const SizedBox(height: 4),
            Text('Target total: ${_targets.fold<double>(0, (sum, row) => sum + (row['target_weight'] as num).toDouble()).toStringAsFixed(2)}%', style: const TextStyle(fontWeight: FontWeight.w800, color: _blue)),
            const SizedBox(height: 16),
            const Text('Prices for calculation', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _navy)),
            const SizedBox(height: 4),
            const Text('Enter or verify each price. Existing holdings outside the current target also need a price for full liquidation.', style: TextStyle(fontSize: 12, color: Color(0xFF58738B))),
            const SizedBox(height: 8),
            ..._prices.entries.map((entry) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                controller: entry.value,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: '${entry.key} price (₹)', prefixIcon: const Icon(Icons.currency_rupee_rounded)),
                onChanged: (_) => setState(() => _plan = null),
              ),
            )),
            const SizedBox(height: 8),
            OutlinedButton.icon(onPressed: _loading ? null : _refreshQuotes, icon: const Icon(Icons.refresh_rounded), label: const Text('Fetch indicative quotes')),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: OutlinedButton.icon(
                onPressed: _loading || _targets.isEmpty ? null : _saveTargetWeights,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Save targets'),
              )),
              const SizedBox(width: 10),
              Expanded(child: FilledButton.icon(
                onPressed: _targets.isEmpty ? null : _calculate,
                icon: const Icon(Icons.calculate_rounded),
                label: const Text('Calculate'),
              )),
            ]),
          ],
          if (_savedPlans.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text('SAVED PROPOSALS & EXECUTION', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: _navy)),
            const SizedBox(height: 8),
            ..._savedPlans.map((saved) => FutureBuilder<Map<String, Object?>>(
              future: _planSnapshot(saved['id'] as String),
              builder: (context, snapshot) {
                final details = snapshot.data ?? const <String, Object?>{};
                final lines = (details['lines'] as List<Map<String, Object?>>?) ?? const <Map<String, Object?>>[];
                final fills = (details['fills'] as List<Map<String, Object?>>?) ?? const <Map<String, Object?>>[];
                final status = saved['status'] as String;
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text(saved['id'] as String, style: const TextStyle(fontWeight: FontWeight.w800, color: _navy))),
                        Text(status, style: TextStyle(fontWeight: FontWeight.w900,
                          color: status == 'EXECUTED' ? _green : status == 'CANCELLED' ? _red : _blue)),
                      ]),
                      Text('${saved['mode']} · Created ${saved['created_at']}',
                        style: const TextStyle(fontSize: 10, color: Color(0xFF58738B))),
                      if (status == 'PROPOSED' || status == 'APPROVED' || status == 'PARTIAL')
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: _loading ? null : () => _cancelPlan(saved),
                            icon: const Icon(Icons.cancel_outlined, color: _red, size: 18),
                            label: const Text('Cancel remaining trades'),
                          ),
                        ),
                      if (snapshot.connectionState == ConnectionState.waiting)
                        const LinearProgressIndicator()
                      else
                        ...lines.map((line) {
                          final buys = (line['proposed_buy'] as num).toInt();
                          final sells = (line['proposed_sell'] as num).toInt();
                          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Divider(height: 18),
                            Text('${line['company_name']} · ${line['symbol']} (${line['exchange']})',
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                            Builder(builder: (context) {
                              final matching = fills.where((fill) =>
                                fill['symbol'] == line['symbol'] &&
                                fill['exchange'] == line['exchange']).toList();
                              final bought = matching.where((fill) => fill['side'] == 'BUY')
                                .fold<int>(0, (sum, fill) => sum + (fill['quantity'] as num).toInt());
                              final sold = matching.where((fill) => fill['side'] == 'SELL')
                                .fold<int>(0, (sum, fill) => sum + (fill['quantity'] as num).toInt());
                              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('BUY $buys  |  SELL $sells  |  Ref ₹${(line['reference_price'] as num).toStringAsFixed(2)}',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
                                Text('Filled: BUY $bought/$buys · SELL $sold/$sells  |  Remaining: BUY ${buys - bought} · SELL ${sells - sold}',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF126A91))),
                              ]);
                            }),
                            if (status == 'PROPOSED' || status == 'APPROVED' || status == 'PARTIAL')
                              Wrap(spacing: 8, children: [
                                if (buys > 0) TextButton.icon(
                                  onPressed: _loading ? null : () => _recordPlanFill(saved, line, 'BUY'),
                                  icon: const Icon(Icons.add_circle_outline, color: _green),
                                  label: const Text('Record BUY fill')),
                                if (sells > 0) TextButton.icon(
                                  onPressed: _loading ? null : () => _recordPlanFill(saved, line, 'SELL'),
                                  icon: const Icon(Icons.remove_circle_outline, color: _red),
                                  label: const Text('Record SELL fill')),
                              ]),
                          ]);
                        }),
                      if (fills.isNotEmpty) ...[
                        const Divider(height: 20),
                        const Text('RECORDED BROKER FILLS', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: _navy, letterSpacing: 0.8)),
                        ...fills.map((fill) => Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '${fill['side']} ${fill['quantity']} · ${fill['symbol']} (${fill['exchange']}) @ ₹${(fill['price'] as num).toStringAsFixed(2)} · charges ₹${(fill['charges'] as num).toStringAsFixed(2)} · ${fill['source_trade_id']}',
                            style: const TextStyle(fontSize: 10, color: Color(0xFF58738B)),
                          ),
                        )),
                      ],
                    ]),
                  ),
                );
              },
            )),
          ],
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: _red))),
          if (_note != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_note!, style: const TextStyle(color: Color(0xFF58738B), fontSize: 12))),
          if (_plan != null) ...[
            const SizedBox(height: 18),
            Card(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('PROPOSED RESULT', style: TextStyle(fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: _blue)),
                const SizedBox(height: 10),
                _metric('Starting holdings', _rupees(_plan!.startingHoldingsValue)),
                _metric('Sell proceeds', _rupees(_plan!.sellProceeds)),
                _metric('Proposed buys', _rupees(_plan!.buyValue)),
                _metric('Cash remaining', _rupees(_plan!.cashRemaining)),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _loading || _savedPlanId != null ? null : _saveProposal,
                    icon: const Icon(Icons.bookmark_add_outlined),
                    label: Text(_savedPlanId == null ? 'Save proposal' : 'Proposal saved'),
                  ),
                ),
                if (_savedPlanId != null)
                  Text('Reference: $_savedPlanId', style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
                const Divider(height: 22),
                ..._plan!.lines.map((line) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(line.constituent.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text('${line.constituent.symbol} · ${line.constituent.exchange} • Target ${line.constituent.targetWeight.toStringAsFixed(2)}% • Projected ${line.projectedQuantity} shares'),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(line.proposedBuy > 0 ? '+${line.proposedBuy} BUY' : line.proposedSell > 0 ? '-${line.proposedSell} SELL' : 'HOLD', style: TextStyle(fontWeight: FontWeight.w900, color: line.proposedBuy > 0 ? _green : line.proposedSell > 0 ? _red : _navy)),
                    Text(_rupees(line.projectedValue), style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
                  ]),
                )),
              ]),
            )),
            const Padding(padding: EdgeInsets.only(top: 10), child: Text('This is a calculation preview only. Confirm quotes, charges, liquidity and order quantities in your broker app before trading.', style: TextStyle(fontSize: 11, color: Color(0xFF58738B), height: 1.4))),
          ],
        ],
      ),
    );
  }

  Widget _metric(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(children: [Expanded(child: Text(label, style: const TextStyle(color: Color(0xFF58738B)))), Text(value, style: const TextStyle(fontWeight: FontWeight.w800, color: _navy))]),
  );
}
