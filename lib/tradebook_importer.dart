import 'dart:convert';
import 'dart:typed_data';

import 'package:csv/csv.dart';

import 'package:excel/excel.dart';

class ImportedTrade {
  final String symbol;
  final String isin;
  final DateTime tradeDate;
  final String exchange;
  final String segment;
  final String series;
  final String side;
  final double quantity;
  final double price;
  final String tradeId;
  final String orderId;
  final DateTime? executionTime;

  const ImportedTrade({
    required this.symbol,
    required this.isin,
    required this.tradeDate,
    required this.exchange,
    required this.segment,
    required this.series,
    required this.side,
    required this.quantity,
    required this.price,
    required this.tradeId,
    required this.orderId,
    required this.executionTime,
  });

  double get grossValue => quantity * price;
}

class ImportedPosition {
  final String symbol;
  final String isin;
  final double netQuantity;
  final double averageCost;
  final double costValue;
  final double realisedPnl;
  final double boughtQuantity;
  final double soldQuantity;
  final int tradeCount;

  const ImportedPosition({
    required this.symbol,
    required this.isin,
    required this.netQuantity,
    required this.averageCost,
    required this.costValue,
    required this.realisedPnl,
    required this.boughtQuantity,
    required this.soldQuantity,
    required this.tradeCount,
  });
}

class TradebookImport {
  final List<ImportedTrade> trades;
  final List<ImportedPosition> positions;
  final DateTime? fromDate;
  final DateTime? toDate;

  const TradebookImport({
    required this.trades,
    required this.positions,
    required this.fromDate,
    required this.toDate,
  });

  static TradebookImport parseXlsx(Uint8List bytes) {
    final workbook = Excel.decodeBytes(bytes);
    final rows = <List<Data?>>[];
    for (final sheet in workbook.tables.values) {
      rows.addAll(sheet.rows);
      if (rows.isNotEmpty) break;
    }
    if (rows.isEmpty) throw const FormatException('The workbook contains no readable rows.');

    int? headerIndex;
    final headers = <String, int>{};
    for (var i = 0; i < rows.length; i++) {
      final candidate = <String, int>{};
      for (var j = 0; j < rows[i].length; j++) {
        final value = _cell(rows[i][j]).toLowerCase().trim();
        if (value.isNotEmpty) candidate[value] = j;
      }
      if (candidate.containsKey('symbol') &&
          candidate.containsKey('trade date') &&
          candidate.containsKey('trade type') &&
          candidate.containsKey('quantity') &&
          candidate.containsKey('price')) {
        headerIndex = i;
        headers.addAll(candidate);
        break;
      }
    }
    if (headerIndex == null) {
      throw const FormatException('Could not find the tradebook columns: Symbol, Trade Date, Trade Type, Quantity and Price.');
    }

    String value(List<Data?> row, String key) {
      final index = headers[key];
      return index == null || index >= row.length ? '' : _cell(row[index]).trim();
    }

    final trades = <ImportedTrade>[];
    for (final row in rows.skip(headerIndex + 1)) {
      final symbol = value(row, 'symbol').toUpperCase();
      final side = value(row, 'trade type').toLowerCase();
      if (symbol.isEmpty || (side != 'buy' && side != 'sell')) continue;
      final date = DateTime.tryParse(value(row, 'trade date'));
      final quantity = _number(value(row, 'quantity'));
      final price = _number(value(row, 'price'));
      if (date == null || quantity <= 0 || price <= 0) continue;
      trades.add(ImportedTrade(
        symbol: symbol,
        isin: value(row, 'isin'),
        tradeDate: date,
        exchange: value(row, 'exchange'),
        segment: value(row, 'segment'),
        series: value(row, 'series'),
        side: side,
        quantity: quantity,
        price: price,
        tradeId: value(row, 'trade id'),
        orderId: value(row, 'order id'),
        executionTime: DateTime.tryParse(value(row, 'order execution time')),
      ));
    }
    if (trades.isEmpty) throw const FormatException('No valid buy/sell trade rows were found.');

    trades.sort((a, b) {
      final byDate = a.tradeDate.compareTo(b.tradeDate);
      if (byDate != 0) return byDate;
      return (a.executionTime ?? a.tradeDate).compareTo(b.executionTime ?? b.tradeDate);
    });

    final positions = _buildPositions(trades);
    final dates = trades.map((trade) => trade.tradeDate).toList()..sort();
    return TradebookImport(
      trades: trades,
      positions: positions,
      fromDate: dates.first,
      toDate: dates.last,
    );
  }


  /// Parses the standard Zerodha Console tradebook CSV export.
  /// Re-importing a complete export replaces the snapshot at the UI layer;
  /// this parser itself never merges rows or silently deduplicates executions.
  static TradebookImport parseCsv(Uint8List bytes) {
    var source = utf8.decode(bytes, allowMalformed: true);
    if (source.startsWith('\uFEFF')) source = source.substring(1);
    final rows = const CsvToListConverter(shouldParseNumbers: false).convert(source);
    if (rows.isEmpty) {
      throw const FormatException('The CSV file contains no readable rows.');
    }

    String normalize(Object? value) => (value ?? '')
        .toString()
        .replaceAll(RegExp(r'[_-]+'), ' ')
        .replaceAll(RegExp(r'\\s+'), ' ')
        .trim()
        .toLowerCase();

    int? headerIndex;
    Map<String, int> headers = {};
    for (var i = 0; i < rows.length; i++) {
      final candidate = <String, int>{};
      for (var j = 0; j < rows[i].length; j++) {
        final key = normalize(rows[i][j]);
        if (key.isNotEmpty) candidate[key] = j;
      }
      bool hasAny(List<String> names) => names.any(candidate.containsKey);
      if (hasAny(['symbol', 'tradingsymbol', 'trading symbol']) &&
          hasAny(['trade date', 'date']) &&
          hasAny(['trade type', 'transaction type', 'type']) &&
          candidate.containsKey('quantity') &&
          candidate.containsKey('price')) {
        headerIndex = i;
        headers = candidate;
        break;
      }
    }
    if (headerIndex == null) {
      throw const FormatException(
        'Could not find the Zerodha tradebook columns: Symbol, Trade Date, Trade Type, Quantity and Price.',
      );
    }

    int? column(List<String> names) {
      for (final name in names) {
        final index = headers[normalize(name)];
        if (index != null) return index;
      }
      return null;
    }

    final symbolColumn = column(['symbol', 'tradingsymbol', 'trading symbol'])!;
    final dateColumn = column(['trade date', 'date'])!;
    final sideColumn = column(['trade type', 'transaction type', 'type'])!;
    final quantityColumn = column(['quantity'])!;
    final priceColumn = column(['price'])!;
    String cell(List<dynamic> row, int? index) =>
        index == null || index >= row.length ? '' : row[index].toString().trim();

    DateTime? parseDate(String raw) {
      final direct = DateTime.tryParse(raw);
      if (direct != null) return direct;
      final match = RegExp(r'^(\\d{1,2})[-/]([A-Za-z0-9]{1,3})[-/](\\d{2,4})
    final grouped = <String, List<ImportedTrade>>{};
    for (final trade in trades) {
      grouped.putIfAbsent(trade.symbol, () => []).add(trade);
    }
    final result = <ImportedPosition>[];
    for (final entry in grouped.entries) {
      final ordered = entry.value;
      final lots = <_Lot>[];
      var realised = 0.0;
      var bought = 0.0;
      var sold = 0.0;
      var shortQuantity = 0.0;
      var shortValue = 0.0;
      var matchedShortPnl = 0.0;
      for (final trade in ordered) {
        if (trade.side == 'buy') {
          bought += trade.quantity;
          var remaining = trade.quantity;
          while (remaining > 0 && shortQuantity > 0) {
            final matched = remaining < shortQuantity ? remaining : shortQuantity;
            final shortAverage = shortValue / shortQuantity;
            matchedShortPnl += (shortAverage - trade.price) * matched;
            shortValue -= shortAverage * matched;
            shortQuantity -= matched;
            remaining -= matched;
          }
          if (remaining > 0) lots.add(_Lot(remaining, trade.price));
        } else {
          sold += trade.quantity;
          var remaining = trade.quantity;
          while (remaining > 0 && lots.isNotEmpty) {
            final lot = lots.first;
            final matched = remaining < lot.quantity ? remaining : lot.quantity;
            realised += (trade.price - lot.price) * matched;
            lot.quantity -= matched;
            remaining -= matched;
            if (lot.quantity <= 0) lots.removeAt(0);
          }
          if (remaining > 0) {
            shortValue += remaining * trade.price;
            shortQuantity += remaining;
          }
        }
      }
      final openQuantity = lots.fold<double>(0, (sum, lot) => sum + lot.quantity);
      final cost = lots.fold<double>(0, (sum, lot) => sum + lot.quantity * lot.price);
      final netQuantity = openQuantity - shortQuantity;
      final averageCost = openQuantity > 0 ? cost / openQuantity : (shortQuantity > 0 ? shortValue / shortQuantity : 0.0);
      result.add(ImportedPosition(
        symbol: entry.key,
        isin: ordered.first.isin,
        netQuantity: netQuantity,
        averageCost: averageCost,
        costValue: netQuantity >= 0 ? cost : shortValue,
        realisedPnl: realised + matchedShortPnl,
        boughtQuantity: bought,
        soldQuantity: sold,
        tradeCount: ordered.length,
      ));
    }
    result.sort((a, b) => a.symbol.compareTo(b.symbol));
    return result;
  }

  static String _cell(Data? data) {
    final value = data?.value;
    if (value == null) return '';
    return value.toString();
  }

  static double _number(String value) =>
      double.tryParse(value.replaceAll(',', '').trim()) ?? 0;
}

class _Lot {
  double quantity;
  final double price;
  _Lot(this.quantity, this.price);
}
).firstMatch(raw.trim());
      if (match == null) return null;
      final first = int.tryParse(match.group(1)!);
      final middle = match.group(2)!;
      var year = int.tryParse(match.group(3)!);
      if (first == null || year == null) return null;
      if (year < 100) year += year < 70 ? 2000 : 1900;
      const months = {
        'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
        'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
      };
      final month = int.tryParse(middle) ?? months[middle.toLowerCase().substring(0, 3)];
      if (month == null || month < 1 || month > 12) return null;
      try {
        return DateTime(year, month, first);
      } catch (_) {
        return null;
      }
    }

    double number(String raw) =>
        double.tryParse(raw.replaceAll(',', '').replaceAll('₹', '').trim()) ?? 0;

    final trades = <ImportedTrade>[];
    for (final row in rows.skip(headerIndex + 1)) {
      final symbol = cell(row, symbolColumn).toUpperCase();
      final side = cell(row, sideColumn).toLowerCase();
      if (symbol.isEmpty || (side != 'buy' && side != 'sell')) continue;
      final date = parseDate(cell(row, dateColumn));
      final quantity = number(cell(row, quantityColumn));
      final price = number(cell(row, priceColumn));
      if (date == null || !quantity.isFinite || quantity <= 0 ||
          !price.isFinite || price <= 0) {
        continue;
      }
      trades.add(ImportedTrade(
        symbol: symbol,
        isin: cell(row, column(['isin'])),
        tradeDate: date,
        exchange: cell(row, column(['exchange'])),
        segment: cell(row, column(['segment'])),
        series: cell(row, column(['series'])),
        side: side,
        quantity: quantity,
        price: price,
        tradeId: cell(row, column(['trade id', 'tradeid'])),
        orderId: cell(row, column(['order id', 'orderid'])),
        executionTime: DateTime.tryParse(cell(row, column(['order execution time', 'execution time']))),
      ));
    }
    if (trades.isEmpty) {
      throw const FormatException('No valid buy/sell trade rows were found in the CSV.');
    }

    trades.sort((a, b) {
      final byDate = a.tradeDate.compareTo(b.tradeDate);
      if (byDate != 0) return byDate;
      return (a.executionTime ?? a.tradeDate)
          .compareTo(b.executionTime ?? b.tradeDate);
    });
    final positions = _buildPositions(trades);
    final dates = trades.map((trade) => trade.tradeDate).toList()..sort();
    return TradebookImport(
      trades: trades,
      positions: positions,
      fromDate: dates.first,
      toDate: dates.last,
    );
  }

  static List<ImportedPosition> _buildPositions(List<ImportedTrade> trades) {
    final grouped = <String, List<ImportedTrade>>{};
    for (final trade in trades) {
      grouped.putIfAbsent(trade.symbol, () => []).add(trade);
    }
    final result = <ImportedPosition>[];
    for (final entry in grouped.entries) {
      final ordered = entry.value;
      final lots = <_Lot>[];
      var realised = 0.0;
      var bought = 0.0;
      var sold = 0.0;
      var shortQuantity = 0.0;
      var shortValue = 0.0;
      var matchedShortPnl = 0.0;
      for (final trade in ordered) {
        if (trade.side == 'buy') {
          bought += trade.quantity;
          var remaining = trade.quantity;
          while (remaining > 0 && shortQuantity > 0) {
            final matched = remaining < shortQuantity ? remaining : shortQuantity;
            final shortAverage = shortValue / shortQuantity;
            matchedShortPnl += (shortAverage - trade.price) * matched;
            shortValue -= shortAverage * matched;
            shortQuantity -= matched;
            remaining -= matched;
          }
          if (remaining > 0) lots.add(_Lot(remaining, trade.price));
        } else {
          sold += trade.quantity;
          var remaining = trade.quantity;
          while (remaining > 0 && lots.isNotEmpty) {
            final lot = lots.first;
            final matched = remaining < lot.quantity ? remaining : lot.quantity;
            realised += (trade.price - lot.price) * matched;
            lot.quantity -= matched;
            remaining -= matched;
            if (lot.quantity <= 0) lots.removeAt(0);
          }
          if (remaining > 0) {
            shortValue += remaining * trade.price;
            shortQuantity += remaining;
          }
        }
      }
      final openQuantity = lots.fold<double>(0, (sum, lot) => sum + lot.quantity);
      final cost = lots.fold<double>(0, (sum, lot) => sum + lot.quantity * lot.price);
      final netQuantity = openQuantity - shortQuantity;
      final averageCost = openQuantity > 0 ? cost / openQuantity : (shortQuantity > 0 ? shortValue / shortQuantity : 0.0);
      result.add(ImportedPosition(
        symbol: entry.key,
        isin: ordered.first.isin,
        netQuantity: netQuantity,
        averageCost: averageCost,
        costValue: netQuantity >= 0 ? cost : shortValue,
        realisedPnl: realised + matchedShortPnl,
        boughtQuantity: bought,
        soldQuantity: sold,
        tradeCount: ordered.length,
      ));
    }
    result.sort((a, b) => a.symbol.compareTo(b.symbol));
    return result;
  }

  static String _cell(Data? data) {
    final value = data?.value;
    if (value == null) return '';
    return value.toString();
  }

  static double _number(String value) =>
      double.tryParse(value.replaceAll(',', '').trim()) ?? 0;
}

class _Lot {
  double quantity;
  final double price;
  _Lot(this.quantity, this.price);
}
