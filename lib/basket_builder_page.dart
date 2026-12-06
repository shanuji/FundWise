import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'basket_models.dart';
import 'basket_optimizer.dart';
import 'nse_symbol_lookup.dart';

const _navy = Color(0xFF071B49);
const _blue = Color(0xFF0878FF);
const _green = Color(0xFF08B86A);
const _red = Color(0xFFE34D59);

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
  const BasketBuilderPage({super.key});

  @override
  State<BasketBuilderPage> createState() => _BasketBuilderPageState();
}

class _BasketBuilderPageState extends State<BasketBuilderPage> {
  final _optimizer = const BasketOptimizer();
  final _budgetController = TextEditingController(text: '100000');
  final _nameController = TextEditingController(text: 'My new basket');
  final _lines = <_DraftLine>[];
  final _saved = <_SavedBasket>[];
  BasketAllocation? _allocation;
  bool _busy = false;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  @override
  void dispose() {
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
    final weight = TextEditingController(
        text: old == null ? '' : old.weight.toString());
    final price = TextEditingController(
        text: old == null || old.price == 0 ? '' : old.price.toString());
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
                TextFormField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Company / stock name'),
                  validator: (v) => v == null || v.trim().isEmpty ? 'Enter a name' : null,
                ),
                TextFormField(
                  controller: symbol,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'NSE symbol'),
                  validator: (v) => null,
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
                  decoration: const InputDecoration(labelText: 'Current share price (₹)'),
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
        resolvedSymbol = (await NseSymbolLookup.resolve(name.text.trim()) ?? '').toUpperCase();
      }
      if (resolvedSymbol.isEmpty) {
        if (mounted) setState(() => _error = 'Ticker not found automatically. Please enter the NSE symbol for "${name.text.trim()}" and save again.');
        symbol.dispose();
        name.dispose();
        weight.dispose();
        price.dispose();
        return;
      }
      final line = _DraftLine(
        symbol: resolvedSymbol,
        name: name.text.trim(),
        weight: double.parse(weight.text),
        price: double.parse(price.text),
      );
      setState(() {
        if (index == null) {
          _lines.add(line);
        } else {
          _lines[index] = line;
        }
        _allocation = null;
        _error = null;
      });
    }
    symbol.dispose();
    name.dispose();
    weight.dispose();
    price.dispose();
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
        final rowTolerance = heights.isEmpty ? 12.0 : (heights[heights.length ~/ 2] * 0.85).clamp(8.0, 28.0);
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
        final percentPattern = RegExp(r'([0-9]{1,3}(?:[.,][0-9]+)?)\s*%');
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

          // Take the first percentage: in a rebalance panel the second
          // percentage is the change (+/-), not the target holding weight.
          final match = percentPattern.firstMatch(rowText);
          if (match == null) continue;
          final weight = double.tryParse(match.group(1)!.replaceAll(',', '.'));
          if (weight == null || !weight.isFinite || weight <= 0 || weight > 100) continue;

          var company = rowText.substring(0, match.start).trim();
          company = company.replaceAll(RegExp(r'^[^A-Za-z0-9]+'), '');
          company = company.replaceAll(RegExp(r'[^A-Za-z0-9&()., -]+$'), '').trim();

          // The holding-type column can be captured between company and weight.
          for (final type in holdingTypes) {
            company = company.replaceFirst(RegExp(r'\s+' + RegExp.escape(type) + r'\s*
          if (company.length < 3 || !RegExp(r'[A-Za-z]').hasMatch(company)) continue;
          if (ignored.any((label) => company.toLowerCase() == label)) continue;

          final normalized = company.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          if (!seen.add(normalized)) continue;
          final resolvedSymbol = await NseSymbolLookup.resolve(company);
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
          _notice = 'Read ${extracted.length} stock rows; matched ${resolvedCount} NSE tickers automatically. Review every company, ticker and weight. Unmatched tickers need manual entry.';
          _busy = false;
        });
      } finally {
        await recognizer.close();
      }
    } catch (e) {
      if (mounted) setState(() { _error = 'Could not read screenshot: $e'; _busy = false; });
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

  Future<void> _saveBasket() async {
    if (_lines.isEmpty || (_weightTotal - 100).abs() > 0.05) {
      setState(() => _error = 'Add constituents whose target weights total 100% before saving.');
      return;
    }
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give this basket a name before saving.');
      return;
    }
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    setState(() {
      _saved.insert(0, _SavedBasket(
        id,
        name,
        _lines.map((line) => _DraftLine(
          symbol: line.symbol,
          name: line.name,
          weight: line.weight,
          price: line.price,
        )).toList(),
      ));
    });
    await _persistSaved();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Basket saved on this device.')),
    );
  }

  void _openSaved(_SavedBasket basket) {
    setState(() {
      _nameController.text = basket.name;
      _lines
        ..clear()
        ..addAll(basket.lines.map((line) => _DraftLine(
          symbol: line.symbol,
          name: line.name,
          weight: line.weight,
          price: line.price,
        )));
      _allocation = null;
      _error = null;
      _notice = 'Loaded saved basket “${basket.name}”.';
    });
  }

  Future<void> _deleteSaved(_SavedBasket basket) async {
    setState(() => _saved.removeWhere((item) => item.id == basket.id));
    await _persistSaved();
  }

  @override
  Widget build(BuildContext context) {
    final allocation = _allocation;
    return Scaffold(
      backgroundColor: const Color(0xFFF3F7FC),
      appBar: AppBar(
        backgroundColor: _navy,
        foregroundColor: Colors.white,
        title: const Text('Basket builder', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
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
                const Text('BUILD YOUR OWN SMALLCASE', style: TextStyle(color: Colors.white70, letterSpacing: 1, fontSize: 11)),
                const SizedBox(height: 8),
                const Text('Your stocks. Your weights. Your investment.', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 14),
                TextField(
                  controller: _nameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Basket name',
                    labelStyle: const TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white38)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white)),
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
          Row(
            children: [
              const Expanded(child: Text('Constituents', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: _navy))),
              TextButton.icon(onPressed: _busy ? null : _importScreenshot, icon: const Icon(Icons.document_scanner_outlined), label: const Text('Scan image')),
              IconButton(onPressed: _busy ? null : () => _editLine(), icon: const Icon(Icons.add_circle, color: _blue), tooltip: 'Add stock'),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_notice != null) _message(_notice!, _blue),
          if (_error != null) _message(_error!, _red),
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
                      title: Text(line.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${line.symbol}  •  ₹${line.price.toStringAsFixed(2)}'),
                      leading: CircleAvatar(backgroundColor: _blue.withOpacity(.10), child: Text('${line.weight.toStringAsFixed(line.weight % 1 == 0 ? 0 : 1)}%', style: const TextStyle(fontSize: 11, color: _blue, fontWeight: FontWeight.bold))),
                      trailing: PopupMenuButton<String>(
                        onSelected: (value) {
                          if (value == 'edit') _editLine(index);
                          if (value == 'delete') setState(() { _lines.removeAt(index); _allocation = null; });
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
, caseSensitive: false), '').trim();
          }
          if (company.length < 3 || !RegExp(r'[A-Za-z]').hasMatch(company)) continue;
          if (ignored.any((label) => company.toLowerCase() == label)) continue;

          final normalized = company.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          if (!seen.add(normalized)) continue;
          final resolvedSymbol = await NseSymbolLookup.resolve(company);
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
          _notice = 'Read ${extracted.length} stock rows; matched ${resolvedCount} NSE tickers automatically. Review every company, ticker and weight. Unmatched tickers need manual entry.';
          _busy = false;
        });
      } finally {
        await recognizer.close();
      }
    } catch (e) {
      if (mounted) setState(() { _error = 'Could not read screenshot: $e'; _busy = false; });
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

  Future<void> _saveBasket() async {
    if (_lines.isEmpty || (_weightTotal - 100).abs() > 0.05) {
      setState(() => _error = 'Add constituents whose target weights total 100% before saving.');
      return;
    }
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give this basket a name before saving.');
      return;
    }
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    setState(() {
      _saved.insert(0, _SavedBasket(
        id,
        name,
        _lines.map((line) => _DraftLine(
          symbol: line.symbol,
          name: line.name,
          weight: line.weight,
          price: line.price,
        )).toList(),
      ));
    });
    await _persistSaved();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Basket saved on this device.')),
    );
  }

  void _openSaved(_SavedBasket basket) {
    setState(() {
      _nameController.text = basket.name;
      _lines
        ..clear()
        ..addAll(basket.lines.map((line) => _DraftLine(
          symbol: line.symbol,
          name: line.name,
          weight: line.weight,
          price: line.price,
        )));
      _allocation = null;
      _error = null;
      _notice = 'Loaded saved basket “${basket.name}”.';
    });
  }

  Future<void> _deleteSaved(_SavedBasket basket) async {
    setState(() => _saved.removeWhere((item) => item.id == basket.id));
    await _persistSaved();
  }

  @override
  Widget build(BuildContext context) {
    final allocation = _allocation;
    return Scaffold(
      backgroundColor: const Color(0xFFF3F7FC),
      appBar: AppBar(
        backgroundColor: _navy,
        foregroundColor: Colors.white,
        title: const Text('Basket builder', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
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
                const Text('BUILD YOUR OWN SMALLCASE', style: TextStyle(color: Colors.white70, letterSpacing: 1, fontSize: 11)),
                const SizedBox(height: 8),
                const Text('Your stocks. Your weights. Your investment.', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 14),
                TextField(
                  controller: _nameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Basket name',
                    labelStyle: const TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white38)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white)),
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
          Row(
            children: [
              const Expanded(child: Text('Constituents', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: _navy))),
              TextButton.icon(onPressed: _busy ? null : _importScreenshot, icon: const Icon(Icons.document_scanner_outlined), label: const Text('Scan image')),
              IconButton(onPressed: _busy ? null : () => _editLine(), icon: const Icon(Icons.add_circle, color: _blue), tooltip: 'Add stock'),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_notice != null) _message(_notice!, _blue),
          if (_error != null) _message(_error!, _red),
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
                      title: Text(line.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${line.symbol}  •  ₹${line.price.toStringAsFixed(2)}'),
                      leading: CircleAvatar(backgroundColor: _blue.withOpacity(.10), child: Text('${line.weight.toStringAsFixed(line.weight % 1 == 0 ? 0 : 1)}%', style: const TextStyle(fontSize: 11, color: _blue, fontWeight: FontWeight.bold))),
                      trailing: PopupMenuButton<String>(
                        onSelected: (value) {
                          if (value == 'edit') _editLine(index);
                          if (value == 'delete') setState(() { _lines.removeAt(index); _allocation = null; });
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
), '').trim();
          }
          if (company.length < 3 || !RegExp(r'[A-Za-z]').hasMatch(company)) continue;
          if (ignored.any((label) => company.toLowerCase() == label)) continue;

          final normalized = company.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          if (!seen.add(normalized)) continue;
          final resolvedSymbol = await NseSymbolLookup.resolve(company);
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
          _notice = 'Read ${extracted.length} stock rows; matched ${resolvedCount} NSE tickers automatically. Review every company, ticker and weight. Unmatched tickers need manual entry.';
          _busy = false;
        });
      } finally {
        await recognizer.close();
      }
    } catch (e) {
      if (mounted) setState(() { _error = 'Could not read screenshot: $e'; _busy = false; });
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

  Future<void> _saveBasket() async {
    if (_lines.isEmpty || (_weightTotal - 100).abs() > 0.05) {
      setState(() => _error = 'Add constituents whose target weights total 100% before saving.');
      return;
    }
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give this basket a name before saving.');
      return;
    }
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    setState(() {
      _saved.insert(0, _SavedBasket(
        id,
        name,
        _lines.map((line) => _DraftLine(
          symbol: line.symbol,
          name: line.name,
          weight: line.weight,
          price: line.price,
        )).toList(),
      ));
    });
    await _persistSaved();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Basket saved on this device.')),
    );
  }

  void _openSaved(_SavedBasket basket) {
    setState(() {
      _nameController.text = basket.name;
      _lines
        ..clear()
        ..addAll(basket.lines.map((line) => _DraftLine(
          symbol: line.symbol,
          name: line.name,
          weight: line.weight,
          price: line.price,
        )));
      _allocation = null;
      _error = null;
      _notice = 'Loaded saved basket “${basket.name}”.';
    });
  }

  Future<void> _deleteSaved(_SavedBasket basket) async {
    setState(() => _saved.removeWhere((item) => item.id == basket.id));
    await _persistSaved();
  }

  @override
  Widget build(BuildContext context) {
    final allocation = _allocation;
    return Scaffold(
      backgroundColor: const Color(0xFFF3F7FC),
      appBar: AppBar(
        backgroundColor: _navy,
        foregroundColor: Colors.white,
        title: const Text('Basket builder', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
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
                const Text('BUILD YOUR OWN SMALLCASE', style: TextStyle(color: Colors.white70, letterSpacing: 1, fontSize: 11)),
                const SizedBox(height: 8),
                const Text('Your stocks. Your weights. Your investment.', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 14),
                TextField(
                  controller: _nameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Basket name',
                    labelStyle: const TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white38)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white)),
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
          Row(
            children: [
              const Expanded(child: Text('Constituents', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: _navy))),
              TextButton.icon(onPressed: _busy ? null : _importScreenshot, icon: const Icon(Icons.document_scanner_outlined), label: const Text('Scan image')),
              IconButton(onPressed: _busy ? null : () => _editLine(), icon: const Icon(Icons.add_circle, color: _blue), tooltip: 'Add stock'),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_notice != null) _message(_notice!, _blue),
          if (_error != null) _message(_error!, _red),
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
                      title: Text(line.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${line.symbol}  •  ₹${line.price.toStringAsFixed(2)}'),
                      leading: CircleAvatar(backgroundColor: _blue.withOpacity(.10), child: Text('${line.weight.toStringAsFixed(line.weight % 1 == 0 ? 0 : 1)}%', style: const TextStyle(fontSize: 11, color: _blue, fontWeight: FontWeight.bold))),
                      trailing: PopupMenuButton<String>(
                        onSelected: (value) {
                          if (value == 'edit') _editLine(index);
                          if (value == 'delete') setState(() { _lines.removeAt(index); _allocation = null; });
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
, caseSensitive: false), '').trim();
          }
          if (company.length < 3 || !RegExp(r'[A-Za-z]').hasMatch(company)) continue;
          if (ignored.any((label) => company.toLowerCase() == label)) continue;

          final normalized = company.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          if (!seen.add(normalized)) continue;
          final resolvedSymbol = await NseSymbolLookup.resolve(company);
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
          _notice = 'Read ${extracted.length} stock rows; matched ${resolvedCount} NSE tickers automatically. Review every company, ticker and weight. Unmatched tickers need manual entry.';
          _busy = false;
        });
      } finally {
        await recognizer.close();
      }
    } catch (e) {
      if (mounted) setState(() { _error = 'Could not read screenshot: $e'; _busy = false; });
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

  Future<void> _saveBasket() async {
    if (_lines.isEmpty || (_weightTotal - 100).abs() > 0.05) {
      setState(() => _error = 'Add constituents whose target weights total 100% before saving.');
      return;
    }
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give this basket a name before saving.');
      return;
    }
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    setState(() {
      _saved.insert(0, _SavedBasket(
        id,
        name,
        _lines.map((line) => _DraftLine(
          symbol: line.symbol,
          name: line.name,
          weight: line.weight,
          price: line.price,
        )).toList(),
      ));
    });
    await _persistSaved();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Basket saved on this device.')),
    );
  }

  void _openSaved(_SavedBasket basket) {
    setState(() {
      _nameController.text = basket.name;
      _lines
        ..clear()
        ..addAll(basket.lines.map((line) => _DraftLine(
          symbol: line.symbol,
          name: line.name,
          weight: line.weight,
          price: line.price,
        )));
      _allocation = null;
      _error = null;
      _notice = 'Loaded saved basket “${basket.name}”.';
    });
  }

  Future<void> _deleteSaved(_SavedBasket basket) async {
    setState(() => _saved.removeWhere((item) => item.id == basket.id));
    await _persistSaved();
  }

  @override
  Widget build(BuildContext context) {
    final allocation = _allocation;
    return Scaffold(
      backgroundColor: const Color(0xFFF3F7FC),
      appBar: AppBar(
        backgroundColor: _navy,
        foregroundColor: Colors.white,
        title: const Text('Basket builder', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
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
                const Text('BUILD YOUR OWN SMALLCASE', style: TextStyle(color: Colors.white70, letterSpacing: 1, fontSize: 11)),
                const SizedBox(height: 8),
                const Text('Your stocks. Your weights. Your investment.', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 14),
                TextField(
                  controller: _nameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Basket name',
                    labelStyle: const TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white38)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white)),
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
          Row(
            children: [
              const Expanded(child: Text('Constituents', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: _navy))),
              TextButton.icon(onPressed: _busy ? null : _importScreenshot, icon: const Icon(Icons.document_scanner_outlined), label: const Text('Scan image')),
              IconButton(onPressed: _busy ? null : () => _editLine(), icon: const Icon(Icons.add_circle, color: _blue), tooltip: 'Add stock'),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_notice != null) _message(_notice!, _blue),
          if (_error != null) _message(_error!, _red),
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
                      title: Text(line.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${line.symbol}  •  ₹${line.price.toStringAsFixed(2)}'),
                      leading: CircleAvatar(backgroundColor: _blue.withOpacity(.10), child: Text('${line.weight.toStringAsFixed(line.weight % 1 == 0 ? 0 : 1)}%', style: const TextStyle(fontSize: 11, color: _blue, fontWeight: FontWeight.bold))),
                      trailing: PopupMenuButton<String>(
                        onSelected: (value) {
                          if (value == 'edit') _editLine(index);
                          if (value == 'delete') setState(() { _lines.removeAt(index); _allocation = null; });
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
