import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class NseStockSuggestion {
  final String name;
  final String symbol;
  const NseStockSuggestion(this.name, this.symbol);
}

/// Resolves company names to NSE trading symbols using NSE's published
/// equity-segment security master. The user must review ambiguous/unmatched
/// results; this is symbol lookup, not a price feed.
class NseSymbolLookup {
  static const _url = 'https://nsearchives.nseindia.com/content/equities/EQUITY_L.csv';
  static const _cacheKey = 'basktiq_nse_symbol_master_csv';
  static const _cacheTimeKey = 'basktiq_nse_symbol_master_time';

  static const Map<String, String> _knownAliases = {
    'cyient dlm ltd': 'CYIENTDLM',
    'cyient dlm': 'CYIENTDLM',
    'inox india ltd': 'INOXINDIA',
    'inox india': 'INOXINDIA',
    'gland pharma ltd': 'GLAND',
    'gland pharma': 'GLAND',
    'rbl bank ltd': 'RBLBANK',
    'rbl bank': 'RBLBANK',
    'fujiyama power systems ltd': 'UTLSOLAR',
    'fujiyama power systems': 'UTLSOLAR',
    'atlanta electricals ltd': 'ATLANTAELE',
    'atlanta electricals limited': 'ATLANTAELE',
    'state bank of india': 'SBIN',
    'sbi': 'SBIN',
    'billionbrains garage ventures ltd': 'GROWW',
    'billionbrains garage ventures': 'GROWW',
    'biocon limited': 'BIOCON',
    'biocon': 'BIOCON',
    'ashok leyland limited': 'ASHOKLEY',
    'ashok leyland': 'ASHOKLEY',
    'lenskart solutions ltd': 'LENSKART',
    'lenskart solutions': 'LENSKART',
    'samvardhana motherson international limited': 'MOTHERSON',
    'samvardhana motherson international': 'MOTHERSON',
    'fsn e-commerce ventures limited': 'NYKAA',
    'fsn e-commerce ventures': 'NYKAA',
    'bharat heavy electricals ltd': 'BHEL',
    'bharat heavy electricals': 'BHEL',
    'bharti airtel ltd': 'BHARTIARTL',
    'bharti airtel': 'BHARTIARTL',
    'arvind ltd': 'ARVIND',
    'arvind': 'ARVIND',
    'bharat electronics ltd': 'BEL',
    'bharat electronics': 'BEL',
    'adani ports and special economic zone ltd': 'ADANIPORTS',
    'adani ports and special economic zone': 'ADANIPORTS',
    'marico limited': 'MARICO',
    'marico': 'MARICO',
    'global health ltd': 'MEDANTA',
    'global health': 'MEDANTA',
  };

  /// Local type-ahead suggestions available immediately, even when NSE blocks
  /// a fresh security-master download on mobile data.
  static List<String> suggestLocal(String query) {
    final q = _normalise(query);
    if (q.length < 2) return const [];
    final matches = _knownAliases.keys
        .where((name) => _normalise(name).contains(q))
        .toSet()
        .toList()
      ..sort((a, b) {
        final aa = _normalise(a).startsWith(q) ? 0 : 1;
        final bb = _normalise(b).startsWith(q) ? 0 : 1;
        return aa.compareTo(bb);
      });
    return matches.take(8).map((name) =>
        name.split(' ').map((part) => part.isEmpty ? part :
          part[0].toUpperCase() + part.substring(1)).join(' ')).toList();
  }

  static Future<List<NseStockSuggestion>> suggest(String query) async {
    final q = _normalise(query);
    if (q.length < 2) return const [];
    final found = <String, NseStockSuggestion>{};
    final rows = await _loadRows();
    if (rows != null) {
      for (final row in rows.skip(1)) {
        if (row.length < 2) continue;
        final symbol = row[0].toString().trim().toUpperCase();
        final company = row[1].toString().trim();
        final normalized = _normalise(company);
        if (symbol.isEmpty || company.isEmpty) continue;
        if (normalized.startsWith(q) || (q.length >= 3 && normalized.contains(q)) || symbol.toLowerCase().startsWith(query.trim().toLowerCase())) {
          found['$symbol|$company'] = NseStockSuggestion(company, symbol);
        }
      }
    }
    for (final entry in _knownAliases.entries) {
      if (_normalise(entry.key).startsWith(q) || (q.length >= 3 && _normalise(entry.key).contains(q))) {
        found['${entry.value}|${entry.key}'] ??= NseStockSuggestion(entry.key, entry.value);
      }
    }
    final list = found.values.toList()
      ..sort((a, b) {
        final aa = _normalise(a.name).startsWith(q) ? 0 : 1;
        final bb = _normalise(b.name).startsWith(q) ? 0 : 1;
        return aa.compareTo(bb);
      });
    return list.take(10).toList();
  }

  static Future<String?> nameForSymbol(String symbol) async {
    final target = symbol.trim().toUpperCase();
    if (target.isEmpty) return null;
    final rows = await _loadRows();
    if (rows == null) return null;
    for (final row in rows.skip(1)) {
      if (row.length >= 2 && row[0].toString().trim().toUpperCase() == target) {
        final name = row[1].toString().trim();
        if (name.isNotEmpty) return name;
      }
    }
    return null;
  }

  static String? knownSymbol(String companyName) {
    final key = _normalise(companyName);
    for (final entry in _knownAliases.entries) {
      if (_normalise(entry.key) == key) return entry.value;
    }
    return null;
  }

  static String _normalise(String value) => value
      .toLowerCase()
      .replaceAll('&', ' and ')
      .replaceAll(RegExp(r'\b(limited|ltd|private|pvt)\b'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  static Future<String?> resolve(String companyName) async {
    final name = companyName.trim();
    if (name.isEmpty) return null;
    final key = _normalise(name);
    for (final entry in _knownAliases.entries) {
      if (_normalise(entry.key) == key) return entry.value;
    }

    final rows = await _loadRows();
    if (rows == null) return null;
    final target = _normalise(name);
    if (target.isEmpty) return null;

    final matches = <String>{};
    for (final row in rows) {
      if (row.length < 2) continue;
      final symbol = row[0].toString().trim().toUpperCase();
      final company = _normalise(row[1].toString());
      if (symbol.isEmpty || company.isEmpty) continue;
      if (company == target) matches.add(symbol);
    }
    if (matches.length == 1) return matches.first;

    // Conservative fallback for common OCR omissions such as a missing
    // "Limited". Only accept a unique close prefix/containment match.
    final candidates = <String>{};
    for (final row in rows) {
      if (row.length < 2) continue;
      final symbol = row[0].toString().trim().toUpperCase();
      final company = _normalise(row[1].toString());
      if (symbol.isEmpty || company.isEmpty) continue;
      if (company.startsWith(target) || target.startsWith(company)) {
        if ((company.length - target.length).abs() <= 5) candidates.add(symbol);
      }
    }
    return candidates.length == 1 ? candidates.first : null;
  }

  static Future<List<List<dynamic>>?>? _rowsFuture;

  static Future<List<List<dynamic>>?> _loadRows() =>
      _rowsFuture ??= _loadRowsOnce();

  static Future<List<List<dynamic>>?> _loadRowsOnce() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(_cacheKey);
    final cachedAt = prefs.getInt(_cacheTimeKey) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (cached != null && now - cachedAt < const Duration(days: 7).inMilliseconds) {
      try {
        return const CsvToListConverter(eol: '\n').convert(cached);
      } catch (_) {}
    }

    try {
      final response = await http.get(
        Uri.parse(_url),
        headers: const {
          'User-Agent': 'Mozilla/5.0 (Android) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
          'Accept': 'text/csv,*/*',
          'Referer': 'https://www.nseindia.com/',
        },
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode == 200 && response.body.length > 1000) {
        // Validate that the downloaded file is a CSV with a symbol column.
        final rows = const CsvToListConverter(eol: '\n').convert(utf8.decode(response.bodyBytes));
        if (rows.isNotEmpty && rows.first.any((cell) => cell.toString().toUpperCase().contains('SYMBOL'))) {
          await prefs.setString(_cacheKey, utf8.decode(response.bodyBytes));
          await prefs.setInt(_cacheTimeKey, now);
          return rows;
        }
      }
    } catch (_) {
      // NSE may block direct mobile requests. Retain the last known-good cache.
    }

    if (cached != null) {
      try {
        return const CsvToListConverter(eol: '\n').convert(cached);
      } catch (_) {}
    }
    return null;
  }
}
