import 'dart:typed_data';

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
