import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/tradebook_importer.dart';

void main() {
  test('parses tradebook rows and reconstructs FIFO holdings and realised P&L', () {
    final book = Excel.createExcel();
    final sheet = book['Equity'];
    sheet.appendRow(['Symbol', 'ISIN', 'Trade Date', 'Exchange', 'Segment', 'Series', 'Trade Type', 'Auction', 'Quantity', 'Price', 'Trade ID', 'Order ID', 'Order Execution Time']);
    sheet.appendRow(['ABC', 'INE000A01000', '2026-01-01', 'NSE', 'EQ', 'EQ', 'buy', false, 10, 100, '1', '11', '2026-01-01T10:00:00']);
    sheet.appendRow(['ABC', 'INE000A01000', '2026-01-02', 'NSE', 'EQ', 'EQ', 'sell', false, 4, 120, '2', '12', '2026-01-02T10:00:00']);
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
    book['Sheet1'].appendRow(['Name', 'Value']);
    expect(
      () => TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!)),
      throwsFormatException,
    );
  });
}
