import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/tradebook_importer.dart';

void _appendRow(Sheet sheet, List<Object> values) {
  sheet.appendRow(values.map((value) {
    if (value is String) return TextCellValue(value);
    if (value is bool) return BoolCellValue(value);
    if (value is int) return IntCellValue(value);
    if (value is double) return DoubleCellValue(value);
    return TextCellValue(value.toString());
  }).toList());
}

void main() {
  test('parses tradebook rows and reconstructs FIFO holdings and realised P&L', () {
    final book = Excel.createExcel();
    final sheet = book['Equity'];
    _appendRow(sheet, ['Symbol', 'ISIN', 'Trade Date', 'Exchange', 'Segment', 'Series', 'Trade Type', 'Auction', 'Quantity', 'Price', 'Trade ID', 'Order ID', 'Order Execution Time']);
    _appendRow(sheet, ['ABC', 'INE000A01000', '2026-01-01', 'NSE', 'EQ', 'EQ', 'buy', false, 10, 100, '1', '11', '2026-01-01T10:00:00']);
    _appendRow(sheet, ['ABC', 'INE000A01000', '2026-01-02', 'NSE', 'EQ', 'EQ', 'sell', false, 4, 120, '2', '12', '2026-01-02T10:00:00']);
    final bytes = Uint8List.fromList(book.encode()!);

    final imported = TradebookImport.parseXlsx(bytes);
    expect(imported.trades, hasLength(2));
    expect(imported.positions, hasLength(1));
    expect(imported.positions.single.netQuantity, 6);
    expect(imported.positions.single.averageCost, 100);
    expect(imported.positions.single.realisedPnl, 80);
  });

  test('rejects workbooks without tradebook headers', () {
    final book = Excel.createExcel();
    _appendRow(book['Sheet1'], ['Name', 'Value']);
    expect(
      () => TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!)),
      throwsFormatException,
    );
  });

  test('parses Zerodha-style CSV and skips malformed executed rows', () {
    const csv = 'Trade Date,Exchange,Segment,Series,Trade Type,Quantity,Price,Trade ID,Order ID,Order Execution Time,Symbol,ISIN\n'
        '01-01-2026,NSE,EQ,EQ,buy,10,100,1,11,2026-01-01T10:00:00,ABC,INE000A01000\n'
        '02-01-2026,NSE,EQ,EQ,sell,4,120,2,12,2026-01-02T10:00:00,ABC,INE000A01000\n'
        '03-01-2026,NSE,EQ,EQ,buy,not-a-number,100,3,13,,ABC,INE000A01000\n';
    final imported = TradebookImport.parseCsv(Uint8List.fromList(csv.codeUnits));
    expect(imported.trades, hasLength(2));
    expect(imported.skippedRowCount, 1);
    expect(imported.positions.single.netQuantity, 6);
    expect(imported.positions.single.realisedPnl, 80);
  });

  test('handles a position crossing from long to short and back to long', () {
    const csv = 'Symbol,Trade Date,Trade Type,Quantity,Price\n'
        'ABC,01-01-2026,buy,10,100\n'
        'ABC,02-01-2026,sell,15,120\n'
        'ABC,03-01-2026,buy,10,90\n';
    final imported = TradebookImport.parseCsv(Uint8List.fromList(csv.codeUnits));
    final position = imported.positions.single;
    expect(position.netQuantity, 5);
    expect(position.averageCost, 90);
    expect(position.costValue, 450);
    expect(position.realisedPnl, closeTo(350, 0.001));
  });

  test('tracks a net short position and closes it FIFO on a later buy', () {
    const csv = 'Symbol,Trade Date,Trade Type,Quantity,Price\n'
        'ABC,01-01-2026,sell,10,120\n'
        'ABC,02-01-2026,buy,4,100\n'
        'ABC,03-01-2026,buy,8,90\n';
    final imported = TradebookImport.parseCsv(Uint8List.fromList(csv.codeUnits));
    final position = imported.positions.single;
    expect(position.netQuantity, 2);
    expect(position.realisedPnl, closeTo(260, 0.001));
    expect(position.averageCost, 90);
    expect(position.costValue, 180);
  });

}
