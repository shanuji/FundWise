import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

/// Versioned, offline backup for all user-created basket and portfolio data.
class PortfolioBackup {
  static const schemaVersion = 2;
  static const legacySchemaVersion = 1;
  static const manualPricesKey = 'basktiq_manual_market_prices_v1';
  static const basketKey = 'basktiq_saved_target_baskets';
  static const holdingsKey = 'basktiq_portfolio_holdings_v1';
  static const allocationKey = 'basktiq_portfolio_allocations_v1';

  static Future<Uint8List> create() async {
    final prefs = await SharedPreferences.getInstance();
    final payload = <String, Object?>{
      'format': 'basktiq-backup',
      'schemaVersion': schemaVersion,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'data': {
        basketKey: prefs.getString(basketKey) ?? '[]',
        holdingsKey: prefs.getString(holdingsKey) ?? '[]',
        allocationKey: prefs.getString(allocationKey) ?? '{}',
        manualPricesKey: prefs.getString(manualPricesKey) ?? '{}',
      },
    };
    return Uint8List.fromList(
      utf8.encode(const JsonEncoder.withIndent('  ').convert(payload)),
    );
  }

  /// Validates the complete backup before writing any preference.
  /// Version 1 backups remain restorable; they simply contain no price overrides.
  static Future<void> restore(Uint8List bytes) async {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map) {
      throw const FormatException('Backup must be a JSON object.');
    }
    if (decoded['format'] != 'basktiq-backup') {
      throw const FormatException('This file is not a BasktIQ backup.');
    }
    final version = decoded['schemaVersion'];
    if (version != schemaVersion && version != legacySchemaVersion) {
      throw FormatException('Unsupported backup version: $version.');
    }
    final data = decoded['data'];
    if (data is! Map) {
      throw const FormatException('Backup data section is missing.');
    }

    final baskets = _decodeList(data[basketKey], 'saved baskets');
    final holdings = _decodeList(data[holdingsKey], 'portfolio holdings');
    final allocations = _decodeMap(data[allocationKey], 'basket allocations');
    final manualPrices =
        version == legacySchemaVersion && data[manualPricesKey] == null
            ? <String, dynamic>{}
            : _decodeMap(data[manualPricesKey], 'manual market prices');

    final basketIds = <String>{};
    for (final basket in baskets) {
      if (basket is! Map ||
          basket['id'] is! String ||
          (basket['id'] as String).trim().isEmpty ||
          basket['name'] is! String ||
          (basket['name'] as String).trim().isEmpty ||
          !basketIds.add((basket['id'] as String).trim())) {
        throw const FormatException('Backup contains an invalid or duplicate saved basket.');
      }
      final lines = basket['lines'];
      if (lines is! List || lines.isEmpty) {
        throw const FormatException('Backup contains invalid saved basket lines.');
      }
      final symbols = <String>{};
      for (final line in lines) {
        if (line is! Map ||
            line['symbol'] is! String ||
            (line['symbol'] as String).trim().isEmpty ||
            line['name'] is! String ||
            (line['name'] as String).trim().isEmpty ||
            line['weight'] is! num ||
            line['price'] is! num) {
          throw const FormatException('Backup contains an invalid saved basket line.');
        }
        final symbol = (line['symbol'] as String).trim().toUpperCase();
        final weight = (line['weight'] as num).toDouble();
        final price = (line['price'] as num).toDouble();
        if (!symbols.add(symbol) ||
            !weight.isFinite ||
            weight <= 0 ||
            weight > 100 ||
            !price.isFinite ||
            price < 0) {
          throw const FormatException('Backup contains invalid saved basket values.');
        }
      }
    }
    final holdingSymbols = <String>{};
    for (final holding in holdings) {
      if (holding is! Map ||
          holding['symbol'] is! String ||
          holding['quantity'] is! num ||
          holding['averageCost'] is! num ||
          holding['costValue'] is! num ||
          holding['realisedPnl'] is! num) {
        throw const FormatException('Backup contains an invalid portfolio holding.');
      }
      final holdingSymbol = (holding['symbol'] as String).trim().toUpperCase();
      if (holdingSymbol.isEmpty || !holdingSymbols.add(holdingSymbol)) {
        throw const FormatException('Backup contains a missing or duplicate holding symbol.');
      }
      final quantity = (holding['quantity'] as num).toDouble();
      final averageCost = (holding['averageCost'] as num).toDouble();
      final costValue = (holding['costValue'] as num).toDouble();
      final realisedPnl = (holding['realisedPnl'] as num).toDouble();
      if (!quantity.isFinite ||
          quantity < 0 ||
          !averageCost.isFinite ||
          averageCost < 0 ||
          !costValue.isFinite ||
          costValue < 0 ||
          !realisedPnl.isFinite) {
        throw const FormatException('Backup contains invalid portfolio values.');
      }
    }
    for (final entry in allocations.entries) {
      if (entry.key.trim().isEmpty || entry.value is! Map) {
        throw const FormatException('Backup contains invalid basket allocations.');
      }
      for (final allocation in (entry.value as Map).entries) {
        if (allocation.key is! String || (allocation.key as String).trim().isEmpty) {
          throw const FormatException('Backup contains an allocation with no basket ID.');
        }
        final value = allocation.value;
        if (value is! num ||
            !value.toDouble().isFinite ||
            value < 0 ||
            value % 1 != 0) {
          throw const FormatException(
            'Backup contains a non-whole or negative allocation.',
          );
        }
      }
    }
    final manualPriceSymbols = <String>{};
    for (final entry in manualPrices.entries) {
      final symbol = entry.key.trim().toUpperCase();
      final value = entry.value;
      if (!RegExp(r'^[A-Z0-9&_-]+$').hasMatch(symbol) ||
          !manualPriceSymbols.add(symbol) ||
          value is! num ||
          !value.toDouble().isFinite ||
          value <= 0) {
        throw const FormatException(
          'Backup contains an invalid manual market price.',
        );
      }
    }

    // No preference is touched until every section has passed validation.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(basketKey, jsonEncode(baskets));
    await prefs.setString(holdingsKey, jsonEncode(holdings));
    await prefs.setString(allocationKey, jsonEncode(allocations));
    await prefs.setString(manualPricesKey, jsonEncode(manualPrices));
  }

  static List<dynamic> _decodeList(Object? raw, String label) {
    if (raw is! String) {
      throw FormatException('Backup is missing $label.');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw FormatException('Backup $label must be a list.');
    }
    return decoded;
  }

  static Map<String, dynamic> _decodeMap(Object? raw, String label) {
    if (raw is! String) {
      throw FormatException('Backup is missing $label.');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw FormatException('Backup $label must be an object.');
    }
    return Map<String, dynamic>.from(decoded);
  }
}
).hasMatch(symbol) ||
          !manualPriceSymbols.add(symbol) ||
          value is! num ||
          !value.toDouble().isFinite ||
          value <= 0) {
        throw const FormatException(
          'Backup contains an invalid manual market price.',
        );
      }
    }

    // No preference is touched until every section has passed validation.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(basketKey, jsonEncode(baskets));
    await prefs.setString(holdingsKey, jsonEncode(holdings));
    await prefs.setString(allocationKey, jsonEncode(allocations));
    await prefs.setString(manualPricesKey, jsonEncode(manualPrices));
  }

  static List<dynamic> _decodeList(Object? raw, String label) {
    if (raw is! String) {
      throw FormatException('Backup is missing $label.');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw FormatException('Backup $label must be a list.');
    }
    return decoded;
  }

  static Map<String, dynamic> _decodeMap(Object? raw, String label) {
    if (raw is! String) {
      throw FormatException('Backup is missing $label.');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw FormatException('Backup $label must be an object.');
    }
    return Map<String, dynamic>.from(decoded);
  }
}
