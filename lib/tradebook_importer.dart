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
  final double charges;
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
    this.charges = 0,
    required this.tradeId,
    required this.orderId,
    required this.executionTime,
  });

  double get grossValue => quantity * price;

  ImportedTrade copyWith({double? charges}) => ImportedTrade(
        symbol: symbol,
        isin: isin,
        tradeDate: tradeDate,
        exchange: exchange,
        segment: segment,
        series: series,
        side: side,
        quantity: quantity,
        price: price,
        charges: charges ?? this.charges,
        tradeId: tradeId,
        orderId: orderId,
        executionTime: executionTime,
      );
}

bool _sameImportedTrade(ImportedTrade a, ImportedTrade b) =>
    a.symbol == b.symbol &&
    a.isin == b.isin &&
    a.tradeDate == b.tradeDate &&
    a.exchange == b.exchange &&
    a.segment == b.segment &&
    a.series == b.series &&
    a.side == b.side &&
    a.quantity == b.quantity &&
    a.price == b.price &&
    a.charges == b.charges &&
    a.tradeId == b.tradeId &&
    a.orderId == b.orderId &&
    a.executionTime == b.executionTime;

/// Parses a corrected broker trade date without accepting overflow dates.
DateTime? parseTradebookCorrectionDate(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final datePart = text.length >= 10 ? text.substring(0, 10) : text;
  final separator = datePart.contains('-') ? '-' : '/';
  final parts = datePart.split(separator);
  if (parts.length != 3) return null;
  final yearFirst = parts.first.length == 4;
  final year = int.tryParse(yearFirst ? parts[0] : parts[2]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(yearFirst ? parts[2] : parts[0]);
  if (year == null || month == null || day == null) return null;
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return DateTime.tryParse(text) ?? date;
}
/// When the broker omits a trade ID, the source row index is included as a
/// final disambiguator so multiple fills at the same timestamp never collide.
String buildTradebookSourceReference({
  required String basketId,
  required ImportedTrade trade,
  required int sourceRowIndex,
}) {
  final date = trade.tradeDate.toIso8601String().split('T').first;
  final exchange = trade.exchange.trim().isEmpty
      ? 'NSE'
      : trade.exchange.trim().toUpperCase();
  final symbol = trade.symbol.trim().toUpperCase();
  final brokerId = trade.tradeId.trim();
  if (brokerId.isNotEmpty) {
    return 'ZERODHA-$basketId-$date-$exchange-$symbol-$brokerId';
  }
  final execution = (trade.executionTime ?? trade.tradeDate)
      .toUtc()
      .toIso8601String();
  return 'ZERODHA-$basketId-$date-$exchange-$symbol-$execution-'
      '${sourceRowIndex.toString().padLeft(8, '0')}';
}

/// Creates stable IDs for full-history imports and daily contract notes.
String buildTradebookTransactionId({
  required String basketId,
  required ImportedTrade trade,
  required int sourceRowIndex,
  bool singleDayContractNote = false,
}) {
  if (singleDayContractNote) {
    final date = trade.tradeDate.toIso8601String().split('T').first;
    final exchange = trade.exchange.trim().isEmpty
        ? 'NSE'
        : trade.exchange.trim().toUpperCase();
    final symbol = trade.symbol.trim().toUpperCase();
    return 'CN-' + basketId + '-' + date + '-' + exchange + '-' +
        symbol + '-' + trade.tradeId.trim();
  }
  return 'HIST-' + basketId + '-' +
      sourceRowIndex.toString().padLeft(8, '0');
}

/// Returns true only when skipped rows are known to be irrelevant to the
/// cash-equity ledger or exact duplicates. Any malformed/ambiguous row blocks
/// a full-history rebuild because it could change holdings or realised P&L.
bool areTradebookSkippedRowsSafeToIgnore(List<String> details) {
  return details.every((detail) {
    final separator = detail.indexOf(':');
    if (separator < 0) return false;
    final issues = detail.substring(separator + 1).trim().split(', ');
    return issues.every((issue) =>
        issue.startsWith('non-equity segment ') ||
        issue.startsWith('exact duplicate trade reference ') ||
        issue == 'exact duplicate contract-note trade row.');
  });
}

class TradebookCorrectionCandidate {
  final String diagnostic;
  final String sheetName;
  final int rowNumber;
  final String symbol;
  final String isin;
  final String tradeDate;
  final String exchange;
  final String segment;
  final String series;
  final String side;
  final String quantity;
  final String price;
  final String charges;
  final String tradeId;
  final String orderId;
  final String executionTime;

  const TradebookCorrectionCandidate({
    required this.diagnostic,
    required this.sheetName,
    required this.rowNumber,
    required this.symbol,
    required this.isin,
    required this.tradeDate,
    required this.exchange,
    required this.segment,
    required this.series,
    required this.side,
    required this.quantity,
    required this.price,
    required this.charges,
    required this.tradeId,
    required this.orderId,
    required this.executionTime,
  });
}
class ImportedPosition {
  final String symbol;
  final String exchange;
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
    required this.exchange,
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
  final List<String> skippedRowDetails;
  final List<TradebookCorrectionCandidate> correctionCandidates;
  final bool hasPerTradeCharges;
  int get skippedRows => skippedRowDetails.length;

  const TradebookImport({
    required this.trades,
    required this.positions,
    required this.fromDate,
    required this.toDate,
    this.skippedRowDetails = const [],
    this.correctionCandidates = const [],
    this.hasPerTradeCharges = false,
  });

  /// Allocates a contract-note total across fills in proportion to gross
  /// turnover. This is an estimate per fill; the total remains exact.
  TradebookImport withTotalCharges(double totalCharges) {
    if (!totalCharges.isFinite || totalCharges < 0) {
      throw ArgumentError('Total charges must be a finite, non-negative amount.');
    }
    final turnover = trades.fold<double>(0, (sum, trade) => sum + trade.grossValue);
    if (turnover <= 0) throw StateError('Cannot allocate charges without trade turnover.');
    final adjusted = trades.map((trade) =>
        trade.copyWith(charges: totalCharges * trade.grossValue / turnover)).toList();
    return TradebookImport(
      trades: adjusted,
      positions: _buildPositions(adjusted),
      fromDate: fromDate,
      toDate: toDate,
      skippedRowDetails: skippedRowDetails,
      correctionCandidates: correctionCandidates,
      hasPerTradeCharges: true,
    );
  }


  /// Adds user-corrected cash-equity rows and removes their diagnostics.
  /// Conflicting broker references are rejected rather than guessed away.
  TradebookImport withCorrections(List<ImportedTrade> correctedTrades) {
    if (correctedTrades.length != correctionCandidates.length) {
      throw ArgumentError('Every malformed cash-equity row must be corrected before continuing.');
    }
    final combined = [...trades, ...correctedTrades];
    final seen = <String, ImportedTrade>{};
    for (final trade in combined) {
      if (trade.symbol.trim().isEmpty ||
          !['NSE', 'BSE'].contains(trade.exchange.toUpperCase()) ||
          !['buy', 'sell'].contains(trade.side.toLowerCase()) ||
          !trade.quantity.isFinite || trade.quantity <= 0 ||
          trade.quantity != trade.quantity.roundToDouble() ||
          !trade.price.isFinite || trade.price <= 0 ||
          !trade.charges.isFinite || trade.charges < 0) {
        throw ArgumentError('A corrected trade contains invalid cash-equity values.');
      }
      if (trade.tradeId.trim().isNotEmpty) {
        final reference = trade.tradeDate.toIso8601String().split('T').first +
            '::' + trade.exchange.toUpperCase() + '::' +
            trade.symbol.toUpperCase() + '::' + trade.tradeId.trim();
        final previous = seen[reference];
        if (previous != null) {
          if (!_sameImportedTrade(previous, trade)) {
            throw StateError('Corrected row conflicts with an existing broker trade reference: ${trade.tradeId}.');
          }
          throw StateError('Corrected row duplicates an existing broker trade reference: ${trade.tradeId}.');
        }
        seen[reference] = trade;
      }
    }
    final correctedDiagnostics = correctionCandidates.map((row) => row.diagnostic).toSet();
    final remainingDetails = skippedRowDetails
        .where((detail) => !correctedDiagnostics.contains(detail))
        .toList();
    final ordered = combined.asMap().entries.toList()
      ..sort((a, b) {
        final byDate = a.value.tradeDate.compareTo(b.value.tradeDate);
        if (byDate != 0) return byDate;
        final byTime = (a.value.executionTime ?? a.value.tradeDate)
            .compareTo(b.value.executionTime ?? b.value.tradeDate);
        return byTime != 0 ? byTime : a.key.compareTo(b.key);
      });
    final sortedTrades = ordered.map((entry) => entry.value).toList();
    final dates = sortedTrades.map((trade) => trade.tradeDate).toList()..sort();
    return TradebookImport(
      trades: sortedTrades,
      positions: _buildPositions(sortedTrades),
      fromDate: dates.first,
      toDate: dates.last,
      skippedRowDetails: remainingDetails,
      correctionCandidates: const [],
      hasPerTradeCharges: hasPerTradeCharges,
    );
  }
  /// Parses text extracted from a Zerodha contract note PDF.
  ///
  /// Equity Annexure A rows contain the executed trade price separately from
  /// brokerage. Newer notes place brokerage before net rate; older notes may
  /// expose gross rate first. Header text determines which numeric column is
  /// the execution price. Aggregate levies are requested separately by the UI.
  static TradebookImport parseZerodhaContractNoteText(String source) {
    final text = source.replaceAll('\r', '\n');
    final upper = text.toUpperCase();
    if (!upper.contains('CONTRACT NOTE') || !upper.contains('ANNEXURE A')) {
      throw const FormatException(
        'This is not a supported Zerodha contract note with Annexure A trade details.',
      );
    }
    final dateMatch = RegExp(
      r'Trade\s*Date\s*:\s*(\d{2})/(\d{2})/(\d{4})',
      caseSensitive: false,
    ).firstMatch(text);
    if (dateMatch == null) {
      throw const FormatException('Could not find the contract note trade date.');
    }
    final day = int.parse(dateMatch.group(1)!);
    final month = int.parse(dateMatch.group(2)!);
    final year = int.parse(dateMatch.group(3)!);
    final tradeDate = DateTime(year, month, day);
    if (tradeDate.day != day ||
        tradeDate.month != month ||
        tradeDate.year != year) {
      throw const FormatException('The contract note contains an invalid trade date.');
    }

    final grossRateFirst = RegExp(
      r'Gross\s+Rate\s*/?\s*Trade\s+Price',
      caseSensitive: false,
    ).hasMatch(text);
    final rowPattern = RegExp(
      r'(\d{13,19})\s+(\d{2}:\d{2}:\d{2})\s+'
      r'(\d{5,12})\s+(\d{2}:\d{2}:\d{2})\s+'
      r'([A-Z0-9&._\-\s]+?/\s*INE[A-Z0-9]{9})\s+'
      r'([BS])\s+(NSE|BSE)\s+(\d+(?:\.\d+)?)\s+'
      r'((?:\(?-?[\d,]+(?:\.\d+)?\)?[ \t]*){2,5})',
      caseSensitive: false,
    );
    final numberPattern = RegExp(r'\(?-?[\d,]+(?:\.\d+)?\)?');
    final trades = <ImportedTrade>[];
    final skipped = <String>[];
    final seen = <String, ImportedTrade>{};
    for (final match in rowPattern.allMatches(text)) {
      final orderId = match.group(1)!;
      final tradeId = match.group(3)!;
      final executionTimeText = match.group(4)!;
      final description = match.group(5)!
          .replaceAll(RegExp(r'\s*/\s*'), '/')
          .trim();
      final isinMatch = RegExp(r'INE[A-Z0-9]{9}', caseSensitive: false)
          .firstMatch(description);
      if (isinMatch == null) continue;

      var symbolText = description.substring(0, isinMatch.start).trim();
      if (symbolText.endsWith('/')) {
        symbolText = symbolText.substring(0, symbolText.length - 1).trim();
      }
      final dash = symbolText.lastIndexOf('-');
      if (dash >= 0) {
        final suffix = symbolText.substring(dash + 1).trim().toUpperCase();
        const seriesCodes = {'EQ', 'BE', 'SM', 'ST', 'BZ', 'A', 'B', 'T', 'Z'};
        if (seriesCodes.contains(suffix)) {
          symbolText = symbolText.substring(0, dash).trim();
        }
      }
      final symbol = symbolText.toUpperCase();
      final side = match.group(6)!.toUpperCase() == 'B' ? 'buy' : 'sell';
      final exchange = match.group(7)!.toUpperCase();
      final quantity = double.tryParse(match.group(8)!.replaceAll(',', ''));
      final numericColumns = numberPattern
          .allMatches(match.group(9)!)
          .map((value) => value
              .group(0)!
              .replaceAll(',', '')
              .replaceAll('(', '')
              .replaceAll(')', ''))
          .toList();
      final priceIndex = grossRateFirst ? 0 : 1;
      final price = numericColumns.length > priceIndex
          ? double.tryParse(numericColumns[priceIndex])
          : null;
      if (symbol.isEmpty ||
          quantity == null ||
          !quantity.isFinite ||
          quantity <= 0 ||
          price == null ||
          !price.isFinite ||
          price <= 0) {
        skipped.add('Trade ' + tradeId + ': invalid security, quantity or execution price.');
        continue;
      }
      final reference = exchange + '::' + symbol + '::' + tradeId;
      final timeParts = executionTimeText.split(':').map(int.parse).toList();
      final executionTime = DateTime(
        year,
        month,
        day,
        timeParts[0],
        timeParts[1],
        timeParts[2],
      );
      final candidate = ImportedTrade(
        symbol: symbol,
        isin: isinMatch.group(0)!.toUpperCase(),
        tradeDate: tradeDate,
        exchange: exchange,
        segment: 'EQ',
        series: 'EQ',
        side: side,
        quantity: quantity,
        price: price,
        tradeId: tradeId,
        orderId: orderId,
        executionTime: executionTime,
      );
      final previous = seen[reference];
      if (previous != null) {
        skipped.add(
          'Trade ' + tradeId + ': ' +
          (_sameImportedTrade(previous, candidate)
              ? 'exact duplicate contract-note trade row.'
              : 'conflicting duplicate contract-note reference.'),
        );
        continue;
      }
      seen[reference] = candidate;
      trades.add(candidate);
    }
    if (trades.isEmpty) {
      throw FormatException(
        skipped.isEmpty
            ? 'No supported equity trade rows were found in Annexure A.'
            : 'No valid equity trades were found. ' + skipped.join(' '),
      );
    }
    final orderedTrades = trades.asMap().entries.toList()
      ..sort((a, b) {
        final byTime = a.value.executionTime!.compareTo(b.value.executionTime!);
        return byTime != 0 ? byTime : a.key.compareTo(b.key);
      });
    trades
      ..clear()
      ..addAll(orderedTrades.map((entry) => entry.value));
    return TradebookImport(
      trades: trades,
      positions: _buildPositions(trades),
      fromDate: tradeDate,
      toDate: tradeDate,
      skippedRowDetails: skipped,
      hasPerTradeCharges: false,
    );
  }

  /// Parses a broker CSV export through the same validated workbook pipeline.
  /// CSV values are kept as text so dates, identifiers and leading zeros are
  /// not silently converted by the CSV decoder.
  static TradebookImport parseCsv(Uint8List bytes) {
    final source = utf8.decode(bytes).replaceFirst('\uFEFF', '');
    final rows = const CsvToListConverter().convert(source);
    if (rows.isEmpty) {
      throw const FormatException('The selected CSV file is empty.');
    }
    final workbook = Excel.createExcel();
    final sheet = workbook['Trades'];
    for (final row in rows) {
      sheet.appendRow(row.map((value) => TextCellValue(value?.toString() ?? '')).toList());
    }
    return parseXlsx(Uint8List.fromList(workbook.encode()!));
  }

  static TradebookImport parseXlsx(Uint8List bytes) {
    final workbook = Excel.decodeBytes(bytes);
    final sections = <({
      List<List<Data?>> rows,
      Map<String, int> headers,
      int headerIndex,
      String sheetName,
    })>[];

    String canonicalHeader(String raw) {
      final key = raw.toLowerCase().trim()
          .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      const aliases = <String, String>{
        'symbol': 'symbol', 'trading symbol': 'symbol', 'stock symbol': 'symbol',
        'trade date': 'trade date', 'date': 'trade date',
        'trade timestamp': 'trade date', 'trade datetime': 'trade date',
        'trade type': 'trade type', 'transaction type': 'trade type', 'buy sell': 'trade type',
        'quantity': 'quantity', 'qty': 'quantity', 'price': 'price', 'trade price': 'price',
        'isin': 'isin', 'exchange': 'exchange', 'segment': 'segment', 'series': 'series',
        'trade price inr': 'price', 'price inr': 'price',
        'trade id': 'trade id', 'trade no': 'trade id', 'trade number': 'trade id',
        'order id': 'order id', 'order execution time': 'order execution time',
        'execution time': 'order execution time',
        'trade time': 'order execution time',
        'trade execution time': 'order execution time',
        'exchange timestamp': 'order execution time',
        'charges': 'charges', 'total charges': 'charges',
        'brokerage and taxes': 'charges', 'total charges inr': 'charges',
      };
      return aliases[key] ?? '';
    }

    // Import each worksheet containing a genuine tradebook header. This
    // supports exports split by exchange/segment while ignoring cover tabs.
    for (final entry in workbook.tables.entries) {
      final rows = entry.value.rows;
      for (var i = 0; i < rows.length; i++) {
        final candidate = <String, int>{};
        for (var j = 0; j < rows[i].length; j++) {
          final key = canonicalHeader(_cell(rows[i][j]));
          if (key.isNotEmpty) candidate[key] = j;
        }
        if (candidate.containsKey('symbol') &&
            candidate.containsKey('trade date') &&
            candidate.containsKey('trade type') &&
            candidate.containsKey('quantity') &&
            candidate.containsKey('price')) {
          sections.add((rows: rows, headers: candidate, headerIndex: i, sheetName: entry.key));
          break;
        }
      }
    }
    if (sections.isEmpty) {
      throw const FormatException(
        'Could not find tradebook columns: Symbol, Trade Date, Trade Type, Quantity and Price.',
      );
    }

    DateTime? parseDate(String raw) {
      final text = raw.trim();
      final iso = DateTime.tryParse(text);
      if (iso != null) {
        // DateTime.parse normalises overflow dates (for example 30 February)
        // instead of rejecting them. Validate the literal ISO date portion
        // before accepting the timestamp, including timestamps with offsets.
        final isoDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(text);
        if (isoDate != null) {
          final year = int.parse(isoDate.group(1)!);
          final month = int.parse(isoDate.group(2)!);
          final day = int.parse(isoDate.group(3)!);
          final strictDate = DateTime.utc(year, month, day);
          if (strictDate.year != year ||
              strictDate.month != month ||
              strictDate.day != day) {
            return null;
          }
        }
        return iso;
      }
      final match = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$').firstMatch(text);
      if (match == null) return null;
      final day = int.parse(match.group(1)!);
      final month = int.parse(match.group(2)!);
      final year = int.parse(match.group(3)!);
      final parsed = DateTime.tryParse(
        '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}',
      );
      if (parsed == null || parsed.day != day || parsed.month != month) return null;
      return parsed;
    }

    DateTime? parseExecutionTime(String raw, DateTime tradeDate) {
      final text = raw.trim();
      if (text.isEmpty) return null;
      final full = DateTime.tryParse(text);
      if (full != null) return full;
      // Many broker sheets store execution time separately as HH:mm:ss.
      final match = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(text);
      if (match == null) return null;
      final hour = int.parse(match.group(1)!);
      final minute = int.parse(match.group(2)!);
      final second = int.tryParse(match.group(3) ?? '0') ?? 0;
      if (hour > 23 || minute > 59 || second > 59) return null;
      return DateTime(tradeDate.year, tradeDate.month, tradeDate.day, hour, minute, second);
    }

    final trades = <ImportedTrade>[];
    final skippedRowDetails = <String>[];
    final correctionCandidates = <TradebookCorrectionCandidate>[];
    var completePerTradeCharges = sections.every((s) => s.headers.containsKey('charges'));
    final seenTradeReferences = <String, ImportedTrade>{};
    for (final section in sections) {
      String value(List<Data?> row, String key) {
        final index = section.headers[key];
        return index == null || index >= row.length ? '' : _cell(row[index]).trim();
      }

      for (var rowIndex = section.headerIndex + 1; rowIndex < section.rows.length; rowIndex++) {
        final row = section.rows[rowIndex];
        final symbol = value(row, 'symbol').toUpperCase();
        final rawSide = value(row, 'trade type').toLowerCase();
        if (symbol.isEmpty && rawSide.isEmpty) continue;
        final side = switch (rawSide) {
          'b' || 'buy' || 'purchase' => 'buy',
          's' || 'sell' || 'sale' => 'sell',
          _ => '',
        };
        final date = parseDate(value(row, 'trade date'));
        final quantity = _number(value(row, 'quantity'));
        final price = _number(value(row, 'price'));
        final rawCharges = value(row, 'charges').trim();
        final normalizedCharges = rawCharges
            .replaceAll(',', '')
            .replaceAll('₹', '')
            .replaceAll(RegExp(r'INR', caseSensitive: false), '')
            .trim();
        final parsedCharges = double.tryParse(normalizedCharges);
        final validCharges = rawCharges.isNotEmpty &&
            parsedCharges != null && parsedCharges.isFinite && parsedCharges >= 0;
        final rowCharges = validCharges ? parsedCharges : 0.0;
        final segment = value(row, 'segment');
        final segmentKey = segment.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
        const derivativeSegments = {
          'NFO', 'BFO', 'CDS', 'BCD', 'MCX', 'NSEFO', 'BSEFO', 'FO', 'FNO',
        };
        final issues = <String>[];
        if (symbol.isEmpty) issues.add('missing symbol');
        if (side.isEmpty) issues.add('unsupported trade type');
        if (date == null) issues.add('invalid trade date');
        if (!quantity.isFinite || quantity <= 0) issues.add('invalid quantity');
        if (!price.isFinite || price <= 0) issues.add('invalid price');
        if (derivativeSegments.contains(segmentKey)) {
          issues.add('non-equity segment $segment; BasktIQ imports cash equities only');
        }
        if (symbol.isNotEmpty && side.isNotEmpty && date != null &&
            quantity.isFinite && quantity > 0 && price.isFinite && price > 0 &&
            !validCharges) {
          completePerTradeCharges = false;
        }
        if (issues.isNotEmpty) {
          final diagnostic = '${section.sheetName} row ${rowIndex + 1}: ${issues.join(', ')}';
          skippedRowDetails.add(diagnostic);
          if (!derivativeSegments.contains(segmentKey)) {
            correctionCandidates.add(TradebookCorrectionCandidate(
              diagnostic: diagnostic,
              sheetName: section.sheetName,
              rowNumber: rowIndex + 1,
              symbol: value(row, 'symbol'),
              isin: value(row, 'isin'),
              tradeDate: value(row, 'trade date'),
              exchange: value(row, 'exchange'),
              segment: segment,
              series: value(row, 'series'),
              side: value(row, 'trade type'),
              quantity: value(row, 'quantity'),
              price: value(row, 'price'),
              charges: value(row, 'charges'),
              tradeId: value(row, 'trade id'),
              orderId: value(row, 'order id'),
              executionTime: value(row, 'order execution time'),
            ));
          }
          continue;
        }
        final exchange = value(row, 'exchange').trim().isEmpty
            ? 'NSE'
            : value(row, 'exchange').trim().toUpperCase();
        final tradeId = value(row, 'trade id');
        final candidate = ImportedTrade(
          symbol: symbol,
          isin: value(row, 'isin'),
          tradeDate: date!,
          exchange: exchange,
          segment: value(row, 'segment'),
          series: value(row, 'series'),
          side: side,
          quantity: quantity,
          price: price,
          charges: rowCharges,
          tradeId: tradeId,
          orderId: value(row, 'order id'),
          executionTime: parseExecutionTime(value(row, 'order execution time'), date),
        );
        if (tradeId.isNotEmpty) {
          final reference = date!.toIso8601String().split('T').first +
              '::' + exchange + '::' + symbol + '::' + tradeId;
          final previous = seenTradeReferences[reference];
          if (previous != null) {
            skippedRowDetails.add(
              section.sheetName + ' row ' + (rowIndex + 1).toString() + ': ' +
              (_sameImportedTrade(previous, candidate)
                  ? 'exact duplicate trade reference ' + tradeId + ' for ' + exchange + ':' + symbol
                  : 'conflicting duplicate trade reference ' + tradeId + ' for ' + exchange + ':' + symbol),
            );
            continue;
          }
          seenTradeReferences[reference] = candidate;
        }
        trades.add(candidate);
      }
    }
    if (trades.isEmpty) {
      throw FormatException(
        skippedRowDetails.isNotEmpty
            ? 'No valid buy/sell trade rows were found; ${skippedRowDetails.length} candidate rows were skipped.'
            : 'No valid buy/sell trade rows were found.',
      );
    }

    // A partially populated charges column is not reliable: discard all row
    // charges and ask for one aggregate total rather than silently understating
    // charges or mixing partial row values with an aggregate amount.
    if (!completePerTradeCharges) {
      for (var i = 0; i < trades.length; i++) {
        trades[i] = trades[i].copyWith(charges: 0);
      }
    }

    // Keep source-row order as the final tie-breaker. List.sort is not
    // guaranteed to be stable, and same-timestamp fills must retain broker
    // export order for deterministic FIFO and sell-before-buy validation.
    final orderedTrades = trades.asMap().entries.toList()
      ..sort((a, b) {
        final byDate = a.value.tradeDate.compareTo(b.value.tradeDate);
        if (byDate != 0) return byDate;
        final byTime = (a.value.executionTime ?? a.value.tradeDate)
            .compareTo(b.value.executionTime ?? b.value.tradeDate);
        if (byTime != 0) return byTime;
        return a.key.compareTo(b.key);
      });
    trades
      ..clear()
      ..addAll(orderedTrades.map((entry) => entry.value));

    final positions = _buildPositions(trades);
    final dates = trades.map((trade) => trade.tradeDate).toList()..sort();
    return TradebookImport(
      trades: trades,
      positions: positions,
      fromDate: dates.first,
      toDate: dates.last,
      skippedRowDetails: skippedRowDetails,
      correctionCandidates: correctionCandidates,
      hasPerTradeCharges: completePerTradeCharges,
    );
  }

  static List<ImportedPosition> _buildPositions(List<ImportedTrade> trades) {
    final grouped = <String, List<ImportedTrade>>{};
    for (final trade in trades) {
      final key = '${trade.exchange.toUpperCase()}::${trade.symbol.toUpperCase()}';
      grouped.putIfAbsent(key, () => []).add(trade);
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
      // Keep FIFO lots for realised P&L, but maintain a separate weighted
      // average for the visible remaining holding cost (the ledger's method).
      var weightedOpenQuantity = 0.0;
      var weightedAverageCost = 0.0;
      for (final trade in ordered) {
        if (trade.side == 'buy') {
          bought += trade.quantity;
          var remaining = trade.quantity;
          while (remaining > 0 && shortQuantity > 0) {
            final matched = remaining < shortQuantity ? remaining : shortQuantity;
            final shortAverage = shortValue / shortQuantity;
            final buyCostPerShare = trade.price + trade.charges / trade.quantity;
            matchedShortPnl += (shortAverage - buyCostPerShare) * matched;
            shortValue -= shortAverage * matched;
            shortQuantity -= matched;
            remaining -= matched;
          }
          if (remaining > 0) {
            final buyCostPerShare = trade.price + trade.charges / trade.quantity;
            final nextQuantity = weightedOpenQuantity + remaining;
            weightedAverageCost = (weightedOpenQuantity * weightedAverageCost +
                remaining * buyCostPerShare) / nextQuantity;
            weightedOpenQuantity = nextQuantity;
            lots.add(_Lot(remaining, buyCostPerShare));
          }
        } else {
          sold += trade.quantity;
          var remaining = trade.quantity;
          while (remaining > 0 && lots.isNotEmpty) {
            final lot = lots.first;
            final matched = remaining < lot.quantity ? remaining : lot.quantity;
            final sellProceedsPerShare = trade.price - trade.charges / trade.quantity;
            realised += (sellProceedsPerShare - lot.price) * matched;
            lot.quantity -= matched;
            remaining -= matched;
            if (lot.quantity <= 0) lots.removeAt(0);
          }
          final soldFromLong = trade.quantity - remaining;
          weightedOpenQuantity -= soldFromLong;
          if (weightedOpenQuantity <= 0.0000001) {
            weightedOpenQuantity = 0;
            weightedAverageCost = 0;
          }
          if (remaining > 0) {
            shortValue += remaining * (trade.price - trade.charges / trade.quantity);
            shortQuantity += remaining;
          }
        }
      }
      final openQuantity = lots.fold<double>(0, (sum, lot) => sum + lot.quantity);
      final netQuantity = openQuantity - shortQuantity;
      final averageCost = openQuantity > 0
          ? weightedAverageCost
          : (shortQuantity > 0 ? shortValue / shortQuantity : 0.0);
      final cost = openQuantity * averageCost;
      result.add(ImportedPosition(
        symbol: ordered.first.symbol,
        exchange: ordered.first.exchange,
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
    result.sort((a, b) {
      final bySymbol = a.symbol.compareTo(b.symbol);
      return bySymbol != 0 ? bySymbol : a.exchange.compareTo(b.exchange);
    });
    return result;
  }

  static String _cell(Data? data) {
    final value = data?.value;
    if (value == null) return '';
    return value.toString();
  }

  static double _number(String value) {
    final cleaned = value
        .replaceAll(',', '')
        .replaceAll('₹', '')
        .replaceAll(RegExp(r'INR', caseSensitive: false), '')
        .trim();
    if (cleaned.isEmpty) return 0;
    return double.tryParse(cleaned) ?? 0;
  }
}

class _Lot {
  double quantity;
  final double price;
  _Lot(this.quantity, this.price);
}
).firstMatch(text);
  if (local == null) return null;
  final day = int.parse(local.group(1)!);
  final month = int.parse(local.group(2)!);
  final year = int.parse(local.group(3)!);
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}
/// Builds a stable, basket-scoped source reference for an imported trade.
/// When the broker omits a trade ID, the source row index is included as a
/// final disambiguator so multiple fills at the same timestamp never collide.
String buildTradebookSourceReference({
  required String basketId,
  required ImportedTrade trade,
  required int sourceRowIndex,
}) {
  final date = trade.tradeDate.toIso8601String().split('T').first;
  final exchange = trade.exchange.trim().isEmpty
      ? 'NSE'
      : trade.exchange.trim().toUpperCase();
  final symbol = trade.symbol.trim().toUpperCase();
  final brokerId = trade.tradeId.trim();
  if (brokerId.isNotEmpty) {
    return 'ZERODHA-$basketId-$date-$exchange-$symbol-$brokerId';
  }
  final execution = (trade.executionTime ?? trade.tradeDate)
      .toUtc()
      .toIso8601String();
  return 'ZERODHA-$basketId-$date-$exchange-$symbol-$execution-'
      '${sourceRowIndex.toString().padLeft(8, '0')}';
}

/// Creates stable IDs for full-history imports and daily contract notes.
String buildTradebookTransactionId({
  required String basketId,
  required ImportedTrade trade,
  required int sourceRowIndex,
  bool singleDayContractNote = false,
}) {
  if (singleDayContractNote) {
    final date = trade.tradeDate.toIso8601String().split('T').first;
    final exchange = trade.exchange.trim().isEmpty
        ? 'NSE'
        : trade.exchange.trim().toUpperCase();
    final symbol = trade.symbol.trim().toUpperCase();
    return 'CN-' + basketId + '-' + date + '-' + exchange + '-' +
        symbol + '-' + trade.tradeId.trim();
  }
  return 'HIST-' + basketId + '-' +
      sourceRowIndex.toString().padLeft(8, '0');
}

/// Returns true only when skipped rows are known to be irrelevant to the
/// cash-equity ledger or exact duplicates. Any malformed/ambiguous row blocks
/// a full-history rebuild because it could change holdings or realised P&L.
bool areTradebookSkippedRowsSafeToIgnore(List<String> details) {
  return details.every((detail) {
    final separator = detail.indexOf(':');
    if (separator < 0) return false;
    final issues = detail.substring(separator + 1).trim().split(', ');
    return issues.every((issue) =>
        issue.startsWith('non-equity segment ') ||
        issue.startsWith('exact duplicate trade reference ') ||
        issue == 'exact duplicate contract-note trade row.');
  });
}

class TradebookCorrectionCandidate {
  final String diagnostic;
  final String sheetName;
  final int rowNumber;
  final String symbol;
  final String isin;
  final String tradeDate;
  final String exchange;
  final String segment;
  final String series;
  final String side;
  final String quantity;
  final String price;
  final String charges;
  final String tradeId;
  final String orderId;
  final String executionTime;

  const TradebookCorrectionCandidate({
    required this.diagnostic,
    required this.sheetName,
    required this.rowNumber,
    required this.symbol,
    required this.isin,
    required this.tradeDate,
    required this.exchange,
    required this.segment,
    required this.series,
    required this.side,
    required this.quantity,
    required this.price,
    required this.charges,
    required this.tradeId,
    required this.orderId,
    required this.executionTime,
  });
}
class ImportedPosition {
  final String symbol;
  final String exchange;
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
    required this.exchange,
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
  final List<String> skippedRowDetails;
  final List<TradebookCorrectionCandidate> correctionCandidates;
  final bool hasPerTradeCharges;
  int get skippedRows => skippedRowDetails.length;

  const TradebookImport({
    required this.trades,
    required this.positions,
    required this.fromDate,
    required this.toDate,
    this.skippedRowDetails = const [],
    this.correctionCandidates = const [],
    this.hasPerTradeCharges = false,
  });

  /// Allocates a contract-note total across fills in proportion to gross
  /// turnover. This is an estimate per fill; the total remains exact.
  TradebookImport withTotalCharges(double totalCharges) {
    if (!totalCharges.isFinite || totalCharges < 0) {
      throw ArgumentError('Total charges must be a finite, non-negative amount.');
    }
    final turnover = trades.fold<double>(0, (sum, trade) => sum + trade.grossValue);
    if (turnover <= 0) throw StateError('Cannot allocate charges without trade turnover.');
    final adjusted = trades.map((trade) =>
        trade.copyWith(charges: totalCharges * trade.grossValue / turnover)).toList();
    return TradebookImport(
      trades: adjusted,
      positions: _buildPositions(adjusted),
      fromDate: fromDate,
      toDate: toDate,
      skippedRowDetails: skippedRowDetails,
      correctionCandidates: correctionCandidates,
      hasPerTradeCharges: true,
    );
  }


  /// Adds user-corrected cash-equity rows and removes their diagnostics.
  /// Conflicting broker references are rejected rather than guessed away.
  TradebookImport withCorrections(List<ImportedTrade> correctedTrades) {
    if (correctedTrades.length != correctionCandidates.length) {
      throw ArgumentError('Every malformed cash-equity row must be corrected before continuing.');
    }
    final combined = [...trades, ...correctedTrades];
    final seen = <String, ImportedTrade>{};
    for (final trade in combined) {
      if (trade.symbol.trim().isEmpty ||
          !['NSE', 'BSE'].contains(trade.exchange.toUpperCase()) ||
          !['buy', 'sell'].contains(trade.side.toLowerCase()) ||
          !trade.quantity.isFinite || trade.quantity <= 0 ||
          trade.quantity != trade.quantity.roundToDouble() ||
          !trade.price.isFinite || trade.price <= 0 ||
          !trade.charges.isFinite || trade.charges < 0) {
        throw ArgumentError('A corrected trade contains invalid cash-equity values.');
      }
      if (trade.tradeId.trim().isNotEmpty) {
        final reference = trade.tradeDate.toIso8601String().split('T').first +
            '::' + trade.exchange.toUpperCase() + '::' +
            trade.symbol.toUpperCase() + '::' + trade.tradeId.trim();
        final previous = seen[reference];
        if (previous != null) {
          if (!_sameImportedTrade(previous, trade)) {
            throw StateError('Corrected row conflicts with an existing broker trade reference: ${trade.tradeId}.');
          }
          throw StateError('Corrected row duplicates an existing broker trade reference: ${trade.tradeId}.');
        }
        seen[reference] = trade;
      }
    }
    final correctedDiagnostics = correctionCandidates.map((row) => row.diagnostic).toSet();
    final remainingDetails = skippedRowDetails
        .where((detail) => !correctedDiagnostics.contains(detail))
        .toList();
    final ordered = combined.asMap().entries.toList()
      ..sort((a, b) {
        final byDate = a.value.tradeDate.compareTo(b.value.tradeDate);
        if (byDate != 0) return byDate;
        final byTime = (a.value.executionTime ?? a.value.tradeDate)
            .compareTo(b.value.executionTime ?? b.value.tradeDate);
        return byTime != 0 ? byTime : a.key.compareTo(b.key);
      });
    final sortedTrades = ordered.map((entry) => entry.value).toList();
    final dates = sortedTrades.map((trade) => trade.tradeDate).toList()..sort();
    return TradebookImport(
      trades: sortedTrades,
      positions: _buildPositions(sortedTrades),
      fromDate: dates.first,
      toDate: dates.last,
      skippedRowDetails: remainingDetails,
      correctionCandidates: const [],
      hasPerTradeCharges: hasPerTradeCharges,
    );
  }
  /// Parses text extracted from a Zerodha contract note PDF.
  ///
  /// Equity Annexure A rows contain the executed trade price separately from
  /// brokerage. Newer notes place brokerage before net rate; older notes may
  /// expose gross rate first. Header text determines which numeric column is
  /// the execution price. Aggregate levies are requested separately by the UI.
  static TradebookImport parseZerodhaContractNoteText(String source) {
    final text = source.replaceAll('\r', '\n');
    final upper = text.toUpperCase();
    if (!upper.contains('CONTRACT NOTE') || !upper.contains('ANNEXURE A')) {
      throw const FormatException(
        'This is not a supported Zerodha contract note with Annexure A trade details.',
      );
    }
    final dateMatch = RegExp(
      r'Trade\s*Date\s*:\s*(\d{2})/(\d{2})/(\d{4})',
      caseSensitive: false,
    ).firstMatch(text);
    if (dateMatch == null) {
      throw const FormatException('Could not find the contract note trade date.');
    }
    final day = int.parse(dateMatch.group(1)!);
    final month = int.parse(dateMatch.group(2)!);
    final year = int.parse(dateMatch.group(3)!);
    final tradeDate = DateTime(year, month, day);
    if (tradeDate.day != day ||
        tradeDate.month != month ||
        tradeDate.year != year) {
      throw const FormatException('The contract note contains an invalid trade date.');
    }

    final grossRateFirst = RegExp(
      r'Gross\s+Rate\s*/?\s*Trade\s+Price',
      caseSensitive: false,
    ).hasMatch(text);
    final rowPattern = RegExp(
      r'(\d{13,19})\s+(\d{2}:\d{2}:\d{2})\s+'
      r'(\d{5,12})\s+(\d{2}:\d{2}:\d{2})\s+'
      r'([A-Z0-9&._\-\s]+?/\s*INE[A-Z0-9]{9})\s+'
      r'([BS])\s+(NSE|BSE)\s+(\d+(?:\.\d+)?)\s+'
      r'((?:\(?-?[\d,]+(?:\.\d+)?\)?[ \t]*){2,5})',
      caseSensitive: false,
    );
    final numberPattern = RegExp(r'\(?-?[\d,]+(?:\.\d+)?\)?');
    final trades = <ImportedTrade>[];
    final skipped = <String>[];
    final seen = <String, ImportedTrade>{};
    for (final match in rowPattern.allMatches(text)) {
      final orderId = match.group(1)!;
      final tradeId = match.group(3)!;
      final executionTimeText = match.group(4)!;
      final description = match.group(5)!
          .replaceAll(RegExp(r'\s*/\s*'), '/')
          .trim();
      final isinMatch = RegExp(r'INE[A-Z0-9]{9}', caseSensitive: false)
          .firstMatch(description);
      if (isinMatch == null) continue;

      var symbolText = description.substring(0, isinMatch.start).trim();
      if (symbolText.endsWith('/')) {
        symbolText = symbolText.substring(0, symbolText.length - 1).trim();
      }
      final dash = symbolText.lastIndexOf('-');
      if (dash >= 0) {
        final suffix = symbolText.substring(dash + 1).trim().toUpperCase();
        const seriesCodes = {'EQ', 'BE', 'SM', 'ST', 'BZ', 'A', 'B', 'T', 'Z'};
        if (seriesCodes.contains(suffix)) {
          symbolText = symbolText.substring(0, dash).trim();
        }
      }
      final symbol = symbolText.toUpperCase();
      final side = match.group(6)!.toUpperCase() == 'B' ? 'buy' : 'sell';
      final exchange = match.group(7)!.toUpperCase();
      final quantity = double.tryParse(match.group(8)!.replaceAll(',', ''));
      final numericColumns = numberPattern
          .allMatches(match.group(9)!)
          .map((value) => value
              .group(0)!
              .replaceAll(',', '')
              .replaceAll('(', '')
              .replaceAll(')', ''))
          .toList();
      final priceIndex = grossRateFirst ? 0 : 1;
      final price = numericColumns.length > priceIndex
          ? double.tryParse(numericColumns[priceIndex])
          : null;
      if (symbol.isEmpty ||
          quantity == null ||
          !quantity.isFinite ||
          quantity <= 0 ||
          price == null ||
          !price.isFinite ||
          price <= 0) {
        skipped.add('Trade ' + tradeId + ': invalid security, quantity or execution price.');
        continue;
      }
      final reference = exchange + '::' + symbol + '::' + tradeId;
      final timeParts = executionTimeText.split(':').map(int.parse).toList();
      final executionTime = DateTime(
        year,
        month,
        day,
        timeParts[0],
        timeParts[1],
        timeParts[2],
      );
      final candidate = ImportedTrade(
        symbol: symbol,
        isin: isinMatch.group(0)!.toUpperCase(),
        tradeDate: tradeDate,
        exchange: exchange,
        segment: 'EQ',
        series: 'EQ',
        side: side,
        quantity: quantity,
        price: price,
        tradeId: tradeId,
        orderId: orderId,
        executionTime: executionTime,
      );
      final previous = seen[reference];
      if (previous != null) {
        skipped.add(
          'Trade ' + tradeId + ': ' +
          (_sameImportedTrade(previous, candidate)
              ? 'exact duplicate contract-note trade row.'
              : 'conflicting duplicate contract-note reference.'),
        );
        continue;
      }
      seen[reference] = candidate;
      trades.add(candidate);
    }
    if (trades.isEmpty) {
      throw FormatException(
        skipped.isEmpty
            ? 'No supported equity trade rows were found in Annexure A.'
            : 'No valid equity trades were found. ' + skipped.join(' '),
      );
    }
    final orderedTrades = trades.asMap().entries.toList()
      ..sort((a, b) {
        final byTime = a.value.executionTime!.compareTo(b.value.executionTime!);
        return byTime != 0 ? byTime : a.key.compareTo(b.key);
      });
    trades
      ..clear()
      ..addAll(orderedTrades.map((entry) => entry.value));
    return TradebookImport(
      trades: trades,
      positions: _buildPositions(trades),
      fromDate: tradeDate,
      toDate: tradeDate,
      skippedRowDetails: skipped,
      hasPerTradeCharges: false,
    );
  }

  /// Parses a broker CSV export through the same validated workbook pipeline.
  /// CSV values are kept as text so dates, identifiers and leading zeros are
  /// not silently converted by the CSV decoder.
  static TradebookImport parseCsv(Uint8List bytes) {
    final source = utf8.decode(bytes).replaceFirst('\uFEFF', '');
    final rows = const CsvToListConverter().convert(source);
    if (rows.isEmpty) {
      throw const FormatException('The selected CSV file is empty.');
    }
    final workbook = Excel.createExcel();
    final sheet = workbook['Trades'];
    for (final row in rows) {
      sheet.appendRow(row.map((value) => TextCellValue(value?.toString() ?? '')).toList());
    }
    return parseXlsx(Uint8List.fromList(workbook.encode()!));
  }

  static TradebookImport parseXlsx(Uint8List bytes) {
    final workbook = Excel.decodeBytes(bytes);
    final sections = <({
      List<List<Data?>> rows,
      Map<String, int> headers,
      int headerIndex,
      String sheetName,
    })>[];

    String canonicalHeader(String raw) {
      final key = raw.toLowerCase().trim()
          .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      const aliases = <String, String>{
        'symbol': 'symbol', 'trading symbol': 'symbol', 'stock symbol': 'symbol',
        'trade date': 'trade date', 'date': 'trade date',
        'trade timestamp': 'trade date', 'trade datetime': 'trade date',
        'trade type': 'trade type', 'transaction type': 'trade type', 'buy sell': 'trade type',
        'quantity': 'quantity', 'qty': 'quantity', 'price': 'price', 'trade price': 'price',
        'isin': 'isin', 'exchange': 'exchange', 'segment': 'segment', 'series': 'series',
        'trade price inr': 'price', 'price inr': 'price',
        'trade id': 'trade id', 'trade no': 'trade id', 'trade number': 'trade id',
        'order id': 'order id', 'order execution time': 'order execution time',
        'execution time': 'order execution time',
        'trade time': 'order execution time',
        'trade execution time': 'order execution time',
        'exchange timestamp': 'order execution time',
        'charges': 'charges', 'total charges': 'charges',
        'brokerage and taxes': 'charges', 'total charges inr': 'charges',
      };
      return aliases[key] ?? '';
    }

    // Import each worksheet containing a genuine tradebook header. This
    // supports exports split by exchange/segment while ignoring cover tabs.
    for (final entry in workbook.tables.entries) {
      final rows = entry.value.rows;
      for (var i = 0; i < rows.length; i++) {
        final candidate = <String, int>{};
        for (var j = 0; j < rows[i].length; j++) {
          final key = canonicalHeader(_cell(rows[i][j]));
          if (key.isNotEmpty) candidate[key] = j;
        }
        if (candidate.containsKey('symbol') &&
            candidate.containsKey('trade date') &&
            candidate.containsKey('trade type') &&
            candidate.containsKey('quantity') &&
            candidate.containsKey('price')) {
          sections.add((rows: rows, headers: candidate, headerIndex: i, sheetName: entry.key));
          break;
        }
      }
    }
    if (sections.isEmpty) {
      throw const FormatException(
        'Could not find tradebook columns: Symbol, Trade Date, Trade Type, Quantity and Price.',
      );
    }

    DateTime? parseDate(String raw) {
      final text = raw.trim();
      final iso = DateTime.tryParse(text);
      if (iso != null) {
        // DateTime.parse normalises overflow dates (for example 30 February)
        // instead of rejecting them. Validate the literal ISO date portion
        // before accepting the timestamp, including timestamps with offsets.
        final isoDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(text);
        if (isoDate != null) {
          final year = int.parse(isoDate.group(1)!);
          final month = int.parse(isoDate.group(2)!);
          final day = int.parse(isoDate.group(3)!);
          final strictDate = DateTime.utc(year, month, day);
          if (strictDate.year != year ||
              strictDate.month != month ||
              strictDate.day != day) {
            return null;
          }
        }
        return iso;
      }
      final match = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$').firstMatch(text);
      if (match == null) return null;
      final day = int.parse(match.group(1)!);
      final month = int.parse(match.group(2)!);
      final year = int.parse(match.group(3)!);
      final parsed = DateTime.tryParse(
        '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}',
      );
      if (parsed == null || parsed.day != day || parsed.month != month) return null;
      return parsed;
    }

    DateTime? parseExecutionTime(String raw, DateTime tradeDate) {
      final text = raw.trim();
      if (text.isEmpty) return null;
      final full = DateTime.tryParse(text);
      if (full != null) return full;
      // Many broker sheets store execution time separately as HH:mm:ss.
      final match = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(text);
      if (match == null) return null;
      final hour = int.parse(match.group(1)!);
      final minute = int.parse(match.group(2)!);
      final second = int.tryParse(match.group(3) ?? '0') ?? 0;
      if (hour > 23 || minute > 59 || second > 59) return null;
      return DateTime(tradeDate.year, tradeDate.month, tradeDate.day, hour, minute, second);
    }

    final trades = <ImportedTrade>[];
    final skippedRowDetails = <String>[];
    final correctionCandidates = <TradebookCorrectionCandidate>[];
    var completePerTradeCharges = sections.every((s) => s.headers.containsKey('charges'));
    final seenTradeReferences = <String, ImportedTrade>{};
    for (final section in sections) {
      String value(List<Data?> row, String key) {
        final index = section.headers[key];
        return index == null || index >= row.length ? '' : _cell(row[index]).trim();
      }

      for (var rowIndex = section.headerIndex + 1; rowIndex < section.rows.length; rowIndex++) {
        final row = section.rows[rowIndex];
        final symbol = value(row, 'symbol').toUpperCase();
        final rawSide = value(row, 'trade type').toLowerCase();
        if (symbol.isEmpty && rawSide.isEmpty) continue;
        final side = switch (rawSide) {
          'b' || 'buy' || 'purchase' => 'buy',
          's' || 'sell' || 'sale' => 'sell',
          _ => '',
        };
        final date = parseDate(value(row, 'trade date'));
        final quantity = _number(value(row, 'quantity'));
        final price = _number(value(row, 'price'));
        final rawCharges = value(row, 'charges').trim();
        final normalizedCharges = rawCharges
            .replaceAll(',', '')
            .replaceAll('₹', '')
            .replaceAll(RegExp(r'INR', caseSensitive: false), '')
            .trim();
        final parsedCharges = double.tryParse(normalizedCharges);
        final validCharges = rawCharges.isNotEmpty &&
            parsedCharges != null && parsedCharges.isFinite && parsedCharges >= 0;
        final rowCharges = validCharges ? parsedCharges : 0.0;
        final segment = value(row, 'segment');
        final segmentKey = segment.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
        const derivativeSegments = {
          'NFO', 'BFO', 'CDS', 'BCD', 'MCX', 'NSEFO', 'BSEFO', 'FO', 'FNO',
        };
        final issues = <String>[];
        if (symbol.isEmpty) issues.add('missing symbol');
        if (side.isEmpty) issues.add('unsupported trade type');
        if (date == null) issues.add('invalid trade date');
        if (!quantity.isFinite || quantity <= 0) issues.add('invalid quantity');
        if (!price.isFinite || price <= 0) issues.add('invalid price');
        if (derivativeSegments.contains(segmentKey)) {
          issues.add('non-equity segment $segment; BasktIQ imports cash equities only');
        }
        if (symbol.isNotEmpty && side.isNotEmpty && date != null &&
            quantity.isFinite && quantity > 0 && price.isFinite && price > 0 &&
            !validCharges) {
          completePerTradeCharges = false;
        }
        if (issues.isNotEmpty) {
          final diagnostic = '${section.sheetName} row ${rowIndex + 1}: ${issues.join(', ')}';
          skippedRowDetails.add(diagnostic);
          if (!derivativeSegments.contains(segmentKey)) {
            correctionCandidates.add(TradebookCorrectionCandidate(
              diagnostic: diagnostic,
              sheetName: section.sheetName,
              rowNumber: rowIndex + 1,
              symbol: value(row, 'symbol'),
              isin: value(row, 'isin'),
              tradeDate: value(row, 'trade date'),
              exchange: value(row, 'exchange'),
              segment: segment,
              series: value(row, 'series'),
              side: value(row, 'trade type'),
              quantity: value(row, 'quantity'),
              price: value(row, 'price'),
              charges: value(row, 'charges'),
              tradeId: value(row, 'trade id'),
              orderId: value(row, 'order id'),
              executionTime: value(row, 'order execution time'),
            ));
          }
          continue;
        }
        final exchange = value(row, 'exchange').trim().isEmpty
            ? 'NSE'
            : value(row, 'exchange').trim().toUpperCase();
        final tradeId = value(row, 'trade id');
        final candidate = ImportedTrade(
          symbol: symbol,
          isin: value(row, 'isin'),
          tradeDate: date!,
          exchange: exchange,
          segment: value(row, 'segment'),
          series: value(row, 'series'),
          side: side,
          quantity: quantity,
          price: price,
          charges: rowCharges,
          tradeId: tradeId,
          orderId: value(row, 'order id'),
          executionTime: parseExecutionTime(value(row, 'order execution time'), date),
        );
        if (tradeId.isNotEmpty) {
          final reference = date!.toIso8601String().split('T').first +
              '::' + exchange + '::' + symbol + '::' + tradeId;
          final previous = seenTradeReferences[reference];
          if (previous != null) {
            skippedRowDetails.add(
              section.sheetName + ' row ' + (rowIndex + 1).toString() + ': ' +
              (_sameImportedTrade(previous, candidate)
                  ? 'exact duplicate trade reference ' + tradeId + ' for ' + exchange + ':' + symbol
                  : 'conflicting duplicate trade reference ' + tradeId + ' for ' + exchange + ':' + symbol),
            );
            continue;
          }
          seenTradeReferences[reference] = candidate;
        }
        trades.add(candidate);
      }
    }
    if (trades.isEmpty) {
      throw FormatException(
        skippedRowDetails.isNotEmpty
            ? 'No valid buy/sell trade rows were found; ${skippedRowDetails.length} candidate rows were skipped.'
            : 'No valid buy/sell trade rows were found.',
      );
    }

    // A partially populated charges column is not reliable: discard all row
    // charges and ask for one aggregate total rather than silently understating
    // charges or mixing partial row values with an aggregate amount.
    if (!completePerTradeCharges) {
      for (var i = 0; i < trades.length; i++) {
        trades[i] = trades[i].copyWith(charges: 0);
      }
    }

    // Keep source-row order as the final tie-breaker. List.sort is not
    // guaranteed to be stable, and same-timestamp fills must retain broker
    // export order for deterministic FIFO and sell-before-buy validation.
    final orderedTrades = trades.asMap().entries.toList()
      ..sort((a, b) {
        final byDate = a.value.tradeDate.compareTo(b.value.tradeDate);
        if (byDate != 0) return byDate;
        final byTime = (a.value.executionTime ?? a.value.tradeDate)
            .compareTo(b.value.executionTime ?? b.value.tradeDate);
        if (byTime != 0) return byTime;
        return a.key.compareTo(b.key);
      });
    trades
      ..clear()
      ..addAll(orderedTrades.map((entry) => entry.value));

    final positions = _buildPositions(trades);
    final dates = trades.map((trade) => trade.tradeDate).toList()..sort();
    return TradebookImport(
      trades: trades,
      positions: positions,
      fromDate: dates.first,
      toDate: dates.last,
      skippedRowDetails: skippedRowDetails,
      correctionCandidates: correctionCandidates,
      hasPerTradeCharges: completePerTradeCharges,
    );
  }

  static List<ImportedPosition> _buildPositions(List<ImportedTrade> trades) {
    final grouped = <String, List<ImportedTrade>>{};
    for (final trade in trades) {
      final key = '${trade.exchange.toUpperCase()}::${trade.symbol.toUpperCase()}';
      grouped.putIfAbsent(key, () => []).add(trade);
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
      // Keep FIFO lots for realised P&L, but maintain a separate weighted
      // average for the visible remaining holding cost (the ledger's method).
      var weightedOpenQuantity = 0.0;
      var weightedAverageCost = 0.0;
      for (final trade in ordered) {
        if (trade.side == 'buy') {
          bought += trade.quantity;
          var remaining = trade.quantity;
          while (remaining > 0 && shortQuantity > 0) {
            final matched = remaining < shortQuantity ? remaining : shortQuantity;
            final shortAverage = shortValue / shortQuantity;
            final buyCostPerShare = trade.price + trade.charges / trade.quantity;
            matchedShortPnl += (shortAverage - buyCostPerShare) * matched;
            shortValue -= shortAverage * matched;
            shortQuantity -= matched;
            remaining -= matched;
          }
          if (remaining > 0) {
            final buyCostPerShare = trade.price + trade.charges / trade.quantity;
            final nextQuantity = weightedOpenQuantity + remaining;
            weightedAverageCost = (weightedOpenQuantity * weightedAverageCost +
                remaining * buyCostPerShare) / nextQuantity;
            weightedOpenQuantity = nextQuantity;
            lots.add(_Lot(remaining, buyCostPerShare));
          }
        } else {
          sold += trade.quantity;
          var remaining = trade.quantity;
          while (remaining > 0 && lots.isNotEmpty) {
            final lot = lots.first;
            final matched = remaining < lot.quantity ? remaining : lot.quantity;
            final sellProceedsPerShare = trade.price - trade.charges / trade.quantity;
            realised += (sellProceedsPerShare - lot.price) * matched;
            lot.quantity -= matched;
            remaining -= matched;
            if (lot.quantity <= 0) lots.removeAt(0);
          }
          final soldFromLong = trade.quantity - remaining;
          weightedOpenQuantity -= soldFromLong;
          if (weightedOpenQuantity <= 0.0000001) {
            weightedOpenQuantity = 0;
            weightedAverageCost = 0;
          }
          if (remaining > 0) {
            shortValue += remaining * (trade.price - trade.charges / trade.quantity);
            shortQuantity += remaining;
          }
        }
      }
      final openQuantity = lots.fold<double>(0, (sum, lot) => sum + lot.quantity);
      final netQuantity = openQuantity - shortQuantity;
      final averageCost = openQuantity > 0
          ? weightedAverageCost
          : (shortQuantity > 0 ? shortValue / shortQuantity : 0.0);
      final cost = openQuantity * averageCost;
      result.add(ImportedPosition(
        symbol: ordered.first.symbol,
        exchange: ordered.first.exchange,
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
    result.sort((a, b) {
      final bySymbol = a.symbol.compareTo(b.symbol);
      return bySymbol != 0 ? bySymbol : a.exchange.compareTo(b.exchange);
    });
    return result;
  }

  static String _cell(Data? data) {
    final value = data?.value;
    if (value == null) return '';
    return value.toString();
  }

  static double _number(String value) {
    final cleaned = value
        .replaceAll(',', '')
        .replaceAll('₹', '')
        .replaceAll(RegExp(r'INR', caseSensitive: false), '')
        .trim();
    if (cleaned.isEmpty) return 0;
    return double.tryParse(cleaned) ?? 0;
  }
}

class _Lot {
  double quantity;
  final double price;
  _Lot(this.quantity, this.price);
}
