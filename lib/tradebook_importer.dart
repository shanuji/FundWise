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
  /// Rows that looked like executed buy/sell trades but had invalid core data.
  final int skippedRowCount;

  const TradebookImport({
    required this.trades,
    required this.positions,
    required this.fromDate,
    required this.toDate,
    this.skippedRowCount = 0,
  });

  static TradebookImport parseXlsx(Uint8List bytes) {
    final workbook = Excel.decodeBytes(bytes);

    String normalize(Object? value) => (value ?? '')
        .toString()
        .replaceAll(RegExp(r'[_-]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .toLowerCase();

    late final List<List<Data?>> rows;
    late final int headerIndex;
    late final Map<String, int> headers;
    var foundHeader = false;
    for (final sheet in workbook.tables.values) {
      final candidateRows = sheet.rows;
      for (var i = 0; i < candidateRows.length; i++) {
        final candidate = <String, int>{};
        for (var j = 0; j < candidateRows[i].length; j++) {
          final key = normalize(_cell(candidateRows[i][j]));
          if (key.isNotEmpty) candidate[key] = j;
        }
        final hasSymbol = candidate.containsKey('symbol') ||
            candidate.containsKey('tradingsymbol') ||
            candidate.containsKey('trading symbol');
        final hasDate = candidate.containsKey('trade date') ||
            candidate.containsKey('date');
        final hasSide = candidate.containsKey('trade type') ||
            candidate.containsKey('transaction type') ||
            candidate.containsKey('type');
        if (hasSymbol && hasDate && hasSide &&
            candidate.containsKey('quantity') && candidate.containsKey('price')) {
          rows = candidateRows;
          headerIndex = i;
          headers = candidate;
          foundHeader = true;
          break;
        }
      }
      if (foundHeader) break;
    }
    if (!foundHeader) {
      throw const FormatException(
        'Could not find the tradebook columns: Symbol, Trade Date, Trade Type, Quantity and Price.',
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

    String cell(List<Data?> row, int? index) =>
        index == null || index >= row.length ? '' : _cell(row[index]).trim();

    final trades = <ImportedTrade>[];
    var skippedRowCount = 0;
    for (final row in rows.skip(headerIndex + 1)) {
      final symbol = cell(row, symbolColumn).toUpperCase();
      final side = cell(row, sideColumn).toLowerCase();
      if (side != 'buy' && side != 'sell') continue;
      if (symbol.isEmpty) {
        skippedRowCount++;
        continue;
      }
      final date = _parseDate(cell(row, dateColumn));
      final quantity = _number(cell(row, quantityColumn));
      final price = _number(cell(row, priceColumn));
      if (date == null || !quantity.isFinite || quantity <= 0 ||
          !price.isFinite || price <= 0) {
        skippedRowCount++;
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
        executionTime: DateTime.tryParse(
          cell(row, column(['order execution time', 'execution time'])),
        ),
      ));
    }
    return _fromTrades(trades, skippedRowCount: skippedRowCount);
  }

  /// Parses a Zerodha Console tradebook CSV export.
  static TradebookImport parseCsv(Uint8List bytes) {
    var source = utf8.decode(bytes, allowMalformed: true);
    if (source.startsWith('\uFEFF')) source = source.substring(1);
    final rows = const CsvToListConverter(eol: '\n', shouldParseNumbers: false).convert(source);
    if (rows.isEmpty) throw const FormatException('The CSV file contains no readable rows.');

    String normalize(Object? value) => (value ?? '')
        .toString()
        .replaceAll(RegExp(r'[_-]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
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
      final hasSymbol = candidate.containsKey('symbol') ||
          candidate.containsKey('tradingsymbol') ||
          candidate.containsKey('trading symbol');
      final hasDate = candidate.containsKey('trade date') || candidate.containsKey('date');
      final hasSide = candidate.containsKey('trade type') ||
          candidate.containsKey('transaction type') || candidate.containsKey('type');
      if (hasSymbol && hasDate && hasSide &&
          candidate.containsKey('quantity') && candidate.containsKey('price')) {
        headerIndex = i;
        headers = candidate;
        break;
      }
    }
    if (headerIndex == null) {
      throw const FormatException('Could not find the Zerodha tradebook columns: Symbol, Trade Date, Trade Type, Quantity and Price.');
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

    final trades = <ImportedTrade>[];
    var skippedRowCount = 0;
    for (final row in rows.skip(headerIndex + 1)) {
      final symbol = cell(row, symbolColumn).toUpperCase();
      final side = cell(row, sideColumn).toLowerCase();
      if (side != 'buy' && side != 'sell') continue;
      if (symbol.isEmpty) {
        skippedRowCount++;
        continue;
      }
      final date = _parseDate(cell(row, dateColumn));
      final quantity = _number(cell(row, quantityColumn));
      final price = _number(cell(row, priceColumn));
      if (date == null || !quantity.isFinite || quantity <= 0 ||
          !price.isFinite || price <= 0) {
        skippedRowCount++;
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
    return _fromTrades(trades, skippedRowCount: skippedRowCount);
  }

  static TradebookImport _fromTrades(
    List<ImportedTrade> trades, {
    int skippedRowCount = 0,
  }) {
    if (trades.isEmpty) throw const FormatException('No valid buy/sell trade rows were found.');
    // Sort by execution time only when every trade on that calendar day
    // has one. If even a single row is missing its timestamp, preserve source
    // order for the whole day: comparing timed pairs but source-ordering
    // untimed pairs can create a non-transitive comparator and scramble FIFO.
    String dayKey(DateTime date) =>
        '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
    final hasCompleteTimes = <String, bool>{};
    for (final trade in trades) {
      final key = dayKey(trade.tradeDate);
      hasCompleteTimes.update(
        key,
        (complete) => complete && trade.executionTime != null,
        ifAbsent: () => trade.executionTime != null,
      );
    }
    final ordered = trades.asMap().entries.toList()
      ..sort((a, b) {
        final byDate = a.value.tradeDate.compareTo(b.value.tradeDate);
        if (byDate != 0) return byDate;
        if (hasCompleteTimes[dayKey(a.value.tradeDate)] == true) {
          final byTime = a.value.executionTime!.compareTo(b.value.executionTime!);
          if (byTime != 0) return byTime;
        }
        return a.key.compareTo(b.key);
      });
    final sortedTrades = ordered.map((entry) => entry.value).toList();
    final positions = _buildPositions(sortedTrades);
    final dates = sortedTrades.map((trade) => trade.tradeDate).toList()..sort();
    return TradebookImport(
      trades: sortedTrades,
      positions: positions,
      fromDate: dates.first,
      toDate: dates.last,
      skippedRowCount: skippedRowCount,
    );
  }

  static DateTime? _parseDate(String raw) {
    final value = raw.trim();
    final direct = DateTime.tryParse(value);
    if (direct != null) return direct;
    final parts = value.split(RegExp(r'[-/]'));
    if (parts.length != 3) return null;
    final day = int.tryParse(parts[0]);
    var month = int.tryParse(parts[1]);
    var year = int.tryParse(parts[2]);
    if (day == null || year == null) return null;
    if (month == null) {
      const months = {
        'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
        'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
      };
      final token = parts[1].toLowerCase();
      month = months[token.length >= 3 ? token.substring(0, 3) : token];
    }
    if (month == null || month < 1 || month > 12) return null;
    if (year < 100) year += year < 70 ? 2000 : 1900;
    try {
      final date = DateTime(year, month, day);
      if (date.year != year || date.month != month || date.day != day) return null;
      return date;
    } catch (_) {
      return null;
    }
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
      final averageCost = openQuantity > 0
          ? cost / openQuantity
          : (shortQuantity > 0 ? shortValue / shortQuantity : 0.0);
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
      double.tryParse(value.replaceAll(',', '').replaceAll('₹', '').trim()) ?? 0;
}

class _Lot {
  double quantity;
  final double price;
  _Lot(this.quantity, this.price);
}
