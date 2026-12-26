import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tradebook_importer.dart';
import 'portfolio_allocation.dart';

import 'basket_models.dart';
import 'basket_optimizer.dart';
import 'basket_quantity_editor.dart';
import 'nse_symbol_lookup.dart';
import 'market_data/market_price_provider.dart';
import 'market_data/yahoo_nse_price_provider.dart';

const _navy = Color(0xFF0B1B35);
const _blue = Color(0xFF126A91);
const _green = Color(0xFF168A68);
const _red = Color(0xFFCF4354);

class _DraftLine {
  String symbol;
  String name;
  double weight;
  double price;

  _DraftLine({
    required this.symbol,
    required this.name,
    required this.weight,
    required this.price,
  });

  Map<String, Object?> toJson() => {
        'symbol': symbol,
        'name': name,
        'weight': weight,
        'price': price,
      };

  factory _DraftLine.fromJson(Map<String, Object?> json) => _DraftLine(
        symbol: (json['symbol'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        weight: (json['weight'] as num?)?.toDouble() ?? 0,
        price: (json['price'] as num?)?.toDouble() ?? 0,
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
  final MarketPriceProvider? priceProvider;

  const BasketBuilderPage({super.key, this.priceProvider});

  @override
  State<BasketBuilderPage> createState() => _BasketBuilderPageState();
}

class _BasketBuilderPageState extends State<BasketBuilderPage> {
  final _optimizer = const BasketOptimizer();
  final _quantityEditor = const BasketQuantityEditor();
  late final MarketPriceProvider _priceProvider;
  final _budgetController = TextEditingController(text: '100000');
  final _nameController = TextEditingController(text: 'My new basket');
  final _lines = <_DraftLine>[];
  final _saved = <_SavedBasket>[];
  String? _editingBasketId;
  final _stalePriceSymbols = <String>{};
  List<ImportedPosition> _tradebookPositions = [];
  int _tradebookTradeCount = 0;
  int _tradebookSkippedRows = 0;
  BasketAllocation? _allocation;
  bool _busy = false;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _priceProvider = widget.priceProvider ?? PersistedManualPriceProvider(
      fallback: YahooNsePriceProvider(),
    );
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

  Future<void> _editLine([int? index]) async {
    final old = index == null ? null : _lines[index];
    final symbol = TextEditingController(text: old?.symbol ?? '');
    final name = TextEditingController(text: old?.name ?? '');
    final nameFocus = FocusNode();
    final weight = TextEditingController(text: old == null ? '' : old.weight.toString());
    final price = TextEditingController(
      text: old == null || old.price == 0 ? '' : old.price.toStringAsFixed(2),
    );
    var priceManuallyEdited = false;
    final form = GlobalKey<FormState>();

    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(old == null ? 'Add constituent' : 'Edit constituent'),
        content: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              RawAutocomplete<NseStockSuggestion>(
                textEditingController: name,
                focusNode: nameFocus,
                displayStringForOption: (option) => option.name,
                optionsBuilder: (value) => NseSymbolLookup.suggest(value.text),
                onSelected: (selection) async {
                  name.text = selection.name;
                  symbol.text = selection.symbol;
                  // Keep the editable field valid while the quote request runs.
                  price.clear();
                  try {
                    final quotes = await _priceProvider.fetchQuotes([selection.symbol]);
                    if (dialogContext.mounted) {
                      price.text = quotes[selection.symbol.toUpperCase()]?.price.toStringAsFixed(2) ?? '';
                    }
                  } catch (_) {
                    if (dialogContext.mounted) price.clear();
                  }
                },
                fieldViewBuilder: (context, controller, focusNode, onSubmitted) =>
                    TextFormField(
                  controller: controller,
                  focusNode: focusNode,
                  decoration: const InputDecoration(
                    labelText: 'Company / stock name',
                    hintText: 'Edit the OCR name or search for the correct company',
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
                decoration: const InputDecoration(labelText: 'NSE symbol'),
              ),
              TextFormField(
                controller: weight,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Target weight (%)'),
                validator: (v) {
                  final n = double.tryParse(v ?? '');
                  return n == null || !n.isFinite || n <= 0 || n > 100
                      ? 'Enter a percentage above 0'
                      : null;
                },
              ),
              TextFormField(
                controller: price,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Latest share price (₹)',
                  helperText: 'Auto-filled after choosing a ticker; you can edit it.',
                ),
                onChanged: (_) => priceManuallyEdited = true,
                validator: (v) {
                  if ((v ?? '').trim().isEmpty) return null;
                  final n = double.tryParse(v!.trim());
                  return n == null || !n.isFinite || n <= 0
                      ? 'Enter a valid price or leave it blank to refresh later'
                      : null;
                },
              ),
            ]),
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
      final duplicate = resolvedSymbol.isNotEmpty && _lines.asMap().entries.any((entry) =>
          entry.key != index &&
          entry.value.symbol.trim().toUpperCase() == resolvedSymbol);
      if (duplicate) {
        if (mounted) setState(() => _error = 'This stock is already in the basket. Edit the existing row instead of adding it twice.');
      } else {
        double? latestPrice;
        if (resolvedSymbol.isNotEmpty) {
          try {
            final quotes = await _priceProvider.fetchQuotes([resolvedSymbol]);
            latestPrice = quotes[resolvedSymbol]?.price;
          } catch (_) {}
        }
        final typedPrice = double.tryParse(price.text.trim());
        final sameSymbol = old?.symbol.trim().toUpperCase() == resolvedSymbol;
        final validTypedPrice = typedPrice != null &&
            typedPrice.isFinite && typedPrice > 0;
        final selectedPrice = (priceManuallyEdited && validTypedPrice
                ? typedPrice
                : latestPrice) ??
            (validTypedPrice ? typedPrice : (sameSymbol ? old?.price : null)) ??
            0.0;
        final previousSymbol = old?.symbol.trim().toUpperCase();
        final line = _DraftLine(
          symbol: resolvedSymbol,
          name: name.text.trim(),
          weight: double.parse(weight.text),
          price: selectedPrice,
        );
        if (mounted) {
          setState(() {
            if (index == null) {
              _lines.add(line);
            } else {
              _lines[index] = line;
            }
            _allocation = null;
            if (previousSymbol != null) _stalePriceSymbols.remove(previousSymbol);
            if (resolvedSymbol.isNotEmpty) _stalePriceSymbols.remove(resolvedSymbol);
            _error = null;
            _notice = resolvedSymbol.isEmpty
                ? 'Constituent saved without a ticker. Edit it and choose the correct NSE symbol before calculating.'
                : latestPrice == null
                    ? 'Ticker saved. Latest quote was unavailable; refresh prices or enter a price before calculating.'
                    : 'Ticker confirmed and latest available price filled for $resolvedSymbol.';
          });
        }
      }
    }
    nameFocus.dispose();
    symbol.dispose();
    name.dispose();
    weight.dispose();
    price.dispose();
  }

  Future<void> _refreshPrices() async {
    final symbols = _lines.map((line) => line.symbol).where((s) => s.trim().isNotEmpty).toSet().toList();
    if (symbols.isEmpty) {
      setState(() => _error = 'Add or import stocks with NSE tickers before refreshing prices.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = 'Fetching latest available NSE quotes…'; });
    try {
      final quotes = await _priceProvider.fetchQuotes(symbols);
      if (!mounted) return;
      setState(() {
        var updated = 0;
        _stalePriceSymbols
          ..clear()
          ..addAll(_lines
              .where((line) => line.price > 0 && !quotes.containsKey(line.symbol.toUpperCase()))
              .map((line) => line.symbol.toUpperCase()));
        for (final line in _lines) {
          final quote = quotes[line.symbol.toUpperCase()];
          if (quote != null) { line.price = quote.price; updated++; }
        }
        _busy = false;
        _allocation = null;
        final sources = quotes.values.map((quote) => quote.source).toSet().join(', ');
        _notice = updated == 0
            ? 'No quotes returned. The selected provider may be unavailable or rate-limited. Prices were not changed.'
            : 'Updated $updated of ${symbols.length} stocks from $sources. ${_stalePriceSymbols.isNotEmpty ? '${_stalePriceSymbols.length} cached prices remain stale: ${_stalePriceSymbols.join(', ')}. ' : ''}Verify prices before trading.';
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
          _stalePriceSymbols.clear();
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
        allowedExtensions: ['csv', 'xlsx'],
        withData: true,
      );
      if (picked == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final bytes = picked.files.single.bytes;
      if (bytes == null) throw const FormatException('Could not read the selected Excel file.');
      final imported = picked.files.single.extension?.toLowerCase() == 'csv'
          ? TradebookImport.parseCsv(bytes)
          : TradebookImport.parseXlsx(bytes);
      if (imported.skippedRowCount > 0) {
        if (!mounted) return;
        final proceed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Incomplete tradebook detected'),
            content: Text(
              '${imported.skippedRowCount} executed buy/sell rows have missing or invalid symbol, date, quantity or price. The basket draft may therefore omit trades and show an incomplete portfolio. Fix the file and retry, or explicitly continue with the valid rows only.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel import'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Import valid rows'),
              ),
            ],
          ),
        );
        if (proceed != true) {
          if (mounted) setState(() {
            _busy = false;
            _notice = 'Import cancelled. Existing basket draft was left unchanged.';
          });
          return;
        }
      }
      final open = imported.positions.where((position) => position.netQuantity > 0).toList();
      if (open.isEmpty) throw const FormatException('No open long holdings were found in this tradebook.');
      final weight = 100.0 / open.length;
      final lines = <_DraftLine>[];
      for (final position in open) {
        final name = await NseSymbolLookup.nameForSymbol(position.symbol) ?? position.symbol;
        lines.add(_DraftLine(symbol: position.symbol, name: name, weight: weight, price: 0));
      }
      if (!mounted) return;
      setState(() {
        _tradebookPositions = imported.positions;
        _tradebookTradeCount = imported.trades.length;
        _tradebookSkippedRows = imported.skippedRowCount;
        _lines
          ..clear()
          ..addAll(lines);
        _stalePriceSymbols.clear();
        _allocation = null;
        _busy = false;
        _notice = 'Imported ${imported.trades.length} valid trades across ${imported.positions.length} symbols. Added ${open.length} open holdings to the editable basket. Initial weights are equal placeholders; edit them to your target allocation.' + (imported.skippedRowCount > 0 ? ' WARNING: ${imported.skippedRowCount} executed rows were skipped; this draft may be incomplete.' : '') + ' Fetching latest available quotes…';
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
      setState(() { _error = 'NSE ticker missing for: ${missingTickers.join(', ')}. Edit those stocks before calculating.'; _allocation = null; });
      return;
    }
    final missingPrices = _lines.where((line) => !line.price.isFinite || line.price <= 0).map((line) => line.name).toList();
    if (missingPrices.isNotEmpty) {
      setState(() { _error = 'Enter a valid current share price for: ${missingPrices.join(', ')}. Tap Refresh prices or enter prices manually.'; _allocation = null; });
      return;
    }
    final symbols = _lines.map((line) => line.symbol.trim().toUpperCase()).toList();
    if (symbols.toSet().length != symbols.length) {
      setState(() { _error = 'Duplicate NSE symbols found. Keep each stock only once.'; _allocation = null; });
      return;
    }
    if ((_weightTotal - 100).abs() > 0.05) {
      setState(() { _error = 'Target weights currently total ${_weightTotal.toStringAsFixed(2)}%. They must total 100%.'; _allocation = null; });
      return;
    }
    try {
      final result = _optimizer.calculate(
        budget: budget,
        constituents: _lines.map((line) => BasketConstituent(
          symbol: line.symbol,
          name: line.name,
          targetWeight: line.weight,
        )).toList(),
        prices: {for (final line in _lines) line.symbol.toUpperCase(): line.price},
      );
      setState(() { _allocation = result; _error = null; _notice = null; });
    } catch (e) {
      setState(() { _error = e.toString().replaceFirst('Invalid argument(s): ', ''); _allocation = null; });
    }
  }


  bool _updatePlannedQuantity(String symbol, int quantity) {
    final current = _allocation;
    if (current == null) return false;
    try {
      final updated = _quantityEditor.apply(
        original: current,
        quantities: {symbol: quantity},
      );
      setState(() {
        _allocation = updated;
        _error = null;
        _notice = 'Quantities and actual portfolio weights recalculated.';
      });
      return true;
    } on ArgumentError catch (e) {
      setState(() => _error = e.message?.toString() ?? 'Invalid quantity adjustment.');
      return false;
    }
  }

  Future<void> _saveBasket() async {
    final nonEmptySymbols = _lines
        .map((line) => line.symbol.trim().toUpperCase())
        .where((symbol) => symbol.isNotEmpty)
        .toList();
    if (nonEmptySymbols.toSet().length != nonEmptySymbols.length) {
      setState(() => _error = 'Duplicate NSE symbols found. Resolve duplicates before saving.');
      return;
    }
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give this basket a name before saving.');
      return;
    }
    final _wasEditing = _editingBasketId != null && _saved.any((basket) => basket.id == _editingBasketId);
    final id = _editingBasketId ?? DateTime.now().microsecondsSinceEpoch.toString();
    final updated = _SavedBasket(
      id,
      name,
      _lines.map((line) => _DraftLine(
        symbol: line.symbol,
        name: line.name,
        weight: line.weight,
        price: line.price,
      )).toList(),
    );
    setState(() {
      final existingIndex = _saved.indexWhere((basket) => basket.id == id);
      if (existingIndex >= 0) {
        _saved[existingIndex] = updated;
      } else {
        _saved.insert(0, updated);
      }
      _editingBasketId = id;
      _error = null;
      _notice = 'Saved basket “$name” updated.';
    });
    await _persistSaved();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_wasEditing ? 'Basket updated on this device.' : 'Basket saved on this device.')),
    );
  }

  void _openSaved(_SavedBasket basket) {
    setState(() {
      _editingBasketId = basket.id;
      _nameController.text = basket.name;
      _lines
        ..clear()
        ..addAll(basket.lines.map((line) => _DraftLine(
          symbol: line.symbol,
          name: line.name,
          weight: line.weight,
          price: line.price,
        )));
      _stalePriceSymbols
        ..clear()
        ..addAll(basket.lines.where((line) => line.price > 0).map((line) => line.symbol.toUpperCase()));
      _allocation = null;
      _error = null;
      _notice = 'Loaded saved basket “${basket.name}”.';
    });
  }

  void _startNewDraft() {
    setState(() {
      _editingBasketId = null;
      _nameController.text = 'My new basket';
      _lines.clear();
      _stalePriceSymbols.clear();
      _allocation = null;
      _error = null;
      _notice = 'Started a new basket draft. Previously saved baskets are unchanged.';
    });
  }

  Future<void> _deleteSaved(_SavedBasket basket) async {
    setState(() {
      _saved.removeWhere((item) => item.id == basket.id);
      if (_editingBasketId == basket.id) _editingBasketId = null;
    });
    await _persistSaved();

    // A deleted basket must not continue consuming the user's broker shares
    // through orphaned virtual allocations.
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('basktiq_portfolio_allocations_v1') ?? '{}';
      final book = PortfolioAllocationBook.fromJson(jsonDecode(raw));
      book.removeBasket(basket.id);
      await prefs.setString(
        'basktiq_portfolio_allocations_v1',
        jsonEncode(book.toJson()),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _notice =
            'Basket deleted, but its old portfolio allocations could not be cleaned up: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final allocation = _allocation;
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
                if (_editingBasketId != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _startNewDraft,
                      icon: const Icon(Icons.add_circle_outline, color: Colors.white),
                      label: const Text('Start a new basket', style: TextStyle(color: Colors.white)),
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
                    onChanged: (_) => setState(() => _allocation = null),
                  ),
                ],
              ),
            ),
          ),
          const Text('Constituents', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: _navy)),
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
                itemBuilder: (_) => const [PopupMenuItem(value: 'tradebook', child: Text('Import tradebook CSV / Excel'))],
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
                Text('$_tradebookTradeCount valid trades • ${_tradebookPositions.length} symbols • FIFO realised P&L before charges${_tradebookSkippedRows > 0 ? ' • $_tradebookSkippedRows rows skipped' : ''}', style: const TextStyle(fontSize: 12, color: Color(0xFF58738B))),
                const SizedBox(height: 8),
                ..._tradebookPositions.where((p) => p.netQuantity != 0).map((p) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(p.symbol, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('Net qty ${p.netQuantity.toStringAsFixed(0)} • Avg cost ₹${p.averageCost.toStringAsFixed(2)}'),
                  trailing: Text('₹${p.realisedPnl.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w700, color: p.realisedPnl >= 0 ? _green : _red)),
                )),
                const Text('Tradebook does not include charges or current quotes. Unrealised P&L and exact net P&L require a price feed plus broker charges/contract-note data.', style: TextStyle(fontSize: 11, color: Color(0xFF58738B))),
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
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => _editLine(),
                      icon: const Icon(Icons.add),
                      label: const Text('Add constituent manually'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _saveBasket,
                      icon: const Icon(Icons.bookmark_add_outlined),
                      label: const Text('Save empty basket'),
                    ),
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
                      subtitle: Text(line.price > 0 ? '${line.symbol.isEmpty ? 'Ticker needed' : line.symbol}  •  ₹${line.price.toStringAsFixed(2)}${_stalePriceSymbols.contains(line.symbol.toUpperCase()) ? '  •  STALE PRICE — refresh before use' : ''}' : '${line.symbol.isEmpty ? 'Ticker needed' : line.symbol}  •  Price needed', style: TextStyle(color: line.price > 0 && line.symbol.isNotEmpty ? (_stalePriceSymbols.contains(line.symbol.toUpperCase()) ? _red : const Color(0xFF58738B)) : _red, fontSize: 12)),
                      leading: CircleAvatar(radius: 23, backgroundColor: const Color(0xFFDDF1FB), child: Text('${line.weight.toStringAsFixed(2)}%', style: const TextStyle(fontSize: 11, color: _blue, fontWeight: FontWeight.bold))),
                      dense: true,
                      minVerticalPadding: 8,
                      trailing: PopupMenuButton<String>(
                        onSelected: (value) {
                          if (value == 'edit') _editLine(index);
                          if (value == 'delete') setState(() {
                            final removed = _lines.removeAt(index);
                            _stalePriceSymbols.remove(removed.symbol.toUpperCase());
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
            OutlinedButton.icon(onPressed: _saveBasket, icon: const Icon(Icons.bookmark_add_outlined), label: const Text('Save basket')),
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
                    ...allocation.lines.map((line) => _EditableQuantityLine(
                      key: ValueKey(line.constituent.symbol.toUpperCase()),
                      line: line,
                      actualWeightPercent: _quantityEditor.actualWeightPercent(
                        allocation, line.constituent.symbol,
                      ),
                      onQuantityChanged: (quantity) => _updatePlannedQuantity(
                        line.constituent.symbol, quantity,
                      ),
                    )),
                  ],
                ),
              ),
            ),
            const Text('Edit any quantity below. Actual weights recalculate immediately from share quantity × price and are normalised to 100% of the deployed amount. The total investment budget is enforced.', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
          ],
          if (_saved.isNotEmpty) ...[
            const SizedBox(height: 22),
            const Text('Saved baskets', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: _navy)),
            ..._saved.map((basket) => Card(
              child: ListTile(
                leading: const Icon(Icons.bookmark_outline, color: _blue),
                title: Text(basket.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${basket.lines.length} stocks • ${basket.lines.fold<double>(0, (s, l) => s + l.weight).toStringAsFixed(1)}% allocated'),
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


class _EditableQuantityLine extends StatefulWidget {
  final BasketAllocationLine line;
  final double actualWeightPercent;
  final bool Function(int) onQuantityChanged;

  const _EditableQuantityLine({
    super.key,
    required this.line,
    required this.actualWeightPercent,
    required this.onQuantityChanged,
  });

  @override
  State<_EditableQuantityLine> createState() => _EditableQuantityLineState();
}

class _EditableQuantityLineState extends State<_EditableQuantityLine> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.line.quantity.toString());
    _focusNode = FocusNode()..addListener(_handleFocusChange);
  }

  void _handleFocusChange() {
    if (_focusNode.hasFocus) return;

    // A blank or otherwise incomplete edit is not a quantity change. Restore
    // the last accepted value when the user leaves the field so the UI never
    // displays a value that the allocation model did not accept.
    final acceptedText = widget.line.quantity.toString();
    if (_controller.text != acceptedText) {
      _controller.value = TextEditingValue(
        text: acceptedText,
        selection: TextSelection.collapsed(offset: acceptedText.length),
      );
    }
  }

  @override
  void didUpdateWidget(covariant _EditableQuantityLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.line.quantity != widget.line.quantity &&
        _controller.text != widget.line.quantity.toString()) {
      _controller.value = TextEditingValue(
        text: widget.line.quantity.toString(),
        selection: TextSelection.collapsed(offset: widget.line.quantity.toString().length),
      );
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(line.constituent.name, style: const TextStyle(fontWeight: FontWeight.w700, color: _navy)),
                const SizedBox(height: 3),
                Text(
                  '₹${line.price.toStringAsFixed(2)} × ${line.quantity} = ₹${line.allocatedValue.toStringAsFixed(2)}',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF58738B)),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 76,
            child: TextFormField(
              controller: _controller,
              focusNode: _focusNode,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              decoration: const InputDecoration(
                labelText: 'Qty',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 9),
                border: OutlineInputBorder(),
              ),
              onChanged: (value) {
                final parsed = int.tryParse(value.trim());
                if (parsed != null && parsed >= 0 &&
                    !widget.onQuantityChanged(parsed)) {
                  _controller.value = TextEditingValue(
                    text: line.quantity.toString(),
                    selection: TextSelection.collapsed(offset: line.quantity.toString().length),
                  );
                }
              },
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 66,
            child: Text(
              '${widget.actualWeightPercent.toStringAsFixed(2)}%',
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w800, color: _blue),
            ),
          ),
        ],
      ),
    );
  }
}
