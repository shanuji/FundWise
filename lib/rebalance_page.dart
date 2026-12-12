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
  String? _basketId;
  RebalanceMode _mode = RebalanceMode.full;
  bool _showShares = false;
  String _weightingMode = 'Custom weighted';
  RebalancePlan? _plan;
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

  Future<void> _loadBasket(String id) async {
    final targets = await _ledger.basketTargets(id);
    final holdings = await _ledger.basketHoldings(id);
    final symbols = <String>{
      ...targets.map((r) => (r['symbol'] as String).toUpperCase()),
      ...holdings.map((r) => (r['symbol'] as String).toUpperCase()),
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
      _plan = null;
      _error = null;
      _note = 'Enter a verified price for every target and existing holding. Prices are not assumed live.';
    });
  }

  Future<void> _refreshQuotes() async {
    final exchanges = <String>{
      ..._targets.map((row) => ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase()),
      ..._holdings.map((row) => ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase()),
    };
    if (exchanges.any((exchange) => exchange != 'NSE')) {
      setState(() {
        _error = null;
        _note = 'Automatic refresh is paused because this basket contains BSE holdings or targets. Enter verified BSE prices manually; NSE quotes must not be applied to BSE listings.';
      });
      return;
    }
    final symbols = _prices.keys.toList();
    if (symbols.isEmpty) return;
    setState(() { _loading = true; _error = null; _note = 'Fetching unofficial NSE quotes…'; });
    try {
      final quotes = await _priceProvider.fetchQuotes(symbols);
      if (!mounted) return;
      setState(() {
        for (final entry in quotes.entries) {
          _prices[entry.key]?.text = entry.value.price.toStringAsFixed(2);
        }
        _loading = false;
        _note = quotes.isEmpty
            ? 'No quotes returned. Enter prices manually; no values were assumed.'
            : 'Updated ${quotes.length}/${symbols.length} quotes from Yahoo Finance NSE (unofficial). Verify timestamps and prices before trading.';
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
              'company_name': row['company_name'] ?? row['symbol'],
              'target_weight': (row['target_weight'] as num).toDouble() *
                (100 - extractedWeight) / retainedWeight,
            }),
        ];
        final symbols = <String>{
          ...merged.map((r) => (r['symbol'] as String).toUpperCase()),
          ...holdings.map((r) => (r['symbol'] as String).toUpperCase()),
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
      final exchangeBySymbol = <String, String>{};
      for (final row in [..._targets, ..._holdings]) {
        final symbol = (row['symbol'] as String).trim().toUpperCase();
        final exchange = ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        final previous = exchangeBySymbol.putIfAbsent(symbol, () => exchange);
        if (previous != exchange) {
          throw StateError('This basket contains $symbol on both $previous and $exchange. Rebalance needs exchange-specific price and quantity keys; these listings must not be combined.');
        }
      }
      final targetLines = _targets.map((row) => BasketConstituent(
        symbol: row['symbol'] as String,
        name: row['company_name'] as String,
        targetWeight: (row['target_weight'] as num).toDouble(),
      )).toList();
      final quantities = <String, int>{};
      for (final row in _holdings) {
        quantities[(row['symbol'] as String).toUpperCase()] = (row['quantity'] as num).toInt();
      }
      final symbols = <String>{
        ...targetLines.map((e) => e.symbol.toUpperCase()),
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
      setState(() { _plan = plan; _error = null; _note = 'Proposal only. No orders have been placed and holdings have not changed.'; });
    } catch (e) {
      setState(() { _plan = null; _error = e.toString(); });
    }
  }


  int? _targetQuantity(Map<String, Object?> row) {
    var total = double.tryParse(_cash.text.trim()) ?? 0;
    for (final holding in _holdings) {
      final symbol = (holding['symbol'] as String).toUpperCase();
      final price = double.tryParse(_prices[symbol]?.text.trim() ?? '');
      if (price == null || price <= 0) return null;
      total += (holding['quantity'] as num).toDouble() * price;
    }
    final symbol = (row['symbol'] as String).toUpperCase();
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
          exchange: 'NSE',
          companyName: (row['company_name'] as String?) ?? (row['symbol'] as String),
        );
      }
      final version = await _ledger.saveBasketTargets(
        basketId: _basketId!,
        targets: _targets.map((row) => <String, Object?>{
          'symbol': (row['symbol'] as String).toUpperCase(),
          'exchange': 'NSE',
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
                  final symbol = (row['symbol'] as String).toUpperCase();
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
                  Expanded(flex: 5, child: Text('${row['company_name']}\n$symbol', style: const TextStyle(fontWeight: FontWeight.w700, color: _navy))),
                  SizedBox(width: 88, child: _showShares
                    ? TextField(
                        controller: _shareQuantities[symbol.toUpperCase()],
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(suffixText: 'qty', isDense: true),
                        onChanged: (value) {
                          final shares = int.tryParse(value);
                          if (shares == null || shares < 0) return;
                          final values = <String, double>{};
                          var totalValue = 0.0;
                          for (final target in _targets) {
                            final targetSymbol = (target['symbol'] as String).toUpperCase();
                            final price = double.tryParse(_prices[targetSymbol]?.text.trim() ?? '');
                            if (price == null || !price.isFinite || price <= 0) return;
                            final quantity = targetSymbol == symbol.toUpperCase()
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
                              final targetSymbol = (target['symbol'] as String).toUpperCase();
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
                const Divider(height: 22),
                ..._plan!.lines.map((line) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(line.constituent.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text('${line.constituent.symbol} • Target ${line.constituent.targetWeight.toStringAsFixed(2)}% • Projected ${line.projectedQuantity} shares'),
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
