import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart';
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

  test('parses XLSX with Zerodha trading symbol and transaction type headers', () {
    final workbook = Excel.createExcel();
    workbook['Sheet1']
        .cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0))
        .value = TextCellValue('Zerodha tradebook export instructions');
    final sheet = workbook['Trades'];
    final headers = [
      'Trading Symbol', 'Date', 'Transaction Type', 'Quantity', 'Price',
      'Trade ID', 'Order ID',
    ];
    for (var i = 0; i < headers.length; i++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(headers[i]);
    }
    final values = ['ABC', '02-01-2026', 'buy', '3', '50', 'T1', 'O1'];
    for (var i = 0; i < values.length; i++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 1)).value =
          TextCellValue(values[i]);
    }
    final bytes = workbook.encode()!;
    final imported = TradebookImport.parseXlsx(Uint8List.fromList(bytes));
    expect(imported.positions.single.symbol, 'ABC');
    expect(imported.positions.single.netQuantity, 3);
    expect(imported.positions.single.averageCost, 50);
    expect(imported.trades.single.tradeId, 'T1');
  });

  test('reports malformed executed rows instead of silently hiding them', () {
    const csv = 'symbol,trade date,trade type,quantity,price\n'
        'ABC,2026-01-01,buy,3,50\n'
        'ABC,not-a-date,buy,2,55\n'
        'ABC,2026-01-03,sell,0,60\n'
        'ABC,2026-01-04,dividend,1,0\n';
    final imported = TradebookImport.parseCsv(
      Uint8List.fromList(utf8.encode(csv)),
    );
    expect(imported.trades, hasLength(1));
    expect(imported.skippedRowCount, 2);
    expect(imported.positions.single.netQuantity, 3);
  });

  test('calculates FIFO realised profit across multiple purchase lots', () {
    const csv = 'symbol,trade date,trade type,quantity,price\n'
        'ABC,2026-01-01,buy,5,100\n'
        'ABC,2026-01-02,buy,5,110\n'
        'ABC,2026-01-03,sell,7,120\n';
    final imported = TradebookImport.parseCsv(
      Uint8List.fromList(utf8.encode(csv)),
    );
    final position = imported.positions.single;
    expect(position.netQuantity, 3);
    expect(position.averageCost, 110);
    expect(position.costValue, 330);
    expect(position.realisedPnl, 120);
  });

  test('handles a short sale followed by a partial cover and long remainder', () {
    const csv = 'symbol,trade date,trade type,quantity,price\n'
        'ABC,2026-01-01,sell,5,120\n'
        'ABC,2026-01-02,buy,7,100\n';
    final imported = TradebookImport.parseCsv(
      Uint8List.fromList(utf8.encode(csv)),
    );
    final position = imported.positions.single;
    expect(position.netQuantity, 2);
    expect(position.averageCost, 100);
    expect(position.costValue, 200);
    expect(position.realisedPnl, 100);
  });

  test('preserves source row order for same-day trades without execution times', () {
    const csv = 'symbol,trade date,trade type,quantity,price\n'
        'ABC,2026-01-01,buy,5,100\n'
        'ABC,2026-01-01,sell,3,110\n'
        'ABC,2026-01-01,buy,3,90\n';
    final imported = TradebookImport.parseCsv(
      Uint8List.fromList(utf8.encode(csv)),
    );
    expect(imported.trades.map((trade) => trade.side).toList(),
        ['buy', 'sell', 'buy']);
    expect(imported.positions.single.netQuantity, 5);
    expect(imported.positions.single.costValue, 470);
    expect(imported.positions.single.averageCost, 94);
  });

  test('preserves source order when any same-day trade lacks execution time', () {
    const csv = 'symbol,trade date,trade type,quantity,price,order execution time\\n'
        'ABC,2026-01-01,buy,5,100,2026-01-01T11:00:00\\n'
        'ABC,2026-01-01,sell,3,110,\\n'
        'ABC,2026-01-01,buy,3,90,2026-01-01T09:00:00\\n';
    final imported = TradebookImport.parseCsv(
      Uint8List.fromList(utf8.encode(csv)),
    );
    expect(imported.trades.map((trade) => trade.side).toList(),
        ['buy', 'sell', 'buy']);
    expect(imported.positions.single.netQuantity, 5);
    expect(imported.positions.single.costValue, 470);
    expect(imported.positions.single.averageCost, 94);
  });

  test('counts executed rows with missing symbols as skipped', () {
    const csv = 'symbol,trade date,trade type,quantity,price\n'
        'ABC,2026-01-01,buy,3,50\n'
        ',2026-01-02,buy,2,55\n'
        'ABC,2026-01-03,sell,1,60\n';
    final imported = TradebookImport.parseCsv(
      Uint8List.fromList(utf8.encode(csv)),
    );
    expect(imported.trades, hasLength(2));
    expect(imported.skippedRowCount, 1);
    expect(imported.positions.single.netQuantity, 2);
  });

  test('counts XLSX executed rows with missing symbols as skipped', () {
    final workbook = Excel.createExcel();
    final sheet = workbook['Trades'];
    const headers = ['Symbol', 'Trade Date', 'Trade Type', 'Quantity', 'Price'];
    for (var i = 0; i < headers.length; i++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).value =
          TextCellValue(headers[i]);
    }
    const rows = [
      ['ABC', '2026-01-01', 'buy', '3', '50'],
      ['', '2026-01-02', 'buy', '2', '55'],
      ['ABC', '2026-01-03', 'sell', '1', '60'],
    ];
    for (var row = 0; row < rows.length; row++) {
      for (var column = 0; column < rows[row].length; column++) {
        sheet.cell(CellIndex.indexByColumnRow(
          columnIndex: column,
          rowIndex: row + 1,
        )).value = TextCellValue(rows[row][column]);
      }
    }

    final imported = TradebookImport.parseXlsx(
      Uint8List.fromList(workbook.encode()!),
    );
    expect(imported.trades, hasLength(2));
    expect(imported.skippedRowCount, 1);
    expect(imported.positions.single.netQuantity, 2);
  });

  test('rejects CSV without required tradebook columns', () {
    const csv = 'Name,Value\nABC,10\n';
    expect(
      () => TradebookImport.parseCsv(Uint8List.fromList(utf8.encode(csv))),
      throwsFormatException,
    );
  });
}
