import 'dart:convert';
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
  test('only recognised non-equity and duplicate rows may be ignored', () {
    expect(
      areTradebookSkippedRowsSafeToIgnore([
        'Trades row 8: non-equity segment NFO; BasktIQ imports cash equities only',
        'Trades row 9: exact duplicate trade reference T-1 for NSE:ABC',
      ]),
      isTrue,
    );
    expect(
      areTradebookSkippedRowsSafeToIgnore([
        'Trades row 8: non-equity segment NFO; BasktIQ imports cash equities only, invalid price',
      ]),
      isFalse,
    );
    expect(
      areTradebookSkippedRowsSafeToIgnore([
        'Trades row 8: invalid trade date',
      ]),
      isFalse,
    );
    expect(
      areTradebookSkippedRowsSafeToIgnore([
        'Trade T-1: exact duplicate contract-note trade row.',
      ]),
      isTrue,
    );
    expect(
      areTradebookSkippedRowsSafeToIgnore([
        'Trades row 9: duplicate trade reference T-1 for NSE:ABC',
      ]),
      isFalse,
    );
  });

  test('parses current Zerodha PDF Annexure A using net rate, not brokerage', () {
    const pdfText = '''
CONTRACT NOTE CUM TAX INVOICE
Trade Date: 11/04/2025
Annexure A
Order No Order Time Trade No Trade Time Security / Contract Description
Buy(B) / Sell(S) Exchange Quantity Brokerage Net Rate per Unit Net Total
1300000067294192 15:22:53 607778915 15:29:38 ZEEL-EQ/INE256A01028 B NSE 290 0.0000 116.60 (33814.00)
1300000067294193 15:23:53 607778916 15:30:38 MUKANDLTD - B / INE304A01026 S BSE 15 0.0000 93.06 1395.90
''';

    final imported = TradebookImport.parseZerodhaContractNoteText(pdfText);
    expect(imported.trades, hasLength(2));
    final nse = imported.trades.first;
    final bse = imported.trades.last;
    expect(nse.symbol, 'ZEEL');
    expect(nse.isin, 'INE256A01028');
    expect(nse.side, 'buy');
    expect(nse.quantity, 290);
    // Brokerage is zero here; the actual execution price is the net-rate
    // column. The parser must never mistake the brokerage column for price.
    expect(nse.price, 116.60);
    expect(nse.tradeId, '607778915');
    expect(bse.symbol, 'MUKANDLTD');
    expect(bse.exchange, 'BSE');
    expect(bse.side, 'sell');
    expect(bse.price, 93.06);
    expect(imported.hasPerTradeCharges, isFalse);
    expect(imported.positions, hasLength(2));
  });

  test('conflicting duplicate contract-note references are not safe to ignore', () {
    const pdfText = '''
CONTRACT NOTE CUM TAX INVOICE
Trade Date: 11/04/2025
Annexure A
Order No Order Time Trade No Trade Time Security / Contract Description
Buy(B) / Sell(S) Exchange Quantity Brokerage Net Rate per Unit Net Total
1300000067294192 15:22:53 607778915 15:29:38 ABC-EQ/INE000A01000 B NSE 10 0.0000 100.00 1000.00
1300000067294193 15:23:53 607778915 15:30:38 ABC-EQ/INE000A01000 B NSE 11 0.0000 100.00 1100.00
''';

    final imported = TradebookImport.parseZerodhaContractNoteText(pdfText);
    expect(imported.trades, hasLength(1));
    expect(
      imported.skippedRowDetails.single,
      contains('conflicting duplicate contract-note reference'),
    );
    expect(
      areTradebookSkippedRowsSafeToIgnore(imported.skippedRowDetails),
      isFalse,
    );
  });

  test('uses gross trade price when the older PDF layout labels that column', () {
    const pdfText = '''
CONTRACT NOTE CUM TAX INVOICE
Trade Date: 01/01/2026
ANNEXURE A
Gross Rate/Trade Price Per Unit Brokerage per Unit Net Rate per Unit Net Total
1300000067294192 09:30:00 607778916 09:30:01 ABC-EQ/INE000A01000 B NSE 10 100.00 0.00 100.00 (1000.00)
''';

    final imported = TradebookImport.parseZerodhaContractNoteText(pdfText);
    expect(imported.trades.single.symbol, 'ABC');
    expect(imported.trades.single.price, 100);
  });

  test('fallback source references remain unique for same-time fills without broker IDs', () {
    final first = ImportedTrade(
      symbol: 'ABC',
      isin: '',
      tradeDate: DateTime(2026, 1, 1),
      exchange: 'NSE',
      segment: 'EQ',
      series: 'EQ',
      side: 'buy',
      quantity: 1,
      price: 100,
      tradeId: '',
      orderId: '',
      executionTime: DateTime(2026, 1, 1, 10, 15, 30),
    );
    final second = ImportedTrade(
      symbol: 'ABC',
      isin: '',
      tradeDate: DateTime(2026, 1, 1),
      exchange: 'NSE',
      segment: 'EQ',
      series: 'EQ',
      side: 'buy',
      quantity: 2,
      price: 101,
      tradeId: '',
      orderId: '',
      executionTime: DateTime(2026, 1, 1, 10, 15, 30),
    );

    final firstRef = buildTradebookSourceReference(
      basketId: 'CORE',
      trade: first,
      sourceRowIndex: 0,
    );
    final secondRef = buildTradebookSourceReference(
      basketId: 'CORE',
      trade: second,
      sourceRowIndex: 1,
    );
    expect(firstRef, isNot(secondRef));
    expect(
      buildTradebookSourceReference(
        basketId: 'CORE',
        trade: first,
        sourceRowIndex: 0,
      ),
      firstRef,
    );
  });

  test('daily PDF transaction IDs are unique across trading dates', () {
    final first = ImportedTrade(
      symbol: 'ABC',
      isin: 'INE000A01000',
      tradeDate: DateTime(2026, 1, 1),
      exchange: 'NSE',
      segment: 'EQ',
      series: 'EQ',
      side: 'buy',
      quantity: 1,
      price: 100,
      tradeId: 'TRADE-1',
      orderId: 'ORDER-1',
      executionTime: DateTime(2026, 1, 1, 10),
    );
    final second = ImportedTrade(
      symbol: 'ABC',
      isin: 'INE000A01000',
      tradeDate: DateTime(2026, 1, 2),
      exchange: 'NSE',
      segment: 'EQ',
      series: 'EQ',
      side: 'buy',
      quantity: 1,
      price: 101,
      tradeId: 'TRADE-1',
      orderId: 'ORDER-2',
      executionTime: DateTime(2026, 1, 2, 10),
    );

    final firstId = buildTradebookTransactionId(
      basketId: 'CORE',
      trade: first,
      sourceRowIndex: 0,
      singleDayContractNote: true,
    );
    final secondId = buildTradebookTransactionId(
      basketId: 'CORE',
      trade: second,
      sourceRowIndex: 0,
      singleDayContractNote: true,
    );
    expect(firstId, isNot(secondId));
  });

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

  test('rejects impossible ISO dates instead of normalising them', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, [
      'Symbol', 'Trade Date', 'Exchange', 'Trade Type', 'Quantity', 'Price',
    ]);
    _appendRow(sheet, ['ABC', '2026-02-30', 'NSE', 'BUY', 2, 100]);
    _appendRow(sheet, ['XYZ', '2026-02-28', 'NSE', 'BUY', 1, 200]);

    final imported = TradebookImport.parseXlsx(
      Uint8List.fromList(book.encode()!),
    );
    expect(imported.trades, hasLength(1));
    expect(imported.trades.single.symbol, 'XYZ');
    expect(imported.skippedRows, 1);
    expect(imported.skippedRowDetails.single, contains('invalid trade date'));
  });

  test('retains malformed cash-equity rows and accepts corrected trade values', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Segment', 'Trade Type', 'Quantity', 'Price', 'Trade ID']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'EQ', 'BUY', 2, 100, 'GOOD-1']);
    _appendRow(sheet, ['XYZ', 'not-a-date', 'BSE', 'EQ', 'BUY', 3, 200, 'FIX-1']);
    final parsed = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(parsed.correctionCandidates, hasLength(1));
    expect(parsed.correctionCandidates.single.rowNumber, 3);
    final corrected = parsed.withCorrections([
      ImportedTrade(
        symbol: 'XYZ', isin: '', tradeDate: DateTime(2026, 1, 2),
        exchange: 'BSE', segment: 'EQ', series: 'EQ', side: 'buy',
        quantity: 3, price: 200, tradeId: 'FIX-1', orderId: '',
        executionTime: DateTime(2026, 1, 2, 10),
      ),
    ]);
    expect(corrected.skippedRows, 0);
    expect(corrected.correctionCandidates, isEmpty);
    expect(corrected.trades, hasLength(2));
    expect(corrected.positions.fold<double>(0, (sum, p) => sum + p.netQuantity), 5);
  });

  test('offers corrections when every cash-equity row is malformed', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Trade Type', 'Quantity', 'Price', 'Trade ID']);
    _appendRow(sheet, ['ABC', 'bad-date', 'NSE', 'BUY', 2, 100, 'ONLY-1']);
    final parsed = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(parsed.trades, isEmpty);
    expect(parsed.correctionCandidates, hasLength(1));
    final corrected = parsed.withCorrections([
      ImportedTrade(
        symbol: 'ABC', isin: '', tradeDate: DateTime(2026, 1, 1),
        exchange: 'NSE', segment: 'EQ', series: 'EQ', side: 'buy',
        quantity: 2, price: 100, tradeId: 'ONLY-1', orderId: '',
        executionTime: null,
      ),
    ]);
    expect(corrected.trades, hasLength(1));
    expect(corrected.skippedRows, 0);
  });
  test('correcting a row with missing charges requires aggregate charge review', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Trade Type', 'Quantity', 'Price', 'Trade ID', 'Charges']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'BUY', 2, 100, 'GOOD-2', 1]);
    _appendRow(sheet, ['XYZ', 'invalid', 'NSE', 'BUY', 3, 200, 'FIX-2', '']);
    final parsed = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(parsed.hasPerTradeCharges, isFalse);
    final corrected = parsed.withCorrections([
      ImportedTrade(
        symbol: 'XYZ', isin: '', tradeDate: DateTime(2026, 1, 2),
        exchange: 'NSE', segment: 'EQ', series: 'EQ', side: 'buy',
        quantity: 3, price: 200, tradeId: 'FIX-2', orderId: '',
        executionTime: null,
      ),
    ]);
    expect(corrected.hasPerTradeCharges, isFalse);
  });
  test('corrected rows cannot reuse a broker reference with conflicting details', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Trade Type', 'Quantity', 'Price', 'Trade ID']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'BUY', 2, 100, 'SAME-1']);
    _appendRow(sheet, ['XYZ', 'invalid', 'NSE', 'BUY', 3, 200, 'SAME-1']);
    final parsed = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(
      () => parsed.withCorrections([
        ImportedTrade(
          symbol: 'ABC', isin: '', tradeDate: DateTime(2026, 1, 1),
          exchange: 'NSE', segment: 'EQ', series: 'EQ', side: 'buy',
          quantity: 3, price: 100, tradeId: 'SAME-1', orderId: '',
          executionTime: null,
        ),
      ]),
      throwsStateError,
    );
  });

  test('strict correction date parser accepts supported formats and rejects overflow', () {
    expect(parseTradebookCorrectionDate('2026-02-28'), DateTime(2026, 2, 28));
    expect(parseTradebookCorrectionDate('28/02/2026'), DateTime(2026, 2, 28));
    expect(parseTradebookCorrectionDate('2026-02-30'), isNull);
  });
  test('finds tradebook on a later sheet, accepts broker header aliases and reports skipped rows', () {
    final book = Excel.createExcel();
    _appendRow(book['Sheet1'], ['Account Summary', 'Value']);
    final sheet = book['Trades'];
    _appendRow(sheet, ['Trading Symbol', 'ISIN', 'Date', 'Exchange', 'Segment', 'Transaction Type', 'Qty', 'Trade Price', 'Trade No']);
    _appendRow(sheet, ['XYZ', 'INE000B01000', '07-02-2026', 'NSE', 'EQ', 'B', 5, 200, 'T-1']);
    _appendRow(sheet, ['XYZ', 'INE000B01000', 'not-a-date', 'NSE', 'EQ', 'S', 2, 220, 'T-2']);
    final imported = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));

    expect(imported.trades, hasLength(1));
    expect(imported.trades.single.side, 'buy');
    expect(imported.trades.single.tradeDate, DateTime(2026, 2, 7));
    expect(imported.positions.single.netQuantity, 5);
    expect(imported.skippedRows, 1);
    expect(imported.skippedRowDetails.single, contains('Trades row 3: invalid trade date'));
  });


  test('keeps the same symbol separate across NSE and BSE', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'ISIN', 'Trade Date', 'Exchange', 'Segment', 'Trade Type', 'Quantity', 'Price', 'Trade ID']);
    _appendRow(sheet, ['ABC', 'INE000A01000', '2026-01-01', 'NSE', 'EQ', 'buy', 10, 100, 'N1']);
    _appendRow(sheet, ['ABC', 'INE000A01000', '2026-01-02', 'NSE', 'EQ', 'sell', 3, 110, 'N2']);
    _appendRow(sheet, ['ABC', 'INE000A01000', '2026-01-01', 'BSE', 'EQ', 'buy', 4, 105, 'B1']);

    final imported = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(imported.positions, hasLength(2));
    final nse = imported.positions.singleWhere((p) => p.exchange == 'NSE');
    final bse = imported.positions.singleWhere((p) => p.exchange == 'BSE');
    expect(nse.netQuantity, 7);
    expect(nse.realisedPnl, 30);
    expect(bse.netQuantity, 4);
    expect(bse.averageCost, 105);
  });


  test('reads per-trade charges and deducts them from FIFO realised P&L', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Trade Type', 'Quantity', 'Price', 'Charges']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'buy', 10, 100, 10]);
    _appendRow(sheet, ['ABC', '2026-01-02', 'NSE', 'sell', 4, 120, 4]);

    final imported = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(imported.hasPerTradeCharges, isTrue);
    expect(imported.positions.single.averageCost, closeTo(101, 0.0001));
    expect(imported.positions.single.realisedPnl, closeTo(72, 0.0001));
  });

  test('allocates contract-note total charges over fills by gross turnover', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Trade Type', 'Quantity', 'Price']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'buy', 10, 100]);
    _appendRow(sheet, ['ABC', '2026-01-02', 'NSE', 'sell', 4, 120]);

    final parsed = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(parsed.hasPerTradeCharges, isFalse);
    final imported = parsed.withTotalCharges(14);
    expect(imported.trades.fold<double>(0, (sum, trade) => sum + trade.charges), closeTo(14, 0.0001));
    expect(imported.positions.single.realisedPnl, lessThan(80));
  });


  test('blank per-trade charges column falls back to aggregate charges', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Trade Type', 'Quantity', 'Price', 'Total Charges']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'buy', 10, 100, 10]);
    _appendRow(sheet, ['ABC', '2026-01-02', 'NSE', 'sell', 4, 120, '']);

    final parsed = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(parsed.hasPerTradeCharges, isFalse);
    expect(parsed.trades.every((trade) => trade.charges == 0), isTrue);
    final imported = parsed.withTotalCharges(14);
    expect(imported.trades.fold<double>(0, (sum, trade) => sum + trade.charges), closeTo(14, 0.0001));
  });


  test('accepts timestamp, INR and currency-formatted broker headers and values', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, [
      'Trading Symbol', 'Trade Timestamp', 'Exchange', 'Transaction Type',
      'Qty', 'Trade Price (INR)', 'Total Charges (INR)', 'Exchange Timestamp',
    ]);
    _appendRow(sheet, [
      'ABC', '2026-01-01T10:15:30', 'NSE', 'B', '2', '₹1,250.50',
      '₹10.00', '2026-01-01T10:15:30',
    ]);

    final imported = TradebookImport.parseXlsx(
      Uint8List.fromList(book.encode()!),
    );
    expect(imported.hasPerTradeCharges, isTrue);
    expect(imported.trades.single.price, 1250.50);
    expect(imported.trades.single.charges, 10);
    expect(imported.trades.single.tradeDate, DateTime(2026, 1, 1, 10, 15, 30));
    expect(imported.positions.single.netQuantity, 2);
  });


  test('parses UTF-8 CSV tradebooks using the same import validation', () {
    const csv = '\uFEFFTrading Symbol,Trade Date,Exchange,Transaction Type,Qty,Trade Price,Total Charges\r\n'
        'ABC,2026-01-01,NSE,BUY,3,125.50,2.50\r\n'
        'ABC,2026-01-02,NSE,SELL,1,130.00,1.00';
    final imported = TradebookImport.parseCsv(
      Uint8List.fromList(utf8.encode(csv)),
    );
    expect(imported.trades, hasLength(2));
    expect(imported.hasPerTradeCharges, isTrue);
    expect(imported.positions.single.netQuantity, 2);
    expect(imported.positions.single.realisedPnl, closeTo(2.6666667, 0.0001));
  });

  test('allows broker trade IDs to be reused on a different trading date', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Trade Type', 'Quantity', 'Price', 'Trade ID']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'buy', 2, 100, 'DAY-ID']);
    _appendRow(sheet, ['ABC', '2026-01-02', 'NSE', 'buy', 3, 110, 'DAY-ID']);

    final imported = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(imported.trades, hasLength(2));
    expect(imported.skippedRows, 0);
    expect(imported.positions.single.netQuantity, 5);
  });

  test('preserves source row order when fills share the same timestamp', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Trade Type', 'Quantity', 'Price', 'Trade ID']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'buy', 5, 100, 'ROW-1']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'sell', 2, 110, 'ROW-2']);

    final imported = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(imported.trades.map((trade) => trade.tradeId), ['ROW-1', 'ROW-2']);
    expect(imported.positions.single.netQuantity, 3);
    expect(imported.positions.single.realisedPnl, 20);
  });

  test('conflicting duplicate broker references are not safe to ignore', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Trade Type', 'Quantity', 'Price', 'Trade ID']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'buy', 10, 100, 'DUP-CONFLICT']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'buy', 11, 100, 'DUP-CONFLICT']);

    final imported = TradebookImport.parseXlsx(
      Uint8List.fromList(book.encode()!),
    );
    expect(imported.trades, hasLength(1));
    expect(imported.skippedRowDetails.single, contains('conflicting duplicate trade reference'));
    expect(
      areTradebookSkippedRowsSafeToIgnore(imported.skippedRowDetails),
      isFalse,
    );
  });

  test('flags duplicate broker trade IDs instead of double-counting fills', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Trade Type', 'Quantity', 'Price', 'Trade ID']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'buy', 10, 100, 'DUP-1']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'buy', 10, 100, 'DUP-1']);

    final imported = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(imported.trades, hasLength(1));
    expect(imported.positions.single.netQuantity, 10);
    expect(imported.skippedRows, 1);
    expect(imported.skippedRowDetails.single, contains('exact duplicate trade reference DUP-1'));
    expect(
      areTradebookSkippedRowsSafeToIgnore(imported.skippedRowDetails),
      isTrue,
    );
  });

  test('flags derivative rows instead of importing them as equity holdings', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, ['Symbol', 'Trade Date', 'Exchange', 'Segment', 'Trade Type', 'Quantity', 'Price', 'Trade ID']);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'EQ', 'buy', 10, 100, 'EQ-1']);
    _appendRow(sheet, ['NIFTY', '2026-01-01', 'NSE', 'NFO', 'buy', 50, 100, 'FO-1']);

    final imported = TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!));
    expect(imported.trades, hasLength(1));
    expect(imported.positions, hasLength(1));
    expect(imported.positions.single.symbol, 'ABC');
    expect(imported.skippedRows, 1);
    expect(imported.skippedRowDetails.single, contains('cash equities only'));
  });

  test('keeps weighted-average remaining cost while realised P&L stays FIFO', () {
    final book = Excel.createExcel();
    final sheet = book['Trades'];
    _appendRow(sheet, [
      'Symbol', 'Trade Date', 'Exchange', 'Trade Type',
      'Quantity', 'Price', 'Total Charges',
    ]);
    _appendRow(sheet, ['ABC', '2026-01-01', 'NSE', 'buy', 10, 100, 10]);
    _appendRow(sheet, ['ABC', '2026-01-02', 'NSE', 'buy', 10, 200, 20]);
    _appendRow(sheet, ['ABC', '2026-01-03', 'NSE', 'sell', 10, 150, 10]);

    final imported = TradebookImport.parseXlsx(
      Uint8List.fromList(book.encode()!),
    );
    final position = imported.positions.single;
    expect(position.netQuantity, 10);
    // Weighted average of the two buys, including buy charges, remains the
    // holding cost after a partial sale; it is not the remaining FIFO lot cost.
    expect(position.averageCost, closeTo(151.5, 0.0001));
    expect(position.costValue, closeTo(1515, 0.0001));
    // FIFO realised P&L uses the first buy lot and both sides' charges.
    expect(position.realisedPnl, closeTo(480, 0.0001));
  });

  test('rejects workbooks without tradebook headers', () {
    final book = Excel.createExcel();
    _appendRow(book['Sheet1'], ['Name', 'Value']);
    expect(
      () => TradebookImport.parseXlsx(Uint8List.fromList(book.encode()!)),
      throwsFormatException,
    );
  });
}
