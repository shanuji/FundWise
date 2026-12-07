import 'package:flutter/material.dart';
import 'data/basktiq_ledger.dart';

const _ink = Color(0xFF0B1B35);
const _blue = Color(0xFF126A91);

class PortfolioPage extends StatefulWidget {
  const PortfolioPage({super.key});

  @override
  State<PortfolioPage> createState() => _PortfolioPageState();
}

class _PortfolioPageState extends State<PortfolioPage> {
  final _ledger = BasktIqLedger.instance;
  double _wallet = 0;
  double _available = 0;
  List<Map<String, Object?>> _baskets = [];
  final Map<String, List<Map<String, Object?>>> _holdings = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() { _loading = true; _error = null; });
    try {
      final wallet = await _ledger.sharedWalletBalance();
      final available = await _ledger.availableSharedCash();
      final baskets = await _ledger.listBaskets();
      final holdings = <String, List<Map<String, Object?>>>{};
      for (final basket in baskets) {
        final id = basket['id'] as String;
        holdings[id] = await _ledger.basketHoldings(id);
      }
      if (!mounted) return;
      setState(() {
        _wallet = wallet;
        _available = available;
        _baskets = baskets;
        _holdings
          ..clear()
          ..addAll(holdings);
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.toString(); });
    }
  }

  Future<void> _cashMovement(bool deposit) async {
    final amount = TextEditingController();
    final note = TextEditingController();
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(deposit ? 'Add shared cash' : 'Withdraw shared cash'),
        content: Form(
          key: form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount (₹)'),
              validator: (v) {
                final n = double.tryParse(v ?? '');
                if (n == null || !n.isFinite || n <= 0) return 'Enter a valid amount';
                if (!deposit && n > _available + 0.000001) return 'Exceeds unreserved cash';
                return null;
              },
            ),
            const SizedBox(height: 10),
            TextField(controller: note, decoration: const InputDecoration(labelText: 'Note (optional)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () {
            if (form.currentState?.validate() ?? false) Navigator.pop(context, true);
          }, child: const Text('Confirm')),
        ],
      ),
    );
    if (ok == true) {
      final value = double.parse(amount.text) * (deposit ? 1 : -1);
      try {
        await _ledger.recordCashMovement(
          entryId: 'CASH-${DateTime.now().microsecondsSinceEpoch}',
          externalReference: 'MANUAL-CASH-${DateTime.now().microsecondsSinceEpoch}',
          amount: value,
          effectiveAt: DateTime.now(),
          note: note.text.trim().isEmpty ? (deposit ? 'Manual deposit' : 'Manual withdrawal') : note.text.trim(),
        );
        await _refresh();
      } catch (e) {
        if (mounted) setState(() => _error = e.toString());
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
          const Text('Portfolio', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: _ink)),
          const SizedBox(height: 4),
          const Text('Your baskets and the shared cash wallet', style: TextStyle(color: Color(0xFF58738B))),
          const SizedBox(height: 18),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('SHARED CASH WALLET', style: TextStyle(fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: Color(0xFF58738B))),
                const SizedBox(height: 8),
                Text('₹${_wallet.toStringAsFixed(2)}', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: _ink)),
                const SizedBox(height: 5),
                Text('Available after reservations  ₹${_available.toStringAsFixed(2)}', style: const TextStyle(color: Color(0xFF168A68), fontWeight: FontWeight.w700)),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(child: FilledButton.icon(onPressed: () => _cashMovement(true), icon: const Icon(Icons.add), label: const Text('Deposit'))),
                  const SizedBox(width: 10),
                  Expanded(child: OutlinedButton.icon(onPressed: () => _cashMovement(false), icon: const Icon(Icons.south_west), label: const Text('Withdraw'))),
                ]),
                const SizedBox(height: 8),
                const Text('Cash is shared across baskets. Active plan reservations reduce the amount available for new purchases.', style: TextStyle(fontSize: 11, color: Color(0xFF58738B), height: 1.35)),
              ]),
            ),
          ),
          const SizedBox(height: 20),
          Row(children: [
            const Expanded(child: Text('Your baskets', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: _ink))),
            Text('${_baskets.length}', style: const TextStyle(color: _blue, fontWeight: FontWeight.w800)),
            IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh_rounded)),
          ]),
          if (_loading) const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator())),
          if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
          if (!_loading && _baskets.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('No baskets saved yet. Build and save your first basket to see it here.'))),
          ..._baskets.map((basket) {
            final id = basket['id'] as String;
            final lines = _holdings[id] ?? const <Map<String, Object?>>[];
            final count = basket['constituent_count'] ?? 0;
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ExpansionTile(
                leading: const CircleAvatar(backgroundColor: Color(0xFFDDF1FB), child: Icon(Icons.donut_small_rounded, color: _blue)),
                title: Text(basket['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800, color: _ink)),
                subtitle: Text('$count target constituents • ${lines.length} holdings'),
                children: [
                  if (lines.isEmpty)
                    const ListTile(title: Text('No shares recorded in this basket yet.'))
                  else
                    ...lines.map((line) => ListTile(
                      dense: true,
                      title: Text('${line['company_name']}'),
                      subtitle: Text('${line['symbol']} • ${line['exchange']}'),
                      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text('${line['quantity']} shares', style: const TextStyle(fontWeight: FontWeight.w800)),
                        Text('Avg ₹${(line['average_cost'] as num).toStringAsFixed(2)}', style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
                      ]),
                    )),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                    child: Text('Target allocation: ${(basket['target_weight_total'] as num).toStringAsFixed(1)}%', style: const TextStyle(fontSize: 11, color: Color(0xFF58738B))),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 8),
          const Text('Holdings are tracked independently inside each basket. This screen does not place orders or estimate market value without verified quotes.', style: TextStyle(fontSize: 11, color: Color(0xFF58738B), height: 1.4)),
        ],
      ),
    );
  }
}
