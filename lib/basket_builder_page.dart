import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tradebook_importer.dart';
import 'data/basktiq_ledger.dart';

import 'basket_models.dart';
import 'basket_optimizer.dart';
import 'nse_symbol_lookup.dart';
import 'market_data/yahoo_nse_price_provider.dart';

const _navy = Color(0xFF0B1B35);
const _blue = Color(0xFF126A91);
const _green = Color(0xFF168A68);
const _red = Color(0xFFCF4354);

class _DraftLine {
  String symbol;
  String name;
  String exchange;
  double weight;
  double price;
  int quantity;
  bool locked;

  _DraftLine({
    required this.symbol,
    required this.name,
    this.exchange = 'NSE',
    required this.weight,
    required this.price,
    this.quantity = 0,
    this.locked = false,
  });

  Map<String, Object?> toJson() => {
        'symbol': symbol,
        'name': name,
        'exchange': exchange,
        'weight': weight,
        'price': price,
        'quantity': quantity,
        'locked': locked,
      };

  factory _DraftLine.fromJson(Map<String, Object?> json) => _DraftLine(
        symbol: (json['symbol'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        exchange: (json['exchange'] as String?) ?? 'NSE',
        weight: (json['weight'] as num?)?.toDouble() ?? 0,
        price: (json['price'] as num?)?.toDouble() ?? 0,
        quantity: (json['quantity'] as num?)?.toInt() ?? 0,
        locked: (json['locked'] as bool?) ?? false,
      );
}

class _SavedBasket {
  final String id;
  final String name;
  final List<_DraftLine> lines;
  const _SavedBasket(this.id, this.name, this.lines);

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'lines': lines.map((line) => line.toJson()).toList(),
      };

  factory _SavedBasket.fromJson(Map<String, Object?> json) => _SavedBasket(
        json['id'] as String,
        json['name'] as String,
        (json['lines'] as List)
            .map((e) => _DraftLine.fromJson(Map<String, Object?>.from(e as Map)))
            .toList(),
      );
}

class BasketBuilderPage extends StatefulWidget {
  const BasketBuilderPage({super.key});

  @override
  State<BasketBuilderPage> createState() => _BasketBuilderPageState();
}

class _BasketBuilderPageState extends State<BasketBuilderPage> {
  final _optimizer = const BasketOptimizer();
  final _priceProvider = YahooNsePriceProvider();
  final _budgetController = TextEditingController(text: '100000');
  final _nameController = TextEditingController(text: 'My new basket');
  final _lines = <_DraftLine>[];
  final _saved = <_SavedBasket>[];
  List<ImportedPosition> _tradebookPositions = [];
  List<ImportedTrade> _importedTradeRows = [];
  int _tradebookTradeCount = 0;
  List<String> _tradebookSkippedDetails = [];
  BasketAllocation? _allocation;
  bool _busy = false;
  bool _editByWeights = true;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  @override
  void dispose() {
    _priceProvider.close();
    _budgetController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('basktiq_saved_target_baskets') ?? '[]';
    try {
      final list = (jsonDecode(raw) as List)
          .map((e) => _SavedBasket.fromJson(Map<String, Object?>.from(e as Map)))
          .toList();
      if (mounted) setState(() { _saved..clear()..addAll(list); });
    } catch (_) {
      if (mounted) setState(() => _notice = 'Saved basket data could not be read.');
    }
  }

  Future<void> _persistSaved() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'basktiq_saved_target_baskets',
      jsonEncode(_saved.map((basket) => basket.toJson()).toList()),
    );
  }

  double get _weightTotal =>
      _lines.fold<double>(0, (sum, line) => sum + line.weight);

  double _displayWeight(int index) {
    if (_lines.isEmpty || index < 0 || index >= _lines.length) return 0;
    if (index != _lines.length - 1) return double.parse(_lines[index].weight.toStringAsFixed(2));
    final displayedOthers = _lines
        .take(_lines.length - 1)
        .fold<double>(0, (sum, line) => sum + double.parse(line.weight.toStringAsFixed(2)));
    return double.parse((100 - displayedOthers).toStringAsFixed(2));
  }

  void _normalizeWeights() {
    final total = _weightTotal;
    if (!total.isFinite || total <= 0) return;
    for (final line in _lines) {
      line.weight = line.weight * 100 / total;
    }
    // Correct floating-point drift so the displayed total is exactly 100%.
    if (_lines.isNotEmpty) {
      final sum = _lines.fold<double>(0, (value, line) => value + line.weight);
      _lines.last.weight += 100 - sum;
    }
  }

  int _draftQuantity(_DraftLine line) {
    if (!_editByWeights) return line.quantity;
    final budget = double.tryParse(_budgetController.text.trim()) ?? 0;
    if (budget <= 0 || line.price <= 0) return 0;
    return (budget * line.weight / 100 / line.price).round();
  }

  void _rebalanceAfterEdit(int? editedIndex) {
    final budget = double.tryParse(_budgetController.text.trim()) ?? 0;
    if (!budget.isFinite || budget <= 0) return;
    if (editedIndex != null) _lines[editedIndex].locked = true;
    final flexible = _lines.where((line) => !line.locked).toList();
    if (_editByWeights) {
      final fixedWeight = _lines.where((line) => line.locked).fold<double>(0, (sum, line) => sum + line.weight);
      final remainingWeight = (100 - fixedWeight).clamp(0.0, 100.0).toDouble();
      final baseWeight = flexible.fold<double>(0, (sum, line) => sum + line.weight);
      for (final line in flexible) {
        line.weight = baseWeight > 0 ? remainingWeight * line.weight / baseWeight : (flexible.isEmpty ? 0 : remainingWeight / flexible.length);
      }
      for (final line in _lines) { if (line.price > 0 && budget > 0) line.quantity = (budget * line.weight / 100 / line.price).round(); }
    } else {
      final fixedValue = _lines.where((line) => line.locked).fold<double>(0, (sum, line) => sum + line.quantity * line.price);
      if (fixedValue > budget + 0.000001) return;
      final remainingValue = (budget - fixedValue).clamp(0.0, budget).toDouble();
      final baseWeight = flexible.fold<double>(0, (sum, line) => sum + line.weight);
      final targets = flexible.map((line) => baseWeight > 0
          ? remainingValue * line.weight / baseWeight
          : (flexible.isEmpty ? 0.0 : remainingValue / flexible.length)).toList();
      for (final line in flexible) { line.quantity = 0; }

      // Spend the remaining budget one whole share at a time, choosing the
      // purchase that most reduces squared allocation error. Locked quantities
      // are never candidates, and cash remains a real allocation bucket.
      var cash = remainingValue;
      double error() {
        var total = (cash / (budget > 0 ? budget : 1)) * (cash / (budget > 0 ? budget : 1));
        for (var i = 0; i < flexible.length; i++) {
          final allocated = flexible[i].quantity * flexible[i].price;
          final delta = (allocated - targets[i]) / (budget > 0 ? budget : 1);
          total += delta * delta;
        }
        return total;
      }
      var currentError = error();
      for (var iteration = 0; iteration < 100000; iteration++) {
        var bestIndex = -1;
        var bestError = currentError;
        for (var i = 0; i < flexible.length; i++) {
          final line = flexible[i];
          if (line.price <= 0 || line.price > cash + 0.000001) continue;
          line.quantity++;
          cash -= line.price;
          final candidateError = error();
          cash += line.price;
          line.quantity--;
          if (candidateError < bestError - 1e-12) {
            bestIndex = i;
            bestError = candidateError;
          }
        }
        if (bestIndex < 0) break;
        final line = flexible[bestIndex];
        line.quantity++;
        cash -= line.price;
        currentError = bestError;
      }

      final invested = _lines.fold<double>(0, (sum, line) => sum + line.quantity * line.price);
      if (invested > 0) {
        for (final line in _lines) line.weight = line.quantity * line.price / invested * 100;
        _lines.last.weight += 100 - _weightTotal;
      }
    }
  }

  void _changeEditMode(bool byWeights) {
    setState(() {
      _editByWeights = byWeights;
      final budget = double.tryParse(_budgetController.text.trim()) ?? 0;
      for (final line in _lines) {
        line.locked = false;
        // Preserve quantities supplied by a tradebook or already calculated
        // in the previous mode. Only initialise missing quantities (e.g. OCR).
        if (line.quantity <= 0 && budget > 0 && line.price > 0) {
          line.quantity = (budget * line.weight / 100 / line.price).round();
        }
      }
      _allocation = null;
    });
  }

  Future<void> _editLine([int? index]) async {
    final old = index == null ? null : _lines[index];
    final symbol = TextEditingController(text: old?.symbol ?? '');
    final name = TextEditingController(text: old?.name ?? '');
    final nameFocus = FocusNode();
    final weight = TextEditingController(
        text: old == null ? '' : _displayWeight(index!).toStringAsFixed(2));
    final price = TextEditingController(
        text: old == null || old.price == 0 ? '' : old.price.toString());
    final budget = double.tryParse(_budgetController.text.trim()) ?? 0;
    final quantity = TextEditingController(
      text: old == null || old.price <= 0 || budget <= 0
          ? ''
          : (_editByWeights ? (budget * old.weight / 100 / old.price).round() : old.quantity).toString(),
    );
    var syncingFields = false;
    void weightChanged(String value) {
      if (syncingFields) return;
      final w = double.tryParse(value);
      final p = double.tryParse(price.text);
      if (w == null || p == null || p <= 0 || budget <= 0) return;
      syncingFields = true;
      quantity.text = (budget * w / 100 / p).round().toString();
      syncingFields = false;
    }
    void quantityChanged(String value) {
      if (syncingFields) return;
      final q = int.tryParse(value);
      final p = double.tryParse(price.text);
      if (q == null || p == null || p <= 0 || budget <= 0) return;
      syncingFields = true;
      weight.text = (q * p / budget * 100).toStringAsFixed(2);
      syncingFields = false;
    }
    void priceChanged(String value) {
      if (syncingFields) return;
      final p = double.tryParse(value);
      final w = double.tryParse(weight.text);
      if (p == null || p <= 0 || w == null || budget <= 0) return;
      syncingFields = true;
      if (_editByWeights) {
        quantity.text = (budget * w / 100 / p).round().toString();
      } else {
        final q = int.tryParse(quantity.text) ?? 0;
        weight.text = (q * p / budget * 100).toStringAsFixed(2);
      }
      syncingFields = false;
    }
    final form = GlobalKey<FormState>();

    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(old == null ? 'Add constituent' : 'Edit constituent'),
        content: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RawAutocomplete<NseStockSuggestion>(
                  textEditingController: name,
                  focusNode: nameFocus,
                  displayStringForOption: (option) => option.name,
                  optionsBuilder: (value) => NseSymbolLookup.suggest(value.text),
                  onSelected: (selection) {
                    name.text = selection.name;
                    symbol.text = selection.symbol;
                  },
                  fieldViewBuilder: (context, controller, focusNode, onSubmitted) =>
                      TextFormField(
                    controller: controller,
                    focusNode: focusNode,
                    decoration: const InputDecoration(
                      labelText: 'Company / stock name',
                      hintText: 'Start typing e.g. Ashok',
                      suffixIcon: Icon(Icons.search_rounded),
                    ),
                    validator: (v) => v == null || v.trim().isEmpty ? 'Enter a name' : null,
                  ),
                  optionsViewBuilder: (context, onSelected, options) => Align(
                    alignment: Alignment.topLeft,
                    child: Material(
                      elevation: 8,
                      borderRadius: BorderRadius.circular(14),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 220, maxWidth: 340),
                        child: ListView(
                          padding: EdgeInsets.zero,
                          shrinkWrap: true,
                          children: options.map((option) => ListTile(
                            dense: true,
                            leading: const Icon(Icons.show_chart_rounded, color: _blue),
                            title: Text(option.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(option.symbol),
                            onTap: () => onSelected(option),
                          )).toList(),
                        ),
                      ),
                    ),
                  ),
                ),
                TextFormField(
                  controller: symbol,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(labelText: '${old?.exchange ?? 'NSE'} symbol'),
                  validator: (v) => null,
                ),
                TextFormField(
                  controller: weight,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  readOnly: !_editByWeights,
                  decoration: const InputDecoration(labelText: 'Target weight (%)'),
                  onChanged: weightChanged,
                  validator: (v) {
                    final n = double.tryParse(v ?? '');
                    if (!_editByWeights) return null;
                    return n == null || !n.isFinite || n <= 0 || n > 100
                        ? 'Enter a percentage above 0'
                        : null;
                  },
                ),
                TextFormField(
                  controller: quantity,
                  keyboardType: TextInputType.number,
                  readOnly: _editByWeights,
                  decoration: const InputDecoration(labelText: 'Estimated shares (whole quantity)'),
                  onChanged: quantityChanged,
                  validator: (v) {
                    final n = int.tryParse(v ?? '');
                    return n == null || n < 0 || (!_editByWeights && n == 0) ? 'Enter a valid whole-share quantity' : null;
                  },
                ),
                TextFormField(
                  controller: price,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Current share price (₹)'),
                  onChanged: priceChanged,
                  validator: (v) {
                    final n = double.tryParse(v ?? '');
                    return n == null || !n.isFinite || n <= 0
                        ? 'Enter a valid price'
                        : null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState?.validate() ?? false) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (accepted == true) {
      var resolvedSymbol = symbol.text.trim().toUpperCase();
      if (resolvedSymbol.isEmpty) {
        resolvedSymbol = (NseSymbolLookup.knownSymbol(name.text.trim()) ??
            await NseSymbolLookup.resolve(name.text.trim()) ?? '').toUpperCase();
      }
      if (resolvedSymbol.isEmpty) {
        if (mounted) setState(() => _error = 'Ticker not found automatically. Please enter the NSE symbol for "${name.text.trim()}" and save again.');
        nameFocus.dispose();
        symbol.dispose();
        name.dispose();
        weight.dispose();
        price.dispose();
        quantity.dispose();
        return;
      }
      final line = _DraftLine(
        symbol: resolvedSymbol,
        name: name.text.trim(),
        exchange: old?.exchange ?? 'NSE',
        weight: _editByWeights
            ? double.parse(weight.text)
            : ((int.tryParse(quantity.text) ?? 0) * double.parse(price.text) / (budget > 0 ? budget : 1) * 100),
        price: double.parse(price.text),
        quantity: int.tryParse(quantity.text) ?? 0,
        locked: true,
      );
      setState(() {
        if (index == null) {
          _lines.add(line);
        } else {
          _lines[index] = line;
        }
        _rebalanceAfterEdit(index ?? _lines.length - 1);
        _allocation = null;
        _error = null;
      });
    }
    nameFocus.dispose();
    symbol.dispose();
    name.dispose();
    weight.dispose();
    price.dispose();
    quantity.dispose();
  }

  Future<void> _refreshPrices() async {
    final symbols = _lines
        .where((line) => line.symbol.trim().isNotEmpty)
        .map((line) => '${line.exchange.toUpperCase()}::${line.symbol.trim().toUpperCase()}')
        .toSet()
        .toList();
    if (symbols.isEmpty) {
      setState(() => _error = 'Add or import stocks with NSE/BSE tickers before refreshing prices.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = 'Fetching latest available NSE/BSE quotes…'; });
    try {
      final grouped = <String, List<String>>{};
      for (final line in _lines) { grouped.putIfAbsent(line.exchange.toUpperCase(), () => []).add(line.symbol); }
      final quotes = await _priceProvider.fetchQuotesByExchange(grouped);
      if (!mounted) return;
      setState(() {
        var updated = 0;
        for (final line in _lines) {
          final quote = quotes['${line.exchange.toUpperCase()}::${line.symbol.toUpperCase()}'];
          if (quote != null) { line.price = quote.price; updated++; }
        }
        _rebalanceAfterEdit(null);
        _busy = false;
        _allocation = null;
        _notice = updated == 0
            ? 'No quotes returned. The public no-key source may be unavailable or rate-limited. Prices were not changed.'
            : 'Updated $updated of ${symbols.length} stocks from Yahoo Finance NSE/BSE quotes. Source is unofficial; quote timestamps reflect the provider market timestamp. Verify before trading.';
      });
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = 'Price refresh failed: $e'; });
    }
  }

  Future<void> _importScreenshot() async {
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: false,
      );
      if (picked == null || picked.files.single.path == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }

      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      try {
        final image = InputImage.fromFilePath(picked.files.single.path!);
        final result = await recognizer.processImage(image);

        // ML Kit often separates a table row into independent text lines
        // (company, holding type and weight). Reassemble lines by their
        // vertical position before trying to read the weight column.
        final allLines = <TextLine>[
          for (final block in result.blocks) ...block.lines,
        ]..sort((a, b) {
            final byY = a.boundingBox.center.dy.compareTo(b.boundingBox.center.dy);
            return byY != 0 ? byY : a.boundingBox.left.compareTo(b.boundingBox.left);
          });

        final heights = allLines.map((line) => line.boundingBox.height).where((h) => h > 0).toList()..sort();
        final rowTolerance = heights.isEmpty ? 18.0 : (heights[heights.length ~/ 2] * 1.55).clamp(10.0, 44.0);
        final rows = <List<TextLine>>[];
        for (final line in allLines) {
          if (rows.isEmpty) {
            rows.add([line]);
            continue;
          }
          final last = rows.last;
          final rowY = last.map((item) => item.boundingBox.center.dy).reduce((a, b) => a + b) / last.length;
          if ((line.boundingBox.center.dy - rowY).abs() <= rowTolerance) {
            last.add(line);
          } else {
            rows.add([line]);
          }
        }

        final extracted = <_DraftLine>[];
        final seen = <String>{};
        final percentPattern = RegExp(r'([0-9]{1,3}(?:[.,][0-9]+)?)\s*%?');
        const holdingTypes = ['smallcap', 'midcap', 'largecap', 'large cap', 'mid cap', 'small cap'];
        const ignored = [
          'stocks & segments', 'holding type', 'weightage',
          'latest rebalance update', 'increase in weight allocation',
          'decrease in weight allocation', 'constituent-wise rationale',
          'click here', 'sectorwise composition',
        ];

        for (final row in rows) {
          row.sort((a, b) => a.boundingBox.left.compareTo(b.boundingBox.left));
          final rowText = row.map((line) => line.text.trim()).where((s) => s.isNotEmpty).join(' ');
          final lower = rowText.toLowerCase();
          if (ignored.any(lower.contains)) continue;

          // Use the first numeric weight token. The rebalance view's first
          // percentage is the current target weight; the signed second value
          // is only the change. The percent sign may be lost in low-res OCR.
          final match = percentPattern.firstMatch(rowText);
          if (match == null) continue;
          final weight = double.tryParse(match.group(1)!.replaceAll(',', '.'));
          if (weight == null || !weight.isFinite || weight <= 0 || weight > 100) continue;

          var company = rowText.substring(0, match.start).trim();
          company = company.replaceAll(RegExp(r'^[^A-Za-z0-9]+'), '');
          company = company.replaceAll(RegExp(r'[^A-Za-z0-9&()., -]+$'), '').trim();

          // The holding-type column can be captured between company and weight.
          for (final type in holdingTypes) {
            company = company.replaceFirst(RegExp(r'\s+' + RegExp.escape(type) + r'\s*$', caseSensitive: false), '').trim();
          }
          if (company.length < 3 || !RegExp(r'[A-Za-z]').hasMatch(company)) continue;
          if (ignored.any((label) => company.toLowerCase() == label)) continue;

          if (RegExp(r'^(stocks|segments|industrial machinery|pharmaceuticals|private banks|public banks|biotechnology|trucks|buses|retail|telecom services|ports|fmcg)', caseSensitive: false).hasMatch(company)) continue;
          final normalized = company.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

          if (!seen.add(normalized)) continue;
          final resolvedSymbol = NseSymbolLookup.knownSymbol(company) ?? await NseSymbolLookup.resolve(company);
          extracted.add(_DraftLine(
            symbol: resolvedSymbol ?? '',
            name: company,
            weight: weight,
            price: 0,
          ));
        }

        if (!mounted) return;
        if (extracted.isEmpty) {
          setState(() {
            _notice = 'Could not identify stock rows in this screenshot. Use the main constituent table showing company names and weightage; rebalance change labels are ignored.';
            _busy = false;
          });
          return;
        }
        setState(() {
          _lines
            ..clear()
            ..addAll(extracted);
          _allocation = null;
          final resolvedCount = extracted.where((line) => line.symbol.isNotEmpty).length;
          _notice = 'Read ${extracted.length} rows; matched ${resolvedCount} NSE tickers. Review company names and weights. Unmatched tickers need manual review.';
          _busy = false;
        });
        await _refreshPrices();
      } finally {
        await recognizer.close();
      }
    } catch (e) {
      if (mounted) setState(() { _error = 'Could not read screenshot: $e'; _busy = false; });
    }
  }

  Future<void> _importTradebook() async {
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'csv'],
        withData: true,
      );
      if (picked == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final bytes = picked.files.single.bytes;
      if (bytes == null) throw const FormatException('Could not read the selected tradebook file.');
      final extension = picked.files.single.extension?.toLowerCase();
      var imported = extension == 'csv'
          ? TradebookImport.parseCsv(bytes)
          : TradebookImport.parseXlsx(bytes);
      if (imported.skippedRows > 0) {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text('Tradebook needs attention (${imported.skippedRows} rows)'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: SelectableText(imported.skippedRowDetails.join('\n')),
              ),
            ),
            actions: [
              FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close and fix file')),
            ],
          ),
        );
        if (mounted) setState(() => _busy = false);
        return;
      }
      if (imported.trades.any((trade) => trade.quantity != trade.quantity.roundToDouble())) {
        throw const FormatException('Fractional share quantities are not supported in equity baskets.');
      }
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
                helperText: 'The total is allocated across fills by turnover; per-fill allocation is an estimate.',
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  final value = double.tryParse(chargesController.text.trim());
                  if (value != null && value.isFinite && value >= 0) Navigator.pop(dialogContext, value);
                },
                child: const Text('Apply charges'),
              ),
            ],
          ),
        );
        chargesController.dispose();
        if (totalCharges == null) {
          if (mounted) setState(() => _busy = false);
          return;
        }
        imported = imported.withTotalCharges(totalCharges);
      }
      final open = imported.positions.where((position) => position.netQuantity > 0).toList();
      if (open.isEmpty) throw const FormatException('No open long holdings were found in this tradebook.');
      final weight = 100.0 / open.length;
      final lines = <_DraftLine>[];
      for (final position in open) {
        final name = position.exchange.toUpperCase() == 'NSE'
            ? await NseSymbolLookup.nameForSymbol(position.symbol) ?? position.symbol
            : position.symbol;
        lines.add(_DraftLine(symbol: position.symbol, name: name, exchange: position.exchange, weight: weight, price: 0, quantity: position.netQuantity.round()));
      }
      if (!mounted) return;
      setState(() {
        _tradebookPositions = imported.positions;
        _importedTradeRows = imported.trades;
        _tradebookTradeCount = imported.trades.length;
        _tradebookSkippedDetails = imported.skippedRowDetails;
        _lines
          ..clear()
          ..addAll(lines);
        _allocation = null;
        _busy = false;
        _notice = 'Imported ${imported.trades.length} trades across ${imported.positions.length} symbols. Added ${open.length} open holdings to the editable basket. Initial weights are equal placeholders; edit them to your target allocation. Charges included: ₹${imported.trades.fold<double>(0, (sum, trade) => sum + trade.charges).toStringAsFixed(2)}. Fetching latest available quotes…';
      });
      await _refreshPrices();
    } catch (e) {
      if (mounted) setState(() { _error = 'Tradebook import failed: $e'; _busy = false; });
    }
  }

  void _calculate() {
    FocusScope.of(context).unfocus();
    final budget = double.tryParse(_budgetController.text.trim());
    if (budget == null || !budget.isFinite || budget <= 0) {
      setState(() { _error = 'Enter an investment amount greater than zero.'; _allocation = null; });
      return;
    }
    if (_lines.isEmpty) {
      setState(() { _error = 'Add stocks or import a screenshot first.'; _allocation = null; });
      return;
    }
    final missingTickers = _lines.where((line) => line.symbol.trim().isEmpty).map((line) => line.name).toList();
    if (missingTickers.isNotEmpty) {
      setState(() { _error = 'Ticker missing for: ${missingTickers.join(', ')}. Edit those stocks before calculating.'; _allocation = null; });
      return;
    }
    final missingPrices = _lines.where((line) => !line.price.isFinite || line.price <= 0).map((line) => line.name).toList();
    if (!_editByWeights && _lines.any((line) => line.quantity <= 0)) {
      setState(() { _error = 'Quantity mode leaves one or more stocks with zero shares. Remove those constituents or increase the investment amount before calculating.'; _allocation = null; });
      return;
    }
    if (missingPrices.isNotEmpty) {
      setState(() { _error = 'Enter a valid current share price for: ${missingPrices.join(', ')}. Tap Refresh prices or enter prices manually.'; _allocation = null; });
      return;
    }
    final symbols = _lines.map((line) => '${line.exchange.toUpperCase()}::${line.symbol.trim().toUpperCase()}').toList();
    if (symbols.toSet().length != symbols.length) {
      setState(() { _error = 'Duplicate exchange + ticker pairs found. Keep each listing only once.'; _allocation = null; });
      return;
    }
    if ((_weightTotal - 100).abs() > 0.05) {
      setState(() { _error = 'Target weights currently total ${_weightTotal.toStringAsFixed(2)}%. They must total 100%.'; _allocation = null; });
      return;
    }
    try {
      if (!_editByWeights) {
        final lines = _lines.map((line) {
          final constituent = BasketConstituent(
            symbol: '${line.exchange.toUpperCase()}::${line.symbol}',
            name: line.name,
            targetWeight: line.weight,
          );
          final quantity = line.quantity;
          final value = quantity * line.price;
          return BasketAllocationLine(
            constituent: constituent,
            price: line.price,
            quantity: quantity,
            targetValue: budget * line.weight / 100,
            allocatedValue: value,
          );
        }).toList();
        final deployed = lines.fold<double>(0, (sum, line) => sum + line.allocatedValue);
        if (deployed > budget + 0.000001) {
          setState(() { _error = 'Your locked quantities cost ₹${deployed.toStringAsFixed(2)}, which exceeds the investment amount by ₹${(deployed - budget).toStringAsFixed(2)}. Reduce a locked quantity or increase the budget.'; _allocation = null; });
          return;
        }
        setState(() {
          _allocation = BasketAllocation(
            budget: budget,
            deployed: deployed,
            cashRemaining: budget - deployed,
            lines: lines,
          );
          _error = null;
          _notice = null;
        });
        return;
      }
      final result = _optimizer.calculate(
        budget: budget,
        constituents: _lines.map((line) => BasketConstituent(
          symbol: '${line.exchange.toUpperCase()}::${line.symbol}',
          name: line.name,
          targetWeight: line.weight,
        )).toList(),
        prices: {for (final line in _lines) '${line.exchange.toUpperCase()}::${line.symbol.toUpperCase()}': line.price},
      );
      setState(() { _allocation = result; _error = null; _notice = null; });
    } catch (e) {
      setState(() { _error = e.toString().replaceFirst('Invalid argument(s): ', ''); _allocation = null; });
    }
  }

  Future<void> _saveBasket() async {
    if (!_editByWeights && _lines.any((line) => line.quantity <= 0)) {
      setState(() => _error = 'Quantity mode has a constituent with zero shares. Remove it or switch to weight mode before saving.');
      return;
    }
    if (_lines.isEmpty || (_weightTotal - 100).abs() > 0.05) {
      setState(() => _error = 'Add constituents whose target weights total 100% before saving.');
      return;
    }
    if (_lines.any((line) => line.symbol.trim().isEmpty) ||
        _lines.map((line) => '${line.exchange.toUpperCase()}::${line.symbol.trim().toUpperCase()}').toSet().length != _lines.length) {
      setState(() => _error = 'Resolve every exchange + ticker pair and remove duplicates before saving.');
      return;
    }
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give this basket a name before saving.');
      return;
    }

    // A tradebook must contain the full long-position history from the
    // investment start date. Reject incomplete SELL-first sequences before
    // creating a basket, rather than saving a partially imported ledger.
    final runningQuantity = <String, double>{};
    for (final trade in _importedTradeRows) {
      final symbol = trade.symbol.toUpperCase();
      final exchange = trade.exchange.isEmpty ? 'NSE' : trade.exchange.toUpperCase();
      final securityKey = '$exchange::$symbol';
      final current = runningQuantity[securityKey] ?? 0;
      if (trade.side == 'sell' && current + 0.000001 < trade.quantity) {
        setState(() => _error =
            'Tradebook history for $symbol starts with a sell or is missing earlier buys. Upload the full tradebook from the date you started investing in this basket.');
        return;
      }
      runningQuantity[securityKey] =
          trade.side == 'buy' ? current + trade.quantity : current - trade.quantity;
    }

    setState(() => _busy = true);
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final saved = _SavedBasket(
      id,
      name,
      _lines.map((line) => _DraftLine(
        symbol: line.symbol,
        name: line.name,
        exchange: line.exchange,
        weight: line.weight,
        price: line.price,
        quantity: line.quantity,
      )).toList(),
    );

    try {
      final ledger = BasktIqLedger.instance;
      final ledgerTrades = <Map<String, Object?>>[];
      for (var index = 0; index < _importedTradeRows.length; index++) {
        final trade = _importedTradeRows[index];
        if (trade.quantity != trade.quantity.roundToDouble()) {
          throw StateError('Fractional equity quantity for ' + trade.symbol + '; review this row before importing.');
        }
        final symbol = trade.symbol.toUpperCase();
        final exchange = trade.exchange.isEmpty ? 'NSE' : trade.exchange.toUpperCase();
        final companyName = exchange == 'NSE'
            ? await NseSymbolLookup.nameForSymbol(symbol) ?? symbol
            : symbol;
        final dateKey = trade.tradeDate.toIso8601String().split('T').first;
        final brokerRef = trade.tradeId.trim().isNotEmpty
            ? trade.tradeId.trim()
            : '${trade.executionTime?.microsecondsSinceEpoch ?? index}-${trade.side}-${trade.quantity}-${trade.price}';
        ledgerTrades.add({
          'transaction_id': 'HIST-$id-${index.toString().padLeft(8, '0')}',
          'source_trade_id': 'BASKET-$id-$dateKey-$exchange-$symbol-$brokerRef',
          'symbol': symbol,
          'exchange': exchange,
          'side': trade.side,
          'quantity': trade.quantity.round(),
          'price': trade.price,
          'charges': trade.charges,
          'executed_at': trade.executionTime ?? trade.tradeDate,
          'company_name': companyName,
          'isin': trade.isin.isEmpty ? null : trade.isin,
        });
      }
      await ledger.createBasketWithTargetsAndTrades(
        id: id,
        name: name,
        effectiveAt: DateTime.now(),
        targets: _lines.map((line) => <String, Object?>{
          'symbol': line.symbol,
          'exchange': line.exchange.toUpperCase(),
          'company_name': line.name,
          'target_weight': line.weight,
        }).toList(),
        trades: ledgerTrades,
      );
      final importedTrades = ledgerTrades.length;
      if (!mounted) return;
      setState(() {
        _saved.insert(0, saved);
        _error = null;
        _notice = importedTrades > 0
            ? 'Basket saved with $importedTrades dated trade fills. Holdings now reflect the imported buys and sells. Broker cash deposits/withdrawals are not imported. Trade charges are included where available; aggregate charges are allocated by turnover when required.'
            : 'Basket and target version saved to the local ledger.';
      });
      await _persistSaved();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Basket saved on this device.')),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not save basket to the local ledger: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openSaved(_SavedBasket basket) {
    setState(() {
      _nameController.text = basket.name;
      _lines
        ..clear()
        ..addAll(basket.lines.map((line) => _DraftLine(
          symbol: line.symbol,
          name: line.name,
          exchange: line.exchange,
          weight: line.weight,
          price: line.price,
          quantity: line.quantity,
        )));
      _allocation = null;
      _error = null;
      _notice = 'Loaded saved basket “${basket.name}”.';
    });
  }

  Future<void> _deleteSaved(_SavedBasket basket) async {
    try {
      await BasktIqLedger.instance.archiveBasket(basket.id);
      if (!mounted) return;
      setState(() {
        _saved.removeWhere((item) => item.id == basket.id);
        _notice = 'Basket archived. Its holdings and transaction history are preserved.';
        _error = null;
      });
      await _persistSaved();
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not archive basket: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final allocation = _allocation;
    final enteredBudget = double.tryParse(_budgetController.text.trim()) ?? 0;
    double? minimumForAllStocks;
    if (_lines.isNotEmpty &&
        _lines.every((line) => line.symbol.trim().isNotEmpty &&
            line.price.isFinite && line.price > 0) &&
        (_weightTotal - 100).abs() <= 0.05) {
      try {
        minimumForAllStocks = _optimizer.theoreticalMinimum(
          constituents: _lines.map((line) => BasketConstituent(
            symbol: '${line.exchange.toUpperCase()}::${line.symbol}',
            name: line.name,
            targetWeight: line.weight,
          )).toList(),
          prices: {for (final line in _lines) '${line.exchange.toUpperCase()}::${line.symbol.toUpperCase()}': line.price},
        );
      } catch (_) {
        minimumForAllStocks = null;
      }
    }
    return Scaffold(
      backgroundColor: const Color(0xFFEAF5FF),
      appBar: AppBar(
        backgroundColor: Colors.white.withValues(alpha: .78),
        foregroundColor: _navy,
        title: const Text('Build your basket', style: TextStyle(fontWeight: FontWeight.w800, color: _navy)),
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [_navy, Color(0xFF0878B8)]),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('YOUR PORTFOLIO, YOUR RULES', style: TextStyle(color: Color(0xFFBDEEFF), letterSpacing: 1.1, fontSize: 11, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                const Text('Your stocks. Your weights. Your investment.', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 14),
                TextField(
                  controller: _nameController,
                  style: const TextStyle(color: _navy, fontWeight: FontWeight.w600),
                  decoration: InputDecoration(
                    labelText: 'Basket name',
                    labelStyle: const TextStyle(color: Color(0xFF58738B)),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: .94),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: Color(0xFFD5EAF5))),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: Color(0xFF48C8E8), width: 1.5)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Investment amount', style: TextStyle(fontWeight: FontWeight.bold, color: _navy)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _budgetController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(prefixText: '₹ ', hintText: 'e.g. 100000'),
                    onChanged: (_) {
                      final value = double.tryParse(_budgetController.text.trim());
                      setState(() {
                        _allocation = null;
                        if (value != null && value.isFinite && value > 0) {
                          _rebalanceAfterEdit(null);
                        }
                      });
                    },
                  ),
                ],
              ),
            ),
          ),
          const Text('Constituents', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: _navy)),
          if (_lines.isNotEmpty) Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: SegmentedButton<bool>(
              segments: const [ButtonSegment(value: true, label: Text('Edit by weights')), ButtonSegment(value: false, label: Text('Edit by quantity'))],
              selected: {_editByWeights},
              onSelectionChanged: (selection) => _changeEditMode(selection.first),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 4,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(onPressed: _busy ? null : _importScreenshot, icon: const Icon(Icons.document_scanner_outlined), label: const Text('Scan image')),
              TextButton.icon(onPressed: _busy || _lines.isEmpty ? null : _refreshPrices, icon: const Icon(Icons.refresh_rounded), label: const Text('Refresh prices')),
              PopupMenuButton<String>(
                tooltip: 'Import portfolio',
                onSelected: (value) { if (value == 'tradebook') _importTradebook(); },
                itemBuilder: (_) => const [PopupMenuItem(value: 'tradebook', child: Text('Import tradebook (CSV / XLSX)'))],
                icon: const Icon(Icons.file_upload_outlined, color: _blue),
              ),
              IconButton(onPressed: _busy ? null : () => _editLine(), icon: const Icon(Icons.add_circle, color: _blue), tooltip: 'Add stock'),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_notice != null) _message(_notice!, _blue),
          if (_error != null) _message(_error!, _red),
          if (_tradebookPositions.isNotEmpty) Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Imported portfolio snapshot', style: TextStyle(fontWeight: FontWeight.w800, color: _navy)),
                const SizedBox(height: 4),
                Text('$_tradebookTradeCount executed trades • ${_tradebookPositions.length} symbols • FIFO realised P&L before charges', style: const TextStyle(fontSize: 12, color: Color(0xFF58738B))),
                const SizedBox(height: 8),
                ..._tradebookPositions.where((p) => p.netQuantity != 0).map((p) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${p.exchange} · ${p.symbol}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('Net qty ${p.netQuantity.toStringAsFixed(0)} • Avg cost ₹${p.averageCost.toStringAsFixed(2)}'),
                  trailing: Text('₹${p.realisedPnl.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w700, color: p.realisedPnl >= 0 ? _green : _red)),
                )),
                const Text('Tradebook does not include charges or current quotes. Unrealised P&L and exact net P&L require a price feed plus broker charges/contract-note data.', style: TextStyle(fontSize: 11, color: Color(0xFF58738B))),
                if (_tradebookSkippedDetails.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  const Text('Rows requiring manual review', style: TextStyle(fontWeight: FontWeight.w800, color: _red, fontSize: 12)),
                  ..._tradebookSkippedDetails.take(8).map((detail) => Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(detail, style: const TextStyle(fontSize: 11, color: _red)),
                  )),
                  if (_tradebookSkippedDetails.length > 8)
                    Text('And ${_tradebookSkippedDetails.length - 8} more rows.', style: const TextStyle(fontSize: 11, color: _red)),
                ],
              ]),
            ),
          ),
          if (_lines.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  children: [
                    const Icon(Icons.add_chart, size: 36, color: _blue),
                    const SizedBox(height: 8),
                    const Text('Start with a screenshot or add stocks manually.', textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.icon(onPressed: _importScreenshot, icon: const Icon(Icons.image_search), label: const Text('Import basket screenshot')),
                  ],
                ),
              ),
            )
          else ...[
            Card(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
                    child: Row(
                      children: [
                        const Expanded(child: Text('Stock allocation', style: TextStyle(fontWeight: FontWeight.bold))),
                        Text('${_weightTotal.toStringAsFixed(2)}%', style: TextStyle(fontWeight: FontWeight.bold, color: (_weightTotal - 100).abs() < 0.05 ? _green : _red)),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  ...List.generate(_lines.length, (index) {
                    final line = _lines[index];
                    return ListTile(
                      title: Text(line.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, color: _navy, fontSize: 14)),
                      subtitle: Text(line.price > 0 ? '${line.exchange} · ${line.symbol.isEmpty ? 'Ticker needed' : line.symbol}  •  ${_draftQuantity(line)} shares  •  ₹${line.price.toStringAsFixed(2)}${line.locked ? '  •  ${_editByWeights ? 'Weight locked' : 'Quantity locked'}' : ''}' : '${line.exchange} · ${line.symbol.isEmpty ? 'Ticker needed' : line.symbol}  •  Price needed${line.locked ? '  •  Locked' : ''}', style: TextStyle(color: line.price > 0 && line.symbol.isNotEmpty ? const Color(0xFF58738B) : _red, fontSize: 12)),
                      leading: CircleAvatar(radius: 23, backgroundColor: const Color(0xFFDDF1FB), child: Text('${_displayWeight(index).toStringAsFixed(2)}%', style: const TextStyle(fontSize: 11, color: _blue, fontWeight: FontWeight.bold))),
                      dense: true,
                      minVerticalPadding: 8,
                      trailing: PopupMenuButton<String>(
                        onSelected: (value) {
                          if (value == 'edit') _editLine(index);
                          if (value == 'delete') setState(() {
                            _lines.removeAt(index);
                            for (final remaining in _lines) { remaining.locked = false; }
                            _normalizeWeights();
                            _allocation = null;
                          });
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('Edit')),
                          PopupMenuItem(value: 'delete', child: Text('Remove')),
                        ],
                      ),
                    );
                  }),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: OutlinedButton.icon(onPressed: () => _editLine(), icon: const Icon(Icons.add), label: const Text('Add another stock')),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _calculate,
              icon: const Icon(Icons.calculate_outlined),
              label: const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Text('Calculate share quantities')),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(onPressed: _busy ? null : _saveBasket, icon: const Icon(Icons.bookmark_add_outlined), label: Text(_busy ? 'Saving…' : 'Save basket')),
          ],
          if (minimumForAllStocks != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Minimum to include every stock', style: TextStyle(fontWeight: FontWeight.w800, color: _navy)),
                    const SizedBox(height: 5),
                    Text('₹${minimumForAllStocks.toStringAsFixed(0)}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: _blue)),
                    const SizedBox(height: 4),
                    const Text('Theoretical minimum based on current entered prices and target weights to allocate at least one share to each constituent. Actual whole-share allocation can still vary.', style: TextStyle(fontSize: 11, height: 1.35, color: Color(0xFF58738B))),
                    if (enteredBudget > 0 && enteredBudget < minimumForAllStocks)
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Text('Your entered amount is below this estimate by ₹${(minimumForAllStocks - enteredBudget).toStringAsFixed(0)}.', style: const TextStyle(color: _red, fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (allocation != null) ...[
            const SizedBox(height: 18),
            const Text('Your investment plan', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: _navy)),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      const Text('Invested'),
                      Text('₹${allocation.deployed.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    ]),
                    const SizedBox(height: 8),
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      const Text('Cash remaining'),
                      Text('₹${allocation.cashRemaining.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, color: _green)),
                    ]),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(value: allocation.deploymentPercent.clamp(0, 100) / 100, minHeight: 8, borderRadius: BorderRadius.circular(8)),
                    const SizedBox(height: 14),
                    const Divider(),
                    ...allocation.lines.map((line) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(line.constituent.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${line.quantity} shares × ₹${line.price.toStringAsFixed(2)}  •  target ₹${line.targetValue.toStringAsFixed(0)}'),
                      trailing: Text('₹${line.allocatedValue.toStringAsFixed(0)}', style: TextStyle(fontWeight: FontWeight.bold, color: line.quantity > 0 ? _green : _red)),
                    )),
                  ],
                ),
              ),
            ),
            const Text('Quantities use whole shares and the prices entered above. Review live prices and brokerage before placing orders.', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
          ],
          if (_saved.isNotEmpty) ...[
            const SizedBox(height: 22),
            const Text('Saved baskets', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: _navy)),
            ..._saved.map((basket) => Card(
              child: ListTile(
                leading: const Icon(Icons.bookmark_outline, color: _blue),
                title: Text(basket.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${basket.lines.length} stocks • ${basket.lines.fold<double>(0, (s, l) => s + l.weight).toStringAsFixed(2)}% allocated'),
                onTap: () => _openSaved(basket),
                trailing: IconButton(onPressed: () => _deleteSaved(basket), icon: const Icon(Icons.delete_outline)),
              ),
            )),
          ],
        ],
      ),
    );
  }

  Widget _message(String text, Color color) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: color.withOpacity(.08), borderRadius: BorderRadius.circular(12)),
    child: Text(text, style: TextStyle(color: color, fontSize: 12)),
  );
}
