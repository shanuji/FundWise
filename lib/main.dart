import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'basket_builder_page.dart';
import 'portfolio_holdings_page.dart';

void main() => runApp(const BasktIQApp());

const _ice = Color(0xFFEAF5FF);
const _glacier = Color(0xFFBDE5FA);
const _midnight = Color(0xFF0B1B35);
const _cyan = Color(0xFF48C8E8);

class BasktIQApp extends StatelessWidget {
  const BasktIQApp({super.key});

  @override
  Widget build(BuildContext context) {
    const scheme = ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF126A91),
      onPrimary: Colors.white,
      secondary: _cyan,
      onSecondary: _midnight,
      error: Color(0xFFCF4354),
      onError: Colors.white,
      surface: Color(0xFFF7FBFF),
      onSurface: _midnight,
    );
    return MaterialApp(
      title: 'BasktIQ',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: _ice,
        fontFamily: 'Roboto',
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          foregroundColor: _midnight,
          elevation: 0,
          centerTitle: false,
          titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _midnight),
        ),
        cardTheme: CardThemeData(
          color: Colors.white.withValues(alpha: .78),
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: Colors.white.withValues(alpha: .9), width: 1.2),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white.withValues(alpha: .78),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: _glacier.withValues(alpha: .8))),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: _cyan, width: 1.6)),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: Colors.white.withValues(alpha: .88),
          indicatorColor: _glacier.withValues(alpha: .65),
          labelTextStyle: const WidgetStatePropertyAll(TextStyle(fontWeight: FontWeight.w700)),
        ),
      ),
      home: const BasktIQShell(),
    );
  }
}

class BasktIQShell extends StatefulWidget {
  const BasktIQShell({super.key});
  @override
  State<BasktIQShell> createState() => _BasktIQShellState();
}

class _BasktIQShellState extends State<BasktIQShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: false,
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFF7FCFF), Color(0xFFE2F2FF), Color(0xFFD8ECF8)],
          ),
        ),
        child: SafeArea(
          bottom: true,
          child: _tab == 0
              ? _Dashboard(onCreate: () => setState(() => _tab = 1))
              : _tab == 1
                  ? const BasketBuilderPage()
                  : const PortfolioHoldingsPage(),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (value) => setState(() => _tab = value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_rounded), label: 'Overview'),
          NavigationDestination(icon: Icon(Icons.add_chart_rounded), label: 'Build basket'),
          NavigationDestination(icon: Icon(Icons.account_balance_wallet_rounded), label: 'Portfolio'),
        ],
      ),
    );
  }
}

class _Dashboard extends StatefulWidget {
  final VoidCallback onCreate;
  const _Dashboard({required this.onCreate});

  @override
  State<_Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<_Dashboard> {
  int _basketCount = 0;
  int _holdingCount = 0;
  int _shareCount = 0;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _loadOverview();
  }

  Future<void> _loadOverview() async {
    final prefs = await SharedPreferences.getInstance();
    var basketCount = 0;
    var holdingCount = 0;
    var shareCount = 0;
    try {
      final baskets = jsonDecode(
        prefs.getString('basktiq_saved_target_baskets') ?? '[]',
      );
      if (baskets is List) basketCount = baskets.length;
    } catch (_) {}
    try {
      final holdings = jsonDecode(
        prefs.getString('basktiq_portfolio_holdings_v1') ?? '[]',
      );
      if (holdings is List) {
        for (final row in holdings) {
          if (row is Map) {
            final quantity = row['quantity'];
            if (quantity is num && quantity.isFinite && quantity > 0) {
              holdingCount++;
              shareCount += quantity.round();
            }
          }
        }
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _basketCount = basketCount;
      _holdingCount = holdingCount;
      _shareCount = shareCount;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 120),
          sliver: SliverList.list(children: [
            Row(children: [
              Container(
                width: 46, height: 46,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  gradient: const LinearGradient(colors: [_midnight, Color(0xFF167FA8)]),
                  boxShadow: [BoxShadow(color: _cyan.withValues(alpha: .22), blurRadius: 18, offset: const Offset(0, 7))],
                ),
                child: const Icon(Icons.stacked_line_chart_rounded, color: Colors.white, size: 25),
              ),
              const SizedBox(width: 12),
              const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('BasktIQ', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900, color: _midnight, letterSpacing: -.7)),
                Text('Build smarter stock baskets', style: TextStyle(color: Color(0xFF58738B), fontSize: 12, fontWeight: FontWeight.w600)),
              ]),
              const Spacer(),
              const Icon(Icons.blur_on_rounded, color: Color(0xFF69BFD8), size: 30),
            ]),
            const SizedBox(height: 28),
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF102A4A), Color(0xFF17658A), Color(0xFF4CB9D5)]),
                boxShadow: [BoxShadow(color: const Color(0xFF1D6B91).withValues(alpha: .22), blurRadius: 28, offset: const Offset(0, 12))],
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('YOUR NEXT BASKET', style: TextStyle(color: Color(0xFFBDEEFF), fontSize: 11, letterSpacing: 1.5, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                const Text('From a screenshot\nto an investment plan.', style: TextStyle(color: Colors.white, fontSize: 27, height: 1.12, fontWeight: FontWeight.w800, letterSpacing: -.5)),
                const SizedBox(height: 12),
                const Text('Import stock weights, identify NSE tickers and calculate whole-share quantities for your budget.', style: TextStyle(color: Color(0xFFE0F5FF), height: 1.45, fontSize: 13)),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: widget.onCreate,
                  style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: _midnight, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14)),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Create a basket', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ]),
            ),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(child: _OverviewMetric(
                icon: Icons.grid_view_rounded,
                label: 'Saved baskets',
                value: _loaded ? '$_basketCount' : '—',
              )),
              const SizedBox(width: 10),
              Expanded(child: _OverviewMetric(
                icon: Icons.pie_chart_outline_rounded,
                label: 'Open holdings',
                value: _loaded ? '$_holdingCount' : '—',
              )),
              const SizedBox(width: 10),
              Expanded(child: _OverviewMetric(
                icon: Icons.stacked_bar_chart_rounded,
                label: 'Shares held',
                value: _loaded ? '$_shareCount' : '—',
              )),
            ]),
            const SizedBox(height: 22),
            const Text('HOW IT WORKS', style: TextStyle(color: Color(0xFF58738B), fontSize: 11, letterSpacing: 1.4, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            const _StepCard(icon: Icons.document_scanner_rounded, number: '01', title: 'Import a basket', detail: 'Scan a constituent or rebalance screenshot, or add stocks manually.'),
            const SizedBox(height: 10),
            const _StepCard(icon: Icons.manage_search_rounded, number: '02', title: 'Review the stocks', detail: 'Match company names to NSE tickers and verify target weights.'),
            const SizedBox(height: 10),
            const _StepCard(icon: Icons.calculate_rounded, number: '03', title: 'Calculate quantities', detail: 'Enter your budget and get whole-share quantities with cash remaining.'),
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: .62), borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white)),
              child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline_rounded, color: Color(0xFF287D9C)),
                SizedBox(width: 10),
                Expanded(child: Text('BasktIQ creates an allocation plan. Review prices and quantities before placing orders. Indicative NSE quotes may be fetched from Yahoo Finance when available. This unofficial source can be delayed or rate-limited; verify prices before placing orders.', style: TextStyle(color: Color(0xFF49657B), height: 1.4, fontSize: 12))),
              ]),
            ),
          ]),
        ),
      ],
    );
  }
}

class _StepCard extends StatelessWidget {
  final IconData icon;
  final String number, title, detail;
  const _StepCard({required this.icon, required this.number, required this.title, required this.detail});

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(15),
      child: Row(children: [
        Container(width: 44, height: 44, decoration: BoxDecoration(color: const Color(0xFFDDF3FC), borderRadius: BorderRadius.circular(14)), child: Icon(icon, color: const Color(0xFF126A91))),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$number  ·  $title', style: const TextStyle(color: _midnight, fontWeight: FontWeight.w800, fontSize: 14)),
          const SizedBox(height: 3),
          Text(detail, style: const TextStyle(color: Color(0xFF58738B), height: 1.35, fontSize: 12)),
        ])),
        const Icon(Icons.chevron_right_rounded, color: Color(0xFF8AA8BA)),
      ]),
    ),
  );
}

class _OverviewMetric extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _OverviewMetric({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .76),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: const Color(0xFF287D9C), size: 19),
        const SizedBox(height: 8),
        Text(value, style: const TextStyle(
          color: _midnight, fontSize: 21, fontWeight: FontWeight.w900,
        )),
        const SizedBox(height: 2),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFF58738B), fontSize: 10, fontWeight: FontWeight.w600,
          )),
      ],
    ),
  );
}
