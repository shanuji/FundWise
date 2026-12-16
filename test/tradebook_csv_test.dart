import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/tradebook_importer.dart';

void main() {
  test('parses Zerodha CSV and reconstructs FIFO holdings', () {
    const csv = 'trade_date,exchange,segment,series,trade_type,quantity,price,trade_id,order_id,order_execution_time,isin,symbol\n'
        '2026-01-01,NSE,EQ,EQ,buy,10,100,1,11,2026-01-01T10:00:00,INE000A01000,ABC\n'
        '2026-01-02,NSE,EQ,EQ,sell,4,120,2,12,2026-01-02T10:00:00,INE000A01000,ABC\n';
    final imported = TradebookImport.parseCsv(Uint8List.fromList(utf8.encode(csv)));
    expect(imported.trades, hasLength(2));
    expect(imported.positions, hasLength(1));
    expect(imported.positions.single.symbol, 'ABC');
    expect(imported.positions.single.netQuantity, 6);
    expect(imported.positions.single.averageCost, 100);
    expect(imported.positions.single.realisedPnl, 80);
  });

  test('accepts a UTF-8 BOM and DD-MM-YYYY trade dates', () {
    const csv = '\uFEFFSymbol,Trade Date,Trade Type,Quantity,Price\n'
        'ABC,02-01-2026,buy,3,50\n';
    final imported = TradebookImport.parseCsv(Uint8List.fromList(utf8.encode(csv)));
    expect(imported.positions.single.netQuantity, 3);
    expect(imported.fromDate, DateTime(2026, 1, 2));
  });

  test('rejects CSV without required tradebook columns', () {
    const csv = 'Name,Value\nABC,10\n';
    expect(
      () => TradebookImport.parseCsv(Uint8List.fromList(utf8.encode(csv))),
      throwsFormatException,
    );
  });
}
