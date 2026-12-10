import 'package:flutter/material.dart';
import 'basket_builder_page.dart';
import 'portfolio_page.dart';
import 'rebalance_page.dart';
import 'settings_page.dart';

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
          child: switch (_tab) {
            0 => const PortfolioPage(),
            1 => const BasketBuilderPage(),
            2 => const RebalancePage(),
          _ => const SettingsPage(),
          },
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (value) => setState(() => _tab = value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_rounded), label: 'Dashboard'),
          NavigationDestination(icon: Icon(Icons.add_chart_rounded), label: 'Build basket'),
          NavigationDestination(icon: Icon(Icons.sync_alt_rounded), label: 'Rebalance'),
          NavigationDestination(icon: Icon(Icons.settings_rounded), label: 'Settings'),
        ],
      ),
    );
  }
}

