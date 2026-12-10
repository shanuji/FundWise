import 'package:flutter/material.dart';

import 'market_data/yahoo_nse_price_provider.dart';

const _navy = Color(0xFF0B1B35);
const _blue = Color(0xFF126A91);
const _green = Color(0xFF168A68);
const _red = Color(0xFFCF4354);

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _provider = YahooNsePriceProvider();
  bool _checking = false;
  bool? _quoteSourceAvailable;
  DateTime? _checkedAt;
  double? _testPrice;

  @override
  void dispose() {
    _provider.close();
    super.dispose();
  }

  Future<void> _testQuoteConnection() async {
    setState(() => _checking = true);
    final checkedAt = DateTime.now();
    try {
      final quotes = await _provider.fetchQuotes(['RELIANCE']);
      if (!mounted) return;
      final quote = quotes['RELIANCE'];
      setState(() {
        _quoteSourceAvailable = quote != null;
        _testPrice = quote?.price;
        _checkedAt = checkedAt;
        _checking = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _quoteSourceAvailable = false;
        _testPrice = null;
        _checkedAt = checkedAt;
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final quoteColor = _quoteSourceAvailable == null
        ? _blue
        : _quoteSourceAvailable! ? _green : _red;
    final quoteLabel = _quoteSourceAvailable == null
        ? 'Not tested'
        : _quoteSourceAvailable! ? 'Reachable' : 'Unavailable';

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 32),
      children: [
        const Text('Settings', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: _navy)),
        const SizedBox(height: 4),
        const Text('App status, data and connectivity', style: TextStyle(color: Color(0xFF58738B))),
        const SizedBox(height: 18),
        _section('DATA & STORAGE', [
          _statusTile(
            icon: Icons.storage_rounded,
            title: 'Portfolio database',
            subtitle: 'On-device SQLite storage · offline-first',
            status: 'Local',
            color: _green,
          ),
          const Divider(height: 1),
          _statusTile(
            icon: Icons.cloud_off_rounded,
            title: 'BasktIQ server sync',
            subtitle: 'No cloud/server endpoint is configured. Your ledger stays on this device.',
            status: 'Not configured',
            color: _red,
          ),
          const Divider(height: 1),
          _statusTile(
            icon: Icons.account_balance_outlined,
            title: 'Broker connection',
            subtitle: 'No broker login or order placement. Import your broker tradebook manually.',
            status: 'Not connected',
            color: _red,
          ),
        ]),
        const SizedBox(height: 16),
        _section('MARKET DATA', [
          _statusTile(
            icon: Icons.show_chart_rounded,
            title: 'Yahoo Finance quotes',
            subtitle: 'Unofficial NSE (.NS) and BSE (.BO) quote source. Availability and delays can vary.',
            status: quoteLabel,
            color: quoteColor,
          ),
          if (_checkedAt != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                'Last connection check: ${TimeOfDay.fromDateTime(_checkedAt!).format(context)}'
                '${_testPrice == null ? '' : ' · RELIANCE ₹${_testPrice!.toStringAsFixed(2)}'}',
                style: const TextStyle(fontSize: 12, color: Color(0xFF58738B)),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _checking ? null : _testQuoteConnection,
                icon: _checking
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.network_check_rounded),
                label: Text(_checking ? 'Checking quote source…' : 'Test market-data connection'),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        _section('APP', [
          _statusTile(
            icon: Icons.palette_outlined,
            title: 'Appearance',
            subtitle: 'Arctic Glass · Material 3',
            status: 'Active',
            color: _green,
          ),
          const Divider(height: 1),
          _statusTile(
            icon: Icons.info_outline_rounded,
            title: 'BasktIQ',
            subtitle: 'Smallcase-style basket builder and portfolio tracker',
            status: 'v1.0.0',
            color: _blue,
          ),
        ]),
        const SizedBox(height: 12),
        const Text(
          'A successful quote check confirms access to the public market-data source only. It does not indicate a broker or BasktIQ server connection.',
          style: TextStyle(fontSize: 11, height: 1.4, color: Color(0xFF58738B)),
        ),
      ],
    );
  }

  Widget _section(String title, List<Widget> children) => Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(title, style: const TextStyle(fontSize: 11, letterSpacing: 1.1, fontWeight: FontWeight.w800, color: Color(0xFF58738B))),
            ),
            ...children,
          ],
        ),
      );

  Widget _statusTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required String status,
    required Color color,
  }) => ListTile(
        leading: Icon(icon, color: _blue),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: _navy)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(subtitle, style: const TextStyle(fontSize: 12, height: 1.35)),
        ),
        trailing: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 108),
          child: Text(status, textAlign: TextAlign.end, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color)),
        ),
      );
}
